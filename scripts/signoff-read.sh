#!/usr/bin/env bash
# signoff-read.sh -- the newest result of each named status or check on one
# commit.
#
# A commit carries two kinds of result GitHub keeps apart: commit statuses
# (what a local run's sign-off is, scripts/local-ci-post.sh) and check runs
# (what a workflow job reports). A reader that wants to know whether a name
# passed on a commit has to look at both, and take only the newest of each
# name: a later failure replaces an earlier success. This script is that
# reader, for the hosted sign-off check (scripts/signoff-check.sh) and for any
# later gate that needs the same answer.
#
# Usage: signoff-read.sh <owner/repo> <commit sha> <name>...
#
# It reads, with gh, every page of
#   repos/<owner/repo>/commits/<sha>/statuses
#   repos/<owner/repo>/commits/<sha>/check-runs
# for exactly that 40-hex commit (never a branch or a ref), then prints one
# line per name, in the order the names were given, seven fields separated by
# a tab:
#
#   name  kind  state  creator_login  creator_type  created_at  description
#
#   name           the name as given: a status's context, a check run's name
#   kind           `status`, `check-run`, or `none` when the commit has
#                  neither under that name
#   state          a status's state (success, failure, error, pending); a
#                  check run's conclusion once it is completed, else its
#                  status (queued, in_progress)
#   creator_login  a status's creator login; a check run's app slug
#   creator_type   a status's creator type as GitHub gives it (User, Bot,
#                  Organization); `App` for every check run
#   created_at     a status's created_at; a check run's completed_at, or its
#                  started_at while it runs
#   description    a status's description; `-` for a check run
#
# An empty field is `-`, and a tab or a newline inside a field is a space, so
# a line always has seven fields. A `none` line is `<name> none - - - - -`.
#
# The newest is the one with the latest created_at among both kinds. On a tie
# a check run wins over a status, and of two statuses the one GitHub lists
# first (its newest) wins, so a tie never picks the more favourable answer by
# accident.
#
# Exit codes: 0 every line printed; 1 a read failed (gh or jq missing, an API
# error, an answer that isn't the expected JSON), with nothing printed on
# stdout and the reason on stderr; 2 usage.
#
# gh takes its token from its own configuration or GH_TOKEN, as it always
# does; this script never reads or prints one.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

usage() {
    echo "usage: signoff-read.sh <owner/repo> <commit sha> <name>..." >&2
    exit 2
}

[ "$#" -ge 3 ] || usage
REPO=$1
SHA=$2
shift 2

case "$REPO" in
    */*/*|/*|*/) usage ;;
    *[!A-Za-z0-9_./-]*) usage ;;
    */*) ;;
    *) usage ;;
esac
case "$SHA" in
    *[!0-9a-f]*) usage ;;
esac
[ "${#SHA}" -eq 40 ] || usage
for n in "$@"; do
    [ -n "$n" ] || usage
done

say() { echo "signoff-read: $*" >&2; }

command -v gh >/dev/null 2>&1 || { say "gh is not on the search path"; exit 1; }
command -v jq >/dev/null 2>&1 || { say "jq is not on the search path"; exit 1; }

TMP=$(mktemp -d "${TMPDIR:-/tmp}/signoff-read.XXXXXX") || { say "no temporary directory"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

if ! gh api --paginate "repos/$REPO/commits/$SHA/statuses?per_page=100" >"$TMP/statuses" 2>"$TMP/err"; then
    say "reading the statuses of $SHA failed: $(head -c 300 "$TMP/err")"
    exit 1
fi
if ! gh api --paginate "repos/$REPO/commits/$SHA/check-runs?per_page=100" >"$TMP/checks" 2>"$TMP/err"; then
    say "reading the check runs of $SHA failed: $(head -c 300 "$TMP/err")"
    exit 1
fi

# Pages arrive one JSON document after another: arrays of statuses, objects
# holding check_runs. Anything else is refused.
if ! jq -s 'if all(.[]; type == "array") then add // [] else error("not pages of statuses") end' \
        "$TMP/statuses" >"$TMP/s.json" 2>"$TMP/err"; then
    say "the statuses of $SHA are not the expected JSON"
    exit 1
fi
if ! jq -s 'if all(.[]; type == "object" and (.check_runs | type) == "array")
            then map(.check_runs) | add // [] else error("not pages of check runs") end' \
        "$TMP/checks" >"$TMP/c.json" 2>"$TMP/err"; then
    say "the check runs of $SHA are not the expected JSON"
    exit 1
fi

NAMES=$(printf '%s\n' "$@")
# shellcheck disable=SC2016 # a jq program: its $names are jq's
if ! jq -rn --slurpfile s "$TMP/s.json" --slurpfile c "$TMP/c.json" --arg names "$NAMES" '
    def field: if . == null or . == "" then "-" else tostring | gsub("[\t\r\n]"; " ") end;
    ($s[0] | to_entries | map(.value as $v | {
        name: $v.context, kind: "status", rank: 0, idx: .key,
        state: $v.state, login: $v.creator.login, type: $v.creator.type,
        at: ($v.created_at // ""), desc: $v.description})) as $st
    | ($c[0] | map({
        name: .name, kind: "check-run", rank: 1, idx: 0,
        state: (if .status == "completed" then .conclusion else .status end),
        login: .app.slug, type: "App",
        at: (.completed_at // .started_at // ""), desc: null})) as $ck
    | ($st + $ck) as $all
    | $names | split("\n")[] | select(. != "") as $n
    | ([$all[] | select(.name == $n)] | sort_by([.at, .rank, (0 - .idx)]) | last) as $r
    | if $r == null then [$n, "none", "-", "-", "-", "-", "-"]
      else [$n, $r.kind, ($r.state | field), ($r.login | field), ($r.type | field),
            ($r.at | field), ($r.desc | field)] end
    | join("\t")' >"$TMP/out" 2>"$TMP/err"; then
    say "the results of $SHA could not be read: $(head -c 300 "$TMP/err")"
    exit 1
fi
cat "$TMP/out"
exit 0
