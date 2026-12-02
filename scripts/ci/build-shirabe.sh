#!/usr/bin/env bash
#
# build-shirabe.sh - build the shirabe binary a check runs
#
# The "Build shirabe" step several workflows carry, as one script a unit can
# name in its `setup`. It builds the release binary and leaves it at
# target/release/shirabe, where the scripts under scripts/ci/ look for it. The
# steps it replaces also copied the binary to a directory on PATH
# (/usr/local/bin, or the runner's temporary directory); this one writes
# nothing outside the tree.
#
# Usage:
#   scripts/ci/build-shirabe.sh
#
# Exit codes: the exit status of `cargo build`.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

exec cargo build --release --bin shirabe
