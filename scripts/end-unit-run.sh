#!/usr/bin/env bash
# end-unit-run.sh -- end a worker's run whose unit is over, and every run below
# it.
#
# A unit can end while the run working on it is still open: its pull request
# landed another way, or the unit was dropped. The run then stands at a state
# that waits for something nobody will send. The five worker templates
# (work-on, scope, execute, execute-coordinated, deliver) each have a failure
# terminal, `unit_ended`, with an edge from every state that only a directed
# transition takes. This script takes it, for the run it's given and for each
# run still going below that one, so the result says `outcome: unit-ended` and
# reaches whoever asked for the run.
#
# Usage:
#   end-unit-run.sh --session <run>
#
# Run it from anywhere inside the niwa instance the run belongs to.
#
# What it does, in order:
#   1. Reads the runs below <run> from `koto session hierarchy --json`: every
#      session that names one above it as its parent, its dispatcher or its
#      chain's parent, all the way down. Names come only from that output,
#      since koto may give a child a suffix its parent didn't choose.
#   2. Reads each one that is still going, and changes nothing until all of
#      them can be ended: each is anchored in this instance, and each either
#      has the ending, is a skill's own session (koto-templates/
#      skill-session.md), which is closed instead, or is a criteria grader
#      (koto-templates/doc-criteria/) that a stopped step left waiting, which
#      is cancelled, as scripts/doc-criteria.sh does with its own.
#   3. Ends them, deepest first and <run> last. A skill's session is closed
#      with `skill-session.sh close <name> abandoned`, and a grader is
#      cancelled with `koto cancel`. A workflow run gets a recorded decision
#      that names unit_ended, then `koto next <name> --no-cleanup --to
#      unit_ended`. Each is run from the session's own checkout, which is
#      where koto accepts it.
#
# A run that has finished or was cancelled is left as it is, so after a cut at
# any point the same command ends what is left. It removes no session, raises
# no question, and touches no branch, pull request or file of the unit.
#
# Output: `closed <name>`, `cancelled <name>` or `ended <name>` for each session
# as it goes, then one last line, which is the answer:
#
#   exit 0   unit-ended <run>             every run is at an end state
#   exit 3   cannot-end <name>: <why>     <name> has no such ending: it was
#                                         started on a template from an earlier
#                                         release, or on another template.
#                                         Nothing was changed
#   exit 1   cannot-end <name>: <why>     koto refused, in koto's words, or
#                                         <name> isn't this instance's to end.
#                                         Nothing was changed unless a line
#                                         above it says so
#   exit 64  (usage, on stderr)
#
# <name> is the run that stopped it, <run> itself or one below it.
#
# Environment: KOTO_BIN names koto (default: koto).
# Requires koto with `session hierarchy` (0.59.1, the floor in .tsuku.toml) and
# jq. bash 3.2 compatible.
set -uo pipefail

KOTO="${KOTO_BIN:-koto}"
HERE=$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit 1

usage() {
    [ $# -eq 0 ] || printf 'end-unit-run: %s\n' "$1" >&2
    printf 'usage: end-unit-run.sh --session <run>\n' >&2
    exit 64
}

RUN=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session)
            [ $# -ge 2 ] && [ -n "$2" ] || usage "--session needs a run's name"
            [ -z "$RUN" ] || usage "--session given more than once"
            RUN=$2
            shift 2
            ;;
        *) usage "unknown argument: $1" ;;
    esac
done
[ -n "$RUN" ] || usage
case "$RUN" in
    [A-Za-z0-9]*) ;;
    *) usage "not a run's name: $RUN" ;;
esac
case "$RUN" in
    *[!A-Za-z0-9._~-]*) usage "not a run's name: $RUN" ;;
esac

# cannot <exit> <name> <why>: the last line, on one line whatever <why> holds.
cannot() {
    printf 'cannot-end %s: %s\n' "$2" "$(printf '%s' "$3" | tr '\n\t' '  ')"
    exit "$1"
}

for bin in "$KOTO" jq; do
    command -v "$bin" >/dev/null 2>&1 || cannot 1 "$RUN" "$bin is not on PATH"
done

W=$(mktemp -d "${TMPDIR:-/tmp}/end-unit-run.XXXXXX") || cannot 1 "$RUN" "could not make a scratch directory"
trap 'rm -rf "$W"' EXIT

# message: what the last koto call said went wrong. Its JSON carries it; a
# refusal made before that is on stderr.
message() {
    local m
    m=$(jq -r '(.error.message? // .error? // empty) | strings' "$W/out" 2>/dev/null)
    [ -n "$m" ] || m=$(tail -n 1 "$W/err")
    printf '%s' "${m:-koto gave no reason}"
}

# instance_of <dir>: the nearest directory at or above it that holds
# .niwa/instance.json, empty when there is none. A checkout that is gone is
# walked by its recorded path.
instance_of() {
    local d
    d=$(cd -P "$1" 2>/dev/null && pwd -P) || d=$1
    while [ -n "$d" ] && [ "$d" != / ]; do
        if [ -f "$d/.niwa/instance.json" ]; then
            printf '%s' "$d"
            return 0
        fi
        case "$d" in */*) d=${d%/*} ;; *) d="" ;; esac
    done
}

INSTANCE=$(instance_of "$PWD")
[ -n "$INSTANCE" ] || cannot 1 "$RUN" "not started inside a niwa instance: no .niwa/instance.json at or above $PWD"

# --- 1. the runs below ------------------------------------------------------

"$KOTO" session hierarchy "$RUN" --json >"$W/out" 2>"$W/err" || cannot 1 "$RUN" "$(message)"

# Each member lists the links that joined it, `holder` naming `target` as the
# session above it. The hierarchy also holds what is above <run> and beside it,
# so the walk follows those links down from <run> alone. A session's depth is
# its longest way down from <run>, so none is ended before one below it; the
# bound on the walk stops links that go round.
jq -r --arg run "$RUN" '
    [.members[] | select(.kind == "koto_session" and .absent != true)] as $m
    | ($m | map({(.name): .alive}) | add // {}) as $alive
    | [$m[].joined_by[]?
        | select(.via == "parent_workflow" or .via == "dispatched-by link" or .via == "chain/parent")
        | {down: .holder, up: .target} | select(.down != $run)] | unique as $links
    | reduce range(0; $m | length) as $_ ({($run): 0};
        reduce $links[] as $l (.;
            if .[$l.up] == null then .
            else .[$l.down] = ([.[$l.down] // 0, .[$l.up] + 1, ($m | length)] | [.[0], ([.[1], .[2]] | min)] | max)
            end))
    | to_entries | map(select($alive[.key] == true))
    | sort_by([(.key == $run), -.value, .key]) | .[].key
' "$W/out" >"$W/live" 2>"$W/err" || cannot 1 "$RUN" "koto's hierarchy of it can't be read"

# --- 2. can every one of them be ended? ---------------------------------------

"$KOTO" session list >"$W/list" 2>"$W/err" || { : >"$W/out"; cannot 1 "$RUN" "$(message)"; }

: >"$W/plan"
while IFS= read -r name; do
    dir=$(jq -r --arg n "$name" '.[] | select(.id == $n) | .execution_dir // empty' "$W/list" 2>/dev/null)
    [ -n "$dir" ] || cannot 1 "$name" "koto records no checkout for it"
    [ "$(instance_of "$dir")" = "$INSTANCE" ] \
        || cannot 1 "$name" "its checkout $dir is outside the instance this was started in, $INSTANCE"
    [ -d "$dir" ] || cannot 1 "$name" "its checkout $dir is gone, and koto moves a run only from there"

    "$KOTO" status "$name" >"$W/out" 2>"$W/err" || cannot 1 "$name" "$(message)"
    # It can have finished since the hierarchy was read.
    [ "$(jq -r '.is_terminal' "$W/out" 2>/dev/null)" != true ] || continue
    template=$(jq -r '.template_path // empty' "$W/out" 2>/dev/null)
    state=$(jq -r '.current_state // empty' "$W/out" 2>/dev/null)
    how=$(jq -r --arg s "$state" '
        if .name == "skill-session" then "close"
        elif (.name | startswith("doc-criteria/")) then "cancel"
        elif any(.states[$s].transitions[]?; .target == "unit_ended") then "end"
        else "none" end' "$template" 2>"$W/err") \
        || cannot 1 "$name" "its compiled template can't be read"
    [ "$how" != none ] \
        || cannot 3 "$name" "its template has no unit_ended ending at $state; it was started on an earlier release, or isn't a worker's run"
    printf '%s\t%s\t%s\n' "$how" "$name" "$dir" >>"$W/plan"
done <"$W/live"

# --- 3. end them -----------------------------------------------------------

jq -n --arg run "$RUN" '{choice: "unit_ended",
    rationale: "the unit \($run) was working on is over, so this run is ended with a directed transition to unit_ended"}' \
    >"$W/decision.json" || cannot 1 "$RUN" "could not write the decision"

# over <name>: is it finished or cancelled by now? Someone else can end a run
# between the reading and the ending, and that is as good.
over() {
    "$KOTO" status "$1" 2>/dev/null | jq -e '.is_terminal == true' >/dev/null 2>&1 && return 0
    "$KOTO" session hierarchy "$1" --json 2>/dev/null \
        | jq -e --arg n "$1" 'any(.members[]; .name == $n and .alive == false)' >/dev/null 2>&1
}

while IFS=$'\t' read -r how name dir <&3; do
    if [ "$how" = close ]; then
        if (cd "$dir" && "${BASH:-bash}" "$HERE/skill-session.sh" close "$name" abandoned) >"$W/out" 2>"$W/err"; then
            printf 'closed %s\n' "$name"
            continue
        fi
        over "$name" || cannot 1 "$name" "$(message)"
        continue
    fi

    if [ "$how" = cancel ]; then
        if (cd "$dir" && "$KOTO" cancel "$name") >"$W/out" 2>"$W/err"; then
            printf 'cancelled %s\n' "$name"
            continue
        fi
        over "$name" || cannot 1 "$name" "$(message)"
        continue
    fi

    # The decision is the run's own record of why it was moved. A run cut
    # between the two steps already holds it.
    if ! "$KOTO" decisions list "$name" 2>/dev/null \
        | jq -e 'any(.decisions.items[]?; .choice == "unit_ended")' >/dev/null 2>&1; then
        (cd "$dir" && "$KOTO" decisions record "$name" --with-data "@$W/decision.json") >"$W/out" 2>"$W/err" \
            || { over "$name" && continue; cannot 1 "$name" "$(message)"; }
    fi
    (cd "$dir" && "$KOTO" next "$name" --no-cleanup --to unit_ended) >"$W/out" 2>"$W/err"
    if jq -e '.action == "done" and .state == "unit_ended"' "$W/out" >/dev/null 2>&1; then
        printf 'ended %s\n' "$name"
    elif ! over "$name"; then
        cannot 1 "$name" "$(message)"
    fi
done 3<"$W/plan"

printf 'unit-ended %s\n' "$RUN"
