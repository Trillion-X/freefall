# tools/let-an-ai-write-a-guided-tour-for-the-moment/

Capability-aware AI-conjured live guided tours (`V80-3`).

Instead of shipping static hardcoded tutorials that rot as capabilities evolve, any AI reads the installed tool cards (`what-this-tool-does-and-how-to-run-it.json`) together with the active person profile (`tools/person-profile`) and live moment context, conjures 2-3 personally applicable live demos, compiles & validates them fail-closed into canonical `tools/guided-tours` `walkthrough-definition` records, and files them into a returnable category (`onboarding`, `whats-new`, `voice-and-gestures`, `multiplayer`, `custom`).

## Files

| File | Purpose |
|---|---|
| `what-this-tool-does-and-how-to-run-it.json` | Canonical Trillion tool card (`tool:let-an-ai-write-a-guided-tour-for-the-moment`). |
| `read-data/tour-authoring-prompt.json` | Pure DATA prompt directives, allowed returnable categories, canonical `advance_condition` ops, safe demo kinds, and fail-closed safety rules. |
| `do-work/compose-moment-tour.mjs` | Pure ESM module + CLI entrypoint (`discover`, `brief`, `compile`). |
| `test/compose-moment-tour.test.mjs` | Node test suite verifying capability discovery, brief generation, fail-closed compilation, and `tools/guided-tours` round-trip execution. |
| `part.json` | Declares public module entrypoints. |

## Provenance

Replaces the un-wired Workshop backlog stub (`tools/let-an-ai-write-a-guided-tour-for-the-moment/moved-from.json`) with a capability-aware, zero-splinter canonical tool in `Trillion-X/tool-registry`.
