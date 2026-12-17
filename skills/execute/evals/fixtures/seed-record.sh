#!/usr/bin/env bash
# seed-record.sh -- write a coordinated scenario's seeded record into koto:
# the fleet's record of the pull requests it holds, and, when the scenario
# stands mid-run, the run record its execute session would hold by then.
#
# Ownership in the coord-* scenarios comes from here, never from a pull
# request's body: the bodies in their gh/db.json are plain. Each scenario's
# seed.json names
#
#   fleet   the fleet id (32 lowercase hexadecimal characters)
#   held    [{repo, pr, branch}]: one held/<owner>/<repo>/<pr>.json entry
#           each, written through held/held-record.sh --fleet
#   run     optional {repos, nodes: [{node, repo, pr, head}]}: run/setup
#           (store github, coordination PR #10, the PLAN's nodes from
#           plan-to-tasks.sh, and repos) and one run/node/<node> per node,
#           written through run-record.sh as setup and node-push.sh would
#
# `@BRANCH@` in a branch is --branch and `@HEAD_SHA@` in a head is --head, the
# same stand-ins the gh shim fills in. The session gets the seed's fleet as its
# fleet_id (fleet-id.sh set). Every write goes to the koto on PATH.
#
# Usage:
#   seed-record.sh <scenario> --session <name> --plan <PLAN path>
#                  --branch <coordination branch> --head <sha> [--open]
#
# --open first opens the session the way /execute does (execute-open.sh with
# the PLAN and --fleet=<fleet>), for a run against a real koto; the eval's own
# /execute then attaches to it. Without --open the session must already be
# there, or the koto on PATH must not need it (a test's context stub).
# plan-to-tasks.sh needs a shirabe binary for an outline PLAN: SHIRABE_BIN,
# else the one on PATH.
#
# Exit codes: 0 seeded; 1 a write failed (named on stderr); 64 usage error.
set -uo pipefail

PROG=seed-record
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT=$(CDPATH='' cd "$HERE/../../../.." && pwd) || exit 64
SCRIPTS="$ROOT/skills/execute/scripts"

usage() {
    echo "$PROG: $*" >&2
    echo "usage: seed-record.sh <scenario> --session <name> --plan <PLAN> --branch <branch> --head <sha> [--open]" >&2
    exit 64
}

[ $# -ge 1 ] || usage "a scenario is required"
SCENARIO="$1"; shift
SEED="$HERE/scenarios/$SCENARIO/seed.json"
[ -f "$SEED" ] || usage "no seed.json for scenario [$SCENARIO]"
SESSION=""; PLAN=""; BRANCH=""; HEAD=""; OPEN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session|--plan|--branch|--head)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$1" in
                --session) SESSION="$2" ;;
                --plan) PLAN="$2" ;;
                --branch) BRANCH="$2" ;;
                --head) HEAD="$2" ;;
            esac
            shift 2 ;;
        --open) OPEN=1; shift ;;
        *) usage "unknown argument [$1]" ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$PLAN" ] && [ -n "$BRANCH" ] && [ -n "$HEAD" ] || usage "--session, --plan, --branch and --head are required"

FLEET=$(jq -r '.fleet' "$SEED") || exit 1
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT

if [ "$OPEN" -eq 1 ]; then
    d=$(bash "$ROOT/scripts/koto-open.sh" --alloc-dir) || { echo "$PROG: koto-open.sh --alloc-dir failed" >&2; exit 1; }
    jq -cn --arg p "$PLAN" --arg f "--fleet=$FLEET" '[$p, "--auto", $f]' > "$d/tokens.json"
    bash "$SCRIPTS/execute-open.sh" "$d/tokens.json" >"$TMP/open.out" 2>&1 \
        || { echo "$PROG: execute-open.sh: $(cat "$TMP/open.out")" >&2; exit 1; }
fi

bash "$ROOT/scripts/fleet-id.sh" set "$SESSION" "$FLEET" </dev/null >/dev/null 2>"$TMP/err" \
    || { echo "$PROG: fleet-id.sh set: $(cat "$TMP/err")" >&2; exit 1; }

while IFS=$'\t' read -r repo pr branch; do
    [ -n "$repo" ] || continue
    [ "$branch" = "@BRANCH@" ] && branch="$BRANCH"
    bash "$SCRIPTS/held/held-record.sh" --repo "$repo" --pr "$pr" --branch "$branch" --fleet "$FLEET" \
        </dev/null >/dev/null 2>"$TMP/err" \
        || { echo "$PROG: held-record.sh $repo#$pr: $(cat "$TMP/err")" >&2; exit 1; }
done <<EOF
$(jq -r '.held[] | [.repo, (.pr | tostring), .branch] | @tsv' "$SEED")
EOF

jq -e 'has("run")' "$SEED" >/dev/null || exit 0

NODES=$(bash "$ROOT/skills/plan/scripts/plan-to-tasks.sh" "$PLAN" 2>"$TMP/err" </dev/null \
    | jq -c '[.[] | {name, kind: (.vars.NODE_KIND // "pr"), repo: (.vars.REPO // ""), waits_on}]') \
    || { echo "$PROG: plan-to-tasks.sh $PLAN: $(cat "$TMP/err")" >&2; exit 1; }
jq -c --argjson n "$NODES" '{"run/setup": {store: "github", coordination_pr: 10, repos: .run.repos,
    mode: "coordinated", nodes: $n, run_lines: {}}}' "$SEED" > "$TMP/doc.json" || exit 1
bash "$SCRIPTS/run-record.sh" setup --session "$SESSION" --json "$TMP/doc.json" </dev/null >/dev/null 2>"$TMP/err" \
    || { echo "$PROG: run-record.sh setup: $(cat "$TMP/err")" >&2; exit 1; }
jq -c --arg h "$HEAD" '.run.nodes[] | {("run/node/" + .node): {repo, pr,
    head: (if .head == "@HEAD_SHA@" then $h else .head end)}}' "$SEED" > "$TMP/nodes" || exit 1
while IFS= read -r one; do
    printf '%s' "$one" > "$TMP/doc.json"
    bash "$SCRIPTS/run-record.sh" push --session "$SESSION" --json "$TMP/doc.json" </dev/null >/dev/null 2>"$TMP/err" \
        || { echo "$PROG: run-record.sh push: $(cat "$TMP/err")" >&2; exit 1; }
done < "$TMP/nodes"
exit 0
