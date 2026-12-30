#!/usr/bin/env bash
# open-questions_test.sh -- execute-open.sh looks for the open questions of a
# run and its steps before it replaces a run at done_blocked, and before
# --retire-stalled retires a batch. Real koto, real step sessions.
#
# execute-open.sh runs from a plugin tree whose scripts are the branch's and
# whose two templates are stand-ins: execute.md has one state before the batch
# (so a batch can be rewound and given its tasks again), the batch, and
# done_blocked, which a batch reaches once $T/end exists; the coordinated one
# has a state that goes to done_blocked when told to. Steps run a small child
# template. A koto on PATH fails one chosen read when a case asks for it and
# hands every other call to the real one.
#
# A blocked run, each case on its own run:
#   who asks, whom        the run or a step, to the owner or to a session above
#                         the run: waiting=, session=, exit 3, stderr naming
#                         who raised it and whom it waits on, and nothing
#                         changed. Withdrawn or settled, the run is replaced.
#                         One that waits on the run or a step of it is named
#                         with the command that withdraws it, and no other is
#   where it stands       koto status failing, empty or no status:
#                         failed=waiting, exit 70, nothing changed. The same
#                         for a copy koto can't take for the session's own
#   held elsewhere        a session only another directory holds: a new run
#                         opens here, and stderr says how to read the other
#   several               every open question gets a waiting= line, once each
#   none                  the run is replaced
#   a rewound batch       a question of the step's first session, which the
#                         rewound batch no longer lists, stops it too
#   a failed read         of a step, or of the list of steps, and an empty
#                         answer: failed=waiting, exit 70, naming the part
#   an incomplete read    a step's damaged decision, and a step whose header
#                         is damaged: the same, naming the step. Another run's
#                         damaged session stops nothing
#   a coordinated plan    a question by the run and one by a dispatched step
#                         stop it, a damaged decision is an incomplete read,
#                         and with none open it is replaced. A session below
#                         a dispatched step is looked at too
#   an incomplete list    a step's damaged link, or no record of what the run
#   of its steps          dispatched: the steps are found by name and their
#                         questions stop it, each withdraw command on the
#                         condition that the session is a step of this plan. A
#                         removed step with nothing open stops nothing
#   the other failures    done_error and unit_ended stop as done_blocked does
# A stalled batch given --retire-stalled:
#   to a session above    exit 3, waiting= for each and not for the owner's, the
#   or an anchor          batch live and every question open; closed, the
#                         batch retires and carries the owner's
#   by the batch itself   to a session above: stops it as a step's does
#   to the batch itself,  the question is named on stderr and the batch is
#   or another step       retired
#   to the owner, by a    failed=retire, exit 70, naming who raised it: it
#   session below a step  can't be carried
#   with a session below  koto refuses the replace; once that session ended,
#   a step still running  the next open replaces the batch and carries the
#                         owner's question
#   passed up             a question to the batch, passed up to a session
#                         above, stops it
#   failed, incomplete    failed=retire, exit 70, naming the step, the batch
#                         live and the question open; the owner's is carried
#                         once the read works
#
# Usage: bash skills/execute/scripts/open-questions_test.sh
#   shirabe from SHIRABE_BIN, else the tree's target/release/shirabe, else
#   PATH. koto and jq on PATH.
#
# Exit codes: 0 all pass, 87 koto or jq is absent and no case ran, 1 a case
# failed, or no shirabe with `question withdraw`.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd -P)

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "open-questions_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has_line() { # has_line <label> <line> <text>
    if grep -qxF -- "$2" <<<"$3"; then pass "$1"; else fail "$1: no line [$2] in [$3]"; fi
}
says() { # says <label> <words> <text>
    case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] is not in [$3]" ;; esac
}

for tool in koto jq; do
    command -v "$tool" > /dev/null || suite_skip "$tool is not on PATH -- no case ran"
done
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
    SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then
    SHIRABE="$REPO/target/release/shirabe"
else
    SHIRABE=$(command -v shirabe)
fi
case "$SHIRABE" in /*) ;; *) SHIRABE="" ;; esac
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question withdraw --help > /dev/null; then
    fail "no shirabe with \`question withdraw\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release -p shirabe)"
    finish
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/open-questions-test.XXXXXX") || { fail "mktemp failed"; finish; }
ktg_on_exit 'cd / && rm -rf "$T"'
export SHIRABE_STATE_DIR="$T/state"

# koto, failing one read. $T/broken holds `<how> <what>`: how is `fail` (exit
# 1), `empty` (no output, exit 0), `junk` (JSON that is no answer, exit 0),
# `part` (an answer with a part missing, exit 0), `lacks` (something other
# than the session not found, exit 2), `away` (another directory alone holds
# the session, exit 2) or `foreign` (koto can't take the copy for the
# session's own, exit 2), and what is the session whose open
# questions are asked for, `list` for the list of sessions, `sent` for the
# sessions a run dispatched, `owners` for all of the owner's open questions, or
# `status` for where a session stands.
mkdir -p "$T/bin"
ln -s "$SHIRABE" "$T/bin/shirabe"
REAL_KOTO=$(command -v koto)
: > "$T/broken"
cat > "$T/bin/koto" <<EOF
#!/usr/bin/env bash
if [ -s "$T/broken" ]; then
    read -r how what < "$T/broken"
    hit=0
    if [ "\$what" = list ]; then
        [ "\${1:-} \$#" = "workflows 1" ] && hit=1
    elif [ "\$what" = sent ]; then
        [ "\${1:-} \${2:-}" = "session reports" ] && hit=1
    elif [ "\$what" = status ]; then
        [ "\${1:-}" = status ] && hit=1
    elif [ "\$what" = owners ]; then
        case "\$*" in *" --at "*) ;; "decisions open"*) hit=1 ;; esac
    elif [ "\${1:-} \${2:-}" = "decisions open" ]; then
        for a in "\$@"; do [ "\$a" = "\$what" ] && hit=1; done
    fi
    if [ "\$hit" -eq 1 ]; then
        [ "\$how" = empty ] && exit 0
        [ "\$how" = junk ] && { echo '[]'; exit 0; }
        [ "\$how" = part ] && { echo '{"current_state":"done_blocked","questions":[]}'; exit 0; }
        unlocated='{"command":"status","code":"session_unlocated","locations":["0123456789abcdef"],"session":"'"\${2:-}"'"'
        [ "\$how" = away ] && { echo "\$unlocated"',"reason":"no_local_copy","error":"session_unlocated: no copy on this host"}'; exit 2; }
        [ "\$how" = foreign ] && { echo "\$unlocated"',"reason":"recorded_copy_mismatch","error":"session_unlocated: not no_local_copy"}'; exit 2; }
        [ "\$how" = lacks ] && { echo '{"command":"status","error":"template not found"}'; exit 2; }
        echo "koto: the test fails this read" >&2
        exit 1
    fi
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/bin/koto"
export PATH="$T/bin:$PATH"

# --- the plugin tree -------------------------------------------------------------

P="$T/plugin"
TPL="$P/skills/execute/koto-templates"
mkdir -p "$TPL"
ln -s "$REPO/skills/execute/scripts" "$P/skills/execute/scripts"
ln -s "$REPO/scripts" "$P/scripts"
export CLAUDE_PLUGIN_ROOT="$P"
VARIABLES='variables:
  PLAN_DOC:
    required: false
  PLAN_SLUG:
    required: false
  PLUGIN_ROOT:
    required: false
  MERGE:
    required: false
    rebind: true
  PAUSE_BEFORE_FINALIZE:
    required: false
    rebind: true'
cat > "$TPL/execute.md" <<EOF
---
name: execute
version: "1.0"
initial_state: before
$VARIABLES
states:
  before:
    accepts:
      ready:
        type: enum
        values: ["yes"]
        required: true
    transitions:
      - target: spawn_and_await
        when:
          ready: "yes"
  spawn_and_await:
    gates:
      other:
        type: command
        command: 'if [ -e "$T/unit" ]; then exit 1; fi; exit 0'
      batch_done:
        type: children-complete
      ended:
        type: command
        command: 'if [ -e "$T/end" ]; then exit 1; fi; exit 2'
    accepts:
      tasks:
        type: tasks
        required: true
    materialize_children:
      from_field: tasks
      failure_policy: skip_dependents
      default_template: child.md
    transitions:
      - target: pr_finalization
        when:
          gates.batch_done.all_complete: true
          gates.ended.exit_code: 0
      - target: unit_ended
        when:
          gates.ended.exit_code: 1
          gates.other.exit_code: 1
        context_assignments:
          failure_reason: ended
      - target: done_blocked
        when:
          gates.ended.exit_code: 1
          gates.other.exit_code: 0
        context_assignments:
          failure_reason: blocked
  pr_finalization:
    terminal: true
  done_blocked:
    terminal: true
    failure: true
  unit_ended:
    terminal: true
    failure: true
---

## before

Before the batch.

## spawn_and_await

The batch.

## pr_finalization

The end.

## done_blocked

Blocked.

## unit_ended

Ended.
EOF
cat > "$TPL/execute-coordinated.md" <<EOF
---
name: execute-coordinated
version: "1.0"
initial_state: coord_setup
$VARIABLES
  STORE:
    required: false
    rebind: true
  COORDINATION_PR:
    required: false
    rebind: true
  FOLLOW_UP:
    required: false
    rebind: true
  FOLLOW_UP_REMOVE:
    required: false
    rebind: true
  ADOPT_RUN:
    required: false
    rebind: true
states:
  coord_setup:
    accepts:
      r:
        type: enum
        values: [bad, error]
        required: true
    transitions:
      - target: done_error
        when:
          r: error
        context_assignments:
          failure_reason: error
      - target: done_blocked
        when:
          r: bad
        context_assignments:
          failure_reason: blocked
  done_blocked:
    terminal: true
    failure: true
  done_error:
    terminal: true
    failure: true
---

## coord_setup

The run.

## done_error

An error.

## done_blocked

Blocked.
EOF
cat > "$TPL/child.md" <<'EOF'
---
name: child
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      r:
        type: enum
        values: [ok, bad]
        required: true
    transitions:
      - target: done
        when:
          r: ok
      - target: done_blocked
        when:
          r: bad
        context_assignments:
          failure_reason: blocked
  done:
    terminal: true
  done_blocked:
    terminal: true
    failure: true
  skipped_due_to_dep_failure:
    terminal: true
    failure: true
    skipped_marker: true
---

## work

The step.

## done

Done.

## done_blocked

Blocked.

## skipped_due_to_dep_failure

Skipped.
EOF

FIXREPO="$T/repo"
mkdir -p "$FIXREPO/docs/plans"
(cd "$FIXREPO" && git init -q . && git config user.email t@example.com && git config user.name t \
    && git commit -q --allow-empty -m init) > /dev/null 2>&1
# koto binds each session to the directory it was opened from.
cd "$FIXREPO" || { fail "cd $FIXREPO"; finish; }

# --- helpers ----------------------------------------------------------------------

plan() { # plan <slug> [<execution mode>]
    printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: %s\n---\n\n# PLAN: %s\n' "${2:-single-pr}" "$1" \
        > "docs/plans/PLAN-$1.md"
}
# open <slug> [<flag>...]: execute-open.sh on the plan; OUT, ERR, RC.
open() {
    local d slug="$1"
    shift
    d=$(bash "$REPO/scripts/koto-open.sh" --alloc-dir) || { fail "koto-open.sh --alloc-dir"; return 1; }
    jq -cn '$ARGS.positional' --args -- "docs/plans/PLAN-$slug.md" "$@" > "$d/tokens.json"
    OUT=$(bash "$P/skills/execute/scripts/execute-open.sh" "$d/tokens.json" 2> "$T/open.err")
    RC=$?
    ERR=$(cat "$T/open.err")
}
submit() {
    printf '%s\n' "$2" > "$T/ev.json"
    koto next "$1" --no-cleanup --with-data "@$T/ev.json" > "$T/tick.out" 2>&1 \
        || fail "koto next $1 with $2: $(cat "$T/tick.out")"
}
tick() { koto next "$1" --no-cleanup > "$T/tick.out" 2>&1 || true; }
state() { koto status "$1" 2> /dev/null | jq -r '.current_state // empty'; }
question_open() { koto decisions history -- "$1" 2> /dev/null | jq -r '.open'; }
# ask <session> <recipient> <label>: an undecided attempt and a question
# raised in <session>; its identity in $Q.
ask() {
    jq -n --arg label "$3" '{
        context: "The build cache is lost on every runner restart, so each run fills it again.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: "Which store should the build cache use?",
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run.", next: "I move the cache to a file today."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up.", next: "I set up the server and move the cache to it."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: ["the step that needs the store"],
        label: $label
    }' > "$T/q.json"
    Q=""
    "$SHIRABE" question attempt --in "$1" --what "$3" --result undecided > "$T/att.out" 2>&1 \
        || { fail "attempt in $1: $(cat "$T/att.out")"; return 1; }
    "$SHIRABE" question raise --in "$1" --content "$T/q.json" --attempt "$(jq -r '.id' "$T/att.out")" --to "$2" \
        > "$T/raise.out" 2>&1 || { fail "raise in $1 to $2: $(cat "$T/raise.out")"; return 1; }
    Q=$(jq -r '.identity // empty' "$T/raise.out")
}
withdraw() { # withdraw <session> <identity>
    "$SHIRABE" question withdraw "$2" --in "$1" --reason 'no longer needed' > "$T/withdraw.out" 2>&1 \
        || fail "withdraw $2: $(cat "$T/withdraw.out")"
}
readdress() { # readdress <raiser> <identity> <in> <recipient>
    koto decisions readdress "$1" "${2##*/}" --in "$3" --to "$4" --by session > "$T/readdress.out" 2>&1 \
        || fail "readdress $2 to $4: $(cat "$T/readdress.out")"
}
# file_of <session> <part of the path>: the session's first file of that kind.
file_of() { find "$HOME" -path "*/$1/*" -path "*$2*" -type f | sort | sed -n 1p; }

# batch <slug>: execute-<slug> with steps a and b; a ended blocked, b done.
batch() {
    plan "$1"
    open "$1"
    has_line "$1: opens" "opened=new" "$OUT"
    submit "execute-$1" '{"ready":"yes"}'
    submit "execute-$1" '{"tasks":[{"name":"a","waits_on":[]},{"name":"b","waits_on":[]}]}'
}
# rest <slug>: both steps ended, the batch stalled.
rest() {
    submit "execute-$1.a" '{"r":"bad"}'
    submit "execute-$1.b" '{"r":"ok"}'
    tick "execute-$1"
}
# block <slug>: the batch at done_blocked.
block() {
    : > "$T/end"
    tick "execute-$1"
    rm -f "$T/end"
    [ "$(state "execute-$1")" = done_blocked ] || fail "$1: the run is not at done_blocked: $(cat "$T/tick.out")"
}

# everything: every session, where it stands and whether it is pinned.
everything() {
    koto session list --state | jq -S 'sort_by(.id)'
    koto workflows 2> /dev/null | jq -S 'sort_by(.name)'
    ls "$SHIRABE_STATE_DIR/execute-carry"
}
# unchanged <label> <what everything printed before> <identity>...
unchanged() {
    local label="$1" before="$2" q
    shift 2
    if [ "$before" = "$(everything)" ]; then
        pass "$label: no session was replaced, pinned, cancelled or started"
    else
        fail "$label: the sessions changed: [$before] to [$(everything)]"
    fi
    for q in "$@"; do eq "$label: the question is still open" true "$(question_open "$q")"; done
}
# stopped <label> <slug> <identity>...: the last open stopped on exactly these.
stopped() {
    local label="$1" want="" q
    local slug="$2"
    shift 2
    if [ "$RC" -ne 3 ]; then
        fail "$label: The question stays open, and its answer goes to a run that has been replaced: exit $RC, [$OUT] [$ERR]"
        return
    fi
    for q in "$@"; do want="$want$(printf 'waiting=%s' "$q")
"; done
    eq "$label: exit 3 with a waiting= line for each, then session=" \
        "$(printf '%s' "$want" | sort)
session=execute-$slug" "$(printf '%s\n' "$OUT" | grep '^waiting=' | sort)
$(printf '%s\n' "$OUT" | grep -v '^waiting=')"
    says "$label: stderr says what goes on once they are closed" \
        "execute-$slug was left as it is; ${GOES_ON:-/execute} goes on once each question above is answered or withdrawn" "$ERR"
}
replaced() { # replaced <label>
    eq "$1: exit 0" 0 "$RC"
    has_line "$1: the run is replaced" "opened=replaced" "$OUT"
}

koto init boss --template "$TPL/child.md" > "$T/boss.out" 2>&1 || { fail "init boss: $(cat "$T/boss.out")"; finish; }

# --- a blocked run: who asks, and whom ----------------------------------------------

n=0
for c in "run person:owner" "run session:boss" "step person:owner" "step session:boss" \
    "step session:execute-ask5" "step session:execute-ask6.b" "run session:execute-ask7.a"; do
    n=$((n + 1))
    s="ask$n"
    batch "$s"
    raiser="execute-$s"
    [ "${c%% *}" = run ] || raiser="execute-$s.a"
    label="a question by the ${c%% *} to ${c#* }"
    ask "$raiser" "${c#* }" "store" || continue
    rest "$s"
    block "$s"
    before=$(everything)
    open "$s"
    stopped "$label" "$s" "$Q"
    says "$label: stderr says who raised it and whom it waits on" "$raiser raised $Q, waiting on ${c#* }" "$ERR"
    unchanged "$label" "$before" "$Q"
    how="shirabe question withdraw $Q --in $raiser --reason "
    if [ "$n" -gt 4 ]; then
        says "$label: stderr names the command that withdraws it" "$how" "$ERR"
    else
        case "$ERR" in *"question withdraw"*) fail "$label: stderr says how to withdraw it: [$ERR]" ;; *) pass "$label: stderr names no command to withdraw it" ;; esac
        says "$label: stderr says it has to be answered" "$Q has to be answered" "$ERR"
    fi
    if [ "$n" -eq 4 ]; then
        "$SHIRABE" question settle "$Q" --in boss --chosen SQLite --reason 'one file' > "$T/settle.out" 2>&1 \
            || fail "settle $Q: $(cat "$T/settle.out")"
    else
        withdraw "$raiser" "$Q"
    fi
    open "$s"
    replaced "$label, closed"
done

# --- several, then none ------------------------------------------------------------

batch many
ask execute-many person:owner "one"; Q1=$Q
ask execute-many.a session:boss "two"; Q2=$Q
ask execute-many.b session:execute-many "three"; Q3=$Q
rest many
block many
open many
stopped "several questions" many "$Q1" "$Q2" "$Q3"

batch none
rest none
block none
open none
replaced "no question"
case "$OUT" in *waiting=*) fail "no question: a waiting= line: [$OUT]" ;; *) pass "no question: no waiting= line" ;; esac

# --- a rewound batch -----------------------------------------------------------------

batch back
ask execute-back.a session:boss "first round"
rest back
koto rewind execute-back > "$T/rewind.out" 2>&1 || fail "rewind: $(cat "$T/rewind.out")"
submit execute-back '{"ready":"yes"}'
submit execute-back '{"tasks":[{"name":"a","waits_on":[]}]}'
tick execute-back
NEW_A=$(koto workflows --children execute-back 2> /dev/null | jq -r 'first(.[] | select(.task_name == "a") | .name) // empty')
if [ "$NEW_A" != execute-back.a ] && [ -n "$NEW_A" ]; then
    pass "a rewound batch: the batch lists another session for step a"
else
    fail "a rewound batch: step a's session is [$NEW_A]"
fi
submit "$NEW_A" '{"r":"ok"}'
block back
before=$(everything)
open back
stopped "a rewound batch" back "$Q"
says "a rewound batch: stderr names the step's first session" "execute-back.a raised $Q" "$ERR"
unchanged "a rewound batch" "$before" "$Q"

# --- reads that fail or are incomplete -------------------------------------------------

# unread <label> <kind> <part>: the last open stopped on a read.
unread() {
    eq "$1: exit 70" 70 "$RC"
    eq "$1: failed=$2, and nothing else on stdout" "failed=$2" "$OUT"
    says "$1: stderr names $3" "$3" "$ERR"
}

batch lost
ask execute-lost.a session:boss "lost"
rest lost
block lost
before=$(everything)
for how in fail empty junk part lacks foreign; do
    echo "$how status" > "$T/broken"
    open lost
    : > "$T/broken"
    unread "where the run stands, $how" waiting execute-lost
    unchanged "where the run stands, $how" "$before" "$Q"
done

plan away
echo "away status" > "$T/broken"
open away
: > "$T/broken"
eq "held by another directory only: exit 0" 0 "$RC"
has_line "held by another directory only: a new run opens here" "opened=new" "$OUT"
case "$OUT" in *failed=*) fail "held by another directory only: [$OUT]" ;; *) pass "held by another directory only: no failed= line" ;; esac
says "held by another directory only: stderr says so" "another directory holds a run named execute-away" "$ERR"
says "held by another directory only: stderr says how to read it" \
    "koto --workspace <the directory execute-away was started in> status execute-away" "$ERR"
eq "held by another directory only: the new run stands at its start" before "$(state execute-away)"

batch cut
ask execute-cut.a session:boss "unread"
rest cut
block cut
before=$(everything)
for how in fail empty junk; do
    echo "$how execute-cut.a" > "$T/broken"
    open cut
    unread "a step's read ($how)" waiting execute-cut.a
    echo "$how execute-cut" > "$T/broken"
    open cut
    unread "the run's read ($how)" waiting execute-cut
    echo "$how list" > "$T/broken"
    open cut
    unread "the list of steps ($how)" waiting "steps of execute-cut"
    echo "$how sent" > "$T/broken"
    open cut
    unread "the list of dispatched sessions ($how)" waiting "dispatched from execute-cut"
done
: > "$T/broken"
unchanged "a failed read" "$before" "$Q"
F=$(file_of execute-cut.a decisions)
if [ -n "$F" ]; then cp "$F" "$T/kept"; printf 'xx' > "$F"; else fail "no decision file for execute-cut.a"; fi
open cut
unread "a damaged decision" waiting execute-cut.a
cp "$T/kept" "$F"
unchanged "a damaged decision" "$before" "$Q"

batch head
ask execute-head.a session:boss "lost header"
rest head
block head
F=$(find "$HOME" -path '*/execute-head.a/*' -name '*.jsonl' -type f | head -n 1)
if [ -n "$F" ]; then cp "$F" "$T/kept"; printf 'junk' > "$F"; else fail "no log for execute-head.a"; fi
before=$(everything 2> /dev/null)
open head
unread "a damaged header" waiting execute-head.a
eq "a damaged header: nothing changed" "$before" "$(everything 2> /dev/null)"

# The damage stays, as another run's, while a run with no question opens.
batch other
rest other
block other
open other
replaced "another run's damaged session"
[ -n "$F" ] && cp "$T/kept" "$F"

# --- a coordinated plan ------------------------------------------------------------------

coordinated() { # coordinated <slug>: the run and one dispatched step, live
    plan "$1" coordinated
    open "$1"
    has_line "coordinated $1: opens" "opened=new" "$OUT"
    koto init "work-on-$1-n1-1" --template "$TPL/child.md" --dispatched-by "execute-$1" > "$T/init.out" 2>&1 \
        || fail "init work-on-$1-n1-1: $(cat "$T/init.out")"
}
coordinated co
ask execute-co person:owner "run"; Q1=$Q
ask work-on-co-n1-1 session:boss "step"; Q2=$Q
submit work-on-co-n1-1 '{"r":"bad"}'
submit execute-co '{"r":"bad"}'
before=$(everything)
open co
stopped "coordinated, run and step" co "$Q1" "$Q2"
says "coordinated: stderr names the step" "work-on-co-n1-1 raised $Q2, waiting on session:boss" "$ERR"
unchanged "coordinated, run and step" "$before" "$Q1" "$Q2"
withdraw execute-co "$Q1"
open co
stopped "coordinated, a step alone" co "$Q2"
koto init below --template "$TPL/child.md" --parent work-on-co-n1-1 > "$T/init.out" 2>&1 || fail "init below: $(cat "$T/init.out")"
ask below session:boss "below a step"; Q3=$Q
open co
stopped "coordinated, a session below a step" co "$Q2" "$Q3"
withdraw below "$Q3"
ask execute-co session:work-on-co-n1-1 "to a step"; Q3=$Q
open co
stopped "coordinated, a question to a step" co "$Q2" "$Q3"
says "coordinated, a question to a step: stderr names the command that withdraws it" "shirabe question withdraw $Q3 --in execute-co --reason " "$ERR"
withdraw execute-co "$Q3"
F=$(file_of work-on-co-n1-1 decisions)
if [ -n "$F" ]; then cp "$F" "$T/kept"; printf 'xx' > "$F"; else fail "no decision file for work-on-co-n1-1"; fi
open co
unread "coordinated, a damaged decision" waiting work-on-co-n1-1
cp "$T/kept" "$F"
F=$(find "$HOME" -path '*/work-on-co-n1-1/*' -name '*.jsonl' -type f | head -n 1)
if [ -n "$F" ]; then cp "$F" "$T/kept"; printf 'junk' > "$F"; else fail "no log for work-on-co-n1-1"; fi
open co
unread "coordinated, a damaged header" waiting work-on-co-n1-1
cp "$T/kept" "$F"
withdraw work-on-co-n1-1 "$Q2"
open co
replaced "coordinated, all closed"

# koto's list of what a run dispatched can lack a step and say so with exit 0:
# a step whose link can't be read, or a run with no such record at all. A
# question below that step still stops the open.
partial() { # partial <slug> <label>: the stop, with the damage done
    before=$(everything)
    open "$1"
    stopped "$2" "$1" "$Q"
    says "$2: stderr says it went by names" "their names start with work-on-$1-: work-on-$1-n1-1" "$ERR"
    unchanged "$2" "$before" "$Q"
}
incomplete() { # incomplete <slug> [<session>]: ended, with a question below its step, to <session>
    coordinated "$1"
    koto init "under-$1" --template "$TPL/child.md" --parent "work-on-$1-n1-1" > "$T/init.out" 2>&1 || fail "init under-$1: $(cat "$T/init.out")"
    ask "under-$1" "session:${2:-boss}" "below a step"
    submit "work-on-$1-n1-1" '{"r":"bad"}'
    submit "execute-$1" '{"r":"bad"}'
}
incomplete link
F=$(file_of work-on-link-n1-1 links/dispatched-by/execute-link)
if [ -n "$F" ]; then printf 'junk' > "$F"; else fail "no link file for work-on-link-n1-1"; fi
eq "a damaged link: koto's list isn't complete" false "$(koto session reports execute-link --json | jq '.complete')"
partial link "a damaged link"
echo "fail work-on-link-n1-1" > "$T/broken"
open link
: > "$T/broken"
unread "a damaged link and a failed read of that step" waiting work-on-link-n1-1
withdraw under-link "$Q"
open link
replaced "a damaged link, all closed"

# Both ends of such a question may belong to a plan still running, so its
# withdraw command depends on whose session it is.
for to in work-on-mine-n1-1 execute-ours; do
    s=${to#work-on-}
    s=${s#execute-}
    s=${s%-n1-1}
    incomplete "$s" "$to"
    F=$(file_of "work-on-$s-n1-1" "links/dispatched-by/execute-$s")
    if [ -n "$F" ]; then printf 'junk' > "$F"; else fail "no link file for work-on-$s-n1-1"; fi
    # The one it waits on is named, unless that is the run itself.
    whose=$to
    [ "$to" != "execute-$s" ] || whose=under-$s
    partial "$s" "found by name, a question to $to"
    says "found by name, a question to $to: that comes first, then the condition, then the command" \
        "$Q comes from or waits on $whose, which was found by its name only; only if that is a step of this plan, withdraw it with: shirabe question withdraw $Q --in under-$s --reason " "$ERR"
    eq "found by name, a question to $to: nothing says it waits inside an ended run" 0 "$(grep -c 'inside a run that has ended' <<<"$ERR")"
done

incomplete area
F=$(file_of execute-area dispatched/)
if [ -n "$F" ]; then rm -rf "$(dirname "$F")"; else fail "no dispatched record for execute-area"; fi
eq "no record of dispatches: koto says so" predates_record "$(koto session reports execute-area --json | jq -r '.state')"
partial area "no record of dispatches"

coordinated gone
submit work-on-gone-n1-1 '{"r":"bad"}'
submit execute-gone '{"r":"bad"}'
koto session cleanup work-on-gone-n1-1 > "$T/cleanup.out" 2>&1 || fail "cleanup: $(cat "$T/cleanup.out")"
eq "a removed step: koto's list isn't complete" false "$(koto session reports execute-gone --json | jq '.complete')"
open gone
replaced "a removed step with nothing open"

coordinated err
ask work-on-err-n1-1 session:boss "step"
submit execute-err '{"r":"error"}'
eq "a run at done_error: the state" done_error "$(state execute-err)"
before=$(everything)
open err
stopped "a run at done_error" err "$Q"
unchanged "a run at done_error" "$before" "$Q"

batch unit
ask execute-unit.a session:boss "step"
rest unit
: > "$T/unit"
: > "$T/end"
tick execute-unit
rm -f "$T/end" "$T/unit"
eq "a run at unit_ended: the state" unit_ended "$(state execute-unit)"
before=$(everything)
open unit
stopped "a run at unit_ended" unit "$Q"
unchanged "a run at unit_ended" "$before" "$Q"

# --- --retire-stalled --------------------------------------------------------------------

# What a stop below says goes on once the questions are closed.
GOES_ON="/execute with --retire-stalled"

batch up
ask execute-up.a session:boss "above"; Q1=$Q
ask execute-up.a person:owner "owner"; Q2=$Q
ANCHOR=$(koto session anchor open --harness-session=lead --source=startup 2> /dev/null | sed -n 's/^anchor=//p')
ask execute-up.b "anchor:$ANCHOR" "an anchor"; Q3=$Q
rest up
before=$(everything)
open up --retire-stalled
stopped "retiring, a question to a session above" up "$Q1" "$Q3"
says "retiring: stderr says who raised it and whom it waits on" "execute-up.a raised $Q1, waiting on session:boss" "$ERR"
unchanged "retiring, a question to a session above" "$before" "$Q1" "$Q2" "$Q3"
eq "retiring, a question to a session above: the batch is still live" spawn_and_await "$(state execute-up)"
withdraw execute-up.a "$Q1"
open up --retire-stalled
stopped "retiring, a question to an anchor" up "$Q3"
withdraw execute-up.b "$Q3"
open up --retire-stalled
replaced "retiring, that question closed"
has_line "retiring, that question closed: the owner's is carried" "carried_questions=1" "$OUT"

batch self
ask execute-self session:boss "the batch asks"
rest self
before=$(everything)
open self --retire-stalled
stopped "retiring, a question by the batch itself" self "$Q"
says "retiring, a question by the batch itself: stderr names the batch" "execute-self raised $Q, waiting on session:boss" "$ERR"
unchanged "retiring, a question by the batch itself" "$before" "$Q"
eq "retiring, a question by the batch itself: the batch is still live" spawn_and_await "$(state execute-self)"
withdraw execute-self "$Q"
open self --retire-stalled
replaced "retiring, the batch's own question closed"

for to in execute-in1 execute-in2.b; do
    s=${to#execute-}
    s=${s%.b}
    batch "$s"
    ask "execute-$s.a" "session:$to" "inside"
    rest "$s"
    open "$s" --retire-stalled
    replaced "retiring, a question to $to"
    has_line "retiring, a question to $to: the batch is retired" "retired=execute-$s" "$OUT"
    says "retiring, a question to $to: stderr names it" "execute-$s.a raised $Q, waiting on session:$to" "$ERR"
done

batch deep
ask execute-deep.a person:owner "the owner, by a step"
koto init under-deep --template "$TPL/child.md" --parent execute-deep.a > "$T/init.out" 2>&1 || fail "init under-deep: $(cat "$T/init.out")"
ask under-deep person:owner "the owner, below a step"
rest deep
before=$(everything)
open deep --retire-stalled
unread "retiring, the owner's question below a step" retire "$Q is open to the owner and was raised by under-deep"
says "retiring, the owner's question below a step: stderr says what to do" "Once it is answered or withdrawn, run --retire-stalled again" "$ERR"
unchanged "retiring, the owner's question below a step" "$before" "$Q"
withdraw under-deep "$Q"
# That session still runs, so koto doesn't move the batch aside. The batch is
# retired by then, and the next open replaces it and carries the question.
open deep --retire-stalled
eq "retiring, a session below a step still running: exit 75" 75 "$RC"
has_line "retiring, a session below a step still running: koto refuses the replace" "refused=replace_held_live" "$OUT"
submit under-deep '{"r":"bad"}'
open deep
replaced "retiring, that session ended"
has_line "retiring, that session ended: the owner's question is carried" "carried_questions=1" "$OUT"

batch pass
ask execute-pass.a session:execute-pass "passed up"
rest pass
koto session link execute-pass --dispatched-by boss > "$T/link.out" 2>&1 || fail "link: $(cat "$T/link.out")"
readdress execute-pass.a "$Q" execute-pass session:boss
before=$(everything)
open pass --retire-stalled
stopped "retiring, passed up" pass "$Q"
says "retiring, passed up: stderr says whom it waits on now" "execute-pass.a raised $Q, waiting on session:boss" "$ERR"
unchanged "retiring, passed up" "$before" "$Q"

batch blind
ask execute-blind.a person:owner "blind"
rest blind
before=$(everything)
echo "fail execute-blind.a" > "$T/broken"
open blind --retire-stalled
: > "$T/broken"
unread "retiring, a failed read" retire execute-blind.a
says "retiring, a failed read: stderr says nothing was changed" "othing was changed" "$ERR"
unchanged "retiring, a failed read" "$before" "$Q"
echo "part owners" > "$T/broken"
open blind --retire-stalled
: > "$T/broken"
unread "retiring, the owner's list lacks it" retire "$Q"
unchanged "retiring, the owner's list lacks it" "$before" "$Q"
F=$(file_of execute-blind.a decisions)
if [ -n "$F" ]; then cp "$F" "$T/kept"; printf 'xx' > "$F"; else fail "no decision file for execute-blind.a"; fi
open blind --retire-stalled
unread "retiring, an incomplete read" retire execute-blind.a
cp "$T/kept" "$F"
unchanged "retiring, an incomplete read" "$before" "$Q"
open blind --retire-stalled
replaced "retiring, only the owner's"
has_line "retiring, only the owner's: it is carried" "carried_questions=1" "$OUT"

finish
