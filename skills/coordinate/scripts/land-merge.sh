#!/usr/bin/env bash
# land-merge.sh -- agent-run from land_merge: merge the verified head, and
# only that, through skills/execute/scripts/merge-exec.sh.
#
# Usage: land-merge.sh --session S [--repo R]
#
# Before anything is merged, in order, each refusal exiting 10 with nothing
# merged (4b exits 12):
#   1. provenance: coord-log.sh provenance (the session came from this
#      plugin's coordinate.md);
#   2. no directed transition anywhere in the run (coord-log.sh
#      directed-since 0), since before koto 0.14.0 `koto next --to` skipped gates (koto#251),
#      but one the run's opener made citing its own recorded decision on its
#      escalation target's answer (--cited);
#   3. the check's own capture, read from the log here, never taken as an
#      argument: LAND, sealed at the latest entry into land, reading
#      `permit <pr> <sha>`;
#   4. the merge posture, read fresh now (board-lib.sh's bl_merge_posture,
#      where the fresh read decides and the start's read counts only for a
#      fresh unread on the posture_ask path), must be permit. A hook that matches
#      the typed command never sees a script that merges inside itself, so
#      this asks the posture the question the hook would have answered.
#   4a. the record's holds on the pull request, re-read live
#      (board-lib.sh's bl_holds_on): every one met. A hold recorded after
#      the land check stops the merge here;
#   4b. the record's pauses, re-read live (board-lib.sh's
#      bl_pauses_on): none holds the pull request's unit. A pause written
#      after the land check stops the merge here, with its own exit code, 12,
#      so the coordinator submits `merge: paused` and the worker is re-briefed
#      to report again at the resume
#      (docs/designs/current/DESIGN-coordinate-paused-state.md, Decision 1);
#   5. the squash message: scripts/lib/squash-message.sh over the pull
#      request's live title and body (gh pr view --json title,body) must
#      build, so the commit carries Part 1 and never the reviewer context
#      below it;
#   6. the run's fence, last: a run another session has taken over
#      (coord-log.sh fence) merges nothing. A successor that takes over
#      between the land check and this script has the merge to make or not.
# Then it runs merge-exec.sh <repo> <pr> <sha> <message-file>, which
# recomputes its own verdict and merges with --match-head-commit <sha>, so
# GitHub refuses a head that moved after the check, and with the message as
# --subject and --body-file. This script never calls `gh pr merge` itself.
#
# The repository: the one the record's Holdings row for #<pr> links. --repo
# overrides it, for tests.
# merge-exec.sh is always the sibling skill's, found from this script's own
# directory; nothing in the environment can name another one.
#
# Once merge-exec.sh reports merge-called, or a run again finds the merge
# already made (below), one `landed` event goes through
# scripts/emit-event.sh (docs/designs/DESIGN-fleet-cost-emit.md), run as a
# child whose output and status are ignored: the pull request, this session,
# the scope slug its name carries, and the topic and request of the Holdings
# row linking the pull request, taken from the holdings the repository lookup
# already read (none with --repo). A field the script doesn't have is left
# out; nothing is sent for a merge that didn't happen. coord/land_merge.json
# keeps which merge's event went out ({landed: "<repo>#<pr>", sha}). It is
# written after the event, so a run cut between the two sends the event again
# when run again: an event may go out twice, never not at all.
#
# Run again after a cut: when merge-exec.sh finds the pull request already
# merged, its state and head are read from GitHub. Merged at the verified head,
# it has landed: `already-merged:<sha>` is printed, the event is sent unless
# coord/land_merge.json says it was, and nothing is merged twice. Checks 4 to 5
# ask the same before they refuse: each guards making a merge, so a posture, a
# hold, a pause or a body that changed after the cut says nothing about a merge
# already made. Such a run reports the merge and sends its event, and does
# nothing else past the pause or hold. Only a run about to be refused pays for
# that read. Merged at any other commit, or with a state that can't be read,
# the refusal stands. A run another session has taken over since the cut prints
# no `already-merged` line and sends no event: the fence is read first.
#
# Nothing is written before the merge call, so this can't tell the run's own
# merge from one somebody else made at the verified head. Both print
# `already-merged` and send the event: that head has landed either way.
#
# Exit codes: 0 merge-exec.sh reported merge-called (its line on stdout), or the
# pull request was already merged at the verified head (`already-merged:<sha>`);
# 10 refused; 11 merge-exec.sh refused or failed (its line, if any, on
# stdout); 12 refused because a pause holds the pull request (the pause on
# stderr); 64 usage.
set -uo pipefail

PROG=land-merge
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/board-lib.sh"
# The repository's one event helper, found the way merge-exec.sh is.
EMIT="$HERE/../../../scripts/emit-event.sh"

usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
refuse() { echo "$PROG: refused: $*" >&2; exit 10; }
SESSION= REPO=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        *) usage ;;
    esac
done
bl_session_ok "$SESSION" || usage
[ -z "$REPO" ] || bl_repo_ok "$REPO" || usage

bash "$HERE/coord-log.sh" provenance --session "$SESSION" >/dev/null 2>&1 \
    || refuse "the session's provenance doesn't check (coord-log.sh provenance)"
DIRECTED=$(bash "$HERE/coord-log.sh" directed-since --session "$SESSION" --from 0 --cited 2>/dev/null)
case $? in
    0) ;;
    1) refuse "the run has a directed transition ($(head -1 <<<"$DIRECTED")); restart the run" ;;
    *) refuse "the session log can't be read" ;;
esac

# capture_seq <NAME> <state>: the latest capture NAME, if its seal checks
# against the latest entry into <state> (coord-log.sh capture --state), as
# "<seq> <token>".
capture_seq() {
    local cap seal
    cap=$(bash "$HERE/coord-log.sh" capture --session "$SESSION" --name "$1" --state "$2" 2>/dev/null) || return 1
    case "$cap" in *' sealed:'*) ;; *) return 1 ;; esac
    seal=${cap##* sealed:}
    printf '%s %s\n' "${seal%%:*}" "${cap% sealed:*}"
}

WANT=permit
got=$(capture_seq LAND land) || refuse "land's capture is absent or stale (not sealed at the latest entry into land)"
TOKEN=${got#* }
set -f; set -- $TOKEN; set +f
if [ $# -ne 3 ] || [ "$1" != "$WANT" ] || ! bl_pr_ok "$2" || ! bl_sha_ok "$3"; then
    refuse "the capture reads [$TOKEN], not \`$WANT <pr> <sha>\`"
fi
PR=$2 SHA=$3

ROWS=""
if [ -z "$REPO" ]; then
    # The holdings this lookup reads are kept for the landed event's topic and
    # request, so the event needs no read of its own.
    ROWS=$(mktemp "${TMPDIR:-/tmp}/land-merge-rows.XXXXXX") || ROWS=""
    trap 'rm -f ${ROWS:+"$ROWS"}' EXIT
    REPO=$(bl_unit_repo "$SESSION" "$PR" "$ROWS") || refuse "can't tell pull request #$PR's repository from the record"
fi

MS=$(mktemp "${TMPDIR:-/tmp}/land-merge.XXXXXX") || refuse "no temporary file"
trap 'rm -f "$MS" "$MS".* ${ROWS:+"$ROWS"}' EXIT

# send_landed: the landed event (the header's), from what the run already
# holds. The topic and request come from the one Holdings row linking the pull
# request in this repository; the request is its leg's, none on the message
# path.
send_landed() {
    local topic="" rp="" req="" slug kv f
    f=()
    if [ -n "$ROWS" ] && [ -s "$ROWS" ]; then
        IFS=$'\037' read -r topic rp <<EOF
$(jq -r -L "$HERE" --arg n "$PR" --arg r "$REPO" 'include "state-schema";
    [.[]? | select((.pull_request // "" | pr_link | .number == $n and .repo == $r))]
    | if length == 1 then [.[0].worker, .[0].return_path] else ["", ""] end
    | map(if type == "string" and (test("[[:cntrl:]]") | not) then . else "" end) | join("\u001f")' "$ROWS" 2>/dev/null)
EOF
        rp=$(dc_rp_from_row "$rp")
        case "$rp" in message | '') ;; *) req=${rp%%:*} ;; esac
    fi
    slug=$(dc_scope_slug "$SESSION") || slug=""
    for kv in "unit.pr=github.com/$REPO#$PR" "unit.topic=$topic" "unit.scope_slug=$slug" \
        "unit.koto_session=$SESSION" "unit.request=$req"; do
        [ -n "${kv#*=}" ] && f+=("$kv")
    done
    bash "$EMIT" event --scope unit-cost --kind landed ${f[@]+"${f[@]}"} </dev/null >/dev/null 2>&1 || :
}

# SENT_KEY says which merge's event went out, so a run repeated after a cut
# skips the event once this key records it. It is written after the event: a
# cut between the two sends it twice, where the other order would lose it.
SENT_KEY=coord/land_merge.json
keep_sent() {
    jq -nc --arg p "$REPO#$PR" --arg s "$SHA" '{landed: $p, sha: $s}' >"$MS.sent" 2>/dev/null \
        && "$KOTO" context add "$SESSION" "$SENT_KEY" --from-file "$MS.sent" </dev/null >/dev/null 2>&1 || :
}
was_sent() {
    "$KOTO" context get "$SESSION" "$SENT_KEY" </dev/null 2>/dev/null \
        | jq -e --arg p "$REPO#$PR" --arg s "$SHA" '.landed == $p and .sha == $s' >/dev/null 2>&1
}
# landed_already: whether GitHub has the pull request merged at the verified
# head. A read that fails, or a merge at another head, is not that.
landed_already() {
    bl_gh "$MS.live" pr view "$PR" --repo "$REPO" --json state,headRefOid \
        && jq -e --arg s "$SHA" '.state == "MERGED" and .headRefOid == $s' "$MS.live" >/dev/null 2>&1
}
# report_landed: say the merge is made, send the event unless it went out, and
# exit 0.
report_landed() {
    printf 'already-merged:%s\n' "$SHA"
    was_sent || { send_landed; keep_sent; }
    exit 0
}
# read_fence: coord-log.sh fence's answer, 0 when another session has taken the
# run over (FENCE then names it), 1 when none has, anything else unread.
read_fence() {
    FENCE=$(bash "$HERE/coord-log.sh" fence --session "$SESSION" 2>/dev/null)
}
# landed_before_gate: called where a check that only guards making a merge is
# about to refuse. When the merge is already made and the run is still this
# session's, report it and exit; otherwise return, and the refusal stands.
landed_before_gate() {
    read_fence
    [ $? -eq 1 ] || return 0
    ! landed_already || report_landed
}
no_merge() { landed_before_gate; refuse "$@"; }

# The read's detail goes to AUTH for the authority record below. When no temp
# file can be made, AUTH is empty: bl_merge_posture then keeps no detail, the
# merge goes on, and the read just goes unrecorded.
AUTH=$(mktemp "${TMPDIR:-/tmp}/land-merge-authority.XXXXXX") || AUTH=""
P=$(bl_merge_posture "$SESSION" "$AUTH") || { [ -z "$AUTH" ] || rm -f "$AUTH"; no_merge "the posture re-read failed"; }
# What that read held and since when goes on the run's authority entries
# (authority-refresh.sh --from-detail, which asks niwa nothing more). A side
# record: its failure never changes the merge.
[ -z "$AUTH" ] || { bash "$HERE/authority-refresh.sh" --session "$SESSION" --from-detail "$AUTH" < /dev/null > /dev/null 2>&1; rm -f "$AUTH"; }
[ "$P" = permit ] || no_merge "the merge posture is $P now; hand the merge to the human"

# The holds, re-read now as the posture is: one recorded after the land check
# still stops the merge.
HOLDS=$(bl_holds_on "$SESSION" "$REPO" "$PR") || no_merge "the record's holds couldn't be re-read"
STANDING=$(printf '%s' "$HOLDS" | jq -r '[.[] | select(.state != "met") | "\(.hold) (\(.until), \(.state))"] | join(", ")')
[ -z "$STANDING" ] || no_merge "a hold stands on #$PR now: $STANDING; go back through verify"
# The pauses, re-read the same way; a merge can't be undone.
PD=$(mktemp -d "${TMPDIR:-/tmp}/land-merge-pauses.XXXXXX") || no_merge "no temporary directory"
rs_record_api "$PD/rec" "$SESSION" || { rm -rf "$PD"; no_merge "the record's pauses couldn't be re-read"; }
PAUSES=$(bl_pauses_on "$PD/rec" "$REPO" "$PR" "$SESSION") || { rm -rf "$PD"; no_merge "the record's pauses couldn't be re-read"; }
rm -rf "$PD"
PAUSED=$(printf '%s' "$PAUSES" | jq -r '.paused // empty')
if [ -n "$PAUSED" ]; then
    landed_before_gate
    echo "$PROG: paused: pause $PAUSED holds #$PR now ($(printf '%s' "$PAUSES" | jq -r --arg s "$PAUSED" '.pauses[] | select(.standing == $s) | "on \(.on), until \(.until)"')); submit merge: paused" >&2
    exit 12
fi

# The squash message, built again from the live title and Part 1, so the
# commit carries Part 1 and never the reviewer context below it.
bl_gh "$MS" pr view "$PR" --repo "$REPO" --json title,body || no_merge "the pull request's title and body couldn't be read"
jq -r '.body // ""' "$MS" > "$MS.body" || no_merge "the pull request's body couldn't be read"
bash "$HERE/../../../scripts/lib/squash-message.sh" --title "$(jq -r '.title // ""' "$MS")" "$MS.body" > "$MS.msg" \
    || no_merge "the squash message couldn't be built from the title and Part 1"

read_fence
case $? in
    1) ;;
    0) refuse "$(jq -r '.by' <<<"$FENCE") has taken the run over; stop, and merge nothing" ;;
    *) refuse "whether another session has taken the run over couldn't be read" ;;
esac
OUT=$(bash "$HERE/../../execute/scripts/merge-exec.sh" "$REPO" "$PR" "$SHA" "$MS.msg")
RC=$?
# A pull request already merged when this run asked: an earlier run of this
# state was cut after its merge call, or someone else merged it. At the
# verified head it has landed either way.
if [ "$RC" -eq 0 ] && [ "$OUT" = merge-refused:merged ] && landed_already; then
    report_landed
fi
[ -n "$OUT" ] && printf '%s\n' "$OUT"
if [ "$RC" -eq 0 ]; then
    case "$OUT" in merge-called:*) send_landed; keep_sent; exit 0 ;; esac
fi
echo "$PROG: merge-exec.sh exited $RC" >&2
exit 11
