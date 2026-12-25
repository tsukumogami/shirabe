#!/usr/bin/env bash
# check-macos-floor-setup.sh -- keep macos-floor.yml's per-suite setup the
# same as each suite's own workflow, check that every floor suite runs in
# exactly one of its jobs, and list the suites it runs.
#
# macos-floor.yml runs the macOS floor suites, all but the lists in NOT_DAILY
# ("Some lists are left out" below), on main once a day, and on any
# ref when dispatched, because pull requests merge without waiting for their
# macOS legs (shirabe#940). It has to give each suite the setup its own
# workflow's macOS leg gives it: the preflight suite needs a shirabe build,
# koto and niwa, the plan suite a Rust toolchain. Its setup is written apart
# from the original, and drifts when someone changes the original. This check
# fails the pull request that lets it drift.
#
# A floor workflow is any workflow but macos-floor.yml with a job that can run
# on macOS and a step that can run there calling
# scripts/check-bash-floor.sh --backend system <suite>. The rules for "can run
# on macOS" are check-macos-floor-legs.sh's. A suite's setup is the steps of
# that job that can run on macOS and come before its floor call, less any
# actions/checkout step.
#
# A setup is read as tools and steps. A step that is one of the tools
# .github/actions/setup-suites installs is that tool: `brew install jq` (or
# apt's) is jq; the Rust toolchain, the cargo cache (its paths; the key is not
# compared) and tsuku's setup action at the pins setup-suites uses are rust,
# cargo-cache and tsuku; a step that builds shirabe with `cargo build
# --release --locked --bin shirabe` is shirabe; `tsuku install -y` with no argument is
# koto; and a step that only runs scripts/assert-koto-floor.sh (with
# `command -v koto`) is koto's floor assertion. A setup-suites step is the
# tools its inputs turn on, koto counting as tsuku, koto and the floor
# assertion. Any other step is a step, compared by everything but its name
# and condition. Two setups match when they have the same tools and the same
# steps in the same order. Where a tool step stood among the steps is not
# compared, since setup-suites installs its tools in an order of its own and
# macos-floor.yml can't interleave them with copied steps. The cargo cache's
# key is not compared either: setup-suites keys every job's cache on
# Cargo.lock, while the suites' own jobs spell the key their own ways
# (`Cargo.lock`, `**/Cargo.lock`) for the one lock file the repository has.
#
# A suite FLOOR_SLICED_SUITES (macos-floor.yml's workflow env) names runs in
# slices instead, in one job with a slice matrix, whose floor step names it as
# its env's SUITE. The floor step has no `if`, the job sets SUITE_SLICE to
# `${{ matrix.slice }}/<n>`, and its name is
# `macOS floor: <suite> (${{ matrix.slice }}/<n>)` with the same n, which is
# what scripts/macos-floor-verdict.sh reads. Its setup is the suite's own,
# with no `if` and no per-suite input. A sliced job whose suite the list
# doesn't name fails, since the suite would run in another job too.
# scripts/check-suite-slices.sh checks that the matrix holds every slice.
#
# macos-floor.yml has two more jobs whose floor call names its suites at run time:
# `floor`, whose matrix runs a suite per job, and the folded job, with no
# matrix, which runs the suites FLOOR_FOLDED_SUITES (its workflow env) names
# in one floor call. Every other floor suite runs in exactly one of them: the
# folded job when the list names it, `floor` otherwise; a suite whose job is
# missing runs in no job and fails the check.
#
# In `floor`, a setup step with no `if` applies to every suite it runs, and a
# step whose `if` is `matrix.suite == '<suite>'` clauses joined by `||`
# applies to those suites; a setup-suites input is true or false for every
# suite, or `${{ <the same clauses> }}` for those suites. Any other condition
# or input value fails the check, since it can't be mapped to suites, and so
# does a clause naming a suite the job doesn't run. For each of its suites
# the tools and steps that apply must equal the suite's own.
#
# The folded job's setup applies to all its suites, so it takes no `if` and
# no per-suite input. Its tools must be every tool its suites' own jobs
# install, and no more; a suite whose own job has a step that isn't a tool
# can't be folded, since the job would give that step to every suite.
#
# For every suite, the env its job's floor step sees (its own, the job's and
# the workflow's) must hold every variable the suite's own floor step sees,
# except SUITE_SLICE, SUITE_SLICE_COSTS and SKILL_GATE_PART, which divide a
# suite's run across jobs (a matrix of slices, or the skill gate's suites and
# checks jobs): macos-floor.yml divides a suite its own way or not at all, and
# scripts/check-suite-slices.sh holds the shape of its slices. The two floor
# steps must set the same shell, working-directory and timeout.
# macos-floor.yml checks out the commit it resolved, with full history for
# every suite, which covers a suite whose own checkout asks for it, so a
# checkout's ref and fetch-depth are left out and its other inputs must
# match.
#
# A suite may run in more than one job of its own workflows (the skill-gate
# suite runs in both of the skill gate's jobs) when the jobs' setups match,
# their env compared without those three variables.
#
# A floor call that names its suite at run time is allowed only in
# macos-floor.yml, the one workflow whose suites this checks;
# check-macos-floor-legs.sh can't read such a suite either.
#
# Some suites are floor-only on macOS: their own workflow keeps the macOS job
# as the setup macos-floor.yml compares against, but starts it on no pull
# request and no push (FLOOR_ONLY_SUITES below: deliver, jev-withhold,
# offload-baseline, plan and rule-registry). Each must still be a floor suite,
# since taking its macOS job out would take it out of macos-floor.yml's
# matrix and leave it with no macOS run at all, and each job that runs it
# must stay in the floor-only shape check-macos-floor-legs.sh defines, so a
# pull request leg doesn't come back unnoticed.
#
# Two suites have no macOS job of their own at all: hooks and smoke run on
# macOS only in macos-floor.yml (NET_SUITES below), with koto installed, so
# the setup macos-floor.yml gives them is theirs and is compared with
# nothing. Each is added to the floor suites as long as its list,
# scripts/bash-floor/<suite>.list, exists; it must run in the `floor` matrix,
# since the folded job takes its setup from its suites' own jobs; and no
# other workflow's macOS job may run it, since that job's setup would then be
# the one to compare against.
#
# Some lists are left out of macos-floor.yml on purpose, because running them
# every day costs more macOS time than it is worth (NOT_DAILY below, one row a
# list with its reason). Left out is the exception: a list with a macOS job and
# no row runs in macos-floor.yml like any other. A row counts only while some
# job outside macos-floor.yml really runs the list, which is a job that
#   - has `runs-on: macos-latest`, no matrix, no `needs`, no
#     `continue-on-error`, and no `if` but the ready-pull-request or push-only
#     condition of check-macos-floor-legs.sh;
#   - calls the floor runner on the list in a step with no `if`, with none of
#     the variables set that divide a suite's run;
#   - sits in a workflow that starts on a push to main, whose paths cover the
#     list, the workflow, every script the list names and, when the list's
#     suites use yq ("yq comes from one place" below), setup-suites'
#     action.yml: nothing else would run them on macOS with a new yq.
#     (check-ci-layout.sh holds a workflow's pull request paths to its push
#     paths.)
# A row fails the check when its list doesn't exist, when it gives no reason,
# when no job runs the list so, when macos-floor.yml runs the list too (as a
# folded, floor-only or own suite, or by name), and when it is repeated. A list
# whose row fails, and which some macOS job still names, goes back into
# --suites until the row is fixed, so a broken row costs macOS time and never a
# suite's macOS run.
#
# yq comes from one place. A suite uses yq when a script its list names, or the
# script such a `<name>_test.sh` tests (`<name>.sh` beside it), runs yq as a
# command, plainly or behind a wrapper such as `timeout 5` or `env A=1`, looks
# for it (`command -v`, `type`, `hash`, `which`), or names it in a `for` list,
# the way a suite checks its tools. The skill gate's list stands for every
# skill's script suites too, since the gate runs them. Every macOS job that
# hands such a list to the floor runner, macos-floor.yml's included, must take
# yq from a setup-suites step with `yq: 'true'`, so no job runs on whatever yq
# the runner has, or on none. A yq in a comment, a quoted message or a heredoc
# isn't a use.
#
# What the yq rule can't see: it reads those scripts' text, not as fully as bash
# does, and follows nothing else. The likeliest suites it doesn't find are those
# that reach yq only
#   - through a library it sources or another script it starts;
#   - by its path, from a variable, or as an argument of a function of its own
#     (`need yq`);
#   - inside a heredoc, even one a shell reads, or a quoted command
#     (`bash -c 'yq ...'`);
#   - after a `case` arm inside a `$(...)`, whose `)` it takes for the end.
# Nor does it look at a macOS job that starts a suite without the floor runner.
#
# The yq scripts/check-bash-floor.sh puts in its Linux image must be the
# action's as well: FLOOR_YQ_VERSION is the action's YQ_VERSION and
# FLOOR_YQ_SHA256_AMD64 its YQ_SHA256. FLOOR_YQ_SHA256_ARM64 is compared with
# nothing, since the action downloads no Linux arm64 yq.
#
# The same parse gives macos-floor.yml its suites (--suites), so the suites it
# runs and the suites this checks can't disagree, and gives
# cancel-closed-pr-macos-runs.yml the workflows whose runs it cancels when a
# pull request closes (--workflows), so a new floor workflow is covered there
# without an edit too.
#
# Usage:
#   scripts/check-macos-floor-setup.sh            check macos-floor.yml
#   scripts/check-macos-floor-setup.sh --suites   print the floor suites as a
#                                                 JSON array (what
#                                                 macos-floor.yml runs)
#   scripts/check-macos-floor-setup.sh --all-suites
#                                                 print those and the lists left
#                                                 out of macos-floor.yml, as a
#                                                 JSON array: every list a macOS
#                                                 job runs
#   scripts/check-macos-floor-setup.sh --workflows
#                                                 print the file names of the
#                                                 workflows that run them, as a
#                                                 JSON array (macos-floor.yml
#                                                 itself is never one)
#
# Environment:
#   CHECK_MACOS_FLOOR_SETUP_DIR   the workflows directory to read (the tests);
#                                 default .github/workflows
#   CHECK_MACOS_FLOOR_SETUP_ACTION
#                                 the setup-suites action file (the tests);
#                                 default .github/actions/setup-suites/action.yml
#   CHECK_MACOS_FLOOR_SETUP_FLOOR_ONLY
#                                 the floor-only suites, space-separated, in
#                                 place of the recorded ones (the tests)
#   CHECK_MACOS_FLOOR_SETUP_NET_SUITES
#                                 macos-floor.yml's own suites, space-separated,
#                                 in place of the recorded ones (the tests)
#   CHECK_MACOS_FLOOR_SETUP_NOT_DAILY
#                                 the lists left out of macos-floor.yml, one
#                                 `<list><TAB><reason>` a line, in place of the
#                                 recorded ones (the tests)
#   CHECK_MACOS_FLOOR_SETUP_LISTS the directory of floor lists (the tests);
#                                 default scripts/bash-floor
#   CHECK_MACOS_FLOOR_SETUP_ROOT  the tree the lists' scripts and the floor
#                                 runner are read from (the tests); default
#                                 this repository
#
# Requires mikefarah yq v4 (to read the YAML) and python3.
#
# Exit codes:
#   0 -- the setups match and every suite runs in one job (or, with --suites,
#        --all-suites or --workflows, the list was printed)
#   1 -- one or more mismatches, each printed with the suite and the steps
#   2 -- a workflow, the setup-suites action or scripts/check-bash-floor.sh could
#        not be read, no floor suite was found, or a prerequisite is missing

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WF_DIR="${CHECK_MACOS_FLOOR_SETUP_DIR:-$REPO_ROOT/.github/workflows}"
ACTION="${CHECK_MACOS_FLOOR_SETUP_ACTION:-$REPO_ROOT/.github/actions/setup-suites/action.yml}"

MODE=check
case "${1:-}" in
    "") ;;
    --suites) MODE=suites ;;
    --all-suites) MODE=all-suites ;;
    --workflows) MODE=workflows ;;
    *) echo "usage: check-macos-floor-setup.sh [--suites|--all-suites|--workflows]" >&2; exit 2 ;;
esac

command -v yq >/dev/null 2>&1 || { echo "check-macos-floor-setup: yq (mikefarah v4) is required" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "check-macos-floor-setup: python3 is required" >&2; exit 2; }
[ -d "$WF_DIR" ] || { echo "check-macos-floor-setup: no workflows directory: $WF_DIR" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-setup.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

mkdir "$T/json" || exit 2
for wf in "$WF_DIR"/*.yml "$WF_DIR"/*.yaml; do
    [ -f "$wf" ] || continue
    base=$(basename "$wf")
    if ! yq -o=json '.' "$wf" >"$T/json/$base.json" 2>"$T/yq.err"; then
        echo "check-macos-floor-setup: could not read $wf: $(cat "$T/yq.err")" >&2
        exit 2
    fi
done

# The action is read only to check: listing needs nothing of it.
: >"$T/action.json"
if [ "$MODE" = check ]; then
    if [ ! -f "$ACTION" ] || ! yq -o=json '.' "$ACTION" >"$T/action.json" 2>"$T/yq.err"; then
        echo "check-macos-floor-setup: could not read the setup-suites action $ACTION: $(cat "$T/yq.err" 2>/dev/null)" >&2
        exit 2
    fi
fi

python3 - "$MODE" "$T/json" "$T/action.json" "${CHECK_MACOS_FLOOR_SETUP_LISTS:-$REPO_ROOT/scripts/bash-floor}" \
    "${CHECK_MACOS_FLOOR_SETUP_ROOT:-$REPO_ROOT}" <<'PY'
import glob, json, os, re, sys

mode, json_dir, action_file, lists_dir, root = sys.argv[1:6]
# The safety net: the one workflow that runs the floor suites after merge
# whatever the merge changed, all but the NOT_DAILY lists.
NET = "macos-floor.yml"
# The composite action macos-floor.yml sets up through, as a step names it.
SETUP_SUITES = "./.github/actions/setup-suites"

# The suites whose macOS run is NET's alone: their own workflows keep the
# macOS job, as the setup NET compares against, but start it on no pull
# request and no push. Dropping that job would drop the suite from NET's
# suites too, and with it the suite's last macOS read, so each one must stay
# a floor suite, and its job must stay in the floor-only shape.
FLOOR_ONLY_SUITES = ("deliver", "jev-withhold", "offload-baseline", "plan", "rule-registry")
override = os.environ.get("CHECK_MACOS_FLOOR_SETUP_FLOOR_ONLY")
if override is not None:
    FLOOR_ONLY_SUITES = tuple(override.split())
# The suites whose one macOS run is NET's, with no job of their own in any
# other workflow: the setup NET's floor matrix gives them is their own.
NET_SUITES = ("hooks", "smoke")
override = os.environ.get("CHECK_MACOS_FLOOR_SETUP_NET_SUITES")
if override is not None:
    NET_SUITES = tuple(override.split())
# The lists a macOS job runs that NET leaves out, each with its reason. The rules
# are in the header, under "Some lists are left out". Adding a row takes a list
# out of the daily run and out of what a release waits for. The weekly figures
# count 19 runs a week, scheduled and dispatched, as in December 2026.
NOT_DAILY = (
    ("shipped-scripts", "runs on ready pull requests and on main when its own files change; "
                        "at 9.0 minutes a run, daily would add about 170 macOS minutes a week"),
    ("ci-guards", "runs on ready pull requests and on main when its own files change; "
                  "at 5.7 minutes a run, daily would add about 110 macOS minutes a week"),
    ("script-lints", "runs on ready pull requests and on main when its own files change; "
                     "at 4.1 minutes a run, daily would add about 80 macOS minutes a week"),
    ("run-evals", "runs on main when its own files change; at 15.2 minutes a run, "
                  "daily would add about 290 macOS minutes a week"),
    ("handoff", "runs on main when its own files change; at 22.9 minutes a run, "
                "daily would add about 435 macOS minutes a week"),
    ("slow-guards", "runs on ready pull requests and on main when its own files change; "
                    "at 9.6 minutes a run, daily would add about 180 macOS minutes a week"),
)
override = os.environ.get("CHECK_MACOS_FLOOR_SETUP_NOT_DAILY")
if override is not None:
    NOT_DAILY = tuple((line.split("\t", 1) + [""])[:2] for line in override.splitlines() if line)
# check-macos-floor-legs.sh's READY_PR_IF, PUSH_ONLY_IF, FLOOR_ONLY_MATRIX and
# FLOOR_ONLY_IF. check-suite-slices.sh holds the first two as well, so a change
# to either of those belongs in all three files, and a change to one of the
# others in this file and check-macos-floor-legs.sh.
READY_PR_IF = "github.event_name != 'pull_request' || github.event.pull_request.draft == false"
PUSH_ONLY_IF = "github.event_name != 'pull_request'"
FLOOR_ONLY_MATRIX = (
    "${{ fromJSON((github.event_name == 'pull_request' || github.event_name == 'push')"
    " && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}")
FLOOR_ONLY_IF = "github.event_name != 'pull_request' && github.event_name != 'push'"


def floor_only_shape(job):
    """The job starts its macOS leg on no pull request and no push."""
    matrix = (job.get("strategy") or {}).get("matrix")
    if isinstance(matrix, dict) and "os" in matrix:
        return matrix["os"] == FLOOR_ONLY_MATRIX and job.get("runs-on") == "${{ matrix.os }}"
    return job.get("runs-on") == "macos-latest" and job.get("if") == FLOOR_ONLY_IF

workflows = {}
for name in sorted(os.listdir(json_dir)):
    with open(os.path.join(json_dir, name)) as fh:
        workflows[name[: -len(".json")]] = json.load(fh) or {}

# The same reading of "can run on macOS", and of a floor call, as
# check-macos-floor-legs.sh; a change to either file's rules belongs in both.
LINUX_ONLY = re.compile(
    r"^\s*(?:\$\{\{\s*)?(?:"
    r"runner\.os\s*==\s*['\"]Linux['\"]"
    r"|runner\.os\s*!=\s*['\"]macOS['\"]"
    r"|matrix\.os\s*==\s*['\"]ubuntu[\w.-]*['\"]"
    r"|startsWith\(\s*matrix\.os\s*,\s*['\"]ubuntu['\"]\s*\)"
    r")(?:\s*\}\})?\s*$")
FLOOR = re.compile(r"(?:^|&&|\|\||;)\s*(?:\./)?scripts/check-bash-floor\.sh\b([^#;&|]*)")
FLOOR_SYSTEM = re.compile(r"--backend(?:\s+|=)system\b")
SUITE_CLAUSE = r"matrix\.suite\s*==\s*'([a-z0-9-]+)'"
SUITE_CLAUSES = SUITE_CLAUSE + r"(?:\s*\|\|\s*" + SUITE_CLAUSE + r")*"
SUITE_IF = re.compile(r"^\s*(?:\$\{\{\s*)?" + SUITE_CLAUSES + r"(?:\s*\}\})?\s*$")
# An input's value has to be an expression to be evaluated at all.
SUITE_INPUT = re.compile(r"^\s*\$\{\{\s*" + SUITE_CLAUSES + r"\s*\}\}\s*$")
COMPARED = ("uses", "run", "with", "env", "shell", "working-directory",
            "continue-on-error", "timeout-minutes")
FLOOR_STEP_KEYS = ("shell", "working-directory", "timeout-minutes")
# macos-floor.yml checks out the commit it resolved, with full history.
CHECKOUT_IGNORED = ("ref", "fetch-depth")


def macos_job(job):
    where = json.dumps([job.get("runs-on"), (job.get("strategy") or {}).get("matrix")]).lower()
    return "macos" in where


def can_run_on_macos(step):
    cond = str(step.get("if") or "")
    return not (cond and LINUX_ONLY.match(cond))


def floor_suites(step):
    """The suites a step's floor calls name, or None when it makes none. A
    suite named at run time comes back as "$"."""
    if not step.get("run") or step.get("continue-on-error"):
        return None
    found = None
    for line in re.sub(r"\\\n", " ", str(step["run"])).splitlines():
        m = FLOOR.search(line.strip())
        if not m or not FLOOR_SYSTEM.search(m.group(1)):
            continue
        found = found or []
        for a in re.sub(r"\$\{\{.*?\}\}", "$", m.group(1)).split():
            if a.startswith("-") or a == "system":
                continue
            found.append("$" if "$" in a else a)
    return found


def is_checkout(step):
    return str(step.get("uses") or "").startswith("actions/checkout@")


def norm(step):
    return {k: step[k] for k in COMPARED if k in step}


def floor_extras(step):
    """What the floor step itself sets, besides its command and env."""
    return {k: step[k] for k in FLOOR_STEP_KEYS if k in step}


def checkout_with(step):
    return {k: v for k, v in (step.get("with") or {}).items() if k not in CHECKOUT_IGNORED}


# The variables that divide one suite's run across jobs (see the header).
# macos-floor.yml sets its own for a suite in FLOOR_SLICED_SUITES and none for
# the others, so they aren't compared.
SPLIT_VARS = ("SUITE_SLICE", "SUITE_SLICE_COSTS", "SKILL_GATE_PART")


def whole_env(env):
    return {k: v for k, v in env.items() if k not in SPLIT_VARS}


def env_of(wf, job, step):
    """The env the floor step sees: the workflow's, the job's and its own."""
    env = dict(wf.get("env") or {})
    env.update(job.get("env") or {})
    env.update(step.get("env") or {})
    return env


# Every floor suite outside macos-floor.yml, with the setup its own job gives it.
suites = {}
# The workflows those suites run in.
floor_workflows = set()
# Every job a suite runs in, with whether it is in the floor-only shape.
suite_jobs = {}
# Every floor call of a suite: the workflow's name, the job's name and the step.
floor_calls = {}
problems = []
for wf_name, wf in workflows.items():
    if wf_name == NET:
        continue
    for job_name, job in (wf.get("jobs") or {}).items():
        if not isinstance(job, dict) or not macos_job(job):
            continue
        setup = []
        checkout = {}
        for step in job.get("steps") or []:
            if not isinstance(step, dict) or not can_run_on_macos(step):
                continue
            named = floor_suites(step)
            if named is None:
                if is_checkout(step):
                    checkout = checkout_with(step)
                else:
                    setup.append(norm(step))
                continue
            for suite in named:
                if suite == "$":
                    # check-macos-floor-legs.sh can't read such a suite either,
                    # so only macos-floor.yml, whose suites this checks, may.
                    problems.append(("(run time)", f"{wf_name} job {job_name} names its floor "
                                     f"suite at run time; only {NET} may"))
                    continue
                if suite == "all":
                    continue
                entry = {"where": f"{wf_name} job {job_name}", "setup": list(setup),
                         "env": whole_env(env_of(wf, job, step)), "floor": floor_extras(step),
                         "checkout": checkout}
                key = ("setup", "env", "floor", "checkout")
                prior = suites.get(suite)
                if prior and [prior[k] for k in key] != [entry[k] for k in key]:
                    problems.append((suite, f"runs in {prior['where']} and in {entry['where']} "
                                     "with different setups; macos-floor.yml can give it only one"))
                suites.setdefault(suite, entry)
                floor_workflows.add(wf_name)
                suite_jobs.setdefault(suite, []).append((entry["where"], floor_only_shape(job)))
                floor_calls.setdefault(suite, []).append((wf_name, job_name, step))

for suite in NET_SUITES:
    if suite in suites:
        problems.append((suite, f"is recorded as {NET}'s own suite, but {suites[suite]['where']} "
                         "runs it on macOS too; take it out of NET_SUITES, so that job's setup "
                         f"is the one {NET}'s is compared with"))
        continue
    if not os.path.isfile(os.path.join(lists_dir, f"{suite}.list")):
        problems.append((suite, f"is recorded as {NET}'s own suite, but "
                         f"scripts/bash-floor/{suite}.list is missing, so the floor runner has "
                         "no such suite"))
        continue
    suites[suite] = {"where": f"{NET} (its own suite)", "setup": [], "net": True}

if not suites:
    print("check-macos-floor-setup: no workflow runs a macOS floor suite", file=sys.stderr)
    sys.exit(2)


# -- the lists macos-floor.yml leaves out --------------------------------------

def path_matches(pattern, path):
    """A workflow's paths pattern against a path: `*` within one directory,
    `**` across them. Any other special character is refused by the caller."""
    parts = re.split(r"(\*\*|\*)", pattern)
    return re.fullmatch("".join({"**": ".*", "*": "[^/]*"}.get(p, re.escape(p))
                                for p in parts), path) is not None


def list_scripts(suite):
    """The scripts a floor list names, without its directive lines, read as
    check-macos-suites.sh reads them."""
    with open(os.path.join(lists_dir, f"{suite}.list")) as fh:
        found = [line.strip() for line in fh]
    return [l for l in found if l and not l.startswith("#")
            and not re.match(r"(?:workflow|needs|cost|slice):", l)]


# yq where a command starts: first on the line, after an operator, a keyword or
# a `case` arm, with any assignments and wrappers before it; or looked for; or a
# word of a `for` list (`for tool in git python3 yq; do`).
ASSIGN = r"(?:[A-Za-z_]\w*=(?:\((?:[^()]|\([^()]*\))*\)|`[^`]*`|[^\s()`])*\s+)*"
YQ_CALL = re.compile(
    r"(?:(?:^|[;&|({!`]|(?:^|;;|\bin\b)\s*[^\s();][^();\n]*\)"
    r"|\b(?:then|do|else|if|elif|while|until)\b)\s*" + ASSIGN +
    r"(?:(?:command|exec|env|time|timeout|nice|nohup|xargs|sudo)\s+"
    r"(?:(?:-[knsuILP]\s+[\w.{}]+|-\S+|\d\S*)\s+)*" + ASSIGN + r")*"
    r"|(?<![\w-])(?:command\s+-[vV]|type|hash|which)\s+(?:[^\s;&|<>()]+\s+)*"
    r"|\bfor\s+\w+\s+in\s(?:[^;\n]*\s)?)yq(?=$|[\s;)&|<>`])", re.M)
SKILL_GATE = "scripts/skill-gate.sh"


HEREDOC = re.compile(r"<<(-?)[ \t]*(?:\\?([\w.-]+)|'([^'\n]+)'|\"([^\"\n]+)\")")


def shell_code(text):
    """The commands of a shell script: its text without comments, heredocs and
    what its strings say. A command substitution in a string stays, and so does
    a string that is only `yq`."""
    out, i = [], 0
    inside = []  # the open (, ` and " around text[i]; "((" is arithmetic
    ends = []    # the end lines of the heredocs this line opens
    while i < len(text):
        c, quoted = text[i], inside[-1:] == ['"']
        if c == "\\":
            out.append("" if quoted else " " if text[i + 1:i + 2] == "\n" else "_")
            i += 1
        elif c == '"':
            if quoted:
                inside.pop()
                out.append('""')
            elif text.startswith('"yq"', i):
                out.append("yq")
                i += 3
            else:
                inside.append(c)
        elif c == "`":
            if inside[-1:] == [c]:
                inside.pop()
            else:
                inside.append(c)
            out.append(c)
        elif quoted:
            if text.startswith("$(", i):
                inside.append("(")
                out.append("$(")
                i += 1
        elif c == "'":
            ansi = i > 0 and text[i - 1] == "$"
            end = re.compile(r"(?:[^'\\]|\\.)*'" if ansi else r"[^']*'", re.S).match(text, i + 1)
            said = end.group()[:-1] if end else ""
            out.append("yq" if said == "yq" else '""')
            i = end.end() - 1 if end else len(text)
        elif c == "#" and (i == 0 or text[i - 1] in " \t\n;&|("):
            end = text.find("\n", i)
            i = end - 1 if end >= 0 else len(text)
        elif text.startswith("<<<", i):
            out.append("<<<")
            i += 2
        elif "((" not in inside and (here := HEREDOC.match(text, i)):
            ends.append(("\\t*" if here[1] else "") + re.escape(here[2] or here[3] or here[4]))
            out.append("<<")
            i = here.end() - 1
        else:
            if c == "(":
                inside.append("((" if text[i - 1:i] == "(" else c)
            elif c == ")" and inside[-1:] in (["("], ["(("]):
                inside.pop()
            elif c == "\n":
                for line in ends:
                    end = re.compile(rf"^{line}$", re.M).search(text, i + 1)
                    i = end.end() if end else i
                ends = []
            out.append(c)
        i += 1
    return "".join(out)


def calls_yq(path):
    try:
        with open(os.path.join(root, path), errors="replace") as fh:
            text = fh.read()
    except OSError:
        return False
    return "yq" in text and bool(YQ_CALL.search(shell_code(text)))


def uses_yq(suite):
    """The first script that makes this suite one that needs yq, or None."""
    if not os.path.isfile(os.path.join(lists_dir, f"{suite}.list")):
        return None
    scripts = list_scripts(suite)
    if SKILL_GATE in scripts:
        scripts += sorted(os.path.relpath(p, root) for p in
                          glob.glob(os.path.join(root, "skills/*/scripts/*_test.sh")))
    for script in scripts:
        tested = re.sub(r"_test\.sh$", ".sh", script)
        for path in dict.fromkeys((script, tested)):
            if calls_yq(path):
                return path
    return None


def why_not_run(suite, wf_name, job_name, step):
    """What keeps this floor call from being a real run of the list after a
    change to it lands on main, or None."""
    wf = workflows[wf_name]
    job = wf["jobs"][job_name]
    if job.get("runs-on") != "macos-latest" or job.get("strategy"):
        return "the job isn't on a plain runs-on: macos-latest with no matrix"
    if job.get("if") not in (None, READY_PR_IF, PUSH_ONLY_IF):
        return f"the job's condition {job['if']!r} can keep it from starting on a push to main"
    if job.get("needs"):
        return "the job needs another, whose skip or failure would skip it"
    if job.get("continue-on-error"):
        return "the job continues on error, so its failure shows nowhere"
    if "if" in step:
        return "the floor step has a condition"
    for key in SPLIT_VARS:
        if key in env_of(wf, job, step):
            return f"{key} is set, so the job runs only a part of the list"
    on = wf.get("on")
    push = on.get("push") if isinstance(on, dict) else None
    if not isinstance(push, dict) or "main" not in (push.get("branches") or []):
        return "its workflow names no push to main"
    if "paths-ignore" in push:
        return "its workflow's push has paths-ignore, which this check doesn't read"
    paths = push.get("paths")
    if paths is None:
        return None
    odd = [p for p in paths if re.search(r"[!?+\[\]]", str(p))]
    if odd:
        return f"its workflow's push paths hold {odd[0]!r}, which this check doesn't read"
    wanted = [f"scripts/bash-floor/{suite}.list", f".github/workflows/{wf_name}"]
    if uses_yq(suite):
        wanted.append(f"{SETUP_SUITES[2:]}/action.yml")
    for path in wanted + list_scripts(suite):
        if not any(path_matches(str(p), path) for p in paths):
            return f"its workflow's push paths don't cover {path}"
    return None


net_wf = workflows.get(NET) or {}
net_named = set()
for job in (net_wf.get("jobs") or {}).values():
    for step in (job.get("steps") or []) if isinstance(job, dict) else []:
        if isinstance(step, dict):
            net_named |= set(floor_suites(step) or [])
net_runs = net_named | set(NET_SUITES) | set(FLOOR_ONLY_SUITES)
net_runs |= set(str((net_wf.get("env") or {}).get("FLOOR_FOLDED_SUITES") or "").split())

left_out = set()
rows_seen = set()
for suite, reason in NOT_DAILY:
    row = f"is recorded as left out of {NET} (NOT_DAILY)"
    faults = []
    if suite in rows_seen:
        faults.append(f"{row} twice")
    rows_seen.add(suite)
    if not reason.strip():
        faults.append(f"{row} with no reason")
    if suite in net_runs:
        faults.append(f"{row}, but {NET} runs it: it is folded, floor-only, {NET}'s own or "
                      "named there; take out the row or that")
    if not os.path.isfile(os.path.join(lists_dir, f"{suite}.list")):
        faults.append(f"{row}, but scripts/bash-floor/{suite}.list doesn't exist")
    elif suite not in floor_calls:
        faults.append(f"{row}, but no other workflow's macOS job runs it, so nothing runs it on macOS")
    else:
        whys = [(wf_name, job_name, why_not_run(suite, wf_name, job_name, step))
                for wf_name, job_name, step in floor_calls[suite]]
        if all(why for _, _, why in whys):
            faults.append(f"{row}, but no job really runs it: " + "; ".join(
                f"{wf_name} job {job_name}: {why}" for wf_name, job_name, why in whys))
    problems.extend((suite, fault) for fault in faults)
    if faults:
        left_out.discard(suite)
    else:
        left_out.add(suite)
all_suites = sorted(suites)
suites = {name: entry for name, entry in suites.items() if name not in left_out}

if mode == "all-suites":
    print(json.dumps(all_suites))
    sys.exit(0)
if mode == "suites":
    print(json.dumps(sorted(suites)))
    sys.exit(0)
if mode == "workflows":
    print(json.dumps(sorted(floor_workflows)))
    sys.exit(0)

# -- the tools setup-suites installs ------------------------------------------

with open(action_file) as fh:
    action = json.load(fh) or {}
# What each input of setup-suites stands for. koto installs tsuku too and
# asserts the floor. tools is a list, not a switch: tools_input reads it.
INPUT_TOOLS = {"jq": {"jq"}, "yq": {"yq"}, "rust": {"rust"}, "cargo-cache": {"cargo-cache"},
               "shirabe": {"shirabe"}, "tsuku": {"tsuku"},
               "koto": {"tsuku", "koto", "koto-floor"}, "tools": set()}


def tools_input(value):
    """What setup-suites' tools input installs: tsuku and one install:<target>
    per listed target; None when the value is an expression, which differs
    by run and so matches nothing."""
    if isinstance(value, bool) or "${{" in str(value):
        return None
    targets = {line.strip() for line in str(value).splitlines() if line.strip()}
    return ({"tsuku"} | {f"install:{t}" for t in targets}) if targets else set()
declared = set((action.get("inputs") or {}).keys())
if declared != set(INPUT_TOOLS):
    print(f"check-macos-floor-setup: setup-suites declares the inputs {sorted(declared)}, "
          f"and this check reads {sorted(INPUT_TOOLS)}; change the two together", file=sys.stderr)
    sys.exit(2)
action_uses = {}
cache_paths = None
for step in (action.get("runs") or {}).get("steps") or []:
    uses = str(step.get("uses") or "")
    for tool, prefix in (("rust", "dtolnay/rust-toolchain@"), ("cargo-cache", "actions/cache@"),
                         ("tsuku", "tsukumogami/tsuku/.github/actions/setup-tsuku@")):
        if uses.startswith(prefix):
            action_uses[tool] = uses
            if tool == "cargo-cache":
                cache_paths = (step.get("with") or {}).get("path")
if set(action_uses) != {"rust", "cargo-cache", "tsuku"}:
    print("check-macos-floor-setup: setup-suites no longer uses the Rust toolchain, cache and "
          f"tsuku actions this check compares against (found {sorted(action_uses)})", file=sys.stderr)
    sys.exit(2)


def lines(text):
    return [l.strip() for l in str(text).splitlines()
            if l.strip() and l.strip() != "set -euo pipefail"]


def tool_of(step):
    """The tool a step is, or None when it is no tool."""
    uses, run = str(step.get("uses") or ""), step.get("run")
    for tool in ("rust", "tsuku"):
        if uses == action_uses[tool]:
            return tool
    if uses == action_uses["cargo-cache"]:
        if lines((step.get("with") or {}).get("path") or "") == lines(cache_paths or ""):
            return "cargo-cache"
        return None
    if uses or not run:
        return None
    body = lines(run)
    if body in (["brew install jq"], ["sudo apt-get install -y jq"]):
        return "jq"
    if body == ["tsuku install -y"]:
        return "koto"
    if body and body[0] == "cargo build --release --locked --bin shirabe":
        return "shirabe"
    if body and set(body) <= {"command -v koto", "scripts/assert-koto-floor.sh",
                              "bash scripts/assert-koto-floor.sh"} \
            and any("assert-koto-floor" in l for l in body):
        return "koto-floor"
    if any("mikefarah/yq/releases/download" in l for l in body):
        return "yq"
    return None


def literal(value):
    """An input value that is the same for every suite: True, False or None."""
    if isinstance(value, bool):
        return value
    if str(value).strip() in ("true", "false"):
        return str(value).strip() == "true"
    return None


def read_setup(steps):
    """A suite's own setup as (tools, steps). A setup-suites step whose inputs
    are not all literal is read as a step, so it matches nothing."""
    tools, rest = set(), []
    for step in steps:
        if str(step.get("uses") or "") == SETUP_SUITES:
            given = step.get("with") or {}
            values = {k: (tools_input(v) if k == "tools" else literal(v)) for k, v in given.items()}
            if all(v is not None for v in values.values()) and set(values) <= set(INPUT_TOOLS):
                for k, v in values.items():
                    if k == "tools":
                        tools |= v
                    elif v:
                        tools |= INPUT_TOOLS[k]
                continue
            rest.append(norm(step))
            continue
        tool = tool_of(step)
        if tool:
            tools.add(tool)
        else:
            rest.append(norm(step))
    return tools, rest


for entry in suites.values():
    if not entry.get("net"):
        entry["tools"], entry["steps"] = read_setup(entry["setup"])


def gives_yq(job, floor_at, suite):
    """Whether a setup-suites step before the floor call gives this suite yq."""
    for step in (job.get("steps") or [])[:floor_at]:
        if not isinstance(step, dict) or str(step.get("uses") or "") != SETUP_SUITES:
            continue
        cond = str(step.get("if") or "").strip()
        if cond and not re.fullmatch(r"runner\.os\s*==\s*'macOS'", cond) and not (
                SUITE_IF.match(cond) and suite in re.findall(SUITE_CLAUSE, cond)):
            continue
        value = (step.get("with") or {}).get("yq")
        if literal(value) or (SUITE_INPUT.match(str(value))
                              and suite in re.findall(SUITE_CLAUSE, str(value))):
            return True
    return False


def need_yq(suite, wf_name, job_name, job, floor_at):
    script = uses_yq(suite)
    if script and not gives_yq(job, floor_at, suite):
        problems.append((suite, f"{script} runs yq, but {wf_name} job {job_name} doesn't get it from "
                         "setup-suites: give the job a setup-suites step with yq: 'true' before "
                         "its floor step"))


for suite, calls in sorted(floor_calls.items()):
    for wf_name, job_name, step in calls:
        job = workflows[wf_name]["jobs"][job_name]
        at = next(i for i, s in enumerate(job["steps"]) if s is step)
        need_yq(suite, wf_name, job_name, job, at)

# The floor runner's own yq, for its Linux image, against the action's.
RUNNER = "scripts/check-bash-floor.sh"
action_yq = next((s["env"] for s in (action.get("runs") or {}).get("steps") or []
                  if "YQ_VERSION" in (s.get("env") or {})), {})
try:
    with open(os.path.join(root, RUNNER)) as fh:
        runner_text = fh.read()
except OSError as err:
    print(f"check-macos-floor-setup: could not read {RUNNER}: {err}", file=sys.stderr)
    sys.exit(2)
for ours, theirs in (("FLOOR_YQ_VERSION", "YQ_VERSION"), ("FLOOR_YQ_SHA256_AMD64", "YQ_SHA256")):
    found = re.search(rf"(?m)^{ours}=[\"']?([^\s\"'#]+)", runner_text)
    have, want = found and found.group(1), action_yq.get(theirs)
    if have is None or want is None or have != str(want):
        problems.append(("(yq pin)", f"{RUNNER} has {ours} {have or 'nowhere'}, and setup-suites' "
                         f"action.yml has {theirs} {want or 'nowhere'}; the two must be the same yq"))


def show(tools, steps):
    return f"tools {json.dumps(sorted(tools))}, steps {json.dumps(steps)}"

# -- macos-floor.yml's jobs ----------------------------------------------------

net = workflows.get(NET)
if net is None:
    print(f"check-macos-floor-setup: {NET} is missing, so the suites it "
          "runs lose their daily macOS run on main and the one on the commit a release is cut "
          "from; the lists in NOT_DAILY run in their own workflows and aren't affected")
    sys.exit(1)

matrix_jobs, folded_jobs = [], []
# The jobs with a slice matrix, by suite: [(job name, job, step index)].
slice_jobs = {}
for job_name, job in (net.get("jobs") or {}).items():
    if not isinstance(job, dict):
        continue
    for i, step in enumerate(job.get("steps") or []):
        if isinstance(step, dict) and "$" in (floor_suites(step) or []):
            matrix = (job.get("strategy") or {}).get("matrix")
            if isinstance(matrix, dict) and "slice" in matrix:
                suite = str((step.get("env") or {}).get("SUITE") or "(none)")
                slice_jobs.setdefault(suite, []).append((job_name, job, i))
            elif isinstance(matrix, dict) and "suite" in matrix:
                matrix_jobs.append((job_name, job, i))
            else:
                folded_jobs.append((job_name, job, i))
            break
if len(matrix_jobs) > 1 or len(folded_jobs) > 1:
    print(f"check-macos-floor-setup: {NET} must have one job whose matrix runs a suite per job "
          f"and at most one folded job, each with a floor call naming its suites at run time; "
          f"found {len(matrix_jobs)} and {len(folded_jobs)}")
    sys.exit(1)

fold_list = str((net.get("env") or {}).get("FLOOR_FOLDED_SUITES") or "").split()
for stale in sorted(set(fold_list) - set(suites)):
    problems.append((stale, "is in FLOOR_FOLDED_SUITES, but no workflow runs it on the macOS floor"))
folded = sorted(set(fold_list) & set(suites))
slice_list = str((net.get("env") or {}).get("FLOOR_SLICED_SUITES") or "").split()
for stale in sorted(set(slice_list) - set(suites)):
    problems.append((stale, "is in FLOOR_SLICED_SUITES, but no workflow runs it on the macOS floor"))
for both in sorted(set(slice_list) & set(fold_list)):
    problems.append((both, "is in FLOOR_SLICED_SUITES and in FLOOR_FOLDED_SUITES; it can run in only one"))
sliced = sorted((set(slice_list) & set(suites)) - set(folded))
alone = sorted(set(suites) - set(folded) - set(sliced))


def job_setup(job_name, job, floor_at, runs, per_suite, kind="folded"):
    """Which tools and steps of a job's setup apply to each suite it runs.
    kind names a job whose setup takes no condition: folded or sliced."""
    have = {s: (set(), []) for s in runs}
    checkout = {}
    for step in (job.get("steps") or [])[:floor_at]:
        if not isinstance(step, dict):
            continue
        if is_checkout(step):
            checkout = checkout_with(step)
            continue
        label = step.get("name") or json.dumps(norm(step))[:60]
        cond = step.get("if")
        if cond is None:
            applies = set(runs)
        elif not per_suite:
            problems.append((f"({kind})", f"step \"{label}\" of job {job_name} has a condition; "
                             f"the {kind} job's setup applies to every suite it runs"))
            continue
        else:
            if not SUITE_IF.match(str(cond)):
                problems.append(("(any)", f"step \"{label}\": condition {cond!r} is not "
                                 "matrix.suite == '<suite>' clauses joined by ||; write it as "
                                 "matrix.suite == 'a' || matrix.suite == 'b'"))
                continue
            applies = set(re.findall(SUITE_CLAUSE, str(cond)))
            for stale in sorted(applies - set(runs)):
                problems.append((stale, f"step \"{label}\" names a suite job {job_name} "
                                 "doesn't run" if stale in suites else
                                 f"step \"{label}\" names a suite no workflow runs on the macOS floor"))
            applies &= set(runs)
        if str(step.get("uses") or "") == SETUP_SUITES:
            for key, value in (step.get("with") or {}).items():
                if key not in INPUT_TOOLS:
                    problems.append(("(any)", f"step \"{label}\" gives setup-suites the input "
                                     f"{key!r}, which it doesn't declare"))
                    continue
                if key == "tools":
                    listed = tools_input(value)
                    if listed is None:
                        problems.append(("(any)", f"step \"{label}\": input tools is {value!r}; "
                                         "list the targets literally and limit the step to "
                                         "its suites with its condition"))
                        continue
                    for s in applies:
                        have[s][0].update(listed)
                    continue
                lit = literal(value)
                if lit is not None:
                    on = set(applies) if lit else set()
                elif not per_suite:
                    problems.append((f"({kind})", f"step \"{label}\" of job {job_name}: input {key} "
                                     f"is {value!r}; the {kind} job's inputs are true or false"))
                    continue
                elif SUITE_INPUT.match(str(value)):
                    on = set(re.findall(SUITE_CLAUSE, str(value)))
                    for stale in sorted(on - set(runs)):
                        problems.append((stale, f"setup-suites input {key} names a suite job "
                                         f"{job_name} doesn't run" if stale in suites else
                                         f"setup-suites input {key} names a suite no workflow "
                                         "runs on the macOS floor"))
                    on &= applies
                else:
                    problems.append(("(any)", f"step \"{label}\": input {key} is {value!r}, not "
                                     "true, false or ${{ matrix.suite == '<suite>' clauses joined "
                                     "by || }}"))
                    continue
                for s in on:
                    have[s][0].update(INPUT_TOOLS[key])
            continue
        tool = tool_of(step)
        for s in applies:
            if tool:
                have[s][0].add(tool)
            else:
                have[s][1].append(norm(step))
    return have, checkout


def compare_floor_step(suite, job_name, job, floor_at, net_checkout):
    own = suites[suite]
    net_floor = job["steps"][floor_at]
    net_env = env_of(net, job, net_floor)
    # own["env"] already leaves out SPLIT_VARS.
    for key, value in sorted(own["env"].items()):
        if net_env.get(key) != value:
            problems.append((suite, f"{own['where']} sets env {key}={value!r}; "
                             f"{NET} job {job_name} does not"))
    if own["floor"] != floor_extras(net_floor):
        problems.append((suite, f"the floor step in {own['where']} sets "
                         f"{json.dumps(own['floor'])}; {NET} job {job_name}'s sets "
                         f"{json.dumps(floor_extras(net_floor))}"))
    if own["checkout"] != net_checkout:
        problems.append((suite, f"the checkout in {own['where']} has "
                         f"{json.dumps(own['checkout'])}; {NET} job {job_name}'s has "
                         f"{json.dumps(net_checkout)} (ref and fetch-depth aside)"))


if alone and not matrix_jobs:
    for suite in alone:
        problems.append((suite, f"runs in no job of {NET}: it isn't folded, and no job's matrix "
                         "runs a suite per job"))
if folded and not folded_jobs:
    for suite in folded:
        problems.append((suite, f"runs in no job of {NET}: FLOOR_FOLDED_SUITES folds it, and "
                         f"{NET} has no folded job"))

for job_name, job, floor_at in matrix_jobs:
    have, net_checkout = job_setup(job_name, job, floor_at, alone, per_suite=True)
    for suite in alone:
        need_yq(suite, NET, job_name, job, floor_at)
        own = suites[suite]
        if own.get("net"):
            continue
        if have[suite] != (own["tools"], own["steps"]):
            problems.append((suite, f"setup differs from {own['where']}\n"
                             f"      own:         {show(own['tools'], own['steps'])}\n"
                             f"      macos-floor: {show(*have[suite])}\n"
                             f"      fix: give '{suite}' the same setup-suites inputs and the same "
                             f"other steps, in the same order, in {NET} job {job_name}; names and "
                             "conditions aren't compared"))
        compare_floor_step(suite, job_name, job, floor_at, net_checkout)

for job_name, job, floor_at in folded_jobs:
    have, net_checkout = job_setup(job_name, job, floor_at, folded or ["(none)"], per_suite=False)
    tools, steps = have[(folded or ["(none)"])[0]]
    need = set()
    for suite in folded:
        own = suites[suite]
        if own.get("net"):
            problems.append((suite, f"is {NET}'s own suite, with no job of its own for the folded "
                             "job to take its setup from; run it in the floor matrix"))
            continue
        need |= own["tools"]
        if own["steps"]:
            problems.append((suite, f"is folded, but {own['where']} has setup steps setup-suites "
                             f"has no input for: {json.dumps(own['steps'])}; the folded job would "
                             "give them to every suite, so run it in a job of its own"))
    if folded and (tools != need or steps):
        problems.append(("(folded)", f"{NET} job {job_name}'s setup differs from its suites' own\n"
                         f"      own (all folded suites): {show(need, [])}\n"
                         f"      macos-floor:             {show(tools, steps)}\n"
                         "      fix: give the folded job's setup-suites step exactly the tools its "
                         "suites' own jobs install, and no other step"))
    for suite in folded:
        need_yq(suite, NET, job_name, job, floor_at)
        if not suites[suite].get("net"):
            compare_floor_step(suite, job_name, job, floor_at, net_checkout)

for suite in sorted(set(slice_jobs) - set(sliced)):
    where = ", ".join(job_name for job_name, _, _ in slice_jobs[suite])
    problems.append((suite, f"runs in slices in {NET} job {where}, but isn't a floor suite "
                     "FLOOR_SLICED_SUITES names"))
for suite in sliced:
    jobs = slice_jobs.get(suite, [])
    if len(jobs) != 1:
        problems.append((suite, f"is in FLOOR_SLICED_SUITES, but {len(jobs)} jobs of {NET} with a "
                         "slice matrix run it; exactly one must"))
        continue
    job_name, job, floor_at = jobs[0]
    if "if" in job["steps"][floor_at]:
        problems.append((suite, f"the floor step of {NET} job {job_name} has a condition, so a "
                         "slice could pass having run nothing"))
    slice_value = str((job.get("env") or {}).get("SUITE_SLICE") or "")
    want_name = f"macOS floor: {suite} ({slice_value})"
    if not re.fullmatch(r"\$\{\{ matrix\.slice \}\}/[0-9]+", slice_value):
        problems.append((suite, f"{NET} job {job_name} sets SUITE_SLICE to {slice_value!r}, not "
                         "${{ matrix.slice }}/<n>, so it doesn't run the suite in slices"))
    elif job.get("name") != want_name:
        problems.append((suite, f"{NET} job {job_name} is named {job.get('name')!r}, not "
                         f"{want_name!r}, the name scripts/macos-floor-verdict.sh reads"))
    have, net_checkout = job_setup(job_name, job, floor_at, [suite], per_suite=False, kind="sliced")
    need_yq(suite, NET, job_name, job, floor_at)
    own = suites[suite]
    if own.get("net"):
        continue
    if have[suite] != (own["tools"], own["steps"]):
        problems.append((suite, f"setup differs from {own['where']}\n"
                         f"      own:         {show(own['tools'], own['steps'])}\n"
                         f"      macos-floor: {show(*have[suite])}\n"
                         f"      fix: give {NET} job {job_name} the same tools and steps"))
    compare_floor_step(suite, job_name, job, floor_at, net_checkout)

for suite in FLOOR_ONLY_SUITES:
    if suite not in suites:
        problems.append((suite, "is recorded as floor-only on macOS, but no workflow's macOS "
                         f"job runs it on the floor any more, so {NET}'s matrix (--suites) "
                         "lost it and nothing runs it on macOS; keep its own job's macOS "
                         "steps, in the floor-only shape"))
        continue
    for where, ok in suite_jobs.get(suite, ()):
        if not ok:
            problems.append((suite, f"is recorded as floor-only on macOS, but {where} can "
                             "start its macOS leg on a pull request or a push; give the job\n"
                             f"      os: {FLOOR_ONLY_MATRIX}\n"
                             "    or, for a job on macOS alone,\n"
                             f"      if: {FLOOR_ONLY_IF}"))

for suite, why in problems:
    print(f"{NET}: suite {suite}: {why}")
if problems:
    sys.exit(1)
print(f"check-macos-floor-setup: {NET} gives all {len(suites)} floor suites their own setup, "
      f"{len(alone)} in a job each and {len(folded)} in the folded job"
      + (f"; in slices: {', '.join(sliced)}" if sliced else "")
      + (f"; left out, each run by its own job: {', '.join(sorted(left_out))}" if left_out else ""))
PY
