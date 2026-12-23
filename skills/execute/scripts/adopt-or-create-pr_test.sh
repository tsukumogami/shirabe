#!/usr/bin/env bash
# adopt-or-create-pr_test.sh — orchestrator_setup's home-PR step, and the write
# set it runs against
# Part of the execute skill
#
# Two scripts that run before any child is spawned:
#
#   adopt-or-create-pr.sh  finds the owned PR on a branch, opens one only on the
#                          create path (writing it to the fleet's record), and
#                          records home_pr from held/held-own.sh's output
#                          (never from anything the agent says);
#   record-write-set.sh    fixes the run's write set, `repos`, at start.
#
# A `gh` stub serves per-case fixtures (a numbered file answers the Nth call,
# which is how "no PR, then the PR just created" is served) and logs every call;
# a `koto` stub keeps context in a directory, the fleet's record included
# (session fleet-<id>). Every case runs with SHIRABE_HELD_PR=off unless it sets
# HELD. No network, no engine.
#
# Usage: adopt-or-create-pr_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ADOPT="$SCRIPT_DIR/adopt-or-create-pr.sh"
WRITESET="$SCRIPT_DIR/record-write-set.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/adopt-or-create-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
S=execute-topic
URL="https://github.com/o/r/pull/7"

cat > "$BIN/koto" <<'STUB'
#!/usr/bin/env bash
store="${KOTO_STORE:?}"
printf '%s\n' "$*" >> "$store/koto.log"
case "$1" in
    status) [ -d "$store/ctx/$2" ] || exit 2; exit 0 ;;
    init) [ -d "$store/ctx/$2" ] && exit 1; mkdir -p "$store/ctx/$2"; exit 0 ;;
esac
d="$store/ctx/$3"
mkdir -p "$d"
case "$1 $2" in
    "context add") mkdir -p "$(dirname "$d/$4")"; cat > "$d/$4" ;;
    "context get") [ -f "$d/$4" ] || exit 3; cat "$d/$4" ;;
    "context exists") [ -f "$d/$4" ] ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p="$5"
        (cd "$d" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' | LC_ALL=C sort | jq -R . | jq -sc . ;;
    *) exit 9 ;;
esac
STUB
chmod +x "$BIN/koto"

cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >> "$fix/gh.log"
key=unknown
case "$1 ${2:-}" in
    "api user") key=user ;;
    "api repos/"*) key=repo ;;
    "pr list") key=list ;;
    "pr create") key=create
        # Keep what the PR would be opened with: the --body-file's content.
        while [ $# -gt 0 ]; do
            [ "$1" = "--body-file" ] && cp "$2" "$fix/created-body"
            shift
        done ;;
    "pr edit") key=edit ;;
    "repo view") key=repoview ;;
esac
n=0; [ -f "$fix/$key.count" ] && n=$(cat "$fix/$key.count"); n=$((n + 1)); echo "$n" > "$fix/$key.count"
out="$fix/$key.out"; [ -f "$fix/$key.out.$n" ] && out="$fix/$key.out.$n"
rcf="$fix/$key.rc"; [ -f "$fix/$key.rc.$n" ] && rcf="$fix/$key.rc.$n"
[ -f "$out" ] || [ -f "$rcf" ] || { echo "gh stub: no fixture for [$key]" >&2; exit 1; }
[ -f "$out" ] && cat "$out"
rc=0; [ -f "$rcf" ] && rc=$(cat "$rcf")
exit "$rc"
STUB
chmod +x "$BIN/gh"

owned() { # owned <number> [jq edit] — one PR object on impl/topic
    jq -nc --arg n "$1" '{number: ($n | tonumber), url: ("https://github.com/o/r/pull/" + $n), state: "OPEN",
        isCrossRepository: false, author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}' \
        | jq -c "${2:-.}"
}

new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE/ctx/$S"
    : > "$CASE/gh.log"; : > "$CASE/koto.log"
    echo '{"login":"octo"}' > "$CASE/user.out"
    echo '{"default_branch":"main"}' > "$CASE/repo.out"
    echo '[]' > "$CASE/list.out"
    echo "$URL" > "$CASE/create.out"
    # The fleet id, as execute-open.sh leaves it at the session's birth;
    # adopt-or-create-pr.sh only reads it, through held-own and held-record.
    printf '%s' "$FLEET" > "$CASE/ctx/$S/fleet_id"
    HELD=off
}
FLEET=00112233445566778899aabbccddeeff
ctx() { cat "$CASE/ctx/$S/$1" 2>/dev/null; }
entry() { cat "$CASE/ctx/fleet-$FLEET/held/o/r/$1.json" 2>/dev/null; }
rec() { # rec <number> [branch]: the fleet's record lists the PR
    mkdir -p "$CASE/ctx/fleet-$FLEET/held/o/r"
    jq -nc --arg b "${2:-impl/topic}" --argjson n "$1" \
        '{branch: $b, issue: null, number: $n, plan: null, repo: "o/r", state: "held"}' \
        > "$CASE/ctx/fleet-$FLEET/held/o/r/$1.json"
}

# Exit 6 is the one answer that releases the takeover rule. Every other run is
# tallied here, and the end of the suite asserts none of them released it.
RELEASED_ELSEWHERE=""
OTHER_EXITS=""
# Runs in REPO_DIR: a repository with no `## PR Workflow Content:` header (the
# default, omit), unless a case points it at one that opts in.
mkdir -p "$WORK/omit-repo" "$WORK/include-repo"
printf '## PR Workflow Content: include\n' > "$WORK/include-repo/CLAUDE.md"
REPO_DIR="$WORK/omit-repo"
run_adopt() {
    OUT=$(cd "$REPO_DIR" && env KOTO_STORE="$CASE" GH_FIX="$CASE" SHIRABE_HELD_PR="$HELD" PATH="$BIN:$PATH" bash "$ADOPT" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
    if [ "$RC" -ne 6 ]; then
        OTHER_EXITS="$OTHER_EXITS $RC"
        grep -q '^::shirabe-rule::' "$CASE/stderr" && RELEASED_ELSEWHERE="$RELEASED_ELSEWHERE ${CASE##*/}:$RC"
    fi
}
creates() { grep -c '^pr create' "$CASE/gh.log"; }

# --- adopt: one owned PR on the branch ----------------------------------------

new_case adopt
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic
if [ "$RC" -eq 0 ] && [ "$OUT" = "$URL" ] && [ "$(ctx home_pr)" = "$URL" ] \
    && [ "$(ctx waiting)" = "$URL:human" ] && [ "$(creates)" -eq 0 ]; then
    pass "one owned PR: adopted, home_pr and waiting recorded, no pr create"
else
    fail "adopt: exit $RC, out [$OUT], home_pr [$(ctx home_pr)], creates $(creates)"
fi

new_case adopt-with-create
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 0 ] && [ "$(creates)" -eq 0 ]; then
    pass "--create with an owned PR already there reuses it and creates nothing"
else
    fail "adopt with --create: exit $RC, creates $(creates)"
fi

# --- zero survivors -----------------------------------------------------------

new_case current-branch-foreign
echo "[$(owned 7 '.author.login = "someone-else"')]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic
if [ "$RC" -eq 4 ] && [ -z "$(ctx home_pr)" ] && [ "$(creates)" -eq 0 ]; then
    pass "another author's PR only, no --create: exit 4, not adopted, nothing recorded"
else
    fail "foreign no-create: exit $RC, home_pr [$(ctx home_pr)]"
fi

new_case create
echo '[]' > "$CASE/list.out.1"
echo "[$(owned 7)]" > "$CASE/list.out.2"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 0 ] && [ "$(creates)" -eq 1 ] && [ "$(ctx home_pr)" = "$URL" ] \
    && [ "$(entry 7)" = '{"branch":"impl/topic","issue":null,"number":7,"plan":null,"repo":"o/r","state":"held"}' ]; then
    pass "zero owned PRs with --create: exactly one pr create, written to the fleet's record held, then recorded as home_pr"
else
    fail "create: exit $RC, creates $(creates), home_pr [$(ctx home_pr)]"
fi
if grep -q '^pr create --draft --repo o/r --head impl/topic --title impl: topic --body-file ' "$CASE/gh.log"; then
    pass "the create call is the fixed draft form"
else
    fail "create call: $(grep '^pr create' "$CASE/gh.log")"
fi
if [ "$(cat "$CASE/created-body")" = "Draft of the topic work; its description is written when the work is done." ] \
    && [ ! -f "$CASE/ctx/$S/run_id" ]; then
    pass "the created PR's body is one plain line: no marker, no run id"
else
    fail "created body [$(cat "$CASE/created-body" 2>/dev/null)]"
fi
if grep -q 'PLAN-' "$CASE/created-body"; then
    fail "default: the created body points at the PLAN: [$(cat "$CASE/created-body")]"
else
    pass "default: the created body names no PLAN file"
fi

new_case create-include
echo '[]' > "$CASE/list.out.1"
echo "[$(owned 7)]" > "$CASE/list.out.2"
REPO_DIR="$WORK/include-repo"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
REPO_DIR="$WORK/omit-repo"
if [ "$RC" -eq 0 ] && [ "$(head -1 "$CASE/created-body")" = "Implements docs/plans/PLAN-topic.md." ]; then
    pass "a repository that opts in to workflow content: the body points at the PLAN, as before"
else
    fail "include: exit $RC, created body [$(cat "$CASE/created-body" 2>/dev/null)]"
fi

# --- a --plan-doc path holding + -------------------------------------------------
# A niwa instance directory is named <workspace>+<instance>, so an absolute PLAN
# path under one holds a +. --plan-doc takes it; shell metacharacters and a ..
# segment are still refused, each beside a + so the refusal isn't the + itself.

PLUS_DOC=/srv/ws/tsuku+inst/public/shirabe/docs/plans/PLAN-topic.md
new_case create-plus-path
echo '[]' > "$CASE/list.out.1"
echo "[$(owned 7)]" > "$CASE/list.out.2"
REPO_DIR="$WORK/include-repo"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc "$PLUS_DOC"
REPO_DIR="$WORK/omit-repo"
if [ "$RC" -eq 0 ] && [ "$(creates)" -eq 1 ] && [ "$(ctx home_pr)" = "$URL" ] \
    && [ "$(head -1 "$CASE/created-body")" = "Implements $PLUS_DOC." ]; then
    pass "--plan-doc under a directory named with +: the draft PR is created and its body names the path"
else
    fail "--plan-doc with +: exit $RC, creates $(creates), stderr [$(cat "$CASE/stderr" 2>/dev/null)]"
fi

for doc in \
    '/srv/ws/tsuku+inst/docs/plans/PLAN-a;b.md' \
    '/srv/ws/tsuku+inst/docs/plans/PLAN-$(id).md' \
    '/srv/ws/tsuku+inst/docs/plans/PLAN-`id`.md' \
    '/srv/ws/tsuku+inst/../plans/PLAN-topic.md'; do
    new_case plus-refused
    run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc "$doc"
    if [ "$RC" -eq 64 ] && [ ! -s "$CASE/gh.log" ] && [ ! -s "$CASE/koto.log" ] \
        && grep -qF -- "--plan-doc [$doc]" "$CASE/stderr"; then
        pass "--plan-doc [$doc] is refused: exit 64, no gh or koto call"
    else
        fail "--plan-doc [$doc]: exit $RC"
    fi
done

# --- the fleet's record ---------------------------------------------------------

new_case record-mine
HELD=on
rec 7
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic
if [ "$RC" -eq 0 ] && [ "$(ctx home_pr)" = "$URL" ]; then
    pass "held=on: the PR the fleet's record lists is adopted"
else
    fail "record-mine: exit $RC, home_pr [$(ctx home_pr)]"
fi
if grep -q -- '--json.*body\|,body' "$CASE/gh.log"; then
    fail "the lookup asked gh for a PR body: [$(grep '^pr list' "$CASE/gh.log")]"
else
    pass "no lookup asks gh for a PR body"
fi

new_case cant-tell
HELD=on
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 6 ] && [ -z "$(ctx home_pr)" ] && [ "$(creates)" -eq 0 ] && [ -z "$(entry 7)" ] \
    && ! grep -q '^pr edit' "$CASE/gh.log" && grep -q '^next=' "$CASE/stderr"; then
    pass "held=on, the login's PR not in the record: exit 6, next= on stderr, nothing adopted, created, written or edited"
else
    fail "cant-tell: exit $RC, home_pr [$(ctx home_pr)], creates $(creates)"
fi

# The same answer releases the takeover rule on stderr: the marker line, the
# rule's lines exactly as execute.md has them, and the end marker. The expected
# lines come from the registry's anchors and the template itself, so neither is
# written into this test.
ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
REG="$ROOT/references/rule-registry.json"
TEMPLATE="$ROOT/skills/execute/koto-templates/execute.md"
FIRST=$(jq -r '.rules[] | select(.id == "execute/pr-takeover-needs-signal") | .text.first' "$REG")
LAST=$(jq -r '.rules[] | select(.id == "execute/pr-takeover-needs-signal") | .text.last' "$REG")
A=$(grep -n -F -- "$FIRST" "$TEMPLATE" | cut -d: -f1); A=${A%%$'\n'*}
B=$(tail -n "+$A" "$TEMPLATE" | grep -n -F -- "$LAST" | cut -d: -f1); B=${B%%$'\n'*}; B=$((A + B - 1))
WANT=$(sed -n "${A},${B}p" "$TEMPLATE")
GOT=$(sed -n '/^::shirabe-rule::/,/^::shirabe-rule-end::$/p' "$CASE/stderr" | sed '1d;$d')
OPEN=$(grep '^::shirabe-rule::' "$CASE/stderr" | sed 's/^::shirabe-rule:://' | jq -r '.rule_id' 2>/dev/null)
if [ -n "$A" ] && [ "$GOT" = "$WANT" ] && [ "$OPEN" = "execute/pr-takeover-needs-signal" ] \
    && grep -q '^::shirabe-rule-end::$' "$CASE/stderr"; then
    pass "exit 6 releases the takeover rule on stderr, its lines exactly as execute.md has them"
else
    fail "takeover release: open [$OPEN], lines $A-$B, stderr [$(cat "$CASE/stderr")]"
fi
[ -z "$OUT" ] && pass "exit 6 still prints nothing on stdout" || fail "exit 6 printed on stdout: [$OUT]"

new_case take-over-inert
HELD=on
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic --take-over --plan-slug topic
if [ "$RC" -eq 6 ] && [ -z "$(ctx home_pr)" ] && ! grep -q '^pr edit' "$CASE/gh.log"; then
    pass "--take-over is accepted and changes nothing: no PR is rewritten"
else
    fail "take-over-inert: exit $RC, edits $(grep -c '^pr edit' "$CASE/gh.log")"
fi

for head in impl/other-plan docs/topic impl/topic-node-a; do
    new_case "takeover-refused-$(printf '%s' "$head" | tr '/' '-')"
    echo "[$(owned 7)]" > "$CASE/list.out"
    run_adopt --session "$S" --repo o/r --head "$head" --take-over --plan-slug topic
    if [ "$RC" -eq 64 ] && [ ! -s "$CASE/gh.log" ]; then
        pass "--take-over on $head (not this PLAN's impl/topic) is still a usage error, nothing read"
    else
        fail "--take-over on $head: exit $RC, gh [$(cat "$CASE/gh.log")]"
    fi
done
new_case takeover-no-slug
run_adopt --session "$S" --repo o/r --head impl/topic --take-over
[ "$RC" -eq 64 ] && [ ! -s "$CASE/gh.log" ] && pass "--take-over without --plan-slug is refused" \
    || fail "--take-over without --plan-slug: exit $RC"

new_case no-fleet
rm -f "$CASE/ctx/$S/fleet_id"
echo "[$(owned 7)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic
if [ "$RC" -eq 0 ] && [ "$(ctx home_pr)" = "$URL" ]; then
    pass "held=off, a session with no fleet id: the login's PR is adopted"
else
    fail "no-fleet: exit $RC, home_pr [$(ctx home_pr)]"
fi

new_case unlisted-off
echo "[$(owned 7 '.body = "A /scope PR."')]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic
if [ "$RC" -eq 0 ] && [ "$(ctx home_pr)" = "$URL" ] && ! grep -q '^pr edit' "$CASE/gh.log"; then
    pass "held=off: a PR the record doesn't list (a /scope PR) is adopted on the login-and-branch match, unedited"
else
    fail "unlisted-off: exit $RC, home_pr [$(ctx home_pr)]"
fi

new_case create-record-fails
echo '[]' > "$CASE/list.out"
rm -f "$CASE/ctx/$S/fleet_id"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 5 ] && [ "$(creates)" -eq 1 ] && [ -z "$(ctx home_pr)" ]; then
    pass "a PR created in a session with no fleet id can't be recorded: exit 5, home_pr not recorded"
else
    fail "create-record-fails: exit $RC, creates $(creates)"
fi

new_case fork-then-create
echo "[$(owned 7 '.isCrossRepository = true')]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 3 ] && [ "$(creates)" -eq 1 ] && [ -z "$(ctx home_pr)" ]; then
    pass "a same-named fork PR: one pr create, the fork PR is never adopted; still none owned ends pr-adopt (3)"
else
    fail "fork then create: exit $RC, creates $(creates), home_pr [$(ctx home_pr)]"
fi

new_case create-fails
echo 1 > "$CASE/create.rc"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 5 ] && [ -z "$(ctx home_pr)" ]; then
    pass "a failed pr create: exit 5, nothing recorded"
else
    fail "create fails: exit $RC"
fi

# --- several, and read failure ------------------------------------------------

new_case several
echo "[$(owned 7),$(owned 8)]" > "$CASE/list.out"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 3 ] && [ "$(creates)" -eq 0 ] && [ -z "$(ctx home_pr)" ]; then
    pass "several owned PRs: exit 3 (pr-adopt), no create, nothing recorded"
else
    fail "several: exit $RC, creates $(creates)"
fi

new_case read-fails
rm -f "$CASE/list.out"; echo 1 > "$CASE/list.rc"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
if [ "$RC" -eq 2 ] && [ "$(creates)" -eq 0 ]; then
    pass "a failed read: exit 2 (status-read), no create"
else
    fail "read fails: exit $RC, creates $(creates)"
fi

# --- usage --------------------------------------------------------------------

for args in \
    "--repo o/r --head impl/topic" \
    "--session $S --repo o/r,o/s --head impl/topic" \
    "--session $S --repo o/r --head a..b" \
    "--session $S --repo o/r --head impl/topic --create" \
    "--session $S --repo o/r --head impl/topic --create --plan-slug Topic --plan-doc x.md" \
    "--session $S --repo o/r --head impl/topic --create --plan-slug topic --plan-doc ../x.md" \
    "--session $S --repo o/r --head impl/topic --plan-slug topic" \
    "--session $S --repo o/r --head impl/topic --take-over --take-over"; do
    new_case usage
    # shellcheck disable=SC2086
    run_adopt $args
    if [ "$RC" -eq 64 ] && [ ! -s "$CASE/gh.log" ] && [ ! -s "$CASE/koto.log" ]; then
        pass "usage: [$args]"
    else
        fail "usage: [$args] exit $RC"
    fi
done

# --- record-write-set.sh ------------------------------------------------------

ws_repo() { # ws_repo <name> <origin url or empty>
    WS="$WORK/ws/$1"
    rm -rf "$WS"; mkdir -p "$WS"
    git init -q "$WS"
    [ -n "$2" ] && git -C "$WS" remote add origin "$2"
    return 0
}
run_ws() {
    OUT=$(cd "$WS" && env KOTO_STORE="$CASE" GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$WRITESET" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
}

for url in https://github.com/o/r https://github.com/o/r.git https://github.com/o/r/ \
           git@github.com:o/r.git ssh://git@github.com/o/r.git https://token@github.com/o/r.git; do
    new_case ws
    ws_repo url "$url"
    run_ws "$S"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "o/r" ] && [ "$(ctx repos)" = "o/r" ]; then
        pass "write set from origin [$url] is o/r"
    else
        fail "write set from [$url]: exit $RC, out [$OUT], repos [$(ctx repos)]"
    fi
done

new_case ws-insteadof
ws_repo insteadof https://github.com/o/r.git
git -C "$WS" config url."$WORK/elsewhere.git".insteadOf https://github.com/o/r.git
run_ws "$S"
[ "$(ctx repos)" = "o/r" ] && pass "the configured URL is read, not its insteadOf rewrite" \
    || fail "insteadOf: repos [$(ctx repos)]"

new_case ws-fallback
ws_repo local "$WORK/some/local/origin.git"
echo 'o/fallback' > "$CASE/repoview.out"
run_ws "$S"
if [ "$RC" -eq 0 ] && [ "$(ctx repos)" = "o/fallback" ]; then
    pass "a non-GitHub origin falls back to gh repo view"
else
    fail "fallback: exit $RC, repos [$(ctx repos)]"
fi

new_case ws-none
ws_repo none ""
echo 1 > "$CASE/repoview.rc"
run_ws "$S"
if [ "$RC" -eq 65 ] && [ -z "$(ctx repos)" ]; then
    pass "no readable owner/repo: exit 65, nothing recorded"
else
    fail "none: exit $RC"
fi

new_case ws-bad
ws_repo bad "$WORK/x.git"
echo 'o/r;rm' > "$CASE/repoview.out"
run_ws "$S"
if [ "$RC" -eq 66 ] && [ -z "$(ctx repos)" ]; then
    pass "an owner/repo outside the pattern: exit 66"
else
    fail "bad: exit $RC"
fi

new_case ws-fixed
ws_repo fixed https://github.com/o/r
printf 'o/other' > "$CASE/ctx/$S/repos"
run_ws "$S"
if [ "$RC" -eq 67 ] && [ "$(ctx repos)" = "o/other" ]; then
    pass "a write set already fixed is never changed (exit 67)"
else
    fail "fixed: exit $RC, repos [$(ctx repos)]"
fi

new_case ws-same
ws_repo same https://github.com/o/r
printf 'o/r' > "$CASE/ctx/$S/repos"
run_ws "$S"
[ "$RC" -eq 0 ] && pass "re-running with the same write set is a no-op" || fail "same: exit $RC"

new_case ws-print
ws_repo print git@github.com:o/r.git
run_ws --print
if [ "$RC" -eq 0 ] && [ "$OUT" = "o/r" ] && [ ! -s "$CASE/koto.log" ]; then
    pass "--print derives the same write set and records nothing"
else
    fail "--print: exit $RC, out [$OUT], koto [$(cat "$CASE/koto.log")]"
fi

new_case ws-usage
ws_repo usage https://github.com/o/r
run_ws 'a b'
[ "$RC" -eq 64 ] && [ ! -s "$CASE/koto.log" ] && pass "record-write-set.sh: an invalid session is a usage error" \
    || fail "ws usage: exit $RC"

# --- the takeover release, everywhere else -------------------------------------

[ -z "$RELEASED_ELSEWHERE" ] && pass "no other answer releases a rule (exits seen:$OTHER_EXITS)" \
    || fail "a rule was released outside exit 6:$RELEASED_ELSEWHERE"
MISSING=""
for want in 0 2 3 4 5; do
    case " $OTHER_EXITS " in *" $want "*) ;; *) MISSING="$MISSING $want" ;; esac
done
[ -z "$MISSING" ] && pass "the no-release check covered exits 0, 2, 3, 4 and 5" \
    || fail "the no-release check never saw exit(s)$MISSING"

# A copy of the plugin with no registry: exit 6 is unchanged and stderr carries
# release's one notice line instead of the rule.
NOREG="$WORK/noreg"
mkdir -p "$NOREG/skills/execute" "$NOREG/scripts/lib"
cp "$ROOT/scripts/lib/session-name.sh" "$NOREG/scripts/lib/"
cp -R "$SCRIPT_DIR" "$NOREG/skills/execute/"
cp "$ROOT/scripts/rule-registry.sh" "$ROOT/scripts/held-setting.sh" "$ROOT/scripts/fleet-id.sh" "$NOREG/scripts/"
new_case no-registry
HELD=on
echo "[$(owned 7)]" > "$CASE/list.out"
SAVED_ADOPT=$ADOPT
ADOPT="$NOREG/skills/execute/scripts/adopt-or-create-pr.sh"
run_adopt --session "$S" --repo o/r --head impl/topic --create --plan-slug topic --plan-doc docs/plans/PLAN-topic.md
ADOPT=$SAVED_ADOPT
if [ "$RC" -eq 6 ] && [ -z "$OUT" ] \
    && [ "$(grep -c '^rule-registry: could not release execute/pr-takeover-needs-signal: ' "$CASE/stderr")" -eq 1 ] \
    && ! grep -q '^::shirabe-rule::' "$CASE/stderr"; then
    pass "with the registry unreadable, exit 6 and stdout are unchanged and stderr carries one notice line"
else
    fail "no registry: exit $RC, stdout [$OUT], stderr [$(cat "$CASE/stderr")]"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
