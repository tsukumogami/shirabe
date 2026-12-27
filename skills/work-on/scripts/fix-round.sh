#!/usr/bin/env bash
# fix-round.sh -- for /work-on: start a fix round for a run that already
# reached `done`, as a fresh work-on session on the same branch.
#
# `done` is terminal, and koto gives a terminal state no transitions, so a run
# there can't go back to implementation. `koto rewind` doesn't reopen it
# either: from `done` it steps back to `pr_creation`, and the next tick returns
# to `done` (#1322). A fix that review or CI asks for after `done` is taken by
# a new session instead, started here. It is the same template with the same
# variables and the same parent, so it routes as the original did (a child of
# /execute stays a child and never cascades). Its `analysis` records HEAD as
# its `impl_base`, so the fix is committed in the round's `implementation`, not
# before: the round's changed paths, review packet and panels then cover the
# fix commits only, and its verification runs at the fix head. A fix committed
# earlier falls before the base and out of the round's review.
#
# Why a new session rather than an edge out of `done`: an edge needs `done` to
# stop being terminal, and a terminal `done` is what /execute's
# children-complete gate counts as a finished child and what koto promotes to
# a caller's leg as the run's result. A round under the same parent counts in
# that gate too while it runs, so a round that ends at `done_blocked` is the
# parent's failure as well.
#
# Usage: fix-round.sh start --from <session> [--fresh] [--fix-report <text>] [--koto-leg <request-id>:work-on]
#
#   --koto-leg  the caller's leg the round answers (shirabe#2675). A
#            coordinator that re-briefs a /work-on worker for a fix after its
#            run reached `done` opens a new leg for the fixed result, since
#            the run's own leg already carries one. The run can't bind it: a
#            terminal session takes no new leg, and work-on-open.sh refuses
#            one. The round can: it is created bound to the leg, in the same
#            `koto init`, and its terminal tick promotes the fixed result
#            there, while it still inherits the run's verdicts as below. The
#            value is `<request-id>:work-on`, the request id in koto's grammar
#            (^[a-z0-9_][a-z0-9_-]{0,63}$), the leg `/work-on`'s one leg;
#            anything else, or the flag given twice, is a usage error (exit
#            64) before anything starts. koto's own refusal of the bind (a leg
#            already bound, a template or input the leg doesn't admit) fails
#            the init, exit 2, and nothing is started. The request's owner
#            is checked first (wrong-owner, below).
#
#   --fix-report  the round's own report: the CI failure or review finding
#            that caused it. It becomes the round's FIX_REPORT in place of the
#            run's, so fix_determination records the round as a fix (source
#            `step`) and stores the text as its fix_report.txt, the passage a
#            red is found in. koto's variable allowlist applies: it starts
#            with a letter or digit and holds only letters, digits, spaces and
#            . _ / : @ + -; anything else is a usage error (exit 64) before
#            anything starts. Without it the round copies the run's
#            FIX_REPORT, empty or not.
#
#   --from   the run that reached `done`, or one of its fix rounds, which
#            resolves to the run it was started for. Rounds are counted
#            against that original run, never nested.
#   --fresh  carry nothing from the run the round follows: no verdicts are
#            inherited, so every panel of the round reviews in full, and
#            `fresh: true` is written into the round's fix_round.json, so its
#            verification runs every selected check rather than carrying the
#            ones that run passed (run-verification.sh's header).
#
# Refused (exit 1, a `refused=<reason>` line on stdout, nothing written):
#
#   not-done         the original isn't at `done` or `done_already_complete`.
#                    A run at `done_blocked` is taken up again as
#                    references/after-a-stop.md says. A run at `done_already_complete` gets
#                    a round like one at `done` (shirabe#2731): a coordinator
#                    that classifies its report needs_fix re-briefs it onto a
#                    new leg, and the round is the one way onto it. Such a run
#                    has no verdicts, so its round reviews in full.
#   round-open       the last fix round hasn't reached a terminal state. One
#                    round at a time: finish it, or end it, first. Two open
#                    rounds on one branch would each take the other's commits
#                    as their own fix.
#   cap              three rounds already ran. A fourth is a person's call,
#                    the same three the repository's other retry caps allow.
#   wrong-branch     the run worked on /execute's shared branch (SHARED_BRANCH)
#                    and HEAD is on another, so the round would start from a
#                    head that isn't the one the run left.
#   child            --koto-leg on a run that has a parent. A child's result
#                    goes to its parent, which reads its round as one of its
#                    children; a leg would be a second reader.
#   wrong-owner      --koto-leg on a leg whose request names another worker
#                    (shirabe#2731). A coordinator's re-brief writes the
#                    session bound to the spent leg into the new request's own
#                    inputs as `owner_run`; koto doesn't compare those against
#                    a session's variables, so the check is here. The round
#                    may bind only when `owner_run` is the original run or one
#                    of the rounds its fix_rounds.jsonl records. A request
#                    with no `owner_run`, opened before the field existed,
#                    binds as before. A request koto can't read, or an
#                    `owner_run` that isn't a session name, exits 2.
#
# The round inherits the verdicts already given. The ledger of the run the
# round follows (the last earlier round, else the original run) is copied into
# the round as its `verdict_ledger.json`, with `inherited` set to {from, base,
# criteria_sha}, when every commit the ledger recorded is an ancestor of the
# round's base: the panels judged the head the round starts from, or an
# ancestor of it. panel-scope.sh then judges the round's fix as a fix diff
# from the panels' last judged commit, so a small fix gets the re-verifier and
# the fix-diff review rather than every seat, and a fix over its line
# threshold still gets every seat. A ledger that recorded a commit the base
# doesn't contain (a rebase or a reset since) is not inherited, nor is one
# that can't be read; nothing is inherited with --fresh. Either way the round
# reviews in full, as a round without a ledger always did.
# `inherited=<session>` or `inherited=none` says which.
#
# Started (exit 0): prints `session=<original>-fix-<n>`, `round=<n>` and the
# `inherited=` line. The
# new session's context has `fix_round.json` ({from, round, base}, and
# `fresh: true` under --fresh), and the
# original's context has `fix_rounds.jsonl`, one line per round started
# ({round, session, base, ts}), so the run that reached `done` names every
# round whose review and verification were recorded for it. `base` is HEAD as
# the round starts. The agent then drives the new session from `entry` with
# the entry evidence the original was given.
#
# The variables are the original's, read from the first initialization in its
# own state log, with three exceptions. REVIEW_LEVEL and UNIT_KIND are left
# out, since the round chooses and determines them again. PLUGIN_ROOT is this
# plugin's. PLAN_DOC is the parent's plan_abs when the parent records one that
# differs (see the block above the init below). Empty values
# are left out, so each takes the template's default. The template is this
# plugin's work-on.md, not the path the original recorded, which a plugin
# update may have removed.
#
# Environment (tests only):
#   FIX_ROUND_TEMPLATE  the template the round is started from; default
#                       ../koto-templates/work-on.md beside this script.
#
# Exit codes:
#   0  -- the round was started and recorded; a write koto reported as failed
#         counts as recorded when the key reads back as written, with a note
#         on stderr
#   1  -- refused (see above)
#   2  -- a koto call or a read of the original's log failed; nothing was
#         started, unless the message says the round started and only its
#         record failed
#   64 -- usage
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
PLUGIN_ROOT_SELF=$(cd "$SKILL_DIR/../.." && pwd)
TEMPLATE="${FIX_ROUND_TEMPLATE:-$SKILL_DIR/koto-templates/work-on.md}"

ROUND_KEY=fix_round.json
ROUNDS_KEY=fix_rounds.jsonl
CAP=3
RE_SESSION='^[A-Za-z0-9._-]+$'

usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
die() { echo "fix-round: $2" >&2; exit "$1"; }
refuse() { echo "refused=$1"; echo "fix-round: $2" >&2; exit 1; }

LEDGER_KEY=verdict_ledger.json
CRITERIA_KEY=review_level_criteria.txt
FRESH=0
[ $# -ge 3 ] && [ "$1" = start ] && [ "$2" = --from ] || usage
FROM=$3
shift 3
OWN_REPORT=""
HAVE_REPORT=0
KOTO_LEG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --fresh) [ "$FRESH" = 0 ] || usage; FRESH=1; shift ;;
        --fix-report)
            [ $# -ge 2 ] && [ "$HAVE_REPORT" = 0 ] || usage
            OWN_REPORT=$2; HAVE_REPORT=1; shift 2 ;;
        --koto-leg)
            [ $# -ge 2 ] && [ -z "$KOTO_LEG" ] || usage
            KOTO_LEG=$2; shift 2
            [ -n "$KOTO_LEG" ] || usage ;;
        *) usage ;;
    esac
done
[[ $FROM =~ $RE_SESSION ]] || usage
# koto takes a variable value only inside its allowlist, so a report outside
# it is refused here, before anything starts, rather than by koto init.
RE_REPORT='^[a-zA-Z0-9][a-zA-Z0-9._/:@+ -]*$'
if [ "$HAVE_REPORT" = 1 ] && ! [[ $OWN_REPORT =~ $RE_REPORT ]]; then
    echo "fix-round: --fix-report must start with a letter or digit and hold only letters, digits, spaces and . _ / : @ + -" >&2
    exit 64
fi

# The leg's grammar is work-on-open.sh's: koto's request id, and /work-on's
# one leg.
RE_LEG='^[a-z0-9_][a-z0-9_-]{0,63}:work-on$'
if [ -n "$KOTO_LEG" ] && ! [[ $KOTO_LEG =~ $RE_LEG ]]; then
    echo "fix-round: --koto-leg must be <request-id>:work-on, with a request id matching ^[a-z0-9_][a-z0-9_-]{0,63}\$" >&2
    exit 64
fi

command -v koto >/dev/null || die 2 "the koto CLI is not on PATH"
command -v jq >/dev/null || die 2 "the jq CLI is not on PATH"
[ -r "$TEMPLATE" ] || die 2 "template not found: $TEMPLATE"

# A round names the run it was started for; a round started from a round
# counts against that run.
ORIG=$FROM
if koto context exists "$FROM" "$ROUND_KEY"; then
    ORIG=$(koto context get "$FROM" "$ROUND_KEY" | jq -r '.from // empty') \
        || die 2 "could not read $ROUND_KEY from $FROM"
    [[ $ORIG =~ $RE_SESSION ]] || die 2 "$ROUND_KEY in $FROM names no run"
fi

STATUS=$(koto status "$ORIG") || die 2 "could not read the status of $ORIG"
STATE=$(printf '%s' "$STATUS" | jq -r '.current_state // empty')
case "$STATE" in
    done | done_already_complete) ;;
    *) refuse not-done "$ORIG is at ${STATE:-an unknown state}, not done or done_already_complete" ;;
esac

PARENT=$(koto session list | jq -r --arg s "$ORIG" 'map(select(.id == $s))[0].parent_workflow // empty') \
    || die 2 "could not read the parent of $ORIG"
[ -z "$KOTO_LEG" ] || [ -z "$PARENT" ] ||
    refuse child "$ORIG is a child of $PARENT, which reads its rounds; a child's round answers no leg"

ROUNDS=""
if koto context exists "$ORIG" "$ROUNDS_KEY"; then
    ROUNDS=$(koto context get "$ORIG" "$ROUNDS_KEY") || die 2 "could not read $ROUNDS_KEY from $ORIG"
fi
COUNT=$(printf '%s' "$ROUNDS" | jq -s 'length') || die 2 "$ROUNDS_KEY in $ORIG is not JSON lines"

# The leg's owner, before anything that depends on the run's own rounds: a
# leg opened for another worker is refused whatever state that worker's
# rounds are in. The owner is the request's own `owner_run` input, which the
# coordinator's re-brief writes from the session bound to the spent leg: the
# run, or one of its recorded rounds.
if [ -n "$KOTO_LEG" ]; then
    LEG_VIEW=$(koto request get "${KOTO_LEG%%:*}" </dev/null) ||
        die 2 "could not read the request of $KOTO_LEG, so its owner can't be checked"
    OWNER=$(printf '%s' "$LEG_VIEW" | jq -r '(.request // .) | (.inputs // {})
        | if type != "object" or (has("owner_run") | not) then "-"
          elif (.owner_run | type) == "string" then .owner_run else "" end') ||
        die 2 "koto's record of the request of $KOTO_LEG is not JSON"
    if [ "$OWNER" != - ]; then
        [[ $OWNER =~ $RE_SESSION ]] || die 2 "the request of $KOTO_LEG names no usable owner_run"
        OWNED=0
        [ "$OWNER" = "$ORIG" ] && OWNED=1
        if [ "$OWNED" = 0 ] && printf '%s' "$ROUNDS" | jq -se --arg o "$OWNER" 'any(.[]; .session == $o)' >/dev/null; then
            OWNED=1
        fi
        [ "$OWNED" = 1 ] || refuse wrong-owner "$KOTO_LEG was opened for $OWNER, which is neither $ORIG nor one of its rounds"
    fi
fi
if [ "$COUNT" -gt 0 ]; then
    LAST=$(printf '%s' "$ROUNDS" | jq -rs '.[-1].session // empty')
    [[ $LAST =~ $RE_SESSION ]] || die 2 "the last line of $ROUNDS_KEY in $ORIG names no session"
    TERMINAL=$(koto status "$LAST" | jq -r '.is_terminal') || die 2 "could not read the status of $LAST"
    [ "$TERMINAL" = true ] || refuse round-open "fix round $LAST is still open; finish or end it before starting another"
fi
[ "$COUNT" -lt "$CAP" ] || refuse cap "$ORIG has had $COUNT fix rounds; a fourth is a person's call"

N=$((COUNT + 1))
NAME="$ORIG-fix-$N"
BASE=$(git rev-parse --verify -q "HEAD^{commit}") || die 2 "HEAD does not name a commit"

DIR=$(koto session dir "$ORIG") || die 2 "could not locate the session directory of $ORIG"
LOG="$DIR/koto-$ORIG.state.jsonl"
[ -r "$LOG" ] || die 2 "could not read the state log of $ORIG"
VARS=$(jq -sc '[.[] | select(.type == "workflow_initialized")][0].payload.variables // {}' "$LOG") \
    || die 2 "could not read the variables of $ORIG from its state log"

SHARED=$(printf '%s' "$VARS" | jq -r '.SHARED_BRANCH // empty')
if [ -n "$SHARED" ]; then
    CURRENT=$(git rev-parse --abbrev-ref HEAD) || die 2 "could not read the current branch"
    [ "$CURRENT" = "$SHARED" ] || refuse wrong-branch "$ORIG worked on $SHARED, and HEAD is on $CURRENT"
fi

# A plan-backed child's PLAN_DOC is the parent's plan_abs as it was when the
# child was opened. When the parent's checkout has moved since, its plan_abs was
# re-rooted (record-coord-setup.sh --reroot-plan), and the round reads the PLAN
# there. The parent is read in the directory it is bound to, since a session
# answers only there; a unit with no plan never reads it. A parent bound to a
# directory that no longer exists is refused rather than read from here, where
# it could look like a parent with no plan_abs and leave the round on the old
# path.
CHILD_PLAN_DOC=$(printf '%s' "$VARS" | jq -r '.PLAN_DOC // empty')
if [ -n "$CHILD_PLAN_DOC" ] && [ -n "$PARENT" ]; then
    PARENT_DIR=$(koto session list | jq -r --arg s "$PARENT" 'map(select(.id == $s))[0].execution_dir // empty') \
        || die 2 "could not read the directory of $PARENT"
    if [ -z "$PARENT_DIR" ]; then
        PARENT_DIR=.
    elif [ ! -d "$PARENT_DIR" ]; then
        die 2 "$PARENT is bound to $PARENT_DIR, which no longer exists; point it at its checkout (koto session update $PARENT --execution-dir <checkout>) and start the round again"
    fi
    (cd "$PARENT_DIR" && koto context exists "$PARENT" plan_abs >/dev/null)
    case $? in
        0)
            PARENT_PLAN_ABS=$(cd "$PARENT_DIR" && koto context get "$PARENT" plan_abs) \
                || die 2 "could not read plan_abs from $PARENT"
            if [ -n "$PARENT_PLAN_ABS" ] && [ "$PARENT_PLAN_ABS" != "$CHILD_PLAN_DOC" ]; then
                VARS=$(printf '%s' "$VARS" | jq -c --arg p "$PARENT_PLAN_ABS" '.PLAN_DOC = $p') \
                    || die 2 "could not set the round's PLAN_DOC"
            fi
            ;;
        1) ;; # the parent records no plan_abs: the round keeps the child's PLAN_DOC
        *) die 2 "could not read whether $PARENT records plan_abs" ;;
    esac
fi

ARGS=(init "$NAME" --template "$TEMPLATE")
[ -n "$PARENT" ] && ARGS+=(--parent "$PARENT")
while IFS= read -r kv; do
    [ -n "$kv" ] && ARGS+=(--var "$kv")
done < <(printf '%s' "$VARS" | jq -r --argjson own "$HAVE_REPORT" '
    to_entries[]
    | select(.key != "REVIEW_LEVEL" and .key != "UNIT_KIND" and .key != "PLUGIN_ROOT")
    | select($own == 0 or .key != "FIX_REPORT")
    | select((.value | tostring) != "")
    | "\(.key)=\(.value)"')
ARGS+=(--var "PLUGIN_ROOT=$PLUGIN_ROOT_SELF")
[ "$HAVE_REPORT" = 0 ] || ARGS+=(--var "FIX_REPORT=$OWN_REPORT")
[ -z "$KOTO_LEG" ] || ARGS+=(--koto-leg "$KOTO_LEG")

koto "${ARGS[@]}" >/dev/null || die 2 "koto init $NAME failed"

# What was in the worktree before the original run, for the round's own
# closing step. Best effort: without it the round names those files as its own.
bash "$PLUGIN_ROOT_SELF/scripts/run-close.sh" baseline "$NAME" "$ORIG" </dev/null >/dev/null 2>&1 \
    || echo "fix-round: could not copy $ORIG's record of what the worktree held before it" >&2

# store <session> <key>: stores stdin as the key. The round has started by now,
# so a second call would be refused, and a write koto reports as failed may
# still have landed: with cloud sync on, `koto context add` stores the key and
# then fails when its upload does (#3361). After a failure the key is read back,
# and only one that holds what was given counts as stored.
store() {
    local text back
    text=$(cat)
    [ -n "$text" ] || return 1
    printf '%s\n' "$text" | koto context add "$1" "$2" >/dev/null && return 0
    back=$(koto context get "$1" "$2") && [ "$back" = "$text" ] || return 1
    echo "fix-round: the write reported a failure, but $2 in $1 holds what was written" >&2
}

TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)
jq -nc --arg from "$ORIG" --argjson round "$N" --arg base "$BASE" --argjson fresh "$FRESH" \
    '{from: $from, round: $round, base: $base} + (if $fresh == 1 then {fresh: true} else {} end)' | store "$NAME" "$ROUND_KEY" \
    || die 2 "the round $NAME started, but $ROUND_KEY could not be stored in it"
{ [ -n "$ROUNDS" ] && printf '%s\n' "$ROUNDS"
  jq -nc --argjson round "$N" --arg session "$NAME" --arg base "$BASE" --arg ts "$TS" \
      '{round: $round, session: $session, base: $base, ts: $ts}'
} | store "$ORIG" "$ROUNDS_KEY" \
    || die 2 "the round $NAME started, but $ROUNDS_KEY could not be stored in $ORIG"

# The ledger the round inherits: the last earlier round's, else the original's.
SRC=$ORIG
[ "$COUNT" -gt 0 ] && SRC=$LAST
INHERITED=none
if [ "$FRESH" -eq 0 ] && koto context exists "$SRC" "$LEDGER_KEY"; then
    LEDGER_JSON=$(koto context get "$SRC" "$LEDGER_KEY") || LEDGER_JSON=""
    # Every commit the panels recorded: seats' judged_at, the re-verifiers'
    # heads and the finding records' commits. One the base doesn't contain
    # means what they judged is gone from the branch.
    if COMMITS=$(printf '%s' "$LEDGER_JSON" | jq -r 'select(type == "object") | [
            ((.seats // {})[] | .judged_at?),
            ((.reverified // {})[] | .head?),
            ((.findings // {})[] | objects | (.records // [])[] | .commit?) ]
            | map(select(type == "string")) | unique | .[]') && [ -n "$COMMITS" ]; then
        OK=1
        while IFS= read -r c; do
            case "$c" in *[!0-9a-f]*|"") OK=0; break ;; esac
            git merge-base --is-ancestor "$c" "$BASE" || { OK=0; break; }
        done <<EOF
$COMMITS
EOF
        if [ "$OK" -eq 1 ]; then
            # The acceptance criteria the seats judged against, as
            # review-level.sh stored them from context.md: the round writes
            # its own context.md at entry, and only the criteria have to
            # match, not the rest of the issue text.
            CRIT_SHA=""
            if koto context exists "$SRC" "$CRITERIA_KEY"; then
                CRIT_SHA=$(koto context get "$SRC" "$CRITERIA_KEY" | git hash-object --stdin) \
                    || die 2 "the round $NAME started, but $CRITERIA_KEY in $SRC could not be read"
            fi
            printf '%s' "$LEDGER_JSON" | jq -c --arg from "$SRC" --arg base "$BASE" --arg crit "$CRIT_SHA" \
                '.inherited = {from: $from, base: $base, criteria_sha: $crit}' \
                | store "$NAME" "$LEDGER_KEY" \
                || die 2 "the round $NAME started, but $LEDGER_KEY could not be copied into it"
            INHERITED=$SRC
        fi
    fi
fi

echo "session=$NAME"
echo "round=$N"
echo "inherited=$INHERITED"
