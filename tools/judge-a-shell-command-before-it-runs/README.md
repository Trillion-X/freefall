# judge-a-shell-command-before-it-runs

Judges shell text before an AI runs it: the deny and ask rules for a typed shell line (`do-work/shell_text.py`, `SafetyGate.text_rules` in Freefall), and reads a confirmation from the terminal without keys typed before the prompt (`do-work/terminal_input.py`, `ask_line`).

Carried from Freefall src/freefall/safety/gate.py (the shell-text region, 87 top-level statements) and src/freefall/safety/terminal.py, at Freefall origin/main cb9561a. Policy patterns are carried as written; moving them to read-data is the next step.
