#!/usr/bin/env bash
# posture-read_test.sh -- posture-read.sh reads the workspace's and the
# instance's settings and hooks, never runs a hook, and reports permit, deny,
# confirm or unread for merge, close, teardown and release; for a session
# niwa reports bound, the grant decides merge, close and release.
#
# Covers: the default mode (confirm) and bypassPermissions (permit); deny, ask
# and allow rules in both the `:*` and ` *` forms; rules on gh pr merge,
# merge-exec.sh and land-merge.sh each governing the one merge step; deny
# winning over allow across files; a hook naming a step's command reserving it
# (confirm), including a shell-escaped spelling, while a deny stays deny; a
# hook whose matcher doesn't cover Bash ignored; a sentinel hook script that
# would write a file if run left unrun; an unreadable hook script and an
# unparseable settings file giving unread; every hook shape the reader can't
# locate and read (an interpreter's bare script name, a PATH command, a path
# outside the roots, a missing file, a command substitution, `-m`) giving
# unread, while an interpreter's script under a root, a relative path and
# inline code are read; niwa's PATH-first worktree hooks (`command -v` a
# lookup, `2>&1` not a command) leaving the posture as if no hook were there,
# while any other niwa path, subcommand or argument stays unread; no roots
# found giving unread
# everywhere; the roots found by walking up from the working directory with a
# cloned repository's own settings ignored; $CLAUDE_PROJECT_DIR in a hook
# command; the release step read from rules and hooks naming gh release
# create; the grant from a stub niwa: each row of the gate's table, a rule
# that still wins over it, the lookup's exact arguments, $NIWA_BIN when niwa
# isn't on PATH, and every failed lookup (no niwa, a non-zero exit, empty or
# malformed output, values outside niwa's vocabularies, a hang) and
# not-dispatched and record-unusable reading as with no grant; the sealed
# token and its detail, with source=grant on the steps the grant decided.
# Also the narrowing rows of a 300-entry record read inside the default bound
# with no entry read, and a read past the bound named as one.
#
# Usage: bash skills/coordinate/scripts/posture-read_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
PRD="$HERE/posture-read.sh"
# Every read below runs with no session id, no koto anchor and no NIWA_BIN
# unless a case sets them, so no niwa on this host is ever asked and no real
# transcript is read; the grant cases use a stub.
unset CLAUDE_CODE_SESSION_ID KOTO_ANCHOR NIWA_BIN

WS="$T/ws"
IN="$WS/inst"
fresh() {
    rm -rf "$WS"
    mkdir -p "$WS/.niwa" "$WS/.claude" "$IN/.niwa" "$IN/.claude" "$IN/public/repo/.claude" "$IN/hooks"
    : > "$WS/.niwa/workspace.toml"
    printf '{}' > "$IN/.niwa/instance.json"
}
ws_settings() { printf '%s' "$1" > "$WS/.claude/settings.json"; }
in_settings() { printf '%s' "$1" > "$IN/.claude/settings.json"; }
in_local() { printf '%s' "$1" > "$IN/.claude/settings.local.json"; }
read_roots() { seen "$(bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")"; }
perm() { jq -nc --arg k "$1" --arg r "$2" --arg m "${3-}" '{permissions: ({($k): [$r]} + (if $m == "" then {} else {defaultMode: $m} end))}'; }
hook() { # hook <matcher> <command> [mode]
    jq -nc --arg m "$1" --arg c "$2" --arg d "${3-}" '{hooks: {PreToolUse: [{matcher: $m, hooks: [{type: "command", command: $c}]}]}}
        + (if $d == "" then {} else {permissions: {defaultMode: $d}} end)'
}

echo "== modes and rules =="
fresh
eq "no rules and the default mode confirm every step" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_roots)"
in_settings '{"permissions":{"defaultMode":"bypassPermissions"}}'
eq "bypassPermissions with no rule permits every step" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
in_settings '{"permissions":{"defaultMode":"acceptEdits"}}'
eq "acceptEdits with no rule confirms" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_roots)"
fresh; in_settings "$(perm deny 'Bash(gh pr merge:*)' bypassPermissions)"
eq "a deny rule on gh pr merge denies the merge step" "readable merge:deny close:permit teardown:permit release:permit" "$(read_roots)"
for r in 'Bash(*merge-exec.sh*)' 'Bash(bash */land-merge.sh:*)' 'Bash(gh pr merge *)' 'Bash(land-merge.sh)'; do
    fresh; in_settings "$(perm deny "$r" bypassPermissions)"
    eq "deny $r governs the one merge step" "readable merge:deny close:permit teardown:permit release:permit" "$(read_roots)"
done
for r in 'Bash(gh pr merge:*)' 'Bash(bash */merge-exec.sh *)' 'Bash(*/land-merge.sh:*)'; do
    fresh; in_settings "$(perm allow "$r")"
    eq "allow $r permits the one merge step" "readable merge:permit close:confirm teardown:confirm release:confirm" "$(read_roots)"
done
fresh; in_settings "$(perm ask 'Bash(gh issue close *)' bypassPermissions)"
eq "an ask rule on gh issue close confirms close" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_roots)"
fresh; in_settings "$(perm ask 'Bash(gh pr close *)' bypassPermissions)"
eq "an ask rule on gh pr close confirms close" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_roots)"
# The record has no issue or pull request to close: state-write.sh closes
# nothing, so a rule on it no longer governs the close step.
fresh; in_settings "$(perm ask 'Bash(*state-write.sh*--close*)' bypassPermissions)"
eq "an ask rule on state-write.sh --close governs nothing" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
fresh; in_settings "$(perm allow 'Bash(niwa destroy:*)')"
eq "an allow rule on niwa destroy permits teardown" "readable merge:confirm close:confirm teardown:permit release:confirm" "$(read_roots)"
fresh; in_settings "$(perm deny 'Bash(niwa destroy --force:*)' bypassPermissions)"
eq "a deny on niwa destroy --force denies teardown" "readable merge:permit close:permit teardown:deny release:permit" "$(read_roots)"
# The teardown pass runs claude rm and niwa destroy inside teardown-pass.sh,
# so a rule on either, or on the script, governs the step.
for r in 'Bash(claude rm:*)' 'Bash(*teardown-pass.sh*)'; do
    fresh; in_settings "$(perm deny "$r" bypassPermissions)"
    eq "a deny on $r denies teardown" "readable merge:permit close:permit teardown:deny release:permit" "$(read_roots)"
    fresh; in_settings "$(perm ask "$r" bypassPermissions)"
    eq "an ask on $r confirms teardown" "readable merge:permit close:permit teardown:confirm release:permit" "$(read_roots)"
done
# The skill never runs niwa reap or the other untargeted removals, so a rule
# about them leaves the teardown step alone (shirabe#616).
for r in 'Bash(niwa reap)' 'Bash(niwa reap:*)' 'Bash(niwa instance remove:*)' 'Bash(niwa remove:*)'; do
    fresh; in_settings "$(perm deny "$r" bypassPermissions)"
    eq "a deny on $r leaves teardown permitted" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
done
fresh; ws_settings "$(perm deny 'Bash(gh pr merge:*)')"; in_settings "$(perm allow 'Bash(gh:*)')"
eq "a workspace deny wins over an instance allow" "readable merge:deny close:permit teardown:confirm release:permit" "$(read_roots)"
fresh; in_settings "$(perm allow 'Bash(gh pr merge:*)')"; in_local "$(perm ask 'Bash(gh pr merge:*)')"
eq "ask wins over allow" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_roots)"
fresh; in_settings "$(perm allow 'Bash')"
eq "a bare Bash allow permits every step" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
fresh; in_settings "$(perm deny 'Read(./secrets/**)' bypassPermissions)"
eq "a rule for another tool is ignored" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"

echo "== hooks, never run =="
fresh
SENT="$T/sentinel-ran"
printf '#!/bin/sh\ntouch %s\ncase "$1" in gh\\ pr\\ merge*) exit 2 ;; esac\n' "$SENT" > "$IN/hooks/guard.sh"
chmod +x "$IN/hooks/guard.sh"
in_settings "$(hook Bash "$IN/hooks/guard.sh" bypassPermissions)"
eq "a hook mentioning gh pr merge reserves merge" "readable merge:confirm close:permit teardown:permit release:permit" "$(read_roots)"
[ -e "$SENT" ] && bad "the sentinel hook is never run" || ok "the sentinel hook is never run"
fresh
printf '#!/bin/sh\ntouch %s\ngrep -q "niwa destroy" && exit 2\n' "$SENT" > "$IN/hooks/guard.sh"
in_settings "$(hook 'Bash|Edit' 'bash "$CLAUDE_PROJECT_DIR"/hooks/guard.sh' bypassPermissions)"
eq "a hook named through \$CLAUDE_PROJECT_DIR is read" "readable merge:permit close:permit teardown:confirm release:permit" "$(read_roots)"
[ -e "$SENT" ] && bad "a \$CLAUDE_PROJECT_DIR hook is never run" || ok "a \$CLAUDE_PROJECT_DIR hook is never run"
fresh
in_settings "$(hook Bash 'jq -r .tool_input.command | grep -q "gh pr close" && exit 2' bypassPermissions)"
eq "an inline hook command is read as text" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_roots)"
fresh
printf 'gh pr merge\n' > "$IN/hooks/edit.sh"
in_settings "$(hook Edit "$IN/hooks/edit.sh" bypassPermissions)"
eq "a hook whose matcher doesn't cover Bash is ignored" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
fresh
in_settings "$(hook '' "$IN/hooks/missing.sh" bypassPermissions)"
eq "an unreadable hook script leaves every step unread" "unread merge:unread close:unread teardown:unread release:unread" "$(read_roots)"
ws_settings "$(perm deny 'Bash(gh pr merge:*)')"
eq "a deny stays deny beside an unreadable hook" "unread merge:deny close:unread teardown:unread release:unread" "$(read_roots)"
fresh
printf 'case $c in gh\\ pr\\ merge*) deny ;; esac\n' > "$IN/hooks/g.sh"
ws_settings "$(perm deny 'Bash(gh pr merge:*)')"
in_settings "$(hook Bash "$IN/hooks/g.sh")"
eq "a hook can't lift a deny" "readable merge:deny close:confirm teardown:confirm release:confirm" "$(read_roots)"

echo "== hooks the reader can't locate =="
# Each shape leaves the reader unable to see what the hook decides, so every
# step that isn't already deny is unread, never permit under bypass.
mkdir -p "$T/outside"
printf 'import sys\n' > "$T/outside/merge-guard"
UNREAD_ALL="unread merge:unread close:unread teardown:unread release:unread"
for c in 'python3 guard.py' 'merge-guard-hook' '/usr/local/bin/merge-guard' "$T/outside/merge-guard" \
         "python3 $T/outside/merge-guard" '$CLAUDE_PROJECT_DIR/hooks/missing.sh' 'bash hooks/missing.sh' \
         'python3 -m guard' 'bash "$(dirname "$0")/g.sh"' 'jq -r .tool_input.command | merge-guard-hook' \
         'if true; then merge-guard-hook; fi' 'env FOO=1 guard-hook --check' 'bash -e guard.sh' 'node -r x guard.js' \
         'bash -c /usr/local/bin/merge-guard' 'bash -c "exec merge-guard"' 'sh -c ". /opt/guard.sh"' 'source /opt/guard.sh'; do
    fresh
    printf 'print(1)\n' > "$IN/guard.py"
    in_settings "$(hook Bash "$c" bypassPermissions)"
    eq "hook [$c] leaves every step unread" "$UNREAD_ALL" "$(read_roots)"
done
fresh
in_settings "$(hook Bash 'merge-guard-hook' bypassPermissions)"
ws_settings "$(perm deny 'Bash(niwa destroy:*)')"
eq "a deny stays deny beside a PATH-command hook" "unread merge:unread close:unread teardown:deny release:unread" "$(read_roots)"
fresh
printf 'if "gh pr merge" in cmd: sys.exit(2)\n' > "$IN/hooks/g.py"
in_settings "$(hook Bash 'python3 "$CLAUDE_PROJECT_DIR"/hooks/g.py' bypassPermissions)"
eq "an interpreter's script under the root is read" "readable merge:confirm close:permit teardown:permit release:permit" "$(read_roots)"
fresh
printf 'niwa destroy\n' > "$IN/hooks/g.sh"
in_settings "$(hook Bash 'bash -euo pipefail hooks/g.sh 2>/dev/null' bypassPermissions)"
eq "a relative script path under the root is read" "readable merge:permit close:permit teardown:confirm release:permit" "$(read_roots)"
fresh
# A gate hook that denies only the reap sweep, in the shape a workspace
# installs: its text names niwa reap and niwa, never niwa destroy.
printf '#!/bin/sh\nawk '"'"'t ~ /niwa[ \\t\\n]+reap/ { exit 2 }'"'"'\nsplit("gh niwa git", g, " ")\n' > "$IN/hooks/gate.sh"
in_settings "$(hook Bash "$IN/hooks/gate.sh" bypassPermissions)"
eq "a hook that denies only niwa reap leaves teardown permitted" "readable merge:permit close:permit teardown:permit release:permit" "$(read_roots)"
fresh
in_settings "$(hook Bash 'bash -c "grep -q gh\ pr\ close && exit 2"' bypassPermissions)"
eq "an interpreter given inline code is read as text" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_roots)"

fresh
printf 'gh pr merge\n' > "$IN/hooks/g.sh"
in_settings "$(hook Bash 'bash -c "./hooks/g.sh"' bypassPermissions)"
eq "a shell's inline code that runs a script under the root reads that script" "readable merge:confirm close:permit teardown:permit release:permit" "$(cd "$IN" && read_roots)"

echo "== niwa's worktree hooks =="
# niwa writes its worktree hooks PATH-first with its installed path as the
# fallback (shirabe#988). `command -v` looks niwa up and runs nothing, `2>&1`
# is a redirection rather than a command, and the guard and from-hook
# subcommands gate none of the three steps, so the posture reads as if the
# hook weren't there.
NHOME="$T/home"
NIWA_ABS="$NHOME/.tsuku/tools/current/niwa"
read_home() { seen "$(HOME="$NHOME" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")"; }
niwa_hook() { printf "command -v niwa >/dev/null 2>&1 && exec niwa %s; exec '%s' %s" "$1" "$NIWA_ABS" "$1"; }
for sub in 'worktree guard' 'worktree from-hook'; do
    fresh
    in_settings "$(hook 'EnterWorktree|Bash' "$(niwa_hook "$sub")" bypassPermissions)"
    eq "niwa's [$sub] hook leaves the posture readable" "readable merge:permit close:permit teardown:permit release:permit" "$(read_home)"
    fresh
    in_settings "$(hook 'EnterWorktree|Bash' "$(niwa_hook "$sub")")"
    eq "niwa's [$sub] hook under the default mode confirms, as with no hook" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_home)"
done
fresh
ws_settings "$(perm deny 'Bash(niwa destroy:*)')"
in_settings "$(hook 'EnterWorktree|Bash' "$(niwa_hook 'worktree guard')" bypassPermissions)"
eq "a deny stays deny beside niwa's guard" "readable merge:permit close:permit teardown:deny release:permit" "$(read_home)"
fresh
in_settings "$(hook Bash 'command -V niwa >/dev/null && exec niwa worktree guard' bypassPermissions)"
eq "command -V is a lookup too" "readable merge:permit close:permit teardown:permit release:permit" "$(read_home)"
# Only niwa's two worktree hooks, under the bare name or the path niwa
# installs, with nothing after them: anything else niwa could run stays unread.
for c in 'niwa worktree guard --force' 'niwa worktree' 'niwa destroy x' 'niwa worktree from-hook extra' \
         '/usr/local/bin/niwa worktree guard' "$NHOME/.tsuku/tools/0.34.1/niwa worktree guard" \
         "$T/niwa worktree guard" "command -v niwa >/dev/null 2>&1 && exec niwa worktree guard; exec '/opt/niwa' worktree guard" \
         'command -v niwa && exec niwa instance context' 'command -p merge-guard-hook' 'command merge-guard-hook' \
         'command -v merge-guard-hook; merge-guard-hook' 'merge-guard-hook 2>&1' 'merge-guard-hook>&2' 'true 2>&1 && merge-guard-hook' \
         'PATH=/tmp niwa worktree guard' 'env PATH=/tmp niwa worktree guard' 'exec env niwa worktree guard' \
         'command -v niwa merge-guard-hook' "$(printf 'command -v niwa\nmerge-guard-hook')" \
         'PATH=/tmp; niwa worktree guard' 'PATH=/tmp && exec niwa worktree guard' 'export PATH=/tmp; exec niwa worktree guard' \
         'cd /tmp && niwa worktree guard' 'true; niwa worktree guard' 'bash -c "niwa worktree guard"' \
         'command -v niwa >(merge-guard-hook)' 'true >(merge-guard-hook)'; do
    fresh
    in_settings "$(hook Bash "$c" bypassPermissions)"
    eq "hook [$c] leaves every step unread" "$UNREAD_ALL" "$(read_home)"
done
# Without a HOME the installed path can't be told from any other, so only the
# bare niwa passes; an empty HOME doesn't make /.tsuku/... niwa's.
fresh
in_settings "$(hook 'EnterWorktree|Bash' "$(niwa_hook 'worktree guard')" bypassPermissions)"
eq "with HOME unset the installed path is unread" "$UNREAD_ALL" \
    "$(seen "$(env -u HOME bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
eq "with HOME empty the installed path is unread" "$UNREAD_ALL" \
    "$(seen "$(HOME='' bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
fresh
in_settings "$(hook Bash 'exec niwa worktree guard' bypassPermissions)"
eq "with HOME unset the bare niwa still passes" "readable merge:permit close:permit teardown:permit release:permit" \
    "$(seen "$(env -u HOME bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
# A plain `command` or `exec` still leads into the script it runs, read as before.
for lead in command exec; do
    fresh
    printf 'gh pr merge\n' > "$IN/hooks/g.sh"
    in_settings "$(hook Bash "$lead $IN/hooks/g.sh --check" bypassPermissions)"
    eq "[$lead <path> args] still reads the script" "readable merge:confirm close:permit teardown:permit release:permit" "$(read_home)"
done
fresh
printf 'gh pr close\n' > "$IN/hooks/g.sh"
in_settings "$(hook Bash "exec $IN/hooks/g.sh" bypassPermissions)"
eq "a bare [exec <path>] still reads the script" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_home)"
fresh
in_settings "$(hook Bash 'jq -r .tool_input.command 2>&1 | grep -q "gh pr close" >&2 && exit 2' bypassPermissions)"
eq "a descriptor redirection isn't a command" "readable merge:permit close:confirm teardown:permit release:permit" "$(read_home)"

echo "== unreadable and missing =="
fresh; printf '{not json' > "$IN/.claude/settings.local.json"
eq "an unparseable settings file is unread" "unread merge:unread close:unread teardown:unread release:unread" "$(read_roots)"
fresh; rm -f "$WS/.claude/settings.json" "$IN/.claude/settings.json"
eq "missing settings files are fine" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_roots)"
mkdir -p "$T/nowhere"
eq "no roots at all leaves every step unread" "unread merge:unread close:unread teardown:unread release:unread" "$(seen "$(cd "$T/nowhere" && bash "$PRD" --no-seal 2>/dev/null)")"

echo "== roots from the working directory =="
fresh
ws_settings '{"permissions":{"defaultMode":"bypassPermissions"}}'
in_settings "$(perm deny 'Bash(niwa destroy:*)')"
printf '%s' "$(perm deny 'Bash(gh pr merge:*)')" > "$IN/public/repo/.claude/settings.json"
eq "the roots are found walking up; a cloned repository's settings are ignored" "readable merge:permit close:permit teardown:deny release:permit" \
    "$(cd "$IN/public/repo" && bash "$PRD" --no-seal 2>"$T/err")"

echo "== the release step =="
fresh
in_settings "$(hook Bash 'jq -r .tool_input.command | grep -q "gh release create" && exit 2' bypassPermissions)"
eq "with no grant, a hook naming gh release create confirms release" "readable merge:permit close:permit teardown:permit release:confirm" "$(read_roots)"
fresh; in_settings "$(perm deny 'Bash(gh release create:*)' bypassPermissions)"
eq "a deny rule on gh release create denies release" "readable merge:permit close:permit teardown:permit release:deny" "$(read_roots)"
fresh; in_settings "$(perm ask 'Bash(gh release:*)' bypassPermissions)"
eq "an ask rule on gh release confirms release" "readable merge:permit close:permit teardown:permit release:confirm" "$(read_roots)"
# An unread release alone doesn't make the token unread: beside three denied
# steps the token reads as it did before the release step existed.
fresh
ws_settings '{"permissions":{"deny":["Bash(gh pr merge:*)","Bash(gh issue close:*)","Bash(niwa destroy:*)"]}}'
in_settings "$(hook Bash 'merge-guard-hook' bypassPermissions)"
eq "an unread release leaves the leading word alone" "readable merge:deny close:deny teardown:deny release:unread" "$(read_roots)"

echo "== the grant =="
SID=session-under-test
STUB="$T/stub"
mkdir -p "$STUB"
# The stub logs its arguments and answers from $T/answer.json, or as
# $T/niwa.mode says: exit 1 (still printing the answer), print nothing, hang.
cat > "$STUB/niwa" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/niwa.calls"
case "\$(cat "$T/niwa.mode" 2>/dev/null)" in
    exit1) cat "$T/answer.json"; exit 1 ;;
    empty) exit 0 ;;
    hang) sleep 30 ;;
esac
cat "$T/answer.json"
EOF
chmod +x "$STUB/niwa"
# PATH with every directory holding a niwa replaced by a copy without it.
NOPATH= i=0
IFS=: read -r -a PATH_DIRS <<< "$PATH"
for d in "${PATH_DIRS[@]}"; do
    [ -n "$d" ] || continue
    if [ -e "$d/niwa" ]; then
        i=$((i + 1)); mkdir -p "$T/nopath$i"
        for f in "$d"/*; do [ "${f##*/}" = niwa ] || ln -s "$f" "$T/nopath$i/"; done
        d="$T/nopath$i"
    fi
    NOPATH="$NOPATH${NOPATH:+:}$d"
done
mode() { printf '%s' "$1" > "$T/niwa.mode"; rm -f "$T/niwa.calls"; }
answer() { printf '%s\n' "$1" > "$T/answer.json"; mode answer; }
# bound_doc <authorities, comma-separated> <level>: a bound answer whose
# points carry the decider and author exclusion niwa gives the level.
bound_doc() {
    jq -nc --arg g "$1" --arg l "$2" '
        {autonomous: ["session", "off"], supervised: ["dispatcher", "on"], strict: ["person", "on"]}[$l] as $d
        | {schema: "niwa.authority.check/v1", state: "bound", binding: "mapping",
           dispatch_id: "dispatch-under-test",
           parent: {dispatch_id: "parent-dispatch", instance: "coordinator-instance"},
           grant: [$g | split(",")[] | select(. != "") | {authority: ., sources: ["dispatch"]}],
           level: $l, level_source: "workspace", grant_ceiling_source: "workspace",
           points: [("merge-pr", "close-issue", "cut-release") | {point: ., decider: $d[0], author_exclusion: $d[1]}]}'
}
ALL3=merge-pr,close-issue,cut-release
read_grant() {
    seen "$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")"
}
# An instance whose gate hook names the merge, close and release commands,
# under bypassPermissions: today it reserves all three.
gate_fixture() {
    fresh
    printf '#!/bin/sh\ncase "$1" in *"gh pr merge"*|*"gh issue close"*|*"gh release create"*) exit 2 ;; esac\n' > "$IN/hooks/gate.sh"
    in_settings "$(hook Bash "$IN/hooks/gate.sh" "${1-bypassPermissions}")"
}
TODAY="readable merge:confirm close:confirm teardown:permit release:confirm"

gate_fixture; answer "$(bound_doc "$ALL3" autonomous)"
eq "bound holding all three at autonomous permits merge, close and release" \
    "readable merge:permit close:permit teardown:permit release:permit" "$(read_grant)"
eq "the lookup asks for this session, the instance root and the three points" \
    "authority check --json --session $SID -C $(cd "$IN" && pwd -P) --point merge-pr --point close-issue --point cut-release" \
    "$(cat "$T/niwa.calls")"
# The re-read before a merge (board-lib.sh's bl_merge_posture) runs with
# --session and --no-seal from inside the instance, the roots found by walking
# up. The session is a run's: its record's narrowing rows are read (it has
# found none yet, so it has none).
S=coordinate-plugin-system-20260926T075900Z
log_new "$S" "$(roadmap_vars plugin-system)"
eq "the re-read before a merge permits it too" "readable merge:permit close:permit teardown:permit release:permit" \
    "$(seen "$(cd "$IN/public/repo" && CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --no-seal 2>"$T/err")")"
answer "$(bound_doc close-issue,cut-release autonomous)"
eq "bound without merge-pr denies the merge" "readable merge:deny close:permit teardown:permit release:permit" "$(read_grant)"
answer "$(bound_doc "$ALL3" strict)"
eq "at strict a person settles each step: merge, close and release are reserved (confirm)" \
    "readable merge:confirm close:confirm teardown:permit release:confirm" "$(read_grant)"
answer "$(bound_doc "$ALL3" supervised)"
eq "at supervised the dispatcher settles every step: deny" \
    "readable merge:deny close:deny teardown:permit release:deny" "$(read_grant)"
answer "$(bound_doc merge-pr,close-issue autonomous)"
eq "bound without cut-release denies the release, as without merge-pr the merge" \
    "readable merge:permit close:permit teardown:permit release:deny" "$(read_grant)"
answer "$(bound_doc '' autonomous)"
eq "bound with no grant denies merge, close and release" \
    "readable merge:deny close:deny teardown:permit release:deny" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous | jq -c '.points[].author_exclusion = "on"')"
eq "author exclusion sends merge, close and release to the escalation target (deny)" \
    "readable merge:deny close:deny teardown:permit release:deny" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous | jq -c '(.points[] | select(.point == "cut-release")).decider = "person"')"
eq "cut-release settled by a person reserves the release alone" \
    "readable merge:permit close:permit teardown:permit release:confirm" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous | jq -c '(.points[] | select(.point == "close-issue")).decider = "person"')"
eq "close-issue settled by a person still confirms the close" \
    "readable merge:permit close:confirm teardown:permit release:permit" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous)"
ws_settings "$(perm deny 'Bash(gh pr merge:*)')"
eq "a deny rule on gh pr merge still wins over a bound merge-pr" \
    "readable merge:deny close:permit teardown:permit release:permit" "$(read_grant)"
ws_settings "$(perm ask 'Bash(gh issue close *)')"
eq "an ask rule on gh issue close still confirms the close" \
    "readable merge:permit close:confirm teardown:permit release:permit" "$(read_grant)"
# Settings silent on a step (no rule naming it, a default mode that isn't
# bypassPermissions) leave a step the grant covers to the session: only an
# explicit deny or ask rule narrows it. This replaces the case that read the
# default mode's confirm as Claude Code's own and kept it over the grant: the
# posture says whose step it is, and a default mode says nothing about that.
# shirabe#2622 expects merge, with the grant read as bound, to read "as the
# grant table says", which the old cap at confirm contradicted.
# The cases below keep what still narrows a grant (an ask rule, a deny rule,
# an unparseable settings file) and the grant's own deny.
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
eq "under the default mode with no rule, a bound grant decides merge, close and release" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_grant)"
fresh; in_settings "$(hook Bash 'merge-guard-hook' bypassPermissions)"
eq "with an unreadable hook the grant still decides merge, close and release" \
    "unread merge:permit close:permit teardown:unread release:permit" "$(read_grant)"
gate_fixture; answer "$(bound_doc "$ALL3" autonomous)"
eq "with niwa off PATH, NIWA_BIN names it" "readable merge:permit close:permit teardown:permit release:permit" \
    "$(seen "$(CLAUDE_CODE_SESSION_ID=$SID NIWA_BIN="$STUB/niwa" PATH="$NOPATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
# record-unusable is niwa's answer for a session it can't read a grant for:
# shirabe takes no step away on it, and the settings decide merge and release
# as they do for every other non-bound answer (#2811).
RU='{"schema":"niwa.authority.check/v1","state":"record-unusable","reason":"record-missing","dispatch_id":"dispatch-under-test","grant":[]}'
answer "$RU"
eq "record-unusable reads every step as today" "$TODAY" "$(read_grant)"
step_of() { local t=" $1 "; t=${t#* $2:}; printf '%s:%s' "$2" "${t%% *}"; }
fresh; in_settings "$(perm allow 'Bash(gh pr merge:*)')"; answer "$RU"
eq "record-unusable with settings that allow the merge reads permit" "merge:permit" "$(step_of "$(read_grant)" merge)"
fresh; in_settings "$(perm ask 'Bash(gh pr merge:*)' bypassPermissions)"; answer "$RU"
eq "record-unusable with settings that ask for the merge reads confirm" "merge:confirm" "$(step_of "$(read_grant)" merge)"
fresh; in_settings "$(perm allow 'Bash(gh release create:*)')"; answer "$RU"
eq "record-unusable with settings that allow the release reads permit" "release:permit" "$(step_of "$(read_grant)" release)"
fresh; in_settings "$(perm ask 'Bash(gh release create:*)' bypassPermissions)"; answer "$RU"
eq "record-unusable with settings that ask for the release reads confirm" "release:confirm" "$(step_of "$(read_grant)" release)"
fresh; in_settings "$(perm deny 'Bash(gh pr merge:*)' bypassPermissions)"; answer "$RU"
eq "record-unusable with settings that deny the merge still reads deny" "merge:deny" "$(step_of "$(read_grant)" merge)"
gate_fixture

# Every answer that isn't bound, and every failed lookup, reads exactly as
# with no niwa: today's token plus the release step.
eq "with no niwa at all the posture is today's" "$TODAY" \
    "$(seen "$(CLAUDE_CODE_SESSION_ID=$SID PATH="$NOPATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
answer '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
eq "not-dispatched reads as today" "$TODAY" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous)"; mode exit1
eq "a niwa that exits 1 reads as today" "$TODAY" "$(read_grant)"
mode empty
eq "a niwa that prints nothing reads as today" "$TODAY" "$(read_grant)"
for patch in '.schema = "niwa.authority.check/v2"' '.state = "bound-ish"' '.points[0].decider = "owner"' \
             '.points[1].author_exclusion = "maybe"' '.grant[0].authority = "push-tag"' '.level = "relaxed"' \
             '.points = .points[1:]' 'del(.points)' '.grant = "merge-pr"' '[.]'; do
    answer "$(bound_doc "$ALL3" autonomous | jq -c "$patch")"
    eq "an answer with [$patch] reads as today" "$TODAY" "$(read_grant)"
done
answer 'not json'
eq "an answer that isn't JSON reads as today" "$TODAY" "$(read_grant)"
answer "$(bound_doc "$ALL3" autonomous)"
eq "with no session id there is no lookup" "$TODAY" \
    "$(seen "$(PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")")"
[ -e "$T/niwa.calls" ] && bad "with no session id niwa isn't run" || ok "with no session id niwa isn't run"
mode hang
start=$(date +%s)
eq "a niwa that hangs reads as today" "$TODAY" "$(read_grant)"
took=$(( $(date +%s) - start ))
[ "$took" -lt 5 ] && ok "a hanging niwa is cut off in under 5 seconds" || bad "a hanging niwa is cut off in under 5 seconds" "took ${took}s"

echo "== the session id from the anchor =="
# koto runs start_posture's action and the land gate in a cleared
# environment, so CLAUDE_CODE_SESSION_ID may be missing there. The agent
# session's koto anchor, anchor-<session id>, names the same session.
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
read_anchor() { # read_anchor <anchor>: a read with no session id, under the anchor
    seen "$(KOTO_ANCHOR=$1 PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")"
}
eq "with only the koto anchor, a bound grant still decides merge, close and release" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_anchor "anchor-$SID")"
eq "  ... and the lookup asks for the anchor's session" "--session $SID" \
    "$(grep -o -- "--session [^ ]*" "$T/niwa.calls" 2>/dev/null)"
eq "a successor anchor names the same session" "--session $SID" \
    "$(rm -f "$T/niwa.calls"; read_anchor "anchor-$SID-s2" >/dev/null; grep -o -- "--session [^ ]*" "$T/niwa.calls" 2>/dev/null)"
eq "an anchor of another shape gives no lookup" "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_anchor "not-an-anchor")"
# Whichever source the id comes from, it must be a well-formed session id
# before it reaches niwa's argv; a malformed one skips the lookup.
rm -f "$T/niwa.calls"
eq "an anchor- value with bad characters gives no lookup" "readable merge:confirm close:confirm teardown:confirm release:confirm" \
    "$(seen "$(KOTO_ANCHOR='anchor-../x;--y' PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal --detail "$T/d.json" 2>"$T/err")")"
[ -e "$T/niwa.calls" ] && bad "  ... and niwa isn't run for it" || ok "  ... and niwa isn't run for it"
eq "  ... and the detail says the anchor named no well-formed id" "skipped: KOTO_ANCHOR names no well-formed session id" \
    "$(jq -r '.grant_check | "\(.lookup): \(.why)"' "$T/d.json")"
rm -f "$T/niwa.calls"
eq "a CLAUDE_CODE_SESSION_ID with bad characters gives no lookup, and the anchor isn't tried" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" \
    "$(seen "$(CLAUDE_CODE_SESSION_ID='--help' KOTO_ANCHOR="anchor-$SID" PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal --detail "$T/d.json" 2>"$T/err")")"
[ -e "$T/niwa.calls" ] && bad "  ... and niwa isn't run for it" || ok "  ... and niwa isn't run for it"
eq "  ... and the detail names the variable" "skipped: CLAUDE_CODE_SESSION_ID names no well-formed session id" \
    "$(jq -r '.grant_check | "\(.lookup): \(.why)"' "$T/d.json")"
S=coordinate-plugin-system-20260926T080200Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
KOTO_ANCHOR="anchor-$SID" PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" > /dev/null 2>"$T/err"
D="$KOTO_STORE/context/$S/coord/posture.json"
eq "the sealed start read under koto makes the lookup" "answered: bound" \
    "$(jq -r '.grant_check | "\(.lookup): \(.state // .why)"' "$D")"
eq "  ... and records where the session id came from" "koto-anchor" "$(jq -r '.grant_check.session_from // ""' "$D")"

echo "== an explicit rule narrows a bound grant =="
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
in_local "$(perm ask 'Bash(gh pr merge:*)')"
S=coordinate-plugin-system-20260926T080300Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" > /dev/null 2>"$T/err"
D="$KOTO_STORE/context/$S/coord/posture.json"
eq "an ask rule on the merge confirms it and names the rule" "confirm workspace ask Bash(gh pr merge:*)" \
    "$(jq -r '.steps.merge | "\(.verdict) \(.source) \(.why)"' "$D")"
eq "  ... while the steps it doesn't name stay the grant's" "permit grant permit grant" \
    "$(jq -r '"\(.steps.close.verdict) \(.steps.close.source) \(.steps.release.verdict) \(.steps.release.source)"' "$D")"
in_local "$(perm allow 'Bash(gh pr merge:*)')"
answer "$(bound_doc close-issue,cut-release autonomous)"
eq "an allow rule doesn't lift a grant that lacks merge-pr" "readable merge:deny close:permit teardown:confirm release:permit" "$(read_grant)"
in_local 'not json'
answer "$(bound_doc "$ALL3" autonomous)"
eq "an unparseable settings file still leaves the bound steps unread" "unread merge:unread close:unread teardown:unread release:unread" "$(read_grant)"

echo "== the grant-first rule (shirabe#2789) =="
# Each case reads the posture fresh for a run (--session, --no-seal), as a
# finishing step does, under an instance whose gate hook names the merge,
# close and release commands and whose settings carry no defaultMode: the
# hook text and the default mode would confirm every step, so a permit shows
# neither was read for a bound step.
DG=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# nrow <id> <step> <line>: a narrowing row quoting a pinned brief's line.
nrow() {
    jq -nc --arg i "$1" --arg s "$2" --arg w "$3" --arg dg "$DG" '{standing: $i, kind: "narrowing", on: $s, until: "",
        what: $w, owner: "", relayed_by: "", set: "2026-09-26T10:00Z", source: "pinned worker \($dg)"}'
}
# run_with <session> <standing-json-array>: a run that has found its record,
# the record holding those Standing rows beside the brief they pin.
run_with() {
    found_session "$1" "$(roadmap_vars plugin-system)"
    seed_session "$1" "$(record_json roadmap plugin-system | jq -c --arg dg "$DG" --argjson st "$2" \
        '.run = [{key: "briefs", value: "worker \($dg)", set_by: "coord", set: "2026-09-26T10:00Z"}] | .standing = $st')" \
        || bad "the record of $1 is seeded"
}
# read_s <session> [args...]: a fresh read for the run, its detail in $T/d.json.
read_s() {
    local s=$1
    shift
    rm -f "$T/d.json"
    seen "$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$s" --instance-root "$IN" --workspace-root "$WS" \
        --no-seal --detail "$T/d.json" "$@" 2>"$T/err")"
}
note() { jq -r '.grant_check.note // "none"' "$T/d.json" 2>/dev/null; }
GF=coordinate-plugin-system-20260926T090000Z
run_with "$GF" '[]'
TODAY_D="readable merge:confirm close:confirm teardown:confirm release:confirm"

gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
eq "grant-first: held, decider session, exclusion off: merge, close and release are the session's" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... from the grant, with no note" "grant grant grant none" \
    "$(jq -r '"\(.steps.merge.source) \(.steps.close.source) \(.steps.release.source)"' "$T/d.json") $(note)"
answer "$(bound_doc close-issue autonomous)"
eq "grant-first: not held: merge and release go to the escalation target (deny)" \
    "readable merge:deny close:permit teardown:confirm release:deny" "$(read_s "$GF")"
answer "$(bound_doc "$ALL3" autonomous | jq -c '.points[].decider = "dispatcher"')"
eq "grant-first: decider dispatcher sends each step to the escalation target (deny)" \
    "readable merge:deny close:deny teardown:confirm release:deny" "$(read_s "$GF")"
eq "  ... and says so" "level autonomous: merge-pr is settled by dispatcher, the escalation target" "$(jq -r .steps.merge.why "$T/d.json")"
answer "$(bound_doc "$ALL3" autonomous | jq -c '.points[].decider = "person"')"
eq "grant-first: decider person reserves each step (confirm)" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_s "$GF")"
eq "  ... from the grant" "grant level autonomous: close-issue is settled by person; reserved for a person" \
    "$(jq -r '"\(.steps.close.source) \(.steps.close.why)"' "$T/d.json")"
answer "$(bound_doc "$ALL3" autonomous | jq -c '.points[].author_exclusion = "on"')"
eq "grant-first: author exclusion on, decider session, sends each step to the escalation target (deny)" \
    "readable merge:deny close:deny teardown:confirm release:deny" "$(read_s "$GF")"
answer "$(bound_doc "$ALL3" autonomous)"
in_local "$(perm deny 'Bash(gh release create:*)')"
eq "grant-first: an explicit deny rule holds the step it names" \
    "readable merge:permit close:permit teardown:confirm release:deny" "$(read_s "$GF")"
eq "  ... as the workspace's, naming the rule" "workspace deny Bash(gh release create:*)" \
    "$(jq -r '.steps.release | "\(.source) \(.why)"' "$T/d.json")"
in_local "$(perm ask 'Bash(gh issue close *)')"
eq "grant-first: an explicit ask rule holds the step it names (confirm)" \
    "readable merge:permit close:confirm teardown:confirm release:permit" "$(read_s "$GF")"
rm -f "$IN/.claude/settings.local.json"

# A narrowing row per step: it holds that step alone, ahead of the grant's permit.
gate_fixture default
n=0
for pair in "merge|Keep merges for the dispatcher." "close|Don't close issues in this lane." "release|Cutting releases is the manager's."; do
    st=${pair%%|*} line=${pair#*|}
    n=$((n + 1))
    NR=coordinate-plugin-system-20260926T09100${n}Z
    run_with "$NR" "[$(nrow s1 "$st" "$line")]"
    want="readable merge:permit close:permit teardown:confirm release:permit"
    want=${want/$st:permit/$st:deny}
    eq "grant-first: a narrowing row on $st holds the $st step (deny)" "$want" "$(read_s "$NR")"
    eq "  ... its why naming the row and its step" "record narrowing row s1 holds the $st step" \
        "$(jq -r --arg s "$st" '.steps[$s] | "\(.source) \(.why)"' "$T/d.json")"
done
NM=coordinate-plugin-system-20260926T091500Z
run_with "$NM" "[$(nrow s1 merge "Keep merges for the dispatcher.")]"
# Under any answer that isn't bound, and with no niwa at all, a narrowing row
# still holds its own step over settings that allow it, and a step with no
# row keeps the settings' reading (#2811, #2807).
NREL=coordinate-plugin-system-20260926T091700Z
run_with "$NREL" "[$(nrow s1 release "Cutting releases is the manager's.")]"
NONE=coordinate-plugin-system-20260926T091800Z
run_with "$NONE" '[]'
fresh; in_settings '{"permissions":{"allow":["Bash(gh pr merge:*)","Bash(gh release create:*)"]}}'
ND='{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
RUA='{"schema":"niwa.authority.check/v1","state":"record-unusable","reason":"record-missing","dispatch_id":"dispatch-under-test","grant":[]}'
for st in record-unusable not-dispatched absent; do
    case $st in
        record-unusable) answer "$RUA"; how="PATH=$STUB:$PATH" ;;
        not-dispatched) answer "$ND"; how="PATH=$STUB:$PATH" ;;
        absent) how="PATH=$NOPATH" ;;
    esac
    rn() { rm -f "$T/d.json"; seen "$(env CLAUDE_CODE_SESSION_ID=$SID "$how" bash "$PRD" --session "$1" --instance-root "$IN" \
        --workspace-root "$WS" --no-seal --detail "$T/d.json" 2>"$T/err")"; }
    eq "$st: a merge narrowing row holds the merge over settings that allow it" \
        "merge:deny" "$(rn "$NM" | grep -o 'merge:[a-z]*')"
    eq "  ... its why naming the row" "record narrowing row s1 holds the merge step" \
        "$(jq -r '.steps.merge | "\(.source) \(.why)"' "$T/d.json")"
    eq "$st: a release narrowing row holds the release over settings that allow it" \
        "release:deny" "$(rn "$NREL" | grep -o 'release:[a-z]*')"
    eq "$st: with no row the settings decide the merge and the release" \
        "merge:permit release:permit" "$(rn "$NONE" | grep -o 'merge:[a-z]*\|release:[a-z]*' | tr '\n' ' ' | sed 's/ $//')"
done
gate_fixture default
answer "$(bound_doc "$ALL3" autonomous)"
eq "with no --session no row is read and the grant decides" "readable merge:permit close:permit teardown:confirm release:permit" "$(read_grant)"
run_with "$NM" "[$(nrow s1 merge "Keep merges for the dispatcher."), $(nrow s2 close "Don't close issues in this lane.")]"
jq -c '.[1].kind = "no-such-kind"' "$KOTO_STORE/context/$NM/record/standing" > "$T/standing.bad"
koto context add "$NM" record/standing < "$T/standing.bad"
eq "rows that can't be read leave every step the grant decides unread" \
    "unread merge:unread close:unread teardown:confirm release:unread" "$(read_s "$NM")"
eq "  ... saying why" "the run record's narrowing rows couldn't be read" "$(jq -r .steps.close.why "$T/d.json")"
in_settings "$(perm deny 'Bash(gh pr merge:*)')"
eq "  ... while a deny rule stays deny" "unread merge:deny close:unread teardown:confirm release:unread" "$(read_s "$NM")"
# The record lookup runs under the rows' time bound: a session with no found
# record whose lookup outlasts it (a koto that answers the lookup's reads late)
# leaves the rows unread, never read as none.
gate_fixture default
answer "$(bound_doc "$ALL3" autonomous)"
NF=coordinate-plugin-system-20260926T091600Z
log_new "$NF" "$(roadmap_vars plugin-system)"
eq "a session with no found record has no rows: the grant decides" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$NF")"
printf '#!/bin/sh\ncase "$1 $2" in "context exists"|"context list") sleep 4 ;; esac\nexec "%s" "$@"\n' "$(command -v koto)" > "$T/slow-koto"
chmod +x "$T/slow-koto"
eq "  ... while a record lookup past POSTURE_RULES_SECONDS leaves those steps unread" \
    "unread merge:unread close:unread teardown:confirm release:unread" "$(KOTO_BIN="$T/slow-koto" POSTURE_RULES_SECONDS=1 read_s "$NF")"
eq "  ... its why saying it ran out of time" "reading the run record's narrowing rows ran past its 1-second limit" \
    "$(jq -r .steps.merge.why "$T/d.json")"

echo "== the narrowing rows of a long record (shirabe#2987) =="
# A record of 300 entries holding relayed rows (an approval and a pause) and
# a rule citing a decision beside its narrowing row. Each stand-in koto
# context call takes KOTO_CALL_DELAY. The call log, not the time taken, shows
# that no entry and no decision was read: a listing reads several entries at
# once, so it could fit inside the default bound.
gate_fixture default
answer "$(bound_doc "$ALL3" autonomous)"
rrow() { # rrow <id> <kind> <on> <until>: a relayed row, its Source empty
    jq -nc --arg i "$1" --arg k "$2" --arg o "$3" --arg u "$4" '{standing: $i, kind: $k, on: $o, until: $u,
        what: "ship the docs first", owner: "the human", relayed_by: "the process owner", set: "2026-09-26T10:00Z", source: ""}'
}
DROW='{"standing":"s4","kind":"rule","on":"","until":"","what":"Merge only on a green board.","owner":"","relayed_by":"","set":"2026-09-26T10:00Z","source":"decision coordinate-roadmap-rules-20261001T100000Z 000000000007"}'
long_run() { # long_run <session> <standing-json-array>
    local i k
    run_with "$1" "$2"
    mkdir -p "$KOTO_STORE/context/$1/record/entries"
    for ((i = 1; i <= 300; i++)); do
        printf -v k '%06d' "$i"
        printf '{"n":%d,"stamp":"2026-09-26T10:00Z","kind":"note","text":"entry %d"}\n' "$i" "$i" \
            > "$KOTO_STORE/context/$1/record/entries/$k"
    done
}
LONG=coordinate-plugin-system-20260926T092000Z
long_run "$LONG" "[$(rrow s1 approval "" ""), $(rrow s2 pause "Feature 3" lifted), $(nrow s3 merge "Keep merges for the dispatcher."), $DROW]"
: > "$KOTO_STORE/calls"
got=$(KOTO_CALL_DELAY=0.1 read_s "$LONG")
eq "a long record: its narrowing row holds the merge and the grant decides the rest" \
    "a narrowing row, the grant, the grant" \
    "$(jq -r '[.steps.merge, .steps.close, .steps.release] | map(if .source == "record" then "a narrowing row" elif .source == "grant" then "the grant" else .why end) | join(", ")' "$T/d.json")"
eq "  ... and its rows are read inside the default bound" "readable merge:deny close:permit teardown:confirm release:permit" "$got"
eq "  ... by no read of an entry" 0 "$(grep -c 'record/entries' "$KOTO_STORE/calls")"
eq "  ... and none of a decision" 0 "$(grep -c '^decisions' "$KOTO_STORE/calls")"
# Ended, the same row on the same record holds nothing.
db_init # the write asks for the repository's visibility
RS_SESSION=$LONG bash "$HERE/state-stored-set.sh" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks --end s3 --by "the human" > /dev/null 2> "$T/end.err"
eq "  ... and once the row is ended the grant decides the merge too" \
    "0 readable merge:permit close:permit teardown:confirm release:permit" "$? $(read_s "$LONG")"
LONGN=coordinate-plugin-system-20260926T092100Z
long_run "$LONGN" "[$(rrow s1 approval "" "")]"
eq "a long record with a relayed row and no narrowing row leaves the grant to decide" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(KOTO_CALL_DELAY=0.1 read_s "$LONGN")"
# A narrowing row whose Source isn't `pinned` (a relayed one's is empty) and
# rows that don't parse are refused by the record, and a failed get isn't an
# answer: the rows stay unread, never read as none.
BADN=coordinate-plugin-system-20260926T092200Z
UNREAD="unread merge:unread close:unread teardown:confirm release:unread the run record's narrowing rows couldn't be read"
good_row() { # good_row <label>: the undamaged row, read first, holds its step
    koto context add "$BADN" record/standing < "$T/standing.good"
    eq "before $1, the good row holds the merge" \
        "readable merge:deny close:permit teardown:confirm release:permit" "$(read_s "$BADN")"
}
bad_rows() { # bad_rows <label>: the good row, then $T/standing.bad in its place
    good_row "$1"
    koto context add "$BADN" record/standing < "$T/standing.bad"
    eq "$1 leaves the steps unread" "$UNREAD" "$(read_s "$BADN") $(jq -r .steps.merge.why "$T/d.json")"
}
run_with "$BADN" "[$(nrow s1 merge "Keep merges for the dispatcher.")]"
cp "$KOTO_STORE/context/$BADN/record/standing" "$T/standing.good"
jq -c '.[0].source = "" | .[0].relayed_by = "the process owner"' "$T/standing.good" > "$T/standing.bad"
bad_rows "a relayed narrowing row"
jq -c '.[0].source = "decision coordinate-roadmap-rules-20261001T100000Z 000000000007"' "$T/standing.good" > "$T/standing.bad"
bad_rows "a narrowing row citing a decision"
printf '[{"standing":"s1","kind":"narr' > "$T/standing.bad"
bad_rows "a record whose rows don't parse"
good_row "a rows read koto fails"
printf '#!/bin/sh\ncase "$*" in "context get "*record/standing*) exit 3 ;; esac\nexec "%s" "$@"\n' "$(command -v koto)" > "$T/no-rows"
chmod +x "$T/no-rows"
eq "a rows read koto fails leaves the steps unread" "$UNREAD" \
    "$(KOTO_BIN="$T/no-rows" read_s "$BADN") $(jq -r .steps.merge.why "$T/d.json")"
# The record lookup before the rows, failing outright rather than in time.
printf '#!/bin/sh\n[ "$1 $2" = "session dir" ] && exit 3\nexec "%s" "$@"\n' "$(command -v koto)" > "$T/no-lookup"
chmod +x "$T/no-lookup"
eq "a record lookup that fails outright leaves the steps unread" "$UNREAD" \
    "$(KOTO_BIN="$T/no-lookup" read_s "$BADN") $(jq -r .steps.merge.why "$T/d.json")"
# A rows read past the bound holds the steps as a failed one does, and its
# why says it ran out of time.
printf '#!/bin/sh\ncase "$*" in *record/standing*) sleep 6 ;; esac\nexec "%s" "$@"\n' "$(command -v koto)" > "$T/slow-rows"
chmod +x "$T/slow-rows"
eq "a rows read past POSTURE_RULES_SECONDS leaves the steps unread" \
    "unread merge:unread close:unread teardown:confirm release:unread" "$(KOTO_BIN="$T/slow-rows" POSTURE_RULES_SECONDS=2 read_s "$LONGN")"
eq "  ... its why saying it ran out of time" "reading the run record's narrowing rows ran past its 2-second limit" \
    "$(jq -r .steps.merge.why "$T/d.json")"

echo "== the posture read fresh at each step =="
gate_fixture default
answer "$(bound_doc "$ALL3" autonomous)"
eq "fresh read: a held merge-pr is the session's at the first step" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
answer "$(bound_doc close-issue,cut-release autonomous)"
eq "fresh read: merge-pr withdrawn before the next step is seen there (deny)" \
    "readable merge:deny close:permit teardown:confirm release:permit" "$(read_s "$GF")"
answer '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
eq "fresh read: no grant at the first step reads today's settings" "$TODAY_D" "$(read_s "$GF")"
answer "$(bound_doc "$ALL3" autonomous)"
eq "fresh read: a grant added before the next step is seen there (permit)" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"

echo "== the skipped-lookup note =="
# Every answer that isn't a usable bound one reads today's settings, the
# detail noting why; the token never carries the note.
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
skipped() { # skipped <label> <reason> <token>
    eq "skipped: $1 reads today's settings" "$TODAY_D" "$3"
    eq "  ... noted grant lookup skipped: $2" "grant lookup skipped: $2" "$(note)"
}
read_env() { # read_env <env assignment>...: a read under exactly those variables
    rm -f "$T/d.json"
    seen "$(env "$@" bash "$PRD" --session "$GF" --instance-root "$IN" --workspace-root "$WS" --no-seal --detail "$T/d.json" 2>"$T/err")"
}
skipped "niwa absent" "niwa not found" "$(read_env CLAUDE_CODE_SESSION_ID=$SID PATH="$NOPATH")"
eq "  ... keeping niwa: absent for the callers" "skipped absent" "$(jq -r '.grant_check | "\(.lookup) \(.niwa)"' "$T/d.json")"
skipped "no session id" "no session id" "$(read_env PATH="$STUB:$PATH")"
skipped "a malformed session id" "no session id" "$(read_env CLAUDE_CODE_SESSION_ID='-x;y' PATH="$STUB:$PATH")"
rm -f "$T/d.json"
skipped "no instance root" "no instance root" \
    "$(seen "$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$GF" --workspace-root "$WS" --no-seal --detail "$T/d.json" 2>"$T/err")")"
mode exit1
skipped "niwa exiting non-zero" "niwa error" "$(read_s "$GF")"
eq "  ... keeping lookup: failed for the callers" "failed" "$(jq -r .grant_check.lookup "$T/d.json")"
mode hang
skipped "a timeout" "niwa error" "$(NIWA_LOOKUP_SECONDS=1 read_s "$GF")"
answer 'not json'
skipped "unparsable output" "niwa error" "$(read_s "$GF")"
answer '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
skipped "state not-dispatched" "niwa error" "$(read_s "$GF")"
eq "  ... keeping lookup: answered and the state for the callers" "answered not-dispatched" "$(jq -r '.grant_check | "\(.lookup) \(.state)"' "$T/d.json")"
answer "$RU"
eq "skipped: state record-unusable reads as today, merge and release included" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_s "$GF")"
eq "  ... noted grant lookup skipped: niwa error" "grant lookup skipped: niwa error" "$(note)"
for patch in '.points[0].decider = "owner"' '.level = "relaxed"' '.grant[0].authority = "push-tag"' 'del(.level)' \
             '.session = {session_id: "another-session", instance: "coordinator-instance"}' '.session = "not-an-object"'; do
    answer "$(bound_doc "$ALL3" autonomous | jq -c "$patch")"
    skipped "a bound answer with [$patch]" "niwa error" "$(read_s "$GF")"
done
answer "$(bound_doc "$ALL3" autonomous | jq -c --arg s "$SID" '.session = {session_id: $s, instance: "inst"}')"
eq "a bound answer naming this session counts" "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... with no note" "none" "$(note)"

echo "== no token is consulted =="
# The read never consults a token, a login or gh auth: gh logs any call.
mkdir -p "$T/ghstub"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/gh.calls"\nexit 1\n' "$T" > "$T/ghstub/gh"
chmod +x "$T/ghstub/gh"
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
rm -f "$T/gh.calls"
A=$(seen "$(env -u GH_TOKEN -u GITHUB_TOKEN CLAUDE_CODE_SESSION_ID=$SID PATH="$T/ghstub:$STUB:$PATH" \
    bash "$PRD" --session "$GF" --instance-root "$IN" --workspace-root "$WS" --no-seal --detail "$T/tok-unset.json" 2>"$T/err")")
B=$(seen "$(env GH_TOKEN=not-a-real-token-other-account CLAUDE_CODE_SESSION_ID=$SID PATH="$T/ghstub:$STUB:$PATH" \
    bash "$PRD" --session "$GF" --instance-root "$IN" --workspace-root "$WS" --no-seal --detail "$T/tok-other.json" 2>"$T/err")")
eq "GH_TOKEN unset and set to another account's token give the same token" "$A" "$B"
cmp -s "$T/tok-unset.json" "$T/tok-other.json" && ok "  ... and the same detail" \
    || bad "  ... and the same detail" "$(diff "$T/tok-unset.json" "$T/tok-other.json" | head -5)"
[ -e "$T/gh.calls" ] && bad "  ... and gh is never run" "$(cat "$T/gh.calls")" || ok "  ... and gh is never run"

echo "== the own-worker teardown rule =="
# A run that dispatched dsp-own (its leg key carries the dispatch id) and, for
# the cases that need it, holds a sealed teardown verdict for that worker with
# its handoff link. Today's teardown under this fixture is confirm.
URL="https://github.com/acme/widgets/pull/600#issuecomment-1001"
leg() { # leg <session> <dispatch id>
    jq -nc --arg d "$2" '{request: "req-1", leg: "leg-1", state: "open", child: "w5", dispatch_id: $d}' \
        | koto context add "$1" legs/req-1/leg-1
}
handoff() { # handoff <session> <dispatch id>: the sealed teardown verdict naming that worker
    local ks tok
    log_to "$1" reconcile teardown_handoff
    printf 'ready\ntopic w5\ninstance tsuku+w5 /ws/tsuku+w5\npr acme/widgets#600 %s\nhandoff %s\ndispatch %s\ninventory sealed:3:%064d\n' \
        "$SHA_MAIN" "$URL" "$2" 0 > "$T/verdict"
    ks=$(bash "$HERE/coord-log.sh" seal --session "$1" --state teardown_handoff --file "$T/verdict" --key teardown_handoff) || bad "the verdict of $1 is sealed"
    tok=$(bash "$HERE/coord-log.sh" seal --session "$1" --state teardown_handoff --token "handoff-ready keyseal:${ks#sealed:}") || bad "the token of $1 is sealed"
    log_capture "$1" TEARDOWN_HANDOFF "$tok"
    printf 'w5' | koto context add "$1" teardown_topic
}
OWN=coordinate-plugin-system-20260926T092000Z
run_with "$OWN" '[]'; leg "$OWN" dsp-own; handoff "$OWN" dsp-own
bash "$HERE/teardown-handoff.sh" read --session "$OWN" > "$T/handoff.out" 2>"$T/err" \
    && ok "the fixture's verdict reads back through teardown-handoff.sh read" || bad "the fixture's verdict reads back through teardown-handoff.sh read" "$(cat "$T/err")"
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
eq "teardown: own worker, handoff written, bound: the session's step (permit)" \
    "readable merge:permit close:permit teardown:permit release:permit" "$(read_s "$OWN" --teardown-of dsp-own)"
eq "  ... from the own-worker rule" "grant the own-worker teardown rule: this session dispatched dsp-own and its handoff is written" \
    "$(jq -r '.steps.teardown | "\(.source) \(.why)"' "$T/d.json")"
eq "teardown: the same run without the flag reads today's" "confirm" "$(read_s "$OWN" | sed 's/.*teardown:\([a-z]*\).*/\1/')"
OTHER=coordinate-plugin-system-20260926T092100Z
run_with "$OTHER" '[]'; leg "$OTHER" dsp-own; handoff "$OTHER" dsp-theirs
eq "teardown: a worker another session dispatched is not covered (today's)" "confirm" \
    "$(read_s "$OTHER" --teardown-of dsp-theirs | sed 's/.*teardown:\([a-z]*\).*/\1/')"
NOHO=coordinate-plugin-system-20260926T092200Z
run_with "$NOHO" '[]'; leg "$NOHO" dsp-own
eq "teardown: own worker whose handoff isn't written is not covered (today's)" "confirm" \
    "$(read_s "$NOHO" --teardown-of dsp-own | sed 's/.*teardown:\([a-z]*\).*/\1/')"
TNR=coordinate-plugin-system-20260926T092300Z
run_with "$TNR" "[$(nrow s1 teardown "Do not tear down your workers.")]"; leg "$TNR" dsp-own; handoff "$TNR" dsp-own
eq "teardown: a teardown narrowing row holds the step (deny)" "deny record narrowing row s1 holds the teardown step" \
    "$(read_s "$TNR" --teardown-of dsp-own | sed 's/.*teardown:\([a-z]*\).*/\1/') $(jq -r '.steps.teardown | "\(.source) \(.why)"' "$T/d.json")"
in_local "$(perm deny 'Bash(niwa destroy:*)')"
eq "teardown: an explicit deny rule on niwa destroy holds the step (deny)" "deny" \
    "$(read_s "$OWN" --teardown-of dsp-own | sed 's/.*teardown:\([a-z]*\).*/\1/')"
in_local "$(perm ask 'Bash(claude rm:*)')"
eq "teardown: an explicit ask rule holds the step (confirm)" "confirm" \
    "$(read_s "$OWN" --teardown-of dsp-own | sed 's/.*teardown:\([a-z]*\).*/\1/')"
rm -f "$IN/.claude/settings.local.json"
eq "teardown: with no niwa the reading is today's" "confirm" \
    "$(seen "$(CLAUDE_CODE_SESSION_ID=$SID PATH="$NOPATH" bash "$PRD" --session "$OWN" --instance-root "$IN" --workspace-root "$WS" --no-seal --teardown-of dsp-own 2>"$T/err")" | sed 's/.*teardown:\([a-z]*\).*/\1/')"
answer '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
eq "teardown: under a non-bound answer the reading is today's" "confirm" \
    "$(read_s "$OWN" --teardown-of dsp-own | sed 's/.*teardown:\([a-z]*\).*/\1/')"
bash "$PRD" --session "$OWN" --no-seal --teardown-of '-x;y' >/dev/null 2>&1
eq "a malformed --teardown-of is a usage error" 64 "$?"

echo "== a record lookup koto can't answer (shirabe#2998) =="
# A run whose record was carried in, before its own find has run: its rows are
# in force, and its lookup asks koto. A read that fails leaves the rows unread,
# never read as none.
LOOK=coordinate-plugin-system-20260926T092400Z
MROW="[$(nrow s1 merge "Do not merge.")]"
# carried_run <marker key> <marker value>
carried_run() {
    rm -rf "$KOTO_STORE/sessions/$LOOK" "$KOTO_STORE/context/$LOOK"
    run_with "$LOOK" "$MROW"
    log_new "$LOOK" "$(roadmap_vars plugin-system)"
    log_to "$LOOK" start_posture record_find
    printf '%s' "$2" | koto context add "$LOOK" "$1"
    leg "$LOOK" dsp-own; handoff "$LOOK" dsp-own
}
HELD_D="readable merge:deny close:permit teardown:permit release:permit"
UNREAD_D="unread merge:unread close:unread teardown:unread release:unread"
gate_fixture default; answer "$(bound_doc "$ALL3" autonomous)"
in_local "$(perm allow 'Bash(gh pr merge:*)')"
carried_run koto/superseded-carry-complete true
eq "a carried record's row holds the merge when koto answers" "$HELD_D" "$(read_s "$LOOK" --teardown-of dsp-own)"
for key in record/meta koto/superseded-carry-complete; do
    koto_failing "$T/failing-koto" "$key"
    eq "a koto that can't read $key leaves merge, close, release and teardown unread" "$UNREAD_D" \
        "$(KOTO_BIN="$T/failing-koto" read_s "$LOOK" --teardown-of dsp-own)"
done
carried_run coord/source.json '{"imported":true}'
eq "an imported record's row holds the merge when koto answers" "$HELD_D" "$(read_s "$LOOK" --teardown-of dsp-own)"
koto_failing "$T/failing-koto" coord/source.json
eq "a koto that can't read coord/source.json leaves merge, close, release and teardown unread" "$UNREAD_D" \
    "$(KOTO_BIN="$T/failing-koto" read_s "$LOOK" --teardown-of dsp-own)"
printf '#!/bin/sh\ncase "$*" in "context list "*" record/meta") echo "[\\"record/meta"; exit 0 ;; esac\nexec "%s" "$@"\n' "$(command -v koto)" > "$T/failing-koto"
eq "a koto whose listing isn't valid JSON leaves merge, close, release and teardown unread" "$UNREAD_D" \
    "$(KOTO_BIN="$T/failing-koto" read_s "$LOOK" --teardown-of dsp-own)"
log_key "$LOOK" added record/meta
koto_unlisting "$T/unlisting-koto" record/meta
eq "a log and a listing that disagree leave merge, close, release and teardown unread" "$UNREAD_D" \
    "$(KOTO_BIN="$T/unlisting-koto" read_s "$LOOK" --teardown-of dsp-own)"
rm -rf "$KOTO_STORE/context/$LOOK/record" "$KOTO_STORE/context/$LOOK/coord"
log_key "$LOOK" removed record/meta
eq "a session that really has no record still has no rows" \
    "readable merge:permit close:permit teardown:permit release:permit" "$(read_s "$LOOK" --teardown-of dsp-own)"
# The run's own sealed find, its check killed under it.
run_with "$LOOK" "$MROW"; leg "$LOOK" dsp-own; handoff "$LOOK" dsp-own
eq "a found record's row holds the merge" "$HELD_D" "$(read_s "$LOOK" --teardown-of dsp-own)"
tool_killed "$T/killed-entry" jq 'select(.seq =='
eq "a jq killed in the find's seal check leaves merge, close, release and teardown unread" "$UNREAD_D" \
    "$(PATH="$T/killed-entry:$PATH" read_s "$LOOK" --teardown-of dsp-own)"
rm -f "$IN/.claude/settings.local.json"

echo "== the launch's permission mode =="
# A session launched with --permission-mode bypassPermissions carries no
# defaultMode in its settings; Claude Code records the mode in the session's
# transcript. Only teardown reads it.
THOME="$T/thome"
transcript() { # transcript <mode>...: the session's transcript, one permission-mode entry per mode
    rm -rf "$THOME"; mkdir -p "$THOME/.claude/projects/-inst"
    for m in "$@"; do
        jq -nc --arg m "$m" '{type: "permission-mode", permissionMode: $m, sessionId: "x"}'
        jq -nc '{type: "user", message: {role: "user", content: "secret words stay unread"}}'
    done > "$THOME/.claude/projects/-inst/$SID.jsonl"
}
read_launch() { # read_launch [env assignment]: niwa absent, the transcript's HOME
    seen "$(env HOME="$THOME" "$@" PATH="$NOPATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal 2>"$T/err")"
}
fresh; transcript bypassPermissions
eq "a launch in bypass mode lets the coordinator tear down its own worker" \
    "readable merge:confirm close:confirm teardown:permit release:confirm" "$(read_launch CLAUDE_CODE_SESSION_ID=$SID)"
eq "  ... found through the koto anchor too" \
    "readable merge:confirm close:confirm teardown:permit release:confirm" "$(read_launch KOTO_ANCHOR="anchor-$SID")"
transcript bypassPermissions default
eq "the latest mode the transcript records is the one read" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_launch CLAUDE_CODE_SESSION_ID=$SID)"
transcript bypassPermissions
in_settings "$(perm ask 'Bash(niwa destroy:*)')"
eq "an ask rule on teardown still confirms it in a bypass launch" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_launch CLAUDE_CODE_SESSION_ID=$SID)"
fresh
eq "with no session id the settings' defaultMode stands" \
    "readable merge:confirm close:confirm teardown:confirm release:confirm" "$(read_launch)"

echo "== sealing =="
fresh
S=coordinate-plugin-system-20260926T080000Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
OUT=$(bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" 2>"$T/err")
seen "$OUT" > /dev/null
case "$OUT" in "readable merge:confirm close:confirm teardown:confirm release:confirm sealed:"*) ok "the verdict is sealed" ;; *) bad "the verdict is sealed" "$OUT $(cat "$T/err")" ;; esac
bash "$HERE/coord-log.sh" check --session "$S" --state start_posture --sealed "$OUT" && ok "the seal checks" || bad "the seal checks"
eq "the detail names each step's verdict" confirm "$(jq -r .steps.merge.verdict "$KOTO_STORE/context/$S/coord/posture.json")"
jq -e 'tostring | contains("env") | not' "$KOTO_STORE/context/$S/coord/posture.json" >/dev/null && ok "the detail carries no env block" || bad "the detail carries no env block"
eq "with no grant every step's source is the workspace" workspace,workspace,workspace,workspace \
    "$(jq -r '[.steps[].source] | join(",")' "$KOTO_STORE/context/$S/coord/posture.json")"

gate_fixture; answer "$(bound_doc merge-pr,close-issue autonomous)"
S=coordinate-plugin-system-20260926T080500Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
OUT=$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" 2>"$T/err")
seen "$OUT" > /dev/null
case "$OUT" in "readable merge:permit close:permit teardown:permit release:deny sealed:"*) ok "a bound verdict is sealed" ;; *) bad "a bound verdict is sealed" "$OUT $(cat "$T/err")" ;; esac
D="$KOTO_STORE/context/$S/coord/posture.json"
eq "the grant's steps record source=grant" "merge=grant close=grant teardown=workspace release=grant" \
    "$(jq -r '[.steps | to_entries[] | "\(.key)=\(.value.source)"] | join(" ")' "$D")"
eq "a missing authority's reason names what the grant holds and lacks" "the grant holds merge-pr,close-issue; needs cut-release" \
    "$(jq -r .steps.release.why "$D")"
eq "the detail keeps the lookup's state, grant and parent" "bound merge-pr,close-issue coordinator-instance" \
    "$(jq -r '.grant_check | "\(.state) \(.grant | join(",")) \(.parent.instance)"' "$D")"
# A rule stricter than the grant's answer decides the step, so the step stays
# the workspace's, with the rule as its reason.
ws_settings "$(perm deny 'Bash(gh pr merge:*)')"
S=coordinate-plugin-system-20260926T081000Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
OUT=$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" 2>"$T/err")
seen "$OUT" > /dev/null
D="$KOTO_STORE/context/$S/coord/posture.json"
eq "a deny rule that beats the grant keeps the merge step the workspace's" "deny workspace deny Bash(gh pr merge:*)" \
    "$(jq -r '.steps.merge | "\(.verdict) \(.source) \(.why)"' "$D")"
eq "the steps the grant still decides keep source=grant" "grant grant" "$(jq -r '"\(.steps.close.source) \(.steps.release.source)"' "$D")"

echo "== the run's role =="
# A role never reaches an allowance (PRD R14; the design's Phase 6): the same
# run, its record holding a role row of manager and then of director, prints
# the same verdict, sealed and bare, writes the same detail and asks niwa the
# same question, which niwa answers the same way.
gate_fixture; answer "$(bound_doc merge-pr,close-issue autonomous)"
S=coordinate-plugin-system-20260926T081500Z
log_new "$S" "$(roadmap_vars plugin-system)"
log_to "$S" start start_posture
D="$KOTO_STORE/context/$S/coord/posture.json"
role_read() { # role_read <role>: seed the run's role row, read its posture, keep each answer under $T/role-<role>.*
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c --arg r "$1" '.run = [{key: "role", value: $r, set_by: "the human", set: "2026-09-26T07:00Z"}]')" \
        || bad "the record is seeded with role $1"
    rm -f "$T/niwa.calls" "$D"
    CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" > "$T/role-$1.sealed" 2>"$T/err"
    CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --session "$S" --instance-root "$IN" --workspace-root "$WS" --no-seal > "$T/role-$1.bare" 2>>"$T/err"
    cp "$D" "$T/role-$1.detail" 2>/dev/null || : > "$T/role-$1.detail"
    cp "$T/niwa.calls" "$T/role-$1.calls" 2>/dev/null || : > "$T/role-$1.calls"
    PATH="$STUB:$PATH" niwa authority check --json --session "$SID" -C "$IN" --point merge-pr --point close-issue --point cut-release > "$T/role-$1.niwa"
    eq "the record holds role $1" "$1" "$(jq -r '.[] | select(.key == "role") | .value' "$KOTO_STORE/context/$S/record/run")"
}
role_read manager
role_read director
eq "the manager read prints the bound verdict" "readable merge:permit close:permit teardown:permit release:deny" "$(cat "$T/role-manager.bare")"
eq "  ... writes the detail and asks niwa once per read" "grant 2" \
    "$(jq -r .steps.merge.source "$T/role-manager.detail") $(wc -l < "$T/role-manager.calls" | tr -d ' ')"
for k in sealed bare detail calls niwa; do
    cmp -s "$T/role-manager.$k" "$T/role-director.$k" && ok "manager and director read byte-identical: $k" \
        || bad "manager and director read byte-identical: $k" "$(diff "$T/role-manager.$k" "$T/role-director.$k" | head -5)"
done

echo "== the gate table =="
# niwa lists the gate operations under each point and marks the ones the
# workspace's [gate] table denies refused, with the table entry as source.
# gate_op <point> <operation> <refused>: a jq patch adding one operation.
gate_op() {
    printf '(.points[] | select(.point == "%s") | .operations) += [{operation: "%s"%s}]' "$1" "$2" \
        "$([ "$3" = true ] && printf ', refused: true, source: "[gate.operations] %s", reason: "%s is mapped to deny"' "$2" "$2" \
            || printf ', decider: "session"')"
}
gate_doc() { # gate_doc <patch>...: the all-held autonomous answer with each patch applied
    local d
    d=$(bound_doc "$ALL3" autonomous)
    for p in "$@"; do d=$(printf '%s' "$d" | jq -c "$p"); done
    printf '%s' "$d"
}
gate_fixture default
answer "$(gate_doc "$(gate_op merge-pr pr-merge true)" '(.points[] | select(.point == "merge-pr")) |= (.refused = true | .decider = "person" | .author_exclusion = "on" | .source = "pr-merge is mapped to deny")')"
eq "gate table: a refused pr-merge denies the merge ahead of the grant's permit" \
    "readable merge:deny close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... with source gate-table, naming pr-merge and the table entry" \
    "gate-table|gate table denies pr-merge: [gate.operations] pr-merge, pr-merge is mapped to deny" \
    "$(jq -r '.steps.merge | "\(.source)|\(.why)"' "$T/d.json")"
eq "  ... and the refused operation listed in gate_denies" "merge-pr/pr-merge" \
    "$(jq -r '[.grant_check.gate_denies[] | "\(.point)/\(.operation)"] | join(",")' "$T/d.json")"
in_local "$(perm deny 'Bash(gh pr merge:*)')"
eq "  ... a deny rule naming the merge keeps the gate table's deny on the tie" "deny gate-table" \
    "$(read_s "$GF" >/dev/null; jq -r '.steps.merge | "\(.verdict) \(.source)"' "$T/d.json")"
rm -f "$IN/.claude/settings.local.json"
answer "$(gate_doc "$(gate_op merge-pr pr-merge false)")"
eq "gate table: a pr-merge the table doesn't deny leaves the grant's permit" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... and gate_denies empty" "0 grant" "$(jq -r '"\(.grant_check.gate_denies | length) \(.steps.merge.source)"' "$T/d.json")"

# A close's two operations can differ: only the one the close runs decides.
answer "$(gate_doc "$(gate_op close-issue issue-close true)" "$(gate_op close-issue pr-close false)")"
eq "partial close: --operation issue-close reads the denied operation (deny)" \
    "readable merge:permit close:deny teardown:confirm release:permit" "$(read_s "$GF" --operation issue-close)"
eq "  ... naming the deny" "gate-table|gate table denies issue-close: [gate.operations] issue-close, issue-close is mapped to deny" \
    "$(jq -r '.steps.close | "\(.source)|\(.why)"' "$T/d.json")"
eq "partial close: --operation pr-close reads the grant's permit" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF" --operation pr-close)"
eq "  ... from the grant" "grant" "$(jq -r .steps.close.source "$T/d.json")"
eq "partial close: with no --operation close is the grant's permit" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... with issue-close listed in gate_denies" "close-issue/issue-close" \
    "$(jq -r '[.grant_check.gate_denies[] | "\(.point)/\(.operation)"] | join(",")' "$T/d.json")"
answer "$(gate_doc "$(gate_op close-issue issue-close true)" "$(gate_op close-issue pr-close true)")"
eq "a close with both operations refused is denied with no --operation" \
    "readable merge:permit close:deny teardown:confirm release:permit" "$(read_s "$GF")"
answer "$(gate_doc "$(gate_op cut-release release-create true)")"
eq "gate table: a refused release-create denies the release" \
    "readable merge:permit close:permit teardown:confirm release:deny" "$(read_s "$GF")"
eq "  ... with source gate-table" "gate-table" "$(jq -r .steps.release.source "$T/d.json")"
answer "$(gate_doc "$(gate_op merge-pr pr-merge true)" '.grant = []')"
read_s "$GF" >/dev/null
eq "with nothing held, a refused pr-merge still names the gate table" \
    "deny gate-table" "$(jq -r '.steps.merge | "\(.verdict) \(.source)"' "$T/d.json")"
code=$(CLAUDE_CODE_SESSION_ID=$SID PATH="$STUB:$PATH" bash "$PRD" --instance-root "$IN" --workspace-root "$WS" --no-seal --operation merge >/dev/null 2>&1; echo $?)
eq "--operation takes only issue-close or pr-close" 64 "$code"

answer "$(gate_doc '.gate_table = "unreadable"')"
eq "an unreadable gate table denies merge, close and release" \
    "readable merge:deny close:deny teardown:confirm release:deny" "$(read_s "$GF")"
eq "  ... each with source gate-table and the table named" \
    "gate-table gate-table gate-table|the gate table is unreadable; the gate refuses every operation" \
    "$(jq -r '"\(.steps.merge.source) \(.steps.close.source) \(.steps.release.source)|\(.steps.merge.why)"' "$T/d.json")"
eq "  ... and grant_check says so" "unreadable" "$(jq -r .grant_check.gate_table "$T/d.json")"
eq "  ... with --operation pr-close too" "deny gate-table" \
    "$(read_s "$GF" --operation pr-close >/dev/null; jq -r '.steps.close | "\(.verdict) \(.source)"' "$T/d.json")"

echo "== held-since times =="
answer "$(gate_doc '.grant |= map(if .authority == "merge-pr" then .since = "2026-09-26T08:00:00Z"
        elif .authority == "close-issue" then .since = "2026-09-20T07:00:00Z" | .since_at_or_before = true else . end)
    | .level_since = "2026-09-25T06:30:00Z" | .level_since_at_or_before = true')"
eq "a bound answer with since-when members still decides" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
eq "  ... carrying each held authority's since in grant_check.held" \
    "merge-pr@2026-09-26T08:00:00Z,close-issue@2026-09-20T07:00:00Z(or earlier),cut-release@unknown" \
    "$(jq -r '[.grant_check.held[] | "\(.authority)@\(.since // "unknown")\(if .since_at_or_before then "(or earlier)" else "" end)"] | join(",")' "$T/d.json")"
eq "  ... and the level's beside level" "autonomous 2026-09-25T06:30:00Z true" \
    "$(jq -r '.grant_check | "\(.level) \(.level_since) \(.level_since_at_or_before)"' "$T/d.json")"
eq "  ... while grant stays the list of names" "merge-pr,close-issue,cut-release" \
    "$(jq -r '.grant_check.grant | join(",")' "$T/d.json")"
for patch in '.grant[0].since = "yesterday"' '.grant[0].since = 1758873600' '.grant[0].since_at_or_before = "true"' \
             '.level_since = "2026-09-25"' '.level_since_at_or_before = 1' \
             "$(gate_op merge-pr pr-merge true) | .points[0].operations[0].refused = \"yes\"" \
             '.points[0].refused = "true"' '.gate_table = "broken"' '.gate_table = null' \
             "$(gate_op merge-pr push-all true)" "$(gate_op merge-pr pr-merge true) | .points[0].operations[0].source = 7" \
             "$(gate_op merge-pr pr-merge true) | .points[0].operations[0].reason = [\"x\"]" '.points[0].operations = "pr-merge"'; do
    answer "$(gate_doc "$patch")"
    skipped "a malformed member [$patch]" "niwa error" "$(read_s "$GF")"
done

echo "== dispatch reasons =="
# A reason given on the coordinator's own dispatch (reason_source dispatch)
# is carried, cleaned, into grant_check.reasons; a role's isn't, and neither
# is one that looks like a credential, which only names its authority in
# reasons_withheld. The token is assembled at run time so no token-shaped
# literal sits in the file.
FAKE_TOKEN="gh""p_abcdefghijklmnopqrstuvwxyz0123"
HOSTILE=$(jq -nr '"ship it \"now\"\n\u001b[31mred\u001b[0m\r\n$(touch /tmp/pwned) `id` \u202eevil\u202c " + ("x" * 5000)')
answer "$(gate_doc | jq -c --arg h "$HOSTILE" --arg tok "$FAKE_TOKEN" '.grant |= map(if .authority == "merge-pr" then .reason = $h | .reason_source = "dispatch"
        elif .authority == "close-issue" then .reason = "the role says so" | .reason_source = "role"
        else .reason = ("token " + $tok) | .reason_source = "dispatch" end)')"
eq "reasons: a bound answer with reasons still decides" \
    "readable merge:permit close:permit teardown:confirm release:permit" "$(read_s "$GF")"
R=$(jq -r '.grant_check.reasons["merge-pr"]' "$T/d.json")
eq "  ... a dispatch reason is carried, cut at 200 characters" 200 "${#R}"
case "$R" in 'ship it "now" red $(touch /tmp/pwned) `id` evil xxx'*) ok "  ... collapsed to one line, its quotes and shell text kept as text" ;;
    *) bad "  ... collapsed to one line, its quotes and shell text kept as text" "$R" ;; esac
eq "  ... with no control or format character left" 0 \
    "$(jq -r '.grant_check.reasons["merge-pr"] | [test("[\\p{Cc}\\p{Cf}]")] | map(select(.)) | length' "$T/d.json")"
eq "  ... a role's reason isn't carried" "merge-pr" "$(jq -r '.grant_check.reasons | keys | join(",")' "$T/d.json")"
eq "  ... a credential-shaped reason is withheld, naming only its authority" '["cut-release"]' \
    "$(jq -c '.grant_check.reasons_withheld' "$T/d.json")"
if grep -q ghp_abcdefghij "$T/d.json"; then bad "  ... and its text is nowhere in the detail" "$(cat "$T/d.json")"; else ok "  ... and its text is nowhere in the detail"; fi
eq "  ... held and grant are as before" "merge-pr,close-issue,cut-release|merge-pr,close-issue,cut-release" \
    "$(jq -r '.grant_check | "\([.held[].authority] | join(","))|\(.grant | join(","))"' "$T/d.json")"
# A token the 200-character cut would split is still caught: the credential
# test reads the whole reason before the cut.
STRADDLE=$(jq -nr --arg tok "$FAKE_TOKEN" '("y" * 190) + " " + $tok')
answer "$(gate_doc | jq -c --arg h "$STRADDLE" '.grant |= map(if .authority == "merge-pr" then .reason = $h | .reason_source = "dispatch" else . end)')"
eq "reasons: a token straddling the cut is withheld" 'readable merge:permit close:permit teardown:confirm release:permit|null|["merge-pr"]' \
    "$(read_s "$GF")|$(jq -c '.grant_check.reasons' "$T/d.json")|$(jq -c '.grant_check.reasons_withheld' "$T/d.json")"
if grep -q ghp_abc "$T/d.json"; then bad "  ... and no part of it is in the detail" "$(cat "$T/d.json")"; else ok "  ... and no part of it is in the detail"; fi
for patch in '.grant[0].reason = 7 | .grant[0].reason_source = "dispatch"' '.grant[0].reason = "x" | .grant[0].reason_source = "telepathy"' \
             '.grant[0].reason = "\u0007\u0008 " | .grant[0].reason_source = "dispatch"' '.grant[0].reason_source = "dispatch"'; do
    answer "$(gate_doc "$patch")"
    eq "reasons: an advisory member is no reason, never a failed lookup [$patch]" \
        "readable merge:permit close:permit teardown:confirm release:permit|null|null" \
        "$(read_s "$GF")|$(jq -c '.grant_check.reasons' "$T/d.json")|$(jq -c '.grant_check.reasons_withheld' "$T/d.json")"
done

echo "== one reader of niwa's authority =="
# Only posture-read.sh and state-stored-set.sh run `niwa authority` under
# skills/coordinate/ (comments, tests and eval prompts aside), and nothing
# opens niwa's own record file.
SKILL_DIR=$(cd "$HERE/.." && pwd)
# A coordinator's brief tells its reader to run the command: that one sentence
# is text in render-brief.sh, so there, and in no other file, that exact
# wording is taken out before the match. sed writes to a file because `grep -q`
# leaves a pipe at its first match, which would fail sed, and the match, under
# pipefail. A file sed can't read counts as a match.
BRIEF_TEXT='`niwa authority check` gives the live answer'
names_authority() { # <file>
    local scanned=$1
    if [ "${1##*/}" = render-brief.sh ]; then
        scanned=$T/scanned
        sed "s/$BRIEF_TEXT//" "$1" > "$scanned" || return 0
    fi
    grep -qE '^[^#]*authority (check|show|decide|grant)' "$scanned"
}
runners=$(cd "$SKILL_DIR" && find . -type f ! -name '*_test.sh' ! -path '*/testdata/*' ! -path './evals/*' ! -name '*.md' -print0 \
    | xargs -0 grep -lE '^[^#]*authority (check|show|decide|grant)' | while IFS= read -r f; do
        if names_authority "$f"; then printf '%s\n' "${f##*/}"; fi
    done | sort | tr '\n' ' ')
eq "niwa authority is run only by posture-read.sh and state-stored-set.sh" "posture-read.sh state-stored-set.sh " "$runners"
mkdir -p "$T/scan"
cp "$HERE/render-brief.sh" "$T/scan/render-brief.sh"
if names_authority "$T/scan/render-brief.sh"; then bad "  ... and a copy of render-brief.sh as it is doesn't match" "matched"; else ok "  ... and a copy of render-brief.sh as it is doesn't match"; fi
echo 'niwa authority check --json' >> "$T/scan/render-brief.sh"
if names_authority "$T/scan/render-brief.sh"; then ok "  ... while a call added to it is caught"; else bad "  ... while a call added to it is caught" "not matched"; fi
sed "s/$BRIEF_TEXT/&; niwa authority check --json/" "$HERE/render-brief.sh" > "$T/scan/render-brief.sh"
if names_authority "$T/scan/render-brief.sh"; then ok "  ... and one on the brief sentence's own line"; else bad "  ... and one on the brief sentence's own line" "not matched"; fi
printf 'echo "%s"\n' "$BRIEF_TEXT" > "$T/scan/other.sh"
if names_authority "$T/scan/other.sh"; then ok "  ... and the brief's sentence in any other script"; else bad "  ... and the brief's sentence in any other script" "not matched"; fi
eq "no file under skills/coordinate/ opens .niwa/authority.json" "" \
    "$(cd "$SKILL_DIR" && grep -rlF '.niwa/authority.json' . | grep -v '_test\.sh$')"

tokens_ok posture-read
done_tests posture-read
