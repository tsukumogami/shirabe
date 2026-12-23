#!/usr/bin/env bash
# signoff-decide.sh -- the first step of a pull-request job that runs a suite
# list: is anything left to run once local sign-offs are counted?
#
# Usage: signoff-decide.sh <list path from the root>
#
# Run from the root of the hosted checkout, where HEAD is the merge commit a
# pull_request run checks out. It:
#   1. takes the merge commit's first parent as the commit the run merged the
#      pull request with, and appends SUITE_SIGNOFF_BASE=<it> to the file
#      GITHUB_ENV names, so the runner step later in the job has it;
#   2. selects the list's entries as scripts/run-suites.sh would: SUITE_EVENT
#      and SUITE_READY as the job sets them, and path skipping against that
#      same first parent (an entry path skipping leaves out is not counted;
#      when path skipping can't be applied, every entry counts);
#   3. asks scripts/signoff-check.sh about every entry left, with
#      SUITE_SIGNOFF_SHA, SUITE_SIGNOFF_REPO and SUITE_SIGNOFF_TOKEN as the
#      runner step has them;
#   4. writes three outputs to the file GITHUB_OUTPUT names:
#        all_signed_off    true when at least one entry is left and every one
#                          is signed off: the job's setup and runner steps
#                          can be skipped
#        only_drift_check  true when the drift check's entry is left and
#                          every other entry left is signed off: only what
#                          the drift check needs has to be set up
#        skip              the signed-off entries, space-separated
#
# It never waits for a sign-off and never fails the job: anything that goes
# wrong (no token, an API error, no first parent) writes both flags false, so
# the job runs as it would without this step, and the runner step still asks
# the check entry by entry. Each decision is one line of the log.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIST=${1:-}
[ -n "$LIST" ] || { echo "usage: signoff-decide.sh <list path from the root>" >&2; exit 2; }

ALL=false
ONLY=false
SKIP=""
finish() {
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
        {
            echo "all_signed_off=$ALL"
            echo "only_drift_check=$ONLY"
            echo "skip=$SKIP"
        } >>"$GITHUB_OUTPUT"
    fi
    exit 0
}
say() { echo "signoff: $*"; }

if ! base=$(git rev-parse -q --verify 'HEAD^1^{commit}' 2>/dev/null); then
    say "the checkout has no merge commit to read the base from; every entry runs"
    finish
fi
[ -z "${GITHUB_ENV:-}" ] || echo "SUITE_SIGNOFF_BASE=$base" >>"$GITHUB_ENV"

for v in SUITE_SIGNOFF_SHA SUITE_SIGNOFF_REPO SUITE_SIGNOFF_TOKEN; do
    if [ -z "${!v:-}" ]; then
        say "$v is not set; every entry runs"
        finish
    fi
done

# shellcheck source=scripts/lib/suite-run.sh
. "$HERE/lib/suite-run.sh" || finish
SUITE_RUN_LABEL=signoff
suite_run_load_list "$LIST" || finish
unset SUITE_SLICE
SUITE_BASE=$base
suite_run_select "$(pwd -P)" "$LIST" || finish

names=""
drift=""
i=0
while [ "$i" -lt "$SR_COUNT" ]; do
    if [ "${SR_STATE[$i]}" = pending ]; then
        names="$names ${SR_NAME[$i]}"
        case "${SR_CMD[$i]}" in *scripts/check-ci-coverage.sh*) drift="${SR_NAME[$i]}" ;; esac
    fi
    i=$((i + 1))
done
if [ -z "$names" ]; then
    say "no entry is left to run; the job runs as usual"
    finish
fi

rc=0
# shellcheck disable=SC2086 # entry names hold no blank
out=$(GH_TOKEN=$SUITE_SIGNOFF_TOKEN bash "$HERE/signoff-check.sh" --repo "$SUITE_SIGNOFF_REPO" \
    --sha "$SUITE_SIGNOFF_SHA" --base "$base" --list "$LIST" -- $names) || rc=$?
[ -z "$out" ] || printf '%s\n' "$out"
if [ "$rc" != 0 ]; then
    say "the check could not be made; every entry runs"
    finish
fi

left=0
left_but_drift=0
while IFS= read -r line; do
    case "$line" in
        "signoff: skip "*)
            rest=${line#signoff: skip }
            SKIP="${SKIP:+$SKIP }${rest%%: *}"
            ;;
        "signoff: run "*)
            rest=${line#signoff: run }
            left=$((left + 1))
            [ "${rest%%: *}" = "$drift" ] || left_but_drift=$((left_but_drift + 1))
            ;;
    esac
done <<EOF
$out
EOF

if [ "$left" = 0 ] && [ -n "$SKIP" ]; then
    ALL=true
    say "every entry this job would run is signed off locally; its setup and suites are skipped"
elif [ -n "$drift" ] && [ "$left" = 1 ] && [ "$left_but_drift" = 0 ]; then
    ONLY=true
    say "every entry but the drift check ($drift) is signed off locally; only its setup runs"
else
    say "$left of the entries this job would run are not signed off; the job runs, skipping the signed-off ones"
fi
finish
