#!/usr/bin/env bash
# pr-text-checks_test.sh -- what an edit to a pull request starts, and what
# the checks it starts catch (shirabe#3243).
#
# Usage: bash scripts/pr-text-checks_test.sh
#
# It reads the committed workflows and runs, in scratch repositories, the steps
# of `public-text` and the merge step of `static-checks`:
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
#   - it does the same after the merge, when only refs/pull/<number>/head
#     holds the head (shirabe#3399). It fails when that ref can't be fetched,
#     and when the head the event names is still missing after the fetch,
#     because another one replaced it. A replaced head the checkout still has
#     is scanned;
#   - after a base change ci-static.yml's job builds the merge with the new
#     base before anything reads the tree or its parents, or fails; on any
#     other event it leaves the checkout as it is.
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
        echo "only ci-static-base-change.yml and validate-pr-body.yml may list edited; a new check of the text goes into validate-pr-body.yml"
        return 1
    fi
    cond=$(yq -r '.jobs | keys | sort | join(" ")' "$dir/validate-pr-body.yml")
    if [ "$cond" != "pr-body public-text" ]; then
        echo "validate-pr-body.yml runs these jobs on every edit: $cond"
        echo "a new one has to read the text; then add it here"
        return 1
    fi
    cond=$(yq -r '[.jobs[] | select(has("uses")) | .uses] | join(" ")' "$dir/validate-pr-body.yml")
    if [ "$cond" != ./.github/workflows/pr-body.yml ]; then
        echo "validate-pr-body.yml calls more than pr-body.yml on every edit: $cond"
        return 1
    fi
    cond=$(yq -o=json -I=0 '.on' "$dir/ci-static-base-change.yml")
    if [ "$cond" != '{"pull_request":{"types":["edited"]}}' ]; then
        echo "ci-static-base-change.yml doesn't start on every new base, and on nothing else: $cond"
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
    if [ "$(yq -r '.jobs."base-change".uses' "$dir/ci-static-base-change.yml")" != ./.github/workflows/ci-static.yml ]; then
        echo "a new base doesn't start ci-static.yml"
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
edit_mutant "a job of validate-pr-body.yml that calls the static checks fails" "calls more than pr-body.yml" \
    validate-pr-body.yml '.jobs."pr-body".uses = "./.github/workflows/ci-static.yml"'
edit_mutant "a job added to validate-pr-body.yml, which may run the whole list on every edit, fails" \
    "runs these jobs on every edit: more pr-body public-text" \
    validate-pr-body.yml '.jobs.more = {"runs-on": "ubuntu-latest", "steps": [{"run": "bash scripts/run-suites.sh --list scripts/ci/static-checks.list"}]}'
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
    [ "$(yq -r '.on.pull_request | keys | join(" ")' "$1")" = types ] || { echo "a filter beside types: some pull requests start no scan"; return 1; }
    [ "$(yq -r '.jobs."public-text" | has("if")' "$1")" = false ] || { echo "public-text has an if"; return 1; }
    [ "$(yq -r '.jobs."public-text".env | [.PR_BODY, .CI_BASE_SHA, .CI_HEAD_SHA] | join(" ")' "$1")" = \
        '${{ github.event.pull_request.body }} ${{ github.event.pull_request.base.sha }} ${{ github.event.pull_request.head.sha }}' ] \
        || { echo "public-text reads something other than the event's description, base and head"; return 1; }
}
expect_ok "public-text runs on opening, reopening, a push and an edit, over the event's text and commits" \
    text_events "$WF/validate-pr-body.yml"
yq '.on.pull_request.types -= ["synchronize"]' "$WF/validate-pr-body.yml" >"$T/no-push.yml"
expect_refused "a public-text job a push doesn't start fails" "not on a push" text_events "$T/no-push.yml"
yq '.on.pull_request.paths = ["docs/**"]' "$WF/validate-pr-body.yml" >"$T/filter.yml"
expect_refused "a public-text job with a paths filter fails" "a filter beside types" text_events "$T/filter.yml"
yq '.on.pull_request.types -= ["edited"]' "$WF/validate-pr-body.yml" >"$T/no-edit.yml"
expect_refused "a public-text job an edit doesn't start fails" "not on an edit" text_events "$T/no-edit.yml"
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

# Its remote, as GitHub is after the merge: main holds a squash commit, no
# branch or tag holds a head, and refs/pull/$PR/head holds what a case puts
# there.
PR=7
O="$T/origin.git"
SQUASH=$(g commit-tree "$CLEAN^{tree}" -p "$BASE" -m squash) || exit 1
# So that a commit no branch holds can be fetched from here by its id.
g config uploadpack.allowAnySHA1InWant true
git init -q --bare -b main "$O" && git -C "$O" fetch -q "$R" "$SQUASH:refs/heads/main" || exit 1
g remote add origin "$O"
# pull_ref <head|none>
pull_ref() {
    if [ "$1" = none ]; then
        git -C "$O" update-ref -d "refs/pull/$PR/head"
    else
        git -C "$O" fetch -q "$R" "+$1:refs/pull/$PR/head"
    fi
}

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
# text_job <workflow> <description> <head> [<head in the pull request's ref>|none]:
# the job on an open pull request, whose checkout brings the event's head.
text_job() {
    pull_ref "${4:-$3}" && g checkout -q "$3" || return 2
    PR_NUMBER=$PR PR_BODY=$2 CI_BASE_SHA=$BASE CI_HEAD_SHA=$3 job_steps "$1" public-text "$R"
}
# merged_job <the same arguments>: the job after the merge, in a checkout of
# main that doesn't hold the head. The clone goes over file://, since one from a
# path copies every object, the head's too.
merged_job() {
    local dir="$T/merged"
    pull_ref "${4:-$3}" && rm -rf "$dir" && git clone -q "file://$O" "$dir" || return 2
    if git -C "$dir" cat-file -e "$3^{commit}" 2>/dev/null; then
        echo "the checkout holds the head before the job runs"
        return 2
    fi
    PR_NUMBER=$PR PR_BODY=$2 CI_BASE_SHA=$BASE CI_HEAD_SHA=$3 job_steps "$1" public-text "$dir"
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

# After the merge, and with a head that can't be had.
FETCH="failed step: Fetch the head of the pull request"
NO_FETCH="Could not fetch refs/pull/$PR/head"
# What the scan of the lines prints for the planted one. $DIFF alone would
# also match a scan that failed because the head is missing.
LINE="check-public-content: docs/a.md:3: "
expect_ok "after the merge a clean description over a clean diff passes" merged_job "$V" "A clean text." "$CLEAN"
expect_refused "after the merge a planted description is refused" "$DESC" merged_job "$V" "$BAD" "$CLEAN"
expect_refused "after the merge a planted line in a shipped file is refused" "$LINE" \
    merged_job "$V" "A clean text." "$BADFILE"
yq 'del(.jobs."public-text".steps[] | select(.name == "Fetch the head of the pull request"))' "$V" >"$T/no-fetch.yml"
expect_refused "without the fetch the clean case after the merge fails" "not a commit: $CLEAN" \
    merged_job "$T/no-fetch.yml" "A clean text." "$CLEAN"
expect_refused "after the merge a ref that can't be fetched fails" "$NO_FETCH" \
    merged_job "$V" "A clean text." "$CLEAN" none
expect_refused "on an open pull request it fails too, with the head there" "$NO_FETCH" \
    text_job "$V" "A clean text." "$CLEAN" none
OUT=$(merged_job "$V" "$BAD" "$CLEAN" none 2>&1)
if grep -qF "$DESC" <<<"$OUT" && grep -qF "$FETCH" <<<"$OUT"; then
    pass "a planted description and a failed fetch are both named"
else
    fail "a planted description and a failed fetch: $OUT"
fi
expect_refused "a head that was replaced and is gone fails and says so" \
    "The head $BADFILE was replaced" merged_job "$V" "A clean text." "$BADFILE" "$ELSEWHERE"

# The event's head is judged, not the one the ref holds: BADFILE is refused and
# ELSEWHERE and CLEAN pass.
expect_ok "a clean head passes when the ref holds a later, planted one" \
    merged_job "$V" "A clean text." "$CLEAN" "$BADFILE"
expect_ok "a replaced head the checkout still has passes when it is clean" \
    text_job "$V" "A clean text." "$ELSEWHERE" "$BADFILE"
expect_refused "and is refused when it is planted" "$LINE" \
    text_job "$V" "A clean text." "$BADFILE" "$ELSEWHERE"
sed 's/--head "$CI_HEAD_SHA"/--head FETCH_HEAD/' "$V" >"$T/fetched.yml"
expect_refused "a scan of the fetched head in place of the event's fails" "$LINE" \
    merged_job "$T/fetched.yml" "A clean text." "$CLEAN" "$BADFILE"

# The two scans of the diff read the same paths.
same_paths() {
    local job list
    job=$(yq -r '.jobs."public-text".steps[] | select(.run // "" | test("--diff")) | .run' "$1" | sed 's/.* -- //')
    list=$(sed -n 's/^shipped-paths | .* -- //p' "$2")
    [ -n "$job" ] && [ "$job" = "$list" ] || { echo "public-text scans [$job], shipped-paths [$list]"; return 1; }
}
expect_ok "public-text and the shipped-paths entry scan the same paths" same_paths "$V" "$LIST"
sed '/^shipped-paths /s/$/ more/' "$LIST" >"$T/paths.list"
expect_refused "a shipped-paths entry that scans another path fails" "more]" same_paths "$V" "$T/paths.list"

# wiring <workflow> <job>: all of the job, keys sorted, but its commands, the
# actions it uses, its runner and its time limit. job_steps hands the commands their variables itself, so what the
# workflow gives them, and what it does with a failure, is held here.
wiring() {
    J=$2 yq -o=json -I=0 '.jobs[env(J)] | del(.steps[].run) | del(.steps[].uses) | del(."runs-on") | del(."timeout-minutes") | sort_keys(..)' "$1"
}
# wired <workflow> <job> <expected>
wired() {
    local got want
    got=$(wiring "$1" "$2")
    want=$(yq -p=json -o=json -I=0 'sort_keys(..)' <<<"$3")
    [ "$got" = "$want" ] && return 0
    echo "job $2 is wired as"
    echo "  $got"
    echo "and this suite expects"
    echo "  $want"
    echo "If the change is meant, and a failed step still fails the job, update TEXT_WIRING here."
    return 1
}
CHECKOUT='{"with":{"fetch-depth":0,"persist-credentials":false}}'
TEXT_WIRING='{"permissions":{"contents":"read"},"env":{"CI_BASE_SHA":"${{ github.event.pull_request.base.sha }}","CI_HEAD_SHA":"${{ github.event.pull_request.head.sha }}","PR_BODY":"${{ github.event.pull_request.body }}","PR_NUMBER":"${{ github.event.pull_request.number }}"},"steps":['"$CHECKOUT"',{"name":"Scan the description"},{"name":"Fetch the head of the pull request","if":"${{ !cancelled() }}"},{"name":"Scan the lines the pull request adds","if":"${{ !cancelled() }}"}]}'
expect_ok "public-text is wired to the event's description, number, base and head" wired "$V" public-text "$TEXT_WIRING"
yq '.jobs."public-text".steps[1].env.PR_BODY = "${{ github.event.pull_request.title }}"' "$V" >"$T/title.yml"
expect_refused "a scan handed the title in place of the description fails" "pull_request.title" \
    wired "$T/title.yml" public-text "$TEXT_WIRING"
yq '.jobs."public-text".steps[1]."continue-on-error" = true' "$V" >"$T/go-on.yml"
expect_refused "a scan whose failure doesn't count fails" '"continue-on-error":true' \
    wired "$T/go-on.yml" public-text "$TEXT_WIRING"
# --- the merge with a new base ------------------------------------------------------

STATIC="$WF/ci-static.yml"
# merge_step <ci-static.yml>: the step that builds the merge is the first after
# the checkout, so nothing has read the old merge or its parents (the look for
# sign-offs takes the base from `HEAD^1`), it runs on every event, and its
# failure fails the job.
STEP_WIRING='{"env":{"BASE_CHANGED":"${{ github.event.changes.base && '"'true' || ''"' }}","BASE_REF":"${{ github.event.pull_request.base.ref }}","HEAD_SHA":"${{ github.event.pull_request.head.sha }}"},"name":"Build the merge with a new base","run":"bash scripts/ci/merge-new-base.sh"}'
merge_step() {
    local got
    if [ "$(yq -r '.jobs."static-checks".steps[0].uses // "" | sub("@.*", "")' "$1")" != actions/checkout ]; then
        echo "the job doesn't start with the checkout"
        return 1
    fi
    if [ "$(yq -r '.jobs."static-checks" | has("continue-on-error")' "$1")" != false ]; then
        echo "a failed step doesn't fail the job"
        return 1
    fi
    got=$(yq -o=json -I=0 '.jobs."static-checks".steps[1] | sort_keys(..)' "$1")
    [ "$got" = "$STEP_WIRING" ] && return 0
    echo "the step after the checkout is"
    echo "  $got"
    echo "and this suite expects"
    echo "  $STEP_WIRING"
    echo "if the step moved on purpose, update STEP_WIRING here and the step in list_setup of the job's units in .claude/shirabe-extensions/verification-map.json"
    return 1
}
expect_ok "ci-static.yml builds the merge with a new base right after the checkout" merge_step "$STATIC"
step_mutant() { # step_mutant <label> <text> <yq expression>
    yq "$3" "$STATIC" >"$T/step.yml"
    expect_refused "$1" "$2" merge_step "$T/step.yml"
}
step_mutant "a look for sign-offs before the merge fails" 'is
  {"env":{"SUITE_SIGNOFF_REPO"' '.jobs."static-checks".steps |= [.[0], .[2], .[1]] + .[3:]'
step_mutant "an if on the step fails" '"if":' '.jobs."static-checks".steps[1].if = "github.event.changes.base"'
step_mutant "a step whose failure doesn't count fails" '"continue-on-error":true' '.jobs."static-checks".steps[1]."continue-on-error" = true'
step_mutant "a job whose failure doesn't count fails" "doesn't fail the job" '.jobs."static-checks"."continue-on-error" = true'
step_mutant "a step handed the head's branch as the base fails" "pull_request.head.ref" \
    '.jobs."static-checks".steps[1].env.BASE_REF = "${{ github.event.pull_request.head.ref }}"'

# A clone as the checkout leaves it: main (M1, M2) and a branch the pull
# request moves from (B1, B2), each with its tip under origin/. The pull
# request's head is on B1; CLASH is a head that conflicts with M2.
M="$T/merge"
m() { git -C "$M" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
# put <file> <line>: commits the file and prints the commit.
put() { printf '%s\n' "$2" >"$M/$1" && m add -A && m commit -qm "$2" && m rev-parse HEAD; }
git init -q -b main "$M" || exit 1
mkdir -p "$M/scripts/ci"
cp "$ROOT/scripts/ci/merge-new-base.sh" "$M/scripts/ci/"
M1=$(put m m1)
m checkout -q -b other
B1=$(put b b1)
m checkout -q -b change
HEAD_SHA=$(put change change)
m checkout -q -b clash "$B1"
CLASH=$(put m clash)
m checkout -q other
B2=$(put b b2)
m checkout -q main
M2=$(put m m2)
m update-ref refs/remotes/origin/main "$M2"
m update-ref refs/remotes/origin/other "$B2"
# The base branches are known only as the checkout fetches them.
m checkout -q --detach
m branch -q -D main other

# build <first parent of the merge found> <BASE_CHANGED> <BASE_REF> <HEAD_SHA>:
# checks out GitHub's merge of the head and runs the step's own command.
build() {
    m checkout -q -f --detach "$1" && m merge -q --no-ff -m merge "$HEAD_SHA" || return 2
    FOUND=$(m rev-parse HEAD)
    yq -r '.jobs."static-checks".steps[1].run' "$STATIC" >"$T/build.sh"
    (cd "$M" && BASE_CHANGED=$2 BASE_REF=$3 HEAD_SHA=$4 bash -e "$T/build.sh")
}
parents() { m rev-parse HEAD^1 HEAD^2 | tr '\n' ' '; }
# built <base>: the checkout is the merge of the head into it, and the log
# names both commits and both trees.
built() {
    [ "$(parents)" = "$1 $HEAD_SHA " ] || { echo "HEAD's parents are $(parents)"; return 1; }
    grep -qF "merging the head $HEAD_SHA" <<<"$OUT" && grep -q "^into .* at  $1\$" <<<"$OUT" \
        && grep -qF "tree found: $(m rev-parse "$FOUND^{tree}")" <<<"$OUT" \
        && grep -qF "tree left:  $(m rev-parse 'HEAD^{tree}')" <<<"$OUT" || { echo "the log: $OUT"; return 1; }
}
# build_ok <label> <base expected> <build's arguments...>
build_ok() {
    local label=$1 want=$2
    shift 2
    if build "$@" >"$T/out" 2>&1; then
        OUT=$(cat "$T/out")
        expect_ok "$label" built "$want"
    else
        fail "$label: $(cat "$T/out")"
    fi
}
build_ok "an old merge is replaced by the merge with the new base" "$M2" "$B2" true main "$HEAD_SHA"
if [ -f "$M/b" ] && [ "$(cat "$M/m")" = m2 ] && [ -f "$M/change" ]; then
    pass "the files are the new merge's"
else
    fail "the files after the build: $(ls "$M") m=$(cat "$M/m")"
fi
: >"$T/env"
(cd "$M" && env -u GITHUB_OUTPUT -u SUITE_SIGNOFF_TOKEN GITHUB_ENV="$T/env" bash "$ROOT/scripts/signoff-decide.sh" scripts/ci/static-checks.list) >/dev/null 2>&1
if [ "$(cat "$T/env")" = "SUITE_SIGNOFF_BASE=$M2" ]; then
    pass "the look for sign-offs then judges them against the new base"
else
    fail "the look for sign-offs reads: $(cat "$T/env")"
fi
build_ok "a merge on an older commit of the new base is replaced by one on its tip" "$M2" "$M1" true main "$HEAD_SHA"
build_ok "a merge that is right already is built again as it was" "$M2" "$M2" true main "$HEAD_SHA"

if build "$B2" "" main "$HEAD_SHA" >"$T/out" 2>&1 && [ "$(m rev-parse HEAD)" = "$FOUND" ] \
    && [ "$(sed -n 's/^tree found: //p' "$T/out")" = "$(sed -n 's/^tree left:  \([0-9a-f]*\) .*/\1/p' "$T/out")" ] \
    && [ "$(sed -n 's/^tree found: //p' "$T/out")" = "$(m rev-parse 'HEAD^{tree}')" ]; then
    pass "with no new base the checkout stays, and the log names one tree twice"
else
    fail "no new base: $(cat "$T/out")"
fi
if build "$B2" "" "" "" >"$T/out" 2>&1 && [ "$(m rev-parse HEAD)" = "$FOUND" ]; then
    pass "a push, whose event names no base, changes nothing either"
else
    fail "a push: $(cat "$T/out")"
fi

NONE="No static check ran on the new base: "
expect_refused "a conflict fails and names the file" "${NONE}the pull request conflicts with main in: m. Merge main into" \
    build "$B2" true main "$CLASH"
if [ -z "$(m status --porcelain)" ] && [ "$(m rev-parse HEAD)" = "$M2" ]; then
    pass "after a conflict the job's last steps read the new base's files, without conflict markers"
else
    fail "after a conflict: HEAD $(m rev-parse HEAD), $(m status --porcelain)"
fi
expect_refused "a base branch that wasn't fetched fails" "${NONE}the branch gone was not fetched" build "$B2" true gone "$HEAD_SHA"
expect_refused "a head that wasn't fetched fails" "was not fetched. Push" \
    build "$B2" true main 1111111111111111111111111111111111111111
expect_refused "a base that already holds the head fails" "${NONE}main already holds" build "$B2" true main "$M1"
sed '/git checkout -q --detach/d' "$ROOT/scripts/ci/merge-new-base.sh" >"$T/left.sh"
left() {
    m checkout -q -f --detach "$B2" && m merge -q --no-ff -m merge "$HEAD_SHA" || return 2
    (cd "$M" && BASE_CHANGED=true BASE_REF=main HEAD_SHA=$HEAD_SHA bash "$T/left.sh")
}
expect_refused "a script that leaves the old merge in place fails" "$NONE" left

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
