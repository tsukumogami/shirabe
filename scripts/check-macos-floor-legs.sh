#!/usr/bin/env bash
# check-macos-floor-legs.sh -- fail a workflow whose macOS leg runs a shell
# suite anywhere but on the bash 3.2 floor.
#
# The macOS legs of the script-check workflows exist to prove the bash 3.2
# floor, and on GitHub's macOS runners only /bin/bash is 3.2: plain `bash`, and
# a script run by path through `#!/usr/bin/env bash`, both resolve to Homebrew's
# bash 5. Legs written that way passed while a suite was broken on 3.2
# (shirabe#416). Calling /bin/bash on a harness is not enough either: a nested
# `bash` inside it still finds bash 5.
#
# The one way onto the floor is scripts/check-bash-floor.sh --backend system
# <suite>. It refuses a /bin/bash that is not 3.2, logs the version it ran on,
# and puts a shim first on PATH so every nested `bash` is 3.2 too. So, for every
# job that can run on macOS (its runs-on or its matrix names macOS, unless its
# runs-on is one literal ubuntu-* label):
#
# A floor script is any script in one of the runner's suites (read with its
# --suites and --scripts queries) or any `*_test.sh`. Then:
#
#   - a step that can run on macOS -- any step whose `if` does not limit it to
#     Linux -- fails the check when a line that is not a floor call names a
#     floor script, however it is invoked (by path, `bash`, `/bin/bash`, or
#     behind `sudo`, `timeout`, `bash -x` or `if`), and when it runs any other
#     script with `bash` or `/bin/bash`;
#   - a job that runs a floor script must run check-bash-floor.sh --backend
#     system in a step that can run on macOS. A floor step limited to Linux by
#     mistake leaves the macOS leg proving nothing while it reports green, and
#     this is what catches it;
#   - every floor script a job's Linux-only steps run must be in a suite its
#     floor step names. The Linux steps and the registry each list the
#     scripts, and without this a script added to a Linux step would silently
#     never reach the macOS floor. A script in no suite that is not a
#     `*_test.sh` (assert-koto-floor.sh, say) is not a floor script and is
#     outside this rule;
#   - a workflow with such a job carries, at the workflow level, the
#     concurrency block every macOS suite workflow has had since shirabe#941
#     (group `${{ github.workflow }}-${{ github.event.pull_request.number ||
#     github.run_id }}`, cancel-in-progress `${{ github.event_name ==
#     'pull_request' }}`), so a newer push to a pull request cancels the run
#     it supersedes instead of queueing behind it. The fallback is the run
#     ID, not the commit: a push run and a scheduled or dispatched run on one
#     commit must not share a group. scripts/check-ci-layout.sh requires the
#     same block of every pull-request workflow. A workflow with a
#     workflow_call trigger writes its own `name:` in place of
#     `${{ github.workflow }}`, which a called workflow reads as its
#     caller's; check-ci-layout.sh requires that form of it;
#   - when that workflow runs on pull_request, a job starts a macOS leg for a
#     ready pull request only in one of the shapes below, and never for a
#     draft. A ready pull request runs the macOS legs its changed paths would
#     reach on a push to main, as long as each finishes within the pull
#     request's Linux wall time; a leg that runs longer is sliced, or stays
#     after merge, on the push to main and in macos-floor.yml, which runs
#     every floor suite but those of the lists in NOT_DAILY in
#     check-macos-floor-setup.sh, daily and on the commit a release is cut
#     from. A job
#     with a Linux leg takes its runner from a matrix whose `os` matches one
#     of four expressions below exactly:
#       - READY_PR_MATRIX drops macOS on a draft pull request and keeps it on
#         a ready one and on any other event, a push to main among them. This
#         is the rule. The pull_request trigger must then list the types in
#         PR_TYPES, so ready_for_review starts the run that adds the macOS
#         legs a draft skipped;
#       - PUSH_ONLY_MATRIX drops macOS on every pull_request run, draft or
#         ready, and keeps it on any other event: a leg that doesn't fit its
#         pull request's Linux time and isn't sliced. No pull request run has
#         a macOS leg to restart, so the trigger's types are not checked for
#         it;
#       - FLOOR_ONLY_MATRIX drops macOS on every pull_request and push run,
#         so the suite's macOS read is macos-floor.yml's alone, which copies
#         the job's macOS steps. The types are not checked for it either.
#         check-macos-floor-setup.sh records which suites take this shape;
#       - SKILL_GATE_MATRIX is a narrower form of the rule, allowed only in
#         check-skill-gate.yml, on its skill-gate-suites and skill-gate-checks
#         jobs (its skill-gate job takes the same line, but runs on Linux),
#         and only when they need that workflow's skill-changes job and its
#         `macos` output is set from one of its steps
#         (${{ steps.<id>.outputs.macos }}, a step with that id): it keeps
#         macOS on a pull request when skill-changes says the pull request
#         is ready and changes skills/**, since the skill-gate slice is the
#         gate a skill change has to pass. The pull_request trigger must then
#         list the types in PR_TYPES, so ready_for_review starts the run that
#         adds the macOS legs a draft skipped.
#     A job that runs on macOS alone, its suites' Linux run being the skill
#     gate's or a suite list's, has no Linux leg for a matrix to keep. It
#     takes `runs-on: macos-latest`, no `os` in its matrix, and a job-level
#     condition: READY_PR_IF, which skips it on a draft pull request (and
#     needs PR_TYPES as READY_PR_MATRIX does), PUSH_ONLY_IF, which skips it on
#     every pull request run, or FLOOR_ONLY_IF, which skips it on every pull
#     request and push run. Any other condition, or none, fails as a fixed
#     macOS runner always has. These are the one copies of the seven
#     expressions.
#   - a job whose whole condition is PROOF_IF runs only when a person
#     dispatches the workflow and asks for an injected download failure, so
#     no pull request starts it and its runner is not read. It is how
#     build-and-test.yml calls the other workflows to prove their downloads
#     retry.
#
# A job counts for the concurrency rule when it runs a floor script, or when
# a step that can run on macOS makes a floor call that names its suite, so a
# job left with its floor call alone is still held to the concurrency block.
# A floor call whose suite is named at run time (macos-floor.yml's, which no
# pull request starts) does not make it one.
#
# The pull request rule holds every job of a workflow that runs on
# pull_request or pull_request_target, whether or not it runs a floor script:
# a job in none of the shapes above whose runner can be macOS fails. The
# runner is read from a literal runs-on or label list; from
# ${{ matrix.<key> }}, as every value the matrix and its include entries give
# <key>; and, for a reusable workflow in this repository, from each of the
# called workflow's jobs, with an input-driven runner taking what the caller
# passes or the input's default. A reusable workflow in another repository
# can't be read here, so it passes only when LINUX_ONLY_CALLS lists its whole
# uses string. A call whose with: names macOS can run on it. A runner reads as
# off macOS only when a label pins another OS (ubuntu-*, windows-*, linux), so
# [self-hosted, arm64] fails. Any other expression, a strategy or matrix given
# as one, and any runner that can't be read, fails: an unread runner is not
# known to stay off macOS. A matrix shape, and the exception, hold only when
# no include entry sets os, since such an entry adds a combination of its
# own. Every shape tests the event against 'pull_request', so in a workflow
# that runs on pull_request_target none holds and every job's runner is read.
#
# A floor list with a `-shared` partner (work-on and work-on-shared) splits
# its suites by who runs them on a pull request: the skill gate's macOS legs
# run the first list's, and the partner's own job runs the rest. The gate
# runs skills/<skill>/scripts/<name>_test.sh and nothing else, so any other
# script on the first list of such a pair fails: no pull request would run it
# on macOS.
#
# Not suite runs, so not checked: `bash -c`, and an installer piped into
# `| bash`.
#
# Usage: scripts/check-macos-floor-legs.sh [<workflow.yml>...]
#        (default: every workflow under .github/workflows/)
#
# Environment:
#   CHECK_MACOS_FLOOR_RUNNER   a stand-in for scripts/check-bash-floor.sh that
#                              answers --suites and --scripts (the tests)
#
# Requires mikefarah yq v4 (to read the YAML) and python3.
#
# Exit codes:
#   0 -- no violations
#   1 -- one or more violations, each printed as file, job, step and command
#   2 -- a workflow could not be read, or a prerequisite is missing

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

command -v yq >/dev/null 2>&1 || { echo "check-macos-floor-legs: yq (mikefarah v4) is required" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "check-macos-floor-legs: python3 is required" >&2; exit 2; }

if [ $# -eq 0 ]; then
    set -- "$REPO_ROOT"/.github/workflows/*.yml "$REPO_ROOT"/.github/workflows/*.yaml
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-legs.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# The registry, one "<suite><TAB><script>" line per script, from the runner's
# machine-readable queries rather than its human-facing --list.
RUNNER="${CHECK_MACOS_FLOOR_RUNNER:-$SCRIPT_DIR/check-bash-floor.sh}"
if ! suites=$("$RUNNER" --suites 2>&1); then
    echo "check-macos-floor-legs: could not read the floor suites: $suites" >&2
    exit 2
fi
: >"$T/registry.tsv"
for suite in $suites; do
    if ! scripts=$("$RUNNER" --scripts "$suite" 2>&1); then
        echo "check-macos-floor-legs: could not read suite $suite: $scripts" >&2
        exit 2
    fi
    for script in $scripts; do
        printf '%s\t%s\n' "$suite" "$script" >>"$T/registry.tsv"
    done
    # A suite with no scripts still exists, so a floor call naming it is known.
    [ -n "$scripts" ] || printf '%s\t\n' "$suite" >>"$T/registry.tsv"
done

status=0
# The lists with a -shared partner (see the header).
for suite in $suites; do
    case "$suite" in *-shared) skill=${suite%-shared} ;; *) continue ;; esac
    stray=$(awk -F'\t' -v s="$skill" '
        $1 == s && $2 != "" && $2 !~ ("^skills/" s "/scripts/[^/]+_test[.]sh$") { print $2 }
    ' "$T/registry.tsv")
    for script in $stray; do
        echo "scripts/bash-floor/$skill.list: $script: the skill gate runs only skills/$skill/scripts/*_test.sh, so no pull request runs this on macOS; move it to scripts/bash-floor/$suite.list"
        status=1
    done
done
for wf in "$@"; do
    # The default glob leaves a literal pattern when nothing matches it; a
    # file named on the command line that is not there is an error.
    case "$wf" in
        *'/*.yml'|*'/*.yaml') continue ;;
    esac
    if [ ! -f "$wf" ]; then
        echo "check-macos-floor-legs: no such workflow: $wf" >&2
        status=2
        continue
    fi
    if ! yq -o=json '.' "$wf" >"$T/wf.json" 2>"$T/yq.err"; then
        echo "check-macos-floor-legs: could not read $wf: $(cat "$T/yq.err")" >&2
        status=2
        continue
    fi
    rc=0
    python3 - "${wf#"$REPO_ROOT"/}" "$T/wf.json" "$T/registry.tsv" "$wf" <<'PY' || rc=$?
import json, os, re, subprocess, sys

label, path, registry_path, wf_path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
with open(path) as fh:
    wf = json.load(fh) or {}

registry = {}
with open(registry_path) as fh:
    for line in fh:
        suite, _, script = line.rstrip("\n").partition("\t")
        registry.setdefault(suite, set())
        if script:
            registry[suite].add(script)
REGISTERED = set().union(*registry.values()) if registry else set()

SCRIPT_TOKEN = re.compile(r"(?<![\w/.-])(?:\./)?([\w/.-]+\.sh)\b")


def floor_scripts_in(line):
    """The floor scripts a line names: registered in a suite, or a *_test.sh."""
    found = []
    for m in SCRIPT_TOKEN.finditer(line):
        script = m.group(1)
        if script in REGISTERED or script.endswith("_test.sh"):
            found.append(script)
    return found

# A command position: the start of a line, or after &&, ||, ;, a subshell or
# group opener, or a then/do/else. A single | is deliberately absent, so an
# installer piped into `| bash` is not read as a suite run. Leading variable
# assignments (and `env` with them) are allowed before the command.
POS = r"(?:^|&&|\|\||;|\(|\{|\bthen\b|\bdo\b|\belse\b)\s*(?:env\s+)?(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
# `bash -c '...'` is not a script run; any other flag still runs one (bash -e
# x.sh), so only -c is exempt.
PLAIN_BASH = re.compile(POS + r"bash\s+(?!-c\b)((?:-\S+\s+)*[^-\s]\S*)")
SYSTEM_BASH = re.compile(POS + r"/bin/bash\s+(?!-c\b)((?:-\S+\s+)*[^-\s]\S*)")
FLOOR = re.compile(POS + r"(?:\./)?scripts/check-bash-floor\.sh\b(.*)")
FLOOR_SYSTEM = re.compile(r"--backend(?:\s+|=)system\b")
SEPARATOR = re.compile(r"(&&|\|\||;|\||#)")

# check-macos-floor-setup.sh copies LINUX_ONLY and the floor-call reading;
# a change here belongs there too.
# A condition limits a step to Linux only in these simple forms. Anything
# compound or negated is read as able to run on macOS: a false alarm on an odd
# condition is cheap, a missed macOS step is the defect this check exists for.
LINUX_ONLY = re.compile(
    r"^\s*(?:\$\{\{\s*)?(?:"
    r"runner\.os\s*==\s*['\"]Linux['\"]"
    r"|runner\.os\s*!=\s*['\"]macOS['\"]"
    r"|matrix\.os\s*==\s*['\"]ubuntu[\w.-]*['\"]"
    r"|startsWith\(\s*matrix\.os\s*,\s*['\"]ubuntu['\"]\s*\)"
    r")(?:\s*\}\})?\s*$")

BASH5 = ("on a macOS runner that is Homebrew's bash 5; reach the floor with "
         "scripts/check-bash-floor.sh --backend system <suite>")


def can_run_on_macos(step):
    cond = str(step.get("if") or "")
    return not (cond and LINUX_ONLY.match(cond))


def logical_lines(script):
    joined = re.sub(r"\\\n", " ", script)
    for line in joined.splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            yield line


# The workflow-level block shirabe#941 gave every workflow that runs a suite
# on macOS: a newer push to a pull request cancels the superseded run, so it
# doesn't hold a place in the macOS queue. A workflow added without it would
# queue every superseded run behind the new one again.
CONCURRENCY = {
    "group": "${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}",
    "cancel-in-progress": "${{ github.event_name == 'pull_request' }}",
}


def concurrency_for(wf):
    """The block this workflow must carry: CONCURRENCY, or for one with a
    workflow_call trigger the same block with its own name written out,
    since a called workflow reads github.workflow as its caller's."""
    if not triggers(wf, "workflow_call") or not wf.get("name"):
        return CONCURRENCY
    return dict(CONCURRENCY, group=CONCURRENCY["group"].replace(
        "${{ github.workflow }}", str(wf["name"]), 1))

# A job that runs only when a person dispatches the workflow and asks for an
# injected download failure: no pull request starts it.
PROOF_IF = "github.event_name == 'workflow_dispatch' && inputs.inject-download-failure"

# The rule: a suite's macOS leg runs on a ready pull request, on the push to
# main and in macos-floor.yml (unless its list is in NOT_DAILY in
# check-macos-floor-setup.sh), and on no draft. A newer push to the pull
# request cancels the run through CONCURRENCY above.
READY_PR_MATRIX = (
    "${{ fromJSON(github.event_name == 'pull_request' && github.event.pull_request.draft"
    " && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}")
# A leg that doesn't fit its pull request's Linux wall time and isn't sliced:
# it runs on the push to main and in macos-floor.yml, daily and before a
# release, and on no pull request.
PUSH_ONLY_MATRIX = (
    "${{ fromJSON(github.event_name == 'pull_request'"
    " && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}")
# A suite whose macOS run is macos-floor.yml's alone, daily and on the commit
# a release is cut from: no pull request and no push to main starts its macOS
# leg. The job keeps its macOS steps as the source macos-floor.yml copies.
# scripts/check-macos-floor-setup.sh records which suites take this shape and
# holds a copy of it and of FLOOR_ONLY_IF; a change belongs in both files.
FLOOR_ONLY_MATRIX = (
    "${{ fromJSON((github.event_name == 'pull_request' || github.event_name == 'push')"
    " && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}")
# The exception: check-skill-gate.yml's two parts keep their macOS legs
# on a ready pull request that changes skills/**, which the workflow's
# skill-changes job reports as its `macos` output. Those two jobs, the suites
# and the checks beside them, are the only ones it covers, and the output has
# to come from one of skill-changes' own steps: a literal there would turn the
# macOS leg on for every pull request.
SKILL_GATE_WORKFLOW = "check-skill-gate.yml"
SKILL_GATE_JOBS = ("skill-gate-suites", "skill-gate-checks")
SKILL_CHANGES_JOB = "skill-changes"
STEP_MACOS_OUTPUT = re.compile(r"^\$\{\{\s*steps\.([A-Za-z0-9_-]+)\.outputs\.macos\s*\}\}$")
SKILL_GATE_MATRIX = (
    "${{ fromJSON(github.event_name == 'pull_request'"
    " && needs.skill-changes.outputs.macos != 'true'"
    " && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}")
# A job that runs on macOS alone, its Linux work done elsewhere (the skill
# gate, a suite list), has no Linux leg for a matrix to keep: its runner is
# macos-latest, its matrix names no `os`, and a job-level condition does what
# the matrices above do. READY_PR_IF skips it on a draft pull request,
# PUSH_ONLY_IF on every pull request run, FLOOR_ONLY_IF on every pull request
# and push run. The condition is the same for every slice of a sliced job, so
# it skips all of them or none. scripts/check-suite-slices.sh holds a copy of
# READY_PR_IF and PUSH_ONLY_IF, to let a sliced macOS-only job carry them, and
# scripts/check-macos-floor-setup.sh another, for the jobs of the NOT_DAILY
# lists; a change to either string belongs in all three files.
READY_PR_IF = "github.event_name != 'pull_request' || github.event.pull_request.draft == false"
PUSH_ONLY_IF = "github.event_name != 'pull_request'"
FLOOR_ONLY_IF = "github.event_name != 'pull_request' && github.event_name != 'push'"
MACOS_ONLY_RUNNER = "macos-latest"
# Naming any type replaces GitHub's default three, so they are listed too.
PR_TYPES = ["opened", "synchronize", "reopened", "ready_for_review"]


def macos_only_condition(job):
    """The job-level condition when the job is in the macOS-only shape
    (runs-on macos-latest, no os in its matrix), else None."""
    matrix = matrix_of(job)
    if not isinstance(matrix, (dict, type(None))) or (isinstance(matrix, dict) and "os" in matrix):
        return None
    if job.get("runs-on") != MACOS_ONLY_RUNNER:
        return None
    return job.get("if")


def needs_of(job):
    needs = job.get("needs") or []
    return [needs] if isinstance(needs, str) else list(needs)


def skill_gate_exception(job_name, job):
    """Whether this job may take SKILL_GATE_MATRIX: it is skill-gate-suites
    or skill-gate-checks in check-skill-gate.yml, it needs skill-changes, and that
    job's `macos` output is the output of one of its own steps."""
    changes = (wf.get("jobs") or {}).get(SKILL_CHANGES_JOB)
    if not (os.path.basename(label) == SKILL_GATE_WORKFLOW
            and job_name in SKILL_GATE_JOBS
            and SKILL_CHANGES_JOB in needs_of(job)
            and isinstance(changes, dict)):
        return False
    output = STEP_MACOS_OUTPUT.match(str((changes.get("outputs") or {}).get("macos") or "").strip())
    return bool(output) and any(
        isinstance(step, dict) and step.get("id") == output.group(1)
        for step in changes.get("steps") or [])


# pull_request_target starts a run for a pull request as pull_request does.
PR_EVENTS = ("pull_request", "pull_request_target")


def pull_request_trigger(wf):
    """(runs on a pull request event, its types or None when it names none)."""
    on = wf.get("on")
    if isinstance(on, str):
        return on in PR_EVENTS, None
    if isinstance(on, list):
        return any(event in on for event in PR_EVENTS), None
    if isinstance(on, dict):
        for event in PR_EVENTS:
            if event in on:
                types = (on.get(event) or {}).get("types")
                return True, [types] if isinstance(types, str) else types
    return False, None


def triggers(wf, event):
    """Whether the workflow runs on the event, in any form `on:` takes."""
    on = wf.get("on")
    if isinstance(on, str):
        return on == event
    return isinstance(on, (list, dict)) and event in on


# -- which runners a job can take ---------------------------------------------
# A pull request runs Linux only, so every job of a workflow a pull request
# starts is read for the runners it can take, whether or not it runs a suite.
# A runner this can't read fails: a pull request job that might hold a macOS
# runner is the defect, and an unread one is not known to be safe.


class Unresolved(Exception):
    """The job's runner can't be read here; the message says why."""


# Reusable workflows in another repository, which can't be read from here,
# each matched on its whole uses string, ref included. An entry claims that
# every job in the called workflow runs on Linux.
LINUX_ONLY_CALLS = {
    # Its one job runs on ubuntu-latest (koto's file, read 2026-12-03).
    "tsukumogami/koto/.github/workflows/check-template-freshness.yml@main",
}
LOCAL_CALL = "./.github/workflows/"
WHOLE_EXPR = re.compile(r"^\s*\$\{\{(.*)\}\}\s*$", re.S)
MATRIX_REF = re.compile(r"^\s*matrix\.([A-Za-z0-9_-]+)\s*$")
# A reusable workflow's runner taken from one of its inputs, in the shapes
# this repository's reusable workflows use: the input alone, or the input
# read as a JSON label list when it starts with `[`.
INPUT_RUNNER = re.compile(
    r"^\s*(?:inputs\.(?P<a>[A-Za-z0-9_-]+)"
    r"|startsWith\(\s*inputs\.(?P<b>[A-Za-z0-9_-]+)\s*,\s*'\['\s*\)"
    r"\s*&&\s*fromJSON\(\s*inputs\.(?P=b)\s*\)\s*\|\|\s*inputs\.(?P=b))\s*$")


def names_macos(value):
    return "macos" in json.dumps(value).lower()


# A runner reads as off macOS only when one of its labels pins another OS. A
# label list with none ([self-hosted, arm64]) can land on a macOS runner.
PINS_OTHER_OS = re.compile(r"^(?:ubuntu-.*|windows-.*|linux)$", re.I)
# The whole runs-on of a job that is left out although its matrix names macOS.
UBUNTU_LABEL = re.compile(r"^ubuntu-[A-Za-z0-9._-]+\Z")


def runner_of(value, where):
    """One runner: the labels a runs-on value or a matrix value names, all of
    which the runner must carry. An expression that names macOS can take it;
    any other is unread."""
    if isinstance(value, dict) and "labels" in value:
        return runner_of(value["labels"], where)
    if isinstance(value, dict):
        raise Unresolved(f"{where} names a runner group with no labels")
    labels = value if isinstance(value, list) else [value]
    if not labels or value is None:
        raise Unresolved(f"{where} names no runner")
    for item in labels:
        if not isinstance(item, (str, int, float)):
            raise Unresolved(f"{where} has the label {json.dumps(item)}")
        if "${{" in str(item) and not names_macos(item):
            raise Unresolved(f"{where} is the expression {item}")
    return [str(item) for item in labels]


def matrix_of(job):
    """The job's matrix: a dict, None, or the expression that gives it."""
    strategy = job.get("strategy")
    if strategy is None:
        return None
    if not isinstance(strategy, dict):
        return strategy
    return strategy.get("matrix")


def include_sets_os(matrix):
    """Whether the matrix's include can add an os value of its own: an entry
    that sets os makes a new combination, macOS included."""
    include = matrix.get("include") if isinstance(matrix, dict) else None
    if include is None:
        return False
    if not isinstance(include, list):
        return True
    return any(not isinstance(entry, dict) or "os" in entry for entry in include)


def matrix_values(job, key):
    """Every value matrix.<key> can take, the include entries' among them."""
    matrix = matrix_of(job)
    if not isinstance(matrix, dict):
        raise Unresolved(f"its matrix or strategy is the expression {json.dumps(matrix)}")
    values = []
    base = matrix.get(key)
    if base is not None:
        values.extend(base if isinstance(base, list) else [base])
    include = matrix.get("include") or []
    if not isinstance(include, list):
        raise Unresolved(f"its matrix include is the expression {include}")
    for entry in include:
        if not isinstance(entry, dict):
            raise Unresolved(f"its matrix include has the entry {entry}")
        if key in entry:
            values.append(entry[key])
    if not values:
        raise Unresolved(f"matrix.{key} has no values")
    return values


def input_value(name, call):
    """A reusable workflow input's value: what the caller passes, else its
    default."""
    passed, declared = call
    if name in passed:
        value = passed[name]
    else:
        spec = declared.get(name)
        if not isinstance(spec, dict) or "default" not in spec:
            raise Unresolved(f"input {name} has no value and no default")
        value = spec["default"]
    if isinstance(value, str) and value.strip().startswith("["):
        try:
            value = json.loads(value)
        except ValueError:
            raise Unresolved(f"input {name} is {value}, which is not a JSON list")
    return value


def called_runners(job, caller_path, depth):
    """The runners a reusable workflow call can take."""
    uses = str(job.get("uses"))
    passed = job.get("with") or {}
    if names_macos(passed):
        return [["macos, named in with:"]]
    if uses in LINUX_ONLY_CALLS:
        return [["ubuntu-latest"]]
    if not uses.startswith(LOCAL_CALL) or "@" in uses:
        raise Unresolved(
            f"it calls {uses}, a workflow outside this repository that is not in "
            "LINUX_ONLY_CALLS in scripts/check-macos-floor-legs.sh; if every job in it "
            "runs on Linux, add the uses string, ref included, to that list")
    if depth >= 4:
        raise Unresolved(f"it calls {uses} through too many reusable workflows to read")
    # A local call names its file from the repository root, and every
    # workflow sits in the same directory, so the callee is beside its caller.
    callee_path = os.path.join(os.path.dirname(caller_path), uses[len(LOCAL_CALL):])
    read = subprocess.run(["yq", "-o=json", ".", callee_path], capture_output=True, text=True)
    if read.returncode != 0:
        raise Unresolved(f"it calls {uses}, which could not be read")
    callee = json.loads(read.stdout or "null") or {}
    on = callee.get("on")
    declared = (on.get("workflow_call") or {}).get("inputs") if isinstance(on, dict) else None
    call = (passed, declared or {})
    runners = []
    for callee_job in (callee.get("jobs") or {}).values():
        if isinstance(callee_job, dict):
            runners.extend(job_runners(callee_job, callee_path, call, depth + 1))
    return runners


def job_runners(job, job_path, call=None, depth=0):
    """Every runner the job can take, each a list of labels; Unresolved when
    it can't be read."""
    if "uses" in job:
        return called_runners(job, job_path, depth)
    runs_on = job.get("runs-on")
    whole = WHOLE_EXPR.match(runs_on) if isinstance(runs_on, str) else None
    if whole:
        inner = whole.group(1)
        from_matrix = MATRIX_REF.match(inner)
        if from_matrix:
            key = from_matrix.group(1)
            return [runner_of(value, f"matrix.{key}") for value in matrix_values(job, key)]
        from_input = INPUT_RUNNER.match(inner)
        if from_input and call is not None:
            name = from_input.group("a") or from_input.group("b")
            return [runner_of(input_value(name, call), f"input {name}")]
    return [runner_of(runs_on, "runs-on")]


def can_take_macos(job, job_path):
    """Whether one of the job's runners can be macOS; Unresolved when a
    runner can't be read or pins no OS."""
    runners = job_runners(job, job_path)
    if any("macos" in label.lower() for runner in runners for label in runner):
        return True
    for runner in runners:
        if not any(PINS_OTHER_OS.match(label) for label in runner):
            raise Unresolved(
                f"its runner [{', '.join(runner)}] pins no OS (ubuntu-*, windows-* or "
                "linux), so it can land on a macOS runner")
    return False

violations = []
suite_jobs = []  # the macOS jobs that run floor scripts
for job_name, job in (wf.get("jobs") or {}).items():
    if not isinstance(job, dict):
        continue
    where = json.dumps([job.get("runs-on"), matrix_of(job)]).lower()
    if "macos" not in where:
        continue
    # check-skill-gate.yml's skill-gate names macOS in its matrix only to
    # report under both platforms' names, and can't start there. Only a runner
    # written as one ubuntu-* label counts as that: a list, a group or an
    # expression is checked, even one that comes out as Linux.
    if isinstance(job.get("runs-on"), str) and UBUNTU_LABEL.match(job["runs-on"]):
        continue
    runs_suites = False
    # The suites its floor calls name, in steps that can run on macOS. A job
    # with one runs a suite there even when no line names a floor script.
    floor_suites = set()
    linux_suites = []  # (step name, floor script) run by Linux-only steps
    for index, step in enumerate(job.get("steps") or []):
        if not isinstance(step, dict) or not step.get("run"):
            continue
        run = str(step["run"])
        name = step.get("name") or f"step {index + 1}"
        lines = list(logical_lines(run))
        if any(floor_scripts_in(line) for line in lines):
            runs_suites = True
        if not can_run_on_macos(step):
            for line in lines:
                for script in floor_scripts_in(line):
                    linux_suites.append((name, script))
            continue
        for line in lines:
            floor = FLOOR.search(line)
            if floor:
                # The floor call's own arguments end at the first separator;
                # whatever follows on the line is checked like any other command.
                # A comment ends the command; any other separator starts one.
                parts = SEPARATOR.split(floor.group(1), maxsplit=1)
                args = parts[0]
                rest = parts[2].strip() if len(parts) > 2 and parts[1] != "#" else ""
                # A floor step allowed to fail proves nothing when it does.
                if FLOOR_SYSTEM.search(args) and not step.get("continue-on-error"):
                    # A suite named at run time ("$SUITE", ${{ matrix.suite }})
                    # can't be read here. check-macos-floor-setup.sh allows it
                    # only in macos-floor.yml, and checks that one's suites.
                    for a in re.sub(r"\$\{\{.*?\}\}", "$", args).split():
                        if a.startswith("-") or a == "system" or "$" in a:
                            continue
                        if a == "all":
                            floor_suites.update(s for s in registry if s != "all")
                        else:
                            floor_suites.add(a)
                if not rest:
                    continue
                line = rest
            reported = set()
            for m in PLAIN_BASH.finditer(line):
                reported.add(m.group(1).split()[-1].removeprefix("./"))
                violations.append((job_name, name, f"bash {m.group(1)}",
                    "plain bash " + BASH5))
            for m in SYSTEM_BASH.finditer(line):
                reported.add(m.group(1).split()[-1].removeprefix("./"))
                violations.append((job_name, name, f"/bin/bash {m.group(1)}",
                    "/bin/bash puts only this script on 3.2; a nested bash inside it is "
                    "still Homebrew's bash 5 on a macOS runner; reach the floor with "
                    "scripts/check-bash-floor.sh --backend system <suite>"))
            # Keyed on what the script is, not how it was invoked: a floor
            # script run by path, or behind sudo, timeout or `if`, is caught.
            for script in floor_scripts_in(line):
                if script not in reported:
                    violations.append((job_name, name, script,
                        "a floor script run outside the floor runner gets whatever bash "
                        "runs it, and " + BASH5))
    if runs_suites or floor_suites:
        suite_jobs.append(job_name)
    if runs_suites and not floor_suites:
        violations.append((job_name, "(whole job)", "no floor step",
            "the job runs shell suites and has a macOS leg, but no step that can run "
            "on macOS runs scripts/check-bash-floor.sh --backend system <suite> "
            "(a floor step with continue-on-error does not count)"))
        continue
    for suite in sorted(floor_suites):
        if suite not in registry:
            violations.append((job_name, "(whole job)", f"floor suite {suite}",
                "check-bash-floor.sh --suites has no such suite"))
    covered = set()
    for suite in floor_suites:
        covered |= registry.get(suite, set())
    for name, script in linux_suites:
        if script not in covered:
            violations.append((job_name, name, script,
                "runs on Linux in this job but is in none of its floor suites ("
                + ", ".join(sorted(floor_suites)) + "), so the macOS leg never runs it "
                "on 3.2; add it to the suite's list, scripts/bash-floor/<suite>.list"))

concurrency_problem = ""
want_concurrency = concurrency_for(wf)
if suite_jobs and wf.get("concurrency") != want_concurrency:
    concurrency_problem = (
        f"{label}: concurrency: the workflow runs shell suites on macOS (job "
        + ", job ".join(suite_jobs) + ") without the workflow-level block\n"
        "    concurrency:\n"
        f"      group: {want_concurrency['group']}\n"
        f"      cancel-in-progress: {want_concurrency['cancel-in-progress']}\n"
        "    so a superseded pull request run keeps its place in the macOS queue")

PR_SHAPES = (
    "take the runner from the matrix (runs-on: ${{ matrix.os }}) with\n"
    f"      os: {READY_PR_MATRIX}\n"
    "    so the macOS leg runs on a ready pull request and never on a draft, or with\n"
    f"      os: {PUSH_ONLY_MATRIX}\n"
    "    so it runs on the push to main and in macos-floor.yml, and "
    "never on a pull request, or with\n"
    f"      os: {FLOOR_ONLY_MATRIX}\n"
    "    so only macos-floor.yml runs it; or, for a job that runs on macOS alone\n"
    f"    (runs-on: {MACOS_ONLY_RUNNER}, no os in its matrix), give the job\n"
    f"      if: {READY_PR_IF}\n"
    "    or\n"
    f"      if: {PUSH_ONLY_IF}\n"
    "    or\n"
    f"      if: {FLOOR_ONLY_IF}\n"
    "    " + SKILL_GATE_WORKFLOW + "'s " + " and ".join(SKILL_GATE_JOBS)
    + " jobs, which need " + SKILL_CHANGES_JOB + " and read its macos output, set from "
    "one of its steps, may also take\n"
    f"      os: {SKILL_GATE_MATRIX}")

draft_problems = []
on_pull_request, pr_types = pull_request_trigger(wf)
if on_pull_request:
    pr_macos_jobs = 0  # jobs with a macOS leg on a ready pull request
    # Every job, not only the ones that run a suite: a draft pull request
    # runs Linux only.
    # Every accepted shape tests github.event_name against 'pull_request', so
    # on a pull_request_target run each one keeps macOS: there, no shape and
    # no exception counts, and every job's runner is read.
    shapes_hold = not triggers(wf, "pull_request_target")
    for job_name, job in (wf.get("jobs") or {}).items():
        if not isinstance(job, dict):
            continue
        if str(job.get("if") or "").strip() == PROOF_IF:
            continue
        matrix = matrix_of(job)
        os_expr = matrix.get("os") if isinstance(matrix, dict) else None
        # An include entry that sets os adds a combination of its own, so a
        # matrix shape holds only with no such entry.
        from_matrix = (job.get("runs-on") == "${{ matrix.os }}"
                       and not include_sets_os(matrix))
        alone = macos_only_condition(job)
        if shapes_hold and ((from_matrix and os_expr == READY_PR_MATRIX)
                            or alone == READY_PR_IF):
            pr_macos_jobs += 1
            continue
        if shapes_hold and from_matrix and os_expr in (PUSH_ONLY_MATRIX, FLOOR_ONLY_MATRIX):
            continue
        if shapes_hold and alone in (PUSH_ONLY_IF, FLOOR_ONLY_IF):
            continue
        if (shapes_hold and from_matrix and os_expr == SKILL_GATE_MATRIX
                and skill_gate_exception(job_name, job)):
            pr_macos_jobs += 1
            continue
        try:
            macos = can_take_macos(job, wf_path)
        except Unresolved as unread:
            draft_problems.append(
                f"{label}: pull request: job {job_name}: can't tell whether its runner can be "
                f"macOS: {unread}. A draft pull request runs Linux only, so give it a runner this "
                "check can read, or " + PR_SHAPES)
            continue
        if macos:
            what = "run shell suites" if job_name in suite_jobs else "run"
            draft_problems.append(
                f"{label}: pull request: job {job_name} can {what} on macOS for a "
                "pull request; " + PR_SHAPES)
    # Only a ready-pull-request shape has a macOS leg for ready_for_review to
    # start; a push-only or floor-only job has none, so its trigger's types
    # are not checked.
    missing = [t for t in PR_TYPES if t not in (pr_types or [])]
    if missing and pr_macos_jobs:
        draft_problems.append(
            f"{label}: pull request: the pull_request trigger lacks {', '.join(missing)}; list\n"
            f"      types: [{', '.join(PR_TYPES)}]\n"
            "    so marking a draft ready runs the macOS legs it skipped")

for job_name, name, command, why in violations:
    print(f"{label}: job {job_name}: step \"{name}\": {command}")
    print(f"    {why}")
if concurrency_problem:
    print(concurrency_problem)
for problem in draft_problems:
    print(problem)
sys.exit(1 if violations or concurrency_problem or draft_problems else 0)
PY
    if [ "$rc" -eq 1 ] && [ "$status" -eq 0 ]; then
        status=1
    elif [ "$rc" -ne 0 ] && [ "$rc" -ne 1 ]; then
        status=2
    fi
done

if [ "$status" -eq 0 ]; then
    echo "check-macos-floor-legs: every macOS leg runs its suites on the bash 3.2 floor"
fi
exit "$status"
