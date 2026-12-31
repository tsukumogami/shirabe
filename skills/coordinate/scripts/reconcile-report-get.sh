#!/usr/bin/env bash
# reconcile-report-get.sh -- read the reconcile report, checked against the
# seal the engine captured when the pass wrote it.
#
# It takes no sealed token as an argument. It reads the reconcile_pass
# state's capture (RECONCILE_SEAL) from the session log itself, through the
# record feature's coord-log.sh, and requires:
#   - the capture has the form "reconciled <64 hex> sealed:<seq>:<64 hex>";
#   - its seal checks, and <seq> is the latest entry into reconcile_pass;
#   - the sha256 of context key reconcile/report.json equals the first hex;
#   - the report parses with schema coordinate-reconcile-report/v1.
# A report written by the agent, left from an earlier visit, or altered after
# the pass sealed it fails one of those. On the session store the report must
# also have been read under the run's current import facts (record/host): one
# sealed before the run was imported here, on another host, is refused with 3,
# in every mode. The reconcile gate sends the run back to reconcile_pass on
# that code, and the hub's directive runs --check on every visit and ticks
# `moved` on it, so a run imported in any state reconciles on this host.
#
# Usage:
#   reconcile-report-get.sh --session S --check   exit status only (the reconcile
#                                                  gate, and the hub's directive)
#   reconcile-report-get.sh --session S           {report, directed_transitions}
#   reconcile-report-get.sh --session S --md      the report rendered as text,
#                                                  the record line as its third
#                                                  line
#   reconcile-report-get.sh --session S --relay F the agent's own relay of the
#                                                  first report, in file F,
#                                                  checked against --md
#
# --relay renders --md and requires its heading, record line, Scope line,
# section headings and table lines in F, each verbatim and in the same order;
# lines of the agent's own may sit between and after them. Exit 1 names the
# first one missing. It reads only the file the agent gives it, so it can't see
# what the person received: it is a guard against a rewritten report, not proof
# that one reached the person intact (shirabe#2227).
#
# --md is what the first report takes. After the seal and import checks it reads
# the record line live, through `coordinate-report.sh --session S --record-line`,
# and prints `# Reconcile report`, a blank line, the record line, a blank line
# and the report's Scope line, then the rest of the report
# (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3). With no Run
# `role` row in the record it prints nothing and exits 4, so a first report
# can't go up without its role; the reconcile directive closes the gap no-role
# first. The sealed report and its seal hold no record line: --check and the
# JSON mode never read it.
#
# After the report --md adds one part more when a brief recorded in record/host
# (briefs:<label>) has render-brief.sh's section on owner answers that couldn't
# be read: the line `## Owner answers that couldn't be read at the handover`,
# then what `shirabe question pending --in S` says of them now. Some don't show,
# each named; all can be read; or the read failed. The read is made only then,
# stops after 30 seconds (RECONCILE_ANSWERS_DEADLINE), and never changes the exit
# code. A brief that is there and can't be read gets the part too. --relay asks
# for the part's first line. A recorded brief that isn't there any more gets one
# sentence, which --relay doesn't ask for. With no such section, or no brief
# recorded, nothing is read or printed.
#
# directed_transitions lists every `koto next --to` in the run, as
# "<seq> <from>-><to>": a directed transition passes any gate, so a reader is
# told rather than trusting the route.
#
# Exit codes: 0 read and checked; 1 refused (no sealed report, a mismatch);
# 2 the log or a context key can't be read (with --md, the record line too);
# 3 the report was sealed before the run was imported to this host; 4 (--md)
# the record holds no Run `role` row (the gap no-role), nothing printed;
# 64 usage.
#
# Requires: bash 3.2+, jq, koto, shirabe for that part (SHIRABE_BIN, else on
# PATH), and a sha256 tool (sha256sum or shasum).
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)

PROG=reconcile-report-get
# shellcheck source=reconcile-deps.sh
. "$HERE/reconcile-deps.sh"

STATE=reconcile_pass
KEY=reconcile/report.json
SESSION="" MODE=json RELAY=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || exit 64; SESSION=$2; shift 2 ;;
        --check) MODE=check; shift ;;
        --md) MODE=md; shift ;;
        --relay) [ $# -ge 2 ] || exit 64; MODE=relay; RELAY=$2; shift 2 ;;
        *) exit 64 ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z][A-Za-z0-9._-]*$ ]] || exit 64
[ "$MODE" != relay ] || [ -r "$RELAY" ] || { echo "reconcile-report-get: --relay needs a readable file, got [$RELAY]" >&2; exit 64; }

fail() { echo "reconcile-report-get: $2" >&2; exit "$1"; }

CAP=$("$BASH" "$RD_COORD_LOG" capture --session "$SESSION" --name RECONCILE_SEAL --state "$STATE")
case $? in
    0) ;;
    1) fail 1 "no sealed reconcile capture from the latest visit to $STATE" ;;
    *) fail 2 "the session log can't be read" ;;
esac
[[ $CAP =~ ^reconciled\ ([0-9a-f]{64})\ sealed:[0-9]+:[0-9a-f]{64}$ ]] \
    || fail 1 "the latest capture is not a sealed reconcile report"
WANT=${BASH_REMATCH[1]}

T=$(mktemp -d "${TMPDIR:-/tmp}/reconcile-report-get.XXXXXX") || fail 2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT
koto context get "$SESSION" "$KEY" > "$T/report.json" 2>/dev/null || fail 2 "context key $KEY can't be read"
[ "$(rd_sha256 < "$T/report.json")" = "$WANT" ] || fail 1 "$KEY does not match the sealed report"
jq -e '.schema == "coordinate-reconcile-report/v1"' "$T/report.json" >/dev/null 2>&1 \
    || fail 1 "$KEY is not a coordinate-reconcile-report/v1 document"

# A report sealed before the run was imported here was read on another host:
# its workers, inventory and legs are that host's. record/host's import facts
# change with each import, and the report carries the ones it was read under,
# so a difference sends the run back to reconcile_pass for a new visit here.
if [ -n "$SESSION" ]; then
    rs_host "$SESSION" "$T/host" || fail 2 "record/host can't be read"
    # jq -e exits 1 only for a false comparison; any other code is a jq
    # failure, which must not read as an import and loop the run to the pass.
    jq -e --slurpfile r "$T/report.json" '
        (if (.source_session // "") == "" then null
         else {source_session, source_workspace: (.source_workspace // ""), template_hash: (.template_hash // "")} end)
        == ($r[0].header.import // null)' "$T/host" >/dev/null 2>&1
    case $? in
        0) ;;
        1) fail 3 "the sealed report was read before this run was imported here; it is reconciled again on this host" ;;
        *) fail 2 "record/host or the report couldn't be compared" ;;
    esac
fi

# The owner answers the run's brief says couldn't be read at the handover.
# render-brief.sh writes that section; its heading is matched whole.
UNREAD_SECTION="## Owner answers that couldn't be read"
UNREAD_LINE="## Owner answers that couldn't be read at the handover"
# 30 seconds: `question pending` ends its own reads after its first ones at 20
# (LISTING_BUDGET), and the first ones get the rest.
UNREAD_SECS=${RECONCILE_ANSWERS_DEADLINE:-30}

# unread_brief: reads every brief record/host names. HAS is 1 when one has the
# section, its answers in $T/named.jsonl; BAD when one is there and can't be
# read, or a line of its section has another form; GONE when one isn't there.
unread_brief() {
    local b n=0
    HAS=0 BAD=0 GONE=0 WHICH=The
    : > "$T/named.jsonl"
    jq -r 'to_entries[] | select(.key | startswith("briefs:")) | .value | tostring' "$T/host" > "$T/briefs" || { BAD=1; return; }
    while IFS= read -r b; do
        n=$((n + 1))
        [ "$n" = 1 ] || WHICH=A
        case "$b" in /*) ;; *) BAD=1; continue ;; esac
        [ -e "$b" ] || { GONE=1; continue; }
        [ -f "$b" ] && [ -r "$b" ] || { BAD=1; continue; }
        grep -qxF -- "$UNREAD_SECTION" "$b" || continue
        # A brief whose predecessor couldn't name any has no list lines.
        awk -v h="$UNREAD_SECTION" '/^## / { on = ($0 == h); next } on && /^- /' "$b" > "$T/lines"
        jq -R -c -n 'inputs | capture("^- `(?<identity>[^`]+)`.*: answer `(?<answer>[^`]+)` \\(")' "$T/lines" > "$T/one.jsonl" || { BAD=1; continue; }
        [ "$(wc -l < "$T/one.jsonl")" -eq "$(wc -l < "$T/lines")" ] || BAD=1
        [ -s "$T/lines" ] && [ ! -s "$T/one.jsonl" ] && continue
        HAS=1
        cat "$T/one.jsonl" >> "$T/named.jsonl"
    done < "$T/briefs"
}

# unread_now: what the listing says now of the answers in $T/named.jsonl. It
# never fails the report: a read that fails or runs late is what it says, and
# the first line of its error goes to stderr.
unread_now() {
    local ask=$1 why="" rc says said
    # An answer counts as read only when the listing shows it: `unseen` names it
    # `<session>:<id>`, `answered` as an object. A listing that neither has the
    # whole list nor names what is missing from it shows nothing. A question
    # raised by the run this one took over, or by one of its workers, isn't
    # followed to this run, so an answer given in another session may not be
    # listed (shirabe#3762).
    says='
        def id: if type == "object" then "\(.session):\(.id)" else . end;
        "An answer given in another session to a question of the earlier run, or of one of its workers, may be missing from this listing." as $elsewhere |
        [(.unseen, .answered, .partly_read.unseen, .partly_read.answered) // [] | .[] | .answer | id] as $shown
        | [(.unplaced // [])[] | select(.missing_from | index("unseen"))] as $unplaced
        | if (.unseen | type) != "array" and $unplaced == [] then error("no list") else . end
        | [$unplaced[] | "- `\(.identity)`: \(if .answer then "answer `\(.answer)`" else "its answer" end) still can'"'"'t be read (\(.code))"] as $still
        | [$named | unique[] | . as $n | select(($shown | index($n.answer) | not)
                and ([$unplaced[] | select(.answer == $n.answer or .identity == $n.identity)] == []))
             | "- `\(.identity)`: answer `\(.answer)` isn'"'"'t in the listing now. It may have been marked seen since, or it may belong elsewhere; `koto decisions history \(.identity)` shows it"] as $absent
        | (.listing == "complete") as $complete
        | if $still + $absent != [] then "Not all of them show in the listing now. For one that can'"'"'t be read, run \($ask) again later:\n\n"
            + ($still + $absent
                + (if $absent != [] then ["- " + ($elsewhere | rtrimstr("."))] else [] end)
                + (if $absent != [] and ($complete | not) then ["- The listing came back partial, so it may lack others"] else [] end) | join("\n"))
          elif $named == [] then "The brief couldn'"'"'t name them. The owner'"'"'s answers can be read now: \(if $complete then "the listing is complete" else "their list is whole" end). \($elsewhere)"
          else "All of them can be read now: the listing \(if $complete then "is complete and " else "" end)shows every answer the brief names. Run \($ask) to see them. \($elsewhere)" end'
    rd_idle "$T"
    RD_OUT="$T/pending.json" rd_deadline "$UNREAD_SECS" "${SHIRABE_BIN:-shirabe}" question pending --in "$SESSION" < /dev/null 2> "$T/pending.err"
    rc=$?
    if [ "$rc" = 124 ]; then
        why="the listing took longer than $UNREAD_SECS seconds"
    # -e: jq exits 0 on an empty file without it.
    elif ! jq -er --arg ask "$ask" --slurpfile named "$T/named.jsonl" "$says" "$T/pending.json" 2>/dev/null; then
        why="the listing failed or came back without the owner's answers"
    fi
    [ -n "$why" ] || return 0
    if [ -s "$T/pending.err" ]; then
        # For lib_scrub, which no other mode needs.
        # shellcheck source=../../../scripts/lib/claim-state.sh
        . "$HERE/../../../scripts/lib/claim-state.sh"
        said=$(head -n 1 "$T/pending.err" | lib_scrub)
        echo "reconcile-report-get: shirabe question pending: $said" >&2
    fi
    echo "They couldn't be read this time either: $why. Run $ask before relying on this report."
}

# unread_part: what --md prints after the report about those answers. The
# report ends with an empty line.
unread_part() {
    local ask="\`shirabe question pending --in $SESSION\`"
    [ "$GONE" = 0 ] || printf '%s\n' "$WHICH brief recorded for this run isn't at its recorded place any more, so this report can't say whether it named owner answers that couldn't be read."
    [ "$HAS$BAD" != 00 ] || return 0
    [ "$GONE" = 0 ] || echo
    printf '%s\n\n' "$UNREAD_LINE"
    [ "$HAS" = 0 ] || unread_now "$ask"
    case "$HAS$BAD" in
        01) echo "$WHICH brief recorded for this run can't be read, so it isn't known whether it names any. Run $ask before relying on this report." ;;
        11) printf '\n%s\n' "Not every brief recorded for this run can be read whole, so there may be answers this part doesn't name. Run $ask before relying on this report." ;;
    esac
}

case "$MODE" in
    check) exit 0 ;;
    md|relay)
        # The record line, read live: the role the gap fix wrote after the seal
        # is the one it names. coordinate-report.sh's stderr says why it
        # printed none.
        RL=$("$BASH" "$HERE/coordinate-report.sh" --session "$SESSION" --record-line)
        case $? in
            0) ;;
            4) echo "reconcile-report-get: no record line without the run's role; close the handover gap no-role, then print the report" >&2; exit 4 ;;
            *) fail 2 "the record line can't be read" ;;
        esac
        unread_brief
        if [ "$MODE" = md ]; then
            "$BASH" "$HERE/reconcile-report.sh" md --record-line "$RL" < "$T/report.json" || fail 2 "the report could not be rendered"
            unread_part
            exit 0
        fi
        "$BASH" "$HERE/reconcile-report.sh" md --record-line "$RL" < "$T/report.json" > "$T/sealed.md" || fail 2 "the report could not be rendered"
        # The lines that carry the report's form: the heading, the record and
        # Scope lines (the third and fifth), every section heading and every
        # table line. Each must appear in the relay as printed, in order;
        # trailing spaces and carriage returns are ignored on both sides.
        MISSING=$(awk 'NR == FNR {
                sub(/[ \r]+$/, "")
                if (FNR == 1 || FNR == 3 || FNR == 5 || /^## / || /^\|/) want[++n] = $0
                next }
            { sub(/[ \r]+$/, ""); if (i < n && $0 == want[i + 1]) i++ }
            END { if (i < n) print want[i + 1] }' "$T/sealed.md" "$RELAY") || fail 2 "the relay couldn't be compared"
        [ -z "$MISSING" ] || {
            printf 'reconcile-report-get: the relay drops or rewrites a line of the report, or moves it out of order; paste the report as --md prints it, then your own lines after it. First missing: %s\n' "$MISSING" >&2
            exit 1
        }
        # Only the part's first line is looked for, with no second read: the
        # answers it names can change between two listings.
        [ "$HAS$BAD" = 00 ] || tr -d '\r' < "$RELAY" | sed 's/ *$//' | grep -xF -- "$UNREAD_LINE" > /dev/null || {
            printf 'reconcile-report-get: the relay leaves out the part about owner answers after the report, which starts with the line: %s. Run --md again and copy that part, from that line to its end, after the report\n' "$UNREAD_LINE" >&2
            exit 1
        }
        exit 0 ;;
    json)
        DIRECTED=$("$BASH" "$RD_COORD_LOG" directed-since --session "$SESSION" --from 0)
        case $? in 0|1) ;; *) fail 2 "the session log can't be read" ;; esac
        jq -c --arg d "$DIRECTED" '{report: ., directed_transitions: ($d | split("\n") | map(select(length > 0)))}' "$T/report.json" \
            || fail 2 "the report could not be read"
        ;;
esac
