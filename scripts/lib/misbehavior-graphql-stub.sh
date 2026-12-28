#!/usr/bin/env bash
# misbehavior-graphql-stub.sh <fixture dir> <query> -- the answer a stubbed gh
# gives `gh api graphql -f query=<query>`, the one request misbehavior.sh
# read --owed makes for the first comments of up to 50 findings. It builds the
# answer from the same REST fixture files the stub serves, so a suite writes
# each comment once. mbt_setup and misbehavior_test.sh copy it beside their gh.
#
# Only a request that names exactly the fields below is answered: GitHub leaves
# out a field that isn't asked for, and this answer always holds them all.
#
# A comment fixture's `last_edited_at`, a key GitHub's REST answer doesn't
# have, is given as lastEditedAt. An issue with no fixture is answered as
# GitHub does: null, an error beside it, and exit 1.
# A `graphql.fail` file makes the request fail with its text, and a
# `graphql.answer` file is served in place of the built answer.
set -uo pipefail
FX=$1 QUERY=$2
key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
if [ -f "$FX/graphql.fail" ]; then cat "$FX/graphql.fail" >&2; exit 1; fi
if [ -f "$FX/graphql.answer" ]; then cat "$FX/graphql.answer"; exit 0; fi
ONE='i[0-9]+:repository\(owner:"[^"]+",name:"[^"]+"\)\{issue\(number:[0-9]+\)\{number comments\(first:[0-9]+\)\{totalCount nodes\{body lastEditedAt author\{__typename login\}\}\}\}\}'
printf '%s\n' "$QUERY" | grep -qE "^query\{$ONE( $ONE)*\}\$" \
    || { echo "stub gh: a GraphQL request of another shape: $QUERY" >&2; exit 1; }
FIRST=$(printf '%s' "$QUERY" | sed -n 's/.*comments(first:\([0-9]*\)).*/\1/p' | sed -n 1p)
printf '%s' "$QUERY" | grep -oE '[a-z]+[0-9]+:repository\(owner:"[^"]+",name:"[^"]+"\)\{issue\(number:[0-9]+\)' \
    | sed -E 's/^([a-z0-9]+):repository\(owner:"([^"]+)",name:"([^"]+)"\)\{issue\(number:([0-9]+)\)$/\1 \2\/\3 \4/' \
    | while read -r alias repo num; do
        c="$FX/$(key "repos/$repo/issues/$num/comments?per_page=100&page=1")"
        if [ ! -f "$FX/$(key "repos/$repo/issues/$num")" ]; then
            jq -cn --arg a "$alias" '{alias: $a, issue: null}'
            continue
        fi
        [ -f "$c" ] || c=/dev/null
        jq -cs --arg a "$alias" --argjson n "$num" --argjson first "$FIRST" '(.[0] // []) as $c
            | {alias: $a, issue: {number: $n, comments: {totalCount: ($c | length),
                nodes: [ $c[:$first][] | {body, lastEditedAt: (.last_edited_at // null),
                    author: (if .user == null then null
                             elif (.user.login | endswith("[bot]")) then {__typename: "Bot", login: (.user.login | rtrimstr("[bot]"))}
                             else {__typename: "User", login: .user.login} end)} ]}}}' "$c"
    done | jq -s '{data: (map({key: .alias, value: {issue}}) | from_entries)}
        + (map(select(.issue == null)) | if length == 0 then {} else {errors: map({type: "NOT_FOUND", path: [.alias, "issue"]})} end)' \
        > "$FX/.graphql.out" || exit 1
cat "$FX/.graphql.out"
if jq -e 'has("errors")' "$FX/.graphql.out" > /dev/null; then
    echo "gh: Could not resolve to an Issue" >&2
    exit 1
fi
