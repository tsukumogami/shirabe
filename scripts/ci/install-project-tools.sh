#!/usr/bin/env bash
#
# install-project-tools.sh - install the tools .tsuku.toml names
#
# The "Install project tools" step several workflows carry (`tsuku install
# -y` with telemetry off), as one script a unit can name in its `setup`. The
# tools land under ${TSUKU_HOME:-$HOME/.tsuku}, which the scripts under
# scripts/ci/ put ahead of PATH. tsuku itself is not installed here: it is on
# PATH already, from the workflow's setup action or the workstation.
#
# Usage:
#   scripts/ci/install-project-tools.sh
#
# Exit codes:
#   2 - tsuku is not on PATH
#   otherwise, the exit status of `tsuku install`
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

command -v tsuku >/dev/null 2>&1 || { echo "install-project-tools: tsuku is not on PATH" >&2; exit 2; }
TSUKU_TELEMETRY=0 exec tsuku install -y
