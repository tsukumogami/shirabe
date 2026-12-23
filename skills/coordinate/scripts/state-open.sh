#!/usr/bin/env bash
# state-open.sh -- open this scope's coordinator record, exactly once, in the
# run's own koto session. Agent-run, from the directive of state record_open;
# never a default action.
#
# The record lives in the coordinator's session
# (docs/designs/current/DESIGN-coordinator-record-teardown.md): record/meta and
# one key per section, written through the write core's seeding write. A new
# record is the scope's empty record (its four sections empty, no other
# section), which this script builds itself; given --role, its Run section
# holds the run's `role` row and nothing else. A session that already holds a
# record is refused (exit 10), so a record is never opened twice; a seed cut
# short left record/meta pending with no written time, and opening again
# finishes it.
#
# Roadmap scope: the empty record is seeded into the session. Nothing is
# written on GitHub. It prints record=<session>.
#
# Discipline scope, after the find sealed `first`: the empty record of the
# discipline is seeded the same way, then state-stored-set.sh --rotation writes
# record/rotation, {start, end, host_repo, predecessor: null}. It prints
# record=<session>.
#
# --carry is predecessor_carry's step, agent-run like every write, after the
# find sealed `predecessor <session>`. It builds this rotation's first state
# from the predecessor's session: Holdings, Deferrals, Side effects,
# Reversals, Holds, Run, Standing, Work, the unsettled Decisions entries and
# the next decision number. The state is seeded through the write core like
# any write (its checks, its JSON validation), and record/rotation names the
# predecessor, the window today to today plus ROTATION_DAYS less one. The carry
# report, the predecessor and the holds and Standing rows it carried, goes to
# coord/predecessor_carry.json and stdout, then `carried=<predecessor>` (exit
# 0), or `refused` with the reason on stderr and in the report (exit 65). A
# carry run again after it landed reads as carried; one cut short is seeded
# again. When the carrying Claude session's name reads (its job state file)
# and the predecessor's Run coordinator row names anyone else, the seeded state
# holds this session's own coordinator row instead, as a `--run coordinator`
# write leaves it (its `told` and `pending` rows gone), and that write's entry
# is posted right after the seed, before the window: the writers' driver check
# refuses a write to a run with no driver whose row names another session, so
# the row lands with the copy. A post that fails is warned about on stderr and
# the carry goes on.
#
# A carried Run `successor` row (the successor the predecessor dispatched
# with dispatch-worker.sh --successor) is cleared once the carry lands, through
# state-stored-set.sh --successor clear, when this run's own
# coord/predecessor (or, opened before that join, koto/links/dispatched-by/)
# holds the run in the row's Set by: this rotation is
# that successor, started after the predecessor's window with --dispatched-by
# naming it. With no such key or link, or one naming only other runs, the row stays
# for the new rotation's reconcile to settle. A carry run again after it landed
# clears it the same way, and a clear that fails exits with
# state-stored-set.sh's code, the carry standing.
#
# The run's role (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1;
# PRD R5) is a Run row, `role`, manager or director. A fresh seed takes
# --role, the role= value coordinate-open.sh printed, and writes the row in the
# seed, set by `start --role` (ROLE_BY: the words coordinate-open.sh writes a
# first role with, one short line whatever the run is named); without --role
# it is a usage error (64) and nothing is written. --carry needs no --role: a
# copy keeps the role it holds. --carry --role adds the row only when the
# predecessor's copy holds none, set the same way; a copy holding a role keeps
# it. With --role-change-by WHO and
# --role-change-source dispatcher|person, a change from above, a copy holding
# another role has it replaced once the carry lands, through
# state-stored-set.sh --run role --intervention: the row reads the new role,
# set by WHO at the write's time, and the entry names the old role, the new
# one and the source. A carry run again after it landed settles the role the
# same way before it reads as carried, so a change the first run didn't write
# is written then. A change that isn't written exits with state-stored-set.sh's
# code, the carry standing, and the step run again writes it. The two change
# flags go together, only with --carry and --role; the source is dispatcher or
# person, and WHO one line of at most 80 characters with no backtick, the
# writer's --by limit.
#
# After each seed it makes (a roadmap's record, a first rotation, a carry),
# it writes the Run section's `rules` digests of the files this session
# loaded as rules: rule-files.sh lists them from this plugin's root and the
# working directory, and state-stored-set.sh --rule-files writes them --by the
# run's session name, as coordinate-open.sh does at a start that finds a
# record. A failed digest write never fails the seed: it prints
# `warning=rules-unrecorded` after record= (or carried=), the reason on
# stderr, and the next start writes them. With the test override flags it
# writes none.
#
# After each seed it makes it also records the run's brief, when the start
# stored one: a fresh start given --brief leaves the run holding no record,
# so coordinate-open.sh puts the checked brief, {label, path, digest}, in the
# run's coord/start_brief.json. This script reads that key and passes its
# label, path and digest straight to state-stored-set.sh --host as
# record/host's briefs:<label> and briefs-digest:<label>, the write the opener
# makes on a start that finds a record; it doesn't read the file again. The
# --host write checks each value (a label in the grammar, an absolute path
# with no control character, a sha256:<64 hex> digest), and the intake
# (state-stored-set.sh --intake) refuses a file whose contents no longer match
# the recorded digest, so a file changed between the start and the seed is
# caught there. With no key it writes nothing. A key that doesn't read or a
# write that fails (a value --host refuses included) writes no row and never
# fails the seed: it prints `warning=brief-unrecorded` after record= (or
# carried=, and after any rules warning), the reason on stderr, never the
# path; the reconcile reports brief-unrecorded while no brief is recorded.
# Written again, the rows read the same. With the test override flags it
# writes none.
#
# Last, after each seed it makes, it writes the run chain into record/meta
# (chain_meta): sessions holding the caller's Claude session id, and lineage,
# the session_id in the header of the chain's first run, which the cuts of
# every run in the chain are sent under. A write that fails says so on stderr
# and never fails the seed; the next start writes it.
#
# Usage:
#   state-open.sh --session S --role manager|director [--start YYYY-MM-DD --end YYYY-MM-DD]
#   state-open.sh --session S --carry [--role manager|director
#                  [--role-change-by WHO --role-change-source dispatcher|person]]
#   state-open.sh --scope roadmap|discipline --name N --repo O/R --role manager|director
#                  --skip-session-checks [...]                        (tests)
#
# --start and --end are required at discipline scope and refused at roadmap
# scope. Before any read, the session must pass `coord-log.sh provenance` and
# show no directed transition in the run.
#
# Exit codes: 0 opened (prints record=<session>); 10 refused (the session holds
# a record already, provenance, a directed transition, or a writing session
# that isn't the record's driver); 2 a read failed; 64
# usage; 65 refused (an end before the start); a failed seed exits with the
# write core's code (10, 11, 12 or 65), and a failed window write with
# state-stored-set.sh's. --carry exits 0 carried, 65 refused, 2 a read failed,
# and with state-stored-set.sh's code when the carry landed but its role write
# or its successor clear didn't (run the step again with the same flags).
#
# It makes no GitHub call of its own; the write core reads repository
# visibility.
set -uo pipefail

PROG=state-open
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= SCOPE= NAME= REPO= START= END=
SKIP_CHECKS=0 CARRY=0 NO_SEAL=0
# Who a run's first role is set by, as coordinate-open.sh writes it.
ROLE_BY="start --role"
# The run's role and a change from above: each flag at most once.
ROLE= CHANGE_BY= CHANGE_SOURCE= SEEN_ROLE=0 SEEN_BY=0 SEEN_SOURCE=0

usage() { sed -n '/^# Usage:/,/^# Exit codes:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --scope) [ $# -ge 2 ] || usage; SCOPE=$2; shift 2 ;;
        --name) [ $# -ge 2 ] || usage; NAME=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --start) [ $# -ge 2 ] || usage; START=$2; shift 2 ;;
        --end) [ $# -ge 2 ] || usage; END=$2; shift 2 ;;
        --carry) CARRY=1; shift ;;
        --role) [ $# -ge 2 ] && [ "$SEEN_ROLE" = 0 ] || usage; SEEN_ROLE=1; ROLE=$2; shift 2 ;;
        --role-change-by) [ $# -ge 2 ] && [ "$SEEN_BY" = 0 ] || usage; SEEN_BY=1; CHANGE_BY=$2; shift 2 ;;
        --role-change-source) [ $# -ge 2 ] && [ "$SEEN_SOURCE" = 0 ] || usage; SEEN_SOURCE=1; CHANGE_SOURCE=$2; shift 2 ;;
        --skip-session-checks) SKIP_CHECKS=1; shift ;;
        *) usage ;;
    esac
done
if [ "$CARRY" = 1 ]; then
    [ -n "$SESSION" ] && [ -z "$START$END$SCOPE$NAME$REPO" ] || usage
fi
if [ "$SEEN_ROLE" = 1 ]; then
    case "$ROLE" in manager|director) ;; *) echo "$PROG: --role takes manager or director" >&2; exit 64 ;; esac
fi
# A fresh seed is a new run's record, and a new run always knows its role:
# the opener asked for it or read it, and record_open passes the role= it
# printed. Without --role nothing is written.
[ "$CARRY" = 1 ] || [ "$SEEN_ROLE" = 1 ] \
    || { echo "$PROG: a new record takes --role manager|director, the role= value coordinate-open.sh printed" >&2; exit 64; }
# A change from above names who and where from, both or neither, and only on a
# carry naming the role it changes to.
if [ "$SEEN_BY$SEEN_SOURCE" != 00 ]; then
    [ "$SEEN_BY$SEEN_SOURCE" = 11 ] || { echo "$PROG: --role-change-by and --role-change-source go together" >&2; exit 64; }
    [ "$SEEN_ROLE" = 1 ] && [ "$CARRY" = 1 ] || { echo "$PROG: the role change flags go only with --carry and --role" >&2; exit 64; }
    case "$CHANGE_SOURCE" in dispatcher|person) ;; *) echo "$PROG: --role-change-source takes dispatcher or person" >&2; exit 64 ;; esac
    case "$CHANGE_BY" in
        ''|*[[:cntrl:]]*|*'`'*) echo "$PROG: --role-change-by is one line, not empty, with no control character or backtick" >&2; exit 64 ;;
    esac
    [ "$(jq -rn --arg b "$CHANGE_BY" '$b | length')" -le 80 ] || { echo "$PROG: --role-change-by is at most 80 characters" >&2; exit 64; }
fi
. "$HERE/state-common.sh"
lib_facts
[ "$CARRY" = 0 ] || [ "$SCOPE" = discipline ] || usage
NOW=$(date -u +%Y-%m-%dT%H:%MZ)

# rules_record: the Run rules digests of the files this session loaded as
# rules, written into the run's session once a seed has given it a record. A
# failure prints warning=rules-unrecorded, the reason on stderr, and returns 0.
rules_record() {
    local d
    [ "$OVERRIDE" = 1 ] && return 0
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-open-rules.XXXXXX") || {
        echo "warning=rules-unrecorded"; echo "$PROG: $SESSION's rules digests weren't written: no scratch directory; the next start writes them" >&2
        return 0
    }
    if ! bash "$HERE/rule-files.sh" --plugin-root "$HERE/../../.." < /dev/null > "$d/files"; then
        echo "warning=rules-unrecorded"
        echo "$PROG: $SESSION's rules digests weren't written: the rule files couldn't be listed; the next start writes them" >&2
    elif ! bash "$HERE/state-stored-set.sh" --session "$SESSION" --rule-files "$d/files" --by "$SESSION" < /dev/null > /dev/null 2> "$d/err"; then
        echo "warning=rules-unrecorded"
        echo "$PROG: $SESSION's rules digests weren't written: $(tr -s '\t\n' '  ' < "$d/err" | head -c 400); the next start writes them" >&2
    fi
    rm -rf "$d"
}

# brief_record: the brief a fresh start stored in coord/start_brief.json,
# written into the run's record/host once a seed has given it a record. Its
# label, path and digest go straight to state-stored-set.sh --host, which
# checks each; the file isn't read here, since the intake checks it against
# the digest. The path goes only to state-stored-set.sh, as an argument, and
# is never printed, so the writer's stderr is dropped. No key writes nothing.
# A failure prints warning=brief-unrecorded, the reason on stderr, and
# returns 0.
brief_record() {
    local d why= label= path= digest= rc
    [ "$OVERRIDE" = 1 ] && return 0
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-open-brief.XXXXXX") || {
        echo "warning=brief-unrecorded"; echo "$PROG: $SESSION's brief wasn't recorded: no scratch directory" >&2
        return 0
    }
    rs_key "$SESSION" coord/start_brief.json "$d/key"
    case $? in
        0) ;;
        1) rm -rf "$d"; return 0 ;;
        *) why="coord/start_brief.json couldn't be read" ;;
    esac
    if [ -z "$why" ]; then
        { label=$(jq -r '.label | strings' "$d/key") && path=$(jq -r '.path | strings' "$d/key") \
            && digest=$(jq -r '.digest | strings' "$d/key"); } 2> /dev/null \
            || why="coord/start_brief.json isn't a brief the opener stored"
    fi
    if [ -z "$why" ]; then
        bash "$HERE/state-stored-set.sh" --session "$SESSION" --host "briefs:$label" "$path" \
            --host "briefs-digest:$label" "$digest" < /dev/null > /dev/null 2> /dev/null
        rc=$?
        [ "$rc" -eq 0 ] || why="state-stored-set.sh --host exited $rc"
    fi
    rm -rf "$d"
    [ -n "$why" ] || return 0
    # The label is named only when it is one the opener could have stored.
    [[ $label =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || label=
    echo "warning=brief-unrecorded"
    echo "$PROG: $SESSION's brief${label:+ $label} wasn't recorded: $why; the reconcile reports brief-unrecorded until it is" >&2
}

# chain_meta <session>: the run chain in record/meta once a seed has given the
# session a record. sessions gets the caller's Claude session id
# (CLAUDE_CODE_SESSION_ID) when its last entry isn't already that id, and
# lineage, when record/meta holds none, is the session_id in the header of the
# chain's first run, as `coord-log.sh chain-start --id` reads it: the run's own
# header for a fresh run or a rotation, since the walk follows no rotation. A
# caller with no id lists none, and a lineage that can't be read is left for
# the next start to fill. The write goes through the write core's
# core_write_meta, in a subshell since the core exits on a refusal, and a
# failure is said on stderr and never fails the seed. With the test override
# flags it writes nothing.
chain_meta() {
    local c lin
    [ "$OVERRIDE" = 1 ] && return 0
    c=${CLAUDE_CODE_SESSION_ID:-}
    [[ $c =~ ^[0-9a-f][0-9a-f-]{7,63}$ ]] || c=
    lin=$(bash "$HERE/coord-log.sh" chain-start --id --session "$1" < /dev/null 2> /dev/null) || lin=
    [[ $lin =~ ^[0-9a-f][0-9a-f-]{7,63}$ ]] || lin=
    [ -n "$c$lin" ] || return 0
    ( . "$HERE/state-write-core.sh" && core_write_meta "$1" '
        (if $c == "" or ((.sessions // []) | last) == $c then .
         else .sessions = ((.sessions // []) + [$c]) end)
        | (if $l == "" or (.lineage // "") != "" then . else .lineage = $l end)' \
        --arg c "$c" --arg l "$lin" ) < /dev/null > /dev/null 2> /dev/null \
        || echo "$PROG: $1's record/meta doesn't list its run chain (sessions, lineage) yet; the next start writes it" >&2
}

# carry_role <state-file>: the carried state given the Run `role` row when the
# predecessor's copy holds none: ROLE, set by ROLE_BY at NOW. A copy
# holding a role keeps it, and with no --role nothing is added.
carry_role() {
    [ -n "$ROLE" ] || return 0
    jq -c --arg r "$ROLE" --arg b "$ROLE_BY" --arg t "$NOW" '
        if any((.run // [])[]; .key == "role") then .
        else .run = ((.run // []) + [{key: "role", value: $r, set_by: $b, set: $t}]) end' "$1" > "$1.role" \
        && mv "$1.role" "$1" || lib_die2 "jq failed"
}

# carry_role_settle <state-file>: once the carry has landed, in this run or an
# earlier one, the role the rotation holds (read from <state-file>) made the one
# this step names. A role-less record given --role gets the row through
# state-stored-set.sh --run role, set by ROLE_BY, as the seed sets
# it; with the change flags, a record holding another role has it replaced
# through the intervention write. A record holding a role, with no change flags,
# keeps it. A write that fails exits with the writer's code, the carry standing.
carry_role_settle() {
    local have
    [ -n "$ROLE" ] || return 0
    have=$(jq -r '[(.run // [])[] | select(.key == "role") | .value][0] // ""' "$1") || lib_die2 "jq failed"
    [ "$have" != "$ROLE" ] || return 0
    if [ -z "$have" ]; then
        set -- --by "$ROLE_BY"
    elif [ -n "$CHANGE_SOURCE" ]; then
        set -- --by "$CHANGE_BY" --intervention "$CHANGE_SOURCE"
    else
        return 0
    fi
    bash "$HERE/state-stored-set.sh" --session "$SESSION" --run role "$ROLE" "$@" < /dev/null > /dev/null 2> "$T/role.err" && return 0
    local rc=$?
    echo "$PROG: the carry landed, but the role $ROLE wasn't written: $(tr -s '\t\n' '  ' < "$T/role.err" | head -c 400); run this step again with the same flags to write it" >&2
    exit "$rc"
}

# carry_successor_settle <state-file>: once the carry has landed, the carried
# Run `successor` row (the successor the predecessor dispatched with
# dispatch-worker.sh --successor) removed when this run's own
# coord/predecessor (or, opened before that join, koto/links/dispatched-by/)
# names the run in its Set by: this rotation is that
# successor, started after the predecessor's window with --dispatched-by
# naming it. A run with no such key or link, or one naming another run (a next
# rotation started by hand, or by another dispatcher), keeps the row for the
# new rotation's reconcile to settle. The clear writes nothing when the row is
# gone, so a carry run again settles the same way. A read that fails exits 2,
# and a clear that fails exits with state-stored-set.sh's code, the carry
# standing; the step run again clears it.
carry_successor_settle() {
    local by who
    by=$(jq -r '[(.run // [])[] | select(.key == "successor") | .set_by][0] // ""' "$1") || lib_die2 "jq failed"
    [ -n "$by" ] || return 0
    "$KOTO" context list "$SESSION" --prefix koto/links/dispatched-by/ < /dev/null > "$T/dby.json" 2> "$T/dby.err" \
        && jq -e 'type == "array"' "$T/dby.json" > /dev/null 2>&1 \
        || lib_die2 "the carry landed, but $SESSION's dispatched-by links couldn't be read for the successor row ($(lib_scrub < "$T/dby.err" | head -1)); run this step again with the same flags"
    if ! jq -e --arg k "koto/links/dispatched-by/$by" 'index($k) != null' "$T/dby.json" > /dev/null; then
        # The start joined this run to the run its brief named
        # (coord/predecessor) rather than linking it; a run opened before
        # that join holds the link read above.
        "$KOTO" context list "$SESSION" --prefix coord/predecessor < /dev/null > "$T/join.json" 2> "$T/join.err" \
            && jq -e 'type == "array"' "$T/join.json" > /dev/null 2>&1 \
            || lib_die2 "the carry landed, but $SESSION's coord/predecessor couldn't be listed for the successor row ($(lib_scrub < "$T/join.err" | head -1)); run this step again with the same flags"
        jq -e 'index("coord/predecessor") != null' "$T/join.json" > /dev/null || return 0
        who=$("$KOTO" context get "$SESSION" coord/predecessor < /dev/null 2> "$T/join.err") \
            || lib_die2 "the carry landed, but $SESSION's coord/predecessor couldn't be read for the successor row ($(lib_scrub < "$T/join.err" | head -1)); run this step again with the same flags"
        [ "$who" = "$by" ] || return 0
    fi
    [ -n "${LIB_CALLER_NAME+x}" ] || lib_caller
    who=${LIB_CALLER_NAME:-$SESSION}
    bash "$HERE/state-stored-set.sh" --session "$SESSION" --successor clear --by "$who" < /dev/null > /dev/null 2> "$T/succ.err" && return 0
    local rc=$?
    echo "$PROG: the carry landed, but the successor row set by $by wasn't cleared: $(tr -s '\t\n' '  ' < "$T/succ.err" | head -c 400); run this step again with the same flags to clear it" >&2
    exit "$rc"
}

# seed_state <out>: the scope's empty record, and with --role the Run `role`
# row, set by ROLE_BY at NOW.
seed_state() {
    jq -nc --arg k "$SCOPE" --arg n "$NAME" --arg r "$ROLE" --arg b "$ROLE_BY" --arg t "$NOW" \
        '{scope: {kind: $k, name: $n}, holdings: [], deferrals: [], side_effects: [], reversals: []}
         + (if $r == "" then {} else {run: [{key: "role", value: $r, set_by: $b, set: $t}]} end)' > "$1"
}

# rotation_write <start> <end> <predecessor-or-empty>: record/rotation for this
# run's rotation, through state-stored-set.sh (its writer). Exits with its code on a
# refusal.
rotation_write() {
    jq -n -c --arg s "$1" --arg e "$2" --arg h "$REPO" --arg p "$3" \
        '{start: $s, end: $e, host_repo: $h, predecessor: (if $p == "" then null else $p end)}' > "$T/rotation.json" \
        || lib_die2 "jq failed"
    bash "$HERE/state-stored-set.sh" --session "$SESSION" --rotation "$T/rotation.json" > /dev/null
}

if [ "$CARRY" = 1 ]; then
    T=$(mktemp -d "${TMPDIR:-/tmp}/state-open.XXXXXX") || lib_die2 "cannot make a temporary directory"
    trap 'rm -rf "$T"' EXIT
    TOKEN=$(bash "$HERE/coord-log.sh" capture --session "$SESSION" --name RECORD_FIND --state record_find --any-visit 2>/dev/null) \
        || lib_die2 "the run's find sealed no verdict"
    PRED=${TOKEN% sealed:*}
    case "$PRED" in "predecessor "*) PRED=${PRED#predecessor } ;; *) lib_die2 "the run's find sealed no predecessor: ${TOKEN% sealed:*}" ;; esac
    lib_slug
    # carry_report <verdict> <reason> [<state-file>]: the report into
    # coord/predecessor_carry.json and on stdout, then carried=<predecessor>
    # (exit 0) or refused (exit 65, the reason on stderr).
    carry_report() {
        local st=${3:-}
        [ -n "$st" ] || { echo '{}' > "$T/empty.json"; st="$T/empty.json"; }
        jq -c --arg v "$1" --arg r "$2" --arg p "$PRED" '{verdict: $v, predecessor: $p, reason: $r,
            holds: [(.holds // [])[] | {hold, on, until, set_by}],
            standing: [(.standing // [])[] | {standing, kind, owner}]}' "$st" > "$T/report.json" || lib_die2 "jq failed"
        "$KOTO" context add "$SESSION" coord/predecessor_carry.json --from-file "$T/report.json" < /dev/null > /dev/null 2> "$T/k.err" \
            || lib_die2 "koto context add coord/predecessor_carry.json failed: $(lib_scrub < "$T/k.err")"
        cat "$T/report.json"
        if [ "$1" = carried ]; then
            echo "carried=$PRED"
            [ "${SEEDED:-0}" = 0 ] || { rules_record; brief_record; chain_meta "$SESSION"; }
            exit 0
        fi
        echo "refused"
        echo "$PROG: refused: $2" >&2
        exit 65
    }
    # A carry that already landed: this run holds the rotation, naming PRED.
    if rs_rotation "$SESSION" "$T/mine" 2> /dev/null; then
        if [ "$(jq -r '.predecessor // ""' "$T/mine")" = "$PRED" ]; then
            rs_session_state "$SESSION" "$T/landed" > /dev/null 2>&1 || lib_die2 "cannot read this run's rotation"
            # A run again settles the role before it reads as carried, so a
            # change the first run didn't write is written now.
            carry_role_settle "$T/landed"
            carry_successor_settle "$T/landed"
            carry_report carried "the carry had landed" "$T/landed"
        fi
        carry_report refused "this run already holds a rotation that names another predecessor"
    fi
    # The predecessor's state, as JSON.
    [[ $PRED =~ ^coordinate-${SLUG}-[0-9]{8}T[0-9]{6}Z$ ]] \
        || carry_report refused "the predecessor $PRED is not a session of this discipline"
    rs_session_state "$PRED" "$T/pred"
    case $? in
        0) ;;
        4|12) carry_report refused "$PRED holds no readable record: $(lib_scrub < "$T/pred.err" | head -1)" ;;
        *) lib_die2 "cannot read $PRED's record: $(lib_scrub < "$T/pred.err")" ;;
    esac
    jq -e --arg n "$NAME" '.scope == {kind: "discipline", name: $n}' "$T/pred" > /dev/null \
        || carry_report refused "$PRED's record is not this discipline's"
    # This rotation's first state: the predecessor's sections and its unsettled
    # decisions under the same next number. Its parent-word rows stay behind:
    # they are its own parent's word, and this run may have another parent. A
    # narrowing or rule row one of them lifted is in force again here.
    jq -c --arg n "$NAME" '{scope: {kind: "discipline", name: $n},
            holdings: (.holdings // []), deferrals: (.deferrals // []),
            side_effects: (.side_effects // []), reversals: (.reversals // [])}
        + (if (.holds // []) == [] then {} else {holds: .holds} end)
        + (if (.run // []) == [] then {} else {run: .run} end)
        + ([(.standing // [])[] | select(.kind != "parent-word")]
           | if . == [] then {} else {standing: .} end)
        + (if (.work // []) == [] then {} else {work: .work} end)
        + (if .decisions == null then {}
           else {decisions: {next: .decisions.next, entries: [(.decisions.entries // [])[] | select(.state != "settled")]}} end)
        | .holdings |= map(del(.pushed_head, .identity))' "$T/pred" > "$T/next.json" || lib_die2 "jq failed"
    carry_role "$T/next.json"
    # This session's own coordinator row, in the state the carry seeds.
    lib_caller
    CARRIER=
    jq -c '.run // []' "$T/next.json" > "$T/run.json" || lib_die2 "jq failed"
    if lib_carrier_row "$T/run.json" "$T/run.carrier" "$LIB_CALLER_NAME" "$NOW"; then
        jq -c --slurpfile r "$T/run.carrier" '.run = $r[0]' "$T/next.json" > "$T/next.carrier" \
            && mv "$T/next.carrier" "$T/next.json" || lib_die2 "jq failed"
        CARRIER=$LIB_CALLER_NAME
    fi
    chmod 600 "$T/next.json" || lib_die2 "cannot make the state file private"
    lib_write_guard
    # The core takes over T and its EXIT trap, so it runs in a subshell: its
    # refusal, a state that breaks a rule among them, becomes this carry's
    # `refused`, sealed below.
    if ! ( STATE_FILE="$T/next.json"
           . "$HERE/state-write-core.sh"
           SESSION_SEED=1
           core_write > /dev/null ) 2> "$T/seed.err"; then
        carry_report refused "the carry's write was refused: $(lib_scrub < "$T/seed.err" | head -2 | tr '\n' ' ')" "$T/next.json"
    fi
    if [ -n "$CARRIER" ]; then
        printf "The coordinator's address is now %s, set by %s. Nobody has been told it yet.\n" "$CARRIER" "$CARRIER" > "$T/address.txt"
        bash "$HERE/state-entry.sh" --session "$SESSION" --kind run --text-file "$T/address.txt" < /dev/null > /dev/null 2> "$T/address.err" \
            || echo "$PROG: the carry holds this session's coordinator row, but its entry wasn't posted ($(tr -s '\t\n' '  ' < "$T/address.err" | head -c 400)); post it with state-entry.sh --kind run: $(cat "$T/address.txt")" >&2
    fi
    TODAY=$(date -u +%Y-%m-%d)
    DAYS=$(bash "$HERE/coord-log.sh" vars --session "$SESSION" | jq -r '.ROTATION_DAYS // "7"')
    [[ $DAYS =~ ^[1-9][0-9]{0,2}$ ]] || DAYS=7
    ENDD=$(jq -rn --arg d "$TODAY" --argjson n "$DAYS" '$d | strptime("%Y-%m-%d") | mktime + (($n - 1) * 86400) | strftime("%Y-%m-%d")') \
        || lib_die2 "cannot compute the rotation's end"
    if ! rotation_write "$TODAY" "$ENDD" "$PRED" 2> "$T/rot.err"; then
        carry_report refused "the rotation's window wasn't written: $(lib_scrub < "$T/rot.err" | head -1)" "$T/next.json"
    fi
    SEEDED=1
    carry_role_settle "$T/next.json"
    carry_successor_settle "$T/next.json"
    carry_report carried "carried from $PRED" "$T/next.json"
fi

if [ "$SCOPE" = discipline ]; then
    lib_valid_date "$START" && lib_valid_date "$END" || usage
    if [ "$END" \< "$START" ]; then echo "$PROG: refused: the end date $END is before the start $START" >&2; exit 65; fi
else
    [ -z "$START$END" ] || usage
fi
lib_write_guard

T=$(mktemp -d "${TMPDIR:-/tmp}/state-open.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

OPEN_S=${RS_SESSION:-$SESSION}
[ -n "$OPEN_S" ] || lib_die2 "the record needs the run's session"
# The scope's empty record. It opens with no Decisions section: entries are
# written, and a predecessor's are carried in, only by state-decision.sh,
# which checks each one.
seed_state "$T/seed.json" || lib_die2 "jq failed"
chmod 600 "$T/seed.json" || lib_die2 "cannot make the state file private"

# Exactly once: a session holding a record is refused, unless all it holds is
# the pending record/meta of a seed cut short, which seeding again finishes.
rs_key "$OPEN_S" record/meta "$T/meta"
case $? in
    1) ;;
    0) jq -e '.pending == true and .written == ""' "$T/meta" > /dev/null \
           || { echo "$PROG: refused: session $OPEN_S already holds a record" >&2; exit 10; } ;;
    *) lib_die2 "cannot read session $OPEN_S's record/meta: $(lib_scrub < "$T/meta.err")" ;;
esac

# The record is seeded into this run's session through the write core. The
# core takes over T and its EXIT trap; it removes this script's own scratch
# directory as CORE_CLEANUP, so a discipline rotation's window is written from
# a directory of its own.
ROT_T=$(mktemp -d "${TMPDIR:-/tmp}/state-open-rot.XXXXXX") || lib_die2 "cannot make a temporary directory"
( STATE_FILE="$T/seed.json" CORE_CLEANUP=$T
  . "$HERE/state-write-core.sh"
  SESSION_SEED=1
  core_write > /dev/null ) || { RC=$?; rm -rf "$ROT_T"; exit $RC; }
T=$ROT_T
trap 'rm -rf "$T"' EXIT
if [ "$SCOPE" = discipline ]; then
    rotation_write "$START" "$END" "" || exit $?
fi
echo "record=$OPEN_S"
rules_record
brief_record
chain_meta "$OPEN_S"
exit 0
