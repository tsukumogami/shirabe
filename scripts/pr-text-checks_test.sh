#!/usr/bin/env bash
# pr-text-checks_test.sh -- what an edit to a pull request starts, and what
# the checks it starts catch (shirabe#3243).
#
# Usage: bash scripts/pr-text-checks_test.sh
#
# It reads the committed workflows and runs the steps of two of their jobs in
# a scratch repository:
#
#   - an edit starts validate-pr-body.yml and ci-static-base-change.yml and no
#     other workflow, so not the full static checks; the second runs its job
#     only when the edit set a new base; no job an edit can skip reports its
#     real result under the name it reports as skipped, where the next edit
#     would replace it; and neither ci-static.yml nor its list names the
#     pull request's text;
#   - ci-static.yml still starts on opening, reopening, a push and a push to
#     main;
#   - the `public-text` job refuses a planted description and a planted line
#     in the diff, on an edit as on a push, and passes once the description is
#     corrected with no new commit;
#   - the `new-base-merge` job refuses a merge commit made with the old base.
#
# Each rule also runs over copies with a fault planted, which it must refuse.
#
# Requires git and mikefarah yq v4.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/scripts/lib/koto-test-guard.sh" || exit 1
WF="$ROOT/.github/workflows"
LIST="$ROOT/scripts/ci/static-checks.list"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/pr-text-checks-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

# expect_ok <label> <command...>; expect_refused <label> <text> <command...>
expect_ok() {
    local label=$1 out
    shift
    if out=$("$@" 2>&1); then pass "$label"; else fail "$label: $out"; fi
}
expect_refused() {
    local label=$1 want=$2 out
    shift 2
    if out=$("$@" 2>&1); then
        fail "$label: passed"
    elif ! grep -qF -- "$want" <<<"$out"; then
        fail "$label: failed without [$want]: $out"
    else
        pass "$label"
    fi
}

# --- what an edit starts --------------------------------------------------------

# edit_starts <workflows dir>: the rules in the header's first item.
edit_starts() {
    local dir=$1 f found="" cond
    for f in "$dir"/*.yml; do
        if [ "$(yq -r '[.on.pull_request.types, .on.pull_request_target.types] | flatten | map(select(. == "edited")) | length' "$f")" != 0 ]; then
            found="$found $(basename "$f")"
        fi
    done
    if [ "$found" != " ci-static-base-change.yml validate-pr-body.yml" ]; then
        echo "an edit starts:$found"
        return 1
    fi
    cond=$(yq -o=json -I=0 '.on' "$dir/ci-static-base-change.yml")
    if [ "$cond" != '{"pull_request":{"types":["edited"]}}' ]; then
        echo "ci-static-base-change.yml doesn't start on every new base: $cond"
        return 1
    fi
    if [ "$(yq -r '.jobs."static-checks" | has("if")' "$dir/ci-static.yml")" != false ]; then
        echo "static-checks has an if: skipped, it would replace the last full result"
        return 1
    fi
    while IFS= read -r cond; do
        if [ "$cond" != github.event.changes.base ]; then
            echo "a job of ci-static-base-change.yml runs on an edit to the text (if: $cond)"
            return 1
        fi
    done < <(yq -r '.jobs[] | .if // "none"' "$dir/ci-static-base-change.yml")
    # A job that only calls a workflow reports as `<job>` when skipped and as
    # `<job> / <called job>` when it runs. Any other job has one name for both.
    for f in ci-static-base-change.yml validate-pr-body.yml; do
        cond=$(yq -r '.jobs | to_entries | .[] | select((.value | has("if") or has("needs")) and (.value | has("uses") | not)) | .key' "$dir/$f")
        if [ -n "$cond" ]; then
            echo "$f: an edit that skips job $cond replaces its real result"
            return 1
        fi
    done
    if [ "$(yq -r '.jobs."base-change".uses' "$dir/ci-static-base-change.yml")" != ./.github/workflows/ci-static-new-base.yml ] \
        || [ "$(yq -r '.jobs."static-checks" | .uses + " " + .needs' "$dir/ci-static-new-base.yml")" != "./.github/workflows/ci-static.yml new-base-merge" ]; then
        echo "a new base doesn't start ci-static.yml after new-base-merge"
        return 1
    fi
    if [ "$(yq -r '[.jobs[] | select(has("if"))] | length' "$dir/ci-static-new-base.yml")" != 0 ]; then
        echo "a job of ci-static-new-base.yml has an if: a new base may start no check"
        return 1
    fi
}
expect_ok "an edit starts the checks of the text, and the static checks only for a new base" edit_starts "$WF"

# edit_mutant <label> <text> <file> <yq expression>
N=0
edit_mutant() {
    N=$((N + 1))
    mkdir "$T/wf$N" && cp "$WF"/*.yml "$T/wf$N/" && yq -i "$4" "$T/wf$N/$3" || { fail "$1: no copy"; return; }
    if cmp -s "$WF/$3" "$T/wf$N/$3"; then fail "$1: the copy is unchanged"; return; fi
    expect_refused "$1" "$2" edit_starts "$T/wf$N"
}
edit_mutant "edited back among ci-static.yml's types fails" "an edit starts: ci-static-base-change.yml ci-static.yml" \
    ci-static.yml '.on.pull_request.types += ["edited"]'
edit_mutant "an edit that no longer starts validate-pr-body.yml fails" "an edit starts: ci-static-base-change.yml" \
    validate-pr-body.yml '.on.pull_request.types -= ["edited"]'
edit_mutant "an if on static-checks fails" "static-checks has an if" \
    ci-static.yml '.jobs."static-checks".if = "github.event.action != '"'edited'"'"'
edit_mutant "a base-change job that runs on a text edit fails" "runs on an edit to the text" \
    ci-static-base-change.yml 'del(.jobs."base-change".if)'
edit_mutant "a base-change job that calls another workflow fails" "a new base doesn't start ci-static.yml" \
    ci-static-base-change.yml '.jobs."base-change".uses = "./.github/workflows/pr-body.yml"'
edit_mutant "a job with steps beside the call, whose red a text edit's skip would replace, fails" \
    "ci-static-base-change.yml: an edit that skips job guard replaces its real result" \
    ci-static-base-change.yml '.jobs.guard = {"if": "github.event.changes.base", "runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}'
edit_mutant "the same under an if in validate-pr-body.yml fails" \
    "validate-pr-body.yml: an edit that skips job public-text replaces its real result" \
    validate-pr-body.yml '.jobs."public-text".if = "github.event.action != '"'edited'"'"'
edit_mutant "a full run that doesn't wait for new-base-merge fails" "a new base doesn't start ci-static.yml after new-base-merge" \
    ci-static-new-base.yml 'del(.jobs."static-checks".needs)'
edit_mutant "an if in the called file fails" "a job of ci-static-new-base.yml has an if" \
    ci-static-new-base.yml '.jobs."static-checks".if = "always()"'

# full_events <ci-static.yml>: what still starts the static checks.
full_events() {
    local got
    got=$(yq -r '(.on.pull_request.types | sort | join(" ")) + " | " + (.on.push.branches | join(" "))' "$1")
    [ "$got" = "opened reopened synchronize | main" ] || { echo "the static checks start on: $got"; return 1; }
}
expect_ok "the static checks start on opening, reopening, a push and a push to main" full_events "$WF/ci-static.yml"
yq '.on.pull_request.types -= ["synchronize"]' "$WF/ci-static.yml" >"$T/static-no-push.yml"
expect_refused "static checks a push doesn't start fail" "the static checks start on: opened reopened | main" \
    full_events "$T/static-no-push.yml"
yq 'del(.on.push)' "$WF/ci-static.yml" >"$T/static-no-main.yml"
expect_refused "static checks a push to main doesn't start fail" "the static checks start on: opened reopened synchronize | " \
    full_events "$T/static-no-main.yml"

edit_mutant "a branches filter on ci-static-base-change.yml fails" "doesn't start on every new base" \
    ci-static-base-change.yml '.on.pull_request.branches = ["main"]'
edit_mutant "a pull_request_target workflow an edit starts fails" "an edit starts: ci-static-base-change.yml ci-static.yml" \
    ci-static.yml '.on.pull_request_target.types = ["edited"]'

# no_text <ci-static.yml> <list>: neither names the title or description.
no_text() {
    [ -f "$1" ] && [ -f "$2" ] || { echo "no such file: $1 or $2"; return 1; }
    ! grep -nE 'PR_BODY|PR_TITLE|pull_request\.(body|title)' "$1" "$2"
}
expect_ok "ci-static.yml and its list name no pull request text" no_text "$WF/ci-static.yml" "$LIST"
{ cat "$LIST"; printf '%s\n' "x | pr | * | - | printf '%s' \"\$PR_BODY\" | cat"; } >"$T/text.list"
expect_refused "an entry that reads the description fails" PR_BODY no_text "$WF/ci-static.yml" "$T/text.list"

expect_refused "a list that isn't there fails" "no such file" no_text "$WF/ci-static.yml" "$T/none.list"

# --- public-text ----------------------------------------------------------------

# The job on a push is the job on an edit: one list of types, no `if:`.
text_events() {
    local types
    types=$(yq -r '.on.pull_request.types | join(" ")' "$1")
    case " $types " in *" opened "*) ;; *) echo "not on opened: $types"; return 1 ;; esac
    case " $types " in *" reopened "*) ;; *) echo "not on reopened: $types"; return 1 ;; esac
    case " $types " in *" synchronize "*) ;; *) echo "not on a push: $types"; return 1 ;; esac
    case " $types " in *" edited "*) ;; *) echo "not on an edit: $types"; return 1 ;; esac
    [ "$(yq -r '.jobs."public-text" | has("if")' "$1")" = false ] || { echo "public-text has an if"; return 1; }
    [ "$(yq -r '.jobs."public-text".env | [.PR_BODY, .CI_BASE_SHA, .CI_HEAD_SHA] | join(" ")' "$1")" = \
        '${{ github.event.pull_request.body }} ${{ github.event.pull_request.base.sha }} ${{ github.event.pull_request.head.sha }}' ] \
        || { echo "public-text reads something other than the event's description, base and head"; return 1; }
}
expect_ok "public-text runs on opening, reopening, a push and an edit, over the event's text and commits" \
    text_events "$WF/validate-pr-body.yml"
yq '.on.pull_request.types -= ["synchronize"]' "$WF/validate-pr-body.yml" >"$T/no-push.yml"
expect_refused "a public-text job a push doesn't start fails" "not on a push" text_events "$T/no-push.yml"
yq '.jobs."public-text".env.PR_BODY = ""' "$WF/validate-pr-body.yml" >"$T/no-text.yml"
expect_refused "a public-text job that isn't handed the description fails" "reads something other" \
    text_events "$T/no-text.yml"

# A scratch repository with the scan, a base, and a head per case.
R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
commit() { g add -A && g commit -qm "$1" && g rev-parse HEAD; }
mkdir -p "$R/scripts/ablation" "$R/docs" "$R/src"
cp "$ROOT/scripts/ablation/check-public-content.sh" "$ROOT/scripts/ablation/check-public-content.allow" "$R/scripts/ablation/"
git init -q -b main "$R" || exit 1
printf 'one\n' >"$R/docs/a.md"
BASE=$(commit base)
printf 'two\n' >>"$R/docs/a.md"
CLEAN=$(commit clean)
# The planted text is split with "" so this file never matches the scan.
BAD="left in wi""p/plan_foo_state.md"
printf '%s\n' "$BAD" >>"$R/docs/a.md"
BADFILE=$(commit bad-file)
g checkout -q "$CLEAN"
printf '%s\n' "$BAD" >"$R/src/b.txt"
ELSEWHERE=$(commit bad-file-elsewhere)

# job_steps <workflow> <job> <repository>: runs each `run:` step of the job as
# Actions does (`bash -e`), the later ones too when one failed and they are
# marked to run then. Prints each failed step's name; 1 when there is one. A
# step under any other `if:` fails: it may not run on every event.
job_steps() {
    local wf=$1 job=$2 dir=$3 i n name cond failed=0
    n=$(J=$job yq -r '.jobs[env(J)].steps | length' "$wf")
    i=0
    while [ "$i" -lt "$n" ]; do
        if [ "$(J=$job I=$i yq -r '.jobs[env(J)].steps[env(I)] | has("run")' "$wf")" = true ]; then
            name=$(J=$job I=$i yq -r '.jobs[env(J)].steps[env(I)].name' "$wf")
            cond=$(J=$job I=$i yq -r '.jobs[env(J)].steps[env(I)].if // ""' "$wf")
            case $cond in
                '' | '${{ !cancelled() }}') ;;
                *) echo "step under an if: $name"; failed=1 ;;
            esac
            if [ "$failed" = 0 ] || [ "$cond" = '${{ !cancelled() }}' ]; then
                J=$job I=$i yq -r '.jobs[env(J)].steps[env(I)].run' "$wf" >"$T/step.sh"
                (cd "$dir" && bash -e "$T/step.sh") || { echo "failed step: $name"; failed=1; }
            fi
        fi
        i=$((i + 1))
    done
    return "$failed"
}
# text_job <workflow> <description> <head>
text_job() {
    g checkout -q "$3" || return 2
    PR_BODY=$2 CI_BASE_SHA=$BASE CI_HEAD_SHA=$3 job_steps "$1" public-text "$R"
}
V="$WF/validate-pr-body.yml"
DESC="failed step: Scan the description"
DIFF="failed step: Scan the lines the pull request adds"
expect_ok "a clean description over a clean diff passes" text_job "$V" "A clean text." "$CLEAN"
expect_ok "an empty description passes" text_job "$V" "" "$CLEAN"
expect_refused "a planted description is refused" "$DESC" text_job "$V" "A text
$BAD" "$CLEAN"
expect_ok "the corrected description passes at the same head" text_job "$V" "A text, corrected" "$CLEAN"
expect_refused "a planted line in a shipped file is refused, with a clean description" "$DIFF" \
    text_job "$V" "A clean text." "$BADFILE"
OUT=$(text_job "$V" "$BAD" "$BADFILE" 2>&1)
if grep -qF "$DESC" <<<"$OUT" && grep -qF "$DIFF" <<<"$OUT"; then
    pass "a run with both faults names both"
else
    fail "both faults: $OUT"
fi
expect_ok "a planted line outside the shipped paths passes, as in the shipped-paths entry" \
    text_job "$V" "A clean text." "$ELSEWHERE"

yq '(.jobs."public-text".steps[] | select(.name == "Scan the description")).if = "github.event.action != '"'edited'"'"' "$V" >"$T/step-if.yml"
expect_refused "a scan of the description an edit skips fails" "step under an if: Scan the description" \
    text_job "$T/step-if.yml" "A clean text." "$CLEAN"

# The two scans of the diff are one command.
PATHS_JOB=$(yq -r '.jobs."public-text".steps[] | select(.run // "" | test("--diff")) | .run' "$V" | sed 's/.* -- //')
PATHS_LIST=$(sed -n 's/^shipped-paths | .* -- //p' "$LIST")
if [ -n "$PATHS_JOB" ] && [ "$PATHS_JOB" = "$PATHS_LIST" ]; then
    pass "public-text and the shipped-paths entry scan the same paths"
else
    fail "public-text scans [$PATHS_JOB], shipped-paths [$PATHS_LIST]"
fi

# wiring <workflow> <job>: all of the job but its commands, runner and time
# limit. job_steps hands the commands their variables itself, so what the
# workflow gives them, and what it does with a failure, is held here.
wiring() {
    J=$2 yq -o=json -I=0 '.jobs[env(J)] | del(.steps[].run) | del(.steps[].uses) | del(."runs-on") | del(."timeout-minutes")' "$1"
}
# wired <workflow> <job> <expected>
wired() {
    local got
    got=$(wiring "$1" "$2")
    [ "$got" = "$3" ] || { echo "job $2 is wired as $got"; return 1; }
}
CHECKOUT='{"with":{"fetch-depth":0,"persist-credentials":false}}'
TEXT_WIRING='{"permissions":{"contents":"read"},"env":{"CI_BASE_SHA":"${{ github.event.pull_request.base.sha }}","CI_HEAD_SHA":"${{ github.event.pull_request.head.sha }}","PR_BODY":"${{ github.event.pull_request.body }}"},"steps":['"$CHECKOUT"',{"name":"Scan the description"},{"name":"Scan the lines the pull request adds","if":"${{ !cancelled() }}"}]}'
MERGE_WIRING='{"permissions":{"contents":"read"},"steps":['"$CHECKOUT"',{"name":"Check that the merge commit is on the new base","env":{"BASE_REF":"${{ github.event.pull_request.base.ref }}","BASE_SHA":"${{ github.event.pull_request.base.sha }}","HEAD_SHA":"${{ github.event.pull_request.head.sha }}"}}]}'
NB="$WF/ci-static-new-base.yml"
expect_ok "public-text is wired to the event's description, base and head" wired "$V" public-text "$TEXT_WIRING"
expect_ok "new-base-merge is wired to the event's base and head" wired "$NB" new-base-merge "$MERGE_WIRING"
yq '.jobs."public-text".steps[1].env.PR_BODY = "${{ github.event.pull_request.title }}"' "$V" >"$T/title.yml"
expect_refused "a scan handed the title in place of the description fails" "pull_request.title" \
    wired "$T/title.yml" public-text "$TEXT_WIRING"
yq '.jobs."public-text".steps[1]."continue-on-error" = true' "$V" >"$T/go-on.yml"
expect_refused "a scan whose failure doesn't count fails" '"continue-on-error":true' \
    wired "$T/go-on.yml" public-text "$TEXT_WIRING"
yq '.jobs."new-base-merge"."continue-on-error" = true' "$NB" >"$T/merge-go-on.yml"
expect_refused "a new-base-merge whose failure doesn't count fails" '"continue-on-error":true' \
    wired "$T/merge-go-on.yml" new-base-merge "$MERGE_WIRING"
yq '.jobs."new-base-merge".steps[1].env.BASE_REF = "${{ github.event.pull_request.head.ref }}"' "$NB" >"$T/head-ref.yml"
expect_refused "a new-base-merge handed the head's branch fails" "pull_request.head.ref" \
    wired "$T/head-ref.yml" new-base-merge "$MERGE_WIRING"

# --- new-base-merge ---------------------------------------------------------------

# main (M1, M2) and a branch the pull request can move to or from, which is
# ahead of M1 (B1, B2). The pull request's head is on B1.
M="$T/merge"
m() { git -C "$M" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
step() { printf '%s\n' "$1" >"$M/$1" && m add -A && m commit -qm "$1" && m rev-parse HEAD; }
git init -q -b main "$M" || exit 1
M1=$(step m1)
m checkout -q -b other
B1=$(step b1)
m checkout -q -b change
HEAD_SHA=$(step change)
m checkout -q other
B2=$(step b2)
m checkout -q main
M2=$(step m2)
m update-ref refs/remotes/origin/main "$M2"
m update-ref refs/remotes/origin/other "$B2"
# merged <first parent>: checks out a merge of the head into it.
merged() { m checkout -q --detach "$1" && m merge -q --no-ff -m merge "$HEAD_SHA"; }
# base_job <first parent> <new base> <its commit at the event>
base_job() {
    merged "$1" || return 2
    BASE_REF=$2 BASE_SHA=$3 HEAD_SHA=$HEAD_SHA job_steps "$WF/ci-static-new-base.yml" new-base-merge "$M"
}
NOT_NEW="The merge commit is not on the new base"
expect_ok "a merge on the new base's tip passes" base_job "$M2" main "$M2"
expect_ok "a merge on a newer commit of the new base than the event's passes" base_job "$M2" main "$M1"
expect_refused "a merge on the old base fails" "$NOT_NEW" base_job "$B2" main "$M2"
expect_refused "a merge on an old base that is ahead of the new one fails" "$NOT_NEW" base_job "$B2" main "$M1"
expect_refused "a merge on an old base that is behind the new one fails" "$NOT_NEW" base_job "$M1" other "$B1"
merged "$M2"
OUT=$(BASE_REF=main BASE_SHA=$M2 HEAD_SHA=$B2 job_steps "$WF/ci-static-new-base.yml" new-base-merge "$M" 2>&1)
if [ $? -eq 1 ] && grep -qF "$NOT_NEW" <<<"$OUT"; then
    pass "a merge of another head fails"
else
    fail "a merge of another head: $OUT"
fi

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
