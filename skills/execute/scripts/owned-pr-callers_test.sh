#!/usr/bin/env bash
# owned-pr-callers_test.sh — every owned-PR lookup goes through held-own.sh
# and names the fleet
# Part of the execute skill
#
# held/held-own.sh decides ownership from the fleet's record, which it finds
# through --session (the session's fleet_id) or --fleet. A caller that names
# neither has no record to read and silently falls back to the setting alone,
# and no behavioural test of the caller would notice. So this reads the call
# sites themselves, and checks each caller's own suite drives the lookup's
# can't-tell answer:
#
#   wrapper    no script, template or SKILL.md outside owned-pr.sh and its
#              tests runs owned-pr.sh; it is a one-release wrapper
#   scripts    every non-test script under skills/ that runs held-own.sh passes
#              --session (or --fleet) on that line, or hands its own caller's
#              held-own.sh arguments through ("$@"). The one exception is
#              coord_owned's hand-run branch, for a caller with no session.
#   templates  every held-own.sh invocation in a koto template or SKILL.md,
#              and every --owned fallback a template runs, names a session
#   sessionless scripts: every coordinated-next.sh and node-push.sh call in
#              execute-coordinated.md names --session; deliver-probe.sh hands
#              its session to publish-scoping-pr.sh --verify; scope.md's
#              verify gates pass --session
#   no marker  no template runs run-id.sh: nothing is stamped or carried into
#              a body before a rewrite
#   empty      every gate and script that hands held-own.sh's output to gh or
#              pr-checks.sh refuses an empty one first
#   push       ownership is checked before a branch is pushed
#   can't tell every script that runs held-own.sh has a suite that drives its
#              exit 5 (a PR the fleet can't tell is its own), and handles 5
#              itself or passes it through a helper that does
#
# Usage: owned-pr-callers_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
cd "$REPO_ROOT" || exit 1

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

HAND_RUN_LINE='"$BASH" "$COORD_SELF_DIR/held/held-own.sh" --repo "$1" --head "$2" --state "$3" </dev/null'

# invocations <file> -- each held-own.sh command (by path, or through a
# variable named OWN, OWNED, OWNED_PR or HELD_OWN), continuation lines joined, one per
# line; comments skipped.
invocations() {
    awk '
        cont { buf = buf " " $0; if ($0 !~ /\\[[:space:]]*$/) { print buf; cont = 0 }; next }
        /(held-own\.sh"?|\$OWN"?|\$OWNED"?|\$OWNED_PR"?|\$HELD_OWN"?)[[:space:]]+(--repo|"\$@"|\\[[:space:]]*$)/ && !/^[[:space:]]*#/ {
            if ($0 ~ /\\[[:space:]]*$/) { buf = $0; cont = 1 } else print
        }
    ' "$1"
}

# --- the wrapper -----------------------------------------------------------------

WRAPPER=$(git grep -n 'owned-pr\.sh' -- skills ':!skills/execute/scripts/owned-pr.sh' \
    ':!skills/execute/scripts/owned-pr_test.sh' ':!skills/execute/scripts/owned-pr-callers_test.sh' \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')
if [ -z "$WRAPPER" ]; then
    pass "nothing outside owned-pr.sh and its tests names owned-pr.sh, comments aside"
else
    fail "owned-pr.sh is still named: $(head -3 <<<"$WRAPPER")"
fi

# --- scripts ------------------------------------------------------------------

SCRIPTS=$(find skills -name '*.sh' ! -name '*_test.sh' ! -path '*/testdata/*' ! -path '*/evals/*' | sort)
N=0
CALLERS=""
for f in $SCRIPTS; do
    case "$f" in skills/execute/scripts/held/*|skills/execute/scripts/owned-pr.sh) continue ;; esac
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        N=$((N + 1))
        case " $CALLERS " in *" $f "*) ;; *) CALLERS="$CALLERS $f" ;; esac
        body=$(printf '%s' "$line" | sed -E 's/^[[:space:]]+//')
        case "$body" in
            *--session*|*--fleet*|*OWNED_RUN*) pass "$f: [${body:0:70}...] names the fleet" ;;
            *'"$@"'*) pass "$f: [${body:0:70}...] passes its caller's held-own.sh arguments through" ;;
            "$HAND_RUN_LINE")
                if [ "$f" = skills/execute/scripts/coord-common.sh ]; then
                    pass "$f: coord_owned's hand-run branch (no session to name)"
                else
                    fail "$f: a lookup that names no fleet: [$body]"
                fi
                ;;
            *) fail "$f: a lookup that names no fleet: [$body]" ;;
        esac
    done < <(invocations "$f")
done
[ "$N" -ge 10 ] && pass "found $N script call sites" || fail "found only $N script call sites; the extractor is broken"

if grep -qF -- '--session "$s"' skills/execute/scripts/coord-common.sh; then
    pass "coord_owned names coord_session's session when there is one"
else
    fail "coord_owned does not pass --session"
fi
if grep -qE '"\$BASH" "\$COORD_SELF_DIR/held/held-own.sh"' skills/execute/scripts/node-push.sh skills/execute/scripts/coord-merge.sh; then
    fail "node-push.sh or coord-merge.sh calls held-own.sh directly instead of coord_owned"
else
    pass "node-push.sh and coord-merge.sh look up through coord_owned"
fi

# --- templates and SKILL.md ------------------------------------------------------

M=0
for f in skills/*/koto-templates/*.md skills/*/SKILL.md; do
    while IFS= read -r inv; do
        [ -n "$inv" ] || continue
        case "$inv" in *'--repo'*) ;; *) continue ;; esac
        M=$((M + 1))
        case "$inv" in
            *--session*|*--fleet*) pass "$f: a held-own.sh call names the fleet" ;;
            *) fail "$f: a held-own.sh call that names no fleet: [${inv:0:160}]" ;;
        esac
    done < <(invocations "$f")
done
[ "$M" -ge 5 ] && pass "found $M template and SKILL.md call sites" || fail "found only $M template call sites; the extractor is broken"

E=skills/execute/koto-templates/execute.md
O=0
while IFS= read -r inv; do
    [ -n "$inv" ] || continue
    O=$((O + 1))
    case "$inv" in *--repo*) ;; *) continue ;; esac
    case "$inv" in
        *--session*) pass "execute.md: an --owned fallback names the session" ;;
        *) fail "execute.md: an --owned fallback that names no session: [${inv:0:200}]" ;;
    esac
done < <(grep -oE '(ci-gate|ci-cancel-after-merge|ci-none-declared|check-pr-output)\.sh\\?"? [^|]*--owned[^|]*' "$E")
[ "$O" -ge 2 ] && pass "found $O --owned fallbacks in execute.md" || fail "found only $O --owned fallbacks; the extractor is broken"

# --- sessionless scripts --------------------------------------------------------

CT=skills/execute/koto-templates/execute-coordinated.md
for s in coordinated-next.sh node-push.sh; do
    total=$(grep -c "scripts/$s " "$CT")
    with=$(grep "scripts/$s " "$CT" | grep -c -- '--session')
    # coordinated-next.sh's call continues onto the next lines.
    [ "$s" = coordinated-next.sh ] && with=$(awk '/scripts\/coordinated-next.sh /{f=1} f{b=b $0} f && !/\\$/{print b; f=0; b=""}' "$CT" | grep -c -- '--session')
    if [ "$total" -ge 1 ] && [ "$with" -eq "$total" ]; then
        pass "execute-coordinated.md: all $total $s calls name --session"
    else
        fail "execute-coordinated.md: $with of $total $s calls name --session"
    fi
done
grep -qF -- '--verify --session "$SESSION"' skills/deliver/scripts/deliver-probe.sh \
    && pass "deliver-probe.sh hands its session to publish-scoping-pr.sh --verify" \
    || fail "deliver-probe.sh's --verify call names no session"
VG=$(grep -c -- '--verify --expect-intent "{{RUN_INTENT}}"' skills/scope/koto-templates/scope.md)
VS=$(grep -- '--verify --expect-intent "{{RUN_INTENT}}"' skills/scope/koto-templates/scope.md | grep -c -- '--session "scope-{{TOPIC}}"')
[ "$VG" -ge 1 ] && [ "$VG" -eq "$VS" ] \
    && pass "scope.md: all $VG verify gates pass --session" \
    || fail "scope.md: $VS of $VG verify gates pass --session"

# --- no marker is stamped or carried ---------------------------------------------

RUNID=$(grep -ln 'run-id\.sh' skills/*/koto-templates/*.md 2>/dev/null)
if [ -z "$RUNID" ]; then
    pass "no koto template runs run-id.sh: nothing is stamped or carried into a body"
else
    fail "a template still runs run-id.sh: $RUNID"
fi

# --- an empty lookup never reaches gh -----------------------------------------

# gh falls back to the checked-out branch's PR when handed an empty selector,
# so every site that feeds held-own.sh's output to gh guards against empty.
# owned_ci_passing's lookup is in work-on's ci-gate.sh, which hands it to
# pr-checks.sh, so the same guard stands in front of it there.
grep -qF '[ -z "$PR" ] || every_check "$PR"' skills/work-on/scripts/ci-gate.sh \
    && pass "ci-gate.sh --owned reads no checks when the lookup is empty" \
    || fail "ci-gate.sh --owned has no empty-lookup guard"
for g in owned_merge_state_clean owned_pr_merged; do
    cmd=$(awk -v g="$g" '$0 ~ "^      " g ":" {f=1} f && /command:/ {print; exit}' "$E")
    case "$cmd" in
        *'| xargs -r -I{} gh pr '*) pass "$g fails before gh runs when the lookup is empty" ;;
        *) fail "$g has no empty-lookup guard: [${cmd:0:120}]" ;;
    esac
done
grep -qF '[ -n "$PR" ] && gh pr ready "$PR"' "$E" \
    && pass "plan_completion's gh pr ready is guarded against an empty lookup" \
    || fail "plan_completion's gh pr ready is not guarded"
grep -A3 -xF '[ -n "$PR_NUMBER" ] \' "$E" | grep -qF '&& gh pr edit "$PR_NUMBER"' \
    && pass "pr_finalization's edit is guarded against an empty lookup" \
    || fail "pr_finalization's edit has no empty-lookup guard"
BOE=skills/execute/scripts/build-output-end.sh
if grep -qF 'if [ -n "$pr" ] && "$BASH" "$PR_CHECKS" "$pr"' "$BOE" \
    && [ "$(grep -c '"\$PR_CHECKS"' "$BOE")" -eq 1 ]; then
    pass "build-output-end.sh's one pr-checks.sh call is guarded against an empty lookup"
else
    fail "build-output-end.sh reads checks without an empty-lookup guard"
fi

# --- ownership is checked before the shared branch is pushed ------------------

# Step 2 of orchestrator_setup: the first adopt-or-create-pr.sh call on
# impl/<slug> (without --create) comes before the push.
LOOK=$(awk '/\*\*2\. The shared branch/{f=1} f && /adopt-or-create-pr\.sh/{print NR; exit}' "$E")
PUSH=$(awk '/\*\*2\. The shared branch/{f=1} f && /push-and-record\.sh \{\{SESSION_NAME\}\}/{print NR; exit}' "$E")
if [ -n "$LOOK" ] && [ -n "$PUSH" ] && [ "$LOOK" -lt "$PUSH" ]; then
    pass "orchestrator_setup looks up impl/<slug>'s PR before pushing it"
else
    fail "orchestrator_setup: lookup at [$LOOK], push at [$PUSH]"
fi
START=$(awk '/\*\*2\. The shared branch/{f=1} f && /start-commit\.sh --plan-slug \{\{PLAN_SLUG\}\}/{print NR; exit}' "$E")
if [ -n "$LOOK" ] && [ -n "$START" ] && [ -n "$PUSH" ] && [ "$LOOK" -lt "$START" ] && [ "$START" -lt "$PUSH" ]; then
    pass "orchestrator_setup makes the start commit after the lookup and before the push"
else
    fail "orchestrator_setup: lookup at [$LOOK], start commit at [$START], push at [$PUSH]"
fi
NP=skills/execute/scripts/node-push.sh
OWN=$(grep -n '^    OWNED_NOW=$(coord_owned "$REPO" "$BRANCH" open)' "$NP" | head -1 | cut -d: -f1)
GP=$(grep -n '^[[:space:]]*if ! git -C "$GIT_WT" push' "$NP" | head -1 | cut -d: -f1)
if [ -n "$OWN" ] && [ -n "$GP" ] && [ "$OWN" -lt "$GP" ]; then
    pass "node-push.sh checks the node branch's PR before it pushes"
else
    fail "node-push.sh: ownership check at [$OWN], push at [$GP]"
fi

# --- can't tell: exit 5 is driven by every caller's suite ---------------------

# coord-common.sh is a library; its callers' suites drive it. Every other
# caller has a <name>_test.sh beside it, except the CI fallbacks, whose --owned
# path owned-ci-cancel_test.sh drives for ci-cancel-after-merge.sh.
suite_of() {
    case "$1" in
        skills/execute/scripts/coord-common.sh) echo skills/execute/scripts/coordinated-next_test.sh ;;
        skills/work-on/scripts/ci-cancel-after-merge.sh) echo skills/execute/scripts/owned-ci-cancel_test.sh ;;
        *) echo "${1%.sh}_test.sh" ;;
    esac
}
C=0
for f in $CALLERS; do
    C=$((C + 1))
    t=$(suite_of "$f")
    if [ ! -f "$t" ]; then
        fail "$f: no suite at $t"
        continue
    fi
    if grep -qE "SHIRABE_HELD_PR=on|HELD=on|FX_OWNED_CANT_TELL|class=cant-tell|owned\.rc|5:3" "$t"; then
        pass "$f: $t drives held-own.sh's can't-tell answer"
    else
        fail "$f: $t never drives held-own.sh's exit 5"
    fi
done
[ "$C" -ge 10 ] && pass "checked $C callers' suites" || fail "checked only $C callers' suites"
# The coordinated callers that relay the answer name it themselves.
for f in skills/execute/scripts/node-push.sh skills/execute/scripts/coord-merge.sh skills/execute/scripts/coord-common.sh \
    skills/scope/scripts/record-scope-exit.sh skills/work-on/scripts/ci-cancel-after-merge.sh skills/work-on/scripts/ci-none-declared.sh; do
    grep -qF "sed -n '/^next=/p'" "$f" && pass "$f relays held-own.sh's next= line" \
        || fail "$f does not relay held-own.sh's next= line"
done

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
