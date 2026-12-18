#!/usr/bin/env bash
# teardown-ask.sh -- the one question a retired unit's teardown asks niwa, and
# the answer read back (docs/designs/DESIGN-coordinator-teardown-question.md).
#
# Usage:
#   teardown-ask.sh --session <s> --instance <name> [--after-acts]
#       Runs `niwa cleanup --json --workspace <root> <name>` once, at the
#       workspace root, with stdin from /dev/null and a deadline, parses the
#       document with jq, stores the parsed answer in the session's context key
#       coord/teardown_answer.json, and answers by exit code. The name is
#       checked before the command is built (a plain name, never starting with
#       `-`), and the command is an argument list, never a shell string.
#
#       The answer is read from three things in niwa's output and nothing
#       else: `schema` (`niwa.cleanup/v1` or `niwa.refusal/v1`),
#       `removal_answer` (`removed`, `held` or `could-not-check`) and the item
#       lists (`losses` for held work, `checks` for what couldn't run). Output
#       that isn't a JSON object, a schema not named here, an answer word not
#       named here, a success document that doesn't say removed, a refusal that
#       says removed, or a niwa that exits non-zero beside a success document,
#       is could-not-check: the unit is left as it was and asked again later.
#       niwa's words are data: shown only in the stored document and the
#       reason, after control characters are removed and a length cap.
#
#       One refusal is read as removed: `cleanup-incomplete` whose records show
#       the instance `removed` or `already-gone` and the session record
#       `failed` (kept for a later `niwa reap`), with no other record failed.
#       niwa removed the instance; the session record is reap's. A
#       `cleanup-incomplete` whose instance record failed is what its
#       removal_answer says.
#
#       --after-acts marks the ask that follows teardown-act.sh: a held answer
#       to it is put on the record as still held after the acts. Nothing else
#       differs, and the pass never makes a third ask.
#
# Output: one last line, `teardown-ask: removed: <why>`, `teardown-ask: held:
# <why>` or `teardown-ask: could-not-check: <why>`.
#
# Exit codes: 0 removed; 10 held; 11 could-not-check; 12 defect (a still-held
# unit past its remedies, or a third consecutive could-not-check; the counts
# live in the record, which later steps add, so nothing returns it yet); 2 the
# answer could not be stored or the workspace root could not be found; 64
# usage.
#
# Environment: NIWA and KOTO name the tools (tests); TEARDOWN_ASK_SECS (niwa's
# bound, default 120). bash 3.2.
set -uo pipefail

PROG=teardown-ask
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"
NIWA="${NIWA:-niwa}"
ASK_SECS="${TEARDOWN_ASK_SECS:-120}"

usage() { sed -n '/^# Usage:/,/^# Output:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }

SESSION="" INSTANCE="" AFTER=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --instance) [ $# -ge 2 ] || usage; INSTANCE="$2"; shift 2 ;;
        --after-acts) AFTER=1; shift ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$INSTANCE" ] || usage
# A name that could be read as a flag, or isn't plain, never reaches niwa.
grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]*$' <<<"$INSTANCE" || usage

umask 077
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-ask.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

say() { printf '%s: %s\n' "$PROG" "$*"; }

ROOT=$(dc_workspace_root) || { say "no workspace root found" >&2; exit 2; }

# niwa is run at the root, once, and never retried here. Its stdout is the
# document; its stderr and status are read only as the reason a document is
# missing.
# shellcheck disable=SC2329 # run through dc_with_deadline's "$@"
ask() { (cd "$ROOT" && "$NIWA" cleanup --json --workspace "$ROOT" "$INSTANCE" </dev/null >"$T/out" 2>"$T/err"); }
dc_with_deadline "$ASK_SECS" ask
NRC=$?

# One jq program reads the answer. Every string it keeps loses its control
# characters and is capped, so a quoted name can't break the one-line result
# or the stored document. It prints one object: the answer and why.
jq -c --argjson rc "$NRC" '
    def clean: tostring | gsub("[[:cntrl:]]"; "") | .[0:300];
    def verdict($a; $w): {answer: $a, why: $w};
    def rec($n): ((.records // []) | if type == "array" then map(select(type == "object" and .name == $n)) else [] end);
    def partial:
        (.reason // "") == "cleanup-incomplete"
        and ((rec("instance") | map(.outcome) | any(. == "removed" or . == "already-gone")))
        and ((rec("session-record") | map(.outcome) | any(. == "failed")))
        and (((.records // []) | map(select(type == "object" and .name != "session-record" and .outcome == "failed")) | length) == 0);
    if type != "object" then verdict("could-not-check"; "niwa printed no JSON object")
    elif (.schema // "") != "niwa.cleanup/v1" and (.schema // "") != "niwa.refusal/v1" then verdict("could-not-check"; "niwa printed a schema this pass does not read")
    elif ((.removal_answer // "") | IN("removed", "held", "could-not-check") | not) then verdict("could-not-check"; "niwa printed an answer word this pass does not read")
    elif .schema == "niwa.cleanup/v1" then
        if .removal_answer != "removed" then verdict("could-not-check"; "a success document that does not say removed")
        elif $rc != 0 then verdict("could-not-check"; "a success document beside exit status \($rc)")
        else verdict("removed"; "niwa cleaned up the instance") end
    elif partial then verdict("removed"; "niwa removed the instance; its session record is kept for niwa reap")
    elif .removal_answer == "removed" then verdict("could-not-check"; "a refusal that says removed")
    else verdict(.removal_answer; "niwa kept the instance: \((.reason // "no reason") | clean)") end' "$T/out" >"$T/verdict" 2>/dev/null
if [ ! -s "$T/verdict" ]; then
    # Not JSON at all: jq printed nothing.
    printf '%s\n' '{"answer":"could-not-check","why":"niwa printed no JSON object"}' >"$T/verdict"
fi
ANSWER=$(jq -r '.answer' "$T/verdict")
WHY=$(jq -r '.why' "$T/verdict")
# No output and a non-zero status is worth saying in the reason.
if [ "$ANSWER" = could-not-check ] && [ ! -s "$T/out" ]; then
    WHY="niwa printed nothing (status $NRC): $(tail -n 1 "$T/err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)"
fi

# What is stored: the answer, its reason and the item lists as niwa gave them,
# cleaned, with the instance asked about. The raw output is not stored.
jq -c --arg a "$ANSWER" --arg w "$WHY" --arg i "$INSTANCE" '
    def clean: tostring | gsub("[[:cntrl:]]"; "") | .[0:300];
    def list($k): ((if type == "object" then .[$k] else null end) // []) | if type == "array" then map(if type == "object" then with_entries(.value |= (if type == "string" then clean else . end)) else clean end) else [] end;
    {answer: $a, why: $w, instance: $i,
     schema: (if type == "object" then ((.schema // "") | clean) else "" end),
     reason: (if type == "object" then ((.reason // "") | clean) else "" end),
     losses: list("losses"), checks: list("checks")}' "$T/out" >"$T/answer.json" 2>/dev/null \
    || : >"$T/answer.json"
[ -s "$T/answer.json" ] \
    || jq -nc --arg a "$ANSWER" --arg w "$WHY" --arg i "$INSTANCE" '{answer: $a, why: $w, instance: $i, schema: "", reason: "", losses: [], checks: []}' >"$T/answer.json"
"$KOTO" context add "$SESSION" coord/teardown_answer.json --from-file "$T/answer.json" >/dev/null 2>"$T/koto.err" \
    || { say "cannot store the answer: $(tail -n 1 "$T/koto.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2; exit 2; }

# A held answer is put on the record, once per ask, naming each item niwa
# held the instance for (repository, kind and niwa's own detail, which is
# where a commit is named). The words are niwa's, already cleaned and capped
# in the stored answer; they are data in the entry, and nobody is asked. An
# entry that can't be written doesn't change the answer: the stored document
# still says held.
if [ "$ANSWER" = held ]; then
    jq -r --arg i "$INSTANCE" --argjson after "$AFTER" '
        def item: [(.repo // ""), (.kind // ""), (.detail // ""), (.evidence // "")] | map(select(. != "")) | join(" ");
        "Teardown held: niwa kept the instance \($i)\(if $after == 1 then " again after the acts" else "" end) and named \(.losses | length) held item(s): "
        + (if (.losses | length) == 0 then "none listed" else (.losses | map(item) | join("; ")) end)
        + ". The unit stays live and its row stays in the record. No question was raised."' "$T/answer.json" | cut -c1-1500 >"$T/held.entry"
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/held.entry" </dev/null >"$T/held.out" 2>"$T/held.err" \
        || say "no record entry for the held answer: $(tail -n 1 "$T/held.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2
fi

say "$ANSWER: $WHY"
case "$ANSWER" in
    removed) exit 0 ;;
    held) exit 10 ;;
    *) exit 11 ;;
esac
