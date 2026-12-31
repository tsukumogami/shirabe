#!/usr/bin/env bash
# pending_test.sh -- the commands /pending runs, against the real koto.
#
# Sessions, in a scratch koto home: director; manager dispatched by director;
# worker dispatched by manager; solo with no link; and bare, a harness
# session with no koto session at all. qw is a question worker raised that
# manager and then director passed up to person:owner, qs one solo raised to
# person:owner, qm one worker raised that waits on manager.
#
# An owner's answer comes from a recorded harness session, never a live
# prompt: each answer writes a record built from
# scripts/fixtures/question-commands/accepted.jsonl with the rendered question
# put in it, in a folder of its own under .claude/projects/ in the account
# home scripts/lib/test-account-home.sh chooses (where koto reads it),
# removed at exit. Where it chooses none, each case that needs a record
# prints a SKIP line and the rest run to their own result. Harness session
# ids are made up and not UUID-shaped.
#
# Cases:
#   listing: `shirabe question pending` reads koto's combined read of each
#     session's tree: qw once in worker, manager and director, qs once in solo
#     and nowhere else (another tree), qm in worker, manager and director (it
#     waits on manager, and since koto 0.48.1 the session that raised it
#     still lists it); bare, with no session, fails naming
#     --in; each element says whether it comes from below and carries its
#     machine, waiting_on and raised_by, and the groups come owner, passed_up,
#     below; the listing writes nothing (decisions, state and anchors
#     unchanged); two runs match apart from ages
#   anchors: coord is a run one harness session drives, with one child
#     dispatched by the run and one by that session's anchor. `pending --in
#     coord` and `render --person owner --in coord` give both children's
#     questions, each once, and the listing is complete. Once a second
#     harness session ticks coord and its anchor dispatches a third child,
#     the listing gives all three, `at` naming one anchor and `also_at` the
#     other; so does the second session's own `pending` with no --in. A question
#     that waits on an anchor is listed at the run as passed up, and settled
#     from that anchor, not from the run
#   settle or pass up: manager settles one question addressed to it and
#     passes another up after an undecided attempt; a pass-up with no attempt
#     is refused
#   no prompt: `render --person owner` under the guard fixtures for a
#     background notification, a peer message and a dispatch brief (with the
#     session unattended), the guard switched off, exits 9 and prints no
#     questions
#   attending: in a background session (unattended run mode) the person
#     typed in five minutes ago, a turn a background notice began opens the
#     prompt and the owner's pick records verified, with or without the
#     skill's text injected into that turn by the Skill tool; forty minutes
#     after the person last typed, render and answer both refuse with exit 9
#     and no_person_turn, and nothing is recorded
#   four then two: six questions waiting on the owner render as a prompt of
#     four and one of two, in the order `pending` gives; a seventh held behind
#     one of them renders once that one is answered
#   bare: with no --in, pending opens nothing, answer opens one anchor for the
#     harness session and records the owner's answer there, verified; a
#     second command reuses that anchor; an anchor holding the owner's
#     answer is not closed by `anchor close` (shirabe's anchors are not
#     observed), is kept by the prune preview and refused by cleanup, with
#     pending and precedent reading the answer as before, and once removed
#     with --force the question reads waiting again and precedent drops it
#   answer: a question answered in one session is shown in no other session of
#     the tree, above or below: not by `pending`, `question first` or `render`,
#     nor by koto's open read. qw, passed up to the owner, is answered at
#     worker, which raised it, and qt, passed up the same way, at director, the
#     top; both were in the quick read's prompt at worker, manager and director
#     before. The sessions above list the answer as unseen
#   provisional: an unattended attempt is listed awaiting review at manager;
#     --review raises one question and a second returns it; the owner's
#     Overturn and Confirm each leave the awaiting list, Overturn marked
#     overturned with the deciding session named; the judgment still reads
#     provisional
#   need: `render --need` prints the raiser's options, each saying what
#     happens next, with the context, problem, question, recommendation and
#     alternatives, the same bytes twice; a need raised with no options is
#     refused and records nothing; a standing need option is refused; a reply carrying a secret's shape is refused before koto is
#     called; a need stored the old way, with no options, is never put to
#     the person (render --need exits 5, pending lists it unanswerable),
#     while one stored with its options has the pick recorded, verified, as
#     the option picked, and the raiser reads it
#   needs-together: four needs, each rendered by itself and put to the owner in
#     one prompt, are recorded one at a time, in another order than the
#     prompt's, each verified with its own reply, one of them typed words; of
#     three in one prompt with a reply to only one, that one is recorded and
#     the other two stay open, are listed as answered nowhere and render again
#   kept: a question worker raised and director passed up to the owner; koto
#     refuses the owner's pick (its time check), and shirabe keeps it:
#     pending lists it as kept rather than open, render refuses it, a second
#     answer is refused before koto is asked; manager's relay is refused
#     naming director, the root; `--in director` from a harness session that
#     drives manager, and from none, is refused with nothing written; the
#     relay from the harness session driving director closes it as
#     settled-on-intent, the owner's open read drops it and the kept answer
#     is spent. In a run linked under director after it asked, director's
#     settle and relay are stored and not counted: both exit 5 with
#     not_counted, the answer stays kept, and the owner's pick in a new
#     prompt closes the question. A question that got no reply (the prompt
#     closed, a result with no answers map, or a reply to the other question
#     only) is not kept and stays listed, also with an entry an earlier version
#     kept with no reply. Two questions with the same wording render in two
#     prompts; from a prompt that held both, neither reply is kept or relayed,
#     and asked one at a time each closes on its own. A pick from another
#     question's prompt, shown earlier or later or named by a wrong position,
#     isn't kept or relayed either, nor is one from a prompt that put another
#     text or option, or whose result alone shows another text
#   stale: a question solo raised, listed and rendered, then withdrawn
#     before its prompt, is no longer printed by the render right before the
#     prompt; a need worker raised, listed at manager and rendered, then
#     withdrawn as moot by manager because it was met elsewhere, is refused
#     by `render --need` (exit 1, field need) with no prompt printed, and the
#     next listing drops it
#   recheck: a need whose condition clears is never put to the owner as
#     still open. need-raise.sh raises a host need on a directory its group
#     can write, stamped confirmed open, and pending shows the check and the
#     stamp; once the directory is 755 the raiser's `recheck` withdraws it
#     as met, pending no longer lists it and `render --need` refuses it. A
#     need already met isn't raised. With an old stamp, `render --need`
#     checks again, finds it met and prints no prompt (exit 5, need_met,
#     naming the raiser), and pending lists it under `met`, not as waiting
#     on the owner; a check that fails (GitHub unreachable) still prompts,
#     saying it couldn't be re-checked; a need no check covers is prompted
#     marked as such. GitHub is a stub (GH), never the network.
#
# Usage: bash skills/pending/scripts/pending_test.sh [PART]
#   PART runs the shared setup (the sessions, qw, qm and qs) and one group:
#   listing, anchors, settle, no-prompt, attending, four-then-two, bare,
#   answer, provisional, need, needs-together, kept, stale or recheck. With
#   none, every group runs, in that order.
#   shirabe from SHIRABE_BIN, the tree's target/release/shirabe, or PATH;
#   koto on PATH, at least the minimum assert-koto-floor.sh names; jq.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed, or a tool is missing
#   2 -- usage
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
PARTS="listing anchors settle no-prompt attending four-then-two bare answer provisional need needs-together kept stale recheck"
ONLY=${1:-}
if [ -n "$ONLY" ]; then
    case " $PARTS " in
        *" $ONLY "*) ;;
        *) echo "usage: pending_test.sh [$(echo "$PARTS" | tr ' ' '|')]"; exit 2 ;;
    esac
fi
want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

# The suite stands in for an attended harness session; each case that needs
# another run mode or harness sets it on the command it runs. niwa marks every
# session it dispatches with NIWA_DISPATCH_MODE, so a run inside one would
# otherwise read its own dispatch mark.
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID KOTO_ANCHOR SHIRABE_PRE_ACTION_HOOK NIWA_DISPATCH_MODE

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd)
FIXTURE="$REPO/scripts/fixtures/question-commands/accepted.jsonl"
GUARD_FIXTURES="$REPO/hooks/testdata/question-guard"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    # Standard error the checks didn't print themselves goes to stderr.log;
    # shown when anything failed, so no diagnostic is lost.
    if [ "$FAIL_COUNT" -ne 0 ] && [ -s "${T:-}/stderr.log" ]; then
        echo
        echo "standard error of the commands above:"
        cat "$T/stderr.log"
    fi
    echo
    echo "pending_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed, ${RECORD_SKIPS:-0} skipped"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

SHIRABE=${SHIRABE_BIN:-}
[ -n "$SHIRABE" ] || { [ -x "$REPO/target/release/shirabe" ] && SHIRABE="$REPO/target/release/shirabe"; }
[ -n "$SHIRABE" ] || SHIRABE=$(command -v shirabe) || SHIRABE=
if [ -z "$SHIRABE" ] || [ ! -x "$SHIRABE" ]; then
    fail "no shirabe in SHIRABE_BIN, target/release or PATH; build one first (cargo build --release)"
    finish
fi
for tool in koto jq; do
    command -v "$tool" >/dev/null || { fail "$tool is not on PATH"; finish; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/pending-test.XXXXXX") || { fail "mktemp failed"; finish; }
. "$REPO/scripts/lib/test-account-home.sh"
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    [ -n "$RECORDS" ] && rm -rf "$RECORDS"
    return 0
}
ktg_on_exit cleanup
records_home_choose "$T" "$(command -v koto)" "$SHIRABE"
case $? in
    0) ;;
    1) fail "$RECORDS_WHY" ;;
    *) fail "$RECORDS_WHY"; finish ;;
esac
if [ -n "$RECORDS_HOME" ]; then
    records_dir_make shirabe-pending-test || { fail "$RECORDS_WHY"; finish; }
fi
# records_or_skip <case>: true when there is a folder for harness records;
# otherwise prints the case's SKIP line and is false.
records_or_skip() {
    [ -n "$RECORDS" ] && return 0
    skip_record "$1"
    return 1
}

q() { "$SHIRABE" question "$@"; }

# A harness session id: made up, not UUID-shaped.
hid() { printf 'pending-test-%s' "$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"; }

cd "$T" || { fail "cd $T"; finish; }
# Kept answers live under the state home: the scratch one, never the account's.
export XDG_STATE_HOME="$T/state"
cat > "$T/two.md" <<'EOF'
---
name: two
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: end
        when:
          done: yes
  end:
    terminal: true
---

## work

Do the work.

## end

Done.
EOF
koto init director --template "$T/two.md" >/dev/null 2>"$T/init.err" || { fail "koto init director: $(cat "$T/init.err")"; finish; }
koto init manager --template "$T/two.md" --dispatched-by director >/dev/null 2>"$T/init.err" || { fail "koto init manager: $(cat "$T/init.err")"; finish; }
koto init worker --template "$T/two.md" --dispatched-by manager >/dev/null 2>"$T/init.err" || { fail "koto init worker: $(cat "$T/init.err")"; finish; }
koto init solo --template "$T/two.md" >/dev/null 2>"$T/init.err" || { fail "koto init solo: $(cat "$T/init.err")"; finish; }
SESSIONS="director manager worker solo"

# content <file> <label> <question> [depends_on]
content() {
    jq -n --arg label "$2" --arg q "$3" --arg dep "${4:-}" '{
        context: "The build cache is lost on every runner restart, so each run fills it again.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: $q,
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run.", next: "I move the cache to a file."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up.", next: "I set up the server and move the cache."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: ["issue-12"],
        label: $label
    } + (if $dep == "" then {} else {depends_on: $dep} end)' > "$1"
}

# attempt <session> <what> [basis] -> the undecided attempt's id on stdout
attempt() {
    if [ -n "${3:-}" ]; then
        q attempt --in "$1" --what "$2" --result undecided --basis "$3" 2>"$T/att.err" | jq -r '.id // empty'
    else
        q attempt --in "$1" --what "$2" --result undecided 2>"$T/att.err" | jq -r '.id // empty'
    fi
}

# raise <session> <label> <question> [depends_on] -> $RID (identity), $RQID (id), $RC
raise() {
    local s=$1 a
    content "$T/c.json" "$2" "$3" "${4:-}"
    a=$(attempt "$s" "$2")
    q raise --in "$s" --content "$T/c.json" --attempt "$a" >"$T/raise.out" 2>"$T/raise.err"
    RC=$?
    RID=$(jq -r '.identity // empty' "$T/raise.out" 2>>"$T/stderr.log")
    RQID=$(jq -r '.id // empty' "$T/raise.out" 2>>"$T/stderr.log")
}

# record <render file> <harness id> <label picked> [prompt index]
# A harness record of the question tool called with the rendered prompt and
# the person's pick for its first question.
record() {
    jq -c --slurpfile r "$1" --arg h "$2" --arg pick "$3" --argjson i "${4:-0}" \
        --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
        ($r[0].prompts[$i].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = {($qs[0].question): $pick}
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' "$FIXTURE" > "$RECORDS/$2.jsonl"
}

# answer_in <identity> <session or ""> <pick> -> $T/a.out, $RC, $AH (harness id)
# Renders the question alone, records the owner's pick and runs answer; an
# empty session leaves --in off.
answer_in() {
    q render "$1" >"$T/a.render" 2>"$T/a.rerr" || { RC=99; cp "$T/a.rerr" "$T/a.out"; return; }
    sleep 1
    AH=$(hid)
    record "$T/a.render" "$AH" "$3"
    if [ -n "$2" ]; then
        CLAUDE_CODE_SESSION_ID="$AH" q answer "$1" --in "$2" >"$T/a.out" 2>"$T/a.err"
    else
        CLAUDE_CODE_SESSION_ID="$AH" q answer "$1" >"$T/a.out" 2>"$T/a.err"
    fi
    RC=$?
}

# in_list <file> <identity> -> count of elements naming it among the open ones
in_list() {
    jq --arg q "$2" '[(.questions // [])[], (.held // [])[], (.needs // [])[] | select(.identity == $q)] | length' "$1" 2>>"$T/stderr.log"
}

snapshot() { # what a listing must not change
    for s in $SESSIONS; do
        printf '%s %s %s\n' "$s" "$(koto decisions list "$s" --format v1 | cksum)" \
            "$(koto status "$s" | jq -r '.current_state')"
    done
    koto session list | jq -c '[.[] | select(.kind == "anchor") | .id] | sort'
}
anchors_for() { koto session list | jq --arg p "anchor-$1" '[.[] | select(.kind == "anchor" and (.id | startswith($p)))] | length'; }
no_ages() { jq -S 'walk(if type == "object" then del(.age_seconds) else . end)' "$1"; }

# --- the questions -----------------------------------------------------------

raise worker "worker store" "Which store should the worker's cache use?"
QW=$RID QW_ID=$RQID
[ "$RC" -eq 0 ] && [ -n "$QW" ] || { fail "raise qw: $(cat "$T/raise.out" "$T/raise.err")"; finish; }
raise worker "worker table" "Which table should the worker write?"
QM=$RID QM_ID=$RQID
[ "$RC" -eq 0 ] || { fail "raise qm: $(cat "$T/raise.out" "$T/raise.err")"; finish; }
raise solo "solo store" "Which store should solo use?"
QS=$RID
[ "$RC" -eq 0 ] && [ "$(jq -r .recipient "$T/raise.out")" = person:owner ] || { fail "raise qs: $(cat "$T/raise.out")"; finish; }

A=$(attempt manager "pass qw up" "worker:$QW_ID")
q pass-up "$QW" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>"$T/pu.err" || { fail "manager pass-up qw: $(cat "$T/pu.out" "$T/pu.err" "$T/att.err")"; finish; }
A=$(attempt director "pass qw up" "worker:$QW_ID")
q pass-up "$QW" --in director --ground changes-scope --attempt "$A" --to person:owner >"$T/pu.out" 2>"$T/pu.err" || { fail "director pass-up qw: $(cat "$T/pu.out" "$T/pu.err" "$T/att.err")"; finish; }
pass "qw raised in worker and passed up twice to person:owner; qm waits on manager; qs on person:owner"

# --- listing -----------------------------------------------------------------
if want listing; then

HB=$(hid)
BEFORE=$(snapshot)
list_ok=1
for s in worker manager director solo bare; do
    if [ "$s" = bare ]; then
        CLAUDE_CODE_SESSION_ID="$HB" q pending >"$T/p-$s.out" 2>"$T/p.err"
    else
        q pending --in "$s" >"$T/p-$s.out" 2>"$T/p.err"
    fi
    rc=$?
    if [ "$s" = bare ]; then
        if [ "$rc" -eq 0 ] || ! grep -q -- '--in' "$T/p.err"; then
            fail "pending in bare: exit $rc, want a failure naming --in: $(cat "$T/p.out" "$T/p.err")"
            list_ok=0
        fi
        continue
    fi
    nw=$(in_list "$T/p-$s.out" "$QW") ns=$(in_list "$T/p-$s.out" "$QS") nm=$(in_list "$T/p-$s.out" "$QM")
    case "$s" in worker|manager|director) want_w=1 want_s=0 ;; *) want_w=0 want_s=1 ;; esac
    # Since koto 0.48.1 a question stays listed at every session along its
    # raise chain, so worker, which raised qm, lists it while it waits on
    # manager.
    case "$s" in worker|manager|director) want_m=1 ;; *) want_m=0 ;; esac
    if [ "$rc" -ne 0 ] || [ "$nw" != "$want_w" ] || [ "$ns" != "$want_s" ] || [ "$nm" != "$want_m" ]; then
        fail "pending in $s: exit $rc, qw $nw (want $want_w), qs $ns (want $want_s), qm $nm (want $want_m): $(cat "$T/p.err")"
        list_ok=0
    fi
done
[ "$list_ok" = 1 ] && pass "each session lists its own tree and its raise chain: qw and qm in worker, manager and director, qs in solo only; bare fails naming --in"
if jq -e '[.groups[].name] == ["owner", "passed_up", "below"] and all(.groups[]; has("empty") and has("items"))' "$T/p-director.out" >/dev/null \
    && [ "$(jq -r --arg q "$QM" '.groups[] | select(.items | index($q) != null) | .name' "$T/p-manager.out")" = passed_up ] \
    && [ "$(jq -r --arg q "$QW" '.groups[] | select(.items | index($q) != null) | .name' "$T/p-director.out")" = owner ] \
    && jq -e --arg q "$QW" '.questions[] | select(.identity == $q) | (.machine | type) == "string" and .waiting_on == "person:owner" and .raised_by != null and (.untrusted | index("question") != null)' "$T/p-director.out" >/dev/null; then
    pass "groups come owner, passed_up, below; qm is passed up to manager, qw waits on the owner with its machine, raiser and untrusted fields"
else
    fail "groups: $(jq -c '{groups, q: [.questions[] | {identity, machine, waiting_on, raised_by}]}' "$T/p-manager.out")"
fi
if [ "$(jq -r --arg q "$QW" '.questions[] | select(.identity == $q) | .below' "$T/p-manager.out")" = true ] \
    && [ "$(jq -r --arg q "$QW" '.questions[] | select(.identity == $q) | .below' "$T/p-worker.out")" = false ] \
    && [ "$(jq -r --arg q "$QW" '.questions[] | select(.identity == $q) | [.age_seconds, .addressee, .session, .label, .waiting, .standing] | map(. != null) | all' "$T/p-director.out")" = true ]; then
    pass "each element carries its age, addressee, raiser, label, waiting items, standing mark and whether it comes from below"
else
    fail "element fields: $(jq -c --arg q "$QW" '.questions[] | select(.identity == $q)' "$T/p-manager.out")"
fi
if jq -e '.at == "solo" and (.provisional == []) and (.unseen == []) and (.settled_on_intent == []) and (.tree_unread == [])' "$T/p-solo.out" >/dev/null \
    && jq -e 'has("needs") and has("held") and has("provisional") and has("unseen") and has("incomplete") and has("settled_on_intent")' "$T/p-director.out" >/dev/null; then
    pass "every section is printed, empty when there is nothing, read at the session's position"
else
    fail "sections: $(jq -c 'del(.questions)' "$T/p-solo.out")"
fi
q pending --in director >"$T/p2.out" 2>>"$T/stderr.log"
AFTER=$(snapshot)
if [ "$BEFORE" = "$AFTER" ]; then
    pass "the listing wrote nothing: decisions, states and anchors unchanged"
else
    fail "the listing changed the store: $(diff <(printf '%s\n' "$BEFORE") <(printf '%s\n' "$AFTER"))"
fi
if [ "$(no_ages "$T/p-director.out")" = "$(no_ages "$T/p2.out")" ]; then
    pass "two listings match apart from ages"
else
    fail "two listings differ beyond ages"
fi

fi

# --- a run and its anchor ------------------------------------------------------
if want anchors; then

# open_anchor <harness id> -> the anchor's name
open_anchor() { koto session anchor open --harness-session="$1" --source=startup 2>>"$T/stderr.log" | sed -n 's/^anchor=//p'; }
# child <name> <dispatcher>: a session with one question for the owner -> $RID
child() {
    koto init "$1" --template "$T/two.md" --dispatched-by "$2" >/dev/null 2>"$T/init.err" \
        || { fail "koto init $1: $(cat "$T/init.err")"; finish; }
    content "$T/c.json" "$1 store" "Which store should $1 use?"
    RID=$(q raise --in "$1" --content "$T/c.json" --attempt "$(attempt "$1" store)" --to person:owner 2>"$T/raise.err" | jq -r '.identity // empty')
    [ -n "$RID" ] || { fail "raise in $1: $(cat "$T/raise.err")"; finish; }
}
# lists_each_once <file> <identity>...: the open questions are exactly these
lists_each_once() {
    local f=$1
    shift
    [ "$(jq -r '.questions[].identity' "$f" | sort)" = "$(printf '%s\n' "$@" | sort)" ]
}

AN1=$(open_anchor "$(hid)")
[ -n "$AN1" ] || { fail "koto session anchor open: $(cat "$T/stderr.log")"; finish; }
KOTO_ANCHOR=$AN1 koto init coord --template "$T/two.md" >/dev/null 2>"$T/init.err" || { fail "koto init coord: $(cat "$T/init.err")"; finish; }
child via-run coord
ON_RUN=$RID
child via-anchor "$AN1"
ON_ANCHOR=$RID
q pending --in coord >"$T/an.out" 2>"$T/an.err"
RC=$?
if [ "$RC" -eq 0 ] && lists_each_once "$T/an.out" "$ON_RUN" "$ON_ANCHOR" \
    && jq -e --arg a "$AN1" '.listing == "complete" and .in == "coord" and .at == $a and (has("also_at") | not)' "$T/an.out" >/dev/null; then
    pass "a listing at a run gives the questions below the run and below its anchor, each once"
else
    fail "pending at a run with a child on its anchor: exit $RC: $(jq -c '{in, at, also_at, listing, questions: [.questions[]?.identity]}' "$T/an.out") $(cat "$T/an.err")"
fi
q render --person owner --in coord >"$T/an.out" 2>"$T/an.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r '.prompts[].identities[]' "$T/an.out" | sort)" = "$(printf '%s\n' "$ON_RUN" "$ON_ANCHOR" | sort)" ]; then
    pass "render --person owner at a run presents both children's questions, each once"
else
    fail "render at a run with a child on its anchor: exit $RC: $(jq -c '[.prompts[]?.identities]' "$T/an.out") $(cat "$T/an.err")"
fi

AN2=$(open_anchor "$(hid)")
KOTO_ANCHOR=$AN2 koto next coord --no-cleanup >/dev/null 2>"$T/next.err" || fail "koto next coord: $(cat "$T/next.err")"
child via-later "$AN2"
q pending --in coord >"$T/an.out" 2>"$T/an.err"
RC=$?
if [ "$RC" -eq 0 ] && lists_each_once "$T/an.out" "$ON_RUN" "$ON_ANCHOR" "$RID" \
    && jq -e --arg a "$AN1" --arg b "$AN2" '.listing == "complete" and ([.at] + .also_at | sort) == ([$a, $b] | sort)' "$T/an.out" >/dev/null; then
    pass "a run two harness sessions ticked is listed from both anchors, each question once"
else
    fail "pending at a run with two anchors: exit $RC: $(jq -c '{at, also_at, listing, questions: [.questions[]?.identity]}' "$T/an.out") $(cat "$T/an.err")"
fi

CLAUDE_CODE_SESSION_ID=${AN2#anchor-} q pending >"$T/an.out" 2>"$T/an.err"
RC=$?
if [ "$RC" -eq 0 ] && lists_each_once "$T/an.out" "$ON_RUN" "$ON_ANCHOR" "$RID" \
    && jq -e --arg a "$AN1" --arg b "$AN2" '.resolved == "driven" and .in == "coord" and .listing == "complete" and .at == $b and .also_at == [$a]' "$T/an.out" >/dev/null; then
    pass "the harness session now driving the run gets the same questions with --in left off"
else
    fail "pending with no --in in a session driving a run with two anchors: exit $RC: $(jq -c '{resolved, in, at, also_at, listing, questions: [.questions[]?.identity]}' "$T/an.out") $(cat "$T/an.err")"
fi

# A child on the anchor asks its dispatcher, the anchor: the run's listing
# shows it as passed up to this session, and the anchor's name settles it.
koto init asks-up --template "$T/two.md" --dispatched-by "$AN2" >/dev/null 2>"$T/init.err" || { fail "koto init asks-up: $(cat "$T/init.err")"; finish; }
raise asks-up "asks-up store" "Which store should asks-up use?"
[ "$RC" -eq 0 ] || { fail "raise in asks-up: $(cat "$T/raise.out" "$T/raise.err")"; finish; }
q pending --in coord >"$T/an.out" 2>"$T/an.err"
WAITS=$(jq -r --arg q "$RID" '.questions[] | select(.identity == $q) | .waiting_on_now // .waiting_on' "$T/an.out" 2>>"$T/stderr.log")
UP=$(jq --arg q "$RID" '[.groups[] | select(.name == "passed_up") | .items[] | select(. == $q)] | length' "$T/an.out" 2>>"$T/stderr.log")
q settle "$RID" --in coord --chosen SQLite --reason "One runner." >"$T/st-run.out" 2>&1
RUN_RC=$?
q settle "$RID" --in "${WAITS#*:}" --chosen SQLite --reason "One runner." >"$T/st-an.out" 2>&1
RC=$?
if [ "${WAITS#*:}" = "$AN2" ] && [ "$UP" = 1 ] && [ "$RUN_RC" -ne 0 ] && [ "$RC" -eq 0 ]; then
    pass "a question that waits on the run's anchor is listed at the run as passed up, and settled from the anchor it waits on, not from the run"
else
    fail "a question on the run's anchor: waits on '$WAITS', passed_up $UP, settle --in coord exit $RUN_RC, settle at the anchor exit $RC: $(cat "$T/st-an.out" "$T/an.err")"
fi

# A moot withdrawal follows the raiser's dispatcher chain, which holds the
# anchor for a child of the anchor and not the run.
q withdraw "$ON_ANCHOR" --in coord --moot --reason "Not needed any more." >"$T/wd-run.out" 2>&1
RUN_RC=$?
q withdraw "$ON_ANCHOR" --in "$AN1" --moot --reason "Not needed any more." >"$T/wd-an.out" 2>&1
RC=$?
if [ "$RUN_RC" -eq 1 ] && grep -q "dispatcher chain" "$T/wd-run.out" && [ "$RC" -eq 0 ]; then
    pass "a question below the run's anchor is withdrawn as moot from the anchor, and refused from the run"
else
    fail "a moot withdrawal below the run's anchor: --in coord exit $RUN_RC: $(cat "$T/wd-run.out"); --in the anchor exit $RC: $(cat "$T/wd-an.out")"
fi

fi # anchors

# --- settle or pass up what is addressed to manager --------------------------
if want settle; then

q pending --in manager >"$T/pm.out" 2>"$T/pm.err"
if [ "$(jq -r --arg q "$QM" '.questions[] | select(.identity == $q) | .addressee' "$T/pm.out")" = session:manager ]; then
    pass "qm is listed in manager as addressed to it"
else
    fail "qm's addressee in manager: $(jq -c --arg q "$QM" '.questions[] | select(.identity == $q)' "$T/pm.out") $(cat "$T/pm.err")"
fi
q settle "$QM" --in manager --chosen "cache_entries" --reason "the worker's brief names the table" >"$T/s.out" 2>"$T/s.err"
RC=$?
gone=1
for s in worker manager director; do
    q pending --in "$s" >"$T/ps.out" 2>>"$T/stderr.log"
    [ "$(in_list "$T/ps.out" "$QM")" = 0 ] || gone=0
done
if [ "$RC" -eq 0 ] && [ "$gone" = 1 ]; then
    pass "a settle by manager closes qm in every listing"
else
    fail "settle qm: exit $RC, still listed: $(cat "$T/s.out" "$T/s.err")"
fi

raise worker "worker index" "Which index should the worker add?"
QM2=$RID QM2_ID=$RQID
before=$(koto decisions list manager --format v1 | cksum)
q pass-up "$QM2" --in manager --ground changes-scope >"$T/pu.out" 2>"$T/pu.err"
RC=$?
if [ "$RC" -ne 0 ] && [ "$before" = "$(koto decisions list manager --format v1 | cksum)" ]; then
    pass "a pass-up with no attempt is refused (exit $RC) and records nothing"
else
    fail "pass-up with no attempt: exit $RC: $(cat "$T/pu.out" "$T/pu.err")"
fi
A=$(attempt manager "pass the index question up" "worker:$QM2_ID")
q pass-up "$QM2" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>"$T/pu.err"
RC=$?
q pending --in director >"$T/pd.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(in_list "$T/pd.out" "$QM2")" = 1 ] \
    && [ "$(jq -r --arg q "$QM2" '.questions[] | select(.identity == $q) | .addressee' "$T/pd.out")" = session:director ]; then
    pass "an undecided attempt and a pass-up leave the question listed once, waiting on director"
else
    fail "pass-up qm2: exit $RC: $(cat "$T/pu.out" "$T/pu.err"; jq -c --arg q "$QM2" '.questions[] | select(.identity == $q)' "$T/pd.out")"
fi

fi

# --- no prompt in a turn no person typed ---------------------------------------
if want no-prompt; then

np_ok=1
for case in background-notification peer-message dispatch-brief; do
    h=$(hid)
    mkdir -p "$T/claude/projects/p"
    cp "$GUARD_FIXTURES/$case.record.jsonl" "$T/claude/projects/p/$h.jsonl"
    if [ "$case" = dispatch-brief ]; then
        CLAUDE_CODE_SESSION_ATTENDED=0 CLAUDE_CONFIG_DIR="$T/claude" CLAUDE_CODE_SESSION_ID="$h" SHIRABE_PRE_ACTION_HOOK=off \
            q render --person owner >"$T/np.out" 2>"$T/np.err"
    else
        CLAUDE_CONFIG_DIR="$T/claude" CLAUDE_CODE_SESSION_ID="$h" SHIRABE_PRE_ACTION_HOOK=off \
            q render --person owner >"$T/np.out" 2>"$T/np.err"
    fi
    rc=$?
    if [ "$rc" -ne 9 ] || grep -q '"questions"' "$T/np.out" \
        || [ "$(jq -r '.error.message' "$T/np.out" | grep -c 'wait on the record')" != 1 ]; then
        fail "$case: render --person owner exited $rc: $(cat "$T/np.out" "$T/np.err")"
        np_ok=0
    fi
done
[ "$np_ok" = 1 ] && pass "no prompt input under a background notification, a peer message or an unattended dispatch brief, with the guard off (exit 9)"

fi

# --- a person attending a turn they didn't type ---------------------------------
if want attending && records_or_skip "attending: the owner's pick in a turn a background notice began, and the late refusal"; then

# turns <file> <minutes since the person last typed> [skill]: a harness record
# where a person typed twice, the last time <minutes> ago (asking for their
# questions), and a background notice then began turn P3; with "skill", the
# Skill tool's injected text sits inside P3 as a meta entry.
turns() {
    jq -nc --argjson m "$2" '
        def at($s): (now | floor) - $s | strftime("%Y-%m-%dT%H:%M:%S.000Z");
        def e($pid; $i; $s; $l): {type: "user", isSidechain: false, promptId: $pid,
            turnPromptId: $pid, turnPosition: {promptIndex: $i, turnIndex: $i},
            timestamp: at($s), message: {role: "user", content: "text"}} + $l;
        e("P1"; 1; $m * 60 + 60; {turnOrigin: "human", origin: {kind: "human"}, promptSource: "typed"}),
        e("P2"; 2; $m * 60; {turnOrigin: "human", origin: {kind: "human"}, promptSource: "typed"}),
        e("P3"; 3; 3; {turnOrigin: "task_notification", origin: {kind: "task-notification"}, promptSource: "system"})' > "$1"
    if [ "${3:-}" = skill ]; then
        jq -nc '{type: "user", isSidechain: false, promptId: "P3", isMeta: true,
            sourceToolUseID: "toolu_skill", timestamp: (now | floor | strftime("%Y-%m-%dT%H:%M:%S.000Z")),
            message: {role: "user", content: [{type: "text", text: "Base directory for this skill"}]}}' >> "$1"
    fi
}

# attend <label> <minutes> [skill] -> $T/at-r.out, $T/at.out, $RR (render), $RC (answer)
# Raises a question to the owner in solo, then in a background session
# renders it and answers it in turn P3.
attend() {
    raise solo "$1" "Which store should $1 use?"
    AQ=$RID
    q render "$AQ" >"$T/at.render" 2>>"$T/stderr.log"
    h=$(hid)
    turns "$RECORDS/$h.jsonl" "$2" "${3:-}"
    CLAUDE_CODE_SESSION_ATTENDED=0 CLAUDE_CODE_SESSION_ID="$h" q render "$AQ" >"$T/at-r.out" 2>>"$T/stderr.log"
    RR=$?
    cp "$RECORDS/$h.jsonl" "$T/at.pre"
    sleep 1
    record "$T/at.render" "$h" Postgres
    { cat "$T/at.pre"; jq -c 'if .type == "user" then .promptId = "P3" else . end' "$RECORDS/$h.jsonl"; } > "$T/at.rec"
    mv "$T/at.rec" "$RECORDS/$h.jsonl"
    BEFORE=$(koto decisions list solo --format v1 | cksum)
    CLAUDE_CODE_SESSION_ATTENDED=0 CLAUDE_CODE_SESSION_ID="$h" q answer "$AQ" --in solo >"$T/at.out" 2>"$T/at.err"
    RC=$?
}

for how in notice skill; do
    if [ "$how" = skill ]; then attend "attend-$how" 5 skill; else attend "attend-$how" 5; fi
    if [ "$RR" -eq 0 ] && [ "$(jq '.prompts | length' "$T/at-r.out")" = 1 ] \
        && [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/at.out")" = verified ]; then
        pass "$how turn after the person typed, background session: render opens the prompt and the pick records verified"
    else
        fail "$how turn: render exit $RR, answer exit $RC: $(cat "$T/at-r.out" "$T/at.out" "$T/at.err")"
    fi
done

attend attend-late 40
if [ "$RR" -eq 9 ] && [ "$(jq -r .error.code "$T/at-r.out")" = no_person_turn ] \
    && [ "$RC" -eq 9 ] && [ "$(jq -r .error.code "$T/at.out")" = no_person_turn ] \
    && [ "$BEFORE" = "$(koto decisions list solo --format v1 | cksum)" ]; then
    pass "forty minutes after the person typed: render and answer both refuse with exit 9 no_person_turn, nothing recorded"
else
    fail "late notice turn: render exit $RR, answer exit $RC: $(cat "$T/at-r.out" "$T/at.out")"
fi
# The late question stays open; withdraw it so later groups count only theirs.
q withdraw "$AQ" --in solo --reason "attending case done" >/dev/null 2>>"$T/stderr.log" \
    || fail "withdraw the late attending question"

fi

# --- four, then two, then the held seventh -------------------------------------
if want four-then-two; then

# Five here and qs make six in solo's tree (qw waits in worker's, another tree).
for n in 2 3 4 5 6; do
    raise solo "solo store $n" "Which store should runner $n use?"
    [ "$RC" -eq 0 ] || { fail "raise q$n: $(cat "$T/raise.out")"; finish; }
    eval "Q$n=\$RID"
done
raise solo "solo store 7" "Which store should runner 7 use, after runner 3?" "$Q3"
Q7=$RID
[ "$RC" -eq 0 ] || fail "raise q7 behind q3: $(cat "$T/raise.out")"
q render --person owner --in solo >"$T/r6.out" 2>"$T/r6.err"
RC=$?
q pending --in solo >"$T/pp.out" 2>>"$T/stderr.log"
ORDER=$(jq -c '[.questions[] | select(.held | not) | .identity]' "$T/pp.out")
GOT=$(jq -c '[.prompts[].identities[]]' "$T/r6.out" 2>>"$T/stderr.log")
SIZES=$(jq -c '[.prompts[].questions | length]' "$T/r6.out" 2>>"$T/stderr.log")
if [ "$RC" -eq 0 ] && [ "$SIZES" = "[4,2]" ] && [ "$GOT" = "$ORDER" ] \
    && [ "$(jq -c '.held' "$T/r6.out")" = "[\"$Q7\"]" ]; then
    pass "six questions waiting on the owner render as four then two, in pending's order, with the seventh held"
else
    fail "render --person owner: exit $RC, sizes $SIZES, got $GOT, pending order $ORDER, held $(jq -c .held "$T/r6.out" 2>>"$T/stderr.log"): $(cat "$T/r6.err")"
fi
if records_or_skip "four then two: the held seventh presented once the question it waits on is answered"; then
answer_in "$Q3" manager SQLite
q render --person owner --in solo >"$T/r7.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && jq -e --arg q "$Q7" '[.prompts[].identities[]] | index($q) != null' "$T/r7.out" >/dev/null \
    && [ "$(jq -c '.held' "$T/r7.out")" = "[]" ]; then
    pass "the held seventh is presented once the question it depends on is answered"
else
    fail "after answering q3: exit $RC: $(cat "$T/a.out" "$T/a.err"; jq -c '{held, ids: [.prompts[].identities[]]}' "$T/r7.out")"
fi
fi

fi

# --- a session no workflow drives ----------------------------------------------
if want bare; then

if records_or_skip "bare: the owner's answer in a bare harness session's anchor, and that anchor's end of life"; then
answer_in "$QS" "" SQLite
HB_ANSWER=$AH
AN=$(jq -r '.recorded_in // empty' "$T/a.out")
if [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] \
    && [ "$AN" = "anchor-$HB_ANSWER" ] && [ "$(jq -r .resolved "$T/a.out")" = anchor ] \
    && [ "$(anchors_for "$HB_ANSWER")" = 1 ]; then
    pass "answer with no --in in a bare harness session opens one anchor and records the owner's answer there, verified"
else
    fail "bare answer: exit $RC, recorded_in [$AN], anchors $(anchors_for "$HB_ANSWER"): $(cat "$T/a.out" "$T/a.err")"
fi
koto decisions show "$AN" "$(jq -r .id "$T/a.out")" >"$T/ks.out" 2>"$T/ks.err"
if [ -n "$AN" ] && jq -e '[.. | strings] | (index("verified") != null) and (any(test("owner")))' "$T/ks.out" >/dev/null 2>>"$T/stderr.log"; then
    pass "koto shows the owner's answer in the anchor, verified"
else
    fail "koto decisions show $AN: $(koto decisions show "$AN" "$(jq -r .id "$T/a.out")" 2>&1 | cut -c1-600)"
fi
CLAUDE_CODE_SESSION_ID="$HB_ANSWER" q attempt --what "bare follow-up" --result undecided >"$T/b2.out" 2>"$T/b2.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r .recorded_in "$T/b2.out")" = "anchor-$HB_ANSWER" ] && [ "$(anchors_for "$HB_ANSWER")" = 1 ]; then
    pass "a second command in the same harness session reuses the anchor"
else
    fail "second bare command: exit $RC, anchors $(anchors_for "$HB_ANSWER"): $(cat "$T/b2.out" "$T/b2.err")"
fi
q pending --in solo >"$T/psolo.out" 2>>"$T/stderr.log"
if [ "$(in_list "$T/psolo.out" "$QS")" = 0 ] \
    && jq -e --arg q "$QS" '[.answered[] | .. | strings | select(. == $q)] | length >= 1' "$T/psolo.out" >/dev/null; then
    pass "solo lists qs as answered"
else
    fail "solo after the bare answer: $(jq -c '{answered, n: (.questions | length)}' "$T/psolo.out")"
fi

# The harness session ends: its record is gone. The anchor and the answer
# recorded in it stay.
rm -f "$RECORDS/$HB_ANSWER.jsonl"
koto decisions show "$AN" "$(jq -r .id "$T/a.out")" >"$T/ks2.out" 2>"$T/ks2.err"
if [ "$(anchors_for "$HB_ANSWER")" = 1 ] && cmp -s "$T/ks.out" "$T/ks2.out"; then
    pass "after the harness session's record is gone, its anchor is still listed and the answer in it reads the same"
else
    fail "anchor after the record is gone: anchors $(anchors_for "$HB_ANSWER"): $(cat "$T/ks2.err")"
fi

# The anchor's end of life, on a question of its own so the forced removal
# below reopens nothing another group reads. An anchor shirabe opens is not
# observed, so close records nothing for it; it stays open, so prune keeps it;
# cleanup refuses it while it holds the owner's verified answer, and pending
# and precedent read the answer as before. Removed with --force, the answer
# is gone and the question reads open again.
raise solo "eol store" "Which store should the end-of-life case use?"
QE=$RID
answer_in "$QE" "" SQLite
HE=$AH
AE=$(jq -r '.recorded_in // empty' "$T/a.out")
if [ "$RC" -eq 0 ] && [ "$AE" = "anchor-$HE" ] && [ "$(jq -r .reading "$T/a.out")" = verified ]; then
    pass "end of life: the owner's answer is recorded in a fresh anchor, verified"
else
    fail "end-of-life answer: exit $RC, recorded_in [$AE]: $(cat "$T/a.out" "$T/a.err")"
fi
answered_in() { jq --arg q "$2" '[(.answered // [])[] | .. | strings | select(. == $q)] | length' "$1" 2>>"$T/stderr.log"; }
# precedent_has <precedent output> <label>: the answers listed under the label
precedent_has() { jq --arg l "$2" '[(.answers // [])[] | select(.label == $l)] | length' "$1" 2>>"$T/stderr.log"; }
koto session anchor close --key "$HE" --harness-session "$HE" >"$T/close.out" 2>"$T/close.err"
RC=$?
koto session anchor open --harness-session="$HE" --source=other >"$T/reopen.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && grep -qx 'closed=0' "$T/close.out" && grep -qx 'observed=no' "$T/reopen.out" \
    && grep -qx 'opened=continued' "$T/reopen.out" && [ "$(anchors_for "$HE")" = 1 ]; then
    pass "end of life: close records nothing for an anchor shirabe opened (not observed), and the anchor stays open"
else
    fail "anchor close: exit $RC: $(cat "$T/close.out" "$T/close.err" "$T/reopen.out")"
fi
rm -f "$RECORDS/$HE.jsonl"
koto session prune --all >"$T/prune.out" 2>"$T/prune.err"
RC=$?
if [ "$RC" -eq 0 ] \
    && jq -e --arg a "$AE" '[.kept[] | .detail // "" | select(contains("alive: " + $a))] | length >= 1' "$T/prune.out" >/dev/null 2>>"$T/stderr.log" \
    && jq -e --arg a "$AE" 'del(.kept) | [.. | strings | select(. == $a)] | length == 0' "$T/prune.out" >/dev/null 2>>"$T/stderr.log" \
    && [ "$(anchors_for "$HE")" = 1 ]; then
    pass "end of life: the prune preview keeps the anchor holding the answer, as alive, and removes nothing"
else
    fail "prune preview: exit $RC: $(cut -c1-800 "$T/prune.out") $(cat "$T/prune.err")"
fi
koto session cleanup "$AE" >"$T/clean.out" 2>"$T/clean.err"
RC=$?
q pending --in solo >"$T/pe1.out" 2>>"$T/stderr.log"
q precedent --in solo >"$T/pr1.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 2 ] && [ "$(jq -r .error.code "$T/clean.out")" = holds_question ] \
    && [ "$(jq -r '.error.questions[0].held' "$T/clean.out")" = person_answer ] \
    && [ "$(anchors_for "$HE")" = 1 ] \
    && [ "$(in_list "$T/pe1.out" "$QE")" = 0 ] && [ "$(answered_in "$T/pe1.out" "$QE")" -ge 1 ] \
    && [ "$(precedent_has "$T/pr1.out" "eol store")" -ge 1 ]; then
    pass "end of life: cleanup refuses the anchor while it holds the verified answer; pending lists the question answered and precedent lists the answer"
else
    fail "cleanup of the answer's anchor: exit $RC: $(cat "$T/clean.out" "$T/clean.err"); pending $(jq -c '{n: (.questions | length), answered}' "$T/pe1.out"); precedent $(cut -c1-400 "$T/pr1.out")"
fi
koto session cleanup --force "$AE" >"$T/force.out" 2>"$T/force.err"
RC=$?
q pending --in solo >"$T/pe2.out" 2>>"$T/stderr.log"
q precedent --in solo >"$T/pr2.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(anchors_for "$HE")" = 0 ] \
    && jq -e --arg q "$QE" '[.orphaned_questions[] | select(.question == $q and .held == "person_answer")] | length == 1' "$T/force.out" >/dev/null 2>>"$T/stderr.log" \
    && [ "$(in_list "$T/pe2.out" "$QE")" = 1 ] && [ "$(answered_in "$T/pe2.out" "$QE")" = 0 ] \
    && [ "$(precedent_has "$T/pr2.out" "eol store")" = 0 ]; then
    pass "end of life: cleanup --force removes the anchor and its answer; pending lists the question as waiting again and precedent no longer lists the answer"
else
    fail "forced cleanup: exit $RC: $(cat "$T/force.out" "$T/force.err"); pending $(jq -c '{n: (.questions | length), answered}' "$T/pe2.out"); precedent $(cut -c1-400 "$T/pr2.out")"
fi
q withdraw "$QE" --in solo --reason "end-of-life case done" >/dev/null 2>>"$T/stderr.log" \
    || fail "withdraw the end-of-life question: $(tail -3 "$T/stderr.log")"
fi

# A bare harness session raises a question: nothing dispatched its anchor,
# and koto reads that origin as none, not unrecorded. So the question goes to
# person:owner with unlinked false, as for any session nothing dispatched, and
# pending lists it.
HU=$(hid)
content "$T/cu.json" "bare store" "Which store should this bare session use?"
AU=$(CLAUDE_CODE_SESSION_ID="$HU" q attempt --what "bare store" --result undecided 2>"$T/att.err" | jq -r '.id // empty')
CLAUDE_CODE_SESSION_ID="$HU" q raise --content "$T/cu.json" --attempt "$AU" >"$T/ru.out" 2>"$T/ru.err"
RC=$?
QU=$(jq -r '.identity // empty' "$T/ru.out")
CLAUDE_CODE_SESSION_ID="$HU" q pending >"$T/pu2.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(jq -r .unlinked "$T/ru.out")" = false ] && [ "$(jq -r .recipient "$T/ru.out")" = person:owner ] \
    && [ "$(jq -r .recorded_in "$T/ru.out")" = "anchor-$HU" ] && [ "$(in_list "$T/pu2.out" "$QU")" = 1 ] \
    && [ "$(jq -r --arg q "$QU" '.questions[] | select(.identity == $q) | .unlinked' "$T/pu2.out")" = false ]; then
    pass "a question raised from a bare harness session goes to person:owner, not marked unlinked, and pending lists it"
else
    fail "bare raise: exit $RC: $(cat "$T/ru.out" "$T/ru.err" "$T/att.err")"
fi

fi

# --- the owner answers where they are ------------------------------------------
if want answer && records_or_skip "answer: the owner's answers to qw, qe, qf and qo where they are"; then

# in_first <session> <identity> -> whether the quick read's prompt at the
# session holds the question.
in_first() {
    q first --in "$1" >"$T/first-$1.out" 2>>"$T/stderr.log" \
        && jq -e --arg q "$2" '[.prompt.identities[]?] | index($q) != null' "$T/first-$1.out" >/dev/null
}

# answered_everywhere <identity> <raiser> <question id> <sessions above, space-separated>
# The answer closed the question in every listing, quick read and rendered
# prompt and in koto's open read, the raiser sees it verified on its next tick,
# and each session above lists it as unseen. Sets $AE_WHY to what failed.
answered_everywhere() {
    local s ok=1
    AE_WHY=""
    for s in worker manager director solo; do
        q pending --in "$s" >"$T/ae-$s.out" 2>>"$T/stderr.log"
        [ "$(in_list "$T/ae-$s.out" "$1")" = 0 ] || { ok=0; AE_WHY="$AE_WHY still open in $s;"; }
        # The quick read has to have read the tree, and names it nowhere.
        q first --in "$s" >"$T/ae-first.out" 2>>"$T/stderr.log"
        jq -e --arg q "$1" '.found != null and ([.. | strings | select(contains($q))] | length == 0)' "$T/ae-first.out" >/dev/null \
            || { ok=0; AE_WHY="$AE_WHY the quick read in $s: $(cut -c1-400 "$T/ae-first.out");"; }
        q render --person owner --in "$s" >"$T/ae-render.out" 2>>"$T/stderr.log"
        jq -e --arg q "$1" '(.prompts | type) == "array" and ([.prompts[].identities[], .held[]?.identity] | index($q) == null)' "$T/ae-render.out" >/dev/null \
            || { ok=0; AE_WHY="$AE_WHY rendered in $s: $(cut -c1-400 "$T/ae-render.out");"; }
    done
    q render "$1" >"$T/ae-render.out" 2>&1
    s=$?
    [ "$s" -eq 8 ] || { ok=0; AE_WHY="$AE_WHY render $1 exits $s;"; }
    [ "$(koto decisions open --person owner | jq --arg q "$1" '[.questions[] | select(.identity == $q)] | length')" = 0 ] \
        || { ok=0; AE_WHY="$AE_WHY still open for the owner;"; }
    koto next "$2" --no-cleanup >"$T/ae-tick.out" 2>>"$T/stderr.log"
    jq -e --arg id "$3" '[.questions[]? | select(.id == $id and .answer.reading == "verified")] | length == 1' "$T/ae-tick.out" >/dev/null \
        || { ok=0; AE_WHY="$AE_WHY $2's tick shows no verified answer: $(jq -c '.questions' "$T/ae-tick.out");"; }
    for s in $4; do
        jq -e --arg q "$1" '[.unseen[] | .. | strings | select(. == $q)] | length >= 1' "$T/ae-$s.out" >/dev/null \
            || { ok=0; AE_WHY="$AE_WHY not unseen in $s: $(jq -c .unseen "$T/ae-$s.out");"; }
    done
    [ "$ok" = 1 ]
}

# A recorded answer: exit 0, verified, in this harness session's anchor.
recorded_here() {
    [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] \
        && [ "$(jq -r .recorded_in "$T/a.out")" = "anchor-$AH" ]
}

# qw: raised in worker and passed up to person:owner. A person at worker
# answers it with no --in.
SHOWN=""
for s in worker manager director; do in_first "$s" "$QW" && SHOWN="$SHOWN $s"; done
answer_in "$QW" "" Postgres
if [ "$SHOWN" = " worker manager director" ] && recorded_here && answered_everywhere "$QW" worker "$QW_ID" "manager director"; then
    pass "the owner's answer to qw at worker is verified, closes it everywhere, shows on worker's tick and is unseen in manager and director"
else
    fail "qw answered at worker: in the quick read at [$SHOWN] before: exit $RC:$AE_WHY $(cat "$T/a.out" "$T/a.err")"
fi

# qt: raised in worker and passed up to person:owner like qw, and answered at
# the top, in director: worker and manager below it show it no more.
raise worker "worker theme" "Which log format should the worker write?"
QT=$RID QT_ID=$RQID
A=$(attempt manager "pass the format question up" "worker:$QT_ID")
q pass-up "$QT" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>"$T/pu.err"
A=$(attempt director "pass the format question up" "worker:$QT_ID")
q pass-up "$QT" --in director --ground changes-scope --attempt "$A" --to person:owner >>"$T/pu.out" 2>>"$T/pu.err"
SHOWN=""
for s in worker manager director; do in_first "$s" "$QT" && SHOWN="$SHOWN $s"; done
answer_in "$QT" director Postgres
if [ "$SHOWN" = " worker manager director" ] && [ "$RC" -eq 0 ] \
    && [ "$(jq -r .reading "$T/a.out")" = verified ] && answered_everywhere "$QT" worker "$QT_ID" "manager"; then
    pass "the owner's answer to qt at director, the top, closes it in worker and manager below too: in no listing, quick read or rendered prompt"
else
    fail "qt answered at director: in the quick read at [$SHOWN] before: exit $RC:$AE_WHY $(cat "$T/pu.err" "$T/a.out" "$T/a.err")"
fi

# qe: worker raises it to manager and manager passes it up to director, so
# it waits on director, not the owner. A person at worker sees it and
# answers it there.
raise worker "worker queue" "Which queue should the worker's jobs use?"
QE=$RID QE_ID=$RQID
A=$(attempt manager "pass the queue question up" "worker:$QE_ID")
q pass-up "$QE" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>"$T/pu.err"
q pending --in director >"$T/pd.out" 2>>"$T/stderr.log"
WAITS=$(jq -r --arg q "$QE" '.questions[] | select(.identity == $q) | .addressee' "$T/pd.out")
q render --person owner --in worker >"$T/rw.out" 2>"$T/rw.err"
# Director sits above worker's tree, but since koto 0.48.1 the combined read
# keeps a passed-up question listed along its raise chain, so worker, which
# raised qe, still presents it.
if [ "$WAITS" = session:director ] && jq -e --arg q "$QE" '[.prompts[].identities[]] | index($q) != null' "$T/rw.out" >/dev/null; then
    pass "qe waits on director, above worker's tree, and render --person owner --in worker still presents it, along its raise chain"
else
    fail "qe at worker: waits on [$WAITS]: $(cat "$T/pu.out" "$T/pu.err" "$T/rw.out" "$T/rw.err")"
fi
answer_in "$QE" "" SQLite
if recorded_here && answered_everywhere "$QE" worker "$QE_ID" "manager director"; then
    pass "a person at worker answers qe while it waits on director: verified, closed everywhere, on worker's tick, unseen in manager and director"
else
    fail "qe answered at worker: exit $RC:$AE_WHY $(cat "$T/a.out" "$T/a.err")"
fi

# qf: the same, answered by a person at manager, which passed it up.
raise worker "worker retries" "How many times should the worker retry?"
QF=$RID QF_ID=$RQID
A=$(attempt manager "pass the retry question up" "worker:$QF_ID")
q pass-up "$QF" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>"$T/pu.err"
q render --person owner --in manager >"$T/rm.out" 2>"$T/rm.err"
answer_in "$QF" "" SQLite
if jq -e --arg q "$QF" '[.prompts[].identities[]] | index($q) != null' "$T/rm.out" >/dev/null \
    && recorded_here && answered_everywhere "$QF" worker "$QF_ID" "director"; then
    pass "a person at manager answers qf, which it passed up to director (still presented there, along its raise chain): verified, closed everywhere, unseen in director"
else
    fail "qf answered at manager: exit $RC:$AE_WHY $(cat "$T/pu.err" "$T/rm.err" "$T/a.out" "$T/a.err")"
fi

# qo: solo raises its own question and a person in solo answers it with
# --in solo, the raiser: the answer is recorded beside it instead.
raise solo "solo own" "Which log level should solo use?"
QO=$RID QO_ID=$RQID
answer_in "$QO" solo SQLite
if recorded_here && [ "$(jq -r .redirected_from "$T/a.out")" = solo ] \
    && answered_everywhere "$QO" solo "$QO_ID" ""; then
    pass "answer --in solo for solo's own question is recorded in the harness anchor (redirected_from solo), verified and seen on solo's tick"
else
    fail "qo answered with --in solo: exit $RC:$AE_WHY $(cat "$T/a.out" "$T/a.err")"
fi

fi

# --- provisional decisions -----------------------------------------------------
if want provisional; then

provisional() { # <what> <chosen> -> the attempt's id
    KOTO_RUN_MODE=unattended q attempt --in worker --what "$1" --result provisional --undo cheap \
        --undo-reason "a rename touches one migration" --chosen "$2" 2>"$T/pa.err" | jq -r '.id // empty'
}
P1=$(provisional "table name" cache_entries)
P2=$(provisional "index name" idx_cache)
[ -n "$P1" ] && [ -n "$P2" ] || { fail "provisional attempts: $(cat "$T/pa.err")"; finish; }
before=$(snapshot)
q provisional --in manager --awaiting-review >"$T/pv1.out" 2>"$T/pv.err"
RC=$?
q provisional --in manager --awaiting-review >"$T/pv2.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(jq -c '[.decisions[].entry]' "$T/pv1.out")" = "[\"worker:$P1\",\"worker:$P2\"]" ] \
    && [ "$(jq -r '.decisions[0].chosen' "$T/pv1.out")" = cache_entries ] \
    && [ "$(no_ages "$T/pv1.out")" = "$(no_ages "$T/pv2.out")" ] && [ "$before" = "$(snapshot)" ]; then
    pass "provisional --in manager --awaiting-review lists worker's two, most recent last, the same twice, writing nothing"
else
    fail "provisional listing: exit $RC: $(cat "$T/pv1.out" "$T/pv.err")"
fi
q provisional --review "worker:$P1" --in manager >"$T/rv1.out" 2>"$T/rv.err"
RC=$?
R1=$(jq -r '.identity // empty' "$T/rv1.out")
q provisional --review "worker:$P1" --in manager >"$T/rv2.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ -n "$R1" ] && [ "$(jq -r .raised "$T/rv1.out")" = true ] \
    && [ "$(jq -r .identity "$T/rv2.out")" = "$R1" ] && [ "$(jq -r .raised "$T/rv2.out")" = false ]; then
    pass "--review raises one question to the owner and a second returns the same one"
else
    fail "--review: exit $RC: $(cat "$T/rv1.out" "$T/rv.err" "$T/rv2.out")"
fi
# The review cites the reviewing session's own undecided attempt, which koto
# 0.55.0 and later require of a question to a person, and the judgment.
RA=$(jq -r '.attempt // empty' "$T/rv1.out")
if [ "${RA%%:*}" = manager ] \
    && [ "$(koto decisions show manager "${RA#manager:}" 2>>"$T/stderr.log" | jq -r '"\(.decision.kind) \(.decision.subject.result)"')" = "judgment undecided" ] \
    && [ "$(koto decisions show manager "${R1##*/}" 2>>"$T/stderr.log" | jq -r '[.decision.basis[]? | "\(.session // .session_name):\(.id)"] | sort | join(" ")' | grep -c "${RA#manager:}")" = 1 ]; then
    pass "--review cites an undecided attempt of the reviewing session"
else
    fail "--review attempt [$RA]: $(koto decisions show manager "${R1##*/}" 2>&1 | jq -c '.decision.basis' 2>&1)"
fi
# A refused review reverses its attempt with exactly these flags; this koto
# must take them and list the attempt reversed.
RU=$(koto decisions record --kind=judgment --outcome=settled "--subject=what=review of provisional decision x" --subject=result=undecided "--reason=ground: reserved-step" --by=session -- manager 2>>"$T/stderr.log" | jq -r '.id // empty')
koto decisions reverse --in=manager "--reason=the review question was not raised" --by=session -- manager "$RU" >"$T/rev.out" 2>>"$T/stderr.log"
RC=$?
if [ -n "$RU" ] && [ "$RC" -eq 0 ] && [ "$(jq -r '.decision.target.decision // empty' "$T/rev.out")" = "$RU" ] \
    && [ "$(koto decisions attempts --at manager 2>>"$T/stderr.log" | jq -r --arg id "$RU" '.attempts[] | select(.session == "manager" and .id == $id) | .status')" = reversed ]; then
    pass "koto takes the reversal a refused review makes of its attempt"
else
    fail "reverse of attempt [$RU]: exit $RC: $(cat "$T/rev.out")"
fi
q render "$R1" >"$T/rr.out" 2>>"$T/stderr.log"
if [ "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/rr.out")" = '["Confirm","Overturn"]' ]; then
    pass "the review question offers Confirm, then Overturn"
else
    fail "review prompt: $(jq -c '.prompts[0].questions[0].options' "$T/rr.out")"
fi
if records_or_skip "provisional: the owner's Overturn and Confirm, and a second review of a reviewed decision"; then
answer_in "$R1" "" Overturn
RC1=$RC
q provisional --review "worker:$P2" --in manager >"$T/rv3.out" 2>>"$T/stderr.log"
R2=$(jq -r '.identity // empty' "$T/rv3.out")
answer_in "$R2" "" Confirm
RC2=$RC
q provisional --in manager --awaiting-review >"$T/pv3.out" 2>>"$T/stderr.log"
q provisional --in manager >"$T/pv4.out" 2>>"$T/stderr.log"
if [ "$RC1" -eq 0 ] && [ "$RC2" -eq 0 ] && [ "$(jq '.decisions | length' "$T/pv3.out")" = 0 ] \
    && jq -e --arg e "worker:$P1" '.decisions[] | select(.entry == $e) | .review_state == "reviewed" and .overturned == true and .session == "worker" and .review.answer.text == "Overturn"' "$T/pv4.out" >/dev/null \
    && jq -e --arg e "worker:$P2" '.decisions[] | select(.entry == $e) | .overturned == false and .review.answer.text == "Confirm"' "$T/pv4.out" >/dev/null; then
    pass "the owner's Overturn and Confirm each leave the awaiting list; Overturn reads overturned, naming worker"
else
    fail "after the reviews: exits $RC1/$RC2: $(cat "$T/a.err"; jq -c . "$T/pv4.out")"
fi
if koto decisions show worker "$P1" 2>>"$T/stderr.log" | jq -e '.decision.subject.result == "provisional"' >/dev/null; then
    pass "koto still shows the overturned judgment as recorded, result provisional"
else
    fail "koto decisions show worker $P1: $(koto decisions show worker "$P1" 2>&1 | cut -c1-400)"
fi
q provisional --review "worker:$P1" --in manager >"$T/rv4.out" 2>>"$T/stderr.log"
RC=$?
[ "$RC" -eq 1 ] && pass "--review of a decision already reviewed is refused (exit 1)" \
    || fail "--review of a reviewed decision: exit $RC: $(cat "$T/rv4.out")"
fi

# Only the owner's answer reviews a decision: a session's settle of the
# review question is refused, and its withdrawal leaves the decision
# awaiting review, so a later --review raises a fresh question.
P3=$(provisional "column name" cache_key)
q provisional --review "worker:$P3" --in manager >"$T/rv5.out" 2>>"$T/stderr.log"
R3=$(jq -r '.identity // empty' "$T/rv5.out")
listed3() { q provisional --in manager --awaiting-review 2>>"$T/stderr.log" | jq --arg e "worker:$P3" '[.decisions[] | select(.entry == $e)] | length'; }
q settle "$R3" --in manager --chosen Confirm --reason "the session agrees" >"$T/st3.out" 2>"$T/st3.err"
RC=$?
if [ -n "$R3" ] && [ "$RC" -ne 0 ] && [ "$(listed3)" = 1 ]; then
    pass "a session's settle of a review question is refused (exit $RC) and the decision stays awaiting review"
else
    fail "settle of review $R3: exit $RC, listed $(listed3): $(cat "$T/rv5.out" "$T/st3.out" "$T/st3.err")"
fi
q withdraw "$R3" --in manager --reason "raised by mistake" >"$T/wd3.out" 2>"$T/wd3.err"
RC=$?
q provisional --review "worker:$P3" --in manager >"$T/rv6.out" 2>>"$T/stderr.log"
R3B=$(jq -r '.identity // empty' "$T/rv6.out")
if [ "$RC" -eq 0 ] && [ "$(listed3)" = 1 ] && [ "$(jq -r .raised "$T/rv6.out")" = true ] \
    && [ -n "$R3B" ] && [ "$R3B" != "$R3" ]; then
    pass "a session's withdrawal of a review question leaves the decision awaiting review, and --review raises a fresh question"
else
    fail "withdraw of review $R3: exit $RC, listed $(listed3), again $(cat "$T/rv6.out"): $(cat "$T/wd3.out" "$T/wd3.err")"
fi

fi

# --- a need --------------------------------------------------------------------
if want need; then

# need_content <file> [options-json]: a reserved step only the owner can take.
need_content() {
    jq -n --argjson opts "${2:-null}" '{
        context: "The walkthrough installs a package with sudo on this host before its first step.",
        problem: "Installing with sudo is reserved to the owner, and the walkthrough cannot go on without the package.",
        question: "How should the walkthrough get its package?",
        need: "reserved-step",
        needed: "The package installed on this host with sudo.",
        ground: "A sudo install on the host is reserved to the owner.",
        waiting: ["issue-14"],
        label: "walkthrough package"
    } + (if $opts == null then {} else {options: $opts} end)' > "$1"
}
jq -n '[
    {label: "I run the install", reason: "It is one command, on the host you know.", next: "You install it, and the walkthrough goes on here once it is there."},
    {label: "Run it in a VM", reason: "Nothing on the host itself changes.", next: "The walkthrough moves to a VM, where it may install the package itself."},
    {label: "Skip this walkthrough", reason: "The change can go out without it.", next: "The walkthrough is dropped and the work goes on."}
]' > "$T/need-opts.json"
need_content "$T/need.json" "$(cat "$T/need-opts.json")"
q raise --in solo --content "$T/need.json" >"$T/raise.out" 2>"$T/raise.err"
QN=$(jq -r '.identity // empty' "$T/raise.out")
q render --need "$QN" >"$T/n1.out" 2>"$T/n.err"
RC=$?
q render --need "$QN" >"$T/n2.out" 2>>"$T/stderr.log"
WANT_DESC='["Recommended. It is one command, on the host you know. \nWhat happens next: You install it, and the walkthrough goes on here once it is there.","Nothing on the host itself changes. \nWhat happens next: The walkthrough moves to a VM, where it may install the package itself.","The change can go out without it. \nWhat happens next: The walkthrough is dropped and the work goes on."]'
if [ "$RC" -eq 0 ] && cmp -s "$T/n1.out" "$T/n2.out" \
    && [ "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/n1.out")" = '["I run the install","Run it in a VM","Skip this walkthrough"]' ] \
    && [ "$(jq -c '[.prompts[0].questions[0].options[].description]' "$T/n1.out")" = "$WANT_DESC" ] \
    && jq -e '.prompts[0].questions[0].question | contains("The walkthrough installs a package") and contains("reserved to the owner") and contains("How should the walkthrough get its package?")' "$T/n1.out" >/dev/null \
    && jq -e '.prompts[0].text | contains("Recommended: I run the install -- It is one command, on the host you know. What happens next: You install it") and contains("Alternative: Run it in a VM -- ") and contains("Alternative: Skip this walkthrough -- ") and contains("What is needed: ") and contains("Or answer in your own words.")' "$T/n1.out" >/dev/null; then
    pass "render --need prints the raiser's options, each with what happens next, under the context, problem and question, with the recommendation and alternatives in its text; the same bytes twice"
else
    fail "render --need: exit $RC: $(cat "$T/n1.out" "$T/n.err")"
fi

# A need raised with no options is refused: the person would have to choose
# between ways nobody named.
need_content "$T/need-bare.json"
before=$(koto decisions list solo --format v1 | cksum)
q raise --in solo --content "$T/need-bare.json" >"$T/raise-bare.out" 2>"$T/raise-bare.err"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.field "$T/raise-bare.out")" = options ] \
    && [ "$before" = "$(koto decisions list solo --format v1 | cksum)" ]; then
    pass "a need raised with no options is refused, naming them, and nothing is recorded"
else
    fail "need with no options: exit $RC: $(cat "$T/raise-bare.out" "$T/raise-bare.err")"
fi

# A need's options take a label, a reason and what happens next, only.
jq '.options[0].standing = true' "$T/need.json" > "$T/need-standing.json"
q raise --in solo --content "$T/need-standing.json" >"$T/rs.out" 2>"$T/rs.err"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.field "$T/rs.out")" = "options[0]" ]; then
    pass "a need option carrying the standing mark is refused"
else
    fail "standing need option: exit $RC: $(cat "$T/rs.out" "$T/rs.err")"
fi

# A reply carrying a secret's shape is refused before koto is called.
if records_or_skip "need: a reply carrying a secret's shape"; then
SECRET="AKIA$(printf 'ZQXEXAMPLE%06d' 0)"
sleep 1
h=$(hid)
record "$T/n1.out" "$h" "Other: $SECRET"
before=$(koto decisions list manager --format v1 | cksum)
CLAUDE_CODE_SESSION_ID="$h" q answer "$QN" --in manager >"$T/sx.out" 2>"$T/sx.err"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.code "$T/sx.out")" = refused ] \
    && ! grep -q "$SECRET" "$T/sx.out" "$T/sx.err" \
    && [ "$before" = "$(koto decisions list manager --format v1 | cksum)" ]; then
    pass "a reply carrying a secret's shape is refused, not printed and not recorded"
else
    fail "secret reply: exit $RC: $(jq -c '.error | {code, field}' "$T/sx.out" 2>>"$T/stderr.log")"
fi
fi

# Before needs carried options: a need stored the old way, with no options
# key, written to koto directly as shirabe used to store it. koto checks a
# prompt against the stored options (its Expected::from_content) and finds
# none, so it would refuse any pick. The need is never put to the person:
# render --need prints no prompt (exit 5), and pending lists it with what has
# to happen instead, the raiser raising it again.
jq -cj '{context, problem, ask: .question, question: ([.context, .problem, .question] | join("\n\n")), need, needed, ground, waiting, label}' \
    "$T/need-bare.json" > "$T/legacy.bytes"
LPKT="sha256:$( (sha256sum 2>/dev/null || shasum -a 256) < "$T/legacy.bytes" | cut -d' ' -f1)"
LID=$(koto decisions record --kind=escalate --outcome=escalated --subject=question=q \
    "--subject=text=How should the walkthrough get its package?" --subject=recipient=person:owner \
    "--subject=label=legacy need" --subject=need=reserved-step "--subject=packet=$LPKT" --by=session -- solo 2>>"$T/stderr.log" | jq -r '.id // empty')
koto decisions content write "--file=$T/legacy.bytes" -- solo "$LID" >"$T/legacy.out" 2>>"$T/stderr.log"
QL=$(jq -r '.question // empty' "$T/legacy.out" 2>>"$T/stderr.log")
# koto 0.55.0 and later store no need without options (ask_incomplete on
# options), so one can't be made here: the escalate is withdrawn and the
# check is left out. A store an older koto wrote still holds them.
if [ -z "$QL" ] && [ "$(jq -r '.code // .error.code // empty' "$T/legacy.out" 2>>"$T/stderr.log")" = ask_incomplete ]; then
    koto decisions answer --in solo --outcome withdrawn --reason "koto refused the legacy content" --by session solo "$LID" >/dev/null 2>>"$T/stderr.log"
    echo "left out: a need stored with no options (this koto refuses to store one; ask_incomplete)"
else
q render --need "$QL" >"$T/nl.out" 2>"$T/nl.err"
RC=$?
q pending --in solo >"$T/pnl.out" 2>>"$T/stderr.log"
UNA=$(jq -r --arg q "$QL" '[(.needs // [])[] | select(.identity == $q) | .unanswerable // empty][0] // empty' "$T/pnl.out" 2>>"$T/stderr.log")
if [ -n "$QL" ] && [ "$RC" -eq 5 ] && [ "$(jq -r .error.code "$T/nl.out")" = need_without_options ] \
    && [ "$(jq -r '.prompts // empty' "$T/nl.out")" = "" ] \
    && [ "$UNA" = "raised before needs carried options; the raiser must raise it again" ]; then
    pass "a need stored with no options is never put to the person (render exit 5), and pending lists it for the raiser to raise again"
else
    fail "legacy need [$QL]: render exit $RC, unanswerable [$UNA]: $(cat "$T/nl.out" "$T/nl.err")"
fi
fi
# After: the owner picks one of the need's own options. koto checks the
# prompt against the options stored with the need and records the pick,
# verified; the need closes, and the raiser reads which option was picked.
if records_or_skip "need: the owner's pick on a need, recorded as the option picked"; then
QN_ID=${QN##*/}
sleep 1
h=$(hid)
record "$T/n1.out" "$h" "Run it in a VM"
CLAUDE_CODE_SESSION_ID="$h" q answer "$QN" >"$T/na.out" 2>"$T/na.err"
RC=$?
q pending --in solo >"$T/pn.out" 2>>"$T/stderr.log"
koto next solo --no-cleanup >"$T/nt.out" 2>>"$T/stderr.log"
ENTRY_SESSION=$(jq -r '.session // empty' "$T/na.out")
ENTRY_ID=$(jq -r '.id // empty' "$T/na.out")
koto decisions show "$ENTRY_SESSION" "$ENTRY_ID" >"$T/ns.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/na.out")" = verified ] \
    && [ "$(in_list "$T/pn.out" "$QN")" = 0 ] \
    && jq -e --arg q "$QN" '[.answered[] | .. | strings | select(. == $q)] | length >= 1' "$T/pn.out" >/dev/null \
    && jq -e --arg id "$QN_ID" '[.questions[]? | select(.id == $id and .answer.reading == "verified")] | length == 1' "$T/nt.out" >/dev/null \
    && jq -e '[.. | strings | select(. == "Run it in a VM")] | length >= 1' "$T/ns.out" >/dev/null; then
    pass "after: the owner's pick on a need is recorded, verified, as the option picked (Run it in a VM); the need closes and the raiser reads the answer"
else
    fail "need answer: exit $RC, listed $(in_list "$T/pn.out" "$QN"): $(cat "$T/na.out" "$T/na.err"); tick $(jq -c '.questions' "$T/nt.out" 2>/dev/null); show $(cut -c1-600 "$T/ns.out")"
fi
fi

fi

# --- several needs in one prompt -------------------------------------------------
if want needs-together && records_or_skip "needs together: the owner's picks on several needs in one prompt"; then

# raise_need <label> <question> <first option> <second option> -> $NID; the
# render of it, as the pass takes it right before the prompt, in $T/nt-<label>.
raise_need() {
    jq -n --arg label "$1" --arg q "$2" --arg a "$3" --arg b "$4" '{
        context: "A step on this host is reserved to the owner, so no session takes it.",
        problem: "The work that waits on the step cannot go on without it.",
        question: $q, need: "reserved-step", needed: "The step, taken by the owner.",
        ground: "The step is reserved to the owner.", waiting: ["issue-14"], label: $label,
        options: [{label: $a, reason: "The step is a small one for you.", next: "You take it, and the work goes on."},
                  {label: $b, reason: "The work can do without the step.", next: "The step is dropped, and the work goes on without it."}]
    }' > "$T/nt.json"
    q raise --in solo --content "$T/nt.json" >"$T/raise.out" 2>"$T/raise.err"
    NID=$(jq -r '.identity // empty' "$T/raise.out" 2>>"$T/stderr.log")
    q render --need "$NID" >"$T/nt-$1" 2>"$T/n.err" || fail "render --need for $1: $(cat "$T/raise.out" "$T/raise.err" "$T/nt-$1" "$T/n.err")"
}
# prompt_of <label>... -> $T/nt-prompt: the first question of each render, as
# printed, in one prompt.
prompt_of() {
    local l
    for l in "$@"; do cat "$T/nt-$l"; done | jq -s '{prompts: [{questions: [.[].prompts[0].questions[0]]}]}' > "$T/nt-prompt"
}
# record_replies <harness id> <reply JSON>...: the record of $T/nt-prompt with
# one reply per question; null leaves the question out of the answers. The pick
# given to `record` is a placeholder, replaced here.
record_replies() {
    local h=$1; shift
    record "$T/nt-prompt" "$h" unused
    printf '%s\n' "$@" | jq -s . > "$T/nt-replies"
    jq -c --slurpfile r "$T/nt-replies" 'if .type == "user" then
        .toolUseResult.answers = ([.toolUseResult.questions, $r[0]] | transpose
            | map(select(.[1] != null) | {(.[0].question): .[1]}) | add // {}) else . end' \
        "$RECORDS/$h.jsonl" > "$T/nt-rec" && cat "$T/nt-rec" > "$RECORDS/$h.jsonl"
}
# answer_as <harness id> <identity> -> $T/a.out, $RC
answer_as() { CLAUDE_CODE_SESSION_ID="$1" q answer "$2" >"$T/a.out" 2>"$T/a.err"; RC=$?; }
# holds <identity> <text>: whether the entry the last answer wrote answers that
# need with exactly that reply.
holds() {
    koto decisions show "$(jq -r '.session // empty' "$T/a.out")" "$(jq -r '.id // empty' "$T/a.out")" 2>>"$T/stderr.log" \
        | jq -e --arg id "${1##*/}" --arg w "$2" '.decision.target.decision == $id and .decision.subject.text == $w' >/dev/null
}
# need_listed <identity> <count>: whether a listing that was read, in
# $T/pn.out, holds it that many times among the open needs.
need_listed() {
    q pending --in solo >"$T/pn.out" 2>>"$T/stderr.log" \
        && jq -e --arg q "$1" --argjson n "$2" '(.needs | type) == "array"
            and ([.needs[] | select(.identity == $q)] | length) == $n' "$T/pn.out" >/dev/null
}
# open_still <identity>: whether it is an open need, is answered, kept or met
# nowhere in that same listing, and renders its prompt again.
open_still() {
    need_listed "$1" 1 \
        && jq -e --arg q "$1" '[.answered, .kept, .unseen, .met] | all(type == "array")
            and ([.. | strings | select(. == $q)] | length == 0)' "$T/pn.out" >/dev/null \
        && q render --need "$1" 2>>"$T/stderr.log" | jq -e '.prompts | length == 1' >/dev/null
}

raise_need push "Who pushes the branch?" "I push it" "Skip the push"; N1=$NID
raise_need chmod "Who fixes the directory?" "I fix it" "Skip the fix"; N2=$NID
raise_need token "Who sets the token?" "I set it" "Skip the token"; N3=$NID
raise_need rerun "Who reruns the job?" "I rerun it" "Skip the rerun"; N4=$NID
prompt_of push chmod token rerun
sleep 1
h=$(hid)
record_replies "$h" '"Skip the push"' '"I fix it"' '"Use the old token"' '"Skip the rerun"'
got=
for pair in "$N4|Skip the rerun" "$N2|I fix it" "$N1|Skip the push" "$N3|Use the old token"; do
    answer_as "$h" "${pair%%|*}"
    if [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] && holds "${pair%%|*}" "${pair#*|}" && need_listed "${pair%%|*}" 0; then
        got="$got+"
    else
        got="$got-"
        echo "  ${pair#*|}: exit $RC: $(cat "$T/a.out" "$T/a.err")"
    fi
done
if [ "$(jq '.prompts[0].questions | length' "$T/nt-prompt")" = 4 ] && [ "$got" = "++++" ]; then
    pass "four needs put to the owner in one prompt are recorded one at a time, in any order, each verified with its own reply"
else
    fail "four needs in one prompt: $got"
fi

# The owner replies to one of three: one has no reply in the record, one an
# empty reply. Only the need with a reply is given to `answer`.
raise_need left "Who empties the cache?" "I empty it" "Skip the cache"; N5=$NID
raise_need taken "Who restarts the runner?" "I restart it" "Skip the restart"; N6=$NID
raise_need blank "Who renews the lease?" "I renew it" "Skip the lease"; N7=$NID
prompt_of left taken blank
sleep 1
h=$(hid)
record_replies "$h" null '"I restart it"' '""'
answer_as "$h" "$N6"
if [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] && holds "$N6" "I restart it" && need_listed "$N6" 0 \
    && open_still "$N5" && open_still "$N7"; then
    pass "of three needs in one prompt the one replied to is recorded, and the two left unanswered stay open, count as answered nowhere and render again"
else
    fail "a prompt answered in part: exit $RC: $(cat "$T/a.out" "$T/a.err"); listed $(jq -c '[.needs[] | {identity, label}]' "$T/pn.out")"
fi

fi

# --- a kept answer and its relay -------------------------------------------------
if want kept && records_or_skip "kept: the owner's pick koto refuses and shirabe keeps, and its relay"; then

raise worker "kept store" "Which store should the kept case use?"
QK=$RID QK_ID=$RQID
A=$(attempt manager "pass qk up" "worker:$QK_ID")
q pass-up "$QK" --in manager --ground changes-scope --attempt "$A" >"$T/pu.out" 2>>"$T/stderr.log"
A=$(attempt director "pass qk up" "worker:$QK_ID")
q pass-up "$QK" --in director --ground changes-scope --attempt "$A" --to person:owner >"$T/pu.out" 2>>"$T/stderr.log" \
    || fail "director pass-up qk: $(cat "$T/pu.out")"

# The owner's pick, in a record whose call koto dates before the question.
q render "$QK" >"$T/k.render" 2>>"$T/stderr.log"
KH=$(hid)
record "$T/k.render" "$KH" Postgres
jq -c '.timestamp = "2020-01-01T00:00:00.000Z"' "$RECORDS/$KH.jsonl" > "$T/k.rec" && mv "$T/k.rec" "$RECORDS/$KH.jsonl"
CLAUDE_CODE_SESSION_ID="$KH" q answer "$QK" --in worker >"$T/k1.out" 2>"$T/k1.err"
RC=$?
if [ "$RC" -eq 4 ] && [ "$(jq -r .error.code "$T/k1.out")" = prompt_unverified ] \
    && [ "$(jq -r .error.check "$T/k1.out")" = time ] \
    && [ "$(jq -r .error.kept.identity "$T/k1.out")" = "$QK" ] \
    && [ "$(jq -r .error.kept.reply "$T/k1.out")" = Postgres ] \
    && [ "$(jq -r .error.root "$T/k1.out")" = director ]; then
    pass "koto refuses the owner's pick on its time check and shirabe keeps it, naming director as the root"
else
    fail "kept pick: exit $RC: $(cat "$T/k1.out" "$T/k1.err")"
fi

q pending --in director >"$T/kp.out" 2>>"$T/stderr.log"
q render "$QK" >"$T/kr.out" 2>>"$T/stderr.log"
RR=$?
if [ "$(in_list "$T/kp.out" "$QK")" = 0 ] \
    && [ "$(jq --arg q "$QK" '[.kept[] | select(.identity == $q and .root == "director")] | length' "$T/kp.out")" = 1 ] \
    && [ "$RR" -eq 1 ] && [ "$(jq -r .error.field "$T/kr.out")" = kept ]; then
    pass "pending lists the kept answer as kept, not open, and render refuses it"
else
    fail "kept listing: render exit $RR: $(jq -c '{kept, questions: [.questions[].identity]}' "$T/kp.out") $(cat "$T/kr.out")"
fi

# A second pick, in a record koto would accept, is refused before koto.
before=$(koto decisions list worker --format v1 | cksum)
sleep 1
AH=$(hid)
record "$T/k.render" "$AH" SQLite
CLAUDE_CODE_SESSION_ID="$AH" q answer "$QK" --in worker >"$T/a.out" 2>>"$T/stderr.log"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.field "$T/a.out")" = kept ] \
    && [ "$before" = "$(koto decisions list worker --format v1 | cksum)" ]; then
    pass "a second answer to a kept question is refused and nothing is recorded"
else
    fail "second answer: exit $RC: $(cat "$T/a.out")"
fi

q answer "$QK" --relayed --in manager >"$T/kx.out" 2>>"$T/stderr.log"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.field "$T/kx.out")" = in ] \
    && [ "$(jq -r .error.root "$T/kx.out")" = director ]; then
    pass "manager's relay is refused, naming director as the session that closes it"
else
    fail "manager relay: exit $RC: $(cat "$T/kx.out")"
fi

# `--in director` names the root, but koto stamps the writer from that name,
# so shirabe asks which harness session is calling: one that drives manager,
# or none at all, is refused and nothing is written.
drive() { koto session anchor open --harness-session="$1" --source=other >/dev/null 2>>"$T/stderr.log" \
    && KOTO_ANCHOR="anchor-$1" koto next "$2" >/dev/null 2>>"$T/stderr.log"; }
MH=$(hid) DH=$(hid)
drive "$MH" manager || fail "manager's harness session couldn't drive manager"
drive "$DH" director || fail "director's harness session couldn't drive director"
before=$(koto decisions list director --format v1 | cksum)
CLAUDE_CODE_SESSION_ID="$MH" q answer "$QK" --relayed --in director >"$T/kw.out" 2>>"$T/stderr.log"
RW=$?
q answer "$QK" --relayed --in director >"$T/kv.out" 2>>"$T/stderr.log"
RV=$?
q pending --in director >"$T/ku.out" 2>>"$T/stderr.log"
if [ "$RW" -eq 1 ] && [ "$(jq -r .error.field "$T/kw.out")" = in ] && [ "$(jq -r .error.root "$T/kw.out")" = director ] \
    && [ "$RV" -eq 1 ] && [ "$(jq -r .error.field "$T/kv.out")" = in ] \
    && [ "$before" = "$(koto decisions list director --format v1 | cksum)" ] \
    && [ "$(jq --arg q "$QK" '[.kept[] | select(.identity == $q)] | length' "$T/ku.out")" = 1 ]; then
    pass "--in director from a session that isn't director is refused, nothing written, and the answer stays kept"
else
    fail "non-root caller: exits $RW and $RV: $(cat "$T/kw.out" "$T/kv.out")"
fi

CLAUDE_CODE_SESSION_ID="$DH" q answer "$QK" --relayed --in director >"$T/ky.out" 2>"$T/ky.err"
RC=$?
q pending --in director >"$T/kq.out" 2>>"$T/stderr.log"
open_owner=$(koto decisions open --person owner | jq --arg q "$QK" '[.questions[] | select(.identity == $q)] | length')
if [ "$RC" -eq 0 ] && [ "$(jq -r .outcome "$T/ky.out")" = settled-on-intent ] \
    && [ "$(in_list "$T/kq.out" "$QK")" = 0 ] \
    && [ "$(jq '.kept | length' "$T/kq.out")" = 0 ] \
    && [ "$open_owner" = 0 ]; then
    pass "director's relay closes qk as settled-on-intent; pending and the owner's open read drop it"
else
    fail "director relay: exit $RC, open for the owner $open_owner: $(cat "$T/ky.out" "$T/ky.err") $(jq -c '{kept, settled_on_intent}' "$T/kq.out")"
fi

CLAUDE_CODE_SESSION_ID="$DH" q answer "$QK" --relayed --in director >"$T/kz.out" 2>>"$T/stderr.log"
RC=$?
if [ "$RC" -eq 1 ] && [ "$(jq -r .error.field "$T/kz.out")" = kept ]; then
    pass "the kept answer is spent: relaying again finds nothing"
else
    fail "second relay: exit $RC: $(cat "$T/kz.out")"
fi

# A close koto stores without counting: loose asked in a harness session's
# anchor, with no dispatcher, and hangs below director now. So director is
# the root shirabe finds, and koto still takes the close only from the tree
# loose was in when it asked.
LH=$(hid)
koto session anchor open --harness-session="$LH" --source=startup >/dev/null 2>>"$T/stderr.log" || fail "open loose's anchor"
KOTO_ANCHOR="anchor-$LH" koto init loose --template "$T/two.md" >/dev/null 2>>"$T/stderr.log" || fail "koto init loose"
KOTO_ANCHOR="anchor-$LH" raise loose "loose store" "Which store should the loose case use?"
QL=$RID
q render "$QL" >"$T/l.render" 2>>"$T/stderr.log"
KH=$(hid)
record "$T/l.render" "$KH" Postgres
jq -c '.timestamp = "2020-01-01T00:00:00.000Z"' "$RECORDS/$KH.jsonl" > "$T/k.rec" && mv "$T/k.rec" "$RECORDS/$KH.jsonl"
CLAUDE_CODE_SESSION_ID="$KH" q answer "$QL" --in loose >"$T/l1.out" 2>>"$T/stderr.log"
R1=$?
koto session link loose --dispatched-by director >/dev/null 2>>"$T/stderr.log" || fail "koto session link loose"
q settle "$QL" --on-intent --in director --words "Postgres, the owner said" --source-link "https://example.com/thread" >"$T/l2.out" 2>>"$T/stderr.log"
R2=$?
CLAUDE_CODE_SESSION_ID="$DH" q answer "$QL" --relayed --in director >"$T/l3.out" 2>>"$T/stderr.log"
R3=$?
open_l=$(koto decisions history "$QL" | jq -r .open)
if [ "$R1" -eq 4 ] && [ "$(jq -r .error.kept.reply "$T/l1.out")" = Postgres ] \
    && [ "$R2" -eq 5 ] && [ "$(jq -r '.error | "\(.code) \(.reason)"' "$T/l2.out")" = "not_counted writer_not_allowed" ] \
    && [ "$R3" -eq 5 ] && [ "$(jq -r '.error | "\(.code) \(.reason)"' "$T/l3.out")" = "not_counted writer_not_allowed" ] \
    && [ "$open_l" = true ]; then
    pass "a settle and a relay koto doesn't count both fail with not_counted, and the question stays open"
else
    fail "uncounted close: exits $R1, $R2, $R3, open $open_l: $(cat "$T/l1.out" "$T/l2.out" "$T/l3.out")"
fi

q pending --in director >"$T/l4.out" 2>>"$T/stderr.log"
KEPT_L=$(grep -rlF -- "$QL" "$XDG_STATE_HOME/shirabe/kept-answers" 2>/dev/null | head -1)
kept_reply=$(jq -r '"\(.reply) \(.ask_again)"' "${KEPT_L:-/dev/null}" 2>>"$T/stderr.log")
answer_in "$QL" loose SQLite
got=$(koto decisions history "$QL" | jq -c '[.open, .answer.outcome]')
if [ "$(in_list "$T/l4.out" "$QL")" = 1 ] && [ "$kept_reply" = "Postgres not_counted" ] \
    && [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] \
    && [ "$got" = '[false,"answered"]' ] && [ ! -e "$KEPT_L" ]; then
    pass "the answer stays kept, the question is asked again, and the owner's own pick closes it and spends the kept one"
else
    fail "after an uncounted relay: listed $(in_list "$T/l4.out" "$QL"), kept '$kept_reply', answer exit $RC, history $got, kept file '$KEPT_L': $(cat "$T/a.out")"
fi

# A prompt that holds no reply of the owner's to a question: closed without
# answering, a result that has no answers map, or a reply to the other question
# only. Nothing is kept and the question stays open. solo is the root of its own
# tree, so koto would count its close.
SOLO_H=$(hid)
drive "$SOLO_H" solo || fail "solo's harness session couldn't drive solo"
KEPT_DIR="$XDG_STATE_HOME/shirabe/kept-answers"
kept_file() { printf '%s/%s.json\n' "$KEPT_DIR" "$(printf '%s' "$1" | tr / +)"; }
# keep_by_hand <identity> <harness id> <position> <reply as JSON> [<check>]: the
# entry an earlier version kept.
keep_by_hand() {
    mkdir -p "$KEPT_DIR" && chmod 700 "$KEPT_DIR"
    jq -n --arg id "$1" --arg h "$2" --argjson p "$3" --argjson r "$4" --arg c "${5:-shape}" '{v: 1, identity: $id, harness_session: $h,
        call: "toolu_ZQXMARKERcall000000000001", position: $p, reply: $r, kept_at: "2026-01-01T00:00:00Z",
        check: $c, message: "refused"}' > "$(kept_file "$1")" && chmod 600 "$(kept_file "$1")"
}
for card in closed no-answers other-only; do
    raise solo "$card card" "Which store should the $card case use?"
    QC=$RID
    raise solo "$card beside" "Which store should the case beside $card use?"
    QB=$RID
    q render "$QB" "$QC" >"$T/c.render" 2>>"$T/stderr.log"
    sleep 1
    KH=$(hid)
    record "$T/c.render" "$KH" Postgres
    case "$card" in
        closed)
            jq -c 'if .type == "user" then .toolUseResult = "User rejected tool use" | .message.content[0].is_error = true | .message.content[0].content = "The user does not want to proceed with this tool use." else . end' \
                "$RECORDS/$KH.jsonl" > "$T/k.rec" ;;
        no-answers)
            jq -c 'if .type == "user" then del(.toolUseResult.answers) else . end' "$RECORDS/$KH.jsonl" > "$T/k.rec" ;;
        *) cp "$RECORDS/$KH.jsonl" "$T/k.rec" ;;
    esac
    mv "$T/k.rec" "$RECORDS/$KH.jsonl"
    CLAUDE_CODE_SESSION_ID="$KH" q answer "$QC" --in solo >"$T/c1.out" 2>>"$T/stderr.log"
    R1=$?
    before=$(koto decisions list solo --format v1 | cksum)
    CLAUDE_CODE_SESSION_ID="$SOLO_H" q answer "$QC" --relayed --in solo >"$T/c2.out" 2>>"$T/stderr.log"
    R2=$?
    q pending --in solo >"$T/c3.out" 2>>"$T/stderr.log"
    # shirabe reads the card itself and refuses it before it calls koto.
    case "$card" in
        closed) check=denied ;;
        no-answers) check=unreadable ;;
        *) check=unanswered ;;
    esac
    if [ "$R1" -eq 1 ] && [ "$(jq -r '.error | "\(.code) \(.field) \(.check) \(.kept)"' "$T/c1.out")" = "refused card $check null" ] \
        && [ ! -e "$(kept_file "$QC")" ] \
        && [ "$R2" -eq 1 ] && [ "$(jq -r .error.field "$T/c2.out")" = kept ] \
        && [ "$before" = "$(koto decisions list solo --format v1 | cksum)" ] \
        && [ "$(in_list "$T/c3.out" "$QC")" = 1 ]; then
        pass "a question that got no reply ($card) is not kept, and is still listed as open"
    else
        fail "$card prompt: exits $R1, $R2, listed $(in_list "$T/c3.out" "$QC"): $(cat "$T/c1.out" "$T/c2.out")"
    fi
    if [ "$card" = other-only ]; then
        CLAUDE_CODE_SESSION_ID="$KH" q answer "$QB" --in director >"$T/c4.out" 2>>"$T/stderr.log"
        RC=$?
        if [ "$RC" -eq 0 ] && [ "$(jq -r .text "$T/c4.out")" = Postgres ]; then
            pass "  ... and the question beside it that got a reply is recorded"
        else
            fail "answered question beside: exit $RC: $(cat "$T/c4.out")"
        fi
    fi
    # What an earlier version kept for it doesn't hide it either.
    keep_by_hand "$QC" "$KH" 2 null
    q pending --in solo >"$T/c3.out" 2>>"$T/stderr.log"
    answer_in "$QC" director SQLite
    if [ "$(in_list "$T/c3.out" "$QC")" = 1 ] && [ "$RC" -eq 0 ] && [ "$(jq -r .reading "$T/a.out")" = verified ] \
        && [ ! -e "$(kept_file "$QC")" ]; then
        pass "  ... and with an entry kept before with no reply, it is asked again and answered"
    else
        fail "$card asked again: listed $(in_list "$T/c3.out" "$QC"), exit $RC: $(cat "$T/a.out")"
    fi
done

# Two questions with the same wording: never in one prompt, and when a prompt
# held both, neither reply is kept or relayed.
raise solo "same one" "Which store should the same case use?"
QS1=$RID
raise solo "same two" "Which store should the same case use?"
QS2=$RID
q render "$QS1" "$QS2" >"$T/s.render" 2>>"$T/stderr.log"
if [ "$(jq -c '[.prompts[].identities]' "$T/s.render")" = "$(jq -nc --arg a "$QS1" --arg b "$QS2" '[[$a], [$b]]')" ]; then
    pass "two questions with the same wording are rendered in two prompts"
else
    fail "same wording: $(jq -c '[.prompts[].identities]' "$T/s.render")"
fi
jq '{prompts: [{questions: ([.prompts[].questions] | add)}]}' "$T/s.render" > "$T/s.one"
sleep 1
KH=$(hid)
record "$T/s.one" "$KH" Postgres
CLAUDE_CODE_SESSION_ID="$KH" q answer "$QS1" --in director >"$T/s1.out" 2>>"$T/stderr.log"
R1=$?
CLAUDE_CODE_SESSION_ID="$KH" q answer "$QS2" --in director >"$T/s2.out" 2>>"$T/stderr.log"
R2=$?
keep_by_hand "$QS2" "$KH" 2 '"Postgres"'
before=$(koto decisions list solo --format v1 | cksum)
CLAUDE_CODE_SESSION_ID="$SOLO_H" q answer "$QS2" --relayed --in solo >"$T/s3.out" 2>>"$T/stderr.log"
R3=$?
if [ "$R1$R2$R3" = 111 ] && [ "$(cat "$T/s1.out" "$T/s2.out" "$T/s3.out" | jq -r .error.field | sort -u)" = same_text ] \
    && [ ! -e "$(kept_file "$QS1")" ] && [ "$before" = "$(koto decisions list solo --format v1 | cksum)" ]; then
    pass "a reply two questions with the same wording share is neither kept nor relayed"
else
    fail "same wording in one prompt: exits $R1, $R2, $R3: $(cat "$T/s1.out" "$T/s2.out" "$T/s3.out")"
fi
answer_in "$QS1" director SQLite
R1=$RC
answer_in "$QS2" director Postgres
got=$(for i in "$QS1" "$QS2"; do koto decisions history "$i" | jq -c '[.open, .answer.text]'; done | tr -d '\n')
if [ "$R1" -eq 0 ] && [ "$RC" -eq 0 ] && [ "$got" = '[false,"SQLite"][false,"Postgres"]' ]; then
    pass "asked one at a time, each closes on its own reply"
else
    fail "same wording, one at a time: exits $R1, $RC, $got: $(cat "$T/a.out")"
fi

# A pick taken from another question's prompt. "earlier": the same wording,
# with only the other one's prompt answered. "later": the same, raised after
# that prompt, which koto refuses on the time before it looks at whose prompt
# it was. "position": another wording, and the wrong place in the prompt named.
CALL=toolu_ZQXMARKERcall000000000001
for case in earlier later position; do
    raise solo "$case owner" "Which store should the $case twin use?"
    QO=$RID
    words="Which store should the $case twin use?"
    [ "$case" != position ] || words="Which store should the one beside it use?"
    if [ "$case" != later ]; then raise solo "$case taker" "$words"; QT=$RID; fi
    if [ "$case" = position ]; then q render "$QO" "$QT" >"$T/o.render" 2>>"$T/stderr.log"
    else q render "$QO" >"$T/o.render" 2>>"$T/stderr.log"; fi
    sleep 1
    KH=$(hid)
    record "$T/o.render" "$KH" Postgres
    if [ "$case" = later ]; then sleep 1; raise solo "$case taker" "$words"; QT=$RID; fi
    before=$(koto decisions list solo --format v1 | cksum)
    if [ "$case" = position ]; then
        CLAUDE_CODE_SESSION_ID="$KH" q answer "$QT" --in director --call "$CALL" --position 1 >"$T/o1.out" 2>>"$T/stderr.log"
    else
        CLAUDE_CODE_SESSION_ID="$KH" q answer "$QT" --in director >"$T/o1.out" 2>>"$T/stderr.log"
    fi
    R1=$?
    unkept=1
    [ ! -e "$(kept_file "$QT")" ] || unkept=0
    check=identity
    [ "$case" != later ] || check=time
    keep_by_hand "$QT" "$KH" 1 '"Postgres"' "$check"
    CLAUDE_CODE_SESSION_ID="$SOLO_H" q answer "$QT" --relayed --in solo >"$T/o2.out" 2>>"$T/stderr.log"
    R2=$?
    q pending --in solo >"$T/o3.out" 2>>"$T/stderr.log"
    if [ "$R1$R2$unkept" = 411 ] \
        && [ "$(jq -r '.error | "\(.check) \(.kept)"' "$T/o1.out")" = "$check null" ] \
        && [ "$(jq -r .error.field "$T/o2.out")" = other_question ] \
        && [ "$before" = "$(koto decisions list solo --format v1 | cksum)" ] \
        && [ "$(in_list "$T/o3.out" "$QT")" = 1 ]; then
        pass "a reply from another question's prompt ($case) is neither kept nor relayed"
    else
        fail "$case: exits $R1, $R2, unkept $unkept, listed $(in_list "$T/o3.out" "$QT"): $(cat "$T/o1.out" "$T/o2.out")"
    fi
    CLAUDE_CODE_SESSION_ID="$KH" q answer "$QO" --in director >"$T/o4.out" 2>>"$T/stderr.log"
    R1=$?
    answer_in "$QT" director SQLite
    got=$(for i in "$QO" "$QT"; do koto decisions history "$i" | jq -c '[.open, .answer.text]'; done | tr -d '\n')
    if [ "$R1" -eq 0 ] && [ "$RC" -eq 0 ] && [ "$got" = '[false,"Postgres"][false,"SQLite"]' ]; then
        pass "  ... and each closes on the reply to its own prompt"
    else
        fail "$case, own prompts: exits $R1, $RC, $got: $(cat "$T/o4.out" "$T/a.out")"
    fi
done


# A prompt under the question's own header that put another text or another
# option. With --call koto itself is asked and refuses it, "early" on the time,
# before it compares the text. "result": the call puts the question as it is and
# only its result shows another, so koto finds no reply to the call's text.
# Nothing is kept, and an entry an earlier version kept for it isn't relayed.
for case in text label early result; do
    raise solo "reworded $case" "Which store should the reworded $case case use?"
    QW=$RID
    q render "$QW" >"$T/w.render" 2>>"$T/stderr.log"
    field=other_wording
    if [ "$case" = result ]; then
        check=shape field=unsure_reply
        cp "$T/w.render" "$T/w.put"
    elif [ "$case" != label ]; then
        check=question-text
        jq '.prompts[0].questions[0].question = "Is lunch at noon?"' "$T/w.render" >"$T/w.put"
    else
        check=options
        jq '.prompts[0].questions[0].options[0].label = "Drop the cache"' "$T/w.render" >"$T/w.put"
    fi
    sleep 1
    KH=$(hid)
    record "$T/w.put" "$KH" Postgres
    if [ "$case" = early ]; then
        check=time
        jq -c '.timestamp = "2020-01-01T00:00:00.000Z"' "$RECORDS/$KH.jsonl" >"$T/k.rec" && mv "$T/k.rec" "$RECORDS/$KH.jsonl"
    elif [ "$case" = result ]; then
        jq -c 'if .type == "user" then .toolUseResult |= (.questions[0].question = "Is lunch at noon?" | .answers = {"Is lunch at noon?": "Postgres"}) else . end' \
            "$RECORDS/$KH.jsonl" >"$T/k.rec" && mv "$T/k.rec" "$RECORDS/$KH.jsonl"
    fi
    before=$(koto decisions list solo --format v1 | cksum)
    CLAUDE_CODE_SESSION_ID="$KH" q answer "$QW" --in director --call "$CALL" --position 1 >"$T/w1.out" 2>>"$T/stderr.log"
    R1=$?
    unkept=1
    [ ! -e "$(kept_file "$QW")" ] || unkept=0
    keep_by_hand "$QW" "$KH" 1 '"Postgres"' "$check"
    CLAUDE_CODE_SESSION_ID="$SOLO_H" q answer "$QW" --relayed --in solo >"$T/w2.out" 2>>"$T/stderr.log"
    R2=$?
    q pending --in solo >"$T/w3.out" 2>>"$T/stderr.log"
    refused=$check
    if [ "$case" = result ]; then
        # koto's older refusal or the one since tsukumogami/koto#1399, no other.
        case "$(jq -r '.error | "\(.code) \(.check)"' "$T/w1.out")" in
            "prompt_unverified shape") ;;
            "prompt_unanswered null") refused=null ;;
            *) refused="neither refusal" ;;
        esac
    fi
    if [ "$R1$R2$unkept" = 411 ] \
        && [ "$(jq -r '.error | "\(.check) \(.kept)"' "$T/w1.out")" = "$refused null" ] \
        && [ "$(jq -r .error.field "$T/w2.out")" = "$field" ] \
        && [ "$before" = "$(koto decisions list solo --format v1 | cksum)" ] \
        && [ "$(in_list "$T/w3.out" "$QW")" = 1 ]; then
        pass "a reply to a reworded prompt ($case) is neither kept nor relayed"
    else
        fail "reworded $case: exits $R1, $R2, unkept $unkept, listed $(in_list "$T/w3.out" "$QW"): $(cat "$T/w1.out" "$T/w2.out")"
    fi
    answer_in "$QW" director SQLite
    got=$(koto decisions history "$QW" | jq -c '[.open, .answer.text]')
    if [ "$RC" -eq 0 ] && [ "$got" = '[false,"SQLite"]' ]; then
        pass "  ... and asked again as it is, it closes on the reply"
    else
        fail "reworded $case, asked again: exit $RC, $got: $(cat "$T/a.out")"
    fi
done

fi

# --- closed between the listing and the prompt ---------------------------------
if want stale; then

# A question pending lists, closed before its prompt: the render right before
# the prompt no longer prints it.
raise solo "stale store" "Which store should the stale runner use?"
QX=$RID
q pending --in solo >"$T/sx-p.out" 2>>"$T/stderr.log"
q render --person owner --in solo >"$T/sx-r1.out" 2>>"$T/stderr.log"
listed_x=$(in_list "$T/sx-p.out" "$QX")
shown_x=$(jq --arg q "$QX" '[.prompts[].identities[] | select(. == $q)] | length' "$T/sx-r1.out" 2>>"$T/stderr.log")
q withdraw "$QX" --in solo --reason "settled in another session" >"$T/sx-w.out" 2>"$T/sx-w.err"
WRC=$?
q render --person owner --in solo >"$T/sx-r2.out" 2>"$T/sx-r2.err"
RC=$?
if [ -n "$QX" ] && [ "$listed_x" = 1 ] && [ "$shown_x" = 1 ] && [ "$WRC" -eq 0 ] && [ "$RC" -eq 0 ] \
    && jq -e --arg q "$QX" '[.prompts[].identities[], (.listed // [])[].identity] | index($q) == null' "$T/sx-r2.out" >/dev/null; then
    pass "a question closed between the listing and its prompt is not presented by the render before the prompt"
else
    fail "stale question $QX: listed $listed_x, shown $shown_x, withdraw $WRC, render $RC: $(cat "$T/sx-w.out" "$T/sx-w.err" "$T/sx-r2.err"; jq -c '{ids: [.prompts[].identities[]]}' "$T/sx-r2.out" 2>>"$T/stderr.log")"
fi

# A need worker raised, listed at manager and renderable for the owner, then
# met elsewhere: manager, on the raiser's dispatcher chain, withdraws it as
# moot, and `render --need` refuses it, printing no prompt.
jq -n '{
    context: "The release branch was rebased onto main after an overlap with another change.",
    problem: "The rebased branch needs a force push, which the hook holds for a person.",
    question: "Run the force push of the release branch?",
    need: "reserved-step",
    needed: "The rebased release branch pushed with --force-with-lease.",
    ground: "The workspace hook reserves a force push to a person.",
    options: [
        {label: "Push it", reason: "The branch holds nobody else'"'"'s commits.", next: "You run the push, and the release goes on."},
        {label: "Leave it", reason: "The old branch is still a good one.", next: "The release waits for a new branch."}
    ],
    waiting: ["issue-21"],
    label: "release force push"
}' > "$T/sneed.json"
q raise --in worker --content "$T/sneed.json" >"$T/sn-raise.out" 2>"$T/sn-raise.err"
QF=$(jq -r '.identity // empty' "$T/sn-raise.out")
q pending --in manager >"$T/sn-p.out" 2>>"$T/stderr.log"
listed_f=$(jq --arg q "$QF" '[(.needs // [])[] | select(.identity == $q)] | length' "$T/sn-p.out" 2>>"$T/stderr.log")
q render --need "$QF" >"$T/sn-r1.out" 2>>"$T/stderr.log"
R1=$?
q withdraw "$QF" --in manager --moot --reason "the force push landed from the worker's own session" >"$T/sn-w.out" 2>"$T/sn-w.err"
WRC=$?
q render --need "$QF" >"$T/sn-r2.out" 2>"$T/sn-r2.err"
RC=$?
if [ -n "$QF" ] && [ "$listed_f" = 1 ] && [ "$R1" -eq 0 ] && [ "$WRC" -eq 0 ] && [ "$RC" -eq 1 ] \
    && [ "$(jq -r '.error.field // empty' "$T/sn-r2.out")" = need ] \
    && [ "$(jq '(.prompts // []) | length' "$T/sn-r2.out")" = 0 ]; then
    pass "a need met elsewhere and withdrawn as moot between the listing and its prompt is refused by render --need, with no prompt printed"
else
    fail "stale need $QF: listed $listed_f, first render $R1, withdraw $WRC, render $RC: $(cat "$T/sn-raise.err" "$T/sn-w.out" "$T/sn-w.err" "$T/sn-r2.out" "$T/sn-r2.err")"
fi
q pending --in manager >"$T/sn-p2.out" 2>>"$T/stderr.log"
if [ "$(jq --arg q "$QF" '[(.needs // [])[] | select(.identity == $q)] | length' "$T/sn-p2.out")" = 0 ]; then
    pass "the next listing no longer shows the withdrawn need"
else
    fail "withdrawn need $QF still listed at manager: $(jq -c .needs "$T/sn-p2.out")"
fi

fi

# --- a need re-checked before it reaches the owner --------------------------------
if want recheck; then

export SHIRABE_BIN="$SHIRABE"
NR="$REPO/skills/coordinate/scripts/need-raise.sh"
# GitHub, stubbed: GH_STUB says what every read answers (fail: unreachable).
printf '%s\n' '#!/usr/bin/env bash' \
    'case "${GH_STUB:-fail}" in' \
    '    open) echo false ;;' \
    '    *) echo "HTTP 503: unreachable" >&2; exit 1 ;;' \
    'esac' > "$T/gh"
chmod 755 "$T/gh"
export GH="$T/gh"
koto init rc --template "$T/two.md" >/dev/null 2>"$T/init.err" || { fail "koto init rc: $(cat "$T/init.err")"; finish; }
need_of() { jq -c --arg q "$2" '[(.needs // [])[], (.met // [])[] | select(.identity == $q)][0] // null' "$1" 2>>"$T/stderr.log"; }
owner_has() { jq --arg q "$2" '[.groups[] | select(.name == "owner") | .items[] | select(. == $q)] | length' "$1" 2>>"$T/stderr.log"; }

# The reported case: teardown refused while a host directory was group-writable.
mkdir -p "$T/host/a" "$T/host/b" "$T/host/c"
chmod 775 "$T/host/a"
OUT=$(bash "$NR" --session rc --need "reserved-step host $T/host/a" 2>"$T/rc-raise.err")
QA=${OUT#raised }
q pending --in rc >"$T/rc-p1.out" 2>>"$T/stderr.log"
NA=$(need_of "$T/rc-p1.out" "$QA")
if [ "${OUT%% *}" = raised ] && [ "$(printf '%s' "$NA" | jq -r .check)" = path-not-writable-by-others ] \
    && [ "$(printf '%s' "$NA" | jq -r .confirmed.result)" = open ] \
    && [ "$(printf '%s' "$NA" | jq -r .confirmed.by)" = raiser ] \
    && printf '%s' "$NA" | jq -e '.confirmed.age_seconds | type == "number"' >/dev/null; then
    pass "need-raise.sh raises a host need, stamped confirmed open, and pending shows its check and when it was confirmed"
else
    fail "host need raised: $OUT: $(cat "$T/rc-raise.err"); listed $NA"
fi
q render --need "$QA" >"$T/rc-r1.out" 2>"$T/rc-r1.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r .need_check.result "$T/rc-r1.out")" = open ] \
    && jq -e '.need_check.words | startswith("Re-checked ")' "$T/rc-r1.out" >/dev/null \
    && jq -e '.prompts[0].text | contains("Not settled here because: The coordinate skill sends a host change to a person")' "$T/rc-r1.out" >/dev/null; then
    pass "render --need prompts a need confirmed open recently, saying when, with the rule that sends it to a person"
else
    fail "render of an open host need: exit $RC: $(cat "$T/rc-r1.out" "$T/rc-r1.err")"
fi

# The condition clears; the raiser's next wake re-checks and withdraws it.
chmod 755 "$T/host/a"
q recheck --in rc >"$T/rc-rk.out" 2>"$T/rc-rk.err"
RRC=$?
q pending --in rc >"$T/rc-p2.out" 2>>"$T/stderr.log"
q render --need "$QA" >"$T/rc-r2.out" 2>"$T/rc-r2.err"
RC=$?
if [ "$RRC" -eq 0 ] \
    && [ "$(jq -r --arg q "$QA" '.needs[] | select(.identity == $q) | "\(.result) \(.withdrawn)"' "$T/rc-rk.out")" = "met true" ] \
    && [ "$(need_of "$T/rc-p2.out" "$QA")" = null ] \
    && [ "$RC" -eq 1 ] && [ "$(jq -r '.error.field // empty' "$T/rc-r2.out")" = need ] \
    && [ "$(jq '(.prompts // []) | length' "$T/rc-r2.out")" = 0 ]; then
    pass "once the directory is 755, the raiser's recheck withdraws the need as met: pending drops it and render --need refuses it"
else
    fail "met need $QA: recheck $RRC $(cat "$T/rc-rk.out" "$T/rc-rk.err"); listed $(need_of "$T/rc-p2.out" "$QA"); render $RC $(cat "$T/rc-r2.out")"
fi

# A need already met is not raised at all.
# The mode is set, not left to the umask: under 0002 the directory would be
# group-writable and the need open.
chmod 755 "$T/host/b"
OUT=$(bash "$NR" --session rc --need "reserved-step host $T/host/b" 2>"$T/rc-raise.err")
q pending --in rc >"$T/rc-pb.out" 2>>"$T/stderr.log"
if [ "${OUT%% *}" = met ] \
    && [ "$(jq --arg t "$T/host/b" '[(.needs // [])[], (.met // [])[] | select((.label // "") | contains($t))] | length' "$T/rc-pb.out")" = 0 ]; then
    pass "need-raise.sh doesn't raise a need its check finds already met"
else
    fail "already met need: $OUT: $(cat "$T/rc-raise.err")"
fi

# The raiser is idle: its stamp is two hours old when the owner comes to it,
# and the condition cleared meanwhile. render --need checks it again, finds
# it met and prints no prompt; pending then lists it as met, named, not as
# waiting on the owner.
chmod 775 "$T/host/c"
OUT=$(bash "$NR" --session rc --need "reserved-step host $T/host/c" 2>"$T/rc-raise.err")
QC=${OUT#raised }
SF="$XDG_STATE_HOME/shirabe/need-checks/$(printf '%s' "$QC" | tr / +).json"
NOW=$(date +%s)
OLD=$(date -u -r $((NOW - 7200)) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$((NOW - 7200))" +%Y-%m-%dT%H:%M:%SZ)
if [ -f "$SF" ]; then
    jq --arg at "$OLD" '.at = $at' "$SF" > "$T/stamp.json" && cat "$T/stamp.json" > "$SF"
fi
chmod 755 "$T/host/c"
q render --need "$QC" >"$T/rc-r3.out" 2>"$T/rc-r3.err"
RC=$?
q pending --in rc >"$T/rc-p3.out" 2>>"$T/stderr.log"
if [ -f "$SF" ] && [ "$RC" -eq 5 ] && [ "$(jq -r .error.code "$T/rc-r3.out")" = need_met ] \
    && [ "$(jq -r .error.raiser "$T/rc-r3.out")" = rc ] \
    && [ "$(jq '(.prompts // []) | length' "$T/rc-r3.out")" = 0 ] \
    && [ "$(jq --arg q "$QC" '[.met[] | select(.identity == $q)] | length' "$T/rc-p3.out")" = 1 ] \
    && [ "$(jq --arg q "$QC" '[.needs[] | select(.identity == $q)] | length' "$T/rc-p3.out")" = 0 ] \
    && [ "$(owner_has "$T/rc-p3.out" "$QC")" = 0 ]; then
    pass "with a two-hour-old stamp, render --need checks again, finds the need met and doesn't prompt (exit 5, naming the raiser); pending lists it as met, not waiting on the owner"
else
    fail "stale stamp $QC ($SF): render $RC $(cat "$T/rc-r3.out" "$T/rc-r3.err"); pending met $(jq -c '.met' "$T/rc-p3.out")"
fi
q recheck --in rc >/dev/null 2>>"$T/stderr.log"
q pending --in rc >"$T/rc-p4.out" 2>>"$T/stderr.log"
if [ "$(need_of "$T/rc-p4.out" "$QC")" = null ]; then
    pass "the raiser's next recheck withdraws the need render found met"
else
    fail "need $QC still listed after the raiser's recheck: $(need_of "$T/rc-p4.out" "$QC")"
fi

# A check that can't run doesn't hold the prompt back.
OUT=$(GH_STUB=fail bash "$NR" --session rc --need "reserved-step merge acme/widgets#7" 2>"$T/rc-raise.err")
QM7=${OUT#raised }
GH_STUB=fail q render --need "$QM7" >"$T/rc-r5.out" 2>"$T/rc-r5.err"
RC=$?
if [ "${OUT%% *}" = raised ] && [ "$RC" -eq 0 ] && [ "$(jq '.prompts | length' "$T/rc-r5.out")" = 1 ] \
    && [ "$(jq -r .need_check.result "$T/rc-r5.out")" = unknown ] \
    && jq -e '.need_check.words | contains("re-checked just now") and contains("may already be met")' "$T/rc-r5.out" >/dev/null; then
    pass "a check that fails still prompts the need, saying it couldn't be re-checked and may already be met"
else
    fail "failed check: $OUT; render $RC: $(cat "$T/rc-r5.out" "$T/rc-r5.err")"
fi
GH_STUB=fail q recheck --in rc >"$T/rc-rk5.out" 2>"$T/rc-rk5.err"
RRC=$?
q pending --in rc >"$T/rc-p5.out" 2>>"$T/stderr.log"
if [ "$RRC" -eq 0 ] \
    && [ "$(jq -r --arg q "$QM7" '.needs[] | select(.identity == $q) | "\(.result) \(.withdrawn // "none")"' "$T/rc-rk5.out")" = "failed none" ] \
    && [ "$(jq --arg q "$QM7" '[.needs[] | select(.identity == $q)] | length' "$T/rc-p5.out")" = 1 ]; then
    pass "a check that fails during recheck withdraws nothing: the need stays open for the owner"
else
    fail "failed recheck of $QM7: exit $RRC $(cat "$T/rc-rk5.out" "$T/rc-rk5.err"); listed $(need_of "$T/rc-p5.out" "$QM7")"
fi
koto init rc-other --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init rc-other: $(cat "$T/init.err")"
GH_STUB=open q recheck "$QM7" --in rc-other >"$T/rc-rk6.out" 2>"$T/rc-rk6.err"
RRC=$?
q pending --in rc >"$T/rc-p6.out" 2>>"$T/stderr.log"
if [ "$RRC" -ne 0 ] && [ "$(jq -r '.error.field // empty' "$T/rc-rk6.out")" = in ] \
    && [ "$(jq --arg q "$QM7" '[.needs[] | select(.identity == $q)] | length' "$T/rc-p6.out")" = 1 ]; then
    pass "recheck of a need another session raised is refused, and nothing changes"
else
    fail "recheck of $QM7 --in rc-other: exit $RRC $(cat "$T/rc-rk6.out" "$T/rc-rk6.err")"
fi
GH_STUB=open q render --need "$QM7" >"$T/rc-r6.out" 2>"$T/rc-r6.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r .need_check.result "$T/rc-r6.out")" = open ] \
    && [ "$(jq -r .need_check.confirmed.by "$T/rc-r6.out")" = render ]; then
    pass "render --need checks a never-confirmed need itself and prompts it, confirmed open just now"
else
    fail "open check: render $RC: $(cat "$T/rc-r6.out" "$T/rc-r6.err")"
fi
# Any local session can write a stamp. A forged fresh `met` stamp moves the
# need to pending's `met` list, still named, but render --need checks again
# and, finding it open, puts it to the owner.
SF="$XDG_STATE_HOME/shirabe/need-checks/$(printf '%s' "$QM7" | tr / +).json"
jq -n --arg id "$QM7" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{v: 1, identity: $id, check: "pull-request-merged", result: "met", said: "forged", at: $at, by: "raiser"}' > "$SF"
q pending --in rc >"$T/rc-p8.out" 2>>"$T/stderr.log"
GH_STUB=open q render --need "$QM7" >"$T/rc-r8.out" 2>"$T/rc-r8.err"
RC=$?
if [ "$(jq --arg q "$QM7" '[.met[] | select(.identity == $q)] | length' "$T/rc-p8.out")" = 1 ] \
    && [ "$RC" -eq 0 ] && [ "$(jq '.prompts | length' "$T/rc-r8.out")" = 1 ] \
    && [ "$(jq -r .need_check.result "$T/rc-r8.out")" = open ]; then
    pass "a forged met stamp leaves the need named under met, and render's live check finds it open and prompts it"
else
    fail "forged stamp on $QM7: pending met $(jq -c .met "$T/rc-p8.out"); render $RC $(cat "$T/rc-r8.out" "$T/rc-r8.err")"
fi

# A need no check covers is prompted, marked as one nothing re-checks.
OUT=$(bash "$NR" --session rc --need "credential NPM_TOKEN" 2>"$T/rc-raise.err")
QT=${OUT#raised }
q render --need "$QT" >"$T/rc-r7.out" 2>"$T/rc-r7.err"
RC=$?
q pending --in rc >"$T/rc-p7.out" 2>>"$T/stderr.log"
if [ "$RC" -eq 0 ] && [ "$(jq -r .need_check.result "$T/rc-r7.out")" = unchecked ] \
    && jq -e '.need_check.words | startswith("nothing re-checks this need")' "$T/rc-r7.out" >/dev/null \
    && [ "$(need_of "$T/rc-p7.out" "$QT" | jq -r '.check')" = null ]; then
    pass "a need no check covers is prompted and listed as one nothing re-checks"
else
    fail "unchecked need: $OUT; render $RC: $(cat "$T/rc-r7.out" "$T/rc-r7.err")"
fi

fi

finish
