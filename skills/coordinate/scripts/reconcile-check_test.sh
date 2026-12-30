#!/usr/bin/env bash
# reconcile-check_test.sh -- reconcile-check.sh makes each GitHub re-check
# with read-only calls and prints one fact, turning a failed, late or
# uninterpretable read into a not_verified fact and refusing a bad row value
# before any call.
#
# The scripts run from a copy of the tree in a temp directory, so the record
# feature's board-verdict.sh and deferral-check.sh can be stand-ins placed
# beside them (the scripts take no override for either). gh and git are
# keyed stand-ins on PATH: each call is appended to the case's log and served
# from <case>/<key>.out.<N> (the Nth call to that key), with an optional
# .rc.<N> exit status, .err.<N> stderr, and .sleep.<N> delay. Every case gets
# a fresh directory, so call counters never carry over. Needs bash and jq.
#
# Usage: bash skills/coordinate/scripts/reconcile-check_test.sh
# Exit codes: 0 all pass; 1 a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n%s\n' "$1" "${2-}"; }

T=$(mktemp -d "${TMPDIR:-/tmp}/reconcile-check-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
# A job's listing row (dispatch-common.sh dc_job_row) comes from a stub
# `claude agents --json --all` that lists nothing, never the host's real CLI.
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
chmod +x "$T/claude-cli"
export DC_CLAUDE_CLI="$T/claude-cli"

# The copied tree: reconcile's scripts, /execute's validators, and the two
# stand-in record-feature checks beside reconcile's scripts.
mkdir -p "$T/tree/skills/coordinate/scripts" "$T/tree/skills/execute/scripts" "$T/bin"
cp "$HERE"/reconcile-check.sh "$HERE"/reconcile-deps.sh "$HERE"/inventory-common.sh "$HERE"/github-refs.sh "$HERE"/worker-join.sh "$HERE"/state-schema.jq "$T/tree/skills/coordinate/scripts/"
# The record feature's merge check and what it sources, which the merge
# subcommand calls rather than copies.
cp "$HERE"/board-lib.sh "$HERE"/state-common.sh "$HERE"/dispatch-common.sh "$HERE"/state-read.sh "$T/tree/skills/coordinate/scripts/"
# state-common.sh sources the login pattern and scrubber from scripts/lib.
mkdir -p "$T/tree/scripts/lib" && cp "$HERE/../../../scripts/lib/claim-state.sh" "$T/tree/scripts/lib/"
cp "$HERE/../../execute/scripts/coord-common.sh" "$T/tree/skills/execute/scripts/"
S="$T/tree/skills/coordinate/scripts/reconcile-check.sh"

REAL_GIT=$(command -v git)
export REAL_GIT
cat > "$T/bin/stub" <<'STUB'
#!/usr/bin/env bash
name=$(basename "$0")
printf '%s %s\n' "$name" "$*" >> "$STUB_LOG"
# A case holding a "remove-inv-files" file has the inventory's working files,
# kept in the case's own $STUB_DIR/tmp, removed at its next stub call (shirabe#1970).
if [ -f "$STUB_DIR/remove-inv-files" ]; then rm -f "$STUB_DIR/remove-inv-files" "$STUB_DIR"/tmp/reconcile-inv.*; fi
# git calls other than ls-remote go to the real git: the inventory reads a
# real clone. rd_git puts its -c flags before the subcommand, so find it.
if [ "$name" = git ]; then
    sub=""; skip=0
    for a in "$@"; do
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        case "$a" in -c|-C) skip=1 ;; --*) ;; *) sub=$a; break ;; esac
    done
    # A git-<subcommand>.sleep file delays each such read by the real git, the
    # way a loaded runner does, without loading the host.
    if [ -f "$STUB_DIR/git-$sub.sleep" ]; then sleep "$(cat "$STUB_DIR/git-$sub.sleep")"; fi
    [ "$sub" = ls-remote ] || exec "$REAL_GIT" "$@"
    # A private repository (the case holds a "private" file) answers ls-remote
    # only when the call's own credential config yields the gh login's token,
    # the way GitHub answers one over https; otherwise git's own failure.
    if [ -f "$STUB_DIR/private" ]; then
        cfg=(); prev=""
        for a in "$@"; do [ "$prev" = -c ] && cfg+=(-c "$a"); prev=$a; done
        # Only the call's own flags may answer: no config of the developer's,
        # and no prompt, so a call without the gh helper fails rather than hangs.
        cred=$(printf 'protocol=https\nhost=github.com\n\n' | HOME="$STUB_DIR" XDG_CONFIG_HOME="$STUB_DIR" GIT_CONFIG_NOSYSTEM=1 \
            GIT_TERMINAL_PROMPT=0 GIT_ASKPASS= SSH_ASKPASS= "$REAL_GIT" ${cfg[@]+"${cfg[@]}"} credential fill 2>&1) \
            || { printf '%s\n' "$cred" >&2; exit 128; }
        case "$cred" in
            *password=gh-login-token*) ;;
            *) echo "fatal: Authentication failed for 'https://github.com/'" >&2; exit 128 ;;
        esac
    fi
fi
# gh as git's credential helper: the gh login's token, unless the case says
# the login can't read the repository (a "gh-auth-fail" file).
if [ "$name" = gh ] && [ "$1 ${2-}" = "auth git-credential" ]; then
    cat > /dev/null
    [ -f "$STUB_DIR/gh-auth-fail" ] && exit 1
    [ "${3-}" = get ] && printf 'protocol=https\nhost=github.com\nusername=x-access-token\npassword=gh-login-token\n'
    exit 0
fi
# board-lib.sh reads with `gh api --method GET <path>`: match on the path.
if [ "$name" = gh ] && [ "$1" = api ] && [ "${2-}" = --method ]; then
    shift 3; set -- api "$@"
fi
# Contents reads keyed by ref and path, when the case serves them that way.
if [ "$name" = gh ] && [ "$1" = api ]; then
    case "$2" in */contents/*"?ref="*)
        p=${2#*/contents/}; ref=${p##*\?ref=}; p=${p%%\?ref=*}
        f="$STUB_DIR/contents@$ref@$(printf '%s' "$p" | tr '/' '_')"
        if [ -f "$f" ]; then
            case " $* " in *" --jq "*) jq -r .sha < "$f" ;; *) cat "$f" ;; esac
            exit 0
        fi
        if ls "$STUB_DIR"/contents@* >/dev/null 2>&1; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    ;; esac
fi
# Compare reads keyed by base and head, when the case serves them that way
# (a missing pair is GitHub's 404 for a commit it doesn't have).
if [ "$name" = gh ] && [ "$1" = api ]; then
    case "$2" in */compare/*...*)
        if ls "$STUB_DIR"/cmp@* >/dev/null 2>&1; then
            p=${2##*/compare/}; f="$STUB_DIR/cmp@${p%%...*}@${p##*...}"
            if [ -f "$f" ]; then jq -r '.behind_by' < "$f"; exit 0; fi
            echo "gh: Not Found (HTTP 404)" >&2; exit 1
        fi
    ;; esac
fi
case "$name:$1:$2" in
    gh:pr:view) key=pr-view ;;
    gh:pr:list) key=pr-list ;;
    gh:issue:view) key=issue-view ;;
    gh:api:*/pulls/*/files*) key=api-files ;;
    gh:api:*/compare/*) key=compare ;;
    gh:api:*/contents/*) ref=${2##*ref=}; key=contents-$ref ;;
    gh:api:*/git/trees/*) key=tree ;;
    gh:api:*/git/ref/*) key=git-ref ;;
    gh:api:*/pulls/*) key=api-pull ;;
    gh:api:repos/*) key=api-repo ;;
    git:*) key=ls-remote ;;
    niwa:list:*) key=niwa-list ;;
    koto:request:get) key=koto-request ;;
    koto:decisions:history) key=koto-history ;;
    koto:decisions:content) key=koto-content ;;
    board-verdict.sh:*) key=board ;;
    deferral-check.sh:*) key=deferral ;;
    *) echo "stub: unexpected call: $name $*" >&2; exit 99 ;;
esac
n_file="$STUB_DIR/.n.$key"
n=$(( $(cat "$n_file" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$n_file"
[ -f "$STUB_DIR/$key.sleep.$n" ] && sleep "$(cat "$STUB_DIR/$key.sleep.$n")"
[ -f "$STUB_DIR/$key.err.$n" ] && cat "$STUB_DIR/$key.err.$n" >&2
rc=$(cat "$STUB_DIR/$key.rc.$n" 2>/dev/null || echo 0)
# gh applies --jq to the API's JSON and prints strings raw, one per line: run
# the caller's own program the same way, so the jq in the script is tested.
jqexpr=""
prev=""
for a in "$@"; do [ "$prev" = --jq ] && jqexpr=$a; prev=$a; done
# An .out.all file answers every call without an .out.<N> of its own. It is
# read in place: two of the inventory's parallel jobs can draw the same N, and
# one could then read a copy the other was still writing. That's one way the
# failure in shirabe#690 could have come about; its cause isn't known.
served="$STUB_DIR/$key.out.$n"
[ -f "$served" ] || served="$STUB_DIR/$key.out.all"
if [ -f "$served" ]; then
    if [ "$name" = gh ] && [ -n "$jqexpr" ] && [ "$rc" = 0 ]; then
        jq -r "$jqexpr" < "$served" || exit 1
    else
        cat "$served"
    fi
fi
exit "$rc"
STUB
chmod +x "$T/bin/stub"
for n in gh git niwa koto; do ln -s stub "$T/bin/$n"; done
mkdir -p "$T/nobin"
for n in board-verdict.sh deferral-check.sh; do ln -s "$T/bin/stub" "$T/tree/skills/coordinate/scripts/$n"; done

CASE=""
CASES=0
new_case() {
    CASES=$((CASES + 1))
    CASE="$T/case-$CASES-$1"
    mkdir -p "$CASE"
    : > "$CASE/log"
}
serve() { printf '%s' "$3" > "$CASE/$1.out.$2"; }           # serve <key> <n> <stdout>
fail_with() { echo "$3" > "$CASE/$1.rc.$2"; [ -n "${4-}" ] && printf '%s' "$4" > "$CASE/$1.err.$2"; return 0; }
# host and teardown read niwa through worker-join.sh, which reads only the
# manager's own workspace root: they run from $T/ws, a workspace root, with
# DC_CLAUDE_HOME at an empty job store unless the case names one.
mkdir -p "$T/ws/.niwa" "$T/claude-empty/jobs" && : > "$T/ws/.niwa/workspace.toml"
# The read and board deadlines default to 60s, the most the script accepts, so
# a case decides on what the script concludes and not on how loaded the host
# is: a read that runs past its deadline gives another answer. A case about a
# late or hung read sets DL or BDL lower.
run() {
    local dir=.
    case "$1" in host|teardown) dir=$T/ws ;; esac
    (cd "$dir" && STUB_LOG="$CASE/log" STUB_DIR="$CASE" PATH="$T/bin:$PATH" DC_CLAUDE_HOME="${DC_CLAUDE_HOME:-$T/claude-empty}" \
      RECONCILE_READ_DEADLINE="${DL:-60}" RECONCILE_BOARD_DEADLINE="${BDL:-60}" "$BASH" "$S" "$@")
}
# expect <label> <jq predicate> <output>. A miss names the output's unchecked
# clones and their reasons on the FAIL line, the one line a CI summary keeps.
expect() {
    local unchecked
    if printf '%s' "$3" | jq -e "$2" >/dev/null 2>&1; then ok "$1"; return; fi
    unchecked=$(printf '%s' "$3" | jq -r '[.items[]? | select(.kind == "unchecked") | "\(.clone)=\(.path)"] | join(", ")' 2>/dev/null)
    bad "$1${unchecked:+ (unchecked: $unchecked)}" "$3 | log: $(cat "$CASE/log")"
}
# A case with a slow or hung read runs beside the cases after it, so its wait
# adds little to the file's time: later <run's arguments> starts it for the
# current case, and collect <case directory> waits for it, makes that case the
# current one again and leaves its output in $out and the seconds it ran in
# $took. A case started with later
# reads a fixture nothing changes afterwards. later's caller sets DL or a PATH
# for the one call.
#
# A case about a held read that comes after others gives every read HELD_DL
# seconds, since the script has one deadline for all of them and the reads
# before the held one have to finish inside it. Where the held read is the first
# one, or any late read gives the same answer, the case keeps a deadline of a
# second or two. The held read sleeps HANG seconds, so only the deadline can
# end it.
HELD_DL=30
HANG=90
later() {
    {
        began=$(date +%s)
        out=$(run "$@" 2>/dev/null)
        echo $(( $(date +%s) - began )) > "$CASE/later.took"
        printf '%s' "$out" > "$CASE/later.out"
    } &
    echo $! > "$CASE/later.pid"
}
collect() {
    CASE=$1
    wait "$(cat "$CASE/later.pid")"
    out=$(cat "$CASE/later.out")
    took=$(cat "$CASE/later.took")
}
# was_slow <label>: the collected case really had its 6s read. A stub the
# script no longer reaches would leave the case passing with nothing slow in it.
was_slow() { if [ "$took" -ge 6 ]; then ok "$1"; else bad "$1" "took ${took}s"; fi; }

VH=1111111111111111111111111111111111111111
LH=2222222222222222222222222222222222222222
BS=3333333333333333333333333333333333333333
R=acme/widgets
MERGED_PR="{\"state\":\"closed\",\"merged\":true,\"base\":{\"ref\":\"main\",\"sha\":\"$BS\"}}"
BN=cccccccccccccccccccccccccccccccccccccccc
BA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
BB=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

echo "== pr =="
new_case pr-merged
serve pr-view 1 "{\"state\":\"MERGED\",\"isDraft\":false,\"headRefOid\":\"$VH\",\"mergeStateStatus\":\"UNKNOWN\",\"baseRefName\":\"main\"}"
expect "a merged pull request is a merged fact" '.kind == "pr" and .status == "ok" and .state == "MERGED" and .base == "main"' "$(run pr --repo $R --number 7)"
new_case pr-draft
serve pr-view 1 "{\"state\":\"OPEN\",\"isDraft\":true,\"headRefOid\":\"$VH\",\"mergeStateStatus\":\"DRAFT\",\"baseRefName\":\"main\"}"
expect "a draft pull request carries its draft flag and merge state" '.draft == true and .merge_state == "DRAFT"' "$(run pr --repo $R --number 7)"
new_case pr-empty
serve pr-view 1 '{}'
expect "an empty pull request response is not verified" '.status == "not_verified"' "$(run pr --repo $R --number 7)"

echo "== board =="
new_case board-fails
serve board 1 '{"verdict":"unverified","head":null,"reasons":[{"code":"job-no-runner","run":1,"job":2,"name":"build","detail":"no runner"}]}'
out=$(run board --repo $R --sha $VH --base main)
expect "an unverified board fails, naming the job" '.verdict == "fails" and .detail == "build (no runner)" and .at == "'$VH'"' "$out"
grep -q "^board-verdict.sh --repo $R --sha $VH --base main$" "$CASE/log" && ok "the board check beside the script is called at the given sha" || bad "board check called" "$(cat "$CASE/log")"
new_case board-holds
serve board 1 '{"verdict":"verified","reasons":[]}'
expect "a verified board holds" '.verdict == "holds"' "$(run board --repo $R --sha $VH --base main)"
new_case board-pending
serve board 1 '{"verdict":"pending","reasons":[{"code":"run-pending","name":"ci"}]}'
expect "a pending board is pending" '.verdict == "pending"' "$(run board --repo $R --sha $VH --base main)"
new_case board-not-run
serve board 1 '{"verdict":"not-run","reasons":[{"code":"job-not-run","run":1,"job":2,"name":"Validate PR body","detail":"The job was not started because recent account payments have failed or your spending limit needs to be increased."}]}'
expect "a board whose job never ran is not run, naming the job and GitHub's reason, never failing (shirabe#564)" \
    '.status == "ok" and .verdict == "not-run" and (.detail | startswith("Validate PR body (The job was not started"))' "$(run board --repo $R --sha $VH --base main)"
new_case board-error
serve board 1 '{"verdict":"error:board-read","reasons":[]}'
expect "a board read error is not verified" '.status == "not_verified" and (.reason | test("board-read"))' "$(run board --repo $R --sha $VH --base main)"
new_case board-unknown
serve board 1 '{"verdict":"sideways","reasons":[]}'
expect "an unknown board verdict is not verified, never a failing board" '.status == "not_verified"' "$(run board --repo $R --sha $VH --base main)"
new_case board-env
serve board 1 '{"verdict":"unverified","reasons":[{"name":"x"}]}'
printf '#!/bin/sh\necho %s\n' "'{\"verdict\":\"verified\",\"reasons\":[]}'" > "$T/bin/fake-board"; chmod +x "$T/bin/fake-board"
out=$(RECONCILE_BOARD_CHECK="$T/bin/fake-board" run board --repo $R --sha $VH --base main)
expect "the environment can't choose which board check runs" '.verdict == "fails"' "$out"

echo "== branch =="
new_case branch-gone
serve ls-remote 1 ""
expect "an absent ref reads branch gone" '.state == "gone"' "$(run branch --repo $R --branch feat/x)"
grep -q "^git .* -C / .*ls-remote --symref https://github.com/$R.git refs/heads/feat/x$" "$CASE/log" && ok "ls-remote reads the row's repository URL, from outside any repository" || bad "ls-remote reads the row's repository URL, from outside any repository" "$(cat "$CASE/log")"
new_case branch-present
serve ls-remote 1 "$LH	refs/heads/feat/x"
expect "a present ref carries its tip" '.state == "present" and .tip == "'$LH'"' "$(run branch --repo $R --branch feat/x)"
# A private repository: https answers only with the gh login's credential.
new_case branch-private
: > "$CASE/private"
serve ls-remote 1 "$LH	refs/heads/feat/x"
expect "a private repository's branch reads through the gh login" '.status == "ok" and .state == "present" and .tip == "'$LH'"' "$(run branch --repo $R --branch feat/x)"
grep -q '^gh auth git-credential get$' "$CASE/log" && ok "the branch read authenticates with the gh login" || bad "the branch read authenticates with the gh login" "$(cat "$CASE/log")"
new_case branch-private-denied
: > "$CASE/private"; : > "$CASE/gh-auth-fail"
serve ls-remote 1 "$LH	refs/heads/feat/x"
expect "a private branch the gh login can't read is not verified, never gone, with git's reason" '.status == "not_verified" and (.reason | test("^read failed \\(exit 128\\): fatal: (could not read Username|unable to get password)"))' "$(run branch --repo $R --branch feat/x)"

echo "== appeared =="
new_case appeared-one
serve pr-list 1 '[{"number":9,"state":"OPEN","url":"https://github.com/acme/widgets/pull/9"}]'
expect "one pull request on the branch is listed" '(.prs | length) == 1 and .prs[0].number == 9' "$(run appeared --repo $R --branch feat/x)"
new_case appeared-two
serve pr-list 1 '[{"number":9,"state":"OPEN","url":"u9"},{"number":10,"state":"CLOSED","url":"u10"}]'
expect "two pull requests are both listed" '(.prs | length) == 2' "$(run appeared --repo $R --branch feat/x)"

echo "== files =="
new_case files
serve api-files 1 '[{"filename":"docs/a.md"},{"filename":"src/new.go","previous_filename":"src/old name.go"},{"filename":"odd\ttab"}]'
out=$(run files --repo $R --number 7)
expect "every path arrives intact through the real --jq program, rename sides and tabs included" '.paths == ["docs/a.md","src/new.go","src/old name.go","odd\ttab"] and .truncated == false' "$out"
grep -q 'per_page=100 --paginate' "$CASE/log" && ok "the file list is paginated" || bad "the file list is paginated" "$(cat "$CASE/log")"
new_case files-cap
serve api-files 1 "$(jq -nc '[range(1; 302) | {filename: "docs/\(.).md"}]')"
expect "past 300 paths the list says truncated" '(.paths | length) == 300 and .truncated == true' "$(run files --repo $R --number 7)"

echo "== merge =="
# The merge subcommand is the record feature's bl_merge_compare: the pull
# request's record (its state, the head it merged and its merge commit), the
# repository's default branch, and one comparison of that branch with the
# merge commit.
MCOMMIT=cccccccccccccccccccccccccccccccccccccccc
merge_setup() {  # merge_setup <case> <state> [head] [merge-commit]
    new_case "$1"
    serve pr-view 1 "$(jq -nc --arg s "$2" --arg h "${3-$VH}" --arg m "${4-$MCOMMIT}" \
        '{state: $s, headRefOid: $h, mergeCommit: (if $m == "" then null else {oid: $m} end)}')"
    serve api-repo 1 '{"default_branch":"main"}'
}
reach() { serve compare 1 "$(jq -nc --arg s "$1" '{status: $s}')"; }  # reach <status>

merge_setup merge-confirmed MERGED; reach behind
expect "merged from the verified head, its merge commit on the default branch: confirmed" '.kind == "merge" and .status == "ok" and .verdict == "confirmed"' "$(run merge --repo $R --number 7 --verified-head $VH)"
grep -q "gh pr view 7 --repo $R --json state,headRefOid,mergeCommit" "$CASE/log" && ok "the record is the merged pull request's own" || bad "the record is the merged pull request's own" "$(cat "$CASE/log")"
grep -q "compare/main...$MCOMMIT" "$CASE/log" && ok "the merge commit is compared with the default branch" || bad "the merge commit is compared with the default branch" "$(cat "$CASE/log")"
grep -E '^gh api' "$CASE/log" | grep -v -- '--method GET' && bad "every API call is a GET" || ok "every API call is a GET"

merge_setup merge-moved-head MERGED "$BB"; reach behind
expect "a merge of a head other than the verified one is not confirmed" '.verdict == "not_confirmed" and (.reason | test("other than the verified"))' "$(run merge --repo $R --number 7 --verified-head $VH)"

merge_setup merge-off-default MERGED; reach diverged
expect "a merge commit that isn't on the default branch is not confirmed" '.verdict == "not_confirmed" and (.reason | test("default branch"))' "$(run merge --repo $R --number 7 --verified-head $VH)"

merge_setup merge-open OPEN
expect "an unmerged pull request is not confirmed" '.verdict == "not_confirmed" and (.reason | test("not merged"))' "$(run merge --repo $R --number 7 --verified-head $VH)"
grep -q compare "$CASE/log" && bad "no comparison read for an unmerged pull request" || ok "no comparison read for an unmerged pull request"

merge_setup merge-odd-state WEIRD
expect "a pull request state it doesn't know is not verified" '.status == "not_verified"' "$(run merge --repo $R --number 7 --verified-head $VH)"

new_case merge-read-fails
fail_with pr-view 1 1 "gh: server error"; fail_with pr-view 2 1 "gh: server error"
expect "a failed pull request read is not verified, never confirmed" '.status == "not_verified" and .kind == "merge"' "$(run merge --repo $R --number 7 --verified-head $VH)"

merge_setup merge-no-commit MERGED "$VH" ""
expect "a merged pull request with no merge commit is not verified, never confirmed" '.status == "not_verified" and .kind == "merge"' "$(run merge --repo $R --number 7 --verified-head $VH)"

echo "== host =="
# h8 C -- eight C's: the instance names' hex suffixes are built here rather
# than written out, so no file carries a literal instance name.
h8() { printf '%s' "$1$1$1$1$1$1$1$1"; }
A8=$(h8 a); B8=$(h8 b); C8=$(h8 c); D8=$(h8 d); E8=$(h8 e)
LIST="[{\"name\":\"ws+codex_test\",\"path\":\"/w/ws+codex_test\"},{\"name\":\"ws+coordinate_reconcile-$A8\",\"path\":\"/w/ws+coordinate_reconcile-$A8\",\"session_name\":\"coordinate_reconcile-$A8\"},{\"name\":\"ws+recon-$B8\",\"path\":\"/w/ws+recon-$B8\"}]"
new_case host-found
serve niwa-list 1 "$LIST"
expect "a worker is found by its topic's slug" ".state == \"found\" and .path == \"/w/ws+coordinate_reconcile-$A8\"" "$(run host --topic coordinate-reconcile)"
# stopped: every Claude job of the worker on this host has finished
# (shirabe#2080); a job still working, or none seen, is not stopped.
CH="$T/claude-host"
CJ="$CH/jobs"
mkdir -p "$CJ/f1f1f1f1"
jq -nc --arg n "coordinate_reconcile-$A8" '{name: $n, state: "done"}' > "$CJ/f1f1f1f1/state.json"
new_case host-stopped
serve niwa-list 1 "$LIST"
expect "a worker whose Claude jobs here have all finished reads stopped" '.state == "found" and .stopped == true' \
    "$(DC_CLAUDE_HOME="$CH" run host --topic coordinate-reconcile)"
mkdir -p "$CJ/f2f2f2f2"
jq -nc --arg n "coordinate_reconcile-$A8" '{name: $n, state: "working"}' > "$CJ/f2f2f2f2/state.json"
new_case host-working
serve niwa-list 1 "$LIST"
expect "  ... one with a job still working does not" '.state == "found" and .stopped == false' \
    "$(DC_CLAUDE_HOME="$CH" run host --topic coordinate-reconcile)"
mkdir -p "$T/claude-nojobs/jobs"
new_case host-nojob
serve niwa-list 1 "$LIST"
expect "  ... nor one with no job seen here" '.stopped == false' \
    "$(DC_CLAUDE_HOME="$T/claude-nojobs" run host --topic coordinate-reconcile)"
new_case host-missed
serve niwa-list 1 "$LIST"
expect "a topic with no instance reads missed after one read" '.state == "missed" and .reads == 1' "$(run host --topic coordinate-dispatch)"
[ "$(grep -c '^niwa list' "$CASE/log")" = 1 ] && ok "host makes exactly one listing read and never sleeps" || bad "host makes one listing read" "$(cat "$CASE/log")"
new_case host-prefix
serve niwa-list 1 "$LIST"
expect "a topic that is a prefix of another's slug doesn't match it" '.state == "missed"' "$(run host --topic reco)"
new_case host-ambiguous
serve niwa-list 1 "[{\"name\":\"a+x_y-$C8\",\"path\":\"/w/a\"},{\"name\":\"b+x_y-$D8\",\"path\":\"/w/b\"}]"
expect "two instances for one topic are ambiguous" '.state == "ambiguous"' "$(run host --topic x-y)"
new_case host-fails
fail_with niwa-list 1 1 "boom"
expect "a failing workspace manager is not verified" '.status == "not_verified"' "$(run host --topic coordinate-reconcile)"
new_case host-garbage
serve niwa-list 1 'No instances found.'
expect "unparseable listing output is not verified" '.status == "not_verified"' "$(run host --topic coordinate-reconcile)"
new_case host-late
echo 4 > "$CASE/niwa-list.sleep.1"; serve niwa-list 1 "$LIST"
expect "a late listing read is not verified" '.status == "not_verified" and (.reason | test("timed out"))' "$(DL=1 run host --topic coordinate-reconcile)"
new_case host-absent
out=$(STUB_LOG="$CASE/log" STUB_DIR="$CASE" PATH="$T/nobin:/usr/bin:/bin" "$BASH" "$S" host --topic coordinate-reconcile 2>/dev/null)
expect "with no workspace manager on the host, host reads are not verified" '.status == "not_verified"' "$out"

echo "== teardown =="
W="$T/ws"; mkdir -p "$W/ws+keep-$E8"
TLIST="[{\"name\":\"ws+keep-$E8\",\"path\":\"$W/ws+keep-$E8\"}]"
new_case teardown-done
serve niwa-list 1 "$TLIST"
expect "a topic absent from the listing and the disk is torn down" '.verdict == "confirmed"' "$(run teardown --topic gone-topic)"
new_case teardown-dir-left
mkdir -p "$W/ws+left_topic-$B8"
serve niwa-list 1 "$TLIST"
expect "an instance directory still on disk is not confirmed" '.verdict == "not_confirmed" and (.reason | test("directory"))' "$(run teardown --topic left-topic)"
new_case teardown-listed
serve niwa-list 1 "$TLIST"
expect "a topic still listed is not confirmed" '.verdict == "not_confirmed" and (.reason | test("listed"))' "$(run teardown --topic keep)"
new_case teardown-job-running
mkdir -p "$T/claude-td/jobs/""d1d1d1d1"
jq -nc --arg n "run_topic-$C8" '{name: $n, state: "working"}' > "$T/claude-td/jobs/""d1d1d1d1/state.json"
serve niwa-list 1 "$TLIST"
expect "a gone worker whose paired Claude job still runs is not confirmed" '.verdict == "not_confirmed" and (.reason | test("still running"))' \
    "$(DC_CLAUDE_HOME="$T/claude-td" run teardown --topic run-topic)"
new_case teardown-kept-name
mkdir -p "$W/ws+renamed-$C8"
KH=$(jq -nc --arg n "ws+renamed-$C8" '{worker: "kept-topic", identity: {instance_name: $n}}')
serve niwa-list 1 "$TLIST"
expect "a kept instance name still on disk is not confirmed, though the topic's slug doesn't match it" '.verdict == "not_confirmed" and (.reason | test("directory"))' \
    "$(run teardown --topic kept-topic --holding "$KH")"
new_case teardown-fails
fail_with niwa-list 1 1 "boom"
expect "a failed listing read is not verified, never confirmed" '.status == "not_verified"' "$(run teardown --topic gone-topic)"

echo "== host and teardown pair by the kept identity =="
# Two holdings whose topics share their first 40 characters: niwa's slug is
# the same for both, so only the kept session name tells their jobs and
# rows apart (worker-join.sh).
P40=abcdefghij-abcdefghij-abcdefghij-abcdefgh
SL=abcdefghij_abcdefghij_abcdefghij_abcdefg
SA="$SL-$A8" SB="$SL-$B8"
DA=11111111-''1111-4111-8111-111111111111 DB=22222222-''2222-4222-8222-222222222222
PLIST=$(jq -nc --arg sa "$SA" --arg sb "$SB" --arg da "$DA" --arg db "$DB" \
    '[{name: ("ws+" + $sa), path: ("/w/ws+" + $sa), session_name: $sa, dispatch_id: $da},
      {name: ("ws+" + $sb), path: ("/w/ws+" + $sb), session_name: $sb, dispatch_id: $db}]')
HA=$(jq -nc --arg t "$P40-one" --arg sa "$SA" --arg da "$DA" '{worker: $t, identity: {session_name: $sa, dispatch_id: $da}}')
HB=$(jq -nc --arg t "$P40-two" --arg sb "$SB" --arg db "$DB" '{worker: $t, identity: {session_name: $sb, dispatch_id: $db}}')
CA=$(jq -nc --argjson h "$HB" '[$h.identity]') CB=$(jq -nc --argjson h "$HA" '[$h.identity]')
PH="$T/claude-prefix"
mkdir -p "$PH/jobs/""a0a0a0a0" "$PH/jobs/""b0b0b0b0"
jq -nc --arg n "$SA" '{name: $n, state: "done"}' > "$PH/jobs/""a0a0a0a0/state.json"
jq -nc --arg n "$SB" '{name: $n, state: "working"}' > "$PH/jobs/""b0b0b0b0/state.json"
new_case host-prefix-one
serve niwa-list 1 "$PLIST"
expect "a holding whose kept session's job finished reads found and stopped" ".state == \"found\" and .stopped == true and .path == \"/w/ws+$SA\"" \
    "$(DC_CLAUDE_HOME="$PH" run host --topic "$P40-one" --holding "$HA" --claimed "$CA")"
new_case host-prefix-two
serve niwa-list 1 "$PLIST"
expect "  ... its sibling sharing 40 characters, with a working job, reads found and not stopped" ".state == \"found\" and .stopped == false and .path == \"/w/ws+$SB\"" \
    "$(DC_CLAUDE_HOME="$PH" run host --topic "$P40-two" --holding "$HB" --claimed "$CB")"
new_case host-prefix-noid
mkdir -p "$PH/jobs/""b1b1b1b1" && jq -nc --arg n "$SB" '{name: $n, state: "done"}' > "$PH/jobs/""b1b1b1b1/state.json"
rm -rf "$PH/jobs/""b0b0b0b0"
serve niwa-list 1 "$PLIST"
expect "a holding with no kept identity whose topic matches two workers' finished jobs is not stopped" '.stopped == false' \
    "$(DC_CLAUDE_HOME="$PH" run host --topic "$P40-one")"
new_case host-bad-holding
expect "a holding that is not a JSON object is not verified" '.status == "not_verified"' "$(run host --topic x-y --holding '[1]')"
expect "  ... nor claimed identities that are not an array" '.status == "not_verified"' "$(run host --topic x-y --claimed '{}')"

echo "== leg =="
REQ_JSON='{"request_id":"req1","request_state":"open","legs":{"deliver":{"name":"deliver","disposition":"resolved","bound_child":"deliver-x","result":{"status":"success","summary":"done","payload":{"outcome":"merged","step":null}},"result_source":"promoted"},"work-on":{"name":"work-on","disposition":"resolved","bound_child":"w","result":{"status":"success","summary":"completed at done"},"result_source":"promoted","result_final_state":"done"},"refused":{"name":"refused","disposition":"resolved","bound_child":null,"result":{"status":"failure","summary":"refused","payload":{"outcome":"error","reason":"var-mismatch:TOPIC"}},"result_source":"refused"},"waiting":{"name":"waiting","disposition":"open","bound_child":"w2","result":null,"result_source":null}}}'
new_case leg-deliver
serve koto-request 1 "$REQ_JSON"
expect "a deliver leg carries its outcome" '.disposition == "resolved" and .result == "merged"' "$(run leg --return-path 'leg req1:deliver')"
grep -q '^koto request get req1$' "$CASE/log" && ok "the leg is read with koto request get" || bad "the leg is read with koto request get" "$(cat "$CASE/log")"
new_case leg-workon
serve koto-request 1 "$REQ_JSON"
expect "a work-on leg carries the engine's status and final state" '.result == "success at done"' "$(run leg --return-path 'leg req1:work-on')"
new_case leg-refused
serve koto-request 1 "$REQ_JSON"
expect "a refused leg carries its reason" '.result == "refused:var-mismatch:TOPIC"' "$(run leg --return-path 'leg req1:refused')"
new_case leg-source-refused
serve koto-request 1 "$REQ_JSON"
expect "the leg carries koto's result source, so a refusal reads as a leg spent early (shirabe#506)" '.source == "refused"' "$(run leg --return-path 'leg req1:refused')"
new_case leg-source-promoted
serve koto-request 1 "$REQ_JSON"
expect "a promoted result reads promoted" '.source == "promoted"' "$(run leg --return-path 'leg req1:deliver')"
new_case leg-bound
serve koto-request 1 "$REQ_JSON"
expect "an open leg with a bound child reads bound" '.disposition == "bound" and .result == ""' "$(run leg --return-path 'leg req1:waiting')"
new_case leg-missing
serve koto-request 1 '{"error":{"code":"request_not_found","message":"x"}}'
fail_with koto-request 1 2
expect "a request not on this host is not verified" '.status == "not_verified" and (.reason | test("not found on this host"))' "$(run leg --return-path 'leg req9:deliver')"
new_case leg-message
expect "a message return path makes no request-store read" '.status == "not_verified"' "$(run leg --return-path message)"
[ -s "$CASE/log" ] && bad "a message return path makes no call" "$(cat "$CASE/log")" || ok "a message return path makes no call"
new_case leg-bad
expect "an invalid request id reaches no command" '.status == "not_verified"' "$(run leg --return-path 'leg ../x:deliver')"
[ -s "$CASE/log" ] && bad "an invalid request id makes no call" || ok "an invalid request id makes no call"
# No private directory for the reads (TMPDIR can't be written to): every read
# fails closed with rd_deadline's own code, never as koto's "not found", and
# no command runs.
new_case leg-no-tmp
serve koto-request 1 "$REQ_JSON"
out=$(TMPDIR="$CASE/no-such-dir" run leg --return-path 'leg req1:deliver' 2>/dev/null)
expect "with no private directory a read fails closed, not as not found" '.status == "not_verified" and (.reason | test("exit 125"))' "$out"
[ -s "$CASE/log" ] && bad "with no private directory no read runs" "$(cat "$CASE/log")" || ok "with no private directory no read runs"

echo "== question (shirabe#2306) =="
QID=raiser-a/000000000002
new_case question-open
serve koto-history 1 '{"identity":"raiser-a/000000000002","open":true}'
expect "an open question reads open" '.kind == "question" and .status == "ok" and .open == true and .outcome == ""' "$(run question --identity "$QID")"
grep -q "^koto decisions history $QID\$" "$CASE/log" && ok "  ... with one koto decisions history read" || bad "  ... with one koto decisions history read" "$(cat "$CASE/log")"
for o in answered settled withdrawn; do
    new_case "question-$o"
    serve koto-history 1 "{\"identity\":\"$QID\",\"open\":false,\"answer\":{\"session\":\"s\",\"id\":3,\"outcome\":\"$o\",\"text\":\"x\"}}"
    expect "a question closed as $o reads closed, saying how" ".status == \"ok\" and .open == false and .outcome == \"$o\"" "$(run question --identity "$QID")"
done
new_case question-slow
serve koto-history 1 '{"identity":"raiser-a/000000000002","open":true}'
echo 4 > "$CASE/koto-history.sleep.1"
expect "a read past its deadline is unknown, not open or closed" '.status == "not_verified" and .reason == "timed out after 1s" and (has("open") | not)' "$(DL=1 run question --identity "$QID")"
new_case question-fails
fail_with koto-history 1 2 '{"code":"decision_not_found"}'
expect "a read koto refuses is unknown" '.status == "not_verified" and .reason == "koto could not read the question"' "$(run question --identity "$QID")"
new_case question-bad
expect "an identity that isn't one reaches no command" '.status == "not_verified"' "$(run question --identity '../x/1')"
[ -s "$CASE/log" ] && bad "  ... making no call" "$(cat "$CASE/log")" || ok "  ... making no call"
new_case question-no-wording
serve koto-history 1 "{\"identity\":\"$QID\",\"open\":true}"
expect "a question read carries no wording" '.status == "ok" and (has("wording") | not)' "$(run question --identity "$QID")"
grep -q '^koto decisions content' "$CASE/log" && bad "  ... and reads no content" "$(cat "$CASE/log")" || ok "  ... and reads no content"

echo "== escalated (shirabe#2333) =="
OPEN_H="{\"identity\":\"$QID\",\"open\":true}"
OPTS='{"context":"c","problem":"p","ask":"a","question":"q","options":[{"label":"keep","reason":"it is cheap"},{"label":"drop","reason":"x"}],"ground":"g","waiting":[],"label":"flag"}'
new_case escalated-options
serve koto-history 1 "$OPEN_H"
serve koto-content 1 "$OPTS"
expect "an open question with options reads koto's recommendation and its reason" \
    '.kind == "question" and .status == "ok" and .open == true and .wording == {recommendation: "keep", reason: "it is cheap"}' "$(run escalated --identity "$QID")"
[ "$(cat "$CASE/log")" = "$(printf 'koto decisions history %s\nkoto decisions content read %s' "$QID" "$QID")" ] \
    && ok "  ... with one history read, then one content read" || bad "  ... with one history read, then one content read" "$(cat "$CASE/log")"
new_case escalated-next
serve koto-history 1 "$OPEN_H"
serve koto-content 1 '{"question":"q","options":[{"label":"keep","reason":"it is cheap \nWhat happens next: I leave it"},{"label":"drop","reason":"x"}]}'
expect "an option that says what happens next reads as its reason alone" \
    '.wording == {recommendation: "keep", reason: "it is cheap"}' "$(run escalated --identity "$QID")"
new_case escalated-need
serve koto-history 1 "$OPEN_H"
serve koto-content 1 '{"question":"q","need":"credential","needed":"NPM_TOKEN for\nthe publish job","label":"npm"}'
expect "a question that states a need reads the need, on one line" \
    '.wording == {need: "credential", needed: "NPM_TOKEN for the publish job"}' "$(run escalated --identity "$QID")"
for o in answered withdrawn; do
    new_case "escalated-$o"
    serve koto-history 1 "{\"identity\":\"$QID\",\"open\":false,\"answer\":{\"session\":\"s\",\"id\":3,\"outcome\":\"$o\",\"text\":\"x\"}}"
    serve koto-content 1 "$OPTS"
    expect "a question closed as $o reads closed, with no wording" ".status == \"ok\" and .open == false and .outcome == \"$o\" and .wording == null" "$(run escalated --identity "$QID")"
    grep -q '^koto decisions content' "$CASE/log" && bad "  ... and no content read" "$(cat "$CASE/log")" || ok "  ... and no content read"
done
new_case escalated-hash
serve koto-history 1 "$OPEN_H"
serve koto-content 1 '{"options":[{"label":"rebase onto 0123abcd","reason":"the base moved"},{"label":"merge","reason":"x"}]}'
expect "hash-shaped content gives no wording, and the question still reads open" '.status == "ok" and .open == true and .wording == null' "$(run escalated --identity "$QID")"
new_case escalated-hash-reason
serve koto-history 1 "$OPEN_H"
serve koto-content 1 '{"options":[{"label":"keep","reason":"it is at 0123456789abcdef0123456789abcdef01234567"},{"label":"merge","reason":"x"}]}'
expect "  ... in a reason too" '.wording == null' "$(run escalated --identity "$QID")"
new_case escalated-content-fails
serve koto-history 1 "$OPEN_H"
fail_with koto-content 1 4 '{"code":"decision_not_found"}'
expect "a content read koto refuses gives no wording, not a refusal" '.status == "ok" and .open == true and .wording == null' "$(run escalated --identity "$QID")"
new_case escalated-content-incomplete
serve koto-history 1 "$OPEN_H"
serve koto-content 1 '{"code":"invalid_decision","command":"decisions content read","field":"identity","reason":"content_mismatch"}'
fail_with koto-content 1 2
expect "content koto refuses as incomplete gives no wording, and the question still reads open" '.status == "ok" and .open == true and .wording == null' "$(run escalated --identity "$QID")"
grep -qxF "koto decisions content read $QID" "$CASE/log" && ok "  ... with the content asked for" || bad "  ... with the content asked for" "$(cat "$CASE/log")"
new_case escalated-content-slow
CONTENT_HELD=$CASE
serve koto-history 1 "$OPEN_H"
serve koto-content 1 "$OPTS"
echo "$HANG" > "$CASE/koto-content.sleep.1"
DL=$HELD_DL later escalated --identity "$QID"
for junk in 'not json' '[1,2]' '{"options":[]}' '{"options":[{"label":"","reason":"r"},{"label":"b","reason":"s"}]}' '{"need":"credential"}' "$OPTS $OPTS"; do
    new_case escalated-junk
    serve koto-history 1 "$OPEN_H"
    serve koto-content 1 "$junk"
    expect "content that isn't a question's gives no wording: [${junk:0:40}]" '.status == "ok" and .wording == null' "$(run escalated --identity "$QID")"
done
new_case escalated-history-fails
fail_with koto-history 1 2 '{"code":"decision_not_found"}'
expect "a history read koto refuses is unknown, as for question" '.kind == "question" and .status == "not_verified" and .reason == "koto could not read the question"' "$(run escalated --identity "$QID")"
grep -q '^koto decisions content' "$CASE/log" && bad "  ... and reads no content" "$(cat "$CASE/log")" || ok "  ... and reads no content"
new_case escalated-history-slow
serve koto-history 1 "$OPEN_H"
echo 4 > "$CASE/koto-history.sleep.1"
expect "a history read past its deadline is unknown" '.status == "not_verified" and .reason == "timed out after 1s"' "$(DL=1 run escalated --identity "$QID")"
new_case escalated-bad
expect "an identity that isn't one reaches no command" '.status == "not_verified"' "$(run escalated --identity '-x/000000000001')"
[ -s "$CASE/log" ] && bad "  ... making no call" "$(cat "$CASE/log")" || ok "  ... making no call"

echo "== inventory =="
# A real clone in a temp instance. ls-remote is served; every other git call
# runs the real git. Contents reads are keyed by path.
I="$T/inst"; RP="$I/repo"; mkdir -p "$RP"
g() { git -C "$RP" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1; }
g init -q -b main; g remote add origin https://github.com/acme/widgets.git
echo base > "$RP/x.txt"; echo keep > "$RP/k.txt"; g add -A; g commit -qm base
MAIN=$(git -C "$RP" rev-parse HEAD)
g checkout -qb pushed; echo p > "$RP/p.txt"; g add -A; g commit -qm p; PUSHED=$(git -C "$RP" rev-parse HEAD)
g checkout -q main; g checkout -qb deleted; echo d > "$RP/d.txt"; g add -A; g commit -qm d
g checkout -q main; g checkout -qb squashed; echo S > "$RP/x.txt"; g add -A; g commit -qm s
SBLOB=$(git -C "$RP" rev-parse squashed:x.txt)
g checkout -q main
echo changed > "$RP/k.txt"                       # a modified tracked file: unique
echo same > "$RP/landed.txt"                      # untracked, content on main: not unique
echo mine > "$RP/mine.txt"                        # untracked, unique
ln -s /etc/hostname "$RP/link-out"                # a symlink: listed, not read
g worktree add -q "$T/outside-wt" -b wt           # a worktree outside the instance
LANDED=$(git -C "$RP" hash-object --no-filters landed.txt)
# mktree REPO COMMIT [EXTRA-PATH SHA ...] -- the git/trees?recursive=1
# response for COMMIT, with extra path/blob pairs added, served on every call.
mktree() {
    local repo=$1 commit=$2
    shift 2
    { git -C "$repo" ls-tree -r "$commit" | awk -F'\t' '{ split($1, m, " "); print m[3] "\t" $2 }'
      while [ $# -ge 2 ]; do printf '%s\t%s\n' "$2" "$1"; shift 2; done
    } | jq -Rsc '{truncated: false, tree: [split("\n")[] | select(length > 0) | split("\t") | {path: .[1], type: "blob", sha: .[0]}]}' \
      > "$CASE/tree.out.all"
}
inv_case() {
    new_case "$1"
    printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n%s\trefs/heads/pushed\n' "$MAIN" "$MAIN" "$PUSHED" > "$CASE/ls-remote.out.1"
    # The default branch as GitHub has it: main, with the squashed branch's
    # x.txt landed and landed.txt added.
    mktree "$RP" "$MAIN" x.txt "$SBLOB" landed.txt "$LANDED"
}
od -An -tx1 < "$RP/.git/index" > "$T/idx-before"
inv_case inventory
out=$(run inventory --path "$I")
expect "the inventory is taken" '.kind == "inventory" and .status == "ok" and .taken == true' "$out"
expect "a branch deleted on the remote is unique" '[.items[] | select(.kind == "commit") | .path] | index("branch deleted") != null' "$out"
expect "a pushed branch is not unique" '[.items[] | select(.kind == "commit") | .path] | index("branch pushed") == null' "$out"
expect "a squash-landed branch is not unique" '[.items[] | select(.kind == "commit") | .path] | index("branch squashed") == null' "$out"
expect "a modified tracked file is unique" '[.items[] | .path] | index("k.txt") != null' "$out"
expect "an untracked file whose content is on main is not unique" '[.items[] | .path] | index("landed.txt") == null' "$out"
expect "an untracked unique file is listed" '[.items[] | .path] | index("mine.txt") != null' "$out"
expect "a symlink is listed, not read" '[.items[] | .path] | any(startswith("link-out (symlink"))' "$out"
expect "a worktree outside the instance is listed, not read" '[.items[] | select(.kind == "worktree")] | length == 1' "$out"
expect "paths are clone-relative" '[.items[] | .clone, .path] | all(startswith("/") | not)' "$out"
ALOG="$CASE/log"
grep -qE '^git .* (fetch|pull|push|checkout|commit|reset|add|stash|gc|update-index|update-ref|config [^-]|config --(add|unset|replace))( |$)' "$ALOG" && bad "the inventory never writes in the clone" "$(grep -E ' (fetch|pull|push|checkout|commit|reset|add) ' "$ALOG")" || ok "the inventory never writes in the clone"
unlocked=$(grep -E '^git ' "$ALOG" | grep -vE -- '--no-optional-locks -c core\.fsmonitor= -c core\.hooksPath=/dev/null -c protocol\.allow=never')
grep -q . <<<"$unlocked" && bad "every in-clone git call is lock-free and hook-free" "$(grep -E '^git ' "$ALOG" | grep -v -- '--no-optional-locks')" || ok "every in-clone git call is lock-free and hook-free"
grep -q 'hash-object --no-filters --stdin-paths' "$ALOG" && ! grep -qE 'hash-object.* -w( |$)' "$ALOG" && ok "hash-object runs unfiltered and never writes" || bad "hash-object runs unfiltered and never writes"
grep -qE '^git .* status( |$)' "$ALOG" && bad "git status is never run" || ok "git status is never run"
[ "$(cat "$T/idx-before")" = "$(od -An -tx1 < "$RP/.git/index")" ] && ok "the clone's index is untouched" || bad "the clone's index is untouched"

# A private repository: https answers only with the gh login's credential, so
# the clone reads as it would in a public one.
inv_case inventory-private
: > "$CASE/private"
out=$(run inventory --path "$I")
expect "a private clone's remote refs read through the gh login" '.status == "ok" and ([.items[] | select(.kind == "unchecked")] | length == 0)' "$out"
expect "a private clone is judged by content like any other" '[.items[] | select(.kind == "commit") | .path] | (index("branch deleted") != null and index("branch pushed") == null)' "$out"
grep -q '^gh auth git-credential get$' "$CASE/log" && ok "the inventory authenticates with the gh login" || bad "the inventory authenticates with the gh login" "$(cat "$CASE/log")"
# The gh login can't read it: the clone is unchecked with git's reason, never
# judged, even though the clone's own credential helper would answer.
inv_case inventory-private-denied
: > "$CASE/private"; : > "$CASE/gh-auth-fail"
git -C "$RP" config credential.helper "!f() { touch '$CASE/clone-helper-ran'; echo password=gh-login-token; }; f"
out=$(run inventory --path "$I")
git -C "$RP" config --unset credential.helper
expect "a private clone the gh login can't read is unchecked, saying why" '.items | any(.kind == "unchecked" and .clone == "repo" and (.path | test("^remote refs could not be read: fatal: (could not read Username|unable to get password)")))' "$out"
expect "an unread private clone lists no verdict on its commits" '[.items[] | select(.kind == "commit")] | length == 0' "$out"
[ -e "$CASE/clone-helper-ran" ] && bad "the clone's own credential helper never runs" || ok "the clone's own credential helper never runs"
# The refs read runs past its deadline: unchecked, naming the timeout.
inv_case inventory-refs-late
REFS_HELD=$CASE
echo "$HANG" > "$CASE/ls-remote.sleep.1"
DL=$HELD_DL later inventory --path "$I"

new_case inventory-missing
expect "a missing instance directory: inventory not taken" '.status == "not_verified" and (.reason | test("not found"))' "$(run inventory --path "$T/no-such-instance")"
mkdir -p "$T/linkdir-target"; ln -s "$T/linkdir-target" "$T/linked-instance"
new_case inventory-symlinked
expect "a symlinked instance path is not followed" '.status == "not_verified"' "$(run inventory --path "$T/linked-instance")"
# No temporary file can be made: the inventory isn't taken, and its cleanup
# never globs the caller's directory (an empty name's ".*" is every dotfile).
new_case inventory-no-tmp
mkdir -p "$CASE/cwd"; : > "$CASE/cwd/.keep-me"
out=$(cd "$CASE/cwd" && TMPDIR="$CASE/no-such-dir" run inventory --path "$I" 2>/dev/null)
expect "with no temporary file the inventory is not taken" '.status == "not_verified" and (.reason | test("temporary file"))' "$out"
[ -e "$CASE/cwd/.keep-me" ] && ok "with no temporary file nothing in the caller's directory is removed" || bad "with no temporary file nothing in the caller's directory is removed"
new_case inventory-no-remote
I2="$T/inst2"; mkdir -p "$I2/r"; git -C "$I2/r" init -q; git -C "$I2/r" remote add origin https://gitlab.example/x/y.git
expect "a clone with no github.com origin is marked unchecked" '.items | any(.kind == "unchecked")' "$(run inventory --path "$I2")"
# count A B [-w] -- the integers A..B, one per line (seq isn't a declared tool);
# -w pads them to B's width.
count() { local i=$1 w=""; [ "${3-}" = -w ] && w=${#2}; while [ "$i" -le "$2" ]; do if [ -n "$w" ]; then printf "%0${w}d\n" "$i"; else echo "$i"; fi; i=$((i + 1)); done; }

echo "== inventory: panel cases =="
# A clean filter the clone's config names must never run.
I3="$T/inst3"; R3="$I3/repo"; mkdir -p "$R3"
g3() { git -C "$R3" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g3 init -q -b main; g3 remote add origin https://github.com/acme/widgets.git
printf '*.txt filter=probe\n' > "$R3/.gitattributes"; echo a > "$R3/a.txt"
g3 add -A; g3 commit -qm a
M3=$(git -C "$R3" rev-parse HEAD)
g3 checkout -q --detach                          # a detached HEAD with its own commit
echo det > "$R3/det.md"; g3 add det.md; g3 commit -qm det
echo stashme > "$R3/s.md"; g3 add s.md; g3 stash -q
mkdir -p "$R3/.claude/worktrees"; g3 worktree add -q "$R3/.claude/worktrees/deep" -b deep "$M3"
echo deepwork > "$R3/.claude/worktrees/deep/work.md"
mkdir -p "$R3/vendor/inner"; git -C "$R3/vendor/inner" init -q; git -C "$R3/vendor/inner" remote add origin https://github.com/acme/inner.git
echo inner > "$R3/vendor/inner/i.md"
# Last: a clean filter the clone's config names, and a same-size edit under
# it, so git has to hash the file to see the change.
git -C "$R3" config filter.probe.clean "touch $T/FILTER-RAN; cat"
git -C "$R3" config filter.probe.required true
sleep 1; echo c > "$R3/a.txt"
rm -f "$T/FILTER-RAN"
# And an fsmonitor hook it names, which must never run either: every read
# turns fsmonitor off.
printf '#!/bin/sh\ntouch %s/FSMONITOR-RAN\n' "$T" > "$T/fsmonitor.sh"; chmod +x "$T/fsmonitor.sh"
git -C "$R3" config core.fsmonitor "$T/fsmonitor.sh"
# A control: git status does run the hook, so its absence below means the
# read turned it off.
git -C "$R3" status >/dev/null 2>&1
[ -e "$T/FSMONITOR-RAN" ] && ok "control: git status runs the clone's fsmonitor hook" || bad "control: git status runs the clone's fsmonitor hook" ""
rm -f "$T/FSMONITOR-RAN" "$T/FILTER-RAN"
new_case inventory-probe
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M3" "$M3" > "$CASE/ls-remote.out.1"
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M3" "$M3" > "$CASE/ls-remote.out.2"
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M3" "$M3" > "$CASE/ls-remote.out.3"
mktree "$R3" "$M3"
out=$(run inventory --path "$I3")
[ ! -e "$T/FILTER-RAN" ] && ok "a clean filter the clone's config names never runs" || bad "a clean filter the clone's config names never runs" "$out"
[ ! -e "$T/FSMONITOR-RAN" ] && ok "an fsmonitor hook the clone's config names never runs" || bad "an fsmonitor hook the clone's config names never runs" "$out"
expect "a same-size edit under a filter is still found" '[.items[] | .path] | index("a.txt") != null' "$out"
expect "a detached HEAD's commit is unique" '[.items[] | select(.kind == "commit") | .path] | index("detached HEAD") != null' "$out"
expect "a stash is listed" '[.items[] | .path] | any(startswith("stash ("))' "$out"
expect "a worktree deep inside the instance is walked" '[.items[] | select(.clone | test("worktrees/deep")) | .path] | index("work.md") != null' "$out"
expect "a nested repository is walked as a clone" '[.items[] | select(.clone | test("vendor/inner"))] | length > 0' "$out"

# Clones are read by a pool of background jobs (shirabe#750): one job at a
# time and the default eight list the same items in the same order, the
# worktree and the nested repository found during the walk included.
pool_case() {
    new_case "$1"
    for k in 1 2 3; do printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M3" "$M3" > "$CASE/ls-remote.out.$k"; done
    mktree "$R3" "$M3"
}
pool_case inventory-serial
SER=$(RECONCILE_INV_PARALLEL=1 run inventory --path "$I3" | jq -c 'del(.read_at)')
pool_case inventory-pool
POOL=$(run inventory --path "$I3" | jq -c 'del(.read_at)')
if [ -n "$SER" ] && [ "$SER" = "$POOL" ]; then ok "the pool lists what a serial read does"; else bad "the pool lists what a serial read does" "serial: $SER | pool: $POOL"; fi

# The default branch's tree is read only when something is compared with it
# (shirabe#750): never for a clean clone, once for one with a changed file,
# and a deleted file still counts as changed.
I6="$T/inst6"; R6="$I6/clean"; mkdir -p "$R6"
g6() { git -C "$R6" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g6 init -q -b main; g6 remote add origin https://github.com/acme/widgets.git
echo a > "$R6/a.txt"; echo b > "$R6/b.txt"; g6 add -A; g6 commit -qm a
M6=$(git -C "$R6" rev-parse HEAD)
lazy_case() {
    new_case "$1"
    printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M6" "$M6" > "$CASE/ls-remote.out.1"
    mktree "$R6" "$M6"
}
tree_reads() { cat "$CASE/.n.tree" 2>/dev/null || echo 0; }
lazy_case inventory-lazy-clean
out=$(run inventory --path "$I6")
expect "a clean clone lists nothing" '.status == "ok" and (.items | length) == 0' "$out"
[ "$(tree_reads)" = 0 ] && ok "a clean clone: the default branch's tree is not read" || bad "a clean clone: the default branch's tree is not read" "$(tree_reads) reads"
# The same clone as it stands now, its refs read taking 6s as on a loaded
# runner (shirabe#2091). A copy, since the cases below change the clone.
cp -R "$I6" "$T/inst6-slow"
lazy_case inventory-lazy-clean-slow
LAZY_SLOW=$CASE
echo 6 > "$CASE/ls-remote.sleep.1"
later inventory --path "$T/inst6-slow"
echo edited >> "$R6/a.txt"
lazy_case inventory-lazy-dirty
out=$(run inventory --path "$I6")
expect "a modified file in it is unique" '[.items[] | .path] | index("a.txt") != null' "$out"
[ "$(tree_reads)" = 1 ] && ok "a modified file: the tree is read once" || bad "a modified file: the tree is read once" "$(tree_reads) reads"
g6 checkout -- a.txt; rm "$R6/b.txt"
lazy_case inventory-lazy-deleted
out=$(run inventory --path "$I6")
expect "a deleted file in it is listed" '[.items[] | .path] | index("b.txt (deleted)") != null' "$out"
[ "$(tree_reads)" = 1 ] && ok "a deleted file: the tree is read once" || bad "a deleted file: the tree is read once" "$(tree_reads) reads"

# Truncation: more clones than the cap, the last one holding the only work.
I4="$T/inst4"; mkdir -p "$I4"
for k in $(count 1 21 -w); do
    git -C "$I4" init -q -b main "r$k" >/dev/null 2>&1
    git -C "$I4/r$k" remote add origin https://github.com/acme/widgets.git
done
echo late > "$I4/r21/late.txt"
new_case inventory-cap
for k in $(count 1 21); do printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M3" > "$CASE/ls-remote.out.$k"; done
mktree "$R3" "$M3"
out=$(run inventory --path "$I4")
expect "past the clone cap the inventory says truncated" '.truncated == true' "$out"
rep=$(jq -nc --argjson inv "$out" '{schema: "coordinate-reconcile-facts/v1", scope: {kind: "roadmap", name: "d", repo: "acme/widgets"},
  record: {written: "2026-09-26T10:00:00Z"}, reconciled_at: "2026-09-27T10:00:00Z", reasoning: null, unparseable: [], side_effects: [], deferrals: [],
  holdings: [{row: {worker: "w", pull_request: "none yet"}, refused: null, facts: [{kind: "host", status: "ok", state: "found"}, $inv]}]}' \
  | bash "$HERE/reconcile-report.sh" md)
grep -q 'not everything was read' <<<"$rep" && ok "a truncated empty inventory never reads 'nothing unique found'" || bad "a truncated empty inventory never reads 'nothing unique found'" "$rep"

# Many live refs: a pushed branch whose own ref sorts late is still pushed.
I5="$T/inst5"; R5="$I5/repo"; mkdir -p "$R5"
git -C "$R5" init -q -b main; git -C "$R5" remote add origin https://github.com/acme/widgets.git
echo a > "$R5/a"; git -C "$R5" add -A; git -C "$R5" -c user.email=t@e -c user.name=t commit -qm a
M5=$(git -C "$R5" rev-parse HEAD)
git -C "$R5" checkout -qb feature; echo f > "$R5/f"; git -C "$R5" add -A; git -C "$R5" -c user.email=t@e -c user.name=t commit -qm f
F5=$(git -C "$R5" rev-parse HEAD); git -C "$R5" checkout -q main
new_case inventory-refs
{ printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M5"
  for k in $(count 1 600); do printf '%040x\trefs/pull/%s/head\n' "$k" "$k"; done
  printf '%s\trefs/heads/feature\n' "$F5"; } > "$CASE/ls-remote.out.1"
mktree "$R5" "$M5"
out=$(run inventory --path "$I5")
expect "a pushed branch is pushed however many refs the remote has" '[.items[] | select(.kind == "commit")] | length == 0' "$out"

echo "== inventory: what git status would hide =="
I6="$T/inst6"; R6="$I6/repo"; mkdir -p "$R6"
g6() { git -C "$R6" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g6 init -q -b main; g6 remote add origin https://github.com/acme/widgets.git
for f in staged.txt skip.txt assume.txt same.txt; do echo orig > "$R6/$f"; done
printf 'build/\n' > "$R6/.gitignore"
g6 add -A; g6 commit -qm base
M6=$(git -C "$R6" rev-parse HEAD)
g6 tag -a -m t local-tag; echo tagged > "$R6/t.md"; g6 add t.md; g6 commit -qm t; g6 tag only-tag; g6 reset -q --hard "$M6"
g6 tag -d local-tag
echo staged-only > "$R6/staged.txt"; g6 add staged.txt; echo orig > "$R6/staged.txt"   # MM: index differs, file restored
g6 update-index --skip-worktree skip.txt; echo edited > "$R6/skip.txt"
g6 update-index --assume-unchanged assume.txt; echo edited > "$R6/assume.txt"
mkdir -p "$R6/build/deps/deeper/other"; OTH="$R6/build/deps/deeper/other"
git -C "$OTH" init -q -b main; git -C "$OTH" remote add origin https://github.com/acme/other.git
echo o > "$OTH/o.md"; git -C "$OTH" add -A; git -C "$OTH" -c user.email=t@e -c user.name=t commit -qm o
new_case inventory-hidden
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M6" "$M6" > "$CASE/ls-remote.out.all"
mktree "$R6" "$M6"
# The other clone lacks GitHub's main commit: GitHub doesn't know its own
# main tip either (compare answers 404), so its commit is unique.
for n in 1 2 3; do fail_with compare $n 1 "gh: Not Found (HTTP 404)"; done
out=$(run inventory --path "$I6")
expect "a staged change whose file was restored is unique" '[.items[] | .path] | index("staged.txt") != null' "$out"
expect "an edit to a skip-worktree file is unique" '[.items[] | .path] | index("skip.txt") != null' "$out"
expect "an edit to an assume-unchanged file is unique" '[.items[] | .path] | index("assume.txt") != null' "$out"
expect "an unchanged tracked file is not listed" '[.items[] | .path] | index("same.txt") == null' "$out"
expect "a commit reachable only from a local tag is unique" '[.items[] | select(.kind == "commit") | .path] | index("tag only-tag") != null' "$out"
expect "a clone deep inside an ignored directory is walked" '[.items[] | select(.clone | test("build/deps/deeper/other")) | select(.kind == "commit")] | length == 1' "$out"
grep -qE '^git .* status( |$)' "$CASE/log" && bad "no git status anywhere" || ok "no git status anywhere"

echo "== inventory: containment =="
I7="$T/inst7"; mkdir -p "$I7" "$T/elsewhere"
git -C "$T/elsewhere" init -q real
ln -s "$T/elsewhere/real/.git" "$I7/.git-link-target" 2>/dev/null
mkdir -p "$I7/r"; ln -s "$T/elsewhere/real/.git" "$I7/r/.git"
new_case inventory-gitlink
out=$(run inventory --path "$I7")
expect "a clone whose .git is a symlink out of the instance is unchecked" '.items | any(.kind == "unchecked" and (.path | test("symlink")))' "$out"
# The clone search, the one read whose lateness changes this answer, takes 6s.
new_case inventory-gitlink-slow
GITLINK_SLOW=$CASE
mkdir -p "$CASE/bin"
printf '#!/bin/sh\nsleep 6\nexec "%s" "$@"\n' "$(command -v find)" > "$CASE/bin/find"; chmod +x "$CASE/bin/find"
PATH="$CASE/bin:$PATH" later inventory --path "$I7"
I8="$T/inst8"; mkdir -p "$I8/r" "$T/wt-elsewhere"
git -C "$I8/r" init -q -b main; git -C "$I8/r" remote add origin https://github.com/acme/widgets.git
git -C "$I8/r" config core.worktree "$T/wt-elsewhere"
new_case inventory-coreworktree
printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M6" > "$CASE/ls-remote.out.all"
mktree "$R6" "$M6"
out=$(run inventory --path "$I8")
expect "a clone whose working tree is set outside is unchecked" '.items | any(.kind == "unchecked" and (.path | test("core.worktree")))' "$out"
# Its rev-parse reads take 6s each (shirabe#1837).
new_case inventory-coreworktree-slow
COREWT_SLOW=$CASE
printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M6" > "$CASE/ls-remote.out.all"
mktree "$R6" "$M6"
echo 6 > "$CASE/git-rev-parse.sleep"
later inventory --path "$I8"

echo "== inventory: round-3 cases =="
I9="$T/inst9"; R9="$I9/repo"; mkdir -p "$R9"
g9() { git -C "$R9" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g9 init -q -b main; g9 remote add origin https://github.com/acme/widgets.git
printf 'a\n' > "$R9/keep.txt"; printf 'a\n' > "$R9/gone.txt"; printf 'a\n' > "$R9/	lead.txt"; printf 'a\n' > "$R9/trail.txt	"
ln -s keep.txt "$R9/link"
printf 'ignored/\n' > "$R9/.gitignore"
g9 add -A; g9 commit -qm base
M9=$(git -C "$R9" rev-parse HEAD)
g9 rm -q gone.txt                                   # a staged deletion
printf 'b\n' > "$R9/	lead.txt"; printf 'b\n' > "$R9/trail.txt	"   # edits to tab-edged paths
D="$R9/ignored/a/b/c/d/e/f/g/h/deep"; mkdir -p "$D"
git -C "$D" init -q -b main; git -C "$D" remote add origin https://github.com/acme/deep.git
echo z > "$D/z.md"; git -C "$D" add -A; git -C "$D" -c user.email=t@e -c user.name=t commit -qm z

new_case inventory-r3
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M9" "$M9" > "$CASE/ls-remote.out.all"
# GitHub truncated the tree: it holds keep.txt and link only, so gone.txt
# has to be asked of the contents API, which says it's on main.
git -C "$R9" ls-tree -r "$M9" | awk -F'\t' '$2 == "keep.txt" || $2 == "link" { split($1, m, " "); print m[3] "\t" $2 }' \
  | jq -Rsc '{truncated: true, tree: [split("\n")[] | select(length > 0) | split("\t") | {path: .[1], type: "blob", sha: .[0]}]}' > "$CASE/tree.out.all"
printf '{"sha":"%s"}' "$(git -C "$R9" rev-parse "$M9:gone.txt")" > "$CASE/contents@$M9@gone.txt"
out=$(run inventory --path "$I9")
expect "a staged deletion is found when the tree is truncated" '[.items[] | .path] | index("gone.txt (deleted)") != null' "$out"
expect "an edit to a path with a leading tab is found" '[.items[] | .path] | index("\tlead.txt") != null' "$out"
expect "an edit to a path with a trailing tab is found" '[.items[] | .path] | index("trail.txt\t") != null' "$out"
expect "an unchanged tracked symlink is not listed" '[.items[] | .path] | any(startswith("link")) | not' "$out"
expect "a clone ten levels down inside an ignored directory is walked" '[.items[] | select(.clone | test("ignored/a/b/c/d/e/f/g/h/deep"))] | length > 0' "$out"
grep -q '^git .* -C / .*ls-remote' "$CASE/log" && ok "ls-remote runs outside any repository" || bad "ls-remote runs outside any repository" "$(grep ls-remote "$CASE/log")"

new_case inventory-hang
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M9" "$M9" > "$CASE/ls-remote.out.all"
mktree "$R9" "$M9"
# A git that hangs on ls-files: the clone is unchecked, never empty.
LSFILES_HELD=$CASE
echo "$HANG" > "$CASE/git-ls-files.sleep"
DL=$HELD_DL later inventory --path "$I9"

echo "== inventory: parallel waves =="
# Clones are read in parallel; the items must come out as a serial read
# lists them, including a linked worktree inside the instance (read in a
# later wave than its repository, reusing that repository's remote reads), a
# second clone, and a tag at a live id next to one that isn't.
I12="$T/inst12"; R12="$I12/a"; mkdir -p "$R12"
g12() { git -C "$R12" -c user.email=t@example.com -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g12 init -q -b main; g12 remote add origin https://github.com/acme/widgets.git
echo a > "$R12/a.txt"; g12 add -A; g12 commit -qm a
M12=$(git -C "$R12" rev-parse HEAD)
g12 tag live-tag
g12 checkout -qb side; echo s > "$R12/s.txt"; g12 add -A; g12 commit -qm s; g12 tag moved-tag; g12 checkout -q main
printf '.wt/\n' >> "$R12/.git/info/exclude"
g12 worktree add -q "$R12/.wt/w" side
echo wt > "$R12/.wt/w/wt-only.txt"
echo mine > "$R12/mine.txt"
git clone -q "$R12" "$I12/b" 2>/dev/null; git -C "$I12/b" remote set-url origin https://github.com/acme/widgets.git
echo b > "$I12/b/b-only.txt"
new_case inventory-parallel
# moved-tag is on the remote at main; the clone has it on side's commit.
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n%s\trefs/tags/live-tag\n%s\trefs/tags/moved-tag\n' "$M12" "$M12" "$M12" "$M12" > "$CASE/ls-remote.out.all"
mktree "$R12" "$M12"
ser=$(RECONCILE_INV_PARALLEL=1 run inventory --path "$I12" | jq -c .items)
par=$(run inventory --path "$I12" | jq -c .items)
par2=$(RECONCILE_INV_PARALLEL=2 run inventory --path "$I12" | jq -c .items)
[ "$ser" = "$par" ] && ok "the default waves list what a serial read lists" || bad "the default waves list what a serial read lists" "serial $ser | parallel $par"
[ "$ser" = "$par2" ] && ok "waves of two list what a serial read lists" || bad "waves of two list what a serial read lists" "serial $ser | parallel $par2"
expect "the worktree's own file is listed" '[.[] | .path] | index("wt-only.txt") != null' "$par"
expect "a branch is listed once, not once per worktree" '[.[] | select(.kind == "commit" and .path == "branch side")] | length == 1' "$par"
expect "a moved tag is listed" '[.[] | .path] | index("tag moved-tag") != null' "$par"
expect "a tag at a live id is not listed" '[.[] | .path] | index("tag live-tag") == null' "$par"
walk=$(RECONCILE_TIP_LOOKUP=0 run inventory --path "$I12" | jq -c .items)
[ "$walk" = "$par" ] && ok "the tip lookup lists what walking every tip lists" || bad "the tip lookup lists what walking every tip lists" "walk $walk | lookup $par"
# A read that runs past its deadline lists its clone unchecked, so the listing
# comparisons above hold only while no read is late. This case isn't about a
# late read: the first refs read of the same fixture takes 7s, well inside the
# 60s deadline run gives it, and the default waves must still list what the
# serial read did. At a deadline under 7s it fails (shirabe#1871).
new_case inventory-parallel-late
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n%s\trefs/tags/live-tag\n%s\trefs/tags/moved-tag\n' "$M12" "$M12" "$M12" "$M12" > "$CASE/ls-remote.out.all"
mktree "$R12" "$M12"
echo 7 > "$CASE/ls-remote.sleep.1"
late=$(run inventory --path "$I12" | jq -c .items)
[ "$ser" = "$late" ] && ok "the default waves list what a serial read lists, one clone's read taking 7s" || bad "the default waves list what a serial read lists, one clone's read taking 7s" "serial $ser | late $late"

# The cap on GitHub compare reads binds: three clones of sixteen tips each,
# against a remote main none of them has, so every tip asks one compare read
# (48 against the cap of 40). A serial read spends the cap first come; waves
# split it across their jobs. Either way the run reads no more than the cap
# and says truncated.
ICAP="$T/inst-cap"; mkdir -p "$ICAP"
for c in c1 c2 c3; do
    RCAP="$ICAP/$c"; mkdir -p "$RCAP"
    git -C "$RCAP" init -q -b main; git -C "$RCAP" remote add origin https://github.com/acme/widgets.git
    echo "$c" > "$RCAP/a"; git -C "$RCAP" add -A; git -C "$RCAP" -c user.email=t@e -c user.name=t commit -qm "$c"
    for b in $(count 1 15); do git -C "$RCAP" branch "b$b"; done
done
FAKECAP=feedfeedfeedfeedfeedfeedfeedfeedfeedfeed
for par in 1 8; do
    new_case "inventory-compare-cap-$par"
    printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$FAKECAP" "$FAKECAP" > "$CASE/ls-remote.out.all"
    mktree "$ICAP/c1" HEAD
    out=$(RECONCILE_INV_PARALLEL=$par run inventory --path "$ICAP")
    n=$(grep -c '/compare/' "$CASE/log")
    expect "compare cap, waves of $par: the inventory says truncated" '.truncated == true' "$out"
    [ "$n" -le 40 ] && ok "compare cap, waves of $par: at most 40 compare reads ($n)" || bad "compare cap, waves of $par: at most 40 compare reads" "$n"
    if [ "$par" = 1 ]; then
        [ "$n" = 40 ] && ok "compare cap, serially: the whole cap is spent" || bad "compare cap, serially: the whole cap is spent" "$n"
    fi
done

I10="$T/inst10"; R10="$I10/repo"; mkdir -p "$R10"
git -C "$R10" init -q -b main; git -C "$R10" remote add origin https://github.com/acme/widgets.git
echo a > "$R10/a"; git -C "$R10" add -A; git -C "$R10" -c user.email=t@e -c user.name=t commit -qm a
M10=$(git -C "$R10" rev-parse HEAD)
for k in $(count 1 230); do echo "$k" > "$R10/u$k.md"; done
new_case inventory-items-cap
printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M10" > "$CASE/ls-remote.out.all"
mktree "$R10" "$M10"
out=$(run inventory --path "$I10")
expect "past the item and file caps the inventory says truncated" '.truncated == true and (.items | length) <= 200' "$out"

new_case inventory-find-late
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M9" "$M9" > "$CASE/ls-remote.out.all"
mktree "$R9" "$M9"
mkdir -p "$T/slowfind"
printf '#!/bin/sh\nsleep 30\n' > "$T/slowfind/find"; chmod +x "$T/slowfind/find"
out=$(STUB_LOG="$CASE/log" STUB_DIR="$CASE" PATH="$T/slowfind:$T/bin:$PATH" RECONCILE_READ_DEADLINE=2 "$BASH" "$S" inventory --path "$I9" 2>/dev/null)
expect "a clone search that runs late is truncated and unchecked, never empty" '.truncated == true and (.items | any(.kind == "unchecked" and (.path | test("timed out"))))' "$out"

I11="$T/inst11"; mkdir -p "$I11/target/x" "$I11/node_modules/y"
for d in target/x node_modules/y; do
    git -C "$I11/$d" init -q -b main; git -C "$I11/$d" remote add origin https://github.com/acme/widgets.git
    echo w > "$I11/$d/w.md"
done
new_case inventory-no-prune
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M9" "$M9" > "$CASE/ls-remote.out.all"
mktree "$R9" "$M9"
out=$(run inventory --path "$I11")
expect "clones under target/ and node_modules/ are walked" '([.items[] | .clone] | index("target/x") != null) and ([.items[] | .clone] | index("node_modules/y") != null)' "$out"

I12="$T/inst12"; R12="$I12/repo"; mkdir -p "$R12"
git -C "$R12" init -q -b main; git -C "$R12" remote add origin https://github.com/acme/widgets.git
for k in $(count 1 150); do echo "$k" > "$R12/t$k.md"; done
git -C "$R12" add -A; git -C "$R12" -c user.email=t@e -c user.name=t commit -qm a
M12=$(git -C "$R12" rev-parse HEAD)
for k in $(count 1 150); do echo "x$k" > "$R12/t$k.md"; done
for k in $(count 1 100); do echo "$k" > "$R12/u$k.md"; done
new_case inventory-item-cap-only
printf 'ref: refs/heads/main\tHEAD\n%s\trefs/heads/main\n' "$M12" > "$CASE/ls-remote.out.all"
mktree "$R12" "$M12"
out=$(run inventory --path "$I12")
expect "past 200 listed items (under the file cap) the inventory says truncated" '.truncated == true and (.items | length) == 200' "$out"

echo "== inventory: a clone that hasn't fetched =="
# GitHub has moved on: its main (X13) and its "extended" branch (Y13) are
# commits this clone never fetched. The clone's main is behind GitHub's; its
# "extended" was pushed and then extended from elsewhere; "sq" was
# squash-merged into X13 and deleted; "unpushed" exists nowhere else.
I13="$T/inst13"; R13="$I13/repo"; mkdir -p "$R13"
g13() { git -C "$R13" -c user.email=t@e -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g13 init -q -b main; g13 remote add origin https://github.com/acme/widgets.git
echo 1 > "$R13/a.txt"; g13 add -A; g13 commit -qm base
M13=$(git -C "$R13" rev-parse HEAD)
g13 checkout -q -b extended; echo e > "$R13/e.txt"; g13 add -A; g13 commit -qm e
E13=$(git -C "$R13" rev-parse HEAD)
g13 checkout -q -b sq main; echo 2 > "$R13/a.txt"; g13 commit -qam sq
S13=$(git -C "$R13" rev-parse HEAD)
g13 checkout -q -b unpushed main; echo u > "$R13/u.txt"; g13 add -A; g13 commit -qm u
g13 checkout -q main
X13=9999999999999999999999999999999999999999
Y13=8888888888888888888888888888888888888888
new_case inventory-stale
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n%s\trefs/heads/extended\n' "$X13" "$X13" "$Y13" > "$CASE/ls-remote.out.all"
mktree "$R13" "$M13" a.txt "$(git -C "$R13" rev-parse "$S13:a.txt")"
echo '{"behind_by":0}' > "$CASE/cmp@$M13@$X13"
echo '{"behind_by":0}' > "$CASE/cmp@$E13@$Y13"
echo '{"behind_by":2}' > "$CASE/cmp@$E13@$X13"
out=$(run inventory --path "$I13")
commits='[.items[] | select(.kind == "commit") | .path]'
expect "a pushed main behind GitHub's is not unique" "$commits | index(\"branch main\") == null" "$out"
expect "a branch GitHub's same-named branch contains is not unique" "$commits | index(\"branch extended\") == null" "$out"
expect "a branch squash-merged after the clone's last fetch is not unique" "$commits | index(\"branch sq\") == null" "$out"
expect "a branch GitHub has never seen is unique" "$commits == [\"branch unpushed\"] and (.items | all(.kind != \"unchecked\"))" "$out"
grep -q "compare/$S13...$X13" "$CASE/log" && ok "the squash check asks GitHub, not a fetch" || bad "the squash check asks GitHub, not a fetch" "$(cat "$CASE/log")"
if grep -E '(^| )(fetch|pull|remote update)( |$)' "$CASE/log" >/dev/null; then bad "no fetch in a stale clone" "$(cat "$CASE/log")"; else ok "no fetch in a stale clone"; fi
new_case inventory-stale-fails
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$X13" "$X13" > "$CASE/ls-remote.out.all"
mktree "$R13" "$M13"
for n in 1 2 3 4 5 6 7 8; do fail_with compare $n 1 "HTTP 502"; done
out=$(run inventory --path "$I13")
expect "a containment read that fails leaves the tip unchecked, not pushed" '[.items[] | select(.kind == "unchecked") | .path] | index("branch main could not be compared with the remote") != null' "$out"

echo "== inventory: a linked worktree inside the instance =="
I14="$T/inst14"; R14="$I14/repo"; mkdir -p "$R14"
g14() { git -C "$R14" -c user.email=t@e -c user.name=t "$@" >/dev/null 2>&1 || echo "setup failed: git $*" >&2; }
g14 init -q -b main; g14 remote add origin https://github.com/acme/widgets.git
echo 1 > "$R14/a.txt"; g14 add -A; g14 commit -qm base
M14=$(git -C "$R14" rev-parse HEAD)
g14 worktree add -q -b wt "$I14/a-wt"
echo w > "$I14/a-wt/w.txt"; git -C "$I14/a-wt" add w.txt; git -C "$I14/a-wt" -c user.email=t@e -c user.name=t commit -qm w >/dev/null
echo dirty > "$I14/a-wt/a.txt"
echo stashed > "$R14/a.txt"; g14 stash; echo main-dirty > "$R14/a.txt"
new_case inventory-linked
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M14" "$M14" > "$CASE/ls-remote.out.all"
mktree "$R14" "$M14"
out=$(run inventory --path "$I14")
expect "a branch shared with a linked worktree is listed once" '[.items[] | select(.path == "branch wt")] | length == 1' "$out"
expect "the stash is listed once" '[.items[] | select(.path | startswith("stash"))] | length == 1' "$out"
expect "each working tree's own change is listed under it" '[.items[] | select(.kind == "change" and .path == "a.txt") | .clone] | sort == ["a-wt", "repo"]' "$out"
[ "$(grep -c 'ls-remote' "$CASE/log")" = 1 ] && ok "the remote is read once per repository" || bad "the remote is read once per repository" "$(grep -c ls-remote "$CASE/log")"
[ "$(grep -c 'git/trees' "$CASE/log")" = 1 ] && ok "the default tree is read once per repository" || bad "the default tree is read once per repository" "$(grep -c git/trees "$CASE/log")"

echo "== inventory: its working files removed during the read =="
# The read's own temporary files can disappear under it (shirabe#1970). An
# inventory that can't read them says so: an empty list would read as
# "nothing unique found". Each case keeps them in its own TMPDIR, so the
# removal touches nothing outside the case.
REAL_FIND=$(command -v find)
# Removed while the clone search runs, before its answer is read.
new_case inventory-files-removed
mkdir -p "$CASE/tmp" "$CASE/bin"
printf '#!/usr/bin/env bash\nrm -f "$TMPDIR"/reconcile-inv.*\nexec "%s" "$@"\n' "$REAL_FIND" > "$CASE/bin/find"
chmod +x "$CASE/bin/find"
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M14" "$M14" > "$CASE/ls-remote.out.all"
mktree "$R14" "$M14"
out=$(PATH="$CASE/bin:$PATH" TMPDIR="$CASE/tmp" run inventory --path "$I14" 2>/dev/null)
expect "working files removed during the clone search: the inventory is not taken" '.status == "not_verified" and (.reason | test("working files")) and (.taken != true)' "$out"
# Removed at the read's first git call, after the search's answer was read.
new_case inventory-files-removed-late
mkdir -p "$CASE/tmp"; : > "$CASE/remove-inv-files"
printf 'ref: refs/heads/main\tHEAD\n%s\tHEAD\n%s\trefs/heads/main\n' "$M14" "$M14" > "$CASE/ls-remote.out.all"
mktree "$R14" "$M14"
out=$(TMPDIR="$CASE/tmp" run inventory --path "$I14" 2>/dev/null)
expect "working files removed while the clones are read: the inventory is not taken" '.status == "not_verified" and (.reason | test("working files")) and (.taken != true)' "$out"

echo "== inventory: slow reads =="
# Three of the cases above again, each with a read that takes 6s: the clean
# clone, the symlinked .git and the core.worktree set outside.
collect "$LAZY_SLOW"
expect "a clean clone lists nothing, its refs read taking 6s" '.status == "ok" and (.items | length) == 0' "$out"
was_slow "  ... and that read was slow"
collect "$GITLINK_SLOW"
expect "a clone whose .git is a symlink out of the instance is unchecked, the clone search taking 6s" '.items | any(.kind == "unchecked" and (.path | test("symlink")))' "$out"
was_slow "  ... and that search was slow"
collect "$COREWT_SLOW"
expect "a clone whose working tree is set outside is unchecked, its git reads taking 6s" '.items | any(.kind == "unchecked" and (.path | test("core.worktree")))' "$out"
was_slow "  ... and those reads were slow"

echo "== reads held past their deadline =="
collect "$CONTENT_HELD"
expect "a content read past its deadline gives no wording" '.status == "ok" and .open == true and .wording == null' "$out"
collect "$REFS_HELD"
expect "a refs read past its deadline marks the clone unchecked, naming the timeout" ".items | any(.kind == \"unchecked\" and .clone == \"repo\" and .path == \"remote refs could not be read: the read timed out after ${HELD_DL}s\")" "$out"
collect "$LSFILES_HELD"
expect "an in-clone git read past its deadline marks the clone unchecked" '.items | any(.kind == "unchecked" and .clone == "repo")' "$out"
# Were the held read left to end by itself, this would take HANG seconds.
[ "$took" -lt "$HANG" ] && ok "a hanging in-clone read is ended by the deadline (${took}s)" || bad "a hanging in-clone read is ended by the deadline" "took ${took}s"

echo "== close =="
new_case close-closed
serve issue-view 1 '{"state":"CLOSED"}'
expect "a closed target confirms the close" '.verdict == "confirmed"' "$(run close --repo $R --kind issue --number 3)"
new_case close-merged
serve pr-view 1 '{"state":"MERGED"}'
expect "a merged pull request confirms a close" '.verdict == "confirmed"' "$(run close --repo $R --kind pr --number 3)"
new_case close-open
serve pr-view 1 '{"state":"OPEN"}'
expect "an open target does not" '.verdict == "not_confirmed"' "$(run close --repo $R --kind pr --number 3)"

echo "== deferral =="
ROW="$T/row.json"
echo '{"deferral":"d","reason":"r","raised":"2026-09-20","disposition":"filed #5"}' > "$ROW"
RS=2026-09-27T00:00:00Z
new_case deferral-filed
serve deferral 1 "disposed filed 5"
serve issue-view 1 '{"number":5}'
expect "a filed deferral whose issue exists is disposed" '.disposed == true and .how == "filed #5"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-filed-missing
serve deferral 1 "disposed filed 5"
fail_with issue-view 1 1 "GraphQL: Could not resolve to an issue"
expect "a filed deferral whose issue can't be read is not verified" '.status == "not_verified"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-closed
serve deferral 1 "disposed closed"
expect "a closed deferral is disposed" '.disposed == true and .how == "closed"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-carried
serve deferral 1 "disposed carried 2026-09-27T01:00:00Z"
expect "a carried deferral is disposed" '.disposed == true and (.how | startswith("carried"))' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-this-run
serve deferral 1 "undisposed raised-this-run"
expect "a deferral raised this run isn't the predecessor's to dispose of" '.disposed == true and .how == "raised this run"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-open
serve deferral 1 "undisposed empty"
fail_with deferral 1 1
expect "an undisposed deferral is undisposed" '.disposed == false and .how == "empty"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
new_case deferral-two-lines
serve deferral 1 "$(printf 'disposed closed\ndisposed filed 9')"
expect "a two-line disposal answer is not verified" '.status == "not_verified"' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"
# koto's own run start carries milliseconds (shirabe#552: a check that
# refused it printed nothing, and every deferral read "nothing readable").
new_case deferral-millis
serve deferral 1 "disposed closed"
expect "a run start with milliseconds is a time" '.disposed == true and .how == "closed"' "$(run deferral --repo $R --row-file "$ROW" --run-start 2026-09-28T14:34:17.326Z --chain-start 2026-09-28T14:34:17.326Z)"
# Every input this read can't take is a fact naming it, never a silent exit.
new_case deferral-no-row
expect "a missing row file is not verified, and says so" '.status == "not_verified" and (.reason | test("row file"))' "$(run deferral --repo $R --row-file "$T/no-such-row.json" --run-start $RS)"
new_case deferral-bad-start
expect "a run start that isn't a time is not verified, and says so" '.status == "not_verified" and (.reason | test("run start"))' "$(run deferral --repo $R --row-file "$ROW" --run-start 2026-09-27)"
new_case deferral-bad-chain
expect "a chain start that isn't a time is not verified, and says so" '.status == "not_verified" and (.reason | test("chain start"))' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS --chain-start yesterday)"
new_case deferral-usage
fail_with deferral 1 64
expect "a disposal check that refuses its input is not verified, and says so" '.status == "not_verified" and (.reason | test("refused its arguments"))' "$(run deferral --repo $R --row-file "$ROW" --run-start $RS)"

echo "== bad row values reach no command =="
for args in "pr --repo a;b --number 1" "pr --repo -x/y --number 1" "pr --repo acme/widgets --number 0" "branch --repo acme/widgets --branch -x" "branch --repo acme/widgets --branch a;b" "board --repo acme/widgets --sha nothex --base main" "merge --repo acme/widgets --number 7 --verified-head nothex"; do
    new_case bad
    # shellcheck disable=SC2086
    out=$(run $args)
    if printf '%s' "$out" | jq -e '.status == "not_verified"' >/dev/null && [ ! -s "$CASE/log" ]; then
        ok "refused before any call: $args"
    else bad "refused before any call: $args" "$out $(cat "$CASE/log")"; fi
done

echo "== deadlines and failures =="
new_case slow
# The bound is half the sleep, not the deadline plus a little, so a slow start
# of the script can't fail it: a command left to hold the read takes HANG.
echo "$HANG" > "$CASE/pr-view.sleep.1"
serve pr-view 1 '{"state":"OPEN"}'
start=$(date +%s)
out=$(DL=1 run pr --repo $R --number 7)
took=$(( $(date +%s) - start ))
expect "a read past its deadline is not verified, with the reason" '.status == "not_verified" and (.reason | test("timed out after 1s"))' "$out"
[ "$took" -lt $((HANG / 2)) ] && ok "a forking command is ended at its deadline (${took}s for 1s)" || bad "a forking command is ended at its deadline" "took ${took}s"
for sub in "appeared --repo $R --branch x:pr-list" "branch --repo $R --branch x:ls-remote" "files --repo $R --number 7:api-files" "close --repo $R --kind issue --number 3:issue-view" "board --repo $R --sha $VH --base main:board"; do
    args=${sub%:*}; key=${sub##*:}
    new_case fail
    fail_with "$key" 1 1 "boom"
    # shellcheck disable=SC2086
    out=$(run $args)
    expect "a failed $key read is not verified" '.status == "not_verified" and (.reason | test("failed"))' "$out"
    new_case late
    echo 4 > "$CASE/$key.sleep.1"
    # shellcheck disable=SC2086
    out=$(DL=1 BDL=1 run $args)
    expect "a late $key read is not verified" '.status == "not_verified" and (.reason | test("timed out"))' "$out"
done
# A caller's EXIT trap runs in the caller alone. bash 5 ran it in
# rd_deadline's watcher when the TERM that stops the watcher landed before
# the watcher had run its first command, which a quick command makes likely:
# the inventory's trap then removed its working files mid-read, and the
# inventory reported them removed. The trap appends a line, so over 1000 quick
# calls the file must end up with the caller's one EXIT line and nothing else.
# bash 3.2 never showed it, so on the macOS floor the case passes either way.
TRAPS="$T/caller-traps"
: > "$TRAPS"
mkdir -p "$T/rd-traps"
(
    # shellcheck source=/dev/null
    . "$T/tree/skills/coordinate/scripts/reconcile-deps.sh"
    trap 'echo exit >> "$TRAPS"' EXIT
    rd_idle "$T/rd-traps" || exit 1
    i=0
    while [ "$i" -lt 1000 ]; do
        rd_deadline 30 true > /dev/null
        i=$((i + 1))
    done
)
[ "$(cat "$TRAPS")" = exit ] && ok "a caller's EXIT trap never runs in a read's watcher" \
    || bad "a caller's EXIT trap never runs in a read's watcher" "$(sort "$TRAPS" | uniq -c)"

echo "== read-only =="
ALL="$T/all.log"
cat "$T"/case-*/log > "$ALL"
[ "$(wc -l < "$ALL" | tr -d ' ')" -gt 40 ] && ok "the read-only check sees every case's calls" || bad "the read-only check sees every case's calls"
ALLOW='^(gh pr view [0-9]+ --repo [^ ]+ --json [a-zA-Z,]+|gh pr list --repo [^ ]+ --head [^ ]+ --state all --json [a-z,]+|gh issue view [0-9]+ --repo [^ ]+ --json [a-z]+|gh api repos/[^ ]+ --jq .*|gh api repos/[^ ]+ --paginate --jq .*|gh api --method GET repos/[^ ]+|gh auth git-credential get|board-verdict\.sh --repo [^ ]+ --sha [0-9a-f]{40} --base [^ ]+|deferral-check\.sh --row-file [^ ]+ --run-start [^ ]+( --chain-start [^ ]+)?|niwa list --json|koto request get [a-z0-9_-]+|koto decisions history [A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{12}|koto decisions content read [A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{12}|git --no-optional-locks -c core\.fsmonitor= -c core\.hooksPath=/dev/null -c protocol\.allow=never (-C / -c protocol\.https\.allow=always -c protocol\.file\.allow=always -c core\.askPass= -c credential\.interactive=false -c credential\.helper= -c credential\.https://github\.com\.helper= -c credential\.helper=!gh auth git-credential ls-remote --symref https://github\.com/[^ ]+\.git( refs/heads/[^ ]+)?|-C [^ ]+ (config --get remote\.origin\.url|rev-parse --path-format=absolute --git-common-dir --show-toplevel|cat-file --batch-check=.*|cat-file -e [0-9a-f]{40}\^\{commit\}|symbolic-ref -q HEAD|rev-parse --verify --quiet .*|rev-list --stdin --count|rev-list --walk-reflogs --count refs/stash|merge-base [0-9a-f]{40} [0-9a-f]{40}|diff --name-only -z [0-9a-f]{40} [0-9a-f]{40}|for-each-ref refs/heads refs/tags --format=.*|ls-files -z -s -v|hash-object --no-filters --stdin|ls-files -z --others --exclude-standard|ls-tree -r -z --full-tree HEAD|hash-object --no-filters --stdin-paths|worktree list --porcelain)))$'
off=$(grep -vE "$ALLOW" "$ALL" || true)
[ -z "$off" ] && ok "every call matches the read allowlist" || bad "every call matches the read allowlist" "$off"
# --method is allowed only as `--method GET`, the merge check's reads.
WRITES=$(sed 's/ --method GET / /' "$ALL" | grep -E ' (-f|-F|--field|--raw-field|--input|--method|-X) ' || true)
[ -z "$WRITES" ] && ok "no gh api write flags anywhere" || bad "no gh api write flags" "$WRITES"

echo
echo "passed=$PASS failed=$FAIL"
[ "$FAIL" -eq 0 ]
