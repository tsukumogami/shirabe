#!/usr/bin/env bash
# coord-verdict.sh -- the gate every /coordinate check state routes on.
#
# A check state's default action prints one sealed verdict token, which the
# engine captures; its one gate runs this script over the substituted capture.
# The script checks the seal against the session log (the token must come
# from the latest entry into this state) and exits with the verdict word's
# code from the fixed table below. Each code has its own `when` arm in
# coordinate.md; a code with no arm leaves the state gate-blocked.
#
# Usage: coord-verdict.sh --session S --state ST --capture "<token> sealed:<seq>:<hash>"
# Exit codes: the verdict's code (10 and up); 1 the seal is invalid or stale;
# 2 the log can't be read; 3 an unknown verdict word (a bug: the table and the
# script disagree); 4 a verdict that holds the state by design (`waiting`,
# `land-blocked`: the coordinator's next action changes it); 64 usage. Both 3
# and 4 have no arm, so the state stays gate-blocked; stderr says which. koto
# shows a failed gate's stderr in the tick, its last line as the finding's
# message, so a hold at record or verified_confirm also prints there what
# state-confirm.sh expects and, last, why it isn't met yet (hold_detail).
#
# The table is pinned by coord-verdict-table_test.sh against every template
# arm. Two codes have no arm on purpose: `reconciled` (140) is routed by the
# reconcile feature's reconcile_pass state (shirabe#406), and
# `release-pending` (59) holds a release state, whose next tick re-runs its
# read once the coordinator has run the hand-back's write.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= STATE= CAPTURE=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || exit 64; SESSION=$2; shift 2 ;;
        --state) [ $# -ge 2 ] || exit 64; STATE=$2; shift 2 ;;
        --capture) [ $# -ge 2 ] || exit 64; CAPTURE=$2; shift 2 ;;
        *) exit 64 ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$STATE" ] && [ -n "$CAPTURE" ] || exit 64

bash "$HERE/coord-log.sh" check --session "$SESSION" --state "$STATE" --sealed "$CAPTURE" >/dev/null
rc=$?
[ $rc -eq 0 ] || exit $(( rc == 2 ? 2 : 1 ))

# hold_detail: the expectation and the reason state-confirm.sh stored for this
# visit, one line each. The key is another step's when it doesn't say `waiting`
# or its visit isn't the entry the checked seal names; then, or when it can't
# be read, no value is printed. It never changes the exit code.
hold_detail() {
    local seal=${CAPTURE##* sealed:} d
    if d=$("${KOTO_BIN:-koto}" context get "$SESSION" coord/record_confirm.json </dev/null 2>/dev/null \
        | jq -er --arg s "$STATE" --arg n "${seal%%:*}" '
            def line: gsub("[[:cntrl:]]+"; " ");
            select(.verdict == "waiting" and .visit == $n and (.expectation | length) > 0 and (.reason | length) > 0)
            | "\($s) expects: \(.expectation | line)", "\($s) not met: \(.reason | line)"' 2>/dev/null); then
        printf '%s\n' "$d" >&2
    else
        echo "coord-verdict: what $STATE expects, and why it isn't met, couldn't be read for this visit (coord/record_confirm.json): tick again, and the check writes it again" >&2
    fi
}

WORD=${CAPTURE%% *}
# record_find's `predecessor` names the earlier rotation's session
# (`predecessor coordinate-<slug>-<stamp>`), which predecessor_carry carries;
# it routes as its own word. Any other predecessor (a pull request number, or
# the retired handoff file's `handoff:<sha>`) is no verdict.
if [ "$WORD" = predecessor ]; then
    REST=${CAPTURE#predecessor }; REST=${REST%% *}
    if [[ $REST =~ ^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$ ]]; then WORD=predecessor-session; else WORD="predecessor $REST"; fi
fi
case "$WORD" in
    # record_find
    found) exit 10 ;; none) exit 11 ;; stale-branch) exit 12 ;; unopened) exit 13 ;;
    foreign) exit 14 ;; ambiguous) exit 15 ;; malformed) exit 16 ;;
    # record_find (a discipline rotation, with unreadable 172)
    first) exit 205 ;; predecessor-session) exit 206 ;;
    # teardown_defect (the teardown's fail-closed end: a defect entry, no question)
    defect-recorded) exit 204 ;;
    # start, start_posture
    active) exit 20 ;; discipline) exit 21 ;; not-active) exit 22 ;;
    readable) exit 25 ;; unread) exit 26 ;;
    # take_roadmap, take_milestone (take_milestone also with unknown-topic 46)
    take-free) exit 23 ;; take-own) exit 24 ;; take-held) exit 27 ;; take-done) exit 28 ;;
    # take_roadmap_write, take_milestone_write
    take-confirmed) exit 29 ;; take-crowded) exit 56 ;; take-dropped) exit 57 ;;
    # release_roadmap_stopped, release_roadmap_handed_over, release_roadmap_declined, release_milestone
    released) exit 58 ;; release-pending) exit 59 ;;
    # pick_facts
    pick) exit 30 ;; scope-complete) exit 31 ;; rotation-over) exit 32 ;;
    nothing-free) exit 33 ;; release-owed) exit 34 ;; pick-unread) exit 35 ;;
    # dispatch_check
    ok) exit 40 ;; deferral-open) exit 41 ;; record-changed) exit 42 ;; at-cap) exit 43 ;; duplicate-topic) exit 44 ;;
    decision-owed) exit 45 ;;
    # dispatch_check, merged_facts and off_path_facts: the evidence's unit is no topic they can act on
    unknown-topic) exit 46 ;; unresolved-topic) exit 47 ;;
    # dispatch_check and land: a pause in the record holds the dispatch or the merge
    paused) exit 48 ;;
    # dispatch_check, roadmap_close (a milestone's verdict is owed: no worker for it, no close)
    verdict-owed) exit 49 ;;
    # record, verified_confirm ("waiting" holds the state: exit 4 below)
    confirmed) exit 50 ;; conflict) exit 52 ;; moved) exit 53 ;; directed) exit 54 ;;
    # record (an off-path outcome written and confirmed, on to teardown)
    off-path-closed) exit 55 ;;
    # report_facts
    holding) exit 60 ;; unknown) exit 61 ;; refused) exit 62 ;; link) exit 63 ;; progress) exit 64 ;;
    # verify_board
    verified) exit 70 ;; unverified) exit 71 ;; pending) exit 72 ;;
    board-unreadable) exit 73 ;; not-open) exit 74 ;; unlinked) exit 75 ;; check-unreadable) exit 76 ;;
    no-pr) exit 77 ;; not-run) exit 78 ;; unevidenced) exit 79 ;;
    # land
    permit) exit 80 ;; deny) exit 81 ;; confirm) exit 82 ;; unready) exit 83 ;; dirty) exit 84 ;; held) exit 85 ;;
    uncalled) exit 86 ;;
    # merge_confirm, merged_facts
    merged) exit 90 ;; unconfirmed) exit 91 ;; not-merged) exit 92 ;;
    # quiet_check
    quiet-none) exit 100 ;; first-silence) exit 101 ;; second-silence) exit 102 ;;
    # roadmap_held_take, roadmap_held_check, roadmap_held_close (roadmap-held.sh)
    held-off) exit 110 ;; held-declined) exit 112 ;;
    # roadmap_held_take
    held-taken) exit 111 ;;
    # roadmap_held_check
    held-ok) exit 113 ;;
    # roadmap_held_check, roadmap_held_close
    held-closed) exit 114 ;; held-merged-early) exit 115 ;; held-unlinked) exit 116 ;;
    held-setting-changed) exit 117 ;;
    # roadmap_held_check, roadmap_held_close, roadmap_hand_back
    held-blocked) exit 118 ;;
    # roadmap_held_close
    held-merged) exit 119 ;; held-ready-waiting) exit 120 ;; held-refresh-pending) exit 121 ;;
    # roadmap_hand_back
    held-clear) exit 122 ;;
    # roadmap_close
    ready) exit 130 ;; features-open) exit 131 ;; holdings) exit 132 ;;
    side-effects) exit 133 ;; deferrals) exit 134 ;; closed) exit 135 ;; decisions) exit 136 ;;
    findings) exit 137 ;;
    # reconcile_pass, the reconcile feature's state (shirabe#406)
    reconciled) exit 140 ;;
    # decision_next
    carry) exit 150 ;; unrecorded-open) exit 151 ;; unrecorded-answer) exit 152 ;; unrecorded-evidence) exit 153 ;;
    unrecorded-raise) exit 154 ;; withdraw) exit 155 ;; reply) exit 156 ;; redirect) exit 157 ;;
    escalate) exit 158 ;; take) exit 159 ;; verdict) exit 160 ;; clear) exit 161 ;; clear-report) exit 162 ;;
    # report_questions (with none 11), off_path_facts (unreadable)
    questions) exit 170 ;; overflow) exit 171 ;; unreadable) exit 172 ;;
    # escalate, decision_withdraw, decision_reply, decision_redirect (with refused 62)
    message) exit 180 ;;
    # surface_check (with refused 62)
    accepted) exit 190 ;; own-step) exit 191 ;;
    # teardown_handoff
    handoff-ready) exit 200 ;; handoff-refused) exit 201 ;;
    # teardown_confirm
    teardown-confirmed) exit 202 ;; teardown-incomplete) exit 203 ;;
    # rebrief_record
    rebrief-told) exit 210 ;; rebrief-pending) exit 211 ;; rebrief-gone) exit 212 ;;
    # finding_facts (with refused 62, unreadable 172)
    finding-new) exit 220 ;; ask-owed) exit 221 ;; ask-pending) exit 222 ;; account-in) exit 223 ;;
    ask-expired) exit 224 ;; fix-pending) exit 225 ;; closable) exit 226 ;; stopgap-live) exit 227 ;;
    settled) exit 228 ;; fix-in) exit 229 ;; person-owed) exit 230 ;;
    judge-owed) exit 231 ;;
    # off_path_facts (with unreadable 172)
    landed) exit 240 ;; open-pr) exit 241 ;; ended) exit 242 ;; handled) exit 243 ;; bad-decision) exit 244 ;;
    unmerged-work) exit 245 ;;
    # checks_facts (with refused 62, closed 135, unreadable 172)
    failed) exit 250 ;; passed-early) exit 251 ;; passed-ready) exit 252 ;; stale) exit 253 ;;
    waiting|land-blocked)
        echo "coord-verdict: $WORD: $STATE stays here until your next action changes what it reads" >&2
        case "$WORD $STATE" in "waiting record"|"waiting verified_confirm") hold_detail ;; esac
        exit 4 ;;
    *) echo "coord-verdict: unknown verdict word [$WORD] for $STATE" >&2; exit 3 ;;
esac
