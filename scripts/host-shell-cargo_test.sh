#!/usr/bin/env bash
#
# host-shell-cargo_test.sh - run the Rust tests that drive the host's shell
#
# A handful of the workspace's Rust tests run a real shell rather than Rust
# alone: they commit through the installed git pre-commit hook, or run the
# rule registry's shell reader. Their names start with host_shell_, which is
# how scripts/ci/build-and-test.list splits them from the rest of
# `cargo test --workspace`. Hosted CI runs them on Linux only, so this suite
# runs them on the macOS floor (scripts/bash-floor/hooks.list), where the
# shell they reach is bash 3.2.
#
# The filter matches by substring, so a test renamed out of it would drop
# out silently. The suite counts what passed and fails unless it is exactly
# EXPECTED; adding or renaming a host_shell_ test means updating the number.
#
# Usage: bash scripts/host-shell-cargo_test.sh
#
# Needs cargo and the toolchain rust-toolchain.toml pins. Exits non-zero when
# cargo fails, when a test fails, or when the count of passing tests differs.

set -uo pipefail

EXPECTED=5

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if ! command -v cargo >/dev/null 2>&1; then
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
if [ "$passed" -ne "$EXPECTED" ]; then
    echo "FAIL: $passed host_shell_ test(s) passed, expected exactly $EXPECTED" >&2
    exit 1
fi

echo "PASS: $passed host_shell_ tests passed"
exit 0
