# late-edit-testlib.sh -- sourced, never run: what the late-test-edit suites
# share. Callers: late-test-edit_test.sh, late-test-edit-sent-back_test.sh,
# late-test-edit-head_test.sh, late-test-edit-git-fails_test.sh,
# late-test-edit-doubts_test.sh, late-test-edit-merge_test.sh,
# late-test-edit-undone_test.sh, late-test-rounds_test.sh and
# late-test-rounds-merge_test.sh, each of which sources
# scripts/lib/koto-test-guard.sh first.
#
# It builds a throwaway repository and a session in a koto stand-in. The
# panels' rounds are planned and recorded by the real panel-scope.sh, so the
# record status reads is the one a run leaves. Every fixture is asserted before
# the case's own question is asked: when a fixture is wrong the case reports
# that and stops, so a failure of the question itself always means what it says.
# shellcheck shell=bash

# The suite has sourced this already, and a second time changes nothing.
# shellcheck source=../../../../scripts/lib/suite-skip.sh
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1

# koto-test-guard.sh, which the suite sources first, clears every
# KOTO_SESSION_* variable. These two choose a cloud store, so they are cleared
# here by name as well.
unset KOTO_SESSION_BACKEND KOTO_SESSION_CLOUD_BUCKET

HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$HERE/../../.." && pwd)
TC="$HERE/test-change.sh"
PS="$HERE/panel-scope.sh"
BUDGET="$HERE/panel-retry-budget.sh"
RULES="$HERE/../references/review-level-rules.tsv"
type -P jq  >/dev/null || suite_skip "jq not on PATH"
type -P git >/dev/null || suite_skip "git not on PATH"
# shellcheck source=../../../scripts/lib/panel-round-testlib.sh
. "$PLUGIN/scripts/lib/panel-round-testlib.sh" || exit 1

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# The fixture's own checks. A failed one sets FIXTURE_BAD, and the case skips
# its question.
FIXTURE_BAD=0
fixture_bad() { FIXTURE_BAD=1; bad "fixture: $1" "${2-}"; }
fixture_eq() { if [ "$2" = "$3" ]; then ok "fixture: $1"; else fixture_bad "$1" "want [$2], got [$3]"; fi; }
fixture_has() { case "$3" in *"$2"*) ok "fixture: $1" ;; *) fixture_bad "$1" "[$3] lacks [$2]" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
export SHIRABE_STATE_DIR="$W/state"
export TEST_CHANGE_LOCK_WAIT=1

# --- koto stand-in: `context` keys are files under $SHIM_STORE/<session>/, and
# `session dir` names that directory, where the session's log is kept. The
# version is read from assert-koto-floor.sh, so raising the floor doesn't
# leave the stand-in below it.
BIN="$W/bin"
STORE="$W/store"
mkdir -p "$BIN" "$STORE"
SHIM_FLOOR=$(env -u KOTO_FLOOR bash "$PLUGIN/scripts/assert-koto-floor.sh" --print-floor 2>"$W/floor.err")
[ -n "$SHIM_FLOOR" ] || { echo "FAIL: assert-koto-floor.sh --print-floor printed no floor: $(head -c 400 "$W/floor.err")"; exit 1; }
cat > "$BIN/koto" <<'SHIM'
#!/usr/bin/env bash
case "$1" in
    version) echo "koto $SHIM_FLOOR (shim)"; exit 0 ;;
    status) [ -d "$SHIM_STORE/$2" ] || { echo "workflow not found" >&2; exit 2; }; echo '{}'; exit 0 ;;
    context) ;;
    session)
        case "$2" in
            dir)
                [ -d "$SHIM_STORE/$3" ] || { echo "shim: no session $3" >&2; exit 2; }
                printf '%s\n' "$SHIM_STORE/$3" ;;
            list)
                for d in "$SHIM_STORE"/*/; do
                    [ -d "$d" ] || continue
                    jq -nc --arg id "$(basename "$d")" '{id: $id}'
                done | jq -s . ;;
            *) echo "shim: unsupported $*" >&2; exit 2 ;;
        esac
        exit 0 ;;
    *) echo "shim: unsupported $*" >&2; exit 2 ;;
esac
f="$SHIM_STORE/$3/$4"
# The key a case says koto can't answer for.
[ "$4" != "${SHIM_FAIL_KEY:-}" ] || { echo "shim: failing on $4" >&2; exit 2; }
case "$2" in
    add) mkdir -p "$SHIM_STORE/$3"; cat > "$f" ;;
    get) [ -f "$f" ] || exit 1; cat "$f" ;;
    exists) [ -f "$f" ] ;;
    remove) rm -f "$f" ;;
    *) echo "shim: unsupported $*" >&2; exit 2 ;;
esac
SHIM
# gh answers from three files, $GH_ANSWERS/checks, $GH_ANSWERS/head and
# $GH_ANSWERS/state (the pull request's: OPEN or MERGED), and
# refuses everything else; nothing here may reach GitHub. With a file named
# $GH_ANSWERS/silent it exits 0 on the checks and prints nothing. Each call is
# logged. The pull request is the branch's, acme/widgets#7, and a read of
# another one is refused.
#
# checks-newest.sh judges the checks with two reads of its own: the pull
# request's URL with its head, and when it was marked ready (never). The first
# answers the commit checked out rather than $GH_ANSWERS/head, so that a case
# about a head that can't be read reaches panel-scope-late.sh's own read of it.
export GH_ANSWERS="$W/gh"
mkdir -p "$GH_ANSWERS"
: > "$GH_ANSWERS/calls"
cat > "$BIN/gh" <<'SHIM'
#!/usr/bin/env bash
args="$*"
echo "$args" >> "$GH_ANSWERS/calls"
case "$args" in
    "pr checks --json "*)
        [ ! -f "$GH_ANSWERS/silent" ] || exit 0
        # With checks.err the read fails with that text.
        [ ! -f "$GH_ANSWERS/checks.err" ] || { cat "$GH_ANSWERS/checks.err" >&2; exit 1; }
        [ -f "$GH_ANSWERS/checks" ] || { echo "gh stand-in: refused: $*" >&2; exit 1; }
        [ -s "$GH_ANSWERS/checks" ] || { echo "no checks reported on the 'x' branch" >&2; exit 1; }
        cat "$GH_ANSWERS/checks"; exit 0 ;;
    "pr view --json url,headRefOid --jq "*)
        head=$(git rev-parse HEAD) || exit 1
        printf 'https://github.com/acme/widgets/pull/7\t%s\n' "$head"; exit 0 ;;
    "pr view --json headRefOid --jq .headRefOid") [ -f "$GH_ANSWERS/head" ] && { cat "$GH_ANSWERS/head"; exit 0; } ;;
    "pr view --json state --jq .state") [ -f "$GH_ANSWERS/state" ] && { cat "$GH_ANSWERS/state"; exit 0; } ;;
    "api graphql --include -f owner=acme -f name=widgets -F pr=7 "*READY_FOR_REVIEW_EVENT*" --hostname github.com")
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        echo '{"data": {"repository": {"pullRequest": {"state": "OPEN", "isDraft": false, "mergeable": "MERGEABLE", "updatedAt": "2020-01-01T00:00:00Z", "timelineItems": {"nodes": []}}}}}'
        exit 0 ;;
esac
echo "gh stand-in: refused: $*" >&2
exit 1
SHIM
chmod +x "$BIN/koto" "$BIN/gh"
export SHIM_STORE="$STORE" SHIM_FLOOR
export PATH="$BIN:$PATH"

# --- the fixture repository: greet.sh prints `Hello, <name>!`, and
# tests/greet_test.sh asserts it for World.
R="$W/repo"
T=tests/greet_test.sh
mkdir -p "$R/tests"
cd "$R" || exit 1
git init -q -b main .
cat > greet.sh <<'EOF'
#!/bin/sh
echo "Hello, $1!"
EOF
cat > "$T" <<'EOF'
#!/bin/sh
# The greeting for a name, compared as a whole line.
out=$(./greet.sh World)
[ "$out" = "Hello, World!" ] || { echo "expected Hello, World! got $out"; exit 1; }
EOF
# A test the unit's own commit leaves alone, so the panels see it unedited.
U=tests/usage_test.sh
cat > "$U" <<'EOF'
#!/bin/sh
out=$(./greet.sh Bob)
[ -n "$out" ] || { echo "expected a greeting"; exit 1; }
EOF
# A longer one the unit leaves alone too: with one line changed, git still sees
# it as the same file under another name.
P=tests/names_test.sh
{
    echo '#!/bin/sh'
    for name in Ada Bob Eve Joe Kim Lea Max Ned; do
        # shellcheck disable=SC2016  # the fixture script's own expansions
        printf '[ -n "$(./greet.sh %s)" ] || { echo "expected a greeting for %s"; exit 1; }\n' "$name" "$name"
    done
} > "$P"
chmod +x greet.sh "$T" "$U" "$P"
git add -A
git commit -q -m base
BASE=$(git rev-parse HEAD)

OUT="" RC=0
# status <session>: test-change.sh status, its output in OUT and exit in RC.
status() {
    OUT=$(bash "$TC" status "$1" 2>"$W/err")
    RC=$?
}

# start <session>: a branch off main and a session as fix_determination leaves
# it, then one commit that drops the exclamation mark from greet.sh and from
# the line its test expects.
start() {
    FIXTURE_BAD=0
    git checkout -q main
    git checkout -q -B "b-$1"
    mkdir -p "$STORE/$1"
    printf '%s\n' "$BASE" > "$STORE/$1/impl_base"
    cp "$RULES" "$STORE/$1/review_level_rules.tsv"
    printf '**Acceptance Criteria**:\n\n- [ ] greet prints without the exclamation mark\n' > "$STORE/$1/context.md"
    bash "$TC" init "$1" >"$W/out" 2>"$W/err" || fixture_bad "test-change.sh init" "$(cat "$W/out" "$W/err")"
    # shellcheck disable=SC2016  # $1 is the fixture script's own argument
    printf '#!/bin/sh\necho "Hello, $1"\n' > greet.sh
    sed -i.bak 's/Hello, World!/Hello, World/g' "$T" && rm -f "$T.bak"
    git commit -q -am "feat: drop the exclamation mark"
}

# full_round <session> <panel>: the panel's round at HEAD, planned and recorded
# by panel-scope.sh, in which every seat judges the edited test as corrects.
full_round() {
    local s="$1" p="$2"
    if ! "$PS" --plan "$p" "$s" >"$W/scope.json" 2>"$W/err"; then
        fixture_bad "$p: panel-scope.sh --plan" "$(cat "$W/err")"
        return
    fi
    fixture_eq "$p: the round is a full one" true "$(jq -r '.full and all(.decisions[]; .decision == "full")' "$W/scope.json")"
    jq --arg t "$T" '[.decisions[] | {seat, findings: [],
        test_edits: [{path: $t, judgment: "corrects", reason: "the greeting lost its mark"}]}]' \
        "$W/scope.json" > "$W/round.json"
    panel_round_runs "$s" "$p" "$W/round.json"
    "$PS" --record "$p" "$s" "$W/round.json" >"$W/out" 2>"$W/err" \
        || fixture_bad "$p: panel-scope.sh --record" "$(cat "$W/err")"
}

# spend <session>: the panel retry budget used up by three retries that
# panel-retry-budget.sh grants itself, for three, two and then one open blocking
# finding. The ledger is put back as it was, so no finding is left behind.
spend() {
    local s="$1" n left
    cp "$STORE/$s/verdict_ledger.json" "$W/ledger.kept"
    for n in 3 2 1; do
        jq --argjson n "$n" '.findings = (reduce range($n) as $i ({};
            ("000000000000000\($i)") as $id
            | .[$id] = {id: $id, panel: "scrutiny", severity: "blocking", summary: "a finding", round: 1}))' \
            "$W/ledger.kept" > "$STORE/$s/verdict_ledger.json"
        bash "$BUDGET" "$s" scrutiny >"$W/out" 2>"$W/err" \
            || fixture_bad "a retry is granted at $n open findings" "$(cat "$W/out" "$W/err")"
    done
    cp "$W/ledger.kept" "$STORE/$s/verdict_ledger.json"
    left=$(bash "$BUDGET" --remaining "$s" 2>"$W/err")
    fixture_has "the panel retry budget is spent" "remaining=0 " "$left"
}

# late_edit: the test gains a check of a second name, in a commit of its own.
late_edit() {
    cat >> "$T" <<'EOF'
[ "$(./greet.sh Ada)" = "Hello, Ada" ] || { echo "expected Hello, Ada"; exit 1; }
EOF
    git commit -q -am "test: check a second name"
}

# verified <session>: verification finished and passed at HEAD, as
# check-verification.sh records the result.
verified() {
    jq -n --arg head "$(git rev-parse HEAD)" --arg mb "$BASE" --arg t "$T" '
        {schema: "shirabe-verification-result/v1", head: $head, merge_base: $mb,
         status: "done", detail: "", finished_at: "2026-01-01T00:00:00Z",
         commands: [{id: "greet", check: "greet", argv: ["sh", $t], exit_status: 0,
                     duration_secs: 1, timed_out: false, runaway: false, not_started: false,
                     pgid: null, log: null, outcome: "passed", suites: null}]}' \
        > "$STORE/$1/verification_results.json"
}

# stands_at <session> <from> <to> [<variables>]: koto's log of the session,
# opened with <variables> (JSON), whose last move is from <from> to <to>.
stands_at() {
    local vars=${4:-}
    [ -n "$vars" ] || vars='{}'
    jq -nc --arg from "$2" --arg to "$3" --argjson vars "$vars" '
        {seq: 1, timestamp: "2026-01-01T00:00:00Z", type: "workflow_initialized", payload: {variables: $vars}},
        {seq: 2, timestamp: "2026-01-01T00:00:00Z", type: "transitioned",
         payload: {from: "qa_validation", to: $from, condition_type: "gate"}},
        {seq: 3, timestamp: "2026-01-01T00:01:00Z", type: "transitioned",
         payload: {from: $from, to: $to, condition_type: "gate"}}' \
        > "$STORE/$1/koto-$1.state.jsonl"
}

# The state every case starts from: the panels judged the edited test, once,
# in the session `judged` on the branch b-judged, and no panel retry is left.
echo "--- the judged unit"
start judged
for p in scrutiny review qa; do full_round judged "$p"; done
status judged
fixture_eq "the panels' round counts the edited test: status exits 0" 0 "$RC"
fixture_eq "status with nothing held makes no gh call" "" "$(cat "$GH_ANSWERS/calls")"
spend judged
[ "$FIXTURE_BAD" -eq 0 ] || { echo "the unit every case starts from is wrong: $OUT $(cat "$W/err")"; exit 1; }
JUDGED=$(git rev-parse HEAD)

# case_of <session>: a copy of the judged unit, its retry budget spent, under a
# name of its own, with gh refusing every call.
case_of() {
    S=$1
    FIXTURE_BAD=0
    echo "--- $S"
    git checkout -q -B "b-$S" "$JUDGED"
    cp -R "$STORE/judged" "$STORE/$S"
    rm -f "$GH_ANSWERS/checks" "$GH_ANSWERS/head" "$GH_ANSWERS/state" "$GH_ANSWERS/silent"
    : > "$GH_ANSWERS/calls"
}

# at_pass_counting [<variables>]: verification passed here at HEAD and the run
# stands at pass_counting.
at_pass_counting() {
    verified "$S"
    stands_at "$S" verification pass_counting "${1:-}"
}

# deferred: an auto run whose plan left verification to hosted CI at HEAD.
deferred() {
    jq -n --arg head "$(git rev-parse HEAD)" '{schema: "x", head: $head, resolution: "hosted-ci", reason: "twins"}' \
        > "$STORE/$S/verification_plan"
    stands_at "$S" verification_deferred pass_counting "${1:-}"
}

# at_ci: the run stands at ci_pass_counting, HEAD is the head of the pull
# request, which is open, and its one check passed.
at_ci() {
    stands_at "$S" ci_monitor ci_pass_counting
    git rev-parse HEAD > "$GH_ANSWERS/head"
    echo '[{"name":"test","bucket":"pass"}]' > "$GH_ANSWERS/checks"
    echo OPEN > "$GH_ANSWERS/state"
}

# due_everywhere [<path>]: the fixture's own question: the panels' record,
# read without the short way, has the test due for each panel.
due_everywhere() {
    local p
    for p in scrutiny review qa; do
        fixture_has "${1:-$T} is due for $p" "held: ${1:-$T} due for $p" "$OUT"
    done
}

# rejudged <path>: the panels' record as it stands after a round at HEAD in
# which every seat judged the test at that path as corrects too.
rejudged() {
    jq --arg c "$(git rev-parse HEAD)" --arg t "$1" --arg b "$(git rev-parse "HEAD:$1")" '
        .seats |= map_values(.judged_at = $c)
        | .judgments |= map_values(. + map(.item = $t | .content = $b | .judged_at = $c))' \
        "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
}

# is_open <name>: status holds and names the commands.
is_open() {
    status "$S"
    due_everywhere "${2:-$T}"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 1 ] && [[ $OUT == *"panel-scope.sh\" --late-plan $S "* ]] && [[ $OUT == *"panel-scope.sh\" --late-record $S "* ]]; then
        ok "$1: status holds (exit 1) and names the commands"
    else
        bad "$1: status holds (exit 1) and names the commands" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}

# sent_back <name> <reason>: one reader can't settle it, and the reason is said,
# so the run goes back to the panels: with the budget spent that is a late round,
# which the first line says. --late-plan asks the reader's question too, which the
# no_panel case shows.
sent_back() {
    status "$S"
    fixture_has "something is held" "held: " "$OUT"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 1 ] && [[ $OUT == "late round: "* ]] \
        && [[ $OUT == *"can't be judged in place: "*"$2"* ]] && [[ $OUT != *--late-plan* ]]; then
        ok "$1: status sends the run back to the panels (exit 1)"
    else
        bad "$1: status sends the run back to the panels (exit 1), saying [$2]" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}

# ends_here <name> <reason>: one reader can't settle it, and the way back to the
# panels is closed too, so the run ends as it did before there were late rounds.
ends_here() {
    status "$S"
    fixture_has "something is held" "held: " "$OUT"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 3 ] && [[ $OUT != *"late round: "* ]] && [[ $OUT == *"held: no way back to the panels: "* ]] \
        && [[ $OUT == *"can't be judged in place: "*"$2"* ]] && [[ $OUT != *--late-plan* ]]; then
        ok "$1: status exits 3 as before"
    else
        bad "$1: status exits 3 as before, saying [$2]" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}

# held_unread <name> <words>: status can't decide, because a read of the pull
# request failed: exit 2, which leaves the run where it stands, with a line
# naming the read and no command to run.
held_unread() {
    status "$S"
    due_everywhere
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 2 ] && [[ $OUT == *"can't be judged in place: could not decide: $2"* ]] \
        && [[ $OUT == *"held: not decided: "*"read again"* ]] && [[ $OUT != *--late-plan* ]]; then
        ok "$1: status holds undecided (exit 2) and names the read"
    else
        bad "$1: status holds undecided (exit 2), saying [$2]" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}

# plan_read: a read planned, its scope in $W/scope.json and packet in $W/packet.
plan_read() {
    "$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || fixture_bad "--late-plan" "$(cat "$W/out" "$W/err")"
    cp "$STORE/$S/late_edit_scope.json" "$W/scope.json" 2>/dev/null
}

# answer <judgment> [<reason>]: the reader's answer for every planned test.
answer() {
    jq --arg j "$1" --arg r "${2-the second name is checked too}" \
        '{run, judgments: [.items[] | {path: .item, judgment: $j, reason: $r}]}' "$W/scope.json" > "$W/answer.json"
}

# record_read: --late-record of $W/answer.json, given by the helper $READER,
# its exit in REC.
REC=0
READER=helper-1
record_read() { REC=0; "$PS" --late-record "$S" "$W/answer.json" --reader "$READER" >"$W/out" 2>"$W/err" || REC=$?; }

# judged_as <judgment>: a whole read.
judged_as() {
    plan_read
    answer "$1"
    record_read
    fixture_eq "the reader's $1 is recorded" 0 "$REC"
}

# counts <name>: status passes.
counts() {
    status "$S"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 0 ]; then ok "$1"; else bad "$1" "exit $RC: [$OUT] $(cat "$W/err")"; fi
}

# due_again <name>: status holds the test again.
due_again() {
    status "$S"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" != 0 ] && [[ $OUT == *"held: $T due for scrutiny"* ]]; then ok "$1"; else bad "$1" "exit $RC: [$OUT]"; fi
}

commit_all() { git add -- greet.sh tests; git commit -q -am "$1"; }
unrelated() { echo "$1" > "$1.md"; git add -- "$1.md"; git commit -q -m "docs: $1"; }
