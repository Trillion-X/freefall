# tell-our-own-voice-from-what-was-heard

The old `src/heard-echo.mjs` algorithms are preserved under `read-data/`. `createHeardEcho({ data, tellRows, kindChannels })` takes this account's echo policy, notification rows and current notification channel selector. It keeps both matching rules: contiguous word runs over the recent spoken union, then content words from one nearby notice. Failed or unknown speech receipts cannot become speech evidence.

`read-data/echo-suppression.json` and `evaluateAcousticEchoPolicy({ lexicalEcho, acoustic, policy })` extend this tool with DATA-driven acoustic echo suppression policy, combining lexical echo evidence with hardware/OS process-tap VQE metadata (such as `LocalVQE` Core Audio Process Tap active state, AEC convergence, ERLE dB, and speaker/mic RMS ducking ratio) without breaking existing exports.

The Workshop row takes the echo settings (`settings`) and notification rows (`notification_rows`) only as input; it reads no records. The caller supplies the notices actually kept by its account and the capture time. The answer names matched speech evidence; the inbound owner retains the captured words as generated context.

`ports/heard-echo.json` preserves source provenance; `test/` covers fragments, digit words, unknown/failed receipts, short-window word matching, cross-notice refusal, caller isolation, and DATA-driven acoustic echo policy / Core Audio Process Tap (`LocalVQE`) barge-in and suppression rules.
