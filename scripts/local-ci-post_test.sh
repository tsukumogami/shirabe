#!/usr/bin/env bash
# local-ci-post_test.sh -- does the sign-off poster post one success status
# per passed unit of a record, in the fixed context and description form, and
# nothing else, quietly, once?
#
# gh is a stub on PATH that records every call to a file and answers from
# per-case files: the push permission, whether the commit is on the remote
# yet, the statuses already on it (which a post appends to, as GitHub does),
# and a failure where a case asks for one. The search path holds only the
# stub and links to the few programs the poster and the stub run, so a case
# can take gh away entirely. Nothing reaches GitHub.
#
# Usage: local-ci-post_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
POSTER="$SCRIPT_DIR/local-ci-post.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

command -v jq >/dev/null || { echo "local-ci-post_test: jq is required" >&2; exit 1; }
if [ ! -f "$POSTER" ]; then
    echo "FAIL: the poster $POSTER does not exist"
    echo "local-ci-post_test: 0 passed, 1 failed"
    exit 1
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-post-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

# The search path: links to the programs needed, and nothing else.
mkdir -p "$T/sys" "$T/bin" || exit 1
for p in bash jq date sleep cat mv rm grep tr printf; do
    found=$(command -v "$p") || continue
    case "$found" in /*) ln -s "$found" "$T/sys/$p" ;; esac
done

SHA=1111111111111111111111111111111111111111
DEF=dddddddddddddddddddddddddddddddddddddddd
BASE=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
FIX="$T/fix"
REPO=acme/widget
DESC="def=$DEF base=$BASE"

# gh:
#   api repos/<r> --jq .permissions.push       $FIX/repo.fail (stderr, exit 4),
#                                              else $FIX/push
#   api repos/<r>/commits/<sha> --jq .sha      the sha once $FIX/present
#                                              holds 0; each call counts it
#                                              down; absent: 422
#   api repos/<r>/commits/<sha>/statuses?...   $FIX/statuses.json with --jq,
#                                              or $FIX/statuses.fail
#   api --method POST repos/<r>/statuses/<sha> $FIX/post.fail (stderr, exit 1),
#                                              else appends to statuses.json
# Every call is one line of $FIX/gh.log.
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
FIX="${GH_FIXTURE:?}"
echo "$*" >>"$FIX/gh.log"
jqf="" prev="" ctx="" desc="" state=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf=$a
    if [ "$prev" = "-f" ]; then
        case "$a" in
            context=*) ctx=${a#context=} ;;
            description=*) desc=${a#description=} ;;
            state=*) state=${a#state=} ;;
        esac
    fi
    prev=$a
done
case "$*" in
    "api --method POST "*)
        if [ -f "$FIX/post.fail" ]; then cat "$FIX/post.fail" >&2; exit 1; fi
        jq --arg c "$ctx" --arg d "$desc" --arg s "$state" '. + [{context: $c, description: $d, state: $s}]' \
            "$FIX/statuses.json" >"$FIX/statuses.next" && mv "$FIX/statuses.next" "$FIX/statuses.json"
        echo '{}' ;;
    "api repos/"*"/statuses?"*)
        if [ -f "$FIX/statuses.fail" ]; then echo "HTTP 502: Bad Gateway" >&2; exit 1; fi
        jq -r "$jqf" "$FIX/statuses.json" ;;
    "api repos/"*"/commits/"*)
        if [ -f "$FIX/present" ]; then
            n=$(cat "$FIX/present")
            if [ "$n" -le 0 ]; then echo "${2##*/}"; exit 0; fi
            echo $((n - 1)) >"$FIX/present"
        fi
        echo "HTTP 422: No commit found for SHA" >&2; exit 1 ;;
    "api repos/"*)
        if [ -f "$FIX/repo.fail" ]; then cat "$FIX/repo.fail" >&2; exit 4; fi
        cat "$FIX/push" ;;
    *) echo "stub gh: unexpected call: $*" >&2; exit 1 ;;
esac
STUB
chmod 755 "$T/bin/gh"

# fresh: a new fixture: push access, the commit already on the remote, no
# statuses, and the default record.
fresh() {
    rm -rf "$FIX"
    mkdir -p "$FIX" || exit 1
    echo true >"$FIX/push"
    echo 0 >"$FIX/present"
    echo '[]' >"$FIX/statuses.json"
    REC="$FIX/record.json"
    record "$REC" agree
    LOG="$FIX/post.log"
}

# record <path> <drift outcome>: a v1 record with a unit in each outcome.
record() {
    jq -n --arg sha "$SHA" --arg drift "$2" --arg def "$DEF" --arg base "$BASE" '
        def u($id; $p; $o): {id: $id, platform: $p, class: "neutral", outcome: $o, duration_secs: 1,
                             reason: (if $o == "passed" then null else "why" end),
                             definition_changed: null, shared_tree_with: null};
        {schema: "shirabe-local-ci-record/v1", started_at: "2026-01-02T03:04:05Z", outcome: "failed",
         commit: $sha, repository: "acme/widget", default_branch: "main", default_commit: $base,
         merge_commit: ("c" * 40), maps: {default_branch: $def, merge_commit: ("e" * 40)},
         platform: "macos", platform_override: null, github_url_overridden: false,
         drift_check: {outcome: $drift, findings: [], reason: null, program_overridden: false},
         units: [u("lint"; "macos"; "passed"), u("unit-tests"; "macos"; "failed"),
                 u("slow"; "macos"; "not-run"), u("linux-only"; "linux"; "not-covered"),
                 u("shape"; "macos"; "passed")]}' >"$1"
}

# post [<path>]: runs the poster; OUT is what it printed, RC its exit, SECS
# how long it took.
post() {
    local t0
    t0=$(date +%s)
    OUT=$(env -i PATH="${1:-$T/bin:$T/sys}" GH_FIXTURE="$FIX" \
        SHIRABE_LOCAL_CI_POST_WAIT_SECS="${WAIT:-3}" SHIRABE_LOCAL_CI_POST_POLL_SECS=1 \
        "$T/sys/bash" "$POSTER" "$SHA" "$REC" "$LOG" 2>&1)
    RC=$?
    SECS=$(($(date +%s) - t0))
}

calls() { grep -c -- "$1" "$FIX/gh.log" 2>/dev/null || true; }
quiet() { [ "$RC" -eq 0 ] && [ -z "$OUT" ]; }

# --- gh missing ----------------------------------------------------------------
fresh
post "$T/sys"
if quiet && [ ! -f "$FIX/gh.log" ] && grep -q "gh not found" "$LOG"; then pass "gh missing: nothing posted, silent, logged"
else fail "gh missing: rc=$RC out=[$OUT] log=[$(cat "$LOG" 2>&1)]"; fi

# --- gh not authenticated ------------------------------------------------------
fresh
echo "To get started with GitHub CLI, please run:  gh auth login" >"$FIX/repo.fail"
post
if quiet && [ "$(calls 'POST')" = 0 ] && [ "$(calls 'commits/')" = 0 ] && grep -q "authenticated" "$LOG"; then
    pass "not authenticated: nothing posted, silent, logged"
else fail "not authenticated: rc=$RC out=[$OUT] calls=[$(cat "$FIX/gh.log")]"; fi

# --- no push access ------------------------------------------------------------
fresh
echo false >"$FIX/push"
post
if quiet && [ "$(calls 'POST')" = 0 ] && grep -q "cannot push" "$LOG"; then pass "no push access: nothing posted, silent, logged"
else fail "no push access: rc=$RC out=[$OUT] calls=[$(cat "$FIX/gh.log")]"; fi
if [ "$(head -n 1 "$FIX/gh.log")" = "api repos/$REPO --jq .permissions.push" ]; then pass "no push access: asked with the permissions read"
else fail "no push access: first call was [$(head -n 1 "$FIX/gh.log")]"; fi

# --- the commit never reaches the remote -----------------------------------------
fresh
rm -f "$FIX/present"
WAIT=3 post
if quiet && [ "$(calls 'POST')" = 0 ] && [ "$SECS" -le 6 ] && grep -q "did not reach" "$LOG"; then
    pass "commit never appears: gives up within the bound (${SECS}s), nothing posted"
else fail "commit never appears: rc=$RC out=[$OUT] secs=$SECS log=[$(cat "$LOG")]"; fi
if [ "$(calls "commits/$SHA --jq")" -ge 2 ]; then pass "commit never appears: it polled more than once"
else fail "commit never appears: polled $(calls "commits/$SHA --jq") times"; fi

# --- the commit appears, then the passed units are posted ---------------------
fresh
echo 2 >"$FIX/present"
WAIT=10 post
if quiet; then pass "commit appears: silent, exit 0"
else fail "commit appears: rc=$RC out=[$OUT]"; fi
GOT=$(jq -r '.[] | [.context, .state, .description] | @tsv' "$FIX/statuses.json")
WANT=$(printf 'local-ci/lint@macos\tsuccess\t%s\nlocal-ci/shape@macos\tsuccess\t%s' "$DESC" "$DESC")
if [ "$GOT" = "$WANT" ]; then pass "only the passed units are posted, with the exact context and description"
else fail "posted [$GOT], wanted [$WANT]"; fi
if [ "$(calls "POST repos/$REPO/statuses/$SHA")" = 2 ]; then pass "two posts, on the commit's statuses"
else fail "posts: $(calls 'POST')"; fi
if [ "${#DESC}" -le 140 ]; then pass "the description fits GitHub's 140 characters (${#DESC})"
else fail "the description is ${#DESC} characters"; fi

# --- a second run posts nothing new ----------------------------------------------
before=$(calls 'POST')
post
if quiet && [ "$(calls 'POST')" = "$before" ] && [ "$(jq length "$FIX/statuses.json")" = 2 ] && grep -q "already posted" "$LOG"; then
    pass "second run: nothing posted again"
else fail "second run: rc=$RC posts $before -> $(calls 'POST')"; fi

# --- a status with the same context and another description -----------------
fresh
jq -n '[{context: "local-ci/lint@macos", description: "def=0 base=0", state: "success"}]' >"$FIX/statuses.json"
post
if quiet && [ "$(calls 'POST')" = 2 ]; then pass "an older sign-off with another description doesn't stop a new one"
else fail "older sign-off: posts $(calls 'POST')"; fi

# --- an API error on the post ---------------------------------------------------
fresh
echo "HTTP 500: Internal Server Error" >"$FIX/post.fail"
post
if quiet && [ "$(calls 'POST')" = 1 ] && grep -q "post failed" "$LOG" && grep -q "HTTP 500" "$LOG"; then
    pass "API error: logged, one attempt, exits quietly"
else fail "API error: rc=$RC out=[$OUT] posts=$(calls 'POST') log=[$(cat "$LOG")]"; fi

# --- the statuses can't be read ---------------------------------------------------
fresh
touch "$FIX/statuses.fail"
post
if quiet && [ "$(calls 'POST')" = 0 ] && grep -q "could not read the statuses" "$LOG"; then pass "statuses unreadable: nothing posted"
else fail "statuses unreadable: rc=$RC posts=$(calls 'POST')"; fi

# --- a record whose drift check disagreed, or of another commit -----------------
fresh
record "$REC" findings
post
if quiet && [ ! -f "$FIX/gh.log" ]; then pass "drift findings: nothing asked, nothing posted"
else fail "drift findings: rc=$RC calls=[$(cat "$FIX/gh.log" 2>/dev/null)]"; fi
fresh
jq '.commit = ("2" * 40)' "$REC" >"$REC.next" && mv "$REC.next" "$REC"
post
if quiet && [ ! -f "$FIX/gh.log" ]; then pass "another commit's record: nothing posted"
else fail "another commit's record: calls=[$(cat "$FIX/gh.log" 2>/dev/null)]"; fi

# --- a record with no passed unit --------------------------------------------------
fresh
jq '.units |= map(.outcome = "failed")' "$REC" >"$REC.next" && mv "$REC.next" "$REC"
post
if quiet && [ ! -f "$FIX/gh.log" ]; then pass "no passed unit: nothing asked, nothing posted"
else fail "no passed unit: calls=[$(cat "$FIX/gh.log" 2>/dev/null)]"; fi

# --- no log: still silent ---------------------------------------------------------
fresh
LOG=""
OUT=$(env -i PATH="$T/bin:$T/sys" GH_FIXTURE="$FIX" "$T/sys/bash" "$POSTER" "$SHA" "$REC" 2>&1)
RC=$?
if quiet && [ "$(calls 'POST')" = 2 ]; then pass "without a log: posts, prints nothing"
else fail "without a log: rc=$RC out=[$OUT]"; fi

echo "local-ci-post_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
