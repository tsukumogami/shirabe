# engine-tick.sh -- a `koto next` for the engine suites that goes on while
# reconcile_pass answers pending. reconcile-pass.sh works inside a time window:
# with re-checks left at its end it answers `pending:...`, exits 0, and the next
# tick reads what is left. On a slow host any run can meet that, so a suite that
# asks where a tick leads has to tick again. Not shipped behaviour.
#
# Source it with the real koto on PATH, and call pass_next in place of
# `koto next`, from the directory the suite ticks in:
#
#   pass_next <session> [koto next args...]
#       koto's last answer on stdout, with its exit status. While that answer
#       is at reconcile_pass and the pass's own answer was pending, it ticks
#       again with no evidence, PASS_RETICKS times at most. After those it
#       leaves the run at reconcile_pass and says on stderr how many ticks it
#       made and what the pass named as left. Any other answer (`blocked:...`,
#       a pass that failed) comes back at once.
#
# The answers of the ticks before the last are dropped, and the ticks it adds
# always carry --no-cleanup. A suite that has to see the pending answer calls
# `koto next` itself.
#
# Every koto call here goes through engine_koto, which runs `koto`. A suite that
# runs koto on a chosen stand-in host (testdata/cloud-hosts.sh) defines it again
# after sourcing this file, so the ticks and the read of koto's log both happen
# on the host that holds the run:
#
#   engine_koto() { host_on "$ON" koto "$@"; }
#
# host_on starts koto through env, which can't start a shell function, so
# pass_next itself can't be handed to it.
#
#   pass_gave_up <file>
#       Whether the file, where the suite keeps a tick's stderr, says that
#       pass_next used up its ticks. A suite that ticks in a loop of its own
#       until the run gets somewhere leaves the loop on it: each turn would
#       otherwise make all those ticks again.
#
# Where a suite also sources testdata/engine-why.sh, pass_next keeps the session
# and the last answer for it.

# A pass on a slow host leaves a re-check or two, which the next one or two
# read; five leaves room. A pass takes up to half a minute, so a run that never
# gets through costs a suite about three minutes.
PASS_RETICKS=5
PASS_GAVE_UP="still answers pending after"

declare -F engine_koto > /dev/null || engine_koto() { koto "$@"; }

# pass_left <session>: whether the session's last reconcile pass answered
# pending; prints what it named as left. koto's own answer doesn't tell pending
# from blocked, so this reads koto's log of the action.
pass_left() {
    local log
    log="$(engine_koto session dir "$1")/koto-$1.state.jsonl"
    jq -rRne '
        [inputs | fromjson? | select(.type == "default_action_executed" and .payload.state == "reconcile_pass") | .payload] | last
        | select((.stdout // "") | startswith("pending:"))
        | (.stderr // "") | rtrimstr("\n") | split("\n") | last // "it named nothing"' "$log"
}

pass_gave_up() { grep -q "^reconcile_pass $PASS_GAVE_UP " "$1"; }

pass_next() {
    local s=$1 out rc left n=0
    out=$(engine_koto next "$@"); rc=$?
    while [ "$(jq -r '.state // empty' <<< "$out")" = reconcile_pass ] && left=$(pass_left "$s"); do
        if [ "$n" -ge "$PASS_RETICKS" ]; then
            echo "reconcile_pass $PASS_GAVE_UP $((n + 1)) ticks: $left" >&2
            break
        fi
        n=$((n + 1))
        out=$(engine_koto next "$s" --no-cleanup); rc=$?
    done
    ! declare -F why_note > /dev/null || why_note "$s" "$out"
    [ -z "$out" ] || printf '%s\n' "$out"
    return "$rc"
}
