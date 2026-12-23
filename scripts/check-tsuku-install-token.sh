#!/usr/bin/env bash
#
# check-tsuku-install-token.sh - keep CI tool downloads on the retrying
# install path, with GITHUB_TOKEN in scope
#
# `tsuku install` lists distributed recipes through the GitHub API. Without
# GITHUB_TOKEN it uses the anonymous allowance, which every job on the
# runner's address shares; when that runs out the step fails before any test
# runs. And a download that fails once should be retried, and one that keeps
# failing should fail the job naming the download, which is what
# .github/actions/setup-suites/retry-download.sh and the guarded pairs in
# .github/actions/setup-suites and .github/actions/setup-floor-koto do.
#
# Reads every .github/workflows/*.y*ml and .github/actions/**/action.y*ml and
# prints one `<file>:<line>: <reason>` line on stdout per finding, for:
#   - a `uses:` of tsukumogami/tsuku/.github/actions/setup-tsuku anywhere but
#     those two action files, which wrap it in a guarded pair;
#   - a `run:` line holding `tsuku install` that doesn't also name
#     retry-download.sh or retry_download, the two action files included;
#   - a `run:` holding `tsuku install` with no non-empty GITHUB_TOKEN in its
#     step, job or workflow `env:` (an action's step needs it in its own env).
# Comment lines in a `run:` body are skipped. `tsuku` and `install` match with
# any whitespace between them. Scope is read from the parsed YAML, step by
# step, so a token set for another job, or named in a comment, doesn't count;
# an `env:` that is an expression rather than a map counts as not setting it.
#
# It guards against drift by people working in good faith, not against
# someone set on getting past it: an install spelled through a variable, or
# a line that names the helper in a trailing comment, isn't caught. Review is
# the control for those.
#
# ALLOWLIST below holds `<file> <job> <step>` triples (job `-` for an action)
# whose findings are skipped. It is empty.
#
# Usage:
#   scripts/check-tsuku-install-token.sh           every workflow and action
#   scripts/check-tsuku-install-token.sh FILE...   these files only (a file
#                                                  named action.y*ml is read
#                                                  as a composite action)
#
# CHECK_TSUKU_INSTALL_TOKEN_ROOT points the run at another tree; it is for
# tests.
#
# Requires mikefarah yq v4 (to read the YAML) and jq.
#
# Exit codes:
#   0  no finding
#   1  one or more findings, each printed as above
#   2  yq or jq is missing, or a file could not be read
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

ALLOWLIST=(
)

ROOT=${CHECK_TSUKU_INSTALL_TOKEN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
# The two files allowed to use setup-tsuku, space-separated.
ACTION_FILES=".github/actions/setup-suites/action.yml .github/actions/setup-floor-koto/action.yml"

if ! command -v yq >/dev/null 2>&1 || ! yq --version 2>/dev/null | grep -q 'version v4'; then
    echo "check-tsuku-install-token: yq (mikefarah v4) is required" >&2
    exit 2
fi
command -v jq >/dev/null 2>&1 || { echo "check-tsuku-install-token: jq is required" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-tsuku-install-token.XXXXXX") || { echo "check-tsuku-install-token: no temporary directory" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT

# One object per step: its job (`-` for an action), name, the line and text of
# its `uses:` and `run:`, the style of the `run:` scalar, and the token in
# each scope. An env that isn't a map sets no token.
# shellcheck disable=SC2016 # yq and jq expressions, not shell
STEPS_WORKFLOW='
  ((.env | select(tag == "!!map") | .GITHUB_TOKEN) // "") as $wf
  | [(.jobs // {}) | to_entries | .[] | .key as $job | .value as $j
     | select($j | tag == "!!map")
     | (($j.env | select(tag == "!!map") | .GITHUB_TOKEN) // "") as $jt
     | ($j.steps // []) | to_entries | .[] | .key as $i | .value
     | select(tag == "!!map")
     | {"job": $job, "step": (.name // .id // ("step " + (($i + 1) | tostring))),
        "uses": (.uses // ""), "uses_line": (.uses | line),
        "run": (.run // ""), "run_line": (.run | line), "run_style": (.run | style),
        "token": ((.env | select(tag == "!!map") | .GITHUB_TOKEN) // ""), "job_token": $jt, "wf_token": $wf}]'
# shellcheck disable=SC2016
STEPS_ACTION='
  [(.runs.steps // []) | to_entries | .[] | .key as $i | .value
   | select(tag == "!!map")
   | {"job": "-", "step": (.name // .id // ("step " + (($i + 1) | tostring))),
      "uses": (.uses // ""), "uses_line": (.uses | line),
      "run": (.run // ""), "run_line": (.run | line), "run_style": (.run | style),
      "token": ((.env | select(tag == "!!map") | .GITHUB_TOKEN) // ""), "job_token": "", "wf_token": ""}]'

# Findings as `<line>\t<job>\t<step>\t<reason>`.
# shellcheck disable=SC2016
FILTER='
def install_re: "(^|[^A-Za-z0-9_.-])tsuku[\"'"'"']?\\s+install($|[\\s\"'"'"';&|)])";
def helper_re: "retry-download\\.sh|retry_download";
.[]
| select(type == "object" and has("job") and has("step"))
| . as $s
| (
    (select(($s.uses | tostring | test("^tsukumogami/tsuku/\\.github/actions/setup-tsuku(@|$)")) and ($is_action_file | not))
     | "\($s.uses_line)\t\($s.job)\t\($s.step)\tsetup-tsuku used outside the setup-suites and setup-floor-koto actions; use one of them"),
    (($s.run | tostring | split("\n")) as $lines
     | (if ($s.run_style == "literal" or $s.run_style == "folded") then 1 else 0 end) as $off
     | [range(0; $lines | length) | select(($lines[.] | test("^\\s*#") | not) and ($lines[.] | test(install_re)))] as $hits
     | (
         ($hits[] | select(($lines[.] | test(helper_re)) | not)
          | "\($s.run_line + $off + .)\t\($s.job)\t\($s.step)\ttsuku install not run through retry-download.sh"),
         (select(($hits | length) > 0 and ([$s.token, $s.job_token, $s.wf_token] | map(tostring) | join("") | length) == 0)
          | "\($s.run_line + $off + $hits[0])\t\($s.job)\t\($s.step)\ttsuku install with no GITHUB_TOKEN in its step, job or workflow env")
       ))
  )'

allowed() {
    local file=$1 job=$2 step=$3 entry
    for entry in "${ALLOWLIST[@]+"${ALLOWLIST[@]}"}"; do
        [ "$entry" = "$file $job $step" ] && return 0
    done
    return 1
}

files=("$@")
if [ "$#" -eq 0 ]; then
    for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
        [ -f "$f" ] && files+=("$f")
    done
    while IFS= read -r f; do
        files+=("$f")
    done < <(find "$ROOT/.github/actions" -type f \( -name action.yml -o -name action.yaml \) 2>/dev/null | LC_ALL=C sort)
fi

rc=0
for f in "${files[@]+"${files[@]}"}"; do
    name=${f#"$ROOT"/}
    # A composite action is read by its file name, a workflow otherwise.
    case "$name" in
        action.yml | action.yaml | */action.yml | */action.yaml) expr=$STEPS_ACTION ;;
        *) expr=$STEPS_WORKFLOW ;;
    esac
    if ! yq -o=json "$expr" "$f" >"$T/steps.json" 2>"$T/err"; then
        echo "check-tsuku-install-token: could not read $name: $(head -c 300 "$T/err")" >&2
        exit 2
    fi
    is_action_file=false
    case " $ACTION_FILES " in
        *" $name "*) is_action_file=true ;;
    esac
    if ! jq -r --argjson is_action_file "$is_action_file" "$FILTER" "$T/steps.json" >"$T/found.tsv" 2>"$T/err"; then
        echo "check-tsuku-install-token: could not check $name: $(head -c 300 "$T/err")" >&2
        exit 2
    fi
    while IFS="$(printf '\t')" read -r line job step reason; do
        [ -n "$line" ] || continue
        allowed "$name" "$job" "$step" && continue
        echo "$name:$line: $reason (job $job, step \"$step\")"
        rc=1
    done <"$T/found.tsv"
done

exit "$rc"
