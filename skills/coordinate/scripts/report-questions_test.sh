#!/usr/bin/env bash
# report-questions_test.sh -- report-questions.sh against the gh and koto
# stand-ins: the Questions part and its citations, question-shaped and
# phrasing-matched lines, fenced and quoted lines skipped, the caps, a report
# with no holding, a coordinator's escalation (its digest checked) and
# withdrawal (its whole rendered shape checked), questions held by identity
# (taken from koto decisions open, filtered by raiser, read from koto's
# content, an identity only in the text opening nothing), an escalation by
# identity and a withdrawal each round-tripped through decision-render.sh,
# and the sealed list.
#
# testdata/report-questions/questions-shape.txt is the contract fixture: a
# report written to the exact Questions: shape a worker's report is asked to
# use (a `Questions:` line, then one numbered item per line).
# testdata/decisions/brief-questions.txt is the brief's own example, which
# render-brief_test.sh pins to the rendered brief.
#
# Usage: bash skills/coordinate/scripts/report-questions_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/test-lib.sh"
Q="$HERE/report-questions.sh"
RUNSTAMP=20260926T080000Z
db_init

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
ENTRY='{"decision":"3","round":"0","question":"What cap does one question get?","options":"400\n1000","state":"proposed",
  "source":"worker w1 [20260926T080000Z report 5.1]","updated":"2026-09-26T09:00Z"}'

N=0
# with_big: the record on stdin, with BIG_ENTRIES' entries (a file holding a
# JSON array, when set) added to its Decisions section. A file, not an
# argument, since the section it builds is larger than one argument may be.
with_big() {
    if [ -n "${BIG_ENTRIES-}" ]; then
        jq -c --slurpfile b "$BIG_ENTRIES" '.decisions.entries += $b[0]
            | .decisions.next = ([.decisions.next, ($b[0] | map(.decision | tonumber) | max) + 1] | max)'
    else cat; fi
}
# run <report-facts token> <report text> [holding-json] [entries-json]: a fresh
# record and session, report_facts' sealed verdict, the report, then the
# extraction. Sets S, OUT (stdout) and RC.
run() {
    N=$((N + 1))
    local rec
    rec=$(record_json roadmap feat | jq -c --argjson e "${4:-[]}" '.decisions = {next: 10, entries: $e}' | with_big)
    [ -n "${3-}" ] && rec=$(printf '%s' "$rec" | jq -c --argjson h "$3" '.holdings = [$h]')
    S="coordinate-roadmap-feat-q$N-$RUNSTAMP"
    found_session "$S" "$(roadmap_vars feat)"
    seed_session "$S" "$rec"
    [ -z "${PRE:-}" ] || "$PRE" # koto's decisions fixtures for this session
    log_to "$S" wait take_report
    printf '%s' "$2" > "$T/report"
    koto context add "$S" worker_report --from-file "$T/report"
    printf '%s' "${VIA:-message}" > "$T/via"
    koto context add "$S" report_source --from-file "$T/via"
    log_to "$S" take_report report_facts
    log_capture "$S" REPORT "$(bash "$HERE/coord-log.sh" seal --session "$S" --state report_facts --token "$1")"
    log_to "$S" report_facts report_questions
    OUT=$(bash "$Q" --session "$S" 2>"$T/err")
    RC=$?
    seen "$OUT" >/dev/null
}
word() { printf '%s' "$OUT" | cut -d' ' -f1; }
list() { koto context get "$S" coord/questions.json; }
WORKER=$(holding w1 '{"entry_point":"/shirabe:work-on"}')
COORD=$(holding rr '{"entry_point":"/shirabe:coordinate"}')

# --- the Questions part -------------------------------------------------------------

run "holding none w1" "$(cat "$HERE/testdata/report-questions/questions-shape.txt")" "$WORKER" "[$ENTRY]"
eq "contract: a report in the Questions shape parses" "0 questions 2" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "contract: its items, in order" "Should the extractor also read questions from the pull request body?|Keep the 400-character cap for one question (decision 3)" \
    "$(list | jq -r '[.[].text] | join("|")')"
eq "contract: a citation of the worker's own entry is kept" "null 3" "$(list | jq -r '[.[].cite | tostring] | join(" ")')"
eq "contract: each item is indexed and names the worker" "1 worker w1|2 worker w1" "$(list | jq -r '[.[] | "\(.index) \(.source)"] | join("|")')"
eq "the stored list checks against the key's seal" "$(list)" \
    "$(bash "$HERE/coord-log.sh" check --session "$S" --state report_questions --sealed "$(printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^keyseal:/sealed:/p')" --key coord/questions.json)"
printf '[]' > "$T/edited"; koto context add "$S" coord/questions.json --from-file "$T/edited"
bash "$HERE/coord-log.sh" check --session "$S" --state report_questions --sealed "$(printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^keyseal:/sealed:/p')" --key coord/questions.json >/dev/null 2>&1
eq "an edited list fails the key's seal" 1 "$?"

run "holding none w1" "$(cat "$HERE/testdata/report-questions/questions-shape.txt")" "$WORKER" \
    "[$(printf '%s' "$ENTRY" | jq -c '.source = "worker w2 [20260926T080000Z report 5.1]"')]"
eq "a citation of another worker's entry is dropped" "null null" "$(list | jq -r '[.[].cite | tostring] | join(" ")')"

# An archived entry (shirabe#827): the section names it on its Archived line,
# and its row is in a `decisions` entry in the run's session.
SETTLED3=$(printf '%s' "$ENTRY" | jq -c '. + {state: "settled", verdict: "settle", outcome: "400", decided_by: "the coordinator"}')
# archive_row <entry-json>: write the entry's row, as a GitHub record's body
# held it (an escaped table row under the table's header), as a decisions entry.
archive_row() {
    jq -nr -L "$HERE" --argjson e "$1" 'include "state-schema";
        def enc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("\\\\"; "&#92;") | gsub("\\|"; "\\|") | gsub("\n"; "<br>") | gsub("@"; "&#64;");
        "Decisions 3, settled, moved out of the record body as it held them.\n\n\(d_header)\n| " + (d_archive_cols | map($e[.[0]] // "" | enc) | join(" | ")) + " |"' > "$T/arch.md"
    bash "$HERE/state-entry.sh" --session "$S" --kind decisions --text-file "$T/arch.md" > /dev/null
}
ARCHIVED='.decisions = {next: 10, entries: [], archived: [3]}'
own_archive() { archive_row "$SETTLED3"; }
others_archive() { archive_row "$(printf '%s' "$SETTLED3" | jq -c '.source = "worker w2 [20260926T080000Z report 5.1]"')"; }
# run with the section archived: the record's entries list is empty, entry 3 archived.
run_archived() {
    N=$((N + 1))
    local rec
    rec=$(record_json roadmap feat | jq -c --argjson h "$WORKER" ".holdings = [\$h] | $ARCHIVED" | with_big)
    S="coordinate-roadmap-feat-q$N-$RUNSTAMP"
    found_session "$S" "$(roadmap_vars feat)"
    seed_session "$S" "$rec"
    "$1"
    log_to "$S" wait take_report
    printf '%s' "$(cat "$HERE/testdata/report-questions/questions-shape.txt")" > "$T/report"
    koto context add "$S" worker_report --from-file "$T/report"
    printf 'message' > "$T/via"
    koto context add "$S" report_source --from-file "$T/via"
    log_to "$S" take_report report_facts
    log_capture "$S" REPORT "$(bash "$HERE/coord-log.sh" seal --session "$S" --state report_facts --token "holding none w1")"
    log_to "$S" report_facts report_questions
    : > "$KOTO_STORE/calls"
    OUT=$(bash "$Q" --session "$S" 2>"$T/err")
    RC=$?
    cp "$KOTO_STORE/calls" "$T/q.calls"
    seen "$OUT" >/dev/null
}
run_archived own_archive
eq "a citation of the worker's own archived entry is kept" "0|null 3" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"
run_archived others_archive
eq "a citation of another worker's archived entry is dropped" "0|null null" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"

# The archived rows are read from the entries the record/archive/ markers name
# (shirabe#1315): the same read, in calls, with 3 other entries and with 300,
# getting the one marked entry and never listing record/ or the entries.
# filler <count>: plain entries, numbered on from the session's last.
filler() {
    local d="$KOTO_STORE/context/$S/record/entries" i last
    mkdir -p "$d"
    last=$(ls "$d" | LC_ALL=C sort | tail -1)
    last=${last:+$((10#$last))}
    for ((i = ${last:-0} + 1; i <= ${last:-0} + $1; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
few_archive() { filler 3; own_archive; filler 3; }
many_archive() { filler 150; own_archive; filler 150; }
run_archived few_archive
FEW="$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")') $(wc -l < "$T/q.calls" | tr -d ' ')"
run_archived many_archive
MANY="$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")') $(wc -l < "$T/q.calls" | tr -d ' ')"
eq "an archived citation is read in the same calls with 6 other entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq "  ... kept, as before" "0|null 3" "${MANY% *}"
eq "  ... getting only the marked entry, and listing neither record/ nor the entries" "record/entries/000151 0 0" \
    "$(sed -n "s|^context get $S \(record/entries/.*\)\$|\1|p" "$T/q.calls" | tr '\n' ' ')$(grep -c "^context list $S --prefix record/\$" "$T/q.calls") $(grep -c -e "--prefix record/entries/\$" -e "--prefix record/entries/ " "$T/q.calls")"
# A record imported before the markers has none: every entry is read, as before.
unmarked_archive() { own_archive; rm -f "$KOTO_STORE/context/$S/record/archive/"*; filler 3; }
run_archived unmarked_archive
eq "an archived citation on a record without markers is still kept" "0|null 3" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"
eq "  ... from a read of every entry" 1 "$(grep -c -e "--prefix record/entries/ " "$T/q.calls")"
# One that gained a marked entry since, its cited row only in an unmarked
# entry: every entry is read, so the citation isn't lost.
mixed_archive() { own_archive; rm -f "$KOTO_STORE/context/$S/record/archive/"*; archive_row "$(printf '%s' "$SETTLED3" | jq -c '.decision = "5"')"; }
run_archived mixed_archive
eq "an archived citation whose row only an unmarked entry holds is still kept" "0|null 3" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"
eq "  ... from a read of every entry" 1 "$(grep -c -e "--prefix record/entries/ " "$T/q.calls")"
# A marker whose entry isn't there (its write failed after the marker) names nothing.
orphan_archive() { own_archive; printf '{"n":9}' > "$KOTO_STORE/context/$S/record/archive/000009"; }
run_archived orphan_archive
eq "a marker naming no entry is skipped" "0|null 3" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"

run "holding none w1" "$(printf 'Questions:\n1. first?\n\n2) second (decision 3)\nThat is all.\n3. not an item\n')" "$WORKER" "[$ENTRY]"
eq "the part runs over blank lines and ends at the first other line" "first?|second (decision 3)" "$(list | jq -r '[.[].text] | join("|")')"

# --- lines outside the part ------------------------------------------------------------

REPORT_TEXT='Verdict: done.
Should the cap be 400 or 1000?
Please decide whether to ship.
Waiting on the release decision from the vendor.
```
Is this a question in a log?
```
> Is this a quoted question?
~~~
please decide inside a tilde fence
~~~
Last line, without a newline, is a question?'
run "holding none w1" "$REPORT_TEXT" "$WORKER"
eq "a line ending in ?, a decision phrasing and a last line without a newline are questions" \
    "Should the cap be 400 or 1000?|Please decide whether to ship.|Last line, without a newline, is a question?" "$(list | jq -r '[.[].text] | join("|")')"
eq "the phrasing addressed to a person is marked" "false true false" "$(list | jq -r '[.[].addressed | tostring] | join(" ")')"
run "holding none w1" "$(printf 'Should it ship?\r\nDone.\r\n')" "$WORKER"
eq "a CRLF line is read without its carriage return" "Should it ship?" "$(list | jq -r '.[0].text')"
# A checkpoint report's questions are read as a report's are (shirabe#491).
VIA=progress run "progress none w1" "$(printf 'Checkpoint 1 reached.\nQuestions:\n1. Should the cap be 400 or 1000?\n')" "$WORKER"
eq "a checkpoint report's question is read, with its holding" "0 questions Should the cap be 400 or 1000?" "$RC $(word) $(list | jq -r '.[0].text')"

# --- verdicts --------------------------------------------------------------------------

run "holding none w1" "Done. Nothing to ask." "$WORKER"
eq "no question gives none" "0 none" "$RC $(word)"
run "holding none w1" "" "$WORKER"
eq "an empty report is unreadable" "0 unreadable" "$RC $(word)"
run "holding none w1" "$(for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "Question $i?"; done)" "$WORKER"
eq "eleven questions overflow" "0 overflow" "$RC $(word)"
koto context get "$S" coord/questions.json >/dev/null 2>&1
eq "an overflow stores no list" 1 "$?"
run "holding none w1" "$(for i in 1 2 3 4 5 6 7 8 9 10; do echo "Question $i?"; done)" "$WORKER"
eq "ten questions are within the cap" "questions 10" "$(printf '%s' "$OUT" | cut -d' ' -f1-2)"
run "holding none w1" "$(printf 'Is %s?' "$(printf '%400s' '' | tr ' ' x)")" "$WORKER"
eq "a question over 400 characters overflows" "0 overflow" "$RC $(word)"

# --- no holding ------------------------------------------------------------------------

run "unknown w1" "$(cat "$HERE/testdata/report-questions/questions-shape.txt")" "" "[$ENTRY]"
eq "no holding: every citation is dropped" "null null" "$(list | jq -r '[.[].cite | tostring] | join(" ")')"
eq "no holding: the source is the topic the report named" "worker w1" "$(list | jq -r '.[0].source')"
run "refused w1 pr-closed" "Keep it?" "$WORKER"
eq "a refused holding counts as none" "worker w1 null" "$(list | jq -r '.[0] | "\(.source) \(.cite)"')"

# --- a coordinator's first lines ---------------------------------------------------------

escalation() { # escalation <n> <round> [question]: an escalation as decision-render.sh renders it
    printf 'Decision %s round %s.\n\nThe context.\n\nThe problem.\n\n%s\n1. wait (recommended: the release is Friday)\n   one upgrade carries both\n2. merge now\n   the format lands this week\n\nAnswer naming decision %s round %s and an option, or give another outcome with its reason.\n' "$1" "$2" "${3:-Merge before the release?}" "$1" "$2" > "$T/esc"
    printf 'Digest: %s\n' "$(sha < "$T/esc")" >> "$T/esc"
    cat "$T/esc"
}
run "holding none rr" "$(escalation 4 1)" "$COORD"
eq "escalation: one item from a coordinator holding" "0 questions 1" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "escalation: its question, options, recommendation and source" \
    'escalation|Merge before the release?|wait -- one upgrade carries both,merge now -- the format lands this week|wait|coordinator rr #4 round 1|4 1' \
    "$(list | jq -r '.[0] | "\(.kind)|\(.text)|\(.options | join(","))|\(.recommended)|\(.source)|\(.n) \(.round)"')"
# A coordinator's escalation as decision-render.sh renders it now names its
# questions by identity; it is read back in the next section.
RENDERED_ESC='{"decision":"4","round":"1","question":"Merge before the release?",
  "options":"merge now -- the format lands this week\nwait -- one upgrade carries both","state":"escalated",
  "source":"self [20260926T080000Z raise 2]","verdict":"escalate","recommendation":"wait","reason":"the release is Friday",
  "context":"The context.","problem":"The problem.","grounds":"scope","target":"coordinator ws","owed":"escalation","updated":"2026-09-26T09:00Z"}'

run "holding none rr" "$(escalation 4 1 | sed 's/The problem./A changed problem./')" "$COORD"
eq "escalation: a body that doesn't hash to its digest is unreadable" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1 | sed '$d')" "$COORD"
eq "escalation: one without its digest line is unreadable" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1)" "$COORD" \
    '[{"decision":"2","round":"0","question":"Merge before the release?","options":"wait\nmerge now","state":"proposed","source":"coordinator rr #4 round 1 [20260926T070000Z report 3.1]","updated":"2026-09-26T09:00Z"}]'
eq "escalation: a re-sent one already opened gives none" "0 none" "$RC $(word)"
run "holding none rr" "$(escalation 4 2)" "$COORD" \
    '[{"decision":"2","round":"0","question":"Merge before the release?","options":"wait\nmerge now","state":"settled","source":"coordinator rr #4 round 1 [20260926T070000Z report 3.1]","outcome":"wait; reason: r","decided_by":"a person","updated":"2026-09-26T09:00Z"}]'
eq "escalation: a later round of the same entry opens anew" "questions 1" "$(printf '%s' "$OUT" | cut -d' ' -f1-2)"
run "holding none w1" "$(escalation 4 1)" "$WORKER"
eq "escalation: from a worker holding the first line is ordinary text" "question|Merge before the release?" "$(list | jq -r '[.[] | "\(.kind)|\(.text)"] | join(" ")')"
run "unknown rr" "$(escalation 4 1)" ""
eq "escalation: with no holding the first line is ordinary text" "question" "$(list | jq -r '[.[].kind] | unique | join(" ")')"
run "holding none rr" "$(escalation 4 1 | sed 's/$/\r/')" "$COORD"
eq "escalation: one relayed with CRLF line ends is unreadable, not a worker's question" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(printf 'Hi, relaying this.\n'; escalation 4 1)" "$COORD"
eq "escalation: one with a line put before its first is unreadable, not a worker's question" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(printf 'Hi, relaying this.\n'; escalation 4 1; printf 'Thanks.\n')" "$COORD"
eq "escalation: one with a line before and a line after is unreadable, not a worker's question" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1 | sed 's/^/> /')" "$COORD"
eq "escalation: one relayed as a quote is unreadable, not dropped" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1 | sed 's/^/    /')" "$COORD"
eq "escalation: one indented as a code block is unreadable, not a worker's question" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1 | sed 's/^/ > /')" "$COORD"
eq "escalation: one quoted after a space is unreadable, not dropped" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(printf 'Done with the first half.\nShould the second half wait for the release?\n')" "$COORD"
eq "a coordinator's ordinary report, with no digest line, still gives its questions" "question|Should the second half wait for the release?" \
    "$(list | jq -r '[.[] | "\(.kind)|\(.text)"] | join(" ")')"

withdrawal() { # withdrawal <n> <round>: a withdrawal as decision-render.sh renders it
    printf 'Withdrawn: decision %s round %s.\n\nMerge before the release?\n\nNew evidence reopened this decision, so the escalation is withdrawn. No answer is needed.\n' "$1" "$2"
}
OPEN_UP='[{"decision":"2","round":"1","question":"Merge before the release?","options":"wait\nmerge now","state":"escalated","source":"coordinator rr #4 round 1 [20260926T070000Z report 3.1]",
  "verdict":"escalate","recommendation":"wait","reason":"r","context":"c","problem":"p","grounds":"scope","target":"a person","updated":"2026-09-26T09:00Z"}]'
run "holding none rr" "$(withdrawal 4 1)" "$COORD" "$OPEN_UP"
eq "withdrawal: an item naming the source it reopens" "withdrawal|coordinator rr #4 round 1|4 1" \
    "$(list | jq -r '.[0] | "\(.kind)|\(.source)|\(.n) \(.round)"')"
run "holding none rr" "$(withdrawal 5 1)" "$COORD" "$OPEN_UP"
eq "withdrawal: of an entry never opened gives none" "0 none" "$RC $(word)"
run "holding none rr" "$(printf 'Relaying:\n'; withdrawal 4 1)" "$COORD" "$OPEN_UP"
eq "withdrawal: one with a line put before it is unreadable, not a worker's question" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1 | sed 's/^/> /')" "$COORD" "$OPEN_UP"
eq "withdrawal: one relayed as a quote is unreadable, not dropped" "0 unreadable" "$RC $(word)"
# The contract with decision-render.sh: a withdrawal it renders reads back
# as a withdrawal, so the exact-shape check can't drift from the renderer.
RENDERED_WDR=$(printf '%s' "$RENDERED_ESC" | jq -c '.state = "coordinator-verdict" | .owed = "withdrawal" | .asked = "2026-09-26T09:05Z" | del(.verdict)')
WDR="coordinate-roadmap-wdr-$RUNSTAMP"
found_session "$WDR" "$(roadmap_vars wdr | jq -c '.REPORTS_TO = "ws"')"
seed_session "$WDR" "$(record_json roadmap wdr | jq -c --argjson e "[$RENDERED_WDR]" '.decisions = {next: 5, entries: $e}')"
log_to "$WDR" reconcile decision_next
log_capture "$WDR" DECISION_NEXT "$(bash "$HERE/coord-log.sh" seal --session "$WDR" --state decision_next --token "withdraw 4")"
log_to "$WDR" decision_next decision_withdraw
bash "$HERE/decision-render.sh" --session "$WDR" --state decision_withdraw --kind withdrawal > /dev/null 2> "$T/render.err" ||
    bad "the round trip renders a withdrawal" "$(cat "$T/render.err")"
run "holding none rr" "$(koto context get "$WDR" coord/decision_message.txt)" "$COORD" "$OPEN_UP"
eq "round trip: decision-render.sh's withdrawal reads back as a withdrawal of that source" "0 withdrawal|coordinator rr #4 round 1" \
    "$RC $(list | jq -r '.[0] | "\(.kind)|\(.source)"')"
run "holding none rr" "$(withdrawal 4 1; printf 'Should the second half wait for the release?\n')" "$COORD" "$OPEN_UP"
eq "withdrawal: one with the sender's own question after it is unreadable, never the question dropped" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1; printf '\n'; withdrawal 5 1)" "$COORD" "$OPEN_UP"
eq "withdrawal: two relayed together are unreadable, never the second lost" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1 | sed 's/$/\r/')" "$COORD" "$OPEN_UP"
eq "withdrawal: one with CRLF line ends is unreadable" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1 | sed '1s/round 1\./round 1.5 extra/')" "$COORD" "$OPEN_UP"
eq "withdrawal: a first line with more after it is unreadable, not read as round 1" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1 | sed 's/No answer is needed\./Answer anyway./')" "$COORD" "$OPEN_UP"
eq "withdrawal: an altered closing sentence is unreadable" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(withdrawal 4 1)" "$COORD" \
    "[$(printf '%s' "$OPEN_UP" | jq -c '.[0] | .state = "settled" | .outcome = "wait; reason: r" | .decided_by = "a person" | .owed = "reply" | del(.verdict)')]"
eq "withdrawal: of a settled entry is an item too, which reopens it" "withdrawal|coordinator rr #4 round 1" \
    "$(list | jq -r '.[0] | "\(.kind)|\(.source)"')"
run "unknown -" "Should it ship?" ""
eq "a report that names no dispatch topic is unreadable" "0 unreadable" "$RC $(word)"
run "holding none rr" "$(escalation 4 1 "Merge $(printf '%420s' '' | tr ' ' x) before the release?")" "$COORD"
eq "a coordinator's escalation isn't held to the 400-character cap" "0 questions 1" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
run "holding none rr" "$(printf 'Answer: decision 4 round 1.\n\nOutcome: wait\n')" "$COORD" "$OPEN_UP"
eq "an Answer: first line is ordinary text" "0 none" "$RC $(word)"

# --- questions held by identity -----------------------------------------------------------
# Questions koto lists open at this session (koto decisions open --at), raised
# by the reporting worker, are items whatever the report says; a text line
# naming an identity opens nothing. Fixtures for the koto stand-in
# (testdata/koto-decisions), written for each run's session by PRE.
QA=0a1b2c3d-a/000000000002
QB=0a1b2c3d-b/000000000003
qkey() { printf '%s' "$1" | tr '/' '_'; }
KD() { mkdir -p "$KOTO_STORE/decisions/$1"; printf '%s' "$KOTO_STORE/decisions/$1"; }
CONTENT='{"context":"CTX","problem":"PROB","ask":"Which store, @alice?","question":"CTX\n\nPROB\n\nWhich store, @alice?","options":[{"label":"SQLite","reason":"one file"},{"label":"Postgres","reason":"shared"}],"ground":"G","waiting":[],"label":"cache"}'
# OPEN: "<identity>:<raiser session>[:<machine>]" triples koto's combined read
# lists waiting on the run's session; UNREAD: "<machine>" labels whose part of
# the tree koto couldn't read. WAITS: unset, each item has `waiting_on`
# naming the run's session and no `waiting_on_now`, as a koto before the
# field gives; "<waiting_on>|<waiting_on_now>" sets both (RUN stands for the
# run's session; an empty side leaves that field out).
OPEN= UNREAD= WAITS=
open_pre() {
    local p q='[]' u='[]' m rest
    rm -rf "$KOTO_STORE/decisions"
    for p in $OPEN; do
        rest=${p#*:}
        m=this-host
        case "$rest" in *:*) m=${rest#*:}; rest=${rest%%:*} ;; esac
        q=$(printf '%s' "$q" | jq -c --arg i "${p%%:*}" --arg r "$rest" --arg m "$m" --arg s "$S" --arg w "$WAITS" \
            'def run: gsub("RUN"; $s);
             (if $w == "" then {waiting_on: "session:\($s)"}
              else ($w | split("|")) as [$on, $now]
                | (if $on == "" then {} else {waiting_on: ($on | run)} end)
                + (if ($now // "") == "" then {} else {waiting_on_now: ($now | run)} end) end) as $waits
             | . + [{identity: $i, question: "Which store?", raised_by: $r, machine: $m, age_seconds: 30,
                   kind: "open", raiser_ended: false, key: null, links: [], anomalies: []} + $waits]')
        printf '%s' "$CONTENT" > "$(KD content)/$(qkey "${p%%:*}").json"
    done
    for m in $UNREAD; do
        u=$(printf '%s' "$u" | jq -c --arg m "$m" '. + [{machine: $m, part: "sessions under \($m)", reason: "timed out after 3 seconds"}]')
    done
    printf '{"v":1,"items":%s,"unread":%s}' "$q" "$u" > "$(KD open-fleet)/$S.json"
}
PRE=open_pre
OPEN="$QA:work-on-w1"
run "holding none w1" "Done with the first half." "$WORKER"
eq "identity: a question the worker raised is an item, though the report asks nothing" "0 questions 1" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
eq "identity: its identity, ask, labels and source, read from koto" "question|$QA|Which store, &#64;alice?|SQLite,Postgres|question $QA|null" \
    "$(list | jq -r '.[0] | "\(.kind)|\(.identity)|\(.text)|\(.options | join(","))|\(.source)|\(.cite)"')"
# A question waits on this run once a takeover is followed: koto names the
# run in `waiting_on_now` while `waiting_on` still names the superseded run or
# the anchor it was addressed to (shirabe#2833).
OPEN="$QA:w1" WAITS="session:coordinate-roadmap-feat-$RUNSTAMP-prev|session:RUN"
run "holding none w1" "Done with the first half." "$WORKER"
eq "identity: a question addressed to a superseded run, waiting on this one now, is an item" "0 questions 1|$QA" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
WAITS="anchor:anchor-taken-over|session:RUN"
run "holding none w1" "Done with the first half." "$WORKER"
eq "identity: a question addressed to an anchor taken over by this run is an item" "0 questions 1|$QA" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
WAITS="session:RUN|session:coordinate-roadmap-feat-$RUNSTAMP-next"
run "holding none w1" "Done." "$WORKER"
eq "identity: one addressed to this run that waits on another run now is no item" "0 none" "$RC $(word)"
# A koto too old to give `waiting_on_now`: `waiting_on` alone decides.
WAITS="session:RUN|"
run "holding none w1" "Done." "$WORKER"
eq "identity: with no waiting_on_now, one waiting on this run is an item" "0 questions 1|$QA" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
WAITS="session:coordinate-roadmap-feat-$RUNSTAMP-prev|"
run "holding none w1" "Done." "$WORKER"
eq "identity: with no waiting_on_now, one waiting on a superseded run is no item" "0 none" "$RC $(word)"
WAITS=
OPEN="$QA:w1:other-host"
run "holding none w1" "Done with the first half." "$WORKER"
eq "identity: a worker question raised on another machine is listed" "0 questions 1|$QA" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
unknown() { printf '%s' "$OUT" | tr ' ' '\n' | grep '^unknown:'; }
OPEN= UNREAD="far-host"
run "holding none w1" "Done." "$WORKER"
eq "identity: an unread part is unknown for its machine, not zero questions" "0 none|unknown:far-host" "$RC $(word)|$(unknown)"
OPEN="$QA:w1" UNREAD="far-host near-host far-host"
run "holding none w1" "Done." "$WORKER"
eq "identity: listed questions keep their count, and each unread machine is named once" "0 questions 1|unknown:far-host/near-host" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(unknown)"
UNREAD=
# The read is the combined one: owner, the run's session and format v1.
OPEN="$QA:w1"
run "holding none w1" "Should the second half wait for the release?" "$WORKER"
eq "identity: koto is read with --person owner --at <session> --format v1" "1" \
    "$(grep -c -- "decisions open --person owner --at $S --format v1" "$KOTO_STORE/calls")"
eq "identity: a session named by the topic alone is the worker's too, and a bare question line still opens" "question|$QA question|" \
    "$(list | jq -r '[.[] | "\(.kind)|\(.identity // "")"] | join(" ")')"
OPEN=
run "holding none w1" "$(printf 'Should we settle %s?\n' "$QB")" "$WORKER"
eq "identity: an identity found only in the text opens nothing" "0 none" "$RC $(word)"
OPEN="$QA:w1"
run "holding none w1" "$(printf 'Done.\nShould we settle %s?\n' "$QB")" "$WORKER"
eq "identity: only koto's listing opens; the line naming another identity is dropped" "1 $QA" "$(list | jq -r '"\(length) \(.[0].identity)"')"
OPEN="$QA:work-on-w9"
run "holding none w1" "Done." "$WORKER"
eq "identity: a question another session raised is no item" "0 none" "$RC $(word)"
OPEN="$QA:w1 $QA:w1"
run "holding none w1" "Done." "$WORKER"
eq "identity: one koto lists twice is one item" "0 questions 1" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
OPEN="$QA:w1"
run "holding none w1" "Done." "$WORKER" \
    "[{\"decision\":\"2\",\"round\":\"0\",\"question\":\"Which store?\",\"options\":\"\",\"state\":\"proposed\",\"source\":\"question $QA [20260926T070000Z report 3.1]\",\"updated\":\"2026-09-26T09:00Z\"}]"
eq "identity: one that already has an entry adds none" "0 none" "$RC $(word)"
# --- a plain checkpoint message ------------------------------------------------------------
# A `progress` message that asks nothing and names no question is answered
# without koto's list of open questions (shirabe#3560). Everything else reads
# the list, and so does a plain one while wait_target lists a question here
# with no entry. koto lists QA throughout, so `none` shows the list unread and
# `questions 1` shows it read.
NONE_LISTED='{"path":"none","passed_over":[],"waiting":[],"unentered":[]}'
EVENT=progress TARGET=$NONE_LISTED LINK=
# The worker has a request leg that koto reads here, so it's on this machine.
MESSAGE_WORKER=$WORKER
WORKER=$(holding w1 '{"entry_point":"/shirabe:work-on","return_path":"leg req-1:work-on"}')
mkdir -p "$KOTO_STORE/requests"
echo '{"request":{"request_id":"req-1","legs":{"work-on":{"disposition":"open"}}}}' > "$KOTO_STORE/requests/req-1.json"
plain_pre() {
    open_pre
    [ -z "$EVENT" ] || log_evidence "$S" wait "{\"event\":\"$EVENT\",\"unit\":\"w1\"}"
    [ -z "$TARGET" ] || { printf '%s' "$TARGET" > "$T/target"; koto context add "$S" wait_target --from-file "$T/target"; }
    [ -z "$LINK" ] || { echo coordinate-roadmap-feat-before > "$T/link"; koto context add "$S" "$LINK" --from-file "$T/link"; }
    : > "$KOTO_STORE/calls"
}
lists() { grep -c -- "decisions open" "$KOTO_STORE/calls"; }
# crossed: the exit, the verdict's first two words, and how often koto's list was read.
crossed() { printf '%s %s, list read %s' "$RC" "$(printf '%s' "$OUT" | cut -d' ' -f1-2 | sed "s, sealed:.*,,")" "$(lists)"; }
# unplaced: the verdict's count of lines that seem to ask something.
unplaced() { printf '%s' "$OUT" | tr ' ' '\n' | sed -n 's/^unplaced://p'; }
PLAIN='Checkpoint 1 reached: the loader is written. Next: its tests.'
PRE=plain_pre OPEN="$QA:w1"
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "plain progress: none, without koto's list" "0 none, list read 0" "$(crossed)"
VIA=progress run "progress 12 w1" "$PLAIN" "$WORKER"
eq "plain progress naming a pull request: none, without koto's list" "0 none, list read 0" "$(crossed)"
VIA=progress run "progress none w1" "$PLAIN" "$MESSAGE_WORKER"
eq "plain progress from a message-path worker, which may be on another machine: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
VIA=progress run "progress none w1" "$PLAIN" "$(holding w1 '{"entry_point":"/shirabe:work-on","return_path":"leg req-2:work-on"}')"
eq "plain progress from a worker whose request koto can't read here: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
VIA=progress run "progress none w1" "$PLAIN" "$(holding w1 '{"entry_point":"/shirabe:work-on","return_path":"leg req-1:deliver"}')"
eq "plain progress from a worker whose leg its request doesn't have: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
VIA=progress run "progress none w1" "$PLAIN" "$(holding w1 '{"entry_point":"/shirabe:coordinate","return_path":"leg req-1:work-on"}')"
eq "plain progress from a nested coordinator, whose own worker may be on another machine: koto's list is read" "1" "$(lists)"
VIA=progress run "progress none w1" "$PLAIN" "$(holding w1 '{"entry_point":"coordinate","return_path":"leg req-1:work-on"}')"
eq "the entry point without its prefix: plain progress from a nested coordinator, whose own worker may be on another machine: koto's list is read" "1" "$(lists)"
TARGET=
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "plain progress before any wait_target: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
TARGET='{"path":"none"}'
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "plain progress with a wait_target that lists no unentered: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
TARGET="{\"path\":\"none\",\"unentered\":[{\"identity\":\"$QA\",\"raiser\":\"w1\"}]}"
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "plain progress while a question is listed as unentered: koto's list is read and the question is an item" "0 questions 1, list read 1" "$(crossed)"
TARGET='not json'
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "plain progress with a wait_target that can't be read: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
TARGET=$NONE_LISTED
# A run that continues another reads the list whatever its holding says: a
# re-brief moves a taken-over worker's `dispatched` past the run's start.
for LINK in koto/links/continues/coordinate-roadmap-feat-before coord/predecessor coord/predecessor_carry.json; do
    for day in 2026-09-25 2026-09-27; do
        ROW=$(holding w1 "{\"entry_point\":\"/shirabe:work-on\",\"return_path\":\"leg req-1:work-on\",\"dispatched\":\"$day\"}")
        VIA=progress run "progress none w1" "$PLAIN" "$ROW"
        eq "plain progress on a run with $LINK, its worker's date $day: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
    done
done
LINK=
# reads <label> <text>: a progress message with this text has koto's list read.
reads() {
    VIA=progress run "progress none w1" "$2" "$WORKER"
    eq "progress with $1: koto's list is read" "1" "$(lists)"
}
reads "a Questions part" "$(printf 'Checkpoint 1.\nQuestions:\n1. Pin v2\n')"
eq "  ... and both questions are items" "$QA Pin v2" "$(list | jq -r '[.[] | .identity // .text] | join(" ")')"
eq "  ... with nothing left unplaced" "" "$(unplaced)"
# Text no question can be taken from: with none in koto either, the verdict
# is none and counts the lines that seem to ask something.
OPEN=
# opens_none <label> <text> <n>
opens_none() {
    reads "$1" "$2"
    eq "  ... and it opens nothing, its lines counted as unplaced" "0 none, unplaced $3" "$RC $(word), unplaced $(unplaced)"
}
opens_none "a Questions line and nothing under it" "$(printf 'Checkpoint 1.\nQuestions:\n')" 1
opens_none "a sentence under Questions" "$(printf 'Checkpoint 1.\nQuestions:\n\nPin v2 or v1\n')" 1
opens_none "an unnumbered item under Questions" "$(printf 'Checkpoint 1.\nQuestions:\n- Pin v2 or v1\n')" 1
reads "a line ending in a question mark" "$(printf 'Checkpoint 1.\nShould the loader pin v2?\n')"
opens_none "a question inside a line" "Should the loader pin v2? I go on with v1 until I hear." 1
opens_none "a question in a quoted line" "$(printf 'Checkpoint 1.\n> Should the loader pin v2?\n')" 1
opens_none "a question in fenced code" "$(printf 'Checkpoint 1.\n```\nPin v2?\n```\n')" 1
opens_none "a decision phrasing in a quoted line" "$(printf 'Checkpoint 1.\n> Please decide whether to ship.\n')" 1
for head in '**Questions:**' '## Questions' 'questions:' '**Open questions**' 'Question 1:' 'Questions for you:' \
    '## Questions for the coordinator' 'Two questions for you:' 'Questions (2):' 'Question(s):' 'Questions.' '### Questions & blockers' \
    'I have two questions that need your answer before I go on with the loader:' '**My questions about the pin and the loader so far**' \
    '- Open questions:' '1. **Questions**' 'Checkpoint 1: two questions for you:' 'Checkpoint 1 reached: loader written. Questions:' \
    '## Checkpoint 1: questions' '**Checkpoint 1: questions for you**' '## Questions for the coordinator about the loader: pinning' \
    'open_questions:' 'No blocking questions:' 'No open questions: none yet' 'Questions: none yet' 'Questions: none.' \
    'No blocking questions.' '## No open questions' '<summary>Questions</summary>' '<b>Questions</b>' '<h2>Questions</h2>'; do
    opens_none "a numbered item under $head" "$(printf 'Checkpoint 1.\n%s\n1. Pin v2 or v1\n' "$head")" 1
done
opens_none "a single dash under a Questions line" "$(printf 'Questions\n-\n\nPin v2 or v1.\n')" 1
opens_none "a question after Question:" "$(printf 'Checkpoint 1.\nQuestion: pin v2 or v1\n')" 1
# A line that only speaks of a question can't be told from one that asks.
for text in 'I have two questions for you before I go on: pin v2 or v1' 'Questions about the loader pin before I go on: pin v2 or v1' \
    'Question - pin v2 or v1 for the loader' 'Question 1 - pin v2 or v1, I need to know' 'No blocking question: pin v2 or v1' \
    'No open questions but one question is left on the pin' 'Q1: pin v2 or v1' '(Q1) pin v2 or v1' 'Q: pin v2 or v1' \
    '[Q1] pin v2 or v1' 'a) Q1: pin v2 or v1' '<b>Q1</b>: pin v2 or v1' 'No open questions:' \
    '**Q**: pin v2 or v1' '`Q`: pin v2 or v1' '<b>Q</b>: pin v2 or v1' '- [x] Q1: pin v2 or v1' '[1] Q1: pin v2 or v1' \
    '1\. Q1: pin v2 or v1' '| 1 | Q1: pin v2 or v1 |' '<a href="x">Q1</a>: pin v2 or v1' '<br/>Q1: pin v2 or v1' 'Q：pin v2 or v1' \
    '<Q1: pin v2 or v1>' '<Q: pin v2 or v1>' '- <Q1: pin v2 or v1>' '<Q1>: pin v2 or v1' \
    'Pin v2？ I go on with v1.' \
    'Checkpoint 1: loader written. Questions: none.' 'Loader written, no open questions.' \
    'Questions: no. 1 is pin v2 or v1' 'Questions: no. 1: pin v2 or v1, no. 2: keep v1' 'Questions: 0) pin v2 or v1' \
    'Questions: none. Pin v2 or v1' 'No open questions. Pin v2 or v1' 'blocked>question: pin v2 or v1' '| Case | Question | Owner |' \
    'Checkpoint 1 reached: the questions view is written and its tests pass.' '- Renamed questions'; do
    opens_none "the line [$text]" "$(printf 'Checkpoint 1.\n%s\n' "$text")" 1
done
# Every label form behind every mark: one message a mark, each form a part of its
# own, and each has to be taken or counted.
FORMS=('Q1: pin v2 or v1' 'Q1. pin v2 or v1' 'Q1) pin v2 or v1' 'Q1 pin v2 or v1' 'Q1 - pin v2 or v1' 'Q: pin v2 or v1' \
    'Q. pin v2 or v1' 'Q - pin v2 or v1' 'q1: pin v2 or v1' 'q: pin v2 or v1' 'q：pin v2 or v1' 'Question: pin v2 or v1' 'Question 1: pin v2 or v1' \
    'Pin v2 or v1?' 'Questions:' 'Questions' '## Questions' 'Open questions:' 'Questions for you:')
LABELS=(Q1 Q 'Question 1' Question)
each_counts() { # each_counts <mark, @ where the form stands> <form>...
    local m=$1 f t='Checkpoint 1.'; shift
    for f; do t+=$'\n\n'${m%%@*}$f${m#*@}$'\n\nNext: tests.'; done
    reads "$# forms in [$m]" "$t"
    eq "  ... and each is taken or counted" "$#" "$(($(list | jq length) + $(unplaced)))"
}
for mark in '@' '- @' '* @' '+ @' '1. @' '1) @' '(1) @' 'a) @' '- [ ] @' '- [x] @' '• @' '> @' '> - @' '> > @' '## @' '| 1 | @ |' \
    '**@**' '__@__' '*@*' '_@_' '- **@**' '> **@**' '`@`' '- `@`' '~~@~~' '<@>' '- <@>' '[@]' '(@)' '"@"' '<b>@</b>' '<li>@</li>' \
    '<p class="x">@</p>' '<!-- @ -->' '&nbsp;@'; do
    each_counts "$mark" "${FORMS[@]}"
done
for mark in '**@**: pin v2 or v1' '**@:** pin v2 or v1' '**@** pin v2 or v1' '_@_: pin v2 or v1' '`@`: pin v2 or v1' '`@` pin v2 or v1' \
    '<@>: pin v2 or v1' '<@> pin v2 or v1' '[@]: pin v2 or v1' '(@) pin v2 or v1' '<b>@</b> pin v2 or v1' '> **@** pin v2 or v1'; do
    each_counts "$mark" "${LABELS[@]}"
done
VIA=progress run "progress none w1" 'Checkpoint 1: `grep -q` is gone from Q2x and the jq filter.' "$WORKER"
eq "a small q as an option, or a Q inside a word, is no label" "0 none, list read 0" "$(crossed)"
for text in 'I have two questions for you.' 'Questions for the coordinator on this checkpoint' '- Questions for you'; do
    reads "an item under [$text]" "$(printf 'Checkpoint 1.\n%s\n1. Pin v2 or v1\n' "$text")"
    eq "  ... and it's counted as unplaced" "0 none, yes" "$RC $(word), $([ "$(unplaced)" -ge 1 ] && echo yes)"
done
for none in 'No blocking questions:' 'No blocking questions.' 'None.' 'Questions: none'; do
    for under in 'Pin v2 or v1' '(1) Pin v2 or v1'; do
        opens_none "[$under] under [$none] in a questions part" "$(printf '## Questions\n%s\n%s\n' "$none" "$under")" 1
    done
done
opens_none "a none line with a fenced question right under it" "$(printf 'Checkpoint 1.\nNo blocking questions:\n```\nPin v2 or v1\n```\n')" 1
opens_none "a question under a heading that ends by saying there are no others" "$(printf '## Questions\n- Pin v2 or v1. No other questions.\n')" 1
opens_none "the same with a number and a comma" "$(printf '## Questions\n\nPin v2 or v1, no further questions.\n\nNext: tests.\n')" 1
opens_none "a label under a heading" "$(printf '## Questions\nQ1: pin v2 or v1, no other questions.\n')" 1
opens_none "a none line right above the next line of a list" "$(printf -- '- No open questions.\n- Next: tests\n')" 1
opens_none "text under a none line that ends in a colon" "$(printf 'Checkpoint 1.\nNo blocking questions:\nPin v2 or v1\n')" 1
opens_none "an item under a none item that ends in a colon" "$(printf -- '- No blocking questions:\n  - Pin v2 or v1\n')" 1
for none in 'No blocking questions.' 'None.' '- No open questions.'; do
    opens_none "an item under [$none] in a questions part" "$(printf '## Questions\n%s\n1. Pin v2 or v1\n' "$none")" 1
done
opens_none "two items under a heading in another form" "$(printf 'Checkpoint 1.\n## Questions\n\n- Pin v2 or v1,\nfor the loader\n- Drop v1 or keep it\n\nNext: tests.\n')" 3
# beside <label> <text> <taken> <n>: the questions taken, and the rest counted.
beside() {
    reads "$1" "$2"
    eq "  ... the one in the right shape is an item, the other is counted" "$3, unplaced $4" "$(list | jq -r '[.[] | .text] | join("|")'), unplaced $(unplaced)"
}
beside "an unnumbered item after a numbered one" "$(printf 'Questions:\n1. Pin v2 or v1\n- Drop v1 or keep it\n')" "Pin v2 or v1" 1
for item in '2.Drop v1 or keep it' 'b) Drop v1 or keep it' 'Drop v1 or keep it'; do
    beside "[$item] after a numbered item" "$(printf 'Questions:\n1. Pin v2 or v1\n%s\n\nNext: tests.\n' "$item")" "Pin v2 or v1" 1
done
beside "a quoted question above one on a line of its own" "$(printf '> Drop v1?\nPin v2?\n')" "Pin v2?" 1
beside "a question inside a line above one on a line of its own" "$(printf 'Pin v2? I go on with v1.\nWhich store?\n')" "Which store?" 1
# Words that say there are none are plain.
OPEN="$QA:w1"
for text in 'Questions: none' 'Questions: none.' '**Questions**: none' '**No open questions**.' '`Questions`: none.' 'open_questions: none' 'Question(s): none' '**Questions:** none so far.' 'No questions.' \
    'No open questions' '## No open questions' '**No open questions.**' '- No open questions.' 'No further questions for you.' \
    'There are no questions for you right now.' 'No questions from my side.' "$(printf '## Questions\n\nNone.\n\nNext: tests.')" \
    "$(printf '**Open questions:**\nNone.\n\nNext: tests.')" "$(printf '## Questions\nNo open questions.')" \
    "$(printf '## Questions for you\n- None\n\nNext: tests.')" "$(printf 'Questions: none.\n\n1. Next: tests')"; do
    VIA=progress run "progress none w1" "$(printf 'Checkpoint 1.\n%s\n' "$text")" "$WORKER"
    eq "progress that asks nothing [$(printf '%s' "$text" | tr '\n' ' ')]: without koto's list" "0 none, list read 0" "$(crossed)"
done
reads "a decision phrasing" "$(printf 'Checkpoint 1.\nPlease decide whether to ship.\n')"
reads "the identity of a question" "Checkpoint 1. I raised $QA about the loader."
reads "an escalation's first line further down" "$(printf 'Checkpoint 1.\nDecision 4 round 1.\n')"
reads "the same, quoted" "$(printf 'Checkpoint 1.\n> Decision 4 round 1.\n')"
# A long line of marks: seconds, not minutes.
AT=$SECONDS
VIA=progress run "progress none w1" "$(printf 'Checkpoint 1.\n'; printf '%60000s\n' '' | tr ' ' '-')" "$WORKER"
eq "a line of 60,000 dashes is plain" "0 none, list read 0" "$(crossed)"
AT=$((SECONDS - AT)); [ "$AT" -le 15 ] && AT=soon
eq "  ... and it is read soon" soon "$AT"
reads "a coordinator's fixed line" "$(printf 'Checkpoint 1.\nWithdrawn: decision 4 round 1.\n')"
VIA=progress run "progress none w1" "$(for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "Question $i?"; done)" "$WORKER"
eq "progress over the cap: overflow, as before" "0 overflow, list read 1" "$RC $(word), list read $(lists)"
VIA=progress run "progress none w1" "" "$WORKER"
eq "an empty progress message is unreadable, as before" "0 unreadable" "$RC $(word)"
# Only the event decides: a report take_report demoted reads as progress too.
EVENT=report
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "a report demoted to progress: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
EVENT=
VIA=progress run "progress none w1" "$PLAIN" "$WORKER"
eq "a progress verdict with no event in the log: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
EVENT=progress
VIA=progress run "refused w1 head" "$PLAIN" "$WORKER"
eq "progress whose pull request was refused: koto's list is read" "1" "$(lists)"
VIA=progress run "unknown w1" "$PLAIN" "$WORKER"
eq "progress from a worker with no holding: koto's list is read" "1" "$(lists)"
EVENT=report
run "holding none w1" "$PLAIN" "$WORKER"
eq "a report with the same text: koto's list is read" "0 questions 1, list read 1" "$(crossed)"
OPEN=
run "holding none w1" "Should the loader pin v2? I go on with v1 until I hear." "$WORKER"
eq "a report with a question inside a line: none, with nothing counted, as before" "0 none " "$RC $(word) $(unplaced)"
OPEN="$QA:w1"
PRE=open_pre OPEN="$QA:w1" VIA=
WORKER=$MESSAGE_WORKER
# A question whose stored content koto refuses as incomplete is listed so, with
# the command that withdraws it, and the readable one beside it is listed as
# ever. Any other failed content read still stops the run.
refused_pre() { open_pre; : > "$(KD content-refused)/$(qkey "$QA")"; }
PRE=refused_pre OPEN="$QA:w1 $QB:w1"
run "holding none w1" "Done." "$WORKER"
eq "incomplete: it and the readable one are both items" "0 questions 2|$QA $QB" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r 'map(.identity) | join(" ")')"
eq "incomplete: an item with no options, held by its identity" "question|0|question $QA" \
    "$(list | jq -r '.[0] | "\(.kind)|\(.options | length)|\(.source)"')"
case "$(list | jq -r '.[0].text')" in
    *"$QA is incomplete"*"koto decisions answer w1 ${QA#*/} --in w1 --outcome withdrawn"*) ok "incomplete: its text says so and how to withdraw it" ;;
    *) bad "incomplete: its text says so and how to withdraw it" "$(list)" ;;
esac
eq "incomplete: the readable one keeps its ask" "Which store, &#64;alice?" "$(list | jq -r '.[1].text')"
unread_pre() { open_pre; rm -f "$(KD content)/$(qkey "$QA").json"; }
PRE=unread_pre OPEN="$QA:w1"
run "holding none w1" "Done." "$WORKER"
if [ "$RC" != 0 ] && grep -q 'cannot read koto (decisions content)' "$T/err"; then
    ok "incomplete: a content read that fails otherwise still stops the run"
else
    bad "incomplete: a content read that fails otherwise still stops the run" "exit $RC: $(cat "$T/err")"
fi
other_pre() { open_pre; echo another_reason > "$(KD content-refused)/$(qkey "$QA")"; }
PRE=other_pre OPEN="$QA:w1"
run "holding none w1" "Done." "$WORKER"
if [ "$RC" != 0 ] && grep -q 'cannot read koto (decisions content)' "$T/err"; then
    ok "incomplete: so does the same refusal for another reason"
else
    bad "incomplete: so does the same refusal for another reason" "exit $RC: $(cat "$T/err")"
fi
# An empty answer for a question's content is a failed read, one of white space
# alone included, also with a readable question beside it.
for blank in '' ' \n'; do
    empty_pre() { open_pre; printf "$blank" > "$(KD content)/$(qkey "$QA").json"; }
    PRE=empty_pre OPEN="$QA:w1 $QB:w1"
    run "holding none w1" "Done." "$WORKER"
    if [ "$RC" != 0 ] && [ -z "$OUT" ] && grep -q "koto gave an empty answer for the content of $QA" "$T/err" \
        && grep -q 'cannot read koto (decisions content)' "$T/err"; then
        ok "empty content '$blank': a failed read that stops the run"
    else
        bad "empty content '$blank': a failed read that stops the run" "exit $RC, [$OUT]: $(cat "$T/err")"
    fi
done
# So is an empty answer for the open questions themselves.
for blank in '' ' \n'; do
    empty_pre() { open_pre; printf "$blank" > "$(KD open-fleet)/$S.json"; }
    PRE=empty_pre OPEN="$QA:w1"
    run "holding none w1" "Done." "$WORKER"
    eq "empty open questions '$blank': a failed read that stops the run" "2 " "$RC $OUT"
    grep -q "koto gave an empty answer to: koto decisions open --person owner --at $S" "$T/err" \
        && ok "  ... and says so" || bad "  ... and says so" "$(cat "$T/err")"
done
# And one for the history that tells whether a question another session raised
# was passed up by the reporting coordinator.
for blank in '' ' \n'; do
    empty_pre() { open_pre; printf "$blank" > "$(KD history)/$(qkey "$QA").json"; }
    PRE=empty_pre OPEN="$QA:w7"
    run "holding none rr" "Done." "$COORD"
    eq "empty history '$blank' of a question another session raised: a failed read that stops the run" "2 " "$RC $OUT"
    grep -q "koto gave an empty answer to: koto decisions history $QA" "$T/err" \
        && ok "  ... and says so" || bad "  ... and says so" "$(cat "$T/err")"
done
# And one for how the report arrived.
for VIA in ' ' $'\n'; do
    PRE= OPEN=
    run "holding none w1" "Done." "$WORKER"
    eq "an empty answer for how the report arrived ($(printf '%q' "$VIA")): a failed read that stops the run" "2 " "$RC $OUT"
    grep -q "(report_source): koto gave an empty answer" "$T/err" \
        && ok "  ... and says so, empty" || bad "  ... and says so, empty" "$(cat "$T/err")"
done
VIA=
PRE=open_pre
# The contract with decision-render.sh: an escalation it renders to this
# coordinator names each identity; the question the lower coordinator passed
# up is read back from koto, not from the message's text.
LOW="coordinate-roadmap-rr-$RUNSTAMP"
OPEN=
open_pre
# The renderer reads the entry, and koto's content for its question with it.
printf '%s' "$CONTENT" > "$(KD content)/$(qkey "$QA").json"
found_session "$LOW" "$(roadmap_vars rr | jq -c '.REPORTS_TO = "ws"')"
seed_session "$LOW" "$(record_json roadmap rr | jq -c --argjson e "[$(printf '%s' "$RENDERED_ESC" | jq -c --arg q "$QA" '.source = "question \($q) [20260926T080000Z report 2.1]" | .options = "" | .grounds = "changes-scope"')]" '.decisions = {next: 5, entries: $e}')"
log_to "$LOW" reconcile decision_next
log_capture "$LOW" DECISION_NEXT "$(bash "$HERE/coord-log.sh" seal --session "$LOW" --state decision_next --token "escalate 4")"
log_to "$LOW" decision_next escalate
bash "$HERE/decision-render.sh" --session "$LOW" --state escalate --kind escalation > /dev/null 2> "$T/render.err" ||
    bad "the round trip renders an escalation" "$(cat "$T/render.err")"
koto context get "$LOW" coord/decision_message.txt > "$T/low.msg"
round_pre() {
    open_pre
    jq -nc --arg q "$QA" --arg l "$LOW" '{identity: $q, open: true, raiser: {name: "w7"}, entries: [{entry: "raise", session: "w7"}, {entry: "pass-up", session: $l}]}' \
        > "$(KD history)/$(qkey "$QA").json"
}
PRE=round_pre OPEN="$QA:w7"
run "holding none rr" "$(cat "$T/low.msg")" "$COORD"
eq "round trip: decision-render.sh's escalation reads back as the question it passed up, from koto" "0 1|$QA|Which store, &#64;alice?|question $QA" \
    "$RC $(list | jq -r '"\(length)|\(.[0].identity)|\(.[0].text)|\(.[0].source)"')"
PRE=round_pre OPEN="$QA:w7"
run "holding none w1" "Done." "$WORKER"
eq "identity: a nested pass-up counts only for a coordinator's holding" "0 none" "$RC $(word)"
# Only a line naming an identity (<session>/<1 to 20 digits>, standing alone)
# is dropped, and every dropped line is counted in the verdict.
dropped() { printf '%s' "$OUT" | tr ' ' '\n' | grep '^dropped:'; }
PRE=open_pre OPEN=
run "holding none w1" "Should we rerun https://github.com/o/r/actions/runs/123456789 before merging?" "$WORKER"
eq "identity: a line with a CI run link is a question, not dropped" "0 questions 1|" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(dropped)"
run "holding none w1" "$(printf 'Should we settle %s?\nAnd %s?\nShould the second half wait?\n' "$QB" "$QA")" "$WORKER"
eq "identity: each line naming an identity is dropped and counted" "0 questions 1|dropped:2" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(dropped)"
# A withdrawal of an entry held by a question names its identity on the
# question line, and reaches that entry by it.
HELD_UP=$(printf '%s' "$OPEN_UP" | jq -c --arg q "$QA" '.[0].source = "question \($q) [20260926T070000Z report 3.1]" | .[0].options = "" | .[0].grounds = "changes-scope"')
run "holding none rr" "$(withdrawal 4 1 | sed "3s#.*#$QA#")" "$COORD" "$HELD_UP"
eq "withdrawal: one naming an identity an entry holds is matched by identity" "0 questions|withdrawal|$QA" \
    "$RC $(word)|$(list | jq -r '.[0] | "\(.kind)|\(.identity)"')"
run "holding none rr" "$(withdrawal 4 1 | sed "3s#.*#$QB#")" "$COORD" "$HELD_UP"
eq "withdrawal: one naming an identity no entry holds falls back to its source, which opened nothing" "0 none" "$RC $(word)"
PRE= OPEN=
rm -rf "$KOTO_STORE/decisions"

# --- robustness ------------------------------------------------------------------------

# A context or problem line that starts like an option: the options are read
# upward from the answer line, so it is never taken for one.
printf 'Decision 4 round 1.\n\n1. The first half of the context reads like an option.\n\nThe problem.\n\nMerge before the release?\n1. wait (recommended: the release is Friday)\n   one upgrade carries both\n2. merge now\n   the format lands this week\n\nAnswer naming decision 4 round 1 and an option, or give another outcome with its reason.\n' > "$T/esc2"
printf 'Digest: %s\n' "$(sha < "$T/esc2")" >> "$T/esc2"
run "holding none rr" "$(cat "$T/esc2")" "$COORD"
eq "escalation: a context line starting with 1. isn't an option" "Merge before the release?|wait -- one upgrade carries both,merge now -- the format lands this week" \
    "$(list | jq -r '.[0] | "\(.text)|\(.options | join(","))"')"
escalation 4 1 | sed '$d' | sed 's/^Answer naming decision 4 round 1 /Answer naming decision 5 round 1 /' > "$T/esc3"
printf 'Digest: %s\n' "$(sha < "$T/esc3")" >> "$T/esc3"
run "holding none rr" "$(cat "$T/esc3")" "$COORD"
eq "escalation: one whose answer line names another entry is unreadable, though its digest holds" "0 unreadable" "$RC $(word)"

run "holding none w1" "$(printf 'Keep the cap at 400 (decision 3)?\nQuestions:\n1. Or 1000 (decision 3)\n')" "$WORKER" "[$ENTRY]"
eq "a citation outside the Questions part is dropped, inside it is kept" "null 3" "$(list | jq -r '[.[].cite | tostring] | join(" ")')"
# The brief's own example, the fixture render-brief_test.sh pins to the
# brief: the shape the brief teaches is the shape this reads.
run "holding none w1" "$(printf 'Done with the loader.\n\n%s\n' "$(cat "$HERE/testdata/decisions/brief-questions.txt")")" "$WORKER" "[$ENTRY]"
eq "the brief's Questions example reads as its two questions, the first citing decision 3" \
    "Should the loader pin v2.1.0 or track main? (decision 3):3|Is the flaky upload test in scope for this unit?:null" \
    "$(list | jq -r '[.[] | "\(.text):\(.cite | tostring)"] | join("|")')"
run "holding none w1" "$(printf 'Verdict: done.\n```\nlog line one\nShould it ship?\n')" "$WORKER"
eq "a fence that never closes hides nothing" "Should it ship?" "$(list | jq -r '[.[].text] | join("|")')"
VIA=leg run "holding none w1" 'leg result: status success; final state done; outcome blocked; step 3; reason Should the pin track v2.1.0 or main?; pull request ; artifact ; version ; scope ; host ; record ; successor ' "$WORKER"
eq "a leg result's reason is read on its own, so its question is found" "question|Should the pin track v2.1.0 or main?" "$(list | jq -r '[.[] | "\(.kind)|\(.text)"] | join(" ")')"
VIA=leg run "holding none w1" 'leg result: status success; final state done; outcome blocked; step 3; reason Keep the text; pull request here or split it?; pull request ; artifact ; version ; scope ; host ; record ; successor ' "$WORKER"
eq "a reason holding '; pull request ' is cut at the last one, the real field" "Keep the text; pull request here or split it?" "$(list | jq -r '.[0].text')"
VIA=leg run "holding none w1" 'leg result: status success; final state done; outcome ready; step ; reason ; pull request https://github.com/acme/widgets/pull/9; artifact ; version ; scope ; host ; record ; successor ' "$WORKER"
eq "a leg result with no reason gives none" "0 none" "$RC $(word)"
VIA=leg run "holding none w1" "$(for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "Question $i?"; done)" "$WORKER"
eq "a leg report over the cap goes to the human, since its worker can't be rebriefed by message" "0 unreadable" "$RC $(word)"
run "holding none w1" "$(printf 'Is %s?' "$(printf '%396s' '' | tr ' ' x)")" "$WORKER"
eq "a question of exactly 400 characters is within the cap" "questions 1" "$(printf '%s' "$OUT" | cut -d' ' -f1-2)"
# 380 characters, 760 bytes: the cap counts characters.
run "holding none w1" "$(printf 'Is %s?' "$(printf '%378s' '' | sed 's/ /é/g')")" "$WORKER"
eq "the cap counts characters, not bytes" "questions 1" "$(printf '%s' "$OUT" | cut -d' ' -f1-2)"
VIA=leg run "holding none w1" "$(printf 'Is\t%s?' "$(printf '%420s' '' | tr ' ' x)")" "$WORKER"
eq "a question with a tab in it is measured whole, as a leg report over the cap shows" "0 unreadable" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1)"
run "holding none rr" "$(escalation 4 1)" "$COORD" \
    '[{"decision":"2","round":"0","question":"Merge before the release?","options":"wait\nmerge now","state":"settled","source":"coordinator rr #4 round 1 [20260926T070000Z report 3.1]","outcome":"wait; reason: r","decided_by":"a person","updated":"2026-09-26T09:00Z"}]'
eq "escalation: a re-sent one whose entry has settled still opens nothing" "0 none" "$RC $(word)"

# A Decisions section larger than one command-line argument may be (128 KiB
# on Linux, shirabe#2042): every path that reads the section still runs.
jq -nc '[range(20; 270) | tostring as $n | {decision: $n, round: "0", state: "proposed",
    question: "Which of the listed approaches should entry \($n) take? \("context " * 40)",
    options: "\("first approach " * 12)\n\("second approach " * 12)",
    source: "worker w9 [20260926T080000Z report \($n).1]", updated: "2026-09-26T09:00Z"}]' > "$T/big-entries.json"
export BIG_ENTRIES="$T/big-entries.json"
run "holding none w1" "$(cat "$HERE/testdata/report-questions/questions-shape.txt")" "$WORKER" "[$ENTRY]"
SEC_BYTES=$(bash "$HERE/state-decision.sh" --session "$S" --list | wc -c | tr -d ' ')
[ "$SEC_BYTES" -gt 131072 ] && ok "the section is larger than one argument may be ($SEC_BYTES bytes)" ||
    bad "the section is larger than one argument may be" "$SEC_BYTES bytes"
eq "a report on a section over 128 KiB is read" "0 questions 2" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
[ "$RC" = 0 ] || sed 's/^/     stderr: /' "$T/err"
eq "  ... a citation of the worker's own entry kept" "null 3" "$(list | jq -r '[.[].cite | tostring] | join(" ")')"
run_archived own_archive
eq "an archived citation on a section over 128 KiB is kept" "0|null 3" "$RC|$(list | jq -r '[.[].cite | tostring] | join(" ")')"
unset BIG_ENTRIES

# Linear in the report: a long fenced log with a question after it.
{ echo 'Verdict: the build log is below.'; echo '```'
  i=0; while [ $i -lt 8000 ]; do echo "log line $i: please decide whether to ship?"; i=$((i + 1)); done
  echo '```'; echo 'Should the cache be cleared?'; } > "$T/big"
START=$SECONDS
run "holding none w1" "$(cat "$T/big")" "$WORKER"
ELAPSED=$((SECONDS - START))
eq "an 8000-line fenced log is skipped, the question after it kept" "Should the cache be cleared?" "$(list | jq -r '[.[].text] | join("|")')"
[ "$ELAPSED" -lt 15 ] && ok "an 8000-line report is read in ${ELAPSED}s, well inside koto's action timeout" ||
    bad "an 8000-line report is read inside koto's action timeout" "${ELAPSED}s"

# --- what is read, and when a read fails (shirabe#2270) ------------------------------------

# again: the extraction once more on the session as it stands.
again() {
    : > "$KOTO_STORE/calls"
    OUT=$(bash "$Q" --session "$S" 2>"$T/err")
    RC=$?
    cp "$KOTO_STORE/calls" "$T/q.calls"
    seen "$OUT" >/dev/null
}
record_reads() { grep -c "^context get $S record/" "$T/q.calls"; }
owner_reads() { grep -c '^decisions open --person owner' "$T/q.calls"; }
# failed_run [exit code]: a run of the step that ended badly, as koto logs it.
failed_run() {
    log_ev "$S" default_action_executed "{\"state\":\"report_questions\",\"exit_code\":${1:-2},\"stderr\":\"report-questions: reading the open questions\",\"stdout\":\"\"}"
}
unread_word() { printf '%s' "$OUT" | tr ' ' '\n' | grep '^unread:'; }
OPEN= UNREAD= WAITS= PRE=open_pre
run "holding none w1" "The loader is in review." "$WORKER"
again
eq "reads: a report that asks nothing, with nothing open here, is none" "0 none" "$RC $(word)"
eq "reads: it takes koto's open questions and nothing of the record" "1 0" "$(owner_reads) $(record_reads)"
run "holding none w1" "Should it ship?" "$WORKER"
again
[ "$(record_reads)" -gt 0 ] && ok "reads: a question in the text brings the record's reads back" || bad "reads: a question in the text brings the record's reads back" "$(cat "$T/q.calls")"
# koto's combined read fails, as open_pre's fixtures are laid down anew each run.
fail_pre() { open_pre; : > "$KOTO_STORE/decisions/open-fail"; }
PRE=fail_pre
run "holding none w1" "The loader is in review." "$WORKER"
eq "failed read: it stops the step, with no verdict" "2 " "$RC $OUT"
failed_run 2; failed_run -1; again
eq "failed read: so does the third" "2 " "$RC $OUT"
failed_run 137; again
eq "spent: after three bad runs, one item and no verdict of none" "0 questions 1|unread:koto-questions" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(unread_word)"
eq "spent: neither koto's questions nor the record are read" "0 0" "$(owner_reads) $(record_reads)"
eq "spent: the item is the script's own, held by no identity" "question|self|true||2" \
    "$(list | jq -r '.[0] | "\(.kind)|\(.source)|\(.unread)|\(.identity // "")|\(.options | length)"')"
run "holding 12 w1" "Should it ship?" "$WORKER"
failed_run; failed_run; failed_run; again
eq "spent: a question in the text is kept beside it" "questions 2|Should it ship?" \
    "$(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '[.[] | select(.unread != true) | .text] | join("|")')"
case "$(list | jq -r '.[] | select(.unread) | .text')" in *"about pull request #12"*) ok "spent: the item names the report's pull request" ;;
    *) bad "spent: the item names the report's pull request" "$(list)" ;; esac
# The normal read also takes a question that worker's own coordinate session
# passed up, whoever raised it, so the reader by hand is told to look for one.
case "$(list | jq -r '.[] | select(.unread) | .text')" in *"latest pass-up in koto decisions history <identity> was made by its session, coordinate-...-w1-<stamp>"*) ok "spent: the item tells how to know a passed-up question" ;;
    *) bad "spent: the item tells how to know a passed-up question" "$(list)" ;; esac
log_to "$S" report_questions wait; log_to "$S" report_facts report_questions; again
eq "spent: a later visit reads koto again, and its failure stops the step" "2 1" "$RC $(owner_reads)"
# The part the item names is the last run's own, never an earlier one's.
said() { list | jq -r '.[] | select(.unread) | .text' | grep -o ', the last one while reading [^.]*'; }
run "holding none w1" "The loader is in review." "$WORKER"
failed_run; failed_run; failed_run; again
eq "spent: the item names the part the last run stopped at" ", the last one while reading the open questions" "$(said)"
run "holding none w1" "The loader is in review." "$WORKER"
failed_run; failed_run
log_ev "$S" default_action_executed '{"state":"report_questions","exit_code":-1,"stderr":"background run r3 was lost","stdout":""}'
again
eq "spent: when the last run named no part, neither does the item" "0 questions 1|" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(said)"
# Over the cap with the tries spent: back to the worker, and nothing is lost,
# since its next report reads koto again.
PRE=open_pre OPEN="$QA:w1"
run "holding none w1" "$(for i in 1 2 3 4 5 6 7 8 9 10 11; do echo "Question $i?"; done)" "$WORKER"
failed_run; failed_run; failed_run; again
eq "spent: a text over the cap is overflow, with no list stored" "0 overflow|unread:koto-questions|1" \
    "$RC $(word)|$(unread_word)|$(list > /dev/null 2>&1; echo $?)"
log_to "$S" report_questions rebrief; log_to "$S" report_facts report_questions
printf 'Shorter now.' > "$T/report"; koto context add "$S" worker_report --from-file "$T/report"
again
eq "spent: the worker's next report reads koto again and finds its question" "0 questions 1|$QA" \
    "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
PRE=fail_pre OPEN=
run "holding none rr" "$(escalation 4 1)" "$COORD"
failed_run; failed_run; failed_run; again
eq "spent: a coordinator's escalation, which can't be checked unread, goes to the human" "0 unreadable" "$RC $(word)"
run "unknown w1" "The loader is in review."
failed_run; failed_run; failed_run; again
eq "spent: a report with no holding opens the item too" "0 questions 1" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
PRE=open_pre
# A count that can't be read, on a log that can still be sealed against.
run "holding none w1" "The loader is in review." "$WORKER"
log_ev "$S" default_action_executed '"not an object"'
again
eq "count: one that can't be read is taken as spent, never as none" "0 questions 1|unread:koto-questions" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(unread_word)"
case "$(list | jq -r '.[0].text')" in *"failed tries can't be counted"*) ok "count: and the item says so" ;; *) bad "count: and the item says so" "$(list)" ;; esac
eq "hold: when the visit's runs can't be read it hands back to the tick" "0 this visit's runs can't be read, so there is nothing to wait on: tick" \
    "$(bash "$Q" --hold --session "$S" 2>/dev/null > "$T/hold"; echo "$? $(cat "$T/hold")")"
run "holding none w1" "The loader is in review." "$WORKER"
eq "hold: with no background run in this visit it returns at once" "0 no background run in this visit: tick" \
    "$(bash "$Q" --hold --session "$S" 2>/dev/null > "$T/hold"; echo "$? $(cat "$T/hold")")"
# A runner that is gone while what it started lives on. The stand-ins below
# only wait for a file, and are found by their command line as the real ones
# are; no process is killed.
held() { bash "$Q" --hold --session "$S" --at-most "$1" > "$T/hold" 2>/dev/null; echo "$? $(cat "$T/hold")"; }
log_ev "$S" background_started '{"state":"report_questions","run_id":"r1"}'
RUND="$(bash "$HERE/coord-log.sh" action-runs --session "$S" --state report_questions | jq -r '.dir')/runs/r1"
mkdir -p "$RUND" "$T/left"
( : ) & GONE=$!
wait "$GONE"
jq -nc --argjson p "$GONE" '{runner_pid: $p}' > "$RUND/run.json"
printf 'while [ ! -f "%s" ]; do sleep 0.2; done\n' "$T/left/stop" > "$T/left/report-questions.sh"
cp "$T/left/report-questions.sh" "$T/left/koto"
bash "$T/left/report-questions.sh" --session "$S-other" &
eq "hold: a lost run, with nothing of it left, returns at once" "0 the run's runner is gone: tick" "$(held 20)"
bash "$T/left/report-questions.sh" --session "$S" &
eq "hold: a read that outlives its runner is waited for, within the bound" "0 still running after 2 seconds: tick" "$(held 2)"
( sleep 2; : > "$T/left/stop" ) &
eq "hold: and once that read has ended it returns" "0 the run's runner is gone: tick" "$(held 60)"
wait
rm -f "$T/left/stop"
bash "$T/left/koto" decisions open --person owner --at "$S" --format v1 &
eq "hold: koto's read left on its own is waited for too" "0 still running after 2 seconds: tick" "$(held 2)"
: > "$T/left/stop"; wait

# --- a run stopped past koto's listing --------------------------------------------------------

# cut_run <pattern>: the script killed as it makes the first koto call the
# pattern matches, a write being made first. Sets OUT and RC.
cat > "$T/koto-cut" <<'CUT'
#!/usr/bin/env bash
PAT=$(cat "$CUT_DIR/cut-at")
# shellcheck disable=SC2254 # the pattern is one on purpose
case "$*" in
    $PAT)
        case "$1 $2" in "context add") koto "$@" ;; esac
        : > "$CUT_DIR/cut-made"
        kill -9 "$(cat "$CUT_DIR/cut-pid")"
        exit 1 ;;
esac
exec koto "$@"
CUT
chmod +x "$T/koto-cut"
cut_run() {
    printf '%s' "$1" > "$T/cut-at"
    rm -f "$T/cut-made"
    OUT=$(CUT_DIR="$T" TMPDIR="$T" KOTO_BIN="$T/koto-cut" bash -c 'echo $$ > "$1"; exec bash "$2" --session "$3"' _ "$T/cut-pid" "$Q" "$S" 2>"$T/err")
    RC=$?
    [ -f "$T/cut-made" ] || bad "cut: the run reaches [$1]" "$(cat "$T/err")"
}
OPEN="$QA:w1 $QB:w1"
run "holding none w1" "The loader is in review." "$WORKER"
koto context remove "$S" coord/questions.json > /dev/null 2>&1; rm -f "$KOTO_STORE/context/$S/coord/questions.json"
cut_run "decisions content read $QB"
eq "cut: stopped at the second question's content, no verdict and no list" "137 |1" "$RC $OUT|$(list > /dev/null 2>&1; echo $?)"
again
eq "cut: the next run has both questions" "0 questions 2|$QA $QB" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r 'map(.identity) | join(" ")')"
cut_run "context add * coord/questions.json *"
eq "cut: stopped between storing the list and sealing it, no verdict" "137 " "$RC $OUT"
again
eq "cut: the next run seals the whole list" "0 questions 2" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)"
PRE=round_pre OPEN="$QA:w7"
run "holding none rr" "Done." "$COORD"
rm -f "$KOTO_STORE/context/$S/coord/questions.json"
cut_run "decisions history $QA"
eq "cut: stopped at a question's history, no verdict and no list" "137 |1" "$RC $OUT|$(list > /dev/null 2>&1; echo $?)"
again
eq "cut: the next run has it" "0 questions 1|$QA" "$RC $(printf '%s' "$OUT" | cut -d' ' -f1-2)|$(list | jq -r '.[0].identity')"
OPEN=
PRE=

tokens_ok report-questions
done_tests report-questions
