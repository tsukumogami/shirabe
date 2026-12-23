#!/usr/bin/env bash
# check-handoff.sh -- check one skill's hand-off to another, with no model.
#
# Usage: scripts/check-handoff.sh <from> <to> [<part>]
#
# <from> is the skill that hands off and <to> the skill that receives it: in
# `check-handoff.sh deliver execute`, /deliver opens a koto request and runs
# /execute on its `execute` leg; in `check-handoff.sh execute work-on`,
# /execute's spawn_and_await materializes work-on.md children; in
# `check-handoff.sh coordinate work-on`, /coordinate's wait_leg reads a
# templated leg (`leg: "{{WAIT_LEG}}"`) that dispatch-worker.sh opened from
# work-on's row in skills/coordinate/references/entry-points.tsv. The
# script-graded eval cases name it in their `run` field
# (scripts/lib/script-cases.py runs them), and anyone can run it directly.
#
# Four checks, each printing one PASS line when it holds or a FAIL line per
# problem, every line naming its check:
#
#   receiving-side contract  the target template's file name, outcome words
#                            and result keys against what the caller's leg
#                            gate expects and copies, per outcome
#                            (scripts/check-handoff.results.tsv declares the
#                            keys a target carries for an outcome by design),
#                            and --koto-leg in the target's SKILL.md; for a
#                            child hand-off, the child template reference
#                            resolving to the target's template
#   rendered directive       the state waiting on the target renders a
#                            directive naming skill <to> and
#                            --koto-leg=<req>:<leg> (for a child, the child
#                            template's file; for a templated leg, the gate
#                            reads a request and leg a state captures)
#   attach                   the real target template attached with
#                            `koto init --koto-leg` to a fresh request the
#                            caller's own opener created (for a child, opened
#                            with `koto init --parent` under the real caller;
#                            for a templated leg, a request in the shape
#                            dispatch-worker.sh opens from the row)
#   routes                   the caller's suites for the edge, from
#                            scripts/check-handoff.routes.tsv, run with
#                            HANDOFF_ROUTE=<to> so a suite that takes the
#                            selector runs only the sections on the
#                            hand-off to <to>; the others run whole
#
# With no <part> all four run. <part> runs one piece of the hand-off, so an
# eval case can hold that piece under its own time limit:
#
#   contract                 the first three checks, and no route suite
#   <suite>                  the routes check on one suite of the edge, by
#                            file name (wait-target_test.sh)
#   <suite>.<k>-of-<n>       the routes check on every n-th of that suite's
#                            sections on the route, from the k-th, for a suite
#                            whose row in scripts/check-handoff.routes.tsv
#                            declares n slices. Such a suite has no whole
#                            <suite> part. Each section runs in a process of
#                            its own, picked through the suite's own selector,
#                            and the part fails on one that didn't run, so a
#                            section added to the suite joins a slice by itself
#
# scripts/lib/check-evals-shape.py holds a skill whose cases split an edge to
# a case for every part of it, so a split leaves nothing unrun. A route
# part's PASS line names the part after `routes:`.
#
# scripts/lib/check-handoff.py runs the first three; its header has the
# details. The routes check fails on a suite that exits non-zero, prints a
# SKIP line, or reports no passing case, so a suite that skipped for want of
# a tool never passes the case.
#
# Every koto call, the suites' included, runs against a scratch koto store:
# scripts/lib/koto-test-guard.sh clears koto's store variables and sets a
# scratch HOME before anything starts, and the scratch directories are removed
# on exit. The caller's own koto sessions are never read or written.
#
# Exit codes:
#   0  every check held
#   1  a check failed, or koto (with --koto-leg) or python3 is missing
#   2  usage error, a <part> the edge doesn't have included
#
# Needs koto with `koto init --koto-leg`, python3, and what the route suites
# need (jq, git).
#
# bash 3.2 floor: no associative arrays, no mapfile, no ${var,,}.

set -u

usage() {
    echo "usage: check-handoff.sh <from> <to> [<part>]" >&2
    exit 2
}

[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || usage
FROM=$1
TO=$2
PART=${3-}
[ "$#" -eq 2 ] || [ -n "$PART" ] || usage
for arg in "$FROM" "$TO" "${PART:-contract}"; do
    case "$arg" in
        ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*)
            echo "check-handoff: argument [$arg] does not match [A-Za-z0-9][A-Za-z0-9._-]*" >&2
            exit 2 ;;
    esac
done

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 2
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd -P) || exit 2
for arg in "$FROM" "$TO"; do
    [ -d "$REPO_ROOT/skills/$arg" ] || {
        echo "check-handoff: skills/$arg is not a directory" >&2
        exit 2
    }
done

# The caller's suites that walk its hand-off to <to>, from
# scripts/check-handoff.routes.tsv (from, to, suite and, for a sliced suite,
# <selector variable>/<slices>; the suite relative to the repository). The
# suites that take HANDOFF_ROUTE run only that route's sections under it; the
# others run whole. handoff_parts in scripts/lib/script-cases.py reads the same
# rows to tell which parts an eval case may name, so the two must agree.
ROUTES="$REPO_ROOT/scripts/check-handoff.routes.tsv"
TAB=$(printf '\t')
SUITES=""
if [ -f "$ROUTES" ]; then
    SUITES=$(awk -F "$TAB" -v f="$FROM" -v t="$TO" \
        '$0 !~ /^#/ && (NF == 3 || NF == 4) && $1 == f && $2 == t { print $3 }' "$ROUTES")
fi

# What <part> picks: the contract checks, the suites, and for a slice the
# suite's selector variable (SELECTOR), the slice (SLICE) and how many there
# are (SLICES).
RUN_CONTRACT=1
RUN_ROUTES=1
SELECTOR=""
SLICE=0
SLICES=0
if [ "$PART" = contract ]; then
    RUN_ROUTES=0
elif [ -n "$PART" ]; then
    RUN_CONTRACT=0
    picked=""
    if [ -f "$ROUTES" ]; then
        # One line per match: suite, selector, slice, slices.
        picked=$(awk -F "$TAB" -v f="$FROM" -v t="$TO" -v p="$PART" '
            $0 ~ /^#/ || $1 != f || $2 != t { next }
            { base = $3; sub(/.*\//, "", base) }
            NF == 3 && base == p { print $3, "-", 0, 0 }
            NF == 4 && $4 ~ /^[A-Z][A-Z0-9_]*\/[1-9][0-9]*$/ {
                split($4, s, "/")
                for (k = 1; k <= s[2]; k++)
                    if (base "." k "-of-" s[2] == p) print $3, s[1], k, s[2]
            }' "$ROUTES")
    fi
    case "$picked" in
        '')
            echo "check-handoff: [$PART] is not a part of $FROM -> $TO: neither contract nor a suite or slice scripts/check-handoff.routes.tsv gives that hand-off" >&2
            exit 2 ;;
        *"
"*)
            echo "check-handoff: [$PART] names more than one suite of $FROM -> $TO in scripts/check-handoff.routes.tsv" >&2
            exit 2 ;;
    esac
    read -r SUITES SELECTOR SLICE SLICES <<EOF
$picked
EOF
    [ "$SELECTOR" != - ] || SELECTOR=""
fi

# koto first: every check needs it, and a koto without --koto-leg can neither
# attach nor run the engine suites, which would otherwise SKIP.
if ! command -v koto >/dev/null; then
    echo "FAIL: handoff $FROM -> $TO: koto is not on PATH; every check needs it"
    exit 1
fi
if ! koto init --help 2>/dev/null | grep -q -- '--koto-leg'; then
    echo "FAIL: handoff $FROM -> $TO: this koto's init has no --koto-leg; the attach and the engine suites need a koto that has it"
    exit 1
fi
if ! command -v python3 >/dev/null; then
    echo "FAIL: handoff $FROM -> $TO: python3 is not on PATH"
    exit 1
fi

# shellcheck source=lib/koto-test-guard.sh
. "$REPO_ROOT/scripts/lib/koto-test-guard.sh" || exit 1

WORK=$(mktemp -d "${TMPDIR:-/tmp}/check-handoff.XXXXXX") || {
    echo "FAIL: handoff $FROM -> $TO: could not make a temporary directory"
    exit 1
}
ktg_on_exit 'rm -rf "$WORK"'

rc=0
if [ "$RUN_CONTRACT" -eq 1 ]; then
    python3 "$REPO_ROOT/scripts/lib/check-handoff.py" "$FROM" "$TO" "$WORK" || rc=1
fi
[ "$RUN_ROUTES" -eq 1 ] || exit "$rc"

# --- routes -----------------------------------------------------------------

ESC=$(printf '\033')
routes_ok=1
if [ ! -f "$ROUTES" ]; then
    echo "FAIL: handoff $FROM -> $TO: routes: scripts/check-handoff.routes.tsv does not exist"
    routes_ok=0
elif [ -z "$SUITES" ]; then
    echo "FAIL: handoff $FROM -> $TO: routes: no route suites are declared for this hand-off in scripts/check-handoff.routes.tsv (a row is tab-separated: from, to, suite and, for a sliced suite, <VARIABLE>/<slices>)"
    routes_ok=0
fi

# run_suite <suite> [<section title>]: run the suite on this route, or one
# section of it through SELECTOR, and print FAIL lines when it didn't pass.
run_suite() {
    local suite="$1" title="${2-}" out="$WORK/suite.out" src=0
    local under="HANDOFF_ROUTE=$TO" counts passed failed reason=""
    [ -z "$title" ] || under="$under $SELECTOR=$title"
    (
        cd "$REPO_ROOT" || exit 1
        export HANDOFF_ROUTE="$TO"
        [ -z "$title" ] || export "$SELECTOR=$title"
        exec bash "$suite"
    ) >"$out" 2>&1 </dev/null || src=$?
    # Colour codes off, so FAIL and SKIP lines read the same from every suite.
    sed "s/$ESC\[[0-9;]*m//g" "$out" >"$out.plain"
    counts=$(grep -E '[0-9]+ passed, [0-9]+ failed' "$out.plain" | tail -n 1 \
        | sed -E 's/^/ /; s/.*[^0-9]([0-9]+) passed, ([0-9]+) failed.*/\1 \2/')
    passed=${counts% *}
    failed=${counts#* }
    if [ "$src" -ne 0 ]; then
        reason="exited $src"
    elif grep -q '^SKIP' "$out.plain"; then
        reason="skipped: $(grep -m 1 '^SKIP' "$out.plain")"
    elif [ -z "$counts" ] || [ "${passed:-0}" -eq 0 ]; then
        reason="reported no passing case"
    elif [ "${failed:-0}" -ne 0 ]; then
        reason="reported $failed failed"
    elif [ -n "$title" ] && ! grep -qxF -- "== $title ==" "$out.plain"; then
        reason="didn't run the section"
    fi
    [ -n "$reason" ] || return 0
    echo "FAIL: handoff $FROM -> $TO: routes: $suite ($under) $reason:"
    # The suite's own failing lines, each with the detail line after it,
    # the first 40 only. sed reads to the end rather than stopping at
    # line 40, so no stage before it is cut off.
    grep -E -A 1 '^(FAIL|SKIP)' "$out.plain" | grep -v '^--$' | sed -n '1,40s/^/    /p'
    tail -n 1 "$out.plain" | sed 's/^/    /'
    return 1
}

# slice_titles <suite>: the titles of the slice's sections, one per line, read
# from the suite's `section "<routes>" "<title>"` calls. A call written any
# other way can't be assigned to a slice, so it fails the read, naming the line.
slice_titles() {
    awk -F '"' -v t="$TO" -v k="$SLICE" -v n="$SLICES" '
        /^[ \t]*#/ || !/(^|[^A-Za-z0-9_-])section[ \t]+["$\047]/ { next }
        !/^(if )?section "[^"$`\\]*" "[^"$`\\]+"/ {
            print "line " NR ": " $0 > "/dev/stderr"; bad = 1; next
        }
        index(" " $2 " ", " " t " ") { if (seen++ % n == k - 1) print $4 }
        END { exit bad }' "$REPO_ROOT/$1"
}

for suite in $SUITES; do
    if [ ! -f "$REPO_ROOT/$suite" ]; then
        echo "FAIL: handoff $FROM -> $TO: routes: $suite does not exist"
        routes_ok=0
    elif [ -z "$SELECTOR" ]; then
        run_suite "$suite" || routes_ok=0
    elif ! slice_titles "$suite" >"$WORK/titles" 2>"$WORK/titles.err"; then
        echo "FAIL: handoff $FROM -> $TO: routes: $suite has a section call that can't be put in a slice; write it as \`section \"<routes>\" \"<title>\"\`:"
        sed 's/^/    /' "$WORK/titles.err"
        routes_ok=0
    elif [ ! -s "$WORK/titles" ]; then
        echo "FAIL: handoff $FROM -> $TO: routes: $suite has no section on this route for slice $SLICE of $SLICES"
        routes_ok=0
    else
        while IFS= read -r title; do
            run_suite "$suite" "$title" || routes_ok=0
        done <"$WORK/titles"
    fi
done
if [ "$routes_ok" -eq 1 ]; then
    echo "PASS: handoff $FROM -> $TO: routes${PART:+: $PART}"
else
    rc=1
fi
exit "$rc"
