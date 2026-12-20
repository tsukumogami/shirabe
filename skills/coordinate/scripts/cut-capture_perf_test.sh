#!/usr/bin/env bash
# cut-capture_perf_test.sh -- the work of one cut's breakdown grows in step
# with its interval, not faster.
#
# The test counts work and reads no clock, so the host's load can't move it.
# `compute --cut 1` runs over three transcripts whose first interval holds
# 12, 24 and 48 Read calls, each with a koto next tick, with a jq on PATH
# that runs the breakdown (the call given -f) under jq's --debug-trace. No
# koto runs: the ticks are lines of a transcript. Its work is the number of
# operations jq executes, plus the size of every growing value an append
# copies. jq prints one `_plus` for `.out += [x]` whether it adds to the
# array in place or copies it whole, so a plain count would miss a fold that
# copies its output on every turn. The trace prints each value with its
# reference count: at two the append is in place, above two it's a copy, and
# the value's printed length is added to the count.
#
# Parsing the rules and the like costs the same at every size, so the test
# compares what each doubling adds: the step from 24 to 48 calls is twice
# the step from 12 to 24 when the work is linear, and four times when it's
# quadratic. The limit is 2.2: the breakdown, linear but for its binary
# searches, is at 2.08, and with any one of the scans or copies it was once
# quadratic by, at 2.34 or more. Two small programs that are quadratic on
# purpose, one scanning a list per entry and one copying its output per
# entry, show that the count sees both.
#
# What it doesn't count: the shell, awk and grep work around the breakdown,
# and a copy made by an operation other than an append, which counts as one.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
CC="$HERE/cut-capture.sh"
GEN="$HERE/testdata/cuts/gen-large.sh"
LIMIT_X100=220

T=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture-perf.XXXXXX") || { echo "FAIL a temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$T"'
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1${2:+: $2}"; }

# The jq the breakdown runs under. A call with -f is traced: its output goes
# on to stdout and its work to $WORK. Every other call runs as it is. The
# trace shares stdout with the program's output, whose lines here start with
# { or are a number alone; a traced operation starts with a four-digit
# address and the operation's name.
mkdir "$T/bin"
cat >"$T/work.awk" <<'EOF'
/^[0-9][0-9][0-9][0-9] [A-Z]/ {
    work++
    at = index($0, " CALL_BUILTIN _plus\t")
    if (at != 5) next
    # `. | left | right`: an append's input and left side are one value.
    rest = substr($0, 25)
    cut = index(rest, " | ")
    left = substr(rest, 1, cut - 1)
    if (cut == 0 || substr(rest, cut + 3, cut + 2) != left " | ") next
    refs = left
    sub(/^.*\(/, "", refs)
    if (left ~ /\([0-9]+\)$/ && refs + 0 > 2) work += length(left)
    next
}
/^[{]/ || /^[0-9]+$/ { print }
END { printf "%d\n", work >>out }
EOF
cat >"$T/bin/jq" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do
    if [ "\$a" = -f ]; then
        set -o pipefail
        "$(command -v jq)" --debug-trace "\$@" | LC_ALL=C awk -v out="\$WORK" -f "$T/work.awk"
        exit
    fi
done
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$T/bin/jq"

# total: the work the last run recorded.
total() { awk '{ n += $1 } END { print n + 0 }' "$T/work"; }

# step <smallest size's work> <the double's> <that one's double's>: how many hundredths of the first
# doubling's added work the second one added; nothing when the first added
# none.
step() { [ $(($2 - $1)) -gt 0 ] && echo $((($3 - $2) * 100 / ($2 - $1))); }
shown() { printf '%d.%02d' $(($1 / 100)) $(($1 % 100)); }

# transcript <calls>: a session with one compaction after <calls> calls and a
# turn after it, so cut 1 is finished. Each call is a Read and its result;
# each is followed by a koto next tick that leaves the run waiting, so that
# work done per tick weighs as much as work done per call.
transcript() {
    awk -v calls="$1" '
    function head(type) {
        t++
        return "{\"type\":\"" type "\",\"sessionId\":\"5a6b7c8d-aaaa-4bbb-8ccc-66666666\",\"timestamp\":\"" \
            sprintf("2026-11-01T%02d:%02d:%02d.000Z", int(t / 3600), int(t / 60) % 60, t % 60) "\""
    }
    function assistant(content) {
        ctx += 2100
        print head("assistant") ",\"message\":{\"id\":\"msg_" (++msg) "\",\"role\":\"assistant\",\"usage\":{\"input_tokens\":" ctx ",\"output_tokens\":10},\"content\":[" content "]}}"
    }
    function call(id, name, input, result) {
        assistant("{\"type\":\"tool_use\",\"id\":\"" id "\",\"name\":\"" name "\",\"input\":{" input "}}")
        print head("user") ",\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"" id "\",\"content\":\"" result "\"}]}}"
    }
    BEGIN {
        print head("user") ",\"message\":{\"role\":\"user\",\"content\":\"start\"}}"
        for (k = 1; k <= calls; k++) {
            call("tu_" k, "Read", "\"file_path\":\"/w/docs/f" k ".md\"", "some text")
            call("tu_k" k, "Bash", "\"command\":\"koto next coordinate-perf\"", "{\\\"state\\\":\\\"wait\\\"}")
        }
        assistant("{\"type\":\"text\",\"text\":\"ok\"}")
        print head("system") ",\"subtype\":\"compact_boundary\",\"content\":\"Conversation compacted\"}"
        assistant("{\"type\":\"text\",\"text\":\"ok\"}")
    }'
}
echo '{"schema_version":1,"workflow":"coordinate-perf","session_id":"7f3e9a10-1111-4222-8333-44445555"}' >"$T/events.jsonl"
compute() {
    bash "$CC" compute --cut 1 --transcript "$1" --events "$T/events.jsonl" --capture loop \
        --home /home/u --tmpdir /tmp-fixture
}

bash "$GEN" 1 1 >"$T/g1" && bash "$GEN" 1 1 | cmp -s - "$T/g1" \
    && ok "gen-large.sh prints the same bytes for the same arguments" \
    || bad "gen-large.sh prints the same bytes for the same arguments"

echo "== the count sees work that grows faster than its input =="
# control <name> <program> <over|within>: the program's step over lists of
# 20, 40 and 80 is over the limit, or within it. In the copying one, $was
# holds the value being added to, so every jq has to copy it.
control() {
    local n w=() s
    printf '%s\n' "$2" >"$T/control.jq"
    for n in 20 40 80; do
        : >"$T/work"
        WORK="$T/work" "$T/bin/jq" -n --argjson n "$n" -f "$T/control.jq" >"$T/out" 2>"$T/err" \
            || { bad "$1 runs" "$(head -c 300 "$T/err")"; return; }
        w+=("$(total)")
    done
    s=$(step "${w[@]}")
    if [ "$3" = over ]; then
        [ -n "$s" ] && [ "$s" -gt "$LIMIT_X100" ] && ok "$1 is over the limit: $(shown "$s")" \
            || bad "$1 is over the limit" "work ${w[*]}"
    else
        [ -n "$s" ] && [ "$s" -le "$LIMIT_X100" ] && ok "$1 is within the limit: $(shown "$s")" \
            || bad "$1 is within the limit" "work ${w[*]}"
    fi
}
control "a scan of the whole list for each entry" \
    '[range(0; $n)] as $l | [$l[] as $x | [$l[] | select(. < $x)] | length] | length' over
control "a fold that copies its output for each entry" \
    'reduce range(0; $n) as $x ([]; . as $was | . + [{at: $x, text: "an entry of the output"}]) | length' over
control "a single pass" \
    '[range(0; $n) | {at: ., text: "an entry of the output"}] | length' within

echo "== the breakdown =="
work=()
for n in 12 24 48; do
    transcript "$n" >"$T/t$n.jsonl"
    compute "$T/t$n.jsonl" >"$T/plain" 2>"$T/err"
    : >"$T/work"
    PATH="$T/bin:$PATH" WORK="$T/work" compute "$T/t$n.jsonl" >"$T/out" 2>>"$T/err"
    rc=$?
    work+=("$(total)")
    if [ "$rc" = 0 ] && [ "$(wc -l <"$T/out" | tr -d ' ')" = 1 ] && cmp -s "$T/out" "$T/plain" \
        && [ "$(jq -r '."cut.idle_ticks" > 0' "$T/out" 2>/dev/null)" = true ]; then
        ok "compute --cut 1 over $n calls, traced, prints the record it prints untraced (work ${work[${#work[@]} - 1]})"
    else
        bad "compute --cut 1 over $n calls, traced, prints the record it prints untraced" "$(head -c 300 "$T/err")"
    fi
done
s=$(step "${work[@]}")
[ -n "$s" ] && [ "$s" -le "$LIMIT_X100" ] \
    && ok "doubling the interval again adds $(shown "$s") times the work, at most $(shown "$LIMIT_X100")" \
    || bad "doubling the interval again adds at most $(shown "$LIMIT_X100") times the work" "${s:+$(shown "$s") times; }work ${work[*]}"

echo
echo "cut-capture perf: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
