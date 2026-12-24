#!/usr/bin/env bash
# unit-ended-view.sh -- a compiled template as it reads without the edges to
# unit_ended, for the suites that compare a state's edges.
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
