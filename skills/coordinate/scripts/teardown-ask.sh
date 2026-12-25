#!/usr/bin/env bash
# teardown-ask.sh -- the one question a retired unit's teardown asks niwa, and
# the answer read back (docs/designs/current/DESIGN-coordinator-teardown-question.md).
#
# Usage:
#   teardown-ask.sh --session <s> --instance <name> [--topic <t>] [--after-acts]
#       First asks niwa's removal question, `niwa reap --verdict-only --json --
#       <name>`, once at the workspace root. Each niwa call gets its own
#       TEARDOWN_ASK_SECS deadline. The answer is niwa's `niwa.verdicts/v1`
#       document, read against closed sets: one unit that names the instance
#       and was reached, a `removal_answer` of `removed`, `held` or
#       `could-not-check`, `checks` an array of objects each with a string
#       `check`, an `answer` of `held` or `could-not-check` and `paths` (an
#       array of strings), and a top-level `judgment` array of strings naming
#       all five families (`scan`, `hand`, `gate`, `session`, `liveness`). A
#       `held` or `could-not-check` answer is the ask's answer, with niwa's
#       checks printed and stored (the first 50 checks, the first 20 paths of
#       each, cleaned and capped), and `niwa cleanup` is never run. So is
#       anything that can't be read: no niwa, a deadline, a non-zero exit, no
#       document, an unknown schema or word, another instance, a unit or
#       document that isn't an object, a check with no string name, an older
#       niwa with no `judgment`, or an answer its own checks contradict. Only
#       `removed` goes on to the cleanup below, which stays a second guard.
#       The forced ask (--discard-unpushed) is the deliberate discard of work
#       the question would hold, so it doesn't ask the question.
#
#       A unit with `reached: false` is not checked yet: niwa ran out of time
#       before it looked, which says nothing about the instance. It is
#       could-not-check with the reason `not-reached`, and niwa's own
#       `out_of_time` (the check that ran out, cleaned and capped) is stored
#       and printed; with none, the line says no reason was given. With
#       `gone: true` beside it the instance was removed after niwa listed it,
#       and the reason is `already-gone`: the next teardown finds no instance
#       and closes the unit. Neither runs a cleanup, neither adds to or resets
#       the count below, and neither is ever a defect. How long an instance has
#       waited is kept by teardown-waiting.sh, under --topic's name, until an
#       answer of removed or held. A unit that doesn't say whether it was reached
#       is an answer that can't be read.
#
#       A held question answer stores the items the pass's acts read (the same
#       `losses` list a cleanup refusal gives), one per held check's
#       structured fields and never from its evidence text: a `scan` or
#       `forge` check's `items` ({repo, kind, branch?}, the repo relative to
#       the instance, e.g. `tools/app`) each become an item with niwa's kind
#       word (the closed set DC_LOSS_CLASSES in dispatch-common.sh reads it);
#       a `session` check's `sessions` become one `session` item per id. A
#       check with neither (an older niwa, or a `repository` check) becomes
#       one item with no repository, which no act touches, so the unit is
#       kept. The evidence is kept only as the item's detail.
#
#       Then runs `niwa cleanup --json --workspace <root> <name>` once, at the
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
#       --pass-id <id> names the pass the ask belongs to. A could-not-check
#       answer adds to the unit's count in the record (coord/teardown_retry/
#       <unit>.json) once per pass id, so two in one pass count once; a removed
#       or held answer resets the count; the third consecutive one is a defect
#       (exit 12, one entry). An instance niwa didn't reach leaves the count as
#       it was. Without --pass-id every ask is a pass of its own.
#
#       A defect is one `Teardown defect:` entry per unit and cause, keyed
#       `<unit>|<cause>` (coord/teardown_defect/<unit>.json holds the key and a
#       fingerprint of the answer). A later ask that gets the same answer from
#       niwa while the row stands appends nothing, acts on nothing and exits 12;
#       a changed answer goes the ordinary way and a changed cause is a new
#       defect. The one plain ask a rerun makes is how a changed answer is seen.
#
#       --discard-unpushed --dispatch <id> --path <instance path> --topic <t>
#       --archive <dir>: the forced ask, after the pass recorded its accounting
#       (coord/teardown_judgment.json, naming this instance and the repositories
#       whose unpushed commits it bundled into <dir>/bundles/<repo>.bundle).
#       It runs only when that judgment stands, every named bundle is in the
#       archive, and niwa's listing of the instance carries the dispatch id the
#       unit was sealed with while the record holds the unit's row. A lineage
#       that doesn't match exits 13 and asks niwa nothing. A forced ask that
#       leaves the unit held, or whose bundles are missing, is a defect (12).
#
# Output: one last line, `teardown-ask: removed: <why>`, `teardown-ask: held:
# <why>` or `teardown-ask: could-not-check: <why>`.
#
# Exit codes: 0 removed; 10 held; 11 could-not-check; 12 defect (a forced ask
# niwa refused or that left items, a third consecutive could-not-check, not
# counting answers that niwa didn't reach the instance or found it gone, or a
# defect already on the record for this answer); 13 the lineage doesn't match
# (nothing asked); 2 the answer could not be stored or the workspace root could
# not be found; 64 usage.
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
GIT="${GIT:-git}"
ASK_SECS="${TEARDOWN_ASK_SECS:-120}"

usage() { sed -n '/^# Usage:/,/^# Output:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }

SESSION="" INSTANCE="" AFTER=0 PASSID="" DISCARD=0 DISPATCH="" IPATH="" TOPIC="" ARCHIVE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --instance) [ $# -ge 2 ] || usage; INSTANCE="$2"; shift 2 ;;
        --after-acts) AFTER=1; shift ;;
        --pass-id) [ $# -ge 2 ] || usage; PASSID="$2"; shift 2 ;;
        --discard-unpushed) DISCARD=1; shift ;;
        --dispatch) [ $# -ge 2 ] || usage; DISPATCH="$2"; shift 2 ;;
        --path) [ $# -ge 2 ] || usage; IPATH="$2"; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; TOPIC="$2"; shift 2 ;;
        --archive) [ $# -ge 2 ] || usage; ARCHIVE="$2"; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$INSTANCE" ] || usage
# A name that could be read as a flag, or isn't plain, never reaches niwa.
grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]*$' <<<"$INSTANCE" || usage
if [ "$DISCARD" = 1 ]; then
    [ -n "$DISPATCH" ] && [ -n "$IPATH" ] && [ -n "$TOPIC" ] || usage
    case "$IPATH" in /*) ;; *) usage ;; esac
fi
[ -z "$TOPIC" ] || dc_valid_topic "$TOPIC" || usage
[ -n "$PASSID" ] || PASSID="$$-$(date +%s)-$RANDOM"
SAN=$(printf '%s' "$INSTANCE" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')

umask 077
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-ask.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

say() { printf '%s: %s\n' "$PROG" "$*"; }

ROOT=$(dc_workspace_root) || { say "no workspace root found" >&2; exit 2; }

clean() { LC_ALL=C tr -d '\000-\037\177' | cut -c1-"${1:-300}"; }
# entry <text>: one record entry. One that can't be written is said on stderr
# and changes nothing else.
entry() {
    printf '%s' "$1" | clean 1500 >"$T/entry.txt"
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/entry.txt" </dev/null >"$T/entry.out" 2>"$T/entry.err" \
        || say "no record entry: $(tail -n 1 "$T/entry.err" | clean 200)" >&2
}
fingerprint() { jq -S -c '[.answer, .reason, .losses, .checks]' "$1" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
# record_defect <cause> <answer file> <remedies>: the defect, once per unit and
# cause. Returns 1 and appends nothing when the same key is already on the
# record.
record_defect() {
    local key="$INSTANCE|$1" fp row
    fp=$(fingerprint "$2")
    if row=$("$KOTO" context get "$SESSION" "coord/teardown_defect/$SAN.json" 2>/dev/null) \
        && [ "$(jq -r '.key // ""' <<<"$row" 2>/dev/null)" = "$key" ]; then
        return 1
    fi
    jq -nc --arg k "$key" --arg f "$fp" '{key: $k, fingerprint: $f}' >"$T/defect.json"
    "$KOTO" context add "$SESSION" "coord/teardown_defect/$SAN.json" --from-file "$T/defect.json" >/dev/null 2>&1 \
        || { say "cannot store the defect row" >&2; return 1; }
    entry "$(jq -r --arg k "$key" --arg r "$3" '"Teardown defect: key \($k). the last answer from niwa for \(.instance) was \(.answer), reason [\(.reason)], quoted as data: \(.why). Remedies tried: \($r). The unit stays on disk and its row stays in the record. No question was raised."' "$2")"
    return 0
}

if [ "$DISCARD" = 1 ]; then
    # The forced ask: the pass's judgment, the archive's bundles and the lineage.
    lineage_fail() {
        entry "Teardown held: no forced ask for $INSTANCE: $1."
        say "lineage: $1"
        exit 13
    }
    case "$DISPATCH" in ''|-|invalid) lineage_fail "the sealed verdict names no dispatch id" ;; esac
    grep -Eq '^[A-Za-z0-9._:-]{1,128}$' <<<"$DISPATCH" || lineage_fail "the sealed verdict's dispatch id is not one this pass reads"
    (cd "$ROOT" && "$NIWA" list --json </dev/null) >"$T/list.json" 2>/dev/null || lineage_fail "niwa list could not be read"
    jq -e --arg n "$INSTANCE" --arg p "$IPATH" --arg d "$DISPATCH" \
        'type == "array" and any(.[]; type == "object" and .name == $n and .path == $p and (.dispatch_id // "") == $d)' "$T/list.json" >/dev/null 2>&1 \
        || lineage_fail "niwa's listing of $INSTANCE does not carry the dispatch id the unit was sealed with"
    bash "${DC_RECORD_HOLDING:-$HERE/state-holding.sh}" --read --topic "$TOPIC" --session "$SESSION" >"$T/row.json" 2>/dev/null \
        && jq -e --arg t "$TOPIC" 'type == "object" and .worker == $t' "$T/row.json" >/dev/null 2>&1 \
        || lineage_fail "the record holds no row for $TOPIC"
    if ! "$KOTO" context get "$SESSION" coord/teardown_judgment.json >"$T/judgment.json" 2>/dev/null \
        || ! jq -e --arg i "$INSTANCE" 'type == "object" and .instance == $i and (.accounted | type == "array")' "$T/judgment.json" >/dev/null 2>&1; then
        jq -nc --arg i "$INSTANCE" '{answer: "held", why: "no accounting is on the record for the instance", instance: $i, reason: "no-accounting", losses: [], checks: []}' >"$T/na.json"
        record_defect "no-accounting" "$T/na.json" "a forced ask was requested and no accounting was on the record, so none was run" || :
        say "defect: no accounting is on the record for $INSTANCE" >&2
        exit 12
    fi
    case "$ARCHIVE" in /*) ;; *) usage ;; esac
    MISSING=""
    while IFS= read -r b; do
        [ -n "$b" ] || continue
        grep -Eq '^[A-Za-z0-9_.~-]+$' <<<"$b" || { MISSING="$MISSING $b"; continue; }
        [ -s "$ARCHIVE/bundles/$b.bundle" ] && [ ! -L "$ARCHIVE/bundles/$b.bundle" ] || MISSING="$MISSING $b"
    done < <(jq -r '(.bundles // [])[]' "$T/judgment.json")
    if [ -n "$MISSING" ]; then
        jq -nc --arg i "$INSTANCE" '{answer: "held", why: "the archive holds no bundle of the unpushed commits", instance: $i, reason: "no-bundle", losses: [], checks: []}' >"$T/nb.json"
        record_defect "no-bundle" "$T/nb.json" "an accounting was made and no forced ask was run, since the archive holds no bundle of:$MISSING" || :
        say "defect: the archive holds no bundle of the unpushed commits of:$MISSING" >&2
        exit 12
    fi
fi

# Each niwa call is made once for an ask; this script doesn't run it again. The
# cleanup's stdout is the document; its stderr and status are read only as the
# reason a document is missing.
# shellcheck disable=SC2329 # run through dc_with_deadline's "$@"
ask() { (cd "$ROOT" && "$NIWA" cleanup --json --workspace "$ROOT" ${FLAG[@]+"${FLAG[@]}"} "$INSTANCE" </dev/null >"$T/out" 2>"$T/err"); }
# The removal question comes first on a plain ask. It is an argument list, the
# name after `--`, and its status is read before its document is. `niwa reap`
# takes no --workspace flag, so it finds the workspace from its working
# directory, the root.
# shellcheck disable=SC2329 # run through dc_with_deadline's "$@"
question() { (cd "$ROOT" && "$NIWA" reap --verdict-only --json -- "$INSTANCE" </dev/null >"$T/qout" 2>"$T/qerr"); }
# qanswer: one object from niwa's document, {answer, why, checks}, with
# `reached` when niwa said so and a `reason` when it is false. Every string it
# keeps loses its control characters and is capped.
qanswer() {
    jq -c --arg n "$INSTANCE" --argjson rc "$1" '
        def clean: tostring | gsub("[[:cntrl:]]"; "") | .[0:300];
        def cnc($w): {answer: "could-not-check", why: $w, checks: []};
        def fams: ["scan", "hand", "gate", "session", "liveness"];
        # A cap that cuts, or a field of a shape not read, drops something the
        # held items would have named: truncated says so.
        def bad_paths: (.paths // []) | if type != "array" then true else length > 20 end;
        def bad_items: (.items // []) | if type != "array" then true else (length > 50 or any(.[]; type != "object")) end;
        def bad_sessions: (.sessions // []) | if type != "array" then true else (length > 20 or any(.[]; type != "string")) end;
        def shown: .[0:50] | map({check: (.check | clean), answer: .answer, evidence: ((.evidence // "") | if type == "string" then clean else "" end),
            paths: ((.paths // []) | if type == "array" then (.[0:20] | map(clean)) else [] end),
            items: ((.items // []) | if type == "array" then (.[0:50] | map(select(type == "object") | {repo: ((.repo // "") | clean), kind: ((.kind // "") | clean), branch: ((.branch // "") | clean)})) else [] end),
            sessions: ((.sessions // []) | if type == "array" then (.[0:20] | map(select(type == "string") | clean)) else [] end)});
        if $rc != 0 then cnc("niwa exited \($rc) on the removal question")
        elif type != "object" then cnc("niwa printed no JSON object for the removal question")
        elif (.schema // "") != "niwa.verdicts/v1" then cnc("niwa printed a schema this pass does not read for the removal question")
        elif ((.units | type) != "array") or ((.units | length) != 1) then cnc("niwa did not answer for exactly one unit")
        elif (.units[0] | type) != "object" then cnc("niwa printed a unit this pass does not read")
        else .units[0] as $u
            | if $u.instance != $n then cnc("niwa answered for another instance")
            elif $u.reached == false and $u.gone == true then
                cnc("niwa found the instance already gone; a later teardown closes the unit") + {reason: "already-gone", reached: false}
            elif $u.reached == false then
                ($u.out_of_time | if type == "string" then clean else "" end) as $w
                | cnc("not checked yet: niwa did not reach the instance: \(if $w == "" then "no reason given" else "\($w) ran out of time" end)")
                    + {reason: "not-reached", reached: false} + (if $w == "" then {} else {out_of_time: $w} end)
            elif $u.reached != true then cnc("niwa did not say whether it reached the instance")
            elif ((.judgment | type) != "array") or (.judgment | any(type != "string")) or ((fams - .judgment | length) != 0) then cnc("niwa names no judgment of all five families (an older niwa)")
            elif (($u.removal_answer // "") | IN("removed", "held", "could-not-check") | not) then cnc("niwa printed an answer word this pass does not read")
            elif (($u.checks // []) | type) != "array" then cnc("niwa printed checks this pass does not read")
            elif (($u.checks // []) | any((type != "object") or ((.check | type) != "string") or ((.answer // "") | IN("held", "could-not-check") | not))) then cnc("niwa printed a check this pass does not read")
            else ($u.checks // []) as $c
                | if $u.removal_answer == "removed" then
                    (if ($c | length) > 0 then cnc("niwa said removed beside named checks")
                    else {answer: "removed", why: "niwa answered removable", checks: [], reached: true} end)
                elif $u.removal_answer == "held" and (($c | any(.answer == "held")) | not) then cnc("niwa said held and names no held check")
                else {answer: $u.removal_answer, why: "niwa kept the instance: \($c | length) check(s) named", checks: ($c | shown), reached: true,
                    truncated: ((($c | length) > 50) or ($c | any(bad_paths or bad_items or bad_sessions)))} end
            end
        end' "$T/qout" 2>/dev/null
}
QSTOP=0
if [ "$DISCARD" = 0 ]; then
    dc_with_deadline "$ASK_SECS" question
    QRC=$?
    qanswer "$QRC" >"$T/qverdict" || : >"$T/qverdict"
    if [ ! -s "$T/qverdict" ]; then
        if [ ! -s "$T/qout" ]; then
            printf '%s\n' "$(jq -nc --arg w "niwa printed nothing for the removal question (status $QRC): $(tail -n 1 "$T/qerr" 2>/dev/null | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" '{answer: "could-not-check", why: $w, checks: []}')" >"$T/qverdict"
        else
            printf '%s\n' '{"answer":"could-not-check","why":"niwa printed no JSON object for the removal question","checks":[]}' >"$T/qverdict"
        fi
    fi
    if [ "$(jq -r '.answer' "$T/qverdict")" != removed ]; then
        QSTOP=1
        # The held items the acts (teardown-act.sh) and the accounting read,
        # from niwa's structured fields only; see the header. "removal-question",
        # "not-reached" and "already-gone" are shirabe's own reasons, not words
        # read from niwa (a cleanup record's outcome can be already-gone too).
        jq -c --arg i "$INSTANCE" '
            def detail: if (.evidence // "") != "" then .evidence else "\(.answer): \(.paths | join(", "))" end;
            def items:
                . as $c | detail as $d
                | if ($c.items | length) > 0 then ($c.items | map({repo, kind, detail: $d} + (if .branch != "" then {branch} else {} end)))
                  elif ($c.sessions | length) > 0 then ($c.sessions | map({repo: "", kind: "session", session: ., detail: $d}))
                  else [{repo: "", kind: $c.check, detail: $d}] end;
            {answer: .answer, why: .why, instance: $i, schema: "niwa.verdicts/v1", reason: (.reason // "removal-question"),
             losses: (if .answer == "held" then ((.checks | map(select(.answer == "held") | items) | add // [])
                 + (if (.truncated // false) then [{repo: "", kind: "truncated", detail: "niwa named more than this pass keeps, so the list is incomplete"}] else [] end)) else [] end),
             checks: .checks}
            + (if .reached == false then {reached: false} else {} end)
            + (if .out_of_time then {out_of_time} else {} end)' "$T/qverdict" >"$T/answer.json"
        ANSWER=$(jq -r '.answer' "$T/answer.json")
        WHY=$(jq -r '.why' "$T/answer.json")
        jq -r '.checks[] | "  check \(.check): \(.answer): \(.paths | join(", "))"' "$T/answer.json" | while IFS= read -r line; do say "$line"; done
    fi
fi

FLAG=()
[ "$DISCARD" = 1 ] && FLAG=(--discard-unpushed)
if [ "$QSTOP" = 0 ]; then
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
fi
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

# waiting <note|clear> [...]: the instance's entry among those niwa hasn't
# checked yet. A note that fails loses time it has waited, and a clear that
# fails leaves the instance named; either is said and changes no answer.
waiting() {
    local mode=$1; shift
    if ! KOTO="$KOTO" bash "$HERE/teardown-waiting.sh" "$mode" --session "$SESSION" --instance "$INSTANCE" "$@" </dev/null 2>"$T/wait.err"; then
        say "the record of the wait was not updated ($mode): $(tail -n 1 "$T/wait.err" | clean 200)" >&2
    elif [ -s "$T/wait.err" ]; then
        say "$(tail -n 1 "$T/wait.err" | clean 200)" >&2
    fi
}
# What the question said about reaching the instance. One it didn't reach ends
# the ask here, before the counts and the defects: nothing was learned about
# the instance, so neither is touched.
if [ "$DISCARD" = 0 ]; then
    case "$(jq -r '.reason // (if .reached == true and .answer != "could-not-check" then "checked" else "" end)' "$T/qverdict")" in
        not-reached)
            waiting note --topic "$TOPIC" --out-of-time "$(jq -r '.out_of_time // ""' "$T/qverdict")"
            say "$ANSWER: $WHY"
            exit 11 ;;
        already-gone)
            # A wait it has stays until the teardown that confirms it is gone.
            # It starts none: nothing is left there for niwa to check.
            say "$ANSWER: $WHY"
            exit 11 ;;
        checked) waiting clear ;;
    esac
fi

# The counts and the defects. A defect already on the record for this very
# answer ends the ask there with nothing appended; a could-not-check adds to
# the unit's count once per pass and a removed or held answer resets it.
if [ "$ANSWER" != removed ] && [ "$DISCARD" = 0 ] && [ "$AFTER" = 0 ] \
    && DROW=$("$KOTO" context get "$SESSION" "coord/teardown_defect/$SAN.json" 2>/dev/null) \
    && [ "$(jq -r '.fingerprint // ""' <<<"$DROW" 2>/dev/null)" = "$(fingerprint "$T/answer.json")" ]; then
    say "defect: $(jq -r '.key' <<<"$DROW" | clean 300) is already on the record for this answer"
    exit 12
fi
CNT=0
"$KOTO" context get "$SESSION" "coord/teardown_retry/$SAN.json" >"$T/retry.json" 2>/dev/null || : >"$T/retry.json"
CNT=$(jq -r '.count // 0' "$T/retry.json" 2>/dev/null) || CNT=0
LASTP=$(jq -r '.pass // ""' "$T/retry.json" 2>/dev/null) || LASTP=""
case "$CNT" in ''|*[!0-9]*) CNT=0 ;; esac
if [ "$ANSWER" = could-not-check ]; then
    [ "$LASTP" = "$PASSID" ] || CNT=$((CNT + 1))
else
    CNT=0
fi
jq -nc --argjson c "$CNT" --arg p "$PASSID" '{count: $c, pass: $p}' >"$T/retry.new"
"$KOTO" context add "$SESSION" "coord/teardown_retry/$SAN.json" --from-file "$T/retry.new" >/dev/null 2>&1 \
    || say "cannot store the could-not-check count" >&2

say "$ANSWER: $WHY"
case "$ANSWER" in
    removed) exit 0 ;;
    held)
        if [ "$DISCARD" = 1 ]; then
            record_defect "forced:$(jq -r '.reason // "held"' "$T/answer.json")" "$T/answer.json" "the accounting and the forced ask with --discard-unpushed" || :
            exit 12
        fi
        exit 10 ;;
    *)
        if [ "$CNT" -ge 3 ]; then
            record_defect "could-not-check:$(jq -r '.reason // ""' "$T/answer.json")" "$T/answer.json" "$CNT asks in a row came back could-not-check" || :
            say "defect: the third consecutive could-not-check"
            exit 12
        fi
        exit 11 ;;
esac
