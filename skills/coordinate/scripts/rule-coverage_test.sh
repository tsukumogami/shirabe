#!/usr/bin/env bash
# rule-coverage_test.sh -- every rule of the prose /coordinate skill still has
# a carrier in the koto-based one.
#
# Reads testdata/rule-coverage.tsv: one row per rule of the pre-koto rule
# inventory, naming the file that now carries it, the coordinate.md state it
# sits in (or -), and a short verbatim phrase from it. For each row it checks
# the phrase occurs in that file and, when a state is named, inside that
# `## <state>` section of the template body. It also checks that the rows, the
# `# lost:` line and the `# retired:` lines together name every ID from C1 to
# C197 exactly once, that the decision flow's rules, D1 onward, the milestone
# verdict rules, M1 onward, and the store rules, S1 onward, are each named
# exactly once by a row or a `# retired:` line, that each of the four
# reference files is named in at least one state section of coordinate.md, and
# that SKILL.md's Roles lists hold three, six and seven items and no allowance,
# and that three passages the decision ladder superseded (one entry escalated
# at a time, "in your own words", "the dispatcher's channel only") are gone.
# A carrier is a file a session loads or runs, so skills/coordinate/MAINTAINING.md,
# which none loads, is refused as one.
#
# A retired rule is one whose behaviour was removed on purpose (the GitHub
# coordinator record's, docs/designs/current/DESIGN-coordinator-record-teardown.md):
# it has no carrier and needs none, so it counts toward completeness and never
# fails. A `# retired:` line is `# retired: <ID> [<ID> ...] -- <why>`.
#
# Usage: bash skills/coordinate/scripts/rule-coverage_test.sh
# Exit codes: 0 every check passed; 1 a check failed.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
TSV="$HERE/testdata/rule-coverage.tsv"
TEMPLATE=skills/coordinate/koto-templates/coordinate.md
TOTAL=197
# The decision flow's rules, added after the inventory: D1..D$DTOTAL.
DTOTAL=19
# The milestone verdict rules (docs/designs/DESIGN-milestone-verdicts.md): M1..M$MTOTAL.
MTOTAL=20
# The record's store and its one reader
# (docs/designs/DESIGN-coordinator-session-record.md), and discipline scope on
# the session (docs/designs/current/DESIGN-coordinator-record-teardown.md,
# Decision 3, from S20), and the run's role as the record_open,
# predecessor_carry and reconcile directives state it
# (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1, from S25),
# a role change carried on the rebrief directive (Decision 2, from S34), and
# the record line every report starts with, the reconcile directive closing
# the gaps before the first report and SKILL.md's Reporting (Decision 3, from
# S39), the one gap it leaves for the first report, a carried rotation's
# go-ahead (Decision 6, S44), and the Glossary's roles, SKILL.md's Roles
# lists, the allowance paragraph and the own-reading sentence (Decision 4,
# from S45), and the Glossary's Coordinator entry (S78), and whose decision
# review, merge, close, leave open, order and assignment are (from S79):
# S1..S$STOTAL.
STOTAL=116
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; [ -n "${2-}" ] && printf '     %s\n' "$2"; return 0; }

T=$(mktemp -d "${TMPDIR:-/tmp}/rule-coverage.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'

# The template body: everything after the frontmatter's closing `---`.
awk 'f >= 2 { print; next } /^---$/ { f++ }' "$ROOT/$TEMPLATE" > "$T/body"

# section <state>: the lines of `## <state>` up to the next `## ` heading.
section() {
    awk -v h="## $1" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$T/body"
}

[ -r "$TSV" ] || { echo "FAIL fixture missing: $TSV"; echo "rule-coverage: 0 passed, 1 failed"; exit 1; }

: > "$T/ids"
while IFS=$'\t' read -r id file state phrase note; do
    case "$id" in ''|'#'*) continue ;; esac
    echo "$id" >> "$T/ids"
    label="$id $file${state:+ [$state]}"
    case "$id" in C[0-9]*|D[0-9]*|M[0-9]*|S[0-9]*) ;; *) bad "$label" "malformed ID"; continue ;; esac
    if [ -z "${phrase-}" ]; then bad "$label" "no key phrase"; continue; fi
    len=${#phrase}
    if [ "$len" -lt 8 ] || [ "$len" -gt 60 ]; then
        bad "$label" "key phrase is $len chars; want 8-60"; continue
    fi
    case "${note-}" in ''|'changed: '?*) ;; *) bad "$label" "fifth column must read 'changed: <why>'"; continue ;; esac
    if [ ! -f "$ROOT/$file" ]; then bad "$label" "no such file"; continue; fi
    case "$file" in
        */MAINTAINING.md) bad "$label" "MAINTAINING.md is loaded by no session, so it carries no rule; retire a maintainer-only one with a reason"; continue ;;
    esac
    if [ "$state" = - ]; then
        cp "$ROOT/$file" "$T/hay"
    elif [ "$file" = "$TEMPLATE" ]; then
        section "$state" > "$T/hay"
        if [ ! -s "$T/hay" ]; then bad "$label" "no '## $state' section"; continue; fi
    else
        bad "$label" "a state is named only for $TEMPLATE"; continue
    fi
    if grep -qF -e "$phrase" "$T/hay"; then
        ok "$label"
    else
        bad "$label" "phrase not found: $phrase"
    fi
done < "$TSV"

# The retired rules: every ID on a `# retired:` line, up to its ` -- <why>`.
: > "$T/retired"
while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
        *' -- '?*) ;;
        *) bad "retired line gives its reason" "$line"; continue ;;
    esac
    printf '%s\n' "${line%% -- *}" | tr ' ' '\n' | grep . >> "$T/retired"
done <<EOF
$(sed -n 's/^# retired://p' "$TSV")
EOF
while IFS= read -r id; do
    case "$id" in C[0-9]*|D[0-9]*|M[0-9]*|S[0-9]*) ;; *) bad "retired $id" "malformed ID" ;; esac
done < "$T/retired"
cat "$T/retired" >> "$T/ids"

# Completeness: rows, the retired lines and the lost list name C1..C$TOTAL, each once.
sed -n 's/^# lost://p' "$TSV" | tr ' ' '\n' | grep . > "$T/lost"
LOST=$(wc -l < "$T/lost" | tr -d ' ')
grep -v '^[DMS]' "$T/ids" | cat - "$T/lost" | sort > "$T/named"
i=1
: > "$T/want"
while [ "$i" -le "$TOTAL" ]; do echo "C$i" >> "$T/want"; i=$((i + 1)); done
sort "$T/want" > "$T/want.s"
dups=$(uniq -d "$T/named" | tr '\n' ' ')
[ -z "$dups" ] && ok "no rule named twice" || bad "no rule named twice" "repeated: $dups"
missing=$(grep -vxF -f "$T/named" "$T/want.s" | tr '\n' ' ')
extra=$(grep -vxF -f "$T/want.s" "$T/named" | tr '\n' ' ')
[ -z "$missing" ] && ok "every rule C1..C$TOTAL is named" || bad "every rule C1..C$TOTAL is named" "missing: $missing"
[ -z "$extra" ] && ok "no rule outside C1..C$TOTAL" || bad "no rule outside C1..C$TOTAL" "extra: $extra"

# The decision flow's own rules, D1..D$DTOTAL, each named once by a row or a retired line.
grep '^D' "$T/ids" | sort > "$T/dnamed"
i=1
: > "$T/dwant"
while [ "$i" -le "$DTOTAL" ]; do echo "D$i" >> "$T/dwant"; i=$((i + 1)); done
sort "$T/dwant" > "$T/dwant.s"
[ "$(cat "$T/dnamed")" = "$(cat "$T/dwant.s")" ] && ok "every decision rule D1..D$DTOTAL is named once" \
    || bad "every decision rule D1..D$DTOTAL is named once" "named: $(tr '\n' ' ' < "$T/dnamed")"

# The milestone verdict rules, M1..M$MTOTAL, each named once by a row or a retired line.
grep '^M' "$T/ids" | sort > "$T/mnamed"
i=1
: > "$T/mwant"
while [ "$i" -le "$MTOTAL" ]; do echo "M$i" >> "$T/mwant"; i=$((i + 1)); done
sort "$T/mwant" > "$T/mwant.s"
[ "$(cat "$T/mnamed")" = "$(cat "$T/mwant.s")" ] && ok "every milestone verdict rule M1..M$MTOTAL is named once" \
    || bad "every milestone verdict rule M1..M$MTOTAL is named once" "named: $(tr '\n' ' ' < "$T/mnamed")"

# The store rules, S1..S$STOTAL, each named once by a row or a retired line.
grep '^S' "$T/ids" | sort > "$T/snamed"
i=1
: > "$T/swant"
while [ "$i" -le "$STOTAL" ]; do echo "S$i" >> "$T/swant"; i=$((i + 1)); done
sort "$T/swant" > "$T/swant.s"
[ "$(cat "$T/snamed")" = "$(cat "$T/swant.s")" ] && ok "every store rule S1..S$STOTAL is named once" \
    || bad "every store rule S1..S$STOTAL is named once" "named: $(tr '\n' ' ' < "$T/snamed")"

# Each reference file is named in at least one state section of the template.
awk '/^## / { on = 1 } on' "$T/body" > "$T/sections"
for ref in loop.md brief-template.md verification-checklist.md state-keys.md; do
    if grep -qF -e "references/$ref" "$T/sections"; then
        ok "coordinate.md names references/$ref"
    else
        bad "coordinate.md names references/$ref"
    fi
done

# SKILL.md's `## Roles` section (docs/designs/DESIGN-coordinator-named-roles.md,
# Decision 4): the Both roles, Manager and Director lists hold exactly three,
# six and seven `- ` items, so an added item fails as a dropped one does, and no
# line of the section names an allowance.
awk '$0 == "## Roles" { on = 1; next } /^## / { on = 0 } on' "$ROOT/skills/coordinate/SKILL.md" > "$T/roles"
if [ ! -s "$T/roles" ]; then
    bad "SKILL.md has a ## Roles section"
else
    for want in 'Both roles:3' 'Manager:6' 'Director:7'; do
        list=${want%:*} n=${want##*:}
        got=$(awk -v h="**$list**" '$0 == h { on = 1; next } /^\*\*/ { on = 0 } on && /^- /' "$T/roles" | wc -l | tr -d ' ')
        [ "$got" = "$n" ] && ok "Roles: $list lists $n items" || bad "Roles: $list lists $n items" "found $got"
    done
    hits=$(grep -inE 'grant|merge authority|may merge|settle' "$T/roles" | tr '\n' ' ')
    [ -z "$hits" ] && ok "Roles names no grant, merge authority, may merge or settle" \
        || bad "Roles names no grant, merge authority, may merge or settle" "$hits"
fi

# Passages the decision ladder superseded stay gone: one entry escalated at a
# time, a question re-worded "in your own words", and an escalation carried on
# "the dispatcher's channel only". Each grep must print nothing.
superseded() { # superseded <label> <pattern> <file>...: no file under ROOT holds the pattern
    local label=$1 pat=$2 hits
    shift 2
    hits=$(cd "$ROOT" && grep -n -e "$pat" "$@")
    case $? in
        1) ok "superseded: $label" ;;
        0) bad "superseded: $label" "$(printf '%s' "$hits" | tr '\n' ' ')" ;;
        *) bad "superseded: $label" "grep could not read the files" ;;
    esac
}
superseded "no one-entry-at-a-time escalation" 'one entry at a time\|One entry is escalated at a time' \
    skills/coordinate/SKILL.md skills/coordinate/koto-templates/coordinate.md skills/coordinate/references/state-keys.md
superseded "no question re-worded in your own words" 'in your own words' \
    skills/coordinate/SKILL.md skills/coordinate/koto-templates/coordinate.md
superseded "no escalation on the dispatcher's channel only" "the dispatcher's channel only" skills/coordinate/SKILL.md

# Every rule of the prose skill must be carried; a rule on the lost line fails.
if [ "$LOST" -gt 0 ]; then bad "every rule has a carrier" "no carrier yet: $(tr '\n' ' ' < "$T/lost")"; else ok "every rule has a carrier"; fi
echo; echo "rule-coverage: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ] || exit 1
