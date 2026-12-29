#!/usr/bin/env bash
# stopped-worker_engine_test.sh -- a leg-bound worker whose session is stopped
# is replaced by the steps the states give (shirabe#3259): the shipped
# coordinate.md driven through real koto, its request store included, from
# wait through failure and dispatch_check to dispatch, with the shipped
# dispatch-worker.sh and the run's own record. niwa, gh and the Claude CLI are
# stand-ins; the worker's Claude job is a state file in this suite's own home.
#
# Usage: bash skills/coordinate/scripts/stopped-worker_engine_test.sh
# Exit codes: 0 all pass; 1 a failure; 87 skipped, a tool is absent.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd -P)
. "$HERE/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$HERE/testdata/coordinate-engine-lib.sh"
. "$HERE/testdata/test_cut.sh"

# The Claude CLI is never the host's: its listing shows no pid, so a job's
# state file alone says whether it finished.
export DC_CLAUDE_CLI="$HERE/testdata/claude"
export CLAUDE_AGENTS_MODE=

# niwa: `list --json` prints the sessions launched so far, and `dispatch
# --name <topic>` launches one and logs it.
mkdir -p "$T/niwa-bin"
cat > "$T/niwa-bin/niwa" <<EOF
#!/usr/bin/env bash
case "\$1 \${2-}" in
    "list --json") cat "$T/niwa-bin/sessions.json" ;;
    "dispatch --help") : ;;
    dispatch*) [ ! -e "$T/niwa-bin/fail" ] || { echo "niwa: error: no instance could be made" >&2; exit 1; }
        shift; t=; while [ \$# -gt 0 ]; do [ "\$1" = --name ] && t=\$2; shift; done
        echo "\$t" >> "$T/niwa-bin/launches"
        n="\$(printf '%s' "\$t" | tr '-' '_')-9a8b7c6d"
        jq -c --arg n "\$n" '. + [{name: "w", path: "/w", session_name: \$n}]' "$T/niwa-bin/sessions.json" > "$T/niwa-bin/s.tmp" && mv "$T/niwa-bin/s.tmp" "$T/niwa-bin/sessions.json"
        printf 'Dispatched\n  session name: %s\n' "\$n" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$T/niwa-bin/niwa"

# The worker's own run: a root session bound to its leg, as /work-on's is.
mkdir -p "$T/tpl"
cat > "$T/tpl/work-on.md" <<'EOF'
---
name: work-on
version: "1.0"
description: a worker's run, for stopped-worker_engine_test.sh
initial_state: building
variables:
  ISSUE_NUMBER:
    description: the issue
    required: true
states:
  building:
    accepts:
      finish:
        type: enum
        values: [go, stop]
        required: true
    transitions:
      - target: done
        when:
          finish: go
      - target: blocked
        when:
          finish: stop
  done:
    terminal: true
  blocked:
    terminal: true
    failure: true
---
## building
Stand-in.

## done
Stand-in.

## blocked
Stand-in.
EOF

PUSHED=1111111111111111111111111111111111111111
JOB=0a1b2c3d
FIRST_SESSION=feat_1-1a2b3c4d
OLD_SESSION=$FIRST_SESSION

# job <state>: the Claude job of feat-1's worker on this machine.
job() {
    mkdir -p "$HOME/.claude/jobs/$JOB"
    jq -n --arg n "$OLD_SESSION" --arg s "$1" '{name: $n, state: $s}' > "$HOME/.claude/jobs/$JOB/state.json"
}

# old_row <return path>: feat-1's row, with the branch and the last pushed head.
old_row() {
    holding feat-1 "$(jq -nc --arg r "$1" --arg p "$PUSHED" \
        '{unit: "Feature 1", entry_point: "work-on", return_path: $r, branch: "feat/first", verified_head: $p, pull_request: ""}')"
}

# stopped_run <name>: a run at wait whose one holding, feat-1 on Feature 1, is
# dispatched on a request leg its worker's run is bound to; the row keeps the
# branch and the last pushed head, and the worker's identity is kept beside
# it. niwa still lists the worker's instance. Sets REQ and CHILD.
stopped_run() {
    jq -nc --arg n "$OLD_SESSION" '[{name: ("w+" + $n), path: "/w", session_name: $n}]' > "$T/niwa-bin/sessions.json"
    : > "$T/niwa-bin/launches"
    to_pick "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(old_row message)" '.holdings = [$h]')" || return 1
    # As dispatch-worker.sh opens it: this run requests the leg, so koto knows
    # it as the dispatcher of the run that binds it.
    REQ=$(koto request create --role work-on --template work-on.md --inputs '{"ISSUE_NUMBER":"101"}' \
        --requested-by "$S" --coordinator-of-record coordinate-feat-1 | jq -r .request_id)
    CHILD="acme_widgets_issue_101_$1"
    (cd "$T/work" && koto init "$CHILD" --template "$T/tpl/work-on.md" --var ISSUE_NUMBER=101 \
        --koto-leg "$REQ:work-on" > /dev/null 2> "$T/child.err") || { cat "$T/child.err" >&2; return 1; }
    old_row "leg $REQ:work-on" > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || { cat "$T/w.err" >&2; return 1; }
    keep_leg "$REQ" work-on
    jq -nc --arg n "$OLD_SESSION" '{session_name: $n}' > "$T/identity.json"
    write_as_agent state-holding.sh --topic feat-1 --identity "$T/identity.json" || { cat "$T/w.err" >&2; return 1; }
    [ "$(at --with-data '{"choice":"hold"}')" = wait ]
}

check() { (cd "$WD" && koto context get "$S" coord/dispatch_check.json) | jq -r "$1"; }
launches() { wc -l < "$T/niwa-bin/launches" | tr -d ' '; }
unit_rows() { live_body | jq -r '[.holdings[] | select(.unit | startswith("Feature 1")) | "\(.worker):\(.dispatch_status)"] | join(" ")'; }
leg_reads() { koto request get "$REQ" | jq -r '(.request // .) | "\(.request_state)|\(.legs["work-on"].abandoned_rationale)"'; }

# hand_on: wait -> failure -> dispatch_check -> dispatch, as the states say,
# then dispatch-worker.sh with a brief for the topic dispatch_check passed.
# Sets NEW (that topic), DW_RC, and leaves $T/dw.out and $T/dw.err.
hand_on() { # hand_on <label> [<topic>]
    eq "$1: the redispatch tick reaches failure" failure "$(at --with-data "$(jq -nc --arg u "${2:-feat-1}" '{event: "redispatch", unit: $u}')")"
    eq "$1: move: redispatch reaches dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    dispatch_new
}
new_brief() { brief "$NEW" "Feature 1: first" work-on 101 executing | jq -c --arg c "$(check '.continues // empty')" 'if $c == "" then . else .continues = $c end'; }
dispatch_new() { dispatch_as_agent "$(new_brief)"; }
# exits <label> <code>: what dispatch-worker.sh exited with, with its stderr when wrong.
exits() { [ "$DW_RC" = "$2" ] && ok "$1" || bad "$1" "want [$2], got [$DW_RC]: $(tail -c 700 "$T/dw.err")"; }
# sent_on: submits sent and writes the row record waits for; prints where the
# run stands then.
sent_on() {
    [ "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "sent", topic: $t}')")" = record ] || { now_at; return; }
    write_as_agent state-stored-set.sh --work "Feature 1: first" --kind holding --who "$NEW" --next "read its leg" || cat "$T/w.err" >&2
    at
}

# second_stops: the worker launched last has a job here, and it has finished.
second_stops() {
    OLD_SESSION=$(jq -r '.[-1].session_name' "$T/niwa-bin/sessions.json")
    jq -nc --arg n "$OLD_SESSION" '{session_name: $n}' > "$T/identity.json"
    write_as_agent state-holding.sh --topic "$NEW" --identity "$T/identity.json" || bad "keep the new worker's identity" "$(cat "$T/w.err")"
    job stopped
}

said() { case "$(cat "$T/dw.err")" in *"$2"*) ok "$1" ;; *) bad "$1" "want [$2] in: $(cat "$T/dw.err")" ;; esac; }
entries() { (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq -r '.[].text'; }

echo "== a stopped worker's unit is handed to one new worker =="
job stopped
if stopped_run handon; then
    snap_save wait
    eq "handon: the redispatch tick reaches failure" failure "$(at --with-data '{"event":"redispatch","unit":"feat-1"}')"
    eq "handon: move: redispatch reaches dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    snap_save dispatch
    dispatch_new
    eq "handon: dispatch-worker.sh exits 0" 0 "$DW_RC"
    eq "handon: one worker was launched" 1 "$(launches)"
    if grep -q '^session=' "$T/dw.out"; then ok "handon: it names the new worker's session"
    else bad "handon: it names the new worker's session" "dispatch-worker.sh printed: $(cat "$T/dw.out" "$T/dw.err")"; fi
    eq "handon: the unit has one row, the new worker's" "$NEW:dispatched" "$(unit_rows)"
    [ "$NEW" != feat-1 ] && ok "handon: under a topic of its own" || bad "handon: under a topic of its own" "$NEW"
    eq "handon: the old worker's leg is closed as superseded" "closed|superseded" "$(leg_reads)"
    B=$(cat "$T/work/.niwa/dispatch-briefs/$NEW.md" 2> /dev/null)
    case "$B" in *'`feat/first`'*"\`$PUSHED\`"*) ok "handon: the brief names the old branch and its last pushed head" ;;
        *) bad "handon: the brief names the old branch and its last pushed head" "$(printf '%s' "$B" | grep -i 'held by')" ;; esac
    eq "handon: the old run is left where it stood" building "$(koto status "$CHILD" 2> /dev/null | jq -r .current_state)"
    dispatch_new
    eq "handon: run again, it launches nobody and exits 0" "0 1 1" "$DW_RC $(launches) $(grep -c '^already-dispatched' "$T/dw.out")"
    said "handon: ... and says that the worker was launched in this visit" "$NEW was launched by an earlier run in this same visit, and this run launched nobody: submit dispatched: sent"
    eq "handon: ... and the record gets no entry that nobody was launched" 0 "$(entries | grep -c '^nobody was launched')"
    eq "handon: sent is recorded, and the run goes on to pick" pick "$(sent_on)"
else
    bad "handon: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2> /dev/null)"
fi

# --- the same run again, from where the first one stood ------------------------
#
# Each case below starts from a copy of the first run, saved at wait or at
# dispatch with nothing dispatched yet, and with a finished job for its worker.

# from <wait|dispatch>: that copy, its niwa and its briefs as they were.
from() {
    snap_load "$1" || return 1
    OLD_SESSION=$FIRST_SESSION
    jq -nc --arg n "$OLD_SESSION" '[{name: ("w+" + $n), path: "/w", session_name: $n}]' > "$T/niwa-bin/sessions.json"
    : > "$T/niwa-bin/launches"
    rm -f "$T/niwa-bin/fail"
    rm -rf "$T/work/.niwa/dispatch-briefs" "$HOME/.claude/jobs"
    job stopped
    export CLAUDE_AGENTS_MODE=
    [ "$1" = wait ] || NEW=$(check '.topic // empty')
}
# sent_logged <topic>: how many times the run's log holds `dispatched: sent` for it.
sent_logged() { jq -s --arg t "$1" '[.[] | select(.type == "evidence_submitted") | .payload.fields // {} | select(.dispatched == "sent" and .topic == $t)] | length' "$(logf)"; }
untouched() { # untouched <label>: the old holding and its leg stand as they were
    eq "$1: nobody is launched" 0 "$(launches)"
    eq "$1: the old row and its leg stand as they were" "feat-1:dispatched open|null" "$(unit_rows) $(leg_reads)"
}
one_worker() { # one_worker <label>: the end every completed handover has
    eq "$1: one launch, one row for the unit" "1 $NEW:dispatched" "$(launches) $(unit_rows)"
    eq "$1: no entry says that $NEW was dispatched before" 0 "$(entries | grep -c "^nobody was launched: $NEW was dispatched before")"
    eq "$1: the old leg is closed as superseded" "closed|superseded" "$(leg_reads)"
}

# cut_dispatch <before|after> <glob>: dispatch_as_agent, killed at that call.
cut_dispatch() {
    (cd "$WD" && koto context add "$S" brief_input.json --from-file "$T/brief.json" > /dev/null)
    : > "$T/work/.niwa/workspace.toml"
    PATH="$T/niwa-bin:$PATH"
    cd "$WD" || return 1
    NIWA=niwa cut_run "$1" "$2" bash "$PS/dispatch-worker.sh" --session "$S"
    cd "$HERE" || return 1
    PATH=${PATH#"$T/niwa-bin:"}
    rm -f "$T/work/.niwa/workspace.toml"
}

# A second run in the old worker's instance, which its leg doesn't name.
in_instance() {
    mkdir -p "$T/inst/cfg+$OLD_SESSION/wd" && git -C "$T/inst/cfg+$OLD_SESSION/wd" init -q -b main 2> /dev/null
    jq -nc --arg n "$OLD_SESSION" --arg r "$T/inst" '{session_name: $n, workspace_root: $r, instance_name: ("cfg+" + $n)}' > "$T/identity.json"
    write_as_agent state-holding.sh --topic feat-1 --identity "$T/identity.json" || bad "a second run: keep the instance" "$(cat "$T/w.err")"
    koto status second-run > /dev/null 2>&1 \
        || (cd "$T/inst/cfg+$OLD_SESSION/wd" && koto init second-run --template "$T/tpl/work-on.md" --var ISSUE_NUMBER=101 > /dev/null 2> "$T/w.err") \
        || bad "a second run: open it" "$(cat "$T/w.err")"
}

echo "== a worker that may still run is left alone =="
if from dispatch; then
    job working
    dispatch_new
    exits "running: exit 10" 10
    untouched running
    said "running: the message says to stop it and choose redispatch again" "the session of feat-1 still runs on this machine, or two sessions could be it. One that ended its turn and sits idle counts as running: stop it with niwa stop <its session name>, or let it finish, then choose redispatch again"
    ONCE=$(entries | grep -c '^nobody was launched: ')
    dispatch_new
    eq "running: the record says so once, however often it is run" "1 1" "$ONCE $(entries | grep -c '^nobody was launched: ')"
    eq "running: paused goes back to wait" wait "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')")"
    eq "running: ... and the record shows no dispatch" 0 "$(sent_logged "$NEW")"
    job stopped
    hand_on "running, then stopped"
    exits "running, then stopped: exit 0" 0
    one_worker "running, then stopped"
fi
if from dispatch; then
    export CLAUDE_AGENTS_MODE=fail
    dispatch_new
    exits "unreadable: exit 10 when the sessions can't be listed" 10
    untouched unreadable
    said "unreadable: the message says what to do" "can't be read on this machine. Choose redispatch again once claude agents --json --all answers"
fi
# No job of the worker here: its kept identity names a session of another
# machine, or, with no identity, nothing says where it runs.
for who in "another machine's session" "no session named"; do
    from dispatch || continue
    rm -rf "$HOME/.claude/jobs"
    if [ "$who" = "no session named" ]; then
        echo '{}' > "$T/identity.json"
        write_as_agent state-holding.sh --topic feat-1 --identity "$T/identity.json" || bad "$who: clear the identity" "$(cat "$T/w.err")"
    fi
    dispatch_new
    exits "$who: exit 10" 10
    untouched "$who"
    said "$who: the message says to stop it there first" "it may still run on another one. Stop it there first."
    # The way on that the message names.
    (cd "$WD" && koto request abandon-request "$REQ" --rationale superseded > /dev/null 2> "$T/w.err") \
        && write_as_agent state-holding.sh --topic feat-1 --strand || bad "$who: the named way on" "$(cat "$T/w.err")"
    eq "$who: paused goes back to wait" wait "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')")"
    hand_on "$who, stranded by hand"
    one_worker "$who, stranded by hand"
done

echo "== what the old worker left =="
if from dispatch; then
    (cd "$T/work" && koto next "$CHILD" --with-data '{"finish":"go"}' --no-cleanup > /dev/null 2>&1)
    dispatch_new
    exits "a success on the leg: exit 10" 10
    eq "a success on the leg: nobody is launched" 0 "$(launches)"
    said "a success on the leg: the message says the wait takes it in" "holds a success: its worker's work is done"
fi
# The run this one carries: what it continues can't be read, then it continues none.
if from dispatch; then
    q_session "$T/work" earlier-run
    (cd "$WD" && printf earlier-run | koto context add "$S" coord/predecessor \
        && echo '[]' | koto context add earlier-run record/rotation) > /dev/null 2> "$T/w.err" || bad "an unreadable predecessor: set it up" "$(cat "$T/w.err")"
    dispatch_new
    exits "an unreadable predecessor: exit 10" 10
    untouched "an unreadable predecessor"
    said "an unreadable predecessor: the message names the run" "the runs that earlier-run continues can't be read"
    (cd "$WD" && koto context remove earlier-run record/rotation > /dev/null)
    dispatch_new
    exits "a predecessor that continues none: exit 0" 0
    one_worker "a predecessor that continues none"
fi
# taken: the worker's run ended in success and the wait took that in.
taken() {
    (cd "$T/work" && koto next "$CHILD" --with-data '{"finish":"go"}' --no-cleanup > /dev/null 2>&1)
    printf '%s\n' "$REQ:work-on" > "$T/taken"
    (cd "$WD" && koto context add "$S" taken_legs --from-file "$T/taken" > /dev/null)
}
# pr_of <state>: one pull request from the old worker's branch, in that state.
pr_of() {
    db '.prs = [{repo: "acme/widgets", number: 31, title: "first", body: "", state: $s, isDraft: false, isCrossRepository: false,
            baseRefName: "main", headRefName: "feat/first", headRefOid: $h, author: "alice"}
            + (if $s == "MERGED" then {mergedBy: "alice", mergedAt: "2026-09-26T07:00:00Z", mergeCommit: $h} else {} end)]' --arg s "$1" --arg h "$PUSHED"
}
if from dispatch; then
    taken; pr_of OPEN
    new_brief > "$T/brief.json"
    dispatch_new
    exits "a success taken in: exit 0" 0
    eq "a success taken in: one launch, one row for the unit" "1 $NEW:dispatched" "$(launches) $(unit_rows)"
    eq "a success taken in: the leg stays marked taken" "$REQ:work-on" "$(cd "$WD" && koto context get "$S" taken_legs)"
fi
if from dispatch; then
    taken; pr_of MERGED
    dispatch_new
    exits "a success taken in, merged: exit 10" 10
    eq "a success taken in, merged: nobody is launched, and the row stands" "0 feat-1:dispatched" "$(launches) $(unit_rows)"
    said "a success taken in, merged: the message names the pull request and the way on" "its pull request acme/widgets#31 is merged, so there's nothing left to hand on. At wait, submit event off-path for unit feat-1"
    write_as_agent state-holding.sh --topic feat-1 --strand
    eq "a success taken in, merged: --strand refuses it too, and says why" "1 feat-1:dispatched" "$(grep -c 'its pull request acme/widgets#31 is merged' "$T/w.err") $(unit_rows)"
fi
if from dispatch; then
    pr_of MERGED
    dispatch_new
    exits "merged, the leg open: exit 10" 10
    untouched "merged, the leg open"
fi
if from dispatch; then
    # The one its row links was closed, and a later one of its branch merged.
    live_body | jq -c '.holdings[] | select(.worker == "feat-1") | .pull_request = "[#30](https://github.com/acme/widgets/pull/30)"' > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || bad "closed, then another merged: write the row" "$(cat "$T/w.err")"
    pr_of MERGED
    db '.prs += [.prs[0] | del(.mergedBy, .mergedAt, .mergeCommit) | .number = 30 | .state = "CLOSED"]'
    dispatch_new
    exits "closed, then another merged: exit 10" 10
    untouched "closed, then another merged"
    said "closed, then another merged: the message names the merged one" "its pull request acme/widgets#31 is merged"
fi
if from dispatch; then
    live_body | jq -c '.holdings[] | select(.worker == "feat-1") | .pull_request = "[#99](https://github.com/acme/widgets/pull/99)"' > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || bad "a pull request GitHub lacks: write the row" "$(cat "$T/w.err")"
    dispatch_new
    exits "a pull request GitHub can't show: exit 10" 10
    untouched "a pull request GitHub can't show"
    said "a pull request GitHub can't show: the message says so" "whether its pull request is merged can't be told"
fi
if from dispatch; then
    (cd "$T/work" && koto next "$CHILD" --with-data '{"finish":"stop"}' --no-cleanup > /dev/null 2>&1)
    dispatch_new
    exits "a failure on the leg: exit 0" 0
    eq "a failure on the leg: one launch, one row for the unit" "1 $NEW:dispatched" "$(launches) $(unit_rows)"
fi
if from dispatch; then
    (cd "$WD" && koto request abandon-request "$REQ" --rationale superseded > /dev/null 2>&1)
    dispatch_new
    exits "a leg closed already: exit 0" 0
    one_worker "a leg closed already"
fi
if from dispatch; then
    old_row "leg req-gone:work-on" > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || bad "a leg koto lacks: write the row" "$(cat "$T/w.err")"
    dispatch_new
    exits "a leg koto lacks: exit 10" 10
    eq "a leg koto lacks: nobody is launched" 0 "$(launches)"
    said "a leg koto lacks: the message says so" "koto on this machine doesn't hold its leg req-gone:work-on"
fi
if from dispatch; then
    holding other-1 "$(jq -nc --arg r "leg $REQ:deliver" '{unit: "Feature 2", entry_point: "deliver", return_path: $r}')" > "$T/row.json"
    write_as_agent state-holding.sh --topic other-1 --row-file "$T/row.json" || bad "a shared request: write the row" "$(cat "$T/w.err")"
    dispatch_new
    exits "a shared request: exit 10" 10
    eq "a shared request: nobody is launched, and the leg stands" "0 open|null" "$(launches) $(leg_reads)"
    said "a shared request: the message names the other holding" "is on a request the live holding other-1 also names"
fi
second_log() { ls "$HOME"/.koto/sessions/second-run/koto-*.state.jsonl; }
if from dispatch; then
    in_instance
    printf 'cut' > "$T/log.cut"
    cp "$(second_log)" "$T/log.whole" && cp "$T/log.cut" "$(second_log)"
    dispatch_new
    exits "a run koto's store can't read: exit 10" 10
    untouched "a run koto's store can't read"
    said "a run koto's store can't read: the message names it" "sessions/second-run)"
    cp "$T/log.whole" "$(second_log)"
    dispatch_new
    exits "the run can be read again: exit 0" 0
    one_worker "the run can be read again"
fi
if q_have && from dispatch; then
    in_instance
    if q_session "$T/work" peer && q_raise "$T/inst/cfg+$OLD_SESSION/wd" second-run session:peer "Which night should the jobs move?" "Move night" "Sunday" "Monday"; then
        dispatch_new
        exits "a question of a second run in its instance: exit 0" 0
        eq "a question of a second run in its instance: it is open, and waits on this run" "true session:$S" \
            "$(q_open "$T/work" "$QI") $(jq -r '"\(.addressee.kind):\(.addressee.name)"' "$T/q-history.json")"
    else
        bad "a question of a second run in its instance: raise it" "$(cat "$T/q.err")"
    fi
fi
if q_have; then
    if from dispatch && q_session "$T/work" peer \
        && q_raise "$T/work" "$CHILD" session:peer "Which night should the jobs move?" "Move night" "Sunday" "Monday"; then
        dispatch_new
        exits "an open question: exit 0" 0
        one_worker "an open question"
        eq "an open question: it is still open, and waits on this run" "true session:$S" \
            "$(q_open "$T/work" "$QI") $(jq -r '"\(.addressee.kind):\(.addressee.name)"' "$T/q-history.json")"
        grep -qF "$QI" "$T/work/.niwa/dispatch-briefs/$NEW.md" && ok "an open question: the brief names it" \
            || bad "an open question: the brief names it" "$(grep -i question "$T/work/.niwa/dispatch-briefs/$NEW.md")"
    else
        bad "an open question: raise it" "$(cat "$T/q.err")"
    fi
    if from dispatch && q_raise "$T/work" "$CHILD" person:owner "Which budget pays for it?" "Budget" "This year's" "Next year's"; then
        cp "$T/q-raise.json" "$T/q-first.json"
        q_open "$T/work" "$QI" > /dev/null; cp "$T/q-history.json" "$T/q-before.json"
        dispatch_new
        exits "a question on a person: exit 10" 10
        untouched "a question on a person"
        said "a question on a person: the message names it" "$QI"
        said "a question on a person: ... and the way on" "Once they have answered, or the question is closed, choose redispatch again"
        eq "a question on a person: it waits on them as before" true "$(q_open "$T/work" "$QI")"
        cmp -s "$T/q-before.json" "$T/q-history.json" && ok "a question on a person: its history is unchanged" \
            || bad "a question on a person: its history is unchanged" "$(cat "$T/q-history.json")"
        # They answer, and the unit goes out with the answer.
        eq "a question on a person: paused goes back to wait" wait "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')")"
        q_session "$T/work" owner-desk && q_answer "$T/work" "$QI" "Next year's" owner-desk || bad "a person's answer: record it" "$(cat "$T/q.err")"
        hand_on "a person's answer"
        exits "a person's answer: exit 0" 0
        one_worker "a person's answer"
        grep -F "$QI" "$T/work/.niwa/dispatch-briefs/$NEW.md" | grep -q '^A person has answered what the worker before you asked' \
            && ok "a person's answer: the brief names the question and says to follow the answer" \
            || bad "a person's answer: the brief names the question and says to follow the answer" "$(grep -i 'question\|answer' "$T/work/.niwa/dispatch-briefs/$NEW.md")"
        said "a person's answer: the script names it too" "a person answered what the worker feat-1 asked and no run has used the answer, so the brief names it: $QI"
        # The replacement stops before any run used the answer.
        SECOND=$NEW
        eq "a second replacement: the run goes on to wait" wait "$(sent_on > /dev/null; at --with-data '{"choice":"hold"}')"
        second_stops
        hand_on "a second replacement" "$SECOND"
        exits "a second replacement: exit 0" 0
        eq "a second replacement: a third topic, one more launch, one row for the unit" "yes 2 $NEW:dispatched" \
            "$([ "$NEW" != "$SECOND" ] && echo yes) $(launches) $(unit_rows)"
        grep -F "$QI" "$T/work/.niwa/dispatch-briefs/$NEW.md" | grep -q '^A person has answered what the worker before you asked' \
            && ok "a second replacement: its brief still names the answer to the first worker's question" \
            || bad "a second replacement: its brief still names the answer to the first worker's question" "$(grep -i 'question\|answer' "$T/work/.niwa/dispatch-briefs/$NEW.md"; cat "$T/dw.err")"
        # That one stops too, and this run now is one that carried the run
        # that dispatched it: a carry doesn't copy the kept names.
        SECOND=$NEW
        eq "a third replacement: the run goes on to wait" wait "$(sent_on > /dev/null; at --with-data '{"choice":"hold"}')"
        second_stops
        (cd "$WD" && koto context get "$S" "coord/handover/$SECOND.json" > "$T/kept.json" \
            && koto context add owner-desk "coord/handover/$SECOND.json" --from-file "$T/kept.json" \
            && koto context remove "$S" "coord/handover/$SECOND.json" \
            && printf owner-desk | koto context add "$S" coord/predecessor) > /dev/null 2> "$T/w.err" || bad "a third replacement: move the kept names" "$(cat "$T/w.err")"
        hand_on "a third replacement" "$SECOND"
        exits "a third replacement: exit 0" 0
        grep -qF "$QI" "$T/work/.niwa/dispatch-briefs/$NEW.md" && ok "a third replacement: the names are found in the run this one carried" \
            || bad "a third replacement: the names are found in the run this one carried" "$(cat "$T/dw.err")"
    else
        bad "a question on a person: raise it" "$(cat "$T/q.err")"
    fi
else
    echo "every case with a question the old worker left is left out: they need a shirabe with the question commands (SHIRABE_BIN): $(cat "$T/q.err" 2> /dev/null)"
fi

echo "== a list that can't be written, and a koto that answers slowly =="
# Stand-ins first on PATH for one dispatch, each on only when its setting is:
#   FULL=<list>    dispatch-worker.sh can't write that list in its work dir
#   Q_RUN=<how>    how teardown-questions.sh ends: `no-last` drops its last
#                  line and exits 0; `carry-no-last` and `carry-74` do so, or
#                  exit 74, once the carry is made
#   SPENT=<n>      dispatch-worker.sh starts with n seconds on its clock
#   LATE=<n>       the brief, rendered after the questions, takes n seconds
#   SLOW=<n>       each `koto decisions open` first waits n seconds, and is noted
#   MISS=<req>     the first `koto request get` of that request fails
# Every wait of the time limits is noted in $T/shims/waits.
mkdir -p "$T/shims"
cat > "$T/shims/mktemp" <<EOF
#!$BASH
d=\$("$(command -v mktemp)" "\$@") || exit
case "\$d" in */dispatch-worker.*) [ -z "\${FULL-}" ] || mkdir "\$d/\$FULL" ;; esac
printf '%s\n' "\$d"
EOF
cat > "$T/shims/bash" <<EOF
#!$BASH
case "\${1-}" in
    */dispatch-worker.sh) [ -z "\${SPENT-}" ] || exec env SECONDS="\$SPENT" "$BASH" "\$@" ;;
    */render-brief.sh) case "\$*" in *--workspace-root*) [ -z "\${LATE-}" ] || sleep "\$LATE" ;; esac ;;
    */teardown-questions.sh)
        case "\${Q_RUN-} \$2" in
            no-last\ * | carry-no-last\ --no-person) "$BASH" "\$@" | sed '\$d'; exit 0 ;;
            carry-74\ --no-person) "$BASH" "\$@" | sed '\$d'; exit 74 ;;
        esac ;;
esac
exec "$BASH" "\$@"
EOF
cat > "$T/shims/koto" <<EOF
#!$BASH
case "\$1 \${2-}" in "decisions open") [ -z "\${SLOW-}" ] || { echo open >> "$T/shims/opens"; sleep "\$SLOW"; } ;; esac
if [ -n "\${MISS-}" ] && [ "\$1 \${2-} \${3-}" = "request get \$MISS" ] && mkdir "$T/shims/missed" 2> /dev/null; then exit 1; fi
exec "$(command -v koto)" "\$@"
EOF
cat > "$T/shims/sleep" <<EOF
#!$BASH
echo "\$1" >> "$T/shims/waits"
exec "$(command -v sleep)" "\$@"
EOF
chmod +x "$T/shims"/*
broken() { : > "$T/shims/waits"; : > "$T/shims/opens"; rm -rf "$T/shims/missed"; local PATH="$T/shims:$PATH"; dispatch_new; }
asked() { ! q_have || { q_session "$T/work" peer && q_raise "$T/work" "$CHILD" session:peer "Which night should the jobs move?" "Move night" "Sunday" "Monday"; } || bad "$1: raise the question" "$(cat "$T/q.err")"; }
# then_whole <label>: run again with nothing in the way.
then_whole() {
    dispatch_new
    exits "$1, run again: exit 0" 0
    one_worker "$1, run again"
    ! q_have || eq "$1, run again: the question is carried once" "true 1" \
        "$(q_open "$T/work" "$QI") $(jq '[.entries[] | select(.entry == "carried")] | length' "$T/q-history.json")"
}
for list in koto.dirs hand.sessions; do
    from dispatch || continue
    in_instance
    asked "$list can't be written"
    FULL=$list broken
    exits "$list can't be written: exit 10" 10
    untouched "$list can't be written"
    said "$list can't be written: the message names the list" "dispatch-worker.sh can't write its list $list"
    then_whole "$list can't be written"
done
for how in no-last carry-no-last carry-74; do
    from dispatch || continue
    asked "$how"
    Q_RUN=$how broken
    exits "the questions end $how: exit 10" 10
    untouched "the questions end $how"
    case "$how" in
        *74) said "the questions end $how: the message names the list" "teardown-questions.sh can't write its list questions.out" ;;
        *) said "the questions end $how: the message says so" "teardown-questions.sh ended without its last line" ;;
    esac
    then_whole "the questions end $how"
done
# koto never answers, with ten seconds left of the 170 before a launch.
if from dispatch; then
    asked "too slow a koto"
    SPENT=160 SLOW=300 broken
    exits "too slow a koto: exit 10" 10
    untouched "too slow a koto"
    said "too slow a koto: the message says that running it again is safe" "the 170 seconds a handover has before its launch were over. Nothing is lost, and running this again is safe"
    then_whole "too slow a koto"
fi
# A slow one that is done in time: the launch gets what is left of the ten
# minutes, less the 70 seconds kept for settling it.
if from dispatch; then
    asked "a slow koto"
    SPENT=100 SLOW=2 broken
    exits "a slow koto: exit 0" 0
    one_worker "a slow koto"
    SPENT=$((100 + 2 * $(grep -c . "$T/shims/opens"))) LIMIT=$(sort -n "$T/shims/waits" | tail -n 1)
    [ "$SPENT" -ge 104 ] && [ "$LIMIT" -ge 360 ] && [ $((SPENT + LIMIT + 70)) -le 600 ] && ok "a slow koto: both visits and the launch fit in ten minutes" \
        || bad "a slow koto: both visits and the launch fit in ten minutes" "$SPENT seconds were gone, and the launch may take $LIMIT"
fi
# An old worker that left no run: the search for one takes its time as well.
if from dispatch; then
    rm -rf "$HOME/.koto/sessions/$CHILD"
    SPENT=100 broken
    exits "no run left, a slow search: exit 0" 0
    one_worker "no run left, a slow search"
    LIMIT=$(sort -n "$T/shims/waits" | tail -n 1)
    [ "$LIMIT" -ge 360 ] && [ $((100 + LIMIT + 70)) -le 600 ] && ok "no run left, a slow search: it and the launch fit in ten minutes" \
        || bad "no run left, a slow search: it and the launch fit in ten minutes" "100 seconds were gone, and the launch may take $LIMIT"
fi
if from dispatch; then
    rm -rf "$HOME/.koto/sessions/$CHILD"
    SPENT=171 broken
    exits "no run left, too slow a search: exit 10" 10
    untouched "no run left, too slow a search"
    said "no run left, too slow a search: the message says that running it again is safe" "Nothing is lost, and running this again is safe"
    dispatch_new
    exits "no run left, too slow a search, run again: exit 0" 0
    one_worker "no run left, too slow a search, run again"
fi
# The request that names a stranded worker's run can't be read once.
if from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch before "koto request create *"
    eq "a request koto can't read: the old row is stranded" feat-1:stranded "$(unit_rows)"
    asked "a request koto can't read"
    MISS=$REQ broken
    exits "a request koto can't read: exit 10" 10
    eq "a request koto can't read: nobody is launched, and the row stands" "0 feat-1:stranded" "$(launches) $(unit_rows)"
    said "a request koto can't read: the message names it" "koto can't read the request $REQ"
    then_whole "a request koto can't read"
fi
# The time runs out after the row is written: the rerun goes on from there.
if from dispatch; then
    asked "no time for the launch"
    new_brief > "$T/brief.json"
    cut_dispatch before "niwa dispatch *--name*"
    SPENT=150 LATE=21 broken
    exits "no time for the launch: exit 10" 10
    said "no time for the launch: the message says that running it again is safe" "Nothing is lost, and running this again is safe"
    eq "no time for the launch: nobody is launched, and the unit stays held" "0 feat-1:stranded $NEW:dispatching" "$(launches) $(unit_rows)"
    then_whole "no time for the launch"
fi

echo "== a handover cut part way is run again, and ends with one worker =="
if q_have; then CUTS="koto decisions carry *"; else CUTS=""; fi
while IFS= read -r glob; do
    [ -n "$glob" ] || continue
    from dispatch || continue
    if q_have; then
        q_session "$T/work" peer && q_raise "$T/work" "$CHILD" session:peer "Which night should the jobs move?" "Move night" "Sunday" "Monday" \
            || bad "cut after $glob: raise the question" "$(cat "$T/q.err")"
    fi
    new_brief > "$T/brief.json"
    cut_dispatch after "$glob"
    cut_hit && ok "cut after \`$glob\`: it was cut there" || bad "cut after \`$glob\`: it was cut there" "$(cat "$T/cut/out" "$T/cut/err")"
    dispatch_new
    exits "cut after \`$glob\`: run again, exit 0" 0
    one_worker "cut after \`$glob\`"
    if q_have; then
        eq "cut after \`$glob\`: the question is carried once" "true 1" \
            "$(q_open "$T/work" "$QI") $(jq '[.entries[] | select(.entry == "carried")] | length' "$T/q-history.json")"
    fi
done <<EOF
$CUTS
koto request abandon-request $REQ *
koto request create *
niwa dispatch *--name*
EOF
# Cut once its row is written and before the launch, then sent on as failed.
if from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch before "niwa dispatch *--name*"
    cut_hit && ok "cut before the launch: it was cut there" || bad "cut before the launch: it was cut there" "$(cat "$T/cut/out" "$T/cut/err")"
    FIRST=$NEW
    eq "cut before the launch: its row reads dispatching" "feat-1:stranded $NEW:dispatching" "$(unit_rows)"
    eq "cut before the launch: failed goes to failure" failure "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "failed", topic: $t}')")"
    eq "cut before the launch: redispatch goes to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    eq "cut before the launch: it keeps its topic and the worker it takes over from" "$FIRST feat-1" "$NEW $(check .continues)"
    # As the template says, the input doesn't name the holding.
    dispatch_as_agent "$(new_brief | jq -c 'del(.continues)')"
    exits "cut before the launch: exit 0" 0
    one_worker "cut before the launch"
    grep -qF "\`$PUSHED\`" "$T/work/.niwa/dispatch-briefs/$NEW.md" && ok "cut before the launch: the brief names the last pushed head" \
        || bad "cut before the launch: the brief names the last pushed head" "$(grep -i 'held by' "$T/work/.niwa/dispatch-briefs/$NEW.md")"
fi
# The same cut, and a question on a person turns up before the rerun.
if q_have && from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch before "niwa dispatch *--name*"
    q_raise "$T/work" "$CHILD" person:owner "Which budget pays for it?" "Budget" "This year's" "Next year's" || bad "a question after the cut: raise it" "$(cat "$T/q.err")"
    dispatch_new
    exits "a question after the cut: exit 10" 10
    eq "a question after the cut: nobody is launched" 0 "$(launches)"
    said "a question after the cut: the message names it" "$QI"
    q_session "$T/work" owner-desk && q_answer "$T/work" "$QI" "Next year's" owner-desk || bad "a question after the cut: answer it" "$(cat "$T/q.err")"
    dispatch_new
    exits "a question after the cut, answered: exit 0" 0
    one_worker "a question after the cut, answered"
    grep -qF "$QI" "$T/work/.niwa/dispatch-briefs/$NEW.md" && ok "a question after the cut, answered: the brief names it" \
        || bad "a question after the cut, answered: the brief names it" "$(cat "$T/dw.err")"
fi
for n in 1 2 3 4 5 6 7; do
    from dispatch || continue
    new_brief > "$T/brief.json"
    CUT_NTH=$n cut_dispatch after "koto context add $S *"
    cut_hit || break
    dispatch_new
    exits "cut after its record write $n: run again, exit 0" 0
    one_worker "cut after its record write $n"
done
# Cut with the old holding stranded, then the old worker is removed; or cut
# after the launch, then sent on as failed.
if from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch before "koto request create *"
    eq "cut once stranded: the old row is" feat-1:stranded "$(unit_rows)"
    rm -rf "$HOME/.claude/jobs"; echo '[]' > "$T/niwa-bin/sessions.json"
    dispatch_new
    exits "cut once stranded, the old worker removed: exit 0" 0
    one_worker "cut once stranded, the old worker removed"
fi
if from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch after "niwa dispatch *--name*"
    FIRST=$NEW
    eq "cut after the launch: failed goes to failure" failure "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "failed", topic: $t}')")"
    eq "cut after the launch: redispatch goes to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    dispatch_new
    eq "cut after the launch, sent on as failed: one launch, one row, one topic" "$FIRST 1 $NEW:dispatched" "$NEW $(launches) $(unit_rows)"
fi
# The same cut, and the redispatch names the first worker again.
if from dispatch; then
    new_brief > "$T/brief.json"
    cut_dispatch after "niwa dispatch *--name*"
    FIRST=$NEW
    eq "cut after the launch, the first worker named again: paused goes back to wait" wait "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')")"
    eq "cut after the launch, the first worker named again: ... and to failure" failure "$(at --with-data '{"event":"redispatch","unit":"feat-1"}')"
    eq "cut after the launch, the first worker named again: ... and to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    dispatch_new
    exits "cut after the launch, the first worker named again: exit 10" 10
    said "cut after the launch, the first worker named again: the message names the holding" "is held by $FIRST (dispatching)"
    eq "cut after the launch, the first worker named again: ... and nobody else is launched" 1 "$(launches)"
    at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')" > /dev/null
    hand_on "cut after the launch, the named holding" "$FIRST"
    eq "cut after the launch, the named holding: one launch, one row, one topic" "$FIRST 1 $NEW:dispatched" "$NEW $(launches) $(unit_rows)"
fi
[ "$n" -gt 2 ] && ok "the run was cut at $((n - 1)) record writes or more" || bad "the run was cut at its record writes" "only $((n - 1))"

echo "== a replacement that never started =="
if from dispatch; then
    : > "$T/niwa-bin/fail"
    dispatch_new
    eq "failed launch: exit 3 or 4" yes "$(if [ "$DW_RC" = 3 ] || [ "$DW_RC" = 4 ]; then echo yes; else echo "$DW_RC: $(cat "$T/dw.err")"; fi)"
    FIRST=$NEW
    eq "failed launch: failed goes to failure" failure "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "failed", topic: $t}')")"
    rm -f "$T/niwa-bin/fail"
    eq "failed launch: redispatch goes to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    eq "failed launch: another new topic, continuing the first worker" "yes feat-1" "$([ "$NEW" != "$FIRST" ] && echo yes) $(check .continues)"
    dispatch_new
    exits "failed launch: exit 0" 0
    eq "failed launch: one launch, and one row that counts" "1 $NEW:dispatched" \
        "$(launches) $(live_body | jq -r '[.holdings[] | select(.dispatch_status != "dispatch-failed") | "\(.worker):\(.dispatch_status)"] | join(" ")')"
fi

echo "== every topic of a unit, named again =="
# named_again <label> <topic>...: a redispatch naming each of them launches
# nobody, and the message says $HELD_SAYS.
named_again() {
    local label=$1 t before
    shift
    for t in "$@"; do
        before="$(launches) $(unit_rows)"
        hand_on "$label, $t named again" "$t"
        exits "$label, $t named again: exit 10" 10
        said "$label, $t named again: the message names the holding" "$HELD_SAYS"
        eq "$label, $t named again: nobody else is launched, and the rows stand" "$before" "$(launches) $(unit_rows)"
        eq "$label, $t named again: paused goes back to wait" wait "$(at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "paused", topic: $t}')")"
    done
}
# fail_launch: the launch of this dispatch fails, and its row says so.
fail_launch() {
    : > "$T/niwa-bin/fail"
    dispatch_new
    rm -f "$T/niwa-bin/fail"
    at --with-data "$(jq -nc --arg t "$NEW" '{dispatched: "failed", topic: $t}')" > /dev/null
}
# Three replacements of feat-1 in a row; or the first one's launch fails.
for first in sent failed; do
    from wait || continue
    GONE=feat-1 LIVE=feat-1
    for n in 1 2 3; do
        l="replacement $n (the first $first)"
        eq "$l: failure" failure "$(at --with-data "$(jq -nc --arg u "$LIVE" '{event: "redispatch", unit: $u}')")"
        eq "$l: dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
        NEW=$(check .topic)
        if [ "$n $first" = "1 failed" ]; then
            fail_launch
            GONE="$GONE $NEW"
            eq "$l: dispatch after the failed launch" dispatch "$(at --with-data '{"move":"redispatch"}')"
            NEW=$(check .topic)
        fi
        dispatch_new
        exits "$l: exit 0" 0
        LIVE=$NEW
        eq "$l: one row that may have a worker" "$LIVE:dispatched" \
            "$(live_body | jq -r '[.holdings[] | select(.dispatch_status != "dispatch-failed") | "\(.worker):\(.dispatch_status)"] | join(" ")')"
        eq "$l: sent goes on to pick" pick "$(sent_on)"
        eq "$l: and hold to wait" wait "$(at --with-data '{"choice":"hold"}')"
        HELD_SAYS="is held by $LIVE (dispatched), whose worker is"
        # shellcheck disable=SC2086 # one word per topic
        named_again "$l" $GONE
        NEW=$LIVE
        second_stops
        [ "$n" = 3 ] || GONE="$GONE $LIVE"
    done
    # The last one stranded by hand, with no branch recorded: the unit goes on
    # from it, not beside it.
    (cd "$WD" && koto request abandon-request "$(live_body | jq -r --arg t "$LIVE" '.holdings[] | select(.worker == $t) | .return_path[4:] | split(":")[0]')" \
        --rationale superseded > /dev/null 2> "$T/w.err") && write_as_agent state-holding.sh --topic "$LIVE" --strand || bad "strand the last one (the first $first)" "$(cat "$T/w.err")"
    HELD_SAYS="then choose redispatch for $LIVE: its new worker is told to go on from what it left, since the record holds no branch of it"
    # shellcheck disable=SC2086
    named_again "the last one stranded (the first $first)" $GONE
    hand_on "the last one stranded, and named itself (the first $first)" "$LIVE"
    exits "the last one stranded, and named itself (the first $first): exit 0" 0
done
# strand_first: feat-1, stranded before any redispatch of its unit. Its
# branch, feat/first, is on no remote here.
strand_first() {
    from wait || return 1
    (cd "$WD" && koto request abandon-request "$REQ" --rationale superseded > /dev/null 2> "$T/w.err") \
        && write_as_agent state-holding.sh --topic feat-1 --strand || bad "strand feat-1" "$(cat "$T/w.err")"
}
if strand_first; then
    HELD_SAYS="then choose redispatch for feat-1: its new worker is told to go on from its branch feat/first"
    named_again "a stranded holding" fresh-1
    hand_on "a stranded holding, the way on" feat-1
    exits "a stranded holding, the way on: exit 0" 0
    one_worker "a stranded holding, the way on"
    eq "a stranded holding, the way on: the brief names its branch" 1 "$(grep -c '`feat/first`' "$T/work/.niwa/dispatch-briefs/$NEW.md")"
fi
# As before dispatch_check gave new topics: a topic of the coordinator's own,
# and the input names the stranded holding.
if strand_first; then
    eq "already stranded, taken over by hand: failure" failure "$(at --with-data '{"event":"redispatch","unit":"fresh-1"}')"
    eq "already stranded, taken over by hand: dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    dispatch_as_agent "$(new_brief | jq -c '.continues = "feat-1"')"
    exits "already stranded, taken over by hand: exit 0" 0
    one_worker "already stranded, taken over by hand"
fi

echo "== a /deliver worker whose run names another instance can't open =="
# The shipped opener makes both runs here: the old worker's, in $T/work, and
# the new one's, in an instance of its own.
open_deliver() { # open_deliver <dir> <request>
    local a
    a=$(bash "$REPO_ROOT/scripts/koto-open.sh" --alloc-dir) || return 1
    jq -n --arg l "--koto-leg=$2:deliver" '["first", $l]' > "$a/tokens.json"
    (cd "$1" && bash "$REPO_ROOT/skills/deliver/scripts/deliver-open.sh" "$a/tokens.json" > "$T/do.out" 2> "$T/do.err")
}
dispatch_deliver() { dispatch_as_agent "$(new_brief | jq -c '.entry_point = "deliver" | .entry_args = ["first"]')"; }
mkdir -p "$T/new"
git -C "$T/new" init -q -b main && git -C "$T/new" remote add origin https://github.com/acme/widgets.git \
    && git -C "$T/new" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m start
if from wait; then
    REQ=$(koto request create --role deliver --template deliver.md --inputs '{"TOPIC":"first"}' \
        --requested-by "$S" --coordinator-of-record coordinate-feat-1 | jq -r .request_id)
    open_deliver "$T/work" "$REQ" || bad "deliver: open the old run" "$(cat "$T/do.err")"
    # The first run of this case's holding ended with its leg; only deliver's is left.
    (cd "$T/work" && koto cancel "$CHILD" > /dev/null 2>&1)
    old_row "leg $REQ:deliver" | jq -c '.entry_point = "deliver"' > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || bad "deliver: write the row" "$(cat "$T/w.err")"
    keep_leg "$REQ" deliver
    deliver_leg() { koto request get "$REQ" | jq -r '(.request // .) | "\(.request_state) \(.legs.deliver.abandoned_rationale)"'; }
    eq "deliver: the redispatch tick reaches failure" failure "$(at --with-data '{"event":"redispatch","unit":"feat-1"}')"
    eq "deliver: move: redispatch reaches dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    if q_have; then
        q_session "$T/work" peer && q_raise "$T/work" deliver-first session:peer "Which night should the jobs move?" "Move night" "Sunday" "Monday" \
            || bad "deliver: raise a question" "$(cat "$T/q.err")"
        q_open "$T/work" "$QI" > /dev/null; cp "$T/q-history.json" "$T/q-before.json"
    fi
    open_deliver "$T/new" "$REQ"
    eq "deliver: koto refuses the live run to another instance" 1 "$(grep -c '^refused=origin_mismatch' "$T/do.out")"
    dispatch_deliver
    exits "deliver, a live run: exit 10" 10
    eq "deliver, a live run: nothing changed" "0 feat-1:dispatched open null" "$(launches) $(unit_rows) $(deliver_leg)"
    said "deliver, a live run: the message names it" "its live runs: deliver-first."
    said "deliver, a live run: ... and sends ending it to the reviewer" "Ending a run you didn't open is for your reviewer to decide: put that need to them"
    case "$(cat "$T/dw.err")" in *"koto cancel"*) bad "deliver, a live run: no command that ends it" "$(cat "$T/dw.err")" ;; *) ok "deliver, a live run: no command that ends it" ;; esac
    eq "deliver, a live run: the record says so" 1 "$(entries | grep -c '^nobody was launched: .*its live runs: deliver-first')"
    if q_have; then
        said "deliver, a live run: the message names the question" "its open questions: $QI."
        q_open "$T/work" "$QI" > /dev/null
        cmp -s "$T/q-before.json" "$T/q-history.json" && ok "deliver, a live run: the question didn't move" \
            || bad "deliver, a live run: the question didn't move" "$(cat "$T/q-history.json")"
    fi
    # No session of it here: the way on goes past this check, so it names them.
    rm -rf "$HOME/.claude/jobs"
    dispatch_deliver
    exits "deliver, a live run, no session found: exit 10" 10
    said "deliver, a live run, no session found: the message names the run too" "stand: its live runs: deliver-first."
    said "deliver, a live run, no session found: ... and still says to stop it there first" "Stop it there first."
    job stopped
    # The reviewer has the run ended.
    koto cancel deliver-first > /dev/null 2> "$T/w.err" || bad "deliver: end the old run" "$(cat "$T/w.err")"
    if q_have; then
        dispatch_deliver
        exits "deliver, an open question: exit 10" 10
        eq "deliver, an open question: nobody is launched, and the old row stands" "0 feat-1:dispatched" "$(launches) $(unit_rows)"
        said "deliver, an open question: the message names only that" "stand: its open questions: $QI."
        koto request create --role deliver --template deliver.md --inputs '{"TOPIC":"first"}' \
            --requested-by "$S" --coordinator-of-record coordinate-feat-1 > "$T/try.json"
        open_deliver "$T/new" "$(jq -r .request_id "$T/try.json")"
        eq "deliver: koto refuses the ended run's name while its question is open" 1 "$(grep -c '^refused=holds_question' "$T/do.out")"
        (cd "$T/work" && "$SHIRABE_BIN" question settle "$QI" --in peer --chosen Sunday --reason "the quieter night" > "$T/q-settle.json" 2> "$T/q.err") \
            || bad "deliver: settle the question" "$(cat "$T/q.err")"
    fi
    dispatch_deliver
    exits "deliver, none left: exit 0" 0
    eq "deliver, none left: one launch, one row for the unit" "1 $NEW:dispatched" "$(launches) $(unit_rows)"
    RP=$(live_body | jq -r --arg t "$NEW" '.holdings[] | select(.worker == $t) | .return_path')
    RP=${RP#leg }
    open_deliver "$T/new" "${RP%%:*}"
    eq "deliver, none left: the new worker opens its run in its own instance" 1 "$(grep -c '^session=deliver-first$' "$T/do.out")"
fi

echo "== a worker on the message path =="
on_message() { # the saved run's holding moved to the message path
    live_body | jq -c '.holdings[] | select(.worker == "feat-1") | .return_path = "message"' > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json" || bad "message: move the row" "$(cat "$T/w.err")"
}
if from wait; then
    on_message
    hand_on message
    eq "message: its topic stays, and dispatch-worker.sh says already-dispatched" "0 feat-1 1" "$DW_RC $NEW $(grep -c '^already-dispatched' "$T/dw.out")"
    said "message: ... and that nobody was launched" "nobody was launched"
    eq "message: nobody is" 0 "$(launches)"
    eq "message: paused goes back to wait" wait "$(at --with-data '{"dispatched":"paused","topic":"feat-1"}')"
    eq "message: the record shows no dispatch, and an entry that says so" "0 1" "$(sent_logged feat-1) $(entries | grep -c '^nobody was launched: feat-1 ')"
    # Its first dispatch still owes a step: that's done, and the answer is the same.
    jq -nc --arg n "$OLD_SESSION" '{owed: true, return_path: "message", name: $n, harness_id: "", dispatch_id: "", launched: false, opened_at: "", roadmap: "", document: null}' > "$T/owed.json"
    (cd "$WD" && koto context add "$S" coord/dispatch_owed/feat-1.json --from-file "$T/owed.json" > /dev/null)
    hand_on "message, a step owed"
    eq "message, a step owed: already-dispatched, and nobody is launched" "0 1 0" "$DW_RC $(grep -c '^already-dispatched' "$T/dw.out") $(launches)"
    said "message, a step owed: it says nobody was launched, and what to submit" "Submit dispatched: paused"
    eq "message, a step owed: paused goes back to wait" wait "$(at --with-data '{"dispatched":"paused","topic":"feat-1"}')"
    write_as_agent state-holding.sh --topic feat-1 --strand || bad "message: strand it" "$(cat "$T/w.err")"
    hand_on "message, stranded"
    eq "message, stranded: one launch, one row for the unit" "1 $NEW:dispatched" "$(launches) $(unit_rows)"
    eq "message, stranded: the brief names the branch" 1 "$(grep -c '`feat/first`' "$T/work/.niwa/dispatch-briefs/$NEW.md")"
fi

echo "== a run opened before the plugin changed =="
# koto keeps the template a run was opened from, and the run's scripts are the
# plugin's as it is now. STOPPED_WORKER_OLD_PLUGIN names a copy of an earlier
# version of this repository to open from; without it the earlier plugin is
# this one with other texts in its template and a check that answers as the
# earlier one did: the topic the redispatch named, whatever its row says.
plugin_is() { rm -f "$T/plugin" && ln -s "$1" "$T/plugin"; }
OLD=${STOPPED_WORKER_OLD_PLUGIN:-$T/old-plugin}
if [ -z "${STOPPED_WORKER_OLD_PLUGIN:-}" ]; then
    mkdir -p "$OLD"
    (cd "$REPO_ROOT" && tar -cf - .claude-plugin references scripts skills) | (cd "$OLD" && tar -xf -)
    sed 's/new topic/other topic/g' "$TPL" > "$T/tpl.md" && mv "$T/tpl.md" "$OLD/skills/coordinate/koto-templates/coordinate.md"
    mv "$OLD/skills/coordinate/scripts/deferral-check.sh" "$OLD/skills/coordinate/scripts/check-as-now.sh"
    cat > "$OLD/skills/coordinate/scripts/deferral-check.sh" <<'EOF'
#!/usr/bin/env bash
out=$(bash "$(dirname "$0")/check-as-now.sh" "$@") || exit $?
case "$out" in "ok feat-1-"*) ;; *) printf '%s\n' "$out"; exit 0 ;; esac
f=$(mktemp) || exit 2
koto context get "$2" coord/dispatch_check.json | jq -c 'del(.continues, .held) | .topic = "feat-1" | .reason = ""' > "$f" \
    && koto context add "$2" coord/dispatch_check.json --from-file "$f" > /dev/null || exit 2
rm -f "$f"
exec bash "$(dirname "$0")/coord-log.sh" seal --session "$2" --state dispatch_check --token "ok feat-1"
EOF
    chmod +x "$OLD/skills/coordinate/scripts/deferral-check.sh"
fi
OLD=$(cd "$OLD" && pwd -P)
rm -rf "$HOME/.claude/jobs"; job stopped
plugin_is "$OLD"
if stopped_run oldtext; then
    eq "opened before: it runs on another template than this plugin's" yes \
        "$(cmp -s "$OLD/skills/coordinate/koto-templates/coordinate.md" "$REPO_ROOT/skills/coordinate/koto-templates/coordinate.md" || echo yes)"
    eq "opened before: it stands at failure" failure "$(at --with-data '{"event":"redispatch","unit":"feat-1"}')"
    # Saved and loaded under the plugin as it is now: that is what changes.
    plugin_is "$REPO_ROOT"; snap_save oldfailure; plugin_is "$OLD"
    eq "opened before: ... and goes to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    plugin_is "$REPO_ROOT"; snap_save olddispatch
    if from oldfailure; then
        eq "standing at failure: move: redispatch reaches dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
        # What an agent that reads only the earlier texts does: the topic it
        # has always given.
        NEW=feat-1
        dispatch_as_agent "$(brief feat-1 "Feature 1: first" work-on 101 executing)"
        eq "standing at failure: the old topic is refused" "2 0" "$DW_RC $(launches)"
        said "standing at failure: ... with the topic it is now, and why" "clear to dispatch under the new topic feat-1-2, not feat-1: its worker was launched"
        NEW=feat-1-2
        dispatch_as_agent "$(brief feat-1-2 "Feature 1: first" work-on 101 executing)"
        eq "standing at failure: that topic goes out, continues filled in" 0 "$DW_RC"
        one_worker "standing at failure"
        eq "standing at failure: sent is recorded, and the run goes on to pick" pick "$(sent_on)"
    fi
    if from olddispatch; then
        eq "standing at dispatch: the check that let it through kept the old topic" feat-1 "$NEW"
        dispatch_as_agent "$(brief feat-1 "Feature 1: first" work-on 101 executing)"
        eq "standing at dispatch: nobody is launched, exit 3" "3 0" "$DW_RC $(launches)"
        said "standing at dispatch: the message names the way on" "Submit dispatched: failed, then choose redispatch for feat-1 again"
        eq "standing at dispatch: failed goes to failure" failure "$(at --with-data '{"dispatched":"failed","topic":"feat-1"}')"
        eq "standing at dispatch: redispatch goes to dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
        NEW=$(check .topic)
        [ "$NEW" != feat-1 ] && ok "standing at dispatch: under a new topic now" || bad "standing at dispatch: under a new topic now" "$NEW"
        dispatch_new
        exits "standing at dispatch: exit 0" 0
        one_worker "standing at dispatch"
        eq "standing at dispatch: sent is recorded, and the run goes on to pick" pick "$(sent_on)"
    fi
else
    bad "opened before: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2> /dev/null)"
fi
plugin_is "$REPO_ROOT"

echo
echo "stopped-worker_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
