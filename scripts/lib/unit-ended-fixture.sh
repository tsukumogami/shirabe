#!/usr/bin/env bash
# unit-ended-fixture.sh -- the two declarations a fixture needs once it holds
# states cut out of a worker template.
#
# Sourced, never run. Test suites only.
#
# Some suites cut a few states out of a shipped template, write a small
# template around them and run koto on that. Every non-terminal state of the
# five worker templates has an edge to `unit_ended` that reads the variable
# UNIT_ENDED (scripts/add-unit-ended-edges.py), so koto refuses the small
# template until it declares both. This adds them, copied from the shipped
# template as it is now, and nothing else: the cut-out states stay as shipped,
# and a fixture that lacks anything else is still refused by koto.
#
# scripts/lib/unit-ended-fixture_test.sh is its suite.

# unit_ended_fixture <shipped template> <fixture>
#
# Rewrites the fixture in place with the shipped UNIT_ENDED variable, the
# shipped `unit_ended` state and its directive section. Exit 0 when it did.
# Exit 1, naming what is wrong on stderr and leaving the fixture alone, when
# the shipped template lacks one of the three, when the fixture already
# declares one, or when either file can't be read.
unit_ended_fixture() {
    local shipped="$1" fixture="$2" part
    [ -f "$shipped" ] && [ -r "$shipped" ] || { echo "unit_ended_fixture: can't read the shipped template $shipped" >&2; return 1; }
    [ -f "$fixture" ] && [ -r "$fixture" ] || { echo "unit_ended_fixture: can't read the fixture $fixture" >&2; return 1; }
    for part in variable state section; do
        [ -n "$(_unit_ended_part "$part" "$shipped")" ] \
            || { echo "unit_ended_fixture: $shipped has no unit_ended $part" >&2; return 1; }
        [ -z "$(_unit_ended_part "$part" "$fixture")" ] \
            || { echo "unit_ended_fixture: $fixture already has a unit_ended $part" >&2; return 1; }
    done
    _unit_ended_part variable "$shipped" > "$fixture.ue-variable" \
        && _unit_ended_part state "$shipped" > "$fixture.ue-state" \
        && awk -v var="$fixture.ue-variable" -v state="$fixture.ue-state" '
            function put(file,   line) { while ((getline line < file) > 0) print line; close(file) }
            NR == 1 && $0 == "---" { front = 1; print; next }
            front && $0 == "---" { front = 0; print; next }
            front && /^variables:[ ]*$/ { print; put(var); declared = 1; next }
            front && /^states:[ ]*$/ {
                if (!declared) { print "variables:"; put(var) }
                print; put(state); placed = 1; next
            }
            { print }
            END { exit placed ? 0 : 1 }' "$fixture" > "$fixture.ue-new" \
        && { echo; _unit_ended_part section "$shipped"; } >> "$fixture.ue-new" \
        && cat "$fixture.ue-new" > "$fixture"
    part=$?
    rm -f "$fixture.ue-variable" "$fixture.ue-state" "$fixture.ue-new"
    [ "$part" -eq 0 ] || { echo "unit_ended_fixture: could not add the declarations to $fixture" >&2; return 1; }
}

# _unit_ended_part <variable|state|section> <template> -- that block of the
# template, or nothing.
_unit_ended_part() {
    awk -v part="$1" '
        NR == 1 && $0 == "---" { front = 1; next }
        front && $0 == "---" { front = 0; on = 0; next }
        front && /^[a-z_]+:/ { block = $1; on = 0; next }
        front && part == "variable" && block == "variables:" {
            if ($0 ~ /^  [^ ]/) on = ($0 ~ /^  UNIT_ENDED:[ ]*$/)
            if (on && NF) print
            next
        }
        front && part == "state" && block == "states:" {
            if ($0 ~ /^  [^ ]/) on = ($0 ~ /^  unit_ended:[ ]*$/)
            if (on && NF) print
            next
        }
        !front && part == "section" {
            if ($0 ~ /^## /) on = ($0 ~ /^## unit_ended[ ]*$/)
            if (on) print
        }' "$2"
}
