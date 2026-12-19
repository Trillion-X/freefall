# Formal Verification Proofs — `share-cursors-between-people-and-computers`

Formal proofs written in **AnTT** and **Rattle** (`anthropics/rattle`) for the fail-closed space-layer ACL invariants mirroring `do-work/space_layer.py`.

## Proved Safety Invariants (`src/Lib.antt` — 0 axioms, 0 holes)

1. **`can_write_iff_owner_or_valid_write_grant`**: `can_write_layer caller owner active level ≡ 1` iff `0 < caller` AND (`caller ≡ owner` OR (`active ≡ 1` AND `GRANT_WRITE ≤ level ≤ GRANT_OWNER`)).
2. **`owner_can_write`**: A valid layer owner (`0 < caller × caller ≡ owner`) is always allowed to write.
3. **`explicit_write_grant_allows`**: Any valid caller with an active write/owner grant (`active = 1`, `GRANT_WRITE ≤ level ≤ GRANT_OWNER`) is allowed to write.
4. **`missing_grant_fails_closed`**: Missing grant (`GRANT_NONE = 0`) always fails closed (`0`) for non-owners.
5. **`inactive_or_revoked_grant_fails_closed`**: Any revoked, lapsed, left, or unknown-state grant (`active ≠ 1`) always fails closed (`0`) for non-owners.
6. **`read_only_grant_fails_closed`**: Read-only / subscriber grant (`GRANT_READ = 1`) always fails closed (`0`) for non-owners.
7. **`unknown_grant_level_fails_closed`**: Unknown / out-of-range grant levels (`level > GRANT_OWNER`) always fail closed (`0`) for non-owners.
8. **`zero_caller_always_fails_closed`**: Anonymous / missing caller (`caller = 0`) always fails closed (`0`), even if `owner = 0`.
9. **`write_implies_owner_or_ge_write`**: Any admitted write guarantees `caller ≡ owner` or `GRANT_WRITE ≤ level`.
10. **`actor_kind_is_not_an_auth_branch`**: Universal-actor neutrality — `actor_kind` (person, AI, script) never alters the ACL decision.

## Layout

- `antt-project.json`, `src/Lib.antt` — Self-contained AnTT proof project checked directly by `antt check --no-cache` and rechecked by the standalone kernel `antt-core` (on Linux x86-64 CI with `--kernel both`).
- `rattle/` — Matching `anthropics/rattle` crate (`BUILD.bazel`, `src/lib.rt`, `specs/Lib.antt`, `proofs/Lib.antt`).

## Running Verification

```bash
antt check --no-cache tools/share-cursors-between-people-and-computers/proofs
antt print tools/share-cursors-between-people-and-computers/proofs/src/Lib.antt > /tmp/space_layer_acl.core.antt
antt-core --allow-native-ext nat \
  --show space_layer_acl_proofs.can_write_iff_owner_or_valid_write_grant \
  --show space_layer_acl_proofs.missing_grant_fails_closed \
  --show space_layer_acl_proofs.unknown_grant_level_fails_closed \
  --show space_layer_acl_proofs.actor_kind_is_not_an_auth_branch \
  /tmp/space_layer_acl.core.antt
```
