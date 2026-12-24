#!/usr/bin/env bash
# check-macos-suites.sh -- fail when a test suite reaches macOS by no route and
# scripts/ci/macos-exemptions.tsv gives no reason for it (shirabe#914).
#
# A suite runs on macOS only when something names it or picks it up by its
# path, so a new one can stay on Linux with nothing saying so. This walks every
# *_test.sh git knows in the tree, tracked or new and not ignored, and requires
# each to have a route below or a row in the exemption table, never both.
#
# The routes:
#
#   - a floor list, scripts/bash-floor/<suite>.list, that a macOS job runs.
#     scripts/check-macos-floor-setup.sh --all-suites reads which lists those are
#     from the workflows, so a new list with a macOS job needs no edit here. A
#     list that names a suite but that no macOS job runs (its workflow has only
#     a Linux job) is no route, and the failure says so;
#   - the skill gate, which runs each skills/<skill>/scripts/*_test.sh on macOS
#     when a push to main, or a ready pull request, changes that skill. It is a
#     route while a macOS job runs a list naming scripts/skill-gate.sh. It has
#     no daily run: macos-floor.yml's skill-gate job runs only the script cases;
#   - a script case: a skill's evals.json has a `"grader": "script"` case whose
#     `run` starts a script under scripts/cases/, and a line of that script runs
#     `bash` on the suite, by its path from the root. On a one-line `case`
#     arm (`take) ... ;;`) it counts only when some eval case passes that word.
#     Each line is read on its own, not as shell: a command in a heredoc, an
#     uncalled function or a longer arm counts too, and a suite named through a
#     variable doesn't. The skill gate's macOS jobs run the cases, the daily run
#     included.
#
# Not followed: a suite another suite starts, and the suites
# scripts/check-handoff.routes.tsv names, which the skill gate already runs.
#
# Reachable doesn't mean its cases ran: the check says a macOS job starts the
# suite, not what the suite does there. Some suites start on macOS and skip
# themselves whole, scripts/doc-criteria_test.sh for one;
# scripts/ci/declared-skips.tsv lists them, and
# scripts/check-whole-suite-skip.sh holds that table.
#
# The exemption table has one row per suite, two tab-separated fields:
#   <suite>  <reason>
# `suite` is a path from the root. A row fails the check when it is malformed,
# repeated, names a suite that isn't there, or names one that has a route.
#
# Usage: scripts/check-macos-suites.sh [--root <dir>] [--routes]
#   --root <dir>  check the git work tree at <dir> (the tests); its own
#                 scripts/check-macos-floor-setup.sh is the one asked
#   --routes      print each suite and its first route, `<suite><TAB><route>`,
#                 an exempt suite as `exempt` and one with neither as `none`,
#                 and check nothing
#
# Requires git and python3, and mikefarah yq v4 for check-macos-floor-setup.sh.
#
# Exit codes:
#   0 -- every suite has a route or a reason (or --routes printed them)
#   1 -- one or more problems, each printed with the suite and what to do
#   2 -- usage, a missing prerequisite, or a file that couldn't be read
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

# With CDPATH set, cd prints where it went, and ROOT would hold two lines.
unset CDPATH
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 2
MODE=check

usage() {
    echo "usage: check-macos-suites.sh [--root <dir>] [--routes]" >&2
    exit 2
}
while [ $# -gt 0 ]; do
    case "$1" in
        --root)
            [ $# -ge 2 ] || usage
            ROOT=$(cd "$2" 2>/dev/null && pwd) || { echo "check-macos-suites: no such directory: $2" >&2; exit 2; }
            shift 2
            ;;
        --routes) MODE=routes; shift ;;
        *) usage ;;
    esac
done
for tool in git python3; do
    command -v "$tool" >/dev/null 2>&1 || { echo "check-macos-suites: $tool is required" >&2; exit 2; }
done

if ! LIVE=$(bash "$ROOT/scripts/check-macos-floor-setup.sh" --all-suites); then
    echo "check-macos-suites: check-macos-floor-setup.sh --all-suites failed, so the lists macOS runs are unknown" >&2
    exit 2
fi

python3 - "$ROOT" "$MODE" "$LIVE" <<'PY'
import glob
import json
import os
import re
import subprocess
import sys

root, mode, live = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
TABLE = "scripts/ci/macos-exemptions.tsv"
LISTS = "scripts/bash-floor"
# The floor lists' directive lines. scripts/check-bash-floor.sh owns the
# format; a directive added there is added here too.
DIRECTIVE = re.compile(r"(?:workflow|needs|cost|slice):")
# The suites the skill gate runs. scripts/check-skill.sh owns the rule, its glob
# "$SKILL_DIR"/scripts/*_test.sh, which skips a dot-file; change both together.
GATED = re.compile(r"skills/[a-z0-9][a-z0-9-]*/scripts/(?!\.)[^/]*_test\.sh")
ARM = re.compile(r"\s*([A-Za-z0-9_-]+(?:\s*\|\s*[A-Za-z0-9_-]+)*)\)")


def die(what):
    print(f"check-macos-suites: {what}", file=sys.stderr)
    sys.exit(2)


def read(path):
    try:
        with open(os.path.join(root, path), encoding="utf-8") as fh:
            return fh.read().splitlines()
    except (OSError, UnicodeDecodeError) as err:
        die(f"cannot read {path}: {err}")


def tree_suites():
    out = subprocess.run(
        ["git", "-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard",
         "--", "*_test.sh"], capture_output=True, text=True)
    if out.returncode != 0:
        die(f"git could not list the suites: {out.stderr.strip()}")
    # A tracked file deleted from the work tree is still in the index.
    return sorted({p for p in out.stdout.split("\0")
                   if p and os.path.isfile(os.path.join(root, p))})


def floor_lists():
    """{list name: the scripts it names}."""
    found = {}
    for path in sorted(glob.glob(os.path.join(glob.escape(root), LISTS, "*.list"))):
        name = os.path.basename(path)[:-len(".list")]
        lines = [line.strip() for line in read(f"{LISTS}/{name}.list")]
        found[name] = [line for line in lines
                       if line and not line.startswith("#") and not DIRECTIVE.match(line)]
    return found


def starts(line, suite):
    """The line runs `bash <suite>`, quoted or not, from the root it names:
    `bash "$ROOT/<suite>"`, `bash "$(dirname "$0")/../../<suite>"`. A message,
    a trailing comment, or a longer path ending the same doesn't count."""
    line = re.sub(r"(^|\s)#.*", "", line)
    root_dir = r"(?:\./|\$\w+/|\$\{\w+\}/|\$\(dirname \"\$0\"\)/(?:\.\./)+)?"
    command = r"(?:^|[;&|()])\s*(?:(?:exec|if|then|do|!)\s+)*"
    return re.search(command + r"bash\s+\"?" + root_dir + re.escape(suite)
                     + r"(?=[\"\s;&|)]|$)", line) is not None


def case_routes(suites):
    """{suite: the scripts/cases/ script a script-graded eval case starts it by}."""
    words = {}
    for path in sorted(glob.glob(os.path.join(glob.escape(root), "skills/*/evals/evals.json"))):
        rel = os.path.relpath(path, root)
        try:
            cases = json.loads("\n".join(read(rel))).get("evals") or []
        except (ValueError, AttributeError) as err:
            die(f"cannot parse {rel}: {err}")
        for case in cases:
            if not isinstance(case, dict) or case.get("grader") != "script":
                continue
            run = str(case.get("run") or "").split()
            if run and run[0].startswith("scripts/cases/"):
                words.setdefault(run[0], set()).update(run[1:])
    found = {}
    for script, passed in sorted(words.items()):
        if not os.path.isfile(os.path.join(root, script)):
            continue
        for line in read(script):
            arm = ARM.match(line)
            if arm and not passed & set(re.split(r"\s*\|\s*", arm.group(1))):
                continue
            for suite in suites:
                # `suite in line` first: starts() needs the path in the line,
                # and it compiles one pattern per suite. Python keeps 512, so
                # with more suites than that it would compile every pattern
                # again on every line, minutes per run.
                if suite not in found and suite in line and starts(line, suite):
                    found[suite] = script
    return found


def exemptions():
    """({suite: line number}, the malformed or repeated rows)."""
    rows, bad = {}, []
    if not os.path.isfile(os.path.join(root, TABLE)):
        return rows, bad
    for n, line in enumerate(read(TABLE), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        fields = [field.strip() for field in line.split("\t")]
        if len(fields) != 2 or not all(fields):
            bad.append(f"{TABLE}:{n}: a row is a suite, a tab and a reason, neither empty")
        elif fields[0] in rows:
            bad.append(f"{TABLE}:{n}: {fields[0]} already has a row, on line {rows[fields[0]]}")
        else:
            rows[fields[0]] = n
    return rows, bad


def likely_list(suite, running):
    """The list macOS runs that the suite most likely belongs in: its skill's
    or directory's own; else the one naming a script of the same directory
    with the most leading words in common with the suite; else the one naming
    the most suites of the nearest directory any list covers. None when no
    list is near."""
    parts = suite.split("/")
    own = parts[1] if parts[0] == "skills" else parts[0]
    if own in running:
        return own

    def words(path):
        return re.split(r"[-_.]", re.sub(r"(_test)?\.sh$", "", os.path.basename(path)))

    def shared(name):
        best = max((len(os.path.commonprefix([words(suite), words(s)]))
                    for s in running[name] if os.path.dirname(s) == os.path.dirname(suite)),
                   default=0)
        # `check-` starts half of scripts/, so on its own it says nothing.
        return 0 if best == 1 and words(suite)[0] == "check" else best

    names = sorted(running)
    best = max(names, key=shared, default=None)
    if best is not None and shared(best):
        return best
    folder = os.path.dirname(suite)
    while folder:
        def count(name):
            return sum(s.endswith("_test.sh") and os.path.dirname(s) == folder
                       for s in running[name])
        best = max(names, key=count, default=None)
        if best is not None and count(best):
            return best
        folder = os.path.dirname(folder)
    return None


suites = tree_suites()
if not suites:
    die(f"no *_test.sh under {root}, so there is nothing to hold")
lists = floor_lists()
running = {name: lists[name] for name in live if name in lists}
routes = {}
for name in sorted(running):
    for script in running[name]:
        routes.setdefault(script, f"{LISTS}/{name}.list")
gate = "scripts/skill-gate.sh" in routes
if gate:
    for suite in suites:
        if GATED.fullmatch(suite):
            routes.setdefault(suite, "skill gate")
    for suite, script in case_routes(suites).items():
        routes.setdefault(suite, f"script case {script}")
exempt, problems = exemptions()

if mode == "routes":
    for suite in suites:
        print(f"{suite}\t{routes.get(suite) or ('exempt' if suite in exempt else 'none')}")
    sys.exit(0)

present = set(suites)
for suite, n in exempt.items():
    if suite not in present:
        problems.append(f"{TABLE}:{n}: {suite} is not a suite in this tree; remove the row")
    elif suite in routes:
        problems.append(f"{TABLE}:{n}: {suite} now runs on macOS ({routes[suite]}); remove the row")
for suite in suites:
    if suite in routes or suite in exempt:
        continue
    idle = [name for name in sorted(lists) if name not in running and suite in lists[name]]
    near = likely_list(suite, running)
    if idle:
        why = f"{LISTS}/{idle[0]}.list names it, but no macOS job runs that list"
        fix = f"give {LISTS}/{idle[0]}.list a macOS job"
    else:
        why = "no floor list, skill gate or script case runs it there"
        if near:
            fix = f"add it to a list macOS runs, most likely {LISTS}/{near}.list"
        else:
            fix = f"add it to a {LISTS}/<suite>.list that a macOS job runs"
    problems.append(f"{suite}: never runs on macOS: {why}. Either {fix}, "
                    f"or add a row to {TABLE} with the reason it stays off")

for problem in problems:
    print(problem)
if problems:
    print(f"check-macos-suites: {len(problems)} problem(s)")
    sys.exit(1)
print(f"check-macos-suites: {len(suites)} suites: {len(present & set(routes))} run on macOS, "
      f"{len(exempt)} are exempt")
PY
