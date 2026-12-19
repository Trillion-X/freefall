# check-an-action-before-an-ai-takes-it

Canonical action safety gate, exclusive acting lock, egress allow-listing, and typed decision engine.

## Components

- `do-work/one_actor_at_a_time.py` + `read-data/acting-lock.json`: Exclusive per-computer file lock (`flock` / `msvcrt.locking`) so only one actor drives input at a time.
- `do-work/rlcd_decision.py` + `read-data/rlcd-decision.json`: Calibrated local non-autoregressive GLiClass ModernBERT ONNX decision engine (`CPUExecutionProvider`, stratified temperature scaling, zero network calls).
- `do-work/check_an_action/`:
  - `gate.py`: Fail-closed `SafetyGate` (`allow` / `confirm` / `deny`), `Verdict`, `TypedLine`, fast-path ordinary text-field allow, risky-element floors, quit/close/send/delete shortcut guards, and shell deny delegation to `judge-a-shell-command-before-it-runs`.
  - `egress.py`: Provider, decider, and STT egress allow-listing (`check`, `is_local`, `stt_is_local`, `keep_local`, `keep_unnamed_local`).
  - `base.py`: Typed decision contract (`Question`, `Answer`, `Decider`, `MalformedDecision`, and standard question builders).
  - `local.py`: Multilingual offline heuristic decider (`LocalDecider`, `risky`, `imperative`, `normalize`, `readings`).
  - `structured.py`: Portable JSON fallback (`StructuredDecider`) and shared answer validation (`validate`, `answers`, `canonical_json_value`).
  - `rlcd.py`: Async `RLCDDecider` adapter calling `do-work/rlcd_decision.py` with fail-closed fallback to `LocalDecider`.
  - `gemini_decisions.py`, `openai_decisions.py`, `jev.py`, `nemotron.py`, `fake.py`: Remote and scripted decision backends.
  - `registry.py`: `DECIDERS` map and `get_decider()` factory.

## Running tests

```bash
pytest test/
```
