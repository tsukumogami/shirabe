#!/usr/bin/env bash
# run-close_test.sh -- a /work-on or /execute run stops at its end while its
# worktree isn't closed, and leaves a run-end brief once it is.
#
# The shipped closing states of work-on.md, execute.md and
# execute-coordinated.md run under a real koto with the real run-close.sh,
# closing-step.sh, handoff-brief.sh and session-role.sh, in a real repository
# with a real (bare) remote. The states around them are stubs, and gh is a
# stand-in for `pr list`: it answers with the number of one open pull request or
# with the merged ones and their heads, and it can fail, be slow or be missing.
#
# Cases:
#   routes      in each template, every edge that ends a finished run enters the
#               closing state, and the ones that don't are the ones the design
#               lists; the gates can't be overridden
#   each ending work-on (pr_ready, already_complete), exit_closing, execute
#               (mergeable, awaiting) and coordinated (ready): a stray file and
#               an uncommitted change hold the run and are named; no brief is
#               written meanwhile; once cleared the run asks for the brief, and
#               once it's written the run reaches its own ending; the brief
#               names the run, the branch and the pull request
#   the head    for work-on, awaiting and coordinated: an unpushed commit holds
#               the run and is named; once pushed it sends the run back to CI
#               (coordinated: to its loop), and so does one pushed after
#               the check passed; the second lap records the head afresh. An
#               already_complete run has no head to hold to
#   without -u  a branch whose upstream is still origin/main, pushed by name:
#               its pushed commits don't stop the run and the brief names its
#               own pushed head; a commit that is only here stops it, is the
#               only one named, and takes one lap through CI once pushed
#   single-     in a single-branch clone, which keeps no ref for the branch, a
#   branch      pushed branch doesn't stop the run; a commit that is only here
#               does, and once pushed it takes one lap through CI
#   the remote  before a commit stops the run the remote is asked once where the
#   is asked    branch stands, and not at all when everything is pushed. A push
#               whose answer was lost counts, also under another branch name or
#               on a fork. A branch whose name only ends the same way, a read
#               that fails or hangs, and a head this clone lacks don't, and the
#               line says which. No address is shown and no password asked for
#   no push     a run told not to push ends at done_blocked with that reason,
#               and the directive says it doesn't push; no brief
#   no brief    a brief that can't be written ends the run at done_blocked
#   before      files and edits there before the run are named and don't stop
#               it; a later one does; a successor copies the record, and one
#               whose predecessor has none gets none
#   merged      a pull request already merged when /execute or a coordinated run
#               reaches its end gets the check, and the brief when one can be
#               written, and ends merged in each case here: with something left,
#               merged at another head, GitHub down, the worktree gone, or a
#               check that timed out. What was left is named in the result, and
#               in the brief when there is one, and still there
#   merged      merged at a commit on top of HEAD, its branch deleted, for a
#   ahead       branch with its own upstream and one pushed without -u: the run
#               ends normally. When the clone lacks the merged head it stops and
#               names the fetch that settles it. An uncommitted change, a commit
#               made after the merge, a rewritten branch, and a merged pull
#               request of another branch still stop it
#   the limit   what can't be told doesn't hold a run for good: two missing
#               heads get a fetch each; with gh missing, a head nobody has, or
#               the two causes in turn, `blocked` ends the run with the commit
#               in its reason. The directives say to stop then, and to name
#               every file and commit in the way, or past 20 lines 20 of
#               them and both numbers. Nothing here counts an agent's tries
#   timeout     a closing gate that timed out has a way out in every template
#   children    a child passes both gates, and one whose issue was already
#               complete ends with no brief beside another run's file; one
#               stopped by its own verdict ends without entering exit_closing,
#               and koto rewind takes it back to decide_first, where resume
#               works; a root run's stop enters exit_closing; a role that can't
#               be read holds the check and is never taken for a child's; a
#               coordinated work item, which has no koto parent, is a child
#               by its SHARED_BRANCH, even when its role can't be read, and a
#               dispatched root run isn't one; an item already complete reads
#               as a terminal the coordinated run goes on from; a session with
#               no koto parent to be read and no log is never taken for a child
#   the script  usage and environment faults exit 2; a branch with no upstream
#               passes when a remote branch holds HEAD; a commit on another
#               remote branch, but not on the branch's own, stops
#   the record  files are matched with the record by their whole line, whatever
#               their names hold; a record that can't be read or compared exits
#               2; more older files start no more programs to compare them; a
#               name or a commit subject that ends in half a UTF-8 character
#               hides and excuses no other; log.showSignature adds no line to
#               the commits named
#   parts       every ending is in one part, and one script case runs each part
#
# Usage: bash scripts/run-close_test.sh [work-on|execute|coordinated|shared]
#
# With no argument every case runs. A part runs the cases of its own endings
# (endings_of), and `shared` the ones that belong to no single ending; the four
# together are the whole suite, with `parts` in each. A script case is stopped
# after 300 seconds, so scripts/cases/run-end.sh runs one part at a time.
#
# Exit codes: 0 all pass, 1 a failure, 2 no such part, 87 koto or jq absent.
#
# bash 3.2.

set -uo pipefail
# shellcheck source=lib/koto-test-guard.sh disable=SC1091
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/lib/unit-ended-fixture.sh" || exit 1

SRC_ROOT=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)

# An ending added to ending() goes into a part here; `parts` fails until it does,
# and until a script case runs that part.
PARTS="work-on execute coordinated shared"
endings_of() {
    case "$1" in
        work-on)     echo "work-on already-complete not-worth-doing" ;;
        execute)     echo "mergeable awaiting merged" ;;
        coordinated) echo "coordinated coord-merged" ;;
    esac
}
PART=all
if [ $# -gt 0 ]; then
    PART=$1
    case " $PARTS " in *" $PART "*) ;; *) PART="" ;; esac
    if [ $# -gt 1 ] || [ -z "$PART" ]; then
        echo "usage: run-close_test.sh [${PARTS// /|}]" >&2
        exit 2
    fi
fi

for tool in koto jq git; do
    command -v "$tool" >/dev/null || suite_skip "$tool is not on PATH -- no case ran"
done

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] is not in [$(printf '%.600s' "$3")]" ;; esac; }
hasnt() { case "$3" in *"$2"*) fail "$1: [$2] is in [$(printf '%.600s' "$3")]" ;; *) pass "$1" ;; esac; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/run-close-test.XXXXXX") || exit 1
WORKDIR=$(CDPATH='' cd -P "$WORKDIR" && pwd -P) || exit 1
cleanup() { case "${WORKDIR:-}" in */run-close-test.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
mkdir -p "$HOME" "$WORKDIR/bin" "$WORKDIR/job/tmp"
unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID KOTO_SESSION HANDOFF_KEEP_RECORD
export CLAUDE_JOB_DIR="$WORKDIR/job"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main
git config --global commit.gpgsign false

# koto takes no `+` in a --var value, and a checkout's path may hold one.
ln -s "$SRC_ROOT" "$WORKDIR/plugin"
PLUGIN="$WORKDIR/plugin"
RC="$PLUGIN/scripts/run-close.sh"

cat >"$WORKDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
B="${0%/*}/.."
[ -f "$B/gh-down" ] && { echo "gh: down" >&2; exit 1; }
# gh-missing: what a shell answers when there is no gh. The host's own may sit in
# a system directory that has to stay on PATH.
[ -f "$B/gh-missing" ] && { echo "gh: command not found" >&2; exit 127; }
[ -f "$B/gh-slow" ] && sleep 4
# gh-merged holds the head pull request 7 was merged at, and on a further line
# that of 8; without it, 7 is open. gh-merged-from holds the branch they came
# from, when that isn't the asked one: asked for no branch, gh lists them all.
if [ -f "$B/gh-merged" ]; then
    if [ -f "$B/gh-merged-from" ]; then
        case "$*" in *"--head $(cat "$B/gh-merged-from") "*) ;; *"--head "*) exit 0 ;; esac
    fi
    case "$*" in
        *"--state merged"*"--json number,headRefOid "*)
            n=7
            while read -r h; do echo "$n $h"; n=$((n + 1)); done <"$B/gh-merged" ;;
        *"--state merged"*"--jq .[].headRefOid") cat "$B/gh-merged" ;;
    esac
    exit 0
fi
case "$*" in *"--state open"*) echo 7 ;; esac
EOF
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"
printf 'Built the thing. The next step is its review.\n' >"$WORKDIR/job/tmp/reasoning.md"

REPO="$WORKDIR/repo"
new_repo() {
    rm -rf "$REPO" "$WORKDIR/remote.git" "$WORKDIR/gh-merged" "$WORKDIR/gh-merged-from"
    git init -q --bare "$WORKDIR/remote.git"
    git init -q "$REPO"
    (cd "$REPO" && printf 'v1\n' >app.sh && git add app.sh && git commit -q -m "feat: start" \
        && git remote add origin "$WORKDIR/remote.git" && git push -q -u origin main \
        && git checkout -q -b feature/x && git commit -q --allow-empty -m "feat: x" \
        && git push -q -u origin feature/x) >/dev/null 2>&1
}

WO="$SRC_ROOT/skills/work-on/koto-templates/work-on.md"
EX="$SRC_ROOT/skills/execute/koto-templates/execute.md"
CO="$SRC_ROOT/skills/execute/koto-templates/execute-coordinated.md"

extract_state() {
    awk -v want="  $2:" '
        $0 == want { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^---$/ { exit }
        found && /^  #/ { next }
        found { print }' "$1"
}
directive() {
    awk -v want="## $2" '
        $0 == want { f = 1; next }
        f && /^## / { exit }
        f { print }' "$1"
}
# edges_to <template> <target>: the states with an edge to it, sorted.
edges_to() {
    awk -v t="      - target: $2" '
        /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { s = $1; sub(/:$/, "", s) }
        $0 == t { print s }' "$1" | sort -u | tr '\n' ' '
}

# --- the engine fixture -------------------------------------------------------------

# targets <state blocks>: every state their edges lead to, once each, but for
# unit_ended, which build copies from the shipped template.
targets() { awk '/^      - target:/ && $3 != "unit_ended" { print $3 }' <<<"$1" | sort -u; }

# build <file> <template> <entry> <state>...: a template whose start waits for
# `go`, then enters <entry>; the named states are the shipped ones and every
# other target is a stub: the way back to CI waits for `go`, the confirm read
# goes on to merged, and the rest stop.
build() {
    local out="$1" tpl="$2" entry="$3" s t blocks=""
    shift 3
    for s in "$@"; do
        blocks="$blocks$(extract_state "$tpl" "$s")
"
    done
    {
        printf '%s\n' '---' 'name: run-close-fixture' 'version: "1.0"' \
            'description: The shipped closing states.' 'initial_state: start' 'variables:' \
            '  PLUGIN_ROOT:' '    description: root' '    required: true' \
            '  SHARED_BRANCH:' '    description: branch' '    required: false' \
            '  ISSUE_REPO:' '    description: repository' '    required: false' \
            '  ISSUE_NUMBER:' '    description: issue' '    required: false' \
            '  PLAN_SLUG:' '    description: plan' '    required: false' \
            'states:' '  start:' '    accepts:' '      go:' '        type: enum' '        values: [now]' \
            '        required: true' '    transitions:' "      - target: $entry" '        when:' '          go: now'
        printf '%s' "$blocks"
        for t in $(targets "$blocks"); do
            case " $* " in *" $t "*) continue ;; esac
            case "$t" in
                ci_monitor|coord_loop)
                    # The way back: `go` re-enters the closing state.
                    printf '%s\n' "  $t:" '    accepts:' '      go:' '        type: enum' '        values: [again]' \
                        '        required: true' '    transitions:' '      - target: closing_check' '        when:' '          go: again' ;;
                merge_confirm|coord_merge_confirm)
                    # The confirm read, which saw the merge.
                    printf '%s\n' "  $t:" '    transitions:' '      - target: merged' \
                        '        context_assignments:' '          outcome: merged' ;;
                *) printf '%s\n' "  $t:" '    terminal: true' ;;
            esac
        done
        printf '%s\n' '---' '' '## start' '' 'Start.'
        for s in "$@"; do
            printf '\n## %s\n%s\n' "$s" "$(directive "$tpl" "$s")"
        done
        for t in $(targets "$blocks"); do
            case " $* " in *" $t "*) continue ;; esac
            printf '\n## %s\n\nStub.\n' "$t"
        done
    } >"$out"
    # The cut-out states name unit_ended: its shipped declarations.
    unit_ended_fixture "$tpl" "$out" || exit 1
}
build "$WORKDIR/workon.md" "$WO" closing_check closing_check result_report result_check
build "$WORKDIR/exit.md" "$WO" exit_closing exit_closing
# The same two with the shipped hand-back of the issue behind them.
build "$WORKDIR/workon-back.md" "$WO" closing_check closing_check result_report result_check release_issue
build "$WORKDIR/exit-back.md" "$WO" exit_closing exit_closing release_issue
# A decided stop, from the shipped decide_first on: its three decide-first-gate.sh
# answers and its action are fixed (work-on's own suites drive those), is_child
# is the shipped gate. stop-<n>.md arrived from the state decide_from codes <n>.
build "$WORKDIR/stop.md" "$WO" decide_first decide_first exit_closing
for n in 13 14 15; do
    awk -v n="$n" '
        /^      [a-z_]*:$/ { gate = $1 }
        /^    default_action:$/ { gate = "action:" }
        /^ *command: .*decide-first-gate.sh/ {
            sub(/command: .*/, "command: \047exit " (gate == "decide_from:" ? n : 0) "\047") }
        { print }' "$WORKDIR/stop.md" >"$WORKDIR/stop-$n.md"
done
build "$WORKDIR/execute.md" "$EX" merge_route merge_route closing_check run_brief merged
build "$WORKDIR/coord.md" "$CO" closing_check closing_check run_brief merged
# The same with a gate timeout short enough to reach.
for f in workon exit execute coord; do
    sed 's/^        timeout: 60$/        timeout: 1/' "$WORKDIR/$f.md" >"$WORKDIR/$f-slow.md"
done

N=0
k() { (cd "$REPO" && koto "$@"); }
# koto prints a missing key's error on stdout, so the key is asked for first.
ctx() { k context exists "$S" "$1" >/dev/null 2>&1 && k context get "$S" "$1" 2>/dev/null; }
put() { printf '%s' "$2" | k context add "$S" "$1" >/dev/null 2>&1; }
tick() {
    if [ $# -gt 0 ]; then
        printf '%s' "$1" >"$WORKDIR/ev.json"
        R=$(k next "$S" --no-cleanup --with-data @"$WORKDIR/ev.json" 2>&1)
    else
        R=$(k next "$S" --no-cleanup 2>&1)
    fi
    AT=$(k status "$S" 2>/dev/null | jq -r '.current_state')
}
# tick_data: a tick with the ending's evidence, or a bare one when it needs none.
tick_data() { if [ -n "$DATA" ]; then tick "$DATA"; else tick; fi; }
open() {
    N=$((N + 1))
    S="run-$N"
    k init "$S" --template "$WORKDIR/$1.md" --var PLUGIN_ROOT="$PLUGIN" ${2:+--parent "$2"} >"$WORKDIR/init.out" 2>&1 \
        || fail "koto init $1: $(head -c 400 "$WORKDIR/init.out")"
}
write() { OUT=$(cd "$REPO" && "$RC" write "$S" "$WORKDIR/job/tmp/reasoning.md" 2>&1); WRC=$?; }
brief() { if k context exists "$S" brief/brief.md >/dev/null 2>&1; then echo yes; else echo no; fi; }
said() { printf '%s' "$R" | jq -r '[.blocking_conditions[]?.failure.findings[]?.message] | join("\n")' 2>/dev/null; }

# The endings: name, fixture, the state that checks, the state that wants
# the brief, the evidence the brief state needs, and where the run ends.
MERGEABLE="mergeable:squash:0123456789012345678901234567890123456789"
# result <field>: a field of the finished run's result.
result() { k status "$S" 2>/dev/null | jq -r --arg f "$1" '(.result.payload // .payload)[$f] // ""'; }
# brief_direct: the brief of a merged run with something left, as run_brief says.
brief_direct() {
    printf 'Merged. Left in the checkout: %s\n' "$1" >"$WORKDIR/job/tmp/left.md"
    OUT=$(cd "$REPO" && KOTO_SESSION="$S" "$PLUGIN/scripts/handoff-brief.sh" write --event end \
        --reasoning "$WORKDIR/job/tmp/left.md" 2>&1); WRC=$?
}
SLOW=""
RAN=" "
ending() {
    RAN="$RAN$1 "
    FIX="" CHECK=closing_check WANTS=run_brief DATA="" END=""
    case "$1" in
        work-on)          FIX=workon WANTS=result_report END="done"
                          DATA='{"outcome":"pr_ready","step":"ci_green","reason":"CI passed."}' ;;
        already-complete) FIX=workon WANTS=result_report END=done_already_complete
                          DATA='{"outcome":"already_complete","step":"analysis","reason":"It was there."}' ;;
        not-worth-doing)  FIX="exit" CHECK=exit_closing WANTS=exit_closing END=validation_exit ;;
        mergeable)        FIX=execute END=merge_attempt ;;
        awaiting)         FIX=execute END=ready_awaiting_merge ;;
        coordinated)      FIX=coord END=ready_awaiting_merge ;;
        merged)           FIX=execute END=merged ;;
        coord-merged)     FIX=coord END=merged ;;
        *)                fail "ending() knows no ending [$1]"; return ;;
    esac
    open "$FIX$SLOW"
    case "$1" in
        work-on)          put result_route "done"; put pr_url https://github.com/acme/widgets/pull/7 ;;
        already-complete) put result_route already_complete ;;
        not-worth-doing)  put failure_reason "task_validation exit: a duplicate" ;;
        mergeable)        put merge_verdict "$MERGEABLE" ;;
        awaiting)         put merge_verdict awaiting:merge-not-requested ;;
        coordinated)      put coord_verdict ready ;;
        merged)           put merge_verdict merged ;;
        coord-merged)     put coord_verdict merged ;;
    esac
}
GO='{"go":"now"}'
# KNOWN: the endings ending() has an arm for, read from the function itself.
KNOWN=$(declare -f ending | sed -n 's/^ *\([a-z][a-z-]*\))$/\1/p' | sort -u | tr '\n' ' ')
# mine <ending>...: the ones this run is for. A name ending() doesn't know is
# kept in every part, so that ending() fails it.
mine() {
    local e
    for e in "$@"; do
        case " $KNOWN" in *" $e "*) ;; *) echo "$e"; continue ;; esac
        [ "$PART" != all ] || { echo "$e"; continue; }
        case " $(endings_of "$PART") " in *" $e "*) echo "$e" ;; esac
    done
}

# --- parts ------------------------------------------------------------------------

echo "--- parts"
# What the script cases run, one part a line, whichever skill holds the case.
CASES=$(jq -r '.evals[] | select(.grader == "script") | .run' "$SRC_ROOT"/skills/*/evals/evals.json \
    | sed -n 's#^scripts/cases/run-end\.sh *##p')
# bash 3.2 can't read a `case` inside "$(...)", so this is an `if`.
eq "the endings were read from ending()" yes "$(K=" $KNOWN"; if [ "${K#* work-on }" != "$K" ]; then echo yes; else echo no; fi)"
for e in $KNOWN; do
    IN=""
    for p in $PARTS; do
        case " $(endings_of "$p") " in *" $e "*) IN="$IN$p " ;; esac
    done
    eq "ending $e is in one part" 1 "$(wc -w <<<"$IN" | tr -d ' ')"
done
for p in $PARTS; do
    eq "part $p is run by one script case" 1 "$(grep -cxF -- "$p" <<<"$CASES")"
    [ "$p" = shared ] || eq "part $p has an ending" yes "$(if [ -n "$(endings_of "$p")" ]; then echo yes; else echo no; fi)"
done
eq "every script case names one part" "$(wc -w <<<"$PARTS" | tr -d ' ')" "$(grep -c '' <<<"$CASES")"

for e in $(mine work-on already-complete not-worth-doing mergeable awaiting coordinated); do
    echo "--- ending: $e"
    new_repo
    ending "$e"
    echo x >"$REPO/notes.txt"
    echo v2 >>"$REPO/app.sh"
    tick "$GO"
    eq "$e: stops at $CHECK" "$CHECK" "$AT"
    has "$e: names the stray file" "stray: notes.txt" "$(said)"
    has "$e: names the uncommitted change" "uncommitted: app.sh" "$(said)"
    has "$e: says how to clear it" "scratch directory" "$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")')"
    write
    eq "$e: write refuses while something is in the way" 1 "$WRC"
    eq "$e: no brief while it is held" no "$(brief)"
    rm "$REPO/notes.txt"
    (cd "$REPO" && git checkout -q -- app.sh)
    tick
    eq "$e: cleared, it asks for the brief" "$WANTS" "$AT"
    # /work-on's SKILL.md names the command; /execute's directive has to.
    [ "$WANTS" != run_brief ] || has "$e: names the command that makes a scratch directory" \
        "$PLUGIN/scripts/skill-session.sh scratch" "$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")')"
    tick_data
    eq "$e: and holds until the brief is there" "$WANTS" "$AT"
    has "$e: saying so" "the run-end brief is not written yet" "$(said)"
    write
    eq "$e: the brief is written" 0 "$WRC"
    tick_data
    eq "$e: the run reaches its ending" "$END" "$AT"
    B=$(ctx brief/brief.md)
    has "$e: the brief is an end brief" "event: end" "$B"
    has "$e: it names the run" "koto_session: $S" "$B"
    has "$e: it names the branch, the pull request and the head" \
        "branch: feature/x   pull_request: 7   pushed_head: $(cd "$REPO" && git rev-parse HEAD)" "$B"
    has "$e: it holds the reasoning" "Built the thing." "$B"
done

# --- an outcome each ending carries -----------------------------------------------------

for e in $(mine awaiting); do
    new_repo
    ending "$e"
    tick "$GO"; write; tick
    eq "$e: the outcome reaches the result" ready-awaiting-merge "$(ctx outcome)"
done

# --- the head -----------------------------------------------------------------------------

echo "--- the head"
for e in $(mine work-on awaiting coordinated); do
    back=ci_monitor
    [ "$e" != coordinated ] || back=coord_loop
    new_repo
    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "fix: late")
    tick "$GO"
    eq "$e: an unpushed commit stops it" "$CHECK" "$AT"
    has "$e: the commit is named" "unpushed: " "$(said)"
    (cd "$REPO" && git push -q) 2>/dev/null
    tick
    eq "$e: pushed, it doesn't slip past CI" "$CHECK" "$AT"
    has "$e: the moved head is named" "head-moved: " "$(said)"
    write
    eq "$e: no brief for a head CI hasn't seen" "1 no" "$WRC $(brief)"
    tick '{"closing_status":"pushed"}'
    eq "$e: pushed goes back to $back" "$back" "$AT"
    tick '{"go":"again"}'
    eq "$e: the second lap passes on the new head" "$WANTS" "$AT"
    write
    (cd "$REPO" && git commit -q --allow-empty -m "fix: later" && git push -q) 2>/dev/null
    tick
    eq "$e: a commit pushed after the brief goes back to the check" "$CHECK" "$AT"
    tick '{"closing_status":"pushed"}'
    tick '{"go":"again"}'
    tick_data
    eq "$e: the brief of the old head doesn't count" "$WANTS" "$AT"
    has "$e: it is gone, not only stale" "the run-end brief is not written yet" "$(said)"
    write
    tick_data
    eq "$e: written again, it ends" "$END" "$AT"
done

for e in $(mine already-complete); do
    new_repo
    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "docs: note")
    tick "$GO"
    (cd "$REPO" && git push -q) 2>/dev/null
    tick
    eq "$e: with no pull request, a pushed head isn't sent to CI" result_report "$AT"
done

# --- pushed without -u ---------------------------------------------------------------------

# A branch made from origin/main keeps origin/main as its upstream when it is
# pushed by name without -u, so @{u} never holds its commits.
echo "--- pushed without -u"
for e in $(mine work-on awaiting coordinated); do
    new_repo
    (cd "$REPO" && git checkout -q -b feature/y --track origin/main && git commit -q --allow-empty -m "feat: y" \
        && git push -q origin HEAD:feature/y) >/dev/null 2>&1
    eq "$e: the upstream is still main" origin/main "$(cd "$REPO" && git rev-parse --abbrev-ref '@{u}')"
    H=$(cd "$REPO" && git rev-parse HEAD)
    ending "$e"
    tick "$GO"
    eq "$e: pushed commits don't stop it" "$WANTS" "$AT"
    write
    has "$e: the brief names the branch's own pushed head" "pushed_head: $H" "$(ctx brief/brief.md)"
    tick_data
    eq "$e: and it ends" "$END" "$AT"

    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "fix: only here")
    tick "$GO"
    eq "$e: a commit that is only here stops it" "$CHECK" "$AT"
    has "$e: naming it" "fix: only here" "$(said)"
    hasnt "$e: and not the pushed one" "feat: y" "$(said)"
    (cd "$REPO" && git push -q origin HEAD:feature/y) 2>/dev/null
    tick
    has "$e: pushed the same way, it doesn't slip past CI" "head-moved: " "$(said)"
    tick '{"closing_status":"pushed"}'
    tick '{"go":"again"}'
    eq "$e: and the second lap passes" "$WANTS" "$AT"

    ending "$e"
    (cd "$REPO" && git push -q origin --delete feature/y) >/dev/null 2>&1
    tick "$GO"
    eq "$e: with its remote branch gone and no merge, it stops" "$CHECK" "$AT"
    (cd "$REPO" && git rev-parse HEAD >"$WORKDIR/gh-merged")
    tick
    eq "$e: merged at HEAD, it goes on" "$WANTS" "$AT"
done

# --- a single-branch clone ------------------------------------------------------------------

# `git clone --single-branch`, which --depth implies, keeps no remote ref for a
# new branch, not even after `git push -u`: @{u} never resolves, and no remote
# ref holds HEAD.
single_repo() {
    new_repo
    rm -rf "$REPO"
    git clone -q --single-branch --branch main "file://$WORKDIR/remote.git" "$REPO" 2>/dev/null
    (cd "$REPO" && git push -q origin --delete feature/x && git checkout -q -b feature/x \
        && git commit -q --allow-empty -m "feat: x" && git push -q -u origin feature/x) >/dev/null 2>&1
}
echo "--- a single-branch clone"
for e in $(mine work-on awaiting coordinated); do
    single_repo
    H=$(git -C "$REPO" rev-parse HEAD)
    eq "$e: the remote has the branch, and the clone has no ref for it" "$H " \
        "$(git -C "$WORKDIR/remote.git" rev-parse feature/x) $(git -C "$REPO" rev-parse --verify --quiet refs/remotes/origin/feature/x)"
    ending "$e"
    tick "$GO"
    eq "$e: a pushed branch doesn't stop it" "$WANTS" "$AT"
    write
    has "$e: the brief names the pushed head" "pushed_head: $H" "$(ctx brief/brief.md)"
    tick_data
    eq "$e: and it ends" "$END" "$AT"

    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "fix: only here")
    tick "$GO"
    eq "$e: a commit that is only here stops it" "$CHECK" "$AT"
    has "$e: naming it" "fix: only here" "$(said)"
    hasnt "$e: and not the pushed one" "feat: x" "$(said)"
    (cd "$REPO" && git push -q -u origin feature/x) >/dev/null 2>&1
    tick
    has "$e: once pushed, only the moved head is named" "head-moved: " "$(said)"
    hasnt "$e: and not the commit" "unpushed: " "$(said)"
    tick '{"closing_status":"pushed"}'
    tick '{"go":"again"}'
    eq "$e: and the second lap passes" "$WANTS" "$AT"
    write
    tick_data
    eq "$e: and that run ends too" "$END" "$AT"
done

# --- told not to push ----------------------------------------------------------------------

echo "--- told not to push"
for e in $(mine work-on not-worth-doing awaiting coordinated); do
    new_repo
    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "fix: late")
    tick "$GO"
    eq "$e: stops" "$CHECK" "$AT"
    # The directive is wrapped, so the line breaks are taken out first.
    T=$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")' | tr '\n' ' ')
    has "$e: the directive says it doesn't push" "told not to push doesn't push to get past this" "$T"
    tick '{"closing_status":"blocked","closing_detail":"told not to push; 1 commit is only here"}'
    case "$e" in
        work-on|not-worth-doing) eq "$e: ends blocked, through the hand-back" release_issue "$AT" ;;
        *) eq "$e: ends blocked" done_blocked "$AT"
           eq "$e: with the closing step named" execute:closing "$(ctx step)" ;;
    esac
    has "$e: with the reason" "told not to push; 1 commit is only here" "$(ctx failure_reason)"
    eq "$e: and leaves no brief" no "$(brief)"
done
# A head that moved, on a run that then can't go back to CI.
for e in $(mine work-on); do
    new_repo
    ending "$e"
    (cd "$REPO" && git commit -q --allow-empty -m "fix: late")
    tick "$GO"
    (cd "$REPO" && git push -q) 2>/dev/null
    tick
    tick '{"closing_status":"blocked","closing_detail":"no CI left"}'
    eq "$e: a moved head can end blocked too" release_issue "$AT"
done

# --- no brief can be written ------------------------------------------------------------------

echo "--- no brief can be written"
for e in $(mine work-on not-worth-doing awaiting coordinated); do
    new_repo
    ending "$e"
    tick "$GO"
    : >"$WORKDIR/gh-down"
    write
    rm "$WORKDIR/gh-down"
    eq "$e: a failed read writes nothing" "2 no" "$WRC $(brief)"
    case "$e" in
        work-on)         tick '{"outcome":"blocked","step":"brief","reason":"gh is down"}'; want=release_issue ;;
        not-worth-doing) tick '{"closing_status":"blocked","closing_detail":"gh is down"}'; want=release_issue ;;
        *)               tick '{"brief_status":"blocked","brief_detail":"gh is down"}'; want=done_blocked ;;
    esac
    eq "$e: the run can end without it" "$want" "$AT"
    has "$e: saying why" "gh is down" "$(ctx failure_reason)"
done
for e in $(mine mergeable); do
    new_repo
    ending "$e"
    tick "$GO"
    write
    k context remove "$S" merge_verdict >/dev/null 2>&1
    tick
    eq "execute: a verdict gone at run_brief isn't read as progress" "done_blocked execute:status-read" "$AT $(ctx step)"
done

# --- already merged -----------------------------------------------------------------------------------

echo "--- already merged"
# merge_pr: pull request 7 is squash-merged at HEAD and its branch deleted. The
# delete drops the remote-tracking ref too, as a fetch with --prune would.
merge_pr() {
    (cd "$REPO" && git rev-parse HEAD >"$WORKDIR/gh-merged" && git push -q origin --delete feature/x) 2>/dev/null
}
for e in $(mine work-on not-worth-doing awaiting coordinated); do
    new_repo
    ending "$e"
    merge_pr
    tick "$GO"
    eq "$e: merged and its branch gone before the end, the check passes" "$WANTS" "$AT"
    write
    tick_data
    eq "$e: and the run ends normally" "$END" "$AT"
    has "$e: its brief names the merged pull request" \
        "branch: feature/x   pull_request: 7   pushed_head: none" "$(ctx brief/brief.md)"

    new_repo
    ending "$e"
    tick "$GO"
    write
    merge_pr
    tick_data
    eq "$e: merged between the brief and the last tick, it still ends" "$END" "$AT"

    new_repo
    ending "$e"
    merge_pr
    (cd "$REPO" && git commit -q --allow-empty -m "fix: after the merge")
    tick "$GO"
    eq "$e: a commit made after the merge stops it" "$CHECK" "$AT"
    has "$e: saying it has nowhere to go" "no-upstream: feature/x" "$(said)"
    has "$e: naming the commit" "unpushed: $(cd "$REPO" && git log -1 --format='%H %s')" "$(said)"
    hasnt "$e: and not the one that was merged" "$(cat "$WORKDIR/gh-merged")" "$(said)"

    new_repo
    ending "$e"
    (cd "$REPO" && git rev-parse HEAD >"$WORKDIR/gh-merged" && git commit -q --allow-empty -m "fix: after the merge")
    tick "$GO"
    eq "$e: the same with the merged branch still there" "$CHECK" "$AT"
    has "$e: naming the commit too" "unpushed: $(cd "$REPO" && git log -1 --format='%H %s')" "$(said)"

    new_repo
    ending "$e"
    merge_pr
    : >"$WORKDIR/gh-down"
    tick "$GO"
    eq "$e: with GitHub down it can't tell, and stops" "$CHECK" "$AT"
    has "$e: saying that GitHub couldn't be asked" "(may have landed: GitHub couldn't be asked" "$(said)"
    rm "$WORKDIR/gh-down"
    tick
    eq "$e: and goes on once GitHub answers" "$WANTS" "$AT"
done

# --- merged at a head ahead of HEAD ---------------------------------------------------------------

echo "--- merged ahead of HEAD"
# merged_ahead: pull request 7 is merged at a commit on top of HEAD that this
# clone doesn't have, as GitHub's "Update branch" makes, and its branch is
# deleted. GitHub keeps such a head under refs/pull and serves it by its id, and
# so does this remote.
merged_ahead() {
    local h b
    h=$(cd "$REPO" && git rev-parse HEAD)
    b=$(cd "$REPO" && git symbolic-ref --short HEAD)
    (cd "$WORKDIR/remote.git" && git config uploadpack.allowReachableSHA1InWant true \
        && git update-ref refs/pull/7/head "$(git commit-tree -p "$h" -m "Merge branch 'main'" "$h^{tree}")" \
        && git rev-parse refs/pull/7/head) >"$WORKDIR/gh-merged"
    (cd "$REPO" && git push -q origin --delete "$b") >/dev/null 2>&1
}
# A head no remote here has.
NOWHERE=0123456789012345678901234567890123456789
fetch_merged() { (cd "$REPO" && git fetch -q origin "$(cat "$WORKDIR/gh-merged")") 2>/dev/null; }
# no_u: the run's branch is feature/y, pushed by name, with origin/main upstream.
no_u() {
    (cd "$REPO" && git checkout -q -b feature/y --track origin/main && git commit -q --allow-empty -m "feat: y" \
        && git push -q origin HEAD:feature/y) >/dev/null 2>&1
}
# ends_landed <label>: nothing stops the run, and its brief names the merge.
ends_landed() {
    eq "$1: everything landed, so nothing stops it" "$WANTS|" "$AT|$(said | grep -E '^(unpushed|no-upstream|head-moved)')"
    write
    tick_data
    eq "$1: and the run ends normally" "0 $END" "$WRC $AT"
    has "$1: its brief names the merged pull request" "pull_request: 7 " "$(ctx brief/brief.md)"
}
for e in $(mine work-on not-worth-doing awaiting coordinated); do
    for v in upstream no-u; do
        new_repo
        [ "$v" = upstream ] || no_u
        ending "$e"
        merged_ahead
        fetch_merged
        tick "$GO"
        ends_landed "$e, $v"

        # The clone doesn't have the merged head: the line names the command
        # that gets it, and that command is what is run here.
        new_repo
        [ "$v" = upstream ] || no_u
        ending "$e"
        merged_ahead
        tick "$GO"
        eq "$e, $v: a merged head not in the clone stops it" "$CHECK" "$AT"
        T=$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")' | tr '\n' ' ')
        has "$e, $v: the directive says to find out first, and not to push" \
            'comes before anything else. Push nothing yet. When GitHub couldn'"'"'t be asked, wait a minute and tick again with no evidence, once in the whole run. When the line names a `git fetch`, run each one it names, each once in the whole run' "$T"
        has "$e, $v: and then to stop" \
            'When a cause comes back after its try, also with the other in between, try no further: commit nothing, push nothing, move your own scratch to the job'"'"'s scratch directory and submit `closing_status: blocked`' "$T"
        has "$e, $v: saying the commit may have landed" "(may have landed: this clone doesn't have the merged head" "$(said)"
        M=$(cat "$WORKDIR/gh-merged")
        eq "$e, $v: the check fetched nothing itself" no \
            "$(if (cd "$REPO" && git cat-file -e "$M") 2>/dev/null; then echo yes; else echo no; fi)"
        W=$(said | grep -o 'git fetch origin [0-9a-f]*')
        W=${W%%$'\n'*}
        eq "$e, $v: and naming the way out" "git fetch origin $M" "$W"
        # shellcheck disable=SC2086 # the printed command, split into its words
        [ -z "$W" ] || (cd "$REPO" && $W) >/dev/null 2>&1
        tick
        ends_landed "$e, $v, fetched"
    done

    # Two merged heads missing, and the remote has only one of them: each has a
    # command of its own, so the one that fails doesn't keep the other away.
    new_repo
    ending "$e"
    merged_ahead
    M=$(cat "$WORKDIR/gh-merged")
    echo "$NOWHERE" >>"$WORKDIR/gh-merged"
    tick "$GO"
    W=$(said | grep '^unpushed: ')
    W=$(grep -o 'git fetch origin [0-9a-f]*' <<<"${W%%$'\n'*}")
    eq "$e: two missing heads, one command each" "git fetch origin $M|git fetch origin $NOWHERE|" "$(printf '%s\n' "$W" | tr '\n' '|')"
    BAD=0
    while read -r l; do
        # shellcheck disable=SC2086 # the printed command, split into its words
        (cd "$REPO" && $l) >/dev/null 2>&1 || BAD=$((BAD + 1))
    done <<<"$W"
    eq "$e: one of them fails" 1 "$BAD"
    tick
    ends_landed "$e, one of two fetched"

    # It can't be told, and it stays that way: the second check says the same,
    # and `blocked` ends the run, on /work-on past the hand-back of an issue it
    # took itself (it has a pull request, so nothing is asked of GitHub).
    for v in gh-missing no-such-head; do
        new_repo
        case "$e" in work-on|not-worth-doing) SLOW=-back ;; esac
        ending "$e"
        SLOW=""
        put work/took_issue 1
        put pr_url https://github.com/acme/widgets/pull/7
        merge_pr
        if [ "$v" = gh-missing ]; then : >"$WORKDIR/gh-missing"; else echo "$NOWHERE" >"$WORKDIR/gh-merged"; fi
        tick "$GO"
        has "$e, $v: it can't tell" "(may have landed: " "$(said)"
        tick
        eq "$e, $v: still at the check on the second try" "$CHECK" "$AT"
        has "$e, $v: still not able to tell" "(may have landed: " "$(said)"
        H=$(cd "$REPO" && git rev-parse HEAD)
        tick "{\"closing_status\":\"blocked\",\"closing_detail\":\"$H may have landed; could not check: $v\"}"
        eq "$e, $v: blocked ends the run" "done_blocked true" "$AT $(k status "$S" 2>/dev/null | jq -r .is_terminal)"
        has "$e, $v: with the commit and the reason" "$H may have landed; could not check: $v" "$(ctx failure_reason)"
        rm -f "$WORKDIR/gh-missing"
    done

    # GitHub is down first and then names a head that can be fetched: two
    # causes, each with its own try, and the run goes on.
    new_repo
    ending "$e"
    merged_ahead
    : >"$WORKDIR/gh-down"
    tick "$GO"
    has "$e, down first: GitHub couldn't be asked" "(may have landed: GitHub couldn't be asked" "$(said)"
    rm "$WORKDIR/gh-down"
    tick
    has "$e, down first: then it names the fetch" "git fetch origin $(cat "$WORKDIR/gh-merged")" "$(said)"
    fetch_merged
    tick
    ends_landed "$e, down first, then fetched"

    # GitHub fails, answers with a head nobody has, and fails again: both tries
    # are used, the directive says to stop there, and `blocked` ends the run.
    new_repo
    ending "$e"
    merge_pr
    echo "$NOWHERE" >"$WORKDIR/gh-merged"
    : >"$WORKDIR/gh-down"
    tick "$GO"
    has "$e, alternating: GitHub couldn't be asked" "(may have landed: GitHub couldn't be asked" "$(said)"
    rm "$WORKDIR/gh-down"
    tick
    has "$e, alternating: then it names a fetch" "git fetch origin $NOWHERE" "$(said)"
    eq "$e, alternating: which fails" failed "$(if fetch_merged; then echo fetched; else echo failed; fi)"
    : >"$WORKDIR/gh-down"
    tick
    eq "$e, alternating: still at the check" "$CHECK" "$AT"
    has "$e, alternating: the first cause is back" "(may have landed: GitHub couldn't be asked" "$(said)"
    # koto gives a state's details once, on arrival; status always has them.
    has "$e, alternating: and the directive says to stop there" "also with the other in between, try no further" \
        "$(k status "$S" 2>/dev/null | jq -r '(.directive // "") + (.details // "")' | tr '\n' ' ')"
    H=$(cd "$REPO" && git rev-parse HEAD)
    tick "{\"closing_status\":\"blocked\",\"closing_detail\":\"$H may have landed; GitHub failed twice\"}"
    case "$e" in
        work-on|not-worth-doing) eq "$e, alternating: it ends blocked, through the hand-back" release_issue "$AT" ;;
        *) eq "$e, alternating: it ends blocked" done_blocked "$AT" ;;
    esac
    has "$e, alternating: with the reason" "$H may have landed; GitHub failed twice" "$(ctx failure_reason)"
    rm "$WORKDIR/gh-down"

    # What still stops it, the merged head in the clone.
    new_repo
    ending "$e"
    merged_ahead
    fetch_merged
    echo v2 >>"$REPO/app.sh"
    tick "$GO"
    eq "$e: merged ahead, an uncommitted change still stops it" "$CHECK" "$AT"
    has "$e: named" "uncommitted: app.sh" "$(said)"
    hasnt "$e: with no word on the branch" "no-upstream" "$(said)"

    for v in upstream no-u; do
        new_repo
        [ "$v" = upstream ] || no_u
        ending "$e"
        merged_ahead
        fetch_merged
        L=$(cd "$REPO" && git rev-parse HEAD)
        (cd "$REPO" && git commit -q --allow-empty -m "fix: after the merge")
        tick "$GO"
        eq "$e, $v: merged ahead, a commit made after the merge stops it" "$CHECK" "$AT"
        has "$e, $v: naming it" "unpushed: $(cd "$REPO" && git log -1 --format='%H %s')" "$(said)"
        hasnt "$e, $v: and not the one that landed" "$L" "$(said)"
    done

    new_repo
    ending "$e"
    merged_ahead
    fetch_merged
    (cd "$REPO" && git commit -q --amend --allow-empty -m "feat: x, rewritten")
    tick "$GO"
    eq "$e: a rewritten branch the merged head doesn't hold stops it" "$CHECK" "$AT"
    has "$e: naming the rewritten commit" "unpushed: $(cd "$REPO" && git log -1 --format='%H %s')" "$(said)"

    new_repo
    ending "$e"
    merged_ahead
    fetch_merged
    echo other >"$WORKDIR/gh-merged-from"
    tick "$GO"
    eq "$e: another branch's merged pull request that holds HEAD doesn't count" "$CHECK" "$AT"
    has "$e: and the commit is named" "unpushed: $(cd "$REPO" && git log -1 --format='%H %s')" "$(said)"
done
# /work-on's closing_check has the agent read the pull request itself before it
# clears anything. With gh missing that read never succeeds: it is tried once
# more, and `blocked` ends the run.
for e in $(mine work-on); do
    new_repo
    SLOW=-back
    ending "$e"
    SLOW=""
    put work/took_issue 1
    echo v2 >>"$REPO/app.sh"
    : >"$WORKDIR/gh-missing"
    tick "$GO"
    has "$e, the pull request can't be read: the change is named" "uncommitted: app.sh" "$(said)"
    T=$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")' | tr '\n' ' ')
    has "$e, the pull request can't be read: the directive has one more try" \
        "wait a minute and run it again, once in the whole run. When it fails after that, try no further: push nothing" "$T"
    hasnt "$e, the pull request can't be read: and no wait without a limit" "until a read succeeds" "$T"
    tick '{"closing_status":"blocked","closing_detail":"app.sh is changed; gh is missing"}'
    eq "$e, the pull request can't be read: blocked ends the run" "done_blocked true" \
        "$AT $(k status "$S" 2>/dev/null | jq -r .is_terminal)"
    rm "$WORKDIR/gh-missing"
done

# A head that moved here and then landed: pushed after the run got to its end,
# and merged with a commit on top.
for e in $(mine work-on awaiting coordinated); do
    new_repo
    ending "$e"
    echo x >"$REPO/notes.txt"
    tick "$GO"
    rm "$REPO/notes.txt"
    (cd "$REPO" && git commit -q --allow-empty -m "docs: late" && git push -q) 2>/dev/null
    H=$(cd "$REPO" && git rev-parse HEAD)
    tick
    has "$e: a head that moved is named" "head-moved: HEAD is $H" "$(said)"
    merged_ahead
    (cd "$REPO" && git update-ref refs/remotes/origin/feature/x "$H")
    tick
    has "$e: merged at a head not in the clone, it names the way out too" "git fetch origin $(cat "$WORKDIR/gh-merged")" "$(said)"
    fetch_merged
    tick
    eq "$e: with the merged head here, the moved head stops nothing" "$WANTS" "$AT"
done

# --- merged before the run reached its end --------------------------------------------------------

echo "--- merged before the end"
LEFT='{"closing_status":"blocked","closing_detail":"DETAIL"}'
NONE='{"brief_status":"blocked","brief_detail":"gh is down"}'
for e in $(mine merged coord-merged); do
    new_repo
    ending "$e"
    merge_pr
    tick "$GO"
    eq "$e: nothing left, it asks for the brief" run_brief "$AT"
    write
    tick
    eq "$e: and ends merged" "merged merged" "$AT $(result outcome)"
    has "$e: the brief names the merged pull request" "pull_request: 7" "$(ctx brief/brief.md)"
    eq "$e: the result has nothing left to name" "|" "$(result left)|$(result no_brief)"

    new_repo
    ending "$e"
    merge_pr
    echo x >"$REPO/notes.txt"
    echo v2 >>"$REPO/app.sh"
    tick "$GO"
    eq "$e: a stray file stops it" closing_check "$AT"
    has "$e: named" "stray: notes.txt" "$(said)"
    T=$(printf '%s' "$R" | jq -r '(.directive // "") + (.details // "")' | tr '\n' ' ')
    has "$e: the directive says a landed run commits and pushes nothing" "Commit nothing and push nothing" "$T"
    tick '{"closing_status":"pushed"}'
    eq "$e: there is no CI to go back to" closing_check "$AT"
    rm "$REPO/notes.txt"
    tick "${LEFT/DETAIL/uncommitted: app.sh}"
    eq "$e: what can't be cleared doesn't block it" run_brief "$AT"
    write
    eq "$e: run-close.sh writes no brief over it" "1 no" "$WRC $(brief)"
    tick
    eq "$e: so it waits for one" run_brief "$AT"
    brief_direct "app.sh is edited, not committed"
    eq "$e: the direct write works" 0 "$WRC"
    tick
    eq "$e: it ends merged" "merged merged" "$AT $(result outcome)"
    has "$e: the brief names what is left" "app.sh is edited" "$(ctx brief/brief.md)"
    eq "$e: and so does the result" "closing_check: uncommitted: app.sh" "$(result left)"
    eq "$e: the edit is still there" v2 "$(tail -1 "$REPO/app.sh")"

    new_repo
    ending "$e"
    merge_pr
    tick "$GO"
    echo x >"$REPO/late.txt"
    tick
    eq "$e: a file that turns up before the brief goes back to be named" closing_check "$AT"

    new_repo
    ending "$e"
    merge_pr
    (cd "$REPO" && git commit -q --allow-empty -m "fix: after the merge")
    H=$(cd "$REPO" && git rev-parse HEAD)
    tick "$GO"
    has "$e: merged at another head, the extra commit is named" "unpushed: $H" "$(said)"
    tick "${LEFT/DETAIL/unpushed: $H}"
    brief_direct "commit $H is only here, in no pull request"
    tick
    eq "$e: and it ends merged" "merged merged" "$AT $(result outcome)"
    has "$e: the brief ties no pull request to that commit" "pull_request: none" "$(ctx brief/brief.md)"
    eq "$e: the result names the commit" "closing_check: unpushed: $H" "$(result left)"
    eq "$e: which is still there" "$H" "$(cd "$REPO" && git rev-parse HEAD)"

    new_repo
    ending "$e"
    merge_pr
    : >"$WORKDIR/gh-down"
    tick "$GO"
    eq "$e: with GitHub down and the branch gone it stops" closing_check "$AT"
    tick "${LEFT/DETAIL/could not tell: gh is down}"
    brief_direct "nothing known"
    eq "$e: no brief can be written" "2 no" "$WRC $(brief)"
    tick "$NONE"
    eq "$e: it ends merged without one" "merged merged" "$AT $(result outcome)"
    eq "$e: saying why" "closing_check: could not tell: gh is down|run_brief: gh is down" "$(result left)|$(result no_brief)"
    rm "$WORKDIR/gh-down"

    # A clean checkout whose brief can't be written, with GitHub down.
    new_repo
    ending "$e"
    tick "$GO"
    : >"$WORKDIR/gh-down"
    write
    tick "$NONE"
    eq "$e: closed, but no brief can be written, it ends merged" "merged merged" "$AT $(result outcome)"
    eq "$e: with the reason" "run_brief: gh is down" "$(result no_brief)"
    rm "$WORKDIR/gh-down"

    # The worktree is gone: its directory is there and is no repository.
    new_repo
    ending "$e"
    rm -rf "$REPO"
    mkdir "$REPO"
    tick "$GO"
    eq "$e: with the worktree gone it stops" closing_check "$AT"
    tick "${LEFT/DETAIL/the worktree is gone}"
    eq "$e: and goes on" run_brief "$AT"
    tick "$NONE"
    eq "$e: to its merged ending" "merged merged closing_check: the worktree is gone" "$AT $(result outcome) $(result left)"

    # Blocked with no detail: the run still can't loop between the two steps.
    new_repo
    ending "$e"
    merge_pr
    echo x >"$REPO/notes.txt"
    tick "$GO"
    tick '{"closing_status":"blocked"}'
    eq "$e: blocked with no detail goes on" run_brief "$AT"
    tick
    eq "$e: and isn't sent back" run_brief "$AT"
    brief_direct "notes.txt"
    tick
    eq "$e: it ends merged" "merged merged" "$AT $(result outcome)"
    has "$e: and the result says something was left" "closing_check:" "$(result left)"

    # Something left and named, then cleared: the result doesn't name it.
    new_repo
    ending "$e"
    merge_pr
    echo x >"$REPO/notes.txt"
    tick "$GO"
    tick "${LEFT/DETAIL/stray: notes.txt}"
    rm "$REPO/notes.txt"
    write
    tick
    eq "$e: cleared after it was named, nothing is left in the result" "merged merged " "$AT $(result outcome) $(result left)"

    # A brief written before the file turned up doesn't name it.
    new_repo
    ending "$e"
    merge_pr
    tick "$GO"
    write
    eq "$e: the first brief is there" "0 yes" "$WRC $(brief)"
    echo x >"$REPO/late.txt"
    tick
    eq "$e: a file after the brief goes back, and the old brief is gone" "closing_check no" "$AT $(brief)"
    tick "${LEFT/DETAIL/stray: late.txt}"
    tick
    eq "$e: a new brief is asked for" run_brief "$AT"
    brief_direct "late.txt"
    tick
    eq "$e: it ends merged, late.txt named" "merged closing_check: stray: late.txt" "$AT $(result left)"

    # The pull request was merged at a head this clone never fetched.
    new_repo
    ending "$e"
    merge_pr
    (cd "$REPO" && git commit -q --allow-empty -m "fix: local")
    printf '%s\n' 0123456789012345678901234567890123456789 >"$WORKDIR/gh-merged"
    tick "$GO"
    has "$e: a merged head not in the clone: the commits are named as maybe landed" \
        "(may have landed: this clone doesn't have the merged head; run git fetch origin 0123456789012345678901234567890123456789" "$(said)"

    # GitHub hangs until the gate times out.
    new_repo
    SLOW=-slow
    ending "$e"
    merge_pr
    : >"$WORKDIR/gh-slow"
    tick "$GO"
    eq "$e: a check that times out stops it" "closing_check -1" \
        "$AT $(printf '%s' "$R" | jq -r '[.blocking_conditions[]? | select(.name == "worktree_closed") | .output.exit_code][0]')"
    tick "${LEFT/DETAIL/the check timed out}"
    eq "$e: and goes on" run_brief "$AT"
    tick "$NONE"
    eq "$e: to its merged ending, timed out again" "merged merged" "$AT $(result outcome)"
    rm "$WORKDIR/gh-slow"
    SLOW=""
done

# --- a brief from an earlier lap ----------------------------------------------------------------

# A file that turns up after the brief sends the run back; if it then ends
# blocked, no brief that says nothing of the file is left behind.
echo "--- a brief from an earlier lap"
for e in $(mine work-on awaiting coordinated); do
    new_repo
    ending "$e"
    tick "$GO"
    write
    eq "$e: the first brief is there" "0 yes" "$WRC $(brief)"
    echo x >"$REPO/late.txt"
    tick_data
    eq "$e: a file after the brief goes back, and the old brief is gone" "closing_check no" "$AT $(brief)"
    tick "${LEFT/DETAIL/stray: late.txt}"
    case "$e" in work-on) W=release_issue ;; *) W=done_blocked ;; esac
    eq "$e: it ends blocked with no brief" "$W no" "$AT $(brief)"
done

# --- a gate that timed out ---------------------------------------------------------------------

echo "--- a gate that timed out"
for e in $(mine work-on not-worth-doing awaiting coordinated); do
    case "$e" in work-on|not-worth-doing) want=release_issue ;; *) want=done_blocked ;; esac
    new_repo
    SLOW=-slow
    ending "$e"
    merge_pr
    : >"$WORKDIR/gh-slow"
    tick "$GO"
    eq "$e: stops" "$CHECK" "$AT"
    tick "${LEFT/DETAIL/the check timed out}"
    eq "$e: and can end blocked" "$want" "$AT"
    has "$e: with the reason" "the check timed out" "$(ctx failure_reason)"
    rm "$WORKDIR/gh-slow"

    [ "$e" != not-worth-doing ] || { SLOW=""; continue; }
    new_repo
    ending "$e"
    tick "$GO"
    merge_pr
    : >"$WORKDIR/gh-slow"
    case "$e" in
        work-on) tick '{"outcome":"blocked","step":"brief","reason":"it timed out"}' ;;
        *)       tick '{"brief_status":"blocked","brief_detail":"it timed out"}' ;;
    esac
    eq "$e: so can the brief's gate" "$want" "$AT"
    rm "$WORKDIR/gh-slow"
    SLOW=""
done

# --- commits from before the run ------------------------------------------------------

echo "--- commits from before the run"
for e in $(mine work-on awaiting coordinated); do
    new_repo
    (cd "$REPO" && git commit -q --allow-empty -m "docs: from before")
    ending "$e"
    (cd "$REPO" && "$RC" baseline "$S")
    tick "$GO"
    eq "$e: opened ahead of its remote and adding nothing, it isn't stopped" "$WANTS" "$AT"
    write
    tick_data
    eq "$e: and ends" "$END" "$AT"
    new_repo
    (cd "$REPO" && git commit -q --allow-empty -m "docs: from before")
    ending "$e"
    (cd "$REPO" && "$RC" baseline "$S" && git commit -q --allow-empty -m "fix: this run's")
    tick "$GO"
    eq "$e: a commit of its own on top does stop it" "$CHECK" "$AT"
    has "$e: naming it" "fix: this run's" "$(said)"
done

# --- what each part ran -------------------------------------------------------------------

# finish: the count, and the suite's exit status.
finish() {
    echo
    echo "run-close_test.sh${1:+ $1}: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit
}
for e in $(mine $KNOWN); do
    case "$RAN" in *" $e "*) pass "ending $e had cases to run" ;; *) fail "ending $e had no case to run" ;; esac
done

# Everything from here on belongs to no single ending: the part `shared`.
case "$PART" in all|shared) ;; *) finish "$PART" ;; esac

# --- routes -----------------------------------------------------------------------

echo "--- routes"
eq "work-on: what enters closing_check" "analysis cascade_entry cascade_run result_report " "$(edges_to "$WO" closing_check)"
eq "work-on: result_report is entered only through it" "closing_check result_check " "$(edges_to "$WO" result_report)"
eq "work-on: validation_exit is entered from exit_closing, or from decide_first by a child" "decide_first exit_closing " "$(edges_to "$WO" validation_exit)"
eq "work-on: decide_first's stops enter exit_closing" "decide_first " "$(edges_to "$WO" exit_closing)"
eq "execute: what enters closing_check" "merge_route run_brief " "$(edges_to "$EX" closing_check)"
eq "execute: merge_attempt is entered only from run_brief" "run_brief " "$(edges_to "$EX" merge_attempt)"
eq "execute: the confirm read is entered only after the brief" "merge_attempt run_brief " "$(edges_to "$EX" merge_confirm)"
eq "coordinated: what enters closing_check" "coord_verdict run_brief " "$(edges_to "$CO" closing_check)"
eq "coordinated: ready_awaiting_merge" "coord_merge_confirm run_brief " "$(edges_to "$CO" ready_awaiting_merge)"
eq "coordinated: the confirm read is entered after the brief, or on a merge that wasn't seen" "closing_check run_brief " "$(edges_to "$CO" coord_merge_confirm)"
for f in "$WO" "$EX" "$CO"; do
    n=$(grep -c 'scripts/run-close.sh" \(check\|brief\|is-child\) ' "$f")
    m=$(grep -A2 'scripts/run-close.sh" \(check\|brief\|is-child\) ' "$f" | grep -c 'overridable: false')
    eq "$(basename "$f"): no closing gate can be overridden" "$n" "$m"
done

# --- there before the run -----------------------------------------------------------------------

echo "--- there before the run"
new_repo
echo x >"$REPO/old.txt"
echo v2 >>"$REPO/app.sh"
ending work-on
(cd "$REPO" && "$RC" baseline "$S")
tick "$GO"
eq "files from before the run don't stop it" result_report "$AT"
OUT=$(cd "$REPO" && "$RC" check "$S")
has "the stray one is named" "there before this run: stray: old.txt" "$OUT"
has "the edited one is named" "there before this run: uncommitted: app.sh" "$OUT"
MAYBE="2 untracked or changed when this run opened and still so; this run may have changed them too, and nothing compared them"
write
eq "the brief is written with them there" 0 "$WRC"
has "write says this run may have changed them" "$MAYBE" "$OUT"
B=$(ctx brief/brief.md)
has "so does the brief" "older: $MAYBE" "$B"
has "naming the stray one" "older: stray: old.txt" "$B"
has "and the edited one" "older: uncommitted: app.sh" "$B"
B=$("$PLUGIN/scripts/handoff-brief.sh" read --session "$S" 2>&1)
has "read shows them" "older: stray: old.txt" "$B"
hasnt "and flags none of them" "[flag] older" "$B"
echo y >"$REPO/new.txt"
write
eq "with something in the way, write refuses" 1 "$WRC"
has "and still says it of the older files" "$MAYBE" "$OUT"
tick "$DATA"
eq "a later file sends it back" closing_check "$AT"
eq "naming only that one" "stray: new.txt" "$(said)"
P=$S
open workon
(cd "$REPO" && "$RC" baseline "$S" "$P")
eq "a successor copies the record" "$(k context get "$P" closing_baseline)" "$(ctx closing_baseline)"
hasnt "without the predecessor's own leftover" "new.txt" "$(ctx closing_baseline)"
open workon
P=$S
open workon
(cd "$REPO" && "$RC" baseline "$S" "$P"); WRC=$?
eq "a predecessor with none leaves none" "0:" "$WRC:$(ctx closing_baseline)"
# Enough old files that naming them all would pass the brief's size limit.
new_repo
LONG=$(printf '%0200d' 0)
(cd "$REPO" && for ((i = 0; i < 1500; i++)); do : >"old-$i-$LONG"; done)
ending work-on
(cd "$REPO" && "$RC" baseline "$S")
tick "$GO"
write
eq "1500 old files don't get the brief refused" 0 "$WRC"
B=$(ctx brief/brief.md)
eq "it names 20 of them" 20 "$(grep -c '^older: stray: old-' <<<"$B")"
has "and counts the rest" "older: and 1480 more" "$B"

# --- the record -------------------------------------------------------------------------------

echo "--- the record"
# Names a comparison by pattern, by prefix or by word would get wrong.
new_repo
open workon
ODD='a b.txt| lead|trail |-dash|back\slash|[a-z]*|.*|a.c|pre|%s|$HOME|0'
NEAR='a  b.txt|lead|trail|dash|backslash|b|abc|prefix|pr|HOME|00'
make_files() { local IFS='|' f; set -f; for f in $1; do : >"$REPO/$f"; done; set +f; }
make_files "$ODD"
(cd "$REPO" && "$RC" baseline "$S")
OUT=$(cd "$REPO" && "$RC" check "$S"); eq "odd names on the record don't stop it" 0 $?
eq "each is named as there before" 12 "$(grep -c '^there before this run: stray: ' <<<"$OUT")"
make_files "$NEAR"
OUT=$(cd "$REPO" && "$RC" check "$S"); eq "names close to them do" 1 $?
eq "and only those are in the way" "$(tr '|' '\n' <<<"$NEAR" | sed 's/^/stray: /' | LC_ALL=C sort)" \
    "$(sed -n 's/^::koto-finding:://p' <<<"$OUT" | jq -r .message | LC_ALL=C sort)"
# macOS's file system takes no name that isn't UTF-8.
if (: >"$REPO/$(printf 'bad\377')") 2>/dev/null; then
    OUT=$(cd "$REPO" && "$RC" check "$S")
    has "a name that isn't UTF-8 is named" "stray: bad" "$OUT"
    (cd "$REPO" && LC_ALL=C.UTF-8 "$RC" baseline "$S")
    (cd "$REPO" && LC_ALL=C.UTF-8 "$RC" check "$S") >/dev/null; eq "a name that isn't UTF-8 is recorded too" 0 $?
else
    echo "skip a name that isn't UTF-8 (this file system takes none)"
fi

# shim <program> <body>: a stand-in that runs before the rest of PATH does, in
# which $REAL is the program itself by its full path.
shim() {
    mkdir -p "$WORKDIR/shim"
    printf '#!/bin/bash\nREAL=%q\n%s\n' "$(PATH="$PATH" command -v "$1")" "$2" >"$WORKDIR/shim/$1"
    chmod +x "$WORKDIR/shim/$1"
}
# The record is cut from a file, so koto has always finished writing it.
# shellcheck disable=SC2016 # the stand-ins' own text
shim koto 'if [ "$1 $2 $4" = "context get closing_baseline" ]; then "$REAL" "$@" >"$0.whole"; head -c 60 "$0.whole"; exit 1; fi; exec "$REAL" "$@"'
OUT=$(cd "$REPO" && PATH="$WORKDIR/shim:$PATH" "$RC" check "$S" 2>&1); eq "a record that can't be read to its end can't tell" 2 $?
has "saying so" "could not read closing_baseline" "$OUT"
rm -r "$WORKDIR/shim"
shim awk 'exit 1'
OUT=$(cd "$REPO" && PATH="$WORKDIR/shim:$PATH" "$RC" check "$S" 2>&1); eq "neither can one that can't be compared" 2 $?
has "saying that" "could not compare the worktree with closing_baseline" "$OUT"
rm -r "$WORKDIR/shim"

# starts <count>: sets STARTS to how many programs check starts to read and
# compare the record of that many older files.
starts() {
    local i p
    new_repo
    open workon
    for ((i = 0; i < $1; i++)); do : >"$REPO/old-$i"; done
    (cd "$REPO" && "$RC" baseline "$S")
    for p in koto grep awk sed; do shim "$p" "echo $p >>'$WORKDIR/starts'; exec \"\$REAL\" \"\$@\""; done
    : >"$WORKDIR/starts"
    (cd "$REPO" && PATH="$WORKDIR/shim:$PATH" "$RC" check "$S") >/dev/null
    rm -r "$WORKDIR/shim"
    STARTS=$(grep -c '' "$WORKDIR/starts")
}
starts 2
FEW=$STARTS
eq "the stand-ins count" yes "$(if [ "$FEW" -gt 2 ]; then echo yes; else echo no; fi)"
starts 40
eq "40 older files take no more programs to compare than 2" "$FEW" "$STARTS"

# Names that end in half a UTF-8 character. The lists come from a stand-in
# `git status`, since macOS's file system takes no such name.
UTF8=""
for l in C.UTF-8 en_US.UTF-8; do
    # shellcheck disable=SC2016 # expanded by the bash it starts
    [ -n "$UTF8" ] || [ "$(LC_ALL=$l bash -c 's=$(printf "\303\251"); echo "${#s}"' 2>/dev/null)" != 1 ] || UTF8=$l
done
if [ -z "$UTF8" ]; then
    echo "skip names and commit subjects that end in half a UTF-8 character (no UTF-8 locale here)"
else
    new_repo
    open workon
    # shellcheck disable=SC2016 # the stand-in's own text
    shim git 'LIST=${0%/*}/list
case " $* " in
    *" --untracked-files=all "*) exec /bin/cat "$LIST-all" ;;
    *" --untracked-files=no "*) exec /bin/cat "$LIST-no" ;;
esac
exec "$REAL" "$@"'
    # listed <untracked> <changed>: what the stand-in lists, as printf formats.
    # shellcheck disable=SC2059
    listed() { printf "$1" >"$WORKDIR/shim/list-all"; printf "$2" >"$WORKDIR/shim/list-no"; }
    half() { OUT=$(cd "$REPO" && LC_ALL=$UTF8 PATH="$WORKDIR/shim:$PATH" "$RC" "$@" 2>&1); }
    listed '?? old\351\0' ' M gone\351\0'
    half baseline "$S"
    half check "$S"; eq "a name ending in half a character is on the record" 0 $?
    listed '?? old\351\0?? new.txt\0' ' M gone\351\0 M new.sh\0'
    half check "$S"; eq "a file listed after one stops the run" 1 $?
    has "the untracked one is named, not excused with it" '"message":"stray: new.txt"' "$OUT"
    has "and the edited one" '"message":"uncommitted: new.sh"' "$OUT"
    listed '?? old\351\0' ' M gone\351\0 M last\351\0'
    half check "$S"; eq "so does such a name when it's the last" 1 $?
    has "and it is named" '"message":"uncommitted: last' "$OUT"
    listed '?? old\351\0' ' M gone\351\0'
    half write "$S" "$WORKDIR/job/tmp/reasoning.md"; eq "a brief is written with them in it" 0 $?
    B=$(LC_ALL=$UTF8 "$PLUGIN/scripts/handoff-brief.sh" read --session "$S" 2>&1)
    has "read shows the last of them" "older: uncommitted: gone" "$B"
    hasnt "and still finds the sections after it" "[flag]" "$B"
    listed '?? old\351\0?? one\351\0?? two\351\0' ' M gone\351\0'
    half check "$S"; eq "two such files one after the other stop the run" 1 $?
    eq "each with a finding of its own" 2 "$(LC_ALL=C grep -c '^::koto-finding::.*"message":"stray: ' <<<"$OUT")"
    rm -r "$WORKDIR/shim"
    # The same end on the subjects of commits, on a branch with no upstream: git
    # prints the last letter as that one byte when its log is set to Latin-1.
    (cd "$REPO" && git checkout -q -b feature/z --no-track && git config i18n.logOutputEncoding ISO-8859-1 \
        && git commit -q --allow-empty -m "$(printf 'fix: one\303\251')" \
        && git commit -q --allow-empty -m "$(printf 'fix: two\303\251')")
    OUT=$(cd "$REPO" && LC_ALL=$UTF8 "$RC" check "$S" 2>&1); eq "two commits with such subjects stop it" 1 $?
    eq "and each is named" 2 "$(LC_ALL=C grep -c '^::koto-finding::.*"message":"unpushed: ' <<<"$OUT")"
fi

# With log.showSignature on, git log prints what gpg.program says of a signed
# commit among the commits. The signature is no real one, and the stand-in only
# says a line. The branch has no upstream, so run-close.sh lists the commits.
new_repo
open workon
(cd "$REPO" && "$RC" baseline "$S") >/dev/null 2>&1
printf '#!/bin/sh\nprintf "a line from gpg\\n" >&2\nexit 1\n' >"$WORKDIR/gpg.sh"
chmod +x "$WORKDIR/gpg.sh"
(cd "$REPO" && git checkout -q -b feature/signed --no-track && git commit -q --allow-empty -m "fix: signed" \
    && c=$(git cat-file commit HEAD | awk '{ print } /^committer / && !d {
        print "gpgsig -----BEGIN PGP SIGNATURE-----"; print " "; print " -----END PGP SIGNATURE-----"; d = 1 }' \
        | git hash-object -t commit -w --stdin) \
    && git reset -q --hard "$c" && git config log.showSignature true && git config gpg.program "$WORKDIR/gpg.sh")
has "the fixture's own log prints the stand-in's line" "a line from gpg" "$(git -C "$REPO" log -1 2>&1)"
OUT=$(cd "$REPO" && "$RC" check "$S" 2>&1); eq "a signed commit only here stops it" 1 $?
eq "log.showSignature adds no line to the commits named" 1 "$(grep -c '^::koto-finding::.*"message":"unpushed: ' <<<"$OUT")"
rm -f "$WORKDIR/gpg.sh"

# --- the remote is asked --------------------------------------------------------------------

echo "--- the remote is asked"
# lost <branch>: HEAD is pushed to that branch, and this clone's copy of
# feature/x still stands at the commit before, as when a push's answer is lost.
lost() {
    (cd "$REPO" && old=$(git rev-parse HEAD) && git commit -q --allow-empty -m "fix: late" \
        && git push -q origin "HEAD:refs/heads/$1" && git update-ref refs/remotes/origin/feature/x "$old" \
        && if [ "$1" != feature/x ]; then git update-ref -d "refs/remotes/origin/$1"; fi) >/dev/null 2>&1
    H=$(git -C "$REPO" rev-parse HEAD)
}
look() { OUT=$(cd "$REPO" && "$RC" check "$S" 2>&1); }

# What each read is given, from a stand-in git that writes it down.
new_repo
open workon
# shellcheck disable=SC2016 # the stand-in's own text
shim git 'case " $* " in *" ls-remote "*)
    echo "prompt=[${GIT_TERMINAL_PROMPT-unset}] askpass=[${GIT_ASKPASS-unset}] ssh=[${GIT_SSH_COMMAND-unset}]" >>"${0%/*}/../asked" ;;
esac
exec "$REAL" "$@"'
asked() { (cd "$REPO" && PATH="$WORKDIR/shim:$PATH" "$RC" "$@") >/dev/null 2>&1; }
: >"$WORKDIR/asked"
asked enter "$S"
asked check "$S"; eq "a run with everything pushed passes" 0 $?
eq "and never asks the remote" "" "$(cat "$WORKDIR/asked")"
(cd "$REPO" && git commit -q --allow-empty -m "fix: one" && git commit -q --allow-empty -m "fix: two")
asked check "$S"; eq "two commits that are only here stop it" 1 $?
eq "the remote is asked once for both, with no prompt and ssh in batch mode" \
    "prompt=[0] askpass=[] ssh=[ssh -o BatchMode=yes]" "$(cat "$WORKDIR/asked")"
git -C "$REPO" config core.sshCommand "ssh -v"
: >"$WORKDIR/asked"
asked check "$S"
eq "an ssh command that is set stays" "prompt=[0] askpass=[] ssh=[unset]" "$(cat "$WORKDIR/asked")"
rm -r "$WORKDIR/shim"

new_repo
open workon
OLD=$(git -C "$REPO" rev-parse HEAD)
lost feature/x
look; eq "a push whose answer was lost counts as pushed" 0 $?
eq "and this clone's copy of the branch hasn't moved" "$OLD" "$(git -C "$REPO" rev-parse refs/remotes/origin/feature/x)"
(cd "$REPO" && "$RC" enter "$S")
eq "enter records the head the remote has" "$H" "$(ctx closing_head)"

new_repo
open workon
lost other/feature/x
look; eq "a branch whose name only ends the same way doesn't count" 1 $?
has "the commit is named" "unpushed: $H" "$OUT"

# The read fails. The address has a sign-in in it, which no line may show.
new_repo
open workon
lost feature/x
git -C "$REPO" remote set-url origin "file://user:hush@localhost$WORKDIR/gone.git"
look; eq "a remote that can't be asked settles nothing" 1 $?
has "the line stays and says so" "unpushed: $H fix: late (origin couldn't be asked whether it has this)" "$OUT"
hasnt "without the address" "hush" "$OUT"
git -C "$REPO" config branch.feature/x.pushRemote "file://user:hush@localhost$WORKDIR/gone.git"
git -C "$REPO" config branch.feature/x.remote "file://user:hush@localhost$WORKDIR/gone.git"
look
has "a remote given as an address isn't shown either" "(the remote couldn't be asked whether it has this)" "$OUT"
hasnt "nor is its sign-in" "hush" "$OUT"

# The read hangs, with a program of its own underneath it.
new_repo
open workon
lost feature/x
printf '#!/bin/sh\necho $$ >"%s"\nexec sleep 120\n' "$WORKDIR/hung" >"$WORKDIR/hang.sh"
chmod +x "$WORKDIR/hang.sh"
git -C "$REPO" config remote.origin.uploadpack "$WORKDIR/hang.sh"
T0=$SECONDS
look; eq "a read that hangs settles nothing" 1 $?
eq "and is over well inside the gate's 60 seconds" yes "$(if [ $((SECONDS - T0)) -lt 40 ]; then echo yes; else echo "$((SECONDS - T0)) s"; fi)"
has "the line says the remote couldn't be asked" "origin couldn't be asked whether it has this" "$OUT"
# A dead program answers kill -0 until it's collected, and this one is collected
# by whatever adopts it, not by run-close.sh, so it can still answer after the
# read is over (shirabe#3373). The case gives it up to 10 seconds to go. That
# can't pass one left running: most of its 120 seconds are still to go then.
if [ -s "$WORKDIR/hung" ]; then
    HUNG=$(cat "$WORKDIR/hung")
    HUNG_IS=gone
    T0=$SECONDS
    while kill -0 "$HUNG" 2>/dev/null; do
        [ $((SECONDS - T0)) -lt 10 ] || { HUNG_IS="still there at the 10-second limit"; break; }
        sleep 0.1
    done
else
    HUNG_IS="never started"
fi
eq "what it started is gone" gone "$HUNG_IS"
case "$HUNG_IS" in still*) ps -o pid= -o stat= -o args= -p "$HUNG"; kill "$HUNG" 2>/dev/null ;; esac

# Somebody else pushed on top: the remote stands at a commit this clone lacks.
new_repo
open workon
lost feature/x
rm -rf "$WORKDIR/theirs"
git clone -q --branch feature/x "$WORKDIR/remote.git" "$WORKDIR/theirs" 2>/dev/null
(cd "$WORKDIR/theirs" && git commit -q --allow-empty -m "fix: theirs" && git push -q origin feature/x) 2>/dev/null
AHEAD=$(git -C "$WORKDIR/theirs" rev-parse HEAD)
look; eq "a remote head this clone doesn't have settles nothing" 1 $?
has "the line names it and the way out" \
    "(may have landed: origin has feature/x at $AHEAD, which this clone doesn't have; run git fetch origin $AHEAD; then tick again)" "$OUT"
(cd "$REPO" && git fetch -q origin "$AHEAD") 2>/dev/null
look; eq "after that fetch, a head on top of the commit counts" 0 $?
rm -rf "$WORKDIR/theirs"

# The remote branch has another name, and this clone has no ref for it.
new_repo
open workon
lost topic
(cd "$REPO" && git update-ref -d refs/remotes/origin/feature/x && git push -q origin --delete feature/x \
    && git config branch.feature/x.merge refs/heads/topic) >/dev/null 2>&1
look; eq "the branch it tracks counts under its own name" 0 $?

# The branch is pushed to a fork, and tracks main on origin.
new_repo
open workon
git clone -q --bare "$WORKDIR/remote.git" "$WORKDIR/fork.git" 2>/dev/null
(cd "$REPO" && git remote add fork "$WORKDIR/fork.git" && git config branch.feature/x.pushRemote fork \
    && git config branch.feature/x.merge refs/heads/main && git commit -q --allow-empty -m "fix: late" \
    && git push -q fork HEAD:refs/heads/feature/x && git update-ref -d refs/remotes/fork/feature/x) >/dev/null 2>&1
look; eq "the remote the branch is pushed to is asked" 0 $?
rm -rf "$WORKDIR/fork.git"

for p in "$WO closing_check" "$WO exit_closing" "$EX closing_check" "$CO closing_check"; do
    has "$(basename "${p% *}") ${p##* }: a push that worked and can't be confirmed has an end" \
        "When a push worked and the line comes back saying the remote \`couldn't be asked\`, don't push again: wait a minute and tick with no evidence, once. When it comes back after that, submit \`closing_status: blocked\`" \
        "$(directive "${p% *}" "${p##* }" | tr '\n' ' ' | tr -s ' ')"
done

# --- no unreviewed commit -----------------------------------------------------------------

echo "--- no unreviewed commit"
for p in "$WO closing_check" "$WO exit_closing" "$EX closing_check" "$CO closing_check"; do
    T=$(directive "${p% *}" "${p##* }" | tr '\n' ' ')
    has "$(basename "${p% *}") ${p##* }: only what changes no behaviour is committed" \
        "No reviewer sees a commit made here. So commit only what changes no behaviour" "$T"
    # A stop over a commit that may have landed names everything in the way, or,
    # past 20 lines, 20 with some of each kind, and both numbers.
    has "$(basename "${p% *}") ${p##* }: a stop at the limit names everything in the way, not only the commit" \
        "every line the check printed that still stands in the way, files first, then commits, and what couldn't be checked" "$T"
    has "$(basename "${p% *}") ${p##* }: past 20 lines, 20 of them and both numbers" \
        'Whenever `closing_detail` would name more than 20 lines, it names 20 and says how many files and how many commits there are; when there are both, the 20 hold at least one of each' "$T"
    has "$(basename "${p% *}") ${p##* }: a list koto cut is read from the check itself" \
        'When the gate says `findings_truncated: true`, koto shows only part of the list: from the worktree, run `{{PLUGIN_ROOT}}/scripts/run-close.sh check {{SESSION_NAME}}` for all of it' "$T"
    has "$(basename "${p% *}") ${p##* }: an older file this run changed is named without a brief too" \
        'if it did, say so in the brief, and in `closing_detail` when you submit `blocked`' "$T"
done
has "exit_closing: and starts with the verdict the stop replaces" \
    '`closing_detail` then starts with the verdict' "$(directive "$WO" exit_closing | tr '\n' ' ')"
T=$(directive "$CO" closing_check | tr '\n' ' ' | tr -s ' ')
has "coordinated: with no cascade recorded, a commit isn't pushed as one" \
    'Push with a plain `git push`, never with the commands below, which would record the cascade as done' "$T"
has "coordinated: a record that can't be read means no push" \
    "the record can't be read. Push nothing and submit \`closing_status: blocked\`" "$T"
has "coordinated: after a failed push, the branch on GitHub is read before a second try" \
    'When `node-push.sh` exits nonzero, run the same `git ls-remote` again before anything else' "$T"
has "coordinated: a push that landed isn't repeated, and the check finds it out" \
    "It's HEAD: the push landed and worked, so don't push again. Tick with no evidence: the check asks the remote itself" "$T"
hasnt "coordinated: the agent fetches nothing for it" "git fetch origin \"" "$T"
has "coordinated: only a branch still at the older commit gets one more try" \
    "It's the commit printed before the push: nothing was pushed. Run \`node-push.sh\` once more. If that fails too, read the branch once more: at HEAD, that push landed, and the first point holds; anywhere else, submit \`closing_status: blocked\`" "$T"
has "coordinated: two pushes at most" "Never push a third time" "$T"
has "coordinated: a branch anywhere else, or one that can't be read, gets none" \
    "It's any other commit, or it prints nothing or fails: don't try again. Submit \`closing_status: blocked\`" "$T"
has "coordinated: no push is forced" "Never push with force." "$T"

# --- children ---------------------------------------------------------------------------------------

echo "--- children"
new_repo
open workon
P=$S
open workon "$P"
echo x >"$REPO/other.txt"
OUT=$(cd "$REPO" && "$RC" check "$S"); eq "a child passes the check" 0 $?
has "saying whose worktree it is" "its parent checks only the checkout the parent runs in" "$OUT"
(cd "$REPO" && "$RC" brief "$S") >/dev/null; eq "a child passes the brief gate" 0 $?
# A child whose issue was already complete passes the closing states. Another
# run's file is still in the shared checkout.
put result_route already_complete
tick "$GO"
eq "a child whose issue was already complete isn't stopped" result_report "$AT"
write
eq "its brief command succeeds beside another run's file" 0 "$WRC"
has "saying the parent writes it" "its parent writes the brief" "$OUT"
eq "and writes none" no "$(brief)"
tick '{"outcome":"already_complete","step":"analysis","reason":"It was there."}'
eq "and the child ends without one" done_already_complete "$AT"
C=$S
# A child stopped by its own verdict skips the closing state: `koto rewind` goes
# to the state before the terminal, and /execute rewinds an outline step's child
# to run it again. A root run stops at the closing state, as does one whose
# role can't be read.
STOP='{"decide_outcome":"decided","decided_next":"stop"}'
for n in "13 task_validation" "14 post_research_validation" "15 plan_validation"; do
    open "stop-${n% *}" "$P"
    put failure_reason "${n#* } exit: a duplicate"
    tick "$GO"
    tick "$STOP"
    eq "${n#* }: a child stopped by its verdict ends in the same tick" validation_exit "$AT"
    eq "${n#* }: with no brief" no "$(brief)"
    k rewind "$S" >/dev/null 2>&1
    eq "${n#* }: a rewind takes the child back to decide_first" decide_first "$(k status "$S" | jq -r '.current_state')"
    tick
    eq "${n#* }: where a tick doesn't end it again" decide_first "$AT"
    tick '{"decide_outcome":"decided","decided_next":"resume"}'
    eq "${n#* }: and resume goes back to the state it left" "${n#* }" "$AT"
    open "stop-${n% *}"
    put failure_reason "${n#* } exit: a duplicate"
    tick "$GO"
    tick "$STOP"
    eq "${n#* }: a root run stops at the closing state" exit_closing "$AT"
done
eq "the other run's file is still there" x "$(cat "$REPO/other.txt")"
# A coordinated run's work item, opened as step-agent-handoff.md has it: no koto
# parent, only --dispatched-by and SHARED_BRANCH. An earlier item's commit is on
# the node branch, which nobody pushes until the node is done.
has "the coordinated hand-off opens an item with its shared branch" "--var SHARED_BRANCH={{SHARED_BRANCH}}" \
    "$(cat "$SRC_ROOT/skills/execute/references/step-agent-handoff.md")"
new_repo
(cd "$REPO" && git checkout -q --no-track -b impl/plan-node && echo y >earlier.txt && git add earlier.txt \
    && git -c user.name=t -c user.email=t@example.com commit -qm "an earlier item") || fail "the node branch"
# open_item <fixture> [<init flag>...]
open_item() {
    N=$((N + 1))
    S="run-$N"
    k init "$S" --template "$WORKDIR/$1.md" --var PLUGIN_ROOT="$PLUGIN" --dispatched-by "$P" "${@:2}" >"$WORKDIR/init.out" 2>&1 \
        || fail "koto init $1: $(head -c 400 "$WORKDIR/init.out")"
}
open_item workon --var SHARED_BRANCH=impl/plan-node
put result_route already_complete
tick "$GO"
eq "a work item already complete isn't held for an earlier item's commit" result_report "$AT"
write
eq "its brief command succeeds" 0 "$WRC"
eq "and writes none" no "$(brief)"
tick '{"outcome":"already_complete","step":"analysis","reason":"It was there."}'
eq "and it ends as already complete" done_already_complete "$AT"
(cd "$REPO" && "$RC" is-child "$S") >/dev/null 2>&1; eq "is-child: a coordinated work item" 0 $?
# The owning session goes on to the node's next item only when it reads one of
# two terminals through child-read.sh, so the item above doesn't stop the node.
# The earlier item's commit is still only here: node-push_test.sh has the push
# that takes it along.
has "the coordinated run goes on past a work item already complete" \
    "A child at a terminal other than \`done\` or \`done_already_complete\` can't be resolved either" \
    "$(cat "$SRC_ROOT/skills/execute/koto-templates/execute-coordinated.md")"
eq "which is what the owning session reads of this one" "done_already_complete true" \
    "$(cd "$WORKDIR" && "$PLUGIN/skills/execute/scripts/child-read.sh" "$REPO" status "$S" | jq -r '"\(.current_state) \(.is_terminal)"')"
eq "and the earlier item's commit is still unpushed" "" "$(cd "$REPO" && git branch -r --contains HEAD)"
ITEM=$S
# The role can't be read (koto's session list fails): SHARED_BRANCH still settles
# an item, and nothing settles a root run.
REAL_KOTO=$(command -v koto)
mkdir -p "$WORKDIR/nolist"
cat >"$WORKDIR/nolist/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-}" = "session list" ]; then echo "koto: session list refused" >&2; exit 1; fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$WORKDIR/nolist/koto"
(cd "$REPO" && PATH="$WORKDIR/nolist:$PATH" "$RC" is-child "$ITEM") >/dev/null 2>&1; eq "is-child: a work item whose role can't be read" 0 $?
open_item workon
(cd "$REPO" && PATH="$WORKDIR/nolist:$PATH" "$RC" is-child "$S") >/dev/null 2>&1; eq "is-child: a root run whose role can't be read" 2 $?
(cd "$REPO" && PATH="$WORKDIR/nolist:$PATH" "$RC" check "$S") >/dev/null 2>&1; eq "and its check holds" 2 $?
# The log: a bad line after the first event changes nothing, and a log that
# isn't there never makes a child.
LOG="$(k session dir "$ITEM")/koto-$ITEM.state.jsonl"
cp "$LOG" "$WORKDIR/item.log" || fail "the work item's log"
printf '{"torn\n' >>"$LOG"
(cd "$REPO" && "$RC" is-child "$ITEM") >/dev/null 2>&1; eq "is-child: a work item with a bad line in its log" 0 $?
rm -f -- "$LOG"
(cd "$REPO" && "$RC" is-child "$ITEM") >/dev/null 2>&1; eq "is-child: a work item whose log is gone" 2 $?
(cd "$REPO" && "$RC" check "$ITEM") >/dev/null 2>&1; eq "and its check holds" 2 $?
cp "$WORKDIR/item.log" "$LOG"
open_item stop-15 --var SHARED_BRANCH=impl/plan-node
put failure_reason "plan_validation exit: a duplicate"
tick "$GO"
tick "$STOP"
eq "a work item stopped by its verdict ends in the same tick" validation_exit "$AT"
k rewind "$S" >/dev/null 2>&1
eq "and a rewind takes it back to decide_first" decide_first "$(k status "$S" | jq -r '.current_state')"
# A root run another session dispatched owns its branch: it is held.
open_item workon
put result_route already_complete
tick "$GO"
eq "a dispatched root run is held for the same commit" closing_check "$AT"
(cd "$REPO" && "$RC" is-child "$S") >/dev/null 2>&1; eq "is-child: a dispatched root run" 1 $?
S=$C
(cd "$REPO" && "$RC" check no-such-run) >/dev/null 2>&1; eq "a role that can't be read holds" 2 $?
(cd "$REPO" && "$RC" is-child "$C") >/dev/null 2>&1; eq "is-child: a child" 0 $?
(cd "$REPO" && "$RC" is-child "$P") >/dev/null 2>&1; eq "is-child: a root run" 1 $?
(cd "$REPO" && "$RC" is-child no-such-run) >/dev/null 2>&1; eq "is-child: a role that can't be read" 2 $?
(cd "$WORKDIR/job" && "$RC" is-child "$C") >/dev/null 2>&1; eq "is-child: asked outside a work tree" 0 $?
# The shipped gate, with a role that can't be read: a root's answer.
G=$(awk '/^      is_child:$/ { f = 1 } f && /^        command:/ { sub(/^ *command: \047/, ""); sub(/\047$/, ""); print; exit }' "$WO" \
    | sed "s#{{PLUGIN_ROOT}}#$PLUGIN#g; s#{{SESSION_NAME}}#no-such-run#")
(cd "$REPO" && bash -c "$G") >/dev/null 2>&1; eq "the is_child gate never takes an unread role for a child" 1 $?

# --- the script -----------------------------------------------------------------------------------------

echo "--- the script"
new_repo
open workon
(cd "$REPO" && "$RC") >/dev/null 2>&1; eq "no arguments is a usage error" 2 $?
(cd "$REPO" && "$RC" clean "$S") >/dev/null 2>&1; eq "an unknown mode is a usage error" 2 $?
(cd "$WORKDIR" && "$RC" check "$S") >/dev/null 2>&1; eq "outside a work tree it can't tell" 2 $?
write
(cd "$REPO" && "$RC" brief "$S") >/dev/null; eq "a brief written at HEAD passes" 0 $?
put closing_brief_head 0123456789012345678901234567890123456789
OUT=$(cd "$REPO" && "$RC" brief "$S"); eq "one written at another head doesn't" 1 $?
has "saying why" "write it again" "$OUT"
new_repo
open workon
(cd "$REPO" && git commit -q --allow-empty -m "fix: elsewhere" && git push -q origin HEAD:feature/other) 2>/dev/null
OUT=$(cd "$REPO" && "$RC" check "$S"); eq "a commit pushed to another branch, not to the branch's own, stops" 1 $?
has "naming the commit" "fix: elsewhere" "$OUT"
new_repo
(cd "$REPO" && git branch -q --unset-upstream)
(cd "$REPO" && "$RC" check "$S") >/dev/null; eq "no upstream passes when a remote branch holds HEAD" 0 $?
(cd "$REPO" && git commit -q --allow-empty -m "fix: local")
OUT=$(cd "$REPO" && "$RC" check "$S"); eq "and stops when none does" 1 $?
has "naming the branch" "no-upstream: feature/x" "$OUT"
(cd "$REPO" && "$RC" baseline "$S" && "$RC" check "$S") >/dev/null; eq "commits from before the run don't stop it" 0 $?
(cd "$REPO" && git checkout -q feature/x && git mv app.sh "b c.sh" && echo n >staged.txt && git add staged.txt)
OUT=$(cd "$REPO" && "$RC" check "$S")
has "a renamed file is named by its new path" "uncommitted: b c.sh" "$OUT"
hasnt "and not by its old one" "uncommitted: app.sh" "$OUT"
has "a file added but not committed is named" "uncommitted: staged.txt" "$OUT"
H=$(cd "$REPO" && git rev-parse HEAD)
open workon
(cd "$REPO" && "$RC" enter "$S")
eq "enter records no head for a commit no remote has" none "$(ctx closing_head)"
put closing_head "$H"
(cd "$REPO" && "$RC" enter "$S")
eq "enter keeps a head already recorded" "$H" "$(ctx closing_head)"

[ "$PART" = all ] || finish "$PART"
finish
