#!/usr/bin/env bash
#
# host-shell-cargo_test.sh - run the Rust tests that drive the host's shell
#
# A handful of the workspace's Rust tests run a real shell rather than Rust
# alone: they commit through the installed git pre-commit hook, or run the
# rule registry's shell reader. Their names start with host_shell_, which is
# how scripts/ci/build-and-test.list splits them from the rest of
# `cargo test --workspace`. Pull requests run them on Linux only. On macOS,
# where the shell they reach is bash 3.2, check-rust-tests-macos.yml runs them
# when a push to main touches its paths, and this suite runs them daily on the
# macOS floor (scripts/bash-floor/hooks.list), whatever changed.
#
# The filter matches by substring, so a filter that matches nothing would
# pass having run nothing. The suite counts what passed and fails when it is
# zero. It doesn't hold the count to a fixed number, so adding a host_shell_
# test needs no edit here.
#
# Usage: bash scripts/host-shell-cargo_test.sh
#
# Needs cargo and the toolchain rust-toolchain.toml pins. Exits non-zero when
# cargo is missing or fails, when a test fails, or when no test passed. In check-bash-floor.sh's docker container, which has only a
# stub cargo, it skips itself through suite_skip (exit 87).

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# scripts/check-bash-floor.sh's docker backend mounts its own files under
# /floor: the shirabe it built at /floor/shirabe (exported as SHIRABE_BIN) and
# a stub cargo at /floor/bin/cargo that answers only `cargo build`. The
# container has no Rust toolchain, so these tests can't run there; that
# backend's run skips, and every other run without a real cargo fails.
FLOOR_STUB_CARGO=/floor/bin/cargo
FLOOR_STUB_MARK='# Stub written by scripts/check-bash-floor.sh. See write_cargo_stub there.'

cargo_path=$(command -v cargo 2>/dev/null) || cargo_path=""
if [ "$cargo_path" = "$FLOOR_STUB_CARGO" ] && [ -f "$cargo_path" ] \
    && grep -qxF "$FLOOR_STUB_MARK" "$cargo_path"; then
    suite_skip "cargo is check-bash-floor.sh's docker stub, and the floor container has no Rust toolchain; the macOS floor runs these tests on the system backend"
fi
if [ -z "$cargo_path" ]; then
    if [ "${SHIRABE_BIN:-}" = /floor/shirabe ] && [ -d /floor/bin ]; then
        suite_skip "no cargo in check-bash-floor.sh's docker container, which has no Rust toolchain"
    fi
    echo "FAIL: cargo is not on PATH; this suite needs the Rust toolchain" >&2
    exit 1
fi

LOG_DIR=$(mktemp -d) || { echo "FAIL: could not create a temporary directory" >&2; exit 1; }
trap 'rm -rf "$LOG_DIR"' EXIT
LOG="$LOG_DIR/cargo-test.log"

cd "$REPO_ROOT" || { echo "FAIL: could not enter $REPO_ROOT" >&2; exit 1; }

cargo test --workspace -- host_shell_ 2>&1 | tee "$LOG"
status=${PIPESTATUS[0]}

if [ "$status" -ne 0 ]; then
    echo "FAIL: cargo test --workspace -- host_shell_ exited $status" >&2
    exit "$status"
fi

# One `test result:` line per test binary; most report 0 passed, since the
# filter leaves them nothing to run.
passed=$(awk '/^test result:/ { for (i = 1; i < NF; i++) if ($(i + 1) ~ /^passed;?$/) n += $i } END { print n + 0 }' "$LOG")
failed=$(awk '/^test result:/ { for (i = 1; i < NF; i++) if ($(i + 1) ~ /^failed;?$/) n += $i } END { print n + 0 }' "$LOG")

if [ "$failed" -ne 0 ]; then
    echo "FAIL: $failed host_shell_ test(s) failed" >&2
    exit 1
fi
if [ "$passed" -eq 0 ]; then
    echo "FAIL: no host_shell_ test ran; the filter matched nothing" >&2
    exit 1
fi

echo "PASS: $passed host_shell_ tests passed"
exit 0
