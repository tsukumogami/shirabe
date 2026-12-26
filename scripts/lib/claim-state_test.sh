#!/usr/bin/env bash
# claim-state_test.sh: tests for scripts/lib/claim-state.sh, the one reading of
# an issue's claim against the session's login.
#
#   own_of over an empty list, the login alone, the login beside another
#   account, other accounts only, and a login that differs only in case
#   classify, rule by rule and in the order they run: closed and merged are
#   done before any assignee; an assignee decides before any pull request; an
#   unassigned issue's open closing pull request by a collaborator is held, by
#   a non-collaborator or a deleted account (ghost) contested, by the login
#   free, and a closed unmerged one is ignored; only an issue with neither
#   consults its parent, whose assignees read own, held or contested through
#   the roadmap, and whose closed state or empty list leaves the issue free
#   pr_open, last_activity (the latest of the issue and its open pull
#   requests), age_hours, and silent: true for held through an assignee or a
#   pull request at 168 hours and not at 167, never for contested or for held
#   through the roadmap at any age
#   the login pattern and the scrubber are defined here, and
#   skills/coordinate/scripts/state-common.sh still provides them to its
#   callers by sourcing this file
#
# Usage: bash scripts/lib/claim-state_test.sh
# Needs jq; no network, no gh.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=claim-state.sh
. "$HERE/claim-state.sh"

PASS_COUNT=0
FAIL_COUNT=0
ok() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
bad() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }

# 2026-12-08T00:00:00Z: 168 hours after the default updatedAt below.
NOW=1796688000
# cls <facts-json>: classify for the login `me`, compact, with defaults for an
# open issue updated 2026-12-01T00:00:00Z.
cls() {
    printf '%s' "$1" | jq -c '{state: "OPEN", updatedAt: "2026-12-01T00:00:00Z", assignees: [],
        closing: [], referencing: [], parent: null} + .' | cs_classify me "${2:-$NOW}"
}
# pick <facts-json> <fields>: the named fields of the reading, space-joined.
# A double-quoted object with a comma written anywhere inside its braces goes
# through a variable first: straight in "$(pick "{...,...}" ...)", bash 3.2
# (macOS's /bin/bash) brace-expands it at each comma and calls pick once per
# piece. A comma that only comes from an expansion, as in $(pr ...), is safe.
pick() { cls "$1" "${3:-$NOW}" | jq -r "[$2] | map(tostring) | join(\" \")"; }
pr() { # pr <author or null> <association> [state] [merged]
    local author='"'"$1"'"'
    [ "$1" = null ] && author=null
    printf '{"number":5,"url":"https://github.com/acme/widgets/pull/5","state":"%s","merged":%s,"author":%s,"association":"%s","updatedAt":"2026-12-01T00:00:00Z"}' \
        "${3:-OPEN}" "${4:-false}" "$author" "$2"
}

echo "== own_of =="
eq "an empty list is none" none "$(own_of me)"
eq "the login alone is own" own "$(own_of me me)"
eq "the login beside another account is contested" contested "$(own_of me someone-else me)"
eq "other accounts only are held" held "$(own_of me a b)"
eq "logins compare case-insensitively" own "$(own_of me Me)"

echo "== done before anything else =="
eq "a closed issue is done, whoever is assigned" "done closed" \
    "$(pick '{"state":"CLOSED","assignees":["someone-else"]}' '.claim, .claim_via')"
facts="{\"closing\":[$(pr bob MEMBER MERGED true)],\"assignees\":[\"me\"]}"
eq "a merged closing pull request is done" "done merged-pr" \
    "$(pick "$facts" '.claim, .claim_via')"

echo "== the assignee list decides =="
eq "assigned to another account: held by it" "held someone-else assignee" \
    "$(pick '{"assignees":["someone-else"]}' '.claim, (.holders | join(",")), .claim_via')"
eq "assigned to the login: own" "own assignee" "$(pick '{"assignees":["me"]}' '.claim, .claim_via')"
eq "assigned to both: contested, the other account the holder" "contested someone-else" \
    "$(pick '{"assignees":["me","someone-else"]}' '.claim, (.holders | join(","))')"
facts="{\"assignees\":[\"me\"],\"closing\":[$(pr bob NONE)]}"
eq "an assignee decides before an open closing pull request" "own assignee true" \
    "$(pick "$facts" '.claim, .claim_via, .pr_open')"

echo "== an unassigned issue's open closing pull requests =="
for assoc in OWNER MEMBER COLLABORATOR; do
    eq "an open pull request by an $assoc: held by its author" "held bob pr" \
        "$(pick "{\"closing\":[$(pr bob "$assoc")]}" '.claim, (.holders | join(",")), .claim_via')"
done
eq "an open pull request by a non-collaborator: contested" "contested outsider" \
    "$(pick "{\"closing\":[$(pr outsider CONTRIBUTOR)]}" '.claim, (.holders | join(","))')"
eq "an open pull request by a deleted account: contested by ghost" "contested ghost" \
    "$(pick "{\"closing\":[$(pr null NONE)]}" '.claim, (.holders | join(","))')"
eq "an open pull request by the login: free" "free true" \
    "$(pick "{\"closing\":[$(pr me OWNER)]}" '.claim, .pr_open')"
eq "a closed unmerged pull request is ignored: free" "free none false" \
    "$(pick "{\"closing\":[$(pr bob MEMBER CLOSED)]}" '.claim, .claim_via, .pr_open')"
eq "the deciding pull request is named" "https://github.com/acme/widgets/pull/5" \
    "$(pick "{\"closing\":[$(pr bob MEMBER)]}" '.pr')"

echo "== the parent decides only an issue with no claim of its own =="
eq "a parent assigned elsewhere: held through the roadmap" "held someone-else roadmap" \
    "$(pick '{"parent":{"state":"OPEN","assignees":["someone-else"]}}' '.claim, (.holders | join(",")), .claim_via')"
eq "a parent assigned to the login: own through the roadmap" "own roadmap" \
    "$(pick '{"parent":{"state":"OPEN","assignees":["me"]}}' '.claim, .claim_via')"
eq "a parent assigned to both: contested" "contested roadmap" \
    "$(pick '{"parent":{"state":"OPEN","assignees":["me","someone-else"]}}' '.claim, .claim_via')"
eq "an unassigned parent: free" "free none" \
    "$(pick '{"parent":{"state":"OPEN","assignees":[]}}' '.claim, .claim_via')"
eq "a closed parent: free" "free none" \
    "$(pick '{"parent":{"state":"CLOSED","assignees":["someone-else"]}}' '.claim, .claim_via')"
eq "a parent in another repository: free to the login holding it" "free none" \
    "$(pick '{"repo":"acme/widgets","parent":{"repo":"acme/roadmaps","state":"OPEN","assignees":["me"]}}' '.claim, .claim_via')"
eq "a parent in another repository: free to any other login" "free none" \
    "$(pick '{"repo":"acme/widgets","parent":{"repo":"acme/roadmaps","state":"OPEN","assignees":["someone-else"]}}' '.claim, .claim_via')"
eq "a parent in the same repository written in another case: inherited" "own roadmap" \
    "$(pick '{"repo":"Acme/Widgets","parent":{"repo":"acme/widgets","state":"OPEN","assignees":["me"]}}' '.claim, .claim_via')"
eq "a parent whose repository wasn't returned: inherited" "held roadmap" \
    "$(pick '{"repo":"acme/widgets","parent":{"state":"OPEN","assignees":["someone-else"]}}' '.claim, .claim_via')"
eq "an issue whose repository wasn't returned: inherited" "held roadmap" \
    "$(pick '{"parent":{"repo":"acme/roadmaps","state":"OPEN","assignees":["someone-else"]}}' '.claim, .claim_via')"
eq "an issue assigned to the login keeps its own claim under a held parent" "own assignee" \
    "$(pick '{"assignees":["me"],"parent":{"state":"OPEN","assignees":["someone-else"]}}' '.claim, .claim_via')"
facts="{\"closing\":[$(pr bob MEMBER)],\"parent\":{\"state\":\"OPEN\",\"assignees\":[\"me\"]}}"
eq "an open collaborator pull request decides before the parent" "held bob pr" \
    "$(pick "$facts" '.claim, (.holders | join(",")), .claim_via')"

echo "== assignable: whether the login can write an assignment =="
for perm in ADMIN MAINTAIN WRITE TRIAGE; do
    eq "permission $perm: assignable" "true" "$(pick "{\"permission\":\"$perm\"}" '.assignable')"
done
eq "permission READ: not assignable" "false" "$(pick '{"permission":"READ"}' '.assignable')"
eq "an unknown permission: not assignable" "false" "$(pick '{"permission":"NONE"}' '.assignable')"
eq "no permission in the facts: assignable" "true" "$(pick '{}' '.assignable')"
eq "a null permission: assignable" "true" "$(pick '{"permission":null}' '.assignable')"
eq "permission changes no claim: READ on a free issue reads free" "free" "$(pick '{"permission":"READ"}' '.claim')"
echo "== activity and silence =="
eq "last_activity is the latest of the issue and its open pull requests" "2026-12-03T00:00:00Z 120" \
    "$(pick '{"referencing":[{"updatedAt":"2026-12-03T00:00:00Z"}]}' '.last_activity, .age_hours')"
H167=$((NOW - 3600))
eq "held through an assignee at 168 hours is silent" "168 true" \
    "$(pick '{"assignees":["someone-else"]}' '.age_hours, .silent')"
eq "held through an assignee at 167 hours is not" "167 false" \
    "$(pick '{"assignees":["someone-else"]}' '.age_hours, .silent' "$H167")"
eq "held through a pull request at 168 hours is silent" "true" \
    "$(pick "{\"closing\":[$(pr bob MEMBER)]}" '.silent')"
eq "contested is never silent" "false" "$(pick '{"assignees":["me","someone-else"]}' '.silent' $((NOW + 3600 * 600)))"
eq "held through the roadmap is never silent, at 720 hours" "false" \
    "$(pick '{"parent":{"state":"OPEN","assignees":["someone-else"]}}' '.silent' $((NOW + 3600 * 552)))"
eq "own is never silent" "false" "$(pick '{"assignees":["me"]}' '.silent')"

echo "== the silence threshold =="
cs_set_silent_hours 2; eq "cs_set_silent_hours 2 returns 0" 0 $?
eq "at a threshold of 2, held through an assignee at 2 hours is silent" "true" "$(pick '{"assignees":["someone-else"]}' '.silent' $((NOW - 3600 * 166)))"
eq "  ... at 1 hour not" "false" "$(pick '{"assignees":["someone-else"]}' '.silent' $((NOW - 3600 * 167)))"
cs_set_silent_hours 168
for v in -1 1.5 x 1000000 ""; do
    ( cs_set_silent_hours "$v" ) && bad "cs_set_silent_hours accepts [$v]" || ok "cs_set_silent_hours refuses [$v]"
done
eq "the default stays 168: held at 167 hours is not silent" "false" "$(pick '{"assignees":["someone-else"]}' '.silent' "$H167")"

echo "== SHIRABE_TEST_LOGIN (a test setting) =="
eq "unset: returns 1, prints nothing" "1|" "$( ( unset SHIRABE_TEST_LOGIN; o=$(cs_test_login); echo "$?|$o" ) )"
eq "empty: returns 1" "1|" "$( ( SHIRABE_TEST_LOGIN=; o=$(cs_test_login); echo "$?|$o" ) )"
eq "a login: returns 0 and prints it" "0|tester" "$( ( SHIRABE_TEST_LOGIN=tester; o=$(cs_test_login); echo "$?|$o" ) )"
eq "outside the login pattern: returns 2" "2|" "$( ( SHIRABE_TEST_LOGIN='a b'; o=$(cs_test_login); echo "$?|$o" ) )"

echo "== the login pattern and the scrubber =="
for l in someone-else me dependabot[bot] A1; do
    [[ "$l" =~ $RE_LOGIN ]] && ok "RE_LOGIN accepts $l" || bad "RE_LOGIN refuses $l"
done
for l in '-x' 'a b' 'a;b' '' 'a/b'; do
    [[ "$l" =~ $RE_LOGIN ]] && bad "RE_LOGIN accepts [$l]" || ok "RE_LOGIN refuses [$l]"
done
eq "lib_scrub redacts a token" "token [redacted] here" \
    "$(printf 'token ghp_abcdefghijklmnop here' | lib_scrub)"
eq "lib_scrub caps at 300 bytes" 300 "$(head -c 1000 /dev/zero | tr '\0' a | lib_scrub | wc -c | tr -d ' ')"
COORD="$HERE/../../skills/coordinate/scripts"
eq "state-common.sh still provides RE_LOGIN and lib_scrub" "$RE_LOGIN|[redacted]" \
    "$( ( unset RE_LOGIN; unset -f lib_scrub lib_redact; PROG=t; HERE=$COORD; . "$COORD/state-common.sh"
          printf '%s|' "$RE_LOGIN"; printf 'ghp_abcdefghijklmnop' | lib_scrub ) )"
eq "state-common.sh no longer defines them itself" 0 \
    "$(grep -cE '^(RE_LOGIN=|lib_scrub\(\)|lib_redact\(\))' "$COORD/state-common.sh")"

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
