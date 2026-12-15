#!/usr/bin/env bash
# skill-leg-result.sh -- the script case for a skill that answers a
# coordinator's request leg from koto-templates/skill-session.md (shirabe#2680).
#
# Usage: scripts/cases/skill-leg-result.sh <explore|decision|release>
#
# Runs scripts/skill-result_test.sh, every rule of the leg_result_fields gate
# against a fake koto. Then, with koto on PATH, drives the skill's own leg
# through the shipped scripts/skill-session.sh in a store of its own: a request
# with the skill's leg, `open <skill> <topic> --koto-leg`, a close missing the
# field the skill's outcome needs (refused, leg still open), and the close that
# names it (the leg resolved with that field). Without koto it says so and
# runs only the first suite.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment.
#
# Exit codes: 0 pass, 1 a failure, 2 usage.

set -uo pipefail
case "${1:-}" in
    explore) OUTCOME=spike-report FIELD=artifact VALUE=docs/spikes/SPIKE-case.md ;;
    decision) OUTCOME=confirmed FIELD=artifact VALUE=decision-case:work/report.md ;;
    release) OUTCOME=published FIELD=version VALUE=v1.4.0 ;;
    *) echo "usage: skill-leg-result.sh <explore|decision|release>"; exit 2 ;;
esac
SKILL=$1
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
RC=0
bash "$ROOT/scripts/skill-result_test.sh" >/dev/null || { echo "FAIL: scripts/skill-result_test.sh"; RC=1; }

if ! command -v koto >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    echo "SKIP: koto or git not on PATH -- the engine case did not run"
    exit "$RC"
fi
T=$(mktemp -d "${TMPDIR:-/tmp}/skill-leg-result.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
export KOTO_SESSIONS_BASE="$T/store" HOME="$T/home" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$KOTO_SESSIONS_BASE" "$HOME" "$T/r"
git -C "$T/r" init -q -b main && git -C "$T/r" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m base
cd "$T/r" || exit 1

fail() { echo "FAIL: $SKILL: $1"; RC=1; }
REQ=$(koto request create --with-data "{\"legs\":[{\"name\":\"$SKILL\",\"role\":\"$SKILL\",\"template\":\"skill-session.md\",\"inputs\":{}}]}" \
    --requested-by case --coordinator-of-record case | jq -r '.request_id // empty')
[ -n "$REQ" ] || { fail "koto request create made no request"; exit 1; }
SS="$ROOT/scripts/skill-session.sh"
bash "$SS" open "$SKILL" case --koto-leg "$REQ:$SKILL" >"$T/out" 2>&1 || fail "open --koto-leg: $(cat "$T/out")"
leg() { koto request get "$REQ" | jq -c --arg l "$SKILL" "(.request // .) | .legs[\$l] | $1"; }

bash "$SS" close "$SKILL-case" done --outcome "$OUTCOME" --reason "the case ended" >"$T/out" 2>&1
[ "$(head -1 "$T/out")" = refused=leg_result_fields ] || fail "a close without $FIELD was not refused: $(cat "$T/out")"
[ "$(leg .result)" = null ] || fail "the refused close answered the leg: $(leg .result)"

bash "$SS" close "$SKILL-case" done --outcome "$OUTCOME" "--$FIELD" "$VALUE" --reason "the case ended" >"$T/out" 2>&1
[ "$(head -1 "$T/out")" = closed=done ] || fail "the close with $FIELD was refused: $(cat "$T/out")"
[ "$(leg '.result.payload.outcome')" = "\"$OUTCOME\"" ] || fail "the leg's outcome: $(leg .result)"
[ "$(leg ".result.payload.$FIELD")" = "\"$VALUE\"" ] || fail "the leg's $FIELD: $(leg .result)"
[ "$RC" = 0 ] && echo "ok: $SKILL answers its leg at the close"
exit "$RC"
