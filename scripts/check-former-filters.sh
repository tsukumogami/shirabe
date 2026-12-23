#!/usr/bin/env bash
# check-former-filters.sh -- hold scripts/ci/former-filters.tsv to the
# workflow files it was recorded from.
#
# The record keeps, for every job a pull request used to start, what the job
# ran on before the jobs were merged: the events, the path filter, and the
# conditions a merged job has to keep. scripts/check-ci-layout.sh compares the
# suite lists with it, so a suite that moves into a list can't quietly lose a
# path or an event. This check holds the record itself: it derives every row
# again from the workflow files and fails on any field that differs.
#
# The workflow files are read from the commit the record's header names
# (`# commit: <40 hex>`), not from the working tree, so the check keeps
# working after the workflows it describes are deleted.
#
# One row per job of every workflow whose triggers include pull_request, six
# tab-separated fields:
#
#   workflow    the file name under .github/workflows/
#   job         the job's identifier
#   events      the events the job runs on, comma-separated, as the suite
#               lists spell them: pr, push, schedule, dispatch (any other
#               trigger under its own name). A job whose `if:` is
#               `github.event_name == 'pull_request'` runs on pr only.
#   paths       the pull_request path filter, comma-separated, or `*`
#   push_paths  the push path filter: `-` with no push trigger, `=` when it
#               is the pull_request filter, else its globs or `*`
#   conditions  `-`, or a comma-separated list of
#                 draft-skip        the job's `if:` skips a draft pull request
#                 macos-ready-only  a macOS leg on ready pull requests only
#                 macos-off-pr      a macOS leg on every event but pull_request
#                 koto-pin=floor    the job installs exactly the floor koto
#                 koto-pin=releases the job installs a fixed list of releases
#
# Usage:
#   scripts/check-former-filters.sh [--record <file>] [--workflows <dir>]
#       Compare the record (default: scripts/ci/former-filters.tsv) with the
#       rows derived from the commit its header names, or from <dir> when
#       --workflows is given. Prints the record's row count and the count of
#       pull-request jobs found.
#   scripts/check-former-filters.sh --derive (--commit <sha> | --workflows <dir>)
#       Print the derived record, header included.
#
# Requires mikefarah yq v4, python3 and, to read a commit, git.
#
# Exit codes:
#   0 -- every row of the record is the derived one
#   1 -- a difference, each printed as
#        "<workflow> <job>: <field>: recorded <x>, derived <y>", or a row that
#        is missing from, or unknown to, the record
#   2 -- the record, the commit or a workflow could not be read, or usage

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ME=check-former-filters

usage() {
    echo "usage: check-former-filters.sh [--record <file>] [--workflows <dir>]" >&2
    echo "       check-former-filters.sh --derive (--commit <sha> | --workflows <dir>)" >&2
    exit 2
}

RECORD="$REPO_ROOT/scripts/ci/former-filters.tsv"
WORKFLOWS=""
COMMIT=""
DERIVE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --record) [ $# -ge 2 ] || usage; RECORD=$2; shift 2 ;;
        --workflows) [ $# -ge 2 ] || usage; WORKFLOWS=$2; shift 2 ;;
        --commit) [ $# -ge 2 ] || usage; COMMIT=$2; shift 2 ;;
        --derive) DERIVE=1; shift ;;
        *) usage ;;
    esac
done
if [ "$DERIVE" = 1 ]; then
    if { [ -n "$COMMIT" ] && [ -n "$WORKFLOWS" ]; } || { [ -z "$COMMIT" ] && [ -z "$WORKFLOWS" ]; }; then
        usage
    fi
elif [ -n "$COMMIT" ]; then
    usage
fi

command -v yq >/dev/null 2>&1 || { echo "$ME: yq (mikefarah v4) is required" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "$ME: python3 is required" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-former-filters.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

if [ "$DERIVE" = 0 ]; then
    if [ ! -f "$RECORD" ] || [ ! -r "$RECORD" ]; then
        echo "$ME: no readable record at $RECORD" >&2
        exit 2
    fi
    if [ -z "$WORKFLOWS" ]; then
        COMMIT=$(sed -n 's/^# commit: \([0-9a-f]\{40\}\)$/\1/p' "$RECORD" | head -n 1)
        if [ -z "$COMMIT" ]; then
            echo "$ME: $RECORD has no '# commit: <40 hex>' header line" >&2
            exit 2
        fi
    fi
fi

# Put the workflow files to read under $T/wf, from the commit or the directory.
mkdir -p "$T/wf" "$T/json"
if [ -n "$COMMIT" ]; then
    case "$COMMIT" in
        *[!0-9a-f]*|"") echo "$ME: not a commit id: $COMMIT" >&2; exit 2 ;;
    esac
    if [ "${#COMMIT}" -ne 40 ]; then
        echo "$ME: not a 40-hex commit id: $COMMIT" >&2
        exit 2
    fi
    command -v git >/dev/null 2>&1 || { echo "$ME: git is required" >&2; exit 2; }
    if ! git -C "$REPO_ROOT" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
        echo "$ME: this clone does not have commit $COMMIT, which the record was made from; fetch it (git fetch --depth=1 origin $COMMIT)" >&2
        exit 2
    fi
    if ! git -C "$REPO_ROOT" ls-tree --name-only "$COMMIT" .github/workflows/ >"$T/names" 2>"$T/git.err"; then
        echo "$ME: could not list the workflows of $COMMIT: $(cat "$T/git.err")" >&2
        exit 2
    fi
    while IFS= read -r path; do
        case "$path" in *.yml|*.yaml) ;; *) continue ;; esac
        if ! git -C "$REPO_ROOT" show "$COMMIT:$path" >"$T/wf/$(basename "$path")" 2>"$T/git.err"; then
            echo "$ME: could not read $path at $COMMIT: $(cat "$T/git.err")" >&2
            exit 2
        fi
    done <"$T/names"
    SOURCE=$COMMIT
else
    if [ ! -d "$WORKFLOWS" ]; then
        echo "$ME: no such directory: $WORKFLOWS" >&2
        exit 2
    fi
    for wf in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
        [ -f "$wf" ] || continue
        cp "$wf" "$T/wf/" || exit 2
    done
    SOURCE=$WORKFLOWS
fi

: >"$T/index.tsv"
n=0
for wf in "$T/wf"/*; do
    [ -f "$wf" ] || continue
    n=$((n + 1))
    if ! yq -o=json '.' "$wf" >"$T/json/$n.json" 2>"$T/yq.err"; then
        echo "$ME: could not read $(basename "$wf") of $SOURCE: $(cat "$T/yq.err")" >&2
        exit 2
    fi
    printf '%s\t%s\n' "$(basename "$wf")" "$T/json/$n.json" >>"$T/index.tsv"
done
if [ "$n" -eq 0 ]; then
    echo "$ME: no workflow in $SOURCE" >&2
    exit 2
fi

python3 - "$T/index.tsv" "$DERIVE" "$RECORD" "$COMMIT" "$SOURCE" <<'PY'
import json
import sys

ME = "check-former-filters"
FIELDS = ["workflow", "job", "events", "paths", "push_paths", "conditions"]
EVENT_NAMES = {"pull_request": "pr", "push": "push", "schedule": "schedule",
               "workflow_dispatch": "dispatch"}
EVENT_ORDER = ["pr", "push", "schedule", "dispatch"]
PR_ONLY_IF = "github.event_name == 'pull_request'"


def refuse(message):
    print(f"{ME}: {message}", file=sys.stderr)
    sys.exit(2)


def triggers(wf):
    on = wf.get("on")
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {name: None for name in on}
    if isinstance(on, dict):
        return on
    return {}


def path_filter(name, event, spec):
    """The event's path filter as the record spells it, or `*`."""
    spec = spec or {}
    if "paths-ignore" in spec:
        refuse(f"{name}: {event} has a paths-ignore filter, which the record cannot hold")
    paths = spec.get("paths")
    if paths is None:
        return "*"
    if isinstance(paths, str):
        paths = [paths]
    for glob in paths:
        if not isinstance(glob, str) or not glob or any(c in glob for c in ",\t\n |"):
            refuse(f"{name}: {event} path {glob!r} cannot be recorded (a comma, bar or blank)")
    return ",".join(paths)


def strip_expression(text):
    text = str(text).strip()
    if text.startswith("${{") and text.endswith("}}"):
        text = text[3:-2].strip()
    return text


def conditions(job):
    found = []
    condition = strip_expression(job.get("if", ""))
    if "pull_request.draft" in condition:
        found.append("draft-skip")
    matrix = ((job.get("strategy") or {}).get("matrix")) or {}
    os_axis = json.dumps(matrix.get("os", "")) if isinstance(matrix, dict) else json.dumps(matrix)
    runs_on = json.dumps(job.get("runs-on", ""))
    if "macos" in os_axis or "macos" in runs_on:
        if "pull_request.draft" in os_axis:
            found.append("macos-ready-only")
        elif "github.event_name == 'pull_request' &&" in os_axis:
            found.append("macos-off-pr")
    steps = json.dumps(job.get("steps", [])) + json.dumps(job.get("env", {}))
    if "KOTO_FLOOR_RELEASE" in steps or "assert-koto-floor.sh --print-floor" in steps:
        found.append("koto-pin=floor")
    if "KOTO_RELEASES" in steps:
        found.append("koto-pin=releases")
    return ",".join(found) or "-"


def derive(index_path):
    rows = []
    with open(index_path, encoding="utf-8") as index:
        entries = [line.rstrip("\n").split("\t") for line in index]
    for name, json_path in sorted(entries):
        with open(json_path, encoding="utf-8") as fh:
            text = fh.read()
        try:
            wf, end = json.JSONDecoder().raw_decode(text)
        except ValueError:
            refuse(f"{name} is not a workflow (it does not parse as one YAML document)")
        if text[end:].strip():
            refuse(f"{name} holds more than one YAML document")
        if not isinstance(wf, dict):
            refuse(f"{name} is not a workflow (no top-level mapping)")
        on = triggers(wf)
        if "pull_request" not in on:
            continue
        jobs = wf.get("jobs")
        if not isinstance(jobs, dict):
            refuse(f"{name}: jobs is not a mapping of job names")
        events = []
        for trigger in on:
            events.append(EVENT_NAMES.get(trigger, trigger))
        events.sort(key=lambda e: (EVENT_ORDER.index(e) if e in EVENT_ORDER else len(EVENT_ORDER), e))
        paths = path_filter(name, "pull_request", on.get("pull_request"))
        if "push" in on:
            push_paths = path_filter(name, "push", on.get("push"))
            if push_paths == paths:
                push_paths = "="
        else:
            push_paths = "-"
        for job_name, job in jobs.items():
            if not isinstance(job, dict):
                refuse(f"{name}: job {job_name} is not a mapping")
            job_events = events
            job_push = push_paths
            if strip_expression(job.get("if", "")) == PR_ONLY_IF:
                job_events = ["pr"]
                job_push = "-"
            rows.append([name, str(job_name), ",".join(job_events), paths, job_push,
                         conditions(job)])
    return rows


def read_record(path):
    rows = []
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except OSError as err:
        refuse(f"could not read {path}: {err}")
    for number, line in enumerate(lines, 1):
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) != len(FIELDS) or any(not f for f in fields):
            refuse(f"{path}:{number}: not {len(FIELDS)} tab-separated fields "
                   f"({', '.join(FIELDS)})")
        rows.append(fields)
    return rows


index_path, derive_only, record_path, commit, source = sys.argv[1:6]
derived = derive(index_path)

if derive_only == "1":
    print("# The pull-request jobs as they stood before they were merged: what each ran")
    print("# on, so a suite list entry can be held to it. scripts/check-former-filters.sh")
    print("# describes the fields and derives every row again from the commit below;")
    print("# scripts/check-ci-layout.sh compares the suite lists with the rows.")
    if commit:
        print(f"# commit: {commit}")
    print("# " + "\t".join(FIELDS))
    for row in derived:
        print("\t".join(row))
    sys.exit(0)

recorded = read_record(record_path)
problems = []
seen = {}
for row in recorded:
    key = (row[0], row[1])
    if key in seen:
        problems.append(f"{row[0]} {row[1]}: the record holds this row twice")
    seen[key] = row
wanted = {(row[0], row[1]): row for row in derived}
for key, row in wanted.items():
    if key not in seen:
        problems.append(f"{key[0]} {key[1]}: the record has no row for this pull-request job")
        continue
    for field, got, want in zip(FIELDS[2:], seen[key][2:], row[2:]):
        if got != want:
            problems.append(f"{key[0]} {key[1]}: {field}: recorded {got}, derived {want}")
for key in seen:
    if key not in wanted:
        problems.append(f"{key[0]} {key[1]}: the record has this row and the workflows have "
                        "no such pull-request job")
for problem in problems:
    print(problem)
workflows = len({row[0] for row in derived})
print(f"{ME}: {len(recorded)} rows in the record, {len(derived)} pull-request jobs in "
      f"{workflows} workflows at {source}")
sys.exit(1 if problems else 0)
PY
