#!/usr/bin/env bash
# coordinate-report.sh -- /coordinate's closing lines, from the terminal
# result, so the coordinator never composes them.
#
# Reads `koto status <session>` JSON (or a terminal `koto next` response) on
# stdin or from FILE, takes the result payload, and prints each value only when
# it matches its closed pattern; anything else is dropped. With --session it
# also prints the session's event count, so a growing log is visible.
#
# Usage: koto status <session> | coordinate-report.sh [--session S] [FILE]
#        coordinate-report.sh --session S --record-line
# Prints:
#   outcome=<closed|handed-over|handed_over|stopped|not-active|held>
#                              handed-over is a close handed to the person
#                              (done_handed_over); handed_over a run that
#                              handed over to the successor it dispatched
#                              (done_succeeded, shirabe#2681)
#   scope=<roadmap|discipline>
#   host=<owner/repo>
#   record=<the record's session name, coordinate-<slug>-<stamp>, or, from a
#          run that kept its record on GitHub, the record's issue or pull
#          request URL https://github.com/<owner>/<repo>/(issues|pull)/<n>>
#   successor=<topic>          the successor a handed_over run dispatched, by
#                              its topic only: the result's successor_id is
#                              never printed
#   events=<n>                 (with --session)
#   source_workspace=<path>, source_session=<session>, template_hash=<64 hex>
#                              (with --session, for a run imported from another
#                              host: record/host's import facts)
#   finding_settled=#<n> <closed-local|dismissed> by=manager class=<class>
#       reason=<text>          (with --session) one line per finding in host's
#                              issues that this session closed or dismissed on
#                              its own judgment, as misbehavior.sh read --open
#                              --closed-by prints it
#   findings_open=<n|unknown>  (with --session, always the last line) the
#                              misbehavior findings open in host's issues,
#                              misbehavior.sh read --open's open, traced and
#                              fix-named lines; unknown, with the reason on
#                              stderr, when the result names no host or the
#                              read fails
#
# --record-line prints the record line and nothing else: the one line every
# report starts with, naming the record's session, its host repository, this
# coordinator's address when the Run `coordinator` row differs from the
# session name, and the run's role (docs/designs/DESIGN-coordinator-named-roles.md,
# Decision 3). It reads no stdin. The values are read live from the record at
# each call, the Run rows through state-read.sh --run and the host through
# coord-log.sh run-facts, and reconcile-report.sh's line mode, which holds the
# line's template, prints it. reconcile-report-get.sh --md prints the same
# line as the first report's third line.
#
# Exit codes: 0 printed; 4 (--record-line) the record holds no Run `role` row,
# its stderr naming the handover gap no-role and its fix; 64 usage; 65 the
# input carries no result, or (--record-line) the record can't be read.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= INPUT=- LINE=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || exit 64; SESSION=$2; shift 2 ;;
        --record-line) LINE=1; shift ;;
        --*) echo "coordinate-report: unknown option $1" >&2; exit 64 ;;
        *) INPUT=$1; shift ;;
    esac
done

if [ -n "$LINE" ]; then
    [ -n "$SESSION" ] && [ "$INPUT" = - ] || { echo "coordinate-report: --record-line takes --session S and nothing else" >&2; exit 64; }
    [[ $SESSION =~ ^[A-Za-z][A-Za-z0-9._-]*$ ]] || { echo "coordinate-report: $SESSION is not a session name" >&2; exit 64; }
    FACTS=$(bash "$HERE/coord-log.sh" run-facts --session "$SESSION") \
        || { echo "coordinate-report: the record of $SESSION can't be read: its run holds no found record, or its log can't be read" >&2; exit 65; }
    RUN=$(bash "$HERE/state-read.sh" --session "$SESSION" --run) \
        || { echo "coordinate-report: the Run section of $SESSION's record can't be read" >&2; exit 65; }
    VALUES=$(jq -nc --arg s "$SESSION" --argjson f "$FACTS" --argjson r "$RUN" '
        {session: $s, host: $f.repo,
         address: ([$r[] | select(.key == "coordinator") | .value] | last),
         role: ([$r[] | select(.key == "role") | .value] | last)}') \
        || { echo "coordinate-report: the record of $SESSION can't be read as a run's facts and Run rows" >&2; exit 65; }
    if [ "$(printf '%s' "$VALUES" | jq -r '.role // empty')" = "" ]; then
        echo "coordinate-report: $SESSION's record holds no Run role row, so no record line is printed; it is the handover gap no-role, fix: state-stored-set.sh --run role <manager|director> --by <who named it>" >&2
        exit 4
    fi
    printf '%s' "$VALUES" | bash "$HERE/reconcile-report.sh" line || exit 65
    exit 0
fi
if [ "$INPUT" = - ]; then DOC=$(cat); else DOC=$(cat "$INPUT") || exit 64; fi

PAYLOAD=$(printf '%s' "$DOC" | jq -c '.result.payload // .result // empty')
[ -n "$PAYLOAD" ] && [ "$PAYLOAD" != null ] || { echo "coordinate-report: no terminal result in the input" >&2; exit 65; }

emit() { # emit <key> <pattern>
    local v
    v=$(printf '%s' "$PAYLOAD" | jq -r --arg k "$1" '.[$k] // empty | tostring')
    case "$v" in *'
'*) return 0 ;; esac
    grep -Eq "$2" <<<"$v" && printf '%s=%s\n' "$1" "$v"
    return 0
}
emit outcome '^(closed|handed-over|handed_over|stopped|not-active|held)$'
emit scope '^(roadmap|discipline)$'
emit host '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
emit record '^(coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z|https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(issues|pull)/[0-9]+)$'
emit successor '^[a-z0-9][a-z0-9-]*$'
HOST=$(printf '%s' "$PAYLOAD" | jq -r '.host // empty | tostring')
if [ -n "$SESSION" ]; then
    N=$(bash "$HERE/coord-log.sh" count --session "$SESSION" 2>/dev/null) && printf 'events=%s\n' "$N"
    # An imported run names where its state came from (PRD R14), so the next
    # import, or a person reading the close, can find the source.
    # emit reads PAYLOAD, so the host facts take its place from here on.
    PAYLOAD=$(bash "$HERE/state-read.sh" --session "$SESSION" --host 2>/dev/null) || PAYLOAD='{}'
    if [ -n "$(printf '%s' "$PAYLOAD" | jq -r '.source_session // empty' 2>/dev/null)" ]; then
        emit source_workspace '^/[^[:cntrl:]]*$'
        emit source_session '^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$'
        emit template_hash '^[0-9a-f]{64}$'
    fi
    # The findings this session settled on its own judgment, one line each,
    # then the closing line: how many misbehavior findings are open in the host's
    # issues (open, traced or fix-named), however the run ended; a finding
    # waiting on its fix counts here and holds nothing. A read that fails
    # prints unknown, never 0.
    if ! [[ $HOST =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
        echo "coordinate-report: the result names no host repository, so its misbehavior findings can't be counted" >&2
        echo "findings_open=unknown"
    elif ! ERRF=$(mktemp "${TMPDIR:-/tmp}/coordinate-report.XXXXXX"); then
        echo "coordinate-report: no temporary file for the misbehavior findings read" >&2
        echo "findings_open=unknown"
    elif OPEN=$(bash "$HERE/../../../scripts/misbehavior.sh" read --open --repo "$HOST" --closed-by "$SESSION" </dev/null 2>"$ERRF"); then
        rm -f "$ERRF"
        printf '%s\n' "$OPEN" | grep -E '^#[1-9][0-9]* (closed-local|dismissed) by=manager ' | sed 's/^/finding_settled=/'
        printf 'findings_open=%s\n' "$(printf '%s\n' "$OPEN" | grep -cE '^#[1-9][0-9]* (open|traced|fix-named)$')"
    else
        echo "coordinate-report: the misbehavior findings of $HOST can't be read: $(head -c 300 "$ERRF" | tr '\n' ' ')" >&2
        rm -f "$ERRF"
        echo "findings_open=unknown"
    fi
fi
exit 0
