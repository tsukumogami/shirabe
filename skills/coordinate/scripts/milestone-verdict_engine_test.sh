#!/usr/bin/env bash
# milestone-verdict_engine_test.sh -- a milestone roadmap's verdict step, the
# shipped coordinate.md driven through real koto against the testdata/gh
# stand-in (docs/designs/DESIGN-milestone-verdicts.md, Decision 1; the PLAN's
# step 1).
#
# Proves, on a roadmap/v2 run (its roadmap in the working tree, so the run
# opens with ROADMAP_FORM milestone) and a feature-roadmap run beside it:
#   1. a `done` report with no pull request for the host-state milestone,
#      through classify_report, lands at roadmap_status, not back at wait
#      with the name-your-pull-request route; on the feature run the same
#      report goes back to wait;
#   2. `landed` for the PR-bearing milestone reaches roadmap_status, where
#      roadmap-status.sh --unit prints `verdict-owed` and leaves no branch,
#      commit or pull request in the GitHub stand-in's log, and
#      `verdict_owed` reaches milestone_verdict; `deferred` goes back to
#      wait with its one row standing, pick (through a resume) reads the
#      milestone verdict_owed with its holding and after the holding is
#      retired, and the next `landed` reaches the verdict step again and
#      writes no second row;
#   3. a checked verdict, written as a session entry and opened with
#      roadmap-status.sh --verdict --entry (which posts it on the roadmap pull
#      request), then `recorded`, is confirmed by the record step and the
#      run reaches pick, where both milestones read verdict_owed; nothing was
#      merged;
#   3a. once main takes that edit and --confirm runs, a `failure` tick for
#      the Done milestone reaches milestone_reopen, `failed` goes back to
#      wait, and a checked failure entry, opened with roadmap-status.sh
#      --reopen --entry, then `opened`, is confirmed by the record step and reaches
#      pick, which passes over the milestone while its reopen is pending;
#   3b. with held pull requests on, a milestone whose issue's pull request the
#      fleet holds goes from `landed` back to `wait` and on to pick by the
#      step's own words: --confirm puts the done edit on the held pull request
#      and prints `held-edit`, `deferred` goes back to wait, and once that
#      pull request merges --confirm settles the verdict. A run that submitted
#      `recorded` before the merge leaves `record` once --confirm ran after
#      it, and one whose pull request had merged first submits `recorded`
#      straight away. No roadmap pull request is opened for the verdict;
#   4. on the feature run `landed` still opens the Done pull request;
#   5. the rendered merged_facts directive on the milestone run names the
#      milestone landing guidance, which carries no status-line pull request
#      instruction, while the feature run's names the feature guidance, which
#      does; merge_confirm, a check that passes straight through, is rendered
#      from the compiled template the same way.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/milestone-verdict_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
ORIG_PATH=$PATH
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
unset KOTO_STORE KOTO_COMPILED_HASH
. "$HERE/testdata/engine-session.sh"
. "$HERE/testdata/engine-tick.sh"    # pass_next: koto next, ticking on while reconcile_pass is pending
. "$HERE/testdata/engine-why.sh"
why_on_fail bad
mkdir -p "$T/bin"
ln -sf "$HERE/testdata/gh" "$T/bin/gh"
ln -sf "$HERE/testdata/board/stand-in-shirabe" "$T/bin/shirabe"
PATH="$T/bin:$ORIG_PATH"
export PATH
export HOME="$T/home" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME"
# state-entry.sh posts on an item only when its repository opts in to
# workflow content; acme/widgets does here, through the reader's stand-in.
printf '#!/usr/bin/env bash\necho include\n' > "$T/pr-content-reader"
export STATE_ENTRY_PR_CONTENT_READER="$T/pr-content-reader"
ln -s "$REPO_ROOT" "$T/plugin"
PR="$T/plugin"
PS="$PR/skills/coordinate/scripts"

# Ticks on while report_questions reads in the background (testdata/coordinate-engine-lib.sh's tick).
tick() { (KTG_SETTLE_TRIES=1200; ktg_settle_background; cd "$WD" && pass_next "$S" "$@" --no-cleanup 2>"$T/tick.err"); }
at() { tick "$@" | jq -r '.state // empty'; }
as_agent() { local s=$1; shift; (cd "$WD" && bash "$PS/$s" --session "$S" "$@" >"$T/w.out" 2>"$T/w.err"); }
pick_json() { (cd "$WD" && koto context get "$S" coord/pick.json 2>/dev/null); }
writes() { grep -cE 'POST repos/[^ ]*/git/refs|PUT repos|pr create' "$GH_DB.calls"; }
live_record() { (cd "$WD" && session_record "$S"); }
owed_rows() { live_record | jq --arg t "$1" '[(.work // [])[] | select(.kind == "verdict-owed" and .item == $t)] | length'; }
# retire_holding <unit>: the unit's holding and its Work row leave the record,
# as a teardown leaves them, the record written in place in the run's keys at
# its own written time.
retire_holding() {
    live_record > "$T/rec.json"
    jq -c --arg u "$1" 'del(.written) | .holdings |= map(select(.unit != $u))
        | .work = [(.work // [])[] | select((.kind == "holding" and .item == $u) | not)]' "$T/rec.json" > "$T/rec2.json"
    (cd "$WD" && session_seed "$S" "$(cat "$T/rec2.json")" "$(jq -r .written "$T/rec.json")") \
        || bad "the holding of $1 is retired" ""
}
merges() { grep -cE 'pr merge|pulls/[0-9]+/merge' "$GH_DB.calls"; }
run_rows() { # run_rows <active worker>: the Run rows, the worker told the address
    jq -nc --arg w "$1" '[{key: "arguments", value: "--roadmap", set_by: "the human", set: "2026-10-07T10:00Z"},
    {key: "cap", value: "2", set_by: "the human", set: "2026-10-07T10:00Z"},
    {key: "coordinator", value: "lane-coord", set_by: "lane-coord", set: "2026-10-07T10:00Z"},
    {key: "reports-to", value: "the human", set_by: "the human", set: "2026-10-07T10:00Z"},
    {key: "role", value: "manager", set_by: "start --role", set: "2026-10-07T10:00Z"},
    {key: "told", value: $w, set_by: "lane-coord", set: "2026-10-07T10:00Z"}]'; }
work_row() { # work_row <unit> <worker>: the active holding's next step
    jq -nc --arg u "$1" --arg w "$2" '[{item: $u, kind: "holding", who: $w, next: "report when finished", wakes: "0", updated: "2026-10-07T10:00Z"}]'; }

# open_run <name> <roadmap-text> <record-json> <local: yes|no>: a fresh GitHub
# stand-in with the roadmap on main, a working tree that holds the roadmap
# only when asked, and a run opened there, the record seeded into its session
# before its first find, and held at wait. Sets WD, S and RM.
open_run() {
    RM="docs/roadmaps/ROADMAP-$1.md"
    WD="$T/work-$1"
    mkdir -p "$WD/.niwa" "$WD/.claude"
    (cd "$WD" && git init -q && git remote add origin https://github.com/acme/widgets.git)
    echo '{}' > "$WD/.niwa/instance.json"
    jq -n '{permissions: {defaultMode: "bypassPermissions"}}' > "$WD/.claude/settings.json"
    if [ "$4" = yes ]; then mkdir -p "$WD/docs/roadmaps"; printf '%s\n' "$2" > "$WD/$RM"; fi
    db_init
    db '.files["acme/widgets"]["main:" + $p] = $t' --arg p "$RM" --arg t "$2"
    printf '["%s","--role","manager"]' "$RM" > "$T/args.json"
    S=$(cd "$WD" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err" | sed -n 's/^session=//p')
    [ -n "$S" ] || { bad "the $1 run opens" "$(cat "$T/open.err")"; return 1; }
    (cd "$WD" && session_seed "$S" "$3" 2026-10-07T10:00:00Z) || { bad "the $1 record is seeded into the run" ""; return 1; }
    local a b c
    a=$(at); b=$(tick --with-data '{"reconciled":"reported"}'); c=$(at --with-data '{"choice":"hold"}')
    [ "$a $(printf '%s' "$b" | jq -r '.state // empty') $c" = "reconcile pick wait" ] \
        || { bad "the $1 run reaches wait" "states [$a $c]: $(printf '%s' "$b" | jq -c '{state, blocking_conditions, error}' | cut -c1-1500) $(cat "$T/tick.err")"; return 1; }
}
# landing_file <directive-and-details>: the landing guidance file a rendered
# directive names, resolved in the plugin.
landing_file() { local m; m=$(grep -oE 'references/landing-[a-z]+-roadmap\.md' <<<"$1"); printf '%s\n' "${m%%$'\n'*}"; }
koto_store_ready || { echo "koto lacks the session store's features; the verdict step needs a newer koto"; done_tests milestone-verdict-engine; exit $?; }

# ---- the milestone run ------------------------------------------------------
cat > "$T/mv.md" <<'EOF'
---
schema: roadmap/v2
status: Active
---

# ROADMAP: milestones

## Features

### MV1: the plugin list

**Outcome:** A maintainer lists the plugins they installed.

**Evidence:**
- A reviewer, from a clean install with three sample plugins, runs
  `widgets list` and sees exactly those three names.
- The same reviewer removes one manifest and sees it named as skipped.

**Left open:** the output layout.

**Dependencies:** None
**Status:** In progress

### MV2: the host serves

**Outcome:** The host answers on its public name.

**Evidence:**
- An operator curls the host's public name and gets a 200.

**Left open:** None

**Dependencies:** None
**Status:** In progress

## Progress

- 2026-10-01: MV1 and MV2 started
EOF
MV=$(cat "$T/mv.md")
# MV1's holding is merged and waiting for its teardown, as is Feature 1's on
# the feature run below: each worker has finished, its one Claude job on this
# host stopped (DC_CLAUDE_HOME, worker-join.sh wj_jobs_finished;
# shirabe#2080).
export DC_CLAUDE_HOME="$T/claude"
# A seeded job's listing row (dispatch-common.sh dc_job_row) comes from a
# stub `claude agents --json --all` that lists nothing, never the host's real
# CLI.
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"
JD="$DC_CLAUDE_HOME/jobs" HA=0000a001 HF=0000fea1
mkdir -p "$JD/a001a001" "$JD/fea1fea1"
jq -nc --arg n "mv1_worker-$HA" '{name: $n, state: "done"}' > "$JD/a001a001/state.json"
jq -nc --arg n "feat_1-$HF" '{name: $n, state: "done"}' > "$JD/fea1fea1/state.json"
H1=$(holding mv1-worker "$(jq -nc --arg h "$SHA_HEAD" '{unit: "MV1", dispatch_status: "dispatched", branch: "feat/list", verified_head: $h, pull_request: ""}')")
H2=$(holding mv2-worker '{"unit": "MV2", "dispatch_status": "dispatched", "branch": "", "verified_head": "", "pull_request": ""}')
REC=$(record_json roadmap milestones | jq -c --argjson a "$H1" --argjson b "$H2" --argjson r "$(run_rows mv2-worker)" --argjson w "$(work_row MV2 mv2-worker)" '.holdings = [$a, $b] | .run = $r | .work = $w')

echo "== the milestone run =="
if open_run milestones "$MV" "$REC" yes; then
    MS_S=$S MS_WD=$WD
    echo "== 1. a finished report with no pull request =="
    eq "the host-state milestone's report reaches classify_report" classify_report \
        "$(at --with-data '{"event":"report","unit":"mv2-worker","report":"MV2 is done: the host answers on its public name. Nothing to merge."}')"
    eq "done with no pull request goes to roadmap_status, its landed handling, not back to wait" roadmap_status \
        "$(at --with-data '{"classification":"done"}')"
    sleep 1
    reset_calls
    as_agent roadmap-status.sh --unit MV2; eq "roadmap-status.sh --unit MV2 marks its verdict owed" "0 verdict-owed MV2" "$? $(cat "$T/w.out")"
    eq "it reaches the verdict step" milestone_verdict "$(at --with-data '{"status":"verdict_owed","unit":"MV2"}')"
    eq "deferred goes back to wait" wait "$(at --with-data '{"verdict":"deferred"}')"

    echo "== 2. landed reaches the verdict step =="
    eq "landed goes to roadmap_status" roadmap_status "$(at --with-data '{"event":"landed","unit":"MV1"}')"
    sleep 1
    reset_calls
    as_agent roadmap-status.sh --unit MV1 --outcome "acme/widgets#12"; eq "roadmap-status.sh --unit MV1 prints verdict-owed" "0 verdict-owed MV1" "$? $(cat "$T/w.out")"
    eq "  ... with no branch, commit or pull request in the stand-in's log" 0 "$(writes)"
    eq "verdict_owed reaches milestone_verdict" milestone_verdict "$(at --with-data '{"status":"verdict_owed","unit":"MV1"}')"
    eq "deferred goes back to wait" wait "$(at --with-data '{"verdict":"deferred"}')"
    eq "  ... with MV1's verdict-owed row standing, one of it" 1 "$(owed_rows MV1)"
    echo "== 2a. a deferred verdict at pick, with and without its holding =="
    eq "a resume reaches pick" pick "$(at --with-data '{"event":"resume"}')"
    eq "pick reads MV1 verdict_owed with its holding" "true mv1-worker" "$(pick_json | jq -r '.units[] | select(.unit == "MV1") | "\(.verdict_owed) \(.holding.worker)"')"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"
    retire_holding MV1
    eq "a resume reaches pick again" pick "$(at --with-data '{"event":"resume"}')"
    eq "pick reads MV1 verdict_owed with its holding retired" "true null" "$(pick_json | jq -r '.units[] | select(.unit == "MV1") | "\(.verdict_owed) \(.holding)"')"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"
    eq "the next landed tick comes back to roadmap_status" roadmap_status "$(at --with-data '{"event":"landed","unit":"MV1"}')"
    as_agent roadmap-status.sh --unit MV1; eq "  ... where --unit prints the same and writes nothing" "0 verdict-owed MV1 0" "$? $(cat "$T/w.out") $(writes)"
    eq "  ... and the verdict step is reached again" milestone_verdict "$(at --with-data '{"status":"verdict_owed","unit":"MV1"}')"
    eq "  ... with still one verdict-owed row for MV1" 1 "$(owed_rows MV1)"

    echo "== 3. a checked verdict, recorded =="
    TODAY=$(date -u +%Y-%m-%d)
    printf 'Verdict: MV1 -- verified\nChecked by: %s\nChecked on: %s\nSource: %s at %s\nWork checked: acme/widgets#12\n\nEvidence:\n1. held -- three names listed from a clean install\n2. held -- the removed manifest was named as skipped\n\nStrategy fit: fits -- it is the plugin bet\nFollow-ups: none\nChanges needed: none\n' \
        "$S" "$TODAY" "$RM" "$SHA_MAIN" > "$T/verdict.txt"
    bash "$PS/milestone.sh" check-verdict "$T/mv.md" MV1 "$T/verdict.txt" --worker mv1-worker > /dev/null 2>"$T/err"; eq "the entry passes milestone.sh check-verdict" 0 $?
    sleep 1
    as_agent state-entry.sh --kind milestone-verdict --on none --text-file "$T/verdict.txt"; eq "the entry is written into the session" 0 $?
    EN=$(sed -n 's|^record/entries/0*\([0-9][0-9]*\)$|\1|p' "$T/w.out")
    as_agent roadmap-status.sh --verdict MV1 --entry "$EN"; eq "roadmap-status.sh --verdict opens the roadmap edit, posting the entry on it" 0 $?
    PRN=$(jq -r '[.prs[] | select(.title == "docs(roadmap): record MV1, the plugin list, as done on its verdict")][0].number // empty' "$GH_DB")
    [ -n "$PRN" ] && ok "  ... titled for the milestone" || bad "  ... titled for the milestone" "$(jq -c '.prs' "$GH_DB")"
    eq "recorded: the record confirms the row and the run reaches pick" pick "$(at --with-data '{"verdict":"recorded","unit":"MV1"}')"
    eq "pick reads both milestones verdict_owed" "true true" "$(pick_json | jq -r '[.units[] | .verdict_owed | tostring] | join(" ")')"
    eq "nothing was merged" 0 "$(merges)"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"

    echo "== 3a. a failure against the Done milestone =="
    # main takes MV1's verdict edit and --confirm clears it, so MV1 reads Done.
    PRB=$(jq -r --argjson n "$PRN" '.prs[] | select(.number == $n) | .headRefName' "$GH_DB")
    db '.files["acme/widgets"]["main:" + $p] = .files["acme/widgets"][$b + ":" + $p]' --arg p "$RM" --arg b "$PRB"
    as_agent roadmap-status.sh --confirm MV1; eq "MV1's verdict edit is confirmed" 0 $?
    eq "failure reaches milestone_reopen" milestone_reopen "$(at --with-data '{"event":"failure","unit":"MV1"}')"
    eq "failed changes nothing and goes back to wait" wait "$(at --with-data '{"status":"failed"}')"
    eq "failure reaches milestone_reopen again" milestone_reopen "$(at --with-data '{"event":"failure","unit":"MV1"}')"
    sleep 1
    printf 'Failure: MV1\nReported by: an operator\nSeen on: %s\nClause: 2\nWhat was seen: the removed manifest was listed as installed\n' "$TODAY" > "$T/failure.txt"
    jq -r --arg k "main:$RM" '.files["acme/widgets"][$k]' "$GH_DB" > "$T/main.md"
    bash "$PS/milestone.sh" check-failure "$T/main.md" MV1 "$T/failure.txt" > /dev/null 2>"$T/err"; eq "the failure passes milestone.sh check-failure" 0 $?
    as_agent state-entry.sh --kind milestone-failure --on none --text-file "$T/failure.txt"; eq "the failure is written into the session" 0 $?
    FN=$(sed -n 's|^record/entries/0*\([0-9][0-9]*\)$|\1|p' "$T/w.out")
    as_agent roadmap-status.sh --reopen MV1 --entry "$FN"; eq "roadmap-status.sh --reopen opens the reopen edit, posting the failure on it" 0 $?
    [ -n "$(jq -r '[.prs[] | select(.title == "docs(roadmap): reopen MV1, the plugin list, on a reported failure")][0].number // empty' "$GH_DB")" ] \
        && ok "  ... titled for the reopen" || bad "  ... titled for the reopen" "$(jq -c '.prs' "$GH_DB")"
    eq "opened: the record confirms the row and the run reaches pick" pick "$(at --with-data '{"status":"opened","unit":"MV1"}')"
    eq "pick passes over MV1 while the reopen is pending" "true" "$(pick_json | jq -r '.units[] | select(.unit == "MV1") | .landed != null')"
    eq "nothing was merged" 0 "$(merges)"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"
fi

# ---- the milestone run with held pull requests on ---------------------------
# MV1 and MV2 carry issues #41 and #42, and the fleet holds #9 and #10 for
# them, each from a branch that started at main. held-read.sh is a stand-in
# (its own suite covers it); the record, roadmap-status.sh, state-entry.sh,
# state-confirm.sh and koto are real.
HMV=$(awk '/^### MV/ { m = substr($2, 3, 1) } { print } /^\*\*Status:\*\*/ { print "**Issue:** acme/widgets#4" m }' "$T/mv.md")
cat > "$T/held-read" <<'EOF'
#!/usr/bin/env bash
n=9; case "$2" in *#42) n=10 ;; esac
printf 'holder=mine\npr=acme/widgets#%s class=mine silent=no\n' "$n"
EOF
# held_pr <n> <issue n> <branch> <fleet>: an open held pull request, recorded.
held_pr() {
    db '.branches["acme/widgets"][$b] = $s | .files["acme/widgets"][$b + ":" + $p] = $r
        | .files["acme/widgets"]["b000000000000000000000000000000000000001:" + $p] = $r
        | .merge_base["acme/widgets"]["main..." + $b] = "b000000000000000000000000000000000000001"
        | .prs += [{repo: "acme/widgets", number: $n, title: "feat: the work", body: ("The work.\n\nCloses #" + $i + ".\n\n---\n\nNotes."), state: "OPEN", isDraft: true,
                    isCrossRepository: false, baseRefName: "main", headRefName: $b, headRefOid: $s, author: "coord"}]' \
        --argjson n "$1" --arg i "$2" --arg b "$3" --arg p "$RM" --arg r "$HMV" --arg s "c0000000000000000000000000000000000000$(printf %02d "$1")"
    jq -nc --arg b "$3" --arg i "acme/widgets#$2" --argjson n "$1" '{branch: $b, issue: $i, number: $n, plan: null, repo: "acme/widgets", state: "held"}' > "$T/held.json"
    (PROG=held-pr; . "$PR/skills/execute/scripts/held/held-lib.sh"; hl_write "$4" "held/acme/widgets/$1.json" < "$T/held.json") > "$T/w.err" 2>&1 \
        || bad "#$1 is recorded as held" "$(cat "$T/w.err")"
}
# held_merge <n>: GitHub merges it; main takes its milestone's done edit.
held_merge() {
    local t=MV1; [ "$1" = 10 ] && t=MV2
    db '.files["acme/widgets"]["main:" + $p] = $r | (.prs[] | select(.number == $n) | .state) = "MERGED"' --argjson n "$1" --arg p "$RM" \
        --arg r "$(jq -r --arg k "main:$RM" '.files["acme/widgets"][$k]' "$GH_DB" | awk -v t="### $t:" '/^### / { b = index($0, t) == 1 } b && /^\*\*Status:/ { print "**Status:** Done"; next } { print }')"
}
verdict_entry() { # verdict_entry <tag> <clauses>: its checked verdict, recorded
    { printf 'Verdict: %s -- verified\nChecked by: %s\nChecked on: %s\nSource: %s at %s\nWork checked: acme/widgets#9\n\nEvidence:\n1. held -- seen\n' "$1" "$S" "$(date -u +%Y-%m-%d)" "$RM" "$SHA_MAIN"
      [ "$2" = 1 ] || printf '2. held -- seen\n'
      printf '\nStrategy fit: fits -- it is the bet\nFollow-ups: none\nChanges needed: none\n'; } > "$T/v.txt"
    bash "$PS/milestone.sh" check-verdict "$T/hmv.md" "$1" "$T/v.txt" --worker mv1-worker > /dev/null 2>"$T/err" || bad "$1's entry passes check-verdict" "$(cat "$T/err")"
    as_agent state-entry.sh --kind milestone-verdict --on none --text-file "$T/v.txt" || bad "$1's entry is recorded" "$(cat "$T/w.err")"
}
confirm_held() { as_agent roadmap-status.sh --confirm "$1"; printf '%s %s' "$?" "$(head -1 "$T/w.out")"; }
held_rec() { jq -c --argjson r "$(record_json roadmap "$1")" '$r + {holdings, run, work}' <<<"$REC"; }
roadmap_prs() { jq '[.prs[] | select(.number != 9 and .number != 10)] | length' "$GH_DB"; }
run_fleet() { (cd "$WD" && koto context get "$S" fleet_id 2>/dev/null); }

echo "== 3b. landing through a held pull request =="
printf '%s\n' "$HMV" > "$T/hmv.md"
chmod +x "$T/held-read"
export SHIRABE_HELD_PR=on RS_HELD_READ="$T/held-read"
if open_run held "$HMV" "$(held_rec held)" yes; then
    FL=$(run_fleet)
    [ -n "$FL" ] && ok "the run has its fleet" || bad "the run has its fleet" ""
    held_pr 9 41 feat/list "$FL"; held_pr 10 42 feat/host "$FL"
    before=$(roadmap_prs)
    eq "landed goes to roadmap_status" roadmap_status "$(at --with-data '{"event":"landed","unit":"MV1"}')"
    sleep 1
    as_agent roadmap-status.sh --unit MV1 --outcome "acme/widgets#9"
    OUT=$(tick --with-data '{"status":"verdict_owed","unit":"MV1"}')
    eq "verdict_owed reaches milestone_verdict" milestone_verdict "$(jq -r .state <<<"$OUT")"
    TXT=$(jq -r '.. | strings' <<<"$OUT")
    eq "  ... whose text names the command, what it prints and the answer" "yes:yes:yes:" \
        "$(for w in '--confirm "<tag>"' 'held-edit <url>' 'verdict: deferred'; do grep -qF -- "$w" <<<"$TXT" && printf yes: || printf no:; done)"
    verdict_entry MV1 2
    eq "--confirm puts the done edit on the held pull request" "1 held-edit https://github.com/acme/widgets/pull/9" "$(confirm_held MV1)"
    eq "deferred goes back to wait" wait "$(at --with-data '{"verdict":"deferred"}')"
    eq "  ... with the verdict still owed" 1 "$(owed_rows MV1)"
    held_merge 9
    eq "once it merged, --confirm settles the verdict" 0 "$(confirm_held MV1 | cut -d' ' -f1)"
    eq "  ... and nothing is owed" 0 "$(owed_rows MV1)"
    eq "a resume reaches pick" pick "$(at --with-data '{"event":"resume"}')"
    eq "  ... which reads MV1 done, with no verdict owed" "true false" "$(pick_json | jq -r '.units[] | select(.unit == "MV1") | "\(.done) \(.verdict_owed)"')"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"

    # MV2's run submits `recorded` while #10 is still open.
    eq "MV2: landed goes to roadmap_status" roadmap_status "$(at --with-data '{"event":"landed","unit":"MV2"}')"
    sleep 1
    as_agent roadmap-status.sh --unit MV2 --outcome "acme/widgets#10"
    eq "  ... and on to the verdict" milestone_verdict "$(at --with-data '{"status":"verdict_owed","unit":"MV2"}')"
    verdict_entry MV2 1
    eq "  ... the done edit goes on #10" "1 held-edit https://github.com/acme/widgets/pull/10" "$(confirm_held MV2)"
    eq "recorded before the merge holds at record" record "$(at --with-data '{"verdict":"recorded","unit":"MV2"}')"
    WHY=$(cd "$WD" && koto context get "$S" coord/record_confirm.json 2>/dev/null)
    jq -r .expectation <<<"$WHY" | grep -qF 'roadmap-status.sh --confirm "MV2"' \
        && ok "  ... and what it waits for names the command" || bad "  ... and what it waits for names the command" "$WHY"
    eq "  ... a tick changes nothing while #10 is open" record "$(at)"
    held_merge 10
    sleep 1
    eq "  ... --confirm after the merge settles it" 0 "$(confirm_held MV2 | cut -d' ' -f1)"
    # Both milestones are done now and their workers still hold rows, so the
    # run stops at the roadmap's own close, past record and pick.
    eq "  ... and the next tick leaves record" roadmap_blocked "$(at)"
    eq "no roadmap pull request was opened for either verdict" "$before" "$(roadmap_prs)"
    eq "nothing was merged by the run" 0 "$(merges)"
fi
# The pull request merged with its done edit before the verdict step's own
# --confirm: the verdict is settled there and then, and `recorded` goes on.
if open_run held-late "$HMV" "$(held_rec held-late)" yes; then
    held_pr 9 41 feat/list "$(run_fleet)"
    at --with-data '{"event":"landed","unit":"MV1"}' > /dev/null
    sleep 1
    as_agent roadmap-status.sh --unit MV1 --outcome "acme/widgets#9"
    eq "merged first: the verdict step is reached" milestone_verdict "$(at --with-data '{"status":"verdict_owed","unit":"MV1"}')"
    verdict_entry MV1 2
    held_merge 9
    eq "  ... --confirm settles it" 0 "$(confirm_held MV1 | cut -d' ' -f1)"
    eq "  ... and recorded goes on to pick" pick "$(at --with-data '{"verdict":"recorded","unit":"MV1"}')"
fi
unset SHIRABE_HELD_PR RS_HELD_READ

# ---- the feature run --------------------------------------------------------
FR=$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n\nThe first.\n\n### Feature 2: second\n**Dependencies:** None\n**Status:** In progress\n\nThe second.\n')
F1=$(holding feat-1 "$(jq -nc --arg h "$SHA_HEAD" '{unit: "Feature 1", dispatch_status: "dispatched", branch: "feat/first", verified_head: $h, pull_request: ""}')")
F2=$(holding feat-2 '{"unit": "Feature 2", "dispatch_status": "dispatched", "branch": "", "verified_head": "", "pull_request": ""}')
FREC=$(record_json roadmap features | jq -c --argjson a "$F1" --argjson b "$F2" --argjson r "$(run_rows feat-2)" --argjson w "$(work_row "Feature 2" feat-2)" '.holdings = [$a, $b] | .run = $r | .work = $w')

echo "== the feature run =="
if open_run features "$FR" "$FREC" no; then
    FE_S=$S FE_WD=$WD
    eq "a report naming no pull request reaches classify_report" classify_report \
        "$(at --with-data '{"event":"report","unit":"feat-2","report":"all done"}')"
    eq "done with no pull request goes back to wait, to ask for one" wait "$(at --with-data '{"classification":"done"}')"
    echo "== 4. landed still opens the Done pull request =="
    eq "landed goes to roadmap_status" roadmap_status "$(at --with-data '{"event":"landed","unit":"Feature 1"}')"
    sleep 1
    as_agent roadmap-status.sh --unit "Feature 1" --outcome "acme/widgets#12, the first"; eq "roadmap-status.sh opens the Done pull request" 0 $?
    [ -n "$(jq -r '[.prs[] | select(.title == "docs(roadmap): record Feature 1, first, as done")][0].number // empty' "$GH_DB")" ] \
        && ok "  ... titled for the feature" || bad "  ... titled for the feature" "$(jq -c '.prs' "$GH_DB")"
    eq "record confirms the row and the run reaches pick" pick "$(at --with-data '{"status":"opened","unit":"Feature 1"}')"
    eq "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"
fi

# ---- 5. the merge directives -----------------------------------------------
echo "== 5. the merge directives =="
# merged_facts, held by a failed read of the pull request GitHub merged, so
# its directive is what the run shows. The record is the session's, so the
# read that fails is the pull request's: the merged unit is a holding with a
# pull request link (#12), added to the record first, and the event names it.
# render_merged <session> <wd>: the directive and details koto renders there.
render_merged() {
    S=$1 WD=$2
    live_record > "$T/rec.json"
    jq -c --argjson h "$(holding merged-worker '{"unit": "Merged"}')" 'del(.written) | .holdings = ((.holdings // []) + [$h])' "$T/rec.json" > "$T/rec2.json"
    (cd "$WD" && session_seed "$S" "$(cat "$T/rec2.json")" "$(jq -r .written "$T/rec.json")") \
        || bad "the merged holding is added to the record" ""
    db '.fail = [{match: "pr view", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
    tick --with-data '{"event":"merged","unit":"merged-worker"}' > /dev/null
    (cd "$WD" && koto status "$S" 2>/dev/null) | jq -r '"\(.current_state)\n\(.directive // "")\n\(.details // "")"'
    db '.fail = []'
}
if [ -n "${MS_S-}" ]; then
    OUT=$(render_merged "$MS_S" "$MS_WD")
    eq "the milestone run holds at merged_facts" merged_facts "$(head -1 <<<"$OUT")"
    F=$(landing_file "$OUT")
    eq "  ... its rendered directive names the milestone guidance" references/landing-milestone-roadmap.md "$F"
    grep -qi 'status line' <<<"$OUT" && bad "  ... and carries no status-line instruction itself" || ok "  ... and carries no status-line instruction itself"
    grep -qi 'status line' "$PR/skills/coordinate/$F" && bad "  ... nor does the guidance it names" "$(grep -i 'status line' "$PR/skills/coordinate/$F")" \
        || ok "  ... nor does the guidance it names"
fi
if [ -n "${FE_S-}" ]; then
    OUT=$(render_merged "$FE_S" "$FE_WD")
    eq "the feature run holds at merged_facts" merged_facts "$(head -1 <<<"$OUT")"
    F=$(landing_file "$OUT")
    eq "  ... its rendered directive names the feature guidance" references/landing-feature-roadmap.md "$F"
    grep -q "sets the feature's status line" "$PR/skills/coordinate/$F" && ok "  ... which still says to dispatch the status-line pull request" \
        || bad "  ... which still says to dispatch the status-line pull request"
fi
# merge_confirm passes straight through on a confirmed merge; its text is the
# compiled template's with ROADMAP_FORM substituted, as koto renders it.
J=$(koto template compile "$PR/skills/coordinate/koto-templates/coordinate.md" 2>/dev/null)
TXT=$(jq -r '.states.merge_confirm | "\(.directive)\n\(.details // "")"' "$J")
for form in milestone feature; do
    F=$(landing_file "$(printf '%s' "$TXT" | sed "s/{{ROADMAP_FORM}}/$form/g")")
    eq "merge_confirm rendered for a $form roadmap names its guidance" "references/landing-$form-roadmap.md" "$F"
done
grep -qi 'status line' <<<"$TXT" && bad "merge_confirm carries no status-line instruction itself" || ok "merge_confirm carries no status-line instruction itself"

done_tests milestone-verdict-engine
