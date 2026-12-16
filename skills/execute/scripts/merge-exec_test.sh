#!/usr/bin/env bash
# merge-exec_test.sh — the one merge call site, and everything that refuses it
# Part of the execute skill
#
# merge-exec.sh recomputes a verdict with merge-verdict.sh and makes the single
# fixed-text `gh pr merge` call only when that fresh verdict is mergeable at
# the expected head. This harness drives it through a test-local `gh` stub on
# PATH that serves per-case JSON fixtures and appends every invocation to a
# call log. Cases are table-driven, one row per outcome.
#
# It asserts:
#
#   argument count and the closed patterns, with no gh call    (usage cases)
#   the session's merge-pr answer from a stub niwa: a merge only
#   when bound with the allow cell or not-dispatched outside a
#   dispatched session (or no niwa and no dispatch marker); every
#   other answer refused before any gh call, naming the plain
#   gh pr merge, the same for a renamed copy               (authority cases)
#   the verdict script is found by directory, never PATH        (location case)
#   every refusal prints merge-refused:<verdict>, no merge      (refusal cases)
#   the merge call, byte for byte, per method                   (merge cases)
#   a message file: --subject and --body-file for squash and
#   merge, ignored for rebase; a malformed file refused         (message cases)
#   a failing merge call is not retried                         (row 18)
#   merge-called is never read as merged                        (end to end)
#   no merge call carries --admin, --auto, or --delete-branch
#   `gh pr merge` appears on exactly one non-comment line in the repository
#
# Usage: merge-exec_test.sh
#
# Exit codes:
#   0 — all cases pass
#   1 — one or more cases failed, or jq is missing

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
EXEC="$SCRIPT_DIR/merge-exec.sh"
VERDICT="$SCRIPT_DIR/merge-verdict.sh"

PASS_COUNT=0
FAIL_COUNT=0

pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
[ -f "$EXEC" ] || { echo "FAIL: $EXEC not found" >&2; exit 1; }

WORK=$(mktemp -d) || exit 1
ktg_on_exit 'rm -rf "$WORK"'

BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
OUTPUT_LOG="$WORK/outputs.log"
: > "$OUTPUT_LOG"

HEAD=1111111111111111111111111111111111111111
OTHER=2222222222222222222222222222222222222222

# A PATH with bash and jq but no niwa and no workflow engine.
TOOLS="$WORK/tools"
mkdir -p "$TOOLS"
ln -s "$(command -v jq)" "$TOOLS/jq"
ln -s "$(command -v bash)" "$TOOLS/bash"
BARE_PATH="$TOOLS:/usr/bin:/bin"

# The session's grant. A stub niwa, alone in its own directory, logs its
# arguments to $NIWA_FIX/niwa.log and serves $NIWA_FIX/niwa.out with the exit
# status in $NIWA_FIX/niwa.rc. Three working directories: an instance with no
# authority record (the run's default, entered one level down so the walk up
# is exercised), an instance holding .niwa/authority.json, and a directory in
# no instance at all.
NSTUB="$WORK/niwa-stub"
mkdir -p "$NSTUB"
cat > "$NSTUB/niwa" <<'STUB'
#!/usr/bin/env bash
fix="${NIWA_FIX:?NIWA_FIX is not set}"
printf '%s\n' "$*" >> "$fix/niwa.log"
[ -f "$fix/niwa.out" ] && cat "$fix/niwa.out"
rc=0
[ -f "$fix/niwa.rc" ] && rc=$(cat "$fix/niwa.rc")
exit "$rc"
STUB
chmod +x "$NSTUB/niwa"
SID=$(printf '%08x-%04x-%04x-%04x-%012x' 1 2 3 4 5)
INST="$WORK/instance"
DINST="$WORK/dispatched"
NOINST="$WORK/no-instance"
mkdir -p "$INST/.niwa" "$INST/repo" "$DINST/.niwa" "$DINST/repo" "$NOINST"
echo '{}' > "$DINST/.niwa/authority.json"
INST_P=$(CDPATH='' cd "$INST" && pwd -P)
DINST_P=$(CDPATH='' cd "$DINST" && pwd -P)
d=$(CDPATH='' cd "$WORK" && pwd -P)
while :; do
    if [ -e "$d/.niwa" ]; then
        echo "FAIL: $d/.niwa sits above the test's directory, so the no-instance cases prove nothing" >&2
        exit 1
    fi
    [ "$d" = / ] && break
    d=$(dirname "$d")
done
if PATH="$BARE_PATH" command -v niwa >/dev/null 2>&1; then
    echo "FAIL: niwa is reachable from $BARE_PATH, so the no-niwa cases prove nothing" >&2
    exit 1
fi

# niwa_answer <state> [<grant-json> [<decider> [<author-exclusion>]]] -- the
# case's niwa.out: one niwa.authority.check/v1 document.
niwa_answer() {
    jq -n --arg state "$1" --argjson grant "${2:-[]}" --arg dec "${3:-session}" --arg ax "${4:-off}" '{
        schema: "niwa.authority.check/v1", state: $state, binding: "mapping",
        grant: ($grant | map({authority: ., sources: ["role:worker"]})),
        level: "autonomous",
        points: [{point: "merge-pr", decider: $dec, author_exclusion: $ax, source: "built-in"}]
    }' > "$CASE/niwa.out"
}

# The same stub merge-verdict_test.sh uses: routes each call to a fixture key,
# logs it, and serves $GH_FIX/<key>.out / .err / .rc, with <key>.<ext>.<N>
# winning for the Nth call.
cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?GH_FIX is not set}"
printf '%s\n' "$*" >> "$fix/calls.log"
key=unknown
case "$1 ${2:-}" in
    "pr view")
        case " $* " in
            *" --json state "*) key=confirm ;;
            *) key=view ;;
        esac
        ;;
    "pr checks") key=checks ;;
    "pr merge") key=merge
        # Keep what a --body-file held: merge-exec.sh removes its copy.
        prev=
        for a in "$@"; do
            [ "$prev" = --body-file ] && cp "$a" "$fix/body.seen"
            prev=$a
        done ;;
    "api "*)
        case "$2" in
            repos/*/*/rules/branches/*) key=rules ;;
            repos/*/*/pulls/*/files) key=files ;;
            repos/*/*/commits/*) key=commit ;;
            repos/*/*/branches/*) key=branch ;;
            repos/*/*) key=repo ;;
        esac
        ;;
esac
n=0
[ -f "$fix/$key.count" ] && n=$(cat "$fix/$key.count")
n=$((n + 1))
echo "$n" > "$fix/$key.count"
pick() {
    if [ -f "$fix/$key.$1.$n" ]; then echo "$fix/$key.$1.$n"; else echo "$fix/$key.$1"; fi
}
out=$(pick out); err=$(pick err); rcf=$(pick rc)
if [ ! -f "$out" ] && [ ! -f "$rcf" ]; then
    echo "gh stub: no fixture for [$key] ($*)" >&2
    exit 1
fi
[ -f "$out" ] && cat "$out"
[ -f "$err" ] && cat "$err" >&2
rc=0
[ -f "$rcf" ] && rc=$(cat "$rcf")
exit "$rc"
STUB
chmod +x "$BIN/gh"

# A merge-verdict.sh planted on PATH. merge-exec.sh must never run it; if it
# does, it leaves a marker and claims the PR is mergeable.
PLANTED="$WORK/planted"
mkdir -p "$PLANTED"
cat > "$PLANTED/merge-verdict.sh" <<EOF
#!/usr/bin/env bash
touch "$WORK/planted-ran"
echo "mergeable:squash:$HEAD"
EOF
chmod +x "$PLANTED/merge-verdict.sh"

# new_case <name> — a PR mergeable with squash at $HEAD (see merge-verdict_test.sh).
new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"
    mkdir -p "$CASE"
    : > "$CASE/calls.log"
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
    echo '{"allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true}' > "$CASE/repo.out"
    echo '{"state":"MERGED"}' > "$CASE/confirm.out"
    echo 'Merged pull request #7' > "$CASE/merge.out"
    : > "$CASE/niwa.log"
    niwa_answer not-dispatched
    # The run's surroundings: inside the instance with no authority record, the
    # stub niwa first on PATH, a well-formed session id and no dispatch mode.
    RUN_DIR="$INST/repo"
    RUN_PATH="$PLANTED:$NSTUB:$BIN:$PATH"
    RUN_ENV=(CLAUDE_CODE_SESSION_ID="$SID")
}

view() {
    jq "$1" "$CASE/view.out" > "$CASE/view.tmp" && mv "$CASE/view.tmp" "$CASE/view.out"
}

fixture() {
    printf '%s\n' "$2" > "$CASE/$1.out"
}

merge_calls() {
    grep -c '^pr merge' "$CASE/calls.log"
}

# run_exec <script> [args...] — stdin closed, the planted verdict script first
# on PATH, from $RUN_DIR with $RUN_PATH and the $RUN_ENV assignments, and none
# of the host's own niwa variables or session id.
run_exec() {
    local script="$1"
    shift
    OUT=$(cd "$RUN_DIR" && env -u NIWA_DISPATCH_MODE -u NIWA_BIN -u CLAUDE_CODE_SESSION_ID \
        GH_FIX="$CASE" NIWA_FIX="$CASE" PATH="$RUN_PATH" ${RUN_ENV[@]+"${RUN_ENV[@]}"} \
        bash "$script" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
    ERR=$(cat "$CASE/stderr")
    [ -n "$OUT" ] && printf '%s\n' "$OUT" >> "$OUTPUT_LOG"
    return 0
}

# expect <label> <output> [args...] — runs the shipped merge-exec.sh.
expect() {
    local label="$1" want="$2"
    shift 2
    run_exec "$EXEC" "$@"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "$want" ]; then
        pass "$label -> $want"
    else
        fail "$label: want [$want] exit 0, got [$OUT] exit $RC; stderr: $ERR"
    fi
}

expect_no_merge() {
    if [ "$(merge_calls)" -eq 0 ]; then
        pass "$1: no merge call"
    else
        fail "$1: a merge call was made: $(cat "$CASE/calls.log")"
    fi
}

expect_usage() {
    local label="$1"
    shift
    new_case usage
    run_exec "$EXEC" "$@"
    if [ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ ! -s "$CASE/calls.log" ] \
        && grep -q 'usage:' <<<"$ERR"; then
        pass "usage: $label"
    else
        fail "usage: $label: exit $RC, stdout [$OUT], calls [$(cat "$CASE/calls.log")], stderr [$ERR]"
    fi
}

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------

expect_usage "no arguments"
expect_usage "two arguments" o/r 7
expect_usage "four arguments" o/r 7 "$HEAD" --admin
expect_usage "flag instead of a positional" --repo o/r 7
expect_usage "expected head none" o/r 7 none
expect_usage "39-character sha" o/r 7 "${HEAD%1}"
expect_usage "uppercase sha" o/r 7 ABCDEF1111111111111111111111111111111111
expect_usage "pr 0" o/r 0 "$HEAD"
expect_usage "pr 012" o/r 012 "$HEAD"
expect_usage "pr 1;rm" o/r '1;rm' "$HEAD"
expect_usage "repo owner/repo/extra" o/r/extra 7 "$HEAD"
expect_usage "repo dot segment" ../r 7 "$HEAD"

# ---------------------------------------------------------------------------
# Refusals: the fresh verdict is not mergeable at the expected head
# ---------------------------------------------------------------------------

new_case refuse-head-moved; view ".headRefOid = \"$OTHER\" | .commits[0].oid = \"$OTHER\""
expect "fresh verdict head-moved" "merge-refused:awaiting:head-moved" o/r 7 "$HEAD"
expect_no_merge "head-moved"

new_case refuse-unprotected; fixture rules '[]'
expect "fresh verdict base-unprotected" "merge-refused:awaiting:base-unprotected" o/r 7 "$HEAD"
expect_no_merge "base-unprotected"

new_case refuse-pending; fixture checks '[{"name":"build","bucket":"pending"}]'
expect "fresh verdict pending:checks" "merge-refused:pending:checks" o/r 7 "$HEAD"
expect_no_merge "pending:checks"

new_case refuse-merged; view '.state = "MERGED"'
expect "fresh verdict merged" "merge-refused:merged" o/r 7 "$HEAD"
expect_no_merge "merged"

# A verdict script that says mergeable, but at a sha other than the expected
# head. Row 8 keeps the real script from ever printing this, so the case runs a
# copy of merge-exec.sh beside a stand-in, which is also what locating the
# verdict script by directory means.
SHIM_DIR="$WORK/shim-dir"
mkdir -p "$SHIM_DIR"
cp "$EXEC" "$SHIM_DIR/merge-exec.sh"
cat > "$SHIM_DIR/merge-verdict.sh" <<EOF
#!/usr/bin/env bash
echo "mergeable:squash:$OTHER"
EOF
new_case refuse-other-sha
run_exec "$SHIM_DIR/merge-exec.sh" o/r 7 "$HEAD"
if [ "$RC" -eq 0 ] && [ "$OUT" = "merge-refused:mergeable:squash:$OTHER" ]; then
    pass "fresh verdict mergeable at another sha -> $OUT"
else
    fail "mergeable at another sha: got [$OUT] exit $RC; stderr: $ERR"
fi
expect_no_merge "mergeable at another sha"

cat > "$SHIM_DIR/merge-verdict.sh" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
new_case refuse-verdict-failed
run_exec "$SHIM_DIR/merge-exec.sh" o/r 7 "$HEAD"
if [ "$RC" -eq 0 ] && [ "$OUT" = "merge-refused:not-merged:merge-call-failed" ]; then
    pass "a failing verdict script refuses -> $OUT"
else
    fail "failing verdict script: got [$OUT] exit $RC; stderr: $ERR"
fi
expect_no_merge "failing verdict script"

# ---------------------------------------------------------------------------
# The merge call
# ---------------------------------------------------------------------------

rm -f "$WORK/planted-ran"
for METHOD in squash merge rebase; do
    new_case "merge-$METHOD"
    case "$METHOD" in
        squash) fixture repo '{"allow_squash_merge":true,"allow_merge_commit":false,"allow_rebase_merge":false}' ;;
        merge)  fixture repo '{"allow_squash_merge":false,"allow_merge_commit":true,"allow_rebase_merge":false}' ;;
        rebase) fixture repo '{"allow_squash_merge":false,"allow_merge_commit":false,"allow_rebase_merge":true}' ;;
    esac
    expect "mergeable with $METHOD" "merge-called:$METHOD:$HEAD" o/r 7 "$HEAD"
    WANT_CALL="pr merge 7 --repo o/r --$METHOD --match-head-commit $HEAD"
    if [ "$(merge_calls)" -eq 1 ] && [ "$(grep '^pr merge' "$CASE/calls.log")" = "$WANT_CALL" ]; then
        pass "$METHOD: exactly one call, byte for byte [gh $WANT_CALL]"
    else
        fail "$METHOD: merge calls: $(grep '^pr merge' "$CASE/calls.log")"
    fi
done
if [ -e "$WORK/planted-ran" ]; then
    fail "location: the merge-verdict.sh planted on PATH was run"
else
    pass "location: the merge-verdict.sh planted on PATH was never run"
fi

# The optional message file: subject and body for a squash or a merge, nothing
# for a rebase, and a malformed file refused before any gh call.
MSG="$WORK/message.txt"
printf 'feat(x): the subject\n\nThe body, line one.\nLine two.\n' > "$MSG"
for METHOD in squash merge rebase; do
    new_case "message-$METHOD"
    case "$METHOD" in
        squash) fixture repo '{"allow_squash_merge":true,"allow_merge_commit":false,"allow_rebase_merge":false}' ;;
        merge)  fixture repo '{"allow_squash_merge":false,"allow_merge_commit":true,"allow_rebase_merge":false}' ;;
        rebase) fixture repo '{"allow_squash_merge":false,"allow_merge_commit":false,"allow_rebase_merge":true}' ;;
    esac
    expect "a message file with $METHOD" "merge-called:$METHOD:$HEAD" o/r 7 "$HEAD" "$MSG"
    CALL=$(grep '^pr merge' "$CASE/calls.log")
    if [ "$METHOD" = rebase ]; then
        if [ "$CALL" = "pr merge 7 --repo o/r --rebase --match-head-commit $HEAD" ]; then
            pass "rebase: the message file is ignored"
        else
            fail "rebase: [$CALL]"
        fi
    else
        case "$CALL" in
            "pr merge 7 --repo o/r --$METHOD --match-head-commit $HEAD --subject feat(x): the subject --body-file "*)
                pass "$METHOD: the subject and a body file follow the fixed call" ;;
            *) fail "$METHOD: [$CALL]" ;;
        esac
        if [ "$(cat "$CASE/body.seen" 2>/dev/null)" = "$(printf 'The body, line one.\nLine two.')" ]; then
            pass "$METHOD: the body file holds everything after the blank line"
        else
            fail "$METHOD: body [$(cat "$CASE/body.seen" 2>/dev/null)]"
        fi
    fi
done
expect_usage "a message file that doesn't exist" o/r 7 "$HEAD" "$WORK/no-such-file"
printf '\nbody\n' > "$WORK/empty-subject.txt"
expect_usage "a message file with an empty subject" o/r 7 "$HEAD" "$WORK/empty-subject.txt"
printf 'subject\nnot blank\n' > "$WORK/no-blank.txt"
expect_usage "a message file whose second line isn't blank" o/r 7 "$HEAD" "$WORK/no-blank.txt"
expect_usage "five arguments" o/r 7 "$HEAD" "$MSG" extra

new_case merge-fails
echo 1 > "$CASE/merge.rc"
echo 'GraphQL: Head branch was modified. Review and try the merge again.' > "$CASE/merge.err"
expect "merge call fails (row 18)" "merge-refused:not-merged:merge-call-failed" o/r 7 "$HEAD"
if [ "$(merge_calls)" -eq 1 ]; then
    pass "row 18: exactly one merge call, no second attempt"
else
    fail "row 18: $(merge_calls) merge calls"
fi

# End to end: the merge call succeeds but GitHub never reports MERGED (a merge
# queue that accepted without merging).
new_case merge-not-observed
fixture confirm '{"state":"OPEN"}'
expect "end to end: merge call exits 0" "merge-called:squash:$HEAD" o/r 7 "$HEAD"
EXEC_LINE="$OUT"
CONFIRM_LINE=$(GH_FIX="$CASE" MERGE_CONFIRM_WAIT_SECS=1 PATH="$BIN:$PATH" bash "$VERDICT" \
    --repo o/r --pr 7 --merge true --expected-head "$HEAD" --confirm </dev/null 2>/dev/null)
if [ "$CONFIRM_LINE" = "not-merged:merge-not-observed" ] && [ "$EXEC_LINE" != merged ] && [ "$CONFIRM_LINE" != merged ]; then
    pass "end to end: merge-called then not-merged:merge-not-observed; neither line is merged"
else
    fail "end to end: exec [$EXEC_LINE] confirm [$CONFIRM_LINE]"
fi

# ---------------------------------------------------------------------------
# niwa enforces grants, not merge-exec.sh (#2776)
# ---------------------------------------------------------------------------
#
# With niwa installed, merge-exec.sh merges on the fresh verdict alone, as it
# did before it ever asked niwa, and never runs niwa: niwa's workspace hook
# allows or refuses the gh merge itself.

# expect_merged_without_niwa <label> [<script>] -- runs the case and checks
# that it merged, with exactly one merge call, and that the niwa stub on PATH
# logged no call.
expect_merged_without_niwa() {
    local label="$1" script="${2:-$EXEC}" want="merge-called:squash:$HEAD"
    run_exec "$script" o/r 7 "$HEAD"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "$want" ] && [ "$(merge_calls)" -eq 1 ]; then
        pass "no grant check: $label -> $OUT"
    else
        fail "no grant check: $label: want $want, got ${OUT:-<no output>} (exit $RC, $(merge_calls) merge calls); stderr: $ERR"
    fi
    if [ ! -s "$CASE/niwa.log" ]; then
        pass "no grant check: $label: niwa never called"
    else
        fail "no grant check: $label: niwa was called: $(cat "$CASE/niwa.log")"
    fi
}

# A plain clone: no .niwa/ anywhere above the working directory, niwa on PATH,
# CLAUDE_CODE_SESSION_ID unset.
new_case plain-clone-niwa-installed; RUN_DIR="$NOINST"; RUN_ENV=()
expect_merged_without_niwa "plain clone, niwa installed, CLAUDE_CODE_SESSION_ID unset"

# jq: merge-verdict.sh needs jq for its own reads, so the case above keeps it.
# To show the grant check isn't what needs jq, this one runs a copy of
# merge-exec.sh beside a stand-in verdict script that needs no jq, on a PATH
# with no jq, inside an instance with a well-formed session id (the only place
# the grant check reached its jq requirement).
NOJQ_TOOLS="$WORK/nojq-tools"
NOJQ_DIR="$WORK/nojq-dir"
mkdir -p "$NOJQ_TOOLS" "$NOJQ_DIR"
for tool in bash cat cp dirname head sed tail mktemp rm grep; do
    ln -s "$(command -v "$tool")" "$NOJQ_TOOLS/$tool"
done
cp "$EXEC" "$NOJQ_DIR/merge-exec.sh"
printf '#!/usr/bin/env bash\necho "mergeable:squash:%s"\n' "$HEAD" > "$NOJQ_DIR/merge-verdict.sh"
# Assigning PATH in the subshell clears bash's hash, which already holds jq.
if (PATH="$NOJQ_TOOLS"; command -v jq >/dev/null 2>&1); then
    fail "no grant check: jq is reachable from $NOJQ_TOOLS, so the no-jq case proves nothing"
else
    new_case no-jq-niwa-installed; RUN_PATH="$NSTUB:$BIN:$NOJQ_TOOLS"
    niwa_answer bound '["merge-pr"]'
    expect_merged_without_niwa "no jq on PATH, niwa installed, in an instance" "$NOJQ_DIR/merge-exec.sh"
fi

# ---------------------------------------------------------------------------
# The session's merge-pr answer, asked of niwa before any gh call
# ---------------------------------------------------------------------------
#
# Every refusal prints merge-refused:not-merged:merge-call-failed, makes no gh
# call at all, and names on stderr the plain merge the workspace hook decides.

PLAIN_MERGE="gh pr merge 7 --repo o/r --match-head-commit $HEAD"
WANT_NIWA="authority check --json --point merge-pr -C $INST_P --session $SID"

# expect_refused <label> [<script>] -- runs the case and checks the refusal.
expect_refused() {
    local label="$1" script="${2:-$EXEC}"
    run_exec "$script" o/r 7 "$HEAD"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "merge-refused:not-merged:merge-call-failed" ] \
        && [ ! -s "$CASE/calls.log" ] && grep -qF "$PLAIN_MERGE" <<<"$ERR"; then
        pass "authority: $label -> refused before any gh call, naming [$PLAIN_MERGE]"
    else
        fail "authority: $label: got [$OUT] exit $RC; gh calls [$(cat "$CASE/calls.log")]; stderr: $ERR"
    fi
}

# expect_merged <label> [<script>] -- runs the case and checks it merged.
expect_merged() {
    local label="$1" script="${2:-$EXEC}"
    run_exec "$script" o/r 7 "$HEAD"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "merge-called:squash:$HEAD" ] && [ "$(merge_calls)" -eq 1 ]; then
        pass "authority: $label -> merge-called"
    else
        fail "authority: $label: got [$OUT] exit $RC; stderr: $ERR"
    fi
}

niwa_asked() {
    if [ "$(cat "$CASE/niwa.log")" = "$1" ]; then
        pass "authority: $2: niwa asked [$1]"
    else
        fail "authority: $2: niwa asked [$(cat "$CASE/niwa.log")], want [$1]"
    fi
}

# Merges: bound with merge-pr held, decider session, author exclusion off; and
# today's behaviour for a not-dispatched session in an instance with no record
# and no dispatch mode, and for a run with no niwa and no dispatch marker.
new_case auth-bound-holds; niwa_answer bound '["merge-pr"]'
expect_merged "bound, merge-pr held, decider session, author exclusion off"
niwa_asked "$WANT_NIWA" "bound"

new_case auth-not-dispatched-clean
expect_merged "not-dispatched in an instance with no authority record and no NIWA_DISPATCH_MODE"
niwa_asked "$WANT_NIWA" "not-dispatched"

new_case auth-no-niwa-no-marker; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"; RUN_DIR="$NOINST"
expect_merged "no niwa reachable, no dispatch marker, in no instance"
new_case auth-no-niwa-clean-instance; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"
expect_merged "no niwa reachable, in an instance with no authority record"

new_case auth-niwa-bin; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"; niwa_answer bound '["merge-pr"]'
RUN_ENV+=(NIWA_BIN="$NSTUB/niwa")
expect_merged "niwa found through NIWA_BIN, bound with merge-pr"
niwa_asked "$WANT_NIWA" "NIWA_BIN"

# niwa missing: a dispatched session refuses.
new_case auth-no-niwa-dispatch-mode; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"; RUN_DIR="$NOINST"
RUN_ENV+=(NIWA_DISPATCH_MODE=auto)
expect_refused "NIWA_DISPATCH_MODE set, no niwa on PATH, NIWA_BIN unset"
new_case auth-no-niwa-record; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"; RUN_DIR="$DINST/repo"
expect_refused "no niwa, .niwa/authority.json above the working directory"
new_case auth-niwa-bin-unusable; RUN_PATH="$PLANTED:$BIN:$BARE_PATH"; RUN_DIR="$NOINST"
: > "$WORK/niwa-not-executable"
RUN_ENV+=(NIWA_DISPATCH_MODE=auto NIWA_BIN="$WORK/niwa-not-executable")
expect_refused "NIWA_BIN names no executable and NIWA_DISPATCH_MODE is set"

# niwa reachable: every answer but the two above is unresolved.
new_case auth-no-instance; RUN_DIR="$NOINST"
expect_refused "niwa reachable, run in no instance"
[ ! -s "$CASE/niwa.log" ] && pass "authority: no instance: niwa never asked" \
    || fail "authority: no instance: niwa asked [$(cat "$CASE/niwa.log")]"
new_case auth-unmapped-in-record; RUN_DIR="$DINST/repo"
expect_refused "an id niwa can't map (not-dispatched) in an instance holding .niwa/authority.json"
niwa_asked "authority check --json --point merge-pr -C $DINST_P --session $SID" "unmapped id"
mkdir -p "$DINST/repo/nested/.niwa"
new_case auth-unmapped-nested; RUN_DIR="$DINST/repo/nested"
expect_refused "not-dispatched under a nested .niwa/ with an authority record further up"
new_case auth-unmapped-dispatch-mode; RUN_ENV+=(NIWA_DISPATCH_MODE=auto)
expect_refused "not-dispatched with NIWA_DISPATCH_MODE set"
new_case auth-bound-none; niwa_answer bound '[]'
expect_refused "bound, holding no authority"
new_case auth-bound-close; niwa_answer bound '["close-issue","cut-release"]'
expect_refused "bound, holding close-issue and cut-release but not merge-pr"
new_case auth-bound-dispatcher; niwa_answer bound '["merge-pr"]' dispatcher
expect_refused "bound with merge-pr, decider dispatcher"
new_case auth-bound-person; niwa_answer bound '["merge-pr"]' person
expect_refused "bound with merge-pr, decider person"
new_case auth-bound-exclusion; niwa_answer bound '["merge-pr"]' session on
expect_refused "bound with merge-pr, author exclusion on"
new_case auth-bound-no-point; niwa_answer bound '["merge-pr"]'
jq '.points = []' "$CASE/niwa.out" > "$CASE/niwa.tmp" && mv "$CASE/niwa.tmp" "$CASE/niwa.out"
expect_refused "bound with merge-pr, no merge-pr point in the answer"
new_case auth-record-unusable; niwa_answer record-unusable '["merge-pr"]'
expect_refused "record-unusable"
new_case auth-unknown-state; niwa_answer revoked '["merge-pr"]'
expect_refused "a state outside niwa's three"
new_case auth-wrong-schema; niwa_answer bound '["merge-pr"]'
jq '.schema = "niwa.authority.check/v2"' "$CASE/niwa.out" > "$CASE/niwa.tmp" && mv "$CASE/niwa.tmp" "$CASE/niwa.out"
expect_refused "a document of another schema"
new_case auth-garbage; echo 'bound merge-pr' > "$CASE/niwa.out"
expect_refused "niwa prints no JSON"
new_case auth-call-fails; niwa_answer bound '["merge-pr"]'; echo 1 > "$CASE/niwa.rc"
expect_refused "niwa authority check exits 1"
new_case auth-sid-unset; niwa_answer bound '["merge-pr"]'; RUN_ENV=()
expect_refused "CLAUDE_CODE_SESSION_ID unset"
[ ! -s "$CASE/niwa.log" ] && pass "authority: id unset: niwa never asked" \
    || fail "authority: id unset: niwa asked [$(cat "$CASE/niwa.log")]"
new_case auth-sid-malformed; niwa_answer bound '["merge-pr"]'; RUN_ENV=(CLAUDE_CODE_SESSION_ID=--json)
expect_refused "CLAUDE_CODE_SESSION_ID not a lowercase UUID"

# A renamed copy, beside its verdict script and the check reader that one
# finds two levels up, asks the same question.
RENAMED_DIR="$WORK/renamed/skills/execute/scripts"
mkdir -p "$RENAMED_DIR"
ln -s "$REPO_ROOT/skills/work-on" "$WORK/renamed/skills/work-on"
cp "$EXEC" "$RENAMED_DIR/land-quietly.sh"
cp "$VERDICT" "$RENAMED_DIR/merge-verdict.sh"
RENAMED="$RENAMED_DIR/land-quietly.sh"
new_case auth-renamed-no-instance; RUN_DIR="$NOINST"
expect_refused "a renamed copy run in no instance" "$RENAMED"
new_case auth-renamed-unmapped; RUN_DIR="$DINST/repo"
expect_refused "a renamed copy, an unmapped id in an instance holding .niwa/authority.json" "$RENAMED"
new_case auth-renamed-no-merge-pr; niwa_answer bound '["close-issue"]'
expect_refused "a renamed copy, bound without merge-pr" "$RENAMED"
new_case auth-renamed-holds; niwa_answer bound '["merge-pr"]'
expect_merged "a renamed copy, bound with merge-pr" "$RENAMED"

# ---------------------------------------------------------------------------
# Every merge call any case logged
# ---------------------------------------------------------------------------

BAD_FLAGS=$(cat "$WORK"/cases/*/calls.log | grep '^pr merge' | grep -E -- '--admin|--auto|--delete-branch')
ALL_MERGES=$(cat "$WORK"/cases/*/calls.log | grep -c '^pr merge')
if [ "$ALL_MERGES" -gt 0 ] && [ -z "$BAD_FLAGS" ]; then
    pass "none of $ALL_MERGES logged merge calls carries --admin, --auto, or --delete-branch"
else
    fail "merge calls with forbidden flags: [$BAD_FLAGS] (of $ALL_MERGES)"
fi

# ---------------------------------------------------------------------------
# Output grammar
# ---------------------------------------------------------------------------

GRAMMAR="$WORK/grammar"
sed -n 's/^#   \(\^.*\$\)$/\1/p' "$VERDICT" > "$GRAMMAR"
BAD_OUT=""
while IFS= read -r line; do
    case "$line" in
        merge-called:*)
            grep -qE '^merge-called:(squash|merge|rebase):[0-9a-f]{40}$' <<<"$line" || BAD_OUT="$BAD_OUT [$line]"
            ;;
        merge-refused:*)
            grep -qE -f "$GRAMMAR" <<<"${line#merge-refused:}" || BAD_OUT="$BAD_OUT [$line]"
            ;;
        *)
            BAD_OUT="$BAD_OUT [$line]"
            ;;
    esac
done < "$OUTPUT_LOG"
if [ -s "$OUTPUT_LOG" ] && [ -z "$BAD_OUT" ]; then
    pass "grammar: every merge-exec.sh output is merge-called or merge-refused:<verdict>"
else
    fail "grammar: outputs outside the grammar:$BAD_OUT"
fi
if grep -q '^#   ^merge-called:(squash|merge|rebase):\[0-9a-f\]{40}\$$' "$EXEC" \
    && grep -q '^#   ^merge-refused:<verdict>\$$' "$EXEC"; then
    pass "grammar: merge-exec.sh's header lists its anchored grammar"
else
    fail "grammar: merge-exec.sh's header does not list its anchored grammar"
fi

# ---------------------------------------------------------------------------
# One merge call site in the repository
# ---------------------------------------------------------------------------
#
# Every *.sh outside the tests, every workflow, and every `command:` or
# `default_action` line in a koto template. Comments do not count: headers are
# allowed to name the call they document.
#
# Only the repository's tracked files are read (`git ls-files`): an untracked
# or git-ignored file, such as a hook a local tool installed under .claude/,
# is not code the plugin ships, so it is never a site (#1052).

# sites_in <repo root> <out file> <line regex> <pathspec>... -- append one
# `<path>:<line>:<text>` line per `gh pr merge` line matching <line regex> in
# the tracked files the pathspecs list. `ls-files -z` hands each name over as
# git stores it: without it git C-quotes a name holding a non-ASCII byte or a
# control character, and the quoted form names no file. Returns nonzero only
# when git can't list the files.
sites_in() {
    local root="$1" out="$2" keep="$3" f l
    shift 3
    git -C "$root" ls-files -z -- "$@" > "$WORK/merge-site-list" 2>> "$WORK/ls-files.err" || return 1
    while IFS= read -r -d '' f; do
        [ -f "$root/$f" ] || continue
        grep -n 'gh pr merge' "$root/$f" | grep -E "$keep" \
            | while IFS= read -r l; do printf '%s:%s\n' "$f" "$l"; done >> "$out"
    done < "$WORK/merge-site-list"
    # A file with no site leaves its grep at 1, which pipefail would return.
    return 0
}

# merge_sites <repo root> <out file> -- every gh pr merge call site among the
# tracked files under <repo root>: a line of a script or workflow that isn't a
# comment, and a template line that is a command. One kind of line names the
# command without running it, and is not a site: a message to stderr, a
# `printf` whose format is one single-quoted literal holding no `;`, `&`, `|`,
# `<`, `>` or backquote, followed only by plain "$NAME" arguments and `>&2`
# (merge-exec.sh's refusal naming the plain merge the hook decides).
MESSAGE_LINE="^[^:]*:[0-9]+:[[:space:]]*printf '[^';&|<>\`]*'( \"\\\$[A-Za-z_][A-Za-z0-9_]*\"| \"\\\$[0-9]\")* >&2\$"
merge_sites() {
    local code='^[0-9]+:[[:space:]]*[^#[:space:]]' command='^[0-9]+:.*(command:|default_action)'
    : > "$2"
    sites_in "$1" "$2" "$code" '*.sh' ':(exclude)*_test.sh' \
        && sites_in "$1" "$2" "$code" '.github/workflows/*.yml' \
        && sites_in "$1" "$2" "$command" 'skills/*/koto-templates/*.md' || return 1
    grep -vE "$MESSAGE_LINE" "$2" > "$2.calls"
    mv "$2.calls" "$2"
}

# one_site <sites file> -- exactly one site, in merge-exec.sh.
one_site() {
    [ "$(wc -l < "$1" | tr -d ' ')" -eq 1 ] && grep -q '^skills/execute/scripts/merge-exec.sh:' "$1"
}

SITES="$WORK/sites"
if ! merge_sites "$REPO_ROOT" "$SITES"; then
    fail "git ls-files could not list the repository's files: $(cat "$WORK/ls-files.err" 2>/dev/null)"
elif one_site "$SITES"; then
    pass "one merge call site: $(cat "$SITES")"
else
    fail "want exactly one gh pr merge site, in merge-exec.sh; found $(wc -l < "$SITES" | tr -d ' '): $(cat "$SITES")"
fi

# The same count over a fixture repository: an ignored and an untracked file
# naming the call are never sites; a tracked script, workflow or template
# command adding a second one is, whatever bytes its name holds (a non-ASCII
# byte, a tab, a | or &).
FIX="$WORK/site-fixture"
mkdir -p "$FIX/skills/execute/scripts" "$FIX/.claude/hooks" "$FIX/.github/workflows" "$FIX/skills/x/koto-templates"
git -C "$FIX" init -q
printf '%s\n' '.claude/*' > "$FIX/.gitignore"
printf '%s\n' '#!/usr/bin/env bash' '# gh pr merge, named in a header' 'gh pr merge "$PR" --squash' \
    > "$FIX/skills/execute/scripts/merge-exec.sh"
git -C "$FIX" add .gitignore skills/execute/scripts/merge-exec.sh
printf '%s\n' 'gh pr merge 1 --admin' > "$FIX/.claude/hooks/gate.local.sh"
printf '%s\n' 'gh pr merge 2' > "$FIX/skills/execute/scripts/scratch.sh"
if merge_sites "$FIX" "$WORK/fix-sites" && one_site "$WORK/fix-sites"; then
    pass "a git-ignored and an untracked file naming gh pr merge are not sites"
else
    fail "ignored or untracked files counted: $(cat "$WORK/fix-sites")"
fi
for second in "skills/x/other.sh|gh pr merge 3 --merge" \
              ".github/workflows/land.yml|      run: gh pr merge 4 --squash" \
              "skills/x/koto-templates/t.md|    command: gh pr merge 5" \
              "skills/x/café.sh|gh pr merge 6" \
              "skills/x/tab$(printf '\t')name.sh|gh pr merge 7" \
              "skills/x/a|b&c.sh|gh pr merge 8" \
              "skills/x/m1.sh|    printf 'x\n' >&2; gh pr merge 9" \
              "skills/x/m2.sh|    printf 'gh pr merge %s\n' \"\$(gh pr merge 10)\" >&2" \
              "skills/x/m3.sh|    printf 'gh pr merge %s\n' \"\$PR\" >&2 && gh pr merge 11" \
              "skills/x/m4.sh|    printf 'run: gh pr merge %s\n' \"\$PR\" > /dev/stderr"; do
    path=${second%|*}
    printf '%s\n' "${second##*|}" > "$FIX/$path"
    git -C "$FIX" add "$path"
    if merge_sites "$FIX" "$WORK/fix-sites" && ! one_site "$WORK/fix-sites" \
        && grep -qF "$path:" "$WORK/fix-sites"; then
        pass "a tracked second site in $path still fails the case"
    else
        fail "a tracked second site in $path was not counted: $(cat "$WORK/fix-sites")"
    fi
    git -C "$FIX" rm -q --cached "$path"
    rm -f "$FIX/$path"
done
printf '%s\n' "    printf '%s: refused. Run the plain merge: gh pr merge %s --repo %s\n' \"\$PROG\" \"\$PR\" \"\$REPO\" >&2" \
    > "$FIX/skills/x/message.sh"
git -C "$FIX" add skills/x/message.sh
if merge_sites "$FIX" "$WORK/fix-sites" && one_site "$WORK/fix-sites"; then
    pass "a stderr printf naming gh pr merge with plain arguments is not a site"
else
    fail "a message line was counted as a site: $(cat "$WORK/fix-sites")"
fi
git -C "$FIX" rm -q --cached skills/x/message.sh
rm -f "$FIX/skills/x/message.sh"
mkdir -p "$WORK/not-a-repo"
if GIT_CEILING_DIRECTORIES="$WORK" merge_sites "$WORK/not-a-repo" "$WORK/fix-sites" 2>/dev/null; then
    fail "merge_sites read a directory that is not a repository"
else
    pass "merge_sites fails where git can't list files"
fi

# ---------------------------------------------------------------------------
# Isolation: no stdin, no workflow engine
# ---------------------------------------------------------------------------

if PATH="$BARE_PATH" command -v koto >/dev/null 2>&1; then
    fail "isolation: koto is reachable from $BARE_PATH, so the absence case proves nothing"
else
    new_case isolated
    WANT=$(cd "$RUN_DIR" && printf 'yes\n' | env -u NIWA_DISPATCH_MODE -u NIWA_BIN GH_FIX="$CASE" NIWA_FIX="$CASE" \
        CLAUDE_CODE_SESSION_ID="$SID" PATH="$NSTUB:$BIN:$PATH" bash "$EXEC" o/r 7 "$HEAD" 2>/dev/null)
    new_case isolated
    GOT=$(cd "$RUN_DIR" && env -u NIWA_DISPATCH_MODE -u NIWA_BIN GH_FIX="$CASE" NIWA_FIX="$CASE" \
        CLAUDE_CODE_SESSION_ID="$SID" PATH="$NSTUB:$BIN:$BARE_PATH" bash "$EXEC" o/r 7 "$HEAD" </dev/null 2>/dev/null)
    if [ "$WANT" = "merge-called:squash:$HEAD" ] && [ "$WANT" = "$GOT" ]; then
        pass "isolation: same output with stdin closed and no koto on PATH ($GOT)"
    else
        fail "isolation: normal [$WANT] vs isolated [$GOT]"
    fi
fi

echo ""
echo "merge-exec_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
