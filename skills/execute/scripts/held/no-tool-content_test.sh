#!/usr/bin/env bash
# no-tool-content_test.sh -- nothing a run writes to GitHub carries the tool's
# own content.
# Part of the execute skill
#
# Runs every writer that puts a title, a body or a ref on GitHub over stubbed
# gh and git remotes, with a known fleet id, run id and session name, and with
# the held pull request setting both off and on:
#
#   node-push.sh (a fresh node push, then a second one)  the node PR's title
#     and body, the coordination PR's body as coord-render.sh posts it over an
#     old-shape body (declaration, PR Index, Merge Order), and the pushed refs;
#   adopt-or-create-pr.sh --create                        the home PR's title
#     and body;
#   held-open.sh                                          the held draft's title,
#     body, start commit and ref, through GitHub's git data API;
#   publish-scoping-pr.sh                                 /scope's PR, created
#     and then rewritten over an old-shape body (a run marker and record
#     lines), in a repository that opts into workflow content, and its pushed
#     ref; the coordinated PLAN's body too when a real shirabe is on PATH.
#
# It collects every title and body the model holds afterwards, every gh write
# call's arguments (pr create, edit and comment) and every ref name on the
# remotes, and greps them for the fleet id, the run id, the session names, any
# 32-hex id, `shirabe-run`, `coordinator-record-entry`, `store=`, `run=`,
# `topic=`, `exit=`, `intent=`, `mode=`, the coordination PR declaration,
# `## PR Index` and `## Merge Order`, and, where the repository hasn't opted
# into workflow content (`## PR Workflow Content: include`), for the words
# scripts/lib/tool-words-testlib.sh lists and the phrase "this run". It finds
# none. The fleet id must still be
# in the record session's keys: the PR each writer opened is in the fleet's
# record. The fixtures sit on work-named branches.
#
# Usage: no-tool-content_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HELD_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
SCRIPT_DIR=$(CDPATH='' cd "$HELD_DIR/.." && pwd)
SCOPE_DIR=$(CDPATH='' cd "$SCRIPT_DIR/../../scope/scripts" && pwd)
PUSH="$SCRIPT_DIR/node-push.sh"
CUT="$SCRIPT_DIR/node-cut.sh"
ADOPT="$SCRIPT_DIR/adopt-or-create-pr.sh"
PUBLISH="$SCOPE_DIR/publish-scoping-pr.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

# The PATH and the real shirabe before the coordinated helpers put their stubs
# first: /scope's publish runs against its own stubs. check-skill sets
# SHIRABE_BIN to the branch's build; without it, whatever shirabe is on PATH.
BASE_PATH="$PATH"
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
    REAL_SHIRABE="$SHIRABE_BIN"
else
    REAL_SHIRABE=$(command -v shirabe 2>/dev/null || true)
fi

# shellcheck source=../coord-test-helpers.sh
. "$SCRIPT_DIR/coord-test-helpers.sh"
# shellcheck source=../../../../scripts/lib/tool-words-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/tool-words-testlib.sh"
# shellcheck source=held-testlib.sh
. "$HELD_DIR/held-testlib.sh"

FLEET="$CT_FLEET"
RUNID=abcdefabcdefabcdefabcdefabcdef01

# scan <label> <file> -- the captured content holds none of the patterns.
# Session names to look for are in SESSIONS, space-separated.
scan() {
    local hit="" s
    grep -q '^pr create' "$2" || { fail "$1: the capture holds no pr create call"; return; }
    for s in "$FLEET" "$RUNID" $SESSIONS; do
        grep -qF -- "$s" "$2" && hit="$hit [$s]"
    done
    grep -Eq '(^|[^0-9a-fA-F])[0-9a-f]{32}([^0-9a-fA-F]|$)' "$2" && hit="$hit [a 32-hex id]"
    grep -Eq 'shirabe-run|coordinator-record-entry|store=|run=|topic=|exit=|intent=|mode=' "$2" \
        && hit="$hit [$(grep -Eo 'shirabe-run|coordinator-record-entry|store=|run=|topic=|exit=|intent=|mode=' "$2" | sort -u | tr '\n' ' ')]"
    grep -qF 'This is a **coordination PR**' "$2" && hit="$hit [the declaration]"
    grep -Eq '## (PR Index|Merge Order)' "$2" && hit="$hit [PR Index or Merge Order]"
    # The toolkit's words, in a repository that hasn't opted into them.
    if [ "${OPTED_IN:-no}" != yes ]; then
        local w
        w=$(tool_words "$2" | tr '\n' ',' | sed 's/,$//')
        [ -z "$w" ] || hit="$hit [the words: $w]"
    fi
    if [ -z "$hit" ]; then
        pass "$1: no tool content reaches GitHub"
    else
        fail "$1: found$hit in: $(head -c 2000 "$2")"
    fi
}

# The scanner itself: each pattern, planted in a capture, is found.
SESSIONS=execute-planted
PLANT="$CT_WORK/planted"
for planted in "$FLEET" "$RUNID" execute-planted 0123456789abcdef0123456789abcdef "<!-- shirabe-run: x -->" \
    coordinator-record-entry store=github run=x topic=t exit=x intent=x mode=x \
    "> This is a **coordination PR** for a coordinated effort." "## PR Index" "## Merge Order" \
    "Opened by Shirabe." "a KOTO state" "the niwa instance" "this fleet" "a Session ended" "the agent" \
    "Coordinator: x" "the manager" "a skill" "This run did not wait"; do
    printf 'pr create --title t\nbody\n%s\n' "$planted" > "$PLANT"
    OUT=$(scan "planted" "$PLANT")
    case "$OUT" in
        FAIL:*) pass "the scanner finds [$planted]" ;;
        *) fail "the scanner misses [$planted]" ;;
    esac
done

for clean in "Coordinated node" "the sessions' log" "skilled" "a running check" "Koto-free"; do
    printf 'pr create --title t\nbody\n%s\n' "$clean" > "$PLANT"
    case "$clean" in
        "Koto-free") want=FAIL ;;
        *) want=PASS ;;
    esac
    OUT=$(SESSIONS=none-planted scan "clean" "$PLANT")
    case "$OUT" in
        "$want":*) pass "the scanner reads [$clean] as ${want/PASS/clean}" ;;
        *) fail "the scanner on [$clean]: $OUT" ;;
    esac
done

# --- node-push.sh and coord-render.sh -----------------------------------------------

S=execute-t
for HELD in off on; do
    export SHIRABE_HELD_PR="$HELD"
    ct_case "coord-$HELD"
    printf '%s' "$RUNID" > "$CASE/ctx/$S/run_id"
    CT_RECORD_REPOS="acme/repo-a,acme/repo-b"
    # run/setup as a /scope-started run seals it: with its run lines.
    ct_record setup "$(jq -cn --argjson n "$CT_NODES_DEFAULT" '{"run/setup": {store: "github", coordination_pr: 10,
        repos: ["acme/repo-a", "acme/repo-b"], mode: "coordinated", nodes: $n,
        run_lines: {topic: "t", exit: "full-run", outcome: "scoped", intent: "continue", mode: "coordinated"}}}')" \
        || fail "held=$HELD: the run record was not sealed"
    ct_write_db
    REPO="$CT_WORK/coord-$HELD-repo"
    PLAN="$REPO/docs/plans/PLAN-t.md"
    ct_repo "$REPO"
    ct_plan "$REPO"
    (cd "$REPO" && git add docs && git commit -q -m "docs: plan")
    WT=$(cd "$REPO" && bash "$CUT" t "$CT_CORE" 2>/dev/null | sed -n 's/^worktree=//p')
    [ -n "$WT" ] && [ -d "$WT" ] || { echo "FAIL: node-cut.sh made no worktree" >&2; exit 1; }
    RCS=""
    for n in 1 2; do
        (cd "$WT" && echo "work $n" > work.txt && git add work.txt && git commit -q -m "feat: work $n")
        (cd "$REPO" && bash "$PUSH" node --session "$S" --worktree "$WT" --slug t --node "$CT_CORE" --repo "$CT_REPO" \
            --issues 1,2 --home-repo "$CT_REPO" --coord-branch "$CT_CB" --plan "$PLAN" >/dev/null 2>"$CASE/stderr.$n")
        RCS="$RCS $?"
    done
    [ "$RCS" = " 0 0" ] && pass "held=$HELD: both node pushes exit 0" \
        || fail "held=$HELD: node pushes [$RCS]: $(tail -3 "$CASE/stderr.1" "$CASE/stderr.2")"
    DB="$GH_CALL_LOG.d/db.json"
    CAP="$CASE/captured"
    {
        jq -r '.prs[] | .title, .body' "$DB"
        grep -E '^(pr|issue) (create|edit|comment)' "$GH_CALL_LOG"
        git -C "$REPO" ls-remote origin | cut -f2
    } > "$CAP" 2>/dev/null
    grep -q "impl/t-$CT_CORE" "$CAP" && grep -q '^## Node pull requests' "$CAP" \
        && pass "held=$HELD: the capture holds the pushed ref and the posted coordination body" \
        || fail "held=$HELD: the capture is missing the pushed ref or the posted body: $(head -c 1000 "$CAP")"
    SESSIONS="$S"
    scan "node-push and coord-render, held=$HELD" "$CAP"
    [ -f "$CASE/ctx/fleet-$FLEET/held/acme/repo-a/50.json" ] \
        && pass "held=$HELD: the fleet id is in the record session's keys, holding the node PR" \
        || fail "held=$HELD: no held/acme/repo-a/50.json in the fleet's record"
done

# --- adopt-or-create-pr.sh --create -------------------------------------------------

AW="$CT_WORK/adopt"
ABIN="$AW/bin"
mkdir -p "$ABIN" "$AW/repo"
cat > "$ABIN/koto" <<'STUB'
#!/usr/bin/env bash
store="${KOTO_STORE:?}"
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
# gh: no PR on the branch, then the one just created; the create keeps its
# --body-file's content.
cat > "$ABIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >> "$fix/gh.log"
case "$1 ${2:-}" in
    "api user") echo '{"login":"octo"}' ;;
    "api repos/"*) echo '{"default_branch":"main"}' ;;
    "pr list")
        if [ -f "$fix/created" ]; then
            jq -nc '[{number: 7, url: "https://github.com/o/r/pull/7", state: "OPEN", isCrossRepository: false,
                author: {login: "octo"}, baseRefName: "main", headRefName: "impl/topic"}]'
        else echo '[]'; fi ;;
    "pr create")
        while [ $# -gt 0 ]; do
            [ "$1" = "--body-file" ] && cp "$2" "$fix/created-body"
            shift
        done
        : > "$fix/created"
        echo "https://github.com/o/r/pull/7" ;;
    "repo view") echo '{"nameWithOwner":"o/r","defaultBranchRef":{"name":"main"}}' ;;
    *) echo "gh stub: no answer for [$*]" >&2; exit 1 ;;
esac
STUB
chmod +x "$ABIN/koto" "$ABIN/gh"
printf '## PR Workflow Content: include\n' > "$AW/repo/CLAUDE.md"
AS=execute-topic
for HELD in off on; do
    C="$AW/$HELD"
    mkdir -p "$C/ctx/$AS"
    : > "$C/gh.log"
    printf '%s' "$FLEET" > "$C/ctx/$AS/fleet_id"
    printf '%s' "$RUNID" > "$C/ctx/$AS/run_id"
    (cd "$AW/repo" && env KOTO_STORE="$C" GH_FIX="$C" SHIRABE_HELD_PR="$HELD" PATH="$ABIN:$BASE_PATH" \
        bash "$ADOPT" --session "$AS" --repo o/r --head impl/topic --create --plan-slug topic \
        --plan-doc docs/plans/PLAN-topic.md </dev/null >/dev/null 2>"$C/stderr")
    rc=$?
    [ "$rc" -eq 0 ] && [ -f "$C/created-body" ] && pass "held=$HELD: adopt-or-create-pr.sh created the home PR" \
        || fail "held=$HELD: adopt-or-create-pr.sh rc=$rc: $(tail -3 "$C/stderr")"
    { cat "$C/created-body" 2>/dev/null; grep -E '^(pr|issue) (create|edit|comment)' "$C/gh.log"; } > "$C/captured"
    SESSIONS="$AS"
    OPTED_IN=yes scan "adopt-or-create-pr, held=$HELD" "$C/captured"
    [ -f "$C/ctx/fleet-$FLEET/held/o/r/7.json" ] \
        && pass "held=$HELD: the home PR is in the fleet's record" \
        || fail "held=$HELD: no held/o/r/7.json in the fleet's record"
done

# --- publish-scoping-pr.sh ----------------------------------------------------------

PW="$CT_WORK/publish"
PSHIM="$PW/shim"
mkdir -p "$PSHIM"
cp "$SCOPE_DIR/testdata/gh-stateful-stub.sh" "$PSHIM/gh"
cat > "$PSHIM/koto" <<'KOTO'
#!/usr/bin/env bash
case "$1" in
    status) [ -d "$STORE/$2" ]; exit ;;
    init) [ -d "$STORE/$2" ] && exit 1; mkdir -p "$STORE/$2"; exit 0 ;;
    context) ;;
    *) exit 2 ;;
esac
d="$STORE/$3"
case "$2" in
    add) mkdir -p "$(dirname "$d/$4")"; cat >"$d/$4" ;;
    remove) rm -f "$d/$4" ;;
    exists) [ -f "$d/$4" ] ;;
    get) cat "$d/$4" 2>/dev/null || exit 1 ;;
    list)
        p=""; [ "${4-}" = --prefix ] && p="$5"
        [ -d "$d" ] || { echo '[]'; exit 0; }
        (cd "$d" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' \
            | LC_ALL=C sort | jq -R . | jq -sc . ;;
    *) exit 2 ;;
esac
KOTO
chmod +x "$PSHIM/gh" "$PSHIM/koto"
if [ -n "$REAL_SHIRABE" ]; then
    ln -s "$REAL_SHIRABE" "$PSHIM/shirabe"
    MODES="single-pr coordinated"
else
    echo "SKIP: shirabe not on PATH -- /scope's coordinated body was not published"
    MODES="single-pr"
fi
PS1N=scope-topic
PS2N=scope-topic-again
for HELD in off on; do
    for MODE in $MODES; do
        C="$PW/$HELD-$MODE"
        O="$C/origin.git"; R="$C/work"; GHF="$C/gh"; STORE="$C/store"
        mkdir -p "$GHF" "$STORE/$PS1N" "$STORE/$PS2N"
        : > "$GHF/calls"; printf '[]' > "$GHF/prs.json"
        for s in "$PS1N" "$PS2N"; do
            printf '%s' "$FLEET" > "$STORE/$s/fleet_id"
            printf '%s' "$RUNID" > "$STORE/$s/run_id"
        done
        git init -q --bare -b main "$O"
        git init -q -b main "$R"
        printf '# repo\n\n## PR Workflow Content: include\n' > "$R/CLAUDE.md"
        git -C "$R" add CLAUDE.md && git -C "$R" commit -q -m init
        git -C "$R" remote add origin "$O"
        git -C "$R" push -q -u origin main
        git -C "$R" checkout -q -b docs/topic
        mkdir -p "$R/docs/plans"
        printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: %s\n---\n\n# PLAN: topic\n\n## Implementation Issues\n\n| Issue | Dependencies | Complexity |\n|-------|--------------|------------|\n| [#31: feat: one](#issue-31) | None | simple |\n| [#32: feat: two](#issue-32) | [#31](#issue-31) | simple |\n' \
            "$MODE" > "$R/docs/plans/PLAN-topic.md"
        git -C "$R" add docs && git -C "$R" commit -q -m "docs: scope topic"
        publish() {
            (cd "$R" && env STORE="$STORE" GHF="$GHF" SHIRABE_HELD_PR="$HELD" PATH="$PSHIM:$BASE_PATH" \
                bash "$PUBLISH" --topic topic --exit full-run --intent continue --session "$1" </dev/null >/dev/null 2>"$C/err")
        }
        publish "$PS1N"; rc1=$?
        # The PR's body as an older run wrote it: a run marker and record lines.
        jq --arg id "$RUNID" '.[0].body = ("topic=topic\nexit=full-run\nintent=stop\nmode=single-pr\nstore=github\nrun=" + $id + "\n<!-- shirabe-run: " + $id + " -->\n")' \
            "$GHF/prs.json" > "$GHF/prs.new" && mv "$GHF/prs.new" "$GHF/prs.json"
        publish "$PS2N"; rc2=$?
        EDITS=$(grep -c '^pr edit' "$GHF/calls")
        [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$EDITS" -eq 1 ] \
            && pass "held=$HELD $MODE: /scope's PR was created, then rewritten once" \
            || fail "held=$HELD $MODE: publish rc=$rc1,$rc2 edits=$EDITS: $(tail -3 "$C/err")"
        {
            jq -r '.[] | .title // empty, .body // empty' "$GHF/prs.json"
            grep -E '^(pr|issue) (create|edit|comment)' "$GHF/calls"
            git -C "$R" ls-remote origin | cut -f2
        } > "$C/captured"
        SESSIONS="$PS1N $PS2N"
        OPTED_IN=yes scan "publish-scoping-pr $MODE, held=$HELD" "$C/captured"
        [ -n "$(find "$STORE/fleet-$FLEET/held" -name '*.json' 2>/dev/null)" ] \
            && pass "held=$HELD $MODE: /scope's PR is in the fleet's record" \
            || fail "held=$HELD $MODE: nothing in the fleet's record"
    done
done

# --- held-open.sh ------------------------------------------------------------------
# The held draft, opened through GitHub's git data API in a repository that
# hasn't opted in: its title, body, start commit and ref.

HW="$CT_WORK/held-open"
HBIN="$HW/bin"
mkdir -p "$HBIN"
held_koto_stub "$HBIN"
HA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
HTIP=1111111111111111111111111111111111111111
HTREE=2222222222222222222222222222222222222222
HDB="$HW/db.json"
: > "$HDB.calls"; : > "$HDB.writes"
jq -n --arg tip "$HTIP" --arg tree "$HTREE" '{
    login: "octo", now: "2026-01-01T00:00:00Z", here: null, next_pr: 20,
    repos: {"o/r": {default_branch: "main"}},
    issues: {"o/r#5": {title: "Add the export button", assignees: [], parent: null}},
    prs: [], branches: {"o/r": {main: $tip}}, commits: {($tip): {tree: $tree}}, race: [], fail: []}' > "$HDB"
(cd "$HW" && env KST="$HW/koto" GH_DB="$HDB" HELD_NOW=1767225600 HELD_RETRY_DELAY=0 PATH="$HELD_DIR/testdata:$HBIN:$BASE_PATH" \
    bash "$HELD_DIR/held-open.sh" --issue o/r#5 --branch docs/milestone-5 --fleet "$HA" </dev/null > "$HW/out" 2> "$HW/err")
rc=$?
[ "$rc" -eq 0 ] && grep -q '^pr-body ' "$HDB.writes" && pass "held-open.sh opened the held draft" \
    || fail "held-open.sh rc=$rc: $(tail -3 "$HW/err") $(cat "$HW/out")"
{ printf 'pr create\n'; sed -E 's/^(commit message=.*) tree=.*/\1/' "$HDB.writes"; } > "$HW/captured"
SESSIONS="$HA" scan "held-open" "$HW/captured"

echo
echo "no-tool-content_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
