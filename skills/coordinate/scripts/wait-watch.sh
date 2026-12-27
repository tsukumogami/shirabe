#!/usr/bin/env bash
# wait-watch.sh -- the manager's wait: one background command that blocks
# until something in the run needs a turn, prints one line naming it, and
# exits. The harness's exit notification is the manager's turn; the manager
# ticks the event the line names and arms the watcher again
# (docs/designs/current/DESIGN-cf1-manager-wait.md).
#
# Blocking mode loops on koto slices: one `koto request watch --session S
# --timeout-secs 60 --since <cursor>` at a time. Between slices, once the read
# interval has passed, it reads every tracked pull request on GitHub's REST
# routes (checks-read.sh): its state, its head and that head's check runs and
# statuses, three requests a pull request. The interval is five minutes for
# up to ten tracked pull requests and five more for each further ten, so a
# watcher stays within 360 requests an hour however many it tracks, but for
# one early read after each checks or checks-error line and a fourth request
# for each head that looks failed. A --read-secs under a minute can pass
# that. Only GitHub waits for the interval: a ring, a takeover, a hand-over's
# deadline and the bound are heard in the koto slice, at once.
# The watcher exits 0 on the first of:
#
#   cause=ring cursor=<c>          the run's wake file rang (a leg result, a
#                                  question raised to the run)
#   cause=checks unit=<topic> pr=<url> head=<sha> result=<passed|failed> cursor=<c>
#                                  a tracked pull request's checks reached a
#                                  final result not yet in wait/checks_seen
#   cause=checks-error unit=<topic> pr=<url> head=<sha|none> detail=<d> cursor=<c>
#                                  GitHub refused the read of a tracked pull
#                                  request's checks (below), not yet in
#                                  wait/checks_seen
#   cause=bound cursor=<c>         the bound (two hours) passed with nothing
#   cause=handover cursor=<c>      the run handed over, and its successor
#                                  hasn't taken it over by the deadline the
#                                  dispatch recorded (coord/handover_by):
#                                  handover-settle.sh settles it
#   cause=superseded cursor=<c>    koto refused the watch: another session has
#                                  taken the run over
#
# <c> is koto's wake cursor as of the last slice (the --since given, before
# any slice answered). Pass it as --since to the next arming, so a ring that
# arrived while the manager was mid-turn wakes the next watcher at once.
#
# What it tracks. The run's Holdings (state-holding.sh --list), read at the
# start, again just before each paced read of GitHub, and every five minutes
# when no such read comes. So a pull request linked mid-wait is read in the
# next paced read, or, when none was tracked, as soon as it is found: within
# about six minutes at the usual pace, a koto slice included. Holdings are
# koto's, so this costs no GitHub request. A holding is in flight while its
# Dispatch status is dispatching or dispatched. Its pull request is tracked
# when its Pull request cell links one (a merged row's cell is blank, so it
# isn't).
#
# The checks read is checks-read.sh's cr_read, which checks-facts.sh makes
# too: three REST calls per pull request (the pull request, its head's check
# runs, its head's combined status), with the repository, number and head
# held to their patterns before they go into a route. A pull request that is
# merged or closed is skipped. Its checks are final when the head has at
# least one check and every check run is completed and every status is
# success, failure or error; every page of both is read. The result is
# failed when any check run concluded failure, timed_out, cancelled,
# action_required or startup_failure or any status is failure or error, and
# passed otherwise. When a check of a GitHub Actions run looks failed, a
# fourth call lists the head's runs, and the checks of a run a later run
# replaced are left out by the board's own rule (checks-read.sh's header, A
# replaced run). The finish's signature is
#
#   <owner>/<repo>#<number> <head> <passed|failed> <latest completion time>
#
# the latest completion time being the latest completed_at (a status's
# created_at) among the head's checks, so a re-run on the same head makes a
# new signature and a new head does too. The context key wait/checks_seen
# holds one signature per line; a line whose first four words are the
# signature (any words after them, such as a given-up mark, are the writer's)
# means the finish was taken in, and the watcher doesn't exit on it. The
# watcher only reads that key; checks_facts writes it.
#
# A failed read is one of four kinds. HTTP 5xx, or no HTTP status at all
# (the network), never ends the wait: it doubles the read interval, up to
# fifteen minutes or the paced interval if that is longer, and a success sets
# it back to the paced interval. A gh call that doesn't return is cut short
# after a minute, or sooner when the bound or a hand-over's deadline comes
# first, and is such a failure (`gh-exit-124`).
#
# A used-up quota (checks-read.sh's cr_quota) never ends the wait either.
# Nothing more is read until the time GitHub's reply names, at least one
# interval and at most two hours away. When it names none, the wait is the
# interval doubled once for each refusal in a row, at most half an hour (or
# the interval, if that is longer). WAIT_WATCH_READ_MAX_SECS, the ceiling after
# a server error, doesn't shorten either wait. A good read goes back to the paced
# interval but doesn't end the row: that takes half an hour with no refusal
# after the last wait ended. Standard error says until when nothing is read
# and at what time the last good read was, one in which GitHub answered for at
# least one pull request; the refused read is no result for any pull request.
#
# The two caps are there because GitHub's quota is hourly: a time further off
# than two hours is taken for a wrong one, and half an hour is often enough to
# find a new hour's quota soon after it opens.
#
# A cut-short answer (HTTP 200, but not the whole list GitHub counts, or not
# the shape asked for: checks-read.sh's detail `shape`) is no result for that
# pull request and is said on standard error, naming it. It may stay that way
# and says nothing about the others, so they are still read, and it is no
# reason to back off: a pass that met nothing worse goes by the paced interval.
#
# Any of these three, lasting to the bound, ends the wait with cause=bound.
# The fourth, a refusal of the token, is below.
#
# What one arming leaves the next. The time of the last read, failed or not (a
# used-up quota's sets the time nothing is read before instead, never sooner
# than the pace), that of the last good one, the refusals in a row and the
# time nothing is read before are kept in wait-watch/<session>.json under this
# host's shirabe state directory (SHIRABE_STATE_DIR, else
# ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe), so a watcher armed again
# after a wake keeps to the pace and to a refusal. A read that ends the wait
# with a line leaves only the time of its good read: the next watcher's pace
# runs from the read before, so it reads at once and another pull request's
# finish isn't held back. There are two exceptions. When a newly linked pull
# request made the interval longer in that same read, the next watcher waits
# out the difference; and a checks-error line from a read that met a used-up
# quota as well leaves that refusal, which is waited out. A file that is
# missing, can't be read or names a time that can't be right is passed over,
# which costs one early read; one that can't be written is a message on
# standard error. The longer interval after a 5xx or a network failure isn't
# kept: the next watcher reads one paced interval after the failed read.
# Nothing removes the file when the run ends: it is one short line a run, and
# safe to delete.
#
# A refusal of the token (HTTP 401, 404, a 403 that is no used-up quota, any
# other 4xx) won't clear by waiting, so it is never silent: the watcher exits
# with cause=checks-error, whose detail is `gh-exit-<n>[,http-<code>]` and
# nothing more of gh's stderr, and whose head is the pull request's head when
# that read answered (`none` when the pull request read was the one refused).
# Its signature is
#
#   <owner>/<repo>#<number> <head|none> error refused
#
# and once checks_facts has written it to wait/checks_seen the watcher skips
# that pull request at that head without backing off; a new head is a new
# signature. A finish on another pull request in the same read comes first,
# so one refused pull request doesn't hold back another's finish. gh's stderr
# is reduced to its exit status and HTTP status on the watcher's stderr too.
#
# Every field of the line is checked against its pattern before it is
# printed (cause from the list above, unit a dispatch topic, pr a GitHub pull
# request URL, head 40 hex (or `none` on checks-error), result passed or
# failed, detail the shape above, cursor koto's cursor alphabet); a field
# that fails is exit 3, never a line.
#
# --check prints whether the run's wait is armed, from this host's processes:
#
#   armed=yes pid=<pid>            one watcher on the run
#   armed=no                       none; the next line is `arm: <command>`, the
#                                  arming command (add --since <cursor> from
#                                  the last wake line when there was one),
#                                  carrying --read-secs when --check was given
#                                  a pace, by the flag or the variable
#   armed=extra pids=<p1>,<p2>...  more than one, oldest first; the next line
#                                  is `stop: <command>`, the --stop-extra call
#   armed=not-needed               no holding in flight, and no hand-over
#                                  waiting on its successor
#
# and, while a hand-over waits on its successor, `handover=waiting
# left=<seconds>`, or past its deadline `handover=expired` and
# `settle: <command>`, the handover-settle.sh call. The deadline is in the
# run's context, so it stands when a restart has killed the watcher: the next
# --check arms a watcher for the time left, or says the hand-over expired.
#
# Then, for each holding in flight, what the watcher can't tell the
# coordinator about it (shirabe#3452), from the record and the run's log:
#
#   untracked=<worker> why=<word>  a pull request of its that may be open is
#                                  not watched, so its checks don't wake the
#                                  run. A holding that links one gets a line
#                                  only for others its worker named:
#     also-named pr=<url>          the worker named this one too, and nothing
#                                  says it's settled or another's (below); one
#                                  line each, for at most three
#     also-named-more count=<n>    and this many more
#                                  A holding that links none gets the first
#                                  of these that holds, though names can
#                                  follow `bad-link`:
#     bad-link                     its Pull request cell isn't a link
#     unreadable                   the log couldn't be read
#     named pr=<url>               its worker named this one; at most three,
#     named-more count=<n>         and the rest counted, as above
#     coordinator                  a coordinate run: a pull request its
#                                  progress names is one of its workers', and
#                                  on a request leg no message links its own,
#                                  which comes with the leg's result
#     taken-over by=<worker>       another holding of its unit, in flight
#                                  too, links one, so the watcher tracks it
#     no-pull-request              none of these
#                                  One whose pull request merged and whose
#                                  worker named no other gets no line, only a
#                                  place in the count below.
#   refused=<worker> why=<reason>  report_facts refused the pull request this
#                                  worker's holding links or its message named,
#                                  and no answer since has accepted one
#   untracked-merged count=<n>     this many holdings, when there are any,
#                                  whose pull request merged, waiting for their
#                                  teardown or their next one
#   log=unreadable                 the log couldn't be read, so no refusal and
#                                  no named pull request is known
#
# A name is a pull request's URL or `owner/repo#n`, in the `report` text or the
# `pull_request` field of any `report`, `progress` or `misbehavior` tick for
# the worker in this run. That form names issues too, and a bare `#n` has no
# repository and never counts. No later message and no answer takes a name
# away, whatever their order. A name is left out only when:
#
#   - a holding links it;
#   - the last good list of its repository's open pull requests was read after
#     the message that first gave the name, and doesn't hold it: it merged, it
#     closed, or it's an issue. pick-facts.sh keeps those lists, with where the
#     log stood when it read them, in the context key coord/open_prs.json, so a
#     name shows at least until the run's next visit to `pick`;
#   - the coordinator said it isn't this worker's (state-holding.sh --not-its,
#     the context key coord/not_its.json);
#   - its repository is neither the host's nor a holding's.
#
# A key, or one entry of it, that is missing, can't be read or has another
# shape than its writer gives it leaves nothing out: a list with a number not
# written as a whole one, say, or a repository that is there twice, in one
# letter case or two.
#
# Names the list holds as open come first. Of more than three, those named last
# come next, the newest first: in the later message, and within one message
# further on in its text, with the `pull_request` field after the text. Up to
# three are all shown, so there the highest number is next. A name is only
# that: GitHub can't say whose the pull request is, so the coordinator reads
# the message and passes it as `pull_request` if it is that worker's own.
#
# A watcher is a process owned by the current user whose command runs a file
# named wait-watch.sh (directly, or as the script of bash or sh) in blocking
# mode with `--session S` or `--session=S`, S exactly; a watcher's own
# subshells (same command line, parent a watcher) count once. --check reads
# nothing on GitHub and writes nothing.
#
# --stop-extra stops every watcher on the run but the newest. Immediately
# before signalling each pid it re-reads that pid's owner and command line
# and signals it only if it is still a watcher on this run, so a reused pid
# isn't signalled. It prints `stopped=<pids> kept=<pid>` (comma-separated,
# either may be empty) and `skipped=<pids>` when a re-read didn't match.
#
# Usage:
#   wait-watch.sh --session S [--since CURSOR] [--read-secs N] [--bound-secs N]
#   wait-watch.sh --check --session S [--read-secs N]
#   wait-watch.sh --stop-extra --session S
#
# --read-secs sets the pace: the GitHub read interval, a whole number of
# seconds. Without it WAIT_WATCH_READ_SECS in the environment does, and without
# either it is 300. It is 300 too, said on standard error, when the one that
# counts isn't such a number. Nothing remembers it, so each arming needs it;
# --check given the same pace prints it on the `arm:` line, as the flag, so
# that the line still starts with the script a permission list names.
#
# --bound-secs exists for tests and defaults to 7200. So do these, each a
# whole number of seconds: WAIT_WATCH_SLICE_SECS (a koto slice, 60),
# WAIT_WATCH_READ_MAX_SECS (the read interval's ceiling after server errors,
# 900), WAIT_WATCH_REREAD_SECS (the Holdings re-read when no paced read comes,
# 300), WAIT_WATCH_CALL_SECS (the longest one gh call may take, 60).
#
# Exit codes: 0 a line was printed; 2 a koto or record read failed, or koto
# refused the watch for a reason other than a takeover; 3 a field failed its
# pattern, or koto's answer couldn't be read; 64 usage.
#
# Reads: state-holding.sh --list; koto request watch; koto context exists and
# get (wait/checks_seen, coord/handover_by, coord/open_prs.json,
# coord/not_its.json); the run's log (coord-log.sh); gh api GET (checks-read.sh); ps.
# Writes only the file above, in blocking mode; --stop-extra's signals are its
# only other effect.
set -uo pipefail

PROG=wait-watch
HERE=$(cd "$(dirname "$0")" && pwd)
SELF="$HERE/wait-watch.sh"
SESSION= SINCE= BOUND=7200 PACE_SET=${WAIT_WATCH_READ_SECS:-} MODE=watch

usage() { sed -n '/^# Usage:/,/^# --read-secs/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --since) [ $# -ge 2 ] || usage; SINCE=$2; shift 2 ;;
        --bound-secs) [ $# -ge 2 ] || usage; BOUND=$2; shift 2 ;;
        --read-secs) [ $# -ge 2 ] && [[ $2 != --* ]] || usage; PACE_SET=${2:-"''"}; shift 2 ;;
        --check) MODE=check; shift ;;
        --stop-extra) MODE=stop; shift ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage
[[ $BOUND =~ ^[1-9][0-9]*$ ]] || usage
RE_CURSOR='^[A-Za-z0-9:._/+=-]*$'
[[ $SINCE =~ $RE_CURSOR ]] || usage
. "$HERE/state-common.sh"
. "$HERE/checks-read.sh"
. "$HERE/dispatch-common.sh"

# secs <value> <default>: a positive whole number of seconds, or the default.
secs() { if [[ ${1:-} =~ ^[1-9][0-9]*$ ]]; then echo "$1"; else echo "$2"; fi; }
SLICE=$(secs "${WAIT_WATCH_SLICE_SECS:-}" 60)
READ_BASE=$(secs "$PACE_SET" 300)
[ -z "$PACE_SET" ] || [ "$PACE_SET" = "$READ_BASE" ] \
    || echo "$PROG: the pace $(printf '%s' "$PACE_SET" | lib_scrub) isn't a whole number of seconds; reading every $READ_BASE seconds" >&2
READ_MAX=$(secs "${WAIT_WATCH_READ_MAX_SECS:-}" 900)

# paced: the read interval for the pull requests tracked now ($T/tracked,
# rewritten by each Holdings re-read). The budget is the design's: at most
# 360 GitHub requests an hour from one watcher (DESIGN-cf1-manager-wait.md,
# Decision Drivers). A read costs three requests a pull request, the routes
# cr_read in checks-read.sh calls for every head; change PR_REQUESTS if that
# changes. The fourth, for a finished head that lists a red GitHub Actions
# check, replaced or not, isn't counted: it is one request a read, 12 an hour
# at the base, for each such pull request while its head lists one, most heads
# list none, and a used-up quota pauses the reads.
# At the five-minute base, 360 an hour is thirty requests a read, ten pull
# requests, so the interval is READ_BASE * ceil(n / PRS_PER_READ), and
# READ_BASE for ten or fewer (which also keeps n=0 from giving 0). Above 30
# tracked pull requests the pace passes READ_MAX, and the pace wins. A base
# under a minute keeps two pull requests a read, so it does pass the budget:
# whoever sets one asked for that.
PR_REQUESTS=3
PRS_PER_READ=$((360 * READ_BASE / 3600 / PR_REQUESTS))
[ "$PRS_PER_READ" -ge 2 ] || PRS_PER_READ=2
paced() {
    local n
    n=$(grep -c . "$T/tracked" 2> /dev/null) || n=0
    [ "$n" -gt "$PRS_PER_READ" ] || { echo "$READ_BASE"; return; }
    echo $((READ_BASE * ((n + PRS_PER_READ - 1) / PRS_PER_READ)))
}
REREAD=$(secs "${WAIT_WATCH_REREAD_SECS:-}" 300)
CALL_MAX=$(secs "${WAIT_WATCH_CALL_SECS:-}" 60)

T=$(mktemp -d "${TMPDIR:-/tmp}/wait-watch.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

# ---- processes ---------------------------------------------------------------

# watcher_match <session> <uid>: an awk filter over `pid ppid uid etime args`
# lines, printing `<elapsed-secs> <pid> <ppid>` for each watcher on <session>
# owned by <uid>.
watcher_match() {
    awk -v run="$1" -v me="$2" '
        function esecs(e,   d, n, p, s) {
            d = 0; if (index(e, "-")) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
            n = split(e, p, ":"); s = 0
            for (k = 1; k <= n; k++) s = s * 60 + p[k]
            return d * 86400 + s
        }
        { n = split($0, a, /[ \t]+/); i = (a[1] == "") ? 2 : 1
          pid = a[i]; ppid = a[i + 1]; uid = a[i + 2]; et = a[i + 3]; c = i + 4
          if (uid != me) next
          b = a[c]; sub(/.*\//, "", b)
          if (b == "bash" || b == "sh") { c++; b = a[c]; sub(/.*\//, "", b) }
          if (b != "wait-watch.sh") next
          hit = 0
          for (j = c + 1; j <= n; j++) {
              if (a[j] == "--check" || a[j] == "--stop-extra") next
              if ((a[j] == "--session" && a[j + 1] == run) || a[j] == "--session=" run) hit = 1
          }
          if (hit) print esecs(et), pid, ppid }'
}

# watcher_pids <session>: this user's watchers on the run, one pid per line,
# oldest first. A watcher's own subshell (its parent a watcher) is left out.
watcher_pids() {
    ps -A -o pid= -o ppid= -o uid= -o etime= -o args= 2> /dev/null \
        | watcher_match "$1" "$(id -u)" > "$T/procs" || true
    awk 'NR == FNR { w[$2] = 1; next } !($3 in w)' "$T/procs" "$T/procs" \
        | sort -k1,1nr -k2,2n | awk '{ print $2 }'
}

# still_watcher <pid> <session>: does <pid> still belong to this user and run
# a watcher on the run? Re-read from ps immediately before a signal.
still_watcher() {
    local line
    line=$(ps -p "$1" -o pid= -o ppid= -o uid= -o etime= -o args= 2> /dev/null) || return 1
    [ -n "$line" ] || return 1
    [ -n "$(printf '%s\n' "$line" | watcher_match "$2" "$(id -u)")" ]
}

# ---- the record --------------------------------------------------------------

# read_holdings: $T/holdings.json, the run's Holdings rows; IN_FLIGHT, how
# many are dispatching or dispatched; $T/tracked, one `topic<TAB>repo<TAB>n`
# line per in-flight row whose Pull request cell links a pull request.
# Exits 2 when the record can't be read.
read_holdings() {
    local i n row w
    bash "$HERE/state-holding.sh" --session "$SESSION" --list > "$T/holdings.json" 2> "$T/h.err" \
        || lib_die2 "state-holding.sh --list failed: $(lib_scrub < "$T/h.err")"
    jq -c '[.[] | select((.dispatch_status // "") | IN("dispatching", "dispatched"))]' "$T/holdings.json" > "$T/live.json" \
        || lib_die2 "the Holdings rows are not JSON"
    IN_FLIGHT=$(jq length "$T/live.json")
    : > "$T/tracked"
    n=$IN_FLIGHT i=0
    while [ "$i" -lt "$n" ]; do
        row=$(jq -c --argjson i "$i" '.[$i]' "$T/live.json")
        i=$((i + 1))
        w=$(printf '%s' "$row" | jq -r '.worker // ""')
        [[ $w =~ $RE_TOPIC ]] || continue
        lib_pr_link "$(printf '%s' "$row" | jq -r '.pull_request // ""')" || continue
        printf '%s\t%s\t%s\n' "$w" "$LINK_REPO" "$LINK_NUM" >> "$T/tracked"
    done
}

# read_handover: HANDOVER_BY, the epoch second the run's hand-over waits
# until, empty when no hand-over waits. Exits 2 when it can't be read.
read_handover() {
    HANDOVER_BY=$(KOTO=${KOTO_BIN:-koto}; dc_handover_by "$SESSION") || lib_die2 "cannot read coord/handover_by"
}

# ---- output ------------------------------------------------------------------

# emit <cause> [unit pr head result|detail]: check every field, print the
# line, exit 0.
emit() {
    local cause=$1 line
    case "$cause" in ring|bound|handover|superseded|checks|checks-error) ;; *) echo "$PROG: cause $cause is not one of ring, checks, checks-error, bound, handover, superseded" >&2; exit 3 ;; esac
    [[ $CURSOR =~ $RE_CURSOR ]] || { echo "$PROG: the cursor fails its pattern" >&2; exit 3; }
    if [ "$cause" = checks ] || [ "$cause" = checks-error ]; then
        [[ $2 =~ $RE_TOPIC ]] || { echo "$PROG: the unit fails its pattern" >&2; exit 3; }
        [[ $3 =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$ ]] || { echo "$PROG: the pull request fails its pattern" >&2; exit 3; }
    fi
    if [ "$cause" = checks ]; then
        [[ $4 =~ $RE_SHA ]] || { echo "$PROG: the head fails its pattern" >&2; exit 3; }
        case "$5" in passed|failed) ;; *) echo "$PROG: the result fails its pattern" >&2; exit 3 ;; esac
        line="cause=checks unit=$2 pr=$3 head=$4 result=$5 cursor=$CURSOR"
    elif [ "$cause" = checks-error ]; then
        [[ $4 =~ $RE_SHA ]] || [ "$4" = none ] || { echo "$PROG: the head fails its pattern" >&2; exit 3; }
        [[ $5 =~ $RE_CHECKS_DETAIL ]] || { echo "$PROG: the detail fails its pattern" >&2; exit 3; }
        line="cause=checks-error unit=$2 pr=$3 head=$4 detail=$5 cursor=$CURSOR"
    else
        line="cause=$cause cursor=$CURSOR"
    fi
    printf '%s\n' "$line"
    exit 0
}

# ---- --check and --stop-extra ------------------------------------------------

# untracked_print <bad>: the untracked= and refused= lines, from holdings.json,
# live.json, the wait messages and REPORT captures in $T/said and $T/answers,
# and the context keys in $T/open and $T/aside; <bad> 1 when the log couldn't
# be read. $T/host is the run's host repository. The header says which names
# are left out.
untracked_print() {
    jq -nr -L "$HERE" --argjson bad "$1" --rawfile host "$T/host" --slurpfile all "$T/holdings.json" \
        --slurpfile live "$T/live.json" --slurpfile said "$T/said" --slurpfile answers "$T/answers" \
        --rawfile open "$T/open" --rawfile aside "$T/aside" 'include "state-schema";
        def lc: ascii_downcase;
        def json: try fromjson catch null;
        def linked: [(.pull_request // "") | pr_link] | first;
        def coordinator: (.entry_point // "") | ltrimstr("/shirabe:") == "coordinate";
        # The pair a confirmed merge leaves (lib_row_merged).
        def merged: (.verified_head // "") != "" and (.pull_request // "") == "";
        # A pull request as one string, its repository in lower case.
        def key($repo; $n): "\($repo | lc)#\($n)";
        # The names in a text: a pull request URL, or owner/repo#n. An owner
        # starts at a letter or digit, so an emphasis mark or a dot before it
        # is no part of it; the host is read in any letter case. A word can
        # run into the owner through `--` or `_`, which an owner can hold too:
        # both readings count. No name spans white space, so each word is
        # searched alone, and only one with a slash: over a long word the
        # search takes time by the square of its length. They come in the order
        # of the text.
        def names: (. // "" | tostring)
            | split("\n")[] | split("\t")[] | split(" ")[] | select(contains("/"))
            | [match("(?<![A-Za-z0-9-])(?i:(?:www\\.)?github\\.com)/([A-Za-z0-9][A-Za-z0-9_-]*/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)(?![0-9])",
                   "([A-Za-z0-9][A-Za-z0-9_-]*/[A-Za-z0-9_.-]+)#([1-9][0-9]*)(?![0-9])",
                   "(?:(?<=--)|(?<=_))([A-Za-z0-9]+(?:-[A-Za-z0-9]+)*/[A-Za-z0-9_.-]+)#([1-9][0-9]*)(?![0-9])"; "g")]
            | sort_by(.offset)[] | {repo: (.captures[0].string | lc), number: .captures[1].string};
        $all[0] as $rows
        # The run repositories, {lower case: as the record writes it}.
        | ([($rows[] | .repo // ""), ($host | rtrimstr("\n"))] | map(select(. != "") | {key: lc, value: .}) | from_entries) as $scope
        | ([$rows[] | linked | values | key(.repo; .number)]) as $held
        # An entry counts when the text gives its repository once and in the
        # shape pick writes. The text is asked, since a parsed list no longer
        # shows a key that was there twice, nor in every jq a 20.0. pick
        # escapes nothing, so text with a backslash is not its own.
        | ([$open | match("\"([^\"]+)\"\\s*:"; "g").captures[0].string | lc]) as $keys
        | ([$open | match("\"([^\"]+)\"\\s*:\\s*\\{\\s*\"at\"\\s*:\\s*[0-9]+\\s*,\\s*\"open\"\\s*:\\s*\\[\\s*(?:[1-9][0-9]*\\s*(?:,\\s*[1-9][0-9]*\\s*)*)?\\]\\s*\\}"; "g").captures[0].string | lc]) as $good
        | ($open | json | if type == "object" and ($open | contains("\\") | not) then with_entries(.key |= lc
              | select(.key as $k | ([$keys[] | select(. == $k)] | length == 1) and ($k | IN($good[])))
              | .value.open |= map(tostring)) else {} end) as $lists
        | ($aside | json | if type == "array" then map(select(type == "object" and (.worker | type) == "string"
              and (.repo | type) == "string" and (.number | type) == "number") | "\(.worker) \(key(.repo; .number))") else [] end) as $aside
        | ($live[0] | map({key: (.worker // ""), value: .}) | from_entries) as $by
        # {worker: {key: the name, with the seq of the first message giving it
        # and, as [seq, place in the message], where it was named last}}.
        | (reduce ($said[] | (.fields.unit // "" | tostring) as $w | $by[$w] as $r | select($r != null)
                # From a coordinate run only a report on the message path can link.
                | select(($r | coordinator | not) or (.fields.event == "report" and $r.return_path == "message"))
                | .seq as $seq | [.fields | .report, .pull_request | names] | to_entries[]
                | .value + {worker: $w, seq: $seq, last: [$seq, .key]}) as $n ({};
            .[$n.worker][key($n.repo; $n.number)] |= if . == null then $n
                else {seq: ([.seq, $n.seq] | min), last: ([.last, $n.last] | max)} as $both | . + $both end)) as $named
        # An answer that carries a number accepted a pull request: the refusal is over.
        | (reduce ($answers | sort_by(.seq)[] | .value // "" | tostring | split(" ")) as $a ({};
            if $a[0] == "refused" and ($a[2] // "" | test("^[a-z][a-z-]*$")) then .[$a[1]] = $a[2]
            elif ($a[0] | IN("holding", "progress")) and ($a[1] // "" | test("^[1-9][0-9]*$")) and $a[2] != null then del(.[$a[2]])
            else . end)) as $refused
        | [$live[0][] | . as $r | (.worker // "") as $w | linked as $l
        | ([$named[$w] // {} | to_entries[] | .key as $k | .value | select($scope[.repo] != null)
            | select(($k | IN($held[]) | not) and ("\($w) \($k)" | IN($aside[]) | not))
            | . as $n | $lists[.repo] as $list | ($list != null and ($n.number | IN($list.open[]))) as $is_open
            | select($is_open or $list == null or $list.at < $n.seq)
            | {unlisted: ($is_open | not), last, order: -(.number | tonumber), url: "https://github.com/\($scope[.repo])/pull/\(.number)", repo}]
        # Numbers of two repositories say nothing about which name is newer.
        | if length > 3 then sort_by(.unlisted, (.last | map(-.))) else sort_by(.unlisted, .order, .repo) end) as $n
        | [($n[:3][] | "named pr=\(.url)"), ($n[3:] | select(. != []) | "named-more count=\(length)")] as $names
        | (if $l != null then $names[] | "also-" + .
           elif (.pull_request // "") != "" then "bad-link", $names[]
           elif $bad == 1 then "unreadable"
           elif $names != [] then $names[]
           elif merged then "merged"
           elif coordinator then "coordinator"
           else ([$live[0][] | select(.worker != $w and .unit == $r.unit and ($r.unit // "") != "" and linked != null) | .worker] | last) as $o
             | if $o == null then "no-pull-request" else "taken-over by=\($o)" end
           end | "untracked=\($w) why=\(.)"),
          # These two are only ever an answer to a holding with no link.
          ($refused[$w] | select(. != null and ($l == null or (IN("bad-report-pr", "pr-held") | not))) | "refused=\($w) why=\(.)")]
        | def is_merged: startswith("untracked=") and endswith(" why=merged");
          (.[] | select(is_merged | not)), (map(select(is_merged)) | select(. != []) | "untracked-merged count=\(length)")
        ' > "$T/untracked"
}

# untracked_lines: what --check says after its other lines. A log that can't be
# read is said and changes no exit code: the lines above it still stand.
untracked_lines() {
    local bad=0
    [ "$IN_FLIGHT" -gt 0 ] || return 0
    bash "$HERE/coord-log.sh" evidence --all --session "$SESSION" --state wait --where 'event=report|progress|misbehavior' > "$T/said" 2> /dev/null
    case $? in 0|1) ;; *) bad=1 ;; esac
    bash "$HERE/coord-log.sh" captures --session "$SESSION" --name REPORT > "$T/answers" 2> /dev/null
    case $? in 0|1) ;; *) bad=1 ;; esac
    bash "$HERE/coord-log.sh" vars --session "$SESSION" 2> /dev/null | jq -r '.HOST_REPO // ""' > "$T/host" 2> /dev/null || bad=1
    # A key that isn't there yet, or can't be read, leaves no name out.
    "${KOTO_BIN:-koto}" context get "$SESSION" coord/open_prs.json < /dev/null > "$T/open" 2> /dev/null || : > "$T/open"
    "${KOTO_BIN:-koto}" context get "$SESSION" coord/not_its.json < /dev/null > "$T/aside" 2> /dev/null || : > "$T/aside"
    if [ "$bad" = 1 ] || ! untracked_print 0 2> /dev/null; then
        bad=1
        : > "$T/said"; : > "$T/answers"; : > "$T/host"
        untracked_print 1 || echo "$PROG: the holdings could not be read for their untracked= lines" >&2
    fi
    cat "$T/untracked"
    [ "$bad" = 0 ] || echo "log=unreadable"
}

if [ "$MODE" = check ]; then
    read_holdings
    read_handover
    LEFT=
    [ -z "$HANDOVER_BY" ] || LEFT=$((HANDOVER_BY - $(date +%s)))
    # handover_lines: what --check adds while a hand-over waits.
    handover_lines() {
        [ -n "$LEFT" ] || return 0
        if [ "$LEFT" -gt 0 ]; then echo "handover=waiting left=$LEFT"; return; fi
        echo "handover=expired"
        echo "settle: bash $HERE/handover-settle.sh --session $SESSION"
    }
    if [ "$IN_FLIGHT" -eq 0 ] && { [ -z "$LEFT" ] || [ "$LEFT" -le 0 ]; }; then echo "armed=not-needed"; handover_lines; exit 0; fi
    PIDS=$(watcher_pids "$SESSION")
    COUNT=$(printf '%s' "$PIDS" | grep -c . || true)
    case "$COUNT" in
        0) echo "armed=no"; echo "arm: bash $SELF --session $SESSION${PACE_SET:+ --read-secs $READ_BASE}" ;;
        1) echo "armed=yes pid=$PIDS" ;;
        *) echo "armed=extra pids=$(printf '%s\n' "$PIDS" | tr '\n' ',' | sed 's/,$//')"
           echo "stop: bash $SELF --stop-extra --session $SESSION" ;;
    esac
    handover_lines
    untracked_lines
    exit 0
fi

if [ "$MODE" = stop ]; then
    PIDS=$(watcher_pids "$SESSION")
    KEPT=$(printf '%s\n' "$PIDS" | sed -n '$p')
    STOPPED= SKIPPED=
    for P in $PIDS; do
        [ "$P" = "$KEPT" ] && continue
        if still_watcher "$P" "$SESSION" && kill "$P" 2> /dev/null; then
            STOPPED="$STOPPED${STOPPED:+,}$P"
        else
            SKIPPED="$SKIPPED${SKIPPED:+,}$P"
        fi
    done
    echo "stopped=$STOPPED kept=$KEPT"
    [ -z "$SKIPPED" ] || echo "skipped=$SKIPPED"
    exit 0
fi

# ---- blocking mode -----------------------------------------------------------

KOTO=${KOTO_BIN:-koto}
CURSOR=$SINCE

# slice <timeout>: one koto watch. Sets WOKE (true/false) and CURSOR; emits
# superseded; exits 2 on any other refusal and 3 on an answer it can't read.
slice() {
    local out rc w c
    if [ -n "$CURSOR" ]; then
        out=$("$KOTO" request watch --session "$SESSION" --timeout-secs "$1" --since "$CURSOR" < /dev/null 2> "$T/k.err")
    else
        out=$("$KOTO" request watch --session "$SESSION" --timeout-secs "$1" < /dev/null 2> "$T/k.err")
    fi
    rc=$?
    if [ $rc -ne 0 ]; then
        printf '%s\n' "$out" > "$T/k.out"
        if grep -q 'session_superseded' "$T/k.out" "$T/k.err"; then emit superseded; fi
        echo "$PROG: koto request watch failed (exit $rc): $(cat "$T/k.out" "$T/k.err" | lib_scrub)" >&2
        exit 2
    fi
    w=$(printf '%s' "$out" | jq -r '.woke | if type == "boolean" then tostring else "" end' 2> /dev/null)
    c=$(printf '%s' "$out" | jq -r '.cursor | strings' 2> /dev/null)
    case "$w" in true|false) ;; *) echo "$PROG: koto's watch answer has no woke" >&2; exit 3 ;; esac
    [ -n "$c" ] && [[ $c =~ $RE_CURSOR ]] || { echo "$PROG: koto's watch answer has no usable cursor" >&2; exit 3; }
    WOKE=$w CURSOR=$c
}

# bounded <command>: run it for at most CALL_MAX seconds, and never past the
# bound or a hand-over's deadline; 124 when it was cut short, or there was no
# time left to start it. checks-read.sh runs gh through it. A TERM meanwhile
# (--stop-extra's) takes the call and its timer along: the timer is a subshell
# with this script's command line, which --check would take for a watcher.
bounded() {
    local left=$((DEADLINE - SECONDS)) h rc
    [ "$left" -le "$CALL_MAX" ] || left=$CALL_MAX
    if [ -n "$HANDOVER_BY" ]; then
        h=$((HANDOVER_BY - $(date +%s)))
        [ "$h" -ge "$left" ] || left=$h
    fi
    [ "$left" -gt 0 ] || return 124
    trap 'kill $(jobs -p) 2> /dev/null; exit 143' TERM
    TMPDIR=$T dc_with_deadline "$left" "$@"; rc=$?
    trap - TERM
    return "$rc"
}
CR_BOUND=bounded

# seen <signature>: is it in wait/checks_seen? Exits 2 on a failed read.
seen() {
    local rc
    if [ ! -e "$T/seen.read" ]; then
        : > "$T/seen"
        "$KOTO" context exists "$SESSION" wait/checks_seen < /dev/null > /dev/null 2>&1; rc=$?
        case $rc in
            0) "$KOTO" context get "$SESSION" wait/checks_seen < /dev/null > "$T/seen" 2> "$T/s.err" \
                   || lib_die2 "cannot read wait/checks_seen: $(lib_scrub < "$T/s.err")" ;;
            1) ;;
            *) lib_die2 "cannot read wait/checks_seen (koto exit $rc)" ;;
        esac
        : > "$T/seen.read"
    fi
    awk -v s="$1" '{ $1 = $1; split($0, f, " "); if (f[1] " " f[2] " " f[3] " " f[4] == s) { found = 1; exit } } END { exit !found }' "$T/seen"
}

# ---- the pace across armings ---------------------------------------------------

STATE_DIR="${SHIRABE_STATE_DIR:-${XDG_STATE_HOME:-${HOME:-}/.local/state}/shirabe}/wait-watch"
REFUSAL_WAIT_MAX=1800  # the longest wait after a refusal that names no time
NAMED_WAIT_MAX=7200    # the longest one that names a time is believed for
READ_AT=0 GOOD_AT=0 REFUSALS=0 UNTIL=0

# recall: what an earlier watcher on the run kept, into READ_AT (the last read,
# which the pace goes by), GOOD_AT (the last good one; 0 for none), REFUSALS
# and UNTIL. A time that can't be right is 0.
recall() {
    local now
    [ -f "$STATE_DIR/$SESSION.json" ] || return 0
    now=$(date +%s)
    read -r READ_AT GOOD_AT REFUSALS UNTIL < <(jq -r --argjson now "$now" --argjson max "$NAMED_WAIT_MAX" '
        def n: if type == "number" and . >= 0 then floor else 0 end;
        def past: n | if . > $now then 0 else . end;
        [(.read_at | past), (.good_at | past), ([(.refusals | n), 99] | min),
         (.until | n | if . > $now + $max then 0 else . end)] | map(tostring) | join(" ")' \
        "$STATE_DIR/$SESSION.json" 2> /dev/null)
    [[ "$READ_AT $GOOD_AT $REFUSALS $UNTIL" =~ ^[0-9]+\ [0-9]+\ [0-9]+\ [0-9]+$ ]] \
        || READ_AT=0 GOOD_AT=0 REFUSALS=0 UNTIL=0
}

# keep: leave them for the next watcher. The file is replaced whole, so a
# watcher reading it never sees half of one.
keep() {
    local f="$STATE_DIR/$SESSION.json"
    { mkdir -p "$STATE_DIR" \
        && printf '{"read_at": %s, "good_at": %s, "refusals": %s, "until": %s}\n' \
            "$READ_AT" "$GOOD_AT" "$REFUSALS" "$UNTIL" > "$f.$$" \
        && mv "$f.$$" "$f"; } 2> /dev/null \
        || echo "$PROG: could not keep the time of this read in $STATE_DIR; the next watcher may read early" >&2
}

# refused: a used-up quota. Counts it and sets UNTIL.
refused() {
    local now wait i=0
    now=$(date +%s)
    [ "$((now - UNTIL))" -le "$REFUSAL_WAIT_MAX" ] || REFUSALS=0
    REFUSALS=$((REFUSALS + 1))
    if [ -n "$CR_QUOTA_UNTIL" ]; then
        wait=$((CR_QUOTA_UNTIL - now))
        [ "$wait" -le "$NAMED_WAIT_MAX" ] || wait=$NAMED_WAIT_MAX
    else
        wait=$PACE
        while [ "$i" -lt "$REFUSALS" ] && [ "$wait" -lt "$REFUSAL_WAIT_MAX" ]; do wait=$((wait * 2)); i=$((i + 1)); done
        [ "$wait" -le "$REFUSAL_WAIT_MAX" ] || wait=$REFUSAL_WAIT_MAX
    fi
    [ "$wait" -ge "$PACE" ] || wait=$PACE
    UNTIL=$((now + wait))
}

# say_refused: until when nothing is read, and when the last good read was. Both
# are clock times, since the line is read long after it is printed.
clock() { jq -nr --argjson t "$1" '$t | todate'; }
say_refused() {
    local good="no good read yet"
    [ "$GOOD_AT" -eq 0 ] || good="the last good read was at $(clock "$GOOD_AT")"
    echo "$PROG: GitHub's quota used up${1:+ ($1)}: nothing is read before $(clock "$UNTIL"); $good" >&2
}

# read_checks: one read over the tracked pull requests (checks-read.sh's
# cr_read for each). Returns 1 on a failure a later read may get past (the
# caller backs off) and 3 on a used-up quota, which it has counted and kept;
# emits a new finish, or else a new refusal; else returns 0. GOOD_AT is set for
# each pull request read, so a read that only met refusals isn't a good one,
# and kept before a line ends the wait; READ_AT isn't set for that read, so the
# next watcher's pace runs from the one before it.
read_checks() {
    local topic repo num state head fin result latest sig rc err= good=
    # wait/checks_seen is read again for each GitHub read, never carried from
    # an earlier one: checks_facts may record a finish while this watcher runs
    # (a re-armed watcher racing the manager's tick), and a stale copy would
    # wake the manager again on a finish already taken in.
    rm -f "$T/seen.read"
    while IFS='	' read -r topic repo num <&3; do
        [ -n "$topic" ] || continue
        cr_read "$repo" "$num" "$T"; rc=$?
        case $rc in
            0) GOOD_AT=$(date +%s) good=1 ;;
            2) echo "$PROG: GitHub refused the read of $repo#$num's checks ($CR_DETAIL)" >&2
               sig="$repo#$num ${CR_HEAD:-none} error refused"
               seen "$sig" && continue
               [ -n "$err" ] || err="$topic	$repo	$num	${CR_HEAD:-none}	$CR_DETAIL"
               continue ;;
            *) if [ -n "$CR_QUOTA" ]; then
                   refused; keep; say_refused "$CR_DETAIL"
                   [ -z "$err" ] || break
                   return 3
               fi
               # A cut-short answer is about this pull request alone, and may
               # stay that way, so the others keep their reads and their pace.
               if [ "$CR_DETAIL" = shape ]; then
                   echo "$PROG: GitHub's answer on $repo#$num's checks was cut short (shape); it is no result" >&2
                   continue
               fi
               echo "$PROG: the GitHub read failed ($CR_DETAIL)" >&2
               [ -z "$err" ] || break
               return 1 ;;
        esac
        IFS='	' read -r state head fin result latest < "$T/cr.row"
        [ "$state" = OPEN ] && [ "$fin" = final ] || continue
        [[ $head =~ $RE_SHA ]] || continue
        [[ $latest =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$ ]] || continue
        sig="$repo#$num $head $result $latest"
        seen "$sig" && continue
        keep
        emit checks "$topic" "https://github.com/$repo/pull/$num" "$head" "$result"
    done 3< "$T/tracked"
    if [ -n "$err" ]; then
        IFS='	' read -r topic repo num head CR_DETAIL <<EOF
$err
EOF
        [ -z "$good" ] || keep
        emit checks-error "$topic" "https://github.com/$repo/pull/$num" "$head" "$CR_DETAIL"
    fi
    return 0
}

START=$SECONDS
DEADLINE=$((START + BOUND))
read_holdings
read_handover
NEXT_REREAD=$((START + REREAD))
# The reads are timed by the wall clock, which the next watcher shares.
PACE=$(paced)
INTERVAL=$PACE
recall
NEXT_READ=$((READ_AT + PACE))
[ "$NEXT_READ" -ge "$UNTIL" ] || NEXT_READ=$UNTIL
[ "$UNTIL" -le "$(date +%s)" ] || say_refused
while :; do
    LEFT=$((DEADLINE - SECONDS))
    [ "$LEFT" -gt 0 ] || emit bound
    if [ -n "$HANDOVER_BY" ]; then
        H_LEFT=$((HANDOVER_BY - $(date +%s)))
        if [ "$H_LEFT" -le 0 ]; then
            # One last watch, so a takeover that has landed is what's told,
            # and one last read, since the hand-over may be settled by now.
            slice 1
            [ "$WOKE" = true ] && emit ring
            read_handover
            [ -z "$HANDOVER_BY" ] || [ "$HANDOVER_BY" -gt "$(date +%s)" ] || emit handover
            continue
        fi
        [ "$H_LEFT" -ge "$LEFT" ] || LEFT=$H_LEFT
    fi
    [ "$LEFT" -lt "$SLICE" ] && S=$LEFT || S=$SLICE
    slice "$S"
    [ "$WOKE" = true ] && emit ring
    # With nothing tracked there is no read to pace, so a pull request linked
    # later is read as soon as a Holdings re-read finds it.
    DUE=
    [ "$(date +%s)" -lt "$NEXT_READ" ] || DUE=1
    if [ "$SECONDS" -ge "$NEXT_REREAD" ] || { [ -n "$DUE" ] && [ -s "$T/tracked" ]; }; then
        read_holdings
        read_handover
        NEXT_REREAD=$((SECONDS + REREAD))
    fi
    if [ -n "$DUE" ] && [ -s "$T/tracked" ] && [ "$SECONDS" -lt "$DEADLINE" ]; then
        PACE=$(paced)
        read_checks
        case $? in
            0) INTERVAL=$PACE ;;
            3) INTERVAL=$PACE; NEXT_READ=$UNTIL; continue ;;
            *) INTERVAL=$((INTERVAL * 2))
               [ "$INTERVAL" -gt "$READ_MAX" ] && INTERVAL=$READ_MAX ;;
        esac
        # The pace is a floor the backoff's ceiling never undercuts.
        [ "$INTERVAL" -ge "$PACE" ] || INTERVAL=$PACE
        READ_AT=$(date +%s); keep
        NEXT_READ=$((READ_AT + INTERVAL))
    fi
done
