#!/usr/bin/env bash
# accepted-result_engine_test.sh -- a leg result the owner accepted at
# origin_hold is classified for its own worker, on the compiled template
# driven by real koto (shirabe#2971).
#
# The run holds two workers: parser-fix, on a request leg, and docs-pass, who
# reports by message. The coordinator kept no identity for parser-fix, so its
# result is held for the owner; by then docs-pass has already written.
#
#   1. docs-pass sent progress: the accepted result is read as parser-fix's,
#      and its pull request goes to report_link and on to classify_report;
#   2. docs-pass sent a report: the same;
#   3. a refusal, and an answer that isn't a verified person's, land nothing;
#   4. parser-fix's own message, held because this host's store lacks its
#      leg's request, is still read as the message it is once accepted.
#
# dispatch-path_engine_test.sh has the hold itself, with report_facts stubbed.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

# koto-dec: koto, with the owner's answer from $T/dec, so origin-hold.sh reads
# an answer a person gave without a question tool.
mkdir -p "$T/dec"
cat > "$T/koto-dec" <<EOF
#!/usr/bin/env bash
case "\${1-} \${2-}" in
    "decisions history") cat "$T/dec/history.json"; exit ;;
    "decisions show") cat "$T/dec/shown.json"; exit ;;
esac
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/koto-dec"
export KOTO="$T/koto-dec"

ctx() { (cd "$WD" && koto context get "$S" "$1" 2>/dev/null); }

# captured: the latest REPORT capture without its seal: <kind> <pr> <worker>.
captured() {
    local r
    r=$(bash "$PS/coord-log.sh" capture --session "$S" --name REPORT)
    printf '%s' "${r% sealed:*}"
}

# answer <accept|refuse> [decider kind]: the question is raised and answered,
# and settle runs as the agent runs it. A person answers unless told otherwise.
answer() {
    at --with-data '{"owner":"raised","question":"sid-coord/000000000003"}' > /dev/null
    jq -cn --arg t "$1" '{open: false, answer: {session: "sid-owner", id: "000000000009", outcome: "answered", text: $t}}' > "$T/dec/history.json"
    jq -cn --arg k "${2:-person}" '{decision: {decider: {kind: $k}, reading: "verified"}}' > "$T/dec/shown.json"
    (cd "$WD" && bash "$PS/origin-hold.sh" settle --session "$S") > "$T/w.out" 2> "$T/w.err"
}

# at_wait <name> <request>: a run at wait holding parser-fix on <request>'s
# deliver leg and docs-pass by message, neither with a pull request.
at_wait() {
    local a b
    a=$(holding parser-fix "$(jq -nc --arg r "leg $2:deliver" '{unit: "Feature 1", branch: "", pull_request: "", return_path: $r}')")
    b=$(holding docs-pass '{"unit": "Feature 2", "branch": "", "pull_request": ""}')
    db '.prs = [{repo: "acme/widgets", number: 12, title: "feat", body: "", state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/w-head", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg h "$H"
    to_pick "$1" "$(record_json roadmap "$1" | jq -c --argjson a "$a" --argjson b "$b" '.holdings = [$a, $b]')" || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ]
}

# lands <label>: the settled accept is read as parser-fix's, links the pull
# request its result names, and reaches classify_report.
lands() {
    eq "$1: the accepted result reaches report_link" report_link "$(at)"
    eq "$1: report_facts reads the accepted worker, not the last one to write" "link 12 parser-fix" "$(captured)"
    write_as_agent holding-link.sh
    eq "$1: holding-link.sh writes it (exit 0)" 0 $?
    eq "$1: on parser-fix's holding alone" "parser-fix:feat/w-head docs-pass:" \
        "$(live_body | jq -r '[.holdings[] | "\(.worker):\(.branch)"] | join(" ")')"
    eq "$1: and the run goes on to classify_report" classify_report "$(at --with-data '{"linked":"written"}')"
    eq "$1: for parser-fix" "holding 12 parser-fix" "$(captured)"
}

cat > "$T/deliver.md" <<'EOF'
---
name: deliver
version: "1.0"
description: a stand-in worker for accepted-result_engine_test.sh
initial_state: work
states:
  work:
    accepts:
      finish:
        type: enum
        values: [go]
        required: true
    transitions:
      - target: done
        when:
          finish: go
  done:
    terminal: true
    result:
      outcome: ready
      pr: https://github.com/acme/widgets/pull/12
---
## work
Stand-in.
## done
Done.
EOF
REQ=$(cd "$T/work" && koto request create --role deliver --template deliver.md --inputs '{}' \
    --requested-by coord --coordinator-of-record coordinate-accepted | jq -r .request_id)
(cd "$T" && koto init deliver-parser-fix --template "$T/deliver.md" --koto-leg "$REQ:deliver" \
    && koto next deliver-parser-fix --no-cleanup --with-data '{"finish":"go"}') > /dev/null 2> "$T/child.err" \
    || bad "the stand-in worker promotes its result" "$(cat "$T/child.err")"

if at_wait accepted "$REQ"; then
    # The leg key with no harness_id: nothing to compare the result's writer with.
    jq -cn --arg r "$REQ" '{request: $r, leg: "deliver", topic: "parser-fix", state: "open"}' |
        (cd "$WD" && koto context add "$S" "legs/$REQ/deliver" > /dev/null)
    snap_save two-workers

    echo "== 1. another worker's progress is in the log =="
    eq "1: docs-pass's progress goes back to wait" wait \
        "$(at --with-data '{"event":"progress","unit":"docs-pass","report":"checkpoint 1 reached"}')"
    eq "1: parser-fix's result is held" origin_hold "$(at --with-data '{"event":"leg"}')"
    snap_save held
    answer accept
    eq "1: settle records the accept (exit 0)" 0 $?
    lands 1

    echo "== 2. another worker's report is in the log =="
    snap_load two-workers
    eq "2: docs-pass's report is classified" classify_report \
        "$(at --with-data '{"event":"report","unit":"docs-pass","report":"all done"}')"
    eq "2: and goes back to wait" wait "$(at --with-data '{"classification":"done"}')"
    eq "2: parser-fix's result is held" origin_hold "$(at --with-data '{"event":"leg"}')"
    answer accept
    lands 2

    echo "== 3. only a verified person's accept lands it =="
    snap_load held
    answer refuse
    eq "3: a refused result goes to leg_spent" leg_spent "$(at)"
    eq "3: and its report is cleared" "" "$(ctx worker_report)"
    snap_load held
    answer accept agent
    eq "3: an accept no person gave keeps the hold" origin_hold "$(at)"

    echo "== 4. an accepted message is read as a message =="
    # The coordinator moved hosts: koto's store here has no such request.
    snap_load two-workers
    rm -rf "$HOME/.koto/requests/${REQ:?}"*
    koto request get "$REQ" > /dev/null 2>&1
    eq "4: this host's store doesn't hold the request" 2 $?
    eq "4: docs-pass's progress goes back to wait" wait \
        "$(at --with-data '{"event":"progress","unit":"docs-pass","report":"checkpoint 1 reached"}')"
    eq "4: parser-fix's message is held" origin_hold \
        "$(at --with-data '{"event":"report","unit":"parser-fix","report":"PR is up","pull_request":"acme/widgets#12"}')"
    eq "4: because its request isn't on this host" request_not_on_host "$(ctx origin_hold | jq -r .reason)"
    answer accept
    lands 4
else
    bad "reach wait with two workers" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

echo
echo "accepted-result_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
