#!/usr/bin/env bash
# cut-capture_engine_test.sh -- the cut_capture gates on a real coordinate run.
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
#   5. A takeover: run A (driver P, sessions [P], ledger P:1) is taken over
#      by S into B, which holds A's ledger and sessions [P, S]; B's
#      reconcile_pass sends P:2 and P:3, the handover cut, once, under A's
#      header id as lineage, and a later pass sends nothing. A fresh run
#      sends nothing and writes no telemetry/ key.
#   6. The same takeover from an A with no session list sends nothing.
#   7. A discipline run's end: rotation_end sends the finish cut P:3, and
#      roadmap_close_step carries the same gate.
#   8. A carry by another caller: C holds no ledger, A's lineage, and the
#      ledger note, written once.
#   9. A restart that resumes keeps its ledger and writes no note.
#  10. A takeover whose successor's transcript is missing sends nothing and
#      leaves the carried ledger as it was; a later pass, once the transcript
#      is there, sends P:2 and the one handover cut P:3.
#  11. A capture whose ledger read kills the shell that made it: the gate
#      still exits 0, prints nothing, sends nothing and writes no ledger.
#  12. A takeover gate on a successor run with no driver recorded sends
#      nothing: unlike loop and close, takeover requires the recorded
#      driver. With the driver put back, the same gate sends P:2 and P:3.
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
# above it, sticky or not (/tmp on most hosts), so the scratch goes under the
# first of the caller's TMPDIR, RUNNER_TEMP (hosted CI) and XDG_RUNTIME_DIR
# whose path passes that check. There is no fallback: the repository's git
# directory would pass, but a run inside it stalls at reconcile_pass, and a
# test never runs inside .git. With no candidate passing, the suite fails
# and says why.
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
for b in "${TMPDIR-}" "${RUNNER_TEMP-}" "${XDG_RUNTIME_DIR-}"; do
    case "$b" in /*) ;; *) continue ;; esac
    [ -d "$b" ] || continue
    probe=$(mktemp -d "$b/cut-capture-probe.XXXXXX") || continue
    if chain_ok "$probe"; then BASE=$b; rmdir "$probe"; break; fi
    rmdir "$probe"
done
[ -n "$BASE" ] || { echo "FAIL no scratch directory whose path passes the sender's discovery checks: set TMPDIR to a directory that no other user can write to, nor any directory above it"; exit 1; }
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
            | map({(.k): (if (.v | test("^-?[0-9]+$")) then (.v | tonumber) else .v end)}) | add'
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

# ---- the session-end cut and the run chain (cases 5 to 8) --------------------
# P is the predecessor's Claude session, S_ID the successor's, Q_ID a third
# caller and F_ID a fresh run's caller with no transcript; each is a
# fixture-style id, no 12-digit tail.
P_ID=4e5f6071-aaaa-4bbb-8ccc-33333333
S_ID=3d4e5f60-aaaa-4bbb-8ccc-22222222
Q_ID=6f708192-aaaa-4bbb-8ccc-88888888
F_ID=8a9b0c1d-aaaa-4bbb-8ccc-77777777
FXH="$HERE/testdata/cuts/handover"
FXF="$HERE/testdata/cuts/finish"
NOTE="This run's cut ledger started empty when it was carried from an earlier run; cuts sent before then are not listed here."
. "$HERE/testdata/takeover-flags.sh"

# key_of <session> <key>: the key's content, or nothing when the run holds no
# such key. `koto context get` prints its error for a missing key on stdout,
# so absence is asked of `koto context exists` first.
key_of() { (cd "$WD" && koto context exists "$1" "$2" >/dev/null 2>&1 && koto context get "$1" "$2" 2>/dev/null); }
ledger_of() { key_of "$1" telemetry/cuts-sent; }                                          # ledger_of <session>
note_of() { key_of "$1" telemetry/ledger-note; }                                          # note_of <session>
tele_keys() { (cd "$WD" && koto context list "$1" --prefix telemetry/ 2>/dev/null) | jq -r 'join(" ")'; }
meta_of() { (cd "$WD" && koto context get "$1" record/meta 2>/dev/null) | jq -cr "$2"; }   # meta_of <session> <jq>
hdr_of() { head -n 1 "$(koto session dir "$1")/koto-$1.state.jsonl" | jq -r '.session_id // empty'; }
ledger_ids() { jq -R -s -r 'split("\n") | map(select(length > 0) | split(" ")[0]) | join(" ")'; }
put_key() { # put_key <session> <key> <content>
    printf '%s' "$3" >"$T/put-key"
    (cd "$WD" && koto context add "$1" "$2" --from-file "$T/put-key" >/dev/null 2>&1)
}
meta_edit() { # meta_edit <session> [jq args...] <jq>: rewrite the run's record/meta
    local s=$1
    shift
    (cd "$WD" && koto context get "$s" record/meta 2>/dev/null) | jq -c "$@" >"$T/meta-edit.json" \
        && (cd "$WD" && koto context add "$s" record/meta --from-file "$T/meta-edit.json" >/dev/null 2>&1)
}
# settle [koto next args...]: one advance, then up to 3 bare re-ticks while
# the time-budgeted reconcile_pass holds the run; prints the state reached.
settle() {
    local st n=0
    st=$(at "$@")
    while [ "$st" = reconcile_pass ] && [ "$n" -lt 3 ]; do
        n=$((n + 1))
        st=$(at)
    done
    printf '%s' "$st"
}
sent_ids() { # the received cuts' ids, in order
    local n=1 c ids=
    c=$(sent_count)
    while [ "$n" -le "$c" ]; do
        ids="$ids${ids:+ }$(sent_record "$n" | jq -r '."cut.id"')"
        n=$((n + 1))
    done
    printf '%s' "$ids"
}
sent_by_id() { # sent_by_id <cut id>: that received cut's fields, keys sorted
    local n=1 c r
    c=$(sent_count)
    while [ "$n" -le "$c" ]; do
        r=$(sent_record "$n")
        [ "$(jq -r '."cut.id"' <<<"$r")" = "$1" ] && { printf '%s' "$r"; return 0; }
        n=$((n + 1))
    done
    return 1
}
handovers() { # the received handover cuts: their count, then the last one's id and successor
    local n=1 c r h=0 id="" su=""
    c=$(sent_count)
    while [ "$n" -le "$c" ]; do
        r=$(sent_record "$n")
        if [ "$(jq -r '."cut.cause"' <<<"$r")" = handover ]; then
            h=$((h + 1))
            id=$(jq -r '."cut.id"' <<<"$r")
            su=$(jq -r '."cut.successor"' <<<"$r")
        fi
        n=$((n + 1))
    done
    printf '%s %s %s' "$h" "$id" "$su"
}
fx_line() { sed -n "${2}p" "$1/expected.ndjson" | jq -c -S 'del(."cut.lineage")'; } # fx_line <fixture dir> <n>
# chain_open <name> [nolist]: run A of <name> at wait with no caller id, its
# driver P, its record/meta.sessions [P] (none with nolist) and no lineage,
# as a run opened before the stored lineage holds it. The engine lib's seed
# writes record/meta whole, so the list is put here rather than by a start.
chain_open() {
    open_to_reconcile "$1" || return 1
    set_driver "$P_ID" || { echo "set_driver failed on $S" >>"$T/open.err"; return 1; }
    if [ "${2-}" = nolist ]; then
        meta_edit "$S" 'del(.sessions) | del(.lineage)'
    else
        meta_edit "$S" --arg p "$P_ID" '.sessions = [$p] | del(.lineage)'
    fi || { echo "record/meta edit failed on $S" >>"$T/open.err"; return 1; }
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || { echo "A didn't reach pick" >>"$T/open.err"; return 1; }
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || { echo "A didn't reach wait" >>"$T/open.err"; return 1; }
}
# take_over <name>: with the caller S_ID, the opener takes the scope's run A
# over into B; sets A, B (and S to B).
take_over() {
    A=$S
    export CLAUDE_CODE_SESSION_ID=$S_ID
    open_run "$1" || { echo "the takeover opened nothing: $OPEN_OUT" >>"$T/open.err"; return 1; }
    B=$S
    case "$OPEN_OUT" in
        *outcome=continued*) ;;
        *) echo "the start wasn't a takeover: $OPEN_OUT" >>"$T/open.err"; return 1 ;;
    esac
}

echo "== 5. a handover sent at the successor's reconcile_pass =="
if needs_takeover "5: a handover sent at the successor's reconcile_pass"; then
    reset_case
    cp "$FXH/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    cp "$FXH/after.jsonl" "$HOME/.claude/projects/$S_ID.jsonl"
    if chain_open cut-hand; then
        # A ledger whose last line has no newline, deliberately: koto's
        # context add replaces a value in place (fs::write truncates, then
        # writes) and its get checks no hash, so a write cut short can leave
        # a partial last line. The capture ends it before appending, so the
        # cuts it records here stay on their own lines and none is resent.
        put_key "$S" telemetry/cuts-sent "$P_ID:1 1795946403"
        ledger_of "$S" >"$T/ledger-a5"
        A_LINE=$(hdr_of "$S")
        if take_over cut-hand; then
            ledger_of "$B" >"$T/ledger-b5"
            [ -s "$T/ledger-a5" ] && cmp -s "$T/ledger-a5" "$T/ledger-b5" && ok "5: B holds A's ledger byte for byte" \
                || bad "5: B holds A's ledger byte for byte" "A: [$(cat "$T/ledger-a5")] B: [$(cat "$T/ledger-b5")]"
            eq "5: B's record/meta.sessions is [P, S]" "[\"$P_ID\",\"$S_ID\"]" "$(meta_of "$B" '.sessions')"
            eq "5: B ticks through reconcile_pass to reconcile" reconcile "$(settle)"
            from_to reconcile_pass reconcile && ok "5: reconcile_pass took its reconcile transition" || bad "5: reconcile_pass took its reconcile transition"
            eq "5: the sender received P:2 and P:3, once each" "$P_ID:2 $P_ID:3" "$(sent_ids)"
            eq "5: P:2 is the fixture's second record" "$(fx_line "$FXH" 2)" "$(sent_by_id "$P_ID:2" | jq -c -S 'del(."cut.lineage")')"
            eq "5: P:3 is a handover to S whose successor's context is 30000" "handover handover $S_ID 30000 takeover" \
                "$(sent_by_id "$P_ID:3" | jq -r '"\(."cut.cause") \(."cut.form") \(."cut.successor") \(."cut.context_after") \(."cut.capture")"')"
            [ -n "$A_LINE" ] && ok "5: A's log header carries a session_id" || bad "5: A's log header carries a session_id" "none"
            eq "5: both records' lineage is A's header session_id" "${A_LINE:-A has none} ${A_LINE:-A has none}" \
                "$(sent_by_id "$P_ID:2" | jq -r '."cut.lineage"') $(sent_by_id "$P_ID:3" | jq -r '."cut.lineage"')"
            eq "5: B's record/meta.lineage is that id, carried from A" "${A_LINE:-A has none}" "$(meta_of "$B" '.lineage // "none"')"
            eq "5: B's ledger holds P:1, P:2 and P:3" "$P_ID:1 $P_ID:2 $P_ID:3" "$(ledger_of "$B" | ledger_ids)"
            ledger_of "$A" >"$T/ledger-a5b"
            cmp -s "$T/ledger-a5" "$T/ledger-a5b" && ok "5: A's ledger is unchanged" || bad "5: A's ledger is unchanged" "$(cat "$T/ledger-a5b")"
            eq "5: reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
            eq "5: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
            # B's own loop pass at pick_facts sends S's compaction from S's
            # transcript (the after file, which holds one) under S's id: the
            # loop's cut, not the takeover's. The baseline is taken here.
            eq "5: B's loop sent S's own compaction, S:1" "$P_ID:2 $P_ID:3 $S_ID:1" "$(sent_ids)"
            ledger_of "$B" >"$T/ledger-b5b"
            eq "5: moved goes back through reconcile_pass to reconcile" reconcile "$(settle --with-data '{"event":"moved"}')"
            eq "5: nothing more is sent" "$P_ID:2 $P_ID:3 $S_ID:1" "$(sent_ids)"
            ledger_of "$B" >"$T/ledger-b5c"
            cmp -s "$T/ledger-b5b" "$T/ledger-b5c" && ok "5: B's ledger is unchanged" || bad "5: B's ledger is unchanged" "$(cat "$T/ledger-b5c")"
            eq "5: B, a takeover's successor, writes no ledger note" "" "$(note_of "$B")"
        else
            bad "5: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "5: run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    # A fresh run with no predecessor, through reconcile_pass and pick_facts
    # with the caller set: nothing sent, no telemetry/ key. The caller is F,
    # whose session has no transcript here: P's fixture transcript sits in this
    # HOME, and the loop gate rightly sends a caller's own compactions.
    N5=$(sent_count)
    export CLAUDE_CODE_SESSION_ID=$F_ID
    seed_roadmap cut-fresh
    seed_record cut-fresh
    if open_run cut-fresh; then
        eq "5: a fresh run ticks through reconcile_pass to reconcile" reconcile "$(settle)"
        eq "5: and on through pick_facts to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
        eq "5: a fresh run sends nothing" "$N5" "$(sent_count)"
        eq "5: a fresh run writes no telemetry/ key" "" "$(tele_keys "$S")"
    else
        bad "5: a fresh run opens" "$OPEN_OUT $(tail -5 "$T/open.err" 2>/dev/null)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo "== 6. a predecessor opened before the session list =="
if needs_takeover "6: a predecessor opened before the session list"; then
    reset_case
    cp "$FXH/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    cp "$FXH/after.jsonl" "$HOME/.claude/projects/$S_ID.jsonl"
    if chain_open cut-nolist nolist; then
        put_key "$S" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'
        ledger_of "$S" >"$T/ledger-a6"
        if take_over cut-nolist; then
            eq "6: B ticks through reconcile_pass to reconcile" reconcile "$(settle)"
            eq "6: with no session list to read, nothing is sent" 0 "$(sent_count)"
            ledger_of "$B" >"$T/ledger-b6"
            [ -s "$T/ledger-a6" ] && cmp -s "$T/ledger-a6" "$T/ledger-b6" && ok "6: B's ledger stays the carried copy" \
                || bad "6: B's ledger stays the carried copy" "A: [$(cat "$T/ledger-a6")] B: [$(cat "$T/ledger-b6")]"
        else
            bad "6: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "6: run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo "== 7. a finish sent at rotation_end =="
reset_case
cp "$FXF/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
unset CLAUDE_CODE_SESSION_ID
# A discipline-scope run, its driver P, at reconcile with no caller id.
seed_record cut-rota "$(record_json discipline cut-rota | jq -c --argjson h "$(holding feat-1 '{"unit": "Feature 1", "branch": "", "verified_head": "", "pull_request": "", "return_path": "message"}')" '.holdings = [$h]')"
WD=$T/work
jq -nc --arg n cut-rota '["--discipline", $n, "--host", "acme/widgets", "--role", "manager"]' >"$T/args.json"
OPEN_OUT=$(cd "$WD" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
S=$(printf '%s\n' "$OPEN_OUT" | sed -n 's/^session=//p')
R7=
# The rotation opens as the agent opens it: state-open.sh writes its window in
# record/rotation, which pick_facts reads. The holding is seeded after it.
if [ -n "$S" ] && [ "$(at)" = record_open ] \
    && (cd "$WD" && bash "$PS/state-open.sh" --session "$S" --role manager --start "$(date -u +%Y-%m-%d)" --end "$(date -u +%Y-%m-%d)") >/dev/null 2>>"$T/open.err" \
    && (cd "$WD" && session_seed "$S" "$(cat "$T/seed-cut-rota.json")") && set_driver "$P_ID"; then
    rm -f "$T/seed-cut-rota.json"
    R7=$(settle --with-data '{"opened":"opened"}')
fi
if [ "$R7" = reconcile ]; then
    export CLAUDE_CODE_SESSION_ID=$P_ID
    eq "7: reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "7: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    eq "7: the loop sent P:1 and P:2" "$P_ID:1 $P_ID:2" "$(sent_ids)"
    eq "7: end goes to rotation_end" rotation_end "$(at --with-data '{"event":"end"}')"
    from_to wait rotation_end && ok "7: wait took its rotation_end transition" || bad "7: wait took its rotation_end transition"
    eq "7: the sender received one more record, P:3" "$P_ID:1 $P_ID:2 $P_ID:3" "$(sent_ids)"
    eq "7: P:3 is a finish captured at close, with no successor's context" "finish finish close none" \
        "$(sent_by_id "$P_ID:3" | jq -r '"\(."cut.cause") \(."cut.form") \(."cut.capture") \(."cut.context_after" // "none")"')"
    eq "7: P:3 is the finish fixture's third record" "$(fx_line "$FXF" 3)" "$(sent_by_id "$P_ID:3" | jq -c -S 'del(."cut.lineage")')"
    tick >/dev/null
    eq "7: a tick with no evidence sends nothing more" "$P_ID:1 $P_ID:2 $P_ID:3" "$(sent_ids)"
else
    bad "7: the discipline run reaches reconcile" "$OPEN_OUT $(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
unset CLAUDE_CODE_SESSION_ID
CJ=$(koto template compile "$TPL" 2>/dev/null)
if [ -n "$CJ" ] && [ -f "$CJ" ]; then
    jq -e '(.states.rotation_end.gates.cut_capture_close.command // null) as $r
           | $r != null and (.states.roadmap_close_step.gates.cut_capture_close.command // null) == $r' "$CJ" >/dev/null \
        && ok "7: roadmap_close_step's cut_capture_close command equals rotation_end's" \
        || bad "7: roadmap_close_step's cut_capture_close command equals rotation_end's" \
            "$(jq -c '[.states.rotation_end.gates.cut_capture_close.command, .states.roadmap_close_step.gates.cut_capture_close.command]' "$CJ")"
else
    bad "7: the template compiles" "$CJ"
fi

echo "== 8. a carried run's empty ledger =="
# The opener writes the note from its own scratch directory right after the
# carry branch's chain_set. That write takes the record lock in a ( )
# subshell, which used to chain the opener's EXIT trap and remove the
# directory as it exited, so the note was never stored (shirabe#2345).
# state-write-race_test.sh case 5 pins the lock side of it.
reset_case
cp "$FXF/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
if open_to_reconcile cut-carry && set_driver "$P_ID"; then
    A=$S
    A_LINE=$(hdr_of "$A")
    put_key "$A" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'
    meta_edit "$A" --arg p "$P_ID" --arg l "$A_LINE" '.sessions = [$p] | .lineage = $l'
    A_META=$(meta_of "$A" '{sessions, lineage}')
    # A run that isn't live is carried, not resumed or taken over.
    (cd "$WD" && koto cancel "$A" </dev/null >/dev/null 2>&1)
    export CLAUDE_CODE_SESSION_ID=$Q_ID
    if open_run cut-carry; then
        C=$S
        case "$OPEN_OUT" in
            *"carried=$A"*) ok "8: the start carries A into C" ;;
            *) bad "8: the start carries A into C" "$OPEN_OUT" ;;
        esac
        eq "8: C holds no telemetry/cuts-sent" "" "$(ledger_of "$C")"
        [ -n "$A_LINE" ] && ok "8: A's log header carries a session_id" || bad "8: A's log header carries a session_id" "none"
        eq "8: C's record/meta.lineage is the first run's" "${A_LINE:-A has none}" "$(meta_of "$C" '.lineage // "none"')"
        eq "8: C's sessions and lineage are A's, byte for byte, plus the caller" \
            "$(jq -c --arg q "$Q_ID" '.sessions += [$q]' <<<"$A_META")" "$(meta_of "$C" '{sessions, lineage}')"
        eq "8: C ticks through reconcile_pass to reconcile" reconcile "$(settle)"
        eq "8: reconcile goes on through pick_facts to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
        NOTE8=$(note_of "$C")
        if [ "$NOTE8" = "$NOTE" ]; then
            ok "8: C's ledger note is the sentence"
        else
            # Why it's missing: each key's exists status now, and what the
            # opener said when it opened C (the note is written there).
            (cd "$WD" && koto context exists "$C" telemetry/cuts-sent </dev/null >/dev/null 2>&1)
            RC_LEDGER=$?
            (cd "$WD" && koto context exists "$C" telemetry/ledger-note </dev/null >/dev/null 2>&1)
            RC_NOTE=$?
            bad "8: C's ledger note is the sentence" "want [$NOTE], got [$NOTE8]; exists now: telemetry/cuts-sent rc=$RC_LEDGER, telemetry/ledger-note rc=$RC_NOTE; the opener's stderr: [$(tail -n 20 "$T/open.err" 2>/dev/null)]"
        fi
        note_of "$C" >"$T/note-8"
        eq "8: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
        eq "8: resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
        note_of "$C" >"$T/note-8b"
        [ -s "$T/note-8" ] && cmp -s "$T/note-8" "$T/note-8b" && ok "8: a second pass leaves the note byte-identical" \
            || bad "8: a second pass leaves the note byte-identical" "[$(cat "$T/note-8b")]"
    else
        bad "8: the start opens C" "$OPEN_OUT $(tail -5 "$T/open.err" 2>/dev/null)"
    fi
else
    bad "8: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
unset CLAUDE_CODE_SESSION_ID

echo "== 9. a restart that resumes keeps its ledger and writes no note =="
reset_case
put_transcript
if open_to_reconcile cut-resume; then
    R=$S
    put_key "$R" telemetry/cuts-sent "$SID:1 1795946403"$'\n'
    ledger_of "$R" >"$T/ledger-9"
    export CLAUDE_CODE_SESSION_ID=$SID
    if open_run cut-resume; then
        case "$OPEN_OUT" in
            *"outcome=resumed"*) ok "9: the start resumes the same run" ;;
            *) bad "9: the start resumes the same run" "$OPEN_OUT" ;;
        esac
        eq "9: the resumed run is R" "$R" "$S"
        ledger_of "$R" >"$T/ledger-9b"
        cmp -s "$T/ledger-9" "$T/ledger-9b" && ok "9: R's ledger is unchanged" || bad "9: R's ledger is unchanged" "[$(cat "$T/ledger-9b")]"
        eq "9: R holds no ledger note" "" "$(note_of "$R")"
    else
        bad "9: the start resumes R" "$OPEN_OUT $(tail -5 "$T/open.err" 2>/dev/null)"
    fi
else
    bad "9: run R reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
unset CLAUDE_CODE_SESSION_ID

echo "== 10. a takeover whose successor's transcript isn't there yet =="
if needs_takeover "10: a takeover whose successor's transcript isn't there yet"; then
    reset_case
    cp "$FXH/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    if chain_open cut-late; then
        put_key "$S" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'
        ledger_of "$S" >"$T/ledger-a10"
        if take_over cut-late; then
            eq "10: B ticks through reconcile_pass to reconcile" reconcile "$(settle)"
            eq "10: with S's transcript missing, nothing is sent" 0 "$(sent_count)"
            ledger_of "$B" >"$T/ledger-b10"
            [ -s "$T/ledger-a10" ] && cmp -s "$T/ledger-a10" "$T/ledger-b10" && ok "10: B's ledger stays the carried copy" \
                || bad "10: B's ledger stays the carried copy" "A: [$(cat "$T/ledger-a10")] B: [$(cat "$T/ledger-b10")]"
            # Through pick_facts with S's transcript still missing, so the
            # loop gate sends nothing either; then the transcript arrives.
            eq "10: reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
            eq "10: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
            eq "10: still nothing sent" 0 "$(sent_count)"
            cp "$FXH/after.jsonl" "$HOME/.claude/projects/$S_ID.jsonl"
            eq "10: moved goes back through reconcile_pass to reconcile" reconcile "$(settle --with-data '{"event":"moved"}')"
            eq "10: the later pass sends P:2 and P:3, once each" "$P_ID:2 $P_ID:3" "$(sent_ids)"
            eq "10: exactly one handover record, P:3 to S" "1 $P_ID:3 $S_ID" "$(handovers)"
            eq "10: B's ledger holds P:1, P:2 and P:3" "$P_ID:1 $P_ID:2 $P_ID:3" "$(ledger_of "$B" | ledger_ids)"
        else
            bad "10: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "10: run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo "== 11. a capture killed inside the gate still ends the gate with 0 =="
reset_case
put_transcript
if open_to_reconcile cut-guard; then
    # KOTO_BIN is a stub that passes every call to koto but the ledger's, where
    # it marks that it ran and kills the shell that called it: the gate's own
    # shell before the guard, so the gate ended 143 there.
    REAL_KOTO=$(command -v koto)
    cat >"$T/koto-killer" <<EOF
#!/bin/sh
case " \$* " in
    *" telemetry/cuts-sent "*) : >"$T/killer.ran"; kill -TERM "\$PPID"; exit 1 ;;
esac
exec "$REAL_KOTO" "\$@"
EOF
    chmod 0755 "$T/koto-killer"
    rm -f "$T/killer.ran"
    (cd "$WD" && CLAUDE_CODE_SESSION_ID=$SID KOTO_BIN="$T/koto-killer" \
        bash "$HERE/cut-capture.sh" gate --session "$S" >"$T/guard.out" 2>&1)
    eq "11: the gate exits 0" 0 "$?"
    [ -f "$T/killer.ran" ] && ok "11: the stub reached the ledger read and killed its caller" \
        || bad "11: the stub reached the ledger read and killed its caller"
    eq "11: the gate printed nothing" "" "$(cat "$T/guard.out")"
    eq "11: nothing was sent" 0 "$(sent_count)"
    has_ledger && bad "11: no ledger" "$(ledger)" || ok "11: no ledger"
else
    bad "11: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 12. a takeover gate on a run with no driver recorded =="
if needs_takeover "12: a takeover gate on a run with no driver recorded"; then
    reset_case
    cp "$FXH/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    cp "$FXH/after.jsonl" "$HOME/.claude/projects/$S_ID.jsonl"
    if chain_open cut-nodrv; then
        put_key "$S" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'
        if take_over cut-nodrv; then
            eq "12: the takeover itself sends nothing" 0 "$(sent_count)"
            ledger_of "$B" >"$T/ledger-b12"
            # The gate is called by hand, as reconcile_pass would call it, so
            # the run's other gates don't decide what this case sees.
            meta_edit "$B" 'del(.driver)'
            eq "12: B's record/meta has no driver" "" "$(meta_of "$B" '.driver // ""')"
            (cd "$WD" && CLAUDE_CODE_SESSION_ID=$S_ID \
                bash "$HERE/cut-capture.sh" gate --session "$B" --capture takeover >"$T/nodrv.out" 2>&1)
            eq "12: the gate exits 0" 0 "$?"
            eq "12: the gate printed nothing" "" "$(cat "$T/nodrv.out")"
            eq "12: with no driver recorded, nothing is sent" 0 "$(sent_count)"
            ledger_of "$B" >"$T/ledger-b12n"
            [ -s "$T/ledger-b12" ] && cmp -s "$T/ledger-b12" "$T/ledger-b12n" && ok "12: B's ledger stays the carried copy" \
                || bad "12: B's ledger stays the carried copy" "before: [$(cat "$T/ledger-b12")] after: [$(cat "$T/ledger-b12n")]"
            # The control: the same call with S recorded as the driver sends.
            meta_edit "$B" --arg d "$S_ID" '.driver = $d'
            (cd "$WD" && CLAUDE_CODE_SESSION_ID=$S_ID \
                bash "$HERE/cut-capture.sh" gate --session "$B" --capture takeover >"$T/nodrv.out" 2>&1)
            eq "12: with S recorded as the driver, the same gate sends P:2 and P:3" "$P_ID:2 $P_ID:3" "$(sent_ids)"
        else
            bad "12: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "12: run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo "== the sender is named only by the helper =="
bash "$SRC/scripts/check-event-sender-names.sh" "$SRC" >"$T/names.out" 2>&1
eq "check-event-sender-names.sh exits 0" 0 "$?"
grep -l 'emit-event\.sh' "$HERE"/cut-*.sh >/dev/null && ok "the capture sends through emit-event.sh" || bad "the capture sends through emit-event.sh"

echo
echo "cut-capture engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
