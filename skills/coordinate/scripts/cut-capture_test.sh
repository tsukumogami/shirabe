#!/usr/bin/env bash
# cut-capture_test.sh -- cut-capture.sh compute over saved fixtures: one
# compaction gives one record with the hand-computed values, the output is
# byte-identical across runs, every field passes the sender's shapes, and a
# transcript cut before its boundary, or with no turn after it, gives none.
# Offline: no koto, no sender.
#
# Usage: bash skills/coordinate/scripts/cut-capture_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd -P)
CC="$HERE/cut-capture.sh"
FX="$HERE/testdata/cuts/one-compaction"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }

PASS=0
FAIL=0
ok() { echo "ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL $1${2:+: $2}"; FAIL=$((FAIL + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/cut-capture-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; }
ktg_on_exit cleanup

SID=0b1c2d3e-aaaa-4bbb-8ccc-01234567
cp "$FX/transcript.jsonl" "$T/$SID.jsonl"

echo "== one compaction =="
bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop >"$T/out1"; rc=$?
[ "$rc" = 0 ] && ok "compute exits 0" || bad "compute exits 0" "rc=$rc"
[ "$(wc -l <"$T/out1" | tr -d ' ')" = 1 ] && ok "prints exactly one line" || bad "prints exactly one line" "$(cat "$T/out1")"
cmp -s "$T/out1" "$FX/expected.ndjson" && ok "the record equals the hand-computed fixture" || bad "the record equals the hand-computed fixture" "$(cat "$T/out1")"
for f in cut.id:"$SID:1" cut.cause:compaction cut.form:compaction cut.capture:loop \
    cut.lineage:7f3e9a10-1111-4222-8333-44445555 cut.session:"$SID" \
    cut.at:1795946700 cut.context_before:153005 cut.context_after:21003; do
    k=${f%%:*}
    v=${f#*:}
    got=$(jq -r --arg k "$k" '.[$k] | tostring' "$T/out1")
    [ "$got" = "$v" ] && ok "$k is $v" || bad "$k is $v" "got $got"
done

echo "== determinism =="
bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop >"$T/out2"
cmp -s "$T/out1" "$T/out2" && ok "a second run prints byte-identical output" || bad "a second run prints byte-identical output"

echo "== shapes =="
. "$HERE/../../../scripts/emit-event.sh"
while IFS=$'\t' read -r k v; do
    shape=$(ee_shape coordinator-cut "$k") || { bad "$k is in the coordinator-cut table"; continue; }
    ee_value_ok "$shape" "$v" && ok "$k=$v passes the $shape shape" || bad "$k=$v passes the $shape shape"
done < <(jq -r 'to_entries[] | [.key, (.value | tostring)] | @tsv' "$T/out1")
jq -e 'all(.[]; type == "string" or (type == "number" and . == floor and . >= 0))' "$T/out1" >/dev/null \
    && ok "every value is a string or a whole number" || bad "every value is a string or a whole number"

echo "== no finished cut =="
head -n 5 "$FX/transcript.jsonl" >"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ -z "$out" ] && ok "a transcript cut before its boundary prints nothing" || bad "a transcript cut before its boundary prints nothing" "$out"
head -n 7 "$FX/transcript.jsonl" >"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ -z "$out" ] && ok "a boundary with no turn after it prints nothing" || bad "a boundary with no turn after it prints nothing" "$out"

echo "== session naming =="
# Without --session, a file named with a Claude session id gives that id;
# any other name leaves it to the boundary entry's own sessionId.
OTHER=aaaaaaaa-1111-4222-8333-444444444444
cp "$FX/transcript.jsonl" "$T/$OTHER.jsonl"
got=$(bash "$CC" compute --transcript "$T/$OTHER.jsonl" --events "$FX/events.jsonl" --capture loop | jq -r '."cut.session"')
[ "$got" = "$OTHER" ] && ok "a file named with a session id gives that id" || bad "a file named with a session id gives that id" "got $got"
cp "$FX/transcript.jsonl" "$T/notes.jsonl"
got=$(bash "$CC" compute --transcript "$T/notes.jsonl" --events "$FX/events.jsonl" --capture loop | jq -r '."cut.session"')
[ "$got" = "$SID" ] && ok "any other file name falls back to the boundary's sessionId" || bad "any other file name falls back to the boundary's sessionId" "got $got"

echo "== inputs =="
cp "$FX/transcript.jsonl" "$T/$SID.jsonl"
printf 'not json\n' >>"$T/$SID.jsonl"
out=$(bash "$CC" compute --transcript "$T/$SID.jsonl" --events "$FX/events.jsonl" --capture loop)
[ "$out" = "$(cat "$FX/expected.ndjson")" ] && ok "an unreadable line is skipped" || bad "an unreadable line is skipped" "$out"
: >"$T/empty-events"
out=$(bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$T/empty-events" --capture loop --session "$SID")
printf '%s' "$out" | jq -e 'has("cut.lineage") | not' >/dev/null && ok "no event log leaves cut.lineage out" || bad "no event log leaves cut.lineage out" "$out"
bash "$CC" compute --transcript "$T/missing.jsonl" --events "$FX/events.jsonl" --capture loop 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok "a missing transcript exits 2" || bad "a missing transcript exits 2" "rc=$rc"
bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$FX/events.jsonl" --capture sometimes 2>/dev/null; rc=$?
[ "$rc" = 64 ] && ok "a capture outside the list exits 64" || bad "a capture outside the list exits 64" "rc=$rc"

echo "== class breakdown =="
# Each fixture's records equal its hand-computed ones whole, labels included,
# the nine classes sum to cut.context_before, and other plus unattributed stay
# within 10% of it. The home and temporary directory are fixed, so a path
# label never depends on the host running the test.
for f in one-compaction fresh-compaction takeover-compaction compaction compaction-one-read wait-ticks; do
    d="$HERE/testdata/cuts/$f"
    bash "$CC" compute --transcript "$d/transcript.jsonl" --events "$d/events.jsonl" --capture loop \
        --home /home/u --tmpdir /tmp-fixture >"$T/$f.1"; rc1=$?
    bash "$CC" compute --transcript "$d/transcript.jsonl" --events "$d/events.jsonl" --capture loop \
        --home /home/u --tmpdir /tmp-fixture >"$T/$f.2"; rc2=$?
    # Both runs must succeed and print something, so two refused runs can't
    # pass as identical.
    [ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ -s "$T/$f.1" ] && cmp -s "$T/$f.1" "$T/$f.2" \
        && ok "$f: two runs print byte-identical output" \
        || bad "$f: two runs print byte-identical output" "rc=$rc1/$rc2"
    got=$(jq -cS . "$T/$f.1")
    want=$(jq -cS . "$d/expected.ndjson")
    [ "$got" = "$want" ] && ok "$f: the records equal the hand-computed ones" \
        || bad "$f: the records equal the hand-computed ones" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"
    jq -se 'length > 0 and all(.[]; . as $r
        | $r["cut.cause"] == "compaction"
        and ([$r | to_entries[] | select(.key | startswith("cut.class.")) | .value] | add) == $r["cut.context_before"]
        and ($r["cut.class.other"] + $r["cut.class.unattributed"]) * 10 <= $r["cut.context_before"])' "$T/$f.1" >/dev/null \
        && ok "$f: the classes sum to the context and 90% sit in named classes" \
        || bad "$f: the classes sum to the context and 90% sit in named classes"
done
two=$(wc -l <"$T/compaction.1" | tr -d ' ')
[ "$two" = 2 ] && ok "the in-place fixture gives two records" || bad "the in-place fixture gives two records" "got $two"
jq -se '.[1] | .["cut.readin.compaction_carry"] == 8000 and .["cut.class.unattributed"] == -1000
    and ([to_entries[] | select(.key | startswith("cut.readin_end.") or . == "cut.readin_total")] | length) == 0' \
    "$T/compaction.1" >/dev/null \
    && ok "the second in-place record carries the compaction and no read-in end" \
    || bad "the second in-place record carries the compaction and no read-in end"
# The one-read variant differs only in that read's class, its item entries
# (the read moves from item 2 to item 1, so both ranks' labels swap), the
# context before, and nothing else.
changed=$(jq -nc --slurpfile a "$T/compaction.1" --slurpfile b "$T/compaction-one-read.1" \
    '[range($a | length) as $i | ($a[$i] | keys[]) as $k | select($a[$i][$k] != $b[$i][$k]) | "\($i):\($k)"]')
want_changed='["1:cut.class.pr_and_doc_read","1:cut.context_before","1:cut.item1.class","1:cut.item1.label","1:cut.item1.tokens","1:cut.item2.class","1:cut.item2.label","1:cut.item2.tokens"]'
[ "$changed" = "$want_changed" ] && ok "a larger read changes only its class, its items and the context" \
    || bad "a larger read changes only its class, its items and the context" "$changed"

echo "== labels =="
# Every fixture's tree is built under a fresh physical root, its @ROOT@
# placeholders filled in, and its records compared whole, labels included.
# Every listed item carries a label, and no label holds the root, the
# marker string, or a character outside the sender's name alphabet.
for f in one-compaction fresh-compaction takeover-compaction compaction compaction-one-read wait-ticks \
    label-symlink-escape label-dotdot label-private-sibling label-dotenv label-long-name \
    label-command-env label-mcp-tool label-marker-home label-job-tmp label-root-names label-projects-dir \
    label-protected-names label-kind-roots; do
    d="$HERE/testdata/cuts/$f"
    r=$(cd "$(mktemp -d "$T/root.XXXXXX")" && pwd -P) || { bad "$f: a fresh root"; continue; }
    mkdir -p "$r/home/u" "$r/tmp"
    [ -f "$d/tree.sh" ] && bash "$d/tree.sh" "$r"
    for x in transcript.jsonl workspace.tsv; do
        [ -f "$d/$x" ] && sed "s|@ROOT@|$r|g" "$d/$x" >"$r/$x"
    done
    case $f in
        label-*) args=(--home "$r/home/u" --tmpdir "$r/tmp" --workspace "$r/workspace.tsv") ;;
        *) args=(--home /home/u --tmpdir /tmp-fixture) ;;
    esac
    bash "$CC" compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" >"$T/lab-$f.1"; rc=$?
    bash "$CC" compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" >"$T/lab-$f.2"
    [ "$rc" = 0 ] && [ -s "$T/lab-$f.1" ] && cmp -s "$T/lab-$f.1" "$T/lab-$f.2" && ok "$f: compute exits 0 and two runs print byte-identical output" \
        || bad "$f: compute exits 0 and two runs print byte-identical output" "rc=$rc"
    got=$(jq -cS . "$T/lab-$f.1")
    want=$(jq -cS . "$d/expected.ndjson")
    [ "$got" = "$want" ] && ok "$f: the records equal the hand-computed ones, labels included" \
        || bad "$f: the records equal the hand-computed ones, labels included" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"
    jq -se --arg r "$r" 'length > 0 and all(.[];
        ([keys[] | select(test("^cut\\.item[0-9]+\\.tokens$"))] | length)
          == ([keys[] | select(test("^cut\\.item[0-9]+\\.label$"))] | length)
        and all(to_entries[] | select(.key | endswith(".label")) | .value;
          test("^[A-Za-z0-9._:/@-]{1,128}$") and (contains($r) | not) and (contains("MARKER-7f3e") | not)))' \
        "$T/lab-$f.1" >/dev/null \
        && ok "$f: every listed item has a label, and no label holds the root, the marker or a character outside the alphabet" \
        || bad "$f: every listed item has a label, and no label holds the root, the marker or a character outside the alphabet"
done

echo "== repos =="
# repos --from walks up to the nearest workspace-context.md and prints one
# `<visibility><TAB><clone path>` line per clone listed there, sorted by path.
# A clone is public only when it is listed under a heading line that is
# exactly `### public/` and its CLAUDE.md doesn't declare itself private. A
# clone under any other heading, a malformed `### public` with no slash
# included, is private, even when its CLAUDE.md declares it public. An entry
# holding `..` is skipped.
W=$(mkdir -p "$T/inst" && cd "$T/inst" && pwd -P)
mkdir -p "$W/public/pub/docs" "$W/public/flip" "$W/private/priv" "$W/vendored/lib" "$W/escape" "$W/loose/q"
printf '# pub\n\n## Repo Visibility: Public\n' >"$W/public/pub/CLAUDE.md"
printf '# q\n\n## Repo Visibility: Public\n\nListed under a malformed heading.\n' >"$W/loose/q/CLAUDE.md"
printf '# flip\n\n## Repo Visibility: Private\n\nListed as public, declared private.\n' >"$W/public/flip/CLAUDE.md"
cat >"$W/workspace-context.md" <<'EOF'
# Workspace: fixture

You are at the root of a multi-repo workspace managed by niwa. This is NOT
a single git repository -- each subdirectory under the group folders is a
separate git repo.

## Repos

### private/

- `private/priv/`

### public/

- `public/pub/`
- `public/flip/`
- `public/../escape/`

### vendored/

- `vendored/lib/`

### public

- `loose/q/`

## Working in this workspace

- Each repo is a separate git repo at `{group}/{repo}/`
- To search across repos, use tools from this directory
EOF
out=$(bash "$CC" repos --from "$W/public/pub/docs"); rc=$?
[ "$rc" = 0 ] && ok "repos exits 0" || bad "repos exits 0" "rc=$rc"
printf '%s\n' "$out" | grep -qxF "public	$W/public/pub" \
    && ok "a clone listed under public/ is public" || bad "a clone listed under public/ is public" "$out"
printf '%s\n' "$out" | grep -qxF "private	$W/private/priv" \
    && ok "a clone listed under private/ is private" || bad "a clone listed under private/ is private" "$out"
printf '%s\n' "$out" | grep -qxF "private	$W/public/flip" \
    && ok "a public-listed clone whose CLAUDE.md says Private is private" \
    || bad "a public-listed clone whose CLAUDE.md says Private is private" "$out"
printf '%s\n' "$out" | grep -qxF "private	$W/vendored/lib" \
    && ok "a clone listed under another heading is private" || bad "a clone listed under another heading is private" "$out"
printf '%s\n' "$out" | grep -qxF "private	$W/loose/q" \
    && ok "a clone listed under a malformed '### public' heading is private" \
    || bad "a clone listed under a malformed '### public' heading is private" "$out"
[ -n "$out" ] && ! printf '%s\n' "$out" | grep -q 'escape' \
    && ok "an entry holding .. is skipped" || bad "an entry holding .. is skipped" "$out"
want=$(printf 'private\t%s\nprivate\t%s\nprivate\t%s\npublic\t%s\nprivate\t%s' \
    "$W/loose/q" "$W/private/priv" "$W/public/flip" "$W/public/pub" "$W/vendored/lib")
[ "$out" = "$want" ] && ok "repos prints exactly one line per clone, sorted by path" \
    || bad "repos prints exactly one line per clone, sorted by path" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$out"))"
mkdir -p "$T/nowhere/a/b"
out=$(bash "$CC" repos --from "$T/nowhere/a/b"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "no workspace-context.md above the directory prints nothing and exits 0" \
    || bad "no workspace-context.md above the directory prints nothing and exits 0" "rc=$rc out=$out"

echo
echo "cut-capture: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
