# tools/route-model-calls/

Which model route each kind of call takes (its reader src/model-routes.mjs is held).

Moved here byte for byte from Trillion-X/trillion by `tools/move-code-between-trees`; `moved-from.json` names each file's source path and commit and the identity of its bytes there and here. Trillion-X/trillion imports these files from this package. The folder keeps the source tree's own paths under it, so the files import each other as they did.

## Moved from old trillion main (5dc302be)

Byte for byte under their old paths, only import paths changed; `moved-from.json` names each.

| Old path | Here | Status |
|---|---|---|
| `src/model-waits.mjs` | `src/model-waits.mjs` | loads here |
| `test/model-waits-continuation.test.mjs` | `test/model-waits-continuation.test.mjs` | runs here: 6/6 pass |

## Moved from ai-command-center (hooks-small-trio, Dec 4 2026)

| Old path (ai-command-center) | Here | What it is |
|---|---|---|
| `.claude/hooks/consult-model.py` | `src/consult-model.py` | Bounded, read-only model advice over the local proxy: counts tokens, reserves cost, serializes calls, records usage without prompts or answers. `python3 tools/route-model-calls/src/consult-model.py --model argon --prompt-file FILE` |
| `.claude/hooks/__tests__/consult-model.test.py` | `test/consult-model.test.py` | Budget, privacy and routing checks without any paid call; it also runs ai-command-center's hook dispatcher to prove both harnesses receive the consultation context. |

The policy DATA (its `model-consultations` file) and the hooks' shared lib (`control_data`) stay in the ai-command-center checkout (`AI_COMMAND_CENTER`, else `dev/ai-command-center` in the home folder), read there through `control_data.read_named_data` (`ROOT` in the program). `tools/ask-a-small-model-for-a-verdict` calls this program as its hosted-model route.

## The hot path of a person's words

`src/model-routes.json` row `answer-a-persons-message` names every model between the person's last word and the first sound of a reply, so a caller (Freefall, the phone, any surface) names none itself: `turn` (has the person finished: smart-turn v3.2 asked at each quiet point in `ask_after_quiet_ms`), `about` (which actors the line is about: a static embedding ranking only the `talking_with` actors the person last spoke to), `hearing` (speech to text of the whole line at the first quiet point), `first_sound` (a short acknowledgement already made in the answering actor's voice), then `router` and `answerer`. `facts.hot_path` holds every candidate's measured ms and accuracy on 30 of the person's own lines (Freefall `scripts/bench_hot_path.py`, `benchmarks/hot-path-candidates.json`); a better candidate is chosen by measuring it there and changing this row.

## Model provider adapters (V54, moved from Freefall src/freefall/providers)

`src/providers/` holds the provider adapters that call a model over HTTP (httpx only): `base.py` (the Provider contract, `ProviderError`, `StreamTiming`, retry classification), `_http.py` (pooled client, SSE reader), `gemini.py` (Gemini `streamGenerateContent`). Shared pieces: `call_types.py` (`Message`, `Frame`, `ToolSpec`, owned here), `redact.py` (scrubs keys from errors and text; the caller names its key env vars with `set_key_envs`), `loopback.py` (`is_loopback`).

Moved byte for byte from Freefall `src/freefall/redact.py`, `providers/base.py`, `providers/_http.py`, `providers/gemini.py`; only imports and `_secret_env_names` changed (it read Freefall's config; now the caller passes its table through `set_key_envs`). The caller builds a provider with its own key and base URL; Freefall keeps the `create()` that reads its config.

Proof (Dec 18 2026, 01:20 CST): one real Gemini call through this copy, reply `pong`, wall 2277 ms, `python3 -I` with the key on stdin from the vault reader.

## Universal Agent Harnesses & BYO Models/Providers (V80-7)

- `read-data/agent-harnesses.json`: DATA-driven catalog of 17 agent harnesses (`claude-code`, `codex`, `antigravity`, `t3-code`, `opencode`, `pi`, `hermes`, `cursor`, `windsurf`, `cline`, `roo-code`, `aider`, `goose`, `zed-acp`, `mastra`, `custom-mcp`, `custom-acp`) with categories, binaries, macOS `.app` bundles, supported protocols, status args, connect hints, and socket env vars.
- `read-data/byo-providers.json`: DATA-driven catalog of 15 BYO model provider templates (local, cloud, and custom OpenAI-compatible/Anthropic/Gemini).
- `do-work/harnesses-and-byo.mjs`: Non-invasive harness probing (`listHarnesses`) and fail-closed BYO model validation/store operations (`listByoProviderTemplates`, `validateCustomModelEntry`, `upsertCustomModel`, `removeCustomModel`) plus JSON stdin/stdout CLI. Loopback-only `http://`, `https://` for remote hosts, and zero inline secrets (Keychain/vault `api_key_ref` only).
- `test/harnesses-and-byo.test.mjs`: Self-contained `node --test` suite covering catalogs, probing, URL/secret validation, immutable CRUD, and CLI verbs.

## Full Canonical Provider Adapter Suite (V80-20C)

- `src/providers/`: brand-free streaming HTTP and WebSocket provider adapters (`base.py`, `_http.py`, `_runtime.py`, `anthropic.py`, `chatgpt.py`, `deepseek.py`, `fake.py`, `gemini.py`, `gemini_computer_use.py`, `gemini_live.py`, `openai_compatible.py`, `openai_realtime.py`, `openai_responses.py`, `openrouter.py`, `vercel.py`) with KV-cache prefix canonicalization (`canonical_tools`, `canonical_json_value`, `prompt_cache_key_for`) and host runtime dependency injection (`configure(...)`).
- `test/test_providers_canonical.py`: standalone `pytest` suite covering all 15 provider submodules, payload builders, KV-cache canonicalization, action translation, and the `muse-glimmer-local` BYO preset.
