#!/usr/bin/env bash
#
# coordination-gate-refs.sh - extract the merge-gate refs from a coordination PR body
#
# Reads a coordination PR body on stdin and prints, one per line, every
# `owner/repo:path#number` ref the merge-last gate should wait on. The
# lifecycle.yml merge-last step and /execute's evaluate-coordination step turn
# each printed line into a `shirabe validate --merge-gate --pr <ref>` argument.
#
# Two forms are read:
#
#   - an older body's index entries, which hold the ref itself:
#     `- <node> | owner/repo:path#number | <state>`;
#   - the plain body's list, as cb_render_plain in lib/coordination-body.sh
#     writes it: the `- owner/repo#number (state)` lines under
#     `## Node pull requests`, below the body's first `---` line. They name no
#     path, so the ref gets `pull/<number>` as its path. The gate shows the
#     path in its messages and doesn't look it up.
#
# The state in the body is never used: the gate reads each PR's own state.
#
# A ref in the older form is taken wherever it stands in the body, so a body
# that mentions one elsewhere makes the gate wait for it too.
#
# Any other line in the plain list means the list can't be trusted to be
# complete. Then nothing is printed and the exit code is 3.
#
# The one ref it drops is the coordination PR itself. In a single-repo effort
# the PR index can list the coordination PR's own number in its own repository;
# gating on that ref would make the coordination PR wait for itself to merge, so
# the gate could never pass. A ref is a self-reference only when BOTH its
# `owner/repo` equals SELF_REPO (compared case-insensitively, as GitHub does)
# AND its number equals SELF_NUMBER. Another PR in the same repository, or the
# same number in a different repository, is kept.
#
# Printing nothing means the index is empty (or held only the self-reference);
# the caller treats that as an empty index and fails closed.
#
# With --is-coordination it only says whether the body is a coordination PR's.
# Any one of these makes it one:
#
#   - the declaration an older body carries;
#   - above the first `---`, outside a code fence, the line /scope opens the
#     pull request with, or the sentence /execute writes when the body has no
#     part above a `---`: `The coordination pull request for <topic>, which
#     merges after every node pull request.` and `Coordination pull request for
#     <topic>. It carries the planning documents for <n> node pull requests and
#     merges after all of them.`;
#   - an entry of the list under `## Node pull requests`, wherever that section
#     stands below the first `---`;
#   - text below the first `---` that starts as the plain body's does: with the
#     line `No node pull request is open yet.`, or with the `## Node pull
#     requests` heading followed by a list, by a line that names a pull
#     request, by another heading, or by nothing.
#
# Without such an entry outside a code fence, a heading of that name anywhere
# else, or one followed by other prose, doesn't make a coordination PR.
#
# Usage:
#   coordination-gate-refs.sh <self-repo> <self-number> < body.md
#   coordination-gate-refs.sh --is-coordination < body.md
#
# Exit codes:
#   0 - refs printed (possibly none); with --is-coordination, it is one
#   1 - with --is-coordination, it is not one
#   2 - usage error
#   3 - the list of node pull requests has a line that can't be read

set -euo pipefail

# read_plain -- the plain body on stdin. Prints `plain` when the body is built
# like one, has a list entry outside a code fence or holds one of the two opening
# sentences, `ref <owner/repo>:pull/<n>#<n>` for each list line, and `bad <line>`
# for each line of the list that is in no known form.
read_plain() {
    LC_ALL=C awk '
        { line = $0; sub(/\r$/, "", line) }
        !below && line ~ /^[ \t]*```/ { fence = !fence; next }
        !below && !fence && line ~ /^The coordination pull request for [a-z0-9][a-z0-9-]*, which merges after every node pull request\.[ \t]*$/ { print "plain" }
        !below && !fence && line ~ /^Coordination pull request for [a-z0-9][a-z0-9-]*\. It carries the planning documents for [0-9]+ node pull requests and merges after all of them\.[ \t]*$/ { print "plain" }
        !below { if (!fence && line ~ /^[ \t]*---[ \t]*$/) below = 1; next }
        line ~ /^[ \t]*$/ { next }
        {
            seen++
            if (seen == 1 && line ~ /^No node pull request is open yet\.[ \t]*$/) print "plain"
            if (seen == 2 && first && line ~ /^[ \t]*[-*+][ \t]|^##? |[A-Za-z0-9._-]\/[A-Za-z0-9._-]+(#|\/pull\/)[0-9]/) print "plain"
        }
        !fence && line ~ /^##? / {
            list = (line ~ /^## Node pull requests[ \t]*$/)
            if (seen == 1) first = list
            next
        }
        list && line ~ /^- [A-Za-z0-9][A-Za-z0-9._-]*\/[A-Za-z0-9._-]+#[1-9][0-9]* \((open|merged|closed|unknown)\)[ \t]*$/ {
            split(line, word, " ")
            number = word[2]; sub(/^.*#/, "", number)
            repo = word[2]; sub(/#.*$/, "", repo)
            if (!fence) print "plain"
            print "ref " repo ":pull/" number "#" number
            next
        }
        list { print "bad " NR }
        line ~ /^[ \t]*```/ { fence = !fence }
        END { if (first && seen == 1) print "plain" }
    '
}

if [ "$#" -eq 1 ] && [ "$1" = --is-coordination ]; then
    BODY="$(cat)"
    case "$BODY" in *'This is a **coordination PR**'*) exit 0 ;; esac
    PLAIN="$(printf '%s\n' "$BODY" | read_plain)" || exit 2
    case $'\n'"$PLAIN"$'\n' in *$'\nplain\n'*) exit 0 ;; esac
    exit 1
fi

if [ "$#" -ne 2 ]; then
    echo "usage: coordination-gate-refs.sh <owner/repo> <pr-number> < body" >&2
    echo "       coordination-gate-refs.sh --is-coordination < body" >&2
    exit 2
fi

SELF_REPO="$1"
SELF_NUMBER="$2"

case "$SELF_NUMBER" in
    ''|*[!0-9]*)
        echo "coordination-gate-refs: pr-number must be a non-negative integer, got '$SELF_NUMBER'" >&2
        exit 2
        ;;
esac

lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

SELF_REPO_LC="$(lower "$SELF_REPO")"
# Force base 10 so a leading zero is not read as octal.
SELF_NUMBER=$((10#$SELF_NUMBER))

BODY="$(cat)"

PLAIN="$(printf '%s\n' "$BODY" | read_plain)"
BAD="$(printf '%s\n' "$PLAIN" | sed -n 's/^bad //p' | tr '\n' ' ')"
if [ -n "$BAD" ]; then
    echo "coordination-gate-refs: can't read the list of node pull requests, body line(s): ${BAD% }" >&2
    exit 3
fi

# The token shape matches what the Rust coordination-body check extracts.
# `grep` exits 1 on no match; that is an empty index, not an error.
REFS="$({
    printf '%s\n' "$BODY" | grep -oE '[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9._-]+:[^ |]+#[0-9]+' || true
    printf '%s\n' "$PLAIN" | sed -n 's/^ref //p'
} | sort -u)"

[ -z "$REFS" ] && exit 0

printf '%s\n' "$REFS" | while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    slug="${ref%%:*}"
    number="${ref##*#}"
    if [ "$(lower "$slug")" = "$SELF_REPO_LC" ] && [ "$((10#$number))" -eq "$SELF_NUMBER" ]; then
        continue
    fi
    printf '%s\n' "$ref"
done
