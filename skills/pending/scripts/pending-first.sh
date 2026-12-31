#!/usr/bin/env bash
# pending-first.sh -- what /pending's load line prints: the quick read, or one
# plain sentence saying that the full listing has to do.
#
# Usage: pending-first.sh
#
# It takes no argument, so nothing a person typed after /pending reaches a
# shell line. It always exits 0, since a load line that fails takes the whole
# skill with it.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -u

out=$(shirabe question first 2>&1)
case $? in
    0) printf '%s\n' "$out" ;;
    # The argument parser's exit for a subcommand it doesn't know: `first`
    # itself always exits 0.
    2) echo "This shirabe has no quick read, so the full listing runs now and can take half a minute; updating shirabe fixes that." ;;
    *) echo "The quick read didn't run, so the full listing runs now and can take half a minute." ;;
esac
exit 0
