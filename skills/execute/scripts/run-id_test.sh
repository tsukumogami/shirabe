#!/usr/bin/env bash
# run-id_test.sh — run-id.sh's modes, against a file-backed koto stub
# Part of the execute skill
#
# Asserts:
#   get    mints a 32-hex id once, stores it as run_id, and returns the same
#          id on every later call; two sessions get different ids
#   seed   stores a given id only when the session has none
#   adopt  stores a given id whether or not the session has one
#   marker prints the one id a body's marker lines name; none exits 67; two
#          ids or a malformed marker exit 65
#   stamp, restamp, carry are no longer offered: each exits 2 with a next=
#          line saying markers are no longer written, and leaves the body
#          alone
#   usage errors exit 64; a failing koto exits 66
#
# Usage: run-id_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNID="$SCRIPT_DIR/run-id.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/run-id-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/ctx"

# koto stub: `koto context exists|get|add <session> <key>`, one file per key.
cat > "$BIN/koto" <<'STUB'
#!/usr/bin/env bash
ctx="${KOTO_CTX:?}"
[ -f "$ctx/fail" ] && exit 1
[ "$1" = context ] || { echo "koto stub: only context" >&2; exit 2; }
f="$ctx/$3.$4"
case "$2" in
    exists)
        [ -f "$ctx/exists-rc" ] && exit "$(cat "$ctx/exists-rc")"
        [ -f "$f" ] ;;
    get) [ -f "$f" ] && cat "$f" ;;
    add) cat > "$f" ;;
    *) exit 2 ;;
esac
STUB
chmod +x "$BIN/koto"

rid() { KOTO_CTX="$WORK/ctx" PATH="$BIN:$PATH" bash "$RUNID" "$@"; }

# --- get ---------------------------------------------------------------------------

rid get execute-demo >/dev/null 2>&1; RC0=$?
if [ "$RC0" -eq 67 ] && [ ! -f "$WORK/ctx/execute-demo.run_id" ]; then
    pass "get on a session with no id exits 67 and mints nothing"
else
    fail "get on a session with no id: exit $RC0, stored [$(cat "$WORK/ctx/execute-demo.run_id" 2>/dev/null)]"
fi
A1=$(rid mint execute-demo); RC1=$?
A2=$(rid get execute-demo); RC2=$?
B1=$(rid mint execute-other)
A3=$(rid mint execute-demo)
if [ "$A3" = "$A1" ]; then pass "mint on a session that has an id returns it and mints no second one"; else fail "mint replaced an existing id: [$A1] then [$A3]"; fi
if [ "$RC1" -eq 0 ] && [[ $A1 =~ ^[0-9a-f]{32}$ ]]; then pass "mint mints a 32-hex id"; else fail "mint: [$A1] exit $RC1"; fi
if [ "$RC2" -eq 0 ] && [ "$A1" = "$A2" ]; then pass "get returns the minted id"; else fail "get after mint: [$A1] then [$A2]"; fi
if [ "$(cat "$WORK/ctx/execute-demo.run_id")" = "$A1" ]; then pass "mint stores the id as run_id"; else fail "run_id not stored"; fi
if [ "$A1" != "$B1" ]; then pass "two sessions get different ids"; else fail "two sessions share [$A1]"; fi

# --- seed --------------------------------------------------------------------------

S=0123456789abcdef0123456789abcdef
rid seed execute-fresh "$S"
if [ "$(rid get execute-fresh)" = "$S" ]; then pass "seed stores the id on a session with none"; else fail "seed did not store"; fi
rid seed execute-demo "$S"
if [ "$(rid get execute-demo)" = "$A1" ]; then pass "seed leaves an existing id alone"; else fail "seed overwrote an existing id"; fi

# --- adopt -------------------------------------------------------------------------

rid seed execute-adopt "$A1"
rid adopt execute-adopt "$S"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(rid get execute-adopt)" = "$S" ]; then pass "adopt overwrites a session's existing id"; else fail "adopt: exit $RC, id [$(rid get execute-adopt)]"; fi
rid adopt execute-adopt-fresh "$S"; RC=$?
if [ "$RC" -eq 0 ] && [ "$(rid get execute-adopt-fresh)" = "$S" ]; then pass "adopt stores the id on a session with none"; else fail "adopt on a fresh session: exit $RC"; fi

# --- marker ------------------------------------------------------------------------

marker_of() { # marker_of <body> -- sets MOUT and MRC
    printf '%b' "$1" > "$WORK/m.md"
    MOUT=$(rid marker "$WORK/m.md" 2>/dev/null)
    MRC=$?
}
marker_of "Body.\n\n<!-- shirabe-run: $S -->\n"
[ "$MRC" -eq 0 ] && [ "$MOUT" = "$S" ] && pass "marker prints the id of a body's one marker" || fail "marker one: exit $MRC [$MOUT]"
marker_of "Body.\n  <!-- shirabe-run: $S -->  \nmore\n<!-- shirabe-run: $S -->\n"
[ "$MRC" -eq 0 ] && [ "$MOUT" = "$S" ] && pass "marker reads an indented marker and a repeat of the same id as that id" || fail "marker repeat: exit $MRC [$MOUT]"
marker_of "Body with no marker.\n"
[ "$MRC" -eq 67 ] && [ -z "$MOUT" ] && pass "marker on a body with none exits 67" || fail "marker none: exit $MRC [$MOUT]"
marker_of "Body.\n<!-- shirabe-run: $S -->\n<!-- shirabe-run: $A1 -->\n"
[ "$MRC" -eq 65 ] && [ -z "$MOUT" ] && pass "marker on a body naming two runs exits 65" || fail "marker two: exit $MRC [$MOUT]"
marker_of "Body.\n<!-- shirabe-run: not-an-id -->\n"
[ "$MRC" -eq 65 ] && [ -z "$MOUT" ] && pass "marker on a malformed marker exits 65" || fail "marker malformed: exit $MRC [$MOUT]"
marker_of "Body.\n<!-- shirabe-run: $S -->\n<!--shirabe-run: $S-->\n"
[ "$MRC" -eq 65 ] && pass "marker refuses a loosely spaced copy beside a well-formed one (65)" || fail "marker loose: exit $MRC [$MOUT]"

# --- stamp, restamp, carry: no longer offered ----------------------------------------

printf 'Implements docs/plans/PLAN-x.md.\n' > "$WORK/body.md"
cp "$WORK/body.md" "$WORK/before.md"
for m in "stamp $S $WORK/body.md" "restamp $S $WORK/body.md" "carry $WORK/before.md $WORK/body.md"; do
    # shellcheck disable=SC2086
    OUT=$(rid $m 2>/dev/null); RC=$?
    if [ "$RC" -eq 2 ] && [ "$OUT" = "next=markers are no longer written; a pull request is the fleet's when its record lists it (skills/execute/scripts/held/held-own.sh)" ] \
        && cmp -s "$WORK/body.md" "$WORK/before.md"; then
        pass "${m%% *} exits 2 with a next= line and leaves the body alone"
    else
        fail "${m%% *}: exit $RC [$OUT] body [$(cat "$WORK/body.md")]"
    fi
done

# --- usage and failures ------------------------------------------------------------

expect_rc() { # expect_rc <label> <rc> <args...>
    local label="$1" want="$2"; shift 2
    rid "$@" >/dev/null 2>&1
    local rc=$?
    if [ "$rc" -eq "$want" ]; then pass "$label (exit $want)"; else fail "$label: want exit $want, got $rc"; fi
}
expect_rc "no mode" 64
expect_rc "unknown mode" 64 forge execute-demo
expect_rc "mint without a session" 64 mint
expect_rc "get without a session" 64 get
expect_rc "get with a bad session name" 64 get '-x'
expect_rc "seed with a bad id" 64 seed execute-demo ABC
expect_rc "adopt with a bad id" 64 adopt execute-demo ABC
expect_rc "adopt without an id" 64 adopt execute-demo
expect_rc "marker on a missing file" 74 marker "$WORK/nope.md"
expect_rc "marker without a file" 64 marker
touch "$WORK/ctx/fail"
expect_rc "mint when every koto call fails (the add of a fresh id fails)" 66 mint execute-brand-new
rm -f "$WORK/ctx/fail"
echo 2 > "$WORK/ctx/exists-rc"
expect_rc "get when koto context exists errors (not 'absent'): an error, not a new id" 66 get execute-demo
expect_rc "mint when koto context exists errors: an error, not a second id" 66 mint execute-demo
rm -f "$WORK/ctx/exists-rc"
if [ "$(cat "$WORK/ctx/execute-demo.run_id")" = "$A1" ]; then
    pass "an exists error left the stored id untouched"
else
    fail "an exists error changed the stored id"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
