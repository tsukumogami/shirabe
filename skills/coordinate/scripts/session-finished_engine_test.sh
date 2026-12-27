#!/usr/bin/env bash
# session-finished_engine_test.sh -- session-finished.sh on the real koto, in a
# store of its own: the cases that rest on koto's own answers.
# session-finished_test.sh has every refusal, against a stand-in.
#
#   a takeover: the worker's dispatcher drove a coordinator run that another
#     session took over (koto init --continues --supersede). The successor's
#     record is in effect in the first one's anchor, where a reader starting
#     from the worker's origin looks; the first one is refused
#   running it again: nothing new writes nothing; a later turn writes a second
#     record, which counts
#   keep: one in effect refuses, and the command the refusal prints takes it
#     back, for the dispatcher and for a successor, after which the script
#     records; one that koto can't read refuses
#   questions: one raised at the worker's anchor, in a run opened with that
#     anchor, and in a run opened without it, each refuse while open
#   runs: one whose log is damaged, which koto leaves out of its list, is a
#     warning when another holds the worker and a refusal when none does, for
#     each kind of damage; a folder without a log is no run; one that begins
#     once the list is made is judged as any other, and one damaged meanwhile
#     isn't forgotten
#   stored keys: Holdings or a leg key written twice into its file, and a list
#     of keys that is lost, make the run one that can't be read, and whole again
#     it counts as before
#
# The listing of Claude Code's jobs is a stand-in (DC_CLAUDE_CLI), never the
# host's.
#
# Usage: bash skills/coordinate/scripts/session-finished_engine_test.sh
# Skips itself (exit 87) without koto or jq, which run-tests.sh --engine turns
# into a failure.
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
ORIG_PATH=$PATH
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
unset KOTO_STORE KOTO_COMPILED_HASH KOTO_BIN KOTO_DISPATCHER_PREFIX KOTO_RUN_MODE CLAUDE_CODE_SESSION_ID DC_CLAUDE_CLI
export HOME="$T/home" DC_CLAUDE_HOME="$T/claude" TZ=UTC
mkdir -p "$HOME" "$T/work" "$T/bin" "$DC_CLAUDE_HOME/projects/p"
ln -s "$HERE/testdata/gh" "$T/bin/gh"
PATH="$T/bin:$ORIG_PATH"
. "$HERE/../../../scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
. "$HERE/testdata/engine-session.sh"
SCRIPT=${SESSION_FINISHED_SCRIPT:-$HERE/session-finished.sh}
cd "$T/work" || exit 1
git init -q . && git remote add origin https://github.com/acme/widgets.git
STORE=$(dirname "$(koto session dir probe)")
case "$STORE" in
    "$KOTO_TEST_GUARD_DIR"/* | "$T"/*) ;;
    *) echo "FAIL: the koto store is outside the scratch directory; no case ran"; exit 1 ;;
esac

id() { printf '%s-0000-4000-8000-%012d' "$1" "$2"; }
FIRST=$(id f1f1f1f1 1) NEXT=$(id a2a2a2a2 2)
stop() { bad "$1" "${2-}"; cd /; done_tests session-finished-engine; exit 1; }
as() { local who=$1; shift; env CLAUDE_CODE_SESSION_ID="$who" "$@"; }
# anchor <id> [dispatcher id]: the session's anchor.
anchor() { as "$1" env KOTO_DISPATCHER_ANCHOR="${2:+anchor-$2}" koto session anchor open --harness-session "$1" --source startup >/dev/null 2>"$T/err"; }

cat >"$T/listing" <<'EOF'
#!/usr/bin/env bash
cat "$DC_CLAUDE_HOME/agents"
EOF
chmod +x "$T/listing"
export DC_CLAUDE_CLI="$T/listing"
echo '[]' >"$DC_CLAUDE_HOME/agents"
ago() { jq -rn --argjson n "$1" 'now - $n | todate'; }
turn() { # turn <id> <seconds ago>: a prompt and its finished turn, as the job shows them.
    local d="$DC_CLAUDE_HOME/jobs/${1:0:8}" t
    t=$(ago "$2")
    jq -nc --arg t "$t" '{type: "user", timestamp: $t, message: {content: "go on"}},
        {type: "assistant", timestamp: $t, message: {stop_reason: "end_turn", content: []}}' >>"$DC_CLAUDE_HOME/projects/p/$1.jsonl"
    jq -nc --arg s "$1" --arg t "$t" '{state: "done", tempo: "idle", updatedAt: $t, sessionId: $s}' >"$d/state.json"
    jq -nc --arg t "$t" '{state: "done", at: $t}' >>"$d/timeline.jsonl"
    touch -t "$(jq -rn --argjson n "$2" 'now - $n | strftime("%Y%m%d%H%M.%S")')" "$d/state.json" "$d/timeline.jsonl"
}
# worker <id>: dispatched by FIRST, stopped a minute ago with nothing open.
worker() {
    anchor "$1" "$FIRST" || stop "the anchor of $1" "$(cat "$T/err")"
    mkdir -p "$DC_CLAUDE_HOME/jobs/${1:0:8}"
    turn "$1" 60
    jq -c --arg j "${1:0:8}" '. + [{id: $j}]' "$DC_CLAUDE_HOME/agents" >"$T/a" && mv "$T/a" "$DC_CLAUDE_HOME/agents"
}
call() { OUT=$(as "$1" bash "$SCRIPT" "$2" 2>"$T/stderr"); RC=$?; ERR=$(cat "$T/stderr"); }
said() { eq "$1" "$2" "$RC $(printf '%s\n' "$OUT$ERR" | sed -n 's/^session-finished: \(refused: \)\{0,1\}\([a-z-]*\): .*/\2/p' | tail -1)"; [ "$2" = "$RC $(printf '%s\n' "$OUT$ERR" | sed -n 's/^session-finished: \(refused: \)\{0,1\}\([a-z-]*\): .*/\2/p' | tail -1)" ] || printf '     %s\n' "$OUT" "$ERR"; }
# in_effect <worker>: how many finished records on it read as in effect, from
# the dispatcher koto names for the worker.
in_effect() {
    local d
    d=$(koto session origin "anchor-$1" | jq -r .origin.dispatcher)
    koto decisions list "$d" --format v1 --kind judgment | jq --arg w "finished:$1" '[.decisions[] | select(.status == "in-effect" and .decision.subject.what == $w)] | length'
}

anchor "$FIRST" && anchor "$NEXT" || stop "the anchors" "$(cat "$T/err")"
cat >two.md <<'EOF'
---
name: two
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: end
        when:
          done: yes
  end:
    terminal: true
---

## work

Do it.

## end

Done.
EOF

# ---- a worker no run holds, and running it again -----------------------------
W=$(id 10101010 3); worker "$W"
call "$NEXT" "$W"; said "a session that didn't dispatch it" "1 not-dispatcher"
call "$FIRST" "$W"; said "its dispatcher records" "0 recorded"
eq "the record is in effect in the dispatcher's anchor" 1 "$(in_effect "$W")"
call "$FIRST" "$W"; said "again with nothing new" "0 counts"
eq "which writes nothing" 1 "$(in_effect "$W")"
# The first record was made just now, so the later turn has to end after it, and
# then settle: 14 seconds for both.
sleep 14
turn "$W" 11
call "$FIRST" "$W"; said "again after a later turn" "0 recorded"
eq "which writes a second record" 2 "$(in_effect "$W")"
call "$FIRST" "$W"; said "and that one counts" "0 counts"

# ---- keep --------------------------------------------------------------------
W=$(id 20202020 4); worker "$W"
as "$FIRST" koto decisions record "anchor-$FIRST" --kind judgment --outcome settled --subject "what=keep:$W" >/dev/null || stop "a keep"
call "$FIRST" "$W"; said "a keep in effect" "1 keep"
back=$(printf '%s\n' "$ERR" | sed -n 's/.*; \(koto decisions reverse .*\) takes that back.*/\1/p')
[ -n "$back" ] || stop "the refusal gives no command" "$ERR"
as "$FIRST" bash -c "$back" >"$T/back" 2>&1 || bad "the command it gives takes the keep back" "$(cat "$T/back")"
call "$FIRST" "$W"; said "after that command it records" "0 recorded"

W=$(id 70707070 9); worker "$W"
as "$FIRST" koto decisions record "anchor-$FIRST" --kind judgment --outcome settled --subject "what=keep:$W" >"$T/keep" || stop "a keep"
damaged="$STORE/anchor-$FIRST/ctx/koto/decisions/$(jq -r .id "$T/keep")"
cp "$damaged" "$T/whole" && echo '{"kind":' >"$damaged"
call "$FIRST" "$W"; said "a keep koto can't read" "2 decisions"
cp "$T/whole" "$damaged"

# ---- questions ---------------------------------------------------------------
ask() { # ask <worker> <session> [env assignment]
    as "$1" koto decisions record "$2" --kind escalate --outcome escalated --subject question=q --subject text="Which one?" \
        --subject recipient="anchor:anchor-$FIRST" --reason "it has to be chosen" >"$T/ask" 2>&1 || stop "a question in $2" "$(cat "$T/ask")"
}
W=$(id 30303030 5); worker "$W"; ask "$W" "anchor-$W"
call "$FIRST" "$W"; said "a question at the worker's anchor" "1 question"
W=$(id 40404040 6); worker "$W"
as "$W" env KOTO_ANCHOR="anchor-$W" koto init with-anchor --template "$T/work/two.md" >/dev/null 2>"$T/err" || stop "a run" "$(cat "$T/err")"
ask "$W" with-anchor
call "$FIRST" "$W"; said "a question from a run opened with the anchor" "1 question"
W=$(id 50505050 7); worker "$W"
as "$W" koto init without-anchor --template "$T/work/two.md" >/dev/null 2>"$T/err" || stop "a run" "$(cat "$T/err")"
ask "$W" without-anchor
eq "koto lists none at the anchor for a run opened without it" 0 "$(koto decisions open --at "anchor-$W" | jq '.questions | length')"
call "$FIRST" "$W"; said "a question from a run opened without the anchor" "1 question"
as "$W" koto decisions reverse --in without-anchor without-anchor "$(jq -r .id "$T/ask")" --reason "no longer needed" >"$T/back" 2>&1 || bad "the question is taken back" "$(cat "$T/back")"
call "$FIRST" "$W"; said "once that question is taken back it records" "0 recorded"

# ---- a coordinator run, taken over -------------------------------------------
ln -s "$(cd "$HERE/../../.." && pwd -P)" "$T/plugin"
# run <driver> <run> [init flag]...: a run of the shipped coordinate.md.
run() {
    local who=$1 r=$2; shift 2
    # shellcheck disable=SC2086
    as "$who" koto init "$r" --template "$T/plugin/skills/coordinate/koto-templates/coordinate.md" --var SCOPE=roadmap \
        --var ROADMAP=docs/roadmaps/ROADMAP-alpha.md --var HOST_REPO=acme/widgets --var ROADMAP_FORM=feature \
        --var PLUGIN_ROOT="$T/plugin" $KOTO_LEGACY_ENV_ARG "$@" >"$T/err" 2>&1 || stop "the run $r" "$(cat "$T/err")"
}
RUN=coordinate-alpha-20260101T000000Z RUN2=coordinate-alpha-20260102T000000Z BROKEN=coordinate-beta-20260101T000000Z
db_init
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-alpha.md"] = $r' --arg r "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n')"
# holds <run> <driver> <worker>: the run's record, with the worker's row, found
# by the run's first tick.
holds() {
    session_seed "$1" "$(record_json roadmap alpha | jq -c --argjson h "$(holding w1)" '.holdings = [$h]')" >/dev/null 2>"$T/err" || stop "seeding $1" "$(cat "$T/err")"
    koto context get "$1" record/meta | jq -c --arg d "$2" '.driver = $d' >"$T/meta" && koto context add "$1" record/meta --from-file "$T/meta" >/dev/null
    koto context get "$1" record/holdings | jq -c --arg w "$3" '.[0].identity = {session_id: $w}' >"$T/rows" && koto context add "$1" record/holdings --from-file "$T/rows" >/dev/null
    eq "$1 finds its record" reconcile "$(koto next "$1" --no-cleanup 2>"$T/err" | jq -r '.state // empty')"
}
W=$(id 60606060 8); worker "$W"
run "$FIRST" $RUN
holds $RUN "$FIRST" "$W"
call "$NEXT" "$W"; said "a session that doesn't drive the run" "10 driver"
run "$NEXT" $RUN2 --continues $RUN --supersede
call "$FIRST" "$W"; said "the first driver, before the successor has the row" "1 run-taken-over"
holds $RUN2 "$NEXT" "$W"
call "$FIRST" "$W"; said "the first driver, afterwards" "10 driver"
as "$FIRST" koto decisions record "anchor-$FIRST" --kind judgment --outcome settled --subject "what=keep:$W" >/dev/null || stop "a keep for the successor"
call "$NEXT" "$W"; said "a keep refuses the successor too" "1 keep"
back=$(printf '%s\n' "$ERR" | sed -n 's/.*; \(koto decisions reverse .*\) takes that back.*/\1/p')
as "$NEXT" bash -c "$back" >"$T/back" 2>&1 || bad "the command it gives works for the successor" "$(cat "$T/back")"
call "$NEXT" "$W"; said "the successor records" "0 recorded"
eq "a reader starting from the worker's origin sees it" 1 "$(in_effect "$W")"
eq "and nothing went into the successor's own anchor" 0 "$(koto decisions list "anchor-$NEXT" --format v1 | jq '.decisions | length')"

# ---- a run that begins once the list is made -----------
mv "$STORE/$RUN2" "$T/aside"; echo "$STORE/$RUN2" >"$T/back"
cat >"$T/koto-late" <<EOF
#!/usr/bin/env bash
koto "\$@"
rc=\$?
# Only the list itself, and not the look at its help before it.
if [ "\$*" = "session list" ] && [ -e "$T/aside" ]; then
    mv "$T/aside" "\$(cat "$T/back")"
    [ ! -e "$T/damage" ] || echo garbage >"\$(cat "$T/damage")"
fi
exit \$rc
EOF
chmod +x "$T/koto-late"
KOTO_BIN="$T/koto-late" call "$FIRST" "$W"; said "a run that begins once the list is made is found" "10 driver"
[ -d "$STORE/$RUN2" ] || stop "the run came back"

# ---- a damaged run -------------------------------------
run "$FIRST" $BROKEN
W2=$(id 80808080 10); worker "$W2"
# One run begins once the list is made, and the one that holds the worker is
# damaged before the list is made again.
mv "$STORE/$BROKEN" "$T/aside"; echo "$STORE/$BROKEN" >"$T/back"
LOG=$STORE/$RUN2/koto-$RUN2.state.jsonl; echo "$LOG" >"$T/damage"; cp "$LOG" "$T/whole"
KOTO_BIN="$T/koto-late" call "$FIRST" "$W"; said "a run damaged between the two lists isn't forgotten" "2 run-unreadable"
[ -d "$STORE/$BROKEN" ] || stop "the run came back"
cp "$T/whole" "$LOG"; rm "$T/damage"
LOG=$STORE/$BROKEN/koto-$BROKEN.state.jsonl
for how in garbage empty cut; do
    case $how in garbage) echo garbage ;; empty) ;; cut) printf '{"schema_vers' ;; esac >"$LOG"
    call "$NEXT" "$W"; said "a damaged run ($how), and another holds the worker" "0 counts"
    eq "it is named in a warning, once" 1 "$(printf '%s\n' "$ERR" | grep -c "warning: run-unreadable: the coordinator run $BROKEN can't be read")"
    call "$FIRST" "$W2"; said "a damaged run ($how), and none holds the worker" "2 run-unreadable"
done
rm "$LOG"
call "$NEXT" "$W"; said "a folder without a log, and a run holds the worker" "0 counts"
eq "and there is no warning" "" "$ERR"
call "$FIRST" "$W2"; said "a folder without a log hides no run" "1 run-taken-over"

# ---- a run whose stored keys can't be trusted -----------
FIRST=$(id b4b4b4b4 11); anchor "$FIRST" || stop "another dispatcher" "$(cat "$T/err")"
KEYS=coordinate-gamma-20260101T000000Z
W=$(id 90909090 12); worker "$W"
W3=$(id a0a0a0a0 13); worker "$W3"
run "$NEXT" $KEYS
holds $KEYS "$NEXT" "$W"
# twice <key>, whole <key>: the key's content written into it two times over,
# and then as it was.
twice() { koto context get $KEYS "$1" >"$T/one" && cat "$T/one" "$T/one" >"$T/two" && koto context add $KEYS "$1" --from-file "$T/two" >/dev/null 2>"$T/err" || stop "doubling $1" "$(cat "$T/err")"; }
whole() { koto context add $KEYS "$1" --from-file "$T/one" >/dev/null 2>"$T/err" || stop "restoring $1" "$(cat "$T/err")"; }
names() { eq "and the refusal says why" 1 "$(printf '%s\n' "$ERR" | grep -cF "the coordinator run $KEYS can't be read: $1")"; }
call "$FIRST" "$W"; said "a sound run holds the worker by its row" "10 driver"
twice record/holdings
call "$FIRST" "$W"; said "the same with its Holdings doubled" "2 run-unreadable"
eq "and the refusal names the key" 1 "$(printf '%s\n' "$ERR" | grep -cF "record/holdings isn't exactly one JSON document")"
whole record/holdings
koto context get $KEYS record/holdings | jq -c '.[0] |= (del(.identity) | .return_path = "leg req:l")' >"$T/rows" && koto context add $KEYS record/holdings --from-file "$T/rows" >/dev/null
jq -nc --arg h "$W" '{request: "req", leg: "l", topic: "w1", harness_id: $h}' >"$T/leg" && koto context add $KEYS legs/req/l --from-file "$T/leg" >/dev/null
call "$FIRST" "$W"; said "a sound run holds the worker by its leg" "10 driver"
twice legs/req/l
call "$FIRST" "$W"; said "the same with the leg key doubled" "2 run-unreadable"
names "legs/req/l isn't exactly one JSON object"
whole legs/req/l
call "$FIRST" "$W"; said "the leg key whole again" "10 driver"
mv "$STORE/$KEYS/ctx/manifest.json" "$T/manifest" || stop "koto keeps its list of keys elsewhere"
eq "koto answers with no keys when its list is lost" 0 "$(koto context list $KEYS | jq length)"
call "$FIRST" "$W"; said "the list of the run's keys lost" "2 run-unreadable"
names "its list of stored keys is lost"
mv "$T/manifest" "$STORE/$KEYS/ctx/manifest.json"
call "$FIRST" "$W"; said "the list back" "10 driver"
call "$FIRST" "$W3"; said "a worker no run holds still gets its record" "0 recorded"
eq "without a warning" "" "$ERR"
cd / || exit 1
done_tests session-finished-engine
