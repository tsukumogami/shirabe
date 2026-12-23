# shellcheck shell=bash
# step-child.sh -- which of a run's koto children belongs to which plan step.
# Sourced by step-group.sh, park-lib.sh and ci-fix-tests.sh, never run.
#
# koto usually names a step's child `<session>.<step>`, but when that name is
# taken it starts the child as `<session>.<step>-2`, `-3` and so on. A step
# may itself be called `step-1-2`, so the step can't be read back out of a
# child's name either. koto says which is which: each row `koto workflows
# --children <session>` prints for a step's child carries the step as
# `task_name`. A child that is no step's own (a fix round) has no task_name.
#
# Each function takes the list as koto printed it, so a caller asks koto once.
# They fail only when jq can't read the list.

# sc_child <list> <step>: the name of the step's child, empty when koto lists
# none. An empty answer is for the caller to report, never to pass over.
sc_child() {
    printf '%s' "$1" | jq -r --arg s "$2" 'first(.[] | select(.task_name == $s) | .name) // ""'
}

# sc_step <list> <child>: the step the child belongs to, empty when the child
# is no step's own or isn't listed.
sc_step() {
    printf '%s' "$1" | jq -r --arg c "$2" 'first(.[] | select(.name == $c) | .task_name // "") // ""'
}

# sc_ended <list> <step>: 0 when the step's child is listed and has ended, in
# whatever way, 1 when it hasn't or isn't listed.
sc_ended() {
    printf '%s' "$1" | jq -e --arg s "$2" \
        'any(.[]; .task_name == $s and (.outcome | IN("success", "failure", "skipped")))' > /dev/null
}

# sc_unlisted <session> <step>: what to say about a step koto lists no child
# for. koto 0.59.x can take two ticks to start one: when a finished child of an
# earlier run holds the plain name, the tick that submits the tasks leaves the
# step out, and the next starts it under another name. From 0.60.0 the first
# tick starts it.
sc_unlisted() {
    printf '%s' "koto lists no child of $1 for step $2; tick the session again (koto next $1 --no-cleanup), then run this again"
}
