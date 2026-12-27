#!/usr/bin/env bash
# suite-run.sh -- the rules every suite runner shares, in one sourced library.
#
# A CI job that runs many suites has to say which one failed, run them a few at
# a time without mixing their logs, and skip the ones a change can't reach.
# Those rules live here once. scripts/run-suites.sh and
# skills/coordinate/scripts/run-tests.sh run their suites through the engine
# below; scripts/check-skill.sh and scripts/check-bash-floor.sh keep their own
# launchers (cost order and a JSON summary in one, a container in the other)
# and use the summary table, so all four report a suite the same way.
#
# Source it; never run it. It defines functions and SR_* / SUITE_RUN_*
# variables and changes no shell option, so a caller under `set -e` or
# `set -u` can source it as it stands.
#
# The engine
#   suite_run_add <name> <flags> <command>
#       Queue one suite. <flags> is `-` or a comma-separated list of `alone`
#       and `ready-only`.
#   suite_run_load_list <file>
#       Queue every entry of a suite list (format below). Returns 2, having
#       named each fault on stderr, when a line is malformed, a name repeats
#       or the file holds no entry; nothing is queued then.
#   suite_run_select <root> <list path from root>
#       Apply the runner environment to the queued list entries: leave out the
#       entries not listed for SUITE_EVENT and those outside SUITE_SLICE, and
#       mark `skipped` the `ready-only` entries of a run that is not ready and
#       the entries no changed path reaches. Returns 2 on a SUITE_EVENT or
#       SUITE_SLICE it refuses.
#   suite_run_execute
#       Run what is queued and not skipped: up to SUITE_JOBS at once, then the
#       `alone` entries one at a time in list order. Returns 2 on a SUITE_JOBS
#       that is not a whole number above 0, 1 when a suite failed, else 0.
#   suite_run_mark_not_run
#       Give every queued suite the result `not run` (a setup step failed).
#   suite_run_summary
#       Write the summary table for what was queued.
#   suite_run_stop
#       Stop the suites still running; for a caller's TERM or INT trap. The
#       trap calls suite_run_summary after it, so a stopped run still writes
#       its table: the suites that ended keep their results, a running suite
#       that had already failed is `failed`, and every other suite that was
#       running or had not started is `not run`. A running suite's output goes
#       with the temporary directory, so before it stops anything it prints
#       `FAIL: <name> (<how>; had failed before the stop)` and the failure
#       lines of each that had failed. A suite that is itself a runner prints
#       its own such line only once it is stopped, so the output is read again
#       a moment after, for that line alone: any other failure line that came
#       after the stop may be the stop's own doing.
#   suite_run_failed_before_stop <log>
#       Returns 0 when the log has such a line of a nested runner's.
#   suite_run_failure_lines <log>
#       Print the first 20 lines of the log that say a test failed
#       (SUITE_RUN_FAILURE_RE), for a suite stopped before it could exit.
#   suite_run_direct <command>...
#       Run a command with SIGINT and SIGQUIT at their default dispositions;
#       what a SUITE_RUN_EXEC function starts its suite through (see "What a
#       suite starts with").
#
#   suite_run_skip_policy <scope> [<id prefix>]
#       After suite_run_execute: apply the declarations and the CI rule to
#       every suite that skipped itself (see "A suite that skips itself"),
#       then set SR_STALE. A suite's id in the declarations is <id prefix>
#       followed by its name. An empty scope declares nothing.
#   suite_run_pass_up
#       For a runner started on one suite by another launcher: when nothing
#       failed and a suite skipped itself, print that suite's reason as a
#       last `SUITE-SKIPPED:` line and return 0, so the runner exits
#       SUITE_SKIP_CODE and the launcher above it applies its own scope;
#       return 1 otherwise.
#
# After suite_run_execute: SR_FAILED holds the failed suites' names in list
# order, space-separated; SR_RAN, SR_SKIPPED, SR_SELF_SKIPPED and SR_TOTAL
# the counts. A suite that skipped itself ran, so it counts in SR_RAN too.
#
# A suite that skips itself (scripts/lib/suite-skip.sh, which this library
# sources)
#   It exits SUITE_SKIP_CODE (87) after a `SUITE-SKIPPED: <reason>` line.
#   _sr_finish reads that through suite_skip_verdict before its non-zero
#   branch: the result is `self-skipped` with the reason, or `failed` for an
#   87 with no reason line. "command not found" in its log still fails it.
#   suite_run_skip_policy then turns it into one of:
#   - `self-skipped (declared)`: a row of scripts/ci/declared-skips.tsv
#     matches the scope and the suite, and the reason starts with the row's
#     expected reason. Never fails.
#   - `self-skipped` that fails the run: CI is set and not empty, and no row
#     declares it. It gets an `::error` line and goes into SR_FAILED.
#   - `self-skipped`, reported: CI is unset or empty.
#   After the run, each declaration of the scope whose suite ran (passed or
#   failed) gets a `stale declaration: <scope> <suite>` line, in SR_STALE and
#   below the summary table. A stale line never changes a result.
#
# Declarations (scripts/ci/declared-skips.tsv; its header has the format)
#   suite_run_declarations_load [<root>]
#       Read and check the table under <root> (default: the tree this library
#       sits in). A missing table declares nothing. Returns 2, naming the
#       row, on a row with an empty field, a column count other than four,
#       or a scope that is neither `check-skill:<skill>` nor the path of an
#       existing .list file under <root>; a launcher exits 2 on it.
#   suite_run_declared <scope> <suite> <reason>
#       Returns 0 when a row matches all three, 1 when none does, 2 when the
#       table is malformed. Loads the default table on first use.
#   suite_run_stale_lines <scope> <ran ids>
#       Print `stale declaration: <scope> <suite>` for each row of the scope
#       whose suite is one of <ran ids> (one per line).
#   suite_run_skip_decide <scope> <suite id> <reason>
#       The policy for one self-skipped suite, for a launcher with its own
#       loop (check-skill.sh, check-bash-floor.sh): SR_DECIDE is `declared`,
#       `fail` (CI set and not empty, no row) or `reported`. Returns 2 when
#       the table is malformed.
#
# Disabled cases and text
#   suite_run_disabled <log>
#       Print `<case-id><TAB><issue-ref>` for each `DISABLED <case-id>:
#       <issue-ref> <reason>` line of the log, colour codes stripped, whatever
#       the suite's result. _sr_finish counts them into the `disabled` column.
#   suite_run_clean <text>
#       Print the text safe for a summary or an `::error` line: escape
#       sequences and control characters dropped, a leading `::` (and the
#       blanks around it) removed, cut at 200 characters, then each `|`
#       escaped as `\|`.
#
# What the caller sets
#   SUITE_RUN_LABEL  the name the engine's own lines start with (suite-run)
#   SUITE_RUN_EXEC   the function that runs one suite, called with its name
#                    and command in a subshell whose stdout and stderr are the
#                    suite's log. The default runs the command with
#                    `bash -o pipefail -c`.
#                    It starts the suite's process through suite_run_direct.
#   SUITE_RUN_AFTER  a function called once a suite ends, with its name, exit
#                    code, log file and whether the log said `command not
#                    found` (0 or 1). A non-zero return fails the suite; it
#                    may set SUITE_RUN_WHY to the reason the annotation gives.
#
# One suite's report
#   Its whole output between `::group::<name>` and `::endgroup::`, printed
#   when it ends, so two suites' lines never mix. A suite fails when it exits
#   non-zero, or when its output says "command not found": a missing command
#   prints that and the suite carries on, so a case built on it can pass
#   having checked nothing (shirabe#1330). Each failed suite gets exactly one
#   `::error title=<name>::` line naming it and its exit code. Every suite
#   runs whatever the ones before it did.
#
#   Two more lines are printed as they happen, outside any group:
#     <label>: <UTC time> start <name>; running: <names>
#     <label>: <UTC time> end <name>, <result> in <n> s; running: <names>
#   `running` lists the suites running just after the event, or `none`, so
#   the last such line of a job cut off at its time limit names what it was
#   waiting for (shirabe#3231).
#
# What a suite starts with
#   The same as when it is run by hand, at any SUITE_JOBS, but for its stdin
#   and what the gh guard below changes (PATH, the GitHub tokens and
#   SHIRABE_TEST_REAL_GH):
#   - SIGINT and SIGQUIT at their default dispositions. Suites are background
#     jobs of the runner, and a bash without job control starts a background
#     command with both ignored. bash 3.2 and 5.3 pass the ignores on to what
#     that command starts (5.2 does not), and a process that starts with a
#     signal ignored can't trap it, so a suite that tests a script's SIGINT
#     handling failed under the runner alone. Nothing in bash 3.2 takes the
#     ignores back, so suite_run_direct starts the suite through the first of
#     `env --default-signal` (GNU coreutils 8.31) and `perl` this host has.
#     With neither (a busybox userland with no perl, say) the suite starts as
#     bash leaves it and the run says so once.
#   - every other signal as the runner has it: a CI step that starts the
#     runner with SIGPIPE ignored gets suites with SIGPIPE ignored, as a
#     direct run there would. That is why python3 is not a third way to reset
#     the two: it sets SIGPIPE and SIGXFSZ to ignore for itself as it starts,
#     so it can't tell what it was handed, and can only pass on an ignore the
#     runner didn't have or a default it didn't have either.
#   - the runner's process group. Job control (`set -m`) would also keep the
#     two signals, but gives each suite a group of its own, out of reach of a
#     caller that counts or signals the runner's group.
#   - stdin from /dev/null, whatever the runner's is: suites running at once
#     can't share one.
#
# The summary table
#   Columns `suite`, `result`, `seconds`, `disabled`; one row per queued
#   suite; a result is exactly `passed`, `failed`, `self-skipped`,
#   `self-skipped (declared)`, `skipped` or `not run`, and `disabled` is how
#   many DISABLED lines the suite printed (`-` for one that never ran). Under
#   it, one `self-skipped: <suite>: <reason>` line per suite that skipped
#   itself, then the `stale declaration:` lines of SR_STALE. It is appended
#   to the file GITHUB_STEP_SUMMARY names, or printed when that is unset.
#   suite_run_write_table <rows file> writes it from rows of
#   `<name><TAB><result><TAB><seconds>[<TAB><disabled>[<TAB><reason>]]` for a
#   caller with its own launcher; the reason is cleaned here.
#
# The runner environment
#   SUITE_JOBS    suites at once; default 1, which runs them in list order
#   SUITE_BASE    the 40-hex commit to diff against for path skipping
#   SUITE_EVENT   pr, push, schedule or dispatch; entries for other events
#                 are left out. Unset keeps every entry.
#   SUITE_READY   1 on a ready pull request; anything else skips `ready-only`
#   SUITE_SLICE   i/n, chosen by scripts/lib/suite-slice.sh
#   GITHUB_STEP_SUMMARY  where the table goes
#   SUITE_SIGNOFF and SUITE_SIGNOFF_*  scripts/run-suites.sh's local sign-off
#                 skipping (see its header); this library reads none of them
#   A suite is started with SUITE_JOBS, SUITE_BASE, SUITE_EVENT, SUITE_READY,
#   GITHUB_STEP_SUMMARY and the SUITE_SIGNOFF variables unset: a suite that
#   is itself a runner (a test of one, say) must not skip its fixtures on
#   this run's base or write its fixtures' table into this job's summary, and
#   no suite is handed the token the sign-off check reads with. SUITE_SLICE
#   is the caller's to unset, in its SUITE_RUN_EXEC.
#
# A suite list (scripts/ci/*.list), one entry per line:
#   <name> | <events> | <paths> | <flags> | <command>
#   name     unique in the file; letters, digits and `. _ / @ + -`
#   events   a comma-separated subset of pr, push, schedule, dispatch
#   paths    comma-separated globs, or `*`
#   flags    `-`, or a comma-separated subset of alone, ready-only
#   command  run with `bash -o pipefail -c`; it may hold `|` itself, and a
#            pipeline fails when any command of it does
#   Blank lines and lines starting with `#` are ignored.
#
# Path skipping
#   With SUITE_BASE set, an entry is skipped when none of its globs matches a
#   path of `git diff --name-only <base>...HEAD`. A glob's `*` crosses `/`,
#   so a glob matches at least what the same workflow path filter did. It
#   fails closed, skipping nothing and saying why, when the base is not a
#   40-hex commit this clone has, when the diff can't be computed (a shallow
#   clone), and when the change touches the list itself, this library, the
#   slice selector, a runner, scripts/ci/skill-paths.tsv, or a file under
#   .github/actions/ or .github/workflows/: a change to what decides or runs
#   the suites has to run all of them. An entry whose paths are `*` always
#   runs.
#
# The gh guard:
#   Tests don't depend on GitHub or on the caller's sign-in. Every suite the
#   engine starts begins with a `gh` first on PATH that records its arguments
#   and refuses, and with the GitHub tokens unset. A suite whose run left a
#   record fails, whatever its own exit status: a program under test can take
#   the refusal as "not signed in" and carry on. A suite with its own stand-in first on PATH never reaches
#   the recorder. One that needs the real gh runs the one at
#   SHIRABE_TEST_REAL_GH (its path, empty when there is none), with the reason
#   written beside the call. It signs in with gh's stored sign-in, or with a
#   token the person running it sets under a name that test chooses.
#   scripts/lib/cargo-test-runner.sh gives cargo's test programs the same guard.
#
#   scripts/check-skill.sh and scripts/check-bash-floor.sh have launchers of
#   their own and use the same guard; check-skill.sh runs its validate step and
#   its script cases under it too. skills/coordinate/scripts/run-tests.sh
#   replaces PATH, and keeps the recorder first on the one it makes.
#
#   What it doesn't cover: the guard sees only a `gh` found through the PATH it
#   set: not one named by its full path, nor one found on a PATH the test sets
#   itself.
#
#   suite_run_gh_recorder <dir>
#       Make the recorder, <dir>/gh, in a directory that doesn't exist yet, and
#       change nothing else: for a runner whose suites don't inherit this
#       shell's environment. Returns 1, with a reason on stderr, when it can't
#       be made or doesn't record.
#   suite_run_gh_guard <dir>
#       Make the recorder in <dir> and change this shell's environment as
#       above. SR_GH_DIR is <dir>, for a SUITE_RUN_EXEC that replaces PATH and
#       has to keep the recorder first on it. Returns 1 as
#       suite_run_gh_recorder does.
#   suite_run_gh_calls <dir>
#       Print the recorded calls, one `gh <arguments>` line each.
#
# bash 3.2 floor: no associative arrays, no mapfile, no `wait -n`, no
# `${var,,}`. Concurrency is a polling loop over the suites' status files.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "suite-run.sh is a library: source it from a runner" >&2
    exit 2
fi

SUITE_RUN_LIB_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# suite_skip_verdict and SUITE_SKIP_CODE. Without them no skip can be read,
# so a runner whose tree lacks the file stops here.
# shellcheck source=scripts/lib/suite-skip.sh
if ! . "$SUITE_RUN_LIB_DIR/suite-skip.sh"; then
    echo "suite-run.sh: cannot source $SUITE_RUN_LIB_DIR/suite-skip.sh" >&2
    return 2
fi

# The queue: parallel arrays indexed 0..SR_COUNT-1. SR_STATE is `pending`,
# `dropped` (left out by event or slice: not this run's, so not in the table),
# or a result.
SR_COUNT=0
SR_NAME=()
SR_FLAGS=()
SR_CMD=()
SR_EVENTS=()
SR_PATHS=()
SR_STATE=()
SR_RC=()
SR_SECS=()
SR_PID=()
SR_REASON=()
SR_DISABLED=()
SR_SKIP_FAIL=()
SR_RUNNING=""
SR_FAILED=""
SR_RAN=0
SR_SKIPPED=0
SR_SELF_SKIPPED=0
SR_TOTAL=0
SR_DIR=""
SR_STALE=""
SR_DECL=""
SR_DECL_LOADED=0
SUITE_RUN_WHY=""

_sr_label() { printf '%s' "${SUITE_RUN_LABEL:-suite-run}"; }

# _sr_trim <string>: SR_TRIM is the string without leading and trailing blanks.
_sr_trim() {
    local s=$1
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    SR_TRIM=$s
}

# _sr_has_flag <flags> <flag>
_sr_has_flag() {
    case ",$1," in *",$2,"*) return 0 ;; esac
    return 1
}

# _sr_subset <comma list> <allowed words>: every item is one of the words, and
# there is at least one.
_sr_subset() {
    local list=$1 allowed=" $2 " item old=$IFS n=0
    case "$list" in ""|,*|*,|*,,*) return 1 ;; esac
    IFS=,
    set -f
    for item in $list; do
        IFS=$old
        set +f
        n=$((n + 1))
        case "$allowed" in *" $item "*) ;; *) return 1 ;; esac
    done
    IFS=$old
    set +f
    [ "$n" -gt 0 ]
}

suite_run_add() {
    local i=$SR_COUNT
    SR_NAME[$i]=$1
    SR_FLAGS[$i]=$2
    SR_CMD[$i]=$3
    SR_EVENTS[$i]="pr,push,schedule,dispatch"
    SR_PATHS[$i]="*"
    SR_STATE[$i]=pending
    SR_RC[$i]=""
    SR_SECS[$i]=""
    SR_PID[$i]=""
    SR_REASON[$i]=""
    SR_DISABLED[$i]=""
    SR_SKIP_FAIL[$i]=""
    SR_COUNT=$((i + 1))
}

suite_run_load_list() {
    local file=$1 label line rest n=0 bad=0 f name events paths flags cmd i start=$SR_COUNT
    label=$(_sr_label)
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then
        echo "$label: $file is not a readable suite list" >&2
        return 2
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        line=${line%$'\r'}
        _sr_trim "$line"
        case "$SR_TRIM" in ""|"#"*) continue ;; esac
        rest=$SR_TRIM
        f=0
        while [ "$f" -lt 4 ]; do
            case "$rest" in
                *"|"*) ;;
                *) break ;;
            esac
            _sr_trim "${rest%%|*}"
            case "$f" in
                0) name=$SR_TRIM ;;
                1) events=$SR_TRIM ;;
                2) paths=$SR_TRIM ;;
                3) flags=$SR_TRIM ;;
            esac
            rest=${rest#*|}
            f=$((f + 1))
        done
        if [ "$f" -lt 4 ]; then
            echo "$label: $file:$n: not 'name | events | paths | flags | command'" >&2
            bad=1
            continue
        fi
        _sr_trim "$rest"
        cmd=$SR_TRIM
        case "$name" in
            ""|*[!A-Za-z0-9._/@+-]*)
                echo "$label: $file:$n: a name is letters, digits and . _ / @ + -" >&2
                bad=1
                continue
                ;;
        esac
        if ! _sr_subset "$events" "pr push schedule dispatch"; then
            echo "$label: $file:$n: $name: events are a comma-separated subset of pr, push, schedule, dispatch" >&2
            bad=1
            continue
        fi
        case "$paths" in
            ""|,*|*,|*,,*)
                echo "$label: $file:$n: $name: paths are comma-separated globs, or *" >&2
                bad=1
                continue
                ;;
        esac
        if [ "$flags" != "-" ] && ! _sr_subset "$flags" "alone ready-only"; then
            echo "$label: $file:$n: $name: flags are -, or a comma-separated subset of alone, ready-only" >&2
            bad=1
            continue
        fi
        if [ -z "$cmd" ]; then
            echo "$label: $file:$n: $name: no command" >&2
            bad=1
            continue
        fi
        i=$start
        while [ "$i" -lt "$SR_COUNT" ]; do
            if [ "${SR_NAME[$i]}" = "$name" ]; then
                echo "$label: $file:$n: the name $name is already on the list" >&2
                bad=1
                continue 2
            fi
            i=$((i + 1))
        done
        suite_run_add "$name" "$flags" "$cmd"
        SR_EVENTS[$((SR_COUNT - 1))]=$events
        SR_PATHS[$((SR_COUNT - 1))]=$paths
    done < "$file"
    if [ "$bad" = 0 ] && [ "$SR_COUNT" -eq "$start" ]; then
        echo "$label: $file holds no suite" >&2
        bad=1
    fi
    if [ "$bad" != 0 ]; then
        SR_COUNT=$start
        return 2
    fi
    return 0
}

# --- path skipping: begin ---
# Which entries a change skips, from here to the end mark. The job lookup of
# /work-on (skills/work-on/scripts/ci-argv-jobs.sh) judges a change by this
# rule, and counts the protected paths only for a tree whose text between the
# marks is the same as this one's (ccov_same_skipping, scripts/ci-coverage-lib.sh).
# The comparison sees nothing outside the marks: a change to what this text
# uses from elsewhere (_sr_trim, _sr_has_flag, the list's path run-suites.sh
# passes) that alters which entries are skipped has to change this text too.

# The paths a change to which disables skipping, from the repository root: the
# files, then the directories, each ending in `/`. The list itself is the one
# other such path.
SUITE_RUN_PROTECTED="scripts/lib/suite-run.sh scripts/lib/suite-slice.sh
scripts/lib/suite-skip.sh scripts/ci/declared-skips.tsv
scripts/run-suites.sh scripts/check-skill.sh scripts/check-bash-floor.sh
skills/coordinate/scripts/run-tests.sh scripts/ci/skill-paths.tsv"
SUITE_RUN_PROTECTED_DIRS=".github/actions/ .github/workflows/"

# _sr_protected <path> <list path>: the path is one a change to which has to
# run every suite.
_sr_protected() {
    local p=$1 q
    [ -n "$2" ] && [ "$p" = "$2" ] && return 0
    for q in $SUITE_RUN_PROTECTED; do
        [ "$p" = "$q" ] && return 0
    done
    for q in $SUITE_RUN_PROTECTED_DIRS; do
        case "$p" in "$q"*) return 0 ;; esac
    done
    return 1
}

# _sr_changed <root> <list path>: SR_CHANGED is the changed paths, one per
# line. Returns 1, having said why unless no base was given, when nothing may
# be skipped.
_sr_changed() {
    local root=$1 list=$2 base=${SUITE_BASE:-} label p
    label=$(_sr_label)
    SR_CHANGED=""
    [ -n "$base" ] || return 1
    case "$base" in
        *[!0-9a-f]*)
            echo "$label: nothing is skipped: SUITE_BASE is not a 40-hex commit"
            return 1
            ;;
    esac
    if [ "${#base}" -ne 40 ]; then
        echo "$label: nothing is skipped: SUITE_BASE is not a 40-hex commit"
        return 1
    fi
    if ! git -C "$root" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; then
        echo "$label: nothing is skipped: this clone has no commit $base"
        return 1
    fi
    if ! SR_CHANGED=$(git -C "$root" diff --name-only --no-renames "$base...HEAD" 2>/dev/null); then
        SR_CHANGED=""
        echo "$label: nothing is skipped: the diff from $base can't be computed"
        return 1
    fi
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        if _sr_protected "$p" "$list"; then
            echo "$label: nothing is skipped: the change touches $p"
            return 1
        fi
    done <<EOF
$SR_CHANGED
EOF
    return 0
}

# _sr_reached <globs>: one of the comma-separated globs matches a changed path.
_sr_reached() {
    local globs=$1 glob p old=$IFS
    IFS=,
    set -f
    for glob in $globs; do
        IFS=$old
        set +f
        _sr_trim "$glob"
        glob=$SR_TRIM
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            # Unquoted on purpose: the glob is the pattern.
            # shellcheck disable=SC2254
            case "$p" in $glob) return 0 ;; esac
        done <<EOF
$SR_CHANGED
EOF
    done
    IFS=$old
    set +f
    return 1
}

suite_run_select() {
    local root=$1 list=$2 label i names="" kept rc can_skip=0
    label=$(_sr_label)
    case "${SUITE_EVENT:-}" in
        ""|pr|push|schedule|dispatch) ;;
        *)
            echo "$label: SUITE_EVENT=$SUITE_EVENT is not pr, push, schedule or dispatch" >&2
            return 2
            ;;
    esac
    i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        if [ -n "${SUITE_EVENT:-}" ] && ! _sr_has_flag "${SR_EVENTS[$i]}" "$SUITE_EVENT"; then
            SR_STATE[$i]=dropped
        else
            names="$names${SR_NAME[$i]}
"
        fi
        i=$((i + 1))
    done
    if [ -z "$names" ]; then
        echo "$label: no suite on the list runs on ${SUITE_EVENT:-this event}"
        return 0
    fi
    if [ -n "${SUITE_SLICE:-}" ]; then
        rc=0
        kept=$(printf '%s' "$names" | bash "$SUITE_RUN_LIB_DIR/suite-slice.sh" "$label") || rc=$?
        [ "$rc" = 0 ] || return 2
        i=0
        while [ "$i" -lt "$SR_COUNT" ]; do
            if [ "${SR_STATE[$i]}" = pending ] && ! grep -Fqx -- "${SR_NAME[$i]}" <<<"$kept"; then
                SR_STATE[$i]=dropped
            fi
            i=$((i + 1))
        done
    fi
    _sr_changed "$root" "$list" && can_skip=1
    i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        if [ "${SR_STATE[$i]}" = pending ]; then
            if _sr_has_flag "${SR_FLAGS[$i]}" ready-only && [ "${SUITE_READY:-}" != 1 ]; then
                SR_STATE[$i]=skipped
                echo "$label: skipped ${SR_NAME[$i]} (ready-only, and SUITE_READY is not 1)"
            elif [ "$can_skip" = 1 ] && [ "${SR_PATHS[$i]}" != "*" ] && ! _sr_reached "${SR_PATHS[$i]}"; then
                SR_STATE[$i]=skipped
                echo "$label: skipped ${SR_NAME[$i]} (no changed path matches ${SR_PATHS[$i]})"
            fi
        fi
        i=$((i + 1))
    done
    return 0
}

# --- path skipping: end ---

# _sr_direct_probe: SR_DIRECT is the program suite_run_direct resets the two
# signals with: env, perl, or none. Probed once, in the runner, so every
# suite's subshell has the answer. Both programs change the two signals and
# no other; a program that changes another as it starts (python3) is not one
# to add here.
SR_DIRECT=""
_sr_direct_probe() {
    [ -z "$SR_DIRECT" ] || return 0
    if env --default-signal=INT,QUIT true >/dev/null 2>&1; then
        SR_DIRECT="env"
    elif perl -e 'exit 0' >/dev/null 2>&1; then
        SR_DIRECT=perl
    else
        SR_DIRECT=none
    fi
}

# suite_run_direct <command>...: the command, an external program and its
# arguments, with SIGINT and SIGQUIT at their defaults and every other signal
# as this shell has it (the header's "What a suite starts with").
suite_run_direct() {
    _sr_direct_probe
    case "$SR_DIRECT" in
        env) env --default-signal=INT,QUIT "$@" ;;
        perl) perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec { $ARGV[0] } @ARGV; exit 127' -- "$@" ;;
        *) "$@" ;;
    esac
}

# The default SUITE_RUN_EXEC: the command through `bash -o pipefail -c`, with
# the runner's slice unset so a command that is itself a runner slices nothing
# twice. pipefail, because a list's command may hold `|`: without it
# `bash a_test.sh | tee log` exits as tee did, and a failed suite is reported
# as passed.
suite_run_exec_default() {
    suite_run_direct env -u SUITE_SLICE -u SUITE_SLICE_COSTS bash -o pipefail -c "$2"
}

suite_run_gh_recorder() {
    local dir=$1
    if ! mkdir "$dir" || ! : > "$dir/calls"; then
        echo "gh guard: cannot write in $dir" >&2
        return 1
    fi
    # The recorder finds its record beside itself, so a test that clears its
    # environment but keeps PATH is still recorded. Builtins only: PATH may
    # hold nothing else.
    cat > "$dir/gh" <<'EOF_GH'
#!/bin/sh
printf '%s\n' "gh $*" >> "${0%/*}/calls"
echo "gh guard: a test reached the real gh; give it a stand-in" >&2
exit 97
EOF_GH
    chmod +x "$dir/gh"
    "$dir/gh" probe 2>/dev/null
    if [ "$(cat "$dir/calls")" != "gh probe" ] || ! : > "$dir/calls"; then
        echo "gh guard: the recorder in $dir does not record" >&2
        return 1
    fi
}

suite_run_gh_guard() {
    local dir=$1 real
    suite_run_gh_recorder "$dir" || return 1
    # Under another guard the first gh on PATH is that guard's recorder, so
    # the path it exported stands.
    if [ -z "${SHIRABE_TEST_REAL_GH+set}" ]; then
        real=$(type -P gh) || real=""
        export SHIRABE_TEST_REAL_GH="$real"
    fi
    unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
    export PATH="$dir:$PATH"
    SR_GH_DIR=$dir
}

suite_run_gh_calls() {
    [ ! -s "$1/calls" ] || cat "$1/calls"
}

# _sr_launch <index>: start one suite in the background. Its status file
# appears whole (written, then renamed), so a reader never takes a suite as
# finished before its status is there. SECONDS, not `date`: the wrapper needs
# no command a restricted PATH might lack. This subshell is the background
# command bash starts with SIGINT and SIGQUIT ignored; the suite gets them
# back from suite_run_direct, in the function that starts it.
_sr_launch() {
    local i=$1 fn=${SUITE_RUN_EXEC:-suite_run_exec_default}
    : > "$SR_DIR/$i.log"
    (
        unset SUITE_JOBS SUITE_BASE SUITE_EVENT SUITE_READY GITHUB_STEP_SUMMARY
        unset SUITE_SIGNOFF SUITE_SIGNOFF_SHA SUITE_SIGNOFF_BASE SUITE_SIGNOFF_TOKEN SUITE_SIGNOFF_REPO
        started=$SECONDS
        if suite_run_gh_guard "$SR_DIR/$i.gh" >"$SR_DIR/$i.log" 2>&1; then
            "$fn" "${SR_NAME[$i]}" "${SR_CMD[$i]}" </dev/null >"$SR_DIR/$i.log" 2>&1
            rc=$?
        else
            rc=1
        fi
        echo $((SECONDS - started)) > "$SR_DIR/$i.secs"
        echo "$rc" > "$SR_DIR/$i.rc.tmp" && mv "$SR_DIR/$i.rc.tmp" "$SR_DIR/$i.rc"
    ) &
    SR_PID[$i]=$!
    SR_RUNNING="$SR_RUNNING $i"
    _sr_event "start ${SR_NAME[$i]}"
}

# _sr_event <text>: print one start or end line. A suite in SR_RUNNING whose
# state is no longer `pending` has been reported, and only waits for
# _sr_collect to drop it. Without a `date` the line goes out without a time.
_sr_event() {
    local i now names=""
    now=$(date -u +%H:%M:%SZ 2>/dev/null)
    for i in $SR_RUNNING; do
        [ "${SR_STATE[$i]}" = pending ] || continue
        names="$names${names:+, }${SR_NAME[$i]}"
    done
    echo "$(_sr_label): ${now:+$now }$1; running: ${names:-none}"
}

# _sr_title <name>: the name as an annotation's title property, where GitHub
# reads `%`, `:` and `,` as syntax.
_sr_title() {
    local s=$1
    s=${s//%/%25}
    s=${s//:/%3A}
    s=${s//,/%2C}
    printf '%s' "$s"
}

# _sr_finish <index>: print one ended suite's report and record its result.
_sr_finish() {
    local i=$1 label name log rc="" secs="" bad=0 cnf=0 why="" self=0 reason="" dis id ref n=0
    label=$(_sr_label)
    name=${SR_NAME[$i]}
    log="$SR_DIR/$i.log"
    [ -f "$SR_DIR/$i.rc" ] && read -r rc < "$SR_DIR/$i.rc"
    [ -f "$SR_DIR/$i.secs" ] && read -r secs < "$SR_DIR/$i.secs"
    echo "::group::$name"
    cat "$log"
    # A log that doesn't end in a newline would glue its last line to the
    # group's end marker.
    [ -z "$(tail -c 1 "$log")" ] || echo
    echo "::endgroup::"
    if [ -z "$rc" ]; then
        # The wrapper died before it could write a status: a failure, never a
        # gap in the report.
        rc="unknown"
        bad=1
        why="no exit status was recorded"
        echo "$label: $name ended with no exit status recorded"
    elif [ "$rc" != 0 ]; then
        # A suite that skipped itself, read before the failure branch: an 87
        # with its reason line is a skip, and anything else non-zero, an 87
        # with no reason line included, is a failure.
        suite_skip_verdict "$rc" "$log"
        if [ "$SUITE_SKIP_RESULT" = self-skipped ]; then
            self=1
            reason=$SUITE_SKIP_REASON
            echo "$label: $name skipped itself: $(suite_run_clean "$reason")"
        else
            bad=1
            echo "$label: $name exited $rc"
            if [ "$rc" = "$SUITE_SKIP_CODE" ]; then
                why="it exited $SUITE_SKIP_CODE with no SUITE-SKIPPED: line"
            fi
        fi
    fi
    # DISABLED lines count whatever the result, a skip's included.
    dis=$(suite_run_disabled "$log")
    if [ -n "$dis" ]; then
        while IFS='	' read -r id ref; do
            [ -n "$id" ] || continue
            n=$((n + 1))
            echo "$label: $name: disabled $(suite_run_clean "$id") ($(suite_run_clean "$ref"))"
        done <<EOF
$dis
EOF
    fi
    SR_DISABLED[$i]=$n
    if grep -q 'command not found' "$log"; then
        cnf=1
        bad=1
        why="its output says \"command not found\""
        echo "$label: $name ran a command that isn't on PATH:"
        grep 'command not found' "$log" | sed 's/^/    /'
    fi
    if [ -s "$SR_DIR/$i.gh/calls" ]; then
        bad=1
        why="it reached the real gh"
        echo "$label: $name reached the real gh; give it a stand-in (the gh guard, scripts/lib/suite-run.sh):"
        suite_run_gh_calls "$SR_DIR/$i.gh" | sed 's/^/    /'
    fi
    if [ -n "${SUITE_RUN_AFTER:-}" ]; then
        SUITE_RUN_WHY=""
        if ! "$SUITE_RUN_AFTER" "$name" "$rc" "$log" "$cnf"; then
            bad=1
            [ -z "$SUITE_RUN_WHY" ] || why=$SUITE_RUN_WHY
        fi
    fi
    SR_RC[$i]=$rc
    SR_SECS[$i]=${secs:-0}
    if [ "$bad" = 1 ]; then
        SR_STATE[$i]=failed
        echo "::error title=$(_sr_title "$name")::$name exited $rc${why:+; $why}"
    elif [ "$self" = 1 ]; then
        SR_STATE[$i]=self-skipped
        SR_REASON[$i]=$reason
    else
        SR_STATE[$i]=passed
    fi
    _sr_event "end $name, ${SR_STATE[$i]} in ${secs:-?} s"
}

# _sr_collect: report every running suite that has ended.
_sr_collect() {
    local i rest=""
    for i in $SR_RUNNING; do
        if [ -f "$SR_DIR/$i.rc" ]; then
            wait "${SR_PID[$i]}" 2>/dev/null
            _sr_finish "$i"
        elif ! kill -0 "${SR_PID[$i]}" 2>/dev/null; then
            # Gone with no status file, unless it landed between the two
            # checks; _sr_finish reads whichever is true.
            wait "${SR_PID[$i]}" 2>/dev/null
            _sr_finish "$i"
        else
            rest="$rest $i"
        fi
    done
    SR_RUNNING=$rest
}

# _sr_running: how many suites are running.
_sr_running() {
    # shellcheck disable=SC2086
    set -- $SR_RUNNING
    echo "$#"
}

suite_run_execute() {
    local label jobs=${SUITE_JOBS:-1} i
    label=$(_sr_label)
    case "$jobs" in
        ""|*[!0-9]*|0*)
            echo "$label: SUITE_JOBS=$jobs is not a whole number above 0" >&2
            return 2
            ;;
    esac
    SR_DIR=$(mktemp -d "${TMPDIR:-/tmp}/suite-run.XXXXXX") || {
        echo "$label: no temporary directory" >&2
        return 2
    }
    SR_RUNNING=""
    _sr_direct_probe
    if [ "$SR_DIRECT" = none ]; then
        echo "$label: no env --default-signal or perl here: a suite starts with SIGINT and SIGQUIT as this bash leaves them for a background command" >&2
    fi
    # The concurrent batch. With one job at a time each suite is waited for,
    # so a serial run pays no polling delay and keeps list order.
    i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        if [ "${SR_STATE[$i]}" = pending ] && ! _sr_has_flag "${SR_FLAGS[$i]}" alone; then
            if [ "$jobs" = 1 ]; then
                _sr_launch "$i"
                wait "${SR_PID[$i]}" 2>/dev/null
                _sr_collect
            else
                while [ "$(_sr_running)" -ge "$jobs" ]; do
                    sleep 0.1
                    _sr_collect
                done
                _sr_launch "$i"
            fi
        fi
        i=$((i + 1))
    done
    while [ "$(_sr_running)" -gt 0 ]; do
        sleep 0.1
        _sr_collect
    done
    # The `alone` entries, after the batch, one at a time in list order.
    i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        if [ "${SR_STATE[$i]}" = pending ]; then
            _sr_launch "$i"
            wait "${SR_PID[$i]}" 2>/dev/null
            _sr_collect
        fi
        i=$((i + 1))
    done
    rm -rf "$SR_DIR"
    SR_DIR=""
    _sr_count
    [ -z "$SR_FAILED" ]
}

# _sr_count: SR_FAILED, SR_RAN, SR_SKIPPED and SR_TOTAL from the queue.
_sr_count() {
    local i=0
    SR_FAILED=""
    SR_RAN=0
    SR_SKIPPED=0
    SR_SELF_SKIPPED=0
    SR_TOTAL=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        case "${SR_STATE[$i]}" in
            dropped) ;;
            passed) SR_RAN=$((SR_RAN + 1)); SR_TOTAL=$((SR_TOTAL + 1)) ;;
            failed)
                SR_RAN=$((SR_RAN + 1))
                SR_TOTAL=$((SR_TOTAL + 1))
                SR_FAILED="$SR_FAILED${SR_FAILED:+ }${SR_NAME[$i]}"
                ;;
            self-skipped|"self-skipped (declared)")
                SR_RAN=$((SR_RAN + 1))
                SR_TOTAL=$((SR_TOTAL + 1))
                SR_SELF_SKIPPED=$((SR_SELF_SKIPPED + 1))
                if [ "${SR_SKIP_FAIL[$i]:-}" = 1 ]; then
                    SR_FAILED="$SR_FAILED${SR_FAILED:+ }${SR_NAME[$i]}"
                fi
                ;;
            skipped) SR_SKIPPED=$((SR_SKIPPED + 1)); SR_TOTAL=$((SR_TOTAL + 1)) ;;
            *) SR_TOTAL=$((SR_TOTAL + 1)) ;;
        esac
        i=$((i + 1))
    done
}

suite_run_mark_not_run() {
    local i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        [ "${SR_STATE[$i]}" = dropped ] || SR_STATE[$i]="not run"
        i=$((i + 1))
    done
    _sr_count
}

# _sr_descendants <pid>...: every process below the given ones.
_sr_descendants() {
    ps -A -o pid= -o ppid= 2>/dev/null | awk -v roots="$*" '
        BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) under[r[i]] = 1 }
        { pid[NR] = $1; par[NR] = $2 }
        END {
            do {
                grew = 0
                for (i = 1; i <= NR; i++)
                    if (!(pid[i] in under) && (par[i] in under)) { under[pid[i]] = 1; out[pid[i]] = 1; grew = 1 }
            } while (grew)
            for (p in out) print p
        }'
}

# The lines that say a test failed, for a suite that was stopped and so has no
# exit status to go by. VL_FAILURE_RE in
# skills/work-on/scripts/verification-lib.sh is the same pattern, and says what
# it covers; verification-lib_test.sh fails when the two differ.
SUITE_RUN_FAILURE_RE='^[[:space:]]*('$'\033''\[[0-9;]*m)*(FAIL|not ok)([^A-Za-z]|$)'
SUITE_RUN_FAILURE_RE=$SUITE_RUN_FAILURE_RE'|^[[:space:]]*--- FAIL: |^\{.*"Action":"fail"|^\{.*"Output":"[[:space:]]*--- FAIL: '
SUITE_RUN_FAILURE_RE=$SUITE_RUN_FAILURE_RE'|^test .+ \.\.\. ('$'\033''\[[0-9;]*m)*FAILED|^test result: ('$'\033''\[[0-9;]*m)*FAILED'
SUITE_RUN_FAILURE_RE=$SUITE_RUN_FAILURE_RE'|^error: test failed|^error: could not compile|^::error title='

suite_run_failure_lines() {
    LC_ALL=C grep -aE "$SUITE_RUN_FAILURE_RE" "$1" 2>/dev/null | head -n 20
}

# The line suite_run_stop and check-skill.sh print for a suite that had failed
# before a stop; change them together. VL_FAILED_BEFORE_STOP_RE in the same
# library is the same pattern, under the same test.
SUITE_RUN_FAILED_BEFORE_STOP_RE='^[[:space:]]*FAIL: .*; had failed before the stop\)$'
suite_run_failed_before_stop() {
    LC_ALL=C grep -qaE "$SUITE_RUN_FAILED_BEFORE_STOP_RE" "$1" 2>/dev/null
}

# _sr_stop_report [late]: name each running suite that had already failed, by a
# failure line in its output or by an exit status nobody had collected yet; a
# signal's status is the stop's. With `late`, after the suites were sent TERM,
# only a nested runner's own report counts.
_sr_stop_report() {
    local i log rc lines how
    for i in $SR_RUNNING; do
        [ "${SR_STATE[$i]}" != failed ] || continue
        if [ "${1:-}" = late ]; then
            suite_run_failed_before_stop "$SR_DIR/$i.log" || continue
        fi
        log="$SR_DIR/$i.log"
        rc=""
        [ ! -f "$SR_DIR/$i.rc" ] || read -r rc < "$SR_DIR/$i.rc"
        case "$rc" in
            0|"$SUITE_SKIP_CODE") continue ;;
            129|130|137|143) rc="" ;;
        esac
        lines=$(suite_run_failure_lines "$log")
        [ -n "$rc$lines" ] || continue
        how="still running"
        [ -z "$rc" ] || how="exited $rc"
        echo "FAIL: ${SR_NAME[$i]} ($how; had failed before the stop)"
        [ -z "$lines" ] || printf '%s\n' "$lines" | sed 's/^/    /'
        SR_STATE[$i]=failed
        SR_SECS[$i]=-
    done
}

suite_run_stop() {
    local i pids="" below
    [ -z "$SR_DIR" ] || _sr_stop_report
    for i in $SR_RUNNING; do
        pids="$pids ${SR_PID[$i]}"
    done
    if [ -n "$pids" ]; then
        # shellcheck disable=SC2086
        below=$(_sr_descendants $pids)
        # shellcheck disable=SC2086
        kill $pids $below 2>/dev/null || true
        if [ -n "$SR_DIR" ]; then
            sleep 0.2
            _sr_stop_report late
        fi
    fi
    SR_RUNNING=""
    [ -z "$SR_DIR" ] || rm -rf "$SR_DIR"
    SR_DIR=""
    return 0
}

# suite_run_write_table <rows file>: the summary table, from rows of
# `<name><TAB><result><TAB><seconds>[<TAB><disabled>[<TAB><reason>]]`. A `|`
# in a name is escaped, since it would end the cell. Under the table, a
# `self-skipped: <name>: <reason>` line for each row with a reason, the
# reason cleaned, then SR_STALE's lines. Appended to GITHUB_STEP_SUMMARY's
# file when SUITE_RUN_SUMMARY_FILE or that variable names one, else printed.
suite_run_write_table() {
    local rows=$1 dest=${SUITE_RUN_SUMMARY_FILE:-${GITHUB_STEP_SUMMARY:-}} table name reason extra="" skips
    table=$(awk -F'\t' '
        BEGIN { print ""; print "| suite | result | seconds | disabled |"; print "|---|---|---|---|" }
        NF >= 2 { gsub(/\|/, "\\|", $1); printf "| %s | %s | %s | %s |\n", $1, $2, ($3 == "" ? "-" : $3), ((NF < 4 || $4 == "") ? "-" : $4) }' "$rows")
    skips=$(awk -F'\t' 'NF >= 5 && $5 != "" { print $1 "\t" $5 }' "$rows")
    while IFS='	' read -r name reason; do
        [ -n "$reason" ] || continue
        extra="${extra}self-skipped: $(suite_run_clean "$name"): $(suite_run_clean "$reason")
"
    done <<EOF
$skips
EOF
    [ -z "$SR_STALE" ] || extra="$extra$SR_STALE
"
    if [ -n "$extra" ]; then
        table="$table

${extra%
}"
    fi
    if [ -n "$dest" ]; then
        printf '%s\n' "$table" >> "$dest" 2>/dev/null || printf '%s\n' "$table"
    else
        printf '%s\n' "$table"
    fi
    return 0
}

suite_run_summary() {
    local i=0 rows secs
    rows=$(mktemp "${TMPDIR:-/tmp}/suite-run-rows.XXXXXX") || {
        echo "$(_sr_label): no temporary file for the summary" >&2
        return 0
    }
    while [ "$i" -lt "$SR_COUNT" ]; do
        case "${SR_STATE[$i]}" in
            dropped) ;;
            passed|failed)
                printf '%s\t%s\t%s\t%s\n' "${SR_NAME[$i]}" "${SR_STATE[$i]}" "${SR_SECS[$i]}" \
                    "${SR_DISABLED[$i]:-0}" >> "$rows"
                ;;
            self-skipped|"self-skipped (declared)")
                # The reason is one line (suite_skip_verdict reads one); a tab
                # in it becomes a space, so the row keeps five fields. The
                # table's writer cleans it.
                printf '%s\t%s\t%s\t%s\t%s\n' "${SR_NAME[$i]}" "${SR_STATE[$i]}" "${SR_SECS[$i]}" \
                    "${SR_DISABLED[$i]:-0}" "$(printf '%s' "${SR_REASON[$i]}" | tr '\t' ' ')" >> "$rows"
                ;;
            pending)
                # Queued and never run (the run was stopped): not a pass.
                printf '%s\tnot run\t-\n' "${SR_NAME[$i]}" >> "$rows"
                ;;
            *)
                secs=-
                printf '%s\t%s\t%s\n' "${SR_NAME[$i]}" "${SR_STATE[$i]}" "$secs" >> "$rows"
                ;;
        esac
        i=$((i + 1))
    done
    suite_run_write_table "$rows"
    rm -f "$rows"
    return 0
}

# suite_run_clean <text>: see the header ("Disabled cases and text").
suite_run_clean() {
    local s esc
    esc=$(printf '\033')
    s=$(printf '%s' "$1" | sed -e "s/${esc}\[[0-9;?]*[A-Za-z]//g" | tr -d '\000-\037\177')
    # A leading `::`, with any blanks before, between or after it, would make
    # the line a workflow command; every leading colon and blank goes.
    s=${s#"${s%%[!:[:space:]]*}"}
    s=${s:0:200}
    printf '%s' "$s" | sed 's/|/\\|/g'
}

# suite_run_disabled <log>: see the header ("Disabled cases and text").
suite_run_disabled() {
    local esc
    [ -f "$1" ] || return 0
    esc=$(printf '\033')
    sed -e "s/${esc}\[[0-9;]*[A-Za-z]//g" -e 's/\r$//' "$1" 2>/dev/null \
        | awk '/^DISABLED [^ :]+: [^ ]+/ { id = $2; sub(/:$/, "", id); print id "\t" $3 }'
    return 0
}

# The table of declared skips (its header has the format). SR_DECL holds its
# rows once loaded, `<scope><TAB><suite><TAB><expected reason>` per line.
SUITE_RUN_DECLARATIONS="scripts/ci/declared-skips.tsv"

# suite_run_declarations_load [<root>]: see the header ("Declarations").
suite_run_declarations_load() {
    local root=${1:-} label table parsed kind n scope suite reason f bad=0 rows=""
    label=$(_sr_label)
    [ -n "$root" ] || root=$(cd "$SUITE_RUN_LIB_DIR/../.." && pwd)
    table="$root/$SUITE_RUN_DECLARATIONS"
    SR_DECL=""
    SR_DECL_LOADED=1
    [ -f "$table" ] || return 0
    # awk, not `read`: with a tab in IFS, bash's read joins two tabs into
    # one separator and an empty field would vanish unseen.
    parsed=$(awk -F'\t' '
        { sub(/\r$/, "") }
        /^[[:space:]]*(#|$)/ { next }
        NF != 4 { print "cols\t" NR "\t" NF; next }
        {
            for (f = 1; f <= 4; f++) {
                v = $f; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
                if (v == "") { print "empty\t" NR "\t" f; next }
            }
            print "ok\t" NR "\t" $1 "\t" $2 "\t" $3
        }' "$table") || {
        echo "$label: $SUITE_RUN_DECLARATIONS: cannot be read" >&2
        return 2
    }
    while IFS='	' read -r kind n scope suite reason; do
        [ -n "$kind" ] || continue
        f="$SUITE_RUN_DECLARATIONS:$n: $(sed -n "${n}p" "$table" | tr '\t' ' ')"
        case "$kind" in
            cols)
                echo "$label: $f: a row has four tab-separated fields, this one has $scope" >&2
                bad=1
                continue
                ;;
            empty)
                echo "$label: $f: field $scope is empty" >&2
                bad=1
                continue
                ;;
        esac
        case "$scope" in
            check-skill:*)
                if ! grep -Eqx '[a-z0-9][a-z0-9-]*' <<<"${scope#check-skill:}"; then
                    echo "$label: $f: check-skill:<skill> names no skill" >&2
                    bad=1
                    continue
                fi
                ;;
            /*|*..*|*[!A-Za-z0-9._/@+-]*)
                echo "$label: $f: the scope is a list's path from the repository root, or check-skill:<skill>" >&2
                bad=1
                continue
                ;;
            *.list)
                if [ ! -f "$root/$scope" ]; then
                    echo "$label: $f: the scope names no existing list" >&2
                    bad=1
                    continue
                fi
                ;;
            *)
                echo "$label: $f: the scope names no existing list" >&2
                bad=1
                continue
                ;;
        esac
        rows="$rows$scope	$suite	$reason
"
    done <<EOF
$parsed
EOF
    if [ "$bad" != 0 ]; then
        SR_DECL=""
        return 2
    fi
    SR_DECL=$rows
    return 0
}

# suite_run_declared <scope> <suite> <reason>: see the header.
suite_run_declared() {
    local scope suite reason rc
    if [ "$SR_DECL_LOADED" != 1 ]; then
        rc=0
        suite_run_declarations_load || rc=$?
        [ "$rc" = 0 ] || return 2
    fi
    while IFS='	' read -r scope suite reason; do
        [ -n "$scope" ] || continue
        [ "$scope" = "$1" ] && [ "$suite" = "$2" ] || continue
        case "$3" in "$reason"*) return 0 ;; esac
    done <<EOF
$SR_DECL
EOF
    return 1
}

# suite_run_stale_lines <scope> <ran ids>: see the header.
suite_run_stale_lines() {
    local scope suite reason
    [ -n "$1" ] || return 0
    while IFS='	' read -r scope suite reason; do
        [ -n "$scope" ] && [ "$scope" = "$1" ] || continue
        if grep -Fqx -- "$suite" <<<"$2"; then
            printf 'stale declaration: %s %s\n' "$(suite_run_clean "$scope")" "$(suite_run_clean "$suite")"
        fi
    done <<EOF
$SR_DECL
EOF
    return 0
}

# suite_run_skip_decide <scope> <id> <reason>: how one self-skipped suite
# stands, as SR_DECIDE: `declared`, `fail` (CI is set and not empty, and no
# row declares it) or `reported`. Returns 2 when the table is malformed.
suite_run_skip_decide() {
    local rc=0
    SR_DECIDE=reported
    if [ -n "$1" ]; then
        suite_run_declared "$1" "$2" "$3" || rc=$?
        [ "$rc" != 2 ] || return 2
        if [ "$rc" = 0 ]; then
            SR_DECIDE=declared
            return 0
        fi
    fi
    [ -z "${CI:-}" ] || SR_DECIDE=fail
    return 0
}

# suite_run_route_line <label> <scope> <suite id>: the way past an undeclared
# skip under CI, printed under its failure line. With a scope, a row of the
# declarations naming the scope, the suite, the expected reason and why; with
# none (several suites in one nested run), an entry of the suite's own, since
# no row can declare a skip that has no scope.
suite_run_route_line() {
    if [ -n "$2" ]; then
        echo "$1: if CI is expected to skip it, add a row to $SUITE_RUN_DECLARATIONS, four tab-separated fields: the scope ($2), the suite ($3), the expected reason (the start of its SUITE-SKIPPED: reason) and why CI is expected to skip it"
    else
        echo "$1: this run has no scope, so no row of $SUITE_RUN_DECLARATIONS can declare it; if CI is expected to skip it, give the suite a list entry or a run of its own and declare it there"
    fi
}

# suite_run_skip_policy <scope> [<id prefix>]: see the header.
suite_run_skip_policy() {
    local scope=$1 prefix=${2:-} label i=0 name why ran="" rc
    label=$(_sr_label)
    SR_STALE=""
    while [ "$i" -lt "$SR_COUNT" ]; do
        name=${SR_NAME[$i]}
        case "${SR_STATE[$i]}" in
            self-skipped)
                why=$(suite_run_clean "${SR_REASON[$i]}")
                rc=0
                suite_run_skip_decide "$scope" "$prefix$name" "${SR_REASON[$i]}" || rc=$?
                [ "$rc" = 0 ] || return 2
                case "$SR_DECIDE" in
                    declared)
                        SR_STATE[$i]="self-skipped (declared)"
                        echo "$label: $name: self-skipped (declared): $why"
                        ;;
                    fail)
                        SR_SKIP_FAIL[$i]=1
                        echo "$label: $name skipped itself, CI is set, and no row of $SUITE_RUN_DECLARATIONS declares it${scope:+ for $scope}"
                        suite_run_route_line "$label" "$scope" "$prefix$name"
                        echo "::error title=$(_sr_title "$name")::$name skipped itself under CI with no declaration: ${why//%/%25}"
                        ;;
                    *)
                        echo "$label: $name skipped itself (reported, not failed: CI is unset or empty): $why"
                        ;;
                esac
                ;;
            passed|failed)
                ran="$ran$prefix$name
"
                ;;
        esac
        i=$((i + 1))
    done
    SR_STALE=$(suite_run_stale_lines "$scope" "$ran")
    [ -z "$SR_STALE" ] || printf '%s\n' "$SR_STALE"
    _sr_count
    return 0
}

# suite_run_pass_up: see the header.
suite_run_pass_up() {
    local i=0 last=""
    [ -z "$SR_FAILED" ] || return 1
    while [ "$i" -lt "$SR_COUNT" ]; do
        case "${SR_STATE[$i]}" in
            self-skipped|"self-skipped (declared)") last=$i ;;
        esac
        i=$((i + 1))
    done
    [ -n "$last" ] || return 1
    printf 'SUITE-SKIPPED: %s\n' "$(suite_run_clean "${SR_REASON[$last]}")"
    return 0
}
