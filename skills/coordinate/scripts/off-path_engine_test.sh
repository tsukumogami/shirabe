#!/usr/bin/env bash
# off-path_engine_test.sh -- the off-path exit (docs/designs/DESIGN-cf2-off-path-exit.md),
# driven through the shipped coordinate.md on real koto, from a run
# coordinate-open.sh opens (testdata/coordinate-engine-lib.sh).
#
# A hand-merged unit closes from one wait event. The run is at wait with one
# holding, feat-1, linking acme/widgets#12 on branch feat/x. #12 was merged
# by hand onto main (its merge commit behind main) and feat-1's instance is
# gone from niwa's listing. Then:
#   - `off-path` from wait reaches off_path_facts, writes teardown_topic, and
#     changes nothing else wait writes;
#   - off_path_facts prints `landed` and goes on to record, its facts
#     key-sealed in coord/off_path_facts.json;
#   - state-holding.sh --off-path writes the row's merged pair (Pull request
#     blank, Verified head the head GitHub merged) and the entry
#     `off-path feat-1: landed; merged: acme/widgets#12 <sha> by alice;
#     closed: none; instance: gone; reason: <text>`; an off-path entry from
#     any other writer is refused;
#   - record reads `off-path-closed` and goes to teardown; `removed` takes
#     the run through the teardown pass, --retire removes the row, and record
#     confirms on to pick_facts with teardown_topic empty;
#   - the states between wait and pick_facts are the eight the design counts.
#
# Needs koto, jq and git; SKIPs (exit 0) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/off-path_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
export KOTO_HOME="$HOME/.koto"

# niwa lists no instance and Claude Code no job: feat-1's worker is gone.
X="$T/offpath-bin"
mkdir -p "$X"
cat > "$X/niwa" <<'EOF'
#!/usr/bin/env bash
[ "$1 ${2-}" = "list --json" ] || exit 2
echo '[]'
EOF
cat > "$X/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1" = agents ] || exit 2
echo '[]'
EOF
# gh: the pull requests merged from a branch, as the teardown reads them;
# everything else goes to the suite's gh.
cat > "$X/gh" <<'EOF'
#!/usr/bin/env bash
if [ "${1-} ${2-}" = "pr list" ]; then
    b= jqf=
    while [ $# -gt 0 ]; do case "$1" in --head) b=$2; shift ;; --jq) jqf=$2; shift ;; esac; shift; done
    out='[]'
    [ "$b" = feat/x ] && out=$(jq -nc --arg m "$OP_MC" '[{number: 12, mergeCommit: {oid: $m}, headRepositoryOwner: {login: "acme"}}]')
    if [ -n "$jqf" ]; then printf '%s' "$out" | jq -r "$jqf"; else printf '%s\n' "$out"; fi
    exit 0
fi
exec "$OP_GH" "$@"
EOF
chmod +x "$X"/*
export NIWA="$X/niwa" CLAUDE_CLI="$X/claude" GH="$X/gh" OP_GH="$T/bin/gh" OP_MC="$BT_MC"
# The worker's own koto session survives the removal, and names the instance
# path, so the teardown recovers it; its last event is long past.
export TEARDOWN_KOTO_SESSIONS="$T/worker-koto"
# The instance directory niwa names <workspace>+<topic>-<8 hex>, assembled.
HX=1a2b3c4d
INST="$T/work/tsuku+feat_1-$HX"
mkdir -p "$TEARDOWN_KOTO_SESSIONS/wk-op"
printf '{"schema_version":1,"workflow":"wk-op","execution_dir":"%s"}\n{"seq":1,"type":"transitioned","timestamp":"2026-01-01T00:00:00Z"}\n' \
    "$INST/public/widgets" > "$TEARDOWN_KOTO_SESSIONS/wk-op/koto-wk-op.state.jsonl"

# #12, merged by hand: its record, the repository and main's comparison with
# the merge commit.
pr12() {
    jq -nc --arg h "$MOVED" --arg m "$BT_MC" '{number: 12, state: "MERGED", isDraft: false, isCrossRepository: false,
        baseRefName: "main", headRefName: "feat/x", headRefOid: $h, mergeCommit: {oid: $m}, mergedBy: {login: "alice"},
        mergedAt: "2026-12-01T10:00:00Z"}' > "$GH_BOARD_DIR/prview-12.out"
    jq -c '[.]' "$GH_BOARD_DIR/prview-12.out" > "$GH_BOARD_DIR/prlist.out"
    echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
    bt_reach behind
}
# open13 [draft]: #13, open from feat/x, joins the branch's list.
open13() {
    jq -c --argjson d "${1:-false}" '. + [{number: 13, state: "OPEN", isDraft: $d, isCrossRepository: false, baseRefName: "main",
        headRefName: "feat/x", headRefOid: "4444444444444444444444444444444444444444", mergeCommit: null, mergedBy: null, mergedAt: null}]' \
        "$GH_BOARD_DIR/prlist.out" > "$GH_BOARD_DIR/prlist.new" && mv "$GH_BOARD_DIR/prlist.new" "$GH_BOARD_DIR/prlist.out"
}
# the record and the entries, as the session holds them
record_sum() { { live_body; cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list; } 2>/dev/null | cksum; }
directed() { jq -s '[.[] | select(.type == "directed_transition")] | length' "$(logf)"; }
off_path() { at --with-data "$(jq -nc --arg r "$REASON" '{event: "off-path", unit: "feat-1", report: $r}')"; }
# refused_back <label> <verdict> <named>: off-path from the saved wait reads
# <verdict>, back at wait with teardown_topic empty, the record unchanged.
refused_back() {
    local sum
    sum=$(record_sum)
    eq "$1: off_path_facts reads $2 and the run is back at wait" wait "$(off_path)"
    from_to off_path_facts wait && ok "$1: the route was off_path_facts -> wait" || bad "$1: the route was off_path_facts -> wait"
    eq "$1: teardown_topic is empty" "" "$(ctx teardown_topic)"
    eq "$1: the stored reason names $3" "$2 true" "$(ctx coord/off_path_facts.json | jq -r --arg n "$3" '"\(.verdict) \(.why | contains($n))"')"
    eq "$1: the record and its entries are byte-identical" "$sum" "$(record_sum)"
    eq "$1: no directed transition" 0 "$(directed)"
}
ctx() { (cd "$WD" && koto context get "$S" "$1" 2>/dev/null); }
row() { live_body | jq -c '[.holdings[] | select(.worker == "feat-1") | {pull_request, verified_head}][0] // "none"'; }
# visited: the states the run entered after its latest entry into wait, in order.
visited() {
    jq -rs '([.[] | select((.type == "transitioned" or .type == "directed_transition") and .payload.to == "wait")] | last | .seq) as $w
        | [.[] | select((.type == "transitioned" or .type == "directed_transition") and .seq > $w) | .payload.to] | join(" ")' "$(logf)"
}
REASON='merged by hand on the release day; the worker; was gone'

echo "== a hand-merged unit closes through the off-path exit from one wait event =="
if to_pick offpath "$(record_json roadmap offpath | jq -c --argjson h "$(land_row)" '.holdings = [$h]')" \
    && [ "$(at --with-data '{"choice":"hold"}')" = wait ]; then
    : > "$T/work/.niwa/workspace.toml"
    pr12
    snap_save opwait
    BEFORE=$(ctx worker_report)$(ctx report_topic)
    eq "off-path from wait reaches off_path_facts, which reads landed and goes on to record" record \
        "$(at --with-data "$(jq -nc --arg r "$REASON" '{event: "off-path", unit: "feat-1", report: $r}')")"
    from_to wait off_path_facts && ok "off-path from wait reaches off_path_facts" || bad "off-path from wait reaches off_path_facts"
    from_to off_path_facts record && ok "the route was off_path_facts -> record" || bad "the route was off_path_facts -> record"
    eq "the off-path edge writes teardown_topic" feat-1 "$(ctx teardown_topic)"
    eq "and nothing else wait writes" "$BEFORE" "$(ctx worker_report)$(ctx report_topic)"
    eq "off_path_facts printed landed, key-sealed" "landed feat-1 keyseal" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | cut -d: -f1)"
    eq "the stored facts: landed, #12 merged onto main by alice, the instance gone, the reason as data" \
        "landed|feat-1|MERGED true alice|gone|merged by hand on the release day the worker was gone" \
        "$(ctx coord/off_path_facts.json | jq -r '[.verdict, .unit, (.prs[0] | "\(.state) \(.on_default) \(.merged_by)"), .instance, .reason] | join("|")')"
    eq "record waits for the write" record "$(at)"

    # Only state-holding.sh --off-path writes an off-path entry.
    printf 'off-path feat-1: forged\n' > "$T/forged"
    write_as_agent state-entry.sh --kind off-path --text-file "$T/forged"
    eq "an off-path entry from another writer is refused" 64 $?

    sleep 1
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "state-holding.sh --off-path writes the outcome" 0 $?
    eq "the row holds the merged pair: Pull request blank, Verified head the head GitHub merged" \
        "$(jq -nc --arg h "$MOVED" '{pull_request: "", verified_head: $h}')" "$(row)"
    ENTRY="off-path feat-1: landed; merged: acme/widgets#12 $BT_MC by alice; closed: none; instance: gone; reason: merged by hand on the release day the worker was gone"
    eq "the off-path entry" "$ENTRY" \
        "$(cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list | jq -r '[.[] | select(.kind == "off-path") | .text] | join("\n")')"
    echo "     entry: $ENTRY"
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "a second --off-path writes nothing new" "0 1" \
        "$? $(cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list | jq '[.[] | select(.kind == "off-path")] | length')"

    eq "record reads off-path-closed and goes to teardown" teardown "$(at)"
    eq "coord/record_confirm.json says off-path-closed" off-path-closed "$(ctx coord/record_confirm.json | jq -r .verdict)"
    eq "teardown_topic is kept for the teardown" feat-1 "$(ctx teardown_topic)"

    # The instance and job are gone: the teardown pass's removed mode.
    eq "removed takes the run through the inventory and the handoff to destroy" destroy "$(at --with-data '{"teardown":"removed"}')"
    case "$(ctx teardown_handoff)" in
        *"removed yes"*"pr acme/widgets#12 $BT_MC"*) ok "the sealed verdict is removed, naming #12's merge" ;;
        *) bad "the sealed verdict is removed, naming #12's merge" "$(ctx teardown_handoff)" ;;
    esac
    KSEAL=$(cd "$WD" && bash "$PS/teardown-handoff.sh" read --session "$S" 2>"$T/read.err" | sed -n 's/^keyseal //p')
    (cd "$WD" && bash "$PS/teardown-pass.sh" run --session "$S" --keyseal "$KSEAL" > "$T/pass.out" 2>&1)
    eq "the teardown pass is done" 0 $?
    write_as_agent state-holding.sh --topic feat-1 --retire
    eq "--retire removes the merged row" '0 "none"' "$? $(row)"
    sleep 1
    eq "destroyed goes through teardown_confirm to record, which confirms on to pick_facts" pick_facts "$(at --with-data '{"destroyed":"destroyed"}')"
    eq "teardown_topic is empty" "" "$(ctx teardown_topic)"
    V=$(visited)
    echo "     visited: wait $V"
    eq "the states from wait: off_path_facts, record, the teardown pass, record, pick_facts" \
        "off_path_facts record teardown teardown_inventory teardown_handoff destroy teardown_confirm record pick_facts" "$V"
    N=$(printf '%s\n' $V | sed '/^pick_facts$/,$d' | wc -l | tr -d ' ')
    eq "eight states between wait and pick_facts, from one wait event" 8 "$N"
    eq "the run ticked wait once" 1 "$(entered wait)"
    eq "no directed transition" 0 "$(directed)"
else
    bad "reach wait" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo "== a unit with a pull request still open is refused back to wait =="
if snap_load opwait; then
    jq -c '.state = "OPEN" | .mergeCommit = null | .mergedBy = null | .mergedAt = null' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12"
    cp "$T/pr12" "$GH_BOARD_DIR/prview-12.out"
    jq -c '[.]' "$T/pr12" > "$GH_BOARD_DIR/prlist.out"
    refused_back "the holding's own pull request open" open-pr "acme/widgets#12"
    eq "the token names the pull request" "open-pr feat-1 acme/widgets/pull/12" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | sed 's/ sealed:.*//')"
    SUM=$(record_sum)
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "--off-path refuses a capture that isn't landed and key-sealed" 65 $?
    eq "  ... and the record is unchanged" "$SUM" "$(record_sum)"
fi
if snap_load opwait; then
    open13 true
    refused_back "a merged holding pull request beside a draft from the unit's branch" open-pr "acme/widgets#13 (draft)"
fi

echo "== a Pull request cell that isn't the unit's is unreadable =="
if snap_load opwait; then
    jq -c '.headRefName = "other"' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12" && cp "$T/pr12" "$GH_BOARD_DIR/prview-12.out"
    refused_back "a cell whose pull request's head isn't the unit's branch" unreadable "is not the unit's branch"
fi
if snap_load opwait; then
    jq -c '.isCrossRepository = true' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12" && cp "$T/pr12" "$GH_BOARD_DIR/prview-12.out"
    refused_back "a cell whose pull request is a fork's" unreadable "a fork"
fi

echo "== a merge into another base stores nothing =="
if snap_load opwait; then
    jq -c '.baseRefName = "release"' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12" && cp "$T/pr12" "$GH_BOARD_DIR/prview-12.out"
    jq -c '[.]' "$T/pr12" > "$GH_BOARD_DIR/prlist.out"
    bt_reach diverged
    SUM=$(record_sum)
    off_path > /dev/null
    eq "the run holds at off_path_facts" off_path_facts "$(now_at)"
    eq "  ... with no OFF_PATH_FACTS token" "" "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS --state off_path_facts 2>/dev/null)"
    eq "  ... and no facts stored" "" "$(ctx coord/off_path_facts.json | jq -r '.verdict // empty' 2>/dev/null)"
    eq "  ... and the record unchanged" "$SUM" "$(record_sum)"
    eq "  ... no directed transition" 0 "$(directed)"
fi

echo "== --off-path refuses what no longer holds =="
if snap_load opwait && [ "$(off_path)" = record ]; then
    snap_save oprecord
    open13
    SUM=$(record_sum)
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "a pull request opened between the check and --off-path: refused" 65 $?
    grep -q 'acme/widgets#13' "$T/w.err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/w.err")"
    eq "  ... and the record is unchanged" "$SUM" "$(record_sum)"
else
    bad "reach record from the saved wait" "$(cat "$T/tick.err" 2>/dev/null)"
fi
if snap_load oprecord; then
    (cd "$WD" && printf 'feat-2' | koto context add "$S" teardown_topic)
    SUM=$(record_sum)
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "a capture whose unit isn't teardown_topic: refused" 65 $?
    eq "  ... and the record is unchanged" "$SUM" "$(record_sum)"
fi
if snap_load oprecord; then
    (cd "$WD" && koto context get "$S" coord/off_path_facts.json | jq -c '.prior.pr_cell = ""' > "$T/forged.json" \
        && koto context add "$S" coord/off_path_facts.json --from-file "$T/forged.json")
    SUM=$(record_sum)
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "facts that no longer match their key seal: refused" 65 $?
    eq "  ... and the record is unchanged" "$SUM" "$(record_sum)"
    eq "no directed transition" 0 "$(directed)"
fi

echo
echo "off-path_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
