#!/usr/bin/env bash
#
# check-bash32-quotes.sh - refuse a brace list in a string inside "$(...)",
# which bash 3.2 splits
#
# macOS's /bin/bash is 3.2. Before it runs a command it looks for brace lists
# ({a,b}) in each word, and its scan knows quotes but not that a "$(" inside a
# double-quoted string starts afresh. So in
#     show "$(pick "{\"a\":1,\"b\":2}")"
# the quote before the { reads as the end of the outer string, the braces read
# as unquoted, and the word is expanded at the comma: pick runs once per piece,
# with `"a":1` and then `"b":2`, and never sees the object. Later bashes pass
# the object whole. Nothing is printed, so a test either fails only on macOS
# (shirabe#2981) or passes there without testing anything (shirabe#3048).
#
# An apostrophe in an earlier argument does the same to a single-quoted object
# after it (shirabe#2940).
#
# The brace list is what breaks. An escaped quote in the same place, with no
# comma or range between braces, is read correctly (shirabe#2268 suspected it).
#
# The fix is to build the string in a variable first:
#     facts="{\"a\":1,\"b\":2}"
#     show "$(pick "$facts")"
#
# Not looked for, so still found only by a run on bash 3.2: its other faults
# inside "$(...)" (an odd quote in a heredoc or a comment, a case pattern
# without its opening parenthesis), which are syntax errors there, and what
# macOS lacks (mapfile, ${v,,}, declare -A, sed -i without a suffix).
#
# Usage:
#   scripts/check-bash32-quotes.sh --added [<base> [<head>]]
#       the lines <head> (HEAD) adds to tracked shell scripts since its merge
#       base with <base> (origin/main). What CI runs.
#   scripts/check-bash32-quotes.sh PATH...
#       every line of these files
#
# Each site is printed as path:line: text. Exit 0 when there is none, 1 when
# there is one or more, 2 on a usage error or when git or a file can't be read.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  echo "usage: check-bash32-quotes.sh --added [<base> [<head>]] | PATH..." >&2
  exit 2
}

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  --added)
    [ "$#" -le 3 ] || usage
    set -- --added "${2:-origin/main}" "${3:-HEAD}"
    ;;
  ''|-*) usage ;;
esac
command -v python3 >/dev/null 2>&1 || { echo "check-bash32-quotes: python3 is required" >&2; exit 2; }

PYTHONDONTWRITEBYTECODE=1 python3 "$SCRIPT_DIR/check-bash32-quotes.py" "$@"
case $? in
  0) exit 0 ;;
  10)
    echo "check-bash32-quotes: bash 3.2 (macOS) splits the brace list at each line above and runs its command once per piece; build the string in a variable first and pass that (see this script's header)" >&2
    exit 1 ;;
  *) exit 2 ;;
esac
