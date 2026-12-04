#!/usr/bin/env bash
# gen-large.sh <megabytes> <boundaries> [<session id>]: a synthetic
# coordinator transcript of about <megabytes> MB on stdout, for the
# capture's timing tests. It holds <boundaries> compact_boundary entries,
# evenly spaced, each followed by a turn, so each is a finished cut. Between
# them are Read calls whose results carry an 8 KB payload, a `koto next`
# tick every hundred calls, and every fifty calls a data-flow-records entry
# listing the last two hundred tool ids, as a real transcript's do. Every id
# and stamp is unique and increasing, so the same arguments always print the
# same bytes. Write it to a temporary directory, never into the repository.
#
# Requires: bash 3.2+, awk.
set -euo pipefail

[ "$#" -ge 2 ] || { echo "usage: gen-large.sh <megabytes> <boundaries> [<session id>]" >&2; exit 64; }
mb=$1 cuts=$2
sid=${3:-5a6b7c8d-aaaa-4bbb-8ccc-66666666}
for v in "$mb" "$cuts"; do
    case $v in '' | *[!0-9]* | 0*) echo "gen-large.sh: <megabytes> and <boundaries> are positive integers" >&2; exit 64 ;; esac
done

awk -v mb="$mb" -v sid="$sid" -v cuts="$cuts" '
function stamp(   s, d, h, m) {
    # One second per entry from 2026-11-01T00:00:00Z, days rolling over.
    s = t++
    d = 1 + int(s / 86400); s %= 86400
    h = int(s / 3600); m = int((s % 3600) / 60); s %= 60
    return sprintf("2026-11-%02dT%02d:%02d:%02d.000Z", d, h, m, s)
}
function head(type) {
    return "{\"type\":\"" type "\",\"sessionId\":\"" sid "\",\"timestamp\":\"" stamp() "\""
}
function user_text(text) {
    print head("user") ",\"message\":{\"role\":\"user\",\"content\":\"" text "\"}}"
}
function assistant(content) {
    ctx += 2100
    print head("assistant") ",\"isSidechain\":false,\"message\":{\"id\":\"msg_" (++msg) "\",\"role\":\"assistant\",\"usage\":{\"input_tokens\":0,\"cache_read_input_tokens\":" ctx ",\"cache_creation_input_tokens\":0,\"output_tokens\":10},\"content\":[" content "]}}"
}
function result(id, text) {
    print head("user") ",\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"" id "\",\"content\":\"" text "\"}]}}"
}
function tick(   id) {
    id = "tu_k" (++ticks)
    assistant("{\"type\":\"tool_use\",\"id\":\"" id "\",\"name\":\"Bash\",\"input\":{\"command\":\"koto next coordinate-large\"}}")
    result(id, "{\\\"state\\\":\\\"wait\\\"}")
}
function call(   id, i, r) {
    id = "tu_" (++tool)
    ids[tool % 200] = id
    assistant("{\"type\":\"tool_use\",\"id\":\"" id "\",\"name\":\"Read\",\"input\":{\"file_path\":\"/w/docs/f" tool ".md\"}}")
    result(id, pad)
    if (tool % 100 == 0) tick()
    if (tool % 50 == 0) {
        r = ""
        for (i = 0; i < 200; i++) if (i in ids) r = r (r == "" ? "" : ",") "{\"tool_name\":\"Read\",\"tool_use_id\":\"" ids[i] "\"}"
        print "{\"type\":\"data-flow-records\",\"sessionId\":\"" sid "\",\"records\":[" r "]}"
    }
}
BEGIN {
    pad = "D"; while (length(pad) < 8192) pad = pad pad; pad = substr(pad, 1, 8192)
    # A call and its result come to about 8.7 KB.
    calls = int(mb * 1048576 / 8700)
    per = int(calls / (cuts + 1)); if (per < 1) per = 1
    user_text("start")
    for (c = 0; c <= cuts; c++) {
        for (k = 0; k < per; k++) call()
        assistant("{\"type\":\"text\",\"text\":\"ok\"}")
        if (c == cuts) break
        print head("system") ",\"subtype\":\"compact_boundary\",\"content\":\"Conversation compacted\"}"
        ctx = 6000
        user_text("This session is being continued from a previous conversation.")
    }
}'
