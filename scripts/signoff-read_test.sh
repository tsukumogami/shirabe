#!/usr/bin/env bash
# signoff-read_test.sh -- does the sign-off reader print, per name, the newest
# result on exactly the commit asked about, across commit statuses and check
# runs, and print nothing when a read fails?
#
# gh is a stub on PATH that records every call and answers from per-case
# files: the statuses pages and the check-run pages of the commit, or a
# failure where a case asks for one. Nothing reaches GitHub.
#
# Usage: signoff-read_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
READER="$SCRIPT_DIR/signoff-read.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "signoff-read_test: jq is required" >&2; exit 1; }
if [ ! -f "$READER" ]; then
    echo "FAIL: the reader $READER does not exist"
    echo "signoff-read_test: 0 passed, 1 failed"
    exit 1
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/signoff-read-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" || exit 1

SHA=1111111111111111111111111111111111111111
REPO=acme/widget
TAB=$(printf '\t')

# gh api --paginate repos/<r>/commits/<sha>/statuses?per_page=100
#     prints $FIX/statuses.json, then $FIX/statuses2.json when it exists (a
#     second page), or fails with $FIX/statuses.fail
# gh api --paginate repos/<r>/commits/<sha>/check-runs?per_page=100
#     prints $FIX/checks.json, then $FIX/checks2.json, or fails with
#     $FIX/checks.fail
# Every call is one line of $FIX/gh.log.
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >>"$FIX/gh.log"
case "$*" in
    *"/statuses"*) kind=statuses ;;
    *"/check-runs"*) kind=checks ;;
    *) echo "stub gh: unexpected call: $*" >&2; exit 9 ;;
esac
if [ -f "$FIX/$kind.fail" ]; then
    echo "HTTP 403: Resource not accessible by integration" >&2
    exit 1
fi
cat "$FIX/$kind.json"
[ ! -f "$FIX/${kind}2.json" ] || cat "$FIX/${kind}2.json"
exit 0
STUB
chmod +x "$T/bin/gh"

new_case() {
    FIX="$T/case-$1"
    rm -rf "$FIX"
    mkdir -p "$FIX"
    echo '[]' >"$FIX/statuses.json"
    echo '{"total_count":0,"check_runs":[]}' >"$FIX/checks.json"
}

# status <context> <state> <login> <type> <created_at> <description>
status() {
    jq -cn --arg c "$1" --arg s "$2" --arg l "$3" --arg t "$4" --arg at "$5" --arg d "$6" \
        '{context: $c, state: $s, creator: {login: $l, type: $t}, created_at: $at, updated_at: $at, description: $d}'
}

# check <name> <status> <conclusion> <started_at> <completed_at>
check() {
    jq -cn --arg n "$1" --arg s "$2" --arg c "$3" --arg st "$4" --arg ct "$5" \
        '{name: $n, status: $s, conclusion: (if $c == "" then null else $c end), started_at: $st,
          completed_at: (if $ct == "" then null else $ct end), app: {slug: "github-actions"},
          output: {title: null}}'
}

run_reader() {
    OUT=$(env PATH="$T/bin:$PATH" GH_FIXTURE="$FIX" GH_TOKEN=test-token bash "$READER" "$@" 2>"$FIX/stderr")
    RC=$?
}

# line_of <name>: the reader's line for that name.
line_of() {
    printf '%s\n' "$OUT" | awk -F'\t' -v n="$1" '$1 == n'
}

# --- 1. The newest status of a context wins over an older one -------------
new_case newest-status
{
    echo '['
    status local-ci/a@linux failure maint User 2026-01-02T00:00:00Z "def=x base=y"
    echo ','
    status local-ci/a@linux success maint User 2026-01-01T00:00:00Z "def=d base=b"
    echo ']'
} >"$FIX/statuses.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
line=$(line_of local-ci/a@linux)
if [ "$RC" = 0 ] && [ "$line" = "local-ci/a@linux${TAB}status${TAB}failure${TAB}maint${TAB}User${TAB}2026-01-02T00:00:00Z${TAB}def=x base=y" ]; then
    pass "an older success under a newer failure reads as the failure"
else
    fail "newest status: rc=$RC line=[$line]"
fi

# --- 2. Order in the answer doesn't decide: time does ---------------------
new_case time-not-order
{
    echo '['
    status local-ci/a@linux success maint User 2026-01-01T00:00:00Z "def=d base=b"
    echo ','
    status local-ci/a@linux pending maint User 2026-01-03T00:00:00Z ""
    echo ']'
} >"$FIX/statuses.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
line=$(line_of local-ci/a@linux)
case "$line" in
    "local-ci/a@linux${TAB}status${TAB}pending${TAB}"*"${TAB}2026-01-03T00:00:00Z${TAB}-") pass "the newest by time is printed, an empty description as -" ;;
    *) fail "time not order: rc=$RC line=[$line]" ;;
esac

# --- 3. A newer check run of the same name wins over a status -------------
new_case check-newer
{
    echo '['
    status local-ci/a@linux success maint User 2026-01-01T00:00:00Z "def=d base=b"
    echo ']'
} >"$FIX/statuses.json"
{
    echo '{"total_count":1,"check_runs":['
    check local-ci/a@linux completed success 2026-01-01T00:00:00Z 2026-01-02T00:00:00Z
    echo ']}'
} >"$FIX/checks.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
line=$(line_of local-ci/a@linux)
case "$line" in
    "local-ci/a@linux${TAB}check-run${TAB}success${TAB}github-actions${TAB}App${TAB}2026-01-02T00:00:00Z${TAB}-") pass "a newer check run of the same name is the result, created by an App" ;;
    *) fail "check newer: rc=$RC line=[$line]" ;;
esac

# --- 4. An older check run loses to a newer status ------------------------
new_case status-newer
{
    echo '['
    status local-ci/a@linux success maint User 2026-01-05T00:00:00Z "def=d base=b"
    echo ']'
} >"$FIX/statuses.json"
{
    echo '{"total_count":1,"check_runs":['
    check local-ci/a@linux in_progress "" 2026-01-01T00:00:00Z ""
    echo ']}'
} >"$FIX/checks.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
line=$(line_of local-ci/a@linux)
case "$line" in
    "local-ci/a@linux${TAB}status${TAB}success${TAB}maint${TAB}User${TAB}"*) pass "a newer status wins over an older check run" ;;
    *) fail "status newer: rc=$RC line=[$line]" ;;
esac

# --- 5. A check run still running reads as its status ---------------------
new_case check-running
{
    echo '{"total_count":1,"check_runs":['
    check build in_progress "" 2026-01-01T00:00:00Z ""
    echo ']}'
} >"$FIX/checks.json"
run_reader "$REPO" "$SHA" build
line=$(line_of build)
case "$line" in
    "build${TAB}check-run${TAB}in_progress${TAB}"*"${TAB}2026-01-01T00:00:00Z${TAB}-") pass "a check run with no conclusion reads as its status" ;;
    *) fail "check running: rc=$RC line=[$line]" ;;
esac

# --- 6. A name with no result is printed as none, in argument order --------
new_case none
{
    echo '['
    status local-ci/b@macos success maint User 2026-01-01T00:00:00Z "def=d base=b"
    echo ']'
} >"$FIX/statuses.json"
run_reader "$REPO" "$SHA" local-ci/a@linux local-ci/b@macos
first=$(printf '%s\n' "$OUT" | sed -n 1p)
second=$(printf '%s\n' "$OUT" | sed -n 2p | cut -f1-2)
if [ "$RC" = 0 ] && [ "$first" = "local-ci/a@linux${TAB}none${TAB}-${TAB}-${TAB}-${TAB}-${TAB}-" ] \
    && [ "$second" = "local-ci/b@macos${TAB}status" ]; then
    pass "a name with no result is a none line, and lines follow the arguments"
else
    fail "none: rc=$RC out=[$OUT]"
fi

# --- 7. Pages are read: a newer status on the second page wins -------------
new_case pages
{
    echo '['
    status local-ci/a@linux success maint User 2026-01-01T00:00:00Z "def=d base=b"
    echo ']'
} >"$FIX/statuses.json"
{
    echo '['
    status local-ci/a@linux error bot Bot 2026-01-09T00:00:00Z "later"
    echo ']'
} >"$FIX/statuses2.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
line=$(line_of local-ci/a@linux)
case "$line" in
    "local-ci/a@linux${TAB}status${TAB}error${TAB}bot${TAB}Bot${TAB}"*) pass "every page is read, and the newest across pages wins" ;;
    *) fail "pages: rc=$RC line=[$line]" ;;
esac
if grep -q -- '--paginate' "$FIX/gh.log" && grep -q "repos/$REPO/commits/$SHA/statuses" "$FIX/gh.log" \
    && grep -q "repos/$REPO/commits/$SHA/check-runs" "$FIX/gh.log"; then
    pass "both reads ask for every page of exactly that commit"
else
    fail "calls: $(cat "$FIX/gh.log")"
fi

# --- 8. A tab or a newline in a description can't break the line ----------
new_case tabs
{
    echo '['
    status local-ci/a@linux success maint User 2026-01-01T00:00:00Z "$(printf 'def=d\tbase=b\nmore')"
    echo ']'
} >"$FIX/statuses.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
n=$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')
fields=$(printf '%s\n' "$OUT" | awk -F'\t' '{print NF}')
if [ "$RC" = 0 ] && [ "$n" = 1 ] && [ "$fields" = 7 ]; then
    pass "a description's tabs and newlines become spaces"
else
    fail "tabs: rc=$RC n=$n fields=$fields out=[$OUT]"
fi

# --- 9. A failed read prints nothing and exits 1 ---------------------------
new_case statuses-fail
touch "$FIX/statuses.fail"
run_reader "$REPO" "$SHA" local-ci/a@linux
if [ "$RC" = 1 ] && [ -z "$OUT" ]; then
    pass "a failed statuses read prints nothing and exits 1"
else
    fail "statuses fail: rc=$RC out=[$OUT]"
fi
new_case checks-fail
touch "$FIX/checks.fail"
run_reader "$REPO" "$SHA" local-ci/a@linux
if [ "$RC" = 1 ] && [ -z "$OUT" ]; then
    pass "a failed check-run read prints nothing and exits 1"
else
    fail "checks fail: rc=$RC out=[$OUT]"
fi
new_case garbage
echo 'not json' >"$FIX/statuses.json"
run_reader "$REPO" "$SHA" local-ci/a@linux
if [ "$RC" = 1 ] && [ -z "$OUT" ]; then
    pass "an answer that isn't JSON prints nothing and exits 1"
else
    fail "garbage: rc=$RC out=[$OUT]"
fi

# --- 10. Usage ---------------------------------------------------------------
new_case usage
run_reader "$REPO" not-a-sha local-ci/a@linux
rc1=$RC
run_reader "not a repo" "$SHA" local-ci/a@linux
rc2=$RC
run_reader "$REPO" "$SHA"
rc3=$RC
if [ "$rc1" = 2 ] && [ "$rc2" = 2 ] && [ "$rc3" = 2 ] && [ ! -f "$FIX/gh.log" ]; then
    pass "a bad commit, a bad repository or no name is a usage error, and nothing is read"
else
    fail "usage: $rc1 $rc2 $rc3"
fi

# --- 11. No gh on the search path: exit 1 -------------------------------------
new_case no-gh
mkdir -p "$T/nogh"
for p in bash jq cat; do
    found=$(command -v "$p") || continue
    ln -sf "$found" "$T/nogh/$p"
done
OUT=$(env PATH="$T/nogh" GH_FIXTURE="$FIX" "$T/nogh/bash" "$READER" "$REPO" "$SHA" local-ci/a@linux 2>/dev/null)
RC=$?
if [ "$RC" = 1 ] && [ -z "$OUT" ]; then
    pass "without gh the reader prints nothing and exits 1"
else
    fail "no gh: rc=$RC out=[$OUT]"
fi

echo
echo "signoff-read_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
