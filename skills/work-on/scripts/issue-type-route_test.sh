#!/usr/bin/env bash
# issue-type-route_test.sh -- issue-type-route.sh against a koto stand-in.
#
# issue_type_routing's code_route gate: exit 0 takes the code route on entry
# with nothing asked, exit 1 leaves the question to the agent. Covers:
#
#   code       a code hint and a script path; a code hint and a SKILL.md
#              (instruction as well as docs); a rename whose new side is code
#   ask        a code hint and only docs/*.md and README.md; a docs hint and a
#              task hint over a script path; no changed_paths.txt; a
#              changed_paths.txt with headers and no path lines; a read koto
#              refuses
#   a due test an edited test waits for a panel (test-change.sh status
#              --before-verification exits 3, 4 or 5) in a run a panel has
#              recorded in: code, over a task hint, a docs hint and
#              documentation alone
#   as before  nothing due; no panel on record, which asks status nothing; a
#              status or a record that can't answer, or answers too late, which
#              the `route:` line then says
#   bad args   a missing argument, an extra one, a bad session name: each
#              asks (exit 1, a `route: ask` line), since the gate's edges
#              name only 0 and 1
#
# The real review-level.sh classifies, from the shipped rules file. For the
# due tests the script runs from a folder of its own beside a test-change.sh
# stand-in; late-test-rounds_test.sh asks the real one.
#
# Usage: bash skills/work-on/scripts/issue-type-route_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/issue-type-route.sh"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "[$3] lacks [$2]" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home"
mkdir -p "$HOME"

# koto: context exists|get <s> <key>  files under $SHIM_STORE/<s>;
#       SHIM_FAIL_GET=1 fails every get, SHIM_FAIL_KEY=<key> that key's
BIN="$W/bin"
STORE="$W/store"
mkdir -p "$BIN" "$STORE"
cat > "$BIN/koto" <<'SHIM'
#!/usr/bin/env bash
[ "$1" = context ] || { echo "shim: unsupported $*" >&2; exit 2; }
f="$SHIM_STORE/$3/$4"
case "$2" in
    exists) [ -f "$f" ] ;;
    get) { [ -z "${SHIM_FAIL_GET:-}" ] && [ "$4" != "${SHIM_FAIL_KEY:-}" ]; } || { echo "shim: refused" >&2; exit 2; }
         [ -f "$f" ] || exit 1; cat "$f" ;;
    *) echo "shim: unsupported $*" >&2; exit 2 ;;
esac
SHIM
chmod +x "$BIN/koto"
export SHIM_STORE="$STORE"

OUT="" RC=0
run() {
    OUT=$(PATH="$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
}
# paths <session> <line>...: a changed_paths.txt with its two header lines.
paths() {
    local s=$1
    shift
    mkdir -p "$STORE/$s"
    { printf 'base: abc123\ncommits: 2\n'; printf '%s\n' "$@"; } > "$STORE/$s/changed_paths.txt"
}
T=$(printf '\t')

# --- code, from the facts --------------------------------------------------------
paths c1 "M${T}scripts/build.sh" "M${T}docs/guide.md"
run c1 code
eq "a code hint and a script path: exit 0" 0 "$RC"
has "a code hint and a script path: names the path" "route: code (scripts/build.sh is not documentation)" "$OUT"

paths c2 "M${T}skills/x/SKILL.md"
run c2 code
eq "a code hint and a SKILL.md: exit 0" 0 "$RC"

paths c3 "R100${T}docs/old.md${T}scripts/new.sh"
run c3 code
eq "a rename whose new side is code: exit 0" 0 "$RC"
has "a rename whose new side is code: names the new side" "scripts/new.sh" "$OUT"

# --- the agent is asked ------------------------------------------------------------
paths a1 "M${T}docs/guide.md" "A${T}docs/designs/DESIGN-x.md" "M${T}README.md"
run a1 code
eq "a code hint and only docs/*.md and README.md: exit 1" 1 "$RC"
has "documentation only: says so" "every changed path is documentation" "$OUT"

paths a2 "M${T}scripts/build.sh"
run a2 docs
eq "a docs hint over a script path: exit 1" 1 "$RC"
has "a docs hint: names the hint" "the type hint is docs" "$OUT"
run a2 task
eq "a task hint over a script path: exit 1" 1 "$RC"
run a2 ""
eq "an empty hint: exit 1" 1 "$RC"

mkdir -p "$STORE/a3"
run a3 code
eq "no changed_paths.txt: exit 1" 1 "$RC"
has "no changed_paths.txt: says so" "no changed_paths.txt recorded" "$OUT"

paths a4
run a4 code
eq "headers and no path lines: exit 1" 1 "$RC"
has "headers and no path lines: says so" "no changed paths" "$OUT"

SHIM_FAIL_GET=1 run a2 code
eq "a read koto refuses: exit 1" 1 "$RC"

# --- bad arguments ask -----------------------------------------------------------
# asks <label>: the last run exited 1 with a `route: ask` line.
asks() {
    eq "$1: exit 1" 1 "$RC"
    has "$1: a route: ask line" "route: ask" "$OUT"
}
run c1
asks "a missing hint"
run
asks "no arguments"
run c1 code extra
asks "an extra argument"
run "bad name" code
asks "a bad session name"
run -x code
asks "a session name that looks like a flag"

# --- a test that waits for a panel ------------------------------------------------
# The script beside a status that prints $STATUS_SAYS and exits $STATUS_EXIT,
# after $STATUS_SLEEP seconds. Each call leaves its arguments in $W/asked.
mkdir -p "$W/beside"
cp "$SCRIPT" "$W/beside/issue-type-route.sh"
printf '#!/usr/bin/env bash\nexec "%s/review-level.sh" "$@"\n' "$HERE" > "$W/beside/review-level.sh"
cat > "$W/beside/test-change.sh" <<'SHIM'
#!/usr/bin/env bash
echo "$*" >> "$ASKED"
if [ -n "${STATUS_SLEEP:-}" ]; then sleep "$STATUS_SLEEP" & echo "$!" > "$ASKED.child"; wait; fi
printf '%s\n' "${STATUS_SAYS:-}"
exit "${STATUS_EXIT:-0}"
SHIM
chmod +x "$W/beside/"*.sh
export ASKED="$W/asked"
SCRIPT="$W/beside/issue-type-route.sh"
# judged <session>: a panel recorded a seat in the run.
judged() { printf '{"seats": {"review/architect": {"round": 1}}}\n' > "$STORE/$1/verdict_ledger.json"; }
DUE="late round: counts, 0 of 2 used, at abc
held: tests/a b_test.sh due for review
held: tests/c_test.sh due for qa"

paths d1 "M${T}scripts/build.sh"
judged d1
paths d2 "M${T}docs/guide.md"
judged d2
for code in 3 4 5; do
    export STATUS_EXIT=$code STATUS_SAYS="$DUE"
    for hint in task docs ""; do
        run d1 "$hint"
        eq "a due test (status $code), hint [$hint]: exit 0" 0 "$RC"
        has "a due test (status $code), hint [$hint]: names the test" "route: code (tests/a b_test.sh " "$OUT"
    done
    run d2 code
    eq "a due test (status $code), documentation alone: exit 0" 0 "$RC"
    has "a due test (status $code), documentation alone: names the test" "route: code (tests/a b_test.sh " "$OUT"
done
: > "$ASKED"
run d1 task
eq "status is asked once, before verification" "status d1 --before-verification" "$(cat "$ASKED")"
eq "one line is printed" 1 "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')"
rm "$STORE/d1/changed_paths.txt"
run d1 code
eq "a due test needs no changed_paths.txt: exit 0" 0 "$RC"
paths d1 "M${T}scripts/build.sh"

# Nothing due, as after the panel has judged since: the route is as before.
export STATUS_EXIT=0 STATUS_SAYS="not due: no edited test waits for a panel's judgment"
run d1 task
eq "nothing due, a task hint: exit 1" 1 "$RC"
eq "nothing due, a task hint: the line is as before" "route: ask (the type hint is task, not code)" "$OUT"
run d2 code
eq "nothing due, documentation alone: the line is as before" "route: ask (every changed path is documentation)" "$OUT"
run d1 code
eq "nothing due, a code hint: the line is as before" "route: code (scripts/build.sh is not documentation)" "$OUT"

# No panel on record: status isn't asked.
export STATUS_EXIT=4 STATUS_SAYS="$DUE"
: > "$ASKED"
paths n1 "M${T}scripts/build.sh"
run n1 docs
eq "no verdict record: the line is as before" "route: ask (the type hint is docs, not code)" "$OUT"
echo '{"seats": {}}' > "$STORE/n1/verdict_ledger.json"
run n1 docs
eq "a record with no seat: the line is as before" "route: ask (the type hint is docs, not code)" "$OUT"
eq "without a panel on record status isn't asked" "" "$(cat "$ASKED")"

# It can't tell: as before, and the line says so.
# untold <label> <words>: d1 with a docs hint asks, with a code hint takes code,
# and both lines carry the words.
untold() {
    run d1 docs
    eq "$1, a docs hint: exit 1" 1 "$RC"
    has "$1, a docs hint: the hint is still named" "route: ask (the type hint is docs, not code" "$OUT"
    has "$1, a docs hint: says so" "$2" "$OUT"
    run d1 code
    eq "$1, a code hint: exit 0" 0 "$RC"
    has "$1, a code hint: says so" "$2" "$OUT"
}
for code in 1 2 64 66 127; do
    export STATUS_EXIT=$code
    untold "status exits $code" "whether an edited test is due is not known: test-change.sh status exited $code"
done
export STATUS_EXIT=4 STATUS_SLEEP=30 ISSUE_TYPE_ROUTE_LIMIT=1
began=$(date +%s)
untold "status is too slow" "whether an edited test is due is not known: test-change.sh status took longer than 1s"
took=$(($(date +%s) - began))
if [ "$took" -lt 15 ]; then ok "both slow calls were cut short"; else bad "both slow calls were cut short" "${took}s"; fi
child=$(cat "$ASKED.child" 2>/dev/null)
if [ -z "$child" ]; then bad "what the slow status started is stopped too" "status was never asked"
elif kill -0 "$child" 2>/dev/null; then bad "what the slow status started is stopped too" "still running"
else ok "what the slow status started is stopped too"; fi
unset STATUS_SLEEP ISSUE_TYPE_ROUTE_LIMIT
echo '{"seats"' > "$STORE/d1/verdict_ledger.json"
untold "a verdict record that doesn't parse" "whether an edited test is due is not known: the verdict record could not be read"
judged d1
export SHIM_FAIL_KEY=verdict_ledger.json
untold "a verdict record koto refuses" "whether an edited test is due is not known: the verdict record could not be read"
unset SHIM_FAIL_KEY

echo
echo "issue-type-route: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
