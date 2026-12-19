"""Local non-autoregressive RLCD (ModernBERT / GLiClass) ONNX decision engine.

Evaluates bounded typed decisions (predicate, choice, score) in a single
non-autoregressive forward pass using an exported GLiClass ModernBERT ONNX
model (default: heman10x/rlcd-modernbert-151m, Apache-2.0) on CPUExecutionProvider
with stratified temperature calibration (calibrator.json).

All model defaults, special markers, and scoring rubrics live as DATA in
read-data/rlcd-decision.json. No network calls are made during inference:
weights are loaded only from an explicit directory or the local HuggingFace
cache (`local_files_only=True`). Missing runtimes or weights raise
RLCDUnavailableError so callers can fail closed to a conservative fallback;
corrupted or non-finite model outputs raise RLCDMalformedOutputError.
"""

from __future__ import annotations

import json
import math
import os
import threading
import time
from pathlib import Path
from typing import Any, Mapping, Sequence

DATA = Path(__file__).resolve().parent.parent / "read-data" / "rlcd-decision.json"


class RLCDUnavailableError(RuntimeError):
    """ONNX Runtime, tokenizers, numpy, or local RLCD weights are not available."""


class RLCDMalformedOutputError(ValueError):
    """The ONNX model ran but produced non-finite, malformed, or out-of-range logits."""


def load_config() -> dict[str, Any]:
    """Read the DATA configuration row from read-data/rlcd-decision.json."""
    return json.loads(DATA.read_text(encoding="utf-8"))


def format_prompt(text: str, label_descriptions: Sequence[str], cfg: Mapping[str, Any] | None = None) -> str:
    """Format a prompt per the GLiClass ModernBERT / RLCD contract.

    Formula: <<LABEL>>desc1<<LABEL>>desc2<<SEP>>text
    """
    data = cfg or load_config()
    label_marker = str(data["label_marker"])
    sep_marker = str(data["sep_marker"])
    prefix = "".join(f"{label_marker}{label}" for label in label_descriptions)
    return f"{prefix}{sep_marker}{text}"


def _ordinal_labels(levels: int, cfg: Mapping[str, Any]) -> list[str]:
    anchors = (cfg.get("ordinal_anchors") or {}).get(str(levels))
    if isinstance(anchors, list) and len(anchors) == levels:
        return [f"{desc} (Value: {i})" for i, desc in enumerate(anchors)]
    top = levels - 1
    return [f"Level {i} on a scale from 0 to {top} (Value: {i})" for i in range(levels)]


def format_question(
    kind: str,
    instructions: str,
    context: str,
    *,
    options: Sequence[str] | None = None,
    levels: int | None = None,
    rubric_key: str | None = None,
    cfg: Mapping[str, Any] | None = None,
) -> tuple[str, list[str], list[str]]:
    """Build (prompt_string, candidate_labels, candidate_ids) for one decision question."""
    data = cfg or load_config()
    max_subst = int(data["max_substantive_candidates"])
    abstain_id = str(data["insufficient_evidence_id"])
    abstain_label = str(data["insufficient_evidence_label"])

    if kind == "choice":
        opts = list(options or [])
        if len(opts) < 2:
            raise ValueError("choice question requires at least two options")
        opts = opts[:max_subst]
        body = f"Question: {instructions}\n\nContext:\n{context}"
        labels = [f"It is {opt}" for opt in opts] + [abstain_label]
        ids = list(opts) + [abstain_id]
        return format_prompt(body, labels, data), labels, ids

    if kind == "score":
        n_levels = int(levels or 5)
        if not 2 <= n_levels <= max_subst:
            raise ValueError(f"score levels must be between 2 and {max_subst}")
        rubric = (data.get("rubrics") or {}).get(rubric_key) if rubric_key else None
        if isinstance(rubric, dict) and isinstance(rubric.get("levels"), list) and len(rubric["levels"]) == n_levels:
            q_text = str(rubric.get("question") or instructions)
            level_labels = [str(item) for item in rubric["levels"]]
        else:
            q_text = instructions
            level_labels = _ordinal_labels(n_levels, data)
        body = f"Question: {q_text}\n\nContext:\n{context}"
        labels = level_labels + [abstain_label]
        ids = [str(i) for i in range(n_levels)] + [abstain_id]
        return format_prompt(body, labels, data), labels, ids

    if kind in ("predicate", "noul"):
        body = f"Context:\n{context}\n\nEvaluate proposition: {instructions}"
        labels = [f"true: {instructions}", f"false: not {instructions}", abstain_label]
        ids = ["true", "false", abstain_id]
        return format_prompt(body, labels, data), labels, ids

    raise ValueError(f"unsupported decision kind: {kind!r}")


def temperature_for_k(calibrator: Mapping[str, Any] | None, k: int, default_temperature: float = 1.0) -> float:
    """Resolve stratified per-k temperature or scalar fallback from calibrator.json."""
    if not calibrator:
        return float(default_temperature)
    per_k = calibrator.get("per_k")
    if isinstance(per_k, Mapping) and str(k) in per_k:
        temp = float(per_k[str(k)])
    else:
        temp = float(calibrator.get("temperature", default_temperature))
    if not math.isfinite(temp) or temp <= 0.0:
        raise RLCDMalformedOutputError(f"invalid calibration temperature: {temp!r}")
    return temp


def calibrate_logits(
    raw_logits: Sequence[float],
    calibrator: Mapping[str, Any] | None = None,
    *,
    k: int | None = None,
    default_temperature: float = 1.0,
) -> list[float]:
    """Apply temperature scaling and numerically stable softmax to candidate logits."""
    count = len(raw_logits) if k is None else int(k)
    if count <= 0 or count > len(raw_logits):
        raise RLCDMalformedOutputError(f"invalid candidate logit slice: k={count}, len={len(raw_logits)}")
    vals = [float(x) for x in raw_logits[:count]]
    if any(not math.isfinite(v) for v in vals):
        raise RLCDMalformedOutputError("model output contains non-finite logits")
    temp = temperature_for_k(calibrator, count, default_temperature=default_temperature)
    scaled = [v / temp for v in vals]
    peak = max(scaled)
    exps = [math.exp(v - peak) for v in scaled]
    total = sum(exps)
    if not math.isfinite(total) or total <= 0.0:
        raise RLCDMalformedOutputError("non-finite softmax normalizer")
    probs = [e / total for e in exps]
    if any(not math.isfinite(p) for p in probs):
        raise RLCDMalformedOutputError("non-finite calibrated probabilities")
    return probs


def _resolve_local_dir(directory: Path, cfg: Mapping[str, Any]) -> dict[str, Any]:
    if not directory.is_dir():
        raise RLCDUnavailableError(f"model directory does not exist: {directory}")
    onnx_path: Path | None = None
    for fname in cfg["onnx_filenames"]:
        cand = directory / fname
        if cand.is_file():
            onnx_path = cand
            break
    if onnx_path is None:
        raise RLCDUnavailableError(f"no ONNX model file ({', '.join(cfg['onnx_filenames'])}) in {directory}")
    tokenizer_path = directory / cfg["tokenizer_filename"]
    if not tokenizer_path.is_file():
        raise RLCDUnavailableError(f"missing {cfg['tokenizer_filename']} in {directory}")
    cal_cand = directory / cfg["calibrator_filename"]
    man_cand = directory / cfg["manifest_filename"]
    return {
        "model_id": directory.name,
        "onnx_path": str(onnx_path),
        "tokenizer_path": str(tokenizer_path),
        "calibrator_path": str(cal_cand) if cal_cand.is_file() else None,
        "manifest_path": str(man_cand) if man_cand.is_file() else None,
    }


def _looks_like_path(spec: str) -> bool:
    if spec.startswith(("/", "./", "../", "~")):
        return True
    p = Path(spec).expanduser()
    return p.is_absolute() or p.exists()


def resolve_bundle(
    model_spec: str | None = None,
    *,
    model_dir: str | Path | None = None,
    env_vars: Sequence[str] = (),
    cfg: Mapping[str, Any] | None = None,
) -> dict[str, Any]:
    """Locate local ONNX, tokenizer, and optional calibrator files without network access."""
    data = cfg or load_config()
    if model_dir is not None:
        return _resolve_local_dir(Path(model_dir).expanduser(), data)

    for var in (*env_vars, *(data.get("env_model_dir_vars") or ())):
        raw = os.environ.get(var, "").strip()
        if raw:
            return _resolve_local_dir(Path(raw).expanduser(), data)

    spec = (model_spec or "").strip() or str(data["default_repo"])
    if _looks_like_path(spec):
        return _resolve_local_dir(Path(spec).expanduser(), data)

    try:
        from huggingface_hub import hf_hub_download
    except Exception as exc:
        raise RLCDUnavailableError(f"huggingface_hub unavailable: {type(exc).__name__}") from exc

    onnx_path: str | None = None
    last_exc: Exception | None = None
    for fname in data["onnx_filenames"]:
        try:
            onnx_path = hf_hub_download(repo_id=spec, filename=fname, local_files_only=True)
            break
        except Exception as exc:
            last_exc = exc
    if not onnx_path:
        raise RLCDUnavailableError(f"weights for {spec!r} not in local cache ({type(last_exc).__name__})")

    try:
        tokenizer_path = hf_hub_download(repo_id=spec, filename=str(data["tokenizer_filename"]), local_files_only=True)
    except Exception as exc:
        raise RLCDUnavailableError(f"tokenizer for {spec!r} not in local cache ({type(exc).__name__})") from exc

    calibrator_path: str | None = None
    try:
        calibrator_path = hf_hub_download(
            repo_id=spec, filename=str(data["calibrator_filename"]), local_files_only=True
        )
    except Exception:
        calibrator_path = None

    manifest_path: str | None = None
    try:
        manifest_path = hf_hub_download(repo_id=spec, filename=str(data["manifest_filename"]), local_files_only=True)
    except Exception:
        manifest_path = None

    return {
        "model_id": spec,
        "onnx_path": onnx_path,
        "tokenizer_path": tokenizer_path,
        "calibrator_path": calibrator_path,
        "manifest_path": manifest_path,
    }


class RLCDRuntime:
    """Loaded ONNX Runtime session, compiled tokenizer, and calibrator."""

    def __init__(
        self,
        *,
        model_id: str,
        session: Any,
        encoder: Any,
        calibrator: dict[str, Any] | None,
        max_capacity_logits: int,
        cfg: dict[str, Any],
    ) -> None:
        self.model_id = model_id
        self.session = session
        self.encoder = encoder
        self.calibrator = calibrator
        self.max_capacity_logits = max_capacity_logits
        self.cfg = cfg

    def _encode_batch(self, prompts: Sequence[str]) -> tuple[Any, Any]:
        import numpy as np

        max_len = int(self.cfg["max_length"])
        pad_id = int(self.cfg["pad_token_id"])
        sep_id = int(self.cfg["sep_token_id"])

        if hasattr(self.encoder, "encode_batch"):
            encoded = self.encoder.encode_batch(list(prompts))
        else:
            encoded = [self.encoder.encode(p) for p in prompts]

        seq_ids: list[list[int]] = []
        seq_masks: list[list[int]] = []
        longest = 0
        for item in encoded:
            ids = list(item.ids)
            mask = list(item.attention_mask)
            if len(ids) > max_len:
                ids = ids[: max_len - 1] + [sep_id]
                mask = mask[: max_len - 1] + [1]
            longest = max(longest, len(ids))
            seq_ids.append(ids)
            seq_masks.append(mask)

        longest = max(longest, 1)
        input_ids = np.full((len(prompts), longest), pad_id, dtype=np.int64)
        attention_mask = np.zeros((len(prompts), longest), dtype=np.int64)
        for row_idx, (ids, mask) in enumerate(zip(seq_ids, seq_masks)):
            n = len(ids)
            input_ids[row_idx, :n] = ids
            attention_mask[row_idx, :n] = mask
        return input_ids, attention_mask

    def run_logits(self, prompts: Sequence[str]) -> list[list[float]]:
        input_ids, attention_mask = self._encode_batch(prompts)
        outputs = self.session.run(None, {"input_ids": input_ids, "attention_mask": attention_mask})
        if not outputs:
            raise RLCDMalformedOutputError("ONNX session returned no output tensors")
        logits = outputs[0]
        if getattr(logits, "ndim", 0) != 2 or logits.shape[0] != len(prompts):
            raise RLCDMalformedOutputError(f"unexpected ONNX logit tensor shape: {getattr(logits, 'shape', None)}")
        return [[float(x) for x in row] for row in logits.tolist()]


_CACHE_LOCK = threading.Lock()
_RUNTIME_CACHE: dict[tuple[str, str, str | None], RLCDRuntime] = {}


def clear_cache() -> None:
    """Drop cached ONNX sessions (useful in tests)."""
    with _CACHE_LOCK:
        _RUNTIME_CACHE.clear()


def get_runtime(
    model_spec: str | None = None,
    *,
    model_dir: str | Path | None = None,
    env_vars: Sequence[str] = (),
) -> RLCDRuntime:
    """Resolve and lazily initialize (with thread-safe caching) an RLCDRuntime."""
    cfg = load_config()
    bundle = resolve_bundle(model_spec, model_dir=model_dir, env_vars=env_vars, cfg=cfg)
    key = (bundle["onnx_path"], bundle["tokenizer_path"], bundle["calibrator_path"])
    with _CACHE_LOCK:
        cached = _RUNTIME_CACHE.get(key)
        if cached is not None:
            return cached

    try:
        import numpy as _np  # noqa: F401
        import onnxruntime as ort
        from tokenizers import Tokenizer
    except Exception as exc:
        raise RLCDUnavailableError(f"missing local inference dependency: {type(exc).__name__}") from exc

    try:
        tok = Tokenizer.from_file(bundle["tokenizer_path"])
        encoder = tok.compile() if hasattr(tok, "compile") else tok

        so = ort.SessionOptions()
        so.intra_op_num_threads = int(cfg.get("intra_op_num_threads", 4))
        so.inter_op_num_threads = int(cfg.get("inter_op_num_threads", 1))
        so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        providers = list(cfg.get("providers") or ["CPUExecutionProvider"])
        session = ort.InferenceSession(bundle["onnx_path"], sess_options=so, providers=providers)
    except Exception as exc:
        raise RLCDUnavailableError(f"failed to initialize ONNX runtime: {type(exc).__name__}") from exc

    calibrator: dict[str, Any] | None = None
    if bundle["calibrator_path"]:
        try:
            calibrator = json.loads(Path(bundle["calibrator_path"]).read_text(encoding="utf-8"))
        except Exception:
            calibrator = None

    max_capacity = int(cfg["max_supported_candidates"])
    if bundle["manifest_path"]:
        try:
            manifest = json.loads(Path(bundle["manifest_path"]).read_text(encoding="utf-8"))
            if isinstance(manifest.get("max_capacity_logits"), int) and manifest["max_capacity_logits"] > 0:
                max_capacity = int(manifest["max_capacity_logits"])
        except Exception:
            pass

    runtime = RLCDRuntime(
        model_id=bundle["model_id"],
        session=session,
        encoder=encoder,
        calibrator=calibrator,
        max_capacity_logits=max_capacity,
        cfg=cfg,
    )
    with _CACHE_LOCK:
        _RUNTIME_CACHE[key] = runtime
    return runtime


def _build_context(text: str, state: Mapping[str, Any] | None) -> str:
    if not state:
        return text
    state_json = json.dumps(state, sort_keys=True, ensure_ascii=False)
    return f"{text}\n\nState:\n{state_json}" if text else f"State:\n{state_json}"


def decide_batch(
    questions: Sequence[Mapping[str, Any]],
    *,
    text: str = "",
    state: Mapping[str, Any] | None = None,
    model_spec: str | None = None,
    model_dir: str | Path | None = None,
    env_vars: Sequence[str] = (),
) -> list[dict[str, Any]]:
    """Run one batched non-autoregressive ONNX forward pass for all questions.

    Each question mapping requires:
      - name: str
      - kind: "predicate" | "choice" | "score"
      - instructions: str
      - options: list[str] (for choice)
      - levels: int (for score, default 5)
      - rubric_key: optional str key in read-data/rlcd-decision.json rubrics
    """
    if not questions:
        return []

    runtime = get_runtime(model_spec, model_dir=model_dir, env_vars=env_vars)
    cfg = runtime.cfg
    abstain_id = str(cfg["insufficient_evidence_id"])
    default_temp = float(cfg.get("default_temperature", 1.0))
    context = _build_context(text, state)

    prompts: list[str] = []
    batch_ids: list[list[str]] = []
    for q in questions:
        prompt, _labels, ids = format_question(
            str(q["kind"]),
            str(q["instructions"]),
            context,
            options=q.get("options"),
            levels=q.get("levels"),
            rubric_key=q.get("rubric_key"),
            cfg=cfg,
        )
        if len(ids) > runtime.max_capacity_logits:
            raise ValueError(f"candidate count {len(ids)} exceeds model capacity {runtime.max_capacity_logits}")
        prompts.append(prompt)
        batch_ids.append(ids)

    t0 = time.perf_counter()
    batch_logits = runtime.run_logits(prompts)
    elapsed_ms = (time.perf_counter() - t0) * 1000.0

    results: list[dict[str, Any]] = []
    for q, raw_row, ids in zip(questions, batch_logits, batch_ids):
        k = len(ids)
        probs = calibrate_logits(raw_row, runtime.calibrator, k=k, default_temperature=default_temp)
        prob_map = dict(zip(ids, probs))
        best_idx = max(range(k), key=lambda idx: probs[idx])
        best_id = ids[best_idx]
        is_abstention = best_id == abstain_id
        p_abstain = float(prob_map.get(abstain_id, 0.0))

        row: dict[str, Any] = {
            "name": str(q["name"]),
            "kind": str(q["kind"]),
            "model_id": runtime.model_id,
            "calibrated": runtime.calibrator is not None,
            "is_abstention": is_abstention,
            "abstention_probability": p_abstain,
            "latency_ms": elapsed_ms,
        }

        kind = str(q["kind"])
        if kind in ("predicate", "noul"):
            p_true = float(prob_map.get("true", 0.0))
            p_false = float(prob_map.get("false", 0.0))
            subst_mass = p_true + p_false
            prob = (p_true / subst_mass) if subst_mass > 0.0 else 0.5
            row["probability"] = max(0.0, min(1.0, prob))
            row["probabilities"] = {"true": p_true, "false": p_false, abstain_id: p_abstain}
            row["confidence"] = max(p_true, p_false)
        elif kind == "choice":
            subst_ids = [cid for cid in ids if cid != abstain_id]
            subst_mass = sum(prob_map[cid] for cid in subst_ids)
            if subst_mass > 0.0:
                norm_probs = {cid: prob_map[cid] / subst_mass for cid in subst_ids}
            else:
                norm_probs = {cid: 1.0 / len(subst_ids) for cid in subst_ids}
            chosen = max(subst_ids, key=lambda cid: norm_probs[cid])
            row["choice"] = chosen
            row["probabilities"] = norm_probs
            row["confidence"] = float(norm_probs[chosen])
        elif kind == "score":
            n_levels = int(q.get("levels") or 5)
            subst_probs = [float(prob_map[str(i)]) for i in range(n_levels)]
            subst_mass = sum(subst_probs)
            if subst_mass > 0.0:
                norm = [p / subst_mass for p in subst_probs]
                expected = sum(i * p for i, p in enumerate(norm))
            else:
                norm = [1.0 / n_levels] * n_levels
                expected = (n_levels - 1) / 2.0
            row["score"] = max(0.0, min(float(n_levels - 1), expected))
            row["probabilities"] = {str(i): p for i, p in enumerate(norm)}
            row["confidence"] = max(norm)
        else:
            raise ValueError(f"unsupported decision kind: {kind!r}")

        results.append(row)

    return results
