#!/usr/bin/env bash
# handover_engine_test.sh -- a coordinator moved to another host by importing
# its session, the shipped coordinate.md driven through real koto against the
# testdata/gh stand-in, on two simulated hosts sharing koto's cloud backend
# (testdata/cloud-hosts.sh over testdata/fake-s3.py)
# (docs/designs/archive/DESIGN-coordinate-record-container.md, Decision 3;
# docs/designs/DESIGN-coordinator-session-record.md; PRD R14, R17, R9, R22).
#
# The fixture is the shape of a real handover, on 2026-09-29, in which a
# replacement coordinator took over a run from a second session to cut its
# context cost: two workers in flight, one with a pull request; a fix a local
# agent was building that no holding covers; a standing answer the human gave
# through the process owner; a hold on a merge; the cap the human lowered to
# one; and the old coordinator's address, which both workers were told. Host A
# opens the run, its record in the run's session, and writes all of that
# through the record's writers, with the crash set (rules, briefs, friction,
# reports-to and where their files live) and a holding's pushed head. Host B
# imports the session through coordinate-open.sh --import, given no cap and no
# other file.
#
# Proves, one line per case:
#   0. the import: before koto 0.32.0 B prints imported=, resumed=1 and A's
#      session name; from 0.32.0 B's opener, as a Claude session, prints
#      imported= and takes the copy over (outcome=continued, predecessor= the
#      copy, session= a new run, no resumed=, state= or tick=), its stderr
#      only the note that the coordinator row keeps A's address and the
#      guidance blocks, each once: the import's and the imported legs' before
#      that note, and the takeover's, whose watch line names the new run.
#      Before 0.32.0 stderr holds only guidance, the import's block among it,
#      and on both stdout holds only key=value lines. Either way
#      the imported copy keeps A's stamp and every record/ and legs/ key on B
#      is the same as on A. Before 0.32.0 the copy's record/host keeps A's
#      host facts and adds the source workspace, session and template hash;
#      from 0.32.0 the taken-over copy's record/host is A's own, unchanged,
#      and the new run holds the copy's keys but record/meta, one takeover
#      entry more, a record/host with A's facts and the source added, and B's
#      session as driver. A's copy then refuses a write as
#      session_migrated (and, before koto 0.32.0, a read too; from 0.32.0 a
#      read answers with A's last pushed copy), and on A it is neither a live
#      run of the scope nor a session holding the scope's record. B's next
#      entry is numbered after A's last (R9), from 0.32.0 after the takeover's
#      entry, itself after A's last; B's reconcile report and closing lines
#      name the source. Every case after runs on the run B goes on with, the
#      copy before 0.32.0 and the new run from it, whose first ticks bring it
#      to reconcile on B;
#   1. the imported session alone carries every property the roadmap's
#      acceptance test names: the run's arguments and the cap, the worker ids,
#      a next step per holding, a row for the local agent's work, the standing
#      answer with who and when, the hold with who and when, the coordinator's
#      address with who has been told it, and the crash set and pushed head;
#   2. the replacement writes its own address, and the handover gate then
#      holds it at reconcile, naming each worker, until it has told both (the
#      third loss: reports going to the old session);
#   3. the replacement relays a person's word as a Standing row, the person
#      as owner and itself as relayer, and the entry it appends tells it;
#   4. past the gate the run reaches pick with the cap of one from the
#      record, not the default the session was opened with;
#   5. a holding with no next step holds the gate too, and a Work row clears
#      it; a record with no role row lists the gap no-role, and its fix
#      (state-stored-set.sh --run role) clears it;
#   6. a run imported while it waits at the hub (on a third host): before
#      koto 0.32.0 it is printed as `state=wait` with `tick=moved`; the check
#      the hub's directive asks on every visit says a reconcile is owed, and
#      says it again when read again; the moved tick takes it through a full
#      reconcile. From 0.32.0 C's opener, as its own Claude session, takes the
#      copy over into a new run, printing no state= or tick=; the check isn't
#      clear before the new run's first tick (it has sealed no report), and
#      its first ticks take it through a full reconcile. Either way the
#      report is read on the new host and names its source, and the check is
#      clear;
#   7. a discipline rotation on the session store
#      (docs/designs/current/DESIGN-coordinator-record-teardown.md, Decision 3):
#      a second rotation carries the first's hold and go-ahead and reports
#      them, its handover gate lists carry-unacknowledged until a person's
#      go-ahead set after its start (the carried go-ahead doesn't clear it),
#      and host B imports it into a fresh workspace, resuming it there (before
#      koto 0.32.0) or taking it over into a new run (from 0.32.0), with
#      record/rotation as on A.
#
# Needs koto, jq, git and python3; skips itself (exit 87) without one, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/handover_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
for bin in koto jq git python3; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
ORIG_PATH=$PATH

# test-lib.sh: the GitHub DB helpers, state_json and the counters. It
# puts testdata/ first on PATH, the koto stand-in included; this suite needs
# the real koto, so PATH is rebuilt with only the gh stand-in in front.
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
unset KOTO_STORE KOTO_COMPILED_HASH
. "$HERE/testdata/engine-session.sh"
mkdir -p "$T/bin"
# The gh stand-in finds its DB through GH_DB. koto's import gives the session
# the importing host's fixed command environment, which doesn't pass GH_DB (the
# source's legacy environment isn't carried), so gh on PATH names the DB itself.
printf '#!/bin/sh\nGH_DB=${GH_DB:-%s} exec "%s" "$@"\n' "$GH_DB" "$HERE/testdata/gh" > "$T/bin/gh"
chmod +x "$T/bin/gh"
ln -sf "$HERE/testdata/board/stand-in-shirabe" "$T/bin/shirabe"
PATH="$T/bin:$ORIG_PATH"
export PATH
export HOME="$T/home" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME"
ln -s "$REPO_ROOT" "$T/plugin"
PR="$T/plugin"
PS="$PR/skills/coordinate/scripts"

# Three hosts on one bucket. Each workspace is a clone-shaped directory in a
# niwa instance that permits every finishing step, so the posture reads
# `readable`.
. "$HERE/testdata/cloud-hosts.sh"
. "$HERE/testdata/engine-tick.sh"
. "$HERE/testdata/engine-why.sh"
ktg_on_exit 's3_stop; case "$T" in */coordinate-test.*) rm -rf "$T" ;; esac'
s3_start || { bad "the fake S3 server starts" "$(cat "$T/s3/log" 2>&1)"; done_tests handover-engine; exit 1; }
host_make a; host_make b; host_make c
for h in a b c; do
    W="$T/hosts/$h/work"
    mkdir -p "$W/.niwa" "$W/.claude"
    (cd "$W" && git init -q && git remote add origin https://github.com/acme/widgets.git && printf '.koto/\n' >> .git/info/exclude)
    echo '{}' > "$W/.niwa/instance.json"
    jq -n '{permissions: {defaultMode: "bypassPermissions"}}' > "$W/.claude/settings.json"
done
WS_A=$(host_ws a)

ON=a
# While pick_facts reads in the background, waits as its directive says to, with
# one --hold, and then ticks. Ticking on meanwhile would write to the session
# beside the read's own writes, and on a shared bucket either of the two can
# then be answered push_owed (exit 3) in place of its answer. host_on runs koto
# through env, which passes ktg_settle_background's function by, so the wait is
# here. pass_next goes on past a reconcile pass that answers pending. koto's
# last answer is kept in $T/tick.out for bad to print.
# The helpers above run koto where the run is (testdata/engine-tick.sh).
engine_koto() { host_on "$ON" koto "$@"; }
tick() {
    local rc n=0
    pass_next "$S" "$@" --no-cleanup >"$T/tick.out" 2>"$T/tick.err"
    rc=$?
    while [ "$n" -lt 3 ] && grep -q '"name":"__action__".*"status":"running"' "$T/tick.out"; do
        run pick-facts.sh --hold >"$T/hold.out" 2>&1
        pass_next "$S" --no-cleanup >"$T/tick.out" 2>"$T/tick.err"
        rc=$?
        n=$((n + 1))
    done
    cat "$T/tick.out"
    return "$rc"
}
# test-lib.sh's bad, and what koto answered the last tick.
bad() {
    FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"
    [ ! -s "$T/tick.out" ] || printf '     the last tick: %s\n' "$(jq -c 'del(.directive, .details)' "$T/tick.out" 2>/dev/null | cut -c1-900)"
    [ ! -s "$T/tick.err" ] || tail -n 3 "$T/tick.err" | cut -c1-300 | sed 's/^/     koto stderr: /'
}
why_on_fail bad
at() { tick "$@" | jq -r '.state // empty'; }
run() { # run <script> <args...>: a coordinate script on session $S, on host $ON
    local s=$1; shift
    host_on "$ON" bash "$PS/$s" --session "$S" "$@"
}
state() { run state-stored-set.sh "$@" >"$T/w.out" 2>"$T/w.err"; }
handover() { run state-handover.sh "$@"; }
entries() { run state-entry.sh --list; }
# keys <host>: every record/ and legs/ key of $S on the host but record/host,
# with its content (run-tests.sh's PATH has no cksum, so no digest).
keys() {
    local k
    for p in record/ legs/; do host_on "$1" koto context list "$S" --prefix "$p" 2>/dev/null | jq -r '.[]'; done \
        | grep -vx record/host | LC_ALL=C sort | while IFS= read -r k; do
        printf '%s %s\n' "$k" "$(host_on "$1" koto context get "$S" "$k")"
    done
}
last_entry() { host_on "$1" koto context list "$S" --prefix record/entries/ | jq -r 'map(ltrimstr("record/entries/")) | sort | last // ""'; }
# ckeys <host>: every record/ and legs/ key of $S on the host but record/host
# and record/meta, its JSON on one line with sorted keys, so two runs' keys
# compare line by line.
ckeys() {
    local k
    for p in record/ legs/; do host_on "$1" koto context list "$S" --prefix "$p" 2>/dev/null | jq -r '.[]'; done \
        | grep -vx record/host | grep -vx record/meta | LC_ALL=C sort | while IFS= read -r k; do
        printf '%s %s\n' "$k" "$(host_on "$1" koto context get "$S" "$k" | jq -cS .)"
    done
}
# outline <output> <name>...: the named lines of an opener's output, in its order, on one line.
outline() { local o=$1 n; shift; for n in "$@"; do grep "^$n=" <<< "$o"; done | tr '\n' ' ' | sed 's/ $//'; }
# guided <label> <text> [unordered]: the opener's last run printed a guidance
# block (the `coordinate-open guide: ` lines of $T/open.err) with <text> on
# exactly one line, that line before the last `coordinate-open: ` line when
# there is one (unless the third argument says the block may follow it), and
# nothing on stdout ($OUT) but key=value lines.
guided() {
    local n g m odd
    n=$(grep '^coordinate-open guide: ' "$T/open.err" | grep -cF -- "$2")
    g=$(grep -nF -- "$2" "$T/open.err" | grep '^[0-9]*:coordinate-open guide: ' | tail -1 | cut -d: -f1)
    m=$(grep -n '^coordinate-open: ' "$T/open.err" | tail -1 | cut -d: -f1)
    if [ "$n" = 1 ] && [ -n "$g" ] && { [ -n "${3:-}" ] || [ -z "$m" ] || [ "$g" -lt "$m" ]; }; then ok "$1"
    else bad "$1" "$(cat "$T/open.err")"; fi
    odd=$(printf '%s\n' "$OUT" | grep -v '^$' | grep -vE '^[a-z][a-z_-]*=')
    eq "$1, stdout holding only key=value lines" "" "$odd"
}

# On koto 0.32.0 and later an import is taken over: the opener fences the
# imported copy and opens a new run that carries its record and legs,
# recording the Claude session running it as the new run's driver. Each
# importing opener runs as its own synthetic Claude session, built here so no
# id-shaped literal ships; an older koto resumes the copy and needs none.
TAKEOVER=
koto_keeps_source && TAKEOVER=1
B_ID=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 2)
C_ID=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
R_ID=$(printf '%s-0000-4000-8000-%012d' dddddddd 4)

# ---- the fixture ---------------------------------------------------------------

db_init
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-handover.md"] = $t' --arg t "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n\n**Dependencies:** None\n**Status:** In progress\n\n### Feature 2: second\n\n**Dependencies:** None\n**Status:** In progress\n\n### Feature 3: third\n\n**Dependencies:** None\n**Status:** Planned\n')"
db '.prs += [{repo: "acme/widgets", number: 12, title: "feat: first", body: "", state: "OPEN", isDraft: false, isCrossRepository: false,
    baseRefName: "main", headRefName: "feat/first", headRefOid: $h, author: "alice", editor: null}]' --arg h "$SHA_HEAD"

# ---- host A: the run, its record on the session store, written by the writers --

echo "== host A writes the run =="
# A koto without the session store's features refuses every start, so the
# handover has nothing to move.
if ! koto_store_ready; then
    echo "koto lacks the session store's features; the handover needs a newer koto"
    done_tests handover-engine
    exit $?
fi
printf '["docs/roadmaps/ROADMAP-handover.md", "--role", "manager"]' > "$T/args.json"
S=$(host_on a bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err" | sed -n 's/^session=//p')
[ -n "$S" ] || { bad "host A's run opens" "$(cat "$T/open.err")"; done_tests handover-engine; exit 1; }
ok "host A's run opens"
eq "with no record it stops at record_open" record_open "$(at)"
run state-open.sh --role manager >/dev/null 2>"$T/w.err"; eq "state-open.sh opens the record in the run's session" 0 $?
grep -Eq '^(issue|pr) create' "$GH_DB.calls" && bad "  ... opening nothing on GitHub" "$(grep -E '^(issue|pr) create' "$GH_DB.calls")" \
    || ok "  ... opening nothing on GitHub"
eq "the next find reaches reconcile" reconcile "$(at --with-data '{"opened":"opened"}')"

F1=$(holding worker-f1 '{"unit": "Feature 1", "dispatch_status": "dispatched", "branch": "feat/first"}')
F2=$(holding worker-f2 '{"unit": "Feature 2", "dispatch_status": "dispatched", "branch": "", "pull_request": ""}')
printf '%s' "$F1" > "$T/f1.json"; printf '%s' "$F2" > "$T/f2.json"
jq -n '{hold: "after-release", on: "acme/widgets#12", until: "lifted", set_by: "the human", set: "2026-09-29T20:30Z", lifted: ""}' > "$T/hold.json"
# 64 hex characters each, written out: run-tests.sh's PATH has no seq.
RULES=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
BRIEFS=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
{ run state-holding.sh --topic worker-f1 --row-file "$T/f1.json" \
  && run state-holding.sh --topic worker-f2 --row-file "$T/f2.json" \
  && run state-holding.sh --topic worker-f1 --pushed-head "$SHA_HEAD" \
  && run state-hold.sh --add --row-file "$T/hold.json"; } >/dev/null 2>"$T/w.err"
eq "the holdings, a pushed head and the hold are written" 0 $?
state --run arguments "--roadmap docs/roadmaps/ROADMAP-handover.md --cap 3" --by "the human" \
    && state --run cap 1 --by "the human, via the process owner" \
    && state --run coordinator lane-v1 --by lane-v1 \
    && state --told worker-f1 --by lane-v1 \
    && state --told worker-f2 --by lane-v1 \
    && state --standing answer --what "panels at the head are the cost to cut, not instruction length" --owner "the human" --relayed-by "the process owner" \
    && state --work "Feature 1" --kind holding --who worker-f1 --next "waiting on the panel at the head" \
    && state --work "Feature 2" --kind holding --who worker-f2 --next "fix round on the evals, then a ready report" \
    && state --work "fix for the ablation check" --kind local-agent --who "local agent" --next "ready report, then the merge"
eq "the stored set is written" 0 $?
state --run rules "coordinate sha256:$RULES" --by lane-v1 \
    && state --run briefs "lane sha256:$BRIEFS" --by lane-v1 \
    && state --run friction lane-friction --by lane-v1 \
    && state --run reports-to "the human" --by "the human" \
    && state --host rules:coordinate "$WS_A/rules.md" --host briefs:lane "$WS_A/brief.md" --host friction "$WS_A/friction.md"
eq "the crash set and where its files live are written" 0 $?
SNAP=$(keys a)
HOST_A=$(host_on a koto context get "$S" record/host)
LAST_A=$(last_entry a)
[ -n "$SNAP" ] && [ -n "$LAST_A" ] && ok "host A holds the record's keys and entries" || bad "host A holds the record's keys and entries" "$SNAP / $LAST_A"

# ---- host B: the import ----------------------------------------------------------

echo "== 0. host B imports the run =="
ON=b
SRC=$S
printf '["docs/roadmaps/ROADMAP-handover.md", "--import", "%s", "--from", "%s"]' "$S" "$WS_A" > "$T/args.json"
if [ -n "$TAKEOVER" ]; then
    OUT=$(host_on b env CLAUDE_CODE_SESSION_ID="$B_ID" bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "the import succeeds" 0 $?
    eq "  ... printing imported, then the copy's takeover (continued, the copy its predecessor)" \
        "imported=$S outcome=continued predecessor=$S" "$(outline "$OUT" imported outcome predecessor)"
    SUCC=$(sed -n 's/^session=//p' <<< "$OUT")
    [ -n "$SUCC" ] && [ "$SUCC" != "$S" ] && ok "  ... and session= a new run ($SUCC)" || bad "  ... and session= a new run" "$OUT $(cat "$T/open.err")"
    eq "  ... with no resumed=, state= or tick= line (the new run opens at the template's first state)" "" "$(grep -E '^(resumed|state|tick)=' <<< "$OUT")"
    # B's session has no name the opener can read, so the new run's
    # coordinator row keeps A's address, and the opener says so.
    eq "  ... with nothing on stderr but that the coordinator row keeps A's address and the guidance" "" \
        "$(grep -v "coordinator row still names the predecessor's" "$T/open.err" | grep -v '^coordinate-open guide: ')"
    # The blocks this start is keyed to: the import's (--import), the legs'
    # (imported=) and the takeover's (outcome=continued), whose watch line
    # names the new run. That note is written while the takeover finishes,
    # before its result lines, so it is no refusal the takeover's block has
    # to come before.
    guided "  ... the import's guidance block" "An import moves a run another host started here."
    guided "  ... the imported legs' block" "An import brings every worker's leg (legs/<request>/<leg>) but not its request"
    guided "  ... and the takeover's, its watch line naming the new run" \
        "start one background \`wait-watch.sh --session $SUCC\`" unordered
else
    OUT=$(host_on b bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "the import succeeds" 0 $?
    eq "  ... printing imported, resumed, the session and its state (at reconcile, no tick)" "imported=$S resumed=1 session=$S state=reconcile" "$(printf '%s' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
    grep -qv '^coordinate-open guide: ' "$T/open.err" && bad "  ... with nothing on stderr but the guidance" "$(cat "$T/open.err")" \
        || ok "  ... with nothing on stderr but the guidance"
    guided "  ... the import's guidance block" "An import moves a run another host started here."
fi
eq "the run keeps A's stamp" "$S" "$(host_on b koto session list | jq -r --arg s "$S" '.[] | select(.id == $s) | .id')"
eq "every record/ and legs/ key is the same on B" "$SNAP" "$(keys b)"
HASH=$(host_on b bash "$PS/coord-log.sh" template-hash --session "$S")
HOST_WANT=$(printf '%s' "$HOST_A" | jq -cS --arg w "$WS_A" --arg s "$S" --arg h "$HASH" '. + {source_workspace: $w, source_session: $s, template_hash: $h}')
if [ -n "$TAKEOVER" ]; then
    # A taken-over copy is left as it was: its record/host stays A's own, and
    # the new run below is the one that adds the source.
    eq "the copy's record/host is A's own, unchanged" "$(printf '%s' "$HOST_A" | jq -cS .)" "$(host_on b koto context get "$S" record/host | jq -cS .)"
else
    eq "record/host keeps A's facts and adds the source" "$HOST_WANT" "$(host_on b koto context get "$S" record/host | jq -cS .)"
fi
if [ -n "$TAKEOVER" ]; then
    # The new run carries the copy's record and legs: every key but
    # record/meta, which the takeover rewrites, is the same, one entry more is
    # the takeover's, and record/host names A as the source.
    WANT=$(ckeys b)
    S=$SUCC
    GOT=$(ckeys b)
    eq "the new run holds every record/ and legs/ key of the copy but record/meta, the same" "" "$(grep -vxF -f <(printf '%s\n' "$GOT") <<< "$WANT")"
    eq "  ... and one key more, the takeover's entry" takeover "$(grep -vxF -f <(printf '%s\n' "$WANT") <<< "$GOT" | sed 's/^[^ ]* //' | jq -r .kind)"
    eq "  ... and its record/host names A as the source" "$HOST_WANT" "$(host_on b koto context get "$S" record/host | jq -cS .)"
    eq "  ... and its record/meta names B's Claude session as driver" "$B_ID" "$(host_on b koto context get "$S" record/meta | jq -r '.driver // empty')"
    S=$SRC
fi
# koto 0.32.0 keeps an import's source as a read-only predecessor
# (koto_keeps_source): A's copy answers a read and refuses a write; an older
# koto's refuses both.
host_on a koto context get "$S" record/meta > "$T/out" 2>"$T/err"; rc=$?
if koto_keeps_source; then
    eq "A's copy still answers a read with its last pushed copy" "0 $(printf '%s\n' "$SNAP" | sed -n 's|^record/meta ||p')" "$rc $(cat "$T/out")"
else
    eq "A's copy then refuses a read" 2 $rc
    grep -q session_migrated "$T/out" && ok "  ... as session_migrated" || bad "  ... as session_migrated" "$(cat "$T/out" "$T/err")"
fi
printf '{}' | host_on a koto context add "$S" coord/probe.json > "$T/out" 2>"$T/err"; eq "A's copy refuses a write" 2 $?
grep -q session_migrated "$T/out" && ok "  ... as session_migrated" || bad "  ... as session_migrated" "$(cat "$T/out" "$T/err")"
eq "  ... and isn't a live run of the scope on A" "" \
    "$(host_on a bash "$PS/coord-log.sh" live-session --scope-slug "$(bash "$PS/coord-log.sh" slug --scope roadmap --name handover)" --all 2>/dev/null)"
eq "  ... nor a session that holds the scope's record on A" '{"session":null,"action":"none"}' \
    "$(host_on a bash "$PS/state-read.sh" --candidate --scope roadmap --name handover --hash "$HASH" 2>/dev/null | jq -c '{session, action}')"

echo "== 1. the imported session alone carries the stored set =="
if [ -n "$TAKEOVER" ]; then
    # From here on B drives the new run, which opens at the template's first
    # state and reconciles on B from its first ticks, through its find.
    S=$SUCC
    STATE=$(at); i=0
    while [ "$STATE" != reconcile ] && [ -n "$STATE" ] && [ "$i" -lt 20 ] && ! pass_gave_up "$T/tick.err"; do STATE=$(at); i=$((i + 1)); done
    eq "the new run's first ticks bring it to reconcile on B" reconcile "$STATE"
else
    eq "it is at reconcile" reconcile "$(at)"
fi
H=$(handover); eq "the handover read prints" 0 $?
eq "the run's arguments" "--roadmap docs/roadmaps/ROADMAP-handover.md --cap 3" "$(printf '%s' "$H" | jq -r .arguments)"
eq "the cap, as the human lowered it" "1" "$(printf '%s' "$H" | jq -r .cap)"
eq "the worker ids" "worker-f1 worker-f2" "$(printf '%s' "$H" | jq -r '[.workers[].worker] | join(" ")')"
eq "a next step per holding" "waiting on the panel at the head|fix round on the evals, then a ready report" \
    "$(printf '%s' "$H" | jq -r '[.workers[].next] | join("|")')"
eq "the local agent's work, which no holding covers" "fix for the ablation check: ready report, then the merge" \
    "$(printf '%s' "$H" | jq -r '.work[] | select(.kind == "local-agent") | "\(.item): \(.next)"')"
# The writer stamps a Standing row with the minute it is written, so the
# stored set read back carries that minute, not a date the fixture chose.
printf '%s' "$H" | jq -e '.standing[0] | .owner == "the human" and .relayed_by == "the process owner" and (.set | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z$"))' >/dev/null \
    && ok "the standing answer, with who and when" || bad "the standing answer, with who and when" "$(printf '%s' "$H" | jq -c .standing)"
eq "the hold, with who and when" "after-release acme/widgets#12 the human 2026-09-29T20:30Z" \
    "$(printf '%s' "$H" | jq -r '.holds[0] | "\(.hold) \(.on) \(.set_by) \(.set)"')"
eq "the coordinator's address and who has been told it" "lane-v1: worker-f1 worker-f2" \
    "$(printf '%s' "$H" | jq -r '"\(.coordinator): \(.told | join(" "))"')"
# A's start wrote the skill's own rules rows (skill- labels, and workspace-
# ones for any instruction file above the workspace) before the fixture's
# `coordinate` row; the fixture's is the only other rules row.
eq "the crash set: rules, briefs, friction and reports-to" "coordinate sha256:$RULES|lane sha256:$BRIEFS|lane-friction|the human" \
    "$(printf '%s' "$H" | jq -r '[([.rules[] | select(test("^(skill|workspace)-") | not)] | join(",")), (.briefs[0] // ""), .friction, .reports_to] | join("|")')"
# The skill rows are the ones rule-files.sh lists for this plugin tree, so the
# count follows the skill's files rather than a number written here.
host_on a bash "$PS/rule-files.sh" --plugin-root "$PR" > "$T/rule-files" 2> "$T/rule-files.err"
eq "  ... beside the skill- rules rows rule-files.sh lists for A's start" \
    "$(jq -s '[.[] | select(.label | startswith("skill-"))] | length' "$T/rule-files")" \
    "$(printf '%s' "$H" | jq '[.rules[] | select(startswith("skill-"))] | length')"
eq "  ... and where the files live" "$WS_A/rules.md $WS_A/friction.md" "$(printf '%s' "$H" | jq -r '"\(.host["rules:coordinate"]) \(.host.friction)"')"
eq "worker-f1's pushed head" "$SHA_HEAD" "$(run state-holding.sh --topic worker-f1 --read | jq -r .pushed_head)"
eq "and, for the old coordinator, no gaps" "0" "$(printf '%s' "$H" | jq '.gaps | length')"

echo "== 2. a new address holds the gate until each worker is told =="
state --run coordinator lane-v2 --by lane-v2; eq "the replacement writes its own address" 0 $?
if [ -n "$TAKEOVER" ]; then
    # The takeover's entry comes first, numbered after A's last.
    eq "  ... as the entry after the takeover's, itself after A's last (R9)" \
        "$(printf '%06d' $((10#$LAST_A + 2))) takeover" \
        "$(last_entry b) $(host_on b koto context get "$S" "record/entries/$(printf '%06d' $((10#$LAST_A + 1)))" | jq -r .kind)"
else
    eq "  ... as the entry after A's last (R9)" "$(printf '%06d' $((10#$LAST_A + 1)))" "$(last_entry b)"
fi
eq "the gate holds at reconcile" reconcile "$(at --with-data '{"reconciled":"reported"}')"
grep -qF "This run was imported from session \`$SRC\` in workspace \`$WS_A\`, compiled from template \`$HASH\`." <<< "$(host_on b koto context get "$S" reconcile/report.md 2>/dev/null)" \
    && ok "the reconcile report names the source" || bad "the reconcile report names the source" "$(host_on b koto context get "$S" reconcile/report.md 2>&1 | head -5)"
handover --check >/dev/null 2>"$T/gaps"; eq "the check fails" 1 $?
grep -q 'not-told worker-f1' "$T/gaps" && grep -q 'not-told worker-f2' "$T/gaps" \
    && ok "  ... naming each worker still reporting to the old address" || bad "  ... naming each worker still reporting to the old address" "$(cat "$T/gaps")"
state --told worker-f1 --by lane-v2; eq "worker-f1 is told" 0 $?
eq "one untold worker still holds the gate" reconcile "$(at --with-data '{"reconciled":"reported"}')"

echo "== 3. the relay duty =="
state --standing go-ahead --what "release shirabe v0.25.0 once Feature 1 lands" --owner alice --relayed-by lane-v2
eq "the replacement relays it" 0 $?
eq "  ... the person as owner and itself as relayer" "go-ahead alice lane-v2" \
    "$(handover | jq -r '.standing[] | select(.kind == "go-ahead") | "\(.kind) \(.owner) \(.relayed_by)"')"
# An entry's author is the address the record's coordinator row names.
entries | jq -e 'any(.[]; .kind == "go-ahead" and .author == "lane-v2" and (.text | test("Owner: alice\\. Relayed by lane-v2\\.")))' >/dev/null \
    && ok "  ... and the entry tells it, written by the replacement" || bad "  ... and the entry tells it, written by the replacement" "$(entries | jq -c 'map({kind, author, text})')"

echo "== 4. past the gate, the cap is the record's =="
state --told worker-f2 --by lane-v2; eq "worker-f2 is told" 0 $?
eq "the gate passes and the run reaches pick" pick "$(at --with-data '{"reconciled":"reported"}')"
eq "pick's facts carry the cap of one from the record, not the default" 1 \
    "$(host_on b koto context get "$S" coord/pick.json 2>/dev/null | jq -r .cap)"

echo "== 5. a holding with no next step holds the gate =="
state --done "Feature 2"; eq "Feature 2's next step is removed" 0 $?
eq "  ... and the gaps name it" "no-next-step Feature 2" "$(handover | jq -r '[.gaps[].gap] | join(" ")')"
state --work "Feature 2" --kind holding --who worker-f2 --next "a ready report"; eq "a Work row clears it" "" "$(handover | jq -r '[.gaps[].gap] | join(" ")')"
# A record with no role row (a lineage from before the row): the gap no-role,
# fixed through the set-once writer. The row is taken out around the writers,
# as no writer removes it.
host_on b koto context get "$S" record/run | jq -c '[.[] | select(.key != "role")]' > "$T/run.json" \
    && host_on b koto context add "$S" record/run --from-file "$T/run.json" > /dev/null
eq "a record with no role row lists the gap no-role" "no-role" "$(handover | jq -r '[.gaps[].gap] | join(" ")')"
handover --check > /dev/null 2> "$T/gaps"
grep -qF 'no-role: state-stored-set.sh --run role <manager|director> --by <who named it>' "$T/gaps" \
    && ok "  ... with the set-once writer as its fix" || bad "  ... with the set-once writer as its fix" "$(cat "$T/gaps")"
state --run role manager --by "the human"; eq "the fix clears it, and a record with the row lists no no-role" "" "$(handover | jq -r '[.gaps[].gap] | join(" ")')"

echo "== the closing lines name the source =="
eq "coordinate-report.sh prints the import facts" "outcome=stopped|source_workspace=$WS_A|source_session=$SRC|template_hash=$HASH" \
    "$(printf '{"is_terminal":true,"result":{"payload":{"outcome":"stopped"}}}' | host_on b bash "$PS/coordinate-report.sh" --session "$S" | grep -v '^events=\|^findings_open=' | tr '\n' '|' | sed 's/|$//')"

echo "== 6. a run imported at the hub reconciles on its new host =="
eq "pick holds, and the run waits at the hub" wait "$(at --with-data '{"choice":"hold"}')"
WS_B=$(host_ws b)
ON=c
printf '["docs/roadmaps/ROADMAP-handover.md", "--import", "%s", "--from", "%s"]' "$S" "$WS_B" > "$T/args.json"
SRC=$S
if [ -n "$TAKEOVER" ]; then
    # C's opener, as its own Claude session, takes the copy over: the new run
    # opens at the template's first state, not at the hub, so there is no
    # state= or tick= line, and it reconciles on C from its first ticks.
    OUT=$(host_on c env CLAUDE_CODE_SESSION_ID="$C_ID" bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "host C imports it" 0 $?
    eq "  ... and takes the copy over" "imported=$SRC outcome=continued predecessor=$SRC" "$(outline "$OUT" imported outcome predecessor)"
    S=$(sed -n 's/^session=//p' <<< "$OUT")
    [ -n "$S" ] && [ "$S" != "$SRC" ] && ok "  ... into a new run ($S)" || bad "  ... into a new run" "$OUT $(cat "$T/open.err")"
    eq "  ... printing no state= or tick= line" "" "$(grep -E '^(state|tick)=' <<< "$OUT")"
    # The new run has sealed no report anywhere, so the check isn't clear
    # until its own reconcile on C.
    run reconcile-report-get.sh --check >/dev/null 2>&1; eq "the hub's check is not clear on C before the new run's first tick" 1 $?
    STATE=$(at); i=0
    while [ "$STATE" != reconcile ] && [ -n "$STATE" ] && [ "$i" -lt 20 ] && ! pass_gave_up "$T/tick.err"; do STATE=$(at); i=$((i + 1)); done
    eq "the new run's first ticks take it through a full reconcile on C" reconcile "$STATE"
else
    OUT=$(host_on c bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "host C imports it" 0 $?
    grep -qx 'state=wait' <<< "$OUT" && ok "  ... printing that it waits at the hub" || bad "  ... printing that it waits at the hub" "$OUT"
    grep -qx 'tick=moved' <<< "$OUT" && ok "  ... and the tick that comes first" || bad "  ... and the tick that comes first" "$OUT"
    # The hub's directive asks this check on every visit; it reads the run's own
    # keys, so it still says a reconcile is owed when read again, as after a
    # restart, until the reconcile on this host clears it.
    run reconcile-report-get.sh --check >/dev/null 2>&1; eq "the hub's check says a reconcile is owed on C" 3 $?
    run reconcile-report-get.sh --check >/dev/null 2>&1; eq "  ... and still says so when read again" 3 $?
    eq "the moved tick takes it through a full reconcile on C" reconcile "$(at --with-data '{"event":"moved"}')"
fi
run reconcile-report-get.sh --check >/dev/null 2>&1; eq "  ... after which the check is clear" 0 $?
grep -qF "This run was imported from session \`$SRC\` in workspace \`$WS_B\`" <<< "$(host_on c koto context get "$S" reconcile/report.md 2>/dev/null)" \
    && ok "  ... whose report was read on C, naming B as the source" \
    || bad "  ... whose report was read on C, naming B as the source" "$(host_on c koto context get "$S" reconcile/report.md 2>&1 | head -5)"
eq "  ... and the handover read still carries the cap" "1" "$(handover | jq -r .cap)"

echo "== 6b. an answer the handover couldn't read, through the brief to the successor's report =="
# state-handover.sh's output goes through render-brief.sh into a brief, and
# reconcile-report-get.sh reads that brief beside a new listing. The listings are
# testdata/handover-unseen/partly.json and what it becomes once the missing
# answer is read; crates/shirabe/tests/question_listing_form.rs holds that file
# to the program's form.
U="$T/unread"
mkdir -p "$U"
cat > "$U/shirabe" <<EOF
#!/bin/sh
[ "\$1 \$2" = "question pending" ] && [ -s "$U/now.json" ] || exit 1
cat "$U/now.json"
EOF
chmod +x "$U/shirabe"
BRIEF_C="$(host_ws c)/unread-brief.md"
PARTLY="$HERE/testdata/handover-unseen/partly.json"
# to_brief: the handover's fields into a successor's brief, recorded as lane.
to_brief() {
    SHIRABE_BIN="$U/shirabe" handover > "$U/handover.json" 2> "$U/err" || return 1
    jq '{topic: "handover", repo: "acme/widgets", unit: "The roadmap", entry_point: "coordinate",
         entry_args: ["docs/roadmaps/ROADMAP-handover.md"], run_mode: "", role: "manager", grant: ["merge-pr"],
         phase: "executing", authority: "You are working for the owner on acme/widgets.",
         goal: "Continue the roadmap from Feature 2.", checkpoints: ["The PR is ready."], acceptance: ["CI is green."],
         dispatcher_session: "coordinate-roadmap-handover-20260926T070000Z", reports_to: "coord-alpha",
         decisions: [], read_first: [], out_of_scope: [], surfaces: [], standing_rules: []}
        + (with_entries(select(.key == "unseen_unplaced" or .key == "unseen_unread")))' "$U/handover.json" > "$U/input.json" \
        && bash "$PS/render-brief.sh" --input "$U/input.json" --stdout > "$BRIEF_C" 2>> "$U/err" \
        && state --host briefs:lane "$BRIEF_C"
}
report_part() { SHIRABE_BIN="$U/shirabe" run reconcile-report-get.sh --md 2> "$U/err" | awk '/^## Owner answers that/ { on = 1; next } on && NF'; }
ASK="\`shirabe question pending --in $S\`"

cp "$PARTLY" "$U/now.json"
to_brief; eq "the brief is rendered from the handover and recorded" 0 $?
STILL="Not all of them show in the listing now. For one that can't be read, run $ASK again later:
- \`8c41d0aa-w/3\`: answer \`worker-f2:9\` still can't be read (koto_timeout)"
eq "while it can't be read, the successor's report names it once" "$STILL" "$(report_part)"
# The missing answer read: as an answer not marked seen, or as one already seen,
# which the listing shows under answered alone, its place an object.
jq '.partly_read.unseen[0] as $u | .partly_read.answered[0] as $a
    | .listing = "complete" | .unread = [] | .answered_error = null | .unseen_error = null | .partly_read = null | .unplaced = []
    | .answered = [$a, ($a | .identity = "8c41d0aa-w/3" | .answer += {identity: "8c41d0aa-w/3", session: "worker-f2", id: "9"})]
    | .unseen = [$u]' "$PARTLY" > "$U/seen.json"
jq '.answered |= .[:1] | .unseen += [.unseen[0] | .identity = "8c41d0aa-w/3" | .session = "worker-f2" | .id = "9" | .answer = "worker-f2:9"]' "$U/seen.json" > "$U/unseen.json"
ELSEWHERE="An answer given in another session to a question of the earlier run, or of one of its workers, may be missing from this listing."
ALL="All of them can be read now: the listing is complete and shows every answer the brief names. Run $ASK to see them. $ELSEWHERE"
cp "$U/unseen.json" "$U/now.json"; eq "once it is read, under unseen, all can be read" "$ALL" "$(report_part)"
cp "$U/seen.json" "$U/now.json"; eq "  ... and under answered alone" "$ALL" "$(report_part)"
jq '.answered |= .[:1]' "$U/seen.json" > "$U/now.json"
case "$(report_part)" in *"- \`8c41d0aa-w/3\`: answer \`worker-f2:9\` isn't in the listing now."*) ok "  ... and a listing without it doesn't count as read" ;; *) bad "  ... and a listing without it doesn't count as read" "$(report_part)" ;; esac
# A handover whose listing failed names none.
rm -f "$U/now.json"
to_brief; eq "a brief from a handover that couldn't name them is rendered and recorded" 0 $?
cp "$U/seen.json" "$U/now.json"
eq "  ... and its section is a form the report knows" "The brief couldn't name them. The owner's answers can be read now: the listing is complete. $ELSEWHERE" "$(report_part)"

echo "== 7. a discipline rotation on the session: the carry, its gate and the import =="
# docs/designs/current/DESIGN-coordinator-record-teardown.md, Decision 3: host A
# runs a first rotation that sets a hold and a go-ahead and closes; the second
# rotation carries them, and its handover gate holds until a person's go-ahead
# set after its start; host B then imports the second rotation.
ON=a
rota_open() { # rota_open: a run of the rota discipline on host A, its session in S
    printf '["--discipline", "rota", "--host", "acme/widgets", "--role", "manager"]' > "$T/args.json"
    S=$(host_on a bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err" | sed -n 's/^session=//p')
    [ -n "$S" ]
}
rota_open || bad "the first rotation's run opens" "$(cat "$T/open.err")"
R1=$S
eq "the first rotation stops at record_open" record_open "$(at)"
run state-open.sh --role manager --start "$(date -u +%Y-%m-%d)" --end "$(date -u +%Y-%m-%d)" > /dev/null 2> "$T/w.err"
eq "  ... opens in its session" 0 $?
eq "  ... and reaches reconcile" reconcile "$(at --with-data '{"opened":"opened"}')"
jq -n '{hold: "after-cutover", on: "acme/widgets#12", until: "lifted", set_by: "the human", set: "2026-10-01T10:00Z", lifted: ""}' > "$T/rhold.json"
{ run state-hold.sh --add --row-file "$T/rhold.json" \
  && state --standing go-ahead --what "ship the cutover" --owner "the human"; } > /dev/null 2> "$T/w.err"
eq "the first rotation sets a hold and a go-ahead" 0 $?
printf 'The cutover waits on the vendor.\n' > "$T/rwhy.txt"
state --reasoning-file "$T/rwhy.txt"; eq "  ... and closes with its reasoning" 0 $?
rota_open || bad "the second rotation's run opens" "$(cat "$T/open.err")"
R2=$S
[ "$R2" != "$R1" ] && ok "the next start opens the second rotation" || bad "the next start opens the second rotation" "$R2"
eq "  ... whose find reads the predecessor" predecessor_carry "$(at)"
run state-open.sh --carry --role manager > "$T/rcarry.out" 2> "$T/w.err"; eq "  ... and carries it" 0 $?
eq "  ... reporting the hold and the go-ahead" "after-cutover|go-ahead:the human" \
    "$(host_on a koto context get "$R2" coord/predecessor_carry.json | jq -r '"\([.holds[].hold] | join(" "))|\([.standing[] | "\(.kind):\(.owner)"] | join(" "))"')"
eq "  ... and reaches reconcile" reconcile "$(at --with-data '{"carry":"carried"}')"
rgaps() { handover | jq -r '[.gaps[].gap] | join(" ")'; }
case " $(rgaps) " in *" carry-unacknowledged "*) ok "the gate lists carry-unacknowledged" ;; *) bad "the gate lists carry-unacknowledged" "$(rgaps)" ;; esac
eq "  ... though the carry brought the first rotation's go-ahead" "go-ahead" "$(host_on a koto context get "$R2" record/standing | jq -r '.[0].kind')"
state --standing go-ahead --what "the carried hold and go-ahead are acknowledged" --owner "the human"
eq "a person's go-ahead is recorded" 0 $?
case " $(rgaps) " in *" carry-unacknowledged "*) bad "  ... and clears it" "$(rgaps)" ;; *) ok "  ... and clears it" ;; esac
RROT=$(host_on a koto context get "$R2" record/rotation)
ON=b
printf '["--discipline", "rota", "--host", "acme/widgets", "--import", "%s", "--from", "%s"]' "$R2" "$WS_A" > "$T/args.json"
if [ -n "$TAKEOVER" ]; then
    # Taken over by B's opener, as another Claude session, into a new run
    # that carries record/rotation.
    OUT=$(host_on b env CLAUDE_CODE_SESSION_ID="$R_ID" bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "host B imports the second rotation" 0 $?
    R3=$(sed -n 's/^session=//p' <<< "$OUT")
    [ "$(outline "$OUT" imported outcome predecessor)" = "imported=$R2 outcome=continued predecessor=$R2" ] && [ -n "$R3" ] && [ "$R3" != "$R2" ] \
        && ok "  ... taking it over there into a new run" || bad "  ... taking it over there into a new run" "$OUT $(cat "$T/open.err")"
else
    OUT=$(host_on b bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
    eq "host B imports the second rotation" 0 $?
    grep -qx 'resumed=1' <<< "$OUT" && grep -qx "session=$R2" <<< "$OUT" && ok "  ... resuming it there" || bad "  ... resuming it there" "$OUT $(cat "$T/open.err")"
    R3=$R2
fi
eq "  ... its record/rotation reading the same as on A" "$RROT" "$(host_on b koto context get "$R3" record/rotation)"

done_tests handover-engine
