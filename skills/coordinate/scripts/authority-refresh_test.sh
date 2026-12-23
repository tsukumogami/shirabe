#!/usr/bin/env bash
# authority-refresh_test.sh -- authority-refresh.sh records what the run held
# and since when: the baseline in coord/authority_read.json and the entries
# appended to record/authority.jsonl.
#
# Covers: the first bound read writes a start entry per held authority and
# one for the level, each with niwa's since (and since_at_or_before) and not
# the read's time, and sets the baseline's accepted read; a later read that
# adds cut-release appends gained with its since, one that drops merge-pr
# appends lost with only read_at, a new level or a newer level_since appends
# moved, and an authority held with a newer since appends gained; a read the
# same as the baseline appends nothing. A failed lookup appends one
# unreadable naming the reader's why, a second in a row none, leaving accepted
# as it was and latest reading failed. A well-formed answer that isn't bound,
# and a lookup that never ran, append nothing. --from-detail makes no read of
# its own; --from-start records coord/posture.json; --session reads once
# through posture-read.sh. A session holding no record is refused (10) and
# written nothing. Only authority-refresh.sh opens the record key's writer.
#
# Runs offline on the koto stand-in, in a localized copy of the scripts with a
# stand-in posture-read.sh.
# Usage: bash skills/coordinate/scripts/authority-refresh_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"

# The scripts under test, linked into a tree whose posture-read.sh is a
# stand-in: it logs its arguments to $T/posture.calls and writes $T/read.json
# to --detail.
L="$T/plugin/skills/coordinate/scripts"
mkdir -p "$L" "$T/plugin/scripts"
ln -s "$HERE/../../../scripts/lib" "$T/plugin/scripts/lib"
for f in authority-refresh.sh state-common.sh state-read.sh state-write-core.sh state-schema.jq coord-log.sh; do
    ln -s "$HERE/$f" "$L/$f"
done
cat > "$L/posture-read.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$T/posture.calls"
while [ \$# -gt 0 ]; do
    case "\$1" in --detail) cp "$T/read.json" "\$2"; shift 2 ;; *) shift ;; esac
done
echo "readable merge:permit close:permit teardown:permit release:permit"
EOF
AR="$L/authority-refresh.sh"
S=coordinate-roadmap-grants-20260926T070000Z
seed_session "$S" "$(record_json roadmap grants)"

# bound <held-json> <level> [level_since] [at_or_before]: a bound answer's detail.
bound() {
    jq -nc --argjson h "$1" --arg l "$2" --arg ls "${3:-}" --arg ab "${4:-}" '{grant_check: ({lookup: "answered", state: "bound",
        reason: "", binding: "mapping", dispatch_id: "dispatch-under-test", parent: null, level: $l,
        grant: [$h[].authority], held: $h, gate_table: "present"}
        + (if $ls == "" then {} else {level_since: $ls} end)
        + (if $ab == "" then {} else {level_since_at_or_before: true} end))}'
}
rec() { bash "$AR" --session "$S" --from-detail "$1" 2> "$T/err"; }
entries() { koto context get "$S" record/authority.jsonl 2>/dev/null; }
count() { entries | grep -c .; }
base() { koto context get "$S" coord/authority_read.json; }
# joined SEP: stdin's lines on one line, SEP between them (the suite PATH has no paste).
joined() { local out='' l; while IFS= read -r l; do out=${out:+$out$1}$l; done; printf '%s' "$out"; }
H1='[{"authority":"merge-pr","since":"2026-09-26T05:00:00Z"},{"authority":"close-issue","since":"2026-09-25T10:00:00Z","since_at_or_before":true}]'

echo "== the first read =="
bound "$H1" autonomous 2026-09-24T09:00:00Z > "$T/d1.json"
OUT=$(rec "$T/d1.json"); rc=$?
eq "the first bound read is recorded" "0 authority: 3 entries, latest answered" "$rc $OUT"
eq "  ... a start entry per authority, with niwa's since, not the read's time" \
    'start merge-pr 2026-09-26T05:00:00Z false|start close-issue 2026-09-25T10:00:00Z true' \
    "$(entries | jq -r 'select(.authority) | "\(.kind) \(.authority) \(.since) \(.since_at_or_before // false)"' | joined '|')"
eq "  ... and one for the level, with its level_since" "start autonomous 2026-09-24T09:00:00Z" \
    "$(entries | jq -r 'select(.level) | "\(.kind) \(.level) \(.since)"')"
READ_AT=$(entries | jq -rs '.[0].read_at')
[[ $READ_AT =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && ok "  ... each dated by the read" || bad "  ... each dated by the read" "$READ_AT"
eq "  ... the baseline's accepted read holds both, the level and the table" "merge-pr,close-issue autonomous present bound" \
    "$(base | jq -r '"\([.accepted.held[].authority] | join(",")) \(.accepted.level) \(.accepted.gate_table) \(.latest.state)"')"

echo "== later reads =="
OUT=$(rec "$T/d1.json")
eq "a read the same as the baseline appends nothing" "authority: 0 entries, latest answered 3" "$OUT $(count)"
H2='[{"authority":"merge-pr","since":"2026-09-26T05:00:00Z"},{"authority":"close-issue","since":"2026-09-25T10:00:00Z","since_at_or_before":true},{"authority":"cut-release","since":"2026-09-26T10:00:00Z"}]'
bound "$H2" autonomous 2026-09-24T09:00:00Z > "$T/d2.json"
rec "$T/d2.json" > /dev/null
echo "gained case:"; entries | tail -n +4 | sed 's/^/    /'
eq "cut-release newly held appends gained with niwa's since" "gained cut-release 2026-09-26T10:00:00Z" \
    "$(entries | tail -n +4 | jq -r '"\(.kind) \(.authority) \(.since)"')"
H3='[{"authority":"close-issue","since":"2026-09-25T10:00:00Z","since_at_or_before":true},{"authority":"cut-release","since":"2026-09-26T10:00:00Z"}]'
bound "$H3" autonomous 2026-09-24T09:00:00Z > "$T/d3.json"
rec "$T/d3.json" > /dev/null
eq "merge-pr no longer held appends lost, dated only by the read" '["authority","kind","read_at"] lost merge-pr' \
    "$(entries | tail -n 1 | jq -c 'keys' | tr -d '\n') $(entries | tail -n 1 | jq -r '"\(.kind) \(.authority)"')"
bound "$H3" supervised 2026-09-26T11:00:00Z at > "$T/d4.json"
rec "$T/d4.json" > /dev/null
eq "a new level appends moved with level_since and its at-or-before" "moved supervised 2026-09-26T11:00:00Z true" \
    "$(entries | tail -n 1 | jq -r '"\(.kind) \(.level) \(.since) \(.since_at_or_before)"')"
bound "$H3" supervised 2026-09-26T12:00:00+01:00 > "$T/d5.json"
N=$(count); rec "$T/d5.json" > /dev/null
eq "a level_since the same instant in another offset appends nothing" "$N" "$(count)"
bound "$H3" supervised 2026-09-26T13:00:00Z > "$T/d6.json"
rec "$T/d6.json" > /dev/null
eq "the same level with a newer level_since appends moved" "moved supervised 2026-09-26T13:00:00Z" \
    "$(entries | tail -n 1 | jq -r '"\(.kind) \(.level) \(.since)"')"
H4='[{"authority":"close-issue","since":"2026-09-25T10:00:00Z","since_at_or_before":true},{"authority":"cut-release","since":"2026-09-26T14:00:00.5Z"}]'
bound "$H4" supervised 2026-09-26T13:00:00Z > "$T/d7.json"
rec "$T/d7.json" > /dev/null
eq "an authority held with a newer since (removed and added again) appends gained" "gained cut-release 2026-09-26T14:00:00.5Z" \
    "$(entries | tail -n 1 | jq -r '"\(.kind) \(.authority) \(.since)"')"
H5='[{"authority":"close-issue","since_at_or_before":true},{"authority":"cut-release","since":"2026-09-26T14:00:00.5Z"}]'
bound "$H5" supervised 2026-09-26T13:00:00Z > "$T/d8.json"
N=$(count); rec "$T/d8.json" > /dev/null
eq "a since niwa no longer gives isn't read as newer" "$N" "$(count)"

echo "== reads that aren't bound =="
ACC=$(base | jq -c .accepted)
echo '{"grant_check":{"lookup":"failed","why":"niwa authority check exited non-zero or ran past its bound"}}' > "$T/f.json"
N=$(count); OUT=$(rec "$T/f.json")
eq "a failed lookup appends one unreadable naming the reader's why" \
    "authority: 1 entries, latest failed unreadable|niwa authority check exited non-zero or ran past its bound" \
    "$OUT $(entries | tail -n 1 | jq -r '"\(.kind)|\(.how)"')"
eq "  ... leaving accepted as it was, and latest reading failed" "$ACC failed" "$(base | jq -c .accepted) $(base | jq -r .latest.lookup)"
N=$(count); rec "$T/f.json" > /dev/null
eq "a second failure in a row appends none" "$N" "$(count)"
rec "$T/d8.json" > /dev/null
# That bound read is accepted afresh, with its own read_at: compare against it.
ACC=$(base | jq -c .accepted)
echo '{"grant_check":{"lookup":"answered","state":"unbound","reason":"no dispatch","level":"supervised","grant":[]}}' > "$T/u.json"
N=$(count); rec "$T/u.json" > /dev/null
eq "a well-formed answer that isn't bound appends nothing" "$N $ACC unbound" "$(count) $(base | jq -c .accepted) $(base | jq -r .latest.state)"
echo '{"grant_check":{"lookup":"skipped","why":"no niwa on PATH or in NIWA_BIN"}}' > "$T/s.json"
N=$(count); rec "$T/s.json" > /dev/null
eq "a lookup that never ran appends nothing" "$N skipped" "$(count) $(base | jq -r .latest.lookup)"
rec "$T/f.json" > /dev/null
eq "a failure after a read that didn't fail appends unreadable again" unreadable "$(entries | tail -n 1 | jq -r .kind)"

echo "== where the read comes from =="
# A niwa double first on PATH counts every call made to it.
mkdir -p "$T/niwa-double"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/niwa.calls"\necho "{}"\n' "$T" > "$T/niwa-double/niwa"
chmod +x "$T/niwa-double/niwa"
rm -f "$T/posture.calls" "$T/niwa.calls"
PATH="$T/niwa-double:$PATH" NIWA_BIN="$T/niwa-double/niwa" rec "$T/d8.json" > /dev/null
eq "--from-detail reads nothing itself: no posture read, no niwa call" "0 0" \
    "$( [ -f "$T/posture.calls" ] && wc -l < "$T/posture.calls" | tr -d ' ' || echo 0) $( [ -f "$T/niwa.calls" ] && wc -l < "$T/niwa.calls" | tr -d ' ' || echo 0)"
cp "$T/d1.json" "$T/read.json"
OUT=$(bash "$AR" --session "$S" 2>"$T/err")
eq "--session reads once through posture-read.sh" "0|--session $S --no-seal --detail" \
    "$?|$(sed 's/--detail .*/--detail/' "$T/posture.calls")"
eq "  ... and records that read" "gained merge-pr|lost cut-release|moved autonomous" \
    "$(entries | tail -n 3 | jq -r '"\(.kind) \(.authority // .level)"' | joined '|')"
koto context add "$S" coord/posture.json < "$T/d3.json"
rm -f "$T/posture.calls"
bash "$AR" --session "$S" --from-start > /dev/null 2>"$T/err"
eq "--from-start records coord/posture.json, reading nothing itself" "0 lost merge-pr 0" \
    "$? $(entries | tail -n 1 | jq -r '"\(.kind) \(.authority)"') $( [ -f "$T/posture.calls" ] && echo 1 || echo 0)"

# A fresh run's start: the start read sealed in coord/posture.json holds
# close-issue and merge-pr at level supervised, and the start's pass records it.
S3=coordinate-roadmap-fresh-20260926T070000Z
seed_session "$S3" "$(record_json roadmap fresh)"
bound '[{"authority":"close-issue","since":"2026-09-26T04:00:00Z"},{"authority":"merge-pr","since":"2026-09-26T05:00:00Z"}]' \
    supervised 2026-09-26T03:00:00Z | koto context add "$S3" coord/posture.json
rm -f "$T/niwa.calls"
PATH="$T/niwa-double:$PATH" NIWA_BIN="$T/niwa-double/niwa" bash "$AR" --session "$S3" --from-start > /dev/null 2>"$T/err"
eq "a start holding close-issue and merge-pr at supervised writes a start entry for each and the level" \
    "start close-issue 2026-09-26T04:00:00Z|start merge-pr 2026-09-26T05:00:00Z|start supervised 2026-09-26T03:00:00Z" \
    "$(koto context get "$S3" record/authority.jsonl | jq -r '"\(.kind) \(.authority // .level) \(.since)"' | joined '|')"
eq "  ... the baseline accepting that read, with no niwa call" "close-issue,merge-pr supervised 0" \
    "$(koto context get "$S3" coord/authority_read.json | jq -r '"\([.accepted.held[].authority] | join(",")) \(.accepted.level)"') $( [ -f "$T/niwa.calls" ] && wc -l < "$T/niwa.calls" | tr -d ' ' || echo 0)"

echo "== refusals =="
S2=coordinate-roadmap-empty-20260926T070000Z
bash "$AR" --session "$S2" --from-detail "$T/d1.json" > /dev/null 2>"$T/err"
eq "a session holding no record is refused (10)" "10 none" "$? $(koto context get "$S2" record/authority.jsonl 2>/dev/null || echo none)"
bash "$AR" --session "$S" --from-detail "$T/d1.json" --from-start > /dev/null 2>&1
eq "--from-detail with --from-start is a usage error" 64 $?
bash "$AR" > /dev/null 2>&1
eq "no --session is a usage error" 64 $?
( PROG=t SESSION=$S; . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"
  AUTHORITY_WRITER=${AUTHORITY_WRITER_ENV:-0}; core_write_authority "$T/d1.json" ) > /dev/null 2>&1
eq "core_write_authority refuses a caller that didn't open its writer (65)" 65 $?
SETS=$(cd "$HERE" && grep -l '^[[:space:]]*AUTHORITY_WRITER=1' -- *.sh | grep -v '_test\.sh$' | joined ' ')
eq "only authority-refresh.sh opens the record key's writer" authority-refresh.sh "$SETS"
ADDS=$(cd "$HERE" && grep -ln 'record/authority' -- *.sh | grep -v '_test\.sh$' | while read -r f; do
    grep -q 'context add[^|]*record/authority\.jsonl' "$f" && echo "$f"; done | joined ' ')
eq "only the write core adds the key" state-write-core.sh "$ADDS"

# Names no koto session can have (tsukumogami/shirabe#2953): refused before koto,
# here a stand-in that logs every call.
mkdir -p "$T/never"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"${0%%/*}.log"\nexit 2\n' >"$T/never/koto"
chmod +x "$T/never/koto"
# Under a UTF-8 locale bash's [a-z] also matches an accented letter, which koto
# refuses in a name. A host where it doesn't runs these under C.
UTF8=C
(LC_ALL=en_US.UTF-8; [[ $(printf '\303\251') =~ ^[a-z]$ ]]) 2>/dev/null && UTF8=en_US.UTF-8
LONG=$(printf '%0256d' 0 | tr 0 a)
ACCENT=$(printf 'coord-\303\251')
for n in "$LONG" "$ACCENT"; do
    : > "$T/never.log"
    LC_ALL=$UTF8 KOTO_BIN="$T/never/koto" KOTO="$T/never/koto" bash "$AR" --session "$n" --from-detail "$T/d1.json" > /dev/null 2>&1
    eq "a name no session can have is a usage error, koto never asked: [${n:0:12}]" "64 []" "$? [$(cat "$T/never.log")]"
done

done_tests authority-refresh_test.sh
