#!/usr/bin/env bash
# skill-result.sh -- may a skill session's leg result go to its terminal?
#
# /explore, /decision and /release answer a coordinator's request leg from a
# session of koto-templates/skill-session.md (shirabe#2680). Before its close
# the skill writes the result as context keys, through `skill-session.sh close
# <session> done|abandoned --outcome ... [--artifact ...] [--version ...]
# [--reason ...]`, and this script is the template's `leg_result_fields` gate on
# both close edges: a non-zero exit matches no edge, so koto refuses the close
# and the session stays open. koto's `required` is per state and field, and the
# three skills share one template, so their rules are checked here.
#
# It reads these context keys of the session:
#   session/leg      <request>:<leg>, written by `skill-session.sh open
#                    --koto-leg`; the leg name is the skill whose rules apply
#   result/close     done or abandoned, written by `skill-session.sh close`
#   result/outcome   the skill's terminal outcome (vocabulary below)
#   result/artifact  the document the run wrote, 0 to 300 characters
#   result/version   the version the run published, 0 to 64 characters
#   result/reason    one sentence on why the run ended there, 0 to 500
# Characters are counted as Unicode code points.
#
# The rules, under a leg:
#   explore   outcome spike-report, rejection-record or comp (artifact
#             required); file-an-issue, deferred, execute or decision.
#             Closes done. version must be empty.
#   decision  outcome confirmed or assumed, the decision report's status,
#             with the report as the artifact (required); abandoned, which
#             closes abandoned. version must be empty.
#   release   outcome published (version required), dry-run, skill-only,
#             failed or running (the workflow timed out still running),
#             which close done; abandoned, which closes abandoned.
#             artifact must be empty.
# With no leg the outcome rules don't apply: a run with no leg and no result
# keys closes as it always did. The length caps and the version grammar
# apply to any field that is set, leg or not.
#
# Usage: skill-result.sh check --session <koto-session-name>
#
# Exit codes:
#   0  the result may go to the terminal
#   1  a field breaks a rule; one `::koto-finding::` line per broken rule,
#      rule ids `skill-result/<rule>`
#   2  a context read failed or the arguments are wrong
#
# Bash 3.2; needs jq.
set -uo pipefail

PROG=skill-result
KOTO="${KOTO:-koto}"

ARTIFACT_MAX=300
VERSION_MAX=64
REASON_MAX=500
RE_VERSION='^v?[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.+-]*)?$'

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

# get <key>: the key's value, empty when the key is not set. `context exists`
# exits 1 for an absent key; any other failure is a read that failed, exit 2.
get() {
    local rc=0 out
    "$KOTO" context exists "$SESSION" "$1" >/dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) printf '%s: cannot tell whether context key %s exists\n' "$PROG" "$1" >&2; exit 2 ;;
    esac
    out=$("$KOTO" context get "$SESSION" "$1" && printf '.') || {
        printf '%s: cannot read context key %s\n' "$PROG" "$1" >&2
        exit 2
    }
    printf '%s' "${out%.}"
}

# get runs in a command substitution, so its exit 2 ends only that subshell:
# each read passes the failure on itself.
LEG=$(get session/leg) || exit 2
CLOSE=$(get result/close) || exit 2
OUTCOME=$(get result/outcome) || exit 2
ARTIFACT=$(get result/artifact) || exit 2
VERSION=$(get result/version) || exit 2
REASON=$(get result/reason) || exit 2

BROKEN=0
finding() { # finding <rule> <message>
    BROKEN=1
    jq -cn --arg r "skill-result/$1" --arg m "$2" \
        '"::koto-finding::" + ({rule_id: $r, level: "error", message: $m} | tojson)' -r
}
chars() { printf '%s' "$1" | jq -Rs 'length'; }
capped() { # capped <field> <value> <max>
    local n
    n=$(chars "$2")
    [ "$n" -le "$3" ] || finding "$1-too-long" "result field $1 is $n characters; the cap is $3"
}
need() { # need <field> <value> <outcome>
    [ -n "$2" ] || finding "$1-missing" "outcome $3 needs $1; pass --$1 to skill-session.sh close"
}
empty() { # empty <field> <value> <skill>
    [ -z "$2" ] || finding "$1-outside-set" "/$3 never reports $1; leave --$1 off"
}

capped artifact "$ARTIFACT" "$ARTIFACT_MAX"
capped version "$VERSION" "$VERSION_MAX"
capped reason "$REASON" "$REASON_MAX"
if [ -n "$VERSION" ] && ! [[ $VERSION =~ $RE_VERSION ]]; then
    finding version-grammar "version [$VERSION] is not a release version such as v1.2.3"
fi

if [ -n "$LEG" ]; then
    SKILL=${LEG##*:}
    WANT_CLOSE=done
    case "$SKILL:$OUTCOME" in
        explore:spike-report|explore:rejection-record|explore:comp)
            need artifact "$ARTIFACT" "$OUTCOME" ;;
        explore:file-an-issue|explore:deferred|explore:execute|explore:decision) ;;
        decision:confirmed|decision:assumed)
            need artifact "$ARTIFACT" "$OUTCOME" ;;
        decision:abandoned|release:abandoned)
            WANT_CLOSE=abandoned ;;
        release:published)
            need version "$VERSION" "$OUTCOME" ;;
        release:dry-run|release:skill-only|release:failed|release:running) ;;
        explore:|decision:|release:)
            finding outcome-missing "a session answering leg $LEG reports an outcome; pass --outcome to skill-session.sh close" ;;
        explore:*|decision:*|release:*)
            finding outcome-unknown "outcome [$OUTCOME] is not one /$SKILL reports" ;;
        *)
            finding leg-unknown "leg [$LEG] names no skill that answers a leg from this template" ;;
    esac
    case "$SKILL" in
        explore|decision) empty version "$VERSION" "$SKILL" ;;
        release) empty artifact "$ARTIFACT" "$SKILL" ;;
    esac
    if [ -n "$OUTCOME" ] && [ "$CLOSE" != "$WANT_CLOSE" ]; then
        finding close-mismatch "outcome $OUTCOME closes $WANT_CLOSE, not [$CLOSE]"
    fi
fi

[ "$BROKEN" = 0 ] || exit 1
exit 0
