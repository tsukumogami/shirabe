#!/usr/bin/env bash
#
# validate-docs-run.sh - validate the documents a pull request changed, and
# turn the validator's exit code into an error annotation with a fixed title
#
# Usage:
#   scripts/validate-docs-run.sh <base-sha> <head-sha>
#
# Run from the root of the caller's checkout, as the reusable
# .github/workflows/validate-docs.yml does. The script lists the files changed
# between the two commits (added, copied, modified or renamed) with
# `git diff -z`, drops fixture paths under evals/fixtures/ and tests/fixtures/,
# and passes the rest to `shirabe validate` after `--`, each as one argument,
# so no file name can be read as a flag.
#
# Environment:
#   SHIRABE_VISIBILITY  passed as --visibility when set
#   CUSTOM_STATUSES     passed as --custom-statuses when set
#
# Annotation titles, by the validator's exit code:
#   2           Document violations
#   3           Unreadable input
#   4           Document not checked
#   1, or >4    Validator could not run
# The titles and messages are fixed strings; the script never prints a file
# name itself. The validator's own annotations name the files.
#
# Exit codes:
#   0   no document changed (the validator isn't run), or the validator
#       exited 0
#   N   the validator's exit code, when it was non-zero
#   1   git diff failed, or no temporary file could be made
#   64  bad usage (not exactly two arguments)

set -uo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: validate-docs-run.sh <base-sha> <head-sha>" >&2
    exit 64
fi
base=$1
head=$2

list=$(mktemp "${TMPDIR:-/tmp}/validate-docs-run.XXXXXX") || {
    echo "::error title=Validator could not run::could not create a temporary file"
    exit 1
}
trap 'rm -f "$list"' EXIT

# A failing git diff must not look like an empty change set.
if ! git diff -z --name-only --diff-filter=ACMR "$base...$head" >"$list"; then
    echo "::error title=Could not list changed files::git diff between the base and head commits failed"
    exit 1
fi

files=()
while IFS= read -r -d '' path; do
    if [[ $path =~ (^|/)(evals|tests)/fixtures/ ]]; then
        continue
    fi
    files+=("$path")
done <"$list"

if [ "${#files[@]}" -eq 0 ]; then
    echo "::notice::No doc files changed in this PR"
    exit 0
fi

args=(validate)
if [ -n "${SHIRABE_VISIBILITY:-}" ]; then
    args+=("--visibility=$SHIRABE_VISIBILITY")
fi
if [ -n "${CUSTOM_STATUSES:-}" ]; then
    args+=("--custom-statuses=$CUSTOM_STATUSES")
fi

shirabe "${args[@]}" -- "${files[@]}"
rc=$?

case $rc in
    0) exit 0 ;;
    2) title="Document violations" ;;
    3) title="Unreadable input" ;;
    4) title="Document not checked" ;;
    *) title="Validator could not run" ;;
esac
echo "::error title=$title::shirabe validate exited $rc"
exit "$rc"
