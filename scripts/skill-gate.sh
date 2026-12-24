#!/usr/bin/env bash
#
# skill-gate.sh - the pull request gate: run the deterministic checks on each
# skill a change touches, and every script case when a shared path changes
#
# The skill-gate and skill-gate-suites jobs of
# .github/workflows/check-skill-gate.yml run this on Linux with `bash` and on
# macOS as the `skill-gate` floor suite, so it takes no arguments and reads
# its base, and the part of the gate the job makes (SKILL_GATE_PART, below),
# from the environment. It takes the paths
# that changed between SKILL_GATE_BASE and HEAD
# (`git diff --name-only --no-renames`) and runs:
#
#   - `scripts/check-skill.sh <skill>`, in full or in the job's part, once for each skills/<skill>/
#     directory a changed path falls under and that still exists at HEAD, in
#     name order. A deleted skill selects nothing, since nothing is left to
#     check; a renamed one selects its new name only. A path under a skill's
#     own scripts/ selects that skill and is not a shared path;
#   - `python3 scripts/lib/script-cases.py --all` once, last, when a changed
#     path is under scripts/, references/ or koto-templates/ at the root,
#     since any skill's cases can depend on those. The suites part leaves
#     this out.
#
# The suites part (SKILL_GATE_PART=suites) selects more widely, because it is
# the one place a skill's script suites run on Linux: a skill is also selected
# when a changed path matches a glob of its row in scripts/ci/skill-paths.tsv,
# which holds the path filter of the workflow that used to run the skill's
# suites (shared libraries, the entry scripts, the crates and so on), and
# every row's skill is selected when the table itself changed. The checks
# part and a run with no part keep the skills/<skill>/ rule alone. With
# GITHUB_STEP_SUMMARY set, the suites part ends by listing this job's slice of
# every unselected skill's suites as `skipped` in the step summary, so the
# summary names every skill suite, run or not.
#
# Before `script-cases --all` it finds the tree's shirabe, building it when it
# has to, and hands it to the cases as SHIRABE_BIN (resolve_tree_shirabe,
# below), since the cases that run `shirabe question` need the tree's build
# and check-skill.sh, which builds it too, may not have run. A failed build
# is said and the cases still run.
#
# In the suites part, with no shirabe on PATH, it first builds the tree's and
# puts it there (put_shirabe_on_path, below), since suites such as scope's
# look for it on PATH and would skip. That is the workflow's macOS legs: its
# Linux legs install the build. A build that fails ends the run (exit 2).
#
# Both are the checked tree's own copies. Every selected check runs even after
# one fails, and the run ends with the list of those that failed, each with
# its exit code when that code is not 1.
#
# With SKILL_GATE_BASE unset or empty (the daily macos-floor.yml run, which
# has no pull request to compare against) it runs `script-cases.py --all`
# only. Otherwise SKILL_GATE_BASE must be a 40-character lower-case hex id of
# a commit in this repository; anything else is refused before anything runs.
#
# Usage: scripts/skill-gate.sh [--list]
#   --list   print the checks the run would make, one per line in run order
#            (`check-skill <skill>` or `script-cases --all`), and run nothing.
#            In the suites part each `check-skill <skill>` line is followed
#            by the suites it would start, this job's slice of the skill's,
#            one repository-relative path per line, as
#            `check-skill.sh --list <skill>` prints them
#
# Environment:
#   SKILL_GATE_BASE   the commit to compare HEAD against: on a pull request,
#                     the first parent of the merge commit the checkout is
#                     (the base-branch commit it merges into); on a push to
#                     main, the commit before the push
#   SKILL_GATE_PART   the half of the gate this job makes, for the workflow's
#                     two jobs: `suites` runs only each selected skill's
#                     script suites (check-skill.sh's step 4) and drops
#                     `script-cases --all`; `checks` runs everything else,
#                     `script-cases --all` included. Unset or empty runs both.
#                     It stays in the environment, so each check-skill.sh
#                     makes the same part. Any other value is refused (exit 2)
#                     before anything runs. SUITE_SLICE and SUITE_SLICE_COSTS
#                     reach check-skill.sh the same way, which slices its
#                     suites with them.
#
# Exit codes:
#   0 - every selected check passed, or nothing was selected
#   1 - one or more checks failed
#   2 - usage error, a refused SKILL_GATE_BASE or SKILL_GATE_PART, or git
#       could not list the changes, or the run's temporary directory was
#       lost mid-run ("is gone or unreadable"), so the selection is unknown;
#       or the suites part found no shirabe on PATH and could not build one
#
# bash 3.2 floor: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
    echo "usage: scripts/skill-gate.sh [--list]" >&2
}

LIST=0
case $# in
    0) ;;
    1)
        if [ "$1" = "--list" ]; then
            LIST=1
        else
            usage
            exit 2
        fi
        ;;
    *)
        usage
        exit 2
        ;;
esac

case "${SKILL_GATE_PART:-}" in
    ""|suites|checks) ;;
    *)
        echo "skill-gate: SKILL_GATE_PART must be suites or checks (or unset)" >&2
        exit 2
        ;;
esac
# Every script case is the checks part's, never the suites part's.
CASES_ALL=1
[ "${SKILL_GATE_PART:-}" = suites ] && CASES_ALL=0

cd "$REPO_ROOT" || exit 2

BASE="${SKILL_GATE_BASE:-}"

# The plan: one check per line, `check-skill <skill>` or `script-cases --all`.
PLAN=""
# The skills the plan checks, space-separated.
SELECTED=""
# The path table the suites part also selects by, from the root.
TABLE="scripts/ci/skill-paths.tsv"

# skill_suites <skill>: the suites this run's part and slice would start for
# the skill, one path per line, from the tree's own check-skill.sh --list.
# Exits 2 when that can't list them.
skill_suites() {
    local out rc=0
    out=$(bash scripts/check-skill.sh --list "$1" </dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "skill-gate: check-skill.sh --list $1 exited $rc, so its suites can't be listed" >&2
        exit 2
    fi
    printf '%s\n' "$out" | grep -E "^skills/$1/scripts/[^/]+_test\.sh\$" || true
}

if [ -z "$BASE" ]; then
    echo "skill-gate: no base commit; running every skill's script cases" >&2
    [ "$CASES_ALL" -eq 1 ] && PLAN="script-cases --all"
else
    # A fixed shape before git sees it, so the value can never reach git as an
    # option or a revision expression.
    case "$BASE" in
        *[!0123456789abcdef]*) BASE_OK=0 ;;
        *) BASE_OK=1 ;;
    esac
    if [ "$BASE_OK" -ne 1 ] || [ "${#BASE}" -ne 40 ]; then
        echo "skill-gate: SKILL_GATE_BASE must be a 40-character lower-case hex commit id" >&2
        exit 2
    fi
    if ! git cat-file -e "$BASE^{commit}" 2>/dev/null; then
        echo "skill-gate: SKILL_GATE_BASE $BASE is not a commit in this repository" >&2
        exit 2
    fi

    T=$(mktemp -d "${TMPDIR:-/tmp}/skill-gate.XXXXXX") || exit 2
    trap 'rm -rf "$T"' EXIT

    scratch_lost() {
        echo "skill-gate: temporary directory $T is gone or unreadable: cannot $1" >&2
        exit 2
    }
    need_scratch() {
        [ -r "$T/$1" ] || scratch_lost "read back $1"
    }

    # table_selects: for the suites part, add to $T/skills every skill of
    # scripts/ci/skill-paths.tsv whose row has a glob matching a changed
    # path, and every row's skill when the table itself changed. A glob is a
    # case pattern, so `*` crosses `/`, as in a suite list. A row this can't
    # read ends the run: a row skipped in silence is a skill's suites not run.
    table_selects() {
        local skill runner jobs globs rest glob path hit all=0 line=0 old
        [ -f "$TABLE" ] || return 0
        local changed=()
        while IFS= read -r -d '' path; do
            changed+=("$path")
            [ "$path" = "$TABLE" ] && all=1
        done <"$T/changed"
        # `|| [ -n "$skill" ]`: a last row with no newline is still a row.
        while IFS=$'\t' read -r skill runner jobs globs rest || [ -n "$skill" ]; do
            line=$((line + 1))
            case "$skill" in ''|'#'*) continue ;; esac
            case "$skill" in
                *[!a-z0-9-]*|-*) skill="" ;;
            esac
            if [ -z "$skill" ] || [ -z "${globs:-}" ] || [ -n "${rest:-}" ]; then
                echo "skill-gate: $TABLE:$line is not a row of skill, runner, jobs and paths" >&2
                exit 2
            fi
            hit=$all
            if [ "$hit" -eq 0 ]; then
                old=$IFS
                IFS=,
                set -f
                for glob in $globs; do
                    for path in ${changed[@]+"${changed[@]}"}; do
                        # Unquoted on purpose: the glob is the pattern.
                        # shellcheck disable=SC2254
                        case "$path" in $glob) hit=1; break 2 ;; esac
                    done
                done
                IFS=$old
                set +f
            fi
            [ "$hit" -eq 1 ] || continue
            # Only a directory that HEAD still has is a skill to check.
            if [ "$(git cat-file -t "HEAD:skills/$skill" 2>/dev/null)" = "tree" ]; then
                printf '%s\n' "$skill" >>"$T/skills" || scratch_lost "write skills"
            fi
        done <"$TABLE"
    }

    if ! git diff --name-only --no-renames -z "$BASE" HEAD >"$T/changed" 2>"$T/diff.err"; then
        echo "skill-gate: git diff $BASE HEAD failed: $(cat "$T/diff.err")" >&2
        exit 2
    fi

    # The working files live under $T, so a directory lost mid-run must end
    # the run: an unreadable change list would otherwise read as no changes
    # and print "nothing to check" (shirabe#2229).
    need_scratch changed
    : >"$T/skills" || scratch_lost "write skills"
    SHARED=0
    while IFS= read -r -d '' path; do
        case "$path" in
            skills/*/*)
                name=${path#skills/}
                name=${name%%/*}
                # Only a directory that HEAD still has is a skill to check.
                if [ "$(git cat-file -t "HEAD:skills/$name" 2>/dev/null)" = "tree" ]; then
                    printf '%s\n' "$name" >>"$T/skills" || scratch_lost "write skills"
                fi
                ;;
            scripts/*|references/*|koto-templates/*)
                SHARED=1
                ;;
        esac
    done <"$T/changed"

    # The suites part also selects by the path table (see the header).
    if [ "${SKILL_GATE_PART:-}" = suites ]; then
        table_selects
    fi

    need_scratch skills
    LC_ALL=C sort -u "$T/skills" >"$T/selected" || scratch_lost "write selected"
    need_scratch selected
    while IFS= read -r name; do
        PLAN="${PLAN}check-skill $name
"
        SELECTED="$SELECTED $name"
    done <"$T/selected"
    if [ "$SHARED" -eq 1 ] && [ "$CASES_ALL" -eq 1 ]; then
        PLAN="${PLAN}script-cases --all"
    fi
fi

# Drop a trailing newline so the plan is one check per line and nothing else.
PLAN=$(printf '%s' "$PLAN")

if [ "$LIST" -eq 1 ]; then
    if [ "${SKILL_GATE_PART:-}" = suites ]; then
        # The suites part lists what it would start: under each skill's line,
        # the suites of this job's slice of it.
        for name in $SELECTED; do
            printf 'check-skill %s\n' "$name"
            skill_suites "$name"
        done
    elif [ -n "$PLAN" ]; then
        printf '%s\n' "$PLAN"
    fi
    exit 0
fi

# skipped_table: in the suites part, with a step summary to write to, one
# `skipped` row for each suite of this job's slice of every skill the change
# did not select, so the summary accounts for every skill's suites and none
# is left out without a word. The table is the one every suite runner writes
# (scripts/lib/suite-run.sh); each selected skill's rows are check-skill.sh's.
skipped_table() {
    local dir name rows suite listed
    [ "${SKILL_GATE_PART:-}" = suites ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ] || return 0
    [ -f scripts/lib/suite-run.sh ] || return 0
    rows=$(mktemp "${TMPDIR:-/tmp}/skill-gate-rows.XXXXXX") || return 0
    for dir in skills/*/; do
        name=${dir#skills/}
        name=${name%/}
        case " $SELECTED " in *" $name "*) continue ;; esac
        ls "$dir"scripts/*_test.sh >/dev/null 2>&1 || continue
        # A listing that fails ends the run, as it does for --list: a summary
        # short of a skill's suites would read as complete.
        listed=$(skill_suites "$name") || { rm -f "$rows"; exit 2; }
        for suite in $listed; do
            printf '%s\tskipped\t\n' "$suite" >>"$rows"
        done
    done
    if [ -s "$rows" ]; then
        # shellcheck source=scripts/lib/suite-run.sh
        . scripts/lib/suite-run.sh
        SUITE_RUN_SUMMARY_FILE="$GITHUB_STEP_SUMMARY" suite_run_write_table "$rows"
        echo "skill-gate: $(wc -l <"$rows" | tr -d ' ') suites of skills the change does not reach are listed as skipped"
    fi
    rm -f "$rows"
}

if [ -z "$PLAN" ]; then
    echo "skill-gate: nothing to check"
    skipped_table
    exit 0
fi

# resolve_tree_shirabe: the shirabe `script-cases --all` hands its cases as
# SHIRABE_BIN, which they read before target/release/shirabe and PATH
# (shirabe#2264). The twin of resolve_shirabe in scripts/check-skill.sh,
# which builds the binary only for a run that checks a skill: a change to
# the order or the build in one belongs in the other. In order:
#   1. SHIRABE_BIN, when it names an executable file;
#   2. the tree's target/release/shirabe, when nothing under crates,
#      Cargo.toml or Cargo.lock is newer than it;
#   3. a build of it (cargo build --release --locked -p shirabe), once, when
#      the tree is shirabe's source and cargo is on PATH.
# Sets TREE_SHIRABE and returns 0, or returns 1. On 1 the runner resolves
# again itself: outside shirabe's source tree its cases find shirabe on PATH,
# and in it the runner refuses (exit 2) rather than run another shirabe.
TREE_SHIRABE=""
resolve_tree_shirabe() {
    local bin="target/release/shirabe" newer
    if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
        TREE_SHIRABE=$SHIRABE_BIN
        return 0
    fi
    [ -f crates/shirabe/Cargo.toml ] || return 1
    if [ -x "$bin" ]; then
        newer=$(find crates Cargo.toml Cargo.lock -newer "$bin" -type f 2>/dev/null)
        if [ -z "$newer" ]; then
            TREE_SHIRABE="$REPO_ROOT/$bin"
            return 0
        fi
    fi
    command -v cargo >/dev/null || return 1
    echo "skill-gate: building shirabe from the tree (cargo build --release --locked -p shirabe)"
    if cargo build --release --locked -p shirabe </dev/null >&2 && [ -x "$bin" ]; then
        TREE_SHIRABE="$REPO_ROOT/$bin"
        return 0
    fi
    echo "skill-gate: the build of shirabe failed; the case runner will refuse without it"
    return 1
}

# put_shirabe_on_path: build this checkout's shirabe and add its directory to
# PATH, or end the run. The suites that look for shirabe on PATH would skip
# without it. The build is check-skill.sh's own command, so that script finds
# it up to date and hands the same file on as SHIRABE_BIN. The file is removed
# first: one left by an earlier build, or beside a build that went to another
# target directory, must not stand in for this one.
put_shirabe_on_path() {
    local bin="target/release/shirabe"
    rm -f "$bin"
    echo "skill-gate: no shirabe on PATH; building it from the tree (cargo build --release --locked -p shirabe)"
    if ! cargo build --release --locked -p shirabe </dev/null >&2 || [ ! -x "$bin" ]; then
        echo "skill-gate: no build of shirabe at $REPO_ROOT/$bin, so the suites that need it can't run" >&2
        exit 2
    fi
    PATH="$PATH:$REPO_ROOT/target/release"
    export PATH
    echo "skill-gate: the suites find shirabe at $REPO_ROOT/$bin"
}
if [ "${SKILL_GATE_PART:-}" = suites ] && ! command -v shirabe >/dev/null 2>&1; then
    put_shirabe_on_path
fi

TOTAL=0
PASSED=0
FAILED=""
# The plan is read on fd 3, so a check that reads stdin can't swallow the rest.
while IFS= read -r check <&3; do
    [ -n "$check" ] || continue
    TOTAL=$((TOTAL + 1))
    echo "== $check"
    case "$check" in
        "check-skill "*)
            bash scripts/check-skill.sh "${check#check-skill }" </dev/null
            rc=$?
            ;;
        *)
            if resolve_tree_shirabe; then
                SHIRABE_BIN="$TREE_SHIRABE" python3 scripts/lib/script-cases.py --all </dev/null
            else
                python3 scripts/lib/script-cases.py --all </dev/null
            fi
            rc=$?
            ;;
    esac
    if [ "$rc" -eq 0 ]; then
        PASSED=$((PASSED + 1))
    else
        if [ "$rc" -eq 1 ]; then
            entry="$check"
        else
            entry="$check (exit $rc)"
        fi
        if [ -n "$FAILED" ]; then
            FAILED="$FAILED, $entry"
        else
            FAILED="$entry"
        fi
    fi
done 3<<EOF
$PLAN
EOF

skipped_table

if [ -n "$FAILED" ]; then
    echo "skill-gate: failed: $FAILED"
    exit 1
fi
echo "skill-gate: $PASSED of $TOTAL checks passed"
exit 0
