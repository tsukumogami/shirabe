#!/usr/bin/env bash
# pending-first_engine_test.sh -- `shirabe question first` against real koto on
# a made-up store of about 2,300 sessions, with a tree of over 1,000 under the
# asking session. crates/shirabe/tests/question_first.rs holds the command's
# rules on a stand-in koto; what a stand-in can't show is how long koto's own
# reads take and what they return.
#
# The store: an anchor drives lane-2, which took over from lane-1. lane-1
# dispatched lane-w and eleven mid sessions, each with a hundred leaves. The
# other half of the store is loose sessions nobody dispatched. The sessions are
# koto's own, copied (testdata/fill_store.py), each with a log of about
# 100,000 bytes. As in a store that has been used for months, twelve logs are
# far larger, from 2.8 to 18.5 MB (testdata/grow_logs.py). The largest are where
# the command has to read: the run the session drives, its anchor, the earlier
# run, and the sessions in the tree whose questions wait on the owner.
#
# Proves, one line per case:
#   1. the store and the tree are as large as the case needs;
#   2. the first prompt holds the owner's questions in the tree, a carried one,
#      one left with the earlier run and one far below among them; the one
#      outside the tree is only counted, with and without --in;
#   3. the command's best time of three stays under LIMIT times the best time of
#      a plain koto read of the same store, taken in turn with it, with and
#      without --in; no run takes the four seconds after which the command stops
#      its own reads, and each run holds the whole prompt. A koto that reads the
#      whole store once more fails the same rule. The times are printed on
#      `figure: ` lines, which the case runner and check-skill.sh show on a pass
#      too (testdata/time_reads.py has the rule);
#   4. the number of koto calls is a fixed one, before the store grows and after;
#   5. the command changes no file but koto's own note of a key it read;
#   6. it and `question pending` agree on which of the owner's questions
#      belong to the session;
#   7. the anchors named by a run's own links are those koto's hierarchy names;
#   8. a removed anchor is left out, and the run's own tree is still read.
#
# Needs koto, jq, python3 and a built shirabe (SHIRABE_BIN, else
# target/release/shirabe, else target/debug/shirabe); skips itself (exit 87)
# without one.
# Usage: bash skills/pending/scripts/pending-first_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
for bin in koto jq python3; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
SH="${SHIRABE_BIN:-}"
[ -n "$SH" ] || for c in "$ROOT/target/release/shirabe" "$ROOT/target/debug/shirabe"; do
    [ -x "$c" ] && { SH=$c; break; }
done
[ -n "$SH" ] && [ -x "$SH" ] || suite_skip "no built shirabe -- the engine cases did not run"

T="$KOTO_TEST_GUARD_DIR/first"
mkdir -p "$T/bin" "$T/work" || { echo "FAIL: no scratch directory"; exit 1; }
cd "$T/work" || exit 1
STORE="$HOME/.koto/sessions"
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR NIWA_DISPATCH_MODE
# A shorter time per call would stop reads before the command's own limit.
unset SHIRABE_KOTO_CALL_TIMEOUT

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
# same <what> <got> <wanted>
same() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got $2, wanted $3"; fi; }
# phase <what>: prints how long the part that ends here took. A case that comes
# near its time limit on a slow machine then shows, while it still passes, how
# near it came and which part takes the time.
SINCE=$SECONDS
phase() { echo "figure: $1: $((SECONDS - SINCE)) s"; SINCE=$SECONDS; }
must() { "$@" >"$T/out" 2>&1 || { echo "FAIL: $*: $(head -c 600 "$T/out")"; exit 1; }; }

# A koto that notes each call, for counting them.
KOTO=$(command -v koto)
printf '#!/bin/sh\necho "$1 $2" >>"%s/calls"\nexec "%s" "$@"\n' "$T" "$KOTO" >"$T/bin/koto"
chmod +x "$T/bin/koto"

HS=harness-1
TPL="$T/two.md"
sed -n '/^cat > "\$T\/two.md" <<.EOF.$/,/^EOF$/p' "$HERE/pending_test.sh" | sed '1d;$d' >"$TPL"
[ -s "$TPL" ] || { echo "FAIL: could not take the two-state template from pending_test.sh"; exit 1; }

# first <args>: the command as the session itself runs it.
first() { CLAUDE_CODE_SESSION_ID=$HS "$SH" question first "$@"; }
# outside <args>: the command from a session that drives none of these runs.
outside() { CLAUDE_CODE_SESSION_ID=harness-2 "$SH" question first "$@"; }
# calls <function> <args>: how many times it starts koto.
calls() {
    : >"$T/calls"
    PATH="$T/bin:$PATH" "$@" >/dev/null
    wc -l <"$T/calls" | tr -d ' '
}
# raise <session> <args>: raise a question and print its identity. Each names
# its session, since a prompt can't hold two questions in the same words.
raise() {
    local s=$1 a
    shift
    jq --arg s "$s" '.question = "Which store should the cache of \($s) use?"' "$T/any.json" >"$T/content.json"
    a=$("$SH" question attempt --in "$s" --what store --result undecided --undo costly \
        --undo-reason "a server to move" | jq -r .id)
    "$SH" question raise --in "$s" --content "$T/content.json" --attempt "$a" "$@" | jq -r .identity
}
jq -n '{context: "The build cache is lost on every runner restart, so each run fills it again.",
    problem: "Two stores fit, and they differ in what an operator has to run.",
    options: [
        {label: "SQLite", reason: "One file beside the runner, no server to run.", next: "I move the cache to a file."},
        {label: "Postgres", reason: "Shared, but a server to keep up.", next: "I set up the server and move the cache."}],
    ground: "The choice adds a service to run.", waiting: ["issue-1"], label: "store"}' >"$T/any.json"

must koto session anchor open --harness-session harness-2 --source startup
must koto session anchor open --harness-session "$HS" --source startup
A=$(sed -n 's/^anchor=//p' "$T/out")
[ -n "$A" ] || { echo "FAIL: koto opened no anchor: $(head -c 600 "$T/out")"; exit 1; }
must koto init lane-1 --template "$TPL" --dispatched-by "$A"
must koto init lane-w --template "$TPL" --dispatched-by lane-1
must koto init loose --template "$TPL"
pairs=()
for m in 1 2 3 4 5 6 7 8 9 10 11; do
    must koto init "mid-$m" --template "$TPL" --dispatched-by lane-1
    must koto init "leaf-$m" --template "$TPL" --dispatched-by "mid-$m"
    pairs+=("mid-$m:leaf-$m")
done

CARRIED=$(raise lane-w --to person:owner)
LEFT=$(raise lane-1 --to person:owner)
raise lane-w >/dev/null
# No session that asked is copied, or each copy would ask too.
must koto init low --template "$TPL" --dispatched-by mid-7
BELOW=$(raise low --to person:owner)
FAR=$(raise loose --to person:owner)
for q in "$CARRIED" "$LEFT" "$BELOW" "$FAR"; do
    [ -n "$q" ] && [ "$q" != null ] || { echo "FAIL: a question wasn't raised"; exit 1; }
done
must env CLAUDE_CODE_SESSION_ID="$HS" koto init lane-2 --template "$TPL" --continues lane-1 --supersede --expect-state work
must koto session link --dispatched-by "$A" lane-2
KOTO_ANCHOR=$A CLAUDE_CODE_SESSION_ID=$HS koto next lane-2 --no-cleanup >"$T/out" 2>&1
printf 'lane-1\n' >"$T/lane-1"
must koto context add lane-2 coord/predecessor --from-file "$T/lane-1"
must koto decisions carry --in lane-w --to session:lane-2 --reason "lane-1 was replaced" --by=session -- lane-w "${CARRIED#*/}"

phase "building the small store"
own_small=$(calls first)
in_small=$(calls outside --in lane-2)
phase "the counted calls on the small store"

# The store grows by copies of the leaves and of a session nobody dispatched,
# each given a long log first.
must koto init plain --template "$TPL"
jq -n '{choice: "a file", rationale: ("One file is enough for the cache. " * 300), alternatives_considered: ["a server"]}' >"$T/choice.json"
for s in plain leaf-1 leaf-2 leaf-3 leaf-4 leaf-5 leaf-6 leaf-7 leaf-8 leaf-9 leaf-10 leaf-11; do
    for _ in 1 2 3 4 5 6 7 8 9 10; do must koto decisions record "$s" --with-data "@$T/choice.json"; done
done
log=$(wc -c <"$STORE/plain/koto-plain.state.jsonl" | tr -d ' ')
must python3 "$HERE/testdata/fill_store.py" "$STORE" 100 "${pairs[@]}"
must python3 "$HERE/testdata/fill_store.py" "$STORE" 1180 -:plain
jq -n '{choice: "a file", rationale: ("One file is enough for the cache. " * 30), alternatives_considered: ["a server"]}' >"$T/choice.json"
must koto decisions record plain --with-data "@$T/choice.json"
must python3 "$HERE/testdata/grow_logs.py" "$STORE" plain \
    18500000:lane-2 13200000:low 10500000:lane-1 5800000:lane-w "5800000:$A" 5400000:loose \
    4300000:leaf-1-c0 3600000:leaf-2-c0 3300000:leaf-3-c0 \
    3200000:plain-c0 2900000:plain-c1 2800000:plain-c2
phase "growing the store"

# 1
large=$(find "$STORE" -name 'koto-*.state.jsonl' -size +4000 | wc -l | tr -d ' ')
same "1: logs over 2 MB" "$large" 12
sessions=$(find "$STORE" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')
koto session hierarchy --json "$A" >"$T/tree.json" 2>"$T/out" || fail "koto session hierarchy: $(head -c 600 "$T/out")"
members=$(jq '[.members[].name] | unique | length' "$T/tree.json")
if [ "$sessions" -ge 2300 ] && [ "$members" -gt 1000 ]; then
    pass "1: the store holds $sessions sessions, the tree $members, a copy's log $log bytes"
else
    fail "1: the store holds $sessions sessions and the tree $members, wanted 2300 and over 1000"
fi

# 2
wanted=$(printf '%s\n' "$CARRIED" "$LEFT" "$BELOW" | jq -Rnc '[inputs] | sort')
shown='[(.prompt.identities // [] | sort), .found, .elsewhere, .unread] | tojson'
first >"$T/own.json"
same "2: the session's own first prompt" "$(jq -r "$shown" "$T/own.json")" "[$wanted,3,1,[]]"
outside --in lane-2 >"$T/in.json"
same "2: the prompt for a run given by name" "$(jq -r "$shown" "$T/in.json")" "[$wanted,3,1,[]]"
phase "checks 1 and 2"

# Where the command's processor time goes, for the final LIMIT, and taken out
# again with it. It judges nothing. Early, so that a job that is cut off has it.
mkdir -p "$T/noting"
python3 "$HERE/testdata/measure_first.py" "$SH" "$KOTO" "$T/noting" 14 >"$T/measured" 2>"$T/out" ||
    fail "the measurement for LIMIT: $(tail -c 600 "$T/out")"
cat "$T/measured"
phase "the measurement"

# 3
# A ratio, since a slow machine is slow at every read. LIMIT is the middle
# between the highest ratio of a real round and the lowest of a planted run,
# over all rounds on all machines, so both have the same room:
# (0.707 + 1.068) / 2, cut to 0.88, from 91 rounds. Eight of them had planted
# runs in each round, the others once per run of this suite: 57 rounds from 15
# runs, and then 26 from six more, four of six rounds and two of one. The last
# of those gave the 1.068: planted runs of 2031, 3113 and 3134 ms. Why the one
# was so quick isn't shown. Before it the lowest was 1.262.
# Provisional: those rounds are from one machine.
#
# To work it out again, take the ratios of both ways of calling from the
# `figure: ` lines of each machine. By hand, run this suite by its path, with
# PENDING_FIRST_ROUNDS=<n> for more rounds. On a hosted machine they come from
# its ordinary runs: the case runner's closed environment drops that variable.
#   - A run may have been stopped if it took the command's own 4 seconds. A
#     planted ratio counts unless that holds for the best run, the one it is
#     taken from: that run might have taken longer, so the ratio may be only a
#     lower bound. The line says which it is.
#   - A planted run that came back without the whole prompt before 4 seconds, or
#     with an exit status other than 0, is broken. It shows nothing about LIMIT
#     and fails the suite.
#   - A planted ratio under LIMIT fails the suite too, unless the best run may
#     have been stopped.
#   - A machine that gives no other planted ratio adds only its real ones.
#   - If the highest real ratio on any machine reaches the lowest planted one
#     that counts, there is no such limit.
#   - LIMIT times the plain read's best has to stay under 2000 ms on each
#     machine at its normal speed. The plain read's line gives that number. If
#     it reaches 2000 ms on a machine, a passing ratio no longer shows that the
#     command stays under 2000 ms there: don't fit LIMIT to it, decide anew how
#     that machine is judged.
#
# A slow machine slows both reads, but not by exactly the same factor: the
# command reads with several koto processes at once, the plain read is one, so
# with fewer processors the ratio can be higher and nothing slower. And a koto
# whose plain read became faster raises the ratio with the command unchanged.
# So when a ratio fails:
#   - run the suite again with nothing beside it;
#   - compare the ratio, the plain read's time and koto's version with the
#     `figure: ` lines of an earlier pass on the same kind of machine;
#   - if there is no earlier pass, take that machine into LIMIT's sum;
#   - if koto's plain read became faster, work LIMIT out again;
#   - otherwise the command became slower.
# A koto whose plain read became slower does the opposite: every ratio falls,
# and a slower command can pass. So when koto's version changes, compare the
# plain read's time too, and work LIMIT out again if it moved.
LIMIT=0.88
# The suite's `cost` row in check-skill.tsv was measured with 6 rounds and
# without the measurement above. It changes when that goes.
ROUNDS=${PENDING_FIRST_ROUNDS:-3}
TIMES="$HERE/testdata/time_reads.py"
FIRST_RS="$ROOT/crates/shirabe/src/question/first.rs"

# The rule itself, on made-up times and a made-up limit, which stay when LIMIT
# moves: best, worst, the plain read's best.
judged() { python3 "$TIMES" judge "$1" "$2" "$3" 0.75 "$FIRST_RS" 2>&1; }
# planted <the plain read's best> <run>...: a run is its time, with what it gave
# after a colon when that wasn't the whole prompt.
planted() {
    local plain=$1
    shift
    python3 "$TIMES" planted "$plain" 0.75 "$FIRST_RS" "$@" 2>&1 | tr '\t' ' '
}
LATE="a run took 4100 ms, and the command stops its reads at 4000"
OUT="The best run may have been stopped, so its ratio may be only a lower bound: leave it out of LIMIT's sum"
UNCAUGHT="and its best run wasn't stopped. One more read of the whole store has to fail: check that the planted koto makes it, then look at LIMIT, not at the command"
BROKEN="The command stops no read before 4000 ms and always exits 0, so the run failed for another reason and shows nothing about LIMIT: repair the planted koto in this suite, or the command"
same "3: 2500 ms beside a plain read of 4000 is within a limit of 0.75" "$(judged 2500 3000 4000)" ""
same "3: a ratio at the limit fails" "$(judged 750 800 1000)" "0.75 of the plain read, the limit is 0.75"
same "3: a run of 4 seconds fails whatever the ratio" "$(judged 2500 4000 9000)" \
    "a run took 4000 ms, and the command stops its reads at 4000"
same "3: a planted run over the limit names the ratio" "$(planted 1000 1500 1550 1600)" \
    "PASS a planted run is caught by the ratio: 1.50 of the plain read, the limit is 0.75"
same "3: planted runs all stopped at 4 seconds, under the limit" "$(planted 6000 4000 4100 4050)" \
    "PASS a planted run is caught by the 4000 ms alone: $LATE. Its ratio was 0.67, under the limit of 0.75, so this machine doesn't show that the ratio catches it. $OUT"
same "3: planted runs all stopped at 4 seconds, over the limit" "$(planted 4000 "4000:exit 0, prompt none" 4100 4050)" \
    "PASS a planted run is caught by the ratio: 1.00 of the plain read, the limit is 0.75; $LATE. $OUT"
same "3: a slower planted run stopped, over the limit, leaves an exact ratio" "$(planted 4000 3900 4100 3950)" \
    "PASS a planted run is caught by the ratio: 0.97 of the plain read, the limit is 0.75; $LATE. Only a slower run took that long, so the ratio is exact and counts in LIMIT's sum"
# The two quicker runs show that the ratio misses, or that no read was added.
same "3: a slower planted run stopped, under the limit, doesn't make up for the ratio" "$(planted 1000 600 650 4100)" \
    "FAIL a planted run isn't caught: 0.600 of the plain read, under the limit of 0.750, $UNCAUGHT"
# Nothing stops a run before the 4 seconds, and a stopped one exits 0.
same "3: a planted run broken at once fails the suite, under the limit" "$(planted 1000 "3:exit 3" 1500 1600)" \
    "FAIL a planted run is broken: a run failed or came back without the whole prompt after 3 ms (exit 3). $BROKEN"
same "3: a planted run broken at once fails the suite, over the limit" "$(planted 1 "3:exit 3" "3:exit 3" "3:exit 3")" \
    "FAIL a planted run is broken: a run failed or came back without the whole prompt after 3 ms (exit 3). $BROKEN"
same "3: a broken planted run fails the suite whatever the other two did" "$(planted 4000 4100 4200 "3:exit 3")" \
    "FAIL a planted run is broken: a run failed or came back without the whole prompt after 3 ms (exit 3). $BROKEN"
same "3: a planted run just short of 4 seconds without the whole prompt is broken" "$(planted 4000 "3999:exit 0, prompt none" 4100 4100)" \
    "FAIL a planted run is broken: a run failed or came back without the whole prompt after 3999 ms (exit 0, prompt none). $BROKEN"
same "3: a planted run that fails after 4 seconds is broken too" "$(planted 4000 "4100:exit 101" 4100 4100)" \
    "FAIL a planted run is broken: a run failed or came back without the whole prompt after 4100 ms (exit 101). $BROKEN"
same "3: a planted run within both fails the suite" "$(planted 1000 700 750 800)" \
    "FAIL a planted run isn't caught: 0.700 of the plain read, under the limit of 0.750, $UNCAUGHT"
echo 'const LIMIT: Duration = other();' >"$T/no-limit.rs"
if python3 "$TIMES" judge 1 1 1000 0.75 "$T/no-limit.rs" >"$T/out" 2>&1; then
    fail "3: without the command's own time limit in its source nothing is judged"
elif grep -q 'where the command.s own time limit is read from' "$T/out"; then
    pass "3: without the command's own time limit in its source nothing is judged"
else
    fail "3: without the command's own time limit in its source: $(head -c 600 "$T/out")"
fi

# The planted slowdown: a koto that reads every session's log once more before
# the first call the command makes. If that read fails before the command's
# 4 seconds, so does the call, and the run comes back broken instead of quick.
mkdir -p "$T/planted"
printf '#!/bin/sh\n[ "$1" != version ] || "%s" session list --state >/dev/null 2>&1 || exit 9\nexec "%s" "$@"\n' \
    "$KOTO" "$KOTO" >"$T/planted/koto"
chmod +x "$T/planted/koto"

# When a plain read fails, no time of its round is judged: there is nothing to
# judge it by. The stand-ins answer at once.
mkdir -p "$T/failing"
printf '#!/bin/sh\n[ "$1" = version ] || exit 3\necho koto\n' >"$T/failing/koto"
printf '#!/bin/sh\necho %s\n' "'{\"prompt\": null, \"found\": 0, \"elsewhere\": 0, \"unread\": []}'" >"$T/failing/shirabe"
chmod +x "$T/failing/koto" "$T/failing/shirabe"
if python3 "$TIMES" run "$T/failing/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0.75 1 "[[],0,0,[]]" 1 "$T/checks" \
    >/dev/null 2>"$T/out"; then
    same "3: a failed plain read reports only itself" "$(grep '^FAIL' "$T/checks" | cut -f 2)" \
        "round 1: koto session list --state: exit 3
planted round: koto session list --state: exit 3"
else
    fail "3: a failed plain read reports only itself: $(head -c 600 "$T/out")"
fi

# A pass shows only the `figure: ` lines, so they say too what the limit is in
# ms and which rule caught each planted run. At a limit of 0 every ratio fails.
# The quick read's stand-in is slow in its 9th run, after the six of the real
# round: the second planted run of `first`.
printf '#!/bin/sh\necho "[{}]"\n' >"$T/failing/koto"
printf '#!/bin/sh\nif [ "$1" = question ]; then echo run >>%s; [ "$(grep -c run %s)" != 9 ] || sleep 1; fi\nexec %s "$@"\n' \
    "$T/failing/runs" "$T/failing/runs" "$T/failing/shirabe" >"$T/failing/uneven"
chmod +x "$T/failing/uneven"
python3 "$TIMES" run "$T/failing/uneven" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0 1 "[[],0,0,[]]" 1 "$T/checks" \
    >"$T/figures" 2>"$T/out" || fail "3: the stand-ins could not be timed: $(head -c 600 "$T/out")"
same "3: the plain read's line gives the limit in ms" \
    "$(grep -c '^figure: .*koto session list --state .*; the limit, 0.00 of its best, is 0 ms, under 2000$' "$T/figures")" 2
same "3: a figure line says which rule caught each planted run" \
    "$(sed -n 's/^figure: \(planted first.* is caught by the ratio\): .*/\1/p' "$T/figures")" \
    "planted first is caught by the ratio
planted first --in is caught by the ratio"
# slowest <a/b/c>: which of the three is the largest
slowest() { printf '%s\n' "$1" | awk -F/ '{ n = 1; for (i = 2; i <= NF; i++) if ($i + 0 > $n + 0) n = i; print n " of " NF }'; }
uneven=$(sed -n 's/^figure: planted round: planted first [0-9].* in the order taken \([0-9/]*\) (\([0-9./]*\) of the plain read.s best).*/\1 \2/p' "$T/figures")
same "3: a planted way's line gives its times and their ratios in the order taken" \
    "$(slowest "${uneven% *}"), $(slowest "${uneven#* }")" "2 of 3, 2 of 3"

# Broken planted runs again, through whole rounds, with a stand-in that answers
# at once: `first` finds less, and `--in` fails. The first limit is under every
# ratio, the second over every one.
mkdir -p "$T/short"
printf '#!/bin/sh\n[ "$3" != --in ] || exit 3\necho %s\n' \
    "'{\"prompt\": null, \"found\": null, \"elsewhere\": 0, \"unread\": []}'" >"$T/short/shirabe"
chmod +x "$T/short/shirabe"
# at_once <limit>: the planted runs' checks, with N for each measured time.
at_once() {
    python3 "$TIMES" run "$T/short/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" "$1" 1 "[[],0,0,[]]" 1 "$T/checks" \
        >"$T/out" 2>&1
    tr '\t' ' ' <"$T/checks" | sed -n '/planted first/s/after [0-9]* ms/after N ms/p'
}
AT_ONCE="FAIL planted first is broken: a run failed or came back without the whole prompt after N ms (exit 0, prompt [[], null, 0, []]). $BROKEN
FAIL planted first --in is broken: a run failed or came back without the whole prompt after N ms (exit 3, prompt \"unreadable\"). $BROKEN"
same "3: planted commands that fail at once fail the suite, over the limit" "$(at_once 0)" "$AT_ONCE"
same "3: planted commands that fail at once fail the suite, under the limit" "$(at_once 100000)" "$AT_ONCE"

# A plain read that lists too little is quick, and beside it every planted run
# would look caught.
python3 "$TIMES" run "$T/failing/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0.75 1 "[[],0,0,[]]" 2 "$T/checks" >"$T/out" 2>&1
same "3: a plain read that lists too few sessions is a failed one" "$(grep '^FAIL' "$T/checks" | cut -f 2)" \
    "round 1: koto session list --state: exit 0, 1 of 2 sessions listed
planted round: koto session list --state: exit 0, 1 of 2 sessions listed"
if python3 "$TIMES" run "$T/failing/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0.75 0 "[[],0,0,[]]" 1 "$T/checks" >"$T/out" 2>&1; then
    fail "3: no round at all is refused"
else
    same "3: no round at all is refused" "$(cat "$T/out")" "time_reads.py: 0 rounds would judge nothing"
fi

# The figures go straight to this suite's output, so a run that is cut off
# keeps those already taken. If only the timing program ends early, the checks
# it made are reported too.
: >"$T/checks"
ended=yes
python3 "$TIMES" run "$SH" "$KOTO" "$T/planted" "$FIRST_RS" "$LIMIT" "$ROUNDS" "[$wanted,3,1,[]]" "$sessions" "$T/checks" \
    2>"$T/out" || ended=no
while IFS=$'\t' read -r verdict what; do
    case "$verdict" in
        PASS) pass "3: $what" ;;
        FAIL) fail "3: $what" ;;
    esac
done <"$T/checks"
if [ "$ended" = no ]; then
    fail "3: the times could not all be taken: $(tail -c 600 "$T/out")"
elif ! grep -q '^FAIL' "$T/checks"; then
    # Per round: the prompt and the time, for both ways. Once: the planted two.
    same "3: every check was made" "$(grep -c '^PASS' "$T/checks")" "$((ROUNDS * 4 + 2))"
fi
phase "the timed rounds"

# 4. More calls make the command slower on every machine, whatever a ratio
# shows, so their number is fixed.
FIRST_CALLS=14
IN_CALLS=14
# counted <what> <calls> <wanted>
counted() {
    if [ "$2" = "$3" ]; then pass "$1"; else
        fail "$1: $2, wanted $3. A run stopped at the command's own 4 seconds makes fewer calls: look at the times above first. If the change is meant to add or drop a koto call, set FIRST_CALLS or IN_CALLS in this suite to the new number and say why in the commit"
    fi
}
counted "4: koto calls at the session, on the small store" "$own_small" "$FIRST_CALLS"
counted "4: koto calls at the session, on the large store" "$(calls first)" "$FIRST_CALLS"
counted "4: koto calls with --in, on the small store" "$in_small" "$IN_CALLS"
counted "4: koto calls with --in, on the large store" "$(calls outside --in lane-2)" "$IN_CALLS"
phase "the counted calls on the large store"

# 5
sums() { find "$HOME" -type f ! -name context-reads.jsonl -exec cksum {} + | sort; }
sums >"$T/before"
first >/dev/null
outside --in lane-2 >/dev/null
sums >"$T/after"
if cmp -s "$T/before" "$T/after"; then pass "5: nothing was written"; else fail "5: files changed: $(diff "$T/before" "$T/after" | head -5)"; fi

# 6
"$SH" question pending --in lane-2 >"$T/pending.json" 2>"$T/out" || fail "6: question pending: $(head -c 600 "$T/out")"
same "6: pending holds the same owner questions" \
    "$(jq -c '[.questions[], .needs[] | select(.for_owner and .store_only != true) | .identity] | sort' "$T/pending.json")" "$wanted"

# 7
for run in lane-2 lane-w; do
    links=$(koto context list -- "$run" | jq -c '[.[] | select(startswith("koto/links/held-by/")) | ltrimstr("koto/links/held-by/")] | sort')
    koto session hierarchy --json "$run" >"$T/h.json" 2>/dev/null
    tree=$(jq -c --arg r "$run" '[.members[] | select(.name == $r) | .joined_by[]?
        | select(.via == "held-by link" and .holder == $r) | .target] | unique' "$T/h.json")
    same "7: the anchors of $run" "$links" "$tree"
done
same "7: the run the session drives has one" "$(koto context list -- lane-2 | jq -c --arg a "$A" 'index("koto/links/held-by/" + $a) != null')" true

# 8. The anchor's session is taken away as removing it leaves the store: the
# run keeps its link. Last, since the tree above the run is gone after it.
case "$A" in
    anchor-*) rm -rf "${STORE:?}/$A" ;;
    *) fail "8: koto named the anchor $A" ;;
esac
outside --in lane-2 >"$T/gone.json"
same "8: a run whose only anchor was removed" \
    "$(jq -r '[(.prompt.identities // [] | sort), .found, .unread] | tojson' "$T/gone.json")" "[$wanted,3,[]]"
phase "checks 5 to 8"

# Once more: check-skill.sh shows only the end of a suite that failed.
cat "$T/measured"
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
