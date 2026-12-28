#!/usr/bin/env bash
# accept-design.sh -- the one way /design sets a design to Accepted: it reads
# the verdicts Phase 6's reviewers recorded, and refuses while one isn't a pass
# or while the design's text has changed since a reviewer last passed it.
#
# Usage, from the repository root:
#   accept-design.sh reviewed-text --topic <t> --dir <reviews-dir> [--seat <s>]
#   accept-design.sh check         --topic <t>
#   accept-design.sh start-reread  --topic <t> --seat <s> --dir <reread-dir>
#   accept-design.sh record-reread --topic <t> --seat <s> --dir <reread-dir>
#   accept-design.sh accept        --topic <t>
#
#   --topic  the topic slug; the design is docs/designs/DESIGN-<t>.md and the
#            records are keys in the koto session design-<t>
#   --seat   architecture or security (rv_seats_of design)
#   --dir    a directory from `skill-session.sh scratch`
#
# reviewed-text  writes the text the round's reviewers are about to read to
#   <dir>/phase6_reviewed-text.md. Step 6.2's ingest stores it with the
#   reviews, as research/phase6_reviewed-text.md. It also removes the records
#   of an earlier round, so that a reviewer who returns nothing this time has
#   no verdict instead of an old one. With --seat, for a seat that reviews
#   again alone, it removes that seat's review and stores the text in the
#   session itself, before the reviewer starts, so the review that follows
#   always counts for that text. <dir> gets the text too, so a directory
#   ingested late brings back the one its review read. The other seat's records
#   stay. It is refused unless check asks for it. When the design changed since
#   the round, it also writes the diff to <dir>/phase6_<seat>-change.md, and
#   that seat's review then needs the `approach-changed:` line a re-read has
#   (below). Either form removes the review files an earlier use left in <dir>.
# check          decides whether the design can be Accepted, and changes
#   nothing. It refuses, with what to do next, in this order:
#     1. the text the round read isn't on record, no seat has a verdict that
#        can be read, or a seat that reviewed alone said the approach changed:
#        a full round is due. A design reviewed before this script existed ends
#        up here.
#     2. one seat's review is missing or can't be read, leaves out a question
#        of its prompt, or lacks the `approach-changed:` line it needs: that
#        seat alone reviews the design again. When that holds for both seats, a
#        full round is due.
#     3. a re-reading reviewer said the fix changed the approach: a full round.
#     4. a seat's last verdict isn't a pass: that seat re-reads the fix.
#     5. the text changed since a reviewer last passed it: one reviewer, of
#        either seat, reads the change.
# start-reread   writes what the seat needs to <dir>/phase6_<seat>-packet.md:
#   the seat's last report when it failed the design, the diff, and the
#   sections the diff touches. The diff starts at the text last passed, at
#   the text it reviewed for a seat that has passed nothing yet, and for a seat
#   whose last re-read failed where that read's diff started. A recheck file
#   an earlier read left in <dir> is removed.
# record-reread  refuses a read started in an earlier round, and a pass from one
#   started before the seat's last recorded re-read; a fail from such a one adds
#   to the questions still open. Else it reads
#   <dir>/phase6_<seat>-recheck.md, which the reviewer wrote, and records its
#   verdict. The file needs one line `approach-changed: yes` or
#   `approach-changed: no`, a review-verdicts block
#   (references/review-verdicts.md), and in that block an entry for every
#   question the seat's last verdict failed, for the same section. A file
#   without them is refused and nothing is recorded. It removes the seat's
#   files from <dir>.
# accept         runs check, then `shirabe transition <design> Accepted`. No
#   option skips the check: a person's approval and --auto get the same answer.
#
# A seat passed only when its last review-verdicts block is one complete JSON
# array, and nothing beside it, with at least one entry and every entry's
# verdict is PASS. A review, unlike a re-read, also needs an entry for every
# question of the seat's prompt. Anything else is not a pass, and nothing here
# guesses.
#
# The text compared leaves out what step 6.5 and `shirabe transition` rewrite
# after the review: the frontmatter, and the status value under `## Status`.
#
# Re-reads are kept in research/phase6_rereads.json, with the digest of the
# round they belong to, so one left behind by an earlier round doesn't count.
#
# Output: `accept-design: ...` lines on stdout for an answer, on stderr for an
# error. Exit status: 0 done, or nothing stands in the way; 1 refused, the
# output names the seat and what to do; 2 couldn't decide, which never means
# Accepted (usage, a missing tool or design, a design whose text can't be
# compared, any command that failed).
#
# Environment: KOTO_BIN, the koto to run (default `koto` on PATH).
#
# Written for the bash 3.2 floor and without `set -e`. Needs jq 1.6 or later,
# for --rawfile.

set -u

HERE=$(cd "$(dirname "$0")" && pwd -P)
PLUGIN_ROOT=$(cd "$HERE/../../.." && pwd -P)
KOTO="${KOTO_BIN:-koto}"
TEXT_KEY=research/phase6_reviewed-text.md
STATE_KEY=research/phase6_rereads.json
NL='
'

say() { printf 'accept-design: %s\n' "$*"; }
die() { printf 'accept-design: error: %s\n' "$*" >&2; exit 2; }
usage() {
    sed -n '/^# Usage/,/^# *$/s/^# \{0,1\}//p' "$0" >&2
    exit 2
}

# shellcheck source=../../../scripts/lib/review-verdicts.sh
. "$PLUGIN_ROOT/scripts/lib/review-verdicts.sh" || die "cannot load scripts/lib/review-verdicts.sh"

# --- arguments ----------------------------------------------------------------

[ $# -ge 1 ] || usage
CMD=$1
shift
TOPIC="" SEAT="" DIR=""
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in
        --topic) TOPIC=$2 ;;
        --seat) SEAT=$2 ;;
        --dir) DIR=$2 ;;
        *) usage ;;
    esac
    shift 2
done
case "$CMD" in
    check|accept) [ -z "$SEAT$DIR" ] || usage ;;
    reviewed-text) [ -n "$DIR" ] || usage ;;
    start-reread|record-reread) [ -n "$SEAT" ] && [ -n "$DIR" ] || usage ;;
    *) usage ;;
esac
[[ "$TOPIC" =~ ^[a-z0-9-]+$ ]] || die "--topic must match ^[a-z0-9-]+\$"
SEATS=$(rv_seats_of design | cut -f1) && [ -n "$SEATS" ] || die "can't list the reviewers"
if [ -n "$SEAT" ]; then
    grep -qxF -- "$SEAT" <<<"$SEATS" || die "--seat must be one of: ${SEATS//$NL/ }"
fi
if [ -n "$DIR" ]; then
    [ -d "$DIR" ] && [ ! -L "$DIR" ] || die "--dir is not a directory"
fi
for tool in git jq diff "$KOTO"; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is not on PATH"
done

DOC="docs/designs/DESIGN-$TOPIC.md"
SESSION="design-$TOPIC"
[ -f "$DOC" ] || die "$DOC doesn't exist; run this from the repository root"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/accept-design.XXXXXX") || die "cannot create a scratch directory"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 2' INT TERM HUP

# None of these can be compared: diff takes a text with a NUL byte for binary
# and shows no change, a CR hides the frontmatter's end, headings and status
# lines from the comparison, jq, which keeps the texts, replaces bytes that
# aren't UTF-8, and without the frontmatter's exact last line the whole design
# would count as frontmatter and no edit would show.
LC_ALL=C tr -d '\000' < "$DOC" | cmp -s - "$DOC" || die "$DOC holds a NUL byte; remove it"
rc=0
LC_ALL=C grep -q "$(printf '\r')\$" "$DOC" || rc=$?
case "$rc" in
    0) die "$DOC has CRLF line endings; save it with LF ones" ;;
    1) ;;
    *) die "cannot read $DOC" ;;
esac
awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { closed = 1; exit } END { exit !closed }' "$DOC" \
    || die "$DOC has no frontmatter that can be read: its first and its last line have to be exactly ---"
jq -jn --rawfile t "$DOC" '$t' | cmp -s - "$DOC" || die "$DOC isn't valid UTF-8; fix its encoding"

# --- reading ------------------------------------------------------------------

# Every command here can fail, and one that does must not read as an answer: a
# verdict would be dropped or changed without a word. So each ends the run
# undecided, inside $( ) through `|| exit 2` at the caller too, and none sits in
# a pipeline before the last place, where its failure wouldn't show. The one
# exception is the jq that judges a block's form: its failure can't be told
# from a block that isn't JSON, so it makes the verdict unreadable, a refusal.

# scratch: what a failed write or read of a scratch file ends with.
scratch() { die "cannot work in the scratch directory"; }

# same <a> <b>: whether the two files are the same.
same() {
    local rc=0
    cmp -s "$1" "$2" || rc=$?
    [ "$rc" -le 1 ] || die "cannot compare the texts"
    return "$rc"
}

# differences <a> <b> <out>: their diff, without the two lines naming the files.
differences() {
    local rc=0
    diff -U 3 "$1" "$2" > "$WORK/diff" || rc=$?
    [ "$rc" -le 1 ] || die "cannot compare the texts"
    tail -n +3 "$WORK/diff" > "$3" || die "cannot write $3"
}

# digest <file>: what tells one round's files from another's.
digest() { git hash-object --no-filters -- "$1" || die "git could not hash a review"; }

# awk: heading(line) says whether the line is a `## ` heading. It has to see
# every line, since one inside a code fence is no heading. A line that opens
# with an inline ``` span is no fence.
HEADING='function heading(l,   m) {
    if (match(l, /^ *([-*+] +|[0-9]+[.)] +)?(```+|~~~+)/) && substr(l, RLENGTH + 1) !~ /`/) {
        m = substr(l, 1, RLENGTH); sub(/^[^`~]*/, "", m)
        if (fence == "") fence = m
        else if (substr(m, 1, 1) == substr(fence, 1, 1) && length(m) >= length(fence) && l ~ /^ *[`~]+[ \t]*$/) fence = ""
        return 0
    }
    return fence == "" && l ~ /^## /
}'

# design_text: the design without its frontmatter and its status value. Only
# a line that is a status is left out, so no other text can go unseen there.
design_text() {
    awk "$HEADING"'
         NR == 1 && $0 == "---" { front = 1; next }
         front { if ($0 == "---") front = 0; next }
         heading($0) { status = ($0 ~ /^## Status[ \t]*$/ && !seen); if (status) seen = 1; print; next }
         status && NF { status = 0; if ($0 ~ /^(Draft|Proposed|Accepted)[ \t]*$/) next }
         { print }' "$DOC"
}

# fetch <key> <out>: 0 fetched, 1 the session holds no such key (or there is
# no such session). Any other answer from koto ends the run undecided.
fetch() {
    local rc=0
    "$KOTO" context exists "$SESSION" "$1" >/dev/null || rc=$?
    case "$rc" in
        0) "$KOTO" context get "$SESSION" "$1" > "$2" || die "koto could not read $1 in $SESSION" ;;
        1) return 1 ;;
        *) die "koto could not say whether $SESSION holds $1 (exit $rc)" ;;
    esac
}

# forget <key>: removes a key an earlier review left, or ends the run.
forget() {
    fetch "$1" "$WORK/old" || return 0
    "$KOTO" context remove "$SESSION" "$1" >/dev/null
    ! fetch "$1" "$WORK/old" || die "koto could not remove the earlier $1"
}

# jq: a block entry's question, with its section unless that is the document,
# since a question can fail in one section and pass in another.
QUESTION='def question: .rule_id + (if (.section // "document") == "document" then "" else "/\(.section)" end);'

# verdict_of <report> <failed-out>: prints pass, fail or unreadable, and
# writes the questions the report failed. It leaves the block it read in
# $WORK/block, until the next call. A block the file opens and never closes is
# unreadable, even with a complete one before it, and so is a file with a
# second block, with a verdict outside its block, or with another fence after
# it: none of them says which one the reviewer meant, and one may be a FAIL. A
# fence before the block is fine, since a review may quote the design, as long
# as the quote holds no `"verdict":` of its own. ONE_BLOCK says this to whoever
# has to write the file again.
ONE_BLOCK='it needs one review-verdicts block, closed and valid, with no "verdict": before it, quoted text included, and no fence or "verdict" after it, and each entry gives its rule_id, section and verdict once'
verdict_of() {
    local rc=0
    : > "$2" || scratch
    awk '/^```review-verdicts[ \t]*$/ { if (seen || open) stray = 1; open = 1; next }
         open && /^```[ \t]*$/ { open = 0; seen = 1; next }
         !open && /"verdict"[ \t]*:/ { stray = 1 }
         seen && !open && /```|~~~|"verdict"/ { stray = 1 }
         END { exit (open || stray) }' "$1" || rc=$?
    case "$rc" in
        0) ;;
        1) echo unreadable; return 0 ;;
        *) die "cannot read a review" ;;
    esac
    rv_block "$1" "$WORK/block" || die "cannot read a review"
    # -s, since without it jq answers for the last value only, and a block with
    # more than one would hide what the ones before it say.
    if ! jq -s -e 'length == 1 and (.[0] | type == "array" and length > 0 and all(.[];
            type == "object" and (.rule_id | type) == "string"
            and (.section // "document" | type) == "string" and (.verdict == "PASS" or .verdict == "FAIL")))' "$WORK/block" >/dev/null; then
        echo unreadable
        return 0
    fi
    # jq keeps the last of two equal keys, so an entry with a FAIL and then a
    # PASS would read as a pass. --stream shows both. A key in capitals, or
    # another one with "verdict" in its name, nested ones included, counts too.
    if ! jq -n --stream -e '[inputs | select(length == 2)[0] | select(length > 1)
            | [.[0], (.[1:] | map(strings | ascii_downcase) | if any(.[]; contains("verdict")) then "verdict" else .[0] end)]
            | select(.[1] == ("rule_id", "section", "verdict"))] | length == (unique | length)' "$WORK/block" >/dev/null; then
        echo unreadable
        return 0
    fi
    jq -r "$QUESTION"'[.[] | select(.verdict == "FAIL") | question] | unique[]' "$WORK/block" > "$2" || die "jq failed"
    if [ -s "$2" ]; then echo fail; else echo pass; fi
}

# questions_of <seat>: the questions its prompt in step 6.1 asks. The suite
# compares them with the prompt.
questions_of() {
    case "$1" in
        architecture) echo "rs-047 rs-048 rs-049 rs-050 rs-009 rs-057" ;;
        security) echo "rs-051 rs-052 rs-053 rs-054" ;;
        *) die "no list of questions for the $1 reviewer" ;;
    esac
}

# approach_of <report>: yes or no from its one `approach-changed:` line, or
# something that is neither: a line written another way, in bold, in capitals or
# without the hyphen, counts as a second answer rather than being passed over.
approach_of() {
    sed -nE -e 's/^approach-changed:[[:space:]]*(yes|no)[[:space:]]*$/\1/p' -e t \
        -e 's/.*[Aa][Pp][Pp][Rr][Oo][Aa][Cc][Hh][-_[:space:]]*[Cc][Hh][Aa][Nn][Gg][Ee][Dd][^[:alnum:]]*:.*/unclear/p' "$1" || die "cannot read a review"
}

# state <jq filter> [<jq args>...]: a value from the round's re-reads.
# A jq that fails ends the run rather than reading as "no re-read"; inside
# $( ) that takes `|| exit 2` at the caller too.
state() { local f=$1; shift; jq -r "$@" "$f" "$WORK/state" || die "the record of the re-reads can't be read"; }

# sections_of <text>: each line with the `## ` heading it sits under before it.
# A tab in a heading becomes a space, since a tab ends it here.
sections_of() { awk "$HEADING"' heading($0) { h = substr($0, 4); gsub(/\t/, " ", h) } { print (h == "" ? "(before the first section)" : h) "\t" $0 }' "$1"; }

# touched <old> <new>: puts the headings of the sections that differ in
# $WORK/touched, one per line, and leaves <new>'s sections in $WORK/s2.
touched() {
    local rc=0
    sections_of "$1" > "$WORK/s1" && sections_of "$2" > "$WORK/s2" || die "cannot tell the sections apart"
    diff "$WORK/s1" "$WORK/s2" > "$WORK/diff" || rc=$?
    [ "$rc" -le 1 ] || die "cannot compare the texts"
    sed -n 's/^[<>] //p' "$WORK/diff" > "$WORK/lines" && cut -f1 "$WORK/lines" > "$WORK/headings" \
        && sort -u "$WORK/headings" > "$WORK/touched" || die "cannot tell the sections apart"
}

# load: fills $WORK/text (the design now), $WORK/reviewed (the text the round
# read), and per seat $WORK/<seat>.report, $WORK/<seat>.own (the text a seat
# that reviewed alone read), $WORK/<seat>.first and $WORK/<seat>.last (the
# round's verdict and the seat's last one) and $WORK/<seat>.failed (the
# questions the last one failed). FULL is why a full round is due, empty when
# none is. MISSING holds the seats that have to review again alone, for want of
# a verdict or of an `approach-changed:` line they owe, and WHY what is wrong
# with each. ROUND, $WORK/state and $WORK/passed (the text last passed) don't
# exist when a review is missing or a full round is due for another reason than
# a re-read's, so a caller asks unusable first.
load() {
    local seat file verdict hash n has asked left rc=1
    FULL="" MISSING="" WHY=""
    design_text > "$WORK/text" || die "cannot read $DOC"
    : > "$WORK/round" || scratch
    while IFS='	' read -r seat file; do
        if ! fetch "research/$file" "$WORK/$seat.report"; then
            MISSING="$MISSING $seat"
            WHY="${WHY:+$WHY; }the $seat reviewer's verdict is missing"
            continue
        fi
        hash=$(digest "$WORK/$seat.report") || exit 2
        printf '%s %s\n' "$seat" "$hash" >> "$WORK/round" || scratch
        verdict=$(verdict_of "$WORK/$seat.report" "$WORK/$seat.failed") || exit 2
        if [ "$verdict" = unreadable ]; then
            MISSING="$MISSING $seat"
            WHY="${WHY:+$WHY; }the $seat reviewer's verdict can't be read ($ONE_BLOCK)"
        else
            # An unanswered question is no pass: it may be one the seat failed
            # in an earlier round, whose records are gone.
            asked=$(questions_of "$seat") || exit 2
            left=$(jq -r --arg q "$asked" '($q | split(" ")) - map(.rule_id) | join(" ")' "$WORK/block") || die "jq failed"
            if [ -n "$left" ]; then
                verdict=unreadable
                MISSING="$MISSING $seat"
                WHY="${WHY:+$WHY; }the $seat reviewer's verdict leaves out $left"
            fi
        fi
        if fetch "research/phase6_$seat-reviewed-text.md" "$WORK/$seat.own"; then
            digest "$WORK/$seat.own" >> "$WORK/round"
        fi
        printf '%s\n' "$verdict" > "$WORK/$seat.first" && printf '%s\n' "$verdict" > "$WORK/$seat.last" || scratch
    done <<EOF
$(rv_seats_of design)
EOF
    if fetch "$TEXT_KEY" "$WORK/reviewed"; then
        digest "$WORK/reviewed" >> "$WORK/round"
    else
        FULL="${WHY:+$WHY; }the text the reviewers read isn't on record"
    fi
    # A seat that reviewed alone read changes the other seat didn't.
    for seat in $SEATS; do
        [ -z "$FULL" ] && [ -f "$WORK/$seat.own" ] && [ "$(< "$WORK/$seat.first")" != unreadable ] \
            && ! same "$WORK/$seat.own" "$WORK/reviewed" || continue
        n=$(approach_of "$WORK/$seat.report") || exit 2
        case "$n" in
            no) ;;
            yes) FULL="the $seat reviewer said the changes since the round alter the approach" ;;
            *)
                MISSING="$MISSING $seat"
                WHY="${WHY:+$WHY; }the $seat reviewer didn't say whether the changes since the round alter the approach, in one approach-changed: line"
                ;;
        esac
    done
    # When both would have to review again alone, that is a full round.
    # shellcheck disable=SC2086 # one word per seat
    [ "$(set -- $MISSING; echo $#)" -lt "$(set -- $SEATS; echo $#)" ] || FULL="${FULL:-$WHY}"
    [ -z "$FULL$MISSING" ] || return 0

    ROUND=$(digest "$WORK/round") || exit 2
    if fetch "$STATE_KEY" "$WORK/state"; then
        rc=0
        jq -e --arg r "$ROUND" '.round == $r and (.rereads | type) == "array"' "$WORK/state" >/dev/null || rc=$?
        [ "$rc" -le 1 ] || die "the record of the re-reads can't be read; if this stays, set the design to Draft and start again from step 6.1"
    fi
    if [ "$rc" -eq 1 ]; then
        jq -n --arg r "$ROUND" '{round: $r, passed_text: null, rereads: []}' > "$WORK/state" || die "jq failed"
    fi
    for seat in $SEATS; do
        n=$(state '[.rereads[] | select(.seat == $s)] | length' --arg s "$seat") || exit 2
        [ "$n" -gt 0 ] || continue
        state '[.rereads[] | select(.seat == $s)] | last | .verdict' --arg s "$seat" > "$WORK/$seat.last"
        state '[.rereads[] | select(.seat == $s)] | last | .failed[]' --arg s "$seat" > "$WORK/$seat.failed"
    done
    seat=$(state '[.rereads[] | select(.approach_changed) | .seat] | first // ""') || exit 2
    [ -z "$seat" ] || FULL="the $seat reviewer said the fix changes the approach"

    # The text last passed: the last passing re-read's, else the one a seat
    # that reviewed alone passed (it read the whole design), else the round's.
    cp "$WORK/reviewed" "$WORK/passed" || die "cannot write to the scratch directory"
    for seat in $SEATS; do
        [ -f "$WORK/$seat.own" ] && [ "$(< "$WORK/$seat.first")" = pass ] || continue
        cp "$WORK/$seat.own" "$WORK/passed" || die "cannot write to the scratch directory"
    done
    has=$(state '.passed_text != null') || exit 2
    if [ "$has" = true ]; then
        jq -j '.passed_text' "$WORK/state" > "$WORK/passed" || die "jq failed"
    fi
}

# unusable: when no re-read can settle it, says why and what to do; else 1.
unusable() {
    local seat
    if [ -n "$FULL" ]; then
        say "refused: $FULL"
        say "next: both reviewers review the design as it stands. Reset it as step 6.2 does on rerun (status Draft, research/phase6_ keys removed) and go on from step 6.1."
        return 0
    fi
    [ -n "$MISSING" ] || return 1
    say "refused: $WHY"
    for seat in $MISSING; do
        say "next: the $seat reviewer alone reviews the whole design again, with its prompt from step 6.1, and its file is ingested as in step 6.2. Run reviewed-text with --seat $seat for it; without --seat it starts a new round."
    done
}

# decide: 0 when nothing stands in the way; 1 after saying what does.
decide() {
    local seat n failed refused=0
    load
    ! unusable || return 1
    for seat in $SEATS; do
        [ "$(< "$WORK/$seat.last")" != pass ] || continue
        refused=1
        # Failures since the seat's last pass: a late change starts at none.
        n=$(state '[.rereads[] | select(.seat == $s) | .verdict] | reverse | index("pass") // length' --arg s "$seat") || exit 2
        failed=$(paste -sd ' ' "$WORK/$seat.failed") || scratch
        say "refused: the $seat reviewer failed the design ($failed) and hasn't passed a fix; failed re-reads: $n"
        say "next: the $seat reviewer re-reads the fix (step 6.4a, --seat $seat)"
    done
    [ "$refused" -eq 0 ] || return 1
    if ! same "$WORK/passed" "$WORK/text"; then
        touched "$WORK/passed" "$WORK/text"
        n=$(< "$WORK/touched")
        say "refused: the design changed since a reviewer last passed it, in: ${n//$NL/, }"
        say "next: one reviewer, of either seat, reads the change and passes it (step 6.4a, --seat with the seat the change is closest to)"
        return 1
    fi
    return 0
}

# --- commands -----------------------------------------------------------------

case "$CMD" in
reviewed-text)
    # Every key a review leaves, which is also its file's name in <dir>.
    FILES=$(rv_seats_of design | cut -f2) && [ -n "$FILES" ] || die "can't list the reviews"
    KEYS="$TEXT_KEY $STATE_KEY"
    for file in $FILES; do KEYS="$KEYS research/$file"; done
    for seat in $SEATS; do
        KEYS="$KEYS research/phase6_$seat-recheck.md research/phase6_$seat-reviewed-text.md research/phase6_$seat-change.md"
    done
    if [ -n "$SEAT" ]; then
        load
        [ -z "$FULL" ] || { unusable; exit 1; }
        case " $MISSING " in
            *" $SEAT "*) ;;
            *) say "refused: the $SEAT reviewer has a verdict on record, so it doesn't review again alone; run check for what is due"; exit 1 ;;
        esac
        for key in $KEYS; do
            rm -f "$DIR/${key#research/}" || die "cannot clear $DIR"
        done
        cp "$WORK/text" "$DIR/phase6_$SEAT-reviewed-text.md" || die "cannot write to $DIR"
        forget "research/phase6_$SEAT-review.md"
        "$KOTO" context add "$SESSION" "research/phase6_$SEAT-reviewed-text.md" --from-file "$WORK/text" >/dev/null \
            || die "koto could not store the text in $SESSION; run this command again"
        if ! same "$WORK/reviewed" "$WORK/text"; then
            differences "$WORK/reviewed" "$WORK/text" "$DIR/phase6_$SEAT-change.md"
            say "the design changed since the round: $DIR/phase6_$SEAT-change.md. The reviewer's file needs a line 'approach-changed: yes' or 'approach-changed: no'."
        fi
        exit 0
    fi
    for key in $KEYS; do
        rm -f "$DIR/${key#research/}" || die "cannot clear $DIR"
        forget "$key"
    done
    design_text > "$DIR/phase6_reviewed-text.md" || die "cannot write to $DIR"
    ;;

check)
    decide || exit 1
    say "passed: every reviewer's last verdict on $DOC is a pass, on its text as it stands"
    ;;

accept)
    command -v shirabe >/dev/null || die "shirabe is not on PATH"
    decide || { say "$DOC was not set to Accepted"; exit 1; }
    STATUS=$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
                  /^status:/ { sub(/^status:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit }' "$DOC") || die "cannot read $DOC"
    case "$STATUS" in
        # Accepted already: a run stopped before its commit runs this again.
        Proposed|Accepted) ;;
        Draft) say "refused: the frontmatter status of $DOC is 'Draft', not Proposed; step 6.5 writes it"; exit 1 ;;
        *) say "refused: the frontmatter status of $DOC is '$STATUS'; only a Proposed design is accepted"; exit 1 ;;
    esac
    shirabe transition "$DOC" Accepted || die "shirabe could not set $DOC to Accepted"
    say "accepted: $DOC"
    ;;

start-reread)
    # The reviewer of an earlier packet may still be at work and write its file
    # here later, where it would count for the text of this one.
    # The round file is written last, so a start that was cut off can be repeated.
    if [ -e "$DIR/phase6_$SEAT-round" ]; then
        say "refused: a re-read by the $SEAT reviewer was already started in $DIR; record it, or start this one in a new directory"
        exit 1
    fi
    rm -f "$DIR/phase6_$SEAT-recheck.md" || die "cannot clear $DIR"
    load
    ! unusable || exit 1
    BASE="$WORK/passed"
    REREADS=$(state '[.rereads[] | select(.seat == $s)] | length' --arg s "$SEAT") || exit 2
    PASSED=$(state '[.rereads[] | select(.seat == $s and .verdict == "pass")] | length' --arg s "$SEAT") || exit 2
    if [ "$REREADS" -gt 0 ] && [ "$(< "$WORK/$SEAT.last")" = fail ]; then
        BASE="$WORK/from"
        state '[.rereads[] | select(.seat == $s)] | last | .from' -j --arg s "$SEAT" > "$BASE"
    elif [ "$(< "$WORK/$SEAT.first")" != pass ] \
        && [ "$PASSED" -eq 0 ]; then
        BASE="$WORK/reviewed"
        [ ! -f "$WORK/$SEAT.own" ] || BASE="$WORK/$SEAT.own"
    fi
    touched "$BASE" "$WORK/text"
    FAILED=$(paste -sd ' ' "$WORK/$SEAT.failed") || scratch
    if ! { [ "$REREADS" -gt 0 ] && fetch "research/phase6_$SEAT-recheck.md" "$WORK/last-report"; }; then
        cp "$WORK/$SEAT.report" "$WORK/last-report" || scratch
    fi
    : > "$WORK/change" || scratch
    same "$BASE" "$WORK/text" || differences "$BASE" "$WORK/text" "$WORK/change"
    awk -F '\t' 'FILENAME == ARGV[1] { touched[$0] = 1; next }
        $1 in touched { print substr($0, length($1) + 2) }' "$WORK/touched" "$WORK/s2" > "$WORK/sections" \
        || die "cannot tell the sections apart"
    {
        if [ "$(< "$WORK/$SEAT.last")" != pass ]; then
            printf '# Questions you failed\n\n%s\n\n# Your last report\n\n' "$FAILED" \
                && cat "$WORK/last-report" && echo || die "cannot write to $DIR"
        fi
        if [ -s "$WORK/change" ]; then
            printf '# The change\n\n' && cat "$WORK/change"
        else
            printf "# The change\n\nThe text hasn't changed.\n"
        fi && printf '\n# The sections it touches, as they stand\n\n' && cat "$WORK/sections"
    } > "$DIR/phase6_$SEAT-packet.md" || die "cannot write to $DIR"
    cp "$WORK/text" "$DIR/phase6_$SEAT-text.md" && cp "$BASE" "$DIR/phase6_$SEAT-from.md" \
        && printf '%s %s\n' "$ROUND" "$REREADS" > "$DIR/phase6_$SEAT-round" || die "cannot write to $DIR"
    say "packet: $DIR/phase6_$SEAT-packet.md"
    ;;

record-reread)
    REPORT="$DIR/phase6_$SEAT-recheck.md"
    READ="$DIR/phase6_$SEAT-text.md"
    FROM="$DIR/phase6_$SEAT-from.md"
    STARTED="$DIR/phase6_$SEAT-round"
    for file in "$READ" "$FROM" "$STARTED"; do
        [ -f "$file" ] && [ ! -L "$file" ] || die "$file is missing; start-reread writes it"
    done
    if [ ! -f "$REPORT" ] || [ -L "$REPORT" ]; then
        say "refused: the $SEAT reviewer wrote no $REPORT; nothing was recorded"
        exit 1
    fi
    load
    ! unusable || exit 1
    read -r BEGUN BEFORE < "$STARTED" || die "cannot read $STARTED"
    if [ "$BEGUN" != "$ROUND" ]; then
        say "refused: this read was started in an earlier round; nothing was recorded. Run check for what is due."
        exit 1
    fi
    APPROACH=$(approach_of "$REPORT") || exit 2
    case "$APPROACH" in
        yes|no) ;;
        *) say "refused: the $SEAT reviewer's file needs one line 'approach-changed: yes' or 'approach-changed: no', and no other 'approach-changed:' anywhere; nothing was recorded"; exit 1 ;;
    esac
    VERDICT=$(verdict_of "$REPORT" "$WORK/failed-now") || exit 2
    if [ "$VERDICT" = unreadable ]; then
        say "refused: the $SEAT reviewer's file holds no review-verdicts block that can be read ($ONE_BLOCK); nothing was recorded"
        exit 1
    fi
    jq -r "$QUESTION"'[.[] | question] | unique[]' "$WORK/block" > "$WORK/questions" || die "jq failed"
    sort -u "$WORK/questions" > "$WORK/answered" && sort -u "$WORK/$SEAT.failed" > "$WORK/owed" \
        && comm -23 "$WORK/owed" "$WORK/answered" > "$WORK/unanswered" && UNANSWERED=$(paste -sd ' ' "$WORK/unanswered") \
        || die "cannot compare the questions"
    if [ -n "$UNANSWERED" ]; then
        say "refused: the $SEAT reviewer failed $UNANSWERED before and gave no verdict on it now, for the same section; nothing was recorded"
        exit 1
    fi
    # A read given up for a newer one must not lift what the newer one said. Its
    # pass isn't recorded; its fail adds to the questions the newer one left
    # open, and to its report; its yes asks for a full round as any does.
    REREADS=$(state '[.rereads[] | select(.seat == $s)] | length' --arg s "$SEAT") || exit 2
    cp "$REPORT" "$WORK/new-report" || scratch
    if [ "$REREADS" != "$BEFORE" ]; then
        if [ "$VERDICT $APPROACH" = "pass no" ]; then
            say "refused: another re-read by the $SEAT reviewer was recorded after this one was started; nothing was recorded. Run check for what is due, and start any new re-read in a new directory."
            exit 1
        fi
        if [ "$VERDICT" = fail ] && [ -s "$WORK/owed" ]; then
            sort -u "$WORK/owed" "$WORK/failed-now" > "$WORK/open" && cp "$WORK/open" "$WORK/failed-now" || scratch
            fetch "research/phase6_$SEAT-recheck.md" "$WORK/last-report" || die "the $SEAT reviewer's last re-read isn't in $SESSION"
            { cat "$WORK/last-report" && printf '\n# From an earlier re-read, recorded later\n\n' && cat "$REPORT"; } > "$WORK/new-report" || scratch
        fi
    fi
    jq --arg s "$SEAT" --arg v "$VERDICT" --argjson a "$([ "$APPROACH" = yes ] && echo true || echo false)" \
        --rawfile failed "$WORK/failed-now" --rawfile text "$READ" --rawfile from "$FROM" '
        .rereads += [{seat: $s, verdict: $v, approach_changed: $a, failed: ($failed | split("\n") | map(select(. != "")))}
            + if $v == "fail" then {from: $from} else {} end]
        | if $v == "pass" then .passed_text = $text else . end' "$WORK/state" > "$WORK/state.new" || die "jq failed"
    # The report goes first: without the state beside it, it is no verdict.
    "$KOTO" context add "$SESSION" "research/phase6_$SEAT-recheck.md" --from-file "$WORK/new-report" >/dev/null \
        && "$KOTO" context add "$SESSION" "$STATE_KEY" --from-file "$WORK/state.new" >/dev/null \
        || die "koto could not record the re-read in $SESSION; run this command again"
    rm -f "$REPORT" "$READ" "$FROM" "$STARTED" "$DIR/phase6_$SEAT-packet.md" \
        || die "the re-read is recorded, but its files in $DIR can't be removed; remove them, and don't record it again"
    say "recorded: the $SEAT reviewer's re-read, verdict $VERDICT, approach changed: $APPROACH"
    ;;
esac
exit 0
