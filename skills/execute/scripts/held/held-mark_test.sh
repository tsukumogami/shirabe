#!/usr/bin/env bash
# held-mark_test.sh -- held-mark.sh marks a held entry merged.
#
#   an entry in the record: state=merged, exit 0, its other fields kept
#   the fleet read from --session's fleet_id
#   no entry, or a session with no fleet: exit 3 with next=, nothing written
#   a failed write: exit 2 with next=
#   usage errors: exit 64; no gh call on any path
#
# Usage: held-mark_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
MARK="$HERE/held-mark.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-mark-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
printf '#!/usr/bin/env bash\necho "gh $*" >>"%s/gh.log"\nexit 1\n' "$WORK" >"$BIN/gh"
chmod +x "$BIN/gh"
export KST="$WORK/koto"
mkdir -p "$KST"

FLEET=0123456789abcdef0123456789abcdef
ENTRY="$KST/sessions/fleet-$FLEET/ctx/held/o/r/7.json"
run() { OUT=$(PATH="$BIN:$PATH" bash "$MARK" "$@" </dev/null 2>/dev/null); RC=$?; }

held_record "$FLEET" o/r 7 feat/x held
run --pr 'o/r#7' --state merged --fleet "$FLEET"
eq "an entry in the record is marked merged" "0 state=merged" "$RC $OUT"
eq "the entry keeps its other fields" '{"branch":"feat/x","issue":null,"number":7,"plan":null,"repo":"o/r","state":"merged"}' "$(cat "$ENTRY")"

held_record "$FLEET" o/r 7 feat/x held
held_seed execute-demo fleet_id "$FLEET"
run --pr 'o/r#7' --state merged --session execute-demo
eq "the fleet is read from --session" "0 merged" "$RC $(jq -r .state "$ENTRY")"

N=$(grep -c '^add' "$KST/ops")
run --pr 'o/r#8' --state merged --fleet "$FLEET"
[ "$RC" -eq 3 ] && grep -q '^next=' <<<"$OUT" && [ "$(grep -c '^add' "$KST/ops")" -eq "$N" ] \
    && ok "no entry: exit 3 with next=, nothing written" || bad "no entry" "rc=$RC [$OUT]"
mkdir -p "$KST/sessions/execute-bare/ctx"
run --pr 'o/r#7' --state merged --session execute-bare
[ "$RC" -eq 3 ] && grep -q '^next=' <<<"$OUT" && ok "a session with no fleet: exit 3" || bad "no fleet" "rc=$RC [$OUT]"

printf '#!/usr/bin/env bash\ncase "$1 $2" in "context add") exit 1 ;; esac\nexec "%s/koto.real" "$@"\n' "$BIN" >"$WORK/koto.fail"
mv "$BIN/koto" "$BIN/koto.real"; cp "$WORK/koto.fail" "$BIN/koto"; chmod +x "$BIN/koto"
held_record "$FLEET" o/r 7 feat/x held
run --pr 'o/r#7' --state merged --fleet "$FLEET"
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ok "a failed write: exit 2 with next=" || bad "failed write" "rc=$RC [$OUT]"
mv "$BIN/koto.real" "$BIN/koto"

for a in "--pr o/r --state merged" "--pr o/r#7 --state held" "--pr o/r#7" "--pr o/r#7 --state merged --fleet nope" "--pr o/r#7 --state merged --fleet $FLEET --session s"; do
    # shellcheck disable=SC2086
    run $a
    eq "usage: $a" 64 "$RC"
done
[ ! -s "$WORK/gh.log" ] && ok "held-mark.sh never calls gh" || bad "gh called" "$(cat "$WORK/gh.log")"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
