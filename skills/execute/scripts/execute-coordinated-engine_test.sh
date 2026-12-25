#!/usr/bin/env bash
# execute-coordinated-engine_test.sh — the coordinated envelope on a real koto
# Part of the execute skill
#
# Drives execute-coordinated.md to each of its terminals under the real koto,
# with --no-cleanup on every tick, the way /execute drives it, and asserts that
# the session is retained and that `koto status` shows the declared result
# keys. The default actions (record-coordination-verdict.sh and
# record-merge-verdict.sh --confirm) run for real; GitHub is the eval gh shim's
# repository model (see coord-test-helpers.sh), which koto hands to the actions
# on its PATH.
#
# Cases:
#   merged                  two repositories, the coordination PR MERGED: the
#                           result has outcome=merged, pr naming the
#                           coordination PR, and repos listing both
#   merged (home outside)   the coordination PR in acme/repo-a, every node in
#                           acme/repo-b: coord_setup reaches coord_loop and the
#                           run ends merged with repos=acme/repo-b
#   ready_awaiting_merge    two independent roots without --merge: pr,
#                           waiting, reason=merge-not-requested
#   paused_awaiting_merges  a root awaiting a human, its successor waiting:
#                           pr, waiting, resume, reason; resume carries --merge
#                           exactly when MERGE is true
#   done_blocked (DIRTY)    outcome=ready-awaiting-merge, reason=merge-state:DIRTY
#   done_blocked (error)    outcome=error, step=execute:pr-adopt
#   coordination merge not observed   the coordination PR still OPEN after its
#                           recorded merge call: coord_merge_confirm routes to
#                           ready_awaiting_merge with reason=merge-not-observed,
#                           never merged
#   the same with a file left   still OPEN, or a confirm read that fails:
#                           done_blocked with step=execute:closing and
#                           reason=merge-not-observed; landed by then: on to
#                           run_brief and merged, the file named in left, and
#                           a failed read after that, or one that says OPEN,
#                           doesn't undo it. No brief and still OPEN: done_blocked too
#   a commit pushed at closing_check   before the cascade and after it, its
#                           checks still running: back to coord_loop, never
#                           done_blocked, then ready_awaiting_merge once they
#                           pass. After the cascade the push records its head,
#                           so a later --merge merges it. The directive's own
#                           command tells the two apart, and a record it can't
#                           read from both; its read of the branch tells a push
#                           that was refused from one that landed. A push that
#                           lands with its answer lost: the check asks the
#                           remote itself, and the run does what the directive
#                           says for the line it then prints, to the same
#                           ending; when the check can't ask, done_blocked with
#                           a reason that says the push worked. A single-branch
#                           clone, with its push answered: the same ending
#   done_error             coord_setup blocked: outcome=error,
#                           step=execute:coord_setup; a typed setup stop
#                           (store-mismatch) assigns its code as the reason
#   the body at each terminal  coord_verdict's default action renders the
#                           coordination PR's body: ready_awaiting_merge,
#                           paused_awaiting_merges, done_blocked (DIRTY) and
#                           done_blocked (error) each post it once, in their
#                           own case, with body=posted in the result; merged
#                           posts nothing (body=unchanged); a setup stop
#                           (done_error) posts nothing
#   a render refusal        a record naming a private repository under a
#                           public coordination PR ends at done_blocked with
#                           step=execute:visibility and nothing posted
#   a coordination body that couldn't be posted   coordination:body-stale in
#                           the attempts, the coordination PR a draft: the run
#                           ends ready_awaiting_merge with
#                           reason=merge-refused:body-stale
#   the record across a pause  a run at paused_awaiting_merges re-invoked
#                           through execute-open.sh is replaced with its run/
#                           keys carried byte-equal and no merge_attempts; a carry that fails after the
#                           replacement keeps its snapshot, and the next open
#                           carries from it; with the PLAN deleted before the
#                           re-invocation, the opener still picks
#                           execute-coordinated.md and setup reads repos from
#                           run/setup into coord_loop
#   recovery                no record and an owned PR on a node branch, store
#                           session: done_error with reason=session-absent
#                           and no body edit; the same on github: setup
#                           stops recovery-unproven with a next= line, and
#                           the run ends at done_error with that reason,
#                           nothing posted, commented on, or merged, and no
#                           run/setup sealed
#   follow-ups             a --follow-up on a new run: setup stops
#                           follow-up-node, done_error with that reason,
#                           nothing posted, no run/setup; a follow-up closed
#                           unmerged against a node GitHub reports MERGED:
#                           ready_awaiting_merge with
#                           reason=follow-up-closed:<url>, the follow-up
#                           waiting, no merge; an open one without --merge:
#                           reason=merge-not-requested, the follow-up waiting
#   overrides              koto refuses `koto overrides record` on
#                           coord_verdict's and coord_merge_confirm's gates,
#                           with and without --with-data
#   retention               a terminal reached with --no-cleanup keeps the
#                           session's context; a control without it loses it
#   --koto-leg              the execute leg's promoted payload carries outcome,
#                           pr, repos, resume, and waiting, and the leg names
#                           execute-coordinated.md as the template
#
# A new run's setup runs the real record-coord-setup.sh, which seals the run
# record before any node PR exists, as in a real run; the node PRs a case
# added with ct_pr reach the gh model only after it (open_run), and the case
# then seeds the heads the run recorded up to its moment through the test
# helper (run-record.sh itself, on the real koto). Follow-up PRs are held back
# the same way. The
# recovery cases (open_recovering) leave their node PRs in the model before
# setup: there they mean a started run.
#
# In a checkout whose path koto's --var allowlist refuses (a `+` in a
# directory name), the cases run a copy of the template with this checkout's
# path written in for {{PLUGIN_ROOT}}, as terminal-retention_test.sh does.
#
# A tick a case needs to get past a default action goes through tick(), which
# ticks again when koto stopped the action at its 30-second limit, as the
# state's fallback says to, and fails naming the state when the limit outlasts
# its retries: a loaded host can pass that limit with nothing wrong in the
# action. The cases that hold a run at a failing action tick koto directly.
#
# Usage: execute-coordinated-engine_test.sh
# Exit codes: 0 all pass, or koto absent (a loud SKIP); 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(CDPATH='' cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(CDPATH='' cd "$SKILL_DIR/../.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/execute-coordinated.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

if ! command -v koto >/dev/null 2>&1; then
    suite_skip "koto not on PATH -- the engine-backed cases did not run"
fi
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }
# koto's recorded command environment hides this harness's stand-in variables
# from the commands koto runs; the knob keeps the old environment where the
# koto accepts it (scripts/lib/koto-legacy-env.sh; temporary, #483).
. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
# shellcheck source=../../../scripts/lib/closing-testlib.sh
. "$REPO_ROOT/scripts/lib/closing-testlib.sh"

# shellcheck source=coord-test-helpers.sh
. "$SCRIPT_DIR/coord-test-helpers.sh"
# The real engine, not the helpers' context stub.
rm -f "$CT_BIN/koto"

KOTO_ALLOW='^[a-zA-Z0-9._/:@ -]*$'
TPL="$TEMPLATE"
if [[ $REPO_ROOT =~ $KOTO_ALLOW ]]; then
    PLUGIN_ROOT_VAR="$REPO_ROOT"
else
    ln -s "$REPO_ROOT" "$CT_WORK/plugin"
    if [[ $CT_WORK/plugin =~ $KOTO_ALLOW ]]; then
        PLUGIN_ROOT_VAR="$CT_WORK/plugin"
    else
        mkdir -p "$CT_WORK/derived/skills/execute/koto-templates"
        TPL="$CT_WORK/derived/skills/execute/koto-templates/execute-coordinated.md"
        sed "s#{{PLUGIN_ROOT}}#$REPO_ROOT#g" "$TEMPLATE" > "$TPL"
        PLUGIN_ROOT_VAR=/koto-probe
        echo "  note: this checkout's path is outside koto's --var allowlist, so these cases run a"
        echo "        copy of execute-coordinated.md with the path written in for {{PLUGIN_ROOT}}"
    fi
fi

COORD_URL="https://github.com/acme/repo-a/pull/10"

# fixture <slug> [two-repo|remote] -- a coordination checkout for one case, on CT_CB,
# with docs/plans/PLAN-<slug>.md committed. Sets REPO and CT_SLUG.
fixture() {
    CT_SLUG="$1"
    REPO="$CT_WORK/repo-$1"
    ct_repo "$REPO"
    ct_plan "$REPO" "${2:-}"
    mv "$REPO/docs/plans/PLAN-t.md" "$REPO/docs/plans/PLAN-$1.md"
    (cd "$REPO" && git add docs && git commit -q -m "docs: plan")
}
k() { (cd "$REPO" && koto "$@"); }

# open_run <slug> <merge> [extra init args] -- init, record the setup, open
# the case's node PRs, and tick into coord_loop.
open_run() {
    local s="execute-$1" st seed="$EVAL_SCENARIO_DIR/gh/db.json" live="$GH_CALL_LOG.d/db.json" held rc
    shift
    local merge="$1"
    shift
    # $KOTO_LEGACY_ENV_ARG: #483.
    k init "$s" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC="docs/plans/PLAN-$CT_SLUG.md" --var PLAN_SLUG="$CT_SLUG" \
        --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var MERGE="$merge" "$@" >"$CASE/init.out" 2>&1 \
        || { fail "koto init $s: $(cat "$CASE/init.out")"; return 1; }
    # The node PRs the case added (ct_pr, on impl/ branches) reach the model
    # only once setup has sealed the record, as in a real run, where
    # node-push.sh opens them after setup: an owned PR on a node branch at
    # setup means a run had started, and setup would stop or recover rather
    # than seal a new one. Follow-up PRs (ct_follow_up_pr, on fix/ branches)
    # are held back the same way, since a run's follow-ups are opened after
    # its nodes. They are held out of the seed the shim's first call
    # (setup's) copies, then added to the model it built, with the
    # remote_url the shim gives a seeded PR in default_repo.
    held=$(jq -c '[.prs[] | select(.headRefName | startswith("impl/") or startswith("fix/"))]' "$seed")
    cp "$seed" "$seed.full"
    jq '.prs |= map(select(.headRefName | (startswith("impl/") or startswith("fix/")) | not))' "$seed.full" > "$seed"
    (cd "$REPO" && bash "$SCRIPT_DIR/record-coord-setup.sh" --session "$s" --plan "docs/plans/PLAN-$CT_SLUG.md" \
        >/dev/null 2>"$CASE/setup.err")
    rc=$?
    mv "$seed.full" "$seed"
    if [ -f "$live" ]; then
        jq --argjson h "$held" --arg u "$(git -C "$REPO" remote get-url --push origin 2>/dev/null)" \
            '.default_repo as $home | .prs += ($h | map(if $u != "" and .repo == $home then . + {remote_url: $u} else . end))' \
            "$live" > "$live.tmp" && mv "$live.tmp" "$live"
    fi
    [ "$rc" -eq 0 ] || { fail "record-coord-setup.sh: $(cat "$CASE/setup.err")"; return 1; }
    k next "$s" --no-cleanup >/dev/null 2>&1
    st=$(k status "$s" | jq -r '.current_state')
    [ "$st" = coord_loop ] || { fail "$s stopped at $st, not coord_loop"; return 1; }
}

# action_timed_out -- the last tick's output ($CASE/next.json) shows a default
# action koto stopped at its time limit; prints "<state>: <koto's message>".
action_timed_out() {
    jq -Rer 'fromjson? | .blocking_conditions // [] | .[]
        | select(.type == "action" and .status == "timed_out")
        | "\(.output.state // "?"): \(.output.stderr // "timed out")"' "$CASE/next.json" 2>/dev/null
}

# tick <session> [koto next args...] -- one `koto next` into $CASE/next.json.
# koto runs a default action under a fixed 30-second limit that a template
# can't raise, and on a loaded host coord_verdict's and coord_merge_confirm's
# actions can pass it (#1062), which leaves the run at that state. Both
# states' fallbacks say to tick again, which re-runs the action, so tick does
# that up to TICK_RETRIES times. A timeout that outlasts them fails here,
# naming the state, so the case reports the cause rather than a terminal or a
# leg payload that never arrived. Three retries: an action that takes past
# 30 seconds four times running is stuck, not slow, and each retry can cost
# the suite another 30.
TICK_RETRIES=3
tick() {
    local s="$1" n=0 why flag=""
    shift
    case " $* " in *" --no-cleanup "*) flag=--no-cleanup ;; esac
    k next "$s" "$@" >"$CASE/next.json" 2>&1
    while why=$(action_timed_out); do
        if [ "$n" -ge "$TICK_RETRIES" ]; then
            fail "$s: koto stopped the default action at $why, on $((n + 1)) ticks"
            return 1
        fi
        n=$((n + 1))
        echo "  note: $s: koto stopped the default action at $why; ticking again ($n of $TICK_RETRIES)"
        # No --with-data: the first tick's evidence moved the run already, and
        # a tick with none re-runs the state's action.
        k next "$s" ${flag:+"$flag"} >"$CASE/next.json" 2>&1
    done
}

# finish <slug> <loop_line> [--bare] -- submit the loop's stopping line.
finish() {
    local s="execute-$1" line="$2" exit_kind flag="--no-cleanup"
    case "$line" in done:*) exit_kind=done ;; pause) exit_kind=pause ;; *) exit_kind=error ;; esac
    [ "${3:-}" = --bare ] && flag=""
    # The closing step holds a ready run until its checkout is closed and the
    # run-end brief is written.
    (cd "$REPO" && closed_run "$s") || fail "$s: could not leave the run closed"
    tick "$s" --with-data "{\"loop_exit\":\"$exit_kind\",\"loop_line\":\"$line\"}" ${flag:+"$flag"}
    write_brief "$s" ${flag:+"$flag"}
}

# write_brief <session> [--no-cleanup] -- when the last tick stopped at
# run_brief, write the brief it asks for and tick again.
write_brief() {
    if (cd "$REPO" && brief_asked "$1"); then tick "$@"; fi
}

# record <slug> <helper> [args...] -- seed the run record of execute-<slug>
# through the test helper (run-record.sh on the real koto), after setup sealed
# it: the node PRs and heads the run recorded up to the case's moment.
record() {
    local slug="$1"
    shift
    (cd "$REPO" && CT_RECORD_SESSION="execute-$slug" && "$@") \
        || fail "seeding execute-$slug's run record: $*"
}

state_of() { k status "execute-$1" 2>/dev/null | jq -r '.current_state // "gone"'; }
payload() { k status "execute-$1" 2>/dev/null | jq -r --arg k "$2" '.result.payload[$k] // ""'; }

# body_posts <slug> <count> -- the case made <count> posts of the coordination
# PR's body (pr edit 10), and the result's body says what the last render did.
body_posts() {
    local n
    n=$(ct_calls | grep -c '^pr edit 10 ')
    if [ "$n" = "$2" ]; then
        pass "$1: the coordination PR's body was posted $2 time(s), result body=$(payload "$1" body)"
    else
        fail "$1: $n posts of the coordination PR's body, expected $2 (result body=[$(payload "$1" body)])"
    fi
}

# expect_terminal <slug> <state> <key=value>... -- the session is retained at
# <state> and its result payload holds each value (a value of `+` means
# "non-empty").
expect_terminal() {
    local slug="$1" want="$2" kv key val got ok=1
    shift 2
    if [ "$(state_of "$slug")" != "$want" ]; then
        fail "$slug: stopped at $(state_of "$slug"), not $want"
        head -c 800 "$CASE/next.json"; echo
        return
    fi
    for kv in "$@"; do
        key="${kv%%=*}"; val="${kv#*=}"
        got=$(payload "$slug" "$key")
        if [ "$val" = "+" ]; then
            [ -n "$got" ] || { fail "$slug: result $key is empty"; ok=0; }
        elif [ "$got" != "$val" ]; then
            fail "$slug: result $key expected [$val], got [$got]"; ok=0
        fi
    done
    [ "$ok" -eq 1 ] && pass "$slug reaches $want, retained, with result $*"
}

# --- merged -----------------------------------------------------------------------

ct_case merged
fixture merged two-repo
CT_COORD_STATE=MERGED
ct_write_db
open_run merged true && finish merged "done:merged"
expect_terminal merged merged outcome=merged "pr=$COORD_URL" "repos=acme/repo-a,acme/repo-b" body=unchanged
body_posts merged 0
if ct_calls | grep -q -- '--head docs/t --state all' && ! ct_calls | grep -q 'acme/repo-a,acme/repo-b'; then
    pass "the confirm read looked up the coordination branch in home_repo, never the comma-joined repos"
else
    fail "the confirm read's lookups: $(ct_calls | grep 'pr list')"
fi

# The coordination PR is read as MERGED at the verdict, and the confirm read
# after it fails. `--json state` with nothing after it is that read alone.
ct_case merged-unreadable
fixture munread two-repo
CT_COORD_STATE=MERGED
ct_write_db
if open_run munread true; then
    export GH_SHIM_FAIL='^pr view 10 .*--json state$'
    finish munread "done:merged"
    unset GH_SHIM_FAIL
fi
expect_terminal munread merged outcome=merged "pr=$COORD_URL"
if ct_calls | grep -Eq '^pr view 10 .*--json state$' \
    && grep -q 'seen MERGED at the verdict.*the confirming read failed' "$(k session dir execute-munread)"/*.state.jsonl 2>/dev/null; then
    pass "the confirm read was made and failed, and the session's log says the merge was seen at the verdict"
else
    fail "munread: the confirm read or its record is missing: $(ct_calls | grep 'pr view 10')"
fi

# The coordination PR in acme/repo-a over a PLAN whose nodes are all in
# acme/repo-b: coord_setup's gates pass, and the verdict reads the run whole.
ct_case home-outside
fixture homeout remote
CT_COORD_STATE=MERGED
ct_write_db
open_run homeout true && finish homeout "done:merged"
expect_terminal homeout merged outcome=merged "pr=$COORD_URL" "repos=acme/repo-b"
if [ "$(k context get execute-homeout home_repo 2>/dev/null)" = acme/repo-a ]; then
    pass "home outside the write set: home_repo=acme/repo-a is recorded beside repos=acme/repo-b"
else
    fail "home outside the write set: home_repo [$(k context get execute-homeout home_repo 2>/dev/null)]"
fi

# --- ready_awaiting_merge ---------------------------------------------------------

ct_case ready
fixture ready two-repo
ct_pr acme/repo-a 11 impl/ready-pr-repo-a-default
ct_pr acme/repo-b 21 impl/ready-pr-repo-b-default
ct_write_db
if open_run ready false; then
    record ready ct_record_node pr-repo-a-default acme/repo-a 11
    record ready ct_record_node pr-repo-b-default acme/repo-b 21
    finish ready "done:ready-awaiting-merge"
fi
expect_terminal ready ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" waiting=+ \
    reason=merge-not-requested "repos=acme/repo-a,acme/repo-b" body=posted
body_posts ready 1
if ct_calls | grep -q '^pr merge'; then fail "a run without --merge called pr merge"; else pass "no pr merge without --merge"; fi

# The same ending with a file left in the coordination checkout: held at
# closing_check with the file named, then on once it's gone.
# ready_run <slug> -- a run with both nodes recorded and a stray file, its
# loop finished.
ready_run() {
    fixture "$1" two-repo
    ct_pr acme/repo-a 11 "impl/$1-pr-repo-a-default"
    ct_pr acme/repo-b 21 "impl/$1-pr-repo-b-default"
    ct_write_db
    open_run "$1" false || return 1
    record "$1" ct_record_node pr-repo-a-default acme/repo-a 11
    record "$1" ct_record_node pr-repo-b-default acme/repo-b 21
    (cd "$REPO" && closed_run "execute-$1") || return 1
    echo x > "$REPO/leftover.txt"
    tick "execute-$1" --with-data '{"loop_exit":"done","loop_line":"done:ready-awaiting-merge"}' --no-cleanup
}
ct_case ready-stray
ready_run rstray
if [ "$(state_of rstray)" = closing_check ] && grep -q 'stray: leftover.txt' "$CASE/next.json"; then
    pass "a stray file holds a ready run at closing_check, named"
else
    fail "a stray file: at $(state_of rstray): $(head -c 600 "$CASE/next.json")"
fi
rm -f "$REPO/leftover.txt"
tick execute-rstray --no-cleanup
write_brief execute-rstray --no-cleanup
expect_terminal rstray ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-not-requested

# A run opened before the template had the closing step keeps the states it was
# opened with, and today's scripts run from them: it reaches its ending with
# the stray file there.
ct_case ready-before-closing
NOW_TPL="$TPL"
TPL="$CT_WORK/before-closing/skills/execute/koto-templates/execute-coordinated.md"
mkdir -p "$(dirname "$TPL")"
before_closing "$NOW_TPL" > "$TPL"
if grep -qE '^  (closing_check|run_brief):$|target: (closing_check|run_brief)' "$TPL"; then
    fail "the before-closing copy still has the closing states"
fi
ready_run rbefore
expect_terminal rbefore ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" reason=merge-not-requested

ct_case merged-before-closing
fixture mbefore
CT_COORD_STATE=MERGED
ct_write_db
if open_run mbefore true; then
    for key in closing_baseline closing_head closing_brief_head brief/brief.md; do
        k context remove execute-mbefore "$key" >/dev/null 2>&1
    done
    tick execute-mbefore --with-data '{"loop_exit":"done","loop_line":"done:merged"}' --no-cleanup
fi
expect_terminal mbefore merged outcome=merged "pr=$COORD_URL"
TPL="$NOW_TPL"

# --- paused_awaiting_merges -------------------------------------------------------

ct_case paused
fixture paused
ct_pr "$CT_REPO" 11 "impl/paused-$CT_CORE"
ct_write_db
if open_run paused false; then
    record paused ct_record_node "$CT_CORE" "$CT_REPO" 11
    finish paused "pause"
fi
expect_terminal paused paused_awaiting_merges outcome=paused-awaiting-merges "pr=$COORD_URL" waiting=+ \
    "resume=/execute docs/plans/PLAN-paused.md" reason=merge-not-requested body=posted
body_posts paused 1
if ct_calls | grep -Eq '^pr (close|create)'; then fail "the pause closed or opened a PR"; else pass "the pause leaves the coordination PR open and opens nothing"; fi

ct_case paused-merge
fixture pausedm
ct_pr "$CT_REPO" 11 "impl/pausedm-$CT_CORE" 'merge="stays-open"'
ct_write_db
if open_run pausedm true; then
    record pausedm ct_record_node "$CT_CORE" "$CT_REPO" 11
    printf '%s' "$CT_CORE:merge-not-observed" | k context add execute-pausedm merge_attempts
    finish pausedm "pause"
fi
expect_terminal pausedm paused_awaiting_merges outcome=paused-awaiting-merges \
    "resume=/execute docs/plans/PLAN-pausedm.md --merge" reason=merge-not-observed
OUT=$(k status execute-pausedm | bash "$SCRIPT_DIR/print-exit.sh")
if grep -qx "pr=https://github.com/acme/repo-a/pull/11 waiting=human reason=merge-not-observed" <<<"$OUT" \
    && grep -qx "resume=/execute docs/plans/PLAN-pausedm.md --merge" <<<"$OUT" \
    && grep -qx "outcome=paused-awaiting-merges" <<<"$OUT" && grep -qx "repos=acme/repo-a" <<<"$OUT"; then
    pass "print-exit.sh renders the pause: one pr= line per unmerged PR, repos=, and resume= with --merge"
else
    fail "the pause's exit lines: [$OUT]"
fi

# --- done_blocked -----------------------------------------------------------------

ct_case dirty
fixture dirty
ct_pr "$CT_REPO" 11 "impl/dirty-$CT_CORE" 'mergeStateStatus="DIRTY"'
ct_write_db
if open_run dirty true; then
    record dirty ct_record_node "$CT_CORE" "$CT_REPO" 11
    finish dirty "pause"
fi
expect_terminal dirty done_blocked outcome=ready-awaiting-merge reason=merge-state:DIRTY "pr=$COORD_URL" body=posted
body_posts dirty 1

ct_case error
fixture error
ct_pr "$CT_REPO" 11 "impl/error-$CT_CORE" 'author="someone-else"'
ct_write_db
if open_run error true; then
    record error ct_record_node "$CT_CORE" "$CT_REPO" 11
    finish error "error:execute:pr-adopt"
fi
expect_terminal error done_blocked outcome=error step=execute:pr-adopt body=posted
body_posts error 1
OUT=$(k status execute-error | bash "$SCRIPT_DIR/print-exit.sh")
if grep -qx 'outcome=error' <<<"$OUT" && grep -qx 'step=execute:pr-adopt' <<<"$OUT"; then
    pass "print-exit.sh renders outcome=error with its step= line"
else
    fail "the error's exit lines: [$OUT]"
fi

# --- the coordination merge not observed -------------------------------------------

ct_case coord-not-observed
fixture cno
ct_pr "$CT_REPO" 11 "impl/cno-$CT_CORE" 'state="MERGED"'
ct_pr "$CT_REPO" 12 "impl/cno-$CT_CLI" 'state="MERGED"'
CT_COORD_DRAFT=false
CT_COORD_MERGE=stays-open
ct_write_db
if open_run cno true; then
    # The cascade ran (the PLAN is gone, its pushed head recorded), and this
    # run's merge call on the coordination PR was accepted without landing.
    record cno ct_record_node "$CT_CORE" "$CT_REPO" 11
    record cno ct_record_node "$CT_CLI" "$CT_REPO" 12
    record cno ct_record_cascade pushed "$CT_HEAD"
    (cd "$REPO" && git rm -q "docs/plans/PLAN-cno.md" && git commit -q -m "chore: cascade")
    printf '%s' "coordination:merge-not-observed" | k context add execute-cno merge_attempts
    finish cno "done:ready-awaiting-merge"
fi
expect_terminal cno ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-not-observed "pr=$COORD_URL" waiting=+
if grep -q '"coord_merge_confirm"' "$(k session dir execute-cno)"/*.state.jsonl 2>/dev/null; then
    pass "the coordination PR's merge was confirmed by coord_merge_confirm's live read, which saw it OPEN"
else
    fail "the run did not pass through coord_merge_confirm"
fi
OUT=$(k status execute-cno | bash "$SCRIPT_DIR/print-exit.sh")
if grep -q 'outcome=merged' <<<"$OUT"; then
    fail "outcome=merged printed for a merge that was not observed"
elif grep -q '^note=the PR may still be queued' <<<"$OUT"; then
    pass "no outcome=merged anywhere, and the may-still-be-queued line is printed"
else
    fail "the exit lines lack the may-still-be-queued note: [$OUT]"
fi

# The same called merge, and the confirm read fails: this run never read the
# coordination PR as MERGED, so it doesn't end at merged.
ct_case coord-called-unreadable
fixture cunread
ct_pr "$CT_REPO" 11 "impl/cunread-$CT_CORE" 'state="MERGED"'
ct_pr "$CT_REPO" 12 "impl/cunread-$CT_CLI" 'state="MERGED"'
CT_COORD_DRAFT=false
CT_COORD_MERGE=stays-open
ct_write_db
if open_run cunread true; then
    record cunread ct_record_node "$CT_CORE" "$CT_REPO" 11
    record cunread ct_record_node "$CT_CLI" "$CT_REPO" 12
    record cunread ct_record_cascade pushed "$CT_HEAD"
    (cd "$REPO" && git rm -q "docs/plans/PLAN-cunread.md" && git commit -q -m "chore: cascade")
    printf '%s' "coordination:merge-not-observed" | k context add execute-cunread merge_attempts
    export GH_SHIM_FAIL='^pr view 10 .*--json state$'
    finish cunread "done:ready-awaiting-merge"
    unset GH_SHIM_FAIL
fi
expect_terminal cunread ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-not-observed "pr=$COORD_URL" waiting=+
if grep -q '"coord_merge_confirm"' "$(k session dir execute-cunread)"/*.state.jsonl 2>/dev/null; then
    pass "a coordination merge called and never seen went through the confirm read that failed"
else
    fail "cunread did not pass through coord_merge_confirm"
fi

# The same merge call, with a file left in the coordination checkout. The
# recorded verdict is `merged` though nobody saw the merge, so the confirm read
# decides what the leftover does to the run.
# unseen_run <slug> [clean] -- a run whose merge call was accepted and not seen,
# with no brief yet and, unless clean, a stray file; its loop finished.
unseen_run() {
    fixture "$1"
    ct_pr "$CT_REPO" 11 "impl/$1-$CT_CORE" 'state="MERGED"'
    ct_pr "$CT_REPO" 12 "impl/$1-$CT_CLI" 'state="MERGED"'
    CT_COORD_DRAFT=false
    CT_COORD_MERGE=stays-open
    ct_write_db
    open_run "$1" true || return 1
    record "$1" ct_record_node "$CT_CORE" "$CT_REPO" 11
    record "$1" ct_record_node "$CT_CLI" "$CT_REPO" 12
    record "$1" ct_record_cascade pushed "$CT_HEAD"
    (cd "$REPO" && git rm -q "docs/plans/PLAN-$1.md" && git commit -q -m "chore: cascade" \
        && closed_run "execute-$1") || return 1
    printf '%s' "coordination:merge-not-observed" | k context add "execute-$1" merge_attempts
    [ "${2:-}" = clean ] || echo x > "$REPO/leftover.txt"
    tick "execute-$1" --with-data '{"loop_exit":"done","loop_line":"done:ready-awaiting-merge"}' --no-cleanup
}
# at <slug> <state> <label>
at() { if [ "$(state_of "$1")" = "$2" ]; then pass "$3"; else fail "$3: at $(state_of "$1"): $(head -c 600 "$CASE/next.json")"; fi; }
# may_be_open <slug> -- the recorded reason says the merge wasn't confirmed.
may_be_open() {
    case "$(k context get "execute-$1" failure_reason 2>/dev/null)" in
        *"could not be confirmed"*"may still be open"*) pass "$1: the reason says the merge wasn't confirmed and the pull request may still be open" ;;
        *) fail "$1: failure_reason [$(k context get "execute-$1" failure_reason 2>&1)]" ;;
    esac
}
has_brief() { k context exists "execute-$1" brief/brief.md >/dev/null 2>&1; }
LEFTOVER='{"closing_status":"blocked","closing_detail":"stray: leftover.txt"}'

ct_case unseen-left-open
unseen_run uopen
at uopen closing_check "an unseen merge with a stray file stops at closing_check"
tick execute-uopen --with-data "$LEFTOVER" --no-cleanup
expect_terminal uopen done_blocked outcome=error step=execute:closing reason=merge-not-observed "pr=$COORD_URL" waiting=+
may_be_open uopen
if [ "$(k context get execute-uopen closing_left 2>/dev/null)" = "closing_check: stray: leftover.txt" ]; then
    pass "uopen: what was left is named in closing_left"
else
    fail "uopen: closing_left [$(k context get execute-uopen closing_left 2>&1)]"
fi
if has_brief uopen; then fail "uopen: a run that ended blocked has a brief"; else pass "uopen: a run that ended blocked has no brief"; fi

ct_case unseen-left-merged
unseen_run umerged
at umerged closing_check "the same run, before its merge lands"
DB="$GH_CALL_LOG.d/db.json"
jq '(.prs[] | select(.number == 10) | .state) = "MERGED"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
tick execute-umerged --with-data "$LEFTOVER" --no-cleanup
at umerged run_brief "landed since: the confirm read sees it, and the run goes on to its brief"
printf 'event: end\n' | k context add execute-umerged brief/brief.md >/dev/null
tick execute-umerged --no-cleanup
expect_terminal umerged merged outcome=merged "pr=$COORD_URL" "left=closing_check: stray: leftover.txt"
if [ -z "$(payload umerged waiting)" ]; then pass "umerged: nothing is waited on"; else fail "umerged: waiting [$(payload umerged waiting)]"; fi

ct_case unseen-left-merged-then-unreadable
unseen_run uagain
DB="$GH_CALL_LOG.d/db.json"
jq '(.prs[] | select(.number == 10) | .state) = "MERGED"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
tick execute-uagain --with-data "$LEFTOVER" --no-cleanup
at uagain run_brief "the confirm read saw the merge"
k context remove execute-uagain home_repo >/dev/null 2>&1
write_brief execute-uagain --no-cleanup
at uagain coord_merge_confirm "the read after the brief fails: the run holds"
tick execute-uagain --with-data '{"confirm_status":"unreadable"}' --no-cleanup
expect_terminal uagain merged outcome=merged "left=closing_check: stray: leftover.txt"

# A merge doesn't come undone, so a stale OPEN after it is no better than a
# failed read.
ct_case unseen-left-merged-then-open
unseen_run ustale
DB="$GH_CALL_LOG.d/db.json"
jq '(.prs[] | select(.number == 10) | .state) = "MERGED"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
tick execute-ustale --with-data "$LEFTOVER" --no-cleanup
at ustale run_brief "the confirm read saw the merge, before one that says OPEN"
jq '(.prs[] | select(.number == 10) | .state) = "OPEN"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
READS=$(ct_calls | grep -Ec '^pr view 10 .*--json state$')
write_brief execute-ustale --no-cleanup
expect_terminal ustale merged outcome=merged "left=closing_check: stray: leftover.txt"
if [ "$(ct_calls | grep -Ec '^pr view 10 .*--json state$')" -gt "$READS" ]; then
    pass "ustale: the read after the brief was made, and answered OPEN"
else
    fail "ustale: no read after the brief: $(ct_calls | grep 'pr view 10')"
fi

ct_case unseen-left-unreadable
unseen_run uread
at uread closing_check "the same run, before a confirm read that fails"
k context remove execute-uread home_repo >/dev/null 2>&1
tick execute-uread --with-data "$LEFTOVER" --no-cleanup
at uread coord_merge_confirm "a failed confirm read is neither merged nor not merged: the run holds"
tick execute-uread --with-data '{"confirm_status":"unreadable"}' --no-cleanup
expect_terminal uread done_blocked outcome=error step=execute:closing reason=merge-not-observed
may_be_open uread

ct_case unseen-no-brief
unseen_run unobrief clean
at unobrief run_brief "an unseen merge with nothing left asks for the brief"
tick execute-unobrief --with-data '{"brief_status":"blocked","brief_detail":"gh is down"}' --no-cleanup
expect_terminal unobrief done_blocked outcome=error step=execute:closing reason=merge-not-observed
may_be_open unobrief

ct_case unseen-clean-merged
unseen_run ucmerged clean
at ucmerged run_brief "nothing left: the run asks for its brief before the merge lands"
DB="$GH_CALL_LOG.d/db.json"
jq '(.prs[] | select(.number == 10) | .state) = "MERGED"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
write_brief execute-ucmerged --no-cleanup
expect_terminal ucmerged merged outcome=merged "pr=$COORD_URL" left= no_brief= waiting=
if has_brief ucmerged; then pass "ucmerged: the merged run keeps its brief"; else fail "ucmerged: the merged run has no brief"; fi

ct_case unseen-clean-merged-no-brief
unseen_run ucnobrief clean
at ucnobrief run_brief "the same run, with no brief to be had"
DB="$GH_CALL_LOG.d/db.json"
jq '(.prs[] | select(.number == 10) | .state) = "MERGED"' "$DB" > "$DB.tmp" && mv "$DB.tmp" "$DB"
tick execute-ucnobrief --with-data '{"brief_status":"blocked","brief_detail":"gh is down"}' --no-cleanup
expect_terminal ucnobrief merged outcome=merged "pr=$COORD_URL" left= no_brief=+ waiting=
if has_brief ucnobrief; then fail "ucnobrief: a run that wrote no brief has one"; else pass "ucnobrief: no brief, and the result says why"; fi

ct_case unseen-clean-unreadable
unseen_run ucread clean
at ucread run_brief "the same run, before a confirm read that fails"
k context remove execute-ucread home_repo >/dev/null 2>&1
write_brief execute-ucread --no-cleanup
at ucread coord_merge_confirm "the brief is written and the confirm read fails: the run holds"
tick execute-ucread --with-data '{"confirm_status":"unreadable"}' --no-cleanup
expect_terminal ucread ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-not-observed "pr=$COORD_URL" waiting=+
if has_brief ucread; then pass "ucread: the run keeps its brief"; else fail "ucread: the run has no brief"; fi

# --- a commit pushed at the closing step --------------------------------------------
#
# The branch is really pushed to the fixture's origin here, so the check itself
# tells a commit that is only here from one that was pushed. gh's model reads
# the coordination PR's head from that origin.

# checks_10 <pending|pass> -- the state of the coordination PR's one check.
checks_10() {
    local db="$GH_CALL_LOG.d/db.json"
    jq --arg b "$1" '(.prs[] | select(.number == 10) | .checks[0].bucket) = $b' "$db" > "$db.tmp" && mv "$db.tmp" "$db"
}
# loop_line <slug> <merge> -- what coordinated-next.sh prints for the run now.
loop_line() {
    (cd "$REPO" && bash "$SCRIPT_DIR/coordinated-next.sh" --session "execute-$1" --plan "docs/plans/PLAN-$1.md" \
        --slug "$1" --repos "$(koto context get "execute-$1" repos)" \
        --home-repo "$(koto context get "execute-$1" home_repo)" --coord-branch "$CT_CB" \
        --merge "$2" --attempts "" </dev/null 2>>"$CASE/next.err")
}
# push_cascade <slug> -- the push that records the head it pushed as the
# cascade's, as the cascade step and the closing directive have it.
push_cascade() {
    (cd "$REPO" && bash "$SCRIPT_DIR/node-push.sh" coordination --session "execute-$1" --slug "$1" \
        --home-repo "$(koto context get "execute-$1" home_repo)" --coord-branch "$CT_CB" </dev/null) \
        >>"$CASE/push.out" 2>&1 || fail "$1: node-push.sh coordination: $(tail -3 "$CASE/push.out")"
}
# cascade_read <slug> -- runs the closing directive's own command for whether
# the cascade is recorded as pushed, and says what it printed.
CASCADE_CMD=$(sed -n '/^## closing_check$/,/^## run_brief$/p' "$TEMPLATE" \
    | sed -n 's/^\(koto context list {{SESSION_NAME}} .*\)$/\1/p')
cascade_read() {
    local cmd="${CASCADE_CMD//\{\{SESSION_NAME\}\}/execute-$1}"
    [ -n "$cmd" ] || { echo "the directive has no such command"; return; }
    (cd "$REPO" && bash -c "$cmd" 2>/dev/null) | tr -d ' \n'
}
# remote_head -- runs the closing directive's own read of the branch on GitHub,
# which decides whether a failed push may be tried again, and prints the commit.
REMOTE_CMD=$(sed -n '/^## closing_check$/,/^## run_brief$/p' "$TEMPLATE" | sed -n '/^git ls-remote /p')
remote_head() {
    [ -n "$REMOTE_CMD" ] || { echo "the directive has no such command"; return; }
    (cd "$REPO" && CB="$CT_CB" bash -c "$REMOTE_CMD" 2>/dev/null) | cut -f1
}
# The closing directive's text on one line, and the two answers the cases below
# take from it: what it has a run submit for a `head-moved` line, and what it has
# a run say when a push worked and the check couldn't confirm it.
CLOSING_TEXT=$(sed -n '/^## closing_check$/,/^## run_brief$/p' "$TEMPLATE" | tr '\n' ' ' | tr -s ' ')
MOVED_STATUS=$(sed -n '/^## closing_check$/,/^## run_brief$/p' "$TEMPLATE" \
    | sed -n 's/^`head-moved` means .* Submit `closing_status: \([a-z]*\)`.*$/\1/p')
UNCONFIRMED=$(grep -o "the push worked and the check couldn't confirm it" <<<"$CLOSING_TEXT")
# failed_push <slug> refused|lost -- a push node-push.sh reports as failed, for
# real: the origin turns it down, or takes it and dies before it answers, which
# leaves this clone's origin/<branch> at the older commit. Returns its exit code.
failed_push() {
    local hook rc
    hook="$(git -C "$REPO" remote get-url origin)/hooks"
    mkdir -p "$hook"
    if [ "$2" = refused ]; then
        hook="$hook/pre-receive"
        printf '#!/bin/sh\nexit 1\n' > "$hook"
    else
        # Runs once the branch has moved; its parent is the git receive-pack
        # that would send the answer.
        hook="$hook/reference-transaction"
        printf '#!/bin/sh\n[ "$1" = committed ] && kill -9 "$PPID"\nexit 0\n' > "$hook"
    fi
    chmod +x "$hook"
    (cd "$REPO" && bash "$SCRIPT_DIR/node-push.sh" coordination --session "execute-$1" --slug "$1" \
        --home-repo "$(koto context get "execute-$1" home_repo)" --coord-branch "$CT_CB" </dev/null) \
        >>"$CASE/push.out" 2>&1
    rc=$?
    rm -f "$hook"
    return "$rc"
}
# lost_answer <slug> -- a push whose answer is lost: the branch on GitHub is at
# HEAD, and this clone's copy of it isn't.
lost_answer() {
    local rc head seen
    failed_push "$1" lost
    rc=$?
    head=$(git -C "$REPO" rev-parse HEAD)
    seen=$(git -C "$REPO" rev-parse "refs/remotes/origin/$CT_CB")
    if [ "$rc" -eq 68 ] && [ "$(remote_head)" = "$head" ] && [ "$seen" = "$CASCADE_HEAD" ]; then
        pass "$1: a push whose answer is lost exits 68, with GitHub at HEAD and origin/$CT_CB still at the older commit"
    else
        fail "$1: a push whose answer is lost: exit $rc, GitHub [$(remote_head)], origin/$CT_CB [$seen], HEAD [$head]"
    fi
}
# after_cascade <slug> -- a run whose node PRs are merged and whose cascade is
# recorded as pushed, at closing_check with one commit that is only here. Sets
# CASCADE_HEAD, the commit the cascade was pushed at.
after_cascade() {
    fixture "$1"
    ct_pr "$CT_REPO" 11 "impl/$1-$CT_CORE" 'state="MERGED"'
    ct_pr "$CT_REPO" 12 "impl/$1-$CT_CLI" 'state="MERGED"'
    CT_COORD_DRAFT=false
    ct_write_db
    open_run "$1" false || return 1
    record "$1" ct_record_node "$CT_CORE" "$CT_REPO" 11
    record "$1" ct_record_node "$CT_CLI" "$CT_REPO" 12
    (cd "$REPO" && git rm -q "docs/plans/PLAN-$1.md" && git commit -q -m "chore: cascade" \
        && git push -q -u origin "$CT_CB" 2>/dev/null && closed_run "execute-$1")
    push_cascade "$1"
    CASCADE_HEAD=$(git -C "$REPO" rev-parse HEAD)
    echo x > "$REPO/leftover.txt"
    tick "execute-$1" --with-data '{"loop_exit":"done","loop_line":"done:ready-awaiting-merge"}' --no-cleanup
    commit_leftover "$1"
}
# check_lines -- what the closing check found on the last tick, a line each. The
# response also holds the directive, whose text names every kind of line, so a
# search of the whole response would always match.
check_lines() {
    jq -r '.blocking_conditions // [] | .[] | select(.name == "worktree_closed") | .failure.findings[]?.message' \
        "$CASE/next.json" 2>/dev/null
}
# commit_leftover <slug> -- the stray file, committed as this run's own.
commit_leftover() {
    (cd "$REPO" && git add leftover.txt && git commit -q -m "docs: a note the run left")
    tick "execute-$1" --no-cleanup
    if grep -q '^unpushed: ' <<<"$(check_lines)"; then pass "$1: the commit is only here, and named"
    else fail "$1: an unpushed commit: at $(state_of "$1"): $(head -c 600 "$CASE/next.json")"; fi
}
# back_to_loop <slug> -- the commit is pushed and its checks are running: the
# run says so and goes back to the loop, which knows how to wait for them. What
# it submits is what the directive says for the one line the check prints.
back_to_loop() {
    checks_10 pending
    tick "execute-$1" --no-cleanup
    if grep -q '^head-moved: ' <<<"$(check_lines)" && [ "$(check_lines | grep -c '')" -eq 1 ]; then
        pass "$1: pushed, only the moved head is named"
    else
        fail "$1: a pushed commit: at $(state_of "$1"): $(head -c 600 "$CASE/next.json")"
        return
    fi
    tick "execute-$1" --with-data "{\"closing_status\":\"$MOVED_STATUS\"}" --no-cleanup
    at "$1" coord_loop "$1: with its checks still running, the run goes back to the loop"
}

# Before the cascade: node PRs still open, so nothing pins the head.
ct_case pushed-before-cascade
fixture pbefore two-repo
ct_pr acme/repo-a 11 impl/pbefore-pr-repo-a-default
ct_pr acme/repo-b 21 impl/pbefore-pr-repo-b-default
ct_write_db
if open_run pbefore false; then
    record pbefore ct_record_node pr-repo-a-default acme/repo-a 11
    record pbefore ct_record_node pr-repo-b-default acme/repo-b 21
    (cd "$REPO" && git push -q -u origin "$CT_CB" 2>/dev/null && closed_run execute-pbefore)
    echo x > "$REPO/leftover.txt"
    tick execute-pbefore --with-data '{"loop_exit":"done","loop_line":"done:ready-awaiting-merge"}' --no-cleanup
    commit_leftover pbefore
    got=$(cascade_read pbefore)
    case "$got" in
        "[]"*) pass "pbefore: the directive's command prints [] first, so the push is a plain one" ;;
        *) fail "pbefore: the directive's command printed [$got]" ;;
    esac
    (cd "$REPO" && git push -q origin "$CT_CB" 2>/dev/null)
    back_to_loop pbefore
    checks_10 pass
    got=$(loop_line pbefore false)
    if [ "$got" = done:ready-awaiting-merge ]; then pass "pbefore: the loop ends as it did before"; else fail "pbefore: the loop printed [$got]"; fi
    tick execute-pbefore --with-data "{\"loop_exit\":\"done\",\"loop_line\":\"$got\"}" --no-cleanup
    write_brief execute-pbefore --no-cleanup
fi
expect_terminal pbefore ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" reason=merge-not-requested

# After it: every node PR merged, the coordination PR ready, and its merge
# pinned to the head run/cascade records.
ct_case pushed-after-cascade
if after_cascade pafter; then
    got=$(cascade_read pafter)
    case "$got" in
        '["run/cascade"]{'*'"verdict":"pushed"'*) pass "pafter: the directive's command shows the cascade recorded as pushed" ;;
        *) fail "pafter: the directive's command printed [$got]" ;;
    esac
    CTX_DIR="$(k session dir execute-pafter)/ctx"
    if [ "$(id -u)" -eq 0 ] || [ ! -d "$CTX_DIR" ]; then
        echo "  skip pafter: no context folder this user can be kept from reading"
    else
        chmod 000 "$CTX_DIR"
        got=$(cascade_read pafter)
        chmod 700 "$CTX_DIR"
        case "$got" in
            '['*|"the directive has no such command") fail "pafter: an unreadable record: the command printed [$got]" ;;
            *) pass "pafter: an unreadable record prints no list, so it can't pass for an absent one" ;;
        esac
    fi
    # A push GitHub refuses leaves the branch at the older commit, so the
    # directive allows one more try; after one that landed it reads as HEAD.
    failed_push pafter refused
    rc=$?
    got=$(remote_head)
    if [ "$rc" -eq 68 ] && [ "$got" = "$CASCADE_HEAD" ]; then pass "pafter: after a refused push the directive's read prints the older commit"
    else fail "pafter: a refused push exited $rc and the directive's read printed [$got]"; fi
    push_cascade pafter
    got=$(remote_head)
    if [ "$got" = "$(git -C "$REPO" rev-parse HEAD)" ]; then pass "pafter: after a push that landed it prints HEAD"
    else fail "pafter: after a push that landed the directive's read printed [$got]"; fi
    back_to_loop pafter
    got=$(loop_line pafter false)
    if [ "$got" = evaluate-coordination ]; then pass "pafter: the loop waits for the pushed commit's checks"; else fail "pafter: the loop printed [$got]"; fi
    checks_10 pass
    got=$(loop_line pafter true)
    if [ "$got" = merge-coordination ]; then pass "pafter: a later --merge merges the pushed commit"; else fail "pafter: with --merge the loop printed [$got]"; fi
    # The same with the head a plain push would have left in the record.
    record pafter ct_record_cascade pushed "$CASCADE_HEAD"
    got=$(loop_line pafter true)
    if [ "$got" = done:ready-awaiting-merge ]; then pass "pafter: with the older head still recorded, --merge would stop"; else fail "pafter: with the older head the loop printed [$got]"; fi
    push_cascade pafter
    got=$(loop_line pafter false)
    tick execute-pafter --with-data "{\"loop_exit\":\"done\",\"loop_line\":\"$got\"}" --no-cleanup
    write_brief execute-pafter --no-cleanup
fi
expect_terminal pafter ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" reason=merge-not-requested

# The push lands and its answer is lost. The run only ticks again, as the
# directive has it: this clone's copy of the branch still stands at the older
# commit, so nothing but the check's own read of the remote gets it further.
ct_case pushed-answer-lost
if after_cascade plost; then
    lost_answer plost
    back_to_loop plost
    got=$(git -C "$REPO" rev-parse "refs/remotes/origin/$CT_CB")
    if [ "$got" = "$CASCADE_HEAD" ]; then pass "plost: the check moved no ref of this clone"
    else fail "plost: origin/$CT_CB is [$got], not [$CASCADE_HEAD]"; fi
    checks_10 pass
    got=$(loop_line plost false)
    tick execute-plost --with-data "{\"loop_exit\":\"done\",\"loop_line\":\"$got\"}" --no-cleanup
    write_brief execute-plost --no-cleanup
fi
expect_terminal plost ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" reason=merge-not-requested

# A checkout with a single-branch clone's settings: its fetch setting leaves the
# branch out, so a push that worked leaves no ref for it and no upstream.
ct_case pushed-single-branch
if after_cascade psingle; then
    git -C "$REPO" config remote.origin.fetch '+refs/heads/main:refs/remotes/origin/main'
    git -C "$REPO" update-ref -d "refs/remotes/origin/$CT_CB"
    push_cascade psingle
    if [ "$(remote_head)" = "$(git -C "$REPO" rev-parse HEAD)" ] \
        && ! git -C "$REPO" rev-parse --verify --quiet '@{u}' >/dev/null; then
        pass "psingle: the push worked, and the clone has no upstream to show it"
    else
        fail "psingle: GitHub [$(remote_head)], upstream [$(git -C "$REPO" rev-parse '@{u}' 2>&1)]"
    fi
    back_to_loop psingle
    checks_10 pass
    got=$(loop_line psingle false)
    tick execute-psingle --with-data "{\"loop_exit\":\"done\",\"loop_line\":\"$got\"}" --no-cleanup
    write_brief execute-psingle --no-cleanup
fi
expect_terminal psingle ready_awaiting_merge outcome=ready-awaiting-merge "pr=$COORD_URL" reason=merge-not-requested

# The first try is refused, the second lands and its answer is lost, and the
# check can't ask the remote: the run ends as blocked, and its reason doesn't say
# the push failed.
ct_case pushed-answer-lost-remote-silent
if [ -n "$MOVED_STATUS" ] && [ -n "$UNCONFIRMED" ]; then pass "the directive says what to submit for a moved head and for a push the check can't confirm"
else fail "the directive: moved head [$MOVED_STATUS], unconfirmed push [$UNCONFIRMED]"; fi
if after_cascade plostf; then
    failed_push plostf refused
    rc=$?
    got=$(remote_head)
    if [ "$rc" -eq 68 ] && [ "$got" = "$CASCADE_HEAD" ]; then pass "plostf: the first try is refused, so there is a second"
    else fail "plostf: a refused push exited $rc and the directive's read printed [$got]"; fi
    lost_answer plostf
    git -C "$REPO" config remote.origin.uploadpack false
    # The directive has the run tick once more before it gives up.
    for n in first second; do
        tick execute-plostf --no-cleanup
        if grep -q "^unpushed: .*(origin couldn't be asked whether it has this)" <<<"$(check_lines)"; then
            pass "plostf: on the $n tick the line says the remote couldn't be asked"
        else
            fail "plostf: with a remote that can't be asked: at $(state_of plostf): $(head -c 600 "$CASE/next.json")"
        fi
    done
    tick execute-plostf --with-data "{\"closing_status\":\"blocked\",\"closing_detail\":\"$UNCONFIRMED\"}" --no-cleanup
fi
expect_terminal plostf done_blocked outcome=error step=execute:closing "pr=$COORD_URL"
got=$(k context get execute-plostf failure_reason 2>/dev/null)
if [ -n "$UNCONFIRMED" ] && [ "$got" = "closing_check blocked: $UNCONFIRMED" ]; then
    pass "plostf: the reason says the push worked, not that it failed"
else
    fail "plostf: failure_reason [$got]"
fi

# --- a render refusal, and a body that couldn't be posted -------------------------

ct_case render-refused
fixture refused two-repo
ct_pr acme/repo-a 11 impl/refused-pr-repo-a-default
ct_pr acme/repo-b 21 impl/refused-pr-repo-b-default
CT_VIS_B=private
ct_write_db
CT_VIS_B=public
if open_run refused false; then
    record refused ct_record_node pr-repo-a-default acme/repo-a 11
    record refused ct_record_node pr-repo-b-default acme/repo-b 21
    finish refused "done:ready-awaiting-merge"
fi
expect_terminal refused done_blocked outcome=error step=execute:visibility body=refused:execute:visibility
body_posts refused 0

ct_case body-stale
fixture bstale
ct_pr "$CT_REPO" 11 "impl/bstale-$CT_CORE" 'state="MERGED"'
ct_pr "$CT_REPO" 12 "impl/bstale-$CT_CLI" 'state="MERGED"'
ct_write_db
if open_run bstale true; then
    record bstale ct_record_node "$CT_CORE" "$CT_REPO" 11
    record bstale ct_record_node "$CT_CLI" "$CT_REPO" 12
    record bstale ct_record_cascade pushed "$CT_HEAD"
    (cd "$REPO" && git rm -q "docs/plans/PLAN-bstale.md" && git commit -q -m "chore: cascade")
    # The render before evaluate-coordination couldn't post, and recorded it.
    printf '%s' "coordination:body-stale" | k context add execute-bstale merge_attempts
    finish bstale "done:ready-awaiting-merge"
fi
expect_terminal bstale ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-refused:body-stale \
    "pr=$COORD_URL" waiting=+

# --- done_error -------------------------------------------------------------------

ct_case setup-blocked
fixture blocked
ct_write_db
# $KOTO_LEGACY_ENV_ARG: #483.
k init execute-blocked $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC=docs/plans/PLAN-blocked.md --var PLAN_SLUG=blocked \
    --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var MERGE=false >"$CASE/init.out" 2>&1 \
    || fail "koto init execute-blocked: $(cat "$CASE/init.out")"
k next execute-blocked --with-data '{"setup_status":"blocked","detail":"probe"}' --no-cleanup >"$CASE/next.json" 2>&1
expect_terminal blocked done_error outcome=error step=execute:coord_setup
body_posts blocked 0

# A typed setup stop ends at done_error with its code as the literal reason.
ct_case setup-stop
fixture stop
ct_write_db
# $KOTO_LEGACY_ENV_ARG: #483.
k init execute-stop $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC=docs/plans/PLAN-stop.md --var PLAN_SLUG=stop \
    --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var MERGE=false >"$CASE/init.out" 2>&1 \
    || fail "koto init execute-stop: $(cat "$CASE/init.out")"
k next execute-stop --with-data '{"setup_status":"store-mismatch","detail":"probe"}' --no-cleanup >"$CASE/next.json" 2>&1
expect_terminal stop done_error outcome=error step=execute:coord_setup reason=store-mismatch
body_posts stop 0
OUT=$(k status execute-stop | bash "$SCRIPT_DIR/print-exit.sh")
grep -qx 'reason=store-mismatch' <<<"$OUT" && pass "print-exit.sh renders the setup stop's reason" \
    || fail "the setup stop's exit lines: [$OUT]"

# --- follow-ups -------------------------------------------------------------------
#
# A --follow-up on a new run names no recorded node PR: setup stops
# follow-up-node, seals nothing, and the run ends at done_error naming it.
ct_case fu-stop
fixture fustop
# No follow-up PR in the model: the stop comes before any read of it.
ct_write_db
# FOLLOW_UP carries `<node> <url>`, as execute-open.sh builds it from
# --follow-up <node>=<url> (koto's own value allowlist has no `=`), and the
# directive hands it to setup verbatim.
FU_VAL="$CT_CORE https://github.com/acme/repo-a/pull/21"
# $KOTO_LEGACY_ENV_ARG: #483.
k init execute-fustop $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC=docs/plans/PLAN-fustop.md --var PLAN_SLUG=fustop \
    --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var MERGE=false --var FOLLOW_UP="$FU_VAL" >"$CASE/init.out" 2>&1 \
    || fail "koto init execute-fustop: $(cat "$CASE/init.out")"
FU_SETUP=$(cd "$REPO" && bash "$SCRIPT_DIR/record-coord-setup.sh" --session execute-fustop --plan docs/plans/PLAN-fustop.md \
    --follow-up "$FU_VAL" 2>"$CASE/setup.err"); FU_RC=$?
if [ "$FU_RC" -eq 71 ] && [ "$FU_SETUP" = stop=follow-up-node ]; then
    pass "a --follow-up on a new run stops setup follow-up-node"
    k next execute-fustop --with-data '{"setup_status":"follow-up-node","detail":"probe"}' --no-cleanup >"$CASE/next.json" 2>&1
else
    fail "fu-stop setup: exit $FU_RC, out [$FU_SETUP]; $(cat "$CASE/setup.err")"
fi
expect_terminal fustop done_error outcome=error step=execute:coord_setup reason=follow-up-node
body_posts fustop 0
if k context exists execute-fustop run/setup >/dev/null 2>&1; then
    fail "fu-stop: setup sealed run/setup"
else
    pass "fu-stop: no run/setup was sealed"
fi

# fu_run <slug> <merge> <follow-up key=json ...> -- both nodes recorded and
# MERGED, and follow-up #21 recorded against core, reaching the model (like
# the node PRs) only after setup sealed the record.
fu_run() {
    local slug="$1" merge="$2"
    shift 2
    fixture "$slug"
    ct_pr "$CT_REPO" 11 "impl/$slug-$CT_CORE" 'state="MERGED"'
    ct_pr "$CT_REPO" 12 "impl/$slug-$CT_CLI" 'state="MERGED"'
    ct_follow_up_pr "$CT_REPO" 21 "$@"
    ct_write_db
    if open_run "$slug" "$merge"; then
        record "$slug" ct_record_node "$CT_CORE" "$CT_REPO" 11
        record "$slug" ct_record_node "$CT_CLI" "$CT_REPO" 12
        record "$slug" ct_record_follow_up "$CT_CORE" "$CT_REPO" 21
        finish "$slug" "done:ready-awaiting-merge"
    fi
}
FU21_URL="https://github.com/acme/repo-a/pull/21"

# A follow-up closed unmerged holds the coordination PR, and the run ends
# ready naming it.
ct_case fu-closed
fu_run fuclosed true 'state="CLOSED"'
expect_terminal fuclosed ready_awaiting_merge outcome=ready-awaiting-merge "reason=follow-up-closed:$FU21_URL"
case "$(payload fuclosed waiting)" in
    *"$FU21_URL:human"*) pass "fu-closed: the closed follow-up waits on a human" ;;
    *) fail "fu-closed: waiting [$(payload fuclosed waiting)]" ;;
esac
if ct_calls | grep -q '^pr merge'; then fail "fu-closed: a merge was called"; else pass "fu-closed: no merge while the follow-up is closed"; fi

# An open one, without --merge, waits on the merge being asked for.
ct_case fu-open
fu_run fuopen false
expect_terminal fuopen ready_awaiting_merge outcome=ready-awaiting-merge reason=merge-not-requested
case "$(payload fuopen waiting)" in
    *"$FU21_URL:human"*) pass "fu-open: the open follow-up is among the waiting PRs" ;;
    *) fail "fu-open: waiting [$(payload fuopen waiting)]" ;;
esac

# --- overrides are refused --------------------------------------------------------

ct_case overrides
fixture ovr
ct_write_db
if open_run ovr true; then
    # Hold the run at coord_verdict: with home_repo gone the record script
    # exits 64, which stops the tick at the state.
    k context remove execute-ovr home_repo >/dev/null 2>&1
    finish ovr "done:merged"
fi
if [ "$(state_of ovr)" = coord_verdict ]; then
    for g in verdict_merged verdict_ready verdict_paused verdict_dirty verdict_error; do
        k overrides record execute-ovr --gate "$g" --rationale probe >/dev/null 2>"$CASE/ov.err"; r1=$?
        k overrides record execute-ovr --gate "$g" --rationale probe --with-data '{"matches":true}' >/dev/null 2>&1; r2=$?
        if [ "$r1" -ne 0 ] && [ "$r2" -ne 0 ]; then
            pass "an override on coord_verdict's $g is refused, with and without --with-data"
        else
            fail "an override on $g was accepted (rc $r1 / $r2)"
        fi
    done
    k next execute-ovr --no-cleanup >/dev/null 2>&1
    [ "$(state_of ovr)" = coord_verdict ] && pass "after the refused overrides the run is still at coord_verdict" \
        || fail "the run moved to $(state_of ovr)"
else
    fail "could not hold a run at coord_verdict (at $(state_of ovr))"
fi

# Hold a run at coord_merge_confirm: held first at coord_verdict (home_repo
# gone, so the verdict's record script exits 64), then walked along the
# declared edge into closing_check. The checkout is closed (finish), so a tick
# goes on to run_brief; with the brief written there (write_brief) the next one
# reaches coord_merge_confirm, whose confirm read exits 64 for the same reason
# and stops the tick there.
#
# The walk takes the edge through its real input. verdict_merged is
# overridable: false, and from koto 0.14 (koto#257) a directed hop across it is
# refused unless the gate's current result satisfies the edge, so the verdict
# the record script would have written, `merged`, goes into coord_verdict
# first. A plain tick can't stand in for the hop: it re-runs the record script,
# which clears the key before failing on the missing home_repo. Past
# coord_verdict a plain tick is enough.
ct_case confirm-overrides
fixture cov2
CT_COORD_STATE=MERGED
ct_write_db
if open_run cov2 true; then
    k context remove execute-cov2 home_repo >/dev/null 2>&1
    finish cov2 "done:merged"
    printf 'merged' | k context add execute-cov2 coord_verdict >/dev/null 2>&1
    k next execute-cov2 --to closing_check --rationale probe --no-cleanup >"$CASE/next.json" 2>&1
    k next execute-cov2 --no-cleanup >>"$CASE/next.json" 2>&1
    write_brief execute-cov2 --no-cleanup
fi
if [ "$(state_of cov2)" = coord_merge_confirm ]; then
    k overrides record execute-cov2 --gate confirmed_merged --rationale probe >/dev/null 2>&1; r1=$?
    k overrides record execute-cov2 --gate confirmed_merged --rationale probe --with-data '{"matches":true}' >/dev/null 2>&1; r2=$?
    if [ "$r1" -ne 0 ] && [ "$r2" -ne 0 ]; then
        pass "an override on coord_merge_confirm's confirmed_merged is refused, with and without --with-data"
    else
        fail "an override on confirmed_merged was accepted (rc $r1 / $r2)"
    fi
    tick execute-cov2 --with-data '{"confirm_status":"unreadable"}' --no-cleanup
    if [ "$(state_of cov2)" = ready_awaiting_merge ] && [ "$(payload cov2 reason)" = merge-not-observed ]; then
        pass "with the confirm read unreadable the run ends ready-awaiting-merge (merge-not-observed), never merged"
    else
        fail "after the refused overrides: at $(state_of cov2), reason [$(payload cov2 reason)]"
    fi
else
    fail "could not hold a run at coord_merge_confirm (at $(state_of cov2)): $(head -c 600 "$CASE/next.json")"
fi

# --- retention ----------------------------------------------------------------------

ct_case retention
fixture keep
CT_COORD_STATE=MERGED
ct_write_db
open_run keep true && finish keep "done:merged"
if [ "$(k context get execute-keep repos 2>/dev/null)" = acme/repo-a ]; then
    pass "a terminal reached with --no-cleanup keeps the session's context"
else
    fail "the --no-cleanup terminal lost its context"
fi
fixture drop
open_run drop true && finish drop "done:merged" --bare
if k context get execute-drop repos >/dev/null 2>&1; then
    fail "a terminal reached without --no-cleanup kept its context -- the control did not fire"
else
    pass "a terminal reached without --no-cleanup loses its context (control)"
fi

# --- the record across a pause --------------------------------------------------------
#
# A run paused at paused_awaiting_merges, re-invoked through execute-open.sh:
# koto replaces the finished session, and the opener carries its run/ keys
# into the replacement. A second run's carry is made to fail after the
# replacement (a koto wrapper refusing every `context add` of a run/ key), and
# the next open carries it from the snapshot the first one kept.

# shellcheck source=run-record-lib.sh
. "$SCRIPT_DIR/run-record-lib.sh"
REAL_KOTO=$(command -v koto)
STATE_ROOT="$CT_WORK/state"
# opener <slug> [bin dir] -- execute-open.sh in the case's checkout, with the
# PLAN as its one token. Sets OUT and RC.
opener() {
    local d
    d=$(cd "$REPO" && bash "$REPO_ROOT/scripts/koto-open.sh" --alloc-dir) || { OUT=""; RC=99; return; }
    jq -nc --arg p "docs/plans/PLAN-$1.md" '[$p]' > "$d/tokens.json"
    OUT=$(cd "$REPO" && env PATH="${2:+$2:}$PATH" CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT_VAR" SHIRABE_STATE_DIR="$STATE_ROOT" \
        bash "$SCRIPT_DIR/execute-open.sh" "$d/tokens.json" 2>"$CASE/open.err")
    RC=$?
}
record_of() { (cd "$REPO" && rr_record "execute-$1" 2>/dev/null); }
# paused_run <slug> -- a run whose core node is recorded and awaiting a human,
# ended at paused_awaiting_merges with a merge attempt recorded.
paused_run() {
    ct_pr "$CT_REPO" 11 "impl/$1-$CT_CORE"
    ct_write_db
    open_run "$1" false || return 1
    record "$1" ct_record_node "$CT_CORE" "$CT_REPO" 11
    printf '%s' "$CT_CORE:merge-not-observed" | k context add "execute-$1" merge_attempts >/dev/null 2>&1
    finish "$1" "pause"
    [ "$(state_of "$1")" = paused_awaiting_merges ]
}

ct_case carry
fixture pcarry
if paused_run pcarry; then
    BEFORE=$(record_of pcarry)
    opener pcarry
    AFTER=$(record_of pcarry)
    if [ "$RC" -eq 0 ] && grep -qx 'opened=replaced' <<<"$OUT" && grep -qx 'carried=2' <<<"$OUT" \
        && [ "$(state_of pcarry)" = coord_setup ]; then
        pass "a paused run re-invoked: replaced, and its two run/ keys carried (carried=2)"
    else
        fail "carry: exit $RC, out [$OUT], state $(state_of pcarry); $(cat "$CASE/open.err")"
    fi
    if [ -n "$BEFORE" ] && [ "$BEFORE" != "{}" ] && [ "$AFTER" = "$BEFORE" ]; then
        pass "every run/ key in the replacement is byte-equal to the paused session's"
    else
        fail "the carried record differs: before [$BEFORE], after [$AFTER]"
    fi
    if k context exists execute-pcarry merge_attempts >/dev/null 2>&1; then
        fail "the replacement still holds merge_attempts"
    else
        pass "the replacement's merge attempts are empty"
    fi
    [ ! -e "$STATE_ROOT/execute-carry/execute-pcarry" ] && pass "the snapshot is removed once the carry succeeds" \
        || fail "the snapshot was left behind after a successful carry"
    if grep -q 'execute-carry' <<<"$OUT"; then fail "a report line names the snapshot's path"; else pass "no report line names a local path"; fi
else
    fail "could not end a run at paused_awaiting_merges (at $(state_of pcarry)): $(head -c 600 "$CASE/next.json")"
fi

ct_case carry-crash
fixture pcrash
if paused_run pcrash; then
    BEFORE=$(record_of pcrash)
    CRASH_BIN="$CASE/crash-bin"
    mkdir -p "$CRASH_BIN"
    cat > "$CRASH_BIN/koto" <<STUB
#!/usr/bin/env bash
case "\$1 \$2 \$4" in "context add run/"*) exit 1 ;; esac
exec "$REAL_KOTO" "\$@"
STUB
    chmod +x "$CRASH_BIN/koto"
    opener pcrash "$CRASH_BIN"
    if [ "$RC" -eq 70 ] && grep -qx 'opened=replaced' <<<"$OUT" && grep -qx 'carry=pending' <<<"$OUT" \
        && grep -qx 'failed=carry' <<<"$OUT" && [ -f "$STATE_ROOT/execute-carry/execute-pcrash/record.json" ] \
        && ! k context exists execute-pcrash run/setup >/dev/null 2>&1; then
        pass "a carry that fails after the replacement: failed=carry, exit 70, the snapshot kept, no run/setup"
    else
        fail "crash: exit $RC, out [$OUT], snapshot $(ls "$STATE_ROOT/execute-carry" 2>&1); $(cat "$CASE/open.err")"
    fi
    opener pcrash
    if [ "$RC" -eq 0 ] && grep -qx 'carried=2' <<<"$OUT" && [ "$(record_of pcrash)" = "$BEFORE" ] \
        && [ ! -e "$STATE_ROOT/execute-carry/execute-pcrash" ]; then
        pass "the next open carries the record from the kept snapshot and removes it"
    else
        fail "after the crash: exit $RC, out [$OUT], record [$(record_of pcrash)]; $(cat "$CASE/open.err")"
    fi
else
    fail "could not end a run at paused_awaiting_merges (at $(state_of pcrash)): $(head -c 600 "$CASE/next.json")"
fi

# The same pause, with the cascade having deleted the PLAN before the
# re-invocation: the opener reads the mode from the record, and setup reads
# repos from run/setup.
ct_case carry-plan-gone
fixture pgone
if paused_run pgone; then
    BEFORE=$(record_of pgone)
    (cd "$REPO" && git rm -q "docs/plans/PLAN-pgone.md" && git commit -q -m "chore: cascade")
    opener pgone
    if [ "$RC" -eq 0 ] && grep -qx 'opened=replaced' <<<"$OUT" && grep -qx 'carried=2' <<<"$OUT" \
        && [ "$(state_of pgone)" = coord_setup ] && [ "$(record_of pgone)" = "$BEFORE" ]; then
        pass "a paused run whose PLAN is gone re-invokes on the coordinated template, its record carried"
    else
        fail "plan gone: exit $RC, out [$OUT], state $(state_of pgone); $(cat "$CASE/open.err")"
    fi
    SOUT=$(cd "$REPO" && bash "$SCRIPT_DIR/record-coord-setup.sh" --session execute-pgone --plan docs/plans/PLAN-pgone.md 2>"$CASE/setup.err")
    SRC=$?
    k next execute-pgone --no-cleanup >/dev/null 2>&1
    if [ "$SRC" -eq 0 ] && grep -qx record=existing <<<"$SOUT" && grep -qx repos=acme/repo-a <<<"$SOUT" \
        && [ "$(state_of pgone)" = coord_loop ]; then
        pass "setup over the carried record with the PLAN gone reads repos from run/setup and reaches coord_loop"
    else
        fail "setup with the PLAN gone: exit $SRC, out [$SOUT], state $(state_of pgone); $(cat "$CASE/setup.err")"
    fi
else
    fail "could not end a run at paused_awaiting_merges (at $(state_of pgone)): $(head -c 600 "$CASE/next.json")"
fi

# --- recovery ----------------------------------------------------------------------------
#
# A session with no record. open_recovering inits the session, runs setup with
# and ticks; setup's own stdout is kept in
# $CASE/setup.out and its exit in SETUP_RC.
open_recovering() { # open_recovering <slug> <merge> [extra init args]
    local s="execute-$1"
    shift
    local merge="$1"
    shift
    # $KOTO_LEGACY_ENV_ARG: #483.
    k init "$s" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC="docs/plans/PLAN-$CT_SLUG.md" --var PLAN_SLUG="$CT_SLUG" \
        --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var MERGE="$merge" "$@" >"$CASE/init.out" 2>&1 \
        || { fail "koto init $s: $(cat "$CASE/init.out")"; return 1; }
    (cd "$REPO" && bash "$SCRIPT_DIR/record-coord-setup.sh" --session "$s" --plan "docs/plans/PLAN-$CT_SLUG.md" \
        ${STORE_FLAG:+--store "$STORE_FLAG"} >"$CASE/setup.out" 2>"$CASE/setup.err")
    SETUP_RC=$?
    return 0
}

# On session, a start with no record beside an owned PR on a PLAN node's
# branch is a run that started elsewhere: setup stops session-absent and the
# run ends at done_error naming it, with no body edit.
ct_case session-absent
fixture sabs
ct_pr "$CT_REPO" 11 "impl/sabs-$CT_CORE"
ct_write_db
STORE_FLAG=session open_recovering sabs false --var STORE=session
if [ "$SETUP_RC" -eq 71 ] && [ "$(cat "$CASE/setup.out")" = stop=session-absent ]; then
    k next execute-sabs --with-data '{"setup_status":"session-absent","detail":"probe"}' --no-cleanup >"$CASE/next.json" 2>&1
else
    fail "session-absent: setup exit $SETUP_RC, out [$(cat "$CASE/setup.out")]; $(cat "$CASE/setup.err")"
fi
expect_terminal sabs done_error outcome=error step=execute:coord_setup reason=session-absent
if ct_calls | grep -q '^pr edit '; then fail "session-absent: a body was edited"; else pass "session-absent: no gh pr edit"; fi

# On github, a start with no record beside an owned PR on a PLAN node's branch
# is a run that started and left nothing here to rebuild it from: no body is
# read, setup stops recovery-unproven with a next= line, writes nothing, and
# the run ends at done_error naming it.
ct_case recovery-unproven
fixture unpr
ct_pr "$CT_REPO" 11 "impl/unpr-$CT_CORE"
ct_write_db
open_recovering unpr false
if [ "$SETUP_RC" -eq 71 ] && grep -qx stop=recovery-unproven "$CASE/setup.out" && grep -q '^next=' "$CASE/setup.out"; then
    pass "an owned node PR with no record stops setup recovery-unproven, with a next= line"
    k next execute-unpr --with-data '{"setup_status":"recovery-unproven","detail":"probe"}' --no-cleanup >"$CASE/next.json" 2>&1
else
    fail "recovery-unproven: setup exit $SETUP_RC, out [$(cat "$CASE/setup.out")]; $(cat "$CASE/setup.err")"
fi
expect_terminal unpr done_error outcome=error step=execute:coord_setup reason=recovery-unproven
body_posts unpr 0
if ct_calls | grep -Eq '^(pr (edit|comment|merge|ready|create|close)|issue |api .*comments)'; then
    fail "recovery-unproven: a write reached GitHub: $(ct_calls | grep -E '^(pr (edit|comment|merge|ready|create|close)|issue |api .*comments)')"
else
    pass "recovery-unproven: no body post, comment, or merge"
fi
if k context exists execute-unpr run/setup >/dev/null 2>&1; then
    fail "recovery-unproven: setup sealed run/setup"
else
    pass "recovery-unproven: no run/setup was sealed"
fi

# --- --koto-leg -----------------------------------------------------------------------

ct_case leg
fixture leg
ct_pr "$CT_REPO" 11 "impl/leg-$CT_CORE"
ct_write_db
REQ=$(k request create --with-data '{"legs":[{"name":"execute","role":"execute","template":["execute.md","execute-coordinated.md"],"inputs":{}}]}' \
    --requested-by coord-engine-test --coordinator-of-record coord-engine-test 2>/dev/null \
    | jq -r 'if type == "object" then (.id // .request_id // .request // "") else . end' 2>/dev/null)
if [ -z "$REQ" ] || [ "$REQ" = null ]; then
    fail "koto request create printed no request id"
else
    if open_run leg false --koto-leg "$REQ:execute"; then
        record leg ct_record_node "$CT_CORE" "$CT_REPO" 11
        finish leg "pause"
    fi
    # The leg holds a result only once the run reached its terminal, so a run
    # that stopped short is reported as that, not as an empty payload.
    if [ "$(state_of leg)" != paused_awaiting_merges ]; then
        fail "the leg's run stopped at $(state_of leg), not paused_awaiting_merges, so nothing reached the leg: $(head -c 600 "$CASE/next.json")"
    else
        LEG=$(k request get "$REQ" 2>/dev/null | jq -c '[.. | objects | select(has("name") and .name == "execute")][0] // {}')
        P=$(printf '%s' "$LEG" | jq -c '[.. | objects | select(has("outcome") and has("repos"))][0] // {}')
        if [ "$(printf '%s' "$P" | jq -r '.outcome')" = paused-awaiting-merges ] \
            && [ -n "$(printf '%s' "$P" | jq -r '.pr // ""')" ] && [ -n "$(printf '%s' "$P" | jq -r '.repos // ""')" ] \
            && [ -n "$(printf '%s' "$P" | jq -r '.resume // ""')" ] && [ -n "$(printf '%s' "$P" | jq -r '.waiting // ""')" ]; then
            pass "the execute leg's promoted payload carries outcome, pr, repos, resume, and waiting"
        else
            fail "the leg's payload: $P; leg: $(head -c 800 <<<"$LEG")"
        fi
        if grep -q '"execute-coordinated.md"' <<<"$LEG" && grep -q '"promoted"' <<<"$LEG"; then
            pass "the leg was promoted from a session built from execute-coordinated.md"
        else
            fail "the leg's template or source: $(head -c 800 <<<"$LEG")"
        fi
    fi
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
