#!/usr/bin/env bash
# off-path_engine_test.sh -- the off-path exit (docs/designs/current/DESIGN-cf2-off-path-exit.md),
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
#   - the states between wait and pick_facts are the eight the design counts;
#   - a merge into another base closes as ended, and a closed pull request
#     citing another session's settled judgment about the unit as handled:
#     --off-path writes only the entry, leaving the row's cells, and --retire
#     removes the unmerged row after the teardown pass, refusing while a pull
#     request is open;
#   - a decision about another unit or one koto can't find reads
#     bad-decision, and a live worker whose branch is ahead with no merge
#     carrying it reads unmerged-work, each back at wait with nothing written;
#   - a unit no holding names reads unknown-topic, and a branch list of 100
#     reads unreadable, each back at wait with nothing written;
#   - on a record of 400 older entries, with each entry read slowed to 0.1 s,
#     one koto next confirms the close inside koto's 30-second action limit,
#     reading only the entry written since the check;
#   - a landed write whose pull request changes before the record check
#     (#12's merge commit off main): the check reads conflict, the run is at
#     record_conflict with teardown_topic empty and a directive naming
#     --off-path --withdraw, and the withdrawal puts the row and Side effects
#     (its merge row for #12 included) back byte for byte, with a `withdrawn`
#     entry after the outcome's, idempotently and with no directed transition.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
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
cat "$OP_NIWA_LIST" 2>/dev/null || echo '[]'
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
    [ "$b" = feat/x ] && [ -z "${OP_NOMERGE-}" ] && out=$(jq -nc --arg m "$OP_MC" '[{number: 12, mergeCommit: {oid: $m}, headRepositoryOwner: {login: "acme"}}]')
    if [ -n "$jqf" ]; then printf '%s' "$out" | jq -r "$jqf"; else printf '%s\n' "$out"; fi
    exit 0
fi
exec "$OP_GH" "$@"
EOF
chmod +x "$X"/*
export NIWA="$X/niwa" CLAUDE_CLI="$X/claude" GH="$X/gh" OP_GH="$T/bin/gh" OP_MC="$BT_MC" OP_NIWA_LIST="$T/niwa-list"
# The worker's own koto session survives the removal in koto's store, and names
# the instance path, so the teardown finds it and asks koto for its open
# questions; its last event is long past.
export TEARDOWN_KOTO_SESSIONS="$KOTO_HOME/sessions"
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
# the record and the entries, as the session holds them, compared whole
# (byte for byte) rather than through a checksum tool the runner may lack
record_sum() { { live_body; cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list; } 2>/dev/null; }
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
    from_to wait resume_read && from_to resume_read off_path_facts && ok "off-path from wait reaches off_path_facts" || bad "off-path from wait reaches off_path_facts"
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
    eq "removed takes the run through the handoff to destroy" destroy "$(at --with-data '{"teardown":"removed"}')"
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
        "resume_read off_path_facts record teardown teardown_handoff destroy teardown_confirm record pick_facts" "$V"
    N=$(printf '%s\n' $V | sed '/^pick_facts$/,$d' | wc -l | tr -d ' ')
    eq "eight states between wait and pick_facts, resume_read first, from one wait event" 8 "$N"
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

echo "== a unit that ended with nothing merged onto main closes as ended =="
# closed12 [base]: #12 merged into <base> (closed unmerged when empty), and
# the teardown's merged-pull-request list empty.
closed12() {
    if [ -n "${1-}" ]; then
        jq -c --arg b "$1" '.baseRefName = $b' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12"
        bt_reach diverged
    else
        jq -c '.state = "CLOSED" | .mergeCommit = null | .mergedBy = null | .mergedAt = null' "$GH_BOARD_DIR/prview-12.out" > "$T/pr12"
    fi
    cp "$T/pr12" "$GH_BOARD_DIR/prview-12.out"
    jq -c '[.]' "$T/pr12" > "$GH_BOARD_DIR/prlist.out"
    export OP_NOMERGE=1
}
off_path_cite() { at --with-data "$(jq -nc --arg r "$REASON" --arg d "$1" '{event: "off-path", unit: "feat-1", report: $r, decision: $d}')"; }
entries_offpath() { cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list | jq -r '[.[] | select(.kind == "off-path") | .text] | join("\n")'; }
# closes_to_pick <label> <verdict> <entry>: from record, --off-path writes only
# the entry, and the run goes through the teardown pass and --retire to pick_facts.
closes_to_pick() {
    local prior
    prior=$(row)
    eq "$1: off_path_facts printed $2, key-sealed" "$2 feat-1 keyseal" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | cut -d: -f1)"
    sleep 1
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "$1: state-holding.sh --off-path writes the entry" 0 $?
    eq "$1: the row's cells are as they were" "$prior" "$(row)"
    eq "$1: the off-path entry" "$3" "$(entries_offpath)"
    echo "     entry: $3"
    eq "$1: record reads off-path-closed and goes to teardown" teardown "$(at)"
    eq "$1: removed goes to destroy" destroy "$(at --with-data '{"teardown":"removed"}')"
    KSEAL=$(cd "$WD" && bash "$PS/teardown-handoff.sh" read --session "$S" 2>"$T/read.err" | sed -n 's/^keyseal //p')
    (cd "$WD" && bash "$PS/teardown-pass.sh" run --session "$S" --keyseal "$KSEAL" > "$T/pass.out" 2>&1)
    eq "$1: the teardown pass is done" 0 $?
    cp "$GH_BOARD_DIR/prlist.out" "$T/prlist.keep"
    open13
    write_as_agent state-holding.sh --topic feat-1 --retire
    eq "$1: --retire with a pull request opened since: refused" 65 $?
    grep -q 'acme/widgets#13' "$T/w.err" && ok "$1:   ... naming it" || bad "$1:   ... naming it" "$(cat "$T/w.err")"
    cp "$T/prlist.keep" "$GH_BOARD_DIR/prlist.out"
    write_as_agent state-holding.sh --topic feat-1 --retire
    eq "$1: --retire removes the unmerged row" '0 "none"' "$? $(row)"
    sleep 1
    eq "$1: destroyed goes on to pick_facts" pick_facts "$(at --with-data '{"destroyed":"destroyed"}')"
    eq "$1: no directed transition" 0 "$(directed)"
}
if snap_load opwait; then
    closed12 release
    eq "a merge into release: off_path_facts reads ended and goes on to record" record "$(off_path)"
    closes_to_pick "merged into release" ended \
        "off-path feat-1: ended; merged: none; closed: acme/widgets#12 into release; instance: gone; reason: merged by hand on the release day the worker was gone"
    unset OP_NOMERGE
fi

echo "== a unit closed with a cited decision closes as handled =="
# A decision another session recorded, after the run opened: a settled
# judgment by bob about unit feat-1.
printf -- '---\nname: dir\nversion: "1.0"\ninitial_state: open\nstates:\n  open:\n    transitions:\n      - target: done\n  done:\n    terminal: true\n---\n## open\nOpen.\n## done\nDone.\n' > "$T/dir.md"
decide() { # decide <session> <pointer>: prints the decision's id
    (cd "$WD" && { koto status "$1" > /dev/null 2>&1 || koto init "$1" --template "$T/dir.md" > /dev/null; } \
        && koto decisions record "$1" --kind judgment --outcome settled --by person:bob --surface relay \
            --link 'https://github.com/acme/widgets/issues/1#issuecomment-1' --reason "not needed any more" \
            --subject what=close --subject "pointer=$2") | jq -r '.id // .decision.id // empty'
}
if snap_load opwait; then
    closed12
    DID=$(decide dir-op unit:feat-1)
    [ -n "$DID" ] && ok "a decision recorded in dir-op ($DID)" || bad "a decision recorded in dir-op" "$DID"
    eq "a closed pull request citing it: off_path_facts reads handled and goes on to record" record "$(off_path_cite "dir-op $DID")"
    closes_to_pick "closed, with the decision" handled \
        "off-path feat-1: handled; merged: none; closed: acme/widgets#12; instance: gone; reason: merged by hand on the release day the worker was gone; decided by person bob via relay (dir-op $DID): \"not needed any more\""
    unset OP_NOMERGE
fi

echo "== a decision that doesn't hold is refused back to wait =="
if snap_load opwait; then
    closed12
    DID=$(decide dir-op2 unit:feat-2)
    sum=$(record_sum)
    eq "a decision about another unit: back at wait" wait "$(off_path_cite "dir-op2 $DID")"
    eq "  ... bad-decision wrong-unit" "bad-decision feat-1 wrong-unit" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | sed 's/ sealed:.*//')"
    eq "  ... teardown_topic is empty" "" "$(ctx teardown_topic)"
    eq "  ... the record and its entries are byte-identical" "$sum" "$(record_sum)"
    eq "  ... no directed transition" 0 "$(directed)"
    unset OP_NOMERGE
fi
if snap_load opwait; then
    closed12
    sum=$(record_sum)
    eq "a decision koto can't find: back at wait" wait "$(off_path_cite "dir-none 000000000009")"
    eq "  ... bad-decision not-found" "bad-decision feat-1 not-found" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | sed 's/ sealed:.*//')"
    eq "  ... the record and its entries are byte-identical" "$sum" "$(record_sum)"
    unset OP_NOMERGE
fi

echo "== a live worker's unmerged branch is refused back to wait =="
if snap_load opwait; then
    closed12
    echo "[{\"session_name\": \"feat_1-$HX\", \"path\": \"$INST\"}]" > "$T/niwa-list"
    jq -nc '{ref: "refs/heads/feat/x", object: {sha: "3333333333333333333333333333333333333333"}}' > "$GH_BOARD_DIR/ref.out"
    echo '{"ahead_by": 2, "status": "ahead"}' > "$GH_BOARD_DIR/compare-main...3333333333333333333333333333333333333333.out"
    refused_back "a closed pull request, the instance present and its branch two ahead" unmerged-work "holds 2 commits"
    rm -f "$T/niwa-list"
    unset OP_NOMERGE
fi

echo "== a unit no holding names is unknown-topic, back at wait =="
if snap_load opwait; then
    sum=$(record_sum)
    eq "off-path for feat-9, which no Holdings row names: back at wait" wait \
        "$(at --with-data "$(jq -nc --arg r "$REASON" '{event: "off-path", unit: "feat-9", report: $r}')")"
    from_to off_path_facts wait && ok "  ... the route was off_path_facts -> wait" || bad "  ... the route was off_path_facts -> wait"
    eq "  ... the token is unknown-topic feat-9" "unknown-topic feat-9" \
        "$(cd "$WD" && bash "$PS/coord-log.sh" capture --session "$S" --name OFF_PATH_FACTS | sed 's/ sealed:.*//')"
    eq "  ... the stored reason names it" "unknown-topic true" \
        "$(ctx coord/off_path_facts.json | jq -r '"\(.verdict) \(.why | contains("feat-9"))"')"
    eq "  ... teardown_topic is empty" "" "$(ctx teardown_topic)"
    eq "  ... the record and its entries are byte-identical" "$sum" "$(record_sum)"
    eq "  ... no directed transition" 0 "$(directed)"
fi

echo "== a branch list that may be cut short is unreadable, back at wait =="
if snap_load opwait; then
    jq -c '[range(1; 101) as $n | . + {number: $n}]' "$GH_BOARD_DIR/prview-12.out" > "$GH_BOARD_DIR/prlist.out"
    refused_back "a branch list of exactly 100" unreadable "may be cut short"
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

echo "== the close is confirmed in one tick on a record of several hundred entries (shirabe#2976) =="
# koto stops an action at 30 seconds. 400 entries from long before the check,
# and a koto stand-in in front of the real one for the scripts' own calls
# (KOTO_BIN): it logs each entry read and, while $T/slow-entries exists, makes
# it take 0.1 s, as a read does on a busy host. Reading every entry is 40 s
# of reads alone, so the action times out and the run stays at record.
cat > "$X/koto" <<EOF
#!/usr/bin/env bash
case "\${1-} \${2-} \${4-}" in
    "context get record/entries/"*)
        printf '%s\n' "\$4" >> "$T/entry-reads"
        [ ! -e "$T/slow-entries" ] || sleep 0.1 ;;
esac
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$X/koto"
if snap_load opwait; then
    for ((i = 1; i <= 400; i++)); do
        printf '{"n":%d,"stamp":"2026-01-01T00:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" \
            | (cd "$WD" && koto context add "$S" "record/entries/$(printf '%06d' "$i")" > /dev/null) || break
    done
    eq "the record holds 400 entries before the off-path one" 400 \
        "$(cd "$WD" && koto context list "$S" --prefix record/entries/ | jq length)"
    eq "off_path_facts reads landed and goes on to record" record "$(off_path)"
    sleep 1
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "state-holding.sh --off-path writes the outcome" 0 $?
    : > "$T/entry-reads"
    : > "$T/slow-entries"
    eq "one koto next confirms the close and goes on to teardown" teardown "$(KOTO_BIN="$X/koto" at)"
    rm -f "$T/slow-entries"
    eq "  ... as off-path-closed" off-path-closed "$(ctx coord/record_confirm.json | jq -r .verdict)"
    # koto's log says the other 400 were written before the check.
    eq "  ... having read one of the 401 entries" "record/entries/000401" "$(cat "$T/entry-reads")"
fi

echo "== a pull request that changes after the write: record_conflict, and the write withdrawn =="
# The record's own keys, as the session holds them, byte for byte: the row
# and Side effects the write changes and the withdrawal puts back.
keys_hs() { (cd "$WD" && koto context get "$S" record/holdings && koto context get "$S" record/side-effects); }
if snap_load opwait; then
    # An unconfirmed merge row for #12 at the head GitHub merged, between two
    # rows the write leaves alone.
    se_row() { jq -nc --arg t "$1" --arg s "$2" --arg a "${3:-merge}" \
        '{action: $a, target: $t, verified_head: $s, attempted: "2026-12-01T09:58Z", how_to_confirm: "gh pr view 12 --repo acme/widgets --json mergeCommit"}'; }
    live_body | jq -c --argjson a "$(se_row acme/widgets#40 4444444444444444444444444444444444444444)" \
        --argjson m "$(se_row acme/widgets#12 "$MOVED")" --argjson t "$(se_row acme/widgets#12 "$MOVED" teardown)" \
        '.side_effects = [$a, $m, $t]' > "$T/se-state.json"
    write_as_agent state-write.sh --state-file "$T/se-state.json"
    eq "Side effects holds a merge row for #12 at the merged head" 0 $?
    eq "off-path from wait reads landed and goes on to record" record "$(off_path)"
    eq "the capture keeps that merge row and its index in prior.merge_row" "1 $(se_row acme/widgets#12 "$MOVED")" \
        "$(ctx coord/off_path_facts.json | jq -r '[.prior.merge_row | .at, .row] | map(tojson) | join(" ")')"
    PRE=$(keys_hs)
    eq "  ... the keys before the write: feat-1 linking #12, and three Side effects rows" "$(jq -nc '["[#12](https://github.com/acme/widgets/pull/12)", 3]')" \
        "$(printf '%s\n' "$PRE" | jq -sc '[(.[0][] | select(.worker == "feat-1") | .pull_request), (.[1] | length)]')"
    sleep 1
    write_as_agent state-holding.sh --topic feat-1 --off-path
    eq "state-holding.sh --off-path writes the landed outcome" 0 $?
    eq "  ... the merged pair in the row" "$(jq -nc --arg h "$MOVED" '{pull_request: "", verified_head: $h}')" "$(row)"
    eq "  ... and the merge row dropped" "merge acme/widgets#40|teardown acme/widgets#12" \
        "$(live_body | jq -r '[.side_effects[] | "\(.action) \(.target)"] | join("|")')"
    # GitHub changes before the record check: #12's merge commit is no
    # longer on main.
    bt_reach diverged
    NEXT=$(tick)
    eq "record's check reads the change and the run is at record_conflict" record_conflict "$(printf '%s' "$NEXT" | jq -r '.state // empty')"
    from_to record record_conflict && ok "  ... by the record -> record_conflict edge" || bad "  ... by the record -> record_conflict edge"
    eq "  ... coord/record_confirm.json says conflict" conflict "$(ctx coord/record_confirm.json | jq -r .verdict)"
    eq "  ... and teardown_topic is empty" "" "$(ctx teardown_topic)"
    DIRECTIVE=$(printf '%s' "$NEXT" | jq -r '.directive // ""')
    case $DIRECTIVE in
        *'state-holding.sh" --session '*' --topic <the unit coord/off_path_facts.json names> --off-path --withdraw'*)
            ok "  ... whose directive names state-holding.sh --off-path --withdraw" ;;
        *) bad "  ... whose directive names state-holding.sh --off-path --withdraw" "${DIRECTIVE:0:400}" ;;
    esac
    write_as_agent state-holding.sh --topic feat-1 --off-path --withdraw
    eq "state-holding.sh --off-path --withdraw puts the write back" 0 $?
    eq "  ... the row and Side effects match the record before the write, byte for byte" "$PRE" "$(keys_hs)"
    eq "  ... and the entries are the outcome, then its withdrawal" "landed|withdrawn" \
        "$(entries_offpath | sed 's/^off-path feat-1: //; s/;.*//' | jq -Rsr 'split("\n") | map(select(. != "")) | join("|")')"
    SUM=$(record_sum)
    write_as_agent state-holding.sh --topic feat-1 --off-path --withdraw
    eq "a second --withdraw exits 0 and changes nothing" "0 $SUM" "$? $(record_sum)"
    eq "the run is still at record_conflict" record_conflict "$(now_at)"
    eq "no directed transition" 0 "$(directed)"
fi

echo
echo "off-path_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
