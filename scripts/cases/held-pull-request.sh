#!/usr/bin/env bash
# held-pull-request.sh -- the script cases for holding one pull request from a
# unit's first step to its merge.
#
# Usage: scripts/cases/held-pull-request.sh take | publish | adopt | plan | work-on | deliver
#
#   take     skills/execute/scripts/held/held-take_test.sh: the take at a
#            skill's first step, for a free unit (its draft opened on
#            docs/<topic>), one the fleet holds (reused, nothing opened), one
#            that withdrew to a lower-numbered claim, another's claim, a claim
#            the fleet can't tell is its own, and the setting off; with the
#            held-read, held-open, held-check and release cases beside it.
#   publish  skills/scope/scripts/publish-scoping-pr_test.sh: /scope's
#            publish pushes to the held pull request and rewrites its body
#            with the closing line kept, never creating one; none recorded,
#            a withdrawal and a rebase conflict each stop before any push.
#   adopt    skills/execute/scripts/held/held-branch_test.sh: /execute adopts
#            the held branch /scope published, and the whole flow from the
#            take to /execute's push makes exactly one gh pr create.
#   plan     skills/execute/scripts/held-plan-flow_test.sh: a two-repository
#            coordinated plan held as one pull request; each node pull
#            request joins its plan entry, and the held pull request is
#            marked ready and merges only after every node pull request.
#   deliver  skills/deliver/scripts/deliver-open_test.sh: /deliver takes
#            --issue= and records it for the scope leg to hand on.
#   work-on  skills/work-on/scripts/held-pr-push_test.sh: /work-on's
#            pr_creation pushes to and readies the held pull request its
#            setup took, never creating one.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. SHIRABE_BIN, when set, is put first on PATH, because the
# publish suite's coordinated cases run `shirabe validate`.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 1 ] || { echo "usage: held-pull-request.sh take | publish | adopt | plan | work-on | deliver"; exit 2; }
ROOT="$(dirname "$0")/../.."
[ -z "${SHIRABE_BIN:-}" ] || PATH="$(dirname "$SHIRABE_BIN"):$PATH"
case "$1" in
    take) exec bash "$ROOT/skills/execute/scripts/held/held-take_test.sh" ;;
    publish) exec bash "$ROOT/skills/scope/scripts/publish-scoping-pr_test.sh" ;;
    adopt) exec bash "$ROOT/skills/execute/scripts/held/held-branch_test.sh" ;;
    plan) exec bash "$ROOT/skills/execute/scripts/held-plan-flow_test.sh" ;;
    work-on) exec bash "$ROOT/skills/work-on/scripts/held-pr-push_test.sh" ;;
    deliver) exec bash "$ROOT/skills/deliver/scripts/deliver-open_test.sh" ;;
    *) echo "usage: held-pull-request.sh take | publish | adopt | plan | work-on | deliver"; exit 2 ;;
esac
