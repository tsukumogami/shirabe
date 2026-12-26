#!/usr/bin/env bash
# template-waits_engine_test.sh -- read a recorded wait back from koto.
#
# scripts/check-template-waits.sh holds the compiled templates to
# references/template-waits.tsv, which says what each waiting state declares.
# Nothing there shows that koto records the declaration on a live session.
# This suite does, for two states at the two ends of the rule:
#
#   - /scope's `chain_proposal` declares a lone `next-instruction` item. A
#     session ticked into it shows that wait through `koto wait show`.
#   - /coordinate's `origin_hold` declares a `need` on
#     `context:origin_question`, a key the run writes only once it has raised
#     its question. Ticked into the state with the key unset, the tick still
#     exits 0 and the session records no wait (koto warns on stderr and moves
#     on); set the key first and the `need` wait appears.
#
# Each case has a control the assertion rejects, run as a case of its own: a
# copy of scope.md with chain_proposal's marker removed records no wait, and
# origin_hold with origin_question set records the need.
#
# The /scope walk uses the shipped template and its own scripts: intake,
# branch_check and resume_route run on the first tick and stop at setup in a
# scratch repository on a named non-default branch, as scope-substrate_test.sh
# drives it, and the template's own evidence takes it on to chain_proposal.
#
# The /coordinate walk uses the shipped template unedited, with PLUGIN_ROOT
# pointing at a stand-in plugin tree. koto refuses a directed `--to` past a
# gate that isn't overridable, and the real scripts need a whole coordinator
# record, so each script the walk runs but resume-route.sh is a stub that
# prints a line (the actions capture their stdout) and exits with the code the
# template routes on: start > start_posture > record_find > reconcile_pass >
# reconcile > pick_facts > wait > resume_read > take_report > origin_hold.
# resume-route.sh is the shipped script: it needs no record, only the event
# wait's edge wrote to the session. A route that changes in the
# template stops the walk early, and the state assertion names where.
#
# A wait in effect is one whose `ended_at` is null. Leaving a state ends its
# wait without removing it, so after the walk through /coordinate's `wait`
# state `koto wait show` still returns that state's ended wait; the
# assertions read the wait in effect and its source state.
#
# Needs koto with `koto wait` (0.56.0 and later), git and jq; skips itself
# (exit 87, scripts/lib/suite-skip.sh) without them.
# Usage: bash scripts/template-waits_engine_test.sh
# Exit codes: 0 all pass; 1 a failure; 87 skipped.
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

for bin in koto git jq; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin is not on PATH; the engine cases did not run"
done
koto wait --help >/dev/null 2>&1 \
    || suite_skip "the koto on PATH ($(koto version 2>/dev/null | head -1)) has no \`koto wait\`; it predates 0.56.0, so no recorded wait can be read back"

REPO=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
SCOPE_TEMPLATE="$REPO/skills/scope/koto-templates/scope.md"
COORD_TEMPLATE="$REPO/skills/coordinate/koto-templates/coordinate.md"
for f in "$SCOPE_TEMPLATE" "$COORD_TEMPLATE"; do
    [ -f "$f" ] || { echo "FAIL: no template at $f"; exit 1; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/template-waits-engine.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */template-waits-engine.*) rm -rf "$T" ;; esac'
export GIT_CEILING_DIRECTORIES="$T"
git config --file "$HOME/.gitconfig" user.email t@example.invalid
git config --file "$HOME/.gitconfig" user.name t

# koto checks a --var value against an allowlist, and a checkout path can hold
# a character outside it (a `+`, say). A symlink under the scratch directory
# names the checkout with a path koto admits.
ln -s "$REPO" "$T/plugin" || exit 1

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

# tree <dir>: a git repository on a named non-default branch, which /scope's
# branch_check gates on.
tree() {
    mkdir -p "$1/docs" || return 1
    git -C "$1" init --quiet || return 1
    git -C "$1" commit --quiet --allow-empty -m fixture || return 1
    git -C "$1" checkout --quiet -b fixture
}

# state_of <session>: the session's current state, empty when unreadable.
state_of() { koto status "$1" 2>/dev/null | jq -r '.current_state // empty' 2>/dev/null; }

# wait_in_effect <session>: `<source state> <items as compact JSON>` for the
# wait in effect, or `none`. koto's `met` bookkeeping is dropped from each
# item, so the items compare as the template declares them.
wait_in_effect() {
    koto wait show "$1" 2>/dev/null | jq -r '
        if .wait == null or .wait.ended_at != null then "none"
        else "\(.wait.source.state) \(.wait.items | map(del(.met)) | tojson)" end' 2>/dev/null
}

# tick <session> [<evidence file>]: one `koto next`, its JSON in $T/out, its
# stderr in $T/err (koto warns there about an unresolved wait target), its
# exit status in TICK_RC. It ticks on while /coordinate's pick_facts runs in the
# background, since the walk asks where a tick leads.
TICK_RC=0
tick() {
    if [ $# -gt 1 ]; then
        (ktg_settle_background; koto next "$1" --no-cleanup --with-data "@$2") >"$T/out" 2>"$T/err"
    else
        (ktg_settle_background; koto next "$1" --no-cleanup) >"$T/out" 2>"$T/err"
    fi
    TICK_RC=$?
}

# evidence <json>: write the evidence file every submitting tick reads.
evidence() { printf '%s\n' "$1" >"$T/evidence.json"; }

# --- /scope: chain_proposal -------------------------------------------------

# scope_walk <dir> <template> <topic>: open the /scope session scope-<topic>
# in <dir> on <template> and walk it to chain_proposal with the template's own
# evidence. The session is named as /scope names it, since intake writes its
# verdict to scope-<topic>.
scope_walk() {
    local dir="$1" template="$2" s="scope-$3"
    tree "$dir" || { echo "could not make the tree at $dir"; return 1; }
    (
        cd "$dir" || exit 1
        koto init "$s" --template "$template" \
            --var TOPIC="$3" --var PLUGIN_ROOT="$T/plugin" \
            --var PLUGIN_ROOT_PLACEMENT=outside >/dev/null 2>"$T/err" \
            || { echo "koto init failed: $(cat "$T/err")"; exit 1; }
        tick "$s"
        [ "$(state_of "$s")" = setup ] \
            || { echo "the first tick stopped at [$(state_of "$s")], not setup: $(head -c 400 "$T/out")"; exit 1; }
        evidence '{"setup_result":"ready"}'
        tick "$s" "$T/evidence.json"
        evidence '{"discovery_result":"proposed"}'
        tick "$s" "$T/evidence.json"
        exit "$TICK_RC"
    )
}

echo "== /scope: chain_proposal records its next-instruction wait =="
out=$(scope_walk "$T/scope" "$SCOPE_TEMPLATE" waits)
rc=$?
[ -z "$out" ] || echo "     $out"
eq "scope: the tick into chain_proposal exits 0" 0 "$rc"
eq "scope: the session stands at chain_proposal" chain_proposal "$(cd "$T/scope" && state_of scope-waits)"
got=$(cd "$T/scope" && wait_in_effect scope-waits)
echo "     wait in effect: $got"
eq "scope: koto wait show reports one next-instruction item" 'chain_proposal [{"kind":"next-instruction"}]' "$got"

echo "== control: scope.md with chain_proposal's marker removed records no wait =="
# Cut the `wait:` key and its one item from chain_proposal's block only; the
# other states keep theirs.
awk '
    /^  [a-z_]+:$/ { in_cp = ($0 == "  chain_proposal:") }
    in_cp && /^    wait:$/ { skip = 1; next }
    skip && /^      - / { next }
    { skip = 0; print }
' "$SCOPE_TEMPLATE" >"$T/scope-unmarked.md"
if grep -q 'kind: next-instruction' "$T/scope-unmarked.md" \
    && [ "$(grep -c 'kind: next-instruction' "$T/scope-unmarked.md")" -eq "$(($(grep -c 'kind: next-instruction' "$SCOPE_TEMPLATE") - 1))" ]; then
    pass "control: the copy drops exactly one next-instruction item"
else
    fail "control: the copy drops exactly one next-instruction item" "the cut removed the wrong lines"
fi
out=$(scope_walk "$T/scope-ctl" "$T/scope-unmarked.md" unmarked)
rc=$?
[ -z "$out" ] || echo "     $out"
eq "control: the tick into chain_proposal exits 0" 0 "$rc"
eq "control: the session stands at chain_proposal" chain_proposal "$(cd "$T/scope-ctl" && state_of scope-unmarked)"
got=$(cd "$T/scope-ctl" && wait_in_effect scope-unmarked)
echo "     wait in effect: $got"
eq "control: koto wait show reports no wait" none "$got"

# --- /coordinate: origin_hold -----------------------------------------------

# The stand-in plugin tree. Every script the walk runs is a stub, apart from
# the shipped resume-route.sh, which routes on the event alone: an action
# prints a line for its capture, coord-verdict.sh exits with the code each
# state routes on, report-source.sh exits 5 (a message whose request isn't on
# this host goes to origin_hold), and origin-hold.sh's answer gate exits 1 (no
# answer yet), so the run stops at origin_hold.
CP="$T/coord-plugin"
CS="$CP/skills/coordinate/scripts"
mkdir -p "$CS" || exit 1
for f in start-check.sh posture-read.sh state-find.sh reconcile-pass.sh pick-facts.sh authority-refresh.sh; do
    printf '#!/bin/sh\necho stub\n' >"$CS/$f"
done
cp "$REPO/skills/coordinate/scripts/resume-route.sh" "$CS/resume-route.sh" || exit 1
for f in cut-capture.sh state-handover.sh reconcile-report-get.sh; do
    printf '#!/bin/sh\nexit 0\n' >"$CS/$f"
done
printf '#!/bin/sh\nexit 5\n' >"$CS/report-source.sh"
cat >"$CS/coord-verdict.sh" <<'EOF'
#!/bin/sh
st=""
while [ $# -gt 0 ]; do
    case "$1" in --state) st=$2; shift 2 ;; *) shift ;; esac
done
case "$st" in
    start) exit 21 ;;
    start_posture) exit 25 ;;
    record_find) exit 10 ;;
    reconcile_pass) exit 140 ;;
    pick_facts) exit 33 ;;
esac
exit 99
EOF
cat >"$CS/origin-hold.sh" <<'EOF'
#!/bin/sh
case "$1" in
    enter) exit 0 ;;
    answer) exit 1 ;;
esac
exit 2
EOF
chmod +x "$CS"/*.sh

# coord_walk <dir> <session> [<origin_question>]: open the /coordinate
# session <session> in <dir> and walk it to take_report's tick into
# origin_hold, setting origin_question first when given. Prints the last
# tick's exit status and stderr, and exits with that status.
coord_walk() {
    local dir="$1" s="$2" question="${3-}"
    tree "$dir" || { echo "could not make the tree at $dir"; return 1; }
    (
        cd "$dir" || exit 1
        koto init "$s" --template "$COORD_TEMPLATE" \
            --var PLUGIN_ROOT="$CP" --var HOST_REPO=acme/widgets \
            --var SCOPE=discipline --var DISCIPLINE=ci >/dev/null 2>"$T/err" \
            || { echo "koto init failed: $(cat "$T/err")"; exit 1; }
        tick "$s"
        [ "$(state_of "$s")" = reconcile ] \
            || { echo "the first tick stopped at [$(state_of "$s")], not reconcile: $(head -c 400 "$T/out")"; exit 1; }
        evidence '{"reconciled":"reported"}'
        tick "$s" "$T/evidence.json"
        [ "$(state_of "$s")" = wait ] \
            || { echo "reconcile went to [$(state_of "$s")], not wait: $(head -c 400 "$T/out")"; exit 1; }
        if [ -n "$question" ]; then
            printf '%s' "$question" | koto context add "$s" origin_question \
                || { echo "could not set origin_question"; exit 1; }
        fi
        evidence '{"event":"report","report":"the worker reports"}'
        tick "$s" "$T/evidence.json"
        echo "tick rc=$TICK_RC stderr=[$(tr '\n' ' ' <"$T/err")]"
        exit "$TICK_RC"
    )
}

echo "== /coordinate: origin_hold with origin_question unset ticks cleanly and records no wait =="
out=$(coord_walk "$T/coord" coord-waits)
rc=$?
[ -z "$out" ] || echo "     $out"
eq "coordinate: the tick into origin_hold exits 0" 0 "$rc"
eq "coordinate: the session stands at origin_hold" origin_hold "$(cd "$T/coord" && state_of coord-waits)"
got=$(cd "$T/coord" && wait_in_effect coord-waits)
echo "     wait in effect: $got"
eq "coordinate: koto wait show reports no wait in effect" none "$got"

echo "== control: origin_hold with origin_question set records the need =="
Q="coord-asked/000000000001"
out=$(coord_walk "$T/coord-ctl" coord-asked "$Q")
rc=$?
[ -z "$out" ] || echo "     $out"
eq "control: the tick into origin_hold exits 0" 0 "$rc"
eq "control: the session stands at origin_hold" origin_hold "$(cd "$T/coord-ctl" && state_of coord-asked)"
got=$(cd "$T/coord-ctl" && wait_in_effect coord-asked)
echo "     wait in effect: $got"
eq "control: koto wait show reports a need on origin_question's identity" "origin_hold [{\"kind\":\"need\",\"needs\":[\"$Q\"]}]" "$got"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
