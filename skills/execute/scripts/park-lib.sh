# park-lib.sh -- the reads park.sh and parked-state.sh share. Sourced, never
# run. Each function prints on stdout and returns non-zero when koto could not
# answer; koto's and jq's own messages reach stderr unchanged.
#
# A parked step is a PLAN step held on the identity of an open question,
# recorded in the /execute run's context as parked/<step>, where <step> is the
# task name plan-to-tasks.sh gives it (`step-<N>` for a step plan) and the
# value is the question's identity, `<session id>/<decision id>`.

# Which child is which step's: koto's list says, never the child's name.
# shellcheck source=step-child.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/step-child.sh" || exit 2

# pk_tasks <plan>: the PLAN's tasks as plan-to-tasks.sh emits them, one JSON
# object a line.
pk_tasks() {
    local self out
    self=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || return 2
    out=$(bash "$self/../../plan/scripts/plan-to-tasks.sh" "$1") || return 2
    printf '%s\n' "$out" | jq -c '.[]'
}

# pk_json <args...>: koto's answer to a call that always answers in JSON. An
# empty answer, or white space alone, is a failed read: 2, with a line on
# stderr.
pk_json() {
    local out
    out=$(koto "$@") || return 2
    case "$out" in
        *[![:space:]]*) printf '%s\n' "$out" ;;
        *)
            echo "park-lib.sh: koto gave an empty answer to: koto $*" >&2
            return 2
            ;;
    esac
}

# pk_ctx <session> <key>: the value, empty when the key is absent; non-zero
# when koto could not say.
pk_ctx() {
    local rc=0 v
    koto context exists "$1" "$2" > /dev/null || rc=$?
    case "$rc" in
        0)
            # An edge clears a key by assigning the literal none.
            v=$(koto context get "$1" "$2") || return 2
            [ "$v" = none ] || printf '%s' "$v"
            ;;
        1) return 0 ;;
        *) return 2 ;;
    esac
}

# pk_parked <session> [<keys>]: `<step> <identity>` for every parked/<step>
# key. <keys> is the session's `koto context list`, for a caller that has it.
pk_parked() {
    local keys names k v
    if [ $# -ge 2 ]; then
        keys=$2
    else
        keys=$(pk_json context list "$1") || return 2
    fi
    # Read into a variable first: a jq that fails inside the for list would
    # leave the list empty and read as "nothing parked".
    names=$(printf '%s\n' "$keys" | jq -r '.[] | select(startswith("parked/"))') || return 2
    for k in $names; do
        v=$(koto context get "$1" "$k") || return 2
        printf '%s %s\n' "${k#parked/}" "$v"
    done
}

# pk_history <identity>: koto's history of the question.
pk_history() {
    pk_json decisions history -- "$1"
}

# pk_content <identity>: the question's stored content. 3 when koto refuses it
# as incomplete, told from the code and reason it prints and never from its
# message; 2 when koto could not answer. An empty answer from koto for a
# question's content counts as a failed read: 2, with a line on stderr.
pk_content() {
    local c
    if c=$(koto decisions content read -- "$1"); then
        case "$c" in
            *[![:space:]]*) printf '%s\n' "$c" ;;
            *)
                echo "park-lib.sh: koto gave an empty answer for the content of $1" >&2
                return 2
                ;;
        esac
    elif [ "$(printf '%s\n' "$c" | jq -r '.code == "invalid_decision" and .reason == "content_mismatch"')" = true ]; then
        return 3
    else
        return 2
    fi
}

# pk_raw_answer <history>: `<session>:<id>` of whatever answer the closed
# question carries, empty when it was withdrawn without one.
pk_raw_answer() {
    printf '%s\n' "$1" | jq -r '.answer | select(. != null) | "\(.session):\(.id)"'
}

# pk_answer <run> <identity>: `<session>:<id>` of the answer in effect when
# it carries authority over the run, empty otherwise. The rule is /work-on's
# decide-first-gate.sh --answer (a person's answer that counts here, a session
# answer from the run's dispatcher linked before the raise, or a settle whose
# basis holds such a person's answer; never one from the run's own lineage,
# and for a step's question never the run itself); it is called, not copied.
# Non-zero when the record can't be read.
pk_answer() {
    local self
    self=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || return 2
    bash "$self/../../work-on/scripts/decide-first-gate.sh" --answer "$1" "$2"
}

# pk_label <session> <list> <child>: what a child is parked under. That is
# the step it belongs to, as <list> (`koto workflows --children`) says; a
# child that is no step's own (a fix round) goes by its name after
# `<session>.`.
pk_label() {
    local step
    step=$(sc_step "$2" "$3") || return 2
    printf '%s\n' "${step:-${3#"$1".}}"
}

# pk_child_of <session> <list> <label>: the child pk_label gives that label,
# empty when koto lists none.
pk_child_of() {
    local child
    child=$(sc_child "$2" "$3") || return 2
    if [ -z "$child" ]; then
        child=$(printf '%s\n' "$2" | jq -r --arg c "$1.$3" \
            'first(.[] | select(.name == $c and (has("task_name") | not)) | .name) // ""') || return 2
    fi
    printf '%s\n' "$child"
}

# pk_children <session>: `<label> <state> <terminal> <failure> <child>` for
# each child koto lists, the label as pk_label gives it.
pk_children() {
    local list names name label st
    list=$(pk_json workflows --children "$1") || return 2
    names=$(printf '%s\n' "$list" | jq -r '.[].name') || return 2
    for name in $names; do
        label=$(pk_label "$1" "$list" "$name") || return 2
        st=$(pk_json status "$name") || return 2
        printf '%s\n' "$st" | jq -r --arg t "$label" --arg c "$name" \
            '"\($t) \(.current_state) \(.is_terminal) \(.result.status // "none") \($c)"' || return 2
    done
}

# pk_child_question <child>: the question a child at done_waiting names in
# its result, empty when it names none.
pk_child_question() {
    local st
    st=$(pk_json status "$1") || return 2
    printf '%s\n' "$st" | jq -r '.result.payload.question // ""'
}

# pk_cites <session> <answer>: 0 when a decision recorded in the session names
# <answer> (`<session>:<id>`) in its basis, 1 when none does, 2 unreadable.
pk_cites() {
    local list
    list=$(pk_json decisions list "$1" --format v1) || return 2
    printf '%s\n' "$list" | jq -e --arg a "$2" \
        '[.decisions[]? | .decision.basis[]? | "\(.session):\(.id)"] | index($a) != null' > /dev/null && return 0
    return 1
}

# pk_open_questions <session>: each open question the run's steps are parked
# on, from parked/<step> keys and from children at done_waiting, once each,
# separated by a space. A history koto can't give fails (2); one it gives
# that doesn't read `.open == true` counts as closed. That is the safe
# direction here: this list only names what a run waits on, so a question
# missing from it keeps no run waiting on nothing, and it releases no step,
# since `park.sh clear` takes a step up only on a history that reads
# `.open == false`, and an answer only when decide-first-gate.sh --answer
# accepts it.
pk_open_questions() {
    local parked children q h out="" child
    parked=$(pk_parked "$1") || return 2
    children=$(pk_children "$1") || return 2
    for q in $(printf '%s\n' "$parked" | awk 'NF == 2 { print $2 }'); do
        h=$(pk_history "$q") || return 2
        printf '%s\n' "$h" | jq -e '.open == true' > /dev/null || continue
        case " $out " in *" $q "*) ;; *) out="${out:+$out }$q" ;; esac
    done
    for child in $(printf '%s\n' "$children" | awk '$2 == "done_waiting" { print $5 }'); do
        q=$(pk_child_question "$child") || return 2
        [ -n "$q" ] || continue
        h=$(pk_history "$q") || return 2
        printf '%s\n' "$h" | jq -e '.open == true' > /dev/null || continue
        case " $out " in *" $q "*) ;; *) out="${out:+$out }$q" ;; esac
    done
    printf '%s\n' "$out"
}
