#!/usr/bin/env bash
#
# check-tsuku-install-token.sh - fail a workflow step that runs `tsuku install`
# without GITHUB_TOKEN in scope
#
# `tsuku install` lists distributed recipes through the GitHub API. Without
# GITHUB_TOKEN it uses the anonymous allowance, which every job on the
# runner's address shares; when that runs out the step fails before any test
# runs. This check holds every such step to having the token.
#
# For every step whose `run:` invokes `tsuku install`, the token must be set,
# to a non-empty value, in the step's own `env:`, its job's `env:`, or the
# workflow's top-level `env:`. Scope is read from the parsed YAML, step by
# step, so a token set for another job, or named in a comment, doesn't count.
# Shell comment lines in a `run:` body are ignored when looking for the
# command. An `env:` that is an expression rather than a map can't be read
# here and counts as not setting the token.
#
# Job `permissions` are not read: they decide what the token may do, not
# whether a step has one.
#
# Usage:
#   scripts/check-tsuku-install-token.sh            every workflow
#   scripts/check-tsuku-install-token.sh FILE...    these workflows only
#
# CHECK_TSUKU_INSTALL_TOKEN_ROOT points the default run at another tree; it
# is for tests.
#
# Requires mikefarah yq v4 (to read the YAML) and jq.
#
# Exit codes:
#   0  every tsuku install step has GITHUB_TOKEN in scope
#   1  a step without it, each printed with its workflow, job and step
#   2  a workflow could not be read, or yq or jq is missing
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

ROOT=${CHECK_TSUKU_INSTALL_TOKEN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}

command -v yq >/dev/null 2>&1 || { echo "check-tsuku-install-token: yq (mikefarah v4) is required" >&2; exit 2; }
command -v jq >/dev/null || { echo "check-tsuku-install-token: jq is required" >&2; exit 2; }

if [ "$#" -eq 0 ]; then
    for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
        [ -e "$f" ] && set -- "$@" "$f"
    done
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/check-tsuku-install-token.XXXXXX") || { echo "check-tsuku-install-token: no temporary directory" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT

# One line per step that runs tsuku install with no token in scope:
# `<job>\t<step name>`. A step with no name is named by its id, else by its
# position in the job.
# shellcheck disable=SC2016
FILTER='
def has_token: type == "object" and ((.GITHUB_TOKEN // "") | tostring | length > 0);
def runs_install:
  type == "string"
  and (split("\n")
       | map(select(test("^\\s*#") | not))
       | join("\n")
       | test("(^|[^A-Za-z0-9_.-])tsuku[\"'"'"']?\\s+install\\b"));
(.env | has_token) as $wf
| (.jobs // {} | objects | to_entries[])
| .key as $job
| (.value | objects) as $j
| ($j.env | has_token) as $jt
| ($j.steps | arrays | to_entries[])
| .key as $i
| (.value | objects) as $s
| select($s.run | runs_install)
| select(($wf or $jt or ($s.env | has_token)) | not)
| "\($job)\t\($s.name // $s.id // "step \($i + 1)")"
'

rc=0
for f in "$@"; do
    if ! yq -o=json '.' "$f" >"$T/wf.json" 2>"$T/yq.err"; then
        echo "check-tsuku-install-token: could not read $f: $(cat "$T/yq.err")" >&2
        exit 2
    fi
    if ! jq -r "$FILTER" "$T/wf.json" >"$T/found.tsv" 2>"$T/jq.err"; then
        echo "check-tsuku-install-token: could not check $f: $(cat "$T/jq.err")" >&2
        exit 2
    fi
    name=${f#"$ROOT"/}
    while IFS="$(printf '\t')" read -r job step; do
        [ -n "$job" ] || continue
        echo "check-tsuku-install-token: $name: job $job: step \"$step\" runs tsuku install with no GITHUB_TOKEN in its step, job or workflow env"
        rc=1
    done <"$T/found.tsv"
done

exit "$rc"
