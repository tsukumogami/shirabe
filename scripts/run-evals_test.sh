#!/usr/bin/env bash
# run-evals_test.sh -- test harness for scripts/run-evals.sh: the session
# classifier the graded path used, and the script-case runner every selection
# now goes to (scripts/lib/script-cases.py), with the changed-since-tag list.
#
# Usage: bash scripts/run-evals_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# No model is called. A failing stub claude (scripts/run-evals/fixtures/bin/
# claude) is put first on PATH; it records every call in $STUB_CLAUDE_RECORD
# and exits non-zero, so the runner cases can show it was never started. The
# runner cases run a temporary copy of the tree that is its own git
# repository, holding the runner, a throwaway fixture skill and the tracked
# fixture scripts under scripts/cases/ its cases name, so nothing is written
# into this checkout.
#
# Four groups:
#   classifier cases run scripts/lib/classify-eval-session.py against the
#   fixture transcripts directly;
#   runner cases run scripts/run-evals.sh end to end: the fixture skill in the
#   copy, and /deliver's hand-off case on this tree and on a mutated copy
#   (those need koto, which check-handoff.sh compiles the templates with);
#   selection cases run --list-changed against a throwaway repository;
#   dispatch cases check .github/workflows/run-evals.yml as text and run its
#   `Run evals` block under /bin/bash: on the fixture copy, on each input it
#   must refuse, and on this tree for /deliver (koto again), along with the
#   runner's argument lists under /bin/bash.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

# The cases set these themselves; a value from the caller's shell would change
# what the runner does.
unset EVAL_MODEL STUB_CLAUDE_RECORD RUN_EVALS_REPO_ROOT RUN_EVALS_SKILLS_DIR SHIRABE_BIN

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
RUNNER="$SCRIPT_DIR/run-evals.sh"
CLASSIFY="$SCRIPT_DIR/lib/classify-eval-session.py"
FIXTURES="$SCRIPT_DIR/run-evals/fixtures"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/run-evals-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

RC=0
OUT=""

# -- classifier -------------------------------------------------------------

classify() { # classify <command> <transcript> [<requested-mode>]
  RC=0
  OUT=$(python3 "$CLASSIFY" "$@" 2>&1) || RC=$?
}

field() { # field <name> -- read one field of the last verdict JSON in OUT
  printf '%s' "$OUT" | python3 -c "import json,sys; print(json.load(sys.stdin)[sys.argv[1]])" "$1"
}

# The six fixtures are real captures (see each file's header). The inline
# transcripts further down are hand-written, and only for shapes no real run
# has produced here: an ExitPlanMode, a denial with no denial record.

classify verdict "$FIXTURES/plan-mode.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = not_executed ] \
  && [ "$(field permission_mode)" = plan ] \
  && [ "$(field executing_calls_ran)" = 2 ]; then
  pass "real plan-mode session: not_executed although its read-only command and plan-file Write ran"
else
  fail "plan-mode transcript (rc=$RC): $OUT"
fi

classify verdict "$FIXTURES/all-denied.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = not_executed ] \
  && [ "$(field executing_calls)" = 3 ] && [ "$(field permission_denials)" = 3 ] \
  && [ "$(field executing_calls_ran)" = 0 ]; then
  pass "real all-denied session: three calls, three denials, not_executed"
else
  fail "all-denied transcript (rc=$RC): $OUT"
fi

classify verdict "$FIXTURES/all-failed.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = executed ] \
  && [ "$(field executing_calls_ran)" = 2 ] && [ "$(field permission_denials)" = 0 ]; then
  pass "real session whose every command exited nonzero: executed (exit 2 territory, not 4)"
else
  fail "all-failed transcript (rc=$RC): $OUT"
fi

classify verdict "$FIXTURES/executed.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = executed ] \
  && [ "$(field permission_mode)" = acceptEdits ] \
  && [ "$(field executing_calls_ran)" = 2 ]; then
  pass "real graded run: a subagent's Write and the parent's Bash both count; later inits ignored"
else
  fail "executed transcript (rc=$RC): $OUT"
fi

classify verdict "$FIXTURES/executed.jsonl"
if grep -q "^I ran iteration 2" <<<"$(field result_text)"; then
  pass "real graded run: the final message is the last of its three result messages"
else
  fail "executed transcript final message: $(field result_text)"
fi

cat > "$T/exit-plan-then-stop.jsonl" <<'EOF'
{"type":"system","subtype":"init","permissionMode":"acceptEdits"}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_e1","name":"Bash","input":{"command":"ls"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_e1","type":"tool_result","content":"a","is_error":false}]},"parent_tool_use_id":null}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_e2","name":"ExitPlanMode","input":{"plan":"p"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_e2","type":"tool_result","content":"not approved","is_error":true}]},"parent_tool_use_id":null}
{"type":"result","subtype":"success","result":"stopped","permission_denials":[]}
EOF
classify verdict "$T/exit-plan-then-stop.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = not_executed ] && [ "$(field exit_plan_mode)" = True ]; then
  pass "ExitPlanMode outside plan mode with nothing run after it: not_executed"
else
  fail "exit-plan-then-stop (rc=$RC): $OUT"
fi

cat > "$T/exit-plan-then-run.jsonl" <<'EOF'
{"type":"system","subtype":"init","permissionMode":"acceptEdits"}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_r1","name":"ExitPlanMode","input":{"plan":"p"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_r1","type":"tool_result","content":"ok","is_error":false}]},"parent_tool_use_id":null}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_r2","name":"Bash","input":{"command":"python3 grade.py"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_r2","type":"tool_result","content":"Exit code 1","is_error":true}]},"parent_tool_use_id":null}
{"type":"result","subtype":"success","result":"ran","permission_denials":[]}
EOF
classify verdict "$T/exit-plan-then-run.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = executed ]; then
  pass "ExitPlanMode outside plan mode followed by a command that ran: executed"
else
  fail "exit-plan-then-run (rc=$RC): $OUT"
fi

# Cut short before any denial record: the tool-result text is the fallback.
cat > "$T/denied-text-only.jsonl" <<'EOF'
{"type":"system","subtype":"init","permissionMode":"acceptEdits"}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_t1","name":"Bash","input":{"command":"gh pr list"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_t1","type":"tool_result","content":"This command requires approval","is_error":true}]},"parent_tool_use_id":null}
EOF
classify verdict "$T/denied-text-only.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = not_executed ] && [ "$(field permission_denials)" = 1 ]; then
  pass "a denial with no denial record is recognised by its text"
else
  fail "denied-text-only (rc=$RC): $OUT"
fi

# A session with background agents ends each turn with its own result message.
# A denial recorded in an earlier one still counts, and the final message is
# the last one.
cat > "$T/multi-result.jsonl" <<'EOF'
{"type":"system","subtype":"init","permissionMode":"acceptEdits"}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_m1","name":"Bash","input":{"command":"gh pr list"}}]},"parent_tool_use_id":null}
{"type":"user","message":{"content":[{"tool_use_id":"toolu_m1","type":"tool_result","content":"denied"}]},"parent_tool_use_id":null}
{"type":"result","subtype":"success","result":"first turn","permission_denials":[{"tool_name":"Bash","tool_use_id":"toolu_m1"}],"parent_tool_use_id":null}
{"type":"result","subtype":"success","result":"final turn","permission_denials":[],"parent_tool_use_id":null}
EOF
classify verdict "$T/multi-result.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = not_executed ] \
  && [ "$(field permission_denials)" = 1 ] && [ "$(field result_text)" = "final turn" ]; then
  pass "several result messages: every denial counts, the last message is the final one"
else
  fail "several result messages (rc=$RC): $OUT"
fi

: > "$T/empty.jsonl"
classify verdict "$T/empty.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = unknown ]; then
  pass "empty transcript: unknown, not a claim either way"
else
  fail "empty transcript (rc=$RC): $OUT"
fi

classify report "$FIXTURES/plan-mode.jsonl" acceptEdits
if [ "$RC" -eq 4 ] \
  && grep -q "NESTED SESSION DID NOT EXECUTE" <<<"$OUT" \
  && grep -q "Permission mode in effect: plan" <<<"$OUT" \
  && grep -q "Permission mode requested: acceptEdits" <<<"$OUT"; then
  pass "report on plan-mode: exit 4, named failure, mode in effect and mode requested"
else
  fail "report on plan-mode (rc=$RC): $OUT"
fi

classify report "$FIXTURES/executed.jsonl" acceptEdits
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then
  pass "report on executed: exit 0, silent"
else
  fail "report on executed (rc=$RC): $OUT"
fi

classify report "$FIXTURES/executed.jsonl" dontAsk
if [ "$RC" -eq 0 ] && grep -q "ran in permission mode acceptEdits, not the dontAsk" <<<"$OUT"; then
  pass "report on executed in another mode: exit 0, with a note naming both modes"
else
  fail "report on a mode mismatch (rc=$RC): $OUT"
fi

# The session ended while its with-skill agent still ran: it executed, so the
# exit stays 0, but the stopped agent is named with its status, and the one
# that completed is not.
classify verdict "$FIXTURES/agent-stopped.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = executed ] && [ "$(field agents_launched)" = 2 ] \
  && [ "$(field unfinished_agents)" = "[{'description': 'With-skill execute eval run', 'status': 'stopped'}]" ]; then
  pass "real stopped-agent session: two agents launched, only the stopped one is listed, with its status"
else
  fail "agent-stopped verdict (rc=$RC): $OUT"
fi
classify report "$FIXTURES/agent-stopped.jsonl" acceptEdits
if [ "$RC" -eq 0 ] && grep -q "EVAL AGENT DID NOT FINISH" <<<"$OUT" \
  && grep -q "Did not finish: With-skill execute eval run (status: stopped)" <<<"$OUT" \
  && ! grep -q "Did not finish: Baseline" <<<"$OUT"; then
  pass "report on a stopped agent: exit 0, named failure, the stopped agent and its status"
else
  fail "report on a stopped agent (rc=$RC): $OUT"
fi
# A session that ran its agents in the foreground and waited: both complete,
# none is listed, and the report says nothing.
classify verdict "$FIXTURES/agents-foreground.jsonl"
if [ "$RC" -eq 0 ] && [ "$(field verdict)" = executed ] && [ "$(field agents_launched)" = 2 ] \
  && [ "$(field unfinished_agents)" = "[]" ]; then
  pass "real foreground session: two agents launched, none listed as unfinished"
else
  fail "agents-foreground verdict (rc=$RC): $OUT"
fi
classify report "$FIXTURES/agents-foreground.jsonl" acceptEdits
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then
  pass "report on a foreground session: exit 0, silent"
else
  fail "report on a foreground session (rc=$RC): $OUT"
fi
# unfinished, for a run where some scenarios graded: the unfinished agents
# alone, never the did-not-execute claim, and nothing when all completed.
classify unfinished "$FIXTURES/agent-stopped.jsonl"
if [ "$RC" -eq 0 ] && grep -q "Did not finish: With-skill execute eval run (status: stopped)" <<<"$OUT" \
  && ! grep -q "DID NOT EXECUTE" <<<"$OUT"; then
  pass "unfinished on a stopped agent: exit 0, the agent and its status only"
else
  fail "unfinished on a stopped agent (rc=$RC): $OUT"
fi
classify unfinished "$FIXTURES/agents-foreground.jsonl"
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then
  pass "unfinished on a foreground session: exit 0, silent"
else
  fail "unfinished on a foreground session (rc=$RC): $OUT"
fi

classify report "$T/missing.jsonl" acceptEdits
if [ "$RC" -eq 2 ] && ! grep -q "NESTED SESSION DID NOT EXECUTE" <<<"$OUT"; then
  pass "report on a missing transcript: exit 2, no not-executed claim"
else
  fail "report on a missing transcript (rc=$RC): $OUT"
fi

classify result-text "$FIXTURES/plan-mode.jsonl"
if [ "$RC" -eq 0 ] && grep -q "started in plan mode" <<<"$OUT"; then
  pass "result-text prints the session's final message"
else
  fail "result-text (rc=$RC): $OUT"
fi

# -- runner -----------------------------------------------------------------

# The failing claude stub records every call here; every run below must leave
# it empty.
RECORD="$T/claude-record"
: > "$RECORD"
record_empty() { [ ! -s "$RECORD" ]; }

# has <needle>: OUT contains the text (no pipe, so no early-exit race).
has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }

# The fixture tree: its own git repository, so the runner's tracked-file rule
# reads the fixture's index, not this checkout's.
TREE="$T/tree"
git_in() { # git_in <dir> <git args...>
  local dir="$1"
  shift
  git -C "$dir" -c user.email=test@example.invalid -c user.name=test "$@" >/dev/null
}
mkdir -p "$TREE/scripts/cases" "$TREE/skills/fx/evals" "$TREE/skills/two/evals" "$TREE/skills/deliver" \
  "$TREE/skills/desc/evals"
cp "$RUNNER" "$REPO_ROOT/scripts/check-handoff.sh" "$TREE/scripts/"
cp -R "$SCRIPT_DIR/lib" "$TREE/scripts/lib"
echo "# deliver" > "$TREE/skills/deliver/SKILL.md"
echo "# fx" > "$TREE/skills/fx/SKILL.md"
echo "# two" > "$TREE/skills/two/SKILL.md"
echo "# desc" > "$TREE/skills/desc/SKILL.md"

case_script() { # case_script <path under the tree> <body>
  printf '#!/bin/sh\n%s\n' "$2" > "$TREE/$1"
  chmod +x "$TREE/$1"
}
case_script scripts/cases/pass.sh 'echo "fixture pass"'
case_script scripts/cases/fail.sh 'echo "fixture failure: the hand-off word drifted"; exit 1'
# marker.sh <word>: leaves ran-<word> in the tree, so a case that should
# never have run shows it did.
case_script scripts/cases/marker.sh ': > "$PWD/ran-$1"'
case_script scripts/release-eval-check.sh ': > "$PWD/ran-release"'
case_script scripts/cases/env.sh 'env > "$PWD/case-env"'
case_script scripts/cases/sleeper.sh 'sleep 300 &
echo $! > "$PWD/child-pid"
sleep 300'
case_script scripts/cases/lines.sh 'i=1
while [ "$i" -le 500 ]; do
  if [ "$i" -eq 400 ]; then printf "line %d \033[31mred\033[0m\n" "$i"; else printf "line %d\n" "$i"; fi
  i=$((i + 1))
done
exit 1'
ln -s marker.sh "$TREE/scripts/cases/link.sh"

cat > "$TREE/skills/fx/evals/evals.json" <<'EOF'
{"skill_name": "fx", "evals": [
  {"id": 1, "name": "pass-case", "grader": "script", "handoff": "fx", "run": "scripts/cases/pass.sh"},
  {"id": 2, "name": "fail-case", "grader": "script", "handoff": "fx", "run": "scripts/cases/fail.sh"},
  {"id": 3, "name": "graded-case", "prompt": "do it", "expectations": ["it is done"],
   "run": "scripts/cases/marker.sh graded"},
  {"id": 4, "name": "no-grader-case", "run": "scripts/cases/marker.sh nograder"},
  {"id": 5, "name": "unknown-grader-case", "grader": "scripted", "run": "scripts/cases/marker.sh scripted"},
  {"id": 6, "name": "untracked-script", "grader": "script", "handoff": "fx", "run": "scripts/cases/untracked.sh"},
  {"id": 7, "name": "symlinked-script", "grader": "script", "handoff": "fx", "run": "scripts/cases/link.sh symlink"},
  {"id": 8, "name": "release-script", "grader": "script", "handoff": "fx", "run": "scripts/release-eval-check.sh"},
  {"id": 9, "name": "traversal-script", "grader": "script", "handoff": "fx", "run": "scripts/cases/../release-eval-check.sh"},
  {"id": 10, "name": "dotdot-arg", "grader": "script", "handoff": "fx", "run": "scripts/cases/marker.sh .."},
  {"id": 11, "name": "option-arg", "grader": "script", "handoff": "fx", "run": "scripts/cases/marker.sh --all"},
  {"id": 12, "name": "semicolon-arg", "grader": "script", "handoff": "fx", "run": "scripts/cases/marker.sh deliver;id"},
  {"id": 13, "name": "no-such-skill", "grader": "script", "handoff": "fx", "run": "scripts/check-handoff.sh deliver nosuchskill"},
  {"id": 14, "name": "shell-syntax", "grader": "script", "handoff": "fx",
   "run": "scripts/cases/marker.sh $(touch pwned) | touch pwned2 > pwned3"},
  {"id": 15, "name": "env-case", "grader": "script", "handoff": "fx", "run": "scripts/cases/env.sh"},
  {"id": 16, "name": "timeout-case", "grader": "script", "handoff": "fx", "run": "scripts/cases/sleeper.sh", "timeout": 2},
  {"id": 17, "name": "long-output", "grader": "script", "handoff": "fx", "run": "scripts/cases/lines.sh"}
]}
EOF
cat > "$TREE/skills/two/evals/evals.json" <<'EOF'
{"skill_name": "two", "evals": [
  {"id": 1, "name": "two-pass", "grader": "script", "handoff": "two", "run": "scripts/cases/pass.sh"},
  {"id": 2, "name": "two-fail", "grader": "script", "handoff": "two", "run": "scripts/cases/fail.sh"}
]}
EOF
# desc: only description cases, one carrying a run that must never execute.
cat > "$TREE/skills/desc/evals/evals.json" <<'EOF'
{"skill_name": "desc", "evals": [
  {"grader": "description", "id": 1, "name": "described-one", "prompt": "do it", "expectations": ["it is done"]},
  {"grader": "description", "id": 2, "name": "described-two", "prompt": "do it", "expectations": ["it is done"],
   "run": "scripts/cases/marker.sh described"}
]}
EOF
git_in "$TREE" init -q
git_in "$TREE" add -A
git_in "$TREE" commit -q -m fixture
# Present on disk, never added: the untracked-script case.
case_script scripts/cases/untracked.sh ': > "$PWD/ran-untracked"'

# run_tree <runner args...>: the fixture tree's runner, with the failing stub
# first on PATH and the billing and credential variables a caller might hold
# set; sets OUT and RC.
run_tree() {
  RC=0
  OUT=$(cd "$T" && env ANTHROPIC_API_KEY=sk-test ANTHROPIC_AUTH_TOKEN=tok-test \
    ANTHROPIC_BASE_URL=https://example.invalid CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 \
    GH_TOKEN=secret-token GITHUB_TOKEN=secret-token SSH_AUTH_SOCK="$T/agent.sock" \
    STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" \
    bash "$TREE/scripts/run-evals.sh" "$@" 2>&1) || RC=$?
}

# sfield <summary> <skill> <python expression over the skill's entry `e`>
sfield() {
  python3 -c "
import json, sys
d = json.load(open(sys.argv[1]))
assert d['schema'] == 'script-cases-summary/v1', d['schema']
e = d['skills'][sys.argv[2]]
print(eval(sys.argv[3]))
" "$1" "$2" "$3" 2>&1
}

SUM="$T/summary.json"
run_tree fx --summary-out "$SUM"
FX_OUT="$OUT"

if [ "$RC" -eq 1 ] && has "PASS 1 pass-case" && has "PASS 15 env-case" \
  && has "FAIL 2 fail-case: exited 1" && has "    fixture failure: the hand-off word drifted" \
  && has "script cases: 2 of 14 passed"; then
  pass "runner: script cases run, a failing one is named with its output, 2 of 14 passed, exit 1"
else
  fail "runner fixture run (rc=$RC): $OUT"
fi

if has "REFUSED 3 graded-case: graded cases don't run" \
  && has "REFUSED 4 no-grader-case: graded cases don't run" \
  && has "REFUSED 5 unknown-grader-case: graded cases don't run" \
  && [ ! -e "$TREE/ran-graded" ] && [ ! -e "$TREE/ran-nograder" ] && [ ! -e "$TREE/ran-scripted" ]; then
  pass "runner: a graded case, one with no grader and one with an unknown grader are refused and their run never executes"
else
  fail "runner refusals of non-script cases: $(ls "$TREE" | tr '\n' ' ') -- $OUT"
fi

if record_empty; then
  pass "runner: with ANTHROPIC_*/CLAUDE_CODE_USE_* set, the failing claude stub was never started"
else
  fail "runner started claude: $(cat "$RECORD")"
fi

# refused_case <id> <name> <rule text> [<marker that must not exist>]
refused_case() {
  local id="$1" name="$2" rule="$3" marker="${4:-}"
  if has "FAIL $id $name: refused: " && has "$rule" \
    && { [ -z "$marker" ] || [ ! -e "$TREE/$marker" ]; }; then
    pass "containment: $name refused before running, naming the rule ($rule)"
  else
    fail "containment $name: want [$rule]; marker=${marker:-none} exists=$([ -n "$marker" ] && [ -e "$TREE/$marker" ] && echo yes || echo no) -- $OUT"
  fi
}
refused_case 6 untracked-script "'scripts/cases/untracked.sh' is not tracked by git" ran-untracked
refused_case 7 symlinked-script "'scripts/cases/link.sh' resolves through a symlink" ran-symlink
refused_case 8 release-script "'scripts/release-eval-check.sh' is not scripts/check-handoff.sh or under scripts/cases/" ran-release
refused_case 9 traversal-script "'scripts/release-eval-check.sh' is not scripts/check-handoff.sh or under scripts/cases/" ran-release
refused_case 10 dotdot-arg "the argument '..' does not match [A-Za-z0-9][A-Za-z0-9._-]*" ran-..
refused_case 11 option-arg "the argument '--all' does not match" ran---all
refused_case 12 semicolon-arg "the argument 'deliver;id' does not match" "ran-deliver;id"
refused_case 13 no-such-skill "the skill argument 'nosuchskill' names no directory under skills/"
refused_case 14 shell-syntax "the argument '\$(touch' does not match"
if [ ! -e "$TREE/pwned" ] && [ ! -e "$TREE/pwned2" ] && [ ! -e "$TREE/pwned3" ] \
  && [ ! -e "$T/pwned" ] && [ ! -e "$T/pwned2" ] && [ ! -e "$T/pwned3" ]; then
  pass "containment: \$(...), | and > in run never act as shell syntax"
else
  fail "containment: shell syntax in run acted: $(ls "$TREE" "$T" | tr '\n' ' ')"
fi

ENV_FILE="$TREE/case-env"
env_has() { grep -q "^$1=" "$ENV_FILE"; }
env_keys=$(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$ENV_FILE" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')
case_home=$(sed -n 's/^HOME=//p' "$ENV_FILE" 2>/dev/null)
extra_keys=""
for key in $env_keys; do
  case "$key" in PATH|LANG|TMPDIR|HOME|KOTO_HOME|PWD|OLDPWD|SHLVL|_) ;; *) extra_keys="$extra_keys $key" ;; esac
done
if [ -f "$ENV_FILE" ] && ! env_has ANTHROPIC_API_KEY && ! env_has GH_TOKEN && ! env_has GITHUB_TOKEN \
  && ! env_has SSH_AUTH_SOCK && ! env_has ANTHROPIC_AUTH_TOKEN && ! env_has CLAUDE_CODE_USE_BEDROCK \
  && [ -z "$extra_keys" ] && env_has KOTO_HOME && env_has TMPDIR \
  && [ -n "$case_home" ] && [ "$case_home" != "$HOME" ]; then
  pass "environment: only PATH, LANG, TMPDIR, a fresh HOME and KOTO_HOME reach a case; no token or billing variable"
else
  fail "environment: keys [$env_keys] extra [$extra_keys] HOME [$case_home] caller HOME [$HOME]"
fi
if [ -n "$case_home" ] && [ ! -e "$case_home" ]; then
  pass "environment: the case's temporary HOME is removed after it runs"
else
  fail "environment: the case's HOME [$case_home] is still there"
fi

child=$(cat "$TREE/child-pid" 2>/dev/null)
if has "FAIL 16 timeout-case: timed out after 2s" && [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null; then
  pass "timeout: a case past its shortened timeout fails as timed out, and its background child is gone"
else
  fail "timeout: child=[$child] alive=$([ -n "$child" ] && kill -0 "$child" 2>/dev/null && echo yes || echo no) -- $OUT"
  [ -n "$child" ] && kill -9 "$child" 2>/dev/null
fi

esc=$(printf '\033')
if has "FAIL 17 long-output: exited 1" && has "    line 301
" && has "    line 500
" && ! has "    line 300
" && ! has "$esc" && has "    line 400 red"; then
  pass "output: a failing case's reason is its last 200 lines (301 to 500) with the escape byte stripped"
else
  fail "output truncation: $OUT"
fi
if [ "$(sfield "$SUM" fx "len(e['cases'][-1]['reason'].splitlines())")" = 201 ] \
  && [ "$(sfield "$SUM" fx "chr(27) in json.dumps(e)")" = False ]; then
  pass "output: the summary's reason is the status line and the same 200 lines, with no escape byte"
else
  fail "summary reason: $(sfield "$SUM" fx "e['cases'][-1]['reason'][:200]")"
fi

if [ "$(sfield "$SUM" fx "e['cases_run'], e['cases_passed'], e['assertions']['passed'], e['assertions']['graded']")" = "(14, 2, 2, 14)" ] \
  && [ "$(sfield "$SUM" fx "[c['id'] for c in e['refused']]")" = "[3, 4, 5]" ] \
  && [ "$(sfield "$SUM" fx "e['scenario_set'].startswith('sha256:') and len(e['scenario_set']) == 71")" = True ]; then
  pass "summary: cases run and passed, assertions, refused cases and scenario_set for the fixture skill"
else
  fail "summary fixture: $(head -c 600 "$SUM" 2>/dev/null)"
fi

SUM2="$T/summary-two.json"
run_tree two --summary-out "$SUM2"
if [ "$RC" -eq 1 ] && has "script cases: 1 of 2 passed" \
  && [ "$(sfield "$SUM2" two "e['assertions']['passed'], e['assertions']['graded'], e['pass_rate']")" = "(1, 2, 0.5)" ] \
  && [ "$(sfield "$SUM2" two "[(c['name'], c['verdict']) for c in e['cases']]")" = "[('two-pass', 'pass'), ('two-fail', 'fail')]" ]; then
  pass "summary: two script cases, one failing: assertions 1 of 2, pass rate 0.5, one pass and one fail verdict, exit 1"
else
  fail "summary two (rc=$RC): $(cat "$SUM2" 2>/dev/null) -- $OUT"
fi

SUM3="$T/summary-desc.json"
run_tree desc --summary-out "$SUM3"
if [ "$RC" -eq 0 ] && has "DESCRIBED 1 described-one" && has "DESCRIBED 2 described-two" \
  && has "no case ran: desc: only description cases" \
  && ! has "script cases:" && ! has "REFUSED" && [ ! -e "$TREE/ran-described" ] \
  && [ "$(sfield "$SUM3" desc "e['cases_run'], e['cases'], e['refused'], e['uncovered']")" = "(0, [], [], True)" ]; then
  pass "runner: a skill with only description cases says no case ran, naming it and why, runs nothing and exits 0"
else
  fail "description-only skill (rc=$RC): $OUT"
fi

run_tree --scenario described-two desc
if [ "$RC" -eq 0 ] && has "DESCRIBED 2 described-two" && ! has "described-one" \
  && has "no case ran: desc: the selection holds only description cases" \
  && ! has "script cases:" && [ ! -e "$TREE/ran-described" ]; then
  pass "runner: a --scenario selection of description cases says no case ran, naming the skill and why, and exits 0"
else
  fail "--scenario of description cases (rc=$RC): $OUT"
fi

run_tree --scenario graded-case,no-grader-case fx
if [ "$RC" -eq 0 ] && has "REFUSED 3 graded-case" && has "REFUSED 4 no-grader-case" \
  && has "no case ran: fx: no script case in the selection (0 description, 2 refused)" \
  && [ ! -e "$TREE/ran-graded" ] && [ ! -e "$TREE/ran-nograder" ]; then
  pass "runner: a selection of refused cases says no case ran, naming the skill and why, and exits 0"
else
  fail "--scenario of refused cases (rc=$RC): $OUT"
fi

run_tree --scenario pass-case --runs 3 --release-subset --no-baseline fx
if [ "$RC" -eq 0 ] && has "PASS 1 pass-case" && has "script cases: 1 of 1 passed" && ! has "REFUSED"; then
  pass "options: --scenario narrows to the named case; --runs, --release-subset and --no-baseline are ignored"
else
  fail "options (rc=$RC): $OUT"
fi

run_tree
if [ "$RC" -eq 1 ] && has "== fx" && has "== two" && has "script cases: 3 of 16 passed" \
  && has "warning: uncovered: desc" && ! has "warning: uncovered: fx" && ! has "no case ran:"; then
  pass "default: no skill name runs every skill's script cases, as --all, and warns that desc is uncovered"
else
  fail "default run (rc=$RC): $OUT"
fi

run_tree --prep-only fx
if [ "$RC" -eq 3 ] && has "--prep-only prepares a model-graded run" && [ ! -d "$TREE/skills/fx/evals/workspace" ]; then
  pass "--prep-only is refused with exit 3 and prepares nothing"
else
  fail "--prep-only (rc=$RC): $OUT"
fi

run_tree --bogus fx
if [ "$RC" -eq 1 ] && has "unknown option '--bogus'"; then
  pass "an unknown option is a usage error, exit 1"
else
  fail "unknown option (rc=$RC): $OUT"
fi

run_tree --list
if [ "$RC" -eq 0 ] && has "Skills with evals:" && has "  fx (17 evals)" && has "  two (2 evals)"; then
  pass "--list keeps its behaviour"
else
  fail "--list (rc=$RC): $OUT"
fi

if record_empty; then
  pass "runner: no run in this group started claude"
else
  fail "runner started claude: $(cat "$RECORD")"
fi

# -- a cloud store in the caller's shell --------------------------------------

# A shell that exports koto's cloud settings and starts the runner must not
# send a case's koto sessions to that bucket. The runner hands a case only
# PATH, LANG, TMPDIR, a fresh HOME and KOTO_HOME (scripts/lib/script-cases.py),
# so the settings never reach the case's koto. Shown here with a listener on a
# local port as the endpoint: a case runs the real koto (init and a tick) with
# the cloud backend, the bucket, the endpoint and both credential pairs
# exported in the runner's shell, and no request reaches the listener.
REAL_KOTO=$(command -v koto 2>/dev/null || true)
if [ -z "$REAL_KOTO" ]; then
  pass "cloud settings in the runner's shell: not checked, koto isn't on PATH"
else
  mkdir -p "$TREE/skills/cloud/evals"
  case_script scripts/cases/koto-run.sh 'd=$(mktemp -d) || exit 1
printf -- "---\nname: probe\nversion: \"1.0\"\ndescription: Two states.\ninitial_state: work\nstates:\n  work:\n    transitions:\n      - target: done\n  done:\n    terminal: true\n---\n\n## work\n\nWork.\n\n## done\n\nDone.\n" > "$d/probe.md"
cd "$d" && git init -q . || exit 1
koto init cloud-probe --template "$d/probe.md" || exit 1
koto next cloud-probe --no-cleanup || exit 1
echo "koto ran"'
  cat > "$TREE/skills/cloud/evals/evals.json" <<'EOF'
{"skill_name": "cloud", "evals": [
  {"id": 1, "name": "koto-under-cloud-shell", "grader": "script", "handoff": "cloud", "run": "scripts/cases/koto-run.sh"}
]}
EOF
  # Only this case's paths: the tree keeps an untracked script on purpose.
  git_in "$TREE" add skills/cloud scripts/cases/koto-run.sh
  git_in "$TREE" commit -q -m "cloud fixture"
  LISTEN_LOG="$T/listener.log"
  : > "$LISTEN_LOG"
  python3 -I -c '
import socket, sys, threading
log = sys.argv[1]
s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(16)
print(s.getsockname()[1], flush=True)
while True:
    c, _ = s.accept()
    with open(log, "a") as f:
        f.write("request\n")
    try:
        c.recv(4096)
        c.sendall(b"HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\n\r\n")
    finally:
        c.close()
' "$LISTEN_LOG" > "$T/listener.port" 2>/dev/null &
  LISTENER=$!
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$T/listener.port" ] && break
    sleep 0.1
  done
  PORT=$(head -n 1 "$T/listener.port" 2>/dev/null)
  if [ -z "$PORT" ]; then
    fail "cloud settings in the runner's shell: the local listener didn't start"
  else
    ( export KOTO_SESSION_BACKEND=cloud KOTO_SESSION_CLOUD_BUCKET=fixture-bucket \
        KOTO_SESSION_CLOUD_ENDPOINT="http://127.0.0.1:$PORT" KOTO_SESSION_CLOUD_REGION=us-east-1 \
        KOTO_SESSION_CLOUD_ACCESS_KEY=fixture-key KOTO_SESSION_CLOUD_SECRET_KEY=fixture-secret \
        AWS_ACCESS_KEY_ID=fixture-key AWS_SECRET_ACCESS_KEY=fixture-secret \
        AWS_ENDPOINT_URL="http://127.0.0.1:$PORT"
      run_tree cloud
      printf '%s\n' "$RC" > "$T/cloud.rc"; printf '%s\n' "$OUT" > "$T/cloud.out" )
    RC=$(cat "$T/cloud.rc"); OUT=$(cat "$T/cloud.out")
    if [ "$RC" -eq 0 ] && has "PASS 1 koto-under-cloud-shell"; then
      pass "cloud settings in the runner's shell: the case's koto runs"
    else
      fail "cloud settings in the runner's shell: the case's koto runs (rc=$RC): $OUT"
    fi
    if [ ! -s "$LISTEN_LOG" ]; then
      pass "cloud settings in the runner's shell: no request reaches the exported endpoint"
    else
      fail "cloud settings in the runner's shell: $(wc -l < "$LISTEN_LOG" | tr -d ' ') request(s) reached the exported endpoint"
    fi
  fi
  kill "$LISTENER" 2>/dev/null; wait "$LISTENER" 2>/dev/null
  # Later sections count every skill in the tree; take this one back out.
  git_in "$TREE" rm -r -q skills/cloud scripts/cases/koto-run.sh
  git_in "$TREE" commit -q -m "drop cloud fixture"
fi

# -- the shirabe a case runs --------------------------------------------------

# A tree that is shirabe's source (crates/shirabe/Cargo.toml) hands its cases
# its own build as SHIRABE_BIN, never the shirabe that happens to be on PATH:
# a release checkout with no build ran the installed release against cases
# written for the tree's code (shirabe#2709). The stub shirabe first on PATH
# fails, the tree's "build" passes, and the case runs whichever it is given.
SRC="$T/src"
SB="$T/sb-bin"
CARGO_RECORD="$T/cargo-record"
mkdir -p "$SRC/scripts/cases" "$SRC/skills/sb/evals" "$SRC/crates/shirabe/src" "$SB"
cp -R "$SCRIPT_DIR/lib" "$SRC/scripts/lib"
echo "# sb" > "$SRC/skills/sb/SKILL.md"
printf '[package]\nname = "shirabe"\n' > "$SRC/crates/shirabe/Cargo.toml"
echo 'fn main() {}' > "$SRC/crates/shirabe/src/main.rs"
printf '[workspace]\nmembers = ["crates/shirabe"]\n' > "$SRC/Cargo.toml"
: > "$SRC/Cargo.lock"
printf '#!/bin/sh\n"${SHIRABE_BIN:-shirabe}" version\n' > "$SRC/scripts/cases/which-shirabe.sh"
chmod +x "$SRC/scripts/cases/which-shirabe.sh"
cat > "$SRC/skills/sb/evals/evals.json" <<'EOF'
{"skill_name": "sb", "evals": [
  {"id": 1, "name": "which-shirabe", "grader": "script", "handoff": "sb", "run": "scripts/cases/which-shirabe.sh"}
]}
EOF
printf '#!/bin/sh\necho "the shirabe on PATH ran"\nexit 1\n' > "$SB/shirabe"
# The stub cargo records its arguments and "builds" a passing shirabe, or
# fails when CARGO_STUB_FAIL is set.
cat > "$SB/cargo" <<EOF
#!/bin/sh
echo "\$*" >> "$CARGO_RECORD"
[ -z "\${CARGO_STUB_FAIL:-}" ] || { echo "error: the stub build failed"; exit 101; }
mkdir -p target/release
printf '#!/bin/sh\necho "the tree build ran"\n' > target/release/shirabe
chmod +x target/release/shirabe
EOF
chmod +x "$SB/shirabe" "$SB/cargo"
git_in "$SRC" init -q
git_in "$SRC" add -A
git_in "$SRC" commit -q -m fixture
# Every source file older than any build made below.
find "$SRC/crates" "$SRC/Cargo.toml" "$SRC/Cargo.lock" -type f -exec touch -t 202001010000 {} +

# run_src [VAR=value...]: the source tree's runner on its one case, the stubs
# first on PATH and no SHIRABE_BIN unless given; sets OUT and RC.
run_src() {
  RC=0
  : > "$CARGO_RECORD"
  OUT=$(cd "$T" && env -u SHIRABE_BIN PATH="$SB:$PATH" TMPDIR="$T" "$@" \
    python3 "$SRC/scripts/lib/script-cases.py" sb 2>&1) || RC=$?
}
tree_build() {
  mkdir -p "$SRC/target/release"
  printf '#!/bin/sh\necho "the tree build ran"\n' > "$SRC/target/release/shirabe"
  chmod +x "$SRC/target/release/shirabe"
}

tree_build
run_src
if [ "$RC" -eq 0 ] && has "PASS 1 which-shirabe" && has "/src/target/release/shirabe (the tree's build)" \
  && [ ! -s "$CARGO_RECORD" ]; then
  pass "shirabe: a fresh tree build reaches the case as SHIRABE_BIN, not the failing shirabe on PATH, and nothing is rebuilt"
else
  fail "shirabe, fresh tree build (rc=$RC, cargo [$(cat "$CARGO_RECORD")]): $OUT"
fi

rm -rf "$SRC/target"
run_src
if [ "$RC" -eq 0 ] && has "PASS 1 which-shirabe" && has "(a build of the tree)" \
  && [ "$(cat "$CARGO_RECORD")" = "build --release --locked -p shirabe" ]; then
  pass "shirabe: with no tree build, the runner builds one (cargo build --release --locked -p shirabe) and the case runs it"
else
  fail "shirabe, no tree build (rc=$RC, cargo [$(cat "$CARGO_RECORD")]): $OUT"
fi

tree_build
touch -t 202001010000 "$SRC/target/release/shirabe"
touch "$SRC/crates/shirabe/src/main.rs"
run_src
if [ "$RC" -eq 0 ] && has "(a build of the tree)" && [ -s "$CARGO_RECORD" ]; then
  pass "shirabe: a tree build older than a source file is rebuilt before the cases run"
else
  fail "shirabe, stale tree build (rc=$RC, cargo [$(cat "$CARGO_RECORD")]): $OUT"
fi

printf '#!/bin/sh\necho "the caller shirabe ran"\n' > "$T/caller-shirabe"
chmod +x "$T/caller-shirabe"
run_src SHIRABE_BIN="$T/caller-shirabe"
if [ "$RC" -eq 0 ] && has "/caller-shirabe (SHIRABE_BIN)" && [ ! -s "$CARGO_RECORD" ]; then
  pass "shirabe: the caller's SHIRABE_BIN is used, not the tree's build"
else
  fail "shirabe, caller SHIRABE_BIN (rc=$RC): $OUT"
fi

# A relative SHIRABE_BIN names a file from the caller's directory ($T), not
# from the repository root the cases run in, so it is made absolute first.
run_src SHIRABE_BIN=caller-shirabe
if [ "$RC" -eq 0 ] && has "PASS 1 which-shirabe" && has "/caller-shirabe (SHIRABE_BIN)" \
  && ! has "shirabe for the cases: caller-shirabe"; then
  pass "shirabe: a relative SHIRABE_BIN is made absolute from the caller's directory and reaches the case"
else
  fail "shirabe, relative SHIRABE_BIN (rc=$RC): $OUT"
fi

rm -rf "$SRC/target"
run_src CARGO_STUB_FAIL=1
if [ "$RC" -eq 2 ] && has "error: the stub build failed" && has "refused: the build of shirabe from this tree failed" \
  && ! has "the shirabe on PATH ran" && ! has "which-shirabe"; then
  pass "shirabe: a failed build is shown and the runner refuses with exit 2 before any case runs, never falling back to PATH"
else
  fail "shirabe, failed build (rc=$RC): $OUT"
fi

# No cargo: a PATH holding only what the runner needs and the failing stub.
NOCARGO="$T/nocargo-bin"
mkdir -p "$NOCARGO"
ln -s "$(command -v python3)" "$NOCARGO/python3"
ln -s "$(command -v git)" "$NOCARGO/git"
ln -s "$SB/shirabe" "$NOCARGO/shirabe"
rm -rf "$SRC/target"
run_src PATH="$NOCARGO"
if [ "$RC" -eq 2 ] && has "refused: this tree is shirabe's source" && has "cargo is not on PATH" \
  && ! has "the shirabe on PATH ran" && ! has "which-shirabe"; then
  pass "shirabe: with no current build and no cargo, the runner refuses with exit 2 before any case runs"
else
  fail "shirabe, no cargo (rc=$RC): $OUT"
fi

tree_build
run_src SHIRABE_BIN="$T/no-such-shirabe"
if [ "$RC" -eq 2 ] && has "refused: SHIRABE_BIN is set to " && has "/no-such-shirabe, which is not an executable file" \
  && ! has "which-shirabe"; then
  pass "shirabe: a SHIRABE_BIN that isn't an executable file is refused with exit 2, not dropped for the tree's build"
else
  fail "shirabe, bad SHIRABE_BIN (rc=$RC): $OUT"
fi

printf '#!/bin/sh\necho "the caller shirabe ran"\n' > "$T/noexec-shirabe"
chmod -x "$T/noexec-shirabe"
run_src SHIRABE_BIN="$T/noexec-shirabe"
if [ "$RC" -eq 2 ] && has "refused: SHIRABE_BIN is set to " && has "/noexec-shirabe, which is not an executable file" \
  && ! has "which-shirabe"; then
  pass "shirabe: a SHIRABE_BIN naming a file without the execute bit is refused with exit 2"
else
  fail "shirabe, non-executable SHIRABE_BIN (rc=$RC): $OUT"
fi

# A tree that isn't shirabe's source gets no SHIRABE_BIN: its case finds
# shirabe on PATH, here the failing stub, and no build is attempted.
rm -rf "$SRC/target"
mv "$SRC/crates/shirabe/Cargo.toml" "$T/shirabe-Cargo.toml"
run_src
mv "$T/shirabe-Cargo.toml" "$SRC/crates/shirabe/Cargo.toml"
if [ "$RC" -eq 1 ] && has "the shirabe on PATH ran" && ! has "shirabe for the cases" && [ ! -s "$CARGO_RECORD" ]; then
  pass "shirabe: a tree that isn't shirabe's source passes no SHIRABE_BIN and builds nothing"
else
  fail "shirabe, not a source tree (rc=$RC, cargo [$(cat "$CARGO_RECORD")]): $OUT"
fi

# -- /deliver's hand-off case -----------------------------------------------

if ! command -v koto >/dev/null; then
  fail "koto is not on PATH: /deliver's hand-off case compiles its templates with koto, so it was not checked"
else
  run_real() { # run_real <PATH> [VAR=value...] -- this tree's runner on deliver
    local path="$1"
    shift
    RC=0
    OUT=$(cd "$T" && env "$@" STUB_CLAUDE_RECORD="$RECORD" PATH="$path" TMPDIR="$T" \
      /bin/bash "$RUNNER" deliver 2>&1) || RC=$?
  }
  run_real "$FIXTURES/bin:$PATH"
  PLAIN_OUT="$OUT"
  refused_all=yes
  i=1
  while [ "$i" -le 33 ]; do
    case "$OUT" in *"DESCRIBED $i "*) ;; *) refused_all="no ($i)" ;; esac
    i=$((i + 1))
  done
  if [ "$RC" -eq 0 ] && has "PASS 34 handoff-execute-contract" && has "PASS 35 handoff-scope-contract" \
    && has "script cases: 2 of 2 passed" && [ "$refused_all" = yes ] && record_empty; then
    pass "deliver on /bin/bash: cases 34 and 35 pass, cases 1 to 33 are listed as descriptions, 2 of 2 passed, exit 0, no claude call"
  else
    fail "deliver (rc=$RC, described all: $refused_all): $OUT"
  fi

  run_real "$FIXTURES/bin:$PATH" ANTHROPIC_API_KEY=sk-test ANTHROPIC_AUTH_TOKEN=tok-test \
    ANTHROPIC_BASE_URL=https://example.invalid CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1
  if [ "$RC" -eq 0 ] && [ "$OUT" = "$PLAIN_OUT" ] && record_empty; then
    pass "deliver with every billing variable set: the same output and exit, no claude call"
  else
    fail "deliver with billing variables (rc=$RC): $OUT"
  fi

  # No claude anywhere on PATH: python3, git and koto, and the system tools.
  NOCLAUDE="$T/noclaude-bin"
  mkdir -p "$NOCLAUDE"
  for tool in python3 git koto; do
    ln -s "$(command -v "$tool")" "$NOCLAUDE/$tool"
  done
  if PATH="$NOCLAUDE:/usr/bin:/bin" command -v claude >/dev/null; then
    fail "a claude in /usr/bin or /bin: the no-claude run cannot be made"
  else
    run_real "$NOCLAUDE:/usr/bin:/bin"
    if [ "$RC" -eq 0 ] && has "PASS 34 handoff-execute-contract" && ! has "claude CLI not found"; then
      pass "deliver with no claude on PATH exits 0, not 3"
    else
      fail "deliver with no claude (rc=$RC): $OUT"
    fi
  fi

  # A copy of the tree that is its own repository, with the word on the edge
  # into execute.md's merged state renamed: the case fails through the harness
  # and through the runner directly. Only the files the contract check reads
  # are copied, so case 35 fails too, on the route suites and the attach the
  # copy leaves out.
  MT="$T/mutated"
  mkdir -p "$MT/scripts/lib" "$MT/skills/deliver/evals" "$MT/skills/execute" "$MT/skills/work-on"
  cp "$RUNNER" "$REPO_ROOT/scripts/check-handoff.sh" "$REPO_ROOT/scripts/check-handoff.results.tsv" "$MT/scripts/"
  cp "$SCRIPT_DIR/lib/script-cases.py" "$SCRIPT_DIR/lib/check-handoff.py" "$SCRIPT_DIR/lib/koto-test-guard.sh" \
    "$MT/scripts/lib/"
  cp "$REPO_ROOT/skills/deliver/SKILL.md" "$MT/skills/deliver/"
  cp "$REPO_ROOT/skills/deliver/evals/evals.json" "$MT/skills/deliver/evals/"
  cp -R "$REPO_ROOT/skills/deliver/koto-templates" "$MT/skills/deliver/"
  cp "$REPO_ROOT/skills/execute/SKILL.md" "$MT/skills/execute/"
  cp -R "$REPO_ROOT/skills/execute/koto-templates" "$MT/skills/execute/"
  cp -R "$REPO_ROOT/skills/work-on/koto-templates" "$MT/skills/work-on/"
  sed 's/^\(          \)outcome: merged$/\1outcome: landed/' "$REPO_ROOT/skills/execute/koto-templates/execute.md" \
    > "$MT/skills/execute/koto-templates/execute.md"
  git_in "$MT" init -q
  git_in "$MT" add -A
  RC=0
  OUT=$(cd "$T" && STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" \
    /bin/bash "$MT/scripts/run-evals.sh" deliver 2>&1) || RC=$?
  if [ "$RC" -eq 1 ] && has "FAIL 34 handoff-execute-contract: exited 1" && has "outcome word 'landed'" \
    && has "doesn't expect it" && has "script cases: 0 of 2 passed" && record_empty; then
    pass "deliver on a copy with merged renamed to landed: case 34 fails naming landed, 0 of 2 passed, exit 1"
  else
    fail "deliver on the mutated copy (rc=$RC): $OUT"
  fi
  RC=0
  OUT=$(cd "$T" && python3 "$MT/scripts/lib/script-cases.py" deliver 2>&1) || RC=$?
  if [ "$RC" -eq 1 ] && has "outcome word 'landed'" && has "script cases: 0 of 2 passed"; then
    pass "script-cases.py on the mutated copy runs the copy's own cases and fails case 34, exit 1"
  else
    fail "script-cases.py on the mutated copy (rc=$RC): $OUT"
  fi
  rm -rf "$MT"
fi

# -- changed-since-tag selection --------------------------------------------

# A throwaway repository with its own tags. RUN_EVALS_REPO_ROOT points git at
# it and RUN_EVALS_SKILLS_DIR at its skills/, so the selection never reads
# this checkout's history. --list-changed keeps its behaviour: it prints the
# selection and runs nothing.
REPO="$T/repo"
mkdir -p "$REPO"
git_in "$REPO" init -q
make_skill() { # make_skill <name> -- a skill with one graded scenario
  mkdir -p "$REPO/skills/$1/evals"
  echo "# $1" > "$REPO/skills/$1/SKILL.md"
  printf '{"skill_name": "%s", "evals": [{"id": 1, "name": "%s-scenario", "prompt": "p", "expected_output": "o", "files": [], "expectations": ["stub criterion"]}]}\n' "$1" "$1" \
    > "$REPO/skills/$1/evals/evals.json"
}
make_skill alpha
make_skill beta
make_skill gamma
mkdir -p "$REPO/skills/noevals"
echo "# no evals" > "$REPO/skills/noevals/SKILL.md"
echo "notes" > "$REPO/skills/gamma/notes.md"
git_in "$REPO" add -A
git_in "$REPO" commit -q -m init

run_select() { # run_select <runner args...>
  RC=0
  OUT=$(cd "$T" && RUN_EVALS_REPO_ROOT="$REPO" RUN_EVALS_SKILLS_DIR="$REPO/skills" \
    STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" bash "$RUNNER" "$@" 2>&1) || RC=$?
}

run_select --list-changed
if [ "$RC" -eq 0 ] && has "No v* tag found" \
  && [ "$(printf '%s\n' "$OUT" | grep -v '^No v' | tr '\n' ' ')" = "alpha beta gamma " ]; then
  pass "selection: with no v* tag every skill with evals is listed, and the note says so"
else
  fail "selection, no tag (rc=$RC): $OUT"
fi

git_in "$REPO" tag v0.1.0
echo "changed" >> "$REPO/skills/alpha/SKILL.md"
printf '{"skill_name": "beta", "evals": [{"id": 1, "name": "beta-scenario", "prompt": "p2", "expected_output": "o", "files": [], "expectations": ["stub criterion"]}]}\n' \
  > "$REPO/skills/beta/evals/evals.json"
echo "changed" >> "$REPO/skills/noevals/SKILL.md"
git_in "$REPO" commit -q -am "change alpha, beta's evals, and a skill without evals"

run_select --list-changed
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | tr '\n' ' ')" = "alpha beta " ]; then
  pass "selection: --list-changed prints a changed skill and an evals/-only change, not gamma or a skill without evals"
else
  fail "selection, --list-changed (rc=$RC): $OUT"
fi

make_skill delta
git_in "$REPO" add -A
git_in "$REPO" commit -q -m "add delta"
git_in "$REPO" mv skills/gamma/notes.md skills/delta/notes.md
git_in "$REPO" commit -q -m "move a file from gamma to delta"
run_select --list-changed
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | tr '\n' ' ')" = "alpha beta delta gamma " ]; then
  pass "selection: a rename selects both the skill the file left and the one it joined"
else
  fail "selection, rename (rc=$RC): $OUT"
fi

# A root git cannot read is an error, not "no tag" selecting every skill.
mkdir -p "$T/not-a-repo"
RC=0
OUT=$(cd "$T" && RUN_EVALS_REPO_ROOT="$T/not-a-repo" RUN_EVALS_SKILLS_DIR="$REPO/skills" \
  PATH="$FIXTURES/bin:$PATH" GIT_CEILING_DIRECTORIES="$T" bash "$RUNNER" --list-changed 2>&1) || RC=$?
if [ "$RC" -eq 2 ] && has "is not a git repository" && ! has "No v* tag found"; then
  pass "selection: a repository root git cannot read exits 2 instead of selecting everything"
else
  fail "selection, unreadable root (rc=$RC): $OUT"
fi

if record_empty; then
  pass "selection: no run started claude"
else
  fail "selection started claude: $(cat "$RECORD")"
fi

# -- the run-evals.yml dispatch ---------------------------------------------

# A manual dispatch of .github/workflows/run-evals.yml must reach the same
# refusal the harness gives every graded case: no claude, no secret, the skill
# input passed through the environment and held to a skill name.
WF="$REPO_ROOT/.github/workflows/run-evals.yml"

indent_awk='function indent(s) { match(s, /^ */); return RLENGTH }'

# step_block <workflow> <step name>: the step's `run: |` body, dedented.
step_block() {
  awk -v step="$2" "$indent_awk"'
    !instep && $0 ~ ("^ *- name: " step "$") { instep = 1; stepind = indent($0); next }
    instep && !inrun {
      if ($0 ~ /^ *- / && indent($0) <= stepind) exit
      if ($0 ~ /^ *run: \|$/) { inrun = 1; runind = indent($0) }
      next
    }
    inrun {
      if ($0 ~ /^ *$/) { print ""; next }
      if (indent($0) <= runind) exit
      if (!bodyind) bodyind = indent($0)
      print substr($0, bodyind + 1)
    }
  ' "$1"
}

# step_head <workflow> <step name>: the step's lines before its run: key.
step_head() {
  awk -v step="$2" "$indent_awk"'
    !instep && $0 ~ ("^ *- name: " step "$") { instep = 1; stepind = indent($0); next }
    instep {
      if ($0 ~ /^ *run:/ || ($0 ~ /^ *- / && indent($0) <= stepind)) exit
      print
    }
  ' "$1"
}

# run_bodies <workflow>: every run: value, inline or block.
run_bodies() {
  awk "$indent_awk"'
    inrun {
      if ($0 ~ /^ *$/) next
      if (indent($0) > runind) { print; next }
      inrun = 0
    }
    /^ *(- )?run:/ {
      rest = $0
      sub(/^ *(- )?run:[ ]*/, "", rest)
      if (rest ~ /^[|>]/) { inrun = 1; runind = indent($0) } else print rest
    }
  ' "$1"
}

if grep -qx 'on:' "$WF" && grep -qx '  workflow_dispatch:' "$WF" \
  && grep -qx '      skill:' "$WF" && grep -qx '      ref:' "$WF"; then
  pass "dispatch workflow: declares workflow_dispatch with the skill and ref inputs"
else
  fail "dispatch workflow: workflow_dispatch with skill and ref not found in $WF"
fi

forbidden=$(grep -v '^[[:space:]]*#' "$WF" | grep -E 'secrets\.|ANTHROPIC_|claude-code|skill-creator|plugin|jq')
if [ -z "$forbidden" ]; then
  pass "dispatch workflow: no line outside a comment names a secret, ANTHROPIC_, claude-code, skill-creator, plugin or jq"
else
  fail "dispatch workflow: forbidden text outside comments: $forbidden"
fi

input_lines=$(grep -c 'github.event.inputs.skill' "$WF")
input_line=$(grep 'github.event.inputs.skill' "$WF" | sed 's/^ *//')
# The step's head, with each line's leading spaces removed: its env: key, then
# the SKILL line under it.
head_env=$(step_head "$WF" "Run evals" | sed 's/^ *//' | grep -A1 -x 'env:' | tr '\n' '|')
if [ "$input_lines" = 1 ] && [ "$input_line" = 'SKILL: ${{ github.event.inputs.skill }}' ] \
  && [ "$head_env" = 'env:|SKILL: ${{ github.event.inputs.skill }}|' ]; then
  pass "dispatch workflow: the skill input appears once, as SKILL in the Run evals step's env:"
else
  fail "dispatch workflow: skill input lines [$input_lines] [$input_line] env [$head_env]"
fi

bodies=$(run_bodies "$WF")
if [ -n "$bodies" ] && ! grep -qF '${{' <<<"$bodies"; then
  pass "dispatch workflow: no run: block contains \${{"
else
  fail "dispatch workflow: a run: block expands a template: $bodies"
fi

line_of() { # line_of <fixed text> -- its line in WF, when it appears exactly once
  local n
  n=$(grep -cF -- "$1" "$WF")
  [ "$n" = 1 ] && grep -nF -- "$1" "$WF" | cut -d: -f1
}
# tsuku and koto come from the setup-suites action, which retries each
# download; the workflow uses setup-tsuku nowhere itself.
setup_at=$(line_of "uses: ./.github/actions/setup-suites")
koto_on=$(sed -n "$((${setup_at:-0} + 1)),$((${setup_at:-0} + 2))p" "$WF" | sed 's/^ *//' | tr '\n' '|')
floor_at=$(line_of "bash scripts/assert-koto-floor.sh")
evals_at=$(line_of "- name: Run evals")
if [ -n "$setup_at" ] && [ "$koto_on" = "with:|koto: 'true'|" ] && ! grep -qF 'setup-tsuku' "$WF" \
  && [ -n "$floor_at" ] && [ -n "$evals_at" ] \
  && [ "$setup_at" -lt "$floor_at" ] && [ "$floor_at" -lt "$evals_at" ]; then
  pass "dispatch workflow: setup-suites installs tsuku and koto, and the floor check runs, before Run evals"
else
  fail "dispatch workflow: install order setup-suites [$setup_at] with [$koto_on] floor [$floor_at] evals [$evals_at]"
fi

BLOCK="$T/dispatch-block.sh"
step_block "$WF" "Run evals" > "$BLOCK"

# run_block <dir> <SKILL value>: the Run evals block under /bin/bash from
# <dir>, with the failing stub first on PATH and every billing variable set.
run_block() {
  local dir="$1" skill="$2"
  RC=0
  OUT=$(cd "$dir" && env ANTHROPIC_API_KEY=sk-test ANTHROPIC_AUTH_TOKEN=tok-test \
    ANTHROPIC_BASE_URL=https://example.invalid CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 \
    STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" SKILL="$skill" \
    /bin/bash "$BLOCK" 2>&1) || RC=$?
}
# run_direct <runner args...>: the fixture tree's runner, called as the block
# calls it, from the same directory with the same environment.
run_direct() {
  RC=0
  OUT=$(cd "$TREE" && env ANTHROPIC_API_KEY=sk-test ANTHROPIC_AUTH_TOKEN=tok-test \
    ANTHROPIC_BASE_URL=https://example.invalid CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 \
    STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" \
    scripts/run-evals.sh "$@" 2>&1) || RC=$?
}

if [ -s "$BLOCK" ] && grep -q 'scripts/run-evals.sh' "$BLOCK"; then
  run_block "$TREE" fx
  BLOCK_OUT="$OUT" BLOCK_RC="$RC"
  run_direct fx
  if [ "$BLOCK_RC" -eq 1 ] && [ "$RC" -eq 1 ] && [ "$BLOCK_OUT" = "$OUT" ] \
    && has "REFUSED 3 graded-case: graded cases don't run" \
    && has "REFUSED 4 no-grader-case: graded cases don't run" \
    && has "REFUSED 5 unknown-grader-case: graded cases don't run" \
    && has "script cases: 2 of 14 passed" && record_empty; then
    pass "dispatch: SKILL=fx prints what run-evals.sh fx prints, graded cases refused, 2 of 14 passed, exit 1"
  else
    fail "dispatch SKILL=fx (block rc=$BLOCK_RC, direct rc=$RC): block [$BLOCK_OUT] direct [$OUT]"
  fi

  run_block "$TREE" ""
  BLOCK_OUT="$OUT" BLOCK_RC="$RC"
  run_direct --all
  if [ "$BLOCK_RC" -eq 1 ] && [ "$RC" -eq 1 ] && [ "$BLOCK_OUT" = "$OUT" ] \
    && has "== fx" && has "== two" && has "script cases: 3 of 16 passed" && record_empty; then
    pass "dispatch: an empty SKILL prints what run-evals.sh --all prints, 3 of 16 passed, exit 1"
  else
    fail "dispatch SKILL empty (block rc=$BLOCK_RC, direct rc=$RC): block [$BLOCK_OUT] direct [$OUT]"
  fi

  for value in '--withhold=x' '--prep-only' '--validate' '--all' 'fx;touch pwned' '../fx' 'Fx'; do
    run_block "$TREE" "$value"
    want="Error: the skill input must be empty or a skill name matching [a-z0-9][a-z0-9-]*, got '$value'"
    if [ "$RC" -eq 1 ] && [ "$OUT" = "$want" ] && ! has "script cases:" && ! has "ablation" \
      && [ ! -e "$TREE/pwned" ] && [ ! -e "$T/pwned" ] && record_empty; then
      pass "dispatch: SKILL='$value' is refused before the harness starts, exit 1"
    else
      fail "dispatch SKILL='$value' (rc=$RC): $OUT"
    fi
  done
else
  fail "dispatch: no Run evals block calling scripts/run-evals.sh was read out of $WF"
fi

if ! command -v koto >/dev/null; then
  fail "koto is not on PATH: the dispatch block's /deliver run on this tree was not checked"
else
  run_block "$REPO_ROOT" deliver
  refused_all=yes
  i=1
  while [ "$i" -le 33 ]; do
    case "$OUT" in *"DESCRIBED $i "*) ;; *) refused_all="no ($i)" ;; esac
    i=$((i + 1))
  done
  if [ "$RC" -eq 0 ] && has "PASS 34 handoff-execute-contract" && has "PASS 35 handoff-scope-contract" \
    && has "script cases: 2 of 2 passed" && [ "$refused_all" = yes ] && record_empty; then
    pass "dispatch: SKILL=deliver on this tree passes cases 34 and 35, lists 1 to 33 as descriptions, 2 of 2 passed, exit 0"
  else
    fail "dispatch SKILL=deliver (rc=$RC, described all: $refused_all): $OUT"
  fi
fi

# The runner's argument lists under /bin/bash, with EVAL_MODEL=opus and every
# billing variable set: none of them starts claude.
run_tree_sh() {
  RC=0
  OUT=$(cd "$T" && env ANTHROPIC_API_KEY=sk-test ANTHROPIC_AUTH_TOKEN=tok-test \
    ANTHROPIC_BASE_URL=https://example.invalid CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 \
    EVAL_MODEL=opus STUB_CLAUDE_RECORD="$RECORD" PATH="$FIXTURES/bin:$PATH" TMPDIR="$T" \
    /bin/bash "$TREE/scripts/run-evals.sh" "$@" 2>&1) || RC=$?
}
run_tree_sh --all --runs 3 --release-subset --no-baseline
if [ "$RC" -eq 1 ] && has "script cases: 3 of 16 passed"; then
  pass "arguments: --all --runs 3 --release-subset --no-baseline runs the script cases, 3 of 16, exit 1"
else
  fail "arguments --all --runs 3 (rc=$RC): $OUT"
fi
run_tree_sh --scenario pass-case fx
if [ "$RC" -eq 0 ] && has "script cases: 1 of 1 passed"; then
  pass "arguments: --scenario pass-case fx, 1 of 1, exit 0"
else
  fail "arguments --scenario (rc=$RC): $OUT"
fi
run_tree_sh --prep-only fx
if [ "$RC" -eq 3 ] && has "Error: --prep-only prepares a model-graded run, and graded cases don't run;"; then
  pass "arguments: --prep-only fx is refused, exit 3"
else
  fail "arguments --prep-only (rc=$RC): $OUT"
fi
run_tree_sh --list
list_rc=$RC
run_tree_sh --list-changed
if [ "$list_rc" -eq 0 ] && [ "$RC" -eq 0 ]; then
  pass "arguments: --list and --list-changed exit 0"
else
  fail "arguments --list (rc=$list_rc), --list-changed (rc=$RC): $OUT"
fi
run_tree_sh --validate fx
if [ "$RC" -eq 2 ] && has "Error: no iterations found in"; then
  pass "arguments: --validate fx finds no iterations, exit 2"
else
  fail "arguments --validate (rc=$RC): $OUT"
fi
run_tree_sh --help
if [ "$RC" -eq 1 ]; then
  pass "arguments: --help exits 1"
else
  fail "arguments --help (rc=$RC): $OUT"
fi
if record_empty; then
  pass "dispatch and arguments: no run started claude"
else
  fail "dispatch or arguments started claude: $(cat "$RECORD")"
fi

rm -rf "$TREE"

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
