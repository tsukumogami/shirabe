#!/usr/bin/env bash
# state-write-race_test.sh -- two record writers on one run never lose each
# other's rows (shirabe#2059): the record's write lock (state-read.sh
# rs_write_lock_path, state-write-core.sh core_lock) is held from a writer's
# compare on the written time to its last key.
#
# Covers:
#   1. a --told row written while the handover's --missing write
#      (handover-classify.sh writes through state-stored-set.sh, as here) has
#      passed its compare and not yet written its keys: the --told write is
#      refused record-changed (12), saying so, and lands when tried again on
#      the fresh record, as handover-classify.sh's set_row tries again; both
#      rows are then in the record and state-handover.sh reads the worker as
#      told. A koto wrapper first on PATH holds the handover's write at its
#      pending mark until the --told write has marked its own, or for
#      RACE_WAIT seconds when it can't: without the lock the --told write
#      passes its compare in that window and the handover's write then
#      replaces the Run section without it;
#   2. a record/meta left marked pending by a writer that stopped part way
#      (no live writer holding the lock): a reader reads past the mark, and
#      the next write lands, clears the mark and replaces the keys the
#      stopped writer had changed;
#   3. a lock whose holder is gone is taken over; one a live writer holds
#      past CORE_LOCK_WAIT refuses the write record-changed (12), leaving the
#      record and the lock as they were;
#   4. a write landing in the same second as the version it was edited from
#      gets a later written time, so a writer that read that version is still
#      refused;
#   5. a writer that takes the lock in a ( ) subshell (coordinate-open.sh
#      meta_set, state-open.sh chain_meta) leaves its parent's EXIT trap and
#      scratch directory alone: inside a subshell trap -p still prints the
#      parent's trap, and chaining it ran the parent's cleanup when the
#      subshell exited (shirabe#2345). The lock taken in the top shell still
#      chains that shell's trap, which runs once, at its exit;
#   6. a lock's age alone never makes it stale: one 1000 seconds old stays
#      held while its holder is alive, or while ps can't say when it started,
#      and is taken over when its process id belongs to a process started
#      after it;
#   7. a change held before its first section key, and before its mark is
#      cleared, is read whole by nobody (12), and finishes when it is let go.
#
# Usage: bash skills/coordinate/scripts/state-write-race_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RS="$HERE/state-stored-set.sh"
RH="$HERE/state-handover.sh"
WR="$HERE/state-write.sh"
unset CLAUDE_CODE_SESSION_ID NIWA_BIN

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR RS_RETRY_PAUSE=0
RM=(--scope roadmap --name plugin-system --repo "$REPO")
W=("${RM[@]}" --skip-session-checks)
mkdir -p "$KOTO_STORE/sessions/$SR"
LOCK="$(koto session dir "$SR")/record-write.lock"
TWO=$(record_json roadmap plugin-system | jq -c --argjson a "$(holding worker-f2)" \
    --argjson b "$(holding worker-f3 '{"unit": "Feature 3", "pull_request": ""}')" '.holdings = [$a, $b]')
run_rows() { session_state "$SR" | jq -r '[.run[] | select(.key == "told" or .key == "missing") | "\(.key)=\(.value)"] | sort | join(",")'; }

# The wrapper: on a write of record/meta marked pending, the writer whose
# RACE_ROLE is `first` says it is there and waits for the `second` writer's
# mark, up to RACE_WAIT seconds; the second says it has marked.
REAL_KOTO=$(command -v koto)
mkdir -p "$T/race-bin" "$T/race"
cat > "$T/race-bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-}" = "context add" ] && [ "\${4:-}" = record/meta ] && [ -n "\${RACE_ROLE:-}" ] \\
    && [ "\${5:-}" = --from-file ] && jq -e '.pending == true' "\${6:-}" > /dev/null 2>&1; then
    case "\$RACE_ROLE" in
        first)
            touch "$T/race/first-at-mark"
            n=0
            while [ ! -e "$T/race/second-marked" ] && [ "\$n" -lt "\$((RACE_WAIT * 10))" ]; do sleep 0.1; n=\$((n + 1)); done ;;
        second) touch "$T/race/second-marked" ;;
    esac
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/race-bin/koto"

echo "== a --told write while the handover's write is under way =="
db_init; seed_session "$SR" "$TWO"
bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>"$T/err"; eq "a coordinator address is set" 0 $?
rm -f "$T/race/"*
( PATH="$T/race-bin:$PATH" RACE_ROLE=first RACE_WAIT=3 bash "$RS" "${W[@]}" --missing worker-f3 --by "the handover" \
    >/dev/null 2>"$T/first.err"; echo $? > "$T/first.rc" ) &
FIRST=$!
n=0
while [ ! -e "$T/race/first-at-mark" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
[ -e "$T/race/first-at-mark" ] && ok "the handover's write reaches its pending mark" || bad "the handover's write reaches its pending mark" "$(cat "$T/first.err")"
# The coordinator's --told, tried again on record-changed as set_row does.
TRIES=
for try in 1 2 3; do
    PATH="$T/race-bin:$PATH" RACE_ROLE=second bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>"$T/second.$try.err"
    rc=$?
    TRIES="$TRIES$rc "
    [ "$rc" = 12 ] || break
done
wait "$FIRST"
eq "the handover's --missing write lands" 0 "$(cat "$T/first.rc")"
eq "the --told write is refused record-changed once, then lands" "12 0 " "$TRIES"
grep -q 'record-changed' "$T/second.1.err" && ok "  ... the refusal saying record-changed" \
    || bad "  ... the refusal saying record-changed" "$(cat "$T/second.1.err")"
eq "both rows are in the record" "missing=worker-f3,told=worker-f2" "$(run_rows)"
bash "$RH" "${RM[@]}" | jq -e '[.gaps[].gap] | index("not-told worker-f2") == null' >/dev/null \
    && ok "  ... and the handover reads worker-f2 as told" || bad "  ... and the handover reads worker-f2 as told" "$(bash "$RH" "${RM[@]}")"
eq "  ... and no lock is left" no "$([ -e "$LOCK" ] && echo yes || echo no)"
eq "  ... and record/meta isn't left pending" false "$(koto context get "$SR" record/meta | jq -r '.pending')"

echo "== a pending mark a stopped writer left =="
db_init; seed_session "$SR" "$TWO"
# A state edited from the record before the writer that stopped began.
state_json "$TWO" > "$T/before.json"
koto context get "$SR" record/meta > "$T/meta.json"
jq -c '.pending = true' "$T/meta.json" | koto context add "$SR" record/meta
# The stopped writer had changed record/holdings already.
koto context get "$SR" record/holdings | jq -c '.[0:1]' > "$T/half.json"
koto context add "$SR" record/holdings --from-file "$T/half.json"
bash "$RS" "${RM[@]}" --list >/dev/null 2>"$T/err"; rc=$?
eq "a reader reads past a pending mark no writer holds the lock for" 0 "$rc"
bash "$WR" "${RM[@]}" --skip-session-checks --state-file "$T/before.json" >/dev/null 2>"$T/err"; rc=$?
eq "the next write lands" 0 "$rc"
eq "  ... clearing the mark" false "$(koto context get "$SR" record/meta | jq -r '.pending')"
eq "  ... and replacing the stopped writer's keys with its state's" 2 "$(koto context get "$SR" record/holdings | jq length)"

echo "== a lock a gone writer left, and one a live writer holds =="
db_init; seed_session "$SR" "$TWO"
bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>"$T/err"
sh -c 'exit 0' & GONE=$!; wait "$GONE"
printf '%s %s\n' "$GONE" "$(date +%s)" > "$LOCK"
bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>"$T/err"; rc=$?
eq "a lock whose holder is gone is taken over" 0 "$rc"
eq "  ... and let go" no "$([ -e "$LOCK" ] && echo yes || echo no)"
SNAP=$(session_snapshot "$SR")
printf '%s %s\n' "$$" "$(date +%s)" > "$LOCK"
CORE_LOCK_WAIT=1 bash "$RS" "${W[@]}" --told worker-f3 --by lane-v2 >/dev/null 2>"$T/err"; rc=$?
eq "a lock a live writer holds past the wait is record-changed" 12 "$rc"
grep -q 'record-changed' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
eq "  ... writing nothing" "$SNAP" "$(session_snapshot "$SR")"
eq "  ... and leaving the other writer's lock" "$$" "$(cut -d' ' -f1 "$LOCK")"
rm -f "$LOCK"

echo "== a lock older than five minutes, and one whose process id was given out again =="
# A ps that says the process has run for $PS_ETIME, first on PATH; empty, it
# answers nothing and fails, as a ps that can't tell does.
mkdir -p "$T/ps-bin"
printf '#!/usr/bin/env bash\n[ -n "${PS_ETIME:-}" ] || exit 1\nprintf "%%s\\n" "$PS_ETIME"\n' > "$T/ps-bin/ps"
chmod +x "$T/ps-bin/ps"
db_init; seed_session "$SR" "$TWO"
bash "$RS" "${W[@]}" --run coordinator lane-v2 --by lane-v2 >/dev/null 2>"$T/err"
lock_aged() { printf '%s %s\n' "$1" "$(($(date +%s) - $2))" > "$LOCK"; }
told() { PATH="$T/ps-bin:$PATH" PS_ETIME=$1 CORE_LOCK_WAIT=1 bash "$RS" "${W[@]}" --told worker-f3 --by lane-v2 >/dev/null 2>"$T/err"; }
lock_aged "$$" 1000
told 20:00; eq "a lock 1000 seconds old, its holder alive since before it: still held" 12 $?
eq "  ... and left as it was" "$$" "$(cut -d' ' -f1 "$LOCK" 2>/dev/null)"
lock_aged "$$" 100000
told 1-04:00:00; eq "a lock over a day old, its holder alive for longer: still held" 12 $?
lock_aged "$$" 1000
told ""; eq "a lock whose holder's start can't be read: still held" 12 $?
lock_aged "$$" 1000
told 10:00; eq "a lock whose process id belongs to a process started after it is taken over" 0 $?
eq "  ... and let go" no "$([ -e "$LOCK" ] && echo yes || echo no)"
# The same rule with the host's own ps.
sleep 60 & LATER=$!
lock_aged "$LATER" 0
CORE_LOCK_WAIT=1 bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>"$T/err"; rc=$?
eq "the host's ps: a process started before the lock holds it" 12 "$rc"
lock_aged "$LATER" 1000
CORE_LOCK_WAIT=1 bash "$RS" "${W[@]}" --told worker-f2 --by lane-v2 >/dev/null 2>"$T/err"; rc=$?
eq "  ... and one started after it doesn't" 0 "$rc"
kill "$LATER" 2>/dev/null; wait "$LATER" 2>/dev/null
rm -f "$LOCK"

echo "== a change held between two of its keys =="
# The writer waits before its first section key, and again before the pending
# mark is cleared, until it is let go. A reader at either point refuses the
# record as being written; none takes the half of it for the whole.
mkdir -p "$T/hold-bin"
cat > "$T/hold-bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-}" = "context add" ]; then
    at=
    case "\${4:-}" in
        record/holdings) at=before-section ;;
        record/meta) [ ! -e "$T/race/before-section" ] || at=before-clear ;;
    esac
    if [ -n "\$at" ] && [ ! -e "$T/race/\$at" ]; then
        touch "$T/race/\$at"
        n=0
        while [ ! -e "$T/race/go-\$at" ] && [ "\$n" -lt 1200 ]; do sleep 0.1; n=\$((n + 1)); done
    fi
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/hold-bin/koto"
db_init; seed_session "$SR" "$TWO"
rm -f "$T/race/"*
state_json "$TWO" | jq -c '.holdings |= map(.phase = "held")' > "$T/held.json"
( PATH="$T/hold-bin:$PATH" bash "$WR" "${RM[@]}" --skip-session-checks --state-file "$T/held.json" >/dev/null 2>"$T/held.err"; echo $? > "$T/held.rc" ) &
HELD=$!
for at in before-section before-clear; do
    n=0
    while [ ! -e "$T/race/$at" ] && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    [ -e "$T/race/$at" ] && ok "the change is held $at" || bad "the change is held $at" "$(cat "$T/held.err")"
    OUT=$(bash "$RS" "${RM[@]}" --list 2>"$T/err"); rc=$?
    eq "  ... a reader of the whole record refuses it as being written" "12 " "$rc $OUT"
    OUT=$(bash "$HERE/state-holding.sh" "${RM[@]}" --list 2>"$T/err"); rc=$?
    eq "  ... and so does a reader of the holdings" "12 " "$rc $OUT"
    touch "$T/race/go-$at"
done
wait "$HELD"
eq "let go, the change finishes" "0 false held held" \
    "$(cat "$T/held.rc") $(koto context get "$SR" record/meta | jq -r .pending) $(session_state "$SR" | jq -r '[.holdings[].phase] | join(" ")')"
bash "$RS" "${RM[@]}" --list >/dev/null 2>&1; eq "  ... and the record reads again" 0 $?

echo "== a write in the same second as its version =="
db_init
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
seed_session "$SR" "$TWO" "$NOW"
state_json "$TWO" "$NOW" > "$T/same.json"
bash "$WR" "${RM[@]}" --skip-session-checks --state-file "$T/same.json" >/dev/null 2>"$T/err"; rc=$?
eq "the write lands" 0 "$rc"
W2=$(koto context get "$SR" record/meta | jq -r .written)
[ "$W2" != "$NOW" ] && ok "  ... with a written time after its version's" || bad "  ... with a written time after its version's" "$W2"
bash "$WR" "${RM[@]}" --skip-session-checks --state-file "$T/same.json" >/dev/null 2>"$T/err"; rc=$?
eq "a second writer edited from that version is refused record-changed" 12 "$rc"

echo "== a writer that takes the lock in a subshell =="
db_init; seed_session "$SR" "$TWO"
mkdir -p "$T/sub"
# The parent sets its own cleanup trap, takes and lets go of the lock in a
# subshell as meta_set does, then takes it itself and exits holding it.
# shellcheck disable=SC2016
bash -c '
    HERE=$1 D=$3
    PROG=race-sub SESSION=$2 SKIP_CHECKS=0 REPO=
    . "$HERE/state-common.sh" && . "$HERE/state-write-core.sh" || exit 9
    P=$(mktemp -d "$D/parent.XXXXXX") || exit 9
    trap "rm -rf \"\$P\"; echo parent >> \"$D/ran\"" EXIT
    ( core_lock "$SESSION" && echo held > "$D/held" )
    [ -d "$P" ] && echo alive > "$D/alive"
    [ -e "$4" ] && echo locked > "$D/locked"
    core_lock "$SESSION"
' race-sub "$HERE" "$SR" "$T/sub" "$LOCK" 2> "$T/err"; rc=$?
eq "a parent that took the lock in a subshell exits cleanly" 0 "$rc"
eq "  ... the subshell held the lock" held "$(cat "$T/sub/held" 2> /dev/null)"
eq "  ... and left the parent's scratch directory in place" alive "$(cat "$T/sub/alive" 2> /dev/null)"
eq "  ... and let the lock go when it exited" no "$([ -e "$T/sub/locked" ] && echo yes || echo no)"
eq "the parent's own trap ran once, at its exit" parent "$(cat "$T/sub/ran" 2> /dev/null)"
eq "  ... removing its scratch directory" 0 "$(find "$T/sub" -maxdepth 1 -name 'parent.*' | wc -l | tr -d ' ')"
eq "  ... and letting the lock it took go" no "$([ -e "$LOCK" ] && echo yes || echo no)"

done_tests state-write-race
