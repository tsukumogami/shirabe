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

# 3
# A ratio, since a slow machine is slow at every read. LIMIT is the middle
# between the highest ratio of a real round and the lowest of a planted run,
# over all rounds on all machines, so both have the same room:
# (0.70 + 1.26) / 2 = 0.98, from 28 rounds, eight of them with planted runs
# in each round and the others with planted runs once per run of this suite.
# Provisional: those rounds are from one machine.
#
# To work it out again, take the ratios of both ways of calling from the
# `figure: ` lines of each machine. By hand, run this suite by its path, with
# PENDING_FIRST_ROUNDS=<n> for more rounds. On a hosted machine they come from
# its ordinary runs: the case runner's closed environment drops that variable.
#   - A planted ratio counts only if none of the runs behind it was stopped: none
#     took the command's own 4 seconds or came back without the whole prompt. A
#     stopped run would have taken longer, so its ratio is only a lower bound.
#     Its line says so.
#   - A machine that gives no other planted ratio adds only its real ones.
#   - If the highest real ratio on any machine reaches the lowest planted one
#     that counts, there is no such limit.
#   - LIMIT times the plain read's best has to stay under 2000 ms on each
#     machine at its normal speed. The plain read's line gives that number. If
#     it reaches 2000 ms on a machine, a passing ratio no longer shows that the
#     command stays under 2000 ms there: don't fit LIMIT to it, decide anew how
#     that machine is judged.
#
# A run can be cut off before the command's 4 seconds. The command gives koto
# the time it has left in whole seconds, rounded down (exec_bounded in
# crates/shirabe/src/question/koto.rs), and koto stops a read there. So from a
# little over 3 s a real run may come back without the whole prompt, which
# fails. That follows from the code and wasn't measured.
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
LIMIT=0.98
# 6 while LIMIT is provisional, 3 with the final one: the figures for hosted
# macOS come from a single run started by hand, which has to give enough of
# them. The suite's `cost` row in check-skill.tsv was measured with 6 and
# changes with this number.
ROUNDS=${PENDING_FIRST_ROUNDS:-6}
TIMES="$HERE/testdata/time_reads.py"
FIRST_RS="$ROOT/crates/shirabe/src/question/first.rs"

# The rule itself, on made-up times and a made-up limit, which stay when LIMIT
# moves: best, worst, the plain read's best.
judged() { python3 "$TIMES" judge "$1" "$2" "$3" 0.75 "$FIRST_RS" 2>&1; }
planted() { python3 "$TIMES" planted "$1" "$2" "$3" 0.75 "$FIRST_RS" 2>&1 | tr '\t' ' '; }
same "3: 2500 ms beside a plain read of 4000 is within a limit of 0.75" "$(judged 2500 3000 4000)" ""
same "3: a ratio at the limit fails" "$(judged 750 800 1000)" "0.75 of the plain read, the limit is 0.75"
same "3: a run of 4 seconds fails whatever the ratio" "$(judged 2500 4000 9000)" \
    "a run took 4000 ms, and the command stops its reads at 4000"
same "3: a planted run over the limit names the ratio" "$(planted 1500 1600 1000)" \
    "PASS a planted run is caught by the ratio: 1.50 of the plain read, the limit is 0.75"
same "3: a planted run stopped at 4 seconds says the ratio wasn't shown" "$(planted 3900 4000 6000)" \
    "PASS a planted run is caught by the 4000 ms alone: a run took 4000 ms, and the command stops its reads at 4000. Its ratio was 0.65, under the limit of 0.75, so this machine doesn't show that the ratio catches it. A stopped run's ratio is only a lower bound: leave it out of LIMIT's sum"
same "3: a planted run over the limit that was stopped too stays out of the sum" "$(planted 3900 4000 4000)" \
    "PASS a planted run is caught by the ratio: 0.97 of the plain read, the limit is 0.75; a run took 4000 ms, and the command stops its reads at 4000. A stopped run's ratio is only a lower bound: leave it out of LIMIT's sum"
same "3: a planted run within both fails the suite" "$(planted 700 800 1000)" \
    "FAIL a planted run isn't caught: 0.70 of the plain read, under the limit of 0.75. One more read of the whole store has to fail; look at LIMIT, not at the command"
echo 'const LIMIT: Duration = other();' >"$T/no-limit.rs"
if python3 "$TIMES" judge 1 1 1000 0.75 "$T/no-limit.rs" >"$T/out" 2>&1; then
    fail "3: without the command's own time limit in its source nothing is judged"
elif grep -q 'where the command.s own time limit is read from' "$T/out"; then
    pass "3: without the command's own time limit in its source nothing is judged"
else
    fail "3: without the command's own time limit in its source: $(head -c 600 "$T/out")"
fi

# The planted slowdown: a koto that reads every session's log once more before
# the first call the command makes.
mkdir -p "$T/planted"
printf '#!/bin/sh\n[ "$1" != version ] || "%s" session list --state >/dev/null 2>&1\nexec "%s" "$@"\n' \
    "$KOTO" "$KOTO" >"$T/planted/koto"
chmod +x "$T/planted/koto"

# A plain read that fails is the only thing reported: there is nothing to judge
# the other times by. The stand-ins answer at once.
mkdir -p "$T/failing"
printf '#!/bin/sh\n[ "$1" = version ] || exit 3\necho koto\n' >"$T/failing/koto"
printf '#!/bin/sh\necho %s\n' "'{\"prompt\": null, \"found\": 0, \"elsewhere\": 0, \"unread\": []}'" >"$T/failing/shirabe"
chmod +x "$T/failing/koto" "$T/failing/shirabe"
if python3 "$TIMES" run "$T/failing/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0.75 1 "[[],0,0,[]]" "$T/checks" \
    >/dev/null 2>"$T/out"; then
    same "3: a failed plain read reports only itself" "$(grep '^FAIL' "$T/checks" | cut -f 2)" \
        "round 1: koto session list --state: exit 3
planted round: koto session list --state: exit 3"
else
    fail "3: a failed plain read reports only itself: $(head -c 600 "$T/out")"
fi

# A pass shows only the `figure: ` lines, so they say too what the limit is in
# ms and which rule caught each planted run. At a limit of 0 every ratio fails.
printf '#!/bin/sh\necho koto\n' >"$T/failing/koto"
python3 "$TIMES" run "$T/failing/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" 0 1 "[[],0,0,[]]" "$T/checks" \
    >"$T/figures" 2>"$T/out" || fail "3: the stand-ins could not be timed: $(head -c 600 "$T/out")"
same "3: the plain read's line gives the limit in ms" \
    "$(grep -c '^figure: .*koto session list --state .*; the limit, 0.00 of its best, is 0 ms, under 2000$' "$T/figures")" 2
same "3: a figure line says which rule caught each planted run" \
    "$(sed -n 's/^figure: \(planted first.* is caught by the ratio\): .*/\1/p' "$T/figures")" \
    "planted first is caught by the ratio
planted first --in is caught by the ratio"

# A planted run can be cut off before the 4 seconds. This stand-in's prompts
# aren't whole: `first` finds less, and `--in` fails. The first limit is under
# every ratio, the second over every one.
mkdir -p "$T/short"
printf '#!/bin/sh\n[ "$3" != --in ] || exit 3\necho %s\n' \
    "'{\"prompt\": null, \"found\": null, \"elsewhere\": 0, \"unread\": []}'" >"$T/short/shirabe"
chmod +x "$T/short/shirabe"
# cut_short <limit>: the planted runs' lines, with R for each measured ratio.
cut_short() {
    python3 "$TIMES" run "$T/short/shirabe" "$T/failing/koto" "$T/failing" "$FIRST_RS" "$1" 1 "[[],0,0,[]]" "$T/checks" 2>&1 |
        sed -n 's/^figure: \(planted first.* caught.*\)/\1/p' |
        sed -e 's/[0-9.]* of the plain read,/R of the plain read,/' -e 's/ratio was [0-9.]*,/ratio was R,/'
}
SUM="A stopped run's ratio is only a lower bound: leave it out of LIMIT's sum"
same "3: a planted run over the limit without the whole prompt stays out of the sum" "$(cut_short 0)" \
    "planted first is caught by the ratio: R of the plain read, the limit is 0.00; a run came back without the whole prompt (exit 0, prompt [[], null, 0, []]). $SUM
planted first --in is caught by the ratio: R of the plain read, the limit is 0.00; a run came back without the whole prompt (exit 3, prompt \"unreadable\"). $SUM"
same "3: a planted run under the limit without the whole prompt is caught by that alone" "$(cut_short 100000)" \
    "planted first is caught by its prompt alone: a run came back without the whole prompt (exit 0, prompt [[], null, 0, []]). Its ratio was R, under the limit of 100000.00, so this machine doesn't show that the ratio catches it. $SUM
planted first --in is caught by its prompt alone: a run came back without the whole prompt (exit 3, prompt \"unreadable\"). Its ratio was R, under the limit of 100000.00, so this machine doesn't show that the ratio catches it. $SUM"

# The figures go straight to this suite's output, so a run that is cut off
# keeps those already taken; the checks made so far are reported too.
: >"$T/checks"
ended=yes
python3 "$TIMES" run "$SH" "$KOTO" "$T/planted" "$FIRST_RS" "$LIMIT" "$ROUNDS" "[$wanted,3,1,[]]" "$T/checks" \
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
        fail "$1: $2, wanted $3. If the change is meant to add or drop a koto call, set FIRST_CALLS or IN_CALLS in this suite to the new number and say why in the commit"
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

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
