# Formal Verification Proofs — `check-an-action-before-an-ai-takes-it`

Formal proofs written in **AnTT** and **Rattle** (`anthropics/rattle`) for the exclusive acting-lock mutual exclusion invariants mirroring `do-work/one_actor_at_a_time.py` and `read-data/acting-lock.json`.

## Proved Safety Invariants (`src/Lib.antt` — 0 axioms, 0 holes)

1. **`mutual_exclusion`**: At most one actor holds the lock at any time (`Holds l a → Holds l b → a ≡ b`).
2. **`unlocked_has_no_holder`**: When `holder == 0`, no actor satisfies `Holds`.
3. **`acquire_succeeds_when_free`**: Acquiring a free lock with `caller > 0` succeeds (`1`) and makes `caller` the unique holder.
4. **`acquire_fails_when_other_holds` & `acquire_fails_when_held`**: Non-blocking `acquire` fails (`0`) whenever another actor holds the lock, leaving the existing owner untouched.
5. **`acquire_fails_for_zero_actor`**: Invalid/zero actor (`0`) can never acquire the lock.
6. **`release_by_non_holder_preserves_lock`**: Releasing from any actor `caller ≠ owner` returns `0` and NEVER clears or mutates the owner's lock.
7. **`release_by_holder_clears_lock`**: Releasing from the current holder cleanly unlocks (`holder = 0`, returns `1`).
8. **`can_act_iff_holder_and_not_tripped`**: `can_act l caller kill_tripped ≡ 1 ↔ Holds l caller × kill_tripped ≡ 0`.
9. **`can_act_denied_when_tripped` & `can_act_denied_for_non_holder`**: Returns `0` whenever the kill switch is tripped or the caller is not the holder.
10. **`can_act_unique_actor`**: If two actors are simultaneously permitted by `can_act`, they must be identical (`a ≡ b`).

## Layout

- `antt-project.json`, `src/Lib.antt` — Self-contained AnTT proof project checked directly by `antt check --no-cache` and rechecked by the standalone kernel `antt-core` (on Linux x86-64 CI with `--kernel both`).
- `rattle/` — Matching `anthropics/rattle` crate (`BUILD.bazel`, `src/lib.rt`, `specs/Lib.antt`, `proofs/Lib.antt`).

## Running Verification

```bash
antt check --no-cache tools/check-an-action-before-an-ai-takes-it/proofs
antt print tools/check-an-action-before-an-ai-takes-it/proofs/src/Lib.antt > /tmp/acting_lock.core.antt
antt-core --allow-native-ext nat \
  --show acting_lock_proofs.mutual_exclusion \
  --show acting_lock_proofs.release_by_non_holder_preserves_lock \
  --show acting_lock_proofs.can_act_iff_holder_and_not_tripped \
  /tmp/acting_lock.core.antt
```
