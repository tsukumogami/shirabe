#!/usr/bin/env bash
#
# check-whole-suite-skip.sh - refuse a suite that skips itself any way but
# through suite_skip
#
# A suite that decides not to run calls suite_skip "<reason>"
# (scripts/lib/suite-skip.sh), which prints one `SUITE-SKIPPED: <reason>` line
# and exits 87, and every launcher reports it `self-skipped`. A suite that
# prints a SKIP line and exits 0 instead reads as passed. This check keeps the
# tree on the helper. It is a guard for honest mistakes, not a proof: a
# computed exit code, an EXIT trap that calls exit, or a subshell opened on an
# earlier line gets past it.
#
# Rules, each finding printed as path:line: reason:
#
#   1. old-skip     in a suite (*_test.sh), a test library (a .sh under a
#                   testdata/ directory, or *testlib*.sh) or a koto wrapper
#                   (scripts/ci/pinned-koto.sh, scripts/ci/floor-koto.sh): an
#                   echo or printf whose text holds SKIP or skipped, followed
#                   on the same line or within the next three by `exit 0` or
#                   a bare `exit`. A per-case skip that lets the suite go on,
#                   or ends it with its real result, passes.
#   2. literal      anywhere in a .sh or .py outside the helper, the launchers
#                   that read it back and the allowlisted runner tests: an
#                   `exit 87` (or `sys.exit(87)`), or SUITE-SKIPPED text, even
#                   inside a quoted string, since a printed one is a forgery.
#   3. subshell     a suite_skip call inside ( ), $( ) or a pipeline on its
#                   own line, where its exit would end only the subshell.
#   4. unsourced    a suite_skip call in a file with no line sourcing
#                   scripts/lib/suite-skip.sh or scripts/lib/koto-test-guard.sh
#                   (which sources it).
#   5. py-class     a Python file that skips a whole class
#                   (@unittest.skipUnless, skipIf or skip on a class) and does
#                   not end through suite_skip.main() (scripts/lib/suite_skip.py),
#                   which exits 87 when every test that ran was skipped.
#   6. chain        an entry of scripts/ci/*.list or scripts/bash-floor/*.list
#                   whose command chains steps with && or ; and has a step
#                   that can skip anywhere but last: once that step exits 87
#                   the steps after it never run, and the entry still reads as
#                   one skip. A step can skip when a .sh or .py path it names
#                   calls suite_skip, ends through suite_skip.main(), or
#                   sources a test library that calls suite_skip.
#   7. disabled     anywhere in a .sh outside scripts/lib/case-disabled.sh and
#                   the allowlisted runner tests that feed launchers fixture
#                   logs: an echo or printf, not redirected to a file, one of
#                   whose words starts with `DISABLED ` (or whose format has
#                   `\nDISABLED `), or a `cat` heredoc not redirected to a
#                   file with a body line starting `DISABLED `. Every launcher
#                   counts such a line as a disabled case, and only
#                   case_disabled checks the issue ref the closed-issue check
#                   (scripts/check-disabled-cases.sh) reads.
#
# Comments are not read, and heredoc bodies only by rule 7, for a heredoc
# that prints. Rules 1, 3 and 4 read code with quoted text blanked, so an
# `exit 0` or a suite_skip inside a string doesn't count; rule 1's SKIP text,
# rule 2's SUITE-SKIPPED text and rule 7's DISABLED text are read inside
# quotes too, rule 7's only in the words of an echo or printf.
#
# Usage:
#   scripts/check-whole-suite-skip.sh [--root DIR]            every tracked
#                                                             .sh, .py and list
#   scripts/check-whole-suite-skip.sh [--root DIR] PATH...    these files, or
#                                                             those under these
#                                                             directories
#
# --root names the tree the allowlist and a list entry's paths are read
# against (default: this repository). Exit 0 when nothing is found, 1 when
# something is, 2 on a usage error.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
esac
if [ "${1:-}" = "--root" ]; then
    [ -n "${2:-}" ] && [ -d "$2" ] || { echo "check-whole-suite-skip: --root needs a directory" >&2; exit 2; }
    ROOT=$(cd "$2" && pwd)
    shift 2
fi

# Rule 2's allowlist: the helper and its Python twin, the launchers that read
# the line back or name it in a message, this check, and the runner tests
# that feed launchers fixture suites. Rule 1 skips the runner tests too.
ALLOW_LITERAL='
scripts/lib/suite-skip.sh
scripts/lib/suite_skip.py
scripts/lib/suite-run.sh
scripts/check-bash-floor.sh
scripts/check-whole-suite-skip.sh
scripts/check-whole-suite-skip_test.sh
scripts/lib/suite-run_test.sh
scripts/run-suites_test.sh
scripts/check-skill_test.sh
scripts/check-bash-floor_test.sh
scripts/check-handoff_test.sh
scripts/ci/floor-koto_test.sh
'
ALLOW_OLD_SKIP='
scripts/lib/suite-run_test.sh
scripts/run-suites_test.sh
scripts/check-skill_test.sh
scripts/check-bash-floor_test.sh
scripts/check-handoff_test.sh
scripts/check-whole-suite-skip_test.sh
'
# Rule 7's allowlist: the helper and its test, this check and its test, and
# the runner tests whose fixture suites print DISABLED lines for a launcher
# to count.
ALLOW_DISABLED='
scripts/lib/case-disabled.sh
scripts/lib/case-disabled_test.sh
scripts/check-whole-suite-skip.sh
scripts/check-whole-suite-skip_test.sh
scripts/lib/suite-run_test.sh
scripts/check-skill_test.sh
scripts/check-bash-floor_test.sh
'

in_list() { # in_list <path> <list>
    case "$2" in *"
$1
"*) return 0 ;; esac
    return 1
}

# The shell reader. For each line outside a heredoc and not a comment it
# keeps TEXT (the line, trailing comment dropped) and CODE (the same with
# every character inside quotes turned into `_`, so the two line up), then
# applies rules 1 to 4 and 7.
# Variables: f (the path to print), old (1: rule 1 applies), lit (1: rule 2
# applies), dis (1: rule 7 applies).
SHELL_AWK='
function scan(s,   i, c, p, q, code, text) {
    q = QOPEN; code = ""; text = ""; p = " "
    for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == "") {
            if (c == "\\") { code = code c substr(s, i + 1, 1); text = text c substr(s, i + 1, 1); i++; p = "x"; continue }
            if (c == "#" && p ~ /[ \t;&|(]/) break
            if (c == "\047" || c == "\"") { q = c; code = code c; text = text c; p = "x"; continue }
            code = code c; text = text c; p = c
        } else {
            text = text c
            if (c == q) { q = ""; code = code c; p = "x" }
            else if (q == "\"" && c == "\\") { text = text substr(s, i + 1, 1); code = code "__"; i++ }
            else code = code "_"
        }
    }
    QOPEN = q; CODE = code; TEXT = text
}
function finding(line, why) { if (!probe) printf "%s:%d: %s\n", f, line, why; found = 1 }
function exits_ok(s) { return s ~ /(^|[;&|{ \t(])exit([ \t]+0)?[ \t]*($|[;}]|;;)/ }
function depth(s,   i, c, d) {
    d = 0
    for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c == "(") d++; else if (c == ")") d-- }
    return d
}
# to_file(s): the command s (code, quotes blanked) sends stdout to a file.
function to_file(s) { return s ~ /(^|[^0-9&])>>/ || s ~ /(^|[^0-9&>])>[ \t]*[^&> \t]/ }
# starts_word(c, t): some word of the command starts with DISABLED and a
# blank. c is its code and t its text, lined up; a word starts where the code
# has a blank before it, so a blank inside quotes starts none.
function starts_word(c, t,   i) {
    for (i = 1; i <= length(c); i++)
        if ((i == 1 || substr(c, i - 1, 1) ~ /[ \t]/) && substr(t, i) ~ /^["\047]?DISABLED[ \t]/) return 1
    return 0
}
BEGIN { QOPEN = ""; hd = ""; hdout = 0; pend = 0; found = 0; first_call = 0; sourced = 0 }
hd != "" {
    l = $0; if (hdtab) sub(/^\t+/, "", l)
    if (l == hd) { hd = ""; next }
    # Rule 7: a heredoc that prints a DISABLED line.
    if (hdout && l ~ /^DISABLED[ \t]/)
        finding(NR, "a DISABLED line printed by hand; disable a case with case_disabled <case-id> <issue-ref> <reason> (scripts/lib/case-disabled.sh)")
    next
}
QOPEN == "" && /^[ \t]*#/ { next }
{
    raw = $0
    wasopen = (QOPEN != "")
    scan(raw)
    code = CODE; text = TEXT
    if ($0 ~ /^[ \t]*(\.|source)[ \t].*(suite-skip|koto-test-guard)\.sh/) sourced = 1

    # Rule 1: a SKIP print followed by exit 0 or a bare exit.
    if (old) {
        if (pend && NR - pend <= 3 && exits_ok(code)) {
            finding(pend, "a SKIP print followed by exit 0 or a bare exit; end the suite with suite_skip \"<reason>\" (scripts/lib/suite-skip.sh)")
            pend = 0
        } else if (pend && NR - pend > 3) pend = 0
        if (!wasopen && match(code, /(^|[;&|{( \t])(echo|printf)([ \t]|$)/)) {
            rest = substr(text, RSTART)
            if (rest ~ /SKIP|skipped/) {
                after = substr(code, RSTART + RLENGTH)
                n = index(after, ";")
                if (n > 0 && exits_ok(substr(after, n))) {
                    finding(NR, "a SKIP print followed by exit 0 or a bare exit; end the suite with suite_skip \"<reason>\" (scripts/lib/suite-skip.sh)")
                } else pend = NR
            }
        }
    }

    # Rule 2: the skip code or the reason line, written by hand.
    if (lit) {
        if (text ~ /SUITE-SKIPPED/)
            finding(NR, "SUITE-SKIPPED text outside scripts/lib/suite-skip.sh; only suite_skip prints that line")
        else if (code ~ /(^|[^A-Za-z0-9_])exit[ \t]+87([^0-9]|$)/)
            finding(NR, "a literal exit 87; call suite_skip \"<reason>\" instead")
    }

    # Rule 7: an echo or printf whose words print a DISABLED line. The
    # command runs to the first ; | or & of the code; one sent to a file
    # writes a fixture, not the log of the suite.
    if (dis && !wasopen && match(code, /(^|[;&|{( \t])(echo|printf)([ \t]|$)/)) {
        start = RSTART + RLENGTH
        cmd = substr(code, start)
        n = match(cmd, /[;&|]/)
        if (n > 0) cmd = substr(cmd, 1, n - 1)
        words = substr(text, start, length(cmd))
        if (!to_file(cmd) && (starts_word(cmd, words) || words ~ /\\nDISABLED[ \t]/))
            finding(NR, "a DISABLED line printed by hand; disable a case with case_disabled <case-id> <issue-ref> <reason> (scripts/lib/case-disabled.sh)")
    }

    # Rules 3 and 4: where suite_skip is called.
    if (code ~ /(^|[^A-Za-z0-9_])suite_skip([ \t]|$)/ && code !~ /suite_skip[ \t]*\(\)/) {
        if (!first_call) first_call = NR
        match(code, /(^|[^A-Za-z0-9_])suite_skip([ \t]|$)/)
        before = substr(code, 1, RSTART); after = substr(code, RSTART + RLENGTH)
        if (depth(before) > 0)
            finding(NR, "suite_skip inside ( ) or $( ), where its exit ends only the subshell")
        else if (before ~ /(^|[^|])\|[ \t]*$/ || after ~ /^[^;&|]*[^|]\|([^|]|$)/ || after ~ /^\|([^|]|$)/)
            finding(NR, "suite_skip in a pipeline, where its exit ends only its own part")
    }

    if (match(raw, /<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/) && substr(raw, RSTART - 1, 1) != "<" &&
        index(substr(raw, 1, RSTART), "((") == 0 && !wasopen) {
        m = substr(raw, RSTART, RLENGTH); hdtab = (m ~ /^<<-/)
        # Rule 7 reads the body of a cat heredoc that goes to the log of the
        # suite, not one written to a file.
        hdcmd = substr(code, 1, RSTART - 1)
        hdout = dis && hdcmd ~ /(^|[;&|{( \t])cat([ \t]|$)/ && !to_file(code)
        sub(/^<<-?[ \t]*["\047]?/, "", m); hd = m
    }
}
END {
    if (probe) exit (first_call ? 0 : 1)
    if (first_call && !sourced && f !~ /(^|\/)scripts\/lib\/suite-skip\.sh$/)
        finding(first_call, "calls suite_skip but sources neither scripts/lib/suite-skip.sh nor scripts/lib/koto-test-guard.sh")
    exit found
}'

# The Python reader: rule 2 (sys.exit(87), SUITE-SKIPPED text) and rule 5.
PY_AWK='
function finding(line, why) { printf "%s:%d: %s\n", f, line, why; found = 1 }
BEGIN { found = 0; deco = 0; cls = 0; shim = 0 }
/^[ \t]*#/ { next }
{
    if (lit && $0 ~ /SUITE-SKIPPED/) finding(NR, "SUITE-SKIPPED text outside scripts/lib/suite_skip.py; only suite_skip.main() prints that line")
    if (lit && $0 ~ /sys\.exit\([ \t]*87[ \t]*\)/) finding(NR, "a literal sys.exit(87); end through suite_skip.main() instead")
    if ($0 ~ /suite_skip\.main\(/) shim = 1
    if ($0 ~ /^@unittest\.(skipUnless|skipIf|skip)([ \t(]|$)/) { if (!deco) deco = NR; next }
    if (deco && $0 ~ /^@/) next
    if (deco && $0 ~ /^class[ \t]/ && !cls) cls = deco
    deco = 0
}
END {
    if (cls && !shim) finding(cls, "skips a whole class without ending through suite_skip.main() (scripts/lib/suite_skip.py)")
    exit found
}'

# calls_suite_skip <file>: 0 when the file's code (not a comment, a quoted
# string or a heredoc) calls suite_skip. The shell reader in probe mode.
calls_suite_skip() { awk -v f="$1" -v old=0 -v lit=0 -v probe=1 "$SHELL_AWK" "$1"; }

# can_skip <path from ROOT>: 0 when that file can end its run with 87.
SKIPPING_LIBS=""
can_skip() {
    local p=$ROOT/$1 lib
    [ -f "$p" ] || return 1
    case "$1" in
        *.py) grep -q 'suite_skip\.main(' "$p"; return ;;
    esac
    calls_suite_skip "$p" && return 0
    for lib in $SKIPPING_LIBS; do
        grep -Eq "^[[:space:]]*(\.|source)[[:space:]].*/${lib}\"?([[:space:]]|$)" "$p" && return 0
    done
    return 1
}

# The command of each list entry, split into its steps at && and ; outside
# quotes, one step per line, an empty line between entries: `L<line>` first.
LIST_AWK='
/^[ \t]*#/ || /^[ \t]*$/ { next }
/^(workflow|cost|slice):/ { next }
{
    cmd = $0
    if (FILENAME ~ /\/ci\/[^\/]*\.list$/) {
        for (k = 0; k < 4; k++) { i = index(cmd, "|"); if (i == 0) { cmd = ""; break } cmd = substr(cmd, i + 1) }
    }
    print "L" FNR
    q = ""; step = ""
    for (i = 1; i <= length(cmd); i++) {
        c = substr(cmd, i, 1); d = substr(cmd, i, 2)
        if (q == "") {
            if (c == "\\") { step = step d; i++; continue }
            if (c == "\047" || c == "\"") q = c
            else if (d == "&&") { print step; step = ""; i++; continue }
            else if (d == "||") { step = step d; i++; continue }
            else if (c == ";") { print step; step = ""; continue }
        } else if (c == q) q = ""
        step = step c
    }
    print step
    print ""
}'

check_list() { # check_list <path to print> <file>
    local shown=$1 file=$2 line="" steps=0 skipat=0 tok rc=0 s
    local -a skippers=()
    while IFS= read -r s || [ -n "$s" ]; do
        case "$s" in
            L[0-9]*) line=${s#L}; steps=0; skipat=0; skippers=(); continue ;;
            "")
                if [ "$skipat" -gt 0 ] && [ "$skipat" -lt "$steps" ]; then
                    printf '%s:%s: a step that can skip (%s) is not the last of its chain; move it last, or split the entry when two steps can skip\n' \
                        "$shown" "$line" "${skippers[*]}"
                    rc=1
                fi
                continue ;;
        esac
        steps=$((steps + 1))
        for tok in $(printf '%s\n' "$s" | grep -oE '[A-Za-z0-9_./-]+\.(sh|py)' ); do
            tok=${tok#./}
            if can_skip "$tok"; then
                # The first step that can skip: any after it never runs.
                [ "$skipat" -gt 0 ] || skipat=$steps
                skippers+=("$tok")
                break
            fi
        done
    done < <(awk "$LIST_AWK" "$file")
    return "$rc"
}

# The file set.
SH_FILES=()
PY_FILES=()
LIST_FILES=()
add_file() { # add_file <absolute path>
    case "$1" in
        *.sh) SH_FILES+=("$1") ;;
        *.py) PY_FILES+=("$1") ;;
        */scripts/ci/*.list|*/scripts/bash-floor/*.list) LIST_FILES+=("$1") ;;
    esac
}
if [ "$#" -eq 0 ]; then
    if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        while IFS= read -r f; do
            add_file "$ROOT/$f"
        done < <(git -C "$ROOT" ls-files '*.sh' '*.py' 'scripts/ci/*.list' 'scripts/bash-floor/*.list')
    else
        while IFS= read -r f; do
            add_file "$f"
        done < <(find "$ROOT" -type f \( -name '*.sh' -o -name '*.py' -o -name '*.list' \) | LC_ALL=C sort)
    fi
else
    for p in "$@"; do
        if [ -d "$p" ]; then
            while IFS= read -r f; do
                add_file "$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"
            done < <(find "$p" -type f \( -name '*.sh' -o -name '*.py' -o -name '*.list' \) | LC_ALL=C sort)
        elif [ -f "$p" ]; then
            add_file "$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"
        else
            echo "check-whole-suite-skip: no such file or directory: $p" >&2
            exit 2
        fi
    done
fi

rel() { # rel <absolute path>: the path from ROOT, or as given outside it
    case "$1" in
        "$ROOT"/*) printf '%s' "${1#"$ROOT"/}" ;;
        *) printf '%s' "$1" ;;
    esac
}

FOUND=0
for f in ${SH_FILES[@]+"${SH_FILES[@]}"}; do
    r=$(rel "$f")
    old=0
    case "$r" in
        *_test.sh|*/testdata/*.sh|testdata/*.sh|*testlib*.sh|scripts/ci/pinned-koto.sh|scripts/ci/floor-koto.sh) old=1 ;;
    esac
    in_list "$r" "$ALLOW_OLD_SKIP" && old=0
    lit=1
    in_list "$r" "$ALLOW_LITERAL" && lit=0
    dis=1
    in_list "$r" "$ALLOW_DISABLED" && dis=0
    awk -v f="$r" -v old="$old" -v lit="$lit" -v dis="$dis" "$SHELL_AWK" "$f" || FOUND=1
done
for f in ${PY_FILES[@]+"${PY_FILES[@]}"}; do
    r=$(rel "$f")
    lit=1
    in_list "$r" "$ALLOW_LITERAL" && lit=0
    awk -v f="$r" -v lit="$lit" "$PY_AWK" "$f" || FOUND=1
done
if [ "${#LIST_FILES[@]}" -gt 0 ]; then
    # The test libraries that call suite_skip: a suite that sources one can
    # skip through it.
    while IFS= read -r f; do
        SKIPPING_LIBS="$SKIPPING_LIBS $(basename "$f")"
    done < <(cd "$ROOT" && find . -type f \( -path '*/testdata/*.sh' -o -name '*testlib*.sh' \) -print 2>/dev/null \
        | while IFS= read -r g; do calls_suite_skip "$g" && printf '%s\n' "$g"; done)
    for f in "${LIST_FILES[@]}"; do
        check_list "$(rel "$f")" "$f" || FOUND=1
    done
fi

if [ "$FOUND" -ne 0 ]; then
    echo "check-whole-suite-skip: a suite skips itself some other way than suite_skip; see scripts/lib/suite-skip.sh" >&2
    exit 1
fi
exit 0
