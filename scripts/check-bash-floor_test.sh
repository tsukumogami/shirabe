#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

# Tests for check-bash-floor.sh.
#
# The load-bearing case is the canary: scripts/bash-floor-canary.sh must fail
# when the runner puts it on the floor and pass under the bash running this
# harness. If that asymmetry ever stops holding, the runner has stopped
# reaching bash 3.2 and every green floor check it reports is worthless.
#
# Usage:
#   bash scripts/check-bash-floor_test.sh
#
# Requires a reachable floor: a docker daemon on Linux, or a macOS /bin/bash.
# Set FLOOR_BACKEND to pin one (docker or system); the default lets the runner
# choose. The container-shape cases run against a stub docker and need neither.
#
# Exit codes:
#   0 - All tests passed
#   1 - One or more tests failed

# The runner slices a suite's list when SUITE_SLICE is set, and a developer or
# a CI job may have it set in the environment that launches this test. Every
# run below starts from neither variable; a slice case names its slice.
unset SUITE_SLICE SUITE_SLICE_COSTS
# A harness that skips itself fails under a non-empty CI; a case that wants
# CI names it.
unset CI
# The retry helper the runner sources reads both: one injects a failed attempt,
# the other sets the pauses. A case that wants a pause length names it.
unset CI_INJECT_DOWNLOAD_FAILURE RETRY_DOWNLOAD_PAUSES

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNNER="$SCRIPT_DIR/check-bash-floor.sh"
CANARY="$SCRIPT_DIR/bash-floor-canary.sh"
PASS_COUNT=0
FAIL_COUNT=0

BACKEND_ARGS=""
if [ -n "${FLOOR_BACKEND:-}" ]; then
    BACKEND_ARGS="--backend $FLOOR_BACKEND"
fi

fail() {
    echo "FAIL: $1 - $2" >&2
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

pass() {
    echo "PASS: $1" >&2
    PASS_COUNT=$((PASS_COUNT + 1))
}

# The bash running this harness is whatever the developer or the CI runner
# ships, which everywhere CI runs it is 4 or newer. The canary passing here and
# failing on the floor is the whole assertion.
test_canary_passes_under_this_bash() {
    local name="canary passes under this bash (${BASH_VERSION})"
    local out rc=0

    case "$BASH_VERSION" in
        3.*)
            echo "SKIP: $name - this harness is itself on the floor" >&2
            return
            ;;
    esac

    out=$(bash "$CANARY" 2>&1) || rc=$?
    if [ $rc -ne 0 ]; then
        fail "$name" "expected exit 0, got $rc: $out"
        return
    fi
    case "$out" in
        *"split into 3 fields"*) pass "$name" ;;
        *) fail "$name" "unexpected output: $out" ;;
    esac
}

# The runner's reason to exist: put that same canary on the floor and it fails.
test_canary_fails_on_the_floor() {
    local name="canary fails on the bash 3.2 floor"
    local out rc=0

    out=$($RUNNER $BACKEND_ARGS canary 2>&1) || rc=$?
    if [ $rc -eq 0 ]; then
        fail "$name" "the runner reported a pass; it is not reaching bash 3.2: $out"
        return
    fi
    if [ $rc -ne 1 ]; then
        fail "$name" "expected exit 1 (suite failed), got $rc: $out"
        return
    fi
    case "$out" in
        *"U+0001 record did not split"*) ;;
        *) fail "$name" "the failure does not name the U+0001 split: $out"; return ;;
    esac
    # The diagnostic has to show where the fields ended up, with the invisible
    # separators made visible, or the next reader has no way to recognise the
    # defect when it turns up in a real script.
    case "$out" in
        *"number=[1<U+0001>plan-to-tasks<U+0001>Make the floor checkable]"*) ;;
        *) fail "$name" "the failure does not show the concatenated field: $out"; return ;;
    esac
    case "$out" in
        *"check-bash-floor: FAIL"*) pass "$name" ;;
        *) fail "$name" "the runner did not report the suite as failed: $out" ;;
    esac
}

# The floor a run reached has to be visible in its own output, otherwise a
# green result cannot be told apart from a run that never left bash 5.
test_floor_run_names_the_version() {
    local name="a floor run reports bash 3.2 in the canary's own output"
    local out rc=0

    out=$($RUNNER $BACKEND_ARGS canary 2>&1) || rc=$?
    case "$out" in
        *"(bash 3.2"*) pass "$name" ;;
        *) fail "$name" "no bash 3.2 banner in the output: $out" ;;
    esac
}

# --list is the discovery surface: it has to name every CI suite, so a
# developer can find the one covering the script they just changed.
test_list_names_every_suite() {
    local name="--list names every CI suite and its workflow"
    local out rc=0
    local suite

    out=$($RUNNER --list 2>&1) || rc=$?
    if [ $rc -ne 0 ]; then
        fail "$name" "expected exit 0, got $rc"
        return
    fi
    for suite in plan execute templates template-consistency deliver scope; do
        case "$out" in
            *"$suite"*) ;;
            *) fail "$name" "suite $suite missing from --list"; return ;;
        esac
    done
    case "$out" in
        *"check-plan-scripts.yml"*) pass "$name" ;;
        *) fail "$name" "--list does not name the workflow a suite comes from" ;;
    esac
}

# Every script the registry claims to run has to exist, or a suite silently
# stops covering something when a script is renamed.
test_registry_scripts_exist() {
    local name="every script in the registry exists"
    local out script missing=""

    out=$($RUNNER --list 2>&1)
    for script in $(echo "$out" | grep -E '^ +(skills|scripts)/.*\.sh$'); do
        [ -f "$SCRIPT_DIR/../$script" ] || missing="$missing $script"
    done
    if [ -n "$missing" ]; then
        fail "$name" "missing:$missing"
    else
        pass "$name"
    fi
}

# --suites and --scripts are the machine-readable registry that
# check-macos-floor-legs.sh reads; they have to agree with --list and print
# nothing but names.
test_machine_readable_registry() {
    local name="--suites and --scripts print the registry one name per line"
    local suites scripts rc=0

    suites=$($RUNNER --suites 2>&1) || rc=$?
    if [ $rc -ne 0 ] || ! grep -qx deliver <<<"$suites" \
        || grep -q ' ' <<<"$suites"; then
        fail "$name" "--suites (rc=$rc): $suites"
        return
    fi
    scripts=$($RUNNER --scripts plan 2>&1) || rc=$?
    if [ $rc -ne 0 ] || ! grep -qx 'skills/plan/scripts/plan-to-tasks_test.sh' <<<"$scripts"; then
        fail "$name" "--scripts plan (rc=$rc): $scripts"
        return
    fi
    rc=0
    $RUNNER --scripts no-such-suite >/dev/null 2>&1 || rc=$?
    if [ $rc -ne 2 ]; then
        fail "$name" "--scripts on an unknown suite: expected exit 2, got $rc"
        return
    fi
    pass "$name"
}

test_unknown_suite_is_refused() {
    local name="an unknown suite is refused with exit 2"
    local out rc=0

    out=$($RUNNER $BACKEND_ARGS no-such-suite 2>&1) || rc=$?
    if [ $rc -ne 2 ]; then
        fail "$name" "expected exit 2, got $rc: $out"
        return
    fi
    case "$out" in
        *"unknown suite"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $out" ;;
    esac
}

test_no_suite_is_refused() {
    local name="naming no suite is refused with exit 2"
    local out rc=0

    out=$($RUNNER $BACKEND_ARGS 2>&1) || rc=$?
    if [ $rc -ne 2 ]; then
        fail "$name" "expected exit 2, got $rc: $out"
        return
    fi
    case "$out" in
        *"name at least one suite"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $out" ;;
    esac
}

# "the floor could not be reached" and "your code fails on the floor" are
# different answers and must not share an exit code. A missing shirabe binary
# is the first kind: the suite never ran. The runner looks for docker before it
# looks for the binary, so the stub docker below stands in for it and the case
# reaches the binary on a host with no docker too (macOS).
test_unreachable_floor_is_not_reported_as_a_suite_failure() {
    local name="a shirabe binary that cannot be produced exits 2, not 1"
    local out rc=0

    out=$(PATH="$STUB_BIN:$PATH" STUB_LOG="$STUB_ROOT/log-nobin" SHIRABE_BIN=/nonexistent/shirabe \
        $RUNNER --backend docker plan 2>&1) || rc=$?
    if [ $rc -eq 1 ]; then
        fail "$name" "reported the suite as failing on the floor; it never ran: $out"
        return
    fi
    if [ $rc -ne 2 ]; then
        fail "$name" "expected exit 2, got $rc: $out"
        return
    fi
    case "$out" in
        *"not executable"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $out" ;;
    esac
}

test_unknown_backend_is_refused() {
    local name="an unknown backend is refused with exit 2"
    local out rc=0

    out=$($RUNNER --backend nonsense canary 2>&1) || rc=$?
    if [ $rc -ne 2 ]; then
        fail "$name" "expected exit 2, got $rc: $out"
        return
    fi
    case "$out" in
        *"unknown backend"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $out" ;;
    esac
}

# The system backend must refuse a bash that is not 3.2 rather than run the
# suite and report a green that means nothing.
test_system_backend_refuses_a_newer_bin_bash() {
    local name="the system backend refuses a /bin/bash that is not 3.2"
    local out rc=0

    if /bin/bash -c 'case "$BASH_VERSION" in 3.2*) exit 0;; *) exit 1;; esac'; then
        echo "SKIP: $name - /bin/bash here is 3.2" >&2
        return
    fi

    out=$($RUNNER --backend system canary 2>&1) || rc=$?
    if [ $rc -ne 2 ]; then
        fail "$name" "expected exit 2, got $rc: $out"
        return
    fi
    case "$out" in
        *"/bin/bash is not 3.2"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $out" ;;
    esac
}

# -- the docker backend's container, against a stub docker ---------------------
#
# These cases never reach a daemon. A stub docker on PATH answers `docker info`
# as a rootless or rootful daemon (or fails, as an unreachable one does),
# swallows `docker build` (or fails its first STUB_BUILD_FAILS builds, as one
# does when the registry answers with an error), and records each `docker run`
# argument on its own line. The runner is copied into a scratch repository,
# because the mounts it asks for depend on what kind of checkout it sits in.

STUB_ROOT=""
cleanup_stub() {
    [ -n "$STUB_ROOT" ] && rm -rf "$STUB_ROOT"
    return 0
}
ktg_on_exit cleanup_stub

STUB_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/check-bash-floor-test.XXXXXX")
STUB_ROOT=$(cd "$STUB_ROOT" && pwd)
STUB_BIN="$STUB_ROOT/bin"
mkdir -p "$STUB_BIN"
cat >"$STUB_BIN/docker" <<'STUB'
#!/usr/bin/env bash
# Stand-in docker for check-bash-floor_test.sh.
case "${1:-}" in
    info)
        case "${STUB_DAEMON:-rootless}" in
            rootless) echo '["name=seccomp,profile=builtin","name=rootless","name=cgroupns"]' ;;
            rootful)  echo '["name=apparmor","name=seccomp,profile=builtin","name=cgroupns"]' ;;
            *)        echo "Cannot connect to the Docker daemon" >&2; exit 1 ;;
        esac
        ;;
    build)
        cat >"$STUB_LOG.build"
        echo build >>"$STUB_LOG.builds"
        n=$(grep -c . "$STUB_LOG.builds")
        if [ "$n" -le "${STUB_BUILD_FAILS:-0}" ]; then
            echo "ERROR: failed to build: build $n: unexpected status from HEAD request: 502 Bad Gateway" >&2
            exit 1
        fi
        ;;
    run)
        shift
        for a in "$@"; do printf '%s\n' "$a"; done >>"$STUB_LOG.run"
        # With STUB_EXEC set it runs the harness as well, on this host's bash,
        # in the container's working directory and with the stdin it was
        # handed: a docker that forwards stdin, the worst case for the loop.
        # The gh guard's recorder is the one thing taken from the container's
        # PATH: when that PATH starts with it, and its mount is writable, its
        # host directory goes first here too.
        if [ -n "${STUB_EXEC:-}" ]; then
            wd=. gh_dir="" gh_first=0
            while [ $# -gt 1 ]; do
                case "$1 $2" in
                    "-w "*) wd="$2" ;;
                    "--mount type=bind,source="*",target=/floor/gh")
                        gh_dir=${2#type=bind,source=}
                        gh_dir=${gh_dir%,target=/floor/gh}
                        ;;
                    "-e PATH=/floor/gh:"*) gh_first=1 ;;
                esac
                shift
            done
            [ -z "$gh_dir" ] || [ "$gh_first" = 0 ] || PATH="$gh_dir:$PATH"
            cd "$wd" && bash "$1"
        fi
        ;;
    *)
        echo "stub docker: unexpected $*" >&2
        exit 127
        ;;
esac
STUB
chmod +x "$STUB_BIN/docker"

# copy_runner <repo>: puts the runner in a scratch repository, with the retry
# helper it builds the image through.
RETRY_HELPER=.github/actions/setup-suites/retry-download.sh
copy_runner() {
    mkdir -p "$1/scripts" "$1/${RETRY_HELPER%/*}"
    cp "$RUNNER" "$1/scripts/check-bash-floor.sh"
    cp "$SCRIPT_DIR/../$RETRY_HELPER" "$1/$RETRY_HELPER"
}

# A repository holding a copy of the runner, and a linked worktree of it.
FIX_MAIN="$STUB_ROOT/main"
FIX_WT="$STUB_ROOT/wt"
copy_runner "$FIX_MAIN"
git -C "$FIX_MAIN" init -q
git -C "$FIX_MAIN" add scripts
git -C "$FIX_MAIN" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q -m fixture
git -C "$FIX_MAIN" worktree add -q "$FIX_WT" 2>/dev/null
# The helper stays untracked, so the fixture tracks the runner alone.
copy_runner "$FIX_WT"
# The main checkout's git directory, as the worktree's .git file names it.
FIX_COMMON=$(sed -n 's/^gitdir: //p' "$FIX_WT/.git")
FIX_COMMON=$(cd "$FIX_COMMON/../.." && pwd)

STUB_OUT=""
STUB_RC=0
# run_stubbed <checkout> <daemon> [runner args...]: runs the runner copy in
# <checkout> on the canary suite against the stub, leaving its output in
# STUB_OUT, its exit status in STUB_RC and what docker was asked in
# $STUB_ROOT/log.run, log.build (the last build's recipe) and log.builds (a
# line per build).
run_stubbed() {
    local checkout="$1" daemon="$2"
    shift 2
    rm -f "$STUB_ROOT/log.run" "$STUB_ROOT/log.build" "$STUB_ROOT/log.builds"
    STUB_RC=0
    STUB_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS PATH="$STUB_BIN:$PATH" \
        STUB_DAEMON="$daemon" STUB_LOG="$STUB_ROOT/log" \
        "$checkout/scripts/check-bash-floor.sh" --backend docker "$@" canary 2>&1) || STUB_RC=$?
}

# Whether the recorded `docker run` arguments hold this exact line.
run_has() {
    [ -f "$STUB_ROOT/log.run" ] && grep -qxF -- "$1" "$STUB_ROOT/log.run"
}

# Stock Docker and CI's hosted runners are rootful, so that is the default
# path: the container runs as the invoking user over the read-only checkout,
# and one notice line recommends a rootless daemon.
test_rootful_daemon_runs_as_the_invoking_user() {
    local name="a rootful daemon runs by default, as the invoking user, with a notice"

    run_stubbed "$FIX_MAIN" rootful
    if [ $STUB_RC -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
        return
    fi
    if ! run_has "--user" || ! run_has "$(id -u):$(id -g)"; then
        fail "$name" "no --user $(id -u):$(id -g) in: $(cat "$STUB_ROOT/log.run")"
        return
    fi
    if ! run_has "type=bind,source=$FIX_MAIN,target=$FIX_MAIN,readonly"; then
        fail "$name" "the checkout is not mounted read-only"
        return
    fi
    case "$STUB_OUT" in
        *"rootful docker daemon"*"a rootless daemon"*) pass "$name" ;;
        *) fail "$name" "no notice recommending a rootless daemon: $STUB_OUT" ;;
    esac
}

# Strict mode, for hosts whose rule is rootless containers only: a rootful
# daemon is refused before anything is built or run, by flag or by env.
test_require_rootless_refuses_a_rootful_daemon() {
    local name="--require-rootless refuses a rootful daemon with exit 2 and nothing runs"
    local via

    for via in flag env=1 env=true; do
        if [ "$via" = flag ]; then
            run_stubbed "$FIX_MAIN" rootful --require-rootless
        else
            # Inline rather than run_stubbed, which unsets this variable so a
            # caller's setting can't mask the default; here it is the subject.
            # "true" as well as "1": a policy switch must fail closed.
            rm -f "$STUB_ROOT/log.run" "$STUB_ROOT/log.build"
            STUB_RC=0
            STUB_OUT=$(PATH="$STUB_BIN:$PATH" STUB_DAEMON=rootful STUB_LOG="$STUB_ROOT/log" \
                SHIRABE_FLOOR_REQUIRE_ROOTLESS="${via#env=}" \
                "$FIX_MAIN/scripts/check-bash-floor.sh" --backend docker canary 2>&1) || STUB_RC=$?
        fi
        if [ $STUB_RC -ne 2 ]; then
            fail "$name" "($via) expected exit 2, got $STUB_RC: $STUB_OUT"
            return
        fi
        if [ -f "$STUB_ROOT/log.run" ] || [ -f "$STUB_ROOT/log.build" ]; then
            fail "$name" "($via) docker build or run was called against the refused daemon"
            return
        fi
        case "$STUB_OUT" in
            *"refusing a rootful docker daemon"*"--require-rootless"*) ;;
            *) fail "$name" "($via) the refusal does not name itself and its switch: $STUB_OUT"; return ;;
        esac
    done
    pass "$name"
}

test_require_rootless_accepts_a_rootless_daemon() {
    local name="--require-rootless runs on a rootless daemon, without --user"

    run_stubbed "$FIX_MAIN" rootless --require-rootless
    if [ $STUB_RC -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
        return
    fi
    if run_has "--user"; then
        fail "$name" "--user passed on a rootless daemon"
        return
    fi
    pass "$name"
}

test_unreachable_daemon_exits_2() {
    local name="an unreachable daemon exits 2, not 1"

    run_stubbed "$FIX_MAIN" down
    if [ $STUB_RC -ne 2 ]; then
        fail "$name" "expected exit 2, got $STUB_RC: $STUB_OUT"
        return
    fi
    case "$STUB_OUT" in
        *"cannot reach a docker daemon"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $STUB_OUT" ;;
    esac
}

# On a rootless daemon the container's root already is the invoking user, and a
# --user would map to a subordinate id. The checkout is read-only at its own
# path and HOME is scratch. No safe.directory exception is passed: the
# checkout's owner is the container's user, which the runner checks up front.
test_rootless_container_shape() {
    local name="rootless: read-only checkout at its host path, no --user, scratch HOME"

    run_stubbed "$FIX_MAIN" rootless
    if [ $STUB_RC -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
        return
    fi
    if ! run_has "type=bind,source=$FIX_MAIN,target=$FIX_MAIN,readonly"; then
        fail "$name" "the checkout is not mounted read-only at $FIX_MAIN: $(cat "$STUB_ROOT/log.run")"
        return
    fi
    if run_has "--user"; then
        fail "$name" "--user passed on a rootless daemon"
        return
    fi
    if ! run_has "-w" || ! run_has "$FIX_MAIN"; then
        fail "$name" "the working directory is not the checkout's host path"
        return
    fi
    if ! run_has "HOME=/home/floor" || ! grep -q '^/home/floor:' "$STUB_ROOT/log.run"; then
        fail "$name" "HOME is not the scratch tmpfs"
        return
    fi
    if grep -q 'safe.directory' "$STUB_ROOT/log.run"; then
        fail "$name" "a safe.directory exception is passed"
        return
    fi
    # A plain checkout's git directory is inside the mount: nothing else is.
    if [ "$(grep -c '^type=bind' "$STUB_ROOT/log.run")" -ne 1 ]; then
        fail "$name" "a plain checkout got extra mounts: $(grep '^type=bind' "$STUB_ROOT/log.run")"
        return
    fi
    pass "$name"
}

test_linked_worktree_mounts_its_git_directory() {
    local name="a linked worktree gets the main checkout's git directory, read-only, at its path"

    run_stubbed "$FIX_WT" rootless
    if [ $STUB_RC -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
        return
    fi
    if ! run_has "type=bind,source=$FIX_COMMON,target=$FIX_COMMON,readonly"; then
        fail "$name" "no read-only mount of $FIX_COMMON: $(grep '^type=bind' "$STUB_ROOT/log.run")"
        return
    fi
    # The worktree's own git directory sits inside the common one, which
    # already covers it.
    if [ "$(grep -c '^type=bind' "$STUB_ROOT/log.run")" -ne 2 ]; then
        fail "$name" "expected the checkout and one git mount: $(grep '^type=bind' "$STUB_ROOT/log.run")"
        return
    fi
    pass "$name"
}

# git can write the link relative (worktree.useRelativePaths); the container
# must still find what it names, so the mount is at the resolved path.
test_relative_gitdir_link_resolves() {
    local name="a relative gitdir link is mounted where it resolves"
    local saved

    saved=$(cat "$FIX_WT/.git")
    printf 'gitdir: ../main/.git/worktrees/wt\n' >"$FIX_WT/.git"
    run_stubbed "$FIX_WT" rootless
    printf '%s\n' "$saved" >"$FIX_WT/.git"
    if [ $STUB_RC -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
        return
    fi
    if run_has "type=bind,source=$FIX_MAIN/.git,target=$FIX_MAIN/.git,readonly"; then
        pass "$name"
    else
        fail "$name" "no mount of $FIX_MAIN/.git: $(grep '^type=bind' "$STUB_ROOT/log.run")"
    fi
}

test_unresolvable_git_file_is_refused() {
    local name="a .git file naming no git directory is refused up front"
    local saved

    saved=$(cat "$FIX_WT/.git")
    printf 'gitdir: %s/gone/.git/worktrees/wt\n' "$STUB_ROOT" >"$FIX_WT/.git"
    run_stubbed "$FIX_WT" rootless
    printf '%s\n' "$saved" >"$FIX_WT/.git"
    if [ $STUB_RC -ne 2 ]; then
        fail "$name" "expected exit 2, got $STUB_RC: $STUB_OUT"
        return
    fi
    if [ -f "$STUB_ROOT/log.run" ] || [ -f "$STUB_ROOT/log.build" ]; then
        fail "$name" "the image was built or a suite ran before the refusal"
        return
    fi
    case "$STUB_OUT" in
        *"not a git directory on this host"*"git worktree repair"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $STUB_OUT" ;;
    esac
}

test_git_file_without_gitdir_is_refused() {
    local name="a .git file with no gitdir: line is refused up front"
    local saved

    saved=$(cat "$FIX_WT/.git")
    printf 'not a link\n' >"$FIX_WT/.git"
    run_stubbed "$FIX_WT" rootless
    printf '%s\n' "$saved" >"$FIX_WT/.git"
    if [ $STUB_RC -ne 2 ] || [ -f "$STUB_ROOT/log.build" ]; then
        fail "$name" "expected exit 2 before any build, got $STUB_RC: $STUB_OUT"
        return
    fi
    case "$STUB_OUT" in
        *"no 'gitdir:' line"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $STUB_OUT" ;;
    esac
}

test_broken_commondir_is_refused() {
    local name="a worktree whose commondir resolves nowhere is refused up front"
    local cd_file saved

    cd_file="$FIX_COMMON/worktrees/wt/commondir"
    saved=$(cat "$cd_file")
    printf '../../../gone\n' >"$cd_file"
    run_stubbed "$FIX_WT" rootless
    printf '%s\n' "$saved" >"$cd_file"
    if [ $STUB_RC -ne 2 ] || [ -f "$STUB_ROOT/log.build" ]; then
        fail "$name" "expected exit 2 before any build, got $STUB_RC: $STUB_OUT"
        return
    fi
    case "$STUB_OUT" in
        *"commondir points at"*) pass "$name" ;;
        *) fail "$name" "unhelpful message: $STUB_OUT" ;;
    esac
}

# The same shape, on a real daemon. From a linked worktree the container used
# to see no repository at all, so every `git ls-files` came back empty and
# check-directive-invocations.sh reported "OK (0 directive file(s) checked)":
# the templates suite passed while checking nothing. A probe put where the
# canary would be runs through the runner's own docker path, from a scratch
# worktree, and has to see the tracked files and fail to write the checkout.
test_real_container_reads_a_worktree_and_cannot_write_it() {
    local name="on a real daemon, a linked worktree's git resolves and the checkout is read-only"
    local out rc=0

    if [ "${FLOOR_BACKEND:-}" = system ]; then
        echo "SKIP: $name - the system backend has no container" >&2
        return
    fi
    if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
        echo "SKIP: $name - no reachable docker daemon" >&2
        return
    fi

    cat >"$FIX_WT/scripts/bash-floor-canary.sh" <<'PROBE'
#!/usr/bin/env bash
# Probe written by check-bash-floor_test.sh in place of the canary.
tracked=$(git ls-files | wc -l | tr -d ' ')
echo "tracked=$tracked"
if touch ./floor-write-probe 2>/dev/null; then
    echo "checkout=writable"
else
    echo "checkout=read-only"
fi
PROBE
    # Whatever daemon the harness reaches, rootful included: this case is
    # about the mounts, and strict mode has its own cases above.
    out=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS \
        "$FIX_WT/scripts/check-bash-floor.sh" --backend docker canary 2>&1) || rc=$?
    rm -f "$FIX_WT/scripts/bash-floor-canary.sh" "$FIX_WT/floor-write-probe"
    if [ $rc -ne 0 ]; then
        fail "$name" "expected exit 0, got $rc: $out"
        return
    fi
    case "$out" in
        *"not a git repository"*) fail "$name" "git inside the container cannot resolve the worktree: $out"; return ;;
    esac
    case "$out" in
        *"tracked=1
"*|*"tracked=1") ;;
        *) fail "$name" "git ls-files did not see the worktree's one tracked file: $out"; return ;;
    esac
    case "$out" in
        *"checkout=read-only"*) pass "$name" ;;
        *) fail "$name" "the container could write the checkout: $out" ;;
    esac
}

# The image is what makes the docker floor a bash 3.2 floor with a GNU
# userland; its recipe has to say both.
test_image_recipe() {
    local name="the image adds a GNU userland and fails on any bash that is not 3.2"
    local pkg

    run_stubbed "$FIX_MAIN" rootless
    if [ ! -f "$STUB_ROOT/log.build" ]; then
        fail "$name" "no docker build was requested: $STUB_OUT"
        return
    fi
    for pkg in coreutils grep sed findutils gawk diffutils procps-ng; do
        if ! grep -q "apk add .* $pkg" "$STUB_ROOT/log.build"; then
            fail "$name" "the image does not install $pkg"
            return
        fi
    done
    if ! grep -q 'is not bash 3.2' "$STUB_ROOT/log.build"; then
        fail "$name" "the image does not check its bash version"
        return
    fi
    if ! grep -q 'is not the GNU one' "$STUB_ROOT/log.build"; then
        fail "$name" "the image does not check that its tools are the GNU ones"
        return
    fi
    pass "$name"
}

# How many builds the stub was asked for.
builds() {
    grep -c . "$STUB_ROOT/log.builds" 2>/dev/null || true
}

# One failed answer from the registry doesn't fail the run (shirabe#3478): the
# build is tried again, with the whole recipe, and the log keeps the failure.
test_a_build_that_fails_once_is_tried_again() {
    local name="an image build that fails once is tried again, and the log says so"

    STUB_BUILD_FAILS=1 RETRY_DOWNLOAD_PAUSES=0 run_stubbed "$FIX_MAIN" rootless
    if [ "$STUB_RC" -ne 0 ]; then
        fail "$name" "expected exit 0, got $STUB_RC: $STUB_OUT"
    elif [ "$(builds)" != 2 ]; then
        fail "$name" "expected 2 builds, got $(builds)"
    elif ! grep -q '^FROM bash:3.2$' "$STUB_ROOT/log.build" \
        || ! grep -q 'is not the GNU one' "$STUB_ROOT/log.build"; then
        fail "$name" "the second build didn't get the whole recipe: $(cat "$STUB_ROOT/log.build")"
    elif ! grep -q 'attempt 1 of 4 failed' <<<"$STUB_OUT"; then
        fail "$name" "the log doesn't name the failed attempt: $STUB_OUT"
    elif [ ! -f "$STUB_ROOT/log.run" ]; then
        fail "$name" "the suite never ran"
    else
        pass "$name"
    fi
}

# A lasting fault still ends in exit 2 with nothing run, and docker's last
# message is in the log.
test_a_build_that_never_works_exits_2() {
    local name="an image build that fails every time exits 2 after 4 tries, with docker's last message"

    STUB_BUILD_FAILS=99 RETRY_DOWNLOAD_PAUSES=0 run_stubbed "$FIX_MAIN" rootless
    if [ "$STUB_RC" -ne 2 ]; then
        fail "$name" "expected exit 2, got $STUB_RC: $STUB_OUT"
    elif [ "$(builds)" != 4 ]; then
        fail "$name" "expected 4 builds, got $(builds)"
    elif [ -f "$STUB_ROOT/log.run" ]; then
        fail "$name" "a container ran without an image"
    elif ! grep -q 'build 4: .*502 Bad Gateway' <<<"$STUB_OUT"; then
        fail "$name" "docker's last message is missing: $STUB_OUT"
    elif ! grep -q 'check-bash-floor: could not build ' <<<"$STUB_OUT"; then
        fail "$name" "the runner's own error is missing: $STUB_OUT"
    else
        pass "$name"
    fi
}

# -- a run stopped while its container is going --------------------------------
#
# A daemon's container outlives the docker client that started it, so a runner
# that only goes away leaves the container behind (shirabe#3503). This stand-in
# keeps that apart: a container is a file in $LIVE_DIR, there until something
# removes it, and the `docker run` client only waits for its file to go. Like
# the real client, it doesn't end on INT or TERM. LIVE_MODE picks what differs:
#   slow-create   the client asks for the container a second after it started
#   late-create   the client asks at once, and the daemon makes the container
#                 a second later, whether or not the client is still there
#   rm-refused    the daemon can't end the container
#   rm-hangs      `docker rm` never answers
#   rm-slow       `docker rm` takes a second
# $LIVE_LOG gets one line per container asked for and per call to end one.

LIVE_BIN="$STUB_ROOT/live-bin"
mkdir -p "$LIVE_BIN"
cat >"$LIVE_BIN/docker" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
    info) echo '["name=rootless"]' ;;
    build) cat >/dev/null ;;
    run)
        trap '' INT TERM
        name="unnamed-$$"
        while [ $# -gt 1 ]; do
            case "$1" in --name) name=$2 ;; esac
            shift
        done
        echo "run $name $$" >>"$LIVE_LOG"
        case "${LIVE_MODE:-}" in
            slow-create) sleep 1; : >"$LIVE_DIR/$name" ;;
            late-create) (sleep 1; : >"$LIVE_DIR/$name") >/dev/null 2>&1 & sleep 1.5 ;;
            *) : >"$LIVE_DIR/$name" ;;
        esac
        while [ -e "$LIVE_DIR/$name" ]; do sleep 0.1; done
        ;;
    rm)
        shift
        [ "$1" != -f ] || shift
        echo "rm $1" >>"$LIVE_LOG"
        case "${LIVE_MODE:-}" in
            rm-refused) echo "Error response from daemon: cannot remove container: permission denied" >&2; exit 1 ;;
            rm-hangs) exec sleep 60 ;;
            rm-slow) sleep 1 ;;
        esac
        # Docker says this and exits 0 or 1, depending on its version.
        [ -e "$LIVE_DIR/$1" ] || { echo "Error response from daemon: No such container: $1" >&2; exit 0; }
        rm "$LIVE_DIR/$1"
        echo "$1"
        ;;
    *) echo "stub docker: unexpected $*" >&2; exit 127 ;;
esac
STUB
chmod +x "$LIVE_BIN/docker"

# live_reset [mode]: an empty daemon.
LIVE_MODE=""
# The containers a run that never ended still had when live_end took them away.
LIVE_KEPT=""
live_reset() {
    LIVE_MODE="${1:-}"
    LIVE_KEPT=""
    LIVE_DIR=$(mktemp -d "$STUB_ROOT/live.XXXXXX")
    LIVE_LOG="$LIVE_DIR.log"
    : >"$LIVE_LOG"
}

# live_start <output file>: starts the runner on the canary against that
# daemon and sets LIVE_PID. Under job control, since a shell without it starts
# a background command with INT ignored, and an ignored signal can't be trapped.
LIVE_PID=""
live_start() {
    set -m
    env PATH="$LIVE_BIN:$PATH" LIVE_DIR="$LIVE_DIR" LIVE_LOG="$LIVE_LOG" LIVE_MODE="$LIVE_MODE" \
        "$FIX_MAIN/scripts/check-bash-floor.sh" --backend docker canary >"$1" 2>&1 </dev/null &
    LIVE_PID=$!
    set +m
}

# live_until <tenths of a second> <command>...: waits until the command holds.
live_until() {
    local left="$1"
    shift
    until "$@"; do
        left=$((left - 1))
        [ "$left" -gt 0 ] || return 1
        sleep 0.1
    done
}
live_count_is() { [ "$(ls "$LIVE_DIR" | wc -l)" -eq "$1" ]; }
live_asked() { grep -q '^run ' "$LIVE_LOG"; }
live_rm_asked() { grep -q '^rm ' "$LIVE_LOG"; }
live_gone() { ! kill -0 "$1" 2>/dev/null; }

# live_end <pid>: waits for a runner to end and sets LIVE_RC. One that hasn't
# ended in 20 seconds reads `never ended`; its containers are then taken away,
# which ends it.
LIVE_RC=""
live_end() {
    local rc=0 late=""
    if ! live_until 200 live_gone "$1"; then
        late="never ended"
        LIVE_KEPT=$(ls "$LIVE_DIR")
        rm -f "$LIVE_DIR"/*
    fi
    wait "$1" 2>/dev/null || rc=$?
    LIVE_RC=${late:-$rc}
}
live_left() { printf '%s' "$LIVE_KEPT"; ls "$LIVE_DIR"; }

test_a_stopped_run_ends_its_container() {
    local sig want name out="$STUB_ROOT/live.out"
    for sig in TERM INT HUP; do
        case "$sig" in TERM) want=143 ;; INT) want=130 ;; HUP) want=129 ;; esac
        name="a run stopped by $sig ends its container and exits $want"
        live_reset
        live_start "$out"
        live_until 100 live_count_is 1 || echo "(no container started: $(cat "$out"))" >&2
        kill -s "$sig" "$LIVE_PID" 2>/dev/null || true
        live_end "$LIVE_PID"
        if [ -n "$(live_left)" ]; then
            fail "$name" "the container goes on: $(live_left) (exit: $LIVE_RC)"
        elif [ "$LIVE_RC" != "$want" ] || ! live_asked; then
            fail "$name" "exit: $LIVE_RC; calls: $(cat "$LIVE_LOG")"
        else
            pass "$name"
        fi
        rm -f "$LIVE_DIR"/*
    done
}

test_a_stopped_run_leaves_other_containers() {
    local name="a stopped run ends no container but its own, with a second run going"
    local first second others
    live_reset
    : >"$LIVE_DIR/somebody-elses"
    live_start "$STUB_ROOT/live.second"
    second=$LIVE_PID
    live_until 100 live_count_is 2 || true
    others=$(ls "$LIVE_DIR")
    live_start "$STUB_ROOT/live.first"
    first=$LIVE_PID
    live_until 100 live_count_is 3 || true
    kill -s TERM "$first"
    live_end "$first"
    if [ "$(printf '%s\n' "$others" | wc -l)" -ne 2 ]; then
        fail "$name" "the second run's container never started: $(cat "$STUB_ROOT/live.second")"
    elif [ "$(live_left)" != "$others" ]; then
        fail "$name" "wanted [$others] left, got [$(live_left)]"
    elif live_gone "$second"; then
        fail "$name" "the second run ended too: $(cat "$STUB_ROOT/live.second")"
    else
        pass "$name"
    fi
    # The second run's container ends by itself, and so does that run.
    rm -f "$LIVE_DIR"/*
    live_end "$second"
    name="the run that wasn't stopped ends as usual"
    if [ "$LIVE_RC" = 0 ]; then pass "$name"; else fail "$name" "exit: $LIVE_RC; $(cat "$STUB_ROOT/live.second")"; fi
}

test_a_container_that_cannot_be_ended_is_named() {
    local mode name asked out="$STUB_ROOT/live.out"
    for mode in rm-refused rm-hangs; do
        name="a container that can't be ended ($mode) is named, and the run still exits"
        live_reset "$mode"
        live_start "$out"
        live_until 100 live_count_is 1 || true
        asked=$(sed -n 's/^run \([^ ]*\) .*/\1/p' "$LIVE_LOG")
        kill -s TERM "$LIVE_PID"
        live_end "$LIVE_PID"
        if [ "$LIVE_RC" = 143 ] && [ -n "$asked" ] \
            && grep -qF "check-bash-floor: could not end the container $asked" "$out"; then
            pass "$name"
        else
            fail "$name" "exit: $LIVE_RC; container: $asked; output: $(cat "$out")"
        fi
        rm -f "$LIVE_DIR"/*
    done
}

# Between `docker run` starting and the daemon having made the container there
# is nothing to end yet, and a client left alone would go on to start it.
test_a_run_stopped_before_its_container_exists() {
    local mode name out="$STUB_ROOT/live.out"
    for mode in slow-create late-create; do
        name="a run stopped before its container exists ($mode) leaves none behind"
        live_reset "$mode"
        live_start "$out"
        live_until 100 live_asked || true
        kill -s TERM "$LIVE_PID"
        live_end "$LIVE_PID"
        # Longer than either mode takes to make the container.
        sleep 1.5
        if [ "$LIVE_RC" = 143 ] && [ -z "$(live_left)" ]; then
            pass "$name"
        else
            fail "$name" "exit: $LIVE_RC; left: $(live_left); calls: $(cat "$LIVE_LOG")"
        fi
        rm -f "$LIVE_DIR"/*
    done
}

test_a_run_stopped_twice_still_ends_its_container() {
    local name="a second signal while the container is being ended doesn't cut that short"
    local out="$STUB_ROOT/live.out"
    live_reset rm-slow
    live_start "$out"
    live_until 100 live_count_is 1 || true
    kill -s TERM "$LIVE_PID"
    live_until 50 live_rm_asked || true
    kill -s TERM "$LIVE_PID" 2>/dev/null || true
    kill -s INT "$LIVE_PID" 2>/dev/null || true
    live_end "$LIVE_PID"
    if [ "$LIVE_RC" = 143 ] && [ -z "$(live_left)" ]; then
        pass "$name"
    else
        fail "$name" "exit: $LIVE_RC; left: $(live_left); calls: $(cat "$LIVE_LOG")"
    fi
    rm -f "$LIVE_DIR"/*
}

# The client can go alone: killed, or cut off when nobody reads its output any
# more. The run goes on, so the container has to end there and then.
test_a_client_that_dies_alone_takes_its_container() {
    local name="a docker client killed on its own leaves no container, and the harness fails"
    local client out="$STUB_ROOT/live.out"
    live_reset
    live_start "$out"
    live_until 100 live_count_is 1 || true
    client=$(sed -n 's/^run [^ ]* //p' "$LIVE_LOG")
    kill -s KILL "$client"
    live_end "$LIVE_PID"
    if [ "$LIVE_RC" = 1 ] && [ -z "$(live_left)" ]; then
        pass "$name"
    else
        fail "$name" "exit: $LIVE_RC; left: $(live_left); output: $(cat "$out")"
    fi
    rm -f "$LIVE_DIR"/*
}

test_a_run_that_ends_normally_ends_no_container() {
    local name="a run whose container ends by itself asks docker to end none"
    local out="$STUB_ROOT/live.out"
    live_reset
    live_start "$out"
    live_until 100 live_count_is 1 || true
    rm -f "$LIVE_DIR"/*
    live_end "$LIVE_PID"
    if [ "$LIVE_RC" = 0 ] && ! live_rm_asked && grep -q '^check-bash-floor: PASS - canary$' "$out"; then
        pass "$name"
    else
        fail "$name" "exit: $LIVE_RC; calls: $(cat "$LIVE_LOG"); output: $(cat "$out")"
    fi
}

# The registry is one list per suite under scripts/bash-floor/ (shirabe#907).
# Each list has to say which workflow runs it and name at least one script,
# and every line has to be a comment, a known directive or a script that
# exists: a misspelled directive would otherwise read as a script path the
# floor never runs, and a suite could sit in the registry while nothing
# floor-checks it.
test_every_list_names_a_workflow_and_scripts() {
    local name="every suite list names an existing workflow, its scripts, and nothing else"
    local list suite wf n line t listing bad=""

    listing=$($RUNNER --list)
    for list in "$SCRIPT_DIR"/bash-floor/*.list; do
        suite=$(basename "$list" .list)
        wf=$(awk -v s="  $suite" '$0 == s { getline; sub(/^ *from /, ""); print; exit }' <<<"$listing")
        [ -n "$wf" ] && [ -f "$SCRIPT_DIR/../$wf" ] || bad="$bad $suite(workflow:${wf:-none})"
        n=$($RUNNER --scripts "$suite" | grep -c .) || n=0
        [ "$n" -gt 0 ] || bad="$bad $suite(no scripts)"
        while IFS= read -r line || [ -n "$line" ]; do
            t=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
            case "$t" in
                ''|'#'*|'needs: shirabe'|'slice: pass') ;;
                workflow:*) ;;
                cost:*)
                    set -- $t
                    cost_ok=1
                    if [ "$#" -ne 3 ] || ! [ -f "$SCRIPT_DIR/../$2" ]; then
                        cost_ok=0
                    else
                        case "$3" in
                            ''|*[!0-9]*) cost_ok=0 ;;
                        esac
                    fi
                    [ "$cost_ok" -eq 1 ] || bad="$bad $suite(bad cost line: $t)"
                    ;;
                *:*) bad="$bad $suite(unknown directive: $t)" ;;
                *) [ -f "$SCRIPT_DIR/../$t" ] || bad="$bad $suite(no such script: $t)" ;;
            esac
        done < "$list"
    done
    if [ -n "$bad" ]; then
        fail "$name" "$bad"
    else
        pass "$name"
    fi
}

# A list edit re-runs its suite's floor only through the workflow's path
# filter, so every workflow that runs a suite on the macOS floor has to name
# that suite's list in its paths; a workflow with no path filter names none,
# so each of its suites is reported. macos-floor.yml names its suites at run
# time, so no call of its is read. Every suite of a floor call that names
# several is read.
#
# lists_missing_from_filters <workflow>...: prints `<file>:<suite>` for each
# suite a floor call hands the system backend whose list the workflow's
# paths leave out.
lists_missing_from_filters() {
    local wf suite
    for wf in "$@"; do
        for suite in $(grep -o 'check-bash-floor\.sh --backend system [a-z0-9 -]*' "$wf" \
                | sed 's/^check-bash-floor\.sh --backend system //'); do
            grep -qF "'scripts/bash-floor/$suite.list'" "$wf" || printf '%s:%s\n' "$(basename "$wf")" "$suite"
        done
    done
}
test_every_macos_workflow_names_its_list() {
    local name="every workflow that runs a suite on the macOS floor filters on its list"
    local missing

    missing=$(lists_missing_from_filters "$SCRIPT_DIR"/../.github/workflows/*.yml | tr '\n' ' ')
    if [ -n "$missing" ]; then
        fail "$name" "no list in the paths filter: $missing"
    else
        pass "$name"
    fi
}

# The rule above, on fixtures: a workflow with a path filter must name every
# suite's list, the second suite of a call included; one with no filter names
# none, and fails for each.
test_list_filter_rule_on_fixtures() {
    local name="a floor workflow must name each floor suite's list in its path filter"
    local dir got

    dir=$(mktemp -d) || { fail "$name" "mktemp failed"; return; }
    printf '%s\n' 'on:' '  pull_request:' '    paths:' "      - 'scripts/bash-floor/one.list'" \
        'jobs:' '  t:' '    steps:' '      - run: scripts/check-bash-floor.sh --backend system one two' \
        > "$dir/filtered.yml"
    printf '%s\n' 'on:' '  pull_request:' '    types: [opened]' \
        'jobs:' '  t:' '    steps:' '      - run: scripts/check-bash-floor.sh --backend system one two' \
        > "$dir/unfiltered.yml"
    got=$(lists_missing_from_filters "$dir/filtered.yml" "$dir/unfiltered.yml" | tr '\n' ' ')
    rm -rf "$dir"
    if [ "$got" = "filtered.yml:two unfiltered.yml:one unfiltered.yml:two " ]; then
        pass "$name"
    else
        fail "$name" "reported [$got], expected [filtered.yml:two unfiltered.yml:one unfiltered.yml:two ]"
    fi
}

# The smoke suite (run in macos-floor.yml's floor matrix) runs the scripts of
# the skill-session and koto-open suites with koto installed, and the three
# scope-shared suites whose koto cases run on macOS nowhere else. Its list names
# exactly those, so a script added to either list, or dropped from this one,
# fails here.
test_smoke_list_names_exactly_its_scripts() {
    local name="the smoke list names exactly the skill-session and koto-open lists' scripts and three scope-shared suites"
    local want got

    want=$({ $RUNNER --scripts skill-session; $RUNNER --scripts koto-open
        printf '%s\n' scripts/review-events_test.sh scripts/doc-criteria-wiring_test.sh \
            scripts/doc-criteria_test.sh
    } | LC_ALL=C sort -u | tr '\n' ' ')
    got=$($RUNNER --scripts smoke | LC_ALL=C sort | tr '\n' ' ')
    if [ -n "$want" ] && [ "$got" = "$want" ]; then
        pass "$name"
    else
        fail "$name" "smoke: [$got]; expected: [$want]"
    fi
}

# Every suite a workflow hands the runner has to have a list. A list that is
# renamed or removed would otherwise fail only when that workflow next runs,
# and a suite would drop off the floor until then. It reads the one-line form
# every workflow uses today (`check-bash-floor.sh --backend <b> <suite>`) and
# the docker calls in the CI suite lists (scripts/ci/*.list), which may name
# several suites; a call written another way is not seen, and
# check-macos-floor-legs.sh is what catches a leg that skips the runner.
#
# floor_calls <file>...: the suite names those calls hand the runner.
floor_calls() {
    grep -ho 'check-bash-floor\.sh --backend [a-z]* [a-z0-9 -]*' "$@" 2>/dev/null \
        | sed 's/^check-bash-floor\.sh --backend [a-z]* //' | tr ' ' '\n' | sed '/^$/d'
}
test_every_floor_call_names_a_list() {
    local name="every suite a workflow or a CI suite list runs on the floor has a list"
    local calls docker suite missing=""

    calls=$(sed -n 's/.*check-bash-floor\.sh --backend [a-z]* \([a-z0-9-]*\).*/\1/p' "$SCRIPT_DIR"/../.github/workflows/*.yml
        floor_calls "$SCRIPT_DIR"/ci/*.list)
    docker=$(grep -h 'check-bash-floor\.sh --backend docker ' "$SCRIPT_DIR"/ci/*.list 2>/dev/null)
    for suite in $calls; do
        [ -f "$SCRIPT_DIR/bash-floor/$suite.list" ] || missing="$missing $suite"
    done
    if [ -z "$calls" ]; then
        fail "$name" "found no floor call in .github/workflows/ or scripts/ci/"
    elif [ -z "$docker" ]; then
        fail "$name" "no CI suite list runs the docker floor"
    elif [ -n "$missing" ]; then
        fail "$name" "no list for:$missing"
    else
        pass "$name"
    fi
}

# The reader above sees every suite of a call that names several, and stops
# at the end of the call.
test_floor_calls_reads_every_suite() {
    local name="a floor call naming several suites is read whole"
    local dir got

    dir=$(mktemp -d) || { fail "$name" "mktemp failed"; return; }
    printf '%s\n' 'floor | pr | * | alone | scripts/check-bash-floor.sh --backend docker templates no-such-suite && true' \
        'other | pr | * | - | bash scripts/a_test.sh' > "$dir/a.list"
    got=$(floor_calls "$dir/a.list" | tr '\n' ' ')
    rm -rf "$dir"
    if [ "$got" = "templates no-such-suite " ]; then
        pass "$name"
    else
        fail "$name" "read [$got]"
    fi
}

# A suite name is a list's name, never a path.
test_suite_name_is_not_a_path() {
    local name="a suite name that reaches outside the lists is refused"
    local rc=0

    $RUNNER --scripts ../bash-floor/plan >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq 2 ]; then
        pass "$name"
    else
        fail "$name" "expected exit 2, got $rc"
    fi
}

# -- every harness runs, whatever it does with stdin (shirabe#962) -------------
#
# Both backends ran a suite's harnesses in a `while read` loop fed by a
# heredoc, and each harness inherited that heredoc as its stdin. One that read
# stdin swallowed the rest of the list, the loop ended, and the suite passed
# having run only the harnesses before it. The fixture suite's first harness
# drains stdin and fd 3; the two after it only leave a mark, so the marks say
# which harnesses really ran.
#
# The system backend needs a /bin/bash that is 3.2, which the ubuntu runner
# this test runs on doesn't have. Its copy of the runner has /bin/bash
# rewritten to a stand-in that answers the runner's version probes as 3.2 and
# runs everything else on this host's bash, so its loop runs here unchanged.

STDIN_REPO="$STUB_ROOT/stdin"
STDIN_MARKS="$STUB_ROOT/stdin-marks"
FLOOR_STANDIN="$STUB_ROOT/floor-bash"
HOST_BASH=$(command -v bash)
mkdir -p "$STDIN_REPO/scripts/bash-floor"
cat >"$FLOOR_STANDIN" <<EOF
#!$HOST_BASH
# Stand-in for a bash 3.2 /bin/bash, written by check-bash-floor_test.sh.
if [ "\${1:-}" = -c ]; then
    case "\${2:-}" in
        *BASH_VERSION*) BASH_VERSION=3.2.57-standin; eval "\$2"; exit ;;
    esac
fi
exec "$HOST_BASH" "\$@"
EOF
chmod +x "$FLOOR_STANDIN"
mkdir -p "$STDIN_REPO/scripts/lib"
cp "$SCRIPT_DIR/lib/suite-slice.sh" "$STDIN_REPO/scripts/lib/suite-slice.sh"
cp "$SCRIPT_DIR/lib/suite-run.sh" "$STDIN_REPO/scripts/lib/suite-run.sh"
cp "$SCRIPT_DIR/lib/suite-skip.sh" "$STDIN_REPO/scripts/lib/suite-skip.sh"
cp "$SCRIPT_DIR/lib/tree-shirabe.sh" "$STDIN_REPO/scripts/lib/tree-shirabe.sh"
copy_runner "$STDIN_REPO"
sed "s#/bin/bash#$FLOOR_STANDIN#g" "$RUNNER" >"$STDIN_REPO/scripts/check-bash-floor-system.sh"
chmod +x "$STDIN_REPO/scripts/check-bash-floor-system.sh"
cat >"$STDIN_REPO/scripts/bash-floor/stdin.list" <<'EOF'
workflow: .github/workflows/none.yml
scripts/stdin-reader.sh
scripts/stdin-second.sh
scripts/stdin-third.sh
EOF
cat >"$STDIN_REPO/scripts/stdin-reader.sh" <<'EOF'
cat >/dev/null
cat 2>/dev/null <&3 >/dev/null || true
echo reader >>"$FLOOR_STDIN_MARKS"
EOF
echo 'echo second >>"$FLOOR_STDIN_MARKS"' >"$STDIN_REPO/scripts/stdin-second.sh"
echo 'echo third >>"$FLOOR_STDIN_MARKS"' >"$STDIN_REPO/scripts/stdin-third.sh"
# Two suites whose one harness fails, for a run of several suites.
printf '%s\n' 'workflow: .github/workflows/none.yml' scripts/failing-one.sh \
    >"$STDIN_REPO/scripts/bash-floor/failing.list"
echo 'echo failing >>"$FLOOR_STDIN_MARKS"; exit 1' >"$STDIN_REPO/scripts/failing-one.sh"
printf '%s\n' 'workflow: .github/workflows/none.yml' scripts/failing-two.sh \
    >"$STDIN_REPO/scripts/bash-floor/failing-too.list"
echo 'echo failing-too >>"$FLOOR_STDIN_MARKS"; exit 1' >"$STDIN_REPO/scripts/failing-two.sh"

# The slice fixtures: four harnesses that record their name and the slice they
# see. `slice` is sliced, `slice-pass` passes its slice through, and
# `slice-cost` gives two of the harnesses a cost.
for h in a b c d; do
    echo "echo \"$h:\${SUITE_SLICE:-none}\" >>\"\$FLOOR_STDIN_MARKS\"" >"$STDIN_REPO/scripts/slice-$h.sh"
done
printf '%s\n' 'workflow: .github/workflows/none.yml' \
    scripts/slice-a.sh scripts/slice-b.sh scripts/slice-c.sh scripts/slice-d.sh \
    >"$STDIN_REPO/scripts/bash-floor/slice.list"
{ echo 'slice: pass'; cat "$STDIN_REPO/scripts/bash-floor/slice.list"; } \
    >"$STDIN_REPO/scripts/bash-floor/slice-pass.list"
{ cat "$STDIN_REPO/scripts/bash-floor/slice.list"
  echo 'cost: scripts/slice-d.sh 50'
  echo 'cost: scripts/slice-a.sh 1'; } >"$STDIN_REPO/scripts/bash-floor/slice-cost.list"

# A suite whose first harness skips itself and whose second passes with a
# DISABLED line written to stderr, which only a merged log counts.
printf '%s\n' 'workflow: .github/workflows/none.yml' scripts/skip-one.sh scripts/after-skip.sh \
    >"$STDIN_REPO/scripts/bash-floor/skips.list"
printf '%s\n' 'echo "SUITE-SKIPPED: no docker on this host"' 'exit 87' >"$STDIN_REPO/scripts/skip-one.sh"
printf '%s\n' 'echo "DISABLED case-a: #12 flaky" >&2' 'echo after >>"$FLOOR_STDIN_MARKS"' \
    >"$STDIN_REPO/scripts/after-skip.sh"

# The gh guard's fixtures: two harnesses that call gh and exit 0 or skip
# themselves, and one with a stand-in, which also says whether it saw a token.
printf '%s\n' 'workflow: .github/workflows/none.yml' scripts/gh-quiet.sh scripts/gh-skips.sh scripts/gh-stands-in.sh \
    >"$STDIN_REPO/scripts/bash-floor/gh.list"
echo 'gh auth status >/dev/null 2>&1; echo quiet >>"$FLOOR_STDIN_MARKS"' >"$STDIN_REPO/scripts/gh-quiet.sh"
printf '%s\n' 'gh api user >/dev/null 2>&1' 'echo "SUITE-SKIPPED: nothing here"' 'exit 87' >"$STDIN_REPO/scripts/gh-skips.sh"
cat >"$STDIN_REPO/scripts/gh-stands-in.sh" <<EOF
PATH="$SCRIPT_DIR/lib/stand-in-gh:\$PATH"
if gh auth status 2>/dev/null; then exit 1; fi
echo "token:\${GH_TOKEN-}\${GITHUB_TOKEN-}" >>"\$FLOOR_STDIN_MARKS"
EOF
# A list whose harness needs shirabe, so the docker backend looks for a static one.
printf '%s\n' 'workflow: .github/workflows/none.yml' 'needs: shirabe' scripts/stdin-second.sh \
    >"$STDIN_REPO/scripts/bash-floor/needs.list"

STDIN_OUT=""
STDIN_RC=0
# run_stdin_suite <runner> <backend>: runs the fixture suite through that copy
# of the runner, leaving its output in STDIN_OUT and its exit status in
# STDIN_RC. Its own stdin is /dev/null, so a harness that reaches past the
# runner's isolation reads nothing rather than waiting on a terminal.
run_stdin_suite() {
    rm -f "$STDIN_MARKS" "$STUB_ROOT/log.run" "$STUB_ROOT/log.build"
    STDIN_RC=0
    STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE -u SUITE_SLICE_COSTS PATH="$STUB_BIN:$PATH" \
        STUB_DAEMON=rootless STUB_LOG="$STUB_ROOT/log" STUB_EXEC=1 \
        FLOOR_STDIN_MARKS="$STDIN_MARKS" \
        "$STDIN_REPO/scripts/$1" --backend "$2" stdin </dev/null 2>&1) || STDIN_RC=$?
}

# run_slice_suite <runner> <backend> <suite> <slice>: runs a slice fixture
# suite with SUITE_SLICE=<slice> and nothing else of the caller's slice
# variables, leaving the output in STDIN_OUT and the status in STDIN_RC.
run_slice_suite() {
    rm -f "$STDIN_MARKS" "$STUB_ROOT/log.run" "$STUB_ROOT/log.build"
    STDIN_RC=0
    STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE_COSTS PATH="$STUB_BIN:$PATH" \
        STUB_DAEMON=rootless STUB_LOG="$STUB_ROOT/log" STUB_EXEC=1 \
        FLOOR_STDIN_MARKS="$STDIN_MARKS" SUITE_SLICE="$4" \
        "$STDIN_REPO/scripts/$1" --backend "$2" "$3" </dev/null 2>&1) || STDIN_RC=$?
}

# The marks the fixture's harnesses left, on one line.
stdin_marks() {
    if [ -f "$STDIN_MARKS" ]; then
        tr '\n' ' ' <"$STDIN_MARKS"
    fi
}

assert_every_harness_ran() {
    local name="$1" marks
    marks=$(stdin_marks)
    if [ "$marks" != "reader second third " ]; then
        fail "$name" "harnesses that ran: ${marks:-none} (exit $STDIN_RC): $STDIN_OUT"
        return
    fi
    if [ "$STDIN_RC" -ne 0 ]; then
        fail "$name" "expected exit 0, got $STDIN_RC: $STDIN_OUT"
        return
    fi
    case "$STDIN_OUT" in
        *"stdin: ran 3 of 3 listed harnesses"*) pass "$name" ;;
        *) fail "$name" "no 'ran 3 of 3' line: $STDIN_OUT" ;;
    esac
}

test_system_backend_runs_every_harness_after_a_stdin_reader() {
    run_stdin_suite check-bash-floor-system.sh system
    assert_every_harness_ran "system backend: a harness that reads stdin doesn't stop the ones after it"
}

test_docker_backend_runs_every_harness_after_a_stdin_reader() {
    run_stdin_suite check-bash-floor.sh docker
    assert_every_harness_ran "docker backend: a harness that reads stdin doesn't stop the ones after it"
}

# The count check is the backstop for a path to the list this isolation
# doesn't close. To reach it, this copy has the per-harness redirections
# taken off the harness's command line, so the fixture's first harness drains
# the list from fd 3 again; the suite must then fail and say how far it got.
test_a_suite_that_runs_short_fails() {
    local name="a suite that runs fewer harnesses than it lists fails, naming the gap"
    local copy="$STDIN_REPO/scripts/check-bash-floor-unisolated.sh"

    sed 's#"\$script" </dev/null 3<&-#"$script"#' \
        "$STDIN_REPO/scripts/check-bash-floor-system.sh" >"$copy"
    chmod +x "$copy"
    if cmp -s "$copy" "$STDIN_REPO/scripts/check-bash-floor-system.sh"; then
        fail "$name" "the runner no longer has the line this case edits ('\"\$script\" </dev/null 3<&-'); update the case"
        return
    fi
    run_stdin_suite check-bash-floor-unisolated.sh system
    if [ "$STDIN_RC" -ne 1 ]; then
        fail "$name" "expected exit 1, got $STDIN_RC (marks: $(stdin_marks)): $STDIN_OUT"
        return
    fi
    case "$STDIN_OUT" in
        *"stdin: ran 1 of 3 listed harnesses"*"never ran: scripts/stdin-second.sh scripts/stdin-third.sh"*)
            pass "$name" ;;
        *) fail "$name" "the failure doesn't name the gap: $STDIN_OUT" ;;
    esac
}

# -- a run of several suites names each one's result ---------------------------
#
# macos-floor.yml's folded job runs several suites in one floor call. Every
# suite still runs after one fails, the log has one result line per suite,
# the step summary gets a table of the suites, and under GitHub Actions one
# error annotation names the failed suites, and only those, which
# scripts/macos-floor-verdict.sh reads. One annotation, however many fail:
# GitHub keeps ten error annotations per step.
test_a_run_of_several_suites_names_each_result() {
    local name="a run of several suites names each suite's result in the log, the summary and one annotation naming the failed suites"
    local summary="$STUB_ROOT/several-summary.md"
    rm -f "$STDIN_MARKS" "$summary"
    STDIN_RC=0
    STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE -u SUITE_SLICE_COSTS \
        GITHUB_ACTIONS=true GITHUB_STEP_SUMMARY="$summary" FLOOR_STDIN_MARKS="$STDIN_MARKS" \
        "$STDIN_REPO/scripts/check-bash-floor-system.sh" --backend system failing stdin failing-too </dev/null 2>&1) \
        || STDIN_RC=$?
    if [ "$STDIN_RC" -ne 1 ] || [ "$(stdin_marks)" != "failing reader second third failing-too " ]; then
        fail "$name" "marks: $(stdin_marks) (exit $STDIN_RC): $STDIN_OUT"
        return
    fi
    case "$STDIN_OUT" in
        *"check-bash-floor: suite failing: failed"*"check-bash-floor: suite stdin: passed"*"check-bash-floor: suite failing-too: failed"*) ;;
        *) fail "$name" "no result line per suite: $STDIN_OUT"; return ;;
    esac
    if [ "$(grep -c '^::error' <<<"$STDIN_OUT")" -ne 1 ] \
        || ! grep -qxF "::error title=bash 3.2 floor: failed suites::failing failing-too" <<<"$STDIN_OUT"; then
        fail "$name" "not one annotation naming the failed suites alone: $STDIN_OUT"
        return
    fi
    if ! grep -q '^| failing | failed | [0-9]* |$' "$summary" 2>/dev/null \
        || ! grep -q '^| failing-too | failed | [0-9]* |$' "$summary" \
        || ! grep -q '^| stdin | passed | [0-9]* |$' "$summary"; then
        fail "$name" "the summary has no row per suite: $(cat "$summary" 2>/dev/null)"
        return
    fi
    pass "$name"
}

# A single suite outside GitHub Actions: its result line, no annotation, and
# no table of suites under the harnesses'.
test_one_suite_has_no_suite_table_or_annotation_outside_actions() {
    local name="one failed suite outside GitHub Actions: a result line, no annotation, no suite table"
    local summary="$STUB_ROOT/one-summary.md"
    rm -f "$STDIN_MARKS" "$summary"
    STDIN_RC=0
    STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE -u SUITE_SLICE_COSTS -u GITHUB_ACTIONS \
        GITHUB_STEP_SUMMARY="$summary" FLOOR_STDIN_MARKS="$STDIN_MARKS" \
        "$STDIN_REPO/scripts/check-bash-floor-system.sh" --backend system failing </dev/null 2>&1) \
        || STDIN_RC=$?
    if [ "$STDIN_RC" -eq 1 ] && grep -qF "check-bash-floor: suite failing: failed" <<<"$STDIN_OUT" \
        && ! grep -qF "::error" <<<"$STDIN_OUT" && ! grep -qF "| Suite |" "$summary" 2>/dev/null; then
        pass "$name"
    else
        fail "$name" "exit $STDIN_RC: $STDIN_OUT; summary: $(cat "$summary" 2>/dev/null)"
    fi
}

# -- slicing a suite's harness list ---------------------------------------------
#
# Four harnesses of no stated cost go one to a slice in name order, so slice 2
# of 4 is slice-b.sh, and the harness sees no SUITE_SLICE: a sliced list's
# children never slice again.
test_a_sliced_suite_runs_its_slice_only() {
    local name="SUITE_SLICE=2/4 runs one harness of four, which doesn't see the slice"
    run_slice_suite check-bash-floor-system.sh system slice 2/4
    if [ "$STDIN_RC" -ne 0 ] || [ "$(stdin_marks)" != "b:none " ]; then
        fail "$name" "marks: $(stdin_marks) (exit $STDIN_RC): $STDIN_OUT"
        return
    fi
    case "$STDIN_OUT" in
        *"slice: ran 1 of 1 listed harnesses (slice 2/4 of 4)"*) pass "$name" ;;
        *) fail "$name" "no count line naming the slice: $STDIN_OUT" ;;
    esac
}

test_the_slices_together_run_every_harness_once() {
    local name="the four slices of a list together run every harness once"
    local i all=""
    for i in 1 2 3 4; do
        run_slice_suite check-bash-floor-system.sh system slice "$i/4"
        all="$all$(stdin_marks)"
    done
    if [ "$all" = "a:none b:none c:none d:none " ]; then
        pass "$name"
    else
        fail "$name" "marks: $all"
    fi
}

# `slice: pass` leaves the list whole and the slice in the harness's hands.
test_slice_pass_runs_every_harness_with_the_slice() {
    local name="a list with slice: pass runs every harness, and each sees the slice"
    run_slice_suite check-bash-floor-system.sh system slice-pass 2/4
    if [ "$STDIN_RC" -eq 0 ] && [ "$(stdin_marks)" = "a:2/4 b:2/4 c:2/4 d:2/4 " ]; then
        case "$STDIN_OUT" in
            *"slice-pass: ran 4 of 4 listed harnesses"*) pass "$name"; return ;;
        esac
    fi
    fail "$name" "marks: $(stdin_marks) (exit $STDIN_RC): $STDIN_OUT"
}

# The docker backend hands a passed-through slice to the container explicitly.
test_docker_backend_passes_a_slice_through() {
    local name="docker backend: a slice: pass list hands SUITE_SLICE to the container"
    run_slice_suite check-bash-floor.sh docker slice-pass 2/4
    if [ "$STDIN_RC" -eq 0 ] && run_has "SUITE_SLICE=2/4"; then
        pass "$name"
    else
        fail "$name" "exit $STDIN_RC; docker run args: $(tr '\n' ' ' <"$STUB_ROOT/log.run" 2>/dev/null)"
    fi
}

# With slice-d.sh costing 50 it fills slice 1 alone, and the three others,
# costing 1 each, shift up a slice: slice 2 of 4 becomes slice-a.sh.
test_a_cost_line_moves_a_harness() {
    local name="a cost: line changes which harness lands in which slice"
    run_slice_suite check-bash-floor-system.sh system slice-cost 2/4
    if [ "$STDIN_RC" -eq 0 ] && [ "$(stdin_marks)" = "a:none " ]; then
        pass "$name"
    else
        fail "$name" "marks: $(stdin_marks) (exit $STDIN_RC): $STDIN_OUT"
    fi
}

test_a_malformed_slice_fails_the_suite() {
    local name="a malformed SUITE_SLICE fails the suite, naming the value"
    run_slice_suite check-bash-floor-system.sh system slice 5/4
    if [ "$STDIN_RC" -eq 1 ] && [ -z "$(stdin_marks)" ]; then
        case "$STDIN_OUT" in
            *"SUITE_SLICE=5/4"*) pass "$name"; return ;;
        esac
    fi
    fail "$name" "marks: $(stdin_marks) (exit $STDIN_RC): $STDIN_OUT"
}

# The test unset the slice variables at its top, so a slice exported around a
# fixture run doesn't reach it.
# run_skips_suite <runner> <backend> <CI> <summary>: the skips fixture suite
# with CI as given, output in STDIN_OUT and status in STDIN_RC.
run_skips_suite() {
    rm -f "$STDIN_MARKS" "$4"
    STDIN_RC=0
    STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE -u SUITE_SLICE_COSTS -u GITHUB_ACTIONS \
        PATH="$STUB_BIN:$PATH" STUB_DAEMON=rootless STUB_LOG="$STUB_ROOT/log" STUB_EXEC=1 \
        CI="$3" GITHUB_STEP_SUMMARY="$4" FLOOR_STDIN_MARKS="$STDIN_MARKS" \
        "$STDIN_REPO/scripts/$1" --backend "$2" skips </dev/null 2>&1) || STDIN_RC=$?
}

# A harness that exits 87 after a SUITE-SKIPPED: line, on both backends: with
# CI empty it is reported and the suite passes, with CI=true it fails the
# suite, and a declaration for its list makes it `self-skipped (declared)`.
# The harness after it still runs, and its DISABLED line, written to stderr,
# is counted, since each harness's stderr is merged into the kept output.
test_a_harness_that_skips_itself() {
    local backend runner summary="$STUB_ROOT/skips-summary.md"
    local decl="$STDIN_REPO/scripts/ci/declared-skips.tsv"
    for backend in system docker; do
        runner=check-bash-floor.sh
        [ "$backend" = system ] && runner=check-bash-floor-system.sh
        rm -f "$decl"
        run_skips_suite "$runner" "$backend" "" "$summary"
        if [ "$STDIN_RC" -eq 0 ] && [ "$(stdin_marks)" = "after " ] \
            && grep -qF "check-bash-floor: skips: scripts/skip-one.sh skipped itself (reported, not failed: CI is unset or empty): no docker on this host" <<<"$STDIN_OUT" \
            && grep -qF "check-bash-floor: skips: scripts/after-skip.sh: disabled case-a (#12)" <<<"$STDIN_OUT" \
            && grep -qE '^\| skips: scripts/skip-one.sh \| self-skipped \| [0-9]+ \| 0 \|$' "$summary" \
            && grep -qE '^\| skips: scripts/after-skip.sh \| passed \| [0-9]+ \| 1 \|$' "$summary" \
            && grep -qxF 'self-skipped: skips: scripts/skip-one.sh: no docker on this host' "$summary"; then
            pass "$backend backend, CI empty: a harness that skipped itself is reported, not failed, and the next one runs"
        else
            fail "$backend backend, CI empty: a self-skip" "exit $STDIN_RC, marks $(stdin_marks): $STDIN_OUT; summary: $(cat "$summary" 2>/dev/null)"
        fi
        run_skips_suite "$runner" "$backend" true "$summary"
        if [ "$STDIN_RC" -eq 1 ] \
            && grep -qF "::error title=bash 3.2 floor: skips: scripts/skip-one.sh::scripts/skip-one.sh skipped itself under CI with no declaration: no docker on this host" <<<"$STDIN_OUT"; then
            pass "$backend backend, CI=true: an undeclared self-skip fails the suite"
        else
            fail "$backend backend, CI=true: an undeclared self-skip" "exit $STDIN_RC: $STDIN_OUT"
        fi
        mkdir -p "$STDIN_REPO/scripts/ci"
        printf 'scripts/bash-floor/skips.list\tscripts/skip-one.sh\tno docker\tthe floor image has no docker\n' >"$decl"
        run_skips_suite "$runner" "$backend" true "$summary"
        if [ "$STDIN_RC" -eq 0 ] && grep -qF "skips: scripts/skip-one.sh: self-skipped (declared): no docker on this host" <<<"$STDIN_OUT" \
            && grep -qE '^\| skips: scripts/skip-one.sh \| self-skipped \(declared\) \|' "$summary"; then
            pass "$backend backend, CI=true: a declared self-skip reads self-skipped (declared) and passes"
        else
            fail "$backend backend, CI=true: a declared self-skip" "exit $STDIN_RC: $STDIN_OUT; summary: $(cat "$summary" 2>/dev/null)"
        fi
        printf 'scripts/bash-floor/skips.list\tscripts/skip-one.sh\tno docker\n' >"$decl"
        run_skips_suite "$runner" "$backend" "" "$summary"
        if [ "$STDIN_RC" -eq 2 ] && grep -qF "scripts/ci/declared-skips.tsv:1:" <<<"$STDIN_OUT" && [ -z "$(stdin_marks)" ]; then
            pass "$backend backend: a malformed declaration row exits 2 before any harness runs"
        else
            fail "$backend backend: a malformed declaration row" "exit $STDIN_RC, marks $(stdin_marks): $STDIN_OUT"
        fi
        rm -f "$decl"
    done
}

# A harness that reaches the real gh fails its suite, whatever it exits with,
# and the report names the harness and the call (shirabe#3059). The pretend
# real gh on the caller's PATH records its calls and must never get one.
test_a_harness_that_reaches_gh_fails() {
    local backend runner want name
    mkdir -p "$STUB_ROOT/realgh"
    printf '#!/bin/sh\necho "$*" >>"%s/realgh/calls"\n' "$STUB_ROOT" >"$STUB_ROOT/realgh/gh"
    chmod +x "$STUB_ROOT/realgh/gh"
    : >"$STUB_ROOT/realgh/calls"
    for backend in system docker; do
        name="$backend backend: a harness that calls gh and exits 0 or skips itself fails, naming the call; one with a stand-in passes"
        runner=check-bash-floor.sh
        [ "$backend" = system ] && runner=check-bash-floor-system.sh
        rm -f "$STDIN_MARKS" "$STUB_ROOT/log.run" "$STUB_ROOT/log.build"
        STDIN_RC=0
        STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SUITE_SLICE -u SUITE_SLICE_COSTS -u CI \
            PATH="$STUB_ROOT/realgh:$STUB_BIN:$PATH" GH_TOKEN=t-one GITHUB_TOKEN=t-two \
            STUB_DAEMON=rootless STUB_LOG="$STUB_ROOT/log" STUB_EXEC=1 FLOOR_STDIN_MARKS="$STDIN_MARKS" \
            "$STDIN_REPO/scripts/$runner" --backend "$backend" gh </dev/null 2>&1) || STDIN_RC=$?
        if [ "$STDIN_RC" -eq 1 ] \
            && grep -qF "check-bash-floor: gh: scripts/gh-quiet.sh exited 0 and reached the real gh" <<<"$STDIN_OUT" \
            && grep -qxF "    gh auth status" <<<"$STDIN_OUT" \
            && grep -qF "check-bash-floor: gh: scripts/gh-skips.sh exited 87 and reached the real gh" <<<"$STDIN_OUT" \
            && grep -qxF "    gh api user" <<<"$STDIN_OUT" \
            && ! grep -qF "gh-stands-in.sh exited" <<<"$STDIN_OUT"; then
            pass "$name"
        else
            fail "$name" "exit $STDIN_RC: $STDIN_OUT"
        fi
        # A container sees no variable of the host's that it isn't passed.
        if [ "$backend" = system ]; then
            want="quiet token: "
            name="system backend: a harness starts with no GitHub token"
            if [ "$(stdin_marks)" = "$want" ]; then pass "$name"; else fail "$name" "marks: $(stdin_marks)"; fi
        else
            name="docker backend: no GitHub token is passed to the container, and only the gh record is writable"
            other_mounts=$(awk '/^type=bind/ && !/,readonly$/ && !/,target=\/floor\/gh$/' "$STUB_ROOT/log.run")
            if ! grep -qE 't-one|t-two' "$STUB_ROOT/log.run" && [ -z "$other_mounts" ]; then
                pass "$name"
            else
                fail "$name" "$(cat "$STUB_ROOT/log.run")"
            fi
        fi
    done
    name="no floor harness's call got past the guard"
    if [ ! -s "$STUB_ROOT/realgh/calls" ]; then pass "$name"; else fail "$name" "$(cat "$STUB_ROOT/realgh/calls")"; fi
}

# Without the library the floor still runs, and says it has no guard.
test_no_library_says_no_guard() {
    local name="a checkout without the runners' library runs with no gh guard, and says so"
    run_stubbed "$FIX_MAIN" rootless
    if [ $STUB_RC -eq 0 ] && grep -qF "so no gh guard" <<<"$STUB_OUT"; then
        pass "$name"
    else
        fail "$name" "exit $STUB_RC: $STUB_OUT"
    fi
}

# The static shirabe is the one cargo names, never an old file at the usual
# path, and a build that fails or names nothing exits 2 (shirabe#3058).
test_static_shirabe_is_the_one_cargo_names() {
    local moved="$STUB_ROOT/moved-target" cargo_bin="$STUB_ROOT/cargo-bin" old triple name mode
    triple="$(uname -m)-unknown-linux-musl"
    case "$(uname -m)" in arm64) triple=aarch64-unknown-linux-musl ;; esac
    mkdir -p "$STDIN_REPO/crates/shirabe" "$cargo_bin"
    printf '[package]\nname = "shirabe"\n' >"$STDIN_REPO/crates/shirabe/Cargo.toml"
    old="$STDIN_REPO/target/$triple/release/shirabe"
    mkdir -p "${old%/*}"
    printf '#!/bin/sh\n' >"$old"
    chmod +x "$old"
    cat >"$cargo_bin/cargo" <<'STUB'
#!/bin/sh
echo "cargo $*" >>"$STUB_LOG.cargo"
[ "${CARGO_MODE:-}" != fail ] || exit 101
[ "${CARGO_MODE:-}" != silent ] || exit 0
while [ $# -gt 0 ]; do [ "$1" != --target ] || t=$2; shift; done
dir="$CARGO_TARGET_DIR/$t/release"
mkdir -p "$dir" && printf '#!/bin/sh\n' >"$dir/shirabe" && chmod +x "$dir/shirabe"
printf '{"reason":"compiler-artifact","target":{"name":"shirabe","kind":["bin"]},"fresh":false,"executable":"%s"}\n' "$dir/shirabe"
STUB
    chmod +x "$cargo_bin/cargo"
    for mode in moved fail silent; do
        rm -f "$STUB_ROOT/log.run" "$STUB_ROOT/log.build" "$STUB_ROOT/log.cargo"
        STDIN_RC=0
        STDIN_OUT=$(env -u SHIRABE_FLOOR_REQUIRE_ROOTLESS -u SHIRABE_BIN -u CI \
            PATH="$cargo_bin:$STUB_BIN:$PATH" CARGO_TARGET_DIR="$moved" CARGO_MODE="$mode" \
            STUB_DAEMON=rootless STUB_LOG="$STUB_ROOT/log" \
            "$STDIN_REPO/scripts/check-bash-floor.sh" --backend docker needs </dev/null 2>&1) || STDIN_RC=$?
        if [ "$mode" = moved ]; then
            name="docker backend: with an old static build in target/, the container gets the one cargo names"
            if [ "$STDIN_RC" -eq 0 ] && run_has "type=bind,source=$moved/$triple/release/shirabe,target=/floor/shirabe,readonly" \
                && ! grep -qF "source=$old" "$STUB_ROOT/log.run"; then
                pass "$name"
            else
                fail "$name" "exit $STDIN_RC: $STDIN_OUT; $(cat "$STUB_ROOT/log.run" 2>/dev/null)"
            fi
        else
            name="docker backend: a static build that ends in '$mode' exits 2 with the way on, and runs no harness"
            if [ "$STDIN_RC" -eq 2 ] && grep -qF "rustup target add $triple" <<<"$STDIN_OUT" \
                && grep -qF "check-bash-floor: no static shirabe: " <<<"$STDIN_OUT" && [ ! -e "$STUB_ROOT/log.run" ]; then
                pass "$name"
            else
                fail "$name" "exit $STDIN_RC: $STDIN_OUT"
            fi
        fi
    done
    rm -rf "$STDIN_REPO/target" "$STDIN_REPO/crates"
}

test_an_ambient_slice_does_not_reach_a_fixture_run() {
    local name="an ambient SUITE_SLICE doesn't slice a fixture run"
    (
        export SUITE_SLICE=2/4
        run_stdin_suite check-bash-floor-system.sh system
        [ "$(stdin_marks)" = "reader second third " ] && [ "$STDIN_RC" -eq 0 ]
    ) && pass "$name" || fail "$name" "the fixture run was sliced or failed"
}

echo "Running check-bash-floor.sh tests..."
echo ""

test_canary_passes_under_this_bash
test_canary_fails_on_the_floor
test_floor_run_names_the_version
test_list_names_every_suite
test_registry_scripts_exist
test_machine_readable_registry
test_every_list_names_a_workflow_and_scripts
test_every_macos_workflow_names_its_list
test_list_filter_rule_on_fixtures
test_smoke_list_names_exactly_its_scripts
test_every_floor_call_names_a_list
test_floor_calls_reads_every_suite
test_suite_name_is_not_a_path
test_unknown_suite_is_refused
test_no_suite_is_refused
test_unreachable_floor_is_not_reported_as_a_suite_failure
test_unknown_backend_is_refused
test_system_backend_refuses_a_newer_bin_bash
test_rootful_daemon_runs_as_the_invoking_user
test_require_rootless_refuses_a_rootful_daemon
test_require_rootless_accepts_a_rootless_daemon
test_unreachable_daemon_exits_2
test_rootless_container_shape
test_linked_worktree_mounts_its_git_directory
test_relative_gitdir_link_resolves
test_unresolvable_git_file_is_refused
test_git_file_without_gitdir_is_refused
test_broken_commondir_is_refused
test_real_container_reads_a_worktree_and_cannot_write_it
test_image_recipe
test_a_build_that_fails_once_is_tried_again
test_a_build_that_never_works_exits_2
test_a_stopped_run_ends_its_container
test_a_stopped_run_leaves_other_containers
test_a_container_that_cannot_be_ended_is_named
test_a_run_stopped_before_its_container_exists
test_a_run_stopped_twice_still_ends_its_container
test_a_client_that_dies_alone_takes_its_container
test_a_run_that_ends_normally_ends_no_container
test_system_backend_runs_every_harness_after_a_stdin_reader
test_docker_backend_runs_every_harness_after_a_stdin_reader
test_a_suite_that_runs_short_fails
test_a_run_of_several_suites_names_each_result
test_one_suite_has_no_suite_table_or_annotation_outside_actions
test_a_sliced_suite_runs_its_slice_only
test_the_slices_together_run_every_harness_once
test_slice_pass_runs_every_harness_with_the_slice
test_docker_backend_passes_a_slice_through
test_a_cost_line_moves_a_harness
test_a_malformed_slice_fails_the_suite
test_an_ambient_slice_does_not_reach_a_fixture_run
test_a_harness_that_skips_itself
test_a_harness_that_reaches_gh_fails
test_no_library_says_no_guard
test_static_shirabe_is_the_one_cargo_names

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"

[ "$FAIL_COUNT" -eq 0 ]
