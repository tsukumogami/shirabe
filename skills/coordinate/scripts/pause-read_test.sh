#!/usr/bin/env bash
# pause-read_test.sh -- pause-read.sh, the one evaluator of the record's
# pauses.
#
# Covers: a `time` pause in force before its minute and met at it; a `lifted`
# pause in force while its row stands; `merged` and `tag` conditions read
# live, met, unmet and unreadable (an unreadable condition holds); coverage by
# an `all` pause and by a unit's own pause, with the `<tag>: <title>` and
# `<owner/repo>#<n>` forms; a go-ahead letting its unit through an `all`
# pause and through its own pause; a pause or go-ahead on `Feature N` and
# the unit `Milestone N` (and the reverse) matching by tag key, while
# `Feature 2` matches no `Milestone 12`, `Feature 02` or `#2`; rows of other
# kinds ignored; and a file that isn't Standing rows (2).
#
# Runs offline on the gh-board stand-in.
# Usage: bash skills/coordinate/scripts/pause-read_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }
T=$(mktemp -d "${TMPDIR:-/tmp}/pause-read-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
# The conditions are read through the gh-board stand-in.
mkdir -p "$T/bin" "$T/board"
ln -s "$HERE/testdata/gh-board" "$T/bin/gh"
export PATH="$T/bin:$PATH" GH_BOARD_DIR="$T/board"
PR_="$HERE/pause-read.sh"

row() { # row <id> <kind> <on> <until>
    jq -nc --arg s "$1" --arg k "$2" --arg o "$3" --arg u "$4" \
        '{standing: $s, kind: $k, on: $o, until: $u, what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}'
}
standing() { # standing <row>...: a file of Standing rows
    printf '%s\n' "$@" | jq -s '{standing: .}' > "$T/standing.json"
}
units() { printf '%s\n' "$@" | jq -R . | jq -s . > "$T/units.json"; }
read_() { bash "$PR_" --standing "$T/standing.json" --units "$T/units.json"; }

echo '{"state":"MERGED"}' > "$T/board/prview-30.out"
echo '{"state":"OPEN"}' > "$T/board/prview-31.out"
echo 'gh: Could not resolve to a PullRequest (HTTP 404)' > "$T/board/prview-99.err"; echo 1 > "$T/board/prview-99.rc"
echo '{"ref":"refs/tags/v1.0.0","object":{"sha":"abc"}}' > "$T/board/tag-v1.0.0.out"
echo 'gh: Not Found (HTTP 404)' > "$T/board/tag-v2.0.0.err"; echo 1 > "$T/board/tag-v2.0.0.rc"

echo "== time =="
standing "$(row s1 pause all "time 2026-10-07T14:00Z")"
units "Feature 2" "#12"
OUT=$(BL_NOW=2026-10-07T13:59Z read_)
eq "a time pause is in force before its minute" "in-force s1" "$(printf '%s' "$OUT" | jq -r '"\(.pauses[0].state) \(.all)"')"
eq "  ... and an all pause covers every unit" "s1 s1" "$(printf '%s' "$OUT" | jq -r '[.covers["Feature 2"], .covers["#12"]] | join(" ")')"
OUT=$(BL_NOW=2026-10-07T14:00Z read_)
eq "a time pause is met at its minute" "met null" "$(printf '%s' "$OUT" | jq -r '"\(.pauses[0].state) \(.all)"')"
eq "  ... and covers nothing" "null" "$(printf '%s' "$OUT" | jq -c '.covers["Feature 2"]')"

echo "== lifted and unit scope =="
standing "$(row s2 pause "Feature 9" lifted)" "$(row s3 pause "acme/widgets#12" lifted)"
units "Feature 9: a paused state" "Feature 2" "#12"
OUT=$(read_)
eq "a lifted pause is in force while its row stands" in-force "$(printf '%s' "$OUT" | jq -r '.pauses[0].state')"
eq "a unit's pause covers it in its <tag>: <title> form" s2 "$(printf '%s' "$OUT" | jq -r '.covers["Feature 9: a paused state"]')"
eq "  ... and no other unit" null "$(printf '%s' "$OUT" | jq -c '.covers["Feature 2"]')"
eq "an owner/repo#n pause covers the #n unit" s3 "$(printf '%s' "$OUT" | jq -r '.covers["#12"]')"
eq "no all pause stands" null "$(printf '%s' "$OUT" | jq -c '.all')"

echo "== merged and tag =="
standing "$(row s4 pause "Feature 2" "merged acme/widgets#30")" "$(row s5 pause "Feature 3" "merged acme/widgets#31")" \
    "$(row s6 pause "Feature 4" "tag acme/widgets v1.0.0")" "$(row s7 pause "Feature 5" "tag acme/widgets v2.0.0")" \
    "$(row s8 pause "Feature 6" "merged acme/widgets#99")"
units "Feature 2" "Feature 3" "Feature 4" "Feature 5" "Feature 6"
OUT=$(read_)
eq "merged met, merged unmet, tag met, tag missing, a missing pull request unreadable" \
    "met in-force met in-force unreadable" "$(printf '%s' "$OUT" | jq -r '[.pauses[].state] | join(" ")')"
eq "met pauses cover nothing; an unreadable one holds" "null s5 null s7 s8" \
    "$(printf '%s' "$OUT" | jq -r '[.covers["Feature 2", "Feature 3", "Feature 4", "Feature 5", "Feature 6"]] | map(. // "null") | join(" ")')"

echo "== go-ahead =="
standing "$(row s1 pause all lifted)" "$(row s2 pause "Feature 2" lifted)" "$(row s3 go-ahead "Feature 2" "")" \
    "$(row s4 answer "" "")"
units "Feature 2" "Feature 3"
OUT=$(read_)
eq "a go-ahead lets its unit through an all pause and its own" null "$(printf '%s' "$OUT" | jq -c '.covers["Feature 2"]')"
eq "  ... and no other unit" s1 "$(printf '%s' "$OUT" | jq -r '.covers["Feature 3"]')"
eq "the go-ahead is listed; the answer row is no pause" "s3 2" "$(printf '%s' "$OUT" | jq -r '"\(.go_aheads[0].standing) \(.pauses | length)"')"
eq "  ... and named as what lets Feature 2 through, for readers to print" '{"Feature 2":"s3"}' "$(printf '%s' "$OUT" | jq -c '.through')"
standing "$(row s1 pause all lifted)" "$(row s3 go-ahead "#12" "")"
units "acme/widgets#12"
eq "a go-ahead on #12 lets owner/repo#12 through, and through says so" 'null {"acme/widgets#12":"s3"}' "$(read_ | jq -c '[.covers["acme/widgets#12"], .through] | map(tojson) | join(" ")' -r)"

echo "== Feature/Milestone rename =="
standing "$(row s1 pause "Feature 3" lifted)"
units "Milestone 3" "Milestone 3: Sandbox" "Feature 3" "Milestone 13" "Milestone 13: x"
eq "a pause on Feature 3 holds Milestone 3, in both forms, and Feature 3; never Milestone 13" "s1 s1 s1 null null" \
    "$(read_ | jq -r '[.covers["Milestone 3", "Milestone 3: Sandbox", "Feature 3", "Milestone 13", "Milestone 13: x"]] | map(. // "null") | join(" ")')"
standing "$(row s1 pause "Milestone 3" lifted)"
units "Feature 3" "Feature 3: Sandbox" "Feature 4"
eq "a pause on Milestone 3 holds Feature 3, in both forms, and no other feature" "s1 s1 null" \
    "$(read_ | jq -r '[.covers["Feature 3", "Feature 3: Sandbox", "Feature 4"]] | map(. // "null") | join(" ")')"
standing "$(row s1 pause "Feature 2" lifted)"
units "Milestone 12" "Milestone 12: x" "Feature 02" "#2" "acme/widgets#2"
eq "a pause on Feature 2 holds no Milestone 12, Feature 02 or issue #2" "null null null null null" \
    "$(read_ | jq -r '[.covers["Milestone 12", "Milestone 12: x", "Feature 02", "#2", "acme/widgets#2"]] | map(. // "null") | join(" ")')"
standing "$(row s1 pause all lifted)" "$(row s2 pause "Milestone 3" lifted)" "$(row s3 go-ahead "Feature 3" "")"
units "Milestone 3" "Milestone 4"
OUT=$(read_)
eq "a go-ahead on Feature 3 lets Milestone 3 through all and its own pause; not Milestone 4" "null s1" \
    "$(printf '%s' "$OUT" | jq -r '[.covers["Milestone 3", "Milestone 4"]] | map(. // "null") | join(" ")')"
eq "  ... and through names it for Milestone 3" '{"Milestone 3":"s3"}' "$(printf '%s' "$OUT" | jq -c '.through')"

echo "== no citation reads as it did before =="
# testdata/pause-read/ holds every fixture above, and step 1's record A (its
# `decision` row a `rule` row), each with the output the read printed before
# it read citations. A Standing file with no `decision` Source on a pause or
# go-ahead prints those bytes and makes no koto call.
TD="$HERE/testdata/pause-read"
printf '#!/bin/sh\necho "$*" >> "%s/koto.calls"\nexit 1\n' "$T" > "$T/bin/koto-logged"
chmod +x "$T/bin/koto-logged"
: > "$T/koto.calls"
same() { # same <fixture> <output> [BL_NOW]
    KOTO_BIN="$T/bin/koto-logged" BL_NOW=${3:-2026-10-07T13:59Z} bash "$PR_" --standing "$TD/$1.standing.json" --units "$TD/$1.units.json" \
        > "$T/now.out" 2> /dev/null
    if cmp -s "$TD/$2.out" "$T/now.out"; then ok "$2: byte-identical to the read before citations"
    else bad "$2: byte-identical to the read before citations" "$(diff "$TD/$2.out" "$T/now.out" | head -5)"; fi
}
same time time-before 2026-10-07T13:59Z
same time time-at 2026-10-07T14:00Z
for f in lifted merged-tag go-ahead go-ahead-repo rename-feature rename-milestone rename-none rename-go record-a; do same "$f" "$f"; done
eq "  ... and the KOTO_BIN wrapper's call log stays empty" "" "$(cat "$T/koto.calls")"
eq "record A's decision row is a rule row, the only decision Source in it" "rule" \
    "$(jq -r '[.standing[] | select((.source // "") | startswith("decision "))] | map(.kind) | join(" ")' "$TD/record-a.standing.json")"

echo "== refusals =="
echo '"not rows"' > "$T/bad.json"
bash "$PR_" --standing "$T/bad.json" >/dev/null 2>&1; eq "a file with no Standing rows is refused (2)" 2 $?
bash "$PR_" >/dev/null 2>&1; eq "no --standing is usage (64)" 64 $?
bash "$PR_" --standing "$TD/lifted.standing.json" --session "ok-session
other" >/dev/null 2>&1; eq "a --session holding a newline is usage (64), though each line matches" 64 $?
bash "$PR_" --standing "$TD/lifted.standing.json" --session "-leading" >/dev/null 2>&1; eq "a --session not starting with a letter or digit is usage (64)" 64 $?
bash "$PR_" --standing "$TD/lifted.standing.json" --session "" >/dev/null 2>&1; eq "an empty --session is usage (64)" 64 $?

echo
echo "pause-read_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
