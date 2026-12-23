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
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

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
# The boundary's compactMetadata.trigger is exactly "auto", so the cause is
# context-limit; the form stays compaction.
for f in cut.id:"$SID:1" cut.cause:context-limit cut.form:compaction cut.capture:loop \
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
jq -e 'all(to_entries[]; .value as $v
        | if .key == "cut.breakdown" then $v == true
          else ($v | type) == "string" or (($v | type) == "number" and $v == ($v | floor) and $v >= 0) end)' "$T/out1" >/dev/null \
    && ok "every value is a string or a whole number, and cut.breakdown is true" \
    || bad "every value is a string or a whole number, and cut.breakdown is true"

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
OTHER=aaaaaaaa-1111-4222-8333-44444444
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
    # one-compaction is the only one of these whose boundary carries a trigger,
    # and it is "auto"; the others carry none and stay compaction.
    case $f in one-compaction) cause=context-limit ;; *) cause=compaction ;; esac
    jq -se --arg c "$cause" 'length > 0 and all(.[]; . as $r
        | $r["cut.cause"] == $c
        and ([$r | to_entries[] | select(.key | startswith("cut.class.")) | .value] | add) == $r["cut.context_before"]
        and ($r["cut.class.other"] + $r["cut.class.unattributed"]) * 10 <= $r["cut.context_before"])' "$T/$f.1" >/dev/null \
        && ok "$f: the cause is $cause, the classes sum to the context and 90% sit in named classes" \
        || bad "$f: the cause is $cause, the classes sum to the context and 90% sit in named classes" \
            "$(jq -r '."cut.cause"' "$T/$f.1" | tr '\n' ' ')"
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

# cut_join <out> <compute args...>: compute --cut 1, 2, ... up to one past
# the number of lines naming a boundary, each cut's output appended to
# <out>. That bound is at least the cut count, and a cut past the last
# prints nothing. Fails when any of them does. Defined before the labels
# loop, its first caller.
cut_join() {
    local out=$1 t="" a n=1 k prev=""
    shift
    for a in "$@"; do [ "$prev" = --transcript ] && t=$a; prev=$a; done
    k=$(grep -c -F '"compact_boundary"' "$t")
    : >"$out"
    while [ "$n" -le $((k + 2)) ]; do
        bash "$CC" compute "$@" --cut "$n" >>"$out" || return 1
        n=$((n + 1))
    done
}

echo "== labels =="
# Every fixture's tree is built under a fresh physical root, its @ROOT@
# placeholders filled in (@HOME@ is the home under that root, @TILDE@ a
# literal `~`, so the fixtures hold no home-shaped path themselves), and its
# records compared whole, labels included.
# Every listed item carries a label, and no label holds the root, the
# marker string, or a character outside the sender's name alphabet.
for f in one-compaction fresh-compaction takeover-compaction compaction compaction-one-read wait-ticks wait-ticks-across \
    label-symlink-escape label-dotdot label-private-sibling label-dotenv label-long-name \
    label-command-env label-mcp-tool label-marker-home label-job-tmp label-root-names label-projects-dir \
    label-protected-names label-kind-roots; do
    d="$HERE/testdata/cuts/$f"
    r=$(cd "$(mktemp -d "$T/root.XXXXXX")" && pwd -P) || { bad "$f: a fresh root"; continue; }
    mkdir -p "$r/home/u" "$r/tmp"
    [ -f "$d/tree.sh" ] && bash "$d/tree.sh" "$r"
    for x in transcript.jsonl workspace.tsv; do
        [ -f "$d/$x" ] && sed -e "s|@HOME@|$r/home/u|g" -e "s|@ROOT@|$r|g" -e 's|@TILDE@|~|g' "$d/$x" >"$r/$x"
    done
    case $f in
        label-*) args=(--home "$r/home/u" --tmpdir "$r/tmp" --workspace "$r/workspace.tsv") ;;
        *) args=(--home /home/u --tmpdir /tmp-fixture) ;;
    esac
    bash "$CC" compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" >"$T/lab-$f.1"; rc=$?
    bash "$CC" compute --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" >"$T/lab-$f.2"
    [ "$rc" = 0 ] && [ -s "$T/lab-$f.1" ] && cmp -s "$T/lab-$f.1" "$T/lab-$f.2" && ok "$f: compute exits 0 and two runs print byte-identical output" \
        || bad "$f: compute exits 0 and two runs print byte-identical output" "rc=$rc"
    # wait-ticks-across's second cut counts an idle tick whose previous tick
    # is before its window, so it matches only when that tick is carried in.
    cut_join "$T/lab-$f.cuts" --transcript "$r/transcript.jsonl" --events "$d/events.jsonl" --capture loop "${args[@]}" \
        && cmp -s "$T/lab-$f.1" "$T/lab-$f.cuts" \
        && ok "$f: compute --cut, one cut at a time, prints the whole output byte for byte" \
        || bad "$f: compute --cut, one cut at a time, prints the whole output byte for byte" \
            "$(diff "$T/lab-$f.1" "$T/lab-$f.cuts" | head -5)"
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

P=4e5f6071-aaaa-4bbb-8ccc-33333333
S=3d4e5f60-aaaa-4bbb-8ccc-22222222
L=11111111-2222-4333-8444-55555555
HDR=7f3e9a10-1111-4222-8333-44445555
# run_fx <fixture> <out> [extra args...]: compute over the fixture with its
# args file, one flag or value per line, a *.jsonl or `ledger` value taken
# relative to the fixture. A fixture whose args hold --no-transcript is given
# no transcript.
run_fx() {
    local d="$HERE/testdata/cuts/$1" out=$2 a nt=0
    local -a fa=() tr=()
    shift 2
    while IFS= read -r a; do
        case $a in
            *.jsonl | ledger) fa+=("$d/$a") ;;
            --no-transcript) nt=1; fa+=("$a") ;;
            *) fa+=("$a") ;;
        esac
    done <"$d/args"
    [ "$nt" = 1 ] || tr=(--transcript "$d/transcript.jsonl")
    bash "$CC" compute ${tr[@]+"${tr[@]}"} --events "$d/events.jsonl" \
        --home /home/u --tmpdir /tmp-fixture "${fa[@]}" "$@" >"$out"
}
# fx_cuts <fixture>: compute --cut, cut by cut, joins to fx_check's whole
# output byte for byte. A fixture with no transcript is passed over.
fx_cuts() {
    local f=$1 d="$HERE/testdata/cuts/$1" n=1 k
    grep -qx -- --no-transcript "$d/args" && return 0
    k=$(grep -c -F '"compact_boundary"' "$d/transcript.jsonl")
    : >"$T/fx-$f.cuts"
    while [ "$n" -le $((k + 2)) ]; do
        run_fx "$f" "$T/fx-$f.c" --cut "$n" 2>/dev/null || break
        cat "$T/fx-$f.c" >>"$T/fx-$f.cuts"
        n=$((n + 1))
    done
    [ "$n" -gt $((k + 2)) ] && cmp -s "$T/fx-$f.1" "$T/fx-$f.cuts" \
        && ok "$f: compute --cut, one cut at a time, prints the whole output byte for byte" \
        || bad "$f: compute --cut, one cut at a time, prints the whole output byte for byte" \
            "$(diff "$T/fx-$f.1" "$T/fx-$f.cuts" | head -5)"
}
# fx_check <fixture>: compute exits 0, two runs print byte-identical output,
# the records equal the hand-computed ones, every record carries a boolean
# cut.breakdown, and every record keeps the rows that tie its cause to its
# form: only a finish or a crash's end has no context_after.
fx_check() {
    local f=$1 d="$HERE/testdata/cuts/$1" rc1 rc2 got want
    run_fx "$f" "$T/fx-$f.1" 2>"$T/fx-$f.err"; rc1=$?
    run_fx "$f" "$T/fx-$f.2" 2>/dev/null; rc2=$?
    [ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ -s "$T/fx-$f.1" ] && cmp -s "$T/fx-$f.1" "$T/fx-$f.2" \
        && ok "$f: compute exits 0 and two runs print byte-identical output" \
        || bad "$f: compute exits 0 and two runs print byte-identical output" "rc=$rc1/$rc2 $(cat "$T/fx-$f.err")"
    got=$(jq -cS . "$T/fx-$f.1" 2>/dev/null)
    want=$(jq -cS . "$d/expected.ndjson")
    [ "$got" = "$want" ] && ok "$f: the records equal the hand-computed ones" \
        || bad "$f: the records equal the hand-computed ones" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"
    jq -se 'length > 0 and all(.[]; . as $r
        | ([$r | to_entries[] | select(.key | startswith("cut.class.")) | .value] | add) == $r["cut.context_before"]
        and ($r["cut.breakdown"] | type) == "boolean"
        and (($r["cut.form"] == "finish" or $r["cut.form"] == "end") == ($r | has("cut.context_after") | not))
        and (($r["cut.form"] == "handover") == ($r | has("cut.successor")))
        and ($r["cut.cause"] != "finish" or $r["cut.form"] == "finish")
        and (($r["cut.cause"] == "crash") == ($r["cut.form"] == "end"))
        and ($r["cut.cause"] != "context-limit" or $r["cut.form"] == "compaction")
        and ($r["cut.form"] != "handover" or $r["cut.cause"] == "handover"))' "$T/fx-$f.1" >/dev/null 2>&1 \
        && ok "$f: every record's cause agrees with its form and its fields" \
        || bad "$f: every record's cause agrees with its form and its fields"
    fx_cuts "$f"
}

echo "== causes =="
# A boundary is context-limit only when its trigger is exactly "auto"; manual,
# missing and any other value (AUTO included) stay compaction. Each trigger
# fixture is one-compaction with only the boundary's compactMetadata changed,
# so its record differs from one-compaction's in the cause alone.
got=$(jq -r '."cut.cause"' "$FX/expected.ndjson")
[ "$got" = context-limit ] && ok "one-compaction's expected cause is context-limit" \
    || bad "one-compaction's expected cause is context-limit" "got $got"
for f in trigger-manual trigger-missing trigger-unknown; do
    fx_check "$f"
    got=$(jq -r '."cut.cause"' "$T/fx-$f.1" 2>/dev/null)
    [ "$got" = compaction ] && ok "$f: the cause is compaction" || bad "$f: the cause is compaction" "got $got"
    a=$(jq -cS 'del(."cut.cause")' "$HERE/testdata/cuts/$f/expected.ndjson")
    b=$(jq -cS 'del(."cut.cause")' "$FX/expected.ndjson")
    [ "$a" = "$b" ] && ok "$f: its record differs from one-compaction's only in the cause" \
        || bad "$f: its record differs from one-compaction's only in the cause" "$(diff <(printf '%s\n' "$b") <(printf '%s\n' "$a"))"
done

echo "== session-end =="
# --capture takeover (with --after) and --capture close print, after the
# compaction cuts, one session-end cut: id <session>:<k+1>, handover with the
# successor's first-turn context and cut.successor, finish with neither.
for f in handover handover-auto finish; do
    fx_check "$f"
    n=$(jq -s 'length' "$T/fx-$f.1" 2>/dev/null)
    [ "$n" = 3 ] && ok "$f: two compaction cuts and one session-end cut" \
        || bad "$f: two compaction cuts and one session-end cut" "got ${n:-no} records"
    got=$(jq -sr '[.[]."cut.id"] | join(" ")' "$T/fx-$f.1" 2>/dev/null)
    [ "$got" = "$P:1 $P:2 $P:3" ] && ok "$f: the session-end cut's id is the next after the compactions" \
        || bad "$f: the session-end cut's id is the next after the compactions" "got $got"
done
jq -se --arg s "$S" '.[2] | ."cut.cause" == "handover" and ."cut.form" == "handover" and ."cut.successor" == $s
    and ."cut.context_after" == 30000 and ."cut.context_before" == 6000 and ."cut.at" == 1795946412
    and ."cut.capture" == "takeover"' "$T/fx-handover.1" >/dev/null 2>&1 \
    && ok "handover: the end cut is a handover to the after file's session, after 30000" \
    || bad "handover: the end cut is a handover to the after file's session, after 30000"
jq -se 'all(.[]; ."cut.context_before" != 9000 and ."cut.at" != 1795946440) and length > 0' "$T/fx-handover.1" >/dev/null 2>&1 \
    && ok "handover: no turn after session_superseded is in any record" \
    || bad "handover: no turn after session_superseded is in any record"
jq -se --arg l "$L" 'length == 3 and all(.[]; ."cut.lineage" == $l)' "$T/fx-handover.1" >/dev/null 2>&1 \
    && ok "handover: --lineage overrides the header id on every record" \
    || bad "handover: --lineage overrides the header id on every record"
jq -se '[.[]."cut.cause"] == ["context-limit", "compaction", "handover"]' "$T/fx-handover-auto.1" >/dev/null 2>&1 \
    && ok "handover-auto: an auto boundary is context-limit, a manual one compaction, the end cut handover" \
    || bad "handover-auto: an auto boundary is context-limit, a manual one compaction, the end cut handover" \
        "$(jq -r '."cut.cause"' "$T/fx-handover-auto.1" 2>/dev/null | tr '\n' ' ')"
jq -se '.[2] | ."cut.cause" == "finish" and ."cut.form" == "finish" and ."cut.capture" == "close"
    and (has("cut.context_after") | not) and (has("cut.successor") | not)' "$T/fx-finish.1" >/dev/null 2>&1 \
    && ok "finish: the end cut is a finish with no context_after and no successor" \
    || bad "finish: the end cut is a finish with no context_after and no successor"
jq -se --arg h "$HDR" 'length == 3 and (.[0:2] | all(."cut.cause" == "compaction" and ."cut.capture" == "close"))
    and all(.[]; ."cut.lineage" == $h)' "$T/fx-finish.1" >/dev/null 2>&1 \
    && ok "finish: the flushed compactions keep their cause, and no --lineage leaves the header id" \
    || bad "finish: the flushed compactions keep their cause, and no --lineage leaves the header id"

echo "== crash =="
# --capture reap and stale print the session-end cut as a crash: cause crash,
# form end, neither context_after nor successor, the finish's interval. The
# compaction cuts before it keep their causes.
for f in crash-reap crash-stale crash-auto crash-no-transcript crash-no-transcript-empty-ledger; do
    fx_check "$f"
done
jq -se --arg h "$HDR" 'length == 3 and ([.[]."cut.cause"] == ["compaction", "compaction", "crash"])
    and (.[2] | ."cut.id" == "'"$P"':3" and ."cut.form" == "end" and ."cut.at" == 1795946412
        and ."cut.context_before" == 6000 and ."cut.class.read_in" == 6000
        and ."cut.readin.compaction_carry" == 6000
        and (has("cut.context_after") | not) and (has("cut.successor") | not))
    and all(.[]; ."cut.breakdown" == true and ."cut.capture" == "reap" and ."cut.lineage" == $h)' \
    "$T/fx-crash-reap.1" >/dev/null 2>&1 \
    && ok "crash-reap: two compactions, then the crash P:3 over the finish's interval" \
    || bad "crash-reap: two compactions, then the crash P:3 over the finish's interval"
a=$(jq -cS 'del(."cut.capture")' "$T/fx-crash-reap.1" 2>/dev/null)
b=$(jq -cS 'del(."cut.capture")' "$T/fx-crash-stale.1" 2>/dev/null)
[ -n "$a" ] && [ "$a" = "$b" ] && jq -se 'all(.[]; ."cut.capture" == "stale")' "$T/fx-crash-stale.1" >/dev/null 2>&1 \
    && ok "crash-stale: crash-reap's records with cut.capture stale" \
    || bad "crash-stale: crash-reap's records with cut.capture stale"
a=$(jq -cS 'del(."cut.cause")' "$T/fx-crash-reap.1" 2>/dev/null)
b=$(jq -cS 'del(."cut.cause")' "$T/fx-crash-auto.1" 2>/dev/null)
[ -n "$a" ] && [ "$a" = "$b" ] && jq -se '[.[]."cut.cause"] == ["context-limit", "compaction", "crash"]' "$T/fx-crash-auto.1" >/dev/null 2>&1 \
    && ok "crash-auto: an auto boundary is context-limit, the end cut still crash" \
    || bad "crash-auto: an auto boundary is context-limit, the end cut still crash" \
        "$(jq -r '."cut.cause"' "$T/fx-crash-auto.1" 2>/dev/null | tr '\n' ' ')"
# The finish fixture is the same transcript: its end cut and the crash differ
# only in cause, form and capture.
a=$(jq -cS 'del(."cut.cause", ."cut.form", ."cut.capture")' "$T/fx-finish.1" 2>/dev/null)
b=$(jq -cS 'del(."cut.cause", ."cut.form", ."cut.capture")' "$T/fx-crash-reap.1" 2>/dev/null)
[ -n "$a" ] && [ "$a" = "$b" ] && ok "crash-reap: the finish's records but for cause, form and capture" \
    || bad "crash-reap: the finish's records but for cause, form and capture" "$(diff <(printf '%s\n' "$a") <(printf '%s\n' "$b"))"
jq -se --arg p "$P" --arg h "$HDR" 'length == 1 and (.[0] | keys == ["cut.at", "cut.breakdown", "cut.capture", "cut.cause", "cut.form", "cut.id", "cut.lineage", "cut.session"]
    and ."cut.id" == "\($p):3" and ."cut.at" == 1795946401 and ."cut.breakdown" == false and ."cut.lineage" == $h)' \
    "$T/fx-crash-no-transcript.1" >/dev/null 2>&1 \
    && ok "crash-no-transcript: one record, P:3 after the ledger's P:2, the log's last time, breakdown false, no other key" \
    || bad "crash-no-transcript: one record, P:3 after the ledger's P:2, the log's last time, breakdown false, no other key" "$(cat "$T/fx-crash-no-transcript.1")"
got=$(jq -r '."cut.id"' "$T/fx-crash-no-transcript-empty-ledger.1" 2>/dev/null)
[ "$got" = "$P:1" ] && ok "crash-no-transcript-empty-ledger: an empty ledger gives P:1" \
    || bad "crash-no-transcript-empty-ledger: an empty ledger gives P:1" "got $got"

# The transcript-less form, its ledger read and its refusals.
CN="$HERE/testdata/cuts/crash-no-transcript"
ncompute() { # ncompute <ledger file> [<flags>...]: the no-transcript crash over crash-no-transcript's log
    local l=$1; shift
    bash "$CC" compute --no-transcript --events "$CN/events.jsonl" --capture reap --session "$P" --ledger "$l" "$@"
}
printf '%s:1 1795946403\n%s:2 1795946409 crash\n' "$P" "$P" >"$T/led-crash"
out=$(ncompute "$T/led-crash"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "a ledger holding the session's crash line prints nothing" \
    || bad "a ledger holding the session's crash line prints nothing" "rc=$rc $out"
printf '%s:1 1795946403\n%s:4 1795946409 crash\n' "$P" "$S" >"$T/led-other"
got=$(ncompute "$T/led-other" | jq -r '."cut.id"')
[ "$got" = "$P:2" ] && ok "another session's crash line stops nothing, and its index doesn't count" \
    || bad "another session's crash line stops nothing, and its index doesn't count" "got $got"
printf '%s:1 1795946403\n%s:9 soon\n%s:7\n%s:x 1795946403\nnot a line\n' "$P" "$P" "$P" "$P" >"$T/led-shape"
got=$(ncompute "$T/led-shape" | jq -r '."cut.id"')
[ "$got" = "$P:2" ] && ok "a ledger line of another shape is ignored" \
    || bad "a ledger line of another shape is ignored" "got $got"
got=$(bash "$CC" compute --no-transcript --events "$CN/events.jsonl" --capture stale --session "$P" | jq -r '."cut.id" + " " + ."cut.capture"')
[ "$got" = "$P:1 stale" ] && ok "no --ledger numbers the crash 1" || bad "no --ledger numbers the crash 1" "got $got"
head -n 1 "$CN/events.jsonl" >"$T/events-untimed"
out=$(bash "$CC" compute --no-transcript --events "$T/events-untimed" --capture reap --session "$P"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "an events file with no timestamp prints nothing" \
    || bad "an events file with no timestamp prints nothing" "rc=$rc $out"
got=$(ncompute "$T/led-other" --lineage "$S" | jq -r '."cut.lineage"')
[ "$got" = "$S" ] && ok "--lineage is the crash's lineage" || bad "--lineage is the crash's lineage" "got $got"
got=$(ncompute "$T/led-other" | jq -r '."cut.lineage"')
[ "$got" = "$HDR" ] && ok "no --lineage leaves the log header's id" || bad "no --lineage leaves the log header's id" "got $got"
for cap in loop takeover close; do
    bash "$CC" compute --no-transcript --events "$CN/events.jsonl" --capture "$cap" --session "$P" >/dev/null 2>&1; rc=$?
    [ "$rc" = 64 ] && ok "--no-transcript with --capture $cap exits 64" || bad "--no-transcript with --capture $cap exits 64" "rc=$rc"
done
bash "$CC" compute --no-transcript --transcript "$HERE/testdata/cuts/crash-reap/transcript.jsonl" \
    --events "$CN/events.jsonl" --capture reap --session "$P" >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok "--no-transcript with --transcript exits 64" || bad "--no-transcript with --transcript exits 64" "rc=$rc"
bash "$CC" compute --no-transcript --events "$CN/events.jsonl" --capture reap >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok "--no-transcript without --session exits 64" || bad "--no-transcript without --session exits 64" "rc=$rc"
bash "$CC" compute --events "$CN/events.jsonl" --capture reap --session "$P" >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok "neither --transcript nor --no-transcript exits 64" || bad "neither --transcript nor --no-transcript exits 64" "rc=$rc"
ncompute "$T/missing-ledger" >/dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && ok "a --ledger that can't be read exits 2" || bad "a --ledger that can't be read exits 2" "rc=$rc"
# A loop or close capture over the same transcript prints no crash.
for cap in loop close; do
    out=$(bash "$CC" compute --transcript "$HERE/testdata/cuts/crash-reap/transcript.jsonl" \
        --events "$CN/events.jsonl" --capture "$cap" --session "$P" | jq -r '."cut.cause"' | grep -c '^crash$')
    [ "$out" = 0 ] && ok "--capture $cap prints no crash" || bad "--capture $cap prints no crash" "got $out"
done

# The flags one at a time, over the handover fixture's inputs.
HD="$HERE/testdata/cuts/handover"
hcompute() { # hcompute <out> <flags...>
    local o=$1; shift
    bash "$CC" compute --transcript "$HD/transcript.jsonl" --events "$HD/events.jsonl" \
        --home /home/u --tmpdir /tmp-fixture "$@" >"$o" 2>/dev/null
}
hcompute "$T/h-badlin" --capture takeover --after "$HD/after.jsonl" --session "$P" --lineage not-an-id; rc=$?
got=$(jq -sr '[.[]."cut.lineage"] | unique | join(" ")' "$T/h-badlin" 2>/dev/null)
[ "$rc" = 0 ] && [ "$got" = "$HDR" ] && ok "a --lineage that isn't id-shaped is ignored" \
    || bad "a --lineage that isn't id-shaped is ignored" "rc=$rc lineage=$got"
SUCC2=5e6f7081-aaaa-4bbb-8ccc-77777777
hcompute "$T/h-succ" --capture takeover --after "$HD/after.jsonl" --session "$P" --successor "$SUCC2"; rc=$?
got=$(jq -sr '.[2]."cut.successor" // "none"' "$T/h-succ" 2>/dev/null)
[ "$rc" = 0 ] && [ "$got" = "$SUCC2" ] && ok "--successor names the handover's successor" \
    || bad "--successor names the handover's successor" "rc=$rc successor=$got"
hcompute "$T/h-noafter" --capture takeover --session "$P"; rc=$?
got=$(jq -sr '"\(length) \([.[] | select(."cut.form" == "handover")] | length)"' "$T/h-noafter" 2>/dev/null)
[ "$rc" = 0 ] && [ "$got" = "2 0" ] && ok "--capture takeover without --after prints no session-end cut" \
    || bad "--capture takeover without --after prints no session-end cut" "rc=$rc got $got"
hcompute "$T/h-loop" --capture loop --session "$P"; rc=$?
got=$(jq -sr 'length' "$T/h-loop" 2>/dev/null)
[ "$rc" = 0 ] && [ "$got" = 2 ] && ok "--capture loop prints no session-end cut" \
    || bad "--capture loop prints no session-end cut" "rc=$rc got $got records"
printf '%s\n' '{"type":"user","sessionId":"3d4e5f60-aaaa-4bbb-8ccc-22222222","timestamp":"2026-11-29T10:00:00.000Z","message":{"role":"user","content":"take over the run"}}' >"$T/noturn.jsonl"
hcompute "$T/h-noturn" --capture takeover --after "$T/noturn.jsonl" --session "$P" --lineage "$L"; rc=$?
got=$(jq -sr '"\(length) \([.[] | select(."cut.form" == "handover")] | length)"' "$T/h-noturn" 2>/dev/null)
[ "$rc" = 0 ] && [ "$got" = "2 0" ] && ok "a handover whose after file holds no turn isn't printed" \
    || bad "a handover whose after file holds no turn isn't printed" "rc=$rc got $got"

echo "== gate =="
# The gate exits 0 and prints nothing in every mode: an unknown --capture
# value is refused like any unknown argument, and with no caller id the
# takeover and close modes send nothing. HOME is an empty directory, so
# anything written under it would show.
mkdir -p "$T/gh"
for c in bogus takeover close loop; do
    out=$(cd "$T" && unset CLAUDE_CODE_SESSION_ID && HOME="$T/gh" bash "$CC" gate --session cut-x --capture "$c" 2>&1); rc=$?
    [ "$rc" = 0 ] && [ -z "$out" ] && [ -z "$(find "$T/gh" -mindepth 1)" ] \
        && ok "gate --capture $c with no caller exits 0, prints nothing and writes nothing" \
        || bad "gate --capture $c with no caller exits 0, prints nothing and writes nothing" "rc=$rc out=$out"
done

echo "== reap =="
# reap exits 0 and prints nothing whatever its environment holds. A session
# id or instance path of the wrong shape stops it before any koto call: the
# koto it is given would leave a file under HOME if it ran.
mkdir -p "$T/rh" "$T/rbin"
printf '#!/bin/sh\n: >"$HOME/koto-ran"\nexit 1\n' >"$T/rbin/koto"
chmod 0755 "$T/rbin/koto"
reap_env() { # reap_env <label> <NIWA_SESSION_ID> <NIWA_INSTANCE_PATH>
    out=$(cd "$T" && HOME="$T/rh" KOTO_BIN="$T/rbin/koto" NIWA_SESSION_ID=$2 NIWA_INSTANCE_PATH=$3 bash "$CC" reap 2>&1); rc=$?
    [ "$rc" = 0 ] && [ -z "$out" ] && [ -z "$(find "$T/rh" -mindepth 1)" ] \
        && ok "reap with $1 exits 0, prints nothing and runs no koto" \
        || bad "reap with $1 exits 0, prints nothing and runs no koto" "rc=$rc out=$out"
}
reap_env "no session id" "" /x/inst
reap_env "a session id of the wrong shape" "not-a-session" /x/inst
reap_env "no instance path" "$P" ""
reap_env "a relative instance path" "$P" x/inst
reap_env "an instance path ending in /" "$P" /x/inst/
reap_env "an instance path holding //" "$P" /x//inst
reap_env "an instance path holding .." "$P" /x/../inst
reap_env "the root as the instance path" "$P" /
out=$(cd "$T" && HOME="$T/rh" KOTO_BIN="$T/rbin/koto" NIWA_SESSION_ID=$P NIWA_INSTANCE_PATH=/x/inst bash "$CC" reap 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "reap whose koto fails exits 0 and prints nothing" \
    || bad "reap whose koto fails exits 0 and prints nothing" "rc=$rc out=$out"
rm -f "$T/rh/koto-ran"

echo "== reap, narrowed to the instance =="
# reap asks koto for the sessions under the instance path and looks only at
# the root coordinate runs among them; with none there it makes that one koto
# call and no other. Through the koto stand-in, which logs every call.
KS="$T/ks"
RW=$(mkdir -p "$T/rw/inst" "$T/rw/other" && cd "$T/rw" && pwd -P)
RI="$RW/inst"
rrun() { # rrun <id> <execution_dir> <driver> [parent]: a session in the stand-in
    mkdir -p "$KS/sessions/$1" "$KS/context/$1/record"
    jq -nc --arg w "$1" --arg e "$2" '{schema_version: 1, workflow: $w, execution_dir: $e, created_at: "2026-09-26T08:00:00.000Z"}' \
        >"$KS/sessions/$1/koto-$1.state.jsonl"
    jq -nc '{seq: 1, timestamp: "2026-09-26T08:00:00.000Z", type: "workflow_initialized",
        payload: {template_path: "x", variables: {SCOPE: "roadmap", ROADMAP: "docs/roadmaps/ROADMAP-demo.md", DISCIPLINE: "", HOST_REPO: "acme/widgets"}}}' \
        >>"$KS/sessions/$1/koto-$1.state.jsonl"
    jq -nc --arg d "$3" '{scope: "roadmap", store: "session", written: "2026-09-26T09:00:00Z", pending: false, driver: $d}' \
        >"$KS/context/$1/record/meta"
    [ -z "${4:-}" ] || printf '%s\n' "$4" >"$KS/sessions/$1/.parent"
}
rreset() { rm -rf "$KS" "$T/rh2"; mkdir -p "$KS/sessions" "$T/rh2"; }
rreap() { # rreap <instance path> [VAR=value...]: the reap, its koto calls in $KS/calls
    local ip=$1
    shift
    : >"$KS/calls"
    out=$(cd "$T" && env "$@" HOME="$T/rh2" KOTO_BIN="$HERE/testdata/koto" KOTO_STORE="$KS" \
        NIWA_SESSION_ID=$P NIWA_INSTANCE_PATH="$ip" bash "$CC" reap 2>&1); rc=$?
}
rcalls() { cat "$KS/calls"; }
rhas() { grep -qxF -- "$1" "$KS/calls"; }
# rhit <run>: the run passed the driver and path checks and the reap went on
# to it, reading its ledger; a run that fails either check never gets there.
rhit() { grep -q -- "context get $1 telemetry/cuts-sent" "$KS/calls"; }
OTHER=5f607182-aaaa-4bbb-8ccc-44444444
RA=coordinate-alpha-20260926T080000Z
RB=coordinate-beta-20260926T080000Z

# A run directly under the instance path, driven by the reaped session, and
# another run elsewhere on the host.
rreset; rrun "$RA" "$RI" "$P"; rrun "$RB" "$RW/other" "$P"
rreap "$RI"
[ "$rc" = 0 ] && [ -z "$out" ] && ok "a narrowed reap exits 0 and prints nothing" || bad "a narrowed reap exits 0 and prints nothing" "rc=$rc out=$out"
[ "$(head -n 1 "$KS/calls")" = "session list --execution-dir $RI" ] \
    && ok "reap's first koto call lists the sessions under the instance path" \
    || bad "reap's first koto call lists the sessions under the instance path" "$(rcalls)"
rhas "status $RA" && rhit "$RA" \
    && ok "a run directly under the instance path gets the live and driver checks and goes on to its log" \
    || bad "a run directly under the instance path gets the live and driver checks and goes on to its log" "$(rcalls)"
! grep -q -- "$RB" "$KS/calls" && ! rhas "session list" \
    && ok "a run outside the instance path is never read, and the host-wide list never runs" \
    || bad "a run outside the instance path is never read, and the host-wide list never runs" "$(rcalls)"

# A run nested under the instance path, as a clone inside the instance.
rreset; rrun "$RA" "$RI/public/repo" "$P"
rreap "$RI"
rhas "status $RA" && rhit "$RA" \
    && ok "a run nested under the instance path gets the same checks" \
    || bad "a run nested under the instance path gets the same checks" "$(rcalls)"

# A run under the instance path driven by another session is checked and
# left alone, as before.
rreset; rrun "$RA" "$RI" "$OTHER"
rreap "$RI"
rhas "status $RA" && ! rhit "$RA" \
    && ok "a run there with another driver is checked and goes no further" \
    || bad "a run there with another driver is checked and goes no further" "$(rcalls)"

# No run under the instance path: one koto call, nothing else.
rreset; rrun "$RB" "$RW/other" "$P"; rrun "$RA-x" "$RW/inst2" "$P"
rreap "$RI"
[ "$rc" = 0 ] && [ -z "$out" ] && [ "$(rcalls)" = "session list --execution-dir $RI" ] \
    && ok "with no run under the instance path the reap makes one koto call and returns" \
    || bad "with no run under the instance path the reap makes one koto call and returns" "$(rcalls)"

# Under the instance path, but neither a root session nor a coordinate run:
# a child coordinate session and a work-on session start no check.
rreset; rrun coordinate-kid-20260926T080000Z "$RI" "$P" "$RA"; rrun issue_7 "$RI" "$P"; rrun "$RB" "$RW/other" "$P"
rreap "$RI"
[ "$(rcalls)" = "session list --execution-dir $RI" ] \
    && ok "a child or non-coordinate session under the instance path starts no scan" \
    || bad "a child or non-coordinate session under the instance path starts no scan" "$(rcalls)"

# NIWA_INSTANCE_PATH unset: as before, no koto call at all.
rreset; rrun "$RA" "$RI" "$P"
: >"$KS/calls"
out=$(cd "$T" && env -u NIWA_INSTANCE_PATH HOME="$T/rh2" KOTO_BIN="$HERE/testdata/koto" KOTO_STORE="$KS" \
    NIWA_SESSION_ID=$P bash "$CC" reap 2>&1); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ ! -s "$KS/calls" ] \
    && ok "with no instance path the reap makes no koto call, as before" \
    || bad "with no instance path the reap makes no koto call, as before" "rc=$rc out=$out $(rcalls)"

# An instance path spelled through a symbolic link: koto would compare its
# resolved form with the recorded spelling, so the reap lists every run on
# the host instead, and still finds the run recorded under the link.
rreset; ln -s "$RI" "$RW/link"; rrun "$RA" "$RW/link" "$P"
rreap "$RW/link"
! grep -q -- "--execution-dir" "$KS/calls" && rhas "session list" && rhit "$RA" \
    && ok "an instance path through a link gets the host-wide list and keeps its run" \
    || bad "an instance path through a link gets the host-wide list and keeps its run" "$(rcalls)"
rm -f "$RW/link"

# A koto that refuses --execution-dir: the host-wide list, as before.
rreset; rrun "$RA" "$RI" "$P"
rreap "$RI" KOTO_NO_EXEC_DIR=1
rhas "session list --execution-dir $RI" && rhas "session list" && rhit "$RA" \
    && ok "a koto that refuses the narrowed list gets the host-wide one and keeps the run" \
    || bad "a koto that refuses the narrowed list gets the host-wide one and keeps the run" "$(rcalls)"

# The reap's cap: a koto that hangs is killed at CC_REAP_CAP, 12 seconds,
# under the 20 seconds the whole on-reap command gets.
mkdir -p "$T/hbin"
printf '#!/bin/sh\nsleep 60\n' >"$T/hbin/koto"
chmod 0755 "$T/hbin/koto"
t0=$(date +%s)
out=$(cd "$T" && HOME="$T/rh2" KOTO_BIN="$T/hbin/koto" NIWA_SESSION_ID=$P NIWA_INSTANCE_PATH="$RI" bash "$CC" reap 2>&1); rc=$?
el=$(( $(date +%s) - t0 ))
[ "$rc" = 0 ] && [ -z "$out" ] && [ "$el" -ge 11 ] && [ "$el" -le 15 ] \
    && ok "a hung reap ends at its 12-second cap" \
    || bad "a hung reap ends at its 12-second cap" "rc=$rc elapsed=${el}s out=$out"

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
grep -qxF "public	$W/public/pub" <<<"$out" \
    && ok "a clone listed under public/ is public" || bad "a clone listed under public/ is public" "$out"
grep -qxF "private	$W/private/priv" <<<"$out" \
    && ok "a clone listed under private/ is private" || bad "a clone listed under private/ is private" "$out"
grep -qxF "private	$W/public/flip" <<<"$out" \
    && ok "a public-listed clone whose CLAUDE.md says Private is private" \
    || bad "a public-listed clone whose CLAUDE.md says Private is private" "$out"
grep -qxF "private	$W/vendored/lib" <<<"$out" \
    && ok "a clone listed under another heading is private" || bad "a clone listed under another heading is private" "$out"
grep -qxF "private	$W/loose/q" <<<"$out" \
    && ok "a clone listed under a malformed '### public' heading is private" \
    || bad "a clone listed under a malformed '### public' heading is private" "$out"
[ -n "$out" ] && case "$out" in *escape*) false ;; *) true ;; esac \
    && ok "an entry holding .. is skipped" || bad "an entry holding .. is skipped" "$out"
want=$(printf 'private\t%s\nprivate\t%s\nprivate\t%s\npublic\t%s\nprivate\t%s' \
    "$W/loose/q" "$W/private/priv" "$W/public/flip" "$W/public/pub" "$W/vendored/lib")
[ "$out" = "$want" ] && ok "repos prints exactly one line per clone, sorted by path" \
    || bad "repos prints exactly one line per clone, sorted by path" "$(diff <(printf '%s\n' "$want") <(printf '%s\n' "$out"))"
mkdir -p "$T/nowhere/a/b"
out=$(bash "$CC" repos --from "$T/nowhere/a/b"); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "no workspace-context.md above the directory prints nothing and exits 0" \
    || bad "no workspace-context.md above the directory prints nothing and exits 0" "rc=$rc out=$out"

echo "== one cut at a time =="
# boundary-mention names compact_boundary in a tool call, its result and a
# user line, beside one real boundary: one compaction cut and the finish.
fx_check boundary-mention
got=$(jq -r '."cut.form"' "$T/fx-boundary-mention.1" | tr '\n' ' ')
[ "$got" = "compaction finish " ] && ok "boundary-mention: a line naming the word isn't taken for a boundary" \
    || bad "boundary-mention: a line naming the word isn't taken for a boundary" "forms: $got"
for v in 0 -1 x 1x 01 1234567890 ''; do
    bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$FX/events.jsonl" --capture loop --cut "$v" \
        >"$T/cut-bad.out" 2>/dev/null; rc=$?
    [ "$rc" = 64 ] && [ ! -s "$T/cut-bad.out" ] && ok "--cut '$v' is a usage error" \
        || bad "--cut '$v' is a usage error" "rc=$rc"
done
bash "$CC" compute --no-transcript --events "$HERE/testdata/cuts/crash-no-transcript/events.jsonl" --capture reap \
    --session "$P" --cut 1 >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok "--cut with --no-transcript is a usage error" || bad "--cut with --no-transcript is a usage error" "rc=$rc"
out=$(bash "$CC" compute --transcript "$FX/transcript.jsonl" --events "$FX/events.jsonl" --capture loop --cut 9); rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok "--cut past the last finished cut prints nothing and exits 0" \
    || bad "--cut past the last finished cut prints nothing and exits 0" "rc=$rc out=$out"
bash "$CC" compute --transcript "$T/missing.jsonl" --events "$FX/events.jsonl" --capture loop --cut 1 2>/dev/null; rc=$?
[ "$rc" = 2 ] && ok "--cut over a missing transcript exits 2" || bad "--cut over a missing transcript exits 2" "rc=$rc"

echo
echo "cut-capture: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
