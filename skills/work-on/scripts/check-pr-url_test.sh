#!/usr/bin/env bash
# check-pr-url_test.sh -- does check-pr-url.sh accept a pull request's exact
# URL and refuse every other value? (#2888)
# Part of the work-on skill
#
# Each case writes a small session log and reads the exit code and the finding.
# output-gates-routing_test.sh drives the gate's routes through the engine.
#
# Usage: check-pr-url_test.sh
# Exit codes: 0 all pass, 1 any failed.
set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNDER="$SCRIPT_DIR/check-pr-url.sh"
WORKDIR=$(mktemp -d) || { echo "mktemp failed" >&2; exit 1; }
ktg_on_exit 'rm -rf "$WORKDIR"'

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }

LOG="$WORKDIR/log.jsonl"
SEQ=0
fresh() { SEQ=0; : > "$LOG"; ev transitioned '{"from":"probe_near","to":"pr_creation"}'; }
ev() { SEQ=$((SEQ + 1)); printf '{"seq":%s,"type":"%s","payload":%s}\n' "$SEQ" "$1" "$2" >> "$LOG"; }
created() { # created <pr_url>
    ev evidence_submitted "$(jq -cn --arg u "$1" '{state: "pr_creation", fields: {pr_status: "created", pr_url: $u}}')"
}
expect() { # expect <name> <rc> <finding|marker|nothing>
    local out rc kind=nothing
    out=$(bash "$UNDER" "$LOG" 2>/dev/null)
    rc=$?
    case "$out" in
        '::koto-finding::'*'"rule_id":"pr-url/not-exact"'*) kind=finding ;;
        '::koto-not-ready::') kind=marker ;;
        ?*) kind="[$out]" ;;
    esac
    if [ "$rc" = "$2" ] && [ "$kind" = "$3" ]; then pass "$1"
    else fail "$1: exit $rc with $kind, want $2 with $3"; fi
}

while IFS= read -r url; do
    fresh; created "$url"; expect "exact: $url" 0 nothing
done <<'EOF'
https://github.com/acme/app/pull/7
https://github.com/acme/my.app_x-1/pull/123456789
https://ghe.example.com/acme/app/pull/7
https://ghe.example.com:8443/acme/app/pull/7
EOF

while IFS= read -r url; do
    fresh; created "$url"; expect "refused: [$url]" 1 finding
done <<'EOF'

7
#7
acme/app#7
0123456789abcdef0123456789abcdef01234567
created https://github.com/acme/app/pull/7
https://github.com/acme/app/pull/7/
https://github.com/acme/app/pull/7/files
https://github.com/acme/app/pull/7?x=1
https://github.com/acme/app/pull/7#discussion
https://github.com/acme/app/pull/0
https://github.com/acme/app/pull/07
https://github.com/acme/app/pull/1234567890
https://github.com/acme/app/pull/x
https://github.com/acme/app/pull/
https://github.com/acme/app/pulls/7
https://github.com/acme/app/issues/7
https://github.com/acme/group/app/pull/7
https://github.com//app/pull/7
https://github.com/../app/pull/7
https://github.com/acme/./pull/7
https://github.com/acme%2Fapp/x/pull/7
https://GitHub.com/acme/app/pull/7
https://user@github.com/acme/app/pull/7
http://github.com/acme/app/pull/7
EOF

fresh; created 'https://github.com/acme/app/pull/7 '
expect "refused: a trailing space" 1 finding
fresh; created $'https://github.com/acme/app/pull/7\n'
expect "refused: a trailing newline" 1 finding
fresh; created $'x\nhttps://github.com/acme/app/pull/7'
expect "refused: the URL on a second line" 1 finding

fresh; ev evidence_submitted '{"state":"pr_creation","fields":{"pr_status":"created"}}'
expect "refused: created with no pr_url" 1 finding

fresh; expect "no submission yet is not ready" 0 marker
fresh; ev evidence_submitted '{"state":"pr_creation","fields":{"pr_status":"creation_failed_retry"}}'
expect "another status is not ready" 0 marker

fresh; created "acme/app#7"; created "https://github.com/acme/app/pull/7"
expect "a corrected submission passes" 0 nothing
fresh; created "https://github.com/acme/app/pull/7"; created "acme/app#7"
expect "the latest submission counts" 1 finding
fresh; created "acme/app#7"; ev transitioned '{"from":"probe_near","to":"pr_creation"}'
expect "an earlier visit's submission doesn't count" 0 marker

fresh; created "acme/app#secret-looking"
if bash "$UNDER" "$LOG" 2>&1 | grep -q secret-looking; then fail "the submitted value is echoed"
else pass "the submitted value isn't echoed"; fi

printf 'not json\n' > "$LOG"; expect "a malformed log can't decide" 2 nothing
rm "$LOG"; expect "a missing log can't decide" 2 nothing
bash "$UNDER" >/dev/null 2>&1; [ $? = 2 ] && pass "no argument is usage" || fail "no argument is usage"

echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
