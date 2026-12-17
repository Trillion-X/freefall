"""Hot path speed: how long each stage between the person's words and the
first sound takes on this computer, for every candidate model of each stage,
and how often it is right.

Stages (benchmarks/hot-path-candidates.json, one row per candidate):
  about    which of the actors a line is about (rank every actor's description)
  turn     has the person finished speaking (complete line vs the same line
           cut in the middle, both followed by quiet)
  hearing  speech to text of the whole line
  voice    the first sound of a reply

Every candidate is measured in a process of its own, so "cold" is its first
call after loading (load time reported apart) and "warm" the calls after.
The person's lines, the actors and the recordings are read from the paths
given and never written here; only timings and counts are written.

    .venv/bin/python scripts/bench_hot_path.py --lines L.json --actors A.json \
        --audio DIR [--stages about,turn,hearing,voice] [--out benchmarks/hot-path.json]
"""

from __future__ import annotations

import argparse
import json
import math
import os
import platform
import re
import subprocess
import sys
import time
import wave
from collections import Counter
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
RATE = 16_000
WARM_ROUNDS = 5
TAIL_MS: list[float] = []  # streaming hearing: the time from the last piece of sound to its words
os.environ.setdefault("HF_HUB_OFFLINE", "1")  # the local cache, never a download while timing


def ms(t0: float) -> float:
    return (time.perf_counter() - t0) * 1000


def pct(xs: list[float], q: float) -> float | None:
    if not xs:
        return None
    s = sorted(xs)
    return round(s[min(len(s) - 1, max(0, math.ceil(q * len(s)) - 1))], 3)


def timing(cold: float, warm: list[float], load_ms: float) -> dict:
    return {
        "load_ms": round(load_ms, 1),
        "cold_ms": round(cold, 3),
        "warm_p50_ms": pct(warm, 0.5),
        "warm_p95_ms": pct(warm, 0.95),
        "warm_n": len(warm),
    }


def cached(repo: str, file: str) -> str:
    """One file of a model from the local Hugging Face cache."""
    from huggingface_hub import hf_hub_download

    return hf_hub_download(repo, file)


def read_wav(path: Path) -> np.ndarray:
    with wave.open(str(path)) as w:
        assert w.getframerate() == RATE and w.getnchannels() == 1, path
        return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768


# ---- about: which actors a line is about -------------------------------------------------------


def words(text: str) -> list[str]:
    return re.findall(r"[a-z0-9]+", text.lower())


def about_encoder(row: dict):
    """(load_ms, encode(list[str]) -> unit-length rows)."""
    t0 = time.perf_counter()
    if row["runner"] == "static-embedding":
        from model2vec import StaticModel

        model = StaticModel.from_pretrained(str(Path(cached(row["model"], "model.safetensors")).parent))

        def encode(texts):
            v = model.encode(texts)
            return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)

    elif row["runner"] == "onnx-embedding":
        import onnxruntime as ort
        from tokenizers import Tokenizer

        tok = Tokenizer.from_file(cached(row["model"], "tokenizer.json"))
        tok.enable_truncation(512)
        tok.enable_padding()
        sess = ort.InferenceSession(cached(row["model"], row["file"]), providers=["CPUExecutionProvider"])
        names = {i.name for i in sess.get_inputs()}

        def encode(texts):
            enc = tok.encode_batch(texts)
            feed = {
                "input_ids": np.array([e.ids for e in enc], dtype=np.int64),
                "attention_mask": np.array([e.attention_mask for e in enc], dtype=np.int64),
            }
            if "token_type_ids" in names:
                feed["token_type_ids"] = np.zeros_like(feed["input_ids"])
            v = sess.run(None, feed)[0][:, 0]  # the CLS row, as the model card says
            return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)

    else:
        encode = None
    return ms(t0), encode


class Words:
    """tf-idf cosine over words: no model."""

    def __init__(self, docs: list[str]):
        self.docs = [Counter(words(d)) for d in docs]
        df = Counter(w for d in self.docs for w in d)
        n = len(docs)
        self.idf = {w: math.log((1 + n) / (1 + c)) + 1 for w, c in df.items()}
        self.vecs = [self._unit(d) for d in self.docs]

    def _unit(self, counts: Counter) -> dict:
        v = {w: c * self.idf.get(w, 0.0) for w, c in counts.items()}
        norm = math.sqrt(sum(x * x for x in v.values())) or 1.0
        return {w: x / norm for w, x in v.items()}

    def scores(self, line: str) -> np.ndarray:
        q = self._unit(Counter(words(line)))
        return np.array([sum(x * d.get(w, 0.0) for w, x in q.items()) for d in self.vecs])


def describe(actor: dict, seen: list[dict], before: str, recent: int = 5) -> str:
    """What an actor is about at a time: its name, what it says it works on, and the last lines it was given before then."""
    lines = [s["words"][:400] for s in seen if s["at"] < before][-recent:]
    return " \n".join([actor.get("name") or "", actor.get("working_on") or "", *lines]).strip() or actor["id"]


def run_about(row: dict, lines: list[dict], actors: list[dict], seeds: dict) -> dict:
    ids = [a["id"] for a in actors]
    load, encode = about_encoder(row)
    # Speed: one fixed set of descriptions (as of the newest line), embedded once when they change;
    # each line then costs one encode and one product with the kept rows.
    newest = max(line["at"] for line in lines)
    docs = [describe(a, seeds.get(a["id"], []), newest) for a in actors]
    t0 = time.perf_counter()
    index = Words(docs) if encode is None else encode(docs)
    build = ms(t0)

    said = sorted((s for seen in seeds.values() for s in seen), key=lambda s: s["at"])
    where = {a: i for i, a in enumerate(ids)}

    def talking_with(before: str) -> list[int]:
        """The `recent` actors the person last spoke to before then, newest first (a row with no `recent`: every actor)."""
        out: list[int] = []
        for s in reversed([s for s in said if s["at"] < before]):
            i = where.get(s["actor"])
            if i is not None and i not in out:
                out.append(i)
            if len(out) == row["recent"]:
                break
        return out

    def rank(text, idx, among=None):
        s = idx.scores(text) if encode is None else idx @ encode([text])[0]
        if among is not None:  # content ranks only the actors he is talking with; the newest wins a tie
            boost = np.full(len(s), -np.inf)
            for k, i in enumerate(among):
                boost[i] = s[i] - 1e-6 * k
            s = boost
        return np.argsort(-s)[:3]

    times = []
    for _ in range(1 + WARM_ROUNDS):
        for line in lines:
            among = talking_with(line["at"])[: row["recent"]] if row.get("recent") else None
            t0 = time.perf_counter()
            rank(line["words"], index, among)
            times.append(ms(t0))
    # Accuracy: each line against every actor as it was just before that line was said.
    hit1 = hit3 = 0
    cache: dict = {}
    for line in lines:
        docs = [describe(a, seeds.get(a["id"], []), line["at"]) for a in actors]
        if encode is None:
            idx = Words(docs)
        else:
            missing = [d for d in docs if d not in cache]
            for d, v in zip(missing, encode(missing) if missing else [], strict=True):
                cache[d] = v
            idx = np.stack([cache[d] for d in docs])
        top = [ids[i] for i in rank(line["words"], idx, talking_with(line["at"]) if row.get("recent") else None)]
        hit1 += top[0] == line["actor"]
        hit3 += line["actor"] in top
    return {
        **timing(times[0], times[len(lines) :], load),
        "index_ms": round(build, 1),
        "actors": len(actors),
        "lines": len(lines),
        "top1": hit1,
        "top3": hit3,
    }


# ---- turn: has the person finished --------------------------------------------------------------


def turn_cases(lines: list[dict], audio: Path, quiet_ms: int) -> list[dict]:
    """30 complete lines and the same 30 cut in the middle, as words and as sound with quiet_ms of quiet after."""
    cases = []
    for i in range(len(lines)):
        meta = json.loads((audio / f"{i:02d}.json").read_text())
        pcm = read_wav(audio / f"{i:02d}.wav")
        quiet = np.zeros(int(RATE * quiet_ms / 1000), dtype=np.float32)
        cut_s = meta["cut_s"]
        cases.append(
            {"text": meta["said"], "pcm": np.concatenate([pcm[: int(meta["end_s"] * RATE)], quiet]), "done": True}
        )
        cases.append(
            {"text": meta["cut_text"], "pcm": np.concatenate([pcm[: int(cut_s * RATE)], quiet]), "done": False}
        )
    return cases


def turn_judge(row: dict):
    """(load_ms, judge(case) -> True when the turn is over, or None when the candidate cannot say)."""
    t0 = time.perf_counter()
    runner = row["runner"]
    if runner == "smart-turn":  # Freefall's own end-of-turn code (audio/turn.py), as the brain runs it
        from freefall.audio.turn import Turn

        model = Turn({**row, "revision": Path(cached(row["model"], row["file"])).parent.name})
        if row.get("threads") is not None:
            import onnxruntime as ort

            opts = ort.SessionOptions()
            opts.intra_op_num_threads = row["threads"]  # 0: ONNX Runtime's own choice
            model.session = ort.InferenceSession(
                cached(row["model"], row["file"]), opts, providers=["CPUExecutionProvider"]
            )

        def judge(case):
            pcm16 = (np.clip(case["pcm"], -1, 1) * 32767).astype(np.int16).tobytes()
            return model.finished(pcm16, RATE)

    elif runner == "text-turn":
        import onnxruntime as ort
        from tokenizers import Tokenizer

        tok = Tokenizer.from_file(cached(row["model"], "tokenizer.json"))
        eou = tok.token_to_id("<|im_end|>")
        sess = ort.InferenceSession(cached(row["model"], row["file"]), providers=["CPUExecutionProvider"])
        names = [i.name for i in sess.get_inputs()]

        def judge(case):
            text = re.sub(
                r"[^\w\s']", "", case["text"].lower()
            ).strip()  # the detector reads words as a transcript gives them
            ids = tok.encode(f"<|im_start|>user\n{text}", add_special_tokens=False).ids
            feed = {"input_ids": np.array([ids], dtype=np.int64)}
            if "attention_mask" in names:
                feed["attention_mask"] = np.ones_like(feed["input_ids"])
            out = sess.run(None, feed)[0]
            if out.ndim == 3:  # logits: the chance the next token ends the turn
                last = out[0, -1].astype(np.float64)
                p = float(np.exp(last[eou] - last.max()) / np.exp(last - last.max()).sum())
            else:
                p = float(out.reshape(-1)[-1])
            return p > 0.5

    elif runner == "decider-http":
        import httpx

        client = httpx.Client(timeout=10)
        question = {
            "done": {
                "question": "Has the speaker finished what they wanted to say, or were they cut off mid-sentence?",
                "options": ["finished", "cut off"],
            }
        }

        def judge(case):
            r = client.post(row["url"], json={"state": case["text"], "questions": question})
            r.raise_for_status()
            return r.json()["answers"]["done"]["choice"] == "finished"

    elif runner == "silero-vad":
        import onnxruntime as ort

        sess = ort.InferenceSession(cached(row["model"], row["file"]), providers=["CPUExecutionProvider"])
        names = [i.name for i in sess.get_inputs()]

        def judge(case):
            state = np.zeros((2, 1, 128), dtype=np.float32)
            frame = case["pcm"][-512:].reshape(1, -1)
            feed = {names[0]: frame, "state": state, "sr": np.array(RATE, dtype=np.int64)}
            sess.run(None, feed)
            return None  # a frame is speech or not; it cannot tell a finished line from a pause

    else:  # energy-vad: no model
        from freefall.audio.vad import EnergyVAD

        def judge(case):
            vad = EnergyVAD(rate=RATE, hangover_ms=row["hangover_ms"])
            pcm16 = (np.clip(case["pcm"], -1, 1) * 32767).astype(np.int16).tobytes()
            for i in range(0, len(pcm16), 1280):
                vad.feed(pcm16[i : i + 1280], emit_speech=False)
            return None  # quiet ends every line, finished or not, after hangover_ms

    return ms(t0), judge


def run_turn_policy(row: dict, lines: list[dict], audio: Path) -> dict:
    """The whole policy the brain runs: ask at each quiet point in turn; the first "finished" ends the line,
    else the hangover does. For finished lines, when it ended; for lines cut mid-way, how many it ended."""
    load, judge = turn_judge(row)
    points, hangover = row["ask_after_quiet_ms"], row["hangover_ms"]
    ended_ms, cut_ended, asks = [], 0, []
    for i in range(len(lines)):
        meta = json.loads((audio / f"{i:02d}.json").read_text())
        pcm = read_wav(audio / f"{i:02d}.wav")
        for done, stop in ((True, meta["end_s"]), (False, meta["cut_s"])):
            end = hangover
            for q in points:
                case = {
                    "pcm": np.concatenate([pcm[: int(stop * RATE)], np.zeros(int(RATE * q / 1000), dtype=np.float32)])
                }
                t0 = time.perf_counter()
                said = judge(case)
                asks.append(ms(t0))
                if said:
                    end = q + asks[-1]
                    break
            if done:
                ended_ms.append(end)
            elif end < hangover:
                cut_ended += 1
    return {
        "load_ms": round(load, 1),
        "ask_p50_ms": pct(asks, 0.5),
        "ask_p95_ms": pct(asks, 0.95),
        "finished_ended_p50_ms": pct(ended_ms, 0.5),
        "finished_ended_p95_ms": pct(ended_ms, 0.95),
        "finished_left_to_hangover": sum(e == hangover for e in ended_ms),
        "cut_ended_early": cut_ended,
        "lines": len(lines),
        "ask_after_quiet_ms": points,
        "hangover_ms": hangover,
    }


def run_turn(row: dict, cases: list[dict]) -> dict:
    load, judge = turn_judge(row)
    times, said = [], []
    for k in range(1 + WARM_ROUNDS):
        for case in cases:
            t0 = time.perf_counter()
            verdict = judge(case)
            times.append(ms(t0))
            if k == 0:
                said.append(verdict)
    out = timing(times[0], times[len(cases) :], load)
    if any(v is None for v in said):
        out["right"] = None
        out["waits_ms"] = row.get("hangover_ms")
    else:
        out["right"] = sum(v == c["done"] for v, c in zip(said, cases, strict=True))
        out["finished_called_finished"] = sum(v and c["done"] for v, c in zip(said, cases, strict=True))
        out["cut_called_finished"] = sum(v and not c["done"] for v, c in zip(said, cases, strict=True))
    out["cases"] = len(cases)
    out["quiet_ms"] = row.get("quiet_ms", 200)
    return out


# ---- hearing: speech to text --------------------------------------------------------------------


def wer(ref: str, hyp: str) -> tuple[int, int]:
    r, h = words(ref), words(hyp)
    d = list(range(len(h) + 1))
    for i in range(1, len(r) + 1):
        prev, d[0] = d[0], i
        for j in range(1, len(h) + 1):
            prev, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, prev + (r[i - 1] != h[j - 1]))
    return d[len(h)], len(r)


def hearer(row: dict):
    t0 = time.perf_counter()
    runner = row["runner"]
    if runner == "mlx-whisper":
        import mlx_whisper

        def hear(pcm):
            return mlx_whisper.transcribe(pcm, path_or_hf_repo=row["model"], language="en", verbose=None)["text"]

        hear(np.zeros(RATE, dtype=np.float32))  # load weights, as the server does at start
    elif runner == "parakeet-mlx":
        import mlx.core as mx
        from parakeet_mlx import from_pretrained
        from parakeet_mlx.audio import get_logmel

        model = from_pretrained(row["model"])
        step = int(RATE * row.get("stream_ms", 0) / 1000)

        def hear(pcm):
            if not step:
                mel = get_logmel(mx.array(pcm), model.preprocessor_config)
                return model.generate(mel)[0].text
            # Streaming: the sound arrives as it is said; what is left after the last piece is the wait.
            pieces = [pcm[i : i + step] for i in range(0, len(pcm), step)]
            if len(pieces) > 1 and len(pieces[-1]) < step:  # a short last piece joins the one before it
                pieces[-2:] = [np.concatenate(pieces[-2:])]
            with model.transcribe_stream(context_size=tuple(row.get("context", (256, 256)))) as stream:
                for piece in pieces[:-1]:
                    stream.add_audio(mx.array(piece))
                    stream.result.text  # noqa: B018 - read, as a caller showing partial words does
                t0 = time.perf_counter()
                stream.add_audio(mx.array(pieces[-1]))
                text = stream.result.text
                TAIL_MS.append(ms(t0))
                return text

        hear(np.zeros(RATE, dtype=np.float32))
        TAIL_MS.clear()
    else:  # speech-http: the running server, as Freefall calls it
        import io

        import httpx

        client = httpx.Client(timeout=30)

        def hear(pcm):
            buf = io.BytesIO()
            with wave.open(buf, "wb") as w:
                w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE)
                w.writeframes((np.clip(pcm, -1, 1) * 32767).astype(np.int16).tobytes())
            r = client.post(
                row["url"],
                files={"file": ("a.wav", buf.getvalue(), "audio/wav")},
                data={"model": "x", "language": "en"},
            )
            return r.json().get("text", "")

    return ms(t0), hear


def run_hearing(row: dict, lines: list[dict], audio: Path) -> dict:
    load, hear = hearer(row)
    clips = [read_wav(audio / f"{i:02d}.wav") for i in range(len(lines))]
    said = [json.loads((audio / f"{i:02d}.json").read_text())["said"] for i in range(len(lines))]
    times, errs, n = [], 0, 0
    for k in range(3):
        for pcm, ref in zip(clips, said, strict=True):
            t0 = time.perf_counter()
            text = hear(pcm)
            times.append(ms(t0))
            if k == 0:
                e, m = wer(ref, text)
                errs, n = errs + e, n + m
    secs = [len(c) / RATE for c in clips]
    out = {
        **timing(times[0], times[len(clips) :], load),
        "audio_s_p50": pct(secs, 0.5),
        "wer": round(errs / max(n, 1), 3),
        "lines": len(clips),
    }
    if TAIL_MS:
        out.update(
            tail_cold_ms=round(TAIL_MS[0], 3),
            tail_p50_ms=pct(TAIL_MS[len(clips) :], 0.5),
            tail_p95_ms=pct(TAIL_MS[len(clips) :], 0.95),
        )
    return out


# ---- voice: the first sound ---------------------------------------------------------------------


def run_voice(row: dict, lines: list[dict], audio: Path) -> dict:
    replies = ["On it.", "Got it, one moment.", "Yes.", "Done.", "Looking now."]
    if row["runner"] == "speech-http":
        import httpx

        t0 = time.perf_counter()
        client = httpx.Client(timeout=30)
        load = ms(t0)
        times = []
        for _ in range(1 + WARM_ROUNDS):
            for text in replies:
                t0 = time.perf_counter()
                with client.stream("POST", row["url"], json={"input": text}) as r:
                    first = None
                    for _ in r.iter_bytes():
                        first = (
                            ms(t0) if first is None else first
                        )  # the first bytes of sound; the rest is read to the end
                    times.append(first)
        return timing(times[0], times[len(replies) :], load)
    # kept-sound: a reply already made in the voice, handed to an output stream that is already open
    import sounddevice as sd

    rate, block = row.get("rate", RATE), row.get("block", 128)
    sound = np.repeat(read_wav(audio / "00.wav")[: RATE // 2], rate // RATE)
    t0 = time.perf_counter()
    first = {"t": None}
    queue: list = []

    def fill(out, frames, _time, _status):
        if queue:
            start = queue.pop(0)
            if first["t"] is None:
                first["t"] = ms(start)
            out[:, 0] = sound[:frames] if len(sound) >= frames else np.pad(sound, (0, frames - len(sound)))
        else:
            out.fill(0)

    stream = sd.OutputStream(
        samplerate=rate, channels=1, dtype="float32", blocksize=block, latency="low", callback=fill
    )
    stream.start()
    load = ms(t0)
    times = []
    for _ in range((1 + WARM_ROUNDS) * len(replies)):
        first["t"] = None
        queue.append(time.perf_counter())
        while first["t"] is None:
            time.sleep(0.0005)
        times.append(first["t"] + stream.latency * 1000)  # the device's own output latency after the buffer
    stream.stop()
    return {**timing(times[0], times[len(replies) :], load), "device_latency_ms": round(stream.latency * 1000, 2)}


# ---- the sound of the lines ---------------------------------------------------------------------


def make_audio(lines: list[dict], audio: Path, voice_url: str, timer: str) -> None:
    """Speak each line with the voice server, and find where its middle word ends with `timer` (an mlx-whisper
    model giving word times), so the cut case stops between two words as a person pausing mid-line does."""
    import httpx
    import mlx_whisper

    audio.mkdir(parents=True, exist_ok=True)
    client = httpx.Client(timeout=120)
    for i, line in enumerate(lines):
        said = " ".join(line["words"].split())
        wav = client.post(voice_url, json={"input": said}).content
        pcm = subprocess.run(
            [
                "ffmpeg",
                "-nostdin",
                "-v",
                "error",
                "-i",
                "pipe:0",
                "-f",
                "s16le",
                "-ac",
                "1",
                "-ar",
                str(RATE),
                "pipe:1",
            ],
            input=wav,
            capture_output=True,
            check=True,
        ).stdout
        x = np.frombuffer(pcm, dtype=np.int16).astype(np.float32) / 32768
        got = mlx_whisper.transcribe(x, path_or_hf_repo=timer, language="en", word_timestamps=True, verbose=None)
        spoken = [w for seg in got["segments"] for w in seg.get("words", [])]
        if len(spoken) < 2:
            raise SystemExit(f"line {i}: the timer heard fewer than two words")
        k = max(1, len(spoken) // 2)
        with wave.open(str(audio / f"{i:02d}.wav"), "wb") as w:
            w.setnchannels(1), w.setsampwidth(2), w.setframerate(RATE)
            w.writeframes(pcm)
        meta = {
            "said": said,
            "end_s": round(min(len(x) / RATE, spoken[-1]["end"] + 0.05), 3),
            "cut_s": round(spoken[k - 1]["end"] + 0.02, 3),
            "cut_text": "".join(w["word"] for w in spoken[:k]).strip(),
        }
        (audio / f"{i:02d}.json").write_text(json.dumps(meta))
        print(i, meta["cut_text"], "|", meta["end_s"], flush=True)


# ---- one candidate per process ------------------------------------------------------------------


def one(stage: str, row: dict, args) -> dict:
    lines = json.loads(Path(args.lines).read_text())
    audio = Path(args.audio)
    if stage == "about":
        actors = json.loads(Path(args.actors).read_text())
        seeds: dict = {}
        for s in (json.loads(x) for x in Path(args.seeds).read_text().splitlines() if x.strip()):
            seeds.setdefault(s["actor"], []).append(s)
        return run_about(row, lines, actors, seeds)
    if stage == "turn":
        if row.get("hangover_ms") and row["runner"] != "energy-vad":
            return run_turn_policy(row, lines, audio)
        return run_turn(row, turn_cases(lines, audio, row.get("quiet_ms", 200)))
    if stage == "hearing":
        return run_hearing(row, lines, audio)
    return run_voice(row, lines, audio)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--candidates", default=str(ROOT / "benchmarks" / "hot-path-candidates.json"))
    ap.add_argument("--lines", required=True, help="JSON list of {words, actor, at}: the person's lines")
    ap.add_argument("--actors", help="JSON list of {id, name, working_on}")
    ap.add_argument("--seeds", help="JSON lines of {words, actor, at}: what each actor was told before")
    ap.add_argument(
        "--audio", required=True, help="folder of NN.wav (16 kHz mono) and NN.json {said, end_s, cut_s, cut_text}"
    )
    ap.add_argument("--stages", default="about,turn,hearing,voice")
    ap.add_argument("--only", help="internal: STAGE:ID, run one candidate and print its JSON")
    ap.add_argument(
        "--make-audio", metavar="VOICE_URL", help="first speak every line into --audio with this voice server"
    )
    ap.add_argument("--timer", help="with --make-audio: the mlx-whisper model that times the words")
    ap.add_argument("--out")
    args = ap.parse_args()
    rows = json.loads(Path(args.candidates).read_text())
    if args.make_audio:
        make_audio(json.loads(Path(args.lines).read_text()), Path(args.audio), args.make_audio, args.timer)
        return
    if args.only:
        stage, cid = args.only.split(":", 1)
        print(json.dumps(one(stage, next(r for r in rows[stage] if r["id"] == cid), args)))
        return
    results: dict = {
        "measured_at": time.strftime("%Y-%m-%d %H:%M %Z"),
        "machine": f"{platform.machine()} {platform.mac_ver()[0]}",
        "python": platform.python_version(),
        "stages": {},
    }
    for stage in args.stages.split(","):
        for row in rows[stage]:
            cmd = [
                sys.executable,
                __file__,
                "--only",
                f"{stage}:{row['id']}",
                *sum(
                    (
                        [f"--{k}", v]
                        for k, v in (
                            ("candidates", args.candidates),
                            ("lines", args.lines),
                            ("actors", args.actors),
                            ("seeds", args.seeds),
                            ("audio", args.audio),
                        )
                        if v
                    ),
                    [],
                ),
            ]
            done = subprocess.run(cmd, capture_output=True, text=True, check=False)
            got = (
                json.loads(done.stdout.strip().splitlines()[-1])
                if done.returncode == 0
                else {"error": done.stderr.strip().splitlines()[-1:]}
            )
            results["stages"].setdefault(stage, {})[row["id"]] = got
            print(stage, row["id"], json.dumps(got), flush=True)
    if args.out:
        Path(args.out).write_text(json.dumps(results, indent=1) + "\n")


if __name__ == "__main__":
    main()
