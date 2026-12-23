#!/usr/bin/env bash
# result-fields_test.sh -- does result-fields.sh hold the leg result's
# fields to their rules? (#2677)
# Part of the work-on skill
#
# A fake koto (KOTO) serves context keys from files in a directory, so each
# case sets exactly the keys it needs and reads the script's exit code and
# findings. leg-result_test.sh drives the same script through the engine.
#
# Usage: result-fields_test.sh
# Exit codes: 0 all pass, 1 any failed.
set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNDER="$SCRIPT_DIR/result-fields.sh"
WORKDIR=$(mktemp -d) || { echo "mktemp failed" >&2; exit 1; }
ktg_on_exit 'rm -rf "$WORKDIR"'

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }

# The fake koto: `context exists <s> <k>` and `context get <s> <k>` read
# $CTX/<k>; a key named in $CTX/.unreadable fails its get.
FAKE="$WORKDIR/koto"
cat > "$FAKE" <<'EOF'
#!/usr/bin/env bash
[ "$1" = context ] || exit 9
case "$2" in
    exists) [ -f "$CTX/$4" ] ;;
    get)
        if [ -f "$CTX/.unreadable" ] && grep -qx "$4" "$CTX/.unreadable"; then exit 1; fi
        cat "$CTX/$4" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$FAKE"

URL=https://github.com/o/r/pull/7
N=0
# fresh: a new context directory with a valid done-route set of keys.
fresh() {
    N=$((N + 1))
    CTX="$WORKDIR/ctx$N"
    mkdir -p "$CTX"
    put result_route done
    put result_outcome pr_ready
    put result_step ci_green
    put result_reason "CI passed on the pull request"
    put pr_url "$URL"
}
put() { printf '%s' "$2" > "$CTX/$1"; }
long() { printf '%*s' "$1" '' | tr ' ' x; }
run() { CTX="$CTX" KOTO="$FAKE" bash "$UNDER" check --session s > "$WORKDIR/out" 2>&1; RC=$?; }
expect() { # expect <name> <rc> [<rule>]
    run
    if [ "$RC" != "$2" ]; then
        fail "$1: exit $RC, want $2: $(head -c 400 "$WORKDIR/out")"
    elif [ -n "${3:-}" ] && ! grep -q "\"rule_id\":\"result-fields/$3\"" "$WORKDIR/out"; then
        fail "$1: no result-fields/$3 finding: $(head -c 400 "$WORKDIR/out")"
    else
        pass "$1"
    fi
}

fresh; expect "valid done route" 0
fresh; put result_artifact docs/a.md; put result_record "$URL"; expect "valid with artifact and record" 0
fresh; put result_route already_complete; put result_outcome already_complete; rm "$CTX/pr_url"
expect "valid already_complete route, no pull request" 3

fresh; rm "$CTX/result_step"; expect "absent step" 1 step-missing
fresh; put result_reason ""; expect "empty reason" 1 reason-missing
fresh; put result_step "$(long 120)"; expect "step at 120" 0
fresh; put result_step "$(long 121)"; expect "step at 121" 1 step-too-long
fresh; put result_reason "$(long 500)"; expect "reason at 500" 0
fresh; put result_reason "$(long 501)"; expect "reason at 501" 1 reason-too-long
fresh; put result_artifact "$(long 301)"; expect "artifact at 301" 1 artifact-too-long
fresh; put result_record "$(long 300)"; expect "record at 300" 0
fresh; put result_record "$(long 301)"; expect "record at 301" 1 record-too-long
# Code points, not bytes: 120 three-byte characters fit.
fresh; put result_step "$(printf '%*s' 120 '' | sed 's/ /é/g')"; expect "120 multibyte characters fit" 0

fresh; rm "$CTX/pr_url"; expect "done route without pr_url" 1 pr-missing
fresh; put pr_url "not a url"; expect "done route with a malformed pr_url" 1 pr-missing
fresh; put pr_url "https://github.com/o/r/issues/7"; expect "done route with an issue URL" 1 pr-missing
fresh; put result_outcome already_complete; expect "done route, outcome already_complete" 1 outcome-route
fresh; put result_route already_complete; expect "already_complete route, outcome pr_ready" 1 outcome-route
fresh; rm "$CTX/result_route"; expect "no route" 1 route-unknown

# Every broken rule is named, not just the first.
fresh; put result_step "$(long 121)"; put result_reason "$(long 501)"; rm "$CTX/pr_url"
run
n=$(grep -c '::koto-finding::' "$WORKDIR/out")
[ "$RC" = 1 ] && [ "$n" = 3 ] && pass "three broken rules, three findings" ||
    fail "three broken rules: exit $RC, $n findings"

fresh; printf 'result_reason\n' > "$CTX/.unreadable"; expect "an unreadable key" 2
CTX="$WORKDIR/none" KOTO="$FAKE" bash "$UNDER" check > /dev/null 2>&1
[ $? = 2 ] && pass "no --session is a usage error" || fail "no --session did not exit 2"
CTX="$WORKDIR/none" KOTO="$FAKE" bash "$UNDER" > /dev/null 2>&1
[ $? = 2 ] && pass "no subcommand is a usage error" || fail "no subcommand did not exit 2"

echo
echo "result-fields_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
