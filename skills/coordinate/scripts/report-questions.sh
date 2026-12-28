#!/usr/bin/env bash
# report-questions.sh -- extract a worker report's questions. The
# report_questions state's default action: every admitted report crosses it,
# so no question in a report reaches the dispatcher except through an entry's
# verdict.
#
# Usage: report-questions.sh --session S
#        report-questions.sh --hold --session S [--at-most SECS]
#
# --hold waits for the run koto started in the background: it returns when
# that run has ended, at once when it already has or when none was started,
# and after SECS (310, ten more than the run's own limit) at the latest. When
# koto's runner is gone but the read it started lives on (koto says
# `orphaned`), it waits for that read too, which it finds in the process list,
# since koto records only the runner's pid. It
# reads the run's files and changes nothing, so it can be run again. Nothing
# else wakes a coordinator when the run ends: koto's `retry_after_secs` is
# only a number.
#
# Reads only engine-written or gated values: the report text (the context key
# worker_report, gated at take_report), how it arrived (report_source, written
# on the edges into take_report), and report_facts' sealed REPORT capture,
# which says whether the report has a holding (`holding <pr|none> <topic>`,
# or `progress <pr|none> <topic>` for a checkpoint report) or
# not (`unknown <topic>`, `refused <topic> <why>`) and names its topic. With a
# holding, the holding's row (state-holding.sh --read) gives its entry point,
# and the Decisions section (state-decision.sh --list) the entries a citation
# or a first line refers to.
#
# What it extracts, skipping lines inside fenced code (``` or ~~~) and quoted
# lines (`>`):
#   - every numbered item under a line reading exactly `Questions:`, up to the
#     first line that is neither a numbered item nor blank. An item's
#     `(decision <n>)` is its citation only when there is a holding and entry
#     <n>'s Source is `worker <topic>`, read from the row its latest unedited
#     `decisions` entry holds when <n> is archived (the entries the
#     record/archive/ markers name, or every entry on a record without
#     markers or when a cited row is in no marked entry); any other citation
#     is dropped;
#   - every other line ending in `?`, and every other line the phrasing list
#     marks as a decision (phrasing-lib.sh);
#   - each marked `addressed` when the list's person-addressing patterns match.
# A coordinator's fixed first lines are honored only with a holding whose entry
# point is /shirabe:coordinate:
#   `Decision <n> round <r>.`  one escalation: the question is the line before
#       the options, each option a numbered line with its explanation on the
#       indented lines under it, kept as `<option> -- <explanation>` (the
#       recommendation's note dropped, its option kept as `recommended`). The
#       last line must be
#       `Digest: <sha256>` of every byte above it, or the report is unreadable.
#       An entry already opened from the same source gives `none`, so a re-sent
#       escalation opens nothing.
#   `Withdrawn: decision <n> round <r>.`  one withdrawal, when an entry was
#       opened from that source, settled or not: it becomes evidence there,
#       which reopens the entry; with no such entry, `none`. The whole report
#       must be the withdrawal as rendered (that line, a blank, the question,
#       a blank, the fixed closing sentence, then only blank lines), or it is
#       unreadable, so nothing sent with it is lost.
#   `Answer: ...` is ordinary text.
# Without a holding every citation is dropped and no first line is honored;
# the source is the topic the report named.
#
# The holding's row and the Decisions section serve only a question, a
# citation or a coordinator's fixed lines, so they are read only when the
# report's text has one of those or koto lists a question waiting on this
# session; the plain check below reads the row too, for its return path. koto's list of open questions is read for every report but one: a
# plain checkpoint message, whose verdict is `none` at once (shirabe#3560). The
# read's cost grows with every run the host keeps, and such a message asks
# nothing. It is plain only when all of this holds, and a check that fails or
# can't be made has the list read as ever:
#   - it arrived as the wait state's `progress` event, as the session log has
#     it (a report take_report demoted, which reads as progress too, isn't
#     plain), and report_facts found its holding and refused no pull request;
#   - its text holds no line that seems to ask something (`unplaced`, below), no
#     question identity and no coordinator's fixed line, wherever they stand.
#     That is wider than what is extracted below, which passes over a question
#     inside a line and a quoted or fenced one;
#   - this visit's tries aren't spent (see "the reads that failed");
#   - wait_target is there (each `leg` tick writes it, a ring's included) and
#     lists no question here without an entry (`unentered`);
#   - this run continues no other (no `koto/links/continues/` key, none that
#     starts `coord/predecessor`). `unentered` holds what is addressed to this
#     session by name, and a worker taken over from an earlier run may still
#     address that one. Nothing in the record tells such a worker for good: a
#     re-brief moves its holding's `dispatched`;
#   - the worker's holding names a request leg and koto reads that request here.
#     `unentered` comes from this machine's store alone, and a worker on another
#     one always reports by message;
#   - the worker is no coordinator itself (entry point /shirabe:coordinate). A
#     question it passed up is its own worker's, whose machine the leg says
#     nothing about.
# A question raised in koto beside a plain message isn't lost: it stays open
# there, the next `leg` tick lists it in `unentered`, and from then on any
# progress message has the list read, so its raiser's opens the entry.
#
# A line of a checkpoint message that seems to ask something, though no question
# was taken from it, opens no entry, beside a taken one too, and the verdict
# ends `unplaced:<n>`, n the number of such lines: one with a question mark or a
# decision phrasing, each line under a questions heading up to a blank line and
# each list item after it, and any other line
# with the word `question` in it or `Q1` or `Q:` in front, a heading with nothing
# under it included. Two shapes ask nothing, each only with a blank line or the
# end of the message after it: a line that says there are none and nothing else
# (`No open questions.`, `Questions: none`), and a bare questions heading with
# only that or a word for nothing (`None.`, `n/a`) under it. A
# line that only speaks of a question is counted too, since it can't be told
# from one that asks. A question written with none of these can't be told from a
# plain sentence.
#
# The reads that failed. koto runs this in the background with a limit of 300
# seconds, and starts it again on the tick after a run that ended badly. Such
# a run exits 2, is stopped or is lost, and never seals a verdict, so a
# question it didn't get to read is never `none`. After MAX_TRIES of them in
# this visit (coord-log.sh action-runs counts them, whatever way they ended;
# an earlier report's don't count) the next run reads neither koto's questions
# nor the holding. It seals the questions in the text, with no citation, and
# one item more, `unread: true`, saying that what koto holds for this report
# isn't known, which part the last try stopped at (left out when that try
# named none), and how to read it by hand.
# state-decision.sh --open-from-report opens that item as it is worded here,
# so it waits as a decision of the coordinator's; the question itself stays
# open in koto and listed by wait-target.sh as `unentered`. When the text is
# over the cap that run is `overflow` as any other, stores no list and opens no
# such decision: the worker's next report is a new visit, which reads koto
# again. A count that can't
# be read is taken as spent, so it can't start the tries over for ever. On
# that run a report that can't be read, one with a holding that carries a
# coordinator's fixed line (it can't be checked without the holding) and any
# other failure short of the seal are `unreadable`, with no such decision.
#
# On every other run but a plain checkpoint message's (above), the questions
# koto lists as open at this session and raised by the reporting worker (see "questions held by identity" below) are
# items whatever the text says, and stand first in the list. A run that ends
# before it stores a list, on a re-sent escalation's `none` for one, opens none
# of them: they stay open in koto, and in wait-target.sh's `unentered`. A text
# line naming a question identity
# (`<session>/<decision id>`, state-schema.jq's re_identity, standing as a
# word of its own, so a link to a CI run is not one) opens nothing. Every line
# left out that way is counted: the verdict ends `dropped:<n>` when n > 0.
# A part of the session's tree koto couldn't read (another machine that
# didn't answer, say) is unknown, never zero: stderr names each part, and the
# verdict ends `unknown:<machine>[/<machine>]`.
# A withdrawal whose question line is an identity that an entry here holds
# carries that identity, and reaches that entry whatever its source.
#
# Each item: {index, kind: question|escalation|withdrawal, text, source,
# addressed, cite}, plus options and recommended for an escalation, n and
# round for a coordinator's escalation or withdrawal, identity and options
# for a question held by identity, and unread (true) and options for the one
# item that stands for koto's unread questions, whose source is `self` and
# whose wording is final. The source has no stamp;
# state-decision.sh --open-from-report adds it.
#
# Verdicts (sealed to this visit; each may end `dropped:<n>`, then
# `unplaced:<n>`, then
# `unknown:<machines>`, then `unread:koto-questions` when the tries were
# spent, see above):
#   questions <count> keyseal:<seq>:<sha256>   the list is in coord/questions.json,
#       stored with coord-log.sh seal --file --key; keyseal is that key's seal,
#       carried in the engine-written capture so a reader can check the key
#   none        nothing to extract
#   overflow    more than 10 items, or a worker's question over 400
#               characters (a coordinator's escalation is worded by that
#               coordinator and isn't held to it); nothing stored
#   unreadable  the report can't be read, names no dispatch topic, or is a
#               coordinator's escalation that doesn't hash to its digest or
#               has no question or options, or a report from a coordinator
#               holding that carries a digest line, the fixed answer line or
#               a withdrawal's fixed line anywhere (indented or quoted too)
#               but isn't that message exactly as rendered. It fails closed:
#               a coordinator's own report that happens to hold such a line
#               goes to the human too. It goes to the human (surface):
#               an escalation altered in transit can be neither trusted nor
#               bounced back as a worker's rebrief
# Exit codes: 0 a verdict was printed; 2 a read failed; 64 usage.
set -uo pipefail

PROG=report-questions
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION=
HOLD=0 AT_MOST=310
usage() { sed -n '/^# Usage:/,/^# Reads only/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --hold) HOLD=1; shift ;;
        --at-most) [ $# -ge 2 ] || usage; AT_MOST=$2; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
case "$AT_MOST" in '' | *[!0-9]*) usage ;; esac
SCOPE= NAME= REPO=
. "$HERE/state-common.sh"
. "$HERE/phrasing-lib.sh"
. "$HERE/background-lib.sh"
MAX_ITEMS=10 MAX_LEN=400

# The script itself, or the open-questions read it started.
[ "$HOLD" = 0 ] || bg_hold report_questions "$AT_MOST" 'report-questions[.]sh|decisions open'
# The patterns live in variables: bash 3.2 and later read an escaped pattern
# written inline in [[ =~ ]] differently.
RE_ESC='^Decision ([1-9][0-9]*) round ([1-9][0-9]*)\.$'
# A withdrawal's closing sentence, as decision-render.sh writes it.
WDR_CLOSING='New evidence reopened this decision, so the escalation is withdrawn. No answer is needed.'
RE_WDR='^Withdrawn: decision ([1-9][0-9]*) round ([1-9][0-9]*)\.$'
T=$(mktemp -d "${TMPDIR:-/tmp}/report-questions.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
# One record read for the step: the holding row and the Decisions section
# come from one read of those two sections (shirabe#1315).
rs_once_begin "$T/once" "holdings decisions" || lib_die2 "cannot make a temporary directory"
# DROPPED: the report lines left out for naming a question identity, counted
# in every verdict as `dropped:<n>` when there are any, so no line goes
# unaccounted for.
DROPPED=0
# UNPLACED: a checkpoint message's lines that seem to ask something and from
# which no question was taken (see the header).
UNPLACED=0
# UNKNOWN: the machines whose part of this session's tree koto couldn't read.
UNKNOWN=
# This visit's failed runs, and whether they are spent (see the header).
bg_tries report_questions
verdict() {
    local t=$1
    [ "$DROPPED" -gt 0 ] && t="$t dropped:$DROPPED"
    [ "$UNPLACED" -gt 0 ] && t="$t unplaced:$UNPLACED"
    [ -n "$UNKNOWN" ] && t="$t unknown:$UNKNOWN"
    [ "$SPENT" = 1 ] && t="$t unread:koto-questions"
    bash "$HERE/coord-log.sh" seal --session "$SESSION" --state report_questions --token "$t" || lib_die2 "cannot seal the verdict"
    exit 0
}
# fail <why>: the run failed and koto starts another, until the tries are
# spent; from then on the report goes to the human, never round again.
fail() {
    [ "$SPENT" = 1 ] || lib_die2 "$@"
    echo "$PROG: $*" >&2
    verdict unreadable
}
# A question identity (state-schema.jq's re_identity), standing as a word of
# its own: not inside a longer path such as a link to a CI run
# (.../actions/runs/<id>), whose last two parts have the same shape.
RE_IDENT='(^|[^A-Za-z0-9._/-])[A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{1,20}([^A-Za-z0-9/]|$)'
RE_IDENT_LINE='^[A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{1,20}$'
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# The report and its holding.
"$KOTO" context get "$SESSION" worker_report > "$T/report" 2> "$T/koto.err" || { cat "$T/koto.err" >&2; verdict unreadable; }
[ -s "$T/report" ] || verdict unreadable
VIA=$("$KOTO" context get "$SESSION" report_source) || fail "cannot read how the report arrived (report_source)"
case "$VIA" in *[![:space:]]*) ;; *) fail "cannot read how the report arrived (report_source): koto gave an empty answer" ;; esac
# A leg report is the one line report-source.sh builds (its format is the
# contract with that script). Its reason field is where a worker's question
# goes, so that field alone is read: a reason ending in `?` is a question
# although the line goes on with the pull request field and the six after it.
# The trailing slots are stripped as one chain, from the last place the whole
# chain of labels follows, so a reason that holds `; pull request` keeps it.
# A line in any other shape is read whole.
LEG_TAIL='; pull request *; artifact *; version *; scope *; host *; record *; successor *'
if [ "$VIA" = leg ]; then
    LINE=$(cat "$T/report")
    # shellcheck disable=SC2295 # LEG_TAIL is a pattern on purpose
    case "$LINE" in
        "leg result: "*"; reason "*$LEG_TAIL)
            LINE=${LINE#*; reason }
            printf '%s\n' "${LINE%$LEG_TAIL}" > "$T/report" ;;
    esac
fi
REPORT=$(bash "$HERE/coord-log.sh" capture --session "$SESSION" --name REPORT --state report_facts)
case $? in 0) ;; 1) echo "$PROG: no sealed report_facts verdict from its latest visit" >&2; verdict unreadable ;; *) fail "cannot read the report_facts capture" ;; esac
set -f; set -- $REPORT; set +f
HOLDING=0 PR=
case "${1-}" in
    holding|progress) HOLDING=1 TOPIC=${3-}; [ "${2-none}" = none ] || PR=$2 ;;
    unknown|refused) TOPIC=${2-} ;;
    *) echo "$PROG: report_facts' verdict is not one this reads: ${1-}" >&2; verdict unreadable ;;
esac
# Every entry this list opens names the topic in its source, so a report that
# names none (report_facts' `unknown -`) can't be recorded.
[[ $TOPIC =~ $RE_TOPIC ]] || { echo "$PROG: the report names no dispatch topic" >&2; verdict unreadable; }

# --- what the text holds ----------------------------------------------------------------

# One awk pass classifies every line, so the cost is linear in the report and
# a long fenced log costs no more than reading it. Each line comes out as
# <line number><TAB><class><TAB><text, trimmed>:
#   item  a numbered item of the Questions part (its number dropped)
#   q     any other line ending in `?`
#   line  any other non-blank line, a candidate for the phrasing list
# Lines inside a fence (``` or ~~~, closed by the same mark) and quoted lines
# are left out. A fence that never closes hides nothing: its opener is read as
# text and so is everything after it.
awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    { sub(/\r$/, ""); L[NR] = $0 }
    END {
        open = 0
        for (i = 1; i <= NR; i++) {
            t = trim(L[i])
            if (t !~ /^(```|~~~)/) continue
            m = substr(t, 1, 3)
            if (!open) { open = i; mark = m }
            else if (m == mark) { for (j = open; j <= i; j++) F[j] = 1; open = 0 }
        }
        inpart = 0
        for (i = 1; i <= NR; i++) {
            if (F[i]) { inpart = 0; continue }
            t = trim(L[i])
            if (t ~ /^>/) { inpart = 0; continue }
            if (t == "Questions:") { inpart = 1; continue }
            if (inpart) {
                if (t ~ /^[1-9][0-9]*[.)] +[^ ]/) { sub(/^[1-9][0-9]*[.)] +/, "", t); print i "\titem\t" t; continue }
                if (t == "") continue
                inpart = 0
            }
            if (t == "") continue
            if (t ~ /\?$/) print i "\tq\t" t
            else print i "\tline\t" t
        }
    }' "$T/report" > "$T/classified" || fail "cannot read the report's lines"

# The candidates for the phrasing list, matched in one grep pass.
awk -F'\t' '$2 == "line"' "$T/classified" > "$T/cand"
cut -f3- "$T/cand" > "$T/cand.txt"
phrase_lines decision "$T/cand.txt" > "$T/cand.hit" || fail "the phrasing list can't be read"
{ awk -F'\t' '$2 != "line"' "$T/classified"
  awk 'NR == FNR { hit[$1] = 1; next } hit[FNR]' "$T/cand.hit" "$T/cand"
} | sort -n > "$T/all.raw"
# A line naming a question identity opens nothing from the text: a question
# held by identity is read from koto's listing below, and one koto doesn't
# list (an identity in the text alone) opens no entry. Each line left out is
# counted (DROPPED), and the verdict says how many.
grep -vE "$RE_IDENT" "$T/all.raw" > "$T/all"
case $? in 0|1) ;; *) fail "cannot read the report's lines" ;; esac

# --- the holding and the Decisions section --------------------------------------------------

EP= SECTION='{"next":1,"entries":[]}'
# jq reads the section from this file (--slurpfile secs, bound as $sec), never
# from an argument: a long-running record's section outgrows the 128 KiB one
# argument may hold on Linux, and jq would not start (shirabe#2042).
printf '%s' "$SECTION" > "$T/section.json" || fail "cannot write the Decisions section"
# read_record: the holding's row, when there is one, and the Decisions
# section, once, when something needs them (see the header).
RECORD_READ=0
read_record() {
    [ "$RECORD_READ" = 0 ] || return 0
    RECORD_READ=1
    if [ "$HOLDING" = 1 ]; then
        reading "the holding for $TOPIC"
        ROW=$(bash "$HERE/state-holding.sh" --session "$SESSION" --topic "$TOPIC" --read) || fail "cannot read the holding for $TOPIC"
        EP=$(printf '%s' "$ROW" | jq -r '.entry_point // ""')
    fi
    reading "the record's Decisions section"
    SECTION=$(bash "$HERE/state-decision.sh" --session "$SESSION" --list) || fail "cannot read the Decisions section"
    printf '%s' "$SECTION" > "$T/section.json" || fail "cannot write the Decisions section"
}
FIRST=$(head -1 "$T/report" | tr -d '\r')
# A coordinator's fixed lines, wherever they stand (see "a coordinator's
# fixed first line" below, which reads them).
PFX='^[[:space:]>]*'
RE_ESC_LINES="$PFX(Digest: [0-9a-f]{64}|Answer naming decision [1-9][0-9]* round [1-9][0-9]* )"
RE_WDR_LINES="${PFX}Withdrawn: decision [1-9][0-9]* round [1-9][0-9]*\\."
FIXED=0
if [[ $FIRST =~ $RE_ESC ]] || [[ $FIRST =~ $RE_WDR ]] || grep -qaE "$RE_ESC_LINES|$RE_WDR_LINES" "$T/report"; then FIXED=1; fi
# The lines of a checkpoint message that seem to ask something and weren't taken
# above (see the header). It isn't a list of known headings: any line with the
# word `question` in it does, and so does one with `Q1` or `Q:` in front. Two
# shapes alone are exempt (exempt, below); any other such line is counted, or
# what stands under it. The count is still 0 when all that stands under it was
# taken as questions, so plain_progress needs its own check that none was.
# A report take_report demoted to `progress` is counted as well.
if [ "${REPORT%% *}" = progress ] && [ "$FIXED" = 0 ]; then
    phrase_lines decision "$T/report" > "$T/asks" || fail "the phrasing list can't be read"
    cut -f1 "$T/all.raw" > "$T/taken" || fail "cannot read the report's lines"
    # A NUL would end the line in some awks and not in others.
    UNPLACED=$(tr '\000' '\001' < "$T/report" | LC_ALL=C awk '
        function count(l) { if (!(l in taken) && !(l in seen)) { seen[l] = 1; n++ } }
        function close_part() { if (head && !under) count(head); head = 0 }
        # The raw line decides, so a line of markup alone (a code fence) is not blank.
        function blank(i) { return i > last || raw[i] ~ /^[ \t]*$/ }
        # nothing: only a word for nothing. A - alone on its line is not one: it
        # is an empty item or underlines a heading.
        function nothing(s) { return s != "-" && s ~ ("^" NOTHING "$") }
        # says_none: only a sentence that there are no questions. One that ends in
        # a colon announces something.
        function says_none(s) { return s ~ ("^" LEAD "(no|zero)( " KIND ")* questions?" TAIL STOP "$") || s ~ ("^" BEFORE "question(s|[(]s[)])?" TAIL ":[ ]*" NOTHING "$") }
        # speaks: the word, or a label (Q1, Q:) behind marks, tags and up to five
        # short leads (`1.`, `[x]`, `| 1 |`). One anchored step at a time: a single
        # pattern for all of it takes minutes on a long line of dashes.
        function speaks(i,    s) {
            if (text[i] ~ /question/) return 1
            s = tolower(raw[i]); if (label(s)) return 1
            gsub(/<\/?[a-z][^<>]*>/, " ", s); return label(s)
        }
        # The line is tried as it stands and without its tags, since a label may
        # stand in angle brackets itself (`<Q1: ...>`).
        function label(s,    k, q) {
            q = "^q([0-9]+([^a-z0-9]|$)|[^a-z0-9]*([.:)]|\357\274\232))"   # the last: a full-width colon
            sub(/^[^a-z0-9]+/, "", s)
            for (k = 0; k < 5 && s !~ q; k++)
                if (!sub(/^([0-9]+|[a-z])[^a-z0-9]+/, "", s) && !sub(/^[a-z0-9]+[.)][^a-z0-9]*/, "", s)) break
            return s ~ q
        }
        # exempt: the line says there are none, or is a bare questions heading
        # with only that under it; and a blank line or the end follows.
        function exempt(i,    j) {
            if (says_none(text[i])) return blank(i + 1)
            if (text[i] !~ ("^" BEFORE "questions?" TAIL ":?$")) return 0
            for (j = i + 1; j <= last && blank(j); j++) continue
            return j <= last && (nothing(text[j]) || says_none(text[j])) && blank(j + 1)
        }
        # heads: whether what stands under the line belongs to it.
        function heads(i,    w, words) {
            if (says_none(text[i]) || text[i] ~ /:$/ || raw[i] ~ /^[ \t>]*#/ || raw[i] ~ /^[ \t>]*(([-*+]|[0-9]+[.)])[ \t]+)?(\*\*|__).*(\*\*|__)[ \t]*$/) return 1
            w = text[i]; gsub(/[^a-z0-9]+/, " ", w); sub(/^ /, "", w); sub(/ $/, "", w)
            return split(w, words, " ") <= 4 && text[i] !~ /:/ && raw[i] !~ ITEM
        }
        BEGIN {
            ITEM = "^[ \t>]*([-*+][ \t]|[0-9]+[.)]|[A-Za-z][.)][ \t])"
            STOP = "[.!]?"
            TAIL = "( (so far|yet|open|now|for now|right now|here|at this time|at this point|at the moment|for (you|me|us|the coordinator)|from (you|me|us|my side)))*"
            LEAD = "((there are|i have|we have|still|currently) )?"
            KIND = "(more|open|new|further|other|pending|blocking|outstanding|unresolved|unanswered)"
            BEFORE = "((my|" KIND ") )*"
            NOTHING = "(none|no|nothing|n/a|0|-)" TAIL STOP
        }
        FILENAME == ARGV[1] { taken[$1 + 0] = 1; next }
        FILENAME == ARGV[2] { count($1 + 0); next }
        {
            sub(/\r$/, ""); last = FNR; raw[last] = $0
            t = tolower($0); gsub(/[_*#>`~ \t]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t)
            sub(/^([-+]|[0-9]+[.)]) +/, "", t)
            gsub(/ +:/, ":", t); gsub(/ +[.]/, ".", t)   # **Questions**: none
            text[last] = t
        }
        END {
            for (i = 1; i <= last; i++) {
                if (index(raw[i], "?") || index(raw[i], "\357\274\237")) count(i)   # and the full-width one
                if (blank(i)) { gap = 1; continue }
                if (!(i in taken) && speaks(i)) {
                    if (exempt(i)) close_part()
                    else if (heads(i)) { head = i; under = 0; gap = 0 }
                    else { count(i); under = 1 }
                    continue
                }
                if (!head) continue
                if (raw[i] ~ /^[ \t]*#/) { close_part(); continue }
                if (text[i] == "" || nothing(text[i])) { gap = 0; continue }
                # Up to a blank line, all that stands under the heading; after
                # one, only a further item.
                if (raw[i] ~ ITEM || !under || !gap) { count(i); under = 1; gap = 0 }
                else close_part()
            }
            close_part(); print n + 0
        }' "$T/taken" "$T/asks" -) || fail "cannot read the report's lines"
fi
# own_dispatches: whether this run continues no other, so every worker it has
# is one it dispatched (see the header). A failed read is no.
own_dispatches() {
    local p keys
    for p in koto/links/continues/ coord/predecessor; do
        keys=$("$KOTO" context list "$SESSION" --prefix "$p" < /dev/null 2> /dev/null) || return 1
        printf '%s' "$keys" | jq -e 'type == "array" and length == 0' > /dev/null 2>&1 || return 1
    done
}
# local_leg: whether the reporting worker answers a leg opened here and is no
# coordinator, so that a question of its own is in the store `unentered` is read
# from (see the header). A failed read is no.
local_leg() {
    local rp
    rp=$(bash "$HERE/state-holding.sh" --session "$SESSION" --topic "$TOPIC" --read 2> /dev/null \
        | jq -r 'select((.entry_point // "") | ltrimstr("/shirabe:") != "coordinate") | .return_path // "" | strings') || return 1
    [[ $rp =~ ^leg\ [a-z0-9_][a-z0-9_-]{0,63}:[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$ ]] || return 1
    rp=${rp#leg }
    "$KOTO" request get "${rp%%:*}" < /dev/null 2> /dev/null > "$T/request" || return 1
    jq -e --arg l "${rp#*:}" '(.request // .) | .legs | has($l)' "$T/request" > /dev/null 2>&1
}
# plain_progress: whether this is a plain checkpoint message (see the header).
plain_progress() {
    local ev
    [ "${REPORT%% *}" = progress ] && [ "$SPENT$FIXED$UNPLACED" = 000 ] && [ ! -s "$T/all.raw" ] || return 1
    # An escalation's first line counts here wherever it stands; FIXED takes it
    # only as the first line, since it has the report checked as a rendering.
    grep -qaE "$RE_IDENT|${PFX}Decision [1-9][0-9]* round [1-9][0-9]*\\." "$T/report"
    [ $? -eq 1 ] || return 1
    ev=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state wait --where 'event=report|progress' 2> /dev/null) || return 1
    [ "$(printf '%s' "$ev" | jq -r '.fields.event // ""')" = progress ] || return 1
    # Missing (no `leg` tick yet) or unreadable: what is listed isn't known.
    "$KOTO" context get "$SESSION" wait_target 2> /dev/null > "$T/target" || return 1
    jq -e 'type == "object" and .unentered == []' "$T/target" > /dev/null 2>&1 || return 1
    own_dispatches && local_leg
}
! plain_progress || verdict none
if [ "$SPENT" = 1 ]; then
    [ "$HOLDING$FIXED" != 11 ] || { echo "$PROG: the report carries a coordinator's fixed lines, which can't be checked without its holding" >&2; verdict unreadable; }
elif [ "$HOLDING" = 1 ] && { [ -s "$T/all" ] || [ "$FIXED" = 1 ]; }; then
    read_record
fi

# --- questions held by identity -----------------------------------------------------------
# The questions koto lists as open and waiting on this session, from its
# walk-backed read of this session's tree across machines (koto decisions open
# --person owner --at <session> --format v1, items that wait on
# session:<session>: their waiting_on_now, the session a question waits on
# once a takeover is followed, so one addressed to a superseded run or to an
# anchor this run took over counts, or their waiting_on from a koto that
# doesn't give waiting_on_now), whose raiser is the reporting worker: its session
# (raised_by) is the topic or `<skill>-<topic>` (scripts/skill-session.sh's
# naming, the skill read from the holding's entry point), or, for a nested
# coordinator's holding, the latest pass-up of it was recorded by a
# coordinator session for the topic (`coordinate-...-<topic>-<stamp>`, read
# from koto decisions history). Each is an item {kind: question, identity,
# text: its ask, options: its labels, source: `question <identity>`} read from
# koto decisions content read, whatever the report text says; an identity
# that already has an entry, or that koto listed twice, adds nothing. These
# items don't count toward the caps. One whose stored content koto refuses as
# incomplete is an item too, with no options, whose text says so and gives the
# command that withdraws it; it doesn't stop the others. An empty answer from
# koto for the open questions, or a question's content or history, counts as a
# failed read, which stops the run. Limit: a worker session named any other way
# is not matched, and its questions open nothing until it reports them.
koto_json() { # koto_json <file> <args...>: a failed koto read stops the run, an empty answer included
    local f=$1; shift
    "$KOTO" "$@" > "$f" 2> "$T/koto.err" || koto_failed "$1" "$2"
    lib_answer_empty "$f" || return 0
    printf 'koto gave an empty answer to: koto %s\n' "$*" > "$T/koto.err"
    koto_failed "$1" "$2"
}
koto_failed() { lib_scrub < "$T/koto.err" >&2; echo >&2; fail "cannot read koto ($1 $2)"; }
: > "$T/kitems"
# unread_item: the one item for the questions koto holds and this visit's runs
# couldn't read (see the header).
unread_item() {
    case "$VIA" in leg) HOW="as its leg's result" ;; *) HOW="by message" ;; esac
    case "${TRIES:-x}" in x) TRIED="this visit's failed tries can't be counted" ;; *) TRIED="$TRIES tries failed" ;; esac
    jq -nc --arg s "$SESSION" --arg t "$TOPIC" --arg how "$HOW" --arg pr "$PR" --arg at "$ENTERED" --arg n "$ENTRY" --arg tried "$TRIED" --arg part "$STOPPED" '
        {kind: "question", unread: true, source: "self", addressed: false, cite: null,
         text: ("Does worker \($t) have a question open at this run? Not known: its report, sent \($how)"
            + (if $pr == "" then "" else " about pull request #\($pr)" end)
            + (if $at == "" then "" else " and taken in at \($at) (report_questions visit \($n))" end)
            + ", was read without the questions koto holds for it, because \($tried)"
            + (if $part == "" then "" else ", the last one while reading \($part)" end)
            + ". Not read: the open questions koto lists at this run. Read them by hand with: koto decisions open --person owner --at \($s) --format v1"
            + " -- an item whose raised_by is \($t) or ends in -\($t) is this worker'"'"'s, and if \($t) is itself a coordinator, so is one whose latest pass-up in koto decisions history <identity> was made by its session, coordinate-...-\($t)-<stamp>"),
         options: ["none open -- the list, read by hand, holds no question of \($t)'"'"'s",
                   "open -- it holds one or more: each stays open in koto until it is settled or passed up there, or \($t) reports again and this run opens its entry"]}' \
        > "$T/kitems" || fail "cannot build the item for the questions that weren't read"
}
read_koto_questions() {
    reading "koto's open questions at $SESSION"
    koto_json "$T/open.json" decisions open --person owner --at "$SESSION" --format v1
    jq -e '(.items | type) == "array" and (.unread | type) == "array"' "$T/open.json" > /dev/null \
        || fail "koto's open questions carry no items and unread lists; this koto doesn't give the combined read"
    # A part of this session's tree koto couldn't read: what is open there is
    # unknown for its machine, never none. Each part is named on stderr, and every
    # verdict ends `unknown:<machine>[/<machine>]` (labels reduced to name
    # characters), as it ends `dropped:<n>`.
    jq -r '.unread[] | "\(.machine // "machine not known")\t\(.part // "")\t\(.reason // "")"' "$T/open.json" > "$T/unread.tsv" \
        || fail "koto's unread parts are not JSON"
    while IFS=$'\t' read -r um upart ureason; do
        printf '%s: questions under %s on machine %s are unknown, not none: %s: %s\n' "$PROG" "$SESSION" "$um" "$upart" "$ureason" | lib_scrub >&2
        um=$(printf '%s' "$um" | tr -c 'A-Za-z0-9._-' '-')
        case "/$UNKNOWN/" in *"/$um/"*) ;; *) UNKNOWN=${UNKNOWN:+$UNKNOWN/}$um ;; esac
    done < "$T/unread.tsv"
    # Matching the raiser takes the holding's entry point, and a question that
    # already has an entry is skipped, so both are read once koto lists any
    # question waiting on this session.
    if jq -e --arg s "$SESSION" 'any(.items[]; (.waiting_on_now // .waiting_on) == "session:\($s)")' "$T/open.json" > /dev/null; then
        read_record
        SKILL=${EP#/shirabe:}
        jq -r --arg s "$SESSION" --arg w1 "$TOPIC" --arg w2 "$SKILL-$TOPIC" '[.items[]
            | select((.waiting_on_now // .waiting_on) == "session:\($s)")
            | [.identity, (if .raised_by == $w1 or .raised_by == $w2 then "raised" else "other" end), .raised_by]]
            | unique_by(.[0]) | .[] | @tsv' "$T/open.json" > "$T/open.tsv" || fail "koto's open questions are not JSON"
        while IFS=$'\t' read -r qid how raiser; do
            if [ "$how" != raised ]; then
                [ "$EP" = /shirabe:coordinate ] || continue
                reading "the history of koto's question $qid"
                koto_json "$T/history.json" decisions history "$qid"
                jq -e --arg t "$TOPIC" '[(.entries // [])[] | select(.entry == "pass-up")] | last // {} | (.session // "")
                    | test("^coordinate-.*-" + ($t | gsub("[.]"; "\\\\.")) + "-[0-9]{8}T[0-9]{6}Z$")' "$T/history.json" > /dev/null || continue
            fi
            jq -e -L "$HERE" --arg q "$qid" 'include "state-schema"; any(.entries[]; d_identity == $q)' "$T/section.json" > /dev/null && continue
            reading "koto's question $qid"
            if ! "$KOTO" decisions content read "$qid" > "$T/content.json" 2> "$T/koto.err"; then
                lib_content_incomplete "$T/content.json" || koto_failed decisions content
                jq -nc --arg q "$qid" --arg r "$raiser" '{kind: "question", identity: $q,
                    text: "Question \($q) is incomplete: its stored content does not hash to its packet, so it can'"'"'t be read. Withdraw it with: koto decisions answer \($r) \($q | split("/")[1]) --in \($r) --outcome withdrawn --reason '"'"'incomplete question'"'"' --by session",
                    options: [], source: "question \($q)", addressed: false, cite: null}' >> "$T/kitems" \
                    || fail "cannot build the item for $qid"
                continue
            fi
            if lib_answer_empty "$T/content.json"; then
                printf 'koto gave an empty answer for the content of %s\n' "$qid" > "$T/koto.err"
                koto_failed decisions content
            fi
            jq -c --arg q "$qid" '{kind: "question", identity: $q,
                text: ((.ask // .question // $q) | gsub("[\r\n]+"; " ") | gsub("@"; "&#64;")),
                options: [(.options // [])[] | .label | gsub("[\r\n]+"; " ") | gsub("@"; "&#64;")],
                source: "question \($q)", addressed: false, cite: null}' "$T/content.json" >> "$T/kitems" \
                || fail "koto's content for $qid is not JSON"
        done < "$T/open.tsv"
    fi
}
if [ "$SPENT" = 1 ]; then unread_item; else read_koto_questions; fi
# Whether an entry was opened from <source> (a source without its stamp), settled or not.
opened_from() { printf '%s' "$SECTION" | jq -e --arg p "$1 [" 'any(.entries[]; .source | startswith($p))' >/dev/null; }

# write_list <file of JSON items, one per line>: cap, store, seal.
write_list() {
    local n
    # koto's items come first; only the text's own count toward the caps.
    cat "$T/kitems" "$1" > "$T/merged" || fail "cannot build the list"
    n=$(jq -s 'length' "$T/merged")
    [ "$n" -gt 0 ] || verdict none
    if [ "$(jq -s 'length' "$1")" -gt "$MAX_ITEMS" ] || jq -s -e --argjson m "$MAX_LEN" 'any(.[]; .kind == "question" and (.text | length) > $m)' "$1" >/dev/null; then
        verdict overflow
    fi
    jq -s 'to_entries | map(.value + {index: (.key + 1)})' "$T/merged" > "$T/questions.json" || fail "cannot build the list"
    local keyseal
    keyseal=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state report_questions --file "$T/questions.json" --key coord/questions.json) \
        || fail "cannot store the question list"
    [[ $keyseal =~ ^sealed:[0-9]+:[0-9a-f]{64}$ ]] || fail "the list's seal is malformed"
    verdict "questions $n keyseal:${keyseal#sealed:}"
}

# --- a coordinator's fixed first line ---------------------------------------------------

if [ "$HOLDING" = 1 ] && [ "$EP" = /shirabe:coordinate ]; then
    # A report holding a digest line or the fixed answer line anywhere, after
    # any run of spaces, tabs and quote marks (indented, quoted, both), is an
    # escalation whatever else it says, and one holding a withdrawal's fixed
    # line anywhere is a withdrawal. One that isn't exactly as rendered (a
    # line put before or after it, CRLF line ends, a quoted or indented relay)
    # is unreadable, never read on as a worker's question with its digest
    # unchecked or its withdrawal lost. LAST is also the line the escalation
    # branch checks the digest against, so it is read here, once.
    LAST=$(awk 'NF { l = $0 } END { print l }' "$T/report")
    if grep -qaE "$RE_ESC_LINES" "$T/report"; then
        [[ $FIRST =~ $RE_ESC ]] && case "$LAST" in Digest:\ *) true ;; *) false ;; esac \
            || { echo "$PROG: the report carries an escalation that isn't as rendered" >&2; verdict unreadable; }
    elif grep -qaE "$RE_WDR_LINES" "$T/report"; then
        # As decision-render.sh renders it: the fixed first line, a blank, the
        # question, a blank, the fixed closing sentence, and nothing after but
        # blank lines, with no CR anywhere.
        { [[ $FIRST =~ $RE_WDR ]] && ! grep -q $'\r' "$T/report" \
            && awk -v closing="$WDR_CLOSING" '
                { L[NR] = $0 } NF { last = NR }
                END { exit !(last == 5 && L[2] == "" && L[3] != "" && L[4] == "" && L[5] == closing) }' "$T/report"; } \
            || { echo "$PROG: the report carries a withdrawal that isn't as rendered" >&2; verdict unreadable; }
    fi
    if [[ $FIRST =~ $RE_ESC ]]; then
        N=${BASH_REMATCH[1]} R=${BASH_REMATCH[2]}
        SRC="coordinator $TOPIC #$N round $R"
        # The digest covers every byte above the last line, which must be it.
        case "$LAST" in Digest:\ *) ;; *) echo "$PROG: the escalation has no digest line" >&2; verdict unreadable ;; esac
        awk -v last="$LAST" '{ lines[NR] = $0 } END { for (i = NR; i > 0 && lines[i] != last; i--); for (j = 1; j < i; j++) print lines[j] }' \
            "$T/report" > "$T/above"
        [ "$(sha < "$T/above")" = "${LAST#Digest: }" ] || { echo "$PROG: the escalation doesn't hash to its digest" >&2; verdict unreadable; }
        opened_from "$SRC" && verdict none
        # The options are read upward from the fixed answer line: the block
        # of numbered lines and their indented explanations just above it,
        # and the question the line above that block. Reading from the anchor
        # means a context or problem line that happens to start with `1. `
        # is never taken for an option. Each option is written back as
        # `<option> -- <explanation>`, the form the record keeps; the
        # recommended option's note is dropped and its option noted apart.
        : > "$T/recommended"
        awk -v n="$N" -v r="$R" -v qf="$T/question" -v recf="$T/recommended" '
            { L[NR] = $0 }
            END {
                for (a = NR; a > 0; a--) if (index(L[a], "Answer naming decision " n " round " r " ") == 1) break
                if (a == 0) exit 3
                for (i = a - 1; i > 0 && L[i] == ""; i--);
                for (s = i; s > 0 && (L[s] ~ /^[1-9][0-9]*\. / || L[s] ~ /^   [^ ]/); s--);
                s++
                if (s > i || L[s] !~ /^1\. / || s < 2 || L[s - 1] == "") exit 3
                print L[s - 1] > qf
                cur = ""; why = ""
                for (j = s; j <= i; j++) {
                    if (L[j] ~ /^[1-9][0-9]*\. /) { flush(); cur = L[j]; sub(/^[1-9][0-9]*\. /, "", cur) }
                    else { w = L[j]; sub(/^   /, "", w); why = (why == "" ? w : why " " w) }
                }
                flush()
            }
            function flush() {
                if (cur == "") return
                if (match(cur, / \(recommended: .*\)$/)) { cur = substr(cur, 1, RSTART - 1); print cur > recf }
                print cur (why != "" ? " -- " why : "")
                cur = ""; why = ""
            }' "$T/above" > "$T/options" \
            || { echo "$PROG: the escalation has no question and options above its answer line" >&2; verdict unreadable; }
        [ -s "$T/question" ] && [ -s "$T/options" ] || { echo "$PROG: the escalation has no question or options" >&2; verdict unreadable; }
        jq -nc --rawfile q "$T/question" --rawfile o "$T/options" --rawfile rec "$T/recommended" --arg s "$SRC" --argjson n "$N" --argjson r "$R" '
            {kind: "escalation", text: ($q | rtrimstr("\n")), source: $s, addressed: false, cite: null, n: $n, round: $r,
             options: ($o | split("\n") | map(select(length > 0))),
             recommended: ($rec | split("\n") | map(select(length > 0)) | first // null)}' \
            > "$T/items"
        write_list "$T/items"
    elif [[ $FIRST =~ $RE_WDR ]]; then
        N=${BASH_REMATCH[1]} R=${BASH_REMATCH[2]}
        SRC="coordinator $TOPIC #$N round $R"
        # A withdrawal of an entry held by a question names its identity
        # where the question would be (decision-render.sh): it reaches the
        # entry held by that identity here, whatever its source.
        WID=$(sed -n 3p "$T/report")
        if [[ $WID =~ $RE_IDENT_LINE ]] && printf '%s' "$SECTION" | jq -e -L "$HERE" --arg q "$WID" 'include "state-schema"; any(.entries[]; d_identity == $q)' > /dev/null; then
            :
        else
            WID=
            opened_from "$SRC" || verdict none
        fi
        jq -nc --arg t "$FIRST" --arg s "$SRC" --argjson n "$N" --argjson r "$R" --arg id "$WID" \
            '{kind: "withdrawal", text: $t, source: $s, addressed: false, cite: null, n: $n, round: $r}
             + (if $id == "" then {} else {identity: $id} end)' > "$T/items"
        write_list "$T/items"
    fi
fi

# --- a worker's questions ---------------------------------------------------------------

DROPPED=$(( $(wc -l < "$T/all.raw") - $(wc -l < "$T/all") ))

# Over the cap is decided before anything else is read. A leg report can't be
# rebriefed by message (its worker answers only through the leg), so one over
# the cap goes to the human instead.
N_ITEMS=$(wc -l < "$T/all" | tr -d ' ')
# Length is counted by jq, in characters and over the whole text after the
# class field, the same count write_list's check makes; awk would count bytes
# on some systems and stop at a tab.
if [ "$N_ITEMS" -gt "$MAX_ITEMS" ] || jq -R -s -e --argjson m "$MAX_LEN" \
        'split("\n") | map(select(length > 0) | split("\t")[2:] | join("\t")) | any(length > $m)' "$T/all" > /dev/null; then
    [ "$VIA" = leg ] && { echo "$PROG: a leg report over the cap can't be rebriefed" >&2; verdict unreadable; }
    verdict overflow
fi
if [ "$N_ITEMS" = 0 ]; then : > "$T/none"; write_list "$T/none"; fi

cut -f3- "$T/all" > "$T/all.txt"
phrase_lines addressed "$T/all.txt" > "$T/addressed" || fail "the phrasing list can't be read"
# An archived entry (state-keys.md, a record moved from GitHub) is the worker's own when
# the row its latest unedited `decisions` entry holds says so, the row
# state-decision.sh --open-from-report restores. The entries are read only
# when an item of the Questions part cites an archived identifier.
OWNED='[]'
if [ "$HOLDING" = 1 ] && printf '%s' "$SECTION" | jq -e '(.archived // []) | length > 0' > /dev/null; then
    CITED=$(jq -R -s -c '[split("\n")[] | select(length > 0) | split("\t") | select(.[1] == "item")
        | .[2:] | join("\t") | capture("\\(decision (?<n>[1-9][0-9]*)\\)") | .n | tonumber] | unique' "$T/all") \
        || fail "cannot read the citations"
    if printf '%s' "$SECTION" | jq -e --argjson c "$CITED" 'any((.archived // [])[]; . as $a | $c | index($a) != null)' > /dev/null; then
        # The decisions entries are the ones a record/archive/<n> marker names
        # (shirabe#1315). A record imported before the markers has none, and
        # one that gained a marked entry since may hold a cited row only in an
        # unmarked one: either way every entry is read instead.
        ES=${RS_SESSION:-$SESSION}
        rs_list "$ES" record/archive/ "$T/marks" \
            || { lib_scrub < "$T/marks.err" >&2; echo >&2; fail "cannot list the record's archive markers"; }
        jq -r '.[] | select(test("^record/archive/[0-9]{6}$")) | ltrimstr("record/archive/")' "$T/marks" | LC_ALL=C sort > "$T/marked" \
            || fail "the marker list is not JSON"
        if [ -s "$T/marked" ]; then
            : > "$T/entries.jsonl"
            while IFS= read -r m; do
                rs_key "$ES" "record/entries/$m" "$T/entry"
                case $? in
                    0) { cat "$T/entry"; printf '\n'; } >> "$T/entries.jsonl" ;;
                    1) ;;
                    *) lib_scrub < "$T/entry.err" >&2; echo >&2; fail "cannot read record/entries/$m" ;;
                esac
            done < "$T/marked"
            jq -s -c 'map({kind, text, edited: false})' "$T/entries.jsonl" > "$T/entries.json" || fail "an entry key is not JSON"
            jq -e -L "$HERE" --slurpfile secs "$T/section.json" --argjson c "$CITED" 'include "state-schema"; $secs[0] as $sec |
                [.[] | select(.kind == "decisions") | .text | d_archive_rows[] | .decision] as $held
                | all(($sec.archived // [])[] | select(. as $a | $c | index($a) != null) | tostring; . as $n | $held | index($n) != null)' \
                "$T/entries.json" > /dev/null || rm -f "$T/entries.json"
        fi
        if [ ! -s "$T/entries.json" ]; then
            bash "$HERE/state-entry.sh" --session "$SESSION" --list > "$T/entries.json" 2> "$T/ra.err" \
                || { lib_scrub < "$T/ra.err" >&2; echo >&2; fail "cannot read the record's entries"; }
        fi
        OWNED=$(jq -c -L "$HERE" --arg topic "$TOPIC" --slurpfile secs "$T/section.json" --argjson c "$CITED" 'include "state-schema"; $secs[0] as $sec |
            ([.[] | select(.kind == "decisions" and (.edited | not))] | reverse) as $arch
            | [($sec.archived // [])[] | select(. as $a | $c | index($a) != null) | tostring as $n
               | (first($arch[] | .text | d_archive_rows[] | select(.decision == $n)) // null)
               | select(. != null and (.source | startswith("worker \($topic) ["))) | .decision]' "$T/entries.json") \
            || fail "cannot read the archived entries"
    fi
fi
# A citation is honored only on an item of the Questions part, and only for
# the reporting worker's own entry, in the body or archived.
jq -R -s -c --rawfile addr "$T/addressed" --slurpfile secs "$T/section.json" --arg topic "$TOPIC" --argjson holding "$HOLDING" --argjson owned "$OWNED" '
    $secs[0] as $sec
    | ($addr | split("\n") | map(select(length > 0) | tonumber)) as $a
    | split("\n") | map(select(length > 0)) | to_entries
    | map(.key as $k | (.value | split("\t")) as $f | ($f[2:] | join("\t")) as $text
        | ([$text | capture("\\(decision (?<n>[1-9][0-9]*)\\)") | .n] | first) as $c
        | {kind: "question", text: $text, source: "worker \($topic)",
           addressed: ($a | index($k + 1) != null),
           cite: (if $f[1] == "item" and $holding == 1 and $c != null
                     and (any($sec.entries[]; .decision == $c and (.source | startswith("worker \($topic) [")))
                          or ($owned | index($c) != null))
                  then ($c | tonumber) else null end)})
    | .[]' "$T/all" > "$T/items" || fail "cannot build the list"
write_list "$T/items"
