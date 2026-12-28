#!/usr/bin/env bash
# held-take_test.sh -- reading and taking units by held pull request:
# held-read.sh, held-open.sh, held-check.sh, held-withdraw.sh and
# held-release.sh.
#
# Every case runs over testdata/gh, a gh stand-in serving a per-case JSON DB
# and logging every call, the file-backed koto stand-in from held-testlib.sh
# holding two fleets' records, and, for held-open.sh's local path, a real
# git checkout with a local bare remote. No case touches GitHub.
#
# Covered: holder and class reading (mine, other, cant-tell, fork,
# foreign-owner, a pull request on another base, assignees, silent claims);
# the inherited roadmap claim, read only, from both fleets; reconciling the
# record; held-open's value checks, branch mapping and refusals, the local
# and git-data-API opens, contested branches, the pending recovery, the race
# withdrawal, a resumed session; held-withdraw, held-release and held-check;
# no tool content in anything written; no credential in any output; exactly
# one next= line on every non-zero exit; and no write against a pull request
# classed other, cant-tell, fork or foreign-owner.
#
# Usage: held-take_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq and git. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
check() { # check <name> <condition...>
    local n="$1"; shift
    if "$@"; then ok "$n"; else bad "$n" "out=[$OUT] rc=$RC err=[$(tr '\n' ' ' <<<"$ERR")]"; fi
}
has() { grep -qxF -- "$1" <<<"$OUT"; }
hasnt() { ! grep -qF -- "$1" <<<"$OUT"; }
rc_is() { [ "$RC" = "$1" ]; }
one_next() { [ "$(grep -c '^next=' <<<"$OUT")" -eq 1 ]; }
called() { grep -qE -- "$1" "$GH_DB.calls"; }
not_called() { ! grep -qE -- "$1" "$GH_DB.calls"; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-take-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
held_koto_stub "$BIN"
export PATH="$HERE/testdata:$BIN:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_NOSYSTEM=1 HELD_RETRY_DELAY=0
FAKE_TOKEN="ghp_"'FAKEtoken0123456789FAKEtoken01234567'
export GH_TOKEN=$FAKE_TOKEN

A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
NOW_EPOCH=1767225600 # 2026-01-01T00:00:00Z
export HELD_NOW=$NOW_EPOCH
TIP=1111111111111111111111111111111111111111
TREE=2222222222222222222222222222222222222222
ALLOUT="$WORK/all-output"
: >"$ALLOUT"

# new_case <name> [<jq filter on the base DB>]
new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE"
    export KST="$CASE/koto" GH_DB="$CASE/db.json"
    : >"$GH_DB.calls"; : >"$GH_DB.writes"
    jq -n --arg tip "$TIP" --arg tree "$TREE" '{
        login: "octo", now: "2026-01-01T00:00:00Z", here: null, next_pr: 20,
        repos: {"o/r": {default_branch: "main"}, "o/other": {default_branch: "main"}, "x/r": {default_branch: "main"}},
        issues: {"o/r#5": {title: "Add the export button", assignees: [], parent: null},
                 "o/r#1": {title: "Roadmap", assignees: [], parent: null}},
        prs: [], branches: {"o/r": {main: $tip}}, commits: {($tip): {tree: $tree}}, race: [], fail: []}' \
        | jq "${2:-.}" >"$GH_DB"
}
# pr <repo> <number> <author> [<jq filter>] -- a PR object closing o/r#5
pr() {
    jq -nc --arg r "$1" --argjson n "$2" --arg a "$3" '{repo: $r, number: $n, state: "OPEN", author: $a,
        baseRefName: "main", headRefName: ("feature/" + ($n | tostring)), closes: ["o/r#5"],
        updatedAt: "2025-12-31T00:00:00Z", createdAt: "2025-12-31T00:00:00Z"}' | jq -c "${4:-.}"
}
run() { # run <script> <args...>
    local s="$1"; shift
    RC=0
    OUT=$(bash "$HERE/$s" "$@" 2>"$CASE/err") || RC=$?
    ERR=$(cat "$CASE/err")
    printf '%s\n%s\n' "$OUT" "$ERR" >>"$ALLOUT"
}
state_of() { jq -r .state "$KST/sessions/fleet-$1/ctx/held/$2/$3.json" 2>/dev/null; }

# --- held-read: holders and classes --------------------------------------

new_case free
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: an unclaimed issue is free" eval 'rc_is 0 && [ "$OUT" = holder=free ]'

new_case self-assigned '.issues["o/r#5"].assignees = ["octo"]'
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: assigned to the fleet's login with no pull request is free" eval 'rc_is 0 && [ "$OUT" = holder=free ]'

new_case elsewhere '.issues["o/r#5"].assignees = ["alice"]'
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: assigned to another account is assigned-elsewhere" eval 'rc_is 0 && [ "$OUT" = holder=assigned-elsewhere ]'

new_case mine ".prs = [$(pr o/r 7 octo)]"
held_record "$A" o/r 7 feature/7
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: a pull request in the record is mine" eval 'rc_is 0 && has holder=mine && has "pr=o/r#7 class=mine silent=no"'
run held-read.sh --issue o/r#5 --fleet "$B"
check "read: the second fleet reads the first's pull request as other, cant-tell" eval 'rc_is 0 && has holder=other && has "pr=o/r#7 class=cant-tell silent=no"'
check "read: the reads wrote nothing to GitHub" not_called 'pr (create|close|edit|comment)|POST|issue edit'

new_case hand ".prs = [$(pr o/r 9 octo '.isDraft = true')]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: a hand-opened draft in no record is other for fleet A" eval 'has holder=other && has "pr=o/r#9 class=cant-tell silent=no"'
run held-read.sh --issue o/r#5 --fleet "$B"
check "read: and for fleet B" eval 'has holder=other'
run held-read.sh --issue o/r#5
check "read: with no fleet at all, the login's pull request can't be told" eval 'has holder=other && has "pr=o/r#9 class=cant-tell silent=no"'
new_case other-author ".prs = [$(pr o/r 9 alice)]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: another author's pull request is other" eval 'has holder=other && has "pr=o/r#9 class=other silent=no"'

new_case fork-foreign ".prs = [$(pr o/r 11 mallory '.head_repo = "mallory/r"'), $(pr x/r 3 mallory), $(pr o/r 12 alice '.baseRefName = "dev"')]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: fork and foreign-owner pull requests are printed and hold nothing" eval 'rc_is 0 && has holder=free && has "pr=o/r#11 class=fork silent=no" && has "pr=x/r#3 class=foreign-owner silent=no"'
check "read: a pull request on another base is not printed" hasnt "o/r#12"

new_case silent ".prs = [$(pr o/r 9 alice '.updatedAt = "2025-11-01T00:00:00Z"')]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: a claim past the silence period is silent=yes" eval 'has holder=other && has "pr=o/r#9 class=other silent=yes"'

new_case bad-issue
run held-read.sh --issue 'o/r#x' --fleet "$A"
check "read: a bad issue exits 2 with one next= and no gh call" eval 'rc_is 2 && one_next && ! [ -s "$GH_DB.calls" ]'
new_case read-fails '.fail = [{match: "graphql", rc: 1, stderr: "HTTP 502"}]'
run held-read.sh --issue o/r#5 --fleet "$A"
check "read: a failed read exits 2 with one next= line" eval 'rc_is 2 && one_next && hasnt holder='

# --- held-read: the inherited roadmap claim ------------------------------

ROAD='.issues["o/r#5"].parent = "o/r#1"'
new_case inherit "$ROAD | .prs = [$(pr o/r 30 octo '.closes = ["o/r#1"]')]"
held_record "$A" o/r 30 docs/roadmap
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: the holding fleet reads the milestone as mine via the roadmap" eval 'has holder=mine && has "pr=o/r#30 class=mine silent=no via=roadmap"'
run held-read.sh --issue o/r#5 --fleet "$B"
check "inherit: the second fleet reads it as other, cant-tell, via the roadmap" eval 'has holder=other && has "pr=o/r#30 class=cant-tell silent=no via=roadmap"'
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$B"
check "inherit: the second fleet's open opens nothing" eval 'rc_is 3 && one_next && not_called "pr create|POST"'

new_case inherit-fork "$ROAD | .prs = [$(pr o/r 31 mallory '.closes = ["o/r#1"] | .head_repo = "mallory/r"')]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: a roadmap held only by a fork leaves the milestone free" eval 'has holder=free && has "pr=o/r#31 class=fork silent=no via=roadmap"'

new_case inherit-mixed "$ROAD | .prs = [$(pr o/r 30 octo '.closes = ["o/r#1"]'), $(pr o/r 32 octo '.closes = ["o/r#1"]')]"
held_record "$A" o/r 30 docs/roadmap
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: one roadmap pull request in the record and one not is mine" eval 'has holder=mine && has "pr=o/r#32 class=cant-tell silent=no via=roadmap"'

new_case inherit-away '.issues["o/r#5"].parent = "o/other#1" | .issues["o/other#1"] = {title: "R", assignees: [], parent: null}'"| .prs = [$(pr o/other 30 alice '.closes = ["o/other#1"]')]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: a parent in another repository is ignored" eval '[ "$OUT" = holder=free ]'

new_case inherit-delegated "$ROAD | .prs = [$(pr o/r 30 octo '.closes = ["o/r#1"]'), $(pr o/r 40 alice)]"
held_record "$A" o/r 30 docs/roadmap
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: a delegated milestone with its own pull request reads by itself" eval 'has holder=other && has "pr=o/r#40 class=other silent=no" && hasnt via=roadmap'

ROAD_PR=$(pr o/r 30 alice '.closes = ["o/r#1"]')
new_case inherit-assigned "$ROAD | .issues[\"o/r#5\"].assignees = [\"octo\"] | .prs = [$ROAD_PR]"
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: an assigned milestone doesn't consult its parent" eval '[ "$OUT" = holder=free ]'

new_case inherit-none "$ROAD"
run held-read.sh --issue o/r#5 --fleet "$A"
check "inherit: an unheld roadmap leaves the milestone free" eval '[ "$OUT" = holder=free ]'
check "inherit: no read wrote to GitHub" not_called 'pr (create|close|edit|comment)|POST|issue edit'

# --- held-read: reconciling the record -----------------------------------

new_case reconcile ".prs = [$(pr o/r 40 octo '.state = "MERGED"'), $(pr o/r 41 octo '.state = "CLOSED"')]"
held_record "$A" o/r 40 feature/40
held_record "$A" o/r 41 feature/41
run held-read.sh --issue o/r#5 --fleet "$A"
check "reconcile: a merged pull request's entry becomes merged" eval '[ "$(state_of "$A" o/r 40)" = merged ]'
check "reconcile: a closed pull request's entry becomes released" eval '[ "$(state_of "$A" o/r 41)" = released ]'
check "reconcile: closed and merged pull requests hold nothing" eval '[ "$OUT" = holder=free ]'

# --- held-open: values and branch names ----------------------------------

new_case open-values
run held-open.sh --issue 'b@d/r#5' --branch feature/5-x --fleet "$A"
check "open: a bad owner exits 2 with one next= and no gh call" eval 'rc_is 2 && one_next && ! [ -s "$GH_DB.calls" ]'
run held-open.sh --issue 'o/r#5x' --branch feature/5-x --fleet "$A"
check "open: a bad number exits 2" eval 'rc_is 2 && one_next && ! [ -s "$GH_DB.calls" ]'
run held-open.sh --issue 'o/r#5' --branch 'feature/a..b' --fleet "$A"
check "open: a branch git refuses exits 2" eval 'rc_is 2 && one_next && ! [ -s "$GH_DB.calls" ]'
run held-open.sh --issue 'o/r#5' --branch 'feature/5-deadbeef12' --fleet "$A"
check "open: a branch with a hexadecimal run exits 2 naming a work-named branch" eval 'rc_is 2 && one_next && has next=feature/5 && ! [ -s "$GH_DB.calls" ]'
run held-open.sh --issue 'o/r#5' --branch 'session/0123abcd4567ef89' --fleet "$A"
check "open: a session branch with no topic exits 2" eval 'rc_is 2 && one_next && ! [ -s "$GH_DB.calls" ]'

# A checkout of o/r with a local bare origin at TIP's place.
new_repo() {
    git init -q --bare "$CASE/origin.git"
    git init -q -b main "$CASE/clone"
    git -C "$CASE/clone" commit -q --allow-empty -m "initial"
    git -C "$CASE/clone" remote add origin "$CASE/origin.git"
    git -C "$CASE/clone" push -q origin main
}
open_local() { # open_local <args...> -- held-open.sh from the clone
    RC=0
    OUT=$(cd "$CASE/clone" && bash "$HERE/held-open.sh" "$@" 2>"$CASE/err") || RC=$?
    ERR=$(cat "$CASE/err")
    printf '%s\n%s\n' "$OUT" "$ERR" >>"$ALLOUT"
}

new_case open-local '.here = "o/r"'
new_repo
open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "open: a free issue opens a held draft" eval 'rc_is 0 && has pr=o/r#20 && has url=https://github.com/o/r/pull/20 && has state=held'
check "open: the draft is created once, in the issue's repository, as a draft" eval '[ "$(grep -c "^pr create" "$GH_DB.calls")" -eq 1 ] && grep -q -- "--draft --repo o/r --base main --head feature/5-export" "$GH_DB.calls"'
check "open: the title is the issue's, as one argument" grep -qxF 'pr-title Add the export button' "$GH_DB.writes"
check "open: the body is exactly the closing line and the note" eval '[ "$(jq -r ".prs[] | select(.number == 20) | .body" "$GH_DB")" = "$(printf "Closes #5.\n\nThe description is written when there is work to show.")" ]'
check "open: the record holds it with repo, number, issue and branch" eval '[ "$(jq -r "[.repo,.number,(.number|type),.issue,.branch,.state]|@tsv" "$KST/sessions/fleet-$A/ctx/held/o/r/20.json")" = "$(printf "o/r\t20\tnumber\to/r#5\tfeature/5-export\theld")" ]'
check "open: the pending entry is removed" eval '! [ -e "$KST/sessions/fleet-$A/ctx/pending/o/r/feature/5-export.json" ] && grep -q "add fleet-$A pending/o/r/feature/5-export.json" "$KST/ops"'
check "open: the pushed branch's only commit beyond main is the empty start commit" eval '
    [ "$(git -C "$CASE/origin.git" rev-list --count main..feature/5-export)" = 1 ] &&
    [ "$(git -C "$CASE/origin.git" log -1 --format=%s feature/5-export)" = "chore: start work on #5" ] &&
    [ "$(git -C "$CASE/origin.git" rev-parse feature/5-export^{tree})" = "$(git -C "$CASE/origin.git" rev-parse main^{tree})" ]'
check "open: the checkout stays on its branch" eval '[ "$(git -C "$CASE/clone" symbolic-ref --short HEAD)" = main ]'
check "open: nothing was forced" not_called 'force'
# A resumed session finds its pull request through the record.
: >"$GH_DB.calls"
open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "open: a resumed session's read is mine and opens nothing new" eval 'rc_is 0 && has pr=o/r#20 && has state=held && not_called "pr create"'
run held-read.sh --issue o/r#5 --fleet "$A"
check "open: held-read prints holder=mine for the recorded pull request" eval 'has holder=mine && has "pr=o/r#20 class=mine silent=no"'

new_case open-session '.here = "o/r"'
new_repo
git -C "$CASE/clone" checkout -q -b session/0123abcd4567ef89
open_local --issue o/r#5 --branch session/0123abcd4567ef89 --topic export-button --fleet "$A"
check "open: a session branch pushes to docs/<topic>" eval 'rc_is 0 && git -C "$CASE/origin.git" rev-parse -q --verify docs/export-button >/dev/null'
check "open: the session branch is not pushed and stays local" eval '! git -C "$CASE/origin.git" rev-parse -q --verify session/0123abcd4567ef89 >/dev/null && [ "$(git -C "$CASE/clone" symbolic-ref --short HEAD)" = session/0123abcd4567ef89 ]'

new_case open-hand '.here = "o/r"'" | .prs = [$(pr o/r 9 octo '.isDraft = true')]"
new_repo
open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "open: a hand-opened draft keeps fleet A off" eval 'rc_is 3 && one_next && has "next=o/r#9 holds o/r#5; take another unit" && not_called "pr create"'
open_local --issue o/r#5 --branch feature/5-export --fleet "$B"
check "open: and fleet B" eval 'rc_is 3 && one_next && not_called "pr create"'
check "open: nothing was pushed" eval '! git -C "$CASE/origin.git" rev-parse -q --verify feature/5-export >/dev/null'

new_case open-elsewhere '.here = "o/r" | .issues["o/r#5"].assignees = ["alice"]'
new_repo
open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "open: an issue assigned elsewhere opens nothing" eval 'rc_is 3 && one_next && not_called "pr create"'

# Contested: a pre-existing remote branch with no pull request.
new_case open-contested '.here = "o/r"'
new_repo
git -C "$CASE/clone" commit -q --allow-empty -m "someone else's work"
git -C "$CASE/clone" push -q origin HEAD:refs/heads/feature/5-export
git -C "$CASE/clone" reset -q --hard HEAD~1
BEFORE=$(git -C "$CASE/origin.git" rev-parse feature/5-export)
SHIRABE_HELD_PR=on open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "contested: a remote branch the record doesn't hold exits 3" eval 'rc_is 3 && has contested=feature/5-export && one_next && not_called "pr create"'
check "contested: the remote branch is untouched" eval '[ "$(git -C "$CASE/origin.git" rev-parse feature/5-export)" = "$BEFORE" ]'
check "contested: the pending entry is gone" eval '! [ -e "$KST/sessions/fleet-$A/ctx/pending/o/r/feature/5-export.json" ]'

# Contested: another fleet's open draft on the branch (not closing the issue).
new_case open-contested-draft '.here = "o/r"'" | .prs = [$(pr o/r 8 octo '.closes = [] | .headRefName = "feature/5-export"')]"
new_repo
git -C "$CASE/clone" commit -q --allow-empty -m "the other fleet's start"
git -C "$CASE/clone" push -q origin HEAD:refs/heads/feature/5-export
git -C "$CASE/clone" reset -q --hard HEAD~1
SHIRABE_HELD_PR=on open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "contested: a branch with another fleet's draft exits 3" eval 'rc_is 3 && has contested=feature/5-export && one_next && not_called "pr (create|close)"'

# Contested: a recovered pending entry makes the branch the fleet's, but
# origin's branch has other history, so the push is refused as behind
# (held_push exit 5). The open reports it as contested and forces nothing.
new_case open-behind '.here = "o/r"'
new_repo
git -C "$CASE/clone" commit -q --allow-empty -m "history the fleet doesn't have"
git -C "$CASE/clone" push -q origin HEAD:refs/heads/feature/5-export
git -C "$CASE/clone" reset -q --hard HEAD~1
BEFORE=$(git -C "$CASE/origin.git" rev-parse feature/5-export)
held_seed "fleet-$A" "pending/o/r/feature/5-export.json" '{"branch":"feature/5-export","created_at":"2025-12-31T10:00:00Z","issue":"o/r#5","repo":"o/r"}'
SHIRABE_HELD_PR=on open_local --issue o/r#5 --branch feature/5-export --fleet "$A"
check "contested: a push refused as behind exits 3" eval 'rc_is 3 && has contested=feature/5-export && one_next && not_called "pr create"'
check "contested: the behind branch is untouched" eval '[ "$(git -C "$CASE/origin.git" rev-parse feature/5-export)" = "$BEFORE" ]'
check "contested: the behind open's pending entry is gone" eval '! [ -e "$KST/sessions/fleet-$A/ctx/pending/o/r/feature/5-export.json" ]'

# The git data API path: no checkout of the issue's repository.
new_case open-api
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "api: the open goes through the git data API" eval 'rc_is 0 && has pr=o/r#20 && has state=held'
check "api: one commit, one ref and the pull request are the only writes" eval '[ "$(grep -cE "^(api -X POST|pr create)" "$GH_DB.calls")" -eq 3 ] && called "api -X POST repos/o/r/git/commits" && called "api -X POST repos/o/r/git/refs"'
check "api: the commit sets no author or committer" eval '! grep -qE "author|committer" "$GH_DB.writes"'
check "api: the ref is the work-named branch at the start commit" eval '[ -n "$(jq -r ".branches[\"o/r\"][\"docs/milestone-5\"] // empty" "$GH_DB")" ] && grep -qxF "ref refs/heads/docs/milestone-5" "$GH_DB.writes"'

new_case open-api-exists '.branches["o/r"]["docs/milestone-5"] = "3333333333333333333333333333333333333333"'
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "api: a 422 Reference already exists is contested" eval 'rc_is 3 && has contested=docs/milestone-5 && one_next && not_called "pr create"'

# The race: a lower-numbered closing pull request appears as the draft opens.
new_case race ".race = [$(pr o/r 19 octo)]"
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "race: the higher number withdraws" eval 'rc_is 4 && has state=withdrawn && has yielded_to=o/r#19 && one_next'
check "race: only its own pull request is closed" eval 'called "pr close 20 --repo o/r" && not_called "pr close 19"'
check "race: its record entry reads withdrawn" eval '[ "$(state_of "$A" o/r 20)" = withdrawn ]'

new_case race-away ".race = [$(pr o/other 50 alice)]"
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "race: a closing pull request in another repository of the owner withdraws too" eval 'rc_is 4 && has yielded_to=o/other#50 && called "pr close 20 --repo o/r" && not_called "pr close 50"'

# Pending recovery.
PEND() { held_seed "fleet-$A" "pending/o/r/docs/milestone-5.json" '{"branch":"docs/milestone-5","created_at":"2025-12-31T10:00:00Z","issue":"o/r#5","repo":"o/r"}'; }
new_case pending-one ".prs = [$(pr o/r 15 octo '.headRefName = "docs/milestone-5" | .createdAt = "2025-12-31T10:00:05Z"')]"
PEND
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "pending: one matching pull request is recorded, nothing created" eval 'rc_is 0 && has pr=o/r#15 && [ "$(state_of "$A" o/r 15)" = held ] && not_called "pr create|POST"'
new_case pending-two ".prs = [$(pr o/r 15 octo '.headRefName = "docs/milestone-5" | .createdAt = "2025-12-31T10:00:05Z" | .closes = []'), $(pr o/r 16 octo '.headRefName = "docs/milestone-5" | .createdAt = "2025-12-31T10:00:06Z" | .closes = []')]"
PEND
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "pending: several matches exit 3 with a pr= line each and no contested=" eval 'rc_is 3 && has pr=o/r#15 && has pr=o/r#16 && hasnt contested= && one_next && not_called "pr create"'
new_case pending-none ".prs = [$(pr o/r 15 octo '.headRefName = "docs/milestone-5" | .createdAt = "2025-12-30T00:00:00Z" | .closes = [] | .state = "CLOSED"')]"
PEND
run held-open.sh --issue o/r#5 --branch docs/milestone-5 --fleet "$A"
check "pending: no match goes on to open" eval 'rc_is 0 && has pr=o/r#20 && called "pr create"'

# --- held-withdraw, held-release, held-check ------------------------------

new_case withdraw-foreign ".prs = [$(pr o/r 9 alice)]"
run held-withdraw.sh --pr o/r#9 --to o/r#3 --fleet "$A"
check "withdraw: a pull request not in the record is refused, unwritten" eval 'rc_is 3 && one_next && not_called "pr close" && ! [ -e "$KST/ops" ]'
new_case withdraw-close-fails ".prs = [$(pr o/r 21 octo)] | .fail = [{match: \"pr close\", rc: 1, stderr: \"HTTP 502\"}]"
held_record "$A" o/r 21 feature/21
run held-withdraw.sh --pr o/r#21 --to o/r#19 --fleet "$A"
check "withdraw: a failed close exits 2 naming the pull request; the record reads withdrawn" eval 'rc_is 2 && one_next && grep -q "^next=a person closes o/r#21" <<<"$OUT" && [ "$(state_of "$A" o/r 21)" = withdrawn ]'

new_case release ".prs = [$(pr o/r 21 octo)]"
held_record "$A" o/r 21 feature/21
run held-release.sh --pr o/r#21 --fleet "$A"
check "release: a held pull request is closed and released" eval 'rc_is 0 && [ "$OUT" = state=released ] && called "pr close 21 --repo o/r" && [ "$(state_of "$A" o/r 21)" = released ]'
run held-release.sh --pr o/r#9 --fleet "$A"
check "release: one not held is refused with no write" eval 'rc_is 3 && one_next && not_called "pr close 9"'

new_case release-merged ".prs = [$(pr o/r 21 octo '.state = "MERGED"')]"
held_record "$A" o/r 21 feature/21
run held-release.sh --pr o/r#21 --fleet "$A"
check "release: a pull request that already merged is marked merged, not closed" eval 'rc_is 0 && [ "$OUT" = state=merged ] && not_called "pr close" && [ "$(state_of "$A" o/r 21)" = merged ]'
run held-release.sh --pr o/r#21 --fleet "$A"
check "release: a re-run on a merged entry prints state=merged and reads nothing" eval 'rc_is 0 && [ "$OUT" = state=merged ] && [ "$(grep -c "pr view" "$GH_DB.calls")" -eq 1 ]'
new_case release-closed ".prs = [$(pr o/r 21 octo '.state = "CLOSED"')]"
held_record "$A" o/r 21 feature/21
run held-release.sh --pr o/r#21 --fleet "$A"
check "release: a pull request someone already closed is marked released, not closed again" eval 'rc_is 0 && [ "$OUT" = state=released ] && not_called "pr close" && [ "$(state_of "$A" o/r 21)" = released ]'

new_case check-held ".prs = [$(pr o/r 21 octo)]"
held_seed "fleet-$A" held/o/r/21.json '{"branch":"feature/21","issue":"o/r#5","number":21,"plan":null,"repo":"o/r","state":"held"}'
run held-check.sh --pr o/r#21 --fleet "$A"
check "check: still the lowest, it holds" eval 'rc_is 0 && [ "$OUT" = state=held ]'
jq ".prs += [$(pr o/r 18 alice)]" "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"
run held-check.sh --pr o/r#21 --fleet "$A"
check "check: a lower number appeared, it withdraws" eval 'rc_is 4 && has yielded_to=o/r#18 && called "pr close 21" && not_called "pr close 18"'
new_case check-fails '.fail = [{match: "graphql", rc: 1}]'
held_seed "fleet-$A" held/o/r/21.json '{"branch":"feature/21","issue":"o/r#5","number":21,"plan":null,"repo":"o/r","state":"held"}'
run held-check.sh --pr o/r#21 --fleet "$A"
check "check: a failed read exits 2 with one next=" eval 'rc_is 2 && one_next'

# --- held-take: the take at a skill's first step ---------------------------

S=scope-export
take() { # take <setting> <args...> -- held-take.sh from the clone
    local setting="$1"; shift
    RC=0
    OUT=$(cd "$CASE/clone" && SHIRABE_HELD_PR="$setting" bash "$HERE/held-take.sh" --session "$S" "$@" 2>"$CASE/err") || RC=$?
    ERR=$(cat "$CASE/err")
    printf '%s\n%s\n' "$OUT" "$ERR" >>"$ALLOUT"
}
ctx() { cat "$KST/sessions/$S/ctx/$1" 2>/dev/null; }
take_case() { # take_case <name> [<jq filter>] -- a clone on a session/ branch, the session holding the issue
    new_case "$1" "${2:-.}"
    new_repo
    git -C "$CASE/clone" checkout -q -b session/0a1b2c3d
    held_seed "$S" fleet_id "$A"
    held_seed "$S" held_issue o/r#5
}

take_case take-off '.here = "o/r"'
take off --topic export --repo o/r
check "take: setting off reads off and runs nothing" eval 'rc_is 0 && [ "$OUT" = held=off ] && [ "$(ctx work/held_take)" = off ] && ! [ -s "$GH_DB.calls" ]'
take "" --topic export --repo o/r
check "take: setting unset reads off" eval 'rc_is 0 && [ "$OUT" = held=off ] && ! [ -s "$GH_DB.calls" ]'
take_case take-noissue '.here = "o/r"'
rm -f "$KST/sessions/$S/ctx/held_issue"
take on --topic export --repo o/r
check "take: no held issue reads off and runs nothing" eval 'rc_is 0 && [ "$OUT" = held=off ] && [ "$(ctx work/held_take)" = off ] && ! [ -s "$GH_DB.calls" ]'

take_case take-free '.here = "o/r"'
take on --topic export --repo o/r
check "take: a free unit opens its held draft on docs/<topic>" eval 'rc_is 0 && has held=ready && has pr=o/r#20 && [ "$(ctx work/held_take)" = ready ] && [ "$(ctx work/held_pr)" = o/r#20 ]'
check "take: the draft's head is docs/export, not the session branch" eval 'grep -q -- "--head docs/export" "$GH_DB.calls" && ! grep -q "session/" "$GH_DB.calls" && [ -n "$(git -C "$CASE/origin.git" rev-parse -q --verify docs/export)" ]'
take on --topic export --repo o/r
check "take: a second take reuses the held pull request and opens nothing" eval 'rc_is 0 && has held=ready && has pr=o/r#20 && [ "$(grep -c "^pr create" "$GH_DB.calls")" -eq 1 ]'

# A fault report opens no held pull request until it is accepted: 1 not
# accepted, 2 the verdict can't be read, 127 no shirabe program.
REPORT=$(cat "$HERE/../../../../scripts/fault-report/opening-line.txt")
printf '#!/bin/sh\n[ "${VERDICT:-0}" != 0 ] || echo accepted\nexit "${VERDICT:-0}"\n' >"$BIN/shirabe"
chmod +x "$BIN/shirabe"
for VERDICT in 1 2 127; do
    export VERDICT
    take_case "take-report-$VERDICT" ".here = \"o/r\" | .issues[\"o/r#5\"].body = \"$REPORT\nREPORT-TEXT\""
    take on --topic export --repo o/r
    # A verdict that can't be told is a failed read, which a second run may pass.
    WORD=failed WANT=2
    [ "$VERDICT" != 1 ] || WORD=bail WANT=3
    check "take: a fault report, verdict $VERDICT, is held=$WORD, exit $WANT, and says who to pass it to" eval 'rc_is $WANT && has held=$WORD && one_next && grep -q "^next=o/r#5 .* pass it to the role that accepts fault reports$" <<<"$OUT" && [ "$(ctx work/held_take)" = $WORD ]'
    check "take: verdict $VERDICT: nothing is opened, assigned or pushed" eval 'not_called "pr create" && not_called "issue edit" && ! [ -s "$GH_DB.writes" ] && ! [ -e "$KST/sessions/$S/ctx/work/held_pr" ]'
    check "take: verdict $VERDICT: nothing of the report is printed" eval 'hasnt REPORT-TEXT && hasnt "Add the export button"'
done
export VERDICT=1
take_case take-report-other '.here = "x/r" | .issues["o/r#5"].body = "'"$REPORT"'"'
take on --topic export --repo x/r
check "take: a fault report in another repository is a bail the same way" eval 'rc_is 3 && has held=bail && grep -q "pass it to the role that accepts fault reports$" <<<"$OUT"'
take_case take-report-judged '.here = "o/r" | .issues["o/r#5"].comments = [{body: "Fault report accepted: issue 5, SHA-256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}]'
take on --topic export --repo o/r
check "take: a judged fault report without its opening line is a bail" eval 'rc_is 3 && has held=bail && not_called "pr create" && not_called "issue edit"'
export VERDICT=0
take_case take-report-accepted '.here = "o/r" | .issues["o/r#5"].body = "'"$REPORT"'"'
take on --topic export --repo o/r
check "take: an accepted fault report opens its held draft" eval 'rc_is 0 && has held=ready && has pr=o/r#20'
unset VERDICT

take_case take-other ".here = \"o/r\" | .prs = [$(pr o/r 9 alice)]"
take on --topic export --repo o/r
check "take: another's claim is a bail naming it, nothing opened" eval 'rc_is 3 && has held=bail && grep -q "^pr=o/r#9 class=other" <<<"$OUT" && grep -q "^next=" <<<"$OUT" && [ "$(ctx work/held_take)" = bail ] && ! [ -e "$KST/sessions/$S/ctx/work/held_pr" ] && not_called "pr create"'
check "take: another account's claim keeps no assignment" eval '! [ -e "$KST/sessions/$S/ctx/work/held_keep" ]'
take_case take-canttell ".here = \"o/r\" | .prs = [$(pr o/r 9 octo)]"
take on --topic export --repo o/r
check "take: a claim the fleet can't tell is its own is a bail saying so" eval 'rc_is 3 && has held=bail && grep -q "^next=the fleet can.t tell o/r#9 is its own" <<<"$OUT" && not_called "pr create"'
check "take: a claim of the login's own keeps the assignment" eval '[ "$(ctx work/held_keep)" = yes ]'

take_case take-withdrew ".here = \"o/r\" | .race = [$(pr o/r 19 octo)]"
take on --topic export --repo o/r
check "take: a lower-numbered claim that appears as the draft opens makes it withdraw: a bail" eval 'rc_is 3 && has held=bail && has yielded_to=o/r#19 && [ "$(ctx work/held_take)" = bail ] && ! [ -e "$KST/sessions/$S/ctx/work/held_pr" ] && called "pr close 20 --repo o/r"'
check "take: and the login, which the winner uses, stays" eval 'has login=keep && [ "$(ctx work/held_keep)" = yes ]'
take_case take-keep-cleared '.here = "o/r"'
held_seed "$S" work/held_keep yes
take on --topic export --repo o/r
check "take: a ready take clears an earlier bail's keep" eval 'rc_is 0 && has held=ready && ! [ -e "$KST/sessions/$S/ctx/work/held_keep" ]'

take_case take-cross-free '.here = "o/other"'
take on --topic export --repo o/other
check "take: an issue in another repository with no claim of this fleet's is a bail" eval 'rc_is 3 && has held=bail && grep -q "^next=take o/r#5 in o/r first" <<<"$OUT" && not_called "pr create" && [ "$(ctx work/held_take)" = bail ]'
take_case take-cross-mine ".here = \"o/other\" | .prs = [$(pr o/r 7 octo)]"
held_record "$A" o/r 7 feature/7
take on --topic export --repo o/other
check "take: an issue in another repository this fleet holds is ready, with nothing held here" eval 'rc_is 0 && has held=ready && [ "$(ctx work/held_take)" = ready ] && ! [ -e "$KST/sessions/$S/ctx/work/held_pr" ] && not_called "pr create"'

take_case take-badissue '.here = "o/r"'
take on --topic export --repo o/r --issue 'o/r#x'
check "take: a malformed --issue is a usage error with no gh call" eval 'rc_is 64 && one_next && ! [ -s "$GH_DB.calls" ]'

# --- across the suite -----------------------------------------------------

WRITES=$(cat "$WORK"/cases/*/db.json.writes; for d in "$WORK"/cases/*/origin.git; do git -C "$d" log --all --format='commit-msg %s%n%b' 2>/dev/null; git -C "$d" for-each-ref --format='ref %(refname)' 2>/dev/null; done)
check "content: no HTML comment and no tool name in a title, body or commit message" \
    eval '! grep -E "^(pr-title|pr-body|commit|commit-msg) " <<<"$WRITES" | grep -qiE "<!--|shirabe|koto|niwa"'
check "content: no run, session or fleet id anywhere written" eval '! grep -qE "$A|$B|session/|[0-9a-f]{32}" <<<"$(grep -v "^commit message=.*tree=" <<<"$WRITES")"'
check "content: no store=, run=, topic=, exit=, intent= or mode= line" eval '! grep -qE "(^|[[:space:]])(store|run|topic|exit|intent|mode)=" <<<"$(grep -E "^(pr-title|pr-body|commit-msg) " <<<"$WRITES")"'
CALLS=$(cat "$WORK"/cases/*/db.json.calls)
check "credentials: no output or log carries the token or an Authorization header" \
    eval '! grep -qF "$FAKE_TOKEN" "$ALLOUT" && ! grep -qF "$FAKE_TOKEN" <<<"$CALLS" && ! grep -qi "authorization" "$ALLOUT" && ! grep -qi authorization <<<"$CALLS"'
check "no write against another's pull request: every close names a fleet's own number" \
    eval '[ -z "$(grep -E "^pr (close|edit|comment|ready)" <<<"$CALLS" | grep -vE "^pr close (20|21) ")" ]'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
