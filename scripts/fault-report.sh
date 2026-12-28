#!/usr/bin/env bash
# fault-report.sh -- leave a line about a fault in shirabe while working, and
# find, read, edit or delete it later. The one entry for sessions and people;
# docs/guides/fault-reports.md explains it.
#
# The text stays in a private folder on this machine and is sent nowhere. It
# comes from standard input, never as an argument, and no koto store gets it.
# `check` alone reads a file, and it keeps nothing.
#
# Usage: fault-report.sh <verb> [arguments]
#
#   note [--private] --run <run> --task <never|ask|always|none>
#                      keep one line from standard input; prints its id. In
#                      a terminal of your own --run can be left out
#   lines --run <run>  print the lines noted for a run
#   drop <id>          remove a line that is dealt with
#   list | show <id> | edit <id> | delete <id>
#                      look after what is kept. In a session add --as person,
#                      or --as delegate --session <name>
#   not-private <id>   put an unsure private finding among the ordinary ones,
#                      in a terminal of your own
#   check <file>       look for private details in a text before you file it by
#                      hand. Prints the rule and the line of each finding,
#                      for a name also which word it is, never the words
#   help               what the program itself says
#
# The rules are in the `shirabe` program (`shirabe fault-report`). This script
# adds the folder of the plugin it lies in, which is the one the run uses, and
# asks the program once whether it is new enough.
#
# Exit codes:
#   0  done
#   1  refused by a rule
#   2  usage
#   3  another command holds the folder; try again
#   5  a fault in reporting itself, or no program that is new enough. One line
#      on stderr says so. No step of a run depends on this script: carry on.
#
# bash 3.2 floor.

set -u

# The contract this script was written for (CONTRACT in
# crates/shirabe/src/fault_report_cli.rs).
NEEDS=2

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd -P) || exit 5
PLUGIN=$(dirname "$HERE")
if [ ! -f "$PLUGIN/.claude-plugin/plugin.json" ]; then
    echo "fault-report.sh: this isn't in the plugin's folder; call it there, not through a link; nothing was done, carry on" >&2
    exit 5
fi

has=$(shirabe fault-report contract </dev/null 2>/dev/null) || has=
case "$has" in
    '' | *[!0-9]*) has=0 ;;
esac
if [ "$has" -lt "$NEEDS" ]; then
    version=$(sed -n 's/^ *"version": *"\([0-9A-Za-z.+-]*\)".*/\1/p' "$PLUGIN/.claude-plugin/plugin.json" 2>/dev/null | head -n 1)
    printf 'fault-report.sh: this needs the shirabe program of version %s or newer, and the one here is missing or older; nothing was done, carry on\n' \
        "${version:-that comes with this plugin}" >&2
    exit 5
fi

exec shirabe fault-report --plugin "$PLUGIN" "$@"
