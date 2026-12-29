#!/usr/bin/env bash
#
# misbehavior-answer_test.sh - how scripts/misbehavior.sh finds a person's
# answer to a finding's question, and which choice it reads from it:
#
#   which run     the question is stored under the raiser's session id, and a
#                 reader may be given the run's name or its id; both find it,
#                 and a session that neither raised it nor continues the run
#                 that raised it finds nothing
#   which choice  an answer counts for the choice its option stands for: the
#                 labels `asked --option` recorded, else the two code words
#                 themselves, else the stored question when each code word
#                 stands in exactly one option; otherwise for none
#
# koto is a stand-in that answers from files, so nothing here reads a real
# koto store. Like koto it looks a question up by the raiser's session id
# alone. GitHub is the stub of scripts/lib/misbehavior-testlib.sh.
#
# Usage: bash scripts/misbehavior-answer_test.sh
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1
unset CLAUDE_JOB_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"
. "$HERE/lib/misbehavior-testlib.sh" || exit 2

T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-answer-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'
mbt_setup "$T"
KFX="$T/koto"
mkdir -p "$KFX" || exit 2
export KFX
cat >"$BIN/koto" <<'EOF'
#!/bin/sh
# Stand-in koto; see scripts/misbehavior-answer_test.sh.
serve() { [ -f "$KFX/$1" ] || { echo "{\"code\":\"$2\",\"command\":\"stand-in\",\"error\":\"none here\"}"; exit 2; }; cat "$KFX/$1"; exit 0; }
case "$1 $2" in
    "session list") serve sessions.json store_unreadable ;;
    "decisions history") [ "$3" = -- ] && shift; serve "history.$(printf '%s' "$3" | tr / .)" question_not_found ;;
    "decisions content") [ "$4" = -- ] && shift; serve "content.$(printf '%s' "$4" | tr / .)" decision_not_found ;;
    "decisions show") serve "show.$3.$4" decision_not_found ;;
    "context list") echo '[]'; exit 0 ;;
esac
echo "stand-in koto: unexpected call: $*" >&2
exit 2
EOF
chmod +x "$BIN/koto" || exit 2

R=acme/widgets
RUN=coord-one
RUN_ID=11111111-2222-4333-8444-555555555555
sessions() { printf '%s\n' "$1" >"$KFX/sessions.json"; }
SESSIONS=$(jq -n --arg n "$RUN" --arg i "$RUN_ID" '[{id: $n, session_id: $i},
    {id: "coord-other", session_id: "99999999-2222-4333-8444-555555555555"}]')
sessions "$SESSIONS"

# question <decision id>: an open question of the run's, as koto prints it.
WAYS="$HERE/fixtures/question-history/ways.json"
[ -f "$WAYS" ] || exit 2
question() {
    jq --arg i "$RUN_ID/$1" '.open | .identity = $i' "$WAYS" >"$KFX/history.$RUN_ID.$1"
}
# answered <decision id> <answer id> <option> [<decider kind>]: the question
# closed by an answer that picked the option.
answered() {
    jq --arg i "$RUN_ID/$1" --arg a "$2" --arg o "$3" --arg dk "${4:-person}" '.person | .identity = $i
        | (.answer, .entries[-1]) |= (.session = "anchor-owner" | .id = $a | .option = $o | .text = $o
            | .decider.kind = $dk)' "$WAYS" >"$KFX/history.$RUN_ID.$1"
    jq -n --arg q "$1" --arg s "$RUN_ID" --arg o "$3" --arg dk "${4:-person}" '{status: "in-effect", reading: "verified",
        counted: true, option: $o, decision: {kind: "answer", decider: {kind: $dk}, subject: {text: $o, option: $o},
        target: {id: $s, decision: $q}, time: "2026-12-10T11:00:00.000Z"}}' >"$KFX/show.anchor-owner.$2"
}
# content <decision id> <label> <reason> <label> <reason>: the stored question.
content() {
    jq -n --arg a "$2" --arg b "$3" --arg c "$4" --arg d "$5" '{v: 1, question: "What should happen to this finding?",
        options: [{label: $a, reason: $b}, {label: $c, reason: $d}]}' >"$KFX/content.$RUN_ID.$1"
}
# finding <text>: open one, trace it to a skill line nothing has fixed yet, and
# print its number. Until a person's answer counts, it waits for that fix.
printf 'Read the skill line and followed it.\n' >"$T/reading"
finding() {
    local n
    n=$(MISBEHAVIOR_NOW=2026-12-10T09:00:00Z "$SCRIPT" open --repo "$R" --observed "$1" --subject worker-one --opener "$RUN" 2>&1)
    n=${n#opened=}
    {
        MISBEHAVIOR_NOW=2026-12-10T09:01:00Z "$SCRIPT" asked --repo "$R" --finding "$n" --to worker --outcome sent \
            --ask "sha256:$(mbt_sha "$T/reading")"
        MISBEHAVIOR_NOW=2026-12-10T09:02:00Z "$SCRIPT" account --repo "$R" --finding "$n" --reading "$T/reading"
        MISBEHAVIOR_NOW=2026-12-10T09:03:00Z "$SCRIPT" source --repo "$R" --finding "$n" --source "$MBT_SOURCE" --from "account 3"
    } >"$T/traced.$n" 2>&1
    [ "$(tail -1 "$T/traced.$n")" = "written=source seq=4" ] || { cat "$T/traced.$n" >&2; return 1; }
    printf '%s' "$n"
}
# asked <finding> <question identity> [<more arguments>...]
asked() {
    local n=$1 q=$2
    shift 2
    MISBEHAVIOR_NOW=2026-12-10T10:00:00Z "$SCRIPT" asked --repo "$R" --finding "$n" --to person \
        --outcome raised --question "$q" "$@" 2>&1
}
# owed <finding> <session>: the step it owes and the choice read, in one line.
owed() {
    MISBEHAVIOR_NOW=2026-12-10T12:00:00Z "$SCRIPT" read --repo "$R" --finding "$1" --json --session "$2" 2>"$T/err" >"$T/out" \
        || { echo "exit $?"; return; }
    jq -r '"\(.owed) \(.person_answer.choice // "none")"' "$T/out"
}
# check <name> <want> <finding> <session>
check() {
    local got
    got=$(owed "$3" "$4")
    if [ "$got" = "$2" ]; then ok "$1"
    else
        bad "$1" "want '$2', got '$got' $(cat "$T/err")"
        case "$2|$got" in
            closable*'|fix-pending'*) echo "     the finding stays waiting for a fix after the answer" ;;
        esac
    fi
}

# ---- which run -------------------------------------------------------------------

N=$(finding "Closed the run without a report.")
question 000000000001
asked "$N" "$RUN_ID/000000000001" >/dev/null
check "an open question: the run's name reads it as waiting" "fix-pending none" "$N" "$RUN"
answered 000000000001 000000000101 local-close
check "an answered question stored by id reads closable by the run's name" "closable local-close" "$N" "$RUN"
check "an answered question stored by id reads closable by the run's id" "closable local-close" "$N" "$RUN_ID"
check "a session that didn't raise the question finds no answer" "fix-pending none" "$N" coord-other
sessions '[]'
check "a session koto doesn't list finds no answer" "fix-pending none" "$N" "$RUN"
rm "$KFX/sessions.json"
check "a failed read of koto's sessions ends the read" "exit 2" "$N" "$RUN"
sessions "$SESSIONS"

M=$(finding "Reported ready with CI still red.")
answered 000000000002 000000000102 dismiss
asked "$M" "$RUN/000000000002" >/dev/null
check "an answered question stored by name reads closable by the run's name" "closable dismiss" "$M" "$RUN"
check "an answered question stored by name reads closable by the run's id" "closable dismiss" "$M" "$RUN_ID"
out=$("$SCRIPT" dismiss --repo "$R" --finding "$M" --answer anchor-owner/000000000102 2>&1)
if [ "$out" = "dismissed answered_at=2026-12-10T11:00:00.000Z" ]; then
    ok "dismiss: takes an answer that names the raiser by id where the record has its name"
else
    bad "dismiss: takes an answer that names the raiser by id where the record has its name" "$out"
fi

# ---- which choice ----------------------------------------------------------------

content 000000000003 "Close this finding" "The correction is in place." "Not a misbehavior" "The session did as asked."
question 000000000003
N=$(finding "Merged before the review was in.")
out=$(asked "$N" "$RUN_ID/000000000003" --option "local-close=Close this finding" --option "dismiss=Not a misbehavior")
if [ "$out" = "written=asked seq=5" ]; then ok "asked --option: records the label each choice has"
else bad "asked --option: records the label each choice has" "$out"; fi
answered 000000000003 000000000103 "Close this finding"
check "a recorded label: the option chosen reads as local-close" "closable local-close" "$N" "$RUN"
answered 000000000003 000000000103 "Not a misbehavior"
check "a recorded label: the option chosen reads as dismiss" "closable dismiss" "$N" "$RUN"
answered 000000000003 000000000103 "Leave it open"
check "a recorded label: an answer that is neither option counts for no choice" "fix-pending none" "$N" "$RUN"
answered 000000000003 000000000103 "Close this finding" session
check "a recorded label: a session's answer counts for no choice" "fix-pending none" "$N" "$RUN"

# refused_options <name> <question> <arguments>...: asked refuses and writes nothing.
refused_options() {
    local name=$1 q=$2 before out rc
    shift 2
    before=$(mbt_writes)
    out=$(asked "$N" "$q" "$@")
    rc=$?
    case "$rc|$out" in
        "1|refused=option"*) [ "$before" = "$(mbt_writes)" ] && ok "$name" || bad "$name: something was written" ;;
        *) bad "$name" "rc=$rc '$out'" ;;
    esac
}
refused_options "asked --option: a label the question doesn't offer is refused" "$RUN_ID/000000000003" \
    --option "local-close=Close it" --option "dismiss=Not a misbehavior"
refused_options "asked --option: one label for both choices is refused" "$RUN_ID/000000000003" \
    --option "local-close=Close this finding" --option "dismiss=Close this finding"
out=$(asked "$N" "$RUN_ID/000000000999" --option "local-close=Close this finding" --option "dismiss=Not a misbehavior")
rc=$?
if [ "$rc" -eq 2 ]; then ok "asked --option: a stored question that can't be read ends the write"
else bad "asked --option: a stored question that can't be read ends the write" "rc=$rc '$out'"; fi

# Questions recorded with no labels: the code words, then the stored text.
content 000000000004 "Close it here" "Recorded as local-close." "It was right" "Recorded as dismiss."
N=$(finding "Skipped the check it was told to run.")
asked "$N" "$RUN_ID/000000000004" >/dev/null
answered 000000000004 000000000104 "Close it here"
check "no labels: the one option whose text has local-close reads as local-close" "closable local-close" "$N" "$RUN"
answered 000000000004 000000000104 "It was right"
check "no labels: the one option whose text has dismiss reads as dismiss" "closable dismiss" "$N" "$RUN"

content 000000000005 "Close it here" "Recorded as local-close, not dismiss." "It was right" "Recorded as dismiss."
N=$(finding "Asked for a go it already had.")
asked "$N" "$RUN_ID/000000000005" >/dev/null
answered 000000000005 000000000105 "It was right"
check "no labels: a code word in two options counts for no choice" "fix-pending none" "$N" "$RUN"

content 000000000006 "Keep it" "Neither local-close nor dismiss." "Drop it" "Nothing changes."
N=$(finding "Wrote the report into the wrong run.")
asked "$N" "$RUN_ID/000000000006" >/dev/null
answered 000000000006 000000000106 "Keep it"
check "no labels: both code words in one option count for no choice" "fix-pending none" "$N" "$RUN"

mbt_done misbehavior-answer
