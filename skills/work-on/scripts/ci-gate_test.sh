#!/usr/bin/env bash
# ci-gate_test.sh -- what ci_passing (work-on.md) and owned_ci_passing
# (execute.md) answer, for every answer of the scripts ci-gate.sh calls.
#
# Each gate runs as the template ships it, over a plugin tree that holds the
# real ci-gate.sh and a stand-in for each script it calls: a stand-in prints
# <name>.out and exits with <name>.rc from the case's fixture, and logs its
# arguments.
#
# What the called scripts themselves decide has its own suites:
# checks-newest_test.sh drives both gates over the real ones.
#
# Usage: ci-gate_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
# shellcheck source=../../../scripts/lib/koto-gates.sh
. "$REPO_ROOT/scripts/lib/koto-gates.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/ci-gate-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; return 0; }
ktg_on_exit cleanup

FIX="$T/fixture"
PLUGIN="$T/plugin"
WORK_ON="$PLUGIN/skills/work-on/scripts"
HELD="$PLUGIN/skills/execute/scripts/held"
URL=https://github.com/acme/widgets/pull/7
mkdir -p "$T/bin" "$WORK_ON" "$HELD" || exit 1

# ---------------------------------------------------------------------------
# Stand-ins
# ---------------------------------------------------------------------------

cat > "$T/stand-in" <<'STUB'
#!/usr/bin/env bash
FIX="${CI_GATE_FIXTURE:?}"
name=$(basename "$0" .sh)
[ "$name" = held-own ] && name=owned
{ printf '%s' "$name"; printf ' [%s]' "$@"; echo; } >> "$FIX/calls"
if [ "$name" = pr-checks ] && [ -f "$FIX/checks.json" ]; then
    jqf="" prev=""
    for a in "$@"; do [ "$prev" = --jq ] && jqf="$a"; prev="$a"; done
    jq -r "$jqf" "$FIX/checks.json"
fi
[ ! -f "$FIX/$name.out" ] || cat "$FIX/$name.out"
exit "$(cat "$FIX/$name.rc")"
STUB

# gh answers the pull request list and nothing else, git the branch, koto the
# two context keys the run recorded.
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    "pr list --head impl/x "*) cat "${CI_GATE_FIXTURE:?}/pr-list" ;;
    *) echo "gh stand-in: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
cat > "$T/bin/git" <<'STUB'
#!/usr/bin/env bash
[ "$*" = "rev-parse --abbrev-ref HEAD" ] || { echo "git stand-in: unexpected call: $*" >&2; exit 1; }
echo impl/x
STUB
cat > "$T/bin/koto" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    "context get execute-x repos") f=repos ;;
    "context get execute-x settled_branch") f=settled_branch ;;
    *) echo "koto stand-in: unexpected call: $*" >&2; exit 1 ;;
esac
[ -s "${CI_GATE_FIXTURE:?}/$f" ] || exit 1
cat "$CI_GATE_FIXTURE/$f"
STUB
chmod +x "$T/stand-in" "$T/bin/gh" "$T/bin/git" "$T/bin/koto" || exit 1
[ "$(PATH="$T/bin:$PATH" command -v gh)" = "$T/bin/gh" ] || { echo "the gh stand-in is not in place" >&2; exit 1; }

# fixture: a pull request whose checks aren't green, by every script's answer,
# over a complete plugin tree.
fixture() {
    rm -rf "$FIX" && mkdir -p "$FIX" || exit 1
    local s
    cp "$SCRIPT_DIR/ci-gate.sh" "$WORK_ON/ci-gate.sh" || exit 1
    for s in pr-checks ci-relevant ci-cancel-after-merge ci-none-declared; do
        cp "$T/stand-in" "$WORK_ON/$s.sh" || exit 1
        echo 1 > "$FIX/$s.rc"
    done
    cp "$T/stand-in" "$HELD/held-own.sh" || exit 1
    echo 0 > "$FIX/owned.rc"; echo "$URL" > "$FIX/owned.out"
    echo 0 > "$FIX/pr-checks.rc"; checks '[{"bucket":"pending","state":"IN_PROGRESS"}]'
    echo 7 > "$FIX/pr-list"
    echo acme/widgets > "$FIX/repos"; echo impl/x > "$FIX/settled_branch"
    : > "$FIX/calls"
}
checks() { printf '%s\n' "$1" > "$FIX/checks.json"; }
# answers <script> <exit code> [<text>]
answers() { echo "$2" > "$FIX/$1.rc"; if [ $# -ge 3 ]; then printf '%s\n' "$3" > "$FIX/$1.out"; fi; }

GREEN='[{"bucket":"pass","state":"SUCCESS"},{"bucket":"skipping","state":"SKIPPED"}]'
STUCK='[{"bucket":"pass","state":"SUCCESS"},{"bucket":"unreadable","state":"UNSETTLED"}]'
STUCK_LINE="ci-relevant: stuck"

# ---------------------------------------------------------------------------
# Running a gate
# ---------------------------------------------------------------------------

gate_of() { case "$1" in work-on) echo ci_passing ;; execute) echo owned_ci_passing ;; esac; }
for s in work-on execute; do
    koto_unquote_scalar "$(koto_gate_command "$REPO_ROOT/skills/$s/koto-templates/$s.md" "$(gate_of "$s")")" > "$T/$s.txt"
    [ -s "$T/$s.txt" ] || { echo "FAIL: no command for $s" >&2; exit 1; }
done

# run <skill>: sets GOT, SAID (stdout) and ERR.
CI_WAIT_VALUE=""
run() {
    # Patterns in variables: bash 3.2 misreads a quoted one that holds a brace.
    local cmd root='{{PLUGIN_ROOT}}' name='{{SESSION_NAME}}' wait='{{CI_WAIT}}' slug='{{PLAN_SLUG}}'
    cmd=$(cat "$T/$1.txt")
    cmd=${cmd//"$root"/$PLUGIN}; cmd=${cmd//"$name"/sess}; cmd=${cmd//"$wait"/$CI_WAIT_VALUE}; cmd=${cmd//"$slug"/x}
    case "$cmd" in *'{{'*) echo "FAIL: $1 wasn't filled in: $cmd" >&2; exit 1 ;; esac
    SAID=$(cd "$T" && env PATH="$T/bin:$PATH" CI_GATE_FIXTURE="$FIX" sh -c "$cmd" 2>"$T/err")
    GOT=$?
    ERR=$(cat "$T/err")
}
# row <label> <skill> <answer>: the gate's exit code for one case.
row() {
    : > "$FIX/calls"
    run "$2"
    if [ "$GOT" = "$3" ]; then pass "$2: $1: $3"
    else fail "$2: $1: the gate exited $GOT, not $3: $ERR"; fi
}
says() { case "$ERR" in *"$2"*) pass "$1" ;; *) fail "$1: stderr lacks [$2]: $ERR" ;; esac; }
called() { if grep -qxF -- "$2" "$FIX/calls"; then pass "$1"; else fail "$1: no call [$2] in: $(cat "$FIX/calls")"; fi; }
# fallbacks_get <label> <arguments>: both fallbacks ran, in order, with these.
fallbacks_get() {
    if [ "$(grep '^ci-[cn]' "$FIX/calls")" = "ci-cancel-after-merge $2
ci-none-declared $2" ]; then pass "$1"
    else fail "$1: $(cat "$FIX/calls")"; fi
}

# ---------------------------------------------------------------------------
# /work-on: the relevant checks first
# ---------------------------------------------------------------------------

fixture; answers ci-relevant 0
row "every relevant check passed" work-on 0
called "work-on: ci-relevant.sh gets the session, the wait and the pull request" "ci-relevant [--session] [sess] [--ci-wait] [] [7]"
CI_WAIT_VALUE=all
run work-on
called "work-on: --ci-wait=all reaches ci-relevant.sh" "ci-relevant [--session] [sess] [--ci-wait] [all] [7]"
CI_WAIT_VALUE=""

fixture
row "a relevant check hasn't passed" work-on 1
fallbacks_get "work-on: the fallbacks get the session" "[sess]"
fixture; checks "$GREEN"
row "a relevant check hasn't passed and the whole list is green: only the relevant ones count" work-on 1
fixture; answers ci-relevant 1 "$STUCK_LINE"
row "waiting can't settle a relevant check" work-on 4
fixture; answers ci-relevant 1 "$STUCK_LINE
more"
row "more than the line" work-on 1

for code in 2 3; do
    why="the filter is off"; [ "$code" = 3 ] || why="the relevant set can't be read"
    fixture; answers ci-relevant "$code"; checks "$GREEN"
    row "$why and every check passed" work-on 0
    if grep -qF "pr-checks [7] [--json] [bucket,state] " "$FIX/calls"; then pass "work-on: $why: every check of the pull request is read"
    else fail "work-on: $why: $(cat "$FIX/calls")"; fi
    fixture; answers ci-relevant "$code"
    row "$why and a check is pending" work-on 1
    fixture; answers ci-relevant "$code"; checks "$STUCK"
    row "$why and waiting can't settle a check" work-on 4
    fixture; answers ci-relevant "$code"; checks '[]'
    row "$why and there is no check" work-on 1
done
fixture; answers ci-relevant 3; checks "$GREEN"; : > "$FIX/pr-list"
row "no open pull request on the branch: the readers look it up" work-on 0
called "work-on: ci-relevant.sh gets no pull request then" "ci-relevant [--session] [sess] [--ci-wait] []"

# ---------------------------------------------------------------------------
# /execute: every check of the pull request the run owns
# ---------------------------------------------------------------------------

fixture; checks "$GREEN"
row "every check passed" execute 0
called "execute: held-own.sh gets the recorded repository and branch, and the run" \
    "owned [--repo] [acme/widgets] [--head] [impl/x] [--state] [open-else-merged] [--session] [execute-x]"
if grep -qF "pr-checks [$URL] " "$FIX/calls"; then pass "execute: the checks are read of the pull request held-own.sh named"
else fail "execute: $(cat "$FIX/calls")"; fi
fixture
row "a check is pending" execute 1
fallbacks_get "execute: the fallbacks get --owned and the same lookup" \
    "[execute-x] [--owned] [--repo] [acme/widgets] [--head] [impl/x] [--state] [open-else-merged] [--session] [execute-x]"
fixture; checks "$STUCK"
row "waiting can't settle a check" execute 4
fixture; checks '[]'
row "there is no check" execute 1

fixture; checks "$GREEN"; answers owned 0; : > "$FIX/owned.out"
row "the run has no pull request" execute 1
if grep -q '^pr-checks' "$FIX/calls"; then fail "execute: checks were read without a pull request: $(cat "$FIX/calls")"
else pass "execute: without a pull request no checks are read"; fi
fixture; checks "$GREEN"; answers owned 2; rm -f "$FIX/owned.out"
row "the lookup failed" execute 1
# held-own.sh's exit 5: it can't tell the pull request is the run's own.
fixture; checks "$GREEN"; answers owned 5; rm -f "$FIX/owned.out"
row "a pull request that may not be the run's own" execute 1
for key in repos settled_branch; do
    fixture; checks "$GREEN"; : > "$FIX/$key"; answers owned 2; rm -f "$FIX/owned.out"
    row "nothing recorded as $key" execute 1
    if [ -s "$FIX/calls" ]; then fail "execute: nothing recorded as $key, and something was read: $(cat "$FIX/calls")"
    else pass "execute: nothing recorded as $key: nothing is read"; fi
done

# ---------------------------------------------------------------------------
# Both: the read's own failures, and the fallbacks
# ---------------------------------------------------------------------------

for s in work-on execute; do
    # /work-on reads every check only when the filter is off.
    all_checks() { fixture; answers ci-relevant 3; }
    all_checks; answers pr-checks 1; rm -f "$FIX/checks.json"
    row "the check read fails and prints nothing" "$s" 1
    all_checks; checks '[{"bucket":"cancel","state":"CANCELLED"},{"bucket":"unreadable","state":"UNSETTLED"}]'
    row "a check that can't be settled beside a cancelled one" "$s" 1
    all_checks; checks '[{"bucket":"fail","state":"FAILURE"},{"bucket":"unreadable","state":"UNSETTLED"}]'
    row "a check that can't be settled beside a failed one" "$s" 1

    fixture; answers ci-cancel-after-merge 0
    row "ci-cancel-after-merge.sh says green" "$s" 0
    if grep -q '^ci-none-declared' "$FIX/calls"; then fail "$s: ci-none-declared.sh ran after a green answer"
    else pass "$s: ci-none-declared.sh doesn't run after a green answer"; fi
    fixture; answers ci-none-declared 0
    row "ci-none-declared.sh says green" "$s" 0
    all_checks; checks "$STUCK"; answers ci-none-declared 0
    row "a fallback's green counts over a check waiting can't settle" "$s" 0

    # A read that fails, or a fallback that ends in a code it doesn't document.
    all_checks; checks "$GREEN"; answers pr-checks 1
    row "the check read prints a green list and fails" "$s" 1
    fixture; answers ci-cancel-after-merge 7; answers ci-none-declared 0
    row "a fallback ends in a code it doesn't document" "$s" 1
    says "$s: the message names the fallback and its code" "ci-cancel-after-merge.sh ended with exit 7"

    # Nothing on stdout, whatever the answer.
    all_checks; checks "$STUCK"; answers ci-cancel-after-merge 1; run "$s"
    if [ -z "$SAID" ]; then pass "$s: nothing on stdout"; else fail "$s: stdout has [$SAID]"; fi

    for missing in ci-gate pr-checks ci-cancel-after-merge ci-none-declared; do
        all_checks; checks "$GREEN"; rm -f "$WORK_ON/$missing.sh"; run "$s"
        if [ "$GOT" = 1 ]; then pass "$s: $missing.sh is missing: 1"; else fail "$s: $missing.sh is missing: exit $GOT: $ERR"; fi
    done
done
fixture; checks "$GREEN"; rm -f "$HELD/held-own.sh"; run execute
if [ "$GOT" = 1 ]; then pass "execute: held-own.sh is missing: 1"; else fail "execute: held-own.sh is missing: exit $GOT: $ERR"; fi

# The relevant set's script ends in a code it doesn't document, or is missing:
# the gate waits and says which.
fixture; checks "$GREEN"; answers ci-relevant 9
row "ci-relevant.sh ends in a code it doesn't document" work-on 1
says "work-on: the message names ci-relevant.sh and its code" "ci-relevant.sh ended with exit 9"
fixture; checks "$GREEN"; rm -f "$WORK_ON/ci-relevant.sh"
row "ci-relevant.sh is missing" work-on 1
says "work-on: the message names the missing script" "ci-relevant.sh is missing"

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

# refused <label> <text on stderr> <argument>...: exit 1 over a green pull
# request, with no script called.
refused() {
    local label="$1" text="$2" rc
    shift 2
    fixture; answers ci-relevant 0; checks "$GREEN"
    (cd "$T" && env PATH="$T/bin:$PATH" CI_GATE_FIXTURE="$FIX" "$WORK_ON/ci-gate.sh" "$@") >/dev/null 2>"$T/err"
    rc=$?
    ERR=$(cat "$T/err")
    if [ "$rc" = 1 ] && [ ! -s "$FIX/calls" ]; then pass "$label: 1, and nothing is read"
    else fail "$label: exit $rc, calls [$(cat "$FIX/calls")]: $ERR"; fi
    says "$label: the message says so" "$text"
}
OWNED=(--owned --repo acme/widgets --head impl/x --state open-else-merged --session execute-x)
refused "no argument" "the first argument is the koto session"
refused "an empty session" "the first argument is the koto session" "" --ci-wait ""
refused "an option in place of the session" "the first argument is the koto session" --ci-wait ""
refused "neither mode" "one of --ci-wait and --owned is required" sess
refused "an unknown option" "unknown argument [--every]" sess --ci-wait "" --every
refused "an unknown option after --owned" "unknown argument [--ci]" sess "${OWNED[@]}" --ci
refused "--ci-wait without a value" "--ci-wait needs a value" sess --ci-wait
refused "both modes" "not with --owned" sess "${OWNED[@]}" --ci-wait ""
refused "both modes, the other way round" "not with --ci-wait" sess --ci-wait "" "${OWNED[@]}"
refused "--repo without --owned" "--repo comes after --owned" sess --repo acme/widgets
refused "--repo twice" "--repo is given twice" sess "${OWNED[@]}" --repo acme/other
for opt in repo head state session; do
    rest=()
    for ((i = 1; i < ${#OWNED[@]}; i += 2)); do
        [ "${OWNED[$i]}" = "--$opt" ] || rest+=("${OWNED[$i]}" "${OWNED[$((i + 1))]}")
    done
    refused "--$opt left out" "--owned needs --repo, --head, --state and --session" sess --owned "${rest[@]}"
    refused "--$opt empty" "--$opt needs a value" sess --owned "${rest[@]}" "--$opt" ""
    refused "--$opt without a value" "--$opt needs a value" sess --owned "${rest[@]}" "--$opt"
done

echo
echo "ci-gate_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
