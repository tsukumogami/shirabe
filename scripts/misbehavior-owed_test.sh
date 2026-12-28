#!/usr/bin/env bash
#
# misbehavior-owed_test.sh - which findings `misbehavior.sh read --owed`
# fetches, on fixture issues served by a stubbed gh.
#
# The step a finding owes is misbehavior_test.sh's subject. This suite holds
# that the read fetches in full only the findings the asking run opened and
# those whose opener can't be told, that none of the run's own is left out
# without a word, and that a read which can't be finished ends with 2 and
# hands over no list.
#
# The slow case has 50 findings of other runs beside three of this one's, and
# each read of an issue or its comments takes 0.3 seconds. It runs
# through /coordinate's own bounded read (state-common.sh lib_findings_owed)
# at its default limit. The same read with a limit of one second, and slower
# findings, is stopped and hands over no list.
#
# Usage: bash scripts/misbehavior-owed_test.sh
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-owed-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'
. "$HERE/lib/misbehavior-testlib.sh" || exit 2
mbt_setup "$T"

R=acme/widgets
RUN=coord-one
OWN=$(mbt_hash16 "$RUN")
OTHER=0123456789abcdef
export MISBEHAVIOR_NOW=2026-12-10T12:00Z
unset FINDINGS_READ_DEADLINE GH_ISSUE_DELAY
putj "repos/$R/collaborators/drive-by/permission" '{"permission": "read"}'
putj "repos/$R/collaborators/sweeper[bot]/permission" '{"permission": "write"}'
putj "repos/$R/collaborators/helper[bot]/permission" '{"permission": "read"}'
putj "repos/$R/collaborators/helper/permission" '{"permission": "write"}'

ckey() { printf '%s' "$FX/$(mbt_key "repos/$R/issues/$1/comments?per_page=100&page=1")"; }
ikey() { printf '%s' "$FX/$(mbt_key "repos/$R/issues/$1")"; }

# mk <num> <opener> [<author>]: a finding just opened, as `open` writes it:
# the issue, and one audit comment holding the record and the body's digest.
mk() {
    jq -cn --arg o "$2" --arg id "$(printf '%016d' "$1")" --arg seen "$MBT_OBSERVED" '
        {schema: "misbehavior/1", id: $id, observed: $seen, subject: {role: "worker", ref: "4be1a09c33d7e2f0"},
         opener: $o, self_opened: false, recurs: null, asks: [], accounts: [], sources: [], stopgaps: [],
         records: [{seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-10T00:30Z"}]}' >"$T/f.json"
    jq -j '"Misbehavior finding \(.id)\n\n\(.observed)\n\n```json\n\(tojson)\n```\n"' "$T/f.json" >"$T/body.txt"
    jq --arg d "sha256:$(mbt_sha "$T/body.txt")" --arg a "${3:-finding-bot}" '
        [{user: {login: $a}, body: ("<!-- misbehavior/1 audit -->\n\n```json\n"
            + ({schema: "misbehavior/1-audit", seq: 1, finding: ., body: $d} | tojson) + "\n```\n")}]' \
        "$T/f.json" >"$(ckey "$1")" || exit 2
    jq -n --rawfile b "$T/body.txt" --argjson n "$1" '{number: $n, state: "open", closed_at: null, comments: 1,
        body: $b, labels: [{name: "misbehavior-finding"}]}' >"$(ikey "$1")" || exit 2
}
# change <file> <jq filter> [jq args...]: rewrite a fixture in place.
change() {
    local f=$1 q=$2
    shift 2
    jq "$@" "$q" "$f" >"$T/change.tmp" && mv "$T/change.tmp" "$f" || exit 2
}
# owed: read --owed as the run, its lines in owed.out and its exit in RC.
owed() {
    : >"$FX/.log"
    bash "$SCRIPT" read --owed --opener "$OWN" --repo "$R" --session "$RUN" </dev/null >"$T/owed.out" 2>"$T/owed.err"
    RC=$?
}
# fetched: the issues read in full, in order.
fetched() { sed -n "s|^GET repos/$R/issues/\([0-9]*\)\$|\1|p" "$FX/.log" | sort -n | tr '\n' ' '; }
# expect <name> <want exit> <want output> [<want fetched>]
expect() {
    local got
    got=$(cat "$T/owed.out")
    if [ "$RC" -eq "$2" ] && [ "$got" = "$3" ] && { [ $# -lt 4 ] || [ "$(fetched)" = "$4" ]; }; then
        ok "read --owed: $1"
    else
        bad "read --owed: $1" "exit $RC, want $2
printed: $got
wanted:  $3
fetched: $(fetched)
$(cat "$T/owed.err")"
    fi
}

# ---- the run's own findings among 50 slow ones ------------------------------

n=1
while [ "$n" -le 50 ]; do mk "$n" "$OTHER"; n=$((n + 1)); done
for n in 51 52 53; do mk "$n" "$OWN"; done
# shellcheck disable=SC2046
mbt_search "$R" $(seq 1 53)
WANT="#51 ask-owed
#52 ask-owed
#53 ask-owed"

owed
expect "only the run's own findings are fetched" 0 "$WANT" "51 52 53 "

# bounded: the same read as /coordinate makes it, in a new $T/bounded, its
# exit in RC.
bounded() {
    rm -rf "$T/bounded"
    mkdir "$T/bounded" || exit 2
    (
        PROG=misbehavior-owed_test
        HERE="$HERE/../skills/coordinate/scripts"
        . "$HERE/state-common.sh" || exit 9
        REPO=$R
        lib_findings_owed "$RUN" "$T/bounded"
    ) >"$T/bounded.log" 2>&1
    RC=$?
}
export GH_ISSUE_DELAY=0.3
SECONDS=0
bounded
TOOK=$SECONDS
if [ "$RC" -eq 0 ] && [ "$(cat "$T/bounded/owed.txt")" = "$WANT" ]; then
    ok "read --owed: three own findings among 50 slow ones stay under the limit (${TOOK}s)"
else
    bad "read --owed: three own findings among 50 slow ones stay under the limit" \
        "exit $RC after ${TOOK}s: $(cat "$T/bounded/owed.err" "$T/bounded.log" 2>/dev/null)"
fi

# ---- a read that can't be finished ------------------------------------------

export GH_ISSUE_DELAY=4 FINDINGS_READ_DEADLINE=1
bounded
unset GH_ISSUE_DELAY FINDINGS_READ_DEADLINE
if [ "$RC" -eq 2 ] && [ ! -s "$T/bounded/owed.txt" ] \
    && [ "$(cat "$T/bounded/owed.err")" = "misbehavior.sh read --owed ran past its 1-second deadline" ]; then
    ok "read --owed: a read past its limit is stopped and hands over no list"
else
    bad "read --owed: a read past its limit is stopped and hands over no list" \
        "exit $RC: $(cat "$T/bounded/owed.txt" "$T/bounded/owed.err" "$T/bounded.log" 2>/dev/null)"
fi

mbt_search "$R" 50 51 52 53
echo "gh: Server Error (HTTP 502)" >"$(ckey 52).fail"
owed
expect "one failed read of a finding fails the whole read" 2 ""
rm -f "$(ckey 52).fail"

echo "gh: Server Error (HTTP 502)" >"$FX/graphql.fail"
owed
expect "a failed request for the openers fails the whole read" 2 ""
rm -f "$FX/graphql.fail"

echo '{"data": {"i0": {"issue": {"number": 1, "comments": {"totalCount": 0, "nodes": []}}}}}' >"$FX/graphql.answer"
owed
expect "an answer that holds only some of the findings fails the whole read" 2 ""
rm -f "$FX/graphql.answer"

: >"$FX/graphql.answer"
owed
expect "an empty answer fails the whole read" 2 ""
rm -f "$FX/graphql.answer"

mv "$(ikey 50)" "$T/issue50"
owed
expect "a finding the request can't resolve fails the whole read" 2 ""
mv "$T/issue50" "$(ikey 50)"

# ---- findings whose opener can't be told ------------------------------------

mk 1 "$OTHER"
mk 2 "$OWN"
# 3: no comment at all.
mk 3 "$OTHER"
echo '[]' >"$(ckey 3)"
change "$(ikey 3)" '.comments = 0'
# 4: an audit comment whose block doesn't parse.
mk 4 "$OTHER"
change "$(ckey 4)" '.[0].body = "<!-- misbehavior/1 audit -->\n\n```json\n{\n```\n"'
# 5: another run's, by an account without write access.
mk 5 "$OTHER" drive-by
# 6: an audit comment whose account is gone.
mk 6 "$OTHER"
change "$(ckey 6)" '.[0].user = null'
# 7: its first audit comment is gone, so the next one leads.
mk 7 "$OTHER"
change "$(ckey 7)" '.[0].body |= sub("\"seq\":1,\"finding\""; "\"seq\":2,\"finding\"")'
mbt_search "$R" 1 2 3 4 5 6 7
owed
expect "a finding whose opener can't be told is listed as skipped" 0 "#2 ask-owed
skipped #3 unparsed
skipped #4 unparsed
skipped #5 foreign
skipped #6 foreign
skipped #7 unparsed" "2 3 4 5 6 7 "

mk 2 "$OWN"
change "$(ikey 2)" '.body |= gsub($a; $b)' --arg a "$OWN" --arg b "$OTHER"
mbt_search "$R" 1 2
owed
expect "a finding with an edited body is still found by its opener" 0 "skipped #2 edited" "2 "

# The later comment still names the run; the first was changed to name another.
mk 2 "$OWN"
change "$(ckey 2)" '.[1] = (.[0] | .body |= sub("\"seq\":1,\"finding\""; "\"seq\":2,\"finding\""))
    | .[0].body |= gsub($a; $b) | .[0].last_edited_at = "2026-12-10T08:00:00Z"' --arg a "$OWN" --arg b "$OTHER"
change "$(ikey 2)" '.comments = 2'
owed
expect "a finding whose first audit comment was edited is read in full" 0 "skipped #2 unparsed" "2 "

mk 2 "$OWN"
change "$(ckey 2)" '[range(0; 12) | {user: {login: "drive-by"}, body: "Seen here too."}] + .'
change "$(ikey 2)" '.comments = 13'
owed
expect "a finding whose first audit comment comes after many others is read in full" 0 "#2 ask-owed" "2 "

# A bot's login has no [bot] suffix in the first request's answer. Without it,
# 3's bot, which has no write access, would pass for the person of that name.
mk 1 "$OTHER" 'sweeper[bot]'
mk 2 "$OWN" 'sweeper[bot]'
mk 3 "$OTHER" 'helper[bot]'
mbt_search "$R" 1 2 3
owed
expect "a finding a bot account wrote is told by its opener" 0 "#2 ask-owed
skipped #3 foreign" "2 3 "
mbt_search "$R" 1 2

# ---- findings the first version of the writer left --------------------------

# The fixture is what misbehavior.sh as of #2357, the first version that could
# write, leaves on a stubbed gh after `open --opener coord-one` and `asked`. So
# its opener is the hash of coord-one, which RUN has to stay. mk builds its
# records by hand; this one is a writer's own, with the second audit comment an
# ask adds.

mk 1 "$OTHER"
cp "$HERE/fixtures/misbehavior-first-writer/issue.json" "$(ikey 2)" || exit 2
cp "$HERE/fixtures/misbehavior-first-writer/comments.json" "$(ckey 2)" || exit 2
change "$(ikey 2)" '.number = 2'
owed
expect "a finding written by the first version of the writer is found by its opener" 0 "#2 ask-expired" "2 "

# ---- more own findings than are read at once --------------------------------

for n in 1 2 3 4 5 6 7 8; do mk "$n" "$OWN"; done
mbt_search "$R" 1 2 3 4 5 6 7 8
owed
expect "eight own findings are all listed, in order" 0 "$(for n in 1 2 3 4 5 6 7 8; do echo "#$n ask-owed"; done)" \
    "1 2 3 4 5 6 7 8 "
echo "gh: Server Error (HTTP 502)" >"$(ikey 8).fail"
owed
expect "a failed read among the last of them fails the whole read" 2 ""
rm -f "$(ikey 8).fail"

: >"$FX/.reads"
export GH_ISSUE_DELAY=0.3
owed
unset GH_ISSUE_DELAY
MOST=$(awk '$1 == "+" { if (++n > most) most = n } $1 == "-" { n-- } END { print most + 0 }' "$FX/.reads")
if [ "$RC" -eq 0 ] && [ "$MOST" -ge 2 ] && [ "$MOST" -le 6 ]; then
    ok "read --owed: findings are read several at a time, six at most"
else
    bad "read --owed: findings are read several at a time, six at most" "exit $RC, $MOST at once"
fi

for n in 1 2 3 4 5 6 7 8; do mk "$n" "$OWN" helper; done
owed
ASKED=$(grep -c "^GET repos/$R/collaborators/helper/permission\$" "$FX/.log")
if [ "$RC" -eq 0 ] && [ "$ASKED" -ge 1 ] && [ "$ASKED" -le 6 ]; then
    ok "read --owed: later reads use the permission the first six looked up"
else
    bad "read --owed: later reads use the permission the first six looked up" "exit $RC, asked $ASKED times"
fi

mkdir "$T/nosort"
printf '#!/bin/sh\ncase "$*" in *found.tsv*) exit 2 ;; esac\nexec "%s" "$@"\n' "$(command -v sort)" >"$T/nosort/sort"
chmod +x "$T/nosort/sort"
PATH="$T/nosort:$PATH" owed
expect "search results that can't be sorted end the read" 2 "" ""

mkdir "$T/nolist"
printf '#!/bin/sh\n"%s" "$@" || exit\ncase "$1" in *found.own) rm -f "$2" ;; esac\n' "$(command -v mv)" >"$T/nolist/mv"
chmod +x "$T/nolist/mv"
PATH="$T/nolist:$PATH" owed
expect "a list of findings that can't be opened ends the read" 2 "" ""

mbt_search "$R"
owed
expect "a repository with no findings owes nothing" 0 "" ""

mbt_done misbehavior-owed_test
