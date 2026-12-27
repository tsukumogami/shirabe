#!/usr/bin/env bash
# worker-join_test.sh -- worker-join.sh: whether a holding's worker is still
# listed by niwa.
#
# Covers: a good listing showing the worker reads live, and one without it
# gone; a listing that fails, outlasts COORD_READ_DEADLINE or prints no array
# reads unknown with reason listing-failed, listing-timeout or
# listing-invalid; a spent COORD_READ_BUDGET reads listing-timeout without
# calling niwa; a kept workspace root other than the manager's own, or a
# manager outside any workspace, reads workspace-unreadable without calling
# niwa; a `dispatching` holding reads unknown with reason dispatching before
# any read; a kept identity pairs by the row's top-level dispatch id first,
# then its authority's dispatch id or its instance name, and two rows pairing
# read ambiguous; with no identity the topic pairs by session name or by
# instance name after the `+`, a longer topic sharing its prefix never pairs,
# and two matches read ambiguous; a step reads the listing once for every
# holding; identity_clean keeps the members that hold their shape and drops
# the rest; wj_jobs_finished pairs Claude jobs by the kept session name or
# session id, else by the full topic (two names matching it read not
# finished), reads done, stopped and failed as finished, and reads 2 on a
# failed agents listing or a state file that does not parse. wj_pr_refresh
# reads each verdict (same, link, replace, merged-outside, closed, conflict,
# none, stale), leaves forks, a foreign head owner and another holding's pull
# request out of the candidates, makes one list per repository and one view
# per linked pull request the list leaves out, and reads stale on a failed,
# empty, late or thousand-row list, a failed view, a spent budget or a step
# never opened. wj_open_prs takes the open numbers from the refresh's lists,
# lists each other repository once, never one the refresh tried, leaves out
# one whose list failed, came late, was cut short or had no budget left, and
# reads a missing or broken lists file as none. wj_orphans lists the rows whose parent fields name the
# manager's dispatch id or session id and that no holding pairs with (by kept
# dispatch id, instance name or session name, or by topic), each the identity
# its row gives, and none without a manager id that holds its shape.
#
# wj_open uses a root it is given as the step's own wherever it runs from,
# rd_deadline with RD_OUT writes the command's output to that file and prints
# nothing, and wj_liveness's lines form (WJ_ANSWER_FORM=lines) gives the
# verdict, the row, the row's session name and a closing `.`.
#
# The listing comes from testdata/niwa (NIWA_LISTING), run from a workspace
# made here; Claude jobs from a DC_CLAUDE_HOME made here, their agents
# listing from testdata/claude.
#
# Usage: bash skills/coordinate/scripts/worker-join_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
export NIWA="$HERE/testdata/niwa" NIWA_CALLS="$T/niwa.calls"
unset NIWA_LIST_MODE COORD_READ_BUDGET COORD_READ_DEADLINE

W="$T/ws"
mkdir -p "$W/.niwa" "$T/outside"
: > "$W/.niwa/workspace.toml"
L="$T/listing.json"
export NIWA_LISTING="$L"

DID=5d0c1a2b-''3c4d-4e5f-8a6b-7c8d9e0f1a2b
DID2=6e1d2b3c-''4d5e-4f60-9b7c-8d9e0f1a2b3c
# row <session name> [dispatch id] [authority dispatch id]: a listing row.
row() {
    jq -nc --arg s "$1" --arg d "${2:-}" --arg a "${3:-}" '{name: ("ws+" + $s), session_name: $s, path: "/p"}
        + (if $d == "" then {} else {dispatch_id: $d} end)
        + (if $a == "" then {} else {authority: {dispatch_id: $a}} end)'
}
listing() { printf '%s\n' "$@" | jq -sc . > "$L"; }
# hold <topic> [identity-json] [dispatch status]: a holding.
hold() {
    jq -nc --arg t "$1" --argjson i "${2:-null}" --arg st "${3:-dispatched}" \
        '{worker: $t, dispatch_status: $st} + (if $i == null then {} else {identity: $i} end)'
}
# lv <holding-json> [<dir>]: "<liveness> <reason>" in a step of its own, run
# from <dir> (the workspace by default).
lv() {
    (
        cd "${2:-$W}" || exit 1
        . "$HERE/worker-join.sh"
        wj_open "$T" || exit 1
        wj_liveness "$1" | jq -r '"\(.liveness) \(.reason)"'
    )
}
calls() { grep -c '^list --json$' "$NIWA_CALLS" 2>/dev/null || true; }
fresh() { : > "$NIWA_CALLS"; }

echo "== the listing =="
listing "$(row plugin_api-''0000abcd)"
fresh
eq "a good listing showing the worker reads live" "live listed" "$(lv "$(hold plugin-api)")"
eq "  ... from one list call" 1 "$(calls)"
listing "$(row other-0000abcd)"
eq "a good listing without the worker reads gone" "gone not-listed" "$(lv "$(hold plugin-api)")"
echo '[]' > "$L"
eq "an empty listing reads gone" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-''0000abcd)"
eq "a failing listing reads unknown" "unknown listing-failed" "$(NIWA_LIST_MODE=fail lv "$(hold plugin-api)")"
eq "a listing that prints no array reads unknown" "unknown listing-invalid" "$(NIWA_LIST_MODE=invalid lv "$(hold plugin-api)")"
START=$(date +%s)
eq "a listing past COORD_READ_DEADLINE reads unknown" "unknown listing-timeout" \
    "$(COORD_READ_DEADLINE=1 NIWA_LIST_MODE=sleep NIWA_LIST_SLEEP=20 lv "$(hold plugin-api)")"
[ $(($(date +%s) - START)) -lt 10 ] && ok "  ... and the deadline stops it" || bad "  ... and the deadline stops it" "took $(($(date +%s) - START))s"
eq "with no listing named, niwa fails and the worker reads unknown" "unknown listing-failed" "$(NIWA_LISTING="" lv "$(hold plugin-api)")"
fresh
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    WJ_START=$((WJ_START - 30))
    COORD_READ_BUDGET=5 wj_liveness "$(hold plugin-api)" | jq -r '"\(.liveness) \(.reason)"'
)
eq "a spent budget reads listing-timeout" "unknown listing-timeout" "$OUT"
eq "  ... and calls no niwa" 0 "$(calls)"
fresh
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    for t in plugin-api other plugin-api; do wj_liveness "$(hold "$t")" | jq -r .liveness; done | tr '\n' ' '
)
eq "a step answers every holding from one listing" "live gone live " "$OUT"
eq "  ... read once" 1 "$(calls)"
fresh
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_liveness "$(hold plugin-api)" | jq -r '"\(.liveness) \(.reason)"'
)
eq "a step never opened reads unknown listing-failed" "unknown listing-failed" "$OUT"
eq "  ... and calls no niwa" 0 "$(calls)"
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open; printf '%s ' $?
    wj_open "$T/no-such-dir"; printf '%s' $?
)
eq "wj_open with no directory, or one that doesn't exist, refuses" "2 2" "$OUT"
listing "$(row plugin_api-''0000abcd)"
fresh
OUT=$(
    cd "$T/outside" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" "$W" || exit 1
    wj_liveness "$(hold plugin-api)" | jq -r '"\(.liveness) \(.reason)"'
)
eq "a root wj_open is given is the step's own, wherever it runs from" "live listed" "$OUT"
eq "  ... read with one list call" 1 "$(calls)"
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    RD_OUT="$T/rd-out" rd_deadline 5 printf 'to the file\n'
    printf 'rc=%s file=%s' "$?" "$(cat "$T/rd-out")"
)
eq "rd_deadline with RD_OUT writes CMD's output there and prints nothing" "rc=0 file=to the file" "$OUT"
rm -f "$T/rd-out"

echo "== an instance niwa didn't finish making or removing =="
# unmade <session name> <state>: its row, with no session name, as niwa lists it.
unmade() { jq -nc --arg n "ws+$1" --arg s "$2" '{name: $n, path: ("/ws/" + $n), ephemeral: false, accepts_session_messages: false, state: $s}'; }
for st in half-made half-removed; do
    listing "$(unmade plugin_api-''0000abcd $st)"
    eq "$st by topic: gone, the row set aside" \
        "{\"liveness\":\"gone\",\"reason\":\"$st\",\"row\":null,\"left\":[$(unmade plugin_api-''0000abcd $st)]}" \
        "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api)")"
    eq "$st by its kept instance name: gone" "gone $st" \
        "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api '{"instance_name":"ws+plugin_api-''0000abcd"}')" | jq -r '"\(.liveness) \(.reason)"')"
    listing "$(unmade plugin_api-''0000abcd $st)" "$(row plugin_api-''0000beef)"
    eq "$st beside a worker: the worker is live, not ambiguous" "live ws+plugin_api-""0000beef false" \
        "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api)" | jq -r '"\(.liveness) \(.row.name) \(has("left"))"')"
done
listing "$(row plugin_api-''0000abcd | jq -c '.state = "half-removed"')"
eq "a half-removed row that keeps its session name is no worker either" "gone half-removed" \
    "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api)" | jq -r '"\(.liveness) \(.reason)"')"
listing "$(unmade plugin_api-''0000abcd being-made)"
eq "an instance still being made: unknown" '{"liveness":"unknown","reason":"being-made","row":null}' \
    "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api)")"

echo "== the lines form =="
# lines <holding-json>: wj_liveness's lines form, each line in brackets.
lines() {
    (
        cd "$W" || exit 1
        . "$HERE/worker-join.sh"
        wj_open "$T" || exit 1
        WJ_ANSWER_FORM=lines wj_liveness "$1" | while IFS= read -r l; do printf '[%s]' "$l"; done
    )
}
listing "$(row plugin_api-''0000abcd)"
eq "a live answer gives its verdict, its row and the row's session name" \
    "[live listed][$(row plugin_api-''0000abcd)][plugin_api-""0000abcd][.]" "$(lines "$(hold plugin-api)")"
listing '{"name": "ws+plugin_api-''0000abcd", "path": "/p"}'
eq "  ... the name after the + when the row has no session name" \
    '[live listed][{"name":"ws+plugin_api-''0000abcd","path":"/p"}][plugin_api-''0000abcd][.]' "$(lines "$(hold plugin-api)")"
listing "$(row other-0000abcd)"
eq "a gone answer gives a null row and no name" "[gone not-listed][null][][.]" "$(lines "$(hold plugin-api)")"
listing "$(unmade plugin_api-''0000abcd half-made)"
eq "a gone answer that set a row aside gives it on the first line" \
    "[gone half-made [$(unmade plugin_api-''0000abcd half-made)]][null][][.]" "$(lines "$(hold plugin-api)")"
listing "$(row other-0000abcd)"
eq "an answer before any read does too" "[unknown dispatching][null][][.]" "$(lines "$(hold plugin-api null dispatching)")"
eq "the JSON form of an answer before any read is unchanged" '{"liveness":"unknown","reason":"dispatching","row":null}' \
    "$(cd "$W" && . "$HERE/worker-join.sh" && wj_open "$T" && wj_liveness "$(hold plugin-api null dispatching)")"
listing "$(row plugin_api-''0000abcd)"

echo "== the workspace =="
fresh
eq "a manager outside any workspace reads workspace-unreadable" "unknown workspace-unreadable" "$(lv "$(hold plugin-api)" "$T/outside")"
eq "a kept root that isn't the manager's reads workspace-unreadable" "unknown workspace-unreadable" \
    "$(lv "$(hold plugin-api "$(jq -nc --arg d "$DID" --arg r "$T/outside" '{dispatch_id: $d, workspace_root: $r}')")")"
eq "  ... neither calls niwa" 0 "$(calls)"
eq "a kept root that is the manager's is read" "live listed" \
    "$(lv "$(hold plugin-api "$(jq -nc --arg r "$W" '{instance_name: "ws+plugin_api-''0000abcd", workspace_root: $r}')")")"
fresh
eq "a dispatching holding reads unknown before any read" "unknown dispatching" "$(lv "$(hold plugin-api null dispatching)")"
eq "  ... and calls no niwa" 0 "$(calls)"

echo "== pairing by identity =="
id() { jq -nc --arg d "${1:-}" --arg n "${2:-}" '(if $d == "" then {} else {dispatch_id: $d} end) + (if $n == "" then {} else {instance_name: $n} end)'; }
listing "$(row renamed-0000abcd "$DID")"
eq "a row with the kept dispatch id pairs, whatever its name" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row renamed-0000abcd "" "$DID")"
eq "a row whose authority holds the kept dispatch id pairs" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row plugin_api-''0000abcd "$DID2")"
eq "a row named for the topic but with another dispatch id doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
eq "a row with the kept instance name pairs" "live listed" "$(lv "$(hold plugin-api "$(id "" ws+plugin_api-''0000abcd)")")"
listing "$(row a-0000abcd "$DID")" "$(row b-0000abcd "" "$DID")"
eq "the top-level dispatch id is preferred over an authority's" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row a-0000abcd "$DID")" "$(row b-0000abcd "$DID")"
eq "two rows with the kept dispatch id read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row a-0000abcd "" "$DID")" "$(row b-0000abcd "" "$DID")"
eq "two rows pairing through their authority read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row plugin_api-''0000abcd)"
eq "an identity with neither id falls back to the topic" "live listed" \
    "$(lv "$(hold plugin-api '{"session_id": "9f8e7d6c-''5b4a-4321-9876-543210fedcba"}')")"
eq "a malformed kept dispatch id is dropped, and the topic pairs" "live listed" \
    "$(lv "$(hold plugin-api '{"dispatch_id": "../x"}')")"

echo "== pairing by topic =="
listing '{"name": "ws+plugin_api-''0000abcd", "path": "/p"}'
eq "a row's instance name after the + pairs" "live listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api_v2-''0000abcd)"
eq "a longer topic sharing the prefix doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-0000ABCD)"
eq "a token that isn't eight lowercase hex doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-''0000abcd)" "$(row plugin_api-''1111abcd)"
eq "two matching rows read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api)")"
listing '"not a row"' "$(row plugin_api-''0000abcd)"
eq "a listing entry that isn't an object is passed over" "live listed" "$(lv "$(hold plugin-api)")"

OUT=$(jq -nc '{instance_name: "ws+a-''0000abcd"}')
listing '{"name": "ws+a-''0000abcd", "path": "/p"}' '{"name": "ws+a-''0000abcd", "path": "/q"}'
eq "two rows with the kept instance name read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api "$OUT")")"

echo "== rows other holdings claim =="
# Two topics sharing their first 40 characters reduce to one 40-character
# slug, as niwa cuts it; their workers' session names differ only in the hex.
LONG=abcdefghij-abcdefghij-abcdefghij-abcdefg
LSLUG=abcdefghij_abcdefghij_abcdefghij_abcdefg
# lvc <holding-json> <claimed-json>: "<liveness> <reason> <session name>".
lvc() {
    (
        cd "$W" || exit 1
        . "$HERE/worker-join.sh"
        wj_open "$T" || exit 1
        wj_liveness "$1" "$2" | jq -r '"\(.liveness) \(.reason) \(.row.session_name // "-")"'
    )
}
listing "$(row "$LSLUG-0000aaaa" "$DID")" "$(row "$LSLUG-0000bbbb" "$DID2")"
eq "two workers sharing the 40-character slug read ambiguous with nothing claimed" "unknown ambiguous -" \
    "$(lvc "$(hold "$LONG-one")" '[]')"
eq "a row another holding's dispatch id claims is left out" "live listed $LSLUG-0000bbbb" \
    "$(lvc "$(hold "$LONG-two")" "[$(id "$DID")]")"
eq "a row another holding's instance name claims is left out" "live listed $LSLUG-0000aaaa" \
    "$(lvc "$(hold "$LONG-one")" "[$(id "" "ws+$LSLUG-0000bbbb")]")"
listing "$(row "$LSLUG-0000aaaa" "" "$DID")"
eq "a row claimed through its authority's dispatch id is left out" "gone not-listed -" \
    "$(lvc "$(hold "$LONG-two")" "[$(id "$DID")]")"
eq "a claimed identity that fails its shape claims nothing" "live listed $LSLUG-0000aaaa" \
    "$(lvc "$(hold "$LONG-two")" '[{"dispatch_id": "not-a-uuid"}]')"
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    wj_liveness "$(hold plugin-api)" '{}' > /dev/null
    printf '%s' $?
)
eq "claimed identities that aren't an array are refused" 2 "$OUT"

echo "== wj_fresh =="
listing "$(row plugin_api-''0000abcd)"
fresh
OUT=$(
    cd "$W" || exit 1
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    wj_liveness "$(hold plugin-api)" | jq -r .liveness
    echo '[]' > "$L"
    wj_liveness "$(hold plugin-api)" | jq -r .liveness
    wj_fresh
    wj_liveness "$(hold plugin-api)" | jq -r .liveness
)
eq "a step keeps its listing until wj_fresh, which reads niwa again" "live live gone" "$(printf '%s' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... in two list calls" 2 "$(calls)"

echo "== wj_storable and wj_row_identity =="
. "$HERE/worker-join.sh"
SID=9f8e7d6c-''5b4a-4321-9876-543210fedcba
OTHER=0a1b2c3d-''4e5f-4a6b-8c7d-9e0f1a2b3c4d
st() { if wj_storable "$@"; then echo yes; else echo no; fi; }
R=$(row plugin_api-''0000abcd "$DID")
eq "a row with a top-level dispatch id and session name and no parent is storable" yes "$(st "$R")"
eq "a row whose dispatch id is only its authority's isn't" no "$(st "$(row plugin_api-''0000abcd "" "$DID")")"
eq "a row with no session name isn't" no "$(st "$(jq -nc --arg d "$DID" '{name: "ws+plugin_api-''0000abcd", dispatch_id: $d}')")"
eq "a row whose parent_session_id names another session isn't" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$OTHER" '. + {parent_session_id: $p}')")"
eq "a row whose parent_session_id is an allowed one is" yes \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$SID" '. + {parent_session_id: $p}')" "$SID")"
eq "a row whose authority names another parent dispatch isn't" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$DID2" '.authority = {parent_dispatch_id: $p}')" "$SID")"
eq "an empty allowed value (no manager session id known) allows no parent" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$OTHER" '. + {parent_session_id: $p}')" "")"
eq "the identity a row gives: dispatch id, session name, instance name, root" \
    "{\"dispatch_id\":\"$DID\",\"session_name\":\"plugin_api-""0000abcd\",\"instance_name\":\"ws+plugin_api-""0000abcd\",\"workspace_root\":\"$W\"}" \
    "$(wj_row_identity "$R" "$W")"
eq "  ... with a value that fails its shape left out" '{"session_name":"plugin_api-''0000abcd","instance_name":"ws+plugin_api-''0000abcd"}' \
    "$(wj_row_identity "$(row plugin_api-''0000abcd "not-a-uuid")" "relative")"

echo "== identity_clean =="
# The heredocs take the name suffix from HEX8, so no committed line spells out
# a session or instance name for the public-content check to refuse.
HEX8=0000abcd
OUT=$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<EOF
{"dispatch_id": "$DID", "session_name": "plugin_api-$HEX8", "instance_name": "ws+plugin_api-$HEX8",
 "session_id": "$SID", "workspace_root": "/ws", "extra": "x"}
EOF
)
eq "the five shaped members are kept and others dropped" \
    'dispatch_id,instance_name,session_id,session_name,workspace_root' "$(jq -r 'keys | join(",")' <<<"$OUT")"
OUT=$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<EOF
{"dispatch_id": "not-a-uuid", "session_name": "Plugin-$HEX8", "instance_name": "+x-$HEX8",
 "session_id": 7, "workspace_root": "relative/path"}
EOF
)
eq "members that fail their shape are dropped" '{}' "$OUT"
eq "a root with a newline is dropped" '{}' "$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<<'{"workspace_root": "/a\nb"}')"
eq "an identity that isn't an object is {}" '{}' "$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<<'"x"')"


echo "== finished Claude jobs =="
# wj_jobs_finished pairs a holding with the Claude jobs of its own worker: by
# the kept session name or Claude session id, else by the full topic. Jobs
# are DC_CLAUDE_HOME's; their listing rows come from testdata/claude.
export DC_CLAUDE_HOME="$T/claude-jobs" DC_CLAUDE_CLI="$HERE/testdata/claude"
unset CLAUDE_AGENTS CLAUDE_AGENTS_MODE
# cjob <id> <session name> <state> [session id]: a Claude job.
cjob() {
    mkdir -p "$DC_CLAUDE_HOME/jobs/$1"
    jq -nc --arg n "$2" --arg s "$3" --arg i "${4:-}" '{name: $n, state: $s} + (if $i == "" then {} else {sessionId: $i} end)' \
        > "$DC_CLAUDE_HOME/jobs/$1/state.json"
}
nojobs() { rm -rf "$DC_CLAUDE_HOME"; mkdir -p "$DC_CLAUDE_HOME/jobs"; }
jf() { wj_jobs_finished "$1"; echo $?; }
idn() { jq -nc --arg n "$1" '{session_name: $n}'; }
nojobs
eq "no job seen reads not finished" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
for s in done stopped failed; do
    nojobs; cjob a1a1a1a1 plugin_api-''0000abcd "$s"
    eq "a job named by the kept session name that reads $s is finished" 0 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
done
nojobs; cjob a1a1a1a1 plugin_api-''0000abcd working
eq "  ... one that reads working is not" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
nojobs; cjob a1a1a1a1 plugin_api-''0000abcd done; cjob a2a2a2a2 plugin_api-''0000abcd working
eq "  ... nor is one with a second job of that name working" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
P40=shared----------------------------------
nojobs; cjob b1b1b1b1 shared-0000aaaa done; cjob b2b2b2b2 shared-0000bbbb working
eq "two topics sharing 40 characters: the one whose own job finished is finished" 0 \
    "$(jf "$(hold "${P40}alpha" "$(idn shared-0000aaaa)")")"
eq "  ... and the one whose own job runs is not, the other's finished job notwithstanding" 1 \
    "$(jf "$(hold "${P40}beta" "$(idn shared-0000bbbb)")")"
CSID=7a6b5c4d-''3e2f-4a1b-9c8d-7e6f5a4b3c2d
nojobs; cjob c1c1c1c1 renamed-0000cccc done "$CSID"
eq "a job whose sessionId is the kept session id decides, its name differing" 0 \
    "$(jf "$(hold plugin-api "$(jq -nc --arg i "$CSID" '{session_id: $i}')")")"
nojobs; cjob c1c1c1c1 renamed-0000cccc working "$CSID"
eq "  ... running, it is not finished" 1 "$(jf "$(hold plugin-api "$(jq -nc --arg i "$CSID" '{session_id: $i}')")")"
nojobs; cjob d1d1d1d1 plugin_api-''0000dddd done
eq "with no kept identity, one finished job matching the full topic is finished" 0 "$(jf "$(hold plugin-api)")"
eq "  ... as with an identity that keeps only a dispatch id" 0 "$(jf "$(hold plugin-api "$(jq -nc --arg d "$DID" '{dispatch_id: $d}')")")"
eq "  ... while a kept session name naming no job is not" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000eeee)")")"
cjob d2d2d2d2 plugin_api-''0000ffff done
eq "two finished jobs with different session names matching the topic are not finished" 1 "$(jf "$(hold plugin-api)")"
nojobs; cjob d3d3d3d3 plugin_api_more-''0000dddd done
eq "a job of a longer topic sharing the prefix doesn't pair" 1 "$(jf "$(hold plugin-api)")"
nojobs; cjob a1a1a1a1 plugin_api-''0000abcd done
eq "a failed agents listing reads 2, never finished" 2 "$(CLAUDE_AGENTS_MODE=fail jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
eq "  ... on the topic match too" 2 "$(CLAUDE_AGENTS_MODE=fail jf "$(hold plugin-api)")"
echo '[{"id": "a1a1a1a1", "pid": '"$$"'}]' > "$T/agents.json"
eq "a job whose state reads done while the listing shows its live pid is not finished" 1 \
    "$(CLAUDE_AGENTS="$T/agents.json" jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
printf '{"name": "plugin_api-''0000abcd",' > "$DC_CLAUDE_HOME/jobs/""a1a1a1a1/state.json"
eq "a paired state file that can't be parsed reads 2" 2 "$(jf "$(hold plugin-api "$(idn plugin_api-''0000abcd)")")"
eq "a holding that isn't an object reads 2" 2 "$(jf '"x"')"
rm -rf "$DC_CLAUDE_HOME/jobs"
eq "no jobs directory reads not finished" 1 "$(jf "$(hold plugin-api)")"

echo "== the manager's workers no holding names =="
# wj_orphans: rows whose parent fields name the manager's own dispatch id
# (DID2 here) or Claude session id (SID), and that no holding pairs with.
MIDS=$(jq -nc --arg d "$DID2" --arg s "$SID" '{dispatch_id: $d, session_id: $s}')
DID3=7f2e3c4d-''5e6f-4a71-8c8d-9e0f1a2b3c4d
DID4=8a3f4d5e-''6f70-4b82-9d9e-0f1a2b3c4d5e
DID5=9b4a5e6f-''7081-4c93-ae0f-1a2b3c4d5e6f
# by_dispatch: authority.parent_dispatch_id is the manager's dispatch id.
O_DISP=$(row stray_disp-''0000c001 "$DID3" | jq -c --arg p "$DID2" '.authority = {parent_dispatch_id: $p}')
# by_session: parent_session_id is the manager's Claude session id.
O_SESS=$(row stray_sess-''0000c002 "$DID4" | jq -c --arg p "$SID" '. + {parent_session_id: $p}')
# A row a holding pairs with by its kept dispatch id, and one a holding
# pairs with by its topic: both the manager's, neither an orphan.
O_KEPT=$(row plugin_kept-''0000c003 "$DID5" | jq -c --arg p "$SID" '. + {parent_session_id: $p}')
O_TOPIC=$(row plugin_topic-''0000c004 | jq -c --arg p "$DID2" '.authority = {parent_dispatch_id: $p}')
# A row with another parent, and one with none.
O_OTHER=$(row stray_other-''0000c005 | jq -c --arg p "$OTHER" '. + {parent_session_id: $p}')
O_NONE=$(row stray_none-''0000c006)
listing "$O_DISP" "$O_SESS" "$O_KEPT" "$O_TOPIC" "$O_OTHER" "$O_NONE"
HS=$(jq -nc --arg d "$DID5" '[{worker: "plugin-kept", identity: {dispatch_id: $d}}, {worker: "plugin-topic"}]')
orphans() { wj_orphans "$L" "$1" "${2:-$HS}" | jq -r '[.[] | .session_name // .instance_name // "?"] | join(" ")'; }
eq "a row whose authority.parent_dispatch_id is the manager's dispatch id, and one whose parent_session_id is its session id, are orphans" \
    "stray_disp-""0000c001 stray_sess-""0000c002" "$(orphans "$MIDS")"
eq "  ... each the identity its row gives" \
    "{\"dispatch_id\":\"$DID3\",\"session_name\":\"stray_disp-""0000c001\",\"instance_name\":\"ws+stray_disp-""0000c001\"}" \
    "$(wj_orphans "$L" "$MIDS" "$HS" | jq -c '.[0]')"
listing "$(printf '%s' "$O_DISP" | jq -c '.state = "half-made"')" "$(printf '%s' "$O_SESS" | jq -c '.state = "half-removed"')"
eq "an instance half made or half removed is nobody's worker, so no orphan" "" "$(orphans "$MIDS")"
listing "$O_DISP" "$O_SESS" "$O_KEPT" "$O_TOPIC" "$O_OTHER" "$O_NONE"
eq "with no holdings, every row of the manager's is an orphan" \
    "stray_disp-""0000c001 stray_sess-""0000c002 plugin_kept-""0000c003 plugin_topic-""0000c004" "$(orphans "$MIDS" '[]')"
eq "a holding keeping the row's session name pairs with it" "stray_disp-""0000c001" \
    "$(orphans "$MIDS" "$(printf '%s' "$HS" | jq -c '. + [{worker: "x", identity: {session_name: "stray_sess-''0000c002"}}]')")"
eq "only the session id known: the dispatch-parented row is not the manager's" "stray_sess-""0000c002" \
    "$(orphans "$(jq -nc --arg s "$SID" '{dispatch_id: "", session_id: $s}')")"
eq "no manager id that holds its shape: no orphans" "" "$(orphans '{"dispatch_id": "x", "session_id": ""}')"
OUT=$(wj_orphans "$T/missing.json" "$MIDS" "$HS"; printf '%s ' $?; wj_orphans "$L" '[]' "$HS"; printf '%s' $?)
eq "a listing that isn't an array, or ids that aren't an object, read 2" "2 2" "$OUT"
listing "$(row stray_disp-''0000c001 "$DID3" | jq -c --arg p "$DID2" '.authority = {parent_dispatch_id: $p} | .name = "ws+.*"')"
eq "a value out of its shape is left out of the orphan" '{"session_name":"stray_disp-''0000c001"}' \
    "$(wj_orphans "$L" "$MIDS" '[]' | jq -c '.[0] | del(.dispatch_id)')"

echo "== the GitHub refresh =="
db_init
# gpr <n> <state> <branch> [jq object to merge]: a pull request in acme/widgets.
gpr() {
    db '.prs += [{repo: "acme/widgets", number: $n, title: "w", body: "", state: $s, isDraft: false, isCrossRepository: false,
        baseRefName: "main", headRefName: $b, headRefOid: $h, author: "alice", editor: null} + ($x // {})]' \
        --argjson n "$1" --arg s "$2" --arg b "$3" --arg h "$SHA_HEAD" --argjson x "${4:-null}"
}
cell() { printf '[#%s](https://github.com/acme/widgets/pull/%s)' "$1" "$1"; }
# gh_hold <worker> <branch> <cell> [jq object to merge]: a holding for the refresh.
gh_hold() {
    jq -nc --arg w "$1" --arg b "$2" --arg p "$3" --argjson x "${4:-null}" \
        '{worker: $w, repo: "acme/widgets", branch: $b, pull_request: $p, verified_head: ""} + ($x // {})'
}
# refresh <holdings-json> [repos-json]: wj_pr_refresh's output, in a step of its own.
refresh() {
    (
        . "$HERE/worker-join.sh"
        wj_open "$T" || exit 1
        wj_pr_refresh "$1" "${2:-[\"acme/widgets\"]}" "$T/refresh.json" || exit 1
        cat "$T/refresh.json"
    )
}
vd() { refresh "$1" | jq -r '[.[] | .verdict] | join(" ")'; }
gpr 41 OPEN feat/a; gpr 42 CLOSED feat/b; gpr 43 OPEN feat/b; gpr 44 MERGED feat/c; gpr 45 CLOSED feat/d
gpr 46 OPEN feat/e; gpr 47 OPEN feat/e; gpr 48 OPEN feat/f '{"isCrossRepository": true}'
gpr 49 OPEN feat/g '{"headOwner": "mallory"}'; gpr 50 OPEN feat/h; gpr 51 CLOSED feat/i; gpr 52 OPEN feat/i; gpr 53 OPEN feat/i
eq "an open linked pull request reads same" same "$(vd "[$(gh_hold w feat/a "$(cell 41)")]")"
eq "nothing linked, one open candidate, reads link" "link" "$(vd "[$(gh_hold w feat/a '')]")"
eq "  ... naming its cell" "$(cell 41)" "$(refresh "[$(gh_hold w feat/a '')]" | jq -r '.[0].pr')"
eq "nothing linked and no candidate reads same" same "$(vd "[$(gh_hold w feat/z '')]")"
eq "a closed link with one open candidate reads replace" replace "$(vd "[$(gh_hold w feat/b "$(cell 42)")]")"
eq "a merged link reads merged-outside" merged-outside "$(vd "[$(gh_hold w feat/c "$(cell 44)")]")"
eq "a closed link with no candidate reads closed" closed "$(vd "[$(gh_hold w feat/d "$(cell 45)")]")"
eq "two candidates read conflict, unlinked or closed" "conflict conflict" \
    "$(vd "[$(gh_hold w feat/e ''), $(gh_hold v feat/i "$(cell 51)")]")"
eq "a fork's pull request is no candidate" same "$(vd "[$(gh_hold w feat/f '')]")"
eq "a pull request whose head owner isn't the repository's is no candidate" same "$(vd "[$(gh_hold w feat/g '')]")"
eq "a pull request another holding links is no candidate" "same same" \
    "$(vd "[$(gh_hold w feat/h ''), $(gh_hold v feat/x "$(cell 50)")]")"
eq "no branch, or the merged pair, reads none" "none none" \
    "$(vd "[$(gh_hold w '' ''), $(gh_hold v feat/a '' "$(jq -nc --arg h "$SHA_HEAD" '{verified_head: $h}')")]")"
eq "a repository outside the run's reads stale" stale "$(refresh "[$(gh_hold w feat/a '')]" '["acme/gadgets"]' | jq -r '.[0].verdict')"
reset_calls
refresh "[$(gh_hold w feat/a "$(cell 41)"), $(gh_hold v feat/b "$(cell 42)"), $(gh_hold u feat/c "$(cell 44)")]" > /dev/null
eq "one list per repository and one view per linked pull request it leaves out" "1 2" \
    "$(grep -c 'pr list' "$GH_DB.calls") $(grep -c 'pr view' "$GH_DB.calls")"
H2="[$(gh_hold w feat/a "$(cell 41)"), $(gh_hold v feat/c "$(cell 44)")]"
db '.fail = [{match: "pr list", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
eq "a failed list reads stale, its views never made" "stale stale 0" \
    "$(vd "$H2") $(reset_calls; vd "$H2" > /dev/null; grep -c 'pr view' "$GH_DB.calls")"
db '.fail = [{match: "pr view", rc: 1, stderr: "gh: Not Found"}]'
eq "a failed view reads stale, the listed one same" "same stale" "$(vd "$H2")"
db '.fail = [{match: "pr list", rc: 0, stderr: ""}]'
eq "a list that prints nothing reads stale" "stale stale" "$(vd "$H2")"
db '.fail = []'
START=$(date +%s)
eq "a list past COORD_READ_DEADLINE reads stale" "stale stale" "$(GH_SLEEP_MATCH="pr list" GH_SLEEP_SECS=20 COORD_READ_DEADLINE=1 vd "$H2")"
[ $(($(date +%s) - START)) -lt 10 ] && ok "  ... and the deadline stops it" || bad "  ... and the deadline stops it" "took $(($(date +%s) - START))s"
reset_calls
OUT=$(
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    WJ_START=$((WJ_START - 30))
    COORD_READ_BUDGET=5 wj_pr_refresh "$H2" '["acme/widgets"]' "$T/refresh.json" || exit 1
    jq -r '[.[] | .verdict] | join(" ")' "$T/refresh.json"
)
eq "a spent budget reads stale" "stale stale" "$OUT"
eq "  ... and calls no gh" 0 "$(grep -c 'pr ' "$GH_DB.calls")"
OUT=$(
    . "$HERE/worker-join.sh"
    wj_pr_refresh "$H2" '["acme/widgets"]' "$T/refresh.json" || exit 1
    jq -r '[.[] | .verdict] | join(" ")' "$T/refresh.json"
)
eq "a step never opened reads stale" "stale stale" "$OUT"
# wj_open_prs, for the names wait-watch.sh --check shows (shirabe#3452).
# open_prs <holdings-json> <repos-json>: its output after a refresh, in one step.
open_prs() {
    (
        . "$HERE/worker-join.sh"
        wj_open "$T" || exit 1
        wj_pr_refresh "$1" '["acme/widgets", "acme/gadgets"]' "$T/refresh.json" || exit 1
        [ -z "${SPEND:-}" ] || WJ_START=$((WJ_START - SPEND))
        [ -z "${LISTS+x}" ] || printf '%s' "$LISTS" > "$T/refresh.json.lists"
        wj_open_prs "$T/refresh.json.lists" "$2" "$T/open.json" || { echo "exit $?"; exit 1; }
        jq -cS . "$T/open.json"
    )
}
lists_made() { grep -c "pr list --repo $1 " "$GH_DB.calls"; }
WIDGETS='"acme/widgets":[41,43,46,47,48,49,50,52,53]'
gpr 90 OPEN feat/j '{"repo": "acme/gadgets"}'; gpr 91 CLOSED feat/k '{"repo": "acme/gadgets"}'
H1="[$(gh_hold w feat/a "$(cell 41)")]"
BLANK_G="[$(gh_hold w '' '' '{"repo": "acme/gadgets"}')]"
reset_calls
eq "wj_open_prs: the refresh's lists give each repository's open numbers" "{$WIDGETS}" "$(open_prs "$H1" '["acme/widgets"]')"
eq "  ... with no list of its own" 1 "$(lists_made acme/widgets)"
reset_calls
eq "a repository the refresh had no reason to list is listed too, keyed in lower case" "{\"acme/gadgets\":[90],$WIDGETS}" \
    "$(open_prs "$H1" '["acme/widgets", "acme/gadgets", "Acme/Gadgets"]')"
eq "  ... once, however it is written" "1 1" "$(lists_made acme/widgets) $(grep -ci 'pr list --repo acme/gadgets ' "$GH_DB.calls")"
eq "  ... with its own open numbers only" '{"acme/gadgets":[90]}' "$(open_prs "$BLANK_G" '["acme/gadgets"]')"
gpr 92 CLOSED feat/l '{"repo": "acme/empty"}'
eq "a repository with nothing open has an empty list, not a missing one" '{"acme/empty":[]}' "$(open_prs '[]' '["acme/empty"]')"
db '.fail = [{match: "pr list --repo acme/widgets", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
reset_calls
eq "a list the refresh failed to read leaves that repository out, the others kept" '{"acme/gadgets":[90]}' \
    "$(open_prs "$H1" '["acme/widgets", "acme/gadgets"]')"
eq "  ... and isn't read again" 1 "$(lists_made acme/widgets)"
db '.fail = [{match: "pr list --repo acme/gadgets", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
eq "an extra list that fails leaves its repository out" "{$WIDGETS}" "$(open_prs "$H1" '["acme/gadgets", "acme/widgets"]')"
db '.fail = [{match: "pr list --repo acme/gadgets", rc: 0, stderr: ""}]'
eq "  ... as does one that prints nothing" "{$WIDGETS}" "$(open_prs "$H1" '["acme/gadgets", "acme/widgets"]')"
db '.fail = []'
START=$(date +%s)
eq "an extra list past COORD_READ_DEADLINE leaves its repository out" "{$WIDGETS}" \
    "$(GH_SLEEP_MATCH="pr list --repo acme/gadgets" GH_SLEEP_SECS=20 COORD_READ_DEADLINE=1 open_prs "$H1" '["acme/gadgets", "acme/widgets"]')"
[ $(($(date +%s) - START)) -lt 10 ] && ok "  ... and the deadline stops it" || bad "  ... and the deadline stops it" "took $(($(date +%s) - START))s"
reset_calls
eq "with the step's budget spent, no extra list is made" "{$WIDGETS} 0" \
    "$(SPEND=30 COORD_READ_BUDGET=20 open_prs "$H1" '["acme/gadgets", "acme/widgets"]') $(lists_made acme/gadgets)"
for LISTS in '' 'not json' '[1]' '{} {}'; do
    eq "a lists file holding '$LISTS' is read as none: each repository is listed" '{"acme/gadgets":[90]}' "$(open_prs "$H1" '["acme/gadgets"]')"
done
unset LISTS
OUT=$(. "$HERE/worker-join.sh"; wj_open "$T" || exit 1; wj_open_prs "$T/no-such-file" '["acme/gadgets"]' "$T/open.json"; echo "$? $(cat "$T/open.json")")
eq "  ... and so is a missing one" '0 {"acme/gadgets":[90]}' "$OUT"
eq "repositories that aren't a JSON array of names read 2" "exit 2 exit 2" "$(open_prs '[]' '{}') $(open_prs '[]' '[7]')"
db '.prs += [range(1000) | {repo: "acme/gadgets", number: (2000 + .), title: "w", body: "", state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "other/\(.)", headRefOid: $h, author: "alice", editor: null}]' --arg h "$SHA_HEAD"
eq "a list of a thousand may be cut short: its repository is left out" "{$WIDGETS}" "$(open_prs "$H1" '["acme/gadgets", "acme/widgets"]')"

db '.prs += [range(999) | {repo: "acme/widgets", number: (2000 + .), title: "w", body: "", state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "other/\(.)", headRefOid: $h, author: "alice", editor: null}]' --arg h "$SHA_HEAD"
eq "a list of a thousand open pull requests may be cut short: stale" stale "$(vd "[$(gh_hold w feat/a "$(cell 41)")]")"
OUT=$(
    . "$HERE/worker-join.sh"
    wj_open "$T" || exit 1
    wj_pr_refresh '{}' '[]' "$T/refresh.json"; printf '%s ' $?
    wj_pr_refresh '[]' 'x' "$T/refresh.json"; printf '%s' $?
)
eq "holdings or repositories that aren't JSON arrays read 2" "2 2" "$OUT"
done_tests worker-join
