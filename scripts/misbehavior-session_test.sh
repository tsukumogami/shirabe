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
# A worker answers to two names, its session name and its workflow session's,
# and the ask's ref may hash either. The section "a worker known by two names"
# checks an account by both: from a workflow session (harness-worker), from an
# anchor (harness-answerer) and from another worker (harness-other), and with no
# session name recorded.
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
# `answer` reads a job entry from this directory, and must never read the caller's.
unset CLAUDE_JOB_DIR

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

# ---- a worker known by two names: its session name and its workflow session ------
#
# The ask's ref may be the hash of either. `answer` takes the session name from
# the worker's own job entry, a state.json with the session's id and name, so a
# case that records a name writes one first.

WORKER=harness-worker
cat >"$T/unit.md" <<'EOF'
---
name: unit
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      step:
        type: string
        required: false
  done:
    terminal: true
---

## work

Do the work.

## done

Done.
EOF

# job <dir> <session id> <name>: a job entry.
job() {
    mkdir -p "$T/$1" || exit 2
    jq -n --arg s "$2" --arg n "$3" '{sessionId: $s, name: $n}' >"$T/$1/state.json"
}

# checked_with <block> <ref>: the mark the asking session gives the block.
checked_with() { as "$ASKER" "$SCRIPT" check --session "$S_ASK" --block "$1" --ref "$2" 2>&1; }

expect_mark() {
    case "$3" in "$2"*) ok "$1" ;; *) bad "$1" "expected $2; got $3" ;; esac
}
REFUSED_REF="mark=refused ref the account's session isn't the one the ask went to"
NO_NAME="misbehavior.sh: no session name is recorded with this account"

# The worker's anchor holds one live workflow session, issue_7, and its session
# name is worker-one: the name the finding was opened with.
S_WORK=$(anchor_of "$WORKER")
as "$WORKER" env KOTO_ANCHOR="$S_WORK" koto init issue_7 --template "$T/unit.md" >"$T/init.out" 2>&1 \
    || bad "setup: the worker's workflow session" "$(cat "$T/init.out")"
job job-worker "$WORKER" worker-one
REF_NAME=$(mbt_hash16 worker-one)
as "$WORKER" env CLAUDE_JOB_DIR="$T/job-worker" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/two.txt" 2>"$T/two.err"
grep -qx 'session=issue_7' "$T/two.txt" && ok "answer: with no --in, records in the worker's workflow session" \
    || bad "answer: the worker's workflow session" "$(cat "$T/two.txt" "$T/two.err")"
[ ! -s "$T/two.err" ] && ok "answer: says nothing on stderr when the session name is recorded" \
    || bad "answer: stderr with a session name" "$(cat "$T/two.err")"
expect_mark "check: a ref from the worker's session name is checked on its workflow session's account" \
    "mark=checked" "$(checked_with "$T/two.txt" "$REF_NAME")"
expect_mark "check: a ref from the workflow session is checked too" \
    "mark=checked" "$(checked_with "$T/two.txt" "$(mbt_hash16 issue_7)")"
expect_mark "check: a ref from neither name is refused" \
    "$REFUSED_REF" "$(checked_with "$T/two.txt" "$(mbt_hash16 worker-two)")"
if grep -q "worker-one\|$REF_NAME" "$T/two.txt"; then
    bad "answer: the block holds the session name or its hash" "$(cat "$T/two.txt")"
else
    ok "answer: the block holds neither the session name nor its hash"
fi

# A name's hash typed into the block can't get the account checked: the block is
# refused as malformed.
sed "s/^id=.*/&\\
name=$REF_NAME/" "$T/block.txt" >"$T/typed.txt"
expect_mark "check: a name typed into the block is refused as malformed" \
    "mark=refused malformed block" "$(checked_with "$T/typed.txt" "$REF_NAME")"

# Both names the same.
job job-same "$WORKER" issue_7
as "$WORKER" env CLAUDE_JOB_DIR="$T/job-same" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/same.txt" 2>&1
expect_mark "check: a worker whose two names are the same is checked" \
    "mark=checked" "$(checked_with "$T/same.txt" "$(mbt_hash16 issue_7)")"

# From the anchor, for a session that drives no workflow.
job job-anchor "$ANSWERER" worker-three
as "$ANSWERER" env CLAUDE_JOB_DIR="$T/job-anchor" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/anchor.txt" 2>&1
grep -qx "session=$S_ANS" "$T/anchor.txt" && ok "answer: a session with no workflow records in its anchor" \
    || bad "answer: from the anchor" "$(cat "$T/anchor.txt")"
expect_mark "check: an account from the anchor is checked by the session name" \
    "mark=checked" "$(checked_with "$T/anchor.txt" "$(mbt_hash16 worker-three)")"
expect_mark "check: an account from the anchor is checked by the anchor's name" \
    "mark=checked" "$(checked_with "$T/anchor.txt" "$REF_ANS")"

# Another worker answers an ask that went to worker-one: from its own session,
# and into worker-one's workflow session.
job job-other "$OTHER" worker-two
as "$OTHER" env CLAUDE_JOB_DIR="$T/job-other" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/another.txt" 2>&1
expect_mark "check: another worker's account is refused with the ref reason" \
    "$REFUSED_REF" "$(checked_with "$T/another.txt" "$REF_NAME")"
as "$OTHER" env CLAUDE_JOB_DIR="$T/job-other" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" --in issue_7 >"$T/into.txt" 2>&1
expect_mark "check: another worker's account in worker-one's workflow session is refused by worker-one's name" \
    "$REFUSED_REF" "$(checked_with "$T/into.txt" "$REF_NAME")"

# No session name to record: no job entry, one of another session, one that
# can't be read or holds no usable name, and no harness session to match it to.
# answer still records the account and says so, and the marks are those of an
# account recorded without a name.
as "$WORKER" env -u CLAUDE_JOB_DIR "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/nojob.txt" 2>"$T/nojob.err"
job job-stale harness-before-resume worker-one
as "$WORKER" env CLAUDE_JOB_DIR="$T/job-stale" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
    --slots "$T/slots.json" >"$T/stale.txt" 2>"$T/stale.err"
mkdir -p "$T/job-nofile" "$T/job-broken" "$T/job-cut" "$T/job-noname" "$T/job-number" || exit 2
printf '{"sessionId": "%s", "name": ' "$WORKER" >"$T/job-broken/state.json"
printf '{"sessionId": "%s"}\n' "$WORKER" >"$T/job-noname/state.json"
printf '{"sessionId": "%s", "name": "worker-one"}\n{' "$WORKER" >"$T/job-cut/state.json"
printf '{"sessionId": "%s", "name": 7}\n' "$WORKER" >"$T/job-number/state.json"
job job-empty "$WORKER" ""
for c in nofile broken cut noname number empty; do
    as "$WORKER" env CLAUDE_JOB_DIR="$T/job-$c" "$SCRIPT" answer --finding "$FID" --ask "$ASK" \
        --slots "$T/slots.json" >"$T/$c.txt" 2>"$T/$c.err"
done
job job-noharness "" worker-one
as "$WORKER" env -u CLAUDE_CODE_SESSION_ID CLAUDE_JOB_DIR="$T/job-noharness" "$SCRIPT" answer --finding "$FID" \
    --ask "$ASK" --slots "$T/slots.json" --in issue_7 >"$T/noharness.txt" 2>"$T/noharness.err"
for c in nojob stale nofile broken cut noname number empty noharness; do
    if [ "$(wc -l <"$T/$c.err" | tr -d ' ')" = 1 ] && grep -qF "$NO_NAME" "$T/$c.err"; then
        ok "answer: $c: one stderr line says no session name is recorded"
    else
        bad "answer: $c: the stderr line" "$(cat "$T/$c.err")"
    fi
    expect_mark "check: $c: a ref from the session name is refused" "$REFUSED_REF" "$(checked_with "$T/$c.txt" "$REF_NAME")"
    expect_mark "check: $c: a ref from the workflow session is checked" "mark=checked" \
        "$(checked_with "$T/$c.txt" "$(mbt_hash16 issue_7)")"
done

# Evidence that isn't exactly one well-formed session name counts as none.
# evidence_case <what> <evidence...>: record the account in the worker's
# workflow session with that evidence, and check it against both names.
evidence_case() {
    local what=$1 id e args=()
    shift
    sed -n 's/^account=//p' "$T/two.txt" | tr -d '\n' >"$T/ev.json"
    for e in "$@"; do args+=(--evidence "$e"); done
    id=$(as "$WORKER" koto decisions record issue_7 --kind judgment --outcome settled --by session \
        --subject "what=source account $FID" "${args[@]}" --reason "$(cat "$T/ev.json")" | jq -r '.id // empty')
    sed "s/^id=.*/id=$id/" "$T/two.txt" >"$T/ev.txt"
    expect_mark "check: $what: a ref from the session name is refused" "$REFUSED_REF" "$(checked_with "$T/ev.txt" "$REF_NAME")"
    expect_mark "check: $what: a ref from the workflow session is checked" "mark=checked" \
        "$(checked_with "$T/ev.txt" "$(mbt_hash16 issue_7)")"
}
evidence_case "evidence with no session name" "context:notes.md"
evidence_case "a malformed session name" "session-name:${REF_NAME}00"
evidence_case "two session names" "session-name:$REF_NAME" "session-name:$(mbt_hash16 worker-two)"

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
