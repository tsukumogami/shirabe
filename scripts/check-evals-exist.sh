#!/usr/bin/env bash
# check-evals-exist.sh - CI check: every skill has an evals.json, with a script
# case in it or an exemption from one
#
# Usage: scripts/check-evals-exist.sh
# Exit code: 0 when every skill has an evals.json with at least 1 eval and none
#            is uncovered, 1 if any skill's file is missing or empty or any
#            skill is uncovered
#
# A skill is covered when its evals.json holds at least one `"grader":
# "script"` case, the only kind scripts/lib/script-cases.py runs. A
# `"grader": "description"` case describes a behaviour and never runs, so it
# never counts as coverage. A skill with no script case passes only with an
# exemption the runner accepts, a `script_case_exemption` in its evals.json
# giving the reason. The runner (`script-cases.py --coverage`) makes the call and
# writes the line, so this check and an eval run can't disagree.
#
# Skills with disable-model-invocation: true are exempt (reference-only
# skills like private-content, public-content).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_DIR="$(cd "$SCRIPT_DIR/../skills" && pwd)"

missing=()
exempt=()
passing=()
uncovered=()
no_case=()

# check_coverage <skill>: file the runner's line under uncovered or no_case (a
# script_case_exemption; `exempt` holds the skills a model can't invoke).
# Anything but its 0 or 1, a runner that is missing among them, fails too.
check_coverage() {
  local line rc=0
  line=$(python3 -I "$SCRIPT_DIR/lib/script-cases.py" --coverage "$1" 2>&1) || rc=$?
  if [ "$rc" -ne 0 ]; then
    uncovered+=("$line")
  elif [ "$line" != "covered: $1" ]; then
    no_case+=("$line")
  fi
}

for skill_dir in "$SKILLS_DIR"/*/; do
  name=$(basename "$skill_dir")
  skill_md="$skill_dir/SKILL.md"

  if [ ! -f "$skill_md" ]; then
    continue
  fi

  evals_file="$skill_dir/evals/evals.json"
  # "<entries> <script cases>", or "0 0" for a missing file or one that
  # doesn't parse.
  counts=$(python3 -I -c '
import json, sys
evals = json.load(open(sys.argv[1])).get("evals", [])
script = sum(1 for c in evals if isinstance(c, dict) and c.get("grader") == "script")
print(len(evals), script)
' "$evals_file" 2>/dev/null || echo "0 0")
  count=${counts% *}
  script=${counts#* }

  # A skill with disable-model-invocation: true needs no evals.json; one
  # that keeps a file all the same is still named when no script case is in it.
  if grep -q "disable-model-invocation: true" "$skill_md" 2>/dev/null; then
    exempt+=("$name")
    if [ "$count" -gt 0 ]; then
      check_coverage "$name"
    fi
    continue
  fi

  if [ "$count" -eq 0 ]; then
    missing+=("$name")
    continue
  fi
  passing+=("$name ($count evals, $script script)")
  check_coverage "$name"
done

echo "=== Skill Eval Check ==="
echo ""

if [ ${#passing[@]} -gt 0 ]; then
  echo "Passing:"
  for s in "${passing[@]}"; do
    echo "  + $s"
  done
fi

if [ ${#exempt[@]} -gt 0 ]; then
  echo ""
  echo "Exempt (disable-model-invocation):"
  for s in "${exempt[@]}"; do
    echo "  ~ $s"
  done
fi

if [ ${#no_case[@]} -gt 0 ]; then
  echo ""
  echo "No script case, and exempt from one:"
  for s in "${no_case[@]}"; do
    echo "  ~ $s"
  done
fi

if [ ${#uncovered[@]} -gt 0 ]; then
  echo ""
  for s in "${uncovered[@]}"; do
    echo "$s"
  done
fi

if [ ${#missing[@]} -gt 0 ]; then
  echo ""
  echo "MISSING EVALS:"
  for s in "${missing[@]}"; do
    echo "  ! $s -- needs skills/$s/evals/evals.json with at least 1 eval"
  done
  echo ""
  echo "Every user-invocable skill must have at least 1 eval scenario."
  echo "See AGENTS.md for the eval structure."
  exit 1
fi

echo ""
if [ ${#uncovered[@]} -gt 0 ]; then
  echo "All skills have evals; ${#uncovered[@]} have neither a script case nor an accepted exemption."
  echo "See AGENTS.md (Eval Requirement)."
  exit 1
fi
echo "All skills have evals, and every one has a script case or an exemption."
exit 0
