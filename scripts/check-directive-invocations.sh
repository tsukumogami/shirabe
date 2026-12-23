#!/usr/bin/env bash
set -euo pipefail

# Fails the build when a skill directive runs a script in a form a
# worktree-isolated session refuses, or names a script that cannot run by path.
#
# A directive is text the agent reads and acts on: a SKILL.md, a koto template,
# a reference or phase file under skills/ or references/, a
# .claude/shirabe-extensions/*.md file a SKILL.md pulls in with `@`, and the
# repository's CLAUDE.md and AGENTS.md. Every tracked `.md` in the extensions
# directory is scanned, its README included, since which ones are imported is
# up to each SKILL.md; the untracked `*.local.md` overrides are not in the
# tree, so they are not scanned. When one says to run
# `bash {{PLUGIN_ROOT}}/skills/x/scripts/y.sh args`, a Claude Code session
# isolated in a worktree refuses the command line: it cannot show what a script
# handed to `bash` does with git, so it will not let the call through. The same
# script run by path, `{{PLUGIN_ROOT}}/skills/x/scripts/y.sh args`, passes. An
# agent that meets the refusal rewrites the directive by hand, and a directive
# that has to be rewritten to run invites other departures from it.
#
# Running by path moves the requirement onto the script. Without the executable
# bit the call fails with "permission denied". Without a `#!` line the calling
# shell falls back to running the file as a plain `sh` script, and bash syntax
# in it breaks. Neither shows up until the call runs on someone's machine, so
# both are checked here.
#
# Koto templates are scanned too, gate commands included. A gate command is run
# by koto rather than submitted by the agent, so the isolation refusal does not
# apply to it, but the by-path form works there as well and one rule for every
# directive file is simpler to keep than an exemption.
#
# ---------------------------------------------------------------------------
# The rules
# ---------------------------------------------------------------------------
#
#   bash-invocation   A directive line runs a `.sh` through `bash` or `sh`
#                     (`bash x.sh`, `sh -e x.sh`, `Bash(bash x.sh *)` in an
#                     allowed-tools entry). Fix: drop the interpreter and call
#                     the script by a root-anchored path (below), in the
#                     permission pattern too, so the rules that follow can
#                     check it.
#   exec-bit          A `.sh` a directive names by a root-anchored path is not
#                     recorded with mode 100755 in git's index (`git ls-files
#                     -s`), which in CI is the committed mode. Fix:
#                     `git update-index --chmod=+x <path>`.
#   shebang           The same script's first line is not a `#!` line, or it
#                     carries a carriage return. Fix: start it with
#                     `#!/usr/bin/env bash`, with LF line endings. The CR half
#                     fails silently otherwise: run by path, a CRLF script asks
#                     the kernel for an interpreter named `bash\r`, the call
#                     exits 127, and a SKILL.md preflight line guarded with
#                     `2>&1 || true` swallows that, so the skill loads with no
#                     preflight and nothing says so. `.gitattributes` pins
#                     `*.sh` to LF, which keeps a CRLF host from introducing
#                     one; this rule catches a file that arrives some other way.
#                     It reads line 1 from the work tree, not the index as the
#                     exec-bit rule does: `eol=lf` leaves a CR already in a
#                     committed blob in place on checkout, so the work tree
#                     shows what a by-path call would meet.
#   unresolved        A root-anchored path names no file in the tree. The other
#                     two rules cannot be enforced on a file the check cannot
#                     find, and passing it would overstate what was checked.
#   chained-note      A fenced code block runs `handoff-brief.sh note` with
#                     another command chained to it: a second command in the
#                     same block (an `rm` of the note, a heredoc that writes
#                     it), or `&&`, `||`, `;`, `|`, `<<` or `$(` in the
#                     command itself, outside its quoted strings. A block reads
#                     as one shell step, and an agent that submits it as one
#                     command line can sit on a permission prompt that nobody
#                     is there to answer (shirabe#2535). Fix: the block holds
#                     the registration alone; the note is written with the
#                     file-writing tool and removed in a step of its own, both
#                     said in prose.
#
# A root-anchored path is one written from a root the harness or koto supplies:
# `{{PLUGIN_ROOT}}/`, `${CLAUDE_PLUGIN_ROOT}/` or `$CLAUDE_PLUGIN_ROOT/` (the
# repository root), and `${CLAUDE_SKILL_DIR}/` or `$CLAUDE_SKILL_DIR/` (the
# skill directory holding the file). Those are the paths a directive writes to
# be run; a bare `plan-to-tasks.sh` in prose names a script without telling the
# agent where to run it from, so it is not followed.
#
# Out of the scan, deliberately:
#
#   skills/*/evals/**   test data. A fixture holding the old form is evidence
#                       about the old form, not a directive.
#   *.sh                a script calling another script as `bash "$HERE/x.sh"`
#                       runs inside that script; the isolation check only sees
#                       the command line the agent submits.
#   .github/**          CI steps run on a runner that is not worktree-isolated.
#   docs/**             design and requirements history, which records the form
#                       each decision was made against.
#
# Inside a scanned file nothing is exempt: prose, fenced blocks and a sentence
# like "never write `bash x.sh`" are all read as directives, because in a
# SKILL.md every line is one. To document the forbidden form, do it in a `.sh`
# header or a workflow comment (both unscanned), or describe it in words in the
# directive file rather than quoting it. The allowlist below is for deferred
# defects with an issue that will close them, not for permanent quotations.
#
# Findings are reported once per rule, file and subject, at the first line the
# subject appears on, so a script named forty times from one file is one
# finding, not forty. Fixing that line and rerunning reports the next one; grep
# the file for the subject to fix them all at once. The subject is the script
# path as the directive writes it (quotes removed), not the resolved path,
# because that is what an allowlist record names.
#
# ---------------------------------------------------------------------------
# The allowlist
# ---------------------------------------------------------------------------
#
# scripts/check-directive-invocations.allow carries known findings, one
# tab-separated record each, with an issue reference beside every one. A record
# without an issue reference (checked as something#N) is itself an error, so
# the allowlist cannot silence a finding that has no ticket behind it.
#
# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------
#
#   scripts/check-directive-invocations.sh
#
# Scans every tracked `.md` under skills/, references/ and
# .claude/shirabe-extensions/ in the repository, outside skills/*/evals/, plus
# the root CLAUDE.md and AGENTS.md.
#
# Environment:
#   DIRECTIVE_INVOCATIONS_ROOT        the git work tree to scan (tests use it)
#   DIRECTIVE_INVOCATIONS_ALLOWLIST   override the allowlist path (tests use it)
#
# Exit codes:
#   0  clean
#   1  one or more findings

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${DIRECTIVE_INVOCATIONS_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
ALLOWLIST="${DIRECTIVE_INVOCATIONS_ALLOWLIST:-$SCRIPT_DIR/check-directive-invocations.allow}"

TAB=$(printf '\t')
CR=$(printf '\r')

errors=0
reported=""

RULE_BASH="bash-invocation"
RULE_EXEC="exec-bit"
RULE_SHEBANG="shebang"
RULE_UNRESOLVED="unresolved"
RULE_NOTE="chained-note"

# -- allowlist ---------------------------------------------------------------

# The loader is shared with check-template-directives.sh. Here a record's
# location is the repository-relative directive file, and its subject the
# script path exactly as the directive writes it.
. "$SCRIPT_DIR/lib/allowlist.sh"

# first_report <rule> <file> <subject> -- true the first time a key is seen.
first_report() {
    case "
$reported" in
        *"
$1|$2|$3
"*) return 1 ;;
    esac
    reported="${reported}$1|$2|$3
"
    return 0
}

# -- scanning ----------------------------------------------------------------

# scan_file <file>
#
# One record per finding candidate: "<line>\t<kind>\t<token>", where kind is
# BASH for a script handed to bash or sh, and REF for a root-anchored script
# path. A line can yield both: `bash {{PLUGIN_ROOT}}/x.sh` is a bash invocation
# of a script whose exec bit also matters once the interpreter is dropped.
#
# Both matches work on the line with its quotes left in for the BASH match
# (so `bash "x.sh"` is still one operand) and removed for the REF match (so
# `"$CLAUDE_PLUGIN_ROOT"/x.sh` and `'...'` roots read as bare ones). The
# single quote reaches awk as the variable Q rather than as a `\047` escape:
# busybox awk, which the bash 3.2 floor image carries, does not honour an
# octal escape inside a regular expression.
scan_file() {
    awk -v Q="'" '
        BEGIN {
            # The interpreter must stand alone, not be the tail of a longer
            # word (`mybash`, `x.sh`, `foo-sh`). A leading slash is allowed,
            # so `/bin/bash x.sh` is caught like `bash x.sh`. Short and long
            # flags (`-e`, `--`, `--norc`) may sit between it and the script,
            # and quotes may sit anywhere in the operand, as in
            # `bash "$CLAUDE_PLUGIN_ROOT"/x.sh`. `bash -n x.sh` (a syntax
            # check) and `bash -c "... x.sh"` are flagged on purpose: the
            # isolation check sees the same interpreter-plus-script shape in
            # them and refuses them just the same.
            BASH_RE = "(^|[^A-Za-z0-9_.-])(bash|sh)[ \t]+(--?[A-Za-z-]*[ \t]+)*[^ \t`()|;&]*[.]sh([^A-Za-z0-9_]|$)"
        }
        # unquote <s> -- s with every quote character removed.
        function unquote(s) {
            gsub(/"/, "", s)
            gsub(Q, "", s)
            return s
        }
        {
            s = $0
            while (match(s, BASH_RE)) {
                tok = substr(s, RSTART, RLENGTH)
                s = substr(s, RSTART + RLENGTH)
                # Peel the match down to the script operand one piece at a
                # time: the leading boundary, the interpreter, its flags, the
                # quotes, and the one boundary character the match takes after
                # `.sh`. The regex already ends the match on the final `.sh` of
                # the operand, so the tail is stripped rather than searched
                # for: a search would stop at an earlier `.sh` inside a path
                # such as `x.shared/y.sh`.
                sub(/^[^a-z]*/, "", tok)
                sub(/^(bash|sh)/, "", tok)
                sub(/^[ \t]+/, "", tok)
                while (tok ~ /^--?[A-Za-z-]*[ \t]/) {
                    sub(/^--?[A-Za-z-]*[ \t]+/, "", tok)
                }
                tok = unquote(tok)
                sub(/[^A-Za-z0-9_]$/, "", tok)
                printf "%d\tBASH\t%s\n", NR, tok
            }
            s = unquote($0)
            while (match(s, /(\{\{PLUGIN_ROOT\}\}|\$\{CLAUDE_PLUGIN_ROOT\}|\$CLAUDE_PLUGIN_ROOT|\$\{CLAUDE_SKILL_DIR\}|\$CLAUDE_SKILL_DIR)\/[A-Za-z0-9_.\/-]*\.sh/)) {
                printf "%d\tREF\t%s\n", NR, substr(s, RSTART, RLENGTH)
                s = substr(s, RSTART + RLENGTH)
            }
        }
    ' "$1"
}

# scan_notes <file>
#
# One record per fenced code block that runs `handoff-brief.sh note` with
# something chained to it: "<line>\tNOTE\t<how>", where line is the note
# command's first line and how is `block` (the block holds another command)
# or `line` (the command itself carries a chaining operator). A block opens on
# a line starting with ``` or ~~~, indentation allowed, and closes on the next
# line starting with the same three characters. Inside it, a line ending in
# `\` is joined to the next, and blank lines and `#` comment lines are not
# commands. Quoted strings are set aside before the operator test, so a `|` or
# `;` inside an argument is not a chain; `<placeholder>` text is not one either,
# since only `<<` is looked for.
scan_notes() {
    awk -v Q="'" '
        function stripq(s) {
            gsub(/"[^"]*"/, "", s)
            gsub(Q "[^" Q "]*" Q, "", s)
            return s
        }
        function reset() {
            ncmd = 0; note_line = 0; note_cmd = ""; cur = ""; cur_line = 0
        }
        function end_cmd() {
            if (cur == "") return
            ncmd++
            if (note_line == 0 && cur ~ NOTE_RE) {
                note_line = cur_line
                note_cmd = cur
            }
            cur = ""
            cur_line = 0
        }
        function flush() {
            if (note_line == 0) return
            if (ncmd > 1) {
                printf "%d\tNOTE\tblock\n", note_line
            } else if (stripq(note_cmd) ~ /&&|[|][|]|;|[|]|<<|[$][(]/) {
                printf "%d\tNOTE\tline\n", note_line
            }
        }
        BEGIN {
            NOTE_RE = "handoff-brief[.]sh[\"" Q "]?[ \t]+note([ \t]|$)"
            fence = ""
            reset()
        }
        {
            t = $0
            sub(/^[ \t]+/, "", t)
            if (fence == "") {
                if (t ~ /^(```|~~~)/) {
                    fence = substr(t, 1, 3)
                    reset()
                }
                next
            }
            if (index(t, fence) == 1) {
                end_cmd()
                flush()
                fence = ""
                reset()
                next
            }
            if (cur == "") {
                if (t == "" || t ~ /^#/) next
                cur_line = NR
            }
            cont = (t ~ /\\$/)
            if (cont) sub(/\\$/, "", t)
            cur = cur " " t
            if (!cont) end_cmd()
        }
        END {
            if (fence != "") {
                end_cmd()
                flush()
            }
        }
    ' "$1"
}

# resolve_ref <file> <token> -- the repository-relative script path, or empty.
resolve_ref() {
    local file="$1" token="$2" rest skill_dir
    case "$token" in
        '{{PLUGIN_ROOT}}/'*|'${CLAUDE_PLUGIN_ROOT}/'*|'$CLAUDE_PLUGIN_ROOT/'*)
            rest="${token#*/}"
            ;;
        '${CLAUDE_SKILL_DIR}/'*|'$CLAUDE_SKILL_DIR/'*)
            # The skill directory is skills/<name>; a file outside skills/ has
            # none, and its reference cannot resolve.
            case "$file" in
                skills/*/*) ;;
                *) return 0 ;;
            esac
            skill_dir="${file#skills/}"
            skill_dir="skills/${skill_dir%%/*}"
            rest="$skill_dir/${token#*/}"
            ;;
        *) return 0 ;;
    esac
    [ -f "$ROOT/$rest" ] && printf '%s' "$rest"
    return 0
}

# report <rule> <file> <line> <subject> <message...>
report() {
    local rule="$1" file="$2" lineno="$3" subject="$4"
    shift 4
    allowlist_has "$rule" "$file" "$subject" && return 0
    first_report "$rule" "$file" "$subject" || return 0
    echo "FAIL: $file:$lineno [$rule] $subject"
    local m
    for m in "$@"; do
        echo "  $m"
    done
    errors=$((errors + 1))
}

check_file() {
    local file="$1"
    local lineno kind token rel mode

    while IFS="$TAB" read -r lineno kind token; do
        [ -n "$kind" ] || continue
        case "$kind" in
            BASH)
                report "$RULE_BASH" "$file" "$lineno" "$token" \
                    "The directive runs the script through an interpreter. A worktree-isolated" \
                    "session refuses that command line; the same call by path passes." \
                    "Fix: drop the interpreter and run the script by a root-anchored path" \
                    "({{PLUGIN_ROOT}}/, \${CLAUDE_PLUGIN_ROOT}/, \${CLAUDE_SKILL_DIR}/), including in" \
                    "any allowed-tools pattern that matches the call."
                ;;
            REF)
                rel=$(resolve_ref "$file" "$token")
                if [ -z "$rel" ]; then
                    case "$token:$file" in
                        *CLAUDE_SKILL_DIR*:skills/*/*)
                            report "$RULE_UNRESOLVED" "$file" "$lineno" "$token" \
                                "No file at this path in the tree, so its exec bit and interpreter" \
                                "cannot be checked. Fix the path, or defer it with an issue." ;;
                        *CLAUDE_SKILL_DIR*)
                            report "$RULE_UNRESOLVED" "$file" "$lineno" "$token" \
                                "CLAUDE_SKILL_DIR names the skill directory, and this file is not" \
                                "inside one (skills/<name>/). Use a \${CLAUDE_PLUGIN_ROOT}/ path." ;;
                        *)
                            report "$RULE_UNRESOLVED" "$file" "$lineno" "$token" \
                                "No file at this path in the tree, so its exec bit and interpreter" \
                                "cannot be checked. Fix the path, or defer it with an issue." ;;
                    esac
                    continue
                fi
                mode=$(git -C "$ROOT" ls-files -s -- "$rel" | awk 'NR == 1 { print $1 }')
                if [ -z "$mode" ]; then
                    report "$RULE_EXEC" "$file" "$lineno" "$token" \
                        "$rel is not committed, so the mode it ships with is unknown." \
                        "Fix: commit it with the executable bit (mode 100755)."
                elif [ "$mode" != "100755" ]; then
                    report "$RULE_EXEC" "$file" "$lineno" "$token" \
                        "$rel is committed as $mode, not 100755. A directive runs it by" \
                        "path, which needs the executable bit." \
                        "Fix: git update-index --chmod=+x $rel"
                fi
                case "$(head -n 1 "$ROOT/$rel")" in
                    *"$CR"*)
                        report "$RULE_SHEBANG" "$file" "$lineno" "$token" \
                            "$rel has a carriage return on its #! line (CRLF line endings)." \
                            "Run by path, the kernel looks for an interpreter whose name ends" \
                            "in a CR, finds none, and the call exits 127." \
                            "Fix: convert it to LF line endings (.gitattributes pins *.sh to LF)."
                        ;;
                    '#!'*) ;;
                    *)
                        report "$RULE_SHEBANG" "$file" "$lineno" "$token" \
                            "$rel has no #! line. Run by path, it would not name its interpreter." \
                            "Fix: start it with #!/usr/bin/env bash"
                        ;;
                esac
                ;;
            NOTE)
                if [ "$token" = block ]; then
                    report "$RULE_NOTE" "$file" "$lineno" "handoff-brief.sh note" \
                        "The code block that runs handoff-brief.sh note holds another command too." \
                        "A block reads as one shell step, and submitted as one command line it can" \
                        "sit on a permission prompt with nobody there to answer it." \
                        "Fix: keep the registration alone in its block; say in prose to write the" \
                        "note with the file-writing tool first and to remove it as a separate step."
                else
                    report "$RULE_NOTE" "$file" "$lineno" "handoff-brief.sh note" \
                        "The handoff-brief.sh note command chains another command onto it" \
                        "(&&, ||, ;, |, << or \$( outside a quoted string)." \
                        "Fix: run the registration as a command of its own, with nothing chained" \
                        "before or after it, and put anything else in a step of its own."
                fi
                ;;
        esac
    done <<EOF
$(scan_file "$ROOT/$file")
$(scan_notes "$ROOT/$file")
EOF
}

# -- main --------------------------------------------------------------------

allowlist_load "$ALLOWLIST" file \
    "$RULE_BASH" "$RULE_EXEC" "$RULE_SHEBANG" "$RULE_UNRESOLVED" "$RULE_NOTE"
errors=$((errors + allowlist_rejected))

FILES=$(git -C "$ROOT" ls-files -- skills references .claude/shirabe-extensions \
        CLAUDE.md AGENTS.md \
    | grep -E '\.md$' \
    | grep -vE '^skills/[^/]+/evals/' || true)

checked=0
while IFS= read -r file; do
    [ -n "$file" ] || continue
    checked=$((checked + 1))
    check_file "$file"
done <<EOF
$FILES
EOF

if [ "$errors" -gt 0 ]; then
    echo ""
    echo "check-directive-invocations: $errors finding(s) across $checked file(s)"
    exit 1
fi

echo "check-directive-invocations: OK ($checked directive file(s) checked)"
exit 0
