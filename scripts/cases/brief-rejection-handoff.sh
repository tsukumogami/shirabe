#!/usr/bin/env bash
# brief-rejection-handoff.sh -- the script case for the rejection /brief hands
# to /scope: the subject of the discard commit.
#
# Usage: scripts/cases/brief-rejection-handoff.sh
#
# When a draft is rejected, /brief commits its removal with a fixed subject,
# and /scope finds that commit in git log by the subject. The case reads the
# subject each side states and compares them:
#
#   written  the message block under "### If Reject" in /brief's Phase 5
#   read     the /brief item under "## Phase-N Reject Handling" in /scope's
#            Phase 2
#
# Each is read by its place in the file, not by its wording, so a reworded
# subject is compared rather than missed. A side with no subject there, or
# more than one, fails the case.
#
# Exit codes: 0 the subjects match, 1 they don't or one can't be read, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: brief-rejection-handoff.sh"; exit 2; }
cd "$(dirname "$0")/../.." || exit 1

WRITER=skills/brief/references/phases/phase-5-finalize.md
READER=skills/scope/references/phases/phase-2-chain-orchestration.md

# The lines of the section's fenced blocks that carry no language.
written=$(awk '
    /^#/ && !fence { on = ($0 == "### If Reject"); next }
    !on { next }
    /^ *```/ { fence = !fence; plain = (fence && $0 ~ /^ *``` *$/); next }
    plain && NF { sub(/^ +/, ""); print }
' "$WRITER")

# Each list item of the section on one line, then the subject in /brief's.
read_by=$(awk '
    function flush() { if (item != "") print item; item = "" }
    /^## / { flush(); on = ($0 == "## Phase-N Reject Handling"); next }
    !on { next }
    /^- / { flush(); item = $0; next }
    /^  +[^ ]/ && item != "" { sub(/^ +/, " "); item = item $0; next }
    { flush() }
    END { flush() }
' "$READER" | sed -n 's|^- `\([^`]*\)` for `/brief`.*|\1|p')

rc=0
# one <what> <file> <text>: the text is exactly one non-empty line.
one() {
    if [ -z "$3" ]; then
        echo "FAIL: found no subject $1 in $2"
        rc=1
    elif [ "$(printf '%s\n' "$3" | wc -l)" -ne 1 ]; then
        echo "FAIL: found more than one subject $1 in $2:"
        printf '%s\n' "$3"
        rc=1
    fi
}
one "/brief writes" "$WRITER" "$written"
one "/scope reads for /brief" "$READER" "$read_by"
[ "$rc" -eq 0 ] || exit 1

if [ "$written" != "$read_by" ]; then
    echo "FAIL: /scope would miss a rejection by /brief: the discard commit's subject differs"
    echo "  /brief writes: $written   ($WRITER)"
    echo "  /scope reads:  $read_by   ($READER)"
    exit 1
fi
echo "ok: /brief writes and /scope reads '$written'"
