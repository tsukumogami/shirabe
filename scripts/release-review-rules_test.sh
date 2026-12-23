#!/usr/bin/env bash
# release-review-rules_test.sh -- test harness for scripts/release-review-rules.sh.
#
# Each case builds a throwaway git repository holding review-level.sh, the
# libraries it loads and this tree's shipped rules, with a tag v1.0.0 whose
# shipped file still carries two engine lines and the step-agent-handoff
# template line, then commits a local rules file at HEAD and runs the check:
#
#   a local file holding every line the tag had      -> exit 0, the count line
#   no local file at HEAD                            -> exit 1
#   a local file present only uncommitted            -> exit 1
#   a committed file the working tree has emptied    -> exit 0 (HEAD is read)
#   no `rule full class:engine`                      -> exit 1
#   a file missing an engine line the tag had        -> exit 1, the line named
#   a file missing the step-agent-handoff line       -> exit 1, the line named
#   a file rules --check refuses                     -> exit 1
#   no RELEASE_LAST_TAG                              -> no line compared
#   a RELEASE_LAST_TAG that isn't vX.Y.Z, two args   -> exit 2
#   a RELEASE_LAST_TAG that isn't a tag              -> exit 1
#   the repository's own files                       -> exit 0, the count line
#
# Usage: bash scripts/release-review-rules_test.sh
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$SCRIPT_DIR/.." && pwd)
CHECK="$SCRIPT_DIR/release-review-rules.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/release-review-rules-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P) || exit 1
cleanup() { case "${T:-}" in */release-review-rules-test.*) rm -rf "$T" ;; esac; return 0; }
ktg_on_exit cleanup

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export GIT_CONFIG_NOSYSTEM=1 HOME="$T/home"
mkdir -p "$HOME"
unset RELEASE_LAST_TAG

SHIPPED=skills/work-on/references/review-level-rules.tsv
LOCAL=.claude/shirabe-extensions/review-level-rules.tsv
TAB=$(printf '\t')
ENGINE_A="class${TAB}engine${TAB}scripts/a.sh"
ENGINE_B="class${TAB}engine${TAB}scripts/b.sh"
HANDOFF="class${TAB}template${TAB}skills/execute/references/step-agent-handoff.md"
RULE="rule${TAB}full${TAB}class:engine"

gitc() { git -C "$T/root" -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }

# fixture: a repository whose tag v1.0.0 has the engine lines in the shipped
# file, and whose next commit moves them out, leaving this tree's shipped file.
fixture() {
    rm -rf "${T:?}/root"
    mkdir -p "$T/root/skills/work-on/scripts" "$T/root/skills/work-on/references" \
        "$T/root/scripts/lib" "$T/root/.claude/shirabe-extensions" || exit 1
    cp "$SRC/skills/work-on/scripts/review-level.sh" "$T/root/skills/work-on/scripts/" || exit 1
    cp "$SRC/scripts/lib/test-classify.sh" "$SRC/scripts/lib/default-merge.sh" "$SRC/scripts/lib/session-name.sh" "$T/root/scripts/lib/" || exit 1
    {
        cat "$SRC/$SHIPPED"
        printf '%s\n' "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE"
    } >"$T/root/$SHIPPED"
    gitc init -q -b main . >/dev/null 2>&1 || exit 1
    gitc add -A && gitc commit -q -m tagged && gitc tag v1.0.0 || exit 1
    cp "$SRC/$SHIPPED" "$T/root/$SHIPPED"
    gitc add -A && gitc commit -q -m moved || exit 1
}

# commit_local <line>...: commits a local file holding the lines.
commit_local() {
    { echo "# shirabe's own rules"; printf '%s\n' "$@"; } >"$T/root/$LOCAL"
    gitc add -A && gitc commit -q -m local || exit 1
}

OUT=""
ERR=""
RC=0
# run [<tag>] [<arg>...]: runs the check, RELEASE_LAST_TAG set to <tag> when
# it isn't empty, against $T/root unless args are given.
run() {
    local tag=${1:-}
    shift || true
    [ "$#" -gt 0 ] || set -- "$T/root"
    if [ -n "$tag" ]; then
        OUT=$(RELEASE_LAST_TAG="$tag" "$BASH_BIN" "$CHECK" "$@" 2>"$T/err")
    else
        OUT=$("$BASH_BIN" "$CHECK" "$@" 2>"$T/err")
    fi
    RC=$?
    ERR=$(cat "$T/err")
}

# A local file holding every line the tag had passes, and says how many engine
# lines it holds. It writes nothing in the repository, so it runs dry.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE"
export RELEASE_DRY_RUN=1
run v1.0.0
unset RELEASE_DRY_RUN
if [ "$RC" -eq 0 ] && [ "$OUT" = "review-level rules: 2 engine lines in $LOCAL" ]; then
    pass "a local file holding every line the tag had passes, with the count"
else
    fail "a good tree did not pass (rc=$RC): $OUT $ERR"
fi
if [ -z "$(gitc status --porcelain)" ]; then
    pass "the check wrote nothing in the repository"
else
    fail "the check left changes: $(gitc status --porcelain)"
fi

# No local file at HEAD.
fixture
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q "$LOCAL isn't committed at HEAD" <<<"$ERR"; then
    pass "no local file at HEAD exits 1"
else
    fail "no local file did not exit 1 naming it (rc=$RC): $ERR"
fi

# A local file present only in the working tree.
fixture
{ echo "# shirabe's own rules"; printf '%s\n' "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE"; } >"$T/root/$LOCAL"
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q "$LOCAL isn't committed at HEAD" <<<"$ERR"; then
    pass "a local file present only uncommitted exits 1"
else
    fail "an uncommitted local file did not exit 1 (rc=$RC): $ERR"
fi

# A committed file the working tree has emptied: HEAD is what is read.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE"
: >"$T/root/$LOCAL"
run v1.0.0
if [ "$RC" -eq 0 ]; then
    pass "a working-tree edit to a committed local file is not read"
else
    fail "the check read the working tree (rc=$RC): $ERR"
fi

# No `rule full class:engine`.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$HANDOFF"
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q 'has no `rule full class:engine`' <<<"$ERR"; then
    pass "a local file with no rule full class:engine exits 1"
else
    fail "a missing rule did not exit 1 naming it (rc=$RC): $ERR"
fi

# A file missing one engine line the last tag had.
fixture
commit_local "$ENGINE_A" "$HANDOFF" "$RULE"
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q 'class engine scripts/b.sh' <<<"$ERR" && ! grep -q 'scripts/a.sh' <<<"$ERR"; then
    pass "a file missing an engine line the tag had exits 1, naming that line alone"
else
    fail "a missing engine line was not named (rc=$RC): $ERR"
fi

# A file missing the step-agent-handoff template line.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$RULE"
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q 'class template skills/execute/references/step-agent-handoff.md' <<<"$ERR"; then
    pass "a file missing the step-agent-handoff line exits 1, naming it"
else
    fail "a missing handoff line was not named (rc=$RC): $ERR"
fi

# With no last tag nothing is compared: the same file passes.
run ""
if [ "$RC" -eq 0 ] && [ "$OUT" = "review-level rules: 2 engine lines in $LOCAL" ]; then
    pass "with no RELEASE_LAST_TAG no line is compared"
else
    fail "a first release compared lines (rc=$RC): $OUT $ERR"
fi

# A file rules --check refuses: a line of a kind the rules don't have.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE" "bogus${TAB}line"
run v1.0.0
if [ "$RC" -eq 1 ] && grep -q 'rules --check refuses' <<<"$ERR"; then
    pass "a local file rules --check refuses exits 1"
else
    fail "a refused local file did not exit 1 (rc=$RC): $ERR"
fi

# Usage: a RELEASE_LAST_TAG that isn't vX.Y.Z, and a second argument.
fixture
commit_local "$ENGINE_A" "$ENGINE_B" "$HANDOFF" "$RULE"
run 1.0.0
if [ "$RC" -eq 2 ]; then
    pass "a RELEASE_LAST_TAG that isn't vX.Y.Z is a usage error"
else
    fail "a bad RELEASE_LAST_TAG was not a usage error (rc=$RC): $ERR"
fi
run "" "$T/root" extra
if [ "$RC" -eq 2 ]; then
    pass "a second argument is a usage error"
else
    fail "a second argument was not a usage error (rc=$RC): $ERR"
fi
run v9.9.9
if [ "$RC" -eq 1 ] && grep -q "v9.9.9 isn't a tag" <<<"$ERR"; then
    pass "a RELEASE_LAST_TAG that isn't a tag exits 1"
else
    fail "a missing tag did not exit 1 (rc=$RC): $ERR"
fi

# The repository's own files, as committed.
OUT=$("$BASH_BIN" "$CHECK" 2>"$T/err")
RC=$?
if [ "$RC" -eq 0 ] && grep -qE "^review-level rules: [1-9][0-9]* engine lines in $LOCAL\$" <<<"$OUT"; then
    pass "the repository's own rules hold the engine class"
else
    fail "the repository's own rules did not pass (rc=$RC): $OUT $(cat "$T/err")"
fi

echo
echo "release-review-rules_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
