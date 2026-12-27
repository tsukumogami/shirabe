#!/usr/bin/env bash
# step-group_test.sh -- step-group.sh against real git and a real koto store.
# Part of the execute skill
#
# Each case builds a repository on a shared branch and a parent session whose
# children koto materializes from a task list, as /execute's spawn_and_await
# does, with a two-state stand-in for work-on.md. The three work-on scripts the
# re-checks call (review-level.sh, run-verification.sh, check-verification.sh)
# are stubs that log each call with the directory it ran in and answer from
# files, so a case sets the floor, a level and a verdict.
#
# It asserts:
#
#   limit      an empty value is 2, 1 to 6 are themselves, anything else is
#              refused;
#   next       steps 2 and 3, which wait only on step 1, form one group once
#              step 1 is terminal and before either has finished, and step 4,
#              which waits on step 2, is not in it; with three ready steps and
#              a limit of 2 the group has two, and with a limit of 1 it is one
#              step in the checkout with nothing recorded; a group with a step
#              still to land comes back as open, so step 4 does not start
#              while step 2 has finished but not landed, and does once it has;
#   event      through a stand-in emit-event.sh: each child sends one
#              session_opened with unit.mode=plan_backed when next first
#              hands it out, after its record is written; a second next, a
#              resumed run, an open group and a retried step send none; a
#              record that can't be read or written sends none, and the next
#              call sends it; a time that can't be read sends none either,
#              and date's error still shows; a koto that ends without reading
#              its input puts nothing else on stderr, SIGPIPE ignored
#              included; two calls at once send one between them, a lock
#              a dead call left is replaced, and a call that can't have the
#              lock sends none; and in every
#              case, a helper that is missing, fails, prints or hangs
#              included, next prints and exits as it did;
#   cut        makes the worktree and step branch at the shared head, binds
#              the child there (a tick from the checkout is refused, one from
#              the worktree runs), finds both again on a second call, and
#              refuses a step outside the group and a bad step id or branch
#              before anything is written;
#   land       refuses a step whose earlier sibling has not been rebased
#              (wait), rebases in PLAN order with the shared branch untouched
#              until check, and with no shared file runs no re-check;
#   check      fast-forwards the shared branch to the rebased tip in PLAN
#              order after one facts call, removes the worktrees, and binds
#              the children back; a combined floor above every step's level
#              answers round and moves nothing;
#   conflict   a conflicting rebase is aborted and the step held while the
#              other step lands; the held step keeps the gate closed and a
#              step that waits on it out of the next group, which the step
#              that waits on the landed one does join; a held step is still
#              landed, alone, after a later worktrees group was picked, and
#              keeps its group open while its fix round runs; the owner's own rebase
#              then answers round, and the step lands only once a fix round
#              at done brought its head in after the round's base;
#   re-check   a rebase that brought in a change to one of the step's files
#              runs facts and check --ledger and starts verification, all in
#              the step's worktree against the step's child; a pending verdict
#              is verifying, a pass is staged, a held level or a failed
#              verdict is round, and a child that deferred verification runs
#              the level check alone; a re-check that failed before it
#              started is run in full by the next land, never skipped;
#   contract   the two work-on records the script reads still carry the
#              fields it reads (fix_rounds.jsonl's session and base,
#              review_facts.json's floor);
#   stopped    a child at another terminal than done is recorded as stopped
#              and lands nothing;
#   renamed    a run rewound out of its batch state and given the same tasks
#              again, whose second children koto 0.59.0 and later name
#              <session>.<step>-2: next, cut, land, check and the binding back
#              all act on the child koto lists for the step, with a step
#              called step-2-2 in the same plan; an older koto uses the plain
#              names again, and the same cases hold it to those;
#   unlisted   a due step koto lists no child for is reported by next, with
#              the tick that starts it, and refused by cut and land before
#              they write anything; when a finished child of an earlier run
#              holds the step's name, next follows the child koto starts under
#              another name, reports the step for as long as koto 0.59.x
#              leaves it out, and keeps the steps behind it waiting for it;
#   usage      an unknown subcommand and a bad session name exit 64; land
#              refuses a step whose child is still running, and check waits
#              on a step that is still verifying;
#   landed     passes with no record and once every cut step has landed, and
#              fails naming the steps that have not;
#   the gate   spawn_and_await as execute.md ships it, its block taken from
#              the template at run time with only the child template swapped:
#              with every child at done it goes to pr_finalization when no
#              step was cut, holds on steps_landed while a cut step has not
#              landed and goes on once it has, and a failed child still
#              routes to escalate whatever the record says.
#
# Usage: step-group_test.sh
# Exit codes: 0 all pass, 1 a failure

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
SG="$SCRIPT_DIR/step-group.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in koto git jq; do
    command -v "$tool" >/dev/null || { echo "FAIL: $tool is not on PATH"; exit 1; }
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/step-group-test.XXXXXX") || exit 1
WORK=$(CDPATH='' cd "$WORK" && pwd -P)
ktg_on_exit 'rm -rf "$WORK"'

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# --- the stand-in work-on scripts ------------------------------------------------

STUB="$WORK/stub"
mkdir -p "$STUB"
export STEP_GROUP_WORK_ON_SCRIPTS="$STUB" STUB
cat > "$STUB/review-level.sh" <<'EOF'
#!/usr/bin/env bash
echo "review-level $* cwd=$(pwd -P)" >> "$STUB/log"
case "$1" in
    facts) [ ! -f "$STUB/facts_fail" ] || exit 1
           jq -nc --arg f "$(cat "$STUB/floor")" '{floor: $f}' | koto context add "$2" review_facts.json >/dev/null ;;
    check) exit "$(cat "$STUB/check_rc")" ;;
    level) if [ -f "$STUB/level-$2" ]; then cat "$STUB/level-$2"; else echo standard; fi ;;
esac
EOF
cat > "$STUB/run-verification.sh" <<'EOF'
#!/usr/bin/env bash
echo "run-verification $* cwd=$(pwd -P)" >> "$STUB/log"
EOF
cat > "$STUB/check-verification.sh" <<'EOF'
#!/usr/bin/env bash
echo "check-verification $* cwd=$(pwd -P)" >> "$STUB/log"
exit "$(cat "$STUB/verdict_rc")"
EOF
# The stand-in event helper logs one line a call, with the record of the child
# it was called for as it is at that moment. emit_mode: ok, fail, noisy, or
# hang (it waits for $STUB/release, 20 seconds at most, then says it ended).
export STEP_GROUP_EMIT_EVENT="$STUB/emit-event.sh"
export SHIRABE_STATE_DIR="$WORK/state"
cat > "$STUB/emit-event.sh" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in unit.koto_session=*) child=${a#*=} ;; esac; done
rec=none
koto context exists "${child%%.*}" "child_opened/$child" && rec=recorded
echo "$* record=$rec" >> "$STUB/events"
case "$(cat "$STUB/emit_mode")" in
    fail) exit 1 ;;
    noisy) echo "step=forged"; echo noise >&2 ;;
    hang)
        n=0
        while [ ! -e "$STUB/release" ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
        echo ended >> "$STUB/ended"
        ;;
esac
EOF
chmod +x "$STUB"/*.sh
stub_reset() {
    rm -f "$STUB/events" "$STUB/release" "$STUB/ended"
    echo ok > "$STUB/emit_mode"
    : > "$STUB/log"
    echo standard > "$STUB/floor"
    echo 0 > "$STUB/check_rc"
    echo 0 > "$STUB/verdict_rc"
    rm -f "$STUB"/level-* "$STUB/facts_fail"
}

# --- the stand-in templates ------------------------------------------------------

TPL="$WORK/tpl"
mkdir -p "$TPL"
cat > "$TPL/child.md" <<'EOF'
---
name: step-group-probe-child
version: "1.0"
description: A child that ticks to done or to a failure terminal.
initial_state: work
states:
  work:
    accepts:
      status:
        type: enum
        values: [ok, blocked]
        required: true
    transitions:
      - target: done
        when:
          status: ok
      - target: blocked
        when:
          status: blocked
  done:
    terminal: true
  blocked:
    terminal: true
    failure: true
---

## work

Submit `status`.

## done

Terminal.

## blocked

Failure terminal.
EOF
cat > "$TPL/parent.md" <<'EOF'
---
name: step-group-probe-parent
version: "1.0"
description: A parent that materializes one child per task and holds.
initial_state: spawn
states:
  spawn:
    gates:
      batch_done:
        type: children-complete
    accepts:
      tasks:
        type: tasks
        required: true
      go:
        type: enum
        values: ["yes"]
        required: false
    materialize_children:
      from_field: tasks
      failure_policy: continue
      default_template: ./child.md
    transitions:
      - target: finished
        when:
          go: "yes"
  finished:
    terminal: true
---

## spawn

Submit tasks.

## finished

Terminal.
EOF

# --- helpers ---------------------------------------------------------------------

SHARED=impl/probe
REPO=""
SESSION=""
TASKS=""

# setup <name> <tasks json>: a repository on $SHARED with one commit, and a
# parent session named <name> whose first tick submitted the tasks. PARENT
# names another parent template.
setup() {
    REPO="$WORK/$1/repo"
    SESSION="$1"
    TASKS="$WORK/$1/tasks.json"
    mkdir -p "$REPO"
    cd "$REPO" || exit 1
    git init -q -b "$SHARED" .
    printf 'one\ntwo\nthree\nfour\nfive\n' > shared.txt
    git add shared.txt
    git commit -q -m base
    printf '%s\n' "$2" > "$TASKS"
    jq -c '{tasks: .}' "$TASKS" > "$WORK/$1/evidence.json"
    koto init "$SESSION" --template "${PARENT:-$TPL/parent.md}" >/dev/null 2>&1
    koto next "$SESSION" --with-data @"$WORK/$1/evidence.json" --no-cleanup >/dev/null 2>&1
    koto status "$SESSION" >/dev/null 2>&1 \
        || { echo "FAIL: could not open session $SESSION -- no case below can be trusted" >&2; exit 1; }
    stub_reset
}

# child_of <step>: the child koto's own list names for the step, read here
# without step-group.sh's help.
child_of() {
    (cd "$REPO" && koto workflows --children "$SESSION" 2>/dev/null) | jq -r --arg s "$1" '.[] | select(.task_name == $s) | .name'
}

# finish <step> [<dir>] [<status>]: tick the step's child to a terminal from
# <dir> (the checkout by default), then tick the parent so koto lists the
# children that waited on it.
finish() {
    local child
    child=$(child_of "$1")
    (cd "${2:-$REPO}" && printf '{"status": "%s"}\n' "${3:-ok}" > "$WORK/ev.json" \
        && koto next "$child" --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
    (cd "$REPO" && koto next "$SESSION" --no-cleanup >/dev/null 2>&1)
}

# commit_in <dir> <file> <content> <message>
commit_in() {
    printf '%s\n' "$3" > "$1/$2"
    git -C "$1" add -- "$2"
    git -C "$1" commit -q -m "$4"
}

OUT=""
RC=0
ERR="$WORK/err.txt"
# sg <args>: run step-group.sh in the checkout; OUT is stdout, RC its exit.
sg() {
    RC=0
    OUT=$(cd "$REPO" && bash "$SG" "$@" 2>"$ERR") || RC=$?
}

# expect <label> <rc> <stdout line>...: the last sg exited <rc> and printed
# each line.
expect() {
    local label=$1 rc=$2 line ok=1
    shift 2
    [ "$RC" -eq "$rc" ] || ok=0
    for line in "$@"; do
        grep -qxF -- "$line" <<<"$OUT" || ok=0
    done
    if [ "$ok" -eq 1 ]; then
        pass "$label"
    else
        fail "$label: exit $RC, stdout [$(printf '%s' "$OUT" | tr '\n' '|')], stderr [$(head -c 400 "$ERR" | tr '\n' '|')]"
    fi
}

lacks() {
    if grep -qF -- "$2" <<<"$OUT"; then
        fail "$1: stdout has [$2]: [$(printf '%s' "$OUT" | tr '\n' '|')]"
    else
        pass "$1"
    fi
}

check() {
    if eval "$2"; then pass "$1"; else fail "$1"; fi
}

wt_of() { printf '%s-step-worktrees/%s.%s\n' "$REPO" "$SESSION" "$1"; }
head_of() { git -C "$REPO" rev-parse "$1"; }
ledger() { (cd "$REPO" && koto context get "$SESSION" step_group.jsonl); }
has_ledger() { (cd "$REPO" && koto context exists "$SESSION" step_group.jsonl); }

FOUR='[{"name":"step-1","waits_on":[]},{"name":"step-2","waits_on":["step-1"]},{"name":"step-3","waits_on":["step-1"]},{"name":"step-4","waits_on":["step-2"]},{"name":"step-5","waits_on":["step-3"]}]'
THREE='[{"name":"step-1","waits_on":[]},{"name":"step-2","waits_on":["step-1"]},{"name":"step-3","waits_on":["step-1"]},{"name":"step-4","waits_on":["step-1"]}]'

# open_group <name>: FOUR's plan with step 1 finished in the checkout and
# steps 2 and 3 cut as a group of two.
open_group() {
    setup "$1" "$FOUR"
    finish step-1
    sg next "$SESSION" 2 "$TASKS"
    sg cut "$SESSION" step-2 "$SHARED"
    sg cut "$SESSION" step-3 "$SHARED"
}

# --- limit -----------------------------------------------------------------------

REPO="$WORK"
sg limit ""
expect "limit: an empty value is the default, 2" 0 2
for n in 1 2 6; do
    sg limit "$n"
    expect "limit: $n is itself" 0 "$n"
done
for bad in 0 7 12 two -1; do
    sg limit "$bad"
    expect "limit: [$bad] is refused" 1
done

# --- next ------------------------------------------------------------------------

setup next-a "$FOUR"
sg next "$SESSION" 2 "$TASKS"
expect "next: only step 1 is ready at the start, in the checkout" 0 "group=1 mode=checkout" "step=step-1 child=next-a.step-1"
lacks "next: step 2 is not in the first group" "step=step-2"
check "next: a group of one records nothing" '! has_ledger'
sg landed "$SESSION"
expect "landed: passes with no record" 0 "landed=all"

finish step-1
sg next "$SESSION" 2 "$TASKS"
expect "next: steps 2 and 3 start together once step 1 is terminal, before either finishes" 0 \
    "group=1 mode=worktrees" "step=step-2 child=next-a.step-2" "step=step-3 child=next-a.step-3"
lacks "next: step 4, which waits on step 2, is not in the group" "step=step-4"
check "next: both children are still running when the group is picked" \
    '[ "$(cd "$REPO" && koto status next-a.step-2 | jq -r .is_terminal)$(cd "$REPO" && koto status next-a.step-3 | jq -r .is_terminal)" = falsefalse ]'
check "next: the group is recorded with the checkout's head" \
    '[ "$(ledger | jq -rs ".[0] | \"\(.event) \(.steps | join(\",\")) \(.base)\"")" = "group step-2,step-3 $(head_of HEAD)" ]'

sg next "$SESSION" 2 "$TASKS"
expect "next: a group with steps still to land comes back as open" 0 "group=1 mode=open"

setup next-b "$THREE"
finish step-1
sg next "$SESSION" 2 "$TASKS"
expect "next: three ready steps and a limit of 2 start two" 0 "group=1 mode=worktrees" "step=step-2 child=next-b.step-2" "step=step-3 child=next-b.step-3"
lacks "next: the third ready step waits for the next group" "step=step-4"

setup next-c "$THREE"
finish step-1
sg next "$SESSION" 3 "$TASKS"
expect "next: a limit of 3 starts all three" 0 "group=1 mode=worktrees" "step=step-2 child=next-c.step-2" "step=step-3 child=next-c.step-3" "step=step-4 child=next-c.step-4"

setup next-d "$THREE"
finish step-1
sg next "$SESSION" 1 "$TASKS"
expect "next: a limit of 1 is one step in the checkout, in PLAN order" 0 "group=1 mode=checkout" "step=step-2 child=next-d.step-2"
lacks "next: a limit of 1 starts no second step" "step=step-3"
check "next: a limit of 1 records nothing" '! has_ledger'
sg next "$SESSION" 9 "$TASKS"
expect "next: a limit outside 1 to 6 is refused" 1

# --- next: the session_opened event ------------------------------------------------

# sent [<child>]: how many events went out, for the child when one is named.
sent() {
    [ -f "$STUB/events" ] || { echo 0; return 0; }
    grep -c "unit\.koto_session=${1:-}${1:+ }" "$STUB/events"
}

setup ev-a "$FOUR"
sg next "$SESSION" 2 "$TASKS"
PLAIN_OUT=$OUT
check "event: a child handed out in the checkout sends one session_opened, plan_backed, after its record is written" \
    '[ "$(cat "$STUB/events")" = "event --scope unit-cost --kind session_opened --koto-dir $REPO unit.koto_session=ev-a.step-1 unit.template=work-on unit.outcome=new unit.mode=plan_backed record=recorded" ]'
check "event: next still writes no group record for it" '! has_ledger'
sg next "$SESSION" 2 "$TASKS"
expect "event: a second next hands the child out again" 0 "group=1 mode=checkout" "step=step-1 child=ev-a.step-1"
check "event: and sends nothing more" '[ "$(sent)" = 1 ] && [ "$OUT" = "$PLAIN_OUT" ]'
# A resumed run: the parent ticked again, then next.
(cd "$REPO" && koto next "$SESSION" --no-cleanup >/dev/null 2>&1)
sg next "$SESSION" 2 "$TASKS"
expect "event: a resumed run hands the child out again" 0 "step=step-1 child=ev-a.step-1"
check "event: and sends nothing more for it" '[ "$(sent)" = 1 ]'
finish step-1
sg next "$SESSION" 2 "$TASKS"
expect "event: the next group is two steps" 0 "group=1 mode=worktrees"
check "event: a group sends one event a child" \
    '[ "$(sent)" = 3 ] && [ "$(sent ev-a.step-2)" = 1 ] && [ "$(sent ev-a.step-3)" = 1 ]'
sg next "$SESSION" 2 "$TASKS"
expect "event: the group comes back open" 0 "group=1 mode=open"
check "event: an open group sends nothing more" '[ "$(sent)" = 3 ]'

# A step that failed and is retried: koto takes the child back to its start.
setup ev-retry "$FOUR"
sg next "$SESSION" 2 "$TASKS"
finish step-1 "$REPO" blocked
printf '{"retry_failed": {"children": ["step-1"], "include_skipped": true}}\n' > "$WORK/ev.json"
(cd "$REPO" && koto next "$SESSION" --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
sg next "$SESSION" 2 "$TASKS"
expect "event: a retried step's child is handed out again" 0 "step=step-1 child=ev-retry.step-1"
check "event: a retried step sends nothing more" '[ "$(sent)" = 1 ]'

# A record that can't be read or written: a koto in front of the real one
# fails that one call, once it has read its input to the end. One that ends
# without reading it has cases of its own, below.
REAL_KOTO=$(command -v koto)
mkdir -p "$WORK/badkoto"
cat > "$WORK/badkoto/koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$4" in "context \$BAD_CALL child_opened/"*) cat >/dev/null; echo broken; echo broken >&2; exit 3 ;; esac
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$WORK/badkoto/koto"
for call in exists add; do
    setup "ev-bad-$call" "$FOUR"
    RC=0
    OUT=$(cd "$REPO" && BAD_CALL=$call PATH="$WORK/badkoto:$PATH" bash "$SG" next "$SESSION" 2 "$TASKS" 2>"$ERR") || RC=$?
    label="event: when the record's $call fails, next hands the child out as before and sends nothing"
    # Each condition that doesn't hold is named in the failure.
    broken=""
    [ "$RC" = 0 ] || broken="$broken; exit $RC, not 0"
    [ "$OUT" = "group=1 mode=checkout
step=step-1 child=ev-bad-$call.step-1" ] || broken="$broken; stdout [$(printf '%s' "$OUT" | tr '\n' '|')]"
    [ ! -s "$ERR" ] || broken="$broken; stderr not empty [$(head -c 400 "$ERR" | tr '\n' '|')]"
    [ "$(sent)" = 0 ] || broken="$broken; $(sent) event(s) sent, not 0"
    if [ -z "$broken" ]; then pass "$label"; else fail "$label: ${broken#; }"; fi
done
# A koto that ends without reading its input, with SIGPIPE ignored: a command
# still writing to it then would put an error on next's stderr. The order is
# forced: this date writes only once the koto that adds the record has ended.
# When next takes the time before it starts koto, that wait is in vain and ends
# after 3 seconds. A wait that is too short could hide the fault, but it can't
# fail a sound script.
REAL_DATE=$(command -v date)
export REAL_KOTO REAL_DATE WORK
mkdir -p "$WORK/closedkoto"
cat > "$WORK/closedkoto/koto" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $4" in
    "context add $CLOSED_KEY"*)
        echo "$$" > "$WORK/closed.new" && mv "$WORK/closed.new" "$WORK/closed.pid"
        exit 3
        ;;
esac
exec "$REAL_KOTO" "$@"
EOF
cat > "$WORK/closedkoto/date" <<'EOF'
#!/usr/bin/env bash
case "$DATE_MODE" in
    fail) echo "date: no clock" >&2; exit 1 ;;
    late)
        n=0
        while [ "$n" -lt 30 ]; do
            [ -f "$WORK/closed.pid" ] && ! kill -0 "$(cat "$WORK/closed.pid")" 2>/dev/null && break
            sleep 0.1
            n=$((n + 1))
        done
        t=$("$REAL_DATE" "$@")
        echo "$t" 2>/dev/null || echo "date: write error" >&2
        ;;
    *) exec "$REAL_DATE" "$@" ;;
esac
EOF
chmod +x "$WORK/closedkoto/koto" "$WORK/closedkoto/date"
# sg_closed <key> <date mode> <arg>...: sg with SIGPIPE ignored, that date, and
# a koto that ends without reading when it is to add a key that starts with <key>.
sg_closed() {
    local key=$1 mode=$2
    shift 2
    rm -f "$WORK/closed.pid"
    RC=0
    OUT=$(trap '' PIPE; cd "$REPO" && CLOSED_KEY=$key DATE_MODE=$mode PATH="$WORK/closedkoto:$PATH" \
        bash "$SG" "$@" 2>"$ERR") || RC=$?
}
err_line() { head -c 300 "$ERR" | tr '\n' '|'; }

setup ev-closed "$FOUR"
sg_closed child_opened/ late next "$SESSION" 2 "$TASKS"
expect "event: a koto that ends without reading its input leaves next's exit code and output alone" 0 \
    "group=1 mode=checkout" "step=step-1 child=ev-closed.step-1"
label="event: and nothing is on stderr, though date writes only after that koto ended"
if [ -f "$WORK/closed.pid" ] && [ ! -s "$ERR" ]; then pass "$label"; else fail "$label: stderr [$(err_line)]"; fi
check "event: and no event is sent" '[ "$(sent)" = 0 ]'
sg next "$SESSION" 2 "$TASKS"
check "event: and the next call sends it" '[ "$(sent)" = 1 ] && [ ! -s "$ERR" ]'

# A time that can't be read: date's own error shows, nothing is recorded or
# sent, and the next call tries again.
setup ev-notime "$FOUR"
sg_closed none/ fail next "$SESSION" 2 "$TASKS"
expect "event: a date that fails leaves next's exit code and output alone" 0 \
    "group=1 mode=checkout" "step=step-1 child=ev-notime.step-1"
check "event: and its error is on stderr" '[ "$(cat "$ERR")" = "date: no clock" ]'
check "event: and nothing is recorded or sent" \
    '[ "$(sent)" = 0 ] && ! (cd "$REPO" && koto context exists "$SESSION" child_opened/ev-notime.step-1)'
sg next "$SESSION" 2 "$TASKS"
check "event: and the next call sends the event" '[ "$(sent)" = 1 ] && [ ! -s "$ERR" ]'

# The group's own record. Here a record larger than a pipe's buffer forces the
# order: a command writing it into a pipe can't finish before koto has ended.
setup ev-ledger "$FOUR"
finish step-1
printf '{"event":"note","pad":"%0200000d"}\n' 0 > "$WORK/big.jsonl"
(cd "$REPO" && koto context add "$SESSION" step_group.jsonl < "$WORK/big.jsonl" >/dev/null 2>&1)
check "next: a group record of 200 KB is in place" '[ "$(ledger | wc -c)" -gt 200000 ]'
sg_closed step_group.jsonl real next "$SESSION" 2 "$TASKS"
label="next: a koto that ends without reading the group's record gives that one error"
if [ "$RC" = 2 ] && [ -z "$OUT" ] && [ "$(cat "$ERR")" = "step-group: could not store step_group.jsonl in ev-ledger" ]; then
    pass "$label"
else
    fail "$label: exit $RC, stdout [$OUT], stderr [$(err_line)]"
fi
sg next "$SESSION" 2 "$TASKS"
expect "next: and the next call records the group" 0 "group=1 mode=worktrees"

# A group is recorded before its events: when the events don't go out with it,
# the next `next`, which finds the group open, sends them.
setup ev-late "$FOUR"
finish step-1
(cd "$REPO" && BAD_CALL=add PATH="$WORK/badkoto:$PATH" bash "$SG" next "$SESSION" 2 "$TASKS" >/dev/null 2>&1)
check "event: a group whose records couldn't be written is recorded and sends nothing" 'has_ledger && [ "$(sent)" = 0 ]'
sg next "$SESSION" 2 "$TASKS"
expect "event: the group comes back open after that" 0 "group=1 mode=open"
check "event: and sends each child's event then" \
    '[ "$(sent)" = 2 ] && [ "$(sent ev-late.step-2)" = 1 ] && [ "$(sent ev-late.step-3)" = 1 ]'
sg next "$SESSION" 2 "$TASKS"
check "event: and only once" '[ "$(sent)" = 2 ]'

# The same, once a step has its worktree: its child's session is found there.
setup ev-cut "$FOUR"
finish step-1
(cd "$REPO" && BAD_CALL=add PATH="$WORK/badkoto:$PATH" bash "$SG" next "$SESSION" 2 "$TASKS" >/dev/null 2>&1)
sg cut "$SESSION" step-2 "$SHARED"
WT=$(sed -n 's/^worktree=//p' <<<"$OUT")
sg next "$SESSION" 2 "$TASKS"
check "event: a late event for a step that was cut names its worktree, the other's the checkout" \
    '[ -n "$WT" ] && [ "$WT" != "$REPO" ] && grep -qF -- "--koto-dir $WT unit.koto_session=ev-cut.step-2 " "$STUB/events" \
        && grep -qF -- "--koto-dir $REPO unit.koto_session=ev-cut.step-3 " "$STUB/events" && [ "$(sent)" = 2 ]'

# The lock: of two calls at once one sends, and a lock that can't be had, or
# that a dead call left, never holds up the step.
# next_is_plain <session>: next handed out step 1 as it always does.
next_is_plain() {
    [ "$RC" = 0 ] && [ ! -s "$ERR" ] && [ "$OUT" = "group=1 mode=checkout
step=step-1 child=$1.step-1" ]
}
started_at() { ps -o lstart= -p "$1" | tr -s ' ' | sed 's/^ //; s/ $//'; }
LOCKS="$SHIRABE_STATE_DIR/locks"
mkdir -p "$LOCKS"

setup lock-held "$FOUR"
LOCK="$LOCKS/step-group.lock-held.lock"
printf '%s\t%s\n' "$$" "$(started_at "$$")" > "$LOCK"
sg next "$SESSION" 2 "$TASKS"
check "event: while another call holds the lock, next hands the step out as before and sends nothing" \
    'next_is_plain lock-held && [ "$(sent)" = 0 ]'
check "event: and leaves the other call's lock alone" '[ -f "$LOCK" ]'
rm -f "$LOCK"
sg next "$SESSION" 2 "$TASKS"
check "event: once the lock is free, the next call sends the event" 'next_is_plain lock-held && [ "$(sent)" = 1 ]'
check "event: and gives the lock back" '[ ! -e "$LOCK" ]'

true &
GONE=$!
wait "$GONE"
for left in gone reused nobody; do
    setup "lock-$left" "$FOUR"
    LOCK="$LOCKS/step-group.lock-$left.lock"
    case "$left" in
        gone) printf '%s\tMon Jan 1 00:00:00 2024\n' "$GONE" > "$LOCK" ;;
        reused) printf '%s\tMon Jan 1 00:00:00 2024\n' "$$" > "$LOCK" ;;
        nobody) : > "$LOCK" ;;
    esac
    sg next "$SESSION" 2 "$TASKS"
    check "event: a lock left behind ($left) is replaced, and the event goes out" \
        'next_is_plain "lock-$left" && [ "$(sent)" = 1 ] && [ ! -e "$LOCK" ]'
done

setup lock-none "$FOUR"
: > "$WORK/not-a-dir"
RC=0
OUT=$(cd "$REPO" && SHIRABE_STATE_DIR="$WORK/not-a-dir" bash "$SG" next "$SESSION" 2 "$TASKS" 2>"$ERR") || RC=$?
check "event: where no lock can be made, next hands the step out as before and sends nothing" \
    'next_is_plain lock-none && [ "$(sent)" = 0 ]'
sg next "$SESSION" 2 "$TASKS"
check "event: and the next call that can make one sends it" 'next_is_plain lock-none && [ "$(sent)" = 1 ]'

for round in 1 2 3; do
    setup "lock-two$round" "$FOUR"
    (cd "$REPO" && exec bash "$SG" next "$SESSION" 2 "$TASKS" > "$WORK/two.out" 2>&1) &
    TWO=$!
    sg next "$SESSION" 2 "$TASKS"
    RC2=0
    wait "$TWO" || RC2=$?
    check "event: two calls at once print the same, exit 0 and send one event (round $round)" \
        'next_is_plain "lock-two$round" && [ "$RC2" = 0 ] && [ "$(cat "$WORK/two.out")" = "$OUT" ] && [ "$(sent)" = 1 ]'
done
setup ev-dead "$FOUR"
sg next "$SESSION" 2 "$TASKS"
check "event: the same two children do send when the record works" '[ "$(sent)" = 1 ]'

for mode in fail noisy missing; do
    setup "ev-$mode" "$FOUR"
    if [ "$mode" = missing ]; then export STEP_GROUP_EMIT_EVENT="$STUB/none.sh"; else echo "$mode" > "$STUB/emit_mode"; fi
    sg next "$SESSION" 2 "$TASKS"
    export STEP_GROUP_EMIT_EVENT="$STUB/emit-event.sh"
    check "event: a helper that is $mode changes neither the output nor the exit code" \
        '[ "$RC" = 0 ] && [ "$OUT" = "group=1 mode=checkout
step=step-1 child=ev-'"$mode"'.step-1" ] && [ ! -s "$ERR" ]'
done

# Helpers that hang: the output is complete while they run, and a group's run
# side by side.
setup ev-hang "$FOUR"
finish step-1
echo hang > "$STUB/emit_mode"
(cd "$REPO" && exec bash "$SG" next "$SESSION" 2 "$TASKS" > "$WORK/hang.out" 2>"$ERR") &
HUNG=$!
n=0
while [ "$(sent)" -lt 2 ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
check "event: with helpers that hang, both events are under way at once and the output is complete" \
    '[ "$(sent)" = 2 ] && [ ! -e "$STUB/ended" ] && [ "$(cat "$WORK/hang.out")" = "group=1 mode=worktrees
step=step-2 child=ev-hang.step-2
step=step-3 child=ev-hang.step-3" ]'
: > "$STUB/release"
RC=0
wait "$HUNG" || RC=$?
check "event: and next exits 0 once they are gone" '[ "$RC" = 0 ]'

# --- cut -------------------------------------------------------------------------

setup cut-a "$FOUR"
finish step-1
sg next "$SESSION" 2 "$TASKS"
BASE=$(head_of HEAD)
sg cut "$SESSION" step-4 "$SHARED"
expect "cut: a step outside the group is refused" 1
for bad in ../x A_b -x "$(printf 'a%.0s' $(seq 1 64))"; do
    sg cut "$SESSION" "$bad" "$SHARED"
    expect "cut: the step id [${bad:0:12}] is refused" 1
done
sg cut "$SESSION" step-2 "-evil"
expect "cut: a branch with a leading dash is refused" 1
check "cut: a refusal wrote no worktree, branch or record line" \
    '[ ! -d "$REPO-step-worktrees" ] && [ -z "$(git -C "$REPO" branch --list "*--*")" ] && [ "$(ledger | jq -s length)" = 1 ]'

sg cut "$SESSION" step-2 "$SHARED"
expect "cut: makes the step's worktree and branch" 0 "worktree=$(wt_of step-2)" "branch=$SHARED--step-2" "cut=new"
check "cut: the step branch starts at the shared branch's head, in its own worktree" \
    '[ "$(git -C "$(wt_of step-2)" rev-parse HEAD)" = "$BASE" ] && [ "$(git -C "$(wt_of step-2)" rev-parse --abbrev-ref HEAD)" = "$SHARED--step-2" ]'
check "cut: the checkout stays on the shared branch" '[ "$(git -C "$REPO" rev-parse --abbrev-ref HEAD)" = "$SHARED" ]'
printf '{"status": "ok"}\n' > "$WORK/ev.json"
check "cut: a tick of the child from the checkout is refused" \
    '(cd "$REPO" && koto next cut-a.step-2 --with-data @"$WORK/ev.json" --no-cleanup 2>/dev/null) | jq -e ".error.code == \"execution_anchor_mismatch\"" >/dev/null'
check "cut: a tick of the child from its worktree runs" \
    '(cd "$(wt_of step-2)" && koto next cut-a.step-2 --with-data @"$WORK/ev.json" --no-cleanup 2>/dev/null) | jq -e ".state == \"done\"" >/dev/null'
sg cut "$SESSION" step-2 "$SHARED"
expect "cut: a second call finds the same worktree" 0 "worktree=$(wt_of step-2)" "cut=reused"
check "cut: the second call adds no record line" '[ "$(ledger | jq -s "map(select(.event == \"cut\")) | length")" = 1 ]'

# --- land and check: two steps that share no file --------------------------------

open_group land-a
BASE=$(head_of "$SHARED")
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
commit_in "$(wt_of step-3)" b.txt beta "step 3"
sg land "$SESSION" step-2 "$SHARED"
expect "land: a step whose child is still running is refused" 1
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-3 "$SHARED"
expect "land: step 3 waits while step 2 has not been rebased" 6 "outcome=wait" "step=step-2"
sg land "$SESSION" step-2 "$SHARED"
expect "land: step 2 is staged" 0 "outcome=staged"
sg land "$SESSION" step-3 "$SHARED"
expect "land: step 3 is rebased onto step 2 and staged" 0 "outcome=staged"
check "land: step 3's branch now holds step 2's commit" \
    'git -C "$REPO" merge-base --is-ancestor "$SHARED--step-2" "$SHARED--step-3"'
check "land: the shared branch has not moved before check" '[ "$(head_of "$SHARED")" = "$BASE" ]'
check "land: with no shared file no re-check ran" '[ ! -s "$STUB/log" ]'
sg landed "$SESSION"
expect "landed: fails while the steps are staged" 1
check "landed: names both steps" 'grep -q "step-2 step-3" "$ERR"'
sg next "$SESSION" 2 "$TASKS"
expect "next: step 4 does not start while step 2 has finished but not landed" 0 "group=1 mode=open"

sg check "$SESSION" "$SHARED"
expect "check: lands the group" 0 "outcome=landed" "step=step-2" "step=step-3"
check "check: the shared branch is at step 3's rebased head" '[ "$(head_of "$SHARED")" = "$(head_of "$SHARED--step-3")" ]'
check "check: the commits are in PLAN order" \
    '[ "$(git -C "$REPO" log --format=%s "$BASE..$SHARED" | tr "\n" ",")" = "step 3,step 2," ]'
check "check: one level check ran over the combined diff, in the last step's worktree" \
    '[ "$(grep -c "^review-level facts" "$STUB/log")" = 1 ] && grep -q "^review-level facts land-a.step-3 --shared-branch $SHARED --no-check-line cwd=$(wt_of step-3)\$" "$STUB/log"'
check "check: the worktrees are removed" '[ ! -d "$(wt_of step-2)" ] && [ ! -d "$(wt_of step-3)" ]'
# landed_of <step>: the start and head of the step's last landed record.
landed_of() { ledger | jq -rs --arg s "$1" '[.[] | select(.event == "landed" and .step == $s)][-1] | "\(.base) \(.head)"'; }
check "check: each landed record names where the step's own commits start and end" \
    '[ "$(landed_of step-2)" = "$BASE $(head_of "$SHARED--step-2")" ] \
        && [ "$(landed_of step-3)" = "$(head_of "$SHARED--step-2") $(head_of "$SHARED--step-3")" ]'
check "check: the children are bound to the checkout again" \
    '(cd "$REPO" && koto next land-a.step-2 --no-cleanup 2>/dev/null) | jq -e ".error == null" >/dev/null'
sg landed "$SESSION"
expect "landed: passes once every cut step has landed" 0 "landed=all"
sg next "$SESSION" 2 "$TASKS"
expect "next: steps 4 and 5 start once the steps they wait on have landed" 0 "group=2 mode=worktrees" "step=step-4 child=land-a.step-4" "step=step-5 child=land-a.step-5"

# --- check: a combined floor above every step's level ----------------------------

open_group floor-a
BASE=$(head_of "$SHARED")
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
commit_in "$(wt_of step-3)" b.txt beta "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
echo full > "$STUB/floor"
sg check "$SESSION" "$SHARED"
expect "check: a combined floor above every step's level answers round" 5 "outcome=round" "reason=group-floor:full"
check "check: the shared branch has not moved" '[ "$(head_of "$SHARED")" = "$BASE" ]'
check "check: the stderr line names the fix round and the branch to fast-forward to" \
    'grep -q "fix-round.sh start --from floor-a.step-3 --fresh" "$ERR" && grep -q "merge --ff-only $SHARED--step-3" "$ERR"'
sg check "$SESSION" "$SHARED"
expect "check: it stays round until the fix round is done" 5 "outcome=round"

open_group floor-b
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
commit_in "$(wt_of step-3)" b.txt beta "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
echo full > "$STUB/floor"
echo full > "$STUB/level-floor-b.step-2"
sg check "$SESSION" "$SHARED"
expect "check: a floor one step already got lands the group" 0 "outcome=landed"

# --- conflict --------------------------------------------------------------------

open_group conflict-a
BASE=$(head_of "$SHARED")
commit_in "$(wt_of step-2)" shared.txt "step two's line" "step 2"
commit_in "$(wt_of step-3)" shared.txt "step three's line" "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
OLD3=$(head_of "$SHARED--step-3")
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: a conflicting rebase stops the step" 3 "outcome=conflict"
check "conflict: the rebase was aborted and the step branch is as it was" \
    '[ "$(head_of "$SHARED--step-3")" = "$OLD3" ] && [ -z "$(git -C "$(wt_of step-3)" status --porcelain)" ]'
sg check "$SESSION" "$SHARED"
expect "conflict: the other step lands" 0 "outcome=landed" "step=step-2"
check "conflict: the shared branch holds step 2 and not step 3" \
    '[ "$(head_of "$SHARED")" = "$(head_of "$SHARED--step-2")" ] && ! git -C "$REPO" merge-base --is-ancestor "$OLD3" "$SHARED"'
sg landed "$SESSION"
expect "conflict: the held step keeps the gate closed" 1
check "conflict: the gate names the held step alone" 'grep -q "shared branch: step-3\$" "$ERR"'
sg next "$SESSION" 2 "$TASKS"
expect "conflict: the step that waits on the landed step goes on, and the held one is named" 0 \
    "group=2 mode=checkout" "step=step-4 child=conflict-a.step-4" "held=step-3"
lacks "conflict: the step that waits on the held step does not start" "step=step-5"

# The owner resolves by rebasing the step branch itself, in the step's worktree.
git -C "$(wt_of step-3)" rebase -q "$SHARED" >/dev/null 2>&1
printf 'resolved\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" add shared.txt
GIT_EDITOR=true git -C "$(wt_of step-3)" rebase --continue >/dev/null 2>&1
NEW3=$(head_of "$SHARED--step-3")
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: the owner's resolution answers round" 5 "outcome=round" "reason=conflict-resolved"
check "conflict: the resolution is not on the shared branch" '! git -C "$REPO" merge-base --is-ancestor "$NEW3" "$SHARED"'

# A fix round at done whose base is the shared head before the fast-forward.
ROUND_BASE=$(head_of "$SHARED")
(cd "$REPO" && koto init conflict-a.step-3-fix-1 --template "$TPL/child.md" >/dev/null 2>&1 \
    && jq -nc --arg b "$ROUND_BASE" '{round: 1, session: "conflict-a.step-3-fix-1", base: $b}' \
        | koto context add conflict-a.step-3 fix_rounds.jsonl >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: a round that is still open lands nothing" 5 "outcome=round"
(cd "$REPO" && printf '{"status": "ok"}\n' > "$WORK/ev.json" \
    && koto next conflict-a.step-3-fix-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: a round at done that brought nothing in lands nothing" 5 "outcome=round"
git -C "$REPO" merge -q --ff-only "$SHARED--step-3"
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: the step lands once its round brought its head in" 0 "outcome=landed" "step=step-3"
check "conflict: its landed record starts at what the owner rebased it onto" \
    '[ "$(landed_of step-3)" = "$ROUND_BASE $(head_of "$SHARED--step-3")" ]'
sg landed "$SESSION"
expect "conflict: the gate opens once the held step has landed" 0 "landed=all"

# A step whose head was already under the round's base did not come in by it.
open_group conflict-b
commit_in "$(wt_of step-2)" shared.txt "step two's line" "step 2"
commit_in "$(wt_of step-3)" shared.txt "step three's line" "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
sg check "$SESSION" "$SHARED"
git -C "$(wt_of step-3)" rebase -q "$SHARED" >/dev/null 2>&1
printf 'resolved\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" add shared.txt
GIT_EDITOR=true git -C "$(wt_of step-3)" rebase --continue >/dev/null 2>&1
sg land "$SESSION" step-3 "$SHARED"
git -C "$REPO" merge -q --ff-only "$SHARED--step-3"
(cd "$REPO" && koto init conflict-b.step-3-fix-1 --template "$TPL/child.md" >/dev/null 2>&1 \
    && printf '{"status": "ok"}\n' > "$WORK/ev.json" \
    && koto next conflict-b.step-3-fix-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1 \
    && jq -nc --arg b "$(head_of "$SHARED")" '{round: 1, session: "conflict-b.step-3-fix-1", base: $b}' \
        | koto context add conflict-b.step-3 fix_rounds.jsonl >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: a resolution fast-forwarded before the round's base is not landed by it" 5 "outcome=round"

# A held step is still landed after a later worktrees group was picked.
LATER='[{"name":"step-1","waits_on":[]},{"name":"step-2","waits_on":["step-1"]},{"name":"step-3","waits_on":["step-1"]},{"name":"step-4","waits_on":["step-2"]},{"name":"step-5","waits_on":["step-2"]}]'
setup conflict-c "$LATER"
finish step-1
sg next "$SESSION" 2 "$TASKS"
sg cut "$SESSION" step-2 "$SHARED"
sg cut "$SESSION" step-3 "$SHARED"
commit_in "$(wt_of step-2)" shared.txt "step two's line" "step 2"
commit_in "$(wt_of step-3)" shared.txt "step three's line" "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
sg check "$SESSION" "$SHARED"
sg next "$SESSION" 2 "$TASKS"
expect "conflict: the next group is picked past the held step" 0 "group=2 mode=worktrees" "step=step-4 child=conflict-c.step-4" "step=step-5 child=conflict-c.step-5" "held=step-3"
git -C "$(wt_of step-3)" rebase -q "$SHARED" >/dev/null 2>&1
printf 'resolved\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" add shared.txt
GIT_EDITOR=true git -C "$(wt_of step-3)" rebase --continue >/dev/null 2>&1
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: a held step of an earlier group is still landed after a later group was picked" 5 "outcome=round" "reason=conflict-resolved"
ROUND_BASE=$(head_of "$SHARED")
git -C "$REPO" merge -q --ff-only "$SHARED--step-3"
(cd "$REPO" && koto init conflict-c.step-3-fix-1 --template "$TPL/child.md" >/dev/null 2>&1 \
    && printf '{"status": "ok"}\n' > "$WORK/ev.json" \
    && koto next conflict-c.step-3-fix-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1 \
    && jq -nc --arg b "$ROUND_BASE" '{round: 1, session: "conflict-c.step-3-fix-1", base: $b}' \
        | koto context add conflict-c.step-3 fix_rounds.jsonl >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "conflict: it lands through its round, alone" 0 "outcome=landed" "step=step-3"
lacks "conflict: landing it records no step of the later group" "step=step-4"
sg cut "$SESSION" step-4 "$SHARED"
expect "conflict: the later group is still the one cut and landed" 0 "branch=$SHARED--step-4"

# A held step whose round is under way holds the next group back.
open_group conflict-d
commit_in "$(wt_of step-2)" shared.txt "step two's line" "step 2"
commit_in "$(wt_of step-3)" shared.txt "step three's line" "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
sg check "$SESSION" "$SHARED"
git -C "$(wt_of step-3)" rebase -q "$SHARED" >/dev/null 2>&1
printf 'resolved\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" add shared.txt
GIT_EDITOR=true git -C "$(wt_of step-3)" rebase --continue >/dev/null 2>&1
sg land "$SESSION" step-3 "$SHARED"
sg next "$SESSION" 2 "$TASKS"
expect "conflict: a held step in its fix round keeps its group open" 0 "group=1 mode=open" "step=step-3 child=conflict-d.step-3 state=round"

# --- re-check: the rebase brought in a change to one of the step's files ----------

# overlap <name>: steps 2 and 3 change different lines of shared.txt, so step 3
# rebases cleanly onto step 2 and one of its files changed under it.
overlap() {
    open_group "$1"
    printf 'ONE\ntwo\nthree\nfour\nfive\n' > "$(wt_of step-2)/shared.txt"
    git -C "$(wt_of step-2)" commit -q -am "step 2"
    printf 'one\ntwo\nthree\nfour\nFIVE\n' > "$(wt_of step-3)/shared.txt"
    git -C "$(wt_of step-3)" commit -q -am "step 3"
    finish step-2 "$(wt_of step-2)"
    finish step-3 "$(wt_of step-3)"
    sg land "$SESSION" step-2 "$SHARED"
    : > "$STUB/log"
}

overlap recheck-a
echo 75 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a pending verdict is verifying" 4 "outcome=verifying"
W3=$(wt_of step-3)
check "re-check: the level check ran at the rebased head, in the step's worktree, against its child" \
    'grep -q "^review-level facts recheck-a.step-3 --shared-branch $SHARED --no-check-line cwd=$W3\$" "$STUB/log" && grep -q "^review-level check recheck-a.step-3 --ledger cwd=$W3\$" "$STUB/log"'
check "re-check: verification was started there too" \
    'grep -q "^run-verification --start --session recheck-a.step-3 cwd=$W3\$" "$STUB/log" && grep -q "^check-verification --verdict --session recheck-a.step-3 --shared-branch $SHARED cwd=$W3\$" "$STUB/log"'
check "re-check: the rebased head holds both changes" \
    '[ "$(tr "\n" "," < "$W3/shared.txt")" = "ONE,two,three,four,FIVE," ]'
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: it stays verifying while the verdict is pending" 4 "outcome=verifying"
check "re-check: verification is started once" '[ "$(grep -c "^run-verification" "$STUB/log")" = 1 ]'
sg check "$SESSION" "$SHARED"
expect "re-check: check waits on a step that is still verifying" 6 "outcome=wait" "step=step-3"
echo 0 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a passing verdict stages the step" 0 "outcome=staged"

overlap recheck-b
echo 1 > "$STUB/check_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a level below the floor at the rebased head answers round" 5 "outcome=round" "reason=level"
check "re-check: no verification starts for a step that needs a round" '! grep -q "^run-verification" "$STUB/log"'

overlap recheck-c
echo 1 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a failed verification at the rebased head answers round" 5 "outcome=round" "reason=verification:1"

overlap recheck-f
echo 6 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: no result and no run in flight is verifying, not a round" 4 "outcome=verifying"
check "re-check: no run in flight starts verification again" \
    '[ "$(grep -c "^run-verification --start --session recheck-f.step-3" "$STUB/log")" = 2 ]'

overlap recheck-g
echo 7 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a launcher that keeps failing stops the land, not a round" 2
check "re-check: a failing launcher is not started again" \
    '[ "$(grep -c "^run-verification --start --session recheck-g.step-3" "$STUB/log")" = 1 ]'

overlap recheck-d
(cd "$REPO" && printf 'deferred\n' | koto context add recheck-d.step-3 verification_deferral >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a child that deferred verification is staged on the level check alone" 0 "outcome=staged"
check "re-check: the deferred child ran the level check and no verification" \
    'grep -q "^review-level check recheck-d.step-3 --ledger" "$STUB/log" && ! grep -q "verification" "$STUB/log"'

# A re-check that failed before it started is still owed in full.
overlap recheck-e
: > "$STUB/facts_fail"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: a facts call that fails stops land with exit 2" 2
rm -f "$STUB/facts_fail"
: > "$STUB/log"
sg land "$SESSION" step-3 "$SHARED"
expect "re-check: the next land runs the whole re-check and then stages the step" 0 "outcome=staged"
check "re-check: that land ran the level check and started verification" \
    'grep -q "^review-level check recheck-e.step-3 --ledger" "$STUB/log" && grep -q "^run-verification --start" "$STUB/log"'

# --- the work-on records this script reads ---------------------------------------

WORK_ON_REAL="$SCRIPT_DIR/../../work-on/scripts"
check "contract: fix-round.sh still writes session and base on each fix_rounds.jsonl line" \
    'grep -q "{round: \$round, session: \$session, base: \$base, ts: \$ts}" "$WORK_ON_REAL/fix-round.sh"'
check "contract: review-level.sh still writes floor into review_facts.json" \
    'grep -q "floor: \$floor, rule:" "$WORK_ON_REAL/review-level.sh"'

# --- the commit a step's child counted at ------------------------------------------

# counted <child> <commit>: the child's counted_head, as its counting gate
# writes it.
counted() { (cd "$REPO" && printf '%s' "$2" | koto context add "$1" counted_head >/dev/null 2>&1); }
# counted_of <step> <event>: the subject of the commit the step's last such
# record names as counted, or nothing when it names none.
counted_of() {
    local c
    c=$(ledger | jq -rs --arg s "$1" --arg e "$2" '[.[] | select(.event == $e and .step == $s)][-1].counted')
    [ -z "$c" ] || git -C "$REPO" log -1 --format=%s "$c"
}

open_group count-a
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
counted count-a.step-2 "$(head_of "$SHARED--step-2")"
commit_in "$(wt_of step-3)" b.txt one "step 3, first"
commit_in "$(wt_of step-3)" b.txt two "step 3, counted"
counted count-a.step-3 "$(head_of "$SHARED--step-3")"
commit_in "$(wt_of step-3)" b.txt three "step 3, after"
commit_in "$(wt_of step-3)" b.txt four "step 3, last"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
expect "counted: a step whose rebase changed nothing is staged" 0 "outcome=staged"
sg land "$SESSION" step-3 "$SHARED"
expect "counted: a step with commits after its counted one is staged" 0 "outcome=staged"
sg check "$SESSION" "$SHARED"
expect "counted: both land" 0 "outcome=landed" "step=step-2" "step=step-3"
check "counted: the first step's landed record names its own head" \
    '[ "$(counted_of step-2 landed)" = "step 2" ]'
check "counted: the rebased step's names the commit its child counted at, on the shared branch" \
    '[ "$(counted_of step-3 landed)" = "step 3, counted" ] && git -C "$REPO" merge-base --is-ancestor "$(ledger | jq -rs "[.[] | select(.event == \"landed\")][-1].counted")" "$SHARED"'
check "counted: its head is still the last commit" '[ "$(landed_of step-3)" = "$(head_of "$SHARED--step-2") $(head_of "$SHARED--step-3")" ]'

# The rebase drops the step's first commit, which step 2 made too, so where the
# counted one went can't be told by counting back. Step 2's child has no
# counted_head at all.
open_group count-b
commit_in "$(wt_of step-2)" same.txt same "step 2"
commit_in "$(wt_of step-3)" same.txt same "step 3, the same change"
commit_in "$(wt_of step-3)" b.txt two "step 3, counted"
counted count-b.step-3 "$(head_of "$SHARED--step-3")"
commit_in "$(wt_of step-3)" b.txt three "step 3, after"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
expect "counted: a child with no counted_head is staged as before" 0 "outcome=staged"
check "counted: its record names no counted commit" '[ -z "$(counted_of step-2 staged)" ]'
sg land "$SESSION" step-3 "$SHARED"
expect "counted: a counted commit that can't be found again answers round" 5 "outcome=round" "reason=counted-head"
sg land "$SESSION" step-3 "$SHARED"
expect "counted: it answers round until its round is done" 5 "outcome=round" "reason=counted-head"
ROUND_BASE=$(head_of "$SHARED")
git -C "$REPO" merge -q --ff-only "$SHARED--step-3"
(cd "$REPO" && koto init count-b.step-3-fix-1 --template "$TPL/child.md" >/dev/null 2>&1 \
    && printf '{"status": "ok"}\n' > "$WORK/ev.json" \
    && koto next count-b.step-3-fix-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1 \
    && jq -nc --arg b "$ROUND_BASE" '{round: 1, session: "count-b.step-3-fix-1", base: $b}' \
        | koto context add count-b.step-3 fix_rounds.jsonl >/dev/null 2>&1)
sg land "$SESSION" step-3 "$SHARED"
expect "counted: the round lands it" 0 "outcome=landed" "step=step-3"
check "counted: its landed record names no counted commit" '[ -z "$(counted_of step-3 landed)" ]'

# A step with a file step 2 changed: the counted commit is recorded with the
# rebase, and the re-check that a later land finishes keeps it.
open_group count-c
printf 'ONE\ntwo\nthree\nfour\nfive\n' > "$(wt_of step-2)/shared.txt"
git -C "$(wt_of step-2)" commit -q -am "step 2"
printf 'one\ntwo\nthree\nfour\nFIVE\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" commit -q -am "step 3, counted"
counted count-c.step-3 "$(head_of "$SHARED--step-3")"
commit_in "$(wt_of step-3)" b.txt beta "step 3, after"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
echo 75 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
echo 0 > "$STUB/verdict_rc"
sg land "$SESSION" step-3 "$SHARED"
expect "counted: a re-checked step is staged" 0 "outcome=staged"
check "counted: it keeps the commit the rebase recorded" '[ "$(counted_of step-3 staged)" = "step 3, counted" ]'

# --- stopped ---------------------------------------------------------------------

open_group stopped-a
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
finish step-2 "$(wt_of step-2)" blocked
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
expect "stopped: a child at another terminal than done lands nothing" 7 "outcome=stopped" "state=blocked"
sg land "$SESSION" step-3 "$SHARED"
expect "stopped: the step after it goes on" 0 "outcome=staged"
sg check "$SESSION" "$SHARED"
expect "stopped: the group lands without it" 0 "outcome=landed" "step=step-3"
check "stopped: its commit is not on the shared branch" '! git -C "$REPO" merge-base --is-ancestor "$SHARED--step-2" "$SHARED"'
sg landed "$SESSION"
expect "stopped: a stopped step does not hold the gate; the batch's own gate routes it" 0 "landed=all"

# --- a child koto named otherwise ---------------------------------------------------
#
# The same plan given to one run twice: a parent rewound out of its batch state
# and given the tasks again. From 0.59.0 koto keeps the first children and
# starts the second ones as <session>.<step>-2; an older koto moves the first
# ones aside and uses the plain names again. Every command has to act on the
# child the list names either way. Each case reads that name itself and holds
# it to what this koto should have used, so a koto that stops making -2
# children can't leave these cases green and empty.

TWICE_PARENT="$TPL/parent-twice.md"
awk '
    $0 == "initial_state: spawn" { print "initial_state: before"; next }
    $0 == "states:" { print; print "  before:"; print "    accepts:"; print "      ready:"; print "        type: enum"
                      print "        values: [\"yes\"]"; print "        required: true"; print "    transitions:"
                      print "      - target: spawn"; print "        when:"; print "          ready: \"yes\""; next }
    $0 == "## spawn" { print "## before"; print ""; print "Submit `ready`."; print "" }
    { print }
' "$TPL/parent.md" > "$TWICE_PARENT"

KOTO_VERSION=$(koto version | head -n 1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9.]*\).*$/\1/p')
KOTO_MINOR=${KOTO_VERSION#*.}
KOTO_MINOR=${KOTO_MINOR%%.*}
if [ "${KOTO_VERSION%%.*}" -gt 0 ] || [ "$KOTO_MINOR" -ge 59 ]; then SECOND=-2; else SECOND=""; fi
echo "# koto ${KOTO_VERSION:-unknown}: a second child of step-1 is named <session>.step-1$SECOND"

# submit_tasks: tick the parent into its batch state and submit the tasks.
submit_tasks() {
    (cd "$REPO" && koto next "$SESSION" --with-data '{"ready": "yes"}' --no-cleanup >/dev/null 2>&1
        koto next "$SESSION" --with-data @"$WORK/$SESSION/evidence.json" --no-cleanup >/dev/null 2>&1)
}
# twice <name> <tasks json>: a run whose steps 1, 2 and 3 all had a child, then
# rewound and given the same tasks again. Step 1's first child ended at done;
# the others were left at work.
twice() {
    PARENT="$TWICE_PARENT" setup "$1" "$2"
    submit_tasks
    finish step-1
    (cd "$REPO" && koto rewind "$SESSION" >/dev/null 2>&1)
    submit_tasks
}

# step-2-2 is a step of its own, whose name is what koto calls step-2's second
# child: reading a step out of a child's name would take one for the other.
DECOY='[{"name":"step-1","waits_on":[]},{"name":"step-2","waits_on":["step-1"]},{"name":"step-3","waits_on":["step-1"]},{"name":"step-2-2","waits_on":["step-2"]}]'
twice twice-a "$DECOY"
check "renamed: step 1's second child has the name this koto gives it" '[ "$(child_of step-1)" = "twice-a.step-1$SECOND" ]'
sg next "$SESSION" 2 "$TASKS"
expect "renamed: next names the child koto lists for step 1" 0 "group=1 mode=checkout" "step=step-1 child=twice-a.step-1$SECOND"
lacks "renamed: no step is reported unlisted" "unlisted="
finish step-1
sg next "$SESSION" 2 "$TASKS"
expect "renamed: next names the children koto lists for steps 2 and 3" 0 "group=1 mode=worktrees" \
    "step=step-2 child=twice-a.step-2$SECOND" "step=step-3 child=twice-a.step-3$SECOND"
BASE=$(head_of HEAD)
sg cut "$SESSION" step-2 "$SHARED"
expect "renamed: cut keeps the plain worktree and branch names" 0 "worktree=$(wt_of step-2)" "branch=$SHARED--step-2" "cut=new"
sg cut "$SESSION" step-3 "$SHARED"
sg next "$SESSION" 2 "$TASKS"
expect "renamed: an open group names the children too" 0 "group=1 mode=open" "step=step-2 child=twice-a.step-2$SECOND state=cut"
printf '{"status": "ok"}\n' > "$WORK/ev.json"
check "renamed: cut bound that child, so a tick of it from the checkout is refused" \
    '(cd "$REPO" && koto next "twice-a.step-2$SECOND" --with-data @"$WORK/ev.json" --no-cleanup 2>/dev/null) | jq -e ".error.code == \"execution_anchor_mismatch\"" >/dev/null'
if [ -n "$SECOND" ]; then
    check "renamed: cut left the first child bound to the checkout" \
        '(cd "$REPO" && koto next twice-a.step-2 --no-cleanup 2>/dev/null) | jq -e ".state == \"work\" and .error == null" >/dev/null'
fi
printf 'ONE\ntwo\nthree\nfour\nfive\n' > "$(wt_of step-2)/shared.txt"
git -C "$(wt_of step-2)" commit -q -am "step 2"
printf 'one\ntwo\nthree\nfour\nFIVE\n' > "$(wt_of step-3)/shared.txt"
git -C "$(wt_of step-3)" commit -q -am "step 3"
sg land "$SESSION" step-2 "$SHARED"
expect "renamed: land reads that child's state, still at work" 1
check "renamed: and names it" 'grep -q "twice-a.step-2$SECOND is at work" "$ERR"'
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
expect "renamed: land stages step 2 once that child is at done" 0 "outcome=staged"
: > "$STUB/log"
sg land "$SESSION" step-3 "$SHARED"
expect "renamed: land re-checks and stages step 3" 0 "outcome=staged"
check "renamed: the re-check ran against that child" \
    'grep -q "^review-level facts twice-a.step-3$SECOND --shared-branch" "$STUB/log" && grep -q "^run-verification --start --session twice-a.step-3$SECOND cwd" "$STUB/log"'
echo full > "$STUB/floor"
sg check "$SESSION" "$SHARED"
expect "renamed: check answers round on a floor above every level" 5 "outcome=round" "reason=group-floor:full"
check "renamed: the fix round starts from that child" 'grep -q "fix-round.sh start --from twice-a.step-3$SECOND --fresh" "$ERR"'
# The round, as fix-round.sh records it on the child it was started from.
(cd "$REPO" && koto init twice-a.step-3-fix-1 --parent "$SESSION" --template "$TPL/child.md" >/dev/null 2>&1 \
    && koto next twice-a.step-3-fix-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1 \
    && jq -nc --arg b "$BASE" '{round: 1, session: "twice-a.step-3-fix-1", base: $b}' \
        | koto context add "twice-a.step-3$SECOND" fix_rounds.jsonl >/dev/null 2>&1)
git -C "$REPO" merge -q --ff-only "$SHARED--step-3"
sg check "$SESSION" "$SHARED"
expect "renamed: check lands the group on the round that child records" 0 "outcome=landed" "step=step-2" "step=step-3"
check "renamed: landing bound both children back to the checkout" \
    '! grep -q "warning:" "$ERR" && (cd "$REPO" && koto next "twice-a.step-2$SECOND" --no-cleanup 2>/dev/null) | jq -e ".error == null" >/dev/null'
sg next "$SESSION" 2 "$TASKS"
expect "renamed: step-2-2 is the next step, under its own child" 0 "group=2 mode=checkout" "step=step-2-2 child=$(child_of step-2-2)"
check "renamed: step-2-2's child is not step 2's" '[ -n "$(child_of step-2-2)" ] && [ "$(child_of step-2-2)" != "$(child_of step-2)" ]'

# The levels check compares the floor with are read from those children.
twice twice-b "$FOUR"
finish step-1
sg next "$SESSION" 2 "$TASKS"
sg cut "$SESSION" step-2 "$SHARED"
sg cut "$SESSION" step-3 "$SHARED"
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
commit_in "$(wt_of step-3)" b.txt beta "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)" blocked
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
expect "renamed: land stops a step whose child ended elsewhere" 7 "outcome=stopped" "state=blocked"
check "renamed: and binds that child back to the checkout" \
    '(cd "$REPO" && koto next "twice-b.step-3$SECOND" --no-cleanup 2>/dev/null) | jq -e ".error == null" >/dev/null'

twice twice-c "$FOUR"
finish step-1
sg next "$SESSION" 2 "$TASKS"
sg cut "$SESSION" step-2 "$SHARED"
sg cut "$SESSION" step-3 "$SHARED"
commit_in "$(wt_of step-2)" a.txt alpha "step 2"
commit_in "$(wt_of step-3)" b.txt beta "step 3"
finish step-2 "$(wt_of step-2)"
finish step-3 "$(wt_of step-3)"
sg land "$SESSION" step-2 "$SHARED"
sg land "$SESSION" step-3 "$SHARED"
echo full > "$STUB/floor"
echo full > "$STUB/level-twice-c.step-2$SECOND"
sg check "$SESSION" "$SHARED"
expect "renamed: check reads each step's level from its child and lands the group" 0 "outcome=landed" "step=step-2" "step=step-3"

# --- a step koto lists no child for ------------------------------------------------

# Step 1 has ended and the parent hasn't been ticked since, so koto has not
# started steps 2 and 3 yet: they are due, and koto lists no child for either.
setup unlisted-a "$FOUR"
(cd "$REPO" && printf '{"status": "ok"}\n' > "$WORK/ev.json" \
    && koto next unlisted-a.step-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
sg next "$SESSION" 2 "$TASKS"
expect "unlisted: a due step with no child is reported, not skipped" 0 "group=none" "unlisted=step-2" "unlisted=step-3"
lacks "unlisted: a step that still waits on one is not" "unlisted=step-4"
check "unlisted: stderr says to tick the session again" 'grep -q "for step step-2; tick the session again (koto next unlisted-a --no-cleanup)" "$ERR"'
(cd "$REPO" && koto next "$SESSION" --no-cleanup >/dev/null 2>&1)
sg next "$SESSION" 2 "$TASKS"
expect "unlisted: the tick starts them" 0 "group=1 mode=worktrees" "step=step-2 child=unlisted-a.step-2" "step=step-3 child=unlisted-a.step-3"
lacks "unlisted: and nothing is reported any more" "unlisted="

# The other commands refuse such a step, naming it and the same way out. The
# list is koto's own with step 2's row taken out.
REAL_KOTO=$(command -v koto)
mkdir -p "$WORK/hidebin"
cat > "$WORK/hidebin/koto" <<EOF
#!/usr/bin/env bash
if [ "\$1 \${2-}" = "workflows --children" ]; then
    "$REAL_KOTO" "\$@" | jq 'map(select(.task_name != "step-2"))'
    exit "\${PIPESTATUS[0]}"
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$WORK/hidebin/koto"
REAL_PATH=$PATH
PATH="$WORK/hidebin:$PATH"
sg cut "$SESSION" step-2 "$SHARED"
expect "unlisted: cut refuses the step" 1
check "unlisted: cut says why and what to do" 'grep -q "lists no child of unlisted-a for step step-2; tick the session again" "$ERR"'
check "unlisted: cut made no worktree, branch or record line" \
    '[ ! -d "$(wt_of step-2)" ] && [ -z "$(git -C "$REPO" branch --list "*--step-2")" ] && [ "$(ledger | jq -s length)" = 1 ]'
PATH=$REAL_PATH
sg cut "$SESSION" step-2 "$SHARED"
PATH="$WORK/hidebin:$PATH"
sg next "$SESSION" 2 "$TASKS"
expect "unlisted: an open group reports the step" 0 "group=1 mode=open" "step=step-2 state=cut" "unlisted=step-2"
sg land "$SESSION" step-2 "$SHARED"
expect "unlisted: land refuses the step" 1
check "unlisted: land says why and what to do" 'grep -q "for step step-2; tick the session again" "$ERR"'
PATH=$REAL_PATH

# A finished child left over from an earlier run of the same name. From 0.60.0
# koto passes it over (koto#1100): the tick that submits the tasks starts the
# step under another name, and the steps behind it wait. On 0.59.x that tick
# leaves the step out, though it starts the steps behind it, and the next tick
# starts the step. An older koto takes the leftover for this run's child.
setup leftover-a "$THREE"
(cd "$REPO" && koto next leftover-a.step-1 --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1 \
    && koto session cleanup "$SESSION" >/dev/null 2>&1 \
    && koto init "$SESSION" --template "$TPL/parent.md" >/dev/null 2>&1 \
    && koto next "$SESSION" --with-data @"$WORK/$SESSION/evidence.json" --no-cleanup >/dev/null 2>&1)
sg next "$SESSION" 2 "$TASKS"
if [ -n "$SECOND" ]; then
    if [ "${KOTO_VERSION%%.*}" -eq 0 ] && [ "$KOTO_MINOR" -lt 60 ]; then
        expect "leftover: the step koto left out is reported" 0 "group=none" "unlisted=step-1"
        lacks "leftover: a step behind it is not started early" "step=step-2"
        (cd "$REPO" && koto next "$SESSION" --no-cleanup >/dev/null 2>&1)
        sg next "$SESSION" 2 "$TASKS"
    fi
    expect "leftover: next names the child koto started for the step" 0 "group=1 mode=checkout" "step=step-1 child=leftover-a.step-1-2"
    lacks "leftover: the steps behind it still wait for it" "step=step-2"
    finish step-1
    sg next "$SESSION" 2 "$TASKS"
    expect "leftover: they start once it has ended" 0 "group=1 mode=worktrees" "step=step-2 child=$(child_of step-2)" "step=step-3 child=$(child_of step-3)"
else
    lacks "leftover: this koto takes the leftover for step 1's child, so nothing is unlisted" "unlisted="
fi

# --- the gate, as execute.md ships it -----------------------------------------------

TEMPLATE="$SCRIPT_DIR/../koto-templates/execute.md"
PLUGIN=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
GATE="$WORK/gate"
mkdir -p "$GATE"
cp "$TPL/child.md" "$GATE/child.md"
{
    printf '%s\n' '---' 'name: step-group-gate-fixture' 'version: "1.0"' \
        'description: spawn_and_await as shipped, between two stub terminals.' \
        'initial_state: spawn_and_await' 'variables:' \
        '  PLUGIN_ROOT:' '    description: plugin root' '    required: true' \
        '  PLAN_DOC:' '    description: the PLAN parked_state reads' '    default: ""' 'states:'
    awk '
        $0 == "  spawn_and_await:" { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^---$/ { exit }
        found { print }
    ' "$TEMPLATE" | sed 's|default_template: .*|default_template: ./child.md|'
    # The parked-step targets are stubs too: no step here is parked, so
    # parked_state.sh exits 0 and none of them is reached.
    printf '%s\n' '  pr_finalization:' '    terminal: true' '  escalate:' '    terminal: true'
    for st in escalate_parked waiting_record escalate_upstream_drift; do
        printf '%s\n' "  $st:" '    terminal: true'
    done
    printf '%s\n' '---' '' '## spawn_and_await' '' 'The state under test.' '' \
        '## pr_finalization' '' 'Stub.' '' '## escalate' '' 'Stub.'
    for st in escalate_parked waiting_record escalate_upstream_drift; do
        printf '%s\n' '' "## $st" '' 'Stub.'
    done
} > "$GATE/fixture.md"
# The cut-out states name unit_ended: its shipped declarations.
unit_ended_fixture "$TEMPLATE" "$GATE/fixture.md" || exit 1
mkdir -p "$GATE/repo"
git -C "$GATE/repo" init -q -b "$SHARED" .

# gate_run <session> <status of b> [<record line>...]: two children, a at done
# and b at <status>, the record seeded, then one bare tick. STATE is where the
# parent stands and BLOCK the gates that hold it.
STATE=""
BLOCK=""
gate_tick() {
    local resp
    resp=$(cd "$GATE/repo" && koto next "$1" --no-cleanup 2>/dev/null)
    STATE=$(printf '%s' "$resp" | jq -r '.state // "none"')
    BLOCK=$(printf '%s' "$resp" | jq -r '[.blocking_conditions[]? | .name] | join(",")')
}
gate_run() {
    local s=$1 status=$2
    shift 2
    printf '{"tasks": [{"name": "a"}, {"name": "b"}]}\n' > "$WORK/gate-tasks.json"
    (cd "$GATE/repo" && koto init "$s" --template "$GATE/fixture.md" --var PLUGIN_ROOT="$PLUGIN" >/dev/null 2>&1 \
        && koto next "$s" --with-data @"$WORK/gate-tasks.json" --no-cleanup >/dev/null 2>&1)
    printf '{"status": "ok"}\n' > "$WORK/ev.json"
    (cd "$GATE/repo" && koto next "$s.a" --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
    printf '{"status": "%s"}\n' "$status" > "$WORK/ev.json"
    (cd "$GATE/repo" && koto next "$s.b" --with-data @"$WORK/ev.json" --no-cleanup >/dev/null 2>&1)
    [ $# -eq 0 ] || printf '%s\n' "$@" | (cd "$GATE/repo" && koto context add "$s" step_group.jsonl >/dev/null 2>&1)
    gate_tick "$s"
}
CUT_A='{"event":"cut","step":"a","worktree":"/nowhere","branch":"x--a","base":"0"}'
LANDED_A='{"event":"landed","step":"a","head":"0"}'

if grep -q '^      steps_landed:$' "$GATE/fixture.md"; then
    pass "the gate: the shipped spawn_and_await block has a steps_landed gate"
else
    fail "the gate: the shipped spawn_and_await block has no steps_landed gate"
fi
gate_run gate-none ok
check "the gate: every child done and no step ever cut goes to pr_finalization" '[ "$STATE" = pr_finalization ]'
gate_run gate-held ok "$CUT_A"
check "the gate: every child done with a cut step not landed holds at spawn_and_await on steps_landed" \
    '[ "$STATE" = spawn_and_await ] && case ",$BLOCK," in *,steps_landed,*) case ",$BLOCK," in *,parked_state,*) false ;; *) true ;; esac ;; *) false ;; esac'
printf '%s\n' "$CUT_A" "$LANDED_A" | (cd "$GATE/repo" && koto context add gate-held step_group.jsonl >/dev/null 2>&1)
gate_tick gate-held
check "the gate: the same run goes to pr_finalization once the step is recorded as landed" '[ "$STATE" = pr_finalization ]'
gate_run gate-failed blocked "$CUT_A"
check "the gate: a failed child routes to escalate whatever the record says" '[ "$STATE" = escalate ]'

# --- usage -----------------------------------------------------------------------

sg bogus
expect "usage: an unknown subcommand exits 64" 64
sg land "bad session" step-2 "$SHARED"
expect "usage: a session name with a space exits 64" 64

echo
echo "step-group_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
