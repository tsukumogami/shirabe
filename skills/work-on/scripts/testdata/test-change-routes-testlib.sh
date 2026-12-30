# shellcheck shell=bash
# test-change-routes-testlib.sh -- what test-change-routes_test.sh and
# late-test-rounds-routes_test.sh share: the walkthrough repository, the gh
# stand-in, and the walk of a session through the shipped work-on.md. Each
# sources it with PLUGIN_ROOT, TEMPLATE, WORKDIR, pass and fail set, before it
# changes folder.

export HOME="$WORKDIR/home"
mkdir -p "$HOME"
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
# koto validates a variable value against ^[a-zA-Z0-9._/:@+ \-]*$; a checkout
# under a directory outside it is reached through a symlink.
case "$PLUGIN_ROOT" in
    *[!a-zA-Z0-9._/:@+\ -]*)
        ln -s "$PLUGIN_ROOT" "$WORKDIR/plugin"
        PLUGIN_ROOT="$WORKDIR/plugin"
        ;;
esac
TC="$PLUGIN_ROOT/skills/work-on/scripts/test-change.sh"
FK="$PLUGIN_ROOT/skills/work-on/scripts/fix-kind.sh"
RF="$PLUGIN_ROOT/skills/work-on/scripts/red-first.sh"
RL="$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh"
PS="$PLUGIN_ROOT/skills/work-on/scripts/panel-scope.sh"
. "$PLUGIN_ROOT/scripts/lib/panel-round-testlib.sh"

# gh: `issue view <n> ... --json ...` prints <issues>/<n>.json. The directory
# is written into the stand-in, since koto passes a gate or action command only
# an allowlisted environment.
GH_ISSUES="$WORKDIR/issues"
mkdir -p "$WORKDIR/bin" "$GH_ISSUES"
# take_issue's claim read (`gh api ...`) goes to the shared stand-in, which
# answers with an issue the login `me` already holds, so the walk takes it
# with no write.
. "$PLUGIN_ROOT/scripts/lib/gh-issue-testlib.sh"
# red-first.sh starts nothing on a busy machine: a limit no load reaches, and
# a lock of this suite's own.
export SHIRABE_SUITE_LOAD_LIMIT=100000 XDG_STATE_HOME="$WORKDIR/state"
_path=$PATH
gh_issue_stand_in "$WORKDIR/claimgh"
PATH=$_path
{
    echo '#!/usr/bin/env bash'
    printf 'PR="%s/pr"\n' "$WORKDIR"
    # The branch's pull request, acme/widgets#7, from $WORKDIR/pr/checks,
    # $WORKDIR/pr/head and $WORKDIR/pr/state; a missing file is a read that fails. checks-newest.sh
    # also reads its URL with its head, and when it was marked ready (never). A
    # read of another pull request is refused.
    cat <<'GH'
args="$*"
refuse() { echo "gh stand-in: refused, $1: $args" >&2; exit 1; }
case "$1 $2" in
    "pr checks"|"pr view") case "${3:-}" in -*) ;; *) refuse "not the branch's pull request" ;; esac ;;
esac
case "$args" in
    "pr checks "*) cat "$PR/checks"; exit ;;
    "pr view --json url,headRefOid --jq "*) head=$(cat "$PR/head") || exit 1; printf 'https://github.com/acme/widgets/pull/7\t%s\n' "$head"; exit ;;
    "pr view --json headRefOid --jq .headRefOid") cat "$PR/head"; exit ;;
    "pr view --json state --jq .state") cat "$PR/state"; exit ;;
    "pr view "*) refuse "unknown fields" ;;
    "api graphql "*READY_FOR_REVIEW_EVENT*)
        case "$args" in "api graphql --include -f owner=acme -f name=widgets -F pr=7 "*" --hostname github.com") ;; *) refuse "not pull request 7 of acme/widgets" ;; esac
        printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n' "$(jq -nr 'now | strftime("%a, %d %b %Y %H:%M:%S GMT")')"
        echo '{"data": {"repository": {"pullRequest": {"state": "OPEN", "isDraft": false, "mergeable": "MERGEABLE", "updatedAt": "2020-01-01T00:00:00Z", "timelineItems": {"nodes": []}}}}}'
        exit ;;
esac
GH
    printf '[ "$1" = api ] && exec "%s/gh" "$@"\n' "$WORKDIR/claimgh"
    echo '[ "$1 $2" = "issue view" ] || { echo "gh stand-in: unsupported $*" >&2; exit 1; }'
    printf 'f="%s/$3.json"\n' "$GH_ISSUES"
    echo '[ -f "$f" ] || { echo "gh stand-in: no issue $3" >&2; exit 1; }'
    echo 'cat "$f"'
} > "$WORKDIR/bin/gh"
chmod +x "$WORKDIR/bin/gh"
# The pull request is open unless a case says otherwise.
mkdir -p "$WORKDIR/pr"
echo OPEN > "$WORKDIR/pr/state"
export PATH="$WORKDIR/bin:$PATH"

jq -n --arg b "Running \`./greet.sh ''\` prints \`Hello, !\` instead of \`error: name required\`." \
    '{body: $b, labels: [{name: "bug"}]}' > "$GH_ISSUES/1.json"
jq -n '{body: "Drop the exclamation mark: ./greet.sh World should print Hello, World. Update the expected value in tests/greet_test.sh to match.", labels: []}' > "$GH_ISSUES/2.json"
jq -n '{body: "Add a test for a second name.", labels: []}' > "$GH_ISSUES/3.json"

# test_change_repo: the walkthrough repository in $WORKDIR/repo, which becomes
# the current folder. tests/run.sh adds a line to $WORKDIR/suite-runs each time
# it starts, so a case can show that no suite was started.
test_change_repo() {
REPO="$WORKDIR/repo"
mkdir -p "$REPO/tests" "$REPO/.claude/shirabe-extensions"
cd "$REPO" || return 1
git init -q -b main .
cat > greet.sh <<'EOF'
#!/bin/sh
echo "Hello, $1!"
EOF
cat > tests/run.sh <<EOF
#!/bin/sh
echo run >> "$WORKDIR/suite-runs"
EOF
cat >> tests/run.sh <<'EOF'
# Runs every tests/*_test.sh; non-zero when any fails.
rc=0
for t in tests/*_test.sh; do
    [ -e "$t" ] || continue
    sh "$t" || rc=1
done
exit $rc
EOF
cat > tests/greet_test.sh <<'EOF'
#!/bin/sh
out=$(./greet.sh World)
[ "$out" = "Hello, World!" ] || { echo "expected Hello, World! got $out"; exit 1; }
EOF
printf '# greet\n\n## Repo Visibility: Private\n' > CLAUDE.md
printf '%s\n' '{"schema":"shirabe-verification-map/v1","commands":{"tests":{"run":["sh","tests/run.sh"]}},"entries":[],"default":["tests"]}' \
    > .claude/shirabe-extensions/verification-map.json
chmod +x greet.sh tests/run.sh tests/greet_test.sh
git add -A
git commit -q -m init
}

RESP=""
STATE=""
tick() {
    if [ -n "${2:-}" ]; then
        case "$2" in
            @*) EVIDENCE=${2#@} ;;
            *) EVIDENCE="$WORKDIR/evidence.json"; printf '%s' "$2" > "$EVIDENCE" ;;
        esac
        RESP=$(koto next "$1" --with-data @"$EVIDENCE" --no-cleanup 2>/dev/null)
    else
        RESP=$(koto next "$1" --no-cleanup 2>/dev/null)
    fi
    STATE=$(koto status "$1" 2>/dev/null | jq -r '.current_state // empty')
}
slog() { printf '%s' "$HOME/.koto/sessions/$1/koto-$1.state.jsonl"; }
visits() {
    jq -s --arg st "$2" '[.[] | select(.type == "transitioned" and .payload.to == $st)] | length' "$(slog "$1")" 2>/dev/null
}
# expect_state <label> <state>: a run that ended instead has its reason named.
expect_state() {
    local why=""
    [ "$STATE" = "$2" ] && { pass "$1: at $2"; return; }
    [ "$STATE" != done_blocked ] || why=", ended with [$(koto context get "$S" failure_reason 2>/dev/null)]"
    fail "$1: at [$STATE], expected $2$why"
}
gate_stdout() {
    printf '%s' "$RESP" | jq -r --arg g "$1" '.blocking_conditions[]? | select(.name == $g) | .failure.captured.stdout // ""'
}
ledger() { koto context get "$1" test_change_ledger.jsonl 2>/dev/null; }

# walk_to_implementation <session> <issue> <level> [<more init vars>...]: a
# branch off main and a session through fix_determination to implementation
# (a change) or reproduce (a fix), where the level is raised to <level>
# (review_level_check sets it from the facts, and keeps a raise).
walk() {
    local s=$1 n=$2 level=$3
    shift 3
    git checkout -q "${WALK_FROM:-main}"
    git checkout -q -b "case-$s"
    koto init "$s" --template "$TEMPLATE" --var ARTIFACT_PREFIX="issue_$n" --var ISSUE_NUMBER="$n" \
        --var PLUGIN_ROOT="$PLUGIN_ROOT" "$@" >/dev/null 2>"$WORKDIR/init.err" \
        || { fail "$s: koto init failed: $(cat "$WORKDIR/init.err")"; return 1; }
    tick "$s" "{\"mode\":\"issue_backed\",\"issue_number\":\"$n\"}"
    tick "$s" '{"status":"override"}'
    tick "$s" '{"status":"override"}'
    printf '# Issue %s\n\n## Acceptance Criteria\n\n- [ ] greet prints the greeting the issue asks for\n' "$n" | koto context add "$s" context.md >/dev/null 2>&1
    printf 'plan\n' | koto context add "$s" plan.md >/dev/null 2>&1
    # The plan_ready tick runs through fix_determination and leaves it: its
    # kind_route gate routes on the kind the action has just recorded.
    tick "$s" '{"plan_outcome":"plan_ready"}'
    [ "$(visits "$s" fix_determination)" = 1 ] || { fail "$s: fix_determination entered [$(visits "$s" fix_determination)] times"; return 1; }
    case "$STATE" in implementation|reproduce) ;; *) fail "$s: at [$STATE], not past fix_determination"; return 1 ;; esac
    "$RL" set "$s" "$level" >/dev/null 2>"$WORKDIR/set.err" || { fail "$s: review-level.sh set failed: $(cat "$WORKDIR/set.err")"; return 1; }
    return 0
}

# stub_gate <template> <copy> <state> <gate> <exit>: the template with that one
# gate answering <exit>, written to <copy>. koto takes a session only under the
# file name it was opened with, so a copy is named work-on.md too.
stub_gate() {
    mkdir -p "$(dirname "$2")"
    awk -v state="$3:" -v gate="$4:" -v rc="$5" '
        /^  [a-z_]+:$/ { st = $1; g = "" }
        /^      [a-z_]+:$/ { g = $1 }
        st == state && g == gate && /^        command:/ { print "        command: \"exit " rc "\""; n++; next }
        { print }
        END { exit n != 1 }' "$1" > "$2" || fail "$1 has no one gate $4 at $3 to stub"
}

settle_verification() {
    local i=0
    # A local run holds at verification_ready until the go (shirabe#2485).
    [ "$STATE" = verification_ready ] && tick "$1" '{"verification_go":"go"}'
    while [ "$STATE" = verification ] && [ "$i" -lt 12 ]; do
        tick "$1"
        i=$((i + 1))
    done
}

drop_mark() {
    printf '#!/bin/sh\necho "Hello, $1"\n' > greet.sh
    sed -i.bak 's/Hello, World!/Hello, World/g' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
}

# record_round <session> <panel> <round JSON>: records a round, each entry
# given the run its decision in <panel>_scope.json names.
record_round() {
    printf '%s\n' "$3" > "$WORKDIR/round.json"
    panel_round_runs "$1" "$2" "$WORKDIR/round.json"
    "$PS" --record "$2" "$1" "$WORKDIR/round.json" 2>"$WORKDIR/record.err" \
        || fail "$1: panel-scope.sh --record $2 failed: $(cat "$WORKDIR/record.err")"
}
JUDGED='"test_edits":[{"path":"tests/greet_test.sh","judgment":"corrects"}]'

# extract_state <name>: the state's block from the template's frontmatter.
extract_state() {
    awk -v want="  $1:" '
        $0 == want { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^---$/ { exit }
        found { print }
    ' "$TEMPLATE"
}
# stub_block <block> <gate=exit>...: the named gates' commands replaced.
stub_block() {
    local block="$1"; shift
    printf '%s\n' "$block" | awk -v stubs="$*" '
        BEGIN { n = split(stubs, a, " "); for (i = 1; i <= n; i++) { split(a[i], kv, "="); ex[kv[1]] = kv[2] } }
        /^      [a-z_]+:$/ { gate = $1; sub(/:$/, "", gate) }
        /^        command:/ { if (gate in ex) { print "        command: \"exit " ex[gate] "\""; next } }
        # The rule-distance probe gates pass, as they do for a run in no arm;
        # probe_test.sh and probe-routes_test.sh exercise them.
        /^        command:/ { if (gate == "probe_ack" || gate == "probe_value_absent") { print "        command: \"exit 0\""; next } }
        { print }'
}
# fixture <file> <first-state> <blocks> <stub terminals...>
fixture() {
    local f=$1 first=$2 blocks=$3 t
    shift 3
    {
        printf '%s\n' '---' 'name: test-change-fixture' 'version: "1.0"' \
            'description: The shipped counting blocks after a passing check.' 'initial_state: start' \
            'variables:' \
            '  PLUGIN_ROOT:' '    description: plugin root' '    required: false' \
            '  SHARED_BRANCH:' '    description: shared branch' '    required: false' \
            '  VERIFICATION:' '    description: verification' '    required: false' \
            '    default: auto' '    values: [auto, local, hosted-ci]' \
            'states:' '  start:' '    transitions:' "      - target: $first"
        printf '%s\n' "$blocks"
        printf '%s\n' '  cascade_entry:' '    transitions:' '      - target: done'
        for t in "$@"; do printf '%s\n' "  $t:" '    terminal: true'; done
        printf '%s\n' '  release_issue:' '    transitions:' '      - target: done_blocked'
        printf '%s\n' '  done:' '    terminal: true' '  done_blocked:' '    terminal: true' '    failure: true' \
            '    accepts:' '      failure_reason:' '        type: string' '---' '' '## start' '' 'Start.'
        for t in $(printf '%s\n' "$blocks" | awk '/^  [a-z_]+:$/ { sub(/:$/, ""); print $1 }') cascade_entry "$@" done release_issue done_blocked; do
            printf '%s\n' '' "## $t" '' 'Stub.'
        done
    } > "$f"
    # The cut-out states name unit_ended: its shipped declarations.
    unit_ended_fixture "$TEMPLATE" "$f"
}
# fixture_session <session> <template>: a session on the current branch with
# impl_base, the rules copy and a change determination, and the ledger's header.
fixture_session() {
    koto init "$1" --template "$2" --var PLUGIN_ROOT="$PLUGIN_ROOT" --var VERIFICATION=local >"$WORKDIR/init.err" 2>&1 \
        || { fail "$1: koto init failed: $(cat "$WORKDIR/init.err")"; return 1; }
    git rev-parse HEAD | koto context add "$1" impl_base >/dev/null 2>&1
    koto context add "$1" review_level_rules.tsv < "$PLUGIN_ROOT/skills/work-on/references/review-level-rules.tsv" >/dev/null 2>&1
    printf '{"ts":"t","event":"determine","kind":"change","source":"none"}\n' | koto context add "$1" fix_kind.jsonl >/dev/null 2>&1
    "$TC" init "$1" >/dev/null 2>"$WORKDIR/tcinit.err" || { fail "$1: test-change.sh init failed: $(cat "$WORKDIR/tcinit.err")"; return 1; }
}
