#!/usr/bin/env bash
# held-body.sh -- keep a held pull request's closing line through a body
# rewrite.
#
# A held pull request holds its unit because its body closes the unit's
# issue. A rewrite that drops the line lets go of the unit: GitHub lists no
# closing pull request, another fleet reads the issue as free, and the merge
# leaves it open. So every step that replaces such a body whole runs `keep`
# on the new text before it posts it, and /execute's finalization checks the
# live body with `check` after. Which issue a pull request closes comes from
# the fleet's record, never from the old body.
#
# Usage:
#   held-body.sh keep  --pr <owner/repo#n | pull request URL> --session <name> --body <file>
#   held-body.sh check (--pr <owner/repo#n | pull request URL> | --repo <owner/repo> --head <branch>) --session <name>
#
#   keep   when the record holds the pull request for an issue and <file>
#          doesn't close that issue, add `Closes #<n>.` (the issue's full
#          name when it is in another repository) as the last paragraph before
#          the first `---` line, or at the end when there is none. The file is
#          left alone otherwise. Never calls gh.
#   check  the same question about the live body, read with `gh pr view`. With
#          --repo and --head the pull request is the one the record holds on
#          that branch.
#
# With held pull requests off (scripts/held-setting.sh) both answer none and
# read nothing.
#
# A closing line is GitHub's: a closing keyword, an optional colon, and the
# issue. One inside a code block, a code span or an HTML comment doesn't
# count, since GitHub doesn't read it there.
#
# Output and exit codes:
#   0   keep: line=added, line=kept, or line=none when the record holds no
#       issue for this pull request (it isn't held, or the session has no
#       fleet). check: closes=<owner/repo#n>, or closes=none
#   1   check: the live body doesn't close the issue; one next= line and a
#       koto finding
#   2   a read or a write failed; one next= line
#   64  usage error
#
# Exact gh invocation: gh pr view <n> --repo <owner/repo> --json body --jq .body
#
# Requires: bash 3.2+, jq, awk, koto; gh for check.
set -uo pipefail

PROG=held-body
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-body.sh keep --pr <owner/repo#n | URL> --session <name> --body <file>" >&2
    echo "       held-body.sh check (--pr <owner/repo#n | URL> | --repo <owner/repo> --head <branch>) --session <name>" >&2
    exit 64
}

MODE="${1-}"
case "$MODE" in keep|check) shift ;; *) usage_error "the first argument is keep or check" ;; esac
PR=""; SESSION=""; BODY=""; REPO=""; HEAD=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--session|--body|--repo|--head)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;; --session) SESSION="$2" ;; --body) BODY="$2" ;;
                --repo) REPO="$2" ;; --head) HEAD="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
RE_URL='^https://github\.com/([^/]+/[^/]+)/pull/([1-9][0-9]*)$'
if [[ $PR =~ $RE_URL ]]; then PR="${BASH_REMATCH[1]}#${BASH_REMATCH[2]}"; fi
if [ "$MODE" = check ] && [ -z "$PR" ]; then
    hl_valid_slug "$REPO" || usage_error "--repo is not <owner/repo>"
    hl_valid_branch "$HEAD" || usage_error "--head is not a branch name"
else
    [ -z "$REPO$HEAD" ] || usage_error "--repo and --head are for check, in place of --pr"
    hl_valid_ref "$PR" || usage_error "--pr is not <owner/repo#n> or a pull request URL"
fi
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage_error "--session is not a valid session name"
if [ "$MODE" = keep ]; then
    [ -f "$BODY" ] || usage_error "--body names no file"
else
    [ -z "$BODY" ] || usage_error "--body is for keep"
fi

failed() { # failed <message> <next>
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 2
}
none() { if [ "$MODE" = keep ]; then echo "line=none"; else echo "closes=none"; fi; exit 0; }

SETTING=$(bash "$SELF_DIR/../../../../scripts/held-setting.sh" </dev/null 2>/dev/null) || SETTING=""
[ "$SETTING" = held=on ] || none

# The issue this fleet's record says the pull request closes.
FLEET=$(hl_resolve_fleet "" "$SESSION") \
    || failed "could not read the fleet id of session $SESSION" "check that koto can read session $SESSION, then run the step again"
[ -n "$FLEET" ] || none
if [ -z "$PR" ]; then
    ENTRIES=$(hl_list_held "$FLEET" "${REPO%%/*}" "${REPO#*/}") \
        || failed "could not list the fleet's record" "check that koto can read the fleet's record session, then run the step again"
    NUM=$(jq -rs --arg h "$HEAD" '[.[] | select(.branch == $h and (.state == "held" or .state == "pending"))][0].number // ""' <<<"$ENTRIES")
    [ -n "$NUM" ] || none
    PR="$REPO#$NUM"
fi
SLUG="${PR%%#*}"; NUM="${PR#*#}"
KEY=$(hl_key_held "${SLUG%%/*}" "${SLUG#*/}" "$NUM") || usage_error "--pr names a repository the record can't key"
RC=0
ENTRY=$(hl_read "$FLEET" "$KEY") || RC=$?
case "$RC" in
    0) ;;
    1) none ;;
    *) failed "could not read $PR from the fleet's record" "check that koto can read the fleet's record session, then run the step again" ;;
esac
ISSUE=$(jq -r 'if .state == "held" or .state == "pending" then .issue // "" else "" end' <<<"$ENTRY")
[ -n "$ISSUE" ] || none
if [ "${ISSUE%%#*}" = "$SLUG" ]; then REF="#${ISSUE#*#}"; else REF="$ISSUE"; fi

# closes <file> -- 0 when its live text closes the issue.
closes() {
    awk -v slug="$SLUG" -v issue="$ISSUE" '
        function boundary(c) { return c == "" || c !~ /[A-Za-z0-9_]/ }
        # hit <text> -- a closing keyword followed by a name of the issue.
        function hit(s,   rest, i, n, r, tail, at) {
            rest = s
            while (match(rest, /(close[sd]?|fix(es|ed)?|resolve[sd]?):?[ \t]+/)) {
                at = RSTART
                tail = substr(rest, RSTART + RLENGTH)
                if (at == 1 || boundary(substr(rest, at - 1, 1)))
                    for (i = 1; i <= n_names; i++) {
                        r = names[i]
                        if (substr(tail, 1, length(r)) == r && boundary(substr(tail, length(r) + 1, 1))) return 1
                    }
                rest = substr(rest, at + 1)
            }
            return 0
        }
        BEGIN {
            issue = tolower(issue); slug = tolower(slug)
            split(issue, p, "#")
            names[++n_names] = issue
            names[++n_names] = "https://github.com/" p[1] "/issues/" p[2]
            if (p[1] == slug) names[++n_names] = "#" p[2]
        }
        {
            line = tolower($0); sub(/\r$/, "", line)
            if (fence != "") {
                if (line ~ ("^ ? ? ?" fence "+[ \t]*$")) fence = ""
                next
            }
            if (!comment && line ~ /^ ? ? ?(```|~~~)/) { fence = (line ~ /^ *`/) ? "```" : "~~~"; next }
            out = ""
            while (line != "") {
                if (comment) {
                    i = index(line, "-->")
                    if (!i) { line = ""; break }
                    line = substr(line, i + 3); comment = 0
                } else {
                    i = index(line, "<!--")
                    if (!i) { out = out line; line = ""; break }
                    out = out substr(line, 1, i - 1); line = substr(line, i + 4); comment = 1
                }
            }
            gsub(/`[^`]*`/, " x ", out)
            if (hit(out)) { found = 1; exit }
        }
        END { exit !found }' "$1"
}

T=$(mktemp -d "${TMPDIR:-/tmp}/held-body.XXXXXX") || failed "no temporary directory" "make TMPDIR writable, then run the step again"
trap 'rm -rf "$T"' EXIT

if [ "$MODE" = check ]; then
    gh pr view "$NUM" --repo "$SLUG" --json body --jq .body </dev/null >"$T/live" 2>"$T/err" || {
        cat "$T/err" >&2
        failed "could not read the body of $PR" "check gh auth status and the network, then run the step again"
    }
    if closes "$T/live"; then printf 'closes=%s\n' "$ISSUE"; exit 0; fi
    echo "$PROG: the body of $PR no longer closes $ISSUE, so nothing holds it and the merge would leave it open" >&2
    printf 'next=add the line "Closes %s." to the body of %s with gh pr edit, then tick again\n' "$REF" "$PR"
    printf '::koto-finding::%s\n' "$(jq -nc --arg m "the pull request's body has no line closing $ISSUE; add \"Closes $REF.\"" \
        '{rule_id: "pr-body/held-closing-line", level: "error", message: $m}')"
    exit 1
fi

if closes "$BODY"; then echo "line=kept"; exit 0; fi
awk -v line="Closes $REF." '
    {
        text[NR] = $0; t = $0; sub(/\r$/, "", t)
        if (fence != "") { if (t ~ ("^ ? ? ?" fence "+[ \t]*$")) fence = ""; next }
        if (t ~ /^ ? ? ?(```|~~~)/) { fence = (t ~ /^ *`/) ? "```" : "~~~"; next }
        if (!at && t ~ /^---[ \t]*$/) at = NR
    }
    END {
        last = at ? at - 1 : NR
        while (last > 0 && text[last] ~ /^[ \t\r]*$/) last--
        for (i = 1; i <= last; i++) print text[i]
        if (last) print ""
        print line
        if (at) { print ""; for (i = at; i <= NR; i++) print text[i] }
    }' "$BODY" >"$T/new" && cat "$T/new" >"$BODY" \
    || failed "could not write $BODY" "write the body again with the line \"Closes $REF.\" in it"
echo "line=added"
