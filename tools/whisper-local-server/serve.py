"""OpenAI-compatible speech-to-text on 127.0.0.1:8178 for Freefall's `stt = "whisper-local"`.

POST /v1/audio/transcriptions, multipart: file, model (ignored: the one loaded
model answers), optional language, response_format. Answers {"text": ...}.
Audio is decoded through ffmpeg on a pipe, so no file is written.
Loopback only; no key.
"""
import argparse
import json
import os
import subprocess
import threading
from email.parser import BytesParser
from email.policy import HTTP
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

os.environ.setdefault("HF_HUB_OFFLINE", "1")  # the kept local model, never a download

import mlx_whisper  # noqa: E402
import numpy as np  # noqa: E402

MODEL = os.environ.get("WHISPER_LOCAL_MODEL", "mlx-community/whisper-large-v3-turbo")
RATE = 16000
GPU = threading.Lock()  # one transcription at a time on the GPU


def decode(audio: bytes) -> np.ndarray:
    out = subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", "pipe:0", "-f", "f32le", "-ac", "1", "-ar", str(RATE), "pipe:1"],
        input=audio, capture_output=True, check=True,
    ).stdout
    return np.frombuffer(out, dtype=np.float32)


def parse_form(content_type: str, body: bytes) -> dict:
    msg = BytesParser(policy=HTTP).parsebytes(b"Content-Type: " + content_type.encode() + b"\r\n\r\n" + body)
    return {p.get_param("name", header="content-disposition"): p.get_payload(decode=True) for p in msg.iter_parts()}


class Handler(BaseHTTPRequestHandler):
    def reply(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ("/", "/health", "/v1/models"):
            self.reply(200, {"status": "ok", "model": MODEL})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/v1/audio/transcriptions":
            return self.reply(404, {"error": "not found"})
        try:
            form = parse_form(self.headers.get("Content-Type", ""), self.rfile.read(int(self.headers.get("Content-Length", 0))))
            if not form.get("file"):
                return self.reply(400, {"error": "multipart field `file` is required"})
            language = (form.get("language") or b"").decode().strip() or None
            samples = decode(form["file"])
            with GPU:
                result = mlx_whisper.transcribe(samples, path_or_hf_repo=MODEL, language=language, verbose=None)
            self.reply(200, {"text": result["text"].strip()})
        except subprocess.CalledProcessError as e:
            self.reply(400, {"error": "audio could not be decoded: " + e.stderr.decode()[:200]})
        except Exception as e:  # answer in the API's shape rather than drop the connection
            self.reply(500, {"error": f"{type(e).__name__}: {e}"})

    def log_message(self, fmt, *args):
        print(self.address_string(), fmt % args, flush=True)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8178)
    port = ap.parse_args().port
    mlx_whisper.transcribe(np.zeros(RATE, dtype=np.float32), path_or_hf_repo=MODEL, verbose=None)  # load weights once at start
    print(f"whisper-local ready on 127.0.0.1:{port} model={MODEL}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
