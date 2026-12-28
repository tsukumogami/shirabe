#!/usr/bin/env bash
# record-merge-verdict_test.sh — what merge_readiness and merge_confirm record
# Part of the execute skill
#
# record-merge-verdict.sh is the default action behind merge_readiness (and,
# with --confirm, merge_confirm). It clears its keys, resolves the owned PR,
# runs merge-verdict.sh, and records the verdict plus the reason or step derived
# from it. The harness runs it with:
#
#   a `koto` stub whose context store is a directory, so reads, clears, and
#   writes are observable and no workflow engine is needed;
#   a `gh` stub serving per-case fixtures for held-own.sh's reads;
#   for most cases, a COPY of the script beside the real held-own.sh and a
#   stub merge-verdict.sh that prints a chosen line and logs its arguments.
#   The script runs its siblings from its own directory, never from PATH, so a
#   copy is how a case controls the verdict without a test hook in the script.
#   One case runs the real merge-verdict.sh end to end.
#
# Cases (the issue's list, plus the lookup and confirm arms):
#   a normal write (real merge-verdict.sh)          keys written, verdict last
#   stale merge_verdict, home_pr, reason, step      each cleared
#   a failing merge-verdict.sh                      nothing written
#   a missing expected_head                         `--expected-head none`
#   reason for awaiting:merge-state:BLOCKED:review=REVIEW_REQUIRED
#   reason for awaiting:head-moved; step for error:execute:ci-timeout
#   a condition outside the closed set              nothing written
#   comma-joined --repo, missing --head-branch, each invalid argument
#                                                   usage exit, nothing written
#   held-own.sh zero / several / read failure       pr-adopt / pr-adopt / status-read
#   --confirm: merged, not observed, stale key, an ungrammatical line
#   never reads the `repos` key; makes no GitHub write
#
# Usage: record-merge-verdict_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RECORD="$SCRIPT_DIR/record-merge-verdict.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
[ -f "$RECORD" ] || { echo "FAIL: $RECORD not found" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/record-merge-verdict-test.XXXXXX")
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"

HEAD=1111111111111111111111111111111111111111
URL="https://github.com/o/r/pull/7"
S=execute-topic

# --- stubs --------------------------------------------------------------------

cat > "$BIN/koto" <<'STUB'
#!/usr/bin/env bash
store="${KOTO_STORE:?}"
printf '%s\n' "$*" >> "$store/calls.log"
[ "$1" = context ] || { echo "koto stub: only context is served" >&2; exit 9; }
d="$store/ctx/$3"
mkdir -p "$d"
[ "$2 $4" = "remove ${KOTO_FAIL_REMOVE:-}" ] && exit 3
case "$2" in
    add) [ "${KOTO_FAIL_ADD:-}" = "$4" ] && exit 3; cat > "$d/$4" ;;
    get) [ -f "$d/$4" ] || exit 3; cat "$d/$4" ;;
    remove) rm -f "$d/$4" ;;
    exists) [ -f "$d/$4" ] ;;
    *) exit 9 ;;
esac
STUB
chmod +x "$BIN/koto"

cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >> "$fix/gh.log"
args="$*"
# The fixtures hold one pull request, o/r#7: a call that names no pull request,
# another one, another repository or another head is refused, never answered.
refuse() { echo "gh stub: refused, $1: $args" >&2; exit 1; }
is_pr() {
    case "$1 $args " in
        "https://github.com/o/r/pull/7 "*) ;;
        "7 "*" --repo "[oO]/[rR]" "*) ;;
        *) refuse "not pull request 7 of o/r" ;;
    esac
}
is_facts() {
    case " $args " in *" -f owner="[oO]" "*) ;; *) refuse "not owner o" ;; esac
    case " $args " in *" -f name="[rR]" "*) ;; *) refuse "not repository r" ;; esac
    case " $args " in *" -F pr=7 "*) ;; *) refuse "not pull request 7" ;; esac
}
is_head() { [ -n "$1" ] && [ "$1" = "$(jq -r .headRefOid "$fix/view.out" 2>/dev/null)" ] || refuse "not the pull request's head"; }
key=unknown
case "$1 ${2:-}" in
    "pr view"|"pr checks"|"pr merge") is_pr "${3:-}" ;;
esac
case "$1 ${2:-}" in
    "api user") key=user ;;
    "pr list") key=list ;;
    "pr view")
        case " $* " in *" --json state "*) key=confirm ;; *" --json headRefOid "*) key=mergedhead ;; *" --json url,headRefOid --jq "*) key=pr ;; *) key=view ;; esac ;;
    "pr checks") key=checks ;;
    "api "*)
        case "$2" in
            graphql) case "$*" in *" --include "*READY_FOR_REVIEW_EVENT*) is_facts; key=facts ;; esac ;;
            repos/[oO]/[rR]/rules/branches/main) key=rules ;;
            repos/[oO]/[rR]/pulls/7/files) key=files ;;
            repos/[oO]/[rR]/commits/*) is_head "${2##*/}"; key=commit ;;
            repos/[oO]/[rR]/branches/main) key=branch ;;
            repos/[oO]/[rR]) key=repo ;;
        esac ;;
esac
# checks-newest.sh's two reads of the pull request, from the list and the view:
# its URL and head, and that it was never a draft. No check here links to a
# run, so it reads no runs, and a call that asks for them is an unknown one.
case "$key" in
    pr) jq -r --slurpfile list "$fix/list.out" '[$list[0][0].url, .headRefOid] | @tsv' "$fix/view.out"; exit ;;
    facts)
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        jq '{data: {repository: {pullRequest: {state, isDraft, mergeable: "MERGEABLE", updatedAt: "2020-01-01T00:00:00Z", timelineItems: {nodes: []}}}}}' "$fix/view.out"
        exit ;;
esac
[ -f "$fix/$key.out" ] || [ -f "$fix/$key.rc" ] || { echo "gh stub: no fixture for [$key]" >&2; exit 1; }
[ -f "$fix/$key.out" ] && cat "$fix/$key.out"
rc=0; [ -f "$fix/$key.rc" ] && rc=$(cat "$fix/$key.rc")
exit "$rc"
STUB
chmod +x "$BIN/gh"

# A copy of the script beside a held/held-own.sh that runs the real one (from
# its own place, so it finds its library and the setting) and a stub
# merge-verdict.sh.
STUBDIR="$WORK/scripts"
mkdir -p "$STUBDIR/held"
cp "$RECORD" "$STUBDIR/record-merge-verdict.sh"
printf '#!/usr/bin/env bash\nexec bash "%s/held/held-own.sh" "$@"\n' "$SCRIPT_DIR" > "$STUBDIR/held/held-own.sh"
cat > "$STUBDIR/merge-verdict.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${VERDICT_ARGS_LOG:?}"
[ -n "${VERDICT_RC:-}" ] && exit "$VERDICT_RC"
printf '%s\n' "${VERDICT_LINE:?}"
STUB

# --- fixtures -----------------------------------------------------------------

new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE/ctx/$S"
    : > "$CASE/calls.log"; : > "$CASE/gh.log"; : > "$CASE/verdict-args.log"
    echo '{"login":"octo"}' > "$CASE/user.out"
    echo '{"default_branch":"main","allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true}' > "$CASE/repo.out"
    jq -nc --arg url "$URL" '[{number: ($url | split("/") | last | tonumber), url: $url, state: "OPEN", isCrossRepository: false,
        author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}]' > "$CASE/list.out"
    # merge-verdict.sh's reads, for the end-to-end case: a PR mergeable by squash.
    jq -n --arg head "$HEAD" '{
        state: "OPEN", isDraft: false, mergeStateStatus: "CLEAN",
        reviewDecision: "", headRefOid: $head, baseRefName: "main",
        changedFiles: 1,
        commits: [{oid: $head, committedDate: ((now - 600) | todate)}]
    }' > "$CASE/view.out"
    echo '[{"name":"build","bucket":"pass"}]' > "$CASE/checks.out"
    echo '{"name":"main","protected":false}' > "$CASE/branch.out"
    echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' > "$CASE/rules.out"
    echo '[{"filename":"src/main.go"}]' > "$CASE/files.out"
    echo '{"state":"MERGED"}' > "$CASE/confirm.out"
}

ctx_set() { printf '%s' "$2" > "$CASE/ctx/$S/$1"; }
ctx() { cat "$CASE/ctx/$S/$1" 2>/dev/null; }
has() { [ -f "$CASE/ctx/$S/$1" ]; }

# run <script> [args...] — defaults to the verdict-mode arguments.
run_script() {
    local script="$1"
    shift
    if [ $# -eq 0 ]; then set -- --repo o/r --head-branch impl/topic --merge true --session "$S"; fi
    OUT=$(env KOTO_STORE="$CASE" GH_FIX="$CASE" VERDICT_ARGS_LOG="$CASE/verdict-args.log" \
        PATH="$BIN:$PATH" bash "$script" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
    ERR=$(cat "$CASE/stderr")
}
run_real() { run_script "$RECORD" "$@"; }
run_stub() { run_script "$STUBDIR/record-merge-verdict.sh" "$@"; }

# Every context write counts.
nothing_written_after_clear() {
    ! grep -q '^context add' "$CASE/calls.log"
}

# --- a normal write, end to end -----------------------------------------------

new_case normal
ctx_set expected_head "$HEAD"
run_real
if [ "$RC" -eq 0 ] && [ "$(ctx merge_verdict)" = "mergeable:squash:$HEAD" ] \
    && [ "$(ctx home_pr)" = "$URL" ] && [ "$(ctx waiting)" = "$URL:human" ] \
    && ! has reason && ! has step; then
    pass "normal write: verdict, home_pr, and waiting recorded (real merge-verdict.sh)"
else
    fail "normal write: exit $RC, verdict [$(ctx merge_verdict)], home_pr [$(ctx home_pr)], waiting [$(ctx waiting)]; $ERR"
fi
if [ "$(grep '^context add' "$CASE/calls.log" | tail -1)" = "context add $S merge_verdict" ]; then
    pass "normal write: merge_verdict is written last"
else
    fail "normal write: last write was [$(grep '^context add' "$CASE/calls.log" | tail -1)]"
fi
if grep -Eq '^(pr (merge|edit|ready|create|close|comment|review)|api .*(-X|--method))' "$CASE/gh.log"; then
    fail "the script wrote to GitHub: $(cat "$CASE/gh.log")"
else
    pass "no GitHub write: every gh call is a read"
fi
if grep -q " repos$" "$CASE/calls.log"; then
    fail "the script read the repos context key"
else
    pass "the repos context key is never read"
fi

# --- stale keys cleared -------------------------------------------------------

new_case stale
ctx_set expected_head "$HEAD"
ctx_set merge_verdict "awaiting:review"; ctx_set home_pr "https://github.com/o/r/pull/1"
ctx_set reason "review"; ctx_set step "execute:ci"; ctx_set waiting "https://github.com/o/r/pull/1:human"
VERDICT_LINE="mergeable:squash:$HEAD" run_stub
if [ "$RC" -eq 0 ] && [ "$(ctx merge_verdict)" = "mergeable:squash:$HEAD" ] && [ "$(ctx home_pr)" = "$URL" ] \
    && ! has reason && ! has step; then
    pass "stale merge_verdict, home_pr, reason, and step are each cleared or replaced"
else
    fail "stale keys: verdict [$(ctx merge_verdict)], home_pr [$(ctx home_pr)], reason [$(ctx reason)], step [$(ctx step)]"
fi
for k in merge_verdict home_pr reason step; do
    if grep -q "^context remove $S $k$" "$CASE/calls.log"; then
        pass "stale $k: explicitly cleared before recomputing"
    else
        fail "stale $k: no clear call"
    fi
done

# --- a failing merge-verdict.sh -----------------------------------------------

new_case verdict-fails
ctx_set expected_head "$HEAD"
ctx_set merge_verdict "mergeable:squash:$HEAD"; ctx_set home_pr "$URL"
VERDICT_RC=1 VERDICT_LINE=x run_stub
if [ "$RC" -ne 0 ] && nothing_written_after_clear && ! has merge_verdict && ! has home_pr; then
    pass "a failing merge-verdict.sh: non-zero, nothing written, stale verdict gone"
else
    fail "a failing merge-verdict.sh: exit $RC, verdict [$(ctx merge_verdict)], calls: $(cat "$CASE/calls.log")"
fi

new_case verdict-two-lines
VERDICT_LINE=$'merged\nmerged' run_stub
if [ "$RC" -ne 0 ] && nothing_written_after_clear; then
    pass "two lines from merge-verdict.sh: nothing written"
else
    fail "two lines: exit $RC, verdict [$(ctx merge_verdict)]"
fi

# --- expected_head ------------------------------------------------------------

new_case no-expected
VERDICT_LINE="awaiting:head-moved" run_stub
if grep -q -- '--expected-head none' "$CASE/verdict-args.log"; then
    pass "a missing expected_head passes --expected-head none"
else
    fail "missing expected_head: merge-verdict.sh got [$(cat "$CASE/verdict-args.log")]"
fi

new_case bad-expected
ctx_set expected_head "not-a-sha"
VERDICT_LINE="awaiting:head-moved" run_stub
if grep -q -- '--expected-head none' "$CASE/verdict-args.log"; then
    pass "a malformed expected_head passes --expected-head none"
else
    fail "malformed expected_head: merge-verdict.sh got [$(cat "$CASE/verdict-args.log")]"
fi

new_case passes-expected
ctx_set expected_head "$HEAD"
VERDICT_LINE="awaiting:merge-not-requested" run_stub --repo o/r --head-branch impl/topic --merge false --session "$S"
if grep -q -- "--repo o/r --pr 7 --merge false --expected-head $HEAD" "$CASE/verdict-args.log"; then
    pass "merge-verdict.sh receives the owned PR's number, --merge, and the recorded head"
else
    fail "merge-verdict.sh args: [$(cat "$CASE/verdict-args.log")]"
fi

# --- the judged head ----------------------------------------------------------

judged() { # judged <label> <judged_head or empty> <want>
    new_case judged
    [ -z "$2" ] || ctx_set judged_head "$2"
    VERDICT_LINE="unjudged:head-moved" run_stub --judged --repo o/r --head-branch impl/topic --merge true --session "$S"
    if [ "$RC" -eq 0 ] && grep -q -- "--judged-head $3\$" "$CASE/verdict-args.log" \
        && [ "$(ctx merge_verdict)" = "unjudged:head-moved" ] && ! has reason && ! has step; then
        pass "--judged with $1 passes --judged-head $3, and the verdict is recorded"
    else
        fail "--judged with $1: exit $RC, args [$(cat "$CASE/verdict-args.log")], verdict [$(ctx merge_verdict)]"
    fi
}
judged "a recorded head" "$HEAD" "$HEAD"
judged "no recorded head" "" none
judged "a malformed one" "not-a-sha" none
new_case not-judged
VERDICT_LINE="merged" run_stub
if grep -q -- '--judged-head' "$CASE/verdict-args.log"; then
    fail "without --judged, merge-verdict.sh got [$(cat "$CASE/verdict-args.log")]"
else
    pass "without --judged, merge-verdict.sh gets no judged head"
fi

# --- reason and step ----------------------------------------------------------

expect_key() { # expect_key <label> <verdict line> <key> <value>
    new_case "key-$3"
    VERDICT_LINE="$2" run_stub
    if [ "$RC" -eq 0 ] && [ "$(ctx "$3")" = "$4" ] && [ "$(ctx merge_verdict)" = "$2" ]; then
        pass "$1: $3=$4"
    else
        fail "$1: exit $RC, $3 [$(ctx "$3")], verdict [$(ctx merge_verdict)]; $ERR"
    fi
}
expect_key "review required" "awaiting:merge-state:BLOCKED:review=REVIEW_REQUIRED" reason "merge-state:BLOCKED:review=REVIEW_REQUIRED"
expect_key "head moved" "awaiting:head-moved" reason "head-moved"
expect_key "ci timeout" "error:execute:ci-timeout" step "execute:ci-timeout"
expect_key "DIRTY" "awaiting:merge-state:DIRTY" reason "merge-state:DIRTY"

new_case merged-no-waiting
VERDICT_LINE="merged" run_stub
if [ "$(ctx merge_verdict)" = merged ] && ! has waiting && ! has reason && ! has step; then
    pass "a merged verdict writes no waiting, reason, or step"
else
    fail "merged: waiting [$(ctx waiting)]"
fi

for bad in "awaiting:bogus" "awaiting:merge-state:dirty" "error:execute:deploy" "mergeable:squash:abc" "maybe"; do
    new_case outside
    VERDICT_LINE="$bad" run_stub
    if [ "$RC" -ne 0 ] && nothing_written_after_clear; then
        pass "[$bad] is outside the grammar or closed set: nothing written"
    else
        fail "[$bad]: exit $RC, verdict [$(ctx merge_verdict)], reason [$(ctx reason)]"
    fi
done

# --- the lookup ---------------------------------------------------------------

new_case lookup-zero
echo '[]' > "$CASE/list.out"
VERDICT_LINE=merged run_stub
if [ "$RC" -eq 0 ] && [ "$(ctx step)" = "execute:pr-adopt" ] && [ "$(ctx merge_verdict)" = "error:execute:pr-adopt" ] \
    && ! has home_pr && [ ! -s "$CASE/verdict-args.log" ]; then
    pass "zero owned PRs: step execute:pr-adopt, no home_pr, merge-verdict.sh not run"
else
    fail "zero owned PRs: exit $RC, step [$(ctx step)], verdict [$(ctx merge_verdict)]"
fi

new_case lookup-foreign
jq -nc --arg url "$URL" '[{number: ($url | split("/") | last | tonumber), url: $url, state: "OPEN", isCrossRepository: true,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}]' > "$CASE/list.out"
VERDICT_LINE=merged run_stub
if [ "$(ctx step)" = "execute:pr-adopt" ] && ! has home_pr; then
    pass "a fork PR only: execute:pr-adopt, the fork PR is not recorded"
else
    fail "fork only: step [$(ctx step)], home_pr [$(ctx home_pr)]"
fi

new_case lookup-several
jq -nc '[1,2] | map({number: ., url: ("https://github.com/o/r/pull/" + tostring), state: "OPEN", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"})' > "$CASE/list.out"
VERDICT_LINE=merged run_stub
if [ "$(ctx step)" = "execute:pr-adopt" ] && [ "$(ctx merge_verdict)" = "error:execute:pr-adopt" ]; then
    pass "several owned PRs: execute:pr-adopt"
else
    fail "several: step [$(ctx step)]"
fi

new_case lookup-cant-tell
jq -nc --arg url "$URL" '[{number: ($url | split("/") | last | tonumber), url: $url, state: "OPEN", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}]' > "$CASE/list.out"
SHIRABE_HELD_PR=on VERDICT_LINE=merged run_stub
if [ "$(ctx step)" = "execute:pr-adopt" ] && ! has home_pr && [ ! -s "$CASE/verdict-args.log" ]; then
    pass "held on, a PR the fleet's record doesn't list (exit 5): execute:pr-adopt, no verdict computed on it"
else
    fail "can't tell: step [$(ctx step)], home_pr [$(ctx home_pr)], verdict args [$(cat "$CASE/verdict-args.log")]"
fi

new_case lookup-read-fails
rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
VERDICT_LINE=merged run_stub
if [ "$(ctx step)" = "execute:status-read" ] && [ "$(ctx merge_verdict)" = "error:execute:status-read" ]; then
    pass "a failed lookup read: execute:status-read"
else
    fail "read failure: step [$(ctx step)]"
fi

new_case merged-pr-found
jq -nc --arg url "$URL" '[{number: ($url | split("/") | last | tonumber), url: $url, state: "MERGED", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}]' > "$CASE/list.out"
VERDICT_LINE=merged run_stub
if [ "$(ctx home_pr)" = "$URL" ] && [ "$(ctx merge_verdict)" = merged ] && grep -q -- '--state all' "$CASE/gh.log"; then
    pass "an already-merged PR is found (--state all) and recorded"
else
    fail "merged PR: home_pr [$(ctx home_pr)], gh: $(cat "$CASE/gh.log")"
fi

# --- usage --------------------------------------------------------------------

expect_usage() {
    local label="$1"
    shift
    new_case usage
    ctx_set merge_verdict "merged"
    VERDICT_LINE=merged run_stub "$@"
    if [ "$RC" -eq 64 ] && [ ! -s "$CASE/calls.log" ] && [ ! -s "$CASE/gh.log" ] && [ "$(ctx merge_verdict)" = merged ]; then
        pass "usage: $label (exit 64, nothing read or written)"
    else
        fail "usage: $label: exit $RC, koto calls [$(cat "$CASE/calls.log")]"
    fi
}
expect_usage "comma-joined --repo" --repo o/r,o/s --head-branch impl/topic --session "$S"
expect_usage "missing --head-branch" --repo o/r --session "$S"
expect_usage "missing --repo" --head-branch impl/topic --session "$S"
expect_usage "invalid --repo" --repo 'o/r;x' --head-branch impl/topic --session "$S"
expect_usage "dot --repo" --repo o/.. --head-branch impl/topic --session "$S"
expect_usage "--head-branch with .." --repo o/r --head-branch 'a..b' --session "$S"
expect_usage "--head-branch with a leading dash" --repo o/r --head-branch '-x' --session "$S"
expect_usage "empty --head-branch" --repo o/r --head-branch '' --session "$S"
expect_usage "invalid --merge" --repo o/r --head-branch impl/topic --merge yes --session "$S"
expect_usage "invalid --session" --repo o/r --head-branch impl/topic --session 'a b'
expect_usage "no session at all" --repo o/r --head-branch impl/topic
expect_usage "repeated --repo" --repo o/r --repo o/r --head-branch impl/topic --session "$S"

new_case tick-session
OUT=$(env KOTO_TICK_SESSION="$S" KOTO_STORE="$CASE" GH_FIX="$CASE" VERDICT_ARGS_LOG="$CASE/verdict-args.log" \
    VERDICT_LINE="awaiting:review" PATH="$BIN:$PATH" bash "$STUBDIR/record-merge-verdict.sh" \
    --repo o/r --head-branch impl/topic </dev/null 2>/dev/null)
if [ "$(ctx merge_verdict)" = "awaiting:review" ]; then
    pass "the session defaults to KOTO_TICK_SESSION, which koto sets for its commands"
else
    fail "KOTO_TICK_SESSION default: verdict [$(ctx merge_verdict)]"
fi

# --- confirm mode -------------------------------------------------------------

new_case confirm-merged
ctx_set merge_verdict "mergeable:squash:$HEAD"
run_real --confirm --repo o/r --head-branch impl/topic --session "$S"
if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = merged ] && [ "$(ctx merge_verdict)" = "mergeable:squash:$HEAD" ]; then
    pass "--confirm: a MERGED read records confirm_verdict=merged and touches nothing else"
else
    fail "--confirm merged: exit $RC, confirm [$(ctx confirm_verdict)]; $ERR"
fi

# --judged: a merge at a head other than judged_head leaves its head for the
# final report, and changes no verdict.
OTHER=2222222222222222222222222222222222222222
# confirm_judged <label> <judged_head or -> <merged head or -> <want recorded>
confirm_judged() {
    new_case "confirm-judged-$1"
    ctx_set merged_head_unjudged stale
    [ "$2" = - ] || ctx_set judged_head "$2"
    [ "$3" = - ] || echo "$3" > "$CASE/mergedhead.out"
    run_real --confirm --judged --repo o/r --head-branch impl/topic --session "$S"
    if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = merged ] && [ "$(ctx merged_head_unjudged)" = "$4" ]; then
        pass "--confirm --judged, $1: merged, merged_head_unjudged [$4]"
    else
        fail "--confirm --judged, $1: exit $RC, confirm [$(ctx confirm_verdict)], recorded [$(ctx merged_head_unjudged)], want [$4]"
    fi
}
confirm_judged same-head "$HEAD" "$HEAD" ""
confirm_judged later-head "$HEAD" "$OTHER" "$OTHER"
confirm_judged never-judged - "$HEAD" "$HEAD"
confirm_judged unreadable-head "$HEAD" - unknown

new_case confirm-open
echo '{"state":"OPEN"}' > "$CASE/confirm.out"
OUT=$(env MERGE_CONFIRM_WAIT_SECS=0 KOTO_STORE="$CASE" GH_FIX="$CASE" PATH="$BIN:$PATH" \
    bash "$RECORD" --confirm --repo o/r --head-branch impl/topic --session "$S" </dev/null 2>/dev/null)
if [ "$(ctx confirm_verdict)" = "not-merged:merge-not-observed" ]; then
    pass "--confirm: a PR still OPEN records not-merged:merge-not-observed"
else
    fail "--confirm open: confirm [$(ctx confirm_verdict)]"
fi

new_case confirm-stale
ctx_set confirm_verdict merged
VERDICT_LINE="maybe" run_stub --confirm --repo o/r --head-branch impl/topic --session "$S"
if [ "$RC" -ne 0 ] && ! has confirm_verdict; then
    pass "--confirm: a stale confirm_verdict is cleared, and an ungrammatical line is not written"
else
    fail "--confirm stale: exit $RC, confirm [$(ctx confirm_verdict)]"
fi

new_case confirm-lookup
ctx_set confirm_verdict merged
echo '[]' > "$CASE/list.out"
VERDICT_LINE=merged run_stub --confirm --repo o/r --head-branch impl/topic --session "$S"
if [ "$RC" -ne 0 ] && ! has confirm_verdict && [ ! -s "$CASE/verdict-args.log" ]; then
    pass "--confirm: no owned PR, nothing confirmed and the stale key is gone"
else
    fail "--confirm lookup: exit $RC, confirm [$(ctx confirm_verdict)]"
fi

new_case confirm-args
VERDICT_LINE=merged run_stub --confirm --repo o/r --head-branch impl/topic --session "$S"
if grep -q -- '--pr 7 .*--confirm' "$CASE/verdict-args.log"; then
    pass "--confirm runs merge-verdict.sh --confirm on the PR it resolved itself"
else
    fail "--confirm args: [$(cat "$CASE/verdict-args.log")]"
fi

# --- a merge seen at the verdict, and a confirm read that fails ----------------
#
# Verdict mode records the PR it read as MERGED, with its branch, in
# seen_merged. Confirm mode uses it only when GitHub gave it no answer.

SEEN="$URL impl/topic"
UNREADABLE=not-merged:confirm-unreadable

new_case seen-written
VERDICT_LINE=merged run_stub
if [ "$RC" -eq 0 ] && [ "$(ctx merge_verdict)" = merged ] && [ "$(ctx seen_merged)" = "$SEEN" ]; then
    pass "a merged verdict records the PR and branch it was read on"
else
    fail "seen-written: exit $RC, seen [$(ctx seen_merged)]"
fi

for line in "mergeable:squash:$HEAD" awaiting:review pending:checks error:execute:ci; do
    new_case seen-other-verdict
    ctx_set seen_merged "$SEEN"
    VERDICT_LINE="$line" run_stub
    if [ "$RC" -eq 0 ] && [ "$(ctx merge_verdict)" = "$line" ] && ! has seen_merged; then
        pass "a verdict of $line clears an earlier visit's seen_merged and records none"
    else
        fail "seen on $line: exit $RC, seen [$(ctx seen_merged)]"
    fi
done

new_case seen-lookup-failed
ctx_set seen_merged "$SEEN"
rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
VERDICT_LINE=merged run_stub
if [ "$(ctx merge_verdict)" = error:execute:status-read ] && ! has seen_merged; then
    pass "a verdict whose lookup failed clears seen_merged"
else
    fail "seen-lookup-failed: verdict [$(ctx merge_verdict)], seen [$(ctx seen_merged)]"
fi

new_case seen-clear-fails
ctx_set seen_merged "$SEEN"
ctx_set merge_verdict merged
KOTO_FAIL_REMOVE=seen_merged VERDICT_LINE="mergeable:squash:$HEAD" run_stub
if [ "$RC" -eq 70 ] && ! grep -q '^context add' "$CASE/calls.log" && [ ! -s "$CASE/verdict-args.log" ] \
    && ! has merge_verdict; then
    pass "a seen_merged that can't be cleared stops the step: exit 70, nothing written, the old verdict gone"
else
    fail "seen-clear-fails: exit $RC, verdict [$(ctx merge_verdict)]"
fi

new_case seen-write-fails
KOTO_FAIL_ADD=seen_merged VERDICT_LINE=merged run_stub
if [ "$RC" -eq 0 ] && [ "$(ctx merge_verdict)" = merged ] && ! has seen_merged; then
    pass "a seen_merged that can't be written changes nothing else: the verdict is recorded"
else
    fail "seen-write-fails: exit $RC, verdict [$(ctx merge_verdict)], seen [$(ctx seen_merged)]"
fi

confirm_stub() { run_stub --confirm --repo o/r --head-branch impl/topic --session "$S"; }

new_case confirm-seen
ctx_set seen_merged "$SEEN"
VERDICT_LINE=$UNREADABLE confirm_stub
if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = merged ] \
    && grep -q 'seen MERGED at the verdict.*the confirming read failed' <<<"$ERR"; then
    pass "--confirm: an unreadable confirm keeps the merge the verdict saw, and says which read it rests on"
else
    fail "--confirm seen: exit $RC, confirm [$(ctx confirm_verdict)]; $ERR"
fi

not_counted() { # not_counted <label> <seen_merged value, or empty>
    new_case confirm-not-counted
    [ -z "$2" ] || ctx_set seen_merged "$2"
    VERDICT_LINE=$UNREADABLE confirm_stub
    if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = not-merged:merge-not-observed ]; then
        pass "--confirm unreadable, $1: not-merged:merge-not-observed"
    else
        fail "--confirm unreadable, $1: exit $RC, confirm [$(ctx confirm_verdict)]"
    fi
}
not_counted "nothing seen" ""
not_counted "seen on another PR" "https://github.com/o/r/pull/8 impl/topic"
not_counted "seen in another repository" "https://github.com/o/other/pull/7 impl/topic"
not_counted "seen on another branch" "$URL impl/other"
not_counted "a record with no branch" "$URL"

new_case confirm-seen-answered
ctx_set seen_merged "$SEEN"
VERDICT_LINE=not-merged:merge-not-observed confirm_stub
if [ "$(ctx confirm_verdict)" = not-merged:merge-not-observed ]; then
    pass "--confirm: an answer other than MERGED wins over the merge seen before it"
else
    fail "--confirm answered: confirm [$(ctx confirm_verdict)]"
fi

# The lookup fails too, so nothing but the record names the PR: that PR is
# read, once, and an answer still wins.
new_case confirm-seen-no-lookup
ctx_set seen_merged "$SEEN"
rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
rm -f "$CASE/confirm.out"; echo 1 > "$CASE/confirm.rc"
run_real --confirm --repo O/R --head-branch impl/topic --session "$S"
if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = merged ] && [ "$(grep -c '^pr view 7 ' "$CASE/gh.log")" = 1 ]; then
    pass "--confirm: the lookup and the read both fail, and the merge seen on this branch counts"
else
    fail "--confirm no lookup: exit $RC, confirm [$(ctx confirm_verdict)], reads [$(grep '^pr view' "$CASE/gh.log")]"
fi

new_case confirm-seen-no-lookup-open
ctx_set seen_merged "$SEEN"
rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
echo '{"state":"OPEN"}' > "$CASE/confirm.out"
run_real --confirm --repo o/r --head-branch impl/topic --session "$S"
if [ "$RC" -eq 0 ] && [ "$(ctx confirm_verdict)" = not-merged:merge-not-observed ]; then
    pass "--confirm: the lookup fails and the recorded PR reads OPEN: not merged"
else
    fail "--confirm no lookup, open: exit $RC, confirm [$(ctx confirm_verdict)]"
fi

for seen in "" "https://github.com/o/other/pull/7 impl/topic" "$URL impl/other"; do
    new_case confirm-no-lookup-foreign
    [ -z "$seen" ] || ctx_set seen_merged "$seen"
    rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
    VERDICT_LINE=merged confirm_stub
    if [ "$RC" -eq 1 ] && ! has confirm_verdict && [ ! -s "$CASE/verdict-args.log" ]; then
        pass "--confirm: the lookup fails and the record is [$seen]: nothing confirmed"
    else
        fail "--confirm no lookup, [$seen]: exit $RC, confirm [$(ctx confirm_verdict)]"
    fi
done

# A lookup that answered, and found no PR of this run's, is not a failed read.
new_case confirm-seen-none-owned
ctx_set seen_merged "$SEEN"
echo '[]' > "$CASE/list.out"
VERDICT_LINE=merged confirm_stub
if [ "$RC" -eq 1 ] && ! has confirm_verdict; then
    pass "--confirm: a lookup that finds no owned PR confirms nothing, whatever was seen"
else
    fail "--confirm none owned: exit $RC, confirm [$(ctx confirm_verdict)]"
fi

# --- a failing context write --------------------------------------------------

new_case write-fails
ctx_set expected_head "$HEAD"
KOTO_FAIL_ADD=merge_verdict VERDICT_LINE="awaiting:review" run_stub
if [ "$RC" -eq 70 ]; then
    pass "a failing context write exits 70"
else
    fail "write failure: exit $RC"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
