# handoff-case.sh -- sourced by the script cases that check what one skill
# passes to another it starts. It reads a skill's own files and runs the
# commands they state, so a case never needs a copy of a name.
#
# Usage, after the case has sourced koto-test-guard.sh (it needs
# KOTO_TEST_GUARD_DIR) and set HANDOFF to the hand-off its failures name, and
# TOPIC to the topic slug if it calls scratch_repo or run:
#
#     . "$(dirname "$0")/../lib/handoff-case.sh" || exit 1
#
# Functions:
#   ok, bad, die     a pass line; a failure line naming $HANDOFF; a failure
#                    that ends the case
#   section, fenced, spans, items, flat
#                    read a part of a skill's file (each says how below)
#   only             the one distinct line of a list, or the case ends
#   scratch_repo     an empty git repository to run in
#   run              run a command lifted from a skill's file
#   why              the exit status and stderr of the last run, for a message
#
# Set for the case: ROOT, the repository; WORK, a scratch directory; REPO, the
# scratch repository in it; ONLY, what `only` found; OUT and RC, the output and
# exit status of the last run; FAILED, 1 once a check has failed.
#
# A command, passage or name that isn't where it was read from is a failure,
# never a skip. The case ends with `exit "$FAILED"`.
#
# scripts/cases/charter-handoff.sh is older than this file and has its own
# copies of section, spans, only and run: a fix to one here may be due there.
#
# bash 3.2 floor.

FAILED=0
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s: %s\n' "$HANDOFF" "$*"; FAILED=1; }
die() { bad "$*"; exit 1; }

for _tool in koto git jq awk grep sed sort mktemp; do
    command -v "$_tool" >/dev/null 2>&1 || die "$_tool is not on PATH, so nothing was checked"
done

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P) || exit 1
WORK=$(mktemp -d "$KOTO_TEST_GUARD_DIR/handoff-case.XXXXXX") || die "no scratch directory"
REPO="$WORK/repo"

# ------------------------------------------------------- reading the files

# section <file> <start regex> <end regex>: the first line matching start and
# those after it, up to the next line matching end. Neither match counts
# inside a fenced block. The regexes go in by the environment, since awk's -v
# would eat their backslashes.
section() {
    [ -f "$ROOT/$1" ] || return 0
    CASE_START="$2" CASE_STOP="$3" awk '
        BEGIN { start = ENVIRON["CASE_START"]; stop = ENVIRON["CASE_STOP"] }
        /^[ \t]*```/ { fence = !fence }
        on && !fence && $0 ~ stop { exit }
        !on && !fence && $0 ~ start { on = 1 }
        on { print }
    ' "$ROOT/$1"
}

# fenced: the lines inside the fenced blocks of the text on stdin.
fenced() { awk '/^[ \t]*```/ { fence = !fence; next } fence { print }'; }

# spans: the inline code spans of the text on stdin, one per line. A span may
# wrap over a line end; fenced blocks are dropped.
spans() {
    awk '
        /^[ \t]*```/ { fence = !fence; next }
        !fence { text = text " " $0 }
        END {
            n = split(text, part, "`")
            for (i = 2; i <= n; i += 2) {
                gsub(/[ \t]+/, " ", part[i])
                sub(/^ /, "", part[i]); sub(/ $/, "", part[i])
                print part[i]
            }
        }'
}

# items: each `- ` list item of the text on stdin, on one line.
items() {
    awk '
        function flush() { if (item != "") print item; item = "" }
        /^ *- / { flush(); item = $0; next }
        /^ +[^ ]/ && item != "" { sub(/^ +/, " "); item = item $0; next }
        { flush() }
        END { flush() }'
}

flat() { tr '\n' ' ' | tr -s ' '; }

# only <what> <where> <lines>: the lines, when there is exactly one distinct
# line; otherwise the case ends. Called in the main shell; sets ONLY.
ONLY=""
only() {
    ONLY=$(printf '%s\n' "$3" | sort -u | sed '/^$/d')
    [ -n "$ONLY" ] || die "$2 no longer gives $1"
    [ "$(printf '%s\n' "$ONLY" | wc -l)" -eq 1 ] \
        || die "$2 gives $1 more than one way: $(printf '%s' "$ONLY" | tr '\n' ';')"
}

# ------------------------------------------------------ running what they say

scratch_repo() {
    {
        git init -q "$REPO" \
            && git -C "$REPO" checkout -q -b "docs/$TOPIC" \
            && git -C "$REPO" -c user.name=case -c user.email=case@example.invalid \
                commit -q --allow-empty -m "scratch"
    } >"$WORK/err" 2>&1 || die "no scratch repository: $(cat "$WORK/err")"
}

# run <command text> [<placeholder>=<value>]...: fill in the placeholders and
# run it in the scratch repository, stdin passed on. The topic's placeholder,
# <topic> or {{TOPIC}}, is always $TOPIC. Only koto and a tracked script of
# the plugin run, split on spaces and never through a shell. OUT and RC hold
# the result.
OUT=""; RC=0
run() {
    local text="$1" command="$1" word pair filled=() script="" braced='{{TOPIC}}'
    shift
    case "$text" in
        '"${CLAUDE_PLUGIN_ROOT}/'*) text=${text#'"${CLAUDE_PLUGIN_ROOT}/'}; script=${text%%'"'*} ;;
        '"{{PLUGIN_ROOT}}/'*) text=${text#'"{{PLUGIN_ROOT}}/'}; script=${text%%'"'*} ;;
        "koto "*) filled=(koto); text=${text#koto } ;;
        *) die "not a command this case runs: $command" ;;
    esac
    if [ -n "$script" ]; then
        git -C "$ROOT" ls-files --error-unmatch -- "$script" >/dev/null 2>&1 \
            || die "no such script as $script, in: $command"
        filled=("$ROOT/$script"); text=${text#*'"'}
    fi
    set -f
    for word in $text; do
        for pair in "$@"; do
            [ "$word" != "${pair%%=*}" ] || { word=${pair#*=}; break; }
        done
        word=${word//<topic>/$TOPIC}
        word=${word//$braced/$TOPIC}
        case "$word" in
            *[!A-Za-z0-9._/-]*) die "can't fill in [$word] of: $command" ;;
        esac
        filled+=("$word")
    done
    set +f
    RC=0
    OUT=$(cd "$REPO" && "${filled[@]}" 2>"$WORK/err") || RC=$?
}
why() { printf 'exit %s%s' "$RC" "$(sed 's/^/; /' "$WORK/err" | tr '\n' ' ')"; }
