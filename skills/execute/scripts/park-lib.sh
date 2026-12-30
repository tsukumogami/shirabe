# park-lib.sh -- the reads execute-open.sh, retire-batch.sh, park.sh and
# parked-state.sh share. Sourced, never run. Each function prints on stdout and
# returns non-zero when koto could not answer; koto's and jq's own messages
# reach stderr unchanged.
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

# pk_parked <session>: `<step> <identity>` for every parked/<step> key.
pk_parked() {
    local keys names k v
    keys=$(pk_json context list "$1") || return 2
    # Read into a variable first: a jq that fails inside the for list would
    # leave the list empty and read as "nothing parked".
    names=$(printf '%s\n' "$keys" | jq -r '.[] | select(startswith("parked/"))') || return 2
    for k in $names; do
        v=$(koto context get "$1" "$k") || return 2
        printf '%s %s\n' "${k#parked/}" "$v"
    done
}

# pk_sessions <run> [<prefix>]: the run's name and the sessions dispatched from
# it, each with every session below it by koto parent, however deep and whether
# or not the batch still lists it: a rewound batch lists only its latest round
# of steps (`koto workflows --children`), and an earlier round's step can still
# hold a question. One name a line, with ` named` after a session that only its
# own name, or that of one above it, brought in. koto leaves a session
# whose header it can't read out of the list, exits 0 and names it on stderr
# alone, so a step's name found there fails the call: one starting `<run>.`,
# or <prefix> when given. A damaged session below a step whose name starts
# with neither goes unnoticed. A coordinated run's steps have no koto parent;
# `koto session reports` names them, and the caller passes the prefix of their
# names. When koto says that list isn't complete (`complete` is false: a step's
# link to the run can't be read, or the run has no record of what it
# dispatched), every session named with the prefix counts as a step, and stderr
# names each one that only its name brought in. It isn't a failure by itself,
# since a step that was removed leaves the list incomplete for good and has
# nothing left to ask. Without a prefix there is no name to go by, so a list
# that isn't complete is taken as it is, with no line on stderr: a single-pr
# batch's steps are its children by koto parent and are found without it. The
# sessions it does name count all the same, and a read of it that fails still
# fails the call.
pk_sessions() {
    local errs all rc=0 lost sent named
    errs=$(mktemp) || return 2
    all=$(pk_json workflows 2> "$errs") || rc=2
    lost=$(tr -cs 'A-Za-z0-9._-' '\n' < "$errs" \
        | awk -v p="$1." -v q="${2:-}" '
            ((index($0, p) == 1 && length($0) > length(p)) || (q != "" && index($0, q) == 1)) && !seen[$0]++') || rc=2
    # A list the run itself is missing from isn't the whole list.
    [ "$rc" -ne 0 ] || printf '%s\n' "$all" | jq -e --arg run "$1" '
        type == "array" and all(.[]; (.name | type) == "string") and any(.[]; .name == $run)' > /dev/null || rc=2
    if [ "$rc" -ne 0 ]; then
        cat "$errs" >&2
        echo "park-lib.sh: could not list the steps of $1" >&2
    elif [ -n "$lost" ]; then
        printf '%s\n' "$lost" | sed "s/^/park-lib.sh: could not read the header of a session named like a step of $1 (or of a plan with a longer name): /" >&2
        rc=2
    fi
    rm -f -- "$errs"
    [ "$rc" -eq 0 ] || return 2
    sent=$(pk_json session reports --json -- "$1") \
        && sent=$(printf '%s\n' "$sent" | jq -ce '
            select(.stop == null and (.complete | type) == "boolean" and all(.reports[]; (.name | type) == "string"))
            | {complete, names: [.reports[].name]}') || {
        echo "park-lib.sh: could not list the sessions dispatched from $1" >&2
        return 2
    }
    named=$(printf '%s\n' "$all" | jq -c --arg run "$1" --arg q "${2:-}" --argjson sent "$sent" '
        if $sent.complete or $q == "" then []
        else [.[].name | select(startswith($q) and . != $run)] - $sent.names end') || return 2
    if [ "$named" != "[]" ]; then
        echo "park-lib.sh: koto's list of the steps of $1 isn't complete, so these were looked at too because their names start with ${2:-}: $(printf '%s\n' "$named" | jq -r 'join(", ")'). One may be a step of a plan with a longer name; check whose it is before you withdraw a question" >&2
    fi
    printf '%s\n' "$all" | jq -r --arg run "$1" --argjson sent "$sent" --argjson named "$named" '
        (group_by(.parent_workflow) | map({key: (.[0].parent_workflow // ""), value: map(.name)}) | from_entries) as $kids
        | def below: ., ($kids[.] // [] | .[] | below);
        ([($run, $sent.names[]) | below] | unique) as $sure
        | $sure[], (([$named[] | below] | unique) - $sure | .[] | . + " named")'
}

# pk_raised_open <run> [<prefix>]: the open questions the run and its steps
# raised, each once, as `<identity> <raised by> <waits on> <where>` a line,
# <where> being `owner`, `inside` (it waits on the run or a step under it),
# `named:<session>` (as `inside`, but <session>, which raised it or which it
# waits on, was found by its name only, so it may be a step of another plan) or
# `outside`. Without <prefix> nothing is `named:`. Who raised it and whom it
# waits on are koto's answers for now, after any passing up. An anchor is
# outside.
#
# One look per session pk_sessions names. A look at a session also finds what
# the sessions dispatched from it raised. It covers questions waiting on the
# owner, a session or an anchor; shirabe itself raises none to anybody else.
# With --at, `--person owner` doesn't leave out the ones waiting on a session,
# and only the two together give the `unread` list.
#
# 2 when a look fails or koto reports a part of it unread, with the part on
# stderr. An answer without an `unread` list isn't a complete look either.
pk_raised_open() {
    local names name look bad looks=""
    names=$(pk_sessions "$@") || return 2
    for name in $(printf '%s\n' "$names" | cut -d ' ' -f 1); do
        look=$(pk_json decisions open --person owner --at "$name" --format v1) || {
            echo "park-lib.sh: could not read the open questions of $name" >&2
            return 2
        }
        bad=$(printf '%s\n' "$look" | jq -r '
            if (.items | type) != "array" or (.unread | type) != "array" then "koto gave no complete list"
            else (.unread[] | "\(.part // "a part"): \(.reason // "no reason given")"),
                 (.items[] | select((.identity and .waiting_on_now and (.raised_by_now // .raised_by)) | not)
                     | "\(.identity // "a question"): who raised it or whom it waits on is missing")
            end') || bad="koto's answer could not be parsed"
        if [ -n "$bad" ]; then
            printf 'park-lib.sh: could not read all open questions of %s: %s\n' "$name" "$bad" >&2
            return 2
        fi
        looks="$looks$look
"
    done
    printf '%s' "$looks" | jq -rs --arg names "$names" '
        ($names | split("\n") | map("session:" + .)) as $lines
        | ($lines | map(select(endswith(" named")) | rtrimstr(" named"))) as $named
        | ($lines | map(rtrimstr(" named"))) as $inside
        | [.[].items[]] | unique_by(.identity)[]
        | .waiting_on_now as $to
        # koto names the raiser with no `session:` before it, the recipient with one.
        | (.raised_by_now // .raised_by) as $by
        | [.identity, $by, $to,
           (if $to == "person:owner" then "owner"
            elif ($inside | index([$to])) == null then "outside"
            else ([$to, "session:" + ($by | ltrimstr("session:"))] | map(select(. as $s | $named | index([$s]) != null)) | .[0]) as $n
                | if $n == null then "inside" else "named:" + ($n | ltrimstr("session:")) end
            end)]
        | join(" ")'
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
