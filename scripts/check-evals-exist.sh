#!/usr/bin/env bash
# check-evals-exist.sh - CI check: every skill has an evals.json, and the ones
# no script case covers are named
#
# Usage: scripts/check-evals-exist.sh
# Exit code: 0 when every skill has an evals.json with at least 1 eval (with or
#            without uncovered warnings), 1 if any skill's file is missing or
#            empty
#
# A skill is covered when its evals.json holds at least one `"grader":
# "script"` case, the only kind scripts/lib/script-cases.py runs. A
# `"grader": "description"` case describes a behaviour and never runs, so it
# never counts as coverage. Each skill with no script case gets
# `warning: uncovered: <skill>` and the check still passes: there is no list of
# known-uncovered skills to keep in step, the warning is the record.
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
    if [ "$count" -gt 0 ] && [ "$script" -eq 0 ]; then
      uncovered+=("$name")
    fi
    continue
  fi

  if [ "$count" -eq 0 ]; then
    missing+=("$name")
    continue
  fi
  passing+=("$name ($count evals, $script script)")
  if [ "$script" -eq 0 ]; then
    uncovered+=("$name")
  fi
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

if [ ${#uncovered[@]} -gt 0 ]; then
  echo ""
  for s in "${uncovered[@]}"; do
    echo "warning: uncovered: $s"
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
  echo "All skills have evals; ${#uncovered[@]} have no script case."
else
  echo "All skills have evals, and every one has a script case."
fi
exit 0
