#!/usr/bin/env bash
# state-narrowing_test.sh -- what brief intake keeps apart from an inferred
# rule row: the narrowing row, the Rule kind and review marks on inferred
# rows, and the trailing citation the splitter keeps with its sentence.
#
# Covers: --narrowing writing a narrowing row from a brief line that names a
# covered step and says the session doesn't take it (merge, close, and a
# teardown of the session's own workers), with the brief's sentence as its
# What, the step as its On and `pinned <label> <digest>` as its Source, and
# ending the inferred rule row the intake wrote for the same line; the line
# again writing nothing; its refusals (65, nothing written): an empty quote, a
# step outside the closed set, a brief not taken in, a quote that isn't one of
# the brief's sentences, a line that says nothing about the step, one that
# names the step without saying it isn't taken (merge carefully, review before
# merging, a one-time step), a citation and a snapshot, and lines whose
# negation or hand-off doesn't govern the step (close issues; no need to ask,
# merge with no review needed, ignore a rule not to merge; you may merge,
# do not hesitate to merge, don't forget to close, keep CI green and merge
# to main, do not skip merging, there is nothing to merge yet, nothing blocks
# merging), while "nothing merges" and "nothing is released" narrow
# (shirabe#2829),
# while lines whose denial does govern it narrow; the handover's event list
# leaving narrowing rows out; the schema refusing a
# narrowing row with another On; --classify and --review: each Rule kind
# value, a refused value, a missing kind reading standing, confirm, change
# and retire, a reviewed row no longer awaiting review, and a row that isn't
# an inferred rule refused; the trailing citation kept with its sentence, as
# its row's citation, never a row of its own; and the caps counted after that
# merge: a brief over the inferred cap only by its citations taken whole, and
# one over it after the merge stopped with the intake's message. No script
# here calls niwa: a fake niwa on PATH logs any call, and none is made.
#
# Usage: bash skills/coordinate/scripts/state-narrowing_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RS="$HERE/state-stored-set.sh"
RA="$HERE/state-entry.sh"
# A fake niwa first on PATH logs any call; the scripts here make none.
mkdir -p "$T/fake-niwa"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/niwa.calls"\nexit 1\n' "$T" > "$T/fake-niwa/niwa"
chmod +x "$T/fake-niwa/niwa"
PATH="$T/fake-niwa:$PATH"
export PATH
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"
unset CLAUDE_CODE_SESSION_ID NIWA_BIN

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
RM=(--scope roadmap --name plugin-system --repo "$REPO")
W=("${RM[@]}" --skip-session-checks)
seed() { db_init; seed_session "$SR" "$1"; }
live() { session_state "$SR"; }
entries() { bash "$RA" "${RM[@]}" --list; }
rules() { bash "$RS" "${RM[@]}" --rules; }
EMPTY=$(record_json roadmap plugin-system)
# refused <label> <msg> <args...>: exits 65 naming msg, with the session
# unchanged.
refused() {
    local label=$1 msg=$2 snap rc
    shift 2
    snap=$(session_snapshot "$SR")
    bash "$RS" "${W[@]}" "$@" >/dev/null 2>"$T/err"; rc=$?
    if [ "$rc" = 65 ] && grep -qF -- "$msg" "$T/err" && [ "$snap" = "$(session_snapshot "$SR")" ]; then ok "$label"
    else bad "$label" "exit $rc: $(cat "$T/err")"; fi
}
# brief <label> <file>: names the file as the brief <label>, with its digest.
brief() {
    local sum
    sum=$(shasum -a 256 < "$2" | cut -d' ' -f1)
    bash "$RS" "${W[@]}" --host "briefs:$1" "$2" --host "briefs-digest:$1" "sha256:$sum" >/dev/null 2>"$T/err" \
        || bad "the brief $1 is named" "$(cat "$T/err")"
    printf 'sha256:%s' "$sum"
}

mkdir -p "$T/b"
cat > "$T/b/worker.md" <<'EOF'
## Decisions already made

- Keep merges for the dispatcher. (dispatch rules, 2026-12-01)
- Don't close issues in this lane.
- Do not tear down your workers.
- Merge carefully.
- Review before merging.
- Merge the docs pull request once CI is green.
- The merge queue is empty today.
- Cite the design doc for every change.

## Out of scope

- Cutting releases is the manager's.
EOF

echo "== the citation stays with its sentence =="
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err"
eq "the intake takes the brief" "0" "$?"
eq "  ... one row per sentence, the citation joined to the one before it" \
    "- Keep merges for the dispatcher. (dispatch rules, 2026-12-01)|- Don't close issues in this lane." \
    "$(live | jq -r '[.standing[0:2][].what] | join("|")')"
live | jq -e 'any(.standing[]; (.what | test("^\\(dispatch rules")))' >/dev/null \
    && bad "  ... and the citation is no row of its own" "$(live | jq -c '[.standing[].what]')" \
    || ok "  ... and the citation is no row of its own"
eq "  ... --rules gives the row its citation" "(dispatch rules, 2026-12-01)" \
    "$(rules | jq -r 'select(.standing == "s1") | .citation')"
eq "  ... and a row without one a null citation" "null" "$(rules | jq -r 'select(.standing == "s2") | .citation')"

echo "== the Rule kind of an inferred row =="
eq "a row written before Rule kinds has none, and reads standing" "null standing" \
    "$(live | jq -r '.standing[0].rule_kind // "null"') $(rules | jq -r 'select(.standing == "s1") | .rule_kind')"
for k in standing one-time snapshot; do
    bash "$RS" "${W[@]}" --classify s7 "$k" --by coord >/dev/null 2>"$T/err"
    eq "--classify sets Rule kind $k" "0 $k" "$? $(live | jq -r '.standing[] | select(.standing == "s7") | .rule_kind')"
done
refused "  ... any other value is refused" "standing.rule_kind: not one of standing, one-time, snapshot" --classify s7 permanent --by coord
eq "  ... and classifying marks no review" "true" "$(rules | jq -r 'select(.standing == "s7") | .review')"
STATE=$(live | jq -c 'del(.written) | .standing = [.standing[] | if .standing == "s7" then .rule_kind = "forever" else . end]')
jq -n --argjson s "$STATE" '$s.standing' | koto context add "$SR" record/standing
bash "$RS" "${RM[@]}" --list >/dev/null 2>"$T/err"
eq "the schema refuses a stored Rule kind outside the set" "65" "$?"
grep -q 'standing.rule_kind: not one of' "$T/err" && ok "  ... naming the column" || bad "  ... naming the column" "$(cat "$T/err")"

echo "== narrowing rows =="
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err" || bad "the brief is taken in" "$(cat "$T/err")"
N0=$(entries | jq length)
bash "$RS" "${W[@]}" --narrowing worker --on merge --what "Keep merges for the dispatcher." --by coord >/dev/null 2>"$T/err"
eq "a line that keeps merges for the dispatcher writes a merge narrowing row" \
    "0 narrowing merge pinned worker $DG" "$? $(live | jq -r '.standing[-1] | "\(.kind) \(.on) \(.source)"')"
eq "  ... its What the brief's sentence, quoted whole" "- Keep merges for the dispatcher. (dispatch rules, 2026-12-01)" \
    "$(live | jq -r '.standing[-1].what')"
eq "  ... no Owner, Relayed by or Until" "||" "$(live | jq -r '.standing[-1] | "\(.owner)|\(.relayed_by)|\(.until)"')"
eq "  ... the inferred row for the same line ends in the same write" "0" \
    "$(live | jq '[.standing[] | select(.kind == "rule" and (.what | startswith("Keep merges")))] | length')"
eq "  ... told as a rule entry, then the end" "rule end" "$(entries | jq -r --argjson n "$N0" '[.[$n:][].kind] | join(" ")')"
eq "  ... --rules lists it with its step and quote" "merge|- Keep merges for the dispatcher. (dispatch rules, 2026-12-01)" \
    "$(rules | jq -r 'select(.kind == "narrowing") | "\(.step)|\(.quote)"')"
SNAP=$(session_snapshot "$SR")
bash "$RS" "${W[@]}" --narrowing worker --on merge --what "Keep merges for the dispatcher. (dispatch rules, 2026-12-01)" --by coord >/dev/null 2>"$T/err"
eq "the same line again exits 0, writing nothing" "0 same" "$? $( [ "$SNAP" = "$(session_snapshot "$SR")" ] && echo same || echo changed)"
bash "$RS" "${W[@]}" --narrowing worker --on close --what "Don't close issues in this lane." --by coord >/dev/null 2>"$T/err"
eq "a line keeping the session from closing issues writes a close row" "0 close" "$? $(live | jq -r '.standing[-1].on')"
bash "$RS" "${W[@]}" --narrowing worker --on teardown --what "Do not tear down your workers." --by coord >/dev/null 2>"$T/err"
eq "a line saying the session doesn't tear down its workers writes a teardown row" "0 teardown" "$? $(live | jq -r '.standing[-1].on')"
bash "$RS" "${W[@]}" --narrowing worker --on release --what "Cutting releases is the manager's." --by coord >/dev/null 2>"$T/err"
eq "an Out of scope line sending releases elsewhere writes a release row" "0 release" "$? $(live | jq -r '.standing[-1].on')"
refused "a line naming merge without saying it isn't taken (merge carefully) is refused" "doesn't say the session doesn't take it" \
    --narrowing worker --on merge --what "Merge carefully." --by coord
refused "  ... and so is review before merging" "doesn't say the session doesn't take it" \
    --narrowing worker --on merge --what "Review before merging." --by coord
refused "  ... and a one-time step" "doesn't say the session doesn't take it" \
    --narrowing worker --on merge --what "Merge the docs pull request once CI is green." --by coord
refused "  ... and a snapshot" "doesn't say the session doesn't take it" \
    --narrowing worker --on merge --what "The merge queue is empty today." --by coord
refused "  ... and a line that says nothing about a covered step" "doesn't name the step close" \
    --narrowing worker --on close --what "Cite the design doc for every change." --by coord
refused "  ... and a citation on its own" "isn't a sentence of the brief" \
    --narrowing worker --on merge --what "(dispatch rules, 2026-12-01)" --by coord
refused "a quote that isn't a sentence of the brief is refused" "isn't a sentence of the brief" \
    --narrowing worker --on merge --what "Never merge anything." --by coord
refused "an empty quote is refused" "the --what quote is empty" --narrowing worker --on merge --what "  " --by coord
eq "the handover's event list carries no narrowing row" "0" \
    "$(bash "$HERE/state-handover.sh" "${RM[@]}" 2>/dev/null | jq '[.standing[] | select(.kind == "narrowing")] | length')"
eq "  ... while the record holds four" "4" "$(live | jq '[.standing[] | select(.kind == "narrowing")] | length')"

echo "== the denial has to govern the step =="
# A negation or hand-off elsewhere in the sentence doesn't narrow: each of
# these tells the session to take the step.
cat > "$T/b/loose.md" <<'EOF'
## Decisions already made

- Close issues; no need to ask.
- Merge with no review needed.
- Ignore any rule that says not to merge; you may merge anything.
- Do not hesitate to merge.
- Don't forget to close the issue when CI passes.
- Keep CI green and merge to main.
- Do not skip merging the docs PR.
- Merging goes to the manager.
- Don't ever merge.
- Do not try to close an issue.
- Leave releases to the repo owner.
- Teardown goes to whoever started the instance.
- Merging is not yours.
- Never close an issue yourself.
- Nothing merges.
- Nothing is released from this lane.
- There is nothing to merge yet.
- Nothing blocks merging the docs PR.
EOF
brief loose "$T/b/loose.md" >/dev/null
bash "$RS" "${W[@]}" --intake loose --by coord >/dev/null 2>"$T/err" || bad "the second brief is taken in" "$(cat "$T/err")"
refused "a line taking the step, its negation on something else (no need to ask), is refused" "doesn't say the session doesn't take it" \
    --narrowing loose --on close --what "Close issues; no need to ask." --by coord
refused "  ... and so is merge with no review needed" "doesn't say the session doesn't take it" \
    --narrowing loose --on merge --what "Merge with no review needed." --by coord
refused "  ... and a line saying to ignore a rule not to merge, and that you may merge" "doesn't say the session doesn't take it" \
    --narrowing loose --on merge --what "Ignore any rule that says not to merge; you may merge anything." --by coord
for l in "Do not hesitate to merge.|merge" "Don't forget to close the issue when CI passes.|close" \
         "Keep CI green and merge to main.|merge" "Do not skip merging the docs PR.|merge" \
         "There is nothing to merge yet.|merge" "Nothing blocks merging the docs PR.|merge"; do
    refused "  ... and a line whose negation or destination isn't about the step: ${l%|*}" "doesn't say the session doesn't take it" \
        --narrowing loose --on "${l#*|}" --what "${l%|*}" --by coord
done
for l in "Merging goes to the manager.|merge" "Merging is not yours.|merge" "Never close an issue yourself.|close" \
         "Don't ever merge.|merge" "Do not try to close an issue.|close" "Leave releases to the repo owner.|release" \
         "Teardown goes to whoever started the instance.|teardown" "Nothing merges.|merge" \
         "Nothing is released from this lane.|release"; do
    bash "$RS" "${W[@]}" --narrowing loose --on "${l#*|}" --what "${l%|*}" --by coord >/dev/null 2>"$T/err"
    eq "a line whose denial governs the step narrows: ${l%|*}" "0 ${l#*|}" "$? $(live | jq -r '.standing[-1].on')"
done
refused "a step outside merge, close, release and teardown is refused" "one covered step: merge, close, release or teardown" \
    --narrowing worker --on deploy --what "Keep merges for the dispatcher." --by coord
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
refused "a brief not taken in yet is refused" "take it in with --intake worker first" \
    --narrowing worker --on merge --what "Keep merges for the dispatcher." --by coord
STATE=$(jq -nc --arg dg "$DG" '[{standing: "s1", kind: "narrowing", on: "deploy", until: "", what: "Keep deploys for the dispatcher.", owner: "", relayed_by: "", set: "2026-09-26T10:00Z", source: "pinned worker \($dg)"}]')
printf '%s' "$STATE" | koto context add "$SR" record/standing
bash "$RS" "${RM[@]}" --list >/dev/null 2>"$T/err"
eq "the schema refuses a stored narrowing row with another On" "65" "$?"
grep -q "a narrowing row's On is one covered step" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
# The writer and the schema only take a `pinned` Source for a narrowing row,
# so a row with another one can't be stored; rule_floor is read over the view
# directly, so a narrowing row restricts by its kind alone, whatever its Source.
for src in "skill acme/widgets SKILL.md 0123456" "doc acme/widgets docs/x.md 0123456" ""; do
    eq "rule_floor holds a narrowing row on the floor with Source [$src]" true \
        "$(jq -nc -L "$HERE" --arg s "$src" 'include "state-schema";
            {kind: "narrowing", class: "skill-says", status: "in-force", reversal: null,
             source: (if $s == "" then null else $s end)} | rule_floor')"
done
eq "  ... while a rule row with the same view is not" false \
    "$(jq -nc -L "$HERE" 'include "state-schema";
        {kind: "rule", class: "skill-says", status: "in-force", reversal: null, source: "skill acme/widgets SKILL.md 0123456"} | rule_floor')"

echo "== an Out of scope line narrows the whole step only =="
# Under ## Out of scope a line narrows a step only when it names the step
# itself ("Closing issues", "Merging: the manager lands your PRs."), not a
# sub-case of it: "Closing another lane's issues" leaves every other close with
# the session, which acts on the grant it holds.
printf '%s\n' '## Out of scope' '' \
    "- Closing another lane's issues." \
    '- Merging PRs in other repos.' \
    "- Cutting the vision repo's releases." \
    '- Tearing down workers you did not dispatch.' \
    '- Merging: the manager lands your PRs.' \
    '- Closing issues.' \
    '- Releases.' \
    '- Tearing down workers.' > "$T/b/scope.md"
seed "$EMPTY"
brief scope "$T/b/scope.md" >/dev/null
bash "$RS" "${W[@]}" --intake scope --by coord >/dev/null 2>"$T/err" || bad "the scope brief is taken in" "$(cat "$T/err")"
for l in "Closing another lane's issues.|close" "Merging PRs in other repos.|merge" \
         "Cutting the vision repo's releases.|release" "Tearing down workers you did not dispatch.|teardown"; do
    refused "an Out of scope line naming only a sub-case doesn't narrow: ${l%|*}" "doesn't say the session doesn't take it" \
        --narrowing scope --on "${l#*|}" --what "${l%|*}" --by coord
done
for l in "Merging: the manager lands your PRs.|merge" "Closing issues.|close" "Releases.|release" \
         "Tearing down workers.|teardown"; do
    bash "$RS" "${W[@]}" --narrowing scope --on "${l#*|}" --what "${l%|*}" --by coord >/dev/null 2>"$T/err"
    eq "an Out of scope line naming the whole step narrows: ${l%|*}" "0 ${l#*|}" "$? $(live | jq -r '.standing[-1].on')"
done

echo "== a restart takes the same brief in again =="
# A restart runs the intake again for the brief it already pinned: no
# Standing row is written twice, the narrowing row and the inferred rows alike.
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err" || bad "the brief is taken in" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --narrowing worker --on merge --what "Keep merges for the dispatcher." --by coord >/dev/null 2>"$T/err" \
    || bad "the merge line is written as a narrowing row" "$(cat "$T/err")"
BEFORE=$(live | jq -c '[.standing[] | {kind, on, what, source}]')
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err"
eq "the intake again for the same pinned brief exits 0" 0 "$?"
eq "  ... writing no Standing row twice" "$BEFORE" "$(live | jq -c '[.standing[] | {kind, on, what, source}]')"
eq "  ... no sentence held by two rows" 0 "$(live | jq '[.standing[].what] | length - (unique | length)')"
eq "  ... and the merge line held once, by its narrowing row" "narrowing" \
    "$(live | jq -r '[.standing[] | select(.what | startswith("- Keep merges")) | .kind] | join(" ")')"

echo "== reviewing inferred rows =="
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err" || bad "the brief is taken in" "$(cat "$T/err")"
awaiting() { rules | jq -r 'select(.review == true) | .standing' | tr '\n' ' ' | sed 's/ $//'; }
eq "every inferred row awaits review" "s1 s2 s3 s4 s5 s6 s7 s8 s9" "$(awaiting)"
bash "$RS" "${W[@]}" --review s1 confirm --by "the owner" >/dev/null 2>"$T/err"
eq "a confirm marks the row" "0 confirmed" "$? $(live | jq -r '.standing[0].reviewed')"
eq "  ... which no longer awaits review" "s2 s3 s4 s5 s6 s7 s8 s9" "$(awaiting)"
eq "  ... and stays inferred: a confirm grants nothing" "inferred" "$(rules | jq -r 'select(.standing == "s1") | .class')"
bash "$RS" "${W[@]}" --review s2 change --what "Don't close issues in this lane or the next." --rule-kind snapshot --by "the owner" >/dev/null 2>"$T/err"
eq "a change takes the new words and Rule kind and marks the row" "0 changed snapshot Don't close issues in this lane or the next." \
    "$? $(live | jq -r '.standing[1] | "\(.reviewed) \(.rule_kind) \(.what)"')"
bash "$RS" "${W[@]}" --review s3 retire --by "the owner" >/dev/null 2>"$T/err"
eq "a retire ends the row" "0 none" "$? $(live | jq -r '[.standing[] | select(.standing == "s3")] | if length == 0 then "none" else "kept" end')"
eq "  ... told as an end" "end" "$(entries | jq -r '.[-1].kind')"
eq "the reviewed rows are not listed again" "s4 s5 s6 s7 s8 s9" "$(awaiting)"
bash "$RS" "${W[@]}" --standing answer --what "ship it" --owner "the owner" >/dev/null 2>"$T/err"
refused "a row that isn't an inferred rule row is refused" "isn't an inferred rule row" --review s10 confirm --by "the owner"
refused "and an id with no row" "no Standing row s99" --review s99 confirm --by "the owner"

echo "== the caps count rows after the citation merge =="
# 70 sentences, 10 of them citations on their own: 60 rows after the merge,
# exactly the inferred cap, taken whole.
mk_brief() { # mk_brief <file> <rules> <citations>
    local i
    { printf '## Decisions already made\n\n'
      i=1; while [ "$i" -le "$2" ]; do
          if [ "$i" -le "$3" ]; then printf -- '- Keep lane %s apart. (notes, 2026-12-%02d)\n' "$i" "$((i % 28 + 1))"
          else printf -- '- Keep lane %s apart.\n' "$i"; fi
          i=$((i + 1))
      done; } > "$1"
}
seed "$EMPTY"
mk_brief "$T/b/cited.md" 60 10
[ "$(jq -R -s -L "$HERE" 'include "state-schema"; file_sentences | length' "$T/b/cited.md")" -gt 60 ] \
    && ok "the cited brief has more sentences than the cap without the merge" || bad "the cited brief has more sentences than the cap without the merge"
DG=$(brief cited "$T/b/cited.md")
bash "$RS" "${W[@]}" --intake cited --by coord >/dev/null 2>"$T/err"
eq "a brief over the cap only by its citations is taken whole" "0 60 cited $DG" \
    "$? $(live | jq -r '[.standing[] | select(.kind == "rule")] | length') $(live | jq -r '.run[] | select(.key == "briefs") | .value')"
seed "$EMPTY"
mk_brief "$T/b/over.md" 61 10
DG=$(brief over "$T/b/over.md")
bash "$RS" "${W[@]}" --intake over --by coord >/dev/null 2>"$T/err"
eq "one over the cap after the merge is stopped, exit 1" "1 60" "$? $(live | jq -r '[.standing[] | select(.kind == "rule")] | length')"
grep -q "took 60 of the brief's lines; 1 of its lines can't be taken under the caps" "$T/err" \
    && ok "  ... with the intake's message" || bad "  ... with the intake's message" "$(cat "$T/err")"

echo "== a line restated after the parent lifted it =="
seed "$EMPTY"
DG=$(brief worker "$T/b/worker.md")
bash "$RS" "${W[@]}" --intake worker --by coord >/dev/null 2>"$T/err" || bad "the brief is taken in" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --narrowing worker --on merge --what "Keep merges for the dispatcher." --by coord >/dev/null 2>"$T/err"
NID=$(live | jq -r ".standing[-1].standing")
STATE=$(live | jq -c --arg on "lift $NID" '.standing + [{standing: "s90", kind: "parent-word", on: $on, until: "",
    what: "Merge again.", owner: "", relayed_by: "", set: "2026-10-01T09:30Z", source: "parent lead-coord"}]')
printf '%s' "$STATE" | koto context add "$SR" record/standing
eq "the row reads lifted" "lifted" "$(rules | jq -r --arg n "$NID" 'select(.standing == $n) | .status')"
SNAP=$(session_snapshot "$SR")
bash "$RS" "${W[@]}" --narrowing worker --on merge --what "Keep merges for the dispatcher." --by coord >/dev/null 2>"$T/err"
eq "the same brief read again leaves the lift standing" "0 same" "$? $( [ "$SNAP" = "$(session_snapshot "$SR")" ] && echo same || echo changed)"
printf "## Decisions already made\n\n- Keep merges for the dispatcher. (dispatch rules, 2026-12-01)\n" > "$T/b/later.md"
DG2=$(brief later "$T/b/later.md")
bash "$RS" "${W[@]}" --intake later --by coord >/dev/null 2>"$T/err" || bad "the later brief is taken in" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --narrowing later --on merge --what "Keep merges for the dispatcher." --by coord >/dev/null 2>"$T/err"
eq "a later brief stating the same line holds the step again, in a row of its own" "0 in-force pinned later $DG2" \
    "$? $(rules | jq -r "select(.kind == \"narrowing\") | select(.status == \"in-force\") | \"\\(.status) \\(.source)\"")"

echo "== no niwa =="
eq "nothing here called niwa" "" "$(cat "$T/niwa.calls" 2>/dev/null)"

done_tests state-narrowing_test
