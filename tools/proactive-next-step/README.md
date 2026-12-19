# proactive-next-step

Personal, local-first proactive suggestion engine (PAI 1.5 pattern, built on Trillion's canonical `drive-the-screen/put-item` and `keep-and-wake-ai-sessions-on-this-computer/dispatch-or-spawn` owners).

## What it does
1. **Redacts PII locally** (`redactScreenContext`) before any model reads screen text.
2. **Skips off-limits apps, unchanged screens, and active cooldowns** (`shouldPropose`).
3. **Fences screen text as DATA** inside `<screen_content>...</screen_content>` (`buildPromptPayload`) so on-screen prompt injections cannot become instructions.
4. **Proposes at most one high-confidence next step** via a local model (`proposeNextStep`, abstaining below `min_confidence`), emits a canonical `put-item` suggestion card (`buildSuggestionPutRequest`, `kind: "suggestion"`, `persistence: "until_cleared"`), and **architecturally refuses execution** until an explicit approval decision arrives (`approveSuggestion`).
