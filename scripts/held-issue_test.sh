#!/usr/bin/env bash
# held-issue_test.sh -- scripts/held-issue.sh's get and set against a
# file-backed koto stub.
#
# Asserts:
#   set    stores the reference and prints issue=<ref>
#   get    prints it back; with none exits 3 with a next= line
#   a failing koto exits 4; a name no koto session can have is a usage error
#          (64) with koto never asked
#
# Usage: held-issue_test.sh
# Exit codes: 0 all pass, 1 a failure. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
H="$HERE/held-issue.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-issue-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/ctx"

# koto stub: `koto context exists|get|add <session> <key>`, one file per key.
cat >"$BIN/koto" <<'STUB'
#!/usr/bin/env bash
ctx="${KOTO_CTX:?}"
[ -f "$ctx/fail" ] && exit 2
f="$ctx/$3.$4"
case "$1 $2" in
    "context exists") [ -f "$f" ] ;;
    "context get") [ -f "$f" ] && cat "$f" ;;
    "context add") cat >"$f" ;;
    *) exit 2 ;;
esac
STUB
chmod +x "$BIN/koto"
hid() { KOTO_CTX="$WORK/ctx" PATH="$BIN:$PATH" bash "$H" "$@" 2>/dev/null; }

O=$(hid get scope-a); RC=$?
[ "$RC" -eq 3 ] && grep -q '^next=' <<<"$O" && ok "get with none exits 3 with a next= line" || bad "get with none" "rc=$RC out=[$O]"
O=$(hid set scope-a acme/widgets#7); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "issue=acme/widgets#7" ] && ok "set prints the reference" || bad "set" "rc=$RC out=[$O]"
O=$(hid get scope-a); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "issue=acme/widgets#7" ] && ok "get prints it back" || bad "get" "rc=$RC out=[$O]"
touch "$WORK/ctx/fail"
hid get scope-a >/dev/null; RC=$?
[ "$RC" -eq 4 ] && ok "a failing koto exits 4" || bad "a failing koto" "rc=$RC"
rm -f "$WORK/ctx/fail"

# Names no koto session can have (tsukumogami/shirabe#2953): refused before koto,
# here a stand-in that logs every call.
mkdir -p "$WORK/never"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"${0%%/*}.log"\nexit 2\n' >"$WORK/never/koto"
chmod +x "$WORK/never/koto"
# Under a UTF-8 locale bash's [a-z] also matches an accented letter, which koto
# refuses in a name. A host where it doesn't runs these under C.
UTF8=C
(LC_ALL=en_US.UTF-8; [[ $(printf '\303\251') =~ ^[a-z]$ ]]) 2>/dev/null && UTF8=en_US.UTF-8
refuses() { # <what> <args...>
    local what=$1 rc
    shift
    : >"$WORK/never.log"
    LC_ALL=$UTF8 PATH="$WORK/never:$BIN:$PATH" bash "$H" "$@" >/dev/null 2>&1
    rc=$?
    if [ "$rc" -eq 64 ] && [ ! -s "$WORK/never.log" ]; then ok "$what: usage, koto never asked"
    else bad "$what" "rc=$rc koto=[$(cat "$WORK/never.log")]"; fi
}
LONG=$(printf '%0256d' 0)
ACCENT=$(printf 'scope-\303\251')
refuses "get with a 256-byte name" get "$LONG"
refuses "get with a letter outside ASCII" get "$ACCENT"
refuses "set with a 256-byte name" set "$LONG" acme/widgets#7
refuses "set with a letter outside ASCII" set "$ACCENT" acme/widgets#7

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
