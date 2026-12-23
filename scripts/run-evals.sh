#!/usr/bin/env bash
# run-evals.sh - Run skill evals: the script-graded cases
#
# A skill's evals live at skills/<name>/evals/evals.json. A case with
# `"grader": "script"` is script-graded: it names a command in `run`, and
# scripts/lib/script-cases.py checks that command against its containment
# rules, runs it in a closed environment and grades it by its exit. A case
# with `"grader": "description"` describes a behaviour in prose and never
# runs. This script parses its arguments and hands the selection to
# script-cases.py, whose header has the rules, the output and the summary
# schema. Nothing here starts `claude` or any model, whatever the
# environment holds.
#
# Usage:
#   scripts/run-evals.sh                     Run every skill's script cases (as --all)
#   scripts/run-evals.sh <skill-name>        Run one skill's script cases
#   scripts/run-evals.sh --all               Run every skill's script cases
#   scripts/run-evals.sh --list              List skills with evals
#   scripts/run-evals.sh --help              Print the usage
#   scripts/run-evals.sh --withhold <rule key> ...
#                                            Ablation mode (below)
#
# Options (combine with a selection):
#   --scenario <a,b,...>  Run only the named cases from that skill's suite
#   --summary-out <file>  Write a script-cases-summary/v1 JSON summary (see
#                         scripts/lib/script-cases.py)
#   --runs <N>, --release-subset, --no-baseline
#                         Accepted and ignored: a script case runs once
#
# A selection that runs no script case (a skill with only descriptions, or a
# --scenario that matches none) prints `no case ran: <skill>: <why>`. A skill
# with no script case is uncovered, whatever was selected: the run prints
# `UNCOVERED <skill>: <why>` and exits 1, unless the skill's evals.json
# declares an exemption script-cases.py accepts, which it prints with its
# reason (`exempt: <skill>: <reason>`).
#
# A run needs python3, git (script-cases.py checks a case's script is
# tracked) and whatever its cases' scripts need (koto, for the hand-off
# checks). --list needs python3 only. Every path runs on macOS /bin/bash 3.2.
#
# Exit codes (a selection's are script-cases.py's):
#   0  Every script case run passed, or the selection ran none, and no skill
#      is uncovered; --list
#   1  A script case failed or was refused, a skill is uncovered, a usage error in the arguments
#      this script reads, or --help
#   2  A usage error script-cases.py caught, a file it could not read or
#      write, or no shirabe for the cases (a SHIRABE_BIN that isn't an
#      executable, or shirabe's source tree with no build it can make)
#   3  A missing prerequisite (python3, git)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# RUN_EVALS_SKILLS_DIR is test-only: it points --list at a throwaway suite.
SKILLS_DIR="${RUN_EVALS_SKILLS_DIR:-$REPO_ROOT/skills}"

# ---------------------------------------------------------------------------
# Ablation mode
#
# `--withhold <rule key>` anywhere in the arguments measures what withholding
# one instruction section does, instead of running a suite: the arguments go
# unchanged to scripts/ablation/ablation.py run, which runs its own sessions
# and grades them with scripts, sharing nothing below this block. Without the
# flag nothing here runs and the runner takes its usual path.
# Method: docs/measurement/offload-ablation/README.md.
# ---------------------------------------------------------------------------
for arg in "$@"; do
  case "$arg" in
    --withhold|--withhold=*)
      command -v python3 >/dev/null 2>&1 || { echo "Error: python3 not found"; exit 3; }
      exec python3 "$SCRIPT_DIR/ablation/ablation.py" run "$@" ;;
  esac
done

usage() {
  echo "Usage: $0 [--scenario <a,b,...>] [--summary-out <file>] [<skill-name> | --all]"
  echo "       $0 --withhold <rule key> [--case <file>] [--runs <N>] <skill-name>   (ablation mode)"
  echo "       $0 --list | --help"
  echo ""
  echo "  (no skill name)    Run every skill's script cases (as --all)"
  echo "  <skill-name>       Run one skill's script cases"
  echo "  --all              Run every skill's script cases"
  echo "  --list             List skills that have evals"
  echo ""
  echo "  --scenario <a,b,...>  Restrict the run to the named cases, by 'name' in evals.json"
  echo "  --summary-out <file>  Write a script-cases-summary/v1 JSON summary of the skills run"
  echo "  --runs, --release-subset, --no-baseline  Accepted and ignored: a script case runs once"
  echo ""
  echo "  Description cases never run; a skill with no script case and no exemption exits 1."
  exit 1
}

list_skills_with_evals() {
  local found=0 skill_dir name count
  for skill_dir in "$SKILLS_DIR"/*/; do
    [ -f "$skill_dir/evals/evals.json" ] || continue
    name=$(basename "$skill_dir")
    count=$(python3 -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["evals"]))' \
      "$skill_dir/evals/evals.json" 2>/dev/null || echo "?")
    echo "  $name ($count evals)"
    found=$((found + 1))
  done
  if [ "$found" -eq 0 ]; then
    echo "  (no skills have evals)"
  fi
}

# ---------------------------------------------------------------------------
# Selection
#
# A run selects a skill, --all, or nothing (which means --all), and goes to
# scripts/lib/script-cases.py. --summary-out goes through, --scenario filters
# the skill's cases by name, and --runs, --release-subset and --no-baseline
# are accepted and ignored: a script case runs once.
# ---------------------------------------------------------------------------
sc_target=""
sc_extra=""
sc_scenario=""
sc_summary=""
sc_have_scenario=0
sc_have_summary=0
while [ $# -gt 0 ]; do
  case "$1" in
    --scenario|--runs|--summary-out)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "Error: $1 needs a value"; exit 1; }
      case "$1" in
        --scenario) sc_scenario="$2"; sc_have_scenario=1 ;;
        --summary-out) sc_summary="$2"; sc_have_summary=1 ;;
      esac
      shift 2
      continue
      ;;
    --scenario=*) sc_scenario="${1#--scenario=}"; sc_have_scenario=1 ;;
    --summary-out=*)
      sc_summary="${1#--summary-out=}"
      [ -n "$sc_summary" ] || { echo "Error: --summary-out needs a file"; exit 1; }
      sc_have_summary=1
      ;;
    --runs=*|--release-subset|--no-baseline) ;;
    *)
      if [ -z "$sc_target" ]; then
        sc_target="$1"
      else
        sc_extra="$1"
      fi
      ;;
  esac
  shift
done
case "$sc_target" in
  --help|-h)
    usage
    ;;
  --list)
    command -v python3 >/dev/null 2>&1 || { echo "Error: python3 not found"; exit 3; }
    echo "Skills with evals:"
    list_skills_with_evals
    exit 0
    ;;
  --all) ;;
  -*)
    echo "Error: unknown option '$sc_target'"
    echo "Usage: $0 [--scenario <a,b,...>] [--summary-out <file>] [<skill-name> | --all]"
    echo "       $0 --list | --help"
    exit 1
    ;;
esac
if [ -n "$sc_extra" ]; then
  echo "Error: name one skill, or --all; got an extra argument '$sc_extra'"
  exit 1
fi
[ -n "$sc_target" ] || sc_target="--all"
if [ "$sc_target" = "--all" ] && [ "$sc_have_scenario" -eq 1 ]; then
  echo "Error: --scenario names cases in one suite; use it with a skill name, not --all"
  exit 1
fi
command -v python3 >/dev/null 2>&1 || { echo "Error: python3 not found"; exit 3; }
sc_cmd=(python3 "$SCRIPT_DIR/lib/script-cases.py" "$sc_target")
if [ "$sc_have_scenario" -eq 1 ]; then
  sc_cmd+=(--scenario "$sc_scenario")
fi
if [ "$sc_have_summary" -eq 1 ]; then
  sc_cmd+=(--summary-out "$sc_summary")
fi
exec "${sc_cmd[@]}"
