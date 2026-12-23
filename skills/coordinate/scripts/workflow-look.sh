#!/usr/bin/env bash
# workflow-look.sh -- the recorded second look on a pull request that changes
# a file the merge table's workflow row covers
# (docs/designs/current/DESIGN-coordinate-merge-policy.md, Decision 8).
#
# Usage: workflow-look.sh record --session <run> --repo <owner/repo> --pr <n> --head <sha> --outcome pass|fail --wrote-none --reason <text>
#        workflow-look.sh check --session <run> --repo <owner/repo> --pr <n> --head <sha> --level ordinary|director
#
# record writes what the session running it decided about the change at that
# head, as a koto verdict in <run>, the coordinator run that session holds,
# and prints the decision's id. koto itself stamps which session wrote it.
# --wrote-none is the caller's statement that it wrote no part of the change;
# without it nothing is recorded. Record after reading the whole diff of the
# covered files at that head. A later record at the same head replaces an
# earlier one, and a push makes a new head with no record.
#
# check, given the run landing the pull request, says whether a record there
# clears the change. It makes no GitHub call, and prints one line:
#
#   cleared <why>     a record that counts lets it merge
#   look <why>        the landing run's own look is missing or was refused; at
#                     the director level, only when that run is a director's
#   director <why>    the decision of a director above the landing run is
#                     missing or was refused
#   author <why>      a director's decision is needed and there is no director
#                     to make it, or the director landing the change can't be
#                     told from its author: the change goes back to its author
#
# A record counts when it is in effect, names this repository, pull request
# and exact head, was written by a session koto observed, that session holds
# the run it is recorded in, and it is not one of the change's authors. The
# newest such record in a run is that run's word. What anyone writes in a pull
# request, an issue, a comment or a log is never read.
#
# The authors are found from the landing run's Holdings rows for the pull
# request, never from what a session says of itself: who holds the worker's
# run, who the leg was bound and promoted by, and the identity the dispatch
# recorded; when the holding is another coordinator's run, that run's rows
# too. A review seat a worker starts carries the worker's session, so it is an
# author here. The author is known only when every row names one and a review
# round recorded by the worker names exactly this head, so a commit pushed
# after it makes the author unknown. A worker a later one replaced is on no
# row, but it holds neither run read here, so nothing it records counts.
#
# ordinary: a counted pass in the landing run. An unknown author takes the
# director level instead.
# director: a counted pass in the director's run, by a session that doesn't
# hold the landing run. That run is the nearest one up the chain of dispatchers
# (each one's newest member) whose recorded role is director: a manager that
# dispatched a manager is passed over, and a run that isn't on this machine, or
# records no such role, stops the search with no decision; a read that fails
# ends the check. A landing run whose recorded role is director
# decides for itself, when the author is known. A standing `fail` in either run
# holds both levels. An ordinary look doesn't need the director's run, so one
# that isn't here leaves it to stand.
#
# This ties a decision to a session. It is no proof against someone who
# controls the machine the records are on.
#
# Exit codes: check: 0 cleared, 1 not cleared, 2 a read failed, with nothing
# on stdout; record: 0 recorded, 1 not recorded; 64 usage.
# Requires: bash 3.2+, jq, koto, and board-lib.sh, state-holding.sh,
# state-read.sh, coord-log.sh and panel-evidence.sh beside it.
set -uo pipefail

PROG=workflow-look
HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd) || exit 2
# shellcheck source=board-lib.sh
. "$HERE/board-lib.sh" || exit 2

usage() {
    [ $# -eq 0 ] || echo "$PROG: $*" >&2
    sed -n '/^# Usage:/,/^#$/p' "$0" | sed -e 's/^# \{0,1\}//' -e '/^$/d' >&2
    exit 64
}

MODE=${1-}
case "$MODE" in record | check) shift ;; *) usage ;; esac
SESSION= REPO= PR= HEAD= OUTCOME= WROTE_NONE= REASON= LEVEL=
while [ $# -gt 0 ]; do
    case "$MODE:$1" in
        record:--wrote-none) WROTE_NONE=yes; shift; continue ;;
    esac
    [ $# -ge 2 ] || usage "$1 needs a value"
    case "$MODE:$1" in
        *:--session) SESSION=$2 ;;
        *:--repo) REPO=$2 ;;
        *:--pr) PR=$2 ;;
        *:--head) HEAD=$2 ;;
        record:--outcome) OUTCOME=$2 ;;
        record:--reason) REASON=$2 ;;
        check:--level) LEVEL=$2 ;;
        *) usage "unknown argument $1" ;;
    esac
    shift 2
done
bl_session_ok "$SESSION" || usage "--session is not a run name"
bl_repo_ok "$REPO" || usage "--repo is not owner/repo"
bl_pr_ok "$PR" || usage "--pr is not a pull request number"
bl_sha_ok "$HEAD" || usage "--head is not a 40-character lowercase commit"

WHAT="workflow change, pull request #$PR"

if [ "$MODE" = record ]; then
    case "$OUTCOME" in pass | fail) ;; *) usage "--outcome is pass or fail" ;; esac
    [ -n "$REASON" ] || usage "--reason is empty"
    [ "${#REASON}" -le 2000 ] || usage "--reason is over 2000 characters"
    [ "$WROTE_NONE" = yes ] || {
        echo "$PROG: nothing recorded: a second look is by a session that wrote no part of the change, and says so with --wrote-none" >&2
        exit 1
    }
    OUT=$("$KOTO" decisions record "$SESSION" --kind verdict --outcome "$OUTCOME" \
        --subject "what=$WHAT" --subject "repository=$REPO" --subject "commit=$HEAD" \
        --evidence "https://github.com/$REPO/pull/$PR/files" \
        --reason "I wrote none of this change. $REASON" </dev/null) || {
        echo "$PROG: koto did not record the decision in $SESSION" >&2
        exit 1
    }
    ID=$(printf '%s' "$OUT" | jq -r '.id // .decision.id // empty' 2>/dev/null)
    [ -n "$ID" ] || { echo "$PROG: koto answered without a decision id, so nothing is known to be recorded" >&2; exit 1; }
    printf '%s\n' "$ID"
    exit 0
fi

case "$LEVEL" in ordinary | director) ;; *) usage "--level is ordinary or director" ;; esac
D=$(mktemp -d "${TMPDIR:-/tmp}/workflow-look.XXXXXX") || exit 2
trap 'rm -rf "$D"' EXIT
fail() { echo "$PROG: $*" >&2; exit 2; }
answer() {
    printf '%s %s\n' "$1" "$2"
    [ "$1" = cleared ] && exit 0
    exit 1
}

# holders <run>: the anchors of the sessions that opened or ticked <run>, one
# per line. Returns 2 when koto couldn't list them.
holders() {
    local out
    out=$("$KOTO" context list "$1" --prefix koto/links/held-by/ </dev/null 2>/dev/null) || return 2
    printf '%s' "$out" | jq -r '.[]? | strings | ltrimstr("koto/links/held-by/")' 2>/dev/null || return 2
}

# --- the authors -----------------------------------------------------------
# $D/authors holds every anchor found; UNKNOWN is why the author isn't known,
# or empty; ROUND is yes once a worker's round names this head.
: > "$D/authors"
UNKNOWN=
ROUND=
unknown() { [ -n "$UNKNOWN" ] || UNKNOWN=$1; }

# authors_of <run> <depth>: adds the authors its rows for the pull request
# name. Every koto read that fails for a reason other than absence ends the
# check.
authors_of() {
    local run=$1 depth=$2 rows list row rp worker req leg view child key best before direct= ev rc
    rows=$(bash "$HERE/state-holding.sh" --session "$run" --list </dev/null 2>/dev/null) || {
        [ "$depth" -gt 0 ] || fail "the record's holdings couldn't be read"
        unknown "the holdings of a coordinator below this one couldn't be read here"
        return 0
    }
    list=$(printf '%s' "$rows" | jq -c -L "$HERE" --arg n "$PR" --arg r "$REPO" 'include "state-schema";
        .[]? | select(any(.pull_request // "" | pr_link; .number == $n and (.repo | ascii_downcase) == ($r | ascii_downcase)))') \
        || fail "the holdings list is not JSON"
    [ -n "$list" ] || { unknown "no holding names the pull request"; return 0; }
    while IFS= read -r row; do
        before=$(wc -l < "$D/authors")
        child=
        worker=$(printf '%s' "$row" | jq -r '.worker // "" | strings')
        printf '%s' "$row" | jq -r '.identity.session_id? // empty | strings | select(. != "") | "anchor-\(.)"' >> "$D/authors"
        rp=$(printf '%s' "$row" | jq -r '.return_path // "" | strings | select(test("^leg [^: ]+:[^: ]+$")) | ltrimstr("leg ")')
        if [ -n "$rp" ]; then
            req=${rp%%:*} leg=${rp#*:}
            [[ $req =~ $DC_RE_REQ ]] && [[ $leg =~ $DC_RE_LEG ]] || { unknown "a holding's leg is malformed"; continue; }
            view=$("$KOTO" request get "$req" </dev/null 2>/dev/null)
            rc=$?
            case "$rc" in
                0) ;;
                2) unknown "the worker's request isn't on this machine"; continue ;;
                *) fail "request $req couldn't be read (koto exited $rc)" ;;
            esac
            view=$(printf '%s' "$view" | jq -c --arg l "$leg" '(.request // .) | .legs[$l] // {}') || fail "request $req is not JSON"
            printf '%s' "$view" | jq -r '(.bound_by, .promoted_by) | objects | (.anchor // empty), (.harness_id // empty | "anchor-\(.)") | strings' >> "$D/authors"
            child=$(printf '%s' "$view" | jq -r '.bound_child // "" | strings')
            key=$(dc_leg_get "$run" "$req" "$leg" 2>/dev/null)
            case "$?" in
                0) printf '%s' "$key" | jq -r '.harness_id // empty | strings | select(. != "") | "anchor-\(.)"' >> "$D/authors" ;;
                1) ;;
                *) fail "the leg record of $req couldn't be read" ;;
            esac
        elif [ -n "$worker" ]; then
            best=$(dc_rebriefed_leg "$run" "$worker" "$row")
            rc=$?
            case "$rc" in
                0)
                    child=$(dc_leg_field "$best" child) || fail "$worker's leg key is malformed"
                    printf '%s' "$best" | jq -r '.harness_id // empty | strings | select(. != "") | "anchor-\(.)"' >> "$D/authors"
                    ;;
                1) ;;
                *) fail "$worker's legs couldn't be read" ;;
            esac
        fi
        if [ -n "$child" ]; then
            bl_session_ok "$child" || { unknown "a holding's leg names no run"; continue; }
            holders "$child" > "$D/holders" || : > "$D/holders"
            [ -s "$D/holders" ] || { unknown "nothing on this machine says who ran the worker's run"; continue; }
            cat "$D/holders" >> "$D/authors"
        elif [ -n "$rp" ]; then
            unknown "the worker's leg is bound to no run"
            continue
        fi
        [ "$(wc -l < "$D/authors")" -gt "$before" ] || { unknown "a holding doesn't say which session it went to"; continue; }
        case "$child" in
            coordinate-*)
                if [ "$depth" -ge 3 ]; then unknown "the change came up through more runs than are followed"
                else authors_of "$child" $((depth + 1)); fi
                ;;
            *) direct=yes ;;
        esac
    done <<EOF
$list
EOF
    [ -n "$direct" ] || return 0
    ev=$(bl_review_evidence "$run" "$REPO" "$PR") || fail "the worker's review round couldn't be read"
    [ "$(printf '%s' "$ev" | jq -r '.reviewed_head // "" | strings')" = "$HEAD" ] && ROUND=yes
    return 0
}

authors_of "$SESSION" 0
[ -n "$ROUND" ] || unknown "the worker's own review round doesn't name this head, so a commit may be someone else's"

# --- the records -----------------------------------------------------------
# said <run> [anchors-file]: sets SAID to the newest counted record's outcome
# in <run>, or `none`, or `author` when the only one is an author's, and WHO to
# its anchor. A record by an anchor in the file doesn't count.
said() {
    local run=$1 out
    SAID=none WHO=
    holders "$run" > "$D/holders" || fail "who holds $run couldn't be read"
    cat "$D/authors" > "$D/barred"
    [ $# -lt 2 ] || cat "$2" >> "$D/barred"
    out=$("$KOTO" decisions list "$run" --format v1 </dev/null 2>/dev/null) || fail "$run's decisions couldn't be read"
    out=$(printf '%s' "$out" | jq -r --arg what "$WHAT" --arg repo "$REPO" --arg head "$HEAD" \
        --rawfile holders "$D/holders" --rawfile authors "$D/authors" --rawfile barred "$D/barred" '
        def lines: split("\n") | map(select(. != ""));
        ($holders | lines) as $h | ($authors | lines) as $a | ($barred | lines) as $b
        | def ids: [.decider.anchor.value, "anchor-\(.decider.harness.value)"];
          [ .decisions[] | select(.status == "in-effect") | .decision | objects
            | select(.kind == "verdict" and (.subject | type) == "object" and .subject.what == $what and .subject.commit == $head
                and (.subject.repository | type) == "string" and (.subject.repository | ascii_downcase) == ($repo | ascii_downcase))
            | select((.decider | type) == "object" and .decider.kind == "session"
                and .decider.anchor.source? == "observed" and .decider.harness.source? == "observed"
                and ([.decider.anchor.value, .decider.harness.value] | all(type == "string" and . != ""))
                and .written_by == .decider.anchor.value)
            | select(.decider.anchor.value as $v | $h | index($v)) ]
        | (map(select(ids | any(. as $v | $b | index($v)) | not)) | max_by(.log_seq)) as $best
        | if $best != null then "\($best.outcome) \($best.decider.anchor.value)"
          elif any(.[]; ids | any(. as $v | $a | index($v))) then "author -"
          else "none -" end' 2>/dev/null) || fail "$run's decisions are not in the form read here"
    SAID=${out%% *} WHO=${out#* }
}

RECORD="workflow-look.sh record --session <run> --repo $REPO --pr $PR --head $HEAD --outcome pass|fail --wrote-none --reason <text>"

said "$SESSION"
OWN=$SAID OWN_WHO=$WHO
holders "$SESSION" > "$D/landing" || fail "who holds $SESSION couldn't be read"

# --- the director's run ----------------------------------------------------
# DIRECTOR is the run to read, `self`, `none` or `unreadable`.
DIRECTOR=none
# run_role <run>: that run's Run `role` row, the one read of the row here
# (coordinate-template-structure_engine_test.sh allows it in this function).
run_role() {
    bash "$HERE/state-read.sh" --session "$1" --run </dev/null 2>/dev/null \
        | jq -r '[.[] | select(.key == "role") | .value] | last // ""' 2>/dev/null
}
ROLE=$(run_role "$SESSION") || fail "the role of $SESSION couldn't be read"
if [ "$ROLE" = director ]; then
    DIRECTOR=self
else
    AT=$SESSION HOPS=0
    while :; do
        ORIGIN=$("$KOTO" session origin "$AT" </dev/null 2>/dev/null) || fail "who dispatched $AT couldn't be read"
        BY=$(printf '%s' "$ORIGIN" | jq -r '.origin | select(.state == "dispatched" and .dispatcher_kind == "workflow") | .dispatcher | strings' 2>/dev/null) \
            || fail "who dispatched $AT couldn't be read"
        case "$BY" in coordinate-*) ;; *) break ;; esac
        HOPS=$((HOPS + 1))
        [ "$HOPS" -le 8 ] && NEWEST=$(dc_newest_member "$BY") || { DIRECTOR=unreadable; break; }
        AT=${NEWEST%%	*}
        ROLE=$(run_role "$AT") || fail "the role of $AT couldn't be read"
        case "$ROLE" in
            director) DIRECTOR=$AT; break ;;
            manager) ;;
            *) DIRECTOR=unreadable; break ;;
        esac
    done
fi
THEIRS=none
case "$DIRECTOR" in
    self | none | unreadable) ;;
    *) said "$DIRECTOR" "$D/landing"; THEIRS=$SAID THEIRS_WHO=$WHO ;;
esac

# --- the answer ------------------------------------------------------------
[ "$THEIRS" != fail ] || answer director "the director's recorded decision at this head refuses the change; it merges at a head the director passes"

if [ "$LEVEL" = ordinary ] && [ -z "$UNKNOWN" ]; then
    case "$OWN" in
        pass) answer cleared "a session that didn't write the change read it at this head and passed it ($OWN_WHO)" ;;
        fail) answer look "the recorded look at this head refuses the change; it goes back to its author" ;;
        author) answer look "the recorded look is by a session that wrote the change, so it doesn't count; the session landing it reads the change and records what it decides: $RECORD" ;;
        *) answer look "no session that didn't write the change has recorded a look at this head; the session landing it reads the change and records what it decides: $RECORD" ;;
    esac
fi

NEED="this change needs a director's recorded decision at this head"
[ -z "$UNKNOWN" ] || NEED="who wrote the change at this head isn't known ($UNKNOWN), so it needs a director's recorded decision"
[ "$OWN" != fail ] || [ "$DIRECTOR" = self ] || [ "$DIRECTOR" = none ] || answer director "the landing session's own recorded look at this head refuses the change, and stands until that session records another"
case "$DIRECTOR" in
    self)
        [ -z "$UNKNOWN" ] || answer author "who wrote the change at this head isn't known ($UNKNOWN), and the director landing it can't be told from its author; its worker records a review round at this head"
        case "$OWN" in
            pass) answer cleared "the director landing it, who didn't write the change, passed it at this head ($OWN_WHO)" ;;
            fail) answer look "the director's recorded decision at this head refuses the change; it goes back to its author" ;;
            *) answer look "$NEED; the director landing it reads the change and records it: $RECORD" ;;
        esac
        ;;
    none) answer author "$NEED, and no director dispatched this run; its author takes out the part that needs one, or a run with a director lands it" ;;
    unreadable) answer director "$NEED, and a director's run above this one can't be read on this machine; the director can land it from its own run, or its author takes out the part that needs the decision" ;;
esac
case "$THEIRS" in
    pass) answer cleared "the director, who didn't write the change, passed it at this head ($THEIRS_WHO)" ;;
    *) answer director "$NEED; send it to the director, who reads the change and records it in the director's own run: $RECORD" ;;
esac
