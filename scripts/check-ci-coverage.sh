#!/usr/bin/env bash
#
# check-ci-coverage.sh - fail when a repository's hosted workflows and the
# coverage its verification map declares say different things
#
# scripts/local-ci.sh runs the map's `coverage` units, and a local run is
# only as good as a hosted one while each hosted job runs exactly what a unit
# declares. This check holds the two together. It reads every workflow a
# pull request starts and the map beside them, through
# scripts/ci-coverage-lib.sh, and compares them by script path and argument
# array. It never matches a covered job by its id or its name, so renaming a
# job changes nothing and editing a command is a finding.
#
# Usage:
#   scripts/check-ci-coverage.sh [--root <dir>] [--map <file>] [--table]
#                                [<workflow file>...]
#
# Options:
#   --root <dir>   the repository to check (default: the git checkout the
#                  current directory is in, or the current directory)
#   --map <file>   the map (default:
#                  <root>/.claude/shirabe-extensions/verification-map.json)
#   --table        print what the reader found, one line per step, and
#                  check nothing
#   <workflow file>...
#                  the workflows to read (default: every .yml and .yaml
#                  under <root>/.github/workflows)
#   -h, --help     this message
#
# Rules, for each workflow with a pull_request trigger and each job in it:
#   1  A job a `hosted_only` entry matches is accounted for and read no
#      further.
#   2  In any other job, every `run:` step is one command whose first word
#      is a repository script, and that command is a unit's `run` or a
#      `local_ci.setup` entry. A multi-line step, a step the shell would
#      have to interpret, a command that starts with anything else, and a
#      script run with arguments no unit declares are findings. So is a job
#      that calls a reusable workflow no `hosted_only` entry names, and a
#      step or job that sets a working directory, since a unit runs from the
#      root.
#   3  Every unit's `run` is a step of at least one such job.
#   4  A job with a macOS runner runs only `per-platform` units, and a
#      `per-platform` unit has a job on Linux and a job on macOS. A unit
#      with no class is `linux-bound`.
#   5  A `neutral` unit gives a reason, and a `hosted_only` entry gives one
#      of the fixed reasons (pr-state, secret, write-token, runner-timing,
#      clean-install, required-check).
#   6  A unit's `paths` is its workflow's pull_request path filter, the same
#      globs in the same order, and absent where the workflow has none.
#
# The reader's header says how a step, a platform and a `hosted_only` match
# are read.
#
# Requires jq and mikefarah yq v4.
#
# Exit codes:
#   0 - the workflows and the map agree
#   1 - one finding or more, each on its own line of standard output naming
#       its rule, the workflow, and the job, unit or script
#   2 - usage error, a missing tool, or a map or workflow that can't be read
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

usage_error() {
    echo "check-ci-coverage: $*" >&2
    echo "usage: check-ci-coverage.sh [--root <dir>] [--map <file>] [--table] [<workflow file>...]" >&2
    exit 2
}

ROOT=""
MAP=""
TABLE=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --root)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--root needs a directory"
            ROOT=$2; shift 2 ;;
        --map)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--map needs a file"
            MAP=$2; shift 2 ;;
        --table) TABLE=1; shift ;;
        -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
        --) shift; break ;;
        -*) usage_error "unknown option: $1" ;;
        *) break ;;
    esac
done

# shellcheck source=ci-coverage-lib.sh
. "$SCRIPT_DIR/ci-coverage-lib.sh" \
    || { echo "check-ci-coverage: cannot load ci-coverage-lib.sh from $SCRIPT_DIR" >&2; exit 2; }

ccov_tools_ok || exit 2

if [ -z "$ROOT" ]; then
    ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || ROOT=$PWD
fi
[ -d "$ROOT" ] || usage_error "--root $ROOT is not a directory"
ROOT=$(CDPATH='' cd "$ROOT" && pwd -P) || exit 2
[ -n "$MAP" ] || MAP="$ROOT/$CCOV_MAP_PATH"

if [ "$#" -eq 0 ]; then
    for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
        # A glob nothing matches stays as written.
        [ -f "$f" ] && set -- "$@" "$f"
    done
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/check-ci-coverage.XXXXXX") || { echo "check-ci-coverage: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT

ccov_map_load "$MAP" > "$T/map.json" || exit 2
ccov_workflows_load "$ROOT" "$T/wfs.jsonl" "$@" || exit 2
ccov_model "$ROOT" "$T/map.json" "$T/wfs.jsonl" > "$T/model.json" || exit 2

if [ "$TABLE" -eq 1 ]; then
    ccov_table "$T/model.json" || exit 2
    exit 0
fi

# The findings, one string each. A job a hosted_only entry accounts for is
# set aside first (rule 1), so every rule below reads the others only.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
FINDINGS_JQ='
def cmd: map(if test("^[A-Za-z0-9_./:=@%+,-]+$") then . else tojson end) | join(" ");
def step_name: if .name != null then "step \(.name | tojson)" else "step \(.n)" end;
def list: if . == null then "none" else tojson end;
($m[0]) as $model
| $model.map as $map
| ($reasons | split(" ")) as $fixed
| [$model.jobs[] | select(.hosted_only == null)] as $jobs
| [$jobs[] | . as $j | .steps[] | select(.unit != null)
   | {unit, workflow: $j.workflow, job: $j.job, platforms: $j.platforms, filter: $j.filter,
      paths_ignore: $j.paths_ignore}] as $runs
| [
    # rule 2
    ($jobs[] | . as $j | "\(.workflow): job \(.job)" as $at
     | (if .uses != null then
          "rule 2: \($at): calls the reusable workflow \(.uses), which no hosted_only entry accounts for"
        else empty end),
       (if .workdir and ((.steps | length) > 0) then
          "rule 2: \($at): sets a default working directory; a unit runs from the root of the repository"
        else empty end),
       (.steps[]
        | if .kind == "inline" then
            "rule 2: \($at): \(step_name) is an inline step (\(.why)), not one call of a repository script: \(.text | .[0:120])"
          elif .workdir then
            "rule 2: \($at): \(step_name) sets a working directory for \(.argv | cmd); a unit runs from the root of the repository"
          elif .unit == null and (.setup | not) then
            if .near != null then
              (.near as $n | $map.units[] | select(.id == $n) | .run | cmd) as $declared
              | "rule 2: \($at): \(step_name) runs \(.argv | cmd), and unit \(.near) declares \($declared): the script is the same and the arguments are not"
            else
              "rule 2: \($at): \(step_name) runs the script \(.argv | cmd), which no unit names and no hosted_only entry accounts for"
            end
          else empty end)),
    # rule 3
    ($map.units[] | . as $u
     | select(any($runs[]; .unit == $u.id) | not)
     | "rule 3: unit \(.id) names \(.run | cmd), which no pull-request job runs"),
    # rule 4
    ($jobs[] | . as $j
     | [.steps[] | select(.unit != null) | .unit] | unique | .[] as $id
     | ($map.units[] | select(.id == $id)) as $u
     | if ($j.platforms | length) == 0 then
         "rule 4: \($j.workflow): job \($j.job) runs unit \($id), and its runs-on names neither a Linux nor a macOS runner the check can read"
       elif ($j.platforms | index("macos")) != null and $u.class != "per-platform" then
         "rule 4: \($j.workflow): job \($j.job) has a macOS leg and runs unit \($id), whose class is \($u.class); a job with a macOS leg runs only per-platform units"
       else empty end),
    ($map.units[] | select(.class == "per-platform") | . as $u
     | [$runs[] | select(.unit == $u.id)] as $mine
     | select(($mine | length) > 0)
     | ([$mine[] | .platforms[]] | unique) as $have
     | ([$mine[] | "\(.workflow): job \(.job)"] | unique | join("; ")) as $where
     | (if ($have | index("macos")) == null then
          "rule 4: per-platform unit \(.id) has no macOS leg: \($where) runs it on Linux only"
        else empty end),
       (if ($have | index("linux")) == null then
          "rule 4: per-platform unit \(.id) has no Linux leg: \($where) runs it on macOS only"
        else empty end)),
    # rule 5
    ($map.units[] | select(.class == "neutral" and (.reason | test("^[ \\t\\r\\n]*$")))
     | "rule 5: neutral unit \(.id) gives no reason; a neutral unit says why the operating system can not change its result"),
    ($map.hosted_only[] | . as $h | select(($fixed | index($h.reason)) == null)
     | "rule 5: hosted_only entry \(.n) (\(.match | tojson)) gives the reason \(.reason | tojson), which is not one of \($fixed | join(", "))"),
    # rule 6
    ([$runs[] | {unit, workflow, filter, paths_ignore}] | unique | .[] | . as $r
     | ($map.units[] | select(.id == $r.unit)) as $u
     | if $r.paths_ignore then
         "rule 6: \($r.workflow): its pull_request trigger filters with paths-ignore, which the paths of unit \($u.id) can not state"
       elif $u.paths != $r.filter then
         "rule 6: \($r.workflow): unit \($u.id) declares paths \($u.paths | list) and the pull_request path filter is \($r.filter | list); the two must be the same list"
       else empty end)
  ]
| .[]
'
if ! FINDINGS=$(jq -rn --slurpfile m "$T/model.json" --arg reasons "$CCOV_HOSTED_ONLY_REASONS" "$FINDINGS_JQ"); then
    echo "check-ci-coverage: could not compare the workflows with the map" >&2
    exit 2
fi

if [ -n "$FINDINGS" ]; then
    COUNT=0
    while IFS= read -r LINE; do
        [ -n "$LINE" ] || continue
        printf 'check-ci-coverage: %s\n' "$LINE"
        COUNT=$((COUNT + 1))
    done <<EOF
$FINDINGS
EOF
    echo "check-ci-coverage: $COUNT finding(s): the workflows and the map's coverage disagree" >&2
    exit 1
fi

jq -rn --slurpfile m "$T/model.json" '
    ($m[0]) as $model
    | "check-ci-coverage: \($model.jobs | length) job(s) of \([$model.jobs[].workflow] | unique | length) pull-request workflow(s) agree with \($model.map.units | length) unit(s); \([$model.jobs[] | select(.hosted_only != null)] | length) hosted-only"'
exit 0
