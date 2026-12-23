#!/usr/bin/env bash
# strategy-rejection-handoff.sh -- the script case for the rejection /strategy
# hands to /charter: the subject of the discard commit.
#
# Usage: scripts/cases/strategy-rejection-handoff.sh
#
# When a draft is rejected, /strategy commits its removal with a fixed
# subject, and /charter's finalization states the subject it expects that
# commit to have. /charter's example lookup takes the SHA by path, not by
# subject, so a mismatch means the two texts disagree, not that /charter fails
# to find the commit. The case compares the subject each side states:
#
#   written  the message block under "### If Reject" in /strategy's Phase 5
#   stated   the "Commits" item under "### End-to-End Flow" in /charter's
#            finalization phase
#
# Each is read by its place in the file, not by its wording, so a reworded
# subject is compared rather than missed. A side with no subject there, or
# more than one, fails the case.
#
# Exit codes: 0 the subjects match, 1 they don't or one can't be read, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: strategy-rejection-handoff.sh"; exit 2; }
cd "$(dirname "$0")/../.." || exit 1

WRITER=skills/strategy/references/phases/phase-5-finalize.md
READER=skills/charter/references/phases/phase-finalization.md

# The lines of the section's fenced blocks that carry no language.
written=$(awk '
    /^#/ && !fence { on = ($0 == "### If Reject"); next }
    !on { next }
    /^ *```/ { fence = !fence; plain = (fence && $0 ~ /^ *``` *$/); next }
    plain && NF { sub(/^ +/, ""); print }
' "$WRITER")

# The subject in the section's "Commits" item.
stated=$(awk '
    /^#/ { on = ($0 == "### End-to-End Flow"); next }
    on { print }
' "$READER" | sed -n 's|^ *- Commits `\([^`]*\)`.*|\1|p')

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
one "/strategy writes" "$WRITER" "$written"
one "/charter states for /strategy" "$READER" "$stated"
[ "$rc" -eq 0 ] || exit 1

if [ "$written" != "$stated" ]; then
    echo "FAIL: /charter states a different discard commit subject from the one /strategy writes"
    echo "  /strategy writes: $written   ($WRITER)"
    echo "  /charter states:  $stated   ($READER)"
    exit 1
fi
echo "ok: /strategy writes and /charter states '$written'"
