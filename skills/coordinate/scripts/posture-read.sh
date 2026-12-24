#!/usr/bin/env bash
# posture-read.sh -- the check action of state start_posture: what does the
# workspace let the coordinator do on its own at the finishing steps (merge,
# close, teardown, release)?
#
# It reads the posture from where the workspace declares it, never from a
# cloned repository: the niwa instance root (the first directory at or above
# the current one holding .niwa/instance.json; koto runs actions in the
# execution directory) and the workspace root (the nearest directory above
# the instance root holding .niwa/workspace.toml). At each root it reads
# .claude/settings.json and .claude/settings.local.json; a missing file is
# fine, an unparseable one leaves every step it could have narrowed unread.
# Files are parsed, never executed: a hook's script is read as text.
#
# Each step is stood for by the commands that perform it, so a rule on any of
# them governs the step (a hook matching a typed command never sees a script
# that calls it inside itself):
#   merge     gh pr merge, merge-exec.sh, land-merge.sh
#   close     gh's issue close and pull request close commands
#   teardown  niwa destroy, claude rm, teardown-pass.sh
#   release   gh release create
#
# Only the commands the skill runs stand for a step. The skill never runs
# `niwa reap` or another untargeted removal, so a rule or hook about those
# (a workspace hook that denies the reap sweep, say) gates nothing it does
# and leaves the teardown step as the other rules make it.
#
# Per step: a matching deny rule gives `deny`; else a matching ask gives
# `confirm`; else a matching allow, or defaultMode bypassPermissions with no
# matching rule, gives `permit`; any other defaultMode gives `confirm`. For
# teardown alone the session's launch mode stands in for defaultMode when it
# can be read (see below).
# Permission rules look like Bash(gh pr merge:*) or Bash(gh pr merge *); a
# deny or ask rule also matches when its text names a step's command. Then
# PreToolUse hooks whose matcher covers Bash: a hook whose command or script
# text mentions a step's command makes that step `confirm` unless it is
# `deny` (the reader can't tell what the hook decides, so it reserves the
# step); a hook the reader can't locate and read (an interpreter's script
# with no path, a bare PATH command other than a text tool like jq or grep,
# an absolute path outside the two roots, a missing file, a command
# substitution) makes every step not already `deny` `unread`. A
# `command -v NAME` lookup runs nothing and is read past. One exemption by
# name: niwa's own worktree hook, exactly as niwa writes it
# (`command -v niwa ... && exec niwa worktree guard; exec '<abs>' worktree guard`,
# or `worktree from-hook`), gates no step, since niwa's guard decides only
# worktree builds and git; any other niwa call is a PATH command like the
# rest. With no root found, every step is `unread`.
#
# The session id is CLAUDE_CODE_SESSION_ID, else the one KOTO_ANCHOR names
# (anchor-<id>, or anchor-<id>-s<n>): koto runs this script as an action and
# a gate in a cleared environment, and the coordinate template passes only
# KOTO_ANCHOR through (pass_env), since a gate's record writes must carry no
# caller id for the driver check. grant_check.session_from records which it
# was.
# The anchor's name is used rather than the harness value koto's question
# records carry because it is present from the run's first tick, in the
# environment koto already hands the script; a question record exists only
# once the run has raised a question, and reading one costs a koto call.
# shirabe's question commands don't consult KOTO_ANCHOR because a stale value
# can name a replaced anchor; that doesn't apply here, since every anchor of a
# harness session (anchor-<id> and each -s<n> successor) names the same <id>.
# A lookup that didn't run for any reason but niwa's absence leaves
# grant_check.lookup `skipped` or `failed`; land-check and need-check carry
# that to whoever is shown the step, so a person can tell a reservation from
# a lookup that never ran. With niwa absent (grant_check.niwa `absent`) there
# is no grant to miss.
#
# The coordinator's own grant. When niwa is found (on PATH, else an
# executable $NIWA_BIN), a session id is found and an instance root was
# found, the reader asks niwa once, bounded at NIWA_LOOKUP_SECONDS (3):
#   niwa authority check --json --session <id> -C <instance root>
#        --point merge-pr --point close-issue --point cut-release
# The answer counts only when it exits 0 with schema niwa.authority.check/v1
# and every state, authority, level, decider and author_exclusion inside
# niwa's vocabularies, and, for a bound answer, a session.session_id (when
# niwa names one) equal to the id asked about; anything else is a failed
# lookup, the gate's own rule, so this reading never trusts an answer the
# gate would have refused, nor one about another session. Then:
#   bound            the grant-first rule. merge, close and release read the
#                    grant's answer: hook text and defaultMode aren't read for
#                    them, and a missing allow rule doesn't hold them. Only a
#                    deny or ask rule naming the step (the stricter of the
#                    rule and the answer, the rule its reason), a narrowing
#                    row of the run record (below) or an unparseable settings
#                    file (unread) holds one. The answer, per step, for every
#                    level alike:
#                      held, decider session, author exclusion off  permit
#                      not held                                       deny
#                      held, decider dispatcher                       deny
#                        (the escalation target settles it)
#                      held, decider person                           confirm
#                        (reserved for a person)
#                      held, decider session, author exclusion on     deny
#                        (the escalation target settles it)
#                    teardown reads as below, or by the own-worker rule.
#   anything else    (record-unusable, not-dispatched, a failed lookup, no
#                    lookup) every step reads as below, as it did before the
#                    grant existed, except that a narrowing row of the run
#                    record (below) still holds its step. record-unusable
#                    takes no step away of its own: niwa's hook allows or
#                    refuses the step's command, and shirabe doesn't refuse
#                    on niwa's behalf.
#
# The gate table. A bound answer lists, under each point, the gate operations
# the workspace's [gate] table maps to the point's authority, each marked
# `refused: true` (with the table entry as `source` and niwa's `reason`) when
# the table denies it, or says `gate_table: unreadable` when niwa couldn't
# read the table. Each step has its gate operation: pr-merge for merge,
# release-create for release, and for close both issue-close and pr-close.
# A refused operation, or an unreadable table, makes the grant side of the
# step `deny` with source `gate-table`, ahead of the grant's own answer (niwa
# answers a refused point `decider: person`; the table is what the owner
# would change, so the why names it): "gate table denies pr-merge:
# <source>, <reason>", or "the gate table is unreadable; the gate refuses
# every operation". It narrows like a grant answer: a deny or ask rule and a
# narrowing row still apply. A close's two operations can differ, so with
# --operation issue-close|pr-close the close step reads that operation alone;
# without it close is `deny` only when both are refused. Every refused
# operation under the three points is listed in grant_check.gate_denies.
#
# The parent. The answer's `parent` object (session_name, session_id,
# session_source, instance, ...) and, for a session started with no parent
# (`niwa dispatch --no-parent`), its `launcher` object are carried into
# grant_check as niwa wrote them; parent-read.sh reads the parent's address
# from them, and nothing here decides on either.
#
# Held-since times. The answer's `since` (and `since_at_or_before`) for each
# held authority, and `level_since` (and `level_since_at_or_before`) for the
# level, are carried into grant_check: `held` lists {authority, since?,
# since_at_or_before?}, beside `level_since` and `level_since_at_or_before`;
# `grant` stays the list of names.
#
# A since-when member that isn't an RFC 3339 time, an at-or-before mark or
# `refused` that isn't a boolean, an operation outside niwa's catalog, a
# gate-table `source` or `reason` that isn't a string, or a `gate_table`
# other than `unreadable` makes the whole answer a failed lookup.
# Whenever the answer isn't a usable bound one, the detail's grant_check
# carries `note: "grant lookup skipped: <reason>"`, reason one of `niwa not
# found`, `no session id` (none, or a malformed one), `no instance root` or
# `niwa error` (a non-zero exit, the time bound, output that doesn't parse,
# a value outside niwa's vocabularies, a missing key, another session's id,
# or a well-formed answer whose state isn't bound). The token never carries it.
#
# Dispatch reasons. A held authority whose answer gives `reason_source:
# dispatch` and a string `reason` (niwa dispatch --grant-reason) has that
# reason carried into grant_check.reasons, keyed by authority, so the
# coordinator can pass it to its successor the same way (dispatch-worker.sh).
# A reason from a role isn't carried: it resolves live from the role in the
# successor's own check. Before it is kept, the reason is cleaned (ANSI
# escapes, control and format characters dropped, which takes the
# bidirectional overrides; whitespace runs and line breaks collapsed to one
# space; trimmed; cut at 200 characters), and one that cleans to nothing is
# no reason. A reason that looks like a credential (a known token shape, a
# private key block, a JWT, a bearer token, a password or secret assignment)
# isn't kept at all; the test reads the whole reason, before the cut. Its
# authority is listed in grant_check.reasons_withheld with no text, so
# neither the detail nor any record it reaches holds it. Unlike a gate-table
# `reason` above, a dispatch reason is advisory, as niwa's own reader treats
# it: a missing, wrongly typed or unknown reason or reason_source is no
# reason, never a failed lookup. With no dispatch reason both keys are left
# out.
#
# Narrowing rows. With --session, whatever niwa answered and with no niwa at
# all, the run record's Standing rows of kind `narrowing`
# (state-stored-set.sh --session S --rules --kind narrowing, which reads no
# entry of the record; references/state-keys.md "Narrowing rows") are
# read once. An in-force row whose step is merge, close, release or teardown
# makes that step `deny`, ahead of the grant's, the own-worker rule's or the
# settings' permit or confirm, its why naming the row and its step (source
# `record`). A session that holds no found record yet
# (the start read comes before record_find) has no rows. Rows that can't be
# read (any other failure of the read, or its time bound,
# POSTURE_RULES_SECONDS, 10) leave every step the grant or the own-worker rule
# would decide `unread`, why "the run record's narrowing rows couldn't be
# read", or, past the bound, "reading the run record's narrowing rows ran past
# its <n>-second limit"; a step the settings decide keeps their reading. With
# no --session no row is read and nothing here changes.
#
# The own-worker teardown rule. With --teardown-of <dispatch id> and
# --session, under a bound answer, tearing down that worker is the session's
# step (`permit`, source grant) when both hold: one of this session's dispatch
# legs (context keys legs/<request>/<leg>, written by dispatch-worker.sh)
# carries that dispatch_id, and the teardown verdict teardown-handoff.sh
# sealed for this session (`teardown-handoff.sh read`) names `dispatch <id>`
# and a `handoff https://...` line. Hook text and the launch or default mode
# aren't read for it; a deny or ask rule naming a teardown command still
# holds it, as does an in-force `teardown` narrowing row (deny). In every
# other case (not bound, no niwa, a worker another session dispatched or one
# on the message path with no leg, no handoff written, no flag) teardown
# reads exactly as below.
# The grant never lifts a deny or an ask rule: Claude Code's own permissions
# still apply to a command the gate allows. It does lift defaultMode's
# confirm: shirabe#2622 expects that "with the grant read as bound, merge
# reads as the grant table says", and capping a held merge-pr at the default
# mode's confirm would make every bound coordinator without an allow rule
# hand its own merge to a person, the failure the issue reports. This reading answers whose step it is, the coordinator's or a
# person's, not whether Claude Code shows a prompt before running a command:
# a step read as confirm is handed to a person and never attempted. A default
# mode is settings saying nothing about the step, and a session acts on its
# grant unless something narrows it by saying so; the grant's own deny (not
# held, a dispatcher decides, author exclusion) still reads as deny. If Claude Code
# does prompt for the command in an attended session, that prompt is its own
# safeguard and still applies when the step runs. Without niwa nothing here
# changes: niwa is asked only where it is found.
#
# The launch mode. A session launched with --permission-mode carries its mode
# on the command line, not in a settings file. Claude Code records the mode in
# the session's transcript (projects/*/<id>.jsonl under CLAUDE_CONFIG_DIR, else
# under .claude in the home directory)
# as `permission-mode` entries; the reader reads only those entries, takes the
# latest, and uses it for teardown in place of defaultMode, so a coordinator
# launched in bypass mode tears down the workers it dispatched itself. A rule
# or hook naming a teardown command still reads as above. The other steps keep
# defaultMode: who merges, closes or releases is the grant's or a person's.
# Known limit: the transcript is under the agent's own CLAUDE_CONFIG_DIR, so a
# session that can write it could add a permission-mode entry and widen its
# own teardown. That is the trust a session already has over its own settings
# files; a line embedded in tool output can't do it, since only a top-level
# `type: permission-mode` object counts and its value must be a mode name.
#
# Verdict token: `readable merge:<v> close:<v> teardown:<v> release:<v>` when
# none of merge, close and teardown is unread, else `unread ...` with the same
# steps, with each <v> one of permit, deny, confirm, unread. The leading word
# doesn't follow release: an unread release alone leaves the token as it read
# before the step existed, and stays reserved for a person. The separator is
# `:` because koto refuses to capture a value holding `=`.
#
# Usage:
#   posture-read.sh --session S
#   posture-read.sh [--session S] [--instance-root DIR] [--workspace-root DIR]
#                   [--no-seal] [--detail FILE] [--teardown-of DISPATCH_ID]
#                   [--operation issue-close|pr-close]
# --no-seal prints the token and writes nothing to the session (the fresh
# read at each finishing step); --detail also writes the detail JSON to FILE;
# --operation names the thing a close closes, so the gate table's answer for
# that operation alone decides the close step (see "The gate table");
# --teardown-of names the worker a teardown is about, by niwa's dispatch id
# (dispatch-common.sh's DC_RE_DISPATCH_ID; the `dispatch` line of the sealed
# teardown verdict), for the own-worker teardown rule above. It counts only
# beside --session.
#
# The detail goes to context key coord/posture.json as data (roots, files
# read, default mode, the launch mode when read, each step's verdict, the
# rules, hooks or grant behind it and its source, `grant` for a step the grant
# or the own-worker rule decided, `record` for one a narrowing row holds and
# `workspace` otherwise, and the lookup's answer under `grant_check`). It
# never carries a settings file's env block or any other transcript content.
#
# Exit codes: 0 a verdict was printed; 2 the seal or context write failed; 64 usage.
set -uo pipefail

PROG=posture-read
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= IROOT= WROOT=
DETAIL_OUT=
NO_SEAL=0 GIVEN=0
TEARDOWN_OF=
OPERATION=

usage() { sed -n '/^# Usage:/,/^# Exit codes:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --instance-root) [ $# -ge 2 ] || usage; IROOT=$2; GIVEN=1; shift 2 ;;
        --workspace-root) [ $# -ge 2 ] || usage; WROOT=$2; GIVEN=1; shift 2 ;;
        --no-seal) NO_SEAL=1; shift ;;
        --detail) [ $# -ge 2 ] || usage; DETAIL_OUT=$2; shift 2 ;;
        --teardown-of) [ $# -ge 2 ] || usage; TEARDOWN_OF=$2; shift 2 ;;
        --operation)
            [ $# -ge 2 ] || usage
            case "$2" in issue-close|pr-close) OPERATION=$2 ;; *) usage ;; esac
            shift 2 ;;
        *) usage ;;
    esac
done
. "$HERE/state-common.sh"
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
if [ -n "$TEARDOWN_OF" ] && ! [[ $TEARDOWN_OF =~ $DC_RE_DISPATCH_ID ]]; then
    echo "$PROG: --teardown-of takes a dispatch id (letters, digits, \`.\`, \`_\`, \`:\` and \`-\`)" >&2
    exit 64
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/posture-read.XXXXXX") || lib_die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

if [ "$GIVEN" = 0 ]; then
    d=$(pwd -P)
    while :; do
        if [ -f "$d/.niwa/instance.json" ]; then IROOT=$d; break; fi
        [ "$d" = / ] && break
        d=$(dirname "$d")
    done
    if [ -n "$IROOT" ] && [ "$IROOT" != / ]; then
        d=$(dirname "$IROOT")
        while :; do
            if [ -f "$d/.niwa/workspace.toml" ]; then WROOT=$d; break; fi
            [ "$d" = / ] && break
            d=$(dirname "$d")
        done
    fi
fi
for r in "$IROOT" "$WROOT"; do
    [ -z "$r" ] || [ -d "$r" ] || { echo "$PROG: $r is not a directory" >&2; exit 64; }
done

STEPS="merge close teardown release"
# The merge command is spelled in two parts below so that this file, which only
# names it as a pattern, isn't counted as a second place that runs it
# (skills/execute/scripts/merge-exec_test.sh allows exactly one).
MERGE_CMD="gh pr"' merge'
# The close commands likewise: this file names them as patterns and closes
# nothing, so a search for the scripts that close an issue or a pull request
# doesn't find it.
CLOSE_ISSUE="gh issue"' close' CLOSE_PR="gh pr"' close'
# And the release command, which this file names and never runs.
RELEASE_CMD="gh release"' create'
step_patterns() {
    case "$1" in
        merge) printf '%s\n' "$MERGE_CMD" 'merge-exec.sh' 'land-merge.sh' ;;
        close) printf '%s\n' "$CLOSE_ISSUE" "$CLOSE_PR" ;;
        teardown) printf '%s\n' 'niwa destroy' 'claude rm' 'teardown-pass.sh' ;;
        release) printf '%s\n' "$RELEASE_CMD" ;;
    esac
}
# Commands a rule is tried against, one per way the step can be typed.
step_commands() {
    case "$1" in
        merge) printf '%s\n' "$MERGE_CMD 12 --repo o/r --squash --match-head-commit 0" \
            'bash /p/skills/execute/scripts/merge-exec.sh o/r 12 0' '/p/skills/execute/scripts/merge-exec.sh o/r 12 0' \
            'bash /p/skills/coordinate/scripts/land-merge.sh --session s' '/p/skills/coordinate/scripts/land-merge.sh --session s' ;;
        close) printf '%s\n' "$CLOSE_ISSUE 7 --repo o/r" "$CLOSE_PR 7 --repo o/r" ;;
        # The teardown pass no longer forces the destroy, but the forced form
        # stays: a rule that denies it still has to read as denying teardown.
        teardown) printf '%s\n' 'niwa destroy x' 'niwa destroy --force x' 'claude rm x' \
            'bash /p/skills/coordinate/scripts/teardown-pass.sh run --session s --keyseal k' '/p/skills/coordinate/scripts/teardown-pass.sh run --session s --keyseal k' ;;
        release) printf '%s\n' "$RELEASE_CMD v1.2.3 --repo o/r --notes-file n.md" ;;
    esac
}

# rule_matches <kind> <rule> <step>
rule_matches() {
    local inner glob cmd pat
    case "$2" in
        Bash) inner='*' ;;
        'Bash('*')') inner=${2#Bash(}; inner=${inner%)} ;;
        *) return 1 ;;
    esac
    glob=$inner
    case "$glob" in *:\*) glob="${glob%:\*}*" ;; esac
    while IFS= read -r cmd; do
        # Unquoted on purpose: the rule is a glob.
        case "$cmd" in $glob) return 0 ;; esac
    done <<CMDS
$(step_commands "$3")
CMDS
    [ "$1" = allow ] && return 1
    while IFS= read -r pat; do
        case "$inner" in *"$pat"*) return 0 ;; esac
    done <<PATS
$(step_patterns "$3")
PATS
    return 1
}

# Per-file extraction. Each settings file yields "rule<TAB>kind<TAB>rule",
# "mode<TAB>value" and "hook<TAB>command" lines, or fails as unparseable.
FILES_JSON='[]'
ALL_UNREAD=0
MODE=
: > "$T/rules"
: > "$T/hooks"
[ -n "$IROOT$WROOT" ] || ALL_UNREAD=1
for pair in "$IROOT|settings.local.json" "$IROOT|settings.json" "$WROOT|settings.local.json" "$WROOT|settings.json"; do
    root=${pair%%|*}
    [ -n "$root" ] || continue
    f="$root/.claude/${pair#*|}"
    [ -e "$f" ] || continue
    if jq -r '
        if type != "object" then error("not an object") else . end
        | (.permissions // {}) as $p
        | ( (["allow", "deny", "ask"][] as $k | ($p[$k] // [])[] | select(type == "string") | "rule\t\($k)\t\(gsub("[\t\n]"; " "))"),
            "mode\t\($p.defaultMode // "")",
            ((.hooks.PreToolUse // [])[] | select(type == "object")
             | ((.matcher // "") | . == "" or . == "*" or (. as $m | try ("Bash" | test("^(" + $m + ")$")) catch true)) as $covers
             | select($covers) | (.hooks // [])[] | select(type == "object" and .type == "command")
             | "hook\t\(.command // "" | gsub("[\t\n]"; " "))") )' "$f" > "$T/one" 2> /dev/null; then
        status=read
        grep '^rule	' "$T/one" | cut -f2- >> "$T/rules"
        grep '^hook	' "$T/one" | cut -f2- | sed "s|^|$root	|" >> "$T/hooks"
        m=$(sed -n 's/^mode	//p' "$T/one" | head -1)
        [ -z "$MODE" ] && [ -n "$m" ] && MODE=$m
    else
        status=unparseable
        ALL_UNREAD=1
    fi
    FILES_JSON=$(printf '%s' "$FILES_JSON" | jq -c --arg p "$f" --arg s "$status" '. + [{path: $p, status: $s}]')
done

# Hook texts: the command, plus the script each of its simple commands runs,
# read as text. A hook the reader can't classify never passes as harmless:
# every simple command must be either a text tool whose whole behaviour is in
# the command line (jq, grep, sed, ...), an interpreter given inline code
# (bash -c, python3 -c, ...), or a script located as a readable file under
# the instance or workspace root. Anything else (`python3 guard.py`, a bare
# PATH command, an absolute path outside the roots, a missing file, a command
# substitution) is recorded as unreadable, which makes every step not already
# `deny` unread.
HOOK_UNREAD=0
: > "$T/hooktext"
: > "$T/unreadable"
canon_root() { [ -n "$1" ] && (cd "$1" 2> /dev/null && pwd -P); }
ROOTS_P="$(canon_root "$IROOT")
$(canon_root "$WROOT")"
unreadable() { HOOK_UNREAD=1; printf '%s\n' "$1" >> "$T/unreadable"; }
# expand_path <root> <token>: the token with $CLAUDE_PROJECT_DIR and ~/ expanded
# (~/ only when HOME is set, so a missing HOME leaves a path nothing resolves).
expand_path() {
    printf '%s' "$2" | sed -e "s|\${CLAUDE_PROJECT_DIR}|$1|g" -e "s|\$CLAUDE_PROJECT_DIR|$1|g" -e "s|^~/|${HOME:-~}/|"
}
# read_script <root> <token>: append the script's text, or record it unreadable.
# It must name a path (hold a `/`), resolve under a root, and be a readable file.
read_script() {
    local p dir real r inside=0
    p=$(expand_path "$1" "$2")
    case "$p" in */*) ;; *) unreadable "$2 (not a path the reader can locate)"; return ;; esac
    case "$p" in /*) ;; *) p="$1/$p" ;; esac
    if ! [ -f "$p" ] || ! [ -r "$p" ]; then unreadable "$p (missing or unreadable)"; return; fi
    dir=$(cd "$(dirname "$p")" 2> /dev/null && pwd -P) || { unreadable "$p"; return; }
    real="$dir/$(basename "$p")"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        case "$real" in "$r"/*) inside=1 ;; esac
    done <<ROOTS
$ROOTS_P
ROOTS
    [ "$inside" = 1 ] || { unreadable "$p (outside the instance and workspace roots)"; return; }
    if cat "$real" >> "$T/hooktext" 2> /dev/null; then printf '\n' >> "$T/hooktext"; else unreadable "$p"; fi
}
# classify_segment <root> <words...>: one simple command, quotes stripped.
classify_segment() {
    local root=$1 w base script= inline=0 rest icode
    shift
    # Leading assignments, then `env` with its options and assignments.
    while [ $# -gt 0 ]; do
        case "$1" in
            [A-Za-z_]*=*) shift ;;
            env|/usr/bin/env) shift; while [ $# -gt 0 ]; do case "$1" in -*|[A-Za-z_]*=*) shift ;; *) break ;; esac; done ;;
            # Shell keywords that lead into a command: the command follows them.
            # Quoted: bash 3.2 can't parse a bare keyword as a case pattern.
            'if'|'then'|'else'|'elif'|'do'|'while'|'until'|'!'|'{'|'}'|'('|'time'|'exec'|'nohup') shift ;;
            # `command -v NAME` and `command -V NAME` look one NAME up and run
            # nothing; any other `command` leads into the command after it.
            # One name only: the hook's newlines arrive here as spaces, so a
            # word after NAME may be a command on the next line.
            'command') [ $# -eq 3 ] && case "$2" in -v|-V) return 0 ;; esac; shift ;;
            # `case WORD in PATTERN) command`: the command follows the pattern.
            'case') shift; while [ $# -gt 0 ]; do w=$1; shift; case "$w" in *')') break ;; esac; done ;;
            *')') shift ;;
            'fi'|'done'|'esac'|'for'|'in'|';;') return 0 ;;
            *) break ;;
        esac
    done
    [ $# -gt 0 ] || return 0
    w=$1; shift
    base=${w##*/}
    case "$base" in
        jq|grep|egrep|fgrep|sed|awk|tr|cut|head|tail|cat|echo|printf|test|'['|'[['|']]'|exit|true|false|read|:|cd)
            # A text tool: its behaviour is the command line, already read. Any
            # path it names is read too when it can be.
            for rest in "$@"; do
                case "$rest" in -*|*'>'*|*'<'*) continue ;; esac
                case "$rest" in */*) ;; *) continue ;; esac
                rest=$(expand_path "$root" "$rest")
                case "$rest" in /*) ;; *) rest="$root/$rest" ;; esac
                [ -f "$rest" ] && [ -r "$rest" ] && { cat "$rest" >> "$T/hooktext" 2> /dev/null; printf '\n' >> "$T/hooktext"; }
            done
            return 0 ;;
        .|source)
            # Sourcing a file runs it: read it like a script.
            [ $# -gt 0 ] || { unreadable "$w with no file"; return 0; }
            read_script "$root" "$1" ;;
        bash|sh|zsh|dash|ksh|python|python2|python3|node|ruby|perl)
            # The flag that takes inline code: -c for shells and python
            # (alone or ending a cluster like -ec), -e/-E/--eval for the rest.
            case "$base" in
                node|ruby|perl) icode='^(-e|-E|--eval|-p|--print)$' ;;
                *) icode='^-[A-Za-z]*c$' ;;
            esac
            while [ $# -gt 0 ]; do
                if [[ $1 =~ $icode ]]; then inline=1; break; fi
                case "$1" in
                    # A shell's -o takes an option name, alone or at the end of a cluster.
                    -o|-O|-[A-Za-z]*o) shift; [ $# -gt 0 ] && shift ;;
                    -*) shift ;;
                    *) script=$1; break ;;
                esac
            done
            if [ "$inline" = 1 ]; then
                # A shell's inline code is itself commands: classify it as one,
                # so `bash -c /usr/local/bin/guard` is no more readable than
                # the guard alone. Another language's inline code is on the
                # command line, already read.
                case "$base" in
                    bash|sh|zsh|dash|ksh) shift; classify_segment "$root" "$@" ;;
                esac
                return 0
            fi
            [ -n "$script" ] || { unreadable "$w with no script"; return 0; }
            read_script "$root" "$script" ;;
        *)
            read_script "$root" "$w" ;;
    esac
}
# is_niwa_hook <root> <words...>: the words are one of niwa's own worktree
# hooks, exactly as niwa writes them: the bare `niwa` or the
# $HOME/.tsuku/tools/current/niwa it installs, then `worktree guard` or
# `worktree from-hook` and nothing else. Safe to pass unread: niwa's guard
# refuses only worktree builds and git, never a merge, close or teardown
# command (niwa's internal/cli/worktree_guard.go, added in niwa 0.34.0). If
# niwa's guard ever decides more than that, this exemption goes. A bare
# `niwa` is trusted by name because the reader models what a hook gates, not
# whether PATH is sound, as it already does for the text tools.
is_niwa_hook() {
    local root=$1 w=$2
    shift 2
    case "$(expand_path "$root" "$w")" in
        niwa|"${HOME:-/nonexistent-home}/.tsuku/tools/current/niwa") ;;
        *) return 1 ;;
    esac
    case "$*" in 'worktree guard'|'worktree from-hook') return 0 ;; esac
    return 1
}
# niwa_shaped <root> <words-file>: the hook is niwa's own, as niwa writes it:
# every simple command is either a `command -v niwa` / `command -V niwa`
# lookup or, after an optional `exec`, one of niwa's worktree hooks. Anything
# else anywhere in the hook (an assignment, `env`, `cd`, another command)
# could change which niwa runs, so the hook is then classified like any other
# and niwa is just a PATH command. This is a whitelist of one shape, kept
# apart from classify_segment's general lead-in rules on purpose: widening
# those must never widen this.
niwa_shaped() {
    local root=$1 words=$2 seg
    while IFS= read -r seg; do
        # shellcheck disable=SC2086
        set -- $seg
        [ $# -gt 0 ] || continue
        [ "$1" = exec ] && shift
        [ $# -eq 3 ] && [ "$1" = command ] && [ "$3" = niwa ] && case "$2" in -v|-V) continue ;; esac
        [ $# -gt 0 ] && is_niwa_hook "$root" "$@" && continue
        return 1
    done < "$words"
    return 0
}
while IFS='	' read -r root cmd; do
    [ -n "$cmd" ] || continue
    printf '%s\n' "$cmd" >> "$T/hooktext"
    case "$cmd" in *'$('*|*'`'*|*'<('*|*'>('*) unreadable "$cmd (a command substitution)"; continue ;; esac
    # One simple command per line, split on the shell's list and pipe operators.
    # A redirection that duplicates or closes a descriptor (`2>&1`, `>&2`,
    # `<&0`, `>&-`) names no file, so it goes first: its `&` is not a list
    # operator. The descriptor number before it counts only as a word of its own.
    printf '%s\n' "$cmd" | awk '{
        gsub(/(^|[ \t])[0-9]+[<>]&([0-9]+-?|-)/, " "); gsub(/[<>]&([0-9]+-?|-)/, " ")
        gsub(/&&|\|\||[|;&]/, "\n"); print }' | tr -d "\"'" > "$T/segments"
    # Split on whitespace without globbing: a hook's `*` must stay text.
    # Redirections are not words the command runs, so each segment's words
    # are written once without them, for both readings below.
    set -f
    : > "$T/words"
    while IFS= read -r seg; do
        # shellcheck disable=SC2086
        set -- $seg
        kept=
        for w in "$@"; do case "$w" in *'>'*|*'<'*) ;; *) kept="$kept $w" ;; esac; done
        printf '%s\n' "${kept# }" >> "$T/words"
    done < "$T/segments"
    # niwa's own worktree hook gates no step; see is_niwa_hook.
    if niwa_shaped "$root" "$T/words"; then set +f; continue; fi
    while IFS= read -r seg; do
        # shellcheck disable=SC2086
        set -- $seg
        classify_segment "$root" "$@"
    done < "$T/words"
    set +f
done < "$T/hooks"
# A second copy with shell and regex spellings of a space made plain, so
# `gh\ pr\ merge` or `gh\s+pr\s+merge` in a hook still names the command.
sed -e 's/\\ / /g' -e 's/\\s[+*]\{0,1\}/ /g' -e 's/\[\[:space:\]\][+*]\{0,1\}/ /g' -e 's/\[ \][+*]/ /g' -e 's/  */ /g' \
    "$T/hooktext" > "$T/hooktext.plain"

# The grant lookup (see the header). GRANT_STATE is the answer's state, or
# empty when there was no usable answer; $T/grant holds "step<TAB>verdict<TAB>why"
# for the steps a bound answer decides.
GRANT_STATE=
CHECK_JSON='{"lookup": "skipped", "why": "no niwa on PATH or in NIWA_BIN", "niwa": "absent"}'
: > "$T/grant"
find_niwa() {
    local p
    p=$(command -v niwa 2> /dev/null) && [ -n "$p" ] && { printf '%s\n' "$p"; return 0; }
    [ -n "${NIWA_BIN:-}" ] && [ -f "$NIWA_BIN" ] && [ -x "$NIWA_BIN" ] && { printf '%s\n' "$NIWA_BIN"; return 0; }
    return 1
}
NIWA=$(find_niwa)
IROOT_P=$(canon_root "$IROOT")
# The agent session's id: CLAUDE_CODE_SESSION_ID, else the koto anchor koto's
# start hook opened for it (anchor-<id>, or anchor-<id>-s<n> for a successor).
# The environment form is for a direct run from the agent's own shell. koto
# runs this script as an action and a gate in a cleared environment, and the
# template's pass_env deliberately leaves CLAUDE_CODE_SESSION_ID out (gate
# writes must carry no caller id), so under koto the id arrives only as the
# anchor, which pass_env does name. Whichever source it came from, the id must
# match RE_SID before it reaches niwa's argv or the transcript glob; a
# malformed one skips the lookup rather than falling through to the other
# source. Neither source is checked against a koto anchor that exists on the
# host: the id is the caller's word, as CLAUDE_CODE_SESSION_ID always was, and
# niwa decides the binding from the session together with the instance root.
# No leading dash: niwa would read a value starting with - as a flag.
RE_SID='^[A-Za-z0-9_][A-Za-z0-9_-]{0,127}$'
HSID='' HSID_FROM='' HSID_BAD=''
if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then
    if [[ $CLAUDE_CODE_SESSION_ID =~ $RE_SID ]]; then
        HSID=$CLAUDE_CODE_SESSION_ID HSID_FROM=environment
    else
        HSID_BAD=CLAUDE_CODE_SESSION_ID
    fi
elif [ -n "${KOTO_ANCHOR:-}" ] && [ "${KOTO_ANCHOR#anchor-}" != "$KOTO_ANCHOR" ]; then
    a=${KOTO_ANCHOR#anchor-}
    [[ $a =~ ^(.+)-s[0-9]+$ ]] && a=${BASH_REMATCH[1]}
    if [[ $a =~ $RE_SID ]]; then
        HSID=$a HSID_FROM=koto-anchor
    else
        HSID_BAD=KOTO_ANCHOR
    fi
fi
if [ -z "$NIWA" ]; then
    :
elif [ -n "$HSID_BAD" ]; then
    CHECK_JSON=$(jq -nc --arg v "$HSID_BAD" '{lookup: "skipped", why: "\($v) names no well-formed session id"}')
elif [ -z "$HSID" ]; then
    CHECK_JSON='{"lookup": "skipped", "why": "CLAUDE_CODE_SESSION_ID is not set and KOTO_ANCHOR names no agent session"}'
elif [ -z "$IROOT_P" ]; then
    CHECK_JSON='{"lookup": "skipped", "why": "no niwa instance root found"}'
elif ! dc_with_deadline "${NIWA_LOOKUP_SECONDS:-3}" dc_tree "$NIWA" authority check --json \
        --session "$HSID" -C "$IROOT_P" --point merge-pr --point close-issue --point cut-release \
        < /dev/null > "$T/check.json" 2> /dev/null; then
    CHECK_JSON='{"lookup": "failed", "why": "niwa authority check exited non-zero or ran past its bound"}'
elif ! jq -e '
        def in_set($s): . as $v | any($s[]; . == $v);
        # A member niwa leaves out when it has nothing to say; present, it
        # must hold the shape niwa writes.
        def opt($k; f): (has($k) | not) or (.[$k] | f);
        def rfc3339: type == "string"
            and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$");
        def boolean: type == "boolean";
        # niwa gate catalog (internal/shellops Catalog).
        def gate_ops: ["pr-merge", "pr-close", "issue-close", "release-create", "release-workflow", "tag-push",
            "protected-push", "force-push", "repo-delete", "forge-settings", "gate-write", "script"];
        type == "object"
        and .schema == "niwa.authority.check/v1"
        and (.state | in_set(["bound", "record-unusable", "not-dispatched"]))
        and (if .state != "bound" then true else
            (.grant | type == "array")
            and all(.grant[]; type == "object" and (.authority | in_set(["merge-pr", "close-issue", "cut-release"]))
                and opt("since"; rfc3339) and opt("since_at_or_before"; boolean))
            and (.level | in_set(["autonomous", "supervised", "strict"]))
            and opt("level_since"; rfc3339) and opt("level_since_at_or_before"; boolean)
            and opt("gate_table"; in_set(["unreadable"]))
            and (.points | type == "array")
            and all(.points[]; type == "object"
                and (.decider | in_set(["session", "dispatcher", "person"]))
                and (.author_exclusion | in_set(["on", "off"]))
                and opt("refused"; boolean)
                and opt("operations"; type == "array" and all(.[]; type == "object"
                    and (.operation | in_set(gate_ops))
                    and opt("refused"; boolean) and opt("source"; type == "string") and opt("reason"; type == "string")
                    and opt("decider"; in_set(["session", "dispatcher", "person"])))))
            and (.points as $pts | all("merge-pr", "close-issue", "cut-release"; . as $p | any($pts[]; .point == $p)))
        end)' "$T/check.json" > /dev/null 2>&1; then
    CHECK_JSON='{"lookup": "failed", "why": "niwa authority check printed no document this reader knows"}'
elif ! jq -e --arg sid "$HSID" '
        .state != "bound" or .session == null
        or ((.session | type) == "object" and (.session.session_id == null or .session.session_id == $sid))' \
        "$T/check.json" > /dev/null 2>&1; then
    # niwa's CheckSession object (session: {session_id, instance}, omitempty)
    # names the session the answer is about; an answer about another one is
    # no answer about this one. A bound answer with no session object (or
    # one naming no session_id) is accepted: an older niwa doesn't emit one.
    # Only a session object naming another session is refused.
    CHECK_JSON='{"lookup": "failed", "why": "niwa authority check answered for another session"}'
else
    GRANT_STATE=$(jq -r .state "$T/check.json")
    # A gate table's source and reason reach a why only as plain text: control
    # characters become spaces and each is cut at 200 characters.
    # A dispatch reason (the header's): cleaned, and kept only when it holds
    # nothing shaped like a credential. The credential test reads the whole
    # reason, raw and cleaned, before the cut, so a secret the cut would split
    # is still caught.
    CHECK_JSON=$(jq -c '
        def text: gsub("[[:cntrl:]]"; " ") | .[0:200];
        def reason_clean: gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "") | gsub("\u001b\\][^\u0007\u001b]*(\u0007|\u001b\\\\)?"; "")
            | gsub("[\\s\u0085\u2028\u2029]+"; " ") | gsub("[\\p{Cc}\\p{Cf}]"; "")
            | sub("^ +"; "") | sub(" +$"; "");
        def credential: test("gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|(AKIA|ASIA)[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|glpat-[A-Za-z0-9_-]{20,}|npm_[A-Za-z0-9]{36}|AIza[0-9A-Za-z_-]{35}|(sk|rk)_live_[0-9A-Za-z]{20,}|-----BEGIN [A-Z0-9 ]*PRIVATE KEY|eyJ[A-Za-z0-9_-]{8,}\\.eyJ[A-Za-z0-9_-]{8,}\\.|bearer +[A-Za-z0-9._~+/-]{16,}|(password|passwd|secret|token|api[_-]?key) *[:=] *[^ ]{6,}"; "i");
        . as $d
        | {lookup: "answered", state, reason, binding, dispatch_id, parent, launcher, level,
           grant: [.grant[]?.authority]}
        + (if $d.state != "bound" then {} else
            ([$d.grant[] | select(.reason_source == "dispatch" and (.reason | type) == "string")
                | {authority, raw: .reason, full: (.reason | reason_clean)} | select(.full != "")
                | .secret = ((.raw | credential) or (.full | credential))
                | {authority, secret, reason: (.full | .[0:200] | sub(" +$"; ""))}]) as $r
            | ([$r[] | select(.secret | not)] | map({key: .authority, value: .reason}) | from_entries) as $kept
            | ([$r[] | select(.secret) | .authority] | unique) as $withheld
            | (if ($kept | length) > 0 then {reasons: $kept} else {} end)
            + (if ($withheld | length) > 0 then {reasons_withheld: $withheld} else {} end)
            + {held: [$d.grant[] | {authority, since, since_at_or_before} | with_entries(select(.value != null))],
             level_since: $d.level_since, level_since_at_or_before: $d.level_since_at_or_before,
             gate_table: $d.gate_table,
             gate_denies: [$d.points[] | .point as $p | (.operations // [])[] | select(.refused == true)
                 | {point: $p, operation, source: ((.source // "") | text), reason: ((.reason // "") | text)}]}
           end)
        | with_entries(select(.value != null))' "$T/check.json")
    if [ "$GRANT_STATE" = bound ]; then
        # The gate table first (the header's): a refused gate operation of the
        # step, or an unreadable table, is the grant side's deny, source
        # gate-table. The operations decide, never the point's own `refused`:
        # niwa marks a point refused only when every operation listed under
        # it is (CheckDoc.SetOperations), so a refused point always lists
        # them. Then the decider table: a step held with decider session
        # and author exclusion off is the session's; one not held, or one the
        # dispatcher settles or author exclusion covers, goes to the
        # escalation target (deny here); one a person settles is reserved
        # for a person (confirm). The same for merge, close and release.
        jq -r --arg op "$OPERATION" '
            def text: gsub("[[:cntrl:]]"; " ") | .[0:200];
            . as $d
            | ([.grant[].authority] | if length == 0 then "none" else join(",") end) as $holds
            | (["merge", "merge-pr", ["pr-merge"]],
               ["close", "close-issue", (if $op == "" then ["issue-close", "pr-close"] else [$op] end)],
               ["release", "cut-release", ["release-create"]]) as [$s, $a, $want]
            | first(.points[] | select(.point == $a)) as $p
            | [($p.operations // [])[] | select(.refused == true and (.operation as $o | $want | index($o)))] as $refused
            | (if $d.gate_table == "unreadable" then
                  ["deny", "the gate table is unreadable; the gate refuses every operation", "gate-table"]
               elif ([$refused[].operation] | unique | length) == ($want | length) then
                  ["deny", ([$refused[] | "gate table denies \(.operation): \((.source // "") | text), \((.reason // "") | text)"]
                      | join("; ")), "gate-table"]
               elif (any($d.grant[]; .authority == $a) | not) then
                  ["deny", "the grant holds \($holds); needs \($a)", "grant"]
               elif $p.decider == "dispatcher" then
                  ["deny", "level \($d.level): \($a) is settled by dispatcher, the escalation target", "grant"]
               elif $p.decider == "person" then
                  ["confirm", "level \($d.level): \($a) is settled by person; reserved for a person", "grant"]
               elif $p.author_exclusion == "on" then
                  ["deny", "\($a) carries author exclusion; the escalation target settles it", "grant"]
               else
                  ["permit", "the grant holds \($a) at level \($d.level)", "grant"]
               end) as [$v, $why, $src]
            | "\($s)\t\($v)\t\($why)\t\($src)"' "$T/check.json" > "$T/grant"
    fi
fi

# The skipped-lookup note (the header's): on every answer that isn't a usable
# bound one, in the detail only.
NOTE=
if [ -z "$NIWA" ]; then NOTE="niwa not found"
elif [ -n "$HSID_BAD" ] || [ -z "$HSID" ]; then NOTE="no session id"
elif [ -z "$IROOT_P" ]; then NOTE="no instance root"
elif [ "$GRANT_STATE" != bound ]; then NOTE="niwa error"
fi
[ -z "$NOTE" ] || CHECK_JSON=$(printf '%s' "$CHECK_JSON" | jq -c --arg n "grant lookup skipped: $NOTE" '. + {note: $n}')
[ -z "$HSID_FROM" ] || CHECK_JSON=$(printf '%s' "$CHECK_JSON" | jq -c --arg f "$HSID_FROM" '. + {session_from: $f}')

# The run record's narrowing rows (the header's), read for a named session
# whatever niwa answered, or with no niwa at all: a row is the brief taking a
# step away, and the record is the session's own. $T/narrow holds
# "step<TAB>row" per in-force row. NARROW is `none` (no read), `read` or
# `unread`, and NARROW_WHY says why the rows are unread.
NARROW=none
NARROW_WHY="the run record's narrowing rows couldn't be read"
RULES_BOUND=${POSTURE_RULES_SECONDS:-10}
NARROW_LATE="reading the run record's narrowing rows ran past its $RULES_BOUND-second limit"
: > "$T/narrow"
if [ -n "$SESSION" ]; then
    # A session with no found record (coord-log.sh run-facts exit 1; the
    # start read runs before record_find) has no rows. Any other answer
    # than found or not found leaves the rows unread. The lookup runs under
    # the rows' own time bound: one past it returns 124, never 1, so a slow
    # lookup leaves the rows unread rather than read as none.
    dc_with_deadline "$RULES_BOUND" dc_tree bash "$HERE/coord-log.sh" run-facts --session "$SESSION" \
        < /dev/null > /dev/null 2>&1
    case $? in
        1) NARROW="read" ;;
        0)
            dc_with_deadline "$RULES_BOUND" dc_tree bash "$HERE/state-stored-set.sh" --session "$SESSION" --rules --kind narrowing \
                < /dev/null > "$T/rules.jsonl" 2> /dev/null
            RULES_RC=$?
            [ "$RULES_RC" != 124 ] || NARROW_WHY=$NARROW_LATE
            if [ "$RULES_RC" = 0 ] \
                && jq -r 'select(type == "object" and .kind == "narrowing" and .status == "in-force")
                    | select(.step == "merge" or .step == "close" or .step == "release" or .step == "teardown")
                    | "\(.step)\t\(.standing)"' "$T/rules.jsonl" > "$T/narrow" 2> /dev/null; then
                NARROW="read"
            else
                NARROW=unread
                : > "$T/narrow"
            fi ;;
        124) NARROW=unread NARROW_WHY=$NARROW_LATE ;;
        *) NARROW=unread ;;
    esac
fi

# The own-worker teardown rule (the header's). OWN_TEARDOWN is 1 when this
# session dispatched the worker --teardown-of names and its handoff is written.
OWN_TEARDOWN=0
# own_leg <dispatch id>: one of this session's dispatch legs carries the id.
own_leg() {
    local keys k v
    keys=$("${KOTO:-koto}" context list "$SESSION" --prefix legs/ < /dev/null 2> /dev/null) || return 1
    keys=$(jq -r '.[]? | strings | select(test("^legs/[^/]+/[^/]+$"))' <<< "$keys" 2> /dev/null) || return 1
    while IFS= read -r k; do
        [ -n "$k" ] || continue
        v=$("${KOTO:-koto}" context get "$SESSION" "$k" < /dev/null 2> /dev/null) || continue
        jq -e --arg d "$1" 'type == "object" and .dispatch_id == $d' <<< "$v" > /dev/null 2>&1 && return 0
    done <<< "$keys"
    return 1
}
# handoff_written <dispatch id>: the teardown verdict sealed for this session
# is about that worker and carries its handoff link.
handoff_written() {
    local v
    v=$(bash "$HERE/teardown-handoff.sh" read --session "$SESSION" < /dev/null 2> /dev/null) || return 1
    grep -qxF "dispatch $1" <<< "$v" || return 1
    grep -Eq '^handoff https://[^[:space:]]+$' <<< "$v"
}
if [ -n "$TEARDOWN_OF" ] && [ -n "$SESSION" ] && [ "$GRANT_STATE" = bound ] \
    && own_leg "$TEARDOWN_OF" && handoff_written "$TEARDOWN_OF"; then
    OWN_TEARDOWN=1
fi

# The session's launch mode, for teardown: Claude Code records the permission
# mode a session runs in, a --permission-mode launch included, as
# `permission-mode` entries in the session's transcript, which the settings
# files never carry. Only those entries are read, by key; the latest wins. No
# id, no single transcript, or no entry leaves the settings' defaultMode.
LAUNCH_MODE=
CC_DIR=${CLAUDE_CONFIG_DIR:-${HOME:+$HOME/.claude}}
if [ -n "$HSID" ] && [[ $HSID =~ $RE_SID ]] && [ -n "$CC_DIR" ]; then
    set -- "$CC_DIR"/projects/*/"$HSID.jsonl"
    if [ $# -eq 1 ] && [ -f "$1" ] && [ -r "$1" ]; then
        LAUNCH_MODE=$(grep -F '"permission-mode"' "$1" 2> /dev/null \
            | jq -rR 'fromjson? | select(type == "object" and .type == "permission-mode") | .permissionMode | strings' 2> /dev/null \
            | tail -1)
        [[ $LAUNCH_MODE =~ ^[A-Za-z]{1,32}$ ]] || LAUNCH_MODE=
    fi
fi

rank() { case "$1" in permit) echo 0 ;; unread) echo 1 ;; confirm) echo 2 ;; deny) echo 3 ;; *) echo 9 ;; esac; }

TOKEN_WORD=readable
TOKEN=
STEPS_JSON='{}'
for step in $STEPS; do
    v= why= src=workspace gv= gwhy= gsrc=
    IFS='	' read -r _ gv gwhy gsrc <<GRANT
$(grep "^$step	" "$T/grant")
GRANT
    # The own-worker rule stands for the grant at teardown: the step is read
    # as a bound step is, by its rules alone.
    if [ "$step" = teardown ] && [ "$OWN_TEARDOWN" = 1 ]; then
        gv=permit gsrc=grant
        gwhy="the own-worker teardown rule: this session dispatched $TEARDOWN_OF and its handoff is written"
    fi
    if [ "$ALL_UNREAD" = 1 ] && [ -z "$IROOT$WROOT" ]; then
        v=unread; why="no niwa instance or workspace root found"
    else
        for kind in deny ask allow; do
            while IFS='	' read -r k rule; do
                [ "$k" = "$kind" ] || continue
                if rule_matches "$kind" "$rule" "$step"; then
                    case "$kind" in deny) v=deny ;; ask) v=confirm ;; allow) v=permit ;; esac
                    why="$kind $rule"
                    break
                fi
            done < "$T/rules"
            [ -n "$v" ] && break
        done
        if [ "$v" != deny ]; then
            if [ "$ALL_UNREAD" = 1 ]; then
                v=unread; why="a settings file is unparseable"
            elif [ -n "$gv" ]; then
                # The grant stands where the hook's text would be read, an
                # unreadable hook's included: the workspace gate decides a
                # bound session's merge, close and release by the same answer,
                # so the hook's text no longer says what it decides.
                :
            elif [ "$HOOK_UNREAD" = 1 ]; then
                v=unread; why="a PreToolUse hook script can't be read: $(head -1 "$T/unreadable")"
            else
                while IFS= read -r pat; do
                    if grep -qF -- "$pat" "$T/hooktext" "$T/hooktext.plain"; then
                        v=confirm; why="a PreToolUse hook mentions $pat"
                        break
                    fi
                done <<PATS
$(step_patterns "$step")
PATS
            fi
        fi
        # A bound grant that decides the step stands where the settings are
        # silent on it: no rule names it, or an allow rule does (the grant may
        # still deny). Only a deny or ask rule naming the step, or a settings
        # file the reader can't parse, narrows it, below.
        if [ -n "$gv" ] && [ "$ALL_UNREAD" != 1 ] && { [ -z "$v" ] || [ "$v" = permit ]; }; then
            v=$gv; why=$gwhy; src=${gsrc:-grant}
        fi
        if [ -z "$v" ]; then
            m=$MODE msrc=defaultMode
            if [ "$step" = teardown ] && [ -n "$LAUNCH_MODE" ]; then m=$LAUNCH_MODE msrc="the session's launch mode"; fi
            if [ "$m" = bypassPermissions ]; then v=permit; why="$msrc bypassPermissions"
            else v=confirm; why="no rule; $msrc ${m:-default}"; fi
        fi
        # The stricter of the permission reading and the grant's answer. The
        # grant is the step's source when its answer stands (a tie included);
        # a stricter rule or defaultMode keeps the step the workspace's.
        if [ -n "$gv" ] && [ "$(rank "$gv")" -ge "$(rank "$v")" ]; then
            v=$gv; why=$gwhy; src=${gsrc:-grant}
        fi
        # A narrowing row takes its step away from the session, whether the
        # grant, the own-worker rule or the settings decided it. Rows that
        # couldn't be read leave a step the grant would decide unread, a
        # confirm an ask rule gave included; a step the settings decide keeps
        # their reading, as it did before rows were read for it. A deny
        # already read stays as it is.
        if [ "$v" != deny ]; then
            nrow=$(awk -F '	' -v s="$step" '$1 == s { print $2; exit }' "$T/narrow")
            if [ -n "$nrow" ]; then
                v=deny; why="narrowing row $nrow holds the $step step"; src=record
            elif [ -n "$gv" ] && [ "$NARROW" = unread ]; then
                v=unread; why=$NARROW_WHY; src=workspace
            fi
        fi
    fi
    [ "$v" = unread ] && [ "$step" != release ] && TOKEN_WORD=unread
    TOKEN="$TOKEN $step:$v"
    STEPS_JSON=$(printf '%s' "$STEPS_JSON" | jq -c --arg s "$step" --arg v "$v" --arg w "$why" --arg src "$src" \
        '.[$s] = {verdict: $v, why: $w, source: $src}')
done
TOKEN="$TOKEN_WORD$TOKEN"

jq -n --arg t "$TOKEN" --arg i "$IROOT" --arg w "$WROOT" --arg m "$MODE" --argjson f "$FILES_JSON" --argjson s "$STEPS_JSON" \
    --argjson g "$CHECK_JSON" --arg l "$LAUNCH_MODE" \
    '{token: $t, instance_root: $i, workspace_root: $w, default_mode: $m, files: $f, steps: $s, grant_check: $g}
     + (if $l == "" then {} else {launch_mode: $l} end)' > "$T/detail.json"
if [ -n "$DETAIL_OUT" ]; then cp "$T/detail.json" "$DETAIL_OUT" || lib_die2 "cannot write the detail to $DETAIL_OUT"; fi
lib_emit start_posture "$TOKEN" coord/posture.json "$T/detail.json"
