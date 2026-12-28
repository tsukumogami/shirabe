# worker-join.sh -- whether a holding's worker is still there, as niwa lists it.
#
# Sourced, never run. Callers set PROG and `set -uo pipefail` first. bash 3.2.
# docs/designs/DESIGN-cf3-record-matches-niwa.md is the design.
#
# A holding names a worker the coordinator dispatched. Whether that worker
# still exists is niwa's answer, never the record's: a worker a person removed
# with niwa is gone the moment its listing row is, and holds no slot under the
# cap from then on. Every reader that decides it asks the functions here, so
# for one listing and one holding they all give the same answer.
#
# The step: one script run's private cache directory (mode 0700), opened by
# wj_open, holding the listing read for this run and rd_deadline's files. A
# step reads `niwa list --json` at most once, under a budget of
# COORD_READ_BUDGET seconds (default 20) for the whole step and
# COORD_READ_DEADLINE seconds (default 10) for one read. Only the manager's
# own workspace root is ever read (see wj_listing), so the step caches one
# listing; any other root reads workspace-unreadable without a call.
#
#   wj_open <dir> [<own-root>]
#       Opens the step: a new private directory inside <dir>, the caller's
#       own temporary directory, which the caller removes on exit. Starts the
#       budget and opens rd_deadline's idle pipe when no one has. <own-root>
#       is the manager's own workspace root when the caller has already
#       found it with dc_workspace_root from the same working directory;
#       without it the step finds it. Once open, later calls return at once.
#       Call it in the script's main shell: a step opened inside `$(...)`
#       lasts only as long as that, so a caller that reads from `$(...)`
#       opens the step before it, and every read reuses it. wj_listing
#       and wj_liveness never open a step themselves: called before wj_open,
#       they answer listing-failed without running niwa. Returns 2 when <dir>
#       isn't a directory or no directory can be made in it.
#
#   wj_listing <root>
#       The listing of workspace root <root>: sets WJ_OUTCOME to good,
#       listing-failed, listing-timeout, listing-invalid or
#       workspace-unreadable and WJ_LISTING to the cached listing's path
#       (empty unless good), and prints that path. The first call of a step
#       runs `"${NIWA:-niwa}" list --json` from the root under rd_deadline
#       with the smaller of the per-read deadline and the budget left; every
#       later one reuses the answer. A call with no budget left records
#       listing-timeout without running anything. A listing is good only when
#       niwa exits 0 within its deadline and prints a JSON array. A root is
#       unreadable when it isn't a directory, holds no .niwa/, or isn't the
#       manager's own workspace root (dispatch-common.sh dc_workspace_root,
#       from the working directory): a kept root is only ever compared with
#       that one, so a stored path never steers the read. Returns 0.
#
#   wj_fresh
#       Drops the step's cached listing and restarts its budget, so the next
#       wj_listing runs niwa again. dispatch-worker.sh reads the listing
#       before its launch and again after it, when the new worker can only
#       be in a fresh read. Returns 0; a step not open stays closed.
#
#   wj_liveness <holding-json> [<claimed-json>]
#       Prints {liveness, reason, row}: live (reason listed, row the paired
#       listing row), gone (reason not-listed, or half-made or half-removed
#       with a fourth key, `left`, below; row null) or unknown (row null). A
#       holding whose dispatch status is `dispatching` is unknown
#       with reason dispatching before any read. A listing that isn't good
#       makes it unknown with the listing's outcome as the reason. With a
#       kept identity (the holding's `identity`, cleaned by state-schema.jq
#       identity_clean) naming a dispatch id or an instance name, the root is
#       its workspace_root (the manager's own when it keeps none), and a row
#       pairs when its `dispatch_id` or `authority.dispatch_id` is the kept
#       dispatch id, or its `name` is the kept instance name; rows pairing on
#       the top-level `dispatch_id` are preferred. With none, the root is the
#       manager's own and a row matches when its `session_name`, or its
#       `name` after the `+`, is the topic's niwa slug, `-` and eight
#       lowercase hex digits. <claimed-json>, a JSON array of the identities
#       other holdings keep, takes out of that topic match every row one of
#       them pairs with: niwa cuts the slug at 40 characters, so a sibling
#       whose topic shares its first 40 has a worker this topic matches too,
#       and its kept identity is what says the row is the sibling's. A row
#       whose `state` is `half-made` or `half-removed` (niwa stopped while it
#       set the instance up, or took it down) is never a worker and is set
#       aside before the rows are counted. One row left is live, none is
#       gone, and two or more is unknown with reason ambiguous. One row whose
#       `state` is `being-made` (niwa is still setting it up) is unknown with
#       reason being-made: no worker has started, and one still may. A gone
#       answer that set rows aside has the first one's state as its reason
#       and the rows themselves in `left`, so a caller can name what is
#       still on disk; `left` is on no other answer. Kept values are
#       compared as data only, never put into a regex. Returns 0, or 2 when the holding isn't a JSON object or the
#       claimed identities aren't an array. With WJ_ANSWER_FORM=lines it
#       prints the same answer as lines instead (dispatch-worker.sh
#       find_worker reads it so, which spares it a jq of its own): the
#       liveness and reason separated by a space (then, on a gone answer
#       with rows set aside, a space and `left` as compact JSON), the row as
#       compact JSON (`null` when none), the row's session name (`session_name`, else its
#       `name` after the `+`; empty when none), and a last line `.`.
#
#   wj_storable <row-json> [<allowed-parent>...]
#       0 when a listing row the topic match paired may become a holding's
#       kept identity: its top-level `dispatch_id` and `session_name`, which
#       niwa writes from its own session mapping outside the instance, hold
#       their shapes, and every parent field it carries (`parent_session_id`,
#       `authority.parent_session_id`, `authority.parent_dispatch_id`) is one
#       of the allowed values: the manager's own Claude session id, and for a
#       successor the session that handed over to it. A row a worker could
#       have planted inside its instance only ever reads live; it is never
#       kept. 1 otherwise.
#
#   wj_row_identity <row-json> [<workspace-root>]
#       Prints the identity a listing row gives, cleaned by identity_clean:
#       its dispatch_id, session_name, its `name` as instance_name, and the
#       root. A row carries no Claude session id.
#
#   wj_jobs_finished <holding-json>
#       Whether the holding's worker has stopped on this host: 0 when at
#       least one Claude job under ${DC_CLAUDE_HOME:-$HOME/.claude}/jobs
#       pairs with it and every one that does is finished
#       (dispatch-common.sh dc_job_finished, given the job's dc_job_row, so
#       a state file that reads done while `claude agents --json --all`
#       shows its live pid is not finished, shirabe#1594); 1 when none
#       pairs or one of them is unfinished; 2 when a read failed (a state
#       file that can't be parsed, or the agents listing, shirabe#2134). A
#       job pairs by the holding's worker, not by a grep for its topic: its
#       state file's `.name` equals the kept `session_name`, or its
#       `.sessionId` equals the kept `session_id`. A holding that keeps
#       neither (no identity, or one with only a dispatch id or an instance
#       name) falls back to the full-topic match, `<niwa slug>-<8 hex>`
#       (dc_session_matches, the slug cut at 40 characters), and two or more
#       distinct session names among those jobs read 1: a sibling whose
#       topic shares the first 40 characters may own one of them. Kept
#       values are compared as data only. Needs no open step: it reads no
#       niwa listing. Only 0 frees anything, so every doubt reads as not
#       finished.
#
#   wj_jobs_clear <holding-json>
#       Whether no Claude job on this host that pairs with the holding is
#       still running, paired as wj_jobs_finished pairs them: 0 when none
#       pairs or every one that does is finished, 1 when one is unfinished
#       or the topic fallback matched two session names, 2 when a read
#       failed. A teardown asks it: a gone worker with a job still running
#       here is not torn down.
#
#   wj_instance_named <holding-json> <directory-name>
#       0 when <directory-name> is the holding's niwa instance: equal to its
#       kept `instance_name`, or, with none kept, `<anything>+<niwa slug>-<8
#       hex>` for its topic (dc_session_matches). Compared as data only.
#
#   wj_instance_dirs <holding-json>
#       Prints each directory under the holding's root (its kept
#       workspace_root, else the manager's own) that wj_instance_named takes,
#       one per line. 0 when it printed one, 1 when none is on disk.
#
#   wj_holding_of <topic> <rows-json>
#       The holding a reader passes to wj_liveness for <topic>: {worker} and,
#       when the record row for it keeps one, its identity. <rows-json> is the
#       Holdings rows as state-holding.sh --list prints them; with none (or
#       no row for the topic) it is just {worker}. The dispatch status is left
#       out, so a row still `dispatching` is read rather than answered.
#
#   wj_claimed_of <topic> <rows-json>
#       The identities every other holding keeps, the <claimed-json>
#       wj_liveness takes.
#
#   wj_pr_refresh <holdings-json> <repos-json> <out>
#       Each holding's branch and pull request as GitHub has them now, read
#       under the step's budget: <out> gets a JSON array of {worker, branch,
#       pr, pr_state, is_draft, candidates, verdict, stale}, one per holding
#       in order. <holdings-json> is the Holdings rows; <repos-json> the
#       run's repositories (the host and the holdings' Repo values), a
#       JSON array of owner/repo. A holding with no Branch cell, or the
#       merged pair (a Verified head and a blank cell), isn't read: verdict
#       none, its stored values kept. For the others it makes one
#       `gh pr list --repo R --state open --limit 1000 --json
#       <WJ_PR_FIELDS>` per repository they name that <repos-json> holds,
#       and one `gh pr view N --repo R --json
#       state,isDraft,headRefName,mergedAt`
#       per linked pull request those lists leave out, each through
#       wj_gh_read under the per-read deadline and what is left of the
#       step's budget; a read the budget no longer covers isn't made. A list
#       is good when gh exits 0 in time and prints an array of fewer than
#       1,000 records, each in unit-prs.sh's record shape (UP_REC_JQ) with a
#       pull request URL in its repository; a full list may be cut short. A
#       view is good when it prints an object with a known state. A
#       candidate is an open pull request from the holding's branch in its
#       own repository: not cross-repository, its head owner (when given)
#       the repository's owner, and not linked by another holding. The
#       verdict: stale when a read it needs isn't good or wasn't made (the
#       stored values kept); same when the linked pull request is open, or
#       nothing is linked and nothing is a candidate; link when nothing is
#       linked and one candidate is (pr its cell); replace when the linked
#       one closed unmerged and one candidate is open (pr the candidate's);
#       merged-outside when the linked one reads MERGED; closed when it
#       closed unmerged and no candidate is open; conflict when two or more
#       candidates could be linked. pr is the cell the holding should carry
#       (`[#n](https://github.com/o/r/pull/n)`), pr_state OPEN, MERGED,
#       CLOSED or "" for none, is_draft its draft flag or null, candidates
#       {number, url, cell, head_branch, head_oid, draft}. The lists it read go
#       in <out>.lists, {"<owner>/<repo>" in lower case: its records, or null
#       for a list that isn't good}, for wj_open_prs, each record with its
#       `created` time; the views go in <out>.views, {"<owner>/<repo>#<n>" in
#       lower case: {state, is_draft, head_branch, merged_at}, or null}. Both
#       times are null when GitHub gave none, and are for pick-facts.sh's
#       drift_since, which bounds its read of the entries by them. Returns 0, or 2
#       when an argument isn't the JSON asked for or jq fails. Nothing here
#       writes the record: pick-facts.sh decides what a verdict writes.
#
#   wj_open_prs <lists> <repos-json> <out>
#       The numbers of the open pull requests of each repository in
#       <repos-json>, a JSON array of owner/repo: <out> gets
#       {"<owner>/<repo>" in lower case: [<number>, ...]}. <lists> is a
#       refresh's <out>.lists, and one that is missing or isn't an object is
#       read as {}. A repository it holds isn't listed again, a failed one
#       included. The others are listed here, one read each as wj_pr_refresh
#       makes it, under what the refresh left of the step's budget, so a
#       caller runs it last. A repository whose list isn't good, or wasn't
#       made, has no key. Returns 0, or 2 as wj_pr_refresh does.
#
#   wj_orphans <listing> <manager-ids> [<holdings-json>]
#       The manager's workers no holding names: prints a JSON array of the
#       rows of <listing> (a good listing's file, wj_listing's path) whose
#       `parent_session_id`, `authority.parent_session_id` or
#       `authority.parent_dispatch_id` equals one of <manager-ids>, a JSON
#       object {dispatch_id, session_id} holding the manager's own niwa
#       dispatch id and Claude session id (a value that fails its
#       identity_shapes shape is dropped; with neither left the answer is
#       []), and that pair with no holding in <holdings-json> (the Holdings
#       rows, each {worker} and its kept identity when it has one). A row
#       pairs with a holding when its `dispatch_id` or `authority.dispatch_id`
#       is the kept dispatch id, its `name` the kept instance name, or its
#       `session_name` the kept session name, or when its `session_name`, or
#       its `name` after the `+`, is the holding's topic slug, `-` and eight
#       lowercase hex digits. Each orphan is that row's identity as
#       wj_row_identity gives it (members that fail their shape left out), in
#       the listing's order. The parent fields are ones a worker may be able
#       to edit inside its instance, so an orphan is for display only: it
#       never changes a count, a record cell or a teardown. Kept values are
#       compared as data only. Returns 0, or 2 when an argument isn't the
#       JSON asked for.
#
# It also holds rd_idle and rd_deadline, the pure-bash deadline every read
# here and in reconcile runs under (reconcile-deps.sh sources this file).
#
# Requires: bash 3.2+, jq, mkfifo, and pkill (procps on Linux, base system on
# macOS); dispatch-common.sh, which it sources when its caller hasn't;
# unit-prs.sh, which wj_pr_refresh and wj_open_prs source for UP_REC_JQ when
# their caller hasn't; gh for those two; and state-schema.jq beside this file, which
# wj_liveness includes for identity_clean, so a test that copies this file
# copies those too.

# The directory by expansion rather than dirname(1): every dispatch-worker.sh
# run sources this file, so each process saved here is saved on every call.
case ${BASH_SOURCE[0]} in
    */*) WJ_HERE=${BASH_SOURCE[0]%/*} ;;
    *) WJ_HERE=. ;;
esac
WJ_HERE=$(cd "${WJ_HERE:-/}" && pwd)

rd_valid_secs()   { [[ $1 =~ ^[1-9][0-9]{0,3}$ ]]; }

# rd_deadline SECS CMD... -- run CMD with a deadline, in pure bash because
# macOS has no timeout(1). CMD's stdout goes to a file, not a pipe, so a
# grandchild left running can't hold the caller's $(...) open past the
# deadline; the file is printed once CMD has ended. At the deadline CMD and
# its children get TERM, and KILL a second later. Exit status is CMD's, or
# 124 when the deadline ended it. CMD's stderr passes through.
#
# A read is most of what the reconcile pass does, so this costs as few
# processes as it can (shirabe#750): the watcher waits with `read -t` on a
# FIFO nobody writes to rather than a sleep(1), the markers are made by
# redirection, and the file's name is a tag for the shell and a counter in the
# caller's private directory rather than a mktemp per call. Only `cat` and
# `rm` run on every call (`rm` alone when RD_OUT names the file CMD's output
# goes to), and pkill only when a deadline ends a command.
#
# The names are simple, so they rest on two rules. The directory is the
# caller's own, made by mktemp -d for this run (see rd_idle), so nothing
# outside the run can plant a file or a symlink at a name, and nothing left by
# an earlier run is found there. And no two calls running at once share a
# name: a counter bumped inside `$(...)` is lost when it returns, so calls
# from one shell reuse a name, which is safe only because each call removes its
# files before it returns and the next one starts. Any subshell that calls this
# while another shell can too (a background job, either side of a pipeline, a
# process substitution) must first set RD_SHELL to a tag of its own and RD_N to
# 0: reconcile-check.sh's inventory pool jobs (rc_job) do, and no other caller
# runs reads side by side. wj_listing sets its own tag and directory.
#
# A read that can't be started because rd_idle failed (no mkfifo, no
# directory) returns 125 without running CMD: a failed read, which every
# caller treats as not verified. 125 is no reader's own code, so a caller
# that gives one of CMD's codes a meaning (koto's 2, "not found") never
# mistakes this for it.
RD_SHELL=m
RD_N=0
RD_IDLE=""
RD_DIR=""
# rd_idle DIR -- open the idle FIFO on fd 7 in DIR, once, so every subshell
# inherits it, and keep DIR for rd_deadline's files. DIR is the calling
# script's own private directory, which it removes on exit. A script that
# calls rd_deadline calls this in its main shell before its first read: a
# FIFO opened first inside a `$(...)` would be opened again by every call.
rd_idle() {
    [ -n "$RD_IDLE" ] && return 0
    [ -n "${1:-}" ] && [ -d "$1" ] || return 1
    mkfifo "$1/idle" && exec 7<>"$1/idle" || return 1
    RD_DIR=$1
    RD_IDLE=1
}
rd_deadline() {
    local secs=$1 pid watcher rc out tries=0
    shift
    rd_valid_secs "$secs" || secs=8
    [ -n "$RD_IDLE" ] || return 125
    RD_N=$((RD_N + 1))
    out="$RD_DIR/read.$RD_SHELL.$RD_N"
    # A name an interrupted call left files under is passed over, by builtin
    # tests so it costs no process: a stale .done would disable the deadline,
    # a stale .late would force 124, and a stale .ready would let the TERM
    # below go out before this call's watcher is ready.
    while [ -e "$out" ] || [ -e "$out.done" ] || [ -e "$out.late" ] || [ -e "$out.ready" ]; do
        RD_N=$((RD_N + 1))
        out="$RD_DIR/read.$RD_SHELL.$RD_N"
    done
    # With RD_OUT set, CMD's stdout goes straight to that file and nothing is
    # printed, which saves the cat below; CMD itself runs with it unset.
    if [ -n "${RD_OUT:-}" ]; then
        { RD_OUT=""; "$@"; } > "$RD_OUT" &
    else
        "$@" > "$out" &
    fi
    pid=$!
    # The ready mark is the watcher's first command; the caller sends it no
    # TERM before the mark is down (see below).
    (
        : > "$out.ready"
        read -r -t "$secs" _ <&7
        # CMD ended and the caller is stopping this watcher: nothing is late.
        [ -e "$out.done" ] && exit 0
        : > "$out.late"
        pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null
        read -r -t 1 _ <&7
        pkill -KILL -P "$pid" 2>/dev/null; kill -KILL "$pid" 2>/dev/null
    ) >/dev/null 2>&1 &
    watcher=$!
    wait "$pid"
    rc=$?
    : > "$out.done"
    # No TERM goes to the watcher until it has marked itself ready. bash 5
    # runs a parent's traps in a subshell it has just forked when a signal
    # lands before the subshell has run its first command, so a TERM sent the
    # moment a quick CMD ended would run the caller's EXIT trap in the
    # watcher: reconcile-check.sh's removes the inventory's working files and
    # this directory mid-run, and the inventory then reports its working files
    # removed. dispatch-common.sh's dc_with_deadline waits the same way
    # (shirabe#987). The wait spins on builtins for the millisecond or two a
    # fork takes, then polls 0.01s apart, and gives up after about a second or
    # as soon as the watcher is gone, so it can't hold the call.
    while [ ! -e "$out.ready" ] && [ "$tries" -lt 1000 ] && kill -0 "$watcher" 2>/dev/null; do
        tries=$((tries + 1))
    done
    tries=0
    while [ ! -e "$out.ready" ] && [ "$tries" -lt 100 ] && kill -0 "$watcher" 2>/dev/null; do
        sleep 0.01
        tries=$((tries + 1))
    done
    # The watcher waits in a builtin, so there's no sleep of its own to stop:
    # killing it is enough. If the deadline fired, a pkill it started may
    # outlive it by a moment; CMD has ended by then either way.
    kill "$watcher" 2>/dev/null
    wait "$watcher" 2>/dev/null
    [ -e "$out.late" ] && rc=124
    [ -n "${RD_OUT:-}" ] || cat "$out"
    rm -f "$out" "$out.done" "$out.late" "$out.ready"
    return "$rc"
}

# ---- the step -----------------------------------------------------------------
# Kept across a second sourcing: a script that sources this file again (through
# dispatch-common.sh, say) keeps the step it opened.
WJ_DIR=${WJ_DIR:-}
WJ_START=${WJ_START:-}
WJ_OWN_ROOT=${WJ_OWN_ROOT:-}
WJ_OUTCOME=""
WJ_LISTING=""

# wj_secs <value> <default>: a budget setting, the default when unset
# or not 1 to 9999 seconds.
wj_secs() {
    if rd_valid_secs "${1:-}"; then printf '%s\n' "$1"; else printf '%s\n' "$2"; fi
}

# wj_is_open: whether wj_open has opened this step.
wj_is_open() {
    [ -n "$WJ_DIR" ] && [ -d "$WJ_DIR" ]
}

wj_open() {
    local d
    wj_is_open && return 0
    declare -F dc_workspace_root > /dev/null || . "$WJ_HERE/dispatch-common.sh" || return 2
    [ -n "${1:-}" ] && [ -d "$1" ] || return 2
    # mktemp -d makes the directory 0700 itself, on macOS and GNU alike.
    d=$(mktemp -d "$1/worker-join.XXXXXX") || return 2
    WJ_DIR=$d
    # The step's clock is bash's own SECONDS, not date(1): only differences
    # of it are read, and reading it costs no process. A caller that sources
    # this file must not reset SECONDS between wj_open and its reads.
    WJ_START=$SECONDS
    if [ $# -ge 2 ]; then
        WJ_OWN_ROOT=$2
    else
        WJ_OWN_ROOT=$(dc_workspace_root 2> /dev/null) || WJ_OWN_ROOT=""
    fi
    # The idle pipe rd_deadline waits on: any open one serves, so a caller's
    # own is kept.
    [ -n "$RD_IDLE" ] || rd_idle "$d" || return 2
}

# The cache is dropped by emptying own.outcome, a redirection rather than an
# rm: wj_listing reads an empty outcome as no answer kept, and own.json is
# rewritten by the next read or removed when that read isn't good, and never
# read unless the outcome kept is good.
wj_fresh() {
    wj_is_open || return 0
    [ ! -s "$WJ_DIR/own.outcome" ] || : > "$WJ_DIR/own.outcome"
    WJ_START=$SECONDS
}

# wj_niwa_list <root>: niwa's listing, run from the root.
wj_niwa_list() {
    cd "$1" 2> /dev/null && "${NIWA:-niwa}" list --json < /dev/null 2> /dev/null
}

wj_listing() {
    local root=${1:-} budget deadline left secs rc
    WJ_OUTCOME="" WJ_LISTING=""
    wj_is_open || { WJ_OUTCOME=listing-failed; return 0; }
    if [ -z "$root" ] || [ -z "$WJ_OWN_ROOT" ] || [ "$root" != "$WJ_OWN_ROOT" ] \
        || [ ! -d "$root" ] || [ ! -d "$root/.niwa" ]; then
        WJ_OUTCOME=workspace-unreadable
        return 0
    fi
    # The one root a step reads is the manager's own, so its answer is kept
    # under one name.
    if [ -s "$WJ_DIR/own.outcome" ]; then
        read -r WJ_OUTCOME < "$WJ_DIR/own.outcome" || :
    else
        budget=$(wj_secs "${COORD_READ_BUDGET:-}" 20)
        deadline=$(wj_secs "${COORD_READ_DEADLINE:-}" 10)
        left=$((budget - (SECONDS - WJ_START)))
        if [ "$left" -le 0 ]; then
            WJ_OUTCOME=listing-timeout
        else
            secs=$deadline
            [ "$left" -lt "$secs" ] && secs=$left
            # Its own tag and directory for rd_deadline's files, whoever
            # opened the idle pipe.
            local RD_SHELL=wj RD_N=0 RD_DIR=$WJ_DIR RD_IDLE=1
            # Read straight into own.json (RD_OUT), which only a good outcome
            # keeps: no copy through cat, no rename and no second removal on
            # the usual path.
            local RD_OUT=$WJ_DIR/own.json
            rd_deadline "$secs" wj_niwa_list "$root" 2> /dev/null
            rc=$?
            case "$rc" in
                0) if jq -e 'type == "array"' "$WJ_DIR/own.json" > /dev/null 2>&1; then
                       WJ_OUTCOME=good
                   else
                       WJ_OUTCOME=listing-invalid
                   fi ;;
                124) WJ_OUTCOME=listing-timeout ;;
                *) WJ_OUTCOME=listing-failed ;;
            esac
            [ "$WJ_OUTCOME" = good ] || rm -f "$WJ_DIR/own.json"
        fi
        printf '%s\n' "$WJ_OUTCOME" > "$WJ_DIR/own.outcome"
    fi
    if [ "$WJ_OUTCOME" = good ]; then
        WJ_LISTING=$WJ_DIR/own.json
        printf '%s\n' "$WJ_LISTING"
    fi
    return 0
}

# wj_answer <liveness> <reason>: an answer with no row, in the form
# WJ_ANSWER_FORM asks for. Both words are this file's own fixed tokens (a
# liveness word and a reason or WJ_OUTCOME), never read from a holding or a
# listing, so printf writes them with no escaping and no jq process.
wj_answer() {
    if [ "${WJ_ANSWER_FORM:-}" = lines ]; then
        printf '%s %s\nnull\n\n.\n' "$1" "$2"
    else
        printf '{"liveness":"%s","reason":"%s","row":null}\n' "$1" "$2"
    fi
}

#
# A read runs once per dispatch-worker.sh call, so it costs two jq processes
# beside the listing's own read: one that checks and reads the holding, and
# one that pairs it with the listing and prints the answer (the coordinate
# eval's hand-off case runs this path a few hundred times, on the bash 3.2
# floor). A caller that reads the holding in a jq of its own calls wj_pair,
# the second half, and saves the first.
#
# WJ_LEFT_JQ is true for a row of an instance niwa didn't finish making or
# removing: it holds no worker, whatever pairs with it. dispatch-common.sh
# dc_find_session, which may be loaded without this file, names the same two
# states.
WJ_LEFT_JQ='(.state == "half-made" or .state == "half-removed")'
WJ_ANSWER_JQ='map(select('"$WJ_LEFT_JQ"')) as $left | map(select('"$WJ_LEFT_JQ"' | not))
    | if length == 0 and ($left | length) > 0 then {liveness: "gone", reason: $left[0].state, row: null, left: $left}
    elif length == 0 then {liveness: "gone", reason: "not-listed", row: null}
    elif length == 1 and .[0].state == "being-made" then {liveness: "unknown", reason: "being-made", row: null}
    elif length == 1 then {liveness: "live", reason: "listed", row: .[0]}
    else {liveness: "unknown", reason: "ambiguous", row: null} end'
# The lines form of an answer (WJ_ANSWER_FORM=lines), applied after
# WJ_ANSWER_JQ in the same jq.
WJ_LINES_JQ='"\(.liveness) \(.reason)" + (if .left then " " + (.left | tojson) else "" end), (.row | tojson),
    (.row | .session_name // ((.name // "") | sub("^[^+]*[+]"; "")) | strings), "."'
wj_liveness() {
    local h=$1 claimed=${2:-[]} id root keyed worker status out
    # One read of the holding: its status, its cleaned identity, whether
    # that identity is keyed, its workspace root and its topic, separated by
    # \037 and ended by a `.` field so the last value keeps its own newlines.
    out=$(jq -nj -L "$WJ_HERE" --argjson h "$h" --argjson c "$claimed" 'include "state-schema";
        if ($h | type) != "object" or ($c | type) != "array" then error("not a holding") else . end
        | (($h.dispatch_status // "") == "dispatching") as $dispatching
        # A dispatching holding is answered before its identity is read.
        | (if $dispatching then {} else $h.identity // {} | identity_clean end) as $id
        | [if $dispatching then "dispatching" else "read" end,
           ($id | tojson),
           (if ($id | has("dispatch_id") or has("instance_name")) then "keyed" else "topic" end),
           ($id.workspace_root // "" | tostring),
           ($h.worker // "" | tostring), "."] | join("\u001f")' 2> /dev/null) || return 2
    IFS=$'\037' read -r -d '' status id keyed root worker _ <<< "$out" || :
    if [ "$status" = dispatching ]; then
        wj_answer unknown dispatching
        return 0
    fi
    wj_pair "$id" "$keyed" "$root" "$worker" "$claimed"
}

# wj_pair <identity> <keyed|topic> <root> <worker> <claimed>: the rest of
# wj_liveness once the holding is read, for a caller whose own jq has already
# read it (dispatch-worker.sh's find_worker): <identity> is the cleaned
# identity as compact JSON, <keyed|topic> whether it is keyed, <root> its
# workspace root (empty for the step's own), <worker> the holding's topic and
# <claimed> the identities other holdings keep, a JSON array. Same answers,
# forms and exits as wj_liveness.
wj_pair() {
    local id=$1 keyed=$2 root=$3 worker=$4 claimed=${5:-[]} slug form='.'
    [ "${WJ_ANSWER_FORM:-}" = lines ] && form=$WJ_LINES_JQ
    wj_is_open || { wj_answer unknown listing-failed; return 0; }
    [ -n "$root" ] || root=$WJ_OWN_ROOT
    wj_listing "$root" > /dev/null
    if [ "$WJ_OUTCOME" != good ]; then
        wj_answer unknown "$WJ_OUTCOME"
        return 0
    fi
    if [ "$keyed" = keyed ]; then
        jq -cr --argjson id "$id" '
            [.[] | select(type == "object")] as $rows
            | [$rows[] | select($id.dispatch_id != null and .dispatch_id == $id.dispatch_id)] as $top
            | if ($top | length) > 0 then $top
              else [$rows[] | select(($id.dispatch_id != null and ((.authority // {}) | type) == "object"
                                       and .authority.dispatch_id == $id.dispatch_id)
                                     or ($id.instance_name != null and .name == $id.instance_name))] end
            | '"$WJ_ANSWER_JQ | $form" "$WJ_LISTING" || return 2
    else
        slug=$(dc_niwa_slug "$worker")
        if [ -z "$slug" ]; then
            wj_answer gone not-listed
        else
            jq -cr -L "$WJ_HERE" --arg s "$slug" --argjson c "$claimed" 'include "state-schema";
                def named: type == "string" and startswith($s + "-")
                    and (.[($s | length) + 1:] | test("^[0-9a-f]{8}$"));
                [$c[] | identity_clean | select(has("dispatch_id") or has("instance_name"))] as $claims
                | def claimed: . as $r | any($claims[];
                      (.dispatch_id != null and ($r.dispatch_id == .dispatch_id
                          or ((($r.authority // {}) | type) == "object" and $r.authority.dispatch_id == .dispatch_id)))
                      or (.instance_name != null and $r.name == .instance_name));
                [.[] | select(type == "object")
                 | select((.session_name | named)
                          or ((.name | type) == "string" and (.name | contains("+"))
                              and (.name | sub("^[^+]*[+]"; "") | named)))
                 | select(claimed | not)]
                | '"$WJ_ANSWER_JQ | $form" "$WJ_LISTING" || return 2
        fi
    fi
}

wj_storable() {
    local row=$1
    shift
    printf '%s' "$row" | jq -e -L "$WJ_HERE" 'include "state-schema";
        ($ARGS.positional | map(select(. != ""))) as $ok
        | type == "object"
        and ({dispatch_id, session_name} | identity_clean | has("dispatch_id") and has("session_name"))
        and ([.parent_session_id,
              ((.authority // {}) | if type == "object" then .parent_session_id, .parent_dispatch_id else empty end)]
             | map(select(. != null and . != "")) | all(. as $p | any($ok[]; . == $p)))' \
        --args ${1+"$@"} > /dev/null 2>&1
}

wj_row_identity() {
    printf '%s' "$1" | jq -c -L "$WJ_HERE" --arg r "${2:-}" 'include "state-schema";
        {dispatch_id, session_name, instance_name: .name, workspace_root: $r} | identity_clean'
}

# wj_jobs_scan <holding-json>: the scan wj_jobs_finished and wj_jobs_clear
# share. Sets WJ_JOBS_SEEN to 1 when at least one job paired. Returns 0 when
# every paired job is finished (or none paired), 1 when one is unfinished or
# the topic fallback matched two session names, 2 when a read failed.
wj_jobs_scan() {
    local h=$1 home=${DC_CLAUDE_HOME:-$HOME/.claude} id sn sid topic slug f fields name job row first=""
    WJ_JOBS_SEEN=0
    id=$(printf '%s' "$h" | jq -c -L "$WJ_HERE" 'include "state-schema";
        if type == "object" then .identity // {} | identity_clean else error("not an object") end' 2> /dev/null) || return 2
    sn=$(printf '%s' "$id" | jq -r '.session_name // ""')
    sid=$(printf '%s' "$id" | jq -r '.session_id // ""')
    [ -d "$home/jobs" ] || return 0
    declare -F dc_job_finished > /dev/null || . "$WJ_HERE/dispatch-common.sh" || return 2
    if [ -n "$sn" ] || [ -n "$sid" ]; then
        # A grep for the kept values picks the few state files worth
        # parsing; jq then compares them exactly.
        while IFS= read -r f; do
            fields=$(jq -r --arg n "$sn" --arg s "$sid" \
                'if type != "object" then error("not an object")
                 elif ($n != "" and (.name // "") == $n) or ($s != "" and (.sessionId // "") == $s) then "pair"
                 else "" end' "$f" 2> /dev/null) || return 2
            [ "$fields" = pair ] || continue
            job=${f%/state.json}
            job=${job##*/}
            WJ_JOBS_SEEN=1
            row=$(dc_job_row "$job") || return 2
            dc_job_finished "$home" "$job" "$row" > /dev/null || return 1
        done < <(grep -lF ${sn:+-e "$sn"} ${sid:+-e "$sid"} -- "$home"/jobs/*/state.json 2> /dev/null)
        return 0
    fi
    topic=$(printf '%s' "$h" | jq -r '.worker // ""')
    slug=$(dc_niwa_slug "$topic")
    [ -n "$slug" ] || return 0
    while IFS= read -r f; do
        name=$(jq -r '.name // "" | strings' "$f" 2> /dev/null) || return 2
        dc_session_matches "$topic" "$name" || continue
        WJ_JOBS_SEEN=1
        # A second session name among the matches: whose job is whose is
        # unknown, so not finished.
        [ -z "$first" ] || [ "$first" = "$name" ] || return 1
        first=$name
        job=${f%/state.json}
        job=${job##*/}
        row=$(dc_job_row "$job") || return 2
        dc_job_finished "$home" "$job" "$row" > /dev/null || return 1
    done < <(grep -lF -- "$slug-" "$home"/jobs/*/state.json 2> /dev/null)
    return 0
}

wj_jobs_finished() {
    local rc
    wj_jobs_scan "$1"
    rc=$?
    [ "$rc" = 0 ] || return "$rc"
    [ "$WJ_JOBS_SEEN" = 1 ]
}

wj_jobs_clear() {
    wj_jobs_scan "$1"
}

# wj_root_of <holding-json>: the root the holding's instance sits in: its
# kept workspace_root, else the manager's own (WJ_OWN_ROOT, or
# dc_workspace_root when no step is open). Prints nothing when there is none.
wj_root_of() {
    local root
    root=$(printf '%s' "$1" | jq -r -L "$WJ_HERE" 'include "state-schema";
        (.identity // {} | identity_clean | .workspace_root) // "" | strings' 2> /dev/null) || root=""
    [ -n "$root" ] || root=$WJ_OWN_ROOT
    if [ -z "$root" ]; then
        declare -F dc_workspace_root > /dev/null || . "$WJ_HERE/dispatch-common.sh" || return 0
        root=$(dc_workspace_root 2> /dev/null) || root=""
    fi
    printf '%s\n' "$root"
}

wj_instance_named() {
    local h=$1 base=$2 iname topic slug
    case "$base" in */* | "" | . | ..) return 1 ;; esac
    iname=$(printf '%s' "$h" | jq -r -L "$WJ_HERE" 'include "state-schema";
        (.identity // {} | identity_clean | .instance_name) // "" | strings' 2> /dev/null) || return 1
    if [ -n "$iname" ]; then
        [ "$base" = "$iname" ]
        return
    fi
    case "$base" in *+*) ;; *) return 1 ;; esac
    topic=$(printf '%s' "$h" | jq -r '.worker // "" | strings' 2> /dev/null) || return 1
    declare -F dc_session_matches > /dev/null || . "$WJ_HERE/dispatch-common.sh" || return 1
    dc_session_matches "$topic" "${base#*+}"
}

wj_instance_dirs() {
    local h=$1 root d found=1
    root=$(wj_root_of "$h")
    [ -n "$root" ] && [ -d "$root" ] || return 1
    for d in "$root"/*+*; do
        [ -d "$d" ] || continue
        wj_instance_named "$h" "${d##*/}" || continue
        printf '%s\n' "$d"
        found=0
    done
    return "$found"
}

wj_holding_of() {
    printf '%s' "${2:-[]}" | jq -c --arg t "$1" '
        ([.[]? | objects | select(.worker == $t)][0] // {worker: $t})
        | {worker: $t} + (if (.identity | type) == "object" then {identity} else {} end)' 2> /dev/null \
        || jq -nc --arg t "$1" '{worker: $t}'
}

wj_claimed_of() {
    printf '%s' "${2:-[]}" | jq -c --arg t "$1" '[.[]? | objects | select(.worker != $t) | .identity | objects]' 2> /dev/null \
        || printf '[]\n'
}

wj_orphans() {
    local listing=${1:-} ids=${2:-} hs=${3:-[]} w slugs='[]'
    [ -n "$listing" ] && jq -e 'type == "array"' "$listing" > /dev/null 2>&1 || return 2
    printf '%s' "$ids" | jq -e 'type == "object"' > /dev/null 2>&1 || return 2
    printf '%s' "$hs" | jq -e 'type == "array"' > /dev/null 2>&1 || return 2
    declare -F dc_niwa_slug > /dev/null || . "$WJ_HERE/dispatch-common.sh" || return 2
    # Each holding's topic slug, made the way niwa makes it, for the topic
    # match below.
    while IFS= read -r w; do
        [ -n "$w" ] || continue
        slugs=$(printf '%s' "$slugs" | jq -c --arg s "$(dc_niwa_slug "$w")" 'if $s == "" then . else . + [$s] end') || return 2
    done < <(printf '%s' "$hs" | jq -r '.[] | objects | .worker // "" | strings')
    jq -c -L "$WJ_HERE" --argjson ids "$ids" --argjson hs "$hs" --argjson slugs "$slugs" 'include "state-schema";
        ({dispatch_id: ($ids.dispatch_id // null), session_id: ($ids.session_id // null)} | identity_clean
         | [.dispatch_id, .session_id] | map(strings)) as $own
        | [$hs[] | objects | .identity // {} | identity_clean] as $kept
        | def named($s): type == "string" and startswith($s + "-")
              and (.[($s | length) + 1:] | test("^[0-9a-f]{8}$"));
          def topic_named: . as $n | any($slugs[]; . as $s | $n | named($s));
          def parents: [.parent_session_id,
                        ((.authority // {}) | if type == "object" then .parent_session_id, .parent_dispatch_id else empty end)]
              | map(strings);
          def paired: . as $r
              | any($kept[];
                    (.dispatch_id != null and ($r.dispatch_id == .dispatch_id
                        or ((($r.authority // {}) | type) == "object" and $r.authority.dispatch_id == .dispatch_id)))
                    or (.instance_name != null and $r.name == .instance_name)
                    or (.session_name != null and $r.session_name == .session_name))
                or ($r.session_name | topic_named)
                or ((($r.name | type) == "string") and ($r.name | contains("+")) and ($r.name | sub("^[^+]*[+]"; "") | topic_named));
        if ($own | length) == 0 then []
        else [.[] | objects | select('"$WJ_LEFT_JQ"' | not) | select(parents | any(.[]; . as $p | any($own[]; . == $p))) | select(paired | not)
              | {dispatch_id, session_name, instance_name: .name} | identity_clean]
        end' "$listing" 2> /dev/null || return 2
}

# ---- the GitHub refresh -------------------------------------------------------
# The fields one open-pull-request list asks for. baseRefName is there because
# unit-prs.sh's record shape (UP_REC_JQ), which every candidate is judged by,
# requires it.
# createdAt is for the caller alone (<out>.lists): no candidate is judged by it.
WJ_PR_FIELDS=number,url,state,isDraft,baseRefName,headRefName,headRefOid,isCrossRepository,headRepositoryOwner,createdAt
WJ_PR_LIMIT=1000

# wj_gh <args...>: gh, reading nothing from stdin and saying nothing on stderr.
wj_gh() {
    gh "$@" < /dev/null 2> /dev/null
}

# wj_gh_read <out> <gh args...>: one GitHub read of the step, its answer in
# <out>, under the smaller of the per-read deadline and the budget the step
# has left. Returns gh's status, 124 when the deadline ended it, and 125
# without running anything when no step is open or no budget is left.
wj_gh_read() {
    local out=$1 budget deadline left secs
    shift
    wj_is_open || return 125
    budget=$(wj_secs "${COORD_READ_BUDGET:-}" 20)
    deadline=$(wj_secs "${COORD_READ_DEADLINE:-}" 10)
    left=$((budget - (SECONDS - WJ_START)))
    [ "$left" -gt 0 ] || return 125
    secs=$deadline
    [ "$left" -lt "$secs" ] && secs=$left
    local RD_SHELL=wjgh RD_N=0 RD_DIR=$WJ_DIR RD_IDLE=1
    rd_deadline "$secs" wj_gh "$@" > "$out" 2> /dev/null
}

# WJ_JQ_REFRESHABLE: a holding the refresh reads, one with a Branch cell that
# isn't the merged pair (a Verified head and a blank Pull request cell, which
# a confirmed merge leaves for the teardown and the refresh never touches).
WJ_JQ_REFRESHABLE='def wj_refreshable: ((.branch // "") | type == "string" and . != "")
    and (((.verified_head // "") != "" and (.pull_request // "") == "") | not);'

# wj_open_list <repo> <file>: the repository's open pull requests, read into
# <file>, printed as {key: the repository in lower case, value: its records}.
# A good list: gh exited 0 in time, printed an array short of the limit (a full
# one may be cut short), and every record holds the shape unit-prs.sh asks of
# one, with a pull request URL in its repository. The value is null for any
# other. Needs UP_REC_JQ.
wj_open_list() {
    if wj_gh_read "$2" pr list --repo "$1" --state open --limit "$WJ_PR_LIMIT" --json "$WJ_PR_FIELDS" \
        && jq -c --arg r "$1" --argjson lim "$WJ_PR_LIMIT" "$UP_REC_JQ"'
            if type != "array" or length >= $lim then error("not a whole list") else . end
            | length as $n
            | [.[] | . as $o | up_rec($r)
               | select(($o.url | type) == "string"
                        and ($o.url | ascii_downcase) == ("https://github.com/\($r | ascii_downcase)/pull/\(.number)"))
               | . + {url: $o.url, created: ($o.createdAt // null),
                      owner: ($o.headRepositoryOwner | if type == "object" then (.login // null) else null end)}]
            | if length != $n then error("a record outside the shape") else . end
            | {key: ($r | ascii_downcase), value: .}' "$2" 2> /dev/null; then
        return 0
    fi
    jq -nc --arg r "$1" '{key: ($r | ascii_downcase), value: null}'
}

wj_pr_refresh() {
    local hs=$1 repos=$2 out=$3 d r n v i=0 rc re_repo='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
    printf '%s' "$hs" | jq -e 'type == "array"' > /dev/null 2>&1 || return 2
    printf '%s' "$repos" | jq -e 'type == "array" and all(.[]; type == "string")' > /dev/null 2>&1 || return 2
    declare -p UP_REC_JQ > /dev/null 2>&1 || . "$WJ_HERE/unit-prs.sh" || return 2
    d=$(mktemp -d "${TMPDIR:-/tmp}/wj-refresh.XXXXXX") || return 2
    : > "$d/lists"
    : > "$d/views"
    # One list per repository a refreshable holding names, when the run's
    # repositories hold it; a holding whose repository is outside them gets no
    # list and reads stale.
    printf '%s' "$hs" | jq -r --argjson rs "$repos" "$WJ_JQ_REFRESHABLE"'
        [.[] | objects | select(wj_refreshable) | .repo | strings
         | select(. as $r | any($rs[]; ascii_downcase == ($r | ascii_downcase)))]
        | unique_by(ascii_downcase) | .[]' > "$d/repos" 2> /dev/null || { rm -rf "$d"; return 2; }
    while IFS= read -r r; do
        [[ $r =~ $re_repo ]] || continue
        wj_open_list "$r" "$d/list" >> "$d/lists" || { rm -rf "$d"; return 2; }
    done < "$d/repos"
    jq -s -c 'from_entries' "$d/lists" > "$d/lists.json" || { rm -rf "$d"; return 2; }
    # For wj_open_prs, and for pick-facts.sh's drift_since, which reads every
    # entry of the record without it: a copy that fails changes nothing here.
    cp "$d/lists.json" "$out.lists" || rm -f "$out.lists"
    # One view per linked pull request the lists leave out, for a holding
    # whose own repository's list is good.
    printf '%s' "$hs" | jq -r -L "$WJ_HERE" --slurpfile l "$d/lists.json" 'include "state-schema"; '"$WJ_JQ_REFRESHABLE"'
        [.[] | objects | select(wj_refreshable)
         | select($l[0][(.repo // "" | ascii_downcase)] != null)
         | (.pull_request // "" | pr_link) as $p | select($p != null)
         | select(($l[0][$p.repo | ascii_downcase] // []) | any(.[]; (.number | tostring) == $p.number) | not)
         | "\($p.repo)\t\($p.number)"] | unique_by(ascii_downcase) | .[]' > "$d/need" 2> /dev/null || { rm -rf "$d"; return 2; }
    i=0
    while IFS=$'\t' read -r r n; do
        [[ $r =~ $re_repo ]] && [[ $n =~ ^[1-9][0-9]*$ ]] || continue
        i=$((i + 1))
        wj_gh_read "$d/view.$i" pr view "$n" --repo "$r" --json state,isDraft,headRefName,mergedAt
        rc=$?
        v=null
        if [ "$rc" = 0 ]; then
            v=$(jq -c 'select(type == "object" and (.state | IN("OPEN", "MERGED", "CLOSED"))
                    and (.isDraft | type) == "boolean" and (.headRefName | type) == "string")
                    | {state, is_draft: .isDraft, head_branch: .headRefName, merged_at: (.mergedAt // null)}' "$d/view.$i" 2> /dev/null)
            [ -n "$v" ] || v=null
        fi
        jq -nc --arg k "$(printf '%s#%s' "$r" "$n" | tr '[:upper:]' '[:lower:]')" --argjson v "$v" '{key: $k, value: $v}' >> "$d/views" \
            || { rm -rf "$d"; return 2; }
    done < "$d/need"
    jq -s -c 'from_entries' "$d/views" > "$d/views.json" || { rm -rf "$d"; return 2; }
    # As the lists' copy: for the caller, which does without one that failed.
    cp "$d/views.json" "$out.views" || rm -f "$out.views"
    # The verdicts. A key missing from the lists or the views is a read not
    # made (no step, or no budget left): stale, as a failed one is.
    printf '%s' "$hs" | jq -c -L "$WJ_HERE" --slurpfile l "$d/lists.json" --slurpfile v "$d/views.json" \
        'include "state-schema"; '"$WJ_JQ_REFRESHABLE"'
        def cell($u): ($u | capture("^https://github\\.com/(?<r>[^/]+/[^/]+)/pull/(?<n>[0-9]+)$")) as $c
            | "[#\($c.n)](https://github.com/\($c.r)/pull/\($c.n))";
        def out($b; $p; $st; $dr; $c; $vd):
            {branch: $b, pr: $p, pr_state: $st, is_draft: $dr, candidates: $c, verdict: $vd, stale: ($vd == "stale")};
        [.[] | objects] as $all
        | [$all[] | . as $h
           | ($h.worker // "") as $w
           | ($h.branch // "") as $b
           | ($h.pull_request // "") as $cell
           | {worker: $w} + (
             if ($h | wj_refreshable | not) then out($b; $cell; ""; null; []; "none")
             else ($l[0][($h.repo // "" | ascii_downcase)]) as $list
             | if $list == null then out($b; $cell; ""; null; []; "stale")
               else
                 # Another holding links it: never this one'"'"'s to take.
                 ([$all[] | select((.worker // "") != $w) | (.pull_request // "" | pr_link) // empty
                   | "\(.repo | ascii_downcase)#\(.number)"]) as $others
                 | [$list[] | select(.state == "OPEN" and .cross == false and .head_branch == $b
                        and (.owner == null or (.owner | ascii_downcase) == (.repo | split("/")[0] | ascii_downcase))
                        and (("\(.repo | ascii_downcase)#\(.number)") as $k | any($others[]; . == $k) | not))
                    | {number, url, cell: cell(.url), head_branch, head_oid, draft}] as $cand
                 | ([$cell | pr_link][0]) as $p
                 | if $cell == "" then
                     if ($cand | length) == 0 then out($b; ""; ""; null; []; "same")
                     elif ($cand | length) == 1 then out($b; $cand[0].cell; "OPEN"; $cand[0].draft; $cand; "link")
                     else out($b; ""; ""; null; $cand; "conflict") end
                   elif $p == null then out($b; $cell; ""; null; $cand; "same")
                   else ([($l[0][$p.repo | ascii_downcase] // [])[] | select((.number | tostring) == $p.number)][0]) as $own
                   | if $own != null then out($b; $cell; $own.state; $own.draft; $cand; "same")
                     else ($v[0]["\($p.repo)#\($p.number)" | ascii_downcase]) as $vw
                     | if $vw == null then out($b; $cell; ""; null; $cand; "stale")
                       elif $vw.state == "OPEN" then out($b; $cell; "OPEN"; $vw.is_draft; $cand; "same")
                       elif $vw.state == "MERGED" then out($b; $cell; "MERGED"; $vw.is_draft; $cand; "merged-outside")
                       elif ($cand | length) == 1 then out($b; $cand[0].cell; "OPEN"; $cand[0].draft; $cand; "replace")
                       elif ($cand | length) == 0 then out($b; $cell; "CLOSED"; $vw.is_draft; []; "closed")
                       else out($b; $cell; "CLOSED"; $vw.is_draft; $cand; "conflict") end
                     end
                   end
               end
             end)]' > "$out" 2> /dev/null
    rc=$?
    rm -rf "$d"
    [ "$rc" = 0 ] || return 2
}

wj_open_prs() {
    local lists=$1 repos=$2 out=$3 d r rc re_repo='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
    printf '%s' "$repos" | jq -e 'type == "array" and all(.[]; type == "string")' > /dev/null 2>&1 || return 2
    declare -p UP_REC_JQ > /dev/null 2>&1 || . "$WJ_HERE/unit-prs.sh" || return 2
    d=$(mktemp -d "${TMPDIR:-/tmp}/wj-open.XXXXXX") || return 2
    : > "$d/more"
    jq -c -s 'if length == 1 and (.[0] | type) == "object" then .[0] else {} end' "$lists" > "$d/had" 2> /dev/null || echo '{}' > "$d/had"
    printf '%s' "$repos" | jq -r --slurpfile had "$d/had" \
        '[.[] | select(ascii_downcase as $r | $had[0] | has($r) | not)] | unique_by(ascii_downcase) | .[]' > "$d/repos" || { rm -rf "$d"; return 2; }
    while IFS= read -r r; do
        [[ $r =~ $re_repo ]] || continue
        wj_open_list "$r" "$d/list" >> "$d/more" || { rm -rf "$d"; return 2; }
    done < "$d/repos"
    jq -c --slurpfile more "$d/more" '. + ($more | from_entries)
        | with_entries(select((.value | type) == "array") | .value |= [.[] | select(.state == "OPEN") | .number])' "$d/had" > "$out"
    rc=$?
    rm -rf "$d"
    [ "$rc" = 0 ] || return 2
}
