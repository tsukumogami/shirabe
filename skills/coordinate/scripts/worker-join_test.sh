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
# failed agents listing or a state file that does not parse.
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
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
export NIWA="$HERE/testdata/niwa" NIWA_CALLS="$T/niwa.calls"
unset NIWA_LIST_MODE COORD_READ_BUDGET COORD_READ_DEADLINE

W="$T/ws"
mkdir -p "$W/.niwa" "$T/outside"
: > "$W/.niwa/workspace.toml"
L="$T/listing.json"
export NIWA_LISTING="$L"

DID=5d0c1a2b-3c4d-4e5f-8a6b-7c8d9e0f1a2b
DID2=6e1d2b3c-4d5e-4f60-9b7c-8d9e0f1a2b3c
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
listing "$(row plugin_api-0000abcd)"
fresh
eq "a good listing showing the worker reads live" "live listed" "$(lv "$(hold plugin-api)")"
eq "  ... from one list call" 1 "$(calls)"
listing "$(row other-0000abcd)"
eq "a good listing without the worker reads gone" "gone not-listed" "$(lv "$(hold plugin-api)")"
echo '[]' > "$L"
eq "an empty listing reads gone" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-0000abcd)"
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

echo "== the workspace =="
fresh
eq "a manager outside any workspace reads workspace-unreadable" "unknown workspace-unreadable" "$(lv "$(hold plugin-api)" "$T/outside")"
eq "a kept root that isn't the manager's reads workspace-unreadable" "unknown workspace-unreadable" \
    "$(lv "$(hold plugin-api "$(jq -nc --arg d "$DID" --arg r "$T/outside" '{dispatch_id: $d, workspace_root: $r}')")")"
eq "  ... neither calls niwa" 0 "$(calls)"
eq "a kept root that is the manager's is read" "live listed" \
    "$(lv "$(hold plugin-api "$(jq -nc --arg r "$W" '{instance_name: "ws+plugin_api-0000abcd", workspace_root: $r}')")")"
fresh
eq "a dispatching holding reads unknown before any read" "unknown dispatching" "$(lv "$(hold plugin-api null dispatching)")"
eq "  ... and calls no niwa" 0 "$(calls)"

echo "== pairing by identity =="
id() { jq -nc --arg d "${1:-}" --arg n "${2:-}" '(if $d == "" then {} else {dispatch_id: $d} end) + (if $n == "" then {} else {instance_name: $n} end)'; }
listing "$(row renamed-0000abcd "$DID")"
eq "a row with the kept dispatch id pairs, whatever its name" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row renamed-0000abcd "" "$DID")"
eq "a row whose authority holds the kept dispatch id pairs" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row plugin_api-0000abcd "$DID2")"
eq "a row named for the topic but with another dispatch id doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
eq "a row with the kept instance name pairs" "live listed" "$(lv "$(hold plugin-api "$(id "" ws+plugin_api-0000abcd)")")"
listing "$(row a-0000abcd "$DID")" "$(row b-0000abcd "" "$DID")"
eq "the top-level dispatch id is preferred over an authority's" "live listed" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row a-0000abcd "$DID")" "$(row b-0000abcd "$DID")"
eq "two rows with the kept dispatch id read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row a-0000abcd "" "$DID")" "$(row b-0000abcd "" "$DID")"
eq "two rows pairing through their authority read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api "$(id "$DID")")")"
listing "$(row plugin_api-0000abcd)"
eq "an identity with neither id falls back to the topic" "live listed" \
    "$(lv "$(hold plugin-api '{"session_id": "9f8e7d6c-5b4a-4321-9876-543210fedcba"}')")"
eq "a malformed kept dispatch id is dropped, and the topic pairs" "live listed" \
    "$(lv "$(hold plugin-api '{"dispatch_id": "../x"}')")"

echo "== pairing by topic =="
listing '{"name": "ws+plugin_api-0000abcd", "path": "/p"}'
eq "a row's instance name after the + pairs" "live listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api_v2-0000abcd)"
eq "a longer topic sharing the prefix doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-0000ABCD)"
eq "a token that isn't eight lowercase hex doesn't pair" "gone not-listed" "$(lv "$(hold plugin-api)")"
listing "$(row plugin_api-0000abcd)" "$(row plugin_api-1111abcd)"
eq "two matching rows read ambiguous" "unknown ambiguous" "$(lv "$(hold plugin-api)")"
listing '"not a row"' "$(row plugin_api-0000abcd)"
eq "a listing entry that isn't an object is passed over" "live listed" "$(lv "$(hold plugin-api)")"

OUT=$(jq -nc '{instance_name: "ws+a-0000abcd"}')
listing '{"name": "ws+a-0000abcd", "path": "/p"}' '{"name": "ws+a-0000abcd", "path": "/q"}'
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
listing "$(row plugin_api-0000abcd)"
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
SID=9f8e7d6c-5b4a-4321-9876-543210fedcba
OTHER=0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d
st() { if wj_storable "$@"; then echo yes; else echo no; fi; }
R=$(row plugin_api-0000abcd "$DID")
eq "a row with a top-level dispatch id and session name and no parent is storable" yes "$(st "$R")"
eq "a row whose dispatch id is only its authority's isn't" no "$(st "$(row plugin_api-0000abcd "" "$DID")")"
eq "a row with no session name isn't" no "$(st "$(jq -nc --arg d "$DID" '{name: "ws+plugin_api-0000abcd", dispatch_id: $d}')")"
eq "a row whose parent_session_id names another session isn't" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$OTHER" '. + {parent_session_id: $p}')")"
eq "a row whose parent_session_id is an allowed one is" yes \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$SID" '. + {parent_session_id: $p}')" "$SID")"
eq "a row whose authority names another parent dispatch isn't" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$DID2" '.authority = {parent_dispatch_id: $p}')" "$SID")"
eq "an empty allowed value (no manager session id known) allows no parent" no \
    "$(st "$(printf '%s' "$R" | jq -c --arg p "$OTHER" '. + {parent_session_id: $p}')" "")"
eq "the identity a row gives: dispatch id, session name, instance name, root" \
    "{\"dispatch_id\":\"$DID\",\"session_name\":\"plugin_api-0000abcd\",\"instance_name\":\"ws+plugin_api-0000abcd\",\"workspace_root\":\"$W\"}" \
    "$(wj_row_identity "$R" "$W")"
eq "  ... with a value that fails its shape left out" '{"session_name":"plugin_api-0000abcd","instance_name":"ws+plugin_api-0000abcd"}' \
    "$(wj_row_identity "$(row plugin_api-0000abcd "not-a-uuid")" "relative")"

echo "== identity_clean =="
OUT=$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<EOF
{"dispatch_id": "$DID", "session_name": "plugin_api-0000abcd", "instance_name": "ws+plugin_api-0000abcd",
 "session_id": "9f8e7d6c-5b4a-4321-9876-543210fedcba", "workspace_root": "/ws", "extra": "x"}
EOF
)
eq "the five shaped members are kept and others dropped" \
    'dispatch_id,instance_name,session_id,session_name,workspace_root' "$(jq -r 'keys | join(",")' <<<"$OUT")"
OUT=$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' <<'EOF'
{"dispatch_id": "not-a-uuid", "session_name": "Plugin-0000abcd", "instance_name": "+x-0000abcd",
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
eq "no job seen reads not finished" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
for s in done stopped failed; do
    nojobs; cjob a1a1a1a1 plugin_api-0000abcd "$s"
    eq "a job named by the kept session name that reads $s is finished" 0 "$(jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
done
nojobs; cjob a1a1a1a1 plugin_api-0000abcd working
eq "  ... one that reads working is not" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
nojobs; cjob a1a1a1a1 plugin_api-0000abcd done; cjob a2a2a2a2 plugin_api-0000abcd working
eq "  ... nor is one with a second job of that name working" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
P40=shared----------------------------------
nojobs; cjob b1b1b1b1 shared-0000aaaa done; cjob b2b2b2b2 shared-0000bbbb working
eq "two topics sharing 40 characters: the one whose own job finished is finished" 0 \
    "$(jf "$(hold "${P40}alpha" "$(idn shared-0000aaaa)")")"
eq "  ... and the one whose own job runs is not, the other's finished job notwithstanding" 1 \
    "$(jf "$(hold "${P40}beta" "$(idn shared-0000bbbb)")")"
CSID=7a6b5c4d-3e2f-4a1b-9c8d-7e6f5a4b3c2d
nojobs; cjob c1c1c1c1 renamed-0000cccc done "$CSID"
eq "a job whose sessionId is the kept session id decides, its name differing" 0 \
    "$(jf "$(hold plugin-api "$(jq -nc --arg i "$CSID" '{session_id: $i}')")")"
nojobs; cjob c1c1c1c1 renamed-0000cccc working "$CSID"
eq "  ... running, it is not finished" 1 "$(jf "$(hold plugin-api "$(jq -nc --arg i "$CSID" '{session_id: $i}')")")"
nojobs; cjob d1d1d1d1 plugin_api-0000dddd done
eq "with no kept identity, one finished job matching the full topic is finished" 0 "$(jf "$(hold plugin-api)")"
eq "  ... as with an identity that keeps only a dispatch id" 0 "$(jf "$(hold plugin-api "$(jq -nc --arg d "$DID" '{dispatch_id: $d}')")")"
eq "  ... while a kept session name naming no job is not" 1 "$(jf "$(hold plugin-api "$(idn plugin_api-0000eeee)")")"
cjob d2d2d2d2 plugin_api-0000ffff done
eq "two finished jobs with different session names matching the topic are not finished" 1 "$(jf "$(hold plugin-api)")"
nojobs; cjob d3d3d3d3 plugin_api_more-0000dddd done
eq "a job of a longer topic sharing the prefix doesn't pair" 1 "$(jf "$(hold plugin-api)")"
nojobs; cjob a1a1a1a1 plugin_api-0000abcd done
eq "a failed agents listing reads 2, never finished" 2 "$(CLAUDE_AGENTS_MODE=fail jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
eq "  ... on the topic match too" 2 "$(CLAUDE_AGENTS_MODE=fail jf "$(hold plugin-api)")"
echo '[{"id": "a1a1a1a1", "pid": '"$$"'}]' > "$T/agents.json"
eq "a job whose state reads done while the listing shows its live pid is not finished" 1 \
    "$(CLAUDE_AGENTS="$T/agents.json" jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
printf '{"name": "plugin_api-0000abcd",' > "$DC_CLAUDE_HOME/jobs/a1a1a1a1/state.json"
eq "a paired state file that can't be parsed reads 2" 2 "$(jf "$(hold plugin-api "$(idn plugin_api-0000abcd)")")"
eq "a holding that isn't an object reads 2" 2 "$(jf '"x"')"
rm -rf "$DC_CLAUDE_HOME/jobs"
eq "no jobs directory reads not finished" 1 "$(jf "$(hold plugin-api)")"
done_tests worker-join
