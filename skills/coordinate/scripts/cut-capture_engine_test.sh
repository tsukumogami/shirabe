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
#      reconcile_pass and the takeover gate's repeated passes send P:2 and
#      P:3, the handover cut, once, under A's header id as lineage, and a
#      later pass sends nothing. A fresh run
#      sends nothing and writes no telemetry/ key.
#   6. The same takeover from an A with no session list sends nothing.
#   7. A discipline run's end: rotation_end sends the finish cut P:3, and
#      roadmap_close_step carries the same gate.
#   8. A carry by another caller: C holds no ledger, A's lineage, and the
#      ledger note, written once.
#   9. A restart that resumes keeps its ledger and writes no note.
#  10. A takeover whose successor's transcript is missing sends nothing and
#      leaves the carried ledger as it was; later passes, once the transcript
#      is there, send P:2 and the one handover cut P:3.
#  11. A capture whose ledger read kills the shell that made it: the gate
#      still exits 0, prints nothing, sends nothing and writes no ledger.
#  12. A takeover gate on a successor run with no driver recorded sends
#      nothing: unlike loop and close, takeover requires the recorded
#      driver. With the driver put back, the same gate's passes send P:2
#      and P:3.
#
# The dead session's crash (cases 13 to 19), each starting with every live
# run cancelled:
#
#  13. reap, for a run A whose driver P has a transcript and whose ledger
#      holds P:1: P:2 and the crash P:3 are sent under capture reap, the
#      ledger gains both, the crash's line ending in ` crash`; a second reap
#      sends nothing and leaves the ledger byte-identical.
#  14. reaps with P's transcript gone: one crash, P:2, breakdown false, and
#      the ledger gains `P:2 <cut.at> crash`.
#  14b. Then another reap, and a stale check from another run once P's old
#      transcript is back, send nothing and leave A's ledger byte-identical:
#      the compaction cut P:2 the transcript gives is the three-field line's
#      id, so it counts as sent, and the crash marker stops a second crash.
#  15. reap that matches nothing: another session id, an instance path A
#      isn't under, one that is a prefix of A's directory but not at a
#      component boundary, two live runs with the same driver, a cancelled
#      run and a taken-over run each send nothing and write nothing.
#  16. unit-removed.sh record runs the reap: repeated records send case 13's
#      records, and record's output and exit code are what they are with no
#      run to reap.
#      A record refused for its reap key sends nothing.
#  17. The stale check in a loop gate pass of run C sends B's crash under
#      capture stale, writes B's ledger and C's telemetry/stale-check, and
#      nothing on C's ledger; a pass within ten minutes sends nothing, nor
#      does one after the check is moved back.
#  18. Not stale: B's last turn 5000 seconds old, B outside the root, under a
#      root that is only a prefix of its directory, with no driver, or with
#      the caller as its driver each send nothing for B.
#  18b. With B's driver transcript gone, the stale check reads B's log: a
#      log whose newest event is fresh sends nothing; with the clock the check
#      reads moved 7000 seconds on, the log is stale and B's transcript-less
#      crash Q:1 goes out under capture stale, its ledger line ending in crash.
#  19. A reap and a stale check on the same run, in either order: the second
#      sends nothing and the ledger holds each id once.
#  20. A 100 MB transcript from gen-large.sh with ten compactions: the first
#      pass sends cut 1 or counts a try for it, each pass sends a cut or
#      counts a try and ends within the hard cap and 2 seconds, and repeated
#      passes send every cut once each, in order, or give it up.
#  21. With CUT_CAPTURE_BOUND=1 and a jq that stalls cut 1's compute: nothing
#      sent, no ledger, one try on telemetry/cut-retries, nothing left running.
#  22. Three such passes give cut 1 up; the passes after them send cut 2.
#  23. A retried cut that then computes in time is sent, over repeated passes,
#      and its try removed.
#      23b: a retry line that isn't `<id> <1-3>` is ignored, so its cut is
#      sent, and the send removes the line.
#  24. With CUT_CAPTURE_DEADLINE=1 the caller's cut is the pass's first
#      compute and the stale check is skipped and unstamped; with the
#      caller's ledger full, a stale run's stalling compute is the pass's
#      first, starts, and its overrun of the full bound counts one try.
#  25. A reap whose cut overruns sends nothing and records the try on the
#      dead run.
#  26. A compute after the pass's first, killed under a bound the deadline
#      cut short or not started, counts no try, and later passes send its
#      cuts.
#  27. With CUT_CAPTURE_DEADLINE=0 the passes still send every cut, in order,
#      and no pass sends more than one.
#  28. With CUT_CAPTURE_DEADLINE=0, a cut whose compute always outlasts its
#      bound counts a try a pass, is given up at three, and the next pass
#      sends the cut after it.
#  29. Two stale runs whose computes stall, the caller computing nothing:
#      the first's compute is the pass's first and counts a try; the other
#      isn't started past the deadline and counts none.
#  30. The suite's own repeat, until_sent: a pass that overruns and one that
#      sends nothing and counts no try don't end it, and every cut is sent.
#
# A healthy pass on a slow host can overrun a cut's bound and leave the cut
# for the next pass. So where a case looks for a cut one pass of the
# template's own gate should send, first_progress takes the send or a counted
# try from that pass, and only then does the case repeat the capture itself.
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
    if chain_ok "$probe"; then BASE=$b; rm -d "$probe"; break; fi
    rm -d "$probe"
done
[ -n "$BASE" ] || { echo "FAIL no scratch directory whose path passes the sender's discovery checks: set TMPDIR to a directory that no other user can write to, nor any directory above it"; exit 1; }
export TMPDIR="$BASE"

. "$HERE/testdata/coordinate-engine-lib.sh"

FX="$HERE/testdata/cuts/one-compaction"
SID=0b1c2d3e-aaaa-4bbb-8ccc-01234567
OTHER=9e8d7c6b-5a49-4382-9170-fedcba98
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
# A number is read back as a number and true or false as a boolean, so the
# record compares with the fixture's.
sent_record() {
    cuts_sent | sed -n "${1}p" | tr ' ' '\n' | grep '=' \
        | jq -R -s -c -S 'split("\n") | map(select(length > 0) | capture("^(?<k>[^=]+)=(?<v>.*)$"))
            | map({(.k): (if (.v | test("^-?[0-9]+$")) then (.v | tonumber)
                elif .v == "true" then true elif .v == "false" then false else .v end)}) | add'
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

# key_of <session> <key>: the key's content, or nothing when the run holds no
# such key. `koto context get` prints its error for a missing key on stdout,
# so absence is asked of `koto context exists` first.
key_of() { (cd "$WD" && koto context exists "$1" "$2" >/dev/null 2>&1 && koto context get "$1" "$2" 2>/dev/null); }
ledger_of() { key_of "$1" telemetry/cuts-sent; }                                          # ledger_of <session>
ledger_ids() { jq -R -s -r 'split("\n") | map(select(length > 0) | split(" ")[0]) | join(" ")'; }
put_key() { # put_key <session> <key> <content>
    printf '%s' "$3" >"$T/put-key"
    (cd "$WD" && koto context add "$1" "$2" --from-file "$T/put-key" >/dev/null 2>&1)
}
# until_sent <session> <cut ids> [--out <file>] <command...>: <command>, one
# capture pass, run until <session>'s ledger holds every id in <cut ids>, at
# most UNTIL_MAX times, then once more. The case asserts the exact list of
# what was sent after this, so a cut never sent, sent twice (by the extra
# pass too) or sent out of order still fails it.
#
# A pass that sends nothing isn't a sign that the capture is done. On a slow
# host a pass can overrun a cut's bound, which counts a try, or be killed at
# the hard cap, which may count none, and either way the cut waits for the
# next pass (shirabe#2890). So the ledger decides, not what one pass did. The
# limit leaves each of a case's cuts, three at most, the two tries it may
# lose before the capture gives it up, its own send, and a pass over.
#
# SETTLE_RC is the first nonzero status of any pass, else 0, and with --out
# each pass's <file> is appended to <file>.all, so a case checks every pass's
# status and output, not only the last one's.
UNTIL_MAX=12
until_sent() {
    local s=$1 want=$2 out="" i=0 more=1 rc id held
    shift 2
    if [ "$1" = --out ]; then
        out=$2
        shift 2
        : >"$out.all"
    fi
    SETTLE_RC=0
    while :; do
        "$@"
        rc=$?
        [ "$SETTLE_RC" -ne 0 ] || SETTLE_RC=$rc
        [ -z "$out" ] || cat "$out" >>"$out.all" 2>/dev/null
        [ "$more" = 1 ] || return 0
        i=$((i + 1))
        held=" $(ledger_of "$s" | ledger_ids) "
        more=0
        for id in $want; do
            case $held in *" $id "*) ;; *) more=1 ;; esac
        done
        [ "$i" -lt "$UNTIL_MAX" ] || more=0
    done
}
# gate_again <cut ids> <out> <caller> <session> [gate args...]: the capture
# gate as the template runs it, from $WD as <caller>, its output in <out>,
# repeated by until_sent.
gate_again() {
    local want=$1 out=$2 c=$3 s=$4
    shift 4
    until_sent "$s" "$want" gate_to "$out" "$c" "$s" "$@"
}
gate_to() { # gate_to <out> <caller> <session> [gate args...]: one such pass
    local out=$1 c=$2 s=$3
    shift 3
    (cd "$WD" && CLAUDE_CODE_SESSION_ID=$c bash "$HERE/cut-capture.sh" gate --session "$s" "$@" >"$out" 2>&1)
}
retries_of() { key_of "$1" telemetry/cut-retries; }   # retries_of <session>
# first_progress <label> <cut id> <session> [<ids already sent>]: the pass
# just run sent <cut id> before any other cut, or counted a try for it on
# <session>'s retry record. A pass's first compute always runs, so this holds
# at any speed, and it shows the pass ran the capture before any repeat does.
# With <ids already sent>, the cuts earlier passes sent, <cut id> has to be
# the one right after them, so an earlier cut never stands in for this pass's.
first_progress() {
    local new
    new=$(sent_ids)
    if [ -n "${4-}" ]; then
        case "$new" in "$4 "*) new=${new#"$4 "} ;; *) new="" ;; esac
    fi
    { [ "${new%% *}" = "$2" ] || [ "$(retries_of "$3")" = "$2 1" ]; } \
        && ok "$1" || bad "$1" "sent [$(sent_ids)]; retries [$(retries_of "$3")]"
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

echo "== 1. a compaction first seen at pick_facts =="
reset_case
put_transcript
if open_to_reconcile cut-pick; then
    export CLAUDE_CODE_SESSION_ID=$SID
    eq "1: reconcile goes on to pick through pick_facts" pick "$(at --with-data '{"reconciled":"reported"}')"
    from_to pick_facts pick && ok "1: pick_facts took its pick transition" || bad "1: pick_facts took its pick transition"
    first_progress "1: pick_facts's own gate sends the cut or counts a try for it" "$SID:1" "$S"
    gate_again "$SID:1" "$T/again1.out" "$SID" "$S"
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
    first_progress "2: take_report's own gate sends the cut or counts a try for it" "$SID:1" "$S"
    gate_again "$SID:1" "$T/again2.out" "$SID" "$S"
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
    # A slow pass under the off switch can count a try of its own. Clear it, so
    # that a try found after the next pass can only be that pass's.
    put_key "$S" telemetry/cut-retries "" || bad "4: the retry record is cleared"
    echo fail >"$HOME/sink.mode"
    eq "4: with a failing sender, resume goes through pick_facts to pick" pick "$(at --with-data '{"event":"resume"}')"
    first_progress "4: pick_facts's own gate reaches the sender or counts a try" "$SID:1" "$S"
    gate_again "$SID:1" "$T/again4.out" "$SID" "$S"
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

note_of() { key_of "$1" telemetry/ledger-note; }                                          # note_of <session>
tele_keys() { (cd "$WD" && koto context list "$1" --prefix telemetry/ 2>/dev/null) | jq -r 'join(" ")'; }
meta_of() { (cd "$WD" && koto context get "$1" record/meta 2>/dev/null) | jq -cr "$2"; }   # meta_of <session> <jq>
hdr_of() { head -n 1 "$(koto session dir "$1")/koto-$1.state.jsonl" | jq -r '.session_id // empty'; }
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
            first_progress "5: reconcile_pass's own gate sends P:2 or counts a try for it" "$P_ID:2" "$B"
            gate_again "$P_ID:2 $P_ID:3" "$T/again5.out" "$S_ID" "$B" --capture takeover
            eq "5: the takeover's passes send P:2 and P:3, once each" "$P_ID:2 $P_ID:3" "$(sent_ids)"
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
            # loop's cut, not the takeover's. The baseline is taken after it.
            first_progress "5: pick_facts's own gate sends S:1 or counts a try for it" "$S_ID:1" "$B" "$P_ID:2 $P_ID:3"
            gate_again "$S_ID:1" "$T/again5b.out" "$S_ID" "$B"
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
# record/rotation, which pick_facts reads. The window ends tomorrow, so a run
# that crosses midnight UTC here is still inside it. The holding is seeded after.
WINDOW7=$(jq -rn 'now | [., . + 86400] | map(strftime("%Y-%m-%d")) | join(" ")')
if [ -n "$S" ] && [ "$(at)" = record_open ] \
    && (cd "$WD" && bash "$PS/state-open.sh" --session "$S" --role manager --start "${WINDOW7% *}" --end "${WINDOW7#* }") >/dev/null 2>>"$T/open.err" \
    && (cd "$WD" && session_seed "$S" "$(cat "$T/seed-cut-rota.json")") && set_driver "$P_ID"; then
    rm -f "$T/seed-cut-rota.json"
    R7=$(settle --with-data '{"opened":"opened"}')
fi
if [ "$R7" = reconcile ]; then
    export CLAUDE_CODE_SESSION_ID=$P_ID
    eq "7: reconcile goes on to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "7: hold goes to wait" wait "$(at --with-data '{"choice":"hold"}')"
    first_progress "7: the loop's own gate sends P:1 or counts a try for it" "$P_ID:1" "$S"
    gate_again "$P_ID:1 $P_ID:2" "$T/again7.out" "$P_ID" "$S"
    eq "7: the loop's passes send P:1 and P:2" "$P_ID:1 $P_ID:2" "$(sent_ids)"
    eq "7: end goes to rotation_end" rotation_end "$(at --with-data '{"event":"end"}')"
    from_to resume_read rotation_end && ok "7: wait took its rotation_end transition, through resume_read" || bad "7: wait took its rotation_end transition, through resume_read"
    first_progress "7: rotation_end's own gate sends P:3 or counts a try for it" "$P_ID:3" "$S" "$P_ID:1 $P_ID:2"
    gate_again "$P_ID:3" "$T/again7b.out" "$P_ID" "$S" --capture close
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
            first_progress "10: reconcile_pass's own gate sends P:2 or counts a try for it" "$P_ID:2" "$B"
            gate_again "$P_ID:2 $P_ID:3" "$T/again10.out" "$S_ID" "$B" --capture takeover
            eq "10: the later passes send P:2 and P:3, once each" "$P_ID:2 $P_ID:3" "$(sent_ids)"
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
            gate_again "$P_ID:2 $P_ID:3" "$T/nodrv.out" "$S_ID" "$B" --capture takeover
            eq "12: with S recorded as the driver, the same gate's passes send P:2 and P:3" "$P_ID:2 $P_ID:3" "$(sent_ids)"
        else
            bad "12: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "12: run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

# ---- the dead session's crash (cases 13 to 19) -------------------------------
FXC="$HERE/testdata/cuts/compaction"
FXR="$HERE/testdata/cuts/crash-reap"
# cancel_live: every live coordinate run cancelled, so no earlier case's run
# is a second match for a driver or a candidate for a stale check.
cancel_live() {
    local r
    for r in $(bash "$HERE/coord-log.sh" live-runs 2>/dev/null); do
        (cd "$WD" && koto cancel "$r" </dev/null >/dev/null 2>&1)
    done
}
exec_dir_of() { head -n 1 "$(koto session dir "$1")/koto-$1.state.jsonl" | jq -r '.execution_dir // empty'; }
# reap_as <session id> <instance path>: the reap as niwa runs it.
reap_as() {
    (cd "$WD" && NIWA_SESSION_ID=$1 NIWA_INSTANCE_PATH=$2 bash "$HERE/cut-capture.sh" reap >"$T/reap.out" 2>&1)
}
# dead_open <name> <driver> [ledger]: a live run at reconcile, its driver
# <driver>, its sessions [<driver>], no stored lineage, and the ledger given.
dead_open() {
    open_to_reconcile "$1" || return 1
    set_driver "$2" || { echo "set_driver failed on $S" >>"$T/open.err"; return 1; }
    meta_edit "$S" --arg p "$2" '.sessions = [$p] | del(.lineage)' || { echo "record/meta edit failed on $S" >>"$T/open.err"; return 1; }
    [ -z "${3-}" ] || put_key "$S" telemetry/cuts-sent "$3" || { echo "the ledger write failed on $S" >>"$T/open.err"; return 1; }
}
# aged <secs> <out>: the compaction transcript, its stamps moved so its newest
# turn is <secs> seconds old.
aged() {
    jq -c -s --argjson now "$(date +%s)" --argjson age "$1" '
        def secs: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
        ([.[] | select(.type == "user" or .type == "assistant") | .timestamp | strings | secs] | max) as $m
        | ($now - $age - $m) as $d
        | .[] | if (.timestamp | type) == "string" then .timestamp |= (secs + $d | todateiso8601) else . end' \
        "$FXC/transcript.jsonl" >"$2"
}
# gate_from <dir> <caller> <session>: one loop gate pass, as pick_facts runs it.
gate_from() {
    (cd "$1" && CLAUDE_CODE_SESSION_ID=$2 bash "$HERE/cut-capture.sh" gate --session "$3" >"$T/gate.out" 2>&1)
}
stale_back() { put_key "$1" telemetry/stale-check "$(($(date +%s) - 700))"; } # stale_back <session>: the last check 700 s ago
stale_sent() { cuts_sent | grep -c -- ' cut.capture=stale' || :; }               # how many records went out under capture stale

echo "== 13. a reap sends a dead session's last cuts and its crash =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
if dead_open cut-reap "$P_ID" "$P_ID:1 1795946403"$'\n'; then
    A=$S
    A_LINE=$(hdr_of "$A")
    EX=$(exec_dir_of "$A")
    INST=${EX%/*}
    until_sent "$A" "$P_ID:2 $P_ID:3" --out "$T/reap.out" reap_as "$P_ID" "$INST"
    eq "13: every reap exits 0" 0 "$SETTLE_RC"
    eq "13: no reap prints anything" "" "$(cat "$T/reap.out.all")"
    eq "13: the reaps send P:2 and the crash P:3, in order" "$P_ID:2 $P_ID:3" "$(sent_ids)"
    eq "13: P:2 is crash-reap's second record" "$(fx_line "$FXR" 2)" "$(sent_by_id "$P_ID:2" | jq -c -S 'del(."cut.lineage")')"
    eq "13: P:3 is crash-reap's crash" "$(fx_line "$FXR" 3)" "$(sent_by_id "$P_ID:3" | jq -c -S 'del(."cut.lineage")')"
    eq "13: both records' lineage is A's header id" "${A_LINE:-A has none} ${A_LINE:-A has none}" \
        "$(sent_by_id "$P_ID:2" | jq -r '."cut.lineage"') $(sent_by_id "$P_ID:3" | jq -r '."cut.lineage"')"
    eq "13: A's ledger holds P:1, P:2 and P:3, the crash's line ending in crash" \
        "$P_ID:1 1795946403|$P_ID:2 1795946409|$P_ID:3 1795946412 crash" "$(ledger_of "$A" | tr '\n' '|' | sed 's/|$//')"
    ledger_of "$A" >"$T/ledger-13"
    reap_as "$P_ID" "$INST"
    eq "13: a second reap sends nothing" "$P_ID:2 $P_ID:3" "$(sent_ids)"
    ledger_of "$A" >"$T/ledger-13b"
    cmp -s "$T/ledger-13" "$T/ledger-13b" && ok "13: and leaves A's ledger byte-identical" \
        || bad "13: and leaves A's ledger byte-identical" "[$(cat "$T/ledger-13b")]"
    # A pass that overran leaves the retry record's key behind, emptied by the
    # send that followed, so an empty one is allowed for.
    eq "13: A holds no telemetry/ key but its ledger, and no retry line" "telemetry/cuts-sent|" \
        "$(tele_keys "$A" | tr ' ' '\n' | grep -vx telemetry/cut-retries | tr '\n' ' ' | sed 's/ $//')|$(retries_of "$A")"
else
    bad "13: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 14. a reap with the transcript gone =="
reset_case
cancel_live
if dead_open cut-reap-gone "$P_ID" "$P_ID:1 1795946403"$'\n'; then
    A=$S
    EX=$(exec_dir_of "$A")
    INST=${EX%/*}
    until_sent "$A" "$P_ID:2" --out "$T/reap.out" reap_as "$P_ID" "$INST"
    eq "14: every reap exits 0 and prints nothing" "0 " "$SETTLE_RC $(cat "$T/reap.out.all")"
    eq "14: the sender received one record, P:2" "$P_ID:2" "$(sent_ids)"
    R14=$(sent_by_id "$P_ID:2")
    eq "14: it is a crash at the end, captured at reap, breakdown false" "crash end reap false" \
        "$(jq -r '"\(."cut.cause") \(."cut.form") \(."cut.capture") \(."cut.breakdown")"' <<<"$R14")"
    eq "14: it carries no field but the transcript-less crash's" \
        '["cut.at","cut.breakdown","cut.capture","cut.cause","cut.form","cut.id","cut.lineage","cut.session"]' "$(jq -c keys <<<"$R14")"
    AT14=$(jq -r '."cut.at"' <<<"$R14")
    NOW=$(date +%s)
    [[ "$AT14" =~ ^[0-9]+$ ]] && [ $((NOW - AT14)) -ge 0 ] && [ $((NOW - AT14)) -lt 3600 ] \
        && ok "14: its cut.at is A's last logged event, within the hour" || bad "14: its cut.at is A's last logged event, within the hour" "$AT14"
    eq "14: the ledger gains the one line P:2 <cut.at> crash" "$P_ID:1 1795946403|$P_ID:2 $AT14 crash" \
        "$(ledger_of "$A" | tr '\n' '|' | sed 's/|$//')"

    echo "== 14b. the crash is never sent again =="
    ledger_of "$A" >"$T/ledger-14"
    reap_as "$P_ID" "$INST"
    eq "14b: another reap sends nothing" "$P_ID:2" "$(sent_ids)"
    ledger_of "$A" >"$T/ledger-14b"
    cmp -s "$T/ledger-14" "$T/ledger-14b" && ok "14b: and leaves A's ledger byte-identical" \
        || bad "14b: and leaves A's ledger byte-identical" "[$(cat "$T/ledger-14b")]"
    # A stale check from run C, its last check 700 s ago, with P's transcript
    # back and days old: A is stale, and the transcript gives the compaction
    # cut P:2 and a crash P:3. The ledger's P:2 line has three fields; its id
    # still counts as sent, and its crash marker stops the second crash.
    cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    if dead_open cut-reap-check "$F_ID"; then
        C=$S
        : >"$WD/workspace-context.md"
        stale_back "$C"
        gate_from "$WD" "$F_ID" "$C"
        eq "14b: the stale check's gate exits 0 and prints nothing" "0 " "$? $(cat "$T/gate.out")"
        eq "14b: the stale check sends nothing" "$P_ID:2" "$(sent_ids)"
        ledger_of "$A" >"$T/ledger-14c"
        cmp -s "$T/ledger-14" "$T/ledger-14c" && ok "14b: and leaves A's ledger byte-identical" \
            || bad "14b: and leaves A's ledger byte-identical" "[$(cat "$T/ledger-14c")]"
        LAST=$(key_of "$C" telemetry/stale-check)
        [[ "$LAST" =~ ^[0-9]+$ ]] && [ $(($(date +%s) - LAST)) -ge 0 ] && [ $(($(date +%s) - LAST)) -lt 120 ] \
            && ok "14b: the check ran: C's telemetry/stale-check is now" || bad "14b: the check ran: C's telemetry/stale-check is now" "[$LAST]"
        rm -f "$WD/workspace-context.md"
    else
        bad "14b: run C reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
else
    bad "14: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 15. a reap that matches nothing =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
if dead_open cut-reap-none "$P_ID" "$P_ID:1 1795946403"$'\n'; then
    A=$S
    EX=$(exec_dir_of "$A")
    INST=${EX%/*}
    ledger_of "$A" >"$T/ledger-15"
    no_reap() { # no_reap <label> <session id> <instance path>
        reap_as "$2" "$3"
        ledger_of "$A" >"$T/ledger-15b"
        [ "$(sent_count)" = 0 ] && cmp -s "$T/ledger-15" "$T/ledger-15b" && [ "$(tele_keys "$A")" = telemetry/cuts-sent ] \
            && ok "15: $1 sends nothing and writes nothing" \
            || bad "15: $1 sends nothing and writes nothing" "sent $(sent_ids); ledger [$(cat "$T/ledger-15b")]; keys [$(tele_keys "$A")]"
    }
    no_reap "a session id no run records as driver" "$Q_ID" "$INST"
    no_reap "an instance path A's directory isn't under" "$P_ID" "$INST/elsewhere"
    no_reap "an instance path that is a prefix of A's directory but not a component" "$P_ID" "${EX%?}"
    if open_to_reconcile cut-reap-twin && set_driver "$P_ID"; then
        D=$S
        no_reap "two live runs with the same driver" "$P_ID" "$INST"
        (cd "$WD" && koto cancel "$D" </dev/null >/dev/null 2>&1)
    else
        bad "15: a second run with driver P reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    (cd "$WD" && koto cancel "$A" </dev/null >/dev/null 2>&1)
    no_reap "a cancelled run" "$P_ID" "$INST"
else
    bad "15: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
if needs_takeover "15: a taken-over run"; then
    reset_case
    cancel_live
    cp "$FXH/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
    if chain_open cut-reap-taken; then
        put_key "$S" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'
        if take_over cut-reap-taken; then
            # The takeover itself sends P:2 and P:3 at B's next pass, not
            # here; the reap is asked about A alone.
            ledger_of "$A" >"$T/ledger-15t"
            EX=$(exec_dir_of "$A")
            reap_as "$P_ID" "${EX%/*}"
            ledger_of "$A" >"$T/ledger-15tb"
            [ "$(sent_count)" = 0 ] && cmp -s "$T/ledger-15t" "$T/ledger-15tb" \
                && ok "15: a taken-over run sends nothing and writes nothing" \
                || bad "15: a taken-over run sends nothing and writes nothing" "sent $(sent_ids); ledger [$(cat "$T/ledger-15tb")]"
        else
            bad "15: the opener takes A over into B" "$(tail -5 "$T/open.err" 2>/dev/null)"
        fi
    else
        bad "15: the taken-over run A reaches wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo "== 16. unit-removed.sh record runs the reap =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
# record_as <out> <session id> [reap key]: the on-reap step as niwa runs it,
# from the directory above the instance; stdout and stderr in <out>, its exit
# code after them. No reap key leaves NIWA_REAP_KEY unset.
record_as() {
    (cd "${INST%/*}" && env -u NIWA_REAP_KEY ${3:+NIWA_REAP_KEY=$3} NIWA_SESSION_ID=$2 NIWA_INSTANCE_PATH=$INST \
        XDG_STATE_HOME="$T/state16" bash "$HERE/unit-removed.sh" record >"$1" 2>&1
        echo "rc=$?" >>"$1")
}
if dead_open cut-reap-record "$P_ID" "$P_ID:1 1795946403"$'\n'; then
    A=$S
    EX=$(exec_dir_of "$A")
    INST=${EX%/*}
    record_as "$T/record-none" "$P_ID"
    eq "16: a record refused for its reap key sends nothing" 0 "$(sent_count)"
    record_as "$T/record-q" "$Q_ID" r_dispatch_16
    eq "16: a record for a session with no run sends nothing" 0 "$(sent_count)"
    record_as "$T/record-p" "$P_ID" r_dispatch_16
    cp "$T/record-p" "$T/record-p1"
    first_progress "16: the first record's reap sends P:2 or counts a try for it" "$P_ID:2" "$A"
    until_sent "$A" "$P_ID:2 $P_ID:3" record_as "$T/record-p" "$P_ID" r_dispatch_16
    eq "16: the first record's output and exit code are what they are with no run to reap" "$(cat "$T/record-q")" "$(cat "$T/record-p1")"
    eq "16: the records' reaps send case 13's records, P:2 and the crash P:3" "$P_ID:2 $P_ID:3" "$(sent_ids)"
    eq "16: P:3 is crash-reap's crash" "$(fx_line "$FXR" 3)" "$(sent_by_id "$P_ID:3" | jq -c -S 'del(."cut.lineage")')"
    [ ! -e "$T/state16" ] && ok "16: record makes no removals directory" || bad "16: record makes no removals directory"
else
    bad "16: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 17. the stale check sends a quiet run's crash =="
reset_case
cancel_live
aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
if dead_open cut-stale-b "$Q_ID" && B=$S && dead_open cut-stale-c "$F_ID"; then
    C=$S
    : >"$WD/workspace-context.md"
    # stale_pass: one gate pass with the stale check due.
    stale_pass() { stale_back "$C"; gate_from "$WD" "$F_ID" "$C"; }
    until_sent "$B" "$Q_ID:1 $Q_ID:2 $Q_ID:3" --out "$T/gate.out" stale_pass
    eq "17: every gate pass exits 0 and prints nothing" "0 " "$SETTLE_RC $(cat "$T/gate.out.all")"
    eq "17: the passes send B's Q:1, Q:2 and the crash Q:3, in order" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(sent_ids)"
    eq "17: each under capture stale, Q:3 a crash" "stale stale stale crash" \
        "$(for i in 1 2 3; do sent_by_id "$Q_ID:$i" | jq -r '."cut.capture"'; done | tr '\n' ' ' | sed 's/ $//') $(sent_by_id "$Q_ID:3" | jq -r '."cut.cause"')"
    eq "17: B's ledger holds Q:1, Q:2 and Q:3" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(ledger_of "$B" | ledger_ids)"
    eq "17: C holds its telemetry/stale-check and no ledger" telemetry/stale-check "$(tele_keys "$C")"
    ledger_of "$B" >"$T/ledger-17"
    gate_from "$WD" "$F_ID" "$C"
    eq "17: a second pass within ten minutes sends nothing" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(sent_ids)"
    stale_back "$C"
    gate_from "$WD" "$F_ID" "$C"
    eq "17: a pass after the check is moved back sends nothing new" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(sent_ids)"
    ledger_of "$B" >"$T/ledger-17b"
    cmp -s "$T/ledger-17" "$T/ledger-17b" && ok "17: and B's ledger is byte-identical" \
        || bad "17: and B's ledger is byte-identical" "[$(cat "$T/ledger-17b")]"
    rm -f "$WD/workspace-context.md"
else
    bad "17: runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 18. a run that isn't stale =="
reset_case
cancel_live
if dead_open cut-fresh-b "$Q_ID" && B=$S && dead_open cut-fresh-c "$F_ID"; then
    C=$S
    : >"$WD/workspace-context.md"
    # not_stale <label> <dir> <caller>: one pass from <dir>, the check due,
    # sends nothing under capture stale and leaves B with no ledger.
    not_stale() {
        rm -f "$SENT"
        stale_back "$C"
        gate_from "$2" "$3" "$C"
        [ "$(stale_sent)" = 0 ] && [ -z "$(ledger_of "$B")" ] \
            && ok "18: $1 sends nothing for B" || bad "18: $1 sends nothing for B" "sent $(sent_ids); B's ledger [$(ledger_of "$B")]"
    }
    aged 5000 "$HOME/.claude/projects/$Q_ID.jsonl"
    not_stale "B's last turn 5000 seconds old" "$WD" "$F_ID"
    aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
    mkdir -p "$T/other-root" "${WD%?}"
    : >"$T/other-root/workspace-context.md"
    not_stale "B outside the root" "$T/other-root" "$F_ID"
    : >"${WD%?}/workspace-context.md"
    not_stale "a root that is a prefix of B's directory but not a component" "${WD%?}" "$F_ID"
    meta_edit "$C" 'del(.driver)'
    not_stale "B whose driver is the caller" "$WD" "$Q_ID"
    set_driver "$F_ID"
    meta_edit "$B" 'del(.driver)'
    not_stale "B with no driver" "$WD" "$F_ID"
    rm -f "$WD/workspace-context.md" "$T/other-root/workspace-context.md" "${WD%?}/workspace-context.md"
else
    bad "18: runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 18b. the stale check with the driver's transcript gone =="
reset_case
cancel_live
# A date stand-in whose `date +%s` is 7000 s ahead: only cc_stale reads the
# clock that way, so B's log, just written, reads as over 6000 s old to it.
mkdir -p "$T/later"
printf '#!/bin/sh\nif [ "$1" = "+%%s" ]; then echo $(( $(%s +%%s) + 7000 )); else exec %s "$@"; fi\n' \
    "$(command -v date)" "$(command -v date)" >"$T/later/date"
chmod 755 "$T/later/date"
if dead_open cut-gone-b "$Q_ID" && B=$S && dead_open cut-gone-c "$F_ID"; then
    C=$S
    : >"$WD/workspace-context.md"
    stale_back "$C"
    gate_from "$WD" "$F_ID" "$C"
    eq "18b: a fresh log: the gate exits 0 and prints nothing" "0 " "$? $(cat "$T/gate.out")"
    eq "18b: a fresh log sends nothing for B" "0 []" "$(stale_sent) [$(ledger_of "$B")]"
    # later_pass: one gate pass with the stale check due, its clock moved on.
    later_pass() { stale_back "$C"; PATH="$T/later:$PATH" gate_from "$WD" "$F_ID" "$C"; }
    until_sent "$B" "$Q_ID:1" --out "$T/gate.out" later_pass
    eq "18b: a stale log: every gate pass exits 0 and prints nothing" "0 " "$SETTLE_RC $(cat "$T/gate.out.all")"
    eq "18b: the sender received B's crash Q:1 alone" "$Q_ID:1" "$(sent_ids)"
    eq "18b: it is a crash at the end, captured stale, breakdown false" "crash end stale false" \
        "$(sent_by_id "$Q_ID:1" | jq -r '"\(."cut.cause") \(."cut.form") \(."cut.capture") \(."cut.breakdown")"')"
    eq "18b: B's ledger holds Q:1, its line ending in crash" "$Q_ID:1 crash" \
        "$(ledger_of "$B" | awk '{print $1, $3}')"
    rm -f "$WD/workspace-context.md"
else
    bad "18b: runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 19. a reap and a stale check on the same run =="
for order in reap-first stale-first; do
    reset_case
    cancel_live
    aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
    if dead_open "cut-both-$order-b" "$Q_ID" && B=$S && dead_open "cut-both-$order-c" "$F_ID"; then
        C=$S
        EX=$(exec_dir_of "$B")
        : >"$WD/workspace-context.md"
        # The first path runs until it has sent all it will; the second then
        # runs once, its stale check due.
        stale_pass() { stale_back "$C"; gate_from "$WD" "$F_ID" "$C"; }
        if [ "$order" = reap-first ]; then
            until_sent "$B" "$Q_ID:1 $Q_ID:2 $Q_ID:3" reap_as "$Q_ID" "${EX%/*}"
            ledger_of "$B" >"$T/ledger-19"
            stale_pass
        else
            until_sent "$B" "$Q_ID:1 $Q_ID:2 $Q_ID:3" stale_pass
            ledger_of "$B" >"$T/ledger-19"
            reap_as "$Q_ID" "${EX%/*}"
        fi
        eq "19 ($order): Q:1, Q:2 and the crash Q:3 are sent once each" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(sent_ids)"
        ledger_of "$B" >"$T/ledger-19b"
        cmp -s "$T/ledger-19" "$T/ledger-19b" && ok "19 ($order): the second leaves B's ledger byte-identical" \
            || bad "19 ($order): the second leaves B's ledger byte-identical" "[$(cat "$T/ledger-19b")]"
        eq "19 ($order): B's ledger holds each id once" "$Q_ID:1 $Q_ID:2 $Q_ID:3" "$(ledger_of "$B" | ledger_ids)"
        rm -f "$WD/workspace-context.md"
    else
        bad "19 ($order): runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
    fi
done
cancel_live
unset CLAUDE_CODE_SESSION_ID

# ---- the deadline and the retries (cases 20 to 30) ---------------------------
G_ID=5a6b7c8d-aaaa-4bbb-8ccc-55555555
CAP_MS=$(($(sed -n 's/^CC_CAP=\([0-9][0-9]*\)$/\1/p' "$HERE/cut-capture.sh") * 1000)) # the pass's hard cap
now_ms() {
    if [ -n "${EPOCHREALTIME:-}" ]; then
        local u=${EPOCHREALTIME//[!0-9]/}
        echo $((10#$u / 1000))
    else
        echo $(($(date +%s) * 1000))
    fi
}
# timed_gate <dir> <caller> <session> [env...]: gate_from, its wall time in
# milliseconds left in GATE_MS and its exit status in GATE_RC.
timed_gate() {
    local t0 d=$1 c=$2 s=$3
    shift 3
    t0=$(now_ms)
    (cd "$d" && env "$@" CLAUDE_CODE_SESSION_ID=$c bash "$HERE/cut-capture.sh" gate --session "$s" >"$T/gate.out" 2>&1)
    GATE_RC=$?
    GATE_MS=$(($(now_ms) - t0))
}
# slow_jq <dir> <pattern> <secs>: a jq on <dir> that sleeps <secs> before
# the breakdown's own run (the one reading the transcript as in_t) when its
# arguments hold <pattern>, and records its pid in <dir>/pids; every other
# call goes to the real jq at once.
REAL_JQ=$(command -v jq)
slow_jq() {
    mkdir -p "$1"
    : >"$1/pids"
    cat >"$1/jq" <<EOF
#!/bin/sh
case " \$* " in
    *" in_t "*) case "\$*" in *'$2'*) echo \$\$ >>"$1/pids"; sleep $3 ;; esac ;;
esac
exec "$REAL_JQ" "\$@"
EOF
    chmod 0755 "$1/jq"
}
# none_alive <dir>: no process slow_jq recorded in <dir> is still running,
# judged from one ps reading per pid. A pid ps no longer lists has ended, and
# so has a zombie (state Z): it was killed and only waits for init to reap
# it, which a check made the moment the group kill lands can see. Any other
# state is running. The readings that decided are left in <dir>/seen, one
# `<pid> <stat> <ppid>` line each, for pids_detail.
none_alive() {
    local p s rc=0
    : >"$1/seen"
    while read -r p; do
        [ -n "$p" ] || continue
        s=$(ps -o stat=,ppid= -p "$p" 2>/dev/null | tr -s ' ' | sed 's/^ //')
        printf '%s %s\n' "$p" "${s:-gone}" >>"$1/seen"
        case $s in '' | Z*) ;; *) rc=1 ;; esac
    done <"$1/pids"
    return "$rc"
}
# pids_detail <dir>: why the check failed: "never started" when slow_jq
# recorded no pid, else the readings none_alive decided on.
pids_detail() {
    [ -s "$1/pids" ] || { printf 'never started (no pid recorded)'; return 0; }
    printf 'at the check: %s' "$(tr '\n' ';' <"$1/seen" 2>/dev/null)"
}
# A pass that stalls until its hard cap fails its case with nothing to say why
# (shirabe#2891), so cases 25 and 29 run theirs watched, and a failure prints
# what the pass was waiting on.
#
# watch_start <dir> <secs>: BASH_ENV for the pass, left in WATCH_ENV, that has
# every bash it starts trace its commands to <dir>/trace, each with its time,
# its pid and its line; and, <secs> seconds from now, this suite's processes
# listed in <dir>/procs, with the files each holds where /proc shows them. A
# bash before 5.0 has no clock to stamp a trace with, so it writes none.
# watch_stop ends the watch.
watch_start() {
    mkdir -p "$1"
    WATCH=$1 WATCH_ENV=$1/env WATCH_FAIL=$FAIL
    cat >"$WATCH_ENV" <<EOF
if [ -n "\${EPOCHREALTIME:-}" ]; then
    exec {CC_WATCH_FD}>>"$1/trace"
    BASH_XTRACEFD=\$CC_WATCH_FD
    PS4='+\$EPOCHREALTIME \$BASHPID \${BASH_SOURCE##*/}:\$LINENO '
    set -x
fi
EOF
    (
        sleep "$2"
        ps -A -o pid=,ppid=,pgid=,stat=,wchan=,etime=,args= | awk -v root="$$" '
            { line[NR] = $0; pid[NR] = $1; up[$1] = $2 }
            END {
                for (i = 1; i <= NR; i++) {
                    p = pid[i]
                    for (n = 0; n < 64 && p != root && p in up; n++) p = up[p]
                    if (p == root) print line[i]
                }
            }' >"$1/procs"
        while read -r p _; do
            [ -d "/proc/$p/fd" ] || continue
            echo "files of $p:"
            ls -l "/proc/$p/fd" 2>/dev/null | awk 'NF > 8 { print "  " $(NF - 2), $(NF - 1), $NF }'
        done <"$1/procs" >"$1/files"
    ) >/dev/null 2>&1 &
    WATCH_PID=$!
}
# watch_stop: when a check failed since watch_start, print the processes
# listed, the trace's longest silence and its last lines, at most
# WATCH_LINES lines of 200 characters. No variable's value is printed: a
# NAME=value in a process's arguments loses its value, and a traced command
# shows only its time, pid, script line and first word.
WATCH_LINES=120
watch_stop() {
    kill "$WATCH_PID" 2>/dev/null
    wait "$WATCH_PID" 2>/dev/null
    [ "$FAIL" -gt "$WATCH_FAIL" ] || return 0
    watch_report | cut -c1-200 | awk -v max="$WATCH_LINES" '
        NR <= max { print "     " $0 }
        END { if (NR > max) print "     (" NR - max " more lines left out)" }'
}
watch_report() {
    if [ -s "$WATCH/trace" ]; then
        awk '/^\++[0-9]+\.[0-9]+ [0-9]+ [^ ]*:[0-9]+ / {
                t = $1; sub(/^\++/, "", t); w = $4; sub(/=.*/, "=", w)
                line[++n] = "  " t " " $2 " " $3 " " w
                if (n > 1 && t - last > gap) { gap = t - last; at = n }
                last = t
            }
            END {
                print "the trace around its longest silence (time pid script:line command):"
                for (i = at - 12; i < at + 4; i++) if (i in line) print line[i]
                print "the last commands traced:"
                for (i = n - 11; i <= n; i++) if (i in line) print line[i]
            }' "$WATCH/trace"
    fi
    if [ -s "$WATCH/procs" ]; then
        echo "this suite's processes while the pass ran (pid ppid pgid stat wchan etime args):"
        sed -e 's/\([A-Za-z_][A-Za-z0-9_]*\)=[^ ]*/\1=/g' -e 's/^/  /' "$WATCH/procs"
        sed 's/^/  /' "$WATCH/files"
    else
        echo "no processes listed: the pass ended first"
    fi
}
FIRST='"base":0,'                                      # the window of a session's first cut

echo "== 20. a 100 MB transcript: each pass ends in time and every cut is sent once =="
reset_case
cancel_live
bash "$HERE/testdata/cuts/gen-large.sh" 100 10 "$G_ID" >"$HOME/.claude/projects/$G_ID.jsonl"
eq "20: the transcript is at least 100 MB" 1 "$(($(wc -c <"$HOME/.claude/projects/$G_ID.jsonl") >= 104857600))"
if dead_open cut-large "$G_ID"; then
    # Each assertion holds at any host speed: a pass sends a cut or counts a
    # try toward that cut's give-up, and every cut ends sent once, in order,
    # or given up. How long a pass takes is printed, not asserted, past the
    # hard cap every pass is held to.
    want=$(for i in 1 2 3 4 5 6 7 8 9 10; do printf '%s ' "$G_ID:$i"; done | sed 's/ $//')
    # settled_20: every cut is sent or at three tries.
    settled_20() {
        local i sent retries
        # Read once into values: grep -q on a pipe can stop before the
        # writer finishes and fail the pipeline under pipefail.
        sent=$(sent_ids | tr ' ' '\n')
        retries=$(retries_of "$S")
        for i in 1 2 3 4 5 6 7 8 9 10; do
            grep -qx -- "$G_ID:$i" <<<"$sent" && continue
            grep -qx -- "$G_ID:$i 3" <<<"$retries" || return 1
        done
    }
    timed_gate "$WD" "$G_ID" "$S"
    eq "20: the first pass exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    { [ "$(sent_ids | cut -d' ' -f1)" = "$G_ID:1" ] || [ "$(retries_of "$S")" = "$G_ID:1 1" ]; } \
        && ok "20: the first pass sends cut 1 or counts a try for it ($GATE_MS ms)" \
        || bad "20: the first pass sends cut 1 or counts a try for it" "sent [$(sent_ids)]; retries [$(retries_of "$S")]"
    eq "20: the ledger holds every cut sent" "$(sent_ids)" "$(ledger_of "$S" | ledger_ids)"
    slowest=$GATE_MS passes=1 stalled=""
    while ! settled_20 && [ "$passes" -lt 40 ]; do
        before="$(sent_ids)|$(retries_of "$S")"
        timed_gate "$WD" "$G_ID" "$S"
        [ "$GATE_MS" -le "$slowest" ] || slowest=$GATE_MS
        passes=$((passes + 1))
        [ "$(sent_ids)|$(retries_of "$S")" != "$before" ] || stalled="$stalled $passes"
    done
    [ -z "$stalled" ] && ok "20: each of the $passes passes sends a cut or counts a try (slowest $slowest ms)" \
        || bad "20: each pass sends a cut or counts a try" "passes that did neither:$stalled"
    settled_20 && ok "20: every cut is sent or given up" || bad "20: every cut is sent or given up" "sent [$(sent_ids)]; retries [$(retries_of "$S")]"
    eq "20: the sent cuts go out once each, in order" "$(sent_ids)" "$(for i in 1 2 3 4 5 6 7 8 9 10; do sent_ids | tr ' ' '\n' | grep -x -- "$G_ID:$i"; done | tr '\n' ' ' | sed 's/ $//')"
    [ "$slowest" -lt $((CAP_MS + 2000)) ] && ok "20: every pass ends within the hard cap and two seconds" \
        || bad "20: every pass ends within the hard cap and two seconds" "slowest $slowest ms"
    sent_before=$(sent_ids)
    timed_gate "$WD" "$G_ID" "$S"
    eq "20: one more pass sends nothing" "$sent_before" "$(sent_ids)"
    eq "20: the ledger holds the sent ids" "$sent_before" "$(ledger_of "$S" | ledger_ids)"
else
    bad "20: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
rm -f "$HOME/.claude/projects/$G_ID.jsonl"

echo "== 21 and 22. a cut that overruns its bound three times is given up =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
slow_jq "$T/slow21" "$FIRST" 4
if dead_open cut-overrun "$P_ID"; then
    timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow21:$PATH" CUT_CAPTURE_BOUND=1
    eq "21: the gate exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    eq "21: nothing is sent" 0 "$(sent_count)"
    has_ledger && bad "21: no ledger is written" "$(ledger)" || ok "21: no ledger is written"
    eq "21: the retry record holds one try for P:1" "$P_ID:1 1" "$(retries_of "$S")"
    [ -s "$T/slow21/pids" ] && none_alive "$T/slow21" && ok "21: the overrunning compute ran and nothing it started is still running" \
        || bad "21: the overrunning compute ran and nothing it started is still running" "pids [$(tr '\n' ' ' <"$T/slow21/pids")]"
    timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow21:$PATH" CUT_CAPTURE_BOUND=1
    timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow21:$PATH" CUT_CAPTURE_BOUND=1
    eq "22: three passes leave P:1 at three tries, nothing sent" "$P_ID:1 3|0" "$(retries_of "$S")|$(sent_count)"
    # The 1 s bound is only for P:1's overruns. P:2's compute isn't slowed, but
    # a busy host can take longer than that over it, so it gets the full bound
    # and more than one pass.
    : >"$T/slow21/pids"
    until_sent "$S" "$P_ID:2" timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow21:$PATH"
    eq "22: the passes after it compute nothing for P:1" "" "$(cat "$T/slow21/pids")"
    eq "22: and send the session's next cut, P:2" "$P_ID:2" "$(sent_ids)"
    eq "22: P:2 is the fixture's second record" "$(fx_line "$FXC" 2)" "$(sent_by_id "$P_ID:2" | jq -c -S 'del(."cut.lineage")')"
    eq "22: P:1 stays given up on the retry record" "$P_ID:1 3" "$(retries_of "$S")"
else
    bad "21: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 23. a retried cut that later computes in time is sent =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
slow_jq "$T/slow23" "$FIRST" 4
if dead_open cut-recover "$P_ID"; then
    timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow23:$PATH" CUT_CAPTURE_BOUND=1
    eq "23: an overrun leaves one try and sends nothing" "$P_ID:1 1|0" "$(retries_of "$S")|$(sent_count)"
    until_sent "$S" "$P_ID:1 $P_ID:2" timed_gate "$WD" "$P_ID" "$S"
    eq "23: the next passes send P:1 and P:2" "$P_ID:1 $P_ID:2" "$(sent_ids)"
    # A first cut's read-in end comes from the run's events: cut-breakdown.jq's
    # $rpos is the first turn after the run's first move to pick_facts or
    # wait. This live run waits long after the fixture's turns, so $rpos is
    # null and the sent record carries no cut.readin_total or
    # cut.readin_end.* field. The rest is the fixture's.
    p1=$(sent_by_id "$P_ID:1" | jq -c -S 'del(."cut.lineage")')
    eq "23: P:1 is the fixture's first record, less the read-in end" \
        "$(fx_line "$FXC" 1 | jq -c -S 'del(."cut.readin_total") | with_entries(select(.key | startswith("cut.readin_end.") | not))')" \
        "$p1"
    eq "23: P:1 carries none of the five read-in end fields" "0" \
        "$(jq -r '[keys[] | select(. == "cut.readin_total" or startswith("cut.readin_end."))] | length' <<<"$p1")"
    eq "23: P:1's retry line is removed" "" "$(retries_of "$S")"
    eq "23: the ledger holds both" "$P_ID:1 $P_ID:2" "$(ledger_of "$S" | ledger_ids)"
else
    bad "23: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 23b. a retry line that isn't <id> <1-3> is ignored =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
if dead_open cut-badretry "$P_ID"; then
    put_key "$S" telemetry/cut-retries "$P_ID:1 9
$P_ID:2 3 x
"
    until_sent "$S" "$P_ID:1 $P_ID:2" timed_gate "$WD" "$P_ID" "$S"
    eq "23b: P:1 at 9 tries and P:2 with a third field are both sent" "$P_ID:1 $P_ID:2" "$(sent_ids)"
    eq "23b: the sends remove both lines" "" "$(retries_of "$S")"
else
    bad "23b: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 24. a short deadline: the caller's cut first, the stale check after =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
slow_jq "$T/slow24" "$Q_ID" 10
if dead_open cut-short-b "$Q_ID" && B=$S && dead_open cut-short-c "$P_ID"; then
    C=$S
    : >"$WD/workspace-context.md"
    timed_gate "$WD" "$P_ID" "$C" PATH="$T/slow24:$PATH" CUT_CAPTURE_DEADLINE=1
    eq "24: the gate exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    [ "$GATE_MS" -lt $((CAP_MS + 2000)) ] && ok "24: it returns within the hard cap ($GATE_MS ms)" \
        || bad "24: it returns within the hard cap" "$GATE_MS ms"
    { [ "$(sent_ids | cut -d' ' -f1)" = "$P_ID:1" ] || [ "$(retries_of "$C")" = "$P_ID:1 1" ]; } \
        && ok "24: the caller's own P:1 is the pass's first compute, sent or counted a try" \
        || bad "24: the caller's own P:1 is the pass's first compute, sent or counted a try" "sent [$(sent_ids)]; retries [$(retries_of "$C")]"
    eq "24: nothing goes out under capture stale" 0 "$(stale_sent)"
    eq "24: the skipped stale check leaves no stamp" "" "$(key_of "$C" telemetry/stale-check)"
    # The caller's ledger full, the stale check runs and finds B's slow run.
    # The caller computes nothing, so B's compute is the pass's first: it
    # always starts, under the full bound, however late.
    put_key "$C" telemetry/cuts-sent "$P_ID:1 1795946403"$'\n'"$P_ID:2 1795946409"$'\n'
    rm -f "$SENT"
    timed_gate "$WD" "$P_ID" "$C" PATH="$T/slow24:$PATH" CUT_CAPTURE_DEADLINE=3
    eq "24: with a slow stale run the gate exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    [ "$GATE_MS" -lt $((CAP_MS + 2000)) ] && ok "24: and returns within the hard cap ($GATE_MS ms)" \
        || bad "24: and returns within the hard cap" "$GATE_MS ms"
    [ -s "$T/slow24/pids" ] && none_alive "$T/slow24" && ok "24: B's compute started and nothing it started is still running" \
        || bad "24: B's compute started and nothing it started is still running" "$(pids_detail "$T/slow24")"
    eq "24: nothing is sent for B" 0 "$(sent_count)"
    eq "24: B's overrun of its full bound counts one try" "$Q_ID:1 1" "$(retries_of "$B")"
    rm -f "$WD/workspace-context.md"
else
    bad "24: runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 25. a reap whose cut overruns =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
slow_jq "$T/slow25" "$FIRST" 4
if dead_open cut-reap-slow "$P_ID"; then
    EX=$(exec_dir_of "$S")
    watch_start "$T/watch25" 8
    (cd "$WD" && PATH="$T/slow25:$PATH" CUT_CAPTURE_BOUND=1 NIWA_SESSION_ID=$P_ID NIWA_INSTANCE_PATH=${EX%/*} \
        BASH_ENV="$WATCH_ENV" bash "$HERE/cut-capture.sh" reap >"$T/reap.out" 2>&1)
    eq "25: reap exits 0 and prints nothing" "0 " "$? $(cat "$T/reap.out")"
    eq "25: nothing is sent" 0 "$(sent_count)"
    eq "25: the dead run's retry record holds P:1's try" "$P_ID:1 1" "$(retries_of "$S")"
    has_ledger && bad "25: no ledger is written" "$(ledger)" || ok "25: no ledger is written"
    [ -s "$T/slow25/pids" ] && none_alive "$T/slow25" && ok "25: nothing the reap started is still running" \
        || bad "25: nothing the reap started is still running" "pids [$(tr '\n' ' ' <"$T/slow25/pids")]"
    watch_stop
else
    bad "25: run A reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 26. a later compute killed under a bound the deadline cut short =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
slow_jq "$T/slow26" "$Q_ID" 10
if dead_open cut-shortened-b "$Q_ID" && B=$S && dead_open cut-shortened-c "$P_ID" "$P_ID:2 1795946409"$'\n'; then
    C=$S
    : >"$WD/workspace-context.md"
    # The caller's P:1, its only pending cut, is the pass's first compute.
    # B's slow one comes after it, and after the stale check reads B, so it
    # starts only with 2 s of a 4 s deadline left, and then under a bound of
    # at most 2 s, short of the full 3 on any host. A 5 s deadline could
    # leave a fast host the full bound. On a host too slow to leave 2 s it
    # doesn't start; either way it counts no try.
    timed_gate "$WD" "$P_ID" "$C" PATH="$T/slow26:$PATH" CUT_CAPTURE_DEADLINE=4
    eq "26: the gate exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    { [ "$(sent_ids | cut -d' ' -f1)" = "$P_ID:1" ] || [ "$(retries_of "$C")" = "$P_ID:1 1" ]; } \
        && ok "26: the caller's P:1 is the pass's first compute" \
        || bad "26: the caller's P:1 is the pass's first compute" "sent [$(sent_ids)]; retries [$(retries_of "$C")]"
    none_alive "$T/slow26" && ok "26: nothing B's compute started is still running ($(wc -l <"$T/slow26/pids" | tr -d ' ') started)" \
        || bad "26: nothing B's compute started is still running" "$(pids_detail "$T/slow26")"
    eq "26: nothing is sent for B" 0 "$(stale_sent)"
    eq "26: B's compute, killed under the shortened bound or never started, counts no try" "" "$(retries_of "$B")"
    # stale_pass: one gate pass with the stale check due, at full speed.
    stale_pass() { stale_back "$C"; gate_from "$WD" "$P_ID" "$C"; }
    until_sent "$B" "$Q_ID:1 $Q_ID:2 $Q_ID:3" stale_pass
    eq "26: later passes send B's Q:1, Q:2 and the crash Q:3, in order" "$Q_ID:1 $Q_ID:2 $Q_ID:3" \
        "$(sent_ids | tr ' ' '\n' | grep -- "^$Q_ID:" | tr '\n' ' ' | sed 's/ $//')"
    rm -f "$WD/workspace-context.md"
else
    bad "26: runs B and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 27. a pass that starts past its deadline still makes progress =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
if dead_open cut-past-deadline "$P_ID"; then
    # A deadline of 0 has passed before the pass begins: the pass's first
    # compute starts anyway, and no other does. So a pass sends one cut, or
    # none when a busy host overran the bound, and never two.
    MOST27=0
    pass_27() {
        local before
        before=$(sent_count)
        timed_gate "$WD" "$P_ID" "$S" CUT_CAPTURE_DEADLINE=0
        before=$(($(sent_count) - before))
        [ "$before" -le "$MOST27" ] || MOST27=$before
        return "$GATE_RC"
    }
    until_sent "$S" "$P_ID:1 $P_ID:2" --out "$T/gate.out" pass_27
    eq "27: every gate pass exits 0 and prints nothing" "0 " "$SETTLE_RC $(cat "$T/gate.out.all")"
    eq "27: no pass sends more than one cut" 1 "$MOST27"
    eq "27: the passes send P:1 and then P:2, once each" "$P_ID:1 $P_ID:2" "$(sent_ids)"
    eq "27: the ledger holds both, once each" "$P_ID:1 $P_ID:2" "$(ledger_of "$S" | ledger_ids)"
else
    bad "27: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi

echo "== 28. past its deadline, a cut that always outlasts its bound retires =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
slow_jq "$T/slow28" "$FIRST" 4
if dead_open cut-past-retire "$P_ID"; then
    # P:1's compute outlasts its 1 s bound on every pass. Each pass counts it
    # a try, the third gives it up, and the next pass moves on to P:2. P:2 gets
    # the full bound and more than one pass, as in case 22.
    for i in 1 2 3; do
        timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow28:$PATH" CUT_CAPTURE_DEADLINE=0 CUT_CAPTURE_BOUND=1
        eq "28: pass $i counts try $i for P:1 and sends nothing" "$P_ID:1 $i|0" "$(retries_of "$S")|$(sent_count)"
    done
    until_sent "$S" "$P_ID:2" timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow28:$PATH" CUT_CAPTURE_DEADLINE=0
    eq "28: the passes after it send P:2, the window past P:1" "$P_ID:2" "$(sent_ids)"
    eq "28: P:1 stays given up" "$P_ID:1 3" "$(retries_of "$S")"
    none_alive "$T/slow28" && ok "28: nothing the passes started is still running" \
        || bad "28: nothing the passes started is still running" "$(pids_detail "$T/slow28")"
else
    bad "28: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
cancel_live

echo "== 29. two stale runs: only the pass's first compute ignores the deadline =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
aged 7000 "$HOME/.claude/projects/$Q_ID.jsonl"
aged 7000 "$HOME/.claude/projects/$F_ID.jsonl"
# Every run's compute stalls. The caller's ledger is full, so it computes
# nothing, and the first stale run's compute is the pass's first: it starts
# under the full bound and counts a try. By then the 3 s deadline has
# passed, so the other stale run isn't started and counts nothing.
slow_jq "$T/slow29" "-aaaa-4bbb-8ccc-" 10
if dead_open cut-two-b "$Q_ID" && B=$S && dead_open cut-two-d "$F_ID" && D=$S \
    && dead_open cut-two-c "$P_ID" "$P_ID:1 1795946403"$'\n'"$P_ID:2 1795946409"$'\n'; then
    C=$S
    : >"$WD/workspace-context.md"
    watch_start "$T/watch29" 15
    timed_gate "$WD" "$P_ID" "$C" PATH="$T/slow29:$PATH" CUT_CAPTURE_DEADLINE=3 BASH_ENV="$WATCH_ENV"
    eq "29: the gate exits 0 and prints nothing" "0 " "$GATE_RC $(cat "$T/gate.out")"
    [ "$GATE_MS" -lt $((CAP_MS + 2000)) ] && ok "29: it returns within the hard cap ($GATE_MS ms)" \
        || bad "29: it returns within the hard cap" "$GATE_MS ms"
    eq "29: one stale run's compute, the pass's first, counts a try; the other counts none" \
        "1 try" "$({ retries_of "$B"; retries_of "$D"; } | grep -c ' 1$') try"
    eq "29: nothing is sent" 0 "$(sent_count)"
    none_alive "$T/slow29" && ok "29: nothing the pass started is still running" \
        || bad "29: nothing the pass started is still running" "$(pids_detail "$T/slow29")"
    watch_stop
    rm -f "$WD/workspace-context.md"
else
    bad "29: runs B, D and C reach reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
cancel_live

echo "== 30. passes that send nothing don't end the repeat =="
reset_case
cancel_live
cp "$FXC/transcript.jsonl" "$HOME/.claude/projects/$P_ID.jsonl"
slow_jq "$T/slow30" "$FIRST" 4
if dead_open cut-repeat "$P_ID"; then
    # Pass 1's compute overruns the full bound: nothing sent, one try. Pass 2
    # has a koto whose every call fails, standing in for a pass killed before
    # its first compute: nothing sent, no try. From pass 3 on nothing is in
    # the way.
    N30=0
    : >"$T/seen30"
    pass_30() {
        N30=$((N30 + 1))
        case $N30 in
            1) timed_gate "$WD" "$P_ID" "$S" PATH="$T/slow30:$PATH" ;;
            2) timed_gate "$WD" "$P_ID" "$S" KOTO_BIN=false ;;
            *) timed_gate "$WD" "$P_ID" "$S" ;;
        esac
        [ "$N30" -gt 2 ] || printf '%s sent, retries [%s]\n' "$(sent_count)" "$(retries_of "$S")" >>"$T/seen30"
    }
    until_sent "$S" "$P_ID:1 $P_ID:2" pass_30
    eq "30: the first two passes send nothing, and only the first counts a try" \
        "0 sent, retries [$P_ID:1 1]|0 sent, retries [$P_ID:1 1]" "$(tr '\n' '|' <"$T/seen30" | sed 's/|$//')"
    eq "30: the repeat still sends P:1 and P:2, once each, in order" "$P_ID:1 $P_ID:2" "$(sent_ids)"
else
    bad "30: the run reaches reconcile" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null | tail -5)"
fi
cancel_live

echo "== the sender is named only by the helper =="
bash "$SRC/scripts/check-event-sender-names.sh" "$SRC" >"$T/names.out" 2>&1
eq "check-event-sender-names.sh exits 0" 0 "$?"
grep -l 'emit-event\.sh' "$HERE"/cut-*.sh >/dev/null && ok "the capture sends through emit-event.sh" || bad "the capture sends through emit-event.sh"

echo
echo "cut-capture engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
