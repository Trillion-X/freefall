# Formal Verification Proofs — `stop-everything-an-ai-is-doing`

Formal proofs written in **AnTT** and **Rattle** (`anthropics/rattle`) for the pure-logic kill-switch safety invariants mirroring `do-work/kill_switch.py` and `read-data/kill-switch.json`.

## Proved Safety Invariants (`src/Lib.antt` — 0 axioms, 0 holes)

1. **`tripped_denies_all_actions`**: Once `tripped != 0`, `admit_action s actor action ≡ 0` for every actor and every action.
2. **`admit_action_iff_not_tripped`**: `admit_action s actor action ≡ 1 ↔ s.tripped ≡ 0`.
3. **`admit_action_actor_independent`**: `admit_action` never branches on actor or action identity (every actor obeys the same stop).
4. **`trip_sets_tripped` & `trip_denies_all_actions`**: Calling `trip` latches `tripped != 0` and immediately denies all actions.
5. **`double_escape_within_window_trips`**: Two Esc key-downs within `window_ms` always trip the kill switch.
6. **`on_escape_never_clears_trip`**: Latch monotonicity — once tripped, subsequent `on_escape` events never clear the trip state.
7. **`unauthorized_reset_preserves_trip` & `unauthorized_reset_still_denies`**: `reset s 0` never clears a tripped switch and keeps every action denied.
8. **`authorized_reset_clears_trip` & `authorized_reset_allows_actions`**: An authorized explicit reset (`authorized != 0`) clears `tripped = 0` and `has_last_esc = 0` cleanly and restores admission.

## Layout

- `antt-project.json`, `src/Lib.antt` — Self-contained AnTT proof project checked directly by `antt check --no-cache` and rechecked by the standalone kernel `antt-core` (on Linux x86-64 CI with `--kernel both`, exercising both the main kernel and the Lean-verified `kernels/proved` kernel).
- `rattle/` — Matching `anthropics/rattle` crate (`BUILD.bazel`, `src/lib.rt`, `specs/Lib.antt`, `proofs/Lib.antt`) with `#![targets("x86_64-linux")]`, `#[total]`, and `ensures` contracts.

## Running Verification

```bash
antt check --no-cache tools/stop-everything-an-ai-is-doing/proofs
antt print tools/stop-everything-an-ai-is-doing/proofs/src/Lib.antt > /tmp/kill_switch.core.antt
antt-core --allow-native-ext nat \
  --show kill_switch_proofs.tripped_denies_all_actions \
  --show kill_switch_proofs.authorized_reset_clears_trip \
  /tmp/kill_switch.core.antt
```
