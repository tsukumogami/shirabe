#!/usr/bin/env bash
# held-body.sh -- a held pull request's text: its closing line kept through a
# body rewrite, and a real title and body before it is marked ready.
#
# A held pull request holds its unit because its body closes the unit's
# issue. A rewrite that drops the line lets go of the unit: GitHub lists no
# closing pull request, another fleet reads the issue as free, and the merge
# leaves it open. So every step that replaces such a body whole runs `keep`
# on the new text before it posts it, and /execute's finalization checks the
# live body with `check` after. Which issue a pull request closes comes from
# the fleet's record, never from the old body.
#
# A held pull request opens with the issue's title and a body that only closes
# the issue (held-open.sh). Neither can be a squash commit's message, so the
# step that marks one ready runs `describe` first when it knows what the pull
# request does, and `described` when only its author does
# (references/pr-body-conformance.md has the rule both follow).
#
# Usage:
#   held-body.sh keep  --pr <owner/repo#n | pull request URL> --session <name> --body <file>
#   held-body.sh check (--pr <owner/repo#n | pull request URL> | --repo <owner/repo> --head <branch>) --session <name>
#   held-body.sh describe  --pr <owner/repo#n | pull request URL> --session <name> --title <title> --body <file>
#   held-body.sh described --pr <owner/repo#n | pull request URL> --session <name>
#
#   keep   when the record holds the pull request for an issue and <file>
#          doesn't close that issue, add `Closes #<n>.` (the issue's full
#          name when it is in another repository) as the last paragraph before
#          the first `---` line, or at the end when there is none. The file is
#          left alone otherwise. Never calls gh.
#   check  the same question about the live body, read with `gh pr view`. With
#          --repo and --head the pull request is the one the record holds on
#          that branch.
#   describe  give the live pull request the text it lacks. <title> replaces a
#          title that isn't a Conventional Commits one; <file>, a whole body
#          with its `---`, replaces the opening body; a body someone wrote
#          keeps its words and gets <file>'s part from the `---` down when it
#          has no separator. The closing line is kept as `keep` keeps it. Text
#          that is already there is left as it is.
#   described  whether the live title is a Conventional Commits one and the
#          body is written and has its separator. Writes nothing.
#
# With held pull requests off (scripts/held-setting.sh) every mode answers
# none and reads nothing.
#
# A closing line is GitHub's: a closing keyword, an optional colon, and the
# issue. One inside a code block, a code span or an HTML comment doesn't
# count, since GitHub doesn't read it there.
#
# Output and exit codes:
#   0   keep: line=added, line=kept, or line=none when the record holds no
#       issue for this pull request (it isn't held, or the session has no
#       fleet). check: closes=<owner/repo#n>, or closes=none. describe:
#       text=written, text=kept or text=none. described: text=ok or text=none
#   1   check: the live body doesn't close the issue; one next= line and a
#       koto finding. described: the title or the body isn't written yet; one
#       next= line saying what to write
#   2   a read or a write failed; one next= line
#   64  usage error
#
# Exact gh invocations:
#   gh pr view <n> --repo <owner/repo> --json body --jq .body
#   gh pr view <n> --repo <owner/repo> --json title,body
#   gh pr edit <n> --repo <owner/repo> [--title <title>] [--body-file <file>]
#
# Requires: bash 3.2+, jq, awk, koto; gh for every mode but keep.
set -uo pipefail

PROG=held-body
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-body.sh keep --pr <owner/repo#n | URL> --session <name> --body <file>" >&2
    echo "       held-body.sh check (--pr <owner/repo#n | URL> | --repo <owner/repo> --head <branch>) --session <name>" >&2
    echo "       held-body.sh describe --pr <owner/repo#n | URL> --session <name> --title <title> --body <file>" >&2
    echo "       held-body.sh described --pr <owner/repo#n | URL> --session <name>" >&2
    exit 64
}

MODE="${1-}"
case "$MODE" in keep|check|describe|described) shift ;; *) usage_error "the first argument is keep, check, describe or described" ;; esac
PR=""; SESSION=""; BODY=""; REPO=""; HEAD=""; TITLE=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--session|--body|--repo|--head|--title)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;; --session) SESSION="$2" ;; --body) BODY="$2" ;;
                --repo) REPO="$2" ;; --head) HEAD="$2" ;; --title) TITLE="$2" ;;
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
case "$MODE" in
    keep|describe) [ -f "$BODY" ] || usage_error "--body names no file" ;;
    *) [ -z "$BODY" ] || usage_error "--body is for keep and describe" ;;
esac
if [ "$MODE" = describe ]; then
    hl_conventional_title "$TITLE" || usage_error "--title is not a Conventional Commits title"
else
    [ -z "$TITLE" ] || usage_error "--title is for describe"
fi

failed() { # failed <message> <next>
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 2
}
none() {
    case "$MODE" in keep) echo "line=none" ;; check) echo "closes=none" ;; *) echo "text=none" ;; esac
    exit 0
}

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
    msg="the pull request's body has no line closing $ISSUE; add \"Closes $REF.\""
    printf '::koto-finding::%s\n' "$(jq -nc --arg m "$msg" \
        '{rule_id: "pr-body/held-closing-line", level: "error", message: $m}')"
    exit 1
fi

# separator <file> -- the line number of its first `---` outside a code
# block, 0 when it has none.
separator() {
    awk '
        { t = $0; sub(/\r$/, "", t) }
        fence != "" { if (t ~ ("^ ? ? ?" fence "+[ \t]*$")) fence = ""; next }
        t ~ /^ ? ? ?(```|~~~)/ { fence = (t ~ /^ *`/) ? "```" : "~~~"; next }
        t ~ /^---[ \t]*$/ { print NR; found = 1; exit }
        END { if (!found) print 0 }' "$1"
}

# add_line <file> -- write the closing line into it, as Part 1's last
# paragraph.
add_line() {
    awk -v line="Closes $REF." -v at="$(separator "$1")" '
        { text[NR] = $0 }
        END {
            last = at ? at - 1 : NR
            while (last > 0 && text[last] ~ /^[ \t\r]*$/) last--
            for (i = 1; i <= last; i++) print text[i]
            if (last) print ""
            print line
            if (at) { print ""; for (i = at; i <= NR; i++) print text[i] }
        }' "$1" >"$T/new" && cat "$T/new" >"$1"
}

if [ "$MODE" = keep ]; then
    if closes "$BODY"; then echo "line=kept"; exit 0; fi
    add_line "$BODY" || failed "could not write $BODY" "write the body again with the line \"Closes $REF.\" in it"
    echo "line=added"
    exit 0
fi

gh pr view "$NUM" --repo "$SLUG" --json title,body </dev/null >"$T/live.json" 2>"$T/err" \
    && LIVE_TITLE=$(jq -er '.title | strings' "$T/live.json") \
    && jq -er '.body | strings' "$T/live.json" >"$T/live" || {
    cat "$T/err" >&2
    failed "could not read the title and body of $PR" "check gh auth status and the network, then run the step again"
}
OPENING=0
! grep -qF "$HL_OPENING_LINE" "$T/live" || OPENING=1
AT=$(separator "$T/live")

if [ "$MODE" = described ]; then
    WANT=""
    hl_conventional_title "$LIVE_TITLE" || WANT="a Conventional Commits title"
    if [ "$OPENING" -eq 1 ] || [ "$AT" -eq 0 ]; then
        WANT="${WANT:+$WANT and }a body: what the change does, the line \"Closes $REF.\", a line holding only ---, then notes for the reviewer"
    fi
    [ -n "$WANT" ] || { echo "text=ok"; exit 0; }
    echo "$PROG: $PR still has the text it was opened with, or text that can't be its squash commit's message" >&2
    printf 'next=write %s on https://github.com/%s/pull/%s with gh pr edit, then run the step again\n' "$WANT" "$SLUG" "$NUM"
    exit 1
fi

set --
hl_conventional_title "$LIVE_TITLE" || set -- --title "$TITLE"
if [ "$OPENING" -eq 1 ] || ! grep -q '[^[:space:]]' "$T/live"; then
    cat "$BODY" >"$T/want"
elif [ "$AT" -eq 0 ]; then
    { cat "$T/live"; printf '\n'; tail -n "+$(separator "$BODY")" "$BODY"; } >"$T/want"
else
    cat "$T/live" >"$T/want"
fi
closes "$T/want" || add_line "$T/want" || failed "could not write the body of $PR" "make TMPDIR writable, then run the step again"
cmp -s "$T/live" "$T/want" || set -- "$@" --body-file "$T/want"
[ $# -gt 0 ] || { echo "text=kept"; exit 0; }
gh pr edit "$NUM" --repo "$SLUG" "$@" </dev/null >&2 \
    || failed "could not write the title and body of $PR" "check gh auth status and the login's access to $SLUG, then run the step again"
echo "text=written"
