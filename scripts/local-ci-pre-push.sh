#!/usr/bin/env bash
# shirabe pre-push hook -- installed as the repository's git `pre-push` hook
# by `shirabe install-hooks`, with scripts/local-ci-post.sh beside it as
# `shirabe-local-ci-post`.
#
# It hands a local run's sign-off to the poster as the push goes out. It runs
# no test, never blocks or fails a push, and prints nothing: whatever happens
# it exits 0, and anything worth recording goes to
# <git dir>/shirabe/local-ci-post.log, which it keeps under about 256 KiB.
#
# For each ref git hands it on standard input (`<local ref> <local sha>
# <remote ref> <remote sha>`), it looks for a record of a local run
# (scripts/local-ci.sh) of exactly the sha being pushed, in the two places
# records are kept under ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe:
#
#   local-ci/records/<time>-<sha, 12 hex>-<pid>.json   every run's record
#   verification/<name>/<sha>/local-ci.json            the copy a verification
#                                                      run keeps beside its result
#
# A record counts when it is a shirabe-local-ci-record/v1 record of that exact
# commit, its drift check agreed, no test override was set (the GitHub URL, the
# platform or the drift check program), it names a repository the remote being
# pushed to ends with, and at least one unit passed. Of those, the one that
# started last is used. With none, nothing happens. With one, the poster is
# started fully detached (nohup, in the background, standard input from
# /dev/null and both outputs to the log), so the push returns at once and the
# poster outlives the hook. A deleted ref (an all-zero local sha) is skipped,
# and a sha pushed under two refs starts one poster.
#
# Bash 3.2: no associative arrays, no mapfile.

# Nothing reaches the terminal, from here on: the log is opened below once
# the git directory is known.
exec >/dev/null 2>&1
trap 'exit 0' EXIT
set -u

remote_url=${2:-}
# Read every ref git hands over before doing anything else, so git never
# writes into a closed pipe.
refs=$(cat)

gitdir=$(git rev-parse --absolute-git-dir) || exit 0
[ -n "$gitdir" ] || exit 0
mkdir -p "$gitdir/shirabe" || exit 0
log="$gitdir/shirabe/local-ci-post.log"
# Bounded: past 256 KiB, the last 500 lines are kept.
if [ -f "$log" ] && [ "$(wc -c <"$log" | tr -d ' ')" -gt 262144 ]; then
    tail -n 500 "$log" >"$log.tmp" && mv -f "$log.tmp" "$log"
fi
exec >>"$log" 2>&1

# note <text>: one line for the log, on standard error, which a command
# substitution doesn't capture.
note() { printf '%s pre-push: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; }

state=${XDG_STATE_HOME:-}
if [ -z "$state" ]; then
    [ -n "${HOME:-}" ] || exit 0
    state="$HOME/.local/state"
fi
poster="$(dirname "$0")/shirabe-local-ci-post"
command -v jq >/dev/null || { note "jq not found; no sign-off looked for"; exit 0; }

# remote_is <owner/name>: the URL being pushed to names that repository, with
# or without .git, over https or ssh. Compared without case, as GitHub does.
remote_is() {
    local want url
    want=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    url=$(printf '%s' "$remote_url" | tr '[:upper:]' '[:lower:]')
    url=${url%/}
    url=${url%.git}
    case "$url" in
        */"$want"|*:"$want") return 0 ;;
    esac
    return 1
}

# best_record <sha>: the path of the record to post from, or nothing.
best_record() {
    local sha=$1 f started best="" best_started="" repo
    shopt -s nullglob
    for f in "$state/shirabe/local-ci/records/"*-"${sha:0:12}"-*.json \
             "$state/shirabe/verification/"*/"$sha"/local-ci.json; do
        started=$(jq -r --arg sha "$sha" '
            select(.schema == "shirabe-local-ci-record/v1" and .commit == $sha
                   and .drift_check.outcome == "agree"
                   and .drift_check.program_overridden == false
                   and .github_url_overridden == false
                   and .platform_override == null
                   and (.repository | type) == "string"
                   and any(.units[]?; .outcome == "passed"))
            | .started_at // ""' "$f") || continue
        [ -n "$started" ] || continue
        repo=$(jq -r '.repository' "$f") || continue
        if ! remote_is "$repo"; then
            note "${sha:0:12}: the record $f is for $repo, not the remote being pushed to"
            continue
        fi
        if [ -z "$best" ] || [[ "$started" > "$best_started" ]]; then
            best=$f
            best_started=$started
        fi
    done
    shopt -u nullglob
    printf '%s' "$best"
}

started_for=" "
while read -r _lref lsha _rref _rsha; do
    case "$lsha" in
        *[!0-9a-f]*|"") continue ;;
        *[!0]*) ;;
        *) continue ;;
    esac
    case "$started_for" in *" $lsha "*) continue ;; esac
    record=$(best_record "$lsha")
    if [ -z "$record" ]; then
        note "${lsha:0:12}: no record of a local run whose drift check agreed; nothing to post"
        continue
    fi
    if [ ! -f "$poster" ]; then
        note "${lsha:0:12}: the poster is missing at $poster; run shirabe install-hooks again"
        continue
    fi
    started_for="$started_for$lsha "
    note "${lsha:0:12}: starting the poster for $record"
    nohup bash "$poster" "$lsha" "$record" "$log" </dev/null >>"$log" 2>&1 &
done <<EOF
$refs
EOF
exit 0
