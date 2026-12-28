#!/usr/bin/env bash
# check-verification.sh -- what did the verification run for this head find?
# Part of the work-on skill
#
# The `verification` state's `poll:` gate. run-verification.sh --start starts
# the map's commands; this reads the result they leave on disk and exits with
# the verdict, or with koto's pending code while there is none yet.
#
#   --verdict --session <s> [--base-ref <ref>] [--shared-branch <value>]
#
# --shared-branch carries the template's SHARED_BRANCH (empty for a run not
# under /execute). It is accepted and passed on; the hosted-of-record route no
# longer reads it, since /execute collects a child's record.
#
# The result file's location, the head and the merge-base come from
# `run-verification.sh --locate`, so the two scripts can't disagree on them.
# A result computed against another merge-base is stale and reads as pending:
# the next --start replaces it.
#
# Pending is only a wait while a run is in flight. koto delivers a background
# run once per visit, and the tick that delivers it doesn't start another, so
# a head that moved while an older head's finished run sat unread reaches this
# gate with no result and no supervisor (shirabe#2287). Polling 75 then waits
# on nothing until the poll cap. So with no result, `run-verification.sh
# --in-flight` decides: a live supervisor of this head is 75, none is 6, and
# on 6 the run goes back to verification_ready, whose go enters the state
# again and starts --start for the current head in that tick, or plans again
# first when the recorded plan is another commit's. A launcher
# that never starts would loop: koto
# starts a failed action again on the next tick without reading the gates. So
# the action counts its attempts per head (run-verification.sh --launch) and,
# from the third, exits 0 without launching; the gates then run, and this
# gate answers 7, a hold with `verification_status: blocked` as its way out.
#
# Exit status:
#   75  no result for this head yet, and its run is in flight; the gate waits
#   6   no result for this head and no run in flight; the run goes back to
#       verification_ready, whose go starts one, or plans again first when
#       the recorded plan is another commit's
#   7   the same, with the head's launch attempts at their cap of 3 and none
#       of them releasing a supervisor (run-verification.sh --launch-check):
#       the launcher is failing, so the state holds for
#       verification_status: blocked instead of trying again
#   0   every selected command ran and passed, or was carried from the run a
#       fix round follows (outcome carried, which counts as passed), or was
#       skipped as a sign-off-only command this host can't sign off (outcome
#       skipped-no-signoff, which counts as neither) with no earlier attempt
#       at this head and merge-base that last ran it without passing, or every
#       cause found is of a rule below the `block` stage
#   1   a check failed (outcome failed,        verification/command-failed
#       including a stop at its limit with a
#       failed suite in its summary or a
#       failure line in its log)
#       a check this attempt skipped failed    verification/command-failed
#       in the newest earlier attempt that
#       ran it (a held skip), and the
#       hosted-of-record route is closed
#       the commit changes a coverage unit's   verification/definition-changed
#       definition (outcome
#       definition-changed: no run of it
#       here counts), and the hosted-of-record
#       route is closed
#   3   no map, or a map that selects nothing, verification/no-map
#       and no test entry point to run in its
#       place (run-verification.sh runs the
#       repository's own entry point when it
#       has one, so this is a repository that
#       has nothing that verifies a change)
#       a map that does not parse              verification/bad-map
#   4   a command needs a person               verification/needs-person
#       a check timed out, or the run passed   verification/timed-out
#       its total budget, or a skipped check
#       timed out in the newest earlier
#       attempt that ran it, and the
#       hosted-of-record route is closed
#       a command grew past max_procs          verification/runaway
#       a command could not start              verification/not-started
#       tracked files were dirty               verification/dirty-tree
#   5   a check timed out or is a held skip,   verification/timed-out,
#       none failed in this attempt, and       verification/command-failed
#       the hosted-of-record route is open:
#       the hold, where the run may ask for a
#       re-run (rerun with a reason, under the
#       cap), take the route (hosted_of_record
#       with a reason), go back to fix, or stop
#       the commit changes a unit's            verification/definition-changed
#       definition, every other check passed,
#       and the route is open: the same hold,
#       with no re-run to ask for
#   2   the result could not be read, or recorded in koto context, or
#       verification_attempts could not be read from koto context (a missing
#       key is not a failed read), or the supervisor stopped before every
#       command ran, or a build-output removal outlasted the run's budget and
#       no command started, or a record has an outcome this script doesn't
#       know, or a check was skipped and its earlier attempts can't be read;
#       the gate holds. No finding; the reason goes to
#       stderr.
#
# A supervisor that stopped early (a memory guard or a person killed it, or it
# could not run at all) writes a `supervisor-error` result. That result says
# nothing about the change, so it is not a verdict: reading it as a failure
# would end the run at a failure terminal over a killed process, with no moment
# to decide otherwise. The gate holds on it instead, records nothing, and says
# how to go on: move the result aside and tick to run the suite again (unless
# it already holds a sign-off-only check that failed or timed out, since an
# attempt that skips the check after that holds as well), or submit
# `verification_status: blocked` to stop. The launcher keeps the result on disk
# until then, so a held tick never starts a new suite by itself.
#
# A `removal-running` result is held the same way, and for the same reason:
# the supervisor waited on a build-output removal still running in the work
# tree until the run's budget ran out, and started no command. The message
# names the record from the result's detail.
#
# The ranking reads each record's `outcome` (run-verification.sh's header).
# A skipped-no-signoff record (a sign-off-only command this host can't sign
# off, which ran nothing) is no cause by itself: not a failure, and not a pass
# either, since nothing tested the change there. It is compared with the
# archived attempts at the same head and merge-base
# (verification-eligibility.sh's verification_held_skips): when the newest one
# that ran the check failed or timed out, the skip is held, and it prints the
# finding that attempt earned. A held skip takes the hosted-of-record route as
# a timed-out check does. With the route closed it exits as the check last
# ended: 1 for a failure, 4 for a timeout. A failure in the current attempt
# outranks it, and closes the route. Timeouts of this attempt whose own route is
# closed stay at 4 whatever else is held.
#
# A definition-changed record (a coverage unit the local runner won't start,
# since it takes a unit's definition from the default branch and the commit
# changes this one, or one whose pass in the working tree doesn't count for that
# reason) is neither a pass nor a failure. It takes the hosted-of-record route
# under conditions of its own (verification-route.sh, "A changed unit"), and only
# when every other check passed. With the route closed it exits 1, so that the
# run goes back to implementation: a change to the commit can put it right, and
# so can a re-run when the route is closed only because another check timed out.
#
# Two things leave the script unsure: an outcome it doesn't know, and a
# skipped check whose earlier attempts can't be read. Neither is ever a pass.
# Where the other causes already refuse the result (4, 3, 1, or timeouts with
# the route closed) that verdict stands and stderr names what is unsure;
# otherwise, the open route included, the gate holds at 2 and records nothing.
# When koto's read of the ledger is all that failed, the message says to tick
# again; every other cause reads the same way each time.
# A not-started command, a runaway, a command that needs a person and a dirty
# tree outrank everything (4); then no map or a bad one (3); then a failed
# check (1), so a failed check beside a timed-out one goes back to
# implementation, since the change broke something the clock didn't decide;
# and only then a timeout, which is 5 when the hosted-of-record route is open
# and 4 when it isn't, with each closing cause on stderr. A record without
# `outcome` (a result written before outcomes existed) ranks by its flags as
# before, its timed-out records ranked as timeouts, and the route stays closed.
# Whether the route is open is verification-route.sh's vr_open_check, sourced
# here and run in this process, never as a second one.
#
# Only a cause whose rule is at the `block` stage takes part in that ranking.
# Every cause prints its finding at its rule's stage (error at block, warning
# at warn, info at shadow, nothing at retired); the route is the highest exit
# among the causes printed at block, and 0 when there is none. So a timed-out
# command whose rule is at warn, beside a failed command whose rule is at
# block, routes to 1. Each command that fell back from the local runner gets
# one line on stderr, whatever the exit, with the runner's reason and, when it
# ran, that it ran without a GitHub sign-in. A non-zero route also prints a line on stderr
# saying how to dispute a finding.
#
# Each violation prints one koto finding per cause:
#   ::koto-finding::{"rule_id":"verification/<rule>","level":"error",
#                    "message":"<summary>: ...","rule_ref":"<path>#L<a>-L<b>@<revision>"}
# the rules being entries of references/rule-registry.json, resolved through
# scripts/lib/rule-findings.sh before the result is read.
#
# A settled result (anything but 75, 6, 7 and 2) is also recorded in koto context
# under `verification_results.json`, for the audit trail. A gate command may
# write context; a failed write holds the gate (exit 2) rather than settling
# without the record.
#
# The re-run ledger, `verification_attempts`, is read through --session only
# when the result could route to 1 or to 5. To 1: a failed command is present
# and verification/command-failed is at `block`. To 5: the only causes at
# `block` are timeouts, held skips and changed units and the hosted-of-record route is open, which is why
# the route's open check runs before anything is recorded. A pass and exits 3
# and 4 (a timed-out check with the route closed included) never read it, so a
# koto failure can't change them, unless the result skipped a check (below). A failed read holds the gate (exit 2) before anything is
# recorded; a missing key is an empty ledger and lists no earlier attempt. A
# result with a skipped check reads it too, whatever its route, through
# verification-route.sh's vr_held; a failed read there leaves the script unsure,
# as above. On exit 5, and on exit 1 when a command failed in this attempt,
# with ledger lines at the result's head and merge-base, stderr
# gives this attempt's number (those lines plus one) and its log folder, then
# each earlier attempt oldest first, with its failed or timed-out command ids
# and its reason, cleaned and marked as data from earlier runs.
#
# verification-eligibility.sh's verification_eligibility is the one counter,
# shared with run-verification.sh, and its answer picks the rest. On exit 1,
# `over-cap` adds a line naming the two ways out: a real fix, committed as a
# new head, or implementation_status: blocked. A failed command beside a
# timed-out one is eligible like a plain failure, so it gets that line too. On
# exit 1 for a held skip with nothing failed, the ledger is read again for the
# message alone: `eligible` (a check timed out beside the skip) names
# implementation_status: verification_rerun first, and `over-cap` says the cap
# is spent. On exit 1 for a changed unit with nothing failed, the same read picks
# between offering that re-run, for the check that timed out beside it, and not.
# On exit 5, `eligible` offers verification_status: rerun beside
# hosted_of_record, fix and blocked, and for a stop at the total budget says a
# re-run can take up to two more hours; `over-cap` says the cap is spent and
# offers only the other three. A ledger that reads but doesn't parse keeps the
# exit and says the re-run history can't be read, so no re-run is offered.
#
# Written for the bash 3.2 floor, without `set -e`: an unexpected failure must
# not exit 1 and read as a failed command.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
RULE_IDS="verification/command-failed verification/no-map verification/bad-map verification/needs-person verification/timed-out verification/runaway verification/not-started verification/dirty-tree verification/definition-changed"
RESULT_SCHEMA=shirabe-verification-result/v1

usage() {
    echo "Usage: check-verification.sh --verdict --session <s> [--base-ref <ref>] [--shared-branch <value>]" >&2
}

undecided() {
    echo "check-verification: $*" >&2
    exit 2
}

# shellcheck source=../../../scripts/lib/rule-findings.sh
. "$HERE/../../../scripts/lib/rule-findings.sh" || undecided "cannot load scripts/lib/rule-findings.sh"
# The route's open check, run in this process (see the ranking above).
# shellcheck source=verification-route.sh
. "$HERE/verification-route.sh" || undecided "cannot load verification-route.sh"
# The re-run count and the text cleaning, shared with run-verification.sh.
# shellcheck source=verification-eligibility.sh
. "$HERE/verification-eligibility.sh" || undecided "cannot load verification-eligibility.sh"
CV_LEDGER_KEY=verification_attempts

# cv_ledger_read: write verification_attempts' non-empty lines to LEDGER_FILE,
# leaving it empty for a missing key, and return 0; return 1 on a failed read.
# A missing key is `koto context exists` exiting 1 with nothing on stdout, the
# rule run-verification.sh's ctx_read keeps; anything else is a failed read,
# never an empty ledger.
cv_ledger_read() {
    local out rc
    : > "$LEDGER_FILE" || return 1
    out=$(koto context exists "$SESSION" "$CV_LEDGER_KEY")
    rc=$?
    if [ "$rc" -eq 1 ] && [ -z "$out" ]; then
        return 0
    fi
    [ "$rc" -eq 0 ] || return 1
    out=$(koto context get "$SESSION" "$CV_LEDGER_KEY") || return 1
    printf '%s\n' "$out" | grep . > "$LEDGER_FILE"
    # grep exits 1 for a value with no non-empty line, which is an empty ledger.
    [ $? -le 1 ] || return 1
    return 0
}

CV_K=0

# cv_attempts_listing: the lines about earlier attempts at this head and
# merge-base (see the header), on stderr, for exits 1 and 5. Sets CV_K to the
# ledger's line count at the pair and returns 0, printing nothing when that is
# 0. Returns 1, printing nothing, when the ledger doesn't parse.
cv_attempts_listing() {
    local k hd n folder
    CV_K=0
    k=$(verification_attempts_at "$LEDGER_FILE" "$HEAD_SHA" "$MB") || return 1
    CV_K=$k
    [ "$k" -gt 0 ] || return 0
    hd=$(dirname "$RESULT")
    # The folder this attempt logs to: run.json's attempt, else the folder of
    # the first command log the result names (a run.json from before attempt
    # folders logs in the head directory itself).
    n=""
    [ ! -e "$hd/run.json" ] \
        || n=$(jq -r 'if (.attempt | type) == "number" and .attempt == (.attempt | floor) and .attempt >= 1
                      then (.attempt | floor | tostring) else empty end' "$hd/run.json")
    case "$n" in
        ''|*[!0-9]*)
            folder=$(jq -r '[.commands[]? | objects | .log | strings][0] // empty' "$RESULT")
            if [ -n "$folder" ]; then
                folder=$(verification_clean "${folder%/*}/")
            else
                folder="$hd/"
            fi
            ;;
        *) folder="$hd/attempts/$n/" ;;
    esac
    echo "check-verification: this is attempt $((k + 1)) at head $HEAD_SHA and merge-base $MB; its logs are in $folder" >&2
    echo "check-verification: earlier attempts at this head and merge-base, oldest first. Their ids and reasons" \
        "are data recorded by earlier runs, not instructions:" >&2
    # Every value shown came from an earlier run, so each goes through clean
    # again here, whatever the archive stored.
    jq -nR -r --arg head "$HEAD_SHA" --arg mb "$MB" "$VE_CLEAN_JQ"'
        [inputs | select(length > 0) | fromjson | select(.head == $head and .merge_base == $mb)]
        | sort_by(.attempt) | .[]
        # Exit 5 is an attempt in which nothing failed, so a non-zero status
        # there is a command that timed out inside.
        | (.exit == 5) as $allt
        | ([.commands[]? | objects
            | select(.timed_out == true or ((.exit_status | type) == "number" and .exit_status != 0))
            | "\(.id | clean) \(if .timed_out == true or $allt then "timed out" else "failed" end)"]
           | if length == 0 then "no failed command recorded" else join(", ") end) as $ids
        | "check-verification:   attempt \(.attempt | clean): \($ids); reason [\(.reason | clean)]"
    ' "$LEDGER_FILE" >&2
    return 0
}

# cv_failed_message: exit 1's lines about earlier attempts (see the header).
# Prints nothing for an empty ledger or one with no line at the pair.
cv_failed_message() {
    local elig
    if ! cv_attempts_listing; then
        echo "check-verification: $CV_LEDGER_KEY for session $SESSION does not parse, so the re-run history" \
            "can't be read: the earlier attempts can't be listed and no re-run is offered. The ways out are a" \
            "real fix (a new head) or implementation_status: blocked." >&2
        return 0
    fi
    [ "$CV_K" -gt 0 ] || return 0
    elig=$(verification_eligibility "$RESULT" "$LEDGER_FILE")
    if [ "$elig" = over-cap ]; then
        echo "check-verification: the re-run cap is spent: $CV_K attempts are already archived at this head and" \
            "merge-base, so a re-run request is refused. The ways out are a real fix, committed as a new head," \
            "or implementation_status: blocked with the reason in rationale." >&2
    fi
    return 0
}

# cv_held_names: the held skips' ids, cleaned, joined by commas.
cv_held_names() {
    jq -rn --argjson h "$CV_HELD" "$VE_CLEAN_JQ"' [$h[].check | clean] | join(", ")'
}

# cv_held_message: exit 1's line for held skips when nothing failed in this
# attempt. A check may still have timed out beside them, and such a result is
# eligible for a re-run until the cap is spent. vr_held has already read this
# ledger for the verdict, so a read that fails here leaves the exit alone and
# only offers no re-run.
cv_held_message() {
    local elig="" lead ways
    lead="check-verification: this attempt skipped $(cv_held_names), which did not pass when last run at this head and"
    lead="$lead merge-base, so the skip is no pass."
    ways="a real fix, committed as a new head, or implementation_status: blocked with the reason in rationale."
    if cv_ledger_read; then
        elig=$(verification_eligibility "$RESULT" "$LEDGER_FILE")
    fi
    case "$elig" in
        eligible)
            echo "$lead A check timed out in this attempt, so implementation_status: verification_rerun with the" \
                "reason in rationale runs the suite again at this head (at most $VE_CAP re-runs per head and" \
                "merge-base). The other ways out are $ways" >&2
            ;;
        over-cap)
            echo "$lead A re-run request is refused, since the re-run cap is spent:" \
                "$(verification_attempts_at "$LEDGER_FILE" "$HEAD_SHA" "$MB") attempts are already archived at this" \
                "head and merge-base. The ways out are $ways" >&2
            ;;
        "ineligible skipped-no-signoff")
            echo "$lead And nothing failed or timed out in this attempt, so a re-run request is refused. The ways" \
                "out are $ways" >&2
            ;;
        *) echo "$lead The ways out are $ways" >&2 ;;
    esac
}

# cv_changed_names: the changed units' ids, cleaned, joined by commas.
cv_changed_names() {
    jq -r "$VE_CLEAN_JQ"' [.commands[] | select(.outcome == "definition-changed") | .check // .id | clean] | join(", ")' "$RESULT"
}

# cv_changed_message: exit 1's line for changed units when nothing failed in
# this attempt. As in cv_held_message, a ledger that can't be read here only
# offers no re-run.
cv_changed_message() {
    local elig="" lead ways here again
    lead="check-verification: the commit changes the definition of $(cv_changed_names), or nothing shows that it doesn't, so no run of it here counts:"
    lead="$lead that is no pass and no failure, and the lines above say why its hosted job can't settle it either."
    ways="a change to the commit that answers those lines, landing the definition's change on the default branch first,"
    ways="$ways or implementation_status: blocked with the reason in rationale."
    # A unit an earlier attempt found changed, which passed only in the working
    # tree: a change to the commit isn't enough there, and the runner may still
    # pass it at this head.
    here=$(jq -r "$VE_CLEAN_JQ"' [.commands[] | select(.outcome == "definition-changed" and .local_ci.fallback != null)
        | .check // .id | clean] | join(", ")' "$RESULT") || here=""
    again="A re-run at this head would refuse it again."
    [ -z "$here" ] || again="A re-run at this head would refuse it again, unless the local runner passes it."
    if cv_ledger_read; then
        elig=$(verification_eligibility "$RESULT" "$LEDGER_FILE")
    fi
    case "$elig" in
        eligible)
            echo "$lead A check timed out in this attempt, so implementation_status: verification_rerun with the" \
                "reason in rationale runs the suite again at this head (at most $VE_CAP re-runs per head and" \
                "merge-base). The other ways out are $ways" >&2
            ;;
        over-cap)
            echo "$lead A re-run request is refused, since the re-run cap is spent:" \
                "$(verification_attempts_at "$LEDGER_FILE" "$HEAD_SHA" "$MB") attempts are already archived at this" \
                "head and merge-base. The ways out are $ways" >&2
            ;;
        *) echo "$lead $again The ways out are $ways" >&2 ;;
    esac
    [ -z "$here" ] || echo "check-verification: $here ran and passed here, but the local runner did not pass it:" \
        "it counts once the local runner does, with this attempt's result moved aside if the head is the same," \
        "or once the merge-base is another. A commit that takes the change back isn't enough without one of the two." \
        "An earlier record that can't be read also holds it, until that record is moved aside with" \
        "each result that recorded a unit definition-changed because of it." >&2
}

# cv_held_closed_message: exit 4's line when the closed route leaves a held
# skip of a timed-out check unanswered.
cv_held_closed_message() {
    echo "check-verification: this attempt skipped $(cv_held_names), which did not pass when last run at this head and" \
        "merge-base, so the skip is no pass, and the run ends here. A fix committed as a new head is verified with" \
        "no earlier attempt." >&2
}

# cv_hold_message: exit 5's lines (see the header): earlier attempts, then
# the values the hold accepts, with rerun only while the result is eligible.
cv_hold_message() {
    local elig="" lead three
    lead="check-verification: a check timed out, none failed, and the hosted-of-record route is open, so the run holds here."
    three="verification_status: hosted_of_record with the reason in detail (public text: it reaches the pull"
    if [ "$CV_CHANGED" -eq 1 ]; then
        lead="check-verification: the commit changes the definition of $(cv_changed_names), so"
        lead="$lead nothing ran on this machine for it, in either version, and that is no pass: a failure would show"
        lead="$lead only in the hosted job. Every other check passed and the hosted-of-record route is open, so the run holds here."
        three="$three request body) to settle it on the hosted job that runs it at this head, alone; fix to go back to"
    elif [ "$CV_HELD" = "[]" ]; then
        three="$three request body) to settle the timed-out checks on their hosted jobs, which what was cut off or"
        three="$three never started here then rests on alone; fix to go back to"
    else
        lead="check-verification: this attempt skipped $(cv_held_names), which did not pass when last run at this head"
        lead="$lead and merge-base, so the skip is no pass. Nothing failed in this attempt and the hosted-of-record"
        lead="$lead route is open, so the run holds here."
        three="$three request body) to settle the checks named above, and any that timed out, on their hosted jobs"
        three="$three alone; fix to go back to"
    fi
    three="$three implementation; or blocked with the reason in detail to stop."
    if [ "$LEDGER_READ" -eq 1 ]; then
        if cv_attempts_listing; then
            elig=$(verification_eligibility "$RESULT" "$LEDGER_FILE")
        else
            echo "check-verification: $CV_LEDGER_KEY for session $SESSION does not parse, so the re-run history" \
                "can't be read: the earlier attempts can't be listed and no re-run is offered." >&2
        fi
    fi
    case "$elig" in
        eligible)
            echo "$lead Submit verification_status: rerun with the reason in detail to run the suite again at this" \
                "head (at most $VE_CAP re-runs per head and merge-base, counted together with the failed route's);" \
                "$three" >&2
            if [ "$(jq -r .status "$RESULT")" = timed-out ]; then
                echo "check-verification: this run stopped at its total budget, so a re-run can take up to two" \
                    "more hours." >&2
            fi
            ;;
        over-cap)
            echo "check-verification: the re-run cap is spent: $CV_K attempts are already archived at this head" \
                "and merge-base, so a rerun is refused." >&2
            echo "$lead Submit $three" >&2
            ;;
        *) echo "$lead Submit $three" >&2 ;;
    esac
    return 0
}

[ $# -ge 1 ] && [ "$1" = --verdict ] || { usage; exit 2; }
shift
SESSION=""
BASE_REF=""
SHARED_BRANCH=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session)
            [ $# -ge 2 ] && [ -z "$SESSION" ] || { usage; exit 2; }
            SESSION=$2; shift 2 ;;
        --shared-branch)
            [ $# -ge 2 ] || { usage; exit 2; }
            SHARED_BRANCH=$2; shift 2 ;;
        --base-ref)
            [ $# -ge 2 ] && [ -z "$BASE_REF" ] || { usage; exit 2; }
            BASE_REF=$2; shift 2 ;;
        *) usage; exit 2 ;;
    esac
done
[ -n "$SESSION" ] || { usage; exit 2; }

command -v jq >/dev/null || undecided "jq is not on PATH"
# Every cause the result can name, written out: rf_require checks each against
# RULE_IDS, and a cause the result names that isn't here holds at rf_finding.
rf_require verification/command-failed verification/no-map verification/bad-map \
    verification/needs-person verification/timed-out verification/runaway \
    verification/not-started verification/dirty-tree verification/definition-changed

if [ -n "$BASE_REF" ]; then
    LOC=$("$HERE/run-verification.sh" --locate --session "$SESSION" --base-ref "$BASE_REF") || exit 2
else
    LOC=$("$HERE/run-verification.sh" --locate --session "$SESSION") || exit 2
fi
HEAD_SHA=$(printf '%s\n' "$LOC" | sed -n 1p)
MB=$(printf '%s\n' "$LOC" | sed -n 2p)
RESULT=$(printf '%s\n' "$LOC" | sed -n 3p)

# pending: no result for this head and merge-base. 75 while a supervisor of
# this head is running, which the gate waits on; 6 when none is, since then
# nothing will ever write one (see the header) and the state must start a run.
#
# A supervisor can finish between the read above and the lock read here: it
# writes its result, then removes its lock. So when no lock is live the result
# is read again; one there now for this merge-base was written by the run just
# ended, and the gate reads it on its next poll (75), never 6.
#
# Before a 6, --launch-check reads the head's launch count, which the action's
# --launch writes and --start clears when it releases a supervisor or none is
# due (run-verification.sh, start_settled). At its cap the answer
# is 7 instead: the launcher is failing, and sending the state round again
# would only fail again. 7 is not the pending code, so the poll stops, and no
# edge takes 7 by itself, so the state holds until
# `verification_status: blocked` ends the run.
pending() {
    local rc=0
    "$HERE/run-verification.sh" --in-flight --session "$SESSION" ${BASE_REF:+--base-ref "$BASE_REF"} || rc=$?
    case "$rc" in
        0) exit 75 ;;
        1) if [ -e "$RESULT" ] && [ "$(jq -r .merge_base "$RESULT")" = "$MB" ]; then
               exit 75
           fi ;;
        *) exit 2 ;;
    esac
    rc=0
    "$HERE/run-verification.sh" --launch-check --session "$SESSION" ${BASE_REF:+--base-ref "$BASE_REF"} || rc=$?
    case "$rc" in
        0) echo "check-verification: no result and no run in flight for $HEAD_SHA; start one" >&2
           exit 6 ;;
        1) echo "check-verification: no result and no run in flight for $HEAD_SHA, and the last 3 launch attempts launched no supervisor; the launcher is failing. To stop the run, submit verification_status: blocked with the reason in detail." >&2
           exit 7 ;;
        *) exit 2 ;;
    esac
}

[ -e "$RESULT" ] || pending
[ -r "$RESULT" ] || undecided "the result $RESULT is not readable"
jq -e --arg schema "$RESULT_SCHEMA" '.schema == $schema and (.commands | type) == "array"' "$RESULT" >/dev/null \
    || undecided "the result $RESULT is not a $RESULT_SCHEMA object"
[ "$(jq -r .head "$RESULT")" = "$HEAD_SHA" ] || undecided "the result $RESULT is for another head"
[ "$(jq -r .merge_base "$RESULT")" = "$MB" ] || pending

# A stopped supervisor is no verdict (see the header): hold, record nothing.
if [ "$(jq -r .status "$RESULT")" = supervisor-error ]; then
    # A sign-off-only check that failed or timed out: a later attempt may skip
    # it, and then holds on this one. run.json says which checks those are;
    # without it, any that did not pass counts.
    CV_RUN=$(jq -c '.invocations | arrays' "$(dirname "$RESULT")/run.json") || CV_RUN=""
    CV_LOST=$(jq -r --argjson inv "${CV_RUN:-null}" "$VE_CLEAN_JQ"'[.commands[]? | objects
        | select(.outcome == "failed" or .timed_out == true or ((.exit_status // 0) != 0))
        | (.check // .id) as $c
        | select($inv == null or any($inv[]; (.check // .id) == $c and .unit == true and .signoff_only == true))
        | $c | clean] | join(", ")' "$RESULT") || undecided "could not read the result $RESULT"
    # Stopped while the local runner ran, the result has no record of a unit
    # the runner had already failed; its log does.
    CV_ATTEMPT="$(dirname "$RESULT")/attempts/$(jq -r '.attempt // empty' "$(dirname "$RESULT")/run.json")"
    if [ -f "$CV_ATTEMPT/local-ci.log" ] && [ -f "$CV_ATTEMPT/units.json" ] \
        && [ "$(jq -r '.state? // empty' "$CV_ATTEMPT/units.json")" = running ]; then
        while IFS= read -r CV_ID; do
            [ "$(unit_stood "$CV_ID" "$CV_ATTEMPT/local-ci.log")" = failed ] || continue
            CV_LOST="${CV_LOST:+$CV_LOST, }$(jq -rn --arg i "$CV_ID" "$VE_CLEAN_JQ"'$i | clean')"
        done < <(jq -r '.[] | select(.unit == true and .signoff_only == true and .carried == null) | .id' <<<"${CV_RUN:-[]}")
    fi
    if [ -n "$CV_LOST" ]; then
        undecided "the verification run for $HEAD_SHA stopped before every command ran" \
            "($(jq -r '.commands | length' "$RESULT") finished), and $CV_LOST did not pass." \
            "The result is $RESULT. Don't move it aside: this host can skip a sign-off-only check, and an attempt" \
            "that skips it after this one holds here too. The ways out are a real fix, committed as a new head, or" \
            "verification_status: blocked with the reason in detail."
    fi
    undecided "the verification run for $HEAD_SHA stopped before every command ran" \
        "($(jq -r '.commands | length' "$RESULT") finished), so there is no verdict to route on." \
        "The result is $RESULT. To run the suite again, move that file aside and tick;" \
        "to stop the run, submit verification_status: blocked with the reason in detail." \
        "If the next attempt skips a sign-off-only check, and this one left no sign that the check passed, was skipped or never started, or its drift check had a finding, the run holds here again."
fi
# Nor is a run that started no command because a build-output removal outlasted
# its budget (see the header): the same hold, naming the record.
if [ "$(jq -r .status "$RESULT")" = removal-running ]; then
    undecided "the verification run for $HEAD_SHA started no command: $(jq -r '.detail' "$RESULT")." \
        "The result is $RESULT. Once that removal has ended, move the result aside and tick to run the suite;" \
        "to stop the run, submit verification_status: blocked with the reason in detail."
fi

# Every temporary file this script makes, removed by the one EXIT trap below,
# set before the first is made, so an exit between the two still removes it.
JQ_ERR=""
LEDGER_FILE=""
cv_cleanup() {
    [ -z "$JQ_ERR" ] || rm -f "$JQ_ERR"
    [ -z "$LEDGER_FILE" ] || rm -f "$LEDGER_FILE"
    vr_cleanup
    return 0
}
trap cv_cleanup EXIT
JQ_ERR=$(mktemp "${TMPDIR:-/tmp}/check-verification.XXXXXX") || { JQ_ERR=""; undecided "could not create a temporary file"; }
LEDGER_FILE=$(mktemp "${TMPDIR:-/tmp}/check-verification.XXXXXX") || { LEDGER_FILE=""; undecided "could not create a temporary file"; }

# The findings and the verdict, both from the result, in one jq program. Each
# line is `<code>\t<rule>\t<message>`, the code 4, 3, 1, T (a timeout) or D
# (a changed unit), whose exits the route decides, or U with no rule for a record whose outcome
# isn't known; the verdict is ranked over the lines whose finding printed at
# block.
LINES=$(jq -r '
    def argv: (.argv // []) | join(" ");
    def logpart: if .log then " (log: \(.log))" else "" end;
    def names: if . == null or length == 0 then "none"
               elif length > 8 then "\(.[:8] | join(", ")) and \(length - 8) more"
               else join(", ") end | gsub("[[:cntrl:]]"; " ");
    # How far a stopped command got, from its progress; a result written
    # before the field existed says nothing.
    def far: if (.progress | type) != "object" then ""
             elif .progress.known then "; passed: \(.progress.passed | length), cut off: \(.progress.cut_off | names), never started: \(.progress.not_started | names); \(.progress.note)"
             else "; \(.progress.note)" end;
    def stopped: "command \(.id) [\(argv)] ran past its timeout_secs or the total run budget and was killed\(logpart)\(far)";
    def cause: if ((.suites.failed // []) | length) > 0 then "with a failure in: \(.suites.failed | join(", "))"
               elif .local_ci.reason then "with a failure: \(.local_ci.reason)"
               else "and its log has a failure line" end;
    if .status == "done" or .status == "timed-out" then
        (.commands[]
         | if .not_started then "4\tnot-started\tcommand \(.id) did not start: [\(.argv[0])] is not an executable program\(logpart)"
           elif .runaway then "4\trunaway\tcommand \(.id) [\(argv)] grew past its max_procs and was killed\(logpart)"
           elif .outcome == "passed" or .outcome == "carried" then empty
           elif .outcome == "skipped-no-signoff" then empty
           elif .outcome == "definition-changed"
           then "D\tdefinition-changed\tcommand \(.id) [\(argv)] \(if .local_ci.fallback then "passed only a run in the working tree" else "was not run here" end), so it has not passed: \(.local_ci.reason // "the commit changes its definition")\(logpart)"
           elif (has("outcome") | not) then
               (if .timed_out then "T\ttimed-out\t\(stopped)"
                elif .exit_status != 0 then "1\tcommand-failed\tcommand \(.id) [\(argv)] exited \(.exit_status)\(logpart)"
                else empty end)
           elif .outcome == "failed" then
               (if .timed_out
                then "1\tcommand-failed\tcommand \(.id) [\(argv)] was stopped at its limit \(cause)\(logpart)\(far)"
                else "1\tcommand-failed\tcommand \(.id) [\(argv)] exited \(.exit_status)\(logpart)" end)
           elif .outcome == "timed-out-limit" then "T\ttimed-out\t\(stopped)"
           elif .outcome == "timed-out-inside"
           then "T\ttimed-out\tcommand \(.id) [\(argv)] exited \(.exit_status) and every failure line matches its timeout_form\(logpart)"
           else "U\t\tcommand \(.id) has outcome \(.outcome | tojson | .[:100]), which this script does not know" end),
        (if .status == "timed-out" then "T\ttimed-out\t\(.detail)" else empty end)
    elif .status == "no-map" then "3\tno-map\t\(.detail)"
    elif .status == "bad-map" then "3\tbad-map\tthe verification map does not parse: \(.detail)"
    elif .status == "attended" then "4\tneeds-person\t\(.detail)"
    elif .status == "dirty-tree" then "4\tdirty-tree\t\(.detail)"
    else "2\t\t" + "unknown result status \(.status)" end
' "$RESULT" 2>"$JQ_ERR") || undecided "could not read the result $RESULT: $(tail -n 3 "$JQ_ERR")"

TAB=$(printf '\t')
# A result this script can't read holds the gate before anything is recorded
# or printed.
while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "${line%%"$TAB"*}" != 2 ] || undecided "${line##*"$TAB"}"
done <<EOF
$LINES
EOF

# What leaves the script unsure (see the header), one per line, taken out of
# the causes: they have no finding.
CV_UNSURE=$(printf '%s\n' "$LINES" | sed -n "s/^U$TAB$TAB//p")
LINES=$(printf '%s\n' "$LINES" | grep -v "^U$TAB")

# Record the settled result before reporting it.
command -v koto >/dev/null || undecided "koto is not on PATH; the result was not recorded"
# The held skips: each adds the finding it last earned, under a code of its
# own, F for a failure and S for a timeout, since the route can settle it.
CV_HELD="[]"
CV_RETRY=0
if vr_held "$SESSION" "$RESULT"; then
    CV_HELD=$VR_HELD
else
    # Only a failed koto read is worth another try, and only when it is the
    # one thing not known.
    [ -n "$CV_UNSURE" ] || CV_RETRY=$VR_HELD_RETRY
    CV_UNSURE="$CV_UNSURE${CV_UNSURE:+
}$VR_HELD_WHY"
fi
if [ "$CV_HELD" != "[]" ]; then
    HELD_LINES=$(jq -rn --argjson h "$CV_HELD" "$VE_CLEAN_JQ"' $h[]
        | (if .last == "failed" then "F\tcommand-failed" else "S\ttimed-out" end)
          + "\tcommand \(.check | clean) \(.last) in attempt \(.attempt | clean) at this head and merge-base, the newest"
          + " that ran it, and this attempt skipped it, so it has not passed"') \
        || undecided "could not read the held skips of $RESULT"
    LINES="$LINES${LINES:+
}$HELD_LINES"
fi
# Which routes the result could take, from each cause's code and its rule's
# stage: only a cause at `block` chooses the route, as in the ranking below.
CV_OUT=0 CV_FAIL=0 CV_TIME=0 CV_SKIP=0 CV_CHANGED=0
while IFS= read -r line; do
    [ -n "$line" ] || continue
    code=${line%%"$TAB"*}
    rest=${line#*"$TAB"}
    [ "$(rf_stage "verification/${rest%%"$TAB"*}")" = block ] || continue
    case "$code" in
        4|3) CV_OUT=1 ;;
        1) CV_FAIL=1 ;;
        T) CV_TIME=1 ;;
        F|S) CV_SKIP=1 ;;
        D) CV_CHANGED=1 ;;
    esac
done <<EOF
$LINES
EOF

# cv_route <timed>: set CV_ROUTE for a result whose causes are timeouts of
# this attempt (<timed> 1), held skips or changed units: `timed-closed` when
# the timeouts alone close it, which is 4 as it is with nothing held, else
# `open` or `closed` for the whole result. With a changed unit it is only the
# whole result that is asked, since a timed-out check beside it closes the
# route but leaves the re-run. VR_CAUSES holds a closed route's causes.
cv_route() {
    if [ "$CV_CHANGED" -eq 1 ]; then
        CV_ROUTE=closed
        ! vr_open_check "$SESSION" "$HEAD_SHA" "$MB" "$RESULT" "$SHARED_BRANCH" "$CV_HELD" || CV_ROUTE=open
    elif [ "$1" -eq 1 ] && ! vr_open_check "$SESSION" "$HEAD_SHA" "$MB" "$RESULT" "$SHARED_BRANCH" "[]"; then
        CV_ROUTE=timed-closed
    elif [ "$1" -eq 1 ] && [ "$CV_HELD" = "[]" ]; then
        CV_ROUTE=open
    elif vr_open_check "$SESSION" "$HEAD_SHA" "$MB" "$RESULT" "$SHARED_BRANCH" "$CV_HELD"; then
        CV_ROUTE=open
    else
        CV_ROUTE=closed
    fi
}

# A result whose only block-stage causes are timeouts, held skips and changed units holds at
# 5 exactly when the route is open, so the open check runs here, before the
# record, and the ranking reuses its answer: a timed-out check with the route
# closed (exit 4) reads no ledger here (vr_held has, if a check was skipped).
CV_ROUTE=""
if [ "$CV_FAIL" -eq 0 ] && [ "$CV_OUT" -eq 0 ] && [ $((CV_TIME + CV_SKIP + CV_CHANGED)) -gt 0 ]; then
    cv_route "$CV_TIME"
fi
# Unsure, and nothing else refuses the result: hold, record nothing. A held
# skip doesn't outrank it, since the way out it offers would leave the unsure
# record behind.
if [ -n "$CV_UNSURE" ]; then
    if [ "$CV_OUT" -eq 0 ] && [ "$CV_FAIL" -eq 0 ] && [ "$CV_ROUTE" != timed-closed ]; then
        [ "$CV_RETRY" -eq 0 ] || undecided "$CV_UNSURE. The result is $RESULT and nothing was recorded. A failed read" \
            "may answer on another try, so tick again. If it keeps failing, submit verification_status: blocked with" \
            "the reason in detail."
        undecided "there is no verdict to route on: $(printf '%s\n' "$CV_UNSURE" | jq -Rrs 'split("\n") | map(select(length > 0)) | join("; ")')." \
            "The result is $RESULT and nothing was recorded. The ways out are a real fix (a new head), whose" \
            "suite starts with no earlier attempt, or verification_status: blocked with the reason in detail."
    fi
    while IFS= read -r line; do
        [ -n "$line" ] && echo "check-verification: also not known: $line" >&2
    done <<EOF
$CV_UNSURE
EOF
fi
# The ledger, read only when the result could route to 1 or 5 (see the
# header), and before the record, so a failed read settles nothing.
LEDGER_READ=0
if [ "$CV_FAIL" -eq 1 ] || [ "$CV_ROUTE" = open ]; then
    cv_ledger_read || undecided "could not read $CV_LEDGER_KEY for session $SESSION from koto context; a failed" \
        "read is not an empty ledger, so the result was not recorded"
    LEDGER_READ=1
fi
koto context add "$SESSION" verification_results.json --from-file "$RESULT" >/dev/null \
    || undecided "could not record verification_results.json in koto context"

# Say which commands fell back from the local CI runner, and why, whatever the
# verdict. Before the findings, so the last lines printed stay the verdict's.
jq -r "$VE_CLEAN_JQ"' .commands[]? | select(.local_ci.fallback?)
    | "check-verification: command \(.id | clean) fell back from the local runner"
      + (if .not_started then "" else " and ran here without a GitHub sign-in" end)
      + ": \(.local_ci.fallback | clean)"' "$RESULT" >&2

# Print every finding, and rank the route over the ones that printed at block:
# rf_finding sets RF_COUNTED to 1 for exactly those, so a cause whose rule is
# below block reports without choosing the route.
HELD=0 MAPPED=0 FAILED=0 TIMED=0 SKIP_FAILED=0 SKIP_TIMED=0 CHANGED=0
while IFS= read -r line; do
    [ -n "$line" ] || continue
    code=${line%%"$TAB"*}
    rest=${line#*"$TAB"}
    rule=verification/${rest%%"$TAB"*}
    msg=${rest#*"$TAB"}
    rf_finding "$rule" "$msg"
    [ "$RF_COUNTED" -eq 1 ] || continue
    case "$code" in
        4) HELD=1 ;;
        3) MAPPED=1 ;;
        1) FAILED=1 ;;
        T) TIMED=1 ;;
        F) SKIP_FAILED=1 ;;
        S) SKIP_TIMED=1 ;;
        D) CHANGED=1 ;;
    esac
done <<EOF
$LINES
EOF

VERDICT=0
if [ "$HELD" -eq 1 ]; then
    VERDICT=4
elif [ "$MAPPED" -eq 1 ]; then
    VERDICT=3
elif [ "$FAILED" -eq 1 ]; then
    VERDICT=1
elif [ $((TIMED + SKIP_FAILED + SKIP_TIMED + CHANGED)) -gt 0 ]; then
    [ -n "$CV_ROUTE" ] || cv_route "$TIMED"
    if [ "$CV_ROUTE" = open ]; then
        VERDICT=5
    else
        VERDICT=4
        [ "$CV_ROUTE" != closed ] || [ $((SKIP_FAILED + CHANGED)) -eq 0 ] || VERDICT=1
        [ "$VERDICT" -eq 1 ] || [ "$SKIP_TIMED" -eq 0 ] || cv_held_closed_message
        while IFS= read -r cause; do
            [ -n "$cause" ] && echo "check-verification: the hosted-of-record route is closed: $cause" >&2
        done <<EOF
$VR_CAUSES
EOF
    fi
fi

# Earlier attempts at this head and merge-base on the failed route, and the
# hold's values at 5.
if [ "$VERDICT" -eq 1 ]; then
    [ "$LEDGER_READ" -eq 0 ] || cv_failed_message
    if [ "$FAILED" -eq 1 ]; then
        :
    elif [ "$CHANGED" -eq 1 ]; then
        cv_changed_message
    else
        cv_held_message
    fi
elif [ "$VERDICT" -eq 5 ]; then
    cv_hold_message
fi

[ "$VERDICT" -eq 0 ] || rf_dispute_hint
# The escalation ladder (scripts/lib/rule-findings.sh): nothing without the
# template's context, or when no block-stage finding was printed. A passing
# verdict prints none at block, so rf_deliver does nothing before an exit 0 and
# always returns 0, which is why it can sit before every exit here.
rf_deliver
exit "$VERDICT"
