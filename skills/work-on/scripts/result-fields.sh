#!/usr/bin/env bash
# result-fields.sh -- for /work-on: may the run's result fields go to its
# terminal?
#
# A root run reaches `done` or `done_already_complete` through
# `result_report`, which takes the leg result's fields as evidence (koto
# refuses a submission that leaves out `outcome`, `step` or `reason`), and
# `result_check`, whose `result_fields` gate runs this. koto has no length
# cap on a string field and resolves an absent result key to empty without
# refusing the terminal tick, so the caps and the pull request rule are
# checked here, after the evidence is in context and before the terminal
# resolves its `result:` map from it.
#
# It reads these context keys of the session:
#   result_route    `done` or `already_complete`, written by the edge that
#                   sent the run to its end: into closing_check, in front of
#                   result_report, or straight into result_report on a run
#                   opened before closing_check existed
#   result_outcome  `pr_ready` (route done) or `already_complete` (route
#                   already_complete)
#   result_step     1 to 120 characters
#   result_reason   1 to 500 characters
#   result_artifact 0 to 300 characters
#   result_record   0 to 300 characters
#   pr_url          a pull request URL, required on route done: a root run
#                   that reaches done opened one at pr_creation
# Characters are counted as Unicode code points.
#
# Usage: result-fields.sh check --session <koto-session-name>
#
# Exit codes:
#   0  every field holds and the route is done
#   3  every field holds and the route is already_complete
#   1  a field breaks a rule; one `::koto-finding::` line per broken rule,
#      rule ids `result-fields/<rule>`
#   2  a context read failed or the arguments are wrong
#
# Bash 3.2; needs jq.
set -uo pipefail

PROG=result-fields
KOTO="${KOTO:-koto}"

STEP_MAX=120
REASON_MAX=500
ARTIFACT_MAX=300
RECORD_MAX=300

usage() { printf 'usage: %s check --session <koto-session-name>\n' "$PROG" >&2; exit 2; }

[ "${1:-}" = check ] || usage
shift
SESSION=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
command -v jq >/dev/null || { printf '%s: jq is required\n' "$PROG" >&2; exit 2; }

# get <key>: the key's value, empty when the key is not set; exit 2 on any
# other failure to read it.
get() {
    if ! "$KOTO" context exists "$SESSION" "$1" >/dev/null 2>&1; then
        printf ''
        return 0
    fi
    "$KOTO" context get "$SESSION" "$1" || {
        printf '%s: cannot read context key %s\n' "$PROG" "$1" >&2
        exit 2
    }
}

ROUTE=$(get result_route) || exit 2
OUTCOME=$(get result_outcome) || exit 2
STEP=$(get result_step) || exit 2
REASON=$(get result_reason) || exit 2
ARTIFACT=$(get result_artifact) || exit 2
RECORD=$(get result_record) || exit 2
PR=$(get pr_url) || exit 2

BROKEN=0
finding() { # finding <rule> <message>
    BROKEN=1
    jq -cn --arg r "result-fields/$1" --arg m "$2" \
        '"::koto-finding::" + ({rule_id: $r, level: "error", message: $m} | tojson)' -r
}
chars() { printf '%s' "$1" | jq -Rs 'length'; }

# capped <field> <value> <min> <max>
capped() {
    local n
    n=$(chars "$2")
    if [ "$n" -lt "$3" ]; then
        finding "$1-missing" "result field $1 is empty; submit it at result_report"
    elif [ "$n" -gt "$4" ]; then
        finding "$1-too-long" "result field $1 is $n characters; the cap is $4"
    fi
}

capped step "$STEP" 1 "$STEP_MAX"
capped reason "$REASON" 1 "$REASON_MAX"
capped artifact "$ARTIFACT" 0 "$ARTIFACT_MAX"
capped record "$RECORD" 0 "$RECORD_MAX"

case "$ROUTE" in
    done)
        [ "$OUTCOME" = pr_ready ] ||
            finding outcome-route "outcome is [$OUTCOME]; a run that opened its pull request reports pr_ready"
        grep -Eq '^https://[^[:space:]/]+/[^[:space:]/]+/[^[:space:]/]+/pull/[1-9][0-9]*$' <<<"$PR" ||
            finding pr-missing "no pull request URL in pr_url; a run that opened a pull request reports it"
        ;;
    already_complete)
        [ "$OUTCOME" = already_complete ] ||
            finding outcome-route "outcome is [$OUTCOME]; a run that found the issue already complete reports already_complete"
        ;;
    *)
        finding route-unknown "result_route is [$ROUTE]; only the edges that send a run to its end write it, \`done\` or \`already_complete\`"
        ;;
esac

[ "$BROKEN" = 0 ] || exit 1
[ "$ROUTE" = done ] && exit 0
exit 3
