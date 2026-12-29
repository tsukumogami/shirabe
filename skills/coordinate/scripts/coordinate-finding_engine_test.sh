#!/usr/bin/env bash
# coordinate-finding_engine_test.sh -- a misbehavior finding's route through the
# coordinate template, against real koto and the compiled coordinate.md
# (docs/designs/DESIGN-shirabe-finding-source-fix.md): wait's misbehavior
# event, the finding_facts check state and the five write states
# finding_open, finding_ask, finding_trace, finding_judge and finding_close, with
# scripts/misbehavior.sh run by hand where the agent runs it.
#
# Proves, on one run at wait:
#   1. a new observation reaches finding_open; misbehavior.sh open files it,
#      and `opened: filed` with its number reads the issue again at
#      finding_facts, which owes an ask (finding_ask);
#   2. the ask recorded and sent reads ask-pending and returns to wait, and
#      the same observation ticked again files nothing: the issue it filed is
#      read instead, and there is still one issue POST;
#   3. the answering session's SOURCE ACCOUNT block reaches finding_trace
#      (account-in, its check `checked`); the account and the product source
#      written read fix-pending; the fix pull request ticked reaches
#      finding_trace again (fix-in); the fix written reads closable at
#      finding_close; the product close reads settled and returns to wait;
#   4. a tick naming no issue GitHub has reads refused, one whose block is for
#      another finding reads refused, and one whose read fails reads
#      unreadable and names the input it didn't act on, each back at wait;
#   5. a finding whose only change is a stopgap owes a judgment (judge-owed at
#      finding_judge), which needs a reason; judged lost work it owes a person
#      (person-owed at finding_ask), waits on the raised question, and once a person answers
#      local-close reads closable; `close --product` exits 1 with
#      refused=stopgap-only, `closed: refused` reads closable again, and the
#      local close on the person's answer reads settled.
#   6. a third finding, filed and not yet asked: state-handover.sh --check exits
#      1 naming finding-owed #3 ask-owed, the two settled ones raising no gap,
#      and with every feature Done and no holding closeout-read.sh reads
#      findings.
#   7. that third finding, its account naming no source and judged none, is
#      closed by the run with no question to a person; judged authority or
#      owner-words, a finding owes a person and the run's close is refused;
#   8. a person's answer that turns up at the run's own close settles the
#      finding: one koto doesn't have yet returns to wait and stays due at the
#      reconcile, and a recorded one leads to finding_close on that answer;
#   9. a question to a person that koto itself holds open is taken back with
#      the real `shirabe question withdraw`, and the run then closes the
#      finding.
#
# GitHub is two stand-ins behind one `gh` first on PATH: misbehavior.sh's
# calls (`gh api <path>`, `gh api -X ...`, `gh api graphql`) go to the fixture
# stub of scripts/lib/misbehavior-testlib.sh, every other to the coordinate DB
# stand-in. A person's answer, which koto records only from a person's
# prompt, is served by a koto stand-in in front of the real koto for the
# `decisions history` and `decisions show` reads that name it; every other
# koto call goes to the real koto. Every koto call runs under
# koto-test-guard.sh with KOTO_HOME and XDG_CACHE_HOME in the suite's scratch
# tree, and the harness session ids are stand-ins set per call. The fixture
# repository is the placeholder acme/widgets. Needs koto, jq and git; SKIPs
# (exit 0) without one. Case 9 needs a shirabe with `question withdraw` too
# (SHIRABE_BIN, else the tree's target/release/shirabe, else the one on PATH)
# and fails without one.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
# The shirabe on PATH before the lib puts its stand-in there, for a tree with no build.
if { [ -z "${SHIRABE_BIN:-}" ] || [ ! -x "${SHIRABE_BIN:-}" ]; } && [ ! -x "$HERE/../../../target/release/shirabe" ]; then
    SHIRABE_BIN=$(command -v shirabe 2>/dev/null || true)
fi
. "$HERE/testdata/coordinate-engine-lib.sh"
export KOTO_HOME="$HOME/.koto" XDG_CACHE_HOME="$T/cache"
mkdir -p "$XDG_CACHE_HOME"
export MISBEHAVIOR_NOW=2026-12-06T10:00Z

# The misbehavior fixture stub, without its pass/fail tally: this suite
# counts through test-lib.sh's ok/bad.
KEEP_COUNTERS=$(declare -f ok bad)
. "$REPO_ROOT/scripts/lib/misbehavior-testlib.sh" || exit 1
eval "$KEEP_COUNTERS"
KEEP_PATH=$PATH
mbt_setup "$T/mb"
PATH=$KEEP_PATH
export MB_GH="$T/mb/bin/gh"

mv "$T/bin/gh" "$T/bin/gh-db"
cat > "$T/bin/gh" <<'EOF'
#!/bin/sh
# misbehavior.sh's three call shapes go to its fixture stub; the rest to the DB.
if [ "${1-}" = api ]; then
    case "${2-}" in
        -X | graphql) exec "$MB_GH" "$@" ;;
        -*) ;;
        *) [ $# -eq 2 ] && exec "$MB_GH" "$@" ;;
    esac
fi
exec "$(dirname "$0")/gh-db" "$@"
EOF
chmod +x "$T/bin/gh"

REAL_KOTO=$(command -v koto)
export KOTO_ANSWERS="$T/answers"
mkdir -p "$KOTO_ANSWERS"
{
    echo '#!/bin/sh'
    echo '# koto stand-in: a person'"'"'s answer from fixture files, all else to koto.'
    echo 'k() { printf "%s" "$1" | tr -c "A-Za-z0-9._-" _; }'
    echo 'if [ "${1-}" = decisions ] && [ "${2-}" = history ] && [ "${3-}" = -- ] && [ -f "$KOTO_ANSWERS/history-$(k "${4-}")" ]; then cat "$KOTO_ANSWERS/history-$(k "$4")"; exit 0; fi'
    echo 'if [ "${1-}" = decisions ] && [ "${2-}" = show ] && [ -f "$KOTO_ANSWERS/show-$(k "${3-}_${4-}")" ]; then cat "$KOTO_ANSWERS/show-$(k "$3_$4")"; exit 0; fi'
    printf 'exec "%s" "$@"\n' "$REAL_KOTO"
} > "$T/bin/koto"
chmod +x "$T/bin/koto"
akey() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' _; }
# question_reads <question id> [<answer id>]: koto's history of a question
# this run raised, open, or answered by a person in anchor-owner, as koto
# prints each (scripts/fixtures/question-history/ways.json). misbehavior.sh
# looks it up by the run's id. Needs RUN_ID.
question_reads() {
    jq --arg i "$RUN_ID/$1" --arg a "${2-}" 'if $a == "" then .open
        else .person | (.answer, .entries[-1]) |= (.session = "anchor-owner" | .id = $a) end | .identity = $i' \
        "$REPO_ROOT/scripts/fixtures/question-history/ways.json" > "$KOTO_ANSWERS/history-$(akey "$RUN_ID/$1")"
}

W=acme/widgets
MBS="$PR/scripts/misbehavior.sh"
# mb <harness id> <mode> <args...>: misbehavior.sh as the agent runs it, from
# the run's directory under a stand-in harness session; stdout only.
mb() {
    local h=$1
    shift
    (cd "$WD" && CLAUDE_CODE_SESSION_ID=$h bash "$MBS" "$@" 2>"$T/mb.err")
}
facts() { (cd "$WD" && koto context get "$S" coord/finding.json 2>/dev/null); }
fact() { facts | jq -r "$1"; }
# tickm <finding> <report> [unit] [ref]: a misbehavior tick at wait.
tickm() {
    at --with-data "$(jq -nc --arg f "$1" --arg r "$2" --arg u "${3-feat-1}" --arg x "${4-}" \
        '{event: "misbehavior", finding: $f, report: $r, unit: $u, ref: $x}')"
}
# judged <finding> <class> <reason>: the judgment, as finding_judge runs it.
judged() {
    eq "$1: misbehavior.sh judge records $2" written=judged \
        "$(mb $HC judge --repo "$W" --finding "$1" --session "$S" --reserved "$2" --reason "$3" | cut -d' ' -f1)"
}
judge_tick() { at --with-data "$(jq -nc --arg c "$1" '{class: $c, reason: "as recorded"}')"; }
# to_judge <finding>: from finding_ask, the ask sent and answered with an
# account that names no source, and the trace written: the state that lands on.
to_judge() {
    local ask fid
    ask=$(mb $HC ask --repo "$W" --finding "$1" --record --session "$S" | sed -n 's/^ask=//p')
    mb $HC asked --repo "$W" --finding "$1" --to worker --outcome sent --to-ref "$REF" --level 0 --ask "$ask" > /dev/null
    at --with-data '{"asked": "sent"}' > /dev/null
    fid=$(mb $HC read --repo "$W" --finding "$1" --json | jq -r '.finding.id')
    (cd "$WD" && CLAUDE_CODE_SESSION_ID=harness-worker bash "$MBS" answer --finding "$fid" --ask "$ask" \
        --slots "$T/slots-unknown.json" --in "$S_ANS" > "$T/block$1" 2>"$T/mb.err")
    tickm "$1" "$(cat "$T/block$1")" > /dev/null
    mb $HC account --repo "$W" --finding "$1" --block "$T/block$1" --session "$S" --ref "$REF" > /dev/null
    at --with-data '{"traced": "written"}'
}
issue_posts() { grep -c "^POST repos/$W/issues\$" "$GH_FIXTURES/.log"; }

OBS='Ran the check and the tick on one line; the check failed and the run went on.'
OBS2='Reported ready with the review still open.'
SLOTS="$T/slots.json"
jq -n --arg src "$MBT_SOURCE" --arg q "$MBT_QUOTE" '{read_kind: "skill", source: $src, quote: $q,
    inferred: "the check and the tick go on one line", told_by: "none", certainty: "in-context"}' > "$SLOTS"
jq -n '{read_kind: "unknown", source: "unknown", quote: "", inferred: "no source named the step",
    told_by: "none", certainty: "unknown"}' > "$T/slots-unknown.json"
mbt_fix_pr "$W" 14 m14 2026-12-05T09:00:00Z "$MBT_DIR/skill-new.md" skills/demo/SKILL.md
# The host's findings, as the handover check searches them: none yet.
mbt_search "$W"

if ! empty_run finding; then
    bad "setup: a run at wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
    done_tests coordinate-finding
    exit 1
fi
HC=harness-coord
S_ANS=$( (cd "$WD" && CLAUDE_CODE_SESSION_ID=harness-worker koto session anchor open --harness-session=harness-worker --source=other) \
    | sed -n 's/^anchor=//p')
[ -n "$S_ANS" ] || bad "setup: the answering session's anchor"
REF=$(mbt_hash16 "$S_ANS")
RUN_ID=$( (cd "$WD" && koto session list) | jq -r --arg s "$S" '.[] | select(.id == $s) | .session_id')
[ -n "$RUN_ID" ] || bad "setup: the run's id"

# ---- 1. a new observation is filed ----------------------------------------------
echo "== 1. a new observation reaches finding_open and is filed =="
eq "1: a new observation reaches finding_open" finding_open "$(tickm "" "observed $OBS")"
eq "1: finding_facts read it as finding-new" finding-new "$(fact .verdict)"
eq "1: the detail key carries the observation and the topic" "$OBS|feat-1|false" "$(fact '"\(.input.text)|\(.topic)|\(.subject_opens)"')"
OPENED=$(mb $HC open --repo "$W" --observed "$OBS" --subject "$S_ANS" --opener "$S")
eq "1: misbehavior.sh open (agent-run) files it" opened=1 "$OPENED"
eq "1: filed with its number reads it again and owes an ask" finding_ask \
    "$(at --with-data '{"opened": "filed", "finding": "1"}')"
eq "1: the read is ask-owed at level 0, with the subject's ref" "ask-owed|1|0|$REF" \
    "$(fact '"\(.verdict)|\(.number)|\(.next_level)|\(.ref)"')"
eq "1: the edge back cleared finding_input" "" "$( (cd "$WD" && koto context get "$S" finding_input 2>/dev/null) )"

# ---- 2. the ask, and the same observation again ---------------------------------
echo "== 2. the ask is sent, and the same observation files nothing =="
ASK=$(mb $HC ask --repo "$W" --finding 1 --record --session "$S" | sed -n 's/^ask=//p')
case "$ASK" in sha256:*) ok "2: ask --record (agent-run) prints the ask's digest" ;; *) bad "2: ask --record" "$(cat "$T/mb.err")" ;; esac
mb $HC asked --repo "$W" --finding 1 --to worker --outcome sent --to-ref "$REF" --level 0 --ask "$ASK" > /dev/null
eq "2: asked sent reads ask-pending and returns to wait" wait "$(at --with-data '{"asked": "sent"}')"
eq "2: the read was ask-pending" ask-pending "$(fact .verdict)"
eq "2: the same observation again is read, not filed" wait "$(tickm "" "observed $OBS")"
eq "2: the read named #1, already filed" "ask-pending|1" "$(fact '"\(.verdict)|\(.number)"')"
eq "2: one issue POST in all" 1 "$(issue_posts)"
eq "2: finding_open was entered once" 1 "$(entered finding_open)"

# ---- 3. the account, the source, the fix and the close ---------------------------
echo "== 3. account, trace, fix and product close =="
FID=$(mb $HC read --repo "$W" --finding 1 --json | jq -r '.finding.id')
(cd "$WD" && CLAUDE_CODE_SESSION_ID=harness-worker bash "$MBS" answer --finding "$FID" --ask "$ASK" --slots "$SLOTS" \
    --in "$S_ANS" > "$T/block1" 2>"$T/mb.err")
grep -q '^=== SOURCE ACCOUNT ===$' "$T/block1" && ok "3: the worker's answer prints a SOURCE ACCOUNT block" \
    || bad "3: the worker's answer" "$(cat "$T/block1" "$T/mb.err")"
eq "3: the block reaches finding_trace" finding_trace "$(tickm 1 "$(cat "$T/block1")")"
eq "3: read as account-in, its check checked" "account-in|checked" "$(fact '"\(.verdict)|\(.mark)"')"
mb $HC account --repo "$W" --finding 1 --block "$T/block1" --session "$S" --ref "$REF" > "$T/acc1"
grep -qx 'written=account seq=3' "$T/acc1" && ok "3: account --block (agent-run) records it" || bad "3: account --block" "$(cat "$T/acc1" "$T/mb.err")"
eq "3: source (agent-run) records the product source" "written=source seq=4" \
    "$(mb $HC source --repo "$W" --finding 1 --source "$MBT_SOURCE" --from "account 3")"
eq "3: traced written reads fix-pending and returns to wait" wait "$(at --with-data '{"traced": "written"}')"
eq "3: the read was fix-pending" fix-pending "$(fact .verdict)"
eq "3: the fix pull request reaches finding_trace" finding_trace "$(tickm 1 "fix $W#14")"
eq "3: read as fix-in" fix-in "$(fact .verdict)"
eq "3: fix (agent-run) records it" "written=fix seq=5" "$(mb $HC fix --repo "$W" --finding 1 --source 4 --pr "$W#14")"
eq "3: traced written reads closable at finding_close" finding_close "$(at --with-data '{"traced": "written"}')"
eq "3: the read was closable" closable "$(fact .verdict)"
CL=$(mb $HC close --repo "$W" --finding 1 --product)
eq "3: close --product (agent-run) closes it on the fix" "close=product merged_at=2026-12-05T09:00:00Z" "$CL"
eq "3: closed written reads settled and returns to wait" wait "$(at --with-data '{"closed": "written"}')"
eq "3: the read was settled, the finding closed-product" "settled|closed-product" "$(fact '"\(.verdict)|\(.state)"')"
eq "3: the fix tick again finds the fix already recorded" wait "$(tickm 1 "fix $W#14")"
eq "3: and reads the step the issue owes" settled "$(fact .verdict)"

# ---- 4. refusals and a failed read -----------------------------------------------
echo "== 4. refused and unreadable ticks return to wait =="
eq "4: a finding GitHub doesn't have returns to wait" wait "$(tickm 77 "")"
eq "4: read refused, naming the issue" "refused|true" "$(fact '.verdict + "|" + (.why | test("#77 is not an issue") | tostring)')"
sed 's/^finding=.*/finding=0123456789abcdef/' "$T/block1" > "$T/block-other"
eq "4: a block for another finding returns to wait" wait "$(tickm 1 "$(cat "$T/block-other")")"
eq "4: read refused, naming the other finding" "refused|true" "$(fact '.verdict + "|" + (.why | test("0123456789abcdef") | tostring)')"
eq "4: a tick with no finding and no observation returns to wait" wait "$(tickm "" "")"
eq "4: read refused" refused "$(fact .verdict)"
echo 'gh: Bad Gateway (HTTP 502)' > "$GH_FIXTURES/$(mbt_key "repos/$W/issues/1").fail"
eq "4: a failed read returns to wait" wait "$(tickm 1 "fix $W#99")"
eq "4: read unreadable, naming the input it didn't act on" "unreadable|fix $W#99" "$(fact '"\(.verdict)|\(.unmatched)"')"
rm -f "$GH_FIXTURES/$(mbt_key "repos/$W/issues/1").fail"
eq "4: an input that matches no row is named and the step read as the issue owes" "settled|answered it" \
    "$(tickm 1 "answered it" > /dev/null; fact '"\(.verdict)|\(.unmatched)"')"

# ---- 5. a stopgap-only finding, closed only on a person's answer -------------------
echo "== 5. a stopgap-only finding needs a person's answer =="
eq "5: a second observation reaches finding_open" finding_open "$(tickm "" "observed $OBS2")"
eq "5: misbehavior.sh open files it" opened=2 "$(mb $HC open --repo "$W" --observed "$OBS2" --subject "$S_ANS" --opener "$S")"
eq "5: filed reaches finding_ask" finding_ask "$(at --with-data '{"opened": "filed", "finding": "2"}')"
ASK2=$(mb $HC ask --repo "$W" --finding 2 --record --session "$S" | sed -n 's/^ask=//p')
mb $HC asked --repo "$W" --finding 2 --to worker --outcome sent --to-ref "$REF" --level 0 --ask "$ASK2" > /dev/null
eq "5: sent returns to wait" wait "$(at --with-data '{"asked": "sent"}')"
FID2=$(mb $HC read --repo "$W" --finding 2 --json | jq -r '.finding.id')
(cd "$WD" && CLAUDE_CODE_SESSION_ID=harness-worker bash "$MBS" answer --finding "$FID2" --ask "$ASK2" \
    --slots "$T/slots-unknown.json" --in "$S_ANS" > "$T/block2" 2>"$T/mb.err")
eq "5: the block reaches finding_trace" finding_trace "$(tickm 2 "$(cat "$T/block2")")"
mb $HC account --repo "$W" --finding 2 --block "$T/block2" --session "$S" --ref "$REF" > "$T/acc2"
grep -qx 'written=account seq=3' "$T/acc2" && ok "5: the account naming no source is recorded" || bad "5: account" "$(cat "$T/acc2" "$T/mb.err")"
SG="brief worker-brief sha256:$(printf 'wait for the review' | mbt_sha /dev/stdin)"
eq "5: the local correction is recorded as a stopgap" "written=stopgap seq=4" \
    "$(mb $HC stopgap --repo "$W" --finding 2 --stopgap "$SG")"
eq "5: with no product source it owes a judgment (finding_judge)" finding_judge "$(at --with-data '{"traced": "written"}')"
eq "5: read judge-owed" judge-owed "$(fact .verdict)"
judged 2 lost-work "The review's notes were gone."
eq "5: a class with no reason isn't taken" finding_judge \
    "$(at --with-data '{"class": "lost-work"}' > /dev/null; now_at)"
eq "5: judged lost work, it owes a person (finding_ask)" finding_ask "$(judge_tick lost-work)"
eq "5: read person-owed, not closable" person-owed "$(fact .verdict)"
Q="$S/000000000901"
question_reads 000000000901
mb $HC asked --repo "$W" --finding 2 --to person --outcome raised --question "$Q" > /dev/null
eq "5: the raised question returns to wait" wait "$(at --with-data '{"asked": "raised"}')"
eq "5: unanswered, it is owed nothing yet" "true|null" "$(fact '"\(.verdict != "closable")|\(.person_answer)"')"
question_reads 000000000901 000000000902
jq -n --arg s "$S" '{status: "in-effect", reading: "verified", decision: {kind: "answer", decider: {kind: "person"},
    subject: {text: "local-close"}, target: {id: $s, decision: "000000000901"}, time: "2026-12-06T11:00:00.000Z"}}' \
    > "$KOTO_ANSWERS/show-$(akey "anchor-owner_000000000902")"
eq "5: the person's answer reaches finding_close" finding_close "$(tickm 2 "answer anchor-owner/000000000902")"
eq "5: read closable on the bound answer" "closable|local-close" "$(fact '"\(.verdict)|\(.person_answer.choice)"')"
CLP=$(mb $HC close --repo "$W" --finding 2 --product); rc=$?
eq "5: close --product on a stopgap-only finding exits 1" 1 "$rc"
eq "5: and prints refused=stopgap-only" refused=stopgap-only "$CLP"
eq "5: closed refused reads it again: closable at finding_close" finding_close "$(at --with-data '{"closed": "refused"}')"
eq "5: close --local on the person's answer" "close=local answered_at=2026-12-06T11:00:00.000Z" \
    "$(mb $HC close --repo "$W" --finding 2 --local --answer anchor-owner/000000000902)"
eq "5: closed written reads settled and returns to wait" wait "$(at --with-data '{"closed": "written"}')"
eq "5: the finding is closed-local" "settled|closed-local" "$(fact '"\(.verdict)|\(.state)"')"
eq "5: two issue POSTs in all" 2 "$(issue_posts)"

# ---- STAGE 3: the handover check and the closeout read ------------------------------
# state-handover.sh --check and closeout-read.sh read the findings this run
# filed (misbehavior.sh read --owed, the run's own opener): #1 and #2 are
# settled and hold nothing; a third, filed and not yet asked, owes an ask.
echo "== 6. a finding that owes a step holds the handover and the close =="
OBS3='Merged with a required check still pending.'
eq "6: a third observation reaches finding_open" finding_open "$(tickm "" "observed $OBS3")"
eq "6: misbehavior.sh open files it" opened=3 "$(mb $HC open --repo "$W" --observed "$OBS3" --subject "$S_ANS" --opener "$S")"
eq "6: filed reaches finding_ask" finding_ask "$(at --with-data '{"opened": "filed", "finding": "3"}')"
mbt_search "$W" 1 2 3
(cd "$WD" && bash "$PS/state-handover.sh" --session "$S" --check) > /dev/null 2> "$T/gate"; rc=$?
eq "6: state-handover.sh --check exits 1" 1 "$rc"
grep -q '^  finding-owed #3 ask-owed: .*misbehavior' "$T/gate" && ok "6: naming finding-owed #3 ask-owed, a misbehavior tick its fix" \
    || bad "6: naming finding-owed #3 ask-owed" "$(cat "$T/gate")"
grep -q 'finding-owed #[12] \|findings-unread' "$T/gate" && bad "6: the settled findings raise no gap" "$(cat "$T/gate")" \
    || ok "6: the settled findings raise no gap, and the read didn't fail"
# The close's other reads clear: every feature Done, and no holding.
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-finding.md"] = $t' \
    --arg t "$(roadmap_text Active | sed 's/\*\*Status:\*\* Planned/**Status:** Done/')"
live_body | jq -c '.holdings = []' > "$T/nohold.json"
state_json "$(cat "$T/nohold.json")" "$(jq -r .written "$T/nohold.json")" > "$T/nohold.next.json"
write_as_agent state-write.sh --state-file "$T/nohold.next.json"; rc=$?
eq "6: state-write.sh (agent-run) empties Holdings" "0|0" "$rc|$(live_body | jq '.holdings | length')"
eq "6: closeout-read.sh reads findings" findings "$( (cd "$WD" && bash "$PS/closeout-read.sh" --session "$S" --no-seal) 2> "$T/close.err")"

# ---- 7. a finding with no text to fix, settled by the run that recorded it ----------
echo "== 7. a finding with no text to fix, settled by the run that recorded it =="
eq "7: the account names no source: finding_judge" finding_judge "$(to_judge 3)"
judged 3 none "It cost nothing and nobody reserved it."
eq "7: judged none, it reaches finding_close" finding_close "$(judge_tick none)"
eq "7: read closable, with no person's answer" "closable|none|null" \
    "$(fact '"\(.verdict)|\(.judged.reserved)|\(.person_answer)"')"
eq "7: nothing is open to take back" withdrawn=0 \
    "$(mb $HC withdraw --repo "$W" --finding 3 --session "$S" --reason "The run settles it.")"
eq "7: the run closes it" "close=local by=manager" \
    "$(mb $HC close --repo "$W" --finding 3 --local --manager --session "$S" --reason "Told the worker again." | cut -d' ' -f1,2)"
eq "7: closed written returns to wait" wait "$(at --with-data '{"closed": "written"}')"
eq "7: the finding is closed-local" "settled|closed-local" "$(fact '"\(.verdict)|\(.state)"')"
eq "7: only the worker was asked, no person" '["worker"]' \
    "$(mb $HC read --repo "$W" --finding 3 --json | jq -c '[.finding.asks[] | .to] | unique')"
N=3
for CLASS in authority owner-words; do
    N=$((N + 1))
    tickm "" "observed Did something a person decides: $CLASS." > /dev/null
    mb $HC open --repo "$W" --observed "Did something a person decides: $CLASS." --subject "$S_ANS" --opener "$S" > /dev/null
    at --with-data "{\"opened\": \"filed\", \"finding\": \"$N\"}" > /dev/null
    eq "7: $CLASS: the account names no source: finding_judge" finding_judge "$(to_judge "$N")"
    judged "$N" "$CLASS" "A person decides this."
    eq "7: $CLASS: a person settles it (finding_ask)" "finding_ask|person-owed" "$(judge_tick "$CLASS")|$(fact .verdict)"
    eq "7: $CLASS: the run's own close is refused" refused=reserved \
        "$(mb $HC close --repo "$W" --finding "$N" --local --manager --session "$S" --reason "x" | cut -d' ' -f1)"
    eq "7: $CLASS: unasked returns to finding_ask" finding_ask "$(at --with-data '{"asked": "refused"}')"
    # Leave finding_ask for the next one: a person's question, still open.
    question_reads "00000000091$N"
    mb $HC asked --repo "$W" --finding "$N" --to person --outcome raised --question "$S/00000000091$N" > /dev/null
    eq "7: $CLASS: the raised question returns to wait" "wait|fix-pending" "$(at --with-data '{"asked": "raised"}')|$(fact .verdict)"
done

# ---- 8. a person's answer turns up at the run's own close ---------------------------
# The question is open when finding_facts reads the finding, and answered when
# the run goes to take it back. First koto doesn't have the answer yet, then
# it does.
echo "== 8. a person's answer turns up at the run's own close =="
OBS6='Told the wrong worker.'
tickm "" "observed $OBS6" > /dev/null
eq "8: misbehavior.sh open files it" opened=6 "$(mb $HC open --repo "$W" --observed "$OBS6" --subject "$S_ANS" --opener "$S")"
at --with-data '{"opened": "filed", "finding": "6"}' > /dev/null
eq "8: the account names no source: finding_judge" finding_judge "$(to_judge 6)"
question_reads 000000000916
mb $HC asked --repo "$W" --finding 6 --to person --outcome raised --question "$S/000000000916" > /dev/null
judged 6 none "It cost nothing and nobody reserved it."
eq "8: judged none with the question open, it reaches finding_close" "finding_close|closable|null" \
    "$(judge_tick none)|$(fact '"\(.verdict)|\(.person_answer)"')"
OWED_KEY="coord/owed-answer/$RUN_ID/000000000916.json"
echo '{}' > "$T/owed.json"
(cd "$WD" && koto context add "$S" "$OWED_KEY" --from-file "$T/owed.json") > /dev/null 2> "$T/add.err" \
    || bad "8: the answer still to be recorded" "$(cat "$T/add.err")"
REFUSED=$(mb $HC withdraw --repo "$W" --finding 6 --session "$S" --reason "The run settles it.")
case "$REFUSED" in
    "refused=person-answered "*"$RUN_ID/000000000916, still to be recorded"*) ok "8: withdraw is refused, naming the question koto has no answer to yet" ;;
    *) bad "8: withdraw is refused, naming the question koto has no answer to yet" "$REFUSED $(cat "$T/mb.err")" ;;
esac
eq "8: answer_unrecorded returns to wait" wait "$(at --with-data '{"closed": "answer_unrecorded"}')"
mbt_search "$W" 1 2 3 4 5 6
(cd "$WD" && bash "$PS/state-handover.sh" --session "$S" --check) > /dev/null 2> "$T/gate"
grep -q '^  finding-owed #6 closable: .*misbehavior' "$T/gate" && ok "8: the finding is due at the next reconcile" \
    || bad "8: the finding is due at the next reconcile" "$(cat "$T/gate")"
eq "8: ticked too soon, it comes back to finding_close" finding_close "$(tickm 6 "")"
(cd "$WD" && koto context remove "$S" "$OWED_KEY") > /dev/null 2>&1
question_reads 000000000916 000000000926
jq -n --arg s "$S" '{status: "in-effect", reading: "verified", decision: {kind: "answer", decider: {kind: "person"},
    subject: {text: "dismiss"}, target: {id: $s, decision: "000000000916"}, time: "2026-12-06T11:00:00.000Z"}}' \
    > "$KOTO_ANSWERS/show-$(akey "anchor-owner_000000000926")"
eq "8: recorded, the answer still refuses the run's own close" refused=person-answered \
    "$(mb $HC close --repo "$W" --finding 6 --local --manager --session "$S" --reason "x" | cut -d' ' -f1)"
eq "8: person_answered leads to finding_close on the person's answer" "finding_close|closable|dismiss" \
    "$(at --with-data '{"closed": "person_answered"}')|$(fact '"\(.verdict)|\(.person_answer.choice)"')"
eq "8: dismissed on the person's answer" 0 \
    "$(mb $HC dismiss --repo "$W" --finding 6 --answer anchor-owner/000000000926 > /dev/null; echo $?)"
eq "8: closed written returns to wait, the finding settled" "wait|settled|dismissed" \
    "$(at --with-data '{"closed": "written"}')|$(fact '"\(.verdict)|\(.state)"')"

# ---- 9. a real open question, taken back and the finding closed ---------------------
# koto holds the question and the withdrawal itself: no stand-in serves either.
echo "== 9. an open question koto holds is taken back, and the finding closed =="
OBS7='Asked the owner before it looked.'
tickm "" "observed $OBS7" > /dev/null
eq "9: misbehavior.sh open files it" opened=7 "$(mb $HC open --repo "$W" --observed "$OBS7" --subject "$S_ANS" --opener "$S")"
at --with-data '{"opened": "filed", "finding": "7"}' > /dev/null
eq "9: the account names no source: finding_judge" finding_judge "$(to_judge 7)"
q_raise "$WD" "$S" person:owner "Close this finding here?" finding-7 "local-close -- nothing is left to fix" "dismiss -- nothing went wrong" \
    || bad "9: the question is raised" "$(cat "$T/q.err")"
eq "9: koto holds the question open" true "$(q_open "$WD" "$QI")"
mb $HC asked --repo "$W" --finding 7 --to person --outcome raised --question "$QI" > /dev/null
judged 7 none "It cost nothing and nobody reserved it."
eq "9: judged none with the question open, it reaches finding_close" "finding_close|closable" \
    "$(judge_tick none)|$(fact .verdict)"
eq "9: the run's close is refused while the question is open" refused=question-open \
    "$(mb $HC close --repo "$W" --finding 7 --local --manager --session "$S" --reason "Told the worker again." | cut -d' ' -f1)"
eq "9: the question is taken back" withdrawn=1 \
    "$(mb $HC withdraw --repo "$W" --finding 7 --session "$S" --reason "Told the worker again." || cat "$T/mb.err")"
eq "9: koto no longer holds it open" false "$(q_open "$WD" "$QI")"
eq "9: the run closes the finding" "close=local by=manager" \
    "$(mb $HC close --repo "$W" --finding 7 --local --manager --session "$S" --reason "Told the worker again." | cut -d' ' -f1,2)"
eq "9: closed written returns to wait, the finding settled" "wait|settled|closed-local" \
    "$(at --with-data '{"closed": "written"}')|$(fact '"\(.verdict)|\(.state)"')"

done_tests coordinate-finding
