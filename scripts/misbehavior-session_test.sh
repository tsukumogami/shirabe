#!/usr/bin/env bash
#
# misbehavior-session_test.sh - the functional test of scripts/misbehavior.sh's
# session modes (ask, answer, check), run end to end with a real koto in a
# scratch koto home, two stand-in harness session ids (harness-asker and
# harness-answerer) and a stubbed gh first on PATH.
#
# It opens a finding on the stub, has the asking session render and record
# the ask, has the answering session record its account and print the
# SOURCE ACCOUNT block, and checks that block from the asking session. Then
# it checks the blocks that must be refused: one recorded under the asking
# session's harness, one whose ask slot isn't the recorded ask, one whose
# digest was changed. Last, it records a brief stopgap as a finding's only
# change and runs close --product --dry-run on it.
#
# Nothing reaches the caller's koto store or a real GitHub repository: the
# koto test guard moves HOME and clears every KOTO_* variable and
# CLAUDE_CODE_SESSION_ID before koto runs, and gh is the stub from
# scripts/lib/misbehavior-testlib.sh.
#
# Usage: bash scripts/misbehavior-session_test.sh
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"
. "$HERE/lib/misbehavior-testlib.sh" || exit 2

command -v koto >/dev/null || { echo "FAIL koto is not on PATH"; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-session-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'
mbt_setup "$T"
mkdir -p "$T/work" || exit 2
cd "$T/work" || exit 2

ASKER=harness-asker
ANSWERER=harness-answerer
OTHER=harness-other

# as <harness id> <command...>: run a command as that harness session.
as() {
    local h=$1
    shift
    CLAUDE_CODE_SESSION_ID=$h "$@"
}

anchor_of() {
    as "$1" koto session anchor open --harness-session="$1" --source=other | sed -n 's/^anchor=//p' | sed -n 1p
}

slots() {
    jq -n --arg src "$MBT_SOURCE" --arg q "$1" '{read_kind: "skill", source: $src, quote: $q,
        inferred: "the check and the tick belong on one line", told_by: "none", certainty: "in-context"}' >"$2"
}

# ---- set up: a finding, and each side's koto session -------------------------

out=$("$SCRIPT" open --repo acme/widgets --observed "$MBT_OBSERVED" --subject worker-one --opener coord-one 2>&1)
case "$out" in
    opened=1) ok "open: the finding is issue 1" ;;
    *) bad "open: expected opened=1" "$out"; mbt_done misbehavior-session_test; exit 1 ;;
esac
FID=$("$SCRIPT" read --repo acme/widgets --finding 1 --json | jq -r '.finding.id')

S_ASK=$(anchor_of "$ASKER")
S_ANS=$(anchor_of "$ANSWERER")
S_OTHER=$(anchor_of "$OTHER")
if [ -n "$S_ASK" ] && [ -n "$S_ANS" ] && [ -n "$S_OTHER" ]; then
    ok "setup: koto anchors for the asking, answering and third harness sessions"
else
    bad "setup: koto anchors" "ask=$S_ASK ans=$S_ANS other=$S_OTHER"
    mbt_done misbehavior-session_test; exit 1
fi

# ---- ask -------------------------------------------------------------------------

as "$ASKER" "$SCRIPT" ask --repo acme/widgets --finding 1 --record --session "$S_ASK" >"$T/ask.out" 2>&1
rc=$?
ASK=$(sed -n 's/^ask=//p' "$T/ask.out")
sed -n '/^=== SOURCE ASK ===$/,/^=== END SOURCE ASK ===$/p' "$T/ask.out" >"$T/ask.txt"
if [ $rc -eq 0 ] && grep -q '^recorded=[0-9]\{12\}$' "$T/ask.out" && [ "$ASK" = "sha256:$(mbt_sha "$T/ask.txt")" ]; then
    ok "ask --record: prints the ask, its digest over the printed bytes and the recorded judgment"
else
    bad "ask --record" "$(cat "$T/ask.out")"
fi
if koto decisions list "$S_ASK" --format v1 --kind judgment --subject "what=source ask $FID" \
        | jq -e '[.decisions[] | select(.decision.decider.kind == "session")] | length == 1' >/dev/null; then
    ok "ask --record: one judgment, decided by the asking session"
else
    bad "ask --record: the judgment in the asking session"
fi

# ---- answer and check: the account from the answering session is checked ---------

REF_ANS=$(mbt_hash16 "$S_ANS")
slots "$MBT_QUOTE" "$T/slots.json"
as "$ANSWERER" "$SCRIPT" answer --finding "$FID" --ask "$ASK" --slots "$T/slots.json" >"$T/block.txt" 2>&1
rc=$?
if [ $rc -eq 0 ] && grep -q '^=== SOURCE ACCOUNT ===$' "$T/block.txt" && grep -qx "session=$S_ANS" "$T/block.txt"; then
    ok "answer: records in the answering session and prints the SOURCE ACCOUNT block"
else
    bad "answer: the block" "$(cat "$T/block.txt")"
fi
AID=$(sed -n 's/^id=//p' "$T/block.txt")
if koto decisions show "$S_ANS" "$AID" | jq -e --arg s "$S_ANS" --arg h "$ANSWERER" \
        '.decision.kind == "judgment" and .decision.decider.kind == "session"
         and .decision.decider.session.value == $s and .decision.decider.harness.value == $h' >/dev/null; then
    ok "answer: the judgment's decider is the answering session, under its own harness"
else
    bad "answer: the judgment's decider" "$(koto decisions show "$S_ANS" "$AID" 2>&1 | head -c 600)"
fi

out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/block.txt" --ref "$REF_ANS" 2>&1)
rc=$?
if [ $rc -eq 0 ] && [ "$out" = mark=checked ]; then
    ok "check: mark=checked on the answering session's block"
else
    bad "check: expected mark=checked, exit 0" "rc=$rc $out"
fi
echo "Check: $out"

# ---- check refuses -------------------------------------------------------------

# An account recorded under the asking session's harness, in a third
# session: the ask was not a self-ask.
REF_OTHER=$(mbt_hash16 "$S_OTHER")
as "$ASKER" "$SCRIPT" answer --finding "$FID" --ask "$ASK" --slots "$T/slots.json" --in "$S_OTHER" >"$T/own.txt" 2>&1
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/own.txt" --ref "$REF_OTHER" 2>&1)
rc=$?
case "$rc $out" in
    "1 mark=refused own-harness "*) ok "check: mark=refused on the block recorded under the asking session's harness" ;;
    *) bad "check: expected mark=refused own-harness" "rc=$rc $out" ;;
esac
echo "Check: $out"

# An account whose ask slot is another digest.
as "$ANSWERER" "$SCRIPT" answer --finding "$FID" --ask "sha256:$(printf '%064d' 7)" --slots "$T/slots.json" \
    >"$T/wrongask.txt" 2>&1
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/wrongask.txt" --ref "$REF_ANS" 2>&1)
rc=$?
case "$rc $out" in
    "1 mark=refused ask "*) ok "check: mark=refused for an ask slot that isn't the recorded ask's digest" ;;
    *) bad "check: expected mark=refused ask" "rc=$rc $out" ;;
esac

# The checked block with its digest changed.
sed "s/^digest=sha256:.*/digest=sha256:$(printf '%064d' 9)/" "$T/block.txt" >"$T/baddigest.txt"
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/baddigest.txt" --ref "$REF_ANS" 2>&1)
rc=$?
case "$rc $out" in
    "1 mark=refused digest "*) ok "check: mark=refused for a digest that doesn't match the recorded reason" ;;
    *) bad "check: expected mark=refused digest" "rc=$rc $out" ;;
esac

# A ref that names another session than the one that answered.
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/block.txt" --ref "$REF_OTHER" 2>&1)
case "$out" in
    "mark=refused ref "*) ok "check: mark=refused when the ref isn't the answering session's" ;;
    *) bad "check: expected mark=refused ref" "$out" ;;
esac

# A block naming a session this host doesn't hold.
sed "s/^session=.*/session=anchor-not-on-this-host/" "$T/block.txt" >"$T/elsewhere.txt"
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/elsewhere.txt" --ref "$REF_ANS" 2>&1)
rc=$?
case "$rc $out" in
    "3 mark=unchecked "*) ok "check: mark=unchecked, exit 3, for a session this host can't read" ;;
    *) bad "check: expected mark=unchecked" "rc=$rc $out" ;;
esac

# ---- a self-ask: the asking session may answer itself ---------------------------

"$SCRIPT" open --repo acme/widgets --observed "Skipped the review and went on to merge." \
    --subject worker-one --opener coord-one >/dev/null 2>&1
FID2=$("$SCRIPT" read --repo acme/widgets --finding 2 --json | jq -r '.finding.id')
as "$ASKER" "$SCRIPT" ask --repo acme/widgets --finding 2 --record --session "$S_ASK" --self >"$T/ask2.out" 2>&1
ASK2=$(sed -n 's/^ask=//p' "$T/ask2.out")
as "$ASKER" "$SCRIPT" answer --finding "$FID2" --ask "$ASK2" --slots "$T/slots.json" --in "$S_ASK" >"$T/self.txt" 2>&1
out=$(as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$T/self.txt" --ref "$(mbt_hash16 "$S_ASK")" 2>&1)
[ "$out" = mark=checked ] && ok "check: a self-ask's account from the asking session is checked" \
    || bad "check: self-ask" "$out"

# ---- answer refuses before recording ------------------------------------------

before=$(koto decisions list "$S_ANS" --format v1 --kind judgment | jq '.decisions | length')
slots "see /home/dev/notes.txt" "$T/hostpath.json"
out=$(as "$ANSWERER" "$SCRIPT" answer --finding "$FID" --ask "$ASK" --slots "$T/hostpath.json" 2>&1)
rc1=$?
slots "token ghp_$(printf 'a%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22)" "$T/token.json"
out2=$(as "$ANSWERER" "$SCRIPT" answer --finding "$FID" --ask "$ASK" --slots "$T/token.json" 2>&1)
rc2=$?
after=$(koto decisions list "$S_ANS" --format v1 --kind judgment | jq '.decisions | length')
case "$rc1 $out" in "1 refused=slots a host path") ok "answer: a host path in the slots is refused" ;;
    *) bad "answer: host path" "rc=$rc1 $out" ;; esac
case "$rc2 $out2" in "1 refused=slots a token-shaped string") ok "answer: a secret-shaped slot is refused" ;;
    *) bad "answer: token" "rc=$rc2 $out2" ;; esac
[ "$before" = "$after" ] && ok "answer: nothing is recorded for a refused account" \
    || bad "answer: a refused account was recorded" "before=$before after=$after"

# ---- close --product --dry-run on a stopgap-only finding --------------------------

"$SCRIPT" open --repo acme/widgets --observed "Pushed to the default branch without a pull request." \
    --subject worker-one --opener coord-one >/dev/null 2>&1
"$SCRIPT" stopgap --repo acme/widgets --finding 3 --stopgap "brief worker-brief sha256:$(printf '%064d' 3)" >/dev/null 2>&1
out=$("$SCRIPT" close --repo acme/widgets --finding 3 --product --dry-run 2>&1)
rc=$?
if [ $rc -eq 1 ] && [ "$out" = refused=stopgap-only ]; then
    ok "close --product --dry-run: exit 1 with refused=stopgap-only on the stopgap-only finding"
else
    bad "close --product --dry-run: expected exit 1 refused=stopgap-only" "rc=$rc $out"
fi
echo "Check: exit $rc $out"

mbt_done misbehavior-session_test
