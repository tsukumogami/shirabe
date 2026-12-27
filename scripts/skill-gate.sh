#!/usr/bin/env bash
#
# skill-gate.sh - the pull request gate: run the deterministic checks on each
# skill a change touches, and every script case when a shared path changes
#
# The skill-gate-suites and skill-gate-checks jobs of
# .github/workflows/check-skill-gate.yml run this on Linux with `bash` and on
# macOS as the `skill-gate` floor suite, so it takes no arguments and reads
# its base, and the part of the gate the job makes (SKILL_GATE_PART, below),
# from the environment. The skill-gate job, which GitHub starts only once
# every leg of both has succeeded, runs it on Linux for the closing part,
# which says what the two covered and checks nothing. It takes the paths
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
#     since any skill's cases can depend on those, or is the gate's own
#     workflow, .github/workflows/check-skill-gate.yml, so a change to how
#     the gate runs is tried on every case before it merges. The suites part
#     leaves this out. On macOS it runs two cases at once (`--jobs 2`),
#     elsewhere one at a time (CASE_ARGS, below).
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
# The closing part (SKILL_GATE_PART=result) runs no check. It selects as the
# other two do, by the same code, and prints what they cover together: the
# checks part's plan, then every suite of the suites part, all slices.
# scripts/skill-gate_test.sh holds that this is exactly the two parts' own
# plans on this tree, over the slices the workflow runs, so a check or a slice
# dropped from a part can't stay on the closing part's list unseen.
#
# Before `script-cases --all` it finds the tree's shirabe, building it when it
# has to, and hands it to the cases as SHIRABE_BIN (resolve_tree_shirabe,
# below), since the cases that run `shirabe question` need the tree's build
# and check-skill.sh, which builds it too, may not have run. When that build
# can't be had, the script cases fail without running.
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
#            `check-skill.sh --list <skill>` prints them. The closing part
#            prints the checks part's lines, then those suites, unsliced
#
# Environment:
#   SKILL_GATE_BASE   the commit to compare HEAD against: on a pull request,
#                     the first parent of the merge commit the checkout is
#                     (the base-branch commit it merges into); on a push to
#                     main, the commit before the push
#   SKILL_GATE_PART   the part of the gate this job makes, for the workflow's
#                     three jobs: `suites` runs only each selected skill's
#                     script suites (check-skill.sh's step 4) and drops
#                     `script-cases --all`; `checks` runs everything else,
#                     `script-cases --all` included; `result` runs nothing and
#                     prints what the two cover (above). Its exit 0 says
#                     nothing about them: only the job's `needs:` does. Unset
#                     or empty runs both halves.
#                     It stays in the environment, so each check-skill.sh
#                     makes the same part. Any other value is refused (exit 2)
#                     before anything runs. SUITE_SLICE and SUITE_SLICE_COSTS
#                     reach check-skill.sh the same way, which slices its
#                     suites with them.
#
# Exit codes:
#   0 - every selected check passed, or nothing was selected, or the closing
#       part printed its list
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
    # The closing part's list is of every slice.
    result) unset SUITE_SLICE SUITE_SLICE_COSTS ;;
    *)
        echo "skill-gate: SKILL_GATE_PART must be suites, checks or result (or unset)" >&2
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
# The skills the suites part selects, space-separated: SELECTED in that part,
# and more than SELECTED in the closing part, whose plan is the checks part's.
SUITES_OF=""
# The path table the suites part also selects by, from the root.
TABLE="scripts/ci/skill-paths.tsv"

# skill_suites <skill>: the suites the suites part would start for the skill in
# this run's slice, or in all of them when the run has none, one path per line,
# from the tree's own check-skill.sh --list.
# Exits 2 when that can't list them.
skill_suites() {
    local out rc=0
    out=$(SKILL_GATE_PART=suites bash scripts/check-skill.sh --list "$1" </dev/null) || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "skill-gate: check-skill.sh --list $1 exited $rc, so its suites can't be listed" >&2
        exit 2
    fi
    printf '%s\n' "$out" | grep -E "^skills/$1/scripts/[^/]+_test\.sh\$" || true
}

if [ -z "$BASE" ]; then
    [ "${SKILL_GATE_PART:-}" = result ] || echo "skill-gate: no base commit; running every skill's script cases" >&2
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

    # table_selects: for the suites part, write to $T/table every skill of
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
                printf '%s\n' "$skill" >>"$T/table" || scratch_lost "write table"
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
            scripts/*|references/*|koto-templates/*|.github/workflows/check-skill-gate.yml)
                SHARED=1
                ;;
        esac
    done <"$T/changed"

    # The suites part also selects by the path table (see the header), and the
    # closing part lists what it selects.
    : >"$T/table" || scratch_lost "write table"
    case "${SKILL_GATE_PART:-}" in suites|result) table_selects ;; esac

    need_scratch skills
    need_scratch table
    LC_ALL=C sort -u "$T/skills" "$T/table" >"$T/suites-of" || scratch_lost "write suites-of"
    need_scratch suites-of
    while IFS= read -r name; do
        SUITES_OF="$SUITES_OF $name"
    done <"$T/suites-of"
    if [ "${SKILL_GATE_PART:-}" = suites ]; then
        SELECTED=$SUITES_OF
    else
        LC_ALL=C sort -u "$T/skills" >"$T/selected" || scratch_lost "write selected"
        need_scratch selected
        while IFS= read -r name; do
            SELECTED="$SELECTED $name"
        done <"$T/selected"
    fi
    for name in $SELECTED; do
        PLAN="${PLAN}check-skill $name
"
    done
    if [ "$SHARED" -eq 1 ] && [ "$CASES_ALL" -eq 1 ]; then
        PLAN="${PLAN}script-cases --all"
    fi
fi

# Drop a trailing newline so the plan is one check per line and nothing else.
PLAN=$(printf '%s' "$PLAN")

# closing_plan: what the two other parts cover together: the checks part's
# plan, which is this run's own, then the suites part's suites.
closing_plan() {
    local name
    [ -z "$PLAN" ] || printf '%s\n' "$PLAN"
    for name in $SUITES_OF; do
        skill_suites "$name"
    done
}

if [ "$LIST" -eq 1 ]; then
    if [ "${SKILL_GATE_PART:-}" = result ]; then
        closing_plan
    elif [ "${SKILL_GATE_PART:-}" = suites ]; then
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

if [ "${SKILL_GATE_PART:-}" = result ]; then
    covered=$(closing_plan) || exit 2
    echo "skill-gate: this job ran no check itself. The checks are two other jobs' work, skill-gate-checks and skill-gate-suites,"
    echo "skill-gate: and GitHub starts this one only when every leg of both has succeeded at this commit."
    if [ -n "$covered" ]; then
        echo "skill-gate: what they covered:"
        printf '%s\n' "$covered" | sed 's/^/  /'
    else
        echo "skill-gate: the change selected nothing for them to check"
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
# which finds the binary only for a run that checks a skill: a change to
# the order in one belongs in the other. In order:
#   1. SHIRABE_BIN, when it names an executable file;
#   2. in a tree that is shirabe's source, the shirabe it builds, found where
#      cargo put it (scripts/lib/tree-shirabe.sh).
# Sets TREE_SHIRABE and returns 0. Returns 1 outside shirabe's source tree,
# where the cases find shirabe on PATH, and 2 when the tree's own can't be had:
# the script cases then fail without running, since they would run another
# shirabe.
TREE_SHIRABE=""
# load_tree_shirabe: read the helper only where a build is wanted, so --list,
# which builds nothing, works on a copy of this file without it, as the
# verification map's suites run it.
load_tree_shirabe() {
    # shellcheck source=scripts/lib/tree-shirabe.sh
    . "$SCRIPT_DIR/lib/tree-shirabe.sh" || exit 2
}
resolve_tree_shirabe() {
    if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
        TREE_SHIRABE=$SHIRABE_BIN
        return 0
    fi
    [ -f crates/shirabe/Cargo.toml ] || return 1
    ! command -v cargo >/dev/null \
        || echo "skill-gate: building shirabe from the tree, unless its build is current (cargo build --release --locked -p shirabe)"
    load_tree_shirabe
    if tree_shirabe "$REPO_ROOT"; then
        TREE_SHIRABE=$TREE_SHIRABE_BIN
        return 0
    fi
    echo "skill-gate: no shirabe from this tree: $TREE_SHIRABE_WHY; the script cases don't run without it"
    return 2
}

# put_shirabe_on_path: build this checkout's shirabe and add its directory to
# PATH, or end the run. The suites that look for shirabe on PATH would skip
# without it. The build is check-skill.sh's own command, so that script finds
# it up to date and hands the same file on as SHIRABE_BIN. Only the file cargo
# names is used, never one left by an earlier build or beside a build that went
# to another target directory, and without cargo the run ends.
put_shirabe_on_path() {
    echo "skill-gate: no shirabe on PATH; building it from the tree (cargo build --release --locked -p shirabe)"
    load_tree_shirabe
    if ! tree_shirabe_build "$REPO_ROOT"; then
        echo "skill-gate: no build of shirabe ($TREE_SHIRABE_WHY), so the suites that need it can't run" >&2
        exit 2
    fi
    PATH="$PATH:${TREE_SHIRABE_BIN%/*}"
    export PATH
    echo "skill-gate: the suites find shirabe at $TREE_SHIRABE_BIN"
}
if [ "${SKILL_GATE_PART:-}" = suites ] && ! command -v shirabe >/dev/null 2>&1; then
    put_shirabe_on_path
fi

# CASE_ARGS: how `script-cases --all` is called. Two cases at once on macOS,
# where one at a time takes 40 to 52 minutes and one case at most 167 of its
# 300 seconds (eleven runs, December 2026, of the job skill-gate-checks was split
# from); one elsewhere, where nobody has measured a gain. Four at once took cases
# past their limit on the hosted macOS runner (check-skill.sh's default_jobs);
# nobody has tried three.
CASE_ARGS=(--all)
[ "$(uname -s)" != Darwin ] || CASE_ARGS=(--all --jobs 2)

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
            bash scripts/check-skill.sh --changed "${check#check-skill }" </dev/null
            rc=$?
            ;;
        *)
            resolve_tree_shirabe
            rc=$?
            case "$rc" in
                0) SHIRABE_BIN="$TREE_SHIRABE" python3 scripts/lib/script-cases.py "${CASE_ARGS[@]}" </dev/null; rc=$? ;;
                1) python3 scripts/lib/script-cases.py "${CASE_ARGS[@]}" </dev/null; rc=$? ;;
            esac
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
