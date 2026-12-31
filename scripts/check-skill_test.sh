#!/usr/bin/env bash
# check-skill_test.sh -- test harness for scripts/check-skill.sh, the checks
# the `skills/**` verification-map entry runs on a changed skill, and for
# scripts/lib/check-evals-shape.py, the evals.json shape check it calls.
#
# Usage: bash scripts/check-skill_test.sh
#        /bin/bash scripts/check-skill_test.sh     # the bash 3.2 floor
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#
# Each case builds a throwaway skills/ tree and points the script at it through
# its test-only CHECK_SKILL_ROOT. Stub shirabe and koto stand in for the real
# tools: the shirabe stub rejects any file holding STUB-REJECT, exits 4 (a
# skipped file) on one holding STUB-UNCHECKED, and logs its
# arguments, the koto stub fails to compile any template holding STUB-BAD. A
# recording claude stub sits on PATH too, and every case asserts it was never
# called: the gate must not start a model session. Needs bash, git and python3,
# and, for the real-tree copy's hand-off case, koto with --koto-leg.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../scripts/lib/process-running-testlib.sh" || exit 1
# check-skill validates with SHIRABE_BIN when it is set (CI sets it for some
# suites); these fixtures exercise the stubs, so it is cleared here and set
# only by the case that tests it.
unset SHIRABE_BIN
# The skill gate's part and slice change what check-skill runs; a CI job that
# sets them for its own run must not reach these cases, which set them where
# they test them.
unset SKILL_GATE_PART SUITE_SLICE SUITE_SLICE_COSTS
# An author who shares a machine may export CHECK_SKILL_JOBS; the cases about
# the host's choice need it unset. A case that needs several suites or script
# cases at once sets its own number, or its own host: on a host with little
# memory the choice is one at a time.
unset CHECK_SKILL_JOBS
# A suite that skips itself fails under a non-empty CI; a case that wants CI
# names it.
unset CI

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK_SH="$SCRIPT_DIR/check-skill.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0

pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$CHECK_SH" ] || { echo "FAIL: check-skill.sh not found at $CHECK_SH" >&2; exit 1; }
command -v python3 >/dev/null || { echo "FAIL: python3 is required" >&2; exit 1; }
command -v git >/dev/null || { echo "FAIL: git is required" >&2; exit 1; }

WORK=$(mktemp -d) || exit 1
ktg_on_exit 'rm -rf "$WORK"'

# Stubs: shirabe, koto, claude. A second directory holds the same stubs
# without koto, for the missing-tool case.
STUBS="$WORK/stubs"
NOKOTO="$WORK/stubs-nokoto"
mkdir -p "$STUBS" "$NOKOTO"
cat > "$STUBS/shirabe" <<'EOF'
#!/bin/sh
[ "$1" = validate ] || exit 2
shift
echo "call" >> "$SHIRABE_LOG"
rc=0
for f in "$@"; do
    echo "arg $f" >> "$SHIRABE_LOG"
    if grep -q STUB-REJECT "$f"; then
        echo "::error file=$f::stub rejection"
        rc=1
    elif grep -q STUB-UNCHECKED "$f" && [ "$rc" -eq 0 ]; then
        echo "::notice file=$f::stub skip"
        rc=4
    fi
done
exit $rc
EOF
cat > "$STUBS/koto" <<'EOF'
#!/bin/sh
[ "$1" = template ] && [ "$2" = compile ] || exit 2
if grep -q STUB-BAD "$3"; then
    echo "error: $3: stub compile failure" >&2
    exit 1
fi
echo "compiled $3"
EOF
cat > "$STUBS/claude" <<'EOF'
#!/bin/sh
echo "claude $*" >> "$CLAUDE_LOG"
exit 0
EOF
chmod +x "$STUBS/shirabe" "$STUBS/koto" "$STUBS/claude"
cp "$STUBS/shirabe" "$STUBS/claude" "$NOKOTO/"

# For the missing-tool case the real tools' directories can't be on PATH (koto
# may sit next to shirabe), so link just what the script needs.
TOOLBIN="$WORK/toolbin"
mkdir -p "$TOOLBIN"
ln -s "$(command -v python3)" "$TOOLBIN/python3"
ln -s "$(command -v git)" "$TOOLBIN/git"
ln -s "$BASH_BIN" "$TOOLBIN/bash"

# path_without <path> <tool>...: <path> with none of the tools on it. A folder
# that holds one is replaced by a folder of links to everything else in it, one
# that doesn't exist is dropped, and the others stay as they are.
path_without() {
    local path=$1 out="" dir tool links
    shift
    while IFS= read -r dir; do
        [ -n "$dir" ] && [ -d "$dir" ] || continue
        for tool in "$@"; do
            [ -e "$dir/$tool" ] || continue
            links=$(mktemp -d "$WORK/links.XXXXXX") || return 1
            ln -s "$dir"/* "$links/" || return 1
            # Every tool goes, not only the one found first.
            (cd "$links" && rm -f "$@") || return 1
            dir=$links
            break
        done
        out="$out${out:+:}$dir"
    done <<EOF
$(printf '%s\n' "$path" | tr ':' '\n')
EOF
    printf '%s\n' "$out"
}
# The system's folders, for the cases that need cargo, koto or shirabe to be
# missing: a distribution can install any of them there.
SYSTEM_PATH=$(path_without /usr/bin:/bin cargo koto shirabe) \
    || { echo "FAIL: cannot build a system path without cargo, koto and shirabe" >&2; exit 1; }

SHIRABE_LOG="$WORK/shirabe.log"
CLAUDE_LOG="$WORK/claude.log"
export SHIRABE_LOG CLAUDE_LOG

ROOT=""
OUT=""
RC=0

# new_tree: a fresh root holding skills/demo with a SKILL.md and a sound
# evals.json; each case then adds or breaks what it tests.
new_tree() {
    ROOT=$(mktemp -d "$WORK/root.XXXXXX") || exit 1
    mkdir -p "$ROOT/skills/demo/evals"
    # The script-case check runs the tree's own runner, so each tree has a copy.
    mkdir -p "$ROOT/scripts/lib"
    cp "$SCRIPT_DIR/lib/script-cases.py" "$SCRIPT_DIR/lib/check-evals-shape.py" "$ROOT/scripts/lib/"
    printf -- '---\nname: demo\ndescription: A demo skill.\n---\n\n# Demo\n' \
        > "$ROOT/skills/demo/SKILL.md"
    cat > "$ROOT/skills/demo/evals/evals.json" <<'EOF'
{"skill_name": "demo", "script_case_exemption": "It hands work to nothing.", "evals": [
  {"grader": "description", "id": 1, "name": "first", "prompt": "do the thing", "expectations": ["it does the thing"]}
]}
EOF
    : > "$SHIRABE_LOG"
    : > "$CLAUDE_LOG"
}

write_evals() {
    printf '%s\n' "$1" > "$ROOT/skills/demo/evals/evals.json"
}
# track_tree: make $ROOT a git repository holding everything in it, which a
# script case needs: its program has to be a tracked file.
track_tree() { (cd "$ROOT" && git init -q . && git add -A) >/dev/null 2>&1; }

# closing_has <text>: whether the closing `check-skill: <skill> failed:` list
# holds <text>.
closing_has() {
    awk -v t="$1" '/^check-skill: .* failed:$/ { s = 1; next } s && index($0, t) { f = 1 } END { exit !f }' <<EOF
$OUT
EOF
}

# run_check [<path>] -- runs the script on skill `demo` (or $SKILL_ARG),
# capturing output and exit code.
run_check() {
    local path="${1:-$STUBS:$PATH}"
    OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$path" \
        "$BASH_BIN" "$CHECK_SH" "${SKILL_ARG:-demo}" 2>&1)
    RC=$?
}

# run_check_bounded <seconds>: run_check, but a check still running after
# <seconds> is killed and reported as hung (exit 124).
run_check_bounded() {
    local lim="$1" out="$WORK/bounded.out" pid n=0
    (cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
        "$BASH_BIN" "$CHECK_SH" "${SKILL_ARG:-demo}" >"$out" 2>&1) &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ "$n" -lt $((lim * 10)) ]; do sleep 0.1; n=$((n + 1)); done
    if kill -0 "$pid" 2>/dev/null; then
        pkill -KILL -P "$pid" 2>/dev/null; kill -KILL "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        OUT="hung past ${lim}s"; RC=124
        return
    fi
    wait "$pid"; RC=$?
    OUT=$(cat "$out")
}

# out_has <text>: whether $OUT holds <text>. grep reads a here-document, not a
# pipe: under pipefail, a grep -q that matches and exits before printf has
# written everything fails the writer, and with it the pipeline.
out_has() {
    grep -qF -- "$1" <<EOF
$OUT
EOF
}

claude_untouched() {
    [ ! -s "$CLAUDE_LOG" ]
}

expect() {
    # expect <name> <rc> [<substring>...]
    local name="$1" want="$2" s
    shift 2
    if [ "$RC" != "$want" ]; then
        fail "$name: exit $RC, want $want"
        printf '%s\n' "$OUT" | sed 's/^/    /'
        return
    fi
    for s in "$@"; do
        if ! out_has "$s"; then
            fail "$name: output lacks '$s'"
            printf '%s\n' "$OUT" | sed 's/^/    /'
            return
        fi
    done
    if ! claude_untouched; then
        fail "$name: claude was called"
        return
    fi
    pass "$name"
}

# -- Cases ---------------------------------------------------------------------

mkdir -p "$WORK/distro" "$WORK/plain"
for f in distro/cargo distro/other plain/tool; do
    printf '#!/bin/sh\nexit 0\n' > "$WORK/$f"
    chmod +x "$WORK/$f"
done
got=$(path_without "$WORK/distro:$WORK/plain" cargo koto)
if [ ! -e "${got%%:*}/cargo" ] && [ -x "${got%%:*}/other" ] && [ "${got#*:}" = "$WORK/plain" ]; then
    pass "path_without leaves cargo out, and keeps the rest of its folder and the other folders"
else
    fail "path_without leaves cargo out, and keeps the rest of its folder and the other folders: got $got"
fi

new_tree
run_check
expect "clean skill with no templates or scripts passes" 0 "check-skill: demo passed"
if [ "$(grep -c '^call' "$SHIRABE_LOG")" = 1 ]; then
    pass "shirabe validate runs once"
else
    fail "shirabe validate ran $(grep -c '^call' "$SHIRABE_LOG") times, want 1"
fi

new_tree
write_evals '{"evals": [ {"name": "x"'
run_check
expect "invalid JSON fails, naming the file" 1 "skills/demo/evals/evals.json: invalid JSON"

new_tree
write_evals '{"evals": [{"grader": "description", "prompt": "p", "expectations": ["e"]}]}'
run_check
expect "missing name fails, naming the eval" 1 "eval #1: missing or empty \`name\`"

new_tree
write_evals '{"evals": [{"grader": "description", "name": "noprompt", "prompt": "  ", "expectations": ["e"]}]}'
run_check
expect "empty prompt fails, naming the eval" 1 "eval 'noprompt' (#1): missing or empty \`prompt\`"

new_tree
write_evals '{"evals": [{"grader": "description", "name": "ok", "prompt": "p", "expectations": ["e"]}, {"grader": "description", "name": "bare", "prompt": "p", "expectations": [], "assertions": []}]}'
run_check
expect "an eval with neither list non-empty fails, naming it" 1 \
    "eval 'bare' (#2): needs a non-empty \`expectations\` or \`assertions\` list"

new_tree
write_evals '{"script_case_exemption": "It hands work to nothing.", "evals": [{"grader": "description", "name": "a", "prompt": "p", "assertions": [{"text": "t"}]}]}'
run_check
expect "assertions is accepted in place of expectations" 0

new_tree
write_evals '{"evals": []}'
run_check
expect "an empty evals list fails" 1 "skills/demo/evals/evals.json"

new_tree
rm "$ROOT/skills/demo/evals/evals.json"
run_check
expect "missing evals.json fails without disable-model-invocation" 1 \
    "skills/demo/evals/evals.json: missing"

new_tree
rm "$ROOT/skills/demo/evals/evals.json"
printf -- '---\nname: demo\ndescription: d\ndisable-model-invocation: true\n---\n' \
    > "$ROOT/skills/demo/SKILL.md"
run_check
expect "missing evals.json passes with disable-model-invocation: true" 0

new_tree
mkdir -p "$ROOT/skills/demo/references"
printf 'STUB-REJECT\n' > "$ROOT/skills/demo/references/bad.md"
run_check
expect "Markdown shirabe validate rejects fails, naming the file" 1 \
    "skills/demo/references/bad.md" "shirabe validate rejected"

new_tree
mkdir -p "$ROOT/skills/demo/references"
printf 'STUB-UNCHECKED\n' > "$ROOT/skills/demo/references/DESIGN-example.md"
run_check
expect "Markdown shirabe validate leaves unchecked (exit 4) passes with a notice naming the file" 0 \
    "skills/demo/references/DESIGN-example.md" "left some of the skill's Markdown unchecked (exit 4" \
    "check-skill: demo passed"

new_tree
mkdir -p "$ROOT/skills/demo/koto-templates" "$ROOT/skills/demo/evals/fixtures"
printf 'STUB-REJECT\n' > "$ROOT/skills/demo/evals/fixtures/doc.md"
printf 'STUB-REJECT\n' > "$ROOT/skills/demo/koto-templates/t.md"
run_check
expect "Markdown under evals/ and koto-templates/ is not validated" 0
if grep -q 'evals/\|koto-templates/' "$SHIRABE_LOG"; then
    fail "shirabe validate was handed a file under evals/ or koto-templates/"
else
    pass "shirabe validate's arguments exclude evals/ and koto-templates/"
fi

new_tree
mkdir -p "$ROOT/skills/demo/koto-templates"
printf 'name: ok\n' > "$ROOT/skills/demo/koto-templates/good.md"
printf 'STUB-BAD\n' > "$ROOT/skills/demo/koto-templates/broken.md"
run_check
expect "a template that fails to compile fails, naming it" 1 \
    "koto template compile: skills/demo/koto-templates/broken.md"

new_tree
mkdir -p "$ROOT/skills/demo/koto-templates"
printf 'name: ok\n' > "$ROOT/skills/demo/koto-templates/good.md"
printf 'STUB-BAD\n' > "$ROOT/skills/demo/koto-templates/good.mermaid.md"
run_check
expect "*.mermaid.md is not compiled" 0 "ok: koto template compile skills/demo/koto-templates/good.md"
if out_has 'mermaid'; then
    fail "*.mermaid.md was compiled"
else
    pass "*.mermaid.md is skipped"
fi

new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf '#!/bin/sh\nexit 1\n' > "$ROOT/skills/demo/scripts/broken_test.sh"
printf '#!/bin/sh\nexit 1\n' > "$ROOT/skills/demo/scripts/helper.sh"
run_check
expect "a *_test.sh exiting 1 fails, naming it" 1 "bash skills/demo/scripts/broken_test.sh"
if closing_has "bash skills/demo/scripts/broken_test.sh"; then
    pass "  ... in the closing list"
else
    fail "  ... in the closing list: $OUT"
fi
if out_has 'helper.sh'; then
    fail "a script that is not *_test.sh was run"
else
    pass "only *_test.sh scripts run"
fi

# A failing case early in a long suite: the 60-line tail no longer holds it,
# so every FAIL line is listed, with the indented detail under it, and the
# load is recorded at the start and as the suite ended (shirabe#867).
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
{
    printf '#!/bin/sh\necho "ok   first case"\n'
    printf 'echo "FAIL early case"\necho "     want [x], got [y]"\n'
    printf 'i=0; while [ "$i" -lt 100 ]; do echo "ok   case $i"; i=$((i + 1)); done\n'
    printf 'echo "1 failed"; exit 1\n'
} > "$ROOT/skills/demo/scripts/long_test.sh"
run_check
expect "a failing suite lists every FAIL line and the load" 1 \
    "check-skill: demo, load " "every FAIL line:" "      FAIL early case" \
    "      " "want [x], got [y]" "load when it ended: " "the log's last 60 lines:"
if awk '/every FAIL line:/ { s = 1; next } /load when it ended:/ { s = 0 } s && /ok   (first )?case/ { bad = 1 } END { exit !bad }' <<EOF
$OUT
EOF
then
    fail "the FAIL lines hold only failures and their detail"
else
    pass "the FAIL lines hold only failures and their detail"
fi

# The same, for the two other forms a suite prints a failure in: FAIL colored
# with ANSI codes, as panel-scope_test.sh prints it through echo -e, and TAP's
# "not ok". Colored PASS lines stay out of the list.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
{
    printf '#!/bin/sh\n'
    printf 'printf '"'"'\\033[0;32mPASS\\033[0m: first case\\n'"'"'\n'
    printf 'printf '"'"'\\033[0;31mFAIL\\033[0m: colored case\\n'"'"'\n'
    printf 'echo "    colored detail"\n'
    printf 'echo "not ok 3 - tap case"\n'
    printf 'i=0; while [ "$i" -lt 100 ]; do printf '"'"'\\033[0;32mPASS\\033[0m: case %%s\\n'"'"' "$i"; i=$((i + 1)); done\n'
    printf 'echo "1 failed"; exit 1\n'
} > "$ROOT/skills/demo/scripts/forms_test.sh"
run_check
expect "a failing suite lists its colored FAIL and not-ok lines" 1 \
    "every FAIL line:" "      "$'\033'"[0;31mFAIL"$'\033'"[0m: colored case" "          colored detail" \
    "      not ok 3 - tap case"
if awk '/every FAIL line:/ { s = 1; next } /load when it ended:/ { s = 0 } s && /PASS/ { bad = 1 } END { exit !bad }' <<EOF
$OUT
EOF
then
    fail "colored PASS lines are kept out of the FAIL lines"
else
    pass "colored PASS lines are kept out of the FAIL lines"
fi

new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf '[ -f skills/demo/SKILL.md ] || { echo "not at the root"; exit 1; }\n' \
    > "$ROOT/skills/demo/scripts/cwd_test.sh"
run_check
expect "suites run from the repository root" 0 "ok: bash skills/demo/scripts/cwd_test.sh"

new_tree
mkdir -p "$ROOT/skills/demo/scripts" "$ROOT/skills/demo/koto-templates"
printf 'exit 1\n' > "$ROOT/skills/demo/scripts/a_test.sh"
printf 'STUB-BAD\n' > "$ROOT/skills/demo/koto-templates/t.md"
write_evals '{"evals": [{"grader": "description", "name": "n", "prompt": "p"}]}'
run_check
expect "every failure is reported, not only the first" 1 \
    "koto template compile: skills/demo/koto-templates/t.md" \
    "bash skills/demo/scripts/a_test.sh" "eval shape: skills/demo/evals/evals.json"
if closing_has "koto template compile: skills/demo/koto-templates/t.md" \
    && closing_has "bash skills/demo/scripts/a_test.sh" \
    && closing_has "eval shape: skills/demo/evals/evals.json"; then
    pass "  ... all three in the closing list"
else
    fail "  ... all three in the closing list: $OUT"
fi

new_tree
run_check "$NOKOTO:$TOOLBIN:$SYSTEM_PATH"
expect "koto missing from PATH exits 2, naming it" 2 "not on PATH: koto"

# Which shirabe validates (shirabe#860). The fixture tree here is shirabe's
# source (crates/shirabe/Cargo.toml) with a built target/release/shirabe that
# accepts everything, while the installed stub on PATH rejects STUB-REJECT:
# content only the branch's validator accepts.
branch_tree() { # branch_tree [stale]
    new_tree
    mkdir -p "$ROOT/crates/shirabe/src" "$ROOT/target/release" "$ROOT/skills/demo/references"
    printf '[package]\nname = "shirabe"\n' > "$ROOT/crates/shirabe/Cargo.toml"
    printf '[workspace]\n' > "$ROOT/Cargo.toml"
    : > "$ROOT/crates/shirabe/src/main.rs"
    touch -t 202001010000 "$ROOT/Cargo.toml" "$ROOT/crates/shirabe/Cargo.toml" "$ROOT/crates/shirabe/src/main.rs"
    printf '#!/bin/sh\n[ "$1" = validate ] || exit 2\necho "branch validator" >> "$SHIRABE_LOG"\nexit 0\n' > "$ROOT/target/release/shirabe"
    chmod +x "$ROOT/target/release/shirabe"
    [ "${1:-}" = stale ] && touch "$ROOT/crates/shirabe/src/main.rs"
    printf 'STUB-REJECT\n' > "$ROOT/skills/demo/references/v2.md"
}
unset CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR CARGO_BUILD_TARGET
branch_tree
run_check "$STUBS:$TOOLBIN:$SYSTEM_PATH"
expect "the tree's fresh build validates what the installed release rejects" 0 \
    "validating with $ROOT/target/release/shirabe (the tree's build)" "ok: shirabe validate"
branch_tree stale
run_check "$STUBS:$TOOLBIN:$SYSTEM_PATH"
expect "a stale build with no cargo stops the run rather than use the installed shirabe" 2 \
    "no shirabe from this tree: the build at $ROOT/target/release/shirabe is older than the sources" "SHIRABE_BIN"
# CARGO_BUILD_TARGET puts a build in a folder of its own, so the one in
# target/release isn't the one cargo would name.
branch_tree
export CARGO_BUILD_TARGET=some-triple
run_check "$STUBS:$TOOLBIN:$SYSTEM_PATH"
expect "with CARGO_BUILD_TARGET and no cargo, target/release isn't taken for the build" 2 \
    "no shirabe from this tree: there is no build at $ROOT/target/some-triple/release/shirabe"
mkdir -p "$ROOT/target/some-triple"
mv "$ROOT/target/release" "$ROOT/target/some-triple/release"
run_check "$STUBS:$TOOLBIN:$SYSTEM_PATH"
expect "  ... and the triple's own build validates" 0 \
    "validating with $ROOT/target/some-triple/release/shirabe (the tree's build)"
unset CARGO_BUILD_TARGET
branch_tree stale
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" SHIRABE_BIN="$ROOT/target/release/shirabe" PATH="$STUBS:$TOOLBIN:/usr/bin:/bin" \
    "$BASH_BIN" "$CHECK_SH" demo 2>&1); RC=$?
expect "SHIRABE_BIN, when set, is the validator" 0 "validating with $ROOT/target/release/shirabe (SHIRABE_BIN)"
# With cargo on PATH, cargo builds the binary and says where it is
# (shirabe#3058). The fake one builds into CARGO_TARGET_DIR, or the tree's
# target/, a validator that logs "new validator", and prints real cargo's
# message for it when asked for messages. CARGO_FAIL=1 fails with a compile
# error; CARGO_SILENT=1 builds nothing and says nothing. Every fake build
# logs its arguments.
CARGO_STUBS="$WORK/stubs-cargo"
CARGO_LOG="$WORK/cargo.log"
MOVED="$WORK/moved-target"
mkdir -p "$CARGO_STUBS"
cat > "$CARGO_STUBS/cargo" <<'EOF'
#!/bin/sh
echo "cargo $*" >> "$CARGO_LOG"
[ "${CARGO_FAIL:-}" != 1 ] || { echo "error: stub compile error" >&2; exit 101; }
[ "${CARGO_SILENT:-}" != 1 ] || exit 0
dir=${CARGO_TARGET_DIR:-$PWD/target}/release
mkdir -p "$dir" || exit 1
printf '#!/bin/sh\n[ "$1" = validate ] || exit 2\necho "new validator" >> "$SHIRABE_LOG"\nexit 0\n' > "$dir/shirabe"
chmod +x "$dir/shirabe"
case " $* " in
    *" --message-format=json-render-diagnostics "*)
        printf '{"reason":"compiler-artifact","target":{"name":"shirabe","kind":["bin"]},"fresh":false,"executable":"%s"}\n' "$dir/shirabe" ;;
esac
EOF
chmod +x "$CARGO_STUBS/cargo"
export CARGO_LOG
CARGO_PATH="$CARGO_STUBS:$STUBS:$TOOLBIN:/usr/bin:/bin"
# judged_by <label> <word>: the validate step ran the <word> validator only.
judged_by() {
    if [ "$(sort -u "$SHIRABE_LOG")" = "$2 validator" ]; then
        pass "$1"
    else
        fail "$1: the validator's log: $(cat "$SHIRABE_LOG")"
    fi
}

branch_tree stale
rm -f "$ROOT/target/release/shirabe"
export CARGO_TARGET_DIR="$MOVED"
run_check "$CARGO_PATH"
expect "cargo's build folder elsewhere: the build cargo names validates" 0 \
    "validating with $MOVED/release/shirabe (a build of the tree)" "ok: shirabe validate"
judged_by "  ... and nothing else does" new

# The case that hid longest: an old build is left in target/release, so a
# runner that looks only there finds a file and calls it the new build.
branch_tree stale
mkdir -p "$ROOT/skills/demo/scripts" "$ROOT/scripts/cases"
printf 'echo "suite got $SHIRABE_BIN"; [ "$SHIRABE_BIN" = "%s" ]\n' "$MOVED/release/shirabe" \
    > "$ROOT/skills/demo/scripts/bin_test.sh"
printf '#!/bin/sh\necho "case got $SHIRABE_BIN"; [ "$SHIRABE_BIN" = "%s" ]\n' "$MOVED/release/shirabe" \
    > "$ROOT/scripts/cases/bin.sh"
chmod +x "$ROOT/scripts/cases/bin.sh"
write_evals '{"skill_name": "demo", "evals": [{"id": 1, "name": "bin", "grader": "script", "handoff": "demo", "run": "scripts/cases/bin.sh"}]}'
track_tree
run_check "$CARGO_PATH"
expect "an old build in target/release beside a build elsewhere: the new one validates, and reaches the suites and script cases" 0 \
    "validating with $MOVED/release/shirabe (a build of the tree)" \
    "ok: bash skills/demo/scripts/bin_test.sh" "ok: script cases (1 of 1 passed)"
judged_by "  ... and the old one judges nothing" new
if grep -q "branch validator" "$ROOT/target/release/shirabe" 2>/dev/null; then
    pass "  ... and the old file is left as it was"
else
    fail "  ... and the old file is left as it was"
fi

# script-cases.py run by itself, with no SHIRABE_BIN: it knows only
# target/release, so it stops rather than run the old file, or the shirabe on
# PATH when there is no file.
run_cases() {
    : > "$CARGO_LOG"
    OUT=$(cd "$ROOT" && env -u SHIRABE_BIN PATH="$CARGO_PATH" python3 scripts/lib/script-cases.py --all 2>&1)
    RC=$?
}
run_cases
expect "script-cases.py by itself stops when the build went elsewhere, with an old file there" 2 \
    "cargo's build folder is somewhere else" "set SHIRABE_BIN"
if [ ! -e "$ROOT/target/release/shirabe" ]; then
    pass "  ... having deleted the old file"
else
    fail "  ... having deleted the old file"
fi
run_cases
expect "  ... and with no file there" 2 "cargo's build folder is somewhere else" "set SHIRABE_BIN"
unset CARGO_TARGET_DIR
branch_tree
cat > "$ROOT/skills/demo/evals/evals.json" <<'EOF'
{"skill_name": "demo", "evals": [{"id": 1, "name": "ok", "grader": "script", "handoff": "demo", "run": "scripts/cases/ok.sh"}]}
EOF
mkdir -p "$ROOT/scripts/cases"
printf '#!/bin/sh\nexit 0\n' > "$ROOT/scripts/cases/ok.sh"
chmod +x "$ROOT/scripts/cases/ok.sh"
track_tree
run_cases
expect "script-cases.py uses a current build as it is" 0 "$ROOT/target/release/shirabe (the tree's build)"
if [ ! -s "$CARGO_LOG" ] && [ -x "$ROOT/target/release/shirabe" ]; then
    pass "  ... with no build, and the file still there"
else
    fail "  ... with no build, and the file still there: $(cat "$CARGO_LOG")"
fi
# This records what script-cases.py does today, and doesn't call it right: a
# file in target/release that no source is newer than is used without asking
# cargo, even when cargo builds somewhere else. It is not a requirement.
export CARGO_TARGET_DIR="$MOVED"
run_cases
unset CARGO_TARGET_DIR
expect "script-cases.py today: a newer target/release is used though cargo builds elsewhere" 0 \
    "$ROOT/target/release/shirabe (the tree's build)"
if [ ! -s "$CARGO_LOG" ]; then
    pass "  ... and cargo isn't asked"
else
    fail "  ... and cargo isn't asked: $(cat "$CARGO_LOG")"
fi

# Code that doesn't compile is never judged by another shirabe, in either part.
for part in "" suites; do
    branch_tree stale
    mkdir -p "$ROOT/skills/demo/scripts"
    printf 'exit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
    export CARGO_FAIL=1 SKILL_GATE_PART="$part"
    run_check "$CARGO_PATH"
    unset CARGO_FAIL SKILL_GATE_PART
    expect "a failed build stops the run (SKILL_GATE_PART='$part')" 2 \
        "stub compile error" "no shirabe from this tree: the build failed"
    if out_has "started bash" || [ -s "$SHIRABE_LOG" ]; then
        fail "  ... before any suite or validator runs"
    else
        pass "  ... before any suite or validator runs"
    fi
done
for old in an no; do
    branch_tree stale
    [ "$old" = an ] || rm -f "$ROOT/target/release/shirabe"
    export CARGO_SILENT=1
    run_check "$CARGO_PATH"
    unset CARGO_SILENT
    expect "a build that names no binary stops the run, with $old old file there" 2 \
        "no shirabe from this tree: cargo built it but named no shirabe binary"
done

# -- The gh guard --------------------------------------------------------------
# A suite, a validator or a script case that reaches the real gh fails the
# check even when it takes the refusal and exits 0 (shirabe#3059). REALGH is a
# pretend real gh that records its calls and must never get one.
REALGH="$WORK/realgh"
mkdir -p "$REALGH"
printf '#!/bin/sh\necho "$*" >> "%s/calls"\n' "$REALGH" > "$REALGH/gh"
chmod +x "$REALGH/gh"
: > "$REALGH/calls"
GH_CHECK_PATH="$REALGH:$STUBS:$PATH"
export GH_TOKEN=t-one GITHUB_TOKEN=t-two
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'gh auth status >/dev/null 2>&1; echo "went on"\n' > "$ROOT/skills/demo/scripts/quiet_test.sh"
printf 'gh api user >/dev/null 2>&1; echo "SUITE-SKIPPED: nothing here"; exit 87\n' > "$ROOT/skills/demo/scripts/skips_test.sh"
printf 'PATH="%s/lib/stand-in-gh:$PATH"; ! gh auth status 2>/dev/null\n' "$SCRIPT_DIR" > "$ROOT/skills/demo/scripts/stands_test.sh"
printf '[ -z "${GH_TOKEN-}${GITHUB_TOKEN-}" ]\n' > "$ROOT/skills/demo/scripts/token_test.sh"
run_check "$GH_CHECK_PATH"
expect "a suite that calls gh and exits 0 or skips itself fails, naming the suite and the call" 1 \
    "quiet_test.sh exited 0 and reached the real gh" "    gh auth status" \
    "skips_test.sh exited 87 and reached the real gh" "    gh api user" \
    "ok: bash skills/demo/scripts/stands_test.sh" "ok: bash skills/demo/scripts/token_test.sh"
if closing_has "bash skills/demo/scripts/quiet_test.sh" && closing_has "bash skills/demo/scripts/skips_test.sh"; then
    pass "  ... and both are in the closing list"
else
    fail "  ... and both are in the closing list"
fi

GH_VALIDATOR="$WORK/gh-validator"
printf '#!/bin/sh\ngh auth status >/dev/null 2>&1\nexit 0\n' > "$GH_VALIDATOR"
chmod +x "$GH_VALIDATOR"
new_tree
export SHIRABE_BIN="$GH_VALIDATOR"
run_check "$GH_CHECK_PATH"
expect "a validator that calls gh and exits 0 fails the check, naming the call" 1 \
    "    gh auth status" "shirabe validate reached the real gh"
mkdir -p "$ROOT/scripts/lib/stand-in-gh"
cp "$SCRIPT_DIR/lib/stand-in-gh/gh" "$ROOT/scripts/lib/stand-in-gh/gh"
run_check "$GH_CHECK_PATH"
expect "  ... and passes in a tree that has the stand-in" 0 "ok: shirabe validate"
unset SHIRABE_BIN

new_tree
mkdir -p "$ROOT/scripts/cases"
printf '#!/bin/sh\ngh pr list >/dev/null 2>&1\nexit 0\n' > "$ROOT/scripts/cases/calls.sh"
chmod +x "$ROOT/scripts/cases/calls.sh"
write_evals '{"skill_name": "demo", "evals": [{"id": 1, "name": "calls", "grader": "script", "handoff": "demo", "run": "scripts/cases/calls.sh"}]}'
track_tree
run_check "$GH_CHECK_PATH"
expect "a script case that calls gh and exits 0 fails the check, naming the call" 1 \
    "    gh pr list" "a script case reached the real gh"
unset GH_TOKEN GITHUB_TOKEN
if [ ! -s "$REALGH/calls" ]; then
    pass "no call got past the guard"
else
    fail "no call got past the guard: $(cat "$REALGH/calls")"
fi

new_tree
NOSHIRABE="$WORK/stubs-noshirabe"
mkdir -p "$NOSHIRABE"
cp "$STUBS/koto" "$STUBS/claude" "$NOSHIRABE/"
run_check "$NOSHIRABE:$TOOLBIN:$SYSTEM_PATH"
expect "no shirabe on PATH and none in the tree exits 2, naming it" 2 "not on PATH: shirabe"

new_tree
SKILL_ARG="../demo" run_check
expect "a skill name outside the pattern exits 2" 2 "invalid skill name"

new_tree
SKILL_ARG="nope" run_check
expect "an unknown skill exits 2" 2 "no such skill: skills/nope"

# -- koto's session context ------------------------------------------------------
# A koto session that runs the check hands it KOTO_SESSIONS_BASE and
# KOTO_TICK_SESSION; no suite may inherit them, nor any KOTO_SESSION_* setting.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
cat > "$ROOT/skills/demo/scripts/env_test.sh" <<'SUITE'
seen=$(env | grep -E '^KOTO_(SESSIONS_BASE|TICK_SESSION|SESSION_[A-Za-z0-9_]*)=' | cut -d= -f1)
[ -z "$seen" ] || { echo "inherited: $seen"; exit 1; }
SUITE
KOTO_SESSIONS_BASE="$WORK/caller-store" KOTO_TICK_SESSION=caller-run \
    KOTO_SESSION_BACKEND=cloud KOTO_SESSION_CLOUD_BUCKET=owner-bucket run_check
expect "a suite inherits none of koto's session context" 0 "ok: bash skills/demo/scripts/env_test.sh"

# With the real koto, a suite that gives itself a HOME keeps its sessions there,
# though the check was handed another store.
REAL_KOTO_BIN=$(command -v koto 2>/dev/null || true)
if [ -z "$REAL_KOTO_BIN" ]; then
    pass "a suite's koto session stays in its own store (not checked: koto isn't on PATH)"
else
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts" "$WORK/caller-store"
    export REAL_KOTO_BIN
    cat > "$ROOT/skills/demo/scripts/store_test.sh" <<'SUITE'
T=$(mktemp -d) || exit 1
export HOME="$T/home"; mkdir -p "$HOME"
printf -- '---\nname: probe\nversion: "1.0"\ndescription: One state.\ninitial_state: done\nstates:\n  done:\n    terminal: true\n---\n\n## done\n\nDone.\n' > "$T/probe.md"
(cd "$T" && "$REAL_KOTO_BIN" init store-probe --template "$T/probe.md" >/dev/null 2>&1) || { echo "koto init failed"; exit 1; }
[ -d "$HOME/.koto/sessions/store-probe" ] || { echo "the session isn't in the suite's own store"; exit 1; }
rm -rf "$T"
SUITE
    KOTO_SESSIONS_BASE="$WORK/caller-store" run_check
    expect "a suite's koto session stays in its own store" 0 "ok: bash skills/demo/scripts/store_test.sh"
    if [ -n "$(ls -A "$WORK/caller-store" 2>/dev/null)" ]; then
        fail "  ... and nothing reaches the store the check was handed: $(ls "$WORK/caller-store")"
    else
        pass "  ... and nothing reaches the store the check was handed"
    fi
    unset REAL_KOTO_BIN
fi

# -- Suites in parallel ----------------------------------------------------------
MARKS="$WORK/marks"
export MARKS
# marked_suite <file> <seconds> [exit]: a suite that leaves run.<pid> in
# $MARKS while it sleeps, appends how many run.* marks it saw to $MARKS/seen,
# prints "<name> output" and exits with <exit> (default 0). The most marks any
# suite saw at once is how many ran together.
marked_suite() {
    cat > "$1" <<'SUITE'
m="$MARKS/run.$$"; : > "$m"
ls "$MARKS" | grep -c '^run\.' >> "$MARKS/seen"
sleep @SECONDS@
rm -f "$m"
echo "@NAME@ output"
exit @EXIT@
SUITE
    sed -i.bak -e "s/@SECONDS@/$2/" -e "s/@NAME@/$(basename "$1")/" -e "s/@EXIT@/${3:-0}/" "$1" && rm -f "$1.bak"
}
max_seen() { sort -n "$MARKS/seen" 2>/dev/null | tail -1; }
# HOSTBIN, first on PATH, holds an nproc that says there are $FAKE_CPUS.
HOSTBIN="$WORK/hostbin"
mkdir -p "$HOSTBIN"
printf '#!/bin/sh\necho "$FAKE_CPUS"\n' > "$HOSTBIN/nproc"
chmod +x "$HOSTBIN/nproc"

new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
marked_suite "$ROOT/skills/demo/scripts/a_test.sh" 2
marked_suite "$ROOT/skills/demo/scripts/b_test.sh" 0
marked_suite "$ROOT/skills/demo/scripts/c_test.sh" 0 1
marked_suite "$ROOT/skills/demo/scripts/d_test.sh" 1
printf 'MemAvailable: 15728640 kB\n' > "$WORK/meminfo"
FAKE_CPUS=4 CHECK_SKILL_MEMINFO="$WORK/meminfo" run_check "$HOSTBIN:$STUBS:$PATH"
expect "a failing suite among parallel ones fails the check, showing its output" 1 \
    "bash skills/demo/scripts/c_test.sh" "c_test.sh output"
if closing_has "bash skills/demo/scripts/c_test.sh"; then
    pass "  ... and the closing list names it"
else
    fail "  ... and the closing list names it: $OUT"
fi
order=$(printf '%s\n' "$OUT" | grep -E '^(ok|FAIL): bash ' | sed 's/.*scripts\///' | tr '\n' ' ')
if [ "$order" = "a_test.sh b_test.sh c_test.sh d_test.sh " ]; then
    pass "results print in the glob's order, whichever suite finishes first"
else
    fail "results print in the glob's order: got [$order]"
fi
if [ "$(max_seen)" -ge 2 ]; then
    pass "suites run at the same time by default"
else
    fail "suites run at the same time by default: at most $(max_seen) together"
fi

new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
for s in a b c d e; do marked_suite "$ROOT/skills/demo/scripts/${s}_test.sh" 1; done
CHECK_SKILL_JOBS=2 run_check
expect "five suites pass two at a time" 0 "ok: bash skills/demo/scripts/e_test.sh"
if [ "$(max_seen)" = 2 ]; then
    pass "CHECK_SKILL_JOBS bounds how many suites run at once"
else
    fail "CHECK_SKILL_JOBS=2: at most $(max_seen) together"
fi

new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
for s in a b c; do marked_suite "$ROOT/skills/demo/scripts/${s}_test.sh" 1; done
CHECK_SKILL_JOBS=1 run_check
expect "CHECK_SKILL_JOBS=1 runs the suites" 0 "ok: bash skills/demo/scripts/c_test.sh"
if [ "$(max_seen)" = 1 ]; then
    pass "CHECK_SKILL_JOBS=1 runs one suite at a time"
else
    fail "CHECK_SKILL_JOBS=1: at most $(max_seen) together"
fi

for bad in 0 abc 100 "2 3" -1; do
    new_tree
    CHECK_SKILL_JOBS="$bad" run_check
    expect "CHECK_SKILL_JOBS=$bad is a usage error" 2 "CHECK_SKILL_JOBS must be a whole number from 1 to 99"
done

# With CHECK_SKILL_JOBS unset the host decides: half its processors, from 4 to
# 14 for suites and from 1 to 14 for script cases, then no more than one per GiB
# of memory available. HOSTBIN's nproc and a fake meminfo stand in for hosts
# of other sizes.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'exit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
# <processors> <MiB available> <suites> <script cases> <what it shows>
while read -r cpus mib want cases why; do
    printf 'MemTotal: 999999999 kB\nMemAvailable: %s kB\n' $((mib * 1024)) > "$WORK/meminfo"
    FAKE_CPUS="$cpus" CHECK_SKILL_MEMINFO="$WORK/meminfo" run_check "$HOSTBIN:$STUBS:$PATH"
    expect "$cpus processors and $mib MiB available run $want suites and $cases script cases at once: $why" 0 \
        "check-skill: suites at once: up to $want, script cases at once: up to $cases (processors: $cpus, MiB of memory: $mib)"
done <<'EOF'
32 120000 14 14 the ceiling
12 30000 6 6 half the processors
4 15000 4 2 the floor holds for suites alone, as on a Linux CI runner
3 7168 4 1 the floor holds for suites alone, as on a macOS CI runner
1 15000 4 1 one processor still runs a case
32 6200 6 6 memory lowers both
4 2100 2 2 memory lowers suites below their floor
32 300 1 1 never none
EOF
FAKE_CPUS=junk CHECK_SKILL_MEMINFO=/dev/null run_check "$HOSTBIN:$STUBS:$PATH"
expect "a host whose figures can't be read runs the floors" 0 \
    "check-skill: suites at once: up to 4, script cases at once: up to 1 (processors: unknown, MiB of memory: unknown)"
# Without a working nproc the count comes from getconf, then from sysctl, and
# without a meminfo the memory comes from sysctl, in bytes, as on macOS.
MACBIN="$WORK/macbin"
mkdir -p "$MACBIN"
printf '#!/bin/sh\nexit 1\n' > "$MACBIN/nproc"
cat > "$MACBIN/getconf" <<'EOF'
#!/bin/sh
[ "$1" = _NPROCESSORS_ONLN ] && [ -n "$FAKE_CONF" ] && echo "$FAKE_CONF"
EOF
cat > "$MACBIN/sysctl" <<'EOF'
#!/bin/sh
case "$*" in
    "-n hw.ncpu") echo "$FAKE_CPUS" ;;
    "-n hw.memsize") echo "$FAKE_BYTES" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$MACBIN/nproc" "$MACBIN/getconf" "$MACBIN/sysctl"
FAKE_CONF=20 FAKE_CPUS=99 FAKE_BYTES=6442450944 CHECK_SKILL_MEMINFO="$WORK/no-meminfo" \
    run_check "$MACBIN:$STUBS:$PATH"
expect "with no nproc and no meminfo, getconf gives the processors and sysctl the memory" 0 \
    "check-skill: suites at once: up to 6, script cases at once: up to 6 (processors: 20, MiB of memory: 6144)"
FAKE_CONF="" FAKE_CPUS=10 FAKE_BYTES=17179869184 CHECK_SKILL_MEMINFO="$WORK/no-meminfo" \
    run_check "$MACBIN:$STUBS:$PATH"
expect "  ... and with no getconf either, sysctl gives both" 0 \
    "check-skill: suites at once: up to 5, script cases at once: up to 5 (processors: 10, MiB of memory: 16384)"
CHECK_SKILL_JOBS=3 run_check
expect "CHECK_SKILL_JOBS wins over the host for both" 0 \
    "check-skill: suites at once: up to 3, script cases at once: up to 3 (CHECK_SKILL_JOBS)"

# An exported CHECK_SKILL_JOBS must not reach this suite's cases. This runs the
# lines above SCRIPT_DIR, the ones that clear the environment, with it exported.
preamble=$(sed '/^SCRIPT_DIR=/,$d' "$SCRIPT_DIR/check-skill_test.sh")
left=$(CHECK_SKILL_JOBS=7 "$BASH_BIN" -c "$preamble
echo \"jobs=\${CHECK_SKILL_JOBS-unset}\"" "$SCRIPT_DIR/check-skill_test.sh" 2>&1)
if [ "$left" = "jobs=unset" ]; then
    pass "an exported CHECK_SKILL_JOBS doesn't reach the suite's cases"
else
    fail "an exported CHECK_SKILL_JOBS doesn't reach the suite's cases: got [$left]"
fi

# Each suite's verdict and time print as it ends, not when its turn in the
# glob's order comes.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'sleep 2\nexit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
printf 'exit 1\n' > "$ROOT/skills/demo/scripts/b_test.sh"
printf 'echo "SUITE-SKIPPED: no tool"\nexit 87\n' > "$ROOT/skills/demo/scripts/c_test.sh"
CHECK_SKILL_JOBS=3 run_check
ended=$(printf '%s\n' "$OUT" | sed -n 's/^check-skill: ended bash skills\/demo\/scripts\///p')
if [ "$(printf '%s\n' "$ended" | grep -cE '^(b_test\.sh: failed|c_test\.sh: skipped itself) in [01] s$')" = 2 ] \
    && [ "$(printf '%s\n' "$ended" | tail -n 1 | grep -cE '^a_test\.sh: passed in [234] s$')" = 1 ]; then
    pass "the check prints how long each suite took, as it ends"
else
    fail "the check prints how long each suite took, as it ends: got [$ended]"
fi
expect "  ... and the suites' whole time closes the step" 1 "check-skill: suites took "

# The line is there while another suite still runs, also in a run with no
# summary to keep: b_test.sh passes only once it has read a_test.sh's line.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'exit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
cat > "$ROOT/skills/demo/scripts/b_test.sh" <<EOF
n=0
until grep -q '^check-skill: ended bash skills/demo/scripts/a_test\.sh: passed in ' "$WORK/at-once.out"; do
    n=\$((n + 1))
    [ "\$n" -lt 100 ] || exit 1
    sleep 0.1
done
EOF
(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" CHECK_SKILL_JOBS=2 \
    "$BASH_BIN" "$CHECK_SH" demo >"$WORK/at-once.out" 2>&1)
RC=$?
OUT=$(cat "$WORK/at-once.out")
expect "a suite's line is in the log while another suite still runs" 0 "ok: bash skills/demo/scripts/b_test.sh"

# A suite whose wrapper dies before writing its status (here the suite kills
# its own parent) fails the check by name; the suites after it still report.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'kill -KILL $PPID\nexit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
printf 'exit 0\n' > "$ROOT/skills/demo/scripts/b_test.sh"
run_check
expect "a suite with no exit status recorded fails the check" 1 \
    "bash skills/demo/scripts/a_test.sh (no exit status recorded)" "ok: bash skills/demo/scripts/b_test.sh"

# With one job at a time, that dead wrapper still frees its slot: the check
# goes on to the next suite instead of waiting for a status that never comes.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
printf 'kill -KILL $PPID\nexit 0\n' > "$ROOT/skills/demo/scripts/a_test.sh"
printf 'exit 0\n' > "$ROOT/skills/demo/scripts/b_test.sh"
CHECK_SKILL_JOBS=1 run_check_bounded 30
expect "CHECK_SKILL_JOBS=1 goes past a suite with no exit status" 1 \
    "bash skills/demo/scripts/a_test.sh (no exit status recorded)" "ok: bash skills/demo/scripts/b_test.sh"

# A check stopped with TERM stops the suites it started: each suite records
# its pid and sleeps; after the stop, none of them may still be alive.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
for s in a b; do
    printf 'echo $$ > "$MARKS/pid.%s"\nsleep 30 &\necho $! > "$MARKS/pid.%s.child"\nwait\n' "$s" "$s" \
        > "$ROOT/skills/demo/scripts/${s}_test.sh"
done
# The check itself runs in the background, so $CHECKER is its own pid.
cd "$WORK" || exit 1
CHECK_SKILL_JOBS=2 CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" demo >/dev/null 2>&1 &
CHECKER=$!
cd - >/dev/null || exit 1
n=0
while [ "$(ls "$MARKS" | grep -c '^pid\.')" -lt 4 ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
kill -TERM "$CHECKER"
wait "$CHECKER" 2>/dev/null
sleep 0.5
alive=""
for f in "$MARKS"/pid.*; do
    [ -f "$f" ] || continue
    process_running "$(cat "$f")" && alive="$alive $(cat "$f")"
done
if [ "$(ls "$MARKS" | grep -c '^pid\.')" = 4 ] && [ -z "$alive" ]; then
    pass "a stopped check stops the suites it started, and what they started"
else
    fail "a stopped check stops the suites it started: still alive:${alive:- none}, pid files $(ls "$MARKS" | grep -c '^pid\.')"
    for p in $alive; do kill "$p" 2>/dev/null; done
fi

# A plain TERM to the check reaches everything its suites started, however
# deep, and stops a suite that ignores TERM too. Each suite records the pids
# that must not survive:
#   deep:   the suite runs a script that runs a sleep, three levels below the
#           job that waits on the suite;
#   deaf:   the suite ignores TERM, and so does the sleep it starts, which
#           inherits the ignored signal;
#   orphan: the suite's sleep is left behind by a subshell that has already
#           exited, so it belongs to pid 1, not to the suite.
# `stopped_tree leader` runs the check as its own job, so it leads its process
# group the way it does as a terminal's job or as the verification gate's
# command, and all three suites run. `stopped_tree shared` runs it in this
# harness's group, where only its descendants are its own: the orphan suite is
# left out, and the other two show the walk of the tree reaches them without
# the group.
stopped_tree() {
    local mode="$1" want=4 f p n=0 alive=""
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    rm -rf "$MARKS"; mkdir -p "$MARKS"
    printf 'sleep 30 &\necho $! > "$MARKS/pid.deep"\nwait\n' > "$ROOT/skills/demo/scripts/deep-helper.sh"
    printf 'bash "$(dirname "$0")/deep-helper.sh" &\nwait\n' > "$ROOT/skills/demo/scripts/deep_test.sh"
    printf 'trap "" TERM\necho $$ > "$MARKS/pid.deaf"\nsleep 30 &\necho $! > "$MARKS/pid.deaf.child"\nwait\n' \
        > "$ROOT/skills/demo/scripts/deaf_test.sh"
    if [ "$mode" = leader ]; then
        printf '( sleep 30 &\n  echo $! > "$MARKS/pid.orphan" )\nsleep 30 &\nwait\n' \
            > "$ROOT/skills/demo/scripts/orphan_test.sh"
    else
        want=3
    fi
    cd "$WORK" || exit 1
    [ "$mode" = leader ] && set -m
    CHECK_SKILL_JOBS=3 CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" demo >/dev/null 2>&1 &
    CHECKER=$!
    set +m
    cd - >/dev/null || exit 1
    while [ "$(ls "$MARKS" | grep -c '^pid\.')" -lt "$want" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    kill -TERM "$CHECKER"
    wait "$CHECKER" 2>/dev/null
    sleep 0.5
    for f in "$MARKS"/pid.*; do
        [ -f "$f" ] || continue
        process_running "$(cat "$f")" && alive="$alive $(basename "$f")=$(cat "$f")"
    done
    if [ "$(ls "$MARKS" | grep -c '^pid\.')" = "$want" ] && [ -z "$alive" ]; then
        pass "a plain TERM to the check ($mode group) stops its suites' deepest descendants and a suite ignoring TERM${2:+, $2}"
    else
        fail "a plain TERM to the check ($mode group) left processes running:${alive:- none}, pid files $(ls "$MARKS" | grep -c '^pid\.')"
        for p in $alive; do kill -KILL "${p#*=}" 2>/dev/null; done
    fi
}
stopped_tree leader "and an orphaned child"
stopped_tree shared

# -- Launch order ----------------------------------------------------------------
# check-skill.tsv's cost rows start the costliest suites first; a suite with no
# row starts after them, in the glob's order. Results still print in the glob's
# order.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
for s in a b c d e; do
    printf 'echo %s >> "$MARKS/started"\n' "$s" > "$ROOT/skills/demo/scripts/${s}_test.sh"
done
printf '# costs\ncost\tb_test.sh\t5\ncost\td_test.sh\t300\ncost\ta_test.sh\t40\n' \
    > "$ROOT/skills/demo/check-skill.tsv"
CHECK_SKILL_JOBS=1 run_check
expect "suites with cost rows pass" 0 "ok: bash skills/demo/scripts/e_test.sh"
started=$(tr '\n' ' ' < "$MARKS/started")
if [ "$started" = "d a b c e " ]; then
    pass "suites launch costliest first, the ones with no cost row last in the glob's order"
else
    fail "launch order: got [$started], want [d a b c e ]"
fi
order=$(printf '%s\n' "$OUT" | grep -E '^ok: bash ' | sed 's/.*scripts\///' | tr '\n' ' ')
if [ "$order" = "a_test.sh b_test.sh c_test.sh d_test.sh e_test.sh " ]; then
    pass "results still print in the glob's order"
else
    fail "results print in the glob's order: got [$order]"
fi

# -- Where a stopped check stood --------------------------------------------------
# Each launch prints a line, and a TERM prints, before the suites are stopped,
# how many suites finished and which are still running, so the log of a check
# stopped at its time limit says where it stood.
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
printf 'exit 0\n' > "$ROOT/skills/demo/scripts/fast_test.sh"
printf ': > "$MARKS/slow.started"\nsleep 30 &\nwait\n' > "$ROOT/skills/demo/scripts/slow_test.sh"
cd "$WORK" || exit 1
CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" demo >"$WORK/stopped.out" 2>&1 &
CHECKER=$!
cd - >/dev/null || exit 1
n=0
while [ ! -f "$MARKS/slow.started" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
sleep 1
kill -TERM "$CHECKER"
wait "$CHECKER" 2>/dev/null
OUT=$(cat "$WORK/stopped.out")
if out_has "check-skill: started bash skills/demo/scripts/slow_test.sh (" \
    && grep -q '^check-skill: stopped with 1 of 2 suites done; still running: .*skills/demo/scripts/slow_test\.sh' <<EOF
$OUT
EOF
then
    pass "a stopped check names each launch, and how many suites finished and which still run"
else
    fail "a stopped check doesn't say where it stood"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

# The suite that had ended left its time in that log.
if grep -qE '^check-skill: ended bash skills/demo/scripts/fast_test\.sh: passed in [0-9]+ s$' "$WORK/stopped.out"; then
    pass "a stopped check has printed the time of each suite that ended"
else
    fail "a stopped check lost the time of a suite that ended"
fi

# -- Selecting suites by changed path (--changed) ---------------------------------
# select_tree: skill demo with a check-skill.tsv and these scripts:
#   lib.sh       sourced by one.sh and two.sh, so shared without a row
#   pinned.sh    named on a shared row
#   one.sh       run by caller.sh
#   caller.sh    runs one.sh
#   lonely.sh    named by the engine suite alone
#   orphan.sh    named by no suite
#   two.sh       named by no suite, but two_test.sh is its own
# and suites one_test.sh (names one.sh), caller_test.sh (names caller.sh),
# two_test.sh (names nothing), flow_engine_test.sh (names one.sh and
# lonely.sh), and testdata/lib.sh. Each suite passes.
select_tree() {
    new_tree
    local d="$ROOT/skills/demo/scripts"
    mkdir -p "$d/testdata"
    printf 'shared\tpinned.sh\n' > "$ROOT/skills/demo/check-skill.tsv"
    printf 'x=1\n' > "$d/lib.sh"
    printf 'pinned\n' > "$d/pinned.sh"
    printf '. "$HERE/lib.sh"\n' > "$d/one.sh"
    printf '. "$HERE/lib.sh"\n' > "$d/two.sh"
    printf 'bash "$HERE/one.sh"\n' > "$d/caller.sh"
    printf 'lonely\n' > "$d/lonely.sh"
    printf 'orphan\n' > "$d/orphan.sh"
    printf 'helper\n' > "$d/testdata/lib.sh"
    printf '# one.sh\nexit 0\n' > "$d/one_test.sh"
    printf '# caller.sh\nexit 0\n' > "$d/caller_test.sh"
    printf 'exit 0\n' > "$d/two_test.sh"
    printf '# one.sh lonely.sh\nexit 0\n' > "$d/flow_engine_test.sh"
}
ALL_DEMO="skills/demo/scripts/caller_test.sh skills/demo/scripts/flow_engine_test.sh skills/demo/scripts/one_test.sh skills/demo/scripts/two_test.sh"

# run_list <changed paths, one per line>: --changed --list on demo; LISTED is
# the selected suites, sorted and space-separated.
run_list() {
    OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$1" \
        "$BASH_BIN" "$CHECK_SH" --changed --list "${SKILL_ARG:-demo}" 2>&1)
    RC=$?
    LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
}

# expect_listed <name> <want, sorted and space-separated> [<substring>]
expect_listed() {
    if [ "$RC" != 0 ]; then
        fail "$1: exit $RC"; printf '%s\n' "$OUT" | sed 's/^/    /'; return
    fi
    if [ "$LISTED" != "$2" ]; then
        fail "$1: selected [$LISTED], want [$2]"; printf '%s\n' "$OUT" | sed 's/^/    /'; return
    fi
    if [ -n "${3:-}" ] && ! out_has "$3"; then
        fail "$1: output lacks '$3'"; printf '%s\n' "$OUT" | sed 's/^/    /'; return
    fi
    pass "$1"
}

select_tree
run_list skills/demo/scripts/one.sh
expect_listed "a one-script change selects its own suite and its caller's, no engine suite" \
    "skills/demo/scripts/caller_test.sh skills/demo/scripts/one_test.sh" "selects 2 of 4 suites"
if [ ! -s "$SHIRABE_LOG" ]; then
    pass "--list runs no check"
else
    fail "--list ran shirabe validate"
fi

select_tree
run_list skills/demo/scripts/caller.sh
expect_listed "a script nothing else runs selects only the suites naming it" \
    "skills/demo/scripts/caller_test.sh"

select_tree
run_list skills/demo/scripts/two_test.sh
expect_listed "a changed suite selects itself" "skills/demo/scripts/two_test.sh"

select_tree
run_list skills/demo/scripts/two.sh
expect_listed "a script's own suite is selected though it doesn't name the script" \
    "skills/demo/scripts/two_test.sh"

select_tree
run_list skills/demo/scripts/lonely.sh
expect_listed "a script only an engine suite names selects that engine suite" \
    "skills/demo/scripts/flow_engine_test.sh"

select_tree
run_list "skills/demo/scripts/caller.sh
skills/demo/scripts/two_test.sh"
expect_listed "selections from several paths add up" \
    "skills/demo/scripts/caller_test.sh skills/demo/scripts/two_test.sh"

# evals/ (shirabe#851): the suites that can read it, none in select_tree.
select_tree
run_list "skills/demo/evals/evals.json
skills/demo/evals/fixtures/plan.md"
expect_listed "an evals-only change selects no suite when none reads evals/" "" \
    "selects 0 of 4 suites"

select_tree
run_list "skills/demo/evals/evals.json
skills/demo/scripts/caller.sh"
expect_listed "an evals change beside a script change selects what the script change does" \
    "skills/demo/scripts/caller_test.sh"

select_tree
run_list skills/other/evals/evals.json
expect_listed "another skill's evals/ is classified the same way" "" "selects 0 of 4 suites"

# evals_tree: select_tree plus fixtures.sh, a helper that names evals/, and
# wrapper.sh, which names fixtures.sh; a suite for each way to reach evals/;
# and near_test.sh, whose record_find and --repo look like a walk and aren't.
evals_tree() {
    select_tree
    local d="$ROOT/skills/demo/scripts"
    printf 'cat "$HERE/../evals/fixtures/plan.md"\n' > "$d/fixtures.sh"
    printf '. "$HERE/fixtures.sh"\n' > "$d/wrapper.sh"
    printf '# ../evals/fixtures\nexit 0\n' > "$d/reader_test.sh"
    printf 'find "$HERE/.." -name "*.md"\nexit 0\n' > "$d/find_test.sh"
    printf 'grep -rn x "$HERE/.."\nexit 0\n' > "$d/grepr_test.sh"
    printf 'grep -l -R x "$HERE/.."\nexit 0\n' > "$d/grepcap_test.sh"
    printf 'git ls-files -- skills/demo\nexit 0\n' > "$d/lsfiles_test.sh"
    printf '# fixtures.sh\nexit 0\n' > "$d/uses_test.sh"
    printf '# wrapper.sh\nexit 0\n' > "$d/deep_test.sh"
    printf 'record_find x\ngrep -q -- --repo y\nexit 0\n' > "$d/near_test.sh"
}
evals_tree
run_list skills/demo/evals/fixtures/plan.md
expect_listed "an evals change selects the suites that name evals, walk the tree, or reach a helper that names evals" \
    "skills/demo/scripts/deep_test.sh skills/demo/scripts/find_test.sh skills/demo/scripts/grepcap_test.sh skills/demo/scripts/grepr_test.sh skills/demo/scripts/lsfiles_test.sh skills/demo/scripts/reader_test.sh skills/demo/scripts/uses_test.sh" \
    "selects 7 of 12 suites"

# Every way to reach every suite. Each case's reason must be printed too.
for c in \
    "skills/demo/scripts/pinned.sh|no suite names skills/demo/scripts/pinned.sh" \
    "skills/demo/scripts/testdata/lib.sh|is shared test code" \
    "skills/demo/check-skill.tsv|is not one of skills/demo's scripts" \
    "skills/demo/SKILL.md|no suite names skills/demo/SKILL.md" \
    "scripts/check-skill.sh|is not one of skills/demo's scripts" \
    "skills/other/x.sh|is not one of skills/demo's scripts" \
    "skills/other/scripts/evals/x.sh|is not one of skills/demo's scripts" \
    "skills/demo/scripts/evals/x.sh|is shared test code" \
    "skills/demo/scripts/orphan.sh|no suite names" \
    "skills/demo/scripts/gone.sh|is deleted" \
    "skills/demo/scripts/gone_test.sh|is deleted"; do
    path=${c%%|*}
    select_tree
    run_list "skills/demo/scripts/one.sh
$path"
    expect_listed "a change to $path runs every suite" "$ALL_DEMO" "${c#*|}"
done

select_tree
run_list ""
expect_listed "no changed path runs every suite" "$ALL_DEMO" "no changed path"

select_tree
rm "$ROOT/skills/demo/check-skill.tsv"
run_list skills/demo/scripts/one.sh
expect_listed "a skill with no check-skill.tsv runs every suite" "$ALL_DEMO" "has no check-skill.tsv"
run_list skills/demo/evals/evals.json
expect_listed "  ... but an evals-only change still selects its readers" "" "selects 0 of 4 suites"
run_list "skills/demo/evals/evals.json
skills/demo/scripts/caller.sh"
expect_listed "  ... and an evals change beside any other runs every suite" "$ALL_DEMO" \
    "has no check-skill.tsv"

# Only a shared, all or walk row opts a skill in to the narrower selection. The
# other kinds order and split the suites, and a skill that has just them has
# never had its suites classified.
for c in \
    'cost\tone_test.sh\t5' \
    'own-slice\tone_test.sh' \
    'alone\tone_test.sh' \
    'local-parts\t2' \
    'cost\tone_test.sh\t5\nown-slice\ttwo_test.sh\nlocal-parts\t2'; do
    select_tree
    printf '%b\n' "$c" > "$ROOT/skills/demo/check-skill.tsv"
    run_list skills/demo/scripts/one.sh
    expect_listed "a check-skill.tsv with only [$c] runs every suite" "$ALL_DEMO" \
        "has no shared, all or walk row"
done
run_list skills/demo/evals/evals.json
expect_listed "  ... but an evals-only change still selects its readers" "" "selects 0 of 4 suites"
# A malformed walk row still opts the skill in, so the row is reported and every
# suite runs, on an evals-only change too.
for c in 'walk' 'walk\t'; do
    select_tree
    printf 'cost\tone_test.sh\t5\n%b\n' "$c" > "$ROOT/skills/demo/check-skill.tsv"
    run_list skills/demo/evals/evals.json
    expect_listed "an evals-only change with the malformed row [$c] runs every suite" "$ALL_DEMO" \
        "is a malformed walk row"
done
for c in 'shared\tpinned.sh' 'all\tpinned.sh' 'walk\ttwo_test.sh\tdata/*'; do
    select_tree
    printf 'cost\tone_test.sh\t5\n%b\n' "$c" > "$ROOT/skills/demo/check-skill.tsv"
    run_list skills/demo/scripts/caller.sh
    expect_listed "a [$c] row beside a cost row narrows" \
        "skills/demo/scripts/caller_test.sh" "selects 1 of 4 suites"
done

# A Markdown file outside skills/ (a design doc) selects only the suites that
# name it, so beside a script change it selects what the script change does.
select_tree
run_list "docs/designs/DESIGN-demo.md
skills/demo/scripts/caller.sh"
expect_listed "a design doc beside a script change selects what the script change does" \
    "skills/demo/scripts/caller_test.sh"

# A koto-templates/*.compat.json is read by the skill's scripts: it selects the
# suites that name it or a script that reads it, unit suites before engine
# suites, as a change to that script would.
select_tree
mkdir -p "$ROOT/skills/demo/koto-templates"
printf '{}\n' > "$ROOT/skills/demo/koto-templates/demo.compat.json"
printf 'jq . "$HERE/../koto-templates/demo.compat.json"\n' > "$ROOT/skills/demo/scripts/fingerprint.sh"
printf '# fingerprint.sh\nexit 0\n' > "$ROOT/skills/demo/scripts/fingerprint_test.sh"
printf '# demo.compat.json\nexit 0\n' > "$ROOT/skills/demo/scripts/compat_engine_test.sh"
run_list skills/demo/koto-templates/demo.compat.json
expect_listed "a compat.json change selects the unit suites of the scripts that read it" \
    "skills/demo/scripts/fingerprint_test.sh"

# -- What a shared script or one of the skill's documents reaches (shirabe#1934) --
# reach_tree: select_tree plus
#   koto-templates/demo.md   front matter runs gate.sh; a comment there names
#                            quiet.sh; the body names body.sh
#   gate.sh, quiet.sh        on shared rows; own suites gate_test.sh and
#                            quiet_test.sh, which name nothing
#   body.sh                  on a shared row, named by body_test.sh only
#   mod.jq                   on a shared row; uses.sh includes it as "mod"
#   references/guide.md      read by reader.sh by path; SKILL.md lists it,
#                            and table.sh reads SKILL.md
#   noter.sh                 names guide.md and gate.sh in comments only
#   references/stray.md      named by nothing, and not listed in SKILL.md
# and suites reader_test.sh, table_test.sh, noter_test.sh, uses_test.sh and
# tpl_test.sh (names demo.md), each naming its script in a comment.
reach_tree() {
    select_tree
    local s="$ROOT/skills/demo" d="$ROOT/skills/demo/scripts"
    mkdir -p "$s/koto-templates" "$s/references"
    printf 'shared\tgate.sh\nshared\tquiet.sh\nshared\tbody.sh\nshared\tmod.jq\nshared\tpinned.sh\n' \
        > "$s/check-skill.tsv"
    printf '%s\n' '---' 'states:' '  check:' '    gates:' '      ok:' \
        '        # quiet.sh used to run here' \
        "        command: 'bash \"{{PLUGIN_ROOT}}/skills/demo/scripts/gate.sh\"'" '---' '' \
        '## check' '' 'Run body.sh yourself.' > "$s/koto-templates/demo.md"
    printf 'guide\n' > "$s/references/guide.md"
    printf 'stray\n' > "$s/references/stray.md"
    printf '| `references/guide.md` | always |\n' > "$s/SKILL.md"
    printf 'gate\n' > "$d/gate.sh"
    printf 'quiet\n' > "$d/quiet.sh"
    printf 'body\n' > "$d/body.sh"
    printf 'def m: 1;\n' > "$d/mod.jq"
    printf 'jq -L "$HERE" '"'"'include "mod"; m'"'"'\n' > "$d/uses.sh"
    printf 'cat "$HERE/../references/guide.md"\n' > "$d/reader.sh"
    printf 'awk 1 "$HERE/../SKILL.md"\n' > "$d/table.sh"
    printf '# guide.md says when gate.sh runs\ntrue\n' > "$d/noter.sh"
    printf 'exit 0\n' > "$d/gate_test.sh"
    printf 'exit 0\n' > "$d/quiet_test.sh"
    printf '# body.sh\nexit 0\n' > "$d/body_test.sh"
    printf '# reader.sh\nexit 0\n' > "$d/reader_test.sh"
    printf '# table.sh\nexit 0\n' > "$d/table_test.sh"
    printf '# noter.sh\nexit 0\n' > "$d/noter_test.sh"
    printf '# uses.sh\nexit 0\n' > "$d/uses_test.sh"
    printf '# demo.md\nexit 0\n' > "$d/tpl_test.sh"
}
RD="skills/demo/scripts"

# caller.sh runs one.sh, which sources lib.sh: caller_test.sh reaches lib.sh
# two scripts away, so it runs too.
reach_tree
run_list skills/demo/scripts/lib.sh
expect_listed "a script two files source selects what it and they reach, through every caller in the chain, their own suites too, not every suite" \
    "$RD/caller_test.sh $RD/flow_engine_test.sh $RD/one_test.sh $RD/two_test.sh" "selects 4 of 12 suites"

reach_tree
run_list skills/demo/scripts/gate.sh
expect_listed "a shared script the template's front matter runs selects its own suite and every engine suite" \
    "$RD/flow_engine_test.sh $RD/gate_test.sh"

reach_tree
run_list skills/demo/scripts/quiet.sh
expect_listed "  ... but one only a front-matter comment names selects no engine suite" \
    "$RD/quiet_test.sh"

reach_tree
run_list skills/demo/scripts/body.sh
expect_listed "  ... nor one only the template's body names, which koto doesn't run" \
    "$RD/body_test.sh"

reach_tree
run_list skills/demo/scripts/mod.jq
expect_listed "a shared jq module reaches the scripts that include it by its stem" \
    "$RD/uses_test.sh"

reach_tree
run_list skills/demo/koto-templates/demo.md
expect_listed "a template change selects the suites that name it and every engine suite" \
    "$RD/flow_engine_test.sh $RD/tpl_test.sh"

reach_tree
run_list skills/demo/references/guide.md
expect_listed "a reference doc selects the suites of the scripts that read it, by path or through SKILL.md's table, not a comment's" \
    "$RD/reader_test.sh $RD/table_test.sh"

reach_tree
run_list skills/demo/SKILL.md
expect_listed "SKILL.md selects the suites of the scripts that read it" \
    "$RD/table_test.sh"

reach_tree
run_list "skills/demo/references/guide.md
skills/demo/koto-templates/demo.md
skills/demo/scripts/caller.sh"
expect_listed "a template, a reference doc and a script together select what each reaches" \
    "$RD/caller_test.sh $RD/flow_engine_test.sh $RD/reader_test.sh $RD/table_test.sh $RD/tpl_test.sh"

REACH_ALL_DEMO="$RD/body_test.sh $RD/caller_test.sh $RD/flow_engine_test.sh $RD/gate_test.sh $RD/noter_test.sh $RD/one_test.sh $RD/quiet_test.sh $RD/reader_test.sh $RD/table_test.sh $RD/tpl_test.sh $RD/two_test.sh $RD/uses_test.sh"

# Callers are followed to the end of the chain: hops_test.sh names only
# hop1.sh, which runs hop2.sh, which runs the changed hop3.sh. hop3.sh runs
# hop1.sh too, a cycle the walk must end.
reach_tree
printf 'shared\thop3.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
printf 'bash "$HERE/hop2.sh"\n' > "$ROOT/$RD/hop1.sh"
printf 'bash "$HERE/hop3.sh"\n' > "$ROOT/$RD/hop2.sh"
printf 'bash "$HERE/hop1.sh"\n' > "$ROOT/$RD/hop3.sh"
printf '# hop1.sh\nexit 0\n' > "$ROOT/$RD/hops_test.sh"
run_list skills/demo/scripts/hop3.sh
expect_listed "a suite that reaches a shared script two scripts away is selected, and a cycle of callers ends" \
    "$RD/hops_test.sh" "selects 1 of 13 suites"

# The template's front matter runs gate.sh, which runs mid.sh, which runs the
# changed deep.sh: koto reaches deep.sh in an engine run, so every engine
# suite runs, with gate.sh's own suite.
reach_tree
printf 'shared\tdeep.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
printf 'bash "$HERE/mid.sh"\n' > "$ROOT/$RD/gate.sh"
printf 'bash "$HERE/deep.sh"\n' > "$ROOT/$RD/mid.sh"
printf 'deep\n' > "$ROOT/$RD/deep.sh"
run_list skills/demo/scripts/deep.sh
expect_listed "a script the front matter reaches through two callers selects every engine suite" \
    "$RD/flow_engine_test.sh $RD/gate_test.sh"

# A file under a subdirectory of scripts/ is a caller only on a code line:
# testdata/runs.sh runs the changed noted.sh, so runs_test.sh is selected;
# testdata/notes.sh names noted.sh only in a comment, so notes_test.sh isn't.
reach_tree
printf 'shared\tnoted.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
printf 'noted\n' > "$ROOT/$RD/noted.sh"
printf 'bash "$HERE/../noted.sh"\n' > "$ROOT/$RD/testdata/runs.sh"
printf '# noted.sh used to be run from here\ntrue\n' > "$ROOT/$RD/testdata/notes.sh"
printf 'exit 0\n' > "$ROOT/$RD/noted_test.sh"
printf '# testdata/runs.sh\nexit 0\n' > "$ROOT/$RD/runs_test.sh"
printf '# testdata/notes.sh\nexit 0\n' > "$ROOT/$RD/notes_test.sh"
run_list skills/demo/scripts/noted.sh
expect_listed "a file under scripts/ subdirectories that names a script only in a comment is not its caller" \
    "$RD/noted_test.sh $RD/runs_test.sh" "selects 2 of 15 suites"

# runner.sh is on an `all` row: it runs every suite. A change to it, to a
# shared script it reaches through step.sh, to a plain script it runs, or to
# leaf.sh, a plain script only middle.sh names, which runner.sh runs, runs
# every suite.
# runner_tree: reach_tree plus runner.sh on an `all` row, running step.sh and
# middle.sh; step.sh runs the shared wrapped.sh, middle.sh the plain leaf.sh.
runner_tree() {
    reach_tree
    printf 'all\trunner.sh\nshared\twrapped.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
    printf 'bash "$HERE/step.sh"\nbash "$HERE/middle.sh"\nfor t in "$HERE"/*_test.sh; do bash "$t"; done\n' \
        > "$ROOT/$RD/runner.sh"
    printf 'bash "$HERE/wrapped.sh"\n' > "$ROOT/$RD/step.sh"
    printf 'wrapped\n' > "$ROOT/$RD/wrapped.sh"
    printf 'bash "$HERE/leaf.sh"\n' > "$ROOT/$RD/middle.sh"
    printf 'leaf\n' > "$ROOT/$RD/leaf.sh"
}
for c in \
    "skills/demo/scripts/runner.sh|runner.sh runs every suite (an all row of check-skill.tsv)" \
    "skills/demo/scripts/wrapped.sh|wrapped.sh is reached through runner.sh, which runs every suite" \
    "skills/demo/scripts/step.sh|step.sh is reached through runner.sh, which runs every suite" \
    "skills/demo/scripts/leaf.sh|leaf.sh is reached through runner.sh, which runs every suite"; do
    runner_tree
    run_list "${c%%|*}"
    expect_listed "a change to ${c%%|*}, with runner.sh on an all row, runs every suite" \
        "$REACH_ALL_DEMO" "${c#*|}"
done

# A plain script whose callers never reach runner.sh still selects its own
# suite and its caller's, nothing more.
runner_tree
printf 'apart\n' > "$ROOT/$RD/apart.sh"
printf 'bash "$HERE/apart.sh"\n' > "$ROOT/$RD/user.sh"
printf 'exit 0\n' > "$ROOT/$RD/apart_test.sh"
printf '# user.sh\nexit 0\n' > "$ROOT/$RD/user_test.sh"
run_list skills/demo/scripts/apart.sh
expect_listed "a plain script no all-row script reaches still selects only its own and its callers' suites" \
    "$RD/apart_test.sh $RD/user_test.sh" "selects 2 of 14 suites"

# A reach nobody can see still runs every suite.
for c in \
    "skills/demo/scripts/pinned.sh|no suite names skills/demo/scripts/pinned.sh" \
    "skills/demo/references/gone.md|is deleted" \
    "skills/demo/koto-templates/gone.md|is deleted" \
    "skills/demo/references/stray.md|no suite names skills/demo/references/stray.md"; do
    reach_tree
    # stray.md sits beside guide.md, which reader.sh reads by path, so the
    # `references` name form reaches reader.sh: drop it to leave stray.md
    # named by nothing.
    case "$c" in *stray.md*) printf 'true\n' > "$ROOT/$RD/reader.sh" ;; esac
    run_list "skills/demo/scripts/one.sh
${c%%|*}"
    expect_listed "a change to ${c%%|*} runs every suite" "$REACH_ALL_DEMO" "${c#*|}"
done

# -- Suites that walk the tree (walk rows) ------------------------------------------
# walk_tree: reach_tree plus scan_test.sh, a suite that names nothing and walks
# the skill's scripts/*.sh (its suites left out) and references/, declared on
# walk rows. A change to a file its walk covers selects it whatever else the
# path selects: a plain script, a shared one, a reference doc.
walk_tree() {
    reach_tree
    printf 'walk\tscan_test.sh\tscripts/*.sh\t*_test.sh\nwalk\tscan_test.sh\treferences/*\n' \
        >> "$ROOT/skills/demo/check-skill.tsv"
    printf 'find "$HERE/.." -type f\nexit 0\n' > "$ROOT/$RD/scan_test.sh"
}
WALK_ALL_DEMO="$RD/body_test.sh $RD/caller_test.sh $RD/flow_engine_test.sh $RD/gate_test.sh $RD/noter_test.sh $RD/one_test.sh $RD/quiet_test.sh $RD/reader_test.sh $RD/scan_test.sh $RD/table_test.sh $RD/tpl_test.sh $RD/two_test.sh $RD/uses_test.sh"

walk_tree
run_list skills/demo/scripts/one.sh
expect_listed "a walk row selects its suite for a plain script its walk covers, beside the script's own and its caller's" \
    "$RD/caller_test.sh $RD/one_test.sh $RD/scan_test.sh" "selects 3 of 13 suites"

walk_tree
run_list skills/demo/scripts/gate.sh
expect_listed "a walk row selects its suite for a shared script its walk covers, beside what the script reaches" \
    "$RD/flow_engine_test.sh $RD/gate_test.sh $RD/scan_test.sh"

walk_tree
run_list skills/demo/references/guide.md
expect_listed "a walk row selects its suite for a document its walk covers, beside what the document reaches" \
    "$RD/reader_test.sh $RD/scan_test.sh $RD/table_test.sh"

walk_tree
run_list skills/demo/SKILL.md
expect_listed "a walk row doesn't select its suite for a path outside its glob" "$RD/table_test.sh"

walk_tree
run_list skills/demo/scripts/mod.jq
expect_listed "  ... nor for a file of another kind in the walked directory" "$RD/uses_test.sh"

walk_tree
run_list skills/demo/scripts/two_test.sh
expect_listed "  ... nor for a path its skip glob leaves out" "$RD/two_test.sh"

walk_tree
run_list docs/designs/DESIGN-demo.md
expect_listed "  ... nor for a path outside the skill's directory" "" "selects 0 of 13 suites"

walk_tree
run_list "skills/demo/scripts/one.sh
skills/demo/scripts/pinned.sh"
expect_listed "a walked path that otherwise runs every suite still runs every suite" \
    "$WALK_ALL_DEMO" "no suite names skills/demo/scripts/pinned.sh"

# A walk row that can't be used would drop its suite, so it runs every suite.
# Each row is written with \t for a tab.
for c in \
    'walk\tnope_test.sh\t*|names nope_test.sh, which is not one of skills/demo'"'"'s suites' \
    'walk\tone.sh\t*|names one.sh, which is not one of skills/demo'"'"'s suites' \
    'walk\tscan_test.sh|is a malformed walk row' \
    'walk\tscan_test.sh\t\t*_test.sh|is a malformed walk row' \
    'walk\tscan_test.sh\t*\t*_test.sh\textra|is a malformed walk row'; do
    walk_tree
    printf '%b\n' "${c%%|*}" >> "$ROOT/skills/demo/check-skill.tsv"
    run_list skills/demo/scripts/one.sh
    expect_listed "a walk row ${c%%|*} runs every suite" "$WALK_ALL_DEMO" "${c#*|}"
done

new_tree
run_check_args() {
    OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" "$@" 2>&1)
    RC=$?
}
# --list needs no koto: the skill gate's closing job lists suites on a runner
# that has none.
select_tree
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$NOKOTO:$TOOLBIN:$SYSTEM_PATH" "$BASH_BIN" "$CHECK_SH" --list demo 2>&1)
RC=$?
expect "--list with no koto on PATH lists the suites" 0 "skills/demo/scripts/"
# --list without --changed prints every suite the plain check launches, one
# repo-relative line each and no --changed header, and runs nothing. select_tree
# also holds a scripts/testdata/ directory and plain scripts, neither a suite.
select_tree
run_check_args --list demo
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
ON_DISK=$(cd "$ROOT" && ls skills/demo/scripts/*_test.sh | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "--list without --changed lists the suites on disk" "$ON_DISK"
if out_has 'check-skill: --changed'; then
    fail "  ... but prints a --changed header"
elif [ -s "$SHIRABE_LOG" ]; then
    fail "  ... but ran shirabe validate"
else
    pass "  ... with no --changed header, running no check"
fi
run_check_args --bogus demo
expect "an unknown option is a usage error" 2 "usage:"

# --changed runs only the selected suites, the other checks as before.
select_tree
printf '# one.sh\nexit 1\n' > "$ROOT/skills/demo/scripts/two_test.sh"
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
    CHECK_SKILL_CHANGED=skills/demo/scripts/caller.sh "$BASH_BIN" "$CHECK_SH" --changed demo 2>&1)
RC=$?
expect "--changed runs the selected suites and skips the rest" 0 \
    "ok: bash skills/demo/scripts/caller_test.sh" "ok: eval shape" "check-skill: demo passed"
if out_has 'two_test.sh'; then
    fail "--changed ran a suite it didn't select"
else
    pass "  ... and an unselected failing suite doesn't run"
fi

# Without CHECK_SKILL_CHANGED, the paths come from git: the merge-base with
# main, committed and uncommitted changes, and untracked files.
select_tree
(cd "$ROOT" && git init -q -b main . && git add -A \
    && git -c user.name=t -c user.email=t@t commit -qm base \
    && git checkout -qb topic && printf 'changed\n' >> skills/demo/scripts/caller.sh \
    && git -c user.name=t -c user.email=t@t commit -qam change) >/dev/null 2>&1
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
    "$BASH_BIN" "$CHECK_SH" --changed --list demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "--changed reads the branch's commits against main" "skills/demo/scripts/caller_test.sh"
printf 'new\n' > "$ROOT/skills/demo/scripts/untracked.sh"
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
    "$BASH_BIN" "$CHECK_SH" --changed --list demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "  ... and counts an untracked file" "$ALL_DEMO" "untracked.sh"

# SHIRABE_VERIFY_BASE, a fix round's base, replaces the merge-base: the branch
# changed caller.sh, then two_test.sh after the base, so only two_test.sh's
# change is the round's.
rm -f "$ROOT/skills/demo/scripts/untracked.sh"
VBASE=$(cd "$ROOT" && git rev-parse HEAD)
(cd "$ROOT" && printf '# again\n' >> skills/demo/scripts/two_test.sh \
    && git -c user.name=t -c user.email=t@t commit -qam round) >/dev/null 2>&1
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" SHIRABE_VERIFY_BASE="$VBASE" \
    "$BASH_BIN" "$CHECK_SH" --changed --list demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "--changed with SHIRABE_VERIFY_BASE diffs against it, not the merge-base" \
    "skills/demo/scripts/two_test.sh" "diffs against SHIRABE_VERIFY_BASE $VBASE"
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
    "$BASH_BIN" "$CHECK_SH" --changed --list demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "  ... and without it, the same branch diffs against the merge-base" \
    "skills/demo/scripts/caller_test.sh skills/demo/scripts/two_test.sh"
# Part 1 of a skill that isn't split is the whole check, so it is narrowed too.
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" SHIRABE_VERIFY_BASE="$VBASE" \
    "$BASH_BIN" "$CHECK_SH" --changed --list --local-part 1 demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "  ... with --local-part 1 of a skill that isn't split as well" \
    "skills/demo/scripts/two_test.sh" "diffs against SHIRABE_VERIFY_BASE $VBASE"
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" SHIRABE_VERIFY_BASE=--output=x \
    "$BASH_BIN" "$CHECK_SH" --changed --list demo 2>&1)
RC=$?
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "  ... and one that names no commit is ignored for the merge-base" \
    "skills/demo/scripts/caller_test.sh skills/demo/scripts/two_test.sh" "is not a commit here"
[ ! -e "$ROOT/x" ] && [ ! -e "$WORK/x" ] && pass "  ... and never reaches git as an option" \
    || fail "SHIRABE_VERIFY_BASE=--output=x wrote a file"
# A part of a split skill isn't: the other part may have no such base, and the
# two have to choose from the same changes.
(cd "$ROOT" && git checkout -q main && printf 'local-parts\t2\n' >> skills/demo/check-skill.tsv \
    && git -c user.name=t -c user.email=t@t commit -qam split && git checkout -qb parts \
    && printf '# more\n' >> skills/demo/scripts/caller.sh && git -c user.name=t -c user.email=t@t commit -qam change) >/dev/null 2>&1
VBASE=$(cd "$ROOT" && git rev-parse HEAD)
(cd "$ROOT" && printf '# again\n' >> skills/demo/scripts/two_test.sh \
    && git -c user.name=t -c user.email=t@t commit -qam round) >/dev/null 2>&1
LISTED=""
for i in 1 2; do
    OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" SHIRABE_VERIFY_BASE="$VBASE" \
        "$BASH_BIN" "$CHECK_SH" --changed --list --local-part "$i" demo 2>&1)
    RC=$?
    expect "part $i of a split skill says it ignores SHIRABE_VERIFY_BASE" 0 \
        "SHIRABE_VERIFY_BASE $VBASE is not used: demo's check runs in parts"
    LISTED="$LISTED$(printf '%s\n' "$OUT" | grep '^skills/')
"
done
LISTED=$(printf '%s' "$LISTED" | sed '/^$/d' | sort | tr '\n' ' ' | sed 's/ $//')
expect_listed "  ... and the two parts choose from the whole branch's changes" \
    "skills/demo/scripts/caller_test.sh skills/demo/scripts/two_test.sh"

# -- Script cases (check 6) -------------------------------------------------------
# The trees new_tree builds hold no script case and no git repository, and
# the check passes them having run none, showing the runner's line that says
# so rather than a count of nothing.
new_tree
run_check
expect "a tree with no script cases passes the script-case check" 0 \
    "no case ran: demo: no script case of its own and none hands off to it" \
    "check-skill: demo passed"
if out_has "ok: script cases (0 of 0 passed)"; then
    fail "  ... and prints no 0 of 0 count"
else
    pass "  ... and prints no 0 of 0 count"
fi

if out_has "exempt: demo: It hands work to nothing."; then
    pass "  ... and shows the exemption it passes by"
else
    fail "  ... and shows the exemption it passes by"
fi

new_tree
rm "$ROOT/skills/demo/evals/evals.json"
printf -- '---\nname: demo\ndescription: d\ndisable-model-invocation: true\n---\n' \
    > "$ROOT/skills/demo/SKILL.md"
run_check
expect "a skill with no evals.json has no script cases of its own" 0 \
    "no case ran: demo: no script case of its own and none hands off to it"

new_tree
write_evals '{"evals": [{"grader": "description", "name": "a", "prompt": "p", "expectations": ["e"]}]}'
run_check
expect "a skill with no script case and no exemption fails the check, named" 1 \
    "FAIL: script cases: demo is uncovered: no script case and no exemption"

new_tree
echo 'Then invoke `/caller <topic>`.' >> "$ROOT/skills/demo/SKILL.md"
mkdir -p "$ROOT/skills/caller"
run_check
expect "an exemption on a skill that makes a hand-off fails the check" 1 \
    "FAIL: script cases: demo is uncovered: its exemption is refused" "skills/demo/SKILL.md:"

new_tree
rm "$ROOT/scripts/lib/script-cases.py"
run_check
expect "a tree with no runner fails the check closed, naming the path" 1 \
    "FAIL: script cases: no runner at scripts/lib/script-cases.py"

# case_repo: a fixture repository (git init, git add -A) with a copy of the
# runner and these skills and cases:
#   demo       1 graded; 2 own-check (handoff caller, ok.sh); a suite,
#              plain_test.sh, that leaves suite.ran
#   caller     7 handoff-demo (handoff demo, ok.sh); 8 graded-mark, graded,
#              whose run is mark.sh
#   bystander  3 handoff-caller (handoff caller, broken.sh)
# scripts/cases/: ok.sh exits 0; broken.sh prints the reason line and exits
# 1; mark.sh leaves mark.ran; hang.sh starts `sleep 300 &`, writes its own
# pid and its child's to case.pid and child.pid, and waits.
CASE_EDIT="$WORK/case-edit.py"
cat > "$CASE_EDIT" <<'EOF'
import json, sys
path, cid, key, value = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
with open(path) as fh:
    data = json.load(fh)
for case in data["evals"]:
    if case.get("id") == cid:
        case[key] = value
with open(path, "w") as fh:
    json.dump(data, fh, indent=1)
EOF
# set_case <skill> <id> <key> <value>: set one field of one case.
set_case() { python3 "$CASE_EDIT" "$ROOT/skills/$1/evals/evals.json" "$2" "$3" "$4"; }
REASON="outcome word landed is not expected"
case_repo() {
    local s
    new_tree
    mkdir -p "$ROOT/scripts/cases" "$ROOT/skills/demo/scripts"
    printf '#!/bin/sh\nexit 0\n' > "$ROOT/scripts/cases/ok.sh"
    printf '#!/bin/sh\necho "%s"\nexit 1\n' "$REASON" > "$ROOT/scripts/cases/broken.sh"
    printf '#!/bin/sh\n: > mark.ran\nexit 0\n' > "$ROOT/scripts/cases/mark.sh"
    printf '#!/bin/sh\nsleep 300 &\necho $! > child.pid\necho $$ > case.pid\nwait\n' \
        > "$ROOT/scripts/cases/hang.sh"
    chmod +x "$ROOT"/scripts/cases/*.sh
    printf ': > "$PWD/suite.ran"\n' > "$ROOT/skills/demo/scripts/plain_test.sh"
    for s in caller bystander; do
        mkdir -p "$ROOT/skills/$s/evals"
        printf -- '---\nname: %s\ndescription: A %s skill.\n---\n\n# %s\n' "$s" "$s" "$s" \
            > "$ROOT/skills/$s/SKILL.md"
    done
    cat > "$ROOT/skills/demo/evals/evals.json" <<'EOF'
{"skill_name": "demo", "evals": [
  {"grader": "description", "id": 1, "name": "first", "prompt": "do the thing", "expectations": ["it does the thing"]},
  {"id": 2, "name": "own-check", "grader": "script", "handoff": "caller", "run": "scripts/cases/ok.sh"}
]}
EOF
    cat > "$ROOT/skills/caller/evals/evals.json" <<'EOF'
{"skill_name": "caller", "evals": [
  {"id": 7, "name": "handoff-demo", "grader": "script", "handoff": "demo", "run": "scripts/cases/ok.sh"},
  {"id": 8, "name": "graded-mark", "prompt": "p", "expectations": ["e"], "run": "scripts/cases/mark.sh"}
]}
EOF
    cat > "$ROOT/skills/bystander/evals/evals.json" <<'EOF'
{"skill_name": "bystander", "evals": [
  {"id": 3, "name": "handoff-caller", "grader": "script", "handoff": "caller", "run": "scripts/cases/broken.sh"}
]}
EOF
    (cd "$ROOT" && git init -q . && git add -A) >/dev/null 2>&1
}

# below <first> <second>: whether a line holding <second> comes after the
# first line holding <first>.
below() {
    awk -v a="$1" -v b="$2" 'index($0, a) && !n { n = NR } n && NR > n && index($0, b) { f = 1 } END { exit !f }' <<EOF
$OUT
EOF
}
# count_of <text>: how many lines of $OUT hold <text>.
count_of() {
    awk -v t="$1" 'index($0, t) { c++ } END { print c + 0 }' <<EOF
$OUT
EOF
}

case_repo
run_check
expect "a skill's own script case and another skill's case that targets it pass" 0 \
    "ok: script cases (2 of 2 passed)" "check-skill: demo passed"
if out_has bystander || out_has handoff-caller || out_has graded-mark; then
    fail "  ... the check named a case that doesn't target demo"
    printf '%s\n' "$OUT" | sed 's/^/    /'
else
    pass "  ... and names neither a case aimed elsewhere nor a graded case"
fi
if [ -e "$ROOT/mark.ran" ]; then
    fail "  ... a graded case's run was executed"
else
    pass "  ... and no graded case's run is executed"
fi

# demo loses its own case: caller's still passes, so only the coverage check
# can fail the gate, at one case at a time and at several.
for jobs in 1 4; do
    case_repo
    write_evals '{"evals": [{"grader": "description", "name": "a", "prompt": "p", "expectations": ["e"]}]}'
    CHECK_SKILL_JOBS=$jobs run_check
    expect "an uncovered skill fails the check beside a passing hand-off case, at CHECK_SKILL_JOBS=$jobs" 1 \
        "script cases at once: up to $jobs " \
        "FAIL: script cases: demo is uncovered: no script case and no exemption"
    if out_has "script case: caller"; then
        fail "  ... but blames the case that passed"
    else
        pass "  ... and blames no case that passed"
    fi
done

case_repo
set_case caller 7 run scripts/cases/broken.sh
run_check
expect "another skill's failing case fails this skill's check" 1 \
    "FAIL: script case: caller 7 handoff-demo" "ok: bash skills/demo/scripts/plain_test.sh" \
    "ok: eval shape" "check-skill: demo failed:"
if below "FAIL: script case: caller 7 handoff-demo" "$REASON" \
    && closing_has "script case: caller 7 handoff-demo" \
    && [ "$(awk '/^check-skill: demo failed:$/ { s = 1; next } s && NF { c++ } END { print c + 0 }' <<EOF
$OUT
EOF
)" = 1 ]; then
    pass "  ... with its reason under it and only it in the closing list"
else
    fail "  ... the reason or the closing list is wrong"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

# The same case with a name and no number.
case_repo
printf '%s\n' '{"evals": [{"name": "handoff-demo", "grader": "script", "handoff": "demo", "run": "scripts/cases/broken.sh"}]}' \
    > "$ROOT/skills/caller/evals/evals.json"
run_check
expect "a failing case with no number fails the check by its name" 1 \
    "FAIL: script case: caller handoff-demo" "script cases: 1 of 2 passed"
case "$OUT" in
    *$'\nFAIL: script case: caller handoff-demo\n    exited 1\n'*"$REASON"*$'\n  script case: caller handoff-demo') named=1 ;;
    *) named=0 ;;
esac
if [ "$named" = 1 ]; then
    pass "  ... with its reason under it and only its name in the closing list"
else
    fail "  ... the name, the reason or the closing list is wrong"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

case_repo
SKILL_ARG=caller run_check
expect "a case that targets the skill fails its check" 1 \
    "FAIL: script case: bystander 3 handoff-caller" "script cases: 2 of 3 passed"
if closing_has "script case: bystander 3 handoff-caller"; then
    pass "  ... and the closing list names it"
else
    fail "  ... the closing list lacks it"
fi

case_repo
set_case bystander 3 handoff demo
run_check
expect "the selection follows a case's handoff, not the skills its run names" 1 \
    "FAIL: script case: bystander 3 handoff-caller"

case_repo
python3 - "$ROOT/skills/demo/evals/evals.json" <<'EOF'
import json, sys
with open(sys.argv[1]) as fh:
    data = json.load(fh)
data["evals"].append({"id": 4, "name": "self-check", "grader": "script", "handoff": "demo",
                      "run": "scripts/cases/broken.sh"})
with open(sys.argv[1], "w") as fh:
    json.dump(data, fh, indent=1)
EOF
run_check
expect "a skill's case on a hand-off to itself fails its check" 1 \
    "FAIL: script case: demo 4 self-check" "script cases: 2 of 3 passed"
if [ "$(count_of "FAIL: script case: demo 4 self-check")" = 1 ]; then
    pass "  ... and runs once"
else
    fail "  ... it ran $(count_of "FAIL: script case: demo 4 self-check") times"
fi

case_repo
set_case caller 7 run scripts/cases/broken.sh
set_case demo 2 run scripts/cases/broken.sh
run_check
expect "every failing case is listed" 1 \
    "FAIL: script case: demo 2 own-check" "FAIL: script case: caller 7 handoff-demo"
if closing_has "script case: demo 2 own-check" && closing_has "script case: caller 7 handoff-demo" \
    && ! out_has "ok: script cases"; then
    pass "  ... in the closing list, with no ok line"
else
    fail "  ... the closing list or the ok line is wrong"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

case_repo
printf '{"evals": [\n' > "$ROOT/skills/bystander/evals/evals.json"
run_check
expect "a runner that can't run fails the check closed" 1 \
    "skills/bystander/evals/evals.json" "script cases: the runner exited 2"

# --changed: the suites narrow, the script cases run in full.
case_repo
set_case caller 7 run scripts/cases/broken.sh
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
    CHECK_SKILL_CHANGED=skills/demo/evals/evals.json "$BASH_BIN" "$CHECK_SH" --changed demo 2>&1)
RC=$?
expect "--changed on an evals-only change runs no suite but every script case" 1 \
    "--changed selects 0 of 1 suites" "FAIL: script case: caller 7 handoff-demo"
if [ -e "$ROOT/suite.ran" ]; then
    fail "  ... a suite ran"
else
    pass "  ... and no suite ran"
fi

case_repo
set_case demo 2 run scripts/cases/mark.sh
set_case caller 7 run scripts/cases/broken.sh
run_list skills/demo/evals/evals.json
expect "--changed --list lists the script cases and runs none" 0 \
    "script case: demo 2 own-check" "script case: caller 7 handoff-demo"
if [ ! -e "$ROOT/mark.ran" ] && [ ! -s "$SHIRABE_LOG" ] && [ ! -e "$ROOT/suite.ran" ]; then
    pass "  ... no case, check or suite ran"
else
    fail "  ... something ran: $(ls "$ROOT"), shirabe log $(wc -c < "$SHIRABE_LOG") bytes"
fi
run_list "skills/demo/evals/evals.json
skills/demo/scripts/plain_test.sh"
if [ "$RC" = 0 ] && below "skills/demo/scripts/plain_test.sh" "script case: demo 2 own-check" \
    && [ "$(printf '%s\n' "$OUT" | grep -c '^script case: ')" = 2 ]; then
    pass "  ... after the selected suites"
else
    fail "  ... the script cases don't follow the suites"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

# The runner's --for selection and its usage errors.
case_repo
RUNNER="$ROOT/scripts/lib/script-cases.py"
OUT=$(python3 "$RUNNER" --for demo --list 2>&1); RC=$?
if [ "$RC" = 0 ] && [ "$OUT" = "demo 2 own-check
caller 7 handoff-demo" ]; then
    pass "script-cases.py --for --list prints each selected case as <skill> <id> <name>"
else
    fail "script-cases.py --for --list: exit $RC, got [$OUT]"
fi
for c in \
    "--for demo --scenario own-check|--scenario" \
    "--for demo --summary-out s.json|--summary-out" \
    "--for nosuchskill|nosuchskill" \
    "--for demo --all|--all" \
    "--for demo caller|skill name" \
    "demo --list|--list"; do
    args=${c%%|*}
    # shellcheck disable=SC2086 # the arguments are words
    OUT=$(python3 "$RUNNER" $args 2>&1); RC=$?
    expect "script-cases.py $args is a usage error" 2 "${c#*|}"
done
if [ -e "$ROOT/s.json" ]; then
    fail "  ... a summary was written"
else
    pass "  ... and no summary is written"
fi

for c in \
    "--for demo --jobs 0|--jobs" \
    "--for demo --jobs 100|--jobs" \
    "--for demo --times-fd x|--times-fd" \
    "demo --jobs 2|--for or --all only" \
    "--all --times-fd 3|--for only" \
    "--all --stop-file x|--for only"; do
    args=${c%%|*}
    # shellcheck disable=SC2086 # the arguments are words
    OUT=$(python3 "$RUNNER" $args 2>&1); RC=$?
    expect "script-cases.py $args is a usage error" 2 "${c#*|}"
done

# The cases run at once, up to the check's number for them. meet.sh passes only when
# two copies of it are running: each leaves a mark and waits for the other's.
case_repo
cat > "$ROOT/scripts/cases/meet.sh" <<'EOF'
#!/bin/sh
: > "met.$1"
n=0
while [ ! -f "met.$2" ]; do
    n=$((n + 1))
    [ "$n" -lt 50 ] || { echo "$1 ran alone"; exit 1; }
    sleep 0.1
done
EOF
chmod +x "$ROOT/scripts/cases/meet.sh"
(cd "$ROOT" && git add -A) >/dev/null 2>&1
set_case demo 2 run "scripts/cases/meet.sh a b"
set_case caller 7 run "scripts/cases/meet.sh b a"
CHECK_SKILL_JOBS=2 run_check
expect "two script cases run at once under CHECK_SKILL_JOBS=2" 0 "ok: script cases (2 of 2 passed)"
if [ "$(printf '%s\n' "$OUT" | grep -cE '^script case ended: (demo 2 own-check|caller 7 handoff-demo): pass, [0-9]+\.[0-9] s$')" = 2 ]; then
    pass "each script case's verdict and seconds print as it ends"
else
    fail "each script case's verdict and seconds print as it ends"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
rm -f "$ROOT"/met.*
CHECK_SKILL_JOBS=1 run_check
expect "one script case runs at a time under CHECK_SKILL_JOBS=1" 1 \
    "FAIL: script case: demo 2 own-check" "a ran alone"
# With it unset the cases take their own number, not the suites' floor of 4.
printf 'MemAvailable: 15728640 kB\n' > "$WORK/meminfo"
rm -f "$ROOT"/met.*
FAKE_CPUS=3 CHECK_SKILL_MEMINFO="$WORK/meminfo" run_check "$HOSTBIN:$STUBS:$PATH"
expect "a host with 3 processors runs one script case at a time" 1 \
    "FAIL: script case: demo 2 own-check" "a ran alone"
rm -f "$ROOT"/met.*
FAKE_CPUS=4 CHECK_SKILL_MEMINFO="$WORK/meminfo" run_check "$HOSTBIN:$STUBS:$PATH"
expect "a host with 4 processors runs two script cases at once" 0 "ok: script cases (2 of 2 passed)"

# However the cases finish, their results print in the listed order: the first
# one ends well after the second.
rm -f "$ROOT"/met.*
cat > "$ROOT/scripts/cases/meet.sh" <<'EOF'
#!/bin/sh
[ "$1" = a ] || { : > met.last; exit 0; }
n=0
while [ ! -f met.last ]; do
    n=$((n + 1))
    [ "$n" -lt 100 ] || { echo "the second case never ended"; exit 1; }
    sleep 0.1
done
sleep 0.5
EOF
OUT=$(python3 "$ROOT/scripts/lib/script-cases.py" --for demo --jobs 2 2>&1); RC=$?
if [ "$RC" = 0 ] && [ "$OUT" = "== demo
PASS 2 own-check
== caller
PASS 7 handoff-demo
script cases: 2 of 2 passed" ]; then
    pass "script-cases.py --for --jobs 2 prints what one at a time prints"
else
    fail "script-cases.py --for --jobs 2: exit $RC, got [$OUT]"
fi

# <skill> and --all keep their output and summary.
case_repo
RUNNER="$ROOT/scripts/lib/script-cases.py"
OUT=$(python3 "$RUNNER" demo --summary-out "$WORK/one.json" 2>&1); RC=$?
expect "script-cases.py <skill> lists description cases and runs the rest" 0 \
    "DESCRIBED 1 first" "PASS 2 own-check" "script cases: 1 of 1 passed" \
    "described: 1 description case listed; graded cases don't run"
if python3 - "$WORK/one.json" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
d = s["skills"]["demo"]
assert s["schema"] == "script-cases-summary/v1"
assert list(s["skills"]) == ["demo"]
assert d["cases_run"] == 1 and d["cases_passed"] == 1 and d["pass_rate"] == 1.0
assert d["refused"] == []
assert d["uncovered"] is False
assert d["cases"] == [{"id": 2, "name": "own-check", "verdict": "pass"}]
EOF
then
    pass "  ... and writes its summary as before"
else
    fail "  ... its summary changed"
fi
OUT=$(python3 "$RUNNER" --all 2>&1); RC=$?
expect "script-cases.py --all runs every skill's cases under their headers" 1 \
    "== bystander" "FAIL 3 handoff-caller: exited 1" "== caller" "REFUSED 8 graded-mark" \
    "== demo" "script cases: 2 of 3 passed"

# A stopped check leaves no case running: hang.sh records its pid and its
# child's, and the check (then the runner alone) is sent TERM while it waits.
# wait_for_case: up to 60 seconds for both pid files.
wait_for_case() {
    local n=0
    while { [ ! -s "$ROOT/case.pid" ] || [ ! -s "$ROOT/child.pid" ]; } && [ "$n" -lt 600 ]; do
        sleep 0.1; n=$((n + 1))
    done
}
# case_alive: the recorded pids still alive, or nothing.
case_alive() {
    local f alive=""
    for f in "$ROOT/case.pid" "$ROOT/child.pid"; do
        [ -s "$f" ] && process_running "$(cat "$f")" && alive="$alive $(cat "$f")"
    done
    printf '%s' "$alive"
}
case_repo
set_case demo 2 run scripts/cases/hang.sh
cd "$WORK" || exit 1
CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" demo >/dev/null 2>&1 &
CHECKER=$!
cd - >/dev/null || exit 1
wait_for_case
kill -TERM "$CHECKER"
wait "$CHECKER"
RC=$?
sleep 0.5
alive=$(case_alive)
if [ "$RC" = 143 ] && [ -s "$ROOT/child.pid" ] && [ -z "$alive" ]; then
    pass "TERM to the check while a case runs exits 143 and leaves neither the case nor its child"
else
    fail "TERM to the check while a case runs: exit $RC, still alive:${alive:- none}"
    for p in $alive; do kill -KILL "$p" 2>/dev/null; done
fi

rm -f "$ROOT/case.pid" "$ROOT/child.pid"
python3 "$ROOT/scripts/lib/script-cases.py" --for demo >/dev/null 2>&1 &
CHECKER=$!
wait_for_case
kill -TERM "$CHECKER"
wait "$CHECKER"
RC=$?
sleep 0.5
alive=$(case_alive)
if [ "$RC" = 143 ] && [ -s "$ROOT/child.pid" ] && [ -z "$alive" ]; then
    pass "TERM to the runner alone kills the running case's group before it exits"
else
    fail "TERM to the runner alone: exit $RC, still alive:${alive:- none}"
    for p in $alive; do kill -KILL "$p" 2>/dev/null; done
fi

# With several cases running, a TERM kills each one's group and starts none of
# those still waiting. many.sh leaves its pid in pid.<name> and its child's in
# pid.<name>.child. The runner reaps many.sh itself but not the child, so only
# the child can be found dead and not yet reaped.
case_repo
printf '#!/bin/sh\nsleep 300 &\necho $! > "pid.$1.child"\necho $$ > "pid.$1"\nwait\n' > "$ROOT/scripts/cases/many.sh"
chmod +x "$ROOT/scripts/cases/many.sh"
cat > "$ROOT/skills/demo/evals/evals.json" <<'EOF'
{"skill_name": "demo", "evals": [
  {"id": 1, "name": "one", "grader": "script", "run": "scripts/cases/many.sh one"},
  {"id": 2, "name": "two", "grader": "script", "run": "scripts/cases/many.sh two"},
  {"id": 3, "name": "three", "grader": "script", "run": "scripts/cases/many.sh three"}
]}
EOF
(cd "$ROOT" && git add -A) >/dev/null 2>&1
mkdir "$WORK/many-tmp"
TMPDIR="$WORK/many-tmp" python3 "$ROOT/scripts/lib/script-cases.py" --for demo --jobs 2 >/dev/null 2>&1 &
CHECKER=$!
n=0
while { [ ! -s "$ROOT/pid.one" ] || [ ! -s "$ROOT/pid.two" ]; } && [ "$n" -lt 600 ]; do
    sleep 0.1; n=$((n + 1))
done
kill -TERM "$CHECKER"
wait "$CHECKER"
RC=$?
sleep 0.5
alive=""
for p in "$ROOT"/pid.*; do
    [ -s "$p" ] && process_running "$(cat "$p")" && alive="$alive ${p##*/}=$(cat "$p")"
done
if [ "$RC" = 143 ] && [ -s "$ROOT/pid.two" ] && [ -s "$ROOT/pid.two.child" ] \
    && [ ! -e "$ROOT/pid.three.child" ] && [ ! -e "$ROOT/pid.three" ] && [ -z "$alive" ] \
    && [ -z "$(ls "$WORK/many-tmp")" ]; then
    pass "TERM with two cases running kills both, starts no third and leaves no scratch directory"
else
    fail "TERM with two cases running: exit $RC, alive:${alive:- none}, left [$(ls "$WORK/many-tmp")], $(ls "$ROOT" | grep pid | tr '\n' ' ')"
    for p in $alive; do kill -KILL "${p#*=}" 2>/dev/null; done
fi

# -- The coordinate skill's own selection ----------------------------------------
# Against the real skills/coordinate: a change to anything shared selects every
# suite, and a one-script change selects only that script's suites and the
# suites that walk the tree to it.
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
COORD_ALL=$(cd "$REPO_ROOT" && ls skills/coordinate/scripts/*_test.sh | sort | tr '\n' ' ' | sed 's/ $//')
# run_coord_list <path>: --changed --list on the real coordinate skill.
run_coord_list() {
    OUT=$(cd "$REPO_ROOT" && PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$1" \
        "$BASH_BIN" "$CHECK_SH" --changed --list coordinate 2>&1)
    RC=$?
    LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
}
for path in \
    skills/coordinate/scripts/testdata/test-lib.sh \
    skills/coordinate/scripts/testdata/coordinate-engine-lib.sh \
    skills/coordinate/check-skill.tsv \
    scripts/check-skill.sh \
    scripts/lib/koto-legacy-env.sh; do
    run_coord_list "$path"
    expect_listed "coordinate: a change to shared $path selects all $(printf '%s\n' "$COORD_ALL" | wc -w | tr -d ' ') suites" \
        "$COORD_ALL" "runs every suite"
done

# run-tests.sh is on an `all` row: CI and an author run every suite through
# it, so a change to it selects every suite.
run_coord_list skills/coordinate/scripts/run-tests.sh
expect_listed "coordinate: a change to run-tests.sh selects all $(printf '%s\n' "$COORD_ALL" | wc -w | tr -d ' ') suites" \
    "$COORD_ALL" "run-tests.sh runs every suite (an all row of check-skill.tsv)"

# A shared script, the template, SKILL.md and a reference doc select what they
# reach (shirabe#1934), with callers followed to the end of every chain: fewer
# than all, every suite that names one of the changed files among them, and
# every engine suite when the template runs the file or is the file.
COORD_ENGINES=$(cd "$REPO_ROOT" && ls skills/coordinate/scripts/*_engine_test.sh)
# coord_narrowed <name> <engines: 1 or 0> <changed paths, one per line>
coord_narrowed() {
    local miss="" s n
    run_coord_list "$3"
    n=$(printf '%s\n' "$LISTED" | wc -w | tr -d ' ')
    for s in $(cd "$REPO_ROOT" && printf '%s\n' "$3" | while read -r f; do
        grep -lF -- "${f##*/}" skills/coordinate/scripts/*_test.sh; done | sort -u); do
        case " $LISTED " in *" $s "*) ;; *) miss="$miss ${s##*/}" ;; esac
    done
    if [ "$2" = 1 ]; then
        for s in $COORD_ENGINES; do
            case " $LISTED " in *" $s "*) ;; *) miss="$miss ${s##*/}" ;; esac
        done
    fi
    if [ "$RC" = 0 ] && [ "$LISTED" != "$COORD_ALL" ] && [ "$n" -gt 0 ] && [ -z "$miss" ] \
        && out_has "check-skill: --changed selects $n of "; then
        pass "coordinate: $1 selects $n suites it reaches, not every suite"
    else
        fail "coordinate: $1: exit $RC, $n selected, missing:${miss:- none}"
        printf '%s\n' "$OUT" | grep '^check-skill:' | sed 's/^/    /'
    fi
}
CS=skills/coordinate
coord_narrowed "coord-verdict.sh (a shared row the template runs)" 1 $CS/scripts/coord-verdict.sh
coord_narrowed "coord-log.sh (a shared row the template runs)" 1 $CS/scripts/coord-log.sh
coord_narrowed "coordinate-open.sh (a shared row the template runs)" 1 $CS/scripts/coordinate-open.sh
coord_narrowed "state-schema.jq (a shared row)" 0 $CS/scripts/state-schema.jq
coord_narrowed "state-common.sh (sourced by several)" 0 $CS/scripts/state-common.sh
coord_narrowed "dispatch-common.sh (sourced by several)" 0 $CS/scripts/dispatch-common.sh
coord_narrowed "coordinate.md (the template)" 1 $CS/koto-templates/coordinate.md
coord_narrowed "SKILL.md" 0 $CS/SKILL.md
coord_narrowed "references/teardown-agent.md" 0 $CS/references/teardown-agent.md
# The diff #1934 names: two scripts, the template, a reference doc and two
# suites. It selects what it reaches, which is still most suites.
coord_narrowed "#1934's diff (state-holding.sh, teardown-pass.sh, coordinate.md, teardown-agent.md, two suites)" 1 \
    "$CS/scripts/state-holding.sh
$CS/scripts/teardown-pass.sh
$CS/koto-templates/coordinate.md
$CS/references/teardown-agent.md
$CS/scripts/state-holding_test.sh
$CS/scripts/teardown-pass_test.sh"
# A plain script selects its own suite and the three suites that walk the tree
# to it (the walk rows), nothing more.
CW="$CS/scripts/coordinate-template-structure_engine_test.sh"
for s in quiet-check; do
    run_coord_list $CS/scripts/$s.sh
    expect_listed "coordinate: a change to $s.sh selects only ${s}_test.sh and the suites that walk to it" \
        "$CW $CS/scripts/${s}_test.sh $CS/scripts/skill-hygiene_test.sh $CS/scripts/state-structure_test.sh" \
        "selects 4 of"
done
# need-check.sh is also driven by report-item_test.sh, which checks the items
# need-check adds, and by parent-word_test.sh, which adds direction and
# gate-refusal items through report-item.sh, so a change to it selects those
# suites as well.
run_coord_list $CS/scripts/need-check.sh
expect_listed "coordinate: a change to need-check.sh selects need-check_test.sh, report-item_test.sh, parent-word_test.sh and the suites that walk to it" \
    "$CW $CS/scripts/need-check_test.sh $CS/scripts/parent-word_test.sh $CS/scripts/report-item_test.sh $CS/scripts/skill-hygiene_test.sh $CS/scripts/state-structure_test.sh" \
    "selects 6 of"

# The suites that walk the tree reach a file without naming it: skill-hygiene
# greps every file git tracks under the skill but the suites, state-structure
# every file under scripts/ and koto-templates/, and template-structure every
# .sh and .jq file but the suites. Each is selected for every changed file its
# walk covers, whatever kind of path that is.
# coord_walks <name> <walking suites, space-separated> <changed paths>
coord_walks() {
    local miss="" w
    run_coord_list "$3"
    for w in $2; do
        case " $LISTED " in *" $CS/scripts/$w "*) ;; *) miss="$miss $w" ;; esac
    done
    if [ "$RC" = 0 ] && [ -z "$miss" ]; then
        pass "coordinate: $1 selects the suites that walk to it ($2)"
    else
        fail "coordinate: $1: exit $RC, missing:${miss:- none}"
        printf '%s\n' "$OUT" | grep '^check-skill:' | sed 's/^/    /'
    fi
}
WALK3="skill-hygiene_test.sh state-structure_test.sh coordinate-template-structure_engine_test.sh"
coord_walks "coord-log.sh (a shared script)" "$WALK3" $CS/scripts/coord-log.sh
coord_walks "state-schema.jq (a shared jq module)" "$WALK3" $CS/scripts/state-schema.jq
coord_walks "quiet-check.sh (a plain script)" "$WALK3" $CS/scripts/quiet-check.sh
coord_walks "state-holding.sh (a plain script)" "$WALK3" $CS/scripts/state-holding.sh
coord_walks "coordinate.md (the template)" "skill-hygiene_test.sh state-structure_test.sh" \
    $CS/koto-templates/coordinate.md
coord_walks "references/teardown-agent.md" "skill-hygiene_test.sh" $CS/references/teardown-agent.md
coord_walks "SKILL.md" "skill-hygiene_test.sh" $CS/SKILL.md
coord_walks "a suite (teardown-pass_test.sh)" "state-structure_test.sh" $CS/scripts/teardown-pass_test.sh

# The walk rows alone, not the walkers' text. The three walking suites name
# `references`, `SKILL.md` and many scripts, and template-structure is an
# engine suite, which a document or the template selects anyway, so a walk row
# that misses a path they read passes the cases above unnoticed. On a copy of
# the real skill, the walking suites name nothing and template-structure runs
# under a unit suite's name, its rows renamed with it: there only a walk row
# can select them, and each must still be selected for every changed file its
# walk reads.
# copy_files <dir> [pathspec...]: the work tree's files, tracked and not, into
# <dir>. The archive goes to a file and is read back from it: piped straight
# into a second tar, the first can take a broken pipe when the reader stops at
# the end-of-archive marker, and pipefail then fails a copy that is whole.
# COPY_STEP names the step that failed; each caller sets it before preparing
# its directory.
COPY_STEP=""
copy_files() {
    local dir="$1" archive="$WORK/copy-files.tar"
    shift
    COPY_STEP="archiving the files"
    (cd "$REPO_ROOT" && git ls-files -co --exclude-standard -z -- "$@" | tar -cf - --null -T -) \
        > "$archive" || return 1
    COPY_STEP="extracting the archive"
    tar -xf "$archive" -C "$dir" || return 1
    COPY_STEP=""
    rm -f "$archive"
}
WALK_COPY="$WORK/walk-copy"
rm -rf "$WALK_COPY"
COPY_STEP="preparing the directory"
if mkdir -p "$WALK_COPY/scripts/lib" \
    && cp "$SCRIPT_DIR/lib/script-cases.py" "$WALK_COPY/scripts/lib/" \
    && copy_files "$WALK_COPY" "$CS"; then
    for w in $WALK3; do
        printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "$WALK_COPY/$CS/scripts/$w"
    done
    TS=template-walk_test.sh
    mv "$WALK_COPY/$CS/scripts/coordinate-template-structure_engine_test.sh" "$WALK_COPY/$CS/scripts/$TS"
    sed "s/coordinate-template-structure_engine_test\.sh/$TS/" "$WALK_COPY/$CS/check-skill.tsv" > "$WALK_COPY/tsv" \
        && mv "$WALK_COPY/tsv" "$WALK_COPY/$CS/check-skill.tsv"
    WALKED="skill-hygiene_test.sh state-structure_test.sh $TS"
    # copy_walks <name> <walking suites, space-separated> <changed path>
    copy_walks() {
        local miss="" w
        OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$WALK_COPY" PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$3" \
            "$BASH_BIN" "$CHECK_SH" --changed --list coordinate 2>&1)
        RC=$?
        LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort | tr '\n' ' ' | sed 's/ $//')
        for w in $2; do
            case " $LISTED " in *" $CS/scripts/$w "*) ;; *) miss="$miss $w" ;; esac
        done
        if [ "$RC" = 0 ] && [ -z "$miss" ] && out_has "check-skill: --changed selects "; then
            pass "coordinate, walkers naming nothing: $1 selects the suites whose walk rows cover it ($2)"
        else
            fail "coordinate, walkers naming nothing: $1: exit $RC, missing:${miss:- none}"
            printf '%s\n' "$OUT" | grep '^check-skill:' | sed 's/^/    /'
        fi
    }
    copy_walks "SKILL.md" "skill-hygiene_test.sh $TS" $CS/SKILL.md
    copy_walks "references/state-keys.md" "skill-hygiene_test.sh $TS" $CS/references/state-keys.md
    copy_walks "references/teardown-agent.md" "skill-hygiene_test.sh $TS" $CS/references/teardown-agent.md
    copy_walks "koto-templates/coordinate.md" "$WALKED" $CS/koto-templates/coordinate.md
    copy_walks "coord-log.sh (a shared script)" "$WALKED" $CS/scripts/coord-log.sh
    copy_walks "state-schema.jq (a shared jq module)" "$WALKED" $CS/scripts/state-schema.jq
    copy_walks "quiet-check.sh (a plain script)" "$WALKED" $CS/scripts/quiet-check.sh
    copy_walks "a suite (teardown-pass_test.sh)" "state-structure_test.sh" $CS/scripts/teardown-pass_test.sh
else
    fail "coordinate, walkers naming nothing: could not copy the skill${COPY_STEP:+: $COPY_STEP failed}"
fi
rm -rf "$WALK_COPY"

# Every coordinate suite has a cost row and every cost row names a suite, so
# a new suite can't quietly launch last. scripts/check-cost-rows.sh holds the
# one copy of the comparison; pull request CI runs it in the static-checks
# job, and this case keeps it on the macOS floor.
if OUT=$("$BASH_BIN" "$SCRIPT_DIR/check-cost-rows.sh" coordinate 2>&1); then
    pass "coordinate: check-skill.tsv has one cost row per suite"
else
    fail "coordinate: cost rows and suites differ: $(printf '%s\n' "$OUT" | sed -n 's/^coordinate: //p' | tr '\n' ';')"
fi

# -- The real tree's script cases -------------------------------------------------
# What check 6 runs for each skill, read from --changed --list on an evals-only
# change, the way the coordinate cases read the real tree: a skill's own cases,
# then every other skill's whose handoff names it. Each row names a case by its
# skill and name; by_name takes the number of a case that has one out of the
# check's lines, so no row depends on it.
by_name() { sed 's/\(script case[a-z ]*: [^ ]*\) [0-9][0-9]* \([^ ]\)/\1 \2/'; }
DELIVER_PARTS="coordinate handoff-deliver-contract;coordinate handoff-deliver-worker-1;coordinate handoff-deliver-worker-2;coordinate handoff-deliver-worker-3;coordinate handoff-deliver-worker-4;coordinate handoff-deliver-worker-5;coordinate handoff-deliver-worker-6;coordinate handoff-deliver-worker-7;coordinate handoff-deliver-worker-8;coordinate handoff-deliver-wait-target;coordinate handoff-deliver-dispatch-path"
SCOPE_PARTS="coordinate handoff-scope-contract;coordinate handoff-scope-worker-1;coordinate handoff-scope-worker-2;coordinate handoff-scope-wait-target;coordinate handoff-scope-dispatch-path"
WORK_ON_PARTS="coordinate handoff-work-on-contract;coordinate handoff-work-on-worker;coordinate handoff-work-on-wait-target;coordinate handoff-work-on-dispatch-path"
TAKE_PARTS="coordinate take-release;coordinate take-release-held;coordinate take-release-held-own"
for c in \
    "execute|execute handoff-work-on-contract;execute decide-first-routes;execute decide-first-park-walk;execute claim-check;execute held-adopt;execute held-plan-flow;execute run-end-closing-step-and-brief;execute run-end-coordinated;coordinate handoff-execute-contract;coordinate roadmap-held-pull-request;coordinate roadmap-held-fleet;coordinate roadmap-held-walk;deliver handoff-execute-contract;work-on run-end-shared-checks" \
    "work-on|work-on decide-first-gate;work-on decide-first-routes;work-on record-choice;work-on review-level-local-rules;work-on claim-decline;work-on take-release;work-on held-pr-push;work-on run-end-closing-step-and-brief;work-on run-end-shared-checks;$WORK_ON_PARTS;coordinate blocked-rows-backed-by-needs;$TAKE_PARTS;execute handoff-work-on-contract;execute decide-first-routes;execute decide-first-park-walk;execute claim-check;execute held-adopt;execute held-plan-flow;execute run-end-closing-step-and-brief;execute run-end-coordinated;scope decide-first-routes;scope held-take;scope held-publish" \
    "scope|scope decide-first-routes;scope held-take;scope held-publish;scope scope-hands-to-brief;scope scope-hands-to-prd;scope scope-hands-to-design;scope scope-hands-to-plan;brief rejection-subject-read-by-scope;$SCOPE_PARTS;deliver handoff-scope-contract;design design-rejection-reaches-scope;explore explore-hands-to-scope;prd rejection-subject-read-by-scope" \
    "deliver|deliver handoff-execute-contract;deliver handoff-scope-contract;$DELIVER_PARTS;coordinate unpaired-unit-refused-at-dispatch" \
    "coordinate|$DELIVER_PARTS;coordinate handoff-execute-contract;$SCOPE_PARTS;$WORK_ON_PARTS;coordinate handoff-coordinate-contract;coordinate unpaired-unit-refused-at-dispatch;coordinate blocked-rows-backed-by-needs;$TAKE_PARTS;coordinate roadmap-held-pull-request;coordinate roadmap-held-fleet;coordinate roadmap-held-walk" \
    "pending|pending listing-five-sessions;pending no-prompt-path;pending bare-session-anchor;pending run-and-anchor-children;pending provisional-review;pending thin-skill;pending question-lifecycle-tree;pending question-lifecycle-machines;pending attending-turns;pending kept-answer-relay;pending need-options-and-answer;pending needs-in-one-prompt-recorded-one-by-one;pending need-met-recheck;pending first-prompt-from-a-large-store" \
    "plan|plan handoff-review-plan-inputs;review-plan handoff-plan-verdict;scope scope-hands-to-plan"; do
    skill=${c%%|*}
    want=${c#*|}
    # The real-tree copy below holds its runs to these two rows.
    case "$skill" in execute) EXECUTE_CASES=$want ;; deliver) DELIVER_CASES=$want ;; esac
    OUT=$(cd "$REPO_ROOT" && PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="skills/$skill/evals/evals.json" \
        "$BASH_BIN" "$CHECK_SH" --changed --list "$skill" 2>&1)
    RC=$?
    got=$(printf '%s\n' "$OUT" | by_name | sed -n 's/^script case: //p' | tr '\n' ';' | sed 's/;$//')
    if [ "$RC" = 0 ] && [ "$got" = "$want" ]; then
        pass "real tree: $skill's check runs [${want:-no script case}]"
    else
        fail "real tree: $skill's check: exit $RC, got [$got], want [$want]"
    fi
done

# -- A real-tree copy with execute.md's `merged` outcome renamed -------------------
# The rename the step names: on a copy of the real tree that is its own
# repository, the outcome word on the edges into execute.md's `merged` state
# becomes `landed`, and the copy's own check-skill.sh, for execute and for
# deliver, fails deliver's handoff-execute-contract with `landed` in the reason. The unchanged
# copy passes first, so the failure is the rename's. Nothing heavy runs: the
# two skills' suites (execute's held/ ones too) and every route suite
# check-handoff.sh would run are stand-ins that pass (check-handoff_test.sh's
# stub_suite), and SHIRABE_BIN is the stub so the copy builds no shirabe.
#
# Of the script cases only deliver's handoff-execute-contract runs for real. The copy's
# evals.json files stay as they are, so the check finds, starts and counts
# every case as it does in the real tree, but the scripts the other cases run
# are stand-ins that pass at once. Every script a case may run is one
# (script-cases.py allows scripts/check-handoff.sh and scripts/cases/ only), so
# a case added later is too, and adds no time of its own here; the skill gate
# runs it for real. That case needs the real koto (with --koto-leg) under the
# guard's scratch HOME, so koto here is the one on PATH, not the stub.
REAL_CASE="deliver handoff-execute-contract"
REAL_ARGS="deliver execute"
MERGED_CASE="script case: $REAL_CASE"
STANDINS="$WORK/stand-in-cases"
# stand_in_cases: put the stand-ins in $COPY. Each run of one adds its
# arguments to $STANDINS as a line; the path is written into the script, since
# a case gets a closed environment. check-handoff.sh gets one line, after its
# `#!` line, that lets REAL_ARGS through to the real script below it. When that
# line doesn't go in exactly once, it fails with the reason in STAND_IN: every
# hand-off case would run for real again, or none would.
STAND_IN=""
stand_in_cases() {
    local s log line handoff="$COPY/scripts/check-handoff.sh"
    log="printf 'ran %s\\n' \"\$*\" >> '$STANDINS'"
    while IFS= read -r s; do
        printf '%s\n' '#!/usr/bin/env bash' "$log" > "$s"
    done < <(find "$COPY/scripts/cases" -type f)
    line="[ \"\$*\" = \"$REAL_ARGS\" ] || { $log; exit 0; }"
    # Written back into the file, not moved over it, so it stays executable.
    LINE=$line awk '{ print } /^#!/ { print ENVIRON["LINE"] }' "$handoff" > "$handoff.new" \
        && cat "$handoff.new" > "$handoff" && rm -f "$handoff.new"
    s=$(grep -cxF -- "$line" "$handoff")
    [ "$s" = 1 ] && [ "$(sed -n 2p "$handoff")" = "$line" ] && return 0
    STAND_IN="the stand-in line went into the copy's scripts/check-handoff.sh ${s:-0} times, not once after a first \`#!\` line"
    return 1
}
# ended <verdict>: the script cases in $OUT that ended with it, sorted.
ended() {
    sed -n "s/^script case ended: \(.*\): $1, [0-9.]* s\$/\1/p" <<EOF | sort
$OUT
EOF
}
# cases_ran <cases> [<failed case>]: the check ran exactly <cases>, a row of the
# real tree's list above, and only <failed case> failed; and every one but
# REAL_CASE was a stand-in, so it's the only one that took a real case's time. WHY
# says which of these doesn't hold.
WHY=""
cases_ran() {
    local want got others stood
    want=$(printf '%s\n' "$1" | tr ';' '\n' | sort)
    got=$(ended '[a-z]*')
    others=$(printf '%s\n' "$want" | grep -cvxF -- "$REAL_CASE")
    stood=$(grep -c . "$STANDINS")
    WHY=""
    if [ "$got" != "$want" ]; then
        WHY="the cases that ran aren't the listed ones: [$(printf '%s' "$got" | tr '\n' ';')]"
    elif [ "$(ended fail)" != "${2-}" ]; then
        WHY="the cases that failed: [$(ended fail | tr '\n' ';')], want [${2-}]"
    elif [ "$stood" != "$others" ] || grep -qxF -- "ran $REAL_ARGS" "$STANDINS"; then
        WHY="$stood stand-in cases ran, want $others, none of them [$REAL_ARGS]"
    fi
    [ -z "$WHY" ]
}
# reason_of <failure>: the indented lines under `FAIL: <failure>` in $OUT.
reason_of() {
    awk -v f="FAIL: $1" '$0 == f { r = 1; next } r && /^    / { print; next } { r = 0 }' <<EOF
$OUT
EOF
}
# run_copy <skill>: the copy's own check-skill.sh on <skill>, its cases by_name.
run_copy() {
    : > "$STANDINS"
    WHY=""
    OUT=$(cd "$WORK" && PATH="$NOKOTO:$PATH" SHIRABE_BIN="$STUBS/shirabe" \
        "$BASH_BIN" "$COPY/scripts/check-skill.sh" "$1" 2>&1)
    RC=$?
    OUT=$(printf '%s\n' "$OUT" | by_name)
}
COPY="$WORK/real-copy"
COPY_STEP="preparing the directory"
EXEC_TPL="skills/execute/koto-templates/execute.md"
if ! PATH="$NOKOTO:$PATH" command -v koto >/dev/null; then
    fail "real-tree copy: merged renamed to landed: no koto on PATH, which deliver's handoff-execute-contract needs"
elif ! { mkdir -p "$COPY" && copy_files "$COPY"; }; then
    fail "real-tree copy: merged renamed to landed: could not copy the tree${COPY_STEP:+: $COPY_STEP failed}"
elif ! stand_in_cases; then
    fail "real-tree copy: merged renamed to landed: $STAND_IN"
else
    for s in $(awk -F '\t' '$0 !~ /^#/ && NF >= 3 { print $3 }' "$COPY/scripts/check-handoff.routes.tsv") \
        "$COPY"/skills/execute/scripts/*_test.sh "$COPY"/skills/execute/scripts/held/*_test.sh \
        "$COPY"/skills/deliver/scripts/*_test.sh; do
        case "$s" in /*) ;; *) s="$COPY/$s" ;; esac
        printf '%s\n' '#!/usr/bin/env bash' "echo 'ok   stand-in suite'" \
            "echo 'Results: 1 passed, 0 failed'" > "$s"
    done
    (cd "$COPY" && git init -q && git add -A)
    : > "$SHIRABE_LOG"
    : > "$CLAUDE_LOG"
    run_copy execute
    n=$(printf '%s\n' "$EXECUTE_CASES" | tr ';' '\n' | grep -c .)
    if [ "$RC" = 0 ] && cases_ran "$EXECUTE_CASES" && out_has "ok: script cases ($n of $n passed)"; then
        pass "real-tree copy, unchanged: execute's check passes deliver's handoff-execute-contract among its $n script cases"
    else
        fail "real-tree copy, unchanged: execute's check: exit $RC${WHY:+, $WHY}"
        printf '%s\n' "$OUT" | sed 's/^/    /'
    fi
    sed 's/^\(          \)outcome: merged$/\1outcome: landed/' "$COPY/$EXEC_TPL" > "$COPY/$EXEC_TPL.new" \
        && mv "$COPY/$EXEC_TPL.new" "$COPY/$EXEC_TPL" && (cd "$COPY" && git add -A)
    if [ "$(grep -c '^          outcome: landed$' "$COPY/$EXEC_TPL")" = 1 ] \
        && ! grep -q '^ *outcome: merged$' "$COPY/$EXEC_TPL"; then
        for skill in execute deliver; do
            run_copy "$skill"
            case "$skill" in execute) want=$EXECUTE_CASES ;; *) want=$DELIVER_CASES ;; esac
            reason=$(reason_of "$MERGED_CASE")
            case "$reason" in *landed*) named=1 ;; *) named=0 ;; esac
            if [ "$RC" = 1 ] && closing_has "$MERGED_CASE" && [ "$named" = 1 ] \
                && cases_ran "$want" "$REAL_CASE" && claude_untouched; then
                pass "real-tree copy: merged renamed to landed fails deliver's handoff-execute-contract for $skill's script-case check"
            else
                fail "real-tree copy: merged renamed to landed: $skill's check: exit $RC, reason [$reason]${WHY:+, $WHY}"
                printf '%s\n' "$OUT" | sed 's/^/    /'
            fi
        done
    else
        fail "real-tree copy: the rename didn't change exactly the one edge into merged"
    fi
fi
rm -rf "$COPY"

# -- The suite summary (SHIRABE_SUITE_SUMMARY) ----------------------------------
# The verification gate's supervisor hands check-skill.sh a file to keep its
# suite summary in. summary_tree <sleep>: skill demo with five suites, four of
# which the change below selects with --changed, each by its own path. They
# run one at a time, costliest first: pass_test.sh (which also tries to write
# the summary itself), fail_test.sh, slow_test.sh (marks that it started,
# records its pids, then sleeps <sleep> seconds), later_test.sh.
# unpicked_test.sh is never selected. none.sh doesn't exist: its shared row is
# only there so the fixture's skill opts in to a narrower selection.
SUM_CHANGED="skills/demo/scripts/pass_test.sh
skills/demo/scripts/fail_test.sh
skills/demo/scripts/slow_test.sh
skills/demo/scripts/later_test.sh"
SUMF="$WORK/summary.json"
summary_tree() {
    new_tree
    local d="$ROOT/skills/demo/scripts"
    mkdir -p "$d"
    rm -rf "$MARKS"; mkdir -p "$MARKS"
    rm -f "$SUMF"
    printf 'shared\tnone.sh\ncost\tpass_test.sh\t40\ncost\tfail_test.sh\t30\ncost\tslow_test.sh\t20\ncost\tlater_test.sh\t10\n' \
        > "$ROOT/skills/demo/check-skill.tsv"
    printf 'if [ -n "${SHIRABE_SUITE_SUMMARY+x}" ]; then\n  echo seen > "$MARKS/summary.seen"\n  echo forged > "$SHIRABE_SUITE_SUMMARY"\nfi\nexit 0\n' \
        > "$d/pass_test.sh"
    printf 'exit 1\n' > "$d/fail_test.sh"
    printf 'echo $$ > "$MARKS/pid.slow"\nsleep %s &\necho $! > "$MARKS/pid.slow.child"\n: > "$MARKS/slow.started"\nwait\n' "$1" \
        > "$d/slow_test.sh"
    printf 'exit 0\n' > "$d/later_test.sh"
    printf 'exit 0\n' > "$d/unpicked_test.sh"
}
# start_summarized: the check on demo with --changed and a summary file, in the
# background; CHECKER is its pid. SUM_START, when set, is a command that execs
# the check, so the pid stays the same.
start_summarized() {
    cd "$WORK" || exit 1
    CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$SUM_CHANGED" CHECK_SKILL_JOBS="${SUM_JOBS:-1}" \
        SHIRABE_SUITE_SUMMARY="$SUMF" "${SUM_START:-env}" "$BASH_BIN" "$CHECK_SH" --changed demo >"$WORK/summary.out" 2>&1 &
    CHECKER=$!
    cd - >/dev/null || exit 1
}
wait_slow_started() {
    local n=0
    while [ ! -f "$MARKS/slow.started" ] && [ "$n" -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
    # The summary is rewritten right after each launch; give that write time.
    sleep 0.5
}
# read_summary <file>: SUM_ALL (every listed suite, sorted, space-separated),
# SUM_DUP (dup when a suite is in two lists) and SUM_LISTS (each list's suites
# by file name, `passed=... failed=... self_skipped=... running=... not_started=...`), or
# SUM_ALL=unparsable when the file isn't one object of the five lists.
read_summary() {
    local got
    got=$(python3 -c '
import json, sys
keys = ["passed", "failed", "self_skipped", "running", "not_started"]
d = json.load(open(sys.argv[1]))
assert isinstance(d, dict) and sorted(d) == sorted(keys)
assert all(isinstance(d[k], list) and all(isinstance(x, str) for x in d[k]) for k in keys)
every = [x for k in keys for x in d[k]]
print(" ".join(sorted(every)))
print("dup" if len(set(every)) != len(every) else "nodup")
print(" ".join(k + "=" + ",".join(sorted(x.rsplit("/", 1)[-1] for x in d[k])) for k in keys))
' "$1" 2>/dev/null) || got="unparsable"
    SUM_ALL=$(sed -n 1p <<EOF
$got
EOF
)
    SUM_DUP=$(sed -n 2p <<EOF
$got
EOF
)
    SUM_LISTS=$(sed -n 3p <<EOF
$got
EOF
)
}
kill_slow() {
    local f
    for f in "$MARKS/pid.slow" "$MARKS/pid.slow.child"; do
        [ -f "$f" ] && kill -KILL "$(cat "$f")" 2>/dev/null
    done
    return 0
}

# What --changed --list selects for the change: the four suites, by the names
# the summary has to use.
summary_tree 30
run_list "$SUM_CHANGED"
SUM_SELECTED=$LISTED
if [ "$(printf '%s\n' $SUM_SELECTED | wc -l | tr -d ' ')" = 4 ]; then
    pass "summary: --changed --list selects the four changed suites"
else
    fail "summary: --changed --list selected [$SUM_SELECTED]"
fi

# Stopped by TERM partway: one suite passed, one failed, one running, one not
# started, every selected suite in exactly one list.
start_summarized
wait_slow_started
kill -TERM "$CHECKER"
wait "$CHECKER" 2>/dev/null
RC=$?
kill_slow
read_summary "$SUMF"
if [ "$RC" = 143 ] && [ "$SUM_ALL" = "$SUM_SELECTED" ] && [ "$SUM_DUP" = nodup ] \
    && [ "$SUM_LISTS" = "passed=pass_test.sh failed=fail_test.sh self_skipped= running=slow_test.sh not_started=later_test.sh" ]; then
    pass "summary: a check stopped by TERM leaves passed, failed, running and not-started suites, adding up to the --list selection"
else
    fail "summary: after TERM: exit $RC, all [$SUM_ALL] want [$SUM_SELECTED], $SUM_DUP, lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi
if [ ! -f "$MARKS/summary.seen" ]; then
    pass "summary: a suite finds SHIRABE_SUITE_SUMMARY unset, and the summary left is the script's own"
else
    fail "summary: a suite saw SHIRABE_SUITE_SUMMARY set"
fi

# Stopped by TERM while the running suite had already printed a failure: that
# suite is failed, not running, in the summary and in the log, and its failure
# line is in the log. The suite ignores TERM, so stopping it takes the script's
# whole two-second wait, and the KILL here comes inside the second the
# verification gate gives: both have to be written before the suites are
# stopped.
summary_tree 30
printf 'trap "" TERM\necho "PASS: case a"\necho "FAIL: case b: expected 3, got 4"\necho $$ > "$MARKS/pid.slow"\nsleep 30 &\necho $! > "$MARKS/pid.slow.child"\n: > "$MARKS/slow.started"\nwait\n' \
    > "$ROOT/skills/demo/scripts/slow_test.sh"
start_summarized
wait_slow_started
kill -TERM "$CHECKER"
sleep 0.9
kill -KILL "$CHECKER" 2>/dev/null
wait "$CHECKER" 2>/dev/null
kill_slow
read_summary "$SUMF"
if [ "$SUM_ALL" = "$SUM_SELECTED" ] && [ "$SUM_DUP" = nodup ] \
    && [ "$SUM_LISTS" = "passed=pass_test.sh failed=fail_test.sh,slow_test.sh self_skipped= running= not_started=later_test.sh" ]; then
    pass "summary: a suite still running that had already failed is failed when the check is stopped"
else
    fail "summary: a running suite that had failed is lost: all [$SUM_ALL], $SUM_DUP, lists [$SUM_LISTS]"
fi
if grep -q '^FAIL: bash skills/demo/scripts/slow_test\.sh (' "$WORK/summary.out" \
    && grep -q '^ .*FAIL: case b: expected 3, got 4' "$WORK/summary.out"; then
    pass "a stopped check's log names the running suite that had failed, with its failure line"
else
    fail "a stopped check's log doesn't have the running suite's failure"
    sed 's/^/    /' "$WORK/summary.out"
fi

# What a suite prints once it has been told to stop. A suite that is itself a
# runner reports the suites under it that had failed only then, so that report
# counts. Any other failure line may be the stop's own doing, so it doesn't.
stopping_suite() { # stopping_suite <line printed on TERM>
    summary_tree 30
    printf 'trap '\''echo "%s"; exit 1'\'' TERM\necho $$ > "$MARKS/pid.slow"\nsleep 30 &\necho $! > "$MARKS/pid.slow.child"\n: > "$MARKS/slow.started"\nwait\n' "$1" \
        > "$ROOT/skills/demo/scripts/slow_test.sh"
    start_summarized
    wait_slow_started
    kill -TERM "$CHECKER"
    wait "$CHECKER" 2>/dev/null
    kill_slow
    read_summary "$SUMF"
}
stopping_suite "FAIL: inner_test.sh (still running; had failed before the stop)"
if [ "$SUM_LISTS" = "passed=pass_test.sh failed=fail_test.sh,slow_test.sh self_skipped= running= not_started=later_test.sh" ] \
    && grep -q '^ .*FAIL: inner_test\.sh (still running; had failed before the stop)$' "$WORK/summary.out"; then
    pass "summary: a nested runner that reports a failure as it stops makes its suite failed"
else
    fail "summary: a nested runner's report is lost: lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi
stopping_suite "FAIL: case c: the process went away"
if ! grep -q '^FAIL: bash skills/demo/scripts/slow_test\.sh' "$WORK/summary.out"; then
    case "$SUM_LISTS" in
        *" failed=fail_test.sh self_skipped= running=slow_test.sh "*) pass "summary: a failure line a suite prints only because it was stopped doesn't make it failed" ;;
        *) fail "summary: a suite stopped with no failure before it: lists [$SUM_LISTS]" ;;
    esac
else
    fail "a stopped check names a suite that had not failed"
    sed 's/^/    /' "$WORK/summary.out"
fi

# The checks that follow the suites aren't in the summary at that stop, so the
# log says they never started.
if grep -q '^check-skill: stopped before the checks that follow the suites; never started: eval shape, script cases, pipe readers, mktemp guards$' "$WORK/summary.out"; then
    pass "a check stopped during its suites says the checks after them never started"
else
    fail "a check stopped during its suites is silent on the checks after them"
    sed 's/^/    /' "$WORK/summary.out"
fi

# A stop at an exact point of the script (shirabe#3149). What a TERM does
# depends on where bash is when it lands: one that is pending as bash 3.2 forks
# a command substitution is copied into the child, which ran the whole stop
# handler there before the main shell ran it again. bash 5.2 doesn't. Without
# the fix the first two cases can still fail there, for another reason: the
# stop then stands beside the count's own substitution in one word, and bash 5.2
# can lose a stop placed so ("trap: unexpected EOF"), so the check never ends. A
# TERM from outside lands there too rarely to test, so these cases run a copy of
# the script that sends it to itself at one place.
STOPS="$WORK/stops/scripts"
mkdir -p "$STOPS"
cp -R "$SCRIPT_DIR/lib" "$SCRIPT_DIR/check-pipe-readers.sh" "$SCRIPT_DIR/check-mktemp-guards.sh" "$STOPS/"
# The functions a placed copy starts with. stop_here stops the script once, when
# slow_test.sh has started; stop_again does so once more. send_stop sends their
# signal: TERM to the script, or with STOP_GROUP=TERM or INT that signal to its
# whole process group. It names the group by the script's own pid, never by 0,
# which is whatever group the script is in: a group has that id only when the
# script leads it, so a copy that shares this test's group reaches nothing. It
# then leaves stop.refused and TERMs itself alone, and the case fails by saying so.
# cases_here sends it once both of the script cases stop_cases sets are running,
# and, with KILL_AFTER, a KILL to the copy's own group so many seconds later.
# With LOSE_RUNNER, a signal, it first ends the case runner alone with it, the
# copy's own child, and waits until it is gone; with LOSE_LOG it then removes the
# check's log, and with STOP_LATER it leaves the stop to a later place. With ONE_ENDS
# the first case ends by itself, and cases_here waits until the log says so.
# runner_gone waits until the runner has ended and leaves runner.gone, or
# runner.late when it's still there after 30 seconds. stop_in_cleanup repeats the
# stop, three times, once the runner has begun to remove its cases' folders, and
# leaves stop.again; without that beginning it sends nothing and leaves none.
# Both wait through runner_until, which never repeats the stop: one has to be
# enough, so a runner that misses it fails the case.
# printing_here waits, in the middle of a failed suite's output, for the next
# suite to end, and half a second more.
# list_read notes whether the first list of what to stop held anything. ps_after
# fails PS_FAILS times before it is ps.
cat > "$STOPS/placed-functions.sh" <<'EOF'
send_stop() {
    case "${STOP_GROUP:-}" in
        TERM) kill -TERM -- "-$$" 2>/dev/null && return 0 ;;
        INT) kill -INT -- "-$$" 2>/dev/null && return 0 ;;
    esac
    [ -z "${STOP_GROUP:-}" ] || : > "$MARKS/stop.refused"
    kill -TERM "$$"
}
stop_here() {
    [ -f "$MARKS/slow.started" ] && [ ! -f "$MARKS/stop.sent" ] || return 0
    : > "$MARKS/stop.sent"
    send_stop
}
stop_again() {
    [ ! -f "$MARKS/stop.again" ] || return 0
    : > "$MARKS/stop.again"
    send_stop
}
cases_here() {
    local n=0
    while { [ ! -s pid.one ] || [ ! -s pid.two ]; } && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    while [ -n "${ONE_ENDS:-}" ] && ! grep -q '^script case ended: demo 2 own-check: pass, ' "$LOG" \
        && [ "$n" -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
    if [ -n "${LOSE_RUNNER:-}" ]; then
        kill -s "$LOSE_RUNNER" "$!"
        while kill -0 "$!" 2>/dev/null && [ "$n" -lt 600 ]; do sleep 0.1; n=$((n + 1)); done
        [ -z "${LOSE_LOG:-}" ] || rm -f "$LOG"
        [ -z "${STOP_LATER:-}" ] || return 0
    fi
    if [ -n "${KILL_AFTER:-}" ]; then
        (trap '' TERM INT; : > "$MARKS/killer.ready"; sleep "$KILL_AFTER"; kill -KILL -- "-$$") &
        while [ ! -f "$MARKS/killer.ready" ]; do sleep 0.1; done
    fi
    send_stop
}
# By the job table, which holds this script's own children only and has no
# running entry for one that has ended, collected or not.
runner_ended() {
    # shellcheck disable=SC2046,SC2005 # one line of pids
    case " $(echo $(jobs -rp)) " in *" $CASES_PID "*) return 1 ;; esac
}
runner_until() { # runner_until <command>...: wait until it succeeds, 30 seconds at most
    local n=0
    until "$@"; do
        [ "$n" -lt 300 ] || return 1
        sleep 0.1
        n=$((n + 1))
    done
}
runner_gone() {
    if runner_until runner_ended; then : > "$MARKS/runner.gone"; else : > "$MARKS/runner.late"; fi
}
stop_in_cleanup() {
    runner_until test -f "$MARKS/cleanup.begun" || return 0
    send_stop; sleep 0.1; send_stop; sleep 0.1; send_stop
    : > "$MARKS/stop.again"
}
printing_here() {
    local n=0
    : > "$MARKS/printing"
    while [ ! -f "$RUNS/1.rc" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
    sleep 0.5
}
list_read() {
    [ ! -f "$MARKS/list.first" ] || return 0
    if [ -n "$1" ]; then echo read; else echo empty; fi > "$MARKS/list.first"
}
ps_after() {
    echo x >> "$MARKS/ps.asked"
    [ "$(grep -c x "$MARKS/ps.asked")" -gt "$PS_FAILS" ] && ps "$@"
}
EOF
# with-int <command>...: exec the command with INT at its default. When this test
# is itself started with INT ignored, as a background command of a script is, a
# copy would inherit that, and bash can't trap a signal it started with ignored.
cat > "$STOPS/with-int" <<'EOF'
#!/bin/sh
exec perl -e '$SIG{INT} = "DEFAULT"; exec { $ARGV[0] } @ARGV; exit 127' -- "$@"
EOF
chmod +x "$STOPS/with-int"
# placed_copy <name> <sed argument>...: $PLACED, a copy of check-skill.sh that
# starts with those functions and has the sed edits made, to call them. Edits
# that change nothing are a failed case: the place they name is gone.
placed_copy() {
    PLACED="$STOPS/$1.sh"
    shift
    cp "$STOPS/placed-functions.sh" "$PLACED"
    sed "$@" "$CHECK_SH" >> "$PLACED"
    if sed "$@" "$CHECK_SH" | cmp -s - "$CHECK_SH"; then
        fail "a placed stop: check-skill.sh no longer has the line ${PLACED##*/} edits"
    fi
}
# stop_placed <line slow_test.sh prints at once, or ""> [deaf]: run $PLACED on
# the summary tree until its own stop ends it, with STOP_GROUP in a process group
# of its own. slow_test.sh prints a failure line when it is stopped, or, deaf,
# ignores TERM and INT with all it starts. Sets RC, the summary's lists, STOPS_SAID (how many times
# the log says where the check stood), SLOW_FAILED (how many times it names
# slow_test.sh as failed) and LEFT (slow_test.sh's processes still there). A
# check still running after 20 seconds lost its stop: RC is `lost`.
stop_placed() {
    local n=0 f p
    summary_tree 30
    printf '[ -z "%s" ] || echo "%s"\ntrap '\''echo "FAIL: case c: the process went away"; exit 1'\'' TERM\necho $$ > "$MARKS/pid.slow"\nsleep 30 &\necho $! > "$MARKS/pid.slow.child"\n: > "$MARKS/slow.started"\nwait\n' "$1" "$1" \
        > "$ROOT/skills/demo/scripts/slow_test.sh"
    if [ "${2:-}" = deaf ]; then
        sed -i.bak "s/^trap .* TERM\$/trap '' TERM INT/" "$ROOT/skills/demo/scripts/slow_test.sh"
        rm -f "$ROOT/skills/demo/scripts/slow_test.sh.bak"
    fi
    [ -z "${STOP_GROUP:-}" ] || set -m
    CHECK_SH="$PLACED" SUM_START="$STOPS/with-int" start_summarized
    set +m
    while kill -0 "$CHECKER" 2>/dev/null && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
    if kill -0 "$CHECKER" 2>/dev/null; then
        kill -KILL "$CHECKER"
        wait "$CHECKER" 2>/dev/null
        RC=lost
    else
        wait "$CHECKER" 2>/dev/null
        RC=$?
    fi
    sleep 0.5
    LEFT=""
    for f in "$MARKS/pid.slow" "$MARKS/pid.slow.child"; do
        p=$(cat "$f" 2>/dev/null) || continue
        process_running "$p" && LEFT="$LEFT ${f##*/}"
    done
    kill_slow
    read_summary "$SUMF"
    STOPS_SAID=$(grep -c 'check-skill: stopped with ' "$WORK/summary.out")
    SLOW_FAILED=$(grep -c '^FAIL: bash skills/demo/scripts/slow_test\.sh' "$WORK/summary.out")
}
# stopped_once <name> <times slow_test.sh is named as failed> [exit, 143]: the
# check was stopped, said so once, and left nothing running.
stopped_once() {
    local want="passed=pass_test.sh failed=fail_test.sh self_skipped= running=slow_test.sh not_started=later_test.sh"
    [ "$2" = 0 ] || want="passed=pass_test.sh failed=fail_test.sh,slow_test.sh self_skipped= running= not_started=later_test.sh"
    if [ -f "$MARKS/stop.refused" ]; then
        fail "$1: the copy doesn't lead a process group of its own, so its group was sent nothing"
    elif [ "$RC" = "${3:-143}" ] && [ "$STOPS_SAID" = 1 ] && [ "$SLOW_FAILED" = "$2" ] && [ -z "$LEFT" ] \
        && [ "$SUM_LISTS" = "$want" ] && ! grep -q 'integer expression expected' "$WORK/summary.out"; then
        pass "$1"
    else
        fail "$1: exit $RC, $STOPS_SAID stop reports, slow_test.sh named failed $SLOW_FAILED times, left running:${LEFT:- none}, lists [$SUM_LISTS]"
        sed 's/^/    /' "$WORK/summary.out"
    fi
}
# The two forms of the count: in a substitution, and in the main shell.
AT_COUNT='s/\$(jobs -r/$(stop_here)$(jobs -r/; s/if jobs -rp/if stop_here \&\& jobs -rp/'
placed_copy at-count -e "$AT_COUNT"
stop_placed ""
stopped_once "a stop while the slots are counted is handled once, and names no suite that was only cut off" 0
stop_placed "FAIL: case b: expected 3, got 4"
stopped_once "a stop while the slots are counted still names a suite that had failed before it" 1
if grep -q '^ .*FAIL: case b: expected 3, got 4' "$WORK/summary.out"; then
    pass "  ... with that suite's failure line"
else
    fail "  ... with that suite's failure line"
    sed 's/^/    /' "$WORK/summary.out"
fi

# A suite that ^C ended was only cut off, so no line says that it ended.
STOP_GROUP=INT stop_placed ""
stopped_once "a ^C while a suite runs is handled once" 0 130
if grep -q '^check-skill: ended bash skills/demo/scripts/fail_test\.sh: failed in ' "$WORK/summary.out" \
    && ! grep -q '^check-skill: ended bash skills/demo/scripts/slow_test\.sh' "$WORK/summary.out"; then
    pass "  ... and the suite it cut off isn't said to have ended"
else
    fail "  ... and the suite it cut off isn't said to have ended"
    sed 's/^/    /' "$WORK/summary.out"
fi
# A suite that passed just before the stop, so its line wasn't out yet, still
# gets it. This copy prints none until then.
placed_copy ended-late -e "$AT_COUNT" -e 's/^    report_ended$/    :/'
stop_placed ""
if [ "$(grep '^check-skill: ended ' "$WORK/summary.out" | sed 's/ in [0-9]* s$//')" = "check-skill: ended bash skills/demo/scripts/pass_test.sh: passed" ]; then
    pass "a stop prints the line of a suite that had passed, and of no other"
else
    fail "a stop prints the line of a suite that had passed, and of no other"
    sed 's/^/    /' "$WORK/summary.out"
fi
# No suite's line lands inside another's failure output: b_test.sh ends while
# a_test.sh's failure is being printed.
placed_copy printing -e 's/echo "    every FAIL line:"/&; printing_here/'
new_tree
mkdir -p "$ROOT/skills/demo/scripts"
rm -rf "$MARKS"; mkdir -p "$MARKS"
printf 'echo "FAIL: case a"\nexit 1\n' > "$ROOT/skills/demo/scripts/a_test.sh"
printf 'n=0\nwhile [ ! -f "$MARKS/printing" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done\n' \
    > "$ROOT/skills/demo/scripts/b_test.sh"
CHECK_SH="$PLACED" CHECK_SKILL_JOBS=2 SHIRABE_SUITE_SUMMARY="$SUMF" run_check
inside=$(printf '%s\n' "$OUT" | sed -n '/^    every FAIL line:$/,/^FAIL: bash /p' | grep -c '^check-skill: ')
if [ "$RC" = 1 ] && [ -f "$MARKS/printing" ] && [ "$inside" = 0 ] \
    && below "FAIL: bash skills/demo/scripts/a_test.sh" "check-skill: ended bash skills/demo/scripts/b_test.sh: passed in "; then
    pass "a suite that ends while another's failure prints gets its line after it"
else
    fail "a suite that ends while another's failure prints gets its line after it: exit $RC, $inside lines inside"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

# Any other substitution in the main shell while a suite runs. Only a bash that
# hands the child its pending signal can show this one. bash 5.2 can lose a stop
# that lands between the two substitutions this case needs in one command, in
# one word or in two ("trap: unexpected EOF"), which no handler can mend;
# check-skill.sh's main shell runs no such command while suites run.
if [ "$("$BASH_BIN" -c 'echo "${BASH_VERSINFO[0]}"')" = 3 ]; then
    placed_copy at-substitution -e 's/^        sleep 0\.2$/        : "$(stop_here)$(true)"; sleep 0.2/'
    stop_placed ""
    stopped_once "a stop at any other substitution is handled once" 0
else
    pass "a stop at any other substitution is handled once (not checked: only bash 3 hands the child the signal)"
fi

# A second TERM while the first is handled, at the substitution that lists what
# to stop: the suites are stopped all the same, and nothing is said twice.
placed_copy twice -e "$AT_COUNT" -e 's/first=\$(our_processes)/first="$(stop_again)$(our_processes)"/'
stop_placed ""
stopped_once "a second stop while the first is handled changes nothing" 0
sent_again() { # sent_again: the copy did reach its second stop
    if [ -f "$MARKS/stop.again" ]; then pass "  ... and it was sent"; else fail "  ... and it was sent"; fi
}
sent_again

# A stop to a whole process group goes out only from a script that leads one.
# The inner shell here leads none. The outer one does, and checks that it does
# before it starts the inner one, so a signal sent all the same ends the outer
# shell and reaches nothing else.
cat > "$STOPS/no-leader.sh" <<'EOF'
. "$1/placed-functions.sh"
trap 'exit 7' TERM
send_stop
EOF
cat > "$STOPS/leader.sh" <<'EOF'
kill -0 -- "-$$" 2>/dev/null || { echo "no group of its own"; exit 1; }
"$BASH" "$1/no-leader.sh" "$1"
echo "inner shell: exit $?"
EOF
rm -f "$MARKS/stop.refused"
set -m
STOP_GROUP=TERM "$BASH_BIN" "$STOPS/leader.sh" "$STOPS" > "$WORK/leader.out" 2>&1 &
CHECKER=$!
set +m
wait "$CHECKER" 2>/dev/null
if [ "$(cat "$WORK/leader.out")" = "inner shell: exit 7" ] && [ -f "$MARKS/stop.refused" ]; then
    pass "a stop to the whole group isn't sent by a script that doesn't lead one"
else
    fail "a stop to the whole group from a script that doesn't lead one: [$(cat "$WORK/leader.out")], refused: $([ -f "$MARKS/stop.refused" ] && echo yes || echo no)"
fi

# The second stop again, with both sent to the whole process group, as a
# repeated ^C (INT) or a runner's kill (TERM) is, and the second landing on the
# pipeline that lists what to stop (awk has had time to start): the list is
# read all the same, so a suite that ignores TERM is KILLed. An empty list is
# read again, which would hide a pipeline the signal ended, so the first one has
# to hold something.
TO_GROUP='s/ps -A -o [^|]*/{ sleep 0.2; stop_again; &; } /; s/\[ -z "\$first" \]; do/list_read "$first"; &/'
placed_copy twice-group -e "$AT_COUNT" -e "$TO_GROUP"
first_list() { # first_list <read or empty> <name>
    local got
    got=$(cat "$MARKS/list.first" 2>/dev/null)
    if [ "$got" = "$1" ]; then pass "$2"; else fail "$2: the first list was [${got:-never read}], want [$1]"; fi
}
export STOP_GROUP=TERM
stop_placed "" deaf
stopped_once "a second stop to the whole group while the list is read leaves no suite running" 0
sent_again
first_list read "  ... and the first list was read through it"
STOP_GROUP=INT
stop_placed "" deaf
stopped_once "a second INT to the whole group, as from a repeated ^C, leaves no suite running" 0 130
sent_again
first_list read "  ... and the first list was read through it"
# A script that handles the second stop rather than ignoring it does lose that
# first list, so the two checks above can tell. If on_stop's trap line is
# reworded, this copy's edit misses it and the first list is read here too.
placed_copy twice-group-heard -e "$AT_COUNT" -e "$TO_GROUP" -e "s/^    trap '' TERM INT\$/    trap : TERM INT/"
STOP_GROUP=TERM
stop_placed "" deaf
unset STOP_GROUP
sent_again
first_list empty "  ... and a script that doesn't ignore it loses the first list"

# A list that can't be read is empty, which is never "nothing to stop": it is
# read again, and after three tries the log says that suites may still run.
placed_copy unlisted -e "$AT_COUNT" -e 's/ps -A -o/ps_after -A -o/'
export PS_FAILS=2
stop_placed "" deaf
stopped_once "a process list that fails twice is read again, and the suite is stopped" 0
PS_FAILS=99
stop_placed "" deaf
unset PS_FAILS
if [ "$RC" = 143 ] && [ "$STOPS_SAID" = 1 ] \
    && grep -q '^check-skill: cannot list the processes to stop; suites may still be running$' "$WORK/summary.out"; then
    pass "a process list that can't be read at all is said, and the check still ends"
else
    fail "a process list that can't be read at all: exit $RC, $STOPS_SAID stop reports"
    sed 's/^/    /' "$WORK/summary.out"
fi

# The count goes through a file. One that can't be written, or that ends before
# its last line, is not "no suite is running": the check waits for the suites
# it started. It counts before each launch, so a count that fails every time
# runs the suites one by one, under a limit of two, and the check ends.
bad_count() { # bad_count <copy> <what is wrong>
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    rm -rf "$MARKS"; mkdir -p "$MARKS"
    for s in a b c d e; do marked_suite "$ROOT/skills/demo/scripts/${s}_test.sh" 1; done
    CHECK_SH="$1" CHECK_SKILL_JOBS=2 run_check_bounded 60
    if [ "$RC" = 0 ] && [ "$(max_seen)" = 1 ] && [ "$(wc -l < "$MARKS/seen" | tr -d ' ')" = 5 ] \
        && out_has "check-skill: cannot count the running suites; waiting for those started to end"; then
        pass "a count file that $2 runs the suites one by one, and the check ends"
    else
        fail "a count file that $2: exit $RC, at most $(max_seen) together"
        printf '%s\n' "$OUT" | sed 's/^/    /'
    fi
}
placed_copy count-unwritable -e 's|"\$RUNS/running"|"$RUNS/none/running"|'
bad_count "$PLACED" "can't be written"
placed_copy count-cut-short -e 's/&& echo end >>/\&\& : >>/'
bad_count "$PLACED" "is cut short"
placed_copy count-empty -e 's/if jobs -rp >/if : >/' -e 's/&& echo end >>/\&\& : >>/'
bad_count "$PLACED" "is empty"

# Stopped after the suites, while the script cases run: a case that had failed
# is in the log and the summary, and either way the summary says which check
# was cut off and which never started.
# stopping_cases <script of the first case> <of the second> <pattern> [<file>]:
# the two cases run at once, one of them hang.sh. The stop is sent once hang.sh
# is running and <file>, the check's own output by default, has a line that
# matches <pattern>. When that hasn't happened after 30 seconds, it fails the
# case by saying so, ends the check and returns 1, so no stop is judged. RC is the
# check's exit status and LEFT hang.sh's processes that are still there.
stopping_cases() {
    local n=0 seen=0 file="${4:-$WORK/summary.out}"
    case_repo
    rm -f "$SUMF"
    set_case demo 2 run "scripts/cases/$1"
    set_case caller 7 run "scripts/cases/$2"
    SUM_JOBS=2 SUM_CHANGED=skills/demo/scripts/plain_test.sh start_summarized
    while [ "$n" -lt 300 ]; do
        if [ -s "$ROOT/case.pid" ] && grep -q "$3" "$file" 2>/dev/null; then
            seen=1
            break
        fi
        sleep 0.1
        n=$((n + 1))
    done
    kill -TERM "$CHECKER" 2>/dev/null
    wait "$CHECKER" 2>/dev/null
    RC=$?
    sleep 0.5
    LEFT=$(case_alive)
    for n in $LEFT; do kill -KILL "$n" 2>/dev/null; done
    if [ "$seen" = 0 ]; then
        fail "script cases $1 and $2: hang.sh running and a line matching [$3] not both seen in 30 seconds, so the stop wasn't tested"
        sed 's/^/    /' "$WORK/summary.out"
        return 1
    fi
    read_summary "$SUMF"
}
# The failed case's own FAIL line, the one with the reason, is only in the
# check's log, so this runs a copy of the script whose log is a file to wait on.
STOP_LOG="$WORK/stop.log"
placed_copy log-in-reach -e "s|^LOG=\"\\\$(mktemp)\"|LOG=\"$STOP_LOG\"|"
if ! CHECK_SH="$PLACED" stopping_cases broken.sh hang.sh '^FAIL 2 own-check: exited 1$' "$STOP_LOG"; then
    : # stopping_cases has said why
elif [ "$RC" = 143 ] && [ -z "$LEFT" ] && [ "$SUM_LISTS" = "passed=eval shape,plain_test.sh failed=script cases self_skipped= running= not_started=mktemp guards,pipe readers" ] \
    && grep -q '^FAIL: script cases (still running; had failed before the stop)$' "$WORK/summary.out" \
    && grep -q '^ .*FAIL: script case: demo 2 own-check: exited 1$' "$WORK/summary.out"; then
    pass "a script case that had failed when the check is stopped is in the summary and the log, with its reason"
else
    fail "a script case's failure or its reason is lost at a stop: exit $RC, left running:${LEFT:- none}, lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi
# The failed case's own FAIL line waits here for the case before it, which is
# still running, so the line that says it ended stands in for it.
if ! stopping_cases hang.sh broken.sh '^script case ended: caller 7 handoff-demo: fail, '; then
    : # stopping_cases has said why
elif [ "$RC" = 143 ] && [ -z "$LEFT" ] && [ "$SUM_LISTS" = "passed=eval shape,plain_test.sh failed=script cases self_skipped= running= not_started=mktemp guards,pipe readers" ] \
    && [ "$(grep -c '^ .*FAIL: script case: ' "$WORK/summary.out")" = 1 ] \
    && grep -q '^ .*FAIL: script case: caller 7 handoff-demo: fail, ' "$WORK/summary.out"; then
    pass "a script case that had failed behind one still running is in the summary and the log at a stop"
else
    fail "a script case's failure behind a running one is lost at a stop: exit $RC, left running:${LEFT:- none}, lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi
if ! stopping_cases ok.sh hang.sh '^script case ended: demo 2 own-check: pass, '; then
    : # stopping_cases has said why
elif [ "$RC" = 143 ] && [ -z "$LEFT" ] && [ "$SUM_LISTS" = "passed=eval shape,plain_test.sh failed= self_skipped= running=script cases not_started=mktemp guards,pipe readers" ] \
    && ! grep -q '^ *FAIL' "$WORK/summary.out"; then
    pass "a stop while the script cases run, none failed, says what was cut off and what never started"
else
    fail "a stop while the script cases run, none failed: exit $RC, left running:${LEFT:- none}, lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi

# Stopped by a signal to the whole process group while both script cases run.
# Each case has a session of its own, so the signal reaches the check and the
# case runner but no case: the runner ends them, and must not call them failed.
# stop_cases <sed program for the case runner, or "">: run $PLACED on two cases
# that wait, until the stop it sends itself ends it. When STOP_GROUP names a
# signal, $PLACED leads a process group of its own and the whole group gets that
# signal. Sets RC, the summary's lists, LEFT (the cases' processes still there,
# which it then ends) and LEFT_FILES (what stays in its TMPDIR). A check still
# running after 45 seconds is `lost`.
stop_cases() {
    local n=0 p pid ends=""
    case_repo
    [ -z "${ONE_ENDS:-}" ] || ends='[ "$1" != one ] || { kill "$!"; exit 0; }'
    printf '#!/bin/sh\nsleep 300 &\necho $! > "pid.$1.child"\necho $$ > "pid.$1"\n%s\nwait\n' "$ends" \
        > "$ROOT/scripts/cases/many.sh"
    chmod +x "$ROOT/scripts/cases/many.sh"
    (cd "$ROOT" && git add -A) >/dev/null 2>&1
    set_case demo 2 run "scripts/cases/many.sh one"
    set_case caller 7 run "scripts/cases/many.sh two"
    if [ -n "$1" ]; then
        sed -i.bak "$1" "$ROOT/scripts/lib/script-cases.py"
        if cmp -s "$ROOT/scripts/lib/script-cases.py" "$ROOT/scripts/lib/script-cases.py.bak"; then
            fail "a stop with script cases running: script-cases.py has no line for: $1"
        fi
    fi
    rm -rf "$MARKS" "$WORK/stop-tmp"; mkdir -p "$MARKS" "$WORK/stop-tmp"
    rm -f "$SUMF"
    [ -z "${STOP_GROUP:-}" ] || set -m
    TMPDIR="$WORK/stop-tmp" CHECK_SH="$PLACED" SUM_START="$STOPS/with-int" SUM_JOBS=2 \
        SUM_CHANGED=skills/demo/scripts/plain_test.sh start_summarized
    set +m
    while kill -0 "$CHECKER" 2>/dev/null && [ "$n" -lt 450 ]; do sleep 0.1; n=$((n + 1)); done
    if kill -0 "$CHECKER" 2>/dev/null; then
        kill -KILL "$CHECKER"
        wait "$CHECKER" 2>/dev/null
        RC=lost
    else
        wait "$CHECKER" 2>/dev/null
        RC=$?
    fi
    sleep 0.5
    LEFT=""
    for p in "$ROOT"/pid.*; do
        [ -s "$p" ] || continue
        pid=$(cat "$p")
        process_running "$pid" || continue
        LEFT="$LEFT ${p##*/}"
        # Each case leads a group of its own, and its child is in it. An id in
        # any other group isn't this test's any more, and is left alone.
        [ "$(ps -o pgid= -p "$pid" 2>/dev/null | tr -d ' ')" != "$(cat "${p%.child}")" ] \
            || kill -KILL "$pid" 2>/dev/null
    done
    LEFT_FILES=$(ls "$WORK/stop-tmp")
    read_summary "$SUMF"
}
# cases_stopped <name> <exit>: both cases ran and are gone, the check said once
# what it was running, and called neither case failed.
cases_stopped() {
    if [ -f "$MARKS/stop.refused" ]; then
        fail "$1: the copy doesn't lead a process group of its own, so its group was sent nothing"
    elif [ "$RC" = "$2" ] && [ "$(ls "$ROOT" | grep -c '^pid\.')" = 4 ] && [ -z "$LEFT" ] \
        && [ "$SUM_LISTS" = "passed=eval shape,plain_test.sh failed= self_skipped= running=script cases not_started=mktemp guards,pipe readers" ] \
        && [ "$(grep -c '^check-skill: stopped while running the check: script cases; never started: pipe readers, mktemp guards$' "$WORK/summary.out")" = 1 ] \
        && ! grep -qE '^ *FAIL|: fail, |Traceback|cases may still be running' "$WORK/summary.out"; then
        pass "$1"
    else
        fail "$1: exit $RC, left running:${LEFT:- none}, lists [$SUM_LISTS], $(ls "$ROOT" | grep '^pid\.' | tr '\n' ' ')"
        sed 's/^/    /' "$WORK/summary.out"
    fi
}
no_files_left() {
    if [ -z "$LEFT_FILES" ]; then pass "  ... and no temporary file"; else fail "  ... and no temporary file: [$LEFT_FILES]"; fi
}
AT_CASES='s/^    wait "\$!"$/    cases_here; &/'
placed_copy at-cases -e "$AT_CASES"
export STOP_GROUP=TERM
stop_cases ""
cases_stopped "a TERM to the whole group while two script cases run ends both and calls neither failed" 143
no_files_left
STOP_GROUP=INT
stop_cases ""
cases_stopped "an INT to the whole group while two script cases run does the same" 130
no_files_left
# The second stop comes while the runner removes its cases' folders, and mustn't
# cut that short. One sent any sooner can merge with the first, so the runner never
# sees it. The runner says here when it begins, and removes nothing until the
# stop has been repeated and 0.3 seconds have passed, in which a runner that took
# the stops up would exit with the folders still there. It would leave one wait
# for its cases' threads at the first and another at the second, so one isn't
# enough; the third is a spare, for two that merge.
SLOW_CLEANUP='s/^        shutil\.rmtree(scratch, .*/        marks = os.environ["MARKS"]\
        open(marks + "\/cleanup.begun", "w").close()\
        limit = time.monotonic() + 30\
        while not os.path.exists(marks + "\/stop.again") and time.monotonic() < limit:\
            time.sleep(0.05)\
        time.sleep(0.3)\
&/'
placed_copy at-cases-twice -e "$AT_CASES" -e "s/^    trap '' TERM INT\$/&; stop_in_cleanup/"
for sig in TERM:143 INT:130; do
    STOP_GROUP=${sig%:*}
    stop_cases "$SLOW_CLEANUP"
    cases_stopped "a second ${sig%:*} to the whole group while two script cases run changes nothing" "${sig#*:}"
    sent_again
    no_files_left
done
unset STOP_GROUP
# A stop to the check alone reaches the runner through the check, along with the
# cases. This runner is slow to take it up, so the cases end first, and it
# mustn't call them failed.
placed_copy at-cases -e "$AT_CASES"
stop_cases 's/^def stop_on_signal(.*/&\
    time.sleep(1)/'
cases_stopped "a TERM to the check alone calls no case failed, though each ends before the runner takes it up" 143
no_files_left
# A runner that dies of the stop without ending its cases leaves none behind.
stop_cases 's/^def stop_on_signal(.*/&\
    os._exit(9)/'
cases_stopped "a case runner that dies of the stop without ending its cases leaves none running" 143
# The check can't make its stop file here: the runner has put a folder in its
# place. The stop must go on, in bash's POSIX mode too, where a redirection that
# fails on a special builtin ends the shell.
placed_copy at-cases-posix -e "$AT_CASES" -e "s/^    trap '' TERM INT\$/&; set -o posix/"
stop_cases 's/^def run_for(.*/&\
    os.mkdir(stop_file)/'
cases_stopped "a stop file that can't be made doesn't end the stop" 143
if grep -q 'stopping: Is a directory$' "$WORK/summary.out"; then
    pass "  ... and it really couldn't be made"
else
    fail "  ... and it really couldn't be made"
    sed 's/^/    /' "$WORK/summary.out"
fi
placed_copy at-cases -e "$AT_CASES"
# The verification gate sends its KILL to the check's group a second after the
# TERM. That ends the check and the runner but no case, so the cases must have
# had their own TERM by then, also when the runner does nothing on its own.
STOP_GROUP=TERM KILL_AFTER=1
export STOP_GROUP KILL_AFTER
stop_cases 's/^    signal\.signal(signal\.SIGTERM, stop_on_signal)$/    signal.signal(signal.SIGTERM, lambda *_: None)/'
unset STOP_GROUP KILL_AFTER
cases_stopped "a KILL to the group a second after the TERM leaves no script case running" 137

# The runner is gone before the stop. Its cases have process 1 as their parent
# then and a group of their own, so the check can't tell them from anybody
# else's processes: it leaves them, and says so.
# cases_left <name> <exit> <the cases it names, or "unknown"> [<summary lists>]:
# both cases ran and are still there, and the stop report says once that they may
# be and that their folders may remain.
cases_left() {
    local said c named=1
    said=$(grep '^check-skill: the script case runner was gone before this stop; script cases may still be running: ' "$WORK/summary.out")
    for c in "demo 2 own-check" "caller 7 handoff-demo"; do
        [ "$3" != unknown ] || c="which ones isn't known"
        case "$said" in *"$c"*) ;; *) named=0 ;; esac
    done
    if [ -f "$MARKS/stop.refused" ]; then
        fail "$1: the copy doesn't lead a process group of its own, so its group was sent nothing"
    elif [ "$RC" = "$2" ] && [ "$LEFT" = " pid.one pid.one.child pid.two pid.two.child" ] \
        && [ "$SUM_LISTS" = "${4:-passed=eval shape,plain_test.sh failed= self_skipped= running=script cases not_started=mktemp guards,pipe readers}" ] \
        && [ "$(grep -c 'cases may still be running' "$WORK/summary.out")" = 1 ] && [ "$named" = 1 ] \
        && [ "${said%their temporary folders (script-case.\*) may remain too}" != "$said" ]; then
        pass "$1"
    else
        fail "$1: exit $RC, left running:${LEFT:- none}, lists [$SUM_LISTS], said [$said]"
        sed 's/^/    /' "$WORK/summary.out"
    fi
}
placed_copy at-cases -e "$AT_CASES"
export STOP_GROUP LOSE_RUNNER=KILL
for sig in TERM:143 INT:130; do
    STOP_GROUP=${sig%:*}
    stop_cases ""
    cases_left "a ${sig%:*} after the case runner was killed says which script cases may still be running" "${sig#*:}" named
done
# However the runner ended: by another signal, or with the status it also has
# when a case failed.
STOP_GROUP=TERM LOSE_RUNNER=USR1
stop_cases ""
cases_left "a stop after the case runner died of another signal says that cases may still be running" 143 named
stop_cases 's/^    signal\.signal(signal\.SIGTERM, stop_on_signal)$/&\
    signal.signal(signal.SIGUSR1, lambda *_: os._exit(1))/'
cases_left "a stop after the case runner crashed with exit 1 says that cases may still be running" 143 named
# Without the log nobody can say which cases had ended.
LOSE_RUNNER=KILL LOSE_LOG=1
export LOSE_LOG
stop_cases ""
unset LOSE_LOG
cases_left "a stop that can't read which cases ran says that cases may still be running" 143 unknown
# A case that had ended before the runner was lost isn't named.
export ONE_ENDS=1
stop_cases ""
unset ONE_ENDS
if [ "$RC" = 143 ] && [ "$LEFT" = " pid.two pid.two.child" ] \
    && grep -q 'script cases may still be running: caller 7 handoff-demo; their' "$WORK/summary.out"; then
    pass "a stop after the case runner was killed names only the case that hadn't ended"
else
    fail "a stop after the case runner was killed and one case had ended: exit $RC, left running:${LEFT:- none}"
    sed 's/^/    /' "$WORK/summary.out"
fi
# Nor does a process list that can't be read keep the stop from saying it.
placed_copy at-cases-unlisted -e "$AT_CASES" -e 's/ps -A -o/ps_after -A -o/'
export PS_FAILS=99
stop_cases ""
unset PS_FAILS
cases_left "a stop that can't list the processes says that cases may still be running" 143 named
# A stop that comes in the next check has the same cases left behind.
placed_copy at-later-check -e "$AT_CASES" -e 's/^CHECK_NOW="pipe readers"$/&; send_stop/'
export STOP_LATER=1
stop_cases ""
unset STOP_LATER LOSE_RUNNER
cases_left "a stop in the check after a killed case runner says that cases may still be running" 143 named \
    "passed=eval shape,plain_test.sh failed=script cases self_skipped= running=pipe readers not_started=mktemp guards"
# A runner that the stop itself ended has ended its cases, so nothing is said,
# also when it is gone by the time the check looks.
placed_copy at-cases-over -e "$AT_CASES" -e 's/^    report_lost_cases$/    runner_gone; &/'
stop_cases ""
unset STOP_GROUP
cases_stopped "a case runner that the stop itself ended isn't said to have left cases" 143
if [ -f "$MARKS/runner.gone" ]; then
    pass "  ... and it was gone when the check looked"
elif [ -f "$MARKS/runner.late" ]; then
    fail "  ... and it was gone when the check looked: the runner was still running 30 seconds after the stop, so the case above tested nothing; the check's report isn't what's wrong"
else
    fail "  ... and it was gone when the check looked: the check ended, or was ended, before it could say whether the runner had"
fi
# A job table that doesn't answer: the runner is alive here and its cases are
# ended, but the check can't tell, and says so rather than nothing.
placed_copy at-cases-no-jobs -e "$AT_CASES" -e 's/(jobs -rp)/(:)/'
stop_cases ""
if [ "$RC" = 143 ] && [ -z "$LEFT" ] && [ "$(ls "$ROOT" | grep -c '^pid\.')" = 4 ] \
    && [ "$(grep -c "^check-skill: the script case runner can't be told from another process; script cases may still be running: .*demo 2 own-check" "$WORK/summary.out")" = 1 ]; then
    pass "a stop that can't tell whether the case runner is alive says that cases may still be running, and ends them"
else
    fail "a stop that can't tell whether the case runner is alive: exit $RC, left running:${LEFT:- none}"
    sed 's/^/    /' "$WORK/summary.out"
fi

# A run that finishes: nothing running or not started, the same total.
summary_tree 1
start_summarized
wait "$CHECKER" 2>/dev/null
RC=$?
read_summary "$SUMF"
if [ "$RC" = 1 ] && [ "$SUM_ALL" = "$SUM_SELECTED" ] && [ "$SUM_DUP" = nodup ] \
    && [ "$SUM_LISTS" = "passed=later_test.sh,pass_test.sh,slow_test.sh failed=fail_test.sh self_skipped= running= not_started=" ]; then
    pass "summary: a finished check leaves empty running and not-started lists and the same total"
else
    fail "summary: finished: exit $RC, all [$SUM_ALL] want [$SUM_SELECTED], $SUM_DUP, lists [$SUM_LISTS]"
    sed 's/^/    /' "$WORK/summary.out"
fi
[ ! -f "$MARKS/summary.seen" ] && pass "summary: in a finished check too, no suite sees SHIRABE_SUITE_SUMMARY" \
    || fail "summary: a suite saw SHIRABE_SUITE_SUMMARY set in a finished check"

# KILLed, so no trap runs: the last summary renamed into place is still whole
# JSON, written when slow_test.sh launched.
summary_tree 30
start_summarized
wait_slow_started
kill -KILL "$CHECKER"
wait "$CHECKER" 2>/dev/null
kill_slow
read_summary "$SUMF"
if [ "$SUM_ALL" = "$SUM_SELECTED" ] \
    && [ "$SUM_LISTS" = "passed=pass_test.sh failed=fail_test.sh self_skipped= running=slow_test.sh not_started=later_test.sh" ]; then
    pass "summary: a check killed with no chance to trap leaves the last whole summary it renamed into place"
else
    fail "summary: after KILL: all [$SUM_ALL], lists [$SUM_LISTS]"
fi

# Unset: the check writes no file and reports as before.
summary_tree 1
BEFORE=$(find "$WORK" -type f ! -path "$MARKS/*" | sort)
OUT=$(cd "$WORK" && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$SUM_CHANGED" \
    "$BASH_BIN" "$CHECK_SH" --changed demo 2>&1)
RC=$?
AFTER=$(find "$WORK" -type f ! -path "$MARKS/*" | sort)
expect "summary unset: the check reports as before" 1 \
    "ok: bash skills/demo/scripts/pass_test.sh" "FAIL: bash skills/demo/scripts/fail_test.sh"
[ "$BEFORE" = "$AFTER" ] && pass "summary unset: no file is written" \
    || fail "summary unset: files appeared: $(comm -13 <(printf '%s\n' "$BEFORE") <(printf '%s\n' "$AFTER") | tr '\n' ' ')"

# -- A suite that skips itself (exit 87 with a SUITE-SKIPPED: line) ---------------
# skip_tree: skill demo with skip_test.sh, which skips itself, ok_test.sh,
# which passes and prints a DISABLED line, and bare_test.sh, which exits 87
# with no reason line. run_skips <CI>: the check on it with a suite summary and
# a step summary.
SKIP_CHANGED="skills/demo/scripts/skip_test.sh
skills/demo/scripts/ok_test.sh"
skip_tree() {
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    printf 'echo "SUITE-SKIPPED: no docker here"\nexit 87\n' > "$ROOT/skills/demo/scripts/skip_test.sh"
    printf 'echo "DISABLED case-a: #12 flaky"\nexit 0\n' > "$ROOT/skills/demo/scripts/ok_test.sh"
    rm -f "$SUMF" "$WORK/step-summary.md"
}
run_skips() {
    OUT=$(cd "$WORK" && CI="$1" CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" CHECK_SKILL_CHANGED="$SKIP_CHANGED" \
        SHIRABE_SUITE_SUMMARY="$SUMF" GITHUB_STEP_SUMMARY="$WORK/step-summary.md" \
        "$BASH_BIN" "$CHECK_SH" --changed demo 2>&1)
    RC=$?
    read_summary "$SUMF"
}
skip_tree
run_skips ""
if [ "$RC" = 0 ] && out_has "skip: bash skills/demo/scripts/skip_test.sh: no docker here (reported, not failed: CI is unset or empty)" \
    && out_has "ok: bash skills/demo/scripts/ok_test.sh" && out_has "    disabled case-a (#12)" \
    && [ "$SUM_LISTS" = "passed=ok_test.sh failed= self_skipped=skip_test.sh running= not_started=" ] \
    && grep -qF '| skills/demo/scripts/skip_test.sh | self-skipped |' "$WORK/step-summary.md" \
    && grep -qF '| skills/demo/scripts/ok_test.sh | passed | ' "$WORK/step-summary.md" \
    && grep -qE '^\| skills/demo/scripts/ok_test.sh \| passed \| [0-9]+ \| 1 \|$' "$WORK/step-summary.md" \
    && grep -qxF 'self-skipped: skills/demo/scripts/skip_test.sh: no docker here' "$WORK/step-summary.md"; then
    pass "self-skip: with CI empty a suite that skipped itself is a skip: line, self_skipped in the summary, a self-skipped row, and the check passes"
else
    fail "self-skip, CI empty: exit $RC, lists [$SUM_LISTS]"
    printf '%s\n' "$OUT" | sed 's/^/    /'
    sed 's/^/    /' "$WORK/step-summary.md" 2>/dev/null
fi
run_skips true
if [ "$RC" = 1 ] && out_has "skip: bash skills/demo/scripts/skip_test.sh: no docker here" \
    && out_has "FAIL: bash skills/demo/scripts/skip_test.sh skipped itself under CI, and no row of scripts/ci/declared-skips.tsv declares it for check-skill:demo" \
    && [ "$SUM_LISTS" = "passed=ok_test.sh failed=skip_test.sh self_skipped= running= not_started=" ]; then
    pass "self-skip: with CI=true an undeclared skip fails the check and is listed failed"
else
    fail "self-skip, CI=true: exit $RC, lists [$SUM_LISTS]"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
mkdir -p "$ROOT/scripts/ci"
printf 'check-skill:demo\tskills/demo/scripts/skip_test.sh\tno docker\tthe runner has no docker\ncheck-skill:demo\tskills/demo/scripts/ok_test.sh\tnever\tit used to skip\n' \
    > "$ROOT/scripts/ci/declared-skips.tsv"
run_skips true
if [ "$RC" = 0 ] && out_has "skip: bash skills/demo/scripts/skip_test.sh: no docker here (declared)" \
    && out_has "check-skill: stale declaration: check-skill:demo skills/demo/scripts/ok_test.sh" \
    && [ "$SUM_LISTS" = "passed=ok_test.sh failed= self_skipped=skip_test.sh running= not_started=" ] \
    && grep -qF '| skills/demo/scripts/skip_test.sh | self-skipped (declared) |' "$WORK/step-summary.md" \
    && grep -qxF 'stale declaration: check-skill:demo skills/demo/scripts/ok_test.sh' "$WORK/step-summary.md"; then
    pass "self-skip: with CI=true a declared skip reads self-skipped (declared) and passes, and a declared suite that ran is stale"
else
    fail "self-skip, declared: exit $RC, lists [$SUM_LISTS]"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
printf 'check-skill:demo\tskills/demo/scripts/skip_test.sh\tno docker\n' > "$ROOT/scripts/ci/declared-skips.tsv"
run_skips ""
if [ "$RC" = 2 ] && out_has "scripts/ci/declared-skips.tsv:1:" && ! out_has "started bash"; then
    pass "self-skip: a malformed declaration row exits 2 before any suite starts"
else
    fail "self-skip, malformed row: exit $RC"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
rm -f "$ROOT/scripts/ci/declared-skips.tsv"
printf 'echo "nothing said"\nexit 87\n' > "$ROOT/skills/demo/scripts/skip_test.sh"
run_skips ""
if [ "$RC" = 1 ] && out_has "FAIL: bash skills/demo/scripts/skip_test.sh" \
    && [ "$SUM_LISTS" = "passed=ok_test.sh failed=skip_test.sh self_skipped= running= not_started=" ]; then
    pass "self-skip: an exit 87 with no SUITE-SKIPPED: line fails"
else
    fail "self-skip, an 87 with no reason: exit $RC, lists [$SUM_LISTS]"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi

# -- The skill gate's parts and slices (SKILL_GATE_PART, SUITE_SLICE) -------------
# Six suites, each recording its name and the three variables as it saw them.
# check-skill.tsv makes heavy_test.sh cost as much as the other five together.
# none.sh doesn't exist: its shared row is only there so the fixture's skill
# opts in to a narrower selection.
SLICE_MARKS="$WORK/slice-marks"
export SLICE_MARKS
slice_tree() {
    local s
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    for s in heavy s1 s2 s3 s4 s5; do
        printf 'printf "%%s %%s|%%s|%%s\\n" %s "${SUITE_SLICE-unset}" "${SUITE_SLICE_COSTS-unset}" "${SKILL_GATE_PART-unset}" >> "$SLICE_MARKS"\n' \
            "$s" > "$ROOT/skills/demo/scripts/${s}_test.sh"
    done
    printf 'shared\tnone.sh\ncost\theavy_test.sh\t500\ncost\ts1_test.sh\t100\ncost\ts2_test.sh\t100\ncost\ts3_test.sh\t100\ncost\ts4_test.sh\t100\ncost\ts5_test.sh\t100\n' \
        > "$ROOT/skills/demo/check-skill.tsv"
    : > "$SLICE_MARKS"
}
# run_part <SKILL_GATE_PART> <SUITE_SLICE> [args...]: run_check with the two set
# (an empty value leaves the variable unset).
run_part() {
    local part=$1 slice=$2
    shift 2
    OUT=$(cd "$WORK" && unset SKILL_GATE_PART SUITE_SLICE SUITE_SLICE_COSTS \
        && { [ -z "$part" ] || export SKILL_GATE_PART="$part"; } \
        && { [ -z "$slice" ] || export SUITE_SLICE="$slice"; } \
        && CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" "$@" demo 2>&1)
    RC=$?
}
ran_suites() { sed 's/ .*//' "$SLICE_MARKS" | sort | tr '\n' ' ' | sed 's/ $//'; }

slice_tree
ALL_SEEN=""
for i in 1 2 3 4; do
    : > "$SLICE_MARKS"
    : > "$SHIRABE_LOG"
    run_part suites "$i/4"
    n=$(grep -c . "$SLICE_MARKS")
    expect "suites part, slice $i/4: passes and counts its share" 0 "check-skill: $n of 6 suites (slice $i/4)"
    ALL_SEEN="$ALL_SEEN $(ran_suites)"
    if out_has "eval shape" || grep -q '^call' "$SHIRABE_LOG"; then
        fail "  ... slice $i/4 ran a check outside step 4"
    fi
done
ALL_SEEN=$(printf '%s\n' $ALL_SEEN | sort | tr '\n' ' ' | sed 's/ $//')
if [ "$ALL_SEEN" = "heavy s1 s2 s3 s4 s5" ]; then
    pass "the four slices together run every suite exactly once"
else
    fail "the four slices ran [$ALL_SEEN], want each of the six suites once"
fi

slice_tree
run_part suites 1/2
if [ "$(ran_suites)" = "heavy" ]; then
    pass "unset SUITE_SLICE_COSTS balances on the skill's check-skill.tsv (heavy runs alone)"
else
    fail "slice 1/2 on check-skill.tsv ran [$(ran_suites)], want [heavy]"
fi
if grep -qv ' unset|unset|unset$' "$SLICE_MARKS"; then
    fail "a suite saw SUITE_SLICE, SUITE_SLICE_COSTS or SKILL_GATE_PART: $(cat "$SLICE_MARKS")"
else
    pass "  ... and no suite sees SUITE_SLICE, SUITE_SLICE_COSTS or SKILL_GATE_PART"
fi

slice_tree
run_part checks ""
expect "checks part: every step but 4 runs" 0 "ok: eval shape" "no case ran: demo:" "check-skill: demo passed"
if [ -s "$SLICE_MARKS" ] || out_has "started bash"; then
    fail "  ... but a suite ran: $(cat "$SLICE_MARKS")"
elif ! grep -q '^call' "$SHIRABE_LOG"; then
    fail "  ... but shirabe validate did not run"
else
    pass "  ... and no suite runs"
fi

slice_tree
run_part "" ""
expect "SKILL_GATE_PART unset: both parts run" 0 "ok: eval shape" "ok: bash skills/demo/scripts/heavy_test.sh"
if [ "$(ran_suites)" = "heavy s1 s2 s3 s4 s5" ] && ! out_has "suites (slice"; then
    pass "  ... every suite, unsliced"
else
    fail "  ... ran [$(ran_suites)]"
fi

for bad in all SUITES "suites checks"; do
    slice_tree
    run_part "$bad" ""
    expect "SKILL_GATE_PART [$bad] is a usage error" 2 "check-skill: SKILL_GATE_PART must be suites or checks (or unset)"
    [ -s "$SLICE_MARKS" ] && fail "  ... but a suite ran"
done

slice_tree
run_part "" 9/4
expect "a malformed SUITE_SLICE exits 2" 2 "cannot take slice 9/4"

slice_tree
run_part checks "" --list
if [ "$RC" = 0 ] && ! out_has "skills/demo/scripts/"; then
    pass "--list under the checks part lists no suite"
else
    fail "--list, checks part (rc=$RC): $OUT"
fi
run_part suites 1/2 --list
LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | tr '\n' ' ' | sed 's/ $//')
if [ "$RC" = 0 ] && [ "$LISTED" = "skills/demo/scripts/heavy_test.sh" ] && [ ! -s "$SLICE_MARKS" ]; then
    pass "--list lists the slice, running nothing"
else
    fail "--list, slice 1/2 (rc=$RC) listed [$LISTED]: $OUT"
fi

# An own-slice row: s5 takes slice 4 of 4 to itself, and slices 1 to 3 split
# the other five, each exactly once.
slice_tree
printf 'own-slice\ts5_test.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
run_part suites 4/4
if [ "$RC" = 0 ] && [ "$(ran_suites)" = "s5" ] && out_has "check-skill: 1 of 6 suites (slice 4/4)"; then
    pass "own-slice: the last slice runs the own-slice suite alone"
else
    fail "own-slice: slice 4/4 (rc=$RC) ran [$(ran_suites)]: $OUT"
fi
ALL_SEEN=""
for i in 1 2 3; do
    : > "$SLICE_MARKS"
    run_part suites "$i/4"
    [ "$RC" = 0 ] || fail "own-slice: slice $i/4 exited $RC: $OUT"
    ALL_SEEN="$ALL_SEEN $(ran_suites)"
done
ALL_SEEN=$(printf '%s\n' $ALL_SEEN | sort | tr '\n' ' ' | sed 's/ $//')
if [ "$ALL_SEEN" = "heavy s1 s2 s3 s4" ]; then
    pass "  ... and slices 1 to 3 run every other suite exactly once"
else
    fail "  ... slices 1 to 3 ran [$ALL_SEEN], want heavy s1 s2 s3 s4 once each"
fi

slice_tree
printf 'own-slice\tgone_test.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
run_part suites 1/4
expect "own-slice: a row naming no suite exits 2" 2 "names [gone_test.sh], which is not one of"
[ -s "$SLICE_MARKS" ] && fail "  ... but a suite ran"

# -- The two parts of a split check (--local-part) --------------------------------
# run_local <args...>: run_check with the CI variables unset.
run_local() { run_part "" "" "$@"; }
split_tree() {
    slice_tree
    printf 'own-slice\ts5_test.sh\nlocal-parts\t2\n' >> "$ROOT/skills/demo/check-skill.tsv"
    : > "$SHIRABE_LOG"
}

split_tree
run_local --local-part 1
FIRST=$(ran_suites)
expect "local part 1: about half of the suites, and it says what it left out" 0 \
    "check-skill: 1 of 6 suites (local part 1 of 2)" \
    "check-skill: demo passed, part 1 of 2 only. Not run: 5 other selected suites, the script cases and every other check; --local-part 2 runs them"
if [ "$FIRST" = heavy ] && ! out_has "eval shape" && ! out_has "no case ran" && ! grep -q '^call' "$SHIRABE_LOG"; then
    pass "  ... balanced on the cost rows, with no check outside step 4"
else
    fail "  ... ran [$FIRST], want heavy alone and no other check: $OUT"
fi
LAST=$(printf '%s\n' "$OUT" | sed -n '$p')
case "$LAST" in
    *"part 1 of 2 only"*) pass "  ... on its last line" ;;
    *) fail "  ... but the last line is [$LAST]" ;;
esac

split_tree
run_local --local-part 2
SECOND=$(ran_suites)
expect "local part 2: the other suites and every other check" 0 \
    "check-skill: 5 of 6 suites (local part 2 of 2)" "ok: eval shape" "no case ran: demo:" "ok: mktemp guards" \
    "check-skill: demo passed, part 2 of 2 only. Not run: 1 other selected suites; --local-part 1 runs them"
if [ "$SECOND" = "s1 s2 s3 s4 s5" ] && grep -q '^call' "$SHIRABE_LOG"; then
    pass "  ... the own-slice suite among them, beside its half and not in place of it"
else
    fail "  ... ran [$SECOND], want s1 to s5"
fi

# A suite nobody has listed anywhere, with no cost row, lands in one part.
split_tree
cp "$ROOT/skills/demo/scripts/s1_test.sh" "$ROOT/skills/demo/scripts/new_test.sh"
BOTH=""
for i in 1 2; do
    run_local --list --local-part "$i"
    [ "$RC" = 0 ] || fail "a new suite: --list --local-part $i exited $RC: $OUT"
    BOTH="$BOTH$(printf '%s\n' "$OUT" | grep -E '^(skills/|script case: )')
"
done
run_local --list
WHOLE=$(printf '%s\n' "$OUT" | grep -E '^(skills/|script case: )' | sort)
if [ "$(printf '%s' "$BOTH" | sort)" = "$WHOLE" ] && [ "$(printf '%s' "$BOTH" | grep -c '/new_test.sh$')" = 1 ]; then
    pass "a new suite lands in exactly one part, and the two lists together are the undivided one"
else
    fail "a new suite: the parts list [$(printf '%s' "$BOTH" | tr '\n' ' ')], the whole [$(printf '%s' "$WHOLE" | tr '\n' ' ')]"
fi
[ -s "$SLICE_MARKS" ] && fail "  ... but --list ran a suite"

# Selections with one suite, or with the own-slice suite alone: a part with
# nothing to run passes, and the suite runs once.
for only in s2 s5; do
    split_tree
    for i in 1 2; do
        OUT=$(cd "$WORK" && unset SKILL_GATE_PART SUITE_SLICE SUITE_SLICE_COSTS \
            && CHECK_SKILL_CHANGED="skills/demo/scripts/${only}_test.sh" CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" \
                "$BASH_BIN" "$CHECK_SH" --changed --local-part "$i" demo 2>&1)
        RC=$?
        expect "a change to $only alone, local part $i passes" 0 "part $i of 2 only"
    done
    if [ "$(ran_suites)" = "$only" ]; then
        pass "  ... and the two parts run $only once"
    else
        fail "  ... the two parts ran [$(ran_suites)], want $only once"
    fi
done

# A failure in a part still fails, and the last line still says it's a part.
split_tree
printf 'echo "FAIL: broken"; exit 1\n' > "$ROOT/skills/demo/scripts/heavy_test.sh"
run_local --local-part 1
expect "a failed suite fails its part" 1 "check-skill: demo failed:" "check-skill: demo failed, part 1 of 2 only."

# A skill that isn't split: part 1 is the whole check, part 2 is refused.
slice_tree
run_local --local-part 1
expect "no local-parts row: part 1 is the whole check" 0 "ok: eval shape" "check-skill: demo passed (the whole check: demo's isn't split into parts)"
if [ "$(ran_suites)" = "heavy s1 s2 s3 s4 s5" ]; then pass "  ... with every suite"; else fail "  ... ran [$(ran_suites)]"; fi
slice_tree
run_local --local-part 2
expect "no local-parts row: part 2 is refused" 2 "demo's check isn't split"
[ -s "$SLICE_MARKS" ] && fail "  ... but a suite ran"

for bad in 3 "2\nlocal-parts\t2"; do
    slice_tree
    printf "local-parts\\t$bad\\n" >> "$ROOT/skills/demo/check-skill.tsv"
    run_local --local-part 1
    expect "a local-parts row of [$bad] is refused" 2 "at most one local-parts row, and it says 2"
done
split_tree
run_local --local-part 3
expect "--local-part takes 1 or 2 alone, and the usage says one part isn't the check" 2 "usage:" "doesn't check the skill: run both"
run_local --local-part
expect "--local-part without a value is a usage error" 2 "usage:"
run_part suites "" --local-part 1
expect "--local-part with SKILL_GATE_PART is refused" 2 "can't be combined"
run_part "" 1/2 --local-part 1
expect "--local-part with SUITE_SLICE is refused" 2 "can't be combined"
[ -s "$SLICE_MARKS" ] && fail "  ... but a suite ran"

# The real coordinate skill, sliced as the skill gate slices it (the slice
# count from check-skill-gate.yml): the takeover load suite raises the host's
# load to 25 or more, and an engine suite driving a run through land can then
# run past land-check.sh's 30 seconds. Its slice lists no other coordinate
# suite, and the slices together list every suite exactly once.
LOAD_SUITE=skills/coordinate/scripts/coordinate-takeover-load_engine_test.sh
GATE_N=$(sed -n 's/^ *SUITE_SLICE: \${{ matrix\.slice }}\/\([0-9][0-9]*\)$/\1/p' \
    "$REPO_ROOT/.github/workflows/check-skill-gate.yml" | head -n 1)
if [ -z "$GATE_N" ]; then
    fail "coordinate own slice: no SUITE_SLICE line in check-skill-gate.yml to read the slice count from"
else
    GATE_ALL=""
    LOAD_SLICES=""
    i=1
    while [ "$i" -le "$GATE_N" ]; do
        OUT=$(cd "$REPO_ROOT" && PATH="$STUBS:$PATH" SUITE_SLICE="$i/$GATE_N" SKILL_GATE_PART=suites \
            "$BASH_BIN" "$CHECK_SH" --list coordinate 2>&1)
        RC=$?
        LISTED=$(printf '%s\n' "$OUT" | grep '^skills/' | sort)
        [ "$RC" = 0 ] || fail "coordinate own slice: slice $i/$GATE_N --list exited $RC"
        if grep -qxF -- "$LOAD_SUITE" <<<"$LISTED"; then
            LOAD_SLICES="$LOAD_SLICES $i"
            if [ "$LISTED" != "$LOAD_SUITE" ]; then
                fail "coordinate own slice: slice $i/$GATE_N holds the load suite beside: $(printf '%s\n' "$LISTED" | grep -vxF "$LOAD_SUITE" | tr '\n' ' ')"
            fi
        fi
        GATE_ALL="$GATE_ALL $(printf '%s\n' "$LISTED" | tr '\n' ' ')"
        i=$((i + 1))
    done
    if [ "$LOAD_SLICES" = " $GATE_N" ]; then
        pass "coordinate own slice: the load suite is alone on slice $GATE_N of $GATE_N"
    else
        fail "coordinate own slice: the load suite is on slice(s) [$LOAD_SLICES], want $GATE_N alone"
    fi
    GATE_ALL=$(printf '%s\n' $GATE_ALL | sort | tr '\n' ' ' | sed 's/ $//')
    if [ "$GATE_ALL" = "$COORD_ALL" ]; then
        pass "  ... and the $GATE_N slices list every coordinate suite exactly once"
    else
        fail "  ... the $GATE_N slices do not list every coordinate suite exactly once; missing or repeated: $(printf '%s\n' $GATE_ALL $COORD_ALL | sort | uniq -u | tr '\n' ' ')$(printf '%s\n' $GATE_ALL | sort | uniq -d | tr '\n' ' ')"
    fi
fi

# -- Suites that run alone, and the figures of a pass (shirabe#3754) ---------------
# Every suite notes its start and its end. `timed` has an alone row and a cost
# between the others', so suites come before and after it.
ALONE_LOG="$WORK/alone-log"
export ALONE_LOG
alone_tree() {
    local s
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    for s in a b c d timed; do
        printf 'echo "start %s" >> "$ALONE_LOG"\nsleep 1\necho "end %s" >> "$ALONE_LOG"\n' "$s" "$s" \
            > "$ROOT/skills/demo/scripts/${s}_test.sh"
    done
    printf 'cost\ta_test.sh\t50\ncost\tb_test.sh\t40\ncost\ttimed_test.sh\t30\ncost\tc_test.sh\t20\ncost\td_test.sh\t10\n' \
        > "$ROOT/skills/demo/check-skill.tsv"
    : > "$ALONE_LOG"
}
# overlaps: `timed`, when it ran beside another suite, and `others`, when two
# others ran beside each other.
overlaps() {
    awk '$1 == "end" { delete on[$2]; next }
         { for (o in on) f[($2 == "timed" || o == "timed") ? "timed" : "others"] = 1; on[$2] = 1 }
         END { print (f["timed"] ? "timed " : "") (f["others"] ? "others" : "") }' "$ALONE_LOG"
}
alone_tree
export CHECK_SKILL_JOBS=3
run_check
expect "without an alone row every suite passes" 0 "ok: bash skills/demo/scripts/timed_test.sh"
[ "$(overlaps)" = "timed others" ] && pass "  ... and the suites run beside each other" \
    || fail "  ... the suites run beside each other: $(tr '\n' ',' < "$ALONE_LOG")"
printf 'alone\ttimed_test.sh\nalone\ta_test.sh\n' >> "$ROOT/skills/demo/check-skill.tsv"
# alone_run <what> <the log's first lines> <SUITE_SLICE> [args...]: those lines
# reach to the end of the last suite with an alone row.
alone_run() {
    local what=$1 want=$2 slice=$3
    shift 3
    : > "$ALONE_LOG"
    run_part "" "$slice" "$@"
    expect "$what: the suites pass" 0
    case "$(tr '\n' ',' < "$ALONE_LOG")" in
        "$want"*) pass "  ... and the marked one runs beside no other" ;;
        *) fail "  ... the log begins [$(tr '\n' ',' < "$ALONE_LOG")], want [$want]" ;;
    esac
}
alone_run "alone rows" "start a,end a,start b,end b,start timed,end timed," ""
[ "$(overlaps)" = others ] && pass "  ... with the last two beside each other" \
    || fail "  ... with the last two beside each other: $(tr '\n' ',' < "$ALONE_LOG")"
# The balance puts a, c and d in one half, b and timed in the other.
alone_run "an alone row, in the first slice" "start a,end a," 1/2
alone_run "an alone row, in the last slice" "start b,end b,start timed,end timed," 2/2
printf 'local-parts\t2\n' >> "$ROOT/skills/demo/check-skill.tsv"
alone_run "an alone row, in the first local part" "start a,end a," "" --local-part 1
alone_run "an alone row, in the last local part" "start b,end b,start timed,end timed," "" --local-part 2
unset CHECK_SKILL_JOBS

# The row opts nothing in to the narrower selection, and names a suite.
alone_tree
printf 'alone\ttimed_test.sh\n' > "$ROOT/skills/demo/check-skill.tsv"
run_check
expect "an alone row by itself is accepted" 0 "check-skill: demo passed"
for row in 'alone\tgone_test.sh' 'alone\ttimed.sh' 'alone\t../timed_test.sh' 'alone\t' 'alone'; do
    alone_tree
    printf "$row\n" >> "$ROOT/skills/demo/check-skill.tsv"
    run_check
    expect "the row [$row] is refused" 2 "check-skill: an alone row of check-skill.tsv names [" \
        "which is not one of skills/demo's suites"
    [ -s "$ALONE_LOG" ] && fail "  ... but a suite ran"
done
run_part "" 1/2 --list
expect "  ... in a slice too, and when only listing" 2 "an alone row of check-skill.tsv names ["

# A passing suite's and a passing case's `figure: ` lines are shown.
new_tree
mkdir -p "$ROOT/skills/demo/scripts" "$ROOT/scripts/cases"
printf 'echo hidden\necho "figure: best 12 ms"\necho "not a figure: 3"\n' > "$ROOT/skills/demo/scripts/timed_test.sh"
printf '#!/bin/sh\necho hidden\necho "figure: ratio 0.5"\n' > "$ROOT/scripts/cases/timed.sh"
printf '#!/bin/sh\nexit 1\n' > "$ROOT/scripts/cases/bad.sh"
chmod +x "$ROOT/scripts/cases/timed.sh" "$ROOT/scripts/cases/bad.sh"
write_evals '{"skill_name": "demo", "evals": [{"name": "timed-case", "grader": "script", "handoff": "demo", "run": "scripts/cases/timed.sh", "alone": true}]}'
track_tree
run_check
expect "a pass prints the figures of its suites and its cases" 0 \
    "ok: bash skills/demo/scripts/timed_test.sh
    figure: best 12 ms" \
    "ok: script cases (1 of 1 passed)
    demo timed-case
      figure: ratio 0.5"
if out_has hidden || out_has "not a figure"; then
    fail "  ... and nothing else of their output: $OUT"
else
    pass "  ... and nothing else of their output"
fi
write_evals '{"skill_name": "demo", "evals": [{"name": "timed-case", "grader": "script", "handoff": "demo", "run": "scripts/cases/timed.sh"}, {"name": "bad", "grader": "script", "handoff": "demo", "run": "scripts/cases/bad.sh"}]}'
run_check
expect "a passing case's figures are shown beside another's failure" 1 "FAIL: script case: demo bad" \
    "    demo timed-case
      figure: ratio 0.5"

# -- What a suite starts with, and the runner it starts through -------------------
# A suite is a background job of the check, and a bash without job control
# starts one with SIGINT and SIGQUIT ignored; bash 3.2 and 5.3 hand the
# ignores on to what the job starts. The check starts each suite through the
# suite runner library's suite_run_direct, which gives both back. The suite
# signals a `sleep` it started under `set -m` (which hands the child the
# suite's own dispositions) and records how it ended: 130 and 131 are a child
# killed by SIGINT and by SIGQUIT, `ignored` one the signal left running.
SIGNAL_MARKS="$WORK/signal-marks"
export SIGNAL_MARKS
signal_tree() {
    new_tree
    mkdir -p "$ROOT/skills/demo/scripts"
    cat > "$ROOT/skills/demo/scripts/starts_test.sh" <<'EOF'
ulimit -c 0 2>/dev/null
sent() {
    local p i=0
    set -m
    sleep 30 &
    p=$!
    set +m
    while [ $i -lt 50 ]; do
        case "$(ps -o comm= -p "$p" 2>/dev/null)" in *sleep*) break ;; esac
        sleep 0.1
        i=$((i + 1))
    done
    kill -"$1" "$p"
    i=0
    while kill -0 "$p" 2>/dev/null && [ $i -lt 15 ]; do sleep 0.1; i=$((i + 1)); done
    if kill -0 "$p" 2>/dev/null; then
        kill -KILL "$p"
        wait "$p" 2>/dev/null
        echo "$2=ignored" >> "$SIGNAL_MARKS"
    else
        wait "$p" 2>/dev/null
        echo "$2=$?" >> "$SIGNAL_MARKS"
    fi
}
sent INT int
sent QUIT quit
echo "args=$*" >> "$SIGNAL_MARKS"
EOF
    : > "$SIGNAL_MARKS"
}
signal_tree
run_check
GOT=$(tr '\n' ' ' < "$SIGNAL_MARKS" | sed 's/ $//')
if [ "$RC" = 0 ] && [ "$GOT" = "int=130 quit=131 args=" ]; then
    pass "a suite starts with SIGINT and SIGQUIT at their defaults (a child sent each exits 130 and 131)"
else
    fail "a suite's signals (rc=$RC): got [$GOT], want [int=130 quit=131 args=]"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
# The same suite started the way the check started suites before, from a
# plain background subshell, where this bash hands the ignores on: the case
# above is what fails without suite_run_direct. A bash that does not hand
# them on (5.2) shows nothing here, and the case says so.
: > "$SIGNAL_MARKS"
( "$BASH_BIN" "$ROOT/skills/demo/scripts/starts_test.sh" </dev/null >/dev/null 2>&1 ) &
wait "$!"
GOT=$(tr '\n' ' ' < "$SIGNAL_MARKS" | sed 's/ $//')
case "$GOT" in
    "int=ignored quit=ignored args=")
        pass "  ... and started from a plain background subshell the same suite has both ignored, on this bash" ;;
    "int=130 quit=131 args=")
        pass "  ... (this bash does not hand a background job's ignores on, so the plain start shows no difference here)" ;;
    *) fail "the plain background start: got [$GOT]" ;;
esac

# On such a bash the run above can't tell the two starts apart, so the launch
# itself is read too: the one line that starts a suite goes through
# suite_run_direct, and no line starts one with a bare `bash "${suites[...`.
if grep -Eq '^[[:space:]]*suite_run_direct bash .*"\$\{suites\[\$i\]\}"' "$CHECK_SH" \
    && ! grep -Eq '^[[:space:]]*bash "\$\{suites\[' "$CHECK_SH"; then
    pass "check-skill.sh starts a suite through suite_run_direct, and nowhere with a bare bash"
else
    fail "check-skill.sh's launch line does not go through suite_run_direct"
fi

# A skill's row of scripts/ci/skill-paths.tsv may name the runner its suites
# start through. The stand-in runner records its arguments and runs the suite.
runner_table() { # runner_table <runner field>
    signal_tree
    mkdir -p "$ROOT/scripts/ci"
    cat > "$ROOT/scripts/wrap.sh" <<'EOF'
echo "wrap $*" >> "$SIGNAL_MARKS"
for last in "$@"; do :; done
exec bash "$last" via-wrap
EOF
    printf '# skill\trunner\tjobs\tpaths\nother\tscripts/nope.sh\tw/j\tskills/other/**\ndemo\t%s\tw/j\tskills/demo/**\n' "$1" \
        > "$ROOT/scripts/ci/skill-paths.tsv"
}
runner_table "scripts/wrap.sh --suite"
run_check
if [ "$RC" = 0 ] && grep -qxF "wrap --suite skills/demo/scripts/starts_test.sh" "$SIGNAL_MARKS" \
    && grep -qxF "args=via-wrap" "$SIGNAL_MARKS" && grep -qxF "int=130" "$SIGNAL_MARKS" \
    && out_has "check-skill: each suite starts through bash scripts/wrap.sh --suite" \
    && out_has "ok: bash skills/demo/scripts/starts_test.sh"; then
    pass "a runner on the skill's row: each suite starts as bash <runner> <suite>, signals at their defaults"
else
    fail "a runner on the skill's row (rc=$RC): $(tr '\n' ' ' < "$SIGNAL_MARKS")"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
runner_table "-"
run_check
if [ "$RC" = 0 ] && grep -qxF "args=" "$SIGNAL_MARKS" && ! grep -q '^wrap' "$SIGNAL_MARKS" \
    && ! out_has "each suite starts through"; then
    pass "a row whose runner is - starts each suite with bash"
else
    fail "a - runner (rc=$RC): $(tr '\n' ' ' < "$SIGNAL_MARKS")"
fi
runner_table "scripts/missing.sh"
run_check
expect "a runner that is not a file is refused before any suite starts" 2 \
    "the runner of demo, scripts/missing.sh, is not a file"
[ ! -s "$SIGNAL_MARKS" ] || fail "  ... but a suite ran"
for bad in '/bin/echo' '../wrap.sh' 'scripts/wrap.sh;id' '-c id'; do
    runner_table "$bad"
    run_check
    if [ "$RC" = 2 ] && [ ! -s "$SIGNAL_MARKS" ] && out_has "the runner of demo"; then
        pass "a runner [$bad] is refused before any suite starts"
    else
        fail "a runner [$bad] (rc=$RC): $OUT"
    fi
done
runner_table "scripts/missing.sh"
OUT=$(cd "$WORK" && SKILL_GATE_PART=checks CHECK_SKILL_ROOT="$ROOT" PATH="$STUBS:$PATH" "$BASH_BIN" "$CHECK_SH" demo 2>&1)
RC=$?
expect "the checks part starts no suite, so it reads no runner" 0 "check-skill: demo passed"

# -- coordinate's runner, one suite at a time (run-tests.sh --suite) ---------------
# The coordinate row names skills/coordinate/scripts/run-tests.sh --suite, so
# the check starts each coordinate suite in the environment that runner gives
# a whole run: a PATH of declared tools with gh and koto shadowed and the
# GitHub tokens unset, the real koto for an *_engine_test.sh, and a suite
# that skips or prints "command not found" failed. A copy of the runner in a
# throwaway tree runs stand-in suites that record what they were handed.
RT="$WORK/run-tests-tree"
RT_DIR="$RT/skills/coordinate/scripts"
RT_MARKS="$WORK/run-tests-marks"
export RT_MARKS
mkdir -p "$RT_DIR" "$RT/scripts/lib" "$WORK/rt-koto"
cp "$SCRIPT_DIR/../skills/coordinate/scripts/run-tests.sh" "$RT_DIR/run-tests.sh"
cp "$SCRIPT_DIR/lib/suite-run.sh" "$SCRIPT_DIR/lib/suite-slice.sh" "$SCRIPT_DIR/lib/suite-skip.sh" "$RT/scripts/lib/"
printf '#schema\tskill-requires/v1\nkoto\tnext\t-\talways\ngh\t-\t-\talways\n' > "$RT/skills/coordinate/requires.tsv"
printf '#!/bin/sh\necho real-koto\n' > "$WORK/rt-koto/koto"
chmod +x "$WORK/rt-koto/koto"
# gh=<n> is the exit the gh on the suite's PATH refuses with, read from that
# file and not by calling it: the gh guard fails a suite that calls it
# (scripts/lib/suite-run_test.sh has that case).
rt_suite() { # rt_suite <name> <last lines>
    {
        printf 'g=none; while read -r w n; do [ "$w" != exit ] || g=$n; done < "$(command -v gh)"\nk=$(koto 2>/dev/null); kr=$?\n'
        printf 'echo "%s tokens=${GH_TOKEN-unset}/${GITHUB_TOKEN-unset}/${GH_ENTERPRISE_TOKEN-unset} gh=$g koto=$kr:$k slice=${SUITE_SLICE-unset}" >> "$RT_MARKS"\n' "$1"
        printf '%s\n' "$2"
    } > "$RT_DIR/$1"
}
rt_suite env_test.sh 'echo "env: 1 passed, 0 failed"'
rt_suite env_engine_test.sh 'echo "engine: 1 passed, 0 failed"'
rt_suite skips_test.sh 'echo "SUITE-SKIPPED: jq is not installed"; exit 87'
rt_suite missing_test.sh 'echo "line 3: nosuchtool: command not found"'
rt_suite fails_test.sh 'exit 3'
# run_rt <args...>: the copied runner, with tokens set, a koto on PATH and a
# slice in the environment, all of which a suite must not see.
# RT_CI is the run's CI variable: `true` as a hosted run has it, empty for a
# developer's host.
RT_CI=true
run_rt() {
    : > "$RT_MARKS"
    OUT=$(cd "$RT" && GH_TOKEN=t1 GITHUB_TOKEN=t2 GH_ENTERPRISE_TOKEN=t3 SUITE_SLICE=2/2 CI="$RT_CI" \
        PATH="$WORK/rt-koto:$PATH" "$BASH_BIN" skills/coordinate/scripts/run-tests.sh "$@" 2>&1)
    RC=$?
}
run_rt --suite skills/coordinate/scripts/env_test.sh
if [ "$RC" = 0 ] && [ "$(cat "$RT_MARKS")" = "env_test.sh tokens=unset/unset/unset gh=97 koto=97: slice=unset" ] \
    && out_has "run-tests: 1 suites"; then
    pass "run-tests.sh --suite: an offline suite runs alone, tokens unset, gh and koto shadowed, unsliced"
else
    fail "run-tests.sh --suite, offline (rc=$RC): $(cat "$RT_MARKS")"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
run_rt --suite "$RT_DIR/env_engine_test.sh"
if [ "$RC" = 0 ] && [ "$(cat "$RT_MARKS")" = "env_engine_test.sh tokens=unset/unset/unset gh=97 koto=0:real-koto slice=unset" ]; then
    pass "run-tests.sh --suite: an engine suite gets the real koto, by its name, and gh still shadowed"
else
    fail "run-tests.sh --suite, engine (rc=$RC): $(cat "$RT_MARKS")"
    printf '%s\n' "$OUT" | sed 's/^/    /'
fi
# --suite judges no skip: it passes the suite's own SUITE-SKIPPED: line and
# exit 87 up to check-skill.sh, which has the scope, in CI and out of it.
for RT_CI in true ""; do
    run_rt --suite skills/coordinate/scripts/skips_test.sh
    if [ "$RC" = 87 ] && [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "SUITE-SKIPPED: jq is not installed" ] \
        && out_has "run-tests: skips_test.sh skipped itself: jq is not installed" \
        && ! out_has "::error title=skips_test.sh::"; then
        pass "run-tests.sh --suite, CI='$RT_CI': a suite that skipped itself is passed up as exit 87 with its reason"
    else
        fail "run-tests.sh --suite, a self-skip with CI='$RT_CI' (rc=$RC): $OUT"
    fi
done
RT_CI=""
# An exit 87 with no SUITE-SKIPPED: line is a failure, never a skip.
rt_suite noreason_test.sh 'exit 87'
run_rt --suite skills/coordinate/scripts/noreason_test.sh
if [ "$RC" = 1 ] && out_has "::error title=noreason_test.sh::noreason_test.sh exited 87; it exited 87 with no SUITE-SKIPPED: line"; then
    pass "run-tests.sh --suite: an exit 87 with no reason line fails"
else
    fail "run-tests.sh --suite, an 87 with no reason (rc=$RC): $OUT"
fi
rm -f "$RT_DIR/noreason_test.sh"
run_rt --suite skills/coordinate/scripts/missing_test.sh
if [ "$RC" = 1 ] && out_has "::error title=missing_test.sh::"; then
    pass "  ... while a suite whose output holds the shell's missing-command phrase still fails there"
else
    fail "run-tests.sh --suite, the shell's missing-command phrase outside CI (rc=$RC): $OUT"
fi
mkdir -p "$WORK/rt-whole/skills/coordinate/scripts" "$WORK/rt-whole/scripts"
cp "$RT_DIR/run-tests.sh" "$RT_DIR/skips_test.sh" "$WORK/rt-whole/skills/coordinate/scripts/"
cp "$RT/skills/coordinate/requires.tsv" "$WORK/rt-whole/skills/coordinate/"
cp -R "$RT/scripts/lib" "$WORK/rt-whole/scripts/"
# run_whole <CI>: the whole run of the copy, which holds only skips_test.sh.
run_whole() {
    OUT=$(cd "$WORK/rt-whole" && CI="$1" PATH="$WORK/rt-koto:$PATH" "$BASH_BIN" skills/coordinate/scripts/run-tests.sh 2>&1)
    RC=$?
}
run_whole ""
if [ "$RC" = 0 ] && out_has "run-tests: skips_test.sh skipped itself (reported, not failed: CI is unset or empty)" \
    && out_has "| skips_test.sh | self-skipped |" && ! out_has "::error title=skips_test.sh::"; then
    pass "run-tests.sh, a whole run outside CI: an undeclared self-skip is reported and not failed"
else
    fail "run-tests.sh, a whole run outside CI with a self-skip (rc=$RC): $OUT"
fi
run_whole true
if [ "$RC" = 1 ] && out_has "::error title=skips_test.sh::skips_test.sh skipped itself under CI with no declaration" \
    && out_has "run-tests: failed: skips_test.sh"; then
    pass "run-tests.sh, a whole run with CI=true: an undeclared self-skip fails"
else
    fail "run-tests.sh, a whole run in CI with an undeclared self-skip (rc=$RC): $OUT"
fi
mkdir -p "$WORK/rt-whole/scripts/ci"
printf '# declared\ncheck-skill:coordinate\tskills/coordinate/scripts/skips_test.sh\tjq is not\ttest row\n' \
    > "$WORK/rt-whole/scripts/ci/declared-skips.tsv"
run_whole true
if [ "$RC" = 0 ] && out_has "| skips_test.sh | self-skipped (declared) |" && ! out_has "::error title=skips_test.sh::"; then
    pass "run-tests.sh, a whole run with CI=true: a declared self-skip reads self-skipped (declared) and passes"
else
    fail "run-tests.sh, a whole run in CI with a declared self-skip (rc=$RC): $OUT"
fi
printf 'check-skill:coordinate\tskills/coordinate/scripts/skips_test.sh\t\tno reason\n' \
    > "$WORK/rt-whole/scripts/ci/declared-skips.tsv"
run_whole ""
if [ "$RC" = 2 ] && out_has "scripts/ci/declared-skips.tsv:1:" && ! out_has "::group::skips_test.sh"; then
    pass "run-tests.sh: a malformed declaration row exits 2, naming the row, before any suite runs"
else
    fail "run-tests.sh, a malformed declaration (rc=$RC): $OUT"
fi
rm -rf "$WORK/rt-whole/scripts/ci"
RT_CI=true
# getent is on the restricted PATH where the host has one: unit-removed.sh
# reads a group-writable file as writable by others without it, which fails
# its suite on a host whose umask is 0002.
if command -v getent >/dev/null 2>&1; then
    rt_suite getent_test.sh 'command -v getent >/dev/null && echo "getent=found" >> "$RT_MARKS"'
    run_rt --suite skills/coordinate/scripts/getent_test.sh
    if [ "$RC" = 0 ] && grep -qxF "getent=found" "$RT_MARKS"; then
        pass "run-tests.sh --suite: the restricted PATH holds getent on a host that has it"
    else
        fail "run-tests.sh --suite, getent (rc=$RC): $(cat "$RT_MARKS")"
    fi
    rm -f "$RT_DIR/getent_test.sh"
else
    pass "run-tests.sh --suite: (this host has no getent, so there is none to put on the restricted PATH)"
fi
run_rt --suite skills/coordinate/scripts/missing_test.sh
if [ "$RC" = 1 ] && out_has "::error title=missing_test.sh::"; then
    pass "run-tests.sh --suite: a suite whose output holds the shell's missing-command phrase fails"
else
    fail "run-tests.sh --suite, the shell's missing-command phrase (rc=$RC): $OUT"
fi
run_rt --suite skills/coordinate/scripts/fails_test.sh
if [ "$RC" = 1 ] && out_has "run-tests: failed: fails_test.sh"; then
    pass "run-tests.sh --suite: a failing suite exits 1, named"
else
    fail "run-tests.sh --suite, a failure (rc=$RC): $OUT"
fi
printf 'echo "elsewhere" >> "$RT_MARKS"\n' > "$RT/scripts/lib/other_test.sh"
printf 'echo "not a suite" >> "$RT_MARKS"\n' > "$RT_DIR/helper.sh"
for args in "--suite scripts/lib/other_test.sh" "--suite skills/coordinate/scripts/helper.sh" \
    "--suite skills/coordinate/scripts/gone_test.sh" "--suite" \
    "--engine --suite skills/coordinate/scripts/env_test.sh" "--suite skills/coordinate/scripts/env_test.sh --list"; do
    # Word splitting is the point: each entry is an argument list.
    # shellcheck disable=SC2086
    run_rt $args
    if [ "$RC" = 2 ] && [ ! -s "$RT_MARKS" ]; then
        pass "run-tests.sh [$args] is refused (exit 2) and runs nothing"
    else
        fail "run-tests.sh [$args] (rc=$RC): $OUT; ran: $(cat "$RT_MARKS")"
    fi
done
# The real table's coordinate row names that runner, and work-on's the list
# runner, so the cases above are what the gate runs those skills' suites by.
TABLE="$SCRIPT_DIR/ci/skill-paths.tsv"
if [ "$(awk -F'\t' '$1 == "coordinate" { print $2 }' "$TABLE")" = "skills/coordinate/scripts/run-tests.sh --suite" ] \
    && [ "$(awk -F'\t' '$1 == "work-on" { print $2 }' "$TABLE")" = "scripts/run-suites.sh" ]; then
    pass "scripts/ci/skill-paths.tsv starts coordinate's suites through run-tests.sh --suite and work-on's through run-suites.sh"
else
    fail "scripts/ci/skill-paths.tsv does not name the two runners"
fi

echo ""
echo "check-skill_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
