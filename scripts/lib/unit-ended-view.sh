#!/usr/bin/env bash
# unit-ended-view.sh -- a template as it reads without the edges to unit_ended,
# for the suites that compare a state's edges.
#
# Sourced, never run. Test suites only.
#
# Every non-terminal state of the five worker templates has an edge to
# `unit_ended`, and every other conditional edge asks that UNIT_ENDED is unset
# (scripts/add-unit-ended-edges.py writes both). A suite that compares a
# state's edges with a written-out list would have to repeat them in every
# expectation. It reads this view instead, and
# scripts/unit-ended-edges_test.sh holds the edges themselves.
#
# The view leaves out exactly two things:
#   - an edge that is `target: unit_ended` under the one condition
#     `vars.UNIT_ENDED: {is_set: true}` and nothing else;
#   - the condition `vars.UNIT_ENDED: {is_set: false}` on any other edge, with
#     the `when` it leaves empty.
# Anything else stays as compiled and still fails the suite: an edge to
# unit_ended that has another condition or an assignment, the condition with
# another value, the terminal itself and the variable.
#
# It's for reading alone. A suite that runs koto on a template runs the shipped
# file. scripts/lib/unit-ended-view_test.sh is its suite.

# unit_ended_view <compiled.json>
#
# Prints the view. Fails, printing nothing, on a file jq can't read or one with
# no `states`.
unit_ended_view() {
    jq -e '
        if (.states | type) != "object" then error("no states") else . end
        | .states |= map_values(
            if (.transitions | type) == "array" then
                .transitions |= (
                    map(select(. != {target: "unit_ended", when: {"vars.UNIT_ENDED": {is_set: true}}}))
                    | map(if (.when | type) == "object" and .when["vars.UNIT_ENDED"] == {is_set: false}
                          then (.when |= del(.["vars.UNIT_ENDED"]))
                               | if .when == {} then del(.when) else . end
                          else . end))
            else . end)
    ' "$1"
}

# unit_ended_view_source <template.md>
#
# The same view of the template's own text, for a suite that reads the text
# because it also runs where koto isn't. It leaves out the same two things,
# only as the script writes them, and prints every other line as it stands.
# Fails, printing nothing, on a file it can't read.
unit_ended_view_source() {
    [ -r "$1" ] || return 1
    awk '
        # ends(i): line i starts something other than this edge.
        function ends(i) { return line[i] !~ /^        / }
        function cond(i, v) {
            return line[i] == "          vars.UNIT_ENDED:" && line[i + 1] == "            is_set: " v
        }
        { line[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                if (line[i] == "---" && ++fences == 2) front_over = 1
                if (!front_over) {
                    if (line[i] == "      - target: unit_ended" && line[i + 1] == "        when:" \
                        && cond(i + 2, "true") && ends(i + 4)) { i += 3; continue }
                    if (line[i] == "        when:" && cond(i + 1, "false") \
                        && line[i + 3] !~ /^          /) { i += 2; continue }
                    if (cond(i, "false")) { i += 1; continue }
                }
                print line[i]
            }
        }' "$1"
}
