#!/usr/bin/env bash
#
# check-disabled-cases.sh - warn when a disabled test case's issue has closed
#
# A suite turns a case off with case_disabled <case-id> <issue-ref> <reason>
# (scripts/lib/case-disabled.sh), naming the issue whose fix lets the case
# run again. Every launcher counts the marker it prints, but nothing tells
# anyone when that issue closes, so a fixed case stays off. This check reads
# every case_disabled call in the tracked shell files, asks GitHub for each
# named issue's state, and prints a warning naming the case, the issue and
# the file and line that cite it once the issue is closed. Re-enabling the
# case is the fix. A closed issue never fails the check.
#
# What fails it, each finding naming the ref and the file and line:
#   - a ref that isn't a literal: it holds a `$` or a backquote, so the
#     source doesn't say which issue it is; or an unquoted `#<n>`, which the
#     shell reads as a comment;
#   - a call with no ref;
#   - a ref outside the grammar: `#<n>` or `<owner>/<repo>#<n>`, where <n> is
#     digits with no leading zero and owner and repo start with a letter or
#     digit and hold only letters, digits and `. _ -`;
#   - a ref naming an owner other than this repository's, taken from
#     GITHUB_REPOSITORY, or else from the `origin` remote. A `#<n>` ref names
#     this repository;
#   - a lookup that doesn't succeed: a deleted or missing issue, a rate
#     limit, any other gh failure, an answer jq can't read, a state other
#     than OPEN or CLOSED, and an issue GitHub answers for at another
#     address (transferred to another repository, or a pull request).
#
# Calls are read from tracked .sh files (`git ls-files`), outside comments
# and heredoc bodies, where case_disabled is the command: first on its line,
# after `if`, `then`, `else`, `elif`, `do`, `!` or `{`, or after `;`, `&&` or
# `||`. The helper, its test, this check and its test are left out, since
# they hold calls as fixtures. Each distinct issue is looked up once, with
#
#     gh issue view --repo <owner>/<repo> --json state,url -- <n>
#
# every part its own argument; nothing read from a marker reaches a shell
# string. Text echoed into a `::warning` or `::error` line has control
# characters dropped, a leading `::` removed, `%` escaped, and is cut at 200
# characters.
#
# gh needs a token that can read the repository's issues: in CI, GH_TOKEN set
# to the workflow's token with `issues: read`. With no call in the tree the
# check makes no gh call and needs no token. The offline test is
# scripts/check-disabled-cases_test.sh.
#
# Usage: scripts/check-disabled-cases.sh [--root DIR]
#
# --root names the repository to read (default: this one). Exit 0 when every
# ref is literal, well formed, this repository's and open or closed; 1 on any
# finding; 2 on a usage error or a tree that can't be read.
#
# Requires git, gh and jq. bash 3.2 floor.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac
if [ "${1:-}" = "--root" ]; then
    [ -n "${2:-}" ] && [ -d "$2" ] || { echo "check-disabled-cases: --root needs a directory" >&2; exit 2; }
    ROOT=$(cd "$2" && pwd)
    shift 2
fi
[ "$#" -eq 0 ] || { echo "check-disabled-cases: unexpected argument: $1" >&2; exit 2; }

# The files that hold calls as fixtures.
EXCLUDE='
scripts/lib/case-disabled.sh
scripts/lib/case-disabled_test.sh
scripts/check-disabled-cases.sh
scripts/check-disabled-cases_test.sh
'

# The ref grammar, the same as case_disabled's (scripts/lib/case-disabled.sh).
REF_RE='^([A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*)?#([1-9][0-9]*)$'

# dc_clean <text>: safe inside a workflow command's message.
dc_clean() {
    local s esc
    esc=$(printf '\033')
    s=$(printf '%s' "$1" | sed -e "s/${esc}\[[0-9;?]*[A-Za-z]//g" | tr -d '\000-\037\177')
    s=${s#"${s%%[!:[:space:]]*}"}
    s=${s:0:200}
    printf '%s' "$s" | sed 's/%/%25/g'
}

FAILED=0
fail() { # fail <where> <message>
    printf '::error::%s: %s\n' "$(dc_clean "$1")" "$2"
    FAILED=1
}

# The reader: one line per call, `<line>\t<case id>\t<status>\t<ref>`, the
# status `lit`, `computed` (a $ or backquote outside single quotes),
# `comment` (an unquoted ref starting with #) or `missing`.
CALL_AWK='
function emit(   n, i, c, q, tok, val, comp, ntok, toks, vals, comps, st, started) {
    s = rest; q = ""; tok = ""; val = ""; comp = 0; ntok = 0; started = 0; st = ""
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == "") {
            if (c == " " || c == "\t") {
                if (started) { ntok++; vals[ntok] = val; comps[ntok] = comp; tok = ""; val = ""; comp = 0; started = 0 }
                continue
            }
            if (!started && c == "#") { st = "comment"; break }
            if (c == ";" || c == "&" || c == "|" || c == ")") break
            started = 1
            if (c == "\\") { val = val substr(s, i + 1, 1); i++; continue }
            if (c == "\047" || c == "\"") { q = c; continue }
            if (c == "$" || c == "`") comp = 1
            val = val c
        } else {
            if (c == q) { q = ""; continue }
            if (q == "\"" && c == "\\") { val = val substr(s, i + 1, 1); i++; continue }
            if (q == "\"" && (c == "$" || c == "`")) comp = 1
            val = val c
        }
    }
    if (started) { ntok++; vals[ntok] = val; comps[ntok] = comp }
    id = (ntok >= 1) ? vals[1] : ""
    gsub(/\t/, " ", id)
    if (id == "") id = "?"
    if (ntok >= 2) {
        ref = vals[2]; gsub(/\t/, " ", ref)
        printf "%d\t%s\t%s\t%s\n", line, id, (comps[2] ? "computed" : "lit"), ref
    } else {
        printf "%d\t%s\t%s\t\n", line, id, (st == "comment" ? "comment" : "missing")
    }
}
BEGIN { hd = ""; held = ""; hline = 0 }
hd != "" { l = $0; if (hdtab) sub(/^\t+/, "", l); if (l == hd) hd = ""; next }
{
    s = $0
    if (held != "") { s = held " " s } else hline = NR
    if (s ~ /\\$/) { held = substr(s, 1, length(s) - 1); next }
    held = ""
    if (s ~ /^[ \t]*#/) next
    if (match(s, /<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/) && substr(s, RSTART - 1, 1) != "<") {
        m = substr(s, RSTART, RLENGTH); hdtab = (m ~ /^<<-/)
        sub(/^<<-?[ \t]*["\047]?/, "", m); hd = m
    }
    t = s
    while (match(t, /(^[ \t]*|^[ \t]*((if|then|else|elif|do|!|\{)[ \t]+)+|(;|&&|\|\|)[ \t]*((if|then|else|elif|do|!|\{)[ \t]+)*)case_disabled([ \t]|$)/)) {
        rest = substr(t, RSTART + RLENGTH)
        line = hline
        emit()
        t = rest
    }
}'

# This repository's owner and name.
THIS_REPO=""
this_repo() {
    local url
    if [ -n "${GITHUB_REPOSITORY:-}" ]; then
        THIS_REPO=$GITHUB_REPOSITORY
    else
        url=$(git -C "$ROOT" remote get-url origin 2>/dev/null) || url=""
        url=${url%.git}
        url=${url%/}
        case "$url" in
            *://*) url=${url#*://}; url=${url#*/} ;;
            *:*) url=${url#*:} ;;
            *) url="" ;;
        esac
        THIS_REPO=$url
    fi
    case "$THIS_REPO" in
        */*/*|/*|*/|"") THIS_REPO=""; return 1 ;;
        */*) return 0 ;;
        *) THIS_REPO=""; return 1 ;;
    esac
}

git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || { echo "check-disabled-cases: $ROOT is not a git checkout" >&2; exit 2; }

CALLS=$(mktemp "${TMPDIR:-/tmp}/check-disabled-cases.XXXXXX") || exit 2
SEEN=$(mktemp "${TMPDIR:-/tmp}/check-disabled-cases.XXXXXX") || { rm -f "$CALLS"; exit 2; }
trap 'rm -f "$CALLS" "$SEEN"' EXIT

while IFS= read -r f; do
    case "$EXCLUDE" in *"
$f
"*) continue ;; esac
    [ -f "$ROOT/$f" ] || continue
    grep -q 'case_disabled' "$ROOT/$f" 2>/dev/null || continue
    awk "$CALL_AWK" "$ROOT/$f" | while IFS= read -r row; do printf '%s\t%s\n' "$f" "$row"; done >> "$CALLS"
done < <(git -C "$ROOT" ls-files -- '*.sh')

total=0 closed=0
if [ -s "$CALLS" ]; then
    this_repo || true
    while IFS=$'\t' read -r f line id status ref; do
        total=$((total + 1))
        where="$f:$line"
        case "$status" in
            computed) fail "$where" "case $(dc_clean "$id"): the issue ref $(dc_clean "$ref") is not a literal; write the issue as #<n> or <owner>/<repo>#<n>"; continue ;;
            comment) fail "$where" "case $(dc_clean "$id"): the issue ref is an unquoted #<n>, which the shell reads as a comment; quote it"; continue ;;
            missing) fail "$where" "case $(dc_clean "$id"): case_disabled has no issue ref"; continue ;;
        esac
        if ! [[ $ref =~ $REF_RE ]]; then
            fail "$where" "case $(dc_clean "$id"): the issue ref $(dc_clean "$ref") is not #<n> or <owner>/<repo>#<n> (owner and repo start with a letter or digit, <n> has no leading zero)"
            continue
        fi
        num=${ref##*#}
        target=${ref%#*}
        if [ -z "$THIS_REPO" ]; then
            fail "$where" "case $(dc_clean "$id"): this repository's owner is unknown (no GITHUB_REPOSITORY and no readable origin remote), so $(dc_clean "$ref") can't be checked"
            continue
        fi
        [ -n "$target" ] || target=$THIS_REPO
        if [ "${target%%/*}" != "${THIS_REPO%%/*}" ]; then
            fail "$where" "case $(dc_clean "$id"): the issue ref $(dc_clean "$ref") names the owner $(dc_clean "${target%%/*}"), not this repository's owner $(dc_clean "${THIS_REPO%%/*}")"
            continue
        fi

        # One lookup per issue; the answer is kept as `<key>\t<state>\t<why>`.
        key="$target#$num"
        cached=$(awk -F'\t' -v k="$key" '$1 == k { print; exit }' "$SEEN")
        if [ -z "$cached" ]; then
            errf="$SEEN.err"
            if out=$(gh issue view --repo "$target" --json state,url -- "$num" 2>"$errf"); then
                state=$(printf '%s' "$out" | jq -r '.state // empty' 2>/dev/null) || state=""
                url=$(printf '%s' "$out" | jq -r '.url // empty' 2>/dev/null) || url=""
                want=$(printf '/%s/issues/%s' "$target" "$num" | tr '[:upper:]' '[:lower:]')
                got=$(printf '%s' "$url" | tr '[:upper:]' '[:lower:]')
                case "$state" in
                    OPEN|CLOSED)
                        case "$got" in
                            *"$want") why="" ;;
                            *) state=moved; why="GitHub answers for it at $url, so it was transferred or is not an issue of $target" ;;
                        esac ;;
                    "") state=bad; why="the answer has no state" ;;
                    *) why="its state is $state"; state=bad ;;
                esac
            else
                err=$(tr '\n' ' ' < "$errf")
                if grep -qi 'rate limit' <<<"$err"; then
                    state=bad; why="the lookup was rate limited: $err"
                else
                    state=bad; why="the lookup failed: $err"
                fi
            fi
            rm -f "$errf"
            why=$(printf '%s' "$why" | tr '\t' ' ')
            cached=$(printf '%s\t%s\t%s' "$key" "$state" "$why")
            printf '%s\n' "$cached" >> "$SEEN"
        fi
        state=$(printf '%s' "$cached" | cut -f2)
        why=$(printf '%s' "$cached" | cut -f3-)
        case "$state" in
            OPEN) ;;
            CLOSED)
                closed=$((closed + 1))
                printf '::warning::%s: case %s is disabled against %s, which is closed; re-enable the case\n' \
                    "$(dc_clean "$where")" "$(dc_clean "$id")" "$(dc_clean "$ref")" ;;
            *) fail "$where" "case $(dc_clean "$id"): $(dc_clean "$ref"): $(dc_clean "$why")" ;;
        esac
    done < "$CALLS"
fi

line="check-disabled-cases: $total disabled case(s), $closed against a closed issue"
[ "$FAILED" -eq 0 ] || line="$line; failed: a ref could not be checked, see the errors above"
echo "$line"
# In CI the same line goes to the job summary, so a failure here reads as
# failed there and is never mistaken for a check that didn't run.
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "$line" >> "$GITHUB_STEP_SUMMARY"
[ "$FAILED" -eq 0 ] || exit 1
exit 0
