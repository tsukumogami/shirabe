#!/usr/bin/env bash
# dispatch-path_engine_test.sh -- the dispatch path's states in real koto.
#
# The skeleton template is built from coordinate.md itself: the state blocks
# for dispatch, wait, resume_read, leg_pick, wait_leg, leg_spent, take_report and teardown
# are cut out of the shipped template
# unchanged, and every state they route to that isn't under test is a
# terminal stand-in, so a route is read off the state the run stops at. The
# scripts are the shipped ones; koto, its request store and coord-log.sh are
# real; niwa, gh and the record feature's state-holding.sh are stand-ins.
#
# Proves: dispatch doesn't leave on `sent` until the record shows the holding
# dispatched, and no override record can stand in for the gate. A unit whose
# private target the entry point can't take is refused by dispatch-worker.sh
# before any leg, holding or launch, naming the entry point to use instead (a
# control shows the request query behind "no leg" can see one); a leg-bound
# worker's promoted result reaches take_report and report_facts with the leg's
# outcome as the report, an open leg holds until back or rescan, an explicit,
# abandoned or missing leg goes to leg_spent, and a leg read once isn't read
# again; a leg cancelled before its worker reported is replaced for the same
# holding by dispatch-worker.sh --releg, leg_spent's `replaced` goes to
# record, and the worker's later result arrives on the new leg (shirabe#506);
# a live worker's open leg is replaced by --releg --live, and the result of
# its fresh run is confirmed there while another session's is held, as every
# result on a leg opened by hand is, which --live refuses (shirabe#3091);
# a /work-on worker that reported on its leg is re-briefed for a fix by
# dispatch-worker.sh --rebrief onto a new leg, the shipped fix-round.sh binds
# a round of its finished run to that leg, the round's result arrives through
# wait_leg, and the land step reads the round's review round from it
# (shirabe#2675); a re-brief's new leg names the worker's run as owner_run, so
# another worker's fix round is refused it before any bind, and the owner's
# round, from the shipped work-on.md, is bound to it (shirabe#2731); a message
# report for a message-path worker reaches report_facts, one for a leg-bound
# worker goes back to wait, and one with no text holds until withdrawn; a
# leg-bound worker's progress message passes take_report as progress and
# leaves its leg open, and the leg's later result still arrives through
# wait_leg (shirabe#491); an /explore, /decision or /release worker opened
# through the shipped skill-session.sh on its leg can't close without the
# field its outcome needs, which leaves the leg open, and its close with it
# reaches report_facts with no message (shirabe#2680);
# a nested coordinator on a `coordinate` leg, its
# terminals cut from coordinate.md, sends three progress messages, none of
# which passes the wait, and its result passes it with outcome, scope, host
# and record; one that dispatched its successor answers handed_over, koto
# refuses the successor its predecessor's leg, and --releg opens the
# successor's leg with its harness id in the key and nowhere in any text; a
# superseded nested coordinator's request is closed as superseded and the
# unit's new leg holds no identity; and a re-dispatch of a stranded unit
# closes its old leg as superseded first, so a late result on it never passes
# the wait (shirabe#2681);
# teardown hands a stopped or removed worker straight to teardown_handoff
# (teardown-pass_engine_test.sh runs the pass from there), with no inventory
# or promote state between them.
#
# Each section names the hand-offs it walks: `coordinate`, `deliver`,
# `execute`, `scope` or `work-on`. A refused or opened dispatch walks the entry point its brief
# names. The wait, wait_leg, take_report and leg_spent states read a leg as
# the templated {{WAIT_LEG}}, the same states for every leg-bound worker's
# result, so the sections that drive a leg back through them walk all four on
# purpose, whichever entry point their stand-in worker is; the --releg
# replacement runs dispatch-worker.sh on a /scope holding and walks scope.
# The dispatch gate, a message-path worker's report and teardown walk no
# hand-off and run only with HANDOFF_ROUTE unset. HANDOFF_ROUTE=<route> runs
# only the sections on the hand-off to that entry point; with it unset every
# section runs. scripts/check-handoff.sh sets it for its routes check.
#
# Needs koto, git and jq; skips itself (exit 87) without koto.
# The superseded case is left out, and says so, on a koto that predates
# bound_superseded (every koto at the floor reports it); the floor koto runs the rest.
# Usage: [HANDOFF_ROUTE=coordinate|deliver|execute|scope|work-on] bash skills/coordinate/scripts/dispatch-path_engine_test.sh
# Exit codes: 0 all pass (SKIP when a tool is absent); 1 a failure, or a
# HANDOFF_ROUTE this suite has no sections for.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

ROUTE=${HANDOFF_ROUTE:-}
case "$ROUTE" in
    ''|coordinate|deliver|execute|scope|work-on) ;;
    *) echo "FAIL HANDOFF_ROUTE=$ROUTE: this suite's routes are coordinate, deliver, execute, scope and work-on"; exit 1 ;;
esac
# section <routes> <title>: print the section's header and succeed when it
# runs under HANDOFF_ROUTE, or fail so the caller skips it. An empty <routes>
# runs only with HANDOFF_ROUTE unset.
section() {
    if [ -n "$ROUTE" ]; then
        case " $1 " in *" $ROUTE "*) ;; *) return 1 ;; esac
    fi
    echo "== $2 =="
}

HERE=$(cd "$(dirname "$0")" && pwd)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
# koto's recorded command environment hides this harness's stand-in variables
# from the commands koto runs; the knob keeps the old environment where the
# koto accepts it (scripts/lib/koto-legacy-env.sh; temporary, #483).
. "$HERE/../../../scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
T=$(mktemp -d "${TMPDIR:-/tmp}/dispatch-path-engine.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */dispatch-path-engine.*) rm -rf "$T" ;; esac'
export HOME="$T/home" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME"
cd "$T" || exit 1
git config --file "$HOME/.gitconfig" user.email t@example.invalid
git config --file "$HOME/.gitconfig" user.name t

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

# --- the plugin tree: the shipped scripts, and stand-ins ---------------------------------

PR="$T/plugin"
S="$PR/skills/coordinate/scripts"
mkdir -p "$S" "$PR/skills/coordinate/references" "$PR/skills/coordinate/koto-templates"
for f in dispatch-common.sh holding-recorded.sh wait-target.sh report-source.sh leg-origin.sh origin-hold.sh \
    inventory-common.sh github-refs.sh coord-log.sh dispatch-worker.sh render-brief.sh \
    state-common.sh worker-join.sh state-schema.jq resume-route.sh; do
    cp "$HERE/$f" "$S/$f"
done
cp "$HERE/../references/entry-points.tsv" "$PR/skills/coordinate/references/"
# state-common.sh sources scripts/lib/claim-state.sh from the plugin root.
mkdir -p "$PR/scripts/lib"
cp "$HERE/../../../scripts/lib/claim-state.sh" "$PR/scripts/lib/"
# dispatch-worker.sh reads and mints the fleet id with scripts/fleet-id.sh.
cp "$HERE/../../../scripts/fleet-id.sh" "$PR/scripts/"
export ST="$T/state"
mkdir -p "$ST"
printf '[]\n' >"$ST/rows.json"

# authority-refresh.sh: resume_read's one authority read on the way out of
# wait. These runs hold no record for it to write to, and the read is
# authority-resume_engine_test.sh's to prove, so here it only logs the call.
cat >"$S/authority-refresh.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ST/authority-refresh.log"
EOF
# state-holding.sh: the rows live in $ST/rows.json, keyed by worker.
cat >"$S/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
MODE=""; TOPIC=""
while [ $# -gt 0 ]; do
    case "$1" in
        --list) MODE=list; shift ;;
        --read) MODE=read; shift ;;
        --topic) TOPIC="$2"; shift 2 ;;
        --row-file) MODE=write; ROWF="$2"; shift 2 ;;
        --retire) MODE=retire; shift ;;
        --session) shift 2 ;;
        *) exit 64 ;;
    esac
done
case "$MODE" in
    list) cat "$ST/rows.json" ;;
    write) jq -c --arg t "$TOPIC" --slurpfile r "$ROWF" '[.[] | select(.worker != $t)] + $r' "$ST/rows.json" >"$ST/rows.tmp" && mv "$ST/rows.tmp" "$ST/rows.json" ;;
    retire) jq -c --arg t "$TOPIC" '[.[] | select(.worker != $t)]' "$ST/rows.json" >"$ST/rows.tmp" && mv "$ST/rows.tmp" "$ST/rows.json" ;;
    # $ST/read.fail fails a single row's read, as a record that can't be read
    # does, which holds take_report.
    read) [ -e "$ST/read.fail" ] && exit 2; jq -ce --arg t "$TOPIC" '.[] | select(.worker == $t)' "$ST/rows.json" || exit 1 ;;
    *) exit 64 ;;
esac
EOF
# state-stored-set.sh: the stored set, with no pause standing (the leg pick reads
# the pauses through it; pause_engine_test.sh covers a paused leg) and the
# coordinator's address in Run, which every brief names.
cat >"$S/state-stored-set.sh" <<'EOF'
#!/usr/bin/env bash
echo '{"run":[{"key":"coordinator","value":"coord-engine","set_by":"coord-engine","set":"2026-09-26T08:00Z"}],"standing":[],"work":[]}'
EOF
# state-decision.sh: no question open at this session, which the leg pick
# reads on every select (--open-questions; wait-target_test.sh covers one).
cat >"$S/state-decision.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in
    *" --open-questions "*) echo '{"questions":[],"unhandled":[]}' ;;
    *) exit 64 ;;
esac
EOF
# state-entry.sh: origin_hold's record entries, one text per line in
# $ST/entries.log.
cat >"$S/state-entry.sh" <<'EOF'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
    case "$1" in --text-file) cat "$2" >>"$ST/entries.log"; shift 2 ;; *) shift ;; esac
done
EOF
BIN="$T/bin"
mkdir -p "$BIN"
# koto-dec: koto, with the owner's answers from $ST/dec: `decisions history
# <s>/<n>` reads $ST/dec/<s>_<n>.history.json and `decisions show <s> <n>`
# $ST/dec/<s>_<n>.json. Only the origin section points KOTO at it, so
# origin-hold.sh reads an answer a person gave without a question tool.
REAL_KOTO=$(command -v koto)
cat >"$BIN/koto-dec" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
    "decisions history") f="\$ST/dec/\$(printf '%s' "\$3" | tr / _).history.json"; [ -f "\$f" ] || exit 1; cat "\$f"; exit 0 ;;
    "decisions show") f="\$ST/dec/\$3_\$4.json"; [ -f "\$f" ] || exit 1; cat "\$f"; exit 0 ;;
esac
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$BIN/koto-dec"
# niwa: `list --json` names each worker's instance. Any other call is logged
# and refused, unless NIWA_MODE=ok makes a dispatch launch: its instance is
# listed under <--name>-<8 hex>, niwa's session name, which its output names
# with the harness id every stand-in worker runs under (WID, below), so the
# launched worker's result is confirmed as its own.
cat >"$BIN/niwa" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = dispatch ] && [ "${NIWA_MODE:-}" = ok ]; then
    printf '%s\n' "$*" >>"$ST/niwa.log"
    name=w prev=
    for a in "$@"; do [ "$prev" = --name ] && name=$a; prev=$a; done
    name="$name-0a1b2c3d"
    jq -c --arg n "$name" '. + [{"name":"x","path":"/p","session_name":$n}]' "$ST/sessions.json" >"$ST/s.tmp" && mv "$ST/s.tmp" "$ST/sessions.json"
    printf 'Dispatched session %s\n  instance: /p\n  session name: %s\n' "$CLAUDE_CODE_SESSION_ID" "$name"
    exit 0
fi
[ "$1" = list ] || { printf '%s\n' "$*" >>"$ST/niwa.log"; exit 64; }
cat "$ST/sessions.json"
EOF
# gh: no merged pull requests; a tree read answers from the local origin; a
# repository read answers its visibility (acme/vault is private).
cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3 $4" in
    "api --method GET repos/acme/vault") printf '{"visibility":"private"}\n'; exit 0 ;;
    "api --method GET repos/acme/widgets") printf '{"visibility":"public"}\n'; exit 0 ;;
esac
if [ "$1" = api ]; then
    sha=${2##*/trees/}; sha=${sha%%\?*}
    git --git-dir="$O" ls-tree -r "$sha" |
        jq -R -s '{truncated: false, tree: [split("\n")[] | select(length > 0) | split("\t") as $f | ($f[0] | split(" ")) as $m | {path: $f[1], type: $m[1], sha: $m[2]}]}'
fi
exit 0
EOF
chmod +x "$BIN/niwa" "$BIN/gh" "$S"/*.sh
export PATH="$BIN:$PATH"

# A workspace root, so the scripts that look for one find it.
W="$T/ws"
mkdir -p "$W/.niwa"
: >"$W/.niwa/workspace.toml"
: >"$W/.niwa/instance.json"

# --- the skeleton template, cut from coordinate.md --------------------------------------------

SRC="$HERE/../koto-templates/coordinate.md"
UNDER="dispatch wait resume_read leg_pick wait_leg origin_hold leg_spent take_report teardown"
# Every state an UNDER state routes to that isn't under test, as a terminal.
ENDS="record failure report_facts surface teardown_handoff pick_facts quiet_check decision_apply merged_facts rotation_end done_stopped release_roadmap_stopped done_succeeded roadmap_status milestone_reopen
decision_answer decision_evidence decision_raise reconcile_pass finding_facts director_hold off_path_facts checks_facts"
# block <state>: the state's YAML block, from its `  <state>:` line to the next
# state's.
block() {
    awk -v s="  $1:" '
        $0 == s { on = 1; print; next }
        on && /^  [a-z_]+:$/ { exit }
        on && /^---$/ { exit }
        on { print }
    ' "$SRC"
}
TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
{
    cat <<'EOF'
---
name: coordinate
version: "1.0"
description: the dispatch path's states, cut from coordinate.md, for dispatch-path_engine_test.sh
initial_state: entry
variables:
  PLUGIN_ROOT:
    description: plugin root
    required: true
  DISCIPLINE:
    description: discipline
    default: ""
  ROADMAP:
    description: roadmap (wait's landed edge tests it)
    default: ""
states:
  entry:
    accepts:
      go:
        type: enum
        values: [dispatch, wait]
        required: true
    transitions:
      - target: dispatch
        when:
          go: dispatch
      - target: wait
        when:
          go: wait
EOF
    for st in $UNDER; do
        block "$st"
        echo
    done
    for st in $ENDS; do
        printf '  %s:\n    terminal: true\n\n' "$st"
    done
    echo '---'
    for st in entry $UNDER $ENDS; do
        printf '## %s\nStand-in.\n\n' "$st"
    done
} >"$TPL"
koto template compile "$TPL" >/dev/null 2>"$T/compile.err" || { fail "the skeleton compiles" "$(cat "$T/compile.err")"; echo "$PASS passed, $FAIL failed"; exit 1; }
pass "the skeleton cut from coordinate.md compiles"

N=0
# start: a fresh session at the entry state; sets SESS.
start() {
    N=$((N + 1))
    SESS="coord-dp-$N"
    # $KOTO_LEGACY_ENV_ARG: #483.
    (cd "$W" && koto init "$SESS" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLUGIN_ROOT="$PR" >/dev/null 2>"$T/init.err") ||
        fail "session $SESS starts" "$(cat "$T/init.err")"
}
# Ticks on while report_questions reads in the background (testdata/coordinate-engine-lib.sh's tick).
tick() { (KTG_SETTLE_TRIES=1200; ktg_settle_background; cd "$W" && koto next "$SESS" --no-cleanup "$@" >"$T/next.json" 2>&1); }
at() { (cd "$W" && koto status "$SESS" 2>/dev/null) | jq -r '.current_state // .state // "gone"'; }
ctx() { koto context get "$SESS" "$1" 2>/dev/null; }
put() { printf '%s' "$2" >"$T/v"; koto context add "$SESS" "$1" --from-file "$T/v" >/dev/null; }
# Every stand-in worker runs under one harness id, WID, as koto reads it from
# CLAUDE_CODE_SESSION_ID. kept <request> <leg> <topic>: the coordinator's leg
# key keeps WID as the launched worker's id, as dispatch-worker.sh's confirm
# writes it, so wait_leg's leg-origin.sh confirms the worker's result and it
# goes on to take_report (shirabe#2682). An existing key keeps its fields.
WID=a1b2c3d4e5f60718
export CLAUDE_CODE_SESSION_ID=$WID
kept() {
    local cur
    cur=$(ctx "legs/$1/$2")
    jq -e --arg r "$1" '.request == $r' <<<"$cur" >/dev/null 2>&1 || cur=$(jq -cn --arg r "$1" --arg l "$2" --arg t "$3" '{request:$r, leg:$l, topic:$t, state:"open"}')
    put "legs/$1/$2" "$(jq -c --arg h "$WID" '.harness_id = $h' <<<"$cur")"
}
rows() { printf '%s\n' "$1" >"$ST/rows.json"; }
# requests <topic>: how many koto requests name the topic's coordinator, the
# coordinate-<topic> that dispatch-worker.sh opens a worker's leg under.
requests() { (cd "$W" && koto request list --coordinator-of-record "coordinate-$1") | jq '.requests | length'; }

# --- dispatch ------------------------------------------------------------------------------------

if section "" "dispatch"; then
start
put dispatch_topic w1
put coord/dispatch_check.json '{"verdict":"ok","topic":"w1"}'
rows '[]'
tick --with-data '{"go":"dispatch"}'
tick --with-data '{"dispatched":"sent","topic":"w1"}'
eq  "dispatch: sent with no holding on the record holds" dispatch "$(at)"
(cd "$W" && koto overrides record "$SESS" --gate holding_recorded --rationale "claim" >/dev/null 2>&1)
tick --with-data '{"dispatched":"sent","topic":"w1"}'
eq  "dispatch: an override record can't stand in for the holding" dispatch "$(at)"
rows '[{"worker":"w1","dispatch_status":"dispatching","return_path":"message"}]'
tick --with-data '{"dispatched":"sent","topic":"w1"}'
eq  "dispatch: a holding still dispatching holds" dispatch "$(at)"
rows '[{"worker":"w1","dispatch_status":"dispatched","return_path":"message"}]'
tick --with-data '{"dispatched":"sent","topic":"w1"}'
eq  "dispatch: the holding dispatched lets sent leave" record "$(at)"

start
put dispatch_topic w1
put coord/dispatch_check.json '{"verdict":"ok","topic":"w1"}'
tick --with-data '{"go":"dispatch"}'
tick --with-data '{"dispatched":"failed","topic":"w1"}'
eq  "dispatch: failed goes to failure" failure "$(at)"
fi

# --- a unit whose target an entry point can't take ------------------------------------------------
#
# The shipped table restricts no entry point; a restricted copy (/deliver takes
# only public repositories and names /work-on instead) stands in for the next
# requirement. The unit lands in a private repository. dispatch-worker.sh runs
# for real against this session's context and koto's real request store: it
# refuses at its brief check, before a leg is opened, a holding written or a
# worker launched, and the dispatch state can't leave on `sent`.
RT="$T/restricted.tsv"
awk -F'\t' 'BEGIN { OFS = "\t" } /^#/ { next } NF < 5 { next }
    $1 == "deliver" { $6 = "public"; $7 = "work-on" } { print }' "$HERE/../references/entry-points.tsv" >"$RT"
cat >"$T/brief-private.json" <<'EOF'
{"topic": "w9", "repo": "acme/vault", "unit": "Feature 9: the vault export",
 "entry_point": "deliver", "entry_args": ["w9"], "run_mode": "--auto", "phase": "executing",
 "authority": "You are working for the owner on acme/vault.", "goal": "The export ships.",
 "checkpoints": ["The PR is ready with every CI job green."], "acceptance": ["CI is green per job."],
 "dispatcher_session": "coord-dp", "reports_to": "coord-engine"}
EOF
if section "deliver" "a unit whose target an entry point can't take"; then
start
put dispatch_topic w9
put coord/dispatch_check.json '{"verdict":"ok","topic":"w9"}'
koto context add "$SESS" brief_input.json --from-file "$T/brief-private.json" >/dev/null
# What pick_facts listed: the brief's unit is a form pick reads.
put coord/pick.json '{"scope":"roadmap","name":"vault","units":[{"unit":"Feature 9","number":9,"title":"the vault export"}]}'
rows '[]'
: >"$ST/niwa.log"
printf '[]\n' >"$ST/sessions.json"
tick --with-data '{"go":"dispatch"}'
DW_ERR=$( (cd "$W" && DC_ENTRY_POINTS="$RT" bash "$S/dispatch-worker.sh" --session "$SESS") 2>&1 >/dev/null)
DW_RC=$?
eq  "private target: dispatch-worker.sh refuses the brief (exit 1)" 1 "$DW_RC"
case "$DW_ERR" in
    *"/shirabe:deliver takes only public repositories, and repo is private; dispatch it to /shirabe:work-on instead"*)
        pass "private target: the refusal names the requirement and the alternative" ;;
    *) fail "private target: the refusal names the requirement and the alternative" "$DW_ERR" ;;
esac
case "$DW_ERR" in *acme/vault*) fail "private target: the refusal names the private repository" "$DW_ERR" ;;
    *) pass "private target: the refusal never names the private repository" ;; esac
eq  "private target: no holding was written" '[]' "$(cat "$ST/rows.json")"
eq  "private target: no request (and so no leg) was opened" 0 "$(requests w9)"
eq  "private target: no worker was launched" "" "$(cat "$ST/niwa.log")"
tick --with-data '{"dispatched":"sent","topic":"w9"}'
eq  "private target: sent can't leave dispatch without the holding" dispatch "$(at)"
# The shipped table: the same unit passes the check.
(cd "$W" && bash "$S/render-brief.sh" --input "$T/brief-private.json" --stdout >/dev/null)
eq  "private target: the shipped table's /deliver takes it" 0 "$?"
fi

# --- the request query's control ------------------------------------------------------------------

if section "deliver" "the request query's control"; then
#
# A unit no form of which pick listed, or a dispatch with no coord/pick.json,
# is refused before any leg, holding or launch: dispatch-worker_test.sh's
# "unit:" cases.
sed -e 's/"w9"/"w11"/g' -e 's/"Feature 9: the vault export"/"Feature 9 of ROADMAP-vault"/' -e 's|"acme/vault"|"acme/widgets"|' \
    "$T/brief-private.json" >"$T/brief-unit.json"
unit_dispatch() { # unit_dispatch <topic> <brief>: a fresh session at dispatch, then dispatch-worker.sh
    start
    put dispatch_topic "$1"
    put coord/dispatch_check.json "{\"verdict\":\"ok\",\"topic\":\"$1\"}"
    koto context add "$SESS" brief_input.json --from-file "$2" >/dev/null
    rows '[]'
    : >"$ST/niwa.log"
    printf '[]\n' >"$ST/sessions.json"
    tick --with-data '{"go":"dispatch"}'
}
# The control: the same query sees the request a dispatch past the check
# opens (the stand-in launch then fails), so the private target's zero above
# can fail.
sed -e 's/"w11"/"w13"/g' -e 's/"Feature 9 of ROADMAP-vault"/"Feature 9"/' "$T/brief-unit.json" >"$T/brief-unit3.json"
unit_dispatch w13 "$T/brief-unit3.json"
put coord/pick.json '{"scope":"roadmap","name":"vault","host":"acme/widgets","units":[{"unit":"Feature 9","number":9,"title":"the vault export"}]}'
(cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" >/dev/null 2>&1)
[ "$(requests w13)" -ge 1 ] && pass "control: a unit pick reads gets past the check and its request is seen" \
    || fail "control: a unit pick reads gets past the check and its request is seen" "$(requests w13)"
# The leg the dispatch opened is a key of the coordinator's own session (PRD
# R13), written through real koto; the stand-in launch failed, so it reads spent.
W13REQ=$( (cd "$W" && koto request list --coordinator-of-record coordinate-w13) | jq -r '.requests[0].request_id')
eq  "control: the dispatch wrote the leg's key, with its worker, marked spent by the failed launch" "w13 spent deliver.md" \
    "$(ctx "legs/$W13REQ/deliver" | jq -r '"\(.topic) \(.state) \(.templates | join(","))"')"
fi

# --- the leg path ----------------------------------------------------------------------------------

# A stand-in /scope, attached to a worker's leg and driven to its terminal.
mkdir -p "$T/tpl"
cat >"$T/tpl/scope.md" <<'EOF'
---
name: scope
version: "1.0"
description: a stand-in /scope for dispatch-path_engine_test.sh
initial_state: work
variables:
  TOPIC:
    required: true
states:
  work:
    accepts:
      finish:
        type: enum
        values: [go]
        required: true
    transitions:
      - target: done
        when:
          finish: go
  done:
    terminal: true
    result:
      outcome: scoped
      pr: https://github.com/acme/widgets/pull/7
---
## work
Stand-in.
## done
Done.
EOF
if section "coordinate deliver execute scope work-on" "the leg path"; then
REQ=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w1"}' \
    --requested-by coord --coordinator-of-record coordinate-w1 | jq -r .request_id)
REQ2=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w2"}' \
    --requested-by coord --coordinator-of-record coordinate-w2 | jq -r .request_id)
rows "[{\"worker\":\"w1\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ:scope\"},
       {\"worker\":\"w3\",\"dispatch_status\":\"dispatched\",\"return_path\":\"message\"}]"

start
kept "$REQ" scope w1
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "leg: an open leg holds at wait_leg" wait_leg "$(at)"
eq  "leg: the picked request is the worker's" "$REQ" "$(ctx wait_target | jq -r .request)"
tick --with-data '{"watch":"back"}'
eq  "leg: back returns to the hub while the leg is open" wait "$(at)"

(cd "$T" && koto init scope-w1 --template "$T/tpl/scope.md" --var TOPIC=w1 --koto-leg "$REQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "the stand-in worker attaches to its leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w1 --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"event":"leg"}'
eq  "leg: a promoted result goes through take_report to report_facts" report_facts "$(at)"
case "$(ctx worker_report)" in
    *"outcome scoped"*"pull request https://github.com/acme/widgets/pull/7"*) pass "leg: the leg's outcome and pull request are the report" ;;
    *) fail "leg: the leg's outcome and pull request are the report" "$(ctx worker_report)" ;;
esac
eq  "leg: report_source is leg" leg "$(ctx report_source)"
eq  "leg: report_topic is the worker" w1 "$(ctx report_topic)"

# The leg's key (PRD R13): the bound child recorded when the leg is picked,
# and the result with state taken written by wait_leg's own action, so a run
# stopped at take_report (here by a record that can't be read) already finds
# it there.
REQ5=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w5"}' \
    --requested-by coord --coordinator-of-record coordinate-w5 | jq -r .request_id)
SAVED_ROWS=$(cat "$ST/rows.json")
rows "[{\"worker\":\"w5\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ5:scope\"}]"
start
put "legs/$REQ5/scope" "{\"request\":\"$REQ5\",\"leg\":\"scope\",\"topic\":\"w5\",\"state\":\"open\",\"templates\":[\"scope.md\"],\"inputs\":{\"TOPIC\":\"w5\"}}"
kept "$REQ5" scope w5
(cd "$T" && koto init scope-w5 --template "$T/tpl/scope.md" --var TOPIC=w5 --koto-leg "$REQ5:scope" >/dev/null 2>"$T/child.err") ||
    fail "the second stand-in worker attaches to its leg" "$(cat "$T/child.err")"
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "legkey: an open leg holds at wait_leg" wait_leg "$(at)"
eq  "legkey: the pick recorded the bound child in the key, still open" "scope-w5 open" "$(ctx "legs/$REQ5/scope" | jq -r '"\(.child) \(.state)"')"
tick --with-data '{"watch":"back"}'
(cd "$T" && koto next scope-w5 --with-data '{"finish":"go"}' >/dev/null 2>&1)
: >"$ST/read.fail"
tick --with-data '{"event":"leg"}'
eq  "legkey: the run stops at take_report" take_report "$(at)"
eq  "legkey: the key already reads taken, with the result the worker promoted" "taken promoted scoped https://github.com/acme/widgets/pull/7" \
    "$(ctx "legs/$REQ5/scope" | jq -r '"\(.state) \(.result.source) \(.result.payload.outcome) \(.result.payload.pr)"')"
rm -f "$ST/read.fail"
rows "$SAVED_ROWS"

start
tick --with-data '{"go":"wait"}'
put taken_legs "$REQ:scope"
tick --with-data '{"event":"leg"}'
eq  "leg: a leg taken once isn't read again" wait "$(at)"

koto request resolve "$REQ2" scope --with-data '{"status":"success","summary":"hand-made","payload":{"outcome":"scoped"}}' >/dev/null 2>&1
rows "[{\"worker\":\"w2\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ2:scope\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "leg: an explicit result goes to leg_spent, never to take_report" leg_spent "$(at)"
eq  "leg: a consumed leg is marked for the next pick" yes "$(ctx leg_consumed)"

REQ4=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w7"}' \
    --requested-by coord --coordinator-of-record coordinate-w7 | jq -r .request_id)
koto request abandon-request "$REQ4" --rationale "the worker is gone" >/dev/null 2>&1
rows "[{\"worker\":\"w7\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ4:scope\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "leg: an abandoned leg goes to leg_spent" leg_spent "$(at)"

# A leg still open on a closed request can't resolve: it goes to surface once,
# and the next pick doesn't offer it again.
REQ6=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w10"}' \
    --requested-by coord --coordinator-of-record coordinate-w10 | jq -r .request_id)
koto request close "$REQ6" >/dev/null 2>&1
rows "[{\"worker\":\"w10\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ6:scope\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "leg: an open leg on a closed request goes to leg_spent" leg_spent "$(at)"
TARGET10=$(ctx wait_target)
start
tick --with-data '{"go":"wait"}'
put wait_target "$TARGET10"
put leg_consumed yes
tick --with-data '{"event":"leg"}'
eq  "leg: that leg isn't offered again" wait "$(at)"

# A leg the request doesn't have (the holding names the wrong leg) is missing.
rows "[{\"worker\":\"w1\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ:execute\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "leg: a missing leg goes to leg_spent" leg_spent "$(at)"

# While a leg is open, an override record can't stand in for its result.
REQ5=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w8"}' \
    --requested-by coord --coordinator-of-record coordinate-w8 | jq -r .request_id)
rows "[{\"worker\":\"w8\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ5:scope\"}]"
start
kept "$REQ5" scope w8
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
(cd "$W" && koto overrides record "$SESS" --gate leg_result --rationale "claim" >/dev/null 2>&1)
tick
eq  "leg: an override record can't stand in for an open leg's result" wait_leg "$(at)"

# The leg resolves between two ticks and the coordinator submits rescan: the
# gate takes the result on that evidence tick, where wait_leg's action doesn't
# run, so the mark has to come from the consuming edge.
(cd "$T" && koto init scope-w8 --template "$T/tpl/scope.md" --var TOPIC=w8 --koto-leg "$REQ5:scope" >/dev/null 2>&1)
(cd "$T" && koto next scope-w8 --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"watch":"rescan"}'
eq  "leg: a result taken on a rescan tick reaches report_facts" report_facts "$(at)"
eq  "leg: that edge marks the leg consumed" yes "$(ctx leg_consumed)"
TARGET8=$(ctx wait_target)
start
tick --with-data '{"go":"wait"}'
put wait_target "$TARGET8"
put leg_consumed yes
tick --with-data '{"event":"leg"}'
eq  "leg: a leg consumed on a rescan tick isn't read again" wait "$(at)"
case "$(ctx taken_legs)" in
    *"$REQ5:scope"*) pass "leg: the next pick marks it taken" ;;
    *) fail "leg: the next pick marks it taken" "$(ctx taken_legs)" ;;
esac
fi

# --- a leg result whose origin isn't confirmed ---------------------------------------------
#
# shirabe#2682. The coordinator's leg key keeps the launched worker's harness
# id (WID); a session under another id (OID) binds the leg and promotes. Its
# result doesn't reach take_report: wait_leg's leg_origin sends it to
# origin_hold with the same report, the hold records "not confirmed as the
# delegate's" once, and nothing lands until the owner answers. An accepted
# answer, once settled, lands it at report_facts with the status kept; a
# refused one abandons the request and goes to leg_spent. A key with no id
# holds the result as origin unchecked.
OID=0f1e2d3c4b5a6978
# answer <question> <text>: the owner answered <question> with <text>, a
# verified person's answer in effect.
answer() {
    mkdir -p "$ST/dec"
    jq -cn --arg t "$2" '{open:false, answer:{session:"sid-owner", id:"000000000009", outcome:"answered", text:$t}}' \
        >"$ST/dec/$(printf '%s' "$1" | tr / _).history.json"
    jq -cn '{decision:{decider:{kind:"person"}, reading:"verified"}}' >"$ST/dec/sid-owner_000000000009.json"
}
# foreign <request> <topic>: a session under OID binds the leg and promotes.
foreign() {
    (export CLAUDE_CODE_SESSION_ID=$OID; cd "$T" && koto init "scope-$2" --template "$T/tpl/scope.md" --var TOPIC="$2" --koto-leg "$1:scope" >/dev/null 2>"$T/child.err" &&
        koto next "scope-$2" --with-data '{"finish":"go"}' >/dev/null 2>&1) ||
        fail "origin: the other session binds $1" "$(cat "$T/child.err")"
}
if section "deliver execute scope work-on" "a leg result whose origin isn't confirmed"; then
export KOTO="$BIN/koto-dec"
: >"$ST/entries.log"
REQ60=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w60"}' \
    --requested-by coord --coordinator-of-record coordinate-w60 | jq -r .request_id)
rows "[{\"worker\":\"w60\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ60:scope\"}]"
foreign "$REQ60" w60
start
kept "$REQ60" scope w60
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "origin: a result another session promoted doesn't reach take_report" origin_hold "$(at)"
eq  "origin: the hold records not confirmed" "not_confirmed id_differs" "$(ctx origin_hold | jq -r '"\(.status) \(.reason)"')"
case "$(ctx worker_report)" in
    *"outcome scoped"*) pass "origin: the report is carried to the hold" ;;
    *) fail "origin: the report is carried to the hold" "$(ctx worker_report)" ;;
esac
eq  "origin: the leg is consumed" yes "$(ctx leg_consumed)"
eq  "origin: one record entry" 1 "$(grep -c . "$ST/entries.log" | tr -d ' ')"
case "$(cat "$ST/entries.log")" in
    *"w60"*"not confirmed as the delegate's"*) pass "origin: the entry names the worker and the phrase" ;;
    *) fail "origin: the entry names the worker and the phrase" "$(cat "$ST/entries.log")" ;;
esac
if grep -qE "$WID|$OID" "$ST/entries.log"; then fail "origin: no harness id in the entry" "$(cat "$ST/entries.log")"; else pass "origin: no harness id in the entry"; fi
tick
eq  "origin: no question yet, the hold holds" origin_hold "$(at)"
(cd "$W" && koto overrides record "$SESS" --gate origin_answer --rationale "claim" >/dev/null 2>&1)
tick
eq  "origin: an override record can't stand in for the owner's answer" origin_hold "$(at)"
tick --with-data '{"owner":"raised","question":"sid-coord/000000000003"}'
eq  "origin: raised keeps the hold" origin_hold "$(at)"
eq  "origin: the question is recorded" "sid-coord/000000000003" "$(ctx origin_question)"
eq  "origin: one entry after the re-entry" 1 "$(grep -c . "$ST/entries.log" | tr -d ' ')"
answer sid-coord/000000000003 accept
tick
eq  "origin: an answer not yet settled holds" origin_hold "$(at)"
(cd "$W" && bash "$S/origin-hold.sh" settle --session "$SESS" >/dev/null 2>"$T/settle.err")
eq  "origin: settle records the acceptance (exit 0)" 0 "$?"
tick
eq  "origin: an accepted result lands at report_facts" report_facts "$(at)"
eq  "origin: the leg key records the owner's acceptance" accept "$(ctx "legs/$REQ60/scope" | jq -r .origin_answer)"
eq  "origin: the status stays on the hold" not_confirmed "$(ctx origin_hold | jq -r .status)"

REQ61=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w61"}' \
    --requested-by coord --coordinator-of-record coordinate-w61 | jq -r .request_id)
rows "[{\"worker\":\"w61\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ61:scope\"}]"
foreign "$REQ61" w61
start
kept "$REQ61" scope w61
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "origin, refused: held" origin_hold "$(at)"
tick --with-data '{"owner":"raised","question":"sid-coord/000000000004"}'
answer sid-coord/000000000004 refuse
(cd "$W" && bash "$S/origin-hold.sh" settle --session "$SESS" >/dev/null 2>&1)
tick
eq  "origin, refused: goes to leg_spent" leg_spent "$(at)"
eq  "origin, refused: the report is cleared" "" "$(ctx worker_report)"
eq  "origin, refused: the request is closed" closed "$(koto request get "$REQ61" | jq -r '(.request // .) | .request_state')"
eq  "origin, refused: the result stays on koto's record" promoted "$(koto request get "$REQ61" | jq -r '(.request // .) | .legs.scope.result_source')"

REQ62=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w62"}' \
    --requested-by coord --coordinator-of-record coordinate-w62 | jq -r .request_id)
rows "[{\"worker\":\"w62\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ62:scope\"}]"
(cd "$T" && koto init scope-w62 --template "$T/tpl/scope.md" --var TOPIC=w62 --koto-leg "$REQ62:scope" >/dev/null 2>&1 &&
    koto next scope-w62 --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "origin, unchecked: a key with no identity holds the result" origin_hold "$(at)"
eq  "origin, unchecked: recorded as origin unchecked" "unchecked origin unchecked" "$(ctx origin_hold | jq -r '"\(.status) \(.phrase)"')"
unset KOTO
fi

# --- the twelve-slot leg text: the edge and report-source.sh agree --------------------------------------
#
# A stand-in worker promotes all eleven named result fields, with values that
# hold `;`, a newline and a slot label (`pull request`), plus successor_id.
# wait_leg's shipped edge renders worker_report; take_report's gate is the
# shipped report-source.sh, which admits a leg report only when its own jq
# builder makes the same bytes from koto's record of the leg. So reaching
# report_facts is the byte-identity check, and report-source.sh is also run
# by hand on the same session and a one-byte change to the text. successor_id
# has no slot and never reaches worker_report.
mkdir -p "$T/tpl-wide"
# Named scope.md, since the leg admits the template by its file name.
cat >"$T/tpl-wide/scope.md" <<'EOF'
---
name: scope
version: "1.0"
description: a stand-in worker that fills every leg result field
initial_state: work
variables:
  TOPIC:
    required: true
states:
  work:
    accepts:
      finish:
        type: enum
        values: [go]
        required: true
    transitions:
      - target: done
        when:
          finish: go
  done:
    terminal: true
    result:
      outcome: "ok; then"
      step: "2"
      reason: "a; pull request x\nnext line; artifact y"
      pr: https://github.com/acme/widgets/pull/8
      artifact: docs/a.md
      version: v1.2.3
      scope: roadmap
      host: acme/widgets
      record: https://github.com/acme/widgets/issues/5
      successor: coordinate-next
      successor_id: successor-id-w31-marker
---
## work
Stand-in.
## done
Done.
EOF
if section "deliver execute scope work-on" "the twelve-slot leg text"; then
REQW=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w31"}' \
    --requested-by coord --coordinator-of-record coordinate-w31 | jq -r .request_id)
rows "[{\"worker\":\"w31\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQW:scope\"}]"
(cd "$T" && koto init scope-w31 --template "$T/tpl-wide/scope.md" --var TOPIC=w31 --koto-leg "$REQW:scope" >/dev/null 2>"$T/child.err") ||
    fail "wide: the stand-in worker attaches to its leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w31 --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
kept "$REQW" scope w31
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "wide: report-source.sh admits the edge's text, so the two builders agree" report_facts "$(at)"
WANT_TEXT=$(printf 'leg result: status success; final state done; outcome ok; then; step 2; reason a; pull request x\nnext line; artifact y; pull request https://github.com/acme/widgets/pull/8; artifact docs/a.md; version v1.2.3; scope roadmap; host acme/widgets; record https://github.com/acme/widgets/issues/5; successor coordinate-next')
eq  "wide: the edge renders all twelve slots in order" "$WANT_TEXT" "$(ctx worker_report)"
case "$(ctx worker_report)" in
    *successor-id-w31-marker*) fail "wide: successor_id stays out of worker_report" "$(ctx worker_report)" ;;
    *) pass "wide: successor_id stays out of worker_report" ;;
esac
(cd "$W" && bash "$S/report-source.sh" --session "$SESS" >/dev/null 2>"$T/rs.err")
eq  "wide: report-source.sh run by hand admits the same text" 0 "$?"
put worker_report "$WANT_TEXT "
(cd "$W" && bash "$S/report-source.sh" --session "$SESS" >/dev/null 2>"$T/rs.err")
eq  "wide: one byte more and report-source.sh refuses it" 3 "$?"
fi

# --- a leg spent before the worker reported, replaced -----------------------------------------------
#
# A scope worker on w20's leg is cancelled before it reports. leg_spent: the
# coordinator puts the brief input back, runs dispatch-worker.sh --releg for
# real (koto's request store, the holding through the record stand-in), and
# submits replaced, which goes to record. The holding is on a new leg; the
# next wait picks it, and the worker's later result on it reaches
# report_facts.
cat >"$T/brief-w20.json" <<'EOF'
{"topic": "w20", "repo": "acme/widgets", "unit": "Feature 9",
 "entry_point": "scope", "entry_args": ["w20"], "run_mode": "--auto --intent=continue", "phase": "scoping-ahead",
 "authority": "You are working for the owner on acme/widgets.", "goal": "Feature 9 is scoped.",
 "checkpoints": ["The scoping PR is open."], "acceptance": ["A PLAN exists."],
 "dispatcher_session": "coord-dp"}
EOF
if section "scope" "a leg spent before the worker reported, replaced"; then
REQ20=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w20"}' \
    --requested-by coord --coordinator-of-record coordinate-w20 | jq -r .request_id)
# Cancelled by hand: an explicit result, which no session of the worker's
# promoted.
koto request resolve "$REQ20" scope --with-data '{"status":"failure","summary":"cancelled: the target moved","payload":{"outcome":"cancelled"}}' >/dev/null 2>&1
rows "[{\"worker\":\"w20\",\"unit\":\"Feature 9\",\"entry_point\":\"scope\",\"mode\":\"--auto --intent=continue\",\"phase\":\"scoping-ahead\",
       \"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ20:scope\",\"repo\":\"acme/widgets\",\"branch\":\"\",
       \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"\"}]"
printf '[{"name":"x","path":"/p","session_name":"w20-0123abcd"}]\n' >"$ST/sessions.json"
: >"$ST/niwa.log"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "releg: a cancelled leg goes to leg_spent" leg_spent "$(at)"
eq  "releg: report_topic names the worker" w20 "$(ctx report_topic)"
koto context add "$SESS" brief_input.json --from-file "$T/brief-w20.json" >/dev/null
( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg >"$T/releg.out" 2>"$T/releg.err" )
eq  "releg: dispatch-worker.sh --releg replaces the leg (exit 0)" 0 "$?"
NEWRP=$(jq -r '.[] | select(.worker == "w20") | .return_path' "$ST/rows.json")
NEWREQ=${NEWRP#leg }; NEWREQ=${NEWREQ%%:*}
case "$NEWRP" in
    "leg $REQ20:scope") fail "releg: the holding is on a new leg" "$NEWRP" ;;
    "leg "*":scope") pass "releg: the holding is on a new leg" ;;
    *) fail "releg: the holding is on a new leg" "$NEWRP $(cat "$T/releg.err")" ;;
esac
grep -q "^leg=$NEWREQ:scope$" "$T/releg.out" && pass "releg: the new leg is printed for the brief" || fail "releg: the new leg is printed" "$(cat "$T/releg.out")"
eq  "releg: the worker is not launched again" "" "$(grep dispatch "$ST/niwa.log" 2>/dev/null)"
eq  "releg: the holding is the same, still dispatched" dispatched "$(jq -r '.[] | select(.worker == "w20") | .dispatch_status' "$ST/rows.json")"
tick --with-data '{"move":"replaced","topic":"w20"}'
eq  "releg: replaced goes to record" record "$(at)"
start
kept "$NEWREQ" scope w20
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "releg: the next wait reads the new leg" "$NEWREQ" "$(ctx wait_target | jq -r .request)"
(cd "$T" && koto init scope-w20 --template "$T/tpl/scope.md" --var TOPIC=w20 --koto-leg "$NEWREQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "releg: the worker attaches to the new leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w20 --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"watch":"rescan"}'
eq  "releg: the worker's later result arrives on the new leg" report_facts "$(at)"
eq  "releg: the report is w20's" w20 "$(ctx report_topic)"
fi

# --- a live worker's open leg, replaced; and a leg opened by hand -----------------------------------
#
# shirabe#3091. w21's worker is live and bound to its leg, and needs a fresh
# run. dispatch-worker.sh --releg --live, for real, abandons the open request
# and opens a new leg whose key carries the worker's identity from the old
# one's. The old run then ends and its result lands nowhere; the worker's
# fresh run binds the new leg and its result is confirmed as its own, with no
# question for the owner. Another session's result on such a leg still stops
# at origin_hold. On a leg opened by hand, whose key keeps no identity, the
# worker's own result stops there too, and --live refuses to replace the leg.
live_row() { # live_row <topic> <request>: a dispatched /scope holding that keeps WID's identity
    rows "[{\"worker\":\"$1\",\"unit\":\"Feature 9\",\"entry_point\":\"scope\",\"mode\":\"--auto --intent=continue\",\"phase\":\"scoping-ahead\",
           \"dispatch_status\":\"dispatched\",\"return_path\":\"leg $2:scope\",\"repo\":\"acme/widgets\",\"branch\":\"\",
           \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"\",
           \"identity\":{\"session_id\":\"$WID\",\"dispatch_id\":\"disp-$1\"}}]"
    printf '[{"name":"x","path":"/p","session_name":"%s-0123abcd","dispatch_id":"disp-%s"}]\n' "$1" "$1" >"$ST/sessions.json"
}
try_live() { # try_live <topic>: a real --releg --live, its output in releg.out and releg.err
    sed "s/\"w20\"/\"$1\"/g" "$T/brief-w20.json" >"$T/brief-$1.json"
    koto context add "$SESS" brief_input.json --from-file "$T/brief-$1.json" >/dev/null
    ( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg --live >"$T/releg.out" 2>"$T/releg.err" )
}
releg_live() { # releg_live <topic>: the key of live_row's leg holds WID; sets NEWREQ from a real --releg --live
    kept "$(jq -r '.[0].return_path | ltrimstr("leg ") | split(":")[0]' "$ST/rows.json")" scope "$1"
    try_live "$1"
    eq  "live [$1]: dispatch-worker.sh --releg --live opens a new leg (exit 0)" 0 "$?"
    NEWREQ=$(sed -n 's/^leg=\(.*\):scope$/\1/p' "$T/releg.out")
    [ -n "$NEWREQ" ] || fail "live [$1]: the new leg is printed" "$(cat "$T/releg.out" "$T/releg.err")"
}
if section "scope" "a live worker's open leg, replaced (shirabe#3091)"; then
REQ21=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w21"}' \
    --requested-by coord --coordinator-of-record coordinate-w21 | jq -r .request_id)
live_row w21 "$REQ21"
(cd "$T" && koto init scope-w21 --template "$T/tpl/scope.md" --var TOPIC=w21 --koto-leg "$REQ21:scope" >/dev/null 2>"$T/child.err") ||
    fail "live: the worker's first run binds its leg" "$(cat "$T/child.err")"
start
put report_topic w99
releg_live w21
eq  "live: the old leg is abandoned" abandoned "$(koto request get "$REQ21" | jq -r '(.request // .) | .legs.scope.disposition')"
eq  "live: the holding is on the new leg" "leg $NEWREQ:scope" "$(jq -r '.[] | select(.worker == "w21") | .return_path' "$ST/rows.json")"
# The old run ends after its leg went.
(cd "$T" && koto next scope-w21 --with-data '{"finish":"go"}' >/dev/null 2>&1)
eq  "live: a result after the abandon doesn't land" abandoned "$(koto request get "$REQ21" | jq -r '(.request // .) | .legs.scope.disposition')"
(cd "$T" && koto init scope-w21-b --template "$T/tpl/scope.md" --var TOPIC=w21 --koto-leg "$NEWREQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "live: the worker's fresh run binds the new leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w21-b --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "live: the worker's result on the new leg lands, no question asked" report_facts "$(at)"
eq  "live: ... confirmed as its own" origin=confirmed "$(cd "$W" && bash "$S/leg-origin.sh" "$SESS" "$NEWREQ:scope" 2>/dev/null)"

# The brief's order, with the old run still going and the one session name
# /scope's opener uses: cancel the old run, then open on the new leg.
REQ26=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w26"}' \
    --requested-by coord --coordinator-of-record coordinate-w26 | jq -r .request_id)
live_row w26 "$REQ26"
(cd "$T" && koto init scope-w26 --template "$T/tpl/scope.md" --var TOPIC=w26 --koto-leg "$REQ26:scope" >/dev/null 2>"$T/child.err") ||
    fail "live, same name: the worker's first run binds its leg" "$(cat "$T/child.err")"
start
releg_live w26
(cd "$T" && koto cancel scope-w26 >/dev/null 2>"$T/child.err") ||
    fail "live, same name: the old run is cancelled" "$(cat "$T/child.err")"
eq  "live, same name: the cancelled run puts nothing on the new leg" open "$(koto request get "$NEWREQ" | jq -r '(.request // .) | .legs.scope.disposition')"
(cd "$T" && koto init scope-w26 --template "$T/tpl/scope.md" --var TOPIC=w26 --attach-live --replace-terminal --koto-leg "$NEWREQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "live, same name: the fresh run binds the new leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w26 --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "live, same name: the fresh run's result lands, no question asked" report_facts "$(at)"
eq  "live, same name: ... confirmed as the worker's own" origin=confirmed "$(cd "$W" && bash "$S/leg-origin.sh" "$SESS" "$NEWREQ:scope" 2>/dev/null)"

# The same, with a child of the old run still going, as /execute's steps can
# be, and a child of that one. koto refuses the replace while either is going
# and writes the refusal on the leg it was given (a spare one here), so the
# brief has both cancelled first. A cancel prints only the direct children, so
# its output alone doesn't show the worker every run still going.
REQ27=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w27"}' \
    --requested-by coord --coordinator-of-record coordinate-w27 | jq -r .request_id)
SPARE27=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w27"}' \
    --requested-by coord --coordinator-of-record coordinate-w27-spare | jq -r .request_id)
live_row w27 "$REQ27"
(cd "$T" && koto init scope-w27 --template "$T/tpl/scope.md" --var TOPIC=w27 --koto-leg "$REQ27:scope" >/dev/null 2>"$T/child.err" &&
    koto init scope-w27.step --parent scope-w27 --template "$T/tpl/scope.md" --var TOPIC=w27 >/dev/null 2>"$T/child.err" &&
    koto init scope-w27.step.sub --parent scope-w27.step --template "$T/tpl/scope.md" --var TOPIC=w27 >/dev/null 2>"$T/child.err") ||
    fail "live, child running: the first run, its child and that one's child start" "$(cat "$T/child.err")"
start
releg_live w27
eq  "live, child running: cancelling the old run prints its direct child only" scope-w27.step \
    "$(cd "$T" && koto cancel scope-w27 2>/dev/null | jq -r '.children[].name')"
eq  "live, child running: ... and cancelling that one prints the next" scope-w27.step.sub \
    "$(cd "$T" && koto cancel scope-w27.step 2>/dev/null | jq -r '.children[].name')"
eq  "live, child running: koto refuses the replace over a run two levels down" "replace_held_live scope-w27.step.sub" \
    "$(cd "$T" && koto init scope-w27 --template "$T/tpl/scope.md" --var TOPIC=w27 --attach-live --replace-terminal --koto-leg "$SPARE27:scope" 2>/dev/null | jq -r '"\(.code) \(.live | join(","))"')"
eq  "live, child running: ... and the refusal uses up the leg it named" "resolved refused" \
    "$(koto request get "$SPARE27" | jq -r '(.request // .) | .legs.scope | "\(.disposition) \(.result_source)"')"
(cd "$T" && koto cancel scope-w27.step.sub >/dev/null 2>"$T/child.err" &&
    koto init scope-w27 --template "$T/tpl/scope.md" --var TOPIC=w27 --attach-live --replace-terminal --koto-leg "$NEWREQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "live, child running: with both cancelled too, the fresh run binds the new leg" "$(cat "$T/child.err")"
(cd "$T" && koto next scope-w27 --with-data '{"finish":"go"}' >/dev/null 2>&1)
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "live, child running: the fresh run's result lands" report_facts "$(at)"

# The same when the old run ended by itself: koto cancels it no more and
# prints no children, but `koto workflows --children` still lists them, at
# each level, and lists a cancelled run's too. That is what the brief names.
REQ28=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w28"}' \
    --requested-by coord --coordinator-of-record coordinate-w28 | jq -r .request_id)
live_row w28 "$REQ28"
(cd "$T" && koto init scope-w28 --template "$T/tpl/scope.md" --var TOPIC=w28 --koto-leg "$REQ28:scope" >/dev/null 2>"$T/child.err" &&
    koto init scope-w28.step --parent scope-w28 --template "$T/tpl/scope.md" --var TOPIC=w28 >/dev/null 2>"$T/child.err" &&
    koto init scope-w28.step.sub --parent scope-w28.step --template "$T/tpl/scope.md" --var TOPIC=w28 >/dev/null 2>"$T/child.err") ||
    fail "live, old run ended: the first run, its child and that one's child start" "$(cat "$T/child.err")"
start
releg_live w28
(cd "$T" && koto next scope-w28 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
eq  "live, old run ended: koto cancels it no more and names no children" "" \
    "$(cd "$T" && koto cancel scope-w28 2>/dev/null | jq -r '.children[]?.name')"
eq  "live, old run ended: koto still lists its child" scope-w28.step \
    "$(cd "$T" && koto workflows --children scope-w28 | jq -r '.[].name')"
(cd "$T" && koto cancel scope-w28.step >/dev/null 2>"$T/child.err") ||
    fail "live, old run ended: its child is cancelled" "$(cat "$T/child.err")"
eq  "live, old run ended: ... and a cancelled one's child" scope-w28.step.sub \
    "$(cd "$T" && koto workflows --children scope-w28.step | jq -r '.[].name')"
(cd "$T" && koto cancel scope-w28.step.sub >/dev/null 2>"$T/child.err" &&
    koto init scope-w28 --template "$T/tpl/scope.md" --var TOPIC=w28 --attach-live --replace-terminal --koto-leg "$NEWREQ:scope" >/dev/null 2>"$T/child.err") ||
    fail "live, old run ended: with both cancelled, the fresh run binds the new leg" "$(cat "$T/child.err")"
eq  "live, old run ended: ... which it holds open" "open scope-w28" \
    "$(koto request get "$NEWREQ" | jq -r '(.request // .) | .legs.scope | "\(.disposition) \(.bound_child)"')"

REQ22=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w22"}' \
    --requested-by coord --coordinator-of-record coordinate-w22 | jq -r .request_id)
live_row w22 "$REQ22"
start
releg_live w22
foreign "$NEWREQ" w22
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "live: another session's result on the new leg stops at origin_hold" origin_hold "$(at)"
eq  "live: ... not confirmed" "not_confirmed id_differs" "$(ctx origin_hold | jq -r '"\(.status) \(.reason)"')"

# A leg opened by hand: koto request create and the return path, no key.
REQ23=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w23"}' \
    --requested-by coord --coordinator-of-record coord-by-hand | jq -r .request_id)
live_row w23 "$REQ23"
(cd "$T" && koto init scope-w23 --template "$T/tpl/scope.md" --var TOPIC=w23 --koto-leg "$REQ23:scope" >/dev/null 2>&1 &&
    koto next scope-w23 --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "by hand: the worker's own result stops at origin_hold" origin_hold "$(at)"
eq  "by hand: ... its origin unchecked" "unchecked " "$(ctx origin_hold | jq -r '"\(.status) \(.reason)"')"

# One still open isn't replaced: nothing says whose the holding's id is.
REQ25=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w25"}' \
    --requested-by coord --coordinator-of-record coord-by-hand | jq -r .request_id)
live_row w25 "$REQ25"
start
try_live w25
eq  "by hand: --releg --live refuses it (exit 9)" 9 "$?"
grep -q "opened by hand" "$T/releg.err" && pass "by hand: ... saying why" || fail "by hand: ... saying why" "$(cat "$T/releg.err")"
eq  "by hand: ... the leg is still open and the holding on it" "open leg $REQ25:scope" \
    "$(koto request get "$REQ25" | jq -r '(.request // .) | .legs.scope.disposition') $(jq -r '.[0].return_path' "$ST/rows.json")"
fi

# --- a /work-on worker re-briefed for a fix, onto a fix round on a new leg ---------------------
#
# shirabe#2675. A /work-on worker on w40's leg reports through it and its run
# sits at done. The coordinator classifies the report needs_fix and runs
# dispatch-worker.sh --rebrief for real: the spent request is abandoned, a new
# one is opened for /work-on and the brief names the fix round that binds it.
# The worker runs the shipped fix-round.sh with that leg, which keeps the
# verdicts its run was given; the round reaches done and records its review
# round with the shipped review-round.sh. The next wait reads the new leg, and
# the land step's evidence read (board-lib.sh bl_review_evidence) finds the
# round in the fix round's session.
mkdir -p "$T/tpl-wo"
cat >"$T/tpl-wo/work-on.md" <<'EOF'
---
name: work-on
version: "1.0"
description: a stand-in /work-on for dispatch-path_engine_test.sh
initial_state: work
variables:
  ISSUE_NUMBER:
    required: false
  ARTIFACT_PREFIX:
    required: true
  PLUGIN_ROOT:
    required: true
  FIX_REPORT:
    required: false
states:
  work:
    accepts:
      finish:
        type: enum
        values: [go]
        required: true
    transitions:
      - target: done
        when:
          finish: go
  done:
    terminal: true
    result:
      pr: https://github.com/acme/widgets/pull/40
---
## work
Stand-in.
## done
Done.
EOF
cat >"$T/brief-w40.json" <<'EOF'
{"topic": "w40", "repo": "acme/widgets", "unit": "Feature 40",
 "entry_point": "work-on", "entry_args": ["#40"], "run_mode": "--auto", "phase": "executing",
 "authority": "You are working for the owner on acme/widgets.", "goal": "Issue 40 is fixed, and the missing test is added.",
 "checkpoints": ["The pull request is ready."], "acceptance": ["The test fails on main."],
 "dispatcher_session": "coord-dp"}
EOF
if section "work-on" "a /work-on worker re-briefed for a fix takes a fix round onto a new leg"; then
REQ40=$(koto request create --with-data '{"legs":[{"name":"work-on","role":"work-on","template":"work-on.md","inputs":{}}]}' \
    --requested-by coord --coordinator-of-record coordinate-w40 | jq -r .request_id)
rows "[{\"worker\":\"w40\",\"unit\":\"Feature 40\",\"entry_point\":\"work-on\",\"mode\":\"--auto\",\"phase\":\"executing\",
       \"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ40:work-on\",\"repo\":\"acme/widgets\",\"branch\":\"\",
       \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"[#40](https://github.com/acme/widgets/pull/40)\"}]"
printf '[{"name":"x","path":"/p","session_name":"w40-0123abcd"}]\n' >"$ST/sessions.json"
: >"$ST/niwa.log"
# The worker's checkout: fix-round.sh records the round's base from HEAD.
WR="$T/w40-repo"
git init -q "$WR" && git -C "$WR" commit -q --allow-empty -m base
HEAD40=$(git -C "$WR" rev-parse HEAD)
(cd "$WR" && koto init issue_40 --template "$T/tpl-wo/work-on.md" --var ISSUE_NUMBER=40 --var ARTIFACT_PREFIX=issue_40 \
    --var PLUGIN_ROOT=/nowhere --koto-leg "$REQ40:work-on" >/dev/null 2>"$T/child.err") ||
    fail "fix round: the worker's run binds its leg" "$(cat "$T/child.err")"
# The verdicts its panels gave, which the fix round inherits.
jq -nc --arg h "$HEAD40" '{rev: 1, seats: {"review/architect": {verdict: "pass", judged_at: $h, ac_sha: "a"}},
    findings: {}, history: [{panel: "review", round: 1, head: $h, rev: 1}]}' >"$T/ledger40.json"
(cd "$WR" && koto context add issue_40 verdict_ledger.json --from-file "$T/ledger40.json" >/dev/null)
(cd "$WR" && koto next issue_40 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
kept "$REQ40" work-on w40
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "fix round: the worker's report reaches report_facts through its leg" report_facts "$(at)"
eq  "fix round: report_topic is the worker" w40 "$(ctx report_topic)"
# classify_report says needs_fix; at rebrief the coordinator puts the brief
# input back with what the review found, and re-briefs.
koto context add "$SESS" brief_input.json --from-file "$T/brief-w40.json" >/dev/null
( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --rebrief >"$T/rebrief.out" 2>"$T/rebrief.err" )
eq  "fix round: dispatch-worker.sh --rebrief re-legs the /work-on worker (exit 0)" 0 "$?"
NEWRP=$(jq -r '.[] | select(.worker == "w40") | .return_path' "$ST/rows.json")
NEWREQ=${NEWRP#leg }; NEWREQ=${NEWREQ%%:*}
case "$NEWRP" in
    "leg $REQ40:work-on") fail "fix round: the holding is on a new leg" "$NEWRP" ;;
    "leg "*":work-on") pass "fix round: the holding is on a new leg" ;;
    *) fail "fix round: the holding is on a new leg" "$NEWRP $(cat "$T/rebrief.err")" ;;
esac
grep -q "^leg=$NEWREQ:work-on$" "$T/rebrief.out" && pass "fix round: the new leg is printed" || fail "fix round: the new leg is printed" "$(cat "$T/rebrief.out")"
eq  "fix round: the new request is the only one open under the topic" "$NEWREQ" \
    "$( (cd "$W" && koto request list --coordinator-of-record coordinate-w40 --state open) | jq -r '[.requests[].request_id] | join(" ")')"
BRIEF40=$(sed -n 's/^brief=//p' "$T/rebrief.out")
# shellcheck disable=SC2016 # the worker's ${CLAUDE_PLUGIN_ROOT}, matched literally
grep -qF -- "fix-round.sh start --from <your run> --koto-leg $NEWREQ:work-on --fix-report <the finding>" "$BRIEF40" \
    && pass "fix round: the brief names the fix round on the new leg" \
    || fail "fix round: the brief names the fix round on the new leg" "$(cat "$BRIEF40" 2>/dev/null)"
# The worker follows the brief: its run is at done, so it starts the round.
OUT=$(cd "$WR" && FIX_ROUND_TEMPLATE="$T/tpl-wo/work-on.md" bash "$HERE/../../work-on/scripts/fix-round.sh" \
    start --from issue_40 --koto-leg "$NEWREQ:work-on" --fix-report "review asked for a missing test" 2>"$T/fr.err")
eq  "fix round: fix-round.sh starts the round on the new leg, inheriting the verdicts" \
    "$(printf 'session=issue_40-fix-1\nround=1\ninherited=issue_40')" "$OUT"
eq  "fix round: koto binds the new leg to the round" issue_40-fix-1 \
    "$( (cd "$W" && koto request get "$NEWREQ") | jq -r '(.request // .) | .legs["work-on"].bound_child // ""')"
ROUND40=$(jq -nc --arg h "$HEAD40" '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-f1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-f2", verdict: "pass"},
    {seat: "pragmatic", model: "sonnet", run: "agent-f3", verdict: "pass"}]}')
(cd "$WR" && printf '%s\n' "$ROUND40" | bash "$HERE/review-round.sh" record --session issue_40-fix-1 - >/dev/null 2>"$T/rr.err") ||
    fail "fix round: the round records its review round" "$(cat "$T/rr.err")"
(cd "$WR" && koto next issue_40-fix-1 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
kept "$NEWREQ" work-on w40
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "fix round: the next wait reads the new leg" "$NEWREQ" "$(ctx wait_target | jq -r .request)"
eq  "fix round: the round's result arrives on the new leg" report_facts "$(at)"
eq  "fix round: the report is w40's" w40 "$(ctx report_topic)"
# The land step's evidence read, over the shipped scripts and the record
# stand-in: the round is read from the session koto bound to the new leg.
LANDLIB="$T/landlib"
rm -rf "$LANDLIB"; mkdir -p "$LANDLIB"
for f in "$HERE"/*; do ln -s "$f" "$LANDLIB/"; done
rm -f "$LANDLIB/state-holding.sh"; cp "$S/state-holding.sh" "$LANDLIB/state-holding.sh"
EV=$(cd "$W" && HERE=$LANDLIB PROG=land-round KOTO_BIN=koto bash -c '. "$HERE/board-lib.sh"; bl_review_evidence "$1" acme/widgets 40' _ "$SESS" 2>"$T/land.err")
eq  "fix round: the land step reads the round from the fix round's session" "session issue_40-fix-1 ok" \
    "$(jq -r '"\(.source) \(.session) \(.status)"' <<<"$EV" 2>/dev/null)"
fi

if section "work-on" "the re-brief's leg names its worker, and the shipped work-on template's round binds it"; then
# The re-brief writes the session bound to the spent leg into the new request
# as owner_run (shirabe#2731). Another worker's run is refused the leg before
# any bind, and the owner's round, started from the shipped work-on.md rather
# than a stand-in, is the session koto binds to it.
REQ41=$(koto request create --with-data '{"legs":[{"name":"work-on","role":"work-on","template":"work-on.md","inputs":{}}]}' \
    --requested-by coord --coordinator-of-record coordinate-w41 | jq -r .request_id)
rows "[{\"worker\":\"w41\",\"unit\":\"Feature 41\",\"entry_point\":\"work-on\",\"mode\":\"--auto\",\"phase\":\"executing\",
       \"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ41:work-on\",\"repo\":\"acme/widgets\",\"branch\":\"\",
       \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"[#41](https://github.com/acme/widgets/pull/41)\"}]"
printf '[{"name":"x","path":"/p","session_name":"w41-0123abcd"}]\n' >"$ST/sessions.json"
: >"$ST/niwa.log"
WR41="$T/w41-repo"
git init -q "$WR41" && git -C "$WR41" commit -q --allow-empty -m base
(cd "$WR41" && koto init issue_41 --template "$T/tpl-wo/work-on.md" --var ISSUE_NUMBER=41 --var ARTIFACT_PREFIX=issue_41 \
    --var PLUGIN_ROOT=/nowhere --koto-leg "$REQ41:work-on" >/dev/null 2>"$T/child.err") ||
    fail "owned leg: the worker's run binds its leg" "$(cat "$T/child.err")"
(cd "$WR41" && koto next issue_41 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
# Another worker's run, finished in the same checkout.
(cd "$WR41" && koto init issue_42 --template "$T/tpl-wo/work-on.md" --var ISSUE_NUMBER=42 --var ARTIFACT_PREFIX=issue_42 \
    --var PLUGIN_ROOT=/nowhere >/dev/null 2>&1 && koto next issue_42 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
kept "$REQ41" work-on w41
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "owned leg: the worker's report reaches report_facts through its leg" report_facts "$(at)"
jq '.topic = "w41" | .unit = "Feature 41" | .entry_args = ["#41"]' "$T/brief-w40.json" >"$T/brief-w41.json"
koto context add "$SESS" brief_input.json --from-file "$T/brief-w41.json" >/dev/null
( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --rebrief >"$T/rebrief41.out" 2>"$T/rebrief41.err" )
eq  "owned leg: dispatch-worker.sh --rebrief re-legs the worker (exit 0)" 0 "$?"
NEW41=$(sed -n 's/^leg=//p' "$T/rebrief41.out"); NEW41=${NEW41%%:*}
eq  "owned leg: the new request names the worker's run as its owner" issue_41 \
    "$( (cd "$W" && koto request get "$NEW41") | jq -r '(.request // .) | .inputs.owner_run // ""')"
OUT=$(cd "$WR41" && bash "$HERE/../../work-on/scripts/fix-round.sh" start --from issue_42 --koto-leg "$NEW41:work-on" 2>"$T/fr42.err")
eq  "owned leg: another worker's round is refused the leg" refused=wrong-owner "$OUT"
eq  "owned leg: and the leg stays unbound" "" \
    "$( (cd "$W" && koto request get "$NEW41") | jq -r '(.request // .) | .legs["work-on"].bound_child // ""')"
OUT=$(cd "$WR41" && bash "$HERE/../../work-on/scripts/fix-round.sh" start --from issue_41 --koto-leg "$NEW41:work-on" \
    --fix-report "review asked for a missing test" 2>"$T/fr41.err")
eq  "owned leg: the owner's round starts from the shipped work-on template" \
    "$(printf 'session=issue_41-fix-1\nround=1\ninherited=none')" "$OUT"
eq  "owned leg: koto binds the leg to that round" issue_41-fix-1 \
    "$( (cd "$W" && koto request get "$NEW41") | jq -r '(.request // .) | .legs["work-on"].bound_child // ""')"
# The stand-in's first state is `work`; only the shipped template starts at entry.
eq  "owned leg: the round is a shipped work-on session at its entry" entry \
    "$(cd "$WR41" && koto status issue_41-fix-1 | jq -r '.current_state')"
fi

if section "" "/explore, /decision and /release answer their legs at the close"; then
# shirabe#2680: a worker on one of the three skills that run the shared
# skill-session.md opens its session through the shipped skill-session.sh with
# the leg its brief names, and closes with its result. The template's
# leg_result_fields gate (scripts/skill-result.sh) refuses a close missing the
# field the outcome needs, leaving the leg open, and the wait holds; the close
# that names it promotes the result, and the wait takes it through take_report
# to report_facts with no message, the leg's fields in the report.
SS="$HERE/../../../scripts/skill-session.sh"
n=50
for leg in "explore spike-report artifact docs/spikes/SPIKE-q.md" \
           "decision confirmed artifact decision-q:work/report.md" \
           "release published version v0.25.0"; do
    set -- $leg
    skill=$1 outcome=$2 field=$3 value=$4
    n=$((n + 1))
    REQS=$(koto request create --with-data "{\"legs\":[{\"name\":\"$skill\",\"role\":\"$skill\",\"template\":\"skill-session.md\",\"inputs\":{}}]}" \
        --requested-by coord --coordinator-of-record "coordinate-w$n" | jq -r .request_id)
    rows "[{\"worker\":\"w$n\",\"entry_point\":\"$skill\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQS:$skill\"}]"
    WR="$T/w$n-repo"
    git init -q -b main "$WR" && git -C "$WR" commit -q --allow-empty -m base
    (cd "$WR" && bash "$SS" open "$skill" "q$n" --koto-leg "$REQS:$skill" >"$T/ss-open.out" 2>&1) ||
        fail "$skill: the worker's session binds its leg" "$(cat "$T/ss-open.out")"
    (cd "$WR" && bash "$SS" close "$skill-q$n" done --outcome "$outcome" --reason "the run ended there" >"$T/ss-close.out" 2>&1)
    eq  "$skill: a close without its $field is refused" "refused=leg_result_fields" "$(head -1 "$T/ss-close.out")"
    start
    kept "$REQS" "$skill" "w$n"
    tick --with-data '{"go":"wait"}'
    tick --with-data '{"event":"leg"}'
    eq  "$skill: the refused close leaves the leg open, and the wait holds" wait_leg "$(at)"
    tick --with-data '{"watch":"back"}'
    (cd "$WR" && bash "$SS" close "$skill-q$n" done --outcome "$outcome" "--$field" "$value" --reason "the run ended there" >"$T/ss-close.out" 2>&1)
    eq  "$skill: the close with its $field goes through" "closed=done" "$(head -1 "$T/ss-close.out")"
    tick --with-data '{"event":"leg"}'
    eq  "$skill: the result reaches report_facts with no message" report_facts "$(at)"
    eq  "$skill: report_source is leg" leg "$(ctx report_source)"
    case "$(ctx worker_report)" in
        *"final state done; outcome $outcome;"*"$field $value;"*) pass "$skill: the report carries the outcome and the $field" ;;
        *) fail "$skill: the report carries the outcome and the $field" "$(ctx worker_report)" ;;
    esac
done
fi

if section "deliver execute scope work-on" "leg_spent: surface"; then
REQ21=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w21"}' \
    --requested-by coord --coordinator-of-record coordinate-w21 | jq -r .request_id)
koto request abandon-request "$REQ21" --rationale "the worker is gone" >/dev/null 2>&1
rows "[{\"worker\":\"w21\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ21:scope\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
tick --with-data '{"move":"surface"}'
eq  "leg_spent: surface goes to the human" surface "$(at)"
fi

# --- progress from a leg-bound worker ----------------------------------------------------------------

if section "deliver execute scope work-on" "progress from a leg-bound worker"; then
REQ30=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w30"}' \
    --requested-by coord --coordinator-of-record coordinate-w30 | jq -r .request_id)
rows "[{\"worker\":\"w30\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ30:scope\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"progress","unit":"w30","report":"Checkpoint 1 reached."}'
eq  "progress, leg: a leg-bound worker's progress passes take_report" report_facts "$(at)"
eq  "progress, leg: as progress, not as its result" progress "$(ctx report_source)"
eq  "progress, leg: its leg is still open" open "$(koto request get "$REQ30" | jq -r '(.request // .) | .legs.scope.disposition')"
(cd "$T" && koto init scope-w30 --template "$T/tpl/scope.md" --var TOPIC=w30 --koto-leg "$REQ30:scope" >/dev/null 2>&1)
(cd "$T" && koto next scope-w30 --with-data '{"finish":"go"}' >/dev/null 2>&1)
start
kept "$REQ30" scope w30
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "progress, leg: the leg's later result arrives through wait_leg" report_facts "$(at)"
eq  "progress, leg: as the leg's result" leg "$(ctx report_source)"
start
rows '[]'
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"progress","unit":"nobody","report":"Checkpoint 1 reached."}'
eq  "progress: from a topic with no holding goes back to wait" wait "$(at)"
fi

# --- a nested coordinator on a leg (shirabe#2681) ------------------------------------------------
#
# A /coordinate worker answers the `coordinate` leg. Its stand-in is the
# shipped terminals done_stopped and done_succeeded, cut from coordinate.md
# unchanged, behind one state that closes the way the hub's `end` does: to
# done_succeeded when coord/successor_id is kept, else to done_stopped. So the
# result a parent reads is the one the shipped terminals render.
{
    cat <<'EOF'
---
name: coordinate
version: "1.0"
description: a stand-in nested coordinator for dispatch-path_engine_test.sh
initial_state: work
variables:
  SCOPE:
    required: true
  HOST_REPO:
    required: true
states:
  work:
    accepts:
      finish:
        type: enum
        values: [end]
        required: true
    gates:
      successor_kept:
        type: context-exists
        key: coord/successor_id
        overridable: false
    transitions:
      - target: done_stopped
        when:
          finish: end
          gates.successor_kept.exists: false
        context_assignments:
          outcome: stopped
      - target: done_succeeded
        when:
          finish: end
          gates.successor_kept.exists: true
        context_assignments:
          outcome: handed_over
EOF
    block done_stopped
    echo
    block done_succeeded
    printf -- '---\n## work\nStand-in.\n## done_stopped\nStopped.\n## done_succeeded\nHanded over.\n'
} >"$T/tpl/coordinate.md"
# nested <session> <request>: a nested coordinator bound to the request's
# coordinate leg, its record found.
nested() {
    (cd "$T" && koto init "$1" --template "$T/tpl/coordinate.md" --var SCOPE=docs/roadmaps/ROADMAP-sub.md \
        --var HOST_REPO=acme/widgets --koto-leg "$2:coordinate" >/dev/null 2>"$T/child.err") ||
        fail "nested: $1 binds to $2's coordinate leg" "$(cat "$T/child.err")"
    printf '%s' "$1" | (cd "$T" && koto context add "$1" record_url >/dev/null)
}
leg_view() { koto request get "$1" | jq -r "(.request // .) | .legs.coordinate | $2"; }
SUCC_ID=c0ffee00111122223333444455556666
cat >"$T/brief-coord.json" <<'EOF'
{"topic": "w51", "repo": "acme/widgets", "unit": "Feature 9",
 "entry_point": "coordinate", "entry_args": ["docs/roadmaps/ROADMAP-sub.md"], "run_mode": "", "phase": "executing",
 "authority": "You are working for the owner on acme/widgets.", "goal": "The sub-roadmap is done.",
 "checkpoints": ["Each feature is landed."], "acceptance": ["The roadmap is Done."],
 "dispatcher_session": "coord-dp"}
EOF
coord_row() { # coord_row <topic> <request> [status]
    printf '{"worker":"%s","unit":"Feature 9","entry_point":"coordinate","mode":"","phase":"executing","dispatch_status":"%s","return_path":"leg %s:coordinate","repo":"acme/widgets","branch":"","verified_head":"","dispatched":"2026-09-26","pull_request":""}' \
        "$1" "${3:-dispatched}" "$2"
}
coord_req() { koto request create --role coordinate --template coordinate.md --inputs '{}' --requested-by coord --coordinator-of-record "coordinate-$1" | jq -r .request_id; }

if section "coordinate" "a nested coordinator's leg"; then
# 1. Three progress messages, then its terminal: the parent's wait passes on
# none of the messages and on the leg's result, which names outcome, scope,
# host and record.
REQ50=$(coord_req w50)
rows "[$(coord_row w50 "$REQ50")]"
nested coordinate-w50 "$REQ50"
for i in 1 2 3; do
    start
    tick --with-data '{"go":"wait"}'
    tick --with-data "{\"event\":\"progress\",\"unit\":\"w50\",\"report\":\"Checkpoint $i reached.\"}"
    eq  "nested: progress message $i is read as progress" progress "$(ctx report_source)"
    eq  "nested: progress message $i leaves the leg open" open "$(leg_view "$REQ50" .disposition)"
    start
    kept "$REQ50" coordinate w50
    tick --with-data '{"go":"wait"}'
    tick --with-data '{"event":"leg"}'
    eq  "nested: after progress message $i the wait holds at wait_leg" wait_leg "$(at)"
done
(cd "$T" && koto next coordinate-w50 --no-cleanup --with-data '{"finish":"end"}' >/dev/null 2>&1)
tick --with-data '{"watch":"rescan"}'
eq  "nested: the leg's result passes the wait" report_facts "$(at)"
eq  "nested: as the leg's result" leg "$(ctx report_source)"
eq  "nested: the result is promoted" promoted "$(leg_view "$REQ50" .result_source)"
eq  "nested: outcome, scope, host and record are all non-empty" "stopped|docs/roadmaps/ROADMAP-sub.md|acme/widgets|coordinate-w50" \
    "$(leg_view "$REQ50" '.result.payload | "\(.outcome)|\(.scope)|\(.host)|\(.record)"')"

# 2. A nested coordinator that dispatched its successor answers handed_over,
# naming the successor; the successor can't answer its predecessor's leg; the
# parent's new leg for the successor holds the successor's harness id, which
# no text shows.
REQ51=$(coord_req w51)
rows "[$(coord_row w51 "$REQ51")]"
nested coordinate-w51 "$REQ51"
printf 'w51-next' | (cd "$T" && koto context add coordinate-w51 coord/successor >/dev/null)
printf '%s' "$SUCC_ID" | (cd "$T" && koto context add coordinate-w51 coord/successor_id >/dev/null)
OUT=$( (cd "$T" && koto init coordinate-w51-next --template "$T/tpl/coordinate.md" --var SCOPE=docs/roadmaps/ROADMAP-sub.md \
    --var HOST_REPO=acme/widgets --koto-leg "$REQ51:coordinate") 2>&1)
case "$OUT" in
    *leg_bound_to_different_child*) pass "handover: koto refuses the successor its predecessor's leg (leg_bound_to_different_child)" ;;
    *) fail "handover: koto refuses the successor its predecessor's leg (leg_bound_to_different_child)" "$OUT" ;;
esac
(cd "$T" && koto next coordinate-w51 --no-cleanup --with-data '{"finish":"end"}' >/dev/null 2>&1)
eq  "handover: the leg's result is handed_over, naming the successor and its id" "handed_over|w51-next|$SUCC_ID" \
    "$(leg_view "$REQ51" '.result.payload | "\(.outcome)|\(.successor)|\(.successor_id)"')"
start
kept "$REQ51" coordinate w51
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "handover: the result passes the wait" report_facts "$(at)"
case "$(ctx worker_report)" in
    *"$SUCC_ID"*) fail "handover: successor_id stays out of worker_report" "$(ctx worker_report)" ;;
    *"successor w51-next"*) pass "handover: worker_report names the successor by topic, without its id" ;;
    *) fail "handover: worker_report names the successor by topic" "$(ctx worker_report)" ;;
esac
koto context add "$SESS" brief_input.json --from-file "$T/brief-coord.json" >/dev/null
: >"$ST/niwa.log"
printf '[]\n' >"$ST/sessions.json"
( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg >"$T/releg.out" 2>"$T/releg.err" )
eq  "handover: --releg opens the successor's leg (exit 0)" 0 "$?"
[ -n "${DP_DEBUG:-}" ] && cat "$T/releg.err" >&2
grep -qx 'successor=w51-next' "$T/releg.out" && pass "handover: --releg names the successor by topic" \
    || fail "handover: --releg names the successor by topic" "$(cat "$T/releg.out" "$T/releg.err")"
NEWRP=$(jq -r '.[] | select(.worker == "w51") | .return_path' "$ST/rows.json")
NEWREQ=${NEWRP#leg }; NEWREQ=${NEWREQ%%:*}
[ "$NEWREQ" != "$REQ51" ] && [ "${NEWRP##*:}" = coordinate ] && pass "handover: the holding is on a new coordinate leg" \
    || fail "handover: the holding is on a new coordinate leg" "$NEWRP"
eq  "handover: the new leg's key holds the successor's harness id" "$SUCC_ID" "$(ctx "legs/$NEWREQ/coordinate" | jq -r '.harness_id // ""')"
case "$(cat "$T/releg.out" "$T/releg.err" "$ST/rows.json" "$ST/niwa.log")" in
    *"$SUCC_ID"*) fail "handover: the id appears in no output, holding or message" ;;
    *) pass "handover: the id appears in no output, holding or message" ;;
esac
BRIEF51=$(sed -n 's/^brief=//p' "$T/releg.out")
if [ -n "$BRIEF51" ] && [ -f "$BRIEF51" ] && grep -q "$SUCC_ID" "$BRIEF51"; then
    fail "handover: the id stays out of the successor's brief" "$BRIEF51"
else
    pass "handover: the id stays out of the successor's brief"
fi
# The successor binds the new leg, which its predecessor's leg refused it.
(cd "$T" && koto init coordinate-w51-next --template "$T/tpl/coordinate.md" --var SCOPE=docs/roadmaps/ROADMAP-sub.md \
    --var HOST_REPO=acme/widgets --koto-leg "$NEWREQ:coordinate" >/dev/null 2>"$T/child.err")
eq  "handover: the successor binds its own new leg" 0 "$?"

# 3. A nested coordinator superseded by a session nobody dispatched: koto
# says so on the leg, the parent closes the request as superseded and opens
# a new leg whose key holds no identity.
REQ52=$(coord_req w52)
rows "[$(coord_row w52 "$REQ52" | jq -c --arg h "$WID" '.identity = {session_id: $h, dispatch_id: "disp-w52"}')]"
nested coordinate-w52 "$REQ52"
(cd "$T" && koto init coordinate-w52-x --template "$T/tpl/coordinate.md" --continues coordinate-w52 --supersede >/dev/null 2>&1)
if [ "$(leg_view "$REQ52" '.bound_superseded')" = null ]; then
    echo "left out superseded: this koto doesn't report bound_superseded (the floor koto does)"
else
    eq  "superseded: the leg view says bound_superseded" true "$(leg_view "$REQ52" .bound_superseded)"
    start
    put report_topic w52
    jq -c '.topic = "w52"' "$T/brief-coord.json" >"$T/brief-w52.json"
    koto context add "$SESS" brief_input.json --from-file "$T/brief-w52.json" >/dev/null
    ( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg >"$T/releg.out" 2>"$T/releg.err" )
    eq  "superseded: --releg replaces the stranded leg (exit 0)" 0 "$?"
    eq  "superseded: the old leg is closed as superseded" "abandoned|superseded" "$(leg_view "$REQ52" '"\(.disposition)|\(.abandoned_rationale)"')"
    NEWRP=$(jq -r '.[] | select(.worker == "w52") | .return_path' "$ST/rows.json")
    NEWREQ=${NEWRP#leg }; NEWREQ=${NEWREQ%%:*}
    [ "$NEWREQ" != "$REQ52" ] && pass "superseded: the unit is on a new leg" || fail "superseded: the unit is on a new leg" "$NEWRP $(cat "$T/releg.err")"
    eq  "superseded: the new leg's key holds no identity" "" "$(ctx "legs/$NEWREQ/coordinate" | jq -r '(.harness_id // "") + (.dispatch_id // "")')"
    # The holding still keeps the replaced session's id, on the new leg. A
    # result that session writes there is the owner's to judge (shirabe#3091).
    eq  "superseded: the holding still keeps the replaced session's id" "$WID" "$(jq -r '.[] | select(.worker == "w52") | .identity.session_id' "$ST/rows.json")"
    nested coordinate-w52-late "$NEWREQ"
    (cd "$T" && koto next coordinate-w52-late --with-data '{"finish":"end"}' >/dev/null 2>&1)
    eq  "superseded: the replaced session's result is on the new leg" "resolved $WID" "$(leg_view "$NEWREQ" '"\(.disposition) \(.promoted_by.harness_id)"')"
    eq  "superseded: ... and its origin is unchecked" origin=unchecked "$(cd "$W" && bash "$S/leg-origin.sh" "$SESS" "$NEWREQ:coordinate" 2>/dev/null)"
    # Nor does a later leg hand it a confirmed result. The owner refuses that
    # one, a second --releg opens another leg, whose key holds no id either, so
    # --releg --live refuses it with nothing replaced, though the replaced
    # session reads live here and the holding still keeps its id.
    put "legs/$NEWREQ/coordinate" "$(ctx "legs/$NEWREQ/coordinate" | jq -c '.origin_answer = "refuse"')"
    ( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg >"$T/releg.out" 2>"$T/releg.err" )
    eq  "superseded: a refused result's leg is replaced again (exit 0)" 0 "$?"
    THIRD=$(sed -n 's/^leg=\(.*\):coordinate$/\1/p' "$T/releg.out")
    [ -n "$THIRD" ] && [ "$THIRD" != "$NEWREQ" ] && pass "superseded: ... on a third leg" || fail "superseded: ... on a third leg" "$(cat "$T/releg.out" "$T/releg.err")"
    printf '[{"name":"x","path":"/p","session_name":"w52-0123abcd","dispatch_id":"disp-w52"}]\n' >"$ST/sessions.json"
    ( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg --live >"$T/releg.out" 2>"$T/releg.err" )
    eq  "superseded: --releg --live on it is refused (exit 9)" 9 "$?"
    grep -q "goes to the owner at origin_hold" "$T/releg.err" && pass "superseded: ... saying who gets its result" || fail "superseded: ... saying who gets its result" "$(cat "$T/releg.err")"
    eq  "superseded: ... the third leg is still open and the holding on it" "open leg $THIRD:coordinate" \
        "$(leg_view "$THIRD" .disposition) $(jq -r '.[] | select(.worker == "w52") | .return_path' "$ST/rows.json")"

    # A --releg of a superseded leg that stopped right after its abandon: the
    # leg is abandoned by now, its key still holds the replaced session's id,
    # and koto still says the session was superseded. Run again, the command
    # gives the new key no id (shirabe#3091).
    REQ55=$(coord_req w55)
    rows "[$(coord_row w55 "$REQ55" | jq -c --arg h "$WID" '.identity = {session_id: $h, dispatch_id: "disp-w55"}')]"
    nested coordinate-w55 "$REQ55"
    (cd "$T" && koto init coordinate-w55-x --template "$T/tpl/coordinate.md" --continues coordinate-w55 --supersede >/dev/null 2>&1)
    start
    kept "$REQ55" coordinate w55
    koto request abandon-request "$REQ55" --rationale superseded >/dev/null 2>&1
    eq  "superseded, stopped: koto reads the leg abandoned and still superseded" "abandoned superseded true" \
        "$(leg_view "$REQ55" '"\(.disposition) \(.abandoned_rationale) \(.bound_superseded)"')"
    put report_topic w55
    jq -c '.topic = "w55"' "$T/brief-coord.json" >"$T/brief-w55.json"
    koto context add "$SESS" brief_input.json --from-file "$T/brief-w55.json" >/dev/null
    ( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" --releg >"$T/releg.out" 2>"$T/releg.err" )
    eq  "superseded, stopped: --releg run again finishes it (exit 0)" 0 "$?"
    NEWREQ=$(sed -n 's/^leg=\(.*\):coordinate$/\1/p' "$T/releg.out")
    [ -n "$NEWREQ" ] && [ "$NEWREQ" != "$REQ55" ] && pass "superseded, stopped: ... on a new leg" || fail "superseded, stopped: ... on a new leg" "$(cat "$T/releg.out" "$T/releg.err")"
    eq  "superseded, stopped: ... whose key holds no identity" open \
        "$(ctx "legs/$NEWREQ/coordinate" | jq -r '.state + (.harness_id // "") + (.dispatch_id // "")')"
fi

# 4. A unit whose worker stopped answering is dispatched again, whatever its
# entry point (a /scope worker here): the stranded holding's leg is closed as
# superseded before the new leg opens, and a result its old worker promotes
# later doesn't pass the wait.
REQ53=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w53"}' \
    --requested-by coord --coordinator-of-record coordinate-w53 | jq -r .request_id)
STRANDED53="{\"worker\":\"w53\",\"unit\":\"Feature 9\",\"entry_point\":\"scope\",\"mode\":\"--auto\",\"phase\":\"scoping-ahead\",
    \"dispatch_status\":\"stranded\",\"return_path\":\"leg $REQ53:scope\",\"repo\":\"acme/widgets\",\"branch\":\"\",
    \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"\"}"
rows "[$STRANDED53]"
(cd "$T" && koto init scope-w53 --template "$T/tpl/scope.md" --var TOPIC=w53 --koto-leg "$REQ53:scope" >/dev/null 2>"$T/child.err") ||
    fail "re-dispatch: the stranded worker was bound to its leg" "$(cat "$T/child.err")"
start
put dispatch_topic w54
put coord/dispatch_check.json '{"verdict":"ok","topic":"w54"}'
put coord/pick.json '{"scope":"roadmap","name":"vault","host":"acme/widgets","units":[{"unit":"Feature 9","number":9,"title":"the vault export"}]}'
jq -c '.topic = "w54" | .entry_args = ["w54"] | .continues = "w53"' "$T/brief-w20.json" >"$T/brief-w54.json"
koto context add "$SESS" brief_input.json --from-file "$T/brief-w54.json" >/dev/null
: >"$ST/niwa.log"
printf '[]\n' >"$ST/sessions.json"
tick --with-data '{"go":"dispatch"}'
( cd "$W" && bash "$S/dispatch-worker.sh" --session "$SESS" >"$T/dw.out" 2>"$T/dw.err" )
[ -n "${DP_DEBUG:-}" ] && cat "$T/dw.out" "$T/dw.err" >&2
eq  "re-dispatch: the stranded leg's request is closed as superseded" "closed|superseded" \
    "$(koto request get "$REQ53" | jq -r '(.request // .) | "\(.request_state)|\(.legs.scope.abandoned_rationale)"')"
(cd "$T" && koto next scope-w53 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
[ "$(koto request get "$REQ53" | jq -r '(.request // .) | .legs.scope.result_source')" != promoted ] \
    && pass "re-dispatch: the old worker's later result isn't promoted onto the closed leg" \
    || fail "re-dispatch: the old worker's later result isn't promoted onto the closed leg"
rows "[$STRANDED53]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
[ "$(at)" != report_facts ] && pass "re-dispatch: the old leg's result doesn't pass the wait" \
    || fail "re-dispatch: the old leg's result doesn't pass the wait" "$(ctx report_topic)"
fi

if section "deliver execute scope work-on" "a continuation answers its own leg (shirabe#2683)"; then
# A unit whose worker stopped answering is continued under a new topic, and
# the continuation resumes the stranded worker's own run (shirabe#2094's
# sequence). The continues dispatch closes the stranded leg as superseded, so
# the resumed run attaches to the new leg and its result reaches the wait
# there. A message naming a pull request never stands for it: not while its
# leg is open, and not when the resumed run failed to attach and promoted
# nowhere.
# continue_unit <old> <new> <unit>: a stranded holding <old> whose run
# scope-<old> is bound to its leg, continued by a dispatch of <new>; sets
# OLDREQ and NEWLEG (<request>:<leg>, the new leg dispatch-worker.sh opened
# and wrote to <new>'s row).
continue_unit() {
    OLDREQ=$(koto request create --role scope --template scope.md --inputs "{\"TOPIC\":\"v-$1\"}" \
        --requested-by coord --coordinator-of-record "coordinate-$1" | jq -r .request_id)
    rows "[{\"worker\":\"$1\",\"unit\":\"$3\",\"entry_point\":\"scope\",\"mode\":\"--auto\",\"phase\":\"scoping-ahead\",
        \"dispatch_status\":\"stranded\",\"return_path\":\"leg $OLDREQ:scope\",\"repo\":\"acme/widgets\",\"branch\":\"\",
        \"verified_head\":\"\",\"dispatched\":\"2026-09-26\",\"pull_request\":\"\"}]"
    (cd "$T" && koto init "scope-$1" --template "$T/tpl/scope.md" --var "TOPIC=v-$1" --koto-leg "$OLDREQ:scope" >/dev/null 2>"$T/child.err") ||
        fail "continuation: the stranded worker $1 was bound to its leg" "$(cat "$T/child.err")"
    start
    put dispatch_topic "$2"
    put coord/dispatch_check.json "{\"verdict\":\"ok\",\"topic\":\"$2\"}"
    put coord/pick.json "{\"scope\":\"roadmap\",\"name\":\"vault\",\"host\":\"acme/widgets\",\"units\":[{\"unit\":\"$3\",\"number\":9,\"title\":\"the vault export\"}]}"
    jq -c --arg t "$2" --arg a "v-$1" --arg c "$1" '.topic = $t | .entry_args = [$a] | .continues = $c' "$T/brief-w20.json" >"$T/brief-$2.json"
    koto context add "$SESS" brief_input.json --from-file "$T/brief-$2.json" >/dev/null
    : >"$ST/niwa.log"
    printf '[]\n' >"$ST/sessions.json"
    tick --with-data '{"go":"dispatch"}'
    ( cd "$W" && NIWA_MODE=ok bash "$S/dispatch-worker.sh" --session "$SESS" >"$T/dw.out" 2>"$T/dw.err" )
    [ -n "${DP_DEBUG:-}" ] && cat "$T/dw.out" "$T/dw.err" >&2
    NEWLEG=$(jq -r --arg t "$2" '.[] | select(.worker == $t) | .return_path // "" | ltrimstr("leg ")' "$ST/rows.json")
    eq  "continuation: the dispatch of $2 opened a new leg" scope "${NEWLEG#*:}"
    eq  "continuation: the stranded leg of $1 is closed as superseded" "closed|superseded" \
        "$(koto request get "$OLDREQ" | jq -r '(.request // .) | "\(.request_state)|\(.legs.scope.abandoned_rationale)"')"
    rows "[{\"worker\":\"$2\",\"unit\":\"$3\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $NEWLEG\"}]"
    NEWKEY=$(ctx "legs/${NEWLEG%%:*}/${NEWLEG#*:}")
}
# carry_key: the new leg's key, as the dispatch wrote it (the launched
# worker's harness id included), in the session `start` just opened, so
# wait_leg's leg-origin.sh reads it as the dispatching coordinator would.
carry_key() { put "legs/${NEWLEG%%:*}/${NEWLEG#*:}" "$NEWKEY"; }
# The message the manager names: a pull request and an outcome, by message.
PR_MSG='PR https://github.com/acme/widgets/pull/12 is ready; outcome scoped.'

# 1. The resumed run attaches to the new leg and promotes there.
continue_unit w55 w56 "Feature 9"
start
carry_key
tick --with-data '{"go":"wait"}'
tick --with-data "{\"event\":\"report\",\"unit\":\"w56\",\"report\":\"$PR_MSG\"}"
eq  "continuation: a message naming a pull request, its leg open, goes back to wait" wait "$(at)"
(cd "$T" && koto init scope-w55 --template "$T/tpl/scope.md" --var TOPIC=v-w55 --attach-live --koto-leg "$NEWLEG" >/dev/null 2>"$T/child.err")
eq  "continuation: the resumed run attaches to the new leg" 0 "$?"
(cd "$T" && koto next scope-w55 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
eq  "continuation: the resumed run's result is promoted to the new leg" "resolved|promoted|scope-w55" \
    "$(koto request get "${NEWLEG%%:*}" | jq -r '(.request // .) | .legs.scope | "\(.disposition)|\(.result_source)|\(.bound_child)"')"
eq  "continuation: nothing is promoted to the stranded leg" null \
    "$(koto request get "$OLDREQ" | jq -r '(.request // .) | .legs.scope.result_source')"
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "continuation: the new leg's result reaches report_facts" report_facts "$(at)"
eq  "  ... as a leg report" leg "$(ctx report_source)"
eq  "  ... for the continuation" w56 "$(ctx report_topic)"

# 2. The resumed run fails to attach to the new leg (here it is driven with no
# attach), so it promotes nowhere: the stranded leg is closed. Its result never
# lands by message, and the wait holds on the open leg.
continue_unit w57 w58 "Feature 9"
(cd "$T" && koto next scope-w57 --no-cleanup --with-data '{"finish":"go"}' >/dev/null 2>&1)
eq  "no attach: the new leg stays open" open \
    "$(koto request get "${NEWLEG%%:*}" | jq -r '(.request // .) | .legs.scope.disposition')"
start
carry_key
tick --with-data '{"go":"wait"}'
tick --with-data "{\"event\":\"report\",\"unit\":\"w58\",\"report\":\"$PR_MSG\"}"
eq  "no attach: a message naming a pull request goes back to wait, not to take_report" wait "$(at)"
start
carry_key
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
eq  "no attach: the wait holds at wait_leg on the open leg" wait_leg "$(at)"
fi

# --- the message path ---------------------------------------------------------------------------------

# w1 is the leg path's worker, whose leg holds the result it promoted
# there; the leg path runs under every route, so REQ is set here.

rows "[{\"worker\":\"w1\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ:scope\"},
       {\"worker\":\"w3\",\"dispatch_status\":\"dispatched\",\"return_path\":\"message\"}]"
if section "" "the message path: a message-path worker's report"; then
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w3","report":"PR #9 is ready; CI is green."}'
eq  "message: a message-path worker's report reaches report_facts" report_facts "$(at)"
eq  "message: its text is the report" "PR #9 is ready; CI is green." "$(ctx worker_report)"
fi

if section "deliver execute scope work-on" "the message path: a message from a leg-bound worker"; then
# A leg-bound worker whose leg is still open here reports through it, so its
# message goes back to the hub; one whose leg already holds its promoted
# result (w1's, read above) is never answered by a message: it passes as
# progress (shirabe#2683; PRD R16 admitted it as the worker's report).
REQ6=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w6"}' \
    --requested-by coord --coordinator-of-record coordinate-w6 | jq -r .request_id)
SAVED_ROWS=$(cat "$ST/rows.json")
rows "$(jq -c --arg r "leg $REQ6:scope" '. + [{worker: "w6", dispatch_status: "dispatched", return_path: $r}]' <<<"$SAVED_ROWS")"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w6","report":"done, trust me"}'
eq  "message: a message for a leg-bound worker whose leg is open goes back to wait" wait "$(at)"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w1","report":"one more thing.\n\nQuestions:\n1. Should the loader pin v2?"}'
eq  "message: a message for a worker whose leg holds its result reaches report_facts" report_facts "$(at)"
eq  "  ... as progress, never its result (report-source.sh exit 4)" progress "$(ctx report_source)"
case "$(ctx worker_report)" in
    "leg result:"*) fail "  ... and no leg result stands in for it" "$(ctx worker_report)" ;;
    *) pass "  ... and no leg result stands in for it" ;;
esac
rows "$SAVED_ROWS"
fi

# --- a message once the leg is spent, or off this host (shirabe#2683) -----------------------------
#
# A message is never a leg-bound worker's result. Once the leg is spent it
# passes as progress (report-source.sh exit 4), even when the owner accepted
# that leg's result at origin_hold: an accept for a leg result admits no
# message. When this host's request store doesn't hold the leg's request (the
# coordinator moved hosts and hasn't reconciled; koto can't read another
# host's store, tsukumogami/koto#970), the message goes to origin_hold
# (exit 5) as not confirmed, reason request_not_on_host, and stands only on
# the owner's settled accept; a refusal goes to leg_spent. origin_hold
# accepts no report while it holds, so a message reaches take_report only
# before the hold or after it.
if section "deliver execute scope work-on" "a message once the leg is spent, or off this host"; then
export KOTO="$BIN/koto-dec"
ROWS_BEFORE=$(cat "$ST/rows.json")
: >"$ST/entries.log"
REQ65=$(koto request create --role scope --template scope.md --inputs '{"TOPIC":"w65"}' \
    --requested-by coord --coordinator-of-record coordinate-w65 | jq -r .request_id)
rows "[{\"worker\":\"w65\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ65:scope\"}]"
foreign "$REQ65" w65
start
kept "$REQ65" scope w65
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"leg"}'
tick --with-data '{"owner":"raised","question":"sid-coord/000000000005"}'
answer sid-coord/000000000005 accept
(cd "$W" && bash "$S/origin-hold.sh" settle --session "$SESS" >/dev/null 2>&1)
tick
eq  "spent: the accepted leg result lands" report_facts "$(at)"
HOLD65=$(ctx origin_hold)
KEY65=$(ctx "legs/$REQ65/scope")
start
put origin_hold "$HOLD65"
put "legs/$REQ65/scope" "$KEY65"
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w65","report":"PR #31 is ready; CI is green."}'
eq  "spent: a later message, the leg's result accepted at the hold, reaches report_facts" report_facts "$(at)"
eq  "  ... as progress: the leg result's accept admits no message" progress "$(ctx report_source)"
eq  "  ... its text kept for report_facts to read as progress" "PR #31 is ready; CI is green." "$(ctx worker_report)"
# Like any message, one with no text is withdrawn to the hub, never progress.
start
put origin_hold "$HOLD65"
put "legs/$REQ65/scope" "$KEY65"
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w65","report":"   "}'
eq  "spent: a message with no text holds at take_report, not report_facts" take_report "$(at)"
tick --with-data '{"withdrawn":"withdrawn"}'
eq  "spent: withdrawn returns it to the hub" wait "$(at)"

# The leg's request isn't in this host's store: real koto's request get exits
# 2 for it, as on a host the coordinator moved to.
GONE=req-not-on-this-host-70
rows "[{\"worker\":\"w70\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $GONE:scope\"}]"
: >"$ST/entries.log"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w70","report":"PR #32 is ready; CI is green."}'
eq  "off host: a message whose leg's request isn't here goes to origin_hold (exit 5)" origin_hold "$(at)"
eq  "  ... held as not confirmed, reason request_not_on_host" "not_confirmed request_not_on_host" "$(ctx origin_hold | jq -r '"\(.status) \(.reason)"')"
eq  "  ... naming the holding's own leg" "w70 $GONE:scope" "$(ctx origin_hold | jq -r '"\(.topic) \(.request):\(.leg)"')"
eq  "  ... the message kept" "PR #32 is ready; CI is green." "$(ctx worker_report)"
case "$(cat "$ST/entries.log")" in
    *"w70"*"not confirmed as the delegate's (reason request_not_on_host)"*) pass "  ... one record entry naming the worker and the reason" ;;
    *) fail "  ... one record entry naming the worker and the reason" "$(cat "$ST/entries.log")" ;;
esac
tick --with-data '{"event":"report","unit":"w70","report":"really done"}'
eq  "off host: the hold takes no report while it holds" origin_hold "$(at)"
tick --with-data '{"owner":"raised","question":"sid-coord/000000000007"}'
answer sid-coord/000000000007 accept
tick
eq  "off host: an answer not yet settled holds" origin_hold "$(at)"
(cd "$W" && bash "$S/origin-hold.sh" settle --session "$SESS" >/dev/null 2>"$T/settle.err")
eq  "off host: settle records the owner's accept (exit 0)" 0 "$?"
tick
eq  "off host: the accepted message lands at report_facts" report_facts "$(at)"
eq  "  ... as the message report it was" message "$(ctx report_source)"
eq  "  ... its text" "PR #32 is ready; CI is green." "$(ctx worker_report)"

# An off-host message with no text asks the owner nothing: withdrawn.
start
HOLDB=$(ctx origin_hold)
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w70","report":"   "}'
eq  "off host: a message with no text holds at take_report, not origin_hold" take_report "$(at)"
eq  "  ... the hold unchanged" "$HOLDB" "$(ctx origin_hold)"
tick --with-data '{"withdrawn":"withdrawn"}'
eq  "off host: withdrawn returns it to the hub" wait "$(at)"

start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w70","report":"PR #32 is ready; CI is green."}'
eq  "off host, refused: held" origin_hold "$(at)"
tick --with-data '{"owner":"raised","question":"sid-coord/000000000008"}'
answer sid-coord/000000000008 refuse
(cd "$W" && bash "$S/origin-hold.sh" settle --session "$SESS" >/dev/null 2>"$T/settle.err")
eq  "off host, refused: settle records it with no request to abandon here (exit 0)" 0 "$?"
tick
eq  "off host, refused: goes to leg_spent" leg_spent "$(at)"
eq  "  ... the message cleared" "" "$(ctx worker_report)"
rows "$ROWS_BEFORE"
unset KOTO
fi

if section "" "the message path: a report with no text or no topic"; then
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w3"}'
eq  "message: a report with no text holds" take_report "$(at)"
(cd "$W" && koto overrides record "$SESS" --gate report_present --rationale "claim" >/dev/null 2>&1)
tick
eq  "message: an override record can't stand in for the text" take_report "$(at)"
tick --with-data '{"withdrawn":"withdrawn"}'
eq  "message: withdrawn returns to the hub" wait "$(at)"
eq  "message: the hub clears the report's topic" "" "$(ctx report_topic)"

start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w3","report":"   "}'
eq  "message: a report of only whitespace holds" take_report "$(at)"

# A report with no topic can't be checked against the record: it holds, no
# override record moves it, and withdrawn is its way back.
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","report":"done"}'
eq  "message: a report naming no worker holds" take_report "$(at)"
(cd "$W" && koto overrides record "$SESS" --gate report_source_ok --rationale "claim" >/dev/null 2>&1)
tick
eq  "message: an override record can't stand in for the source check" take_report "$(at)"
tick --with-data '{"withdrawn":"withdrawn"}'
eq  "message: withdrawn returns to the hub when the record can't be read for it" wait "$(at)"

# A report that can never be checked goes to the human rather than back.
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","report":"done"}'
tick --with-data '{"withdrawn":"unreadable"}'
eq  "message: a report that can never be checked goes to the human" surface "$(at)"
fi

if section "deliver execute scope work-on" "the message path: a leg report rewritten in context"; then
# The context keys a leg report rests on can be rewritten in the session; a
# report rewritten that way is refused because it isn't what koto holds for
# the leg.
rows "[{\"worker\":\"w1\",\"dispatch_status\":\"dispatched\",\"return_path\":\"leg $REQ:scope\"},
       {\"worker\":\"w3\",\"dispatch_status\":\"dispatched\",\"return_path\":\"message\"}]"
start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"report","unit":"w3"}'
put report_topic w1
put report_source leg
put wait_target "{\"path\":\"leg\",\"topic\":\"w1\",\"request\":\"$REQ\",\"leg\":\"scope\",\"disposition\":\"resolved\"}"
put worker_report "leg result: status success; final state done; outcome scoped; step ; reason ; pull request https://github.com/acme/widgets/pull/666; artifact ; version ; scope ; host ; record ; successor "
tick
eq  "message: a leg report rewritten in context is refused, and goes to the human" surface "$(at)"
eq  "message: that surface step still names the worker" w1 "$(ctx report_topic)"
eq  "message: and the rewritten report is cleared" "" "$(ctx worker_report)"
fi

# --- teardown ------------------------------------------------------------------------------------------

if section "" "teardown"; then
export O="$T/origin.git"
git init -q --bare "$O"
# Clones name a github.com origin, as a worker's do; git rewrites it to the
# local bare repository.
GHURL=https://github.com/acme/widgets
git config --file "$HOME/.gitconfig" "url.$O.insteadOf" "$GHURL"
git config --file "$HOME/.gitconfig" --add "url.$O.insteadOf" "$GHURL.git"
git config --file "$HOME/.gitconfig" protocol.file.allow always
git clone -q "$O" "$T/seed" 2>/dev/null
printf 'a\n' >"$T/seed/a.txt"
git -C "$T/seed" add a.txt && git -C "$T/seed" commit -q -m init && git -C "$T/seed" branch -M main && git -C "$T/seed" push -q origin main
git --git-dir="$O" symbolic-ref HEAD refs/heads/main
mkdir -p "$T/inst-clean" "$T/inst-dirty"
git clone -q "$GHURL" "$T/inst-clean/repo"
git clone -q "$GHURL" "$T/inst-dirty/repo"
printf 'x\n' >>"$T/inst-dirty/repo/a.txt"
printf '[{"name":"a","path":"%s","session_name":"w5-1a2b3c4d"},{"name":"b","path":"%s","session_name":"w6-1a2b3c4d"}]\n' \
    "$T/inst-clean" "$T/inst-dirty" >"$ST/sessions.json"

# The teardown no longer inventories or promotes: a stopped or removed worker
# goes straight to teardown_handoff, whatever its instance holds, and niwa's own
# answer at the ask decides what is removed. The refusals are
# teardown-pass_engine_test.sh's.
for pair in w5:stopped:"a clean instance" w6:stopped:"an instance with unique material" w9:stopped:"an instance niwa doesn't list" w5:removed:"a removed unit"; do
    u=${pair%%:*}; rest=${pair#*:}; how=${rest%%:*}; what=${rest#*:}
    start
    tick --with-data '{"go":"wait"}'
    tick --with-data "{\"event\":\"retire\",\"unit\":\"$u\"}"
    eq  "teardown: retire arrives at teardown" teardown "$(at)"
    eq  "teardown: teardown_topic is the worker" "$u" "$(ctx teardown_topic)"
    tick --with-data "{\"teardown\":\"$how\"}"
    eq  "teardown: $what, $how, goes straight to teardown_handoff" teardown_handoff "$(at)"
    eq  "teardown: with teardown_topic kept" "$u" "$(ctx teardown_topic)"
    case "$(ctx teardown_verdict)" in *"failed to read"*) pass "teardown: no inventory was sealed" ;; *) fail "teardown: no inventory was sealed" "$(ctx teardown_verdict)" ;; esac
done

start
tick --with-data '{"go":"wait"}'
tick --with-data '{"event":"retire","unit":"w5"}'
tick --with-data '{"teardown":"kept"}'
eq  "teardown: kept goes to record" record "$(at)"
eq  "teardown: leaving teardown clears teardown_topic" "" "$(ctx teardown_topic)"
fi

echo
echo "dispatch-path engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
