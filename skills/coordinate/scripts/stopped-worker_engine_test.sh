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
    dispatch*) shift; t=; while [ \$# -gt 0 ]; do [ "\$1" = --name ] && t=\$2; shift; done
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
        values: [go]
        required: true
    transitions:
      - target: done
        when:
          finish: go
  done:
    terminal: true
---
## building
Stand-in.

## done
Stand-in.
EOF

PUSHED=1111111111111111111111111111111111111111
JOB=0a1b2c3d
OLD_SESSION=feat_1-1a2b3c4d

# job <state>: the Claude job of feat-1's worker on this machine.
job() {
    mkdir -p "$HOME/.claude/jobs/$JOB"
    jq -n --arg n "$OLD_SESSION" --arg s "$1" '{name: $n, state: $s}' > "$HOME/.claude/jobs/$JOB/state.json"
}

# stopped_run <name>: a run at wait whose one holding, feat-1 on Feature 1, is
# dispatched on a request leg its worker's run is bound to; the row keeps the
# branch and the last pushed head, and the worker's identity is kept beside
# it. niwa still lists the worker's instance. Sets REQ and CHILD.
stopped_run() {
    REQ=$(koto request create --role work-on --template work-on.md --inputs '{"ISSUE_NUMBER":"101"}' \
        --requested-by coord --coordinator-of-record coordinate-feat-1 | jq -r .request_id)
    CHILD="acme_widgets_issue_101_$1"
    (cd "$T/work" && koto init "$CHILD" --template "$T/tpl/work-on.md" --var ISSUE_NUMBER=101 \
        --koto-leg "$REQ:work-on" > /dev/null 2> "$T/child.err") || { cat "$T/child.err" >&2; return 1; }
    jq -nc --arg n "$OLD_SESSION" '[{name: ("w+" + $n), path: "/w", session_name: $n}]' > "$T/niwa-bin/sessions.json"
    : > "$T/niwa-bin/launches"
    to_pick "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(holding feat-1 "$(jq -nc --arg r "leg $REQ:work-on" --arg p "$PUSHED" \
        '{unit: "Feature 1", entry_point: "work-on", return_path: $r, branch: "feat/first", verified_head: $p, pull_request: ""}')")" '.holdings = [$h]')" || return 1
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
hand_on() {
    eq "$1: the redispatch tick reaches failure" failure "$(at --with-data '{"event":"redispatch","unit":"feat-1"}')"
    eq "$1: move: redispatch reaches dispatch" dispatch "$(at --with-data '{"move":"redispatch"}')"
    NEW=$(check .topic)
    dispatch_new
}
dispatch_new() {
    dispatch_as_agent "$(brief "$NEW" "Feature 1: first" work-on 101 executing | jq -c --arg c "$(check '.continues // empty')" 'if $c == "" then . else .continues = $c end')"
}

echo "== a stopped worker's unit is handed to one new worker =="
job stopped
if stopped_run handon; then
    hand_on handon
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
else
    bad "handon: reach wait" "$(cat "$T/open.err" "$T/tick.err" 2> /dev/null)"
fi

echo
echo "stopped-worker_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
