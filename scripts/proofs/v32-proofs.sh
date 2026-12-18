#!/bin/sh
# V32 proof runners for the Freefall voice plan (talking-with-every-ai-fast-and-true-plan.md, section V32).
#
# One subcommand per proof. Each runs its real action once, reads the rows back, prints the readback with its
# milliseconds, and prints PASS or FAIL with the row it read. Nothing here reads, prints or writes a key.
#
#   p1   one line to a named AI while the other AIs keep working          (fixture actors, this Mac)
#   p2   two conversations at once                                         (fixture actors, this Mac)
#   p3   a hand-out to every live AI, and a refused hand-out               (fixture actors, this Mac)
#   p4   milliseconds per actor, read back as numbers                      (fixture actors, this Mac)
#   dry  p1 to p4 plus the stop-phrase check, the part runnable with no person and no installed build
#   g1   talk over the reply three times in a row         (installed build; the person at the Mac)
#   g2   "sing happy birthday, then I cut you off"        (installed build; the person at the Mac)
#   g3   words said during a barge-in are kept            (installed build; the person at the Mac)
#   g4   a spoken stop ("that's stop now") stops it       (installed build; the person at the Mac)
#   u1   type a message in the app's UI, read the reply row back   (installed build; the person at the Mac)
#
# The sentences the person says for each live proof are in scripts/proofs/V32-SAY-ME.md.
# Environment (optional):
#   FREEFALL_V32_ACTORS   JSON array of the live actor rows for p1 to p4 (default: fixture actors, see fixture-route.sh)
#   FREEFALL_DATA_DIR     the brain's data folder (default ~/.freefall; conversation rows and timing rows live under it)
#   FREEFALL_BRAIN_LOG    the brain's log (default ~/Library/Logs/Freefall/brain.log)
#   V32_WAIT_S            seconds a live proof waits for its rows (default 180)
#   PERSON_HEARD          g2 only: yes or no, what the person heard when he cut in (his ear is the judge)
#   V32_BARGE_WORDS       g3 only: the words the person says during his cut-in (default: the blue cup is on the left)
#   V32_TYPED_WORDS       u1 only: the words the person types into the app (default: V32 typed check)

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
PY="uv run --quiet --project $REPO python -I"
ROUTE="$HERE/fixture-route.sh"
LOG=${FREEFALL_BRAIN_LOG:-$HOME/Library/Logs/Freefall/brain.log}
DATA=${FREEFALL_DATA_DIR:-$HOME/.freefall}
WAIT=${V32_WAIT_S:-180}

stamp() { date '+%H:%M:%S %Z'; }

usage() {
    echo "usage: sh scripts/proofs/v32-proofs.sh p1|p2|p3|p4|p5|dry|g1|g2|g3|g4|u1"
    echo "  p1-p4 and dry run on this Mac with fixture actors; g1-g4 and u1 need the installed build and the person."
    exit 2
}

# verdict STATUS ID WORDS: PASS (0) or FAIL (1) with the readback it rests on.
verdict() {
    if [ "$1" -eq 0 ]; then
        echo "PASS $2 ($(stamp)): $3"
    else
        echo "FAIL $2 ($(stamp)): $3"
    fi
    return "$1"
}

# A fresh work folder with the fixture actors (no key, no model): Ada, Bo and Cy answer, Dee has no route here.
fresh_work() {
    WORK=$(mktemp -d "${TMPDIR:-/tmp}/v32-proof.XXXXXX")
    ANS="$WORK/answers.jsonl"
    : > "$ANS"
    if [ -n "${FREEFALL_V32_ACTORS:-}" ]; then
        ACTORS=$FREEFALL_V32_ACTORS
    else
        ACTORS="$WORK/actors.json"
        cat > "$ACTORS" <<EOF
[
 {"name": "Ada", "chat": "chat-a", "computer": "this Mac", "working_on": "editing the Premiere Pro timeline for the launch video", "route": ["sh", "$ROUTE", "Ada"]},
 {"name": "Bo", "chat": "chat-b", "computer": "this Mac", "working_on": "writing release notes", "route": ["sh", "$ROUTE", "Bo"]},
 {"name": "Cy", "chat": "chat-c", "computer": "this Mac", "working_on": "building title animations in motion graphics", "route": ["sh", "$ROUTE", "Cy"]},
 {"name": "Dee", "chat": "chat-d", "computer": "this Mac", "working_on": "reviewing the billing code", "route": ["freefall-v32-no-such-route"]}
]
EOF
    fi
}

# One call of the fan-out module (the code the talk tool's fan-out runs), writing rows to $ANS.
fan() {
    $PY -m freefall.server.fan_out --actors "$ACTORS" --answers "$ANS" --wait 20 "$@"
}

# Count of rows of one kind in $ANS.
count_kind() {
    grep -c "\"kind\": \"$1\"" "$ANS" || true
}

# The readback table: kind, actor, status, ms for every row, then the raw rows.
readback() {
    echo "readback $(stamp), $ANS:"
    sed -n 's/.*"kind": "\([^"]*\)", "actor": "\([^"]*\)".*"status": "\([^"]*\)".*"ms": \([0-9]*\).*/  \1 \2 \3 \4 ms/p' "$ANS"
    sed 's/^/  raw /' "$ANS"
}

# The ms of each row of one kind, one per line.
ms_of() {
    grep "\"kind\": \"$1\"" "$ANS" | sed -n 's/.*"ms": \([0-9]*\).*/\1/p'
}

# The actor of each row of one kind, one per line.
actors_of() {
    grep "\"kind\": \"$1\"" "$ANS" | sed -n 's/.*"actor": "\([^"]*\)".*/\1/p'
}

# The rows of one kind whose status is answered.
answered_of() {
    grep "\"kind\": \"$1\"" "$ANS" | grep -c '"status": "answered"' || true
}

p1() {
    fresh_work
    echo "P1 one line to a named AI while the other AIs keep working ($(stamp))"
    printf '%s\n' '["SLOW task one for Ada", "SLOW task two for Bo", "SLOW task three for Cy"]' > "$WORK/tasks.json"
    fan hand-out "$WORK/tasks.json" > "$WORK/hand.out" 2>&1 &
    hand=$!
    sleep 3
    fan ask "Ada, what time is it" > "$WORK/ask.out" 2>&1
    if kill -0 "$hand" 2>/dev/null; then busy=yes; else busy=no; fi
    tasks_then=$(count_kind task)
    echo "readback right after the named answer ($(stamp)):"
    readback
    wait "$hand"
    echo "readback after the hand-out ends ($(stamp)):"
    readback
    ask_status=$(grep '"kind": "answer"' "$ANS" | grep -o '"status": "[^"]*"' | head -1)
    ask_ms=$(ms_of answer | head -1)
    answers=$(count_kind answer)
    tasks_end=$(answered_of task)
    echo "P1 facts: answer rows $answers (actor $(actors_of answer | head -1)), $ask_status, ms $ask_ms; hand-out still running when the answer was read: $busy; task rows at that moment: $tasks_then; answered task rows at the end: $tasks_end"
    if [ "$answers" -eq 1 ] && [ "$(actors_of answer | head -1)" = "Ada" ] && [ "$ask_status" = '"status": "answered"' ] \
        && [ "${ask_ms:-99999}" -lt 2000 ] && [ "$busy" = yes ] && [ "$tasks_then" -eq 0 ] && [ "$tasks_end" -eq 3 ]; then
        verdict 0 p1 "Ada alone answered in ${ask_ms} ms while the three SLOW tasks were still running; the three task rows then ended answered"
    else
        verdict 1 p1 "the rows read above do not show one named answer during the hand-out"
    fi
}

p2() {
    fresh_work
    echo "P2 two conversations at once ($(stamp))"
    start=$(date +%s)
    fan ask "Ada, SLOW hello from chat A" > "$WORK/a.out" 2>&1 &
    first=$!
    fan ask "Bo, SLOW hello from chat B" > "$WORK/b.out" 2>&1 &
    second=$!
    wait "$first"
    wait "$second"
    end=$(date +%s)
    readback
    answered=$(answered_of answer)
    span=$((end - start))
    echo "P2 facts: answered answer rows $answered; chats in rows: $(grep -o '"chat": "[^"]*"' "$ANS" | sort | tr '\n' ' '); wall time of both runs ${span} s (each SLOW run is 6 s; one after the other would take 12 s or more)"
    if [ "$answered" -eq 2 ] && [ "$span" -lt 10 ] && grep -q '"chat": "chat-a"' "$ANS" && grep -q '"chat": "chat-b"' "$ANS"; then
        verdict 0 p2 "two chats answered together in ${span} s"
    else
        verdict 1 p2 "the rows read above do not show two chats answered together"
    fi
}

# The real brain (freefall serve) on the fixture actors: its own data folder, its fan-out rows in it. The brain reads its
# actor rows from FREEFALL_ACTORS_FILE (the fixtures), never from the AI sessions on this computer.
BRAIN_PORT=${V32_BRAIN_PORT:-8797}

brain_up() {
    fresh_work
    DATAD="$WORK/data"
    ANS="$DATAD/fan-out/answers.jsonl"
    mkdir -p "$DATAD"
    # A port something else already answers on would be a different server: refuse it rather than talk to it.
    if nc -z 127.0.0.1 "$BRAIN_PORT" 2>/dev/null; then
        echo "port $BRAIN_PORT already answers on this computer (another process); set V32_BRAIN_PORT to a free port"
        return 1
    fi
    FREEFALL_ACTORS_FILE="$ACTORS" FREEFALL_DATA_DIR="$DATAD" \
        uv run --quiet --project "$REPO" --extra local-stt freefall serve --port "$BRAIN_PORT" > "$WORK/brain.log" 2>&1 &
    BRAIN=$!
    end=$(($(date +%s) + 90))
    until nc -z 127.0.0.1 "$BRAIN_PORT" 2>/dev/null; do
        if [ "$(date +%s)" -ge "$end" ] || ! kill -0 "$BRAIN" 2>/dev/null; then
            echo "the brain did not start: $(tail -3 "$WORK/brain.log")"
            return 1
        fi
        sleep 1
    done
    echo "brain up on port $BRAIN_PORT (pid $BRAIN), data folder $DATAD, fixture actor rows $ACTORS"
}

brain_down() {
    kill "$BRAIN" 2>/dev/null
    wait "$BRAIN" 2>/dev/null
}

# brain_say WAIT LINE...: types each line to the brain and prints its error events, then waits WAIT seconds.
brain_say() {
    uv run --quiet --with websockets==15.0.1 python -I "$HERE/brain_client.py" "ws://127.0.0.1:$BRAIN_PORT/v1/session" "$@"
}

p3() {
    echo "P3 a hand-out to every live AI, through the real brain ($(stamp))"
    if ! brain_up; then verdict 1 p3 "the brain did not start"; return 1; fi
    brain_say 6 "hand out: task for Ada | task for Bo | task for Cy" > "$WORK/hand.out" 2>&1
    readback
    tasks=$(count_kind task)
    names=$(actors_of task | sort | tr '\n' ' ')
    dee=$(grep -c '"actor": "Dee"' "$ANS" || true)
    before=$(wc -l < "$ANS" | tr -d ' ')
    brain_say 3 "hand out: task a | task b | task c | task d" > "$WORK/refuse.out" 2>&1
    after=$(wc -l < "$ANS" | tr -d ' ')
    refused=$(grep -c '"code": "hand_out_refused"' "$WORK/refuse.out" || true)
    brain_down
    echo "P3 facts: task rows $tasks; actors $names; rows for Dee (no route on this Mac): $dee"
    echo "P3 refusal, four tasks for three live AIs: refusal events $refused; rows before $before, after $after; message: $(grep -o '"message": "[^"]*"' "$WORK/refuse.out" | head -1)"
    if [ "$tasks" -eq 3 ] && [ "$names" = "Ada Bo Cy " ] && [ "$dee" -eq 0 ] \
        && [ "$refused" -ge 1 ] && [ "$before" -eq "$after" ]; then
        verdict 0 p3 "the real brain made three task rows, one per live AI; the four-task hand-out was refused and wrote nothing"
    else
        verdict 1 p3 "the rows read above do not show one task per live AI with a refused mismatch"
    fi
}

p4() {
    echo "P4 milliseconds per actor, through the real brain ($(stamp))"
    if ! brain_up; then verdict 1 p4 "the brain did not start"; return 1; fi
    brain_say 12 "Ada, Bo, Cy, SLOW check" > "$WORK/ms.out" 2>&1
    brain_down
    readback
    per=$(grep '"kind": "answer"' "$ANS" | sed -n 's/.*"actor": "\([^"]*\)".*"ms": \([0-9]*\).*/\1=\2 ms/p' | tr '\n' ' ')
    echo "P4 facts: per actor: $per"
    n=$(answered_of answer)
    numeric=$(grep '"kind": "answer"' "$ANS" | grep -c '"ms": [0-9]' || true)
    if [ "$n" -eq 3 ] && [ "$numeric" -eq 3 ]; then
        verdict 0 p4 "the real brain answered three actors, each with its own ms: $per"
    else
        verdict 1 p4 "the rows read above do not give a numeric ms for each of the three actors"
    fi
}

p5() {
    echo "P5 one unaddressed spoken line reaches the AIs whose work it fits, through the real brain ($(stamp))"
    if ! brain_up; then verdict 1 p5 "the brain did not start"; return 1; fi
    brain_say 8 "spoken:hey I want you to add a title card to the Premiere timeline" > "$WORK/say.out" 2>&1
    brain_down
    readback
    got=$(actors_of answer | sort | tr '\n' ' ')
    echo "P5 facts: answer rows for: $got (Ada works on the Premiere timeline, Cy on title animations, Bo and Dee do not fit)"
    if [ "$got" = "Ada Cy " ]; then
        verdict 0 p5 "the line reached Ada and Cy, the two AIs whose work it fits, and no other"
    else
        verdict 1 p5 "the rows read above do not show the line reaching exactly the fitting AIs"
    fi
}

# The brain's own stop test on a phrase: prints True or False.
stop_check() {
    $PY -c 'import sys; from freefall.audio.utterance import is_stop; print(is_stop(sys.argv[1]))' "$1"
}

dry() {
    failed=0
    p1 || failed=1
    p2 || failed=1
    p3 || failed=1
    p4 || failed=1
    phrase="that's stop now"
    echo "STOP phrase check (the brain's is_stop, utterance.py): \"$phrase\" -> $(stop_check "$phrase") (hearing.json stop_phrases holds \"stop now\")"
    return "$failed"
}

# Live proofs: mark where the brain's log and today's conversation rows end, then read only what came after.
mark() {
    LOG_OFF=$(wc -c < "$LOG" 2>/dev/null | tr -d ' ')
    [ -n "$LOG_OFF" ] || LOG_OFF=0
    CONV_FILE="$DATA/conversation/$(date +%Y-%m-%d).jsonl"
    CONV_OFF=$(wc -l < "$CONV_FILE" 2>/dev/null | tr -d ' ')
    [ -n "$CONV_OFF" ] || CONV_OFF=0
    echo "marked $(stamp): brain log $LOG (from byte $LOG_OFF), conversation rows $CONV_FILE (from line $CONV_OFF)"
}

new_log() {
    tail -c "+$((LOG_OFF + 1))" "$LOG" 2>/dev/null
}

new_conv() {
    tail -n "+$((CONV_OFF + 1))" "$CONV_FILE" 2>/dev/null
}

# wait_for PATTERN N SOURCE: until SOURCE has at least N lines matching PATTERN, or V32_WAIT_S passes.
wait_for() {
    end=$(($(date +%s) + WAIT))
    while :; do
        got=$("$3" | grep -Ec "$1" || true)
        if [ "$got" -ge "$2" ]; then return 0; fi
        if [ "$(date +%s)" -ge "$end" ]; then return 1; fi
        sleep 1
    done
}

talk_over='talk(ed|ing) over a line'

g1() {
    mark
    echo "G1 talk over the reply three times in a row ($(stamp)): the person says the three cut-ins in V32-SAY-ME.md, each while a reply plays."
    wait_for "$talk_over" 3 new_log
    echo "readback: brain log lines since the mark:"
    new_log | grep -E 'talk|mic:|speak' | sed 's/^/  /'
    echo "readback: the person's rows since the mark:"
    new_conv | grep '"speaker": "person"' | sed 's/^/  /'
    cutins=$(new_log | grep -Ec "$talk_over" || true)
    persons=$(new_conv | grep -c '"speaker": "person"' || true)
    if [ "$cutins" -ge 3 ] && [ "$persons" -ge 3 ]; then
        verdict 0 g1 "$cutins talk-over stops and $persons of his lines kept"
    else
        verdict 1 g1 "$cutins talk-over log lines and $persons person rows since the mark (need 3 and 3)"
    fi
}

g2() {
    mark
    echo "G2 \"Sing happy birthday, then I cut you off\" ($(stamp)): the person says the song request, then cuts in during the song."
    wait_for "$talk_over" 1 new_log
    echo "readback: brain log lines since the mark:"
    new_log | grep -E 'talk|mic:|speak' | sed 's/^/  /'
    echo "readback: conversation rows since the mark:"
    new_conv | sed 's/^/  /'
    cutins=$(new_log | grep -Ec "$talk_over" || true)
    if [ -z "${PERSON_HEARD:-}" ]; then
        echo "PENDING g2 ($(stamp)): the brain logged $cutins talk-over stop(s); whether the song stopped is the person's ear. Ask him 'did the song stop when you cut in?' and rerun with PERSON_HEARD=yes or no."
        return 3
    fi
    if [ "$cutins" -ge 1 ] && [ "$PERSON_HEARD" = yes ]; then
        verdict 0 g2 "talk-over stop logged ($cutins) and the person heard the song stop"
    else
        verdict 1 g2 "talk-over stops logged $cutins, the person heard the song stop: $PERSON_HEARD"
    fi
}

g3() {
    mark
    words=${V32_BARGE_WORDS:-the blue cup is on the left}
    echo "G3 words said during a barge-in are kept ($(stamp)): the person cuts in while a reply plays and says: $words"
    wait_for "$talk_over" 1 new_log
    if wait_for "$words" 1 new_conv; then got=yes; else got=no; fi
    echo "readback: the person's rows since the mark:"
    new_conv | grep '"speaker": "person"' | sed 's/^/  /'
    if [ "$got" = yes ]; then
        verdict 0 g3 "the words \"$words\" are kept as a person row"
    else
        verdict 1 g3 "no person row since the mark holds \"$words\""
    fi
}

g4() {
    mark
    echo "G4 a spoken stop stops it ($(stamp)): the person says \"that's stop now\" while a reply plays."
    wait_for '"speaker": "person"' 1 new_conv
    echo "readback: the person's rows since the mark:"
    new_conv | grep '"speaker": "person"' | sed 's/^/  /'
    texts_file="$(mktemp "${TMPDIR:-/tmp}/v32-g4.XXXXXX")"
    new_conv | grep '"speaker": "person"' | sed -n 's/.*"text": "\([^"]*\)".*/\1/p' > "$texts_file"
    total=0
    hits=0
    while IFS= read -r t; do
        total=$((total + 1))
        r=$(stop_check "$t")
        echo "  the brain's is_stop on \"$t\": $r"
        if [ "$r" = True ]; then hits=$((hits + 1)); fi
    done < "$texts_file"
    rm -f "$texts_file"
    if [ "$hits" -ge 1 ]; then
        verdict 0 g4 "$hits of $total person row(s) are a stop phrase to the brain's is_stop"
    else
        verdict 1 g4 "$total person row(s) since the mark, none a stop phrase to the brain's is_stop (utterance.py is_stop reads hearing.json stop_phrases as whole utterances)"
    fi
}

u1() {
    mark
    words=${V32_TYPED_WORDS:-V32 typed check}
    echo "U1 type a message in the app's UI and read the reply row back ($(stamp)): the person types into the message box: $words"
    if wait_for "$words" 1 new_conv; then person=yes; else person=no; fi
    wait_for '"speaker": "ai"' 1 new_conv || true
    echo "readback: conversation rows since the mark:"
    new_conv | sed 's/^/  /'
    ai=$(new_conv | grep -c '"speaker": "ai"' || true)
    if [ "$person" = yes ] && [ "$ai" -ge 1 ]; then
        verdict 0 u1 "the typed line \"$words\" is a person row and a reply row followed it"
    else
        verdict 1 u1 "typed row found: $person; reply rows since the mark: $ai"
    fi
}

case "${1:-}" in
    p1) p1 ;;
    p2) p2 ;;
    p3) p3 ;;
    p4) p4 ;;
    p5) p5 ;;
    dry) dry ;;
    g1) g1 ;;
    g2) g2 ;;
    g3) g3 ;;
    g4) g4 ;;
    u1) u1 ;;
    *) usage ;;
esac
