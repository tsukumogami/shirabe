#!/usr/bin/env bash
# check-install-source_test.sh -- no shipped script, skill or guide gives a
# koto or shirabe install command without its source (#1471). The command is
# `tsuku install tsukumogami/<tool>`. Suites are left out: their fixtures may
# hold the other form. So are older designs and PRDs, which are records.
#
# Usage: bash scripts/check-install-source_test.sh
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

REPO=$(cd "$(dirname "$0")/.." && pwd)
FAIL=0

# unsourced: the lines on stdin that install koto or shirabe by name alone.
unsourced() { grep -E 'tsuku install +(-[^ ]+ +)*(koto|shirabe)([^A-Za-z0-9_/-]|$)'; }

INSTALLS=$(cd "$REPO" && grep -rn --exclude='*_test.sh' 'tsuku install' \
    scripts skills references hooks koto-templates crates/shirabe/src docs/guides README.md install.sh)
SCAN=$?  # 1, nothing found, fails too: the folders above hold such commands
FOUND=$(printf '%s\n' "$INSTALLS" | unsourced)
if [ "$SCAN" -ne 0 ]; then
    echo "FAIL the search for install commands exited $SCAN"
    FAIL=1
elif [ -z "$FOUND" ]; then
    echo "ok   every koto and shirabe install names its source"
else
    printf 'FAIL write tsukumogami/koto or tsukumogami/shirabe in:\n%s\n' "$FOUND"
    FAIL=1
fi

for BAD in 'tsuku install koto' '(tsuku install koto@latest)' 'tsuku install -y shirabe && x'; do
    if printf '%s\n' "$BAD" | unsourced >/dev/null; then echo "ok   found: $BAD"; else echo "FAIL not found: $BAD"; FAIL=1; fi
done
for GOOD in 'tsuku install tsukumogami/koto' 'tsuku install -y tsukumogami/shirabe' 'tsuku install gh@latest'; do
    if printf '%s\n' "$GOOD" | unsourced >/dev/null; then echo "FAIL flagged: $GOOD"; FAIL=1; else echo "ok   accepted: $GOOD"; fi
done
exit "$FAIL"
