# tool-words-testlib.sh -- the word list a work repository's fixed text never
# carries, for the suites that capture what a writer put on GitHub. Sourced
# by a test, never run.
#
#   tool_words <file>
#       Prints each word of the list found in <file>, whole-word and
#       case-insensitive, once, sorted, plus `this run` when that phrase is
#       there. Prints nothing when the file is clean. The list: shirabe, koto,
#       niwa, fleet, session, agent, coordinator, manager, skill.
#
# Text a repository opted into (`## PR Workflow Content: include`) is that
# repository's choice, so a suite scans only what a writer puts in a
# repository that hasn't opted in.
#
# Requires: bash 3.2+, grep -E.

TOOL_WORDS_RE='shirabe|koto|niwa|fleet|session|agent|coordinator|manager|skill'

tool_words() {
    {
        grep -oiE "(^|[^A-Za-z0-9_])($TOOL_WORDS_RE)([^A-Za-z0-9_]|\$)" "$1" 2>/dev/null \
            | grep -oiE "$TOOL_WORDS_RE" | tr '[:upper:]' '[:lower:]'
        grep -qiE '(^|[^A-Za-z0-9_])this[[:space:]]+run([^A-Za-z0-9_]|$)' "$1" 2>/dev/null && echo 'this run'
    } | LC_ALL=C sort -u
}
