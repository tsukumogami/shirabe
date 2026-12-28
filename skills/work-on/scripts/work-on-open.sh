#!/usr/bin/env bash
# work-on-open.sh -- /work-on's koto entry: open the session of an
# issue-backed or free-form run in one `koto init`, and under --koto-leg attach
# a live one and bind it to a caller's request leg.
#
# Every issue-backed and free-form run opens through this script, with or
# without --koto-leg (SKILL.md's Initialize). The agent writes the invocation's
# tokens (the words of $ARGUMENTS) to a file outside the work tree and calls
# this script, which makes the one call through the shared
# scripts/koto-open.sh. Without --koto-leg in the tokens, the call is the plain
# open SKILL.md used to have the agent run itself:
#
#   koto init <workflow> --template <work-on.md> --vars-file <pairs>
#
# with no --attach-live: a new session, or koto's refusal when the name is in
# use. SKILL.md's Resume reads the session before any open, so a live one is
# ticked rather than opened and a finished one is cleaned up or renamed first.
# With --koto-leg the call is
#
#   koto init <workflow> --template <work-on.md> --vars-file <pairs>
#             --attach-live --koto-leg <request-id>:work-on
#
# --attach-live is what makes a resume work under the leg: a live session of
# the same name, template, and worktree is attached and bound to the leg
# instead of refused. Neither call has --replace-terminal. A finished session
# is the Resume guard's to handle before this script runs (SKILL.md), and
# koto's session_terminal refusal is what an unhandled one gets.
#
# Both calls hand koto-open.sh `--event-field unit.mode=issue_backed` when an
# ISSUE_NUMBER --var is given, and `--event-field unit.mode=free_form`
# otherwise. koto-open.sh adds the field to the session_opened event it sends
# once a session is opened or attached; this script sends nothing itself.
#
# koto then decides everything it can: a variable outside its constraint, a
# live session from another template or worktree, a leg that names another
# template or pins other inputs. Under --koto-leg koto records each of those
# refusals on the leg itself when the leg is still open and unbound; on a leg
# already bound to this session (a re-dispatch) it records nothing and the leg
# stays bound. This script's own refusals are the ones where there is no leg to
# record anything on: a repeated --koto-leg, a value that isn't
# <request-id>:work-on with a request id koto would accept, or a tokens file it
# cannot read. Under --koto-leg it also refuses the two input shapes the flag
# doesn't apply to, with the signals SKILL.md's Mode Detection uses: tokens
# that begin with `-- plan-backed` (a plan-backed child, whose result is
# /execute's) and a PLAN path (a token whose file name is PLAN-*.md, or a .md
# file whose frontmatter says `schema: plan/v1` or `schema: plan/v2`), which
# runs several issues or steps where one leg answers one. Without the leg
# neither shape is refused: a multi-pr PLAN run opens each issue's session
# here, with the PLAN path among its tokens, and a plan-backed child's session
# is opened by /execute, not through this script. Each refusal
# exits 64 with `error=usage` and makes no koto call. koto-open.sh adds two: an
# args file inside the work tree, and no koto binary.
#
# An issue held by someone else is declined here, before any session exists.
# An issue-backed open (an ISSUE_NUMBER --var of digits, not
# --continue-waiting) first reads the issue's claim with scripts/unit-claim.sh
# read, on `<ISSUE_REPO>#<n>` when an ISSUE_REPO --var names the repository and
# on the bare number otherwise (the current directory's repository), with
# --issue-parent, so a milestone's issue is read under its roadmap's: a
# sub-issue whose parent issue is in its own repository and assigned to
# another account reads held through that parent even while the milestone
# itself has no assignee. The read is one gh call and writes nothing. When the
# issue reads:
#
#   - held or contested (assigned to another account, or an open closing pull
#     request a person has to judge, on the issue or on its roadmap's issue):
#     `refused=held`, `holder=<logins>`, `issue=` and `next=`, exit 2;
#   - done (closed, or merged by a closing pull request): `refused=done`,
#     `issue=` and `next=`, exit 2;
#   - free, in a repository where the session's login can't assign issues
#     (below triage permission): `refused=needs-assignment`, `issue=` and
#     `next=`, exit 2; the person gets the issue assigned to that login the
#     repository's way first, and an issue already assigned to it opens;
#   - free or the login's own, but a fault report that isn't accepted
#     (scripts/lib/fault-marking.sh, one more gh read):
#     `refused=not-accepted`, `issue=` and `next=`, exit 2;
#   - unreadable (a failed read, which is never taken as free, or no answer to
#     whether the issue is an unaccepted fault report):
#     `refused=unreadable`, `issue=`, `reason=` and `next=`, exit 2.
#
# Each makes no koto call, so no session exists afterwards, and under
# --koto-leg the leg stays open and unbound. A free issue, or one assigned to
# the session's own login, opens exactly as before, with nothing added to the
# output. The read runs before the level and kind reads, so a declined issue
# costs nothing else.
#
# --continue-waiting reads no claim, since the run already holds its issue. It
# does ask, once the question is answered, whether that issue is a fault report
# nobody accepted: the ISSUE_NUMBER --var's, or without one the issue in the
# waiting run's own log. The two refusals are those above, with nothing opened
# or rewound; `failed=issue_unreadable`, exit 2, is a log that can't be read.
#
# Usage:
#   work-on-open.sh --workflow <name> [--var NAME=VALUE]...
#                   [--dispatched-by <dispatcher>] [--continue-waiting]
#                   <tokens-file>
#
#   --workflow     the session name, <WF> in SKILL.md: what session-name.sh prints
#                  for an issue, or task_<slug>. Not checked here: a run opened
#                  under an older name is attached by it.
#   --dispatched-by
#                  the session that dispatched this run, when one did: any koto
#                  session name (^[A-Za-z0-9][A-Za-z0-9._-]*$, at most 200
#                  bytes) other than <name>, given at most once. Anything else
#                  is this script's own usage refusal, before any koto call.
#                  Once the session is opened or attached, the script runs
#                  `koto session link <name> --dispatched-by <dispatcher>`,
#                  which records the link in the run's own session so koto
#                  keeps it while the dispatcher's hierarchy is alive
#                  (`koto session hierarchy <name>`). A failed link is run once
#                  more; a second failure prints
#                    warning=link-failed dispatched_by=<dispatcher>
#                  after session=<name>, records the same two facts in the
#                  run's own key session/link-warning, and leaves the exit
#                  code as the open's: the run goes on, only not joined to its
#                  dispatcher. A link that works prints nothing. Without the
#                  flag no link is written and the script behaves as before.
#                  The retry, warning and record are scripts/lib/
#                  dispatch-link.sh's, shared with skill-session.sh.
#   --var          a template variable the agent derived for this run, as it
#                  would pass it to `koto init --var`: ISSUE_NUMBER and
#                  ARTIFACT_PREFIX, and ISSUE_REPO for an issue in another
#                  repository. Written to the pairs file with jq, never
#                  through a shell.
#   <tokens-file>  a JSON array of strings, the invocation's tokens in order,
#                  written with the Write tool or jq into a directory from
#                  `koto-open.sh --alloc-dir`. Read from it: the --koto-leg
#                  tokens (`--koto-leg=<v>` or `--koto-leg <v>`), and the
#                  review-level bound, the verification deferral and the
#                  partial delivery, below. This script removes it, and
#                  koto-open.sh removes the pairs file and the directory.
#
# The review-level bound, mapped from the tokens to pairs, one per occurrence,
# so a repeat reaches koto and is refused there as duplicate_var:
#
#   --review-floor=<level>    REVIEW_FLOOR=<level>
#   --review-ceiling=<level>  REVIEW_CEILING=<level>
#
# A bare --review-floor or --review-ceiling becomes the literal token, which
# the variables' pattern ^(light|standard|full)?$ refuses (invalid_var), as
# does any value outside the three names. Without the flags no pair is
# written, so the session gets exactly the variables it got before the flags
# existed. Both variables are not rebind in work-on.md: an attach that passes
# a different bound than the session recorded is koto's var_mismatch, and one
# that passes none keeps the recorded bound.
#
# The verification deferral (#1012) is mapped the same way:
#
#   --verification=<auto|local|hosted-ci>   VERIFICATION=<value>
#   --verification-reason=<text>            VERIFICATION_DEFERRAL_REASON=<text>
#
# Without --verification no pair is written and the run gets the template's
# default, auto (hosted CI when every started command has a hosted twin and no
# path is in a risky class, local otherwise); --verification=local opts out.
#
# koto refuses a value outside VERIFICATION's values, and a reason that does
# not start with a letter or digit (a bare flag among them), as invalid_var.
# This script refuses two shapes itself, each with error=usage and exit 64
# before any koto call:
#
#   - --verification=hosted-ci with no non-empty --verification-reason, since
#     koto can't relate two variables, so a run can't defer verification
#     without saying why;
#   - a --verification-reason with a character outside koto's variable
#     allowlist, ^[a-zA-Z0-9._/:@+ \-]*$: letters, digits, spaces and
#     . _ / : @ + -. A natural reason such as "host can't run suites, CI only"
#     has an apostrophe and a comma, and koto's own invalid_var names neither,
#     so the message names the characters that aren't allowed. This check runs
#     before the --koto-leg checks, so a caller gets the same answer with or
#     without the flag, and whatever --verification says, since koto checks
#     every value it is handed. A reason inside the allowlist passes through
#     unchanged. The rule that a reason starts with a letter or digit is not
#     repeated here: it is the template's pattern, its one source, and SKILL.md
#     states it.
#
# Both checks live in scripts/lib/verification-deferral.sh, which /execute's
# opener sources too, so the two skills refuse the same reasons in the same
# words.
#
# Like the bound, both variables are not rebind: an attach that passes none
# keeps what the session started with.
#
# A partial delivery (#1736), a pull request that delivers part of its issue
# and leaves the issue open, is declared the same way:
#
#   --delivery=<closes|partial>   DELIVERY=<value>
#   --delivery-reason=<text>      DELIVERY_REASON=<text>
#
# The reason says what this pull request delivers and what stays open on the
# issue. koto refuses a value outside DELIVERY's values, and a reason that does
# not start with a letter or digit, as invalid_var. This script refuses three
# shapes itself, each with error=usage and exit 64 before any koto call:
#
#   - --delivery=partial with no non-empty --delivery-reason. Only the last
#     occurrence of each flag is looked at, as for the deferral; a repeat
#     still reaches koto, which refuses it;
#   - a --delivery-reason with a character outside koto's allowlist, by the
#     same check and in the same words as --verification-reason, and on the
#     same terms: before the --koto-leg checks, whatever --delivery says;
#   - --delivery=partial on a run that isn't one issue-backed run: one with no
#     non-empty ISSUE_NUMBER --var (a free-form run), or one with a PLAN path
#     among its tokens (a multi-pr PLAN run, where one declaration would cover
#     every issue). The PLAN test is the one --koto-leg uses, over every token
#     but --koto-leg's own value, with or without the leg.
#
# --delivery=closes changes nothing, and a --delivery-reason given alone or
# with --delivery=closes is passed on and ignored, its characters still
# checked. The character check is vd_reason_chars_refusal in
# scripts/lib/verification-deferral.sh; the other two live here, since only
# /work-on maps the delivery flags. Both variables are not rebind.
#
# What ci_monitor waits on is mapped the same way:
#
#   --ci-wait=<all>   CI_WAIT=<value>
#
# `all` waits on every check, the opt-out from the relevant set. koto refuses
# any other value as invalid_var (the variable's pattern ^(all)?$). Without
# the flag no pair is written. Not rebind either.
#
# PLUGIN_ROOT is added by this script: $CLAUDE_PLUGIN_ROOT, else the plugin
# root this script ships in. The template is this skill's work-on.md.
#
# Under --koto-leg, REVIEW_LEVEL is added when the session is live and its
# review_level.jsonl ledger records a level (`review-level.sh level`, the last
# level event's `to`). An attach resets every rebind variable it isn't passed,
# and without this a resume through this script would empty the run's chosen
# level. With no session or no ledger nothing is added, so a new session's
# variables are unchanged. A name that only another directory's prefix holds
# reads the same as no session (koto refuses the read with session_unlocated,
# reason no_local_copy, naming no place but this one, and `level` prints
# nothing): koto init checks only this
# host and this directory's prefix, so the open goes ahead as a new session
# here. Without --koto-leg the level is not read: that open
# never attaches, so a live session is refused whatever it is handed, and a
# new one has no ledger. A read that fails stops the open before koto init: `level`
# exiting non-zero, or printing anything but one level name. The second is
# what a session bound to another workspace gives, since koto's refusal of the
# read lands on `level`'s output. The script prints `failed=level_unreadable`,
# says why on stderr and exits 66, so nothing reaches the leg and a later open
# can still bind it.
#
# UNIT_KIND is carried the same way, for the same reason: under --koto-leg it
# is added when the session's fix_kind.jsonl ledger records a kind
# (`fix-kind.sh kind`, `fix` or `change`), and nothing is added with no
# session or no ledger, a name only another directory's prefix holds included.
# A kind read that fails, or prints anything but one
# kind, stops the open before koto init with `failed=kind_unreadable` and exit
# 66, as a failed level read does.
#
# The other values handed to koto can't carry a failed read. The tokens file
# is read once, and a failed read is a usage refusal. PLUGIN_ROOT is the
# environment's CLAUDE_PLUGIN_ROOT or this script's own plugin directory,
# whose lookup exits 64 when it fails. The --var pairs and the values mapped
# from the tokens are the caller's input, not reads: koto checks them, and its
# invalid_var on the leg is their intended answer.
#
# A run waiting on its question. With --continue-waiting, <name> is a session
# at done_waiting, the run that raised a question at decide_first and ended
# waiting on it, and the open continues that run instead of opening a new one.
# SKILL.md's Resume passes the flag once it has read the session there;
# without it the open is exactly as it was, and makes none of the reads below. Each
# continuation is a new session, so the script first finds the newest,
# following the `successors` `koto session hierarchy --json` reports, at
# most 32 of them. Then, at the newest session:
#
#   - in any state but done_waiting, the script prints
#     `refused=superseded session=<newest>` and exits 2: that session is the
#     run now, and SKILL.md's Resume ticks it rather than opening another;
#   - at done_waiting with its question still open (`koto decisions history`
#     reports it open), it prints `waiting=<identity>` and `session=<newest>`
#     and exits 3, with no koto init: the run waits on that question;
#   - at done_waiting with the question answered or withdrawn, it runs
#
#       koto init <successor> --template <work-on.md> --vars-file <pairs>
#                 --continues <newest> --supersede --carry ""
#                 --expect-state done_waiting
#
#     which fences the waiting session, carries every one of its context keys
#     (the plan, decide_question and the arrival count among them) and refuses
#     with stale_state when the session has left done_waiting since it was
#     read. <successor> is <name>-r2 for <name>, and -r<n+1> for a name ending
#     -r<n>. The script prints `opened=continued`, `continues=<newest>` and
#     `session=<successor>`, then links the dispatcher as for any open. The
#     successor's first state holds until it cites the answer (work-on.md's
#     entry). koto's variables are not carried by a succession, so the pairs
#     are this invocation's, as for any open. A refusal prints
#     `refused=<koto's code>` and exits koto's code.
#     Under --dispatched-by, the dispatcher must be the one koto's recorded
#     origin names for the waiting session: a successor is never linked to a
#     different dispatcher (or to one when the waiting run had none). Otherwise
#     the script prints `refused=dispatcher_differs`, `dispatcher=<the waiting
#     session's, or none>` and `session=<newest>`, and exits 2 with no koto
#     init. decide-first-gate.sh counts an answer from a dispatcher only
#     across a lineage that names one dispatcher, so the refusal keeps a
#     continuation from changing whose answer counts.
#
# --continue-waiting with --koto-leg continues a run that answered an earlier
# leg and ended at done_waiting. koto's succession can't be combined with
# --koto-leg or --attach-live, so the waiting session itself is continued:
# the walk, the open-question report (exit 3), the withdrawn refusal and the
# dispatcher check are the ones above. Then:
#
#   - decide-first-gate.sh --answer <newest> <identity> must print the
#     answer: an answer with no authority over the run (its own, or a
#     session's that is not its dispatcher linked before the raise) prints
#     `refused=answer_without_authority`, `question=` and `session=` and
#     exits 2, with nothing changed;
#   - `koto rewind <newest>` moves it from done_waiting back to
#     waiting_record, the state it waited from. koto rewinds one step; a
#     second rewind would return to done_waiting;
#   - the script prints `continued=waiting` and `question=<identity>`, then
#     attaches the session under the new leg through koto-open.sh
#     (`--attach-live --koto-leg`), whose lines follow, then `session=`.
#     waiting_record's action runs again on the next tick and keeps the
#     closed question in decide_question, so decide_first requires the
#     deciding attempt to cite its answer;
#   - koto refuses the attach while the request the run answered is still
#     open (a session answers one live leg: child_bound_to_different_leg),
#     and records that refusal on the new leg. The dispatcher closes or
#     abandons the earlier request first (/deliver abandons it when it opens
#     the new one). On a refused attach the script rewinds the session again,
#     back to done_waiting, and prints `restored=done_waiting` (or
#     `failed=restore` when koto leaves it elsewhere), exiting koto-open.sh's
#     code, 2 at least.
#
# Output: koto-open.sh's lines (opened=..., rebound=..., leg=..., refused=...,
# failed=...), then `session=<name>` when a session was opened or attached,
# then, under --dispatched-by, `warning=link-failed dispatched_by=<dispatcher>`
# when the link could not be recorded; or `failed=level_unreadable` or
# `failed=kind_unreadable` alone. koto's refusal wording goes to stderr.
#
# Exit codes: koto-open.sh's (0 opened, 2 refused, 127 no koto or jq, koto's
# own code otherwise), 64 for this script's own usage refusals, 66 for a
# failed review-level or unit-kind read under --koto-leg, with no koto init,
# and 3 for a run waiting on an open question, with no koto init. 2 also for a
# held-pull-request setting other than on or off, or a malformed or repeated
# --fleet=, each with a next= line and no session opened.
#
# The held-pull-request setting is read once at entry, through
# scripts/held-setting.sh --entry. When it reads off because its variable is
# unset, the reader prints one line on stderr saying held pull requests are
# off, and the open goes on.
#
# `--fleet=<id>` in the tokens is taken out before anything else reads them
# (scripts/fleet-id.sh take) and recorded as the session's `fleet_id` once it
# is opened, attached or continued. Without it the session keeps its own
# fleet_id (a successor takes the waiting run's), or mints one: it is its
# fleet's root.
#
# A bare `--koto-leg` followed by another flag takes that flag as its value, so
# the value fails the leg pattern and exits 64. deliver-open.sh records an empty
# value in the same case; both end in the same refusal.
#
# Requires: bash 3.2+, jq, koto.
set -uo pipefail

PROG=work-on-open

SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
SKILL_DIR=$(CDPATH='' cd "$SELF_DIR/.." && pwd) || exit 64
PLUGIN_DIR=$(CDPATH='' cd "$SKILL_DIR/../.." && pwd) || exit 64
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
KOTO_OPEN="$PLUGIN_DIR/scripts/koto-open.sh"
# shellcheck source=../../../scripts/lib/verification-deferral.sh
. "$PLUGIN_DIR/scripts/lib/verification-deferral.sh" || exit 64
# shellcheck source=../../../scripts/lib/dispatch-link.sh
. "$PLUGIN_DIR/scripts/lib/dispatch-link.sh" || exit 64

RE_LEG='^[a-z0-9_][a-z0-9_-]{0,63}:work-on$'
RE_VAR='^[A-Z][A-Z0-9_]*='

TOKENS_FILE=""

# remove_tokens -- remove the tokens file and, when nothing else is left in it,
# the private directory `koto-open.sh --alloc-dir` made for it. On the open
# path koto-open.sh removes that directory along with the pairs file; on every
# path that never reaches koto-open.sh, this does.
remove_tokens() {
    local dir
    [ -n "$TOKENS_FILE" ] || return 0
    dir=$(dirname -- "$TOKENS_FILE")
    [ -f "$TOKENS_FILE" ] && rm -f -- "$TOKENS_FILE"
    if [ -f "$dir/.koto-open-alloc" ] && [ ! -L "$dir/.koto-open-alloc" ] \
        && [ -z "$(ls -A -- "$dir" | grep -vx '.koto-open-alloc')" ]; then
        rm -f -- "$dir/.koto-open-alloc"
        rmdir -- "$dir" 2>/dev/null
    fi
    return 0
}

own_refusal() {
    remove_tokens
    printf 'error=usage\n'
    echo "$PROG: $*" >&2
    exit 64
}

WORKFLOW=""
VARS=()
POS=0
DISPATCHER=""
HAVE_DISPATCHER=0
CONTINUE=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --workflow)
            [ "$#" -ge 2 ] || own_refusal "--workflow needs a name"
            WORKFLOW="$2"; shift ;;
        --var)
            [ "$#" -ge 2 ] || own_refusal "--var needs NAME=VALUE"
            [[ "$2" =~ $RE_VAR ]] || own_refusal "--var must be NAME=VALUE, got [$2]"
            VARS+=("$2"); shift ;;
        --dispatched-by)
            [ "$#" -ge 2 ] || own_refusal "--dispatched-by needs the dispatcher's session name"
            HAVE_DISPATCHER=$((HAVE_DISPATCHER + 1))
            DISPATCHER="$2"; shift ;;
        --continue-waiting) CONTINUE=1 ;;
        -*) own_refusal "unknown option: $1" ;;
        *)
            POS=$((POS + 1))
            [ "$POS" -eq 1 ] || own_refusal "unexpected argument: $1"
            TOKENS_FILE="$1" ;;
    esac
    shift
done

[ -n "$TOKENS_FILE" ] || own_refusal "usage: work-on-open.sh --workflow <name> [--var NAME=VALUE]... [--dispatched-by <dispatcher>] <tokens-file>"
if [ ! -f "$TOKENS_FILE" ]; then
    MISSING="$TOKENS_FILE"; TOKENS_FILE=""
    own_refusal "no tokens file at [$MISSING]"
fi
[ -n "$WORKFLOW" ] || own_refusal "--workflow is required"
# Checked once the tokens file is known, so a refusal removes it.
[ "$HAVE_DISPATCHER" -le 1 ] || own_refusal "--dispatched-by given more than once"
if [ "$HAVE_DISPATCHER" -eq 1 ]; then
    dl_valid_dispatcher "$DISPATCHER" \
        || own_refusal "--dispatched-by must name a koto session: ^[A-Za-z0-9][A-Za-z0-9._-]*\$, at most 200 bytes, got [$DISPATCHER]"
    [ "$DISPATCHER" != "$WORKFLOW" ] || own_refusal "--dispatched-by names $WORKFLOW itself; a session is not its own dispatcher"
fi
command -v jq >/dev/null || { remove_tokens; printf 'failed=jq_missing\n'; echo "$PROG: jq is not on PATH" >&2; exit 127; }
jq -e 'type == "array" and all(.[]; type == "string")' "$TOKENS_FILE" >/dev/null \
    || own_refusal "the tokens file is not a JSON array of strings"

# The held-pull-request setting is read once, here, by its one reader. With
# --entry the reader itself prints the one line saying the setting is off
# because the session was started without it (on stderr, passed through) and
# the open carries on; a value other than on or off stops the open with exit 2
# and the reader's next= line, unchanged.
HELD_OUT=$(bash "$PLUGIN_DIR/scripts/held-setting.sh" --entry)
case "$?" in
    0) ;;
    *)
        remove_tokens
        printf '%s\n' "$HELD_OUT" | grep '^next='
        exit 2
        ;;
esac

# --fleet=<id>, the fleet a dispatching coordinator runs this session in,
# taken out of the tokens before anything reads them. A malformed or repeated
# one stops the open with exit 2 before any session opens. Without it the
# session keeps its own fleet id or mints one once it is open.
FLEET_ID_SH="$PLUGIN_DIR/scripts/fleet-id.sh"
FLEET_OUT=$(bash "$FLEET_ID_SH" take "$TOKENS_FILE" 2>/dev/null)
case "$?" in
    0) FLEET=$(printf '%s\n' "$FLEET_OUT" | sed -n 's/^fleet=//p') ;;
    *)
        remove_tokens
        printf '%s\n' "$FLEET_OUT" | grep '^next='
        echo "$PROG: --fleet must be given at most once, as --fleet=<32 lowercase hexadecimal characters>" >&2
        exit 2
        ;;
esac

# fleet_ensure <session> [<from>] -- record the session's fleet id once it is
# open: the dispatcher's from --fleet=, else <from>'s (the waiting run a
# successor continues), else the session's own, else a new one. A failed
# write is a warning; the open stands.
fleet_ensure() {
    local for_id="$FLEET"
    if [ -z "$for_id" ] && [ -n "${2-}" ]; then
        for_id=$(bash "$FLEET_ID_SH" get "$2" 2>/dev/null | sed -n 's/^fleet_id=//p')
    fi
    bash "$FLEET_ID_SH" ensure "$1" ${for_id:+"$for_id"} </dev/null >/dev/null 2>&1 \
        || echo "$PROG: could not record a fleet id in $1; run fleet-id.sh ensure $1 to record one" >&2
}

# closing_baseline <session> [<from>]: record what the worktree held as this
# session opened, or copy the record of the session it carries on
# (scripts/run-close.sh). Only for a session just created. A failure is a
# warning: the run then stops at its end on files that were there before it.
closing_baseline() {
    bash "$SELF_DIR/../../../scripts/run-close.sh" baseline "$@" </dev/null >/dev/null 2>&1 \
        || echo "$PROG: could not record what the worktree held before $1 opened; its closing step will name those files as the run's own" >&2
}

TOKENS=$(cat -- "$TOKENS_FILE") || own_refusal "could not read the tokens file"
DIR=$(dirname -- "$TOKENS_FILE")
rm -f -- "$TOKENS_FILE"

# A deferral or delivery reason koto would refuse, refused here first in words
# a caller can act on. The check is shared with /execute's opener.
REFUSAL=$(vd_reason_chars_refusal "$TOKENS")
[ -z "$REFUSAL" ] || own_refusal "$REFUSAL"

# --koto-leg: at most once, naming the one leg /work-on answers. Without it
# the open is the plain one, with no leg and no attach.
LEGS=$(printf '%s' "$TOKENS" | jq -c '. as $t | [range(0; length) as $i
    | if $t[$i] == "--koto-leg" then ($t[$i + 1] // "")
      elif ($t[$i] | startswith("--koto-leg=")) then ($t[$i] | ltrimstr("--koto-leg="))
      else empty end]')
LEG=""
case "$(printf '%s' "$LEGS" | jq 'length')" in
    0) ;;
    1)
        LEG=$(printf '%s' "$LEGS" | jq -j '.[0]')
        [[ "$LEG" =~ $RE_LEG ]] \
            || own_refusal "--koto-leg must be <request-id>:work-on, with a request id matching ^[a-z0-9_][a-z0-9_-]{0,63}\$, got [$LEG]"
        ;;
    *) own_refusal "--koto-leg given more than once" ;;
esac

# Every token but --koto-leg's own value: what the input-shape checks below
# look at, with or without the leg.
REST=$(printf '%s' "$TOKENS" | jq -c '. as $t | [range(0; length) as $i
    | select(($t[$i] | startswith("--koto-leg")) | not)
    | select($i == 0 or $t[$i - 1] != "--koto-leg")
    | $t[$i]]')

# plan_among <json tokens> -- print the first token that names a PLAN, or
# nothing: a token whose file name is PLAN-*.md, or a .md file whose
# frontmatter says `schema: plan/v1` or `schema: plan/v2`. A token starting
# with `-` is a flag, never a path.
plan_among() {
    local t
    while IFS= read -r t; do
        [ -n "$t" ] || continue
        case "$(basename -- "$t")" in PLAN-*.md) printf '%s\n' "$t"; return 0 ;; esac
        if [ -f "$t" ] \
            && awk 'NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit 1; next }
                    /^---[[:space:]]*$/ { exit 1 }
                    /^schema:[[:space:]]*plan\/v[12][[:space:]]*$/ { found = 1; exit 0 }
                    END { exit found ? 0 : 1 }' "$t"; then
            printf '%s\n' "$t"; return 0
        fi
    done <<TOKENS_EOF
$(printf '%s' "$1" | jq -r '.[] | select(endswith(".md") and (startswith("-") | not))')
TOKENS_EOF
    return 0
}

# The inputs --koto-leg doesn't apply to. Without the leg this refuses
# nothing: a multi-pr PLAN run opens each issue's session here with the PLAN
# path in its tokens.
if [ -n "$LEG" ]; then
    if printf '%s' "$REST" | jq -e '.[0] == "--" and .[1] == "plan-backed"' >/dev/null; then
        own_refusal "--koto-leg does not apply to a plan-backed child: /execute receives its result"
    fi
    PLAN=$(plan_among "$REST")
    [ -z "$PLAN" ] || own_refusal "--koto-leg does not apply to a PLAN ($PLAN): one leg answers one issue's run"
fi

# A deferral to hosted CI needs its reason (shared with /execute's opener).
REFUSAL=$(vd_missing_reason_refusal "$TOKENS")
[ -z "$REFUSAL" ] || own_refusal "$REFUSAL"

# The run's entry mode, for koto-open.sh's session_opened event, and whether an
# issue number was given at all, for the partial delivery check below.
MODE=free_form
HAVE_ISSUE=0
for v in ${VARS[@]+"${VARS[@]}"}; do
    case "$v" in
        ISSUE_NUMBER=?*) MODE=issue_backed; HAVE_ISSUE=1 ;;
        ISSUE_NUMBER=*) MODE=issue_backed ;;
    esac
done

# A partial delivery needs its reason and one issue-backed run. Only the last
# occurrence of each flag is looked at; a repeat still reaches koto.
DELIVERY=$(printf '%s' "$TOKENS" | jq -r '[.[] | select(startswith("--delivery="))
    | ltrimstr("--delivery=")] | last // ""')
if [ "$DELIVERY" = partial ]; then
    DELIVERY_REASON=$(printf '%s' "$TOKENS" | jq -r '[.[] | select(startswith("--delivery-reason="))
        | ltrimstr("--delivery-reason=")] | last // ""')
    [ -n "$DELIVERY_REASON" ] \
        || own_refusal "--delivery=partial needs --delivery-reason=<why>: a partial delivery has to say what this pull request delivers and what stays open on the issue"
    [ "$HAVE_ISSUE" -eq 1 ] \
        || own_refusal "--delivery=partial needs an issue-backed run (an ISSUE_NUMBER --var): a free-form run has no issue to leave open"
    PLAN=$(plan_among "$REST")
    [ -z "$PLAN" ] \
        || own_refusal "--delivery=partial does not apply to a PLAN ($PLAN): one declaration would cover every issue the plan runs"
fi

# The claim read (see the header): decline an issue held elsewhere before any
# session exists.
CLAIM_NUM=""
CLAIM_REPO=""
for v in ${VARS[@]+"${VARS[@]}"}; do
    case "$v" in
        ISSUE_NUMBER=*) CLAIM_NUM=${v#ISSUE_NUMBER=} ;;
        ISSUE_REPO=*) CLAIM_REPO=${v#ISSUE_REPO=} ;;
    esac
done
# gh reads 007 as 7, so it is asked about as 7 too.
while [ "${CLAIM_NUM#0}" != "$CLAIM_NUM" ]; do CLAIM_NUM=${CLAIM_NUM#0}; done
# refuse_unaccepted <issue>: status 1, with the refusal printed, when the issue
# is a fault report nobody accepted. The caller cleans up and stops.
refuse_unaccepted() {
    local may=0 refusal
    # shellcheck source=../../../scripts/lib/fault-marking.sh
    . "$PLUGIN_DIR/scripts/lib/fault-marking.sh"
    fault_may_start "$1" || may=$?
    [ "$may" -ne 0 ] || return 0
    refusal=$(fault_refusal "$may" "$1")
    if [ "$may" -eq 1 ]; then
        printf 'refused=not-accepted\nissue=%s\nnext=%s\n' "$1" "$refusal"
    else
        printf "refused=unreadable\nissue=%s\nreason=whether %s may start work can't be told\nnext=%s\n" "$1" "$1" "$refusal"
    fi
    echo "$PROG: $refusal; no session was opened" >&2
    return 1
}
if [ "$CONTINUE" -eq 0 ]; then
    # A value that isn't a number is koto's to refuse (invalid_var), as before.
    if [[ "$CLAIM_NUM" =~ ^[1-9][0-9]*$ ]]; then
        CLAIM_ISSUE="$CLAIM_NUM"
        [ -z "$CLAIM_REPO" ] || CLAIM_ISSUE="$CLAIM_REPO#$CLAIM_NUM"
        CLAIM_RC=0
        CLAIM_OUT=$(bash "$PLUGIN_DIR/scripts/unit-claim.sh" read --issue "$CLAIM_ISSUE" --issue-parent 2>/dev/null) || CLAIM_RC=$?
        claim_line() { sed -n "/^$1=/{s/^$1=//p;q;}" <<<"$CLAIM_OUT"; }
        case "$CLAIM_RC" in
            0)
                refuse_unaccepted "$(claim_line issue)" || { remove_tokens; exit 2; }
                ;;
            10|11)
                remove_tokens
                printf 'refused=held\nholder=%s\nissue=%s\nnext=%s\n' \
                    "$(claim_line holders)" "$(claim_line issue)" "$(claim_line next)"
                echo "$PROG: $(claim_line issue) is $(claim_line claim) by $(claim_line holders), so no session was opened" >&2
                exit 2
                ;;
            14)
                remove_tokens
                printf 'refused=needs-assignment\nissue=%s\nnext=%s\n' "$(claim_line issue)" "$(claim_line next)"
                echo "$PROG: $(claim_line issue) is free, but @$(claim_line login) can't assign issues there, so no session was opened" >&2
                exit 2
                ;;
            12)
                remove_tokens
                printf 'refused=done\nissue=%s\nnext=%s\n' "$(claim_line issue)" "$(claim_line next)"
                echo "$PROG: $(claim_line issue) is already done, so no session was opened" >&2
                exit 2
                ;;
            *)
                remove_tokens
                CLAIM_REASON=$(claim_line reason)
                CLAIM_NEXT=$(claim_line next)
                printf 'refused=unreadable\nissue=%s\nreason=%s\nnext=%s\n' \
                    "$(claim_line issue)" "${CLAIM_REASON:-unit-claim.sh read exited $CLAIM_RC}" \
                    "${CLAIM_NEXT:-re-run once the issue can be read}"
                echo "$PROG: the claim on issue $CLAIM_ISSUE could not be read, so no session was opened" >&2
                exit 2
                ;;
        esac
    fi
fi

ROOT="${CLAUDE_PLUGIN_ROOT:-$PLUGIN_DIR}"

# Under --koto-leg, the level the live session's ledger last recorded, or
# nothing. A name held only under another directory's prefix reads as nothing
# (`level` exits 0 and prints nothing), so the open goes ahead as a new session.
# Anything but a clean read of nothing or one level name stops the
# open here, before koto init: passed on, it would reach koto as REVIEW_LEVEL,
# and koto's invalid_var would resolve a still-open leg as refused. The plain
# open never attaches, so it reads nothing.
LEVEL=""
if [ -n "$LEG" ]; then
    LEVEL_RC=0
    LEVEL=$(bash "$SELF_DIR/review-level.sh" level "$WORKFLOW" 2>"$DIR/level.err") || LEVEL_RC=$?
    case "$LEVEL_RC:$LEVEL" in
        0:|0:light|0:standard|0:full) ;;
        *)
            LEVEL_ERR=$( { printf '%s ' "$LEVEL"; cat -- "$DIR/level.err"; } 2>/dev/null | tr '\n' ' ')
            LEVEL_ERR=${LEVEL_ERR:0:300}
            rm -f -- "$DIR/level.err"
            remove_tokens
            printf 'failed=level_unreadable\n'
            echo "$PROG: could not read $WORKFLOW's review level (exit $LEVEL_RC), so the open stops with no koto init and the leg stays open: $LEVEL_ERR" >&2
            exit 66
            ;;
    esac
    rm -f -- "$DIR/level.err"
fi

# Under --koto-leg, the kind the live session's fix-kind ledger last recorded,
# or nothing, read and checked the way the level is above. Without it the
# attach would reset UNIT_KIND to empty while the ledger still records the
# kind.
KIND=""
if [ -n "$LEG" ]; then
    KIND_RC=0
    KIND=$(bash "$SELF_DIR/fix-kind.sh" kind "$WORKFLOW" 2>"$DIR/kind.err") || KIND_RC=$?
    case "$KIND_RC:$KIND" in
        0:|0:fix|0:change) ;;
        *)
            KIND_ERR=$( { printf '%s ' "$KIND"; cat -- "$DIR/kind.err"; } 2>/dev/null | tr '\n' ' ')
            KIND_ERR=${KIND_ERR:0:300}
            rm -f -- "$DIR/kind.err"
            remove_tokens
            printf 'failed=kind_unreadable\n'
            echo "$PROG: could not read $WORKFLOW's unit kind (exit $KIND_RC), so the open stops with no koto init and the leg stays open: $KIND_ERR" >&2
            exit 66
            ;;
    esac
    rm -f -- "$DIR/kind.err"
fi

PAIRS_FILE="$DIR/work-on-vars.json"
jq -nc --arg root "$ROOT" --arg level "$LEVEL" --arg kind "$KIND" --argjson tokens "$TOKENS" '
    def bound($t; $flag; $var):
        if $t == $flag then [[$var, $t]]
        elif ($t | startswith($flag + "=")) then [[$var, ($t | ltrimstr($flag + "="))]]
        else [] end;
    ($ARGS.positional | map([(split("=")[0]), (.[(index("=") + 1):])]))
    + [ $tokens[] | bound(.; "--review-floor"; "REVIEW_FLOOR")[] ]
    + [ $tokens[] | bound(.; "--review-ceiling"; "REVIEW_CEILING")[] ]
    + [ $tokens[] | bound(.; "--verification"; "VERIFICATION")[] ]
    + [ $tokens[] | bound(.; "--verification-reason"; "VERIFICATION_DEFERRAL_REASON")[] ]
    + [ $tokens[] | bound(.; "--delivery"; "DELIVERY")[] ]
    + [ $tokens[] | bound(.; "--delivery-reason"; "DELIVERY_REASON")[] ]
    + [ $tokens[] | bound(.; "--ci-wait"; "CI_WAIT")[] ]
    + [["PLUGIN_ROOT", $root]]
    + (if $level == "" then [] else [["REVIEW_LEVEL", $level]] end)
    + (if $kind == "" then [] else [["UNIT_KIND", $kind]] end)' --args ${VARS[@]+"${VARS[@]}"} > "$PAIRS_FILE" \
    || { rm -f -- "$PAIRS_FILE"; own_refusal "could not write the variables file"; }

KOTO="${KOTO_BIN:-koto}"

# finish_continue <rc> -- remove the pairs file and the tokens directory and
# exit <rc>: koto-open.sh does this on its own path, which a continuation
# doesn't take.
finish_continue() {
    rm -f -- "$PAIRS_FILE"
    remove_tokens
    exit "$1"
}

# A run waiting on its question is continued (see the header).
if [ "$CONTINUE" -eq 1 ]; then
    command -v "$KOTO" >/dev/null || { printf 'failed=koto_missing\n'; echo "$PROG: koto is not on PATH" >&2; finish_continue 127; }
    HEAD="$WORKFLOW"
    HOPS=0
    while :; do
        NEXT=$("$KOTO" session hierarchy --json "$HEAD" | jq -r '(.successors // []) | last // empty') \
            || { printf 'failed=chain_unreadable\n'; echo "$PROG: could not read the sessions continuing $HEAD" >&2; finish_continue 2; }
        [ -n "$NEXT" ] || break
        HOPS=$((HOPS + 1))
        [ "$HOPS" -le 32 ] \
            || { printf 'failed=chain_unreadable\n'; echo "$PROG: more than 32 sessions continue $WORKFLOW" >&2; finish_continue 2; }
        HEAD="$NEXT"
    done
    STATUS=$("$KOTO" status "$HEAD") \
        || { printf 'failed=status_unreadable\n'; echo "$PROG: could not read $HEAD's status" >&2; finish_continue 2; }
    HEAD_STATE=$(printf '%s' "$STATUS" | jq -r '.current_state // empty')
    if [ "$HEAD_STATE" != done_waiting ]; then
        if [ "$HEAD" = "$WORKFLOW" ]; then
            printf 'refused=not_waiting\n'
            echo "$PROG: $WORKFLOW is at ${HEAD_STATE:-no readable state}, not done_waiting: there is no waiting run to continue" >&2
        else
            printf 'refused=superseded\nsession=%s\n' "$HEAD"
            echo "$PROG: $WORKFLOW is continued by $HEAD, at ${HEAD_STATE:-no readable state}: resume $HEAD" >&2
        fi
        finish_continue 2
    fi
    QID=$(printf '%s' "$STATUS" | jq -r '.result.payload.question // empty')
    [ -n "$QID" ] \
        || { printf 'failed=no_question\n'; echo "$PROG: $HEAD is at done_waiting with no question in its result" >&2; finish_continue 2; }
    OPEN=$("$KOTO" decisions history -- "$QID" | jq -r '.open') \
        || { printf 'failed=question_unreadable\n'; echo "$PROG: could not read the question $QID" >&2; finish_continue 2; }
    if [ "$OPEN" = true ]; then
        printf 'waiting=%s\nsession=%s\n' "$QID" "$HEAD"
        echo "$PROG: $HEAD is waiting on the question $QID, which is still open" >&2
        finish_continue 3
    fi
    [ "$OPEN" = false ] \
        || { printf 'failed=question_unreadable\n'; echo "$PROG: the question $QID reads neither open nor closed" >&2; finish_continue 2; }
    # A question closed without an answer (withdrawn) leaves the successor
    # nothing to cite, so no successor is opened: the waiting run stays where
    # it is, and the work starts fresh.
    OUTCOME=$("$KOTO" decisions history -- "$QID" | jq -r '.answer.outcome // empty') \
        || { printf 'failed=question_unreadable\n'; echo "$PROG: could not read the question $QID" >&2; finish_continue 2; }
    case "$OUTCOME" in
        answered|settled) ;;
        *)
            printf 'refused=withdrawn\nquestion=%s\nsession=%s\n' "$QID" "$HEAD"
            echo "$PROG: the question $QID that $HEAD waits on was closed without an answer (${OUTCOME:-no answer}): there is nothing to continue from; start the work fresh" >&2
            finish_continue 2
            ;;
    esac
    # The claim isn't read again, but the issue may have become a fault report
    # while the run waited, or lost its verdict. A call that leaves the issue
    # out is asked about the one the waiting run was opened on, as its own log
    # has it.
    if [ "$HAVE_ISSUE" -eq 0 ]; then
        HEAD_DIR=$("$KOTO" session dir "$HEAD") \
            && HEAD_VARS=$(jq -sc '[.[] | select(.type == "workflow_initialized")][0] // error("no workflow_initialized event") | .payload.variables // {}' "$HEAD_DIR/koto-$HEAD.state.jsonl") \
            || { printf 'failed=issue_unreadable\n'; echo "$PROG: could not read which issue $HEAD is on" >&2; finish_continue 2; }
        CLAIM_NUM=$(printf '%s' "$HEAD_VARS" | jq -r 'select(.ISSUE_SOURCE != "plan_outline") | .ISSUE_NUMBER // empty')
        while [ "${CLAIM_NUM#0}" != "$CLAIM_NUM" ]; do CLAIM_NUM=${CLAIM_NUM#0}; done
        [ -n "$CLAIM_REPO" ] || CLAIM_REPO=$(printf '%s' "$HEAD_VARS" | jq -r '.ISSUE_REPO // empty')
    fi
    if [[ "$CLAIM_NUM" =~ ^[1-9][0-9]*$ ]]; then
        refuse_unaccepted "$CLAIM_REPO#$CLAIM_NUM" || finish_continue 2
    fi
    if [ "$HAVE_DISPATCHER" -eq 1 ]; then
        ORIGIN_OUT=$("$KOTO" session origin "$HEAD") \
            || { printf 'failed=origin_unreadable\n'; echo "$PROG: could not read $HEAD's dispatcher" >&2; finish_continue 2; }
        WAS=$(printf '%s' "$ORIGIN_OUT" | jq -r 'select(.origin.state == "dispatched") | .origin.dispatcher // empty') \
            || { printf 'failed=origin_unreadable\n'; echo "$PROG: could not read $HEAD's dispatcher" >&2; finish_continue 2; }
        if [ "$WAS" != "$DISPATCHER" ]; then
            printf 'refused=dispatcher_differs\ndispatcher=%s\nsession=%s\n' "${WAS:-none}" "$HEAD"
            echo "$PROG: $HEAD was dispatched by ${WAS:-no session}, not $DISPATCHER: a continuation keeps the waiting run's dispatcher" >&2
            finish_continue 2
        fi
    fi
    if [ -n "$LEG" ]; then
        # A leg-bound run (see the header): the waiting session itself is
        # rewound and attached under the new leg.
        ARC=0
        ANSWER=$(bash "$SELF_DIR/decide-first-gate.sh" --answer "$HEAD" "$QID") || ARC=$?
        [ "$ARC" -eq 0 ] \
            || { printf 'failed=question_unreadable\n'; echo "$PROG: could not read whose answer closed $QID (decide-first-gate.sh exit $ARC)" >&2; finish_continue 2; }
        if [ -z "$ANSWER" ]; then
            printf 'refused=answer_without_authority\nquestion=%s\nsession=%s\n' "$QID" "$HEAD"
            echo "$PROG: the answer that closed $QID carries no authority over $HEAD (its own, or from a session that is not its dispatcher linked before the raise): raise the question again" >&2
            finish_continue 2
        fi
        RW=$("$KOTO" rewind "$HEAD" --rationale "continued under the leg $LEG on the answer $ANSWER to $QID")
        RW_RC=$?
        RW_STATE=$(printf '%s' "$RW" | jq -r '.state // empty')
        if [ "$RW_RC" -ne 0 ] || [ "$RW_STATE" != waiting_record ]; then
            printf 'failed=rewind\nsession=%s\n' "$HEAD"
            echo "$PROG: koto rewind $HEAD (exit $RW_RC) left it at ${RW_STATE:-no readable state}, not waiting_record: $RW" >&2
            finish_continue 2
        fi
        printf 'continued=waiting\nquestion=%s\n' "$QID"
        OUT=$(bash "$KOTO_OPEN" "$HEAD" "$TEMPLATE" "$PAIRS_FILE" --attach-live --koto-leg "$LEG" \
            --event-field "unit.mode=$MODE")
        RC=$?
        [ -n "$OUT" ] && printf '%s\n' "$OUT"
        case "$OUT" in
            opened=attached*)
                fleet_ensure "$HEAD"
                printf 'session=%s\n' "$HEAD"
                if [ "$HAVE_DISPATCHER" -eq 1 ] && [ "$RC" -eq 0 ]; then
                    dl_link "$KOTO" "$HEAD" "$DISPATCHER" || true
                fi
                ;;
            *)
                # The attach was refused (most often because the request the
                # run answered is still open: a session answers one live leg).
                # A second rewind puts the session back at done_waiting, so the
                # waiting run reads as it did before this call.
                RB=$("$KOTO" rewind "$HEAD" --rationale "restored: the attach under $LEG was refused")
                RB_STATE=$(printf '%s' "$RB" | jq -r '.state // empty')
                if [ "$RB_STATE" = done_waiting ]; then
                    printf 'restored=done_waiting\nsession=%s\n' "$HEAD"
                else
                    printf 'failed=restore\nsession=%s\n' "$HEAD"
                    echo "$PROG: the attach under $LEG was refused and koto rewind left $HEAD at ${RB_STATE:-no readable state}, not done_waiting: $RB" >&2
                fi
                [ "$RC" -ne 0 ] || RC=2
                ;;
        esac
        rm -f -- "$PAIRS_FILE"
        remove_tokens
        exit "$RC"
    fi
    N=""
    case "$HEAD" in *-r[0-9]*) N=${HEAD##*-r} ;; esac
    case "$N" in
        ''|*[!0-9]*) SUCC="$HEAD-r2" ;;
        *) SUCC="${HEAD%-r*}-r$((N + 1))" ;;
    esac
    INIT=$("$KOTO" init "$SUCC" --template "$TEMPLATE" --vars-file "$PAIRS_FILE" \
        --continues "$HEAD" --supersede --carry "" --expect-state done_waiting)
    INIT_RC=$?
    if [ "$INIT_RC" -ne 0 ]; then
        CODE=$(printf '%s' "$INIT" | jq -r '.code // empty')
        printf 'refused=%s\n' "${CODE:-succession_failed}"
        echo "$PROG: koto refused to continue $HEAD as $SUCC: $INIT" >&2
        finish_continue "$INIT_RC"
    fi
    fleet_ensure "$SUCC" "$HEAD"
    closing_baseline "$SUCC" "$HEAD"
    printf 'opened=continued\ncontinues=%s\nsession=%s\n' "$HEAD" "$SUCC"
    if [ "$HAVE_DISPATCHER" -eq 1 ]; then
        dl_link "$KOTO" "$SUCC" "$DISPATCHER" || true
    fi
    finish_continue 0
fi

set -- "$WORKFLOW" "$TEMPLATE" "$PAIRS_FILE"
[ -z "$LEG" ] || set -- "$@" --attach-live --koto-leg "$LEG"
OUT=$(bash "$KOTO_OPEN" "$@" --event-field "unit.mode=$MODE")
RC=$?
[ -n "$OUT" ] && printf '%s\n' "$OUT"
case "$OUT" in
    opened=*)
        fleet_ensure "$WORKFLOW"
        [ "${OUT%%$'\n'*}" != opened=new ] || closing_baseline "$WORKFLOW"
        printf 'session=%s\n' "$WORKFLOW"
        # A failed link has printed its warning and recorded it; the open stands.
        # koto-open.sh prints opened= only on exit 0; the check keeps it so if
        # that ever changes. It runs the koto KOTO_BIN names, as this does.
        if [ "$HAVE_DISPATCHER" -eq 1 ] && [ "$RC" -eq 0 ]; then
            dl_link "${KOTO_BIN:-koto}" "$WORKFLOW" "$DISPATCHER" || true
        fi
        ;;
esac
exit "$RC"
