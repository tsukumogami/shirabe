#!/usr/bin/env bash
# held-body_test.sh -- a held pull request keeps its closing line through a
# body rewrite.
#
#   keep   puts `Closes #<n>.` back, in Part 1, when the new body drops it,
#          and leaves a body that closes the issue byte for byte
#   check  holds a live body without the line, and says which line to add
#   both   answer none, and write nothing, for a pull request the record
#          doesn't hold an issue for, and with held pull requests off
#   the case the rule exists for: a unit taken by the real held-open.sh stays
#          held to the real held-read.sh after a whole-body rewrite
#
# Usage: held-body_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
BODY="$HERE/held-body.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-body-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
cp "$HERE/testdata/gh" "$BIN/gh"
chmod +x "$BIN/gh"
export KST="$WORK/koto" GH_DB="$WORK/db.json" SHIRABE_HELD_PR=on
mkdir -p "$KST"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

FLEET=0123456789abcdef0123456789abcdef
OTHER=fedcba9876543210fedcba9876543210
S=execute-demo
held_seed "$S" fleet_id "$FLEET"
entry() { # entry <number> <issue|""> <branch> [<state>]
    held_seed "fleet-$FLEET" "held/o/r/$1.json" "$(jq -nc --argjson n "$1" --arg i "$2" --arg b "$3" --arg s "${4:-held}" \
        '{branch: $b, issue: (if $i == "" then null else $i end), number: $n, plan: null, repo: "o/r", state: $s}')"
}
entry 7 'o/r#5' feat/x
entry 8 '' feat/none
entry 9 'o/plans#5' feat/other
entry 10 'o/r#5' feat/gone withdrawn

F="$WORK/body.md"
run() { OUT=$(PATH="$BIN:$PATH" bash "$BODY" "$@" </dev/null 2>"$WORK/err"); RC=$?; }
keep() { run keep --pr "$1" --session "${2:-$S}" --body "$F"; }

# --- keep ---------------------------------------------------------------------

printf 'Adds the parser.\n\n---\n\nHow it was checked.\n' >"$F"
keep 'o/r#7'
eq "a body that drops the line gets it back" "0 line=added" "$RC $OUT"
eq "  ... as Part 1's last paragraph, with the rest unchanged" \
    "$(printf 'Adds the parser.\n\nCloses #5.\n\n---\n\nHow it was checked.')" "$(cat "$F")"
cp "$F" "$WORK/once.md"
keep https://github.com/o/r/pull/7
eq "a second run, by URL, finds it there" "0 line=kept" "$RC $OUT"
cmp -s "$F" "$WORK/once.md" && ok "  ... and leaves the file byte for byte" || bad "kept file changed" "$(cat "$F")"

printf 'Adds the parser.\n\n```text\n---\n```\n\nMore.\n\n---\n\nCheck.\n' >"$F"
keep 'o/r#7'
eq "a --- inside a code block isn't the separator" \
    "$(printf 'Adds the parser.\n\n```text\n---\n```\n\nMore.\n\nCloses #5.\n\n---\n\nCheck.')" "$(cat "$F")"

printf 'Only a paragraph.\n' >"$F"
keep 'o/r#7'
eq "a body with no --- gets it at the end" "$(printf 'Only a paragraph.\n\nCloses #5.')" "$(cat "$F")"

for text in 'Fixes #5' 'closes: #5.' 'This resolves o/r#5 for good.' 'Closed https://github.com/o/r/issues/5'; do
    printf 'Text.\n\n---\n\n%s\n' "$text" >"$F"
    keep 'o/r#7'
    eq "[$text] already closes it" "0 line=kept" "$RC $OUT"
done
for text in 'Closes #55.' 'Part of #5.' 'See #5.' 'Discloses #5' '`Closes #5.`' '<!-- Closes #5. -->' 'Closes o/plans#5'; do
    printf '%s\n' "$text" >"$F"
    keep 'o/r#7'
    eq "[$text] doesn't close it" "0 line=added" "$RC $OUT"
done
printf '```\nCloses #5.\n```\n' >"$F"
keep 'o/r#7'
eq "a line inside a code block doesn't close it" "0 line=added" "$RC $OUT"

printf 'Text.\n' >"$F"
keep 'o/r#9'
eq "an issue in another repository is named in full" "line=added Closes o/plans#5." "$OUT $(tail -1 "$F")"

for c in "o/r#8 $S|a held pull request with no issue" "o/r#10 $S|one the fleet withdrew" \
         "o/r#12 $S|one the record doesn't hold" "o/r#7 execute-bare|a session with no fleet"; do
    mkdir -p "$KST/sessions/execute-bare/ctx"
    printf 'Text.\n' >"$F"
    # shellcheck disable=SC2086
    keep ${c%%|*}
    eq "${c#*|}: nothing added" "0 line=none Text." "$RC $OUT $(cat "$F")"
done
printf 'Text.\n' >"$F"
SHIRABE_HELD_PR=off keep 'o/r#7'
eq "held pull requests off: nothing added" "0 line=none Text." "$RC $OUT $(cat "$F")"

held_seed fleet-"$FLEET" held/o/r/11.json 'not json'
keep 'o/r#11'
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ok "a record entry that can't be read: exit 2 with next=" || bad "unreadable entry" "rc=$RC [$OUT]"
rm "$KST/sessions/fleet-$FLEET/ctx/held/o/r/11.json"

# --- check, over a unit the real scripts took -----------------------------------

TREE=$(printf 'a%.0s' $(seq 40)); BASE=$(printf 'b%.0s' $(seq 40))
jq -n --arg t "$TREE" --arg b "$BASE" '{login: "octo", now: "2026-01-01T00:00:00Z", here: "o/elsewhere", next_pr: 20,
    repos: {"o/r": {default_branch: "main"}}, issues: {"o/r#5": {title: "the parser", assignees: [], parent: null}},
    prs: [], branches: {"o/r": {main: $b}}, commits: {($b): {tree: $t}}}' >"$GH_DB"
rm -rf "$KST/sessions/fleet-$FLEET"
# Outside any checkout and on the API path, so the take can reach no origin.
TAKE=$(cd "$WORK" && PATH="$BIN:$PATH" bash "$HERE/held-open.sh" --issue 'o/r#5' --branch feat/unit --fleet "$FLEET" </dev/null 2>"$WORK/err"); RC=$?
eq "held-open.sh takes the unit" 0 "$RC"
[ "$RC" -eq 0 ] || { echo "$TAKE"; cat "$WORK/err"; }
URL=https://github.com/o/r/pull/20
state() { # state <fleet>
    PATH="$BIN:$PATH" bash "$HERE/held-read.sh" --issue 'o/r#5' --fleet "$1" </dev/null 2>/dev/null | sed -n 's/^holder=//p'
}
A_UNIT="--repo o/r --head feat/unit --session $S"
# shellcheck disable=SC2086
run check $A_UNIT
eq "check on the branch: the live body closes the issue" "0 closes=o/r#5" "$RC $OUT"

# The whole-body rewrite /execute's finalization makes, without the line.
printf 'Adds the parser.\n\n---\n\nHow it was checked.\n' >"$F"
PATH="$BIN:$PATH" gh pr edit "$URL" --title "feat: parser" --body-file "$F" >/dev/null
eq "a rewrite without the line lets go of the unit: another fleet reads it as free" free "$(state "$OTHER")"
# shellcheck disable=SC2086
run check $A_UNIT
eq "  ... check refuses it" 1 "$RC"
grep -qF 'next=add the line "Closes #5." to the body of o/r#20' <<<"$OUT" && ok "  ... naming the line and the pull request" || bad "next=" "$OUT"
grep '^::koto-finding::' <<<"$OUT" | sed 's/^::koto-finding:://' \
    | jq -e '.rule_id == "pr-body/held-closing-line" and .level == "error" and (.message | contains("Closes #5."))' >/dev/null \
    && ok "  ... with a finding koto can show" || bad "finding" "$OUT"
grep -Eqi 'fleet|session' <<<"$(grep '^::koto' <<<"$OUT")" && bad "the finding names the run" "$OUT" || ok "  ... that names no fleet or run"

run keep --pr "$URL" --session "$S" --body "$F"
PATH="$BIN:$PATH" gh pr edit "$URL" --title "feat: parser" --body-file "$F" >/dev/null
[ "$(state "$OTHER")" != free ] && ok "the same rewrite through keep still holds the unit against another fleet" || bad "keep" "$(cat "$F")"
run check --pr 'o/r#20' --session "$S"
eq "  ... and check passes" "0 closes=o/r#5" "$RC $OUT"

run check --repo o/r --head feat/nothing --session "$S"
eq "a branch the record holds nothing on: closes=none" "0 closes=none" "$RC $OUT"
: >"$GH_DB.calls"
# shellcheck disable=SC2086
SHIRABE_HELD_PR=off run check $A_UNIT
eq "held pull requests off: closes=none, and GitHub isn't read" "0 closes=none 0" "$RC $OUT $(wc -l <"$GH_DB.calls" | tr -d ' ')"

# --- describe and described: a real title and body before it is marked ready ---

# text <title> <body>: the live pull request's text. got_title, got_body read it.
text() { jq --arg t "$1" --arg b "$2" '.prs |= map(if .number == 20 then .title = $t | .body = $b else . end)' "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"; }
got_title() { jq -r '.prs[] | select(.number == 20) | .title' "$GH_DB"; }
got_body() { jq -r '.prs[] | select(.number == 20) | .body' "$GH_DB"; }
edits() { grep -c '^pr edit' "$GH_DB.calls"; }
OPENED=$'Closes #5.\n\nThe description is written when there is work to show.\n'
printf 'Adds the parser.\n\n---\n\nNotes.\n' >"$F"

text "A parser is missing" "$OPENED"
run described --pr 'o/r#20' --session "$S"
eq "described, the text it was opened with: 1" 1 "$RC"
eq "  ... next= says what to write, where" 'next=write a Conventional Commits title and a body: what the change does, the line "Closes #5.", a line holding only ---, then notes for the reviewer on https://github.com/o/r/pull/20 with gh pr edit, then run the step again' "$OUT"

: >"$GH_DB.calls"
run describe --pr 'o/r#20' --session "$S" --title "feat: add the parser" --body "$F"
eq "describe gives it a title and a body" "0 text=written 1" "$RC $OUT $(edits)"
eq "  ... the title" "feat: add the parser" "$(got_title)"
eq "  ... the body, the closing line kept above the ---" $'Adds the parser.\n\nCloses #5.\n\n---\n\nNotes.' "$(got_body)"
[ "$(state "$OTHER")" != free ] && ok "  ... and the unit is still held against another fleet" || bad "still held" "$(got_body)"
run described --pr "$URL" --session "$S"
eq "  ... and described passes" "0 text=ok" "$RC $OUT"
: >"$GH_DB.calls"
run describe --pr 'o/r#20' --session "$S" --title "feat: something else" --body "$F"
eq "describe again writes nothing" "0 text=kept 0" "$RC $OUT $(edits)"

text "fix(parser): read tabs" $'Reads tabs.\n\nCloses #5.'
run describe --pr 'o/r#20' --session "$S" --title "feat: add the parser" --body "$F"
eq "text a person wrote keeps its title and its words, and gets the part it lacks" $'fix(parser): read tabs\nReads tabs.\n\nCloses #5.\n\n---\n\nNotes.' "$(got_title)
$(got_body)"
for t in "Add the parser" "feat(#5): add the parser" "feature: add the parser" "feat:add the parser"; do
    text "$t" "$(cat "$F")"
    run described --pr 'o/r#20' --session "$S"
    eq "described, the title [$t]: 1" 1 "$RC"
    case "$OUT" in *"a body"*) bad "  ... asks only for a title" "$OUT" ;; *) ok "  ... asks only for a title" ;; esac
done
text "feat!: drop the old parser" "$(cat "$F")"
run described --pr 'o/r#20' --session "$S"
eq "described, a breaking change's title: ok" "0 text=ok" "$RC $OUT"
run described --pr 'o/r#99' --session "$S"
eq "described, a pull request the record doesn't hold: none" "0 text=none" "$RC $OUT"
: >"$GH_DB.calls"
SHIRABE_HELD_PR=off run describe --pr 'o/r#20' --session "$S" --title "feat: add the parser" --body "$F"
eq "held pull requests off: describe reads and writes nothing" "0 text=none 0" "$RC $OUT $(wc -l <"$GH_DB.calls" | tr -d ' ')"
run describe --pr 'o/r#20' --session "$S" --title "Add the parser" --body "$F"
eq "describe with a title that isn't a Conventional Commits one: 64" 64 "$RC"
text "A parser is missing" "$OPENED"
jq '.fail = [{match: "pr edit", rc: 1, stderr: "boom", once: true}]' "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"
run describe --pr 'o/r#20' --session "$S" --title "feat: add the parser" --body "$F"
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ok "a failed write: exit 2 with next=" || bad "failed write" "rc=$RC [$OUT]"

jq '.fail = [{match: "pr view", rc: 1, stderr: "boom"}]' "$GH_DB" >"$GH_DB.n" && mv "$GH_DB.n" "$GH_DB"
# shellcheck disable=SC2086
run check $A_UNIT
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ok "a failed read of the body: exit 2 with next=" || bad "failed read" "rc=$RC [$OUT]"

# --- usage ----------------------------------------------------------------------

for a in "" "other" "keep --pr o/r#7 --session $S" "keep --pr o/r --session $S --body $F" "check --session $S" \
         "check --pr o/r#7 --session $S --body $F" "check --pr o/r#7 --repo o/r --head b --session $S" \
         "keep --repo o/r --head b --session $S --body $F" "check --pr o/r#7" "check --pr o/r#7 --session $S --session $S"; do
    # shellcheck disable=SC2086
    run $a
    eq "usage: [${a//$F/FILE}]" 64 "$RC"
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
