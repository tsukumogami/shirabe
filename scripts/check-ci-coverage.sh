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
#      `tools`, at the version it asks for: in a job that runs a unit
#      exactly the pin (a leading `v` and a trailing `.x` dropped), since
#      `3.12` installs whichever 3.12 release is newest and the local run
#      provisions the pin itself; in any other job the pin or a leading part
#      of it ending at a dot. One with no `-version` key, or
#      one that reads the version from a file (a `-version-file` key), is a
#      finding, since there is nothing to compare with the pin. A step that
#      uses a local action (`uses: ./...`) is a finding, but for the suites
#      setup action below: the steps inside it are not read. A job that runs
#      no unit at all, one made of `uses:` steps or of setup commands alone,
#      is listed as not covered until a `hosted_only` entry accounts for it,
#      and so is a job that calls a reusable workflow no `hosted_only` entry
#      names.
#      A job that runs a unit runs one unit, and before it exactly the
#      unit's `setup`: the same commands in the same order, which the runner
#      starts in the unit's clone before the unit. Any other `run:` step
#      before the unit, a setup command the job leaves out, and a setup
#      command anywhere but before its unit are findings, and so is a second
#      unit in the same job. In
#      the unit's job a `uses:` step is `actions/checkout`, given no key
#      but `fetch-depth`, `persist-credentials` and `show-progress`;
#      `actions/setup-<tool>`, given no key but the one naming its version;
#      or, before the unit only, `actions/cache` given `path` and `key` (and
#      optionally `restore-keys`) with every path line under
#      `${{ runner.temp }}`, where a cache holds tools and never content of
#      the tree. Any other action there, any other `with` key on those, a
#      cache of any other path, and a cache after the unit is a finding:
#      `ref`, `submodules` or `lfs` on a checkout, an action that installs a
#      tool under another name, one that generates code, a cargo `target`
#      cache. A `uses:` step after the unit's is held to the same list: it
#      changes nothing the unit sees, and when it fails the hosted job fails
#      where the local run passed. One local action is allowed, before the
#      unit: `./.github/actions/setup-suites` given no input but `jq` and
#      `yq`. With `yq: 'true'` the map pins yq at the version its
#      action.yml installs (its YQ_VERSION, a leading `v` dropped), and the
#      pin's linux-x86_64 `provision` download has the sha256 the action
#      checks its download with (its YQ_SHA256); a pin at another version,
#      no pin, no such download, another digest, and an action file the
#      check can't read are findings. The action's macOS digest (its
#      YQ_SHA256_DARWIN_ARM64) and the sha256 of the pin's darwin-arm64
#      download are held to each other the same way, and one without the
#      other is a finding; a tree with neither has no macOS yq to compare.
#      It may also be given `rust`, `cargo-cache` and `koto`,
#      each only when every unit of the job lists it in its `suites_inputs`;
#      with `rust` the map pins rustc at the channel rust-toolchain.toml
#      names, and no such file, a channel that is no version, no pin and a
#      pin at another version are findings. Given any other input it is a
#      local action like any other.
#   3  Every unit's `run` is a step of at least one such job, in a workflow
#      a pull request itself starts (a `pull_request` or
#      `pull_request_target` trigger). A workflow only `merge_group` starts
#      is read by rule 2 and does not count as running a unit (a list-entry
#      unit: see below).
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
#      where the workflow has none (a list-entry unit: see below).
#   7  With --default-map: every unit the default branch's map declares is
#      declared by the map under test. A unit the commit removed is a
#      finding, so its hosted job can't be turned into one that is not
#      covered.
#
# A unit of a suite-list entry, one whose `run` is exactly
# `scripts/run-suites.sh --list <file> --only <entry>` (never behind `bash`),
# is run by the job whose `run:` step is `scripts/run-suites.sh --list
# <file>`, through `bash` or not; a step that adds `--report-not-run` runs no
# entry. The list is read with scripts/lib/suite-run.sh, as the runner reads
# it. Rule 3 needs a pull-request job that runs the list, a list the runner
# reads, the entry in it, `pr` among its events and no flag but `alone` and
# `ready-only`. Rule 6 needs the unit's `paths` to be the entry's globs with
# each run of `*` written `**` (the runner's `*` crosses `/`), then the list
# and the runner's own files, a change to which runs every entry; no `paths`
# for an entry whose paths are `*`; and no path filter on the workflow. Rule
# 2 holds the job to the env, shell, container, services, setup-action and
# allowed-action rules above, with two things set aside in the list step's
# env: the runner's own variables, which never reach an entry, and a value
# written as an expression, which the local run has no value for unless the
# unit declares one. Three runner variables decide whether the entry runs on
# a pull request at all, so a value written for them is held: SUITE_EVENT
# only `pr`, SUITE_READY only `1`, and no SUITE_SLICE. A unit that names the
# tool yq needs the suites setup action with yq on in its job. The `run:`
# steps before the list's step are, in order, the unit's setup commands and
# the steps its `list_setup` declares ({run, env} as written; the local run
# runs none of them), and nothing the unit declares is left out. The steps
# after the list's are listed as not covered, and so is each pull-request
# entry no unit names. The entry's command is compared with nothing: it is tree content, and the
# local run runs the same line through `run-suites.sh --only`.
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

# The digest the suites setup action checks its macOS arm64 yq download with,
# empty when it names none. Read here and not in ci-coverage-lib.sh, which
# /work-on's scripts load too and which reads the Linux one.
YQ_SHA_DARWIN=""
SUITES_ACTION="$ROOT/.github/actions/setup-suites/action.yml"
if [ -f "$SUITES_ACTION" ]; then
    YQ_SHA_DARWIN=$(sed -n 's/^[[:space:]]*YQ_SHA256_DARWIN_ARM64:[[:space:]]*//p' "$SUITES_ACTION" | sed -n '1p')
    YQ_SHA_DARWIN=${YQ_SHA_DARWIN%%[[:space:]#]*}
    YQ_SHA_DARWIN=${YQ_SHA_DARWIN#[\"\']}
    YQ_SHA_DARWIN=${YQ_SHA_DARWIN%[\"\']}
fi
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
# unit_ids: the units a job runs, by a step of their own or as entries of a
# list one of its steps runs.
def unit_ids: ([.steps[] | select(.unit != null) | .unit] + [.list_units[].unit]) | unique;
def trimmed: sub("^[ \\t]+"; "") | sub("[ \\t]+$"; "");
def kept_once: reduce .[] as $x ([]; if any(.[]; . == $x) then . else . + [$x] end);
def is_expr: test("\\$\\{\\{");
# uses_held($at; $ctx; $after): input a listed `uses:` step of a job that
# runs a unit. What it may not do there: come after the unit when it is
# allowed before one only, and cache a path outside the runner`s temporary
# directory.
def uses_held($at; $ctx; $after):
  . as $a
  | (if $a.before_only and $after then
       "rule 2: \($at): step \($a.n) uses \($a.uses) \($ctx), and it may come only before a unit: after one, the hosted job can fail there where the local run passes"
     else empty end),
    ($a.outside[]
     | "rule 2: \($at): step \($a.n) uses \($a.uses) with the path \(.) \($ctx), which is not under ${{ runner.temp }}: a cache anywhere else can put into the tree what the local run does not have");
($m[0]) as $model
| $model.map as $map
| ($model.lists // {}) as $lists
| ($reasons | split(" ")) as $fixed
| ($runner_vars | split(" ")) as $runner
| ($runner_dirs | split(" ")) as $rdirs
| [$model.jobs[] | select(.hosted_only == null)] as $jobs
# What runs a unit, for rules 3, 4 and 6: the jobs of a workflow a pull
# request itself starts. A workflow only the merge queue starts is read by
# rule 2 and does not count here. A list-entry unit is run by the job whose
# step runs its list, when its entry runs on pull requests.
| ([$jobs[] | select(.pr_started) | . as $j | .steps[] | select(.unit != null)
    | {unit, workflow: $j.workflow, job: $j.job, platforms: $j.platforms, filter: $j.filter,
       paths_ignore: $j.paths_ignore, list: null}]
   + [$jobs[] | select(.pr_started) | . as $j | .list_units[] | select(.entry.events | index("pr"))
      | {unit, workflow: $j.workflow, job: $j.job, platforms: $j.platforms, filter: $j.filter,
         paths_ignore: $j.paths_ignore, list: {file, entry}}]) as $runs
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
       # A job runs a unit when a step of it runs one or it runs a list a
       # unit is an entry of.
       ((([.steps[] | select(.unit != null)] | length) > 0 or (.list_units | length) > 0) as $runs_unit
        | .setup_actions[] | . as $a
        | (first($map.tools | to_entries[] | select(.key == $a.tool or (.key | sub("[0-9.]+$"; "")) == $a.tool)) // null) as $pin
        # The version an action asks for is brought to the form a pin is
        # written in before the two are compared. A leading v is dropped,
        # because an action accepts v1.2 and a pin is written 1.2. A trailing
        # .x is dropped, because 3.x asks for any release of 3. In a job
        # that runs a unit what is left has to be the pin itself: an action
        # that asks for 3.12 gets the newest 3.12 release, which moves, and
        # the local run provisions exactly the pin. In any other job it may
        # also be a leading part of the pin ending at a dot, so a pin at
        # 3.12.3 agrees with 3.12 and a pin at 3.120.0 does not; what that
        # job runs is listed as not covered whatever it asks for.
        | ($a.version | if . == null then null else sub("^v"; "") | sub("\\.x$"; "") end) as $v
        | if $pin == null then
            "rule 2: \($at): step \($a.n) uses \($a.uses), which installs \($a.tool)\(if $v != null then " " + $v else "" end), and the tools section pins no \($a.tool)"
          elif $a.version_file != null then
            "rule 2: \($at): step \($a.n) uses \($a.uses) with \($a.version_file), a file the check does not read, so the version of \($a.tool) it installs can not be compared with the pin of \($pin.key) at \($pin.value.version)"
          elif $v == null then
            "rule 2: \($at): step \($a.n) uses \($a.uses) with no -version key, so the version of \($a.tool) it installs can not be compared with the pin of \($pin.key) at \($pin.value.version)"
          # A version written as an expression has no value in the file to
          # compare.
          elif ($v | test("\\$\\{\\{") | not) and $pin.value.version != $v
               and ($runs_unit or ($pin.value.version | startswith($v + ".") | not)) then
            "rule 2: \($at): step \($a.n) uses \($a.uses), which installs \($a.tool) \($v), and the tools section pins \($pin.key) at \($pin.value.version)\(if $runs_unit and ($pin.value.version | startswith($v + ".")) then ": a job that runs a unit asks for exactly the pin, since \($v) installs whichever release of it is newest" else "" end)"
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
               "rule 2: \($at): step \($a.n) uses \($a.uses) \($where) unit \($u.unit), and it is not one of the actions a job that runs a unit may use (actions/checkout, actions/setup-<tool>, actions/cache under runner.temp): \(if $where == "before" then "what it installs or writes is nothing the local run has" else "the local run has no such step, so the hosted job can fail there where the local run passes" end)"
             else
               ($a.with_unlisted[]
                | "rule 2: \($at): step \($a.n) uses \($a.uses) with \(.) \($where) unit \($u.unit), and \(.) is not a key the check lists for that action, so the hosted job can differ from the local run"),
               ($a | uses_held($at; "\($where) unit \($u.unit)"; $where == "after"))
             end)),
       # The job of a list the entries of units run from is held to the same
       # list of actions, before the list`s step and after it: an action
       # off the list prepares the runner with what the local run has none
       # of, and one that fails fails the hosted job where the local run
       # passes. A local action is reported above.
       (if (.list_units | length) > 0 and ([.steps[] | select(.unit != null)] | length) == 0 then
          ([.list_units[].unit] | unique | join(", ")) as $names
          | ([.list_units[].n] | min) as $ln
          | ($j.uses_steps[] | select(.uses | startswith("./") | not) | . as $a
             | if ($a.listed | not) then
                 "rule 2: \($at): step \($a.n) uses \($a.uses) in the job that runs the list entries of units \($names), and it is not one of the actions a job that runs a unit may use (actions/checkout, actions/setup-<tool>, actions/cache under runner.temp): the local run has no such step"
               else
                 ($a.with_unlisted[]
                  | "rule 2: \($at): step \($a.n) uses \($a.uses) with \(.) in the job that runs the list entries of units \($names), and \(.) is not a key the check lists for that action, so the hosted job can differ from the local run"),
                 ($a | uses_held($at; "in the job that runs the list entries of units \($names)"; $a.n > $ln))
               end)
        else empty end),
       # The suites setup action given jq and yq alone: before the unit it
       # prepares, and the yq it installs is the map`s pin, read from its
       # action file in the tree under check.
       (.suites_actions[] | . as $sa
        | ([($j.steps[] | select(.unit != null) | .n), ($j.list_units[].n)] | min) as $fu
        | (if $fu != null and $sa.n > $fu then
             "rule 2: \($at): step \($sa.n) uses \($sa.uses) after the unit it would prepare, and it may come only before one: after one, the hosted job can fail there where the local run passes"
           else empty end),
          (if $sa.yq then
             ($lists.setup_suites // {ok: false, error: "it was not read"}) as $f
             | (first($map.tools | to_entries[] | select(.key == "yq")) // null) as $pin
             | if ($f.ok | not) then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses) with yq, and the check could not read the version it installs from .github/actions/setup-suites/action.yml: \($f.error)"
               elif $pin == null then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses), which installs yq \($f.version), and the tools section pins no yq"
               elif $pin.value.version != $f.version then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses), which installs yq \($f.version), and the tools section pins yq at \($pin.value.version)"
               # The action checks its Linux x86-64 download with YQ_SHA256,
               # and the local run provisions the same file by the pin`s
               # linux-x86_64 route: the two digests are one.
               elif ($pin.value.provision["linux-x86_64"].sha256 // null) == null then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses), which installs yq checked against the sha256 \($f.sha256 // "it does not name"), and the tools section gives yq no linux-x86_64 download in provision to hold it to"
               elif $f.sha256 != $pin.value.provision["linux-x86_64"].sha256 then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses), which installs the yq download whose sha256 is \($f.sha256 // "not named (no YQ_SHA256 line)"), and the tools section provisions yq on linux-x86_64 from the download whose sha256 is \($pin.value.provision["linux-x86_64"].sha256)"
               # The macOS arm64 download, compared both ways, so neither
               # place can drop or change its digest alone.
               elif ($pin.value.provision["darwin-arm64"].sha256 // "") != $yq_sha_darwin then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses), which installs the macOS arm64 yq download whose sha256 is \(if $yq_sha_darwin == "" then "not named (no YQ_SHA256_DARWIN_ARM64 line)" else $yq_sha_darwin end), and the tools section provisions yq on darwin-arm64 from \($pin.value.provision["darwin-arm64"].sha256 // null | if . == null then "no download" else "the download whose sha256 is " + . end)"
               else empty end
           else empty end),
          # rust, cargo-cache and koto: each for a unit that declares it in
          # its suites_inputs, and nothing else.
          (($j | unit_ids)[] as $id
           | ($map.units[] | select(.id == $id)) as $u
           | $sa.extra[] | select(. as $in | ($u.suites_inputs | index($in)) == null)
           | "rule 2: \($at): step \($sa.n) uses \($sa.uses) with \(.), and unit \($id) does not declare \(.) in its suites_inputs: an input of the suites setup action besides jq and yq prepares the hosted runner with what the local run does not have, and a unit takes it only by saying so"),
          # rust installs the stable toolchain, and rustup switches to the
          # channel rust-toolchain.toml names once cargo runs in the tree:
          # that channel is the compiler, and the map pins rustc at it.
          (if ($sa.extra | index("rust")) != null then
             ($lists.rust_toolchain // {ok: false, error: "it was not read"}) as $t
             | (first($map.tools | to_entries[] | select(.key == "rustc")) // null) as $pin
             | if ($t.ok | not) then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses) with rust, which installs the stable toolchain, and \($t.error): the toolchain a build gets then moves with each stable release, and no rustc pin can stand for it"
               elif ($t.channel | test("^[0-9]+\\.[0-9]+(\\.[0-9]+)?$") | not) then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses) with rust, and rust-toolchain.toml names the channel \($t.channel), which is no version: stable, beta and nightly move, and no rustc pin can stand for them"
               elif $pin == null then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses) with rust, which builds with \($t.channel) from rust-toolchain.toml, and the tools section pins no rustc"
               elif $pin.value.version != $t.channel then
                 "rule 2: \($at): step \($sa.n) uses \($sa.uses) with rust, which builds with \($t.channel) from rust-toolchain.toml, and the tools section pins rustc at \($pin.value.version)"
               else empty end
           else empty end)),
       # A list-entry unit that names yq gets the pinned yq on the hosted
       # runner from the suites setup action, with yq on.
       (([.list_units[].unit] | unique)[] as $id
        | ($map.units[] | select(.id == $id)) as $u
        | select(($u.tools | index("yq")) != null and (any($j.suites_actions[]; .yq) | not))
        | "rule 2: \($at): unit \($u.id) names the tool yq, and no step of the job uses ./.github/actions/setup-suites with yq: true, so the hosted entry runs with a yq the pin does not stand for"),
       # In a job that runs list entries alone, the run: steps before the
       # list`s step are what every entry starts from, held as the steps
       # before a unit are: in order, each is a setup command of the unit
       # (the local run runs it too) or a step its list_setup declares, run
       # text and own env as written (the local run runs none of those), and
       # nothing the unit declares is left out.
       (if (.list_units | length) > 0 and ([.steps[] | select(.unit != null)] | length) == 0 then
          ([.list_units[] | {unit, n, file}] | group_by(.unit) | map(.[0] + {n: (map(.n) | min)}))[] as $lu
          | ($map.units[] | select(.id == $lu.unit)) as $u
          | ($u.setup | map(norm)) as $exp
          | ($u.list_setup // []) as $decl
          | (reduce ($j.steps[] | select(.n < $lu.n and .kind != "list")) as $s
               ({si: 0, li: 0, bad: []};
                . as $st
                | if $s.kind == "command" and ($s.workdir | not) and $exp[$st.si] != null and $exp[$st.si] == $s.argv then .si += 1
                  elif $decl[$st.li] != null and $decl[$st.li].run == $s.raw and ($decl[$st.li].env // {}) == $s.own_env
                       and $s.shell == null and ($s.workdir | not) then .li += 1
                  else .bad += [$s] end)) as $r
          | ($r.bad[]
             | "rule 2: \($at): \(step_name) runs \(.text | .[0:120]) before the list \($lu.file), and unit \($u.id) declares it neither as a setup command nor in its list_setup at that place: what runs before the list is what every entry starts from"),
            (range($r.si; $exp | length) as $k
             | "rule 2: \($at): unit \($u.id) declares the setup command \($exp[$k] | cmd), and the job does not run it before the list \($lu.file)"),
            (range($r.li; $decl | length) as $k
             | "rule 2: \($at): unit \($u.id) declares in its list_setup the step that runs \($decl[$k].run | gsub("\n"; " ") | .[0:120]), and the job does not run it before the list \($lu.file), with that env, at that place")
        else empty end),
       # A job that runs a unit runs it on the runner itself, or in the
       # image the unit declares, and with no service beside it: the local
       # run starts neither.
       (unit_ids as $ids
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
       # variables with the same values, read in both directions. The step
       # that runs a list is matched to each unit of an entry it runs. Of
       # what it is given, the runner`s own variables never reach an entry`s
       # command, and a value the event gives (an expression) has none in
       # the file: the entry runs without it locally, and its unit`s reason
       # says what the command does then. A unit that declares such a
       # variable is still held to it.
       (([.steps[] | select(.unit != null) | {s: ., id: .unit, via_list: false}]
         + [.list_units[] | .n as $n | {s: first($j.steps[] | select(.n == $n)), id: .unit, via_list: true}])[]
        | .via_list as $via_list | .s as $s | .id as $pid
        | ($map.units[] | select(.id == $pid)) as $u
        | ($map.env + $u.env) as $declared
        | (if $s.shell != null then
             "rule 2: \($at): \($s | step_name) has shell: \($s.shell) (from \($s.shell_from)) for \($s.argv | cmd)\(if $via_list then ", which runs the list entry of unit " + $u.id else "" end); a unit is started with no shell"
           else empty end),
          # Three of the runner`s variables decide whether the entry runs on
          # a pull request at all: SUITE_EVENT may only be pr, SUITE_READY
          # only 1, each when written as a value, and a slice runs part of
          # the list.
          ($s.env[] | select($via_list) | . as $e
           | select(($e.name == "SUITE_EVENT" and ($e.value | is_expr | not) and $e.value != "pr")
                    or ($e.name == "SUITE_READY" and ($e.value | is_expr | not) and $e.value != "1")
                    or $e.name == "SUITE_SLICE")
           | "rule 2: \($at): \($s | step_name) runs the list entry of unit \($u.id) with \($e.name)=\($e.value) (\($e.from)): \(if $e.name == "SUITE_SLICE" then "a slice runs part of the list, and the entry may not be in it" else "the runner then leaves the entry out of a pull-request run, or skips it there" end)"),
          ($s.env[] | . as $e
           | select(($via_list | not)
                    or ((($runner | index($e.name)) == null)
                        and (($e.value | is_expr | not) or ($declared | has($e.name)))))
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
       # In a job whose units are list entries alone, the runner starts
       # each entry itself, from what the steps before it prepared for the
       # runner (a base for path skipping, a git identity). Those steps are
       # the runner`s, not an entry`s setup, so what is found in them is
       # listed and fails nothing; a step that names a unit`s script is
       # still that unit`s.
       (([.steps[] | select(.unit != null) | .n] | .[0]) as $first
        | (.steps | all(.kind == "command" and .setup and (.workdir | not))) as $only_setup
        | ((.list_units | length) > 0 and $first == null) as $list_only
        | ([.list_units[].n] | min) as $ln
        # The steps before the list`s step are held above.
        | .steps[] | select(($list_only and .n < $ln) | not) | . as $st
        | (if .kind == "list" then
            (if .workdir then
               "rule 2: \($at): \(step_name) sets a working directory for the list \(.list.file); the runner, and a unit, run from the root of the repository"
             else empty end)
          elif .kind == "inline" then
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
        | if $list_only and $st.near == null and $st.kind != "list" then "not covered: " + . else . end),
       # The entries of a list this job runs that run on pull requests and
       # that no unit names, listed as a step no unit names is; and a list
       # the runner refuses, when no unit names an entry of it (rule 3 has
       # the one a unit names).
       (.steps[] | select(.kind == "list" and (.list.report | not)) | . as $st
        | (($lists.files // {})[$st.list.file] // {ok: false, error: "it was not read"}) as $l
        | if $l.ok then
            ($l.entries[] | select(.events | index("pr")) | . as $e
             | select(any($map.units[]; .list != null and .list.file == $st.list.file and .list.entry == $e.name) | not)
             | "not covered: rule 2: \($at): \($st | step_name) runs the entry \($e.name) of \($st.list.file), which runs on pull requests, and no unit names it")
          elif any($map.units[]; .list != null and .list.file == $st.list.file) then empty
          else "not covered: rule 2: \($at): \($st | step_name) runs \($st.list.file), which the runner refuses: \($l.error)"
          end)
       # A job belongs to a unit when one of its steps runs a unit, or runs
       # the script of a unit with other arguments, or runs a list an entry
       # of which a unit names. What is found in any other job is not
       # covered, and is listed without failing the check.
       ) | if startswith("not covered: ") then .
           elif ($j.steps | any(.unit != null or .near != null)) or (($j.list_units | length) > 0) then .
           else "not covered: " + . end),
    # rule 3
    ($map.units[] | select(.list == null) | . as $u
     | select(any($runs[]; .unit == $u.id) | not)
     | "rule 3: unit \(.id) names \(.run | cmd), which no pull-request job runs\(if any($jobs[] | select(.pr_started | not) | .steps[]; .unit == $u.id) then "; a workflow only the merge queue starts runs it, which does not count" else "" end)\(if (.run | length) > 1 and (.run[0] == "bash" or .run[0] == "sh") and (.run[1:] | norm | .[0]) == "scripts/run-suites.sh" then "; a unit of a suite-list entry is written scripts/run-suites.sh --list <file> --only <entry>, without bash" else "" end)"),
    # rule 3, for a unit of a list entry: a pull-request job runs its list,
    # the runner reads the list, the list holds the entry, and the entry
    # runs on pull requests with flags the check knows.
    ($map.units[] | select(.list != null) | . as $u | .list as $l
     | ($lists.files // {})[$l.file] as $f
     | if any($jobs[] | select(.pr_started) | .steps[]; .kind == "list" and (.list.report | not) and .list.file == $l.file) | not then
         "rule 3: unit \(.id) names the entry \($l.entry) of \($l.file), and no pull-request job runs that list (scripts/run-suites.sh --list \($l.file))\(if any($jobs[] | select(.pr_started | not) | .steps[]; .kind == "list" and .list.file == $l.file) then "; a workflow only the merge queue starts runs it, which does not count" else "" end)"
       elif $f == null or ($f.ok | not) then
         "rule 3: unit \(.id) names the entry \($l.entry) of \($l.file), which the runner refuses: \($f.error // "it was not read")"
       else
         (first($f.entries[] | select(.name == $l.entry)) // null) as $e
         | if $e == null then
             "rule 3: unit \(.id) names the entry \($l.entry), which \($l.file) does not hold"
           elif ($e.events | index("pr")) == null then
             "rule 3: unit \(.id) names the entry \($l.entry) of \($l.file), whose events (\($e.events | join(","))) leave out pr: no pull request runs it"
           else
             ($e.flags | split(",")[] | select(. != "-" and . != "alone" and . != "ready-only")
              | "rule 3: unit \($u.id) names the entry \($l.entry) of \($l.file), whose flag \(.) the check does not know")
           end
       end),
    # rule 4
    ($jobs[] | . as $j
     | unit_ids | .[] as $id
     | ($map.units[] | select(.id == $id)) as $u
     | if ($j.platforms | length) == 0 then
         "rule 4: \($j.workflow): job \($j.job) runs unit \($id), and its runs-on names neither a Linux nor a macOS runner the check can read"
       elif ($j.platforms | index("macos")) != null and $u.class != "per-platform" then
         "rule 4: \($j.workflow): job \($j.job) has a macOS leg and runs unit \($id), whose class is \($u.class); a job with a macOS leg runs only per-platform units"
       else empty end),
    ($jobs[] | . as $j
     | unit_ids | .[] as $id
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
    ([$runs[] | select(.list == null) | {unit, workflow, filter, paths_ignore}] | unique | .[] | . as $r
     | ($map.units[] | select(.id == $r.unit)) as $u
     | if $r.paths_ignore then
         "rule 6: \($r.workflow): its pull_request trigger filters with paths-ignore, which the paths of unit \($u.id) can not state"
       elif $u.paths != $r.filter then
         "rule 6: \($r.workflow): unit \($u.id) declares paths \($u.paths | list) and the pull_request path filter is \($r.filter | list); the two must be the same list"
       else empty end),
    # rule 6, for a unit of a list entry: the runner runs the entry when a
    # change touches one of its paths, or the list, or a file of the runner
    # itself, and the workflow that runs the list filters nothing besides.
    # The runner matches a glob with case, where * crosses /; a unit`s glob
    # crosses / only with **, so each run of * is written **. An entry
    # whose paths are * always runs, and its unit has no paths.
    ([$runs[] | select(.list != null) | {unit, workflow, filter, paths_ignore, list}] | unique | .[] | . as $r
     | ($map.units[] | select(.id == $r.unit)) as $u
     | $r.list.entry as $e
     | if $r.paths_ignore or $r.filter != null then
         "rule 6: \($r.workflow): its pull_request trigger has a path filter (\(if $r.paths_ignore then "paths-ignore" else $r.filter | list end)) and runs the list \($r.list.file), whose entry \($e.name) has paths of its own; the paths of unit \($u.id) can state those of the entry alone"
       else
         (if ($e.paths | trimmed) == "*" then null
          else ([($e.paths | split(",")[] | trimmed | gsub("\\*+"; "**")), $r.list.file]
                + ($lists.protected // []) + $rdirs) | kept_once end) as $want
         | if $u.paths != $want then
             "rule 6: \($r.list.file): unit \($u.id) declares paths \($u.paths | list) and its entry \($e.name) runs for \($want | list): the paths of the entry with each * written **, then the list and the files of the runner, a change to which runs every entry; the two must be the same list"
           else empty end
       end),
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
if ! FINDINGS=$(jq -rn --arg yq_sha_darwin "$YQ_SHA_DARWIN" --slurpfile m "$T/model.json" --slurpfile default "$T/default-map.json" \
        --arg reasons "$CCOV_HOSTED_ONLY_REASONS" --arg runner_vars "$CCOV_RUNNER_VARS" \
        --arg runner_dirs "$CCOV_RUNNER_DIRS" "$FINDINGS_JQ"); then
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
    | [$read[] | select((.steps | any(.unit != null)) or ((.list_units // []) | length) > 0)] as $covered
    | "check-ci-coverage: \($model.map.units | length) unit(s) agree with the \($covered | length) job(s) that run a unit, of \($model.jobs | length) job(s) in \([$model.jobs[].workflow] | unique | length) pull-request workflow(s); \(($read | length) - ($covered | length)) job(s) not covered; \(($model.jobs | length) - ($read | length)) hosted-only"'
exit 0
