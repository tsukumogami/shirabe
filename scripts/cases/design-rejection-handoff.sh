#!/usr/bin/env bash
# design-rejection-handoff.sh -- the script case for the rejection /design hands
# to /scope: the subject of the discard commit.
#
# Usage: scripts/cases/design-rejection-handoff.sh
#
# When a draft is rejected, /design commits its removal with a fixed subject,
# and /scope finds that commit in git log by the subject. The case reads the
# subject each side states and compares them:
#
#   written  under "**If reject:**" in /design's Phase 6, the first line of
#            the here-document that fills RATIONALE_FILE, the file the discard
#            commit takes its message from
#   read     the /design item under "## Phase-N Reject Handling" in /scope's
#            Phase 2
#
# Each is read by its place in the file, not by its wording, so a reworded
# subject is compared rather than missed. A side with no subject there, or
# more than one, fails the case, and every failure names the hand-off.
#
# It compares text and runs no command, so it doesn't source
# scripts/lib/handoff-case.sh, which fails a case when koto is missing.
#
# Exit codes: 0 the subjects match, 1 they don't or one can't be read, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: design-rejection-handoff.sh"; exit 2; }
cd "$(dirname "$0")/../.." || exit 1
FAIL="FAIL hand-off /design -> /scope"

WRITER=skills/design/references/phases/phase-6-final-review.md
READER=skills/scope/references/phases/phase-2-chain-orchestration.md

# The line after each here-document opening on RATIONALE_FILE in the branch.
written=$(awk '
    /^#/ { on = 0 }
    $0 == "**If reject:**" { on = 1; next }
    !on { next }
    first { sub(/^ +/, ""); print; first = 0; next }
    /> *"\$RATIONALE_FILE" *<</ { first = 1 }
' "$WRITER")

# Each list item of the section on one line, then the subject in /design's.
read_by=$(awk '
    function flush() { if (item != "") print item; item = "" }
    /^## / { flush(); on = ($0 == "## Phase-N Reject Handling"); next }
    !on { next }
    /^- / { flush(); item = $0; next }
    /^  +[^ ]/ && item != "" { sub(/^ +/, " "); item = item $0; next }
    { flush() }
    END { flush() }
' "$READER" | sed -n 's|^- `\([^`]*\)` for `/design`.*|\1|p')

rc=0
# one <what> <file> <text>: the text is exactly one non-empty line.
one() {
    if [ -z "$3" ]; then
        echo "$FAIL: found no subject $1 in $2"
        rc=1
    elif [ "$(printf '%s\n' "$3" | wc -l)" -ne 1 ]; then
        echo "$FAIL: found more than one subject $1 in $2:"
        printf '%s\n' "$3" | sed 's/^/  /'
        rc=1
    fi
}
one "/design writes" "$WRITER" "$written"
one "/scope reads for /design" "$READER" "$read_by"
[ "$rc" -eq 0 ] || exit 1

if [ "$written" != "$read_by" ]; then
    echo "$FAIL: /scope would miss a rejection by /design: the discard commit's subject differs"
    echo "  /design writes: $written   ($WRITER)"
    echo "  /scope reads:   $read_by   ($READER)"
    exit 1
fi
echo "ok: /design writes and /scope reads '$written'"
