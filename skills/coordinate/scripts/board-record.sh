#!/usr/bin/env bash
# board-record.sh -- the check action of verify_board: read the board at a
# pull request's head with board-verdict.sh, keep the full JSON as data in
# koto context key coord/board.json, and print one sealed verdict token for
# the state's gate (captured as VERIFIED).
#
# Usage: board-record.sh --session S [--pr N] [--repo R] [--no-seal]
#
# The pull request is the one report_facts found for the report being
# verified: the latest REPORT capture, sealed at the latest entry into
# report_facts, reading `holding <pr> <topic>`. A capture reading `holding
# none <topic>` (no pull request yet), or a missing, stale, unsealed or
# other-shaped one, gives `no-pr none none`; only a capture the log can't read
# exits 2. --pr overrides it (tests, or a caller that names the pull request).
# When the run's latest arrival came after that entry into report_facts (an
# arrival that carried no report, such as a director's lift message at the
# manager's director_hold; state-common.sh lib_unreported_arrival), the pull
# request is instead the one the Holdings row of that arrival's unit links,
# and its repository that link's; a unit with no such row, or a row with no
# pull request, gives `no-pr none none`.
#
# It refuses (exit 2, nothing read from GitHub) unless the session log shows
# the prediction: an evidence_submitted in state `verify` after the latest
# entry into `verify`. The board is read after the prediction, never before.
#
# The repository is the one the record's Holdings row for #N links
# (state-holding.sh --list); --repo overrides it, for tests.
#
# Token, sealed to the latest entry into verify_board:
#   verified <pr> <head>         the board is green at <head>, read from the
#                                checks, or from the Actions jobs and the
#                                commit's statuses where the token can't
#                                read checks, and the worker's review round,
#                                if it has one, parses (the round recorded
#                                in its session, else the one its report
#                                carried: board-lib.sh's
#                                bl_review_evidence; never the body); or
#                                the board's only red is jobs or required
#                                checks a settled decision accepts by name
#                                at this pull request and <head> (its
#                                Accepts lines, state-decision.sh --settle
#                                --accepts), and runs red through those jobs
#                                alone: coord/board.json then reads
#                                `verdict` verified, keeps the board's
#                                reasons, and names the entries and checks
#                                in `decision`
#   unevidenced <pr> none        the board is green but the review round is
#                                malformed (panel-evidence.sh):
#                                a panel claim with seats that can't be told
#                                apart never becomes a verified head; the
#                                parsed round is coord/board.json's
#                                `evidence` and its rule a reason coded
#                                `unevidenced` (that file's `verdict` stays
#                                the board's own, `verified`)
#   unverified <pr> none         the board failed
#   pending <pr> none            the board is still running; or, when the
#                                latest arrival was a `checks` tick, the
#                                board is green at a head other than the
#                                one coord/checks.json's pass covers
#                                (reason checks-head)
#   not-run <pr> none            a job at the head never ran (it completed
#                                red with no step: GitHub refused to start
#                                it, as for an account billing block), and
#                                nothing else failed or still runs: no
#                                verdict on the
#                                code, and not the worker's to fix; the
#                                reasons in coord/board.json say why
#   check-unreadable <pr> none   the board read, but a required check is one
#                                the token can't see (reason
#                                required-unreadable, and no other error): it
#                                may be another app's check run, so it is for
#                                a person who can see it, never for landing
#   board-unreadable <pr> none   the board or the record couldn't be read, or
#                                the read ran out of time: no verdict on the
#                                code
#   not-open <pr> none           the pull request is merged or closed
#   unlinked <pr> none           no single Holdings row links #<pr> (its
#                                holding was removed, two rows disagree, or
#                                the link is malformed), so its repository
#                                is unknown
#   no-pr none none              the report being verified names no pull
#                                request (classify_report doesn't send such
#                                a report here; this is the exit if one
#                                arrives anyway); its reason code is
#                                no-pull-request (`holding none`),
#                                not-a-holding (another verdict) or no-report
#                                (no capture sealed at report_facts' latest
#                                visit)
# (`board-unreadable`, not `unreadable`: the verdict table is one word list
# for every check state.)
# Only a verified token carries a head, so nothing downstream can land any
# other. Every token leaves verify_board, so one pull request whose board
# can't be read doesn't hold the run at this state. coord/board.json has
# board-verdict.sh's shape either way: its full JSON after a board read, and
# for board-unreadable, unlinked or no-pr reached without one, the same fields
# with only the reason set.
#
# --no-seal (tests): print the bare token and write no context key.
#
# Exit codes: 0 a token printed; 2 refused (no prediction), the report capture
# couldn't be read, board-verdict.sh failed, or a write failed; 64 usage.
set -uo pipefail

PROG=board-record
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/board-lib.sh"

usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
SESSION= PR= REPO= NO_SEAL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --pr) [ $# -ge 2 ] || usage; PR=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --no-seal) NO_SEAL=1; shift ;;
        *) usage ;;
    esac
done
bl_session_ok "$SESSION" || usage
[ -z "$PR" ] || bl_pr_ok "$PR" || usage
[ -z "$REPO" ] || bl_repo_ok "$REPO" || usage

no_prediction() {
    echo "$PROG: refused: the log shows no prediction submitted since the latest arrival at verify" >&2
    exit 2
}
ENT=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state verify 2>/dev/null)
case $? in
    0) ;;
    1) no_prediction ;;
    *) echo "$PROG: no readable log for $SESSION" >&2; exit 2 ;;
esac
bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state verify --after "${ENT%% *}" >/dev/null 2>&1 || no_prediction

T=$(mktemp "${TMPDIR:-/tmp}/board-record.XXXXXX") || exit 2
trap 'rm -rf "$T" "$T".*' EXIT
# One record read for the step: both Holdings listings below come from one
# read of that section (state-read.sh rs_once_begin; shirabe#1315).
rs_once_begin "$T.once" holdings || exit 2
# stopped <word> <code> <detail> [<pr>]: a verdict with no board read behind
# it, written in board-verdict.sh's shape (nothing read: no head, source,
# state, jobs or required set) so coord/board.json has one shape. The token's
# pull request is <pr>, else $PR.
stopped() {
    jq -nc --arg v "$1" --arg c "$2" --arg d "$3" \
        '{verdict: $v, head: null, source: null, pr_state: null, merge_state: null,
          reasons: [{code: $c, detail: $d}], skipped: [], superseded: [], required: [],
          counts: {runs: 0, jobs: 0, jobs_ran: 0, required: 0}, notes: []}' > "$T"
    TOKEN="$1 ${4:-$PR} none"
}

TOKEN=
# no_pr <code> <detail>: nothing to verify. The state leaves on a sealed
# verdict rather than failing its action on every tick, since what it read
# (report_facts' sealed capture) can't change while the run stays here.
no_pr() { stopped no-pr "$1" "$2" none; }
# An arrival that carried no report (state-common.sh lib_unreported_arrival):
# the pull request and its repository are the ones its unit's holding links,
# since report_facts' capture is an older report's.
CHECKS_BIND=0
if [ -z "$PR" ] && lib_unreported_arrival; then
    [ "$ARRIVAL_EVENT" != checks ] || CHECKS_BIND=1
    if ! bl_topic_ok "$ARRIVAL_UNIT"; then
        no_pr no-unit "the latest arrival names no unit, and no report since it names a pull request"
    else
        ROWS=$(bash "$HERE/state-holding.sh" --session "$SESSION" --list) || { echo "$PROG: the record's holdings could not be read" >&2; exit 2; }
        LINK=$(printf '%s' "$ROWS" | jq -r --arg t "$ARRIVAL_UNIT" '[.[]? | select(.worker == $t) | .pull_request // ""] | if length == 1 then .[0] else "" end') \
            || { echo "$PROG: the holdings list is not JSON" >&2; exit 2; }
        if lib_pr_link "$LINK" && bl_pr_ok "$LINK_NUM" && bl_repo_ok "$LINK_REPO"; then
            PR=$LINK_NUM
            [ -n "$REPO" ] || REPO=$LINK_REPO
        else
            no_pr no-pull-request "the holding for $ARRIVAL_UNIT links no pull request to verify"
        fi
    fi
fi
if [ -z "$PR" ] && [ -z "$TOKEN" ]; then
    REP=$(bl_capture "$SESSION" REPORT report_facts)
    case $? in
        0) set -f; set -- $REP; set +f
           if [ $# -ne 3 ] || [ "$1" != holding ] || ! bl_topic_ok "$3"; then
               no_pr not-a-holding "the report capture reads [$REP], not a holding with a pull request"
           elif [ "$2" = none ]; then
               no_pr no-pull-request "the holding for $3 has no pull request to verify yet"
           elif bl_pr_ok "$2"; then
               PR=$2
           else
               no_pr not-a-holding "the report capture names [$2], not a pull request"
           fi ;;
        1) no_pr no-report "no valid REPORT capture from the latest entry into report_facts" ;;
        *) echo "$PROG: the REPORT capture could not be read" >&2; exit 2 ;;
    esac
fi
if [ -z "$TOKEN" ] && [ -z "$REPO" ]; then
    REPO=$(bl_unit_repo "$SESSION" "$PR")
    case $? in
        0) ;;
        1) stopped unlinked no-holding "no holding in the record links pull request #$PR (it may have been removed), so its repository is unknown" ;;
        3) stopped unlinked several-holdings "holdings link pull request #$PR in more than one repository, so it can't be told which" ;;
        4) stopped unlinked bad-link "the holding linking pull request #$PR names a repository that isn't owner/repo" ;;
        *) stopped board-unreadable record-read "the record's holdings could not be read" ;;
    esac
fi

if [ -z "$TOKEN" ]; then
    bash "$HERE/board-verdict.sh" --repo "$REPO" --pr "$PR" > "$T" || { echo "$PROG: board-verdict.sh failed" >&2; exit 2; }
    V=$(jq -r '.verdict // ""' "$T")
    H=$(jq -r '.head // ""' "$T")
    case "$V" in
        verified) bl_sha_ok "$H" || { echo "$PROG: verified without a head" >&2; exit 2; }
                  TOKEN="verified $PR $H" ;;
        unverified|pending|not-run) TOKEN="$V $PR none" ;;
        error:pr-state) TOKEN="not-open $PR none" ;;
        # A board whose only error is a required check the token can't see
        # read fine otherwise: nothing to retry, so it is a person's to settle.
        error:board-read)
            if jq -e '[.reasons[] | select(.code | IN("read-failed", "required-set-unreadable", "deadline", "jobs-unread", "required-unreadable"))]
                      | length > 0 and all(.code == "required-unreadable")' "$T" >/dev/null 2>&1; then
                TOKEN="check-unreadable $PR none"
            else
                TOKEN="board-unreadable $PR none"
            fi ;;
        error:deadline) TOKEN="board-unreadable $PR none" ;;
        *) echo "$PROG: board-verdict.sh printed the verdict [$V]" >&2; exit 2 ;;
    esac
fi
# A red board a settled decision accepts (shirabe#2413): every reason is a red
# job or required check that a settled entry's Accepts line names at this pull
# request and this head, or a run concluded red by such jobs alone. The token
# is then verified at the board's head, and coord/board.json keeps the board's
# reasons with `verdict` verified and `decision` naming the entries and the
# checks they accepted. Any other reason (a dirty merge state, an empty board,
# a job with no runner or no step that succeeded, a startup failure, a
# required check missing) leaves it unverified, and so does a decisions list
# that can't be read. A red run counts only beside a red job of the same run,
# which is the job it went red through; a red run with no red job listed stays
# unverified. The Accepts line shape is state-schema.jq's re_accepts_line,
# written by state-decision.sh --settle --accepts; this only matches the
# `#<pr> <head> ` prefix and takes the rest as the check's name. jq exits 4
# when the board isn't accepted; any other failure is said on stderr and the
# board stays unverified.
case "$TOKEN" in
    unverified\ *)
        if bl_sha_ok "${H:-}" && DEC=$(bash "$HERE/state-decision.sh" --session "$SESSION" --list 2>/dev/null) \
           && { jq --argjson d "$DEC" --arg pr "$PR" --arg h "$H" -e '
                [($d.entries // [])[] | select(.state == "settled") | .decision as $n
                 | (.accepts // "") | split("\n")[] | select(startswith("#\($pr) \($h) "))
                 | {n: $n, check: sub("^#[0-9]+ [0-9a-f]+ "; "")}] as $m
                | ($m | map(.check) | unique) as $acc
                | (.reasons // []) as $r
                | [$r[] | select(.code == "job-conclusion" or .code == "required-conclusion") | .name] as $red
                | if ($r | length) > 0 and ($m | length) > 0
                     and all($r[]; ((.code == "job-conclusion" or .code == "required-conclusion")
                                    and (.name as $x | $acc | index($x)) != null)
                                   or (.code == "run-conclusion"
                                       and (.run as $id | any($r[]; .code == "job-conclusion" and .run == $id))))
                  then .verdict = "verified"
                       | .decision = {entries: ([$m[] | select(.check as $c | $red | index($c)) | .n] | unique),
                                      accepted: ($red | unique)}
                  else empty end' "$T" > "$T.d" 2>"$T.e"; } \
           || { rc=$?; [ "$rc" -eq 4 ] || [ ! -s "$T.e" ] || echo "$PROG: reading the decisions' Accepts failed (jq exit $rc): $(head -c 300 "$T.e")" >&2; rm -f "$T.d" "$T.e"; false; }; then
            rm -f "$T.e"
            mv "$T.d" "$T"
            TOKEN="verified $PR $H"
        fi ;;
esac
# A pass the wait's watcher saw (the latest arrival a `checks` tick,
# checks_facts reading passed-ready; docs/designs/current/DESIGN-cf1-manager-wait.md)
# is verified only at the head checks_facts read: coord/checks.json must name
# this unit, this pull request and the board's head. Anything else reads
# pending, back to wait, never verified, so the land step can't take a head
# the passing checks didn't cover; the watcher's next read finds the new
# head's finish.
case "$TOKEN" in
    verified\ *)
        if [ "$CHECKS_BIND" = 1 ]; then
            CK=$("$KOTO" context get "$SESSION" coord/checks.json </dev/null 2> "$T.ck") || CK=
            if ! printf '%s' "$CK" | jq -e --arg u "$ARRIVAL_UNIT" --arg pr "$PR" --arg h "$H" \
                    '.verdict == "passed-ready" and .unit == $u and (.number | tostring) == $pr and .head == $h' >/dev/null 2>&1; then
                WHY="the board is green at $H, which is not the head coord/checks.json's passing checks cover"
                [ -n "$CK" ] || [ ! -s "$T.ck" ] || WHY="$WHY (coord/checks.json could not be read: $(lib_scrub < "$T.ck"))"
                jq --arg d "$WHY" \
                    '.reasons += [{code: "checks-head", detail: $d}]' "$T" > "$T.c" && mv "$T.c" "$T"
                TOKEN="pending $PR none"
            fi
        fi ;;
esac
# A green board with a malformed review round (the one the worker recorded in
# its session, else the one its report carried; board-lib.sh's
# bl_review_evidence) is a panel claim the land step can't read, seats that
# can't be told apart included: no verified head is recorded on it. No round
# yet is fine here; land refuses it later.
# docs/designs/current/DESIGN-coordinate-merge-policy.md, Decision 1.
case "$TOKEN" in
    verified\ *)
        EV=$(bl_review_evidence "$SESSION" "$REPO" "$PR") || EV=
        case "$(printf '%s' "$EV" | jq -r '.status // ""')" in
            ok|absent) ;;
            malformed)
                jq --argjson e "$EV" '.reasons += [{code: "unevidenced", detail: ((if $e.source == "session" then "the review round recorded in the worker'"'"'s session is malformed: " else "the review round the worker'"'"'s report carried is malformed: " end) + $e.reason)}] | .evidence = $e' "$T" > "$T.e" && mv "$T.e" "$T"
                TOKEN="unevidenced $PR none" ;;
            *) echo "$PROG: the review round couldn't be read" >&2; exit 2 ;;
        esac ;;
esac
case "$TOKEN" in
    verified\ *|unverified\ *|pending\ *) ;;
    *) echo "$PROG: $TOKEN: $(jq -c '[.reasons[]? | .code + (if .detail then ": " + .detail else "" end)]' "$T")" >&2 ;;
esac

if [ "$NO_SEAL" = 0 ]; then
    "$KOTO" context add "$SESSION" coord/board.json --from-file "$T" >/dev/null || {
        echo "$PROG: could not write coord/board.json" >&2; exit 2; }
fi
bl_seal "$SESSION" verify_board "$TOKEN" "$NO_SEAL" || exit 2
