#!/usr/bin/env bash
# check-undecided.sh -- check a decision handed back undecided, before a
# caller raises its question.
#
# Usage: check-undecided.sh <session> <report_key>
#
# <report_key> is the decision's report key in <session>: `work/report.md`
# for a direct run (its key_dir is `work`) or `work/decision_<N>_report.md`
# under a parent (key_dir `work/decision-<N>`). The script reads, with
# `koto context get` and `koto context exists`, and never writes:
#
#   - the report: one block delimited by `<!-- decision:start ... -->` and
#     `<!-- decision:end -->` with status `undecided`, holding Context,
#     Question, a Recommendation with its reason, Alternatives Considered with
#     at least two entries each carrying a reason, and a non-empty What Would
#     Settle It, and no Chosen section
#     (references/decision-report-format.md, Undecided report);
#   - `<key_dir>/question.json`: the question in the form
#     `shirabe question raise` takes -- non-empty `context`, `problem`,
#     `question` and `label`, the first two of at least ten words, two to four
#     `options` each with a non-empty `label`, a `reason` of at least five
#     words and a one-line `next` (what happens once it is chosen), the first
#     of them the report's Recommendation, a `ground` string and a `waiting`
#     array. `raise` checks more, such as parts that repeat each other and
#     words the person can't look up (a hash, a script's name), so a question
#     that is whole here can still be refused there;
#   - `<key_dir>/context.md`, `research.md` and `alternatives.md`: still
#     present, since an undecided decision removes no intermediate key.
#
# Exit codes:
#   0  the report and the question are whole: raise the question
#   1  a part is missing or wrong; the line printed names it
#   2  usage: wrong arguments, or a report key of neither shape
#   3  the report is settled (a confirmed or assumed block with a Chosen
#      section): the decision is complete and there is no question to raise
#   4  koto is missing, could not read the session, or gave no answer within
#      the deadline: each koto call is bounded at 10 seconds
#
# stdout is one line: `undecided: ok`, `missing: <part>: <why>`,
# `complete: <report_key> is a settled decision`, or `usage: ...`.
# stderr carries koto's and jq's own diagnostics, untouched, for whoever reads
# them; nothing a tool says is thrown away.
set -u

usage() { printf 'usage: %s\n' "$1"; exit 2; }
missing() { printf 'missing: %s: %s\n' "$1" "$2"; exit 1; }

[ "$#" -eq 2 ] || usage "check-undecided.sh <session> <report_key>"
session=$1
report_key=$2
case "$session" in
    ''|-*) usage "the session name is empty or starts with -" ;;
esac
case "$report_key" in
    work/report.md) key_dir=work ;;
    work/decision_*_report.md)
        n=${report_key#work/decision_}
        n=${n%_report.md}
        case "$n" in
            ''|*[!0-9]*) usage "report key $report_key is not work/report.md or work/decision_<N>_report.md" ;;
        esac
        key_dir="work/decision-$n"
        ;;
    *) usage "report key $report_key is not work/report.md or work/decision_<N>_report.md" ;;
esac

command -v koto >/dev/null || { printf 'koto: not found on PATH\n'; exit 4; }
command -v jq >/dev/null || { printf 'jq: not found on PATH\n'; exit 4; }

# Every koto call is a read, bounded so a hung koto can't hold the caller:
# timeout(1) where the host has it, otherwise a watcher that ends the call.
DEADLINE=10
kt() {
    if command -v timeout >/dev/null 2>&1; then
        timeout "$DEADLINE" "$@"
        return
    fi
    local pid w rc mark="$tmp/kt.ready" tries=0
    rm -f "$mark"
    "$@" &
    pid=$!
    # A subshell bash has just forked keeps this script's traps until it runs
    # its first command, and a TERM in that window would run the EXIT trap's
    # `rm -rf "$tmp"`. So the watcher drops the EXIT trap and sets its own TERM
    # trap before it writes the ready mark, and the TERM waits for the mark,
    # as with_limit in skills/work-on/scripts/probe.sh does. The sleep runs in
    # the background so the trap can stop it at once; a TERM that lands
    # before `s` is set only records the stop, acted on right after the fork.
    # The sleep gets KILL, since until it execs it would run this TERM trap.
    (
        trap - EXIT
        s="" stop=""
        trap 'trap "" TERM; stop=1; if [ -n "$s" ]; then kill -KILL "$s" 2>/dev/null; wait "$s" 2>/dev/null; exit 0; fi' TERM
        : >"$mark"
        sleep "$DEADLINE" &
        s=$!
        if [ -n "$stop" ]; then kill -KILL "$s" 2>/dev/null; wait "$s" 2>/dev/null; exit 0; fi
        wait "$s"
        kill -TERM "$pid"
    ) >/dev/null 2>&1 &
    w=$!
    wait "$pid"
    rc=$?
    # Wait for the mark: on builtins first, then 0.01s apart, giving up after
    # about a second or as soon as the watcher is gone.
    while [ ! -e "$mark" ] && [ "$tries" -lt 1000 ] && kill -0 "$w" 2>/dev/null; do
        tries=$((tries + 1))
    done
    tries=0
    while [ ! -e "$mark" ] && [ "$tries" -lt 100 ] && kill -0 "$w" 2>/dev/null; do
        sleep 0.01 2>/dev/null || sleep 1
        tries=$((tries + 1))
    done
    kill "$w" 2>/dev/null
    wait "$w" 2>/dev/null
    rm -f "$mark"
    return "$rc"
}
# A call that ran out of time (timeout's 124, or the TERM's 143).
late() {
    case "$1" in
        124|143) printf 'koto: no answer within %ss reading %s\n' "$DEADLINE" "$session"; exit 4 ;;
    esac
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-undecided.XXXXXX") || { printf 'koto: no scratch directory\n'; exit 4; }
trap 'rm -rf "$tmp"' EXIT

kt koto context exists "$session" "$report_key" >/dev/null
rc=$?
late "$rc"
if [ "$rc" -ne 0 ]; then
    # Tell a missing key from a session koto cannot read.
    kt koto context list "$session" >/dev/null
    rc=$?
    late "$rc"
    if [ "$rc" -ne 0 ]; then
        printf 'koto: cannot read session %s\n' "$session"
        exit 4
    fi
    missing report "key $report_key is not in $session"
fi
kt koto context get "$session" "$report_key" > "$tmp/report.md"
rc=$?
late "$rc"
[ "$rc" -eq 0 ] || { printf 'koto: cannot read %s in %s\n' "$report_key" "$session"; exit 4; }

# The block: its opening line, status and body.
start=$(grep -n -m 1 '^<!-- decision:start id="[^"]*" status="[^"]*" -->$' "$tmp/report.md")
[ -n "$start" ] || missing block "no <!-- decision:start id=... status=... --> line"
start_line=${start%%:*}
status=${start#*status=\"}
status=${status%%\"*}
grep -q '^<!-- decision:end -->$' "$tmp/report.md" || missing block "no <!-- decision:end --> line"
sed -n "${start_line},\$p" "$tmp/report.md" | sed '/^<!-- decision:end -->$/q' > "$tmp/block.md"

has_chosen=0
grep -q '^\*\*Chosen' "$tmp/block.md" && has_chosen=1

case "$status" in
    undecided) ;;
    confirmed|assumed)
        if [ "$has_chosen" = 1 ]; then
            printf 'complete: %s is a settled decision (status %s)\n' "$report_key" "$status"
            exit 3
        fi
        missing status "block status is $status, not undecided"
        ;;
    *) missing status "block status is $status, not undecided" ;;
esac
[ "$has_chosen" = 0 ] || missing chosen "an undecided report holds no Chosen section"

# The text under a bold heading line, up to the next bold heading or the end
# of the block, with blank lines dropped.
section() {
    awk -v h="$1" '
        /^<!-- decision:end -->$/ { exit }
        /^\*\*[^*]+\*\*/ {
            if (inside) exit
            line = $0
            sub(/^\*\*/, "", line)
            if (index(line, h) == 1) { inside = 1; next }
        }
        inside && NF { print }
    ' "$tmp/block.md"
}
has_heading() { grep -q "^\*\*$1" "$tmp/block.md"; }

for part in Context Question; do
    has_heading "$part\*\*" || missing "$part" "no **$part** section"
    [ -n "$(section "$part**")" ] || missing "$part" "the **$part** section is empty"
done

has_heading 'Recommendation: [^*][^*]*\*\*' || missing Recommendation "no **Recommendation: <Name>** section"
[ -n "$(section "Recommendation:")" ] || missing Recommendation "the recommendation gives no reason"

has_heading 'Alternatives Considered\*\*' || missing "Alternatives Considered" "no **Alternatives Considered** section"
section "Alternatives Considered**" > "$tmp/alts"
alts=$(grep -c '^- \*\*[^*][^*]*\*\*' "$tmp/alts")
[ "$alts" -ge 2 ] || missing "Alternatives Considered" "fewer than two alternatives"
grep '^- \*\*[^*][^*]*\*\*' "$tmp/alts" > "$tmp/altlines"
if grep -qv '^- \*\*[^*][^*]*\*\*:* *[^ ]' "$tmp/altlines"; then
    missing "Alternatives Considered" "an alternative has no reason"
fi

has_heading 'What Would Settle It\*\*' || missing "What Would Settle It" "no **What Would Settle It** section"
[ -n "$(section "What Would Settle It**")" ] || missing "What Would Settle It" "the **What Would Settle It** section is empty"

# The question.
qkey="$key_dir/question.json"
kt koto context exists "$session" "$qkey" >/dev/null
rc=$?
late "$rc"
[ "$rc" -eq 0 ] || missing question "key $qkey is not in $session"
kt koto context get "$session" "$qkey" > "$tmp/question.json"
rc=$?
late "$rc"
[ "$rc" -eq 0 ] || { printf 'koto: cannot read %s in %s\n' "$qkey" "$session"; exit 4; }
jq -e . "$tmp/question.json" >/dev/null || missing question "$qkey is not JSON"
qcheck() {
    jq -e "$1" "$tmp/question.json" >/dev/null || missing question "$2"
}
for f in context problem question label; do
    qcheck "(.$f | type) == \"string\" and (.$f | test(\"\\\\S\"))" "$qkey has no $f"
done
# The words `raise` counts: a run of non-blanks holding a letter or a digit.
WORDS='def words: [splits("\\s+") | select(test("[[:alnum:]]"))] | length;'
qcheck "$WORDS (.context | words) >= 10" "the context in $qkey is under ten words"
qcheck "$WORDS (.problem | words) >= 10" "the problem in $qkey is under ten words"
qcheck '(.options | type) == "array"' "$qkey has no options"
qcheck '(.options | length) >= 2' "$qkey has fewer than two options"
qcheck '(.options | length) <= 4' "$qkey has more than four options"
qcheck 'all(.options[]; (.label | type) == "string" and (.label | test("\\S")))' "an option in $qkey has no label"
qcheck 'all(.options[]; (.reason | type) == "string" and (.reason | test("\\S")))' "an option in $qkey has no reason"
qcheck "$WORDS all(.options[]; (.reason | words) >= 5)" "an option's reason in $qkey is under five words"
qcheck 'all(.options[]; (.next | type) == "string" and (.next | test("\\S")))' "an option in $qkey has no next, what happens once it is chosen"
qcheck 'all(.options[]; .next | test("[\\p{Cc}\\x{2028}\\x{2029}]") | not)' "an option's next in $qkey is more than one line, or holds a control character"
qcheck 'all(.options[]; (.reason, .next) | test("what happens next:"; "i") | not)' "an option in $qkey holds \"What happens next:\", which raise writes itself"
# What `raise` stores for an option, with the phrase the first one opens with.
qcheck '[.options | to_entries[] | (if .key == 0 then "Recommended. " else "" end) + .value.reason + " \nWhat happens next: " + .value.next | utf8bytelength <= 1024] | all' \
    "an option's reason and next in $qkey are over 1,024 bytes together"
qcheck '[.options[].reason | ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub("[ .]+$"; "")] | (unique | length) == length' "two options in $qkey give the same reason"
qcheck '(.ground | type) == "string"' "$qkey has no ground"
qcheck '(.waiting | type) == "array"' "$qkey has no waiting list"
# The recommendation first: the report's **Recommendation: <Name>** is the
# first option's label.
rec=$(grep -m 1 '^\*\*Recommendation: [^*][^*]*\*\*' "$tmp/block.md" | sed 's/^\*\*Recommendation: //; s/\*\*.*$//')
first=$(jq -r '.options[0].label' "$tmp/question.json")
[ "$rec" = "$first" ] || missing question "the first option in $qkey is [$first], not the report's Recommendation [$rec]"

# The research, kept.
for k in context.md research.md alternatives.md; do
    kt koto context exists "$session" "$key_dir/$k" >/dev/null
    rc=$?
    late "$rc"
    [ "$rc" -eq 0 ] || missing research "key $key_dir/$k is not in $session; an undecided decision removes no intermediate key"
done

printf 'undecided: ok\n'
exit 0
