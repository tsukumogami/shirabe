#!/usr/bin/env bash
# entry-scripts_test.sh -- do the entry scripts under scripts/ci/ do what the
# inline workflow steps they stand for do?
#
# Each case runs in a scratch git repository with stand-ins for `shirabe` and
# `koto` ahead of PATH. The stand-ins write each call to a log and fail on a
# file that holds the word INVALID (shirabe) or BROKEN (koto), so a case can
# read what a script ran and make one input fail.
#
# Fixtures (they need no workflow file):
#   diff-base.sh               BASE_SHA, a merge commit's first parent, and
#                              no base
#   validate-changed-docs.sh   nothing changed; a changed file; an invalid
#                              one; a fixture path left out
#   validate-changed-plans.sh  nothing changed; a changed PLAN; one invalid
#                              PLAN beside a valid one
#   compile-templates.sh       every template compiles; one of three fails
#   execute-suites.sh          stops at the first suite that fails
#
# Comparisons (they need mikefarah yq v4 to read the workflow, and are
# skipped without it): the inline step is taken from the workflow file as it
# stands, its `${{ }}` expressions replaced by the values the case uses, and
# run by `bash -eo pipefail`, the shell a hosted step runs under, on the same
# repository as the script. The two must end with the same exit status and
# have made the same calls. A step a later change removes from its workflow
# is reported as gone and compared with nothing.
#
# Usage: scripts/ci/entry-scripts_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)
WORKFLOWS="$ROOT/.github/workflows"

command -v git >/dev/null 2>&1 || { echo "entry-scripts_test: git is not on PATH" >&2; exit 2; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/entry-scripts-test.XXXXXX") || exit 2
T=$(CDPATH='' cd "$T" && pwd -P) || exit 2
trap 'rm -rf "$T"' EXIT

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE BASE_SHA REPO_VISIBILITY CUSTOM_STATUSES SHIRABE_BIN TSUKU_HOME
export HOME="$T/home"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
mkdir -p "$HOME" "$T/bin"

# The stand-ins. Each appends its arguments to $CALLS, one call a line.
export CALLS="$T/calls"
cat > "$T/bin/shirabe" <<'EOF'
#!/bin/sh
printf 'shirabe %s\n' "$*" >> "$CALLS"
for a in "$@"; do
    if [ -f "$a" ] && grep -q INVALID "$a"; then exit 2; fi
done
exit 0
EOF
cat > "$T/bin/koto" <<'EOF'
#!/bin/sh
printf 'koto %s\n' "$*" >> "$CALLS"
for a in "$@"; do
    if [ -f "$a" ] && grep -q BROKEN "$a"; then exit 1; fi
done
exit 0
EOF
chmod +x "$T/bin/shirabe" "$T/bin/koto"
PATH="$T/bin:$PATH"

HAVE_YQ=0
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) HAVE_YQ=1 ;;
    *) echo "SKIP: mikefarah yq v4 not on PATH -- the comparisons with the inline steps are not made" ;;
esac

q() { git -C "$REPO" "$@" >/dev/null 2>&1 || { echo "entry-scripts_test: git $* failed in $REPO" >&2; exit 2; }; }

# new_repo <name>: a repository with one commit, the base. Sets REPO and BASE.
new_repo() {
    REPO="$T/$1"
    mkdir -p "$REPO/docs/plans" "$REPO/skills/a/koto-templates" "$REPO/skills/b/koto-templates"
    git init -q -b main "$REPO" || exit 2
    echo "a guide" > "$REPO/docs/guide.md"
    echo "plan one" > "$REPO/docs/plans/PLAN-one.md"
    echo "template a" > "$REPO/skills/a/koto-templates/a.md"
    echo "template b" > "$REPO/skills/b/koto-templates/b.md"
    echo "template c" > "$REPO/skills/b/koto-templates/c.md"
    echo "a diagram" > "$REPO/skills/b/koto-templates/c.mermaid.md"
    q add -A
    q commit -m base
    BASE=$(git -C "$REPO" rev-parse HEAD)
}
# change <message>: commits what the case wrote.
change() { q add -A; q commit -m "$1"; }

# run_script <script> [arguments]: runs the entry script in $REPO with
# BASE_SHA naming the base; leaves RC and LOG (the stand-ins' calls).
run_script() {
    local script=$1
    shift
    : > "$CALLS"
    RC=0
    (cd "$REPO" && BASE_SHA=$BASE "$SCRIPT_DIR/$script" "$@") > "$T/out" 2>&1 || RC=$?
    LOG=$(cat "$CALLS")
}

# inline_step <workflow> <job> <step name>: prints the `run` text of that
# step, its expressions replaced by this case's values; nothing when the
# workflow has no such step.
inline_step() {
    JOB=$2 STEP=$3 yq -r '.jobs[strenv(JOB)].steps[] | select(.name == strenv(STEP)) | .run' "$WORKFLOWS/$1" 2>/dev/null \
        | sed -e "s/\${{ github.event.pull_request.base.sha }}/$BASE/g" \
              -e "s/\${{ github.event.pull_request.head.sha }}/HEAD/g" \
              -e 's/\${{ github.repository_visibility }}/public/g'
}

# compare <label> <script> <workflow> <job> <step name>: the script and the
# inline step on the same repository: the same exit status and the same
# calls.
compare() {
    local label=$1 script=$2 text inline_rc=0 inline_log
    [ "$HAVE_YQ" -eq 1 ] || return 0
    text=$(inline_step "$3" "$4" "$5")
    if [ -z "$text" ] || [ "$text" = null ]; then
        echo "NOTE: $3 no longer has the step \"$5\"; $script is compared with nothing"
        return 0
    fi
    : > "$CALLS"
    (cd "$REPO" && bash -eo pipefail -c "$text") > "$T/inline-out" 2>&1 || inline_rc=$?
    inline_log=$(cat "$CALLS")
    run_script "$script"
    if [ "$RC" -eq "$inline_rc" ] && [ "$LOG" = "$inline_log" ]; then
        pass "$label: $script and the inline step \"$5\" of $3 both exit $RC after the same calls"
    else
        fail "$label: $script exits $RC, the inline step \"$5\" of $3 exits $inline_rc; calls [$LOG] against [$inline_log]"
    fi
}

echo "--- diff-base.sh"
new_repo base
OUT=$(cd "$REPO" && BASE_SHA=$BASE "$SCRIPT_DIR/diff-base.sh" 2>&1)
if [ "$OUT" = "$BASE" ]; then pass "BASE_SHA names the base"
else fail "BASE_SHA: [$OUT]"; fi
RC=0
OUT=$(cd "$REPO" && "$SCRIPT_DIR/diff-base.sh" 2>&1) || RC=$?
if [ "$RC" -eq 2 ]; then pass "no BASE_SHA and no merge commit: exits 2"
else fail "no base: rc $RC [$OUT]"; fi
q checkout -q -b topic
echo "more" >> "$REPO/docs/guide.md"
change "topic"
q checkout -q main
echo "main moved" > "$REPO/other.txt"
change "main"
MAIN=$(git -C "$REPO" rev-parse HEAD)
q merge --no-ff -m "merge" topic
OUT=$(cd "$REPO" && "$SCRIPT_DIR/diff-base.sh" 2>&1)
if [ "$OUT" = "$MAIN" ]; then pass "on a merge commit the base is its first parent, the base branch's head"
else fail "merge commit: [$OUT], want $MAIN"; fi
RC=0
OUT=$(cd "$REPO" && BASE_SHA=no-such-commit "$SCRIPT_DIR/diff-base.sh" 2>&1) || RC=$?
if [ "$RC" -eq 2 ]; then pass "a BASE_SHA that names no commit: exits 2"
else fail "a bad BASE_SHA: rc $RC [$OUT]"; fi

echo "--- validate-changed-docs.sh"
DOCS_STEP="Validate changed docs"
new_repo docs-none
run_script validate-changed-docs.sh
if [ "$RC" -eq 0 ] && [ -z "$LOG" ] && grep -q 'No doc files changed' "$T/out"; then
    pass "no file changed: exits 0, says so, and runs no validator"
else fail "no file changed: rc $RC calls [$LOG] [$(cat "$T/out")]"; fi
compare "no file changed" validate-changed-docs.sh validate-docs.yml validate-docs "$DOCS_STEP"
new_repo docs-valid
echo "more" >> "$REPO/docs/guide.md"
mkdir -p "$REPO/skills/a/evals/fixtures"
echo "INVALID" > "$REPO/skills/a/evals/fixtures/DESIGN-x.md"
change "a doc and a fixture"
run_script validate-changed-docs.sh
if [ "$RC" -eq 0 ] && [ "$LOG" = "shirabe validate --visibility=public docs/guide.md" ]; then
    pass "a changed file is validated, and a fixture path is left out"
else fail "a changed file: rc $RC calls [$LOG]"; fi
compare "a changed file" validate-changed-docs.sh validate-docs.yml validate-docs "$DOCS_STEP"
new_repo docs-invalid
echo "INVALID" >> "$REPO/docs/guide.md"
echo "fine" > "$REPO/docs/other.md"
change "an invalid doc"
run_script validate-changed-docs.sh
if [ "$RC" -eq 2 ]; then pass "shirabe validate failing on one changed file: exits with its status, 2"
else fail "an invalid file: rc $RC calls [$LOG]"; fi
compare "an invalid file" validate-changed-docs.sh validate-docs.yml validate-docs "$DOCS_STEP"

echo "--- validate-changed-plans.sh"
PLANS_STEP="Validate changed PLAN docs"
new_repo plans-none
echo "more" >> "$REPO/docs/guide.md"
change "no plan"
run_script validate-changed-plans.sh
if [ "$RC" -eq 0 ] && [ -z "$LOG" ]; then pass "no PLAN changed: exits 0 and runs no validator"
else fail "no PLAN changed: rc $RC calls [$LOG]"; fi
compare "no PLAN changed" validate-changed-plans.sh check-plan-docs.yml validate-plan-docs "$PLANS_STEP"
new_repo plans-valid
echo "more" >> "$REPO/docs/plans/PLAN-one.md"
change "a plan"
run_script validate-changed-plans.sh
WANT="shirabe validate docs/plans/PLAN-one.md --visibility=public
shirabe validate --lifecycle-chain docs/plans/PLAN-one.md --visibility=public"
if [ "$RC" -eq 0 ] && [ "$LOG" = "$WANT" ]; then pass "a changed PLAN gets both checks"
else fail "a changed PLAN: rc $RC calls [$LOG]"; fi
compare "a changed PLAN" validate-changed-plans.sh check-plan-docs.yml validate-plan-docs "$PLANS_STEP"
new_repo plans-invalid
echo "INVALID" >> "$REPO/docs/plans/PLAN-one.md"
echo "plan two" > "$REPO/docs/plans/PLAN-two.md"
change "an invalid plan and a valid one"
run_script validate-changed-plans.sh
if [ "$RC" -eq 1 ] && [ "$(grep -c 'PLAN-two.md' <<<"$LOG")" -eq 2 ]; then
    pass "shirabe validate failing on one changed PLAN: exits 1, and the other PLAN is still checked"
else fail "an invalid PLAN: rc $RC calls [$LOG]"; fi
compare "an invalid PLAN" validate-changed-plans.sh check-plan-docs.yml validate-plan-docs "$PLANS_STEP"

echo "--- compile-templates.sh"
TEMPLATES_STEP="Validate all koto templates"
new_repo templates-ok
run_script compile-templates.sh
if [ "$RC" -eq 0 ] && [ "$(grep -c '^koto template compile ' <<<"$LOG")" -eq 3 ] && ! grep -q 'mermaid' <<<"$LOG"; then
    pass "every template compiles: exits 0, three compiled, the diagram left out"
else fail "every template compiles: rc $RC calls [$LOG]"; fi
compare "every template compiles" compile-templates.sh validate-templates.yml validate-templates "$TEMPLATES_STEP"
new_repo templates-broken
echo "BROKEN" >> "$REPO/skills/a/koto-templates/a.md"
change "a broken template"
run_script compile-templates.sh
if [ "$RC" -ne 0 ] && [ "$(grep -c '^koto template compile ' <<<"$LOG")" -eq 3 ] && grep -q 'FAILED' "$T/out"; then
    pass "one template of three fails to compile: exits $RC, and the other two are still compiled"
else fail "a broken template: rc $RC calls [$LOG]"; fi
compare "one template fails" compile-templates.sh validate-templates.yml validate-templates "$TEMPLATES_STEP"

echo "--- execute-suites.sh"
LISTED=$("$SCRIPT_DIR/execute-suites.sh" --list)
MISSING=""
while IFS= read -r SUITE; do
    [ -f "$ROOT/$SUITE" ] || MISSING="$MISSING $SUITE"
done <<EOF
$LISTED
EOF
if [ -n "$LISTED" ] && [ -z "$MISSING" ]; then pass "every suite the script lists is a file of the repository"
else fail "listed suites that are not files:$MISSING"; fi
# Stand-in suites at the listed paths: the third fails with 7.
REPO="$T/suites"
N=0
while IFS= read -r SUITE; do
    N=$((N + 1))
    mkdir -p "$REPO/$(dirname "$SUITE")"
    # shellcheck disable=SC2016 # $CALLS is the stand-in's to expand
    if [ "$N" -eq 3 ]; then
        printf 'echo "%s" >> "$CALLS"\nexit 7\n' "$SUITE" > "$REPO/$SUITE"
    else
        printf 'echo "%s" >> "$CALLS"\n' "$SUITE" > "$REPO/$SUITE"
    fi
done <<EOF
$LISTED
EOF
: > "$CALLS"
RC=0
(cd "$REPO" && "$SCRIPT_DIR/execute-suites.sh") > "$T/out" 2>&1 || RC=$?
if [ "$RC" -eq 7 ] && [ "$(cat "$CALLS")" = "$(printf '%s\n' "$LISTED" | sed -n '1,3p')" ]; then
    pass "a failing suite stops the run with its status, and no later suite starts"
else fail "a failing suite: rc $RC, ran [$(cat "$CALLS")]"; fi
RC=0
"$SCRIPT_DIR/execute-suites.sh" --no-such-option >/dev/null 2>&1 || RC=$?
if [ "$RC" -eq 2 ]; then pass "an unknown argument: exits 2"
else fail "an unknown argument: rc $RC"; fi
# The comparison: the suites the Linux steps of the hosted job start with
# `bash`, in the order of the steps.
if [ "$HAVE_YQ" -eq 1 ]; then
    HOSTED=$(LINUX="runner.os == 'Linux'" yq -r '.jobs["test-execute-scripts"].steps[] | select(.if == strenv(LINUX)) | .run' \
        "$WORKFLOWS/check-execute-scripts.yml" 2>/dev/null | sed -n 's/^bash //p')
    if [ -z "$HOSTED" ]; then
        echo "NOTE: check-execute-scripts.yml no longer has Linux steps that start a suite with bash; execute-suites.sh is compared with nothing"
    elif [ "$HOSTED" = "$LISTED" ]; then
        pass "execute-suites.sh lists the suites the Linux steps of check-execute-scripts.yml start, in the same order ($(printf '%s\n' "$LISTED" | grep -c .))"
    else
        fail "execute-suites.sh and the Linux steps of check-execute-scripts.yml differ: $(diff <(printf '%s\n' "$HOSTED") <(printf '%s\n' "$LISTED") | sed -n '1,10p')"
    fi
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
