#!/usr/bin/env bash
# check-fault-reports_test.sh -- scripts/check-fault-reports.sh: a place that
# reads an issue and isn't listed fails, and so does a row that isn't true.
#
# Each case is a small tree of its own with a list of its own; one case runs
# the check on this repository. No case calls gh.
#
# Cases:
#   this repository's list holds
#   an unlisted place in each form, in a script, a template and a SKILL.md
#   the other ways a read is written: a wrapper, a Python list, a continued line
#   what isn't a place: a comment, a message, a write, a test, an eval,
#     coordinate's own files
#   a listed place that doesn't mark, and one that does
#   a row that says no text is read, for a script that asks for some
#   a shared script: an unnamed caller, one that doesn't mark, one that is
#     named and doesn't call it, a script nobody shares
#   a place that starts work and doesn't refuse, a caller of a shared script
#     that doesn't, and a read for work without --for-work
#   rows that no longer fit, and a list that can't be read
#
# Usage: bash scripts/check-fault-reports_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs python3.
#
# bash 3.2 floor.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd -P)
CHECK="$HERE/check-fault-reports.sh"
PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
finish() {
    printf '\ncheck-fault-reports_test.sh: %s passed, %s failed\n' "$PASS" "$FAIL"
    [ "$FAIL" -eq 0 ]
    exit $?
}

command -v python3 >/dev/null || { bad "python3 is missing"; finish; }
T=$(mktemp -d "${TMPDIR:-/tmp}/check-fault-reports-test.XXXXXX") || { bad "mktemp failed"; finish; }
ktg_on_exit 'rm -rf "$T"'

# tree: a new, empty tree in $R, with a list that has no row.
N=0
tree() {
    N=$((N + 1))
    R="$T/$N"
    mkdir -p "$R/scripts/fault-report" "$R/scripts/lib" "$R/skills/a/scripts" \
        "$R/skills/coordinate/scripts" "$R/koto-templates"
    printf 'path\tform\tcount\thandling\tcallers\twork\ttext\n' >"$R/scripts/fault-report/issue-readers.tsv"
}
# put <path>: a file of the tree, from standard input.
put() {
    mkdir -p "$(dirname "$R/$1")"
    cat >"$R/$1"
}
# row <path> <form> <count> <handling> <callers> <text> [<work>]: without
# <work> a place that marks only reads, and any other starts nothing.
row() {
    local work=${7:--}
    [ $# -ge 7 ] || [ "$4" != marks ] || work=reads
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$work" "$6" \
        >>"$R/scripts/fault-report/issue-readers.tsv"
}
run() { OUT=$("$CHECK" --root "$R" 2>&1); RC=$?; }
holds() {
    run
    if [ "$RC" -eq 0 ]; then ok "$1"; else bad "$1" "status $RC: $OUT"; fi
}
# fails <what> <text the finding holds>...
fails() {
    local what=$1 want
    shift
    run
    [ "$RC" -eq 1 ] || { bad "$what" "status $RC: $OUT"; return; }
    for want in "$@"; do
        case "$OUT" in
            *"$want"*) ;;
            *) bad "$what" "no \"$want\" in: $OUT"; return ;;
        esac
    done
    ok "$what"
}
# refuses <what>: a list that can't be read is no pass and no finding.
refuses() {
    run
    if [ "$RC" -eq 2 ]; then ok "$1"; else bad "$1" "status $RC: $OUT"; fi
}

OUT=$("$CHECK" 2>&1)
RC=$?
if [ "$RC" -eq 0 ]; then ok "this repository's list holds"; else bad "this repository's list holds" "$OUT"; fi

# ---- an unlisted place, in each form and each kind of file ------------------

while IFS='|' read -r form cmd; do
    tree
    printf '#!/usr/bin/env bash\nx=$(%s)\necho "$x"\n' "$cmd" | put skills/a/scripts/read.sh
    printf -- '---\nname: a\n---\n\n## one\n\nRun `%s` and read it.\n' "$cmd" | put koto-templates/a.md
    printf '# A\n\n```bash\n%s\n```\n' "$cmd" | put skills/a/SKILL.md
    fails "unlisted: $cmd" "skills/a/scripts/read.sh: reads an issue or a comment ($form," \
        "koto-templates/a.md: reads an issue or a comment ($form," \
        "skills/a/SKILL.md: reads an issue or a comment ($form,"
    # Where a template has koto run it: a gate's command and an entry action.
    tree
    printf -- '---\nname: a\nstates:\n  one:\n    gates:\n      g:\n        type: command\n        command: "%s"\n---\n\n## one\n' "$cmd" \
        | put koto-templates/a.md
    printf -- '---\nname: b\nstates:\n  one:\n    default_action:\n      command: "%s"\n---\n\n## one\n' "$cmd" \
        | put koto-templates/b.md
    fails "unlisted, run by koto: $cmd" "koto-templates/a.md: reads an issue or a comment ($form," \
        "koto-templates/b.md: reads an issue or a comment ($form,"
done <<'EOF'
issue-view|gh issue view 7
issue-view|gh issue view 7 --json title --jq .title
issue-view|gh -R o/r issue view 7
issue-view|gh --repo o/r issue view 7
issue-view|gh --repo=o/r issue -R o/r view 7
issue-view|/usr/bin/gh issue view 7
issue-view|"gh" issue view 7
issue-list|gh issue ls --json body
issue-list|gh -R o/r issue list --json body
issue-list|gh issue list --state open --json number,title,body
search-issues|gh search issues "is:open" --json title,body
search-issues|gh api "search/issues?q=is:open"
search-issues|gh search prs "is:open" --json body
pr-comments|gh pr view 7 --comments
pr-comments|gh -R o/r pr view 7 --comments
pr-comments|gh pr list --json comments
pr-comments|gh pr view 7 --json title,comments
pr-comments|gh api repos/o/r/pulls/7/comments
api-issues|gh api repos/o/r/issues/7
api-issues|gh api "repos/$REPO/issues"
api-issues|gh api repositories/99/issues/7
api-comments|gh api repos/o/r/issues/7/comments
api-comments|gh api repos/o/r/issues/comments/99
graphql|gh api graphql -f query="query { repository { issue { body } } }"
graphql|gh api -X POST graphql -f query="query { repository { issue { body } } }"
graphql|gh api -H "A: b" graphql -f query="query { repository { issue { body } } }"
verb|"$P/scripts/fault-report.sh" issue 7
verb-work|"$P/scripts/fault-report.sh" issue 7 --for-work
EOF

tree
put scripts/wrapped.sh <<'EOF'
gh_read "$T/issue" issue view 7 --json body
EOF
put scripts/list.py <<'EOF'
out = run(["gh", "issue", "view", str(n), "--json", "body"])
EOF
put scripts/continued.sh <<'EOF'
gh \
    issue view 7
EOF
put scripts/own.sh <<'EOF'
fetch "repos/$repo/issues/$n/comments" "$T/out"
EOF
fails "a wrapper, a Python list, a continued line and a helper of the script's own" \
    "scripts/wrapped.sh: reads" "scripts/list.py: reads" "scripts/continued.sh: reads" "scripts/own.sh: reads"

# ---- what isn't a place -----------------------------------------------------

tree
put scripts/quiet.sh <<'EOF'
# gh issue view 7 would show it
echo "gh issue view failed"
gh api -X POST "repos/$R/issues/$n/comments" -F body=@body
gh issue comment 7 --body-file body
gh pr view 7 --json state
EOF
put scripts/quiet_test.sh <<'EOF'
gh issue view 7
EOF
put skills/a/evals/evals.md <<'EOF'
gh issue view 7
EOF
put skills/coordinate/SKILL.md <<'EOF'
gh issue view 7
EOF
put .claude/shirabe-extensions/a.local.md <<'EOF'
gh issue view 7
EOF
holds "a comment, a message, a write, a test, an eval, a local file and coordinate's files need no row"

# A crafted line may not stall the check, which reads whatever a change adds.
for flag in '--ab ' '-f "v" ' '", "-f", "v' '", "-f=v'; do
    tree
    awk -v flag="$flag" 'BEGIN { printf "gh "; for (i = 0; i < 400; i++) printf "%s", flag; print "x" }' | put scripts/flags.sh
    "$CHECK" --root "$R" >/dev/null 2>&1 &
    pid=$!
    i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
    if kill "$pid" 2>/dev/null; then bad "a line of many flags is read at once: $flag" "still running after ten seconds"
    else ok "a line of many flags is read at once: $flag"; fi
    wait "$pid" 2>/dev/null
done

# ---- marking ----------------------------------------------------------------

tree
put scripts/says.sh <<'EOF'
gh issue view 7 --json body --jq .body
echo "read the rest with \"$P/fault-report.sh\" or 'fault-report.sh' issue 7"
EOF
row scripts/says.sh issue-view 1 marks - "the body"
row scripts/says.sh verb 1 marks - "a line that names the verb"
fails "a script that reads by itself and only names the verb" "scripts/says.sh is listed as marking and doesn't"

tree
put scripts/bare.sh <<'EOF'
gh issue view 7 --json body --jq .body
EOF
row scripts/bare.sh issue-view 1 marks - "the body"
fails "a listed script that doesn't mark" "scripts/bare.sh is listed as marking and doesn't"

tree
put scripts/loads.sh <<'EOF'
. "$HERE/lib/fault-marking.sh"
gh issue view 7 --json body --jq .body
EOF
row scripts/loads.sh issue-view 1 marks - "the body"
fails "a listed script that loads the marking and doesn't use it" "scripts/loads.sh is listed as marking and doesn't"

tree
put scripts/asks.sh <<'EOF'
. "$HERE/lib/fault-marking.sh"
gh issue view 7 --json body --jq .body >body
fault_is_report body && echo "a report"
cat body
EOF
row scripts/asks.sh issue-view 1 marks - "the body"
fails "a listed script that only asks whether it is a report" "scripts/asks.sh is listed as marking and doesn't"

tree
put scripts/field.sh <<'EOF'
. "$HERE/lib/fault-marking.sh"
gh issue view 7 --json title --jq .title >title
fault_is_report title && jq -n --arg marking "$FAULT_MARKING" '{fault_report: $marking}'
EOF
row scripts/field.sh issue-view 1 marks - "the title"
holds "a script that prints the marking in a field"

tree
put scripts/marks.sh <<'EOF'
. "$HERE/lib/fault-marking.sh"
gh issue view 7 --json body --jq .body >body
fault_show body
EOF
put skills/a/SKILL.md <<'EOF'
Read it with `"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh" issue 7`.
EOF
row scripts/marks.sh issue-view 1 marks - "the body"
row skills/a/SKILL.md verb 1 marks - "what the verb prints"
holds "a script that marks and a skill that names the verb"

tree
put skills/a/SKILL.md <<'EOF'
Read it with `gh issue view 7`, or with `scripts/fault-report.sh issue 7`.
EOF
row skills/a/SKILL.md issue-view 1 marks - "the body"
row skills/a/SKILL.md verb 1 marks - "what the verb prints"
fails "a skill that names the verb beside a bare read" "marks nothing: name \`fault-report.sh issue\` instead"

# ---- a row that isn't true --------------------------------------------------

for field in body title comments; do
    tree
    printf 'gh issue view 7 --json state,%s\n' "$field" | put scripts/asks.sh
    row scripts/asks.sh issue-view 1 none - -
    fails "a row that says no text is read, for a script that asks for $field" \
        "scripts/asks.sh asks for a title, a body or comments"
done

tree
put scripts/state.sh <<'EOF'
gh issue view 7 --json state,labels --jq .state
EOF
row scripts/state.sh issue-view 1 none - -
holds "the same row for a script that asks for the state"

tree
put scripts/query.sh <<'EOF'
Q='query($n: Int!) { repository { issue(number: $n) { state bodyText } } }'
gh api graphql -f query="$Q"
EOF
row scripts/query.sh graphql 1 none - -
fails "a GraphQL query that asks for the text" "scripts/query.sh asks for a title, a body or comments"

tree
put skills/a/SKILL.md <<'EOF'
Run `gh issue list --json number,title,body`.
EOF
row skills/a/SKILL.md issue-list 1 titles - "the open ones"
fails "a list of titles that has the bodies too" "shows more than titles"

# ---- a script that coordinate shares ----------------------------------------

# shared <callers> [<handling> [<work>]]: one shared script, one caller that hands on
# what it prints, one that only names it.
shared() {
    tree
    put scripts/shared.sh <<'EOF'
gh issue view 7 --json title --jq .title
EOF
    put skills/coordinate/scripts/run.sh <<'EOF'
bash "$HERE/../../../scripts/shared.sh"
EOF
    put skills/a/SKILL.md <<'EOF'
Run `${CLAUDE_PLUGIN_ROOT}/scripts/shared.sh` and show what it prints.
EOF
    put skills/a/scripts/marks.sh <<'EOF'
. "$ROOT/scripts/lib/fault-marking.sh"
fault_mark_text "$(bash "$ROOT/scripts/shared.sh")"
EOF
    row scripts/shared.sh issue-view 1 "${2:-shared}" "$1" "it prints the title" \
        "${3:-starts:skills/a/scripts/marks.sh=reads}"
}
shared skills/a/SKILL.md=mentions,skills/a/scripts/marks.sh=marks
holds "a shared script whose callers are all named and mark"
shared skills/a/scripts/marks.sh=marks
fails "a shared row that leaves out a caller" "skills/a/SKILL.md names scripts/shared.sh and isn't among the row's callers"
shared skills/a/SKILL.md=marks,skills/a/scripts/marks.sh=marks
fails "a caller that doesn't mark" "caller skills/a/SKILL.md hands on what scripts/shared.sh prints and doesn't mark it"
shared skills/a/SKILL.md,skills/a/scripts/marks.sh=marks
fails "a caller with nothing said about it" "caller skills/a/SKILL.md: a caller of a shared script is written"
shared skills/a/SKILL.md=mentions,skills/a/scripts/marks.sh=marks,scripts/gone.sh=marks
fails "a caller that doesn't name the script" "caller scripts/gone.sh doesn't name scripts/shared.sh"
shared skills/a/SKILL.md shared-none
fails "a script that hands no text on, with a caller left out" "skills/a/scripts/marks.sh names scripts/shared.sh"
shared skills/a/SKILL.md,skills/a/scripts/marks.sh shared-none
holds "a script that hands no text on, with its callers named"
shared skills/a/SKILL.md=mentions,skills/a/scripts/marks.sh=marks
rm "$R/skills/coordinate/scripts/run.sh"
fails "a shared row for a script that no coordinate file runs" "so it isn't shared"
printf '# bash "$HERE/../../../scripts/shared.sh"\n' >"$R/skills/coordinate/scripts/run.sh"
fails "a shared row for a script that coordinate names in a comment only" "so it isn't shared"

# ---- a place that starts work -----------------------------------------------

# opener <line>...: a script that asks for the state and starts work.
opener() {
    tree
    { printf '. "$ROOT/scripts/lib/fault-marking.sh"\n'; printf '%s\n' "$@"; } | put skills/a/scripts/open.sh
}
ASK='fault_may_start "$ref" || { fault_refusal $? "$ref"; exit 2; }'
opener "$ASK"
row skills/a/scripts/open.sh may-start 1 none - "no session is opened" starts
holds "a script that starts work and refuses"
opener "$ASK"
fails "a refusal with no row" "skills/a/scripts/open.sh: reads an issue or a comment (may-start,"
opener "$ASK"
row skills/a/scripts/open.sh may-start 1 none - "no session is opened"
fails "a refusal whose row doesn't say that work starts" "so its row says starts"
opener "# $ASK"
row skills/a/scripts/open.sh may-start 1 none - "no session is opened" starts
fails "a refusal that was taken out" "skills/a/scripts/open.sh starts work from an issue and doesn't refuse"
opener 'fault_may_start "$ref" || exit 2'
row skills/a/scripts/open.sh may-start 1 none - "no session is opened" starts
fails "a script that stops and doesn't say who to pass the report to" "doesn't refuse a report nobody accepted"
opener 'gh issue view 7 --json state'
row skills/a/scripts/open.sh issue-view 1 none - - starts
fails "a reading place that starts work and doesn't refuse" "skills/a/scripts/open.sh starts work from an issue and doesn't refuse"
opener 'gh issue view 7 --json state'
row skills/a/scripts/open.sh issue-view 1 none - - reads
fails "a row that marks nothing and says that it only reads" "a row that marks nothing says starts or -"

CALLERS=skills/a/SKILL.md=mentions,skills/a/scripts/marks.sh=marks
shared "$CALLERS" shared starts:skills/a/scripts/marks.sh
fails "a shared script's caller that starts work and doesn't refuse" \
    "caller skills/a/scripts/marks.sh starts work from an issue and doesn't refuse"
printf '%s\n' "$ASK" >>"$R/skills/a/scripts/marks.sh"
row skills/a/scripts/marks.sh may-start 1 none - "nothing starts" starts
holds "the same caller once it refuses"
shared "$CALLERS" shared -
fails "a shared script whose row leaves out whether a caller starts work" \
    "doesn't say whether caller skills/a/scripts/marks.sh starts work"
shared "$CALLERS" shared starts
fails "a shared script that is to refuse itself" "scripts/shared.sh starts work from an issue and doesn't refuse"
shared "$CALLERS" shared starts:skills/a/scripts/marks.sh=reads,scripts/gone.sh
fails "a work column that names no caller" "the work column names scripts/gone.sh"

tree
put skills/a/SKILL.md <<'EOF'
Read it with `"$P/scripts/fault-report.sh" issue 7 --for-work`, others with `fault-report.sh issue 8`.
EOF
row skills/a/SKILL.md verb 1 marks - "another issue"
row skills/a/SKILL.md verb-work 1 marks - "the issue" for-work
holds "a skill that reads one issue for work and one beside it"
put skills/a/SKILL.md <<'EOF'
Read it with `"$P/scripts/fault-report.sh" issue 7`, others with `fault-report.sh issue 8`.
EOF
fails "the same skill without the flag" "has verb 2 times and the row says 1" "has no verb-work now"
tree
put skills/a/SKILL.md <<'EOF'
Read it with `fault-report.sh issue 7`.
EOF
row skills/a/SKILL.md verb 1 marks - "the issue" for-work
fails "a row that says for work, without the flag" "is for work with --for-work and only then"

for use in 'fault_for_work "$ref" body' 'fault_comment_for_work "$url" comment'; do
    tree
    { printf '. "$HERE/lib/fault-marking.sh"\ngh issue view 7 --json body --jq .body >body\nfault_show body\n'
      printf '%s\n' "$use"; } | put scripts/work.sh
    row scripts/work.sh issue-view 1 marks - "the body" for-work
    holds "a script that hands a report to work through ${use%% *}"
done
tree
put scripts/work.sh <<'EOF'
. "$HERE/lib/fault-marking.sh"
gh issue view 7 --json body --jq .body >body
fault_show body
EOF
row scripts/work.sh issue-view 1 marks - "the body" for-work
fails "a script listed for work that only marks" "handing a report to work only once it is accepted and doesn't"

# ---- rows that no longer fit, and a list that can't be read -----------------

tree
put scripts/two.sh <<'EOF'
gh issue view 7 --json state
gh issue view 8 --json state
EOF
row scripts/two.sh issue-view 1 none - -
row scripts/gone.sh issue-view 1 none - -
fails "one more read in a listed file, and a row for a read that is gone" \
    "scripts/two.sh has issue-view 2 times and the row says 1" "scripts/gone.sh has no issue-view now"

tree
put scripts/one.sh <<'EOF'
gh issue view 7 --json state
EOF
row scripts/one.sh issue-view 1 none - -
row scripts/one.sh issue-view 1 none - -
fails "two rows for one place" "has two rows"

tree
put skills/a/SKILL.md <<'EOF'
Read it with `scripts/fault-report.sh issue 7`.
EOF
row skills/a/SKILL.md verb 1 none - "nobody reads it"
fails "a verb row that says it doesn't mark" "so its row says marks"

tree
row scripts/one.sh issue-view 1 ignored - -
refuses "a handling that doesn't exist"
tree
printf 'scripts/one.sh\tissue-view\t1\tnone\t-\t-\n' >>"$R/scripts/fault-report/issue-readers.tsv"
refuses "a row with a column missing"
tree
rm "$R/scripts/fault-report/issue-readers.tsv"
refuses "no list"

"$CHECK" --root "$T/nowhere" >/dev/null 2>&1
[ $? -eq 2 ] && ok "a folder that isn't there is usage" || bad "a folder that isn't there is usage"

finish
