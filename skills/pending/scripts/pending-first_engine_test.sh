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

own_small=$(calls first)
in_small=$(calls outside --in lane-2)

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

# 3
# A ratio, since a slow machine is slow at every read. LIMIT is the highest
# ratio measured in a round on any machine plus the spread there, the highest
# minus the lowest over n rounds: 0.60 + (0.60 - 0.47) = 0.73, n = 8.
# Provisional: those are the first rounds on one machine. Eight later ones there
# went up to 0.70, so the final number is worked out from all of them and from
# the hosted machines'.
# MARGIN is by how much the planted runs have to miss LIMIT at least; their
# lowest ratio over the same rounds was 1.26.
LIMIT=0.73
MARGIN=0.25
ROUNDS=${PENDING_FIRST_ROUNDS:-4}
TIMES="$HERE/testdata/time_reads.py"
FIRST_RS="$ROOT/crates/shirabe/src/question/first.rs"

# The rule itself, on made-up times: best, worst, the plain read's best.
judged() { python3 "$TIMES" judge "$1" "$2" "$3" "$LIMIT" "$FIRST_RS" 2>&1; }
same "3: 2500 ms beside a plain read of 4000 is within the limit" "$(judged 2500 3000 4000)" ""
same "3: a ratio at the limit fails" "$(judged 730 800 1000)" "0.73 of the plain read, the limit is 0.73"
same "3: a run of 4 seconds fails whatever the ratio" "$(judged 2500 4000 9000)" \
    "a run took 4000 ms, and the command stops its reads at 4000"
echo 'const LIMIT: Duration = other();' >"$T/no-limit.rs"
if python3 "$TIMES" judge 1 1 1000 "$LIMIT" "$T/no-limit.rs" >"$T/out" 2>&1; then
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

if python3 "$TIMES" run "$SH" "$KOTO" "$T/planted" "$FIRST_RS" "$LIMIT" "$MARGIN" "$ROUNDS" "[$wanted,3,1,[]]" \
    >"$T/times" 2>"$T/out"; then
    grep '^figure: ' "$T/times"
    while IFS=$'\t' read -r verdict what; do
        case "$verdict" in
            PASS) pass "3: $what" ;;
            FAIL) fail "3: $what" ;;
        esac
    done <"$T/times"
    # Per round: the prompt and the time, for both ways. Once: the planted two.
    same "3: every check was made" "$(grep -c '^\(PASS\|FAIL\)' "$T/times")" "$((ROUNDS * 4 + 2))"
else
    fail "3: the times could not be taken: $(head -c 600 "$T/out")"
fi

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

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
