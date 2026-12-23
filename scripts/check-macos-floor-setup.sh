#!/usr/bin/env bash
# check-macos-floor-setup.sh -- keep macos-floor.yml's per-suite setup the
# same as each suite's own workflow, check that every floor suite runs in
# exactly one of its jobs, and list the suites it runs.
#
# macos-floor.yml runs every macOS floor suite on main once a day, and on any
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
# macos-floor.yml has two jobs whose floor call names its suites at run time:
# `floor`, whose matrix runs a suite per job, and the folded job, with no
# matrix, which runs the suites FLOOR_FOLDED_SUITES (its workflow env) names
# in one floor call. Every floor suite runs in exactly one of them: the folded
# job when the list names it, `floor` otherwise; a suite whose job is missing
# runs in no job and fails the check.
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
# suite's run across its own workflow's jobs (a matrix of slices, or the skill
# gate's suites and checks jobs) while macos-floor.yml runs it whole; and the
# two floor steps must set the same shell, working-directory and timeout.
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
#
# Requires mikefarah yq v4 (to read the YAML) and python3.
#
# Exit codes:
#   0 -- the setups match and every suite runs in one job (or, with --suites
#        or --workflows, the list was printed)
#   1 -- one or more mismatches, each printed with the suite and the steps
#   2 -- a workflow or the setup-suites action could not be read, no floor
#        suite was found, or a prerequisite is missing

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WF_DIR="${CHECK_MACOS_FLOOR_SETUP_DIR:-$REPO_ROOT/.github/workflows}"
ACTION="${CHECK_MACOS_FLOOR_SETUP_ACTION:-$REPO_ROOT/.github/actions/setup-suites/action.yml}"

MODE=check
case "${1:-}" in
    "") ;;
    --suites) MODE=suites ;;
    --workflows) MODE=workflows ;;
    *) echo "usage: check-macos-floor-setup.sh [--suites|--workflows]" >&2; exit 2 ;;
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

python3 - "$MODE" "$T/json" "$T/action.json" "$REPO_ROOT/scripts/bash-floor" <<'PY'
import json, os, re, sys

mode, json_dir, action_file, lists_dir = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
# The safety net: the one workflow that runs every floor suite after merge.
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
# check-macos-floor-legs.sh's FLOOR_ONLY_MATRIX and FLOOR_ONLY_IF; a change to
# either belongs in both files.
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


# The variables that divide one suite's run across its own workflow's jobs
# (see the header); macos-floor.yml runs each suite whole and sets none.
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


def show(tools, steps):
    return f"tools {json.dumps(sorted(tools))}, steps {json.dumps(steps)}"

# -- macos-floor.yml's jobs ----------------------------------------------------

net = workflows.get(NET)
if net is None:
    print(f"check-macos-floor-setup: {NET} is missing, so no suite runs after merge")
    sys.exit(1)

matrix_jobs, folded_jobs = [], []
for job_name, job in (net.get("jobs") or {}).items():
    if not isinstance(job, dict):
        continue
    for i, step in enumerate(job.get("steps") or []):
        if isinstance(step, dict) and "$" in (floor_suites(step) or []):
            matrix = (job.get("strategy") or {}).get("matrix")
            if isinstance(matrix, dict) and "suite" in matrix:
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
alone = sorted(set(suites) - set(folded))


def job_setup(job_name, job, floor_at, runs, per_suite):
    """Which tools and steps of a job's setup apply to each suite it runs."""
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
            problems.append(("(folded)", f"step \"{label}\" of job {job_name} has a condition; "
                             "the folded job's setup applies to every suite it runs"))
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
                    problems.append(("(folded)", f"step \"{label}\" of job {job_name}: input {key} "
                                     f"is {value!r}; the folded job's inputs are true or false"))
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
        if not suites[suite].get("net"):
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
      f"{len(alone)} in a job each and {len(folded)} in the folded job")
PY
