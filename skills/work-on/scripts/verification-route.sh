#!/usr/bin/env bash
# verification-route.sh -- the hosted-of-record route: whether a timed-out
# verification may stand on the hosted jobs that run the same suites, the
# record of taking it, and the read that settles that record.
# Part of the work-on skill
#
# A verification check that timed out locally, with no check failed, may be
# settled by the hosted job its map row declares (`hosted`), run at the same
# head on the pull request. So may a check this attempt skipped
# (skipped-no-signoff) that failed or timed out in the newest earlier attempt
# at the same head and merge-base that ran it: a held skip
# (verification-eligibility.sh's verification_held_skips). So may a coverage
# unit whose definition the commit changes (definition-changed), which nothing
# ran locally under that definition, on conditions of its own: "A changed unit"
# below. This script holds every decision the route makes, so the verdict, the
# gates and the body check share one implementation:
# check-verification.sh sources it for --open's check (in-process, never a
# second process), check-pr-output.sh sources it for the body-line check, and
# the work-on template's gates run its modes.
#
#   --open --session <s> [--shared-branch <v>]
#       0 the route is open for this head's stored result; 1 it is closed,
#       one stderr line per cause (all of them, not the first); 2 usage or a
#       missing tool. A routing gate: no finding. Closed by: no result, or one
#       for another head or merge-base; a supervisor-error, dirty-tree, no-map,
#       bad-map or attended result; a result that predates the route (no
#       finished_at, or a record without outcome or check); a not-started or
#       runaway command; a failed check; a budget stop that left commands
#       unstarted; no timed-out check, no held skip and no changed unit; one
#       of the first two whose row in the
#       merge-base's map declares no hosted jobs; a skipped check whose
#       earlier attempts can't be read; an outcome this script doesn't know; a
#       missing or bad map at the merge-base; a dirty tree; a diff from the
#       merge-base touching a path that decides what the hosted job runs
#       (vr_closing_paths, with the suite list's own paths when a check is a
#       coverage unit), or a check-skill.tsv edited other than by added rows
#       (both vr_diff_check); a changed unit that misses one of its
#       conditions.
#       A child of /execute is not refused: /execute collects its record for
#       the shared or node pull request (--collect). The one exception is a
#       changed unit: with --shared-branch the route is closed for it.
#   --record [--reason <text>] [--head <sha> --child <session>@<head>]...
#       Writes the koto key hosted_of_record, replacing any earlier one. The
#       reason is --reason, else the context key hosted_route_reason, cleaned
#       by vr_sanitize_reason; empty is 1. For the run's own result the route
#       must be open (1 with the causes otherwise). With --child (a parent run
#       recording for a shared or node pull request's head, given by --head),
#       each named child's stored result supplies parts that carry `session`
#       and `result_head`; the parent checks the diff itself. koto failing is
#       2.
#   --check-record [--head <sha>]
#       0 the key is valid for <sha> (default HEAD), 1 it isn't
#       (vr_validate_record; causes on stderr), 2 it can't be read (absent, or
#       koto failing).
#   --read [--head <sha>]
#       Reads each recorded job's latest attempt at the record's head from the
#       Actions API. 0 every job concluded success: the key is filled with
#       run_id, conclusion and attempt, and the body's lines are rewritten with
#       run links (gh pr edit --body-file, only when the body changed). 1 a
#       refusal (a job concluded anything else, zero or two jobs of the
#       declared name in a completed run, an unreadable response, the pull
#       request's head is not the record's, a cross-repository pull request,
#       an invalid record, or for a changed unit a base that isn't the default
#       branch, can't be read or changed after the run), one stderr line per refusing job naming check, job
#       and commit. 75 a job is pending, queued or absent, or GitHub refused a
#       call because a quota is used up, and 120 minutes have not passed since
#       taken_at. 3 the same past 120 minutes: failure_reason is written to
#       koto context naming the jobs, or the refusal, and the commit. 2 the
#       key can't be read, a write failed, or the pull request merged and its
#       runs can't be told from another's ("A merged pull request" below). The
#       wait is measured from taken_at, so it is not charged to the 7,200 s run
#       budget.
#       The head's runs are listed once and each run's jobs once, however many
#       recorded jobs share them. "The wait between reads" below says when a
#       75 is answered with no call at all.
#   --settled [--head <sha>]
#       0 no key; 0 the key validates, every run_id is filled, and each filled
#       run, re-read from the API, is the declared workflow's pull_request run
#       for this pull request at the record's head, at the recorded attempt,
#       holding exactly one job of the declared name concluded success, and
#       no check's unit has a local sign-off at that commit; for a changed
#       unit, the pull request's base is asked as --read does; for a changed
#       command, the body opens with the lines about it. 1 any
#       of that fails (a hand-filled key fails here, which sends the run to
#       the read), or GitHub refused a call because a quota is used up. 2 the
#       key or the pull request can't be read, or --read's last case. Draft or
#       not doesn't matter.
#   --ready [--head <sha>]
#       0 --settled holds for an existing key, the pull request is no longer a
#       draft and every body line carries its run links; 1 otherwise (no key
#       is 1 here); 2 can't read.
#   --mark-ready [--head <sha>]
#       Re-reads the pull request's head; when it is still the record's and
#       --settled holds, runs `gh pr ready`. 1 otherwise, saying why.
#   --lines
#       Prints one `Hosted of record:` line per recorded check and the reason
#       line, for a key at the current head; 1 when there is none. For a
#       changed command, the lines about it come first, with a blank line after
#       them: those open the body. The agent puts them all in the body
#       verbatim; it never types them.
#   --collect --head <sha> [--base <ref>] [--child <session>]...
#       /execute's record for a shared or node pull request at <sha>, built
#       from the children's own hosted_of_record keys (the children named, or
#       every child `koto workflows --children <s>` lists). Each child's key
#       must validate against that child's stored result and map, and the
#       whole diff from the merge-base of <ref> (default origin's default
#       branch) and <sha> must pass vr_diff_check. The key gets the union of
#       the children's checks (each part naming its child), one reason built
#       from the children's (each distinct one once, in the children's
#       order), and taken_at from this clock. A key that already validates at
#       <sha> is kept, so its taken_at goes on measuring the wait. 0 recorded
#       or kept; 4 no child took the route (nothing written); 1 refused
#       (causes on stderr; nothing written); 2 can't read or write.
#   --parent-read --pr <url> [--base <ref>] [--child <session>]...
#       --collect at the pull request's head, then --read over that key. No
#       child took the route: 0, nothing read. Otherwise --collect's 1 or 2,
#       or --read's exit.
#
# Options for every mode but --open: --key <k> names the key
# (hosted_of_record, or run/hosted/<node> for a coordinated node's record);
# --pr <url> names the pull request, in place of context's pr_url or the
# checked-out branch; --work-tree <dir> runs the git reads there (a node's
# worktree; --collect stores it in the key as work_tree, and a later read of
# the key uses it when no --work-tree is given); --child-dir <dir> runs the
# children's koto reads there (a coordinated node's worktree, where its work
# items' sessions were opened), and without it a read of the key uses its
# work_tree for them too. --read --dry-run decides as --read does and
# writes nothing (no key, no body edit, no failure_reason). --ready
# --absent-ok answers 0 when there is no key. --mark-ready --absent-ok --pr
# <url>, with no key, runs `gh pr ready <url>` when no child (as --collect
# finds them) holds hosted_of_record, and refuses (1) while one does: it is a
# parent's ready call, the plain one when nobody took the route. Without them
# every mode behaves as it did before they existed. --parent-read with no
# child record reads nothing from GitHub.
#
# --read refuses a green job too (1) when a local sign-off of the check's unit
# was posted at that commit, which may have let the job skip the unit
# (vr_signed_off).
#
# A changed unit. The local runner takes a unit's definition from the default
# branch and never starts one the commit changes, so its record is neither a
# pass nor a failure, and only the hosted job, which runs the commit's own
# definition, has a result at this head. The route is open for it when all of
# these hold, and a condition that can't be read is one that doesn't:
#   - every check to settle is a changed unit: one beside a timed-out check or
#     a held skip waits for a run in which those pass;
#   - verification-changed.sh finds that the unit's paths only gained entries,
#     in the map and in its suite list, or that its suite list entry's command
#     changed alone, and that a job the pull request starts runs that entry
#     from an unchanged workflow. The jobs come from that lookup, not from the
#     map row's `hosted`;
#   - vr_diff_check passes over both pairs that library compares. The map, the
#     suite lists the units name and the workflow files don't close it here,
#     since the library has compared them; every other closing path does;
#   - the run is no child of /execute, whose pull request carries other
#     children's changes too. --collect refuses such a child's record.
# --read and --settled then ask two things more. The pull request goes into the
# default branch the library compared with, and its base hasn't changed since
# the job's run was created (vr_base): the job tests the head merged into the
# base, so another base's own edit of the check would be in no comparison. It is
# asked each time, since a base can change after the record. And the green job's log has to
# show that it ran the unit's entry and that the entry passed (vr_ran_entry),
# since a job is green too when the entry skipped itself or its paths didn't
# match. A log that can't be read settles nothing. The log is the job's own
# word: the suites' output is in it too, so a suite written to forge the
# runner's line could. That can't turn a failure into a pass, since an entry
# that failed fails the job, and one that skipped itself leaves its own line.
#
# A changed command. A green job says only that the branch's own command
# passed, and that command can be one that always does. So the pull request
# shows both, in lines this script writes from the two commits it compared
# (vr_changed_lines): the old and the new command of each such check, and its
# old and new `reason` when that changed, since the reason says what the check
# is for and a reader judges the new command by it. The body has to open with
# them, as written and in that order, and a blank line has to follow, or
# --settled, --ready and --mark-ready settle nothing. The place is part of the
# condition: text above a line can take it out of what GitHub shows (an HTML
# comment does), and text below one can't. No other line may read like one of
# them. --lines prints them for the draft, and --read writes the body that way
# when it isn't: it takes out every line that reads like one and puts the
# script's own at the top.
#
# The key hosted_of_record:
#   {"head", "taken_at", "reason",
#    "checks": [{"id", "session"?, "result_head"?,
#                "jobs": [{"workflow", "job", "run_id", "conclusion", "attempt"}],
#                "changed"?: {"command": {"old", "new"}, "reason"?: {"old", "new"}}}]}
# `session`/`result_head` are absent for the run's own checks, whose result is
# the run's own at the record's head; a part that has them names a child's
# stored result. `changed` is there for a changed command alone, and each read
# holds it to what the commits say. run_id, conclusion and attempt are null
# until --read fills them.
#
# A merged pull request. A run counts for the pull request its own
# pull_requests list names. After a merge that also deletes the branch, GitHub
# gives every run of the pull request an empty list, so once the pull request
# reads merged, a run counts too when that list is there and empty, it is of
# the pull request's branch and was created before the merge, beside what every
# run must match (workflow, event, head commit, repository, head repository).
# The run a merge itself starts is newer than the merge. A list naming another
# pull request, or none at all, never counts. When another pull request, open or
# closed, has the same head, branch and head repository, or the branch's pull
# requests can't be listed, --read, --settled and --ready are 2, saying why: a 1
# would send a merged change back to verification. The pull request is always
# read before its runs, so a merge between the two reads costs one more read.
#
# The wait between reads. A read that ends in 75 leaves the key
# hosted_read_wait (hosted_read_wait/<node> beside a node's record):
#   {"head", "read_at", "pending", "refusals", "since", "refused_at", "until",
#    "write"}
# read_at and pending are the last read that got its answers, refusals counts
# the refused ones after it, `since` is the first of those, and `write` is
# `edit` or `ready` when the call refused was gh pr edit or gh pr ready. It
# only ever answers "wait", never a pass or a failure:
#   - a pending read less than VR_READ_SECS old is used again, at its own head
#     only and never past the 120 minutes. koto runs a gate on every tick, so
#     its poll interval alone doesn't space the reads.
#   - after a refusal --read, --parent-read, --settled, --ready and
#     --mark-ready make no call before `until`: the time the reply named in
#     retry-after or x-ratelimit-reset, else VR_BACKOFF_SECS, doubled for each
#     refusal in a row up to VR_BACKOFF_MAX.
#   - refusals end too, in 3. While a job is unsettled that is 120 minutes
#     after taken_at, as for a pending job, and so is one met before a read
#     has filled every run id, the sign-off lookup's included. After that, or
#     where --parent-read meets one before it knows the head (its own pull
#     request read, or a saved refusal), it is 120 minutes after `since`:
#     a refusal late in a run doesn't undo jobs that passed. Refusals are in a
#     row while each call comes within VR_BACKOFF_MAX of the last one's
#     `until`; after a longer gap the count and `since` start again. Good reads
#     that find the jobs settled end a row too, but not one with a `write`:
#     such reads go through between two tries of the write, so there only the
#     write going through does. A job found pending or failed ends any row.
# --parent-read reads the pull request on every call, for its current head, so
# there a saved pending read spares the runs and jobs, not that one call.
# A refusal is one for quota only: a 429, or a 403 with x-ratelimit-remaining
# 0, a retry-after header or GitHub's rate limit message (vr_api). Any other
# failed call is unreadable, as before. --settled, --ready and --mark-ready
# never use a saved read. --dry-run heeds the key and doesn't write it.
#
# Functions (the contract for check-verification.sh, check-pr-output.sh and
# /execute parity): vr_now, vr_locate, vr_map_at, vr_held, vr_changed, vr_route_checks,
# vr_signed_off, vr_base, vr_base_run, vr_ran_entry, vr_closing_paths, vr_diff_check,
# vr_open_check, vr_sanitize_reason,
# vr_validate_record, vr_body_line, vr_changed_lines, vr_neutral, vr_reason_line,
# vr_changed_check, vr_body_check,
# vr_pr_object, vr_runs, vr_job, vr_child_checks. Each sets VR_* globals
# rather than printing where a caller needs more than one value; VR_CAUSES is
# a newline list of causes.
#
# Seams: SHIRABE_ROUTE_NOW (epoch seconds; the clock) and
# SHIRABE_ROUTE_MAX_PAGES (default 10; pages of runs, jobs or the pull
# request's events read before the answer counts as unreadable). koto's cleared gate environment never carries
# either.
#
# Sourceable: everything is a vr_* function and every global is VR_*; the CLI
# runs only when this file is executed. Written for the bash 3.2 floor,
# without `set -e`; jq values only through --arg and --argjson.

set -u

VR_HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
VR_MAP_PATH=.claude/shirabe-extensions/verification-map.json
VR_MAP_SCHEMA=shirabe-verification-map/v1
VR_RESULT_SCHEMA=shirabe-verification-result/v1
VR_KEY=hosted_of_record
VR_REASON_KEY=hosted_route_reason
VR_LEDGER_KEY=verification_attempts
# The hosted wait, from taken_at: past it a pending job ends the run (exit 3).
VR_WAIT_SECS=7200
# How old a pending read may be and still stand for a new one. A little under
# the hosted_read gate's 300 s poll interval, so a poll is never skipped.
VR_READ_SECS=240
# The wait after a refusal that names no time, doubled for each in a row.
VR_BACKOFF_SECS=300
VR_BACKOFF_MAX=1800
VR_REASON_MAX=300
VR_LINE_PREFIX='Hosted of record: '
VR_CHANGED_PREFIX='Changed definition of record: '
# The paths that decide what the hosted job runs, besides the libraries and
# helpers the merge-base's skill-gate.sh and check-skill.sh name. A trailing
# `/` is a prefix.
VR_CLOSING_FIXED='.github/
scripts/skill-gate.sh
scripts/check-skill.sh
.claude/shirabe-extensions/verification-map.json
skills/work-on/scripts/verification-hosted-coverage_test.sh'
# The same for a check that is a coverage unit: its hosted job runs a suite
# list and may skip an entry signed off locally, so what runs the list, the
# list, and what reads the sign-offs decide too. Written by hand: a library
# one of these scripts starts to source, or a second suite list a map row
# names, is added here.
VR_CLOSING_UNITS='scripts/run-suites.sh
scripts/lib/suite-run.sh
scripts/lib/suite-slice.sh
scripts/lib/suite-skip.sh
scripts/signoff-decide.sh
scripts/signoff-check.sh
scripts/signoff-read.sh
scripts/ci/build-and-test.list
scripts/ci/entry-floor.list
scripts/ci/declared-skips.tsv'
VR_HELD="[]"
VR_HELD_WHY=""
VR_HELD_RETRY=0
VR_UNITS="{}"
VR_ENTRIES="{}"
VR_BASE_SINCE=""
# The changed units of the result last asked about (vr_changed), and the
# result the library's answer in VC_* is for.
VR_CHANGED="{}"
VR_CHANGED_FOR=""
VR_CHANGED_RC=1
VR_STATUSES=""
VR_SESSION_RE='^[A-Za-z0-9._][A-Za-z0-9._-]*$'
VR_SHA_RE='^[0-9a-f]{40}$'
VR_KEY_RE='^(hosted_of_record|run/hosted/[a-z][a-z0-9-]*)$'
VR_CAUSES=""
VR_TMP=""
# --work-tree, --child-dir and --pr; empty is the current directory, and the
# pull request pr_url or the branch names.
VR_WT=""
VR_CHILD_DIR=""
VR_PR_OPT=""
VR_BASE_OPT=""
VR_DRY=0
VR_ABSENT_OK=0
# The saved wait (vr_wait_load), and the runs listing this process holds.
VR_WAIT=""
VR_RUNS_FOR=""
VR_RUNS_RC=1
VR_RUNS_ERR=""
# A merged pull request's {at, branch} (vr_pr_object), whether its runs were
# found to be its alone, and whether they can't be told from another's.
VR_MERGED=null
VR_ALONE=0
VR_HOLD=0

# The jq rule for whose run it is, shared by the listing and the re-read of a
# recorded run. named: its list names pull request $pr. emptied: the list is
# empty, and $merged, the run's branch and its creation time say it is a run
# of that merged pull request (see the header).
VR_JQ_WHOSE='
    def named($pr): any((.pull_requests // [])[]; .number == $pr);
    def emptied($merged): $merged != null
        and (.pull_requests | type) == "array" and (.pull_requests | length) == 0
        and .head_branch == $merged.branch
        and (.created_at | type) == "string" and .created_at < $merged.at;
'

# vr_root: the top of the work tree the git reads run in.
vr_root() {
    if [ -n "$VR_WT" ]; then
        git -C "$VR_WT" rev-parse --show-toplevel
    else
        git rev-parse --show-toplevel
    fi
}

# vr_child_koto <koto arguments>...: a koto call for a child's session, run
# in --child-dir, or the record's work_tree (vr_key_read), when there is one.
vr_child_koto() {
    if [ -n "$VR_CHILD_DIR" ]; then
        (CDPATH='' cd -- "$VR_CHILD_DIR" && exec koto "$@")
    else
        koto "$@"
    fi
}

vr_say() {
    echo "verification-route: $*" >&2
}

# vr_cause <text>: add a cause to VR_CAUSES, once.
vr_cause() {
    case "
$VR_CAUSES
" in
        *"
$1
"*) return 0 ;;
    esac
    if [ -z "$VR_CAUSES" ]; then
        VR_CAUSES=$1
    else
        VR_CAUSES="$VR_CAUSES
$1"
    fi
}

# vr_print_causes <prefix>: one stderr line per cause.
vr_print_causes() {
    local c
    while IFS= read -r c; do
        [ -n "$c" ] && vr_say "$1$c"
    done <<EOF
$VR_CAUSES
EOF
}

# vr_now: the clock, in epoch seconds.
vr_now() {
    case "${SHIRABE_ROUTE_NOW:-}" in
        ''|*[!0-9]*) date +%s ;;
        *) printf '%s\n' "$SHIRABE_ROUTE_NOW" ;;
    esac
}

# vr_iso <epoch>: UTC ISO-8601, the form fromdateiso8601 reads back.
vr_iso() {
    jq -rn --argjson t "$1" '$t | todate'
}

vr_pr_url_lib() {
    command -v pr_url_parse >/dev/null 2>&1 && return 0
    # shellcheck source=pr-url.sh
    . "$VR_HERE/pr-url.sh" || { vr_say "cannot load $VR_HERE/pr-url.sh"; return 1; }
}

# vr_tmp: a scratch directory for this process, made once. The CLI removes it
# on exit; a sourcing caller that uses a mode needing it calls vr_cleanup.
vr_tmp() {
    [ -n "$VR_TMP" ] && return 0
    VR_TMP=$(mktemp -d "${TMPDIR:-/tmp}/verification-route.XXXXXX") || { VR_TMP=""; vr_say "could not create a temporary directory"; return 1; }
}

vr_cleanup() {
    [ -z "$VR_TMP" ] || rm -rf "$VR_TMP"
    VR_TMP=""
    return 0
}

# --- where things are ------------------------------------------------------------------

# vr_locate <session> [<head>]: sets VR_LOC_HEAD, VR_LOC_MB and VR_LOC_RESULT.
# Without a head, the run's own result through run-verification.sh --locate,
# which owns the path rules. With one (a part of a record: own at the
# record's head, or a child's), the result stored for that session and head;
# VR_LOC_MB is then empty and comes from the result.
vr_locate() {
    local loc state
    VR_LOC_HEAD=""; VR_LOC_MB=""; VR_LOC_RESULT=""
    grep -Eq "$VR_SESSION_RE" <<<"$1" && [ "$1" != . ] && [ "$1" != .. ] || return 1
    if [ $# -ge 2 ] && [ -n "$2" ]; then
        grep -Eq '^[0-9a-f]+$' <<<"$2" || return 1
        state=${XDG_STATE_HOME:-}
        if [ -z "$state" ]; then
            [ -n "${HOME:-}" ] || return 1
            state="$HOME/.local/state"
        fi
        VR_LOC_HEAD=$2
        VR_LOC_RESULT="$state/shirabe/verification/$1/$2/result.json"
        return 0
    fi
    loc=$("$VR_HERE/run-verification.sh" --locate --session "$1") || return 1
    VR_LOC_HEAD=$(sed -n 1p <<<"$loc")
    VR_LOC_MB=$(sed -n 2p <<<"$loc")
    VR_LOC_RESULT=$(sed -n 3p <<<"$loc")
    [ -n "$VR_LOC_RESULT" ]
}

# vr_map_at <root> <mb>: sets VR_MAP to the map at the merge-base, compact;
# returns 1 with VR_MAP_ERR when it is missing or is no map. The declaration
# is read from the merge-base like the rest of the map, so a branch can't
# declare its own hosted coverage.
vr_map_at() {
    local entry
    VR_MAP=""; VR_MAP_ERR=""
    entry=$(git -C "$1" ls-tree "$2" -- "$VR_MAP_PATH") \
        || { VR_MAP_ERR="could not list $VR_MAP_PATH at $2"; return 1; }
    [ -n "$entry" ] || { VR_MAP_ERR="no $VR_MAP_PATH at the merge-base $2"; return 1; }
    VR_MAP=$(git -C "$1" show "$2:$VR_MAP_PATH") \
        || { VR_MAP=""; VR_MAP_ERR="could not read $VR_MAP_PATH at $2"; return 1; }
    if ! jq -se --arg s "$VR_MAP_SCHEMA" \
            'length == 1 and (.[0] | type == "object" and .schema == $s and (.commands | type) == "object")' \
            <<<"$VR_MAP" >/dev/null; then
        VR_MAP=""; VR_MAP_ERR="$VR_MAP_PATH at $2 is not a $VR_MAP_SCHEMA map"
        return 1
    fi
    VR_MAP=$(jq -c . <<<"$VR_MAP") || { VR_MAP=""; VR_MAP_ERR="could not read $VR_MAP_PATH at $2"; return 1; }
}

# vr_held <session> <result file>: sets VR_HELD to the result's held skips, a
# JSON array of {id, check, last, attempt} (verification_held_skips), reading
# the session's ledger from koto; returns 1 with VR_HELD_WHY when the earlier
# attempts can't be read. A result that skipped nothing reads no koto. A
# missing key is `koto context exists` exiting 1 with nothing on stdout;
# anything else is a failed read, never an empty ledger. VR_HELD_RETRY is 1
# when it was koto's read that failed, which another try may answer, and 0 for
# a history that reads the same way every time.
vr_held() {
    local out rc ledger koto=koto
    VR_HELD="[]"; VR_HELD_WHY=""; VR_HELD_RETRY=0
    jq -e 'any(.commands[]?; type == "object" and .outcome == "skipped-no-signoff")' "$2" >/dev/null
    rc=$?
    [ "$rc" -ne 1 ] || return 0
    [ "$rc" -eq 0 ] || { VR_HELD_WHY="the result $2 could not be read"; return 1; }
    if ! command -v verification_held_skips >/dev/null 2>&1; then
        # shellcheck source=verification-eligibility.sh
        . "$VR_HERE/verification-eligibility.sh" \
            || { VR_HELD_WHY="cannot load $VR_HERE/verification-eligibility.sh"; return 1; }
    fi
    vr_tmp || { VR_HELD_WHY="could not create a temporary directory"; return 1; }
    ledger="$VR_TMP/ledger"
    : > "$ledger" || { VR_HELD_WHY="could not write a temporary file"; return 1; }
    [ "$1" = "${VR_S:-$1}" ] || koto=vr_child_koto
    out=$("$koto" context exists "$1" "$VR_LEDGER_KEY" </dev/null)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        out=$("$koto" context get "$1" "$VR_LEDGER_KEY" </dev/null); rc=$?
        [ "$rc" -ne 0 ] || printf '%s\n' "$out" > "$ledger" || rc=2
    elif [ "$rc" -eq 1 ] && [ -z "$out" ]; then
        rc=0
    fi
    if [ "$rc" -ne 0 ]; then
        # shellcheck disable=SC2034 # check-verification.sh reads it
        VR_HELD_RETRY=1
        VR_HELD_WHY="could not read $VR_LEDGER_KEY for session $1, and this attempt skipped $(jq -r \
            '[.commands[] | select(.outcome == "skipped-no-signoff") | .check // .id] | join(", ")' "$2")"
        return 1
    fi
    if ! verification_held_skips "$2" "$ledger"; then
        VR_HELD_WHY=$VE_WHY
        return 1
    fi
    VR_HELD=$VE_HELD
}

# vr_changed <root> <result file> <head> <mb>: sets VR_CHANGED to the
# result's changed units, {<unit id>: {entry, jobs, changed}} (verification-changed.sh),
# `{}` when it has none; adds a cause per condition not met to VR_CAUSES and
# returns 1 then. A result is compared once in this process.
vr_changed() {
    local ids c key="$2 $3 $4"
    VR_CHANGED="{}"
    ids=$(jq -c '[.commands[] | select(type == "object" and .outcome == "definition-changed") | .id] | unique' "$2") \
        || { vr_cause "the changed units of the result $2 could not be read"; return 1; }
    [ "$ids" != "[]" ] || return 0
    if ! jq -e 'all(.commands[] | select(.outcome == "definition-changed"); (.local_ci.record | type) == "string")' "$2" >/dev/null; then
        vr_cause "the local runner's record for a changed unit was not stored"
        return 1
    fi
    if [ "$VR_CHANGED_FOR" != "$key" ]; then
        if ! command -v vc_check >/dev/null 2>&1; then
            # shellcheck source=verification-changed.sh
            . "$VR_HERE/verification-changed.sh" \
                || { vr_cause "cannot load $VR_HERE/verification-changed.sh"; return 1; }
        fi
        vc_check "$1" "$3" "$4" "$(dirname "$2")/local-ci.json" "$ids"
        VR_CHANGED_RC=$?
        VR_CHANGED_FOR=$key
    fi
    if [ "$VR_CHANGED_RC" -ne 0 ]; then
        while IFS= read -r c; do
            [ -n "$c" ] && vr_cause "a changed unit can't be settled by its hosted job: $c"
        done <<EOF
$VC_CAUSES
EOF
        return 1
    fi
    VR_CHANGED=$VC_UNITS
}

# vr_route_checks <result file> <map json> <held json> [<changed json>]: the
# checks the route would settle, a JSON array, one object per timed-out record,
# held skip and changed unit: {id: its check id, row: its row id, was: "timed
# out", for a held skip what it did in which earlier attempt, or for a changed
# unit that the commit changes its definition, unit: its coverage unit's id or
# null, jobs: the row's declared [{workflow, job}], or for a changed unit the
# ones VR_CHANGED (<changed json>) found ([] when there are none), entry: a
# changed unit's suite list entry, else null, changed: a changed command's old
# and new text (verification-changed.sh), else null}.
vr_route_checks() {
    local changed=${4:-}
    [ -n "$changed" ] || changed="{}"
    jq -c --argjson map "$2" --argjson held "$3" --argjson changed "$changed" '
        [.commands[] | . as $c
         | (first($held[] | select(.check == ($c.check // $c.id))) // null) as $h
         | if .outcome == "timed-out-limit" or .outcome == "timed-out-inside" then {was: "timed out"}
           elif $h != null and .outcome == "skipped-no-signoff"
           then {was: "was skipped after it \($h.last) in attempt \($h.attempt)"}
           elif .outcome == "definition-changed" then {was: "has a definition the commit changes"}
           else empty end
         | if $c.outcome == "definition-changed"
           then . + {id: $c.check, row: $c.id, unit: $c.id, jobs: ($changed[$c.id].jobs // []), entry: $changed[$c.id].entry,
                     changed: ($changed[$c.id].changed // null)}
           else . + {id: $c.check, row: $c.id, entry: null, changed: null,
                unit: (if $map.commands[$c.id].signoff_only == true or any(($map.coverage // [])[]; .id == $c.id)
                       then $c.id else null end),
                jobs: (($map.commands[$c.id].hosted // []) | map({workflow, job}))} end]' "$1"
}

# vr_closing_paths <root> <mb>: one path per line (a trailing `/` is a
# prefix): VR_CLOSING_FIXED plus every library or helper the merge-base's
# skill-gate.sh and check-skill.sh name, as a path under scripts/ that exists
# at the merge-base. Read from the merge-base's copies, so a branch that adds
# a new sourced helper and edits it is still closed (it has to edit one of the
# two to source it).
vr_closing_paths() {
    local f present src tokens t p
    local -a cands
    cands=()
    printf '%s\n' "$VR_CLOSING_FIXED"
    for f in scripts/skill-gate.sh scripts/check-skill.sh; do
        present=$(git -C "$1" ls-tree --name-only "$2" -- "$f") || return 1
        [ -n "$present" ] || continue
        src=$(git -C "$1" show "$2:$f") || return 1
        # grep exits 1 on no match, which is no token here.
        tokens=$(grep -oE '(\$\{?(SCRIPT_DIR|HERE)\}?/|scripts/)[A-Za-z0-9_./-]+\.(sh|py)' <<<"$src")
        while IFS= read -r t; do
            [ -n "$t" ] || continue
            # $SCRIPT_DIR and $HERE are scripts/, where both files live.
            case "$t" in
                scripts/*) p=$t ;;
                *) p="scripts/${t#*/}" ;;
            esac
            case "/$p/" in */../*|*/./*|*//*) continue ;; esac
            cands+=("$p")
        done <<EOF
$tokens
EOF
    done
    [ "${#cands[@]}" -gt 0 ] || return 0
    # ls-tree prints the candidates that exist at the merge-base and nothing
    # for the rest.
    git -C "$1" ls-tree --name-only "$2" -- "${cands[@]}" || return 1
}

# vr_open_check <session> <head> <mb> <result> [<shared-branch> [<held json>]]:
# sets VR_CAUSES; 0 the route is open, 1 it is closed. Every cause is
# collected. The shared branch is read for a changed unit alone, which a child
# of /execute can't have settled ("A changed unit" in the header); otherwise a
# child takes the route like any run, and /execute collects its record. Without the held
# skips it works them out (vr_held), and a history that can't be read and an
# outcome this script doesn't know are causes. check-verification.sh passes the
# held skips, and holds on both of those itself (exit 2), so here they don't
# close the route for it. A caller that reads VR_HELD afterwards (vr_cmd_record)
# leaves the sixth argument out: only then does this call set it.
# The known outcomes are listed here, in vr_validate_record, in
# verification-eligibility.sh (VE_KIND_JQ) and in check-verification.sh's
# ranking. Each refuses one it doesn't know, so a new outcome goes in all four.
# check-pr-output.sh's `skipped` lists the ones that never ran and refuses none:
# such an outcome goes there too.
vr_open_check() {
    local head=$2 mb=$3 result=$4 root="" inv=null runf facts checks dirty c units=0 held="[]" caller_holds=false changed=false
    VR_CAUSES=""
    if [ $# -ge 6 ]; then
        held=$6
        caller_holds=true
    elif [ -f "$result" ]; then
        if vr_held "$1" "$result"; then held=$VR_HELD
        else vr_cause "the earlier attempts can't be read: $VR_HELD_WHY"; fi
    fi
    root=$(vr_root) || { vr_cause "not inside a git working tree"; root=""; }

    if [ ! -f "$result" ]; then
        vr_cause "no verification result for $head (looked for $result)"
    else
        runf="$(dirname "$result")/run.json"
        if [ -f "$runf" ]; then
            inv=$(jq '.invocations | length' "$runf") || inv=null
        fi
        if facts=$(jq -r --arg schema "$VR_RESULT_SCHEMA" --arg head "$head" --arg mb "$mb" --argjson inv "$inv" --argjson held "$held" \
                --argjson caller_holds "$caller_holds" '
            def tout: .outcome == "timed-out-limit" or .outcome == "timed-out-inside";
            if type != "object" or .schema != $schema or (.commands | type) != "array" then
                "the result is not a \($schema) object"
            else
                (if .head != $head then "the result is for head \(.head), not \($head)" else empty end),
                (if .merge_base != $mb then "the result is for merge-base \(.merge_base), not \($mb)" else empty end),
                (.status as $s
                 | if any("supervisor-error", "dirty-tree", "no-map", "bad-map", "attended"; . == $s)
                   then "the result status is \($s): \(.detail // "")" else empty end),
                (if (.finished_at | type) != "string"
                    or any(.commands[]; (.outcome | type) != "string" or (.check | type) != "string")
                 then "the result predates the route (no finished_at, or a record without outcome or check); move it aside and tick to run the checks again"
                 else empty end),
                (.commands[] | select(.not_started == true) | "command \(.check // .id) did not start"),
                (.commands[] | select(.runaway == true) | "command \(.check // .id) grew past its max_procs"),
                (.commands[] | select(.outcome == "failed" and .not_started != true and .runaway != true)
                 | "check \(.check // .id) failed"),
                (.commands[] | select($caller_holds | not) | select((.outcome | type) == "string")
                 | select(.outcome as $o | ["passed", "failed", "carried", "timed-out-limit", "timed-out-inside",
                                            "skipped-no-signoff", "definition-changed"] | index([$o]) | not)
                 | "check \(.check // .id) has an outcome this script does not know"),
                (if .status == "timed-out" and $inv != null and (.commands | length) < $inv
                 then "\($inv - (.commands | length)) later command(s) were not started" else empty end),
                (select(any(.commands[]; tout) or ($held | length) > 0)
                 | .commands[] | select(.outcome == "definition-changed")
                 | "the commit changes the definition of check \(.check // .id), and another check timed out or was skipped without having passed; a changed one is settled only when every other check passed"),
                (if any(.commands[]; tout or .outcome == "definition-changed") or ($held | length) > 0
                 then empty else "no check timed out" end)
            end' "$result"); then
            while IFS= read -r c; do
                [ -n "$c" ] && vr_cause "$c"
            done <<EOF
$facts
EOF
        else
            vr_cause "the result $result could not be read"
        fi
    fi

    if [ -f "$result" ] && jq -e 'any(.commands[]?; type == "object" and .outcome == "definition-changed")' "$result" >/dev/null; then
        changed=true
        [ -z "${5:-}" ] || vr_cause "the commit changes a unit's definition on a branch shared with other work items, where the hosted job runs their changes too"
    fi
    if [ -n "$root" ]; then
        if ! vr_map_at "$root" "$mb"; then
            vr_cause "missing or bad map: $VR_MAP_ERR"
        elif [ "$changed" = true ] && ! vr_changed "$root" "$result" "$head" "$mb"; then
            :
        elif [ -f "$result" ] && checks=$(vr_route_checks "$result" "$VR_MAP" "$held" "$VR_CHANGED"); then
            while IFS= read -r c; do
                [ -n "$c" ] && vr_cause "$c"
            done <<EOF
$(jq -r '.[] | select((.jobs | length) == 0)
         | "check \(.id) \(.was) and its row \(.row) declares no hosted jobs in the merge-base map"' <<<"$checks")
EOF
            [ "$(jq 'any(.[]; .unit != null)' <<<"$checks")" = false ] || units=1
        fi

        if ! dirty=$(git -C "$root" status --porcelain --untracked-files=no); then
            vr_cause "could not read the working tree's status"
        elif [ -n "$dirty" ]; then
            vr_cause "tracked files have uncommitted changes"
        fi

        # The changed units' own files were compared by vr_changed, over two
        # pairs; the rest of the closing paths are asked over the same two.
        if [ "$changed" = true ] && [ "$VR_CHANGED" != "{}" ]; then
            vr_diff_check "$root" "$mb" "$head" changed
            vr_diff_check "$root" "$VC_DEFAULT" "$VC_TREE" changed "the default branch commit the local runner used, $VC_DEFAULT,"
        elif [ "$changed" = true ] && [ -n "$VR_CAUSES" ]; then
            # Closed already, and the causes say why. The plain check would add
            # the map as one more, which every changed unit's commit edits.
            :
        else
            vr_diff_check "$root" "$mb" "$head" "$units"
        fi
    fi

    [ -z "$VR_CAUSES" ]
}

# vr_diff_check <root> <mb> <head> <units> [<from>]: the diff checks every route runs, a
# /work-on run's over its own diff (vr_open_check) and /execute's over a
# shared or node pull request's whole diff (--collect): a path that decides
# what the hosted job runs (vr_closing_paths, and VR_CLOSING_UNITS when
# <units> is 1, a check being a coverage unit), and a check-skill.tsv edited
# other than by added rows. <units> `changed` is for changed units: as 1, less
# the map, .github/ and the suite lists in VC_LISTS, which
# verification-changed.sh compares itself; any other list still closes the
# route. <mb> and <head> may then be the default branch's commit and the tree
# of the head merged into it; <from> says in the causes what <mb> is, without
# it the merge-base. Adds one cause per finding to VR_CAUSES (it does not clear
# it); 0 when it added none.
vr_diff_check() {
    local root=$1 mb=$2 head=$3 units=$4 from=${5:-the merge-base} before=$VR_CAUSES changed closing hits tsv c st p add del
    # Paths only, never renames: a moved file is a deletion and an addition.
    if changed=$(git -C "$root" diff --name-only --no-renames -z "$mb" "$head" \
            | jq -Rsc 'split("\u0000") | map(select(length > 0))'
            s=("${PIPESTATUS[@]}"); [ "${s[0]}" = 0 ] && [ "${s[1]}" = 0 ]) \
        && closing=$({ vr_closing_paths "$root" "$mb" || exit 1
                       [ "$units" = 0 ] || printf '%s\n' "$VR_CLOSING_UNITS"; } \
            | jq -Rsc --arg units "$units" --arg map "$VR_MAP_PATH" --argjson lists "${VC_LISTS:-[]}" '
                split("\n") | map(select(length > 0))
                | if $units == "changed" then . - ([".github/", $map] + $lists) else . end'
            s=("${PIPESTATUS[@]}"); [ "${s[0]}" = 0 ] && [ "${s[1]}" = 0 ]); then
        hits=$(jq -rn --argjson changed "$changed" --argjson closing "$closing" --arg from "$from" '
            $changed[] | . as $p
            | select(any($closing[]; . as $c | if $c | endswith("/") then $p | startswith($c) else $p == $c end))
            | "the diff from \($from) touches \($p), which decides what the hosted job runs"')
        while IFS= read -r c; do
            [ -n "$c" ] && vr_cause "$c"
        done <<EOF
$hits
EOF
    else
        vr_cause "could not read the diff from $from ($mb), or the paths that close the route"
    fi

    # A check-skill.tsv may only gain rows: an edited or deleted row could
    # change which suites the hosted job runs for the change.
    if tsv=$(git -C "$root" diff --name-status --no-renames "$mb" "$head" -- ':(glob)skills/*/check-skill.tsv'); then
        while IFS="$(printf '\t')" read -r st p; do
            [ -n "$st" ] || continue
            case "$st" in
                A|M) ;;
                *) vr_cause "the diff from $from changes $p (status $st); only added rows keep the route open" ;;
            esac
        done <<EOF
$tsv
EOF
    else
        vr_cause "could not read the check-skill.tsv changes"
    fi
    if tsv=$(git -C "$root" diff --numstat --no-renames "$mb" "$head" -- ':(glob)skills/*/check-skill.tsv'); then
        while IFS="$(printf '\t')" read -r add del p; do
            [ -n "$add" ] || continue
            [ "$del" = 0 ] || vr_cause "the diff from $from edits or deletes rows of $p; only added rows keep the route open"
        done <<EOF
$tsv
EOF
    else
        vr_cause "could not read the check-skill.tsv changes"
    fi
    [ "$VR_CAUSES" = "$before" ]
}

# --- the record ---------------------------------------------------------------------------

# vr_sanitize_reason <text>: the reason as stored: control characters become
# spaces, backticks go, ends are trimmed, and it is capped at VR_REASON_MAX
# characters (then trimmed again, so cleaning a cleaned reason changes
# nothing). jq does it, so the text is never read by a shell.
vr_sanitize_reason() {
    jq -rn --arg r "$1" --argjson max "$VR_REASON_MAX" '
        def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
        $r | gsub("[[:cntrl:]]"; " ") | gsub("`"; "") | trim | .[0:$max] | trim'
}

# vr_validate_record <record json> <head> <session>: sets VR_CAUSES; 0 the
# record is valid for <head>, 1 it isn't. Sets VR_UNITS to {<check id>: <its
# coverage unit's id>} for the checks that are units, and VR_ENTRIES to {<check
# id>: <its suite list entry>} for the changed ones.
vr_validate_record() {
    local rec=$1 head=$2 session=$3 shape reason clean now taken groups g gs gh res fin mb part timed out root c
    VR_CAUSES=""
    VR_UNITS="{}"
    VR_ENTRIES="{}"
    if ! shape=$(jq -r '
        def pos_or_null: . == null or (type == "number" and . == floor and . > 0);
        if type != "object" then "the record is not a JSON object"
        else
            (if (.head | type) != "string" then "the record has no head" else empty end),
            (if (.taken_at | type) != "string" then "the record has no taken_at" else empty end),
            (if (.reason | type) != "string" then "the record has no reason" else empty end),
            (if (.checks | type) != "array" or (.checks | length) == 0 then "the record lists no checks"
             else (.checks | to_entries[] | .key as $i | .value
                   | if type != "object" or (.id | type) != "string" then "check \($i) of the record has no id"
                     elif (.jobs | type) != "array" or (.jobs | length) == 0 then "check \(.id) lists no jobs"
                     elif (has("session") or has("result_head"))
                          and ((.session | type) != "string" or (.result_head | type) != "string")
                     then "check \(.id) names a session or result_head without the other"
                     else .id as $c | .jobs[]
                       | if type != "object" or (.workflow | type) != "string" or (.job | type) != "string"
                         then "check \($c) has a job without a workflow and a job name"
                         elif (.run_id | pos_or_null | not) then "check \($c), job \(.job): run_id is not null or a positive integer"
                         elif ((.conclusion == null or .conclusion == "success") | not)
                         then "check \($c), job \(.job): conclusion is not null or success"
                         elif (.attempt | pos_or_null | not) then "check \($c), job \(.job): attempt is not null or a positive integer"
                         elif ([.run_id, .conclusion, .attempt] | (all(. == null) or all(. != null)) | not)
                         then "check \($c), job \(.job): run_id, conclusion and attempt are not all null or all set"
                         else empty end
                     end)
             end)
        end' <<<"$rec"); then
        vr_cause "the record is not JSON"
        return 1
    fi
    if [ -n "$shape" ]; then
        while IFS= read -r c; do
            [ -n "$c" ] && vr_cause "$c"
        done <<EOF
$shape
EOF
        return 1
    fi

    reason=$(jq -r '.reason' <<<"$rec")
    clean=$(vr_sanitize_reason "$reason")
    if [ -z "$reason" ]; then
        vr_cause "the record's reason is empty"
    elif [ "$clean" != "$reason" ]; then
        vr_cause "the record's reason holds what --record strips (control characters, backticks, spaces at its ends) or is longer than $VR_REASON_MAX characters"
    fi
    [ "$(jq -r '.head' <<<"$rec")" = "$head" ] \
        || vr_cause "the record is for head $(jq -r '.head' <<<"$rec"), not $head"
    now=$(vr_now)
    if ! taken=$(jq -r '.taken_at | fromdateiso8601 | floor' <<<"$rec") || ! grep -Eq '^[0-9]+$' <<<"$taken"; then
        vr_cause "the record's taken_at [$(jq -r '.taken_at' <<<"$rec")] is not an ISO-8601 time"
        taken=""
    elif [ "$taken" -gt "$now" ]; then
        vr_cause "the record's taken_at is in the future"
    fi

    root=$(vr_root) || { vr_cause "not inside a git working tree"; return 1; }
    # One group per stored result the record's parts come from: the run's own
    # at <head>, and each child's.
    groups=$(jq -r --arg s "$session" --arg h "$head" \
        '[.checks[] | "\(.session // $s) \(.result_head // $h)"] | unique[]' <<<"$rec") \
        || { vr_cause "could not read the record's checks"; return 1; }
    while IFS= read -r g; do
        [ -n "$g" ] || continue
        gs=${g%% *}; gh=${g#* }
        if ! vr_locate "$gs" "$gh"; then
            vr_cause "the record names session [$gs] at [$gh], which is not a session and a head"
            continue
        fi
        res=$VR_LOC_RESULT
        if [ ! -f "$res" ]; then
            vr_cause "no stored verification result for session $gs at $gh"
            continue
        fi
        if ! fin=$(jq -r --arg h "$gh" 'if .head != $h then error("head") else (.finished_at // "" | if . == "" then "" else fromdateiso8601 | tostring end) end' "$res"); then
            vr_cause "the stored result for session $gs at $gh is unreadable or for another head"
            continue
        fi
        if [ -z "$fin" ]; then
            vr_cause "the stored result for session $gs at $gh has no finished_at"
        elif [ -n "$taken" ] && [ "$taken" -lt "$fin" ]; then
            vr_cause "the record's taken_at is before the result for session $gs at $gh finished"
        fi
        # A child's result stands only as /work-on's --open would have let it
        # stand: no check failed, none failed to start or ran away, and every
        # outcome is a known one. The run's
        # own result passed --open before it was recorded.
        if [ "$gs" != "$session" ] || [ "$gh" != "$head" ]; then
            out=$(jq -r '.commands[]
                | if .not_started == true then "command \(.check // .id) did not start"
                  elif .runaway == true then "command \(.check // .id) grew past its max_procs"
                  elif .outcome == "failed" then "check \(.check // .id) failed"
                  elif .outcome == "definition-changed"
                  then "the commit changes the definition of check \(.check // .id), which a pull request shared with other work items can'"'"'t settle"
                  elif .outcome as $o | ["passed", "carried", "timed-out-limit", "timed-out-inside",
                                         "skipped-no-signoff"] | index([$o]) then empty
                  else "check \(.check // .id) has an outcome this script does not know" end' "$res") \
                || { vr_cause "the stored result for session $gs at $gh could not be read"; continue; }
            while IFS= read -r c; do
                [ -n "$c" ] && vr_cause "the result for session $gs at $gh: $c"
            done <<EOF
$out
EOF
        fi
        mb=$(jq -r '.merge_base // ""' "$res")
        if ! vr_map_at "$root" "$mb"; then
            vr_cause "session $gs at $gh: $VR_MAP_ERR"
            continue
        fi
        if ! vr_held "$gs" "$res"; then
            vr_cause "session $gs at $gh: the earlier attempts can't be read: $VR_HELD_WHY"
            continue
        fi
        VR_CHANGED="{}"
        if [ "$gs" = "$session" ] && [ "$gh" = "$head" ]; then
            vr_changed "$root" "$res" "$gh" "$mb" || continue
        fi
        timed=$(vr_route_checks "$res" "$VR_MAP" "$VR_HELD" "$VR_CHANGED") || { vr_cause "could not read the result for session $gs at $gh"; continue; }
        VR_UNITS=$(jq -c --argjson u "$VR_UNITS" '$u + (map(select(.unit != null) | {(.id): .unit}) | add // {})' <<<"$timed") \
            || { VR_UNITS="{}"; vr_cause "could not read the result for session $gs at $gh"; continue; }
        VR_ENTRIES=$(jq -c --argjson e "$VR_ENTRIES" '$e + (map(select(.entry != null) | {(.id): .entry}) | add // {})' <<<"$timed") \
            || { VR_ENTRIES="{}"; vr_cause "could not read the result for session $gs at $gh"; continue; }
        part=$(jq -c --arg s "$session" --arg h "$head" --arg gs "$gs" --arg gh "$gh" \
            '[.checks[] | select((.session // $s) == $gs and (.result_head // $h) == $gh)
              | {id, jobs: (.jobs | map({workflow, job})), changed}]' <<<"$rec")
        out=$(jq -rn --argjson part "$part" --argjson timed "$timed" --arg where "session $gs at $gh" '
            ($part | map(.id)) as $ids | ($timed | map(.id)) as $want
            | ($timed | map({(.id): .was}) | add // {}) as $was
            | ($ids | group_by(.) | map(select(length > 1) | .[0])[] | "the record lists check \(.) twice"),
              ($want - $ids | .[] | "check \(.) \($was[.]) in the result for \($where) and is missing from the record"),
              ($ids - $want | .[] | "the record lists check \(.), which did not time out in the result for \($where) and is no held skip there and no changed unit"),
              ($part[] | . as $p | ($timed | map(select(.id == $p.id)) | first) as $t
               | select($t != null)
               | (if $p.changed != $t.changed
                  then "check \($p.id): the record'"'"'s old and new command are not the ones the commits hold" else empty end),
                 if ($t.jobs | length) == 0 then "check \($p.id): its row declares no hosted jobs in the map"
                 elif $p.jobs != $t.jobs and $t.entry != null
                 then "check \($p.id): the record names jobs \($p.jobs | map(.job) | tojson), and \($t.jobs | map(.job) | tojson) run its suite list entry"
                 elif $p.jobs != $t.jobs then "check \($p.id): the record names jobs \($p.jobs | map(.job) | tojson), the map declares \($t.jobs | map(.job) | tojson)"
                 else empty end)') \
            || { vr_cause "could not compare the record with the result for session $gs at $gh"; continue; }
        while IFS= read -r c; do
            [ -n "$c" ] && vr_cause "$c"
        done <<EOF
$out
EOF
    done <<EOF
$groups
EOF
    [ -z "$VR_CAUSES" ]
}

# vr_runs_base <pr url>: sets VR_BASE to https://<host>/<owner>/<repo>.
vr_runs_base() {
    VR_BASE=""
    [ -n "${1:-}" ] || return 1
    vr_pr_url_lib || return 1
    pr_url_parse "$1" || return 1
    VR_BASE="https://$PR_HOST/$PR_OWNER/$PR_REPO"
}

# vr_body_line <record json> <check id> [<pr url>]: the check's body line.
# A job whose run_id is filled links its run, built from the numeric id and
# the pull request's host and repository; otherwise `(pending)`.
vr_body_line() {
    local base=""
    if [ $# -ge 3 ] && vr_runs_base "$3"; then
        base=$VR_BASE
    fi
    jq -r --arg id "$2" --arg base "$base" --arg prefix "$VR_LINE_PREFIX" '
        . as $r | first(.checks[] | select(.id == $id)) as $c
        | $prefix + "\($c.id) at \($r.head): "
          + ($c.jobs | map(.job + " " + (if .run_id != null and $base != ""
                                         then "\($base)/actions/runs/\(.run_id)" else "(pending)" end))
                     | join("; "))' <<<"$1"
}

# VR_CHANGED_JQ: the jq definition `changed_lines`, which gives a record's check
# its lines about a changed command, none for any other check. A reader compares
# the two texts, so each is shown exactly, in a code span whose fence is longer
# than any run of backticks in it, and a character outside printable ASCII is
# written as \u{<hex>}: one that is invisible or reorders the line can't hide a
# difference. A text that holds \u{ itself gets its backslash written the same
# way. `about_changed` is whether a body line starts like one of them, after
# any characters that are neither letters nor digits (spaces, >, -, **); it
# doesn't see through a list number, an HTML tag or an entity. That only keeps
# look-alikes out: what counts is the lines that open the body. Takes
# $changed_prefix.
# shellcheck disable=SC2016 # a jq program
VR_CHANGED_JQ='
def about_changed:
    ascii_downcase | sub("^[^a-z0-9]+"; "") | startswith($changed_prefix | ascii_downcase | rtrimstr(" "));
def hex: if . < 16 then "0123456789abcdef"[. : . + 1] else (. / 16 | floor | hex) + (. % 16 | hex) end;
def span:
    if . == null then "(none)" elif . == "" then "(empty)"
    else (if type == "string" then . else tojson end)
        | (split("\\u{") | map(explode | map(if . >= 32 and . <= 126 then [.] | implode else "\\u{\(hex)}" end) | join(""))
           | join("\\u{5c}u{")) as $s
        | (([$s | scan("`+") | length] | max) // 0) as $n
        | ("`" * ($n + 1)) as $fence
        | (if $n > 0 or ($s | startswith(" ") or endswith(" ")) then " " else "" end) as $pad
        | $fence + $pad + $s + $pad + $fence
    end;
def changed_lines:
    . as $c | ("command", "reason") as $what | $c.changed[$what]? // empty
    | ($changed_prefix + "\($c.id), \($what) ") as $start
    | ($start + "on the default branch: " + (.old | span)), ($start + "in this pull request: " + (.new | span));'

# vr_changed_lines <record json>: the lines the body has to open with, about the
# changed commands of the record.
vr_changed_lines() {
    jq -r --arg changed_prefix "$VR_CHANGED_PREFIX" "$VR_CHANGED_JQ"'.checks[] | changed_lines' <<<"$1"
}

# vr_changed_check <body file> <record json>: adds to VR_CAUSES; 0 the body
# opens with the lines of vr_changed_lines, as written and in order, a blank
# line follows them, and no other line reads like one; 1 otherwise.
vr_changed_check() {
    local out c
    if ! out=$(jq -rn --rawfile body "$1" --argjson rec "$2" --arg changed_prefix "$VR_CHANGED_PREFIX" "$VR_CHANGED_JQ"'
        ($body | gsub("\r\n?"; "\n") | split("\n")) as $lines
        | [$lines[] | select(about_changed)] as $have
        | [$rec.checks[] | changed_lines] as $want
        | (if all($want[]; . as $w | $have | index([$w]) != null)
              and ($lines[:($want | length)] != $want or (($want | length) > 0 and (($lines[($want | length)] // "") | test("[^ \t]"))))
           then "the lines about a changed definition do not open the body, in the order verification-route.sh --lines prints them and with a blank line after them; text above them could hide them"
           else empty end),
          ($want[] | . as $w | ([$have[] | select(. == $w)] | length) as $n
           | if $n == 0 then "the body does not have this line, which verification-route.sh writes: \($w)"
             elif $n > 1 then "the body has this line more than once: \($w)"
             else empty end),
          ($have - $want | unique[] | "a body line about a changed definition is not one verification-route.sh wrote for this record: \(.)")'); then
        vr_cause "the body or the record could not be read"
        return 1
    fi
    [ -n "$out" ] || return 0
    while IFS= read -r c; do
        vr_cause "$c"
    done <<EOF
$out
EOF
    return 1
}

# VR_NEUTRAL_JQ: the jq definition `neutral`, which makes a string safe to
# post inside a code span: control characters become spaces, backticks go,
# and @, #, <, >, [ and ] become _, so it mentions nobody, references
# nothing, links nothing and renders no tag. vr_reason_line and
# ci-relevant.sh's pull request comment both use it.
VR_NEUTRAL_JQ='def neutral: gsub("[[:cntrl:]]"; " ") | gsub("`"; "") | gsub("[@#<>\\[\\]]"; "_");'

# vr_neutral <text>: the text, neutral (VR_NEUTRAL_JQ), on one line.
vr_neutral() {
    jq -rn --arg t "$1" "$VR_NEUTRAL_JQ"' $t | neutral'
}

# vr_reason_line <record json>: the reason as one line in a code span,
# neutral (VR_NEUTRAL_JQ), so it can't start a `Hosted of record:` line
# either.
vr_reason_line() {
    jq -r "$VR_NEUTRAL_JQ"' "Reason for the hosted route: `" + (.reason | neutral) + "`"' <<<"$1"
}

# vr_body_check <draft|ready> <body file> <record json> <pr url>: sets
# VR_CAUSES; 0 the body carries exactly one well-formed line per recorded
# check, and the lines about a changed command (vr_changed_check), 1
# otherwise. Only lines that start with the prefix count (a CR before the
# newline is dropped), so reason text elsewhere can neither satisfy nor forge
# one; a prefixed line naming another check or head fails.
# In ready mode each job's entry must link its recorded run.
vr_body_check() {
    local base="" out c
    VR_CAUSES=""
    if [ "$1" = ready ]; then
        vr_runs_base "${4:-}" || { vr_cause "the pull request URL [${4:-}] does not parse"; return 1; }
        base=$VR_BASE
    fi
    if ! out=$(jq -rn --rawfile body "$2" --argjson rec "$3" --arg mode "$1" --arg base "$base" --arg prefix "$VR_LINE_PREFIX" '
        ($body | gsub("\r\n?"; "\n") | split("\n") | map(select(startswith($prefix)))) as $lines
        | ($lines | map((capture("^Hosted of record: (?<id>\\S+) at (?<head>[0-9a-f]{40}): (?<rest>.*)$")
                         // {bad: .}))) as $parsed
        | ($rec.checks | map(.id)) as $ids
        | ($parsed[] | select(.bad) | "a body line does not parse as a Hosted of record line: \(.bad)"),
          ($parsed[] | select(.bad | not) | select(.id as $i | $ids | index([$i]) | not)
           | "a body line names check \(.id), which the record does not list"),
          ($parsed[] | select(.bad | not) | select(.head != $rec.head)
           | "the body line for \(.id) names head \(.head), the record is for \($rec.head)"),
          ($rec.checks[] | . as $c
           | [$parsed[] | select((.bad | not) and .id == $c.id and .head == $rec.head)] as $mine
           | if ($mine | length) == 0 then "the body has no Hosted of record line for check \($c.id) at \($rec.head)"
             elif ($mine | length) > 1 then "the body has more than one Hosted of record line for check \($c.id)"
             else ($mine[0].rest | split("; ")) as $entries
               | $c.jobs[] | . as $j
               | (first($entries[] | select(startswith($j.job + " "))) // null) as $e
               | if $e == null then "the line for check \($c.id) does not name job \($j.job)"
                 elif $mode == "ready" and $j.run_id == null then "check \($c.id), job \($j.job) has no recorded run"
                 elif $mode == "ready" and $e != ($j.job + " " + "\($base)/actions/runs/\($j.run_id)")
                 then "the line for check \($c.id) does not link job \($j.job)'"'"'s run \($j.run_id)"
                 else empty end
             end)'); then
        vr_cause "the body or the record could not be read"
        return 1
    fi
    while IFS= read -r c; do
        [ -n "$c" ] && vr_cause "$c"
    done <<EOF
$out
EOF
    vr_changed_check "$2" "$3"
    [ -z "$VR_CAUSES" ]
}

# --- GitHub -------------------------------------------------------------------------------

# vr_api <path> [log]: one `gh api` read. Sets VR_BODY to the reply's body; returns
# 1 when the call failed, with VR_QUOTA 1 when GitHub refused it because a
# quota is used up, and VR_QUOTA_UNTIL then the epoch second the reply says to
# wait for, empty when it names none. gh prints the headers of a refused reply
# too; a reply without a status line is all body, and is never a quota refusal.
# `log` is for a job's log, which holds escape sequences: a newer gh refuses to
# print those unless told to, and an older one doesn't know the flag.
vr_api() {
    local rc line="" status="" retry="" remaining="" reset="" has_retry=0 k v now
    VR_BODY=""; VR_QUOTA=0; VR_QUOTA_UNTIL=""
    vr_tmp || return 1
    if [ "${2:-}" = log ]; then
        gh api "$1" --hostname "$VR_HOST" --include --allow-escape-sequences > "$VR_TMP/reply" 2> "$VR_TMP/api.err"
        rc=$?
        if [ "$rc" -ne 0 ] && grep -q 'unknown flag' "$VR_TMP/api.err"; then
            gh api "$1" --hostname "$VR_HOST" --include > "$VR_TMP/reply" 2> "$VR_TMP/api.err"
            rc=$?
        fi
        cat "$VR_TMP/api.err" >&2
    else
        gh api "$1" --hostname "$VR_HOST" --include > "$VR_TMP/reply"
        rc=$?
    fi
    IFS= read -r line < "$VR_TMP/reply" || true
    case "$line" in
        HTTP/*) VR_BODY=$(LC_ALL=C awk 'body { print; next } { sub(/\r$/, "") } $0 == "" { body = 1 }' "$VR_TMP/reply") ;;
        *) VR_BODY=$(cat "$VR_TMP/reply"); return "$((rc != 0))" ;;
    esac
    [ "$rc" -ne 0 ] || return 0
    status=${line#* }
    status=${status%%[!0-9]*}
    while IFS=' ' read -r k v; do
        case "$k" in
            retry-after) has_retry=1; retry=$v ;;
            x-ratelimit-remaining) remaining=$v ;;
            x-ratelimit-reset) reset=$v ;;
        esac
    done <<EOF
$(awk 'NR == 1 { next } { sub(/\r$/, "") } $0 == "" { exit }
       { i = index($0, ":"); v = substr($0, i + 1); gsub(/[ \t]/, "", v); print tolower(substr($0, 1, i - 1)), v }' "$VR_TMP/reply")
EOF
    case "$status" in
        429) VR_QUOTA=1 ;;
        403) if [ "$remaining" = 0 ] || [ "$has_retry" -eq 1 ] || grep -qi 'rate limit' <<<"$VR_BODY"; then VR_QUOTA=1; fi ;;
    esac
    [ "$VR_QUOTA" -eq 1 ] || return 1
    now=$(vr_now)
    if grep -Eq '^[0-9]{1,10}$' <<<"$retry"; then
        VR_QUOTA_UNTIL=$((now + 10#$retry))
    elif [ "$remaining" = 0 ] && grep -Eq '^[0-9]{1,10}$' <<<"$reset"; then
        VR_QUOTA_UNTIL=$((10#$reset))
    fi
    return 1
}

# vr_gh_pr <arguments>...: `gh pr <arguments>`, its output in VR_BODY. It shows
# no headers, so a quota refusal is known by gh's message and names no time.
vr_gh_pr() {
    VR_BODY=""; VR_QUOTA=0; VR_QUOTA_UNTIL=""
    vr_tmp || return 1
    if VR_BODY=$(gh pr "$@" 2> "$VR_TMP/pr.err"); then
        cat "$VR_TMP/pr.err" >&2
        return 0
    fi
    cat "$VR_TMP/pr.err" >&2
    if grep -qi 'rate limit' "$VR_TMP/pr.err"; then VR_QUOTA=1; fi
    return 1
}

# --- the wait between reads (see the header)

vr_wait_key() {
    case "$VR_KEY" in
        run/hosted/*) printf 'hosted_read_wait/%s\n' "${VR_KEY#run/hosted/}" ;;
        *) printf 'hosted_read_wait\n' ;;
    esac
}

# vr_wait_load <session>: sets VR_WAIT to the saved wait, empty when there is
# none or it isn't one. 2 when koto failed.
vr_wait_load() {
    local key rc raw
    VR_WAIT=""
    key=$(vr_wait_key)
    koto context exists "$1" "$key"
    rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) vr_say "koto context exists $1 $key exited $rc"; return 2 ;;
    esac
    raw=$(koto context get "$1" "$key") || { vr_say "could not read the $key key of $1"; return 2; }
    VR_WAIT=$(jq -c 'def when: . == null or type == "number";
        select(type == "object" and (.head | type) == "string" and (.pending | type) == "string"
               and (.refusals | type) == "number" and (.read_at | when) and (.refused_at | when)
               and (.write == null or .write == "edit" or .write == "ready")
               and (.until | when) and (.since | when) and (.until == null or .since != null))' <<<"$raw") \
        || { vr_say "the $key key of $1 is not a saved wait; reading afresh"; VR_WAIT=""; }
}

vr_wait_save() {
    [ "$VR_DRY" -eq 0 ] || return 0
    printf '%s\n' "$VR_WAIT" | koto context add "$1" "$(vr_wait_key)" \
        || { vr_say "could not write the $(vr_wait_key) key"; return 2; }
}

vr_wait_clear() {
    [ -n "$VR_WAIT" ] && [ "$VR_DRY" -eq 0 ] || return 0
    VR_WAIT=""
    koto context remove "$1" "$(vr_wait_key)" \
        || { vr_say "could not remove the $(vr_wait_key) key"; return 2; }
}

# vr_wait_refused: whether a refusal still forbids a call now.
vr_wait_refused() {
    [ -n "$VR_WAIT" ] && jq -e --argjson now "$(vr_now)" '.until != null and .until > $now' <<<"$VR_WAIT" >/dev/null
}

# vr_refused_text: what the saved refusal says, for a message.
vr_refused_text() {
    jq -r --argjson now "$(vr_now)" '
        "GitHub refused the call, its quota used up; no call before \(.until | todate)"
        + (if .read_at == null then "; no good read yet"
           else "; the last good read was \((($now - .read_at) / 60) | floor) minutes ago" end)' <<<"$VR_WAIT"
}

# vr_refuse <session> <head> [edit|ready]: save the refusal vr_api or vr_gh_pr
# just met into the wait, with the write it refused, if it was one. The wait is
# at least a minute, for a named time already past, and at most the 120 minutes
# after which refusals end the wait anyway. 2 when it can't be written.
vr_refuse() {
    VR_WAIT=$(jq -cn --argjson old "${VR_WAIT:-null}" --arg head "$2" --argjson now "$(vr_now)" \
        --argjson until "${VR_QUOTA_UNTIL:-null}" --argjson step "$VR_BACKOFF_SECS" --argjson most "$VR_BACKOFF_MAX" \
        --argjson wait "$VR_WAIT_SECS" --arg write "${3:-}" '
        (if $old.until != null and $now - $old.until <= $most then $old else null end) as $row
        | (($row.refusals // 0) + 1) as $n
        | (if $old != null and $old.head == $head then $old else {} end) as $good
        | (if $until == null then $now + ([$step * pow(2; [$n - 1, 10] | min), $most] | min)
           else [[$until, $now + 60] | max, $now + $wait] | min end) as $u
        | {head: $head, read_at: $good.read_at, pending: ($good.pending // ""),
           refusals: $n, since: ($row.since // $now), refused_at: $now, until: $u,
           write: (if $write != "" then $write else $row.write end)}') || return 2
    vr_wait_save "$1"
}

# vr_wait_end <where> <from, epoch> <state> <what> <waiting text> [<event>]:
# how a read that can't settle yet ends: 75 with <waiting text>, or 3 once 120
# minutes have passed since <from>, the time of <event> (the route taken),
# saying <state> and <what> it waited on. <where> is for the message only: the
# head, or the pull request's URL where --parent-read doesn't know it yet.
vr_wait_end() {
    local now event=${6:-the route was taken}
    now=$(vr_now)
    if [ $((now - $2)) -gt "$VR_WAIT_SECS" ]; then
        # failure_reason is the session's own: written for its own key (a
        # /work-on run's, or a single-pr parent's), never on a dry run or for
        # a node's key, whose caller reports it as an error line.
        if [ "$VR_DRY" -eq 0 ] && [ "$VR_KEY" = hosted_of_record ]; then
            printf 'hosted_record: %s %s minutes after %s: %s at %s\n' "$3" "$((VR_WAIT_SECS / 60))" "$event" "$4" "$1" \
                | koto context add "$VR_S" failure_reason \
                || { vr_say "could not write failure_reason"; return 2; }
        fi
        vr_say "hosted_record: $3 $((VR_WAIT_SECS / 60)) minutes after $event: $4 at $1"
        return 3
    fi
    vr_say "hosted_record: $5 at $1 ($(( (now - $2) / 60 )) of $((VR_WAIT_SECS / 60)) minutes)"
    return 75
}

# vr_refused_end <where> [<taken_at>]: vr_wait_end for the refusal in VR_WAIT,
# from <taken_at>, or from the first refusal in a row when none is given.
vr_refused_end() {
    local from=${2:-} event="the route was taken"
    if [ -z "$from" ]; then
        from=$(jq -r '.since | floor' <<<"$VR_WAIT") || return 2
        event="its first refusal"
    fi
    vr_wait_end "$1" "$from" "GitHub was still refusing calls" "the hosted jobs of record" "$(vr_refused_text)" "$event"
}

# vr_pr_object <session>: sets VR_PR (number, url, headRefOid, isDraft,
# isCrossRepository, body, state, mergedAt, headRefName), VR_PR_URL, VR_HOST,
# VR_REPO, VR_PR_NUMBER and VR_MERGED (null unless it reads merged);
# returns 1 with VR_PR_ERR, and VR_QUOTA 1 when GitHub refused the read for
# quota. The pull request is the one context's pr_url
# names when it is set, else the checked-out branch's; the repository and
# number come from the object's own URL, never from the branch name.
vr_pr_object() {
    local url="" out rc num
    VR_PR=""; VR_PR_URL=""; VR_HOST=""; VR_REPO=""; VR_PR_NUMBER=""; VR_PR_ERR=""; VR_QUOTA=0; VR_MERGED=null
    vr_pr_url_lib || { VR_PR_ERR="pr-url.sh is missing"; return 1; }
    # --pr names it: a parent run's shared or node pull request, which
    # neither pr_url nor the checked-out branch names.
    if [ -n "$VR_PR_OPT" ]; then
        rc=given
        url=$VR_PR_OPT
    else
        koto context exists "$1" pr_url
        rc=$?
    fi
    case "$rc" in
        given) ;;
        0) url=$(koto context get "$1" pr_url) || { VR_PR_ERR="could not read pr_url from koto context"; return 1; } ;;
        1) vr_gh_pr view --json url || { VR_PR_ERR="gh pr view could not find the branch's pull request"; return 1; }
           url=$(jq -r '.url // ""' <<<"$VR_BODY") || { VR_PR_ERR="gh pr view did not return a URL"; return 1; } ;;
        *) VR_PR_ERR="koto context exists $1 pr_url exited $rc"; return 1 ;;
    esac
    pr_url_parse "$url" || { VR_PR_ERR="[$url] is not a pull request URL"; return 1; }
    vr_gh_pr view "$url" --json number,url,headRefOid,isDraft,isCrossRepository,body,state,mergedAt,headRefName,baseRefName \
        || { VR_PR_ERR="gh pr view $url failed"; return 1; }
    out=$VR_BODY
    jq -e 'type == "object" and (.url | type) == "string" and (.number | type) == "number"
           and (.headRefOid | type) == "string" and (.isDraft | type) == "boolean"
           and (.isCrossRepository | type) == "boolean" and (.body | type) == "string"' <<<"$out" >/dev/null \
        || { VR_PR_ERR="gh pr view $url did not return the pull request's fields"; return 1; }
    VR_PR_URL=$(jq -r .url <<<"$out")
    pr_url_parse "$VR_PR_URL" || { VR_PR_ERR="[$VR_PR_URL] is not a pull request URL"; return 1; }
    num=${VR_PR_URL#*/pull/}
    num=${num%%[/?#]*}
    [ "$(jq -r .number <<<"$out")" = "$num" ] \
        || { VR_PR_ERR="gh pr view returned number $(jq -r .number <<<"$out") for $VR_PR_URL"; return 1; }
    VR_MERGED=$(jq -c 'if .state == "MERGED" and (.mergedAt | type) == "string" and (.headRefName | type) == "string"
        then {at: .mergedAt, branch: .headRefName} else null end' <<<"$out") \
        || { VR_MERGED=null; VR_PR_ERR="gh pr view $url did not return the pull request's fields"; return 1; }
    VR_PR=$out
    VR_HOST=$PR_HOST
    VR_REPO="$PR_OWNER/$PR_REPO"
    VR_PR_NUMBER=$num
}

vr_max_pages() {
    case "${SHIRABE_ROUTE_MAX_PAGES:-}" in
        ''|*[!0-9]*|0) echo 10 ;;
        *) printf '%s\n' "$SHIRABE_ROUTE_MAX_PAGES" ;;
    esac
}

# vr_runs <repo> <head> <workflow> <pr number>: sets VR_RUN to the newest run
# (by run_number, then created_at) of <workflow> for the pull_request event on
# pull request <pr number> at <head>, from <repo> with a head repository equal
# to it; `null` when there is none. The head's runs are listed once in this
# process, a failed listing included, and every workflow is picked from that.
# Returns 1 with VR_GH_ERR when they can't be read, and VR_HOLD 1 when they
# can't be told from another pull request's.
vr_runs() {
    VR_RUN=null; VR_GH_ERR=""
    if [ "$VR_RUNS_FOR" != "$1 $2 $4" ]; then
        VR_RUNS_FOR="$1 $2 $4"
        vr_runs_list "$1" "$2" "$4"
        VR_RUNS_RC=$?
        VR_RUNS_ERR=$VR_GH_ERR
    fi
    [ "$VR_RUNS_RC" -eq 0 ] || { VR_GH_ERR=$VR_RUNS_ERR; return 1; }
    VR_RUN=$(jq -sc --arg wf "$3" 'map(select(.workflow == $wf)) | if length == 0 then null else max_by([.run_number, .created_at]) end' \
        "$VR_TMP/runs.jsonl") || { VR_GH_ERR="the runs at $2 could not be read"; return 1; }
}

# vr_runs_list <repo> <head> <pr number>: the listing behind vr_runs, one run
# per line in $VR_TMP/runs.jsonl, with the fields the read uses. Pages until a
# page holds fewer than 100 runs; returns 1 with VR_GH_ERR for a failed or
# unreadable page, or when SHIRABE_ROUTE_MAX_PAGES pages were full, and as
# vr_merged_alone does when a run counts by its empty list.
vr_runs_list() {
    local page=1 max count
    max=$(vr_max_pages)
    vr_tmp && : > "$VR_TMP/runs.jsonl" || { VR_GH_ERR="no scratch directory"; return 1; }
    while :; do
        if [ "$page" -gt "$max" ]; then
            VR_GH_ERR="more than $max full pages of runs at $2"
            return 1
        fi
        vr_api "repos/$1/actions/runs?head_sha=$2&event=pull_request&per_page=100&page=$page" \
            || { VR_GH_ERR="gh api could not read page $page of the runs at $2"; return 1; }
        count=$(jq -e 'if type == "object" and (.workflow_runs | type) == "array" then .workflow_runs | length else error("not a runs page") end' <<<"$VR_BODY") \
            || { VR_GH_ERR="page $page of the runs at $2 is not a runs listing"; return 1; }
        jq -c --arg repo "$1" --arg head "$2" --argjson pr "$3" --argjson merged "$VR_MERGED" "$VR_JQ_WHOSE"'
            ($repo | ascii_downcase) as $r
            | .workflow_runs[] | select(type == "object"
                and .event == "pull_request"
                and .head_sha == $head
                and ((.repository.full_name // "") | ascii_downcase) == $r
                and ((.head_repository.full_name // "") | ascii_downcase) == $r
                and (named($pr) or emptied($merged)))
            | {id, run_number, run_attempt, status, created_at, workflow: ((.path // "") | split("@")[0]), named: named($pr)}' \
            <<<"$VR_BODY" >> "$VR_TMP/runs.jsonl" \
            || { VR_GH_ERR="page $page of the runs at $2 could not be read"; return 1; }
        [ "$count" -lt 100 ] && break
        page=$((page + 1))
    done
    if jq -se 'any(.[]; .named | not)' "$VR_TMP/runs.jsonl" >/dev/null; then
        vr_merged_alone "$1" "$2" "$3" || return 1
    fi
}

# vr_merged_alone <repo> <head> <pr number>: whether the merged pull request is
# the only one, in any state, with its branch at <head>. Two of them share runs
# with empty lists, which nothing tells apart. Returns 1 with VR_GH_ERR
# otherwise: VR_QUOTA 1 when GitHub refused the listing for quota, else VR_HOLD
# 1, for another pull request and for a listing that can't be read alike. A
# commit's own list of pull requests leaves out the ones closed without
# merging, so the branch's is read.
vr_merged_alone() {
    local page=1 max count other branch
    [ "$VR_ALONE" -eq 0 ] || return 0
    max=$(vr_max_pages)
    VR_HOLD=1
    branch=$(jq -r '.branch | @uri' <<<"$VR_MERGED") || { VR_GH_ERR="the merged pull request's branch could not be read"; return 1; }
    while :; do
        if [ "$page" -gt "$max" ]; then
            VR_GH_ERR="more than $max full pages of pull requests for the merged pull request's branch"
            return 1
        fi
        if ! vr_api "repos/$1/pulls?state=all&head=${1%%/*}:$branch&per_page=100&page=$page"; then
            [ "$VR_QUOTA" -eq 0 ] || VR_HOLD=0
            VR_GH_ERR="gh api could not read page $page of the pull requests of the merged pull request's branch"
            return 1
        fi
        count=$(jq -e 'if type == "array" then length else error("not a pull requests page") end' <<<"$VR_BODY") \
            || { VR_GH_ERR="page $page of the pull requests of the merged pull request's branch is not a listing"; return 1; }
        other=$(jq -r --arg repo "$1" --arg head "$2" --argjson pr "$3" --argjson merged "$VR_MERGED" '
            [.[] | select(type == "object" and .number != $pr and .head.sha == $head and .head.ref == $merged.branch
                          and ((.head.repo.full_name // "") | ascii_downcase) == ($repo | ascii_downcase))
                 | "#\(.number)"] | join(", ")' <<<"$VR_BODY") \
            || { VR_GH_ERR="page $page of the pull requests of the merged pull request's branch could not be read"; return 1; }
        if [ -n "$other" ]; then
            VR_GH_ERR="pull request #$3 merged, its runs at $2 name no pull request, and $other has the same head and branch, so they can't be told apart"
            return 1
        fi
        [ "$count" -lt 100 ] && break
        page=$((page + 1))
    done
    VR_HOLD=0
    VR_ALONE=1
}

# vr_job <repo> <run id> <attempt> <job name>: sets VR_JOBS to the array of
# that attempt's jobs named exactly <job name>; returns 1 with VR_GH_ERR when
# they can't be read. An attempt's jobs are listed once in this process, a
# failed listing included.
vr_job() {
    local list
    VR_JOBS="[]"; VR_GH_ERR=""
    vr_tmp || { VR_GH_ERR="no scratch directory"; return 1; }
    list="$VR_TMP/jobs-$2-$3"
    if [ ! -f "$list.jsonl" ]; then
        vr_jobs_list "$1" "$2" "$3" "$list.jsonl" || printf '%s\n' "$VR_GH_ERR" > "$list.err"
    fi
    if [ -f "$list.err" ]; then
        VR_GH_ERR=$(cat "$list.err")
        return 1
    fi
    VR_JOBS=$(jq -sc --arg name "$4" 'map(select(.name == $name))' "$list.jsonl") \
        || { VR_JOBS="[]"; VR_GH_ERR="the jobs of run $2 could not be read"; return 1; }
}

# vr_jobs_list <repo> <run id> <attempt> <file>: the listing behind vr_job,
# one job per line in <file>.
vr_jobs_list() {
    local page=1 max count
    max=$(vr_max_pages)
    : > "$4" || { VR_GH_ERR="could not write $4"; return 1; }
    while :; do
        if [ "$page" -gt "$max" ]; then
            VR_GH_ERR="more than $max full pages of jobs for run $2"
            return 1
        fi
        vr_api "repos/$1/actions/runs/$2/attempts/$3/jobs?per_page=100&page=$page" \
            || { VR_GH_ERR="gh api could not read the jobs of run $2, attempt $3"; return 1; }
        count=$(jq -e 'if type == "object" and (.jobs | type) == "array" then .jobs | length else error("not a jobs page") end' <<<"$VR_BODY") \
            || { VR_GH_ERR="the jobs of run $2, attempt $3 are not a jobs listing"; return 1; }
        jq -c '.jobs[] | select(type == "object") | {id, name, status, conclusion}' <<<"$VR_BODY" >> "$4" \
            || { VR_GH_ERR="the jobs of run $2 could not be read"; return 1; }
        [ "$count" -lt 100 ] && break
        page=$((page + 1))
    done
}

# vr_signed_off <repo> <head> <check id>: whether the check's coverage unit
# was ever signed off locally at <head>. A sign-off is a success status named
# local-ci/<unit>@<platform> (scripts/local-ci-post.sh), and while it stands
# the hosted job skips the unit and still goes green, so that green says
# nothing about the check. Sets VR_SIGNED to the contexts found, empty for
# none or for a check that is no unit (VR_UNITS); returns 1 with VR_GH_ERR
# when the statuses can't be read, and VR_QUOTA 1 when GitHub refused them
# because a quota is used up (vr_api). The commit keeps every status ever posted,
# and any success counts: which one the job saw can't be known afterwards.
# The caller empties VR_STATUSES first, so one command reads them once.
vr_signed_off() {
    local unit page=1 max count
    VR_SIGNED=""; VR_GH_ERR=""
    unit=$(jq -r --arg c "$3" '.[$c] // ""' <<<"$VR_UNITS") || { VR_GH_ERR="the check's unit could not be read"; return 1; }
    [ -n "$unit" ] || return 0
    if [ -z "$VR_STATUSES" ]; then
        max=$(vr_max_pages)
        while :; do
            if [ "$page" -gt "$max" ]; then
                VR_STATUSES=""
                VR_GH_ERR="more than $max full pages of statuses at $2"
                return 1
            fi
            vr_api "repos/$1/commits/$2/statuses?per_page=100&page=$page" \
                || { VR_STATUSES=""; VR_GH_ERR="gh api could not read the statuses at $2"; return 1; }
            count=$(jq -e 'if type == "array" and all(.[]; type == "object" and (.context | type) == "string" and (.state | type) == "string")
                           then length else error("not a statuses page") end' <<<"$VR_BODY") \
                || { VR_STATUSES=""; VR_GH_ERR="page $page of the statuses at $2 is not a statuses listing"; return 1; }
            VR_STATUSES=$(jq -c --argjson all "${VR_STATUSES:-[]}" '$all + [.[] | {context, state}]' <<<"$VR_BODY") \
                || { VR_STATUSES=""; VR_GH_ERR="the statuses at $2 could not be read"; return 1; }
            [ "$count" -lt 100 ] && break
            page=$((page + 1))
        done
    fi
    VR_SIGNED=$(jq -r --arg p "local-ci/$unit@" \
        '[.[] | select(.state == "success" and (.context | startswith($p))) | .context] | unique | join(", ")' <<<"$VR_STATUSES") \
        || { VR_SIGNED=""; VR_GH_ERR="the statuses at $2 could not be read"; return 1; }
}

# vr_base: for a record with a changed unit (VR_ENTRIES), whether the pull
# request in VR_PR goes into the default branch verification-changed.sh compared
# with (VC_BRANCH). Sets VR_BASE_SINCE to the time its base last changed, empty
# when it never did, for vr_base_run. Any `base_` event counts, a base GitHub
# changed by itself among them. Returns 1 with VR_GH_ERR when the base is another
# branch or can't be read, and VR_QUOTA 1 when GitHub refused the read because a
# quota is used up. A record of timed-out checks alone asks nothing.
vr_base() {
    local base page=1 max count at
    VR_BASE_SINCE=""; VR_GH_ERR=""; VR_QUOTA=0
    [ "$VR_ENTRIES" != "{}" ] || return 0
    base=$(jq -r '.baseRefName | strings' <<<"$VR_PR") || base=""
    [ -n "$base" ] && [ -n "${VC_BRANCH:-}" ] \
        || { VR_GH_ERR="the pull request's base could not be read, and a changed unit is settled only on one into the default branch"; return 1; }
    [ "$base" = "$VC_BRANCH" ] \
        || { VR_GH_ERR="the pull request goes into $base, not $VC_BRANCH, the default branch the changed unit was compared with"; return 1; }
    max=$(vr_max_pages)
    while :; do
        [ "$page" -le "$max" ] || { VR_GH_ERR="more than $max full pages of the pull request's events"; return 1; }
        vr_api "repos/$VR_REPO/issues/$VR_PR_NUMBER/events?per_page=100&page=$page" \
            || { VR_GH_ERR="the pull request's events could not be read, so when its base last changed isn't known"; return 1; }
        count=$(jq -e 'if type == "array" then length else error("not a listing") end' <<<"$VR_BODY") \
            && at=$(jq -r '[.[] | select(.event | strings | test("^(automatic_)?base_")) | .created_at | fromdateiso8601 | todateiso8601] | max // ""' <<<"$VR_BODY") \
            || { VR_GH_ERR="the pull request's events could not be read, so when its base last changed isn't known"; return 1; }
        [ -z "$at" ] || [[ "$at" < "$VR_BASE_SINCE" ]] || VR_BASE_SINCE=$at
        [ "$count" -ge 100 ] || return 0
        page=$((page + 1))
    done
}

# vr_base_run <run json>: 0 when the run was created after the base last changed
# (vr_base), else 1 with VR_GH_ERR. A re-run keeps its run's time and its merge.
vr_base_run() {
    [ -n "$VR_BASE_SINCE" ] || return 0
    jq -e --arg at "$VR_BASE_SINCE" '(.created_at | fromdateiso8601) > ($at | fromdateiso8601)' <<<"$1" >/dev/null && return 0
    VR_GH_ERR="the pull request's base changed at $VR_BASE_SINCE, and the run is not known to be newer; a new commit starts one, and so does closing and reopening the pull request when the workflow's pull_request trigger has the type reopened, as it does by default"
    return 1
}

# vr_ran_entry <repo> <check id>: whether the one job in VR_JOBS ran the
# check's suite list entry and the entry passed, by the job's log. Only a
# changed unit is asked (VR_ENTRIES): any other check ran locally before, and
# its hosted job is declared for it. The suite runner prints one line as an
# entry ends, `run-suites: <time> end <entry>, <how> in <n> s; running: ...`,
# and none for an entry it skipped. Sets VR_NOT_RAN to why the job is no proof,
# empty when it is one; returns 1 with VR_GH_ERR when the log can't be read, and
# VR_QUOTA 1 when GitHub refused it because a quota is used up.
vr_ran_entry() {
    local entry job seen
    VR_NOT_RAN=""; VR_GH_ERR=""; VR_QUOTA=0
    entry=$(jq -r --arg c "$2" '.[$c] // ""' <<<"$VR_ENTRIES") || { VR_GH_ERR="the check's suite list entry could not be read"; return 1; }
    [ -n "$entry" ] || return 0
    job=$(jq -r '.[0].id // "" | tostring' <<<"$VR_JOBS") || job=""
    case "$job" in
        ''|*[!0-9]*) VR_GH_ERR="the job has no numeric id, so its log can't be read"; return 1 ;;
    esac
    vr_tmp || { VR_GH_ERR="no scratch directory"; return 1; }
    if [ ! -f "$VR_TMP/log-$job" ]; then
        vr_api "repos/$1/actions/jobs/$job/logs" log || { VR_GH_ERR="gh api could not read the log of job $job"; return 1; }
        [ -n "$VR_BODY" ] || { VR_GH_ERR="the log of job $job is empty"; return 1; }
        printf '%s\n' "$VR_BODY" > "$VR_TMP/log-$job.new" && mv "$VR_TMP/log-$job.new" "$VR_TMP/log-$job" \
            || { VR_GH_ERR="the log of job $job could not be kept"; return 1; }
    fi
    # Each line of a log starts with its time; the first may have a byte-order
    # mark before it. The entry is compared as text, never as a pattern.
    seen=$(LC_ALL=C awk -v want="end $entry, " '
        { sub(/\r$/, ""); sub(/^[^0-9]*[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9:.]+Z /, "") }
        substr($0, 1, 12) == "run-suites: " {
            s = substr($0, 13)
            sub(/^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z /, "", s)
            if (index(s, want) != 1) next
            s = substr(s, length(want) + 1)
            if (s ~ /^passed in [0-9]+ s; running: /) passed++; else other++
        }
        END { print (other ? "other" : passed ? "passed" : "none") }' "$VR_TMP/log-$job") \
        || { VR_GH_ERR="the log of job $job could not be read"; return 1; }
    case "$seen" in
        passed) ;;
        other) VR_NOT_RAN="its log says the suite list entry $entry ended without passing" ;;
        *) VR_NOT_RAN="its log does not show that it ran the suite list entry $entry" ;;
    esac
}

# --- the modes ------------------------------------------------------------------------------

# vr_key_read <session>: sets VR_REC; 0 read, 1 absent, 2 koto failed.
vr_key_read() {
    local rc wt
    VR_REC=""
    koto context exists "$1" "$VR_KEY"
    rc=$?
    case "$rc" in
        0) ;;
        1) return 1 ;;
        *) vr_say "koto context exists $1 $VR_KEY exited $rc"; return 2 ;;
    esac
    VR_REC=$(koto context get "$1" "$VR_KEY") || { vr_say "could not read the $VR_KEY key of $1"; VR_REC=""; return 2; }
    # A node's record names the worktree its git reads ran in, which is also
    # where its children's sessions were opened, and koto may answer them
    # nowhere else. Each is used when this call names none and the directory is
    # still there: /execute reads a node's record from its own checkout.
    if [ -z "$VR_WT" ] || [ -z "$VR_CHILD_DIR" ]; then
        wt=$(jq -r 'if type == "object" and (.work_tree | type) == "string" then .work_tree else "" end' <<<"$VR_REC") || wt=""
        if [ -n "$wt" ] && [ -d "$wt" ]; then
            [ -n "$VR_WT" ] || VR_WT=$wt
            [ -n "$VR_CHILD_DIR" ] || VR_CHILD_DIR=$wt
        fi
    fi
    return 0
}

vr_head() {
    if [ -n "$VR_WT" ]; then
        git -C "$VR_WT" rev-parse --verify -q "HEAD^{commit}"
    else
        git rev-parse --verify -q "HEAD^{commit}"
    fi
}

vr_cmd_open() {
    vr_locate "$VR_S" || { vr_say "could not locate the verification result for $VR_S"; return 2; }
    if vr_open_check "$VR_S" "$VR_LOC_HEAD" "$VR_LOC_MB" "$VR_LOC_RESULT" "$VR_SHARED"; then
        vr_say "the hosted-of-record route is open for $VR_LOC_HEAD"
        return 0
    fi
    vr_print_causes "the hosted-of-record route is closed: "
    return 1
}

# vr_child_checks <children>: sets VR_CHECKS to the record's parts for the
# children, one `<session>@<head>` per line, each part carrying the child's
# session and result head, from that child's stored result and the map at its
# merge-base. 1 (said on stderr) when a child has no stored result, no map,
# no timed-out check or held skip, or one whose row declares no hosted jobs; 2
# for a malformed child or a read that failed, its earlier attempts' included.
vr_child_checks() {
    local root child cs ch res mb timed
    VR_CHECKS="[]"
    root=$(vr_root) || return 2
    while IFS= read -r child; do
        [ -n "$child" ] || continue
        cs=${child%@*}; ch=${child##*@}
        if [ "$cs" = "$child" ] || ! vr_locate "$cs" "$ch"; then
            vr_say "--child [$child] is not <session>@<head>"
            return 2
        fi
        res=$VR_LOC_RESULT
        [ -f "$res" ] || { vr_say "no stored verification result for $cs at $ch"; return 1; }
        mb=$(jq -r '.merge_base // ""' "$res") || return 2
        vr_map_at "$root" "$mb" || { vr_say "$cs at $ch: $VR_MAP_ERR"; return 1; }
        vr_held "$cs" "$res" || { vr_say "$cs at $ch: the earlier attempts can't be read: $VR_HELD_WHY"; return 2; }
        timed=$(vr_route_checks "$res" "$VR_MAP" "$VR_HELD") || return 2
        if jq -e 'length == 0 or any(.[]; (.jobs | length) == 0)' <<<"$timed" >/dev/null; then
            vr_say "$cs at $ch: no timed-out check or held skip, or one whose row declares no hosted jobs"
            return 1
        fi
        VR_CHECKS=$(jq -c --argjson c "$VR_CHECKS" --arg s "$cs" --arg h "$ch" \
            '$c + map({id, session: $s, result_head: $h, jobs: (.jobs | map(. + {run_id: null, conclusion: null, attempt: null}))})' <<<"$timed") || return 2
    done <<EOF
$1
EOF
    return 0
}

vr_cmd_record() {
    local reason clean rc checks="[]" head root res mb timed taken rec
    if [ "$VR_REASON_SET" -eq 1 ]; then
        reason=$VR_REASON
    else
        koto context exists "$VR_S" "$VR_REASON_KEY"
        rc=$?
        case "$rc" in
            0) reason=$(koto context get "$VR_S" "$VR_REASON_KEY") || { vr_say "could not read $VR_REASON_KEY"; return 2; } ;;
            1) reason="" ;;
            *) vr_say "koto context exists $VR_S $VR_REASON_KEY exited $rc"; return 2 ;;
        esac
    fi
    clean=$(vr_sanitize_reason "$reason") || { vr_say "could not clean the reason"; return 2; }
    if [ -z "$clean" ]; then
        vr_say "the route needs a reason: submit hosted_of_record with the reason in detail"
        return 1
    fi
    if [ -z "$VR_CHILDREN" ]; then
        [ -z "$VR_HEAD_OPT" ] || { vr_say "--head goes with --child; the run's own record is at HEAD"; return 2; }
        vr_locate "$VR_S" || { vr_say "could not locate the verification result for $VR_S"; return 2; }
        head=$VR_LOC_HEAD; mb=$VR_LOC_MB; res=$VR_LOC_RESULT
        if ! vr_open_check "$VR_S" "$head" "$mb" "$res" ""; then
            vr_print_causes "the route is closed, so nothing is recorded: "
            return 1
        fi
        root=$(vr_root) || return 2
        vr_map_at "$root" "$mb" || { vr_say "$VR_MAP_ERR"; return 2; }
        timed=$(vr_route_checks "$res" "$VR_MAP" "$VR_HELD" "$VR_CHANGED") || return 2
        checks=$(jq -c 'map({id, jobs: (.jobs | map(. + {run_id: null, conclusion: null, attempt: null}))}
                             + (if .changed == null then {} else {changed} end))' <<<"$timed") || return 2
    else
        head=$VR_HEAD_OPT
        vr_child_checks "$VR_CHILDREN"
        rc=$?
        [ "$rc" -eq 0 ] || return "$rc"
        checks=$VR_CHECKS
    fi
    taken=$(vr_iso "$(vr_now)") || return 2
    rec=$(jq -cn --arg head "$head" --arg taken "$taken" --arg reason "$clean" --argjson checks "$checks" \
        '{head: $head, taken_at: $taken, reason: $reason, checks: $checks}') || return 2
    printf '%s\n' "$rec" | koto context add "$VR_S" "$VR_KEY" \
        || { vr_say "could not write the $VR_KEY key"; return 2; }
    vr_say "recorded the hosted-of-record route for $head: $(jq -r '[.checks[].id] | join(", ")' <<<"$rec")"
    return 0
}

vr_want_head() {
    if [ -n "$VR_HEAD_OPT" ]; then
        printf '%s\n' "$VR_HEAD_OPT"
    else
        vr_head
    fi
}

vr_cmd_check_record() {
    local head rc
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) ;;
        1) vr_say "there is no $VR_KEY key for $VR_S"; return 2 ;;
        *) return 2 ;;
    esac
    if vr_validate_record "$VR_REC" "$head" "$VR_S"; then
        vr_say "the $VR_KEY key is valid for $head"
        return 0
    fi
    vr_print_causes "the $VR_KEY key is not valid: "
    return 1
}

# vr_cmd_read: see --read in the header.
vr_cmd_read() {
    local head rc rhead n m i j check job wf run attempt status matches jconc
    local fills="[]" refused=0 quota=0 pending="" taken limit now new body newbody lines id line
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && vr_say "there is no $VR_KEY key for $VR_S"; return 2; }
    if ! vr_validate_record "$VR_REC" "$head" "$VR_S"; then
        vr_print_causes "hosted_record: the record is not valid: "
        return 1
    fi
    rhead=$(jq -r .head <<<"$VR_REC")
    taken=$(jq -r '.taken_at | fromdateiso8601 | floor' <<<"$VR_REC") || return 2
    now=$(vr_now)
    # The jobs already settled: a refusal has only its own 120 minutes.
    limit=$taken
    if jq -e 'all(.checks[].jobs[]; .run_id != null)' <<<"$VR_REC" >/dev/null; then limit=""; fi
    vr_wait_load "$VR_S" || return 2
    if vr_wait_refused; then
        vr_refused_end "$rhead" "$limit"
        return "$?"
    fi
    if [ -n "$VR_WAIT" ] && [ $((now - taken)) -le "$VR_WAIT_SECS" ] \
        && jq -e --arg h "$rhead" --argjson now "$now" --argjson secs "$VR_READ_SECS" \
            '.head == $h and .refusals == 0 and .read_at != null and .read_at <= $now and $now - .read_at < $secs' <<<"$VR_WAIT" >/dev/null; then
        vr_wait_end "$rhead" "$taken" "still pending" "$(jq -r .pending <<<"$VR_WAIT")" \
            "waiting on $(jq -r --argjson now "$now" '"\(.pending), read \((($now - .read_at) / 60) | floor) minutes ago,"' <<<"$VR_WAIT")"
        return "$?"
    fi
    if ! vr_pr_object "$VR_S"; then
        if [ "$VR_QUOTA" -eq 1 ]; then
            vr_refuse "$VR_S" "$rhead" || return 2
            vr_refused_end "$rhead" "$limit"
            return "$?"
        fi
        vr_say "hosted_record: $VR_PR_ERR, at $rhead"
        return 1
    fi
    if [ "$(jq -r .headRefOid <<<"$VR_PR")" != "$rhead" ]; then
        vr_say "hosted_record: the pull request's head is $(jq -r .headRefOid <<<"$VR_PR"), the record is for $rhead: a new commit voids the route"
        return 1
    fi
    if [ "$(jq -r .isCrossRepository <<<"$VR_PR")" = true ]; then
        vr_say "hosted_record: $VR_PR_URL comes from another repository; its runs are not the base repository's"
        return 1
    fi
    if ! vr_base; then
        if [ "$VR_QUOTA" -eq 1 ]; then
            vr_refuse "$VR_S" "$rhead" || return 2
            vr_refused_end "$rhead" "$limit"
            return "$?"
        fi
        vr_say "hosted_record: refused: $VR_GH_ERR"
        return 1
    fi

    VR_STATUSES=""
    n=$(jq '.checks | length' <<<"$VR_REC")
    i=0
    # A quota refusal ends the read at once: every later call would be
    # refused too.
    while [ "$i" -lt "$n" ] && [ "$quota" -eq 0 ]; do
        check=$(jq -r --argjson i "$i" '.checks[$i].id' <<<"$VR_REC")
        m=$(jq --argjson i "$i" '.checks[$i].jobs | length' <<<"$VR_REC")
        j=0
        while [ "$j" -lt "$m" ]; do
            wf=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].workflow' <<<"$VR_REC")
            job=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].job' <<<"$VR_REC")
            j=$((j + 1))
            if ! vr_runs "$VR_REPO" "$rhead" "$wf" "$VR_PR_NUMBER"; then
                [ "$VR_HOLD" -eq 0 ] || { vr_say "hosted_record: holding, nothing read: $VR_GH_ERR"; return 2; }
                [ "$VR_QUOTA" -eq 0 ] || { quota=1; break; }
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, unreadable: $VR_GH_ERR"
                refused=$((refused + 1)); continue
            fi
            if [ "$VR_RUN" = null ]; then
                pending="$pending${pending:+, }$check/$job"
                continue
            fi
            if ! vr_base_run "$VR_RUN"; then
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, $VR_GH_ERR"
                refused=$((refused + 1)); continue
            fi
            run=$(jq -r .id <<<"$VR_RUN")
            attempt=$(jq -r '.run_attempt // 1' <<<"$VR_RUN")
            status=$(jq -r '.status // ""' <<<"$VR_RUN")
            case "$run$attempt" in *[!0-9]*|'')
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, the run has no numeric id and attempt"
                refused=$((refused + 1)); continue ;;
            esac
            if ! vr_job "$VR_REPO" "$run" "$attempt" "$job"; then
                [ "$VR_QUOTA" -eq 0 ] || { quota=1; break; }
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, unreadable: $VR_GH_ERR"
                refused=$((refused + 1)); continue
            fi
            matches=$(jq 'length' <<<"$VR_JOBS")
            if [ "$matches" -gt 1 ]; then
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, run $run attempt $attempt has $matches jobs of that name"
                refused=$((refused + 1)); continue
            fi
            if [ "$matches" -eq 0 ]; then
                if [ "$status" = completed ]; then
                    vr_say "hosted_record: check $check, job $job, commit $rhead: refused, run $run attempt $attempt completed with no job of that name"
                    refused=$((refused + 1))
                else
                    pending="$pending${pending:+, }$check/$job"
                fi
                continue
            fi
            if [ "$(jq -r '.[0].status // ""' <<<"$VR_JOBS")" != completed ]; then
                pending="$pending${pending:+, }$check/$job"
                continue
            fi
            jconc=$(jq -r '.[0].conclusion // "none"' <<<"$VR_JOBS")
            if [ "$jconc" != success ]; then
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, run $run attempt $attempt concluded $jconc"
                refused=$((refused + 1)); continue
            fi
            if ! vr_signed_off "$VR_REPO" "$rhead" "$check"; then
                [ "$VR_QUOTA" -eq 0 ] || { quota=1; break; }
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, unreadable: $VR_GH_ERR"
                refused=$((refused + 1)); continue
            fi
            if [ -n "$VR_SIGNED" ]; then
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, a local sign-off was posted at this commit ($VR_SIGNED), so the green job may have skipped the check; a new commit has no sign-off"
                refused=$((refused + 1)); continue
            fi
            if ! vr_ran_entry "$VR_REPO" "$check"; then
                [ "$VR_QUOTA" -eq 0 ] || { quota=1; break; }
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, unreadable: $VR_GH_ERR"
                refused=$((refused + 1)); continue
            fi
            if [ -n "$VR_NOT_RAN" ]; then
                vr_say "hosted_record: check $check, job $job, commit $rhead: refused, the job is green but $VR_NOT_RAN"
                refused=$((refused + 1)); continue
            fi
            fills=$(jq -c --argjson f "$fills" --argjson i "$i" --argjson j "$((j - 1))" --argjson run "$run" --argjson a "$attempt" \
                -n '$f + [{i: $i, j: $j, run_id: $run, attempt: $a}]') || return 2
        done
        i=$((i + 1))
    done

    # A job already seen to refuse decides, whatever GitHub refused after it.
    if [ "$quota" -eq 1 ]; then
        vr_refuse "$VR_S" "$rhead" || return 2
        [ "$refused" -eq 0 ] || return 1
        vr_refused_end "$rhead" "$limit"
        return "$?"
    fi
    if [ "$refused" -ne 0 ]; then
        vr_wait_clear "$VR_S" || return 2
        return 1
    fi
    if [ -n "$pending" ]; then
        VR_WAIT=$(jq -cn --arg h "$rhead" --arg p "$pending" --argjson now "$now" \
            '{head: $h, read_at: $now, pending: $p, refusals: 0, since: null, refused_at: null, until: null}') || return 2
        vr_wait_save "$VR_S" || return 2
        vr_wait_end "$rhead" "$taken" "still pending" "$pending" "waiting on $pending"
        return "$?"
    fi

    if [ "$VR_DRY" -eq 1 ]; then
        vr_say "hosted_record: every hosted job of record concluded success at $rhead (a dry run: nothing written)"
        return 0
    fi
    new=$(jq -c --argjson f "$fills" \
        'reduce $f[] as $x (.; .checks[$x.i].jobs[$x.j] |= (.run_id = $x.run_id | .conclusion = "success" | .attempt = $x.attempt))' \
        <<<"$VR_REC") || return 2
    printf '%s\n' "$new" | koto context add "$VR_S" "$VR_KEY" \
        || { vr_say "could not write the $VR_KEY key"; return 2; }

    # Each check's line, rebuilt from the filled record. The lines about a
    # changed command open the body: when they don't, or another line reads like
    # one, every such line goes and the script's own are put at the top. The
    # rest of the body is kept as it is.
    lines="{}"
    for id in $(jq -r '.checks[].id' <<<"$new"); do
        line=$(vr_body_line "$new" "$id" "$VR_PR_URL") || return 2
        lines=$(jq -c --argjson l "$lines" --arg k "$id" --arg v "$line" -n '$l + {($k): $v}') || return 2
    done
    vr_tmp || return 2
    body="$VR_TMP/body.md"
    newbody="$VR_TMP/body.new.md"
    jq -j '.body | gsub("\r\n?"; "\n")' <<<"$VR_PR" > "$body" || return 2
    jq -jn --rawfile b "$body" --argjson lines "$lines" --argjson rec "$new" --arg prefix "$VR_LINE_PREFIX" \
        --arg changed_prefix "$VR_CHANGED_PREFIX" "$VR_CHANGED_JQ"'
        [$rec.checks[] | changed_lines] as $want
        | ($want | length) as $n
        | ($b | split("\n")) as $all
        | (if $all[:$n] == $want and (($all[$n] // "") | test("[^ \t]") | not) and all($all[$n:][]; about_changed | not) then $all
           else [$all[] | select(about_changed | not)]
                | if $n == 0 then .
                  else $want + [""] + (. as $r | (first(range($r | length) | select($r[.] | test("[^ \t]"))) // ($r | length)) as $i | $r[$i:]) end
           end) as $ls
        | ($ls | map(. as $l | (first($lines | to_entries[] | . as $e | select($l | startswith($prefix + $e.key + " at ")) | $e.value) // $l))) as $new
        | ($lines | to_entries | map(.value) | map(select(. as $v | $new | index([$v]) | not))) as $missing
        | if ($missing | length) == 0 then $new | join("\n")
          else ($new | join("\n") | sub("\n+$"; "")) + "\n\n" + ($missing | join("\n")) + "\n" end' > "$newbody" || return 2
    if ! cmp -s "$body" "$newbody"; then
        if ! vr_gh_pr edit "$VR_PR_URL" --body-file "$newbody"; then
            if [ "$VR_QUOTA" -eq 1 ]; then
                vr_refuse "$VR_S" "$rhead" edit || return 2
                vr_refused_end "$rhead"
                return "$?"
            fi
            vr_say "gh pr edit $VR_PR_URL failed"
            return 2
        fi
    fi
    # Only now: a body edit refused again and again is refusals in a row. A
    # refused gh pr ready keeps its row until --mark-ready gets it through.
    [ "$(jq -r '.write // ""' <<<"${VR_WAIT:-null}")" = ready ] || vr_wait_clear "$VR_S" || return 2
    vr_say "hosted_record: every hosted job of record concluded success at $rhead"
    return 0
}

# vr_settled_core <head>: --settled for a key already read into VR_REC.
vr_settled_core() {
    local head=$1 rhead n m i j check job wf run attempt rjson
    rhead=$(jq -r '.head // ""' <<<"$VR_REC")
    if [ "$rhead" != "$head" ]; then
        vr_say "not settled: the record is for $rhead, the head is $head"
        return 1
    fi
    if ! vr_validate_record "$VR_REC" "$head" "$VR_S"; then
        vr_print_causes "not settled: "
        return 1
    fi
    if jq -e 'any(.checks[].jobs[]; .run_id == null)' <<<"$VR_REC" >/dev/null; then
        vr_say "not settled: the hosted jobs of record have not been read at $rhead: $(jq -r '[.checks[] | .id as $c | .jobs[] | select(.run_id == null) | "\($c)/\(.job)"] | join(", ")' <<<"$VR_REC")"
        return 1
    fi
    vr_wait_load "$VR_S" || return 2
    if vr_wait_refused; then
        vr_say "not settled: $(vr_refused_text)"
        return 1
    fi
    if ! vr_pr_object "$VR_S"; then
        [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
        vr_say "$VR_PR_ERR"
        return 2
    fi
    if [ "$(jq -r .headRefOid <<<"$VR_PR")" != "$rhead" ]; then
        vr_say "not settled: the pull request's head is $(jq -r .headRefOid <<<"$VR_PR"), the record is for $rhead"
        return 1
    fi
    vr_tmp || return 2
    jq -j '.body // ""' <<<"$VR_PR" > "$VR_TMP/settled-body.md" || return 2
    VR_CAUSES=""
    if ! vr_changed_check "$VR_TMP/settled-body.md" "$VR_REC"; then
        vr_print_causes "not settled: "
        return 1
    fi
    if ! vr_base; then
        [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
        vr_say "not settled: $VR_GH_ERR"
        return 1
    fi
    VR_STATUSES=""
    n=$(jq '.checks | length' <<<"$VR_REC")
    i=0
    while [ "$i" -lt "$n" ]; do
        check=$(jq -r --argjson i "$i" '.checks[$i].id' <<<"$VR_REC")
        m=$(jq --argjson i "$i" '.checks[$i].jobs | length' <<<"$VR_REC")
        j=0
        while [ "$j" -lt "$m" ]; do
            wf=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].workflow' <<<"$VR_REC")
            job=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].job' <<<"$VR_REC")
            run=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].run_id' <<<"$VR_REC")
            attempt=$(jq -r --argjson i "$i" --argjson j "$j" '.checks[$i].jobs[$j].attempt' <<<"$VR_REC")
            j=$((j + 1))
            # Every filled run is read again, once for all its jobs, so a key
            # filled by hand settles nothing.
            vr_tmp || return 2
            if [ ! -f "$VR_TMP/run-$run.json" ]; then
                if ! vr_api "repos/$VR_REPO/actions/runs/$run"; then
                    [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
                    vr_say "not settled: check $check, job $job: run $run could not be read"
                    return 1
                fi
                printf '%s\n' "$VR_BODY" > "$VR_TMP/run-$run.json" || return 2
            fi
            rjson=$(cat "$VR_TMP/run-$run.json") || return 2
            if ! jq -e --arg wf "$wf" --arg head "$rhead" --arg repo "$VR_REPO" --argjson pr "$VR_PR_NUMBER" --argjson a "$attempt" \
                --argjson merged "$VR_MERGED" "$VR_JQ_WHOSE"'
                    ($repo | ascii_downcase) as $r
                    | type == "object"
                    and ((.path // "") | split("@")[0]) == $wf
                    and .event == "pull_request"
                    and .head_sha == $head
                    and ((.repository.full_name // "") | ascii_downcase) == $r
                    and ((.head_repository.full_name // "") | ascii_downcase) == $r
                    and (named($pr) or emptied($merged))
                    and (.run_attempt // 1) == $a' <<<"$rjson" >/dev/null; then
                vr_say "not settled: check $check, job $job: run $run is not $wf's latest attempt ($attempt) for this pull request at $rhead"
                return 1
            fi
            if ! jq -e --argjson pr "$VR_PR_NUMBER" "$VR_JQ_WHOSE"'named($pr)' <<<"$rjson" >/dev/null \
                && ! vr_merged_alone "$VR_REPO" "$rhead" "$VR_PR_NUMBER"; then
                [ "$VR_HOLD" -eq 1 ] || { vr_settled_refused "$rhead"; return "$?"; }
                vr_say "not settled, holding: $VR_GH_ERR"
                return 2
            fi
            if ! vr_base_run "$rjson"; then
                vr_say "not settled: check $check, job $job: $VR_GH_ERR"
                return 1
            fi
            if ! vr_job "$VR_REPO" "$run" "$attempt" "$job"; then
                [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
                vr_say "not settled: check $check, job $job: $VR_GH_ERR"
                return 1
            fi
            if ! jq -e 'length == 1 and .[0].status == "completed" and .[0].conclusion == "success"' <<<"$VR_JOBS" >/dev/null; then
                vr_say "not settled: check $check: run $run attempt $attempt has no single job $job concluded success"
                return 1
            fi
            if ! vr_signed_off "$VR_REPO" "$rhead" "$check"; then
                [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
                vr_say "not settled: check $check, job $job: $VR_GH_ERR"
                return 1
            fi
            if [ -n "$VR_SIGNED" ]; then
                vr_say "not settled: check $check: a local sign-off was posted at $rhead ($VR_SIGNED), so the green job $job may have skipped it"
                return 1
            fi
            if ! vr_ran_entry "$VR_REPO" "$check"; then
                [ "$VR_QUOTA" -eq 0 ] || { vr_settled_refused "$rhead"; return "$?"; }
                vr_say "not settled: check $check, job $job: $VR_GH_ERR"
                return 1
            fi
            if [ -n "$VR_NOT_RAN" ]; then
                vr_say "not settled: check $check, job $job is green but $VR_NOT_RAN"
                return 1
            fi
        done
        i=$((i + 1))
    done
    # Every read was answered: a later refusal starts its wait afresh, unless
    # it is a write that was refused.
    if [ -n "$VR_WAIT" ] && jq -e '.refusals > 0 and .write == null' <<<"$VR_WAIT" >/dev/null; then
        vr_wait_clear "$VR_S" || return 2
    fi
    return 0
}

# vr_settled_refused <head>: a quota refusal inside --settled. Nothing is
# settled, and the next call waits. 2 when the wait can't be written.
vr_settled_refused() {
    vr_refuse "$VR_S" "$1" || return 2
    vr_say "not settled: $(vr_refused_text)"
    return 1
}

vr_cmd_settled() {
    local head rc
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) ;;
        1) vr_say "no $VR_KEY key: nothing to settle"; return 0 ;;
        *) return 2 ;;
    esac
    vr_settled_core "$head"
    rc=$?
    [ "$rc" -eq 0 ] && vr_say "the hosted jobs of record are settled at $head"
    return "$rc"
}

vr_cmd_ready() {
    local head rc
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) ;;
        1) if [ "$VR_ABSENT_OK" -eq 1 ]; then
               vr_say "no $VR_KEY key: no hosted route to be ready on"
               return 0
           fi
           vr_say "no $VR_KEY key: there is no record to be ready on"; return 1 ;;
        *) return 2 ;;
    esac
    vr_settled_core "$head"
    rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    if [ "$(jq -r .isDraft <<<"$VR_PR")" = true ]; then
        vr_say "not ready: $VR_PR_URL is still a draft; run verification-route.sh --mark-ready --session $VR_S"
        return 1
    fi
    vr_tmp || return 2
    jq -j '.body' <<<"$VR_PR" > "$VR_TMP/ready-body.md" || return 2
    if ! vr_body_check ready "$VR_TMP/ready-body.md" "$VR_REC" "$VR_PR_URL"; then
        vr_print_causes "not ready: "
        return 1
    fi
    vr_say "ready: $VR_PR_URL is out of draft at $head and every line links its run"
    return 0
}

vr_cmd_mark_ready() {
    local head rc
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) ;;
        1) if [ "$VR_ABSENT_OK" -eq 1 ]; then
               # A parent's ready call: with no child on the route it is the
               # plain gh pr ready; with one, the read settles first.
               vr_any_child_record
               rc=$?
               case "$rc" in
                   0) vr_say "--mark-ready refused: a child took the hosted-of-record route and $VR_KEY is not recorded yet; tick, and mark ready once the hosted read settles"
                      return 1 ;;
                   1) [ -n "$VR_PR_OPT" ] || { vr_say "--mark-ready --absent-ok needs --pr"; return 2; }
                      gh pr ready "$VR_PR_OPT" || { vr_say "gh pr ready $VR_PR_OPT failed"; return 2; }
                      return 0 ;;
                   *) return 2 ;;
               esac
           fi
           vr_say "no $VR_KEY key: nothing to mark ready on"; return 1 ;;
        *) return 2 ;;
    esac
    # vr_settled_core re-reads the pull request, so its head is checked just
    # before gh pr ready.
    vr_settled_core "$head"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        vr_say "--mark-ready refused: the record is not settled for the pull request's current head"
        return 1
    fi
    if [ "$(jq -r .isDraft <<<"$VR_PR")" != true ]; then
        vr_say "$VR_PR_URL is already out of draft"
        vr_wait_clear "$VR_S"
        return "$?"
    fi
    if ! vr_gh_pr ready "$VR_PR_URL"; then
        if [ "$VR_QUOTA" -eq 1 ]; then
            vr_refuse "$VR_S" "$head" ready || return 2
            vr_say "gh pr ready $VR_PR_URL: $(vr_refused_text)"
            return 2
        fi
        vr_say "gh pr ready $VR_PR_URL failed"
        return 2
    fi
    vr_wait_clear "$VR_S"
}

vr_cmd_lines() {
    local head rc id changed
    head=$(vr_want_head) || { vr_say "HEAD does not name a commit"; return 2; }
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) ;;
        1) vr_say "no $VR_KEY key: the body needs no Hosted of record line"; return 1 ;;
        *) return 2 ;;
    esac
    if [ "$(jq -r '.head // ""' <<<"$VR_REC")" != "$head" ]; then
        vr_say "the $VR_KEY key is for another head; the body needs no Hosted of record line at $head"
        return 1
    fi
    changed=$(vr_changed_lines "$VR_REC") || return 2
    [ -z "$changed" ] || printf '%s\n\n' "$changed"
    for id in $(jq -r '.checks[].id' <<<"$VR_REC"); do
        vr_body_line "$VR_REC" "$id" || return 2
    done
    vr_reason_line "$VR_REC" || return 2
}

# --- /execute's records: a shared or node pull request's -------------------------------------

# vr_default_base <root>: origin's default branch as a ref, origin/main when
# refs/remotes/origin/HEAD is absent.
vr_default_base() {
    git -C "$1" symbolic-ref --quiet --short refs/remotes/origin/HEAD || echo origin/main
}

# vr_child_names: the children --collect reads, one per line: the --child
# names, else the ones `koto workflows --children <session>` lists.
vr_child_names() {
    local out
    if [ -n "$VR_CHILDREN" ]; then
        printf '%s' "$VR_CHILDREN"
        return 0
    fi
    out=$(koto workflows --children "$VR_S" </dev/null) || { vr_say "koto workflows --children $VR_S failed"; return 2; }
    jq -r 'if type == "array" and all(.[]; (.name | type) == "string") then .[].name else error("not a list") end' <<<"$out" \
        || { vr_say "koto workflows --children $VR_S did not answer a list of sessions"; return 2; }
}

# vr_cmd_collect <head>: see --collect in the header.
vr_cmd_collect() {
    local head=$1 names child rc rec ch reason parts="" reasons="[]" refused=0 units=0 root base mb clean taken new
    names=$(vr_child_names) || return 2
    while IFS= read -r child; do
        [ -n "$child" ] || continue
        if ! grep -Eq "$VR_SESSION_RE" <<<"$child" || [ "$child" = . ] || [ "$child" = .. ]; then
            vr_say "--child [$child] is not a session name"
            return 2
        fi
        vr_child_koto context exists "$child" hosted_of_record </dev/null >/dev/null
        rc=$?
        case "$rc" in
            0) ;;
            1) continue ;;
            *) vr_say "koto context exists $child hosted_of_record exited $rc"; return 2 ;;
        esac
        rec=$(vr_child_koto context get "$child" hosted_of_record </dev/null) \
            || { vr_say "could not read $child's hosted_of_record"; return 2; }
        ch=$(jq -r 'if type == "object" and (.head | type) == "string" then .head else "" end' <<<"$rec") || ch=""
        if ! grep -Eq "$VR_SHA_RE" <<<"$ch"; then
            vr_say "$child's hosted_of_record names no head"
            refused=1
            continue
        fi
        # The child's own record, against its own stored result and map.
        if ! vr_validate_record "$rec" "$ch" "$child"; then
            vr_print_causes "$child's hosted_of_record is not valid: "
            refused=1
            continue
        fi
        [ "$VR_UNITS" = "{}" ] || units=1
        reason=$(jq -r '.reason' <<<"$rec")
        reasons=$(jq -c --argjson r "$reasons" --arg x "$reason" -n 'if ($r | index([$x])) then $r else $r + [$x] end') || return 2
        parts="$parts$child@$ch
"
    done <<EOF
$names
EOF
    if [ -z "$parts" ] && [ "$refused" -eq 0 ]; then
        vr_say "no child took the hosted-of-record route; nothing recorded"
        return 4
    fi
    [ "$refused" -eq 0 ] || { vr_say "the hosted-of-record route is refused for $head, so nothing is recorded"; return 1; }

    # The children's diffs each passed --open; the pull request's whole diff
    # is what its hosted jobs run on, so it is checked again here.
    root=$(vr_root) || { vr_say "not inside a git working tree"; return 2; }
    base=${VR_BASE_OPT:-$(vr_default_base "$root")}
    mb=$(git -C "$root" merge-base "$base" "$head") || { vr_say "no merge-base of $base and $head"; return 2; }
    VR_CAUSES=""
    if ! vr_diff_check "$root" "$mb" "$head" "$units"; then
        vr_print_causes "the hosted-of-record route is closed for $head: "
        return 1
    fi

    vr_child_checks "$parts"
    rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    clean=$(vr_sanitize_reason "$(jq -r 'join("; ")' <<<"$reasons")") || return 2
    [ -n "$clean" ] || { vr_say "the children's reasons are empty"; return 1; }

    # A key already valid at this head, for the same checks and reason, is
    # kept: its taken_at is when the wait started.
    vr_key_read "$VR_S"
    rc=$?
    case "$rc" in
        0) if jq -e --arg h "$head" --arg r "$clean" --argjson c "$VR_CHECKS" '
                   type == "object" and .head == $h and .reason == $r
                   and ((.checks // []) | map({id, session, result_head, jobs: (.jobs | map({workflow, job}))}))
                       == ($c | map({id, session, result_head, jobs: (.jobs | map({workflow, job}))}))' <<<"$VR_REC" >/dev/null 2>&1 \
               && vr_validate_record "$VR_REC" "$head" "$VR_S"; then
               vr_say "the $VR_KEY key already records the route for $head; kept"
               return 0
           fi ;;
        1) ;;
        *) return 2 ;;
    esac
    taken=$(vr_iso "$(vr_now)") || return 2
    new=$(jq -cn --arg head "$head" --arg taken "$taken" --arg reason "$clean" --argjson checks "$VR_CHECKS" --arg wt "$VR_WT" \
        '{head: $head, taken_at: $taken, reason: $reason, checks: $checks}
         + (if $wt == "" then {} else {work_tree: $wt} end)') || return 2
    # The parent's record is checked as its readers will check it, part by
    # part against each child's stored result and map, before it is written.
    if ! vr_validate_record "$new" "$head" "$VR_S"; then
        vr_print_causes "the hosted-of-record route is refused for $head: "
        return 1
    fi
    printf '%s\n' "$new" | koto context add "$VR_S" "$VR_KEY" \
        || { vr_say "could not write the $VR_KEY key"; return 2; }
    vr_say "recorded the hosted-of-record route for $head as $VR_KEY: $(jq -r '[.checks[] | "\(.id) (\(.session))"] | join(", ")' <<<"$new")"
    return 0
}

# vr_any_child_record: 0 when one of the children holds hosted_of_record, 1
# when none does, 2 when a read failed.
vr_any_child_record() {
    local names child rc
    names=$(vr_child_names) || return 2
    while IFS= read -r child; do
        [ -n "$child" ] || continue
        vr_child_koto context exists "$child" hosted_of_record </dev/null >/dev/null
        rc=$?
        case "$rc" in
            0) return 0 ;;
            1) ;;
            *) vr_say "koto context exists $child hosted_of_record exited $rc"; return 2 ;;
        esac
    done <<EOF
$names
EOF
    return 1
}

# vr_cmd_parent_read: see --parent-read in the header.
vr_cmd_parent_read() {
    local head rc
    # No child took the route: nothing is read from GitHub at all.
    vr_any_child_record
    rc=$?
    case "$rc" in
        0) ;;
        1) vr_say "no child took the hosted-of-record route; nothing to read"; return 0 ;;
        *) return 2 ;;
    esac
    vr_wait_load "$VR_S" || return 2
    # The head isn't known until the pull request is read, so this run's record
    # may be for an older one: these refusals, whichever call met them, run on
    # their own 120 minutes.
    if vr_wait_refused; then
        vr_refused_end "$VR_PR_OPT"
        return "$?"
    fi
    if ! vr_pr_object "$VR_S"; then
        if [ "$VR_QUOTA" -eq 1 ]; then
            vr_refuse "$VR_S" "$(jq -r '.head // ""' <<<"${VR_WAIT:-null}")" || return 2
            vr_refused_end "$VR_PR_OPT"
            return "$?"
        fi
        vr_say "$VR_PR_ERR"
        return 2
    fi
    head=$(jq -r .headRefOid <<<"$VR_PR")
    grep -Eq "$VR_SHA_RE" <<<"$head" || { vr_say "the pull request's head [$head] is not a commit id"; return 2; }
    vr_cmd_collect "$head"
    rc=$?
    case "$rc" in
        0) ;;
        4) return 0 ;;
        *) return "$rc" ;;
    esac
    VR_HEAD_OPT=$head
    vr_cmd_read
}

vr_usage() {
    cat >&2 <<'EOF'
Usage: verification-route.sh --open --session <s> [--shared-branch <v>]
       verification-route.sh --record --session <s> [--reason <text>] [--head <sha> --child <session>@<head>]...
       verification-route.sh --check-record|--read|--settled|--ready|--mark-ready --session <s> [--head <sha>]
       verification-route.sh --lines --session <s>
       verification-route.sh --collect --session <s> --head <sha> [--base <ref>] [--child <session>]...
       verification-route.sh --parent-read --session <s> --pr <url> [--base <ref>] [--child <session>]...
  every mode but --open also takes [--key <k>] [--pr <url>] [--work-tree <dir>] [--child-dir <dir>];
  --read takes [--dry-run], --ready and --mark-ready take [--absent-ok],
  --mark-ready --absent-ok takes [--child <session>]...
EOF
}

vr_main() {
    local mode tool tools rc
    [ $# -ge 1 ] || { vr_usage; return 2; }
    mode=$1
    shift
    case "$mode" in
        --open|--record|--check-record|--read|--settled|--ready|--mark-ready|--lines|--collect|--parent-read) ;;
        -h|--help) vr_usage; return 0 ;;
        *) vr_usage; return 2 ;;
    esac
    VR_S=""; VR_SHARED=""; VR_REASON=""; VR_REASON_SET=0; VR_HEAD_OPT=""; VR_CHILDREN=""
    VR_KEY=hosted_of_record; VR_PR_OPT=""; VR_WT=""; VR_CHILD_DIR=""; VR_BASE_OPT=""; VR_DRY=0; VR_ABSENT_OK=0
    while [ $# -gt 0 ]; do
        case "$1" in
            --session)
                [ $# -ge 2 ] && [ -z "$VR_S" ] || { vr_usage; return 2; }
                VR_S=$2; shift 2 ;;
            --shared-branch)
                [ "$mode" = --open ] && [ $# -ge 2 ] || { vr_usage; return 2; }
                VR_SHARED=$2; shift 2 ;;
            --reason)
                [ "$mode" = --record ] && [ $# -ge 2 ] || { vr_usage; return 2; }
                VR_REASON=$2; VR_REASON_SET=1; shift 2 ;;
            --child)
                case "$mode" in --record|--collect|--parent-read|--mark-ready) ;; *) vr_usage; return 2 ;; esac
                [ $# -ge 2 ] && [ -n "$2" ] || { vr_usage; return 2; }
                VR_CHILDREN="$VR_CHILDREN$2
"
                shift 2 ;;
            --head)
                case "$mode" in --open|--lines|--parent-read) vr_usage; return 2 ;; esac
                [ $# -ge 2 ] || { vr_usage; return 2; }
                grep -Eq "$VR_SHA_RE" <<<"$2" || { vr_say "--head [$2] is not a commit id"; return 2; }
                VR_HEAD_OPT=$2; shift 2 ;;
            --key)
                [ "$mode" != --open ] && [ $# -ge 2 ] || { vr_usage; return 2; }
                grep -Eq "$VR_KEY_RE" <<<"$2" || { vr_say "--key [$2] is not hosted_of_record or run/hosted/<node>"; return 2; }
                VR_KEY=$2; shift 2 ;;
            --pr)
                [ "$mode" != --open ] && [ $# -ge 2 ] && [ -n "$2" ] || { vr_usage; return 2; }
                vr_pr_url_lib || return 2
                pr_url_parse "$2" || { vr_say "--pr [$2] is not a pull request URL"; return 2; }
                VR_PR_OPT=$2; shift 2 ;;
            --work-tree)
                [ "$mode" != --open ] && [ $# -ge 2 ] && [ -d "${2:-}" ] || { vr_say "--work-tree needs a directory"; return 2; }
                VR_WT=$2; shift 2 ;;
            --child-dir)
                [ "$mode" != --open ] && [ $# -ge 2 ] && [ -d "${2:-}" ] || { vr_say "--child-dir needs a directory"; return 2; }
                VR_CHILD_DIR=$2; shift 2 ;;
            --base)
                case "$mode" in --collect|--parent-read) ;; *) vr_usage; return 2 ;; esac
                [ $# -ge 2 ] && [ -n "$2" ] || { vr_usage; return 2; }
                case "$2" in -*) vr_say "--base [$2] is not a ref"; return 2 ;; esac
                VR_BASE_OPT=$2; shift 2 ;;
            --dry-run)
                [ "$mode" = --read ] || { vr_usage; return 2; }
                VR_DRY=1; shift ;;
            --absent-ok)
                case "$mode" in --ready|--mark-ready) ;; *) vr_usage; return 2 ;; esac
                VR_ABSENT_OK=1; shift ;;
            *) vr_usage; return 2 ;;
        esac
    done
    [ -n "$VR_S" ] || { vr_usage; return 2; }
    grep -Eq "$VR_SESSION_RE" <<<"$VR_S" && [ "$VR_S" != . ] && [ "$VR_S" != .. ] \
        || { vr_say "--session [$VR_S] is not a session name"; return 2; }
    if [ "$mode" = --record ] && [ -n "$VR_CHILDREN" ] && [ -z "$VR_HEAD_OPT" ]; then
        vr_say "--child needs --head, the shared or node pull request's head"
        return 2
    fi
    if [ "$mode" = --collect ] && [ -z "$VR_HEAD_OPT" ]; then
        vr_say "--collect needs --head, the shared or node pull request's head"
        return 2
    fi
    if [ "$mode" = --parent-read ] && [ -z "$VR_PR_OPT" ]; then
        vr_say "--parent-read needs --pr, the shared or node pull request"
        return 2
    fi
    # --open needs koto only for a result that skipped a check, and vr_held
    # closes the route when it can't be run.
    tools="git jq"
    [ "$mode" = --open ] || tools="$tools koto"
    case "$mode" in
        --read|--settled|--ready|--mark-ready|--parent-read) tools="$tools gh" ;;
    esac
    for tool in $tools; do
        command -v "$tool" >/dev/null 2>&1 || { vr_say "$tool is not on PATH"; return 2; }
    done
    case "$mode" in
        --open) vr_cmd_open ;;
        --record) vr_cmd_record ;;
        --check-record) vr_cmd_check_record ;;
        --read) vr_cmd_read ;;
        --settled) vr_cmd_settled ;;
        --ready) vr_cmd_ready ;;
        --mark-ready) vr_cmd_mark_ready ;;
        --lines) vr_cmd_lines ;;
        --collect) vr_cmd_collect "$VR_HEAD_OPT" ;;
        --parent-read) vr_cmd_parent_read ;;
    esac
    rc=$?
    return "$rc"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    trap vr_cleanup EXIT
    vr_main "$@"
    exit $?
fi
