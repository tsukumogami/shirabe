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
#   scripts/check-ci-coverage.sh [--root <dir>] [--map <file>]
#                                [--default-map <file>] [--table]
#                                [<workflow file>...]
#
# Options:
#   --root <dir>   the repository to check (default: the git checkout the
#                  current directory is in, or the current directory)
#   --map <file>   the map (default:
#                  <root>/.claude/shirabe-extensions/verification-map.json)
#   --default-map <file>
#                  the default branch's map, for rule 7. scripts/local-ci.sh
#                  gives it; without it rule 7 is not checked
#   --table        print what the reader found, one line per step, and
#                  check nothing
#   <workflow file>...
#                  the workflows to read (default: every .yml and .yaml
#                  under <root>/.github/workflows)
#   -h, --help     this message
#
# Rules, for each workflow a pull request is gated by (one triggered by
# pull_request, pull_request_target or merge_group) and each job in it:
#   1  A job a `hosted_only` entry matches is accounted for and read no
#      further.
#   2  In any other job, every `run:` step is one command whose first word
#      is a repository script, and that command is a unit's `run` or a
#      command of that unit's `setup`. A multi-line step, a step the shell would
#      have to interpret, a command that starts with anything else, and a
#      script run with arguments no unit declares are findings. So is a
#      step or job that sets a working directory, since a unit runs from the
#      root. A step whose text names a unit's script without being the
#      unit's `run` (through `bash` or `sh`, behind a longer path, or with
#      other arguments) is that unit's step, and the finding names the unit.
#      A step that runs a unit runs it as the unit declares it: a
#      variable the workflow's, the job's or the step's `env` sets is in
#      the unit's `env` or `local_ci.env` with the same value, a variable
#      the unit's `env` or `local_ci.env` declares is one of those the step
#      is given, and the step has no shell, neither its own `shell` nor a
#      `defaults.run.shell` of its job or its workflow. The job of such a
#      step has no `services`, and no `container` but the image the unit
#      declares in its own `container`; a unit that declares one has no job
#      that runs it without. A setup action
#      (`uses: <owner>/setup-<tool>`) has a pin for that tool in the map's
#      `tools`, at the version it asks for; one with no `-version` key, or
#      one that reads the version from a file (a `-version-file` key), is a
#      finding, since there is nothing to compare with the pin. A step that
#      uses a local action (`uses: ./...`) is a finding: the steps inside it
#      are not read. A job that runs no unit at all, one made of `uses:`
#      steps or of setup commands alone, is listed as not covered until a
#      `hosted_only` entry accounts for it, and so is a job that calls a
#      reusable workflow no `hosted_only` entry names.
#      A job that runs a unit runs one unit, and before it exactly the
#      unit's `setup`: the same commands in the same order, which the runner
#      starts in the unit's clone before the unit. Any other `run:` step
#      before the unit, a setup command the job leaves out, and a setup
#      command anywhere but before its unit are findings, and so is a second
#      unit in the same job. In
#      the unit's job a `uses:` step is `actions/checkout`, given no key
#      but `fetch-depth`, `persist-credentials` and `show-progress`, or
#      `actions/setup-<tool>`, given no key but the one naming its version.
#      Any other action there, and any other `with` key on those two, is a
#      finding: `ref`, `submodules` or `lfs` on a checkout, an action that
#      installs a tool under another name, one that generates code. A
#      `uses:` step after the unit's is held to the same list: it changes
#      nothing the unit sees, and when it fails the hosted job fails where
#      the local run passed.
#   3  Every unit's `run` is a step of at least one such job, in a workflow
#      a pull request itself starts (a `pull_request` or
#      `pull_request_target` trigger). A workflow only `merge_group` starts
#      is read by rule 2 and does not count as running a unit.
#   4  A job with a macOS runner runs only `per-platform` units, and a
#      `per-platform` unit has a job on Linux and a job on macOS. A unit
#      with no class is `linux-bound`. A job that runs a unit has no matrix
#      dimension but its runner, no matrix written as one expression, and
#      no runner label the reader does not know.
#   5  A `neutral` unit gives a reason, and a `hosted_only` entry gives one
#      of the fixed reasons (pr-state, secret, write-token, runner-timing,
#      clean-install, required-check).
#   6  A unit's `paths` is its workflow's path filter (the `paths` of its
#      pull_request trigger, or of pull_request_target where it has no
#      pull_request trigger), the same globs in the same order, and absent
#      where the workflow has none.
#   7  With --default-map: every unit the default branch's map declares is
#      declared by the map under test. A unit the commit removed is a
#      finding, so its hosted job can't be turned into one that is not
#      covered.
#
# What fails, and what is only listed. Three things fail the check, exit 1:
#   - a declared unit's disagreement: a finding of rules 2 to 6 that names a
#     unit or a unit's job. A job is a unit's when one of its steps runs the
#     unit, or names the unit's script without being its `run`;
#   - a unit the default branch's map declares and the map under test does
#     not (rule 7, checked when the default branch's map is given);
#   - a `hosted_only` entry whose reason is off the fixed list (rule 5).
# A map that can't be read or that breaks a field rule is no finding: the
# check exits 2 and compares nothing. What rule 2 finds in a job that is no
# unit's is only listed: each such line is printed with `not covered:` before
# its rule, their count follows, and none of them changes the exit code. A
# repository can so declare a few units and leave the rest of its hosted
# jobs as they are.
#
# The reader's header says how a step, a platform, a runner label and a
# `hosted_only` match are read, and holds the list of actions and `with`
# keys. scripts/local-ci.sh runs this check on the merged tree, with the
# default branch's map as --default-map, in every run in which a unit is
# declared, whether or not the change selects one.
#
# Requires jq and mikefarah yq v4.
#
# Exit codes:
#   0 - nothing fails: no finding names a declared unit, its job, a removed
#       unit or a `hosted_only` reason; the lines that are not covered, if
#       any, are on standard output with their count, and the closing line
#       says how many jobs run a unit and how many are not covered
#   1 - one finding or more, each on its own line of standard output naming
#       its rule, the workflow, and the job, unit or script
#   2 - usage error, a missing tool, a map or workflow that can't be read,
#       or a comparison whose output stops short of its closing line
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)

usage_error() {
    echo "check-ci-coverage: $*" >&2
    echo "usage: check-ci-coverage.sh [--root <dir>] [--map <file>] [--default-map <file>] [--table] [<workflow file>...]" >&2
    exit 2
}

ROOT=""
MAP=""
DEFAULT_MAP=""
TABLE=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --root)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--root needs a directory"
            ROOT=$2; shift 2 ;;
        --map)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--map needs a file"
            MAP=$2; shift 2 ;;
        --default-map)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--default-map needs a file"
            DEFAULT_MAP=$2; shift 2 ;;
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
def norm: if length > 0 then [(.[0] | ltrimstr("./"))] + .[1:] else . end;
($m[0]) as $model
| $model.map as $map
| ($reasons | split(" ")) as $fixed
| [$model.jobs[] | select(.hosted_only == null)] as $jobs
# What runs a unit, for rules 3, 4 and 6: the jobs of a workflow a pull
# request itself starts. A workflow only the merge queue starts is read by
# rule 2 and does not count here.
| [$jobs[] | select(.pr_started) | . as $j | .steps[] | select(.unit != null)
   | {unit, workflow: $j.workflow, job: $j.job, platforms: $j.platforms, filter: $j.filter,
      paths_ignore: $j.paths_ignore}] as $runs
| [
    # rule 2
    ($jobs[] | . as $j | "\(.workflow): job \(.job)" as $at
     | (
       (if .uses != null then
          "rule 2: \($at): calls the reusable workflow \(.uses), which no hosted_only entry accounts for"
        else empty end),
       (if .workdir and ((.steps | length) > 0) then
          "rule 2: \($at): sets a default working directory; a unit runs from the root of the repository"
        else empty end),
       # A job that runs no unit, and has no step that is a finding of its
       # own, is one nothing accounts for: steps that are all `uses:`, or
       # setup commands alone.
       (if .uses == null and (.steps | all(.kind == "command" and .setup and (.workdir | not))) then
          "rule 2: \($at): runs no unit, and no hosted_only entry accounts for it; a job a workstation can not run says so with a hosted_only entry"
        else empty end),
       # A setup action installs a tool on the hosted runner. The local run
       # has it only through a pin, so the action needs one of its name: the
       # tool, or the tool with a version suffix (python3 for python).
       (.setup_actions[] | . as $a
        | (first($map.tools | to_entries[] | select(.key == $a.tool or (.key | sub("[0-9.]+$"; "")) == $a.tool)) // null) as $pin
        # The version an action asks for is brought to the form a pin is
        # written in before the two are compared. A leading v is dropped,
        # because an action accepts v1.2 and a pin is written 1.2. A trailing
        # .x is dropped, because 3.x asks for any release of 3. What is left
        # matches the pin when it is the pin or a leading part of it ending
        # at a dot: an action that asks for 3.12 gets the newest 3.12
        # release, so a pin at 3.12.3 agrees with it and a pin at 3.120.0
        # does not.
        | ($a.version | if . == null then null else sub("^v"; "") | sub("\\.x$"; "") end) as $v
        | if $pin == null then
            "rule 2: \($at): step \($a.n) uses \($a.uses), which installs \($a.tool)\(if $v != null then " " + $v else "" end), and the tools section pins no \($a.tool)"
          elif $a.version_file != null then
            "rule 2: \($at): step \($a.n) uses \($a.uses) with \($a.version_file), a file the check does not read, so the version of \($a.tool) it installs can not be compared with the pin of \($pin.key) at \($pin.value.version)"
          elif $v == null then
            "rule 2: \($at): step \($a.n) uses \($a.uses) with no -version key, so the version of \($a.tool) it installs can not be compared with the pin of \($pin.key) at \($pin.value.version)"
          # A version written as an expression has no value in the file to
          # compare.
          elif ($v | test("\\$\\{\\{") | not)
               and $pin.value.version != $v and ($pin.value.version | startswith($v + ".") | not) then
            "rule 2: \($at): step \($a.n) uses \($a.uses), which installs \($a.tool) \($v), and the tools section pins \($pin.key) at \($pin.value.version)"
          else empty end),
       # A local action holds steps of its own, which the reader does not
       # open: what it runs is in no unit.
       (.local_actions[]
        | "rule 2: \($at): step \(.n) uses the local action \(.uses), whose steps the check does not read; a job that needs one says so with a hosted_only entry"),
       # What a job does around its unit. The runner starts each unit from a
       # fresh clone of the merge commit and runs nothing before it, so a
       # hosted unit that starts from more than its checkout and its pinned
       # tools is not the unit the local run covers.
       ([.steps[] | select(.unit != null)] as $us
        | select(($us | length) > 0)
        | ($us | map(.unit) | unique) as $ids
        | (if ($ids | length) > 1 then
             "rule 2: \($at): runs more than one unit (\($ids | join(", "))); the runner starts each unit from a fresh checkout, and here a later one starts from what an earlier one left"
           else empty end),
          # The `run:` steps before the unit are the unit`s setup, the same
          # commands in the same order: the runner starts those, and nothing
          # else, in the unit`s clone before the unit. A step there that sets
          # a working directory is left to the working-directory finding
          # below, and an inline step to its own.
          ($us[0] as $u
           | ($map.units[] | select(.id == $u.unit) | .setup | map(norm)) as $exp
           | [$j.steps[] | select(.n < $u.n)] as $before
           | ($before | to_entries[] | .key as $k | .value as $s
              | select($s.kind == "command" and ($s.workdir | not) and $exp[$k] != $s.argv)
              | "rule 2: \($at): \($s | step_name) runs \($s.argv | cmd) before unit \($u.unit), and unit \($u.unit) declares \(if $exp[$k] == null then "no setup command at that place" else "the setup command " + ($exp[$k] | cmd) + " there" end): what a job runs before a unit is the setup the unit declares, in the same order, or the local run starts the unit from something else"),
             (range(($before | length); ($exp | length)) as $k
              | "rule 2: \($at): unit \($u.unit) declares the setup command \($exp[$k] | cmd), and the job does not run it before the unit: the local run prepares the unit with it and the hosted one does not")),
          # An action in the job of a unit that is not on the list, or a
          # listed one given a key that is not, before the unit or after it.
          # One after the unit changes nothing the unit sees, and it still
          # runs in the hosted job: when it fails, that job fails where the
          # local run passed. A local action is reported above.
          ($j.uses_steps[] | select(.uses | startswith("./") | not) | . as $a
           | $us[0] as $u
           | (if $a.n < $u.n then "before" else "after" end) as $where
           | if ($a.listed | not) then
               "rule 2: \($at): step \($a.n) uses \($a.uses) \($where) unit \($u.unit), and it is not one of the actions a job that runs a unit may use (actions/checkout, actions/setup-<tool>): \(if $where == "before" then "what it installs or writes is nothing the local run has" else "the local run has no such step, so the hosted job can fail there where the local run passes" end)"
             else
               ($a.with_unlisted[]
                | "rule 2: \($at): step \($a.n) uses \($a.uses) with \(.) \($where) unit \($u.unit), and \(.) is not a key the check lists for that action, so the hosted job can differ from the local run")
             end)),
       # A job that runs a unit runs it on the runner itself, or in the
       # image the unit declares, and with no service beside it: the local
       # run starts neither.
       (([.steps[] | select(.unit != null) | .unit] | unique) as $ids
        | (if .container != null then
             $ids[] as $id
             | ($map.units[] | select(.id == $id)) as $u
             | select($u.container == null or $u.container != $j.container.image)
             | "rule 2: \($at): runs unit \($id) in the container \($j.container.image // "(no image)"), and unit \($id) declares \(if $u.container == null then "no container" else "the container " + $u.container end)"
           # The other direction: the local run starts the unit in the image
           # it declares, and this job starts it on the runner itself.
           else
             $ids[] as $id
             | ($map.units[] | select(.id == $id)) as $u
             | select($u.container != null)
             | "rule 2: \($at): runs unit \($id) with no container, and unit \($id) declares the container \($u.container), which a local run starts it in"
           end),
          (if (.services | length) > 0 and ($ids | length) > 0 then
             "rule 2: \($at): runs \($ids | map("unit " + .) | join(", ")) beside services (\(.services | join(", "))); a unit is started with no service beside it"
           else empty end)),
       # A matched step runs under exactly what its unit declares: no shell,
       # its own or a default from its job or workflow, and the same
       # variables with the same values, read in both directions.
       (.steps[] | select(.unit != null) | . as $s
        | ($map.units[] | select(.id == $s.unit)) as $u
        | ($map.env + $u.env) as $declared
        | (if $s.shell != null then
             "rule 2: \($at): \($s | step_name) has shell: \($s.shell) (from \($s.shell_from)) for \($s.argv | cmd); a unit is started with no shell"
           else empty end),
          ($s.env[] | . as $e
           | if ($declared | has($e.name) | not) then
               "rule 2: \($at): \($s | step_name) runs unit \($u.id) with \($e.name)=\($e.value) (\($e.from)), and unit \($u.id) declares no \($e.name) in its env or in local_ci.env"
             elif $declared[$e.name] != $e.value then
               "rule 2: \($at): \($s | step_name) runs unit \($u.id) with \($e.name)=\($e.value) (\($e.from)), and unit \($u.id) declares \($e.name)=\($declared[$e.name])"
             else empty end),
          ($declared | to_entries[] | . as $d
           | select(any($s.env[]; .name == $d.key) | not)
           | "rule 2: \($at): \($s | step_name) runs unit \($u.id), which declares \($d.key)=\($d.value) in \(if ($u.env | has($d.key)) then "its env" else "local_ci.env" end), and no workflow, job or step env sets \($d.key) for the step")),
       # $first is the step of the job that runs its unit. A command before
       # it is held to the unit`s setup above, so it is not reported again
       # here.
       (([.steps[] | select(.unit != null) | .n] | .[0]) as $first
        | (.steps | all(.kind == "command" and .setup and (.workdir | not))) as $only_setup
        | .steps[]
        | if .kind == "inline" then
            "rule 2: \($at): \(step_name) is an inline step (\(.why)), not one call of a repository script: \(.text | .[0:120])"
            # An inline step that names the script of a unit is the step of
            # that unit, and the line says which.
            + (if .near != null then
                 ((.near as $n | $map.units[] | select(.id == $n) | .run) as $run
                  | "; it names \($run | norm | .[0]), the script of unit \(.near), which declares \($run | cmd): a step that runs the script of a unit is the step of that unit, and runs it as the unit declares")
               else "" end)
          elif .workdir then
            "rule 2: \($at): \(step_name) sets a working directory for \(.argv | cmd); a unit runs from the root of the repository"
          elif .unit != null or ($first != null and .n < $first) or $only_setup then empty
          elif .setup then
            "rule 2: \($at): \(step_name) runs \(.argv | cmd), a setup command of a unit, where it is not before that unit: a setup command runs before the unit that declares it and nowhere else"
          else
            if .near != null then
              (.near as $n | $map.units[] | select(.id == $n) | .run) as $run
              | if ($run | norm)[0] == .argv[0] then
                  "rule 2: \($at): \(step_name) runs \(.argv | cmd), and unit \(.near) declares \($run | cmd): the script is the same and the arguments are not"
                else
                  "rule 2: \($at): \(step_name) runs \(.argv | cmd), which names \($run | norm | .[0]), the script of unit \(.near), and unit \(.near) declares \($run | cmd): a step that runs the script of a unit is the step of that unit, and runs it as the unit declares"
                end
            else
              "rule 2: \($at): \(step_name) runs the script \(.argv | cmd), which no unit names and no hosted_only entry accounts for"
            end
          end)
       # A job belongs to a unit when one of its steps runs a unit, or runs
       # the script of a unit with other arguments. What is found in any
       # other job is not covered, and is listed without failing the check.
       ) | if ($j.steps | any(.unit != null or .near != null)) then . else "not covered: " + . end),
    # rule 3
    ($map.units[] | . as $u
     | select(any($runs[]; .unit == $u.id) | not)
     | "rule 3: unit \(.id) names \(.run | cmd), which no pull-request job runs\(if any($jobs[] | select(.pr_started | not) | .steps[]; .unit == $u.id) then "; a workflow only the merge queue starts runs it, which does not count" else "" end)"),
    # rule 4
    ($jobs[] | . as $j
     | [.steps[] | select(.unit != null) | .unit] | unique | .[] as $id
     | ($map.units[] | select(.id == $id)) as $u
     | if ($j.platforms | length) == 0 then
         "rule 4: \($j.workflow): job \($j.job) runs unit \($id), and its runs-on names neither a Linux nor a macOS runner the check can read"
       elif ($j.platforms | index("macos")) != null and $u.class != "per-platform" then
         "rule 4: \($j.workflow): job \($j.job) has a macOS leg and runs unit \($id), whose class is \($u.class); a job with a macOS leg runs only per-platform units"
       else empty end),
    ($jobs[] | . as $j
     | [.steps[] | select(.unit != null) | .unit] | unique | .[] as $id
     | (if ($j.runners.extra | length) > 0 then
          "rule 4: \($j.workflow): job \($j.job) runs unit \($id) under a matrix dimension other than the runner (\($j.runners.extra | join(", "))); a unit has one leg per platform and no other"
        else empty end),
       (if $j.runners.matrix_expr then
          "rule 4: \($j.workflow): job \($j.job) runs unit \($id) under a matrix written as one expression, whose legs the check can not read; a unit has one leg per platform and no other"
        else empty end),
       # The reader decides which labels are unknown; this only prints them.
       ($j.runners.unknown[]
        | "rule 4: \($j.workflow): job \($j.job) runs unit \($id) on the runner \(.), which is neither Linux nor macOS; the classes cover those two platforms")),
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
       else empty end),
    # rule 7: $default is [] without --default-map
    ($default[] | .units[] | . as $u
     | select(any($map.units[]; .id == $u.id) | not)
     | "rule 7: unit \(.id) is declared by the default branch map and not by this one: a commit can not take a unit out of what is declared, or the hosted job that ran it would read as not covered; the removal stands once it is on the default branch")
  ]
# The closing line: the caller takes output without it as a failed read.
| .[], "end-of-findings"
'
if [ -n "$DEFAULT_MAP" ]; then
    ccov_map_load "$DEFAULT_MAP" > "$T/default-map.json" || exit 2
else
    : > "$T/default-map.json" || exit 2
fi
if ! FINDINGS=$(jq -rn --slurpfile m "$T/model.json" --slurpfile default "$T/default-map.json" \
        --arg reasons "$CCOV_HOSTED_ONLY_REASONS" "$FINDINGS_JQ"); then
    echo "check-ci-coverage: could not compare the workflows with the map" >&2
    exit 2
fi
# The findings end with a closing line. Output that lacks it (a jq that was
# killed, or that printed nothing and exited 0) is a read that failed, and
# never "no finding".
case "$FINDINGS" in
    end-of-findings|*$'\n'end-of-findings) ;;
    *)
        echo "check-ci-coverage: could not compare the workflows with the map: the findings stop short of their closing line" >&2
        exit 2 ;;
esac

# The lines are split in this shell and not read from a here-document:
# before 5.1 bash writes one to a temporary file and skips the loop when the
# file can't be made, which would leave both counts at 0 and the exit at 0.
COUNT=0
NOT_COVERED=0
REST="$FINDINGS"$'\n'
while :; do
    LINE=${REST%%$'\n'*}
    REST=${REST#*$'\n'}
    [ "$LINE" != end-of-findings ] || break
    [ -n "$LINE" ] || continue
    printf 'check-ci-coverage: %s\n' "$LINE"
    case "$LINE" in
        "not covered: "*) NOT_COVERED=$((NOT_COVERED + 1)) ;;
        *) COUNT=$((COUNT + 1)) ;;
    esac
done
if [ "$NOT_COVERED" -gt 0 ]; then
    echo "check-ci-coverage: $NOT_COVERED not covered: in a hosted job that runs no unit, which a local run does not stand for"
fi
if [ "$COUNT" -gt 0 ]; then
    echo "check-ci-coverage: $COUNT finding(s): the workflows and the map's coverage disagree" >&2
    exit 1
fi

jq -rn --slurpfile m "$T/model.json" '
    ($m[0]) as $model
    | [$model.jobs[] | select(.hosted_only == null)] as $read
    | [$read[] | select(.steps | any(.unit != null))] as $covered
    | "check-ci-coverage: \($model.map.units | length) unit(s) agree with the \($covered | length) job(s) that run a unit, of \($model.jobs | length) job(s) in \([$model.jobs[].workflow] | unique | length) pull-request workflow(s); \(($read | length) - ($covered | length)) job(s) not covered; \(($model.jobs | length) - ($read | length)) hosted-only"'
exit 0
