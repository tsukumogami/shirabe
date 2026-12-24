#!/usr/bin/env bash
# Runs the steps of .github/workflows/release.yml against real git
# repositories to check releasing from a named commit (shirabe#2420).
#
# How it runs the job. Each step is pulled out of the workflow with yq, its
# ${{ }} expressions are rendered by plain text substitution (inputs.*,
# github.repository, github.token, secrets.token, `secrets.token ||
# github.token` spelled exactly so, steps.<id>.outputs.<key>),
# and the result runs with `bash -e` in a workspace clone, in order, stopping
# at the first failing step as Actions does. `if:` conditions of the form
# <expr> == <value> and <expr> != <value> are evaluated. The `uses: Checkout`
# step is replaced by a clone of the origin with the ref checked out, which is
# what actions/checkout leaves behind with fetch-depth 0.
#
# Only gh is stubbed (push permission true, no tags, no releases). git is real,
# against a bare origin per case, with the host's git config kept out.
#
# Cases:
#   1  tip release, commit input empty
#   2  commit input equal to the tip
#   3  named commit with two later commits on main
#   4  as 3, with a later commit editing the line next to the version
#   5  named commit on a side branch: refused, nothing changes
#   6  a release was cut on main after the named commit: refused
#   7  back-to-back releases from named commits behind the tip
#   8  dry-run on the moved path
#   9  main moves between the tag step and the push: the push fails
#   10 abbreviated sha: Validate inputs fails
#   11 tip release with the caller's token secret passed
#
# Cases 1 and 11 also check the token gh is given: github.token without the
# secret, the secret with it.
#
# Usage: bash scripts/release-named-commit_test.sh
#
# Exit codes: 0 all cases pass, 1 a case failed, 2 a tool is missing or the
# harness could not run.

# This file handles workflow expression syntax as literal text, so
# single-quoted $ is intended.
# shellcheck disable=SC2016

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WF="$REPO_ROOT/.github/workflows/release.yml"

for tool in yq jq git; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool not found; this test needs yq, jq and git" >&2; exit 2; }
done
[ -f "$WF" ] || { echo "workflow not found: $WF" >&2; exit 2; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/release-named-commit-XXXXXX")
case "$WORK" in
    /?*) ;;
    *) echo "mktemp gave no usable directory" >&2; exit 2 ;;
esac
# shellcheck disable=SC2329  # invoked by the EXIT trap below
cleanup() {
    if [ -n "$WORK" ] && [ -d "$WORK" ]; then
        rm -rf "$WORK"
    fi
}
trap cleanup EXIT

# Keep the host's git configuration (signing, hooks, templates) out.
mkdir -p "$WORK/home"
export HOME="$WORK/home"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_TERMINAL_PROMPT=0

PASS=0
FAIL=0

REPO="example-org/example-repo"
STUBS="$WORK/stubs"
EX="$WORK/ex"
NOTES="$WORK/release-notes.md"
mkdir -p "$STUBS" "$EX"

cat > "$STUBS/gh" <<'EOF'
#!/usr/bin/env bash
# Push permission true; no matching tags, no releases, no draft. Each call's
# token is recorded in $GH_TOKENS_SEEN.
printf '%s\n' "${GH_TOKEN:-}" >> "$GH_TOKENS_SEEN"
case "$1 $2" in
    "release list") echo '[]' ;;
    api\ *)
        case "$2" in
            */git/matching-refs/*) echo '[]' ;;
            */releases) echo '[]' ;;
            *) echo 'true' ;;
        esac ;;
    *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$STUBS/gh"

# ---------------------------------------------------------------------------
# Workflow extraction
# ---------------------------------------------------------------------------

# Reads a file into the variable named $1 without losing trailing newlines.
read_file() {
    IFS= read -r -d '' "$1" < "$2" || true
}

# Writes the job's steps as $EX/steps/<i>/{name,id,if,run,env-keys,env/<key>}.
extract() {
    local n i k
    n=$(yq -r '.jobs.release.steps | length' "$WF")
    echo "$n" > "$EX/step-count"
    i=0
    while [ "$i" -lt "$n" ]; do
        mkdir -p "$EX/steps/$i/env"
        yq -r ".jobs.release.steps[$i].name // \"step $i\"" "$WF" > "$EX/steps/$i/name"
        yq -r ".jobs.release.steps[$i].id // \"\"" "$WF" > "$EX/steps/$i/id"
        yq -r ".jobs.release.steps[$i].if // \"\"" "$WF" > "$EX/steps/$i/if"
        if [ "$(yq -r ".jobs.release.steps[$i] | has(\"run\")" "$WF")" = true ]; then
            yq -r ".jobs.release.steps[$i].run" "$WF" > "$EX/steps/$i/run"
        fi
        yq -r ".jobs.release.steps[$i].env // {} | keys | .[]" "$WF" > "$EX/steps/$i/env-keys"
        while IFS= read -r k; do
            [ -n "$k" ] || continue
            yq -r ".jobs.release.steps[$i].env.\"$k\"" "$WF" > "$EX/steps/$i/env/$k"
        done < "$EX/steps/$i/env-keys"
        i=$((i + 1))
    done
}

# ---------------------------------------------------------------------------
# Expression rendering
# ---------------------------------------------------------------------------

IN_VERSION=""
IN_TAG=""
IN_REF=""
IN_COMMIT=""
IN_DRY=""
IN_SUFFIX="-dev"
SECRET_TOKEN=""  # value of the caller's token secret; empty when none is passed
OUTS=""
RESULT=""
RENDERED=""
UNKNOWN=""

# eval_expr <inner>: sets RESULT; returns 1 and sets UNKNOWN for an expression
# the harness doesn't model.
eval_expr() {
    local e="$1" id key
    case "$e" in
        inputs.version) RESULT="$IN_VERSION" ;;
        inputs.tag) RESULT="$IN_TAG" ;;
        inputs.ref) RESULT="$IN_REF" ;;
        inputs.commit) RESULT="$IN_COMMIT" ;;
        inputs.dry-run) RESULT="$IN_DRY" ;;
        inputs.dev-suffix) RESULT="$IN_SUFFIX" ;;
        # An empty list: the required-checks gate warns and skips, so these
        # cases run the release steps around it as before.
        inputs.required-checks) RESULT="" ;;
        job.workflow_repository) RESULT="tsukumogami/shirabe" ;;
        job.workflow_sha) RESULT="0000000000000000000000000000000000000000" ;;
        github.repository) RESULT="$REPO" ;;
        github.token) RESULT="fake-github-token" ;;
        secrets.token) RESULT="$SECRET_TOKEN" ;;
        # An unset secret is the empty string, which || skips.
        'secrets.token || github.token') RESULT="${SECRET_TOKEN:-fake-github-token}" ;;
        steps.*.outputs.*)
            id="${e#steps.}"; id="${id%%.*}"
            key="${e##*.outputs.}"
            if [ -f "$OUTS/$id/$key" ]; then read_file RESULT "$OUTS/$id/$key"; else RESULT=""; fi ;;
        *) UNKNOWN="$e"; return 1 ;;
    esac
}

# render <text>: sets RENDERED to <text> with every expression substituted.
render() {
    local rest="$1" pre inner out=""
    while :; do
        case "$rest" in
            *'${{'*) ;;
            *) break ;;
        esac
        pre="${rest%%'${{'*}"
        rest="${rest#*'${{'}"
        case "$rest" in
            *'}}'*) ;;
            *) UNKNOWN="unterminated expression"; return 1 ;;
        esac
        inner="${rest%%'}}'*}"
        rest="${rest#*'}}'}"
        inner="$(printf '%s' "$inner" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
        eval_expr "$inner" || return 1
        out="$out$pre$RESULT"
    done
    RENDERED="$out$rest"
}

# eval_if <condition>: 0 run the step, 1 skip it, 2 cannot evaluate.
eval_if() {
    local c="$1" lhs op rhs
    [ -n "$c" ] || return 0
    c="${c#'${{'}"; c="${c%'}}'}"
    c="$(printf '%s' "$c" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$c" in
        *' == '*) op='=='; lhs="${c%% == *}"; rhs="${c#* == }" ;;
        *' != '*) op='!='; lhs="${c%% != *}"; rhs="${c#* != }" ;;
        *) UNKNOWN="if: $c"; return 2 ;;
    esac
    eval_expr "$lhs" || return 2
    rhs="${rhs#\'}"; rhs="${rhs%\'}"
    if [ "$op" = '==' ]; then
        [ "$RESULT" = "$rhs" ]
    else
        [ "$RESULT" != "$rhs" ]
    fi
}

# ---------------------------------------------------------------------------
# Running the job
# ---------------------------------------------------------------------------

CASE=""
ORIGIN=""
SEED=""
WS=""
LOGF=""
FAILS=""
SHA=""
COUNTER=0
NEXT_IDX=0
JOB_RC=0
FAILED_STEP=""
STEPS_RUN=0

# The checkout step: what actions/checkout leaves with fetch-depth 0.
do_checkout() {
    rm -rf "$WS"
    git clone -q "$ORIGIN" "$WS" || return 1
    git -C "$WS" checkout -q "$IN_REF" || return 1
}

# run_steps <stop-name>: runs steps from NEXT_IDX. Stops without running the
# step called <stop-name> when it is non-empty and reached. Sets JOB_RC to 1
# and FAILED_STEP when a step fails.
run_steps() {
    local stop="$1" n i name id cond rc k envargs out stepf
    read_file n "$EX/step-count"
    n="${n%$'\n'}"
    out="$CASE/step-output"
    stepf="$CASE/step.sh"
    while [ "$NEXT_IDX" -lt "$n" ]; do
        i=$NEXT_IDX
        read_file name "$EX/steps/$i/name"; name="${name%$'\n'}"
        read_file id "$EX/steps/$i/id"; id="${id%$'\n'}"
        read_file cond "$EX/steps/$i/if"; cond="${cond%$'\n'}"
        if [ -n "$stop" ] && [ "$name" = "$stop" ]; then
            return 0
        fi
        NEXT_IDX=$((i + 1))

        if [ "$name" = Checkout ]; then
            echo "=== $name (harness clone) ===" >> "$LOGF"
            if ! do_checkout >> "$LOGF" 2>&1; then
                JOB_RC=1; FAILED_STEP="$name"; return 0
            fi
            continue
        fi
        [ -f "$EX/steps/$i/run" ] || continue

        rc=0
        eval_if "$cond" || rc=$?
        if [ "$rc" = 2 ]; then echo "harness: cannot evaluate $UNKNOWN in step '$name'" >&2; exit 2; fi
        if [ "$rc" = 1 ]; then continue; fi

        envargs=()
        while IFS= read -r k; do
            [ -n "$k" ] || continue
            read_file RENDERED "$EX/steps/$i/env/$k"
            render "${RENDERED%$'\n'}" || { echo "harness: cannot render $UNKNOWN in env $k of '$name'" >&2; exit 2; }
            envargs+=("$k=$RENDERED")
        done < "$EX/steps/$i/env-keys"

        read_file RENDERED "$EX/steps/$i/run"
        render "$RENDERED" || { echo "harness: cannot render $UNKNOWN in step '$name'" >&2; exit 2; }
        # The tag step writes notes to a fixed /tmp path; keep it in the work dir.
        RENDERED="${RENDERED//\/tmp\/release-notes.md/$NOTES}"
        printf '%s' "$RENDERED" > "$stepf"

        rm -f "$NOTES"
        : > "$out"
        echo "=== $name ===" >> "$LOGF"
        rc=0
        # The caller's own tokens are dropped, so a step sees only its env's.
        (cd "$WS" && env -u GH_TOKEN -u GITHUB_TOKEN \
            PATH="$STUBS:$PATH" GITHUB_OUTPUT="$out" \
            GITHUB_REPOSITORY="$REPO" GH_TOKENS_SEEN="$CASE/gh-tokens" \
            ${envargs[@]+"${envargs[@]}"} \
            bash -e "$stepf") >> "$LOGF" 2>&1 || rc=$?
        STEPS_RUN=$((STEPS_RUN + 1))

        if [ -n "$id" ]; then
            mkdir -p "$OUTS/$id"
            while IFS= read -r k; do
                case "$k" in *=*) printf '%s' "${k#*=}" > "$OUTS/$id/${k%%=*}" ;; esac
            done < "$out"
        fi

        if [ "$rc" != 0 ]; then
            JOB_RC=1; FAILED_STEP="$name"
            return 0
        fi
    done
}

# start_job <version> <tag> <ref> <commit> <dry-run> [stop-name]
# Starts a fresh job (new workspace) and runs it, up to but not including the
# step called <stop-name> when given.
start_job() {
    IN_VERSION="$1"; IN_TAG="$2"; IN_REF="$3"; IN_COMMIT="$4"; IN_DRY="$5"
    rm -rf "$WS" "$OUTS"
    mkdir -p "$WS" "$OUTS"
    : > "$LOGF"
    NEXT_IDX=0
    JOB_RC=0
    FAILED_STEP=""
    STEPS_RUN=0
    run_steps "${6:-}"
}

# resume_job: runs the rest of the steps.
resume_job() {
    run_steps ""
}

# ---------------------------------------------------------------------------
# Repositories
# ---------------------------------------------------------------------------

sg() { git -C "$SEED" "$@"; }
og() { git -C "$ORIGIN" "$@"; }
wg() { git -C "$WS" "$@"; }

# Sets SHA to the new commit.
seed_commit() {
    COUNTER=$((COUNTER + 1))
    printf 'change %s\n' "$COUNTER" > "$SEED/change-$COUNTER.txt"
    sg add -A
    sg commit -q -m "$1"
    SHA=$(sg rev-parse HEAD)
}

# seed_describe <text>: commits a new description in meta.json. Sets SHA.
seed_describe() {
    jq --arg d "$1" '.description = $d' "$SEED/meta.json" > "$SEED/meta.json.tmp"
    mv "$SEED/meta.json.tmp" "$SEED/meta.json"
    sg add -A
    sg commit -q -m "docs: describe the tool differently"
    SHA=$(sg rev-parse HEAD)
}

seed_push() {
    sg push -q origin main
}

# seed_sync: makes the seed match origin's main after a workflow run.
seed_sync() {
    sg fetch -q origin
    sg reset -q --hard origin/main
}

# new_case <slug>: bare origin and seed clone. Seed history: a feature commit,
# v1.0.0 made the way the workflow makes it, 1.0.1-dev, and one more commit.
# Sets OLD to main's tip.
new_case() {
    CASE="$WORK/case-$1"
    ORIGIN="$CASE/origin.git"
    SEED="$CASE/seed"
    WS="$CASE/ws"
    OUTS="$CASE/outputs"
    LOGF="$CASE/job.log"
    FAILS=""
    mkdir -p "$CASE"
    git init -q --bare "$ORIGIN"
    git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
    git init -q "$SEED"
    sg symbolic-ref HEAD refs/heads/main
    sg config user.name "Test Author"
    sg config user.email "test@example.invalid"
    sg config commit.gpgsign false
    sg config tag.gpgsign false
    sg remote add origin "$ORIGIN"

    mkdir -p "$SEED/.release"
    cat > "$SEED/.release/set-version.sh" <<'EOF'
#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/.."
jq --arg v "$1" '.version = $v' meta.json > meta.json.tmp
mv meta.json.tmp meta.json
EOF
    chmod +x "$SEED/.release/set-version.sh"
    jq -n --arg d "first description" '{name: "demo", version: "0.0.1-dev", description: $d}' > "$SEED/meta.json"
    printf 'demo\n' > "$SEED/README.md"
    sg add -A
    sg commit -q -m "chore: initial commit"
    seed_commit "feat: first feature"

    "$SEED/.release/set-version.sh" 1.0.0
    sg add -A
    sg commit -q -m "chore(release): set version to v1.0.0"
    sg tag -a v1.0.0 -m "Release v1.0.0"
    "$SEED/.release/set-version.sh" 1.0.1-dev
    sg add -A
    sg commit -q -m "chore(release): advance to 1.0.1-dev"
    seed_commit "feat: after the release"
    OLD="$SHA"
    sg push -q origin main
    sg push -q origin v1.0.0
}

# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------

# expect <description> <expected> <actual>
expect() {
    if [ "$2" != "$3" ]; then
        FAILS="$FAILS
    $1: expected [$2], got [$3]"
    fi
}

# expect_ok <description> <command...>
expect_ok() {
    local d="$1"
    shift
    if ! "$@" >/dev/null 2>&1; then
        FAILS="$FAILS
    $d"
    fi
}

# expect_no <description> <command...>: the command must fail.
expect_no() {
    local d="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        FAILS="$FAILS
    $d"
    fi
}

# shellcheck disable=SC2329  # invoked through expect_ok
log_has() {
    grep -F -q -- "$1" "$LOGF"
}

meta_version() {
    og show "$1:meta.json" | jq -r .version
}

meta_without_version() {
    og show "$1:meta.json" | jq -c 'del(.version)'
}

# gh_tokens: the distinct tokens gh was called with in this case.
gh_tokens() {
    sort -u "$CASE/gh-tokens"
}

refs_now() {
    git ls-remote "$ORIGIN"
}

finish() {
    if [ -z "$FAILS" ]; then
        PASS=$((PASS + 1))
        echo "PASS  $1"
    else
        FAIL=$((FAIL + 1))
        echo "FAIL  $1"
        printf '%s\n' "$FAILS"
        echo "    --- tail of the job log ---"
        tail -n 25 "$LOGF" | sed 's/^/    /'
    fi
}

SUBJ_SET="chore(release): set version to v1.1.0"
SUBJ_DEV="chore(release): advance to 1.1.1-dev"
EXP_SUBJECTS="$SUBJ_SET"$'\n'"$SUBJ_DEV"

# The main branch gained exactly the two release commits on top of $1.
assert_main_gained_release_commits() {
    expect "main is the old tip plus two commits" "$1" "$(og rev-parse main~2)"
    expect_ok "the old tip is an ancestor of main" og merge-base --is-ancestor "$1" main
    expect "subjects of the two new commits on main" "$EXP_SUBJECTS" "$(og log --reverse --format=%s "$1..main")"
    expect "version on main" "1.1.1-dev" "$(meta_version main)"
}

# Release of the tip: the tag sits on the commit after the old tip.
assert_tip_release() {
    local t
    expect "job result" 0 "$JOB_RC"
    t=$(og rev-parse "refs/tags/v1.1.0^{commit}")
    expect "tag is annotated" tag "$(og cat-file -t refs/tags/v1.1.0)"
    expect "tag's parent is the old tip" "$OLD" "$(og rev-parse "$t^1")"
    expect_ok "tag is an ancestor of origin main" og merge-base --is-ancestor "$t" main
    expect "version at the tag" "1.1.0" "$(meta_version "$t")"
    assert_main_gained_release_commits "$OLD"
}

# Release of a named commit $1 behind the tip $2.
assert_moved_release() {
    local t
    expect "job result" 0 "$JOB_RC"
    t=$(og rev-parse "refs/tags/v1.1.0^{commit}")
    expect "tag's parent is the named commit" "$1" "$(og rev-parse "$t^1")"
    expect "files changed between the named commit and the tag" "meta.json" "$(og diff --name-only "$1" "$t")"
    expect "tag differs from the named commit only by the version" \
        "$(meta_without_version "$1")" "$(meta_without_version "$t")"
    expect "version at the tag" "1.1.0" "$(meta_version "$t")"
    assert_main_gained_release_commits "$2"
    expect "files changed between the old tip and main" "meta.json" "$(og diff --name-only "$2" main)"
    expect_no "the tag is not an ancestor of main" og merge-base --is-ancestor "$t" main
}

# ---------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------

extract

# 1
new_case 01
start_job 1.1.0 v1.1.0 main "" false
assert_tip_release
expect "tokens gh was given" fake-github-token "$(gh_tokens)"
finish "case 1: tip release, commit empty"

# 2
new_case 02
start_job 1.1.0 v1.1.0 main "$OLD" false
assert_tip_release
finish "case 2: named commit equal to the tip"

# 3
new_case 03
seed_commit "feat: C"; C="$SHA"
seed_commit "feat: after C, one"
seed_commit "feat: after C, two"; TIP="$SHA"
seed_push
start_job 1.1.0 v1.1.0 main "$C" false
assert_moved_release "$C" "$TIP"
finish "case 3: named commit with two later commits on main"

# 4
new_case 04
seed_commit "feat: C"; C="$SHA"
seed_describe "edited after C"
seed_commit "feat: after C, two"; TIP="$SHA"
seed_push
start_job 1.1.0 v1.1.0 main "$C" false
assert_moved_release "$C" "$TIP"
T=$(og rev-parse "refs/tags/v1.1.0^{commit}")
expect "description on main keeps the later edit" "edited after C" "$(og show main:meta.json | jq -r .description)"
expect "description at the tag is the named commit's" "first description" "$(og show "$T:meta.json" | jq -r .description)"
finish "case 4: a later commit edits the line next to the version"

# 5
new_case 05
sg checkout -q -b side
seed_commit "feat: side work"; SIDE="$SHA"
sg push -q origin side
sg checkout -q main
BEFORE=$(refs_now)
start_job 1.1.0 v1.1.0 main "$SIDE" false
expect "the job fails" 1 "$JOB_RC"
expect "failing step" "Resolve release commit" "$FAILED_STEP"
expect "local tags named v1.1.0 in the workspace" "" "$(wg tag --list v1.1.0)"
expect "origin refs" "$BEFORE" "$(refs_now)"
finish "case 5: named commit on a side branch is refused"

# 6
new_case 06
seed_commit "feat: C"; C="$SHA"
seed_commit "feat: after C"
seed_push
start_job 1.1.0 v1.1.0 main "" false
expect "the tip release succeeds" 0 "$JOB_RC"
BEFORE=$(refs_now)
start_job 1.2.0 v1.2.0 main "$C" false
expect "the job fails" 1 "$JOB_RC"
expect "failing step" "Resolve release commit" "$FAILED_STEP"
expect_ok "the error names the later release" log_has "v1.1.0"
expect "origin refs" "$BEFORE" "$(refs_now)"
finish "case 6: naming a commit older than a release cut on main is refused"

# 7
new_case 07
seed_commit "feat: A"; A="$SHA"
seed_commit "feat: X"; X="$SHA"
seed_push
start_job 1.1.0 v1.1.0 main "$A" false
expect "release of A" 0 "$JOB_RC"
expect "v1.1.0's parent" "$A" "$(og rev-parse "refs/tags/v1.1.0^{commit}^1")"
seed_sync
seed_commit "feat: B"; B="$SHA"
seed_commit "feat: after B"; AFTER_B="$SHA"
seed_push
start_job 1.2.0 v1.2.0 main "$B" false
expect "release of B" 0 "$JOB_RC"
expect "v1.2.0's parent" "$B" "$(og rev-parse "refs/tags/v1.2.0^{commit}^1")"
seed_sync
BEFORE=$(refs_now)
start_job 1.3.0 v1.3.0 main "$X" false
expect "naming a commit between A and B fails" 1 "$JOB_RC"
expect "failing step" "Resolve release commit" "$FAILED_STEP"
expect "origin refs after the refusal" "$BEFORE" "$(refs_now)"
start_job 1.3.0 v1.3.0 main "$AFTER_B" false
expect "release of the commit after B" 0 "$JOB_RC"
expect "v1.3.0's parent" "$AFTER_B" "$(og rev-parse "refs/tags/v1.3.0^{commit}^1")"
expect "version on main" "1.3.1-dev" "$(meta_version main)"
finish "case 7: back-to-back moved-base releases"

# 8
new_case 08
seed_commit "feat: C"; C="$SHA"
seed_commit "feat: after C"
seed_push
BEFORE=$(refs_now)
start_job 1.1.0 v1.1.0 main "$C" true
expect "job result" 0 "$JOB_RC"
expect "origin refs" "$BEFORE" "$(refs_now)"
RS=""
if [ -f "$OUTS/release/sha" ]; then read_file RS "$OUTS/release/sha"; fi
expect "the would-be tag commit's parent" "$C" "$(wg rev-parse "$RS^1")"
ONELINE=$(wg log --oneline -1 "$RS")
expect_ok "the output shows the would-be tag's commit" log_has "$ONELINE"
expect_ok "the output says the tag is not on main's history" log_has "the tag is not on main's history"
finish "case 8: dry-run on the moved path"

# 9
new_case 09
seed_commit "feat: C"; C="$SHA"
seed_commit "feat: after C"
seed_push
start_job 1.1.0 v1.1.0 main "$C" false "Create annotated tag"
expect "the run up to the tag step" 0 "$JOB_RC"
seed_commit "feat: racing commit"; RACE="$SHA"
seed_push
resume_job
expect "the job fails" 1 "$JOB_RC"
expect "failing step" "Push branch and tag" "$FAILED_STEP"
expect "origin main is the racing commit" "$RACE" "$(og rev-parse main)"
expect "tags named v1.1.0 on origin" "" "$(og tag --list v1.1.0)"
finish "case 9: main moves before the push, nothing lands"

# 10
new_case 10
BEFORE=$(refs_now)
start_job 1.1.0 v1.1.0 main "abc1234" false
expect "the job fails" 1 "$JOB_RC"
expect "failing step" "Validate inputs" "$FAILED_STEP"
expect "steps run" 1 "$STEPS_RUN"
expect "origin refs" "$BEFORE" "$(refs_now)"
finish "case 10: a short sha stops at Validate inputs"

# 11
new_case 11
SECRET_TOKEN="fake-secret-token"
start_job 1.1.0 v1.1.0 main "" false
SECRET_TOKEN=""
assert_tip_release
expect "tokens gh was given" fake-secret-token "$(gh_tokens)"
finish "case 11: tip release with the token secret passed"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ] || exit 1
exit 0
