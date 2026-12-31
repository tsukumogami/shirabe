#!/usr/bin/env bash
# retire-stalled_test.sh -- a stalled live batch retired by `/execute <PLAN>
# --retire-stalled` and replaced by a newer run, through real koto.
#
# execute-open.sh runs from a plugin tree whose scripts are the branch's and
# whose execute.md is a stand-in: one batch state that materializes the
# PLAN's steps (skip_dependents) and never leaves on its own, so a batch whose
# steps are all at terminals stands live, as a stalled run does. Its steps run
# a small child template: work, then done or done_blocked.
#
# Cases:
#   the stalled batch   execute-t's steps a, b (waiting on a) and c. a raises
#                       a question to the owner and ends at done_blocked; the
#                       batch itself raises one and parks b on it; b is
#                       skipped.
#   still running       while c is at work, --retire-stalled is
#                       error=not-stalled, exit 64: the batch is still live,
#                       at the same state, and both questions still open
#   the hint            once c is done, an open without the flag attaches the
#                       batch and names --retire-stalled on stderr
#   retired             with the flag: retired=, opened=replaced,
#                       moved_to=execute-t_r1, carried_questions=2 and
#                       session=, exit 0. The old batch is kept under
#                       execute-t_r1 with its three steps at their states.
#                       The new batch has no steps yet; it holds two
#                       open owner questions with the old content and the
#                       pull request a's is about, park.sh
#                       list shows a and b parked on them, open, and
#                       retired_batch.json names the old batch and maps each
#                       old identity to its new one. The owner's open list
#                       holds the new two and neither old one. No snapshot is
#                       left in the carry directory.
#   a coordinated PLAN  --retire-stalled is error=usage, exit 64
#   an interrupted carry execute-u, stalled the same way, retired with a
#                       shirabe whose `question raise` fails: retired=,
#                       opened=replaced, moved_to=, retire=pending,
#                       failed=retire, exit 70, the snapshot kept. The next
#                       open, without the flag, attaches the new batch and
#                       carries: carried_questions=2, exit 0, parked keys
#                       written, the snapshot gone.
#   incomplete content  execute-w, whose step a's question koto refuses to
#                       read as incomplete (a wrapped koto answers so for the
#                       identity in $T/refused, with the reason in
#                       $T/refused-why): failed=retire, exit 70, the
#                       batch and both questions as they were, and stderr has
#                       the command that withdraws the question. Once that has
#                       run, the batch retires and carries the other one. The
#                       same refusal for another reason is a failed read: it
#                       stops too, and never calls the question incomplete.
#                       So is an empty answer for the content (the reason
#                       `empty`): no snapshot, and nothing changed.
#   an old snapshot     execute-o, whose two questions were raised under older
#                       rules: no option says what happens next, and the parts
#                       are shorter than a new question's may be. The retire is
#                       interrupted, so the snapshot stands as an older
#                       plugin's does, and the next open finishes it: both
#                       questions carried, stored byte for byte as they were,
#                       and shown to the owner with what they lack named. The
#                       old ones still read after they are withdrawn, which is
#                       what `--carries` compares with. A snapshot changed by
#                       one character carries nothing
#   an old plugin's need execute-n, whose step a's need holds a word `raise`
#                       refuses. A frozen copy of 0.84.0's retire-batch.sh
#                       withdraws it and can't raise it again, because of that
#                       word: the snapshot keeps it. The next open with the
#                       branch's scripts carries it, stored byte for byte
#   renamed             execute-v, given its tasks twice so that koto 0.59.0
#                       and later name step a's child execute-v.a-2: its
#                       question is carried to step a
#   nothing to retire   --retire-stalled with no session opens a new one
#
# Usage: bash skills/execute/scripts/retire-stalled_test.sh
#   shirabe from SHIRABE_BIN, else the tree's target/release/shirabe, else
#   PATH. koto and jq on PATH.
#
# Exit codes: 0 all pass, or koto or jq is absent and every case skipped;
# 1 a case failed, or no shirabe with `question withdraw`.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd -P)

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "retire-stalled_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has_line() { # has_line <label> <line> <text>
    if grep -qxF -- "$2" <<<"$3"; then pass "$1"; else fail "$1: no line [$2] in [$3]"; fi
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

T=$(mktemp -d "${TMPDIR:-/tmp}/retire-stalled-test.XXXXXX") || { fail "mktemp failed"; finish; }
ktg_on_exit 'rm -rf "$T"'
export SHIRABE_STATE_DIR="$T/state"

# shirabe, first on PATH; `question raise` fails while $T/raise-fails exists.
mkdir -p "$T/bin"
printf '%s\n' '#!/usr/bin/env bash' \
    "if [ \"\${1:-}\" = question ] && [ \"\${2:-}\" = raise ] && [ -e \"$T/raise-fails\" ]; then echo 'raise refused by the test' >&2; exit 1; fi" \
    "exec \"$SHIRABE\" \"\$@\"" > "$T/bin/shirabe"
chmod +x "$T/bin/shirabe"
# koto, refusing the content of the question named in $T/refused, if any, as
# koto refuses incomplete content, for the reason in $T/refused-why, or, when that
# is `empty`, answering with nothing and exit 0. While $T/unread exists every
# content read answers that way, but for a question named in it. Every other
# call goes to the real one.
REAL_KOTO=$(command -v koto)
: > "$T/refused"
echo content_mismatch > "$T/refused-why"
cat > "$T/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-} \${3:-}" = "decisions content read" ] && [ -e "$T/unread" ]; then
    known=no
    for a in "\$@"; do ! grep -qxF -- "\$a" "$T/unread" || known=yes; done
    [ "\$known" = yes ] || exit 0
fi
if [ "\${1:-} \${2:-} \${3:-}" = "decisions content read" ] && [ -s "$T/refused" ]; then
    for a in "\$@"; do
        if [ "\$a" = "\$(cat "$T/refused")" ]; then
            [ "\$(cat "$T/refused-why")" != empty ] || exit 0
            printf '{"code":"invalid_decision","command":"decisions content read","field":"identity","reason":"%s"}\\n' "\$(cat "$T/refused-why")"
            exit 2
        fi
    done
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/bin/koto"
export PATH="$T/bin:$PATH"

# --- the plugin tree: the branch's scripts, a stand-in execute.md ----------------

P="$T/plugin"
mkdir -p "$P/skills/execute/koto-templates"
ln -s "$REPO/skills/execute/scripts" "$P/skills/execute/scripts"
ln -s "$REPO/scripts" "$P/scripts"
export CLAUDE_PLUGIN_ROOT="$P"
cat > "$P/skills/execute/koto-templates/execute.md" <<'EOF'
---
name: execute
version: "1.0"
initial_state: spawn_and_await
variables:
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
    rebind: true
states:
  spawn_and_await:
    gates:
      batch_done:
        type: children-complete
      held:
        type: command
        command: 'exit 2'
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
          gates.held.exit_code: 0
  pr_finalization:
    terminal: true
---

## spawn_and_await

The batch.

## pr_finalization

The end.
EOF
cat > "$P/skills/execute/koto-templates/child.md" <<'EOF'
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
for s in n o t u v w x fresh; do
    printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\n---\n\n# PLAN: %s\n' "$s" \
        > "$FIXREPO/docs/plans/PLAN-$s.md"
done
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\n---\n\n# PLAN: c\n' \
    > "$FIXREPO/docs/plans/PLAN-c.md"
# koto binds each session to the directory it was opened from: every tick runs
# from the fixture repository too.
cd "$FIXREPO" || { fail "cd $FIXREPO"; finish; }

# --- helpers ----------------------------------------------------------------------

# open <json tokens>: execute-open.sh from the fixture repository; OUT, ERR, RC.
open() {
    local d
    d=$(cd "$FIXREPO" && bash "$REPO/scripts/koto-open.sh" --alloc-dir) || { fail "koto-open.sh --alloc-dir"; return 1; }
    printf '%s' "$1" > "$d/tokens.json"
    OUT=$(cd "$FIXREPO" && bash "$P/skills/execute/scripts/execute-open.sh" "$d/tokens.json" 2> "$T/open.err")
    RC=$?
    ERR=$(cat "$T/open.err")
}
state() { koto status "$1" 2> /dev/null | jq -r '.current_state // empty'; }
submit() {
    printf '%s\n' "$2" > "$T/ev.json"
    koto next "$1" --no-cleanup --with-data "@$T/ev.json" > "$T/tick.out" 2> "$T/tick.err" \
        || fail "koto next $1 with $2: $(cat "$T/tick.out" "$T/tick.err")"
}
content() {
    jq -n --arg label "$2" '{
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
    }' > "$1"
}
# ask <session> <label> [<raise argument>...]: an undecided attempt and a
# question to the owner raised in <session>; its identity in $Q.
ask() {
    local in="$1"
    content "$T/q.json" "$2"
    "$SHIRABE" question attempt --in "$in" --what "$2" --result undecided > "$T/att.out" 2>&1 \
        || { fail "attempt in $in: $(cat "$T/att.out")"; return 1; }
    shift 2
    "$SHIRABE" question raise --in "$in" --content "$T/q.json" --attempt "$(jq -r '.id' "$T/att.out")" --to person:owner "$@" \
        > "$T/raise.out" 2>&1 || { fail "raise in $in: $(cat "$T/raise.out")"; return 1; }
    Q=$(jq -r '.identity // empty' "$T/raise.out")
}
# ask_old <session> <label>: a question to the owner in <session> as an older
# shirabe raised one, straight through koto, since `raise` takes it no more:
# the stored form, with no `next` in it. Its identity in $Q.
ask_old() {
    local in="$1" att id
    jq -cnj --arg label "$2" '{
        context: "The cache is lost.", problem: "Two stores fit.", ask: "Which store?",
        question: "The cache is lost.\n\nTwo stores fit.\n\nWhich store?",
        options: [{label: "SQLite", reason: "One file."}, {label: "Postgres", reason: "Shared."}],
        ground: "It is the team'"'"'s to run.", waiting: [], label: $label
    }' > "$T/old.json"
    att=$("$SHIRABE" question attempt --in "$in" --what "$2" --result undecided 2> "$T/old.err" | jq -r '.id // empty')
    koto decisions record --kind=escalate --outcome=escalated --subject=question=q "--subject=text=Which store?" \
        --subject=recipient=person:owner "--subject=label=$2" --subject=need=decision \
        "--subject=packet=sha256:$(sha256_of "$T/old.json")" "--basis=$in:$att" --by=session -- "$in" > "$T/old.rec" 2>> "$T/old.err"
    id=$(jq -r '.id // empty' "$T/old.rec")
    koto decisions content write "--file=$T/old.json" -- "$in" "$id" >> "$T/old.err" 2>&1 \
        && Q=$(jq -r '"\(.decision.session.id)/\(.id)"' "$T/old.rec") || Q=
    [ -n "$Q" ] || { fail "an old question in $in: $(cat "$T/old.err" "$T/old.rec")"; return 1; }
}
# need_old <session> <label>: a need to the owner in <session> as the
# coordinator's scripts of 0.84.0 raised one, its three options without a
# `next` and a file's path in its context, straight through koto, since
# `raise` takes no such word any more. Its identity in $Q.
need_old() {
    local in="$1" id
    jq -cnj --arg label "$2" '{
        context: "The release notes are written as docs/sign-in.md says.", problem: "The last step needs a sign-in.",
        ask: "Will you sign in?",
        question: "The release notes are written as docs/sign-in.md says.\n\nThe last step needs a sign-in.\n\nWill you sign in?",
        need: "credential", needed: "A sign-in to the package index.",
        options: [{label: "I signed in", reason: "The step goes on."}, {label: "Not now", reason: "The step waits."},
            {label: "Do it another way", reason: "Say how in your own words; the coordinator follows that instead."}],
        ground: "Only a person can sign in.", waiting: [], label: $label
    }' > "$T/old.json"
    koto decisions record --kind=escalate --outcome=escalated --subject=question=q "--subject=text=Will you sign in?" \
        --subject=recipient=person:owner "--subject=label=$2" --subject=need=credential \
        "--subject=packet=sha256:$(sha256_of "$T/old.json")" --by=session -- "$in" > "$T/old.rec" 2> "$T/old.err"
    id=$(jq -r '.id // empty' "$T/old.rec")
    koto decisions content write "--file=$T/old.json" -- "$in" "$id" >> "$T/old.err" 2>&1 \
        && Q=$(jq -r '"\(.decision.session.id)/\(.id)"' "$T/old.rec") || Q=
    [ -n "$Q" ] || { fail "an old need in $in: $(cat "$T/old.err" "$T/old.rec")"; return 1; }
}
sha256_of() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1; }
# about <session> <identity>: the pointers koto holds for a question.
about() { koto decisions show "$1" "${2##*/}" | jq -r '[.decision.evidence[]? | .value] | join(" ")'; }
owner_open() { koto decisions open --person owner | jq -r '[.questions[].identity] | sort | join(" ")'; }
question_open() { koto decisions history -- "$1" 2> /dev/null | jq -r '.open'; }

# stall <slug>: execute-<slug> opened through execute-open.sh, its steps a, b
# (waiting on a) and c materialized; a raises a question and is blocked, the
# batch raises one and parks b on it. c is left at work: finish it with
# `submit execute-<slug>.c '{"r":"ok"}'` and a tick of the batch. QA and QB
# are the two questions; a's names the pull request $ABOUT, the batch's none.
# `stall <slug> old` raises both as an older shirabe did, a's with no $ABOUT.
ABOUT=https://github.com/acme/widgets/pull/12
stall() {
    local s="execute-$1"
    open "[\"docs/plans/PLAN-$1.md\"]"
    has_line "$s opens" "opened=new" "$OUT"
    submit "$s" '{"tasks":[{"name":"a","waits_on":[]},{"name":"b","waits_on":["a"]},{"name":"c","waits_on":[]}]}'
    if [ "${2:-}" = old ]; then ask_old "$s.a" "step a store"; else ask "$s.a" "step a store" --about "$ABOUT"; fi || return 1
    QA=$Q
    if [ "${2:-}" = old ]; then ask_old "$s" "step b store"; else ask "$s" "step b store"; fi || return 1
    QB=$Q
    printf '%s' "$QB" | koto context add "$s" parked/b > /dev/null
    printf 'yes' | koto context add "$s" parked_ever > /dev/null
    submit "$s.a" '{"r":"bad"}'
    koto next "$s" --no-cleanup > /dev/null 2>&1
}

# --- the stalled batch ----------------------------------------------------------------

stall t || finish

open '["docs/plans/PLAN-t.md","--retire-stalled"]'
eq "a step still running: --retire-stalled exits 64" 64 "$RC"
eq "a step still running: error=not-stalled" "error=not-stalled" "$OUT"
eq "a step still running: the batch is still live at spawn_and_await" spawn_and_await "$(state execute-t)"
eq "a step still running: a's question is still open" true "$(question_open "$QA")"
eq "a step still running: the batch's question is still open" true "$(question_open "$QB")"
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-t.retire.json" ]; then
    pass "a step still running: no snapshot is written"
else
    fail "a step still running: a snapshot was written"
fi

submit execute-t.c '{"r":"ok"}'
koto next execute-t --no-cleanup > /dev/null 2>&1

open '["docs/plans/PLAN-t.md"]'
has_line "stalled, no flag: the open attaches the batch" "opened=attached" "$OUT"
case "$ERR" in
    *"--retire-stalled"*) pass "stalled, no flag: stderr names --retire-stalled" ;;
    *) fail "stalled, no flag: stderr does not name --retire-stalled: [$ERR]" ;;
esac

# --- retired ----------------------------------------------------------------------------

OLD_A=$(state execute-t.a)
open '["docs/plans/PLAN-t.md","--retire-stalled"]'
eq "retired: exit 0" 0 "$RC"
has_line "retired: retired=execute-t" "retired=execute-t" "$OUT"
has_line "retired: the open replaces the batch" "opened=replaced" "$OUT"
has_line "retired: the old batch is moved to execute-t_r1" "moved_to=execute-t_r1" "$OUT"
has_line "retired: two questions carried" "carried_questions=2" "$OUT"
has_line "retired: session=execute-t" "session=execute-t" "$OUT"

eq "the record: execute-t_r1 keeps step a at its state" "$OLD_A" "$(state execute-t_r1.a)"
eq "the record: execute-t_r1 keeps step b skipped" skipped_due_to_dep_failure "$(state execute-t_r1.b)"
eq "the record: execute-t_r1 keeps step c done" done "$(state execute-t_r1.c)"
eq "the record: execute-t_r1 has three steps" 3 "$(koto workflows --children execute-t_r1 | jq 'length')"
eq "the new batch has no steps yet" 0 "$(koto workflows --children execute-t | jq 'length')"
eq "the new batch is at spawn_and_await" spawn_and_await "$(state execute-t)"

bash "$P/skills/execute/scripts/park.sh" list execute-t > "$T/park.out" 2>&1
NEW_A=$(awk '$1 == "a" { print $2 }' "$T/park.out")
NEW_B=$(awk '$1 == "b" { print $2 }' "$T/park.out")
eq "parked: a and b are parked, open" "a open b open" "$(awk '{ printf "%s%s %s", (NR > 1 ? " " : ""), $1, $3 }' "$T/park.out")"
if [ -n "$NEW_A" ] && [ "$NEW_A" != "$QA" ] && [ -n "$NEW_B" ] && [ "$NEW_B" != "$QB" ]; then
    pass "parked: each on a new identity"
else
    fail "parked: identities [$NEW_A] [$NEW_B], old [$QA] [$QB]"
fi
eq "listed: the owner's open questions are the two carried ones" "$(printf '%s\n' "$NEW_A" "$NEW_B" | sort | tr '\n' ' ' | sed 's/ $//')" "$(owner_open)"
eq "listed: the new batch lists both at its position" 2 "$(koto decisions open --at execute-t | jq '[.questions[] | select(.session == "execute-t")] | length')"
eq "the content: a's question carries its label" "step a store" "$(koto decisions content read "$NEW_A" | jq -r '.label')"
eq "the content: the asked question is the same" "Which store should the build cache use?" "$(koto decisions content read "$NEW_A" | jq -r '.ask')"
eq "the reference: a's question still names its pull request" "about:$ABOUT" "$(about execute-t "$NEW_A")"
eq "the reference: the batch's question still names none" "" "$(about execute-t "$NEW_B")"

# A stored reference `raise` would refuse is left behind, so it can't stop a carry.
eval "$(sed -n '/^about_of() {/,/^}/p' "$P/skills/execute/scripts/retire-batch.sh")"
shown() { jq -cn --args '{decision: {evidence: [$ARGS.positional[] | {kind: "pointer", value: .}]}}' "$@"; }
eq "a reference read back: one whole URL" "https://github.com/a/b.c/issues/7" "$(shown "x" "about:https://github.com/a/b.c/issues/7" | about_of)"
for bad in "a/b#7" "https://github.com/a/../pull/7" "https://github.com/a/b/pull/0" "https://github.com/a/b/pull/7/files" \
    "https://evil.example/a/b/pull/7" "https://github.com/a/b/pull/7
x"; do
    eq "a reference read back: [$bad] is dropped" "" "$(shown "about:$bad" | about_of)"
done
eq "a reference read back: two are dropped" "" "$(shown "about:$ABOUT" "about:$ABOUT" | about_of)"

RB=$(koto context get execute-t retired_batch.json)
eq "retired_batch.json: the batch it retired" execute-t "$(jq -r '.retired' <<<"$RB")"
eq "retired_batch.json: where it went" execute-t_r1 "$(jq -r '.moved_to' <<<"$RB")"
eq "retired_batch.json: a's question, old to new" "$NEW_A" "$(jq -r --arg q "$QA" '.questions[] | select(.from == $q) | .to' <<<"$RB")"
eq "retired_batch.json: the batch's question, old to new, parking b" "$NEW_B b" \
    "$(jq -r --arg q "$QB" '.questions[] | select(.from == $q) | "\(.to) \(.steps | join(","))"' <<<"$RB")"
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-t.retire.json" ]; then
    pass "retired: no snapshot is left"
else
    fail "retired: the snapshot is left behind"
fi
if koto session list --state 2> /dev/null | jq -e '.[] | select(.id == "execute-t_r1")' > /dev/null; then
    pass "the record: execute-t_r1 is listed as a session"
else
    fail "the record: execute-t_r1 is not listed"
fi

# --- a coordinated PLAN ---------------------------------------------------------------------

open '["docs/plans/PLAN-c.md","--retire-stalled"]'
eq "a coordinated PLAN: exit 64" 64 "$RC"
eq "a coordinated PLAN: error=usage" "error=usage" "$OUT"

# --- an interrupted carry -----------------------------------------------------------------------

stall u || finish
submit execute-u.c '{"r":"ok"}'
koto next execute-u --no-cleanup > /dev/null 2>&1
: > "$T/raise-fails"
open '["docs/plans/PLAN-u.md","--retire-stalled"]'
rm -f "$T/raise-fails"
eq "interrupted: exit 70" 70 "$RC"
has_line "interrupted: retired=execute-u" "retired=execute-u" "$OUT"
has_line "interrupted: the batch is replaced" "opened=replaced" "$OUT"
has_line "interrupted: moved to execute-u_r1" "moved_to=execute-u_r1" "$OUT"
has_line "interrupted: retire=pending" "retire=pending" "$OUT"
has_line "interrupted: failed=retire" "failed=retire" "$OUT"
if [ -f "$SHIRABE_STATE_DIR/execute-carry/execute-u.retire.json" ]; then
    pass "interrupted: the snapshot is kept"
else
    fail "interrupted: no snapshot kept"
fi
open '["docs/plans/PLAN-u.md"]'
eq "resumed: exit 0" 0 "$RC"
has_line "resumed: the new batch is attached" "opened=attached" "$OUT"
has_line "resumed: two questions carried" "carried_questions=2" "$OUT"
eq "resumed: a and b are parked, open" "a open b open" \
    "$(bash "$P/skills/execute/scripts/park.sh" list execute-u 2>&1 | awk '{ printf "%s%s %s", (NR > 1 ? " " : ""), $1, $3 }')"
eq "resumed: a's question still names its pull request" "about:$ABOUT" \
    "$(about execute-u "$(bash "$P/skills/execute/scripts/park.sh" list execute-u 2>&1 | awk '$1 == "a" { print $2 }')")"
eq "resumed: retired_batch.json names execute-u_r1" execute-u_r1 "$(koto context get execute-u retired_batch.json | jq -r '.moved_to')"
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-u.retire.json" ]; then
    pass "resumed: the snapshot is gone"
else
    fail "resumed: the snapshot is left behind"
fi

# --- a carry whose raised questions can't be read back --------------------------------------------

stall x || finish
submit execute-x.c '{"r":"ok"}'
koto next execute-x --no-cleanup > /dev/null 2>&1
: > "$T/raise-fails"
open '["docs/plans/PLAN-x.md","--retire-stalled"]'
rm -f "$T/raise-fails"
eq "unread: the carry is left for the next open" "70 failed=retire" "$RC $(grep -x 'failed=retire' <<<"$OUT")"
: > "$T/unread"
OPEN_BEFORE=$(owner_open)
open '["docs/plans/PLAN-x.md"]'
eq "unread, the old questions too: nothing is raised, and the carry is left again" "70 $OPEN_BEFORE" "$RC $(owner_open)"
printf '%s\n' "$QA" "$QB" > "$T/unread"
open '["docs/plans/PLAN-x.md"]'
rm -f "$T/unread"
eq "unread: exit 0" 0 "$RC"
has_line "unread: both questions are carried" "carried_questions=2" "$OUT"
eq "unread: a and b are parked, open" "a open b open" \
    "$(bash "$P/skills/execute/scripts/park.sh" list execute-x 2>&1 | awk '{ printf "%s%s %s", (NR > 1 ? " " : ""), $1, $3 }')"
eq "unread: retired_batch.json names the two questions now open" \
    "$(bash "$P/skills/execute/scripts/park.sh" list execute-x 2>&1 | awk '{ print $2 }' | sort | tr '\n' ' ')" \
    "$(koto context get execute-x retired_batch.json | jq -r '.questions[].to' | sort | tr '\n' ' ')"
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-x.retire.json" ]; then
    pass "unread: nothing is left to carry"
else
    fail "unread: the snapshot is left behind"
fi
OPEN_BEFORE=$(owner_open)
open '["docs/plans/PLAN-x.md"]'
eq "unread, second open: exit 0" 0 "$RC"
case "$OUT" in *carried_questions=*) fail "unread, second open: questions were carried again: [$OUT]" ;; *) pass "unread, second open: nothing is carried again" ;; esac
eq "unread, second open: the same questions are open" "$OPEN_BEFORE" "$(owner_open)"

# --- a question whose stored content koto refuses as incomplete ---------------------------------

stall w || finish
submit execute-w.c '{"r":"ok"}'
koto next execute-w --no-cleanup > /dev/null 2>&1
printf '%s' "$QA" > "$T/refused"
echo another_reason > "$T/refused-why"
open '["docs/plans/PLAN-w.md","--retire-stalled"]'
eq "refused for another reason: exit 70, failed=retire" "70 failed=retire" "$RC $OUT"
case "$ERR" in
    *"is incomplete"*) fail "refused for another reason: stderr calls the question incomplete: [$ERR]" ;;
    *"could not read the content of $QA"*) pass "refused for another reason: stderr says the content could not be read" ;;
    *) fail "refused for another reason: stderr does not name the failed read: [$ERR]" ;;
esac
eq "refused for another reason: the batch is still live at spawn_and_await" spawn_and_await "$(state execute-w)"
echo empty > "$T/refused-why"
open '["docs/plans/PLAN-w.md","--retire-stalled"]'
eq "an empty answer: exit 70, failed=retire" "70 failed=retire" "$RC $OUT"
case "$ERR" in
    *"could not read the content of $QA"*"nothing was changed"*) pass "an empty answer: stderr says the content could not be read and nothing was changed" ;;
    *) fail "an empty answer: stderr does not name the failed read: [$ERR]" ;;
esac
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-w.retire.json" ]; then
    pass "an empty answer: no snapshot is written"
else
    fail "an empty answer: a snapshot was written"
fi
eq "an empty answer: the batch is still live at spawn_and_await" spawn_and_await "$(state execute-w)"
eq "an empty answer: both questions are still open" "true true" "$(question_open "$QA") $(question_open "$QB")"
echo content_mismatch > "$T/refused-why"
open '["docs/plans/PLAN-w.md","--retire-stalled"]'
eq "incomplete: exit 70" 70 "$RC"
eq "incomplete: failed=retire, and nothing else on stdout" "failed=retire" "$OUT"
case "$ERR" in
    *"$QA is incomplete"*"Steps it holds: a."*"shirabe question withdraw $QA --in execute-w.a"*) pass "incomplete: stderr names the question, its step and the command that withdraws it" ;;
    *) fail "incomplete: stderr does not say what to do about $QA: [$ERR]" ;;
esac
case "$ERR" in
    *"nothing was changed"*) pass "incomplete: stderr says nothing was changed" ;;
    *) fail "incomplete: stderr does not say nothing was changed: [$ERR]" ;;
esac
if [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-w.retire.json" ]; then
    pass "incomplete: no snapshot is written"
else
    fail "incomplete: a snapshot was written"
fi
eq "incomplete: the batch is still live at spawn_and_await" spawn_and_await "$(state execute-w)"
eq "incomplete: both questions are still open" "true true" "$(question_open "$QA") $(question_open "$QB")"
shirabe question withdraw "$QA" --in execute-w.a --reason 'incomplete question' > "$T/withdraw.out" 2>&1 \
    || fail "incomplete: the command stderr names fails: $(cat "$T/withdraw.out")"
open '["docs/plans/PLAN-w.md","--retire-stalled"]'
eq "incomplete: once it is withdrawn, exit 0" 0 "$RC"
has_line "incomplete: and the batch is replaced" "opened=replaced" "$OUT"
has_line "incomplete: and the other question is carried" "carried_questions=1" "$OUT"
: > "$T/refused"

# --- a snapshot of questions an older shirabe raised --------------------------------------------

stall o old || finish
submit execute-o.c '{"r":"ok"}'
koto next execute-o --no-cleanup > /dev/null 2>&1
content "$T/q.json" "step a store"
jq 'del(.options[].next)' "$T/q.json" > "$T/q.old.json"
"$SHIRABE" question attempt --in execute-o --what "a new one" --result undecided > "$T/att.out" 2>&1
"$SHIRABE" question raise --in execute-o --content "$T/q.old.json" --attempt "$(jq -r '.id' "$T/att.out")" --to person:owner > "$T/raise.out" 2> "$T/raise.err"
eq "old questions: raised as a new one, a question with no \`next\` is refused" "1 options[0].next" "$? $(jq -r '.error.field' "$T/raise.out")"
koto decisions content read "$QA" > "$T/old-a.json"
koto decisions content read "$QB" > "$T/old-b.json"
SNAP="$SHIRABE_STATE_DIR/execute-carry/execute-o.retire.json"
: > "$T/raise-fails"
open '["docs/plans/PLAN-o.md","--retire-stalled"]'
rm -f "$T/raise-fails"
eq "old questions: the carry is left for the next open" "70 failed=retire" "$RC $(grep -x 'failed=retire' <<<"$OUT")"
eq "old questions: neither option of the snapshot's two says what happens next" "2 false" \
    "$(jq -r '"\(.questions | length) \([.questions[].content.options[] | has("next") or (.reason | contains("What happens next"))] | any)"' "$SNAP")"
eq "old questions: withdrawn, each still reads as it was stored" "false false same same" \
    "$(question_open "$QA") $(question_open "$QB") $(koto decisions content read "$QA" | cmp -s - "$T/old-a.json" && echo same) $(koto decisions content read "$QB" | cmp -s - "$T/old-b.json" && echo same)"

# The flag finds no stalled run any more. It refuses, and what the retire still
# owes stays for the plain open.
cp "$SNAP" "$T/snapshot.json"
OPEN_BEFORE=$(owner_open)
open '["docs/plans/PLAN-o.md","--retire-stalled"]'
eq "old questions: the flag once more is refused, and the snapshot stays" "64 error=not-stalled same" \
    "$RC $(grep -x 'error=not-stalled' <<<"$OUT") $(cmp -s "$SNAP" "$T/snapshot.json" && echo same)"
eq "old questions: that refusal carried nothing" "$OPEN_BEFORE" "$(owner_open)"

# One character changed in what the snapshot holds is another question.
jq -c '.questions[].content.options[0].reason = "One file!"' "$T/snapshot.json" > "$SNAP"
open '["docs/plans/PLAN-o.md"]'
eq "old questions: a snapshot changed by one character carries nothing" "70 $OPEN_BEFORE" "$RC $(owner_open)"
cp "$T/snapshot.json" "$SNAP"

open '["docs/plans/PLAN-o.md"]'
eq "old questions: the next open finishes the retire" 0 "$RC"
has_line "old questions: two questions carried" "carried_questions=2" "$OUT"
bash "$P/skills/execute/scripts/park.sh" list execute-o > "$T/park.out" 2>&1
eq "old questions: a and b are parked, open" "a open b open" "$(awk '{ printf "%s%s %s", (NR > 1 ? " " : ""), $1, $3 }' "$T/park.out")"
OA=$(awk '$1 == "a" { print $2 }' "$T/park.out")
OB=$(awk '$1 == "b" { print $2 }' "$T/park.out")
eq "old questions: each stored byte for byte as it was" "same same" \
    "$(koto decisions content read "$OA" | cmp -s - "$T/old-a.json" && echo same) $(koto decisions content read "$OB" | cmp -s - "$T/old-b.json" && echo same)"
"$SHIRABE" question render "$OA" > "$T/old.render.json" 2> "$T/old.err"
eq "old questions: the owner sees it, with what it lacks named" 'true ["SQLite","Postgres"]' \
    "$(jq -r '"\(.prompts[0].message | contains("Not recorded: what happens next, for \"SQLite\", \"Postgres\".")) \([.prompts[0].questions[0].options[].label] | tojson)"' "$T/old.render.json")"
if [ ! -e "$SNAP" ]; then pass "old questions: the snapshot is gone"; else fail "old questions: the snapshot is left behind"; fi

# --- a need another plugin's retire can't raise again --------------------------------------------

# A session keeps the plugin it started with. 0.84.0's retire-batch.sh raises
# what it carries as a new question, without `--carries`. A need with a word a
# person can't look up is then refused, after the old one was withdrawn; the
# snapshot keeps it for a plugin that names the old question.
OLD_RB="$T/old-scripts/retire-batch.sh"
mkdir -p "$T/old-scripts"
cp "$SCRIPT_DIR/testdata/retire-batch-0.84.0.sh" "$OLD_RB"
cp "$SCRIPT_DIR/park-lib.sh" "$SCRIPT_DIR/step-child.sh" "$T/old-scripts/"
SNAP="$SHIRABE_STATE_DIR/execute-carry/execute-n.retire.json"
open '["docs/plans/PLAN-n.md"]'
submit execute-n '{"tasks":[{"name":"a","waits_on":[]}]}'
need_old execute-n.a "step a sign-in" || finish
QN=$Q
submit execute-n.a '{"r":"bad"}'
koto next execute-n --no-cleanup > /dev/null 2>&1
koto decisions content read "$QN" > "$T/need.json"
mkdir -p "$SHIRABE_STATE_DIR/execute-carry"
bash "$OLD_RB" retire execute-n "$SNAP" > "$T/old.out" 2> "$T/old.err"
eq "an old plugin's need: its script retires the batch" "0 retired=execute-n" "$? $(cat "$T/old.out" "$T/old.err")"
# The open that replaces the batch, stopped before it carries.
: > "$T/raise-fails"
open '["docs/plans/PLAN-n.md"]'
rm -f "$T/raise-fails"
has_line "an old plugin's need: the batch is replaced" "opened=replaced" "$OUT"
OPEN_BEFORE=$(owner_open)

bash "$OLD_RB" carry execute-n "$SNAP" > "$T/old.out" 2> "$T/old.err"
eq "an old plugin's need: its script can't carry it" "2 " "$? $(cat "$T/old.out")"
has_line "an old plugin's need: its script says which" "retire-batch: could not raise $QN again in execute-n" "$(cat "$T/old.err")"
# The one word, and nothing else, is what stops it: the same call with an
# ordinary word in its place is taken.
jq -c '.questions[0].content' "$SNAP" > "$T/q.json"
"$SHIRABE" question raise --in execute-t --content "$T/q.json" --to person:owner > "$T/raise.out" 2> /dev/null
eq "an old plugin's need: raised as a new one, it is refused for its word" \
    "1 context docs/sign-in.md file-path" "$? $(jq -r '.error.words[] | "\(.part) \(.word) \(.kind)"' "$T/raise.out")"
has_line "an old plugin's need: its script was given that refusal" "shirabe question raise: $(jq -r '.error.message' "$T/raise.out")" "$(cat "$T/old.err")"
case "$(cat "$T/old.err")" in
    *"name it with \`--carries\`"*) pass "an old plugin's need: the refusal names --carries" ;;
    *) fail "an old plugin's need: the refusal doesn't name --carries: [$(cat "$T/old.err")]" ;;
esac
eq "an old plugin's need: withdrawn, and the owner has no new question" "false same" \
    "$(question_open "$QN") $([ "$(owner_open)" = "$OPEN_BEFORE" ] && echo same)"
eq "an old plugin's need: the snapshot holds it, not carried" "$QN []" "$(jq -r '.questions[] | "\(.identity) [\(.carried)]"' "$SNAP")"
sed 's/docs\/sign-in\.md/the sign-in guide/' "$T/q.json" > "$T/q.plain.json"
"$SHIRABE" question raise --in execute-t --content "$T/q.plain.json" --to person:owner > "$T/raise.out" 2>&1
eq "an old plugin's need: with an ordinary word it would have been taken" 0 "$?"

open '["docs/plans/PLAN-n.md"]'
eq "an old plugin's need: this plugin's open carries it" 0 "$RC"
has_line "an old plugin's need: one question carried" "carried_questions=1" "$OUT"
bash "$P/skills/execute/scripts/park.sh" list execute-n > "$T/park.out" 2>&1
eq "an old plugin's need: step a is parked, open" "a open" "$(awk '{ print $1, $3 }' "$T/park.out")"
NN=$(awk '$1 == "a" { print $2 }' "$T/park.out")
eq "an old plugin's need: the owner has it, stored byte for byte as it was" "yes same" \
    "$(grep -qF -- " $NN " <<<" $(owner_open) " && echo yes) $(koto decisions content read "$NN" | cmp -s - "$T/need.json" && echo same)"
if [ ! -e "$SNAP" ]; then pass "an old plugin's need: the snapshot is gone"; else fail "an old plugin's need: the snapshot is left behind"; fi

# --- a step whose child koto named otherwise ----------------------------------------------------

# The batch is rewound and given its tasks twice, so from koto 0.59.0 step a's
# child is execute-v.a-2 (an older koto uses execute-v.a again). Its question
# is carried to step a, the name the PLAN knows.
EXEC_STAND_IN="$P/skills/execute/koto-templates/execute.md"
cp "$EXEC_STAND_IN" "$T/execute-stand-in.md"
awk '
    $0 == "initial_state: spawn_and_await" { print "initial_state: before"; next }
    $0 == "states:" { print; print "  before:"; print "    accepts:"; print "      ready:"; print "        type: enum"
                      print "        values: [\"yes\"]"; print "        required: true"; print "    transitions:"
                      print "      - target: spawn_and_await"; print "        when:"; print "          ready: \"yes\""; next }
    $0 == "## spawn_and_await" { print "## before"; print ""; print "Before the batch."; print "" }
    { print }
' "$T/execute-stand-in.md" > "$EXEC_STAND_IN"
kid() { koto workflows --children "$1" 2> /dev/null | jq -r --arg s "$2" '.[] | select(.task_name == $s) | .name'; }
open '["docs/plans/PLAN-v.md"]'
has_line "renamed: the batch opens" "opened=new" "$OUT"
V_TASKS='{"tasks":[{"name":"a","waits_on":[]},{"name":"b","waits_on":["a"]}]}'
submit execute-v '{"ready":"yes"}'
submit execute-v "$V_TASKS"
# Step a's first child has ended, as the opener never replaces a batch with
# live work under it. The batch isn't ticked, so step b never starts.
submit "$(kid execute-v a)" '{"r":"bad"}'
koto rewind execute-v > "$T/rewind.out" 2>&1 || fail "koto rewind execute-v: $(cat "$T/rewind.out")"
submit execute-v '{"ready":"yes"}'
submit execute-v "$V_TASKS"
VA=$(kid execute-v a)
# koto can need a second tick to start a step whose plain name is taken.
[ -n "$VA" ] || { koto next execute-v --no-cleanup > /dev/null 2>&1; VA=$(kid execute-v a); }
KOTO_MINOR=$(koto version | head -n 1 | sed -n 's/^koto v\{0,1\}0\.\([0-9]*\).*$/\1/p')
if [ "${KOTO_MINOR:-99}" -ge 59 ]; then V_WANT=execute-v.a-2; else V_WANT=execute-v.a; fi
eq "renamed: step a's child has the name this koto gives it" "$V_WANT" "$VA"
ask "$VA" "step a store"
submit "$VA" '{"r":"bad"}'
koto next execute-v --no-cleanup > /dev/null 2>&1
open '["docs/plans/PLAN-v.md","--retire-stalled"]'
eq "renamed: exit 0" 0 "$RC"
has_line "renamed: one question carried" "carried_questions=1" "$OUT"
eq "renamed: it parks step a, not a step named after the child" "a open" \
    "$(bash "$P/skills/execute/scripts/park.sh" list execute-v 2>&1 | awk '{ printf "%s%s %s", (NR > 1 ? " " : ""), $1, $3 }')"
cp "$T/execute-stand-in.md" "$EXEC_STAND_IN"

# --- nothing to retire ----------------------------------------------------------------------------

open '["docs/plans/PLAN-fresh.md","--retire-stalled"]'
eq "no session: exit 0" 0 "$RC"
has_line "no session: a new batch opens" "opened=new" "$OUT"
case "$OUT" in *retired=*) fail "no session: something was retired: [$OUT]" ;; *) pass "no session: nothing is retired" ;; esac

finish
