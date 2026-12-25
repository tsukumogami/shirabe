#!/usr/bin/env bash
# standing-provenance.sh -- the facts of one cited koto decision, read and
# never written (docs/designs/DESIGN-coordinator-standing-rule-provenance.md,
# as amended by docs/designs/DESIGN-decision-escalation-ladder.md).
#
# A standing rule row whose Source is `decision` cites a decision koto
# recorded, by session name and 12-digit id. This prints what rule_class and
# the --rules view need to know about it, as one JSON object:
#
#   session, id   the two arguments, as given
#   status        koto's: in-effect, reversed or refused
#   decider       {kind} plus, for a session decider, its `session`, and for
#                 a person, the `entering` session and the `surface`
#                 (terminal, forge, relay or program)
#   time          the decision's time, as koto recorded it
#   reading       koto's `reading` of the decision, the top-level field
#                 `decisions show` prints and nothing else: `verified` for a
#                 person's answer to a prompt this host checked, `program`
#                 for one given through an app, `a remote session's answer` for one read from a store that didn't
#                 check it; koto prints none for a decision with no prompt
#                 behind it (a session's decision, a person judgment), read
#                 null. The stored decision body's fields are never read for
#                 it, since koto puts the verified reading at the top level
#                 alone
#   program, counted
#                 only for a decision koto reads `program`, an answer given
#                 through an app: the app's name, on its own word, and
#                 whether koto says the answer counts on this machine (true,
#                 false, or null when koto doesn't say). The reading is the
#                 same either way, so a reader needs both
#   governs       koto's `governs` for an `answer`: true while it is the
#                 answer in effect on its question, false once another answer
#                 governs or when koto doesn't count it; null for anything
#                 else
#   question      for an `answer`, the identity of the question it answers
#                 (`<raiser's session id>/<decision id>`, from koto's target),
#                 else null
#   standing      true only for an `answer` by person:owner whose question's
#                 stored content carries the standing mark on the question or
#                 on the option the answer chose (its text equal to that
#                 option's label); false for anything else
#   rule          for such an answer, the `rule` text the chosen option
#                 stores (shirabe question raise; at most 400 bytes, control
#                 characters stripped), the rule the owner's choice sets; null
#                 when the chosen option stores none (it sets no rule, as a
#                 "No" does) and for anything else
#   reversal      null, or for a reversed decision the winning reversal's
#                 {session, id, time, decider, standing, hop, fence}: `hop` is
#                 whether its standing path holds a supersede step, and
#                 `fence` lists each such step as {session, to, successor_id,
#                 actor, time}
#   quoted        the text koto hands on from a person or an agent:
#                 {subject, reason, link, handle, reversal_reason}, each string
#                 cut to 200 characters with control characters stripped
#
# With --writer <session>, the session whose record holds the citing row, it
# also prints, for a session decider only:
#   reason_full   the decision's whole reason, control characters stripped
#                 and nothing cut: a session's decision is cited by it
#   writer        {session, run, links}, the facts the own-run test and the
#                 leg test read (state-schema.jq's session_gap):
#                   run    the writer and every member of its run back through
#                          koto's supersede fence: from each member, the peer
#                          of its koto/links/continues/ key whose own marker
#                          (`decisions chain <peer>`'s `marker`) names that
#                          member and the session id koto lists for it
#                   links  one per koto/links/dispatched-by/ key in the
#                          writer, in key order: {session, via (the body's,
#                          `unknown` when it has none), meta (the target holds
#                          record/meta), member (it is in run), before (koto
#                          lists it created before the writer; null when
#                          either time is missing), reach (it, then each
#                          successor `decisions chain <writer>` follows forward
#                          from it with every hop confirmed), unconfirmed (the
#                          successor of the first hop koto can't confirm, or
#                          null)}
# A person decider gets neither. Without --writer neither is printed, and a
# session decider then reads unreadable: no run was read to test it against.
#
# It checks nothing itself. Whether a person's answer was given through a
# prompt the owner answered is koto's reading, and the mark is what the
# question's raiser stored, as is the chosen option's rule; rule_class
# decides a row's class from these facts and the row's What. Where the decision was entered, and whether the
# entering session had a dispatcher, isn't read: being the top coordinator
# makes no decision the owner's.
#
# Every koto call is a read: `decisions show <session> <id>`, then, for an
# answer by person:owner, `decisions content read <identity>`. Neither opens
# the harness record a prompt answer was checked against. With --writer, a
# version check comes first, scripts/assert-koto-floor.sh against the same
# koto (its `koto version`), and a koto below the plugin's koto minimum reads
# every citation unreadable, naming the floor, with no `decisions` call; and
# for a session decider, `session list`, `context list <writer> --prefix
# koto/links/continues/` and `decisions chain <peer>` per member of the run,
# `decisions chain <writer>`, `context list <writer> --prefix
# koto/links/dispatched-by/`, and per link `context get` of its key and
# `context exists <target> record/meta`. They share one 5-second deadline,
# kept with reconcile-deps.sh's rd_deadline since macOS has no timeout(1).
# koto is ${KOTO_BIN:-koto}.
#
# Usage:
#   standing-provenance.sh [--writer <session>] [--kind] <session> <id>
#   standing-provenance.sh --record <file> [--writer <session>]
#
# --kind adds the decision's own `kind` and `outcome`, as koto recorded them
# (null when either isn't a string), to the one-decision answer. The off-path
# exit (unit-prs.sh up_decision) reads it to accept only a settled judgment;
# without it the answer is as above.
#
# --record reads a record's JSON (state-read.sh's, a `standing` array) and
# prints one object keyed "<session> <id>", the facts of each distinct
# decision its Standing rows cite (state-schema.jq's rule_cite), read one by
# one as above, each with the --writer given. The version check runs once,
# before the first read, and a koto below the floor answers every citation
# unreadable with no read. Each read is kept apart: a line that isn't one JSON object
# for the decision asked about is replaced by the unreadable answer for it,
# so one bad read leaves its own rows unreadable and no other. A record with
# no `decision` Source makes no koto call and prints {}. It exits 1 when the
# file isn't a JSON object or jq is missing, with nothing on stdout.
#
# Exit codes: 0 with the object printed, and that includes every failure to
# read: an argument outside the session-name or id grammar (no koto call is
# made), a koto below the floor, a koto call that exits non-zero or passes
# the deadline, a body that
# doesn't parse, lacks a status or reads koto's own `unreadable`, and an owner's
# answer whose question's content can't be read or isn't a JSON object, prints
# {session, id, status: "unreadable", why}, since unreadable is an answer,
# not an error. 64 for a wrong argument count, or a --writer that isn't a
# koto session name.
#
# stdout is the answer alone. stderr carries koto's and jq's own diagnostics,
# untouched, for whoever reads it.
#
# Requires: bash 3.2+, jq, koto, mkfifo, pkill.
set -uo pipefail
PROG=standing-provenance

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'
RE_ID='^[0-9]{12}$'
RE_IDENTITY='^[A-Za-z0-9][A-Za-z0-9._-]{0,127}/[0-9]{12}$'
DEADLINE=5
usage() {
    echo "usage: $PROG [--writer <session>] [--kind] <session> <id> | --record <file> [--writer <session>]" >&2
    exit 64
}
# The arguments: --writer and --record at most once each, and either --record
# with no other argument or exactly two. bash 3.2 can't expand an empty array
# under set -u, so the two arguments are kept by count.
WRITER='' HAS_WRITER=0 RECORD='' HAS_RECORD=0 NPOS=0 A1='' A2='' HAS_KIND=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --kind) [ "$HAS_KIND" = 0 ] || usage; HAS_KIND=1; shift ;;
        --writer) [ "$#" -ge 2 ] && [ "$HAS_WRITER" = 0 ] || usage; HAS_WRITER=1; WRITER=$2; shift 2 ;;
        --record) [ "$#" -ge 2 ] && [ "$HAS_RECORD" = 0 ] || usage; HAS_RECORD=1; RECORD=$2; shift 2 ;;
        *) NPOS=$((NPOS + 1))
           case "$NPOS" in 1) A1=$1 ;; 2) A2=$1 ;; esac
           shift ;;
    esac
done
if [ "$HAS_RECORD" = 1 ]; then [ "$NPOS" = 0 ] && [ "$HAS_KIND" = 0 ] || usage; else [ "$NPOS" = 2 ] || usage; fi
if [ "$HAS_WRITER" = 1 ] && ! [[ $WRITER =~ $RE_SESSION ]]; then
    echo "$PROG: --writer takes a koto session name" >&2
    exit 64
fi

# floor_read DIR: SP_FLOOR_WHY empty when koto is at or above the plugin's
# koto minimum, else why not, naming the floor. The minimum is the one
# scripts/assert-koto-floor.sh defines; it checks the koto these reads use,
# under what is left of the deadline, with KOTO_FLOOR unset so the
# environment can't lower it. Its own message carries the version and the
# floor.
floor_read() {
    local root left rc msg
    SP_FLOOR_WHY=
    root=$(cd "$HERE/../../.." && pwd) || { SP_FLOOR_WHY="the plugin's koto minimum can't be found"; return 0; }
    left=$((DEADLINE - SECONDS))
    [ "$left" -ge 1 ] || { SP_FLOOR_WHY="koto did not answer within ${DEADLINE}s (the koto version check)"; return 0; }
    rd_deadline "$left" env -u KOTO_FLOOR KOTO_BIN="$K" bash "$root/scripts/assert-koto-floor.sh" \
        < /dev/null > "$1/floor.out" 2> "$1/floor.err"
    rc=$?
    [ "$rc" = 0 ] && return 0
    [ "$rc" = 124 ] && { SP_FLOOR_WHY="koto did not answer within ${DEADLINE}s (the koto version check)"; return 0; }
    msg=$(sed -n 's/^assert-koto-floor: //p' "$1/floor.err" | head -1 | tr -d '[:cntrl:]' | cut -c1-200)
    SP_FLOOR_WHY="koto doesn't meet the plugin's koto minimum, which a decision citation needs (scripts/assert-koto-floor.sh: ${msg:-it exited $rc})"
}

# ---- --record: every decision a record's Standing rows cite --------------------
if [ "$HAS_RECORD" = 1 ]; then
    command -v jq > /dev/null || { echo "$PROG: jq is missing" >&2; exit 1; }
    jq -e 'type == "object"' "$RECORD" > /dev/null || { echo "$PROG: $RECORD is not a JSON object" >&2; exit 1; }
    R=$(mktemp -d "${TMPDIR:-/tmp}/standing-provenance.XXXXXX") || { echo "$PROG: no temporary directory could be made" >&2; exit 1; }
    trap 'rm -rf "$R"' EXIT
    jq -r '(.standing // [])[] | (.source // "") | split(" ") | select(.[0] == "decision" and length == 3) | "\(.[1]) \(.[2])"' \
        "$RECORD" > "$R/all" || { echo "$PROG: jq failed" >&2; exit 1; }
    LC_ALL=C sort -u "$R/all" > "$R/cites" || { echo "$PROG: cannot sort the cited decisions" >&2; exit 1; }
    # The version check, once, and only with a writer and a citation to read.
    SP_FLOOR_WHY=
    if [ "$HAS_WRITER" = 1 ] && [ -s "$R/cites" ]; then
        HERE=$(cd "$(dirname "$0")" && pwd) || { echo "$PROG: the script's directory can't be read" >&2; exit 1; }
        # shellcheck source=/dev/null
        . "$HERE/reconcile-deps.sh" || { echo "$PROG: reconcile-deps.sh can't be loaded" >&2; exit 1; }
        K=${KOTO_BIN:-koto}
        rd_idle "$R" || { echo "$PROG: no deadline could be set" >&2; exit 1; }
        SECONDS=0
        floor_read "$R"
    fi
    : > "$R/facts"
    while read -r s i; do
        if [ -n "$SP_FLOOR_WHY" ]; then
            jq -nc --arg s "$s" --arg i "$i" --arg w "$SP_FLOOR_WHY" '{session: $s, id: $i, status: "unreadable", why: $w}' \
                >> "$R/facts" || { echo "$PROG: jq failed" >&2; exit 1; }
            continue
        fi
        if [ "$HAS_WRITER" = 1 ]; then
            SP_FLOOR_MET=1 bash "$0" --writer "$WRITER" "$s" "$i" > "$R/one" < /dev/null
        else
            bash "$0" "$s" "$i" > "$R/one" < /dev/null
        fi
        if [ "$(wc -l < "$R/one" | tr -d ' ')" = 1 ] \
            && jq -e --arg s "$s" --arg i "$i" 'type == "object" and .session == $s and .id == $i' "$R/one" > /dev/null; then
            cat "$R/one" >> "$R/facts"
        else
            jq -nc --arg s "$s" --arg i "$i" \
                '{session: $s, id: $i, status: "unreadable", why: "standing-provenance.sh printed no answer for this decision"}' \
                >> "$R/facts" || { echo "$PROG: jq failed" >&2; exit 1; }
        fi
    done < "$R/cites"
    jq -s -c 'map({key: "\(.session) \(.id)", value: .}) | from_entries' "$R/facts" || { echo "$PROG: jq failed" >&2; exit 1; }
    exit 0
fi
SESSION=$A1
ID=$A2

# unreadable WHY -- print the unreadable answer and stop, exit 0.
unreadable() {
    if command -v jq > /dev/null; then
        jq -nc --arg s "$SESSION" --arg i "$ID" --arg w "$1" '
            def clean: explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode | .[0:200];
            {session: ($s | clean), id: ($i | clean), status: "unreadable", why: $w}'
    else
        printf '%s\n' '{"session":null,"id":null,"status":"unreadable","why":"no jq"}'
    fi
    exit 0
}

[[ $SESSION =~ $RE_SESSION ]] || unreadable "the session is not a koto session name"
[[ $ID =~ $RE_ID ]] || unreadable "the id is not 12 digits"
command -v jq > /dev/null || unreadable "no jq"

HERE=$(cd "$(dirname "$0")" && pwd) || unreadable "the script's directory can't be read"
# shellcheck source=/dev/null
. "$HERE/reconcile-deps.sh" || unreadable "reconcile-deps.sh can't be loaded"

K=${KOTO_BIN:-koto}
D=$(mktemp -d "${TMPDIR:-/tmp}/standing-provenance.XXXXXX") || unreadable "no temporary directory could be made"
trap 'rm -rf "$D"' EXIT
rd_idle "$D" || unreadable "no deadline could be set"
SECONDS=0

# kread OUT ARGS... -- koto ARGS, its stdout in OUT, under what is left of the
# deadline. Returns koto's status, 124 past the deadline.
kread() {
    local out=$1 left
    shift
    left=$((DEADLINE - SECONDS))
    [ "$left" -ge 1 ] || return 124
    rd_deadline "$left" "$K" "$@" > "$out" < /dev/null
}

# kfail RC WHAT -- the unreadable answer for a koto read that failed.
kfail() {
    [ "$1" = 124 ] && unreadable "koto did not answer within ${DEADLINE}s ($2)"
    unreadable "koto exited $1 ($2)"
}

# ---- the koto version, before any decision is read --------------------------
# --record has already checked it for its own reads (SP_FLOOR_MET).
if [ "$HAS_WRITER" = 1 ] && [ "${SP_FLOOR_MET:-}" != 1 ]; then
    floor_read "$D"
    [ -z "$SP_FLOOR_WHY" ] || unreadable "$SP_FLOOR_WHY"
fi

# ---- the decision ------------------------------------------------------------
kread "$D/show" decisions show "$SESSION" "$ID"
rc=$?
[ "$rc" = 0 ] || kfail "$rc" "decisions show"
jq -e 'type == "object"' "$D/show" > /dev/null || unreadable "decisions show printed no JSON object"
STATUS=$(jq -r '.status | if type == "string" then . else "" end' "$D/show")
case "$STATUS" in
    in-effect|reversed|refused) ;;
    "") unreadable "decisions show printed no status" ;;
    unreadable) unreadable "koto reads the decision as unreadable" ;;
    *) unreadable "decisions show printed a status this reader doesn't know" ;;
esac
jq -e --arg s "$SESSION" --arg i "$ID" '.session == $s and .id == $i and (.decision | type == "object")' \
    "$D/show" > /dev/null || unreadable "decisions show answered for another decision, or with no decision body"
if [ "$STATUS" = reversed ]; then
    jq -e '.reversed_by | type == "object" and (.session | type == "string") and (.id | type == "string")
        and ((.path // []) | type == "array")' "$D/show" > /dev/null \
        || unreadable "a reversed decision with no readable reversal"
fi

# ---- the question an owner's answer answers ----------------------------------
# Only an answer by person:owner is looked up: no other decision answers a
# question the owner was asked, so no other can carry the owner's mark.
QUESTION=
if jq -e '.decision | .kind == "answer" and .decider.kind == "person" and .decider.handle.value == "owner"' \
        "$D/show" > /dev/null; then
    QUESTION=$(jq -r '.decision.target | if type == "object" and (.id | type == "string") and (.decision | type == "string")
        then "\(.id)/\(.decision)" else "" end' "$D/show")
    [[ $QUESTION =~ $RE_IDENTITY ]] || unreadable "the owner's answer names no question koto's identity grammar holds"
    kread "$D/content" decisions content read "$QUESTION"
    rc=$?
    [ "$rc" = 0 ] || kfail "$rc" "decisions content read"
    jq -e 'type == "object"' "$D/content" > /dev/null || unreadable "the question's content is not a JSON object"
else
    echo null > "$D/content"
fi

# ---- the writer's run and its legs, for a session decider --------------------
# Read only with --writer, and only when a session decided: a person's
# decision is tested on its own evidence. Each read is koto's; any that
# fails makes the citation unreadable, since a leg test that read half the
# chain would answer for a chain it didn't see.
echo null > "$D/writer"
if [ "$HAS_WRITER" = 1 ] && jq -e '.decision.decider | .kind == "session" and (.session.value | type == "string")' \
        "$D/show" > /dev/null; then
    kread "$D/sessions" session list
    rc=$?
    [ "$rc" = 0 ] || kfail "$rc" "session list"
    jq -e 'type == "array"' "$D/sessions" > /dev/null || unreadable "session list printed no JSON array"
    jq -e --arg n "$WRITER" 'any(.[]; type == "object" and .id == $n)' "$D/sessions" > /dev/null \
        || unreadable "koto lists no session $WRITER, the writer"
    # listed NAME: whether koto lists NAME. sid NAME: the session id it lists
    # for NAME, empty when none.
    listed() { jq -e --arg n "$1" 'any(.[]; type == "object" and .id == $n)' "$D/sessions" > /dev/null; }
    sid() {
        jq -r --arg n "$1" '[.[] | select(type == "object" and .id == $n) | .session_id][0]
            | if type == "string" then . else "" end' "$D/sessions"
    }

    # The run, back through koto's supersede fence: from each member, the
    # peer of its continues link, kept only when that peer's own marker names
    # the member by name and by the session id koto lists for it. A plain
    # --continues writes no marker, so it ends the run there.
    printf '%s\n' "$WRITER" > "$D/run"
    AT=$WRITER
    AT_SID=$(sid "$WRITER")
    n=0
    while [ "$n" -lt 16 ] && [ -n "$AT_SID" ]; do
        n=$((n + 1))
        kread "$D/cont" context list "$AT" --prefix koto/links/continues/
        rc=$?
        [ "$rc" = 0 ] || kfail "$rc" "context list koto/links/continues/"
        jq -e 'type == "array"' "$D/cont" > /dev/null || unreadable "context list printed no JSON array (koto/links/continues/)"
        PRED=$(jq -r '[.[] | select(type == "string" and startswith("koto/links/continues/")) | ltrimstr("koto/links/continues/")]
            | sort | .[0] // ""' "$D/cont")
        [[ $PRED =~ $RE_SESSION ]] || break
        grep -qxF "$PRED" "$D/run" && break
        listed "$PRED" || break
        kread "$D/pchain" decisions chain "$PRED"
        rc=$?
        [ "$rc" = 0 ] || kfail "$rc" "decisions chain of the writer's predecessor"
        jq -e --arg n "$AT" --arg i "$AT_SID" '.marker | type == "object" and .successor.name == $n and .successor.id == $i' \
            "$D/pchain" > /dev/null || break
        printf '%s\n' "$PRED" >> "$D/run"
        AT=$PRED
        AT_SID=$(sid "$PRED")
    done
    jq -R . "$D/run" > "$D/run.json" || unreadable "the writer's run can't be put together"

    # The chain koto would walk from the writer now, each link with the
    # supersede hops it follows forward from it.
    kread "$D/chain" decisions chain "$WRITER"
    rc=$?
    [ "$rc" = 0 ] || kfail "$rc" "decisions chain of the writer"
    jq -e 'type == "object" and (.links | type == "array")' "$D/chain" > /dev/null \
        || unreadable "decisions chain printed no chain for the writer"

    # The writer's own dispatched-by links, as koto wrote them: each body's
    # via, and whether the target holds a coordinator's record.
    kread "$D/dby" context list "$WRITER" --prefix koto/links/dispatched-by/
    rc=$?
    [ "$rc" = 0 ] || kfail "$rc" "context list koto/links/dispatched-by/"
    jq -r 'if type == "array" then [.[] | select(type == "string" and startswith("koto/links/dispatched-by/"))] | sort | .[0:16][]
        else error("not an array") end' "$D/dby" > "$D/dby.keys" 2> /dev/null \
        || unreadable "context list printed no JSON array (koto/links/dispatched-by/)"
    : > "$D/links"
    while IFS= read -r KEY; do
        X=${KEY#koto/links/dispatched-by/}
        [[ $X =~ $RE_SESSION ]] || continue
        kread "$D/body" context get "$WRITER" "$KEY"
        rc=$?
        [ "$rc" = 0 ] || kfail "$rc" "context get of a dispatched-by link"
        META=false
        if listed "$X"; then
            kread "$D/exists" context exists "$X" record/meta
            rc=$?
            case "$rc" in
                0) META=true ;;
                1) META=false ;;
                *) kfail "$rc" "context exists record/meta" ;;
            esac
        fi
        jq -c --arg s "$X" --argjson m "$META" '{session: $s, meta: $m,
            via: (if type == "object" and (.via | type) == "string"
                  then (.via | explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode | .[0:40]) else "unknown" end)}' \
            "$D/body" >> "$D/links" 2> /dev/null \
            || jq -nc --arg s "$X" --argjson m "$META" '{session: $s, meta: $m, via: "unknown"}' >> "$D/links" \
            || unreadable "a dispatched-by link's facts can't be put together"
    done < "$D/dby.keys"

    jq -nc -L "$HERE" --arg w "$WRITER" --slurpfile run "$D/run.json" --slurpfile links "$D/links" \
        --slurpfile ls "$D/sessions" --slurpfile chain "$D/chain" 'include "state-schema";
        def clean: if type == "string" then explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode | .[0:200] else null end;
        def created($n): [$ls[0][] | select(type == "object" and .id == $n) | .created_at][0]
            | if type == "string" then time_key else null end;
        created($w) as $wk
        | {session: $w, run: $run,
           links: [$links[] | . as $l
             | ([$chain[0].links[] | select(type == "object" and .session == $l.session)][0] // {}) as $cl
             | (if ($cl.hops | type) == "array" then [$cl.hops[] | select(type == "object")] else [] end) as $h
             | ([$h | to_entries[] | select(.value.confirmed != true) | .key][0] // ($h | length)) as $u
             | created($l.session) as $xk
             | {session: $l.session, via: $l.via, meta: $l.meta,
                member: any($run[]; . == $l.session),
                before: (if $wk == null or $xk == null or $wk[0] != 0 or $xk[0] != 0 then null else $xk < $wk end),
                reach: ([$l.session] + [$h[0:$u][] | .successor.name | clean]),
                unconfirmed: (if $u < ($h | length) then ($h[$u].successor.name | clean) else null end)}]}' \
        > "$D/writer" || unreadable "the writer's run and legs can't be put together"
fi

# ---- the answer --------------------------------------------------------------
jq -c --slurpfile content "$D/content" --slurpfile writer "$D/writer" --arg q "$QUESTION" \
    --argjson kind "$([ "$HAS_KIND" = 1 ] && echo true || echo false)" '
    def clean: if type == "string" then explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode | .[0:200] else null end;
    def str: if type == "string" then . else null end;
    def decider:
        if type != "object" then {kind: null}
        elif .kind == "session" then {kind: "session", session: (.session.value | clean)}
        elif .kind == "person" then {kind: "person", entering: (.entering.session.value | clean),
            surface: (.surface | if . == "terminal" or . == "forge" or . == "relay" or . == "program" then . else null end)}
        else {kind: (.kind | clean)} end;
    .decision as $d
    | $content[0] as $c
    | ($d.subject.text // null) as $chosen
    | ([($c // {}).options // [] | .[]? | select(type == "object" and ($chosen | type) == "string" and .label == $chosen)]
        | .[0]) as $o
    | {
        session, id, status,
        decider: ($d.decider | decider),
        time: ($d.time | str),
        reading: (.reading | clean),
        governs: (if $d.kind == "answer" and (.governs | type) == "boolean" then .governs else null end),
        question: (if $q == "" then null else $q end),
        standing: ($c != null and (($c.standing == true) or ($o != null and $o.standing == true))),
        rule: (if $c != null and $o != null and ($c.standing == true or $o.standing == true) and ($o.rule | type) == "string"
               then ($o.rule | explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode | .[0:400]) else null end),
        reversal: (if .status != "reversed" then null else
            .reversed_by as $r
            | ([($r.path // [])[] | select(type == "object" and .via == "supersede")]) as $f
            | {session: $r.session, id: $r.id, time: ($r.time | str),
               decider: ($r.decider | decider), standing: ($r.standing | clean),
               hop: (($f | length) > 0),
               fence: [$f[] | {session: (.session | clean), to: (.to | clean),
                   successor_id: (.successor_id | clean),
                   actor: (.actor | if type == "object" then map_values(clean) else null end),
                   time: (.time | str)}]}
            end),
        quoted: {
            subject: ($d.subject | if type == "object"
                then with_entries(.key |= clean | .value |= (if type == "array" then map(clean) else clean end))
                else null end),
            reason: ($d.reason | clean),
            link: ($d.decider.link | clean),
            handle: ($d.decider.handle.value | clean),
            reversal_reason: (if .status == "reversed" then (.reversed_by.reason | clean) else null end)
        }
    }
    + (if .reading != "program" then {} else
        {program: (.program | clean), counted: (.counted | if type == "boolean" then . else null end)} end)
    + (if $writer[0] == null then {} else
        {reason_full: ($d.reason | if type == "string" then explode | map(select(. >= 32 and (. < 127 or . > 159))) | implode else null end),
         writer: $writer[0]} end)
    + (if $kind then {kind: ($d.kind | str), outcome: ($d.outcome | str)} else {} end)' \
    "$D/show" > "$D/out" || unreadable "the decision's facts can't be put together"
cat "$D/out"
