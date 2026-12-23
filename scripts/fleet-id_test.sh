#!/usr/bin/env bash
# fleet-id_test.sh -- scripts/fleet-id.sh against a file-backed koto stub.
#
# Asserts:
#   mint   stores a 32-character lowercase hex id as fleet_id and prints
#          fleet_id=<id>; two mints in a row give different ids
#   get    prints fleet_id=<id> when the key exists; with none exits 3 with a
#          next= line naming `fleet-id.sh mint <session>`
#   set    records a given id; an invalid id exits 2 with a next= line,
#          writes nothing and isn't echoed
#   session prints session=fleet-<id>; an invalid id exits 2
#   ensure sets a given id, keeps an existing one, mints when there is none
#   take   removes --fleet=<id> from an args file and prints fleet=<id>;
#          leaves a file without it alone; refuses a malformed, bare or
#          repeated --fleet with exit 2, the file untouched
#   a failing koto exits 4 with a next= line; usage errors exit 64
#   the fleet id reaches no gh or git call: every mode runs with gh and git
#          stand-ins that log their arguments and stdin, and the logs never
#          carry the id
#
# Usage: fleet-id_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
F="$HERE/fleet-id.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fleet-id-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/ctx"
export LOG="$WORK/calls.log"
: >"$LOG"

# koto stub: `koto context exists|get|add <session> <key>`, one file per key.
cat >"$BIN/koto" <<'STUB'
#!/usr/bin/env bash
ctx="${KOTO_CTX:?}"
[ -f "$ctx/fail" ] && exit 2
[ "$1" = context ] || { echo "koto stub: only context" >&2; exit 2; }
f="$ctx/$3.$4"
case "$2" in
    exists) [ -f "$f" ] ;;
    get) [ -f "$f" ] && cat "$f" ;;
    add) cat >"$f" ;;
    *) exit 2 ;;
esac
STUB
# gh and git stand-ins: log every argument and stdin, then succeed. fleet-id.sh
# should call neither; anything they log is checked for the id below.
for tool in gh git; do
    cat >"$BIN/$tool" <<STUB
#!/usr/bin/env bash
printf '$tool %s\n' "\$*" >>"\$LOG"
[ -t 0 ] || cat >>"\$LOG"
exit 0
STUB
done
chmod +x "$BIN/koto" "$BIN/gh" "$BIN/git"

fid() { KOTO_CTX="$WORK/ctx" PATH="$BIN:$PATH" bash "$F" "$@"; }
RE='^fleet_id=[0-9a-f]{32}$'
IDS=""

# --- mint ----------------------------------------------------------------------

M1=$(fid mint scope-demo); RC1=$?
M2=$(fid mint scope-demo); RC2=$?
IDS="$IDS ${M1#fleet_id=} ${M2#fleet_id=}"
if [ "$RC1" -eq 0 ] && [[ $M1 =~ $RE ]]; then ok "mint prints fleet_id=<32 hex>"; else bad "mint" "rc=$RC1 out=[$M1]"; fi
if [ "$(cat "$WORK/ctx/scope-demo.fleet_id")" = "${M2#fleet_id=}" ]; then ok "mint stores the id as fleet_id"; else bad "mint stores" "$(cat "$WORK/ctx/scope-demo.fleet_id")"; fi
if [ "$RC2" -eq 0 ] && [ "$M1" != "$M2" ]; then ok "two mints in a row give different ids"; else bad "two mints" "[$M1] [$M2]"; fi

# --- get -----------------------------------------------------------------------

G=$(fid get scope-demo); RC=$?
[ "$RC" -eq 0 ] && [ "$G" = "$M2" ] && ok "get prints the stored id" || bad "get" "rc=$RC out=[$G]"
G=$(fid get scope-none 2>/dev/null); RC=$?
if [ "$RC" -eq 3 ] && grep -q '^next=.*fleet-id.sh mint scope-none' <<<"$G" && [ ! -f "$WORK/ctx/scope-none.fleet_id" ]; then
    ok "get with no key exits 3 naming fleet-id.sh mint <session>, minting nothing"
else
    bad "get with no key" "rc=$RC out=[$G]"
fi

# --- set -----------------------------------------------------------------------

ID=0123456789abcdef0123456789abcdef
O=$(fid set work-on-x "$ID"); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "fleet_id=$ID" ] && [ "$(cat "$WORK/ctx/work-on-x.fleet_id")" = "$ID" ] \
    && ok "set records a given id" || bad "set" "rc=$RC out=[$O]"
for badid in 0123456789ABCDEF0123456789ABCDEF 0123456789abcdef 0123456789abcdef0123456789abcdef0 'zz56789abcdef0123456789abcdefzz' ''; do
    O=$(fid set work-on-bad "$badid" 2>"$WORK/err"); RC=$?
    E=$(cat "$WORK/err")
    if [ "$RC" -eq 2 ] && grep -q '^next=' <<<"$O" && [ ! -f "$WORK/ctx/work-on-bad.fleet_id" ] \
        && { [ -z "$badid" ] || ! grep -qF -- "$badid" <<<"$O"$'\n'"$E"; }; then
        ok "set refuses [$badid]: exit 2, next=, nothing written, not echoed"
    else
        bad "set refuses [$badid]" "rc=$RC out=[$O] err=[$E]"
    fi
done

# --- session -------------------------------------------------------------------

O=$(fid session "$ID"); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "session=fleet-$ID" ] && ok "session prints session=fleet-<id>" || bad "session" "rc=$RC out=[$O]"
O=$(fid session not-an-id 2>/dev/null); RC=$?
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$O" && ok "session refuses an invalid id (2)" || bad "session invalid" "rc=$RC out=[$O]"

# --- ensure --------------------------------------------------------------------

O=$(fid ensure deliver-a); RC=$?
IDS="$IDS ${O#fleet_id=}"
[ "$RC" -eq 0 ] && [[ $O =~ $RE ]] && ok "ensure mints on a session with none" || bad "ensure mint" "rc=$RC out=[$O]"
O2=$(fid ensure deliver-a)
[ "$O2" = "$O" ] && ok "ensure keeps an existing id" || bad "ensure keeps" "[$O] then [$O2]"
O3=$(fid ensure deliver-a "$ID")
[ "$O3" = "fleet_id=$ID" ] && [ "$(cat "$WORK/ctx/deliver-a.fleet_id")" = "$ID" ] && ok "ensure records a given id over an existing one" || bad "ensure given" "[$O3]"
O=$(fid ensure deliver-a nope 2>/dev/null); RC=$?
[ "$RC" -eq 2 ] && [ "$(cat "$WORK/ctx/deliver-a.fleet_id")" = "$ID" ] && ok "ensure refuses an invalid id and keeps the stored one" || bad "ensure invalid" "rc=$RC"

# --- take ----------------------------------------------------------------------

A="$WORK/args.json"
printf '["my-topic","--fleet=%s","--auto"]' "$ID" >"$A"
O=$(fid take "$A"); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "fleet=$ID" ] && [ "$(jq -c . "$A")" = '["my-topic","--auto"]' ] \
    && ok "take prints fleet=<id> and removes the token" || bad "take" "rc=$RC out=[$O] file=$(cat "$A")"
printf '["my-topic","--auto"]' >"$A"
O=$(fid take "$A"); RC=$?
[ "$RC" -eq 0 ] && [ -z "$O" ] && [ "$(jq -c . "$A")" = '["my-topic","--auto"]' ] \
    && ok "take on a file without --fleet prints nothing and leaves it" || bad "take none" "rc=$RC out=[$O]"
printf '["my-topic","--fleet","%s","--auto"]' "$ID" >"$A"
O=$(fid take "$A" 2>"$WORK/err"); RC=$?
[ "$RC" -eq 0 ] && [ "$O" = "fleet=$ID" ] && [ "$(jq -c . "$A")" = '["my-topic","--auto"]' ] \
    && ok "take reads the id from the next token and removes both" || bad "take two tokens" "rc=$RC out=[$O] $(cat "$A")"
for case_ in "[\"t\",\"--fleet\",\"--auto\",\"$ID\"]" "[\"t\",\"--fleet\",\"$ID\",\"--fleet=$ID\"]" '["t","--fleet=ABC"]' '["t","--fleet="]' '["t","--fleet"]' \
    "[\"t\",\"--fleet=$ID\",\"--fleet=$ID\"]" '["t","--fleet=0123456789abcdef0123456789abcdef; rm -rf x"]'; do
    printf '%s' "$case_" >"$A"
    O=$(fid take "$A" 2>"$WORK/err"); RC=$?
    if [ "$RC" -eq 2 ] && grep -q '^next=' <<<"$O" && [ "$(cat "$A")" = "$case_" ] \
        && ! grep -q '^fleet=' <<<"$O"; then
        ok "take refuses $case_ (exit 2, next=, file untouched)"
    else
        bad "take refuses $case_" "rc=$RC out=[$O] file=$(cat "$A")"
    fi
done
case "$(cat "$WORK/err")$O" in *'rm -rf'*) bad "take does not echo a refused value" ;; *) ok "take does not echo a refused value" ;; esac
printf '{"not":"array"}' >"$A"
fid take "$A" >/dev/null 2>&1; RC=$?
[ "$RC" -eq 64 ] && ok "take on a file that is not a token array is a usage error" || bad "take non-array" "rc=$RC"

# --- failures and usage ----------------------------------------------------------

touch "$WORK/ctx/fail"
O=$(fid mint scope-f 2>/dev/null); RC=$?
[ "$RC" -eq 4 ] && grep -q '^next=' <<<"$O" && ok "a failing koto exits 4 with a next= line" || bad "koto failure" "rc=$RC out=[$O]"
O=$(fid get scope-f 2>/dev/null); RC=$?
[ "$RC" -eq 4 ] && ok "get on a failing koto exits 4, not 3" || bad "get failure" "rc=$RC"
rm -f "$WORK/ctx/fail"
fid >/dev/null 2>&1; RC=$?
[ "$RC" -eq 64 ] && ok "no mode is a usage error" || bad "no mode" "rc=$RC"
fid mint 'bad session' >/dev/null 2>&1; RC=$?
[ "$RC" -eq 64 ] && ok "a malformed session name is a usage error" || bad "bad session" "rc=$RC"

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
    LC_ALL=$UTF8 PATH="$WORK/never:$BIN:$PATH" bash "$F" "$@" >/dev/null 2>&1
    rc=$?
    if [ "$rc" -eq 64 ] && [ ! -s "$WORK/never.log" ]; then ok "$what: usage, koto never asked"
    else bad "$what" "rc=$rc koto=[$(cat "$WORK/never.log")]"; fi
}
LONG=$(printf '%0256d' 0)
ACCENT=$(printf 'scope-\303\251')
for mode in mint get ensure; do
    refuses "$mode with a 256-byte name" "$mode" "$LONG"
    refuses "$mode with a letter outside ASCII" "$mode" "$ACCENT"
done
refuses "set with a 256-byte name" set "$LONG" 0123456789abcdef0123456789abcdef
refuses "set with a letter outside ASCII" set "$ACCENT" 0123456789abcdef0123456789abcdef

# --- the id stays off GitHub ----------------------------------------------------

LEAK=""
for id in $IDS $ID; do
    grep -qF -- "$id" "$LOG" && LEAK="$LEAK $id"
done
[ -z "$LEAK" ] && ok "no gh or git call carried a fleet id" || bad "fleet id in a gh or git call" "$LEAK"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
