# tools/person-profile/

Unified Multimodal Actor Profiles (`V80-4`).

Every actor (human, AI, service) shares ONE canonical DATA profile schema — `actor_kind` is a recorded fact, never a second system. Holds identity, Nuraphone-style harmonic voice signature + local TTS engine config (including Apache-2.0 `caramel-2` MLX 1.1B, 48 kHz, 6 tones, `<p:ms>` pauses, `0.2s` TTFA), silent-speech model reference linked to canonical `tool:read-silently-mouthed-words-from-headphone-motion`, face/gaze affine calibration + accuracy receipt, preconfigured & user-custom editable gesture bindings, talk shortcut (`⌥X`, `Fn`, `⌥Space`), and returnable re-calibratable setup state read as ONE source of truth by both Onboarding and Settings.

## Files

| File | Purpose |
|---|---|
| `what-this-tool-does-and-how-to-run-it.json` | Canonical Trillion tool card (`tool:person-profile`). |
| `read-data/profile-schema.json` | Pure DATA schema, returnable setup definitions, default gesture bindings, and local TTS engine configs (including `caramel-2`). |
| `do-work/person-profile.mjs` | Pure ESM module + CLI entrypoint (`create`, `update-calibration`, `set-gesture`, `list-setups`, `validate`, `tts-config`). |
| `test/person-profile.test.mjs` | Node test suite covering human & AI profiles, all 5 calibrations, re-calibration, `caramel-2` config, custom gestures, returnable setups, and fail-closed validation. |
| `part.json` | Declares public module entrypoints. |
