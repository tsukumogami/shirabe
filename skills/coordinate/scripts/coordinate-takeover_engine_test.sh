#!/usr/bin/env bash
# coordinate-takeover_engine_test.sh -- a second coordinator session takes a
# live run over with coordinate-open.sh, against real koto (0.28.0 or later,
# with `koto init --supersede`) and the shipped coordinate.md.
#
# Proves, on a run A opened by one Claude session (CLAUDE_CODE_SESSION_ID set
# by the suite, a synthetic value per session) and holding one dispatched and
# one parked holding (a ready pull request whose checks passed, waiting on a merge),
# record entries, two open legs (one taken), taken_legs and leg_children:
#   1. the opener run by another Claude session from another directory prints
#      outcome=continued, predecessor=A, session=B and, A's last koto event
#      being seconds old and no Claude job for A seen, predecessor_stopped=yes;
#      its stderr carries the takeover's guidance block once, its line telling
#      the agent to start `wait-watch.sh --session B`
#      before the first tick with B's name filled in, every guide line before
#      the last `coordinate-open:` line, and its stdout only key=value lines;
#   2. no session is cancelled, `koto session hierarchy B` shows B continuing
#      A, and every key A held under legs/, taken_legs, leg_children and
#      record/ (but record/meta and record/run, which the takeover rewrites)
#      is in B with the same value;
#   3. `koto next A` and a state-stored-set.sh write against A both exit
#      non-zero naming B, and the hub's directive tells A's agent to stop and
#      not re-arm its watch;
#   4. B's first `koto next` exits 0 with no rebind in its log, its first
#      reconcile reports both holdings with the classification A's gave them,
#      its third line the record line naming B, its address and the carried
#      role, the same line coordinate-report.sh --record-line prints, and
#      taken_legs and leg_children are as A left them;
#   5. B's record has the coordinator row naming B's session, no told row,
#      record/meta naming B's Claude session as driver and B's own template
#      compat and fingerprint in place of the pair A's held, and exactly one
#      takeover entry naming A and B;
#   6. the opener run again from B's Claude session prints outcome=resumed
#      and adds no entry, and the next brief dispatch-worker.sh renders from
#      B tells the worker to report to B's session;
#   7. with the liveness probe's clock 11 minutes on and no Claude job for
#      the predecessor, the same takeover prints predecessor_stopped=no;
#   8. with a stand-in koto refusing the run's driver read, its coordinator
#      row read, or the takeover's koto status of it (session_unlocated), the
#      start prints failed=takeover_read, exits 1 with koto's reason in its
#      message, and opens, cancels and writes nothing; with the stand-in
#      refusing the fence as koto's cloud backend does (cloud_unsupported),
#      the start prints outcome=refused reason=cloud_unsupported, exit 2, and
#      writes nothing, its stderr carrying the refused takeover's guidance
#      block before the refusal's own line; and a run with no driver and no coordinator row is
#      still resumed;
#   9. with a run's record holding a Standing row of a kind this plugin
#      doesn't know (as a newer plugin's row looks to it), the start prints
#      failed=takeover_read, exits 1 naming the run and the schema's
#      standing.kind reason, opens no session and adds nothing to the run's
#      log, so koto next on it still exits 0 and state-stored-set.sh --list
#      on it still exits 65;
#  10. the run's role (docs/designs/DESIGN-coordinator-named-roles.md,
#      Decision 1): a takeover naming the other role is refused role-mismatch
#      in both directions, and a failed role read is failed=role_read, each
#      leaving the record, the run's state and the session list as they were;
#      a dispatcher change naming a session the record doesn't report to, the
#      run's own session or its predecessor, and a person change naming the
#      caller's own address, are refused with messages naming the reports-to
#      row; an accepted dispatcher change and person change are written by
#      finish_takeover beside the coordinator row, with set_by, set and the
#      entry; a role-less run is asked before takeover_check and, given
#      --role, gets its row from finish_takeover; a successor's brief
#      (--dispatched-by naming the predecessor) takes a run recorded director
#      over, its row reading director, and naming manager is refused
#      role-mismatch; a resume whose --dispatched-by names the resumed run
#      still exits 64;
#  11. a coordinator's brief end to end (Decision 2): a predecessor recorded
#      director renders its successor's brief with dispatch-worker.sh, whose
#      opener line, run as written from a fresh args file, takes it over with
#      the successor's role row reading director; a director's role_change
#      re-brief of its lane, fed to the lane's opener (its reports-to row
#      written from its brief), is accepted and written, a plain re-brief
#      carries no --role and resumes the lane as director, and the lane
#      dispatched again renders --role manager, which the lane refuses.
#  12. koto's exit 3 on the fence, read by its code: with a stand-in koto
#      whose init --supersede refuses fence_unavailable before any fence, the
#      start prints outcome=refused reason=predecessor-unstoppable with koto's
#      message, opening and writing nothing; with one that fences and then
#      fails the carry (persistence_error, exit 3), it prints
#      failed=takeover_unfinished, exit 1, with koto's message, the fence's
#      successor and no word of the old run still driving; the same start run
#      again from the fencing session, its koto init failing again after the
#      fence, does the same; and run again with the real koto, it prints
#      outcome=continued naming the fenced successor, with one takeover entry.
#  14. the questions a takeover carries: with the run reporting to a director
#      session (its route) and a worker it dispatched holding a question
#      passed up to it, the takeover prints questions_carried=1 and no
#      questions_left; koto's history shows the worker's question open,
#      raised once by the worker at its original time, with one `carried`
#      entry naming the replacement, and waiting on the new run; shirabe
#      question pending at the director lists it once, waiting on the new
#      run, raised by the worker; the predecessor's own question to the owner
#      keeps its holder; and the opener run again resumes, carrying nothing.
#      Left out, with a line saying so, without a shirabe that has the
#      question commands.
#  15. a worker's question to the anchor that held the run: with the run
#      held by a lane's anchor under a top anchor, a worker under that anchor
#      asking it a question, and the takeover opened under a new anchor the
#      top dispatched, the takeover prints questions_carried=1 and no
#      questions_left, the question waits on the new run with one `carried`
#      entry from the old anchor, and the opener run again resumes, carrying
#      nothing. Left out on a koto whose read doesn't follow a lane to its
#      successor.
#  16. a takeover naming a dispatcher koto doesn't hold is refused, exit 64,
#      with nothing on stdout: no run is opened, and A's log and every key it
#      holds are as they were. It runs before case 1, on the run that case
#      takes over.
# And the run chain a takeover carries: B holds A's telemetry/cuts-sent byte
# for byte, record/meta.sessions [A's, B's] with B's once, and the lineage A
# lacked filled with A's header session_id; a resume, and a start with no
# caller id, change neither; a predecessor with no telemetry/ key gives a
# successor with none (7); the fenced successor's list ends with the caller
# once (12); and a lineage the predecessor holds is kept (13).
#
# Every koto call runs under koto-test-guard.sh: a scratch HOME, every
# KOTO_SESSION_* name, KOTO_SESSIONS_BASE and KOTO_HOME unset, and the store
# asserted under the scratch directory. The Claude job directory is a fixture
# (DC_CLAUDE_HOME). Needs koto, jq and git; skips itself (exit 87) without one, which
# run-tests.sh --engine turns into a failure. On a koto without --supersede it
# runs case 0 alone: the opener refuses the takeover and writes nothing.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
# A koto without the fence (older than 0.28.0, the entry floor among them)
# can't take a run over: there the suite proves the opener refuses the
# takeover and writes nothing, and leaves every other case out.
. "$HERE/testdata/takeover-flags.sh"
case "$(koto session dir probe)" in "$T"/*|"$KOTO_TEST_GUARD_DIR"/*) ;; *) echo "FAIL: the koto store is outside the scratch directory"; exit 1 ;; esac

# Synthetic Claude session ids, built here so no id-shaped literal ships.
A_ID=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 1)
B_ID=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
export DC_CLAUDE_HOME="$T/claude"
mkdir -p "$DC_CLAUDE_HOME/jobs/job-b"
jq -n --arg s "$B_ID" '{sessionId: $s, name: "coord-b", state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-b/state.json"
# B works from a directory of its own, shaped like work/.
mkdir -p "$T/work2/.niwa" "$T/work2/.claude"
(cd "$T/work2" && git init -q && git remote add origin https://github.com/acme/widgets.git)
cp "$T/work/.niwa/instance.json" "$T/work2/.niwa/"; cp "$T/work/.claude/settings.json" "$T/work2/.claude/"

opener() { # opener <name> <workdir>: coordinate-open.sh as the agent runs it, as a manager (the role every run here records); OUT its stdout, ORC its exit
    printf '["docs/roadmaps/ROADMAP-%s.md","--role","manager"]' "$1" > "$T/args.json"
    OUT=$(cd "$2" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err"); ORC=$?
}
line() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }
# guided <label> <text>: the opener's last run printed its guidance block (the
# `coordinate-open guide: ` lines of $T/open.err) with <text> on exactly one
# line, every guide line before the last `coordinate-open: ` line when there
# is one, and nothing on stdout ($OUT) but key=value lines.
guided() {
    local n g m odd
    n=$(grep '^coordinate-open guide: ' "$T/open.err" | grep -cF -- "$2")
    g=$(grep -n '^coordinate-open guide: ' "$T/open.err" | tail -1 | cut -d: -f1)
    m=$(grep -n '^coordinate-open: ' "$T/open.err" | tail -1 | cut -d: -f1)
    if [ "$n" = 1 ] && [ -n "$g" ] && { [ -z "$m" ] || [ "$g" -lt "$m" ]; }; then ok "$1"
    else bad "$1" "$(cat "$T/open.err")"; fi
    odd=$(printf '%s\n' "$OUT" | grep -v '^$' | grep -vE '^[a-z][a-z_-]*=')
    eq "$1, stdout holding only key=value lines" "" "$odd"
}
keyset() { # keyset <session> <workdir>: every carried key and its value's digest
    local p k
    for p in record/ legs/ taken_legs leg_children; do
        (cd "$2" && koto context list "$1" --prefix "$p") | jq -r '.[]'
    done | grep -v '^record/meta$' | grep -v '^record/run$' | grep -v '^koto/' | sort -u | while read -r k; do
        printf '%s %s\n' "$k" "$( (cd "$2" && koto context get "$1" "$k") | $SHA256 | cut -d' ' -f1)"
    done
}
two_holdings() {
    record_json roadmap "$1" | jq -c --argjson a "$(holding feat-1 '{"unit": "Feature 1"}')" --argjson b "$(holding feat-2 '{"unit": "Feature 2"}')" '.holdings = [$a, $b]'
}
# The takeover run's holdings: feat-1 dispatched on #12, feat-2 parked on #13,
# verified at its head and ready.
VH=1111111111111111111111111111111111111111
dispatched_and_parked() {
    record_json roadmap "$1" | jq -c --argjson a "$(holding feat-1 '{"unit": "Feature 1"}')" \
        --argjson b "$(holding feat-2 "$(jq -nc --arg h "$VH" '{unit: "Feature 2", branch: "feat/y", verified_head: $h, pull_request: "[#13](https://github.com/acme/widgets/pull/13)"}')")" \
        '.holdings = [$a, $b]'
}
classes() { # classes <session> <workdir>: each holding's topic and next_code in the run's sealed reconcile report
    (cd "$2" && bash "$PS/reconcile-report-get.sh" --session "$1") | jq -c '[.report.holdings[] | {topic, next_code}] | sort_by(.topic)'
}
put() { printf '%s' "$3" > "$T/v.json"; (cd "$WD" && koto context add "$1" "$2" --from-file "$T/v.json" >/dev/null); }

# ---- A: a run driven by one Claude session -----------------------------------
export CLAUDE_CODE_SESSION_ID=$A_ID
db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: one", body: "", state: "OPEN", isDraft: false, isCrossRepository: false,
        baseRefName: "main", headRefName: "feat/x", headRefOid: "2222222222222222222222222222222222222222", author: "alice", mergeStateStatus: "CLEAN"},
    {repo: "acme/widgets", number: 13, title: "feat: two", body: "", state: "OPEN", isDraft: false, isCrossRepository: false,
        baseRefName: "main", headRefName: "feat/y", headRefOid: $h, author: "alice", mergeStateStatus: "CLEAN"}]' --arg h "$VH"
three_features takeover; seed_record takeover "$(dispatched_and_parked takeover)"
if open_run takeover && [ "$(at)" = reconcile ] && A_CLASS=$(classes "$S" "$WD") && REACHED=$(at --with-data '{"reconciled":"reported"}') && [ -n "$REACHED" ]; then
    A=$S
    ok "A: the run opens and reconciles ($REACHED)"
    eq "A: its reconcile classifies two holdings" 2 "$(printf '%s' "$A_CLASS" | jq length)"
    printf 'a first account line\n' > "$T/e1"; printf 'a second account line\n' > "$T/e2"
    write_as_agent state-entry.sh --text-file "$T/e1" && write_as_agent state-entry.sh --text-file "$T/e2"
    eq "A: two record entries are written" 0 $?
    put "$A" legs/req-a1/work-on '{"worker":"feat-1","request":"req-a1"}'
    put "$A" legs/req-a2/work-on '{"worker":"feat-2","request":"req-a2"}'
    put "$A" taken_legs '["req-a1:work-on"]'
    put "$A" leg_children '{"req-a1:work-on":"feat-1-session"}'
    BEFORE=$(keyset "$A" "$WD")
    NA=$(printf '%s\n' "$BEFORE" | grep -c .)
    [ "$NA" -ge 6 ] && ok "A: holds record, leg, taken_legs and leg_children keys ($NA)" || bad "A: holds record, leg, taken_legs and leg_children keys" "$BEFORE"
else
    bad "A: the run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 0. on a koto without the fence, the takeover is refused -------------------
if [ "$TAKEOVER_FLAGS" = 0 ]; then
    export CLAUDE_CODE_SESSION_ID=$B_ID
    opener takeover "$T/work2"
    eq "0: a koto without init --supersede refuses the takeover" "2 refused" "$ORC $(line outcome)"
    eq "0:   ... opening no run" "" "$(line session)"
    ALOG="$(koto session dir "$A")/koto-$A.state.jsonl"
    eq "0:   ... and cancelling nothing" 0 "$(jq -s '[.[] | select(.type == "workflow_cancelled")] | length' "$ALOG")"
    eq "0:   ... and A's keys are as they were" "$BEFORE" "$(keyset "$A" "$WD")"
fi
needs_takeover "16 and 1-7: a dispatcher koto doesn't hold, B takes the run over, and every case after it" || {
    echo; echo "coordinate-takeover engine: $PASS passed, $FAIL failed (this koto has no init --supersede: only the refusal ran)"
    [ "$FAIL" -eq 0 ]; exit
}

# A's record/meta names a template compat pair no shipped template has, which
# the fence carries to B whole: the takeover writes B's own over it
# (shirabe#1333, case 5).
STALE_FP=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
put "$A" record/meta "$( (cd "$WD" && koto context get "$A" record/meta) | jq -c --arg f "$STALE_FP" '. + {template_compat: 1, template_fingerprint: $f}')"
# The run chain: A's record/meta lists A's Claude session and holds no
# lineage (a run opened before the stored lineage), and A's cut ledger holds
# one cut, so the fence's carry of telemetry/ and the opener's sessions append
# and lineage fill show in B.
meta() { # meta <session> <workdir> [jq args...] <jq>: the run's record/meta through jq, compact, strings raw
    local s=$1 w=$2
    shift 2
    (cd "$w" && koto context get "$s" record/meta 2>/dev/null) | jq -cr "$@"
}
put "$A" record/meta "$( (cd "$WD" && koto context get "$A" record/meta) | jq -c --arg a "$A_ID" '.sessions = [$a] | del(.lineage)')"
A_HDR=$(head -1 "$(koto session dir "$A")/koto-$A.state.jsonl" | jq -r '.session_id // empty')
put "$A" telemetry/cuts-sent "$A_ID:1 1795946700"
(cd "$WD" && koto context get "$A" telemetry/cuts-sent) > "$T/ledger-a" 2>/dev/null

# ---- 16. a dispatcher koto doesn't hold stops the takeover before it starts ------
whole() { # whole <session>: a digest of the run's log and of every key it holds, read from A's directory; `unread` when any read fails or it holds no key
    (
        cd "$WD" && cat "$(koto session dir "$1")/koto-$1.state.jsonl" > "$T/whole" || exit 1
        keys=$(koto context list "$1" | jq -r '.[]') && [ -n "$keys" ] || exit 1
        while read -r k; do
            printf '%s\n' "$k" && koto context get "$1" "$k" < /dev/null || exit 1
        done <<< "$keys" >> "$T/whole"
    ) || { echo unread; return; }
    $SHA256 < "$T/whole" | cut -d' ' -f1
}
export CLAUDE_CODE_SESSION_ID=$B_ID
A_WHOLE=$(whole "$A"); RUNS=$(koto session list | jq -r '.[].id' | sort)
eq "16: A's log and keys can be read, and the run list names A" "read 1" \
    "$([ "$A_WHOLE" = unread ] && echo unread || echo read) $(grep -Fxc -- "$A" <<< "$RUNS")"
printf '["docs/roadmaps/ROADMAP-takeover.md","--role","manager"]' > "$T/args.json"
OUT=$(cd "$T/work2" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" --dispatched-by lead-1a2b3c4d "$T/args.json" 2>"$T/open.err"); ORC=$?
eq "16: a takeover naming a dispatcher koto doesn't hold: exit 64, nothing on stdout" "64 " "$ORC $OUT"
grep -q "koto finds no session named lead-1a2b3c4d on this machine" "$T/open.err" && ok "16:   ... refused for the name" || bad "16:   ... refused for the name" "$(cat "$T/open.err")"
eq "16:   ... A's log and keys as they were" "$A_WHOLE" "$(whole "$A")"
eq "16:   ... no run opened" "$RUNS" "$(koto session list | jq -r '.[].id' | sort)"

# ---- 1. B takes it over --------------------------------------------------------
export CLAUDE_CODE_SESSION_ID=$B_ID
opener takeover "$T/work2"
eq "1: the opener exits 0" 0 "$ORC"
eq "1: outcome=continued" continued "$(line outcome)"
eq "1: predecessor= names A" "$A" "$(line predecessor)"
B=$(line session)
case "$B" in coordinate-roadmap-takeover-2*Z) [ "$B" != "$A" ] && ok "1: session= names a new run" || bad "1: session= names a new run" "$B" ;; *) bad "1: session= names a new run" "$OUT $(cat "$T/open.err")" ;; esac
eq "1: A's last event is seconds old and no job for A is seen: predecessor_stopped=yes" yes "$(line predecessor_stopped)"
eq "1: the role A records, named by the start, is printed" manager "$(line role)"
# The one pre-tick step no template state repeats: the watch on the new run,
# named from session= and started before the first tick.
guided "1: stderr carries the takeover's block once, its watch line naming B" \
    "start one background \`wait-watch.sh --session $B\`"

# ---- 2. nothing cancelled, the relation, the carried keys -------------------------
ALOG="$(koto session dir "$A")/koto-$A.state.jsonl"
eq "2: A is not cancelled" 0 "$(jq -s '[.[] | select(.type == "workflow_cancelled")] | length' "$ALOG")"
grep -q "^cancelled=" <<< "$OUT" && bad "2: the opener cancels nothing" "$OUT" || ok "2: the opener cancels nothing"
grep -qx "continues: $A" <<< "$(cd "$T/work2" && koto session hierarchy "$B")" && ok "2: koto session hierarchy shows B continuing A" \
    || bad "2: koto session hierarchy shows B continuing A" "$( (cd "$T/work2" && koto session hierarchy "$B") 2>&1)"
AFTER=$(keyset "$B" "$T/work2")
# grep, not comm: run-tests.sh's PATH has no comm, and a comparison that
# can't run must fail rather than leave MISSING empty. With B's key set
# empty, grep -v prints every line of A's, so that fails too.
MISSING=$(grep -vxF -f <(printf '%s\n' "$AFTER") <<< "$BEFORE"); rc=$?
if [ -z "$BEFORE" ] || [ $rc -gt 1 ]; then bad "2: every key A held is in B with the same value" "no comparison ran (grep exit $rc, A's keys: ${BEFORE:-none})"
else eq "2: every key A held is in B with the same value" "" "$MISSING"; fi

# ---- 3. A is refused by name ---------------------------------------------------------
NA_OUT=$(cd "$WD" && koto next "$A" --no-cleanup 2>&1); rc=$?
if [ $rc -ne 0 ] && grep -q session_superseded <<< "$NA_OUT" && grep -q "$B" <<< "$NA_OUT"; then ok "3: koto next A is refused session_superseded, naming B"
else bad "3: koto next A is refused session_superseded, naming B" "rc=$rc $NA_OUT"; fi
eq "3:   ... and A's log gains nothing" "$(wc -l < "$ALOG")" "$( (cd "$WD" && koto next "$A" --no-cleanup >/dev/null 2>&1); wc -l < "$ALOG")"
S=$A write_as_agent state-stored-set.sh --run cap 3 --by "the human"; rc=$?
if [ $rc -ne 0 ] && grep -q "$B" "$T/w.err"; then ok "3: a state-stored-set.sh write against A is refused, naming B"
else bad "3: a state-stored-set.sh write against A is refused, naming B" "rc=$rc $(cat "$T/w.err")"; fi
WAIT_TEXT=$(awk '/^## wait$/{on=1; next} /^## /{on=0} on' "$TPL")
grep -q 'session_superseded' <<< "$WAIT_TEXT" && grep -q "don't re-arm the watch" <<< "$WAIT_TEXT" \
    && ok "3: the hub's directive tells a superseded run's agent to stop and not re-arm its watch" \
    || bad "3: the hub's directive tells a superseded run's agent to stop and not re-arm its watch"

# ---- 4. B ticks with no rebind and reconciles both holdings ------------------------------
S=$B WD=$T/work2
FIRST=$(tick); rc=$?
eq "4: B's first koto next exits 0" 0 "$rc"
BLOG="$(koto session dir "$B")/koto-$B.state.jsonl"
eq "4: no rebind in B's log" 0 "$(jq -s '[.[] | select(.type == "variables_rebound")] | length' "$BLOG")"
N=0; ST=$(printf '%s' "$FIRST" | jq -r '.state // empty')
while [ "$ST" != reconcile ] && [ $N -lt 6 ]; do ST=$(at); N=$((N + 1)); done
eq "4: B reaches its first reconcile" reconcile "$ST"
REPORT=$(cd "$WD" && bash "$PS/reconcile-report-get.sh" --session "$B" --md 2>&1)
grep -q feat-1 <<< "$REPORT" && grep -q feat-2 <<< "$REPORT" && ok "4: B's first reconcile reports both holdings" \
    || bad "4: B's first reconcile reports both holdings" "$REPORT"
# The record line (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3):
# the first report's third line, naming B's session, the host, B's address
# and the role the takeover carried.
eq "4:   ... its third line the record line, naming B, its address and the carried role" \
    "Record: session \`$B\` on \`acme/widgets\`, address \`coord-b\`. Role: manager." "$(printf '%s\n' "$REPORT" | sed -n 3p)"
eq "4:   ... the same line coordinate-report.sh --record-line prints for a later report" \
    "$(printf '%s\n' "$REPORT" | sed -n 3p)" "$(cd "$WD" && bash "$PS/coordinate-report.sh" --session "$B" --record-line 2>&1)"
eq "4:   ... with the classification A's reconcile gave them" "${A_CLASS:-A unclassified}" "$(classes "$B" "$WD")"
eq "4: B took neither of A's legs again: taken_legs as A left it" '["req-a1:work-on"]' "$( (cd "$WD" && koto context get "$B" taken_legs) | jq -c .)"
eq "4:   ... and leg_children as A left it" '{"req-a1:work-on":"feat-1-session"}' "$( (cd "$WD" && koto context get "$B" leg_children) | jq -c .)"
eq "4: with nobody told B's address, the handover gate holds B at reconcile" reconcile "$(at --with-data '{"reconciled":"reported"}')"

# ---- 5. B's record -------------------------------------------------------------------------
RUN=$(cd "$WD" && koto context get "$B" record/run)
eq "5: B's coordinator row names B's session" coord-b "$(printf '%s' "$RUN" | jq -r '[.[] | select(.key == "coordinator") | .value][0]')"
eq "5: B's told set is empty" 0 "$(printf '%s' "$RUN" | jq '[.[] | select(.key == "told")] | length')"
eq "5: B's record/meta names B's Claude session as driver" "$B_ID true" "$( (cd "$WD" && koto context get "$B" record/meta) | jq -r '"\(.driver) \(.takeover_done)"')"
SHIP_COMPAT=$(jq -r .compat "$PR/skills/coordinate/koto-templates/coordinate.compat.json")
SHIP_FP=$(bash "$PS/template-fingerprint.sh" "$(koto template compile "$TPL" 2>/dev/null)")
eq "5:   ... and B's own template compat and fingerprint, not the pair A's carried meta held" "$SHIP_COMPAT $SHIP_FP" \
    "$( (cd "$WD" && koto context get "$B" record/meta) | jq -r '"\(.template_compat) \(.template_fingerprint)"')"
ENTRIES=$(cd "$WD" && bash "$PS/state-entry.sh" --session "$B" --list 2>/dev/null)
TK=$(printf '%s' "$ENTRIES" | jq -c '[.[] | select(.kind == "takeover")]')
eq "5: exactly one takeover entry" 1 "$(printf '%s' "$TK" | jq length)"
TKT=$(jq -r '.[0].text' <<< "$TK")
grep -q "$A" <<< "$TKT" && grep -q "$B" <<< "$TKT" \
    && ok "5:   ... naming A and B" || bad "5:   ... naming A and B" "$TK"
# The run chain the takeover carries: A's cut ledger byte for byte, A's
# session list with B's Claude session after it, once, and the lineage A held
# none of filled with A's header session_id, the chain start.
(cd "$WD" && koto context get "$B" telemetry/cuts-sent) > "$T/ledger-b" 2>/dev/null
[ -s "$T/ledger-a" ] && cmp -s "$T/ledger-a" "$T/ledger-b" && ok "5: B holds A's telemetry/cuts-sent byte for byte" \
    || bad "5: B holds A's telemetry/cuts-sent byte for byte" "A: [$(cat "$T/ledger-a")] B: [$(cat "$T/ledger-b")]"
eq "5: B's record/meta.sessions is A's list with B's Claude session after it, once" "[\"$A_ID\",\"$B_ID\"]" "$(meta "$B" "$WD" '.sessions')"
[ -n "$A_HDR" ] && ok "5: A's log header carries a session_id" || bad "5: A's log header carries a session_id" "none"
eq "5: B's record/meta.lineage, which A's meta lacked, is A's header session_id" "${A_HDR:-A has none}" "$(meta "$B" "$WD" '.lineage // "none"')"

# ---- 6. a re-run from B resumes ---------------------------------------------------------------
NE=$(printf '%s' "$ENTRIES" | jq length)
opener takeover "$T/work2"
eq "6: the opener again from B's session resumes B" "0 resumed $B" "$ORC $(line outcome) $(line session)"
eq "6:   ... adding no entry" "$NE" "$( (cd "$WD" && bash "$PS/state-entry.sh" --session "$B" --list 2>/dev/null) | jq length)"
eq "6:   ... and leaving record/meta.sessions as it was" "[\"$A_ID\",\"$B_ID\"]" "$(meta "$B" "$WD" '.sessions')"
eq "6:   ... and record/meta.lineage as it was" "${A_HDR:-A has none}" "$(meta "$B" "$WD" '.lineage // "none"')"

# ---- 6. the next brief B renders names B's session as reports_to -------------------------------
# niwa, for the dispatch: `list --json` names the sessions launched so far,
# `dispatch --name <topic>` launches one.
mkdir -p "$T/niwa-bin"
printf '[]\n' > "$T/niwa-sessions.json"
cat > "$T/niwa-bin/niwa" <<EOF
#!/usr/bin/env bash
case "\$1 \${2-}" in
    "list --json") cat "$T/niwa-sessions.json" ;;
    "dispatch --help") : ;;
    dispatch*) shift; t=; while [ \$# -gt 0 ]; do [ "\$1" = --name ] && t=\$2; shift; done
        n="\$(printf '%s' "\$t" | tr '-' '_')-1a2b3c4d"
        jq -c --arg n "\$n" '. + [{name: "w", path: "/w", session_name: \$n}]' "$T/niwa-sessions.json" > "$T/niwa-s.tmp" && mv "$T/niwa-s.tmp" "$T/niwa-sessions.json"
        printf 'Dispatched\n  session name: %s\nDispatched session %s\n' "\$n" "\$CLAUDE_CODE_SESSION_ID" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$T/niwa-bin/niwa"
# B's agent tells both live workers its address, as the handover gate asks.
write_as_agent state-stored-set.sh --told feat-1 --by coord-b && write_as_agent state-stored-set.sh --told feat-2 --by coord-b
eq "6: B records both workers told" 0 $?
eq "6: B is at pick after its reconcile" pick "$(at --with-data '{"reconciled":"reported"}')"
eq "6: B's pick dispatches Feature 3" dispatch "$(at --with-data '{"choice":"dispatch","unit":"feat-3"}')"
brief feat-3 "Feature 3" deliver feat-3 executing > "$T/brief.json"
(cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/brief.json" >/dev/null)
: > "$WD/.niwa/workspace.toml"
(cd "$WD" && NIWA="$T/niwa-bin/niwa" bash "$PS/dispatch-worker.sh" --session "$S" >"$T/dw.out" 2>"$T/dw.err"); DW_RC=$?
rm -f "$WD/.niwa/workspace.toml"
eq "6: dispatch-worker.sh launches the worker from B" 0 "$DW_RC"
BRIEF=$(cat "$WD/.niwa/dispatch-briefs/feat-3.md" 2>/dev/null)
case "$BRIEF" in *'addressed to `coord-b`, the address its record names'*) ok "6: the brief B renders carries B's session as reports_to" ;;
    *) bad "6: the brief B renders carries B's session as reports_to" "$(printf '%s' "$BRIEF" | grep -i 'report to the coordinator') $(cat "$T/dw.err")" ;; esac

# A start by a caller with no CLAUDE_CODE_SESSION_ID appends nothing, whether
# it resumes B or takes it over (nothing after this case uses B).
unset CLAUDE_CODE_SESSION_ID
opener takeover "$T/work2"
export CLAUDE_CODE_SESSION_ID=$B_ID
NC=$(line session)
[ -n "$NC" ] || NC=$B
eq "6: a start with no caller id appends nothing to record/meta.sessions" "[\"$A_ID\",\"$B_ID\"]" "$(meta "$NC" "$T/work2" '.sessions')"

# ---- 7. a predecessor quiet for 11 minutes, with no job seen ---------------------------------------
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
mkdir -p "$T/pcopy" && cp -R "$REPO_ROOT/skills" "$REPO_ROOT/scripts" "$T/pcopy/"
if PR=$T/pcopy PS=$T/pcopy/skills/coordinate/scripts to_reconciled quiet "$(two_holdings quiet)"; then
    A2=$S
    export CLAUDE_CODE_SESSION_ID=$B_ID
    # B runs the opener from this plugin and A2 from a copy of it, so the
    # candidate asks for a rebind; the takeover comes first and A2 is never
    # written.
    DC_NOW=$(( $(date +%s) + 660 )) opener quiet "$T/work2"
    eq "7: the takeover of a run quiet for 11 minutes" "0 continued $A2 no" "$ORC $(line outcome) $(line predecessor) $(line predecessor_stopped)"
    eq "7: from another plugin root, A2 is taken over without a rebind" 0 \
        "$(jq -s '[.[] | select(.type == "variables_rebound")] | length' "$(koto session dir "$A2")/koto-$A2.state.jsonl")"
    eq "7:   ... and B2 runs from this plugin's root" "$PR" "$( (cd "$T/work2" && bash "$PS/coord-log.sh" vars --session "$(line session)") | jq -r .PLUGIN_ROOT)"
    # A2 holds no telemetry/ key, so B2 holds none, and the takeover succeeds as before.
    eq "7: a predecessor with no telemetry/ key gives a successor with none" 0 \
        "$( (cd "$T/work2" && koto context list "$(line session)" --prefix telemetry/ 2>/dev/null) | jq 'length')"
else
    bad "7: the second run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 8. a refused read of the run stops the start, writing nothing ---------------------------
# A stand-in in front of the real koto refuses reads of one run, RS_RUN, as
# koto refuses a run it can't locate (session_unlocated), from the read RS_ARM
# names on: meta every read from its record/meta's (the driver), row every
# read from its second record/run get on (the coordinator row; the first is
# the opener's role read), status its koto status once record/run has been
# read (the takeover's state read; the resume candidate's own status read
# comes before it). With RS_FENCE set it refuses
# the fence, koto init --supersede, as koto's cloud backend does: a flat
# cloud_unsupported body, exit 2. Each start runs from B's session and
# directory against a run A drives.
REAL_KOTO=$(command -v koto)
mkdir -p "$T/rshim"
cat > "$T/rshim/koto" <<EOF
#!/bin/sh
if [ -n "\${RS_FENCE:-}" ] && [ "\$1" = init ]; then
    case " \$* " in *" --supersede "*)
        printf '{"code":"cloud_unsupported","command":"init","error":"--supersede: the cloud backend fence is not supported in this release; nothing was written"}\n'
        exit 2 ;;
    esac
fi
if [ "\$1 \$2 \$3" = "context get \$RS_RUN" ]; then
    case "\$RS_ARM:\$4" in
        meta:record/meta|status:record/run) : > "$T/rs-armed" ;;
        row:record/run) if [ -e "$T/rs-row-seen" ]; then : > "$T/rs-armed"; else : > "$T/rs-row-seen"; fi ;;
    esac
fi
if [ -e "$T/rs-armed" ]; then
    v=
    case "\$1 \$2" in "context get"|"context list"|"context exists") [ "\$3" = "\$RS_RUN" ] && [ "\$RS_ARM" != status ] && v=1 ;; esac
    [ "\$1 \$2" = "status \$RS_RUN" ] && v=1
    if [ -n "\$v" ]; then
        printf '{"code":"session_unlocated","command":"%s","error":"session_unlocated: session %s has no copy on this host and the bucket holds none under the prefix 0123456789abcdef, so nothing was read","locations":["0123456789abcdef"],"reason":"no_local_copy","session":"%s"}\n' "\$1" "\$RS_RUN" "\$RS_RUN"
        exit 2
    fi
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/rshim/koto"
sessions() { koto session list 2>/dev/null | jq -r '.[].id' | sort | tr '\n' ' '; }
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if to_reconciled unread "$(two_holdings unread)"; then
    A3=$S
    A3LOG="$(koto session dir "$A3")/koto-$A3.state.jsonl"
    A3KEYS=$(keyset "$A3" "$WD")
    export CLAUDE_CODE_SESSION_ID=$B_ID
    for arm in meta row status; do
        BEFORE_S=$(sessions); BEFORE_L=$(wc -l < "$A3LOG")
        rm -f "$T/rs-armed" "$T/rs-row-seen"
        RS_RUN=$A3 RS_ARM=$arm PATH="$T/rshim:$PATH" opener unread "$T/work2"
        eq "8 $arm: a refused read stops the start: failed=takeover_read, exit 1" "1 takeover_read" "$ORC $(line failed)"
        eq "8 $arm:   ... neither resumed nor taken over: no outcome=, no session=" "" "$(line outcome)$(line session)"
        case $arm in status) what="$A3's state couldn't be read" ;; meta) what="$A3's coord/successor_id couldn't be read" ;; *) what="$A3's driver" ;; esac
        grep -qF "$what" "$T/open.err" && grep -q 'no copy on this host' "$T/open.err" && grep -q 0123456789abcdef "$T/open.err" \
            && ok "8 $arm:   ... the message names the read and carries koto's reason and location" \
            || bad "8 $arm:   ... the message names the read and carries koto's reason and location" "$(cat "$T/open.err")"
        eq "8 $arm:   ... opening no run" "$BEFORE_S" "$(sessions)"
        eq "8 $arm:   ... and writing nothing to the run, cancelling nothing" "$BEFORE_L" "$(wc -l < "$A3LOG")"
    done
    eq "8: the run's keys are as they were" "$A3KEYS" "$(keyset "$A3" "$WD")"
    # The fence refused as on koto's cloud backend: koto's own code is the
    # reason, and nothing is written.
    BEFORE_S=$(sessions); BEFORE_L=$(wc -l < "$A3LOG")
    rm -f "$T/rs-armed"
    RS_FENCE=1 PATH="$T/rshim:$PATH" opener unread "$T/work2"
    eq "8 fence: a cloud_unsupported fence refuses with koto's code" "2 refused cloud_unsupported" "$ORC $(line outcome) $(line reason)"
    guided "8 fence:   ... stderr carrying the refused takeover's block before the refusal's line" \
        "A refused takeover wrote nothing, and the old run still drives."
    eq "8 fence:   ... opening no run" "$BEFORE_S" "$(sessions)"
    eq "8 fence:   ... and writing nothing to the run" "$BEFORE_L" "$(wc -l < "$A3LOG")"
    # A run whose record/meta names no driver and whose record has no
    # coordinator row is no other session's: it is resumed, as before.
    put "$A3" record/run '[]'
    opener unread "$T/work2"
    eq "8: a run with no driver and no coordinator row is resumed" "0 resumed $A3" "$ORC $(line outcome) $(line session)"
else
    bad "8: the third run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 9. a record the schema refuses stops the takeover before the fence -------
# A's record holds a Standing row of a kind this plugin doesn't know
# (`later-kind`, as a newer plugin's row looks to it), so the schema refuses
# the record. B's start stops at failed=takeover_read before koto init
# --supersede, and A keeps driving its run.
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if to_reconciled newer "$(two_holdings newer)"; then
    A4=$S
    A4LOG="$(koto session dir "$A4")/koto-$A4.state.jsonl"
    put "$A4" record/standing '[{"standing":"s1","kind":"later-kind","on":"","until":"","what":"a row from a later plugin","owner":"the human","relayed_by":"","set":"2026-09-26T09:00Z"}]'
    BEFORE_S=$(sessions); BEFORE_L=$(wc -l < "$A4LOG")
    export CLAUDE_CODE_SESSION_ID=$B_ID
    opener newer "$T/work2"
    eq "9: a takeover of a record the schema refuses stops: failed=takeover_read, exit 1" "1 takeover_read" "$ORC $(line failed)"
    eq "9:   ... neither resumed nor taken over: no outcome=, no session=" "" "$(line outcome)$(line session)"
    if grep -qF "the schema refused $A4's record" "$T/open.err" && grep -q 'standing\.kind: not one of' "$T/open.err" \
        && ! grep -qF "couldn't be read" "$T/open.err"; then
        ok "9:   ... the message names A's run, says the schema refused its record and carries the schema's reason"
    else
        bad "9:   ... the message names A's run, says the schema refused its record and carries the schema's reason" "$(cat "$T/open.err")"
    fi
    eq "9:   ... opening no session" "$BEFORE_S" "$(sessions)"
    eq "9:   ... adding no line to A's log" "$BEFORE_L" "$(wc -l < "$A4LOG")"
    eq "9:   ... which holds no session_superseded event" 0 "$(grep -c session_superseded "$A4LOG")"
    export CLAUDE_CODE_SESSION_ID=$A_ID
    NX=$(cd "$WD" && koto next "$A4" --no-cleanup 2>&1); rc=$?
    if [ $rc -eq 0 ] && ! grep -q superseded <<< "$NX"; then ok "9: koto next on A, from A's directory, exits 0 naming no successor"
    else bad "9: koto next on A, from A's directory, exits 0 naming no successor" "rc=$rc $NX"; fi
    LIST_OUT=$(cd "$WD" && bash "$PS/state-stored-set.sh" --session "$A4" --list 2>/dev/null); rc=$?
    eq "9: state-stored-set.sh --list on A still exits 65, so the record wasn't rewritten" "65 " "$rc $LIST_OUT"
else
    bad "9: the fourth run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 10. the run's role on a takeover -------------------------------------------
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 1; PRD R5. Each run
# here is opened by A's Claude session as a manager, its record seeded with the
# Run rows given (coordinator coord-test, so another session's run), and its
# find's store recorded, so B's start takes it over. A shim in front of the
# real koto fails every read of one run's record/run (RR_RUN).
cat > "$T/rrshim" <<EOF
#!/bin/sh
if [ -n "\$RR_RUN" ] && [ "\$3" = "\$RR_RUN" ]; then
    case "\$1 \$2 \$*" in "context list "*record/run*|"context get "*record/run*) echo "koto: the read of record/run failed" >&2; exit 1 ;; esac
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/rrshim"
C_ID=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
mkdir -p "$DC_CLAUDE_HOME/jobs/job-c"
jq -n --arg s "$C_ID" '{sessionId: $s, name: "coord-c", state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-c/state.json"
WD=$T/work
rrow() { koto context get "$1" record/run | jq -r '[.[] | select(.key == "role")] | if length == 0 then "none" else (.[0] | "\(.value)|\(.set_by)") end'; }
rentry() { (cd "$WD" && bash "$PS/state-entry.sh" --session "$1" --list 2>/dev/null) | jq -r '[.[] | select(.text | startswith("Run role"))] | last | .text // empty'; }
trow() { jq -nc --arg k "$1" --arg v "$2" '{key: $k, value: $v, set_by: "the human", set: "2026-09-26T08:00Z"}'; }
# role_run <scope> <run-rows-json>: the run, ticked once so its find seals
# the record found; sets R.
role_run() {
    export CLAUDE_CODE_SESSION_ID=$A_ID
    seed_roadmap "$1"
    RAW_RECORD=1 seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson r "$2" '.run = $r')"
    open_run "$1" || { bad "10: $1's run opens" "$(cat "$T/open.err")"; return 1; }
    at > /dev/null
    (cd "$WD" && bash "$PS/coord-log.sh" run-facts --session "$S") > /dev/null 2>&1 \
        || { bad "10: $1's find seals its record found" "$(cat "$T/tick.err")"; return 1; }
    R=$S
}
# topen <scope> <session id> <args-after-the-roadmap json> [opener flags]: the
# opener from work2 as that Claude session; OUT, ORC.
topen() {
    jq -nc --arg r "docs/roadmaps/ROADMAP-$1.md" --argjson a "$3" '[$r] + $a' > "$T/args.json"
    local id=$2; shift 3
    OUT=$(cd "$T/work2" && CLAUDE_CODE_SESSION_ID=$id bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$@" "$T/args.json" 2>"$T/open.err"); ORC=$?
}
tmsg() { grep '^coordinate-open: ' "$T/open.err" | tail -1; }
# tsnap <run>: its record keys and values, its log's length, and the session list.
tsnap() {
    local k
    { for k in $(koto context list "$1" --prefix record/ | jq -r '.[]'); do printf '%s %s\n' "$k" "$(koto context get "$1" "$k" | jq -cS .)"; done
      wc -l < "$(koto session dir "$1")/koto-$1.state.jsonl" | tr -d ' '; sessions; } | $SHA256
}
ADDR=coordinate-roadmap-director-plan-20260926T080000Z
RT="Lane lead at $ADDR"
if role_run tk-m "[$(trow role manager),$(trow reports-to "$RT"),$(trow coordinator coord-test)]"; then
    TM=$R; TMSNAP=$(tsnap "$TM")
    topen tk-m "$B_ID" '["--role","director"]'
    eq "10: a takeover naming director for a run recorded manager is refused role-mismatch, exit 2" "2 refused role-mismatch" "$ORC $(line outcome) $(line reason)"
    eq "10:   ... the whole message" "coordinate-open: $TM is recorded as manager; this start names director. A continuation keeps its role unless an intervention from above changes it; nothing was written and $TM goes on as it was. Start again naming manager, or no role, or start director as a new lineage." "$(tmsg)"
    eq "10:   ... the record, the run's state and the session list as they were" "$TMSNAP" "$(tsnap "$TM")"
    RR_RUN=$TM KOTO_BIN="$T/rrshim" topen tk-m "$B_ID" '["--role","manager"]'
    eq "10: a takeover whose role read fails is failed=role_read, exit 1" "1 role_read" "$ORC $(line failed)"
    eq "10:   ... nothing written" "$TMSNAP" "$(tsnap "$TM")"
    topen tk-m "$B_ID" '["--role","director","--role-change-by","lane-other","--role-change-source","dispatcher"]'
    eq "10: a dispatcher change naming a session the record doesn't report to is refused" "2 role-change-refused" "$ORC $(line reason)"
    eq "10:   ... naming the reports-to row" "coordinate-open: $TM reports to $RT; a role change from a dispatcher has to name the address in that row, and lane-other isn't it. This start names director; nothing was written and $TM goes on as manager." "$(tmsg)"
    topen tk-m "$B_ID" "[\"--role\",\"director\",\"--role-change-by\",\"$TM\",\"--role-change-source\",\"dispatcher\"]"
    eq "10: a dispatcher change naming the run's own session is refused" "2 role-change-refused" "$ORC $(line reason)"
    eq "10:   ... as role_change_self, naming the row" "coordinate-open: $TM reports to $RT, and $TM is $TM itself or the run it continues: a run can't change its own role. This start names director; nothing was written and $TM goes on as manager." "$(tmsg)"
    topen tk-m "$B_ID" '["--role","director","--role-change-by","coord-b","--role-change-source","person"]'
    eq "10: a person change naming the caller's own address (the takeover's new coordinator) is refused" "2 role-change-refused" "$ORC $(line reason)"
    case "$(tmsg)" in "coordinate-open: $TM reports to $RT, and coord-b is $TM itself"*) ok "10:   ... as role_change_self" ;; *) bad "10:   ... as role_change_self" "$(tmsg)" ;; esac
    eq "10:   ... and every refusal left the record, the run's state and the session list as they were" "$TMSNAP" "$(tsnap "$TM")"
    T0=$(date -u +%Y-%m-%dT%H:%MZ)
    topen tk-m "$B_ID" "[\"--role\",\"director\",\"--role-change-by\",\"$ADDR\",\"--role-change-source\",\"dispatcher\"]"
    T1=$(date -u +%Y-%m-%dT%H:%MZ)
    TMB=$(line session)
    eq "10: an accepted dispatcher change takes the run over" "0 continued director manager" "$ORC $(line outcome) $(line role) $(line role_changed_from)"
    eq "10:   ... finish_takeover writing the row beside the coordinator row" "director|$ADDR coord-b" \
        "$(rrow "$TMB") $(koto context get "$TMB" record/run | jq -r '.[] | select(.key == "coordinator") | .value')"
    SETT=$(koto context get "$TMB" record/run | jq -r '.[] | select(.key == "role") | .set')
    [[ ! $SETT < $T0 ]] && [[ ! $SETT > $T1 ]] && ok "10:   ... at the write's time" || bad "10:   ... at the write's time" "$T0 <= $SETT <= $T1"
    eq "10:   ... its entry naming the old role, the new one and the source" "Run role changed from manager to director by $ADDR, an intervention from above; source: dispatcher." "$(rentry "$TMB")"
    eq "10:   ... the predecessor left holding manager" "manager|the human" "$(rrow "$TM")"
    # TMB, which continues TM, taken over again by C: TM is its predecessor.
    TMBSNAP=$(tsnap "$TMB")
    topen tk-m "$C_ID" "[\"--role\",\"manager\",\"--role-change-by\",\"$TM\",\"--role-change-source\",\"dispatcher\"]"
    eq "10: a dispatcher change naming the run's predecessor is refused" "2 role-change-refused" "$ORC $(line reason)"
    case "$(tmsg)" in "coordinate-open: $TMB reports to $RT, and $TM is $TMB itself or the run it continues"*) ok "10:   ... as role_change_self, naming the row" ;; *) bad "10:   ... as role_change_self, naming the row" "$(tmsg)" ;; esac
    topen tk-m "$C_ID" '["--role","manager"]'
    eq "10: a takeover naming manager for a run recorded director is refused role-mismatch" "2 refused role-mismatch" "$ORC $(line outcome) $(line reason)"
    eq "10:   ... the record as it was" "$TMBSNAP" "$(tsnap "$TMB")"
    topen tk-m "$C_ID" '["--role","manager","--role-change-by","the human","--role-change-source","person"]'
    TMC=$(line session)
    eq "10: an accepted person change takes it over" "0 continued manager director" "$ORC $(line outcome) $(line role) $(line role_changed_from)"
    eq "10:   ... the row set by the person named" "manager|the human" "$(rrow "$TMC")"
    eq "10:   ... with its entry" "Run role changed from director to manager by the human, an intervention from above; source: person." "$(rentry "$TMC")"
fi
# A role-less run (Role-less continuations, Takeover): asked before
# takeover_check, and given --role the row is written by finish_takeover.
if role_run tk-n "[$(trow reports-to "the human"),$(trow coordinator coord-test)]"; then
    TN=$R; TNSNAP=$(tsnap "$TN")
    topen tk-n "$B_ID" '[]'
    eq "10: a takeover of a role-less run with no --role is asked, exit 10" "10 ask=role" "$ORC $OUT"
    eq "10:   ... before takeover_check: the record, the run's state and the session list as they were" "$TNSNAP" "$(tsnap "$TN")"
    topen tk-n "$B_ID" '["--role","director"]'
    eq "10: given --role director it takes the run over" "0 continued director" "$ORC $(line outcome) $(line role)"
    eq "10:   ... finish_takeover writing the row, set by the start's --role" "director|start --role" "$(rrow "$(line session)")"
fi
# A successor's brief: its opener line passes --dispatched-by naming the
# predecessor, the run the start takes over.
if role_run tk-s "[$(trow role director),$(trow reports-to "the human"),$(trow coordinator coord-test)]"; then
    TS=$R; TSSNAP=$(tsnap "$TS")
    topen tk-s "$B_ID" '["--role","manager"]' --dispatched-by "$TS"
    eq "10: a successor's brief naming manager for a predecessor recorded director is refused role-mismatch" "2 refused role-mismatch" "$ORC $(line outcome) $(line reason)"
    eq "10:   ... the record as it was" "$TSSNAP" "$(tsnap "$TS")"
    topen tk-s "$B_ID" '["--role","director"]' --dispatched-by "$TS"
    TSB=$(line session)
    eq "10: a successor's brief (--dispatched-by naming the predecessor) takes it over" "0 continued $TS director" "$ORC $(line outcome) $(line predecessor) $(line role)"
    eq "10:   ... the successor's Run role row reading director" director "$(koto context get "$TSB" record/run | jq -r '.[] | select(.key == "role") | .value')"
    eq "10:   ... holding no dispatched-by link: its predecessor isn't its route, and it had none" "" "$(koto context list "$TSB" --prefix koto/links/dispatched-by/ | jq -r '.[]')"
    eq "10:   ... joined to the predecessor through chain/parent" "$TS" "$(koto context get "$TSB" chain/parent)"
    eq "10:   ... and coord/predecessor" "$TS" "$(koto context get "$TSB" coord/predecessor)"
    eq "10:   ... so koto's session origin names no dispatcher, and a question passes up to the owner" "" "$(koto session origin "$TSB" 2>/dev/null | jq -r '.origin.dispatcher // empty')"
    topen tk-s "$B_ID" '["--role","director"]' --dispatched-by "$TSB"
    eq "10: a resume whose --dispatched-by names the resumed run still exits 64" 64 "$ORC"
    topen tk-s "$B_ID" '["--role","director"]' --dispatched-by "$TS"
    eq "10: ... and one naming the predecessor, which the start resumes past, is a plain resume" "0 resumed $TSB" "$ORC $(line outcome) $(line session)"
fi
# The route after a succession: a run dispatched by a reviewer outside its
# chain (lane-reviewer, linked as its opener's --dispatched-by links it), taken
# over by a successor's brief and that successor taken over in turn. Each
# successor holds one dispatched-by link, the reviewer, so koto's origin, the
# default addressee of `shirabe question raise` and koto's readdress all
# reach the reviewer, not a predecessor; each is joined to the run before it
# through chain/parent, so koto keeps it while that run's hierarchy is alive.
if role_run tk-r "[$(trow role director),$(trow reports-to "the human"),$(trow coordinator coord-test)]"; then
    TR=$R
    koto session link "$TR" --dispatched-by lane-reviewer > /dev/null 2>&1
    topen tk-r "$B_ID" '["--role","director"]' --dispatched-by "$TR"
    TRB=$(line session)
    eq "10: a successor's brief takes over a reviewer-dispatched run" "0 continued $TR" "$ORC $(line outcome) $(line predecessor)"
    eq "10:   ... the successor's one dispatched-by link is the reviewer" "koto/links/dispatched-by/lane-reviewer" "$(koto context list "$TRB" --prefix koto/links/dispatched-by/ | jq -r '.[]')"
    eq "10:   ... koto's origin names the reviewer" lane-reviewer "$(koto session origin "$TRB" 2>/dev/null | jq -r '.origin.dispatcher // empty')"
    eq "10:   ... joined to the run it took over" "$TR" "$(koto context get "$TRB" chain/parent)"
    topen tk-r "$C_ID" '["--role","director"]' --dispatched-by "$TRB"
    TRC=$(line session)
    eq "10: a takeover of the takeover" "0 continued $TRB" "$ORC $(line outcome) $(line predecessor)"
    eq "10:   ... still holds one dispatched-by link, the reviewer" "koto/links/dispatched-by/lane-reviewer" "$(koto context list "$TRC" --prefix koto/links/dispatched-by/ | jq -r '.[]')"
    eq "10:   ... koto's origin and a raise with no --to address the run's current reviewer, not the predecessor or the owner" lane-reviewer "$(koto session origin "$TRC" 2>/dev/null | jq -r '.origin.dispatcher // empty')"
    eq "10:   ... joined to the run it took over" "$TRB" "$(koto context get "$TRC" chain/parent)"
    (cd "$WD" && koto session hierarchy "$TRC") > "$T/hier" 2>&1
    grep -q "chain/parent names $TRB" "$T/hier" && ok "10:   ... koto's hierarchy keeps it joined through chain/parent" \
        || bad "10:   ... koto's hierarchy keeps it joined through chain/parent" "$(head -c 600 "$T/hier")"
    eq "10:   ... state-read.sh --predecessors names the run it took over" "$TRB" "$(cd "$WD" && bash "$PS/state-read.sh" --predecessors --session "$TRC" 2>/dev/null)"
fi

# ---- 11. a coordinator's brief, rendered and opened end to end ---------------
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 2; PRD R5, R7 and
# R8. A started coordinator's first two steps, as its brief has them: the
# invocation's tokens into a fresh args file, then the opener line exactly as
# the brief renders it.
brief_inv() { sed -n 's/^Run `\/shirabe:coordinate \(.*\)` in acme\/widgets\.$/\1/p' "$1" | jq -Rc 'split(" ")'; }
brief_opener() { sed -n 's/^`\("${CLAUDE_PLUGIN_ROOT}\/skills\/coordinate\/scripts\/coordinate-open\.sh".*\)`$/\1/p' "$1"; }
bopen() { # bopen <brief> <workdir> <claude session id>: OUT, ORC
    local cmd
    cmd=$(brief_opener "$1")
    rm -rf "$T/bargs" && mkdir -p "$T/bargs"
    brief_inv "$1" > "$T/bargs/args.json"
    OUT=$(cd "$2" && export CLAUDE_CODE_SESSION_ID="$3" CLAUDE_PLUGIN_ROOT="$PR" ARGS_DIR="$T/bargs" && eval "$cmd" 2>"$T/open.err"); ORC=$?
}
crow() { jq -nc --arg k "$1" --arg v "$2" --arg b "${3:-the human}" '{key: $k, value: $v, set_by: $b, set: "2026-09-26T08:00Z"}'; }
cinput() { # cinput <topic> <unit> <roadmap name> [jq]: a coordinate brief input
    jq -nc --arg t "$1" --arg u "$2" --arg r "docs/roadmaps/ROADMAP-$3.md" '{topic: $t, repo: "acme/widgets", unit: $u, entry_point: "coordinate",
        entry_args: [$r], run_mode: "", phase: "executing", authority: "You are working for the owner on acme/widgets.",
        goal: "Run the roadmap'"'"'s next units.", checkpoints: ["The first unit is dispatched."], acceptance: ["Its units land."],
        dispatcher_session: "coord-x"}' | jq -c "${4:-.}"
}
# A successor: its predecessor P, recorded director, renders its brief with
# dispatch-worker.sh --successor from successor_input.json, the one route to
# a successor, and the successor opens from it.
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
three_features tk-p
RAW_RECORD=1 seed_record tk-p "$(record_json roadmap tk-p | jq -c --argjson r "[$(crow arguments 'docs/roadmaps/ROADMAP-tk-p.md'),$(crow cap 5),$(crow coordinator coord-p coord-p),$(crow reports-to 'the human'),$(crow role director 'start --role')]" '.run = $r')"
if OPEN_ROLE=director open_run tk-p && [ "$(at)" = reconcile ] && [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] \
    && [ "$(at --with-data '{"choice":"dispatch","unit":"succ-p"}')" = dispatch ]; then
    P=$S
    cinput succ-p "Feature 3" tk-p > "$T/succ.json"
    (cd "$WD" && koto context add "$S" successor_input.json --from-file "$T/succ.json" >/dev/null)
    : > "$T/work/.niwa/workspace.toml"
    (cd "$WD" && NIWA="$T/niwa-bin/niwa" bash "$PS/dispatch-worker.sh" --session "$S" --successor >"$T/dw.out" 2>"$T/dw.err"); DW_RC=$?
    rm -f "$T/work/.niwa/workspace.toml"
    eq "11: a predecessor recorded director renders its successor's brief" 0 "$DW_RC"
    SBF="$T/work/.niwa/dispatch-briefs/succ-p.md"
    eq "11:   ... whose invocation line carries --role director" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-tk-p.md --role director` in acme/widgets.' "$(grep -F -- '--role' "$SBF")"
    eq "11:   ... and whose opener line names the predecessor" "\"\${CLAUDE_PLUGIN_ROOT}/skills/coordinate/scripts/coordinate-open.sh\" --plugin-root \"\${CLAUDE_PLUGIN_ROOT}\" --dispatched-by $P --brief '$SBF' \"\$ARGS_DIR/args.json\"" "$(brief_opener "$SBF")"
    bopen "$SBF" "$T/work2" "$B_ID"
    eq "11: the successor's opener, run as its brief renders it, takes the predecessor over as director" "0 continued $P director" "$ORC $(line outcome) $(line predecessor) $(line role)"
    SUCC=$(line session)
    eq "11:   ... the takeover done" true "$( (koto context get "$SUCC" record/meta 2>/dev/null || echo '{}') | jq -r '.takeover_done // false')"
    eq "11:   ... and the successor's Run role row reading director" director "$( (koto context get "$SUCC" record/run 2>/dev/null || echo '[]') | jq -r '[.[] | select(.key == "role") | .value][0] // "none"')"
else
    bad "11: the predecessor reaches dispatch" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
# A role change on a re-brief: the director D holds the lane L on the
# coordinate entry point; L, a manager, wrote its reports-to row from its brief
# (<the dispatcher's name> at <reports_to>).
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
three_features tk-d
RAW_RECORD=1 seed_record tk-d "$(stored "$(record_json roadmap tk-d | jq -c --argjson h "$(holding lane-l '{"unit": "Feature 1", "entry_point": "coordinate", "mode": "", "pull_request": "", "branch": ""}')" '.holdings = [$h]')" \
    | jq -c '.run |= map(if .key == "role" then .value = "director" elif .key == "coordinator" then .value = "coord-d" else . end)')"
if OPEN_ROLE=director open_run tk-d && [ "$(at)" = reconcile ]; then
    D=$S
    if role_run tk-l "[$(trow role manager),$(trow reports-to "$D at coord-d"),$(trow coordinator coord-l)]"; then
        L=$R
        printf 'lane-l' > "$T/rt"
        (cd "$WD" && koto context add "$D" report_topic --from-file "$T/rt" >/dev/null)
        cinput lane-l "Feature 1" tk-l '.role_change = "director" | .role_change_by = "someone-else"' > "$T/brief.json"
        (cd "$WD" && koto context add "$D" brief_input.json --from-file "$T/brief.json" >/dev/null)
        : > "$T/work/.niwa/workspace.toml"
        (cd "$WD" && bash "$PS/dispatch-worker.sh" --session "$D" --rebrief >"$T/dw.out" 2>"$T/dw.err"); DW_RC=$?
        rm -f "$T/work/.niwa/workspace.toml"
        LBF="$T/work/.niwa/dispatch-briefs/lane-l.md"
        eq "11: the director's role_change re-brief of its lane exits 0" "0 brief=$LBF" "$DW_RC $(cat "$T/dw.out")"
        eq "11:   ... its invocation line naming the director's own address" \
            'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-tk-l.md --role director --role-change-by coord-d --role-change-source dispatcher` in acme/widgets.' \
            "$(grep -F -- '--role' "$LBF")"
        bopen "$LBF" "$WD" "$A_ID"
        eq "11: the lane, re-running its brief's invocation from a fresh args file, accepts the change" "0 resumed $L director manager" \
            "$ORC $(line outcome) $(line session) $(line role) $(line role_changed_from)"
        eq "11:   ... writing the row, set by the director's address" "director|coord-d" "$(rrow "$L")"
        eq "11:   ... with its entry" "Run role changed from manager to director by coord-d, an intervention from above; source: dispatcher." "$(rentry "$L")"
        # A plain re-brief of the lane: no --role, so it never undoes the change.
        cinput lane-l "Feature 1" tk-l > "$T/brief.json"
        (cd "$WD" && koto context add "$D" brief_input.json --from-file "$T/brief.json" >/dev/null)
        : > "$T/work/.niwa/workspace.toml"
        (cd "$WD" && bash "$PS/dispatch-worker.sh" --session "$D" --rebrief >"$T/dw.out" 2>"$T/dw.err"); DW_RC=$?
        rm -f "$T/work/.niwa/workspace.toml"
        eq "11: a plain re-brief of the lane exits 0" 0 "$DW_RC"
        grep -q -- '--role' "$LBF" && bad "11:   ... and its brief carries no --role" "$(grep -- '--role' "$LBF")" || ok "11:   ... and its brief carries no --role"
        bopen "$LBF" "$WD" "$A_ID"
        eq "11:   ... whose invocation resumes the lane as director" "0 resumed director" "$ORC $(line outcome) $(line role)"
        # The lane dispatched again: a new dispatch renders --role manager,
        # and the lane, recorded director, refuses it. role_run left S on the
        # lane: the director's run is driven from here.
        S=$D
        RD1=$(at --with-data '{"reconciled":"reported"}'); RD2=
        [ "$RD1" = pick ] && RD2=$(at --with-data '{"choice":"dispatch","unit":"lane-l2"}')
        if [ "$RD2" = dispatch ]; then
            dispatch_as_agent "$(cinput lane-l2 "Feature 2" tk-l)"
            NBF="$T/work/.niwa/dispatch-briefs/lane-l2.md"
            eq "11: the lane dispatched again renders --role manager, on its coordinate leg" "0 Run \`/shirabe:coordinate docs/roadmaps/ROADMAP-tk-l.md --role manager --koto-leg=<req>:coordinate\` in acme/widgets." \
                "$DW_RC $(grep -F -- '--role' "$NBF" | sed -E 's/--koto-leg=[A-Za-z0-9_-]+:coordinate/--koto-leg=<req>:coordinate/')"
            LSNAP=$(tsnap "$L")
            bopen "$NBF" "$T/work2" "$B_ID"
            eq "11:   ... and its start is refused role-mismatch" "2 refused role-mismatch" "$ORC $(line outcome) $(line reason)"
            eq "11:   ... leaving the lane as it was" "$LSNAP" "$(tsnap "$L")"
        else
            bad "11: the director reaches dispatch" "reconcile -> ${RD1:-none}, pick -> ${RD2:-none}: $(cat "$T/tick.err" 2>/dev/null)"
        fi
    fi
else
    bad "11: the director's run opens" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 12. koto's exit 3 on the fence, read by its code ---------------------------
# A stand-in in front of the real koto answers koto init --supersede as
# US_INIT says: lock refuses fence_unavailable without calling koto, as a log
# lock held past koto's wait does; after runs the real init with one of the
# run's carried keys (US_UNREADABLE) unreadable, so koto fences and creates
# and its own carry fails before it writes a key or its completion marker,
# and then reports the carry failed, persistence_error, exit 3; rerun refuses
# fence_unavailable without calling koto, as a bucket read failing on a
# re-run does. The successor holds no record, so a start finds the fenced run
# the newest holder and runs koto init again under the fence's name.
mkdir -p "$T/ushim"
cat > "$T/ushim/koto" <<'EOF'
#!/bin/sh
if [ "$1" = init ]; then
    case " $* " in *" --supersede "*)
        case "${US_INIT:-}" in
            lock)
                printf '{"code":"fence_unavailable","command":"init","error":"--supersede: a stand-in lock wait ran out; nothing was written"}\n'
                exit 3 ;;
            after)
                chmod u-r "$US_UNREADABLE"
                "$US_REAL" "$@" > "$US_T/us-real.out" 2>&1
                chmod u+r "$US_UNREADABLE"
                printf '{"code":"persistence_error","command":"init","error":"--supersede: the run is fenced and %s exists, but the carry failed: a stand-in carry failure. Run the same command again to finish it"}\n' "$2"
                exit 3 ;;
            rerun)
                : > "$US_T/us-rerun-seen"
                printf '{"code":"fence_unavailable","command":"init","error":"--supersede: a stand-in bucket read failure on a re-run"}\n'
                exit 3 ;;
        esac ;;
    esac
fi
exec "$US_REAL" "$@"
EOF
chmod +x "$T/ushim/koto"
export US_REAL=$REAL_KOTO US_T=$T
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if to_reconciled unfinished "$(two_holdings unfinished)"; then
    U=$S
    ULOG="$(koto session dir "$U")/koto-$U.state.jsonl"
    export CLAUDE_CODE_SESSION_ID=$B_ID
    # Before any fence: the lock, nothing written.
    BEFORE_S=$(sessions); BEFORE_L=$(wc -l < "$ULOG")
    US_INIT=lock PATH="$T/ushim:$PATH" opener unfinished "$T/work2"
    eq "12 lock: koto's fence_unavailable before any fence refuses predecessor-unstoppable" "2 refused predecessor-unstoppable" "$ORC $(line outcome) $(line reason)"
    grep -qF 'a stand-in lock wait ran out' "$T/open.err" && ok "12 lock:   ... with koto's message" || bad "12 lock:   ... with koto's message" "$(cat "$T/open.err")"
    eq "12 lock:   ... opening no run" "$BEFORE_S" "$(sessions)"
    eq "12 lock:   ... and writing nothing to the run" "$BEFORE_L" "$(wc -l < "$ULOG")"
    # The fence lands and the carry fails: unfinished, not refused.
    US_INIT=after US_UNREADABLE="$(koto session dir "$U")/ctx/record/meta" PATH="$T/ushim:$PATH" opener unfinished "$T/work2"
    eq "12 carry: a failed carry after the fence is failed=takeover_unfinished, exit 1" "1 takeover_unfinished" "$ORC $(line failed)"
    eq "12 carry:   ... no outcome=, reason= or session=" "" "$(line outcome)$(line reason)$(line session)"
    UF=$(cd "$T/work2" && bash "$PS/coord-log.sh" fence --session "$U" 2>/dev/null)
    SUCC=$(jq -r '.by // ""' <<< "${UF:-null}")
    eq "12 carry:   ... the run is fenced by this session" "$B_ID" "$(jq -r '.claude_session // ""' <<< "${UF:-null}")"
    if [ -n "$SUCC" ] && grep -qF 'a stand-in carry failure' "$T/open.err" && grep -qF "$U is fenced by $SUCC" "$T/open.err" \
        && grep -qF 'exit 3, persistence_error' "$T/open.err" && ! grep -qE 'still drives|log lock|nothing was written' "$T/open.err"; then
        ok "12 carry:   ... the message carries koto's exit, code and words and names the fence's successor, and not the old run driving"
    else
        bad "12 carry:   ... the message carries koto's exit, code and words and names the fence's successor, and not the old run driving" "fence ${UF:-none}: $(cat "$T/open.err")"
    fi
    # The same start again from the fencing session, its koto init failing
    # again after the fence: unfinished again, with the re-run's own reason.
    rm -f "$T/us-rerun-seen"
    US_INIT=rerun PATH="$T/ushim:$PATH" opener unfinished "$T/work2"
    eq "12 rerun: the re-run runs koto init again under the fence's name" yes "$([ -e "$T/us-rerun-seen" ] && echo yes || echo no)"
    eq "12 rerun:   ... and a failure there is failed=takeover_unfinished, exit 1" "1 takeover_unfinished" "$ORC $(line failed)"
    if grep -qF 'a stand-in bucket read failure on a re-run' "$T/open.err" && grep -qF "$U is fenced by $SUCC" "$T/open.err" \
        && ! grep -qE 'still drives|log lock|nothing was written' "$T/open.err"; then
        ok "12 rerun:   ... the message carries koto's words, not a log lock"
    else
        bad "12 rerun:   ... the message carries koto's words, not a log lock" "$(cat "$T/open.err")"
    fi
    # The same start with the real koto finishes the takeover.
    opener unfinished "$T/work2"
    eq "12: the same start with the real koto finishes the takeover" "0 continued $U $SUCC" "$ORC $(line outcome) $(line predecessor) $(line session)"
    eq "12:   ... with one takeover entry" 1 "$( (cd "$T/work2" && bash "$PS/state-entry.sh" --session "$SUCC" --list 2>/dev/null) | jq '[.[] | select(.kind == "takeover")] | length')"
    # Three starts reached the fence's successor; its list ends with the
    # caller, once.
    eq "12:   ... its record/meta.sessions ending with the caller, once" "1 $B_ID" \
        "$(meta "$SUCC" "$T/work2" --arg b "$B_ID" '"\([(.sessions // [])[] | select(. == $b)] | length) \((.sessions // [])[-1] // "none")"')"
    # The same takeover cut after its entry, before takeover_done, and started
    # again when the entries can't be read: koto answers each with nothing
    # (empty) or fails (fails), always or only on the first read (once). A
    # list that can't be read isn't one without the entry, so no second is
    # written, and the takeover goes on.
    # The text file a refusal leaves for its command stays in this test's folder.
    export TMPDIR="$T"
    mkdir -p "$T/eshim"
    cat > "$T/eshim/koto" <<'EOF'
#!/bin/sh
case "$ES_HOW $*" in
    "empty context get "*" record/entries/"*) exit 0 ;;
    "fails context get "*" record/entries/"*|"fails context list --prefix record/entries/ "*) echo "made up" >&2; exit 3 ;;
    "other context get "*" $ES_KEY") exit 0 ;;
    "once context get "*" record/entries/"*) [ -e "$US_T/es-once" ] || { : > "$US_T/es-once"; exit 0; } ;;
esac
exec "$US_REAL" "$@"
EOF
    chmod +x "$T/eshim/koto"
    takeovers() { (cd "$T/work2" && bash "$PS/state-entry.sh" --session "$SUCC" --list 2>/dev/null) | jq '[.[] | select(.kind == "takeover")] | length'; }
    # keep_entries <n>: removes the takeover entries after the nth, so a case
    # that wrote one too many doesn't fail the next
    keep_entries() {
        local k n=0
        (cd "$T/work2" && koto context list --prefix record/entries/ "$SUCC") | jq -r '.[]' > "$T/es-keys"
        while IFS= read -r k; do
            (cd "$T/work2" && koto context get "$SUCC" "$k" < /dev/null) | jq -e '.kind == "takeover"' > /dev/null || continue
            n=$((n + 1))
            [ "$n" -le "$1" ] || (cd "$T/work2" && koto context remove "$SUCC" "$k" < /dev/null > /dev/null)
        done < "$T/es-keys"
    }
    # cut_done: the record as a cut before the takeover's last write leaves it
    cut_done() {
        (cd "$T/work2" && koto context get "$SUCC" record/meta) | jq -c '.takeover_done = false' > "$T/es-meta.json"
        (cd "$T/work2" && koto context add "$SUCC" record/meta --from-file "$T/es-meta.json" > /dev/null)
        eq "12 entry: the takeover is unfinished again" false "$(meta "$SUCC" "$T/work2" .takeover_done)"
    }
    ENTRY_SAYS="whether $SUCC holds its takeover entry"
    for how in empty fails; do
        keep_entries 1
        cut_done
        ES_HOW=$how PATH="$T/eshim:$PATH" opener unfinished "$T/work2"
        eq "12 entry $how: the takeover goes on and finishes" "0 continued $U $SUCC true" "$ORC $(line outcome) $(line predecessor) $(line session) $(meta "$SUCC" "$T/work2" .takeover_done)"
        eq "12 entry $how:   ... with no second takeover entry" 1 "$(takeovers)"
        grep -qF "$ENTRY_SAYS" "$T/open.err" && ok "12 entry $how:   ... and says why it wrote none" || bad "12 entry $how:   ... and says why it wrote none" "$(cat "$T/open.err")"
    done
    keep_entries 1
    cut_done
    rm -f "$T/es-once"
    ES_HOW=once PATH="$T/eshim:$PATH" opener unfinished "$T/work2"
    eq "12 entry once: a list that reads the second time finds the entry" "0 continued 1" "$ORC $(line outcome) $(takeovers)"
    [ -e "$T/es-once" ] && ! grep -qF "$ENTRY_SAYS" "$T/open.err" && ok "12 entry once:   ... and says nothing about it" || bad "12 entry once:   ... and says nothing about it" "$(cat "$T/open.err")"
    # The entry really missing while the list fails: the command the message
    # gives writes it.
    keep_entries 0
    eq "12 entry missing: the entry is gone" 0 "$(takeovers)"
    cut_done
    ES_HOW=fails PATH="$T/eshim:$PATH" opener unfinished "$T/work2"
    eq "12 entry missing: the takeover finishes without it" "0 continued 0" "$ORC $(line outcome) $(takeovers)"
    sed -n 's/.*, write it with: //p' "$T/open.err" > "$T/es-write.sh"
    (cd "$T/work2" && bash "$T/es-write.sh") > /dev/null 2> "$T/es-write.err"
    eq "12 entry missing:   ... and the command it gives writes it" "0 1" "$? $(takeovers)"
    opener unfinished "$T/work2"
    eq "12 entry missing:   ... a later start resumes and adds none" "0 resumed 1" "$ORC $(line outcome) $(takeovers)"
    # Another entry that always reads back empty: the takeover finishes without
    # its own, the message names the empty one, and both commands it gives work
    # while that entry stays empty.
    keep_entries 0
    echo "An entry that has nothing to do with the takeover." > "$T/es-other.txt"
    ES_KEY=$(cd "$T/work2" && bash "$PS/state-entry.sh" --session "$SUCC" --kind entry --text-file "$T/es-other.txt" 2> "$T/es-other.err")
    export ES_KEY
    case "$ES_KEY" in record/entries/*) ok "12 entry other: another entry is there" ;; *) bad "12 entry other: another entry is there" "$(cat "$T/es-other.err")" ;; esac
    cut_done
    ES_HOW=other PATH="$T/eshim:$PATH" opener unfinished "$T/work2"
    eq "12 entry other: the takeover finishes without its entry" "0 continued true 0" "$ORC $(line outcome) $(meta "$SUCC" "$T/work2" .takeover_done) $(takeovers)"
    grep -qF "as $ES_KEY did, which may be this one" "$T/open.err" && ok "12 entry other:   ... and names the empty one" || bad "12 entry other:   ... and names the empty one" "$(cat "$T/open.err")"
    sed -n 's/.*Look for it with: \(.*\) (the list leaves out .*/\1/p' "$T/open.err" > "$T/es-look.sh"
    sed -n 's/.*, write it with: //p' "$T/open.err" > "$T/es-write.sh"
    look() { (cd "$T/work2" && ES_HOW=other PATH="$T/eshim:$PATH" bash "$T/es-look.sh" 2> "$T/es-look.err") | jq '[.[] | select(.kind == "takeover")] | length'; }
    eq "12 entry other:   ... the look-up command lists the others, none the takeover's" 0 "$(look)"
    (cd "$T/work2" && ES_HOW=other PATH="$T/eshim:$PATH" bash "$T/es-write.sh") > /dev/null 2> "$T/es-write.err"
    eq "12 entry other:   ... and the entry it writes is in that list" "0 1" "$? $(look)"
    (cd "$T/work2" && koto context remove "$SUCC" "$ES_KEY" < /dev/null > /dev/null)
else
    bad "12: the fifth run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 13. the successor re-briefs a worker the predecessor dispatched -----------
# A successor starts at start, so it never passes dispatch for a worker A
# dispatched. When that worker reports and needs another brief, rebrief reads
# the brief input A wrote at dispatch, and leg_pick's select reads the
# wait_target and leg_consumed A's wait_leg left: the fence carries all three.
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if to_reconciled rebrief "$(two_holdings rebrief | jq -c '.holdings[0].entry_point = "deliver"')"; then
    RA=$S
    put "$RA" brief_input.json "$(brief feat-1 "Feature 1" deliver feat-1 executing)"
    put "$RA" wait_target '{"path":"leg","request":"req-r1","leg":"work-on","topic":"feat-1"}'
    put "$RA" leg_consumed yes
    RA_KEYS=$(for k in brief_input.json wait_target leg_consumed; do
        printf '%s %s\n' "$k" "$( (cd "$WD" && koto context get "$RA" "$k") | $SHA256 | cut -d' ' -f1)"; done)
    # A lineage the predecessor already holds is carried as it is.
    L_KEPT=$(printf '%s-%s-%s-%s-%s' 1a2b3c4d 5e6f 4a7b 8c9d 000000000013)
    put "$RA" record/meta "$( (cd "$WD" && koto context get "$RA" record/meta) | jq -c --arg l "$L_KEPT" '.lineage = $l')"
    export CLAUDE_CODE_SESSION_ID=$B_ID
    opener rebrief "$T/work2"
    RB=$(line session)
    eq "13: B takes the run over" "0 continued $RA" "$ORC $(line outcome) $(line predecessor)"
    eq "13: the lineage RA held is kept as it is" "$L_KEPT" "$(meta "$RB" "$T/work2" '.lineage // "none"')"
    RB_KEYS=$(for k in brief_input.json wait_target leg_consumed; do
        printf '%s %s\n' "$k" "$( (cd "$T/work2" && koto context get "$RB" "$k" 2>/dev/null) | $SHA256 | cut -d' ' -f1)"; done)
    eq "13: B holds A's brief_input.json, wait_target and leg_consumed" "$RA_KEYS" "$RB_KEYS"
    S=$RB WD=$T/work2
    eq "13: B reaches its first reconcile" reconcile "$(at)"
    write_as_agent state-stored-set.sh --told feat-1 --by coord-b && write_as_agent state-stored-set.sh --told feat-2 --by coord-b
    eq "13: B records both workers told" 0 $?
    eq "13: B is at pick after its reconcile" pick "$(at --with-data '{"reconciled":"reported"}')"
    eq "13: B holds and waits" wait "$(at --with-data '{"choice":"hold"}')"
    eq "13: feat-1's report reaches classify_report" classify_report \
        "$(at --with-data '{"event":"report","unit":"feat-1","report":"CI fails on the new test; needs another brief"}')"
    eq "13: needs_fix reaches rebrief" rebrief "$(at --with-data '{"classification":"needs_fix"}')"
    # The directive: update the brief input with what was learned, then run
    # dispatch-worker.sh --rebrief.
    if UPD=$( (cd "$WD" && koto context get "$S" brief_input.json 2>"$T/bi.err") | jq -c '.checkpoints += ["The new test passes."]') && [ -n "$UPD" ]; then
        ok "13: B reads the brief input it needs at rebrief (brief_input.json)"
        printf '%s' "$UPD" > "$T/brief.json"
        (cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/brief.json" >/dev/null)
    else
        bad "13: B reads the brief input it needs at rebrief (brief_input.json)" "$(cat "$T/bi.err")"
    fi
    : > "$WD/.niwa/workspace.toml"
    (cd "$WD" && bash "$PS/dispatch-worker.sh" --session "$S" --rebrief >"$T/dw.out" 2>"$T/dw.err"); DW_RC=$?
    rm -f "$WD/.niwa/workspace.toml"
    eq "13: dispatch-worker.sh --rebrief from B exits 0" "0 brief=$WD/.niwa/dispatch-briefs/feat-1.md" "$DW_RC $(cat "$T/dw.out")"
    grep -qF 'The new test passes.' "$WD/.niwa/dispatch-briefs/feat-1.md" 2>/dev/null \
        && ok "13:   ... its brief carrying the updated brief input" || bad "13:   ... its brief carrying the updated brief input" "$(cat "$T/dw.err")"
    case "$(at --with-data '{"sent":"sent"}')" in
        rebrief|'') bad "13: sent leaves rebrief" "$(cat "$T/tick.err")" ;;
        *) ok "13: sent leaves rebrief" ;;
    esac
    # A worker A dispatched may still address A after the takeover. wait_target
    # lists only what is addressed to B by name, so the worker's plain
    # checkpoint message is what brings the question in (shirabe#3560).
    if ! q_have; then
        echo "left out 13's question to the run taken over: no shirabe with the question commands (SHIRABE_BIN or target/release/shirabe)"
    elif mkdir -p "$T/qf" && q_session "$T/qf" deliver-feat-1 --dispatched-by "$RA" \
        && q_raise "$T/qf" deliver-feat-1 "session:$RA" "Pin the loader to v2?" loader-pin "pin" "float"; then
        # What a leg tick writes when it lists no question. The tick itself
        # can't run here: this case's request isn't in koto's store.
        put "$S" wait_target '{"path":"none","passed_over":[],"waiting":[],"unentered":[]}'
        eq "13: the read behind unentered doesn't list a question its worker addressed to A" false \
            "$( (cd "$WD" && bash "$PS/state-decision.sh" --session "$S" --open-questions) | jq --arg q "$QI" 'any(.questions[]; .identity == $q)')"
        eq "13: a plain progress from its raiser opens it" "decision_open $QI" \
            "$(at --with-data '{"event":"progress","unit":"feat-1","report":"Checkpoint 1 reached: the loader is written."}') $( (cd "$WD" && koto context get "$S" coord/questions.json) | jq -r '[.[].identity // empty] | join(" ")')"
    else
        bad "13: A's worker asks A a question after the takeover" "$(cat "$T/q.err")"
    fi
    export CLAUDE_CODE_SESSION_ID=$A_ID
else
    bad "13: the sixth run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 14. a question waiting on the predecessor is carried to the new run -------
# The run QA reports to a director session, qdir, its route, so the new run
# the takeover opens lands in qdir's fleet tree (koto refuses a carry outside
# the raiser's tree). A worker qw, dispatched by QA, passes a question up to
# QA; QA raises one of its own to the owner. The takeover carries the
# worker's question to the new run once, keeping its raiser and raise time,
# and leaves QA's own question waiting on the owner; a resume carries
# nothing again.
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if ! q_have; then
    echo "left out 14: no shirabe with the question commands (SHIRABE_BIN or target/release/shirabe)"
elif to_reconciled carryq "$(two_holdings carryq)"; then
    QA_RUN=$S
    mkdir -p "$T/qdir" "$T/qw"
    if q_session "$T/qdir" qdir && (cd "$WD" && koto session link "$QA_RUN" --dispatched-by qdir >/dev/null 2>"$T/q.err") \
        && q_session "$T/qw" qw --dispatched-by "$QA_RUN" \
        && q_raise "$T/qw" qw "session:$QA_RUN" "Which cache layout should the loader keep?" cache-layout "flat" "nested" && QW_Q=$QI \
        && q_raise "$WD" "$QA_RUN" person:owner "Should the legacy loader be dropped?" legacy-loader "drop" "keep" && QA_Q=$QI; then
        ok "14: qw passes a question up to QA, and QA raises one to the owner"
        (cd "$WD" && koto decisions history "$QW_Q") > "$T/qw-before.json" 2>/dev/null
        export CLAUDE_CODE_SESSION_ID=$B_ID
        opener carryq "$T/work2"
        QB_RUN=$(line session)
        eq "14: B takes QA over" "0 continued $QA_RUN" "$ORC $(line outcome) $(line predecessor)"
        eq "14: questions_carried=1, no questions_left" "1 " "$(line questions_carried) $(line questions_left)"
        guided "14: the guidance block still comes before the opener's last own line" \
            "start one background \`wait-watch.sh --session $QB_RUN\`"
        (cd "$T/work2" && koto decisions history "$QW_Q") > "$T/qw-after.json" 2>/dev/null
        eq "14: qw's question now waits on the new run, open, raised once by qw, with one carried entry" \
            "true session:$QB_RUN qw 1 1 the run $QA_RUN was replaced by $QB_RUN" \
            "$(jq -r '"\(.open) \(.addressee.kind):\(.addressee.name) \(.raiser.name) \([.entries[] | select(.entry == "raise")] | length) \([.entries[] | select(.entry == "carried")] | length) \([.entries[] | select(.entry == "carried")][0].reason)"' "$T/qw-after.json")"
        eq "14:   ... its raise time unchanged" "$(jq -r '.question.time' "$T/qw-before.json")" "$(jq -r '.question.time' "$T/qw-after.json")"
        (cd "$T/work2" && "$SHIRABE_BIN" question pending --in qdir) > "$T/qpending.json" 2>"$T/q.err"
        eq "14: shirabe question pending at qdir lists it once, waiting on the new run, raised by qw, at its raise time" \
            "1 session:$QB_RUN qw $(jq -r '.question.time' "$T/qw-before.json")" \
            "$(jq -r --arg q "$QW_Q" '[.questions[]? | select(.identity == $q)] | "\(length) \(.[0].waiting_on) \(.[0].raised_by) \(.[0].raised)"' "$T/qpending.json")"
        eq "14:   ... and no second copy of it is raised" 1 \
            "$(jq -r '[.questions[]? | select(.label == "cache-layout")] | length' "$T/qpending.json")"
        eq "14: QA's own question to the owner keeps its holder, carried nowhere" "person:owner 0" \
            "$( (cd "$T/work2" && koto decisions history "$QA_Q") | jq -r '"\(.addressee.kind):\(.addressee.handle) \([.entries[] | select(.entry == "carried")] | length)"')"
        opener carryq "$T/work2"
        eq "14: the opener run again from B resumes, carrying nothing" "resumed " "$(line outcome) $(line questions_carried)"
        eq "14:   ... and qw's question still holds one carried entry" 1 \
            "$( (cd "$T/work2" && koto decisions history "$QW_Q") | jq '[.entries[] | select(.entry == "carried")] | length')"
    else
        bad "14: qw passes a question up to QA, and QA raises one to the owner" "$(cat "$T/q.err")"
    fi
    export CLAUDE_CODE_SESSION_ID=$A_ID
else
    bad "14: the seventh run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 15. a worker's question to the anchor that held the run is carried ------
# A lane as an agent harness lays it out: a top anchor, the lane's anchor
# under it holding run QC, a worker under the lane's anchor whose question to
# its manager is addressed to that anchor, and the takeover opened under a
# new anchor dispatched by the top. koto's read at the new run lists the
# worker's question once it reads the old anchor as taken over, and the
# opener carries it to the new run. Left out, with a line saying so, on a
# koto whose combined read doesn't name the session standing for a raiser now
# (`raised_by_now`): that koto lists nothing waiting on the old anchor at the
# new run, so nothing is carried.
lane_anchor() { # lane_anchor <harness> [dispatcher anchor]: open an agent-session anchor, print its name
    (cd "$T/work" && if [ -n "${2:-}" ]; then KOTO_DISPATCHER_ANCHOR=$2 koto session anchor open --harness-session="$1" --source=startup
    else koto session anchor open --harness-session="$1" --source=startup; fi) 2>"$T/q.err" | sed -n 's/^anchor=//p'
}
export CLAUDE_CODE_SESSION_ID=$A_ID
WD=$T/work
if ! q_have; then
    echo "left out 15: no shirabe with the question commands (SHIRABE_BIN or target/release/shirabe)"
elif ! L_TOP=$(lane_anchor lane-top) || [ -z "$L_TOP" ] || ! L_OLD=$(lane_anchor lane-old "$L_TOP") || [ -z "$L_OLD" ]; then
    bad "15: the top and lane anchors open" "$(cat "$T/q.err")"
elif KOTO_ANCHOR=$L_OLD to_reconciled anchorq "$(two_holdings anchorq)"; then
    QC_RUN=$S
    # A lane manager has a dispatcher, and koto's origin then names no anchor
    # (`via` is null): the opener reads the anchor from QC's held-by link.
    (cd "$T/work" && koto session link --dispatched-by lane-reviewer "$QC_RUN") > /dev/null 2>&1
    eq "15: QC has a dispatcher, so koto's origin names no anchor for it" "lane-reviewer null" \
        "$( (cd "$T/work" && koto context list "$QC_RUN" --prefix koto/links/dispatched-by/) 2>/dev/null | jq -r '.[0] | ltrimstr("koto/links/dispatched-by/")') $( (cd "$T/work" && koto session origin "$QC_RUN") 2>/dev/null | jq -c '.via')"
    mkdir -p "$T/qw15"
    if L_W=$(lane_anchor lane-worker "$L_OLD") && [ -n "$L_W" ] \
        && KOTO_ANCHOR=$L_W q_session "$T/qw15" qw15 \
        && q_raise "$T/qw15" qw15 "anchor:$L_OLD" "Which retry budget should the fetcher keep?" retry-budget "three" "five" && QW15_Q=$QI \
        && L_NEW=$(lane_anchor lane-new "$L_TOP") && [ -n "$L_NEW" ]; then
        ok "15: QC runs under the lane's anchor, and its worker asks the anchor a question"
        export CLAUDE_CODE_SESSION_ID=$B_ID
        KOTO_ANCHOR=$L_NEW opener anchorq "$T/work2"
        QD_RUN=$(line session)
        eq "15: the new run takes QC over" "0 continued $QC_RUN" "$ORC $(line outcome) $(line predecessor)"
        if ! (cd "$T/work2" && koto decisions open --person owner --at "$QD_RUN" --format v1) 2>/dev/null \
                | jq -e '.items | arrays | any(has("raised_by_now"))' > /dev/null 2>&1; then
            echo "left out 15: this koto's read doesn't follow a lane to its successor (raised_by_now), so the opener carries nothing waiting on the old anchor"
        else
            eq "15: questions_carried=1, no questions_left" "1 " "$(line questions_carried) $(line questions_left)"
            eq "15: the worker's question now waits on the new run, carried once from the old anchor" \
                "true session:$QD_RUN 1 anchor:$L_OLD" \
                "$( (cd "$T/work2" && koto decisions history "$QW15_Q") | jq -r '"\(.open) \(.addressee.kind):\(.addressee.name) \([.entries[] | select(.entry == "carried")] | length) \([.entries[] | select(.entry == "carried")][0].from)"')"
            (cd "$T/work2" && "$SHIRABE_BIN" question pending --in "$QD_RUN") > "$T/qpending15.json" 2>"$T/q.err"
            eq "15: shirabe question pending at the new run lists the lane's question once, waiting on it" \
                "1 session:$QD_RUN" \
                "$(jq -r --arg q "$QW15_Q" '[.questions[]? | select(.identity == $q)] | "\(length) \(.[0].waiting_on_now // .[0].waiting_on)"' "$T/qpending15.json")"
            opener anchorq "$T/work2"
            eq "15: the opener run again from the new run's session resumes, carrying nothing" "resumed " "$(line outcome) $(line questions_carried)"
        fi
    else
        bad "15: QC runs under the lane's anchor, and its worker asks the anchor a question" "$(cat "$T/q.err")"
    fi
    export CLAUDE_CODE_SESSION_ID=$A_ID
else
    bad "15: the eighth run opens and reconciles" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo; echo "coordinate-takeover engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
