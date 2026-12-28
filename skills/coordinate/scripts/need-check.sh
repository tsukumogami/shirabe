#!/usr/bin/env bash
# need-check.sh -- the check action of state surface_check: what a blocked
# worker needs from a person, in one of the closed need kinds, never a
# decision in free text.
#
# Usage: need-check.sh --session S
#
# Reads the `need` field of the latest evidence submitted at the state this
# visit was entered from (coord-log.sh entry and evidence), never an
# argument: surface, or classify_report when a blocked report was resolved
# `own_grant` there, naming the step it waits on. A need is one of the closed
# kinds need-lib.sh reads: credential <name>, access <owner>/<repo>, or
# reserved-step <merge|release|close|teardown> <link>, reserved-step
# transition <session> <state> (a wedged run's way forward, naming the state
# it skips) or reserved-step host <absolute path> (a host change teardown
# refused). need-lib.sh also parses
# reserved-step force-push <pull request>, and this script always refuses it
# (below).
# It is refused when it is none of these, when its argument is anything but
# what the kind takes, or when its argument matches the decision phrasing
# list (phrasing-lib.sh): a choice goes to decision_raise, never into a need.
# An accepted need is worded for the progress table's cell and stored in the
# context key coord/need.json ({kind, argument, cell, routed_by?, cause?,
# question? or unbacked? or dropped?}) with coord-log.sh seal --file --key.
#
# A teardown may name a comment on a pull request or an issue
# (https://github.com/<o>/<r>/(pull|issues)/<n>#issuecomment-<n>), the
# worker's handoff when it has no branch or issue of its own. The comment's
# repository must be in the run's scope: the host repository (the session's
# HOST_REPO) or the Repo of one of the record's Holdings rows
# (state-common.sh lib_in_scope). A comment anywhere else is refused, and so
# is one outside the host when the Holdings can't be read. The link decides
# this, never a token or an account name.
#
# A need a person is asked to act on (every need but a step routed to a
# dispatcher or by reports-to, below) is raised in the question queue with
# need-raise.sh, under the need's own key, so /shirabe:pending lists what the
# progress table's row says, and raising it again reuses its question. The
# stored need names it as `question`. A raise that fails doesn't refuse the
# need: it is stored with `unbacked` saying why, and the table marks the row.
#
# A force push is never a need: `reserved-step force-push <pull request>` is
# refused whatever the grant answers, niwa absent included. The force push a
# session takes is to a pull request's branch that the session created and
# pushed, in the pull request's own repository (not a fork's), not
# protected, with --force-with-lease naming the commit the session last
# pushed there; the session whose branch it is pushes it. When a workspace
# hook stops that push, the stop goes in the next report to the escalation
# target as a report item (report-item.sh add --kind hook-stop --step
# force-push --message-file), with the hook's message read from a file,
# never to a person as a need. Any other force push is no step this run
# takes, and wasn't a need before either (an unknown step was refused).
#
# A need's condition is checked again at the moment it would be shown: for a
# raised need, need-raise.sh's own check before it raises; for a routed one,
# `shirabe question recheck --need` here (SHIRABE_BIN when set), bounded by
# NEED_RECHECK_SECONDS (8). A need found met is dropped: nothing is raised or
# routed, and the stored need carries `dropped: "condition met: <what the
# check found>"`, one line with no control or format character, at most 200
# characters. A check that fails, times out or names nothing doesn't drop the
# need.
#
# Who a reserved merge, close, release or teardown goes to follows the
# coordinator's own grant, read fresh at this step: posture-read.sh
# --session S --no-seal --detail (NEED_CHECK_POSTURE_READ names another
# reader, for tests), bounded by NEED_POSTURE_SECONDS (15). Its grant_check
# is niwa's `niwa authority check` answer. The read, whatever it left, is
# recorded on the run's authority entries and baseline with
# authority-refresh.sh --from-detail, which asks niwa nothing more, so the
# close and release reads made here reach record/authority.jsonl at no
# extra read (bounded by NEED_RECORD_SECONDS, 4, and the budget; a record
# that fails changes nothing here). When the read fails, times out or
# leaves no detail, the latest read the baseline records,
# coord/authority_read.json, is read instead, to route the need only: a
# narrowing since that read isn't in it, so it never refuses one. Its
# latest read maps onto the routing below: `bound` is a bound answer whose
# dispatcher is the accepted read's parent, failed or skipped is a lookup
# with no answer, and any other answered state is that answer. With no
# baseline (a run in flight from before it, that hasn't read since), or one
# that can't be read, a merge, close or release is reserved for a person
# and the cell says so (`..., reserved for a person (no authority baseline
# is recorded yet)`); nothing is refused on it. The start read sealed in
# coord/posture.json is no longer read here.
#
# A close is read for the operation it runs, since the workspace's gate
# table can deny one and not the other: a target that is an issue's link
# passes --operation issue-close, one that is a pull request's link
# --operation pr-close. `<owner>/<repo>#<n>` and `#<n>` don't say which, so
# they are read with neither; when the grant then permits the close but the
# table denies one of the two, the need is refused, asking for the full link.
#
# A step the gate table denies (its verdict's source is `gate-table`: the
# operation denied, or the table unreadable) is reserved for a person
# whatever the grant answers, since no coordinator's grant lets it through:
# the cell ends `(held by the gate table: <why>)`, the question carries it,
# and it is never the session's own step. Any other merge, close or release a
# fresh read doesn't permit keeps its seat below, and the report item and the
# stored need's `cause` say what held it, in the words merge-order-entry.sh
# uses (`held by the grant: ...`, `held by a narrowing row: ...`, `held by a
# workspace rule: ...`, `held by the workspace's settings: ...`). A merge,
# close or release routed because niwa gave no answer has `the grant lookup
# failed` or `the grant lookup was skipped` as its `cause`, and none with
# niwa absent.
#
# A teardown is read for the worker it tears down. Its need names a link;
# the teardown verdict sealed for this session (teardown-handoff.sh read;
# NEED_CHECK_HANDOFF_READ names another reader, for tests), bounded by
# NEED_TEARDOWN_SECONDS (4), names the worker it is ready for. When that
# verdict reads ready, names a well-formed `dispatch <id>`, and the need's
# link is the verdict's `handoff` comment or one of its `pr` lines (as a
# github.com pull request link, <owner>/<repo>#<n>, or #<n> in the run's host
# repository, read from `coord-log.sh vars` under the same bound;
# NEED_CHECK_COORD_LOG names another reader, for tests), the fresh read is made with `--teardown-of <id>`, and
# posture-read.sh's own-worker teardown rule decides it: under a bound answer
# a teardown of a worker this session dispatched, its handoff written, reads
# `permit` from the grant and is refused below like a held merge. Any other
# case (no verdict, a refusal, another worker's link, a read that fails or
# runs past its bound) makes the fresh read without the flag, so the
# teardown is routed as before and never refused on it.
#
# The time budget. koto runs this script as surface_check's default action,
# under its 30-second limit for an ordinary action, and kills it there,
# leaving no verdict. So the reads that can run long share one budget,
# NEED_CHECK_BUDGET_SECONDS (24), counted from the script's start: the
# teardown verdict read, the fresh posture read, its record, the raise
# (need-raise.sh, NEED_RAISE_SECONDS, 10) and the recheck. Each is bounded
# by its own seconds or by what the budget has left after keeping what
# comes after it, whichever is less. The fresh posture read keeps the recheck's seconds
# and 2 more for the writes that follow; the verdict read, which runs
# before the fresh read, keeps those and FRESH_FLOOR (2) more, so it never
# leaves the fresh read it decides nothing to run in; the recheck and the
# raise keep only the 2 for the writes, and the record keeps what the
# fresh read keeps. One with no second left isn't run, and counts as one
# that failed: a fresh read that doesn't run leaves the baseline's latest
# read, which never refuses, and records nothing; a record that doesn't run
# leaves the read unrecorded; a verdict read that doesn't run
# leaves the teardown routed; a raise that doesn't run leaves the need
# unbacked; a recheck that doesn't run drops nothing.
#
#   gate-table deny  (a fresh read, whatever the state) a person's, naming
#                    the table, as above.
#   bound            A step the grant holds is the session's own: its verdict
#                    in the fresh read's detail is `permit` with source
#                    `grant` (the grant entry merge-pr, close-issue or
#                    cut-release, or for a teardown the own-worker teardown
#                    rule, read for its worker as above). Such a need is
#                    refused as the session's own step, sealed `own-step`,
#                    its reason naming the grant, and nothing is shown to a
#                    person: the coordinator takes the step. Any
#                    other step goes to the escalation target, the
#                    coordinator that dispatched this one: the cell names that
#                    dispatcher's instance (grant_check.parent.instance,
#                    `<step> <link>, for dispatcher <instance>`), or `for the
#                    dispatcher` when the answer names no instance.
#   no parent        (a bound answer with no `parent`: a session started
#                    with none) its escalation target is a person, worded
#                    and raised as under not-dispatched, below.
#   not-dispatched   (an answered lookup) nothing dispatched this coordinator,
#                    so its escalation target is the person who started it:
#                    `<step> <link>, for the person who started this run`,
#                    raised in the question queue like any person's need.
#   no answer        (skipped, niwa absent included, or failed;
#                    shirabe#1744) the record's Run
#                    `reports-to` row says whom the coordinator reports to: a
#                    merge, close or release goes to the name it holds
#                    (`<step> <link>, for <name> (reports-to)`), and the
#                    stored need carries `routed_by: reports-to`. With no
#                    reports-to row with a name, or for a teardown, the step
#                    is reserved for a person as before; when the lookup was
#                    skipped or failed with niwa present, the cell says so
#                    (`..., reserved for a person (the grant lookup was
#                    skipped)`).
#   anything else    (record-unusable) reserved for a person, as before.
#
# A gate's refusal is never a need. A reserved merge, close, release or
# teardown whose step and target match a `gate-refusal` report item (a step
# the parent directed that a workspace gate refused, report-item.sh add
# --kind gate-refusal) is refused before any read: it goes to the parent in
# the next report with the gate's message, and the session makes no other
# attempt at the same result. The match lasts as long as the item: once the
# report has gone and report-item.sh clear removed it, making no other attempt
# is the session's own to keep (coordinate.md's directive says so).
#
# A step routed to the escalation target under an answered lookup (bound or
# not-dispatched) is also put in the coordinator's next report to that
# target: report-item.sh add, kind `need`, its message the cell, `--for` the
# seat chosen here (`dispatcher <instance>`, `the dispatcher` or `the person
# who started this run`). A wedged run's
# way forward (transition) is routed as a teardown is: no grant entry holds
# it, so it is never refused as held, and its escalation target decides it.
# A host change is the workspace's, not the grant's, and stays reserved for a
# person whatever the grant answers.
#
# Verdicts (sealed to this visit): `accepted <kind> keyseal:<seq>:<sha256>`,
# `own-step` (a held step or a force push: the session's own, never a need),
# or `refused`. Exit codes: 0 a verdict was printed; 2 a read failed; 64 usage.
set -uo pipefail

PROG=need-check
HERE=$(cd "$(dirname "$0")" && pwd)
KOTO=${KOTO_BIN:-koto}
SESSION=
usage() { sed -n '/^# Usage:/,/^# Reads the/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
. "$HERE/phrasing-lib.sh"
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
die2() { echo "$PROG: $*" >&2; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/need-check.XXXXXX") || die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
seal() { bash "$HERE/coord-log.sh" seal --session "$SESSION" --state surface_check --token "$1" || die2 "cannot seal the verdict"; exit 0; }
refuse() { echo "$PROG: refused: $*" >&2; seal refused; }
# own_step: refused as a need because the step is this session's own; sealed
# `own-step`, which surface_check routes back to wait with nothing raised.
own_step() { echo "$PROG: refused: $*" >&2; seal own-step; }
# reports_to_name: the name in the record's Run reports-to row (`<name> at
# <address>`, or the name alone), read in a subshell so the record reader's
# globals stay out of this script; empty, or non-zero, when it can't be read.
reports_to_name() {
    (
        # shellcheck source=state-common.sh
        . "$HERE/state-common.sh" > /dev/null 2>&1 || exit 2
        rs_record_api "$T/rec.json" "$SESSION" run 2> /dev/null || exit 2
        row=$(jq -r '[(.run // [])[] | select(.key == "reports-to") | .value][0] // "" | strings' "$T/rec.json") || exit 2
        printf '%s\n' "${row%% at *}"
    )
}
# in_scope <owner/repo>: 0 when the repository is the run's host or the Repo
# of a Holdings row (lib_in_scope), 1 when it is neither, 2 when the host or,
# for a repository other than the host, the Holdings can't be read. In a
# subshell, as reports_to_name.
in_scope() {
    (
        # shellcheck source=state-common.sh
        . "$HERE/state-common.sh" > /dev/null 2>&1 || exit 2
        REPO=$(bash "$HERE/coord-log.sh" vars --session "$SESSION" 2> /dev/null | jq -r '.HOST_REPO // ""') || exit 2
        [[ $REPO =~ $RE_REPO ]] || exit 2
        printf '[]' > "$T/none.json"
        lib_in_scope "$1" "$T/none.json" 2> /dev/null && exit 0
        rs_record_api "$T/scope.json" "$SESSION" holdings 2> /dev/null || exit 2
        jq '.holdings // []' "$T/scope.json" > "$T/holdings.json" 2> /dev/null || exit 2
        lib_in_scope "$1" "$T/holdings.json" 2> /dev/null && exit 0
        exit 1
    )
}
# The time budget (the header's). BUDGET_START is the script's start;
# within <own seconds> <seconds to keep> prints the bound for the next read:
# its own seconds, or what the budget has left after keeping the given
# seconds for what comes later, whichever is less; 0 when nothing is left.
BUDGET_START=$SECONDS
BUDGET=${NEED_CHECK_BUDGET_SECONDS:-24}
RECHECK_S=${NEED_RECHECK_SECONDS:-8}
# WRITES_S: the seconds kept for the writes after the last read (the stored
# need, the report item); FRESH_FLOOR: the least the verdict read leaves the
# fresh read it is made for (the header's time budget).
WRITES_S=2 FRESH_FLOOR=2
for v in "$BUDGET" "$RECHECK_S" "${NEED_POSTURE_SECONDS:-15}" "${NEED_TEARDOWN_SECONDS:-4}" "${NEED_RAISE_SECONDS:-10}" "${NEED_RECORD_SECONDS:-4}"; do
    [[ $v =~ ^[0-9]{1,4}$ ]] || { echo "$PROG: a time bound is a whole number of seconds: [$v]" >&2; exit 64; }
done
within() {
    local left=$((BUDGET - (SECONDS - BUDGET_START) - $2))
    [ "$left" -gt 0 ] || left=0
    if [ "$1" -lt "$left" ]; then echo "$1"; else echo "$left"; fi
}
# recheck: is the need's condition met now? 0 with what the check found on
# stdout when it is; 1 when it isn't, or the check failed, timed out, named
# nothing or had no time left to run.
recheck() {
    local b
    b=$(within "$RECHECK_S" "$WRITES_S")
    [ "$b" -gt 0 ] || { echo "$PROG: no time left in the budget to recheck the need's condition" >&2; return 1; }
    dc_with_deadline "$b" dc_tree "${SHIRABE_BIN:-shirabe}" question recheck --need "$NEED" \
        < /dev/null > "$T/recheck.json" 2> /dev/null
    [ "$(jq -r '.result // empty' "$T/recheck.json" 2> /dev/null)" = met ] || return 1
    jq -j '.said // empty | tostring | gsub("[[:cntrl:]]+"; " ")' "$T/recheck.json" 2> /dev/null | head -c 300
}
# teardown_of <link>: the dispatch id of the worker the teardown verdict
# sealed for this session is ready for, printed, when <link> is that
# verdict's handoff comment or one of its merged pull requests; 1 otherwise
# (no verdict, a refusal, another worker's link, a read that failed or ran
# out of time). Keeps what the fresh read keeps (the recheck's seconds and
# WRITES_S) plus FRESH_FLOOR, so the fresh read still has seconds to run.
teardown_of() {
    local b v id host n r
    b=$(within "${NEED_TEARDOWN_SECONDS:-4}" $((RECHECK_S + WRITES_S + FRESH_FLOOR)))
    [ "$b" -gt 0 ] || return 1
    dc_with_deadline "$b" dc_tree bash "${NEED_CHECK_HANDOFF_READ:-$HERE/teardown-handoff.sh}" read --session "$SESSION" \
        < /dev/null > "$T/verdict.txt" 2> /dev/null || return 1
    v=$(cat "$T/verdict.txt")
    id=$(sed -n 's/^dispatch //p' <<< "$v" | head -1)
    # `-` (no id) and `invalid` (an id that wasn't one) are the verdict's
    # placeholders, never a worker.
    [ "$id" != invalid ] && [[ $id =~ $DC_RE_DISPATCH_ID ]] || return 1
    # The handoff comment, exactly.
    if grep -qxF "handoff $1" <<< "$v"; then printf '%s\n' "$id"; return 0; fi
    # A merged pull request, as a link, as owner/repo#n, or as #n in the host.
    case "$1" in
        https://github.com/*/pull/*) r=${1#https://github.com/}; n=${r##*/pull/}; r=${r%/pull/*} ;;
        '#'*)
            # The host repository, from the run's variables, under the
            # same bound and reserve as the verdict read above.
            b=$(within "${NEED_TEARDOWN_SECONDS:-4}" $((RECHECK_S + WRITES_S + FRESH_FLOOR)))
            [ "$b" -gt 0 ] || return 1
            dc_with_deadline "$b" dc_tree bash "${NEED_CHECK_COORD_LOG:-$HERE/coord-log.sh}" vars --session "$SESSION" \
                < /dev/null > "$T/vars.json" 2> /dev/null || return 1
            host=$(jq -r '.HOST_REPO // ""' "$T/vars.json" 2> /dev/null) || return 1
            [ -n "$host" ] || return 1
            r=$host n=${1#\#} ;;
        */*'#'*) r=${1%%#*} n=${1#*#} ;;
        *) return 1 ;;
    esac
    [[ $r =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ $n =~ ^[1-9][0-9]*$ ]] || return 1
    awk -v p="$r#$n" '$1 == "pr" && $2 == p { f = 1 } END { exit !f }' <<< "$v" || return 1
    printf '%s\n' "$id"
}
# close_operation <target>: the gate operation closing it runs, printed, when
# the target is a link that says which kind it is; nothing otherwise.
close_operation() {
    case "$1" in
        https://github.com/*/issues/*) echo issue-close ;;
        https://github.com/*/pull/*) echo pr-close ;;
    esac
}
# held_cause <step>: what held the step in the fresh read, with its source,
# as one line of at most 200 characters; nothing when no fresh read was made,
# niwa didn't answer it (the routing names that itself), the read permits the
# step, or the step is none of merge, close and release.
held_cause() {
    [ "$FRESH" = 1 ] || return 0
    case "$1" in merge|close|release) ;; *) return 0 ;; esac
    jq -r --arg s "$1" '
        select(.grant_check.lookup == "answered")
        | .steps[$s] | objects | select(.verdict != "permit" and (.why | type) == "string" and .why != "")
        | (.why | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]+"; " ")) as $w
        | (if .source == "gate-table" then "held by the gate table: \($w)"
           elif .source == "grant" then "held by the grant: \($w)"
           elif .source == "record" then "held by a narrowing row: \($w)"
           elif .source == "workspace" then
               (if ($w | test("^(deny|ask) ")) then "held by a workspace rule: \($w)"
                else "held by the workspace'"'"'s settings: \($w)" end)
           else empty end) | .[0:200]' "$T/posture.json" 2> /dev/null
}
# posture [<dispatch id>]: the grant's detail into $T/posture.json, read fresh
# (FRESH=1), for the worker the id names when one is given (--teardown-of),
# else the latest read the baseline records (FRESH=0, baseline_detail). RAN=1
# when the fresh read was made, whatever it left.
FRESH=0 RAN=0 NOBASE= OPERATION=
posture() {
    local b
    b=$(within "${NEED_POSTURE_SECONDS:-15}" $((RECHECK_S + WRITES_S)))
    if [ "$b" -gt 0 ]; then
        RAN=1
        if dc_with_deadline "$b" dc_tree bash "${NEED_CHECK_POSTURE_READ:-$HERE/posture-read.sh}" \
                --session "$SESSION" --no-seal --detail "$T/fresh.json" ${1:+--teardown-of "$1"} \
                ${OPERATION:+--operation "$OPERATION"} < /dev/null > /dev/null 2> "$T/fresh.err" \
            && jq -e '(.grant_check | type) == "object" and (.steps | type) == "object"' "$T/fresh.json" > /dev/null 2>&1; then
            cp "$T/fresh.json" "$T/posture.json"
            FRESH=1
            return 0
        fi
    fi
    echo "$PROG: the fresh posture read failed or timed out; routing from the latest read in coord/authority_read.json" >&2
    baseline_detail
}
# baseline_detail: the baseline's latest read (coord/authority_read.json,
# authority-refresh.sh's) as the detail the routing below reads, into
# $T/posture.json: a bound latest read with the accepted read's parent, an
# answered one with its state, a failed or skipped one with its how as the
# why. With no baseline, or one that can't be read, the detail is empty and
# NOBASE says which, for the cell.
baseline_detail() {
    : > "$T/posture.json"
    "$KOTO" context exists "$SESSION" coord/authority_read.json > /dev/null 2>&1 \
        || { NOBASE="no authority baseline is recorded yet"; return 0; }
    "$KOTO" context get "$SESSION" coord/authority_read.json > "$T/base.json" 2> /dev/null \
        && jq -ce '(.latest | objects | .lookup) as $l
            | if $l == "answered" and .latest.state == "bound" then
                {grant_check: ({lookup: "answered", state: "bound"} + (if (.accepted.parent | type) == "object" then {parent: .accepted.parent} else {} end))}
              elif $l == "answered" then {grant_check: {lookup: "answered", state: (.latest.state // "unknown" | tostring)}}
              elif $l == "failed" or $l == "skipped" then {grant_check: {lookup: $l, why: (.latest.how // "" | tostring)}}
              else null end' "$T/base.json" > "$T/posture.json" 2> /dev/null \
        || { : > "$T/posture.json"; NOBASE="the authority baseline can't be read"; }
}
# record_read: the fresh read, whatever it left, goes on the run's authority
# entries and baseline (authority-refresh.sh --from-detail, which asks niwa
# nothing more), bounded by NEED_RECORD_SECONDS (4) and what the budget has
# left after keeping the recheck's and the writes' seconds. A side record: its
# failure, or no time left for it, never changes the routing.
record_read() {
    local b
    [ "$RAN" = 1 ] || return 0
    b=$(within "${NEED_RECORD_SECONDS:-4}" $((RECHECK_S + WRITES_S)))
    [ "$b" -gt 0 ] || return 0
    dc_with_deadline "$b" dc_tree bash "$HERE/authority-refresh.sh" --session "$SESSION" --from-detail "$T/fresh.json" \
        < /dev/null > /dev/null 2>&1 || :
}

# The need comes from the state this visit was entered from: classify_report
# (a blocked report resolved `own_grant`, its step named there) or surface.
SRC=surface
ENTRY=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state surface_check 2>/dev/null) || ENTRY=
[ "${ENTRY#* }" != classify_report ] || SRC=classify_report
EV=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state "$SRC")
case $? in 0) ;; 1) refuse "no evidence was submitted at $SRC" ;; *) die2 "cannot read the session log" ;; esac
NEED=$(printf '%s' "$EV" | jq -r '.fields.need // ""') || die2 "the $SRC evidence is not JSON"
. "$HERE/need-lib.sh"
need_parse "$NEED" || refuse "$NERR"
KIND=$NK ARG=$NARG CELL=$NCELL ADDRESSEE= SEAT= CAUSE=
# The argument is a token by now, but the list is the backstop behind that.
# Its patterns are phrases, so the token is read with its separators as
# spaces: `should-we-ship` is checked as `should we ship`.
phrase_match decision "$(printf '%s' "$ARG" | tr '_.-' '   ')"
case $? in 0) refuse "the need reads as a decision; raise it instead" ;; 1) ;; *) die2 "the phrasing list can't be read" ;; esac
if [ "$KIND" = reserved-step ] && need_comment_link "$NTARGET"; then
    in_scope "$NCREPO"
    case $? in
        0) ;;
        1) refuse "$NTARGET is a comment in $NCREPO, which is neither the run's host nor the repository of any holding" ;;
        *) refuse "$NTARGET is a comment in $NCREPO, and the run's scope couldn't be read to show it is in scope" ;;
    esac
fi
# A force push is never a need (the header's), whatever the grant answers.
if [ "$KIND" = reserved-step ] && [ "$NSTEP" = force-push ]; then
    own_step "force-push $NTARGET is this session's own step, never a need: the force push it takes is to the pull request's branch when that is a branch this session created and pushed, in the pull request's own repository, not protected, with --force-with-lease naming the commit this session last pushed. When a workspace hook stops that push, put it in the next report to the escalation target with report-item.sh add --kind hook-stop --step force-push --target $NTARGET --message-file <a file holding the hook's message, written with the Write tool>. Any other force push is not a step this run takes"
fi
# A gate's refusal is never a need (the header's): the report item the
# session recorded for it is matched by step and target.
if [ "$KIND" = reserved-step ]; then
    case "$NSTEP" in
        merge|close|release|teardown)
            bash "$HERE/report-item.sh" list --session "$SESSION" < /dev/null > "$T/items.json" 2> /dev/null \
                || die2 "cannot read the report items"
            # A target is the same however it was written: its URL, a link to
            # a comment or a tab of it, owner/repo#n, or #n in the run's host
            # repository.
            GHOST=
            if jq -e 'any(.[]?; .kind == "gate-refusal")' "$T/items.json" > /dev/null 2>&1; then
                GHOST=$(bash "$HERE/coord-log.sh" vars --session "$SESSION" 2> /dev/null | jq -r '.HOST_REPO // ""') || GHOST=
            fi
            if jq -e --arg s "$NSTEP" --arg t "$NTARGET" --arg h "$GHOST" '
                    def norm: sub("^https://github\\.com/(?<r>[^/]+/[^/]+)/(pull|issues)/(?<n>[0-9]+)([/#].*)?$"; "\(.r)#\(.n)")
                        | if startswith("#") then $h + . else . end | ascii_downcase;
                    any(.[]?; .kind == "gate-refusal" and .step == $s and (.target | norm) == ($t | norm))' \
                    "$T/items.json" > /dev/null 2>&1; then
                refuse "a workspace gate refused $NSTEP $NTARGET, and the refusal is in the next report to the parent with the gate's message; a gate's refusal is never a need or a reserved step, and the session makes no other attempt at the same result"
            fi ;;
    esac
fi
if [ "$KIND" = reserved-step ] && ! need_workspace_step "$NSTEP"; then
    set -- "$KIND" "$NSTEP" "$NTARGET"
    TD_ID=
    [ "$NSTEP" != teardown ] || TD_ID=$(teardown_of "$NTARGET") || TD_ID=
    [ "$NSTEP" != close ] || OPERATION=$(close_operation "$NTARGET")
    posture "$TD_ID"
    record_read
    CAUSE=$(held_cause "$2")
    GC=$(jq -c '.grant_check | objects' "$T/posture.json" 2> /dev/null) || GC=""
    STATE=$(printf '%s' "$GC" | jq -r '.state // "" | strings')
    LOOKUP=$(printf '%s' "$GC" | jq -r '.lookup // "" | strings')
    if [ -n "$NOBASE" ]; then
        # No read to route from: the fresh one failed and the run holds no
        # baseline (a run in flight from before the baseline, that hasn't
        # read since) or one that can't be read. A person's, saying so; a
        # teardown or a way forward is a person's as it always was.
        need_person_step "$2" || CELL="$CELL ($NOBASE)"
    elif [[ $CAUSE == "held by the gate table: "* ]]; then
        # No grant lets the step through, so it goes to a person, who can
        # change the table, and not to the dispatcher.
        CELL="$CELL ($CAUSE)"
    elif [ "$STATE" = bound ] && [ "$LOOKUP" = answered ] && printf '%s' "$GC" | jq -e '(.parent | type) != "object"' > /dev/null 2>&1 \
        && [ "$(jq -r --arg s "$2" '(.steps[$s] | objects | "\(.verdict // "")/\(.source // "")") // ""' "$T/posture.json" 2> /dev/null)" != permit/grant ]; then
        # A session with no parent: its escalation target is a person, asked
        # through the question queue like any person's need. The words are
        # the not-dispatched ones, which the progress table's --root takes.
        SEAT="the person who started this run"
        CELL="$(need_step_words), for $SEAT" ADDRESSEE=root
    elif [ "$STATE" = bound ]; then
        # A step the grant holds is the session's own: refused here, so it is
        # taken rather than shown to anyone. Only a fresh read refuses: the
        # baseline's latest read predates any narrowing since, so it routes
        # the need and never refuses it.
        HELD=
        [ "$FRESH" != 1 ] \
            || HELD=$(jq -r --arg s "$2" '(.steps[$s] | objects | "\(.verdict // "")/\(.source // "")") // ""' "$T/posture.json" 2> /dev/null)
        # A close whose target doesn't say which operation it runs isn't the
        # session's own while the table denies one of the two.
        if [ "$HELD" = permit/grant ] && [ "$2" = close ] && [ -z "$OPERATION" ]; then
            DENIED=$(jq -r '[.grant_check.gate_denies[]? | .operation | select(. == "issue-close" or . == "pr-close")][0] // ""' "$T/posture.json" 2> /dev/null)
            [ -z "$DENIED" ] \
                || refuse "the gate table denies $DENIED, and $3 doesn't say whether it is an issue or a pull request; name the close again with its full link, https://github.com/<owner>/<repo>/issues/<n> or .../pull/<n>"
        fi
        [ "$HELD" != permit/grant ] \
            || own_step "$2 $3 is this session's own step: its grant holds it ($(need_grant_for "$2")), so take it; nothing is shown to a person"
        DISP=$(printf '%s' "$GC" | jq -r '(.parent | objects | .instance) // "" | strings') || DISP=""
        if [[ $DISP =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]]; then
            SEAT="dispatcher $DISP"
        else
            SEAT="the dispatcher"
        fi
        CELL="$(need_step_words), for $SEAT"
        # A step routed to the dispatcher is the dispatcher's to take, so no
        # person is asked and nothing is raised; routed_by stays empty for it.
        ADDRESSEE=dispatcher
    elif [ "$LOOKUP" = answered ] && [ "$STATE" = not-dispatched ]; then
        # Nothing dispatched this coordinator: its escalation target is the
        # person who started it, who is asked through the question queue.
        SEAT="the person who started this run"
        CELL="$(need_step_words), for $SEAT" ADDRESSEE=root
    elif ! need_person_step "$2" && [ "$LOOKUP" != answered ]; then
        # Say the grant was never read, so a reservation can be told from a
        # lookup that didn't run. With niwa absent there is no grant to miss,
        # so nothing is said. posture-read.sh marks it `niwa: absent`; a
        # posture sealed by an older reader has only its "no niwa ..." why, so
        # both are read (the same test as land-check.sh's posture_lookup).
        case "$(printf '%s' "$GC" | jq -r 'if .niwa == "absent" or ((.why // "") | tostring | startswith("no niwa")) then "" else (.lookup // "" | strings) end')" in
            skipped) CAUSE="the grant lookup was skipped" ;;
            failed) CAUSE="the grant lookup failed" ;;
        esac
        RT=$(reports_to_name) || RT=""
        if [[ $RT =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,127}$ ]]; then
            CELL="$(need_step_words), for $RT (reports-to)" ADDRESSEE=reports-to
        else
            CELL="$CELL${CAUSE:+ ($CAUSE)}"
        fi
    fi
fi

# A need a person is asked to act on is put in the question queue, so
# /shirabe:pending lists what the progress table's row says (need-raise.sh,
# keyed by the need, so a need raised again reuses its question). A raise
# that fails doesn't refuse the need: it is stored with `unbacked` saying
# why, and the progress table marks the row not yet backed. A need met by the
# time it would be shown is dropped (`dropped` says why), neither raised nor
# routed.
QUESTION= UNBACKED= DROPPED=
if [ -z "$ADDRESSEE" ] || [ "$ADDRESSEE" = root ]; then
    # Bounded by the budget (the header's): a raise cut short is unbacked,
    # and raising it again later reuses its question.
    RB=$(within "${NEED_RAISE_SECONDS:-10}" "$WRITES_S")
    if [ "$RB" -gt 0 ]; then
        RAISED=$(dc_with_deadline "$RB" dc_tree bash "$HERE/need-raise.sh" --session "$SESSION" --need "$NEED" --cell "$CELL" \
            < /dev/null 2> "$T/raise.err")
    else
        RAISED=''; echo "no time left in the budget to raise it" > "$T/raise.err"
    fi
    case "$RAISED" in
        "raised "*|"reused "*) QUESTION=${RAISED#* } ;;
        "met "*) DROPPED="condition met: ${RAISED#met }" ;;
        *) UNBACKED="the need could not be raised: $(head -c 300 "$T/raise.err" | tr '\n' ' ')" ;;
    esac
elif MET=$(recheck); then
    DROPPED="condition met: $MET"
fi
# What a check found is its tool's words: stored and shown as one line with
# no control or format character (a bidi override included), at most 200
# characters.
if [ -n "$DROPPED" ]; then
    DROPPED=$(jq -rn --arg d "$DROPPED" '$d | gsub("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]+"; " ") | .[0:200]') || die2 "cannot word the dropped need"
fi
if [ -n "$DROPPED" ]; then
    echo "$PROG: dropped: $DROPPED; nothing was raised or routed: tell the worker to go on" >&2
elif [ "$ADDRESSEE" = dispatcher ] || [ "$ADDRESSEE" = root ]; then
    # The item is for the seat chosen here, never one report-item.sh works
    # out again from the reports-to row.
    bash "$HERE/report-item.sh" add --session "$SESSION" --kind need --step "$NSTEP" --target "$NTARGET" --message "$CELL${CAUSE:+; $CAUSE}" --for "$SEAT" \
        > /dev/null 2> "$T/item.err" || die2 "cannot add the report item: $(head -c 300 "$T/item.err" | tr '\n' ' ')"
fi
jq -nc --arg k "$KIND" --arg a "$ARG" --arg c "$CELL" --arg r "$([ "$ADDRESSEE" != reports-to ] || printf '%s' "$ADDRESSEE")" \
    --arg h "$CAUSE" --arg q "$QUESTION" --arg u "$UNBACKED" --arg d "$DROPPED" '
    {kind: $k, argument: $a, cell: $c} + (if $r == "" then {} else {routed_by: $r} end)
    + (if $h == "" then {} else {cause: $h} end)
    + (if $d != "" then {dropped: $d} elif $q != "" then {question: $q} elif $u != "" then {unbacked: $u} else {} end)' > "$T/need.json" || die2 "cannot build the need"
KS=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state surface_check --file "$T/need.json" --key coord/need.json) || die2 "cannot store the need"
[[ $KS =~ ^sealed:[0-9]+:[0-9a-f]{64}$ ]] || die2 "the need's seal is malformed"
seal "accepted $KIND keyseal:${KS#sealed:}"
