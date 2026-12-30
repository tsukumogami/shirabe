#!/usr/bin/env bash
# retire-batch.sh -- retire a stalled single-pr batch so a fresh one can
# replace it, carrying the owner questions its steps hold into the new batch.
#
# execute-open.sh runs it, under the opener's lock, for `/execute <PLAN>
# --retire-stalled`. A batch is stalled when it is live, nothing in it is
# running or waiting to be scheduled, and at least one step ended failed,
# blocked or waiting: at a failure terminal such as done_blocked or
# done_waiting (execute-open.sh reads that from its one `koto status`).
# Only questions addressed to the owner are carried. execute-open.sh looks at
# the others before it runs this: a question to a session outside the batch
# stops the retirement there, and one to the batch or a step of it stays with
# the old batch, for the new batch's steps to raise again when they reach it.
# Retiring it is two halves around the open:
#
#   retire <session> <file> [<identity>...]
#       Before the open. Writes every open question addressed to the owner
#       that the batch or one of its steps raised into <file> (merged with
#       what an earlier, interrupted retirement already wrote there, by
#       identity), each with its content as `koto decisions content read`
#       gives it, the pull request or issue it is about when it names one, and
#       the steps it parks: the step whose child raised it, and
#       every parked/<step> key in the batch naming it. Then withdraws each
#       one still open, in the session that raised it, pins the batch so the
#       replace moves it aside rather than removing it, and cancels it. The
#       snapshot has to come first: once koto moves the batch aside its steps
#       are renamed, and a question raised in a renamed step no longer reads.
#       Each <identity> is a question the caller knows is open to the owner;
#       when the list read here lacks one, retire stops before it writes or
#       withdraws anything, since that question would be lost.
#       A question whose stored content koto refuses as incomplete can't be
#       raised again, so unless <file> already holds it, retire stops at it
#       before it writes or withdraws anything: the message names the
#       question, the steps it holds and the command that withdraws it. An
#       empty answer from koto for the open questions, the run's context list
#       or children, or a question's content or record counts as a failed
#       read, and stops it at the same point. One for a question's history
#       stops it before that question is withdrawn and before the pin and the
#       cancel, with <file> kept for the next try.
#   carry <session> <file> [<moved to>]
#       After the open. Raises each question in <file> not carried yet again
#       in the new batch, to the owner, with the same content and `--about`,
#       on an undecided attempt recorded there. `--carries` names the old
#       question, so one raised under older rules (no option saying what
#       happens next, say) is taken as it is stored: nothing in it is filled
#       in, and what it lacks is named to the owner. Then it parks its steps on it
#       (parked/<step> and parked_ever, as park.sh does). Each carried
#       question's new identity is written back into <file> before the next
#       one, so a carry that stops part way is resumed by the next open. Once
#       every one is carried, records retired_batch.json in the new batch --
#       where the old batch went and each question's old and new identity --
#       and removes <file>.
#
# <file> is the snapshot, kept in the opener's private carry directory; the
# content of each question is written next to it, in a file removed after its
# raise. Its form is
#   {"batch": <session>, "moved_to": <name or "">,
#    "questions": [{"identity", "raiser", "need", "steps": [..], "content": {..},
#                   "about": <pull request or issue URL, or "">,
#                   "carried": <new identity or "">}]}
#
# Output, on stdout: `retired=<session>` after retire; after carry,
# `carried_questions=<n>`. Diagnostics go to stderr.
#
# Exit codes: 0 done, 2 koto, shirabe or jq could not do what was asked (the
# message says which; <file> is kept), 64 usage.
#
# Requires: bash 3.2+, jq, koto, shirabe.
set -uo pipefail

PROG=retire-batch
SELF_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 2
# shellcheck source=park-lib.sh
. "$SELF_DIR/park-lib.sh"

usage() {
    echo "usage: retire-batch.sh retire <session> <file> [<identity>...] | carry <session> <file> [<moved to>]" >&2
    exit 64
}
fail() {
    echo "$PROG: $*" >&2
    exit 2
}

PIN_REASON="retired by /execute --retire-stalled: a stalled batch, replaced by a new one"
WITHDRAW_REASON="the batch was retired by /execute --retire-stalled; the question is raised again in the batch that replaces it"

# write_file <file> <json>: replace <file> with <json>, through a temporary
# file beside it, so an interrupted write never leaves half a snapshot.
write_file() {
    local tmp
    tmp=$(mktemp "$1.XXXXXX") || return 1
    if printf '%s\n' "$2" > "$tmp" && mv -f -- "$tmp" "$1"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

# about_of: the pull request or issue a question names, from its `koto
# decisions show` on stdin: the one `about:<url>` pointer `raise --about`
# stores. Nothing when there is none, or when it isn't one whole URL: `raise`
# would refuse it, and a note must not stop a carry.
about_of() {
    jq -r '[.decision.evidence[]? | select(.kind == "pointer") | .value | strings
            | select(startswith("about:")) | ltrimstr("about:")]
        | if length == 1 and (.[0]
              | test("\\Ahttps://github\\.com/[A-Za-z0-9_-]{1,100}/[A-Za-z0-9._-]{1,100}/(pull|issues)/[1-9][0-9]{0,8}\\z")
                and (test("/\\.\\.?/") | not))
          then .[0] else "" end'
}

# snapshot <session> <file> [<identity>...]: the open owner questions of the
# batch and its steps, merged into <file>. Each <identity> has to be among them.
# They are picked by the raiser's name, <session> or <session>.*, so one raised
# below a step by a session named otherwise isn't, and stops it.
snapshot() {
    local run="$1" file="$2" known open parked prior ids q raiser need steps content shown about entry out s rc
    open=$(pk_json decisions open --person owner) || fail "could not list the owner's open questions"
    parked=$(pk_parked "$run") || fail "could not read $run's parked steps"
    local list
    list=$(pk_json workflows --children "$run") || fail "could not list the children of $run"
    prior='{"questions": []}'
    if [ -f "$file" ]; then
        prior=$(cat -- "$file") || fail "could not read the snapshot of $run"
        jq -e '.questions | type == "array"' <<<"$prior" > /dev/null || fail "the snapshot of $run is not readable"
    fi
    ids=$(jq -r --arg r "$run" '.questions[]? | select(.session == $r or (.session | startswith($r + "."))) | .identity' <<<"$open") \
        || fail "could not read the owner's open questions"
    shift 2
    for known in "$@"; do
        case "
$ids
" in
            *"
$known
"*) ;;
            *)
                raiser=$(jq -r --arg q "$known" 'first(.questions[]? | select(.identity == $q)) | .session // empty' <<<"$open") \
                    || fail "could not read the owner's open questions"
                [ -z "$raiser" ] || fail "$known is open to the owner and was raised by $raiser, which isn't named $run or $run.<step>, so it can't be carried and would be lost. Once it is answered or withdrawn, run --retire-stalled again"
                fail "$known is open to the owner but isn't in koto's list of the owner's questions, so it would be lost"
                ;;
        esac
    done
    out=$prior
    for q in $ids; do
        jq -e --arg q "$q" '[.questions[].identity] | index($q) != null' <<<"$out" > /dev/null && continue
        raiser=$(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .session' <<<"$open")
        need=$(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .need // "decision"' <<<"$open")
        # The steps: the one whose child raised it, and every parked key
        # naming it.
        steps=$(printf '%s\n' "$parked" | awk -v q="$q" 'NF == 2 && $2 == q { print $1 }')
        case "$raiser" in
            "$run".*)
                # The raiser is a step's child, or a session under one.
                s=${raiser#"$run".}
                s=$(pk_label "$run" "$list" "$run.${s%%.*}") || fail "could not read the children of $run"
                steps="$steps
$s"
                ;;
        esac
        steps=$(printf '%s\n' "$steps" | jq -R -s -c 'split("\n") | map(select(length > 0)) | unique')
        # koto stores the asked question as `ask` and rewrites `question` as
        # the whole prompt; raise takes it back as `question`.
        content=$(pk_content "$q"); rc=$?
        [ "$rc" != 3 ] || fail "$q is incomplete: its stored content does not hash to its packet, so it can't be raised again in the new batch. Steps it holds: $(jq -r 'if length == 0 then "none" else join(", ") end' <<<"$steps"). Withdraw it with \`shirabe question withdraw $q --in $raiser --reason 'incomplete question'\`, then run --retire-stalled again; what it asked has to be asked afresh before any step that needs it goes on"
        [ "$rc" = 0 ] || fail "could not read the content of $q"
        content=$(jq -c 'if has("ask") then .question = .ask | del(.ask) else . end' <<<"$content") \
            || fail "the content of $q is not JSON"
        shown=$(pk_json decisions show "$raiser" "${q##*/}") || fail "could not read the record of $q"
        about=$(about_of <<<"$shown") || fail "could not read what $q is about"
        entry=$(jq -cn --arg q "$q" --arg r "$raiser" --arg n "$need" --argjson s "$steps" --argjson c "$content" \
            --arg a "$about" \
            '{identity: $q, raiser: $r, need: $n, steps: $s, content: $c, about: $a, carried: ""}') \
            || fail "could not build the snapshot entry of $q"
        out=$(jq -c --argjson e "$entry" '.questions += [$e]' <<<"$out") \
            || fail "could not add $q to the snapshot of $run"
    done
    out=$(jq -c --arg r "$run" '.batch = $r | .moved_to = (.moved_to // "")' <<<"$out") \
        || fail "could not build the snapshot of $run"
    write_file "$file" "$out" || fail "could not write the snapshot of $run"
}

do_retire() {
    local run="$1" file="$2" q raiser h
    snapshot "$@"
    for q in $(jq -r '.questions[] | select(.carried == "") | .identity' "$file"); do
        h=$(pk_history "$q") || fail "could not read the question $q"
        jq -e '.open == true' <<<"$h" > /dev/null || continue
        raiser=$(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .raiser' "$file")
        shirabe question withdraw "$q" --in "$raiser" --reason "$WITHDRAW_REASON" > /dev/null \
            || fail "could not withdraw $q in $raiser"
    done
    koto session pin --reason "$PIN_REASON" "$run" > /dev/null || fail "could not pin $run"
    koto cancel "$run" > /dev/null || fail "could not cancel $run"
    printf 'retired=%s\n' "$run"
}

do_carry() {
    local run="$1" file="$2" moved="${3:-}" dir q need content_file what att aid about raised new s n rc
    [ -f "$file" ] || fail "no snapshot to carry into $run"
    jq -e '.questions | type == "array"' "$file" > /dev/null || fail "the snapshot for $run is not readable"
    if [ -n "$moved" ]; then
        write_file "$file" "$(jq -c --arg m "$moved" '.moved_to = $m' "$file")" \
            || fail "could not write the snapshot for $run"
    fi
    dir=$(dirname -- "$file")
    # `shirabe question raise` asks a question whose need is a decision to
    # cite the undecided attempt it waits on, so one is recorded in the new
    # batch first; a question with another need cites none. Each question is
    # marked carried in the snapshot right after its raise, so a carry that
    # stops between the two raises that one question again on the next open:
    # the owner sees it twice, and nothing is lost. Exit 11 is a raise too: the
    # question is open and named, with its content not confirmed, so it is
    # marked carried like any other and never raised a second time.
    for q in $(jq -r '.questions[] | select(.carried == "") | .identity' "$file"); do
        need=$(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .need' "$file")
        content_file=$(mktemp "$dir/.question.XXXXXX") || fail "could not write the content of $q"
        jq -c --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .content' "$file" > "$content_file" \
            || { rm -f -- "$content_file"; fail "could not write the content of $q"; }
        set -- --in "$run" --content "$content_file" --to person:owner --carries "$q"
        if [ "$need" = decision ]; then
            what=$(jq -r '.label // "a question carried from the retired batch"' "$content_file") \
                || { rm -f -- "$content_file"; fail "could not read the label of $q"; }
            att=$(shirabe question attempt --in "$run" --what "$what" --result undecided) \
                || { rm -f -- "$content_file"; fail "could not record the attempt for $q in $run"; }
            aid=$(jq -r '.id // empty' <<<"$att")
            [ -n "$aid" ] || { rm -f -- "$content_file"; fail "the attempt for $q in $run has no id"; }
            set -- "$@" --attempt "$aid"
        fi
        # A snapshot written before references were carried has no `about`.
        about=$(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .about // empty' "$file")
        [ -z "$about" ] || set -- "$@" --about "$about"
        raised=$(shirabe question raise "$@")
        rc=$?
        rm -f -- "$content_file"
        [ "$rc" -eq 0 ] || [ "$rc" -eq 11 ] || fail "could not raise $q again in $run"
        new=$(jq -r '.identity // empty' <<<"$raised")
        [ -n "$new" ] || fail "raising $q again in $run gave no identity"
        for s in $(jq -r --arg q "$q" 'first(.questions[] | select(.identity == $q)) | .steps[]' "$file"); do
            printf '%s' "$new" | koto context add "$run" "parked/$s" > /dev/null || fail "could not write parked/$s in $run"
            printf 'yes' | koto context add "$run" parked_ever > /dev/null || fail "could not write parked_ever in $run"
        done
        write_file "$file" "$(jq -c --arg q "$q" --arg n "$new" '(.questions[] | select(.identity == $q) | .carried) = $n' "$file")" \
            || fail "could not record that $q was carried as $new"
    done
    n=$(jq '.questions | length' "$file") || fail "the snapshot for $run is not readable"
    jq -c '{retired: .batch, moved_to, questions: [.questions[] | {from: .identity, to: .carried, steps}]}' "$file" \
        | koto context add "$run" retired_batch.json > /dev/null || fail "could not record retired_batch.json in $run"
    rm -f -- "$file"
    printf 'carried_questions=%s\n' "$n"
}

[ $# -ge 3 ] || usage
case "$1" in
    retire) shift; do_retire "$@" ;;
    carry) [ $# -le 4 ] || usage; do_carry "$2" "$3" "${4:-}" ;;
    *) usage ;;
esac
