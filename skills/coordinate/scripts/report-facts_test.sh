#!/usr/bin/env bash
# report-facts_test.sh -- report-facts.sh finds the reporting worker's
# holding by topic and checks its pull request before anything verifies it.
#
# Covers: a message take_report demoted to progress (report_source
# progress, shirabe#2683) reading as progress and linking nothing, whatever
# it names; a holding found by the `wait` evidence's unit (only a `report`
# event counts) and coord/report.json with the pull request's state, draft,
# head and merge state and the holding, and no worker text; a pull request in
# another holding's repository accepted; refusals for a repository outside the
# host and the holdings, a fork head, a head branch that differs from the
# Branch cell, and a link whose two numbers differ; the comparison skipped
# while Branch is empty; `holding none` when Branch and Pull request are both
# empty and the report names no pull request; `link` when it names one, by
# the message's `pull_request` (URL or o/r#n) or the promoted leg result's
# `pr` read from koto, never worker_report, refused as bad-report-pr in any
# other form, pr-held when another row links it, and by the scope, fork and
# Branch rules; `unknown` for a topic with no row and `unknown -` for evidence naming
# no dispatch topic; a failed read (2); the sealed token; every token in
# koto's capture alphabet; a holding's moved pull request head kept after the
# verdict is sealed, an unchanged one written never, and a slow write stopped
# at the deadline or a failing one naming the head on stderr with the verdict,
# coord/report.json and the exit code unchanged and the head kept on a later
# visit (shirabe#1123), and a write with a second or less left skipped and
# named the same way; a slow record read, holdings list, pull request read or
# coord/report.json add stopped at the deadline, the action returning within
# it plus a small margin with exit 2, no verdict and the call named on stderr,
# and no time left failing the first read the same way (shirabe#1531). The
# record is the run's session's.
#
# Usage: bash skills/coordinate/scripts/report-facts_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RF="$HERE/report-facts.sh"
CL="$HERE/coord-log.sh"
tok_shape() {
    local re='^[A-Za-z0-9 :/_.@-]*$'
    if [[ ${2% sealed:*} =~ $re ]]; then ok "$1"; else bad "$1" "[$2]"; fi
}
h() { # h <worker> <repo> <branch> <pull_request cell>
    holding "$1" "$(jq -nc --arg r "$2" --arg b "$3" --arg p "$4" '{repo: $r, branch: $b, pull_request: $p}')"
}
HOLDINGS=$(jq -nc \
    --argjson a "$(h alpha acme/widgets feat/alpha '[#12](https://github.com/acme/widgets/pull/12)')" \
    --argjson b "$(h beta acme/gadgets feat/beta '[#5](https://github.com/acme/gadgets/pull/5)')" \
    --argjson c "$(h gamma acme/widgets feat/gamma '[#3](https://github.com/acme/other/pull/3)')" \
    --argjson d "$(h delta acme/widgets feat/delta '[#14](https://github.com/acme/widgets/pull/14)')" \
    --argjson e "$(h eps acme/widgets feat/eps '[#15](https://github.com/acme/widgets/pull/15)')" \
    --argjson f "$(h zeta acme/widgets '' '')" \
    --argjson g "$(h eta acme/widgets '' '[#16](https://github.com/acme/widgets/pull/16)')" \
    --argjson i "$(h iota acme/widgets feat/iota '[#12](https://github.com/acme/widgets/pull/17)')" \
    --argjson j "$(h theta acme/widgets feat/theta '[#18](https://github.com/acme/widgets/pull/18)' | jq -c '.return_path = "leg req-1:execute"')" \
    --argjson k "$(h kappa acme/widgets '' '' | jq -c '.return_path = "leg req-2:deliver"')" \
    --argjson l "$(h lambda acme/widgets feat/lambda '')" \
    '[$a, $b, $c, $d, $e, $f, $g, $i, $j, $k, $l]')
# mu: a dispatched coordinator's holding, its Pull request cell empty.
HOLDINGS=$(printf '%s' "$HOLDINGS" | jq -c --argjson m "$(h mu acme/widgets '' '' | jq -c '.entry_point = "/shirabe:coordinate"')" '. + [$m]')
pr() { # pr <repo> <n> <headRefName> [cross]
    db '.prs += [{repo: $r, number: $n, title: "w", body: "", state: "OPEN", isDraft: false, isCrossRepository: ($x == "true"),
        baseRefName: "main", headRefName: $b, headRefOid: $h, author: "alice", editor: null, mergeStateStatus: "CLEAN"}]' \
        --arg r "$1" --argjson n "$2" --arg b "$3" --arg x "${4:-false}" --arg h "$SHA_HEAD"
}
S=coordinate-roadmap-plugin-system-20260926T080000Z
seed() { # the pull requests, and the record in the run's session
    db_init
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c --argjson h "$HOLDINGS" '.holdings = $h')"
    pr acme/widgets 12 feat/alpha; pr acme/gadgets 5 feat/beta; pr acme/widgets 14 feat/delta true
    pr acme/widgets 15 feat/other; pr acme/widgets 16 anything; pr acme/widgets 17 feat/iota; pr acme/widgets 18 feat/theta
    db '.repos["acme/other"] = {private: false, default_branch: "main"}'; pr acme/other 3 feat/gamma
    pr acme/widgets 20 feat/zeta; pr acme/widgets 21 feat/kappa; pr acme/widgets 22 feat/forked true
    pr acme/widgets 23 feat/mu
}
seed
found_session "$S" "$(roadmap_vars plugin-system)"
log_to "$S" reconcile wait
report() { # report <fields-json>: the coordinator ticks wait with a report
    # TOOK is how long the script ran, apart from the log writes around it.
    local t
    log_evidence "$S" wait "$1"
    log_to "$S" wait report_facts
    t=$SECONDS
    OUT=$(bash "$RF" --session "$S" 2>"$T/err")
    RC=$?
    TOOK=$((SECONDS - t))
    log_to "$S" report_facts wait
}
facts() { cat "$KOTO_STORE/context/$S/coord/report.json"; }
# own_err <file>: the script's stderr without the line bash itself adds when
# the bounded call's child can't set its process group, as on a loaded macOS
# runner (shirabe#2587). A child names its own pid twice there. Only that whole
# line goes; anything else is the script's and counts. Two checks read all of
# stderr and go through it. The others look for their own message, whatever
# else is there.
own_err() {
    sed '/^\(\/.*\/\)\{0,1\}report-facts\.sh: child setpgid (\([0-9][0-9]*\) to \2): Operation not permitted$/d' "$1"
}
SKIP_MSG="report-facts: alpha's pushed head $SHA_HEAD wasn't kept: no time was left for the write"
slow_named() { grep -qxF "$SLOW_MSG" "$1"; }
slow_ok() { [ "$(own_err "$1")" = "$SLOW_MSG" ]; }
skip_ok() { [ "$(own_err "$1")" = "$SKIP_MSG" ]; }

echo "== found =="
report '{"event":"report","unit":"alpha"}'
eq "the reporting worker's holding is found by topic" "holding 12 alpha" "${OUT% sealed:*}"
tok_shape "holding is in koto's capture alphabet" "$OUT"
log_to "$S" wait report_facts
bash "$CL" check --session "$S" --state report_facts --sealed "$OUT" --any-visit && ok "the token is sealed to report_facts" || bad "the token is sealed to report_facts"
log_to "$S" report_facts wait
eq "report.json carries the pull request's facts" '{"unit":"alpha","pull_request":{"repo":"acme/widgets","number":12,"url":"https://github.com/acme/widgets/pull/12"},"state":"OPEN","draft":false,"head":"2222222222222222222222222222222222222222","merge_state":"CLEAN"}' \
    "$(facts | jq -c 'del(.holding)')"
eq "and the holding" "alpha feat/alpha" "$(facts | jq -r '"\(.holding.worker) \(.holding.branch)"')"
eq "and no worker text" '["draft","head","holding","merge_state","pull_request","state","unit"]' "$(facts | jq -c 'keys')"
report '{"event":"report","unit":"beta"}'
eq "a pull request in another holding's repository is in scope" "holding 5 beta" "${OUT% sealed:*}"
report '{"event":"report","unit":"eta"}'
eq "with Branch empty the head branch isn't compared" "holding 16 eta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta"}'
eq "with Branch and Pull request empty there is nothing to read" "holding none zeta" "${OUT% sealed:*}"
eq "report.json says so" "null zeta" "$(facts | jq -r '"\(.pull_request) \(.holding.worker)"')"

echo "== refused =="
report '{"event":"report","unit":"gamma"}'
eq "a repository outside the host and the holdings is refused" "refused gamma out-of-scope-repo" "${OUT% sealed:*}"
tok_shape "refused is in koto's capture alphabet" "$OUT"
grep -q 'pr view 3 --repo acme/other' "$GH_DB.calls" && bad "an out-of-scope pull request is never read" || ok "an out-of-scope pull request is never read"
report '{"event":"report","unit":"delta"}'
eq "a fork head is refused" "refused delta fork-head" "${OUT% sealed:*}"
report '{"event":"report","unit":"eps"}'
eq "a head branch other than the Branch cell is refused" "refused eps branch-mismatch" "${OUT% sealed:*}"
report '{"event":"report","unit":"iota"}'
eq "a link whose numbers differ is refused" "refused iota bad-link" "${OUT% sealed:*}"

echo "== the leg path =="
leg_report() { # leg_report <request-id> <leg>: a report arriving on a koto request leg
    log_evidence "$S" wait '{"event":"leg"}'
    log_to "$S" wait leg_pick
    log_capture "$S" WAIT_REQ "$1"
    log_to "$S" leg_pick wait_leg
    log_capture "$S" WAIT_LEG "$2"
    log_to "$S" wait_leg take_report
    log_to "$S" take_report report_facts
    OUT=$(bash "$RF" --session "$S" 2>"$T/err")
    RC=$?
    log_to "$S" report_facts wait
}
report '{"event":"report","unit":"alpha"}'
leg_report req-1 execute
eq "a leg report finds the holding whose Return path is that leg, not the last message's unit" "holding 18 theta" "${OUT% sealed:*}"
leg_report req-9 execute
eq "a leg no holding carries is unknown" "unknown -" "${OUT% sealed:*}"
report '{"event":"report","unit":"alpha"}'
eq "after a leg report, a message report reads the hub's unit again" "holding 12 alpha" "${OUT% sealed:*}"

echo "== a report naming the pull request its holding lacks =="
report '{"event":"report","unit":"zeta","pull_request":"https://github.com/acme/widgets/pull/20"}'
eq "a message naming a pull request by URL, for a holding with none: link" "link 20 zeta" "${OUT% sealed:*}"
tok_shape "link is in koto's capture alphabet" "$OUT"
eq "report.json carries the named pull request" "20 acme/widgets OPEN" "$(facts | jq -r '"\(.pull_request.number) \(.pull_request.repo) \(.state)"')"
report '{"event":"report","unit":"zeta","pull_request":" acme/widgets#20 "}'
eq "owner/repo#number names it too, blanks aside" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"https://github.com/acme/widgets/pull/20/"}'
eq "a trailing slash on the URL is allowed" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[#20](https://github.com/acme/widgets/pull/20)"}'
eq "a Markdown link is read as its URL (shirabe#3452)" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[fixes #7](https://github.com/acme/widgets/pull/20)"}'
eq "  ... whatever number its text mentions" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[#21](https://github.com/acme/widgets/pull/20)"}'
eq "  ... unless its text is another pull request's number" "refused zeta bad-report-pr" "${OUT% sealed:*}"
report '{"event":"progress","unit":"zeta","report":"PR is up","pull_request":"[acme/widgets#20](https://github.com/acme/widgets/pull/20)"}'
eq "  ... on a progress event too, with the repository in its text" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[#12](https://github.com/acme/widgets/pull/12)"}'
eq "  ... and checked as the URL is: one another holding links is refused" "refused zeta pr-held" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[#22](https://github.com/acme/widgets/pull/22)"}'
eq "  ... a fork's" "refused zeta fork-head" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"[#3](https://github.com/acme/other/pull/3)"}'
eq "  ... and one outside the scope's repositories" "refused zeta out-of-scope-repo" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"PR #20"}'
eq "a pull request named in no form that says its repository is refused" "refused zeta bad-report-pr" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"acme/widgets#20 acme/widgets#21"}'
eq "two pull requests are refused" "refused zeta bad-report-pr" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"acme/widgets#12"}'
eq "a pull request another holding links is refused, not adopted" "refused zeta pr-held" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"acme/other#3"}'
eq "a pull request outside the scope's repositories is refused" "refused zeta out-of-scope-repo" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":"acme/widgets#22"}'
eq "a pull request from a fork is refused" "refused zeta fork-head" "${OUT% sealed:*}"
report '{"event":"report","unit":"lambda","pull_request":"acme/widgets#20"}'
eq "a head branch other than a Branch cell already set is refused" "refused lambda branch-mismatch" "${OUT% sealed:*}"
report '{"event":"report","unit":"alpha","pull_request":"acme/widgets#20"}'
eq "a holding that links a pull request keeps it; the report's is not read" "holding 12 alpha" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","pull_request":""}'
eq "an empty pull_request names none" "holding none zeta" "${OUT% sealed:*}"
mkdir -p "$KOTO_STORE/requests"
leg_result() { # leg_result <pr-json>: req-2's deliver leg, resolved with a promoted result
    jq -nc --argjson p "$1" '{request: {legs: {deliver: {disposition: "resolved", result_source: "promoted",
        result_final_state: "done", result: {status: "ok", payload: {outcome: "ready", pr: $p}}}}}}' > "$KOTO_STORE/requests/req-2.json"
}
leg_result '"https://github.com/acme/widgets/pull/21"'
printf 'leg result: pull request https://github.com/acme/widgets/pull/20' > "$KOTO_STORE/context/$S/worker_report"
leg_report req-2 deliver
eq "a leg result's pr, read from koto's record of the leg, for a holding with none: link" "link 21 kappa" "${OUT% sealed:*}"
leg_result '""'
leg_report req-2 deliver
eq "a leg result with no pr names none" "holding none kappa" "${OUT% sealed:*}"
leg_result '21'
leg_report req-2 deliver
eq "a leg result whose pr is not a string is refused, not read as none" "refused kappa bad-report-pr" "${OUT% sealed:*}"
jq -nc '{request: {legs: {deliver: {disposition: "resolved", result_source: "explicit", result: {payload: {pr: "acme/widgets#21"}}}}}}' \
    > "$KOTO_STORE/requests/req-2.json"
leg_report req-2 deliver
eq "a result the worker's session didn't promote names none" "holding none kappa" "${OUT% sealed:*}"
rm -f "$KOTO_STORE/requests/req-2.json"
leg_report req-2 deliver
eq "a request koto can't read exits 2" 2 "$RC"
for blank in '' ' \n'; do
    printf "$blank" > "$KOTO_STORE/requests/req-2.json"
    leg_report req-2 deliver
    eq "an empty answer ('$blank') for the request exits 2, with no verdict" "2 " "$RC $OUT"
    grep -q "cannot read request req-2: koto gave an empty answer" "$T/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$T/err")"
done
rm -f "$KOTO_STORE/requests/req-2.json"

echo "== unknown =="
report '{"event":"report","unit":"nobody"}'
eq "a topic with no holding is unknown" "unknown nobody" "${OUT% sealed:*}"
tok_shape "unknown is in koto's capture alphabet" "$OUT"
report '{"event":"report"}'
eq "a report naming no unit is unknown -" "unknown -" "${OUT% sealed:*}"
report '{"event":"report","unit":"a/b; rm -rf"}'
eq "a unit outside the topic grammar never reaches the token" "unknown -" "${OUT% sealed:*}"
log_evidence "$S" wait '{"event":"report","unit":"alpha"}'
log_to "$S" wait quiet_check; log_to "$S" quiet_check wait
report '{"event":"quiet","unit":"beta"}'
eq "only a report event names the reporting unit" "holding 12 alpha" "${OUT% sealed:*}"

echo "== progress (a checkpoint report, shirabe#491) =="
report '{"event":"progress","unit":"alpha","report":"checkpoint 1 reached"}'
eq "progress for a linked holding goes back to the hub" "progress 12 alpha" "${OUT% sealed:*}"
tok_shape "progress is in koto's capture alphabet" "$OUT"
report '{"event":"progress","unit":"zeta","report":"checkpoint 1 reached"}'
eq "progress naming no pull request goes back to the hub" "progress none zeta" "${OUT% sealed:*}"
report '{"event":"progress","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "progress naming a pull request its holding lacks is linked first" "link 20 zeta" "${OUT% sealed:*}"
report '{"event":"progress","unit":"zeta","report":"PR is up","pull_request":"acme/other#3"}'
eq "progress naming a pull request out of scope is refused as a report is" "refused zeta out-of-scope-repo" "${OUT% sealed:*}"
report '{"event":"report","unit":"alpha"}'
eq "a report after progress is classified as before" "holding 12 alpha" "${OUT% sealed:*}"

echo "== progress on a coordinate holding =="
# A dispatched coordinator's progress event names a pull request of a worker
# it runs; its holding is not linked to it. Its report still links.
MU_BEFORE=$(cat "$KOTO_STORE/context/$S/record/holdings")
: > "$KOTO_STORE/calls"
report '{"event":"progress","unit":"mu","report":"a worker opened a PR","pull_request":"acme/widgets#23"}'
eq "progress on a coordinate holding naming a pull request gives no link" "progress none mu" "${OUT% sealed:*}"
eq "  ... and the holding's record is byte-identical" "$MU_BEFORE" "$(cat "$KOTO_STORE/context/$S/record/holdings")"
eq "  ... with no record/holdings write" 0 "$(grep -c "^context add $S record/holdings" "$KOTO_STORE/calls")"
eq "  ... and no pull request in its facts" null "$(facts | jq -c '.pull_request')"
report '{"event":"report","unit":"mu","pull_request":"acme/widgets#23"}'
eq "a coordinate holding's report naming a pull request still links it" "link 23 mu" "${OUT% sealed:*}"
report '{"event":"progress","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "a worker holding's progress naming a pull request still links it" "link 20 zeta" "${OUT% sealed:*}"

echo "== a message take_report demoted to progress (shirabe#2683) =="
# report-source.sh exit 4: the worker's leg is spent, so its message is never
# its result. take_report's edge writes report_source progress; the message
# reads as progress and never moves the Pull request cell, whatever it names.
# zeta's Pull request cell is empty (report_link, not run here, writes links).
ZETA_BEFORE=$(cat "$KOTO_STORE/context/$S/record/holdings")
printf progress > "$KOTO_STORE/context/$S/report_source"
: > "$KOTO_STORE/calls"
report '{"event":"report","unit":"alpha","report":"done, see acme/widgets#12"}'
eq "a demoted message for a linked holding reads as progress" "progress 12 alpha" "${OUT% sealed:*}"
report '{"event":"report","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "a demoted message naming a pull request its holding lacks gives no link" "progress none zeta" "${OUT% sealed:*}"
eq "  ... and the holdings are byte-identical" "$ZETA_BEFORE" "$(cat "$KOTO_STORE/context/$S/record/holdings")"
eq "  ... with no record/holdings write" 0 "$(grep -c "^context add $S record/holdings" "$KOTO_STORE/calls")"
eq "  ... and no pull request in its facts" null "$(facts | jq -c '.pull_request')"
printf message > "$KOTO_STORE/context/$S/report_source"
report '{"event":"report","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "a message take_report admitted still links" "link 20 zeta" "${OUT% sealed:*}"
# A report_source that is there but can't be read stops the action (exit 2):
# reading it as not demoted could link the pull request a demoted message
# names. Both the read and the existence check are covered.
printf progress > "$KOTO_STORE/context/$S/report_source"
mkdir -p "$T/srcfail"
cat > "$T/srcfail/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-} \${4:-}" = "\${SRCFAIL_ON:-} report_source" ]; then
    echo "koto stub: read failed" >&2
    exit 3
fi
exec "$HERE/testdata/koto" "\$@"
EOF
chmod +x "$T/srcfail/koto"
: > "$KOTO_STORE/calls"
SRCFAIL_ON="context get" PATH="$T/srcfail:$PATH" report '{"event":"report","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "a report_source that can't be read exits 2" 2 "$RC"
eq "  ... with no record/holdings write" 0 "$(grep -c "^context add $S record/holdings" "$KOTO_STORE/calls")"
SRCFAIL_ON="context exists" PATH="$T/srcfail:$PATH" report '{"event":"report","unit":"zeta","report":"PR is up","pull_request":"acme/widgets#20"}'
eq "a report_source whose presence can't be told exits 2" 2 "$RC"
rm -f "$KOTO_STORE/context/$S/report_source"

echo "== failures =="
db '.fail = [{match: "pr view 12", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
report '{"event":"report","unit":"alpha"}'
eq "a failed pull request read exits 2" 2 "$RC"
db '.fail = []'
# The read gets Holdings directly (shirabe#1315), so the failure is that get's.
mkdir -p "$T/kfail"
cat > "$T/kfail/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-} \${4:-}" = "context get record/holdings" ]; then
    echo "koto stub: read failed" >&2
    exit 1
fi
exec "$HERE/testdata/koto" "\$@"
EOF
chmod +x "$T/kfail/koto"
PATH="$T/kfail:$PATH" report '{"event":"report","unit":"alpha"}'
eq "a failed record read exits 2" 2 "$RC"
bash "$RF" --scope roadmap --name plugin-system --repo "$REPO" --no-seal >/dev/null 2>&1; eq "no session is a usage error" 64 $?
bash "$RF" --session "$S" --scope roadmap --name plugin-system --repo "$REPO" --ref 7 --no-seal >/dev/null 2>&1; eq "--ref is a usage error" 64 $?
OUT=$(RS_SESSION="$S" bash "$RF" --session "$S" --scope roadmap --name plugin-system --repo "$REPO" --no-seal 2>/dev/null)
eq "the override flags read the same record" "holding 12 alpha" "$OUT"

echo "== report: the koto calls don't grow with the entries (shirabe#1315) =="
# The facts get the Holdings section, directly, and never list record/,
# which names every entry: the same report on a record with 3 entries and
# with 300 makes the same koto calls, and reads no entry.
# filler <session> <count>: plain entries numbered from 1.
filler() {
    local d="$KOTO_STORE/context/$1/record/entries" i
    mkdir -p "$d"
    for ((i = 1; i <= $2; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
# koto_calls <entries>: the token for alpha's report, its seal dropped, and
# the facts' koto calls on a record with <entries> entries, the calls kept in
# $T/kc.calls.
koto_calls() {
    seed
    filler "$S" "$1"
    : > "$KOTO_STORE/calls"
    report '{"event":"report","unit":"alpha"}'
    printf '%s %s' "${OUT% sealed:*}" "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')"
    cp "$KOTO_STORE/calls" "$T/kc.calls"
}
FEW=$(koto_calls 3)
MANY=$(koto_calls 300)
eq "the same token and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq "  ... the holding found" "holding 12 alpha" "${MANY% *}"
eq "  ... reading no entry and never listing record/" "0 0" \
    "$(grep -c '^context get [^ ]* record/entries/' "$T/kc.calls") $(grep -c '^context list [^ ]* --prefix record/$' "$T/kc.calls")"

echo "== the pushed head: kept after the verdict, the write bounded (shirabe#1123) =="
# kept <topic>: the pushed head the record keeps for that holding.
kept() { jq -r --arg t "$1" '.[] | select(.worker == $t) | .pushed_head // "none"' "$KOTO_STORE/context/$S/record/holdings"; }
holdings_adds() { grep -c "^context add $S record/holdings" "$KOTO_STORE/calls"; }
# slow_running: the delayed add's sleep, whose pid the stand-in records, is
# still running. ps rather than kill -0, which also finds a reaped-late zombie.
slow_running() {
    local pid
    pid=$(cat "$KOTO_STORE/add-delay.pid" 2> /dev/null) && [ -n "$pid" ] || return 1
    case "$(ps -o stat= -p "$pid" 2> /dev/null | tr -d ' ')" in "" | Z*) return 1 ;; esac
}
seed
eq "a holding starts with no pushed head" none "$(kept alpha)"
: > "$KOTO_STORE/calls"
report '{"event":"report","unit":"alpha"}'
eq "a moved head: the verdict is unchanged" "holding 12 alpha" "${OUT% sealed:*}"
eq "  ... and the new head is kept" "$SHA_HEAD" "$(kept alpha)"
eq "  ... in one record/holdings write" 1 "$(holdings_adds)"
eq "  ... coord/report.json written before it" "context add $S coord/report.json" \
    "$(grep -E "^context add $S (coord/report.json|record/holdings)" "$KOTO_STORE/calls" | head -1 | cut -d' ' -f1-4)"
: > "$KOTO_STORE/calls"
report '{"event":"report","unit":"alpha"}'
eq "an unchanged head: the same verdict" "holding 12 alpha" "${OUT% sealed:*}"
eq "  ... and no record/holdings write" 0 "$(holdings_adds)"
report '{"event":"progress","unit":"alpha","report":"checkpoint"}'
eq "  ... progress the same" "progress 12 alpha 0" "${OUT% sealed:*} $(holdings_adds)"

# Each timed case allows MARGIN seconds past its deadline for the stop, the
# TERM/KILL grace and the exit, which a loaded host can stretch past 2 s
# (shirabe#1724). FIRST_DEADLINE is for a case whose first call is the slow
# one. A case that reaches its slow call after other reads, which a loaded host
# can take 3 s over, gets LATE_DEADLINE (shirabe#1705, shirabe#1872).
MARGIN=5 FIRST_DEADLINE=3 LATE_DEADLINE=10
SLOW_MSG="report-facts: alpha's pushed head $SHA_HEAD wasn't kept: the write took longer than the $LATE_DEADLINE s the action allows; it's tried again on the holding's next visit"
seed
BEFORE=$(cat "$KOTO_STORE/context/$S/record/holdings")
rm -f "$KOTO_STORE/context/$S/coord/report.json"
# SLOW stays past LATE_DEADLINE + MARGIN, so a write left running fails the case.
SLOW=20
rm -f "$KOTO_STORE/add-delay.pid"
# The reads before the write take time on a loaded host: the coord/report.json
# add, written before the pushed-head write, is held until 3 s after the case
# starts, so the write is reached a few seconds into the script's clock.
HOLD_UNTIL=$(($(date +%s) + 3))
START=$SECONDS
KOTO_ADD_UNTIL="coord/report.json:$HOLD_UNTIL" KOTO_ADD_DELAY="record/holdings:$SLOW" REPORT_FACTS_DEADLINE=$LATE_DEADLINE \
    report '{"event":"report","unit":"alpha"}'
TOOK=$((SECONDS - START))
eq "a slow write: the same verdict and exit code" "holding 12 alpha 0" "${OUT% sealed:*} $RC"
[ "$TOOK" -le $((LATE_DEADLINE + MARGIN)) ] && ok "  ... the action returns within its deadline plus a small margin (${TOOK} s)" \
    || bad "  ... the action returns within its deadline plus a small margin" "${TOOK} s"
log_to "$S" wait report_facts
bash "$CL" check --session "$S" --state report_facts --sealed "$OUT" --any-visit && ok "  ... the token is sealed" || bad "  ... the token is sealed"
log_to "$S" report_facts wait
[ -s "$KOTO_STORE/context/$S/coord/report.json" ] && ok "  ... coord/report.json is written" || bad "  ... coord/report.json is written"
eq "  ... record/holdings is unchanged" "$BEFORE" "$(cat "$KOTO_STORE/context/$S/record/holdings")"
slow_named "$T/err" && ok "  ... and stderr names the head the stopped write didn't keep" \
    || bad "  ... and stderr names the head the stopped write didn't keep" "$(cat "$T/err")"
slow_ok "$T/err" && ok "  ... with nothing else on stderr" || bad "  ... with nothing else on stderr" "$(cat "$T/err")"
[ -s "$KOTO_STORE/add-delay.pid" ] && ok "  ... the slow write started" || bad "  ... the slow write started" "no pid recorded"
slow_running && bad "  ... no write is left running" "pid $(cat "$KOTO_STORE/add-delay.pid")" || ok "  ... no write is left running"
report '{"event":"report","unit":"alpha"}'
eq "the next visit with a fast write: the same verdict" "holding 12 alpha" "${OUT% sealed:*}"
eq "  ... and the head is kept" "$SHA_HEAD" "$(kept alpha)"

# koto kills a timed-out action's own process group, which the write is not
# in: the write's watcher stops it once the script is gone.
seed
BEFORE=$(cat "$KOTO_STORE/context/$S/record/holdings")
log_evidence "$S" wait '{"event":"report","unit":"alpha"}'
log_to "$S" wait report_facts
rm -f "$KOTO_STORE/add-delay.pid"
KOTO_ADD_DELAY="record/holdings:$SLOW" bash "$RF" --session "$S" > /dev/null 2>&1 &
RFPID=$!
# The stand-in records the delay's pid as the add starts; a loaded host can
# take a while to reach it.
i=0
while [ "$i" -lt 600 ] && ! [ -s "$KOTO_STORE/add-delay.pid" ]; do sleep 0.1; i=$((i + 1)); done
slow_running && ok "a write killed with its script: the write was running" || bad "a write killed with its script: the write was running"
kill -KILL "$RFPID"; wait "$RFPID" 2> /dev/null
i=0
while [ "$i" -lt 20 ] && slow_running; do sleep 0.1; i=$((i + 1)); done
slow_running && bad "  ... and is stopped within 2 s of it" "pid $(cat "$KOTO_STORE/add-delay.pid")" || ok "  ... and is stopped within 2 s of it"
eq "  ... record/holdings unchanged" "$BEFORE" "$(cat "$KOTO_STORE/context/$S/record/holdings")"
log_to "$S" report_facts wait

seed
KOTO_FAIL_ADD=record/holdings report '{"event":"report","unit":"alpha"}'
eq "a failing write: the same verdict and exit code" "holding 12 alpha 0" "${OUT% sealed:*} $RC"
eq "  ... no head kept" none "$(kept alpha)"
grep -q "alpha's pushed head $SHA_HEAD wasn't kept: .*record/holdings write failed" "$T/err" && ok "  ... and stderr names it" \
    || bad "  ... and stderr names it" "$(cat "$T/err")"
REPORT_FACTS_DEADLINE=0 report '{"event":"report","unit":"alpha"}'
eq "no time left: a failed read, no verdict and no write tried" "2 [] none" "$RC [$OUT] $(kept alpha)"
grep -qF "the holding's read (state-holding.sh --read) didn't finish within the action's 0 s deadline" "$T/err" \
    && ok "  ... and stderr names the read" || bad "  ... and stderr names the read" "$(cat "$T/err")"
# A second or less left once the verdict is sealed: the write is skipped.
# The script's clock counts whole seconds from its start, every call before
# the write is refused once the clock reaches the deadline, and the write is
# skipped from a second before it, so the add and the seal have to end in the
# deadline's last whole second. Each try starts just after a wall-clock second
# begins, so the script's clock counts from that second, and the
# coord/report.json add waits for the start of the last one (KOTO_ADD_UNTIL).
# The reads before the add have the rest of the deadline whatever the host
# load (shirabe#1724); only the end of the add and the seal fall in that last
# second. A try that misses it, with the seal stopped or a start a second late
# that leaves time for the write, is tried again on a fresh record.
SKIP_DEADLINE=10
skipped_write() {
    local s
    seed
    log_evidence "$S" wait '{"event":"report","unit":"alpha"}'
    log_to "$S" wait report_facts
    : > "$KOTO_STORE/calls"
    s=$(date +%s)
    while [ "$(date +%s)" = "$s" ]; do sleep 0.01; done
    OUT=$(KOTO_ADD_UNTIL="coord/report.json:$((s + SKIP_DEADLINE))" REPORT_FACTS_DEADLINE=$SKIP_DEADLINE \
        bash "$RF" --session "$S" 2> "$T/err")
    RC=$?
    log_to "$S" report_facts wait
}
for try in 1 2 3; do
    skipped_write
    { [ "$RC" = 2 ] && grep -q "within the action's $SKIP_DEADLINE s deadline" "$T/err"; } \
        || [ "$(holdings_adds)" != 0 ] || break
done
eq "no time left for the write: the same verdict and exit code" "holding 12 alpha 0" "${OUT% sealed:*} $RC"
eq "  ... no write tried and no head kept" "0 none" "$(holdings_adds) $(kept alpha)"
skip_ok "$T/err" && ok "  ... and stderr names the head" || bad "  ... and stderr names the head" "$(cat "$T/err")"
REPORT_FACTS_DEADLINE=soon report '{"event":"report","unit":"alpha"}'
eq "a deadline that isn't whole seconds is a usage error" 64 "$RC"

echo "== a line of bash's own on stderr (shirabe#2587) =="
# The line as the issue quotes it, and as bash prints it for a script run by
# its path. The two checks above have to pass with it there, and still fail on
# what the script itself got wrong.
BASH_LINE="report-facts.sh: child setpgid (85741 to 85741): Operation not permitted"
with_bash_line() { # with_bash_line <check> <label> <the script's message>
    fed passes "$1" "$2: bash's line before the message" "$BASH_LINE" "$3"
    fed passes "$1" "$2: bash's line after the message" "$3" "$BASH_LINE"
    fed passes "$1" "$2: bash's line with the script's path" "$HERE/$BASH_LINE" "$3"
    fed fails "$1" "$2: a second message of the script's" "$BASH_LINE" "$3" "report-facts: something else"
    fed fails "$1" "$2: another message in its place" "$BASH_LINE" "report-facts: something else"
    fed fails "$1" "$2: no message" "$BASH_LINE"
    fed fails "$1" "$2: a line only close to bash's" "$3" "report-facts.sh: child setpgid (85741 to 85742): Operation not permitted"
}
fed() { # fed <passes|fails> <check> <label> <stderr line...>
    local want=$1 check=$2 label=$3 got=fails
    shift 3
    printf '%s\n' "$@" > "$T/fed"
    "$check" "$T/fed" && got=passes
    [ "$got" = "$want" ] && ok "$label: $want" || bad "$label: $want" "$(cat "$T/fed")"
}
with_bash_line slow_ok "a slow write" "$SLOW_MSG"
with_bash_line skip_ok "no time left for the write" "$SKIP_MSG"

echo "== the reads and the coord/report.json add bounded by the deadline (shirabe#1531) =="
# Every backend call before the verdict is stopped at the deadline, so the
# action exits 2 (a failed read, never a verdict) before koto's kill. Each
# case times the script alone and allows MARGIN seconds past the deadline, as
# the slow write does (MARGIN, FIRST_DEADLINE and LATE_DEADLINE are set there);
# SLOW stays past the bound, so a call left running still fails it. With
# KOTO_CALL_DELAY every call is slow from the first, and a deadline the earlier
# work spent refuses the read with the same text, so FIRST_DEADLINE can be
# short. A slowed call after other reads needs those reads done first, so
# those cases give them LATE_DEADLINE, as the slow write does.
seed
rm -f "$KOTO_STORE/context/$S/coord/report.json"
KOTO_CALL_DELAY=$SLOW REPORT_FACTS_DEADLINE=$FIRST_DEADLINE report '{"event":"report","unit":"alpha"}'
eq "a slow record read: a failed read with no verdict" "2 []" "$RC [$OUT]"
[ "$TOOK" -le $((FIRST_DEADLINE + MARGIN)) ] && ok "  ... the action returns within its deadline plus a small margin (${TOOK} s)" \
    || bad "  ... the action returns within its deadline plus a small margin" "${TOOK} s"
grep -qF "report-facts: the holding's read (state-holding.sh --read) didn't finish within the action's $FIRST_DEADLINE s deadline" "$T/err" \
    && ok "  ... and stderr names the read" || bad "  ... and stderr names the read" "$(cat "$T/err")"
[ -e "$KOTO_STORE/context/$S/coord/report.json" ] && bad "  ... and coord/report.json is not written" \
    || ok "  ... and coord/report.json is not written"

seed
rm -f "$KOTO_STORE/context/$S/coord/report.json" "$KOTO_STORE/add-delay.pid"
KOTO_ADD_DELAY="coord/report.json:$SLOW" REPORT_FACTS_DEADLINE=$LATE_DEADLINE report '{"event":"report","unit":"alpha"}'
eq "a slow coord/report.json add: a failed read with no verdict" "2 []" "$RC [$OUT]"
[ "$TOOK" -le $((LATE_DEADLINE + MARGIN)) ] && ok "  ... the action returns within its deadline plus a small margin (${TOOK} s)" \
    || bad "  ... the action returns within its deadline plus a small margin" "${TOOK} s"
grep -qF "report-facts: the coord/report.json add didn't finish within the action's $LATE_DEADLINE s deadline" "$T/err" \
    && ok "  ... and stderr names the add" || bad "  ... and stderr names the add" "$(cat "$T/err")"
[ -s "$KOTO_STORE/add-delay.pid" ] && ok "  ... the slow add started" || bad "  ... the slow add started" "no pid recorded"
slow_running && bad "  ... no add is left running" "pid $(cat "$KOTO_STORE/add-delay.pid")" || ok "  ... no add is left running"
eq "  ... and no head kept" none "$(kept alpha)"
report '{"event":"report","unit":"alpha"}'
eq "the next visit with fast calls: the same verdict" "holding 12 alpha 0" "${OUT% sealed:*} $RC"

# A slow GitHub: gh pr view, through a stand-in that sleeps first.
seed
rm -f "$KOTO_STORE/context/$S/coord/report.json"
mkdir -p "$T/gslow"
cat > "$T/gslow/gh" <<EOF
#!/usr/bin/env bash
[ "\${1:-} \${2:-}" = "pr view" ] && sleep $SLOW
exec "$HERE/testdata/gh" "\$@"
EOF
chmod +x "$T/gslow/gh"
PATH="$T/gslow:$PATH" REPORT_FACTS_DEADLINE=$LATE_DEADLINE report '{"event":"report","unit":"alpha"}'
eq "a slow pull request read: a failed read with no verdict" "2 []" "$RC [$OUT]"
[ "$TOOK" -le $((LATE_DEADLINE + MARGIN)) ] && ok "  ... the action returns within its deadline plus a small margin (${TOOK} s)" \
    || bad "  ... the action returns within its deadline plus a small margin" "${TOOK} s"
grep -qF "report-facts: the pull request read (gh pr view 12 --repo acme/widgets) didn't finish within the action's $LATE_DEADLINE s deadline" "$T/err" \
    && ok "  ... and stderr names the read" || bad "  ... and stderr names the read" "$(cat "$T/err")"
[ -e "$KOTO_STORE/context/$S/coord/report.json" ] && bad "  ... and coord/report.json is not written" \
    || ok "  ... and coord/report.json is not written"

seed
log_evidence "$S" wait '{"event":"leg"}'
log_to "$S" wait leg_pick
log_capture "$S" WAIT_REQ req-1
log_to "$S" leg_pick wait_leg
log_capture "$S" WAIT_LEG execute
log_to "$S" wait_leg take_report
log_to "$S" take_report report_facts
START=$SECONDS
OUT=$(KOTO_CALL_DELAY=$SLOW REPORT_FACTS_DEADLINE=$FIRST_DEADLINE bash "$RF" --session "$S" 2> "$T/err")
RC=$?
TOOK=$((SECONDS - START))
log_to "$S" report_facts wait
eq "a slow holdings list on the leg path: a failed read with no verdict" "2 []" "$RC [$OUT]"
[ "$TOOK" -le $((FIRST_DEADLINE + MARGIN)) ] && ok "  ... within its deadline plus a small margin (${TOOK} s)" \
    || bad "  ... within its deadline plus a small margin" "${TOOK} s"
grep -qF "report-facts: the holdings read (state-holding.sh --list) didn't finish within the action's $FIRST_DEADLINE s deadline" "$T/err" \
    && ok "  ... and stderr names the read" || bad "  ... and stderr names the read" "$(cat "$T/err")"

done_tests report-facts
