#!/usr/bin/env bash
# progress-view.sh -- the progress table: the one table the coordinator puts
# on screen for the human in a report, a status message or a surface.
#
# Input is the pick facts, context key coord/pick.json as pick_facts wrote it
# ({units, holdings: [{worker, unit, phase, dispatch_status, parked,
# pull_request, session_name?, liveness?, reason?, pr_state?, is_draft?,
# stale?, conflict?, route?}], orphans?, ...}), from a file or stdin:
#   koto context get <session> coord/pick.json | progress-view.sh [flags]
#
# One table, columns Kind | Unit | Session | PR | Status | Next or needs, with
# four kinds of row in this order:
#   1. Ready to merge   parked holdings (the head's checks passed, the pull
#                       request open and not a draft), in the merge order
#                       --merge-order gives
#   2. Blocked on you   holdings --blocked names, with what each needs; then
#                       each decision entry escalated to a person: its
#                       question, status `decide`, and "recommended: <option>,
#                       because <reason>", refused when either is empty;
#                       an entry held by a question (Source `question
#                       <identity>`) reads koto's wording for it,
#                       "recommended: <option>, because <reason>" or
#                       "needed (<kind>): <what>", and when koto gave none,
#                       with no recommendation, "options and recommendation
#                       in question `<identity>`", with ", because
#                       <reason>" only when it has one. Its status reads
#                       "decide; koto not read (<reason>)" when koto's read
#                       of its question failed
#   3. Ongoing          every other holding, its status and what's next; then
#                       each entry escalated to a coordinator ("with `<topic>`
#                       for a decision") and each proposed or unjudged entry
#                       ("with me for a verdict", and when held, what it waits
#                       on). A decision reaches "Blocked on you" only from an
#                       escalated entry, never from a flag. An entry whose
#                       question koto shows closed is in none of those rows:
#                       it reads "closed in koto (<outcome>)", next "the
#                       record settles it at its next decision step", after
#                       the escalations to a coordinator. Then each unit
#                       with no holding whose pick facts carry `verdict_owed`
#                       (its work landed, its verdict not given yet, on any
#                       roadmap schema): `landed, verdict owed`, its verdict
#                       given at the next pass. Such a unit is never queued
#   4. Waiting to be assigned
#                       units no holding covers, not done and owing no
#                       verdict, in the order
#                       they'll be assigned as the cap frees: pick's order,
#                       unblocked first. A unit parked on a decision reads
#                       `waits on decision <n>`, and one whose scoping alone
#                       landed names that pull request and its execution
# A unit row's Unit cell names the unit's recorded issue after it,
# `<unit> (owner/repo#n)`, when pick's facts carry one, and so does a
# holding's whose Unit cell names a unit that does (its tag, or `<tag>:
# <title>`). A queued roadmap unit the facts list in `unpaired` (it records
# no issue) reads `unpaired: no issue recorded`, next `pair it with
# roadmap-issues.sh ensure`: pick never offers it until it is paired.
# A holding's Session cell is its topic, then, when the facts carry them,
# `session <name>` (its worker's kept niwa session name) and its liveness
# with the reason (`live (listed)`, `gone (not-listed)`, `unknown
# (listing-failed)`). Its PR cell is the pull request the GitHub refresh
# reads now, the cell a link or replace wrote this visit included: the link,
# with `(draft)`, `(merged)` or `(closed)` after it when its state says so;
# `<stored cell> (stale, unread)` when the read failed; or `conflict: #a, #b`
# when two or more pull requests could be linked. A holding that links none
# while another of its unit links one reads "with `<worker>`", that other's
# name. One that links none and keeps the pull request it merged with
# (`merged_pull_request`) shows that link with `(merged)`, and `(stale,
# unread)` after it when the read failed. A holding whose facts carry
# `route: off-path` reads `ended outside the run`, next `send it through the
# off-path event`. Below the table, the facts' `orphans`, the manager's own
# workers no holding names, are listed by session name on one line. Pick
# facts written before these fields existed render as they did.
# A cell that doesn't apply reads N/A. A pull request is a clickable link,
# `[#<n>](https://github.com/<owner>/<repo>/pull/<n>)`, never a bare number; a
# session is inline code; no commit hash is shown, and a cell holding a
# hash-shaped word (7 to 40 hex characters with a digit and a letter) is
# refused. A `|` in a cell is escaped and a newline becomes a space.
#
# Flags (the coordinator's judgment; each is checked against the facts):
#   --merge-order T1,T2,...  the ready sessions in merge order: required when
#                            two or more are ready, and must name each exactly
#                            once
#   --blocked T=NEED         a holding blocked on the human and what it needs
#                            (repeatable; a ready session is not blocked), in
#                            need-lib.sh's closed grammar: credential <name>,
#                            access <owner/repo>, or reserved-step
#                            <merge|release|close|teardown> <pull request or
#                            issue link>, transition <session> <state> (a
#                            wedged run's way forward, worded `transition
#                            <session> past <state>`) or host <absolute path>
#                            (a host change teardown refused). A release may name
#                            instead the repository's releases page or the
#                            tag it will have (#2660). The cell is worded
#                            from the kind; anything else is refused. A row a
#                            person is asked to act on (every need but a
#                            merge, release, close or teardown --dispatcher
#                            routes, or a merge, release or close
#                            --reports-to routes) is
#                            looked up in the question queue under the need's
#                            key (need-lib.sh need_key, the key need-raise.sh
#                            raised it under): its Status reads `blocked;
#                            question <identity>` when an open need carries
#                            the key, `met-pending-withdraw; question
#                            <identity> was last found met` when the need
#                            under the key was last found met (pending's
#                            `met`), and `blocked; not yet backed (<why>)`
#                            when the read can't confirm one (no queue
#                            session, a read that failed, timed out or came
#                            back partial). A complete read that finds no
#                            need under the key, open or met, leaves the row
#                            out of Blocked on you (the holding reads as
#                            Ongoing) and names it on stderr, `refused: <T>:
#                            no recorded need under <key>`: a row with no
#                            recorded question or need behind it is never
#                            shown as blocking a person. The table is never
#                            refused for it. One `shirabe question pending`
#                            read (SHIRABE_BIN when set), bounded by
#                            PROGRESS_QUEUE_DEADLINE seconds (default 8,
#                            1 to 600; any other value reads as 8)
#   --queue NAME             the session the needs were raised in (the
#                            coordinator's own); --session when left out
#   --called T=HEAD          a director's called head for T's `reserved-step
#                            merge` need (#1519): needs --session, and T's
#                            --blocked need naming the pull request as a URL
#                            or owner/repo#n. `alignment-call.sh --require
#                            --on` that pull request, run on --session, must
#                            print `pass HEAD`, or the table is refused. The
#                            cell reads `merge <link> at HEAD, ...`, and HEAD
#                            alone is left out of that one row's hash scan:
#                            the one commit hash the table shows, by kind
#   --next KEY=TEXT          what's next for a session or queued unit, keyed
#                            by session name or unit (repeatable); refused
#                            when it reads as a decision (phrasing-lib.sh)
#   --dispatcher NAME        this coordinator is bound to its dispatch, so a
#                            reserved merge, close, release, teardown or
#                            wedged run's way forward goes to its escalation
#                            target, the coordinator that dispatched it, not
#                            a person:
#                            the cell reads `for dispatcher NAME` (an instance
#                            name), or `for the dispatcher` with NAME `-`,
#                            the same words surface_check's need carries. A
#                            host change stays reserved for a person
#   --root                   nothing dispatched this coordinator (its grant
#                            lookup answered not-dispatched), so a reserved
#                            merge, close, release, teardown or wedged run's
#                            way forward goes to its escalation target, the
#                            person who started the
#                            run: the cell reads `for the person who started
#                            this run`, the words surface_check's need
#                            carries, and the row is looked up in the
#                            question queue like any person's.
#                            --dispatcher wins when both are given
#   --reports-to NAME        surface_check took the reports-to fallback, so a
#                            reserved merge, close or release goes to the
#                            seat this coordinator reports to, not a person:
#                            the cell reads `for NAME (reports-to)`, the words
#                            surface_check's need carries, and the row is not
#                            looked up in the question queue. --dispatcher
#                            wins when both are given
#   --held KEY=CAUSE         the gate table denies KEY's reserved merge, close
#                            or release (coord/need.json's `cause`, `held by
#                            the gate table: ...`), so that one row is a
#                            person's whatever --dispatcher, --root or
#                            --reports-to says of the others: the cell reads
#                            `reserved for a person (CAUSE)`, the words
#                            surface_check's need carries (repeatable)
#   --session NAME           the run whose coord/pick.json this is: date the
#                            facts and say when they may be stale (below)
#
# The pick facts are a snapshot: pick_facts writes them, and a run that stays
# away from pick_facts (held at escalate, say) goes on writing its record
# while the snapshot stays put. With --session the table says how old its
# facts are, by the rule the seat-progress view uses
# (docs/designs/DESIGN-shirabe-seat-progress.md, "The staleness line"). To
# date them it reads the run's own session twice, `koto context history
# <session> coord/pick.json` and `koto context history <session>
# record/meta`, and nothing else: no other session, no store scan, no write
# (the decision rows' question reads, below, are reads by question identity
# only). The input must be
# the newest coord/pick.json that session wrote (its sha256 equals that
# write's hash), or the table is refused. A first line dates the facts by
# that write's time, `Pick facts as of <UTC time>.` When the log holds a
# record/meta write with a higher seq than the snapshot's (every record write
# ends with one), the facts are stale, reason `record changed after it`, and
# their stale_as_of is the snapshot's time: the line reads `Pick facts as of
# <time>, may be stale: record changed after it, at <time of the first
# record/meta write after them>.` and every row's Status cell ends `(may be
# stale)`. A tie is never stale. Without --session the table is printed as
# before, undated, and stderr says so.
#
# With --session the view also says what the run holds and since when, from
# the baseline authority-refresh.sh keeps (coord/authority_read.json), with one
# more read of the run's own session, `koto context get <session>
# coord/authority_read.json`. Below the dated line it prints `Authority: <name>
# held since <YYYY-MM-DD HH:MM UTC>` for each authority of the last bound read
# and `Authority: level <level> since <time>`, the time followed by ` or
# earlier` when niwa could say only that, and `unknown` when niwa gave none;
# and, when the newest read failed, `Authority: latest read failed at <time>
# (<how>)`. A baseline that can't be read, or that isn't there, prints none.
#
# The decision rows come from the facts' `decisions`, the record's unsettled
# entries that pick-facts.sh adds, and from koto's view of each one's
# question, read when the table is rendered (shirabe#2333), since the facts
# may predate the question closing. Each entry with a question identity gets
# the read reconcile's pass makes, reconcile-check.sh: `escalated` for one
# escalated to a person (one `koto decisions history` read and, while the
# question is open, one `koto decisions content read`), `question` for any
# other (the history read alone). Each koto read is bounded by
# RECONCILE_READ_DEADLINE (default 8 s), and the rows are worded as
# reconcile-report.sh words them. koto is KOTO_BIN when set. A question
# identity is left out of the hash scan, as the dispatcher's name is; the
# rest of its row is scanned.
#
# The pauses come from the facts' `pauses` (pause-read.sh, through
# pick-facts.sh). When any stands, one line goes above the table, `Paused:`
# and a clause per pause: its id and scope, since when, until what, who set
# it and who relayed it, and `met, to end` for one whose condition is met
# but whose row the coordinator hasn't ended. A holding a pause holds reads
# `paused (<id>)` in its Status cell (a ready one `checks passed; held by
# pause <id>`), and a queued unit's Next cell reads `held by pause <id>`. The
# table keeps its columns and kinds (docs/designs/current/DESIGN-coordinate-paused-state.md,
# Decision 5).
#
# The claims come from the units' `claim` fields (scripts/lib/claim-state.sh,
# through pick-facts.sh). When a unit no holding covers reads `held` or
# `contested`, one line goes above the table, after `Paused:`, `Held
# elsewhere:` and a clause per unit in the facts' order: `#n by @holder (Nd)`,
# `#n by @holder, silent (Nd)` once it is silent, `#n contested by @a and @b`
# (the session's login first when it is one of the assignees), and `#n by
# @holder with the roadmap, no pull request` for one held through its
# roadmap's issue. N is whole days since its last activity; an issue outside
# the host is named owner/repo#n. Such a unit is not queued. A queued unit
# whose claim is unreadable reads `claim unreadable` in its Status cell.
#
# Exit codes: 0 the table was printed; 65 refused (nothing is printed; stderr
# says why); 64 usage.
set -uo pipefail

PROG=progress-view
HERE=$(cd "$(dirname "$0")" && pwd)
usage() { sed -n '/^# Flags/,/^# Exit codes/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
KOTO=${KOTO_BIN:-koto}
IN=/dev/stdin ORDER='' BLOCKED='{}' NEXT='{}' CALLED='{}' HELD='{}' DISPATCHER='' REPORTS_TO='' SESSION='' QUEUE='' ROOT=0
pair() { # pair <json-object> <KEY=TEXT>: the object with KEY set to TEXT
    case "$2" in *=*) ;; *) usage ;; esac
    [ -n "${2%%=*}" ] || usage
    jq -c --arg k "${2%%=*}" --arg v "${2#*=}" '. + {($k): $v}' <<< "$1"
}
while [ $# -gt 0 ]; do
    case "$1" in
        --merge-order) [ $# -ge 2 ] || usage; ORDER=$2; shift 2 ;;
        --blocked) [ $# -ge 2 ] || usage; BLOCKED=$(pair "$BLOCKED" "$2") || exit 64; shift 2 ;;
        --next) [ $# -ge 2 ] || usage; NEXT=$(pair "$NEXT" "$2") || exit 64; shift 2 ;;
        --held) [ $# -ge 2 ] || usage
            [[ ${2#*=} == "held by the gate table: "?* ]] && [[ ${2#*=} != *[[:cntrl:]]* ]] || usage
            HELD=$(pair "$HELD" "$2") || exit 64; shift 2 ;;
        --called) [ $# -ge 2 ] || usage; [[ ${2#*=} =~ ^[0-9a-f]{40}$ ]] || usage
            CALLED=$(pair "$CALLED" "$2") || exit 64; shift 2 ;;
        --dispatcher)
            [ $# -ge 2 ] || usage
            [ "$2" = - ] || [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]] || usage
            # A name that is itself hash-shaped would exempt a hash.
            [[ $2 =~ ^[0-9a-f]{7,40}$ ]] && usage
            DISPATCHER=$2; shift 2 ;;
        --reports-to)
            [ $# -ge 2 ] || usage
            [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]] || usage
            [[ $2 =~ ^[0-9a-f]{7,40}$ ]] && usage
            REPORTS_TO=$2; shift 2 ;;
        --root) ROOT=1; shift ;;
        --session)
            [ $# -ge 2 ] || usage
            [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,255}$ ]] || usage
            SESSION=$2; shift 2 ;;
        --queue)
            [ $# -ge 2 ] || usage
            [[ $2 =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,255}$ ]] || usage
            QUEUE=$2; shift 2 ;;
        -*) usage ;;
        *) [ "$IN" = /dev/stdin ] && [ -r "$1" ] || usage; IN=$1; shift ;;
    esac
done

T=$(mktemp "${TMPDIR:-/tmp}/progress-view.XXXXXX")
F=$(mktemp "${TMPDIR:-/tmp}/progress-view-facts.XXXXXX")
trap 'rm -f "$T" "$F"' EXIT
. "$HERE/phrasing-lib.sh"
refuse() { echo "$PROG: refused: $*" >&2; exit 65; }
cat "$IN" > "$F" 2> /dev/null || refuse "the input can't be read"

# The facts' date and staleness, from the run's own log (header). DATED is
# the line printed above the table; STALE is 1 when the record moved past
# the facts.
DATED='' STALE=0 AUTH=''
if [ -n "$SESSION" ]; then
    PH=$("$KOTO" context history "$SESSION" coord/pick.json </dev/null) || refuse "koto can't read $SESSION's coord/pick.json history"
    MH=$("$KOTO" context history "$SESSION" record/meta </dev/null) || refuse "koto can't read $SESSION's record/meta history"
    if command -v sha256sum > /dev/null 2>&1; then SUM=$(sha256sum < "$F"); else SUM=$(shasum -a 256 < "$F"); fi
    SUM=${SUM%% *}
    DATING=$(jq -nr --argjson ph "$PH" --argjson mh "$MH" --arg sum "$SUM" --arg s "$SESSION" '
        def stamp: sub("T"; " ") | sub(":[0-9]{2}(\\.[0-9]+)?Z$"; " UTC");
        ($ph | if type == "array" and length > 0 then max_by(.seq) else null end) as $snap
        | if $snap == null then error("\($s) holds no coord/pick.json")
          elif $snap.hash != $sum then error("the input is not the newest coord/pick.json the session wrote")
          else . end
        | ([($mh // [])[] | select(.seq > $snap.seq)] | sort_by(.seq) | .[0]) as $moved
        | if $moved == null then "0\tPick facts as of \($snap.timestamp | stamp)."
          else "1\tPick facts as of \($snap.timestamp | stamp), may be stale: record changed after it, at \($moved.timestamp | stamp)." end
    ' 2> "$T") || refuse "$(sed -n 's/^jq: error ([^)]*): //p' "$T" | head -1)"
    STALE=${DATING%%	*} DATED=${DATING#*	}
    # What the run holds and since when, from the baseline authority-refresh.sh
    # keeps: one more read of the run's own session. A baseline that can't be
    # read, or that the run never wrote, prints no Authority line.
    AUTH=$("$KOTO" context get "$SESSION" coord/authority_read.json </dev/null 2>/dev/null | jq -r '
        def epoch: if type != "string" then null else
            (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:[0-9]{2})$")? // null)
            | if . == null then null else
                ((.d + "Z") | fromdateiso8601)
                - (if .z == "Z" then 0 else (.z[0:1]) as $sg | ((.z[1:3] | tonumber) * 3600 + (.z[4:6] | tonumber) * 60)
                    | if $sg == "-" then -. else . end end)
              end end;
        def when($s; $ab): ($s | epoch) as $e
            | if $e == null then "unknown"
              else ($e | todate | sub("T"; " ") | sub(":[0-9]{2}Z$"; " UTC")) + (if $ab == true then " or earlier" else "" end) end;
        def plain: tostring | gsub("[[:cntrl:]]"; " ");
        select(type == "object")
        | (.accepted // null) as $a
        | (if $a then
             ($a.held // [])[] | "Authority: \(.authority | plain) held since \(when(.since; .since_at_or_before))"
           else empty end),
          (if $a and $a.level then "Authority: level \($a.level | plain) since \(when($a.level_since; $a.level_since_at_or_before))" else empty end),
          (if .latest.lookup == "failed" then "Authority: latest read failed at \(when(.latest.read_at; false)) (\(.latest.how // "no reason given" | plain))" else empty end)
    ' 2>/dev/null) || AUTH=
else
    echo "$PROG: the table is undated: pass --session <session> to date its pick facts" >&2
fi
# not_a_decision <what> <text>: the phrasing list's backstop on free text.
not_a_decision() {
    phrase_match decision "$2"
    case $? in 0) refuse "$1 reads as a decision; raise it as a decision entry instead" ;; 1) ;; *) refuse "the phrasing list can't be read" ;; esac
}
# A need is one of the closed kinds (need-lib.sh), worded here for its cell,
# so there is no free sentence left to put a decision in.
. "$HERE/need-lib.sh"
WORDED='{}' PERSON='{}'
while IFS= read -r k; do
    [ -n "$k" ] || continue
    NEED=$(jq -r --arg k "$k" '.[$k]' <<< "$BLOCKED")
    need_parse "$NEED" || refuse "$k: $NERR"
    CELL=$NCELL ARG=$NARG OWNER_BOUND=1
    if [ "$NK" = reserved-step ]; then
        STEP=$(need_step_words)
        CH=$(jq -r --arg k "$k" '.[$k] // empty' <<< "$CALLED")
        if [ -n "$CH" ]; then
            [ "$NSTEP" = merge ] || refuse "$k: --called goes with a reserved-step merge"
            [ -n "$SESSION" ] || refuse "$k: --called needs --session, the run whose call it checks"
            if [[ $NTARGET =~ ^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)$ ]]; then ON="${BASH_REMATCH[1]}#${BASH_REMATCH[2]}"
            elif [[ $NTARGET =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]]; then ON=$NTARGET
            else refuse "$k: --called needs the pull request as a URL or owner/repo#n"; fi
            RQ=$(bash "$HERE/alignment-call.sh" --session "$SESSION" --require --on "$ON" 2> /dev/null < /dev/null | head -1)
            [ "$RQ" = "pass $CH" ] || refuse "$k: alignment-call.sh --require on $ON doesn't pass at $CH (${RQ:-no answer})"
            STEP="$STEP at $CH"
        fi
        CELL="$STEP, reserved for a person"
        HC=$(jq -r --arg k "$k" '.[$k] // empty' <<< "$HELD")
        if [ -n "$HC" ]; then
            case "$NSTEP" in merge|close|release) ;; *) refuse "$k: --held goes with a reserved-step merge, close or release" ;; esac
            not_a_decision "$k's cause" "$HC"
            CELL="$CELL ($HC)"
        elif [ -n "$DISPATCHER" ] && ! need_workspace_step "$NSTEP"; then
            OWNER_BOUND=0
            if [ "$DISPATCHER" = - ]; then CELL="$STEP, for the dispatcher"; else CELL="$STEP, for dispatcher $DISPATCHER"; fi
        elif [ "$ROOT" = 1 ] && ! need_workspace_step "$NSTEP"; then
            CELL="$STEP, for the person who started this run"
        elif [ -n "$REPORTS_TO" ] && ! need_person_step "$NSTEP"; then
            OWNER_BOUND=0 CELL="$STEP, for $REPORTS_TO (reports-to)"
        fi
    fi
    # The list's patterns are phrases: read the token's separators as spaces.
    not_a_decision "$k's need" "$(printf '%s' "$ARG" | tr '_.-' '   ')"
    WORDED=$(jq -c --arg k "$k" --arg v "$CELL" '. + {($k): $v}' <<< "$WORDED")
    [ "$OWNER_BOUND" = 0 ] || PERSON=$(jq -c --arg k "$k" --arg v "$(need_key "$NEED")" '. + {($k): $v}' <<< "$PERSON")
done < <(jq -r 'keys[]' <<< "$BLOCKED")
BLOCKED=$WORDED
# Each row a person is asked to act on is backed by a need in the question
# queue (need-raise.sh raised it under the need's own key): one `shirabe
# question pending --in <queue>` read, bounded by PROGRESS_QUEUE_DEADLINE
# seconds (default 8), finds the open need with each row's key, and the row's
# Status names its question. The table is never refused for this: a row the
# read can't confirm (no queue session, a read that failed, timed out or came
# back partial, or no open need under its key) reads `blocked; not yet backed
# (<why>)`, so the person sees the gap rather than no table.
BACKING='{}'
if [ "$PERSON" != '{}' ]; then
    QUEUE=${QUEUE:-$SESSION}
    QWHY= PENDING=
    if [ -z "$QUEUE" ]; then
        QWHY="no --queue session to read the question queue in"
    else
        QSECS=${PROGRESS_QUEUE_DEADLINE:-8}
        [[ $QSECS =~ ^[1-9][0-9]{0,2}$ ]] && [ "$QSECS" -le 600 ] || QSECS=8
        QOUT=$(mktemp "${TMPDIR:-/tmp}/progress-view-queue.XXXXXX") || refuse "a temporary file can't be made"
        "${SHIRABE_BIN:-shirabe}" question pending --in "$QUEUE" > "$QOUT" 2> /dev/null < /dev/null &
        QPID=$! QN=0
        while kill -0 "$QPID" 2> /dev/null && [ "$QN" -lt $((QSECS * 10)) ]; do sleep 0.1; QN=$((QN + 1)); done
        if kill -0 "$QPID" 2> /dev/null; then
            pkill -TERM -P "$QPID" 2> /dev/null; kill -TERM "$QPID" 2> /dev/null; wait "$QPID" 2> /dev/null
            QWHY="the question queue read timed out after ${QSECS}s"
        else
            wait "$QPID"; QRC=$?
            if [ "$QRC" -ne 0 ] && ! jq -e '.needs | type == "array"' "$QOUT" > /dev/null 2>&1; then
                QWHY="the question queue read failed (exit $QRC)"
            elif ! jq -e '.needs | type == "array"' "$QOUT" > /dev/null 2>&1; then
                QWHY="the question queue read printed no needs"
            else
                PENDING=$(cat "$QOUT")
            fi
        fi
        rm -f "$QOUT"
    fi
    BACKING=$(jq -nc --argjson p "$PERSON" --arg why "$QWHY" --argjson q "${PENDING:-null}" '
        ($q // {}) as $q
        | (($q.incomplete // []) | if type == "array" and length > 0 then "the question queue read was partial" else "" end) as $part
        | $p | with_entries(.value as $key
            | ([($q.needs // [])[] | select(.key == $key) | .identity | strings][0] // null) as $id
            | ([($q.met // [])[] | select(.key == $key) | .identity | strings][0] // null) as $met
            | .value = {key: $key} + (if $why != "" then {why: $why}
                        elif $id != null then {question: $id}
                        elif $met != null then {question: $met, met: true}
                        elif $part != "" then {why: "\($part); no open need under \($key) was seen"}
                        else {absent: true} end))') \
        || refuse "the question queue's backing could not be read"
    # A complete read that finds no need under a row's key, open or met:
    # nothing recorded backs the row, so it is left out of Blocked on you
    # and named here. A read that failed, timed out or came back partial
    # can't tell, and its rows stay, marked not yet backed.
    while IFS='	' read -r k key; do
        [ -n "$k" ] || continue
        echo "$PROG: refused: $k: no recorded need under $key; its Blocked on you row is left out (raise it with need-raise.sh)" >&2
        BLOCKED=$(jq -c --arg k "$k" 'del(.[$k])' <<< "$BLOCKED")
        CALLED=$(jq -c --arg k "$k" 'del(.[$k])' <<< "$CALLED")
        BACKING=$(jq -c --arg k "$k" 'del(.[$k])' <<< "$BACKING")
    done < <(jq -r 'to_entries[] | select(.value.absent == true) | "\(.key)\t\(.value.key)"' <<< "$BACKING")
fi
K=$(jq -r --argjson b "$BLOCKED" '[keys[] | select(in($b) | not)][0] // empty' <<< "$CALLED")
[ -z "$K" ] || refuse "$K: --called names a session --blocked doesn't"
while IFS= read -r k; do
    [ -n "$k" ] || continue
    not_a_decision "--next for $k" "$(jq -r --arg k "$k" '.[$k]' <<< "$NEXT")"
done < <(jq -r 'keys[]' <<< "$NEXT")
# koto's view of each decision entry's question, read now (shirabe#2333):
# the pick facts are a snapshot, and a question may have closed in koto since.
# One reconcile-check.sh read per entry with a question identity, the one
# reconcile's pass makes: `escalated` for an entry escalated to a person (the
# history read, and while open the wording koto keeps for it), `question`
# for any other. Each is bounded by RECONCILE_READ_DEADLINE (default 8 s) per
# koto read. The fact is attached as the entry's `koto` in a copy of the
# facts; the input is never written. A read that prints nothing readable is
# taken as not read. koto is KOTO_BIN when it is set, the koto on PATH else.
QPATH=$PATH
if [ -n "${KOTO_BIN:-}" ] && KP=$(command -v "$KOTO_BIN" 2>/dev/null) && [ -n "$KP" ]; then
    KD=$(mktemp -d "${TMPDIR:-/tmp}/progress-view-koto.XXXXXX") || refuse "a temporary directory can't be made"
    ln -s "$KP" "$KD/koto" && QPATH="$KD:$PATH"
fi
trap 'rm -f "$T" "$F"; rm -rf "${KD:-}"' EXIT
QREADS=$(jq -r '
    if type == "object" and (.decisions | type) == "array" then
      .decisions | to_entries[] | select(.value | type == "object") | .key as $i | .value
      | ((.identity // null) // ([(.source // "") | strings | capture("^question (?<id>[^ ]+)") | .id][0])) as $q
      | select($q != null)
      | "\($i) \(if .state == "escalated" and .target == "a person" then "escalated" else "question" end)"
    else empty end' "$F" 2> /dev/null)
while read -r qi qsub; do
    [ -n "${qi:-}" ] || continue
    QID=$(jq -r --argjson i "$qi" '.decisions[$i] | (.identity // null) // ([(.source // "") | strings | capture("^question (?<id>[^ ]+)") | .id][0])' "$F")
    QF=$(PATH=$QPATH bash "$HERE/reconcile-check.sh" "$qsub" --identity "$QID" 2> /dev/null < /dev/null | head -1)
    printf '%s' "$QF" | jq -e 'type == "object" and (.status | type) == "string"' > /dev/null 2>&1 \
        || QF='{"kind":"question","status":"not_verified","reason":"the read printed nothing readable"}'
    jq -c --argjson i "$qi" --argjson k "$QF" '.decisions[$i].koto = $k' "$F" > "$T" && cat "$T" > "$F" \
        || refuse "koto's read of decision entry $((qi + 1))'s question could not be attached"
done <<< "$QREADS"
OUT=$(jq -r -L "$HERE" --arg order "$ORDER" --argjson blocked "$BLOCKED" --argjson backing "$BACKING" --argjson called "$CALLED" --argjson next "$NEXT" --arg disp "$DISPATCHER" --arg rt "$REPORTS_TO" --arg dated "$DATED" --arg auth "$AUTH" --argjson stale "$( [ "$STALE" = 1 ] && echo true || echo false)" '
    include "state-schema";
    def cell: tostring | gsub("\n"; " ") | gsub("\\|"; "\\|");
    # The dispatcher is an instance name, whose suffix reads like a hash: it
    # alone is left out of the scan.
    # A question identity, `<session>/<12 digits>`, names a session too, and
    # a decision row leaves it out of the scan the same way.
    def hashy($ex): reduce ($ex[] | strings | select(length > 1)) as $e (.; split($e) | join(" "))
        | [scan("(?<![0-9A-Za-z])[0-9a-f]{7,40}(?![0-9A-Za-z])")]
        | any(.[]; test("[0-9]") and test("[a-f]"));
    def hashy: hashy([$disp, $rt]);
    def link($w):
        if . == "" or . == null then "none yet"
        elif ([pr_link] | length) > 0 then .
        else error("\($w): the pull request cell is not a link to one pull request")
        end;
    def code($w): if ($w | test(re_topic)) then "`\($w)`"
        else error("\($w): not a session name") end;
    # A holding'"'"'s Session cell: its topic, then the session name its
    # worker keeps and its liveness with the reason, when the facts carry
    # them (pick facts written before them render as before). A value out of
    # its shape is left out.
    def sess($w): code($w)
        + (({session_name: (.session_name // null)} | identity_clean | .session_name) as $n
           | if $n != null then ", session `\($n)`" else "" end)
        + (if ((.liveness // null) | IN("live", "gone", "unknown"))
           then ", \(.liveness)" + (if ((.reason // "") | test("^[a-z][a-z-]{0,39}$")) then " (\(.reason))" else "" end)
           else "" end);
    # A holding'"'"'s PR cell from the GitHub refresh: two or more candidates
    # read `conflict: #a, #b`; a read that failed shows the stored cell,
    # marked unread; one whose unit another holding'"'"'s pull request serves names
    # that holding; else the live pull request, with its state when it isn'"'"'t
    # open and ready.
    def prcell($w):
        if ((.conflict // null) | type) == "array" and (.conflict | length) > 0
        then "conflict: " + ([.conflict[] | strings | select(test("^#[1-9][0-9]*$"))] | join(", "))
        elif (.taken_by // null) == null and (.pull_request // "") == "" and (.merged_pull_request // "") != ""
        then "\(.merged_pull_request | link($w)) (merged)" + (if .stale == true then " (stale, unread)" else "" end)
        else (if (.taken_by // null) != null then "with \(code(.taken_by))" else (.pull_request | link($w)) end) as $l
        | if .stale == true then "\($l) (stale, unread)"
          elif .pr_state == "MERGED" then "\($l) (merged)"
          elif .pr_state == "CLOSED" then "\($l) (closed)"
          elif .pr_state == "OPEN" and .is_draft == true then "\($l) (draft)"
          else $l end
        end;
    def row($kind; $unit; $session; $pr; $status; $next; $ex):
        [$kind, $unit, $status, $next] as $plain
        | if any($plain[]; tostring | hashy([$disp] + $ex)) then error("\($session): a cell holds a commit hash") else . end
        | (if $stale then "\($status) (may be stale)" else $status end) as $status
        | "| \($kind) | \($unit | cell) | \($session) | \($pr) | \($status | cell) | \($next | cell) |";
    def row($kind; $unit; $session; $pr; $status; $next): row($kind; $unit; $session; $pr; $status; $next; []);
    # A decision entry'"'"'s question and koto'"'"'s read of it, taken as
    # reconcile-report.sh takes them: closed only on a read that succeeded and
    # said so; a read that failed is unknown, and the row stays where the
    # record puts it.
    def qid: (.identity // null) // ([(.source // "") | strings | capture("^question (?<id>[^ ]+)") | .id][0]);
    def qex: qid as $q | if ($q | type) == "string" and ($q | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}/[0-9]{12}$")) then [$q] else [] end;
    def kok: (.koto // null) != null and (.koto.status // "") == "ok";
    def qclosed: qid != null and kok and .koto.open == false;
    def qunread: qid != null and (.koto // null) != null and (kok | not);
    def unread_note($f): "koto not read (" + ($f.reason // "read failed") + ")";
    def with_issue($i): if ($i | type) == "string" then "\(.) (\($i))" else . end;
    def unitname: (.issue // null) as $i | (if (.title // "") == "" then .unit else "\(.unit): \(.title)" end) | with_issue($i);
    def stamp: sub("T"; " ") | sub("Z$"; " UTC");
    def until_words: if . == "lifted" then "until a person resumes it"
        elif startswith("time ") then "until \(.[5:] | stamp)"
        elif startswith("merged ") then "until \(.[7:]) merges"
        elif startswith("tag ") then (split(" ") | "until \(.[1]) is tagged \(.[2])")
        else "until \(.)" end;
    def pause_clause: "\(.standing) on \(.on), since \(.set | stamp), \(.until | until_words) (\(.owner)"
        + (if (.relayed_by // "") == "" then "" else ", relayed by \(.relayed_by)" end) + ")"
        + (if .state == "met" then ", met, to end" elif .state == "unreadable" then ", its condition unreadable, held" else "" end);
    # A unit held elsewhere, as the Held elsewhere line names it: its issue
    # (`#n` in the host, else owner/repo#n), who holds it, and how long it has
    # been idle in whole days.
    def ats: map("@\(.)") | if length <= 1 then (.[0] // "@ghost") else (.[0:-1] | join(", ")) + " and " + .[-1] end;
    def held_clause($login; $host):
        ((.issue // "") | if startswith($host + "#") and $host != "" then .[($host | length):] else . end) as $ref
        | ((.holders // []) as $hs
           | if .claim == "contested" and (.claim_via == "assignee" or .claim_via == "roadmap") and $login != ""
             then [$login] + $hs else $hs end | ats) as $who
        | ((.age_hours // 0) / 24 | floor) as $days
        | if .claim == "raced" then "\($ref) raced: crowded twice this run, check its assignees"
          elif .claim == "needs-assignment" then "\($ref) free, waiting to be assigned to @\($login)"
          elif .claim == "contested" then "\($ref) contested by \($who)"
          elif .claim_via == "roadmap" then "\($ref) by \($who) with the roadmap, no pull request"
          elif .silent == true then "\($ref) by \($who), silent (\($days)d)"
          else "\($ref) by \($who) (\($days)d)" end;

    if (type != "object") or ((.holdings | type) != "array") or ((.units | type) != "array")
    then error("input: not the pick facts") else . end
    # taken_by: for a holding with no pull request and no merge, the worker of
    # another holding of its unit that links one. A stranded one counts, since
    # the table shows its row too; wait-watch.sh --check leaves it out, since
    # the watcher reads no checks for it.
    | (.holdings | . as $all | map(. as $r
        | ([$all[] | select($r.merged != true and ($r.pull_request // "") == "" and ($r.unit // "") != ""
                and .worker != $r.worker and .unit == $r.unit and ([(.pull_request // "") | pr_link] | length) > 0) | .worker] | last) as $by
        | if $by == null then . else .taken_by = $by end)) as $h
    | (.decisions // []) as $dec
    | (.unpaired // []) as $unpaired
    # The issue of the unit a holding covers: its Unit cell is the unit'"'"'s
    # tag or `<tag>: <title>`.
    | (.units) as $units
    | def held_issue: . as $c | [$units[] | .unit as $u | select((.issue | type) == "string" and ($c == $u or ($c | startswith($u + ": ")))) | .issue][0] // null;
      [$h[] | select(.parked == true)] as $ready
    | ($order | if . == "" then [] else split(",") end) as $o
    | (if ($ready | length) > 1 and ($o | length) == 0 then error("two or more pull requests are ready: --merge-order is required")
       elif ($o | length) > 0 and (($o | sort) != ([$ready[].worker] | sort) or ($o | unique | length) != ($o | length))
       then error("--merge-order must name each ready session exactly once") else . end)
    | (if ($o | length) == 0 then [$ready[].worker] else $o end) as $mo
    | ($blocked | keys) as $bk
    | (if any($bk[]; . as $k | ([$h[].worker] | index($k)) == null) then error("--blocked names a session with no holding")
       elif any($bk[]; . as $k | ([$ready[].worker] | index($k)) != null) then error("--blocked names a ready session")
       else . end)
    | [.units[] | select(.holding == null and .verdict_owed == true)] as $owed
    | [.units[] | select(.holding == null and (.done | not) and .verdict_owed != true
                         and ((.claim // null) | IN("held", "contested", "raced", "needs-assignment") | not))] as $free
    | [.units[] | select(.holding == null and (.done | not) and ((.claim // null) | IN("held", "contested", "raced", "needs-assignment")))] as $held
    | ([$free[] | select(.blocked | not)] + [$free[] | select(.blocked)]) as $queue
    | (.pauses // []) as $pz
    | (.login // "") as $login
    | (.host // "") as $host
    | (.orphans // [] | if type == "array" then . else [] end) as $orphans
    | (if $dated != "" then $dated else empty end),
      (if $auth != "" then ($auth | split("\n")[]) else empty end),
      (if ($pz | length) > 0 then "Paused: " + ([$pz[] | pause_clause] | join("; ")) else empty end),
      (if ($held | length) > 0 then "Held elsewhere: " + ([$held[] | held_clause($login; $host)] | join("; ")) else empty end),
      (if $dated != "" or $auth != "" or ($pz | length) > 0 or ($held | length) > 0 then "" else empty end),
      "| Kind | Unit | Session | PR | Status | Next or needs |",
      "|---|---|---|---|---|---|",
      ($mo | to_entries[] | .key as $i | .value as $w | [$ready[] | select(.worker == $w)][0]
        | row("Ready to merge"; (.unit | with_issue(held_issue)); sess($w); prcell($w);
              (if (.paused // null) != null then "checks passed; held by pause \(.paused)"
               elif .phase == "held" then "checks passed; merge held by your direction" else "checks passed, ready to merge" end);
              ($next[$w] // "merge \($i + 1) of \($mo | length)"))),
      ($h[] | select(.worker as $w | $bk | index($w) != null) | .worker as $w
        | ($backing[$w] // null) as $bq
        | row("Blocked on you"; (.unit | with_issue(held_issue)); sess($w); prcell($w);
              (if $bq == null then "blocked"
               elif ($bq.met // false) then "met-pending-withdraw; question `\($bq.question)` was last found met"
               elif ($bq.question // null) != null then "blocked; question `\($bq.question)`"
               else "blocked; not yet backed (\($bq.why))" end);
              $blocked[$w]; [$called[$w] // empty, ($bq // {}).question // empty, ($bq // {}).key // empty])),
      # An entry held by a question has no Recommendation: its options are
      # held by koto. The cell gives koto'"'"'s wording when the read brought it
      # (shirabe#2333), else names the question rather than print an empty
      # option (shirabe#2306). Any other entry needs both. A question koto
      # shows closed waits on nobody, and has its row under Ongoing below.
      ($dec[] | select(.state == "escalated" and .target == "a person" and (qclosed | not))
        | qid as $qid
        | (if kok then (.koto.wording // null) else null end) as $w
        | (((.recommendation // "") | test("^\\s*$")) | not) as $hasrec
        | (((.reason // "") | test("^\\s*$")) | not) as $hasreason
        | if $qid == null and (($hasrec and $hasreason) | not)
          then error("decision \(.decision): a decision row needs its recommendation and reason") else . end
        | row("Blocked on you"; .question; "N/A"; "N/A";
              ("decide" + (if qunread then "; " + unread_note(.koto) else "" end));
              (if ($w | type) == "object" and ($w.recommendation | type) == "string" and ($w.reason | type) == "string" then
                 "recommended: \($w.recommendation), because \($w.reason)"
               elif ($w | type) == "object" and ($w.need | type) == "string" and ($w.needed | type) == "string" then
                 "needed (\($w.need)): \($w.needed)"
               else
                 (if $hasrec then "recommended: \(.recommendation)" else "options and recommendation in question `\($qid)`" end)
                 + (if $hasreason then ", because \(.reason)" else "" end)
               end); qex)),
      ($h[] | select((.parked != true) and (.worker as $w | $bk | index($w) == null)) | .worker as $w
        | row("Ongoing"; (.unit | with_issue(held_issue)); sess($w); prcell($w);
              ({"dispatching": "dispatching", "dispatch-failed": "dispatch failed", "stranded": "stranded"}[.dispatch_status]
               // (if (.route // null) == "off-path" then "ended outside the run" else null end)
               // (if .merged == true then "merged" else null end)
               // (if (.paused // null) != null then "paused (\(.paused))" else null end)
               // {"scoping": "scoping", "scoping-ahead": "scoping ahead", "executing": "executing", "held": "held"}[.phase] // (.phase // "N/A"));
              ($next[$w] // (if .dispatch_status == "dispatch-failed" then "redispatch or escalate"
                             elif .dispatch_status == "stranded" then "dispatch its unit again under a new topic"
                             elif (.route // null) == "off-path" then "send it through the off-path event"
                             elif .merged == true then "tear down its worker"
                             elif .phase == "scoping-ahead" then "its execution is sent when its blocker lands"
                             else "report at its next checkpoint" end)))),
      # Decisions nobody but a coordinator is asked: the reader is asked nothing.
      ($dec[] | select(.state == "escalated" and .target != "a person" and (qclosed | not))
        | row("Ongoing"; .question; "N/A"; "N/A"; "with `\(.target | sub("^coordinator "; ""))` for a decision"; "N/A"; qex)),
      # A question koto shows closed waits on nobody: the record settles its
      # entry at its next decision step (reconcile-report.sh'"'"'s words).
      ($dec[] | select(qclosed)
        | row("Ongoing"; .question; "N/A"; "N/A";
              ("closed in koto" + (if (.koto.outcome // "") != "" then " (" + .koto.outcome + ")" else "" end));
              "the record settles it at its next decision step"; qex)),
      ($dec[] | select((.state == "proposed" or .state == "coordinator-verdict") and (qclosed | not))
        | row("Ongoing"; .question; "N/A"; "N/A";
              (if .verdict == "hold" then "with me for a verdict, waiting on \(.reason)" else "with me for a verdict" end); "N/A"; qex)),
      # A unit whose work landed and whose verdict is owed: the verdict is work
      # the coordinator does at its next pass, so the unit is neither queued
      # nor ready to assign.
      ($owed[] | row("Ongoing"; unitname; "N/A"; "N/A"; "landed, verdict owed";
                     ($next[.unit] // "its verdict is given at the next pass"))),
      ($queue | to_entries[] | .key as $i | .value
        | row("Waiting to be assigned"; unitname; "N/A"; "N/A";
              (if (.unit as $x | $unpaired | index($x)) != null then "unpaired: no issue recorded"
               elif .blocked then "waits on \(.blocked_by | map("feature \(.)") | join(", "))"
               elif (.claim // null) == "unreadable" then "claim unreadable"
               elif (.awaiting // null) != null then "waits on decision \(.awaiting)"
               elif (.follow_up // null) != null then "scoping landed in \(.follow_up.after)"
               else "ready to assign" end);
              ($next[.unit] // (if (.unit as $x | $unpaired | index($x)) != null then "pair it with roadmap-issues.sh ensure"
                                elif (.paused // null) != null then "held by pause \(.paused)"
                                elif (.claim // null) == "unreadable" then "its claim is read again at the next pass"
                                elif (.awaiting // null) != null then "parked until the decision is settled"
                                elif (.follow_up // null) != null then "its execution: \(.follow_up.next)"
                                else "assigned as the cap frees, \($i + 1) of \($queue | length) in line" end)))),
      # The manager'"'"'s own workers no holding names, below the table: each
      # by its session name, else its instance name, a value out of its
      # shape not shown. Display only.
      ($orphans | if length > 0 then "",
          "Workers of this run no holding names: "
          + ([.[] | objects | ({session_name, instance_name} | identity_clean) | (.session_name // .instance_name)
              | if . == null then "one with no session name" else "`\(.)`" end] | join(", "))
        else empty end)
' "$F" 2> "$T") || {
    WHY=$(sed -n 's/^jq: error ([^)]*): //p' "$T" | head -1)
    echo "$PROG: refused: ${WHY:-the input is not the pick facts}" >&2; exit 65
}
printf '%s\n' "$OUT"
