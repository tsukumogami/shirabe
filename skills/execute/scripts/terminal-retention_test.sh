#!/usr/bin/env bash
# terminal-retention_test.sh -- the orchestrator's terminal tick keeps its record
# Part of the execute skill
#
# koto disposes of a session on the tick that reaches a success terminal, and
# every context key the session holds goes with it. `/execute` ends at
# `paused_for_review` when an interactive run hands a DRAFT PR back for review,
# and at `merged`, `ready_awaiting_merge` or `done` otherwise; each loses its
# context without `koto next --no-cleanup` (#360). The pause is the worst loss
# -- it is solicited, and what dies with it is what a resume reads. From koto
# 0.14.0 on, `done_blocked` is a failure terminal koto keeps either way, so its
# cases assert the record survives with and without the flag. The suite assumes
# a koto at shirabe's minimum (scripts/assert-koto-floor.sh).
#
# `/execute` passes the flag on every tick, as every shirabe skill does. Case
# groups, in execution order -- deliberately not numbered, because a numbered
# map goes stale the first time a case is inserted and then misdirects the
# reader it was written for:
#
#   engine-free, so they also run on the bash 3.2 floor where koto is absent:
#     SKILL.md and the template frontmatter both state the rule
#     every koto next command line in the template carries the flag
#     every fenced koto next in the files the orchestrator can be sent to,
#       /work-on's phase files included, carries it, and every citation on
#       the way resolves
#     escalate still has the shape that chains
#
#   engine-backed, against the SHIPPED execute.md (or, in a checkout whose path
#   koto's --var allowlist refuses, a copy with that path written in):
#     the blocked terminal keeps its context, with the flag and without it
#     the PAUSE terminal keeps its context, and a control
#     retention does not block the resume it exists to protect: a plain init
#       is refused, and koto-open.sh --replace-terminal replaces the session
#     each terminal's result payload (outcome, step, reason), walked along
#       declared edges to merged, ready_awaiting_merge, the DIRTY done_blocked,
#       a verdict-error done_blocked, and paused_for_review, each with a
#       no-flag control
#     the merge step on the engine: a PR still OPEN after the merge call ends
#       merge-not-observed; a run resumed at merge_attempt without --merge ends
#       merge-not-requested with no pr merge; overrides on merge_route's and
#       merge_confirm's gates are refused and the run doesn't reach merged
#     the chain itself, driven in both directions on a minimal template
#
#   The engine-backed cases drive the real verdict scripts: a `gh` stub on PATH
#   serves the PR, its checks, and its base's rules, and koto hands that PATH to
#   the actions it runs.
#
# The pause cases walk the declared edges with `koto next --to`, because reaching
# pr_finalization by evidence alone would mean satisfying the children-complete
# gate with real children -- a great deal of machinery to assert something about
# the tick that LEAVES the state, not about how it was entered. Every hop is a
# declared transition; koto refuses an undeclared one, so the walk cannot drift
# from the template's own graph without failing.
#
# Usage: terminal-retention_test.sh
#
# Exit codes:
#   0 -- all cases pass, or koto is absent and the run skipped
#   1 -- one or more cases failed
#
# A missing koto exits 0 with a loud SKIP, matching settled-branch-record_test.sh:
# the skill gate's Linux legs (check-skill-gate.yml) install koto through the project
# tool manifest so the assertions genuinely run, and the macOS leg is the bash
# 3.2 floor check, where failing on absence would red the leg for a reason that
# has nothing to do with what it checks.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-view.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
SKILLS_DIR=$(cd "$SKILL_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/execute.md"
SKILL_MD="$SKILL_DIR/SKILL.md"

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo -e "${RED}FAIL${NC}: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }

REPO_ROOT=$(cd "$SKILLS_DIR/.." && pwd)

# Every `koto next` inside a fenced code block, at any indentation and inside
# `$(...)`, excluding shell-comment lines. Prints "line: text". This is the one
# definition of "a tick" in this suite; both the template count and the
# orchestrator walk use it, so they cannot disagree about what they are counting.
fenced_ticks() {
    awk '
        /^[[:space:]]*```/ { inblk = !inblk; next }
        inblk && /koto next / {
            t = $0; sub(/^[[:space:]]+/, "", t)
            if (t ~ /^#/) next
            printf "%d: %s\n", NR, $0
        }' "$1"
}
raw_cites() { grep -oE '(skills|references)/[A-Za-z0-9_/.-]*\.md' "$1" 2>/dev/null | sort -u; }
resolve() { # $1 citation, $2 citing file (repo-relative) -> repo-relative path, or nothing
    [ -f "$REPO_ROOT/$1" ] && { echo "$1"; return; }
    case "$2" in
        skills/*) sd=$(printf '%s' "$2" | cut -d/ -f1-2)
                  [ -f "$REPO_ROOT/$sd/$1" ] && echo "$sd/$1" ;;
    esac
}

# --- the engine-free cases, which run before the koto skip -------------------

if grep -q -- '--no-cleanup' "$SKILL_MD"; then
    pass "SKILL.md states the terminal-tick retention rule"
else
    fail "SKILL.md must state that the orchestrator's koto next carries --no-cleanup"
fi

# execute.md's own note. A `koto next` added to this template must carry the
# flag, and the only thing that will tell a future editor so is the note. This is the template
# half of the issue's "say why the flag is there" criterion.
if grep -q '^# *Terminal-tick retention' "$TEMPLATE"; then
    pass "execute.md's frontmatter records why the flag rides every tick and what a new terminal-reaching tick must do"
else
    fail "execute.md has no frontmatter note explaining the retention rule to a template editor"
fi

# Every koto next command line in this template must carry the flag. An earlier
# version of this suite asserted the opposite for spawn_and_await's two ticks, on
# the false premise that a state declaring `accepts` cannot be chained through.
# Counted with the same shape-aware matcher as the walk below -- fenced, any
# indentation, inside $(...) -- not a column-0 grep, which would miss an indented
# tick and report a smaller denominator than the template really has.
TEMPLATE_TICKS=$(fenced_ticks "$TEMPLATE" | grep -c .)
TEMPLATE_TICKS_FLAGGED=$(fenced_ticks "$TEMPLATE" | grep -c -- '--no-cleanup')
if [ "$TEMPLATE_TICKS" -gt 0 ] && [ "$TEMPLATE_TICKS" -eq "$TEMPLATE_TICKS_FLAGGED" ]; then
    pass "every koto next command line in execute.md carries --no-cleanup ($TEMPLATE_TICKS of $TEMPLATE_TICKS)"
else
    fail "execute.md has $TEMPLATE_TICKS koto next command lines but only $TEMPLATE_TICKS_FLAGGED carry --no-cleanup. A tick keeps advancing while the next transition needs no evidence, so a tick that looks non-terminal can still chain into one."
fi

# The orchestrator's ticks are not all in execute.md. A state directive can send
# the agent to another file for the command to run, and that command is an
# orchestrator tick exactly as much as one written inline. Counting only
# execute.md's own lines is how phase-2.5's bare intent-changing tick -- which
# chains through escalate_upstream_drift into done_blocked -- went unflagged.
#
# What this scan covers, stated exactly so nothing relies on more:
#
#   the ticks  every `koto next` inside a fenced code block, at any indentation
#              and inside `$(...)`, excluding shell-comment lines. A tick written
#              only as inline code in prose is not treated as one.
#   the files  execute.md and skills/execute/SKILL.md, then every file reachable
#              from them by citation, transitively. Citations are resolved as
#              repo-rooted first, then relative to the citing skill.
#   bounded to the files /execute's orchestrator can be sent to: /execute's own
#              tree, repo-root references/, and /work-on's reference files,
#              phase files included. A /work-on child carries the flag on every
#              tick too, so a file both of them read needs it either way.
#              Other skills' trees are not entered: shared references cite them
#              as examples, not as commands the orchestrator runs.
#
# A citation that resolves to nothing is not followed, and is reported.

orchestrator_reachable() { # $1 candidate -> 0 if the walk may enter it
    case "$1" in
        references/*.md)                 return 0 ;;
        skills/execute/*)                return 0 ;;
        skills/work-on/references/*)     return 0 ;;
        *)                               return 1 ;;
    esac
}

WALK_QUEUE="skills/execute/koto-templates/execute.md skills/execute/SKILL.md"
WALK_SEEN=""
WALK_UNRESOLVED=""
while [ -n "$WALK_QUEUE" ]; do
    set -- $WALK_QUEUE; cur="$1"; shift; WALK_QUEUE="$*"
    case " $WALK_SEEN " in *" $cur "*) continue ;; esac
    WALK_SEEN="$WALK_SEEN $cur"
    for c in $(raw_cites "$REPO_ROOT/$cur"); do
        r=$(resolve "$c" "$cur")
        if [ -z "$r" ]; then WALK_UNRESOLVED="$WALK_UNRESOLVED
  $cur -> $c"; continue; fi
        orchestrator_reachable "$r" && WALK_QUEUE="$WALK_QUEUE $r"
    done
done

WALK_BARE=""
for f in $WALK_SEEN; do
    bare=$(fenced_ticks "$REPO_ROOT/$f" | grep -v -- '--no-cleanup')
    [ -n "$bare" ] && WALK_BARE="$WALK_BARE
$f:
$bare"
done
WALK_COUNT=$(echo $WALK_SEEN | wc -w | tr -d ' ')
if [ -z "$WALK_BARE" ]; then
    pass "every fenced koto next in the $WALK_COUNT files the orchestrator can be sent to carries --no-cleanup"
else
    fail "a file the orchestrator can be sent to carries a bare koto next -- a bare tick that chains into a terminal destroys its record:$WALK_BARE"
fi

# Sanity on the walk itself: it has to have reached the file whose miss started
# this, or a change to how citations are written has quietly shrunk it.
case " $WALK_SEEN " in
    *" skills/work-on/references/phases/phase-2.5-worktree-discipline.md "*)
        pass "the walk reaches phase-2.5, the /work-on file the orchestrator is sent to" ;;
    *)  fail "the walk no longer reaches phase-2.5 -- citation resolution changed and the scan has shrunk" ;;
esac
# An unresolved citation fails rather than being noted. A file the orchestrator
# is told to read that the walk cannot find is a file it cannot scan -- exactly
# the hole this whole scan exists to close. The case that proved it: execute.md
# cited /work-on's phase-6-pr.md by a path relative to /work-on, inherited when
# the orchestrator was lifted out of it, so the orchestrator was sent to a file
# nothing checked.
if [ -z "$WALK_UNRESOLVED" ]; then
    pass "every citation in the orchestrator's files resolves, so nothing it is sent to escapes the scan"
else
    fail "a file the orchestrator reads cites a path that resolves to no file, so the scan cannot see it (write it repo-rooted):$WALK_UNRESOLVED"
fi

# The mechanism behind that rule, pinned so nobody reinstates the carve-out on
# the reasoning that was wrong the first time: a state halts an auto-advance
# chain only if it declares at least one CONDITIONAL transition. Declaring
# `accepts` halts nothing, so a state can require evidence and still be chained
# straight through to a terminal. A condition that asks only for UNIT_ENDED
# halts nothing either, since koto answers it without evidence, so the block is
# read without it; the engine case at the end drives the shape with it in.
ESCALATE_BLOCK=$(unit_ended_view_source "$TEMPLATE" | sed -n '/^  escalate:/,/^  [a-z_]*:$/p')
if grep -q 'accepts:' <<<"$ESCALATE_BLOCK" \
   && grep -q 'target: done_blocked' <<<"$ESCALATE_BLOCK" \
   && ! grep -q 'when:' <<<"$ESCALATE_BLOCK"; then
    pass "escalate still declares accepts and reaches done_blocked unconditionally -- the shape that chains, which is why spawn_and_await's ticks are flagged"
else
    fail "escalate's shape changed. Re-derive whether spawn_and_await's ticks can still chain into a terminal before trusting the flag count above; do NOT conclude from 'it accepts evidence' that it cannot."
fi


skip_engine_cases() {
    echo
    echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ] || exit 1
    suite_skip "$1 -- the engine-backed cases did not run"
}

command -v koto >/dev/null 2>&1 || skip_engine_cases "koto not on PATH"
# koto's recorded command environment hides this harness's stand-in variables
# from the commands koto runs; the knob keeps the old environment where the
# koto accepts it (scripts/lib/koto-legacy-env.sh; temporary, #483).
. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
# shellcheck source=../../../scripts/lib/closing-testlib.sh
. "$REPO_ROOT/scripts/lib/closing-testlib.sh"
# jq skips rather than failing, matching koto. A runner with koto but no jq is
# an environment gap, not a defect in what this suite tests, and the Linux leg
# installs both so the cases genuinely run where it matters.
command -v jq >/dev/null 2>&1 || skip_engine_cases "jq not on PATH"

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/terminal-retention.XXXXXX") || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

# Keep every session this harness creates out of the developer's real ~/.koto.
# This suite retains sessions on purpose, so it would leave more behind than most.
export HOME="$WORKDIR/home"
mkdir -p "$HOME"

# The merge confirm read polls for up to 20 s by default; no case here needs to
# wait for a merge to land.
export MERGE_CONFIRM_WAIT_SECS=0
# The held pull request setting off: the login match decides ownership.
export SHIRABE_HELD_PR=off

# --- the fixture the sessions run in ------------------------------------------
#
# koto binds a session to the directory `koto init` ran in and runs every action
# there, so each session opens in a small fixture repository. Its origin names a
# GitHub repository (never fetched), which is what write_set_record, the
# template's initial state, reads to record the write set `o/r`.
FIXREPO="$WORKDIR/repo"
mkdir -p "$FIXREPO"
(
    cd "$FIXREPO" || exit 1
    git init -q -b main .
    git config user.email t@example.com
    git config user.name t
    git commit -q --allow-empty -m init
    git checkout -q -b impl/probe
    git remote add origin https://github.com/o/r.git
) >/dev/null 2>&1
k() { (cd "$FIXREPO" && koto "$@"); }
# k_agent: k as the agent, under a stand-in session id. From koto 0.37.0 a
# `koto next --to` past an unmet gate and a `koto overrides record` need a
# decider, and the guard clears the caller's id (shirabe#1733).
k_agent() { (cd "$FIXREPO" && env CLAUDE_CODE_SESSION_ID=terminal-retention-test-agent koto "$@"); }
# kept <session>: koto still holds the session. From koto 0.17.0 (koto#355)
# `koto status` also answers for a session koto removed at its terminal, with
# "removed": true and its final state and result, so an answer alone no longer
# means kept; before 0.17.0 a removed session's status fails, and both read as
# not kept here, as scripts/skill-session.sh reads them.
kept() { k status "$1" 2>/dev/null | jq -e '.removed != true' >/dev/null 2>&1; }

# --- the plugin root ------------------------------------------------------------
#
# koto validates a variable's value against ^[a-zA-Z0-9._/:@+ \-]*$, and a
# checkout under a directory whose name carries a character outside it (a
# quote, a `$`, a comma; a `+` before koto 0.14.1) fails that. The actions these cases
# run (the write set, the verdict, the confirm read) live in the plugin, so the
# plugin root has to be real: this checkout's path when it is clean, a symlink in
# the temp tree when that is clean, and otherwise -- a temp tree that is itself
# under such a directory -- a copy of the template with this checkout's path
# written where {{PLUGIN_ROOT}} stood, under a stand-in PLUGIN_ROOT. The copy is
# the one departure from "the shipped template", and the note says so.
KOTO_ALLOW='^[a-zA-Z0-9._/:@+ -]*$'
TPL="$TEMPLATE"
if [[ $REPO_ROOT =~ $KOTO_ALLOW ]]; then
    PLUGIN_ROOT_VAR="$REPO_ROOT"
else
    ln -s "$REPO_ROOT" "$WORKDIR/plugin"
    if [[ $WORKDIR/plugin =~ $KOTO_ALLOW ]]; then
        PLUGIN_ROOT_VAR="$WORKDIR/plugin"
    else
        mkdir -p "$WORKDIR/derived/skills/execute/koto-templates"
        ln -s "$REPO_ROOT/skills/work-on" "$WORKDIR/derived/skills/work-on"
        TPL="$WORKDIR/derived/skills/execute/koto-templates/execute.md"
        sed "s#{{PLUGIN_ROOT}}#$REPO_ROOT#g" "$TEMPLATE" > "$TPL"
        PLUGIN_ROOT_VAR=/koto-probe
        echo "  note: this checkout's path is outside koto's --var allowlist, so these cases run a"
        echo "        copy of execute.md with the path written in for {{PLUGIN_ROOT}}"
    fi
fi

# --- a gh stub, for the verdict and confirm reads -----------------------------
#
# Serves $GH_FIX/<key>.out / .rc, a numbered file (<key>.out.N, <key>.rc.N)
# answering the Nth call to a key, and logs every call. koto hands its PATH to
# the actions it runs, so the verdict scripts reach this stub, never GitHub.
mkdir -p "$WORKDIR/bin"
cat > "$WORKDIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >> "$fix/gh.log"
args="$*"
view="$fix/view.out"; [ -f "$fix/pr.json" ] && view="$fix/pr.json"
# The fixtures hold one pull request, o/r#7: a call that names no pull request,
# another one, another repository or another head is refused, never answered.
refuse() { echo "gh stub: refused, $1: $args" >&2; exit 1; }
is_pr() {
    case "$1 $args " in
        "https://github.com/o/r/pull/7 "*) ;;
        "7 "*" --repo "[oO]/[rR]" "*) ;;
        *) refuse "not pull request 7 of o/r" ;;
    esac
}
is_facts() {
    case " $args " in *" -f owner="[oO]" "*) ;; *) refuse "not owner o" ;; esac
    case " $args " in *" -f name="[rR]" "*) ;; *) refuse "not repository r" ;; esac
    case " $args " in *" -F pr=7 "*) ;; *) refuse "not pull request 7" ;; esac
}
is_head() { [ -n "$1" ] && [ "$1" = "$(jq -r .headRefOid "$view" 2>/dev/null)" ] || refuse "not the pull request's head"; }
key=unknown
case "$1 ${2:-}" in
    "pr view"|"pr checks"|"pr merge") is_pr "${3:-}" ;;
esac
case "$1 ${2:-}" in
    "api user") key=user ;;
    "pr list") key=list ;;
    "pr merge") key=merge ;;
    # `--json state --jq .state` is ci_monitor's owned_pr_merged gate, which
    # reads the PR's state while the run watches CI; a bare `--json state` is
    # the confirm read after the merge step. Two keys, because the two reads
    # answer at different moments in a run.
    "pr view")
        case " $* " in
            *" --json state --jq .state "*) key=state ;;
            *" --json state "*) key=confirm ;;
            *" --json headRefOid --jq "*) jq -r .headRefOid "$fix/view.out"; exit ;;
            *" --json url,headRefOid --jq "*) key=pr ;;
            *) key=view ;;
        esac ;;
    "pr checks") key=checks ;;
    "api "*)
        case "$2" in
            graphql) case "$*" in *" --include "*READY_FOR_REVIEW_EVENT*) is_facts; key=facts ;; esac ;;
            repos/[oO]/[rR]/rules/branches/main) key=rules ;;
            repos/[oO]/[rR]/pulls/7/files) key=files ;;
            repos/[oO]/[rR]/commits/*) is_head "${2##*/}"; key=commit ;;
            repos/[oO]/[rR]/branches/main) key=branch ;;
            repos/[oO]/[rR]) key=repo ;;
        esac ;;
esac
# checks-newest.sh's two reads of the pull request, from the view (or pr.json,
# where a case makes the view a value --jq already took): its URL and
# head, and that it was never a draft. No check here links to a run, so it
# reads no runs, and a call that asks for them is an unknown one.
case "$key" in
    pr) jq -r '["https://github.com/o/r/pull/7", .headRefOid] | @tsv' "$view"; exit ;;
    facts)
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        jq '{data: {repository: {pullRequest: {state, isDraft, updatedAt: "2020-01-01T00:00:00Z", timelineItems: {nodes: []},
            mergeable: (if .mergeStateStatus == "DIRTY" then "CONFLICTING" else "MERGEABLE" end)}}}}' "$view"
        exit ;;
esac
n=0; [ -f "$fix/$key.count" ] && n=$(cat "$fix/$key.count"); n=$((n + 1)); echo "$n" > "$fix/$key.count"
out="$fix/$key.out"; [ -f "$fix/$key.out.$n" ] && out="$fix/$key.out.$n"
rcf="$fix/$key.rc"; [ -f "$fix/$key.rc.$n" ] && rcf="$fix/$key.rc.$n"
[ -f "$out" ] || [ -f "$rcf" ] || { echo "gh stub: no fixture for [$key]" >&2; exit 1; }
[ -f "$out" ] && cat "$out"
rc=0; [ -f "$rcf" ] && rc=$(cat "$rcf")
exit "$rc"
STUB
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"

# The pull request's head is a commit the fixture has: ci_monitor's
# ci_fix_tests_judged reads that commit's history.
HEAD_SHA=$(git -C "$FIXREPO" rev-parse HEAD)
PR_URL="https://github.com/o/r/pull/7"

# gh_fixture <name> — a fresh fixture set for one session: an owned PR on
# impl/probe that is mergeable by squash at HEAD_SHA and still OPEN while the
# run watches CI, and a confirm read that reports MERGED. Cases edit the files
# they are about.
gh_fixture() {
    GH_FIX="$WORKDIR/gh/$1"
    export GH_FIX
    rm -rf "$GH_FIX"; mkdir -p "$GH_FIX"; : > "$GH_FIX/gh.log"
    echo '{"login":"octo"}' > "$GH_FIX/user.out"
    echo '{"default_branch":"main","allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true}' > "$GH_FIX/repo.out"
    jq -nc --arg url "$PR_URL" '[{number: 7, url: $url, state: "OPEN", isCrossRepository: false,
        author: {login: "octo"}, baseRefName: "main", headRefName: "impl/probe"}]' > "$GH_FIX/list.out"
    jq -nc --arg head "$HEAD_SHA" '{state: "OPEN", isDraft: false, mergeStateStatus: "CLEAN",
        reviewDecision: "", headRefOid: $head, baseRefName: "main", changedFiles: 1,
        title: "feat: a change", body: "What it does.",
        commits: [{oid: $head, committedDate: ((now - 600) | todate)}]}' > "$GH_FIX/view.out"
    echo '[{"name":"build","bucket":"pass"}]' > "$GH_FIX/checks.out"
    echo '{"name":"main","protected":false}' > "$GH_FIX/branch.out"
    echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' > "$GH_FIX/rules.out"
    echo '[{"filename":"src/main.go"}]' > "$GH_FIX/files.out"
    echo 'OPEN' > "$GH_FIX/state.out"
    echo '{"state":"MERGED"}' > "$GH_FIX/confirm.out"
}
gh_fixture default

# init_orchestrator <slug> [MERGE] [PAUSE_BEFORE_FINALIZE] — open execute-<slug> the way the session is
# named in production (the actions rebuild the name as execute-{{PLAN_SLUG}}),
# and take the first tick, which runs write_set_record and lands on
# orchestrator_setup. A session that did not get there fails the suite rather
# than letting later assertions prove nothing.
init_orchestrator() {
    local s="execute-$1" merge="${2:-false}" pause="${3:-false}" st
    # $KOTO_LEGACY_ENV_ARG: #483.
    k init "$s" $KOTO_LEGACY_ENV_ARG --template "$TPL" \
        --var PLAN_DOC="docs/plans/PLAN-$1.md" \
        --var PLAN_SLUG="$1" \
        --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" \
        --var PAUSE_BEFORE_FINALIZE="$pause" \
        --var MERGE="$merge" >/dev/null 2>&1
    if ! k status "$s" >/dev/null 2>&1; then
        echo "FAIL: koto init did not produce session '$s' -- the engine-backed cases cannot run" >&2
        # $KOTO_LEGACY_ENV_ARG: #483.
        k init "$s" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLAN_DOC="docs/plans/PLAN-$1.md" --var PLAN_SLUG="$1" \
            --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var PAUSE_BEFORE_FINALIZE=false --var MERGE="$merge" 2>&1 | tail -2 >&2
        exit 1
    fi
    printf 'the orchestrator record\n' | k context add "$s" summary.md >/dev/null 2>&1
    # The run identity execute-open.sh mints at the session's birth; the
    # scripts the template runs only read it.
    printf '00112233445566778899aabbccddeeff' | k context add "$s" run_id >/dev/null 2>&1
    # The fleet the session belongs to (fleet-id.sh): held-own.sh reads its
    # record, which is empty here, so the login match decides.
    printf '00112233445566778899aabbccddeeff' | k context add "$s" fleet_id >/dev/null 2>&1
    # The settled branch, as settled_branch_record would record it. The
    # owned-PR lookups on pr_finalization, plan_completion and ci_monitor are
    # non-overridable, so a directed hop out of those states runs them, and
    # they resolve the PR on this branch through the gh stub.
    printf 'impl/probe' | k context add "$s" settled_branch >/dev/null 2>&1
    k next "$s" --no-cleanup >/dev/null 2>&1
    st=$(k status "$s" 2>/dev/null | jq -r '.current_state // "gone"')
    if [ "$st" != "orchestrator_setup" ]; then
        echo "FAIL: the first tick of '$s' stopped at '$st', not orchestrator_setup -- write_set_record did not record the write set" >&2
        k next "$s" --no-cleanup 2>&1 | head -c 1500 >&2
        exit 1
    fi
}

# walk <session> <state>... — directed hops along declared edges, flag on each.
walk() {
    local s="$1" t
    shift
    for t in "$@"; do
        k_agent next "$s" --to "$t" --rationale "terminal-retention probe" --no-cleanup >/dev/null 2>&1
    done
}

state_of() { kept "$1" || { echo gone; return; }; k status "$1" 2>/dev/null | jq -r '.current_state // "gone"'; }

# --- the blocked terminal keeps its context ----------------------------------

init_orchestrator block-keep
k next execute-block-keep --with-data '{"status":"blocked","detail":"probe"}' --no-cleanup >/dev/null 2>&1
if [ "$(k context get execute-block-keep summary.md 2>/dev/null)" = "the orchestrator record" ]; then
    pass "an orchestrator run reaching done_blocked with the flag keeps its context"
else
    fail "an orchestrator run reaching done_blocked with the flag lost its context"
fi

# done_blocked is a failure terminal, which koto keeps without the flag. The
# control for a success terminal is the paused_for_review pair below.
init_orchestrator block-drop
k next execute-block-drop --with-data '{"status":"blocked","detail":"probe"}' >/dev/null 2>&1
if [ "$(k context get execute-block-drop summary.md 2>/dev/null)" = "the orchestrator record" ]; then
    pass "an orchestrator run reaching done_blocked without the flag keeps its context (a failure terminal is kept)"
else
    fail "an orchestrator run reaching done_blocked without the flag lost its context; koto should keep a failure terminal"
fi

# --- the pause terminal keeps its context ------------------------------------
#
# paused_for_review is a suspension, not a termination: the operator is expected
# to come back, and what a resume reads is exactly the context koto disposes of
# on arrival, because the state is still terminal: true. #360's written
# acceptance criteria cover only the blocked terminal; this is the widening, and
# it is measured here rather than inferred from koto's source.

# The declared edges from orchestrator_setup to the pause terminal. koto refuses
# a hop it cannot find in the template, so this list is checked against the real
# graph on every run -- if a future edit reroutes the pause path, the walk stops
# short and the assertions below fail rather than silently testing nothing.
PAUSE_PATH="settled_branch_record drift_facts worktree_sync worktree_discipline_check claim_check spawn_and_await pr_finalization paused_for_review"

walk_to_pause() {
    # $1 session name, $2 extra flag for every hop ("" or --no-cleanup)
    local target
    for target in $PAUSE_PATH; do
        if [ -n "$2" ]; then
            k_agent next "$1" --to "$target" --rationale "terminal-retention probe" "$2" >/dev/null 2>&1
        else
            k_agent next "$1" --to "$target" --rationale "terminal-retention probe" >/dev/null 2>&1
        fi
    done
}

init_orchestrator pause-keep
walk_to_pause execute-pause-keep --no-cleanup
PAUSE_STATE=$(state_of execute-pause-keep)
if [ "$PAUSE_STATE" != "paused_for_review" ]; then
    fail "the walk did not reach paused_for_review (stopped at '$PAUSE_STATE') -- the pause path in execute.md has changed and this case is no longer testing it"
elif [ "$(k context get execute-pause-keep summary.md 2>/dev/null)" = "the orchestrator record" ]; then
    pass "an orchestrator run reaching paused_for_review with the flag keeps its context"
else
    fail "an orchestrator run reaching paused_for_review with the flag lost its context"
fi

init_orchestrator pause-drop
walk_to_pause execute-pause-drop ""
if k context get execute-pause-drop summary.md >/dev/null 2>&1; then
    fail "an orchestrator run reaching paused_for_review without the flag kept its context -- the control did not fire"
else
    pass "an orchestrator run reaching paused_for_review without the flag loses its context (control)"
fi

# --- retention must not block the resume it exists to protect ----------------
#
# The pause terminal is retained so a resume can read its record. A retained
# session keeps its name, and a plain `koto init` refuses a name already in use,
# so /execute enters through koto-open.sh with --replace-terminal: a finished
# session is replaced, and its old result comes back for the caller to print.
# These pin the signal, the refusal a plain init would still hit, and the
# replacement.

if kept execute-pause-keep && [ "$(k status execute-pause-keep 2>/dev/null | jq -r '.is_terminal')" = "true" ]; then
    pass "the retained pause session reports is_terminal: true"
else
    fail "koto status no longer reports is_terminal: true for the retained pause session"
fi

if k init execute-pause-keep --template "$TPL" \
        --var PLAN_DOC=docs/plans/PLAN-pause-keep.md --var PLAN_SLUG=pause-keep \
        --var PLUGIN_ROOT="$PLUGIN_ROOT_VAR" --var PAUSE_BEFORE_FINALIZE=false >/dev/null 2>&1; then
    fail "a plain koto init accepted a name still held by the retained session -- re-check whether --replace-terminal is still needed"
else
    pass "a plain koto init refuses the retained session's name, which is why /execute enters with --replace-terminal"
fi

if [ "$(k context get execute-pause-keep summary.md 2>/dev/null)" = "the orchestrator record" ]; then
    pass "koto status and the refused init left the record intact"
else
    fail "inspecting the retained session destroyed or altered its record"
fi

ARGS_DIR="$WORKDIR/args"
mkdir -p "$ARGS_DIR"
jq -nc --arg root "$PLUGIN_ROOT_VAR" '[["PLAN_DOC","docs/plans/PLAN-pause-keep.md"],["PLAN_SLUG","pause-keep"],
    ["PLUGIN_ROOT",$root],["PAUSE_BEFORE_FINALIZE","false"],["MERGE","false"]]' > "$ARGS_DIR/vars.json"
OPEN_OUT=$(cd "$FIXREPO" && bash "$REPO_ROOT/scripts/koto-open.sh" execute-pause-keep "$TPL" "$ARGS_DIR/vars.json" \
    --attach-live --replace-terminal 2>/dev/null)
if grep -qx 'opened=replaced' <<<"$OPEN_OUT" \
    && grep -qx 'replaced_state=paused_for_review' <<<"$OPEN_OUT" \
    && [ "$(state_of execute-pause-keep)" = "write_set_record" ]; then
    pass "koto-open.sh --replace-terminal replaces the retained pause session and reports its old state"
else
    fail "--replace-terminal did not replace the retained session: [$OPEN_OUT], state [$(state_of execute-pause-keep)]"
fi

if grep -q -- '--replace-terminal' "$SKILL_MD" \
    && ! grep -n 'session cleanup' "$SKILL_MD" | grep -qi 'resume\|terminal\|clear\|recover'; then
    pass "SKILL.md's Resume enters with --replace-terminal, with no clean-up-before-init recovery"
else
    fail "SKILL.md's Resume must enter with --replace-terminal and must not clean a terminal before init"
fi

# --- each terminal's result payload -------------------------------------------
#
# Every edge into a terminal assigns `outcome` (and `step` or `reason` when the
# edge fixes it), and every terminal's result map reads those keys. These walk
# the declared edges -- directed hops up to the state that decides, then the
# real evidence or the real verdict -- and read the payload back. Each has a
# control without --no-cleanup on the deciding tick: the tick's own response
# still carries the result, and the session is gone, which is what the flag
# exists to prevent.

TO_CI="settled_branch_record drift_facts worktree_sync claim_check spawn_and_await pr_finalization plan_completion ci_monitor"

# A child that only holds context: the step whose counting gate passed at the
# fixture's HEAD, so ci_monitor's ci_fix_tests_judged lets failing_fixed
# route, as it does when no CI fix edited a test.
cat > "$WORKDIR/counted-child.md" <<'EOF'
---
name: counted-child
version: "1.0"
description: A child session that only holds context.
initial_state: idle
states:
  idle:
    terminal: true
---

## idle

Idle.
EOF

# at_ci_monitor <slug> [MERGE] — a session standing at ci_monitor with the
# settled branch and the expected head recorded, as the skipped states and the
# push would have left them, and one child whose counting gate recorded the
# fixture's HEAD as counted_head. A control case (no --no-cleanup on the
# deciding tick) removes the child first: koto keeps a parent that still has
# a child, which is not what the control is about.
at_ci_monitor() {
    init_orchestrator "$1" "${2:-false}"
    walk "execute-$1" $TO_CI
    printf 'impl/probe' | k context add "execute-$1" settled_branch >/dev/null 2>&1
    printf '%s' "$HEAD_SHA" | k context add "execute-$1" expected_head >/dev/null 2>&1
    k init "execute-$1.step-1" --template "$WORKDIR/counted-child.md" --parent "execute-$1" >/dev/null 2>&1
    (cd "$FIXREPO" && git rev-parse HEAD) | k context add "execute-$1.step-1" counted_head >/dev/null 2>&1
    (cd "$FIXREPO" && git rev-parse main) | k context add "execute-$1.step-1" impl_base >/dev/null 2>&1
    if [ "$(state_of "execute-$1")" != "ci_monitor" ]; then
        echo "FAIL: the walk to ci_monitor stopped at $(state_of "execute-$1")" >&2
        exit 1
    fi
    # The closing step holds an ending until the worktree is closed and the
    # run-end brief is written; a case about that step clears one of them.
    (cd "$FIXREPO" && closed_run "execute-$1") || fail "execute-$1: could not leave the run closed"
}

# after_brief <session> <flag|""> — a tick that stopped for the run-end brief
# gets it, and one more tick decides; sets RESP.
after_brief() {
    (cd "$FIXREPO" && brief_asked "$1") || return 0
    if [ -n "$2" ]; then RESP=$(k next "$1" "$2" 2>/dev/null); else RESP=$(k next "$1" 2>/dev/null); fi
}

# decide <session> <json> <flag|""> — the deciding tick; sets RESP.
decide() {
    if [ -n "$3" ]; then
        RESP=$(k next "$1" --with-data "$2" "$3" 2>/dev/null)
    else
        RESP=$(k next "$1" --with-data "$2" 2>/dev/null)
    fi
    after_brief "$1" "$3"
}

# decide_plain <session> <flag|""> — the deciding tick with nothing submitted,
# for an edge koto routes on its gates; sets RESP.
decide_plain() {
    if [ -n "$2" ]; then
        RESP=$(k next "$1" "$2" 2>/dev/null)
    else
        RESP=$(k next "$1" 2>/dev/null)
    fi
    after_brief "$1" "$2"
}

# expect_payload <label> <session> <final state> <outcome> <step> <reason>
# — with the flag: the retained session's `koto status` result.
expect_payload() {
    local label="$1" s="$2" st="$3" want="$4|$5|$6" got
    got=$(k status "$s" 2>/dev/null | jq -r '.result.payload | "\(.outcome)|\(.step)|\(.reason)"')
    if [ "$(state_of "$s")" = "$st" ] && [ "$got" = "$want" ]; then
        pass "$label: $st, payload outcome|step|reason = $want"
    else
        fail "$label: state [$(state_of "$s")], payload [$got], want $st with [$want]"
    fi
}

# expect_control <label> <session> <outcome> [failure] — without the flag: the
# response carries the result and the session is gone. With `failure` (the
# terminal is done_blocked) the session is kept instead, since a failure
# terminal is kept whatever the tick carried.
expect_control() {
    local s="$2" got
    got=$(printf '%s' "$RESP" | jq -r '.result.payload.outcome // "none"' 2>/dev/null)
    if [ "${4:-}" = failure ]; then
        if [ "$got" = "$3" ] && kept "$s"; then
            pass "$1 without the flag: the tick's response carries outcome=$3 and the failure terminal is kept"
        else
            fail "$1 without the flag: response outcome [$got], session still present: $(kept "$s" && echo yes || echo no), want outcome=$3 and the session kept"
        fi
        return
    fi
    if [ "$got" = "$3" ] && ! kept "$s"; then
        pass "$1 without the flag: the tick's response carries outcome=$3 and the session is gone (control)"
    else
        fail "$1 without the flag: response outcome [$got], session still present: $(kept "$s" && echo yes || echo no)"
    fi
}

# paused_for_review, by pr_finalization's pause edge. koto routes that edge on
# its gates and PAUSE_BEFORE_FINALIZE once the agent submits
# finalization_status: updated. The owned-PR lookup runs for real against the
# gh stub; the three output checks need a real PR body, a validator and an
# origin, so a recorded override passes each, as a person's override would,
# and the deciding tick submits `updated`.
pass_output_gates() {
    local g
    for g in owned_pr_body_conformant settled_commits settled_docs_visibility; do
        k_agent overrides record "$1" --gate "$g" --rationale "terminal-retention probe" >/dev/null 2>&1
    done
}
init_orchestrator payload-pause false true
walk execute-payload-pause settled_branch_record drift_facts worktree_sync claim_check spawn_and_await pr_finalization
pass_output_gates execute-payload-pause
decide execute-payload-pause '{"finalization_status":"updated"}' --no-cleanup
expect_payload "paused_for_review" execute-payload-pause paused_for_review paused-for-review "" ""
if [ "$(k status execute-payload-pause | jq -r .result.payload.resume)" = "/execute docs/plans/PLAN-payload-pause.md" ]; then
    pass "paused_for_review carries the resume command"
else
    fail "paused_for_review resume: [$(k status execute-payload-pause | jq -r .result.payload.resume)]"
fi
init_orchestrator payload-pause-ctl false true
walk execute-payload-pause-ctl settled_branch_record drift_facts worktree_sync claim_check spawn_and_await pr_finalization
pass_output_gates execute-payload-pause-ctl
decide execute-payload-pause-ctl '{"finalization_status":"updated"}' ""
expect_control "paused_for_review" execute-payload-pause-ctl paused-for-review

# The DIRTY route: ci_monitor -> escalate_dirty_merge_state -> done_blocked,
# routed by owned_merge_state_clean with no evidence. The stub answers the
# merge-state read with DIRTY.
gh_fixture dirty
jq -c '.mergeStateStatus = "DIRTY"' "$GH_FIX/view.out" > "$GH_FIX/pr.json"
echo DIRTY > "$GH_FIX/view.out"
at_ci_monitor payload-dirty
decide_plain execute-payload-dirty --no-cleanup
expect_payload "the DIRTY done_blocked" execute-payload-dirty done_blocked ready-awaiting-merge "" "merge-state:DIRTY"
if k status execute-payload-dirty | jq -e '.result.status == "failure"' >/dev/null; then
    pass "the DIRTY route still ends at the failure terminal (abandonment-forced)"
else
    fail "the DIRTY route's result status is not failure"
fi
# The deciding tick chains through escalate_dirty_merge_state, which writes no
# reason of its own, so ci_monitor's reason is the one that must survive to
# the terminal.
got=$(k context get execute-payload-dirty failure_reason 2>/dev/null)
if [ "$got" = "ci_monitor: PR merge state is DIRTY; checks suppressed. Merge the default branch into the shared branch and resolve the conflicts." ]; then
    pass "the DIRTY done_blocked keeps ci_monitor's failure_reason"
else
    fail "the DIRTY done_blocked failure_reason: [$got]"
fi
gh_fixture dirty-ctl
jq -c '.mergeStateStatus = "DIRTY"' "$GH_FIX/view.out" > "$GH_FIX/pr.json"
echo DIRTY > "$GH_FIX/view.out"
at_ci_monitor payload-dirty-ctl
decide_plain execute-payload-dirty-ctl ""
expect_control "the DIRTY done_blocked" execute-payload-dirty-ctl ready-awaiting-merge failure

# A PR someone else merged while the run watched CI (#917), with a check that
# failed: ci_monitor's owned_pr_merged gate routes it, with nothing submitted,
# through merge_readiness (the real verdict reads `merged`), closing_check,
# run_brief and merge_confirm to merged. MERGE stays false, as for a run that was never going to merge,
# and no merge call is made. The PR is OPEN for the walk (pr_finalization and
# plan_completion look it up with --state open) and merges once the run
# stands at ci_monitor.
gh_fixture merged-elsewhere
echo '[{"name":"build","bucket":"pass"},{"name":"test (macos-latest)","bucket":"fail"}]' > "$GH_FIX/checks.out"
at_ci_monitor payload-merged-elsewhere
jq -nc --arg url "$PR_URL" '[{number: 7, url: $url, state: "MERGED", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/probe"}]' > "$GH_FIX/list.out"
jq -nc --arg head "$HEAD_SHA" '{state: "MERGED", isDraft: false, mergeStateStatus: "UNKNOWN",
    reviewDecision: "", headRefOid: $head, baseRefName: "main", changedFiles: 1,
    commits: [{oid: $head, committedDate: ((now - 600) | todate)}]}' > "$GH_FIX/view.out"
echo 'MERGED' > "$GH_FIX/state.out"
decide_plain execute-payload-merged-elsewhere --no-cleanup
expect_payload "a PR merged elsewhere during ci_monitor, with a failed check" execute-payload-merged-elsewhere merged merged "" ""
if ! grep -q '^pr merge' "$GH_FIX/gh.log"; then
    pass "a PR merged elsewhere reaches merged with no merge call"
else
    fail "a PR merged elsewhere made a merge call: $(grep '^pr merge' "$GH_FIX/gh.log")"
fi
if [ "$(k context get execute-payload-merged-elsewhere merge_verdict 2>/dev/null)" = "merged" ]; then
    pass "a PR merged elsewhere records the merged verdict"
else
    fail "a PR merged elsewhere: merge_verdict [$(k context get execute-payload-merged-elsewhere merge_verdict 2>/dev/null)]"
fi

# Merged elsewhere at a head pushed after the judged one, with two test files
# changed (shirabe#3427): the run isn't held, and the command run_brief's
# directive gives, run as it stands there, names each of them for the report.
gh_fixture merged-late
at_ci_monitor merged-late
late_view() {
    jq -nc --arg head "$1" --arg m "$2" '{state: "MERGED", isDraft: false, mergeStateStatus: "UNKNOWN",
        reviewDecision: "", headRefOid: $head, baseRefName: "main", changedFiles: 2, mergeCommit: {oid: $m},
        commits: [{oid: $head, committedDate: ((now - 600) | todate)}]}' > "$GH_FIX/view.out"
}
LATE_TREE=$(cd "$FIXREPO" && blob=$(echo false | git hash-object -w --stdin) \
    && printf '100644 blob %s\ta_test.sh\n100644 blob %s\tb_test.sh\n' "$blob" "$blob" | git mktree)
LATE=$(cd "$FIXREPO" && git commit-tree -p "$HEAD_SHA" -m "fix: two late edits" "$LATE_TREE")
LANDED=$(cd "$FIXREPO" && git commit-tree -p main -m "squashed" "$LATE_TREE")
jq -nc --arg url "$PR_URL" '[{number: 7, url: $url, state: "MERGED", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/probe"}]' > "$GH_FIX/list.out"
late_view "$LATE" "$LANDED"
echo 'MERGED' > "$GH_FIX/state.out"
RESP=$(k next execute-merged-late --no-cleanup 2>/dev/null)
CMD=$(jq -r '.directive // ""' <<<"$RESP" | grep 'pr-head-tests\.sh name ')
NAMED=$(cd "$FIXREPO" && sh -c "${CMD:-exit 9}" 2>/dev/null)
if [ "$(state_of execute-merged-late)" = run_brief ] && [ "$NAMED" = "untested: a_test.sh
untested: b_test.sh" ]; then
    pass "run_brief's command names each test nobody judged, for the final report"
else
    fail "naming the tests: at [$(state_of execute-merged-late)], command [$CMD], printed [$NAMED]"
fi
late_view "$HEAD_SHA" "$(cd "$FIXREPO" && git commit-tree -p main -m "squashed" "$HEAD_SHA^{tree}")"
NAMED=$(cd "$FIXREPO" && sh -c "${CMD:-exit 9}" 2>/dev/null)
rc=$?
if [ "$rc $NAMED" = "0 " ]; then
    pass "merged at a head whose tests were all judged: the same command names nothing"
else
    fail "merged at a judged head: exit $rc, printed [$NAMED]"
fi
late_view "$LATE" "$LANDED"
after_brief execute-merged-late --no-cleanup
expect_payload "a PR merged elsewhere at a later head" execute-merged-late merged merged "" ""
if [ "$(k context get execute-merged-late merged_head_unjudged 2>/dev/null)" = "$LATE" ]; then
    pass "the merged head nobody judged is recorded"
else
    fail "merged_head_unjudged: [$(k context get execute-merged-late merged_head_unjudged 2>/dev/null)]"
fi

# The same two edits, on a merge only merge_confirm sees: the brief was written
# before it, on a mergeable verdict, so SKILL.md's Exit Paths carries the
# command. It is read from there and run with the values it names.
gh_fixture merged-late-confirm
at_ci_monitor merged-late-confirm true
decide execute-merged-late-confirm '{"ci_outcome":"failing_fixed"}' --no-cleanup
got=$(state_of execute-merged-late-confirm)
late_view "$LATE" "$LANDED"
jq -nc --arg url "$PR_URL" '[{number: 7, url: $url, state: "MERGED", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/probe"}]' > "$GH_FIX/list.out"
decide execute-merged-late-confirm '{"merge_exec":"called","merge_line":"merge-called:squash:'"$HEAD_SHA"'"}' --no-cleanup
expect_payload "from $got, a merge at a later head only merge_confirm saw" execute-merged-late-confirm merged merged "" ""
got=$(k context get execute-merged-late-confirm merged_head_unjudged 2>/dev/null)
CMD=$(tr '\n' ' ' < "$REPO_ROOT/skills/execute/SKILL.md" | tr -s ' ' | grep -o '`scripts/pr-head-tests\.sh name [^`]*`' | tr -d '`')
CMD=${CMD/<session>/execute-merged-late-confirm}
CMD=${CMD/<repos>/$(k context get execute-merged-late-confirm repos)}
CMD=${CMD/<settled_branch>/$(k context get execute-merged-late-confirm settled_branch)}
NAMED=$(cd "$FIXREPO" && bash -c "\"$REPO_ROOT/skills/execute\"/$CMD" 2>/dev/null)
if [ "$got" = "$LATE" ] && [ "$NAMED" = "untested: a_test.sh
untested: b_test.sh" ]; then
    pass "SKILL.md's command names each test nobody judged, for a merge only merge_confirm saw"
else
    fail "SKILL.md's command: note [$got], command [$CMD], printed [$NAMED]"
fi

# The same merge, but the confirm read after it fails for its whole window. The
# run has already read this PR as MERGED, and a failed read doesn't take that
# back. The confirm step's own output says which read the answer rests on.
gh_fixture merged-then-unreadable
echo '[{"name":"build","bucket":"pass"},{"name":"test (macos-latest)","bucket":"fail"}]' > "$GH_FIX/checks.out"
at_ci_monitor merged-then-unreadable
jq -nc --arg url "$PR_URL" '[{number: 7, url: $url, state: "MERGED", isCrossRepository: false,
    author: {login: "octo"}, baseRefName: "main", headRefName: "impl/probe"}]' > "$GH_FIX/list.out"
jq -nc --arg head "$HEAD_SHA" '{state: "MERGED", isDraft: false, mergeStateStatus: "UNKNOWN",
    reviewDecision: "", headRefOid: $head, baseRefName: "main", changedFiles: 1,
    commits: [{oid: $head, committedDate: ((now - 600) | todate)}]}' > "$GH_FIX/view.out"
echo 'MERGED' > "$GH_FIX/state.out"
rm -f "$GH_FIX/confirm.out"
echo 1 > "$GH_FIX/confirm.rc"
decide_plain execute-merged-then-unreadable --no-cleanup
expect_payload "a PR seen merged, then a confirm read that fails" execute-merged-then-unreadable merged merged "" ""
if grep -q 'seen MERGED at the verdict.*the confirming read failed' "$(k session dir execute-merged-then-unreadable)"/*.state.jsonl 2>/dev/null; then
    pass "the session's log says the merge was seen at the verdict and the confirming read failed"
else
    fail "the session's log doesn't say which read the merge rests on"
fi

# The open-PR control for the same checks: owned_pr_merged reads OPEN, so the
# run holds at ci_monitor for evidence on the failed check, as before #917.
gh_fixture open-red
echo '[{"name":"build","bucket":"pass"},{"name":"test (macos-latest)","bucket":"fail"}]' > "$GH_FIX/checks.out"
at_ci_monitor payload-open-red
decide_plain execute-payload-open-red --no-cleanup
if [ "$(state_of execute-payload-open-red)" = "ci_monitor" ]; then
    pass "an open PR with a failed check still holds at ci_monitor"
else
    fail "an open PR with a failed check moved to [$(state_of execute-payload-open-red)]"
fi

# The attention route: a child fails, and the gate-routed tick chains
# spawn_and_await -> escalate -> done_blocked with no evidence submitted, so
# the reason has to come from the gate, not from escalate's evidence.
cat > "$WORKDIR/failing-child.md" <<'CHILD_EOF'
---
name: failing-child
version: "1.0"
description: A child that fails when told to.
initial_state: start
states:
  start:
    accepts:
      go:
        type: enum
        values: [fail]
        required: true
    transitions:
      - target: done_blocked
        when:
          go: fail
        context_assignments:
          failure_reason: "failed on purpose"
  done_blocked:
    terminal: true
    failure: true
---

## start
Submit go.

## done_blocked
Terminal.
CHILD_EOF
init_orchestrator payload-escalate
# spawn_and_await reads the SETTLED_BRANCH capture, which only a real run of
# settled_branch_record's action delivers, so that one state is ticked rather
# than hopped. The tick stops at drift_facts (this fixture has no origin), and
# the directed hops go on from there.
walk execute-payload-escalate settled_branch_record
k next execute-payload-escalate --no-cleanup >/dev/null 2>&1
walk execute-payload-escalate worktree_sync claim_check spawn_and_await
k next execute-payload-escalate --with-data "{\"tasks\":[{\"name\":\"c1\",\"template\":\"$WORKDIR/failing-child.md\"}]}" --no-cleanup >/dev/null 2>&1
k next execute-payload-escalate.c1 --with-data '{"go":"fail"}' --no-cleanup >/dev/null 2>&1
k next execute-payload-escalate --no-cleanup >/dev/null 2>&1
expect_payload "the attention-route done_blocked" execute-payload-escalate done_blocked error "execute:escalate" ""
got=$(k context get execute-payload-escalate failure_reason 2>/dev/null)
if [ "$got" = "spawn_and_await: 1 failed, 0 skipped, 0 not spawned; batch_final_view names each child and its reason" ]; then
    pass "the attention-route done_blocked carries the batch counts in failure_reason"
else
    fail "the attention-route done_blocked failure_reason: [$got]"
fi

# A verdict error: a failed check makes the verdict error:execute:ci, and the
# step reaches the result through the key the record script wrote.
gh_fixture verdict-error
echo '[{"name":"build","bucket":"fail"}]' > "$GH_FIX/checks.out"
at_ci_monitor payload-error
decide execute-payload-error '{"ci_outcome":"failing_fixed"}' --no-cleanup
expect_payload "a verdict-error done_blocked" execute-payload-error done_blocked error "execute:ci" ""
if [ "$(k context get execute-payload-error merge_verdict)" = "error:execute:ci" ]; then
    pass "the verdict-error run routed on the recorded verdict error:execute:ci"
else
    fail "verdict-error: merge_verdict [$(k context get execute-payload-error merge_verdict 2>/dev/null)]"
fi
gh_fixture verdict-error-ctl
echo '[{"name":"build","bucket":"fail"}]' > "$GH_FIX/checks.out"
at_ci_monitor payload-error-ctl
decide execute-payload-error-ctl '{"ci_outcome":"failing_fixed"}' ""
expect_control "a verdict-error done_blocked" execute-payload-error-ctl error failure

# ready_awaiting_merge: no --merge, so the verdict is awaiting:merge-not-requested.
gh_fixture no-merge
at_ci_monitor payload-ready false
decide execute-payload-ready '{"ci_outcome":"pending"}' --no-cleanup
expect_payload "ready_awaiting_merge" execute-payload-ready ready_awaiting_merge ready-awaiting-merge "" "merge-not-requested"
if [ "$(k status execute-payload-ready | jq -r '.result.payload | "\(.pr) \(.repos)"')" = "$PR_URL o/r" ]; then
    pass "ready_awaiting_merge carries the owned PR and the write set"
else
    fail "ready_awaiting_merge pr/repos: [$(k status execute-payload-ready | jq -r '.result.payload | "\(.pr) \(.repos)"')]"
fi
gh_fixture no-merge-ctl
at_ci_monitor payload-ready-ctl false
k session cleanup execute-payload-ready-ctl.step-1 >/dev/null 2>&1
decide execute-payload-ready-ctl '{"ci_outcome":"pending"}' ""
expect_control "ready_awaiting_merge" execute-payload-ready-ctl ready-awaiting-merge

# The same ending with a file left in the worktree: the run holds at
# closing_check with the file named, and goes on once it's gone.
gh_fixture stray
at_ci_monitor payload-stray false
echo x > "$FIXREPO/leftover.txt"
decide execute-payload-stray '{"ci_outcome":"pending"}' --no-cleanup
if [ "$(state_of execute-payload-stray)" = closing_check ] && grep -q 'stray: leftover.txt' <<<"$RESP"; then
    pass "a stray file holds the run at closing_check, named"
else
    fail "a stray file: state [$(state_of execute-payload-stray)], response [$(head -c 600 <<<"$RESP")]"
fi
rm -f "$FIXREPO/leftover.txt"
decide_plain execute-payload-stray --no-cleanup
expect_payload "ready_awaiting_merge once the stray file is gone" execute-payload-stray ready_awaiting_merge ready-awaiting-merge "" "merge-not-requested"

# A run opened before the template had the closing step keeps the states it
# was opened with, and calls today's scripts from them. It reaches both
# endings without a closing step, the stray file still there; the first of the
# two runs has nothing recorded for one either.
NOW_TPL="$TPL"
TPL="$WORKDIR/before-closing/skills/execute/koto-templates/execute.md"
mkdir -p "$(dirname "$TPL")"
ln -s "$REPO_ROOT/skills/work-on" "$WORKDIR/before-closing/skills/work-on"
before_closing "$NOW_TPL" > "$TPL"
if grep -qE '^  (closing_check|run_brief):$|target: (closing_check|run_brief)' "$TPL"; then
    fail "the before-closing copy still has the closing states"
fi
echo x > "$FIXREPO/leftover.txt"
gh_fixture before-ready
at_ci_monitor before-ready false
for key in closing_baseline closing_head closing_brief_head brief/brief.md; do
    k context remove execute-before-ready "$key" >/dev/null 2>&1
done
decide execute-before-ready '{"ci_outcome":"pending"}' --no-cleanup
expect_payload "a run opened before the closing step" execute-before-ready ready_awaiting_merge ready-awaiting-merge "" "merge-not-requested"
gh_fixture before-merged
at_ci_monitor before-merged true
k next execute-before-merged --with-data '{"ci_outcome":"failing_fixed"}' --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-before-merged)" = merge_attempt ]; then
    pass "a run opened before the closing step goes straight to merge_attempt"
else
    fail "a run opened before the closing step, mergeable: [$(state_of execute-before-merged)]"
fi
decide execute-before-merged '{"merge_exec":"called","merge_line":"merge-called:squash:'"$HEAD_SHA"'"}' --no-cleanup
expect_payload "a run opened before the closing step, merged" execute-before-merged merged merged "" ""
rm -f "$FIXREPO/leftover.txt"
TPL="$NOW_TPL"

# merged: --merge, a mergeable verdict, merge_attempt, and a confirm read of
# MERGED. The merge call itself is not made here (merge-exec.sh has its own
# suite); what is under test is that merge_confirm alone leads to merged.
gh_fixture merged
at_ci_monitor payload-merged true
decide execute-payload-merged '{"ci_outcome":"failing_fixed"}' --no-cleanup
if [ "$(state_of execute-payload-merged)" = "merge_attempt" ]; then
    pass "a mergeable verdict with MERGE=true presents merge_attempt and asks for evidence"
else
    fail "mergeable with MERGE=true stopped at [$(state_of execute-payload-merged)]"
fi
decide execute-payload-merged '{"merge_exec":"called","merge_line":"merge-called:squash:'"$HEAD_SHA"'"}' --no-cleanup
expect_payload "merged" execute-payload-merged merged merged "" ""
if [ "$(k status execute-payload-merged | jq -r '.result.payload.pr')" = "$PR_URL" ]; then
    pass "merged carries the owned PR"
else
    fail "merged pr: [$(k status execute-payload-merged | jq -r '.result.payload.pr')]"
fi
gh_fixture merged-ctl
at_ci_monitor payload-merged-ctl true
decide execute-payload-merged-ctl '{"ci_outcome":"failing_fixed"}' --no-cleanup
k session cleanup execute-payload-merged-ctl.step-1 >/dev/null 2>&1
decide execute-payload-merged-ctl '{"merge_exec":"called","merge_line":"merge-called:squash:'"$HEAD_SHA"'"}' ""
expect_control "merged" execute-payload-merged-ctl merged

# --- the merge step's guarantees, on the engine --------------------------------

# A merge call that exits 0 while GitHub keeps reporting OPEN never reads as
# merged: merge_confirm's recorded read decides.
gh_fixture stays-open
echo '{"state":"OPEN"}' > "$GH_FIX/confirm.out"
at_ci_monitor stays-open true
decide execute-stays-open '{"ci_outcome":"failing_fixed"}' --no-cleanup
k next execute-stays-open --with-data '{"merge_exec":"called"}' --no-cleanup >/dev/null 2>&1
expect_payload "merge called, PR still OPEN" execute-stays-open ready_awaiting_merge ready-awaiting-merge "" "merge-not-observed"

# The same call, and every confirm read fails: nothing ever read this PR as
# MERGED, so an unreadable confirm still doesn't end at merged.
gh_fixture called-unreadable
rm -f "$GH_FIX/confirm.out"
echo 1 > "$GH_FIX/confirm.rc"
at_ci_monitor called-unreadable true
decide execute-called-unreadable '{"ci_outcome":"failing_fixed"}' --no-cleanup
k next execute-called-unreadable --with-data '{"merge_exec":"called"}' --no-cleanup >/dev/null 2>&1
expect_payload "merge called, confirm read failing" execute-called-unreadable ready_awaiting_merge ready-awaiting-merge "" "merge-not-observed"

# A squash message merge-message.sh refused to build (an empty Part 1, a title
# spanning lines, an attribution line): no merge call was made, and the run
# ends ready-awaiting-merge with the edge's literal reason.
gh_fixture squash-message
at_ci_monitor squash-message true
decide execute-squash-message '{"ci_outcome":"failing_fixed"}' --no-cleanup
k next execute-squash-message --with-data '{"merge_exec":"squash-message","merge_line":"merge-refused:squash-message"}' --no-cleanup >/dev/null 2>&1
expect_payload "a squash message refused" execute-squash-message ready_awaiting_merge ready-awaiting-merge "" "merge-refused:squash-message"
if grep -q '^pr merge' "$GH_FIX/gh.log"; then
    fail "a refused squash message made a pr merge call"
else
    pass "a refused squash message makes no pr merge call"
fi

# A run stopped at merge_attempt with a recorded mergeable verdict, resumed
# without --merge: the rebind puts MERGE back to false, the merge_intent gate
# fails before any evidence is asked for, and nothing merges.
gh_fixture resume-without-merge
at_ci_monitor resume-no-merge true
decide execute-resume-no-merge '{"ci_outcome":"failing_fixed"}' --no-cleanup
jq -nc --arg root "$PLUGIN_ROOT_VAR" '[["PLAN_DOC","docs/plans/PLAN-resume-no-merge.md"],["PLAN_SLUG","resume-no-merge"],
    ["PLUGIN_ROOT",$root],["PAUSE_BEFORE_FINALIZE","false"],["MERGE","false"]]' > "$ARGS_DIR/vars.json"
OPEN_OUT=$(cd "$FIXREPO" && bash "$REPO_ROOT/scripts/koto-open.sh" execute-resume-no-merge "$TPL" "$ARGS_DIR/vars.json" \
    --attach-live --replace-terminal 2>/dev/null)
k next execute-resume-no-merge --no-cleanup >/dev/null 2>&1
if grep -qx 'opened=attached' <<<"$OPEN_OUT" && ! grep -q '^pr merge' "$GH_FIX/gh.log"; then
    pass "resumed at merge_attempt without --merge: the attach rebinds MERGE and no pr merge is made"
else
    fail "resume without --merge: [$OPEN_OUT], gh: $(grep '^pr merge' "$GH_FIX/gh.log")"
fi
expect_payload "resumed at merge_attempt without --merge" execute-resume-no-merge ready_awaiting_merge ready-awaiting-merge "" "merge-not-requested"

# A push while the run waits on pending checks (shirabe#3427): the verdict sees
# a head ci_monitor didn't judge, and the run goes back there and holds on the
# test the push edits. Once the pull request is back at a judged head it goes
# on to the verdict again.
gh_fixture push-in-wait
echo '[{"name":"build","bucket":"pending"}]' > "$GH_FIX/checks.out"
at_ci_monitor push-in-wait true
k next execute-push-in-wait --with-data '{"ci_outcome":"pending"}' --no-cleanup >/dev/null 2>&1
got="$(state_of execute-push-in-wait) $(k context get execute-push-in-wait judged_head 2>/dev/null)"
if [ "$got" = "merge_route $HEAD_SHA" ]; then
    pass "the wait on pending checks starts at the judged head"
else
    fail "the wait on pending checks: want [merge_route $HEAD_SHA], got [$got]"
fi
PUSHED=$(cd "$FIXREPO" && blob=$(echo false | git hash-object -w --stdin) \
    && tree=$(printf '100644 blob %s\ta_test.sh\n' "$blob" | git mktree) \
    && git commit-tree -p "$HEAD_SHA" -m "fix: a late edit" "$tree")
cp "$GH_FIX/view.out" "$GH_FIX/view.before"
jq -c --arg h "$PUSHED" '.headRefOid = $h | .commits[0].oid = $h' "$GH_FIX/view.before" > "$GH_FIX/view.out"
echo '[{"name":"build","bucket":"pass"}]' > "$GH_FIX/checks.out"
k next execute-push-in-wait --with-data '{"recheck":"waited"}' --no-cleanup >/dev/null 2>&1
got="$(state_of execute-push-in-wait) $(k context get execute-push-in-wait merge_verdict 2>/dev/null)"
if [ "$got" = "merge_route unjudged:head-moved" ]; then
    pass "a push during the wait: the verdict is unjudged:head-moved, with CI green on the new head"
else
    fail "a push during the wait: [$got]"
fi
k next execute-push-in-wait --with-data '{"recheck":"waited"}' --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-push-in-wait)" = ci_monitor ] && ! grep -q '^pr merge' "$GH_FIX/gh.log"; then
    pass "the run goes back to ci_monitor and holds there, and nothing merged"
else
    fail "after the push the run is at $(state_of execute-push-in-wait)"
fi
cp "$GH_FIX/view.before" "$GH_FIX/view.out"
k next execute-push-in-wait --no-cleanup >/dev/null 2>&1
got=$(k context get execute-push-in-wait merge_verdict 2>/dev/null)
if [ "$got" = "mergeable:squash:$HEAD_SHA" ]; then
    pass "back at a judged head, the run goes on to the verdict"
else
    fail "back at a judged head: state $(state_of execute-push-in-wait), verdict [$got]"
fi

# The merge step as the agent runs it: the block its directive prints. It
# merges only the head ci_monitor judged; with none recorded, or another head
# on the pull request, nothing merges and the run goes back to ci_monitor.
# merge_step <session>: sets LINE, and submits what the directive says for it.
merge_step() {
    local block value
    block=$(k next "$1" --no-cleanup 2>/dev/null | jq -r .directive | awk '/^```bash$/ { f = 1; next } /^```$/ { f = 0 } f')
    LINE=$(cd "$FIXREPO" && bash -c "$block" 2>/dev/null)
    case "$LINE" in
        merge-called:*) value=called ;;
        merge-refused:unjudged:head-moved) value=unjudged ;;
        *) value=refused ;;
    esac
    decide "$1" "{\"merge_exec\":\"$value\"}" --no-cleanup
}
merges() { grep -c '^pr merge' "$GH_FIX/gh.log"; }
at_merge_attempt() {
    gh_fixture "$1"
    : > "$GH_FIX/merge.out"
    at_ci_monitor "$1" true
    decide "execute-$1" '{"ci_outcome":"failing_fixed"}' --no-cleanup
    [ "$(state_of "execute-$1")" = merge_attempt ] || fail "execute-$1 stands at $(state_of "execute-$1"), not merge_attempt"
}

at_merge_attempt judged-merge
merge_step execute-judged-merge
if [ "$LINE $(merges)" = "merge-called:squash:$HEAD_SHA 1" ]; then
    pass "the pull request at the judged head is merged"
else
    fail "at the judged head: [$LINE], $(merges) merge calls"
fi

at_merge_attempt judged-missing
k context remove execute-judged-missing judged_head >/dev/null 2>&1
merge_step execute-judged-missing
if [ "$LINE $(merges)" = "merge-refused:unjudged:head-moved 0" ]; then
    pass "with no judged head recorded nothing merges"
else
    fail "with no judged head: [$LINE], $(merges) merge calls"
fi
# The head is one ci_monitor can judge, so the run goes through it, which
# records the head, and on to the merge step.
got="$(state_of execute-judged-missing) $(k context get execute-judged-missing judged_head 2>/dev/null)"
if [ "$got" = "merge_attempt $HEAD_SHA" ]; then
    pass "the run went back through ci_monitor, which judged the head"
else
    fail "with no judged head the run stands at [$got]"
fi

at_merge_attempt judged-moved
cp "$GH_FIX/view.out" "$GH_FIX/view.before"
jq -c --arg h "$PUSHED" '.headRefOid = $h | .commits[0].oid = $h' "$GH_FIX/view.before" > "$GH_FIX/view.out"
k context add execute-judged-moved expected_head <<<"$PUSHED" >/dev/null 2>&1
echo '[{"name":"build","bucket":"pending"}]' > "$GH_FIX/checks.out"
merge_step execute-judged-moved
if [ "$LINE $(merges) $(state_of execute-judged-moved)" = "merge-refused:unjudged:head-moved 0 ci_monitor" ]; then
    pass "with another head on the pull request nothing merges, and the run holds at ci_monitor"
else
    fail "with another head: [$LINE], $(merges) merge calls, at $(state_of execute-judged-moved)"
fi

# Overrides on the gates that decide the merge are refused, with and without
# --with-data. A session held at merge_route by a pending verdict:
gh_fixture pending
echo '[{"name":"build","bucket":"pending"}]' > "$GH_FIX/checks.out"
at_ci_monitor override-route true
k next execute-override-route --with-data '{"ci_outcome":"pending"}' --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-override-route)" = "merge_route" ]; then
    pass "a pending verdict holds the run at merge_route, asking for recheck"
else
    fail "pending verdict: state [$(state_of execute-override-route)]"
fi
for g in verdict_merged verdict_mergeable verdict_awaiting verdict_error verdict_pending verdict_unjudged verdict_present; do
    out=$(k overrides record execute-override-route --gate "$g" --rationale probe --with-data '{"matches":true,"exists":true}' 2>&1)
    rc=$?
    out2=$(k overrides record execute-override-route --gate "$g" --rationale probe 2>&1)
    rc2=$?
    if [ "$rc" -ne 0 ] && [ "$rc2" -ne 0 ] && grep -q gate_not_overridable <<<"$out"; then
        pass "merge_route's $g refuses an override, with and without --with-data"
    else
        fail "merge_route's $g accepted an override: [$out] [$out2]"
    fi
done
k next execute-override-route --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-override-route)" = "merge_route" ] && ! grep -q '^pr merge' "$GH_FIX/gh.log"; then
    pass "after the refused overrides the run is still at merge_route and nothing merged"
else
    fail "after refused overrides: state [$(state_of execute-override-route)]"
fi

# A session held at merge_confirm by a confirm read that cannot find the PR:
# the lookup serves the verdict, then starts failing before the confirm read.
gh_fixture confirm-held
at_ci_monitor override-confirm true
decide execute-override-confirm '{"ci_outcome":"failing_fixed"}' --no-cleanup
rm -f "$GH_FIX/list.out"
echo 1 > "$GH_FIX/list.rc"
k next execute-override-confirm --with-data '{"merge_exec":"called"}' --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-override-confirm)" = "merge_confirm" ]; then
    pass "a confirm read that fails holds the run at merge_confirm"
else
    fail "confirm held: state [$(state_of execute-override-confirm)]"
fi
out=$(k overrides record execute-override-confirm --gate confirmed_merged --rationale probe --with-data '{"matches":true}' 2>&1)
rc=$?
out2=$(k overrides record execute-override-confirm --gate confirmed_merged --rationale probe 2>&1)
rc2=$?
if [ "$rc" -ne 0 ] && [ "$rc2" -ne 0 ] && grep -q gate_not_overridable <<<"$out"; then
    pass "merge_confirm's gate refuses an override, with and without --with-data"
else
    fail "merge_confirm's gate accepted an override: [$out] [$out2]"
fi
k next execute-override-confirm --no-cleanup >/dev/null 2>&1
if [ "$(state_of execute-override-confirm)" != "merged" ]; then
    pass "after the refused override the run does not reach merged"
else
    fail "the run reached merged after an override attempt"
fi
k next execute-override-confirm --with-data '{"confirm_status":"unreadable"}' --no-cleanup >/dev/null 2>&1
expect_payload "an unreadable confirm read" execute-override-confirm ready_awaiting_merge ready-awaiting-merge "" "merge-not-observed"

# --- the chain is real, not just a shape in the template --------------------
#
# escalate's shape asserted above is only worth asserting if that shape actually
# chains. This drives koto with a minimal template of exactly that shape -- a
# state declaring required evidence whose transition to a terminal asks for
# nothing but UNIT_ENDED unset, beside the edge to unit_ended -- and shows one
# bare tick two states upstream landing on
# the terminal and taking the record with it. The terminal is a success one,
# since koto keeps a failure terminal's record anyway and the loss would not
# show. A stand-in rather than
# execute.md because reaching spawn_and_await for real means satisfying the
# settled-branch capture and materializing children, none of which is what this
# case is about.

cat > "$WORKDIR/chain.md" <<'CHAIN_EOF'
---
name: retention-chain-probe
version: "1.0"
description: A state with required evidence and one edge to a terminal that needs none of it.
initial_state: start
states:
  start:
    accepts:
      outcome:
        type: enum
        values: [ok, bad]
        required: true
    transitions:
      - target: middle
        when:
          outcome: bad
      - target: finished_ok
        when:
          outcome: ok
  middle:
    accepts:
      reason:
        type: string
        required: true
    transitions:
      - target: dead_end
        when:
          vars.UNIT_ENDED:
            is_set: false
      - target: unit_ended
        when:
          vars.UNIT_ENDED:
            is_set: true
  dead_end:
    terminal: true
  finished_ok:
    terminal: true
---

## start
Submit outcome.

## middle
Submit reason.

## dead_end
Terminal.

## finished_ok
Terminal.
CHAIN_EOF
unit_ended_fixture "$TEMPLATE" "$WORKDIR/chain.md"

koto init chain_bare --template "$WORKDIR/chain.md" >/dev/null 2>&1
printf 'the orchestrator record\n' | koto context add chain_bare summary.md >/dev/null 2>&1
RESP=$(koto next chain_bare --with-data '{"outcome":"bad"}' 2>/dev/null)
if ! printf '%s' "$RESP" | jq -e '.state == "dead_end"' >/dev/null 2>&1; then
    fail "a bare tick did not chain to dead_end: $(head -c 300 <<<"$RESP")"
elif koto context get chain_bare summary.md >/dev/null 2>&1; then
    fail "a bare tick did not chain through the accepts-declaring state -- re-check whether spawn_and_await's ticks still need the flag"
else
    pass "a bare tick chains through a state that declares required evidence and destroys the record (the defect the flag closes)"
fi

koto init chain_flagged --template "$WORKDIR/chain.md" >/dev/null 2>&1
printf 'the orchestrator record\n' | koto context add chain_flagged summary.md >/dev/null 2>&1
koto next chain_flagged --with-data '{"outcome":"bad"}' --no-cleanup >/dev/null 2>&1
if [ "$(koto context get chain_flagged summary.md 2>/dev/null)" = "the orchestrator record" ]; then
    pass "the same chained tick carrying --no-cleanup keeps the record"
else
    fail "the chained tick lost the record even with --no-cleanup"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
