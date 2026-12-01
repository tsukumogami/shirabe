#!/usr/bin/env bash
# check-ci-layout.sh -- fail a workflow directory whose layout breaks a rule
# the pull-request CI depends on.
#
# The rules, each one a function in the Python below (see CHECKS there; a new
# rule is a new function added to that list):
#
#   - concurrency-block: every workflow whose triggers include pull_request or
#     pull_request_target carries, at the top level and verbatim,
#
#       concurrency:
#         group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}
#         cancel-in-progress: ${{ github.event_name == 'pull_request' }}
#
#     so a newer push to a pull request cancels the run it supersedes, and a
#     run of any other event has a group of its own and is never cancelled or
#     displaced. The fallback is the run ID, not the commit: a group holds one
#     running and one pending run, so a push run and a scheduled or dispatched
#     run on one commit must not share one.
#
#     macos-floor-watchdog.yml is the only exception. Its runs on main share
#     one group on purpose, so two can't both dispatch and a newer pending run
#     replaces an older one. It must carry its own block instead, which
#     cancels only its pull-request dry run:
#
#       concurrency:
#         group: ${{ github.workflow }}-${{ github.event_name == 'pull_request' && github.ref || 'main' }}
#         cancel-in-progress: ${{ github.event_name == 'pull_request' }}
#
#   - concurrency-sha: no concurrency block, workflow-level or job-level, in
#     any workflow names github.sha.
#
#   - reusable-concurrency: a workflow with a workflow_call trigger has no
#     concurrency block. Inside a called workflow github.workflow is the
#     caller's name, so the same block in caller and callee is one group and
#     the callee would wait on, or cancel, its own caller. Such a file is not
#     asked for the pull-request block either, whatever else triggers it.
#
#   - unique-names: no two workflow files have the same `name:`. The group is
#     keyed on the name, so two files sharing one would cancel each other's
#     runs. A file with no `name:` is known to GitHub by its path, which is
#     what is compared.
#
# Usage: scripts/check-ci-layout.sh [<workflows-dir>]
#        (default: .github/workflows/ of this repository)
#
# Requires mikefarah yq v4 (to read the YAML) and python3.
#
# Exit codes:
#   0 -- no violations
#   1 -- one or more violations, each printed as "<file>: <rule>: <what>"
#   2 -- a workflow could not be read, the directory is missing or holds no
#        workflow, or a prerequisite is missing

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

command -v yq >/dev/null 2>&1 || { echo "check-ci-layout: yq (mikefarah v4) is required" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "check-ci-layout: python3 is required" >&2; exit 2; }

if [ $# -gt 1 ]; then
    echo "usage: check-ci-layout.sh [<workflows-dir>]" >&2
    exit 2
fi
DIR="${1:-$REPO_ROOT/.github/workflows}"
if [ ! -d "$DIR" ]; then
    echo "check-ci-layout: no such directory: $DIR" >&2
    exit 2
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/check-ci-layout.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# One "<file name><TAB><raw path><TAB><parsed JSON path>" line per workflow.
: >"$T/index.tsv"
n=0
for wf in "$DIR"/*.yml "$DIR"/*.yaml; do
    [ -f "$wf" ] || continue
    n=$((n + 1))
    if ! yq -o=json '.' "$wf" >"$T/$n.json" 2>"$T/yq.err"; then
        echo "check-ci-layout: could not read $wf: $(cat "$T/yq.err")" >&2
        exit 2
    fi
    printf '%s\t%s\t%s\n' "$(basename "$wf")" "$wf" "$T/$n.json" >>"$T/index.tsv"
done
if [ "$n" -eq 0 ]; then
    echo "check-ci-layout: no workflow in $DIR" >&2
    exit 2
fi

python3 - "$T/index.tsv" <<'PY'
import json
import sys

GROUP = "${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}"
CANCEL = "${{ github.event_name == 'pull_request' }}"
# The one pull-request workflow with a block of its own; the header says why.
EXCEPTION = "macos-floor-watchdog.yml"
EXCEPTION_GROUP = (
    "${{ github.workflow }}-${{ github.event_name == 'pull_request' && github.ref || 'main' }}")


def block_text(group):
    return f"concurrency:\n  group: {group}\n  cancel-in-progress: {CANCEL}\n"


def indented(text):
    return "".join("    " + line + "\n" for line in text.splitlines())


def triggers(wf):
    on = wf.get("on")
    if isinstance(on, str):
        return {on}
    if isinstance(on, (list, dict)):
        return set(on)
    return set()


def concurrency_blocks(wf):
    """(where, block) for the workflow-level block and each job's."""
    if "concurrency" in wf:
        yield "the workflow", wf["concurrency"]
    for job_name, job in (wf.get("jobs") or {}).items():
        if isinstance(job, dict) and "concurrency" in job:
            yield f"job {job_name}", job["concurrency"]


def check_concurrency_block(workflows):
    for name, raw, wf in workflows:
        on = triggers(wf)
        if "workflow_call" in on or not on & {"pull_request", "pull_request_target"}:
            continue
        group = EXCEPTION_GROUP if name == EXCEPTION else GROUP
        want = block_text(group)
        # Parsed, so the block is the workflow's own top-level key and nothing
        # else is in it; raw, so the text is the one copy, byte for byte.
        parsed = wf.get("concurrency") == {"group": group, "cancel-in-progress": CANCEL}
        verbatim = ("\n" + raw).find("\n" + want) != -1
        if parsed and verbatim:
            continue
        if "concurrency" not in wf:
            what = "the workflow runs on a pull request and has no workflow-level concurrency block"
        else:
            what = "the workflow-level concurrency block is not the expected one"
        if name == EXCEPTION:
            what += "; this file is the named exception and carries its own block, verbatim:"
        else:
            what += "; it must carry this block, verbatim:"
        yield name, "concurrency-block", what + "\n" + indented(want).rstrip("\n")


def check_concurrency_sha(workflows):
    for name, _raw, wf in workflows:
        for where, block in concurrency_blocks(wf):
            if "github.sha" in json.dumps(block):
                yield (name, "concurrency-sha",
                       f"the concurrency block of {where} names github.sha; a push run and a "
                       "scheduled or dispatched run on one commit would share a group, so "
                       "fall back to github.run_id")


def check_reusable_concurrency(workflows):
    for name, _raw, wf in workflows:
        if "workflow_call" not in triggers(wf):
            continue
        for where, _block in concurrency_blocks(wf):
            yield (name, "reusable-concurrency",
                   f"the workflow has a workflow_call trigger and {where} has a concurrency "
                   "block; a called workflow sees its caller's github.workflow, so the block "
                   "would share the caller's group. Remove it: the caller carries the block")


def check_unique_names(workflows):
    seen = {}
    for name, _raw, wf in workflows:
        title = wf.get("name")
        # GitHub names a workflow with no `name:` by its path.
        title = str(title) if title not in (None, "") else f".github/workflows/{name}"
        seen.setdefault(title, []).append(name)
    for title, files in seen.items():
        if len(files) < 2:
            continue
        for name in files:
            others = ", ".join(f for f in files if f != name)
            yield (name, "unique-names",
                   f"the workflow is named \"{title}\", and so is {others}; concurrency "
                   "groups are keyed on the name, so the two would cancel each other's runs")


# Every rule: a function taking the list of (file name, raw text, parsed
# workflow) and yielding (file name, rule, what is wrong).
CHECKS = [
    check_concurrency_block,
    check_concurrency_sha,
    check_reusable_concurrency,
    check_unique_names,
]

workflows = []
with open(sys.argv[1], encoding="utf-8") as index:
    for line in index:
        name, raw_path, json_path = line.rstrip("\n").split("\t")
        with open(raw_path, encoding="utf-8") as fh:
            raw = fh.read()
        with open(json_path, encoding="utf-8") as fh:
            wf = json.load(fh)
        if not isinstance(wf, dict):
            print(f"check-ci-layout: {name} is not a workflow (no top-level mapping)",
                  file=sys.stderr)
            sys.exit(2)
        workflows.append((name, raw, wf))

violations = [v for check in CHECKS for v in check(workflows)]
for name, rule, what in violations:
    print(f"{name}: {rule}: {what}")
if violations:
    sys.exit(1)
print(f"check-ci-layout: {len(workflows)} workflows, layout rules hold")
PY
