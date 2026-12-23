#!/usr/bin/env bash
# local-ci-guide_test.sh -- does docs/guides/local-ci.md document the options
# and exit codes scripts/local-ci.sh has, all of them and no others?
#
# The guide is written by hand and the runner's `--help` is the reference, so
# the two can drift: an option added to the runner and not to the guide, or a
# code the guide promises that the runner never returns. This suite reads both
# and compares, in both directions:
#
#   - the exit codes of the `Exit codes:` section of `--help` with the rows of
#     the guide's `## Exit codes` table;
#   - every `--option` the `Usage:` and `Options:` sections of `--help` name
#     with every `--option` written in the guide outside its section on
#     scripts/verified-once.sh, whose options are that script's, and each is
#     in a section heading of the guide;
#   - the warning that the runner is not a sandbox comes before the guide's
#     first code block.
#
# It also holds the guide and the schema reference
# (skills/work-on/references/verification-map.md) to saying what a run record
# is evidence of and what it is not.
#
# Usage: local-ci-guide_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a file is missing.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
RUNNER="$SCRIPT_DIR/local-ci.sh"
GUIDE="$SCRIPT_DIR/../docs/guides/local-ci.md"

[ -x "$RUNNER" ] || { echo "local-ci-guide_test: $RUNNER is missing or not executable" >&2; exit 2; }
[ -f "$GUIDE" ] || { echo "local-ci-guide_test: $GUIDE is missing" >&2; exit 2; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

HELP=$("$RUNNER" --help) || { echo "local-ci-guide_test: $RUNNER --help failed" >&2; exit 2; }

# help_section <heading>: the lines of one section of the help, from the line
# after `<heading>:` to the next line that starts in the first column.
help_section() {
    awk -v h="$1:" '
        $0 == h { on = 1; next }
        on && /^[^ ]/ { exit }
        on { print }
    ' <<<"$HELP"
}

# same <what> <from the runner> <from the guide>: two sorted lists, one item
# per line, are equal; a difference is named item by item.
same() {
    local what=$1 runner=$2 guide=$3 item missing="" extra=""
    while IFS= read -r item; do
        [ -n "$item" ] || continue
        case "
$guide
" in *"
$item
"*) ;; *) missing="$missing $item" ;; esac
    done <<<"$runner"
    while IFS= read -r item; do
        [ -n "$item" ] || continue
        case "
$runner
" in *"
$item
"*) ;; *) extra="$extra $item" ;; esac
    done <<<"$guide"
    if [ -z "$missing" ]; then pass "the guide has every $what the runner has"
    else fail "the guide lacks these ${what}s of the runner:$missing"; fi
    if [ -z "$extra" ]; then pass "the guide has no $what the runner lacks"
    else fail "the guide names these ${what}s, which the runner lacks:$extra"; fi
}

echo "--- exit codes"
RUNNER_CODES=$(help_section "Exit codes" | awk '$1 ~ /^[0-9]+$/ && $2 == "-" { print $1 }' | sort -n)
GUIDE_CODES=$(awk '
    /^## / { on = ($0 == "## Exit codes") ; next }
    on && /^\| *[0-9]+ *\|/ { gsub(/[| ]/, "", $2); print $2 }
' FS='|' "$GUIDE" | sort -n)
if [ -n "$RUNNER_CODES" ]; then pass "the runner's help lists exit codes"
else fail "no exit code was read from the runner's help"; fi
if [ -n "$GUIDE_CODES" ]; then pass "the guide's table lists exit codes"
else fail "no exit code was read from the guide's Exit codes table"; fi
same "exit code" "$RUNNER_CODES" "$GUIDE_CODES"

echo "--- options"
# An option is two dashes and a lowercase word, with more words after single
# dashes. `--` alone and a table rule (`---`) are not options.
options() { grep -oE '(^|[^-A-Za-z0-9])--[a-z][a-z0-9]*(-[a-z0-9]+)*' | grep -oE -- '--[a-z][a-z0-9-]*' | sort -u; }
RUNNER_OPTS=$( { help_section "Usage"; help_section "Options"; } | options)
# The guide also documents scripts/verified-once.sh, in a section of its own,
# and the options written there are that script's. Every other section is
# about the runner, so only that one section is left out, by its exact
# heading: a renamed heading puts its options back in the comparison, where
# they fail it.
OTHER_SCRIPT_SECTION='## Seeing a change verified once'
OTHER_TEXT=$(awk -v h="$OTHER_SCRIPT_SECTION" '/^## / { on = ($0 == h) } on' "$GUIDE")
if grep -q 'scripts/verified-once\.sh' <<<"$OTHER_TEXT"; then
    pass "the section left out of the comparison documents scripts/verified-once.sh"
else
    fail "the guide has no \"$OTHER_SCRIPT_SECTION\" section about scripts/verified-once.sh to leave out"
fi
GUIDE_OPTS=$(awk -v h="$OTHER_SCRIPT_SECTION" '/^## / { off = ($0 == h) } !off' "$GUIDE" | options)
if [ -n "$RUNNER_OPTS" ]; then pass "the runner's help lists options"
else fail "no option was read from the runner's help"; fi
same "option" "$RUNNER_OPTS" "$GUIDE_OPTS"

echo "--- each option is in a section heading"
while IFS= read -r opt; do
    [ -n "$opt" ] || continue
    if grep -E '^### ' "$GUIDE" | grep -qE -- "$opt([^a-z0-9-]|\$)"; then pass "$opt is in a section heading"
    else fail "$opt is in no section heading of the guide"; fi
done <<<"$RUNNER_OPTS"

echo "--- the warning comes first"
WARN_LINE=$(grep -n 'not a sandbox' "$GUIDE" | head -n 1 | cut -d: -f1)
CODE_LINE=$(grep -n '^```' "$GUIDE" | head -n 1 | cut -d: -f1)
if [ -z "$WARN_LINE" ]; then fail "the guide never says the runner is not a sandbox"
elif [ -z "$CODE_LINE" ]; then fail "the guide has no command example"
elif [ "$WARN_LINE" -lt "$CODE_LINE" ]; then pass "the warning (line $WARN_LINE) is before the first example (line $CODE_LINE)"
else fail "the first example (line $CODE_LINE) is before the warning (line $WARN_LINE)"; fi

echo "--- what a run record is evidence of"
# A later gate reads a record, so both documents say what one is and is not:
# what an honest run did, nothing against a hostile author since the same
# user can write the record and the repository the trees come from, and that
# a gate relies on who made the signoff and wrote the pull request.
SCHEMA="$SCRIPT_DIR/../skills/work-on/references/verification-map.md"
# says <file> <its name> <the statement> <extended regex>: the file's text,
# with its line breaks taken as spaces, holds the statement.
says() {
    if [ -f "$1" ] && tr '\n' ' ' < "$1" | grep -qE -- "$4"; then pass "$2 says $3"
    else fail "$2 does not say $3"; fi
}
for doc in "$GUIDE|the guide" "$SCHEMA|the schema reference"; do
    FILE=${doc%%|*}
    NAME=${doc##*|}
    says "$FILE" "$NAME" "a record is evidence of what an honest run did" \
        'record is evidence of what an honest run +did'
    says "$FILE" "$NAME" "it is not evidence against a hostile author" \
        'not evidence against a +hostile author'
    says "$FILE" "$NAME" "the repository the trees are cloned from and the records' directory are writable by the user the units run as" \
        'cloned +from and the directory +the records are kept in are (both )?writable by the same user +the +units run as'
    says "$FILE" "$NAME" "a later gate relies on the signoff's creator and the pull request's author, not on the record resisting tampering" \
        'record +resisting +tampering\. It relies on .*signoff.s creator and the pull +request.s author'
done

echo "--- units of one hosted job share its tree"
# The runner gives units of one suite list a shared tree, HOME and TMPDIR,
# and its record says which unit's each was given. Both the help and the
# guide say when units share and what the record's field holds.
HELP_FILE=$(mktemp "${TMPDIR:-/tmp}/local-ci-guide.XXXXXX") || exit 2
trap 'rm -f "$HELP_FILE"' EXIT
printf '%s\n' "$HELP" > "$HELP_FILE"
for doc in "$GUIDE|the guide" "$HELP_FILE|the runner's help"; do
    FILE=${doc%%|*}
    NAME=${doc##*|}
    says "$FILE" "$NAME" "units of one suite list whose other fields agree share a tree" \
        '[Uu]nits of the same list +file'
    # shellcheck disable=SC2016 # backquotes of Markdown in a regex
    says "$FILE" "$NAME" "the shared fields include list_setup and max_procs, and not the class" \
        'timeout_secs`? and `?class`?: `?env`?, `?tools`?, `?setup`?, `?list_setup`?, `?container`?, +`?max_procs'
    says "$FILE" "$NAME" "the record's shared_tree_with names the unit the directory was made for" \
        'shared_tree_with'
done

echo
echo "local-ci-guide_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
