#!/usr/bin/env bash
# report-questions-slow_engine_test.sh -- a worker report crossing
# report_questions while koto's open-questions read is slow, fails or is cut
# off (shirabe#2270): the shipped coordinate.md driven through real koto, with
# only that one read held back. The setup and helpers are the coordinate
# engine suites' (testdata/coordinate-engine-lib.sh).
#
# koto ends an ordinary default action at 30 seconds and gives no field to
# change that, while `koto decisions open` allows itself 120. So case 1 holds
# the read just past 30 seconds, the least that shows the fault: it is the one
# slow case here. Case 3 runs a copy of the template whose limit is cut to 12
# seconds, which still leaves its last run time to do its whole work.
#
# Needs koto, jq and git; skips itself (exit 87) without them.
# Usage: bash skills/coordinate/scripts/report-questions-slow_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

# koto with its open-questions read held back or failing, or stopped short just
# after it stores the question list: every other call goes
# straight to the real one. What to do is in files, since a command koto runs
# doesn't see a variable exported here. $T/bg.env records which koto variables
# the command itself was given.
REAL_KOTO=$(type -P koto)
cat > "$T/bin/koto" <<STAND_IN
#!/usr/bin/env bash
case "\$*" in
    "decisions open --person owner "*)
        echo "tick=\${KOTO_TICK_SESSION-unset} background=\${KOTO_BACKGROUND_OF-unset}" > "$T/bg.env"
        echo x >> "$T/open.calls"
        [ ! -f "$T/open-wait" ] || sleep "\$(cat "$T/open-wait")"
        [ ! -f "$T/open-fail" ] || { echo '{"error":{"code":"read_deadline","message":"the read ran past its deadline"}}' >&2; exit 4; } ;;
    "context add "*" coord/questions.json "*)
        if [ -f "$T/store-wait" ]; then
            "$REAL_KOTO" "\$@"
            : > "$T/stored"
            exec sleep "\$(cat "$T/store-wait")"
        fi ;;
esac
exec "$REAL_KOTO" "\$@"
STAND_IN
chmod +x "$T/bin/koto"
hash -r

REPORT='{"event":"report","unit":"feat-1","report":"The loader is in review."}'
# raw [koto next args...]: exactly one tick of $S, unlike the lib's tick, which
# waits a background run out. Sets OUT, koto's answer.
raw() { OUT=$(cd "$WD" && command koto next "$S" "$@" --no-cleanup 2>"$T/tick.err"); }
hold() { (cd "$WD" && bash "$PS/report-questions.sh" --hold --session "$S" "$@"); }
# hold_is <label> <exit code and stdout wanted> <hold's arguments...>: stderr
# is kept apart, so a warning from ps or jq fails no case, and is printed when
# a case does fail.
hold_is() {
    local label=$1 want=$2 got; shift 2
    hold "$@" > "$T/hold.out" 2> "$T/hold.err"; got="$? $(cat "$T/hold.out")"
    if [ "$got" = "$want" ]; then ok "$label"
    else bad "$label" "wanted: $want; got: $got; stderr: $(cat "$T/hold.err")"; fi
}
action() { printf '%s' "$OUT" | jq -r '(.blocking_conditions // [])[] | select(.name == "__action__") | .status' 2>/dev/null; }
state() { printf '%s' "$OUT" | jq -r '.state // empty'; }
why() { printf '%s' "$OUT" | jq -c '{state, directive, blocking_conditions}' 2>/dev/null | cut -c1-6000; }
# settle [koto next args...]: tick, then hold and tick until the action is no
# longer running, as the directive says to. TICKS counts the ticks.
settle() {
    local end=$((SECONDS + 240))
    raw "$@"; TICKS=1
    while case "$(action)" in running | orphaned) [ "$SECONDS" -lt "$end" ] ;; *) false ;; esac; do
        hold --at-most 180 > "$T/hold.out" 2>&1
        raw; TICKS=$((TICKS + 1))
    done
}
# until_file <file>: wait until it has been written, a minute at most.
until_file() {
    local n=0
    while [ ! -e "$1" ] && [ "$n" -lt 300 ]; do sleep 0.2; n=$((n + 1)); done
    [ -e "$1" ] || bad "the run gets as far as writing ${1##*/}" "$(why)"
}
# kill_command: kill the command of the run under way, and not its runner.
kill_command() {
    local rpid cpid
    rpid=$(jq -r '.runner_pid' "$(runs | jq -r '"\(.dir)/runs/\(.run)"')/run.json")
    cpid=$(ps -A -o pid= -o ppid= | awk -v p="$rpid" '$2 == p { print $1; exit }')
    kill -9 "$cpid"
}
sealed() { (cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name QUESTIONS --state report_questions); }
runs() { (cd "$WD" && bash "$PS/coord-log.sh" action-runs --session "$S" --state report_questions); }
log() { printf '%s/koto-%s.state.jsonl' "$(koto session dir "$S")" "$S"; }
# bad_run <label> <status>: one more run that ends badly holds the state, with
# nothing sealed.
bad_run() {
    settle
    eq "$1: the state holds, the run reported as $2" "report_questions $2" "$(state) $(action)"
    if sealed > /dev/null 2>&1; then bad "$1: no verdict is sealed" "$(sealed)"; else ok "$1: no verdict is sealed"; fi
}

echo "== 1. a report with no questions crosses while koto's read takes 32 seconds =="
if empty_run slowread; then
    echo 32 > "$T/open-wait"
    settle --with-data "$REPORT"
    rm -f "$T/open-wait"
    if [ "$(state)" = classify_report ]; then ok "1: the report goes on to classify_report"
    else bad "1: the report goes on to classify_report" "$(why)"; fi
    eq "1: in two ticks, one that starts the read and one after it" 2 "$TICKS"
    eq "1: its verdict is none, with nothing unread" none "$(sealed | cut -d' ' -f1)$(sealed | grep -o ' unread:[^ ]*')"
    eq "1: the command got KOTO_BACKGROUND_OF, not KOTO_TICK_SESSION" "tick=unset background=$S" "$(cat "$T/bg.env")"
    # Section 4 starts from here: no worker's session is in the store yet.
    snap_save noworker
else
    bad "1: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo "== 2. runs that end badly: a runner that is gone, a killed command, a failed read =="
if empty_run badruns; then
    # The worker's own question, raised in koto and in no report: QI.
    q_session "$T" deliver-feat-1 --dispatched-by "$S" || bad "2: the worker's session starts" "$(cat "$T/q.err")"
    printf '{"question":"Pin the loader to v2?","options":[{"label":"pin","reason":"one upgrade path"},{"label":"float","reason":"nothing to keep pinned"}]}' > "$T/ask.json"
    QID=$(cd "$T" && koto decisions record deliver-feat-1 --kind escalate --outcome escalated --subject question=loader-pin \
        --subject "text=Pin the loader to v2?" --subject "recipient=session:$S" --subject "packet=sha256:$($SHA256 < "$T/ask.json" | cut -d' ' -f1)" \
        --by session --reason "the format differs" 2> "$T/q.err" | jq -r '.id // empty')
    (cd "$T" && koto decisions content write deliver-feat-1 "$QID" --file "$T/ask.json" > /dev/null 2>> "$T/q.err") \
        || bad "2: the worker's question is raised in koto" "$(cat "$T/q.err")"
    QI=$( (cd "$WD" && koto decisions open --at "$S") | jq -r '[.questions[].identity] | join(" ")')
    [ -n "$QI" ] || bad "2: koto lists the worker's question at the coordinator" "$( (cd "$WD" && koto decisions open --at "$S") 2>&1)"
    snap_save atwait
    echo 120 > "$T/open-wait"
    rm -f "$T/open.calls"
    raw --with-data "$REPORT"
    eq "2: the tick that starts the read answers running" "report_questions running" "$(state) $(action)"
    case "$(why)" in *330000*--hold*) ok "2: the directive names the one-call wait and the timeout to give it" ;;
        *) bad "2: the directive names the one-call wait and the timeout to give it" "$(why)" ;; esac
    hold_is "2: the wait gives up at its bound while the read runs" "0 still running after 1 seconds: tick" --at-most 1
    # The runner this test started, by the pid koto recorded for it, and every
    # process under it, listed once the read is under way. First the runner
    # alone goes, then the rest, as when a host goes away.
    until_file "$T/open.calls"
    RPID=$(jq -r '.runner_pid' "$(runs | jq -r '"\(.dir)/runs/\(.run)"')/run.json")
    KIDS=$(ps -A -o pid= -o ppid= | awk -v p="$RPID" '{ kid[$2] = kid[$2] " " $1 }
        END { q[1] = p; n = 1
              for (i = 1; i <= n; i++) { m = split(kid[q[i]], r, " "); for (j = 1; j <= m; j++) { q[++n] = r[j]; print r[j] } } }')
    kill -9 "$RPID"
    raw
    eq "2: with the runner gone and its read alive, the tick says so" "report_questions orphaned" "$(state) $(action)"
    hold_is "2: and the wait still waits" "0 still running after 2 seconds: tick" --at-most 2
    # shellcheck disable=SC2086 # one pid a word
    [ -z "$KIDS" ] || kill -9 $KIDS 2>/dev/null
    hold_is "2: the wait returns once nothing of the run is left" "0 the run's runner is gone: tick"
    raw
    case "$(state) $(why)" in "report_questions "*"was lost: its runner is gone"*) ok "2: koto reports that run as lost" ;;
        *) bad "2: koto reports that run as lost" "$(why)" ;; esac
    eq "2: the lost run counts" 1 "$(runs | jq -r '.failed')"

    # The command alone killed: the runner outlives it and reports its end.
    rm -f "$T/open.calls"
    raw
    until_file "$T/open.calls"
    kill_command
    settle
    if [ "$(state)" = report_questions ] && [ -n "$(action)" ] && [ "$(action)" != running ]; then ok "2: a killed command holds the state, reported as $(action)"
    else bad "2: a killed command holds the state" "$(why)"; fi
    eq "2: the killed run counts" 2 "$(runs | jq -r '.failed')"

    rm -f "$T/open-wait"; : > "$T/open-fail"
    settle
    eq "2: a read that fails holds the state" report_questions "$(state)"
    case "$(action)" in '' | running) bad "2: the failed read is reported" "$(why)" ;; *) ok "2: the failed read is reported, as $(action)" ;; esac
    if sealed > /dev/null 2>&1; then bad "2: a failed read seals no verdict" "$(sealed)"; else ok "2: a failed read seals no verdict"; fi
    eq "2: it counts beside the two that ended other ways" 3 "$(runs | jq -r '.failed')"
    case "$(why)" in *"is unknown, not none"*) ok "2: koto's answer says the questions are unknown, not none" ;;
        *) bad "2: koto's answer says the questions are unknown, not none" "$(why)" ;; esac

    # The way on: the next run reads no koto question and opens a decision.
    : > "$T/open.calls"
    settle
    eq "2: after three bad runs the report goes to decision_open, never on as none" decision_open "$(state)"
    eq "2: that run didn't ask koto for the questions again" 0 "$(wc -l < "$T/open.calls" | tr -d ' ')"
    case "$(sealed) " in "questions 1 keyseal:"*" unread:koto-questions "*) ok "2: its verdict says the questions are unread" ;;
        *) bad "2: its verdict says the questions are unread" "$(sealed)" ;; esac
    echo '{}' > "$T/words.json"
    (cd "$WD" && bash "$PS/state-decision.sh" --session "$S" --open-from-report --text-file "$T/words.json" > "$T/sd.out" 2>&1)
    eq "2: its entry opens with no wording from the coordinator" "0" "$?$(grep -i "fail\|refus" "$T/sd.out")"
    ENTRY=$(live_body | jq -r '.decisions.entries[-1].question')
    for want in "worker feat-1" "sent by message" "3 tries failed" "while reading koto's open questions" "koto decisions open --person owner --at $S --format v1"; do
        case "$ENTRY" in *"$want"*) ok "2: the entry says: $want" ;; *) bad "2: the entry says: $want" "$ENTRY" ;; esac
    done
    # The command the entry gives is one that runs.
    rm -f "$T/open-fail"
    CMD=$(printf '%s' "$ENTRY" | sed 's/.*by hand with: //; s/ -- an item.*//')
    # shellcheck disable=SC2086 # the entry's own words, split as a shell would
    eq "2: the command in the entry lists koto's open questions" array "$(cd "$WD" && $CMD | jq -r '.items | type')"
    # The question itself is untouched: open in koto, and still owed an entry.
    eq "2: the worker's own question stays open in koto" "$QI" \
        "$( (cd "$WD" && koto decisions open --at "$S") | jq -r '[.questions[].identity] | join(" ")')"
    (cd "$WD" && bash "$PS/wait-target.sh" select --session "$S" > /dev/null 2> "$T/wt.err")
    eq "2: and wait_target lists it as unentered" "$QI" "$(koto context get "$S" wait_target | jq -r '[.unentered[].identity] | join(" ")')"
    raw --with-data '{"opened":"opened"}'
    eq "2: the entry then waits for the coordinator's verdict" decision_take "$(state)"

    # A later report's tries are its own.
    if snap_load atwait; then
        : > "$T/open-fail"
        settle --with-data "$REPORT"
        rm -f "$T/open-fail"
        # The second ends with the list stored and not yet sealed.
        echo 120 > "$T/store-wait"
        raw
        until_file "$T/stored"
        kill_command
        settle
        eq "2: a run killed with its list stored but not sealed holds the state" "report_questions 1" \
            "$(state) $(koto context get "$S" coord/questions.json | jq length)"
        if sealed > /dev/null 2>&1; then bad "2: and no verdict is sealed for that list" "$(sealed)"; else ok "2: and no verdict is sealed for that list"; fi
        FIRST=$(runs | jq -r '.failed')
        rm -f "$T/store-wait"
        settle
        eq "2: two bad runs, then a good one: the report goes to decision_open with one question" "2 decision_open questions 1" \
            "$FIRST $(state) $(sealed | cut -d' ' -f1-2)"
        eq "2: the one the worker raised in koto, though its report asks nothing" "$QI|Pin the loader to v2?" \
            "$(koto context get "$S" coord/questions.json | jq -r 'map("\(.identity)|\(.text)") | join(" ")')"
        OLD=$(sealed)
        # A second entry into the state, as a second report makes it: the
        # earlier visit's failures and its verdict are not this one's.
        cp "$(log)" "$T/log.keep"
        jq -nc --argjson s "$(($(tail -1 "$(log)" | jq -r '.seq') + 1))" '{seq: $s, timestamp: "2026-12-24T00:00:00.000Z", type: "transitioned",
            payload: {from: "report_facts", to: "report_questions", condition_type: "gate"}}' >> "$(log)"
        eq "2: a new visit starts its own count" 0 "$(runs | jq -r '.failed')"
        if sealed > /dev/null 2>&1; then bad "2: an earlier visit's verdict is refused in a later one" "$(sealed)"
        else ok "2: an earlier visit's verdict is refused in a later one"; fi
        cp "$T/log.keep" "$(log)"
        eq "2: with that entry gone the verdict reads again" "$OLD" "$(sealed)"
    else
        bad "2: load the run as it stood at wait"
    fi
else
    bad "2: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo "== 3. a read that runs past the action's limit =="
# The template's 300 seconds, cut to 12 in a plugin directory of this suite's
# own: $PR is a link to the repository, so the skill is copied, never edited.
mkdir -p "$T/short/skills"
for f in "$REPO_ROOT"/* "$REPO_ROOT"/.claude-plugin; do
    [ "${f##*/}" = skills ] || ln -s "$f" "$T/short/${f##*/}"
done
for f in "$REPO_ROOT"/skills/*; do
    [ "${f##*/}" = coordinate ] || ln -s "$f" "$T/short/skills/${f##*/}"
done
cp -R "$REPO_ROOT/skills/coordinate" "$T/short/skills/coordinate"
sed '/^  report_questions:$/,/^    gates:$/s/^      timeout_secs: 300$/      timeout_secs: 12/' "$TPL" > "$T/short/skills/coordinate/koto-templates/coordinate.md"
PR="$T/short" PS="$T/short/skills/coordinate/scripts" TPL="$T/short/skills/coordinate/koto-templates/coordinate.md"
eq "3: one limit was cut" 1 "$(grep -c '^      timeout_secs: 12$' "$TPL")"
if empty_run timedout; then
    echo 120 > "$T/open-wait"
    raw --with-data "$REPORT"
    for n in 1 2 3; do bad_run "3: run $n" timed_out; done
    eq "3: the three timed-out runs count" 3 "$(runs | jq -r '.failed')"
    settle
    eq "3: the fourth goes to decision_open, without waiting on koto again" decision_open "$(state)"
    case "$(koto context get "$S" coord/questions.json | jq -r '.[0].text')" in
        *"while reading koto's open questions"*) ok "3: the item names the part the last run was stopped at" ;;
        *) bad "3: the item names the part the last run was stopped at" "$(koto context get "$S" coord/questions.json)" ;; esac
    rm -f "$T/open-wait"
else
    bad "3: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo "== 4. a plain checkpoint message doesn't read koto's open questions =="
# The shipped template again, and the list read failing whenever a case doesn't
# expect it: a step that reads it holds at report_questions.
PR="$T/plugin" PS="$PR/skills/coordinate/scripts" TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
PROGRESS='{"event":"progress","unit":"feat-1","report":"Checkpoint 1 reached: the loader is written."}'
# progress_with <report text> [jq object to merge]: a progress event's evidence.
progress_with() {
    local extra=${2-}
    [ -n "$extra" ] || extra='{}'
    jq -nc --arg r "$1" --argjson x "$extra" '{event: "progress", unit: "feat-1", report: $r} + $x'
}
lists_read() { if [ -f "$T/open.calls" ]; then wc -l < "$T/open.calls" | tr -d ' '; else echo 0; fi; }
ctx() { (cd "$WD" && koto context get "$S" "$1" 2>/dev/null); }
# step <evidence>: one event from wait to where it settles, open.calls from zero.
step() { rm -f "$T/open.calls"; settle --with-data "$1"; }
# raise_pin <label>: the worker's own question, raised in koto and in no
# message. Sets QI, its identity.
raise_pin() {
    local id
    q_session "$T" deliver-feat-1 --dispatched-by "$S" || bad "$1: the worker's session starts" "$(cat "$T/q.err")"
    printf '{"question":"Pin the loader to v2?","options":[{"label":"pin","reason":"one upgrade path"},{"label":"float","reason":"nothing to keep pinned"}]}' > "$T/ask.json"
    id=$(cd "$T" && koto decisions record deliver-feat-1 --kind escalate --outcome escalated --subject question=loader-pin \
        --subject "text=Pin the loader to v2?" --subject "recipient=session:$S" --subject "packet=sha256:$($SHA256 < "$T/ask.json" | cut -d' ' -f1)" \
        --by session --reason "the format differs" 2> "$T/q.err" | jq -r '.id // empty')
    (cd "$T" && koto decisions content write deliver-feat-1 "$id" --file "$T/ask.json" > /dev/null 2>> "$T/q.err") \
        || bad "$1: the worker's question is raised in koto" "$(cat "$T/q.err")"
    QI=$( (cd "$WD" && koto decisions open --at "$S") | jq -r '[.questions[].identity] | join(" ")')
    [ -n "$QI" ] || bad "$1: koto lists the worker's question at the coordinator" "$( (cd "$WD" && koto decisions open --at "$S") 2>&1)"
}
unentered() { ctx wait_target | jq -r '[.unentered[].identity] | join(" ")'; }
RING='{"event":"leg","wake":"ring"}'
# new_leg: a request with an open leg for feat-1's worker. Sets LEGR.
new_leg() {
    LEGR=$(koto request create --role deliver --template deliver.md --inputs '{"TOPIC":"feat-1"}' \
        --requested-by coord --coordinator-of-record coordinate-feat-1 | jq -r .request_id)
}
if snap_load noworker && new_leg && empty_run plain "leg $LEGR:deliver"; then
    step "$PROGRESS"
    eq "4: before any leg tick a plain progress has the list read" "wait, read 1" "$(state), read $(lists_read)"
    settle --with-data "$RING"
    eq "4: a leg tick comes back to wait and lists no question" "wait " "$(state) $(unentered)"
    snap_save plain
    BEFORE=$(entered report_questions)
    : > "$T/open-fail"
    step "$PROGRESS"
    eq "4: a plain progress goes back to wait with the list read failing" "wait, read 0" "$(state), read $(lists_read)"
    eq "4: through report_questions, its verdict none" "1 none" "$(( $(entered report_questions) - BEFORE )) $(sealed | cut -d' ' -f1)"
    eq "4: the message and its topic are cleared" "[] []" "[$(ctx worker_report)] [$(ctx report_topic)]"

    # The message comes before the ring: the question isn't seen on the way,
    # and stands at wait after the ring's leg tick.
    raise_pin "4 message first"
    step "$PROGRESS"
    eq "4 message first: a plain progress goes back to wait, the question not read" "wait, read 0" "$(state), read $(lists_read)"
    rm -f "$T/open-fail"
    settle --with-data '{"event":"leg","wake":"ring"}'
    eq "4 message first: the ring's tick comes back to wait and lists the question" "wait $QI" "$(state) $(unentered)"
    snap_save listed
    step "$PROGRESS"
    eq "4 ring first: with the question listed, the next plain progress reads koto and opens it" "decision_open, read 1, $QI" \
        "$(state), read $(lists_read), $(ctx coord/questions.json | jq -r 'map(.identity // .text) | join(" ")')"
else
    bad "4: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
if snap_load plain; then
    raise_pin "4 named"
    step "$(progress_with "Checkpoint 1 reached. Raised: $QI")"
    eq "4 named: a progress naming the question's identity opens it, with no ring before" "decision_open $QI" \
        "$(state) $(ctx coord/questions.json | jq -r 'map(.identity // .text) | join(" ")')"
fi
if snap_load plain; then
    step "$(progress_with "$(printf 'Checkpoint 1.\nQuestions:\n1. Should the loader pin v2?')")"
    eq "4 text: a question in the asked shape is read and opened" "decision_open, read 1, Should the loader pin v2?" \
        "$(state), read $(lists_read), $(ctx coord/questions.json | jq -r '.[0].text')"
fi
if snap_load plain; then
    step "$(progress_with "$(printf 'Checkpoint 1.\nShould the loader pin v2?\nMore to come.')")"
    eq "4 text: a question outside the asked shape is read and opened" "decision_open, read 1, Should the loader pin v2?" \
        "$(state), read $(lists_read), $(ctx coord/questions.json | jq -r '.[0].text')"
fi
for HEAD in 'Questions for you:' '## Questions for the coordinator' 'Questions (2):' 'Checkpoint 1: two questions for you:' 'open_questions:'; do
    snap_load plain || continue
    step "$(progress_with "$(printf 'Checkpoint 1.\n%s\n1. Pin v2 or v1\n' "$HEAD")")"
    eq "4 text: a question under [$HEAD] has the list read and is counted" "wait, read 1, none, unplaced:1" \
        "$(state), read $(lists_read), $(sealed | cut -d' ' -f1), $(sealed | tr ' ' '\n' | grep '^unplaced:')"
done
if snap_load plain; then
    step "$(progress_with "Should the loader pin v2? I go on with v1 until I hear.")"
    eq "4 text: a question inside a line opens nothing, and the verdict counts it" "wait, read 1, none, unplaced:1" \
        "$(state), read $(lists_read), $(sealed | cut -d' ' -f1), $(sealed | tr ' ' '\n' | grep '^unplaced:')"
fi
if snap_load plain; then
    step "$(progress_with "$(for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "Question $i?"; done)")"
    eq "4 text: questions over the bound go back to wait as overflow, for the coordinator to ask again" "wait, read 1, overflow" \
        "$(state), read $(lists_read), $(sealed | cut -d' ' -f1)"
fi
if snap_load plain; then
    step "$(progress_with "Checkpoint 2: the pull request is up." '{"pull_request":"other/place#12"}')"
    eq "4 refused: a progress whose pull request is refused has the list read, and goes back to wait, as before" "refused wait, read 1" \
        "$( (cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name REPORT) | cut -d' ' -f1) $(state), read $(lists_read)"
fi

# A worker that reports by message only may be on another machine, whose
# questions a leg tick doesn't list, so its messages have the list read.
snap_load noworker
if empty_run bymessage; then
    settle --with-data "$RING"
    eq "4 message path: a leg tick comes back to wait and lists no question" "wait " "$(state) $(unentered)"
    raise_pin "4 message path"
    step "$PROGRESS"
    eq "4 message path: a plain progress reads the list and opens its worker's question" "decision_open, read 1, $QI" \
        "$(state), read $(lists_read), $(ctx coord/questions.json | jq -r 'map(.identity // .text) | join(" ")')"
else
    bad "4 message path: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
# A nested coordinator has a leg, but a question it passed up is its own
# worker's, which may be on another machine: its messages have the list read.
if snap_load plain; then
    (cd "$WD" && bash "$PS/state-holding.sh" --session "$S" --topic feat-1 --read) |
        jq -c '.entry_point = "/shirabe:coordinate"' > "$T/nested.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/nested.json" || bad "4 nested coordinator: write its holding" "$(cat "$T/w.err")"
    step "$PROGRESS"
    eq "4 nested coordinator: a plain progress has the list read" "wait, read 1" "$(state), read $(lists_read)"
fi

# The plugin changes while a run stands in the middle of a message: the script
# it entered report_questions with reads the list for every message, and that
# read failed. The run goes on with the script it finds at the next tick.
cp "$TPL" "$T/short/skills/coordinate/koto-templates/coordinate.md"
PR="$T/short" PS="$T/short/skills/coordinate/scripts" TPL="$T/short/skills/coordinate/koto-templates/coordinate.md"
if new_leg && empty_run upgraded "leg $LEGR:deliver"; then
    settle --with-data "$RING"
    mv "$PS/report-questions.sh" "$T/new.sh"
    printf '#!/usr/bin/env bash\necho "report-questions: cannot read koto (decisions open)" >&2\nexit 2\n' > "$PS/report-questions.sh"
    chmod +x "$PS/report-questions.sh"
    raw --with-data "$PROGRESS"
    N=0
    while [ "$(action)" = running ] && [ "$N" -lt 100 ]; do sleep 0.2; raw; N=$((N + 1)); done
    eq "4 upgrade: the run stands at report_questions, its first read failed" report_questions "$(state)"
    mv "$T/new.sh" "$PS/report-questions.sh"
    : > "$T/open-fail"; rm -f "$T/open.calls"
    settle
    eq "4 upgrade: with the changed script the run goes on to wait" "wait, read 0" "$(state), read $(lists_read)"
    rm -f "$T/open-fail"
else
    bad "4 upgrade: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "report-questions-slow: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
