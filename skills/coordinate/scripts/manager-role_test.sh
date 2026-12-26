#!/usr/bin/env bash
# manager-role_test.sh -- the manager role text states its standing
# procedure, offline (no koto).
#
# Reads references/loop.md's "The Manager's Standing Procedure" section and
# SKILL.md's Manager list. Covers: the section exists and SKILL.md's Manager
# list points at it; a manager nothing dispatched reports to the person who
# started it, and records that person as its escalation target without
# asking; it reviews each worker pull request for fit with its roadmap item
# and with the lane's other open pull requests, and records the result on the
# pull request; it merges what passes, CI green, when its grant covers the
# merge; it tears down a finished worker once it has reported and its pull
# request is merged or closed; a merge or teardown the grant doesn't cover
# goes to the escalation target, who may be a person; it asks nothing at
# start about a step its grant covers; and a brief's explicit narrowing or the
# parent's word still decides; and it never approves a verdict pull request it
# wrote, which its director approves, or the person who started it. SKILL.md's
# Manager list says the lane's review, merge, close, leave-open, order and
# assignment decisions are the manager's, reported afterwards, and what still
# goes up; its Director list says a director returns such a decision and
# answers for that. Also SKILL.md's one carve-out from "never
# koto next --to": a move on a run this session opened, citing a decision
# entry recorded in that run that names the state, which the escalation
# target decides.
#
# Usage: bash skills/coordinate/scripts/manager-role_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$HERE/.." && pwd)
LOOP="$SKILL_DIR/references/loop.md"
SKILL="$SKILL_DIR/SKILL.md"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# section: the body of loop.md's "## The Manager's Standing Procedure", joined
# onto one line so a phrase may wrap.
SECTION=$(awk '/^## The Manager'"'"'s Standing Procedure$/ {p = 1; next} p && /^## / {exit} p' "$LOOP" | tr '\n' ' ' | tr -s ' ')
# manager: SKILL.md's Manager list, joined the same way.
MANAGER=$(awk '/^\*\*Manager\*\*$/ {p = 1; next} p && /^\*\*/ {exit} p' "$SKILL" | tr '\n' ' ' | tr -s ' ')

# director: SKILL.md's Director list, which ends at the next section.
DIRECTOR=$(awk '/^\*\*Director\*\*$/ {p = 1; next} p && (/^\*\*/ || /^## /) {exit} p' "$SKILL" | tr '\n' ' ' | tr -s ' ')

has() { # has <label> <text> <phrase>
    case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing: $3" ;; esac
}

[ -n "$SECTION" ] && ok "loop.md has The Manager's Standing Procedure" \
    || bad "loop.md has The Manager's Standing Procedure" "no such section in $LOOP"
has "SKILL.md's Manager list points at the procedure" "$MANAGER" "\"The Manager's Standing Procedure\""

has "nothing dispatched it: it reports to the person who started it" "$SECTION" \
    "When nothing dispatched you, report to the person who started you"
has "that person is recorded as the escalation target without asking" "$SECTION" \
    "record that person as your escalation target without asking"
has "it reviews each worker pull request for fit with its roadmap item" "$SECTION" \
    "for fit with the roadmap item it serves"
has "and with the lane's other open pull requests" "$SECTION" \
    "and with the lane's other open pull requests"
has "it records the review's result on the pull request" "$SECTION" \
    "record the result on the pull request"
has "it merges what passes, CI green, when the grant covers the merge" "$SECTION" \
    "Merge what passes, with CI green, when your grant covers the merge"
has "it tears down a finished worker" "$SECTION" \
    "Tear down each finished worker once it has reported and its pull request is merged or closed"
has "a merge or teardown the grant doesn't cover goes to the escalation target" "$SECTION" \
    "A merge or teardown your grant doesn't cover goes to your escalation target:"
case "$SECTION" in *"never to a person"*) bad "it doesn't say never to a person, since the escalation target may be one" "found: never to a person" ;;
    *) ok "it doesn't say never to a person, since the escalation target may be one" ;; esac
has "it asks nothing at start about a step the grant covers" "$SECTION" \
    "Ask nothing at start about a merge, close or teardown your grant covers"
has "a brief's explicit narrowing or the parent's word still decides" "$SECTION" \
    "A brief line that explicitly narrows your grant, or your parent's word, still decides"

has "it never approves its own verdict pull request" "$SECTION" \
    "You never approve a verdict pull request you wrote."
has "a dispatched manager's verdict is approved by its director" "$SECTION" \
    "When a director dispatched you, that director approves it, not the owner."
has "otherwise the person who started it approves it" "$SECTION" \
    "Otherwise the person who started you does."

has "the Manager list: the six decisions are the manager's" "$MANAGER" \
    "Decide review, merge, close, leave open, order and who does it for your lane; report it afterwards."
has "  ... only a decision that affects work outside the lane goes up" "$MANAGER" \
    "Bring your director only a decision that affects work outside the lane, and say what."
has "  ... and these still go up" "$MANAGER" \
    "Still send up a step you can't take, a result you can't confirm, your own verdict's approval, and a scope question you're refused, unless the question procedure keeps it open."
has "the Director list: a director returns such a decision and answers for it" "$DIRECTOR" \
    "Return a lane's own decision to its manager, neither answered nor passed up: you're accountable for that."

# SKILL.md's one carve-out from "never koto next --to": the run owner's own
# move on a run it opened, citing its own recorded decision naming the state.
RULES=$(tr '\n' ' ' < "$SKILL" | tr -s ' ')
has "SKILL.md allows only a --to on a run this session opened that cites its decision" "$RULES" \
    "except on a run you opened, after a decision entry in it names the target state"
has "  ... and says the escalation target decides it" "$RULES" \
    "the escalation target decides it"

echo
echo "manager-role: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
