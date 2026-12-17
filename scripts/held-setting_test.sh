#!/usr/bin/env bash
# held-setting_test.sh -- scripts/held-setting.sh, the one reader of
# SHIRABE_HELD_PR.
#
# Asserts:
#   on prints held=on; off prints held=off reason=off; unset and empty print
#   held=off reason=unset; each exits 0
#   any other value exits 2 with no held= line and the one next= line naming
#   the guide, without echoing the value
#   the guide the next= line names exists
#   held-setting.sh is the only script that reads SHIRABE_HELD_PR
#   an argument is a usage error (64)
#
# Usage: held-setting_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs git (the reader check). bash 3.2.

set -uo pipefail

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ROOT=$(CDPATH='' cd "$HERE/.." && pwd)
S="$HERE/held-setting.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

NEXT='next=set SHIRABE_HELD_PR to on or off in the environment the session starts with (docs/guides/held-pull-request.md)'

OFF_LINE="Held pull requests are off: SHIRABE_HELD_PR isn't set in this session."

# run <value|-unset-> [--entry] -- sets OUT, ERR, RC.
run() {
    local e v="$1"
    shift
    e=$(mktemp "${TMPDIR:-/tmp}/held-setting-test.XXXXXX") || exit 1
    if [ "$v" = -unset- ]; then
        OUT=$(env -u SHIRABE_HELD_PR bash "$S" "$@" 2>"$e"); RC=$?
    else
        OUT=$(SHIRABE_HELD_PR="$v" bash "$S" "$@" 2>"$e"); RC=$?
    fi
    ERR=$(cat "$e"); rm -f "$e"
}

run on
[ "$RC" -eq 0 ] && [ "$OUT" = held=on ] && ok "on prints held=on, exit 0" || bad "on" "rc=$RC out=[$OUT]"
run off
[ "$RC" -eq 0 ] && [ "$OUT" = 'held=off reason=off' ] && ok "off prints held=off reason=off, exit 0" || bad "off" "rc=$RC out=[$OUT]"
run -unset-
[ "$RC" -eq 0 ] && [ "$OUT" = 'held=off reason=unset' ] && ok "unset prints held=off reason=unset, exit 0" || bad "unset" "rc=$RC out=[$OUT]"
run ''
[ "$RC" -eq 0 ] && [ "$OUT" = 'held=off reason=unset' ] && ok "empty prints held=off reason=unset, exit 0" || bad "empty" "rc=$RC out=[$OUT]"

for v in yes ON 'on ' 1 true; do
    run "$v"
    if [ "$RC" -eq 2 ] && [ "$OUT" = "$NEXT" ]; then
        ok "[$v] exits 2 with only the next= line"
    else
        bad "[$v] is refused" "rc=$RC out=[$OUT]"
    fi
done
run 'secret-value-xyz'
case "$OUT$ERR" in
    *secret-value-xyz*) bad "a refused value is not echoed" "out=[$OUT] err=[$ERR]" ;;
    *) ok "a refused value is not echoed on stdout or stderr" ;;
esac
case "$OUT" in *held=*) bad "a refused value prints no held= line" "$OUT" ;; *) ok "a refused value prints no held= line" ;; esac

GUIDE=$(printf '%s\n' "$NEXT" | sed -n 's/.*(\(docs\/guides\/[^)]*\)).*/\1/p')
[ -f "$ROOT/$GUIDE" ] && ok "the guide the next= line names exists ($GUIDE)" || bad "the guide exists" "$ROOT/$GUIDE"

SHIRABE_HELD_PR=on bash "$S" extra >/dev/null 2>&1; RC=$?
[ "$RC" -eq 64 ] && ok "an argument other than --entry is a usage error (64)" || bad "an argument" "rc=$RC"
SHIRABE_HELD_PR=on bash "$S" --entry --entry >/dev/null 2>&1; RC=$?
[ "$RC" -eq 64 ] && ok "--entry twice is a usage error (64)" || bad "--entry twice" "rc=$RC"

# --entry: the same stdout, and the off line on stderr only when unset.
run -unset- --entry
[ "$RC" -eq 0 ] && [ "$OUT" = 'held=off reason=unset' ] && [ "$ERR" = "$OFF_LINE" ] \
    && ok "--entry, unset: held=off reason=unset, and exactly the off line on stderr" || bad "--entry, unset" "rc=$RC out=[$OUT] err=[$ERR]"
run '' --entry
[ "$RC" -eq 0 ] && [ "$ERR" = "$OFF_LINE" ] && ok "--entry, empty: the off line" || bad "--entry, empty" "rc=$RC err=[$ERR]"
run on --entry
[ "$RC" -eq 0 ] && [ "$OUT" = held=on ] && [ -z "$ERR" ] && ok "--entry, on: held=on, nothing on stderr" || bad "--entry, on" "rc=$RC out=[$OUT] err=[$ERR]"
run off --entry
[ "$RC" -eq 0 ] && [ "$OUT" = 'held=off reason=off' ] && [ -z "$ERR" ] && ok "--entry, off: nothing on stderr" || bad "--entry, off" "rc=$RC out=[$OUT] err=[$ERR]"
run maybe --entry
[ "$RC" -eq 2 ] && [ "$OUT" = "$NEXT" ] && ! grep -qF "$OFF_LINE" <<<"$ERR" && ok "--entry, another value: exit 2, the next= line, no off line" || bad "--entry, another value" "rc=$RC out=[$OUT] err=[$ERR]"
run -unset-
[ -z "$ERR" ] && ok "without --entry, unset prints nothing on stderr" || bad "without --entry, unset" "err=[$ERR]"

# The one reader: no other shell script reads the variable. Tests set it
# for the scripts they run, and a next= line may name it; neither reads it.
# A read is an expansion, a printenv or env lookup, an awk ENVIRON lookup,
# or a name handed to indirect expansion; the pattern covers each shape.
READ_RE='\$\{?SHIRABE_HELD_PR|printenv[[:space:]]+SHIRABE_HELD_PR|env[[:space:]]*\|.*SHIRABE_HELD_PR|ENVIRON\[.SHIRABE_HELD_PR|=[[:space:]]*["'\'']?SHIRABE_HELD_PR["'\'']?[[:space:]]*;?[[:space:]]*.*\$\{!'
MISSED=
for shape in 'v=$SHIRABE_HELD_PR' 'v=${SHIRABE_HELD_PR:-}' 'v=$(printenv SHIRABE_HELD_PR)' \
    'v=$(env | grep SHIRABE_HELD_PR)' "awk 'BEGIN{print ENVIRON[\"SHIRABE_HELD_PR\"]}'" \
    'n=SHIRABE_HELD_PR; v=${!n}'; do
    grep -qE "$READ_RE" <<<"$shape" || MISSED="$MISSED [$shape]"
done
[ -z "$MISSED" ] && ok "the one-reader pattern matches every read shape" || bad "the one-reader pattern" "missed:$MISSED"
grep -qE "$READ_RE" <<<'next=set SHIRABE_HELD_PR to on or off' \
    && bad "the one-reader pattern" "matched a next= line that only names the variable" \
    || ok "the one-reader pattern does not match a line that only names the variable"
if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    READERS=$(git -C "$ROOT" grep --untracked -lE "$READ_RE" -- '*.sh' ':!*_test.sh' | LC_ALL=C sort | tr '\n' ' ')
    WANT='scripts/held-setting.sh '
    [ "$READERS" = "$WANT" ] && ok "held-setting.sh is the only script that reads SHIRABE_HELD_PR" \
        || bad "the one reader" "scripts naming it: [$READERS]"
else
    echo "SKIP: not a git checkout; the one-reader check needs git grep"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
