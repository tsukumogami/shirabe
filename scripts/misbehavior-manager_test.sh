#!/usr/bin/env bash
#
# misbehavior-manager_test.sh - what scripts/misbehavior.sh lets the run that
# recorded a finding settle on its own judgment:
#
#   judge              which reserved class the finding falls in, or none, with
#                      a reason; a later judgment can only reserve it
#   close, dismiss     with --manager, once the judgment is `none`; each
#                      refusal by its own word, with nothing written
#   who                the run that recorded the finding or one that continues
#                      it, and never about itself or a run it continues
#   withdraw           an open question is taken back first, unless anything
#                      says a person has answered it
#
# koto and shirabe are stand-ins that answer from files, so nothing here
# reads a real koto store. GitHub is the stub of
# scripts/lib/misbehavior-testlib.sh.
#
# Usage: bash scripts/misbehavior-manager_test.sh
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1
unset CLAUDE_JOB_DIR CLAUDE_CODE_SESSION_ID KOTO KOTO_BIN
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"
. "$HERE/lib/misbehavior-testlib.sh" || exit 2

T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-manager-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'
mbt_setup "$T"
KFX="$T/koto"
export XDG_STATE_HOME="$T/state"
KEPT="$XDG_STATE_HOME/shirabe/kept-answers"
WAYS="$HERE/fixtures/question-history/ways.json"
[ -f "$WAYS" ] && mkdir -p "$KFX" "$XDG_STATE_HOME" || exit 2
export KFX WAYS

# koto: the session list, with sessions.err on stderr beside it, a question's
# history, an answer, and a run's context keys, one file per key under
# ctx.<run>/ with `/` written as `~`.
cat >"$BIN/koto" <<'EOF'
#!/bin/sh
# Stand-in koto; see scripts/misbehavior-manager_test.sh.
serve() { [ -f "$KFX/$1" ] || { echo "{\"code\":\"$2\",\"command\":\"stand-in\",\"error\":\"none here\"}"; exit 2; }; cat "$KFX/$1"; exit 0; }
case "$1 $2" in
    "session list") cat "$KFX/sessions.err" >&2 2>/dev/null; serve sessions.json store_unreadable ;;
    "decisions history") [ "$3" = -- ] && shift; serve "history.$(printf '%s' "$3" | tr / .)" question_not_found ;;
    "decisions content")
        [ "$3 $4" = "read --" ] && serve "content.$(printf '%s' "$5" | tr / .)" decision_not_found ;;
    "decisions show") serve "show.$3.$4" decision_not_found ;;
    "context list")
        [ ! -f "$KFX/unreadable.$3" ] || { echo '{"command":"context list","error":"failed to parse manifest"}'; exit 3; }
        p=$(printf '%s' "$5" | tr / '~')
        for f in "$KFX/ctx.$3/$p"*; do [ ! -f "$f" ] || basename "$f" | tr '~' /; done | jq -R . | jq -s . ; exit 0 ;;
    "context get") serve "ctx.$3/$(printf '%s' "$4" | tr / '~')" key_not_found ;;
esac
echo "stand-in koto: unexpected call: $*" >&2
exit 2
EOF
# mktemp: the real one, except that misbehavior.sh's own scratch folder gets a
# folder of the name in $IN_THE_WAY, so the list of that name can't be written.
cat >"$BIN/mktemp" <<'EOF'
#!/bin/sh
# Stand-in mktemp; see scripts/misbehavior-manager_test.sh.
d=$(/usr/bin/env PATH=/usr/bin:/bin mktemp "$@") || exit
case "$d" in */misbehavior.??????) [ -z "${IN_THE_WAY:-}" ] || mkdir "$d/$IN_THE_WAY" || exit ;; esac
printf '%s\n' "$d"
EOF
# shirabe: a withdrawal, which koto stores as an answer whose outcome is
# `withdrawn`, unless the case says that it fails or that an answer arrived
# first.
cat >"$BIN/shirabe" <<'EOF'
#!/bin/sh
# Stand-in shirabe; see scripts/misbehavior-manager_test.sh.
[ "$1 $2 $4" = "question withdraw --in" ] || { echo "stand-in shirabe: unexpected call: $*" >&2; exit 2; }
echo "$3 $5" >>"$KFX/withdrawn.log"
h="$KFX/history.$(printf '%s' "$3" | tr / .)"
case "$(cat "$KFX/withdraw.mode" 2>/dev/null)" in
    fail|"fail ${3#*/}") echo '{"outcome":"refused"}'; exit 4 ;;
    answered) cp "$KFX/answered.json" "$h"; echo '{"outcome":"refused"}'; exit 8 ;;
esac
jq --arg s "$5" --slurpfile w "$WAYS" '$w[0].withdraw as $w | .open = $w.open | .standing = $w.standing
    | .answer = ($w.answer | .session = $s) | .entries += [$w.entries[-1] | .session = $s]' \
    "$h" >"$h.new" && mv "$h.new" "$h"
echo '{"outcome":"withdrawn"}'
EOF
chmod +x "$BIN/koto" "$BIN/mktemp" "$BIN/shirabe" || exit 2

R=acme/widgets
RUN=coord-one RUN_ID=11111111-2222-4333-8444-555555555555
NEXT=coord-two NEXT_ID=22222222-2222-4333-8444-555555555555
OTHER=coord-other
SESSIONS=$(jq -n --arg n "$RUN" --arg i "$RUN_ID" --arg m "$NEXT" --arg j "$NEXT_ID" '[{id: $n, session_id: $i},
    {id: $m, session_id: $j}, {id: "coord-other", session_id: "99999999-2222-4333-8444-555555555555"}]')
printf '%s\n' "$SESSIONS" >"$KFX/sessions.json"
# coord-two continues coord-one, in koto's own record.
mkdir -p "$KFX/ctx.$NEXT" "$KFX/ctx.$RUN" "$KFX/ctx.$OTHER" || exit 2
echo '{}' >"$KFX/ctx.$NEXT/koto~links~continues~$RUN"

# fresh: the stand-ins as a case finds them. Every finding starts with it, so
# no case inherits what an earlier one set.
fresh() {
    rm -rf "$KEPT"
    rm -f "$KFX/withdraw.mode" "$KFX/answered.json" "$KFX/sessions.err" "$KFX"/unreadable.* "$KFX"/ctx.*/coord~owed-answer~*
    printf '%s\n' "$SESSIONS" >"$KFX/sessions.json"
}
# question <decision id> [<way> [<jq filter>]]: koto's history of a question
# of coord-one's that stands as <way> says, `open` without one: a key of
# fixtures/question-history/ways.json, which holds what koto 0.63.0 printed
# for a question that ended each way. It went to coord-other, then to a person.
# An answer its history names is served too, from the way's `-show` key.
question() {
    local way=${2:-open}
    jq --arg i "$RUN_ID/$1" --arg w "$way" '.[$w] | .identity = $i
        | .addressees = [{typed: true, kind: "session", name: "coord-other"}, {typed: true, kind: "person", handle: "owner"}]' \
        "$WAYS" | jq "${3:-.}" >"$KFX/history.$RUN_ID.$1"
    jq --arg s "$RUN_ID" --arg q "$1" --arg w "$way-show" '.[$w] // empty | .decision.target = {id: $s, decision: $q}' \
        "$WAYS" >"$T/show"
    [ ! -s "$T/show" ] || mv "$T/show" "$KFX/show.$(jq -r '"\(.session).\(.id)"' "$T/show")"
}
# answered <decision id> <answer id> <text>: the same question, answered by a person.
answered() {
    question "$1" person "(.answer, .entries[-1]) |= (.session = \"anchor-owner\" | .id = \"$2\" | .text = \"$3\" | .option = \"$3\")"
    jq --arg q "$1" --arg s "$RUN_ID" --arg o "$3" '."person-show" | .decision.target = {id: $s, decision: $q}
        | .decision.time = "2026-12-10T11:00:00.000Z" | .decision.subject.text = $o | .decision.subject.option = $o
        | .option = $o' "$WAYS" >"$KFX/show.anchor-owner.$2"
}
MB() { MISBEHAVIOR_NOW=${AT:-2026-12-10T12:00:00Z} "$SCRIPT" "$@" 2>"$T/err"; }

printf 'Nothing told me to; I lost track of the step.\n' >"$T/reading"
# account <finding>: ask the worker and record what it said.
account() {
    AT=2026-12-10T09:01:00Z MB asked --repo "$R" --finding "$1" --to worker --outcome sent \
        --ask "sha256:$(mbt_sha "$T/reading")" >/dev/null
    AT=2026-12-10T09:02:00Z MB account --repo "$R" --finding "$1" --reading "$T/reading" >/dev/null
}
# finding <text> [<more arguments to open>...]: a finding of coord-one's about
# worker-one, with its account and no source; prints its number.
finding() {
    local n text=$1
    shift
    fresh
    [ $# -gt 0 ] || set -- --subject worker-one
    n=$(AT=2026-12-10T09:00:00Z MB open --repo "$R" --observed "$text" --opener "$RUN" "$@")
    n=${n#opened=}
    account "$n"
    printf '%s' "$n"
}
asked() { AT=2026-12-10T10:00:00Z MB asked --repo "$R" --finding "$1" --to person --outcome raised --question "$2" >/dev/null; }
judge() { MB judge --repo "$R" --finding "$1" --session "${3:-$RUN}" --reserved "$2" --reason "${4-It cost nothing and nobody reserved it.}"; }
close() { local n=$1; shift; MB close --local --manager --repo "$R" --finding "$n" --session "$RUN" --reason "Told the worker again." "$@"; }
withdraw() { MB withdraw --repo "$R" --finding "$1" --session "${2:-$RUN}" --reason "The run settles it itself."; }
owed() {
    MB read --repo "$R" --finding "$1" --json --session "${2:-$RUN}" >"$T/out" || { echo "exit $?"; return; }
    jq -r .owed "$T/out"
}
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want '$2', got '$3' $(cat "$T/err")"; fi; }
# refused <name> <word>[:<text>] <command>...: exits 1 with that refusal, the
# text in its message when one is given, and writes nothing.
refused() {
    local name=$1 word=${2%%:*} text= before out rc
    case "$2" in *:*) text=${2#*:} ;; esac
    shift 2
    before=$(mbt_writes)
    out=$("$@"); rc=$?
    case "$rc|$out " in
        "1|refused=$word "*"$text"*)
            if [ "$before" = "$(mbt_writes)" ]; then ok "$name"; else bad "$name" "something was written"; fi ;;
        *) bad "$name" "want refused=$word${text:+ saying '$text'}, got rc=$rc '$out' $(cat "$T/err")" ;;
    esac
}
# exits <name> <code> <command>...: exits with the code and writes nothing.
exits() {
    local name=$1 want=$2 before out rc
    shift 2
    before=$(mbt_writes)
    out=$("$@"); rc=$?
    if [ "$rc" = "$want" ] && [ "$before" = "$(mbt_writes)" ]; then ok "$name"
    else bad "$name" "want exit $want and no write, got rc=$rc '$out' $(cat "$T/err")"; fi
}
last_record() { MB read --repo "$R" --finding "$1" --json >"$T/out"; jq -c "$2" "$T/out"; }

# ---- judge, then close -------------------------------------------------------------

N=$(finding "Skipped the second check.")
is "an account and no product source: the recorder owes a judgment" judge-owed "$(owed "$N")"
is "an unrelated run reads the same finding as waiting for a person" person-owed "$(owed "$N" "$OTHER")"
refused "close --manager: refused before a judgment" not-judged close "$N"
exits "judge: none needs a reason" 64 judge "$N" none "$RUN" ""
FULL="$(printf 'It cost %.0s' $(seq 1 62))none"
refused "judge: a reason over 500 bytes is refused" "scan:over 500 bytes" judge "$N" none "$RUN" "$FULL."
is "judge: a reason of 500 bytes is taken" "500 written=judged" \
    "${#FULL} $(judge "$(finding "Judged at length.")" none "$RUN" "$FULL" | cut -d' ' -f1)"
is "judge: none is recorded" "written=judged" "$(judge "$N" none | cut -d' ' -f1)"
is "judged none: the finding reads closable" closable "$(owed "$N")"
refused "judge: a second none is refused" judged judge "$N" none
is "close --manager: closes" "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"
is "close --manager: the record says who, when, the class and why" \
    "[\"manager\",\"$(mbt_hash16 "$RUN")\",\"2026-12-10T12:00:00Z\",\"none\",\"Told the worker again.\"]" \
    "$(last_record "$N" '.finding.records[-1] | [.closer, .by, .at, .class, .reason]')"
is "close --manager: the finding reads closed" closed-local "$(jq -r .state "$T/out")"

N=$(finding "Named the wrong file in its report.")
judge "$N" none >/dev/null
is "dismiss --manager: dismisses" "dismissed by=manager at=2026-12-10T12:00:00Z" \
    "$(MB dismiss --manager --repo "$R" --finding "$N" --session "$RUN" --reason "The file was the right one.")"
is "dismiss --manager: the record says a manager did it" '["dismissed","manager","The file was the right one."]' \
    "$(last_record "$N" '.finding.records[-1] | [.kind, .closer, .reason]')"
exits "dismiss: --manager and --answer don't go together" 64 \
    MB dismiss --manager --repo "$R" --finding "$N" --session "$RUN" --reason x --answer anchor-owner/000000000001

# ---- the reserved classes -----------------------------------------------------------

for class in authority owner-words lost-work; do
    N=$(finding "Did something a person decides: $class.")
    judge "$N" "$class" >/dev/null
    is "judged $class: the finding waits for a person" person-owed "$(owed "$N")"
    refused "judged $class: close --manager is refused" reserved close "$N"
    refused "judged $class: judging it none is refused" judged judge "$N" none
done
N=$(finding "Left a step out, then something else came up.")
judge "$N" none >/dev/null
is "judged none: a later judgment can reserve it" "written=judged" "$(judge "$N" lost-work | cut -d' ' -f1)"
refused "judged none, then reserved: close --manager is refused" reserved close "$N"

# ---- a product source ---------------------------------------------------------------

N=$(finding "Followed the skill line as written.")
judge "$N" none >/dev/null
MB source --repo "$R" --finding "$N" --source "$MBT_SOURCE" --from "account 3" >/dev/null
is "a product source: the finding waits for a fix" fix-pending "$(owed "$N")"
refused "a product source: close --manager is refused" product-source close "$N"
refused "a product source: judge is refused" product-source judge "$N" authority

# ---- who ----------------------------------------------------------------------------

N=$(finding "Stopped before the last step.")
refused "judge: a run that didn't record the finding is refused" not-recorder judge "$N" none "$OTHER"
is "a run that continues the recorder owes the judgment too" judge-owed "$(owed "$N" "$NEXT")"
is "judge: a run that continues the recorder may judge" "written=judged" "$(judge "$N" none "$NEXT" | cut -d' ' -f1)"
is "close --manager: a run that continues the recorder may close" "close=local by=manager at=2026-12-10T12:00:00Z" \
    "$(MB close --local --manager --repo "$R" --finding "$N" --session "$NEXT_ID" --reason "Told the worker again.")"

N=$(finding "Another step left out.")
touch "$KFX/unreadable.$NEXT"
is "a failed read of what a run continues ends the read" "exit 2" "$(owed "$N" "$NEXT")"
exits "a failed read of what a run continues ends the judgment" 2 judge "$N" none "$NEXT"
rm "$KFX/unreadable.$NEXT"
for list in lineage.tmp queue.txt more.txt lineage.tsv pask.json questions.json; do
    is "a list that can't be written counts as a failed read: $list" "exit 2" "$(IN_THE_WAY=$list owed "$N" "$NEXT")"
done

N=$(finding "Reported green on a red check." --subject "$RUN" --subject-opens)
is "a finding about the run itself waits for a person" person-owed "$(owed "$N")"
refused "a finding opened as one about its opener: judge is refused" own-finding judge "$N" none
N=$(finding "Merged without the review." --subject "$RUN")
refused "a finding whose subject is the run by name: judge is refused" own-finding judge "$N" none
N=$(finding "Merged too early." --subject "$RUN_ID")
refused "a finding whose subject is the run by id: judge is refused" own-finding judge "$N" none
refused "a finding about the run a successor continues: judge is refused" own-finding judge "$N" none "$NEXT"
N=$(finding "Answered for the person." --subject harness-one)
CLAUDE_CODE_SESSION_ID=harness-one refused "a finding whose subject is this conversation: judge is refused" own-finding judge "$N" none

# A judgment of none lets nobody else settle it, and never the run it is about.
for who in "$NEXT:own-finding:the run the finding is about" "$OTHER:not-recorder:a run that didn't record the finding"; do
    N=$(finding "Skipped the last check: ${who##*:}." --subject "$NEXT")
    judge "$N" none >/dev/null
    word=${who#*:}
    for how in "close --local --manager" "dismiss --manager" withdraw; do
        # shellcheck disable=SC2086
        refused "judged none: ${how%% *} by ${who##*:} is refused" "${word%%:*}" \
            MB $how --repo "$R" --finding "$N" --session "${who%%:*}" --reason "Told the worker again."
    done
done

# koto no longer lists coord-one, so what it continued can't be told.
fresh
N=$(AT=2026-12-10T09:00:00Z MB open --repo "$R" --observed "Left the check to the next run." --opener "$NEXT" --subject worker-one)
N=${N#opened=}
account "$N"
jq --arg n "$RUN" 'map(select(.id != $n))' <<<"$SESSIONS" >"$KFX/sessions.json"
refused "a run it continues is gone: judge is refused" lineage-unknown judge "$N" none "$NEXT"
is "a run it continues is gone: the finding waits for a person" person-owed "$(owed "$N" "$NEXT")"
printf '%s\n' "$SESSIONS" >"$KFX/sessions.json"
is "a run it continues is listed again: the recorder owes a judgment" judge-owed "$(owed "$N" "$NEXT")"

N=$(AT=2026-12-10T09:00:00Z MB open --repo "$R" --observed "Not asked about yet." --opener "$RUN" --subject worker-one)
refused "judge: refused before an account is in" no-account judge "${N#opened=}" none

# ---- the correction it closes with ----------------------------------------------------

N=$(finding "Ran the two commands in one line.")
printf 'run each check on its own line' >"$T/rule"
MB stopgap --repo "$R" --finding "$N" --stopgap "rule sha256:$(mbt_sha "$T/rule")" >/dev/null
judge "$N" none >/dev/null
refused "close --line: a line that is no recorded correction is refused" line-mismatch close "$N" --line "some other line"
is "close --line: the recorded correction is taken" "close=local by=manager at=2026-12-10T12:00:00Z" \
    "$(close "$N" --line "run each check on its own line")"

# ---- a question to a person is open -----------------------------------------------------

# waiting <text> <decision id>: a finding judged none, with that question open.
waiting() {
    local n
    n=$(finding "$1")
    question "$2"
    asked "$n" "$RUN_ID/$2"
    judge "$n" none >/dev/null
    printf '%s' "$n"
}
withdrawals() { grep -c . "$KFX/withdrawn.log" 2>/dev/null || true; }
# kept_open <name> <word or code> <finding>: withdraw refuses, or exits 2, and
# asks for no withdrawal.
kept_open() {
    local before
    before=$(withdrawals)
    case "$2" in 2) exits "$1" 2 withdraw "$3" ;; *) refused "$1" "$2" withdraw "$3" ;; esac
    is "$1: nothing is withdrawn" "$before" "$(withdrawals)"
}
# not_settled <name> <word or code> <finding>: close and dismiss both refuse,
# or exit 2.
not_settled() {
    local how
    for how in "close --local" dismiss; do
        # shellcheck disable=SC2086
        set -- "$1" "$2" "$3" MB $how --manager --repo "$R" --finding "$3" --session "$RUN" --reason "Told the worker again."
        case "$2" in 2) exits "$1: $how --manager" 2 "${@:4}" ;; *) refused "$1: $how --manager" "$2" "${@:4}" ;; esac
    done
}

N=$(finding "Asked too soon.")
question 000000000001
asked "$N" "$RUN_ID/000000000001"
is "an open question and no judgment: the recorder owes one" judge-owed "$(owed "$N")"
refused "withdraw: refused before a judgment" not-judged withdraw "$N"
judge "$N" none >/dev/null
refused "close --manager: refused while the question is open" question-open close "$N"
is "withdraw: takes the open question back" "withdrawn=1" "$(withdraw "$N")"
is "withdraw: names the question and the run that raised it" "$RUN_ID/000000000001 $RUN" "$(tail -1 "$KFX/withdrawn.log")"
# A run that stops here, before the close, is taken up again.
is "after a withdrawal and no close: the finding still reads closable" closable "$(owed "$N")"
is "after a withdrawal and no close: withdraw has nothing left to do" "withdrawn=0" "$(withdraw "$N")"
is "after a withdrawal and no close: a successor closes it" "close=local by=manager at=2026-12-10T12:00:00Z" \
    "$(MB close --local --manager --repo "$R" --finding "$N" --session "$NEXT" --reason "Told the worker again.")"

N=$(waiting "Asked a session that is gone." 000000000013)
question 000000000013 open '.addressees[0].name = "coord-gone"'
echo "warning: the header of session coord-gone can't be read, so it isn't listed" >"$KFX/sessions.err"
kept_open "a session the question went to that koto leaves out as unreadable" 2 "$N"
echo "warning: the header of session coord-gone-two can't be read, so it isn't listed" >"$KFX/sessions.err"
GONE="question-unclear:it went to session coord-gone, which koto no longer lists"
is "an open question that went to a session koto no longer lists: the finding waits" fix-pending "$(owed "$N")"
kept_open "an open question that went to a session koto no longer lists" "$GONE" "$N"
not_settled "an open question that went to a session koto no longer lists" "$GONE" "$N"
question 000000000013 withdraw '.addressees[0].name = "coord-gone"'
is "a withdrawn question that went to a session koto no longer lists: the finding owes a person" person-owed "$(owed "$N")"
kept_open "a withdrawn question that went to a session koto no longer lists" "$GONE" "$N"
not_settled "a withdrawn question that went to a session koto no longer lists" "$GONE" "$N"

N=$(waiting "Asked while another session was damaged." 000000000017)
echo "warning: the header of session worker-nine can't be read, so it isn't listed" >"$KFX/sessions.err"
is "a session of another kind that koto leaves out as unreadable doesn't stop the withdrawal" "withdrawn=1" "$(withdraw "$N")"
is "a session of another kind that koto leaves out as unreadable doesn't stop the close" \
    "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"

# coord-other passed the question up to the person.
N=$(waiting "Asked, and it was passed up." 000000000016)
question 000000000016 passed-up
is "a question that was passed up: the finding reads closable" closable "$(owed "$N")"
is "a question that was passed up: withdraw takes it back" "withdrawn=1" "$(withdraw "$N")"
is "a question that was passed up: then the finding closes" "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"

N=$(finding "Asked by a run that isn't its own.")
asked "$N" "$OTHER/000000000014"
judge "$N" none >/dev/null
kept_open "a question another session raised" "question-open:another session raised" "$N"

N=$(waiting "Asked about a thing it knew." 000000000002)
is "withdraw: a successor takes back the question of the run it continues" "withdrawn=1" "$(withdraw "$N" "$NEXT")"
is "withdraw: a successor names the run that raised it" "$RUN_ID/000000000002 $RUN" "$(tail -1 "$KFX/withdrawn.log")"

N=$(waiting "Asked twice." 000000000003)
question 000000000003 uncounted
kept_open "an answer koto doesn't count" "question-unclear:koto doesn't count" "$N"
N=$(waiting "Asked a third time." 000000000004)
question 000000000004 unreadable
kept_open "a history with a record koto can't read" 2 "$N"
question 000000000004 open '.anomalies = ["one"]'
kept_open "a history with a record koto doesn't allow" 2 "$N"
question 000000000004 open '.unread = ["one"]'
kept_open "a history with a part koto couldn't read" 2 "$N"
question 000000000004 open 'del(.open)'
kept_open "a history that doesn't say whether the question is open" 2 "$N"
question 000000000004 open
for list in runs.txt unlisted.txt deny.txt; do
    IN_THE_WAY=$list kept_open "a list that can't be written counts as a failed read: $list" 2 "$N"
done

# What would refuse the close refuses the withdrawal, before it takes anything back.
N=$(waiting "Asked, with a correction on record." 000000000015)
MB stopgap --repo "$R" --finding "$N" --stopgap "rule sha256:$(mbt_sha "$T/rule")" >/dev/null
BEFORE=$(withdrawals)
refused "withdraw --line: a line that is no recorded correction is refused" line-mismatch \
    MB withdraw --repo "$R" --finding "$N" --session "$RUN" --reason "Told the worker again." --line "some other line"
refused "withdraw: a reason the close couldn't write is refused" scan \
    MB withdraw --repo "$R" --finding "$N" --session "$RUN" --reason "Told the worker in $RUN again."
is "withdraw: a close that would be refused takes nothing back" "$BEFORE" "$(withdrawals)"
is "withdraw --line: the recorded correction is taken" "withdrawn=1" \
    "$(MB withdraw --repo "$R" --finding "$N" --session "$RUN" --reason "Told the worker again." --line "run each check on its own line")"
N=$(waiting "Asked late." 000000000005)
mkdir -p "$KEPT" || exit 2
echo '{}' >"$KEPT/$RUN_ID+000000000005.json"
kept_open "an answer kept on this machine" "person-answered:kept on this machine" "$N"
rm "$KEPT/$RUN_ID+000000000005.json"
rmdir "$KEPT" && : >"$KEPT"
kept_open "kept answers that can't be looked at" 2 "$N"
rm "$KEPT"
mkdir -p "$KFX/ctx.$RUN/" && echo '{}' >"$KFX/ctx.$RUN/coord~owed-answer~$RUN_ID~000000000005.json"
kept_open "an answer still to be recorded" "person-answered:still to be recorded" "$N"
rm "$KFX/ctx.$RUN/coord~owed-answer~$RUN_ID~000000000005.json"
echo '{}' >"$KFX/ctx.$OTHER/coord~owed-answer~$RUN_ID~000000000005.json"
kept_open "an answer still to be recorded in a session the question went to" \
    "person-answered:still to be recorded in session $OTHER" "$N"
rm "$KFX/ctx.$OTHER/coord~owed-answer~$RUN_ID~000000000005.json"
touch "$KFX/unreadable.$OTHER"
kept_open "a session the question went to that can't be read" 2 "$N"
rm "$KFX/unreadable.$OTHER"
# A person may answer in any coordination run, so each one koto lists is asked.
MIDDLE=coordinate-roadmap-widgets-20261210T080000Z
LATER=coordinate-roadmap-widgets-20261210T093000Z
ROOT=coordinate-discipline-releases-20261201T070000Z
jq --arg m "$MIDDLE" --arg l "$LATER" --arg r "$ROOT" '. + [{id: $m, session_id: "33333333-2222-4333-8444-555555555555"},
    {id: $l, session_id: "44444444-2222-4333-8444-555555555555"}, {id: $r, session_id: "55555555-2222-4333-8444-555555555555"}]' \
    <<<"$SESSIONS" >"$KFX/sessions.json"
question 000000000005 open ".addressees[0].name = \"$MIDDLE\""
for s in "$LATER:the successor of the one the question went to" "$ROOT:the root, when the question went to one below it"; do
    mkdir -p "$KFX/ctx.${s%%:*}" && echo '{}' >"$KFX/ctx.${s%%:*}/coord~owed-answer~$RUN_ID~000000000005.json"
    kept_open "an answer still to be recorded in ${s#*:}" \
        "person-answered:still to be recorded in session ${s%%:*}" "$N"
    not_settled "an answer still to be recorded in ${s#*:}" \
        "person-answered:still to be recorded in session ${s%%:*}" "$N"
    rm "$KFX/ctx.${s%%:*}/coord~owed-answer~$RUN_ID~000000000005.json"
done
touch "$KFX/unreadable.$ROOT"
kept_open "a coordination run whose keys can't be read" 2 "$N"
rm "$KFX/unreadable.$ROOT"
printf '%s\n' "$SESSIONS" >"$KFX/sessions.json"
question 000000000005
echo "warning: the header of session $ROOT can't be read, so it isn't listed" >"$KFX/sessions.err"
kept_open "a coordination run koto leaves out as unreadable" 2 "$N"
not_settled "a coordination run koto leaves out as unreadable" 2 "$N"
echo "warning: cloud sync: failed to list sessions: listing work/ failed: timed out" >"$KFX/sessions.err"
kept_open "a bucket koto couldn't list" 2 "$N"
not_settled "a bucket koto couldn't list" 2 "$N"
rm "$KFX/sessions.err"
question 000000000005 open 'del(.addressees)'
kept_open "a history that doesn't say whom the question went to" 2 "$N"
question 000000000005

echo fail >"$KFX/withdraw.mode"
exits "withdraw: a withdrawal that fails ends the step" 2 withdraw "$N"
refused "a withdrawal that failed: the finding isn't closed" question-open close "$N"
answered 000000000005 000000000105 dismiss
mv "$KFX/history.$RUN_ID.000000000005" "$KFX/answered.json"
question 000000000005
echo answered >"$KFX/withdraw.mode"
refused "withdraw: a person's answer that arrives first wins" person-answered withdraw "$N"
refused "an answered question: close --manager is refused" person-answered close "$N"
is "an answered question: the finding reads closable on the answer" closable "$(owed "$N")"
is "an answered question: the choice is the person's" dismiss "$(jq -r .person_answer.choice "$T/out")"
# The same history with the fields koto 0.64.0 adds, their values made up.
jq '.unread = [] | .question += {raised_in: {home_id: "home-one", machine: "host-one"}, raised_in_this_home: true}' \
    "$KFX/history.$RUN_ID.000000000005" >"$T/newer" && mv "$T/newer" "$KFX/history.$RUN_ID.000000000005" || exit 2
is "an answer as koto 0.64.0 prints it: the finding reads closable on it" closable "$(owed "$N")"
is "an answer as koto 0.64.0 prints it: the choice is the person's" dismiss "$(jq -r .person_answer.choice "$T/out")"
refused "an answer as koto 0.64.0 prints it: close --manager is refused" person-answered close "$N"

# ---- a question an earlier run raised, about a finding with a product source ------------

# sourced <text>: a finding with a product source beside an unknown one.
sourced() {
    local n
    n=$(finding "$1")
    MB source --repo "$R" --finding "$n" --source "$MBT_SOURCE" --from "account 3" >/dev/null
    MB source --repo "$R" --finding "$n" --source unknown >/dev/null
    printf '%s' "$n"
}
N=$(sourced "Followed one line and something else.")
is "a product source beside an unknown one: a successor reads it as waiting for a person" person-owed "$(owed "$N" "$NEXT")"
question 000000000018
asked "$N" "$RUN_ID/000000000018"
is "the earlier run's question is open: the finding waits" fix-pending "$(owed "$N" "$NEXT")"
answered 000000000018 000000000118 local-close
is "the earlier run's question is answered: the finding reads closable" closable "$(owed "$N" "$NEXT")"
is "the earlier run's question is answered: the choice is the person's" local-close "$(jq -r .person_answer.choice "$T/out")"
refused "the earlier run's question is answered: judge is still refused" product-source judge "$N" none "$NEXT"
touch "$KFX/unreadable.$NEXT"
is "a failed read of what the run continues isn't read as no answer" "exit 2" "$(owed "$N" "$NEXT")"
rm "$KFX/unreadable.$NEXT"
mv "$KFX/history.$RUN_ID.000000000018" "$T/kept-history"
is "a failed read of the earlier run's question isn't read as no answer" "exit 2" "$(owed "$N" "$NEXT")"
mv "$T/kept-history" "$KFX/history.$RUN_ID.000000000018"
jq --arg n "$RUN" 'map(select(.id != $n))' <<<"$SESSIONS" >"$KFX/sessions.json"
echo "warning: the header of session $RUN can't be read, so it isn't listed" >"$KFX/sessions.err"
is "an earlier run koto leaves out as unreadable isn't read as no answer" "exit 2" "$(owed "$N" "$NEXT")"
if grep -q "koto can't read session $RUN:" "$T/err"; then ok "an earlier run koto leaves out as unreadable: the message names it"
else bad "an earlier run koto leaves out as unreadable: the message names it" "$(cat "$T/err")"; fi
echo "warning: the header of session worker-nine can't be read, so it isn't listed" >"$KFX/sessions.err"
is "an earlier run koto no longer lists: its question still reads as open" fix-pending "$(owed "$N" "$NEXT")"
printf '%s\n' "$SESSIONS" >"$KFX/sessions.json"
is "an unreadable run that isn't one it continues doesn't stop the read" closable "$(owed "$N" "$NEXT")"
rm "$KFX/sessions.err"
# The run that raised the question itself needs no look at what it continues.
touch "$KFX/unreadable.$RUN"
is "the run's own question: what the run continues isn't read" closable "$(owed "$N")"
rm "$KFX/unreadable.$RUN"
is "the earlier run's question is answered: the finding closes on that answer" \
    "close=local answered_at=2026-12-10T11:00:00.000Z" \
    "$(MB close --local --repo "$R" --finding "$N" --answer anchor-owner/000000000118)"

N=$(sourced "Followed the line another run asked about.")
OTHER_ID=99999999-2222-4333-8444-555555555555
answered 000000000019 000000000119 local-close
jq --arg i "$OTHER_ID/000000000019" '.identity = $i' "$KFX/history.$RUN_ID.000000000019" \
    >"$KFX/history.$OTHER_ID.000000000019" || exit 2
jq --arg i "$OTHER_ID" '.decision.target.id = $i' "$KFX/show.anchor-owner.000000000119" >"$T/show" \
    && mv "$T/show" "$KFX/show.anchor-owner.000000000119" || exit 2
asked "$N" "$OTHER_ID/000000000019"
is "an unrelated run's question is answered: it still reads as open" fix-pending "$(owed "$N" "$NEXT")"

fresh
N=$(AT=2026-12-10T09:00:00Z MB open --repo "$R" --observed "Asked about before any account." --opener "$RUN" --subject worker-one)
N=${N#opened=}
answered 000000000020 000000000120 dismiss
asked "$N" "$RUN_ID/000000000020"
is "no account yet, the earlier run's question is answered: the finding reads closable" closable "$(owed "$N" "$NEXT")"

# ---- a question already withdrawn ---------------------------------------------------------

N=$(waiting "Asked, then took it back." 000000000010)
is "a question to look at again: withdraw takes it back" "withdrawn=1" "$(withdraw "$N")"
cp "$KFX/history.$RUN_ID.000000000010" "$T/taken-back"
jq '.anomalies = ["one"]' "$T/taken-back" >"$KFX/history.$RUN_ID.000000000010"
not_settled "a withdrawn question with an incomplete history" 2 "$N"
jq --slurpfile w "$WAYS" '.entries += [$w[0].uncounted.entries[-1]]' "$T/taken-back" >"$KFX/history.$RUN_ID.000000000010"
not_settled "a withdrawn question that also has an answer koto doesn't count" question-unclear "$N"
cp "$T/taken-back" "$KFX/history.$RUN_ID.000000000010"
mkdir -p "$KEPT" || exit 2
echo '{}' >"$KEPT/$RUN_ID+000000000010.json"
not_settled "a withdrawn question with an answer kept on this machine" "person-answered:kept on this machine" "$N"
rm "$KEPT/$RUN_ID+000000000010.json"
echo '{}' >"$KFX/ctx.$RUN/coord~owed-answer~$RUN_ID~000000000010.json"
not_settled "a withdrawn question with an answer still to be recorded" "person-answered:still to be recorded" "$N"
rm "$KFX/ctx.$RUN/coord~owed-answer~$RUN_ID~000000000010.json"
is "a withdrawn question and no answer anywhere: the finding closes" "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"

# Whether a person gave the answer can't be read, which is never read as no.
N=$(waiting "Asked, and the answer is unreadable." 000000000011)
answered 000000000011 000000000111 "Leave it open"
echo 'not JSON' >"$KFX/show.anchor-owner.000000000111"
not_settled "an answer that can't be read" 2 "$N"

# ---- every way a question ends --------------------------------------------------------------

# The read and the close agree on each: a finding whose close is refused reads
# closable only on a person's answer.
N=$(waiting "Asked, and it ended some way." 000000000012)
# ends <way> <word> [<jq filter> [<step>]]: the question ended that way, the
# finding owes a person, or the step named, and withdraw, close and dismiss
# refuse.
ends() {
    question 000000000012 "$1" "${3:-.}"
    is "$1${3:+, $3}: the finding reads ${4:-person-owed}" "${4:-person-owed}" "$(owed "$N")"
    kept_open "$1${3:+, $3}: withdraw" "$2" "$N"
    not_settled "$1${3:+, $3}" "$2" "$N"
}
ends session question-unclear
ends settle question-unclear
ends intent question-unclear
ends superseded question-unclear
ends inherit question-unclear
ends dismiss question-unclear '.closed_by.disposition = "duplicate"'
ends dismiss question-unclear '.closed_by.disposition = "answered_elsewhere"'
ends moot question-unclear '.closed_by.kind = "some-later-kind"'
ends moot question-unclear '.status = "some-later-status"'
ends withdraw question-unclear '.answer.outcome = "some-later-outcome"'
ends withdraw question-unclear '.answer = null'
# A person chose local-close, so the finding closes on that answer and not on
# the run's own judgment.
ends person-reverse person-answered "" closable
ends passed-up-person person-answered "" closable
# Still open to a person, whose answer the finding then waits for.
ends uncounted question-unclear "" fix-pending
ends open question-unclear '.status = "reversed"' fix-pending
# Closed by its asker with no answer and nothing in its place.
for way in withdraw moot dismiss reverse passed-up-withdraw; do
    N=$(waiting "Asked, and it ended with no answer: $way." 000000000012)
    question 000000000012 "$way"
    is "$way: the finding reads closable" closable "$(owed "$N")"
    is "$way: withdraw has nothing to take back" "withdrawn=0" "$(withdraw "$N")"
    is "$way: the finding closes" "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"
done

# ---- a second ask is still out--------------------------------------------------------------

N=$(finding "Asked the worker, then its dispatcher.")
judge "$N" none >/dev/null
printf 'Why did the brief say so?\n' >"$T/second"
AT=2026-12-10T11:00:00Z MB asked --repo "$R" --finding "$N" --to dispatcher --level 1 --outcome sent \
    --ask "sha256:$(mbt_sha "$T/second")" >/dev/null
is "a second ask still out: the finding waits for its account" ask-pending "$(owed "$N")"
refused "a second ask still out: close --manager is refused" ask-pending close "$N"

# ---- more than one question------------------------------------------------------------

# two <text> <first> <second>: a finding judged none, with both questions open.
two() {
    local n
    n=$(waiting "$1" "$2")
    question "$3"
    asked "$n" "$RUN_ID/$3"
    printf '%s' "$n"
}
N=$(two "Asked one thing in two ways." 000000000006 000000000007)
echo "fail 000000000007" >"$KFX/withdraw.mode"
exits "two open questions: a second withdrawal that fails ends the step" 2 withdraw "$N"
if grep -q "question $RUN_ID/000000000007 wasn't withdrawn.*already withdrawn: $RUN_ID/000000000006" "$T/err"; then
    ok "two open questions: the message names the one already withdrawn"
else
    bad "two open questions: the message names the one already withdrawn" "$(cat "$T/err")"
fi
refused "two open questions: close --manager is refused while one is open" question-open close "$N"
rm "$KFX/withdraw.mode"
is "two open questions: withdraw goes on with the one left" "withdrawn=1" "$(withdraw "$N")"
is "two open questions: the one left is the one taken back" "$RUN_ID/000000000007 $RUN" "$(tail -1 "$KFX/withdrawn.log")"
is "two open questions: then the finding closes" "close=local by=manager at=2026-12-10T12:00:00Z" "$(close "$N")"

N=$(two "Asked again after an answer." 000000000008 000000000009)
answered 000000000008 000000000108 "Leave it open"
is "an earlier question answered, a later one open: the finding waits" fix-pending "$(owed "$N")"
kept_open "an earlier question answered, a later one open" person-answered "$N"
refused "an earlier question answered, a later one open: close --manager is refused" person-answered close "$N"

# ---- what the next report names --------------------------------------------------------

A=$(finding "Closed by the run itself.")
judge "$A" none >/dev/null
close "$A" >/dev/null
B=$(finding "Dismissed by the run itself.")
judge "$B" none >/dev/null
refused "dismiss --manager: a reason with a line break is refused" "scan:control character" \
    MB dismiss --manager --repo "$R" --finding "$B" --session "$RUN" --reason "The file was
the right one."
# U+2028, a line separator that is no control character, so it can be stored.
MB dismiss --manager --repo "$R" --finding "$B" --session "$RUN" \
    --reason "The file was"$'\xe2\x80\xa8'"the right one." >/dev/null
C=$(finding "Closed by the run, then reopened.")
judge "$C" none >/dev/null
close "$C" >/dev/null
AT=2026-12-10T13:00:00Z MB reopen --repo "$R" --finding "$C" --reason "It came back." >/dev/null
D=$(finding "Still waiting.")
mbt_search "$R" "$A" "$B" "$C" "$D"
is "read --open --closed-by: names what the run settled itself, with class and reason on one line, and not a reopened one" \
    "#$A closed-local by=manager class=none reason=Told the worker again.
#$B dismissed by=manager class=none reason=The file was the right one.
#$C open
#$D open" "$(MB read --open --repo "$R" --closed-by "$RUN")"
is "read --open --closed-by: another run's name lists none of them" "#$C open
#$D open" "$(MB read --open --repo "$R" --closed-by "$OTHER")"
is "read --open: without --closed-by it lists none of them" "#$C open
#$D open" "$(MB read --open --repo "$R")"
exits "read --owed: doesn't take --closed-by" 64 \
    MB read --owed --opener "$(mbt_hash16 "$RUN")" --repo "$R" --session "$RUN" --closed-by "$RUN"

mbt_done misbehavior-manager
