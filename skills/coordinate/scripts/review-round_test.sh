#!/usr/bin/env bash
# review-round_test.sh -- review-round.sh records a worker's review round in
# its own session: a well-formed round is stored as review_round.json, a
# malformed one is refused with its rule and nothing is written, and a koto
# that can't store it is exit 2.
#
# Covers: a round stored and replaced; a failing seat still stored; a
# document jury's round stored with its level, and an unknown jury refused; a
# malformed round refused; stdin; an unreadable file; a failed add; usage. The
# unit it adds from the checkout (origin's repository, the branch, the
# session's issue), in place of any the round came with; and a checkout that
# doesn't settle it (another branch, a detached head, no origin, no checkout):
# stored without one, with a notice.
#
# Usage: bash skills/coordinate/scripts/review-round_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/review-round-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
RR="$HERE/review-round.sh"
export KOTO_STORE="$T/store" PATH="$HERE/testdata:$PATH"
mkdir -p "$KOTO_STORE"
# The worker's checkout: branch feat/x of acme/widgets, holding both heads.
git init -q "$T/work" && cd "$T/work" || exit 1
git config user.name t && git config user.email t@example.com && git config commit.gpgsign false || exit 1
git remote add origin git@github.com:acme/widgets.git
git checkout -q -b feat/x && git commit -q --allow-empty -m one && G=$(git rev-parse HEAD) \
    && git commit -q --allow-empty -m two && H=$(git rev-parse HEAD) || exit 1
git update-ref refs/remotes/origin/main "$G" || exit 1
UNIT='{"repo":"acme/widgets","branch":"feat/x"}'
# with_unit <file>: the round in it as it is stored from that checkout, each
# seat marked as not checked, since none names its agent.
with_unit() {
    jq -c --argjson u "$UNIT" '.seats |= map(. + {check: {result: "unchecked", why: "no agent id given"}}) | . + {seat_check: 1, unit: $u}' "$1"
}
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

round() {
    jq -nc --arg h "$1" --arg v "${2:-pass}" '{reviewed_head: $h, seats: [
        {seat: "architect", model: "sonnet", run: "agent-a1", verdict: "pass"},
        {seat: "maintainer", model: "sonnet", run: "agent-a2", verdict: "pass"},
        {seat: "adversarial", model: "opus", run: "agent-a3", verdict: $v}]}'
}
stored() { cat "$KOTO_STORE/context/issue_7/review_round.json" 2>/dev/null; }
# timeless: the stored round on stdin without the times of its checks.
timeless() { jq -c 'del(.seats[].check.checked_at)'; }

round "$H" > "$T/r1"
OUT=$(bash "$RR" record --session issue_7 "$T/r1" 2>&1); RC=$?
eq "a well-formed round: exit 0" 0 "$RC"
eq "  ... says what it recorded" "recorded 3 seats at $H" "$OUT"
eq "  ... stored as review_round.json, compacted, with its unit" "$(with_unit "$T/r1")" "$(stored | timeless)"

round "$G" > "$T/r2"
bash "$RR" record --session issue_7 "$T/r2" >/dev/null 2>&1
eq "a later round replaces the earlier one" "$G" "$(stored | jq -r .reviewed_head)"

round "$H" fail | bash "$RR" record --session issue_7 - >/dev/null 2>&1; RC=$?
eq "a round with a failing seat, from stdin: stored" "0 fail" "$RC $(stored | jq -r '.seats[2].verdict')"

jq -nc --arg h "$H" '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-a1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-a1", verdict: "pass"}]}' > "$T/dup"
BEFORE=$(stored)
ERR=$(bash "$RR" record --session issue_7 "$T/dup" 2>&1 >/dev/null); RC=$?
eq "a repeated Run: exit 1" 1 "$RC"
eq "  ... naming the rule" "review-round: malformed run-repeated row 0" "$ERR"
eq "  ... and nothing is written" "$BEFORE" "$(stored)"

jq -nc --arg h "$H" '{reviewed_head: $h, level: "jury:design", seats: [
    {seat: "architecture", model: "opus", run: "agent-j1", verdict: "pass"},
    {seat: "security", model: "opus", run: "agent-j2", verdict: "pass"}]}' > "$T/jury"
OUT=$(bash "$RR" record --session issue_7 "$T/jury" 2>&1); RC=$?
eq "a two-seat jury:design round: stored" "0 recorded 2 seats at $H" "$RC $OUT"
eq "  ... with its level in review_round.json" jury:design "$(stored | jq -r '.level // ""')"
BEFORE=$(stored)
jq -c '.level = "jury:plan"' "$T/jury" | bash "$RR" record --session issue_7 - >/dev/null 2>&1
eq "a round naming a jury the table doesn't: exit 1, nothing written" "1 $BEFORE" "$? $(stored)"

printf 'not json' | bash "$RR" record --session issue_7 - >/dev/null 2>&1
eq "not JSON: exit 1 (shape)" 1 $?

bash "$RR" record --session issue_7 "$T/missing" >/dev/null 2>&1
eq "an unreadable file: exit 2" 2 $?

KOTO_FAIL_ADD=review_round.json bash "$RR" record --session issue_7 "$T/r1" >/dev/null 2>&1
eq "a failed context add: exit 2" 2 $?

bash "$RR" record --session 'bad name' "$T/r1" >/dev/null 2>&1; eq "a session name outside the pattern: exit 64" 64 $?
bash "$RR" record "$T/r1" >/dev/null 2>&1; eq "no --session: exit 64" 64 $?
bash "$RR" store --session issue_7 "$T/r1" >/dev/null 2>&1; eq "another verb: exit 64" 64 $?
bash "$RR" >/dev/null 2>&1; eq "no argument: exit 64" 64 $?

# The round's review telemetry: once stored, the round goes to koto as a code
# review round (`koto review record <session> code-round`), numbered from the
# session's review_round_count, best effort.
review_calls() { grep "^review record $1 " "$KOTO_STORE/calls" 2>/dev/null; }
kept() { cat "$KOTO_STORE/review/$1/round-$2.json" 2>/dev/null; }
count() { cat "$KOTO_STORE/context/$1/review_round_count" 2>/dev/null; }
OUT=$(bash "$RR" record --session issue_8 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a stored round is sent as code-round 1 at its reviewed head" \
    "review record issue_8 code-round --round 1 --head $H --file" "$(review_calls issue_8 | sed 's/ --file .*/ --file/')"
eq "telemetry:   ... its seats as seat, model and verdict" \
    "$(jq -c '[.seats[] | {seat, model, verdict}]' "$T/r1")" "$(kept issue_8 1 | jq -c .)"
eq "telemetry:   ... the session's round count is 1" 1 "$(count issue_8)"
eq "telemetry:   ... exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... nothing on stderr" "" "$(cat "$T/err")"
bash "$RR" record --session issue_8 "$T/r2" >/dev/null 2>&1
eq "telemetry: the next round is round 2" "2 2" "$(review_calls issue_8 | tail -n 1 | sed 's/.*--round \([0-9]*\) .*/\1/') $(count issue_8)"

OUT=$(KOTO_FAIL_REVIEW=1 bash "$RR" record --session issue_8 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a refused call: exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the round still stored" "$(with_unit "$T/r1")" "$(timeless < "$KOTO_STORE/context/issue_8/review_round.json")"
eq "telemetry:   ... one notice on stderr" "1 review-round:" "$(wc -l < "$T/err" | tr -d ' ') $(cut -d' ' -f1 "$T/err")"
eq "telemetry:   ... and the round count unchanged" 2 "$(count issue_8)"

mkdir -p "$KOTO_STORE/context/issue_9"
printf 'junk\n' > "$KOTO_STORE/context/issue_9/review_round_count"
bash "$RR" record --session issue_9 "$T/r1" >/dev/null 2>&1
eq "telemetry: a round count that isn't a number counts as none: round 1" "1 1" \
    "$(review_calls issue_9 | sed 's/.*--round \([0-9]*\) .*/\1/') $(count issue_9)"

OUT=$(KOTO_FAIL_ADD=review_round_count bash "$RR" record --session issue_10 "$T/r1" 2> "$T/err"); RC=$?
eq "telemetry: a failed round count write: exit 0 and the same line" "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the call was made" 1 "$(review_calls issue_10 | wc -l | tr -d ' ')"
eq "telemetry:   ... one notice on stderr" "1 review-round:" "$(wc -l < "$T/err" | tr -d ' ') $(cut -d' ' -f1 "$T/err")"

bash "$RR" record --session issue_11 "$T/dup" >/dev/null 2>&1
eq "telemetry: a malformed round is never sent" "" "$(review_calls issue_11)"

OUT=$(KOTO_FAIL_REVIEW=session_terminal bash "$RR" record --session issue_12 "$T/r1" 2>&1); RC=$?
eq "telemetry: a finished session koto takes no review event on: exit 0, the line alone" \
    "0 recorded 3 seats at $H" "$RC $OUT"
eq "telemetry:   ... the round still stored and no round count" "$(with_unit "$T/r1") " \
    "$(timeless < "$KOTO_STORE/context/issue_12/review_round.json") $(count issue_12)"

# Who sat on the seats. The checkout is in a workspace, $T, and the reviewers'
# logs are made-up ones in a config directory of the test's own.
mkdir -p "$T/.niwa" && printf '{}' > "$T/.niwa/instance.json"
export CLAUDE_CONFIG_DIR="$T/config" CLAUDE_CODE_SESSION_ID=session-one
LOGS="$T/config/projects/proj/session-one/subagents"
mkdir -p "$LOGS"
# reviewer <agent> <model>: the log of a reviewer that answered on that model.
reviewer() {
    jq -nc --arg a "$1" --arg m "$2" --arg h "$H" '{type: "user", agentId: $a, message: {content: "Review \($h)"}},
        {type: "assistant", agentId: $a, timestamp: "t1", message: {model: $m}}' > "$LOGS/agent-$1.jsonl"
}
for n in 1 2 3; do reviewer "opus0$n" claude-opus-5-6; done
reviewer sonnet01 claude-sonnet-5-6
# seated [jq]: a round of three seats written down as opus, each naming its
# reviewer, with the patch applied.
seated() {
    jq -nc --arg h "$H" '{reviewed_head: $h, seats: [["architect", 1], ["maintainer", 2], ["adversarial", 3]
        | {seat: .[0], model: "opus", run: "label-\(.[1])", verdict: "pass", agent: "opus0\(.[1])"}]}' | jq -c "${1:-.}"
}
rule() { printf '%s\n' "$1" > "$T/CLAUDE.md"; }
# rec <session> [jq]: record that round; RC, OUT and ERR hold what came back.
rec() { OUT=$(seated "${2:-.}" | bash "$RR" record --session "$1" - 2> "$T/err"); RC=$?; ERR=$(cat "$T/err"); }
kept_round() { cat "$KOTO_STORE/context/$1/review_round.json" 2>/dev/null; }
# refused <label> <session> <jq> <words>...: exit 1, nothing stored, and stderr
# holding each of the words.
refused() {
    local l=$1 sid=$2 w; rec "$2" "$3"; shift 3
    eq "seats: $l: refused, nothing stored" "1 " "$RC $(kept_round "$sid")"
    for w in "$@"; do case "$ERR" in *"$w"*) ok "seats:   ... saying [$w]" ;; *) bad "seats:   ... saying [$w]" "$ERR" ;; esac; done
}

rec seen_1
eq "seats: three reviewers with logs: stored, nothing on stderr" "0 recorded 3 seats at $H" "$RC $OUT$ERR"
eq "seats:   ... each seen, on the model its log names" "seen claude-opus-5-6 session-one true" \
    "$(kept_round seen_1 | jq -r '[.seats[].check | "\(.result) \(.model) \(.session) \(.names_head)"] | unique | join("|")')"
eq "seats:   ... and no rule on the round" "1 false" "$(kept_round seen_1 | jq -r '"\(.seat_check) \(has("seat_model"))"')"
rec given_1 '.seats[0].check = {result: "seen", model: "claude-fable-5-2"} | .seat_check = 7 | .seat_model = "x"'
eq "seats: a check and a rule the round came with are dropped" "0 claude-opus-5-6 1 false" \
    "$RC $(kept_round given_1 | jq -r '"\(.seats[0].check.model) \(.seat_check) \(has("seat_model"))"')"

refused "an agent with no log" lost_1 '.seats[1].agent = "nobody01"' "refused seat-unproven: seat maintainer names agent nobody01" elsewhere
: > "$T/config/projects/proj/session-bare.jsonl"
CLAUDE_CODE_SESSION_ID=session-bare refused "an agent with no log, in a session with no agent logs yet" lost_2 '.seats[1].agent = "nobody01"' \
    "refused seat-unproven: seat maintainer names agent nobody01" elsewhere
refused "two seats with one agent" twice_1 '.seats[1].agent = "opus01"' "malformed agent-repeated"
refused "one agent on two seats, once with a trailing line break" twice_2 '.seats[1].agent = "opus01\n"' "malformed agent row 2"
refused "one agent on two seats, once with a leading line break" twice_3 '.seats[1].agent = "\nopus01"' "malformed agent row 2"
refused "one agent on two seats, once with a trailing space" twice_4 '.seats[1].agent = "opus01 "' "malformed agent row 2"
refused "one agent on two seats, once with a trailing carriage return" twice_5 '.seats[1].agent = "opus01\r"' "malformed agent row 2"
refused "a seat whose reviewer ran on another model than it says" model_1 '.seats[2].agent = "sonnet01"' \
    "refused seat-model: seat adversarial ran on claude-sonnet-5-6, but the round says opus"
refused "  ... two such seats, both named" model_2 '.seats[0].agent = "nobody01" | .seats[2].agent = "sonnet01"' "seat architect" "seat adversarial"
rec version_1 '.seats[0].model = "claude-opus-5-6" | .seats[1].model = "Opus 5.6"'
eq "seats: a model written with its version is met by that version" 0 "$RC"
refused "a model written with another version" version_2 '.seats[0].model = "Opus 5.5"' "ran on claude-opus-5-6, but the round says Opus 5.5"

rec away_1 '.seats[1] += {agent: "nobody01", elsewhere: "ran on another machine"}'
eq "seats: a reviewer that ran elsewhere: stored as unchecked, with the reason" "0 unchecked elsewhere: ran on another machine" \
    "$RC $(kept_round away_1 | jq -r '.seats[1].check | "\(.result) \(.why)"')"
rec away_2 '.seats[1].elsewhere = "ran on another machine"'
eq "seats:   ... but a log that is here is read all the same" seen "$(kept_round away_2 | jq -r '.seats[1].check.result')"
reviewer both01 claude-opus-5-6
sed 's/claude-opus-5-6/claude-sonnet-5-6/' "$LOGS/agent-both01.jsonl" | tail -n 1 > "$T/second" && cat "$T/second" >> "$LOGS/agent-both01.jsonl"
rec away_4 '.seats[1] += {agent: "both01", elsewhere: "ran on another machine"}'
eq "seats:   ... and one that is here and can't be used keeps its reason" "0 its log names more than one model" \
    "$RC $(kept_round away_4 | jq -r '.seats[1].check.why')"
CLAUDE_CODE_SESSION_ID=session-gone rec away_3 '.seats[1].agent = "nobody01"'
eq "seats: a session with no logs on this machine: stored as unchecked" "0 unchecked" "$RC $(kept_round away_3 | jq -r '.seats[1].check.result')"

CLAUDE_CODE_SESSION_ID=session-gone rec away_5 '.seats[1] += {agent: "nobody01", elsewhere: "ran on another machine"}'
eq "seats:   ... and with elsewhere, its reason is the one stored" "0 elsewhere: ran on another machine" "$RC $(kept_round away_5 | jq -r '.seats[1].check.why')"

# A log under another session of this machine, with private words in its prompt
# and its answer. silent <label> <session> <exit code and the seat's result>
# <jq>: record that round, and find the words neither in what record printed
# nor in the round it stored.
FAR="$T/config/projects/other/session-two/subagents"
mkdir -p "$FAR"
# far <agent> <model>...: such a log, with an answer for each model.
far() {
    local a=$1 m; shift
    jq -nc --arg a "$a" --arg h "$H" '{type: "user", agentId: $a, message: {content: "Review \($h). private words"}}' > "$FAR/agent-$a.jsonl"
    for m in "$@"; do
        jq -nc --arg a "$a" --arg m "$m" '{type: "assistant", agentId: $a, timestamp: "t1", message: {model: $m, content: "private words"}}' >> "$FAR/agent-$a.jsonl"
    done
}
silent() {
    rec "$2" "$4"
    eq "seats: another session's log, $1: $3" "$3" "$RC $(kept_round "$2" | jq -r '.seats[1].check.result')"
    case "$OUT$ERR$(kept_round "$2")" in *"private words"*) bad "seats:   ... and none of its lines" "$OUT$ERR" ;; *) ok "seats:   ... and none of its lines" ;; esac
}
far far01 claude-opus-5-6
silent "on the model the round says" far_1 "0 seen" '.seats[1].agent = "far01"'
far far02 claude-opus-5-6 claude-sonnet-5-6
silent "with two models" far_2 "0 unchecked" '.seats[1].agent = "far02"'
far far03
silent "with no answer" far_3 "0 unchecked" '.seats[1].agent = "far03"'
far far07 claude-opus-5-6 && sed "s/$H/another head/" "$FAR/agent-far07.jsonl" > "$T/far07" && cat "$T/far07" > "$FAR/agent-far07.jsonl"
silent "whose prompt doesn't name the reviewed head" far_7 "0 unchecked" '.seats[1].agent = "far07"'
eq "seats:   ... with the reason" "its log is under another session and its prompt doesn't name the reviewed head" "$(kept_round far_7 | jq -r '.seats[1].check.why')"
far else01 claude-opus-5-6 && mv "$FAR/agent-else01.jsonl" "$FAR/agent-far04.jsonl"
silent "with another agent's lines" far_4 "0 unchecked" '.seats[1].agent = "far04"'
far far05 claude-sonnet-5-6
silent "on another model" far_5 "1 " '.seats[1].agent = "far05"'
mkdir "$T/nodigest" && printf '#!/bin/sh\nexit 1\n' > "$T/nodigest/sha256sum" && cp "$T/nodigest/sha256sum" "$T/nodigest/shasum" \
    && chmod +x "$T/nodigest/sha256sum" "$T/nodigest/shasum"
PATH="$T/nodigest:$PATH" silent "that can't be digested" far_6 "2 " '.seats[1].agent = "far01"'

rule '## Review Seat Model: opus'
rec rule_1
eq "seats: with a rule that is met: stored with the rule" '0 {"model":"opus","from":"workspace"}' "$RC $(kept_round rule_1 | jq -c .seat_model)"
refused "with a rule, a seat with only its label" rule_2 'del(.seats[0].agent)' \
    "refused seat-unproven: seat architect names no reviewer: its run label-1 is only a label"
refused "with a rule, a seat on another model" rule_3 '.seats[2] += {agent: "sonnet01", model: "sonnet"}' \
    "refused seat-model: seat adversarial is written down as sonnet and ran on claude-sonnet-5-6, but reviews here have to run on opus" "workspace's CLAUDE.md"
rec rule_4 '.seats[1] += {agent: "nobody01", elsewhere: "ran on another machine"}'
eq "seats: with a rule, an unchecked seat is stored" "0 unchecked" "$RC $(kept_round rule_4 | jq -r '.seats[1].check.result')"
case "$ERR" in *"won't land by itself"*"seat maintainer"*) ok "seats:   ... with a notice that it won't land by itself" ;; *) bad "seats:   ... with a notice that it won't land by itself" "$ERR" ;; esac
CLAUDE_CODE_SESSION_ID=session-gone rec rule_6 '.seats[1].agent = "nobody01"'
eq "seats: with a rule, a session with no logs on this machine: stored as unchecked" "0 unchecked" "$RC $(kept_round rule_6 | jq -r '.seats[1].check.result')"
case "$ERR" in *"won't land by itself"*"seat maintainer"*) ok "seats:   ... with the same notice" ;; *) bad "seats:   ... with the same notice" "$ERR" ;; esac
rec rule_11 '.seats[1].agent = "far07"'
eq "seats: with a rule, another session's log whose prompt doesn't name the reviewed head: stored as unchecked" "0 unchecked" "$RC $(kept_round rule_11 | jq -r '.seats[1].check.result')"
case "$ERR" in *"won't land by itself"*"seat maintainer"*) ok "seats:   ... with the same notice" ;; *) bad "seats:   ... with the same notice" "$ERR" ;; esac
rec rule_7 '.seats[1] |= (del(.agent) | .elsewhere = "reviewed in another workspace")'
eq "seats: with a rule, a seat with elsewhere and no agent: stored as unchecked" "0 elsewhere: reviewed in another workspace" "$RC $(kept_round rule_7 | jq -r '.seats[1].check.why')"
rule '## Review Seat Model: opsu'
rec rule_5
eq "seats: a misspelt rule: exit 2, nothing stored" "2 " "$RC $(kept_round rule_5)"
rm "$T/CLAUDE.md"
# The repository's own rule, committed on the default branch.
git checkout -q -b feat/rule && printf '## Review Seat Model: opus\n' > CLAUDE.md && git add CLAUDE.md && git commit -q -m rule \
    && git update-ref refs/remotes/origin/main HEAD || exit 1
refused "with a rule, a person's verdict" rule_10 '.seats[1] |= (del(.agent) | .model = "human" | .elsewhere = "a person reviewed it")' \
    "refused seat-model: seat maintainer is written down as human"
rec rule_8
eq "seats: with a rule from the repository: stored with it" '0 {"model":"opus","from":"repository"}' "$RC $(kept_round rule_8 | jq -c .seat_model)"
refused "with a rule from the repository, a seat with only its label" rule_9 'del(.seats[0].agent)' "repository's CLAUDE.md"
git checkout -q feat/x && git update-ref refs/remotes/origin/main "$G" || exit 1

# The unit: whose round it is, read from the checkout.
unit() { cat "$KOTO_STORE/context/$1/review_round.json" | jq -c '.unit // "none"'; }
# of_issue <session> <ISSUE_NUMBER> <ISSUE_REPO>: the session's log.
of_issue() {
    mkdir -p "$KOTO_STORE/sessions/$1"
    jq -nc --arg s "$1" '{schema_version: 1, workflow: $s, template_hash: "x", created_at: "2026-09-26T10:00:00.000Z"}' > "$KOTO_STORE/sessions/$1/koto-$1.state.jsonl"
    jq -nc --arg n "$2" --arg r "$3" '{seq: 1, timestamp: "2026-09-26T10:00:00.000Z", type: "workflow_initialized",
        payload: {template_path: "x", variables: {ISSUE_NUMBER: $n, ISSUE_REPO: $r}}}' >> "$KOTO_STORE/sessions/$1/koto-$1.state.jsonl"
}
of_issue issue_20 20 ""
bash "$RR" record --session issue_20 "$T/r1" >/dev/null 2>&1
eq "unit: the session's issue is in it, in the checkout's repository" acme/widgets#20 "$(unit issue_20 | jq -r .issue)"
of_issue issue_21 21 acme/tracker
bash "$RR" record --session issue_21 "$T/r1" >/dev/null 2>&1
eq "unit: an issue in another repository keeps it" "acme/widgets acme/tracker#21" "$(unit issue_21 | jq -r '"\(.repo) \(.issue)"')"
of_issue issue_22 "" ""
bash "$RR" record --session issue_22 "$T/r1" >/dev/null 2>&1
eq "unit: a session with no issue leaves it out" "$UNIT" "$(unit issue_22)"
bash "$RR" record --session issue_23 "$T/r2" >/dev/null 2>&1
eq "unit: a reviewed head the branch has moved past is still that branch's" "$UNIT" "$(unit issue_23)"
jq -c '. + {unit: {repo: "acme/other", branch: "mine"}}' "$T/r1" | bash "$RR" record --session issue_24 - >/dev/null 2>&1
eq "unit: one the round came with is replaced" "$UNIT" "$(unit issue_24)"
jq -c '. + {unit: "x"}' "$T/r1" | bash "$RR" record --session issue_24 - >/dev/null 2>&1
eq "unit:   ... a malformed one included" "0 $UNIT" "$? $(unit issue_24)"
git remote set-url origin https://github.com/acme/widgets.git/
bash "$RR" record --session issue_25 "$T/r1" >/dev/null 2>&1
eq "unit: an https origin reads the same" "$UNIT" "$(unit issue_25)"
# unsettled <name> <session>: from here the round is stored with no unit, one
# notice says so, and the exit code and the line are the same.
unsettled() {
    OUT=$(bash "$RR" record --session "$2" "$T/r1" 2> "$T/err"); RC=$?
    eq "unit: $1: stored without one" "0 recorded 3 seats at $H \"none\"" "$RC $OUT $(unit "$2")"
    eq "unit:   ... one notice on stderr" "1 1" "$(wc -l < "$T/err" | tr -d ' ') $(grep -c 'stored without its unit' "$T/err")"
}
git checkout -q -b feat/other "$G"
unsettled "a branch that doesn't hold the reviewed head" issue_26
git checkout -q --detach "$H"
unsettled "a detached head" issue_27
git checkout -q feat/x && git remote remove origin
unsettled "no origin" issue_28
cd "$T" || exit 1
export GIT_CEILING_DIRECTORIES=$T
unsettled "no checkout" issue_29
cd "$HERE" || exit 1

echo
echo "review-round: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
