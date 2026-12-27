#!/usr/bin/env bash
# session-role.sh -- is this koto session a root run, or a child of a batch?
# Part of the work-on skill
#
# Prints `root` or `child` for a koto session name: whether a /work-on run was
# invoked directly or materialized as a child of /execute's `spawn_and_await`.
# Its callers are scripts/run-close.sh, which asks whether the closing check is
# this run's, and ci_pass_counting's `is_root` gate in work-on.md, which passes
# only on exactly `root`, sending a root to the cascade and a `child` answer
# to done. A non-zero exit from this script is no answer at all: the gate
# exits 2 and ci_pass_counting holds.
#
# A caller asks this script rather than re-deriving the answer:
#
#   role=$("${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/session-role.sh" "$WF")
#   [ "$role" = root ] && ...
#
# (Lower case on purpose: SKILL.md resolves no ROLE, and
# terminal-retention_test.sh fails on the word there, since the retention rule
# must not depend on a session's role.)
#
# TEST POSITIVELY FOR `root`. The fail-safe below holds only for a caller that
# does. On a usage error this exits 2 having printed NOTHING to stdout, so a
# caller written as `[ "$role" = child ] || treat-as-root` reads an empty string
# as "not child" and takes the root branch -- cascading from a session whose
# role was never determined, which is the one outcome the fail-safe exists to
# prevent. Anything that is not exactly `root` is `child`.
#
# From a work-on.md state directive, call it with koto's own session name:
#
#   ${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/session-role.sh {{SESSION_NAME}}
#
# The agent's shell expands ${CLAUDE_PLUGIN_ROOT}, since a directive is prose the
# agent reads; koto substitutes {{SESSION_NAME}} before the agent sees it. A
# {{KEY}} reference resolves when it names a declared `variables:` entry, a
# `capture_stdout_as` capture, or one of the two reserved runtime names
# (SESSION_NAME, SESSION_DIR), and fails template compilation otherwise -- so
# {{SESSION_NAME}} needs no declaration. work-on.md declares PLUGIN_ROOT, so
# {{PLUGIN_ROOT}} would resolve here too; the shell form is used because the
# agent's shell has it. A command koto itself runs (a gate or default_action,
# where there is no agent shell) has to use {{PLUGIN_ROOT}}.
#
# Usage:
#   session-role.sh <session-name>
#
# Exit codes:
#   0 -- a role was determined and printed
#   2 -- usage error (no session name, or more than one argument); nothing is
#        printed to stdout, so see the positive-test rule above
#
# ---------------------------------------------------------------------------
# The signal: koto's own parentage field, not the shape of the name
# ---------------------------------------------------------------------------
#
# koto records parentage explicitly. A session's state-file header carries
# `parent_workflow`, set from the parent when the session is created as a child
# and left unset on a root `koto init`, and koto's own code treats its absence
# as the definition of a root. `koto session list` emits it per session, keyed
# by `id`, which is how a shell reads it.
#
# koto also composes a child's id as `<parent>.<task>`, so a dot in the name
# usually means a child. That shape is NOT the test here, because it is unsound
# in both directions:
#
#   false negative -- koto supports non-composed children created through
#                     `koto init --parent`. Such a child has no dot, would read
#                     as a root, and would then run the cascade.
#   false positive -- nothing validates a session name against dots. A root
#                     whose caller chose a name containing one would read as a
#                     child and silently skip the cascade it owns.
#
# `koto session list` is used rather than `koto workflows` because it is the
# surface whose documented contract is "all sessions": `koto workflows`
# describes itself as listing the workflows "in the current directory", and a
# session whose execution anchor differs from the caller's cwd must not fall
# through to the unknown branch below. Both read the same flat session store
# today, so this is a choice of the contract that will keep holding rather than
# a workaround for a difference that exists now. `koto status` does not emit the
# field at all, so it is not a candidate.
#
# ---------------------------------------------------------------------------
# Which way it fails
# ---------------------------------------------------------------------------
#
# When the lookup cannot produce an answer -- koto absent, no jq, the session
# not listed -- this reports `child` and says why on stderr. That direction is
# chosen from the cost of each mistake at ci_monitor, where the answer routes
# the completion cascade:
#
#   a root misread as a child stops at done without cascading. Its pull request
#   has landed and the chain is left unfinalized, which the lifecycle-chain
#   check reports and a later run can finish.
#
#   a child misread as a root cascades a PLAN its siblings are still working
#   from, and may delete it under them.
#
# So an unknown answer takes the recoverable failure, loudly.
#
# ---------------------------------------------------------------------------
#
# It once also decided terminal-tick retention (#360); koto 0.14.0 made the flag
# safe on a child, and every tick now carries it (#439). If koto changes how it
# records parentage, this file is the one place that changes, and
# skills/work-on/scripts/ci-monitor-role_test.sh describes the behaviour
# ("a child classifies as child") rather than the mechanism, so the tests
# survive that swap.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

if [ "$#" -ne 1 ] || [ -z "${1:-}" ]; then
    echo "usage: session-role.sh <session-name>" >&2
    exit 2
fi

SESSION="$1"

unknown() {
    echo "session-role.sh: cannot determine the role of '$SESSION' ($1);" \
         "reporting child, which skips the cascade rather than risk" \
         "cascading a PLAN other children are still using" >&2
    echo child
    exit 0
}

# Nothing below discards a diagnostic. The probes test only the exit status of a
# shell builtin that produces no output, and both tools are left free to write to
# stderr: a caller who lands on the `unknown` branch needs the tool's own reason
# for it, and references/tool-diagnostic-discards.md is exactly the policy that a
# fallback entered silently is a failure nobody sees.
if ! command -v koto >/dev/null 2>&1; then
    unknown "the koto CLI is not on PATH"
fi
if ! command -v jq >/dev/null 2>&1; then
    unknown "jq is not on PATH"
fi

if ! LISTING=$(koto session list); then
    unknown "the session listing could not be read"
fi
[ -n "$LISTING" ] || unknown "the session listing was empty"

# A session listed without the field and one carrying it as null both mean root.
# A session absent from the listing yields no output, which is the unknown case.
ROLE=$(printf '%s' "$LISTING" | jq -r --arg s "$SESSION" '
    map(select(.id == $s))
    | if length == 0 then empty
      elif (.[0].parent_workflow // null) == null then "root"
      else "child"
      end
')

case "$ROLE" in
    root|child) echo "$ROLE" ;;
    *)          unknown "session not found in koto session list" ;;
esac
