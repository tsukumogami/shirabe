#!/usr/bin/env bash
# legacy-import-takeover_engine_test.sh -- a coordinator record still on
# GitHub in the old shape, imported by one start and taken over by the next,
# against real koto and the shipped coordinate.md (shirabe#2557).
#
# The record holds no role row, a coordinator row naming a session that no
# longer runs, and a Standing table in the old shape: a rule row naming who
# decided it in Owner, with no Source column, and a go-ahead. Proves:
#   1. a start with --role director imports it (record-imported=7, role=director),
#      its rule row brought into today's shape with the Source
#      `imported acme/widgets#7`, and the run holds coord/source.json reading
#      session though its first tick never came;
#   2. the next start, from the same Claude session and before any tick,
#      takes the imported run over (outcome=continued, predecessor= the
#      imported run) instead of opening an empty run, and cancels nothing;
#   3. the new run's first tick passes record_find (found) and reaches
#      reconcile, never record_conflict, and its reconcile report is sealed;
#   4. the new run holds the imported Standing rows, the mapped rule among
#      them, and its role row reads director, the role the starts named;
#   5. neither start rewrote the record issue's body.
#
# Every koto call runs under koto-test-guard.sh. Needs koto (with
# `koto init --supersede`), jq and git; skips itself (exit 87) without one, which
# run-tests.sh --engine turns into a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
. "$HERE/testdata/takeover-flags.sh"
case "$(koto session dir probe)" in "$T"/*|"$KOTO_TEST_GUARD_DIR"/*) ;; *) echo "FAIL: the koto store is outside the scratch directory"; exit 1 ;; esac
needs_takeover "the import and its takeover" || {
    echo; echo "legacy-import-takeover engine: $PASS passed, $FAIL failed (this koto has no init --supersede)"
    [ "$FAIL" -eq 0 ]; exit
}

# A synthetic Claude session id, built here so no id-shaped literal ships.
C_ID=$(printf '%s-0000-4000-8000-%012d' cccccccc 3)
export CLAUDE_CODE_SESSION_ID=$C_ID
export DC_CLAUDE_HOME="$T/claude"
# A fresh session with an address of its own, which the record's coordinator
# row (old_coordinator) doesn't name: the run it imports is another's to take over.
mkdir -p "$DC_CLAUDE_HOME/jobs/job-c"
jq -n --arg s "$C_ID" '{sessionId: $s, name: "coord-new", state: "working"}' > "$DC_CLAUDE_HOME/jobs/job-c/state.json"

FX="$HERE/../legacy-import/testdata/legacy-rule.md"
NAME=legacy-rules
seed_roadmap "$NAME"
db '.issues += [{repo: "acme/widgets", number: 7, title: "Coordinator record: ROADMAP-legacy-rules", body: $b, state: "open", author: "alice", editor: null}]' \
    --rawfile b "$FX"

opener() { # opener: coordinate-open.sh as the agent runs it, as a director; OUT its stdout, ORC its exit
    printf '["docs/roadmaps/ROADMAP-%s.md","--role","director"]' "$NAME" > "$T/args.json"
    OUT=$(cd "$T/work" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err"); ORC=$?
}
line() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }
get() { (cd "$T/work" && koto context get "$1" "$2" 2>/dev/null); }
cancels() { jq -s '[.[] | select(.type == "workflow_cancelled")] | length' "$(koto session dir "$1")/koto-$1.state.jsonl"; }
WANT_ST='[{"standing":"s1","kind":"rule","on":"","until":"","what":"Merge only on a green CI run.","owner":"","relayed_by":"","set":"2026-10-01T19:37Z","source":"imported acme/widgets#7"},{"standing":"s2","kind":"go-ahead","on":"Feature 1","until":"","what":"start Feature 1","owner":"the human","relayed_by":"","set":"2026-10-01T19:40Z"}]'

# ---- 1. the import --------------------------------------------------------------
opener
eq "1: the start exits 0" 0 "$ORC"
eq "1: it imports the record" 7 "$(line record-imported)"
eq "1: and names the role it was given" director "$(line role)"
S1=$(line session)
[ -n "$S1" ] && ok "1: it opens a run ($S1)" || bad "1: it opens a run" "$OUT $(cat "$T/open.err")"
eq "1: the rule row in today's shape, the go-ahead as written" "$WANT_ST" "$(get "$S1" record/standing | jq -c .)"
eq "1: coord/source.json reads session before any tick" session "$(get "$S1" coord/source.json | jq -r .source)"

# ---- 2. the next start, before any tick, takes it over ---------------------------
opener
eq "2: the next start exits 0" 0 "$ORC"
eq "2: outcome=continued" continued "$(line outcome)"
eq "2: predecessor= names the imported run" "$S1" "$(line predecessor)"
S2=$(line session)
case "$S2" in coordinate-roadmap-$NAME-2*Z) [ "$S2" != "$S1" ] && ok "2: session= names a new run" || bad "2: session= names a new run" "$S2" ;;
    *) bad "2: session= names a new run" "$OUT $(cat "$T/open.err")" ;; esac
eq "2: and names the role it was given" director "$(line role)"
eq "2: the imported run isn't cancelled: it is fenced" 0 "$(cancels "$S1")"

# ---- 3. its first tick finds the record and reconciles ----------------------------
S=$S2 WD=$T/work
eq "3: the new run's first tick reaches reconcile" reconcile "$(at)"
eq "3: its find reads found" found "$(get "$S2" coord/record_find.json | jq -r .verdict)"
eq "3: it never entered record_conflict" 0 "$(entered record_conflict)"
(cd "$T/work" && bash "$PS/reconcile-report-get.sh" --session "$S2" > "$T/report.json" 2> "$T/report.err") \
    && ok "3: its reconcile report is sealed" || bad "3: its reconcile report is sealed" "$(cat "$T/report.err")"

# ---- 4. what it carried ------------------------------------------------------------
eq "4: it holds the imported Standing rows, the mapped rule among them" "$WANT_ST" "$(get "$S2" record/standing | jq -c .)"
eq "4: its role row reads director" director "$(get "$S2" record/run | jq -r '[.[] | select(.key == "role")][0].value // "none"')"

# ---- 5. the record on GitHub --------------------------------------------------------
eq "5: neither start rewrote the record issue's body" "$(cat "$FX")" "$(jq -r '.issues[] | select(.number == 7) | .body' "$GH_DB")"
eq "5: and no start edited the issue" "" "$(grep -E 'issue edit|--method PATCH repos/acme/widgets/issues/7( |$)' "$GH_DB.calls")"

echo; echo "legacy-import-takeover engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
