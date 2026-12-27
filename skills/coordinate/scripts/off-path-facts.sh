#!/usr/bin/env bash
# off-path-facts.sh -- the check action of off_path_facts: a unit ended some
# way the workflow doesn't list; what do GitHub and niwa say it came to?
# Read-only.
#
# Usage: off-path-facts.sh --session S
#
# The unit and the reason come from the evidence that led into this visit,
# never from an argument: the latest `wait` evidence whose event is
# `off-path`, taken only when it was submitted after the visit before this one
# (so a refused visit's evidence is never read twice) and before this entry
# into off_path_facts. Its `unit` is the holding's Worker and its `report` the
# manager's reason, kept as data: cut to 200 bytes, control characters and
# `;` stripped, so it can't forge a field of the entry it ends up in. Its
# `decision`, when set, cites a koto decision as `<session> <12-digit id>`.
#
# The holding is read through state-holding.sh --read (and, for `landed`,
# its Side effects merge row through --merge-row); its pull requests
# through unit-prs.sh (the row's own Pull request cell, and every pull request
# from the row's Branch in the row's Repo whose head is that repository
# itself); its worker's instance through niwa's listing at the workspace
# root (worker-join.sh wj_liveness): `present` when it reads live, `gone`
# when gone, and a refusal to read (exit 2) when unknown; and a cited
# decision through standing-provenance.sh (unit-prs.sh up_decision).
#
# Outcomes, in order:
#
#   unknown-topic  no Holdings row's Worker is the event's unit
#                  (`unknown-topic <unit>`);
#   unreadable     the pull requests can't be trusted (a cell that isn't the
#                  unit's own pull request, a branch git's ref-name rules
#                  refuse, a read that failed or ran past its deadline, a
#                  list that may be cut short, a response that isn't JSON, a
#                  record outside the shape asked for);
#   open-pr        one of them is open or a draft, named in the token
#                  (`open-pr <unit> <repo>/pull/<n>[+...]`, in the characters
#                  a koto capture takes) and in the stored reason
#                  (`<repo>#<n>`);
#   bad-decision   a decision is cited and doesn't hold (`bad-decision <unit>
#                  <reason>`: malformed, not-found, reversed, refused,
#                  not-settled, no-decider, wrong-unit, before-dispatch or
#                  self-decided; up_decision has the rules);
#   landed         one merged onto the repository's default branch (a cited
#                  decision is recorded with it);
#   unmerged-work  no merge onto the default branch, the instance is present,
#                  and the branch holds commits beyond the default branch
#                  that no merged pull request carries
#                  (`unmerged-work <unit> <branch>`): teardown_handoff would
#                  refuse to remove that worker after the record was written;
#   handled        no merge onto the default branch, with a cited decision;
#   ended          no merge onto the default branch, and no decision: every
#                  pull request closed unmerged or merged into another base,
#                  or none at all.
#
# `unknown-topic`, `unreadable`, `open-pr`, `bad-decision` and
# `unmerged-work` are refusals:
# they send the run back to `wait` with nothing written to the record, the
# reason stored as data in context key coord/off_path_facts.json ({verdict,
# unit, visit, why}).
#
# On `landed`, `ended` or `handled` the facts are stored, key-sealed to this
# visit, in context key coord/off_path_facts.json:
#
#   {verdict, unit, visit, prs: [...unit-prs.sh's records], instance,
#    decision: null | {session, id, decider_kind, decider, surface, reading,
#    reason, time}, reason, prior: {pr_cell, verified_head, repo, branch,
#    merge_row, merged_pull_request}}
#
# where `visit` is the log position of this entry into off_path_facts and
# `prior` the row's cells before any write (the re-reads take the repository,
# branch and cell from there, since the write blanks the cell). For `landed`,
# prior.merge_row is the Side effects merge row the write drops, the merge at
# the head it writes, as {at: <its index>, row: {...}}
# (state-holding.sh --merge-row), or null when there is none; for `ended`
# and `handled` it is null. prior.merged_pull_request is the link the row kept
# from an earlier merge, or null. state-holding.sh --off-path --withdraw puts
# the cells, that link and that row back from here. Two such rows exit 2: no write could
# tell which one to put back. The key seal covers every field. The token
# `<verdict> <unit> keyseal:<seq>:<sha256>` is printed sealed to this visit
# (captured as OFF_PATH_FACTS). state-holding.sh --off-path and
# state-confirm.sh read the facts only through that key seal.
#
# Exit codes: 0 a token printed; 2 the holding, its Side effects merge row,
# niwa's listing or the manager's log couldn't be read (tick again once the
# cause is fixed); 64
# usage.
set -uo pipefail

PROG=off-path-facts
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/board-lib.sh"
. "$HERE/unit-prs.sh"

usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
SESSION=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
bl_session_ok "$SESSION" || usage
die2() { echo "$PROG: $*" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/off-path-facts.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# This visit, and the one before it.
CUR=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state off_path_facts 2>/dev/null) \
    || die2 "the log has no entry into off_path_facts"
CUR=${CUR%% *}
PREV=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state off_path_facts --before "$CUR" 2>/dev/null)
case $? in 0) PREV=${PREV%% *} ;; 1) PREV=0 ;; *) die2 "cannot read the session log" ;; esac
EV=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state wait --after "$PREV" --before "$CUR" --where event=off-path 2>/dev/null)
case $? in 0) ;; 1) die2 "no off-path event at wait led into this visit" ;; *) die2 "cannot read the session log" ;; esac
UNIT=$(printf '%s' "$EV" | jq -r '.fields.unit // "" | tostring')
bl_topic_ok "$UNIT" || die2 "the off-path event's unit [${UNIT:0:80}] is not a dispatch topic"
# The reason, as data: no control character and no `;`, at most 200 bytes.
REASON=$(printf '%s' "$EV" | jq -r 'def cut: if utf8bytelength > 200 then .[0:length - 1] | cut else . end;
    .fields.report // "" | tostring | .[0:200]
    | explode | map(if . < 32 or . == 127 or . == 59 then 32 else . end) | implode
    | gsub(" +"; " ") | ltrimstr(" ") | rtrimstr(" ") | cut')
[ -n "$REASON" ] || die2 "the off-path event carries no reason (report)"
# The cited decision, when there is one: `<session> <12-digit id>`.
CITE=$(printf '%s' "$EV" | jq -r '.fields.decision // "" | tostring')

# refuse <word> <why> [<more>]: a refusal back to wait. The reason is stored
# as data in coord/off_path_facts.json (no key seal: no write takes it), and
# the token `<word> <unit> [<more>]` is printed sealed to this visit.
refuse() {
    jq -n --arg v "$1" --arg u "$UNIT" --argjson visit "$CUR" --arg w "$2" \
        '{verdict: $v, unit: $u, visit: $visit, why: $w}' > "$T/refusal.json" || die2 "cannot build the refusal"
    "$KOTO" context add "$SESSION" coord/off_path_facts.json --from-file "$T/refusal.json" >/dev/null \
        || die2 "cannot store the refusal"
    echo "$PROG: $1: $UNIT: $2" >&2
    bl_seal "$SESSION" off_path_facts "$1 $UNIT${3:+ $3}" 0 || exit 2
    exit 0
}

# A unit no holding names is no unit the exit can close: refused, so the
# run goes back to wait rather than holding here.
ROW=$(bash "$HERE/state-holding.sh" --session "$SESSION" --topic "$UNIT" --read)
case $? in
    0) ;;
    1) refuse unknown-topic "no holding's Worker is $UNIT; name the unit as its Holdings row's Worker" ;;
    *) die2 "the holding read failed" ;;
esac
PR_CELL=$(printf '%s' "$ROW" | jq -r '.pull_request // ""')
PRIOR_HEAD=$(printf '%s' "$ROW" | jq -r '.verified_head // ""')
UREPO=$(printf '%s' "$ROW" | jq -r '.repo // "" | tostring')
UBRANCH=$(printf '%s' "$ROW" | jq -r '.branch // "" | tostring')

# GitHub's facts: a read that can't be trusted is refused, never a hold that
# might later read as a close.
up_read "$UREPO" "$UBRANCH" "$PR_CELL" "$T/prs.json" || refuse unreadable "$UP_WHY"
OPEN=$(up_open_list "$T/prs.json")
[ -z "$OPEN" ] || refuse open-pr "$OPEN is still open; a unit with an open or draft pull request isn't closed through the exit" \
    "$(jq -r '[.[] | select(.state == "OPEN") | "\(.repo)/pull/\(.number)"] | join("+")' "$T/prs.json")"

# The cited decision, judged before any outcome stands on it.
echo null > "$T/decision.json"
if [ -n "$CITE" ]; then
    RE_CITE='^([A-Za-z0-9][A-Za-z0-9._-]{0,127}) ([0-9]{12})$'
    [[ $CITE =~ $RE_CITE ]] \
        || refuse bad-decision "the decision citation [${CITE:0:80}] is not <session> <12-digit id>" malformed
    up_decision "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "$UNIT" "$SESSION" "$T/decision.json"
    case $? in
        0) ;;
        1) refuse bad-decision "$UP_WHY" "$UP_DEC_SLUG" ;;
        *) die2 "$UP_WHY" ;;
    esac
fi

# The worker's instance, in niwa's listing at the workspace root.
# worker-join.sh wj_liveness reads it, the holding paired by its kept
# identity and the other holdings' identities claimed, as the cap count does.
dc_workspace_root > /dev/null || die2 "no workspace root to look for $UNIT's instance from"
declare -F wj_open > /dev/null || . "$HERE/worker-join.sh" || die2 "worker-join.sh could not be loaded"
wj_open "$T" || die2 "cannot open the worker-join step"
HROWS=$(dc_record_list "$SESSION") || die2 "cannot list the record's holdings"
WJ_A=$(wj_liveness "$(wj_holding_of "$UNIT" "$HROWS")" "$(wj_claimed_of "$UNIT" "$HROWS")") \
    || die2 "cannot read $UNIT's worker from niwa's listing"
case "$(jq -r '.liveness' <<< "$WJ_A")" in
    live) INSTANCE=present ;;
    gone) INSTANCE=gone ;;
    *)
        [ "$(jq -r '.reason' <<< "$WJ_A")" != being-made ] ||
            die2 "niwa is still making an instance for $UNIT, so it can't be told; run this again once it's done"
        die2 "niwa's listing can't be read ($(jq -r '.reason' <<< "$WJ_A")), so $UNIT's instance can't be told" ;;
esac

VERDICT=$(up_outcome "$T/prs.json") || die2 "the pull requests read are not a list"
if [ "$VERDICT" = ended ]; then
    # A live worker whose branch holds work no merge carries: teardown
    # wouldn't remove it, so the unit can't close as ended or handled yet.
    if [ "$INSTANCE" = present ] && [ -n "$UBRANCH" ]; then
        up_branch_ahead "$UREPO" "$UBRANCH" "$T/prs.json" > "$T/ahead" || refuse unreadable "$UP_WHY"
        AHEAD=$(cat "$T/ahead")
        [ "$AHEAD" = 0 ] || refuse unmerged-work \
            "$UBRANCH in $UREPO holds $AHEAD commits beyond the default branch that no merged pull request carries, and $UNIT's instance is present; get the work into a pull request, or have the worker removed, and tick the off-path event again" \
            "$UBRANCH"
    fi
    jq -e '. != null' "$T/decision.json" >/dev/null && VERDICT=handled
fi

# The Side effects merge row a landed write drops (the merge at the head it
# writes), kept with its position so a withdrawal can put it back; null when
# nothing merged onto the default branch, since no other write drops one.
MR=null
if [ "$VERDICT" = landed ]; then
    MHEAD=$(up_latest_merge "$T/prs.json" | jq -r '.head_oid // ""')
    MR=$(bash "$HERE/state-holding.sh" --session "$SESSION" --topic "$UNIT" --merge-row "$MHEAD")
    case $? in
        0) ;;
        65) die2 "the record's Side effects can't be kept for a withdrawal; repair it and tick again" ;;
        *) die2 "the Side effects read failed" ;;
    esac
    jq -e 'type == "null" or type == "object"' <<< "$MR" > /dev/null || die2 "the Side effects read printed no merge row"
fi
jq -n --arg v "$VERDICT" --arg u "$UNIT" --argjson visit "$CUR" --slurpfile p "$T/prs.json" \
    --arg i "$INSTANCE" --arg r "$REASON" --arg c "$PR_CELL" --arg h "$PRIOR_HEAD" \
    --arg repo "$UREPO" --arg b "$UBRANCH" --slurpfile dec "$T/decision.json" --argjson mr "$MR" --argjson row "$ROW" \
    '{verdict: $v, unit: $u, visit: $visit, prs: $p[0], instance: $i, decision: $dec[0], reason: $r,
      prior: {pr_cell: $c, verified_head: $h, repo: $repo, branch: $b, merge_row: $mr,
        merged_pull_request: ($row.merged_pull_request // null)}}' > "$T/facts.json" || die2 "cannot build the facts"
echo "$PROG: $VERDICT: $UNIT (merged: $(up_merged_list "$T/prs.json"); closed: $(up_closed_list "$T/prs.json")); instance $INSTANCE" >&2
KS=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state off_path_facts --file "$T/facts.json" --key coord/off_path_facts.json) \
    || die2 "cannot store the facts"
bl_seal "$SESSION" off_path_facts "$VERDICT $UNIT keyseal:${KS#sealed:}" 0 || exit 2
