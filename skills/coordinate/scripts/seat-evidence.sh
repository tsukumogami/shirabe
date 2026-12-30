#!/usr/bin/env bash
# seat-evidence.sh -- look for the reviewer behind one seat of a review round:
# the log the agent tool kept of the run whose id the seat names.
#
# Usage: seat-evidence.sh --agent <id> --head <40-hex sha>
#
# review-round.sh record calls it for each seat that names an `agent`, the id
# the agent tool returned when the reviewer was started, and stores what it
# prints as the seat's `check`. This is the only script that knows where such
# a log is and how it reads.
#
# The log is <config dir>/projects/<project>/<session>/subagents/agent-<id>.jsonl,
# or in a folder under subagents/workflows/ there when a workflow started the
# reviewer, the config dir being $CLAUDE_CONFIG_DIR, else .claude in the home
# directory. Nothing deeper is searched. It is looked for in both places under
# the current session ($CLAUDE_CODE_SESSION_ID) first, then in both under this
# machine's other sessions, since a worker that was restarted has a new
# session. Only the file of exactly that name is opened. From it
# only these are read: each line's type and agent id, the model and time of
# each answer, and whether the prompt names the reviewed head. No line of it
# is printed.
#
# That form isn't published and can change. Whatever this script doesn't
# recognise is `unchecked` with the reason, never `seen`.
#
# Prints one JSON object:
#
#   {"result": "seen", "model": "<the model its answers name>",
#    "session": "<the session the log is under>", "host": "<this machine>",
#    "first": "<time of the first answer>", "last": "<of the last>",
#    "bytes": <N>, "sha256": "<digest of the log's first N bytes>",
#    "names_head": <whether the prompt names the reviewed head>,
#    "checked_at": "<now>"}
#
#   {"result": "unchecked", "why": "<reason>", "host": ..., "checked_at": ...}
#
# The digest covers the first N bytes, so it still holds when the log grows.
# names_head false isn't a refusal: a document jury's prompt names no head.
# It shows a reader the id of a run that may have been about something else.
# A log under another session whose prompt doesn't name the head is `unchecked`,
# since nothing else ties it to this round. Only the first prompt is read, so a
# reviewer that was sent on to a new head by a later message shows false, too.
#
# A log whose answers name two models is `unchecked`: the review wasn't done by
# one model alone, so no single name is true of it. `<synthetic>` is what the
# tool writes in its own error lines, so it names no model, and a `[1m]` at the
# end of a model's name is the size of its context, so it's cut off.
#
# `session` and `host` are for the round in the worker's own koto session.
# They never go into a report, a land detail or anything public:
# render-result.sh and panel-evidence.sh leave them out.
#
# Exit codes: 0 printed; 1 this session is on this machine and no log names
# that id, here or under another session: the id leads to no reviewer; 2 the
# log couldn't be judged; 64 usage. When no log is found and a folder that may
# hold it can't be read, the answer is `unchecked`, not 1.
#
# Written for the bash 3.2 floor.
set -uo pipefail

PROG=seat-evidence
usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
[ $# -eq 4 ] && [ "$1" = --agent ] && [ "$3" = --head ] || usage
AGENT=$2 HEAD=$4
# The id becomes part of a file name: letters, digits, `_` and `-` only.
[[ $AGENT =~ ^[A-Za-z0-9][A-Za-z0-9_-]{3,127}$ ]] || usage
[[ $HEAD =~ ^[0-9a-f]{40}$ ]] || usage

HOST=$(hostname -s 2>/dev/null) || HOST=
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
unchecked() {
    jq -nc --arg w "$1" --arg h "$HOST" --arg t "$NOW" \
        '{result: "unchecked", why: $w} + (if $h == "" then {} else {host: $h} end) + {checked_at: $t}' || exit 2
    exit 0
}

BASE=${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/projects
SESSION=${CLAUDE_CODE_SESSION_ID:-}
[[ $SESSION =~ ^[A-Za-z0-9_-]+$ ]] || SESSION=
# This session is on this machine when its agent logs are, or its transcript is.
# The transcript is only looked for, never opened.
LOG= OWN=0 FOREIGN=0
# first_log <file>...: LOG is the first of them that is there.
first_log() { local f; for f in "$@"; do [ ! -e "$f" ] || { LOG=$f; return 0; }; done; }
if [ -n "$SESSION" ]; then
    for f in "$BASE"/*/"$SESSION.jsonl"; do [ ! -e "$f" ] || OWN=1; done
    for d in "$BASE"/*/"$SESSION"/subagents; do [ ! -d "$d" ] || OWN=1; done
    first_log "$BASE"/*/"$SESSION"/subagents/"agent-$AGENT.jsonl" "$BASE"/*/"$SESSION"/subagents/workflows/*/"agent-$AGENT.jsonl"
fi
if [ -z "$LOG" ]; then
    FOREIGN=1
    first_log "$BASE"/*/*/subagents/"agent-$AGENT.jsonl" "$BASE"/*/*/subagents/workflows/*/"agent-$AGENT.jsonl"
fi
if [ -z "$LOG" ]; then
    [ "$OWN" = 1 ] || unchecked "this session has no agent logs on this machine"
    # A folder that can't be looked into may hold it.
    for d in "$BASE"/* "$BASE"/*/* "$BASE"/*/*/subagents "$BASE"/*/*/subagents/workflows "$BASE"/*/*/subagents/workflows/*; do
        [ ! -d "$d" ] || { [ -r "$d" ] && [ -x "$d" ]; } || unchecked "some folders with agent logs couldn't be read here"
    done
    exit 1
fi
[ -f "$LOG" ] && [ -r "$LOG" ] || unchecked "its log can't be read"

if command -v sha256sum >/dev/null 2>&1; then SHA=(sha256sum); else SHA=(shasum -a 256); fi
BYTES=$(wc -c < "$LOG" | tr -d ' ') || exit 2
[[ $BYTES =~ ^[0-9]+$ ]] || exit 2
# macOS's head refuses a count of 0.
[ "$BYTES" -gt 0 ] || unchecked "its log holds no answer that names a model"
SUM=$(head -c "$BYTES" "$LOG" | "${SHA[@]}" | cut -d' ' -f1)
[[ $SUM =~ ^[0-9a-f]{64}$ ]] || { echo "$PROG: the log couldn't be digested" >&2; exit 2; }

# A line that is no JSON object is passed over (the last one may be half
# written). A prompt or an answer that names another agent, or none, means the
# file isn't in the form known here.
FACTS=$(head -c "$BYTES" "$LOG" | jq -Rnc --arg id "$AGENT" --arg head "$HEAD" '
    def text: if type == "string" then . elif type == "array" then ([.[] | objects | .text? | strings] | join("\n")) else "" end;
    reduce (inputs | fromjson? | objects | select(.type == "user" or .type == "assistant")) as $l
        ({foreign: false, prompt: null, models: [], first: null, last: null};
         if $l.agentId != $id then .foreign = true
         elif $l.type == "user" then
             if .prompt == null then .prompt = ($l.message.content? | text | contains($head)) else . end
         elif ($l.message.model? | type) == "string" and $l.message.model != "<synthetic>" then
             ($l.message.model | sub("\\[1m\\]$"; "")) as $m
             | .models |= (if index($m) then . else . + [$m] end)
             | if ($l.timestamp | type) == "string" then .first = (.first // $l.timestamp) | .last = $l.timestamp else . end
         else . end)') || { echo "$PROG: the log couldn't be read" >&2; exit 2; }
is() { printf '%s' "$FACTS" | jq -e "$1" >/dev/null; }

is '.foreign' && unchecked "its log isn't in a form this version knows"
is '.models | length == 0' && unchecked "its log holds no answer that names a model"
is '.models | all(test("^[A-Za-z0-9][A-Za-z0-9._:/@-]{0,127}$"))' || unchecked "its log isn't in a form this version knows"
is '.models | length > 1' && unchecked "its log names more than one model"
[ "$FOREIGN" = 0 ] || is '.prompt == true' || unchecked "its log is under another session and its prompt doesn't name the reviewed head"
# The path goes on from there with <project>/<session>/.
S=${LOG#"$BASE"/}; S=${S#*/}; S=${S%%/*}
printf '%s' "$FACTS" | jq -c --arg s "$S" --arg h "$HOST" --arg t "$NOW" --argjson n "$BYTES" --arg sum "$SUM" '
    {result: "seen", model: .models[0], session: $s} + (if $h == "" then {} else {host: $h} end)
    + {first, last, bytes: $n, sha256: $sum, names_head: (.prompt // false), checked_at: $t}' || exit 2
