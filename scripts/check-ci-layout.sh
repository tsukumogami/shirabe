#!/usr/bin/env bash
# check-ci-layout.sh -- fail a tree whose CI layout breaks a rule the
# pull-request CI depends on.
#
# The rules, each one a function in the Python below (see CHECKS there; a new
# rule is a new function added to one of the two lists).
#
# Rules on the workflow files alone:
#
#   - concurrency-block: every workflow whose triggers include pull_request
#     carries, at the top level and verbatim,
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
#     A workflow triggered by pull_request_target and not by pull_request is
#     not asked for the block. Its event name is never `pull_request`, so the
#     block would never cancel: the pull request's runs would queue in one
#     group, and a third arrival would displace the pending one without a
#     word. No such workflow exists here; the one that comes first has to
#     bring a block of its own and a rule for it.
#
#     A workflow triggered by both fails whatever it carries. The block would
#     put its pull_request_target runs in the pull request's group, where
#     they are never cancelled: they queue behind the pull_request runs and
#     displace each other, as above. Without the block its pull_request runs
#     are never superseded. So the two events go in two files.
#
#     Three files are named exceptions (EXCEPTION_GROUPS and
#     CALLED_EXCEPTION_GROUPS in the Python below). Each must carry its own
#     block instead, verbatim.
#
#     macos-floor-watchdog.yml: its runs on main share one group on purpose,
#     so two can't both dispatch and a newer pending run replaces an older
#     one. Its block cancels only its pull-request dry run:
#
#       concurrency:
#         group: ${{ github.workflow }}-${{ github.event_name == 'pull_request' && github.ref || 'main' }}
#         cancel-in-progress: ${{ github.event_name == 'pull_request' }}
#
#     ci-static-base-change.yml starts on every edit of a pull request and
#     works only when the edit set a new base. Under the standard block an
#     edit to the text would cancel the run a new base started, so only a new
#     base takes the pull request's group:
#
#         group: ${{ github.workflow }}-${{ github.event.changes.base && github.event.pull_request.number || github.run_id }}
#
#     ci-static.yml, which that file reaches by a call: a called run has the pull
#     request's number too, so under the standard block it and a push's run
#     would cancel each other. With a new base it groups on its run ID:
#
#         group: Static checks-${{ !github.event.changes.base && github.event.pull_request.number || github.run_id }}
#
#     ci-static.yml needs this only because it has a workflow_call trigger;
#     without one it is held to the standard block.
#
#   - concurrency-sha: no concurrency block, workflow-level or job-level, in
#     any workflow names github.sha. The rule covers every workflow, not only
#     the ones a pull request triggers: a push run and a scheduled or
#     dispatched run on one commit share a SHA-keyed group whatever triggers
#     the file, and no workflow here needs the commit in its group.
#
#   - job-concurrency: in a workflow a pull request triggers, no job has a
#     concurrency block whose group is the workflow-level group. The run
#     holds that group for as long as it lasts, so its own job would wait on
#     it and never start. The two groups are compared with their white space
#     removed, so the same expression spaced another way is still caught; a
#     group written as a different expression of the same value is not.
#
#   - reusable-concurrency: in a workflow with a workflow_call trigger, no
#     concurrency block's group names github.workflow. Inside a called
#     workflow github.workflow is the caller's name, so the same block in
#     caller and callee is one group and the callee would wait on, or
#     cancel, its own caller. Such a file writes its own `name:` out
#     instead. One a pull request also triggers carries, at the top level
#     and verbatim, the pull-request block with that name in place of
#     `${{ github.workflow }}`:
#
#       concurrency:
#         group: <its name:>-${{ github.event.pull_request.number || github.run_id }}
#         cancel-in-progress: ${{ github.event_name == 'pull_request' }}
#
#     so its own runs are grouped exactly as the plain block groups them
#     (ci-static.yml has a block of its own, under concurrency-block).
#
#   - reusable-calls: a job that calls one of this repository's workflows
#     (`uses: ./.github/workflows/<file>`) passes no `secrets: inherit`, and
#     when it declares `permissions:` of its own they are exactly the scopes
#     the called file declares, its workflow-level and job-level scopes
#     together (the higher level where two name one scope). A called
#     workflow's token can't exceed its caller's, so less would fail the
#     callee's steps, and more would be held for nothing. This holds in
#     every workflow, and such a job is not held to the permissions rule
#     below; one with no `permissions:` of its own still is.
#
#   - unique-names: no two workflow files have the same `name:`. The group is
#     keyed on the name, so two files sharing one would cancel each other's
#     runs. A file with no `name:` is known to GitHub by its path, which is
#     what is compared.
#
#   - macos-time-limit: every job that can run on macOS has a
#     `timeout-minutes` of its own, a whole number below 360 and not an
#     expression. Without a limit
#     GitHub lets a hung job run for 360 minutes, and it holds one of the few
#     macOS runners all that time. A job can run on macOS when its `runs-on`
#     names a macOS runner, or takes its value from a matrix or a workflow
#     input that does: an input's default, its options, or what a workflow
#     here passes for it, also through an input of its own. A `runs-on` read
#     from a job output, a variable or another value this file doesn't show
#     counts too, and so does a runner that names no system, such as a group
#     with no labels, since nothing here says it isn't macOS. Each value
#     `runs-on` can take is judged on its own, so one that names Linux doesn't
#     answer for another. From a matrix those are the items of the key it
#     names and what `include` entries set that key to; the other keys don't
#     count, and neither does a group's name. A key or an `include` written as
#     an expression counts as possibly macOS. So does any expression in
#     `runs-on` but a plain `matrix.key`, `matrix.key.field` or `inputs.name`,
#     or an input read as a JSON array when it starts with `[`. Callers in
#     other repositories aren't seen: a job
#     that takes its runner from an input and passes here can still get a
#     macOS runner from one of them, so validate-docs.yml and pr-body.yml set a
#     limit although this rule doesn't ask for it. A job that calls
#     a workflow has no runner and takes no limit; the called workflow's jobs
#     are held to the rule. Set a limit well above the slowest passing run, on
#     Linux too when the matrix has it: the macOS runners vary a lot, and a
#     limit that is too low stops a healthy job. GitHub ends a job at its limit
#     as `cancelled`, not as failed, which some scripts here overlook
#     (shirabe#3211).
#
# Rules on the whole tree, which read the suite lists (scripts/ci/*.list, in
# the format scripts/lib/suite-run.sh defines and through its parser, so a
# list `run-suites.sh --list` accepts is accepted here) and the record of
# what every pull-request job ran on before the jobs were merged
# (scripts/ci/former-filters.tsv; scripts/check-former-filters.sh holds it):
#
#   - suite-coverage: every *_test.sh in the tree is run by something,
#     wherever it sits (hooks/, a skill's directory outside scripts/, any
#     directory added later). Directories whose names start with a dot, and
#     `target` and `node_modules`, are not searched: they hold no suite of
#     this repository's. What runs a suite: a suite list entry whose command
#     names it; the skill
#     gate, which runs each skills/<skill>/scripts/<name>_test.sh, as long as
#     a workflow step or a list entry runs scripts/skill-gate.sh; a
#     scripts/bash-floor/*.list that names it and whose `workflow:` file
#     exists; or, while the former workflows are still there, a workflow
#     step's `run:` that names it. Deleting a workflow, or dropping a suite
#     from a list entry, without moving the suite fails here, naming it.
#
#   - recorded-job: every row of the record is still answered for. Either the
#     workflow file exists and has the job, or a list entry carries its name:
#     the job's identifier, or `<workflow file stem>/<job>` (required when two
#     recorded workflows have a job of that name), or, for a job whose suites
#     the skill gate now runs, a row of scripts/ci/skill-paths.tsv names it
#     as `<workflow file stem>/<job>` while a workflow runs the gate. A
#     renamed or deleted job with none of these fails. A job that became several entries (one per matrix
#     leg, say) names them `<name>@<part>`: an entry carries the name before
#     its first `@`, and every rule below holds each such entry to the row.
#
#   - skill-paths: scripts/ci/skill-paths.tsv, the table the skill gate's
#     suites part selects skills by, holds what it replaced. Each row's skill
#     is a directory under skills/, with one row at most; its runner is `-`
#     or a file of the tree; each job it names is in the record (a jobs
#     field of `-` names none, for a skill no workflow of its own ran); its globs
#     are no narrower than the recorded pull_request filter of every job it
#     names (and the push filter where that differs), compared as list-paths
#     compares an entry; and every workflow that runs scripts/skill-gate.sh
#     starts on each of the row's globs, on a pull request and, when a named
#     job was recorded as running on a push, on a push too, so no row selects
#     by a path the gate never starts on. A table with rows and no workflow
#     that runs the gate fails.
#
#   - list-paths: a list entry that carries a recorded job's name has paths no
#     narrower than the recorded pull_request filter: each recorded glob is
#     matched by one of the entry's globs (`*` crosses `/`, as in the runner),
#     and a recorded `*` needs `*`. A recorded push filter that differs from
#     the pull_request one is held the same way: an entry has one paths
#     field, so it covers both. A recorded path with no glob characters
#     that names no file in the tree is covered: the file it filtered on is
#     gone. A recorded glob is held to the rule whether or not anything
#     matches it. An entry under any other name is not
#     compared with anything: the record holds a filter per job, not per
#     suite, so there is no recorded filter to hold such an entry to. What
#     keeps a former filter from being lost is recorded-job, which requires
#     an entry under the job's name for every job that is gone. A suite moved
#     from that entry to one under another name, with narrower paths, is not
#     caught here.
#
#   - list-events: a list entry that carries a recorded job's name lists
#     every event the record gives the job (pr, push, schedule, dispatch).
#     And a list's entries run somewhere: a workflow step's `run:` names the
#     list, and the workflows that do trigger, between them, on every event
#     an entry of the list names. A list no workflow runs fails, as does an
#     entry for an event none of them starts on.
#
#   - list-conditions: a list entry that carries a recorded job's name keeps
#     the conditions the record gives the job. `ready-only` on an entry is
#     allowed only when the job was recorded `draft-skip`: the entry would
#     otherwise skip the draft pull requests the job ran on. A job recorded
#     with a macOS leg (`macos-ready-only`, `macos-off-pr`) keeps it only in
#     its own workflow so far, so an entry for such a job passes while that
#     workflow still has the job, with a macOS runner, and fails once it is
#     gone. The change that moves those legs teaches this rule where they
#     went. A koto pin (`koto-pin=floor`, `koto-pin=releases`) is kept the
#     same way while the workflow has the job; once the job is gone, the
#     entry carries the pin itself: its command names the pin's variable
#     (KOTO_FLOOR_RELEASE, KOTO_RELEASES), and a job that runs the list sets
#     the pin up, by the test scripts/check-former-filters.sh records the
#     condition with. An entry that drops either half fails.
#
#   - permissions: a pull-request workflow's job the record does not hold (a
#     job added since) declares `permissions:`, on the job or on the workflow,
#     and what is in effect depends on what the job runs:
#
#       - a job that runs a suite list, meaning one with a step whose `run:`
#         calls `run-suites.sh ... --list`, is a merged job: it stands in for
#         several former jobs, and it has exactly `contents: read`, so merging
#         them gains no privilege. It may add `statuses: read` and
#         `checks: read`, which it needs to read the local sign-offs that let
#         it skip entries, and `issues: read`, which the disabled-case check
#         needs (MERGED_EXTRA_READ in the Python below), and nothing else: no
#         write scope and no other read scope. Other steps
#         beside the list run change nothing: the job is still held to that.
#
#       - any other job is a new workflow's own, and may need to read more
#         than the tree. Each scope it declares is `read` or `none`, and a
#         scope at `read` is one of READ_SCOPES in the Python below (contents,
#         actions, statuses, checks, pull-requests). A `write` scope, a scope
#         at `read` that the list does not name, or a bare string such as
#         `write-all` or `read-all` fails, naming the scope. A job that needs
#         another scope to read adds its name to that list, in a change a
#         reviewer sees.
#
#     A job with no `permissions:` on the job or the workflow fails in both
#     cases: it would get the repository's default token. A job that calls
#     one of this repository's workflows and declares `permissions:` of its
#     own is reusable-calls' instead.
#     cancel-closed-pr-macos-runs.yml and macos-floor-watchdog.yml need write
#     scopes and are left out.
#
#   - filter-matches: every `paths` and `paths-ignore` filter of every
#     workflow matches a tracked file. One that matches nothing starts
#     nothing, and no check goes red to say so. Filters are read by GitHub's
#     rules: `*` stops at `/` and `**` doesn't, `**/` may match no directory
#     at all, `?` is none or one and `+` one or more of the plain character
#     before it, `[]` is one letter or digit of a set, and a filter with a
#     leading `!` takes files out again. Those are the forms GitHub's "Filter
#     pattern cheat sheet" states for paths. A filter that uses the characters
#     any other way (a backslash, `[!a]`, `[ab]+`, `*?`, a `!` under
#     `paths-ignore`) fails, since what it matches would be a guess. A filter
#     whose every file a later `!` filter takes out fails too, and so does a
#     `paths` list of `!` filters alone, since neither starts anything.
#     "Tracked" is git's index, so `git add` a new file before running this;
#     a tree with no `.git` (the suite's) is read from disk.
#
#     A filter that has to name a file that isn't in the tree has a row in
#     scripts/ci/filter-exemptions.tsv with its reason. A row whose filter is
#     gone from its workflow, or matches a file by now, fails.
#
#   - filter-directory: a filter whose last part has a single `*` doesn't stop
#     at a directory it seems to name. `dir/held*` matches dir/held-plan.sh
#     and nothing under dir/held/, so a change there would start nothing. It
#     fails when it matches a directory's path, unless every tracked file
#     under that directory is matched by some filter of the same list. A `!`
#     filter counts: `!dir/held/**` says the directory is left out on purpose,
#     so this rule needs no exemption row. A `!` filter isn't held to the rule
#     itself, since stopping early there costs no start. Under `paths-ignore`, where a `!`
#     can't be judged, name the files one by one instead.
#
#   - filter-pairs: a workflow that starts on a pull request and on a push to
#     main has the same path filters for both. A merge cancels the pull
#     request's unfinished macOS jobs, and the run on main makes up for them,
#     so a path only the pull request has can end with no finished run at all.
#     A path only the push has goes red after the merge instead of before it.
#     What counts:
#
#       - Comments, repeats and the order of the filters don't. A `!` filter
#         does, and so does its place: which filters come before it and which
#         after decides what it takes out.
#       - A push with no path filter passes whatever the pull request has,
#         since every merge starts it.
#       - A push with a filter fails when the pull request has none, or when
#         one has `paths` and the other `paths-ignore`.
#       - A push that names only tags, or branches without main, is no push to
#         main, so there is no pair.
#
#     A difference that has to stay has a row in
#     scripts/ci/path-pair-exemptions.tsv with its reason. A row for a
#     difference that is gone fails.
#
#   - gate-floors: the coordinate and work-on floor lists' own jobs start on a
#     push to main only when their setup changes, because the skill gate's push
#     run runs the same suites on macOS (shirabe#3348). For each of the two
#     (GATE_FLOORS in the Python below):
#
#       - Every suite on the list is one the gate runs for that skill,
#         skills/<skill>/scripts/<name>_test.sh, or one that such a suite
#         starts (`wrapped`, whose wrapper has to name it), or a named
#         exception. A workflow that runs the gate's suites on macOS starts on
#         a push to main that changes the suite.
#       - The list's `workflow:` starts on a push to main that changes the
#         list, scripts/check-bash-floor.sh, scripts/ci/declared-skips.tsv or
#         the workflow itself, the action.yml of any action of this repository
#         its jobs use, any file in `reads`, which a suite sources or checks
#         and the gate doesn't select the skill on, and any file of an exception:
#         the suite, what it tests and what it sources. An exception for a
#         suite that isn't on the list fails.
#       - The gate's workflow starts on a push to main and runs the suites on
#         macOS there. The job that calls the floor on `skill-gate` with
#         SKILL_GATE_PART `suites` has a macOS leg on a push, which its
#         `runs-on`, or its matrix's `os`, has to show as a list or as a value
#         that only a pull request narrows. The job and the jobs it needs have
#         no `if:`, since a skipped one skips those behind it, and the step has
#         none but `runner.os == 'macOS'`. An earlier step with no `if:` writes
#         SKILL_GATE_BASE from github.event.before, and nothing overrides it:
#         with no base the gate selects no suite and passes.
#       - No two push runs of the gate's workflow share a concurrency group:
#         its own group is the run ID on a push, and no job has a block. In a
#         shared group a second merge would cancel or displace the first one's
#         macOS run, and nothing else runs these suites before the daily floor.
#
# Usage: scripts/check-ci-layout.sh
#            every rule, on this repository
#        scripts/check-ci-layout.sh --root <dir>
#            every rule, on the tree at <dir> (for tests)
#        scripts/check-ci-layout.sh <workflows-dir>
#            the rules on the workflow files alone, on that directory
#
# Requires mikefarah yq v4 (to read the YAML) and python3.
#
# Exit codes:
#   0 -- no violations
#   1 -- one or more violations, each printed as "<file>: <rule>: <what>"
#   2 -- usage; a workflow, a suite list, the record or a table could not be
#        read or is malformed (a list line `run-suites.sh --list` would refuse, a file
#        of several YAML documents, `jobs` that is not a mapping); the
#        directory is missing or holds no workflow; or a prerequisite is
#        missing. One line names the file.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

command -v yq >/dev/null 2>&1 || { echo "check-ci-layout: yq (mikefarah v4) is required" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "check-ci-layout: python3 is required" >&2; exit 2; }

usage() {
    echo "usage: check-ci-layout.sh [--root <dir> | <workflows-dir>]" >&2
    exit 2
}

# ROOT is the tree the whole-tree rules read; empty when only a workflow
# directory was given, and those rules are left out.
ROOT=$REPO_ROOT
case "${1:-}" in
    --root)
        [ $# -eq 2 ] || usage
        ROOT=$2
        DIR="$ROOT/.github/workflows"
        ;;
    -*) usage ;;
    "")
        [ $# -eq 0 ] || usage
        DIR="$ROOT/.github/workflows"
        ;;
    *)
        [ $# -eq 1 ] || usage
        ROOT=""
        DIR=$1
        ;;
esac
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
        echo "check-ci-layout: could not read $wf: $(tr '\n' ' ' <"$T/yq.err")" >&2
        exit 2
    fi
    printf '%s\t%s\t%s\n' "$(basename "$wf")" "$wf" "$T/$n.json" >>"$T/index.tsv"
done
if [ "$n" -eq 0 ]; then
    echo "check-ci-layout: no workflow in $DIR" >&2
    exit 2
fi

# The suite lists, read by the runner's own parser so this check and
# `run-suites.sh --list` agree on what a list is. One line per entry, the
# fields separated by the unit separator: list, name, events, paths, flags,
# command.
: >"$T/lists.txt"
if [ -n "$ROOT" ]; then
    if [ ! -f "$ROOT/scripts/ci/former-filters.tsv" ]; then
        echo "check-ci-layout: no record at $ROOT/scripts/ci/former-filters.tsv" >&2
        exit 2
    fi
    # shellcheck source=scripts/lib/suite-run.sh
    . "$SCRIPT_DIR/lib/suite-run.sh" || exit 2
    SUITE_RUN_LABEL=check-ci-layout
    for list in "$ROOT"/scripts/ci/*.list; do
        [ -f "$list" ] || continue
        SR_COUNT=0
        if ! suite_run_load_list "$list"; then
            echo "check-ci-layout: $list is not a suite list run-suites.sh --list accepts" >&2
            exit 2
        fi
        i=0
        while [ "$i" -lt "$SR_COUNT" ]; do
            printf '%s\037%s\037%s\037%s\037%s\037%s\n' "scripts/ci/$(basename "$list")" \
                "${SR_NAME[$i]}" "${SR_EVENTS[$i]}" "${SR_PATHS[$i]}" "${SR_FLAGS[$i]}" \
                "${SR_CMD[$i]}" >>"$T/lists.txt"
            i=$((i + 1))
        done
    done
fi

python3 - "$T/index.tsv" "$ROOT" "$T/lists.txt" <<'PY'
import itertools
import json
import os
import re
import subprocess
import sys

GROUP = "${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}"
CANCEL = "${{ github.event_name == 'pull_request' }}"
# The pull-request workflows with a block of their own, by file name; the
# header says why. The second table holds the one that needs it because
# another workflow calls it.
EXCEPTION_GROUPS = {
    "macos-floor-watchdog.yml":
        "${{ github.workflow }}-"
        "${{ github.event_name == 'pull_request' && github.ref || 'main' }}",
    "ci-static-base-change.yml":
        "${{ github.workflow }}-"
        "${{ github.event.changes.base && github.event.pull_request.number || github.run_id }}",
}
CALLED_EXCEPTION_GROUPS = {
    "ci-static.yml":
        "Static checks-"
        "${{ !github.event.changes.base && github.event.pull_request.number || github.run_id }}",
}


def block_text(group):
    return f"concurrency:\n  group: {group}\n  cancel-in-progress: {CANCEL}\n"


def indented(text):
    return "".join("    " + line + "\n" for line in text.splitlines())


PR_TRIGGERS = {"pull_request", "pull_request_target"}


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


def called_group(wf):
    """The pull-request group of a called workflow: its own name written out,
    since github.workflow there is the caller's."""
    title = wf.get("name")
    if title in (None, ""):
        return None
    return f"{title}-${{{{ github.event.pull_request.number || github.run_id }}}}"


def check_concurrency_block(workflows):
    for name, raw, wf in workflows:
        on = triggers(wf)
        # pull_request_target alone is left out: the header says why.
        if "pull_request" not in on:
            continue
        called = "workflow_call" in on
        if "pull_request_target" in on:
            # No block is right for both events: the header says why.
            yield (name, "concurrency-block",
                   "the workflow runs on both pull_request and pull_request_target; the "
                   "block would put its pull_request_target runs in the pull request's "
                   "group, where they are never cancelled, and without it the pull_request "
                   "runs are never superseded. Give each event its own workflow file")
            continue
        if called and called_group(wf) is None:
            yield (name, "concurrency-block",
                   "the workflow runs on a pull request and has a workflow_call trigger, so its "
                   "group must name it, and it has no `name:`; give it one")
            continue
        exceptions = CALLED_EXCEPTION_GROUPS if called else EXCEPTION_GROUPS
        group = exceptions.get(name, called_group(wf) if called else GROUP)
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
        if name in exceptions:
            what += "; this file is a named exception and carries its own block, verbatim:"
        elif called:
            what += ("; it has a workflow_call trigger, so it must carry this block, with its "
                     "name written out, verbatim:")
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


def unspaced(group):
    """A concurrency group with its white space removed: `${{ a||b }}` and
    `${{ a || b }}` are one group to GitHub."""
    return "".join(str(group).split())


def check_job_concurrency(workflows):
    for name, _raw, wf in workflows:
        if not triggers(wf) & PR_TRIGGERS:
            continue
        top = wf.get("concurrency")
        group = top.get("group") if isinstance(top, dict) else top
        if group in (None, ""):
            continue
        for job_name, job in wf["jobs"].items():
            block = job.get("concurrency") if isinstance(job, dict) else None
            job_group = block.get("group") if isinstance(block, dict) else block
            if job_group not in (None, "") and unspaced(job_group) == unspaced(group):
                yield (name, "job-concurrency",
                       f"job {job_name} has a concurrency block whose group is the "
                       "workflow-level group; the run already holds that group, so the job "
                       "would wait on its own run and never start. Remove the job's block")


def check_reusable_concurrency(workflows):
    for name, _raw, wf in workflows:
        if "workflow_call" not in triggers(wf):
            continue
        for where, block in concurrency_blocks(wf):
            group = block.get("group") if isinstance(block, dict) else block
            if "github.workflow" in unspaced(group):
                yield (name, "reusable-concurrency",
                       f"the workflow has a workflow_call trigger and the concurrency group of "
                       f"{where} names github.workflow; a called workflow sees its caller's "
                       "github.workflow, so the block would share the caller's group. Write "
                       "the workflow's own `name:` in its place")


# The level a scope is held at, to take the higher of two.
LEVELS = {"none": 0, "read": 1, "write": 2}


def declared_scopes(wf):
    """Every scope a workflow declares, its own and its jobs', at the higher
    level where two name one scope; None when one of them isn't a map."""
    found = {}
    blocks = [wf.get("permissions")] if "permissions" in wf else []
    blocks += [job.get("permissions") for job in (wf.get("jobs") or {}).values()
               if isinstance(job, dict) and "permissions" in job]
    for block in blocks:
        if not isinstance(block, dict):
            return None
        for scope, level in block.items():
            if LEVELS.get(level, -1) > LEVELS.get(found.get(scope), -1):
                found[scope] = level
    return found


LOCAL_CALL = "./.github/workflows/"


def check_reusable_calls(workflows):
    files = {name: wf for name, _raw, wf in workflows}
    for name, _raw, wf in workflows:
        for job_name, job in wf["jobs"].items():
            uses = job.get("uses") if isinstance(job, dict) else None
            if not isinstance(uses, str) or not uses.startswith(LOCAL_CALL):
                continue
            if job.get("secrets") == "inherit":
                yield (name, "reusable-calls",
                       f"job {job_name} passes `secrets: inherit` to {uses}; pass the called "
                       "workflow only the secrets it needs, by name")
            # A job with no `permissions:` of its own runs on the workflow's
            # (the permissions rule holds that); one that declares them
            # declares the callee's.
            if "permissions" not in job:
                continue
            callee = files.get(uses[len(LOCAL_CALL):].split("@")[0])
            if callee is None:
                yield (name, "reusable-calls",
                       f"job {job_name} calls {uses}, which is not a workflow here")
                continue
            want = declared_scopes(callee)
            if want is None:
                yield (name, "reusable-calls",
                       f"job {job_name} calls {uses}, whose `permissions:` aren't all maps of "
                       "scopes, so there is nothing to hold the job's to")
                continue
            have = job.get("permissions")
            if have != want:
                yield (name, "reusable-calls",
                       f"job {job_name} calls {uses} and declares `permissions: "
                       f"{json.dumps(have)}`; the called workflow declares "
                       f"{json.dumps(want, sort_keys=True)}, and the job must hold exactly that")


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


# GitHub's own limit for a job that sets none, in minutes.
DEFAULT_LIMIT = 360
# A runner that is another system says so in one of its labels.
OTHER_SYSTEM = re.compile(r"ubuntu|windows|linux", re.I)
# An input an expression reads by name.
INPUT_NAME = re.compile(r"\binputs\.([\w-]+)")


# `${{ matrix.key }}` or `${{ matrix.key.field }}`, with nothing else in it.
MATRIX_VALUE = re.compile(r"\$\{\{\s*matrix\.([\w-]+(?:\.[\w-]+)*)\s*\}\}")
# `${{ inputs.name }}`, with nothing else in it.
INPUT_VALUE = re.compile(r"\$\{\{\s*inputs\.([\w-]+)\s*\}\}")
# An input that is one label or a JSON array of them, as the reusable
# workflows here read theirs. It takes the values the input does.
ARRAY_INPUT = re.compile(r"startsWith\(inputs\.([\w-]+), '\['\) && "
                         r"fromJSON\(inputs\.\1\) \|\| inputs\.\1(?![\w-])")
# Stands in a runner's text for a value this check can't work out.
UNKNOWN = "<unknown>"


def matrix_values(job, path):
    """Every value the job's matrix gives `matrix.<path>`: the items of that
    key's list, and what `include` entries set the key to."""
    strategy = job.get("strategy")
    matrix = strategy.get("matrix") if isinstance(strategy, dict) else None
    if not isinstance(matrix, dict):
        return [f"{UNKNOWN} {matrix}"]
    key, *fields = path.split(".")
    listed, include = matrix.get(key, []), matrix.get("include", [])
    values = list(listed) if isinstance(listed, list) else [f"{UNKNOWN} {listed}"]
    if not isinstance(include, list):
        values.append(f"{UNKNOWN} {include}")
    else:
        for entry in include:
            if not isinstance(entry, dict):
                values.append(f"{UNKNOWN} {entry}")
            elif key in entry:
                values.append(entry[key])
    for field in fields:
        values = [v.get(field) if isinstance(v, dict) else f"{UNKNOWN} {v}" for v in values]
    return values or [UNKNOWN]


def runner_texts(workflows, name, wf, job, runner, seen=frozenset()):
    """Each value `runner` can take, as text of its own, so a value that names
    another system doesn't answer for the rest. `runner` is a job's `runs-on`,
    a matrix value it takes, or what a caller passes for it."""
    if isinstance(runner, dict):
        # A group's name says nothing about its runners; their labels do.
        runner = runner.get("labels")
    text = ARRAY_INPUT.sub(r"inputs.\1", json.dumps(runner))
    options = []
    for path in set(MATRIX_VALUE.findall(text)):
        # A matrix can't read itself, so its values are read with no job.
        options.append([found for value in matrix_values(job, path)
                        for found in runner_texts(workflows, name, wf, {}, value, seen)])
    text = MATRIX_VALUE.sub("", text)
    for wanted in set(INPUT_VALUE.findall(text)):
        options.append(input_texts(workflows, name, wf, wanted, seen))
    text = INPUT_VALUE.sub("", text)
    if "${{" in text:
        text += UNKNOWN
    return [" ".join((text, *picked)) for picked in itertools.product(*options)]


def input_texts(workflows, name, wf, wanted, seen):
    """Every value a workflow input is given here, each as text: its default,
    its options, and what the jobs that call the workflow pass for it. A
    caller that passes on an input of its own is followed; `seen` holds the
    inputs on the way here, so two workflows that call each other end."""
    if (name, wanted) in seen:
        return []
    seen = seen | {(name, wanted)}
    given = []
    on = wf.get("on")
    for trigger in ("workflow_call", "workflow_dispatch"):
        config = on.get(trigger) if isinstance(on, dict) else None
        declared = ((config or {}).get("inputs") or {}).get(wanted) or {}
        given += [declared.get("default"), *(declared.get("options") or [])]
    texts = [json.dumps(value) for value in given if value is not None]
    for caller_name, _raw, caller in workflows:
        for job in caller["jobs"].values():
            if isinstance(job, dict) and job.get("uses") == LOCAL_CALL + name:
                passed = (job.get("with") or {}).get(wanted)
                if passed is not None:
                    texts += runner_texts(workflows, caller_name, caller, job, passed, seen)
    return texts or [UNKNOWN]


def macos_reason(workflows, name, wf, job):
    """Why the job can run on macOS, or None when it can't."""
    runs_on = job.get("runs-on")
    texts = runner_texts(workflows, name, wf, job, runs_on)
    if any("macos" in text.lower() for text in texts):
        wanted = INPUT_NAME.search(json.dumps(runs_on))
        return "can run on macOS" + (f" through the input {wanted[1]}" if wanted else "")
    if any(UNKNOWN in text or not OTHER_SYSTEM.search(text) for text in texts):
        return "may run on macOS (nothing here says its runner is another system)"
    return None


def check_macos_time_limit(workflows):
    for name, _raw, wf in workflows:
        for job_name, job in wf["jobs"].items():
            if not isinstance(job, dict) or "uses" in job:
                continue
            reason = macos_reason(workflows, name, wf, job)
            if reason is None:
                continue
            limit = job.get("timeout-minutes")
            if limit is None:
                what = "has no `timeout-minutes`"
            elif type(limit) is not int or not 0 < limit < DEFAULT_LIMIT:
                what = (f"sets `timeout-minutes: {limit}`, which is not a whole number "
                        f"from 1 to {DEFAULT_LIMIT - 1}")
            else:
                continue
            yield (name, "macos-time-limit",
                   f"job {job_name} {reason} and {what}; a job that hangs would hold a macOS "
                   f"runner for up to {DEFAULT_LIMIT} minutes. Set a limit well above its "
                   "slowest passing run, on every runner its matrix names")


def glob_covers(entry_glob, recorded):
    """The list glob matches at least what the recorded glob names."""
    if entry_glob in ("*", "**") or entry_glob == recorded:
        return True
    pattern = "".join(".*" if c == "*" else "." if c == "?" else re.escape(c)
                      for c in entry_glob)
    # `**` and `*` both cross `/` in the runner, so `a/**` is `a/.*`.
    return re.fullmatch(pattern, recorded) is not None


def record_names(tree):
    """{entry name: [record row, ...]} for the names a list entry may carry."""
    by_job = {}
    for row in tree["record"]:
        by_job.setdefault(row["job"], []).append(row)
    names = {}
    for row in tree["record"]:
        stem = row["workflow"].rsplit(".", 1)[0]
        names[f"{stem}/{row['job']}"] = [row]
        if len(by_job[row["job"]]) == 1:
            names[row["job"]] = [row]
    return names


def entry_job(name):
    """The recorded name an entry carries: its own name up to the first `@`."""
    return name.split("@", 1)[0]


def names_path(text, path):
    """The text names the path itself: `scripts/a_test.sh` or `./scripts/a_test.sh`,
    not `other/scripts/a_test.sh` and not `scripts/a_test.sh.bak`."""
    pattern = r"(?<![A-Za-z0-9_./-])(?:\./)?" + re.escape(path) + r"(?![A-Za-z0-9_./-])"
    return re.search(pattern, text) is not None


def run_texts(workflows):
    """Every step's `run:` body, shell comment lines dropped."""
    for _name, _raw, wf in workflows:
        for job in wf["jobs"].values():
            if not isinstance(job, dict):
                continue
            for step in job.get("steps") or []:
                if isinstance(step, dict) and isinstance(step.get("run"), str):
                    yield "\n".join(line for line in step["run"].splitlines()
                                    if not line.lstrip().startswith("#"))


def check_suite_coverage(workflows, tree):
    commands = [entry["command"] for entry in tree["lists"]]
    runs = list(run_texts(workflows))
    present = {name for name, _raw, _wf in workflows}
    floor = "\n".join(text for workflow, text, _list in tree["floor_lists"]
                      if os.path.basename(workflow) in present)
    floor_lines = {line.strip() for line in floor.splitlines()}
    gate = any("scripts/skill-gate.sh" in text for text in commands + runs)
    for suite in tree["suites"]:
        parts = suite.split("/")
        if gate and len(parts) == 4 and parts[0] == "skills" and parts[2] == "scripts":
            continue
        if suite in floor_lines:
            continue
        if any(names_path(text, suite) for text in commands + runs):
            continue
        yield (suite, "suite-coverage",
               "the suite is run by no suite list (scripts/ci/*.list), not by the skill gate, "
               "and by no workflow step; add it to a list entry's command")


GATE = "scripts/skill-gate.sh"
TABLE = "scripts/ci/skill-paths.tsv"


def gate_workflows(workflows, tree):
    """The workflows that run the skill gate: in a step's `run:`, or through
    a suite list one of whose entries runs it."""
    lists = {entry["list"] for entry in tree["lists"] if names_path(entry["command"], GATE)}
    found = []
    for name, raw, wf in workflows:
        texts = list(run_texts([(name, raw, wf)]))
        if any(names_path(text, GATE) or any(names_path(text, path) for path in lists)
               for text in texts):
            found.append((name, wf))
    return found


def check_recorded_job(workflows, tree):
    jobs = {name: set(wf["jobs"]) for name, _raw, wf in workflows}
    carried = {entry_job(entry["name"]) for entry in tree["lists"]}
    names = record_names(tree)
    # A job whose suites the skill gate took over is answered for by the row
    # of the path table that names it, as long as a workflow runs the gate.
    gated = set()
    if gate_workflows(workflows, tree):
        gated ={job for row in tree["skill_paths"] for job in row["jobs"]}
    for row in tree["record"]:
        if row["job"] in jobs.get(row["workflow"], ()):
            continue
        stem = row["workflow"].rsplit(".", 1)[0]
        own = [n for n, rows in names.items() if rows == [row]]
        if any(n in carried for n in own):
            continue
        if f"{stem}/{row['job']}" in gated:
            continue
        gone = "has no such job" if row["workflow"] in jobs else "is gone"
        yield (row["workflow"], "recorded-job",
               f"the record holds job {row['job']} and the workflow {gone}; no suite list "
               f"entry is named {stem}/{row['job']}"
               + (f" or {row['job']}" if row["job"] in own else "")
               + f", and no row of {TABLE} names {stem}/{row['job']}"
               + ", so nothing answers for what the job ran")


# One piece of a path filter: `**/` at the start of a part, a star, a set, or
# a plain character that `?` or `+` may repeat.
FILTER_PIECE = re.compile(
    r"(?P<dirs>(?<![^/])\*\*/)|(?P<star>\*\*?)(?!\*)|"
    r"(?P<set>\[(?:[a-z]-[a-z]|[A-Z]-[A-Z]|[0-9]-[0-9]|[A-Za-z0-9])+\])|"
    r"(?P<plain>[^][*?+\\])(?P<repeat>[?+]?)")


def filter_regex(glob):
    """A workflow path filter, without its leading `!`, as a compiled regular
    expression for a whole path; the header has GitHub's rules. None for a
    filter made of anything else, whose meaning would be a guess."""
    pattern = ""
    end = 0
    for piece in FILTER_PIECE.finditer(glob):
        if piece.start() != end:
            return None
        end = piece.end()
        if piece["dirs"]:
            pattern += "(?:.*/)?"
        elif piece["star"]:
            pattern += ".*" if piece["star"] == "**" else "[^/]*"
        elif piece["set"]:
            pattern += piece["set"]
        else:
            pattern += re.escape(piece["plain"]) + piece["repeat"]
    try:
        return re.compile(pattern, re.S) if end == len(glob) else None
    except re.error:  # a range that runs backwards, such as [z-a]
        return None


def filter_covers(workflow_glob, recorded):
    """A workflow path filter's glob matches at least what the recorded glob
    names."""
    if workflow_glob == recorded:
        return True
    regex = filter_regex(workflow_glob)
    return regex is not None and regex.fullmatch(recorded) is not None


def trigger_paths(wf, trigger):
    """(the workflow has the trigger, its `paths` list or None for no filter)."""
    on = wf.get("on")
    if isinstance(on, str):
        return on == trigger, None
    if isinstance(on, list):
        return trigger in on, None
    if isinstance(on, dict) and trigger in on:
        paths = (on[trigger] or {}).get("paths")
        return True, [paths] if isinstance(paths, str) else paths
    return False, None


def check_skill_paths(workflows, tree):
    rows = tree["skill_paths"]
    if not rows:
        return
    record = {}
    for row in tree["record"]:
        record[f"{row['workflow'].rsplit('.', 1)[0]}/{row['job']}"] = row
    gates = gate_workflows(workflows, tree)
    if not gates:
        yield (TABLE, "skill-paths",
               f"the table has rows and no workflow step runs {GATE}, so nothing selects a "
               "skill by them")
    seen = set()
    for row in rows:
        skill = row["skill"]
        if skill in seen:
            yield (TABLE, "skill-paths", f"skill {skill} has more than one row")
        seen.add(skill)
        if skill not in tree["skills"]:
            yield (TABLE, "skill-paths", f"the row of {skill} names no directory under skills/")
        runner = row["runner"].split()[0]
        if runner != "-" and not os.path.isfile(os.path.join(tree["root"], runner)):
            yield (TABLE, "skill-paths",
                   f"the runner of {skill}, {runner}, is not a file of this tree")
        on_push = False
        for job in row["jobs"]:
            recorded = record.get(job)
            if recorded is None:
                yield (TABLE, "skill-paths",
                       f"the row of {skill} names job {job}, which the record does not hold "
                       "(a job is named `<workflow file stem>/<job>`)")
                continue
            on_push = on_push or "push" in recorded["events"].split(",")
            filters = [("filter", recorded["paths"])]
            if recorded["push_paths"] not in ("-", "="):
                filters.append(("push filter", recorded["push_paths"]))
            for which, recorded_globs in filters:
                for glob in recorded_globs.split(","):
                    if glob.startswith("!"):
                        continue
                    if glob == "*":
                        covered = "*" in row["paths"] or "**" in row["paths"]
                    else:
                        covered = any(glob_covers(g, glob) for g in row["paths"])
                    if not covered:
                        yield (TABLE, "skill-paths",
                               f"the row of {skill} is narrower than the recorded {which} of "
                               f"job {job}: no glob of the row matches {glob}")
        # The gate has to start on every path a row selects by, or the row
        # selects nothing on the change that touches only that path.
        for name, wf in gates:
            triggers_wanted = [("pull_request", "pull request")]
            if on_push:
                triggers_wanted.append(("push", "push"))
            for trigger, word in triggers_wanted:
                has, paths = trigger_paths(wf, trigger)
                if not has:
                    yield (name, "skill-paths",
                           f"the workflow runs {GATE} and has no {trigger} trigger, and the "
                           f"row of {skill} answers for a job recorded as running on a {word}")
                    continue
                if paths is None:
                    continue
                for glob in row["paths"]:
                    if not any(filter_covers(p, glob) for p in paths if isinstance(p, str)):
                        yield (name, "skill-paths",
                               f"the {trigger} path filter does not start the workflow on "
                               f"{glob}, a path of the row of {skill} in {TABLE}, so the gate "
                               "never selects the skill by it")


def path_gone(tree, recorded):
    """A recorded path with no glob characters that names no file in the tree.

    The file it filtered on was deleted, so no change can touch it and no
    entry has to keep it. A recorded glob is never gone this way.
    """
    if any(c in recorded for c in "*?["):
        return False
    return not os.path.lexists(os.path.join(tree["root"], recorded))


def check_list_paths(_workflows, tree):
    names = record_names(tree)
    for entry in tree["lists"]:
        for row in names.get(entry_job(entry["name"]), ()):
            globs = entry["paths"].split(",")
            filters = [("filter", row["paths"])]
            # `-` is no push trigger and `=` the pull_request filter again.
            if row["push_paths"] not in ("-", "="):
                filters.append(("push filter", row["push_paths"]))
            for which, recorded_globs in filters:
                for recorded in recorded_globs.split(","):
                    if recorded.startswith("!"):
                        continue
                    if recorded == "*":
                        covered = "*" in globs or "**" in globs
                    else:
                        covered = (any(glob_covers(glob, recorded) for glob in globs)
                                   or path_gone(tree, recorded))
                    if not covered:
                        yield (entry["list"], "list-paths",
                               f"entry {entry['name']} has paths narrower than the recorded "
                               f"{which} of {row['workflow']} job {row['job']}: no glob of the "
                               f"entry matches {recorded}")


def path_filters(wf):
    """(trigger, key, its filters) for each `paths` and `paths-ignore` list."""
    on = wf.get("on")
    for trigger, config in (on.items() if isinstance(on, dict) else ()):
        for key in ("paths", "paths-ignore"):
            globs = config.get(key) if isinstance(config, dict) else None
            if globs:
                yield trigger, key, [str(g) for g in (
                    globs if isinstance(globs, list) else [globs])]


def matching(glob, paths):
    """The paths a filter matches, whether it takes them in or, with a leading
    `!`, out. A filter that can't be read matches none."""
    regex = filter_regex(glob[1:] if glob.startswith("!") else glob)
    return {path for path in paths if regex.fullmatch(path)} if regex else set()


def filter_files(tree, glob):
    """The tracked files a filter matches."""
    if glob not in tree["matched"]:
        tree["matched"][glob] = matching(glob, tree["files"])
    return tree["matched"][glob]


EXEMPTIONS = "scripts/ci/filter-exemptions.tsv"


def check_filter_matches(workflows, tree):
    exempt = set(tree["filter_exemptions"])
    unmatched = set()
    for name, _raw, wf in workflows:
        for trigger, key, globs in path_filters(wf):
            where = f"the {trigger} `{key}` filter"
            # The last filter that matches a file decides it, so the list is
            # read backwards, and a decided file stays as it was decided.
            decided, taken_out = set(), set()
            faults = []
            for glob in reversed(globs):
                files = filter_files(tree, glob)
                if key == "paths-ignore" and glob.startswith("!"):
                    faults.append(
                        f"{where} `{glob}` can't be judged: GitHub's documentation doesn't say "
                        "what a leading `!` does under `paths-ignore`; use a `paths` list")
                elif filter_regex(glob[1:] if glob.startswith("!") else glob) is None:
                    faults.append(
                        f"{where} `{glob}` can't be judged: it uses `*`, `?`, `+`, `[]` or "
                        "`\\` in a way GitHub's documentation doesn't describe for paths; "
                        "write it with the forms the header of scripts/check-ci-layout.sh lists")
                elif not files:
                    unmatched.add((name, glob))
                    effect = ("ignores no change" if key == "paths-ignore" else
                              "takes nothing out" if glob.startswith("!") else "starts nothing")
                    if (name, glob) not in exempt:
                        faults.append(
                            f"{where} `{glob}` matches no tracked file, so it {effect}; "
                            "correct the path or remove the filter, or, "
                            f"if it has to name a file that isn't here, add a row to {EXEMPTIONS}")
                elif glob.startswith("!"):
                    taken_out |= files - decided
                elif files <= taken_out:
                    faults.append(
                        f"{where} `{glob}` matches only files that a later `!` filter takes "
                        "out again; remove it, or move it after that filter")
                decided |= files
            if key == "paths" and all(glob.startswith("!") for glob in globs):
                faults.append(
                    f"the {trigger} `paths` list has only `!` filters, so no change starts "
                    "the workflow by it; add a filter without `!`, or use `paths-ignore`")
            for fault in reversed(faults):
                yield name, "filter-matches", fault
    for name, glob in tree["filter_exemptions"]:
        if (name, glob) not in unmatched:
            yield (EXEMPTIONS, "filter-matches",
                   f"the row of {name} `{glob}` exempts nothing: a row is for a filter the "
                   "workflow has, that can be judged and matches no tracked file; remove the row")


def check_filter_directory(workflows, tree):
    for name, _raw, wf in workflows:
        for trigger, key, globs in path_filters(wf):
            for glob in globs:
                # A `!` filter that stops at a directory loses nothing: files
                # under it that no other filter matches weren't selected.
                last = glob.rsplit("/", 1)[-1]
                if glob.startswith("!") or re.search(r"(?<!\*)\*(?!\*)", last) is None:
                    continue
                for folder in sorted(matching(glob, tree["folders"])):
                    missed = tree["folders"][folder].difference(
                        *(filter_files(tree, g) for g in globs))
                    if missed:
                        advice = (
                            f"or `!{folder}/**` if the directory is left out on purpose"
                            if key == "paths" else
                            "or name the files one by one if the directory isn't to be ignored")
                        yield (name, "filter-directory",
                               f"the {trigger} `{key}` filter `{glob}` also matches the "
                               f"directory {folder}/, and its `*` stops at the `/`, so no "
                               f"filter of the list matches {min(missed)}; add `{folder}/**`, "
                               f"{advice}")


PAIR_EXEMPTIONS = "scripts/ci/path-pair-exemptions.tsv"


def pushes_main(wf):
    """The workflow starts on a push to main, its path filters aside."""
    on = wf.get("on")
    if "push" not in triggers(wf):
        return False
    config = on["push"] if isinstance(on, dict) else None
    if not isinstance(config, dict):
        return True
    key = next((key for key in ("branches", "branches-ignore") if key in config), None)
    if key is None:
        return not {"tags", "tags-ignore"} & set(config)
    named = False
    # The last pattern that matches decides, as it does for paths.
    for glob in config[key] if isinstance(config[key], list) else [config[key]]:
        if matching(str(glob), {"main"}):
            named = not str(glob).startswith("!")
    return named == (key == "branches")


def filter_runs(globs):
    """The list cut wherever plain filters and `!` filters change places. Two
    lists with the same runs match the same files; inside a run the order
    changes nothing."""
    runs = []
    for glob in globs:
        out = glob.startswith("!")
        if not runs or runs[-1][0] != out:
            runs.append((out, set()))
        runs[-1][1].add(glob)
    return runs


def pair_faults(event, pull, push):
    """(row, what is wrong) for each difference between the two events' path
    filters, each given as {key: its list}. The row is the path the exemption
    table names the difference by, `-` for one that isn't about a single path."""
    if not push:
        return
    if set(pull) != set(push):
        have = " and ".join(f"`{key}`" for key in sorted(pull)) or "no path filter"
        want = " and ".join(f"`{key}`" for key in sorted(push))
        yield "-", f"the {event} trigger has {have} and the push trigger has {want}"
        return
    for key in sorted(pull):
        both = set(pull[key]) & set(push[key])
        for lacks, has, globs in (("push", event, pull[key]), (event, "push", push[key])):
            for glob in sorted(set(globs) - both):
                yield glob, f"the {lacks} `{key}` list lacks `{glob}`, which the {has} list has"
        if (filter_runs([g for g in pull[key] if g in both])
                != filter_runs([g for g in push[key] if g in both])):
            yield "-", (f"the {event} and push `{key}` lists have a `!` filter in a different "
                        "place, so they may not match the same files")


def check_filter_pairs(workflows, tree):
    exempt = set(tree["pair_exemptions"])
    used = set()
    for name, _raw, wf in workflows:
        if not pushes_main(wf):
            continue
        filters = {}
        for trigger, key, globs in path_filters(wf):
            filters.setdefault(trigger, {})[key] = globs
        for event in sorted(PR_TRIGGERS & triggers(wf)):
            for row, fault in pair_faults(event, filters.get(event, {}), filters.get("push", {})):
                used.add((name, row))
                if (name, row) not in exempt:
                    yield (name, "filter-pairs",
                           f"{fault}; make the two lists match, or, if they have to differ, "
                           f"add a row for `{row}` with the reason to {PAIR_EXEMPTIONS}")
    for name, row in tree["pair_exemptions"]:
        if (name, row) not in used:
            yield (PAIR_EXEMPTIONS, "filter-pairs",
                   f"the row of {name} `{row}` exempts nothing: the workflow's pull request "
                   "and push filters have no such difference; remove the row")


# A list's event names and the workflow triggers that start them.
EVENT_TRIGGERS = {
    "pr": "pull_request",
    "push": "push",
    "schedule": "schedule",
    "dispatch": "workflow_dispatch",
}


def list_runners(workflows, list_path):
    """The workflows with a step whose `run:` names the list."""
    return [(name, wf) for name, raw, wf in workflows
            if any(names_path(text, list_path) for text in run_texts([(name, raw, wf)]))]


def check_list_events(workflows, tree):
    names = record_names(tree)
    for entry in tree["lists"]:
        events = entry["events"].split(",")
        for row in names.get(entry_job(entry["name"]), ()):
            for recorded in row["events"].split(","):
                if recorded in EVENT_TRIGGERS and recorded not in events:
                    yield (entry["list"], "list-events",
                           f"entry {entry['name']} is not listed for {recorded}, and "
                           f"{row['workflow']} job {row['job']} is recorded as running on it")
    for list_path in sorted({entry["list"] for entry in tree["lists"]}):
        runners = list_runners(workflows, list_path)
        if not runners:
            yield (list_path, "list-events",
                   "no workflow step runs this list, so its entries run nowhere; run it with "
                   f"`bash scripts/run-suites.sh --list {list_path}`")
            continue
        started = set().union(*(triggers(wf) for _name, wf in runners))
        ran_by = ", ".join(name for name, _wf in runners)
        for entry in tree["lists"]:
            if entry["list"] != list_path:
                continue
            for event in entry["events"].split(","):
                if EVENT_TRIGGERS[event] not in started:
                    yield (list_path, "list-events",
                           f"entry {entry['name']} is listed for {event}, and {ran_by}, which "
                           f"runs the list, has no {EVENT_TRIGGERS[event]} trigger")


# A koto pin an entry can carry once its job has left its workflow: the
# variable the entry's command names, and the text a job that installs the
# pin has in its steps or its `env:`. The texts are the ones
# scripts/check-former-filters.sh records the condition by, so a job that
# runs the list is held to the test the former job passed.
KOTO_PINS = {
    "koto-pin=floor": ("KOTO_FLOOR_RELEASE",
                       ("KOTO_FLOOR_RELEASE", "assert-koto-floor.sh --print-floor")),
    "koto-pin=releases": ("KOTO_RELEASES", ("KOTO_RELEASES",)),
}


def list_runner_jobs(workflows, list_path):
    """(workflow, job name, job) for each job with a step whose `run:` names the list."""
    for name, _raw, wf in workflows:
        for job_name, job in wf["jobs"].items():
            if not isinstance(job, dict):
                continue
            for step in job.get("steps") or []:
                if (isinstance(step, dict) and isinstance(step.get("run"), str)
                        and names_path(step["run"], list_path)):
                    yield name, job_name, job
                    break


def moved_pin(workflows, entry, condition):
    """Why the entry does not carry the koto pin, or None when it does."""
    variable, markers = KOTO_PINS[condition]
    if re.search(r"(?<![A-Za-z0-9_])" + variable + r"(?![A-Za-z0-9_])", entry["command"]) is None:
        return f"the entry's command does not name {variable}"
    for _name, _job_name, job in list_runner_jobs(workflows, entry["list"]):
        text = json.dumps(job.get("steps", [])) + json.dumps(job.get("env", {}))
        if any(marker in text for marker in markers):
            return None
    return (f"no job that runs {entry['list']} sets the pin up ({variable} in its steps or "
            "its `env:`)")


def check_list_conditions(workflows, tree):
    jobs = {name: wf["jobs"] for name, _raw, wf in workflows}
    names = record_names(tree)
    for entry in tree["lists"]:
        flags = entry["flags"].split(",")
        for row in names.get(entry_job(entry["name"]), ()):
            conditions = [] if row["conditions"] == "-" else row["conditions"].split(",")
            where = f"{row['workflow']} job {row['job']}"
            if "ready-only" in flags and "draft-skip" not in conditions:
                yield (entry["list"], "list-conditions",
                       f"entry {entry['name']} is `ready-only`, and {where} is not recorded as "
                       "skipping draft pull requests, so the entry would skip runs the job had")
            job = jobs.get(row["workflow"], {}).get(row["job"])
            for condition in conditions:
                if condition == "draft-skip":
                    continue
                if not isinstance(job, dict) and condition in KOTO_PINS:
                    why = moved_pin(workflows, entry, condition)
                    if why is not None:
                        yield (entry["list"], "list-conditions",
                               f"entry {entry['name']} drops {condition}: {where} is recorded "
                               f"with it, the workflow no longer has the job, and {why}")
                elif not isinstance(job, dict):
                    yield (entry["list"], "list-conditions",
                           f"entry {entry['name']} drops {condition}: {where} is recorded with "
                           "it, the workflow no longer has the job, and a list entry can't "
                           "carry it")
                elif condition.startswith("macos-") and "macos" not in json.dumps(
                        [job.get("runs-on"), job.get("strategy")]):
                    yield (entry["list"], "list-conditions",
                           f"entry {entry['name']} drops {condition}: {where} is recorded with "
                           "it, and the job no longer names a macOS runner")


# The pull-request workflows that need write scopes.
PERMISSION_EXEMPT = {"cancel-closed-pr-macos-runs.yml", "macos-floor-watchdog.yml"}


# The scopes a pull-request job that runs no suite list may hold at `read`.
# A job that needs to read another one adds its name here.
READ_SCOPES = ("contents", "actions", "statuses", "checks", "pull-requests")

# A call of the suite runner with a list: `run-suites.sh`, under any directory,
# and `--list` after it in the same command.
LIST_RUN = re.compile(
    r"(?<![A-Za-z0-9_.-])run-suites\.sh(?![A-Za-z0-9_.-])[^\n;|&]*?"
    r"(?<![A-Za-z0-9_-])--list(?![A-Za-z0-9_-])")


def runs_suite_list(job):
    """The job has a step whose `run:` calls run-suites.sh with --list."""
    for step in job.get("steps") or []:
        if not isinstance(step, dict) or not isinstance(step.get("run"), str):
            continue
        # A command continued over several lines is one command; a shell
        # comment line is no command.
        text = "\n".join(line for line in step["run"].replace("\\\n", " ").splitlines()
                         if not line.lstrip().startswith("#"))
        if LIST_RUN.search(text):
            return True
    return False


def scope_faults(scopes):
    """What is wrong with the `permissions:` of a job that runs no suite list."""
    if not isinstance(scopes, dict):
        shown = "" if scopes is None else f" {scopes}"
        yield (f"`permissions:{shown}` names no scope, so nothing says which ones the job "
               "holds; declare each scope it reads")
        return
    for scope, level in scopes.items():
        if level == "none":
            continue
        if level != "read":
            yield f"`{scope}: {level}` is not `read` or `none`"
        elif scope not in READ_SCOPES:
            yield (f"`{scope}: read` is a scope outside the ones such a job may read, which "
                   f"READ_SCOPES in scripts/check-ci-layout.sh lists ({', '.join(READ_SCOPES)})")


# The scopes a merged job may add to `contents: read`, each only at `read`:
# reading commit statuses and check runs is how it finds the local sign-offs
# that let it skip entries (scripts/signoff-check.sh), and reading issues is
# how ci-static.yml's static-checks job reads the state of the issue each
# disabled test case names (scripts/check-disabled-cases.sh).
MERGED_EXTRA_READ = ("statuses", "checks", "issues")


def merged_scopes_ok(scopes):
    """A merged job's scopes: `contents: read`, plus MERGED_EXTRA_READ at read."""
    if not isinstance(scopes, dict) or scopes.get("contents") != "read":
        return False
    return all(scope == "contents" or (scope in MERGED_EXTRA_READ and level == "read")
               for scope, level in scopes.items())


def check_permissions(workflows, tree):
    recorded = {(row["workflow"], row["job"]) for row in tree["record"]}
    for name, _raw, wf in workflows:
        if name in PERMISSION_EXEMPT or not triggers(wf) & PR_TRIGGERS:
            continue
        for job_name, job in wf["jobs"].items():
            if (name, job_name) in recorded or not isinstance(job, dict):
                continue
            # reusable-calls holds a job that calls a workflow of this tree
            # and declares its own permissions.
            if str(job.get("uses") or "").startswith(LOCAL_CALL) and "permissions" in job:
                continue
            merged = runs_suite_list(job)
            if "permissions" in job:
                where, scopes = "the job", job["permissions"]
            elif "permissions" in wf:
                where, scopes = "the workflow", wf["permissions"]
            else:
                if merged:
                    want = ("it runs a suite list, so it is a merged job: declare "
                            "`permissions: contents: read`")
                else:
                    want = ("it runs no suite list: declare `permissions:` with the scopes "
                            "it reads, each at `read`")
                yield (name, "permissions",
                       f"job {job_name} runs on a pull request with no `permissions:` on the "
                       f"job or the workflow, so it gets the repository's default token; {want}")
                continue
            declares = (f"job {job_name} runs on a pull request and {where} declares "
                        f"`permissions: {json.dumps(scopes)}`; ")
            if merged:
                if not merged_scopes_ok(scopes):
                    yield (name, "permissions",
                           declares + "the job runs a suite list, so it is a merged job, and a "
                           "merged job gets exactly `contents: read`, to which it may add only "
                           "`statuses: read`, `checks: read` and `issues: read`")
                continue
            faults = list(scope_faults(scopes))
            if faults:
                yield (name, "permissions",
                       declares + "the job runs no suite list, so it may hold read scopes "
                       "only, and " + "; ".join(faults))


# The floor lists whose suites the skill gate runs on a push to main, so their
# own jobs start only when their setup changes. `wrapped` is a suite outside
# skills/<skill>/scripts/ and the suite there that starts it. An exception is a
# suite the gate doesn't run, with the files that have to start the list's job:
# the suite, what it tests and what it sources. `reads` are files outside the
# skill that a suite sources or whose content it checks, and on which the gate
# doesn't select the skill (its row in scripts/ci/skill-paths.tsv), so they
# start the job too.
GATE_FLOORS = [
    {"skill": "coordinate", "list": "scripts/bash-floor/coordinate.list",
     "wrapped": {"skills/coordinate/legacy-import/legacy-import_test.sh":
                 "skills/coordinate/scripts/legacy-import_test.sh"},
     "exceptions": {"scripts/lib/squash-message_test.sh": [
         "scripts/lib/squash-message_test.sh", "scripts/lib/squash-message.sh",
         "scripts/lib/suite-skip.sh"]},
     "reads": []},
    {"skill": "work-on", "list": "scripts/bash-floor/work-on.list",
     "wrapped": {}, "exceptions": {},
     # review-level_test.sh reads the rules; verification-plan_test.sh reads
     # them too, off the list. verification-changed_test.sh sources the rest,
     # through ci-argv-jobs.sh.
     "reads": [".claude/shirabe-extensions/review-level-rules.tsv",
               "scripts/ci-coverage-lib.sh", "scripts/local-ci/env.sh",
               "scripts/local-ci/units.sh"]},
]
FLOOR_SETUP = ["scripts/check-bash-floor.sh", "scripts/ci/declared-skips.tsv"]

# The groups that give each push run one of its own, spaces removed. On a push
# there is no pull request number, so the second falls back to the run ID.
RUN_GROUPS = ("${{github.run_id}}",
              "${{github.event.pull_request.number||github.run_id}}")


def push_starts(wf, path):
    """A push to main that changes only this path starts the workflow."""
    if not pushes_main(wf):
        return False
    for trigger, key, globs in path_filters(wf):
        if trigger != "push":
            continue
        # The last filter that matches decides.
        hit = next((g for g in reversed(globs) if matching(g, {path})), None)
        named = hit is not None and not hit.startswith("!")
        if named != (key == "paths"):
            return False
    return True


def starts_suite(tree, wrapper, suite):
    """The wrapper names the suite's file on a line that isn't a comment."""
    path = os.path.join(tree["root"], *wrapper.split("/"))
    if not os.path.isfile(path):
        return False
    folder, name = suite.split("/")[-2:]
    with open(path, encoding="utf-8") as fh:
        code = "\n".join(line for line in fh if not line.lstrip().startswith("#"))
    return folder in code and name in code


def gate_floor_jobs(wf):
    """(job, step) for each step that runs the gate's suites on the bash 3.2
    floor: a floor call on `skill-gate` in the gate's `suites` part, the only
    one that selects a skill by scripts/ci/skill-paths.tsv."""
    for job in wf["jobs"].values():
        steps = job.get("steps") if isinstance(job, dict) else None
        for step in steps or []:
            if not isinstance(step, dict):
                continue
            env = {**(job.get("env") or {}), **(step.get("env") or {})}
            if env.get("SKILL_GATE_PART") == "suites" and re.search(
                    r"check-bash-floor\.sh .*\bskill-gate(\s|$)", str(step.get("run", ""))):
                yield job, step


# A matrix value that only a pull request narrows: on any other event the
# first test is false, so the list after the one `||` is the value.
PULL_NARROWED = re.compile(
    r"\$\{\{\s*fromJSON\(github\.event_name == 'pull_request' && [^|]*"
    r"\|\| '(\[[^']*\])'\)\s*\}\}")


def macos_on_push(job):
    """The job has a macOS leg on a push. Any runner or matrix this can't read
    has none."""
    systems = job.get("runs-on")
    if unspaced(systems) == "${{matrix.os}}":
        matrix = (job.get("strategy") or {}).get("matrix")
        if not isinstance(matrix, dict) or "exclude" in matrix:
            return False
        systems = matrix.get("os")
        narrowed = PULL_NARROWED.fullmatch(str(systems).strip())
        if narrowed:
            systems = json.loads(narrowed[1])
    return any(re.fullmatch(r"macos-[a-z0-9.-]+", str(system))
               for system in (systems if isinstance(systems, list) else [systems]))


def skips_nothing(wf, job):
    """Neither the job nor any job it needs has an `if:`. A needed job that is
    skipped skips the jobs behind it."""
    seen, todo = set(), [job]
    while todo:
        job = todo.pop()
        if not isinstance(job, dict) or "if" in job:
            return False
        needs = job.get("needs") or []
        for need in needs if isinstance(needs, list) else [needs]:
            if need not in seen:
                seen.add(need)
                todo.append(wf["jobs"].get(need))
    return True


def push_base(job, step):
    """The floor step gets the commit before the push as SKILL_GATE_BASE:
    without one scripts/skill-gate.sh selects no suite and passes. A step
    before it with no `if:` has to write it, from github.event.before."""
    if "SKILL_GATE_BASE" in {**(job.get("env") or {}), **(step.get("env") or {})}:
        return False
    for before in job["steps"]:
        if before is step:
            return False
        if not isinstance(before, dict) or "if" in before:
            continue
        run = str(before.get("run", ""))
        if "SKILL_GATE_BASE=" in run and "GITHUB_ENV" in run and any(
                unspaced(value) == "${{github.event.before}}"
                and re.search(rf"\$\{{?{name}\b", run)
                for name, value in (before.get("env") or {}).items()):
            return True
    return False


def runs_gate_on_push(wf):
    """A push to main runs the gate's suites on macOS."""
    return pushes_main(wf) and any(
        macos_on_push(job) and skips_nothing(wf, job)
        and unspaced(step.get("if", "runner.os=='macOS'")) == "runner.os=='macOS'"
        and push_base(job, step)
        for job, step in gate_floor_jobs(wf))


def local_actions(wf):
    """The action.yml of each of this repository's actions the jobs use."""
    for job in wf["jobs"].values():
        steps = job.get("steps") if isinstance(job, dict) else None
        for step in steps or []:
            uses = str(step.get("uses", "")) if isinstance(step, dict) else ""
            if uses.startswith("./"):
                yield os.path.normpath(uses) + "/action.yml"


def check_gate_floors(workflows, tree):
    texts = {path: (workflow, text) for workflow, text, path in tree["floor_lists"]}
    floors = [floor for floor in GATE_FLOORS
              if floor["skill"] in tree["skills"] or floor["list"] in texts]
    if not floors:
        return
    # Not gate_workflows: a suite list may run the gate too, on Linux alone.
    gates = [(name, wf) for name, _raw, wf in workflows if any(gate_floor_jobs(wf))]
    pushed = [(name, wf) for name, wf in gates if runs_gate_on_push(wf)]
    if not pushed:
        yield (gates[0][0] if gates else floors[0]["list"], "gate-floors",
               "no workflow runs the skill gate's suites on macOS on every push to main, and "
               "the jobs of " + " and ".join(floor["list"] for floor in floors)
               + " leave their suites' macOS run after a merge to it. The workflow has to "
               "start on the push, and its matrix, the job, the jobs it needs and the step "
               "that calls the floor on skill-gate must not leave the push out, and a step "
               "before that one with no `if:` has to write SKILL_GATE_BASE to GITHUB_ENV from "
               "github.event.before")
    for name, wf in pushed:
        for where, block in concurrency_blocks(wf):
            group = unspaced(block.get("group") if isinstance(block, dict) else block)
            if where == "the workflow" and group.endswith(RUN_GROUPS):
                continue
            yield (name, "gate-floors",
                   f"the concurrency block of {where} can put two push runs of the skill gate, "
                   "or two jobs of one, in the same group, so one merge would cancel or "
                   "displace another's macOS suites; "
                   + ("end the group with the pull request number or the run ID, as "
                      "concurrency-block has it" if where == "the workflow" else
                      "remove the job's block"))
    files = {name: wf for name, _raw, wf in workflows}
    for floor in floors:
        path = floor["list"]
        if path not in texts:
            yield (path, "gate-floors",
                   f"the floor list of {floor['skill']} is gone or names no `workflow:`, and "
                   "GATE_FLOORS in scripts/check-ci-layout.sh still holds it")
            continue
        workflow, text = texts[path]
        suites = [line.strip() for line in text.splitlines()
                  if line.strip() and not re.match(r"\s*(#|[a-z]+:)", line)]
        needed = [path, *FLOOR_SETUP, workflow, *floor["reads"]]
        for suite in suites:
            if suite in floor["exceptions"]:
                needed.extend(floor["exceptions"][suite])
                continue
            run = floor["wrapped"].get(suite, suite)
            if run != suite and not starts_suite(tree, run, suite):
                yield (path, "gate-floors",
                       f"{suite} is held to run through {run}, which doesn't start it; "
                       "start it there, or correct `wrapped` in GATE_FLOORS")
            elif not re.fullmatch(rf"skills/{floor['skill']}/scripts/[^/]+_test\.sh", run):
                yield (path, "gate-floors",
                       f"the skill gate doesn't run {suite} for {floor['skill']}, and the "
                       "list's job doesn't start when it changes, so no macOS run after a "
                       "merge would have it; move it to skills/"
                       f"{floor['skill']}/scripts/ or to a list whose job runs on every "
                       "change to it, or name it in GATE_FLOORS with the files that start "
                       "the job")
            elif pushed and not any(push_starts(wf, suite) and push_starts(wf, run)
                                    for _name, wf in pushed):
                yield (path, "gate-floors",
                       "no workflow that runs the skill gate's suites on macOS starts on a push "
                       f"to main that changes {suite}"
                       + (f", or none on one that changes {run}, which starts it"
                          if run != suite else "")
                       + "; add the path to that workflow's on.push.paths")
        for suite in floor["exceptions"]:
            if suite not in suites:
                yield (path, "gate-floors",
                       f"GATE_FLOORS names {suite} as an exception and the list doesn't have "
                       "it; remove the exception")
        wf = files.get(os.path.basename(workflow))
        if wf is None:
            yield (path, "gate-floors",
                   f"its `workflow:` line names {workflow}, which doesn't exist")
            continue
        for need in dict.fromkeys([*needed, *local_actions(wf)]):
            if not push_starts(wf, need):
                yield (workflow, "gate-floors",
                       f"a push to main that changes {need} doesn't start the workflow, and "
                       f"the job of {path} reads it; add it to on.push.paths")


# Every rule on the workflow files alone: a function taking the list of
# (file name, raw text, parsed workflow) and yielding (file, rule, what is
# wrong).
CHECKS = [
    check_concurrency_block,
    check_concurrency_sha,
    check_job_concurrency,
    check_reusable_concurrency,
    check_reusable_calls,
    check_unique_names,
    check_macos_time_limit,
]

# Every rule on the whole tree: the same, with the tree (the suite lists, the
# record, the suites found, the bash-floor lists and the tracked files) as a
# second argument.
TREE_CHECKS = [
    check_suite_coverage,
    check_recorded_job,
    check_skill_paths,
    check_list_paths,
    check_list_events,
    check_list_conditions,
    check_permissions,
    check_filter_matches,
    check_filter_directory,
    check_filter_pairs,
    check_gate_floors,
]


# Directories the search for suites leaves out, beside those whose names start
# with a dot: build output and installed packages, which hold no suite of this
# repository's.
UNSEARCHED = {"target", "node_modules"}


def refuse(message):
    print(f"check-ci-layout: {message}", file=sys.stderr)
    sys.exit(2)


def tracked_files(root):
    """The files git tracks in the tree, or every file of a tree with no
    `.git`."""
    if not os.path.exists(os.path.join(root, ".git")):
        return {os.path.relpath(os.path.join(folder, name), root).replace(os.sep, "/")
                for folder, _dirs, names in os.walk(root) for name in names}
    try:
        done = subprocess.run(["git", "-C", root, "ls-files", "-z"],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as err:
        refuse(f"could not run git to list the files of {root}: {err}")
    if done.returncode != 0:
        why = " ".join(done.stderr.decode("utf-8", "replace").split())
        refuse(f"git could not list the files of {root}: {why}")
    return set(done.stdout.decode("utf-8", "surrogateescape").split("\0")) - {""}


def read_exemptions(root, table):
    """The (workflow, filter or `-`) of each row of the table, when the tree has one."""
    path = os.path.join(root, *table.split("/"))
    rows = []
    if os.path.isfile(path):
        with open(path, encoding="utf-8") as fh:
            for number, line in enumerate(fh.read().split("\n"), 1):
                if not line.strip() or line.startswith("#"):
                    continue
                fields = line.split("\t")
                if len(fields) != 3 or any(not f.strip() for f in fields):
                    refuse(f"{path}:{number}: not a row of 3 tab-separated fields "
                           "(workflow, path filter, reason)")
                if (fields[0], fields[1]) in rows:
                    refuse(f"{path}:{number}: {fields[0]} `{fields[1]}` has a row already")
                rows.append((fields[0], fields[1]))
    return rows


def read_tree(root, lists_path):
    tree = {"lists": [], "record": [], "suites": [], "floor_lists": [],
            "skill_paths": [], "skills": set(), "root": root,
            "files": tracked_files(root), "folders": {}, "matched": {},
            "filter_exemptions": read_exemptions(root, EXEMPTIONS),
            "pair_exemptions": read_exemptions(root, PAIR_EXEMPTIONS)}
    # Every directory that holds a tracked file, with all the files under it.
    for path in tree["files"]:
        folder = os.path.dirname(path)
        while folder:
            tree["folders"].setdefault(folder, set()).add(path)
            folder = os.path.dirname(folder)
    # The skill gate's path table, when the tree has one: skill, runner, the
    # former jobs the row answers for, and the path globs. A jobs field of
    # `-` is a row that answers for no former job: a skill no workflow of its
    # own ran, whose row is there for the paths alone.
    table_path = os.path.join(root, "scripts", "ci", "skill-paths.tsv")
    if os.path.isfile(table_path):
        with open(table_path, encoding="utf-8") as fh:
            for number, line in enumerate(fh.read().split("\n"), 1):
                if not line.strip() or line.startswith("#"):
                    continue
                fields = line.split("\t")
                if len(fields) != 4 or any(not f.strip() for f in fields):
                    refuse(f"{table_path}:{number}: not a row of 4 tab-separated fields "
                           "(skill, runner, jobs, paths)")
                tree["skill_paths"].append({
                    "skill": fields[0], "runner": fields[1],
                    "jobs": ([] if fields[2] == "-"
                             else [j for j in fields[2].split(",") if j]),
                    "paths": [p for p in fields[3].split(",") if p]})
    skills_dir = os.path.join(root, "skills")
    if os.path.isdir(skills_dir):
        tree["skills"] = {d for d in os.listdir(skills_dir)
                          if os.path.isdir(os.path.join(skills_dir, d))}
    with open(lists_path, encoding="utf-8") as fh:
        for line in fh.read().splitlines():
            fields = line.split("\x1f")
            tree["lists"].append(dict(zip(
                ["list", "name", "events", "paths", "flags", "command"], fields)))
    record_path = os.path.join(root, "scripts", "ci", "former-filters.tsv")
    with open(record_path, encoding="utf-8") as fh:
        for number, line in enumerate(fh.read().split("\n"), 1):
            if not line.strip() or line.startswith("#"):
                continue
            fields = line.split("\t")
            if len(fields) != 6 or any(not f for f in fields):
                refuse(f"{record_path}:{number}: not a record row of 6 tab-separated fields")
            tree["record"].append(dict(zip(
                ["workflow", "job", "events", "paths", "push_paths", "conditions"], fields)))
    # Every *_test.sh in the tree, not only those where suites sit today: a
    # suite in a directory this walk left out could be dropped with the
    # workflow that ran it and nothing would say so.
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if not d.startswith(".") and d not in UNSEARCHED]
        rel = os.path.relpath(folder, root).replace(os.sep, "/")
        prefix = "" if rel == "." else rel + "/"
        tree["suites"].extend(prefix + f for f in files if f.endswith("_test.sh"))
    tree["suites"].sort()
    floor_dir = os.path.join(root, "scripts", "bash-floor")
    if os.path.isdir(floor_dir):
        for name in sorted(os.listdir(floor_dir)):
            if not name.endswith(".list"):
                continue
            with open(os.path.join(floor_dir, name), encoding="utf-8") as fh:
                text = fh.read()
            match = re.search(r"^workflow:\s*(\S+)\s*$", text, re.M)
            if match:
                tree["floor_lists"].append((match.group(1), text, f"scripts/bash-floor/{name}"))
    return tree


workflows = []
with open(sys.argv[1], encoding="utf-8") as index:
    for line in index:
        name, raw_path, json_path = line.rstrip("\n").split("\t")
        with open(raw_path, encoding="utf-8") as fh:
            raw = fh.read()
        with open(json_path, encoding="utf-8") as fh:
            text = fh.read()
        try:
            wf, end = json.JSONDecoder().raw_decode(text)
        except ValueError:
            refuse(f"{name} is not a workflow (it does not parse as one YAML document)")
        if text[end:].strip():
            refuse(f"{name} holds more than one YAML document; a workflow is one")
        if not isinstance(wf, dict):
            refuse(f"{name} is not a workflow (no top-level mapping)")
        if not isinstance(wf.get("jobs"), dict):
            refuse(f"{name}: `jobs` is not a mapping of job names to jobs")
        workflows.append((name, raw, wf))

root = sys.argv[2]
violations = [v for check in CHECKS for v in check(workflows)]
if root:
    tree = read_tree(root, sys.argv[3])
    violations += [v for check in TREE_CHECKS for v in check(workflows, tree)]
for name, rule, what in violations:
    print(f"{name}: {rule}: {what}")
if violations:
    sys.exit(1)
if root:
    print(f"check-ci-layout: {len(workflows)} workflows, {len(tree['lists'])} list entries, "
          f"{len(tree['suites'])} suites, {len(tree['record'])} recorded jobs, layout rules hold")
else:
    print(f"check-ci-layout: {len(workflows)} workflows, layout rules hold")
PY
