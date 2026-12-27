#!/usr/bin/env bash
# reader-agreement_test.sh -- every /coordinate reader that decides whether a
# dispatched worker is still there asks worker-join.sh, so for one listing and
# one holding they all give the same answer.
#
# Covers: one niwa listing and one holding with a kept identity (dispatch id,
# session name, instance name) read by pick-facts.sh, reconcile-check.sh host
# and teardown, handover-classify.sh, off-path-facts.sh and
# teardown-locate.sh three ways. Listed: pick counts the worker, host
# finds it, teardown is not confirmed (still listed), the handover reads it
# live, off-path records its instance present and the locator finds its
# instance rather than calling it absent. Removed from a good listing, its
# directory off the disk and no job running: pick frees its slot, host
# misses it, teardown confirms, the handover records it missing after its
# re-read, off-path records it gone and the locator answers absent. An
# unreadable listing (NIWA_LIST_MODE=fail): pick reads it unknown and keeps
# the slot, host and teardown are not verified (never confirmed), the
# handover records it pending, off-path refuses (exit 2) and the locator
# stops. Two workers whose topics share their first 40 characters (one
# 40-character niwa slug), each with its kept identity: the one whose Claude
# job finished reads stopped and the other live, alike in reconcile-check
# host, pick-facts and the handover, and the locator finds each one's own
# instance, and only the listed one when its sibling is gone. With no kept
# identity and two finished jobs under the shared slug, the holding reads not
# stopped (ambiguous) in reconcile-check host and pick-facts, and the locator
# stops rather than pick a row.
#
# The listing comes from testdata/niwa (NIWA_LISTING), read from a workspace
# made here; Claude jobs from a DC_CLAUDE_HOME made here, their agents
# listing from testdata/claude. The record lives in the testdata/koto
# stand-in (test-lib.sh); off-path-facts.sh runs in the board helpers'
# localized plugin tree, its holding the same row.
#
# Usage: bash skills/coordinate/scripts/reader-agreement_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
export NIWA="$HERE/testdata/niwa" NIWA_REREAD_SECONDS=0 DC_CLAUDE_CLI="$HERE/testdata/claude"
export DC_CLAUDE_HOME="$T/claude"
unset NIWA_LIST_MODE NIWA_CALLS COORD_READ_BUDGET COORD_READ_DEADLINE CLAUDE_AGENTS CLAUDE_AGENTS_MODE
W="$T/ws"
mkdir -p "$W/.niwa" "$DC_CLAUDE_HOME/jobs"
: > "$W/.niwa/workspace.toml"
L="$T/listing.json"
# handover-classify.sh asks koto for the sessions under a listed instance's
# path; the stand-in's `session list` is an array, so it answers none here.
printf '#!/usr/bin/env bash\ncase "$1 ${2-} ${3-}" in "session list --execution-dir") echo %s ;; *) exec "%s" "$@" ;; esac\n' \
    "'{\"sessions\": []}'" "$HERE/testdata/koto" > "$T/koto-hc"
chmod +x "$T/koto-hc"

DID=5d0c1a2b-''3c4d-4e5f-8a6b-7c8d9e0f1a2b
DID2=6e1d2b3c-''4d5e-4f60-9b7c-8d9e0f1a2b3c
# lrow <session name> [dispatch id]: a listing row, its path under the workspace.
lrow() {
    jq -nc --arg s "$1" --arg d "${2:-}" --arg w "$W" '{name: ("ws+" + $s), session_name: $s, path: ($w + "/ws+" + $s)}
        + (if $d == "" then {} else {dispatch_id: $d, authority: {dispatch_id: $d}} end)'
}
listing() { printf '%s\n' "$@" | jq -sc . > "$L"; }
# kid <session name> <dispatch id>: the identity a holding keeps.
kid() { jq -nc --arg s "$1" --arg d "$2" '{dispatch_id: $d, session_name: $s, instance_name: ("ws+" + $s)}'; }
cjob() { # cjob <id> <session name> <state>
    mkdir -p "$DC_CLAUDE_HOME/jobs/$1"
    jq -nc --arg n "$2" --arg s "$3" '{name: $n, state: $s}' > "$DC_CLAUDE_HOME/jobs/$1/state.json"
}
nojobs() { rm -rf "$DC_CLAUDE_HOME/jobs"; mkdir -p "$DC_CLAUDE_HOME/jobs"; }

# The run: a roadmap whose Feature 2 a holding covers, its pull request an
# open draft, and the Run rows the handover reads.
RP=docs/roadmaps/ROADMAP-plugin-system.md
ROADMAP=$(printf -- '---\nstatus: Active\n---\n\n# ROADMAP\n\n## Features\n\n### Feature 1: Loader\n**Dependencies:** None\n**Status:** Done\n\n### Feature 2: Registry\n**Dependencies:** Feature 1\n**Status:** In progress\n\n### Feature 3: Sandbox\n**Dependencies:** None\n**Status:** Not started\n\n## Sequencing Rationale\n\nNone.\n')
# hrow <topic> <pr> [identity-json]: a Holdings row.
hrow() {
    holding "$1" "$(jq -nc --arg p "[#$2](https://github.com/acme/widgets/pull/$2)" --argjson i "${3:-null}" \
        '{unit: "Feature 2", entry_point: "work-on", pull_request: $p} + (if $i == null then {} else {identity: $i} end)')"
}
N=0
# new_run <holdings-json>: a fresh run at pick_facts holding them, the only
# live run of its scope, each kept identity written beside its row as
# state-holding.sh --identity writes it.
new_run() {
    local d n t
    for d in "$KOTO_STORE"/sessions/coordinate-roadmap-plugin-system-*; do
        [ -d "$d" ] || continue
        n=${d##*/}
        grep -q workflow_cancelled "$d/koto-$n.state.jsonl" 2>/dev/null || log_end "$n"
    done
    N=$((N + 1))
    S="coordinate-roadmap-plugin-system-20260926T08$(printf %02d "$N")00Z"
    db_init
    db '.files["acme/widgets"][$k] = $t' --arg k "main:$RP" --arg t "$ROADMAP"
    db '.prs += [range(71; 74) | {repo: "acme/widgets", number: ., title: "w", body: "", state: "OPEN", isDraft: true,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/\(.)", headRefOid: $h, author: "alice", editor: null}]' \
        --arg h "$SHA_HEAD"
    found_session "$S" "$(roadmap_vars plugin-system)"
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$1" '.holdings = ($h | map(del(.identity)))
        | .run = [{key: "coordinator", value: "lane-coord", set_by: "lane-coord", set: "2026-09-26T08:00Z"},
                  {key: "role", value: "manager", set_by: "the human", set: "2026-09-26T08:00Z"}]')"
    log_to "$S" reconcile pick_facts
    for t in $(printf '%s' "$1" | jq -r '.[] | select(has("identity")) | .worker'); do
        printf '%s' "$1" | jq -c --arg t "$t" '.[] | select(.worker == $t) | .identity' > "$T/id.json"
        bash "$HERE/state-holding.sh" --session "$S" --topic "$t" --identity "$T/id.json" > /dev/null 2> "$T/id.err" \
            || bad "the identity of $t is kept" "$(cat "$T/id.err")"
    done
}
# pick <topic> [mode]: pick-facts.sh from the workspace; "<liveness> stopped:<bool> active:<n>".
pick() {
    (cd "$W" && NIWA_LISTING=$L NIWA_LIST_MODE=${2:-} bash "$HERE/pick-facts.sh" --session "$S" > /dev/null 2> "$T/pick.err") \
        || { echo "pick-facts failed: $(cat "$T/pick.err")"; return; }
    jq -r --arg w "$1" '(.holdings[] | select(.worker == $w) | "\(.liveness) stopped:\(.stopped)") + " active:\(.active)"' \
        "$KOTO_STORE/context/$S/coord/pick.json"
}
# rc <host|teardown> <topic> <holding-json> [claimed-json] [mode]: reconcile-check.sh's fact.
rc() {
    (cd "$W" && NIWA_LISTING=$L NIWA_LIST_MODE=${5:-} RECONCILE_READ_DEADLINE=5 \
        bash "$HERE/reconcile-check.sh" "$1" --topic "$2" --holding "$3" --claimed "${4:-[]}" 2> /dev/null)
}
# handover [mode]: handover-classify.sh's lines, joined by |.
handover() {
    (cd "$W" && NIWA_LISTING=$L NIWA_LIST_MODE=${1:-} KOTO_BIN="$T/koto-hc" bash "$HERE/handover-classify.sh" --session "$S" 2> "$T/hc.err") \
        | tr '\n' '|' | sed 's/|$//'
}
# locate <topic> [mode]: teardown-locate.sh's exit and its first line (stdout
# when it answered, the reason on stderr when it stopped).
locate() {
    local rc
    mkdir -p "$KOTO_STORE/context/$S"
    printf '%s' "$1" > "$KOTO_STORE/context/$S/teardown_topic"
    (cd "$W" && NIWA_LISTING=$L NIWA_LIST_MODE=${2:-} KOTO="$HERE/testdata/koto" bash "$HERE/teardown-locate.sh" --session "$S" > "$T/loc.out" 2> "$T/loc.err")
    rc=$?
    if [ "$rc" = 2 ]; then
        printf '%s %s' "$rc" "$(head -n 1 "$T/loc.err" | sed 's/^teardown-locate: //')"
    else
        printf '%s %s' "$rc" "$(tr '\n' ' ' < "$T/loc.out" | sed 's/ $//')"
    fi
}
# offpath <holdings-json> [mode]: off-path-facts.sh on feat-x's landed pull
# request in the board helpers' plugin tree, its holdings the ones given;
# prints "<exit> <verdict> <instance>".
offpath() {
    (
        T="$T/op"; rm -rf "$T"; mkdir -p "$T"
        . "$HERE/testdata/board/helpers.sh" > /dev/null
        bt_setup
        cp "$HERE/off-path-facts.sh" "$HERE/unit-prs.sh" "$HERE/worker-join.sh" "$PS/"
        S=coordinate-demo-20261201T100001Z
        bt_run "$S" "readable merge:permit close:permit teardown:permit release:permit"
        bt_enter "$S" wait
        bt_evidence "$S" wait '{"event":"off-path","unit":"feat-x","report":"merged by hand"}'
        bt_enter "$S" off_path_facts
        printf '%s\n' "$1" > "$BT_STATE/holdings"
        MC=cccccccccccccccccccccccccccccccccccccccc
        PRJ=$(jq -nc --arg m "$MC" --arg h "$MOVED" '{number: 71, state: "MERGED", isDraft: false, isCrossRepository: false,
            baseRefName: "main", headRefName: "feat/x", headRefOid: $h, mergeCommit: {oid: $m}, mergedBy: {login: "alice"},
            mergedAt: "2026-12-01T10:00:00Z"}')
        printf '%s\n' "$PRJ" > "$GH_BOARD_DIR/prview-71.out"
        printf '[%s]\n' "$PRJ" > "$GH_BOARD_DIR/prlist.out"
        echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
        jq -nc '{status: "behind"}' > "$GH_BOARD_DIR/compare-main...$MC.out"
        OUT=$(cd "$W" && NIWA_LISTING=$L NIWA_LIST_MODE=${2:-} bash "$PS/off-path-facts.sh" --session "$S" 2> "$T/err")
        RC=$?
        printf '%s %s %s' "$RC" "$(printf '%s' "$OUT" | cut -d' ' -f1)" \
            "$(jq -r '.instance // "-"' "$KOTO_BOARD_DIR/sessions/$S/ctx/coord__off_path_facts.json" 2>/dev/null || echo -)"
    )
}

echo "== one listing, one holding, three ways =="
SX=feat_x-''0000abcd
IDX=$(kid "$SX" "$DID")
HX=$(hrow feat-x 71 "$IDX")
OPH=$(jq -nc --argjson h "$HX" '[$h | .pull_request = "[#71](https://github.com/acme/widgets/pull/71)" | .branch = "feat/x"]')
# Listed: its instance directory on disk and its Claude job working.
listing "$(lrow "$SX" "$DID")" "$(lrow other-0000eeee "$DID2")"
mkdir -p "$W/ws+$SX"
nojobs; cjob a1a1a1a1 "$SX" working
new_run "[$HX]"
eq "the kept identity reads back from the record" "$DID $SX" \
    "$(bash "$HERE/state-holding.sh" --session "$S" --topic feat-x --read | jq -r '"\(.identity.dispatch_id) \(.identity.session_name)"')"
eq "live: pick counts the worker" "live stopped:false active:1" "$(pick feat-x)"
eq "live: reconcile host finds it" "found false" "$(rc host feat-x "$HX" | jq -r '"\(.state) \(.stopped)"')"
eq "live: reconcile teardown is not confirmed, the instance listed" "not_confirmed the instance is still listed" \
    "$(rc teardown feat-x "$HX" | jq -r '"\(.verdict) \(.reason)"')"
eq "live: the handover reads it live" "live feat-x lane-coord" "$(handover)"
eq "live: off-path records its instance present" "0 landed present" "$(offpath "$OPH")"
eq "live: the locator finds the listed instance" "0 found instance $W/ws+$SX topic feat-x" "$(locate feat-x)"

# Gone: removed from a good listing, its directory off the disk, no job.
listing "$(lrow other-0000eeee "$DID2")"
rm -r "$W/ws+$SX"
nojobs
new_run "[$HX]"
eq "gone: pick frees the slot" "gone stopped:false active:0" "$(pick feat-x)"
eq "gone: reconcile host misses it" "missed" "$(rc host feat-x "$HX" | jq -r .state)"
eq "gone: reconcile teardown confirms" "confirmed" "$(rc teardown feat-x "$HX" | jq -r .verdict)"
eq "gone: the handover records it missing after its re-read" "missing feat-x" "$(handover)"
eq "gone: off-path records its instance gone" "0 landed gone" "$(offpath "$OPH")"
eq "gone: the locator finds no instance" "5 absent instance - topic feat-x" "$(locate feat-x)"

# Half made or half removed: niwa lists the instance with a state and no
# session name, and it holds no worker. No reader counts it as one; the
# locator still finds the directory to take down.
for st in half-made half-removed; do
    listing "$(jq -nc --arg n "ws+$SX" --arg p "$W/ws+$SX" --arg s "$st" '{name: $n, path: $p, ephemeral: false, accepts_session_messages: false, state: $s}')"
    mkdir -p "$W/ws+$SX"
    nojobs
    new_run "[$HX]"
    eq "$st: pick frees the slot" "gone stopped:false active:0" "$(pick feat-x)"
    eq "$st: reconcile host misses it" "missed" "$(rc host feat-x "$HX" | jq -r .state)"
    eq "$st: reconcile teardown is not confirmed, the directory on disk" "not_confirmed its instance directory is still on disk" \
        "$(rc teardown feat-x "$HX" | jq -r '"\(.verdict) \(.reason)"')"
    eq "$st: the handover records it missing after its re-read" "missing feat-x" "$(handover)"
    eq "$st: off-path records its instance gone" "0 landed gone" "$(offpath "$OPH")"
    eq "$st: the locator finds the directory left" "0 found instance $W/ws+$SX topic feat-x" "$(locate feat-x)"
    rm -r "$W/ws+$SX"
done
# Two left for the one topic: neither is this teardown's for sure.
listing "$(jq -nc --arg w "$W" '{name: "ws+feat_x-''0000aaaa", path: ($w + "/ws+feat_x-''0000aaaa"), state: "half-made"}')" \
    "$(jq -nc --arg w "$W" '{name: "ws+feat_x-''0000bbbb", path: ($w + "/ws+feat_x-''0000bbbb"), state: "half-removed"}')"
new_run "[$(hrow feat-x 71)]"
eq "two left behind: the locator stops, nothing decided" "2 niwa list does not say which unfinished instance is feat-x's" "$(locate feat-x)"
# Still being made: nobody can tell yet, so no reader frees or confirms.
listing "$(jq -nc --arg n "ws+$SX" --arg p "$W/ws+$SX" '{name: $n, path: $p, state: "being-made"}')"
new_run "[$HX]"
eq "being-made: pick reads it unknown and keeps the slot" "unknown stopped:false active:1" "$(pick feat-x)"
eq "being-made: reconcile host is not verified, saying why" "not_verified niwa is still making its instance" \
    "$(rc host feat-x "$HX" | jq -r '"\(.status) \(.reason)"')"
eq "being-made: the handover records it pending" "pending feat-x" "$(handover)"
eq "being-made: off-path refuses" "2  -" "$(offpath "$OPH")"
grep -q "niwa is still making an instance for feat-x" "$T/op/err" && ok "  ... saying niwa is still making it" \
    || bad "  ... saying niwa is still making it" "$(cat "$T/op/err")"
listing "$(lrow other-0000eeee "$DID2")"

# Unreadable: the listing fails; the directory still off the disk and no job,
# so only the listing stands between a reader and a teardown.
new_run "[$HX]"
eq "unreadable: pick reads it unknown and keeps the slot" "unknown stopped:false active:1" "$(pick feat-x fail)"
eq "unreadable: reconcile host is not verified" "not_verified" "$(rc host feat-x "$HX" '[]' fail | jq -r .status)"
eq "unreadable: reconcile teardown is not verified, never confirmed" "not_verified null" \
    "$(rc teardown feat-x "$HX" '[]' fail | jq -r '"\(.status) \(.verdict)"')"
eq "unreadable: the handover records it pending" "pending feat-x" "$(handover fail)"
eq "unreadable: off-path refuses" "2  -" "$(offpath "$OPH" fail)"
grep -q "listing can't be read (listing-failed)" "$T/op/err" && ok "  ... saying the listing can't be read" \
    || bad "  ... saying the listing can't be read" "$(cat "$T/op/err")"
case "$(locate feat-x fail)" in
    "2 niwa list could not be read"*) ok "unreadable: the locator stops, nothing decided" ;;
    *) bad "unreadable: the locator stops, nothing decided" "$(cat "$T/loc.err")" ;;
esac

echo "== two topics sharing 40 characters, paired by their kept identities =="
P40=abcdefghij-abcdefghij-abcdefghij-abcdefgh
SL=abcdefghij_abcdefghij_abcdefghij_abcdefg
SA="$SL-aaaaaaaa" SB="$SL-bbbbbbbb"
listing "$(lrow "$SA" "$DID")" "$(lrow "$SB" "$DID2")"
nojobs; cjob b1b1b1b1 "$SA" "done"; cjob b2b2b2b2 "$SB" working
HA=$(hrow "$P40-one" 72 "$(kid "$SA" "$DID")")
HB=$(hrow "$P40-two" 73 "$(kid "$SB" "$DID2")")
CA=$(jq -nc --argjson h "$HB" '[$h.identity]') CB=$(jq -nc --argjson h "$HA" '[$h.identity]')
new_run "[$HA, $HB]"
eq "reconcile host: the one whose job finished is found and stopped" "found true /ws+$SA" \
    "$(rc host "$P40-one" "$HA" "$CA" | jq -r '"\(.state) \(.stopped) \(.path | sub(".*(?=/ws[+])"; ""))"')"
eq "  ... its sibling, its job working, found and not stopped" "found false /ws+$SB" \
    "$(rc host "$P40-two" "$HB" "$CB" | jq -r '"\(.state) \(.stopped) \(.path | sub(".*(?=/ws[+])"; ""))"')"
eq "pick-facts: the stopped one holds no slot, the live one does" "live stopped:true active:1|live stopped:false active:1" \
    "$(pick "$P40-one")|$(pick "$P40-two")"
eq "the handover: the stopped one pending, the live one live" "live $P40-two lane-coord|pending $P40-one" \
    "$(handover | tr '|' '\n' | LC_ALL=C sort | tr '\n' '|' | sed 's/|$//')"
eq "the locator: each topic finds its own instance" "0 found instance $W/ws+$SA topic $P40-one|0 found instance $W/ws+$SB topic $P40-two" \
    "$(locate "$P40-one")|$(locate "$P40-two")"
# Only the first is listed: its sibling's shared slug must not find it.
listing "$(lrow "$SA" "$DID")"
eq "the locator, one listed: it is found, its sibling absent" "0 found instance $W/ws+$SA topic $P40-one|5 absent instance - topic $P40-two" \
    "$(locate "$P40-one")|$(locate "$P40-two")"
listing "$(lrow "$SA" "$DID")" "$(lrow "$SB" "$DID2")"

echo "== no kept identity: two finished jobs under the shared slug =="
nojobs; cjob c1c1c1c1 "$SA" "done"; cjob c2c2c2c2 "$SB" "done"
HN=$(hrow "$P40-one" 72)
new_run "[$HN]"
eq "reconcile host: ambiguous and not stopped" "ambiguous false" "$(rc host "$P40-one" "$HN" | jq -r '"\(.state) \(.stopped)"')"
eq "pick-facts: unknown and not stopped, the slot kept" "unknown stopped:false active:1" "$(pick "$P40-one")"
case "$(locate "$P40-one")" in
    "2 niwa list does not say which instance is the worker of $P40-one"*) ok "the locator: ambiguous, it stops rather than pick a row" ;;
    *) bad "the locator: ambiguous, it stops rather than pick a row" "$(cat "$T/loc.out" "$T/loc.err")" ;;
esac

done_tests reader-agreement
