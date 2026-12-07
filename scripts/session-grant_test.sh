#!/usr/bin/env bash
# session-grant_test.sh -- test harness for scripts/session-grant.sh.
#
# Usage: bash scripts/session-grant_test.sh
#
# Each case runs the script with a stub niwa first on PATH that answers
# `niwa authority check` from $STUB/answer (and $STUB/rc), logging its
# arguments, or with no niwa at all. PATH otherwise holds jq, bash and the
# system directories, so the host's own niwa is never found. It covers:
#
#   the four cases a script's caller sees: a dispatched session holding the
#   authority (allow), a dispatched session without it (refuse), a
#   dispatched session with no usable answer (refuse), and a session outside
#   niwa dispatch with no answer (allow);
#   each other row of the table: decider dispatcher or person, author
#   exclusion, record-unusable, not-dispatched with and without the marker;
#   what makes an answer unusable: a non-zero exit, a wrong schema, a value
#   outside the vocabulary, no point for the authority, a lookup past its
#   bound, a NIWA_BIN fallback, no session id;
#   the call niwa gets, the refusal message, and usage.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/session-grant.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/session-grant-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'

mkdir -p "$T/niwa" "$T/tools" "$T/stub" "$T/work"
ln -s "$(command -v jq)" "$T/tools/jq"
ln -s "$(command -v bash)" "$T/tools/bash"
cat >"$T/niwa/niwa" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB/calls"
[ -f "$STUB/sleep" ] && sleep "$(cat "$STUB/sleep")"
[ -f "$STUB/answer" ] && cat "$STUB/answer"
rc=0
[ -f "$STUB/rc" ] && rc=$(cat "$STUB/rc")
exit "$rc"
EOF
chmod +x "$T/niwa/niwa"
BASE_PATH="$T/tools:/usr/bin:/bin"
SID=5b1e0c9a-2d7f-4e3a-9c41-7a0e8f6d2b13

reset() { rm -f "$T/stub/"*; }

# bound <grant json array> [decider] [author exclusion] [need]
bound() {
    jq -n --argjson g "$1" --arg d "${2:-session}" --arg x "${3:-off}" --arg p "${4:-merge-pr}" --arg sid "$SID" '{
        schema: "niwa.authority.check/v1", state: "bound", binding: "mapping",
        dispatch_id: "3c803591-4c01-486f-a927-f96ec399d6a7",
        session: {session_id: $sid, instance: "ws+worker"},
        grant: $g, level: "autonomous", level_source: "workspace", grant_ceiling_source: "workspace",
        points: [{point: $p, decider: $d, author_exclusion: $x, source: "workspace"}]
    }' >"$T/stub/answer"
}

# other_state <state> <reason>
other_state() {
    jq -n --arg s "$1" --arg r "$2" --arg sid "$SID" '{
        schema: "niwa.authority.check/v1", state: $s, reason: $r,
        session: {session_id: $sid, instance: "ws+worker"}, grant: [],
        points: [{point: "merge-pr", decider: "person", author_exclusion: "on", source: "default"}]
    }' >"$T/stub/answer"
}

# run <dispatched|undispatched> <with-niwa|no-niwa> [args...]; default args
# are --need merge-pr --as merge-exec.
run() {
    local mode=$1 which=$2 p=$BASE_PATH
    shift 2
    [ $# -gt 0 ] || set -- --need merge-pr --as merge-exec
    [ "$which" = with-niwa ] && p="$T/niwa:$p"
    if [ "$mode" = dispatched ]; then
        OUT=$(cd "$T/work" && env -u NIWA_BIN STUB="$T/stub" PATH="$p" NIWA_DISPATCH_MODE=auto \
            CLAUDE_CODE_SESSION_ID="$SID" ${EXTRA_ENV:+"${EXTRA_ENV[@]}"} bash "$SCRIPT" "$@" 2>"$T/err")
    else
        OUT=$(cd "$T/work" && env -u NIWA_BIN -u NIWA_DISPATCH_MODE STUB="$T/stub" PATH="$p" \
            CLAUDE_CODE_SESSION_ID="$SID" ${EXTRA_ENV:+"${EXTRA_ENV[@]}"} bash "$SCRIPT" "$@" 2>"$T/err")
    fi
    RC=$?
    ERR=$(cat "$T/err")
}
EXTRA_ENV=()

# check <label> <want rc> <want stdout prefix>
check() {
    case "$OUT" in
        "$3"*) if [ "$RC" -eq "$2" ]; then pass "$1"; return; fi ;;
    esac
    fail "$1: want exit $2 and [$3...], got exit $RC [$OUT]; stderr: $ERR"
}

# --- the four cases ---------------------------------------------------------

reset; bound '[{"authority": "merge-pr", "sources": ["role:coordinator"]}]'
run dispatched with-niwa
check "a dispatched session holding merge-pr is allowed" 0 "grant=allow its grant holds merge-pr at level autonomous"
[ -z "$ERR" ] && pass "an allow writes nothing on stderr" || fail "an allow wrote on stderr: $ERR"

reset; bound '[]'
run dispatched with-niwa
check "a dispatched session holding no grant is refused" 1 "grant=refuse its grant holds none, not merge-pr"
if grep -q 'merge-pr' <<<"$ERR" && grep -q 'coordinator' <<<"$ERR" && grep -q '^merge-exec: refused:' <<<"$ERR"; then
    pass "the refusal message names the grant, the caller and the coordinator"
else
    fail "refusal message: $ERR"
fi
WANT_CALL="authority check --json --session $SID -C $(cd "$T/work" && pwd -P) --point merge-pr"
if [ "$(cat "$T/stub/calls")" = "$WANT_CALL" ]; then
    pass "niwa is asked once, about this session, from the working directory, for the needed point"
else
    fail "niwa call: want [$WANT_CALL], got [$(cat "$T/stub/calls")]"
fi

reset
run dispatched no-niwa
check "a dispatched session with no niwa is refused" 1 "grant=refuse niwa gave no usable grant answer for this dispatched session (no niwa on PATH or in NIWA_BIN)"

reset
run undispatched no-niwa
check "a session outside niwa dispatch with no niwa is allowed" 0 "grant=allow not a niwa-dispatched session (no niwa on PATH or in NIWA_BIN)"

# --- the rest of the table --------------------------------------------------

reset; bound '[{"authority": "close-issue"}]' session off close-issue
run dispatched with-niwa --need close-issue
check "close-issue: held and settled by the session is allowed" 0 "grant=allow its grant holds close-issue"

reset; bound '[{"authority": "close-issue"}]'
run dispatched with-niwa
check "a grant holding another authority is refused" 1 "grant=refuse its grant holds close-issue, not merge-pr"

reset; bound '[{"authority": "merge-pr"}]' dispatcher
run dispatched with-niwa
check "merge-pr settled by the dispatcher is refused" 1 "grant=refuse at level autonomous, merge-pr is settled by the dispatcher"

reset; bound '[{"authority": "merge-pr"}]' person
run dispatched with-niwa
check "merge-pr settled by a person is refused, not prompted" 1 "grant=refuse at level autonomous, merge-pr is settled by the person"

reset; bound '[{"authority": "merge-pr"}]' session on
run dispatched with-niwa
check "merge-pr with author exclusion is refused" 1 "grant=refuse merge-pr carries author exclusion"

reset; other_state record-unusable record-missing
run dispatched with-niwa
check "record-unusable is refused" 1 "grant=refuse niwa reads this session's dispatch record as unusable"
run undispatched with-niwa
check "record-unusable is refused without the marker too" 1 "grant=refuse niwa reads this session's dispatch record as unusable"

reset; other_state not-dispatched no-mapping
run undispatched with-niwa
check "not-dispatched without the marker is a person's session" 0 "grant=allow niwa answers not-dispatched"
run dispatched with-niwa
check "not-dispatched for a session carrying the marker is refused" 1 "grant=refuse niwa doesn't recognise this dispatched session"

reset; bound '[]'
run undispatched with-niwa
check "a bound session without the marker is still judged by its grant" 1 "grant=refuse its grant holds none, not merge-pr"

# --- unusable answers -------------------------------------------------------

reset; bound '[{"authority": "merge-pr"}]'; echo 1 >"$T/stub/rc"
run dispatched with-niwa
check "a non-zero niwa exit is no answer: refused when dispatched" 1 "grant=refuse niwa gave no usable grant answer"
run undispatched with-niwa
check "a non-zero niwa exit is no answer: allowed outside dispatch" 0 "grant=allow not a niwa-dispatched session"

reset; bound '[{"authority": "merge-pr"}]'
jq '.schema = "niwa.authority.check/v2"' "$T/stub/answer" >"$T/a" && mv "$T/a" "$T/stub/answer"
run dispatched with-niwa
check "another schema is no answer" 1 "grant=refuse niwa gave no usable grant answer for this dispatched session (niwa authority check printed no document"

reset; bound '[{"authority": "merge-pr"}]'
jq '.level = "lenient"' "$T/stub/answer" >"$T/a" && mv "$T/a" "$T/stub/answer"
run dispatched with-niwa
check "a level outside the vocabulary is no answer" 1 "grant=refuse niwa gave no usable grant answer"

reset; bound '[{"authority": "merge-pr"}]' session off close-issue
run dispatched with-niwa
check "an answer without the needed point is no answer" 1 "grant=refuse niwa gave no usable grant answer"

reset; echo 'not json' >"$T/stub/answer"
run dispatched with-niwa
check "a non-JSON answer is no answer" 1 "grant=refuse niwa gave no usable grant answer"

reset; bound '[{"authority": "merge-pr"}]'; echo 5 >"$T/stub/sleep"
EXTRA_ENV=(SHIRABE_GRANT_LOOKUP_SECONDS=1)
start=$(date +%s)
run dispatched with-niwa
took=$(( $(date +%s) - start ))
EXTRA_ENV=()
check "a lookup past its bound is no answer" 1 "grant=refuse niwa gave no usable grant answer for this dispatched session (niwa authority check exited non-zero or ran past 1s)"
[ "$took" -lt 5 ] && pass "the bound stops the lookup (${took}s)" || fail "the lookup ran ${took}s past a 1s bound"

reset; bound '[{"authority": "merge-pr"}]'
OUT=$(cd "$T/work" && env STUB="$T/stub" PATH="$BASE_PATH" NIWA_BIN="$T/niwa/niwa" NIWA_DISPATCH_MODE=auto \
    CLAUDE_CODE_SESSION_ID="$SID" bash "$SCRIPT" --need merge-pr 2>"$T/err")
RC=$?; ERR=$(cat "$T/err")
check "niwa is found through NIWA_BIN when it isn't on PATH" 0 "grant=allow its grant holds merge-pr"

reset; bound '[{"authority": "merge-pr"}]'
OUT=$(cd "$T/work" && env -u CLAUDE_CODE_SESSION_ID -u NIWA_BIN STUB="$T/stub" PATH="$T/niwa:$BASE_PATH" NIWA_DISPATCH_MODE=auto \
    bash "$SCRIPT" --need merge-pr 2>"$T/err")
RC=$?; ERR=$(cat "$T/err")
check "no session id is no answer: refused when dispatched" 1 "grant=refuse niwa gave no usable grant answer for this dispatched session (CLAUDE_CODE_SESSION_ID is not set)"
[ ! -f "$T/stub/calls" ] && pass "with no session id niwa isn't asked" || fail "niwa was asked with no session id"

# --- usage ------------------------------------------------------------------

for args in "" "--need" "--need release" "--need merge-pr --as a/b" "--bogus"; do
    reset
    # shellcheck disable=SC2086
    OUT=$(env STUB="$T/stub" PATH="$T/niwa:$BASE_PATH" bash "$SCRIPT" $args 2>"$T/err")
    RC=$?
    if [ "$RC" -eq 64 ] && [ -z "$OUT" ] && grep -q 'usage:' "$T/err" && [ ! -f "$T/stub/calls" ]; then
        pass "usage: [$args] exits 64 with no lookup"
    else
        fail "usage: [$args]: exit $RC, stdout [$OUT]"
    fi
done

echo ""
echo "session-grant_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
