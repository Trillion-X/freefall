"""OpenAI-compatible speech-to-text on 127.0.0.1:8178 for Freefall's `stt = "whisper-local"`.

POST /v1/audio/transcriptions, multipart: file, model (ignored: the one loaded
model answers), optional language, response_format. Answers {"text": ...}.
Audio is decoded through ffmpeg on a pipe, so no file is written.
Loopback only; no key.

The model is the `hearing` entry of the `answer-a-persons-message` row in the
Workshop's tools/route-model-calls/src/model-routes.json, read from the
installed tools tree the place record names (`--place`, `{"place": {"at": ...}}`):
`runner` is how it runs (`mlx-whisper` or `parakeet-mlx`), `model` its Hugging
Face repo, read from the local cache. This file names no model; changing the
row changes it. When the record names another tree, the server ends between
requests so the job that keeps it running starts it on the new tree.
"""

import argparse
import json
import os
import subprocess
import threading
from concurrent.futures import ThreadPoolExecutor
from email.parser import BytesParser
from email.policy import HTTP
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

os.environ.setdefault("HF_HUB_OFFLINE", "1")  # the kept local model, never a download

import numpy as np  # noqa: E402

RATE = 16000
ROUTES = Path("tools") / "route-model-calls" / "src" / "model-routes.json"
# One thread loads the model and does every transcription: MLX arrays belong to the thread that made them, and the
# GPU takes one at a time. Requests arrive on threads of their own and wait for it.
WORKER = ThreadPoolExecutor(max_workers=1)


def place_at(record: str) -> str:
    return json.loads(Path(record).read_text(encoding="utf-8"))["place"]["at"]


def hearing_row(tree: str) -> dict:
    """The hearing entry of the answer row in the routes file of `tree`; refuses, naming why, when it has none."""
    path = Path(tree) / ROUTES
    row = json.loads(path.read_text(encoding="utf-8")).get("answer-a-persons-message", {}).get("hearing")
    if not isinstance(row, dict) or row.get("runner") not in ("mlx-whisper", "parakeet-mlx") or not row.get("model"):
        raise SystemExit(f"{path}: the answer-a-persons-message row has no hearing entry with runner and model")
    return row


def hearer(row: dict):
    """A function from 16 kHz float samples to text, for the row's runner and model, loaded once."""
    if row["runner"] == "parakeet-mlx":
        import mlx.core as mx
        from parakeet_mlx import from_pretrained
        from parakeet_mlx.audio import get_logmel

        model = from_pretrained(row["model"])

        def hear(samples: np.ndarray, language: str | None) -> str:  # Parakeet finds the language itself
            return model.generate(get_logmel(mx.array(samples), model.preprocessor_config))[0].text.strip()

    else:
        import mlx_whisper

        def hear(samples: np.ndarray, language: str | None) -> str:
            return mlx_whisper.transcribe(samples, path_or_hf_repo=row["model"], language=language, verbose=None)[
                "text"
            ].strip()

    hear(np.zeros(RATE, dtype=np.float32), None)  # load the weights once, at start
    return hear


def decode(audio: bytes) -> np.ndarray:
    out = subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", "pipe:0", "-f", "f32le", "-ac", "1", "-ar", str(RATE), "pipe:1"],
        input=audio,
        capture_output=True,
        check=True,
    ).stdout
    return np.frombuffer(out, dtype=np.float32)


def parse_form(content_type: str, body: bytes) -> dict:
    msg = BytesParser(policy=HTTP).parsebytes(b"Content-Type: " + content_type.encode() + b"\r\n\r\n" + body)
    return {p.get_param("name", header="content-disposition"): p.get_payload(decode=True) for p in msg.iter_parts()}


class Handler(BaseHTTPRequestHandler):
    hear = None
    model = ""

    def reply(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ("/", "/health", "/v1/models"):
            self.reply(200, {"status": "ok", "model": self.model})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/v1/audio/transcriptions":
            return self.reply(404, {"error": "not found"})
        try:
            form = parse_form(
                self.headers.get("Content-Type", ""), self.rfile.read(int(self.headers.get("Content-Length", 0)))
            )
            if not form.get("file"):
                return self.reply(400, {"error": "multipart field `file` is required"})
            language = (form.get("language") or b"").decode().strip() or None
            samples = decode(form["file"])
            text = WORKER.submit(type(self).hear, samples, language).result()
            self.reply(200, {"text": text})
        except subprocess.CalledProcessError as e:
            self.reply(400, {"error": "audio could not be decoded: " + e.stderr.decode()[:200]})
        except Exception as e:  # answer in the API's shape rather than drop the connection
            self.reply(500, {"error": f"{type(e).__name__}: {e}"})

    def log_message(self, fmt, *args):
        print(self.address_string(), fmt % args, flush=True)


def watch(record: str, started: str, server: ThreadingHTTPServer) -> None:
    """End between requests once the place record names another tree."""
    while True:
        threading.Event().wait(30)
        try:
            now = place_at(record)
        except (OSError, ValueError, KeyError):
            continue  # a record being rewritten: look again next time
        if now != started:
            WORKER.submit(print, f"tool place moved to {now}: ending", flush=True).result()  # after the queued lines
            server.shutdown()
            return


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--place", required=True, help="the tool place record naming the installed tools tree")
    ap.add_argument("--port", type=int, default=8178)
    args = ap.parse_args()
    tree = place_at(args.place)
    row = hearing_row(tree)
    Handler.hear = staticmethod(WORKER.submit(hearer, row).result())
    Handler.model = row["model"]
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    threading.Thread(target=watch, args=(args.place, tree, server), daemon=True).start()
    print(f"whisper-local ready on 127.0.0.1:{args.port} model={row['model']} ({row['runner']})", flush=True)
    server.serve_forever()
