#!/usr/bin/env bash
# panel-evidence_test.sh -- panel-evidence.sh judges a worker's review round
# (the JSON review-round.sh stores): ok with its seats, malformed naming the
# first rule the round breaks, and never a pull request body.
#
# Covers: a well-formed round (a failing seat still ok); each malformed reason
# in its order; the optional level (each code level and jury ok and echoed, no
# key without one, a non-string or unknown level malformed); the optional unit
# (echoed, its issue optional, no key without one, any other form malformed)
# and the jury table --jury reads; who sat on the seats (each malformed agent,
# elsewhere, seat_check and seat_model, a check passed through without its
# machine and session, and one in no known form dropped) and --seats' faults
# with and without a rule; stdin and a file argument; a body with a Review panel table
# read as a round (shape) and refused without --round (usage); an unreadable
# file and usage.
#
# Usage: bash skills/coordinate/scripts/panel-evidence_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/panel-evidence-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
PE="$HERE/panel-evidence.sh"
H=0123456789abcdef0123456789abcdef01234567
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
field() { printf '%s' "$1" | jq -r "$2"; }

# round <head> [seat:model:run:verdict...]: a review_round.json.
round() {
    local h=$1 s
    shift
    for s in "$@"; do printf '%s\n' "$s"; done | jq -Rsc --arg h "$h" '
        {reviewed_head: $h,
         seats: [split("\n")[] | select(. != "") | split(":") | {seat: .[0], model: .[1], run: .[2], verdict: .[3]}]}'
}
rparse() { printf '%s' "$1" | bash "$PE" --round -; }
# rreason <round>: its status, reason and row. A double-quoted object with a
# comma written inside its braces goes through a variable first: straight in
# "$(rreason "{...,...}")", bash 3.2 (macOS's /bin/bash) brace-expands it at
# each comma, and rreason only ever sees a piece, which is `shape` too.
rreason() { field "$(rparse "$1")" '"\(.status) \(.reason) \(.row)"'; }
S1=architect:sonnet:agent-a1:pass S2=maintainer:sonnet:agent-a2:pass S3=pragmatic:sonnet:agent-a3:pass

echo "== ok =="
OUT=$(rparse "$(round "$H" "$S1" "$S2" "$S3")")
eq "a round of three seats parses ok" ok "$(field "$OUT" .status)"
eq "  ... with its reviewed head" "$H" "$(field "$OUT" .reviewed_head)"
eq "  ... three seats, three passes" "3 3" "$(field "$OUT" '"\(.count) \(.passes)"')"
eq "  ... seats in order" "architect maintainer pragmatic" "$(field "$OUT" '[.seats[].seat] | join(" ")')"
eq "  ... each with its model, run and verdict" "sonnet agent-a2 pass" "$(field "$OUT" '.seats[1] | "\(.model) \(.run) \(.verdict)"')"
OUT=$(rparse "$(round "$H" "$S1" "$S2" "${S3/pass/fail}")")
eq "a failing seat is still a well-formed round" "ok 2" "$(field "$OUT" '"\(.status) \(.passes)"')"

echo "== malformed, by rule =="
eq "not JSON: shape" "malformed shape 0" "$(rreason "not json")"
eq "an array: shape" "malformed shape 0" "$(rreason '[]')"
eq "no reviewed_head: shape" "malformed shape 0" "$(rreason '{"seats":[]}')"
ROUND="{\"reviewed_head\":\"$H\",\"seats\":{}}"
eq "seats not an array: shape" "malformed shape 0" "$(rreason "$ROUND")"
ROUND="{\"reviewed_head\":\"$H\",\"seats\":[{\"seat\":\"a\",\"model\":\"m\",\"run\":\"agent-1\",\"verdict\":true}]}"
eq "a seat field not a string: shape" "malformed shape 0" "$(rreason "$ROUND")"
eq "no seats: no-rows" "malformed no-rows 0" "$(rreason "$(round "$H")")"
eq "a control character: control" "malformed control 1" "$(rreason "$(round "$H" "$(printf 'architect:sonnet:agent-a1:pass\001')")")"
eq "an empty model: cells" "malformed cells 2" "$(rreason "$(round "$H" "$S1" maintainer::agent-a2:pass)")"
eq "a Run too short: run" "malformed run 1" "$(rreason "$(round "$H" architect:sonnet:a1:pass)")"
eq "a Run with a space: run" "malformed run 1" "$(rreason "$(round "$H" 'architect:sonnet:the same agent:pass')")"
eq "a verdict outside pass and fail: verdict" "malformed verdict 1" "$(rreason "$(round "$H" architect:sonnet:agent-a1:approve)")"
eq "a short reviewed head: head" "malformed head 1" "$(rreason "$(round "${H%0*}" "$S1")")"
eq "an uppercase reviewed head: head" "malformed head 1" "$(rreason "$(round ABCDEF0123456789ABCDEF0123456789ABCDEF01 "$S1")")"
eq "seat rules run before round rules" "malformed verdict 2" "$(rreason "$(round "$H" "$S1" architect:sonnet:agent-a1:ok)")"
eq "one Seat twice, without case: seat-repeated" "malformed seat-repeated 0" "$(rreason "$(round "$H" "$S1" Architect:sonnet:agent-a2:pass "$S3")")"
eq "one Run twice: run-repeated (the niwa#346 case)" "malformed run-repeated 0" "$(rreason "$(round "$H" "$S1" maintainer:sonnet:agent-a1:pass "$S3")")"

echo "== level =="
# leveled <level-json> <round>: the round with a top-level level.
leveled() { printf '%s' "$2" | jq -c --argjson l "$1" '. + {level: $l}'; }
OUT=$(rparse "$(leveled '"jury:design"' "$(round "$H" architecture:opus:agent-a1:pass security:opus:agent-a2:pass)")")
eq "a two-seat jury:design round parses ok" "ok 2 jury:design" "$(field "$OUT" '"\(.status) \(.count) \(.level)"')"
OUT=$(rparse "$(round "$H" "$S1" "$S2" "$S3")")
eq "a round with no level prints no level key" false "$(field "$OUT" 'has("level")')"
for L in light standard full jury:brief jury:prd; do
    eq "level $L is ok" "ok $L" "$(field "$(rparse "$(leveled "\"$L\"" "$(round "$H" "$S1")")")" '"\(.status) \(.level)"')"
done
eq "a non-string level: level" "malformed level 0" "$(rreason "$(leveled 2 "$(round "$H" "$S1")")")"
eq "a null level, written out, reads as none" ok "$(field "$(rparse "$(leveled null "$(round "$H" "$S1")")")" .status)"
eq "a jury the table doesn't name (jury:plan): level" "malformed level 0" "$(rreason "$(leveled '"jury:plan"' "$(round "$H" "$S1" "$S2")")")"
eq "a level case-folded differently (Jury:Design): level" "malformed level 0" "$(rreason "$(leveled '"Jury:Design"' "$(round "$H" "$S1" "$S2")")")"
eq "seat rules run before the level" "malformed verdict 1" "$(rreason "$(leveled '"jury:plan"' "$(round "$H" architect:sonnet:agent-a1:ok)")")"

echo "== unit =="
# of_unit <unit-json> [round]: the round with a unit.
R3=$(round "$H" "$S1" "$S2" "$S3")
of_unit() { printf '%s' "${2:-$R3}" | jq -c --argjson u "$1" '. + {unit: $u}'; }
U='{"repo":"acme/wid.gets","branch":"fix/a b","issue":"acme/wid.gets#7"}'
eq "a unit is echoed" "$U" "$(field "$(rparse "$(of_unit "$U")")" '.unit | tojson')"
U='{"repo":"acme/widgets","branch":"feat/x"}'
eq "  ... with no issue, no issue key" "$U" "$(field "$(rparse "$(of_unit "$U")")" '.unit | tojson')"
eq "a round with no unit prints no unit key" false "$(field "$(rparse "$R3")" 'has("unit")')"
for U in null '"acme/widgets"' '[]' '{}' '{"repo":"acme/widgets"}' '{"branch":"feat/x"}' \
    '{"repo":"widgets","branch":"feat/x"}' '{"repo":"a/b/c","branch":"feat/x"}' '{"repo":7,"branch":"feat/x"}' \
    '{"repo":"acme/widgets","branch":""}' '{"repo":"acme/widgets","branch":"a\nb"}' '{"repo":"acme/widgets","branch":null}' \
    '{"repo":"acme/widgets","branch":"x","issue":null}' '{"repo":"acme/widgets","branch":"x","issue":"#7"}'; do
    eq "a unit written $U: unit" "malformed unit 0" "$(rreason "$(of_unit "$U")")"
done
eq "the level's rule runs before the unit's" "malformed level 0" "$(rreason "$(of_unit null "$(leveled 2 "$R3")")")"

echo "== who sat on the seats =="
# sat <jq>: a round recorded with checks, its three reviewers seen on Sonnet,
# with the patch applied.
sat() {
    printf '%s' "$R3" | jq -c '.seat_check = 1 | .seats |= [to_entries[] | .value + {agent: "agent0\(.key + 1)",
        check: {result: "seen", model: "claude-sonnet-5-6", session: "session-one", host: "machine-one", first: "t1", last: "t2",
                bytes: 9, sha256: ("a" * 64), names_head: true, checked_at: "t3"}}]' | jq -c "$1"
}
OUT=$(rparse "$(sat .)")
eq "a round recorded with checks is ok, marked so" "ok 1" "$(field "$OUT" '"\(.status) \(.seat_check)"')"
eq "  ... each seat with its agent and check" "agent02 seen claude-sonnet-5-6 true" "$(field "$OUT" '.seats[1] | "\(.agent) \(.check.result) \(.check.model) \(.check.names_head)"')"
eq "  ... and neither the machine nor the session" false "$(field "$OUT" '[.. | strings | select(. == "machine-one" or . == "session-one")] | length > 0')"
eq "a seat that ran elsewhere: said, without its free text" "ran elsewhere, by the worker's word 0" \
    "$(rparse "$(sat '.seats[1] |= (.elsewhere = "ran on machine-two" | .check = {result: "unchecked", why: "elsewhere: ran on machine-two"})')" | jq -r '"\(.seats[1].check.why) \([.. | strings | select(test("machine-two"))] | length)"')"
eq "a round without checks prints none of the new keys" "false false false" "$(field "$(rparse "$R3")" '"\(has("seat_check")) \(has("seat_model")) \(.seats[0] | has("agent") or has("check"))"')"
for P in '.agent = ""' '.agent = 7' '.agent = null' '.agent = "a b c d"' '.agent = "abc"' '.agent = "../agent01"' \
    '.agent = "agent01\n"' '.agent = "\nagent01"' '.agent = "agent01 "' '.agent = "agent01\r"'; do
    eq "a seat with $P: agent" "malformed agent 2" "$(rreason "$(sat ".seats[1] |= ($P)")")"
done
for P in '.elsewhere = ""' '.elsewhere = null' '.elsewhere = "a\nb"' '.elsewhere = ("a" * 301)'; do
    eq "a seat with $P: elsewhere" "malformed elsewhere 1" "$(rreason "$(sat ".seats[0] |= ($P)")")"
done
eq "two seats with one agent: agent-repeated" "malformed agent-repeated 0" "$(rreason "$(sat '.seats[2].agent = "agent01"')")"
for P in '.seat_check = 2' '.seat_check = null' '.seat_model = null' '.seat_model = {model: "opsu", from: "workspace"}' '.seat_model = {model: "opus", from: "brief"}'; do
    eq "a round with $P: seat-check" "malformed seat-check 0" "$(rreason "$(sat "$P")")"
done
for P in '.check.model = 7' '.check.bytes = 0' '.check.sha256 = "abc"' '.check.names_head = "yes"' '.check.result = "ok"' '.check = "seen"' 'del(.agent)'; do
    eq "a seen check with $P isn't printed" "ok false" "$(field "$(rparse "$(sat ".seats[0] |= ($P)")")" '"\(.status) \(.seats[0] | has("check"))"')"
done
eq "a check on a round without seat_check isn't printed" false "$(field "$(rparse "$(sat 'del(.seat_check)')")" '.seats[0] | has("check")')"

# faults <jq> <rule>: --seats on that round, as `<seat>=<reason>` words, then
# the unchecked seats.
faults() { rparse "$(sat "$1")" | bash "$PE" --seats - --rule "$2" | jq -r '"\([.faults[] | "\(.seat)=\(.reason)"] | join(" ")) / \([.unchecked[].seat] | join(" "))"'; }
why() { rparse "$(sat "$1")" | bash "$PE" --seats - --rule "$2" | jq -r '.faults[0].why'; }
SM=sonnet:workspace OM=opus:repository
GONE='{result: "unchecked", why: "this session has no agent logs on this machine"}'
LABEL='.seats[0] |= (del(.agent) | .check = {result: "unchecked", why: "no agent id given"})'
eq "no rule, every seat seen on the model it says: no fault" " / " "$(faults . none)"
eq "a rule every seat meets: no fault" " / " "$(faults . "$SM")"
eq "an agent with no evidence: unproven, rule or not" "architect=seat-unproven / architect|architect=seat-unproven / architect" \
    "$(faults 'del(.seats[0].check)' none)|$(faults 'del(.seats[0].check)' "$SM")"
eq "a seat seen on another model than it says: seat-model" "pragmatic=seat-model / " "$(faults '.seats[2].check.model = "claude-opus-5-6"' none)"
eq "  ... named with both models" "seat pragmatic ran on claude-opus-5-6, but the round says sonnet" "$(why '.seats[2].check.model = "claude-opus-5-6"' none)"
eq "a label only: no fault without a rule, unproven with one" " / architect|architect=seat-unproven / architect" "$(faults "$LABEL" none)|$(faults "$LABEL" "$SM")"
eq "an unchecked seat: no fault without a rule, unchecked with one" " / maintainer|maintainer=seat-unchecked / maintainer" \
    "$(faults ".seats[1].check = $GONE" none)|$(faults ".seats[1].check = $GONE" "$SM")"
eq "another model than the rule's: every seat named" "architect=seat-model maintainer=seat-model pragmatic=seat-model / " "$(faults . "$OM")"
eq "  ... with both models and the place of the rule" \
    "seat architect is written down as sonnet and ran on claude-sonnet-5-6, but reviews here have to run on opus (## Review Seat Model in the repository's CLAUDE.md)" "$(why . "$OM")"
eq "a round without checks: its written model is compared with a rule, nothing without one" \
    " / architect maintainer pragmatic| / architect maintainer pragmatic|architect=seat-model maintainer=seat-model pragmatic=seat-model / architect maintainer pragmatic" \
    "$(faults 'del(.seat_check)' none)|$(faults 'del(.seat_check)' "$SM")|$(faults 'del(.seat_check)' "$OM")"
for M in sonnet Sonnet claude-sonnet-5-6 "Sonnet 5.6" "Claude Sonnet 5.6" claude-sonnet-5 'claude-sonnet-5-6[1m]'; do
    eq "written as $M, seen on claude-sonnet-5-6: the same" " / " "$(faults ".seats[].model = \"$M\"" "$SM")"
done
eq "  ... and the refusal of another version says that the family name is enough" \
    "seat architect ran on claude-sonnet-5-6, but the round says Sonnet 4.5. The family name alone is enough: sonnet" \
    "$(why '.seats[0].model = "Sonnet 4.5"' none)"
for M in opus "Sonnet 4.5" claude-sonnet-5-5 sonn 'claude-opus-5-6[1m]' 'claude-sonnet-5-6[2m]'; do
    eq "written as $M, seen on claude-sonnet-5-6: another" "architect=seat-model / " "$(faults ".seats[0].model = \"$M\"" none)"
done
rparse "$R3" > "$T/parsed.json"
bash "$PE" --seats "$T/parsed.json" >/dev/null 2>&1; eq "--seats with no --rule: exit 64" 64 $?
bash "$PE" --seats "$T/parsed.json" --rule opus >/dev/null 2>&1; eq "--seats with a rule that names no place: exit 64" 64 $?
bash "$PE" --seats "$T/missing" --rule none >/dev/null 2>&1; eq "--seats on an unreadable file: exit 2" 2 $?
printf '%s' "$R3" | bash "$PE" --seats - --rule none >/dev/null 2>&1; eq "--seats on a round --round hasn't read: exit 2" 2 $?

echo "== the jury table =="
eq "--jury jury:design: two seats, design documents" '2 ^docs/designs/design-[^/]*\.md$' "$(bash "$PE" --jury jury:design | jq -r '"\(.size) \(.documents)"')"
eq "--jury jury:brief: one seat" 1 "$(bash "$PE" --jury jury:brief | jq -r .size)"
eq "--jury jury:prd: three seats" 3 "$(bash "$PE" --jury jury:prd | jq -r .size)"
OUT=$(bash "$PE" --jury light); eq "--jury on a code level: exit 1, nothing printed" "1 " "$? $OUT"
OUT=$(bash "$PE" --jury jury:plan); eq "--jury on an unknown jury: exit 1" "1 " "$? $OUT"
bash "$PE" --jury >/dev/null 2>&1; eq "--jury with no level: exit 64" 64 $?

echo "== a body is not a round =="
TABLE=$(printf 'Part one.\n\n---\n\n## Review panel\n\n| Seat | Model | Run | Verdict | Reviewed head |\n|---|---|---|---|---|\n| architect | sonnet | agent-a1 | pass | %s |\n| maintainer | sonnet | agent-a2 | pass | %s |\n| pragmatic | sonnet | agent-a3 | pass | %s |\n' "$H" "$H" "$H")
eq "a body with a well-formed Review panel table, given as a round: shape" "malformed shape 0" "$(rreason "$TABLE")"
printf '%s\n' "$TABLE" > "$T/body"
bash "$PE" "$T/body" >/dev/null 2>&1; eq "a body without --round: exit 64, nothing parsed" 64 $?
bash "$PE" - < "$T/body" >/dev/null 2>&1; eq "a body on stdin without --round: exit 64" 64 $?

echo "== input =="
round "$H" "$S1" > "$T/round.json"
eq "--round reads a file argument" ok "$(field "$(bash "$PE" --round "$T/round.json")" .status)"
bash "$PE" --round "$T/missing" >/dev/null 2>&1; eq "--round on an unreadable file: exit 2" 2 $?
bash "$PE" --round >/dev/null 2>&1; eq "--round with no file: exit 64" 64 $?
bash "$PE" --bogus "$T/round.json" >/dev/null 2>&1; eq "another flag: exit 64" 64 $?
bash "$PE" --round --round "$T/round.json" >/dev/null 2>&1; eq "--round twice: exit 64" 64 $?
bash "$PE" >/dev/null 2>&1; eq "no argument: exit 64" 64 $?

echo
echo "panel-evidence: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
