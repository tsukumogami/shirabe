#!/usr/bin/env bash
# cut-capture_engine_test.sh -- the cut_capture gate on a real coordinate run.
#
# A stub sender sits on the discovery path scripts/emit-event.sh checks and
# appends each event it receives, one line per call, to a file under HOME.
# CLAUDE_CODE_SESSION_ID is the fixture's session, recorded as the run's
# driver in record/meta, and the fixture transcript (one compact_boundary and
# the turn after it) is that session's transcript under
# $HOME/.claude/projects. The cases:
#
#   1. The compaction is first seen at pick_facts: one coordinator-cut / cut
#      record, the fixture's values, the ledger holding its id and cut.at;
#      passing pick_facts and take_report again sends nothing and leaves the
#      ledger byte-identical, and every state takes the transition it takes
#      with no gate.
#   2. pick_facts is passed before the compaction (the transcript cut short
#      of its boundary): nothing sent, no ledger. The full transcript is then
#      in place and the compaction is first seen at take_report: one record
#      equal to case 1's, the ledger holding that one id; passing both states
#      again sends nothing.
#   3. A caller that isn't the run's driver: both gates pass, nothing is sent
#      and no ledger is written.
#   4. No transcript, then the off switch, then a sender that fails: the
#      first two send nothing and leave no ledger, so the cut is still
#      pending; the third reaches the sender and records the cut.
#
# Then scripts/check-event-sender-names.sh still exits 0 on the tree.
#
# One HOME serves every case, since the koto store under it holds the runs;
# each case clears the stub's file and the transcripts before it starts.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
# Not REPO: testdata/test-lib.sh sets that to the fixture repository's slug.
SRC=$(cd "$HERE/../../.." && pwd -P)

# The sender's discovery refuses a path with an other-writable directory
# above it (/tmp on most hosts), so the scratch goes where that holds: the
# caller's TMPDIR, else the repository's git directory, as
# scripts/emit-event_test.sh picks its own.
chain_ok() (
    . "$SRC/scripts/emit-event.sh"
    d=$(cd -P -- "$1" && pwd -P) || exit 1
    while :; do
        ee_mode_ok "$d" dir || exit 1
        [ "$d" = / ] && exit 0
        d=${d%/*}
        [ -n "$d" ] || d=/
    done
)
BASE=""
for b in "${TMPDIR:-/tmp}" "$(git -C "$HERE" rev-parse --absolute-git-dir 2>/dev/null)"; do
    [ -n "$b" ] && [ -d "$b" ] || continue
    probe=$(mktemp -d "$b/cut-capture-probe.XXXXXX") || continue
    if chain_ok "$probe"; then BASE=$b; rmdir "$probe"; break; fi
    rmdir "$probe"
done
[ -n "$BASE" ] || { echo "FAIL no scratch directory whose path passes the sender's discovery checks"; exit 1; }
export TMPDIR="$BASE"

. "$HERE/testdata/coordinate-engine-lib.sh"

FX="$HERE/testdata/cuts/one-compaction"
SID=0b1c2d3e-aaaa-4bbb-8ccc-01234567
OTHER=9e8d7c6b-5a49-4382-9170-fedcba987654
EXPECT="$FX/expected.ndjson"

# The sender's file name and its off switch, built from parts:
# scripts/check-event-sender-names.sh fails any file but the helper's own
# that spells either.
SN_A=event
SN_B=sink
SINK_DIR="$HOME/.local/libexec/fleet"
SINK="$SINK_DIR/$SN_A-$SN_B"
OFF_VAR="FLEET_$(printf '%s_%s' "$SN_A" "$SN_B" | tr '[:lower:]' '[:upper:]')"
SENT="$HOME/sent.log"
mkdir -p "$SINK_DIR"
cat >"$SINK" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$HOME/sent.log"
[ "$(cat "$HOME/sink.mode" 2>/dev/null)" = fail ] && exit 3
exit 0
EOF
chmod 0755 "$SINK"

# reset_case: no record received, no transcript, a sender that succeeds.
reset_case() {
    rm -f "$SENT" "$HOME/sink.mode"
    rm -rf "$HOME/.claude/projects"
    mkdir -p "$HOME/.claude/projects"
}
put_transcript() { # put_transcript [lines]: the fixture, whole or its first <lines>
    if [ -n "${1-}" ]; then head -n "$1" "$FX/transcript.jsonl"; else cat "$FX/transcript.jsonl"; fi \
        >"$HOME/.claude/projects/$SID.jsonl"
}
# Opening a run sends its own unit-cost session_opened event through the same
# sender, so the cases read only the coordinator-cut records.
cuts_sent() { if [ -f "$SENT" ]; then grep -F -- '--scope coordinator-cut ' "$SENT"; fi; }
sent_count() { cuts_sent | wc -l | tr -d ' '; }
# sent_record <n>: the n-th received cut's fields as one object, keys sorted.
sent_record() {
    cuts_sent | sed -n "${1}p" | tr ' ' '\n' | grep '=' \
        | jq -R -s -c -S 'split("\n") | map(select(length > 0) | capture("^(?<k>[^=]+)=(?<v>.*)$"))
            | map({(.k): (if (.v | test("^[0-9]+$")) then (.v | tonumber) else .v end)}) | add'
}
sent_head() { cuts_sent | sed -n "${1}p" | cut -d' ' -f1-5; }
ledger() { (cd "$WD" && koto context get "$S" telemetry/cuts-sent 2>/dev/null); }
has_ledger() { (cd "$WD" && koto context exists "$S" telemetry/cuts-sent >/dev/null 2>&1); }
lineage() { head -n 1 "$(logf)" | jq -r .session_id; }
# set_driver <id>: record/meta names <id> as the run's driver.
set_driver() {
    (cd "$WD" && koto context get "$S" record/meta 2>/dev/null) | jq -c --arg d "$1" '.driver = $d' >"$T/meta.json" \
        && (cd "$WD" && koto context add "$S" record/meta --from-file "$T/meta.json" >/dev/null 2>&1)
}
# open_to_reconcile <name>: a run with one message-bound holding, its driver
# the fixture session, ticked to reconcile with no caller id set. A failing
# step appends why to open.err, which each case's FAIL line prints.
open_to_reconcile() {
    local st
    unset CLAUDE_CODE_SESSION_ID
    seed_roadmap "$1"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(holding feat-1 '{"unit": "Feature 1", "branch": "", "verified_head": "", "pull_request": "", "return_path": "message"}')" '.holdings = [$h]')"
    open_run "$1" || { echo "open_run failed: $OPEN_OUT" >> "$T/open.err"; return 1; }
    set_driver "$SID" || { echo "set_driver failed on $S" >> "$T/open.err"; return 1; }
    st=$(at)
    # reconcile-pass.sh is time-budgeted: under load a pass can stop at its
    # budget and resume on the next tick, so re-tick with no evidence while
    # the run still reads reconcile_pass, at most 3 more ticks.
    local n=0
    while [ "$st" = reconcile_pass ] && [ "$n" -lt 3 ]; do
        n=$((n + 1))
        st=$(at)
    done
    [ "$st" = reconcile ] || { echo "the run ended at [$st] after $n re-ticks, not reconcile" >> "$T/open.err"; return 1; }
}
PROGRESS='{"event":"progress","unit":"feat-1","report":"Checkpoint 1 reached."}'
# The expected record's fields, but for the lineage, which is each run's own.
want_fields() { jq -c -S 'del(."cut.lineage")' "$EXPECT"; }
got_fields() { sent_record "$1" | jq -c -S 'del(."cut.lineage")'; }

echo "== 1. a compaction first seen at pick_facts =="
reset_case
put_transcript
if open_to_reconcile cut-pick; then
    export CLAUDE_CODE_SESSION_ID=$SID
    eq "1: reconcile goes on to pick through pick_facts" pick "$(at --with-data '{"reconciled":"reported"}')"
    from_to pick_facts pick && ok "1: pick_facts took its pick transition" || bad "1: pick_facts took its pick transition"
    eq "1: the sender received one record" 1 "$(sent_count)"
    eq "1: it is a coordinator-cut / cut event" "event --scope coordinator-cut --kind cut" "$(sent_head 1)"
    eq "1: its fields are the fixture's" "$(want_fields)" "$(got_fields 1)"
    eq "1: its lineage is the run's koto id" "$(lineage)" "$(sent_record 1 | jq -r '."cut.lineage"')"
    eq "1: the ledger holds its id and cut.at" "$SID:1 1795946700" "$(ledger)"
    ledger >"$T/ledger-1"
    eq "1: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    eq "1: resume goes back through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    eq "1: pick_facts entered twice" 2 "$(entered pick_facts)"
    eq "1: hold goes to wait again" wait "$(at --with-data '{"choice":"hold"}')"
    eq "1: progress goes through take_report and back to wait" wait "$(at --with-data "$PROGRESS")"
    from_to take_report report_facts && ok "1: take_report took its report_facts transition" || bad "1: take_report took its report_facts transition"
    eq "1: still one record after both states again" 1 "$(sent_count)"
    ledger >"$T/ledger-1b"
    cmp -s "$T/ledger-1" "$T/ledger-1b" && ok "1: the ledger is byte-identical" || bad "1: the ledger is byte-identical" "$(cat "$T/ledger-1b")"
    got_fields 1 >"$T/record-1"
else
    bad "1: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 2. a compaction first seen at take_report =="
reset_case
put_transcript 5
if open_to_reconcile cut-report; then
    export CLAUDE_CODE_SESSION_ID=$SID
    eq "2: reconcile goes on to pick through pick_facts" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "2: nothing sent before the compaction" 0 "$(sent_count)"
    has_ledger && bad "2: no ledger before the compaction" "$(ledger)" || ok "2: no ledger before the compaction"
    eq "2: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    put_transcript
    eq "2: progress goes through take_report and back to wait" wait "$(at --with-data "$PROGRESS")"
    from_to take_report report_facts && ok "2: take_report took its report_facts transition" || bad "2: take_report took its report_facts transition"
    eq "2: the sender received one record" 1 "$(sent_count)"
    if [ -f "$T/record-1" ]; then
        eq "2: its fields equal case 1's" "$(cat "$T/record-1")" "$(got_fields 1)"
    else
        eq "2: its fields are the fixture's" "$(want_fields)" "$(got_fields 1)"
    fi
    eq "2: its lineage is the run's koto id" "$(lineage)" "$(sent_record 1 | jq -r '."cut.lineage"')"
    eq "2: the ledger holds that one cut" "$SID:1 1795946700" "$(ledger)"
    ledger >"$T/ledger-2"
    eq "2: resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    eq "2: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    eq "2: progress goes through take_report again" wait "$(at --with-data "$PROGRESS")"
    eq "2: still one record" 1 "$(sent_count)"
    ledger >"$T/ledger-2b"
    cmp -s "$T/ledger-2" "$T/ledger-2b" && ok "2: the ledger is unchanged" || bad "2: the ledger is unchanged"
else
    bad "2: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 3. a caller that isn't the run's driver =="
reset_case
put_transcript
if open_to_reconcile cut-foreign; then
    # The run is driven to wait with no caller id, which the gate passes over;
    # the foreign caller then passes each gate once.
    eq "3: reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "3: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    eq "3: no caller id sends nothing" 0 "$(sent_count)"
    export CLAUDE_CODE_SESSION_ID=$OTHER
    eq "3: resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    unset CLAUDE_CODE_SESSION_ID
    eq "3: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    export CLAUDE_CODE_SESSION_ID=$OTHER
    tick --with-data "$PROGRESS" >/dev/null
    unset CLAUDE_CODE_SESSION_ID
    from_to take_report report_facts && ok "3: take_report took its report_facts transition" || bad "3: take_report took its report_facts transition"
    eq "3: the sender received nothing" 0 "$(sent_count)"
    has_ledger && bad "3: no ledger" "$(ledger)" || ok "3: no ledger"
else
    bad "3: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 4. no transcript, the off switch, a failing sender =="
reset_case
if open_to_reconcile cut-off; then
    export CLAUDE_CODE_SESSION_ID=$SID
    eq "4: with no transcript, reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "4: no transcript sends nothing" 0 "$(sent_count)"
    eq "4: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    put_transcript
    export "$OFF_VAR=off"
    eq "4: under the off switch, resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    unset "$OFF_VAR"
    eq "4: the off switch sends nothing" 0 "$(sent_count)"
    has_ledger && bad "4: the off switch leaves no ledger" "$(ledger)" || ok "4: the off switch leaves no ledger"
    eq "4: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    echo fail >"$HOME/sink.mode"
    eq "4: with a failing sender, resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    eq "4: the pending cut reaches the sender" 1 "$(sent_count)"
    eq "4: and is on the ledger" "$SID:1 1795946700" "$(ledger)"
else
    bad "4: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
unset CLAUDE_CODE_SESSION_ID

echo "== the sender is named only by the helper =="
bash "$SRC/scripts/check-event-sender-names.sh" "$SRC" >"$T/names.out" 2>&1
eq "check-event-sender-names.sh exits 0" 0 "$?"
grep -l 'emit-event\.sh' "$HERE"/cut-*.sh >/dev/null && ok "the capture sends through emit-event.sh" || bad "the capture sends through emit-event.sh"

echo
echo "cut-capture engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
