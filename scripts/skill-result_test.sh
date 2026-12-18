#!/usr/bin/env bash
# skill-result_test.sh -- does skill-result.sh hold a skill session's leg
# result to its skill's rules? (shirabe#2680)
#
# A fake koto (KOTO) serves context keys from files in a directory, so each
# case sets exactly the keys it needs and reads the script's exit code and
# findings. skill-session_test.sh drives the same script through the engine,
# as the store template's leg_result_fields gate.
#
# Usage: skill-result_test.sh
# Exit codes: 0 all pass, 1 any failed.
set -u
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNDER="$SCRIPT_DIR/skill-result.sh"
WORKDIR=$(mktemp -d) || { echo "mktemp failed" >&2; exit 1; }
ktg_on_exit 'rm -rf "$WORKDIR"'

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }

# The fake koto: `context exists <s> <k>` and `context get <s> <k>` read
# $CTX/<k>. A key named in $CTX/.unreadable fails its get, and one named in
# $CTX/.unknown fails its exists with exit 3 (a read that failed).
FAKE="$WORKDIR/koto"
cat > "$FAKE" <<'EOF'
#!/usr/bin/env bash
[ "$1" = context ] || exit 9
case "$2" in
    exists)
        if [ -f "$CTX/.unknown" ] && grep -qx "$4" "$CTX/.unknown"; then exit 3; fi
        [ -f "$CTX/$4" ] ;;
    get)
        if [ -f "$CTX/.unreadable" ] && grep -qx "$4" "$CTX/.unreadable"; then exit 1; fi
        cat "$CTX/$4" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$FAKE"

N=0
# fresh <skill> [<close>]: a new context directory bound to <skill>'s leg,
# closing <close> (done by default). `fresh none` binds no leg.
fresh() {
    N=$((N + 1))
    CTX="$WORKDIR/ctx$N"
    mkdir -p "$CTX"
    [ "$1" = none ] || put session/leg "req-a1:$1"
    put result/close "${2:-done}"
}
put() { mkdir -p "$(dirname "$CTX/$1")"; printf '%s' "$2" > "$CTX/$1"; }
long() { printf '%*s' "$1" '' | tr ' ' x; }
run() { CTX="$CTX" KOTO="$FAKE" bash "$UNDER" check --session s > "$WORKDIR/out" 2>&1; RC=$?; }
expect() { # expect <name> <rc> [<rule>]
    run
    if [ "$RC" != "$2" ]; then
        fail "$1: exit $RC, want $2: $(head -c 400 "$WORKDIR/out")"
    elif [ -n "${3:-}" ] && ! grep -q "\"rule_id\":\"skill-result/$3\"" "$WORKDIR/out"; then
        fail "$1: no skill-result/$3 finding: $(head -c 400 "$WORKDIR/out")"
    else
        pass "$1"
    fi
}

# --- no leg: a run with no leg closes as it always did ---------------------------
N=$((N + 1)); CTX="$WORKDIR/ctx$N"; mkdir -p "$CTX"
expect "no leg, no keys: passes" 0
fresh none; put result/outcome anything; expect "no leg: the outcome rules don't apply" 0
fresh none; put result/reason "$(long 501)"; expect "no leg: a set field still meets its cap" 1 reason-too-long

# --- /explore ---------------------------------------------------------------------
for o in spike-report rejection-record comp; do
    fresh explore; put result/outcome "$o"; put result/artifact "docs/x/$o.md"; put result/reason "done"
    expect "explore $o with artifact" 0
    fresh explore; put result/outcome "$o"; put result/reason "done"
    expect "explore $o without artifact is refused" 1 artifact-missing
done
for o in file-an-issue deferred execute decision; do
    fresh explore; put result/outcome "$o"
    expect "explore $o needs no artifact" 0
done
fresh explore; put result/outcome spike-report; put result/artifact docs/s.md; put result/version v1.0.0
expect "explore never reports a version" 1 version-outside-set
fresh explore; expect "explore under a leg needs an outcome" 1 outcome-missing
fresh explore; put result/outcome published; expect "explore refuses another skill's outcome" 1 outcome-unknown
fresh explore abandoned; put result/outcome deferred; expect "explore outcome deferred closes done" 1 close-mismatch

# --- /decision ---------------------------------------------------------------------
for o in confirmed assumed; do
    fresh decision; put result/outcome "$o"; put result/artifact "decision-q:work/report.md"
    expect "decision $o with artifact" 0
    fresh decision; put result/outcome "$o"
    expect "decision $o without artifact is refused" 1 artifact-missing
done
fresh decision abandoned; put result/outcome abandoned; put result/reason "the author dropped it"
expect "decision abandoned closes abandoned" 0
fresh decision; put result/outcome abandoned; expect "decision abandoned closing done is refused" 1 close-mismatch
fresh decision abandoned; put result/outcome confirmed; put result/artifact r.md
expect "decision confirmed closing abandoned is refused" 1 close-mismatch
fresh decision; put result/outcome confirmed; put result/artifact r.md; put result/version 1.2.3
expect "decision never reports a version" 1 version-outside-set

# --- /release ----------------------------------------------------------------------
fresh release; put result/outcome published; put result/version v0.68.0; put result/reason "released"
expect "release published with version" 0
fresh release; put result/outcome published; put result/reason "released"
expect "release published without version is refused" 1 version-missing
for o in dry-run skill-only failed running; do
    fresh release; put result/outcome "$o"
    expect "release $o needs no version" 0
done
fresh release abandoned; put result/outcome abandoned; put result/reason "the go was declined"
expect "release abandoned closes abandoned" 0
fresh release; put result/outcome published; put result/version v1.0.0; put result/artifact docs/notes.md
expect "release never reports an artifact" 1 artifact-outside-set
fresh release; put result/outcome published; put result/version "1.0"
expect "release version must be a release version" 1 version-grammar

# --- caps ---------------------------------------------------------------------------
fresh explore; put result/outcome spike-report; put result/artifact "$(long 300)"
expect "artifact at its cap of 300" 0
fresh explore; put result/outcome spike-report; put result/artifact "$(long 301)"
expect "artifact over its cap" 1 artifact-too-long
fresh explore; put result/outcome deferred; put result/reason "$(long 500)"
expect "reason at its cap of 500" 0
fresh explore; put result/outcome deferred; put result/reason "$(long 501)"
expect "reason over its cap" 1 reason-too-long
fresh release; put result/outcome published; put result/version "v1.0.0-$(long 59)"
expect "version over its cap of 64" 1 version-too-long
# Characters, not bytes: 300 two-byte characters are within the cap.
fresh explore; put result/outcome spike-report; put result/artifact "$(printf '%*s' 300 '' | sed 's/ /é/g')"
expect "the cap counts characters, not bytes" 0

# --- reads and arguments --------------------------------------------------------------
fresh explore; put result/outcome deferred; printf 'result/reason\n' > "$CTX/.unknown"
expect "a failed exists read is exit 2, not an absent key" 2
fresh explore; put result/outcome deferred; printf 'result/outcome\n' > "$CTX/.unreadable"
expect "a failed get is exit 2" 2
fresh explore; put session/leg "req-a1:scope"; put result/outcome deferred
expect "a leg no skill of this template answers" 1 leg-unknown
KOTO="$FAKE" bash "$UNDER" check > /dev/null 2>&1; RC=$?
[ "$RC" = 2 ] && pass "no --session is usage, exit 2" || fail "no --session: exit $RC, want 2"

echo
echo "skill-result_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
