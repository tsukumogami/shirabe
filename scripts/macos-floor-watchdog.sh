#!/usr/bin/env bash
# macos-floor-watchdog.sh -- notice a day with no completed macOS floor run
# on main, flag it on a tracking issue, and dispatch a floor run to replace it.
#
# macos-floor.yml runs on main from a daily schedule, and GitHub fires
# schedules late or, under load, not at all: this repository's scheduled runs
# have started between 49 minutes and over seven hours after their cron
# (shirabe#993). A red floor run files an issue on its own, but a run that
# never happens files nothing, so macos-floor-watchdog.yml runs this on a cron
# of its own and on every push to main.
#
# It reads the floor runs on main and takes the newest one titled
# "macOS floor on main" (the scheduled run, and a dispatch on main) that
# finished with a verdict. A run that ended success is one. A run that ended
# failure or cancelled is one only when scripts/macos-floor-verdict.sh calls
# it red: every suite ran and at least one failed. GitHub ends a job that hit
# its time limit as cancelled, and so its run; the verdict script tells that
# job from one that was cancelled earlier, and counts its suite as failed. A
# run with a suite that was not run (its job never got a runner, or was
# cancelled before its time limit) is not the floor's word on main, and
# neither is a cancelled run with no failed suite, or a run that ended any
# other way. Who cancelled a run doesn't matter: once every suite has
# answered and one failed, it is red.
#
# When the verdict of one of those runs can't be read, the pass tries again
# after each of WATCHDOG_READ_DELAYS, so that a short failure at GitHub
# doesn't turn a push to main red, which a release from it would stop on. A
# run still unreadable after that ends the pass: it says which run and what it
# couldn't read, and exits 1 without writing anything. The run may be red, so
# an older one must not make the floor current or close the issue, and no run
# is started in its place. The next pass reads it again.
# This holds until STALE_HOURS after the run finished. From then on it
# couldn't make the floor current whatever it says, so it is skipped with a
# warning, and a run that never becomes readable can't stop the watchdog for
# good.
#
# The newest completed run titled "macOS floor on main" gets one more try
# when it ended failure on its first attempt with no failed suite and at
# least one not run: the watchdog asks GitHub to re-run that run's failed
# jobs, once, however old the run is. A run with a failed suite is never
# re-run, and neither is a run already on a later attempt. Nothing is re-run
# while a floor run on main is queued or running: a run being re-run is
# unfinished, so without that the next pass would take the completed run
# before it as the newest and re-run that one too. A refused re-run is
# printed and changes nothing else: the run stays uncounted and the rules
# below apply as if it had not been asked for.
#
# When the last verdict run finished less than STALE_HOURS ago the floor is
# current: an open tracking issue gets a comment naming the run and is
# closed, and nothing else happens. Otherwise:
#
#   - It dispatches one floor run on main, unless it asked for a re-run in
#     this pass, or a floor run on main is queued or running (that run is the
#     replacement, so it waits for it), or a floor run on main was created in
#     the last 24 hours (so it dispatches at most once a day, and a run it
#     dispatched that was cancelled is not replaced before then).
#   - It files an issue titled "CI: the macOS floor run is missing" (the red
#     run's issue is macos-floor.yml's own), or comments on the open one,
#     naming the last completed run, how long ago it finished, the unfinished
#     run if any, and the dispatch if it made one. Each flag carries a hidden
#     marker naming the last completed run, so a gap already flagged is not
#     flagged again on the next fire; a dispatch is always reported.
#
# WATCHDOG_DRY_RUN=1 lists and decides, and prints what it would do without
# re-running, dispatching or touching an issue; the pull request check runs
# it that way.
#
# With --push-failures it does something else, and none of the above: it keeps
# one issue, "CI: a macOS job failed on main", of the macOS jobs that failed in
# a push run on main and haven't passed since. main-job-watch.yml reports a
# failed Linux job early and stops without waiting for the macOS jobs, so one
# that fails after that would be a red run nobody is told about
# (shirabe#3124). The workflow runs it as a step of its own:
#
#   - It lists main's push runs of the last PUSH_HOURS hours that ended
#     failure or cancelled, and reads the jobs of each run attempt it hasn't
#     recorded yet. A run is read once it has ended, not while it runs. The
#     window bounds how many runs a pass reads. It goes by when a run was
#     created, so a run that ends, or is re-run, later than that isn't found.
#   - A re-run copies each job it leaves alone into the new attempt. A copy
#     counts as the attempt it ran in, so a failure is reported once however
#     often the run's other jobs are re-run.
#   - A macOS job failed when it ended failure on a runner, or hit its time
#     limit. GitHub ends a job that hit its limit as cancelled, and so its
#     run; only the job's annotation, "The job has exceeded the maximum
#     execution time", tells it from a job someone cancelled. Any other
#     cancelled job, and a job that never got a runner, is not a failure: it
#     is named apart from them and never opens the issue.
#   - The issue has one entry per workflow and job, for its latest failure:
#     commit, workflow, job and link. A new failure files the issue or
#     comments on the open one.
#   - An entry comes off when the job passed on a re-run of that run, or in a
#     push run of the same workflow at a newer commit. Age alone never takes
#     one off. A comment links the job that passed, since a green run may have
#     run less than the failed one did. The issue is closed when no entry is
#     left. A pass reads only the workflow's PUSH_NEWER_RUNS newest runs for
#     this, so a job that passed and was then left out of that many runs before
#     the next pass keeps its entry until it passes again.
#   - test-work-on-scripts and test-coordinate-scripts seldom run on a push to
#     main, since the skill gate runs their suites there. So an entry of these
#     two also comes off when one green push run of the skill gate passed, on
#     macOS, every suite the failed job had started, at a newer commit that
#     contains the failing one. A pass at the failing commit itself fixed
#     nothing: that failure comes and goes, and stays listed. The failed job's
#     log doesn't name the suite that failed, but it names each one it started;
#     when all of them passed, that one did. Slices of one gate run count
#     together, and two runs never add up. A suite the job skipped as declared
#     can't be what failed and is left out; one the gate skipped hasn't passed.
#     The comment links the gate's run.
#   - The gate's jobs install koto and tsuku, which these two don't, so a suite
#     that fails only without them passes there and its entry comes off.
#   - The entry stays, and the pass says why, when a log, the run's jobs or the
#     comparison of the commits can't be read, when the failed job stopped
#     before the end of its list, and when a log's lines aren't the ones
#     expected. None of that fails the pass. A gate run that was read and
#     didn't clear the entry gets its reason once: later passes skip it
#     without a word, even after a fix to how a log is read. The gate doesn't run
#     scripts/lib/squash-message_test.sh, so the slice that holds it comes off
#     only as any other job does.
#   - What that costs: only with such an entry open, a call for the gate's
#     newest PUSH_NEWER_RUNS green runs; for each of them one for its jobs and
#     one a macOS slice for the logs, and for each entry one to compare the
#     commits; and each entry's own log. The entry records the gate runs it was
#     held against, so each is read once, not in every pass.
#   - What it recorded is one JSON comment in the issue's body. Only issues
#     github-actions[bot] opened are read, and a closed one's record still
#     counts, so a failure isn't filed again after someone closes the issue.
#     With no open issue and no new failure, nothing is written or recorded:
#     the next pass reads the same failed and cancelled runs again, one call
#     each and one more for each cancelled macOS job that had a runner. An
#     open issue whose record can't be read is never closed.
#
# Usage: scripts/macos-floor-watchdog.sh [--push-failures]
#
# Environment:
#   GITHUB_REPOSITORY   owner/repo (the runner sets it)
#   GH_TOKEN            the job's token, for gh: actions: write to list,
#                       re-run and dispatch runs, issues: write for the
#                       tracking issue
#   STALE_HOURS         hours since the last completed run before a day
#                       counts as missed; default 36 (a day, plus the latest
#                       start seen from GitHub's scheduler, plus the run)
#   PUSH_HOURS          --push-failures: how far back a push run may have
#                       been created and still be found; default 48
#   WATCHDOG_READ_DELAYS  seconds to wait before each new try at a run's
#                       verdict; default "15 45", so three tries
#   WATCHDOG_GATE_SECONDS  --push-failures: how far into a pass it may still
#                       start a read made for the skill gate (its runs,
#                       their jobs and logs, the comparison of commits);
#                       default 240, well inside the job's 10 minutes. The
#                       next pass goes on
#   WATCHDOG_DRY_RUN    1 to decide and print without writing; default 0
#   WATCHDOG_NOW        the current time in epoch seconds (the tests)
#
# Requires gh (with GH_TOKEN), jq, and scripts/macos-floor-verdict.sh beside
# this script.
#
# Exit codes:
#   0 -- the floor is current, or the gap was flagged; with --push-failures,
#        the issue is up to date. A run whose jobs can't be read is a warning,
#        and the next pass reads it again
#   1 -- an API call failed, among them the verdict of a failure or cancelled
#        run that finished less than STALE_HOURS ago; a refused re-run is not
#        one
#   2 -- the environment is incomplete, or an argument is unknown

set -uo pipefail

die() { echo "macos-floor-watchdog: $*" >&2; exit 2; }
fail() { echo "macos-floor-watchdog: $*" >&2; exit 1; }

FLOOR_WORKFLOW=macos-floor.yml
# macos-floor.yml's run-name, "macOS floor on <ref>", for a scheduled run and
# a dispatch with ref=main. Rewording that run-name without this would leave
# the watchdog seeing no verdict and dispatching every day.
FLOOR_TITLE="macOS floor on main"
MISSING_TITLE="CI: the macOS floor run is missing"
STALE_HOURS=${STALE_HOURS:-36}
PUSH_TITLE="CI: a macOS job failed on main"
PUSH_HOURS=${PUSH_HOURS:-48}
READ_DELAYS=${WATCHDOG_READ_DELAYS:-15 45}
# How many of a workflow's newest completed runs are searched for a success of
# a job that has an entry. Each costs a call, and the watchdog runs after every
# push, so a few are enough. It is also how many of the skill gate's newest
# green runs clear_gated reads.
PUSH_NEWER_RUNS=5
# The jobs whose suites the skill gate runs on main in their place, the gate's
# workflow, and its macOS jobs that run them.
GATED_JOBS='^test-(work-on|coordinate)-scripts( \([0-9]+\))?$'
GATE_WORKFLOW=check-skill-gate.yml
GATE_JOBS='^skill-gate-suites \(macos-'
GATE_SECONDS=${WATCHDOG_GATE_SECONDS:-240}
# A suite the gate runs through a wrapper that only starts it, and the wrapper:
# the same pair as `wrapped` in scripts/check-ci-layout.sh.
WRAPPED_SUITE=skills/coordinate/legacy-import/legacy-import_test.sh
SUITE_WRAPPER=skills/coordinate/scripts/legacy-import_test.sh
# How many judged run attempts the record keeps, newest first. That is far more
# than PUSH_HOURS holds, and about 10 kB of an issue body's 65 kB.
PUSH_SEEN=500
DRY_RUN=${WATCHDOG_DRY_RUN:-0}
NOW=${WATCHDOG_NOW:-$(date -u +%s)}

MODE=floor
case "$#:${1:-}" in
    0:) ;;
    1:--push-failures) MODE=push ;;
    *) die "usage: macos-floor-watchdog.sh [--push-failures]" ;;
esac
[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
case "$STALE_HOURS" in ''|*[!0-9]*) die "STALE_HOURS is not a number: $STALE_HOURS" ;; esac
case "$PUSH_HOURS" in ''|*[!0-9]*) die "PUSH_HOURS is not a number: $PUSH_HOURS" ;; esac
case "$NOW" in ''|*[!0-9]*) die "WATCHDOG_NOW is not a number: $NOW" ;; esac
case "$READ_DELAYS" in *[!0-9\ ]*) die "WATCHDOG_READ_DELAYS is not a list of seconds: $READ_DELAYS" ;; esac
case "$GATE_SECONDS" in ''|*[!0-9]*) die "WATCHDOG_GATE_SECONDS is not a number: $GATE_SECONDS" ;; esac
case "$DRY_RUN" in 0|1) ;; *) die "WATCHDOG_DRY_RUN is not 0 or 1: $DRY_RUN" ;; esac
command -v gh >/dev/null 2>&1 || die "gh is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

VERDICT="$(cd "$(dirname "$0")" && pwd)/macos-floor-verdict.sh"
[ -f "$VERDICT" ] || die "macos-floor-verdict.sh is not beside this script"

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-watchdog.XXXXXX") || die "mktemp failed"
trap 'rm -rf "$T"' EXIT

R=$GITHUB_REPOSITORY
SERVER=${GITHUB_SERVER_URL:-https://github.com}

# --- --push-failures ---------------------------------------------------------

# macos_jobs <run id> [gate]: the run's macOS jobs, each at its latest attempt,
# one JSON object a line in $T/macos-<run id>. A run is read once a pass; with
# `gate`, under gate_get's time limits. A job a
# re-run left alone is listed again under the new attempt, with a new id and
# the times it really ran at, so the first record with those times is the job
# itself, and `attempt` is the one it ran in. Jobs are told apart by name, so
# two of one name in a workflow would count as one; none share a name today.
# filter=all with the highest attempt kept, since GitHub answers filter=latest
# with HTTP 502 often.
macos_jobs() {
    local get=(gh api)
    [ -f "$T/macos-$1" ] && return 0
    [ "${2:-}" != gate ] || get=(gate_get)
    "${get[@]}" --paginate -X GET "repos/$R/actions/runs/$1/jobs" -f filter=all -f per_page=100 \
        --jq '.jobs[]' >"$T/run-jobs" || return 1
    jq -c -s 'group_by(.name)[] | max_by(.run_attempt // 1) as $last
              | map(select(.started_at == $last.started_at and .completed_at == $last.completed_at))
              | min_by(.run_attempt // 1)
              | select(any(.labels[]?; ascii_downcase | startswith("macos")))
              | {id, name, conclusion, attempt: (.run_attempt // 1), runner: (.runner_name // ""), url: .html_url}' \
        "$T/run-jobs" >"$T/macos-$1.part" && mv "$T/macos-$1.part" "$T/macos-$1"
}

# judge_run <run id> <attempt>: the run's macOS jobs that failed, in $T/judged
# as {name, url, how, attempt}, and the ones that ended without a result, in
# $T/no-result as {name, url}. A job already judged is left out: one
# whose own attempt, or a later one that listed it again, is on record. A
# cancelled job costs one more read, for its annotations.
judge_run() {
    local job ran
    : >"$T/judged"
    : >"$T/no-result"
    macos_jobs "$1" || return 1
    while IFS= read -r job; do
        ran=$(jq -r .attempt <<<"$job")
        while [ "$ran" -lt "$2" ]; do
            grep -qxF -- "$1:$ran" "$T/seen" && continue 2
            ran=$((ran + 1))
        done
        case "$(jq -r '"\(.conclusion):\(if .runner == "" then "none" else "ran" end)"' <<<"$job")" in
            failure:ran) jq -c '{name, url, attempt, how: "failed"}' <<<"$job" >>"$T/judged" ;;
            timed_out:*) jq -c '{name, url, attempt, how: "hit its time limit"}' <<<"$job" >>"$T/judged" ;;
            cancelled:ran)
                gh api --paginate -X GET "repos/$R/check-runs/$(jq -r .id <<<"$job")/annotations" \
                    -f per_page=100 --jq '.[].message' >"$T/notes" || return 1
                if grep -qF "exceeded the maximum execution time" "$T/notes"; then
                    jq -c '{name, url, attempt, how: "hit its time limit"}' <<<"$job" >>"$T/judged"
                else
                    jq -c '{name, url}' <<<"$job" >>"$T/no-result"
                fi ;;
            cancelled:none|failure:none) jq -c '{name, url}' <<<"$job" >>"$T/no-result" ;;
        esac
    done <"$T/macos-$1"
}

# entry_lines: a Markdown line for each entry in the JSON array on stdin.
entry_lines() {
    jq -r --arg repo "$SERVER/$R" '.[]
        | "- `\(.workflow)` / `\(.job)` [\(.how)](\(.url)) at commit [`\(.sha[0:9])`](\($repo)/commit/\(.sha)), attempt \(.attempt)"'
}

# clear_passed <workflow id>: drop from $T/open the workflow's entries whose
# job has passed since, and add each to $T/cleared. An entry this pass added
# is left for the next one, so every failure is reported. The runs are the
# workflow's push runs on main from the oldest entry's on: a re-run is the
# entry's own run at a later attempt, and a newer commit's run was created
# later. The list grows with the oldest entry's age, a call for each hundred
# runs, so an entry that can never pass is worth closing by hand.
clear_passed() {
    local wid=$1 oldest id
    oldest=$(jq -r --argjson w "$wid" '[.[] | select(.wid == $w) | .created] | min' "$T/open")
    if ! gh api --paginate -X GET "repos/$R/actions/workflows/$wid/runs" -f branch=main -f event=push \
            -f created=">=$oldest" -f per_page=100 \
            --jq '.workflow_runs[] | {id, attempt: (.run_attempt // 1), status, conclusion, created: .created_at, sha: .head_sha}' \
            >"$T/since"; then
        echo "::warning::could not list the runs of workflow $wid; its entries stay as they are"
        return 0
    fi
    jq -r -s --argjson w "$wid" --argjson n "$PUSH_NEWER_RUNS" --slurpfile open "$T/open" '
        ([$open[0][] | select(.wid == $w)]) as $e
        | [.[] | select(.status == "completed" and .conclusion != "skipped")] | sort_by(.created) | reverse
        | ([.[] | . as $r | select(any($e[]; .run == $r.id and .attempt < $r.attempt))]
           + [.[] | . as $r | select(any($e[]; .created < $r.created))][0:$n])
        | reduce .[].id as $i ([]; if index($i) then . else . + [$i] end) | .[]' "$T/since" >"$T/candidates" \
        || fail "could not read the runs of workflow $wid"
    while IFS= read -r id; do
        if ! macos_jobs "$id" </dev/null; then
            echo "::warning::could not read the jobs of run $id; the next pass reads them again"
            continue
        fi
        jq -c -n --argjson w "$wid" --argjson id "$id" --slurpfile open "$T/open" --slurpfile since "$T/since" \
            --slurpfile jobs "$T/macos-$id" '
            ([$since[] | select(.id == $id)][0]) as $r
            | ([$jobs[] | select(.conclusion == "success") | {key: .name, value: .url}] | from_entries) as $passed
            | $open[0] | map(. as $e | . + {by: (
                if $e.fresh or $e.wid != $w or $passed[$e.job] == null then null
                elif $e.run == $r.id and $e.attempt < $r.attempt then "a re-run"
                elif $e.created < $r.created then "commit `\($r.sha[0:9])`"
                else null end), passed: $passed[$e.job]})
            | {open: map(select(.by == null) | del(.by, .passed)), cleared: map(select(.by != null))}' >"$T/split" \
            || fail "could not read the jobs of run $id"
        jq -r '.cleared[] | "- `\(.workflow)` / `\(.job)` passed on \(.by): [the job that passed](\(.passed))"' "$T/split" >>"$T/cleared"
        jq -c '.open' "$T/split" >"$T/open"
        jq -e --argjson w "$wid" 'any(.[]; .wid == $w and (.fresh | not))' "$T/open" >/dev/null || break
    done <"$T/candidates"
}

# gate_get <gh api argument>...: one read for clear_gated, cut off after a
# minute where the host has timeout, and none started after GATE_SECONDS: a
# read that hangs must not cost the job.
gate_get() {
    [ "$SECONDS" -lt "$GATE_SECONDS" ] || return 1
    if command -v timeout >/dev/null 2>&1; then
        timeout 60 gh api "$@" </dev/null
    else
        gh api "$@" </dev/null
    fi
}

# gate_warn <what couldn't be read>: the warning after a read by gate_get
# failed. Past GATE_SECONDS the reason is the time, which is said once.
gate_warn() {
    if [ "$SECONDS" -lt "$GATE_SECONDS" ]; then
        echo "::warning::$1"
    elif [ ! -f "$T/gate-late" ]; then
        : >"$T/gate-late"
        echo "::warning::no time left to read the skill gate's runs; the entries it could still clear stay, and the next pass goes on"
    fi
}

# job_log <job id>: the job's log on stdout, without the time each line starts
# with. A newer gh refuses a log's colour codes unless told to pass them on, and
# an older one doesn't know the flag.
job_log() {
    if ! gate_get "repos/$R/actions/jobs/$1/logs" --allow-escape-sequences >"$T/log" 2>"$T/log-err"; then
        grep -qF "unknown flag" "$T/log-err" && gate_get "repos/$R/actions/jobs/$1/logs" >"$T/log" || return 1
    fi
    tr -d '\r' <"$T/log" | LC_ALL=C sed 's/^[^ ]*Z //'
}

# started_suites <job id>: in $T/started-<job id>, each suite the failed job
# started that can be the one that failed. Exit 1 when the log can't be read; 2,
# with the reason on stdout, when it doesn't show a list run to its end. The
# lines are scripts/check-bash-floor.sh's.
started_suites() {
    job_log "$1" >"$T/failed-log" || return 1
    LC_ALL=C awk -v out="$T/started-$1" '
        /^--- bash 3\.2 \([^)]*\): / { sub(/^--- bash 3\.2 \([^)]*\): /, ""); suite[++n] = $0; next }
        /^check-bash-floor: [^ ]+: [^ ]+: self-skipped \(declared\): / { sub(/:$/, "", $3); skipped[$3] = 1; next }
        /^check-bash-floor: [^ ]+: [^ ]+ exited [0-9]+ and reached the real gh/ { reached[$3] = 1; next }
        /^check-bash-floor: [^ ]+: ran [0-9]+ of [0-9]+ listed harnesses/ { lists++; ran += $4; listed += $6 }
        END {
            if (!lists) { print "its log has no line saying how many of its listed suites it ran"; exit 2 }
            if (ran != listed) { print "it ran " ran " of its " listed " listed suites"; exit 2 }
            if (n != ran) { print "its log names " n + 0 " suites and says it ran " ran; exit 2 }
            for (i = 1; i <= n; i++) if (!(suite[i] in skipped) || suite[i] in reached) { print suite[i] >out; left++ }
            if (!left) { print "its log names no suite that can have failed"; exit 2 }
        }' "$T/failed-log"
}

# gate_suites <run id>: in $T/gate-<run id>, each suite the skill gate's run
# passed on macOS, all its slices together. The lines are
# scripts/check-skill.sh's.
gate_suites() {
    local id
    [ -f "$T/gate-$1" ] && return 0
    macos_jobs "$1" gate </dev/null || return 1
    : >"$T/gate-log"
    for id in $(jq -r --arg j "$GATE_JOBS" 'select(.conclusion == "success" and (.name | test($j))) | .id' "$T/macos-$1"); do
        job_log "$id" >>"$T/gate-log" || return 1
    done
    LC_ALL=C awk -v wrapped="$WRAPPED_SUITE" -v wrapper="$SUITE_WRAPPER" '
        /^ok: bash [^ ]+$/ { passed[$3] = 1 }
        /^skip: bash [^ ]+: / { sub(/:$/, "", $3); skipped[$3] = 1 }
        END {
            for (s in skipped) delete passed[s]
            if (wrapper in passed) passed[wrapped] = 1
            for (s in passed) print s
        }' "$T/gate-log" >"$T/gate-$1.part" && mv "$T/gate-$1.part" "$T/gate-$1"
}

# gate_newer <failing sha> <gate sha>: 0 when the gate ran at a newer commit
# that contains the failing one, 1 when it didn't, the failing commit itself
# included, 2 when GitHub didn't say.
gate_newer() {
    local f="$T/compare-$1-$2"
    [ -f "$f" ] || { gate_get -X GET "repos/$R/compare/$1...$2" -f per_page=1 --jq .status >"$T/compare" \
        && mv "$T/compare" "$f"; } || return 2
    case "$(cat "$f")" in
        ahead) return 0 ;;
        identical|behind|diverged) return 1 ;;
        *) return 2 ;;
    esac
}

# clear_gated: drop from $T/open the entries of GATED_JOBS whose failed suite
# has passed in the skill gate since, and add each to $T/cleared. An entry's
# `read` holds the gate runs it was held against, of those in the window.
clear_gated() {
    local since entry run at name job_id key why rc missing reads cleared
    jq -c --arg j "$GATED_JOBS" 'to_entries[] | select((.value.fresh | not) and (.value.job | test($j)))
        | .value + {at: .key, id: (.value.url | split("/") | last)}' "$T/open" >"$T/gated" \
        || fail "could not read the entries"
    [ -s "$T/gated" ] || return 0
    since=$(jq -r -s 'map(.created) | min' "$T/gated")
    if ! gate_get -X GET "repos/$R/actions/workflows/$GATE_WORKFLOW/runs" -f branch=main -f event=push -f status=success \
            -f created=">=$since" -f per_page="$PUSH_NEWER_RUNS" \
            --jq '.workflow_runs[] | {id, key: "\(.id):\(.run_attempt // 1)", sha: .head_sha, url: .html_url}' >"$T/gate-list" || ! jq -c . "$T/gate-list" >"$T/gate-runs"; then
        gate_warn "could not list the skill gate's runs; the entries it could clear stay as they are"
        return 0
    fi
    while IFS= read -r entry <&3; do
        at=$(jq -r .at <<<"$entry")
        job_id=$(jq -r .id <<<"$entry")
        name=$(jq -r .job <<<"$entry")
        why=""
        reads=$(jq -r -s --argjson e "$entry" 'map(.key) as $w
            | [($e.read // [])[] | select(. as $k | $w | index($k))] | join(" ")' "$T/gate-runs") || fail "could not read the entry of $name"
        cleared=""
        while IFS= read -r run <&4; do
            key=$(jq -r .key <<<"$run")
            if jq -e --arg k "$key" '(.read // []) | index($k)' <<<"$entry" >/dev/null; then continue; fi
            rc=0
            gate_newer "$(jq -r .sha <<<"$entry")" "$(jq -r .sha <<<"$run")" || rc=$?
            if [ "$rc" -eq 1 ]; then
                reads="$reads $key"
                continue
            elif [ "$rc" -ne 0 ]; then
                gate_warn "could not tell whether the skill gate's run ${key%:*} is at a newer commit than $name failed at; its entry stays"
                continue
            fi
            if [ -z "$why" ] && [ ! -f "$T/started-$job_id" ]; then
                rc=0
                why=$(started_suites "$job_id") || rc=$?
                if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
                    gate_warn "could not read the log of job $job_id; the entry of $name stays"
                    break
                fi
                [ -z "$why" ] || echo "::warning::can't tell which suites $name ran: $why; its entry stays"
            fi
            if [ -n "$why" ]; then
                reads="$reads $key"
                continue
            fi
            if ! gate_suites "${key%:*}"; then
                gate_warn "could not read the jobs or logs of the skill gate's run ${key%:*}; the entry of $name stays"
                continue
            fi
            awk 'FILENAME == ARGV[1] { passed[$0]; next } !($0 in passed)' "$T/gate-${key%:*}" "$T/started-$job_id" >"$T/missing"
            missing=$(($(wc -l <"$T/missing")))
            if [ "$missing" -eq 0 ]; then
                cleared=$run
                break
            fi
            echo "The skill gate's run ${key%:*} didn't pass $missing of the $(($(wc -l <"$T/started-$job_id"))) suites $name ran, among them $(head -n 1 "$T/missing"); its entry stays."
            reads="$reads $key"
        done 4<"$T/gate-runs"
        if [ -n "$cleared" ]; then
            jq -r --argjson r "$cleared" '"- `\(.workflow)` / `\(.job)`: every suite it ran passed in the skill gate at commit `\($r.sha[0:9])`: [the run that passed](\($r.url))"' \
                <<<"$entry" >>"$T/cleared"
        fi
        jq -c --argjson at "$at" --arg reads "$reads" --arg cleared "$cleared" '
            if $cleared != "" then .[$at] = null
            else .[$at] |= (del(.read) + (($reads | split(" ") | map(select(. != ""))) as $r
                | if $r == [] then {} else {read: $r} end)) end' "$T/open" >"$T/open.next" \
            && mv "$T/open.next" "$T/open" || fail "could not update the entry of $name"
    done 3<"$T/gated"
    jq -c 'map(select(. != null))' "$T/open" >"$T/open.next" && mv "$T/open.next" "$T/open" \
        || fail "could not update the entries"
}

push_failures() {
    local since conclusion run key wid number new_count left
    since=$(jq -n -r --argjson s $((NOW - PUSH_HOURS * 3600)) '$s | todate')
    : >"$T/ended"
    for conclusion in failure cancelled; do
        gh api --paginate -X GET "repos/$R/actions/runs" -f branch=main -f event=push \
            -f status="$conclusion" -f created=">=$since" -f per_page=100 \
            --jq '.workflow_runs[] | {run: .id, attempt: (.run_attempt // 1), sha: .head_sha, wid: .workflow_id, workflow: .name, created: .created_at}' \
            >>"$T/ended" || fail "could not list main's push runs that ended $conclusion"
    done
    # The bot has opened a handful of issues, so this is one page.
    gh api --paginate -X GET "repos/$R/issues" -f creator='github-actions[bot]' -f state=all -f per_page=100 \
        --jq '.[] | select(.pull_request == null) | {number, title, state, body}' >"$T/bot-issues" \
        || fail "could not list the issues github-actions[bot] opened"
    # seen: each run attempt already judged. open: the open issue's entries.
    # lost: there is an open issue and its record can't be read.
    jq -c -s --arg t "$PUSH_TITLE" '
        def record: ((.body // "") | try (capture("<!-- macos-push-failures: (?<r>\\{.*\\}) -->").r | fromjson) catch null) // null;
        [.[] | select(.title == $t)] as $i
        | ([$i[] | select(.state == "open")] | min_by(.number)) as $o
        | {number: $o.number, lost: ($o != null and ($o | record) == null),
           seen: ([$i[] | record.seen // [] | .[]] | unique), open: (if $o then ($o | record.open // []) else [] end)}' \
        "$T/bot-issues" >"$T/before" || fail "could not read the issues github-actions[bot] opened"
    number=$(jq -r '.number // empty' "$T/before")
    jq -c '.open' "$T/before" >"$T/open"
    jq -r '.seen[]' "$T/before" >"$T/seen"

    : >"$T/apart"
    : >"$T/cleared"
    echo '[]' >"$T/new"
    while IFS= read -r run; do
        key=$(jq -r '"\(.run):\(.attempt)"' <<<"$run")
        grep -qxF -- "$key" "$T/seen" && continue
        if ! judge_run "${key%:*}" "${key#*:}" </dev/null; then
            echo "::warning::could not read the jobs of run ${key%:*}; the next pass reads them again"
            continue
        fi
        echo "$key" >>"$T/seen"
        jq -r --arg w "$(jq -r .workflow <<<"$run")" '"- `\($w)` / `\(.name)`: \(.url)"' "$T/no-result" >>"$T/apart"
        # An entry: {run, attempt, sha, wid, workflow, created, job, url, how},
        # created being the run's, and attempt the one the job ran in, which
        # replaces the run's here. fresh marks this pass's, and isn't recorded.
        # clear_gated adds read, the skill gate's runs it held the entry against.
        jq -c --argjson r "$run" --slurpfile j "$T/judged" \
            '. + [$j[] | $r + {job: .name, url, how, attempt, fresh: true}]' "$T/new" >"$T/new.next" \
            && mv "$T/new.next" "$T/new" || fail "could not record run ${key%:*}"
    done < <(jq -c . "$T/ended")

    # One entry per workflow and job, the failure at the newest commit; of one
    # run, the later attempt.
    jq -c --slurpfile new "$T/new" '. + $new[0] | group_by([.wid, .job]) | map(max_by([.created, .run, .attempt]))' \
        "$T/open" >"$T/open.next" && mv "$T/open.next" "$T/open" || fail "could not merge the entries"
    for wid in $(jq -r 'map(select(.fresh | not) | .wid) | unique | .[]' "$T/open"); do
        clear_passed "$wid"
    done
    clear_gated

    # A run being re-run isn't listed as ended, so what isn't listed is kept:
    # its other failures are still known when the re-run ends.
    jq -c --argjson n "$PUSH_SEEN" --rawfile seen "$T/seen" '
        {seen: ($seen | split("\n") | map(select(. != "")) | unique_by(split(":") | map(tonumber)) | .[-$n:]),
         open: map(del(.fresh))}' "$T/open" >"$T/after" || fail "could not write the record"

    jq -c '.[]' "$T/new" | while IFS= read -r run; do echo "New: $(jq -c '[.]' <<<"$run" | entry_lines)"; done
    [ -s "$T/apart" ] && { echo "Cancelled, or never given a runner; not failures:"; cat "$T/apart"; }
    [ -s "$T/cleared" ] && { echo "Passed since:"; cat "$T/cleared"; }
    echo "macOS jobs of main's push runs: $(jq length "$T/new") new failure(s), $(jq '.open | length' "$T/after") open."

    new_count=$(jq length "$T/new")
    if [ -z "$number" ] && [ "$new_count" -eq 0 ]; then return 0; fi
    if [ "$(jq .lost "$T/before")" = true ]; then
        echo "::warning::could not read the record in #$number's body"
        # Without its entries, nothing says they have all passed.
        [ "$new_count" -gt 0 ] || return 0
    fi
    {
        if [ "$(jq '.open | length' "$T/after")" -eq 0 ]; then
            printf 'Every macOS job listed here has passed since.\n\n'
        else
            printf 'These macOS jobs failed on a push to `main` and have not passed since:\n\n'
            jq -c '.open' "$T/after" | entry_lines
            printf '\nAn entry comes off when its job passes on a re-run, or in a push run of the same workflow at a newer commit. '
            printf 'One of `test-work-on-scripts` or `test-coordinate-scripts` also comes off when a push run of the skill gate, at a newer commit that contains the failing one, passed on macOS every suite the job had started; the comment then links that run. '
            printf 'Age alone never takes one off. This issue closes itself when no entry is left.\n\n'
            printf 'Close it by hand if a listed job was renamed or removed: its entry can never pass. '
            printf 'The skill gate does not run `scripts/lib/squash-message_test.sh`, so the `test-coordinate-scripts` slice that ran it comes off only when that job passes; read in its log which suite failed, and close by hand once that suite has passed on macOS since and nothing else is listed. '
            printf 'What is listed now is not reported again, and a new failure opens a new issue.\n\n'
        fi
        printf '`macos-floor-watchdog.yml` updates this after each push to `main` and every four hours.\n\n'
        # > is escaped, so no job name can end the comment.
        printf '<!-- macos-push-failures: %s -->\n' "$(jq -c . "$T/after" | sed 's/>/\\u003e/g')"
    } >"$T/body"
    {
        if [ "$new_count" -gt 0 ]; then
            printf 'macOS jobs that failed on a push to `main`:\n\n'
            entry_lines <"$T/new"
        fi
        if [ -s "$T/cleared" ]; then
            printf '\nPassed since, and no longer listed:\n\n'
            cat "$T/cleared"
        fi
        if [ -s "$T/apart" ]; then
            printf '\nCancelled, or never given a runner, and not counted as failures:\n\n'
            cat "$T/apart"
        fi
        if [ "$(jq '.open | length' "$T/after")" -eq 0 ]; then
            printf '\nNo entry is left. Closing; a new failure opens a new issue.\n'
        fi
    } >"$T/comment"

    if [ "$DRY_RUN" = 1 ]; then
        echo "Dry run: would write ${number:+#$number }\"$PUSH_TITLE\":"
        cat "$T/body"
        return 0
    fi
    if [ -z "$number" ]; then
        gh api -X POST "repos/$R/issues" -f title="$PUSH_TITLE" -F body=@"$T/body" --jq '.html_url' \
            || fail "could not file \"$PUSH_TITLE\""
        return 0
    fi
    # The comment first: if the update after it fails, the next pass comments
    # again, where the other order would lose the notification.
    # An issue someone reopened has no entry to clear, and still gets a comment
    # that says why it closes.
    left=$(jq '.open | length' "$T/after")
    if [ "$new_count" -gt 0 ] || [ -s "$T/cleared" ] || [ "$left" -eq 0 ]; then
        gh api -X POST "repos/$R/issues/$number/comments" -F body=@"$T/comment" >/dev/null \
            || fail "could not comment on #$number"
    fi
    if [ "$left" -eq 0 ]; then
        gh api -X PATCH "repos/$R/issues/$number" -F body=@"$T/body" -f state=closed -f state_reason=completed >/dev/null \
            || fail "could not close #$number"
        echo "Closed #$number."
        return 0
    fi
    if [ "$(jq -c '{seen, open}' "$T/before")" != "$(jq -c '{seen, open}' "$T/after")" ]; then
        gh api -X PATCH "repos/$R/issues/$number" -F body=@"$T/body" >/dev/null || fail "could not update #$number"
        echo "Updated #$number."
    fi
}

if [ "$MODE" = push ]; then
    push_failures
    exit 0
fi

# --- The daily floor run -----------------------------------------------------

# The newest 100 floor runs on main: a daily run and the release dispatches
# are a few a day, so the last completed one is well inside them. A run's
# updated_at stands for when it finished, since the API gives no completed_at.
# Only a run titled "macOS floor on main" is a verdict on main; a release
# floor check's dispatch, titled after its commit, still counts as unfinished
# and as created, so it holds a dispatch back while it runs. The release
# gate's own dispatch passes no ref, so it is titled "macOS floor on main"
# when the release is from main, and is a verdict on main's tip, which it
# tests.
gh api -X GET "repos/$R/actions/workflows/$FLOOR_WORKFLOW/runs" \
    -f branch=main -f per_page=100 --jq '.workflow_runs' >"$T/runs" \
    || fail "could not list the $FLOOR_WORKFLOW runs on main"

if ! jq -c --arg title "$FLOOR_TITLE" --argjson now "$NOW" '
    def ts: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    {
      completed: ([.[] | select(.display_title == $title and .status == "completed")]
                  | sort_by(.updated_at | ts) | reverse
                  | map({id, conclusion: (.conclusion // "none"), html_url, finished: .updated_at,
                         age_h: (($now - (.updated_at | ts)) / 3600 | floor)})),
      unfinished: [.[] | select(.status != "completed") | {id, status, html_url, display_title}],
      recent: [.[] | select(($now - (.created_at | ts)) < 86400) | {id, created_at}]
    }' "$T/runs" >"$T/state"; then
    fail "could not read the $FLOOR_WORKFLOW runs listed"
fi

jq -r '.completed[] | [.id, .conclusion, .html_url, .finished, .age_h] | @tsv' "$T/state" >"$T/completed" \
    || fail "could not read the $FLOOR_WORKFLOW runs listed"

# read_verdict <run id> <delay...>: the run's four lines into $T/verdict,
# tried once and once more after each delay. When every try failed it returns
# 1, with the last try's error on one line in $T/unread.
read_verdict() {
    local id=$1 d
    shift
    for d in "$@" last; do
        bash "$VERDICT" "$id" >"$T/verdict" 2>"$T/verdict-err" </dev/null && return 0
        cat "$T/verdict-err" >&2
        [ "$d" = last ] || sleep "$d"
    done
    tr '\n' ' ' <"$T/verdict-err" | cut -c1-400 >"$T/unread"
    return 1
}

# The last verdict run: the completed runs titled for main, newest first, up
# to the first one that counts. A success run counts without a call, since a
# run ends success only when every suite job passed. A failure or cancelled
# run is read with the verdict script and counts only as red, so only such
# runs newer than the last verdict cost a read. The read is the verdict
# script's four lines, verdict=, failed=, not_run= and attempt=. The verdict
# script retries a jobs listing that answers 5xx and nothing else, so a read
# that fails is tried again here, after a pause, whatever the error. A run
# still unreadable after that ends the pass, before any write: it may itself
# be red, and going on to an older run would hide it. A run that finished
# STALE_HOURS ago or more is tried once more with no pause and then skipped,
# since no answer about it could make the floor current: it neither counts nor
# can be the run a re-run is asked for. The waits for one run, these pauses and
# the verdict script's own, come to under two minutes of the job's ten. The
# newest completed run, and no other, is the one a re-run can be asked for, and
# only when it ended failure; a cancelled run after it means the floor has
# moved on from it, and the dispatch rules below cover that case.
# The "Last completed floor run on main" line and the last-completed marker
# keep their wording and name this last verdict run.
last_id=none
last_age=""
last_desc="none found"
rerun_id=""
rerun_url=""
rerun_not_run=""
newest=1
while IFS=$'\t' read -r id conclusion url finished age; do
    counts=""
    ended=$conclusion
    case "$conclusion" in
        success) counts=1 ;;
        failure|cancelled)
            delays=$READ_DELAYS
            [ "$age" -lt "$STALE_HOURS" ] || delays=0
            # shellcheck disable=SC2086  # one word per delay
            if ! read_verdict "$id" $delays; then
                unread="could not read floor run $id ($conclusion)"
                [ "$age" -ge "$STALE_HOURS" ] \
                    || fail "$unread, so this check stopped and wrote nothing. That doesn't mean the floor failed. Once GitHub answers, re-running this check is enough. Last error: $(cat "$T/unread") Run: $url"
                echo "::warning::$unread; skipping it: $url"
                newest=0
                continue
            fi
            verdict=$(sed -n 's/^verdict=//p' "$T/verdict")
            failed=$(sed -n 's/^failed=//p' "$T/verdict")
            not_run=$(sed -n 's/^not_run=//p' "$T/verdict")
            attempt=$(sed -n 's/^attempt=//p' "$T/verdict")
            if [ "$verdict" = red ]; then
                counts=1
                [ "$conclusion" = cancelled ] && ended="cancelled, but red: $failed"
            else
                echo "Not a verdict on main: $url ($conclusion, attempt ${attempt:-unknown}; failed: ${failed:-none}; not run: ${not_run:-none})"
                if [ "$conclusion" = failure ] && [ "$newest" = 1 ] && [ "$attempt" = 1 ] && [ -z "$failed" ] && [ -n "$not_run" ]; then
                    rerun_id=$id
                    rerun_url=$url
                    rerun_not_run=$not_run
                fi
            fi ;;
    esac
    newest=0
    if [ -n "$counts" ]; then
        last_id=$id
        last_age=$age
        last_desc="$url ($ended, finished $finished, ${age}h ago)"
        break
    fi
done <"$T/completed"
unfinished=$(jq -r '.unfinished[] | "- \(.display_title), \(.status): \(.html_url)"' "$T/state")
recent=$(jq -r '.recent | length' "$T/state")
echo "Last completed floor run on main: $last_desc"

# open_issue: the number of the open issue titled exactly MISSING_TITLE, or
# nothing. It lists the open issues rather than searching them: the search
# index lags, so a watchdog run right after the one that filed the issue
# would not find it and would file a second.
open_issue() {
    gh api --paginate -X GET "repos/$R/issues" -f state=open -f per_page=100 \
        --jq '.[] | select(.pull_request == null) | {number, title}' >"$T/issues" || return 1
    jq -r -s --arg t "$MISSING_TITLE" '[.[] | select(.title == $t)] | min_by(.number).number // empty' "$T/issues"
}

number=$(open_issue) || fail "could not list the open issues"

# The one re-run, asked before the 36-hour rule so it comes however old the
# run is and whether or not an older verdict keeps the floor current, and
# after the issue listing so a listing that fails stops the pass before any
# write. It is asked once because the rule reads the run's attempt: once
# GitHub accepts it the run is unfinished, and when it completes it is on
# attempt 2. While any floor run on main is unfinished nothing is asked,
# since the run being re-run is among them and the candidate here would be
# the completed run before it. A refusal leaves rerun_note empty, so the
# rules below run as they would have.
rerun_note=""
if [ -n "$rerun_id" ] && [ -n "$unfinished" ]; then
    echo "Not asking for a re-run of floor run $rerun_id: a floor run on main is queued or running."
elif [ -n "$rerun_id" ]; then
    if [ "$DRY_RUN" = 1 ]; then
        echo "Dry run: would ask for a re-run of the failed jobs of floor run $rerun_id ($rerun_url); not run: $rerun_not_run"
        rerun_note="Dry run: would not dispatch, since it would ask for a re-run of floor run $rerun_id."
    elif gh api -X POST "repos/$R/actions/runs/$rerun_id/rerun-failed-jobs" >/dev/null; then
        echo "Asked for a re-run of the failed jobs of floor run $rerun_id ($rerun_url); not run: $rerun_not_run"
        rerun_note="Not dispatching: asked for a re-run of the failed jobs of $rerun_url"
    else
        echo "The re-run of the failed jobs of floor run $rerun_id was refused; the run stays uncounted."
    fi
fi

if [ -n "$last_age" ] && [ "$last_age" -lt "$STALE_HOURS" ]; then
    echo "The floor is current: the last completed run finished ${last_age}h ago, under ${STALE_HOURS}h."
    [ -n "$number" ] || exit 0
    if [ "$DRY_RUN" = 1 ]; then
        echo "Dry run: would comment on #$number and close it."
        exit 0
    fi
    printf 'A macOS floor run on main completed: %s. Closing; a later gap opens a new issue.\n' \
        "$last_desc" >"$T/body"
    gh api -X POST "repos/$R/issues/$number/comments" -F body=@"$T/body" >/dev/null \
        || fail "could not comment on #$number"
    gh api -X PATCH "repos/$R/issues/$number" -f state=closed -f state_reason=completed >/dev/null \
        || fail "could not close #$number"
    echo "Commented on #$number and closed it."
    exit 0
fi

echo "::warning::No macOS floor run on main has completed in the last ${STALE_HOURS}h (last: $last_desc)."

dispatch=""
if [ -n "$rerun_note" ]; then
    dispatch_note=$rerun_note
elif [ -n "$unfinished" ]; then
    dispatch_note="Not dispatching: a floor run on main is queued or running."
elif [ "$recent" -gt 0 ]; then
    dispatch_note="Not dispatching: a floor run on main was created in the last 24 hours."
elif [ "$DRY_RUN" = 1 ]; then
    dispatch_note="Dry run: would dispatch a floor run on main."
else
    gh api -X POST "repos/$R/actions/workflows/$FLOOR_WORKFLOW/dispatches" \
        -f ref=main -f 'inputs[ref]=main' >/dev/null \
        || fail "could not dispatch $FLOOR_WORKFLOW on main"
    dispatch=1
    dispatch_note="Dispatched a floor run on main: $SERVER/$R/actions/workflows/$FLOOR_WORKFLOW"
fi
echo "$dispatch_note"

marker="<!-- macos-floor-watchdog: last-completed=$last_id -->"
{
    printf 'No macOS floor run on `main` has completed in the last %s hours.\n\n' "$STALE_HOURS"
    printf 'Last completed run: %s\n\n' "$last_desc"
    if [ -n "$unfinished" ]; then
        printf 'Unfinished floor runs on `main`:\n\n%s\n\n' "$unfinished"
    fi
    printf '%s\n\n' "$dispatch_note"
    printf 'Pull requests merge without waiting for their macOS legs, so the daily floor run is the check after merge. '
    printf 'GitHub fires the schedule late, or drops it under load; this watchdog runs every few hours and on every push to `main`.\n\n'
    printf '%s\n' "$marker"
} >"$T/body"

if [ -n "$number" ]; then
    if [ -z "$dispatch" ]; then
        gh api --paginate "repos/$R/issues/$number/comments" --jq '.[].body' >"$T/comments" \
            || fail "could not read #$number's comments"
        gh api "repos/$R/issues/$number" --jq '.body // ""' >>"$T/comments" \
            || fail "could not read #$number"
        if grep -qF -- "$marker" "$T/comments"; then
            echo "#$number already flags this gap (last completed run $last_id)."
            exit 0
        fi
    fi
    if [ "$DRY_RUN" = 1 ]; then
        echo "Dry run: would comment on #$number."
        exit 0
    fi
    gh api -X POST "repos/$R/issues/$number/comments" -F body=@"$T/body" >/dev/null \
        || fail "could not comment on #$number"
    echo "Commented on #$number."
else
    if [ "$DRY_RUN" = 1 ]; then
        echo "Dry run: would file \"$MISSING_TITLE\"."
        exit 0
    fi
    printf '\nLater fires comment here while this issue is open, and the first completed run closes it.\n' >>"$T/body"
    gh api -X POST "repos/$R/issues" -f title="$MISSING_TITLE" -F body=@"$T/body" --jq '.html_url' \
        || fail "could not file \"$MISSING_TITLE\""
fi
exit 0
