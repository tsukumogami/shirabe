#!/usr/bin/env bash
# check-template-waits_test.sh -- scripts/check-template-waits.sh on the real
# tree and on mutated copies of it.
#
# Cases:
#   the real tree agrees: exit 0, nothing on stderr
#   each mutation fails with exactly one finding line (the controls, so a
#     green real tree is not a check that finds nothing):
#       /deliver's scope_run marker removed           marker-mismatch
#       /work-on's ci_monitor marker removed          marker-mismatch
#       agent option 3 on /work-on's                  next-instruction
#         verification_ready, whose list is a lone
#         next-instruction item
#       an event item with no signal on /work-on's    unsignalled-event
#         verification_ready, template and row both
#         edited
#       a marker added to a not-waiting state         unexpected-marker
#       a state renamed in a template                 renamed
#       a TSV row deleted                             unclassified
#       a template with no rows (a .mermaid.md       no-rows
#         diagram beside it isn't one)
#       a next-instruction item added beside others   next-instruction
#       a signal other than /coordinate's wait-watch  signal
#       wait-watch dropped from /coordinate's         missing-signal
#         wait_leg, template and row both edited
#       the terminal comment dropped from /deliver's  missing-comment
#         done
#       an agent option other than 3 or 4             bad-option
#       agent option 3 on a row with no event item    option-mismatch
#       agent option 4 on a marked row                option-mismatch
#       a listed row's reason other than terminal     bad-reason
#         or never-ticked
#       a listed row dropped from the document's     undocumented
#         table
#       a table row for a state that isn't listed     not-listed
#       a table row's reason changed                  reason-mismatch
#   agent option 4 on a listed row, and reason never-ticked, each accepted:
#     exit 0 (the real tree carries option 3 on event rows)
#   the check can't decide (exit 2): no koto on PATH, a template that doesn't
#     compile, a TSV that is missing or has the wrong header, a document
#     whose table header is gone
#
# Each copy holds only what the check reads: the TSV, the document and the
# templates the TSV names, at their paths under a scratch root passed as
# --root.
#
# Needs koto at shirabe's floor (it compiles the templates) and jq; without
# koto the suite skips itself (exit 87).
#
# Usage: bash scripts/check-template-waits_test.sh
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/.." && pwd)
CHECK="$SCRIPT_DIR/check-template-waits.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH -- the check needs it, no case ran"
command -v koto >/dev/null 2>&1 || suite_skip "koto not on PATH -- the check compiles the templates with it, no case ran"

T=$(mktemp -d "${TMPDIR:-/tmp}/check-template-waits-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

TSV_REL=references/template-waits.tsv
DOC_REL=references/template-waits.md
DELIVER=skills/deliver/koto-templates/deliver.md
WORKON=skills/work-on/koto-templates/work-on.md

# run_check <root> [env...]: runs the check on <root>; sets RC, OUT and ERR.
run_check() {
    local root=$1
    shift
    OUT=$(env "$@" "$BASH_BIN" "$CHECK" --root "$root" 2>"$T/err")
    RC=$?
    ERR=$(cat "$T/err")
}

# mkcopy <name>: a scratch root holding the TSV and every template it names.
mkcopy() {
    local root="$T/$1" tpl
    rm -rf "$root"
    mkdir -p "$root/references"
    cp "$REPO/$TSV_REL" "$root/$TSV_REL"
    cp "$REPO/$DOC_REL" "$root/$DOC_REL"
    for tpl in $(tail -n +2 "$REPO/$TSV_REL" | cut -f1 | sort -u); do
        mkdir -p "$root/$(dirname "$tpl")"
        cp "$REPO/$tpl" "$root/$tpl"
    done
    printf '%s' "$root"
}

# edit <file> <command...>: rewrites <file> through a filter command.
edit() {
    local f=$1
    shift
    "$@" <"$f" >"$f.new" && mv "$f.new" "$f"
}

# expect_one <label> <rule> <template> <state>: the last run exited 1 with
# exactly the one finding line named.
expect_one() {
    local want="check-template-waits: $2: $3 $4"
    if [ "$RC" -eq 1 ] && [ "$ERR" = "$want" ]; then
        pass "$1: exit 1 with exactly [$want]"
    else
        fail "$1: want exit 1 with exactly [$want], got exit $RC and stderr [$ERR]"
    fi
}

# --- the real tree --------------------------------------------------------------

run_check "$REPO"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then
    pass "the real tree agrees with $TSV_REL: exit 0, nothing on stderr"
else
    fail "the real tree: want exit 0 and no stderr, got exit $RC and [$ERR]"
fi

# --- the mutations --------------------------------------------------------------

# /deliver's scope_run marker removed: the three lines of its wait list.
R=$(mkcopy no-marker)
edit "$R/$DELIVER" awk '
    { line[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            if (line[i] == "    wait:" && line[i + 2] ~ /scope-\{\{TOPIC\}\}/) { i += 2; continue }
            print line[i]
        }
    }'
run_check "$R"
expect_one "scope_run's marker removed" marker-mismatch "$DELIVER" scope_run

# A marker added to mode_route, a not-waiting state.
R=$(mkcopy added-marker)
edit "$R/$DELIVER" awk '
    { print }
    $0 == "  mode_route:" {
        print "    wait:"
        print "      - kind: event"
        print "        event: \"a planted wait\""
    }'
run_check "$R"
expect_one "a marker added to a not-waiting state" unexpected-marker "$DELIVER" mode_route

# A state renamed everywhere in its template, the TSV left alone.
R=$(mkcopy renamed)
edit "$R/$DELIVER" sed 's/mode_route/mode_routing/g'
run_check "$R"
expect_one "a state renamed in a template" renamed "$DELIVER" mode_routing

# A TSV row deleted.
R=$(mkcopy deleted-row)
edit "$R/$TSV_REL" grep -v "^$DELIVER	isolation_check	"
run_check "$R"
expect_one "a TSV row deleted" unclassified "$DELIVER" isolation_check

# A next-instruction item added to a row that isn't a person's reply.
R=$(mkcopy next-instruction)
edit "$R/$TSV_REL" sed 's/"scope-{{TOPIC}}"\]}\]/"scope-{{TOPIC}}"]},{"kind":"next-instruction"}]/'
run_check "$R"
expect_one "a next-instruction item beside a session item" next-instruction "$DELIVER" scope_run

# A signal on a state other than /coordinate's wait and wait_leg.
R=$(mkcopy signal)
edit "$R/$TSV_REL" sed 's/"scope-{{TOPIC}}"\]}\]/"scope-{{TOPIC}}"],"signal":{"kind":"watcher","name":"wait-watch"}}]/'
run_check "$R"
expect_one "a wait-watch signal outside /coordinate" signal "$DELIVER" scope_run

# /work-on's ci_monitor marker removed: the four lines of its checks item.
R=$(mkcopy no-ci-marker)
edit "$R/$WORKON" awk '
    { line[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            if (line[i] == "    wait:" && line[i + 2] ~ /context:pr_url/ && !dropped) { dropped = 1; i += 3; continue }
            print line[i]
        }
    }'
run_check "$R"
expect_one "ci_monitor's marker removed" marker-mismatch "$WORKON" ci_monitor

# verification_ready's lone next-instruction item given agent option 3 in its
# row. The list is well formed and agrees with the template, so the one rule it
# breaks is that a target only the agent knows is never a person's reply.
R=$(mkcopy verification-ready-option)
edit "$R/$TSV_REL" sed "s|^\($WORKON	verification_ready	marked	.*\)	\$|\1	3|"
run_check "$R"
expect_one "a lone next-instruction item with agent option 3" next-instruction "$WORKON" verification_ready

# verification_ready's next-instruction item replaced by an event item with no
# signal, in the template and the row alike, with agent option 3: the marker
# the state carried before, which koto refuses once it checks for a signal.
R=$(mkcopy unsignalled-event)
edit "$R/$WORKON" awk '
    $0 == "  verification_ready:" { inside = 1 }
    inside && $0 == "      - kind: next-instruction" {
        print "      - kind: event"
        print "        event: \"this host'"'"'s turn to run the local verification suite\""
        inside = 0
        next
    }
    { print }'
edit "$R/$TSV_REL" sed "s|^\($WORKON	verification_ready	marked	\)[^	]*		\$|\1[{\"kind\":\"event\",\"event\":\"this host's turn to run the local verification suite\"}]		3|"
run_check "$R"
expect_one "an event item with no signal" unsignalled-event "$WORKON" verification_ready

# A template with no rows: a copy of /deliver's under another directory, with
# a .mermaid.md diagram beside it that the check must not count as a template.
R=$(mkcopy no-rows)
mkdir -p "$R/koto-templates/extra"
cp "$REPO/$DELIVER" "$R/koto-templates/extra/extra.md"
cp "$REPO/$DELIVER" "$R/koto-templates/extra/extra.mermaid.md"
run_check "$R"
expect_one "a template with no rows" no-rows koto-templates/extra/extra.md -

# wait-watch dropped from /coordinate's wait_leg, in the template and the row
# alike: the marker agrees, and the state still has to keep its signal.
COORDINATE=skills/coordinate/koto-templates/coordinate.md
R=$(mkcopy no-signal)
edit "$R/$COORDINATE" awk '
    $0 == "        signal: {kind: watcher, name: wait-watch}" && ++n == 2 { next }
    { print }'
edit "$R/$TSV_REL" sed "s|^\($COORDINATE	wait_leg	.*\),\"signal\":{\"kind\":\"watcher\",\"name\":\"wait-watch\"}|\1|"
run_check "$R"
expect_one "wait-watch dropped from wait_leg" missing-signal "$COORDINATE" wait_leg

# The terminal comment dropped from /deliver's done, its first listed terminal
# state.
R=$(mkcopy no-comment)
edit "$R/$DELIVER" awk '
    $0 ~ /^[ \t]+# no wait: terminal / && ++n == 1 { next }
    { print }'
run_check "$R"
expect_one "the terminal comment dropped from done" missing-comment "$DELIVER" done

# The agent_option and reason columns: an option other than 3 or 4, 3 on a row
# with no event item, 4 on a row that isn't listed, and a listed row's reason
# other than terminal or never-ticked are each refused; 4 on a listed row and
# never-ticked are each accepted.
R=$(mkcopy bad-option)
edit "$R/$TSV_REL" sed "s|^\($DELIVER	confirm	.*\)	\$|\1	5|"
run_check "$R"
expect_one "an agent option other than 3 or 4" bad-option "$DELIVER" confirm

R=$(mkcopy option-3-no-event)
edit "$R/$TSV_REL" sed "s|^\($DELIVER	scope_run	.*\)	\$|\1	3|"
run_check "$R"
expect_one "agent option 3 on a row with a session item only" option-mismatch "$DELIVER" scope_run

R=$(mkcopy option-4-marked)
edit "$R/$TSV_REL" sed "s|^\($COORDINATE	wait_leg	.*\)	3\$|\1	4|"
run_check "$R"
expect_one "agent option 4 on a marked row" option-mismatch "$COORDINATE" wait_leg

R=$(mkcopy good-option)
edit "$R/$TSV_REL" sed "s|^\($DELIVER	done	listed	.*\)	\$|\1	4|"
run_check "$R"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then
    pass "agent option 4 on a listed row: exit 0, nothing on stderr"
else
    fail "agent option 4 on a listed row: want exit 0 and no stderr, got exit $RC and [$ERR]"
fi

R=$(mkcopy bad-reason)
edit "$R/$TSV_REL" sed "s|^\($DELIVER	done	listed	\)	terminal	|\1	later	|"
edit "$R/$DOC_REL" sed "s#^\(| $DELIVER | \`done\` | .* | \)terminal |\$#\1later |#"
run_check "$R"
expect_one "a listed row's reason other than terminal or never-ticked" bad-reason "$DELIVER" done

R=$(mkcopy never-ticked)
edit "$R/$TSV_REL" sed "s|^\($DELIVER	done	listed	\)	terminal	|\1	never-ticked	|"
edit "$R/$DOC_REL" sed "s#^\(| $DELIVER | \`done\` | .* | \)terminal |\$#\1never-ticked |#"
run_check "$R"
if [ "$RC" -eq 0 ] && [ -z "$ERR" ]; then
    pass "a listed row with reason never-ticked: exit 0, nothing on stderr"
else
    fail "a listed row with reason never-ticked: want exit 0 and no stderr, got exit $RC and [$ERR]"
fi

# The document's table of listed states: skill-session's open dropped from it,
# a row added for /deliver's confirm (a marked state), and the reason on
# /execute's paused_for_review changed.
SESSION=koto-templates/skill-session.md
EXECUTE=skills/execute/koto-templates/execute.md
R=$(mkcopy doc-dropped)
edit "$R/$DOC_REL" grep -v "^| $SESSION | \`open\` |"
run_check "$R"
expect_one "a listed row dropped from the document's table" undocumented "$SESSION" open

R=$(mkcopy doc-added)
edit "$R/$DOC_REL" awk -v row="| $DELIVER | \`confirm\` | the author's proceed or stop | terminal |" '
    { print }
    $0 ~ /^\| --- \|/ { print row }'
run_check "$R"
expect_one "a table row for a state that isn't listed" not-listed "$DELIVER" confirm

R=$(mkcopy doc-reason)
edit "$R/$DOC_REL" sed "s#^\(| $EXECUTE | \`paused_for_review\` | .* | \)terminal |\$#\1never-ticked |#"
run_check "$R"
expect_one "a table row's reason changed" reason-mismatch "$EXECUTE" paused_for_review

# --- can't decide ---------------------------------------------------------------

# No koto on PATH: a directory holding only the tools the check runs before it
# looks for koto, and jq.
NOKOTO="$T/no-koto-bin"
mkdir -p "$NOKOTO"
for tool in dirname mktemp head tail rm cat cut sort jq env; do
    p=$(command -v "$tool") && ln -s "$p" "$NOKOTO/$tool"
done
run_check "$REPO" PATH="$NOKOTO"
if [ "$RC" -eq 2 ] && case "$ERR" in *"koto is not on PATH"*) true ;; *) false ;; esac; then
    pass "no koto on PATH: exit 2"
else
    fail "no koto on PATH: want exit 2, got $RC and [$ERR]"
fi

# A template that doesn't compile: a transition to a state that doesn't exist.
R=$(mkcopy no-compile)
edit "$R/$DELIVER" sed 's/^      - target: scope_run$/      - target: no_such_state/'
run_check "$R"
if [ "$RC" -eq 2 ] && case "$ERR" in *"does not compile"*) true ;; *) false ;; esac; then
    pass "a template that doesn't compile: exit 2"
else
    fail "a template that doesn't compile: want exit 2, got $RC and [$ERR]"
fi

# The TSV missing, and the TSV with another header.
R=$(mkcopy no-tsv)
rm -f "$R/$TSV_REL"
run_check "$R"
if [ "$RC" -eq 2 ] && case "$ERR" in *"cannot read"*) true ;; *) false ;; esac; then
    pass "a missing TSV: exit 2"
else
    fail "a missing TSV: want exit 2, got $RC and [$ERR]"
fi
R=$(mkcopy bad-header)
edit "$R/$TSV_REL" sed '1s/^template/tpl/'
run_check "$R"
if [ "$RC" -eq 2 ] && case "$ERR" in *"header"*) true ;; *) false ;; esac; then
    pass "a TSV with the wrong header: exit 2"
else
    fail "a TSV with the wrong header: want exit 2, got $RC and [$ERR]"
fi

R=$(mkcopy doc-no-header)
edit "$R/$DOC_REL" grep -vxF '| Template | State | Waits on | Reason |'
run_check "$R"
if [ "$RC" -eq 2 ] && case "$ERR" in *"no table under the header"*) true ;; *) false ;; esac; then
    pass "a document without the table header: exit 2"
else
    fail "a document without the table header: want exit 2, got $RC and [$ERR]"
fi

echo
echo "check-template-waits_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
