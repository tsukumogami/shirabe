#!/usr/bin/env bash
# check-whole-suite-skip_test.sh -- scripts/check-whole-suite-skip.sh.
#
# The repository passes. Each rule has a fixture it refuses, so dropping any
# one rule fails a case here: a SKIP print followed by exit 0 (on one line,
# on the next line, and through a bare exit) in a suite and in a test
# library; a literal exit 87 and a printed SUITE-SKIPPED line, in a .sh and in
# a .py; suite_skip inside ( ), $( ) and a pipeline; suite_skip in a file that
# sources neither helper; a whole-class Python skip without the shim; and a
# list entry, in scripts/ci/ and in scripts/bash-floor/, whose skipping step is
# not last, directly or through a test library it sources; and a DISABLED
# line printed by hand (echo, a printf format or argument, a line after a
# newline in a format, one sent to stderr, a cat heredoc to stdout).
#
# Rule 7 passes the helper itself, a case_disabled call, a fixture heredoc or
# print written to a file, and DISABLED text in a comment, in an assertion's
# quoted text, or not at the start of the printed line.
#
# And what it passes: a migrated suite; a per-case SKIP followed by more
# cases; a rest-of-suite SKIP that ends with the real result; the old pattern
# inside a heredoc, a comment or a quoted string; a SKIP print in a script
# that is not a suite; the allowlisted helper; a Python class skip that ends
# through suite_skip.main(); and a list chain whose skipping step is last.
# A missing path is 2.
#
# Usage: bash scripts/check-whole-suite-skip_test.sh
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-whole-suite-skip.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/check-whole-suite-skip-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */check-whole-suite-skip-test.*) rm -rf "$T" ;; esac'
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

NL=$'\n'
SRC='. "$(dirname "$0")/../scripts/lib/suite-skip.sh" || exit 1'
N=0
# root: a fresh fixture tree, its path in R.
root() { N=$((N + 1)); R="$T/r$N"; mkdir -p "$R"; }
# put <path under R> <text>: a file holding the text, each <NL> a newline.
put() { mkdir -p "$(dirname "$R/$1")"; printf '%s\n' "${2//<NL>/$NL}" > "$R/$1"; }

# refused <name> <path under R> <expected text>: the check exits 1 on the
# path and prints the text.
refused() {
    local out rc
    out=$(bash "$CHECK" --root "$R" "$R/$2" 2>&1); rc=$?
    case "$rc:$out" in
        1:*"$3"*) ok "$1" ;;
        *) bad "$1" "rc=$rc, wanted 1 and \"$3\": $out" ;;
    esac
}
# passed <name> <path under R>: the check exits 0 on the path, quietly.
passed() {
    local out rc
    out=$(bash "$CHECK" --root "$R" "$R/$2" 2>&1); rc=$?
    if [ "$rc" -eq 0 ] && [ -z "$out" ]; then ok "$1"
    else bad "$1" "rc=$rc, wanted 0 and no output: $out"; fi
}

echo "== the repository =="
out=$(bash "$CHECK" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then ok "the repository's suites, libraries and lists pass"
else bad "the repository's suites, libraries and lists pass" "rc=$rc: $out"; fi

echo "== rule 1: a SKIP print, then exit 0 =="
root; put a/x_test.sh 'command -v jq >/dev/null || { echo "SKIP: no jq"; exit 0; }'
refused "a SKIP print and exit 0 in one brace group" a/x_test.sh "a/x_test.sh:1: a SKIP print followed by exit 0"
root; put a/x_test.sh "if true; then<NL>    echo 'SKIP: no jq'<NL>    exit 0<NL>fi"
refused "a SKIP print with exit 0 on the next line" a/x_test.sh "a/x_test.sh:2: a SKIP print"
root; put a/x_test.sh 'printf "%s skipped\n" "$0"; exit'
refused "a skipped print and a bare exit" a/x_test.sh "a/x_test.sh:1: a SKIP print"
root; put a/testdata/lib.sh 'need() { command -v "$1" >/dev/null || { echo "SKIP: $1"; exit 0; }; }'
refused "the old pattern in a test library" a/testdata/lib.sh "a/testdata/lib.sh:1: a SKIP print"
root; put scripts/ci/pinned-koto.sh 'echo "SKIP: wrong version"; exit 0'
refused "the old pattern in a version wrapper" scripts/ci/pinned-koto.sh "a SKIP print"

echo "== rule 2: the skip code or line by hand =="
root; put a/x_test.sh 'exit 87'
refused "a literal exit 87" a/x_test.sh "a/x_test.sh:1: a literal exit 87"
root; put a/tool.sh 'echo "SUITE-SKIPPED: nothing here"'
refused "a printed SUITE-SKIPPED line, even outside a suite" a/tool.sh "a/tool.sh:1: SUITE-SKIPPED text"
root; put a/x_test.py 'import sys<NL>print("SUITE-SKIPPED: x")<NL>sys.exit(87)'
refused "SUITE-SKIPPED text in Python" a/x_test.py "a/x_test.py:2: SUITE-SKIPPED text"
refused "sys.exit(87) in Python" a/x_test.py "a/x_test.py:3: a literal sys.exit(87)"
root; put scripts/lib/suite-skip.sh 'suite_skip() { printf "SUITE-SKIPPED: %s\n" "$1"; exit 87; }'
passed "the helper itself" scripts/lib/suite-skip.sh

echo "== rule 3: suite_skip where its exit ends a subshell =="
root; put a/x_test.sh "$SRC<NL>( suite_skip \"no jq\" )"
refused "suite_skip inside ( )" a/x_test.sh "a/x_test.sh:2: suite_skip inside ( ) or \$( )"
root; put a/x_test.sh "$SRC<NL>v=\$(suite_skip \"no jq\")"
refused "suite_skip inside \$( )" a/x_test.sh "a/x_test.sh:2: suite_skip inside"
root; put a/x_test.sh "$SRC<NL>suite_skip \"no jq\" | cat"
refused "suite_skip at the head of a pipeline" a/x_test.sh "a/x_test.sh:2: suite_skip in a pipeline"
root; put a/x_test.sh "$SRC<NL>true | suite_skip \"no jq\""
refused "suite_skip at the tail of a pipeline" a/x_test.sh "a/x_test.sh:2: suite_skip in a pipeline"

echo "== rule 4: suite_skip with neither helper sourced =="
root; put a/x_test.sh 'set -u<NL>command -v jq >/dev/null || suite_skip "no jq"'
refused "suite_skip with no source line" a/x_test.sh "a/x_test.sh:2: calls suite_skip but sources neither"
root; put a/x_test.sh '. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1<NL>suite_skip "no jq"'
passed "suite_skip after the guard, which sources the helper" a/x_test.sh

echo "== rule 5: a whole-class Python skip =="
root; put a/x_test.py 'import unittest<NL>@unittest.skipUnless(False, "no tool")<NL>class T(unittest.TestCase):<NL>    def test_a(self): pass<NL>unittest.main()'
refused "a class skip with plain unittest.main()" a/x_test.py "a/x_test.py:2: skips a whole class"
root; put a/x_test.py 'import unittest<NL>import suite_skip<NL>@unittest.skipIf(True, "no tool")<NL>class T(unittest.TestCase):<NL>    def test_a(self): pass<NL>suite_skip.main()'
passed "a class skip that ends through suite_skip.main()" a/x_test.py
root; put a/x_test.py 'import unittest<NL>class T(unittest.TestCase):<NL>    @unittest.skipUnless(False, "no tool")<NL>    def test_a(self): pass<NL>unittest.main()'
passed "a per-test skip" a/x_test.py

echo "== rule 6: a list chain whose skipping step is not last =="
root
put a/skips_test.sh "$SRC<NL>suite_skip \"no jq\""
put a/runs_test.sh 'echo ok'
put scripts/ci/x.list 'e | pr | * | - | bash a/skips_test.sh && bash a/runs_test.sh'
refused "a CI list entry with the skipping suite first" scripts/ci/x.list "scripts/ci/x.list:1: a step that can skip (a/skips_test.sh)"
put scripts/ci/x.list 'e | pr | * | - | bash a/skips_test.sh; bash a/runs_test.sh'
refused "a step after ; counts too" scripts/ci/x.list "scripts/ci/x.list:1:"
put scripts/ci/x.list 'e | pr | * | - | bash a/runs_test.sh && bash a/skips_test.sh'
passed "a CI list entry with the skipping suite last" scripts/ci/x.list
put scripts/ci/x.list 'e | pr | * | - | bash a/runs_test.sh "a && b" && bash a/skips_test.sh'
passed "an && inside quotes splits nothing" scripts/ci/x.list
put scripts/bash-floor/x.list 'workflow: .github/workflows/x.yml<NL>a/skips_test.sh<NL>a/runs_test.sh'
passed "a floor list naming one suite a line" scripts/bash-floor/x.list
put scripts/bash-floor/x.list 'a/skips_test.sh && a/runs_test.sh'
refused "a floor list line chaining a skipping suite first" scripts/bash-floor/x.list "scripts/bash-floor/x.list:1:"
put a/testdata/lib.sh 'need() { command -v "$1" >/dev/null || suite_skip "no $1"; }'
put a/lib_test.sh "$SRC<NL>. \"\$(dirname \"\$0\")/testdata/lib.sh\"<NL>need jq"
put scripts/ci/x.list 'e | pr | * | - | bash a/lib_test.sh && bash a/runs_test.sh'
refused "a suite that skips through a test library it sources" scripts/ci/x.list "a step that can skip (a/lib_test.sh)"
put a/py_test.py 'import suite_skip<NL>suite_skip.main()'
put scripts/ci/x.list 'e | pr | * | - | python3 a/py_test.py && bash a/runs_test.sh'
refused "a Python suite through the shim" scripts/ci/x.list "a step that can skip (a/py_test.py)"

echo "== rule 7: a DISABLED line printed by hand =="
CD='. "$(dirname "$0")/../scripts/lib/case-disabled.sh" || exit 1'
root; put a/x_test.sh 'echo "DISABLED 3: #12 flaky"<NL>echo ok'
refused "a stray DISABLED echo" a/x_test.sh "a/x_test.sh:1: a DISABLED line printed by hand"
root; put a/x_test.sh "printf 'DISABLED %s: %s %s\n' 3 '#12' flaky"
refused "a stray DISABLED printf format" a/x_test.sh "a/x_test.sh:1: a DISABLED line printed by hand"
root; put a/x_test.sh "printf '%s\n' \"DISABLED 3: #12 flaky\""
refused "a printf argument that is a DISABLED line" a/x_test.sh "a/x_test.sh:1: a DISABLED line"
root; put a/x_test.sh "printf 'ok\nDISABLED 3: #12 flaky\n'"
refused "a DISABLED line after a newline in a format" a/x_test.sh "a/x_test.sh:1: a DISABLED line"
root; put a/x_test.sh 'echo "DISABLED 3: #12 flaky" >&2'
refused "a DISABLED echo sent to stderr, which a launcher's log holds too" a/x_test.sh "a/x_test.sh:1: a DISABLED line"
root; put a/tool.sh "cat <<EOF<NL>ok<NL>DISABLED 3: #12 flaky<NL>EOF"
refused "a cat heredoc to stdout, even outside a suite" a/tool.sh "a/tool.sh:3: a DISABLED line printed by hand"
root; put scripts/lib/case-disabled.sh "case_disabled() { printf 'DISABLED %s: %s %s\n' \"\$1\" \"\$2\" \"\$3\"; }"
passed "the helper itself" scripts/lib/case-disabled.sh
root; put a/x_test.sh "$CD<NL>if case_disabled 3 '#12' \"flaky on loaded runners\"; then<NL>    :<NL>else<NL>    echo ok<NL>fi"
passed "a case_disabled call" a/x_test.sh
root; put a/x_test.sh "cat > \"\$T/s.sh\" <<'EOF'<NL>DISABLED 3: #12 flaky<NL>EOF<NL>echo 'DISABLED 3: #12 flaky' > \"\$T/log\"<NL>printf '%s\n' 'DISABLED 4: #13 slow' >>\"\$T/log\""
passed "a fixture heredoc or print written to a file" a/x_test.sh
root; put a/x_test.sh '# was: echo "DISABLED 3: #12 flaky"<NL>has_line "the marker" "$out" "DISABLED 3: #12 flaky"<NL>echo "not DISABLED here"'
passed "a comment, an assertion's quoted text, and DISABLED not starting the line" a/x_test.sh

echo "== what passes =="
root; put a/x_test.sh "$SRC<NL>command -v jq >/dev/null 2>&1 || suite_skip \"jq not on PATH\"<NL>echo ok"
passed "a migrated suite" a/x_test.sh
root; put a/x_test.sh "F=0<NL>if ! command -v jq >/dev/null; then<NL>    echo \"SKIP: the jq case\"<NL>else<NL>    echo ok<NL>fi<NL>echo \"second case\"<NL>echo third<NL>echo fourth<NL>exit 0"
passed "a per-case SKIP followed by more cases" a/x_test.sh
root; put a/x_test.sh "F=0<NL>echo \"SKIP: the rest need jq\"<NL>[ \"\$F\" -eq 0 ]<NL>exit \$?"
passed "a rest-of-suite SKIP that ends with the real result" a/x_test.sh
root; put a/x_test.sh "cat > \"\$T/s.sh\" <<'EOF'<NL>echo \"SKIP: old\"; exit 0<NL>exit 87<NL>( suite_skip x )<NL>EOF<NL>echo done"
passed "the old pattern inside a heredoc" a/x_test.sh
root; put a/x_test.sh '# was: echo "SKIP: no jq"; exit 0, and exit 87<NL>echo done'
passed "the old pattern inside a comment" a/x_test.sh
root; put a/x_test.sh "s='echo SKIP: no jq; exit 0'<NL>printf '%s\n' \"\$s\""
passed "the old pattern inside a quoted string" a/x_test.sh
root; put a/tool.sh 'echo "SKIP: nothing to do"; exit 0'
passed "a SKIP print in a script that is not a suite" a/tool.sh

echo "== usage =="
out=$(bash "$CHECK" "$T/nowhere" 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then ok "a missing path is 2"; else bad "a missing path is 2" "rc=$rc: $out"; fi

echo
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
