#!/usr/bin/env bash
# stale-hosted-record_test.sh -- run-verification.sh --start and a
# hosted_of_record key it can't remove, or can't be sure about.
#
# A suite started by hand runs in a shell without the run's session store
# settings, so koto there reads this host's copy of the session and refuses to
# write it. The koto on PATH here is a stand-in with both copies as folders:
# store/own is the run's own store and store/host is this host's copy.
# KOTO_STUB_OWN=1 is the shell that has the run's settings; without it a read
# answers from this host's copy and a removal is refused. As in koto 0.59, a
# read with the run's settings still answers from this host's copy when the
# run's own store has no such key, a removal there clears both copies and
# succeeds with neither, and `get` of a key nobody has exits 3. No real koto runs
# and no session store outside the scratch directory is touched.
#
# The commands --start prints are run as printed, one at a time.
#
# Usage: stale-hosted-record_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset SHIRABE_VERIFICATION_TEST_PAUSE SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
START="$SCRIPT_DIR/run-verification.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$START" ] || { echo "run-verification.sh is missing or not executable" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/stale-hosted-record.XXXXXX") || exit 2
T=$(cd "$T" && pwd -P)
ktg_on_exit 'rm -rf "$T"'

export HOME="$T/home"
export XDG_STATE_HOME="$T/state"
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$T/bin" "$T/store/own" "$T/store/host" "$T/repo"
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

# KOTO_STUB_REFUSAL picks how a refused removal answers: `code` a top-level
# code, `envelope` a code inside an error object, `named` the name only as the
# message's prefix, `other` a message with no name in it, `conflict` and
# `owed` koto's two other refusals. KOTO_STUB_FAIL=<context verb> makes that
# read exit 3 with a named error. KOTO_STUB_STATUS=fail makes `status` exit 2.
cat > "$T/bin/koto" <<'EOF'
#!/bin/sh
echo "$*" >> "$KOTO_STUB_STORE/calls"
if [ "${KOTO_STUB_OWN-}" = 1 ]; then copy=own; else copy=host; fi
refuse() {
    case "${KOTO_STUB_REFUSAL-code}" in
        code) echo '{"error":"words that may change: bucket SECRET-BUCKET","code":"store_mismatch","applied":false}' ;;
        envelope) echo '{"error":{"code":"store_mismatch","message":"words that may change"}}' ;;
        named) echo '{"error":"store_mismatch: words that may change","command":"context remove"}' >&2 ;;
        other) printf '%s\n' 'the disk is on fire' 'try koto session resolve s --keep local' >&2; exit 1 ;;
        conflict) echo '{"error":"run resolve_command to choose","code":"session_conflict","applied":false,"resolve_command":"koto session resolve s --keep <local|remote>"}' ;;
        # The two shapes koto 0.61.1 builds for push_owed (push_object in its
        # src/cli/write_contract.rs, with other text in `error`): a push that
        # can still go through, and one the store refused for good.
        owed) echo '{"error":"kept here","code":"push_owed","reason":"unreachable","applied":true,"session":"s","state":"x","owed":[{"object":"state_log"}],"push_command":"koto session flush s"}' ;;
        owed_refused) echo '{"error":"kept here","code":"push_owed","reason":"refused","applied":false,"session":"s","state":"x","owed":[{"object":"template"}],"push_command":null}' ;;
        # One of the two fields alone, and neither.
        owed_reason) echo '{"error":"kept here","code":"push_owed","reason":"refused"}' ;;
        owed_null) echo '{"error":"kept here","code":"push_owed","push_command":null}' ;;
        owed_bare) echo '{"error":"kept here","code":"push_owed"}' ;;
    esac
    exit 3
}
[ -n "${KOTO_STUB_FAIL-}" ] && [ "${2-}" = "$KOTO_STUB_FAIL" ] && {
    echo '{"error":"no bucket is set","code":"cloud_bucket_unset","applied":false}'; exit 3; }
case "$1 ${2-}" in
    "context exists")
        [ "${KOTO_STUB_EXISTS-}" != loud1 ] || { echo '{"error":"the lookup failed","code":"session_lookup_failed"}'; exit 1; }
        [ -f "$KOTO_STUB_STORE/$copy/$3.$4" ] ;;
    "context get")
        [ -f "$KOTO_STUB_STORE/$copy/$3.$4" ] || copy=host
        [ -f "$KOTO_STUB_STORE/$copy/$3.$4" ] || { echo '{"error":"failed to read the key","command":"context get"}'; exit 3; }
        cat "$KOTO_STUB_STORE/$copy/$3.$4" ;;
    "context remove")
        [ "$copy" = own ] || refuse
        rm -f "$KOTO_STUB_STORE/own/$3.$4" "$KOTO_STUB_STORE/host/$3.$4" ;;
    "context add") cat > /dev/null ;;
    "status "*)
        [ "${KOTO_STUB_STATUS-}" = fail ] && { echo '{"error":"not found"}'; exit 2; }
        if [ "$copy" = own ]; then echo '{"name":"s"}'
        else echo '{"name":"s","store":{"local_only":true,"recorded":{"kind":"cloud"},"resolved":{"kind":"local"}}}'; fi ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$T/bin/koto"
export KOTO_STUB_STORE="$T/store"
export PATH="$T/bin:$PATH"

# A repository whose map runs one command, which records that it ran.
cd "$T/repo" || exit 2
git init -q -b main .
mkdir -p .claude/shirabe-extensions
printf '#!/bin/sh\necho ran >> "$1"\n' > ran.sh
chmod +x ran.sh
jq -cn --arg f "$T/ran" '{schema: "shirabe-verification-map/v1", commands: {ok: {run: ["./ran.sh", $f]}}, entries: [], default: ["ok"]}' \
    > .claude/shirabe-extensions/verification-map.json
echo base > top.txt
git add -A && git commit -q -m init
git checkout -q -b work
OLD_HEAD=$(git rev-parse HEAD)

S=s-hand
KEY="$S.hosted_of_record"

# idle: no suite of $S is running at this head. A start that exits 0 leaves
# its suite running, and the lock names it until its result is written.
idle() {
    "$START" --in-flight --session "$S" --base-ref main
    [ $? -eq 1 ]
}
none_started() { idle && [ ! -e "$T/ran" ]; }
# fresh: a new commit, so no result for the head is on disk; both stores empty.
# It waits for the last case's suite first, which could otherwise leave its
# mark in this one.
fresh() {
    local n=0
    until idle; do
        [ "$n" -lt 300 ] || { echo "the last case's suite is still running after 30 seconds" >&2; exit 2; }
        sleep 0.1
        n=$((n + 1))
    done
    echo "change $RANDOM" >> top.txt
    git commit -q -a -m change
    HEAD_NOW=$(git rev-parse HEAD)
    rm -f "$T/ran" "$T/store/own/$KEY" "$T/store/host/$KEY" "$T/store/calls"
}
# seed <own|host> <head>
seed() {
    jq -cn --arg h "$2" '{head: $h, taken_at: "2026-01-01T00:00:00Z", reason: "x", checks: []}' > "$T/store/$1/$KEY"
}
# start [<args>...]: --start by hand. Sets RC; stdout in out, stderr in err.
start() {
    "$START" --start --session "$S" "$@" >"$T/out" 2>"$T/err"
    RC=$?
}
ran() {
    local n=0
    while [ "$n" -lt 100 ]; do
        [ -s "$T/ran" ] && return 0
        sleep 0.1
        n=$((n + 1))
    done
    return 1
}
said() { grep -qF -- "$1" "$T/err"; }
show() { cat "$T/out" "$T/err"; }
# check <description> <command>...
check() {
    local d=$1; shift
    if "$@"; then pass "$d"; else fail "$d: exit $RC: $(show)"; fi
}
not() { ! "$@"; }
rc_is() { [ "$RC" -eq "$1" ]; }
# printed <n>: the nth command --start printed, exactly as it stands.
printed() { sed -n 's/^         //p' "$T/err" | sed -n "$1p"; }
printed_count() { sed -n 's/^         //p' "$T/err" | wc -l | tr -d ' '; }

echo "--- an earlier head's key that this shell can't remove"
for form in code envelope named; do
    fresh; seed own "$OLD_HEAD"; seed host "$OLD_HEAD"
    KOTO_STUB_REFUSAL=$form start
    check "$form: --start exits 2" rc_is 2
    check "$form: no suite started" none_started
    check "$form: the refusal is named, with its exit code" said "exited 3 (store_mismatch)"
    check "$form: the key is still there" test -f "$T/store/host/$KEY"
    check "$form: four commands are printed" test "$(printed_count)" = 4
done
check "it names both heads" said "recorded for [$OLD_HEAD], not $HEAD_NOW"
check "it says which settings the first commands need" said "with the run's own session store settings"
check "it never prints koto's own message, which can hold a store's settings" not grep -qF SECRET-BUCKET "$T/err" "$T/out"

echo "--- the printed commands, run one at a time"
fresh; seed own "$OLD_HEAD"; seed host "$OLD_HEAD"
start --base-ref main
C1=$(printed 1); CX=$(printed 2); C2=$(printed 3); C3=$(printed 4)
[ "$C1" = "koto context get $S hosted_of_record" ] && pass "1 reads the record, session name in full" || fail "1 is [$C1]"
[ "$CX" = "koto context exists $S hosted_of_record" ] && pass "1 also asks whether there is a record, for when the read fails" \
    || fail "the second command is [$CX]"
[ "$C2" = "koto context remove $S hosted_of_record" ] && pass "2 removes it, session name in full" || fail "2 is [$C2]"
case "$C1$CX$C2$C3" in
    *'$'*|*';'*|*'&'*|*'|'*|*'<'*) fail "a printed command holds a variable, a chain or a placeholder: $C1 / $CX / $C2 / $C3" ;;
    *) pass "no printed command holds a variable, a chain or a placeholder" ;;
esac
GOT=$(KOTO_STUB_OWN=1 bash -c "$C1" | jq -r .head)
[ "$GOT" = "$OLD_HEAD" ] && pass "1 prints the recorded head" || fail "1 printed head [$GOT]"
KOTO_STUB_OWN=1 bash -c "$C2" && [ ! -e "$T/store/own/$KEY" ] && pass "2 removes the record from the run's own store" \
    || fail "2 left the record in the run's own store"
bash -c "$C3" >"$T/out" 2>"$T/err"; RC=$?
check "3 starts the suite" rc_is 0
check "3 ran the map's command" ran

echo "--- this host's copy is behind: the run's own store has the current head"
fresh; seed own "$HEAD_NOW"; seed host "$OLD_HEAD"
start
check "--start exits 2" rc_is 2
check "it says to stop when the record names this head" said "If its \"head\" is $HEAD_NOW, stop"
GOT=$(KOTO_STUB_OWN=1 bash -c "$(printed 1)" | jq -r .head)
[ "$GOT" = "$HEAD_NOW" ] && pass "command 1 shows the current head, before anything is removed" || fail "command 1 printed head [$GOT]"

echo "--- the run's own store no longer has the record"
fresh; seed host "$OLD_HEAD"
start
check "this host's copy still has it: --start exits 2" rc_is 2
C1=$(printed 1); CX=$(printed 2); C2=$(printed 3); C3=$(printed 4)
GOT=$(KOTO_STUB_OWN=1 bash -c "$C1" | jq -r .head)
[ "$GOT" = "$OLD_HEAD" ] && pass "command 1 answers from this host's copy" || fail "command 1 printed head [$GOT]"
KOTO_STUB_OWN=1 bash -c "$C2" && [ ! -e "$T/store/host/$KEY" ] && pass "command 2 clears this host's copy" \
    || fail "command 2 left this host's copy"
bash -c "$C3" >"$T/out" 2>"$T/err"; RC=$?
check "command 3 isn't refused again" rc_is 0
check "command 3 ran the map's command" ran
# Another shell removes the record between the refusal and command 1.
fresh; seed own "$OLD_HEAD"; seed host "$OLD_HEAD"
start
check "it says which answer means no record" said "Exit 1 with nothing printed means there is none"
check "it says a read that fails any other way is no reason to remove" said "Anything else: stop"
C1=$(printed 1); CX=$(printed 2); C2=$(printed 3); C3=$(printed 4)
rm -f "$T/store/own/$KEY" "$T/store/host/$KEY"
KOTO_STUB_OWN=1 bash -c "$C1" >/dev/null 2>&1 && fail "no record: command 1 found one" || pass "no record: command 1 finds none"
KOTO_STUB_OWN=1 bash -c "$CX"; r=$?
[ "$r" -eq 1 ] && pass "no record: the exists command exits 1" || fail "no record: the exists command exited $r"
KOTO_STUB_OWN=1 KOTO_STUB_FAIL=exists bash -c "$CX" >/dev/null 2>&1; r=$?
[ "$r" -gt 1 ] && pass "a store that can't be read: the exists command exits neither 0 nor 1" \
    || fail "a store that can't be read: the exists command exited $r"
KOTO_STUB_OWN=1 bash -c "$C2" && pass "no record: command 2 still succeeds" || fail "no record: command 2 failed"
bash -c "$C3" >"$T/out" 2>"$T/err"; RC=$?
check "no record: command 3 starts the suite" rc_is 0

echo "--- repeating the start"
fresh; seed host "$OLD_HEAD"
# The settings in front of a start are named as a kind, never by value.
TMPDIR="$T/home" start --base-ref main
check "it says to repeat with the same environment settings" said "with the same environment settings as before"
check "it prints no value of them" not grep -qF "$T/home" "$T/err"
case "$(printed 4)" in *" --base-ref main") pass "the base ref is repeated" ;; *) fail "the base ref is lost: [$(printed 4)]" ;; esac

echo "--- koto's other refusals"
fresh; seed host "$OLD_HEAD"
KOTO_STUB_REFUSAL=conflict start
check "conflict: --start exits 2" rc_is 2
check "conflict: it is named" said "(session_conflict)"
check "conflict: koto session resolve is never suggested" not grep -qE 'session resolve|resolve_command' "$T/err" "$T/out"
KOTO_STUB_REFUSAL=owed start
check "owed: --start exits 2" rc_is 2
[ "$(printed 1)" = "koto session flush $S" ] && pass "owed: the first command pushes what is owed" || fail "owed: the first command is [$(printed 1)]"
check "owed: it doesn't claim the key is already removed" not said "The key is removed on this host"
KOTO_STUB_REFUSAL=owed_bare start
check "owed, no fields: --start exits 2" rc_is 2
[ "$(printed 1)" = "koto session flush $S" ] && pass "owed, no fields: the first command is still the push" \
    || fail "owed, no fields: the first command is [$(printed 1)]"
for form in owed_refused owed_reason owed_null; do
    KOTO_STUB_REFUSAL=$form start
    check "$form: --start exits 2" rc_is 2
    check "$form: no suite started" none_started
    check "$form: the key is still there" test -f "$T/store/host/$KEY"
    check "$form: it is named" said "(push_owed)"
    check "$form: no command is printed, since none can clear it" test "$(printed_count)" = 0
    check "$form: it says a flush can't clear it" said "A flush can't clear this"
    check "$form: it says who decides" said "whoever owns the run"
    check "$form: no session resolve or replace" not grep -qE 'session (resolve|replace)' "$T/err" "$T/out"
done
KOTO_STUB_REFUSAL=other start
check "no named error: --start exits 2" rc_is 2
check "no named error: koto's own words are passed on" said "the disk is on fire"
check "no named error: but not a session resolve command" not said "session resolve"
check "no named error: the commands are printed too" test "$(printed_count)" = 4

echo "--- the current head's key"
fresh; seed own "$HEAD_NOW"; seed host "$HEAD_NOW"
cp "$T/store/host/$KEY" "$T/before"
start
check "--start exits 0" rc_is 0
check "the record is unchanged" cmp -s "$T/before" "$T/store/host/$KEY"
check "no removal is tried" not grep -q '^context remove' "$T/store/calls"

echo "--- no key"
fresh
start
check "another store: --start exits 0" rc_is 0
check "another store: the suite runs" ran
check "another store: a warning says what wasn't checked" said "WARNING: NOT CHECKED"
check "another store: it names this head" said "$HEAD_NOW"
check "another store: it says what a record there would mean" said "the run can stall at the record"
[ "$(printed 1)" = "koto context get $S hosted_of_record" ] && pass "another store: it prints the check to make" \
    || fail "another store: the printed check is [$(printed 1)]"
# The run's own store may hold an earlier head's record just as well.
fresh; seed own "$OLD_HEAD"
start
check "an earlier head's key only in the run's own store: --start exits 0" rc_is 0
check "it says when to remove what the check finds" said "If its \"head\" is any other commit"
GOT=$(KOTO_STUB_OWN=1 bash -c "$(printed 1)" | jq -r .head)
[ "$GOT" = "$OLD_HEAD" ] && pass "the printed check shows that key" || fail "the printed check showed head [$GOT]"
KOTO_STUB_OWN=1 bash -c "$(printed 2)" && [ ! -e "$T/store/own/$KEY" ] && pass "the second command removes it" \
    || fail "the second command [$(printed 2)] left it"
fresh
KOTO_STUB_STATUS=fail start
check "koto can't say which store: --start exits 0" rc_is 0
check "koto can't say which store: the same warning" said "WARNING: NOT CHECKED"
fresh
KOTO_STUB_OWN=1 start
check "the run's own store: --start exits 0" rc_is 0
check "the run's own store: no warning" not grep -q WARNING "$T/err"

echo "--- a store that can't be read at all"
for verb in exists get; do
    fresh; seed host "$OLD_HEAD"
    KOTO_STUB_FAIL=$verb start
    check "$verb fails: --start exits 2" rc_is 2
    check "$verb fails: no suite started" none_started
    check "$verb fails: the error is named" said "exited 3 (cloud_bucket_unset)"
    check "$verb fails: it says what isn't known" said "it isn't known whether"
    check "$verb fails: it says to get the answer in the shell the start runs in" said "in the shell the start will run in"
    check "$verb fails: it never sends the start to a shell with the run's settings" not said "own session store settings"
    check "$verb fails: nothing is removed" not grep -q '^context remove' "$T/store/calls"
    bash -c "$(printed 1)" >/dev/null 2>&1; r=$?
    [ "$r" -eq 0 ] && pass "$verb fails: once koto answers, command 1 succeeds" || fail "$verb fails: command 1 [$(printed 1)] exited $r"
done

fresh; seed host "$OLD_HEAD"
KOTO_STUB_EXISTS=loud1 start
check "exit 1 with an error isn't no record: --start exits 2" rc_is 2
check "exit 1 with an error isn't no record: no suite started" none_started
check "exit 1 with an error isn't no record: the error is named" said "exited 1 (session_lookup_failed)"

echo
echo "stale-hosted-record_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
