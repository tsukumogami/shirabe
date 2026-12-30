#!/usr/bin/env bash
# seat-evidence_test.sh -- seat-evidence.sh finds the log of the reviewer an
# agent id names and says what it shows: seen with the model that answered,
# unchecked with the reason, or exit 1 when the id leads to no log.
#
# The logs are made up, in a config directory of the test's own. In the first
# cases every other file beside the one named is a pipe nobody writes to, so a
# script that opened one would hang, and the watchdog would fail the case.
#
# Usage: bash skills/coordinate/scripts/seat-evidence_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
SE="$HERE/seat-evidence.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/seat-evidence-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

export CLAUDE_CONFIG_DIR="$T/config" CLAUDE_CODE_SESSION_ID=session-one
OWN="$T/config/projects/proj/session-one/subagents"
OTHER="$T/config/projects/other/session-two/subagents"
mkdir -p "$OWN" "$OTHER"
H=1111111111111111111111111111111111111111

# log <file> <agent> <model>...: a made-up log: the prompt, naming the head,
# then one answer for each model, at t1, t2 and so on.
log() {
    local f=$1 a=$2 m n=0; shift 2
    jq -nc --arg a "$a" --arg h "$H" '{type: "user", agentId: $a, timestamp: "t0", message: {content: "Review \($h). private words"}}' > "$f"
    for m in "$@"; do
        n=$((n + 1))
        jq -nc --arg a "$a" --arg m "$m" --arg t "t$n" '{type: "assistant", agentId: $a, timestamp: $t, message: {model: $m, content: "private words"}}' >> "$f"
    done
}
# look <agent> [head]: the exit code and what it printed, stopped after ten
# seconds (137 then). With set -m the script and the watchdog each get a process
# group of their own, so stopping one takes what it started with it.
look() {
    local rc
    (
        set -m
        bash "$SE" --agent "$1" --head "${2:-$H}" < /dev/null > "$T/out" 2> "$T/err" & run=$!
        { sleep 10; kill -KILL -- "-$run"; } < /dev/null > /dev/null 2>&1 & dog=$!
        wait "$run"; rc=$?
        kill -KILL -- "-$dog"; wait "$dog"
        exit "$rc"
    ) 2> /dev/null; rc=$?
    printf '%s %s' "$rc" "$(cat "$T/out")"
}
# field <jq> <answer>: a field of what look printed.
field() { printf '%s' "${2#* }" | jq -r "$1"; }

mkfifo "$OWN/agent-beside.jsonl" "$OWN/agent-own01.meta.json" "$OTHER/agent-beside2.jsonl" "$OTHER/agent-far01.meta.json" \
    "$T/config/projects/proj/session-one.jsonl"

log "$OWN/agent-own01.jsonl" own01 claude-opus-5-6 claude-opus-5-6
GOT=$(look own01)
eq "a log under this session: seen, on its model, opening no other file" "0 seen claude-opus-5-6" "${GOT%% *} $(field '"\(.result) \(.model)"' "$GOT")"
eq "  ... with the session, the times and the prompt's head" "session-one t1 t2 true" "$(field '"\(.session) \(.first) \(.last) \(.names_head)"' "$GOT")"
eq "  ... with the log's size" "$(wc -c < "$OWN/agent-own01.jsonl" | tr -d ' ')" "$(field .bytes "$GOT")"
if command -v sha256sum >/dev/null 2>&1; then SUM=$(sha256sum < "$OWN/agent-own01.jsonl"); else SUM=$(shasum -a 256 < "$OWN/agent-own01.jsonl"); fi
eq "  ... and its digest" "${SUM%% *}" "$(field .sha256 "$GOT")"
case "$GOT$(cat "$T/err")" in *"private words"*) bad "  ... and none of its lines" "$GOT" ;; *) ok "  ... and none of its lines" ;; esac
GOT=$(look own01 2222222222222222222222222222222222222222)
eq "a prompt that names another head: seen, names_head false" "seen false" "$(field '"\(.result) \(.names_head)"' "$GOT")"

log "$OTHER/agent-far01.jsonl" far01 claude-sonnet-5-6
GOT=$(look far01)
eq "a log under another session of this machine: seen there" "0 seen session-two" "${GOT%% *} $(field '"\(.result) \(.session)"' "$GOT")"

GOT=$(look far01 2222222222222222222222222222222222222222)
WHY="its log is under another session and its prompt doesn't name the reviewed head"
eq "  ... but unchecked when its prompt names another head" "0 unchecked $WHY" "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
log "$OTHER/agent-doc01.jsonl" doc01 claude-opus-5-6
sed "s/$H/the design document/" "$OTHER/agent-doc01.jsonl" > "$T/doc" && cat "$T/doc" > "$OTHER/agent-doc01.jsonl"
GOT=$(look doc01)
eq "a document review under another session, whose prompt names no head: unchecked" "0 unchecked $WHY" "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
sed 's/doc01/doc02/' "$T/doc" > "$OWN/agent-doc02.jsonl"
GOT=$(look doc02)
eq "  ... and under this session: seen, names_head false" "0 seen false" "${GOT%% *} $(field '"\(.result) \(.names_head)"' "$GOT")"

# A reviewer a workflow started has its log one folder further down.
mkdir -p "$OWN/workflows/wf-one/deeper" "$OTHER/workflows/wf-two"
log "$OWN/workflows/wf-one/agent-flow01.jsonl" flow01 claude-opus-5-6
GOT=$(look flow01)
eq "a log of a reviewer a workflow started: seen" "0 seen claude-opus-5-6 session-one" "${GOT%% *} $(field '"\(.result) \(.model) \(.session)"' "$GOT")"
log "$OTHER/workflows/wf-two/agent-flow02.jsonl" flow02 claude-sonnet-5-6
GOT=$(look flow02)
eq "  ... under another session, too" "0 seen claude-sonnet-5-6 session-two" "${GOT%% *} $(field '"\(.result) \(.model) \(.session)"' "$GOT")"
GOT=$(look flow02 2222222222222222222222222222222222222222)
eq "  ... and there unchecked when its prompt names another head" "0 unchecked $WHY" "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
log "$OWN/workflows/wf-one/deeper/agent-flow03.jsonl" flow03 claude-opus-5-6
eq "  ... but one a folder deeper isn't found: exit 1" "1 " "$(look flow03)"
# This session's log is the one further down and the other session's isn't, so
# it's the session that decides, not the place.
log "$OWN/workflows/wf-one/agent-both01.jsonl" both01 claude-opus-5-6
log "$OTHER/agent-both01.jsonl" both01 claude-sonnet-5-6
GOT=$(look both01)
eq "one id under two sessions: this session's log counts" "0 seen claude-opus-5-6 session-one" "${GOT%% *} $(field '"\(.result) \(.model) \(.session)"' "$GOT")"

eq "an id that leads to no log: exit 1, nothing printed" "1 " "$(look nobody01)"
eq "an id that is only the start of another's: exit 1" "1 " "$(look own0)"
mkfifo "$T/config/projects/proj/session-bare.jsonl"
eq "  ... in a session that has only its transcript here, too" "1 " "$(CLAUDE_CODE_SESSION_ID=session-bare look nobody01)"
GOT=$(CLAUDE_CODE_SESSION_ID=session-bare look far01)
eq "  ... where a log under another session is still seen" "0 seen" "${GOT%% *} $(field .result "$GOT")"
# Root reads every folder, so the case needs another user.
if [ "$(id -u)" != 0 ]; then
    SHUT="$T/config/projects/other/session-shut"
    mkdir "$SHUT" && chmod 000 "$SHUT"
    GOT=$(CLAUDE_CODE_SESSION_ID=session-bare look nobody01)
    chmod 700 "$SHUT" && rm -r "$SHUT"
    eq "a folder with logs that can't be read: unchecked, not missing" "0 unchecked some folders with agent logs couldn't be read here" \
        "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
    for SHUT in "$OTHER/workflows/wf-shut" "$T/config/projects/other/session-three/subagents/workflows"; do
        mkdir -p "$SHUT" && chmod 000 "$SHUT"
        GOT=$(look nobody01)
        chmod 700 "$SHUT" && rm -r "$SHUT"
        eq "a workflow's folder that can't be read (${SHUT##*/}): unchecked" "0 unchecked some folders with agent logs couldn't be read here" \
            "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
    done
else
    echo "not run as root: folders with logs that can't be read"
fi
GOT=$(CLAUDE_CODE_SESSION_ID=session-gone look nobody01)
eq "neither this session's transcript nor its logs are here: unchecked, with the reason" "0 unchecked this session has no agent logs on this machine" "${GOT%% *} $(field '"\(.result) \(.why)"' "$GOT")"
GOT=$(unset CLAUDE_CODE_SESSION_ID; look nobody01)
eq "no session id: unchecked" "0 unchecked" "${GOT%% *} $(field .result "$GOT")"
GOT=$(unset CLAUDE_CODE_SESSION_ID; look far01)
eq "  ... but a log that is here is seen" "0 seen" "${GOT%% *} $(field .result "$GOT")"

# unchecked <label> <agent> <reason>
unchecked() {
    local got; got=$(look "$2")
    eq "$1: unchecked" "0 unchecked $3" "${got%% *} $(field '"\(.result) \(.why)"' "$got")"
}
log "$OWN/agent-mute01.jsonl" mute01
unchecked "no answer in the log" mute01 "its log holds no answer that names a model"
log "$OWN/agent-fake01.jsonl" fake01 '<synthetic>'
unchecked "only the tool's own error lines" fake01 "its log holds no answer that names a model"
log "$OWN/agent-two01.jsonl" two01 claude-opus-5-6 claude-sonnet-5-6
unchecked "two models" two01 "its log names more than one model"
log "$OWN/agent-swap01.jsonl" else01 claude-opus-5-6
unchecked "another agent's lines" swap01 "its log isn't in a form this version knows"
jq -nc '{type: "assistant", message: {model: "claude-opus-5-6"}}' > "$OWN/agent-form01.jsonl"
unchecked "lines that name no agent" form01 "its log isn't in a form this version knows"
printf 'some other format\n' > "$OWN/agent-text01.jsonl"
unchecked "a log that isn't JSON" text01 "its log holds no answer that names a model"
: > "$OWN/agent-empty01.jsonl"
unchecked "an empty log" empty01 "its log holds no answer that names a model"
mkdir "$OWN/agent-dir01.jsonl"
unchecked "a folder in the log's place" dir01 "its log can't be read"

log "$OWN/agent-cut01.jsonl" cut01 claude-opus-5-6 '<synthetic>' 'claude-opus-5-6[1m]'
printf '{"type":"assistant","agentId":"cut' >> "$OWN/agent-cut01.jsonl"
GOT=$(look cut01)
eq "a half-written last line and a size suffix: still seen" "0 seen claude-opus-5-6" "${GOT%% *} $(field '"\(.result) \(.model)"' "$GOT")"

log "$OWN/agent-size01.jsonl" size01 'claude-opus-5-6[2m]'
unchecked "another ending in brackets" size01 "its log isn't in a form this version knows"

# Logs under another session, each holding the private words in its prompt or
# its answer. silent <label> <agent> <exit code and result>: what came back,
# and that neither output holds the words.
silent() {
    local got; got=$(look "$2")
    eq "another session's log, $1: $3" "$3" "${got%% *} $(field .result "$got")"
    case "$got$(cat "$T/err")" in *"private words"*) bad "  ... and none of its lines" "$got $(cat "$T/err")" ;; *) ok "  ... and none of its lines" ;; esac
}
silent "in the form known here" far01 "0 seen"
log "$OTHER/agent-far02.jsonl" far02
silent "with no answer" far02 "0 unchecked"
log "$OTHER/agent-far03.jsonl" far03 '<synthetic>'
silent "with only the tool's own error lines" far03 "0 unchecked"
log "$OTHER/agent-far04.jsonl" far04 claude-opus-5-6 claude-sonnet-5-6
silent "with two models" far04 "0 unchecked"
log "$OTHER/agent-far05.jsonl" else01 claude-opus-5-6
silent "with another agent's lines" far05 "0 unchecked"
log "$OTHER/agent-far06.jsonl" far06 "private words"
silent "with a model's name in no known form" far06 "0 unchecked"
printf 'private words\n' > "$OTHER/agent-far07.jsonl"
silent "that isn't JSON" far07 "0 unchecked"
log "$OTHER/agent-far08.jsonl" far08 claude-opus-5-6
printf '{"type":"assistant","agentId":"far08","message":{"content":"private words' >> "$OTHER/agent-far08.jsonl"
silent "with a half-written last line" far08 "0 seen"
if [ "$(id -u)" != 0 ]; then
    log "$OTHER/agent-far09.jsonl" far09 claude-opus-5-6 && chmod 000 "$OTHER/agent-far09.jsonl"
    silent "that can't be read" far09 "0 unchecked"
    chmod 600 "$OTHER/agent-far09.jsonl"
else
    echo "not run as root: another session's log that can't be read"
fi
# The two errors: a digest that fails, and a jq that fails on the log.
mkdir "$T/nodigest" "$T/nojq"
printf '#!/bin/sh\nexit 1\n' > "$T/nodigest/sha256sum" && cp "$T/nodigest/sha256sum" "$T/nodigest/shasum"
printf '#!/bin/sh\n[ "$1" != -Rnc ] || exit 5\nexec "%s" "$@"\n' "$(command -v jq)" > "$T/nojq/jq"
chmod +x "$T/nodigest/sha256sum" "$T/nodigest/shasum" "$T/nojq/jq"
PATH="$T/nodigest:$PATH" silent "that can't be digested" far01 "2 "
PATH="$T/nojq:$PATH" silent "that jq fails on" far01 "2 "

for a in '../own01' 'own01*' 'a b' ''; do eq "the id [$a]: exit 64" "64 " "$(look "$a")"; done
eq "a head that isn't one: exit 64" "64 " "$(look own01 abc)"

echo
echo "seat-evidence: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
