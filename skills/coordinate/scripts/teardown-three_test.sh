#!/usr/bin/env bash
# teardown-three_test.sh -- one teardown pass over three workers
# (docs/designs/current/DESIGN-coordinator-teardown-question.md): `teardown-pass.sh run
# --cleanup` for each of a finished-and-merged worker (w5), a stopped worker
# whose instance holds an unpushed commit (w6), and a worker still running (w7),
# in one scratch workspace with a stand-in niwa, Claude Code and gh.
#
# Everything the run touches is under this test's own temporary directory. The
# niwa stand-in logs every call and records a violation when it is called from,
# or told about, a path outside that directory, or asked to destroy.
#
# Covers:
#   - w5 is removed without a question and its row is retired;
#   - w6's instance stays on disk, the record entry names the commit niwa's
#     held items name, and its row stays;
#   - w7 is recorded as live (not a defect), niwa is never asked about it, and
#     its instance, job and row are untouched;
#   - w6 passed over again, twice, with a question of its worker waiting on a
#     person: the question isn't carried and the record names it once;
#   - the same for w10, whose Claude Code session was removed by hand, and a
#     question missing from the person's list refuses before niwa is asked;
#   - no other case routes anyone to a person: no question, no pending owner request,
#     no surface or reserved-step wording in any pass output or record entry.
#
# Usage: bash skills/coordinate/scripts/teardown-three_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P)

PLUGIN="$T/plugin/skills/coordinate/scripts"
mkdir -p "$PLUGIN" "$T/bin" "$T/ws/.niwa"
cp "$HERE"/*.sh "$HERE"/*.jq "$HERE"/*.tsv "$PLUGIN/"
cp -R "$HERE/testdata" "$PLUGIN/testdata"
mkdir -p "$T/plugin/scripts"
cp -R "$HERE/../../../scripts/lib" "$T/plugin/scripts/lib"
# The sealed verdict reader prints the verdict of the unit the pass is for.
cat >"$PLUGIN/teardown-handoff.sh" <<'EOF'
#!/usr/bin/env bash
cat "$VERDICT_FILE"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$PLUGIN/unit-cost.sh"
: >"$T/ws/.niwa/workspace.toml"
: >"$T/ws/.niwa/instance.json"

export HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"
export STUB="$T/st" SCRATCH="$T" VERDICT_FILE="$T/verdict"
export TEARDOWN_CLAUDE_HOME="$HOME/.claude" TEARDOWN_KOTO_SESSIONS="$T/ksess" TEARDOWN_ARCHIVE_DIR="$T/archive" KOTO_REQUESTS="$T/requests"

# niwa: `list --json` prints $STUB/niwa.json; `cleanup` logs its call, checks
# it stays in the scratch root and answers from the instance's own mode file:
# w5 removes itself, w6 is held for an unpushed commit. Anything else, destroy
# in particular, is logged and fails.
cat >"$T/bin/niwa" <<'EOF'
#!/usr/bin/env bash
violate() { echo "$*" >>"$SCRATCH/violations"; }
case "$1" in
    list) cat "$STUB/niwa.json" ;;
    reap)
        # The removal question: removable, logged apart from the cleanup calls.
        echo "niwa reap $*" >>"$STUB/reap.log"
        for last; do :; done
        jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: true, removal_answer: "removed", checks: []}]}' ;;
    cleanup)
        echo "niwa $*" >>"$STUB/log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        shift
        name="" ws=""
        while [ $# -gt 0 ]; do
            case "$1" in
                --json) ;;
                --workspace) ws=$2; shift ;;
                *) name=$1 ;;
            esac
            shift
        done
        case "$ws" in "$SCRATCH"/*) ;; *) violate "workspace $ws" ;; esac
        case "$name" in
            tsuku+w5)
                rm -rf "$SCRATCH/inst/w5"
                jq -c 'map(select(.name != "tsuku+w5"))' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
                jq -c 'map(select(.id != "4b3597d2"))' "$STUB/agents.json" >"$STUB/agents.tmp" && mv "$STUB/agents.tmp" "$STUB/agents.json"
                echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"4b3597d2"},"records":[{"name":"agent-entry","outcome":"removed"},{"name":"instance","outcome":"removed"},{"name":"session-record","outcome":"removed"}],"removal_answer":"removed"}' ;;
            tsuku+w6)
                echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"unpushed-work","detail":"1 repository holds work","losses":[{"repo":"widgets","kind":"unpushed","detail":"1 commit on feat/w6: 9f3c2ab1d4e5"}],"records":[],"removal_answer":"held"}'; exit 1 ;;
            tsuku+w9)
                rm -rf "$SCRATCH/inst/w9"
                jq -c 'map(select(.name != "tsuku+w9"))' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
                echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"8f7931b6"},"records":[{"name":"agent-entry","outcome":"already-gone"},{"name":"instance","outcome":"removed"},{"name":"session-record","outcome":"removed"}],"removal_answer":"removed"}' ;;
            tsuku+w11)
                # What the pass wrote before it asked: the unit's file list.
                if [ -f "$KOTO_STORE/context/$SR/coord/unit_files/w11" ]; then
                    echo "unit_files at the ask: $(tr '\n' ' ' <"$KOTO_STORE/context/$SR/coord/unit_files/w11")" >>"$STUB/log"
                else
                    echo "unit_files at the ask: none" >>"$STUB/log"
                fi
                rm -rf "$SCRATCH/inst/w11"
                jq -c 'map(select(.name != "tsuku+w11"))' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
                echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"3c2d1e0f"},"records":[{"name":"agent-entry","outcome":"already-gone"},{"name":"instance","outcome":"removed"},{"name":"session-record","outcome":"removed"}],"removal_answer":"removed"}' ;;
            tsuku+w10)
                echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"unpushed-work","detail":"1 repository holds work","losses":[{"repo":"widgets","kind":"unpushed","detail":"1 commit on feat/w10: 7a1d3e5f9b20"}],"records":[{"name":"agent-entry","outcome":"already-gone"}],"removal_answer":"held"}'; exit 1 ;;
            *) violate "name $name" ;;
        esac ;;
    *) echo "niwa $*" >>"$STUB/log"; echo "niwa $*" >>"$STUB/other"; exit 97 ;;
esac
EOF
cat >"$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    agents) cat "$STUB/agents.json" ;;
    *) echo "claude $*" >>"$STUB/log"; exit 97 ;;
esac
EOF
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    "pr view 600 --repo acme/widgets --json state,mergeCommit"|"pr view 601 --repo acme/widgets --json state,mergeCommit"|"pr view 602 --repo acme/widgets --json state,mergeCommit")
        echo '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"}}' ;;
    "api repos/acme/widgets/issues/comments/"[123]) echo '{"body":"handed off"}' ;;
    "pr list --repo acme/widgets --head feat/w11 "*)
        echo '[{"headRepositoryOwner":{"login":"acme"},"files":[{"path":"notes/w11.md"},{"path":"docs/w11.md"}]}]' ;;
    *) exec "$TESTDATA_GH" "$@" ;;
esac
EOF
export TESTDATA_GH="$HERE/testdata/gh"
chmod +x "$PLUGIN"/*.sh "$T/bin"/*
PATH="$T/bin:$PATH"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
KS=keyseal:7:0000000000000000000000000000000000000000000000000000000000000000
W_RM=(--scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks)
hw() { RS_SESSION=$SR bash "$PLUGIN/state-holding.sh" "${W_RM[@]}" "$@"; }
rows() { session_state "$SR" | jq -r '.holdings | map(.worker) | join(" ")'; }
entries() { bash "$PLUGIN/state-entry.sh" --session "$SR" --list 2>/dev/null; }
cleanup_calls() { grep -c "^niwa cleanup .* $1\$" "$STUB/log"; }

# unit <topic> <job id> <state> <comment>: one worker's instance, job,
# transcript, verdict file ($T/v-<topic>) and the two listings' rows.
UNITS=""
unit() {
    local w=$1 jid=$2 st=$3 cid=$4 ip="$T/inst/$1" sid enc tr
    sid=$jid-6184-4a48
    enc=$(printf '%s' "$ip" | sed 's/[^A-Za-z0-9]/-/g')
    tr="$HOME/.claude/projects/$enc/$sid.jsonl"
    mkdir -p "$ip" "$HOME/.claude/projects/$enc" "$HOME/.claude/jobs/$jid"
    printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:00:30.000Z","message":{"id":"m1","usage":{"input_tokens":1,"output_tokens":7}}}\n' "$ip" >"$tr"
    printf '{"state":"%s","createdAt":"2026-10-01T09:00:00.000Z","sessionId":"%s"}\n' "$st" "$sid" >"$HOME/.claude/jobs/$jid/state.json"
    printf 'topic %s\ninstance tsuku+%s %s\njob %s %s\ntranscript %s\npr acme/widgets#60%s 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/60%s#issuecomment-%s\nkeyseal %s\n' \
        "$w" "$w" "$ip" "$jid" "$sid" "$tr" "$((cid - 1))" "$((cid - 1))" "$cid" "$KS" >"$T/v-$w"
    jq -c --arg n "tsuku+$w" --arg p "$ip" '. + [{name: $n, path: $p}]' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
    jq -c --arg p "$ip" --arg s "$sid" --arg j "$jid" --arg st "$st" '. + [{id: $j, cwd: $p, sessionId: $s, state: $st}]' "$STUB/agents.json" >"$STUB/agents.tmp" && mv "$STUB/agents.tmp" "$STUB/agents.json"
    UNITS="$UNITS $w"
}

# nojob_unit <topic> <comment>: a finished worker whose Claude Code job entry was
# removed by hand: the instance and niwa's row stay, Claude Code lists nothing
# for it, and the verdict says `job -` with no transcript.
nojob_unit() {
    local w=$1 cid=$2 ip="$T/inst/$1"
    mkdir -p "$ip"
    printf 'topic %s\ninstance tsuku+%s %s\njob -\npr acme/widgets#60%s 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/60%s#issuecomment-%s\nkeyseal %s\n' \
        "$w" "$w" "$ip" "$((cid - 1))" "$((cid - 1))" "$cid" "$KS" >"$T/v-$w"
    jq -c --arg n "tsuku+$w" --arg p "$ip" '. + [{name: $n, path: $p}]' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
}

mkdir -p "$STUB" "$T/ksess"
: >"$STUB/log"
echo '[]' >"$STUB/niwa.json"
echo '[]' >"$STUB/agents.json"
unit w5 4b3597d2 done 1
unit w6 5c4608e3 stopped 2
unit w7 6d5719f4 running 3
# w7's listing row has a live pid, as a running Claude Code job's does: this
# shell's own, so it is alive for as long as the test runs.
jq -c --argjson pid "$$" 'map(if .id == "6d5719f4" then . + {pid: $pid} else . end)' "$STUB/agents.json" >"$STUB/agents.tmp" && mv "$STUB/agents.tmp" "$STUB/agents.json"
nojob_unit w9 1
nojob_unit w10 2
db_init
found_session "$SR" "$(roadmap_vars plugin-system)"
seed_session "$SR" "$(record_json roadmap plugin-system | jq -c \
    --argjson a "$(holding w5 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson b "$(holding w6 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson c "$(holding w7 '{"verified_head":"","pull_request":""}')" \
    --argjson d "$(holding w9 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson e "$(holding w10 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" '.holdings = [$a, $b, $c, $d, $e]')"

# pass <topic>: one pass for that unit, with stdin holding a typed
# confirmation niwa must not read. RC, OUT, LAST.
# shellcheck disable=SC2034 # ERR is there to read when a case fails
pass() {
    OUT=$(printf 'tsuku+%s\n' "$1" | (cd "$T/ws" && VERDICT_FILE="$T/v-$1" bash "$PLUGIN/teardown-pass.sh" run --cleanup --session "$SR" --keyseal "$KS" 2>"$STUB/err"))
    RC=$?
    ERR=$(cat "$STUB/err")
    LAST=$(printf '%s\n' "$OUT" | tail -n 1)
    ALL="$ALL
$OUT
$ERR"
}
ALL=""

echo "== the three passes =="
eq "before: the record holds all five rows" "w5 w6 w7 w9 w10" "$(rows)"
pass w5
W5ANS=$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json" 2>/dev/null)
case "$LAST" in "teardown-pass: done "*) ok "w5: the pass prints done"; eq "w5: exits 0" 0 "$RC" ;; *) bad "w5: the pass prints done" "$RC $LAST $ERR" ;; esac
pass w6
eq "w6: the pass exits 2 (held, left as it was)" 2 "$RC"
case "$LAST" in *"incomplete at ask: held"*) ok "w6: the last line says held at ask" ;; *) bad "w6: the last line says held at ask" "$LAST" ;; esac
pass w7
eq "w7: the pass exits 3 (live)" 3 "$RC"
case "$LAST" in "teardown-pass: live: "*) ok "w7: the last line says live" ;; *) bad "w7: the last line says live" "$LAST $ERR" ;; esac

# w8: a worker whose job state can't be read is not live; the pass refuses it
# as it always did, and no live entry is written for it.
unit w8 7e6820a done 3
printf 'not json\n' >"$HOME/.claude/jobs/7e6820a/state.json"
LIVE_BEFORE=$(entries | jq '[.[] | select(.text | startswith("Teardown live:"))] | length')
pass w8
eq "w8: an unreadable job state is refused (exit 1), not live" 1 "$RC"
case "$LAST" in "teardown-pass: refused: job 7e6820a is no longer finished: "*) ok "w8: the last line is the refusal" ;; *) bad "w8: the last line is the refusal" "$LAST" ;; esac
eq "w8: no live entry was written for it" "$LIVE_BEFORE" "$(entries | jq '[.[] | select(.text | startswith("Teardown live:"))] | length')"
eq "w8: niwa was never asked about it" 0 "$(cleanup_calls tsuku+w8)"

echo "== w5, the finished and merged worker =="
[ ! -e "$T/inst/w5" ] && ok "the instance is gone" || bad "the instance is gone" "$T/inst/w5"
eq "niwa was asked about it once" 1 "$(cleanup_calls tsuku+w5)"
eq "its stored answer said removed" removed "$W5ANS"
ls -d "$T/archive"/w5-4b3597d2 >/dev/null 2>&1 && ok "its archive is kept" || bad "its archive is kept" "$(ls "$T/archive" 2>&1)"
(cd "$T/ws" && VERDICT_FILE="$T/v-w5" hw --topic w5 --retire) >"$T/retire.out" 2>"$T/retire.err"
eq "--retire takes its row out of the record" "0 w6 w7 w9 w10" "$? $(rows)"

echo "== w6, the stopped worker with an unpushed commit =="
[ -d "$T/inst/w6" ] && ok "the instance is still on disk" || bad "the instance is still on disk" ""
eq "niwa was asked about it once" 1 "$(cleanup_calls tsuku+w6)"
eq "niwa still lists it and Claude Code still lists its job" "1 1" \
    "$(jq '[.[] | select(.name == "tsuku+w6")] | length' "$STUB/niwa.json") $(jq '[.[] | select(.id == "5c4608e3")] | length' "$STUB/agents.json")"
HELD=$(entries | jq -r '[.[] | select(.text | startswith("Teardown held:"))] | map(.text) | join("\n")')
case "$HELD" in *9f3c2ab1d4e5*) ok "the record entry names the unpushed commit" ;; *) bad "the record entry names the unpushed commit" "$HELD" ;; esac
case "$HELD" in *tsuku+w6*) ok "  ... and the instance" ;; *) bad "  ... and the instance" "$HELD" ;; esac
eq "the held answer is stored with its item" "held 1" \
    "$(jq -r '"\(.answer) \(.losses | length)"' "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
case " $(rows) " in *" w6 "*) ok "its row stays in the record" ;; *) bad "its row stays in the record" "$(rows)" ;; esac

echo "== w7, the running worker =="
eq "niwa was never asked about it" 0 "$(cleanup_calls tsuku+w7)"
[ -d "$T/inst/w7" ] && ok "the instance is untouched" || bad "the instance is untouched" ""
eq "niwa and Claude Code still list it" "1 1" \
    "$(jq '[.[] | select(.name == "tsuku+w7")] | length' "$STUB/niwa.json") $(jq '[.[] | select(.id == "6d5719f4")] | length' "$STUB/agents.json")"
ls -d "$T/archive"/w7-* >/dev/null 2>&1 && bad "nothing was archived for it" "$(ls "$T/archive")" || ok "nothing was archived for it"
LIVE=$(entries | jq -r '[.[] | select(.text | startswith("Teardown live:"))] | map(.text) | join("\n")')
case "$LIVE" in *tsuku+w7*) ok "the record has a live entry for it" ;; *) bad "the record has a live entry for it" "$LIVE" ;; esac
entries | jq -e '[.[] | select(.kind | test("defect"))] | length == 0' >/dev/null && ok "no entry is a defect" || bad "no entry is a defect" "$(entries)"
case " $(rows) " in *" w7 "*) ok "its row stays in the record" ;; *) bad "its row stays in the record" "$(rows)" ;; esac

echo "== w9, the hand-removed session with nothing left in the instance =="
pass w9
case "$LAST" in "teardown-pass: done"*) ok "w9: the pass prints done"; eq "w9: exits 0" 0 "$RC" ;; *) bad "w9: the pass prints done" "$RC $LAST $ERR" ;; esac
eq "niwa was asked about it once" 1 "$(cleanup_calls tsuku+w9)"
[ ! -e "$T/inst/w9" ] && ok "the instance is gone" || bad "the instance is gone" "$T/inst/w9"
eq "its stored answer said removed" removed "$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json" 2>/dev/null)"
ls -d "$T/archive"/w9-* >/dev/null 2>&1 && bad "nothing was archived for it" "$(ls "$T/archive")" || ok "nothing was archived for it"
(cd "$T/ws" && VERDICT_FILE="$T/v-w9" bash "$PLUGIN/teardown-pass.sh" check --session "$SR" --topic w9) >"$T/check.out" 2>&1
eq "the check confirms its teardown" 0 "$?"
(cd "$T/ws" && VERDICT_FILE="$T/v-w9" hw --topic w9 --retire) >"$T/retire.out" 2>"$T/retire.err"
eq "--retire takes its row out of the record" "0 w6 w7 w10" "$? $(rows)"

echo "== w10, the hand-removed session with an unpushed commit =="
pass w10
eq "w10: the pass exits 2 (held, left as it was)" 2 "$RC"
case "$LAST" in *"incomplete at ask: held"*) ok "w10: the last line says held at ask" ;; *) bad "w10: the last line says held at ask" "$LAST" ;; esac
[ -d "$T/inst/w10" ] && ok "the instance is still on disk" || bad "the instance is still on disk" ""
eq "niwa was asked about it once" 1 "$(cleanup_calls tsuku+w10)"
HELD10=$(entries | jq -r '[.[] | select(.text | startswith("Teardown held:"))] | map(.text) | join("\n")')
case "$HELD10" in *7a1d3e5f9b20*) ok "the record entry names the unpushed commit" ;; *) bad "the record entry names the unpushed commit" "$HELD10" ;; esac
eq "the held answer is stored with its item" "held 1" \
    "$(jq -r '"\(.answer) \(.losses | length)"' "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
case " $(rows) " in *" w10 "*) ok "its row stays in the record" ;; *) bad "its row stays in the record" "$(rows)" ;; esac

echo "== w11, a stopped worker the pass lists files for before it asks =="
# The pass writes coord/unit_files/<topic> (unit-files.sh) before the first
# ask, so an act that has to commit a held unit's work finds the list; niwa's
# stand-in records what the key held when it was asked. The same pass is the
# hand-removed case beside w9: niwa's own answer says the agent entry was
# already gone, and the row retires like a removal.
nojob_unit w11 3
holding w11 '{"branch":"feat/w11","verified_head":"3333333333333333333333333333333333333333","pull_request":""}' >"$T/w11-row.json"
hw --topic w11 --row-file "$T/w11-row.json" >/dev/null 2>&1
export SR KOTO_STORE
eq "before: no file list exists for it" "" "$(ls "$KOTO_STORE/context/$SR/coord/unit_files" 2>/dev/null | grep -x w11)"
pass w11
case "$LAST" in "teardown-pass: done"*) ok "w11: the pass prints done"; eq "w11: exits 0" 0 "$RC" ;; *) bad "w11: the pass prints done" "$RC $LAST $ERR" ;; esac
eq "w11: the file list was there when niwa was asked, one line per file of its pull requests" \
    "unit_files at the ask: widgets/docs/w11.md widgets/notes/w11.md " "$(grep '^unit_files at the ask' "$STUB/log")"
eq "w11: the list stays in the record after the pass" "widgets/docs/w11.md widgets/notes/w11.md" \
    "$(koto context get "$SR" coord/unit_files/w11 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
eq "w11: niwa's already-gone agent entry reads as a removal, not a defect" removed \
    "$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json" 2>/dev/null)"
(cd "$T/ws" && VERDICT_FILE="$T/v-w11" bash "$PLUGIN/teardown-pass.sh" check --session "$SR" --topic w11) >"$T/check.out" 2>&1
eq "w11: the check confirms its teardown" 0 "$?"
(cd "$T/ws" && VERDICT_FILE="$T/v-w11" hw --topic w11 --retire) >"$T/retire.out" 2>"$T/retire.err"
eq "w11: --retire takes its row out of the record" "0 w6 w7 w10" "$? $(rows)"

echo "== a verdict with no job and a job now listed is refused =="
unit_back=$(jq -c --arg p "$T/inst/w10" '. + [{id: "9a8b7c6d", cwd: $p, sessionId: "9a8b7c6d-6184-4a48", state: "done"}]' "$STUB/agents.json")
printf '%s\n' "$unit_back" >"$STUB/agents.json"
pass w10
eq "a job listed for a no-job verdict: the pass refuses (exit 1)" 1 "$RC"
eq "niwa was not asked again" 1 "$(cleanup_calls tsuku+w10)"

echo "== nobody is asked =="
grep -qi 'question\|surface\|reserved\|handed.over\|person' <<<"$ALL" && bad "no pass output routes anyone to a person" "$ALL" || ok "no pass output routes anyone to a person"
entries | jq -r '.[].text' | grep -i 'surface\|reserved\|hand.\?over' >/dev/null && bad "no record entry routes anyone to a person" "$(entries)" || ok "no record entry routes anyone to a person"
[ -z "$(ls "$KOTO_STORE/context/$SR" 2>/dev/null | grep -i 'question\|owner')" ] && ok "no question or owner request exists" || bad "no question or owner request exists" "$(ls "$KOTO_STORE/context/$SR")"

echo "== w6 again, with a question of its worker waiting on a person =="
# The record entry here goes through the real state-entry.sh. niwa still holds
# w6, so each pass stops after the entry, and the second adds none. The
# stand-in answers the question reads and the origin, refuses a carry, and hands
# the rest to koto.
QID=$(printf '%08x-%04x-4%03x-8%03x-%012x' 1 2 3 4 5)/000000000004
jq -nc --arg q "$QID" '{v: 1, questions: [{identity: $q, id: "000000000004", session: "w6-run",
    addressee: {kind: "person", handle: "owner", typed: true}}]}' >"$T/question.json"
cat >"$T/qkoto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$3 \$4" in
    "decisions open --at w6-run"|"decisions open --at $SR"|"decisions open --person=owner ") cat "$T/question.json" ;;
    "decisions open --at w10-run") cat "$T/at.json" ;;
    "decisions history "*) echo '{"v":1,"open":true,"addressee":{"kind":"person","handle":"owner","typed":true},"entries":[]}' ;;
    "decisions list "*) echo '{"v":1,"decisions":[]}' ;;
    "decisions carry "*) echo "koto \$*" >>"\$STUB/carries"; exit 1 ;;
    "decisions raised "*) echo '{"v":1,"session":"w6-run","needs":[]}' ;;
    "session origin "*) echo '{"origin":{"state":"root"}}' ;;
    *) exec koto "\$@" ;;
esac
EOF
chmod +x "$T/qkoto"
mkdir -p "$T/ksess/w6-run"
jq -nc --arg e "$T/inst/w6" '{schema_version: 1, workflow: "w6-run", template_name: "work-on", template_source_file: "work-on.md", execution_dir: $e}' \
    >"$T/ksess/w6-run/koto-w6-run.state.jsonl"
left_entries() { entries | jq -r --arg q "$QID" '[.[] | select(.text | contains($q)) | .text] | join("\n")'; }
export KOTO="$T/qkoto"
pass w6
eq "the pass goes on past the question and ends as before (held)" "2 1" "$RC $(printf '%s' "$LAST" | grep -c 'incomplete at ask: held')"
WANT="Open question $QID stays with person:owner: its unit, w6, is being torn down and the session that asked is over, so this session acts on the answer. Read it with: koto decisions history $QID"
eq "the record names the question left with the owner" "$WANT" "$(left_entries)"
pass w6
eq "a second pass ends the same way" 2 "$RC"
eq "  ... and the record still names the question once" "$WANT" "$(left_entries)"
[ ! -e "$STUB/carries" ] && ok "  ... and no pass tried to carry it" || bad "  ... and no pass tried to carry it" "$(cat "$STUB/carries")"

echo "== w10 again, its session removed by hand, with a question waiting on a person =="
# Claude Code lists no job for it, but its koto session is still in the store.
echo '[]' >"$STUB/agents.json"
rm -r "$T/ksess/w6-run"
mkdir -p "$T/ksess/w10-run"
jq -nc --arg e "$T/inst/w10" '{schema_version: 1, workflow: "w10-run", template_name: "work-on", template_source_file: "work-on.md", execution_dir: $e}' \
    >"$T/ksess/w10-run/koto-w10-run.state.jsonl"
QID=${QID%4}8
jq -c --arg q "$QID" '.questions[0] |= (.identity = $q | .id = "000000000008" | .session = "w10-run")' "$T/question.json" >"$T/q.tmp"
echo '{"v":1,"questions":[]}' >"$T/question.json"
mv "$T/q.tmp" "$T/at.json"
pass w10
eq "a question missing from the person's list refuses the pass, before niwa is asked" "1 1 " "$RC $(cleanup_calls tsuku+w10) $(left_entries)"
cp "$T/at.json" "$T/question.json"
pass w10
eq "with it there the pass asks niwa and ends as before (held)" "2 2" "$RC $(cleanup_calls tsuku+w10)"
pass w10
unset KOTO
eq "  ... and after a second pass the record names the question once" \
    "Open question $QID stays with person:owner: its unit, w10, is being torn down and the session that asked is over, so this session acts on the answer. Read it with: koto decisions history $QID" "$(left_entries)"
grep -q 'destroy\|^claude rm' "$STUB/log" && bad "niwa destroy and claude rm were never called" "$(cat "$STUB/log")" || ok "niwa destroy and claude rm were never called"
[ -z "$(cat "$T/violations" 2>/dev/null)" ] && ok "nothing was called outside the scratch root" || bad "nothing was called outside the scratch root" "$(cat "$T/violations")"
done_tests teardown-three_test
