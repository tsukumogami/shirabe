#!/usr/bin/env bash
# late-test-edit_test.sh -- a test edited after the review panels judged it,
# read by test-change.sh status at the counting gates.
#
# Each case builds a throwaway repository and a session in a koto stand-in.
# The panels' rounds are planned and recorded by the real panel-scope.sh, so
# the record status reads is the one a run leaves. Every fixture is asserted
# before the case's own question is asked: when a fixture is wrong the case
# reports that and stops, so a failure of the question itself always means
# what it says.
#
# Covers:
#   spent budget + due edit
#              every panel judged the edited test, the three panel retries are
#              spent, the test is edited again and committed, verification
#              passed at that commit and the run stands at pass_counting:
#              status holds (exit 1) and doesn't end the run (exit 3)
#
# Usage: bash skills/work-on/scripts/late-test-edit_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# The guard clears every KOTO_SESSION_* variable. These two choose a cloud
# store, so they are cleared here by name as well.
unset KOTO_SESSION_BACKEND KOTO_SESSION_CLOUD_BUCKET

HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$HERE/../../.." && pwd)
TC="$HERE/test-change.sh"
PS="$HERE/panel-scope.sh"
BUDGET="$HERE/panel-retry-budget.sh"
RULES="$HERE/../references/review-level-rules.tsv"
command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"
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
case "$2" in
    add) mkdir -p "$SHIM_STORE/$3"; cat > "$f" ;;
    get) [ -f "$f" ] || exit 1; cat "$f" ;;
    exists) [ -f "$f" ] ;;
    remove) rm -f "$f" ;;
    *) echo "shim: unsupported $*" >&2; exit 2 ;;
esac
SHIM
# gh fails every call: nothing here may reach GitHub.
printf '#!/usr/bin/env bash\necho "gh stand-in: refused: $*" >&2\nexit 1\n' > "$BIN/gh"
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
chmod +x greet.sh "$T"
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

# spend <session>: the panel retry budget used up, as panel-retry-budget.sh
# records three granted retries.
spend() { printf 'scrutiny 3\nscrutiny 2\nscrutiny 1\n' > "$STORE/$1/panel_retries"; }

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

# stands_at <session> <from> <to>: koto's log of the session, whose last move
# is from <from> to <to>.
stands_at() {
    jq -nc --arg from "$2" --arg to "$3" '
        {seq: 1, timestamp: "2026-01-01T00:00:00Z", type: "transitioned",
         payload: {from: "qa_validation", to: $from, condition_type: "gate"}},
        {seq: 2, timestamp: "2026-01-01T00:01:00Z", type: "transitioned",
         payload: {from: $from, to: $to, condition_type: "gate"}}' \
        > "$STORE/$1/koto-$1.state.jsonl"
}

# --- spent budget + due edit ----------------------------------------------------
# With no retry left the panels can't run again, but one judgment of the late
# edit would still clear it, so the run must not end here.
echo "--- spent budget + due edit"
S=spent_due
start "$S"
for p in scrutiny review qa; do
    full_round "$S" "$p"
done
status "$S"
fixture_eq "the panels' round counts the edited test: status exits 0" 0 "$RC"
spend "$S"
LEFT=$(bash "$BUDGET" --remaining "$S" 2>"$W/err")
fixture_has "three retries are spent" "remaining=0 used=3 " "$LEFT"
late_edit
verified "$S"
stands_at "$S" verification pass_counting
fixture_eq "the late edit is committed" "" "$(git status --porcelain)"
fixture_eq "the late edit changes the test alone" "$T" "$(git diff --name-only HEAD~1 HEAD)"
status "$S"
for p in scrutiny review qa; do
    fixture_has "status names the test as due for $p" "held: $T due for $p" "$OUT"
done
if [ "$FIXTURE_BAD" -ne 0 ]; then
    echo "     the fixture is wrong, so whether the run ends was not asked (status exited $RC: $(cat "$W/err"))"
elif [ "$RC" = 1 ]; then
    ok "spent budget + due edit: status holds (exit 1) and doesn't end the run"
elif [ "$RC" = 3 ]; then
    bad "spent budget + due edit: status holds (exit 1) and doesn't end the run" \
        "status exited 3, which ends the run: the panel retry budget is spent and the late edit is still due [$OUT]"
else
    bad "spent budget + due edit: status holds (exit 1) and doesn't end the run" \
        "status exited $RC, neither held nor ended: [$OUT] $(cat "$W/err")"
fi

echo
echo "late-test-edit: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
