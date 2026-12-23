#!/usr/bin/env bash
# unit-claim_test.sh: tests for scripts/unit-claim.sh read, against the gh
# stand-in of scripts/lib/gh-issue-testlib.sh, which answers the claim read
# from a fixture and logs every call.
#
#   an issue assigned to another account: verdict=, claim=held,
#   holders=someone-else and next= as key=value lines, exit 10
#   free (no assignee, no open closing pull request) and own: exit 0 with
#   claim=free and claim=own; closed or merged: exit 12, claim=done
#   an unassigned issue's open closing pull request: held by an OWNER, MEMBER
#   or COLLABORATOR (exit 10), contested by a non-collaborator or a deleted
#   account as ghost (exit 11); closed unmerged and the login's own read free
#   --parent: held, own and contested through the roadmap (via=roadmap,
#   exits 10, 0, 11), free under an unassigned or closed parent; an issue
#   with its own assignee or a collaborator's pull request reads as without
#   --parent; a roadmap-held reading is never silent; one read call, no write
#   a rate limit, a truncated assignee or pull-request list, and an issue or
#   parent outside --allow-repos: exit 2, claim=unreadable, reason= and next=,
#   never claim=free; an outside issue makes no gh call; usage errors exit 64
#   --login defaults to the token's login, read inside the same call; a login
#   that does not match the pattern is exit 2 with a reason and never appears
#   on an output line
#   verify-take: exit 0 on the login alone, 10 on another account beside or
#   instead of it (first read), 13 after the third read with the login
#   missing, with a next= on collaborator access; a lagging read is retried;
#   no --parent. verify-release: exit 0 without the login, 13 after the third
#   read with it; a failed read is exit 2 and never claim=free. A hand-back
#   leaves the issue free for a second login's read and take.
#
# Usage: bash scripts/unit-claim_test.sh
# Needs jq; no network.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
UC="$HERE/unit-claim.sh"
# shellcheck source=lib/gh-issue-testlib.sh
. "$HERE/lib/gh-issue-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
ok() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
bad() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-claim-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
GHD="$T/gh"
gh_issue_stand_in "$GHD"
# 2026-12-08T00:00:00Z, 168 hours after the fixtures' updatedAt.
export UNIT_CLAIM_NOW=1796688000

# read_claim <facts-json> [args...]: runs `read --issue acme/widgets#7` (unless
# args name another --issue) against the facts; sets OUT, RC, READS, WRITES.
read_claim() {
    local facts="$1"
    shift
    gh_issue_claim "$GHD" "$facts"
    : > "$GHD/calls.log"
    case " $* " in *" --issue "*) ;; *) set -- --issue acme/widgets#7 "$@" ;; esac
    OUT=$(bash "$UC" read "$@" 2>"$T/err")
    RC=$?
    READS=$(grep -c '^api graphql' "$GHD/calls.log")
    WRITES=$(gh_issue_writes "$GHD")
}
line() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }
has() { case $'\n'"$OUT" in *$'\n'"$1="*) echo yes ;; *) echo no ;; esac; }

echo "== held, free, own, done =="
read_claim '{"assignees":["someone-else"]}' --login me
eq "assigned to someone-else: exit 10" 10 "$RC"
eq "  ... claim=held holders=someone-else verdict=take-held" "held someone-else take-held" \
    "$(line claim) $(line holders) $(line verdict)"
eq "  ... a next= way forward" "ask @someone-else to unassign acme/widgets#7, or reassign it on GitHub, then re-run" "$(line next)"
eq "  ... key=value lines only" 0 "$(printf '%s\n' "$OUT" | grep -cv '^[a-z_]*=')"
eq "  ... one read call, no write" "1|" "$READS|$WRITES"
read_claim '{}' --login me
eq "free: exit 0, claim=free, verdict=take-free" "0 free take-free" "$RC $(line claim) $(line verdict)"
eq "  ... no next=" no "$(has next)"
read_claim '{"assignees":["me"]}' --login me
eq "own: exit 0, claim=own, verdict=take-own" "0 own take-own" "$RC $(line claim) $(line verdict)"
read_claim '{"state":"CLOSED"}' --login me
eq "closed: exit 12, claim=done" "12 done" "$RC $(line claim)"
read_claim '{"closing":[{"state":"MERGED","merged":true,"author":"bob"}]}' --login me
eq "a merged closing pull request: exit 12, claim=done, via=merged-pr" "12 done merged-pr" "$RC $(line claim) $(line via)"
read_claim '{"assignees":["me","someone-else"]}' --login me
eq "assigned to both: exit 11, claim=contested" "11 contested" "$RC $(line claim)"

echo "== an unassigned issue's open closing pull requests =="
for assoc in OWNER MEMBER COLLABORATOR; do
    read_claim "{\"closing\":[{\"author\":\"bob\",\"association\":\"$assoc\"}]}" --login me
    eq "a pull request by an $assoc: exit 10, held by its author" "10 held bob pr" \
        "$RC $(line claim) $(line holders) $(line via)"
done
read_claim '{"closing":[{"number":9,"author":"outsider","association":"CONTRIBUTOR"}]}' --login me
eq "a non-collaborator's pull request: exit 11, contested by its author" "11 contested outsider" \
    "$RC $(line claim) $(line holders)"
eq "  ... next= names the pull request and says a person decides" \
    "acme/widgets#7 has open pull request https://github.com/acme/widgets/pull/9 by @outsider, not a collaborator; a person closes it or assigns the issue, then re-run" \
    "$(line next)"
read_claim '{"closing":[{"author":null,"association":"NONE"}]}' --login me
eq "a deleted account's pull request: exit 11, contested by ghost" "11 contested ghost" \
    "$RC $(line claim) $(line holders)"
read_claim '{"closing":[{"state":"CLOSED","author":"bob","association":"MEMBER"}]}' --login me
eq "a closed unmerged pull request is ignored: free" "0 free" "$RC $(line claim)"
read_claim '{"closing":[{"author":"me","association":"OWNER"}]}' --login me
eq "the login's own pull request: free" "0 free" "$RC $(line claim)"

echo "== where the login can't assign issues =="
read_claim '{"permission":"READ"}' --login me
eq "a free issue, READ: exit 14, take-needs-assignment, assignable=no" "14 free take-needs-assignment no" \
    "$RC $(line claim) $(line verdict) $(line assignable)"
eq "  ... next= names the repository and the login" \
    "@me can't assign issues in acme/widgets; get acme/widgets#7 assigned to @me the way acme/widgets assigns issues, then re-run" \
    "$(line next)"
eq "  ... the permission rides the one read, and nothing is written" "1|" "$READS|$WRITES"
read_claim '{"permission":"READ","assignees":["me"]}' --login me
eq "an issue assigned to the login, READ: exit 0, take-own" "0 own take-own no" "$RC $(line claim) $(line verdict) $(line assignable)"
read_claim '{"permission":"READ","assignees":["someone-else"]}' --login me
eq "an issue held elsewhere, READ: exit 10 as before" "10 held take-held" "$RC $(line claim) $(line verdict)"
read_claim '{"permission":"READ","parent":{"number":1,"assignees":["me"]}}' --login me --parent acme/widgets#1
eq "a milestone owned through its roadmap, READ: exit 14" "14 own roadmap take-needs-assignment" "$RC $(line claim) $(line via) $(line verdict)"
read_claim '{"permission":"TRIAGE"}' --login me
eq "a free issue, TRIAGE: exit 0, take-free, assignable=yes" "0 take-free yes" "$RC $(line verdict) $(line assignable)"
read_claim '{}' --login me
eq "a free issue, no permission returned: exit 0, take-free" "0 take-free yes" "$RC $(line verdict) $(line assignable)"

echo "== --parent =="
P='"parent":{"repo":"acme/widgets","number":1,'
read_claim "{$P\"assignees\":[\"someone-else\"]}}" --login me --parent acme/widgets#1
eq "a parent assigned to someone-else: exit 10, held, via=roadmap" "10 held roadmap someone-else" \
    "$RC $(line claim) $(line via) $(line holders)"
eq "  ... one read call, no write" "1|" "$READS|$WRITES"
eq "  ... the parent rides the same call" 1 "$(grep -c -- '-F pnumber=1' "$GHD/calls.log")"
eq "  ... parent= names it" "acme/widgets#1" "$(line parent)"
read_claim "{\"updatedAt\":\"2026-11-01T00:00:00Z\",$P\"assignees\":[\"someone-else\"]}}" --login me --parent acme/widgets#1
eq "  ... never silent, at any age" "false" "$(line silent)"
read_claim "{$P\"assignees\":[\"me\"]}}" --login me --parent acme/widgets#1
eq "a parent assigned to the login: exit 0, own, via=roadmap, verdict=take-free" "0 own roadmap take-free" \
    "$RC $(line claim) $(line via) $(line verdict)"
read_claim "{$P\"assignees\":[\"me\",\"someone-else\"]}}" --login me --parent acme/widgets#1
eq "a parent assigned to both: exit 11, contested" "11 contested roadmap" "$RC $(line claim) $(line via)"
read_claim "{$P\"assignees\":[]}}" --login me --parent acme/widgets#1
eq "an unassigned parent: free" "0 free" "$RC $(line claim)"
read_claim "{$P\"state\":\"CLOSED\",\"assignees\":[\"someone-else\"]}}" --login me --parent acme/widgets#1
eq "a closed parent: free" "0 free" "$RC $(line claim)"
read_claim "{\"assignees\":[\"me\"],$P\"assignees\":[\"someone-else\"]}}" --login me --parent acme/widgets#1
eq "an issue assigned to the login reads own as without --parent" "0 own assignee" "$RC $(line claim) $(line via)"
read_claim "{\"closing\":[{\"author\":\"bob\",\"association\":\"MEMBER\"}],$P\"assignees\":[\"me\"]}}" --login me --parent acme/widgets#1
eq "a collaborator's open pull request reads as without --parent" "10 held bob pr" \
    "$RC $(line claim) $(line holders) $(line via)"
P2='"parent":{"repo":"acme/roadmaps","number":1,'
read_claim "{$P2\"assignees\":[\"me\"]}}" --login me --parent acme/roadmaps#1
eq "a parent in another repository assigned to the login: free, via=none" "0 free none take-free" \
    "$RC $(line claim) $(line via) $(line verdict)"
read_claim "{$P2\"assignees\":[\"someone-else\"]}}" --login me --parent acme/roadmaps#1
eq "a parent in another repository assigned elsewhere: free" "0 free none" "$RC $(line claim) $(line via)"
read_claim "{\"repo\":\"Acme/Widgets\",$P\"assignees\":[\"me\"]}}" --login me --parent acme/widgets#1
eq "a parent in the same repository, another case: own via roadmap" "0 own roadmap" "$RC $(line claim) $(line via)"
read_claim '{}' --login me --parent acme/roadmaps#1
eq "a parent GitHub doesn't return: exit 2, unreadable" "2 unreadable" "$RC $(line claim)"

echo "== --issue-parent =="
IP='"issue_parent":{"number":3,'
read_claim "{$IP\"assignees\":[\"someone-else\"]}}" --login me --issue-parent
eq "a sub-issue under a held roadmap: exit 10, held through it" "10 held someone-else roadmap take-held" \
    "$RC $(line claim) $(line holders) $(line via) $(line verdict)"
eq "  ... parent= names the issue's own parent" acme/widgets#3 "$(line parent)"
eq "  ... one read call, no write" "1|" "$READS|$WRITES"
case "$(sed -n 's/^.*-f query=//p' "$GHD/calls.log")" in *"parent { number"*) ok "  ... the issue's parent is asked in the same call" ;;
    *) bad "  ... the query does not ask the issue's parent" ;; esac
read_claim "{$IP\"assignees\":[\"me\"]}}" --login me --issue-parent
eq "a sub-issue under the login's own roadmap: own through it, take-free" "0 own roadmap take-free" \
    "$RC $(line claim) $(line via) $(line verdict)"
read_claim "{$IP\"assignees\":[]}}" --login me --issue-parent
eq "a sub-issue under a free roadmap: free" "0 free acme/widgets#3" "$RC $(line claim) $(line parent)"
read_claim "{\"issue_parent\":{\"repo\":\"acme/elsewhere\",\"number\":3,\"assignees\":[\"someone-else\"]}}" --login me --issue-parent
eq "a parent in another repository is not read: free, parent= empty" "0 free " "$RC $(line claim) $(line parent)"
read_claim "{\"issue_parent\":{\"repo\":\"Acme/Widgets\",\"number\":3,\"assignees\":[\"someone-else\"]}}" --login me --issue-parent
eq "a parent whose repository GitHub spells in another case is the same repository" "10 held Acme/Widgets#3" \
    "$RC $(line claim) $(line parent)"
read_claim '{}' --login me --issue-parent
eq "an issue with no parent reads by itself" "0 free " "$RC $(line claim) $(line parent)"
read_claim "{\"assignees\":[\"me\"],$IP\"assignees\":[\"someone-else\"]}}" --login me --issue-parent
eq "an issue assigned to the login reads own as without a parent" "0 own assignee" "$RC $(line claim) $(line via)"
read_claim "{\"truncated\":\"issue_parent\",$IP\"assignees\":[\"someone-else\"]}}" --login me --issue-parent
eq "a truncated parent assignee list: exit 2, unreadable" "2 unreadable" "$RC $(line claim)"
read_claim '{}' --login me --issue-parent --parent acme/roadmaps#1
eq "--issue-parent with --parent: exit 64" 64 "$RC"
bash "$UC" verify-take --issue acme/widgets#7 --login me --issue-parent >/dev/null 2>&1
eq "verify-take accepts no --issue-parent: exit 64" 64 $?

echo "== SHIRABE_TEST_LOGIN (a test setting) =="
export SHIRABE_TEST_LOGIN=tester
read_claim '{"assignees":["me"]}'
eq "the test login stands in for the viewer: the token's own issue reads held" "10 tester held me" \
    "$RC $(line login) $(line claim) $(line holders)"
# "viewer {" and not "viewer": the query now asks for viewerPermission too.
case "$(sed -n 's/^.*-f query=//p' "$GHD/calls.log")" in *"viewer {"*) bad "  ... the viewer is still asked" ;;
    *) ok "  ... the viewer is not asked" ;; esac
read_claim '{"assignees":["me"]}' --login me
eq "--login wins over the test login" "0 me own" "$RC $(line login) $(line claim)"
SHIRABE_TEST_LOGIN='bad login!' read_claim '{}'
eq "a test login outside the login pattern: exit 2, unreadable, no read" "2 unreadable 0" "$RC $(line claim) $READS"
SHIRABE_TEST_LOGIN= read_claim '{"assignees":["me"]}'
eq "an empty test login is unset: the viewer's own reads own" "0 own" "$RC $(line claim)"
unset SHIRABE_TEST_LOGIN

echo "== failed reads are never free =="
unreadable_case() { # unreadable_case <label>
    eq "$1: exit 2" 2 "$RC"
    eq "$1: claim=unreadable, reason= and next=" "unreadable yes yes" "$(line claim) $(has reason) $(has next)"
    case "$OUT" in *claim=free*) bad "$1: printed claim=free" ;; *) ok "$1: no claim=free" ;; esac
}
gh_issue_claim_fail "$GHD" "GraphQL: API rate limit exceeded for user ID 1."
: > "$GHD/calls.log"
OUT=$(bash "$UC" read --issue acme/widgets#7 --login me 2>/dev/null); RC=$?
unreadable_case "a rate limit"
case "$(line next)" in "re-run after the rate limit resets"*) ok "  ... next= says to wait for the reset" ;;
    *) bad "  ... rate-limit next=: [$(line next)]" ;; esac
read_claim '{"truncated":"assignees","assignees":["someone-else"]}' --login me
unreadable_case "a truncated assignee list"
read_claim '{"truncated":"closing"}' --login me
unreadable_case "a truncated pull-request list"
read_claim '{}' --login me --allow-repos acme/other,acme/more
unreadable_case "an issue outside --allow-repos"
eq "  ... refused before any gh call" 0 "$READS"
read_claim '{}' --login me --allow-repos ACME/Widgets
eq "an issue inside --allow-repos, in any case, reads" "0 free" "$RC $(line claim)"
read_claim "{$P\"assignees\":[]}}" --login me --allow-repos acme/widgets --parent acme/roadmaps#1
unreadable_case "a parent outside --allow-repos"
read_claim '{"repo":"acme/elsewhere"}' --issue 7 --login me --allow-repos acme/widgets
unreadable_case "a bare issue whose repository is outside --allow-repos"

echo "== the login =="
read_claim '{"viewer":"someone","assignees":["someone"]}'
eq "--login defaults to the token's login: own" "0 own someone" "$RC $(line claim) $(line login)"
eq "  ... read inside the one call" 1 "$READS"
eq "  ... no separate gh api user call" 0 "$(grep -c '^api user' "$GHD/calls.log")"
read_claim '{}' --login 'bad login;x'
unreadable_case "a --login that does not match the pattern"
case "$OUT" in *"bad login"*) bad "  ... the bad login reached an output line" ;; *) ok "  ... the bad login is on no output line" ;; esac
eq "  ... no gh call" 0 "$READS"
read_claim '{"viewer":"x y"}'
unreadable_case "a token login that does not match the pattern"
case "$OUT" in *"x y"*) bad "  ... the bad token login reached an output line" ;; *) ok "  ... the bad token login is on no output line" ;; esac

echo "== a bare issue number =="
read_claim '{"repo":"acme/widgets","assignees":["someone-else"]}' --issue 7 --login me
eq "a bare number reads the current directory's repository" "10 acme/widgets#7" "$RC $(line issue)"
eq "  ... through gh's placeholders, in the one call" 1 "$(grep -c -- '-F owner={owner} -F repo={repo}' "$GHD/calls.log")"

echo "== verify-take =="
export UNIT_CLAIM_RETRY_DELAY=0
# verify <mode> <facts-json>... [-- args]: runs <mode> --issue acme/widgets#7
# --login me against a read sequence; sets OUT, RC, READS, WRITES.
verify() {
    local mode="$1" facts=()
    shift
    while [ "$#" -gt 0 ] && [ "$1" != -- ]; do facts+=("$1"); shift; done
    [ "$#" -gt 0 ] && shift
    gh_issue_claim_seq "$GHD" "${facts[@]}"
    : > "$GHD/calls.log"
    OUT=$(bash "$UC" "$mode" --issue acme/widgets#7 --login me "$@" 2>"$T/err")
    RC=$?
    READS=$(grep -c '^api graphql' "$GHD/calls.log")
    WRITES=$(gh_issue_writes "$GHD")
}
verify verify-take '{"assignees":["me"]}'
eq "the login alone: exit 0" 0 "$RC"
eq "  ... claim=own verdict=take-confirmed, one read" "own take-confirmed 1" "$(line claim) $(line verdict) $READS"
eq "  ... no next=, no write" "no|" "$(has next)|$WRITES"
gh_issue_claim_seq "$GHD" '{"assignees":["me"]}'
SHIRABE_TEST_LOGIN=tester bash "$UC" verify-take --issue acme/widgets#7 >"$T/out" 2>"$T/err"
TL_RC=$?
eq "the test login doesn't apply to a verify mode: the token's write reads confirmed" "0 me take-confirmed" \
    "$TL_RC $(sed -n 's/^login=//p' "$T/out") $(sed -n 's/^verdict=//p' "$T/out")"
verify verify-take '{"assignees":["me","someone-else"]}'
eq "another account beside the login: exit 10" 10 "$RC"
eq "  ... verdict=take-crowded, holders=someone-else, a reason=" "take-crowded someone-else yes" \
    "$(line verdict) $(line holders) $(has reason)"
case "$(line next)" in *"--remove-assignee me"*@someone-else*) ok "  ... next= removes only the login and names the other account" ;;
    *) bad "  ... crowded next=: [$(line next)]" ;; esac
verify verify-take '{"assignees":["someone-else"]}'
eq "another account alone, the login missing: exit 10, not 13" "10 take-crowded" "$RC $(line verdict)"
case "$(line next)" in *@someone-else*) ok "  ... next= names that account" ;; *) bad "  ... next=: [$(line next)]" ;; esac
eq "  ... decided on the first read" 1 "$READS"
verify verify-take '{}'
eq "the login missing after the third read: exit 13" "13 take-dropped 3" "$RC $(line verdict) $READS"
case "$(line next)" in *collaborator*"Issues write permission"*) ok "  ... next= points at collaborator access or the token's Issues write" ;;
    *) bad "  ... dropped next=: [$(line next)]" ;; esac
verify verify-take '{}' '{}' '{"assignees":["me"]}'
eq "a read lagging behind the write is retried, then confirms" "0 take-confirmed 3" "$RC $(line verdict) $READS"
eq "  ... reads=3" 3 "$(line reads)"
verify verify-take '{}' '{"assignees":["me","someone-else"]}'
eq "another account on the second read: exit 10 there" "10 2" "$RC $READS"
verify verify-take "{\"parent\":{\"assignees\":[\"me\"]}}"
eq "an unassigned issue reads as login missing, whatever a roadmap issue holds" "13 take-dropped" "$RC $(line verdict)"
bash "$UC" verify-take --issue acme/widgets#7 --login me --parent acme/roadmaps#1 >/dev/null 2>&1
eq "verify-take accepts no --parent: exit 64" 64 $?
gh_issue_claim_fail "$GHD" "connection refused"
OUT=$(bash "$UC" verify-take --issue acme/widgets#7 --login me 2>/dev/null); RC=$?
unreadable_case "verify-take, a failed read"

echo "== verify-release =="
verify verify-release '{}'
eq "no login on the issue: exit 0, verdict=released" "0 released free" "$RC $(line verdict) $(line claim)"
verify verify-release '{"assignees":["someone-else"]}'
eq "another account only: released" "0 released" "$RC $(line verdict)"
verify verify-release '{"assignees":["me"]}'
eq "the login still listed after the third read: exit 13, release-pending" "13 release-pending 3" \
    "$RC $(line verdict) $READS"
case "$(line next)" in *"--remove-assignee me"*) ok "  ... next= names the removal" ;; *) bad "  ... next=: [$(line next)]" ;; esac
verify verify-release '{"assignees":["me"]}' '{}'
eq "a release the second read shows: exit 0" "0 released 2" "$RC $(line verdict) $READS"
eq "  ... no write" "" "$WRITES"
bash "$UC" verify-release --issue acme/widgets#7 --login me --parent acme/roadmaps#1 >/dev/null 2>&1
eq "verify-release accepts no --parent: exit 64" 64 $?
gh_issue_claim_fail "$GHD" "connection refused"
OUT=$(bash "$UC" verify-release --issue acme/widgets#7 --login me 2>/dev/null); RC=$?
unreadable_case "verify-release, a failed read"

echo "== a hand-back leaves the issue free for a second run =="
gh_issue_claim "$GHD" '{}'
gh issue edit 7 --repo acme/widgets --add-assignee me
bash "$UC" verify-take --issue acme/widgets#7 --login me >/dev/null 2>&1
eq "the take confirms" 0 $?
gh issue edit 7 --repo acme/widgets --remove-assignee me
bash "$UC" verify-release --issue acme/widgets#7 --login me >/dev/null 2>&1
eq "the hand-back confirms" 0 $?
OUT=$(bash "$UC" read --issue acme/widgets#7 --login other 2>/dev/null); RC=$?
eq "a second run's read prints claim=free" "0 free" "$RC $(line claim)"
gh issue edit 7 --repo acme/widgets --add-assignee other
bash "$UC" verify-take --issue acme/widgets#7 --login other >/dev/null 2>&1
eq "  ... and its take confirms" 0 $?

echo "== usage =="
bash "$UC" read --login me >/dev/null 2>&1; eq "a missing --issue: exit 64" 64 $?
bash "$UC" read --issue acme/widgets#7 --bogus >/dev/null 2>&1; eq "an unknown flag: exit 64" 64 $?
bash "$UC" read --issue 'acme widgets#7' >/dev/null 2>&1; eq "a malformed --issue: exit 64" 64 $?
bash "$UC" read --issue 7 --parent 1 >/dev/null 2>&1; eq "a --parent without its repository: exit 64" 64 $?
bash "$UC" take --issue 7 >/dev/null 2>&1; eq "an unknown mode: exit 64" 64 $?
bash "$UC" >/dev/null 2>&1; eq "no mode: exit 64" 64 $?

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
