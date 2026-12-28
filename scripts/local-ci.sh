#!/usr/bin/env bash
#
# local-ci.sh - run a repository's declared checks on a pushed commit, the
# way a hosted pull-request run does
#
# Tests one commit, never a working directory. It clones the repository into
# a throwaway directory, fetches the default branch's current head from
# GitHub, merges the two as a hosted pull-request run does, and runs each
# selected coverage unit of the verification map from that clean copy. It
# needs no workflow session, no token for a public repository, and no
# repository setting, and it posts nothing.
#
# It runs the tested commit's scripts as you, with network access. Each unit
# sees a stated environment and none of your shell's variables but two
# toolchain directories (see "A unit's environment"), which keeps
# results repeatable and tokens out of a unit's variables. It is not a
# sandbox: a unit can still read your files by path. Run it on your own
# commits, or on commits whose scripts you have read. It refuses to run as
# root and never calls for more privilege.
#
# A unit starts from a tree, HOME and TMPDIR of its own, as each hosted job
# starts from a fresh checkout: the merged commit is kept in a repository no
# unit is given, and a unit gets a new clone of it, checked out at the merge
# commit, in a directory made for that unit and removed when it ends.
# Nothing one unit builds or writes reaches the next, in the tree or in its
# git repository (hooks, configuration, index flags, submodules), except in
# the --shared-build directory. A file a unit writes outside the directory it
# is given is not undone: a unit runs as you, and this is not a sandbox.
#
# The exception is the units one hosted job runs. A unit whose `run` is one
# entry of a suite list, `scripts/run-suites.sh --list <file> --only
# <entry>`, is run by the job that runs <file> (the drift check holds the
# two together), and that job runs every entry of the list in its one
# checkout, with one HOME and one runner temp, after one run of its setup.
# So units of the same list file whose hosted job runs on the same platform
# and whose other fields agree (every field but id, run, paths, reason,
# timeout_secs and class: env, tools, setup, list_setup, container,
# max_procs and any other key) form a group. The job's platform is Linux for
# a neutral or linux-bound unit, since the drift check allows a job on macOS
# per-platform units only, and this run's platform for a per-platform leg;
# so on Linux a neutral and a linux-bound unit of one list share. They run one
# after another, in the order they were selected, at the place of the
# group's first unit, in one directory, the tree, HOME and TMPDIR all three
# shared as the job shares them. The group's setup runs once, before the
# first of its units to get that far; when it fails, none of them starts.
# A unit of the group that fails or times out doesn't stop the next one,
# as an entry that fails doesn't stop the list. Each unit keeps its own line,
# outcome and record entry, whose `shared_tree_with` names the unit the
# directory was made for. A unit of another list, or with any other field
# different, gets a directory of its own, and so does every other unit.
#
# Usage:
#   scripts/local-ci.sh [--ref <branch>] [--commit <id> --unpushed]
#                       [--unit <id>]... [--list]
#                       [--shared-build <dir>] [--wait-secs <n>]
#
# Options:
#   (none)                    test the pushed head of the current branch; it
#                             refuses when the branch has no pushed head or
#                             the local head is another commit
#   --ref <branch>            test that branch's head on the remote, with no
#                             comparison with the local head
#   --commit <id> --unpushed  test a commit of the local repository; the
#                             report says it is unpushed
#   --unit <id>               run only this unit, whatever the change's paths
#                             select; may be given more than once
#   --list                    print the selected units and each one's class,
#                             with covered, not-covered or changed in the
#                             outcome's place (changed: the tested commit
#                             changes the unit's definition, so a run would
#                             not start it), and run none; it writes no
#                             record and exits 0, or 2 when a selected
#                             unit's definition could not be read, since it
#                             can then call the unit neither covered nor
#                             changed
#   --shared-build <dir>      let units share build output in this existing
#                             directory: each unit sees its path in
#                             LOCAL_CI_SHARED_BUILD, and the report and the
#                             record say it was used. It is the one place
#                             outside the throwaway directory a run writes,
#                             and the one thing that survives from a unit
#                             to the next
#   --wait-secs <n>           how long to wait for a slot when the machine is
#                             already running its limit of runs (default 900)
#   -h, --help                this message
#
# Units:
#   The map is .claude/shirabe-extensions/verification-map.json. The GitHub
#   repository whose default branch the commit is merged with is the one the
#   invoking checkout pushes to: the owner/name its remote's push URL ends
#   with, which no commit can edit. The map's `local_ci.repository` confirms
#   it: the run stops, naming both, when the default branch's map or the
#   tested commit's names another repository, and when neither names one. Its
#   `coverage` section declares the units: each an `id`, a `run` argument
#   array, a `class`, and optionally `paths`, `timeout_secs`, `max_procs`,
#   `reason` (why the class is right), `tools`, `env`, `container` and
#   `setup`. A unit's `setup` is what its hosted job runs before it: argument
#   arrays, each one call of a script of the tree, started in order in the
#   unit's own clone (once for a group's, in its shared one) and under the
#   unit's environment before the unit. A setup command that fails leaves
#   the unit not run, with the command named.
#   The units are those the default branch's map declares, together with any
#   the tested commit adds. A unit both sides declare is taken from the
#   default branch's side, so a commit can't remove or weaken the unit that
#   would fail it. When the tested commit changes a unit, the hosted run
#   starts the changed unit and the default branch's no longer stands for
#   it, so the unit is not run: its line and its record entry name each
#   changed field with both values, and the run exits 16. What is compared
#   is the unit as it would run on each side: every field of the unit but
#   `reason` (the reserved `tree_only` and `sliced_by` included, and any key
#   the runner does not know, which is kept as written and compared), its
#   effective `env` (the map's `local_ci.env` with the unit's own over it)
#   and `tool_pins`, the pin, the probe and, where declared, the `sha256` of
#   each tool it names (not its `provision` route, which changes how this
#   run obtains the pin and nothing a hosted run starts); and, for a unit that
#   starts one entry of a suite list, the command of that entry in each side's
#   list, under the name `suite list command` (null for a side whose list has
#   no such entry or can't be read). So a commit that changes a pin or `local_ci.env`
#   changes every unit that uses it, a unit the commit adds included. A unit
#   the commit removes from the map is changed too: its line says it was
#   removed, it is not run, and the run exits 16. The
#   hosted run is what covers a changed unit until the change is on the
#   default branch.
#
#   Each selected unit's fields are read together, by one checked read each
#   time they are needed. When that read fails the unit is not run: it is
#   never started with a field missing, so without its env, its tool pins or
#   its container. Nothing of such a unit is known, so its line and its
#   record entry give it the id `selected-unit-N`, N its place in the
#   selection, and the class `unknown`.
#
#   A unit with `paths` runs when the change touches a path one of its globs
#   matches; a unit without runs always. A unit the tested commit gives other
#   `paths` is selected when either side's reach the change, since the hosted
#   filter is the commit's. A glob is written with `*` and `**`: one holding
#   `?`, `[`, `]` or `!` is refused, since a hosted path filter reads those
#   another way.
#
#   A unit's class says which platform covers it: `neutral` on any,
#   `linux-bound` (also the class of a unit that declares none) on Linux
#   only, and `per-platform` one leg per platform, each covered only by a run
#   there. A unit or leg this platform can't cover is listed as not covered,
#   with the reason, and doesn't fail the run.
#
#   The map's `local_ci`, `tools` and units are read from the default
#   branch's side of the merge. What that side doesn't have yet (a new unit,
#   a new tool, the `local_ci` section itself) comes from the tested commit,
#   with one exception: a tool's `provision` route is read from the default
#   branch's side only, and never from the tested commit's.
#
# Drift check:
#   Every run in which a unit is declared first runs
#   scripts/check-ci-coverage.sh, the runner's own copy, on a clone of the
#   merge commit: the tested tree's hosted workflows against the tested
#   tree's map. It runs whether or not the change selects a unit, since a
#   commit can edit a unit's hosted step and widen the workflow's path filter
#   to reach its own change, which selects no unit here. The check's code and
#   its list of allowed actions come from the checkout the runner is started
#   from: started from the checkout of the commit under test, they are that
#   commit's, and only the recorded runner commit shows it. A unit that
#   passes here stands for a hosted job only while that job runs what the
#   unit declares, and a commit can edit a workflow step and leave the map
#   alone. The report says whether the two agree. Three things are findings:
#   a disagreement that names a declared unit or a unit's job, a unit the
#   default branch's map declares and the merged tree's map does not, and a
#   `hosted_only` entry whose reason is off the fixed list. What the check
#   finds in a hosted job that runs no unit is not covered: the report gives
#   its count and nothing fails. A finding is printed on stderr and the run
#   exits 17 once its units have run; a check that could not be made (no
#   mikefarah yq v4 on PATH, a workflow that can't be read) leaves the run
#   incomplete, exit 13. --list makes no drift check, and neither does a run
#   where no unit is declared, by the merged map or by the default branch's.
#   The check is given the default branch's map so a commit can't take a
#   unit out of what is declared and leave its hosted job not covered.
#
# A unit's environment:
#   Each unit starts through `env -i` with the set local-ci/env.sh declares:
#   CI=true; HOME, TMPDIR, XDG_CONFIG_HOME and GH_CONFIG_DIR inside the
#   unit's own directory; a PATH of the directories of the tools this run
#   provisioned that the unit names, then those of the tools the default
#   branch pins and the system directories (a tool only the tested commit
#   adds puts no directory there, so it changes no other unit's programs; its
#   own unit finds it only in a directory already on that path); the
#   toolchain manager's home variables; TERM=dumb;
#   TZ=UTC; LANG and LC_ALL C.UTF-8, or C on a host whose `locale -a` lists
#   no C.UTF-8 (the report prints which); then the map's `local_ci.env`, then
#   the unit's own `env`. The file-creation mask is 022. A map may not set
#   PATH, HOME, TMPDIR, BASH_ENV, ENV or any name starting LD_ or DYLD_.
#
#   Nothing else of your shell reaches a unit, with two exceptions. RUSTUP_HOME
#   and CARGO_HOME carry your own values when you have set them, and
#   otherwise point at the toolchain manager's default directories under
#   your home when those exist. Through them a unit reads your cargo
#   configuration and any registry credentials kept there. CARGO_BUILD_JOBS
#   carries your value when it is a whole number from 1 to 9999, so a
#   host's limit on parallel compile jobs holds in every unit's build; any
#   other value is left out, with a line on stderr.
#
#   The tested tree is a git repository whose `origin` is the URL the default
#   branch was fetched from and whose one ref is origin/<default branch>, at
#   the commit the run merged; HEAD is the merge commit, detached. None of
#   your checkout's branches, tags or remotes are in it. It holds the whole
#   history, where a hosted checkout at its default depth holds one commit.
#   A unit's `tree_only` is reserved and changes none of this. The tree is a
#   clone made for the unit, or for the first unit of its group, so its
#   repository holds no hook, setting, index flag or initialised submodule
#   of a unit outside the group.
#
#   The run's directory has three parts. `unit` is what a unit is given: its
#   tree, HOME and TMPDIR. `runner` is the runner's own: the repository the
#   trees are cloned from, kept read-only, the units' logs and the tool
#   probes' output. No unit's variables point into `runner` and no container
#   mounts it. `provisioned` holds the tools this run provisioned, each
#   unpacked from a copy of its download hashed for this run; a unit that
#   names one has that tool's directory there first on its search path. What the runner decides from (each unit's line for the
#   record, each tool's probe answer) is held in its own memory, so a file a
#   unit writes there changes no result.
#
#   A tool no unit lists in `tools` is not pinned: bash, git, awk and the
#   rest run at whatever version the unit's search path holds. The report
#   and the record give the versions of bash and git the run used.
#
#   A unit's `tools` names entries of the map's `tools` section, each a
#   pinned `version` and the `probe` that prints the installed one. A probe's
#   program is a name found on the unit's search path or an absolute path: a
#   path inside the tree is refused when the map is read, on either side,
#   since it would be the tested commit's own script answering for the tool.
#   Every tool a unit about to start names is probed once, before the first
#   unit runs, and its answer is kept in the runner's memory, never in a
#   file. A probe starts in the file system's root and not in the tree, so
#   an argument written as a relative path names no script of the tested
#   commit. The version the probe prints has to equal the pin exactly.
#
#   A tool that is missing or at another version is provisioned when its
#   pin gives a route for this machine in `provision`: a download for
#   linux-x86_64, darwin-arm64 or darwin-x86_64 (the key is read from
#   uname, never from LOCAL_CI_PLATFORM), or for rustc `rustup toolchain
#   install <version> --profile minimal`, run with the rustup on the unit's
#   search path or in CARGO_HOME/bin. A download is fetched once, over
#   https only, into
#   ${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/tools/<tool>-<version>-<platform>,
#   and kept there only when its sha256 is the one the route pins, so a
#   later run downloads nothing. Every run copies it into the throwaway
#   directory, hashes the copy again and unpacks or installs that copy; a
#   cached file that no longer matches is refused, not downloaded over. The
#   provisioned copy is then probed with its directory first on the search
#   path, and has to print exactly the pin. That directory goes first on the
#   search path of every unit that names the tool, ahead of the host's copy,
#   which never stands in for the pin. When the tool can't be provisioned
#   (no route for this machine, a download that fails, a digest that
#   differs, a provisioned copy whose probe prints another version, no
#   rustup) the unit is not run, and its line says why. A tool with no
#   `provision` at all is not run as it always was. Routes are read from the
#   default branch's map only, as its units, pins and `local_ci` are: a
#   route picks the binary that answers for a pinned tool, so one the tested
#   commit adds or edits is not used, and until it is on the default branch
#   the tool is not provisioned (the hosted run covers the unit). A route is
#   not part of a unit's definition: it changes how the pin is obtained, not
#   the pin, so a commit that changes one changes no unit.
#
#   A unit with a `container` (an image named
#   by digest) runs in a disposable container from docker or podman, with the
#   unit's own directory mounted and nothing else, not privileged, with no
#   runtime socket, and as your user and group (--user, and under podman
#   that runs rootless --userns=keep-id), so what it writes there is yours;
#   without a runtime it is not run. A container unit does not start through
#   `env -i`: the runtime starts it, handed each variable of the set as an
#   --env flag except PATH, RUSTUP_HOME and CARGO_HOME, so it has the image's
#   own search path.
#
# Workstation:
#   One run at a time per machine unless LOCAL_CI_SLOTS says more; a run
#   beyond that waits (--wait-secs), then exits 14. A run needs the free disk
#   the map's `local_ci.min_free_gb` names (5 GB when it names none), read
#   from the invoking checkout before anything is cloned, or it exits 15.
#   That first figure is the working copy's, uncommitted edits included; the
#   figure of the committed map the run uses is enforced once it is fetched,
#   so the working copy can only raise it, and the report and the record say
#   which figure held and where it came from.
#   Those defaults are defined in local-ci/slots.sh. Slots and records are
#   kept under ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/local-ci and the
#   throwaway directory under ${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/runs
#   and provisioned tools' downloads under
#   ${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/tools,
#   all mode 0700; a directory there that is a symbolic
#   link or another user's is refused, and no other place is used instead.
#   What a killed run left is removed at the next start.
#
# Report:
#   The environment set; the versions of bash and git, the runner's own
#   commit (the checkout this script runs from, and whether the runner's own
#   files there have uncommitted changes) and the free-disk threshold; the
#   tested commit, the repository, the default branch's commit and the URL it
#   was fetched from, the merge commit and the
#   platform; what the drift check found; one line per pinned tool a unit
#   about to start names, saying whether the pin was found on the host or
#   provisioned, from which URL (or rustup command), from a cached download
#   or not, or why it could not be; then one line per unit with its id, class, outcome (passed,
#   failed, not-run, not-covered), duration and, for failed, not-run and
#   not-covered, the reason (a failed unit's is its exit status, or that it
#   timed out or was stopped); then whether shared build output was used,
#   the record's path and the total wall time. A line says so when
#   LOCAL_CI_GITHUB_URL or LOCAL_CI_PLATFORM replaced a default. The last 200
#   lines a failed unit printed go to stderr.
#
#   The record is one JSON file per run, mode 0600. It holds `schema`,
#   `started_at`, `total_secs` and `exit_code`; `outcome`, the run in one
#   word, decided by the same ladder as the exit code: `failed` (1),
#   `definition-changed` (16: the tested commit changes a selected unit),
#   `workflows-disagree` (17: the drift check has a finding), `incomplete`
#   (13: a unit was not run for another reason, or the drift check could not
#   be made), `no-units`
#   (the change selected none), `not-covered` (none of the selected units is
#   covered on this platform) or `passed`; the last three exit 0, and only
#   `passed` is a pass. The three commits, `commit` (with `commit_pushed`),
#   `default_commit` (with `default_branch`) and `merge_commit`; `maps`, the
#   map file of the default branch's commit and of the merge commit as git
#   names them (blob ids, null for a side with no map), which say what
#   definitions the result was produced with; `repository`, `default_url`,
#   `default_url_effective` (the URL git read after any `insteadOf` rewrite
#   of the caller's configuration), `default_url_rewritten` (whether the two
#   differ) and `github_url_overridden`; `platform`, `platform_override` and
#   `platform_uname`; `selection` (by the change's paths, or the ids named
#   with --unit) and `units_not_selected`, the declared units the run did
#   not select; `runner` (its commit, and whether its own files had
#   uncommitted changes: this script, local-ci/, verification-lib.sh, the
#   suite list's readers verification-changed.sh, lib/suite-run.sh and
#   lib/suite-skip.sh, and
#   the drift check's check-ci-coverage.sh and ci-coverage-lib.sh);
#   `env_names` and `locale`; `min_free_gb` (the threshold, and `from`, one
#   of default-branch, tested-commit, runner-default, working-copy);
#   `host_tools`, the bash and git versions, null for one not on the unit's
#   search path; `tools`, for each probed tool: `pinned`; `source`, `host`
#   or `provisioned` when the pin was met and null when it was not; `found`,
#   the version the units ran with (the host's when the pin was not met);
#   `why`, why the host's probe found none; `host_found`, the version on the
#   host; `provisioned_from`, the URL or rustup command a provisioning used,
#   null when none was tried; `provision_cached`, true when a cached
#   download was used; and `provision_why`, why provisioning failed; `drift_check`, its `outcome` (agree,
#   findings, not-run, or not-needed for a run in which no unit is
#   declared), its
#   `findings`, the `reason` it was not run and `program_overridden`, true
#   when LOCAL_CI_DRIFT_CHECK replaced the check; `shared_build`; and
#   `units`, one line
#   each: `id` (`selected-unit-N`, with the class `unknown`, for a unit
#   whose fields could not be read), `platform` (the one the line answers
#   for, never null: the
#   leg of a per-platform unit, linux for a linux-bound one, the run's for a
#   neutral one), `class`, `outcome`, `duration_secs`, `reason` (which
#   stands alone, without the report beside it), `definition_changed`,
#   each changed field with both values, null for an unchanged unit, and
#   `shared_tree_with`, the id of the unit of its group whose tree, HOME and
#   TMPDIR it was given, null for a unit given its own. It holds no unit
#   output.
#
#   A record is evidence of what an honest run did. It is not evidence
#   against a hostile author: the repository the trees are cloned from and
#   the directory the records are kept in are writable by the same user the
#   units run as, so a unit, or the person running it, can write either. A
#   later gate that reads a record relies on who made the signoff and who
#   wrote the pull request (the maintainer, both), not on the record
#   resisting tampering.
#
# Environment:
#   LOCAL_CI_PLATFORM     linux or macos: the platform to answer for, in
#                         place of the one uname reports; it is for tests
#   LOCAL_CI_GITHUB_URL   the URL the repository name is appended to, in
#                         place of https://github.com; it is for tests, and
#                         the report and the record say when it is set
#   LOCAL_CI_SLOTS        how many runs this machine holds at once
#   LOCAL_CI_UID          the user id to answer for, in place of the real
#                         one; it is for tests
#   LOCAL_CI_FREE_GB      the free disk to answer with, in whole gigabytes,
#                         in place of the measured figure; it is for tests
#   LOCAL_CI_DRIFT_CHECK  a program to run as the drift check, in place of
#                         the runner's scripts/check-ci-coverage.sh; it is
#                         for tests, and the report and the record say when
#                         it is set
#   LOCAL_CI_PROVISION_FILE_URLS
#                         1: a tool's provision route may be a file:// URL
#                         as well as an https one; it is for tests
#   LOCAL_CI_RUSTUP       the program to run as rustup for a rustup route,
#                         in place of the one on the unit's search path or
#                         in CARGO_HOME/bin; it is for tests
#   XDG_CACHE_HOME        the throwaway directory is made under
#                         $XDG_CACHE_HOME/shirabe/local-ci/runs (default
#                         $HOME/.cache) and removed when the run ends;
#                         provisioned tools' downloads are kept under
#                         $XDG_CACHE_HOME/shirabe/local-ci/tools
#   XDG_STATE_HOME        slots and records are kept under
#                         $XDG_STATE_HOME/shirabe/local-ci (default
#                         $HOME/.local/state)
#
# Exit codes:
#   0  - every selected unit passed or is not covered on this platform; also
#        a run that selected no unit, which the record's `outcome` tells
#        apart
#   1  - a unit failed; also when another unit of the same run was not run
#   2  - usage error, or no usable map; also --list when a selected unit's
#        definition could not be read; also a run that can't be set up
#        (started as root, a directory of the runner's that is a symbolic
#        link or another user's, a git too old to build the merge, a remote
#        or URL that doesn't answer, a commit with no history in common with
#        the default branch)
#   10 - the branch has no pushed head
#   11 - the local head differs from the pushed head
#   12 - the commit conflicts with the default branch
#   13 - a unit was not run (a pinned tool is missing or at another
#        version and could not be provisioned, a container unit has no runtime, its program can't be
#        started, a setup command of its own failed or could not start, its
#        own tree, HOME and TMPDIR could not be made, or its fields or its
#        env could not be read); also when the drift check could not be
#        made. In both cases only when no unit failed (1), none was changed
#        (16) and the drift check has no finding (17)
#   14 - no slot became free within the wait
#   15 - free disk is below the threshold
#   16 - a unit was not run because the tested commit changes its
#        definition or removes it from the map; also when another unit was not run for a reason of 13
#   17 - the drift check has a finding: the tested tree's hosted workflows
#        and its map disagree, and no unit failed or was changed
#
# Signals:
#   Interrupted by SIGINT or SIGTERM, it stops the running unit and
#   everything the unit started, removes the throwaway directory, gives its
#   slot back, writes no record, and exits with the shell's status for the
#   signal, 130 or 143. First it says on stderr which unit it stopped, and
#   whether that unit's output already showed a failure, with the lines.
#
# What run-verification.sh reads from a stopped run's log:
#   The `local-ci: running <unit>` line, the unit's result line, the two
#   `local-ci: stopped while running <unit>: ...` lines, the drift check's
#   finding line, and the `--- <unit>: ...` lines around quoted output, which
#   it passes over. Its unit_stood and drift_found change with them.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

case "${1:-}" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
MAP_PATH=.claude/shirabe-extensions/verification-map.json
# How many lines of a failed unit's output the report shows.
FAILED_LOG_LINES=200

# The map's reading and a command's bounded execution are the work-on
# supervisor's, sourced from the library it sources, so the two runners of
# the map can't come to read it differently.
# shellcheck source=../skills/work-on/scripts/verification-lib.sh
. "$SCRIPT_DIR/../skills/work-on/scripts/verification-lib.sh" \
    || { echo "local-ci: cannot load verification-lib.sh from $SCRIPT_DIR/../skills/work-on/scripts" >&2; exit 2; }
# A suite list is read by vc_list_json, which the settling of a changed unit
# reads it by too.
# shellcheck source=../skills/work-on/scripts/verification-changed.sh
. "$SCRIPT_DIR/../skills/work-on/scripts/verification-changed.sh" \
    || { echo "local-ci: cannot load verification-changed.sh from $SCRIPT_DIR/../skills/work-on/scripts" >&2; exit 2; }
# shellcheck source=local-ci/tree.sh
. "$SCRIPT_DIR/local-ci/tree.sh" \
    || { echo "local-ci: cannot load local-ci/tree.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/env.sh
. "$SCRIPT_DIR/local-ci/env.sh" \
    || { echo "local-ci: cannot load local-ci/env.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/units.sh
. "$SCRIPT_DIR/local-ci/units.sh" \
    || { echo "local-ci: cannot load local-ci/units.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/tools.sh
. "$SCRIPT_DIR/local-ci/tools.sh" \
    || { echo "local-ci: cannot load local-ci/tools.sh from $SCRIPT_DIR" >&2; exit 2; }
# shellcheck source=local-ci/slots.sh
. "$SCRIPT_DIR/local-ci/slots.sh" \
    || { echo "local-ci: cannot load local-ci/slots.sh from $SCRIPT_DIR" >&2; exit 2; }

# Before anything is made: a unit is a commit's own script, and as root it
# could change the whole machine.
if [ "$(lci_uid)" = 0 ]; then
    echo "local-ci: refusing to run as root: a unit is the tested commit's own script and would run as root too. Run it as yourself; a unit that needs root declares a container" >&2
    exit 2
fi

usage_error() {
    echo "local-ci: $*" >&2
    echo "usage: local-ci.sh [--ref <branch>] [--commit <id> --unpushed] [--unit <id>]... [--list] [--shared-build <dir>] [--wait-secs <n>]" >&2
    exit 2
}

# --- options ----------------------------------------------------------------------

REF=""
COMMIT=""
UNPUSHED=0
LIST=0
# The ids --unit named, one per line.
ONLY=""
SHARED_BUILD=""
WAIT_SECS=$LCI_WAIT_SECS_DEFAULT
while [ "$#" -gt 0 ]; do
    case "$1" in
        --ref)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--ref needs a branch name"
            REF=$2; shift 2 ;;
        --commit)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--commit needs a commit id"
            COMMIT=$2; shift 2 ;;
        --unpushed) UNPUSHED=1; shift ;;
        --unit)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--unit needs a unit id"
            ONLY="$ONLY$2"$'\n'; shift 2 ;;
        --list) LIST=1; shift ;;
        --shared-build)
            [ "$#" -ge 2 ] && [ -n "$2" ] || usage_error "--shared-build needs a directory"
            SHARED_BUILD=$2; shift 2 ;;
        --wait-secs)
            [ "$#" -ge 2 ] || usage_error "--wait-secs needs a number of seconds"
            case "$2" in
                ""|*[!0-9]*) usage_error "--wait-secs is $2, not a whole number of seconds" ;;
            esac
            [ "${#2}" -le 6 ] || usage_error "--wait-secs is $2, longer than a wait can be"
            WAIT_SECS=$((10#$2)); shift 2 ;;
        -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
        *) usage_error "unknown argument: $1" ;;
    esac
done
if [ -n "$COMMIT" ] && [ "$UNPUSHED" -eq 0 ]; then
    usage_error "--commit tests a commit that may not be pushed, and needs --unpushed to say so"
fi
if [ -z "$COMMIT" ] && [ "$UNPUSHED" -eq 1 ]; then
    usage_error "--unpushed goes with --commit <id>"
fi
if [ -n "$COMMIT" ] && [ -n "$REF" ]; then
    usage_error "--ref and --commit name two different commits; give one"
fi

if [ -n "$SHARED_BUILD" ]; then
    if [ ! -d "$SHARED_BUILD" ]; then
        usage_error "--shared-build $SHARED_BUILD is not an existing directory; the runner makes nothing outside its own directories"
    fi
    SHARED_BUILD=$(CDPATH='' cd "$SHARED_BUILD" && pwd -P) || usage_error "--shared-build: could not enter the directory"
fi
SLOTS=${LOCAL_CI_SLOTS:-$LCI_SLOTS_DEFAULT}
case "$SLOTS" in
    ""|*[!0-9]*|0*|????*) echo "local-ci: LOCAL_CI_SLOTS is $SLOTS, not a number of runs from 1 to 999" >&2; exit 2 ;;
esac

for tool in git jq awk sed tr ps df find; do
    command -v "$tool" >/dev/null 2>&1 || { echo "local-ci: $tool is not on PATH" >&2; exit 2; }
done

# --- the invoking checkout --------------------------------------------------------

# A caller inside a git hook has these set; they would point every git call
# below at the caller's repository, the clone's included.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX

if ! SRC=$(git rev-parse --show-toplevel 2>/dev/null) || [ -z "$SRC" ]; then
    echo "local-ci: not inside a git checkout" >&2
    exit 2
fi

# What uname reports is kept beside the platform answered for, so a record
# made under LOCAL_CI_PLATFORM says which machine it was really made on.
UNAME=$(uname -s)
PLATFORM_OVERRIDE=${LOCAL_CI_PLATFORM:-}
case "$PLATFORM_OVERRIDE" in
    linux|macos) PLATFORM=$PLATFORM_OVERRIDE ;;
    "")
        case "$UNAME" in
            Linux) PLATFORM=linux ;;
            Darwin) PLATFORM=macos ;;
            *) echo "local-ci: unsupported platform $UNAME: the runner answers for Linux and macOS" >&2; exit 2 ;;
        esac
        ;;
    *) echo "local-ci: LOCAL_CI_PLATFORM is $LOCAL_CI_PLATFORM, not linux or macos" >&2; exit 2 ;;
esac
if [ "$PLATFORM" = linux ]; then OTHER_PLATFORM=macos; else OTHER_PLATFORM=linux; fi

# The invoking checkout's map says one thing only: the free disk a run needs,
# which is asked before anything is cloned. Everything a unit runs from is
# read after the merge, and the repository comes from the checkout's remote.
if ! HERE_MAP=$(verification_map_load "$SRC/$MAP_PATH" 2>&1); then
    echo "local-ci: no usable map in this checkout: ${HERE_MAP#verification-lib: }" >&2
    exit 2
fi
# The figure of the merged map is checked once the default branch is fetched.
MIN_FREE_GB=$(printf '%s' "$HERE_MAP" | jq -r --argjson d "$LCI_MIN_FREE_GB_DEFAULT" '
    .local_ci.min_free_gb? as $g
    | if $g == null then $d
      elif ($g | type) == "number" and $g == ($g | floor) and $g >= 0 and $g <= 100000 then $g
      else "refused" end')
if [ "$MIN_FREE_GB" = refused ]; then
    echo "local-ci: the map's local_ci.min_free_gb is not a whole number of gigabytes from 0 to 100000" >&2
    exit 2
fi

lci_tree_git_ok || exit 2

# --- which commit -----------------------------------------------------------------

if [ -n "$COMMIT" ]; then
    lci_tree_resolve "$SRC" commit "$COMMIT" || exit $?
elif [ -n "$REF" ]; then
    lci_tree_resolve "$SRC" ref "$REF" || exit $?
else
    lci_tree_resolve "$SRC" head || exit $?
fi

# --- which repository -------------------------------------------------------------

# The repository whose default branch the commit is merged with is the one
# this checkout pushes to, read from its git configuration. A commit can edit
# the map and can't edit that, so the map's local_ci.repository only confirms
# it, below, once both sides' maps are read.
lci_tree_repository "$SRC" || exit $?
REPOSITORY=$LCI_REPOSITORY
GITHUB_URL=${LOCAL_CI_GITHUB_URL:-https://github.com}
DEFAULT_URL="$GITHUB_URL/$REPOSITORY.git"

# --- the throwaway directory ------------------------------------------------------

START=$(date +%s)
STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
RUN=""
# The container runtime and the name of the container a unit is running in,
# empty between container units.
RUNTIME=""
CONTAINER=""
# Whether podman runs rootless, asked once: true, false, or unknown.
RUNTIME_ROOTLESS=""
container_stop() {
    [ -n "$CONTAINER" ] || return 0
    "$RUNTIME" rm -f "$CONTAINER" >/dev/null 2>&1
    CONTAINER=""
}
cleanup() {
    # Out of the tree first: a directory can't be removed from inside it on
    # every platform.
    cd / 2>/dev/null
    if [ -n "$RUN" ] && ! lci_remove_tree "$RUN"; then
        echo "local-ci: could not remove the throwaway directory $RUN: $LCI_UNREMOVABLE" >&2
    fi
    lci_slot_release
}
# The unit running now and its log, empty between units, and whether
# report_cut_off has said the unit had failed. One unit runs at a time; a
# runner that started several would have to keep these for each of them.
CUT_OFF_UNIT=""
CUT_OFF_LOG=""
CUT_OFF_FAILED=0
# report_cut_off [late]: when the running unit's output has a failure line, say
# so and print the lines, once. With `late`, once the unit has had its TERM,
# only a suite runner's own report of a suite that `had failed before the stop`
# counts (scripts/lib/suite-run.sh): any other failure line that came since may
# be the stop's own doing. The unit's log goes with the throwaway directory
# and a stopped run writes no record, so this report is all that is left of
# it; run-verification.sh reads the `stopped while running` line.
report_cut_off() {
    local lines
    [ -n "$CUT_OFF_UNIT" ] && [ "$CUT_OFF_FAILED" -eq 0 ] || return 0
    if [ "${1:-}" = late ]; then
        LC_ALL=C grep -qaE "$VL_FAILED_BEFORE_STOP_RE" "$CUT_OFF_LOG" 2>/dev/null || return 0
    fi
    lines=$(vl_failure_lines "$CUT_OFF_LOG")
    [ -n "$lines" ] || return 0
    CUT_OFF_FAILED=1
    {
        echo "local-ci: stopped while running $CUT_OFF_UNIT: its output already shows a failure"
        echo "--- $CUT_OFF_UNIT: its failure lines"
        printf '%s\n' "$lines"
        echo "--- $CUT_OFF_UNIT: end of output"
    } >&2
}
report_cut_off_late() { report_cut_off late; }
# quote_tail <unit> <what> <log>: the last lines of a unit's log, between the
# two lines run-verification.sh passes over. A unit stopped mid-line leaves no
# final newline, and the end line has to start its own line.
quote_tail() {
    echo "--- $1: the last $FAILED_LOG_LINES lines $2"
    tail -n "$FAILED_LOG_LINES" "$3"
    if [ -s "$3" ] && [ "$(tail -c 1 "$3" | wc -l)" -eq 0 ]; then echo; fi
    echo "--- $1: end of output"
}
interrupted() {
    # The unit has its own process group, so the signal that reached this
    # shell never reached it. Its log is read before the unit is stopped and
    # again as it stops, since a suite runner prints its running suites'
    # failures only then.
    report_cut_off
    if [ -n "$CUT_OFF_UNIT" ] && [ "$CUT_OFF_FAILED" -eq 0 ]; then
        echo "local-ci: stopped while running $CUT_OFF_UNIT: its output shows no failure so far" >&2
    fi
    verification_exec_stop report_cut_off_late
    container_stop
    echo "local-ci: interrupted" >&2
    exit "$1"
}
trap cleanup EXIT
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

CACHE=${XDG_CACHE_HOME:-}
STATE=${XDG_STATE_HOME:-}
if [ -z "$CACHE" ] || [ -z "$STATE" ]; then
    if [ -z "${HOME:-}" ]; then
        echo "local-ci: HOME is not set, and XDG_CACHE_HOME and XDG_STATE_HOME are not both set, so there is nowhere to keep the throwaway directory and the slots" >&2
        exit 2
    fi
    [ -n "$CACHE" ] || CACHE="$HOME/.cache"
    [ -n "$STATE" ] || STATE="$HOME/.local/state"
fi
RUNS="$CACHE/shirabe/local-ci/runs"
SLOTS_DIR="$STATE/shirabe/local-ci/slots"
RECORDS_DIR="$STATE/shirabe/local-ci/records"
lci_dir_private "$CACHE" shirabe local-ci runs || exit $?
lci_dir_private "$STATE" shirabe local-ci slots || exit $?
lci_dir_private "$STATE" shirabe local-ci records || exit $?

lci_runs_sweep "$RUNS"
lci_slot_acquire "$SLOTS_DIR" "$SLOTS" "$WAIT_SECS" || exit $?
lci_disk_check "$RUNS" "$MIN_FREE_GB" || exit $?

RUN=$(umask 077 && mktemp -d "$RUNS/run.XXXXXX") || { RUN=""; echo "local-ci: could not make a throwaway directory under $RUNS" >&2; exit 2; }
lci_run_mark "$RUN" || { echo "local-ci: could not mark $RUN as this run's" >&2; exit 2; }
# Two directories, and a unit is given one of them. $RUN/runner is the
# runner's own: the pristine repository every unit's tree is cloned from, the
# units' logs and the tool probes' output. No unit's HOME, TMPDIR or tree is
# under it, and no container mounts it. $RUN/unit is what a unit is given: its
# tree, HOME and TMPDIR, made before the unit and removed after it (after
# the last unit of a group, for a group's units). What the
# runner decides from (each unit's line, each tool's probe answer) is held in
# this shell's variables and never read back from a file a unit ran beside.
# $RUN/provisioned holds the tools this run provisioned, each unpacked or
# installed from a copy of its download hashed again for this run; a unit
# that names one has its directory first on its search path.
RUNNER_DIR="$RUN/runner"
UNIT_DIR="$RUN/unit"
PROVISIONED_DIR="$RUN/provisioned"
PRISTINE="$RUNNER_DIR/pristine.git"
TREE="$UNIT_DIR/tree"
mkdir "$RUNNER_DIR" "$RUNNER_DIR/logs" "$RUNNER_DIR/tools" "$PROVISIONED_DIR" \
    || { echo "local-ci: could not make the run's directories under $RUN" >&2; exit 2; }
# One JSON line per unit, in the order the units were taken (run).
UNIT_LINES=""

# --- the tested commit, merged ----------------------------------------------------

lci_tree_prepare "$SRC" "$DEFAULT_URL" "$PRISTINE" || exit $?
# The URL that answered. The default branch is fetched under the caller's git
# configuration, where a `url.<base>.insteadOf` rewrite can send the read to
# another server, a stale mirror included. git says what the URL becomes, and
# the report and the record say when that is not the URL asked for. It is a
# report, not a defence: whoever trusts a result compares `default_commit`
# with the real default branch.
DEFAULT_URL_EFFECTIVE=$(git -C "$PRISTINE" ls-remote --get-url "$DEFAULT_URL" 2>/dev/null) || DEFAULT_URL_EFFECTIVE=""
[ -n "$DEFAULT_URL_EFFECTIVE" ] || DEFAULT_URL_EFFECTIVE=$DEFAULT_URL

# --- the units --------------------------------------------------------------------

# json_in <json>...: prints each value on a line of its own, for a jq program
# that takes them with `[inputs] as [$a, $b, ...]`. The maps, the units and
# the selection grow with every unit declared, and are handed to jq on its
# standard input this way, never as an argument (--arg or --argjson): Linux
# caps one argument at 128 KiB, which a map of about thirty units with their
# list_setup passes, and the run then failed with "Argument list too long".
# printf is a builtin, so the values never pass through exec. A pipe rather
# than a file keeps them in this shell's memory, out of reach of the units,
# and a pipe rather than a here-string needs no temporary file: before 5.1
# bash writes a here-string to one, and a full disk fails each read apart.
# `[inputs]` reads to the end, so the writer is never cut off.
json_in() {
    printf '%s\n' "$@"
}

# side_map <commit> <file>: writes that commit's map to <file> and prints it
# validated. Returns 1, printing nothing, when the commit has no map, and 2
# with a message when it has one the library refuses.
side_map() {
    local why
    lci_tree_git "$PRISTINE" cat-file -e "$1:$MAP_PATH" 2>/dev/null || return 1
    if ! lci_tree_git "$PRISTINE" show "$1:$MAP_PATH" > "$2" 2>/dev/null; then
        echo "local-ci: could not read the map of $1" >&2
        return 2
    fi
    if ! why=$(verification_map_load "$2" 2>&1); then
        echo "local-ci: no usable map at $1: ${why#verification-lib: }" >&2
        return 2
    fi
    printf '%s' "$why"
}

DEFAULT_MAP=$(side_map "$LCI_DEFAULT_COMMIT" "$RUNNER_DIR/default-map.json")
case $? in
    0) ;;
    1) DEFAULT_MAP=null ;;
    *) exit 2 ;;
esac
MERGED_MAP=$(side_map "$LCI_MERGE_COMMIT" "$RUNNER_DIR/merged-map.json")
case $? in
    0) ;;
    1) MERGED_MAP=null ;;
    *) exit 2 ;;
esac
# list_commands <commit> <file>: {<list file>: {<entry>: <its command>}} for
# every suite list a unit of the default branch's map starts an entry of, as
# <commit> holds it: a unit whose `run` names another entry in the merged map
# has a changed `run`. A list the commit doesn't have has no entries here, so
# every unit of it differs from a side that reads it. One that can't be read
# (the suite runner's own reader refuses it, it is a link out of the commit, or
# git names no file by such a path) is null: its units differ from any side, the
# other side's null included. <file> is scratch. Returns 1 when that can't be
# worked out.
list_commands() {
    local lists list out="{}" one blob
    # The map's fields are checked later, so a unit of the wrong shape names no
    # list here.
    lists=$(json_in "$DEFAULT_MAP" | jq -rn "$LCI_UNITS_DEFS_JQ"'
        [inputs | objects | .coverage | arrays | .[] | objects | .run | arrays
         | select(all(plain)) | list_ref | select(. != null) | .file] | unique | .[]') || return 1
    while IFS= read -r list; do
        [ -n "$list" ] || continue
        if blob=$(vc_list_blob "$1" "$list" lci_tree_git "$PRISTINE"); then
            [ -n "$blob" ] || continue
            lci_tree_git "$PRISTINE" cat-file blob "$blob" > "$2" 2>/dev/null || return 1
            one=$(vc_list_json "$2" 2>/dev/null) || one=null
        else
            one=null
        fi
        [ "$one" != null ] \
            || echo "local-ci: the suite list $(printf '%s' "$list" | lci_tree_printable) of $1 can't be read, so no unit of it has a command there" >&2
        out=$(json_in "$out" "$one" | jq -cn --arg list "$list" \
            '[inputs] as [$all, $one] | $all + {($list): ($one | if . == null then null else map({key: .name, value: .command}) | from_entries end)}') || return 1
    done <<EOF
$lists
EOF
    printf '%s\n' "$out"
}
DEFAULT_LISTS=$(list_commands "$LCI_DEFAULT_COMMIT" "$RUNNER_DIR/default.list") \
    && MERGED_LISTS=$(list_commands "$LCI_MERGE_COMMIT" "$RUNNER_DIR/merged.list") \
    || { echo "local-ci: could not read the suite lists the units name" >&2; exit 2; }
# The two map files as git names them, for the record: a result is the result
# of these two maps, and a reader holding the same two can tell.
DEFAULT_MAP_BLOB=$(lci_tree_git "$PRISTINE" rev-parse --verify --quiet "$LCI_DEFAULT_COMMIT:$MAP_PATH" 2>/dev/null) || DEFAULT_MAP_BLOB=""
MERGED_MAP_BLOB=$(lci_tree_git "$PRISTINE" rev-parse --verify --quiet "$LCI_MERGE_COMMIT:$MAP_PATH" 2>/dev/null) || MERGED_MAP_BLOB=""
# map_repository_agrees <map json or null> <whose map, for the message>: the
# map's local_ci.repository confirms the repository the checkout pushes to. A
# map that names another one stops the run: either the commit was written to
# be merged with another repository's branch, or this checkout pushes
# somewhere other than the repository the map is for. A map that names none
# has nothing to contradict. Prints `named` when the map names it.
map_repository_agrees() {
    local named
    [ "$1" != null ] || return 0
    named=$(jq -r '.local_ci.repository? | if . == null then "" elif type == "string" then . else "?" end' <<<"$1") || return 2
    [ -n "$named" ] || return 0
    case "$named" in
        *[!A-Za-z0-9._/-]*|/*|*/|*/*/*|.*|*/.*)
            echo "local-ci: no usable map: local_ci.repository in $2 is not an owner/name" >&2
            return 2 ;;
        */*) ;;
        *)
            echo "local-ci: no usable map: local_ci.repository in $2 is not an owner/name" >&2
            return 2 ;;
    esac
    if [ "$named" != "$REPOSITORY" ]; then
        echo "local-ci: $2 names the repository $named in local_ci.repository, and this checkout pushes to $REPOSITORY (the remote $LCI_PUSH_REMOTE, $(printf '%s' "$LCI_PUSH_URL" | lci_tree_printable)): the two must agree. The commit is merged with the default branch of the repository the checkout pushes to, and a map can't name another" >&2
        return 2
    fi
    echo named
}
NAMED_DEFAULT=$(map_repository_agrees "$DEFAULT_MAP" "the map on the default branch $LCI_DEFAULT_BRANCH") || exit 2
NAMED_MERGED=$(map_repository_agrees "$MERGED_MAP" "the tested commit's map") || exit 2
if [ "$DEFAULT_MAP" = null ] && [ "$MERGED_MAP" = null ]; then
    echo "local-ci: no usable map: neither $LCI_DEFAULT_BRANCH nor the tested commit holds $MAP_PATH" >&2
    exit 2
fi
if [ -z "$NAMED_DEFAULT$NAMED_MERGED" ]; then
    echo "local-ci: no usable map: local_ci.repository is not set, on $LCI_DEFAULT_BRANCH or in the tested commit. It names the GitHub repository the map is for (owner/name), here $REPOSITORY" >&2
    exit 2
fi

# The units of both sides, validated: the default branch's, then those the
# tested commit adds. $d and $m are the two maps, null for a side with none,
# and $dlists and $mlists what list_commands read of their suite lists;
# $command_field is the name of a changed command's field, which
# verification-changed.sh defines and matches on.
# The field rules are local-ci/units.sh's, which the coverage reader shares.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
UNITS_JQ="$LCI_UNITS_DEFS_JQ"'
[inputs] as [$d, $m, $dlists, $mlists]
| try (
  ($d | side_units("the default branch map")) as $du
  | ($m | side_units("the tested commit map")) as $mu
  # The default branch pins a tool; the tested commit adds only new names.
  | ($d | side_tools("the default branch map")) as $dtools
  | ($m | side_tools("the tested commit map")) as $mtools
  # Provision routes come from the default branch map alone: a route picks
  # the binary that answers for a pinned tool, and a route the tested commit
  # chose would let the commit pick what judges it. Every route of the
  # tested commit map is dropped, for a tool the default branch pins and for
  # one only the commit adds; with no map on the default branch there is no
  # route at all.
  | ($mtools | map_values(del(.provision))) as $mtools_unrouted
  | ($mtools_unrouted + $dtools) as $tools
  # The tools whose directories go on every unit search path: the default
  # branch pins alone. A tool only the tested commit adds would put its
  # directory, and every other program in it, ahead of the system path of a
  # unit the commit does not change. With no map on the default branch there
  # is no such unit, and the commit own tools are used.
  | (if $d == null then $mtools else $dtools end) as $path_tools
  # The local_ci section the run uses, and which side it is from, as the
  # token the record holds.
  | (if $d != null and ($d | has("local_ci")) then ["the default branch map", "default-branch", $d.local_ci]
     elif $m != null and ($m | has("local_ci")) then ["the tested commit map", "tested-commit", $m.local_ci]
     else ["the map", "runner-default", {}] end) as [$lside, $ltoken, $lc]
  | ($lc | local_ci_ok($lside))
  # The tested commit own section, which a hosted run of the commit uses.
  | (if $m != null and ($m | has("local_ci")) then ($m.local_ci | local_ci_ok("the tested commit map")) else {} end) as $mlc
  | ($lc.env // {}) as $env
  | ($mlc.env // {}) as $menv
  # Each unit is compared as it would run on each side. `used` is what this
  # run would start: the unit, under the local_ci.env and the pins above.
  # `theirs` is what a hosted run of the tested commit starts: the commit own
  # unit, local_ci.env and pins. Any difference means the default branch side
  # no longer stands for the hosted run, so the unit is not run. A unit the
  # commit removes has no `theirs`: the hosted run of the commit starts no
  # such unit, so removal is a change too, written as the one field
  # `coverage entry`, and the unit is not run.
  | def compared($used; $theirs):
      if $theirs == null then [{field: "coverage entry", default_branch: "declared", tested_commit: null}]
      else ($used | effective($env; $tools)) | unit_changes($theirs | effective($menv; $mtools)) end;
    # What a unit of a suite list starts is not in its `run`, which names the
    # entry: it is the command on that line of the list, and the list is read
    # from the tested tree. So the two commands are compared as a field of the
    # unit would be, for a unit both sides start by the same entry. Another
    # entry, or none, is a changed `run` already.
    def command_changes($used; $theirs):
      ($used.run | list_ref) as $l
      | if $l == null or $theirs == null or ($theirs.run | list_ref) != $l then []
        else ($dlists[$l.file][$l.entry]) as $a | ($mlists[$l.file][$l.entry]) as $b
          | (any($dlists, $mlists; has($l.file) and .[$l.file] == null)) as $unread
          | if $a == $b and ($unread | not) then [] else [{field: $command_field, default_branch: $a, tested_commit: $b}] end
        end;
    ([$du[] | . as $u
      | (first($mu[] | select(.id == $u.id)) // null) as $o
      # tested_paths: the paths the tested commit gives the unit, which is
      # what the hosted path filter is read from.
      | $u + {changed: (compared($u; $o) + command_changes($u; $o)),
              tested_paths: (if $o == null then $u.paths else $o.paths end)}]
     # A unit the commit adds is its own on both sides, and still runs here
     # under the default branch env and pins.
     + [$mu[] | select(.id as $i | $du | all(.id != $i))
        | . as $u | $u + {changed: compared($u; $u), tested_paths: $u.paths}]) as $units
  | tools_pinned($units; $tools)
  | {declared: (($d != null and ($d | has("coverage"))) or ($m != null and ($m | has("coverage")))),
     schema: (if $d != null then $d.schema else $m.schema end),
     units: $units, tools: $tools,
     path_tools: $path_tools, env: $env, min_free_gb: ($lc.min_free_gb // null),
     min_free_from: (if ($lc.min_free_gb // null) != null then $ltoken else "runner-default" end)}
) catch {error: (if type == "string" then . else tostring end)}
'
UNITS=$(json_in "$DEFAULT_MAP" "$MERGED_MAP" "$DEFAULT_LISTS" "$MERGED_LISTS" | jq -cn --arg command_field "$VC_COMMAND_FIELD" "$UNITS_JQ") \
    || { echo "local-ci: could not read the coverage units" >&2; exit 2; }
ERR=$(jq -r '.error // empty' <<<"$UNITS")
if [ -n "$ERR" ]; then
    echo "local-ci: no usable map: $ERR" >&2
    exit 2
fi
if [ "$(jq -r '.declared' <<<"$UNITS")" != true ]; then
    echo "local-ci: the map has no coverage section, on $LCI_DEFAULT_BRANCH or in the tested commit, so there is no unit to run" >&2
    exit 2
fi

# A reserved name is refused wherever a map sets it, before any unit starts:
# each one decides which programs a unit runs or where it writes.
# env_allowed <json object> <whose env, for the message>: exits 2 when the
# object sets a reserved name, and when it could not be read at all: a check
# that can't answer refuses.
env_allowed() {
    local name
    name=$(lci_env_refused "$1")
    case $? in
        0)
            echo "local-ci: no usable map: $2 sets $name, which a map may not set (PATH, HOME, TMPDIR, BASH_ENV, ENV and every name starting LD_ or DYLD_ are the runner's)" >&2
            exit 2 ;;
        1) ;;
        *)
            echo "local-ci: no usable map: the names $2 sets could not be read, so none of it is taken" >&2
            exit 2 ;;
    esac
}
RUN_ENV_JSON=$(jq -c '.env' <<<"$UNITS") || { echo "local-ci: could not read local_ci.env" >&2; exit 2; }
env_allowed "$RUN_ENV_JSON" "local_ci.env"
# Each unit that declares an env, by its place among them: how many there
# are, then one checked read per unit of its id and its env together. A read
# that fails stops the run. Read apart, a failed read of the env handed the
# check nothing, and nothing sets no reserved name.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
UNIT_ENV_JQ='
[inputs] as [$u]
| [$u.units[] | select(.env != {})] as $unit_envs
| if $n < 0 then ($unit_envs | length)
  else $unit_envs[$n]
       | if (.id | type) == "string" and (.id | test("[[:cntrl:]]") | not) and (.env | type) == "object"
         then .id, (.env | tojson), "end-of-unit-env"
         else error("not a unit and its env") end
  end
'
UNIT_ENV_COUNT=$(json_in "$UNITS" | jq -rn --argjson n -1 "$UNIT_ENV_JQ") \
    || { echo "local-ci: could not read the units' env" >&2; exit 2; }
case "$UNIT_ENV_COUNT" in
    ""|*[!0-9]*) echo "local-ci: could not read the units' env" >&2; exit 2 ;;
esac
i=0
while [ "$i" -lt "$UNIT_ENV_COUNT" ]; do
    ROW=$(json_in "$UNITS" | jq -rn --argjson n "$i" "$UNIT_ENV_JQ" 2>/dev/null) && [ -n "$ROW" ] \
        || { echo "local-ci: could not read the env of a unit, so none of the map is taken" >&2; exit 2; }
    ROW="$ROW"$'\n'
    ROW_ID=${ROW%%$'\n'*}; ROW=${ROW#*$'\n'}
    ROW_ENV=${ROW%%$'\n'*}; ROW=${ROW#*$'\n'}
    if [ "${ROW%%$'\n'*}" != end-of-unit-env ] || [ -z "$ROW_ID" ] || [ -z "$ROW_ENV" ]; then
        echo "local-ci: could not read the env of a unit, so none of the map is taken" >&2
        exit 2
    fi
    env_allowed "$ROW_ENV" "the env of unit $ROW_ID"
    i=$((i + 1))
done

# The threshold of the merged local_ci section, now that it is known: the
# default branch's when that side has the section, else the tested commit's,
# and the runner's default when the section names none.
MERGED_MIN_FREE_GB=$(jq -r --argjson d "$LCI_MIN_FREE_GB_DEFAULT" '.min_free_gb // $d' <<<"$UNITS")
# Where the figure the run was held to came from, one of four tokens:
# default-branch, tested-commit, runner-default or working-copy. The invoking
# checkout's is read from its working copy, uncommitted edits included, so it
# can only raise the figure of the committed maps, and the record says when
# it did.
MIN_FREE_FROM=$(jq -r '.min_free_from' <<<"$UNITS")
if [ "$MERGED_MIN_FREE_GB" -gt "$MIN_FREE_GB" ]; then
    MIN_FREE_GB=$MERGED_MIN_FREE_GB
    lci_disk_check "$RUNS" "$MIN_FREE_GB" || exit $?
elif [ "$MIN_FREE_GB" -gt "$MERGED_MIN_FREE_GB" ]; then
    MIN_FREE_FROM=working-copy
fi

UNKNOWN=$(json_in "$UNITS" | jq -rn --arg only "$ONLY" \
    '[inputs] as [$u] | $only | split("\n") | map(select(length > 0)) | map(select(. as $i | $u.units | all(.id != $i))) | join(", ")') \
    || { echo "local-ci: could not check the ids --unit names" >&2; exit 2; }
if [ -n "$UNKNOWN" ]; then
    echo "local-ci: --unit names no declared unit: $(printf '%s' "$UNKNOWN" | lci_tree_printable)" >&2
    exit 2
fi

# The paths the change touches, as a hosted path filter sees them: the tested
# commit against its merge base with the default branch, a rename counted on
# both sides.
if ! CHANGED_PATHS=$(lci_tree_git "$PRISTINE" diff --name-only --no-renames -z "$LCI_MERGE_BASE" "$LCI_COMMIT" \
        | jq -Rs 'split("\u0000") | map(select(length > 0))'); then
    echo "local-ci: could not list the paths the commit changes" >&2
    exit 2
fi

# Selection is the library's. The units become the commands of a map in the
# supervisor's schema, each unit with `paths` an entry of its own, and
# verification_map_select answers which of those the changed paths reach. A
# second call, with every unit matching, gives each unit's validated row with
# the library's defaults applied. For the units
#     {"id": "code", "run": ["ci/a.sh"], "paths": ["src/**"]}
#     {"id": "lint", "run": ["ci/b.sh"]}
# the map by path is
#     commands {"code": {"run": ["ci/a.sh"]}, "lint": {"run": ["ci/b.sh"]}}
#     entries  [{"paths": ["src/**"], "commands": ["code"]}]
# and the map of every unit has the entries
#     [{"paths": ["**"], "commands": ["code"]}, {"paths": ["**"], "commands": ["lint"]}]
# selected against the one path ".", which `**` matches. A change to
# docs/x.md reaches no entry of the first, so `lint` runs alone (it has no
# `paths`), with the row the second map gave it.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
AS_MAP_JQ='
{schema: .schema,
 commands: (.units | map({key: .id,
                          value: ({run} + (if has("timeout_secs") then {timeout_secs} else {} end)
                                        + (if has("max_procs") then {max_procs} else {} end))})
            | from_entries),
 entries: [.units[] | select($every or .paths != null) | {paths: (if $every then ["**"] else .paths end), commands: [.id]}]}
'
# A third map selects by the paths the tested commit gives each unit. A
# hosted path filter is read from the commit, so a commit that widens a
# unit's `paths` to reach its own change starts the hosted job; selecting by
# the default branch's paths alone would leave the unit out here and the run
# green. A unit either side's paths select is selected, and when the two
# definitions differ it is then reported as changed and not run.
EVERY_MAP=$(jq -c --argjson every true "$AS_MAP_JQ" <<<"$UNITS") \
    && BY_PATH_MAP=$(jq -c --argjson every false "$AS_MAP_JQ" <<<"$UNITS") \
    && BY_TESTED_PATH_MAP=$(jq -c --argjson every false '.units |= map(.paths = .tested_paths) | '"$AS_MAP_JQ" <<<"$UNITS") \
    || { echo "local-ci: could not read the coverage units" >&2; exit 2; }
if ! ERR=$(verification_map_validate "$EVERY_MAP"); then
    echo "local-ci: no usable map: the coverage units are refused: $ERR" >&2
    exit 2
fi
EVERY=$(verification_map_select "$EVERY_MAP" '["."]') \
    && BY_PATH=$(verification_map_select "$BY_PATH_MAP" "$CHANGED_PATHS") \
    && BY_TESTED_PATH=$(verification_map_select "$BY_TESTED_PATH_MAP" "$CHANGED_PATHS") \
    || { echo "local-ci: the selection program failed" >&2; exit 2; }

# The selected units in declaration order: those --unit named, or else every
# unit without `paths` and every unit the changed paths reach, on the default
# branch's side or the tested commit's.
#
# `group` says which hosted job's checkout a unit shares, or null for a unit
# that gets a tree of its own. It is set for a unit this run would start (not
# changed, covered on this platform) whose `run` is one entry of a suite list:
# the list file, the platform of the hosted job that runs the unit, and every
# field of the unit but those that name the entry or only bound its own
# command (id, run, paths, reason, timeout_secs), its class, which the job's
# platform stands for, and those the runner adds. The job's platform is
# Linux for a neutral or linux-bound unit, since a job on macOS runs only
# per-platform units (the drift check's rule 4), and this run's platform for
# the leg of a per-platform one. Two units with an equal `group` are run by
# the one job that runs the list on that platform, in one checkout, under
# the same env, tools, setup, list_setup, container and max_procs, so they
# share a tree here too.
SELECTED=$(json_in "$UNITS" "$EVERY" "$BY_PATH" "$BY_TESTED_PATH" \
    | jq -cn --arg only "$ONLY" --arg platform "$PLATFORM" "$LCI_UNITS_DEFS_JQ"'
    def show: if . == null then "absent" else tojson end;
    [inputs] as [$u, $every, $by, $by_tested]
    | ($only | split("\n") | map(select(length > 0))) as $named
    | (($by.invocations + $by_tested.invocations) | map(.id)) as $reached
    | [$u.units[]
       | select(if ($named | length) > 0 then (.id as $i | $named | index($i) != null)
                else (.paths == null or .tested_paths == null
                      or (.id as $i | $reached | index($i) != null)) end)
       | . as $unit
       | ($every.invocations[] | select(.id == $unit.id)) as $row
       | {id: $unit.id, class: $unit.class, argv: $row.argv, timeout_secs: $row.timeout_secs, max_procs: $row.max_procs,
          tools: $unit.tools, env: $unit.env, container: $unit.container, setup: $unit.setup,
          group: (($unit.run | list_ref) as $l
                  | if ($unit.changed | length) == 0 and $l != null
                       and ($unit.class != "linux-bound" or $platform == "linux")
                    then {list: $l.file,
                          job_platform: (if $unit.class == "per-platform" then $platform else "linux" end),
                          unit: ($unit | del(.id, .run, .paths, .reason, .timeout_secs, .class, .changed, .tested_paths))}
                    else null end),
          changed: (if ($unit.changed | length) == 0 then null else $unit.changed end),
          changed_reason: (if ($unit.changed | length) == 0 then ""
                           elif ($unit.changed | any(.field == "coverage entry")) then
                             "removed by the tested commit: the default branch map declares the unit and the tested commit map does not, so the hosted run of the commit starts no such unit"
                           else "definition changed by the tested commit: "
                                + ([$unit.changed[]
                                    | "\(.field): default branch \(.default_branch | show), tested commit \(.tested_commit | show)"]
                                   | join("; ")) end)}]') \
    || { echo "local-ci: could not select the units" >&2; exit 2; }
# How many units are selected, read through a pipe and held to a number: a
# read that fails stops the run here. Left empty it would run no unit and
# still end in the ladder below, which exits 0 for a run with nothing failed.
if ! COUNT=$(printf '%s\n' "$SELECTED" | jq -r 'length'); then
    echo "local-ci: could not count the selected units" >&2
    exit 2
fi
case "$COUNT" in
    ""|*[!0-9]*)
        echo "local-ci: the count of selected units is not a number, so no unit is taken" >&2
        exit 2 ;;
esac
# The declared units this run did not select, for the record: a reader can
# tell a unit that passed from one the change never reached.
NOT_SELECTED=$(json_in "$UNITS" "$SELECTED" | jq -cn '[inputs] as [$u, $s] | [$u.units[].id] - [$s[].id]') \
    || { echo "local-ci: could not list the units that were not selected" >&2; exit 2; }

# --- the report -------------------------------------------------------------------

TOOLS=$(json_in "$UNITS" | jq -cn '[inputs] as [$u] | $u.tools | if type == "object" then . else error("no tools") end') \
    || { echo "local-ci: could not read the tool pins" >&2; exit 2; }
# The key of this machine's downloads in a provision route.
TOOLS_PLATFORM=$(lci_tools_platform)
# The tools whose directories go on a unit's search path: the default
# branch's (see path_tools above).
PATH_TOOLS=$(json_in "$UNITS" | jq -cn '[inputs] as [$u] | $u.path_tools | if type == "object" then . else error("no tools") end') \
    || { echo "local-ci: could not read the tools of the default branch" >&2; exit 2; }

# unit_read <index>: every field the runner uses of one selected unit, from
# one checked read. The program asserts each field's type and prints the
# fields one to a line, the two lists each behind its length, and a closing
# line; anything else (jq failing, a field of another type, output that stops
# short) returns 1 with nothing to act on, and the caller leaves the unit not
# run. Nothing that decides how a unit is started or reported reads one of
# its fields on its own: a unit run with one field missing runs without its
# env, its tool pins or its container, and a missing class or changed decision
# reads as "not covered" or "unchanged".
#
# Two reads of the selection are made apart from this one, each before any
# unit starts and each checked whole in its own way. The check of reserved
# names reads every unit's id and env together and stops the run when a read
# fails. probe_tools lists the tools the units about to start name, behind a
# closing line, and a list that stops short stops the run; a tool it leaves
# out has no answer, and a unit that names a tool with no answer is not run.
#
# The selected units go in on a pipe (see json_in) and the lines are split in
# this shell, so the read needs no temporary file and no argument the size of
# the selection.
#
# Leaves U_ID, U_CLASS, U_LIMIT (timeout_secs), U_MAXP (max_procs), U_IMAGE
# (the container, or empty), U_ENV (the unit's env, a JSON object), U_CHANGED
# (null, or the changed fields as a JSON array), U_WHY (the changed fields in
# words), and the arrays U_TOOLS and U_ARGV.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
UNIT_READ_JQ='
def need(cond; msg): if cond then . else error(msg) end;
def line: type == "string" and (test("[[:cntrl:]]") | not);
[inputs] as [$s]
| $s
| need(type == "array" and (.[$i] | type) == "object"; "no such unit")
| need((.[$i].id | line) and (.[$i].id | test("^[A-Za-z0-9][A-Za-z0-9._-]*$")); "id")
| need(.[$i].class == "neutral" or .[$i].class == "per-platform" or .[$i].class == "linux-bound"; "class")
| need((.[$i].argv | type) == "array" and (.[$i].argv | length) > 0 and (.[$i].argv | all(line)); "argv")
| need((.[$i].setup | type) == "array"
       and (.[$i].setup | all(type == "array" and length > 0 and all(line) and .[0] != "")); "setup")
| need((.[$i].timeout_secs | type) == "number" and .[$i].timeout_secs >= 1 and .[$i].timeout_secs == (.[$i].timeout_secs | floor); "timeout_secs")
| need((.[$i].max_procs | type) == "number" and .[$i].max_procs >= 1 and .[$i].max_procs == (.[$i].max_procs | floor); "max_procs")
| need(.[$i].container == null
       or ((.[$i].container | type) == "string" and (.[$i].container | test("^[a-z0-9][a-z0-9._/:-]*@sha256:[0-9a-f]{64}$"))); "container")
| need((.[$i].env | type) == "object" and (.[$i].env | all(line)); "env")
| need((.[$i].tools | type) == "array" and ([.[$i].tools[]] | all(line and test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))); "tools")
| need((.[$i] | has("changed")) and (.[$i].changed == null or ((.[$i].changed | type) == "array" and (.[$i].changed | length) > 0)); "changed")
| need((.[$i].changed_reason | type) == "string"; "changed_reason")
| .[$i].id, .[$i].class, .[$i].timeout_secs, .[$i].max_procs, (.[$i].container // ""),
  (.[$i].env | tojson), (.[$i].changed | tojson), (.[$i].changed_reason | gsub("[[:cntrl:]]"; "?")),
  (.[$i].tools | length), .[$i].tools[], (.[$i].argv | length), .[$i].argv[],
  (.[$i].setup | length), (.[$i].setup[] | length, .[]), "end-of-unit"
'
U_ID=""; U_CLASS=""; U_LIMIT=""; U_MAXP=""; U_IMAGE=""; U_ENV=""; U_CHANGED=""; U_WHY=""
U_TOOLS=()
U_ARGV=()
# The unit's setup commands: how many words each one has, and every word of
# all of them in order.
U_SETUP_LENS=()
U_SETUP_WORDS=()
unit_read() {
    local out rest n count k
    U_ID=""; U_CLASS=""; U_LIMIT=""; U_MAXP=""; U_IMAGE=""; U_ENV=""; U_CHANGED=""; U_WHY=""
    U_TOOLS=()
    U_ARGV=()
    U_SETUP_LENS=()
    U_SETUP_WORDS=()
    if ! out=$(json_in "$SELECTED" | jq -rn --argjson i "$1" "$UNIT_READ_JQ" 2>/dev/null) || [ -z "$out" ]; then
        return 1
    fi
    rest="$out"$'\n'
    U_ID=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_CLASS=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_LIMIT=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_MAXP=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_IMAGE=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_ENV=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_CHANGED=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    U_WHY=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    n=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$n" in ""|*[!0-9]*) return 1 ;; esac
    while [ "${#U_TOOLS[@]}" -lt "$n" ]; do
        U_TOOLS[${#U_TOOLS[@]}]=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    done
    n=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$n" in ""|0|*[!0-9]*) return 1 ;; esac
    while [ "${#U_ARGV[@]}" -lt "$n" ]; do
        U_ARGV[${#U_ARGV[@]}]=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    done
    count=${rest%%$'\n'*}; rest=${rest#*$'\n'}
    case "$count" in ""|*[!0-9]*) return 1 ;; esac
    while [ "${#U_SETUP_LENS[@]}" -lt "$count" ]; do
        n=${rest%%$'\n'*}; rest=${rest#*$'\n'}
        case "$n" in ""|0|*[!0-9]*) return 1 ;; esac
        U_SETUP_LENS[${#U_SETUP_LENS[@]}]=$n
        k=0
        while [ "$k" -lt "$n" ]; do
            U_SETUP_WORDS[${#U_SETUP_WORDS[@]}]=${rest%%$'\n'*}; rest=${rest#*$'\n'}
            k=$((k + 1))
        done
    done
    # The closing line: without it the output stopped short of a field.
    [ "${rest%%$'\n'*}" = end-of-unit ] || return 1
    case "$U_LIMIT" in ""|*[!0-9]*) return 1 ;; esac
    case "$U_MAXP" in ""|*[!0-9]*) return 1 ;; esac
    case "$U_CLASS" in neutral|per-platform|linux-bound) ;; *) return 1 ;; esac
    case "$U_CHANGED" in null|"["*"]") ;; *) return 1 ;; esac
    case "$U_ENV" in "{"*"}") ;; *) return 1 ;; esac
    [ -n "$U_ID" ] && [ -n "${U_ARGV[0]}" ]
}

# The set every unit starts with, kept so each unit's own entries are laid
# over a fresh copy of it.
RUN_ENV=()
if [ "$LIST" -eq 0 ]; then
    lci_env_start "$UNIT_DIR" "$PLATFORM" "$(lci_tools_dirs "$PATH_TOOLS")" "$SHARED_BUILD" || exit $?
    lci_env_overlay "$RUN_ENV_JSON" || { echo "local-ci: could not read local_ci.env" >&2; exit 2; }
    RUN_ENV=("${LCI_ENV[@]}")
    lci_env_print
    # Each unit's own entries, for the report. A unit whose fields can't be
    # read prints none here and is left not run below.
    i=0
    while [ "$i" -lt "$COUNT" ]; do
        LCI_ENV=()
        if unit_read "$i" && lci_env_overlay "$U_ENV" && [ "${#LCI_ENV[@]}" -gt 0 ]; then
            lci_env_print " (unit $U_ID)"
        fi
        i=$((i + 1))
    done
    echo "local-ci: env umask $LCI_ENV_MASK"
fi

# The runner's own commit: the checkout this script is run from, when it is a
# git checkout that tracks the script, and whether the runner's own files
# there have uncommitted changes: this script, the local-ci/ directory beside
# it, the library both source, and the drift check with its reader, which
# decide exit 17. A run by an edited runner is not the
# committed one's; an edit elsewhere in that checkout changes nothing the
# runner does, so it is not counted.
RUNNER_COMMIT=""
RUNNER_DIRTY=""
if git -C "$SCRIPT_DIR" ls-files --error-unmatch local-ci.sh >/dev/null 2>&1; then
    RUNNER_COMMIT=$(git -C "$SCRIPT_DIR" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null) || RUNNER_COMMIT=""
fi
if [ -n "$RUNNER_COMMIT" ]; then
    # The pathspecs are read from the scripts directory, where -C puts git.
    if [ -n "$(git -C "$SCRIPT_DIR" status --porcelain -- local-ci.sh local-ci \
            check-ci-coverage.sh ci-coverage-lib.sh \
            ../skills/work-on/scripts/verification-changed.sh lib/suite-run.sh lib/suite-skip.sh \
            ../skills/work-on/scripts/verification-lib.sh 2>/dev/null)" ]; then
        RUNNER_DIRTY=true
    else
        RUNNER_DIRTY=false
    fi
fi

# host_tool <name>: the first line the tool prints for --version, as a unit
# would find it on its search path, and nothing when it is not there. No unit
# pins these.
host_tool() {
    local p
    if ! p=$(PATH=$LCI_ENV_PATH; type -P "$1") || [ -z "$p" ]; then
        return 0
    fi
    "$p" --version 2>/dev/null | sed -n '1p' | lci_tree_printable
}
HOST_BASH=""
HOST_GIT=""
# What the report prints for one that is absent; the record holds null.
HOST_TOOL_ABSENT="not found on the unit's search path"
if [ "$LIST" -eq 0 ]; then
    HOST_BASH=$(host_tool bash)
    HOST_GIT=$(host_tool git)
    echo "local-ci: unpinned bash ${HOST_BASH:-$HOST_TOOL_ABSENT}"
    echo "local-ci: unpinned git ${HOST_GIT:-$HOST_TOOL_ABSENT}"
    if [ -z "$RUNNER_COMMIT" ]; then
        echo "local-ci: runner not in a git checkout, so its commit is unknown"
    elif [ "$RUNNER_DIRTY" = true ]; then
        echo "local-ci: runner $RUNNER_COMMIT, with uncommitted changes to the runner's own files"
    else
        echo "local-ci: runner $RUNNER_COMMIT"
    fi
    echo "local-ci: free disk threshold $MIN_FREE_GB GB, from $MIN_FREE_FROM"
fi

echo "local-ci: commit $LCI_COMMIT ($LCI_COMMIT_FROM)"
echo "local-ci: repository $REPOSITORY (the remote $LCI_PUSH_REMOTE)"
echo "local-ci: default branch $LCI_DEFAULT_BRANCH at $LCI_DEFAULT_COMMIT, fetched from $DEFAULT_URL"
if [ -n "${LOCAL_CI_GITHUB_URL:-}" ]; then
    echo "local-ci: LOCAL_CI_GITHUB_URL is set, so the default branch came from $DEFAULT_URL and not from https://github.com"
fi
if [ "$DEFAULT_URL_EFFECTIVE" != "$DEFAULT_URL" ]; then
    echo "local-ci: a URL rewrite in your git configuration answered for $DEFAULT_URL: the default branch was read from $(printf '%s' "$DEFAULT_URL_EFFECTIVE" | lci_tree_printable)"
fi
echo "local-ci: merge commit $LCI_MERGE_COMMIT"
echo "local-ci: platform $PLATFORM"
if [ -n "$PLATFORM_OVERRIDE" ]; then
    echo "local-ci: LOCAL_CI_PLATFORM is set, so the run answers for $PLATFORM; this machine reports $UNAME"
fi

# unit_line <shown id> <class> <outcome> <duration or -> <reason> [<changed
# fields, json>]: prints the unit's line, and in a run keeps it for the
# record. A per-platform leg is shown as <id>@<platform>; the record keeps
# the map's id and the platform apart. The record's platform is the one the
# line answers for and is never null: the leg of a per-platform unit, linux
# for a linux-bound unit wherever the run is, and the run's platform for a
# neutral one. The changed fields are those of a unit whose definition the
# tested commit changes, null for any other. The record's shared_tree_with
# is SHARED_WITH: the id of the unit whose tree, HOME and TMPDIR this one was
# given, null for a unit given its own.
SHARED_WITH=""
unit_line() {
    local dur=$4 id=$1 answers_for=$PLATFORM line
    case "$2" in
        per-platform) id=${1%@*}; answers_for=${1##*@} ;;
        linux-bound) answers_for=linux ;;
    esac
    if [ "$LIST" -eq 0 ]; then
        # Kept in this shell and not in a file: a unit runs as the same user
        # beside the run's directory, and the record is written from this.
        if ! line=$(jq -cn --arg id "$id" --arg platform "$answers_for" --arg class "$2" --arg outcome "$3" --arg dur "$4" --arg reason "$5" \
            --argjson changed "${6:-null}" --arg shared "$SHARED_WITH" \
            '{id: $id, platform: $platform, class: $class, outcome: $outcome,
              duration_secs: (if $dur == "-" then null else ($dur | tonumber) end),
              reason: (if $reason == "" then null else $reason end),
              definition_changed: $changed,
              shared_tree_with: (if $shared == "" then null else $shared end)}'); then
            echo "local-ci: could not keep the line of unit $1 for the record" >&2
            exit 2
        fi
        UNIT_LINES="$UNIT_LINES$line"$'\n'
    fi
    [ "$dur" = - ] || dur="${dur}s"
    if [ -n "$5" ]; then
        printf 'unit %-32s %-12s %-11s %6s  %s\n' "$1" "$2" "$3" "$dur" "$5"
    else
        printf 'unit %-32s %-12s %-11s %6s\n' "$1" "$2" "$3" "$dur"
    fi
}

PASSED=0
FAILED=0
NOT_RUN=0
NOT_COVERED=0
# Of the units not run, those whose definition the tested commit changes.
DEFINITION_CHANGED=0

# not_run <shown id> <class> <reason>
not_run() {
    NOT_RUN=$((NOT_RUN + 1))
    unit_line "$1" "$2" not-run 0 "$3"
}

# start_unit <index> <shown id> <class>: the unit, or the leg, this platform
# covers. A unit whose definition the tested commit changes is not run: the
# default branch's definition is no longer what the hosted run starts, and
# the commit's own is not trusted to stand for the check that would fail it.
# With --list the line says `changed` or `covered` and nothing runs.
#
# Whether it changed is the structured value unit_read left in U_CHANGED, a
# list of changed fields or null, and only null starts the unit. unit_read
# has held the unit's entry to be there and to hold the key, so a null that
# only means "no such entry" or "no such key" never reaches here: the caller
# leaves such a unit not run.
start_unit() {
    local i=$1 why changed=$U_CHANGED
    if [ "$changed" = null ]; then
        if [ "$LIST" -eq 1 ]; then
            unit_line "$2" "$3" covered - ""
        else
            run_unit "$i" "$2" "$3"
            SHARED_WITH=""
            # The unit's directory is removed by the loop below as soon as
            # the unit has ended, unless the next unit is of its group.
        fi
        return
    fi
    why=$(printf '%s' "$U_WHY" | lci_tree_printable)
    [ -n "$why" ] || why="definition changed by the tested commit"
    if [ "$LIST" -eq 1 ]; then
        unit_line "$2" "$3" changed - "$why"
        return
    fi
    NOT_RUN=$((NOT_RUN + 1))
    DEFINITION_CHANGED=$((DEFINITION_CHANGED + 1))
    unit_line "$2" "$3" not-run 0 "$why" "$changed"
}

# unit_dir_remove: removes the directory the last unit was given, with its
# tree, HOME and TMPDIR. Returns 2 with a message when something is left.
unit_dir_remove() {
    lci_remove_tree "$UNIT_DIR" && return 0
    echo "local-ci: could not remove $UNIT_DIR: $LCI_UNREMOVABLE" >&2
    return 2
}

# unit_dir_fresh: gives the next unit a directory of its own: a clone of the
# pristine repository at the merge commit, and an empty HOME and TMPDIR.
# Nothing of an earlier unit can be in it, since nothing of an earlier unit's
# directory is kept. Returns 2 with a message when it can't be made.
unit_dir_fresh() {
    unit_dir_remove || return 2
    if ! mkdir "$UNIT_DIR"; then
        echo "local-ci: could not make $UNIT_DIR" >&2
        return 2
    fi
    lci_tree_unit "$PRISTINE" "$TREE" || return 2
    lci_env_dirs "$UNIT_DIR"
}

# tool_unmet <tool>: prints `met` when the tool's pin is met, and otherwise
# why it is not, from the answers probe_tools read before any unit ran. It
# always prints a line: the caller takes anything but `met`, nothing
# included, as a pin that is not met, so a read that prints nothing never
# starts a unit.
tool_unmet() {
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    jq -rn --argjson found "$TOOLS_FOUND" --arg t "$1" '
        $found[$t] as $a
        | if $a == null then "tool \($t): its probe was not run"
          elif ($a | type) != "object" or ($a.pinned | type) != "string" then error("not a probe answer")
          elif ($a.source == "host" or $a.source == "provisioned") and $a.found == $a.pinned then "met"
          else (if $a.host_found == null then "tool \($t): pinned \($a.pinned), found none (\($a.why // "no reason given"))"
                else "tool \($t): pinned \($a.pinned), found \($a.host_found)" end)
               + (if $a.provision_why == null then ""
                  else ", and it could not be provisioned: \($a.provision_why)" end) end' 2>/dev/null \
        || echo "tool $1: its probe answer could not be read"
}

# tool_dir <tool>: prints the directory the tool was provisioned into, which
# goes first on the search path of a unit that names it, or nothing for a
# tool found on the host.
tool_dir() {
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    jq -rn --argjson found "$TOOLS_FOUND" --arg t "$1" '
        $found[$t] as $a
        | if ($a | type) == "object" and $a.source == "provisioned" and ($a.dir | type) == "string" then $a.dir
          else "" end' 2>/dev/null
}

# probe_tools: probes every tool a unit this run would start names, once,
# before the first unit runs, and leaves the answers in TOOLS_FOUND. A unit
# can't answer for a tool a later unit needs, since every answer is in this
# shell's memory before any unit has run. The probes run under a unit's
# environment, with a HOME and TMPDIR of their own, and start in the file
# system's root and not in the tree: a probe's argument written as a relative
# path (`bash ci/version.sh`) then names no script of the tested commit,
# which could print any version. A tool that is missing or at another
# version is provisioned by its route for this machine (lci_tools_provision)
# and probed again with the provisioned directory first on the search path;
# each answer says whether the pin was found on the host or provisioned, and
# from where, and the report prints one line per tool saying so.
TOOLS_FOUND='{}'
probe_tools() {
    local names tool pinned host_found host_why source found from cached pwhy dir e how
    local penv
    # shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
    names=$(json_in "$SELECTED" | jq -rn --arg platform "$PLATFORM" '
        [inputs] as [$s]
        | [$s[] | select(.changed == null and .container == null
                       and (.class != "linux-bound" or $platform == "linux"))
         | .tools[]] | unique | .[], "end-of-tools"') \
        || { echo "local-ci: could not list the tools the units name" >&2; return 2; }
    case "$names" in
        end-of-tools) return 0 ;;
        *$'\n'end-of-tools) ;;
        *) echo "local-ci: could not list the tools the units name" >&2; return 2 ;;
    esac
    unit_dir_fresh || return 2
    names="$names"$'\n'
    while :; do
        tool=${names%%$'\n'*}; names=${names#*$'\n'}
        [ "$tool" != end-of-tools ] || break
        [ -n "$tool" ] || continue
        lci_tools_probe "$TOOLS" "$tool" "$RUNNER_DIR/tools" / "$LCI_ENV_PATH" "${RUN_ENV[@]}"
        # The answer is taken from the probe's own variables, here, and kept
        # in this shell: no file stands between a probe and its answer.
        pinned=$LCI_TOOL_PINNED
        host_found=$LCI_TOOL_FOUND
        host_why=$LCI_TOOL_WHY
        source=""; found=$host_found; from=""; cached=""; pwhy=""; dir=""
        if [ -n "$host_found" ] && [ "$host_found" = "$pinned" ]; then
            source=host
            echo "local-ci: tool $tool $pinned: found on the host"
        elif [ -n "$pinned" ]; then
            # Missing or at another version: the pinned version is obtained
            # by the tool's route for this machine, and the copy obtained is
            # probed in its turn, with its directory first on the search
            # path, as a unit naming the tool will have it. Only an answer
            # equal to the pin counts; the host's copy never stands in.
            if lci_tools_provision "$TOOLS" "$tool" "$TOOLS_PLATFORM" "$CACHE" "$PROVISIONED_DIR" \
                    "$RUNNER_DIR/tools/$tool.provision.log" "$LCI_ENV_PATH" "${RUN_ENV[@]}"; then
                penv=()
                for e in "${RUN_ENV[@]}"; do
                    case "$e" in
                        PATH=*) penv[${#penv[@]}]="PATH=$LCI_PROV_DIR:$LCI_ENV_PATH" ;;
                        *) penv[${#penv[@]}]=$e ;;
                    esac
                done
                lci_tools_probe "$TOOLS" "$tool" "$RUNNER_DIR/tools" / "$LCI_PROV_DIR:$LCI_ENV_PATH" "${penv[@]}"
                if [ -n "$LCI_TOOL_FOUND" ] && [ "$LCI_TOOL_FOUND" = "$pinned" ]; then
                    source=provisioned
                    found=$LCI_TOOL_FOUND
                    dir=$LCI_PROV_DIR
                elif [ -n "$LCI_TOOL_FOUND" ]; then
                    pwhy="the copy provisioned from $LCI_PROV_FROM answers $LCI_TOOL_FOUND"
                else
                    pwhy="the copy provisioned from $LCI_PROV_FROM gave no version: $LCI_TOOL_WHY"
                fi
            elif [ "$LCI_PROV_NONE" != true ]; then
                pwhy=$LCI_PROV_WHY
            fi
            from=$LCI_PROV_FROM
            cached=$LCI_PROV_CACHED
            if [ "$source" = provisioned ]; then
                case "$cached" in
                    true) how="a cached download" ;;
                    false) how="downloaded by this run" ;;
                    *) how="installed by rustup" ;;
                esac
                echo "local-ci: tool $tool $pinned: provisioned from $from ($how; the host has ${host_found:-none})"
            elif [ -n "$pwhy" ]; then
                echo "local-ci: tool $tool $pinned: the host has ${host_found:-none}, and it could not be provisioned: $pwhy"
            else
                echo "local-ci: tool $tool $pinned: the host has ${host_found:-none}, and the map gives it no provision route"
            fi
        fi
        TOOLS_FOUND=$(jq -cn --argjson found "$TOOLS_FOUND" --arg n "$tool" \
                --arg p "$pinned" --arg v "$found" --arg w "$host_why" --arg s "$source" \
                --arg hf "$host_found" --arg from "$from" --arg cached "$cached" --arg pwhy "$pwhy" \
                --arg dir "$dir" '
                def orNull: if . == "" then null else . end;
                $found + {($n): {pinned: $p, found: ($v | orNull), why: ($w | orNull),
                                 source: ($s | orNull), host_found: ($hf | orNull),
                                 provisioned_from: ($from | orNull),
                                 provision_cached: (if $cached == "" then null else $cached == "true" end),
                                 provision_why: ($pwhy | orNull), dir: ($dir | orNull)}}') \
            || { echo "local-ci: could not keep what the probe of $tool found" >&2; return 2; }
    done
    unit_dir_remove
}

# unit_exec <timeout> <max procs> <log> <image or empty> <command>...: starts
# one command of a unit, its setup or the unit itself, from the tested tree
# under the unit's mask, and leaves verification_exec's variables. The array
# is started as the map gives it: a script path stays relative, as the hosted
# step writes it.
unit_exec() {
    local limit=$1 maxp=$2 log=$3 image=$4 was_mask
    shift 4
    cd "$TREE" || { echo "local-ci: the tested tree is gone" >&2; exit 2; }
    was_mask=$(umask)
    umask "$LCI_ENV_MASK"
    verification_exec "$limit" "$maxp" "$log" "$@"
    umask "$was_mask"
    cd / || exit 2
    # Stopping the runtime's client doesn't stop the container.
    if [ -n "$image" ] && { [ "$VL_TIMED_OUT" = true ] || [ "$VL_RUNAWAY" = true ]; }; then
        container_stop
    fi
}

# run_unit <index> <shown id> <class>: runs the unit from the tested tree
# with exactly its `run` array, under its stated environment, after its setup
# commands, and prints its line.
run_unit() {
    local i=$1 shown=$2 class=$3 limit=$U_LIMIT maxp=$U_MAXP log reason image=$U_IMAGE tool e unmet n
    local argv cmd setup setup_shown setup_log len word k unit_path prov_dirs dir
    # Every field is the one unit_read left, read and checked together.
    argv=("${U_ARGV[@]}")
    log="$RUNNER_DIR/logs/$i.log"
    # A unit starts from a clone of its own at the merge commit and from an
    # empty HOME and TMPDIR, as a hosted job starts from a fresh checkout on
    # a fresh machine: nothing an earlier unit built, edited or wrote is
    # there, in the tree or in its repository. The one exception is a later
    # unit of a group (see `group` above), which the hosted job runs in the
    # checkout, HOME and runner temp its earlier units ran in: it is given
    # the directory the group's unit before it left, and the group's setup,
    # which the job runs once before the list, has already run there. The
    # --shared-build directory is outside the unit's directory and is kept.
    if [ "$SHARE_TREE" = 1 ] && [ -n "$TREE_FOR" ]; then
        SHARED_WITH=$TREE_FOR
        echo "local-ci: running $shown in the tree, HOME and TMPDIR of $TREE_FOR, which its hosted job shares between them" >&2
    else
        TREE_FOR=""
        SETUP_STATE=""
        if ! unit_dir_fresh; then
            not_run "$shown" "$class" "the unit's own tree, HOME and TMPDIR could not be made, so it was not started"
            return
        fi
        TREE_FOR=$U_ID
    fi
    # The group's setup failed or could not start before an earlier unit of
    # it: the hosted job stops there, and this unit is not started either.
    case "$SETUP_STATE" in
        ""|ok) ;;
        *) not_run "$shown" "$class" "$SETUP_STATE"; return ;;
    esac
    LCI_ENV=("${RUN_ENV[@]}")
    if ! lci_env_overlay "$U_ENV"; then
        not_run "$shown" "$class" "the unit's env could not be read, so it was not started without it"
        return
    fi

    if [ -n "$image" ]; then
        # The image is the unit's whole toolchain, so nothing of this host's
        # search path or toolchain goes in with it.
        if [ -z "$RUNTIME" ]; then
            RUNTIME=$(type -P docker 2>/dev/null) || RUNTIME=$(type -P podman 2>/dev/null) || RUNTIME=""
        fi
        if [ -z "$RUNTIME" ]; then
            not_run "$shown" "$class" "needs a container ($(printf '%s' "$image" | lci_tree_printable)), and neither docker nor podman is on PATH"
            return
        fi
        CONTAINER="local-ci-${RUN##*/run.}-$i"
        # Fixed: removed on exit, never privileged, and one mount, the unit's
        # own directory, so neither a runtime socket nor the runner's own
        # directory of the run reaches the unit.
        cmd=("$RUNTIME" run --rm --name "$CONTAINER" --volume "$UNIT_DIR:$UNIT_DIR" --workdir "$TREE")
        # As the invoking user and group, not the image's root: what the unit
        # writes in its directory is this user's, so the runner can remove
        # it. Rootless podman maps the container's ids, and keeps this one
        # only when told to. Rootful podman, like docker, takes --user as it
        # is and has no use for the flag, so it is passed only when podman
        # itself reports that it runs rootless.
        if [ "${RUNTIME##*/}" = podman ]; then
            if [ -z "$RUNTIME_ROOTLESS" ]; then
                RUNTIME_ROOTLESS=$("$RUNTIME" info --format '{{.Host.Security.Rootless}}' 2>/dev/null) || RUNTIME_ROOTLESS=unknown
                [ -n "$RUNTIME_ROOTLESS" ] || RUNTIME_ROOTLESS=unknown
            fi
            [ "$RUNTIME_ROOTLESS" = true ] && cmd+=(--userns=keep-id)
        fi
        cmd+=(--user "$(id -u):$(id -g)")
        if [ -n "$SHARED_BUILD" ]; then
            cmd+=(--volume "$SHARED_BUILD:$SHARED_BUILD")
        fi
        for e in "${LCI_ENV[@]}"; do
            case "$e" in
                PATH=*|RUSTUP_HOME=*|CARGO_HOME=*) ;;
                *) cmd+=(--env "$e") ;;
            esac
        done
        cmd+=("$image")
    else
        # By index: an empty array can't be expanded under `set -u` on bash 3.2.
        # A tool that was provisioned puts its directory first on the unit's
        # search path, ahead of the host's copy, in the order the unit names
        # its tools.
        unit_path=$LCI_ENV_PATH
        prov_dirs=""
        n=0
        while [ "$n" -lt "${#U_TOOLS[@]}" ]; do
            tool=${U_TOOLS[$n]}
            n=$((n + 1))
            unmet=$(tool_unmet "$tool")
            if [ "$unmet" != met ]; then
                not_run "$shown" "$class" "${unmet:-tool $(printf '%s' "$tool" | lci_tree_printable): its probe answer could not be read}"
                return
            fi
            dir=$(tool_dir "$tool")
            [ -z "$dir" ] || prov_dirs="$prov_dirs$dir:"
        done
        if [ -n "$prov_dirs" ]; then
            unit_path="$prov_dirs$LCI_ENV_PATH"
            lci_env_set PATH "$unit_path"
            echo "local-ci: $shown runs with PATH=$unit_path, its provisioned tools first" >&2
        fi
        # `env` reads a first word with an equals sign as a variable and one
        # with a leading dash as an option; neither is a program it can start.
        case "${argv[0]}" in
            -*|*=*)
                not_run "$shown" "$class" "could not start: $(printf '%s' "${argv[0]}" | lci_tree_printable) is not a program name the runner can pass through env"
                return ;;
        esac
        if ! (PATH=$unit_path; verification_exec_resolve "$TREE" "${argv[0]}") >/dev/null; then
            not_run "$shown" "$class" "could not start: $(printf '%s' "${argv[0]}" | lci_tree_printable) is not an executable program in the tested tree or on the unit's search path"
            return
        fi
        cmd=(/usr/bin/env -i "${LCI_ENV[@]}")
    fi

    # The unit's setup: the commands its hosted job runs before it, each a
    # script of the tested tree, started here the way the unit is, in the
    # unit's own clone and under the unit's own environment, in the order the
    # map gives them. What one leaves (a built binary, a tool installed under
    # the unit's HOME) is there for the next and for the unit, and for no
    # unit outside its group. A setup command that fails leaves the unit not run: the
    # check never started, so it neither passed nor failed. In a group it runs
    # once, before the group's first unit to get this far; SETUP_STATE keeps
    # how it ended for the later units: ok, or the reason none of them runs.
    n=0
    word=0
    [ "$SETUP_STATE" != ok ] || n=${#U_SETUP_LENS[@]}
    while [ "$n" -lt "${#U_SETUP_LENS[@]}" ]; do
        len=${U_SETUP_LENS[$n]}
        setup=()
        k=0
        while [ "$k" -lt "$len" ]; do
            setup[k]=${U_SETUP_WORDS[word + k]}
            k=$((k + 1))
        done
        word=$((word + len))
        n=$((n + 1))
        setup_shown=$(printf '%s ' "${setup[@]}" | lci_tree_printable)
        setup_shown=${setup_shown% }
        if [ -z "$image" ] && ! verification_exec_resolve "$TREE" "${setup[0]}" >/dev/null; then
            SETUP_STATE="its setup could not start: $(printf '%s' "${setup[0]}" | lci_tree_printable) is not an executable script in the tested tree"
            not_run "$shown" "$class" "$SETUP_STATE"
            return
        fi
        echo "local-ci: running the setup of $shown: $setup_shown" >&2
        setup_log="$RUNNER_DIR/logs/$i.setup-$n.log"
        unit_exec "$limit" "$maxp" "$setup_log" "$image" "${cmd[@]}" "${setup[@]}"
        if [ "$VL_TIMED_OUT" = true ]; then
            reason="timed out after ${limit}s"
        elif [ "$VL_RUNAWAY" = true ]; then
            reason="stopped: more than $maxp processes"
        elif [ "$VL_STATUS" -ne 0 ]; then
            reason="exit status $VL_STATUS"
        else
            continue
        fi
        CONTAINER=""
        SETUP_STATE="its setup failed, so the unit was not started: $setup_shown ($reason)"
        not_run "$shown" "$class" "$SETUP_STATE"
        quote_tail "$shown" "its setup printed" "$setup_log" >&2
        return
    done
    SETUP_STATE=ok

    echo "local-ci: running $shown" >&2
    CUT_OFF_UNIT=$shown CUT_OFF_LOG=$log
    # The unit stays the one running until its result line is out, so a stop in
    # between still reports a failure its output shows.
    unit_exec "$limit" "$maxp" "$log" "$image" "${cmd[@]}" "${argv[@]}"
    CONTAINER=""
    if [ "$VL_TIMED_OUT" = true ]; then
        reason="timed out after ${limit}s"
    elif [ "$VL_RUNAWAY" = true ]; then
        reason="stopped: more than $maxp processes"
    elif [ "$VL_STATUS" -ne 0 ]; then
        reason="exit status $VL_STATUS"
    else
        PASSED=$((PASSED + 1))
        unit_line "$shown" "$class" passed "$VL_DURATION_SECS" ""
        CUT_OFF_UNIT=""
        return
    fi
    FAILED=$((FAILED + 1))
    unit_line "$shown" "$class" failed "$VL_DURATION_SECS" "$reason"
    CUT_OFF_UNIT=""
    quote_tail "$shown" "of its output" "$log" >&2
}

# not_covered <shown id> <class> <reason>
not_covered() {
    NOT_COVERED=$((NOT_COVERED + 1))
    unit_line "$1" "$2" not-covered - "$3"
}

if [ "$COUNT" -eq 0 ]; then
    echo "local-ci: no unit is selected for this change"
fi

# The drift check, on the merged tree: scripts/check-ci-coverage.sh, the
# runner's own copy and never the tested tree's, run on a clone of its own at
# the merge commit. A unit that passes here stands for a hosted job only
# while the hosted job runs what the unit declares, and a commit can edit a
# workflow step and leave the map alone; nothing else in a run would see
# that. It runs in every run in which a unit is declared, by the merged map
# or by the default branch's, before any
# unit and whether or not the change selects one: a commit that edits a
# unit's hosted step and widens the workflow's path filter to reach its own
# change selects no unit here, and the hosted run starts the edited step. A
# run whose check has a finding, or could not be made, is not a pass.
#   DRIFT_OUTCOME   not-needed (no unit is declared), agree,
#                   findings, not-run
#   DRIFT_FINDINGS  the findings, one per line
#   DRIFT_WHY       why it was not run
DRIFT_OUTCOME=not-needed
DRIFT_FINDINGS=""
DRIFT_WHY=""
DRIFT_PROGRAM="$SCRIPT_DIR/check-ci-coverage.sh"
DRIFT_OVERRIDDEN=false
if [ -n "${LOCAL_CI_DRIFT_CHECK:-}" ]; then
    DRIFT_PROGRAM=$LOCAL_CI_DRIFT_CHECK
    DRIFT_OVERRIDDEN=true
fi
drift_check() {
    local out rc err="$RUNNER_DIR/logs/drift-check.err" line declared
    DRIFT_NOT_COVERED=0
    if ! unit_dir_fresh; then
        DRIFT_OUTCOME=not-run
        DRIFT_WHY="a tree to read the workflows from could not be made"
        return
    fi
    # The default branch's map says what is declared too: a unit it declares
    # and the merged tree's map does not is a finding of the check.
    if [ "$DEFAULT_MAP" != null ]; then
        declared=(--default-map "$RUNNER_DIR/default-map.json")
    else
        declared=()
    fi
    # ${declared[@]+...}: an empty array can't be expanded under `set -u` on
    # bash 3.2.
    if [ "$DRIFT_OVERRIDDEN" = true ]; then
        out=$("$DRIFT_PROGRAM" --root "$TREE" ${declared[@]+"${declared[@]}"} 2>"$err")
    else
        out=$("${BASH:-bash}" "$DRIFT_PROGRAM" --root "$TREE" ${declared[@]+"${declared[@]}"} 2>"$err")
    fi
    rc=$?
    unit_dir_remove
    # What the check found in a hosted job that runs no unit: counted for the
    # report, and never a finding.
    while IFS= read -r line; do
        case "$line" in
            "check-ci-coverage: not covered: rule "*) DRIFT_NOT_COVERED=$((DRIFT_NOT_COVERED + 1)) ;;
        esac
    done <<EOF
$out
EOF
    case "$rc" in
        0) DRIFT_OUTCOME=agree ;;
        1)
            # Its findings are its lines that name a rule.
            while IFS= read -r line; do
                case "$line" in
                    "check-ci-coverage: rule "*) DRIFT_FINDINGS="$DRIFT_FINDINGS${line#check-ci-coverage: }"$'\n' ;;
                esac
            done < <(printf '%s\n' "$out" | lci_tree_printable)
            if [ -n "$DRIFT_FINDINGS" ]; then
                DRIFT_OUTCOME=findings
            else
                DRIFT_OUTCOME=not-run
                DRIFT_WHY="it exited 1 and named no finding"
            fi
            ;;
        *)
            DRIFT_OUTCOME=not-run
            DRIFT_WHY="it exited $rc: $(tail -n 5 "$err" 2>/dev/null | lci_tree_printable | tr '\n' ' ')"
            ;;
    esac
}
# How many units are declared: the merged map's, and the default branch's
# with them, so a commit that empties the map still gets the check. A count
# that can't be read stops the run: left empty it would skip the check.
if ! DECLARED_UNIT_COUNT=$(json_in "$UNITS" | jq -rn '[inputs] as [$u] | $u.units | length'); then
    echo "local-ci: could not count the declared units" >&2
    exit 2
fi
case "$DECLARED_UNIT_COUNT" in
    ""|*[!0-9]*)
        echo "local-ci: the count of declared units is not a number, so the drift check can't be decided" >&2
        exit 2 ;;
esac
if [ "$LIST" -eq 0 ] && [ "$DECLARED_UNIT_COUNT" -gt 0 ]; then
    drift_check
    if [ "$DRIFT_OVERRIDDEN" = true ]; then
        echo "local-ci: LOCAL_CI_DRIFT_CHECK is set, so the drift check was made by $(printf '%s' "$DRIFT_PROGRAM" | lci_tree_printable) and not by the runner's own scripts/check-ci-coverage.sh"
    fi
    case "$DRIFT_OUTCOME" in
        agree) echo "local-ci: drift check: the hosted workflows and the map agree" ;;
        findings)
            echo "local-ci: drift check: $(printf '%s' "$DRIFT_FINDINGS" | awk 'NF { n++ } END { print n + 0 }') finding(s): the hosted workflows of the merged tree and its map disagree, so a hosted run starts something this run does not"
            printf '%s' "$DRIFT_FINDINGS" | sed 's/^/local-ci: drift check: /' >&2
            ;;
        *)
            DRIFT_OUTCOME=not-run
            echo "local-ci: drift check: not run: ${DRIFT_WHY:-no reason given}" ;;
    esac
    if [ "$DRIFT_NOT_COVERED" -gt 0 ]; then
        echo "local-ci: drift check: $DRIFT_NOT_COVERED not covered: found in hosted jobs that run no unit, which this run does not stand for and which fail nothing; scripts/check-ci-coverage.sh lists them"
    fi
fi

if [ "$LIST" -eq 0 ]; then
    probe_tools || exit $?
fi

# The order the units run in, and which of them share a tree. A group's
# units (see `group` above) run one after another, in the order they were
# selected, at the place of its first; every other unit keeps its place.
# For each place the program prints the unit's index and `-`, or `shared`
# when the unit runs in the tree the unit before it left, then a closing
# line. --list starts nothing and keeps the selection's order.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
ORDER_JQ='
[inputs] as [$s]
| [range(0; $s | length)] as $ix
| (reduce $ix[] as $i ([];
     if any(.[]; .i == $i) then .
     else $s[$i].group as $g
       | if $g == null then . + [{i: $i, shared: false}]
         else . + [$ix[] | select(. >= $i and $s[.].group == $g) | {i: ., shared: (. != $i)}] end
     end)) as $order
| if ($order | map(.i) | sort) == $ix then ($order[] | "\(.i) \(if .shared then "shared" else "-" end)"), "end-of-order"
  else error("not every selected unit once") end
'
EXEC_IDX=()
EXEC_SHARED=()
if [ "$LIST" -eq 0 ]; then
    ORDER=$(json_in "$SELECTED" | jq -rn "$ORDER_JQ") \
        || { echo "local-ci: could not order the selected units" >&2; exit 2; }
    ORDER="$ORDER"$'\n'
    while [ "${#EXEC_IDX[@]}" -lt "$COUNT" ]; do
        ROW=${ORDER%%$'\n'*}; ORDER=${ORDER#*$'\n'}
        ROW_IDX=${ROW%% *}
        case "$ROW_IDX" in
            ""|*[!0-9]*) ROW=bad ;;
        esac
        case "${ROW#* }" in
            -) EXEC_SHARED[${#EXEC_SHARED[@]}]=0 ;;
            shared) EXEC_SHARED[${#EXEC_SHARED[@]}]=1 ;;
            *) ROW=bad ;;
        esac
        EXEC_IDX[${#EXEC_IDX[@]}]=$ROW_IDX
        if [ "$ROW" = bad ]; then
            echo "local-ci: could not order the selected units" >&2
            exit 2
        fi
    done
    if [ "${ORDER%%$'\n'*}" != end-of-order ]; then
        echo "local-ci: could not order the selected units" >&2
        exit 2
    fi
else
    while [ "${#EXEC_IDX[@]}" -lt "$COUNT" ]; do
        EXEC_IDX[${#EXEC_IDX[@]}]=${#EXEC_IDX[@]}
        EXEC_SHARED[${#EXEC_SHARED[@]}]=0
    done
fi
# The tree on disk, kept for the next unit of its group: the id of the unit
# it was made for, empty when there is none to share. SETUP_STATE: how the
# group's setup ended there (see run_unit). SHARE_TREE: whether the unit
# about to run may take that tree.
TREE_FOR=""
SETUP_STATE=""
SHARE_TREE=0

POS=0
while [ "$POS" -lt "$COUNT" ]; do
    i=${EXEC_IDX[$POS]}
    SHARE_TREE=${EXEC_SHARED[$POS]}
    POS=$((POS + 1))
    # The unit's directory goes as soon as the unit has ended, so nothing it
    # left is on disk while the next one runs, unless the next is of its
    # group. A removal that fails has said so on stderr, and its status is
    # not acted on here: unit_dir_fresh removes the directory again before
    # the next unit and leaves that unit not run when it still can't, which
    # is what keeps a unit out of a directory another left.
    KEEP_TREE=0
    if [ "$POS" -lt "$COUNT" ] && [ "${EXEC_SHARED[$POS]}" = 1 ]; then
        KEEP_TREE=1
    fi
    if ! unit_read "$i"; then
        # Nothing of the unit is known, its id and class included, so its
        # line is given its place in the selection.
        WHY="the fields of the unit could not be read together, so it was not started with any of them missing"
        if [ "$LIST" -eq 1 ]; then
            echo "local-ci: selected unit $((i + 1)): $WHY" >&2
            exit 2
        fi
        not_run "selected-unit-$((i + 1))" unknown "$WHY"
    else
        ID=$U_ID
        CLASS=$U_CLASS
        case "$CLASS" in
            neutral)
                start_unit "$i" "$ID" "$CLASS"
                ;;
            per-platform)
                # Two legs: this platform's runs here, and the other's is
                # covered only by a run there.
                start_unit "$i" "$ID@$PLATFORM" "$CLASS"
                not_covered "$ID@$OTHER_PLATFORM" "$CLASS" "the $OTHER_PLATFORM leg is covered only by a run on $OTHER_PLATFORM"
                ;;
            *)
                if [ "$PLATFORM" = linux ]; then
                    start_unit "$i" "$ID" "$CLASS"
                else
                    not_covered "$ID" "$CLASS" "a linux-bound unit is covered only by a run on Linux"
                fi
                ;;
        esac
    fi
    if [ "$LIST" -eq 0 ] && [ "$KEEP_TREE" -eq 0 ]; then
        unit_dir_remove
        TREE_FOR=""
        SETUP_STATE=""
    fi
done

if [ "$LIST" -eq 1 ]; then
    exit 0
fi

# The run's outcome in one word and its exit code, from one ladder, so the
# two can't come to say different things: the first line that holds decides
# both. Exit 0 covers three outcomes, and only `passed` says a unit ran here
# and passed.
if [ "$FAILED" -gt 0 ]; then
    OUTCOME=failed; RC=1
elif [ "$DEFINITION_CHANGED" -gt 0 ]; then
    OUTCOME=definition-changed; RC=16
elif [ "$DRIFT_OUTCOME" = findings ]; then
    OUTCOME=workflows-disagree; RC=17
elif [ "$NOT_RUN" -gt 0 ] || [ "$DRIFT_OUTCOME" = not-run ]; then
    OUTCOME=incomplete; RC=13
elif [ "$COUNT" -eq 0 ]; then
    OUTCOME=no-units; RC=0
elif [ "$PASSED" -eq 0 ]; then
    OUTCOME=not-covered; RC=0
else
    OUTCOME=passed; RC=0
fi
TOTAL=$(($(date +%s) - START))

# The record: what was tested and how each unit ended, and none of what a
# unit printed.
RECORD="$RECORDS_DIR/$(date -u +%Y%m%dT%H%M%SZ)-$(printf '%.12s' "$LCI_COMMIT")-$$.json"
ENV_NAMES=$(for e in "${RUN_ENV[@]}"; do printf '%s\n' "${e%%=*}"; done)
if ! UNITS_RECORD=$(printf '%s' "$UNIT_LINES" | jq -cs '.') \
    || ! (umask 077 && json_in "$UNITS_RECORD" "$NOT_SELECTED" | jq -n \
        --arg started "$STARTED_AT" --arg commit "$LCI_COMMIT" --arg pushed "$LCI_PUSHED" \
        --arg default_branch "$LCI_DEFAULT_BRANCH" --arg default_commit "$LCI_DEFAULT_COMMIT" \
        --arg merge_commit "$LCI_MERGE_COMMIT" --arg platform "$PLATFORM" \
        --arg platform_override "$PLATFORM_OVERRIDE" --arg uname "$UNAME" \
        --arg repository "$REPOSITORY" --arg default_url "$DEFAULT_URL" \
        --arg default_url_effective "$DEFAULT_URL_EFFECTIVE" \
        --arg github_url_override "${LOCAL_CI_GITHUB_URL:-}" --arg only "$ONLY" \
        --arg env_names "$ENV_NAMES" --argjson tools "$TOOLS_FOUND" \
        --arg default_map "$DEFAULT_MAP_BLOB" --arg merged_map "$MERGED_MAP_BLOB" \
        --arg shared "$SHARED_BUILD" --argjson exit_code "$RC" --argjson total "$TOTAL" \
        --arg outcome "$OUTCOME" --arg runner_commit "$RUNNER_COMMIT" --arg runner_dirty "$RUNNER_DIRTY" \
        --arg host_bash "$HOST_BASH" --arg host_git "$HOST_GIT" --arg locale "$LCI_ENV_LOCALE_USED" \
        --argjson min_free_gb "$MIN_FREE_GB" --arg min_free_from "$MIN_FREE_FROM" \
        --arg drift_outcome "$DRIFT_OUTCOME" --arg drift_findings "$DRIFT_FINDINGS" \
        --arg drift_why "$DRIFT_WHY" --arg drift_overridden "$DRIFT_OVERRIDDEN" \
        '[inputs] as [$units, $not_selected]
         | {schema: "shirabe-local-ci-record/v1",
          started_at: $started,
          outcome: $outcome,
          runner: {commit: (if $runner_commit == "" then null else $runner_commit end),
                   uncommitted_changes: (if $runner_dirty == "" then null else $runner_dirty == "true" end)},
          commit: $commit,
          commit_pushed: ($pushed == "true"),
          repository: $repository,
          default_url: $default_url,
          default_url_effective: $default_url_effective,
          default_url_rewritten: ($default_url_effective != $default_url),
          github_url_overridden: ($github_url_override != ""),
          default_branch: $default_branch,
          default_commit: $default_commit,
          merge_commit: $merge_commit,
          maps: {default_branch: (if $default_map == "" then null else $default_map end),
                 merge_commit: (if $merged_map == "" then null else $merged_map end)},
          platform: $platform,
          platform_override: (if $platform_override == "" then null else $platform_override end),
          platform_uname: $uname,
          selection: (($only | split("\n") | map(select(length > 0))) as $named
                      | if ($named | length) > 0 then {mode: "named", units: $named} else {mode: "paths"} end),
          env_names: ($env_names | split("\n") | map(select(length > 0))),
          locale: $locale,
          min_free_gb: {gb: $min_free_gb, from: $min_free_from},
          host_tools: {bash: (if $host_bash == "" then null else $host_bash end),
                       git: (if $host_git == "" then null else $host_git end)},
          tools: ($tools | map_values(del(.dir))),
          drift_check: {outcome: $drift_outcome,
                        findings: ($drift_findings | split("\n") | map(select(length > 0))),
                        reason: (if $drift_why == "" then null else $drift_why end),
                        program_overridden: ($drift_overridden == "true")},
          units: $units,
          units_not_selected: $not_selected,
          shared_build: {used: ($shared != ""), path: (if $shared == "" then null else $shared end)},
          exit_code: $exit_code,
          total_secs: $total}' > "$RECORD"); then
    echo "local-ci: could not write the run's record under $RECORDS_DIR" >&2
    exit 2
fi

if [ -n "$SHARED_BUILD" ]; then
    echo "local-ci: shared build output: used, at $SHARED_BUILD"
else
    echo "local-ci: shared build output: none used"
fi
echo "local-ci: record $RECORD"
echo "local-ci: $PASSED passed, $FAILED failed, $NOT_RUN not run, $NOT_COVERED not covered on $PLATFORM"
echo "local-ci: total wall time ${TOTAL}s"

exit "$RC"
