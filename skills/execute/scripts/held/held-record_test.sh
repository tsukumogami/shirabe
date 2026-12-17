#!/usr/bin/env bash
# held-record_test.sh -- held-record.sh writes a created pull request into
# the fleet's record.
#
#   a URL or a number, with --session or --fleet: the held entry, exactly,
#     and recorded=<key>; with --issue the entry names it
#   a session with no fleet: exit 2 with next=, nothing written
#   a URL naming another repository, bad input: exit 64
#
# Usage: held-record_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REC="$HERE/held-record.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-record-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
export KST="$WORK/koto"
mkdir -p "$KST"
FLEET=0123456789abcdef0123456789abcdef
held_seed execute-demo fleet_id "$FLEET"
run() { OUT=$(PATH="$BIN:$PATH" bash "$REC" "$@" </dev/null 2>/dev/null); RC=$?; }
entry() { cat "$KST/sessions/fleet-$FLEET/ctx/held/o/r/$1.json" 2>/dev/null; }

run --repo o/r --pr https://github.com/o/r/pull/7 --branch impl/t --session execute-demo
eq "a URL with --session is recorded" "0 recorded=held/o/r/7.json" "$RC $OUT"
eq "the entry is held, with no issue" '{"branch":"impl/t","issue":null,"number":7,"plan":null,"repo":"o/r","state":"held"}' "$(entry 7)"
run --repo o/r --pr 8 --branch docs/t --fleet "$FLEET" --issue 'o/r#3'
eq "a number with --fleet and --issue is recorded" "0 recorded=held/o/r/8.json" "$RC $OUT"
eq "the entry names the issue" 'o/r#3' "$(entry 8 | jq -r .issue)"

mkdir -p "$KST/sessions/execute-bare/ctx"
run --repo o/r --pr 9 --branch impl/t --session execute-bare
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && [ -z "$(entry 9)" ] && ok "a session with no fleet: exit 2, nothing written" || bad "no fleet" "rc=$RC [$OUT]"

for a in "--repo o/r --pr https://github.com/x/y/pull/7 --branch b --fleet $FLEET" "--repo o/r --pr 0 --branch b --fleet $FLEET" \
         "--repo o/r --pr 7 --branch a..b --fleet $FLEET" "--repo o/r --pr 7 --branch b" "--repo o/r --pr 7 --branch b --fleet $FLEET --issue nope"; do
    # shellcheck disable=SC2086
    run $a
    eq "usage: $a" 64 "$RC"
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
