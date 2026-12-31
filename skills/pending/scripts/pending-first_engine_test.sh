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
#   3. how long the command takes, with and without --in, in three checks:
#      - no run takes the four seconds after which the command stops its own
#        reads, and each run holds the whole prompt;
#      - on a hosted Linux machine the middle one of three runs takes less than
#        2000 ms, which is what a person waits. Elsewhere it's printed only;
#      - the best of three stays under LIMIT times the best time of the
#        command's own koto calls made one after another. Two planted
#        slowdowns fail this one: calls that can't overlap, and a wait of a
#        third of the calls' time before the first call.
#      The times are printed on `figure: ` lines, which the case runner and
#      check-skill.sh show on a pass too (testdata/time_reads.py has the rules);
#   4. the number of koto calls is a fixed one, before the store grows and after;
#   5. the command changes no file but koto's own note of a key it read;
#   6. it and `question pending` agree on which of the owner's questions
#      belong to the session;
#   7. the anchors named by a run's own links are those koto's hierarchy names;
#   8. a removed anchor is left out, and the run's own tree is still read.
# The last lines say whether the ratio was judged, on a line that starts with
# `speed verdict: `, and name each case that failed.
#
# Needs koto, jq, python3, perl and a built shirabe (SHIRABE_BIN, else
# target/release/shirabe, else target/debug/shirabe); skips itself (exit 87)
# without one.
# Usage: bash skills/pending/scripts/pending-first_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
for bin in koto jq python3 perl; do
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
FAILED=""
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
# The first line of each failed case, cut, for the list at the end.
fail() {
    local line=${1%%$'\n'*}
    FAIL=$((FAIL + 1))
    FAILED="$FAILED  ${line:0:200}"$'\n'
    echo "FAIL: $1"
}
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

# first: the command as the session itself runs it.
first() { CLAUDE_CODE_SESSION_ID=$HS "$SH" question first; }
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
# LIMIT is a ratio, since a slow machine is slow at every call. The command
# starts several koto calls at once, and the ratio is its best time over that of
# the same calls made one after another, in turn with it. It judges what the
# command adds on top of its koto calls. It catches:
#   - calls that no longer overlap;
#   - a wait of a third of the calls' time on top.
# It promises nothing finer, and it doesn't notice a single koto call that gets
# slower, since that makes both sides longer. What else guards the time:
#   - the number of koto calls (check 4) judges the code: one call more or less
#     fails on every machine;
#   - the 2000 ms judge what a person waits, whatever the reason. A call that is
#     swapped for a slower one, or a koto that reads more slowly, is caught by
#     nothing else, and only when it takes a run of about 1000 ms past 2000.
#
# LIMIT is the middle between the highest ratio of a real round and the lowest
# of a run with the planted wait, over all rounds on all machines, cut to two
# decimals, with at least 0.08 to either side. If they lie closer, there is no
# such limit. MEASURED names the systems those rounds come from, each with the
# fewest processors it had: with fewer, fewer calls overlap and the ratio is
# higher with nothing slower. On any other system the suite fails and says so.
#
# Both are empty until the rounds are in. Until then the ratio is judged
# nowhere, and this suite fails for that alone, after every figure is printed.
#
# To work LIMIT out, take the ratios of both ways of calling from the
# `figure: ` lines of each machine. A hosted machine gives them in its ordinary
# runs. By hand, run this suite by its path, with PENDING_FIRST_ROUNDS=<n> for
# more rounds; the case runner's closed environment drops that variable.
#   - A run may have been stopped if it took the command's own 4 seconds. A
#     planted ratio counts unless that holds for the best run, the one it is
#     taken from: that run might have taken longer.
#   - A planted run that came back without the whole prompt before 4 seconds, or
#     with an exit status other than 0, is broken. It shows nothing about LIMIT
#     and fails the suite.
#
# When a ratio fails:
#   - run the suite again with nothing beside it;
#   - compare the ratio, the calls' time, the load at the start of the round and
#     koto's version with the `figure: ` lines of an earlier pass on the same
#     kind of machine;
#   - if there is no earlier pass, take that machine into LIMIT and MEASURED;
#   - otherwise the command became slower beside its calls: look for calls that
#     now wait for each other, and for work before or after them.
LIMIT=
MEASURED=""
# The suite's `cost` row in check-skill.tsv was measured with an earlier
# comparison. It is measured again when LIMIT is set.
ROUNDS=${PENDING_FIRST_ROUNDS:-3}
TIMES="$HERE/testdata/time_reads.py"
FIRST_RS="$ROOT/crates/shirabe/src/question/first.rs"
SYSTEM="$(uname -s)-$(uname -m)"

# The rules themselves, on made-up times and a made-up limit, which stay when
# LIMIT moves: best, worst, the calls' best.
judged() { python3 "$TIMES" judge "$1" "$2" "$3" 0.75 "$FIRST_RS" 2>&1; }
# planted <the calls' best> <run>...: a run is its time, with what it gave
# after a colon when that wasn't the whole prompt.
planted() {
    local base=$1
    shift
    python3 "$TIMES" planted "$base" 0.75 "$FIRST_RS" "$@" 2>&1 | tr '\t' ' '
}
LATE="a run took 4100 ms, and the command stops its reads at 4000"
OUT="The best run may have been stopped, so its ratio may be only a lower bound: leave it out of LIMIT's sum"
UNCAUGHT="and its best run wasn't stopped. Check that the planted koto still slows the command, then look at LIMIT, not at the command"
BROKEN="The command stops no read before 4000 ms and always exits 0, so the run failed for another reason and shows nothing about LIMIT: repair the planted koto in this suite, or the command"
same "3: 2500 ms beside calls of 4000 is within a limit of 0.75" "$(judged 2500 3000 4000)" ""
same "3: a ratio at the limit fails" "$(judged 750 800 1000)" "0.750 of its calls one after another, the limit is 0.75"
same "3: a run of 4 seconds fails whatever the ratio" "$(judged 2500 4000 9000)" \
    "a run took 4000 ms, and the command stops its reads at 4000"
same "3: a planted run over the limit names the ratio" "$(planted 1000 1500 1550 1600)" \
    "PASS a planted run is caught by the ratio: 1.500 of its calls one after another, the limit is 0.75"
same "3: planted runs all stopped at 4 seconds, under the limit" "$(planted 6000 4000 4100 4050)" \
    "PASS a planted run is caught by the 4000 ms alone: $LATE. Its ratio was 0.667, under the limit of 0.75, so this machine doesn't show that the ratio catches it. $OUT"
same "3: planted runs all stopped at 4 seconds, over the limit" "$(planted 4000 "4000:exit 0, prompt none" 4100 4050)" \
    "PASS a planted run is caught by the ratio: 1.000 of its calls one after another, the limit is 0.75; $LATE. $OUT"
same "3: a slower planted run stopped, over the limit, leaves an exact ratio" "$(planted 4000 3900 4100 3950)" \
    "PASS a planted run is caught by the ratio: 0.975 of its calls one after another, the limit is 0.75; $LATE. Only a slower run took that long, so the ratio is exact and counts in LIMIT's sum"
# The two quicker runs show that the ratio misses, or that nothing was planted.
same "3: a slower planted run stopped, under the limit, doesn't make up for the ratio" "$(planted 1000 600 650 4100)" \
    "FAIL a planted run isn't caught: 0.600 of its calls one after another, under the limit of 0.75, $UNCAUGHT"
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
    "FAIL a planted run isn't caught: 0.700 of its calls one after another, under the limit of 0.75, $UNCAUGHT"
echo 'const LIMIT: Duration = other();' >"$T/no-limit.rs"
if python3 "$TIMES" judge 1 1 1000 0.75 "$T/no-limit.rs" >"$T/out" 2>&1; then
    fail "3: without the command's own time limit in its source nothing is judged"
elif grep -q 'where the command.s own time limit is read from' "$T/out"; then
    pass "3: without the command's own time limit in its source nothing is judged"
else
    fail "3: without the command's own time limit in its source: $(head -c 600 "$T/out")"
fi

# The 2000 ms, by the middle one of three: the calls' best, then the runs.
same "3: a middle run just under 2000 ms passes, with a slower one beside it" "$(python3 "$TIMES" waited 2100 3000 1000 1999.9)" ""
same "3: a middle run of 2000 ms fails, with a quicker one beside it" "$(python3 "$TIMES" waited 2100 2100 1000 2000)" \
    "the middle of 3 runs took 2000 ms, and a person has to wait less than 2000. Its koto calls took 2100 ms one after another: when that is more than in an earlier pass on the same kind of machine, a koto call or the machine became slower, and otherwise the command did"
# decide <GITHUB_ACTIONS> <RUNNER_ENVIRONMENT> <system>
decide() { GITHUB_ACTIONS=$1 RUNNER_ENVIRONMENT=$2 python3 "$TIMES" decides "$3"; }
same "3: the 2000 ms decide on hosted Linux, and not on hosted macOS, a runner of one's own or a developer's Linux" \
    "$(decide true github-hosted Linux-x86_64) $(decide true github-hosted Darwin-arm64) $(decide true self-hosted Linux-x86_64) $(decide "" "" Linux-x86_64)" \
    "yes no no no"

# Whether the ratio can be judged at all: the limit, the calls' best, the
# system and its processors, where it was measured on Linux with 4 and on macOS
# with 3.
verdict() { python3 "$TIMES" verdict "$1" "$2" "$FIRST_RS" "Linux-x86_64:4 Darwin-arm64:3" "$3" "$4" 2>&1 | tr '\t' ' '; }
NO_LIMIT="not judged, because no limit is set yet. The figures above are for working it out."
same "3: without a limit nothing is judged" "$(verdict "" 2000 Linux-x86_64 4)" "FAIL $NO_LIMIT"
same "3: a system without figures isn't judged" "$(verdict 0.75 2000 Linux-aarch64 4)" \
    "FAIL not judged, because the limit was never measured on Linux-aarch64, only on Darwin-arm64, Linux-x86_64. Run the suite on one of those, or take this system's figures into LIMIT and MEASURED in pending-first_engine_test.sh."
same "3: a machine with fewer processors isn't judged" "$(verdict 0.75 2000 Linux-x86_64 3)" \
    "FAIL not judged, because this machine has 3 processors and the limit was measured on Linux-x86_64 with at least 4. With fewer, fewer calls overlap and the ratio is higher with nothing slower. Run the suite on a machine with 4, or take this one's figures into LIMIT and MEASURED in pending-first_engine_test.sh."
same "3: a machine on which the ratio could fail no run isn't judged" "$(verdict 0.75 5334 Linux-x86_64 4)" \
    "FAIL not judged, because this machine is too slow for this test. The koto calls took 5334 ms one after another, 0.75 of that is 4000 ms, and the command stops its own reads at 4000, so no time under that could be over the limit. Run the suite with nothing beside it, or on a faster machine."
# 0.75 of 5333.2 is 3999.9.
same "3: just under that border it is judged" "$(verdict 0.75 5333.2 Darwin-arm64 3)" \
    "PASS judged. A run fails at 0.75 of its koto calls one after another, which is 3999 ms at most here, under the 4000 at which the command stops its own reads."

# plant <folder> <koto>: the two planted slowdowns in front of that koto. In
# one-at-a-time/ a call holds a lock until its koto has ended, however it ends:
# the lock goes with the process. In waiting/ the first call the command makes
# waits. A command whose first call is another one isn't slowed, and then the
# planted run isn't caught.
plant() {
    mkdir -p "$1/one-at-a-time" "$1/waiting"
    printf '#!/bin/sh\nexec perl -e '\''$^F = 255; open L, ">>", shift or exit 9; flock L, 2 or exit 9; exec { $ARGV[0] } @ARGV; exit 9'\'' "%s/lock" "%s" "$@"\n' \
        "$1" "$2" >"$1/one-at-a-time/koto"
    printf '#!/bin/sh\n[ "$1" != version ] || sleep "$PLANTED_WAIT"\nexec "%s" "$@"\n' "$2" >"$1/waiting/koto"
    chmod +x "$1/one-at-a-time/koto" "$1/waiting/koto"
}

# Whole rounds on stand-ins. stand_in <file>: a program from standard input.
stand_in() { mkdir -p "$(dirname "$1")"; cat >"$1"; chmod +x "$1"; }
# rounds <shirabe> <koto> <limit> <rounds>: the checks go to $T/checks, a tab as
# a space and each `after <n> ms` as `after N ms`, the figures to $T/shown.
rounds() {
    plant "$T/stand-in" "$2"
    env -u GITHUB_ACTIONS PATH="${2%/*}:$PATH" python3 "$TIMES" run "$1" "$2" "$T/stand-in" "$FIRST_RS" "$3" "$SYSTEM:1" "$4" "[[],0,0,[]]" "$T/raw" \
        >"$T/shown" 2>"$T/out" || return 1
    tr '\t' ' ' <"$T/raw" | sed 's/ after [0-9]* ms (/ after N ms (/' >"$T/checks"
}
# made <checks> <rounds> <whether the 2000 ms decide>: when none failed, `all`
# or how many are missing. Per round and way: the prompt, the 4 seconds and,
# where it decides, the 2000 ms; where the ratio is judged, that too, and once
# the four planted ones.
made() {
    local all=$(($2 * 4)) got
    [ "$3" = no ] || all=$((all + $2 * 2))
    ! grep -q '^VERDICT PASS' "$1" || all=$((all + $2 * 2 + 4))
    got=$(grep -c '^PASS' "$1")
    if [ "$got" = "$all" ]; then echo all; else echo "$got of $all"; fi
}

# One command that overlaps its calls passes, and both planted slowdowns of it
# fail. Each stand-in call takes 60 ms: five take 300 one after another, the
# command 120, and 220 after a wait of 100.
stand_in "$T/slow/koto" <<EOF
#!/bin/sh
echo "\$1 starts" >>"$T/slow/log"
sleep 0.06
echo "\$1 ends" >>"$T/slow/log"
EOF
stand_in "$T/slow/shirabe" <<'EOF'
#!/bin/sh
if [ "$1" = question ]; then
    koto version
    koto a & koto b & koto c & koto d &
    wait
fi
echo '{"prompt": null, "found": 0, "elsewhere": 0, "unread": []}'
EOF
if rounds "$T/slow/shirabe" "$T/slow/koto" 0.6 1; then
    same "3: with a limit, whole rounds pass and both planted slowdowns are caught, with and without --in" \
        "$(made "$T/checks" 1 no), $(grep -c '^PASS planted .* is caught by the ratio: ' "$T/checks") planted, $(grep -c '^VERDICT PASS judged' "$T/checks") verdict, $(grep '^FAIL' "$T/checks")" \
        "all, 4 planted, 1 verdict, "
    same "3: a pass shows on figure lines which rule caught each planted slowdown" \
        "$(grep -c '^figure: planted .* is caught by the ratio: ' "$T/shown")" 4
else
    fail "3: whole rounds on stand-ins with a limit: $(head -c 600 "$T/out")"
fi
: >"$T/slow/log"
for c in a b c d; do "$T/stand-in/one-at-a-time/koto" "$c" & done
wait
same "3: the planted koto lets no call start before the one before it has ended" \
    "$(awk '{ print $2 }' "$T/slow/log" | uniq -c | awk '{ print $1 $2 }' | tr '\n' ' ')" \
    "1starts 1ends 1starts 1ends 1starts 1ends 1starts 1ends "

# Without a limit every figure is there, no ratio is a check, and the verdict
# fails. The stand-ins answer at once, but for the command's 13th run: after
# the two that note its calls, six in the real round and four in the first turn
# of the planted one, that is the second of the first planted way.
stand_in "$T/quick/koto" <<<'#!/bin/sh'
stand_in "$T/quick/shirabe" <<EOF
#!/bin/sh
if [ "\$1" = question ]; then
    koto version
    echo run >>"$T/quick/runs"
    [ "\$(grep -c run "$T/quick/runs")" != 13 ] || sleep 1
fi
echo '{"prompt": null, "found": 0, "elsewhere": 0, "unread": []}'
EOF
if rounds "$T/quick/shirabe" "$T/quick/koto" "" 1; then
    same "3: without a limit no ratio is a check, and the verdict fails" \
        "$(made "$T/checks" 1 no), $(grep -c ' of its calls' "$T/checks"), $(grep -v '^PASS' "$T/checks")" "all, 0, VERDICT FAIL $NO_LIMIT"
    same "3: without a limit each way's ratio is printed, the planted ones too" \
        "$(grep -c '^figure: .*; ratio [0-9.]*, in the order taken [0-9./]*$' "$T/shown")" 6
    LOAD='load at the start ([0-9.]+/[0-9.]+/[0-9.]+ over the last 1, 5 and 15 minutes|unknown), on [0-9]+ processors'
    same "3: each round starts with the machine's load" \
        "$(grep -E '^figure: (planted )?round' "$T/shown" | grep -E -B 1 -A 1 "^figure: (round 1|planted round): $LOAD\$" | grep -E -c 'load at|: the calls of first one after')" 4
else
    fail "3: whole rounds on stand-ins without a limit: $(head -c 600 "$T/out")"
fi
# slowest <a/b/c>: which of the three is the largest
slowest() { printf '%s\n' "$1" | awk -F/ '{ n = 1; for (i = 2; i <= NF; i++) if ($i + 0 > $n + 0) n = i; print n " of " NF }'; }
uneven=$(sed -n 's/^figure: planted round: planted first, one call at a time .* in the order taken \([0-9/]*\), .*; ratio .* in the order taken \([0-9./]*\)$/\1 \2/p' "$T/shown")
same "3: a way's line gives its times and its ratios in the order taken" \
    "$(slowest "${uneven% *}"), $(slowest "${uneven#* }")" "2 of 3, 2 of 3"

# Calls that end otherwise when they are made again are no yardstick: nothing is
# compared with them, and the ratio counts as judged nowhere.
stand_in "$T/odd/koto" <<'EOF'
#!/bin/sh
case "$PATH" in */noting:*) ;; *) exit 3 ;; esac
EOF
if rounds "$T/quick/shirabe" "$T/odd/koto" 0.6 1; then
    ODD="one after another: koto version ended with 3, and with 0 for the command"
    same "3: calls that fail when they are made again fail the suite, and no ratio is taken from them" \
        "$(grep -v '^PASS' "$T/checks"), $(grep -c '; ratio ' "$T/shown")" \
        "FAIL round 1: the calls of first $ODD
FAIL round 1: the calls of first --in $ODD
FAIL planted round: the calls of first $ODD
FAIL planted round: the calls of first --in $ODD
VERDICT FAIL not judged, because the koto calls couldn't be made again as the command makes them: see the failed cases., 0"
else
    fail "3: calls that fail when they are made again: $(head -c 600 "$T/out")"
fi

# Broken planted runs through whole rounds: `first` finds less, and `--in`
# fails. They fail the suite with a limit and without one.
stand_in "$T/short/shirabe" <<'EOF'
#!/bin/sh
koto version
[ "$3" != --in ] || exit 3
echo '{"prompt": null, "found": null, "elsewhere": 0, "unread": []}'
EOF
ONE="run failed or came back without the whole prompt after N ms (exit 0, prompt [[], null, 0, []]). $BROKEN"
TWO="run failed or came back without the whole prompt after N ms (exit 3, prompt \"unreadable\"). $BROKEN"
for limit in "" 0.6; do
    rounds "$T/short/shirabe" "$T/quick/koto" "$limit" 1 || : >"$T/checks"
    same "3: planted commands that fail at once fail the suite, with the limit '$limit'" "$(grep 'planted first' "$T/checks")" \
        "FAIL planted first, one call at a time is broken: a $ONE
FAIL planted first, after a wait is broken: a $ONE
FAIL planted first --in, one call at a time is broken: a $TWO
FAIL planted first --in, after a wait is broken: a $TWO"
done
if rounds "$T/quick/shirabe" "$T/quick/koto" 0.6 0; then
    fail "3: no round at all is refused"
else
    same "3: no round at all is refused" "$(cat "$T/out")" "time_reads.py: 0 rounds would judge nothing"
fi
phase "the rules on made-up times"

# The real ones. The figures go straight to this suite's output, so a run that
# is cut off keeps those already taken. If only the timing program ends early,
# the checks it made are reported too.
plant "$T/planted" "$KOTO"
: >"$T/checks"
ended=yes
python3 "$TIMES" run "$SH" "$KOTO" "$T/planted" "$FIRST_RS" "$LIMIT" "$MEASURED" "$ROUNDS" "[$wanted,3,1,[]]" "$T/checks" \
    2>"$T/out" | tee "$T/figures" || ended=no
SPEED="not judged, because the times could not all be taken."
while IFS=$'\t' read -r verdict what; do
    case "$verdict" in
        PASS) pass "3: $what" ;;
        FAIL) fail "3: $what" ;;
        "VERDICT PASS") SPEED=$what; pass "3: the ratio is judged" ;;
        "VERDICT FAIL") SPEED=$what; fail "3: the ratio is judged: see the speed verdict" ;;
    esac
done <"$T/checks"
if [ "$ended" = no ]; then
    fail "3: the times could not all be taken: $(tail -c 600 "$T/out")"
elif ! grep -q '^FAIL' "$T/checks"; then
    same "3: every check was made" "$(made "$T/checks" "$ROUNDS" "$(python3 "$TIMES" decides "$SYSTEM")")" all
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

# check-skill.sh shows only the end of a suite that failed, so there the figures
# come once more, and the failed cases by name.
echo
[ "$FAIL" -eq 0 ] || cat "$T/figures"
echo "speed verdict: $SPEED"
echo
[ "$FAIL" -eq 0 ] || printf 'the failed cases, %s in all:\n%s' "$FAIL" "$FAILED"
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
