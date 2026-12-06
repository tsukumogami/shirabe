#!/usr/bin/env bash
# cut-records_test.sh -- the queries on references/cut-records.md read the
# cut record's real shape. For each query the page carries a backend form
# (sql) and a record form (jq), each marked by a `<!-- cut-query: <name>
# <form> -->` line above its fence. This suite checks that both forms are
# there, that they name the same set of cut.* fields, and that every field
# they name is in scripts/emit-event.sh's coordinator-cut table. Then it runs
# each record form on the cut fixtures' records and compares the output with
# figures worked out by hand from those records. The backend form isn't run:
# nothing here can run the backend's SQL.
# Offline: no koto, no sender, no backend.
#
# Usage: bash skills/coordinate/scripts/cut-records_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd -P)
PAGE="$HERE/../references/cut-records.md"
FX="$HERE/testdata/cuts"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not on PATH"; exit 0; }

PASS=0
FAIL=0
ok() { echo "ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "FAIL $1${2:+: $2}"; FAIL=$((FAIL + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/cut-records-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; }
ktg_on_exit cleanup

# block <name> <form>: the body of the fence right after the marker line.
block() {
    awk -v want="<!-- cut-query: $1 $2 -->" '
        $0 == want { found = 1; next }
        found == 1 && /^```/ { if (open) exit; open = 1; next }
        found == 1 && !open && NF { exit }
        open { print }' "$PAGE"
}

# fields: every cut.* field name in the text on stdin, one per line, sorted.
fields() {
    grep -oE 'cut\.[a-z0-9_]+(\.[a-z0-9_]+)*' | sort -u
}

. "$HERE/../../../scripts/emit-event.sh"

L=7f3e9a10-1111-4222-8333-44445555
P=4e5f6071-aaaa-4bbb-8ccc-33333333

echo "== both forms, one field set, every field sent =="
for q in lineage-day cut-breakdown readin-by-role before-after; do
    block "$q" sql >"$T/$q.sql"
    block "$q" jq >"$T/$q.jq"
    [ -s "$T/$q.sql" ] && ok "$q has a backend form" || bad "$q has a backend form"
    [ -s "$T/$q.jq" ] && ok "$q has a record form" || bad "$q has a record form"
    fields <"$T/$q.sql" >"$T/$q.sql.fields"
    fields <"$T/$q.jq" >"$T/$q.jq.fields"
    if [ -s "$T/$q.sql.fields" ] && cmp -s "$T/$q.sql.fields" "$T/$q.jq.fields"; then
        ok "$q: both forms name the same $(wc -l <"$T/$q.jq.fields" | tr -d ' ') fields"
    else
        bad "$q: both forms name the same fields" "$(diff "$T/$q.sql.fields" "$T/$q.jq.fields" | tr '\n' ' ')"
    fi
    unknown=""
    while read -r f; do
        ee_shape coordinator-cut "$f" >/dev/null || unknown="$unknown $f"
    done <"$T/$q.jq.fields"
    [ -z "$unknown" ] && ok "$q: every field it names is in the coordinator-cut table" \
        || bad "$q: every field it names is in the coordinator-cut table" "$unknown"
done
block flatten jq >"$T/flatten.jq"
[ -s "$T/flatten.jq" ] && ok "the flattening line is there" || bad "the flattening line is there"

# Of the five fields no step sends, the four timing fields are never read
# by a query: a query that read one would return nothing for every record
# today. cut.role is the fifth, and the read-in query does group by it,
# with records that lack it under `none`.
for f in cut.started_at cut.wall_s cut.ticks cut.turns; do
    if cat "$T"/*.jq.fields | grep -qx "$f"; then bad "no query reads $f, which no step sends"
    else ok "no query reads $f, which no step sends"; fi
done

echo "== a lineage's day =="
# crash-reap's three records, each sent twice: two compactions and a crash.
cat "$FX/crash-reap/expected.ndjson" "$FX/crash-reap/expected.ndjson" >"$T/day.ndjson"
jq -nc --arg lineage "$L" -f "$T/lineage-day.jq" "$T/day.ndjson" >"$T/day.out" 2>"$T/day.err"; rc=$?
[ "$rc" = 0 ] && ok "lineage-day runs" || bad "lineage-day runs" "rc=$rc $(cat "$T/day.err")"
got=$(jq -c 'select(.row == "cut") | [.id, .cause, .gap_s, .context_before, .context_after, .breakdown]' "$T/day.out")
want=$(printf '%s\n' \
    "[\"$P:1\",\"compaction\",null,26400,8000,\"true\"]" \
    "[\"$P:2\",\"compaction\",6,20000,6000,\"true\"]" \
    "[\"$P:3\",\"crash\",3,6000,null,\"true\"]")
[ "$got" = "$want" ] && ok "one row per cut in cut.at order, a duplicate counted once" \
    || bad "one row per cut in cut.at order, a duplicate counted once" "$got"
got=$(jq -c 'select(.row == "by_cause") | .cuts' "$T/day.out")
[ "$got" = '{"compaction":2,"crash":1}' ] && ok "cuts by cause: compaction 2, crash 1" \
    || bad "cuts by cause: compaction 2, crash 1" "$got"
got=$(jq -c 'select(.row == "median_minutes_between_cuts") | .value' "$T/day.out")
[ "$got" = 0.075 ] && ok "median minutes between cuts is 0.075 (gaps of 6 and 3 seconds)" \
    || bad "median minutes between cuts is 0.075" "$got"
got=$(jq -c 'select(.row == "classes") | [.id, .previous]' "$T/day.out")
[ "$got" = "$(printf '["%s","%s"]\n["%s","%s"]' "$P:2" "$P:1" "$P:3" "$P:2")" ] \
    && ok "class rows set the second and third cuts beside the one before" \
    || bad "class rows set the second and third cuts beside the one before" "$got"
# Each class row matches the two records it was read from.
want=$(jq -nc --slurpfile r "$FX/crash-reap/expected.ndjson" '
    range(1; 3) as $i | [$r[$i] | to_entries[] | select(.key | startswith("cut.class.")) | .key] | sort
    | [.[] as $k | [$k, $r[$i][$k], $r[$i - 1][$k]]]')
got=$(jq -c 'select(.row == "classes") | [.classes[] | [.field, .tokens, .previous]] | sort' "$T/day.out")
[ "$got" = "$want" ] && ok "each class's tokens at each cut beside the previous cut's equal the records'" \
    || bad "each class's tokens at each cut beside the previous cut's equal the records'" "$got"
jq -nc --arg lineage other -f "$T/lineage-day.jq" "$T/day.ndjson" \
    | jq -e -s 'map(select(.row == "cut")) | length == 0' >/dev/null \
    && ok "another lineage's records are left out" || bad "another lineage's records are left out"

echo "== one cut's breakdown =="
jq -nc --arg id "$P:1" -f "$T/cut-breakdown.jq" "$FX/compaction/expected.ndjson" >"$T/cut.out" 2>"$T/cut.err"; rc=$?
[ "$rc" = 0 ] && ok "cut-breakdown runs" || bad "cut-breakdown runs" "rc=$rc $(cat "$T/cut.err")"
got=$(jq -c 'select(.row == "classes") | [.context_before, ([.classes[].tokens] | add), .sums_to_context]' "$T/cut.out")
[ "$got" = '[26400,26400,true]' ] && ok "the classes sum to the context, 26400, and the check says so" \
    || bad "the classes sum to the context, 26400, and the check says so" "$got"
got=$(jq -c 'select(.row == "classes") | .classes[] | select(.field == "cut.class.pr_and_doc_read") | .share_ppm' "$T/cut.out")
[ "$got" = 272727 ] && ok "pr_and_doc_read's share is 7200/26400, 272727 ppm" || bad "pr_and_doc_read's share is 272727 ppm" "$got"
got=$(jq -c 'select(.row == "item") | [.rank, .class, .label, .tokens]' "$T/cut.out")
want=$(printf '%s\n' '[1,"pr_and_doc_read","system-file/x.md",7200]' '[2,"own_writing","own/tool_use",4200]' \
    '[3,"own_writing","own/tool_use",2800]' '[4,"koto_directive","command/koto",2200]')
[ "$got" = "$want" ] && ok "its four items in rank order" || bad "its four items in rank order" "$got"
got=$(jq -c 'select(.row == "readin") | [.parts[] | .tokens]' "$T/cut.out")
[ "$got" = '[10000,0,0,0,0]' ] && ok "its read-in parts" || bad "its read-in parts" "$got"
# A changed total makes the sum check false.
jq -c '."cut.context_before" = 26401' "$FX/compaction/expected.ndjson" \
    | jq -nc --arg id "$P:1" -f "$T/cut-breakdown.jq" | jq -e 'select(.row == "classes") | .sums_to_context == false' >/dev/null \
    && ok "a record whose classes don't sum to its context fails the check" \
    || bad "a record whose classes don't sum to its context fails the check"
# A record with no breakdown has no sum to check, as the SQL's NULL.
got=$(jq -nc --arg id "$P:3" -f "$T/cut-breakdown.jq" "$FX/crash-no-transcript/expected.ndjson" \
    | jq -c 'select(.row == "classes") | .sums_to_context')
[ "$got" = null ] && ok "a record with no breakdown leaves the sum check null" \
    || bad "a record with no breakdown leaves the sum check null" "$got"
# Values that arrive as text read the same.
jq -c 'with_entries(.value |= tostring)' "$FX/compaction/expected.ndjson" \
    | jq -nc --arg id "$P:1" -f "$T/cut-breakdown.jq" >"$T/cut-text.out"
[ -s "$T/cut.out" ] && cmp -s "$T/cut.out" "$T/cut-text.out" && ok "a record whose values arrived as text gives the same breakdown" \
    || bad "a record whose values arrived as text gives the same breakdown" "$(diff "$T/cut.out" "$T/cut-text.out" | head -4)"

echo "== read-in by part per role =="
cat "$FX"/*/expected.ndjson >"$T/all.ndjson"
jq -nc -f "$T/readin-by-role.jq" "$T/all.ndjson" >"$T/role.out" 2>"$T/role.err"; rc=$?
[ "$rc" = 0 ] && ok "readin-by-role runs" || bad "readin-by-role runs" "rc=$rc $(cat "$T/role.err")"
# The hand computation: one record per cut.id among those that carry
# cut.readin_total, then the middle of each field's sorted values.
want=$(jq -s -c '
    def mid: sort | length as $n | if $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
    map(select(has("cut.readin_total"))) | unique_by(."cut.id") as $r
    | {role: "none", records: ($r | length), medians: [
        "cut.readin_total", "cut.readin_end.harness_baseline", "cut.readin_end.skill_file",
        "cut.readin_end.brief_and_rules", "cut.readin_end.record_copy"]
        | map(. as $k | {field: $k, tokens: ([$r[][$k]] | mid)})}' "$T/all.ndjson")
[ "$(cat "$T/role.out")" = "$want" ] && ok "one group, none, with the medians worked out from the fixtures" \
    || bad "one group, none, with the medians worked out from the fixtures" "$(cat "$T/role.out")"
jq -nc '[inputs | select(has("cut.readin_total"))] | to_entries[]
        | .value."cut.role" = (if .key % 2 == 0 then "director" else "manager" end) | .value' \
    "$T/all.ndjson" | jq -nc -f "$T/readin-by-role.jq" | jq -r .role | tr '\n' ' ' >"$T/roles"
[ "$(cat "$T/roles")" = "director manager " ] && ok "records with a role group by it" \
    || bad "records with a role group by it" "$(cat "$T/roles")"

echo "== before and after =="
# compaction and compaction-one-read differ only in one read made larger:
# the second cut's pr_and_doc_read grows by 6000, and so does its context.
# The two fixtures share one session, so the after record gets its own id.
{ sed -n 2p "$FX/compaction/expected.ndjson"
  sed -n 2p "$FX/compaction-one-read/expected.ndjson" | jq -c '."cut.id" = "after:2"'
} >"$T/pair.ndjson"
jq -nc --arg before "$P:2" --arg after after:2 -f "$T/before-after.jq" "$T/pair.ndjson" >"$T/pair.out" 2>"$T/pair.err"; rc=$?
[ "$rc" = 0 ] && ok "before-after runs" || bad "before-after runs" "rc=$rc $(cat "$T/pair.err")"
got=$(jq -c 'select(.change != 0) | [.field, .before, .after, .change]' "$T/pair.out")
want=$(printf '%s\n' '["cut.class.pr_and_doc_read",4320,10320,6000]' '["cut.context_before",20000,26000,6000]')
[ "$got" = "$want" ] && ok "only pr_and_doc_read and the context move, each by 6000" \
    || bad "only pr_and_doc_read and the context move, each by 6000" "$got"
[ "$(wc -l <"$T/pair.out" | tr -d ' ')" = 10 ] && ok "ten rows: nine classes and the context" \
    || bad "ten rows: nine classes and the context" "$(wc -l <"$T/pair.out")"
got=$(jq -c 'select(.field == "cut.class.pr_and_doc_read") | .change_ppm' "$T/pair.out")
[ "$got" = 1388888 ] && ok "the change as ppm of the before figure, 6000/4320" || bad "the change as ppm of the before figure" "$got"
# Taken the other way, the change is negative, and rounds toward zero as
# the SQL's integer division does: -6000/10320 is -581395.3.
got=$(jq -nc --arg before after:2 --arg after "$P:2" -f "$T/before-after.jq" "$T/pair.ndjson" \
    | jq -c 'select(.field == "cut.class.pr_and_doc_read") | .change_ppm')
[ "$got" = -581395 ] && ok "a negative change rounds toward zero" || bad "a negative change rounds toward zero" "$got"

echo "== flattening an export =="
# Each record nested the way an exported event holds its attributes.
jq -c '{attributes: {attributes: (reduce to_entries[] as $e ({}; setpath($e.key | split("."); $e.value)))}}' \
    "$FX/compaction/expected.ndjson" "$FX/crash-no-transcript/expected.ndjson" >"$T/export.ndjson"
jq -c -f "$T/flatten.jq" "$T/export.ndjson" | jq -S -c . >"$T/flat.ndjson"
jq -S -c . "$FX/compaction/expected.ndjson" "$FX/crash-no-transcript/expected.ndjson" >"$T/orig.ndjson"
cmp -s "$T/flat.ndjson" "$T/orig.ndjson" && ok "flattening a nested export gives back the records" \
    || bad "flattening a nested export gives back the records" "$(diff "$T/flat.ndjson" "$T/orig.ndjson" | head -4)"

echo
echo "cut-records: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
