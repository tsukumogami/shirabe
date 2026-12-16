#!/usr/bin/env bash
# check-tick-launches_test.sh -- test harness for scripts/check-tick-launches.sh.
#
# Usage: bash scripts/check-tick-launches_test.sh
#
# Cases:
#   the shipped tree passes: no template command, and no script one runs,
#     launches `niwa dispatch` or `claude` after stripping KOTO_SESSION_*
#     without giving it its own KOTO_HOME
#   a copy of a shipped template with one offending gate added fails, naming
#     the template line (the fixture that shows the check bites)
#   in a fixture plugin root, each of these fails when it follows a strip of
#     KOTO_SESSION_* or AWS_* with no KOTO_HOME, named by template line or by
#     script and line: a gate's `niwa dispatch`, a default action's
#     `claude -p`, a block-scalar command, a script a command runs, a script
#     that script runs, a `"$NIWA" dispatch` and a `"$CLAUDE_BIN" -p`, and a
#     Python argument list
#   and each of these passes: the same launches keeping the settings, or
#     stripping them with a KOTO_HOME given (an export, an `env` argument, a
#     Python environment item), a message that mentions claude or niwa
#     dispatch, `claude agents`/`claude rm`, `niwa dispatch --help`, a
#     comment, and a script nothing runs
#   a launch the check passes, run with the cloud backend and an AWS pair
#     set, hands the worker the parent's KOTO_SESSION_* and AWS pair
#     unchanged or a koto home that isn't the parent's; the one it fails hands
#     it neither
#   an allow record exempts the one call it names, a script run from
#     elsewhere is still followed, a stale record fails, and a record with no
#     reason is refused
#
# Exit codes: 0 all pass, 1 a failure
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/.." && pwd)
CHECK="$SCRIPT_DIR/check-tick-launches.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-tick-launches-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */check-tick-launches-test.*) rm -rf "$T" ;; esac'

RC=0
OUT=""
ERR=""
run() {
    RC=0
    "$BASH_BIN" "$CHECK" "$@" >"$T/out" 2>"$T/err" || RC=$?
    OUT=$(cat "$T/out")
    ERR=$(cat "$T/err")
}
expect_pass() {
    if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then pass "$1"; else fail "$1: exit $RC, out [$OUT] err [$ERR]"; fi
}
expect_fail() { # expect_fail <label> <text the output must hold>
    if [ "$RC" -eq 1 ]; then
        case "$OUT" in
            *"$2"*) pass "$1" ;;
            *) fail "$1: exit 1 but the output does not name [$2]: [$OUT]" ;;
        esac
    else
        fail "$1: want exit 1, got $RC, out [$OUT] err [$ERR]"
    fi
}

# --- the shipped tree --------------------------------------------------------

run
expect_pass "the shipped templates and the scripts they run launch nothing inside a tick"
case "$ERR" in
    *"OK ("*" template command(s) and the "*" script(s) they run"*) pass "the summary counts what was read: [$ERR]" ;;
    *) fail "no OK summary: [$ERR]" ;;
esac

# A copy of a shipped template with one offending gate added.
TPL="$REPO/skills/work-on/koto-templates/work-on.md"
if [ -f "$TPL" ]; then
    awk '
        !done && /^    gates:[[:space:]]*$/ {
            print
            print "      fixture_launch:"
            print "        type: command"
            print "        command: '"'"'env -u KOTO_SESSION_BACKEND niwa dispatch \"take the next step\" --name fixture --detach'"'"'"
            done = 1
            next
        }
        { print }
    ' "$TPL" >"$T/work-on-launch.md"
    LINE=$(grep -n 'fixture_launch:' "$T/work-on-launch.md" | head -1 | cut -d: -f1)
    LINE=$((LINE + 2))
    run --root "$REPO" "$T/work-on-launch.md"
    expect_fail "a shipped template with an added niwa dispatch gate fails" "work-on-launch.md:$LINE: the command, its line 1: launches niwa dispatch"
    run --root "$REPO" "$TPL"
    expect_pass "the unmodified template passes on its own"
else
    fail "no work-on.md at $TPL to copy"
fi

# --- a fixture plugin root ---------------------------------------------------

F="$T/plugin"
mkdir -p "$F/koto-templates" "$F/scripts/lib" "$F/skills/demo/koto-templates" "$F/skills/demo/scripts"

# template <path> <command yaml lines...> -- a template whose one state has a
# gate per given command line, written as YAML under `command:`.
template() {
    local path="$1"
    shift
    {
        printf -- '---\nname: fixture\nversion: "1.0"\ninitial_state: work\nstates:\n  work:\n'
        cat
        printf '    transitions:\n      - target: done\n  done:\n    terminal: true\n---\n\n## work\n\nWork.\n\n## done\n\nDone.\n'
    } >"$path"
}
script() { # script <path> -- the script's body from stdin
    cat >"$1"
    chmod +x "$1"
}
fresh() { rm -rf "$F/koto-templates"/* "$F/skills/demo/koto-templates"/* "$F/scripts"/*.sh "$F/scripts/lib"/* "$F/skills/demo/scripts"/* "$F/scripts/check-tick-launches.allow"; }

# A gate's niwa dispatch, in the command itself.
fresh
template "$F/koto-templates/a.md" <<'EOF'
    gates:
      go:
        type: command
        command: 'env -u KOTO_SESSION_BACKEND niwa dispatch "do it" --name x --detach'
EOF
run --root "$F"
expect_fail "a gate command that strips KOTO_SESSION_* and runs niwa dispatch fails" "koto-templates/a.md:10: the command, its line 1: launches niwa dispatch"

# A default action's claude -p, double-quoted YAML.
fresh
template "$F/skills/demo/koto-templates/b.md" <<'EOF'
    default_action:
      command: "env -u AWS_SECRET_ACCESS_KEY claude -p \"summarize\" > out.txt"
EOF
run --root "$F"
expect_fail "a default action that strips an AWS_* credential and runs claude -p fails" "skills/demo/koto-templates/b.md:8: the command, its line 1: launches claude"

# A block-scalar command.
fresh
template "$F/koto-templates/c.md" <<'EOF'
    default_action:
      command: >-
        cd "{{SESSION_DIR}}" && unset KOTO_SESSION_BACKEND &&
        claude --print "go"
      fallback: none
EOF
run --root "$F"
expect_fail "a block-scalar command that runs claude fails" "koto-templates/c.md:8: the command, its line 2: launches claude"

# A script the command runs, and a script that script runs.
fresh
template "$F/koto-templates/d.md" <<'EOF'
    default_action:
      command: '"{{PLUGIN_ROOT}}/skills/demo/scripts/outer.sh" --session "{{SESSION_NAME}}"'
EOF
script "$F/skills/demo/scripts/outer.sh" <<'EOF'
#!/usr/bin/env bash
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../../scripts/lib/common.sh"
bash "$HERE/inner.sh" "$1"
EOF
script "$F/scripts/lib/common.sh" <<'EOF'
say() { printf '%s\n' "$*" >&2; }
EOF
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
unset KOTO_SESSION_BACKEND KOTO_SESSION_CLOUD_BUCKET
NIWA="${NIWA:-niwa}"
say "starting niwa dispatch for the worker"
"$NIWA" dispatch "$PROMPT" --name "$1" --detach
EOF
run --root "$F"
expect_fail "a script two calls down that runs \"\$NIWA\" dispatch fails" "koto-templates/d.md:8 runs skills/demo/scripts/inner.sh:5: launches niwa dispatch"
case "$OUT" in
    *inner.sh:4*) fail "a message naming niwa dispatch was read as a launch: [$OUT]" ;;
    *) pass "a message naming niwa dispatch is not a launch" ;;
esac

# The same script, keeping the settings, passes.
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
NIWA="${NIWA:-niwa}"
"$NIWA" dispatch "$PROMPT" --name "$1" --detach
EOF
run --root "$F"
expect_pass "a launch that keeps KOTO_SESSION_* passes"

# Stripping them passes once the worker has its own koto home.
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
NIWA="${NIWA:-niwa}"
unset KOTO_SESSION_BACKEND KOTO_SESSION_CLOUD_BUCKET KOTO_SESSION_CLOUD_ACCESS_KEY KOTO_SESSION_CLOUD_SECRET_KEY
export KOTO_HOME="$WORKER_DIR/koto"
"$NIWA" dispatch "$PROMPT" --name "$1" --detach
EOF
run --root "$F"
expect_pass "a launch after unset KOTO_SESSION_* and an exported KOTO_HOME passes"

# env -u on the launch line itself fails without a KOTO_HOME and passes with
# one; a launch above the strip keeps the settings and passes.
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
env -u KOTO_SESSION_BACKEND -u KOTO_SESSION_CLOUD_BUCKET "$CLAUDE_BIN" -p "go"
EOF
run --root "$F"
expect_fail "a launch through env -u KOTO_SESSION_* on its own line fails" "skills/demo/scripts/inner.sh:2: launches claude"
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
env -u KOTO_SESSION_BACKEND -u KOTO_SESSION_CLOUD_BUCKET KOTO_HOME="$WORKER_DIR/koto" "$CLAUDE_BIN" -p "go"
EOF
run --root "$F"
expect_pass "the same env -u launch with KOTO_HOME=<dir> on the line passes"
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
"$CLAUDE_BIN" -p "go"
unset KOTO_SESSION_BACKEND
EOF
run --root "$F"
expect_pass "a \"\$CLAUDE_BIN\" -p before the unset keeps the settings and passes"

# Launches that hide behind a path, a shell's -c, or a harmless subcommand on
# the same line.
for body in \
    '/usr/local/bin/claude -p "go"' \
    '"$HOME/.local/bin/claude" --print "go"' \
    './bin/niwa dispatch "$PROMPT" --name x' \
    "bash -c 'claude -p \"go\"'" \
    'sh -c "niwa dispatch t --detach"' \
    'claude --version && claude -p "go"' \
    'niwa dispatch --help >/dev/null; niwa dispatch "$PROMPT" --name x'; do
    printf '#!/usr/bin/env bash\nunset KOTO_SESSION_BACKEND\n%s\n' "$body" >"$F/skills/demo/scripts/inner.sh"
    run --root "$F"
    expect_fail "a launch written as [$body] after a strip fails" "skills/demo/scripts/inner.sh:3: launches"
done

# What is not a launch.
script "$F/skills/demo/scripts/inner.sh" <<'EOF'
#!/usr/bin/env bash
unset KOTO_SESSION_BACKEND
# claude -p "a comment is not a launch"; niwa dispatch "nor is this"
CLAUDE_CLI="${CLAUDE_CLI:-claude}"
AG=$("$CLAUDE_CLI" agents --json --all) || say "claude agents could not be read"
"$CLAUDE_CLI" rm "$JOB" || say "claude rm failed; niwa dispatch is not retried"
HELP=$(niwa dispatch --help 2>/dev/null)
[ -n "$CLAUDE_MD" ] && grep -q claude-session "$CLAUDE_MD"
printf '%s\n' "generated with claude code"
EOF
run --root "$F"
expect_pass "comments, messages, claude agents/rm, niwa dispatch --help and CLAUDE_MD are not launches"

# A script nothing runs is not read.
fresh
template "$F/koto-templates/e.md" <<'EOF'
    gates:
      go:
        type: command
        command: 'true'
EOF
script "$F/scripts/unused.sh" <<'EOF'
#!/usr/bin/env bash
unset KOTO_SESSION_BACKEND
claude -p "never run from a tick"
EOF
run --root "$F"
expect_pass "a script no command reaches is not read"

# A Python argument list.
fresh
template "$F/koto-templates/f.md" <<'EOF'
    default_action:
      command: 'python3 "{{PLUGIN_ROOT}}/scripts/spawn.py"'
EOF
script "$F/scripts/spawn.py" <<'EOF'
import subprocess
subprocess.run(["claude", "-p", "go"], check=True)
EOF
run --root "$F"
expect_pass "a Python script that runs [\"claude\", ...] keeping its environment passes"
script "$F/scripts/spawn.py" <<'EOF'
import os, subprocess
env = {k: v for k, v in os.environ.items() if not k.startswith("KOTO_SESSION_")}
subprocess.run(["claude", "-p", "go"], check=True, env=env)
EOF
run --root "$F"
expect_fail "the same Python launch with KOTO_SESSION_* dropped from its environment fails" "runs scripts/spawn.py:3: launches claude or niwa dispatch"
script "$F/scripts/spawn.py" <<'EOF'
import os, subprocess
env = {k: v for k, v in os.environ.items() if not k.startswith("KOTO_SESSION_")}
env["KOTO_HOME"] = os.path.join(os.environ["WORKER_DIR"], "koto")
subprocess.run(["claude", "-p", "go"], check=True, env=env)
EOF
run --root "$F"
expect_pass "  ... and passes with its own KOTO_HOME in that environment"

# --- the allow records -------------------------------------------------------

fresh
template "$F/koto-templates/g.md" <<'EOF'
    default_action:
      command: '"{{PLUGIN_ROOT}}/scripts/caller.sh" --imported x'
EOF
script "$F/scripts/caller.sh" <<'EOF'
#!/usr/bin/env bash
HERE=$(cd "$(dirname "$0")" && pwd)
bash "$HERE/worker.sh" --imported "$2"
EOF
script "$F/scripts/worker.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = --imported ] && exit 0
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY
niwa dispatch "$PROMPT" --name "$2"
EOF
run --root "$F"
expect_fail "without a record, the call into a launching script fails" "runs scripts/worker.sh:4: launches niwa dispatch"
printf '# a comment\nscripts/caller.sh\tscripts/worker.sh\tcaller.sh runs it only with --imported, which exits first\n' \
    >"$F/scripts/check-tick-launches.allow"
run --root "$F"
expect_pass "a record exempts the one call it names"

template "$F/koto-templates/h.md" <<'EOF'
    gates:
      go:
        type: command
        command: '"{{PLUGIN_ROOT}}/scripts/worker.sh" --now'
EOF
run --root "$F"
expect_fail "the callee is still followed from a command the record doesn't name" "koto-templates/h.md:10 runs scripts/worker.sh:4: launches niwa dispatch"
rm -f "$F/koto-templates/h.md"

printf 'scripts/caller.sh\tscripts/gone.sh\tno longer called\n' >>"$F/scripts/check-tick-launches.allow"
run --root "$F"
expect_fail "a record naming a call nothing makes is stale and fails" "stale record: scripts/caller.sh -> scripts/gone.sh"

printf 'scripts/caller.sh\tscripts/worker.sh\n' >"$F/scripts/check-tick-launches.allow"
run --root "$F"
if [ "$RC" -eq 2 ]; then pass "a record with no reason is refused (exit 2)"; else fail "a record with no reason: exit $RC, err [$ERR]"; fi

# --- what a launched worker's koto is handed ----------------------------------

# Each launch below is checked, then run with the cloud backend and an AWS
# pair set, in front of a stub `claude` that records what the worker's koto
# would be handed: every KOTO_SESSION_* variable, the AWS pair, and the koto
# home koto resolves (KOTO_HOME when set, else $HOME/.koto). A launch the
# check passes must hand the worker the parent's settings unchanged or a koto
# home that isn't the parent's; the one it fails hands it neither, which is
# why it fails. The endpoint is a closed local port: nothing here reaches a
# bucket.
mkdir -p "$T/stub-bin" "$T/worker"
cat >"$T/stub-bin/claude" <<'EOF'
#!/bin/sh
{
    env | grep -E '^(KOTO_SESSION_[A-Za-z0-9_]*|AWS_ACCESS_KEY_ID|AWS_SECRET_ACCESS_KEY)=' | LC_ALL=C sort
    printf 'koto_home=%s\n' "${KOTO_HOME:-$HOME/.koto}"
} >"$STUB_RECORD"
EOF
chmod +x "$T/stub-bin/claude"
PARENT_HOME_KOTO="$HOME/.koto"
# handed <body>: run <body> as the script a tick reaches, with cloud settings
# set and KOTO_HOME unset (the parent's koto home is $HOME/.koto), and print
# `kept` when the worker saw the parent's settings unchanged, `own-home` when
# its koto home differs, `neither` otherwise.
handed() {
    local want
    want=$(printf '%s\n' \
        AWS_ACCESS_KEY_ID=AKIAFIXTUREONLY000 AWS_SECRET_ACCESS_KEY=fixture-secret \
        KOTO_SESSION_BACKEND=cloud KOTO_SESSION_CLOUD_BUCKET=fixture-bucket \
        KOTO_SESSION_CLOUD_ENDPOINT=http://127.0.0.1:9 KOTO_SESSION_CLOUD_REGION=us-east-1 | LC_ALL=C sort)
    printf '#!/usr/bin/env bash\n%s\n' "$1" >"$T/launch.sh"
    rm -f "$T/handed"
    ( unset KOTO_HOME
      export PATH="$T/stub-bin:$PATH" STUB_RECORD="$T/handed" WORKER_DIR="$T/worker" CLAUDE_BIN=claude
      export KOTO_SESSION_BACKEND=cloud KOTO_SESSION_CLOUD_BUCKET=fixture-bucket \
          KOTO_SESSION_CLOUD_ENDPOINT=http://127.0.0.1:9 KOTO_SESSION_CLOUD_REGION=us-east-1 \
          AWS_ACCESS_KEY_ID=AKIAFIXTUREONLY000 AWS_SECRET_ACCESS_KEY=fixture-secret
      "$BASH_BIN" "$T/launch.sh" ) >/dev/null 2>&1
    [ -f "$T/handed" ] || { echo missing; return; }
    if [ "$(grep -v '^koto_home=' "$T/handed")" = "$want" ]; then echo kept
    elif [ "$(sed -n 's/^koto_home=//p' "$T/handed")" != "$PARENT_HOME_KOTO" ]; then echo own-home
    else echo neither; fi
}
for case in \
    'pass|kept|claude -p "go"' \
    'pass|own-home|env -u KOTO_SESSION_BACKEND -u KOTO_SESSION_CLOUD_BUCKET -u AWS_SECRET_ACCESS_KEY KOTO_HOME="$WORKER_DIR/koto" "$CLAUDE_BIN" -p "go"' \
    'fail|neither|env -u KOTO_SESSION_BACKEND -u KOTO_SESSION_CLOUD_BUCKET "$CLAUDE_BIN" -p "go"'; do
    verdict=${case%%|*}; rest=${case#*|}; want=${rest%%|*}; body=${rest#*|}
    fresh
    template "$F/koto-templates/w.md" <<'EOF'
    default_action:
      command: '"{{PLUGIN_ROOT}}/scripts/launch.sh"'
EOF
    printf '#!/usr/bin/env bash\n%s\n' "$body" >"$F/scripts/launch.sh"
    run --root "$F"
    if [ "$verdict" = pass ]; then expect_pass "the check passes [$body]"
    else expect_fail "the check fails [$body]" "runs scripts/launch.sh:2: launches claude"; fi
    got=$(handed "$body")
    if [ "$got" = "$want" ]; then pass "  ... and its worker is handed: $want"
    else fail "  ... its worker should be handed [$want], got [$got]: $(cat "$T/handed" 2>/dev/null | sed 's/SECRET_ACCESS_KEY=.*/SECRET_ACCESS_KEY=.../')"; fi
done

# --- usage ------------------------------------------------------------------

run --frobnicate
if [ "$RC" -eq 2 ]; then pass "an unknown option exits 2"; else fail "an unknown option: exit $RC"; fi
run "$T/no-such-template.md"
if [ "$RC" -eq 2 ]; then pass "a missing template exits 2"; else fail "a missing template: exit $RC"; fi

# --- a work directory lost mid-run (shirabe#2229) ---------------------------

# Unchecked, the awk that splits a template's commands into files could not
# write them, the loop over the files found none, nothing was counted, and the
# check printed OK and exited 0. The seam: an awk first on PATH that, only on
# the call `awk -v out=<dir>/cmds ...`, removes <dir> -- the work directory,
# after the allow file and cmds/ are made in it -- and then runs the real awk.
# Every other awk call goes straight to the real one. One template with one
# gate command, so a run that finished would check something and pass.
REAL_AWK=$(command -v awk)
mkdir -p "$T/vanish-bin"
printf '#!/bin/sh\nif [ "$1" = "-v" ]; then\n    case "$2" in\n        out=*/cmds) rm -rf "$(dirname "${2#out=}")" ;;\n    esac\nfi\nexec "%s" "$@"\n' "$REAL_AWK" >"$T/vanish-bin/awk"
chmod +x "$T/vanish-bin/awk"
fresh
template "$F/koto-templates/e.md" <<'EOF'
    gates:
      go:
        type: command
        command: 'true'
EOF
OUT=$(PATH="$T/vanish-bin:$PATH" "$BASH_BIN" "$CHECK" --root "$F" "$F/koto-templates/e.md" 2>&1)
RC=$?
if [ "$RC" -eq 2 ]; then pass "a temporary directory lost mid-run is an environment error (2)"; else fail "a temporary directory lost mid-run exited $RC, expected 2: $OUT"; fi
case "$OUT" in
    *"is gone or unreadable"*) pass "  ... that names the cause" ;;
    *) fail "  ... that names the cause: $OUT" ;;
esac
case "$OUT" in
    *"check-tick-launches: OK"*) fail "  ... and never prints check-tick-launches: OK: $OUT" ;;
    *) pass "  ... and never prints check-tick-launches: OK" ;;
esac

echo
echo "check-tick-launches_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
