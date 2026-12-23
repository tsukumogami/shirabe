#!/usr/bin/env bash
# local-ci-post.sh - publish a local run's sign-off as commit statuses
#
# Started by the pre-push hook `shirabe install-hooks` installs (as
# `shirabe-local-ci-post` beside it), detached, once the hook has found a
# record of a local run (scripts/local-ci.sh) of the commit being pushed. It
# prints nothing and always exits 0: every line it has goes to the log it is
# given, and every failure is logged once and never retried.
#
# Usage: local-ci-post.sh <sha> <record> [<log>]
#
# Without a log its output is dropped.
#
# What it does, in order, stopping quietly at the first step that doesn't
# hold:
#
#   1. Reads the record: it must be a shirabe-local-ci-record/v1 record of
#      <sha> whose drift check agreed, naming the repository (owner/name), the
#      default branch's commit the run merged (`default_commit`) and that
#      commit's verification map blob (`maps.default_branch`).
#   2. Needs `gh` on the search path, and asks GitHub whether the login can
#      push to the repository: `gh api repos/<owner>/<repo> --jq
#      .permissions.push`. A failed read (gh not authenticated, no network)
#      or any answer but `true` posts nothing.
#   3. Waits, bounded, for the commit to reach GitHub: `gh api
#      repos/<owner>/<repo>/commits/<sha>` every 5 seconds, up to 60.
#   4. Reads the statuses already on the commit, then posts one status per
#      unit the record shows passed, and for no other: a failed, not-run,
#      not-covered or changed unit gets nothing. A status with the same
#      context and description already on the commit is not posted again.
#
# Each status:
#
#   context      local-ci/<unit id>@<platform>, platform linux or macos: the
#                platform the unit's record entry answers for, which for a
#                passed unit is the host the run ran on
#   state        success
#   description  def=<map blob> base=<default commit>, both full hex object
#                ids: the blob id of the verification map
#                (.claude/shirabe-extensions/verification-map.json) on the
#                default branch's commit the run merged, from which every
#                passed unit's definition was read, and that commit. At most
#                138 characters for SHA-256 ids, under GitHub's 140.
#
# Two variables exist for tests: SHIRABE_LOCAL_CI_POST_WAIT_SECS (default 60,
# at most 600) and SHIRABE_LOCAL_CI_POST_POLL_SECS (default 5) bound step 3.
#
# Bash 3.2: no associative arrays, no mapfile.

set -u
SHA=${1:-}
RECORD=${2:-}
LOG=${3:-}

if [ -n "$LOG" ]; then
    exec </dev/null >>"$LOG" 2>&1
else
    exec </dev/null >/dev/null 2>&1
fi
trap 'exit 0' EXIT

note() { printf '%s local-ci-post %s: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${SHA:0:12}" "$*"; }

case "$SHA" in
    *[!0-9a-f]*|"") note "not a commit id: [$SHA]"; exit 0 ;;
esac
[ "${#SHA}" -eq 40 ] || [ "${#SHA}" -eq 64 ] || { note "not a full commit id: [$SHA]"; exit 0; }
[ -f "$RECORD" ] || { note "no record at $RECORD"; exit 0; }
command -v jq >/dev/null || { note "jq not found; nothing posted"; exit 0; }

# 1. The record.
FIELDS=$(jq -r --arg sha "$SHA" '
    if .schema == "shirabe-local-ci-record/v1" and .commit == $sha
       and .drift_check.outcome == "agree"
    then [.repository, .default_commit, (.maps.default_branch // "")] | map(. // "" | tostring) | @tsv
    else empty end' "$RECORD") || { note "the record $RECORD could not be read"; exit 0; }
[ -n "$FIELDS" ] || { note "the record $RECORD is not one of this commit with a drift check that agreed"; exit 0; }
IFS=$'\t' read -r REPO BASE DEF <<EOF
$FIELDS
EOF
[[ "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { note "the record's repository [$REPO] is not owner/name"; exit 0; }
[[ "$BASE" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || { note "the record's default_commit [$BASE] is not a commit id"; exit 0; }
[[ "$DEF" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || { note "the record names no verification map on the default branch; nothing posted"; exit 0; }
DESCRIPTION="def=$DEF base=$BASE"
TAB=$'\t'

# The passed units, one `<id>\t<platform>` line each.
UNITS=$(jq -r '.units[]? | select(.outcome == "passed") | [.id, .platform] | map(. // "" | tostring) | @tsv' "$RECORD") \
    || { note "the record's units could not be read"; exit 0; }
[ -n "$UNITS" ] || { note "no unit passed; nothing posted"; exit 0; }

# 2. gh, and the login's push access.
command -v gh >/dev/null || { note "gh not found; nothing posted"; exit 0; }
PUSH=$(gh api "repos/$REPO" --jq .permissions.push) \
    || { note "could not read repos/$REPO (is gh authenticated?); nothing posted"; exit 0; }
[ "$PUSH" = true ] || { note "the gh login cannot push to $REPO; nothing posted"; exit 0; }

# 3. The commit on GitHub, bounded.
WAIT=${SHIRABE_LOCAL_CI_POST_WAIT_SECS:-60}
POLL=${SHIRABE_LOCAL_CI_POST_POLL_SECS:-5}
case "$WAIT" in ''|*[!0-9]*) WAIT=60 ;; esac
case "$POLL" in ''|*[!0-9]*|0) POLL=5 ;; esac
[ "$WAIT" -le 600 ] || WAIT=600
DEADLINE=$(($(date +%s) + WAIT))
while :; do
    FOUND=$(gh api "repos/$REPO/commits/$SHA" --jq .sha) && [ "$FOUND" = "$SHA" ] && break
    if [ "$(date +%s)" -ge "$DEADLINE" ]; then
        note "the commit did not reach $REPO within ${WAIT}s; nothing posted"
        exit 0
    fi
    sleep "$POLL"
done

# 4. The statuses already there, then one post per passed unit not yet
# signed off with this description.
EXISTING=$(gh api "repos/$REPO/commits/$SHA/statuses?per_page=100" --paginate \
    --jq '.[] | [.context, .description] | map(. // "" | tostring) | @tsv') \
    || { note "could not read the statuses on the commit; nothing posted"; exit 0; }

while IFS=$'\t' read -r ID PLATFORM; do
    [ -n "$ID" ] || continue
    if ! [[ "$ID" =~ ^[A-Za-z0-9._-]+$ ]]; then
        note "unit [$ID]: not a unit id this can name in a context; skipped"
        continue
    fi
    case "$PLATFORM" in
        linux|macos) ;;
        *) note "unit $ID: platform [$PLATFORM] is neither linux nor macos; skipped"; continue ;;
    esac
    CONTEXT="local-ci/$ID@$PLATFORM"
    case "
$EXISTING
" in
        *"
$CONTEXT$TAB$DESCRIPTION
"*)
            note "$CONTEXT: already posted"
            continue ;;
    esac
    if ! gh api --method POST "repos/$REPO/statuses/$SHA" \
            -f state=success -f context="$CONTEXT" -f description="$DESCRIPTION" >/dev/null; then
        note "$CONTEXT: the post failed; stopping, nothing retried"
        exit 0
    fi
    note "$CONTEXT: posted ($DESCRIPTION)"
done <<EOF
$UNITS
EOF
exit 0
