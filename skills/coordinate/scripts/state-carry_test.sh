#!/usr/bin/env bash
# state-carry_test.sh -- core_carry (state-write-core.sh), the opener's copy of
# a run's record/ and legs/ keys into a new run, on a record the size of a
# long discipline run's (shirabe#1337).
#
# Covers: a carry of several hundred record/ and legs/ keys copying every key
# byte for byte, record/meta last with the source's written time; its koto
# calls, one get and one add per key and a fixed number besides; and a
# refusal found late (a malformed name or a value that isn't JSON at the last
# key, a last record/posted value that isn't a comment URL) or a failed read writing
# nothing into the new run, since every key is checked before any is written.
# The JSON check reads the values with one jq, and record/run with one of its
# own: a carry starts jq as often for a long record as for a short one, names
# the first key at fault wherever it sits, and takes for JSON what `jq -e .`
# takes on the value alone, so a value split over two keys never passes.
# On a koto with `session flush` (a wrapper in front of the stand-in, which
# has none) every add into the new run carries KOTO_WRITE_WINDOW set to it and
# no other call does, one flush of the new run follows the last add, and
# record/meta is written after it without the variable; the calls are
# otherwise the ones a koto without it gets, which include the one --help
# probe. A write that fails part way, an add or the flush, exits 11
# and leaves the new run with no record/meta.
#
# The Run `role` row on a carry (docs/designs/DESIGN-coordinator-named-roles.md,
# Decision 1; PRD R5): right after core_carry lands a run's record in a new
# run, before that run's find, state-stored-set.sh --run role --intervention
# writes the change there (its row, set_by, set and entry) while a plain --run
# role is refused for want of a found record. state-open.sh --carry --role adds
# the row to a role-less copy, set by `start --role`, and leaves a copy
# holding a role as it is; with --role-change-by and --role-change-source it
# replaces a carried role through the intervention write. A carry run again
# after it landed settles the role first: a change its first run didn't write
# is written then, and a role-less landed copy given --role gets the row.
#
# core_fit_carried, which a takeover runs on what koto's fence copied: every
# row and key that reads is left as it was, every one that doesn't is moved
# whole into coord/set-aside.json and named, the record then reads, and a
# second call changes nothing.
#
# Usage: bash skills/coordinate/scripts/state-carry_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# The window's variable is what the window cases look for; none may come in
# from the caller.
unset KOTO_WRITE_WINDOW

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"

SRC=coordinate-roadmap-plugin-system-20260926T070000Z
DST=coordinate-roadmap-plugin-system-20260926T080000Z
ENTRIES=420 POSTED=12 LEGS=40

carry() { # carry <from> <to>
    ( PROG=carry SCOPE=roadmap NAME=plugin-system
      . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
      CORE_FLUSH_PAUSES="0 0 0"
      core_carry "$1" "$2" )
}
# A koto with the write window, in front of the stand-in: each call is logged
# to $KOTO_STORE/wcalls as `W=<KOTO_WRITE_WINDOW, - when unset> <args>`. With
# WK_FLUSH=1 it answers `session flush --help` and `session flush S` itself
# (logging them to calls as the stand-in logs its own), the flush failing
# with a koto-like message when WK_FAIL_FLUSH is set; without it they go to
# the stand-in, which has no such command.
# WK_FAIL_FLUSH_TIMES=<n> fails only the first <n> flushes, as a bucket PUT that fails and then clears does
# (shirabe#1955), counting them in $KOTO_STORE/flush-fails, and
# WK_CONFLICT_FLUSH fails every flush with koto's session conflict.
mkdir -p "$T/wkoto"
cat > "$T/wkoto/koto" <<EOF
#!/usr/bin/env bash
printf 'W=%s %s\n' "\${KOTO_WRITE_WINDOW:--}" "\$*" >> "\$KOTO_STORE/wcalls"
if [ -n "\${WK_FLUSH:-}" ] && [ "\${1:-} \${2:-}" = "session flush" ]; then
    printf '%s\n' "\$*" >> "\$KOTO_STORE/calls"
    [ "\${3:-}" = --help ] && { echo "Usage: koto session flush <NAME>"; exit 0; }
    [ -z "\${WK_FAIL_FLUSH:-}" ] || { printf '{"error": "flush of session %s failed: the bucket could not be reached"}\n' "\$3"; exit 1; }
    [ -z "\${WK_CONFLICT_FLUSH:-}" ] || { printf 'session conflict: local version 3 (machine a), remote version 4 (machine b)\n'; exit 1; }
    if [ -n "\${WK_FAIL_FLUSH_TIMES:-}" ]; then
        c=\$(cat "\$KOTO_STORE/flush-fails" 2>/dev/null || echo 0)
        if [ "\$c" -lt "\$WK_FAIL_FLUSH_TIMES" ]; then
            echo \$((c + 1)) > "\$KOTO_STORE/flush-fails"
            printf 'S3 PUT failed for key: prefix/%s/ctx/record/entries/000116\n' "\$3"; exit 1
        fi
    fi
    printf '{"name": "%s", "flushed": true}\n' "\$3"; exit 0
fi
exec "$HERE/testdata/koto" "\$@"
EOF
chmod +x "$T/wkoto/koto"
wcarry() { ( export KOTO_BIN="$T/wkoto/koto"; carry "$@" ); }
# shape <file>: a call log with each add's file and each W= prefix dropped,
# and each run of record-section gets, and of their listings, sorted, so two
# carries' calls compare. state-read.sh starts those reads together, so they
# reach koto in any order (shirabe#1406); every other call keeps its place.
SECTION_KEYS='record/(holdings|deferrals|side-effects|reversals|decisions|holds|run|standing|work)$'
shape() {
    sed -e 's/^W=[^ ]* //' -e 's/--from-file .*/--from-file/' "$1" | awk -v get="^context get [^ ]+ $SECTION_KEYS" \
        -v list="^context list [^ ]+ --prefix $SECTION_KEYS" '
        function flush(   i, j, t) {
            for (i = 2; i <= n; i++)
                for (j = i; j > 1 && b[j - 1] > b[j]; j--) { t = b[j]; b[j] = b[j - 1]; b[j - 1] = t }
            for (i = 1; i <= n; i++) print b[i]
            n = 0; k = ""
        }
        { m = ""; if ($0 ~ get) m = "get"; else if ($0 ~ list) m = "list" }
        m != k { flush() }
        m == "" { print; next }
        { k = m; b[++n] = $0 }
        END { flush() }'
}
# big_record: the source run, a record with sections, ENTRIES entries (one
# naming s7), POSTED posted URLs and LEGS legs/ keys, written as the stand-in
# holds them; the new run holds nothing.
big_record() {
    local c="$KOTO_STORE/context" i
    rm -rf "$c"
    db_init
    seed_session "$SRC" "$(record_json roadmap plugin-system)"
    mkdir -p "$c/$SRC/record/entries" "$c/$SRC/record/posted"
    for ((i = 1; i <= ENTRIES; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d: tab\\there, \\"quoted\\", \\u00fcn\\u00efcode"}\n' "$i" "$i" \
            > "$c/$SRC/record/entries/$(printf '%06d' "$i")"
    done
    printf '{"n":3,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"s7 (answer): an old answer. Owner: the human."}' \
        > "$c/$SRC/record/entries/000003"
    for ((i = 1; i <= POSTED; i++)); do
        printf 'https://github.com/acme/widgets/issues/%d#issuecomment-%d' "$i" "$((1000 + i))" \
            > "$c/$SRC/record/posted/$(printf '%06d' "$i")"
    done
    for ((i = 1; i <= LEGS; i++)); do
        mkdir -p "$c/$SRC/legs/req-$i/work-on"
        printf '{"leg":"work-on","result":{"pr":"https://github.com/acme/widgets/pull/%d"}}' "$i" \
            > "$c/$SRC/legs/req-$i/work-on/result.json"
    done
}
# keys_of <session>: the session's record/ and legs/ keys but record/meta, one per line.
keys_of() { (cd "$KOTO_STORE/context/$1" 2>/dev/null && find record legs -type f ! -path record/meta 2>/dev/null | LC_ALL=C sort); }
# same_bytes: every source key is in the new run with the same bytes; prints the first that isn't.
same_bytes() {
    local k
    while IFS= read -r k; do
        cmp -s "$KOTO_STORE/context/$SRC/$k" "$KOTO_STORE/context/$DST/$k" || { echo "$k"; return; }
    done < <(keys_of "$SRC")
}
held() { keys_of "$DST" | wc -l | tr -d ' '; }

echo "== a carry of several hundred keys =="
big_record
N=$(keys_of "$SRC" | wc -l | tr -d ' ')
eq "the source holds several hundred keys" 1 "$([ "$N" -ge $((ENTRIES + POSTED + LEGS)) ] && echo 1)"
: > "$KOTO_STORE/calls"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "the carry succeeds" 0 $?
eq "  ... the new run holds every key the source holds" "$(keys_of "$SRC")" "$(keys_of "$DST")"
eq "  ... each with the source's bytes" "" "$(same_bytes)"
eq "  ... and record/meta with the source's written time" "$(jq -r .written "$KOTO_STORE/context/$SRC/record/meta")" \
    "$(jq -r .written "$KOTO_STORE/context/$DST/record/meta")"
eq "  ... and a standing_used from the entry naming s7" 7 "$(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
eq "  ... written last" "context add $DST record/meta --from-file" \
    "$(grep '^context add ' "$KOTO_STORE/calls" | tail -1 | sed 's/--from-file .*/--from-file/')"

# The calls: each entry, posted and legs/ key is read once from the source, and
# every key is written once into the new run; everything else the carry asks
# koto is the same at any size.
GETS=$(grep -c "^context get $SRC \(record/entries/\|record/posted/\|legs/\)" "$KOTO_STORE/calls")
ADDS=$(grep -c "^context add $DST " "$KOTO_STORE/calls")
OTHER=$(grep -vc "^context get $SRC \(record/entries/\|record/posted/\|legs/\)\|^context add $DST " "$KOTO_STORE/calls")
eq "  ... one get per entry, posted and legs/ key" $((ENTRIES + POSTED + LEGS)) "$GETS"
eq "  ... one add per key and one for record/meta" $((N + 1)) "$ADDS"
ENTRIES=20 POSTED=2 LEGS=3 big_record
: > "$KOTO_STORE/calls"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "  ... and the same other calls as a carry of a small record" "$OTHER" \
    "$(grep -vc "^context get $SRC \(record/entries/\|record/posted/\|legs/\)\|^context add $DST " "$KOTO_STORE/calls")"

echo "== the source's parent's words stay behind =="
# A lift by the source's parent is not this run's parent's word: the narrowing
# row is copied and in force again, and the ids of the rows left behind stay spent.
WORDS='[
    {standing: "s8", kind: "narrowing", on: "merge", until: "", what: "Do not merge.", owner: "", relayed_by: "", set: "2026-09-26T07:00Z", source: "pinned worker sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},
    {standing: "s9", kind: "parent-word", on: "lift s8", until: "", what: "Merge again.", owner: "", relayed_by: "", set: "2026-09-26T07:10Z", source: "parent lead-coord"},
    {standing: "s10", kind: "parent-word", on: "name deputy-coord", until: "", what: "deputy-coord directs you.", owner: "", relayed_by: "", set: "2026-09-26T07:20Z", source: "parent lead-coord"}]'
ENTRIES=5 POSTED=1 LEGS=1 big_record
jq -nc "$WORDS" > "$KOTO_STORE/context/$SRC/record/standing"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "the carry succeeds" 0 $?
[ -s "$T/err" ] && cat "$T/err"
eq "  ... with the narrowing row and neither parent-word row" "s8" "$(jq -r '[.[].standing] | join(" ")' "$KOTO_STORE/context/$DST/record/standing")"
eq "  ... the narrowing row as it was" "$(jq -cS '.[0]' "$KOTO_STORE/context/$SRC/record/standing")" "$(jq -cS '.[0]' "$KOTO_STORE/context/$DST/record/standing")"
eq "  ... every other key with the source's bytes" "record/standing" "$(same_bytes)"
eq "  ... and a standing_used no lower than the ids left behind" 10 "$(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
# ids_read: the Standing ids of the new run's record, read as every reader reads it.
ids_read() {
    ( PROG=carry; . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; RS_RETRY_PAUSE=0
      rs_session_read "$T/back" "$DST" roadmap plugin-system && jq -r '[.standing[].standing] | join(" ")' "$T/back" )
}
# The carry checks a value that starts with a byte order mark from a copy
# without it, and writes the value itself.
rm -rf "$KOTO_STORE/context/$DST"
{ printf '\357\273\277'; jq -nc "$WORDS"; } > "$KOTO_STORE/context/$SRC/record/standing"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "rows behind a byte order mark: the new record reads back without the parent's words" "0 s8 10" \
    "$? $(ids_read) $(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
# A reader takes a key's first value, and jq -e answers for the last.
rm -rf "$KOTO_STORE/context/$DST"
{ jq -nc "$WORDS"; echo '[]'; } > "$KOTO_STORE/context/$SRC/record/standing"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "rows before a second value: the new record reads back without the parent's words" "0 s8 10" \
    "$? $(ids_read) $(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
# The checks turn down a null, but only as a key's last value. As the first it
# reads as no rows, and the carry takes the key as it is.
rm -rf "$KOTO_STORE/context/$DST"
printf 'null\n[]\n' > "$KOTO_STORE/context/$SRC/record/standing"
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a null before a second value is carried as it is" "0 null []" \
    "$? $(tr '\n' ' ' < "$KOTO_STORE/context/$DST/record/standing" 2>/dev/null | sed 's/ $//')"
# The source's read refuses a row that isn't an object, so one gets as far as
# the look for these rows only when the key changes after that read. It is
# carried as it was, and the parent's words beside it are still left behind.
rm -rf "$KOTO_STORE/context/$DST"
jq -nc "$WORDS" > "$KOTO_STORE/context/$SRC/record/standing"
jq -c '["junk"] + .' "$KOTO_STORE/context/$SRC/record/standing" > "$T/junk.json"
( PROG=carry; SCOPE=roadmap; NAME=plugin-system
  . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
  eval "first_$(declare -f rs_session_read)"
  rs_session_read() { local rc; first_rs_session_read "$@"; rc=$?; cp "$T/junk.json" "$KOTO_STORE/context/$SRC/record/standing"; return $rc; }
  core_carry "$SRC" "$DST" ) > /dev/null 2>"$T/err"
eq "a row that isn't an object is carried, the parent's words beside it left behind" '0 ["junk","s8"]' \
    "$? $(jq -c 'map(if type == "object" then .standing else . end)' "$KOTO_STORE/context/$DST/record/standing" 2>/dev/null)"
# No value that passed the checks makes the look for these rows fail, so a jq
# that fails on that filter alone stands in for one.
rm -rf "$KOTO_STORE/context/$DST"
jq -nc "$WORDS" > "$KOTO_STORE/context/$SRC/record/standing"
mkdir -p "$T/badjq"
cat > "$T/badjq/jq" <<EOF
#!/usr/bin/env bash
case "\$*" in *parent-word*) echo "jq: error: planted" >&2; exit 5 ;; esac
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$T/badjq/jq"
PATH="$T/badjq:$PATH" carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a look for the rows that fails stops the carry" 2 $?
grep -q 'in record/standing: jq: error: planted' "$T/err" && ok "  ... naming the key" || bad "  ... naming the key" "$(cat "$T/err")"
eq "  ... with nothing written" "" "$(find "$KOTO_STORE/context/$DST" -type f 2> /dev/null)"

echo "== on a koto without session flush =="
big_record
: > "$KOTO_STORE/calls"; : > "$KOTO_STORE/wcalls"
wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "the carry succeeds" 0 $?
eq "  ... asking koto once whether it has session flush, and never flushing" "session flush --help" \
    "$(grep '^session flush' "$KOTO_STORE/calls")"
eq "  ... with no call carrying KOTO_WRITE_WINDOW" 0 "$(grep -vc '^W=- ' "$KOTO_STORE/wcalls")"
eq "  ... and every key copied" "" "$(same_bytes)"
grep -v '^session flush --help$' "$KOTO_STORE/calls" | shape /dev/stdin > "$T/plain.calls"

echo "== on a koto with session flush, the writes in one window =="
big_record
: > "$KOTO_STORE/calls"; : > "$KOTO_STORE/wcalls"
WK_FLUSH=1 wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "the carry succeeds" 0 $?
eq "  ... the new run holds every key the source holds" "$(keys_of "$SRC")" "$(keys_of "$DST")"
eq "  ... each with the source's bytes" "" "$(same_bytes)"
eq "  ... and record/meta with the source's written time" "$(jq -r .written "$KOTO_STORE/context/$SRC/record/meta")" \
    "$(jq -r .written "$KOTO_STORE/context/$DST/record/meta")"
eq "  ... and a standing_used from the entry naming s7" 7 "$(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
W="$KOTO_STORE/wcalls"
eq "  ... every add of a key into the new run carries KOTO_WRITE_WINDOW set to it" "$N" \
    "$(grep -c "^W=$DST context add $DST " "$W")"
eq "  ... and no other call carries it" 0 "$(grep -v '^W=- ' "$W" | grep -vc "^W=$DST context add $DST ")"
eq "  ... record/meta's add carries none" 1 "$(grep -c "^W=- context add $DST record/meta " "$W")"
eq "  ... one flush of the new run" 1 "$(grep -c "^W=- session flush $DST\$" "$W")"
eq "  ... and no other flush but the one --help probe" 2 "$(grep -c '^W=- session flush' "$W")"
# The order: the probe, then only the window's adds, then the flush, then
# record/meta. A call on the new run between them would push the window early.
FIRST=$(grep -n "^W=$DST " "$W" | head -1 | cut -d: -f1)
LAST=$(grep -n "^W=$DST " "$W" | tail -1 | cut -d: -f1)
FLUSH=$(grep -n "^W=- session flush $DST\$" "$W" | cut -d: -f1)
META=$(grep -n "^W=- context add $DST record/meta " "$W" | cut -d: -f1)
eq "  ... the adds one run of calls, nothing else between them" "$N" "$((LAST - FIRST + 1))"
eq "  ... the flush right after the last add" "$((LAST + 1))" "$FLUSH"
eq "  ... and record/meta after the flush" 1 "$([ "$META" -gt "$FLUSH" ] && echo 1)"
grep -n '^W=- session flush --help$' "$W" | cut -d: -f1 > "$T/probe"
eq "  ... the probe before the first add" 1 "$([ "$(cat "$T/probe")" -lt "$FIRST" ] && echo 1)"
grep -v '^session flush' "$KOTO_STORE/calls" | shape /dev/stdin > "$T/window.calls"
eq "  ... and otherwise the calls a koto without session flush gets" "" "$(diff "$T/plain.calls" "$T/window.calls")"

echo "== every key is checked before any is written =="
refused() { # refused <what> <want-exit> <stderr-pattern>
    carry "$SRC" "$DST" > /dev/null 2>"$T/err"
    eq "$1 ($2)" "$2" $?
    grep -q "$3" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
    eq "  ... writing nothing into the new run" 0 "$(held)"
    eq "  ... not even record/meta" 1 "$([ ! -e "$KOTO_STORE/context/$DST/record/meta" ] && echo 1)"
}
big_record
mkdir -p "$KOTO_STORE/context/$SRC/legs/zz"
printf '{"leg": ' > "$KOTO_STORE/context/$SRC/legs/zz/last"
refused "a last legs/ key that isn't JSON is refused" 65 "legs/zz/last isn't JSON"
big_record
printf 'https://example.com/acme/widgets/issues/1#issuecomment-1' > "$KOTO_STORE/context/$SRC/record/posted/000999"
refused "a last record/posted value that isn't a comment URL is refused" 65 "record/posted/000999 isn't a comment URL"
big_record
mkdir -p "$KOTO_STORE/context/$SRC/legs/zz"
printf '{}' > "$KOTO_STORE/context/$SRC/legs/zz/bad name"
refused "a last key with a malformed name is refused" 65 "holds a key named legs/zz/bad name"
big_record
printf '{}' > "$KOTO_STORE/context/$SRC/record/notes"
refused "a record/ key that isn't one of the store's is refused" 65 "record/notes, not one of the session store's"
big_record
chmod 000 "$KOTO_STORE/context/$SRC/legs/req-$LEGS/work-on/result.json"
refused "a key that can't be read fails the carry" 2 "cannot read legs/req-$LEGS/work-on/result.json"
chmod 600 "$KOTO_STORE/context/$SRC/legs/req-$LEGS/work-on/result.json"

echo "== what counts as JSON, and which key is named (shirabe#3022) =="
# One jq reads the values planted here, so the cases are the ones that reading
# files as a single stream could get wrong, and which of two faults is named. A
# small record: 12 entries, 2 posted, 3 legs/ keys.
small_record() { ENTRIES=12 POSTED=2 LEGS=3 big_record; }
# plant <key> <printf format>: write a value into the source run.
plant() {
    mkdir -p "$(dirname "$KOTO_STORE/context/$SRC/$1")"
    # shellcheck disable=SC2059
    printf "$2" > "$KOTO_STORE/context/$SRC/$1"
}
small_record; plant record/archive/000001 '{"n": '
refused "a value cut short in the first key read is refused" 65 "refused: record/archive/000001 isn't JSON"
small_record; plant record/entries/000006 '{"n": '
refused "  ... in a middle key" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant legs/zz/last '{"n": '
refused "  ... in the last key" 65 "refused: legs/zz/last isn't JSON"
for v in '' null false '{} null' 'tru'; do
    small_record; plant record/entries/000006 "$v"
    refused "a value of [$v] is refused" 65 "refused: record/entries/000006 isn't JSON"
done
small_record; plant legs/zz/last ''
refused "an empty last value is refused" 65 "refused: legs/zz/last isn't JSON"
small_record; plant record/entries/000006 '[1,'; plant record/entries/000007 '2]'
refused "a value split over two keys is refused at the first of them" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant record/entries/000006 '[1,'; plant record/entries/000007 ',2]'
refused "  ... split so that a string between them would complete it" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant record/entries/000006 '"a'; plant record/entries/000007 'b"'
refused "  ... split inside a string" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant record/entries/000006 '{'; plant record/entries/000009 'null'
refused "of two values that aren't JSON the first is named" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant record/entries/000006 '{'; plant 'legs/zz/bad name' '{}'
refused "a value that isn't JSON is named before a later key's malformed name" 65 "refused: record/entries/000006 isn't JSON"
small_record; plant record/entries/000006 '{'; chmod 000 "$KOTO_STORE/context/$SRC/legs/req-1/work-on/result.json"
refused "  ... and before a later key that can't be read" 65 "refused: record/entries/000006 isn't JSON"
chmod 600 "$KOTO_STORE/context/$SRC/legs/req-1/work-on/result.json"
small_record; plant record/posted/000001 'no URL'; plant legs/zz/last '{'
refused "a posted value that isn't a comment URL is named before a later value that isn't JSON" 65 "refused: record/posted/000001 isn't a comment URL"
# The ones that pass: `jq -e .` judges a file by its last value, and skips a
# byte order mark at its start.
small_record
plant record/entries/000004 '1'; plant record/entries/000005 '2'
plant record/entries/000006 'null {"n":6,"text":"s31 (answer): x"}\n{"n":6,"text":"s8 (answer): y"}'
plant record/entries/000007 '\357\273\277{"n":7,"text":"s29 (answer): z"}'
plant record/entries/000008 '{"n":8,"text":"after s97 (answer)"}'
plant record/archive/000001 '{"text":"s98 is no entry"}'
plant legs/zz/last '{"text":"s99 is no entry"}'
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "several values in one key, the last not null, and a byte order mark are carried" 0 $?
eq "  ... each with the source's bytes" "" "$(same_bytes)"
eq "  ... and standing_used the highest id an entry's text starts with, no archive or legs/ key's" 31 \
    "$(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"
rm -rf "$KOTO_STORE/context/$DST"; plant record/entries/000006 '{}'
carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "  ... the entry with the byte order mark counted" "0 29" "$? $(jq -r .standing_used "$KOTO_STORE/context/$DST/record/meta")"

echo "== a carry starts jq a fixed number of times (shirabe#3022) =="
# A jq in front of the real one that logs each start, and calls the real one by
# its full path. With JQ_CHECK_EXIT set, the carry's check of the values stops
# after its first marker with that status instead.
REAL_JQ=$(command -v jq)
mkdir -p "$T/cjq"
cat > "$T/cjq/jq" <<EOF
#!/bin/bash
printf 'x\n' >> "$T/jq-starts"
if [ -n "\${JQ_CHECK_EXIT:-}" ]; then
    case "\$*" in *'label \$done'*) echo 'at 1'; exit "\$JQ_CHECK_EXIT" ;; esac
fi
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$T/cjq/jq"
jq_starts() { # jq_starts: how often one carry starts jq
    : > "$T/jq-starts"
    ( PATH="$T/cjq:$PATH"; carry "$SRC" "$DST" ) > /dev/null 2>"$T/err" || { echo "exit $?"; return; }
    wc -l < "$T/jq-starts" | tr -d ' '
}
small_record; plant record/archive/000001 '{}'; FEW=$(jq_starts)
ENTRIES=60 POSTED=9 LEGS=20 big_record
for i in 1 2 3 4 5; do plant "record/archive/00000$i" '{}'; done
MANY=$(jq_starts)
eq "the count reads jq's starts" 1 "$([ "$FEW" -gt 0 ] 2>/dev/null && echo 1)"
eq "a carry of 60 entries, 9 posted, 5 archive and 20 legs/ keys starts jq as often as one of 12, 2, 1 and 3" "$FEW" "$MANY"
# 2 is jq failing to write its output, 137 jq killed: neither is a bad value.
for v in 2 137; do
    small_record
    PATH="$T/cjq:$PATH" JQ_CHECK_EXIT=$v refused "a check whose jq ends with $v names no key" 2 "cannot check session $SRC's values"
done

echo "== a write that fails part way =="
big_record
KOTO_FAIL_ADD=legs/req-1/work-on/result.json carry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a failed add stops the carry (11)" 11 $?
grep -q "failed at legs/req-1/work-on/result.json" "$T/err" && ok "  ... naming the key" || bad "  ... naming the key" "$(cat "$T/err")"
eq "  ... leaving the new run without record/meta, so the next start carries again" 1 \
    "$([ ! -e "$KOTO_STORE/context/$DST/record/meta" ] && echo 1)"
big_record
: > "$KOTO_STORE/wcalls"
WK_FLUSH=1 KOTO_FAIL_ADD=legs/req-1/work-on/result.json wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a failed add inside the window stops the carry (11)" 11 $?
grep -q "failed at legs/req-1/work-on/result.json" "$T/err" && ok "  ... naming the key" || bad "  ... naming the key" "$(cat "$T/err")"
eq "  ... flushing nothing" 0 "$(grep -c "^W=- session flush $DST\$" "$KOTO_STORE/wcalls")"
eq "  ... and leaving the new run without record/meta" 1 "$([ ! -e "$KOTO_STORE/context/$DST/record/meta" ] && echo 1)"
big_record
: > "$KOTO_STORE/wcalls"
WK_FLUSH=1 WK_FAIL_FLUSH=1 wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a failed flush stops the carry (11)" 11 $?
grep -q "failed closing its write window: .*flush of session $DST failed: the bucket could not be reached" "$T/err" \
    && ok "  ... with koto's message" || bad "  ... with koto's message" "$(cat "$T/err")"
eq "  ... writing no record/meta after it" 0 "$(grep -c "context add $DST record/meta " "$KOTO_STORE/wcalls")"
eq "  ... so the new run holds no record and the next start carries again" 1 \
    "$([ ! -e "$KOTO_STORE/context/$DST/record/meta" ] && echo 1)"
# A failed push leaves koto's batch open and the adds in the new run's local
# copy, so the flush alone is tried again, a bounded number of times
# (shirabe#1955): four tries in all, the first and three retries.
eq "  ... after four tries of the flush, the first and three retries" 4 \
    "$(grep -c "^W=- session flush $DST\$" "$KOTO_STORE/wcalls")"
eq "  ... and not one add again" "$N" "$(grep -c "^W=$DST context add $DST " "$KOTO_STORE/wcalls")"
big_record
: > "$KOTO_STORE/wcalls"; rm -f "$KOTO_STORE/flush-fails"
WK_FLUSH=1 WK_FAIL_FLUSH_TIMES=2 wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
RC=$?
[ "$RC" -eq 0 ] && ok "a flush whose push fails twice on the bucket and then clears lands the carry" \
    || bad "a flush whose push fails twice on the bucket and then clears lands the carry" "exit $RC: $(cat "$T/err")"
eq "  ... flushing the new run three times" 3 "$(grep -c "^W=- session flush $DST\$" "$KOTO_STORE/wcalls")"
eq "  ... adding each key once" "$N" "$(grep -c "^W=$DST context add $DST " "$KOTO_STORE/wcalls")"
eq "  ... every key copied" "" "$(same_bytes)"
eq "  ... and record/meta written after it, with the source's written time" \
    "$(jq -r .written "$KOTO_STORE/context/$SRC/record/meta")" \
    "$(jq -r .written "$KOTO_STORE/context/$DST/record/meta" 2>/dev/null)"
big_record
: > "$KOTO_STORE/wcalls"; rm -f "$KOTO_STORE/flush-fails"
WK_FLUSH=1 WK_CONFLICT_FLUSH=1 wcarry "$SRC" "$DST" > /dev/null 2>"$T/err"
eq "a flush refused as a session conflict stops the carry (11)" 11 $?
grep -q "failed closing its write window: session conflict:" "$T/err" \
    && ok "  ... with koto's message" || bad "  ... with koto's message" "$(cat "$T/err")"
eq "  ... trying the flush once: a conflict needs koto session resolve, not a retry" 1 \
    "$(grep -c "^W=- session flush $DST\$" "$KOTO_STORE/wcalls")"
eq "  ... and leaving the new run without record/meta" 1 "$([ ! -e "$KOTO_STORE/context/$DST/record/meta" ] && echo 1)"

echo "== a role change written before the find, right after a carry lands =="
# The opener's carry: core_carry copies the record into a new run whose find
# hasn't run, and the change goes in through the before-find path.
RSRC=coordinate-roadmap-lanes-20260926T070000Z
RDST=coordinate-roadmap-lanes-20260926T080000Z
db_init
rm -rf "$KOTO_STORE/context/$RSRC" "$KOTO_STORE/context/$RDST"
seed_session "$RSRC" "$(record_json roadmap lanes | jq -c '.run = [{key: "role", value: "director", set_by: "the human", set: "2026-09-26T07:00Z"},
    {key: "reports-to", value: "the human", set_by: "the human", set: "2026-09-26T07:00Z"}]')"
log_new "$RDST" "$(roadmap_vars lanes)"
( PROG=carry SCOPE=roadmap NAME=lanes
  . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
  core_carry "$RSRC" "$RDST" ) > /dev/null 2>"$T/err"
eq "the carry lands in the new run" 0 $?
bash "$HERE/coord-log.sh" run-facts --session "$RDST" > /dev/null 2>&1
eq "  ... whose find hasn't run: no found record" 1 $?
rrole() { koto context get "$RDST" record/run | jq -r '[.[] | select(.key == "role")] | if length == 0 then "none" else (.[0] | "\(.value)|\(.set_by)") end'; }
RSNAP=$(session_snapshot "$RDST")
bash "$HERE/state-stored-set.sh" --session "$RDST" --run role manager --by lane-lead >/dev/null 2>"$T/err"
eq "a plain --run role there is refused: it keeps the found-record rule (10)" 10 $?
eq "  ... writing nothing" "$RSNAP" "$(session_snapshot "$RDST")"
BEFORE=$(date -u +%Y-%m-%dT%H:%MZ)
bash "$HERE/state-stored-set.sh" --session "$RDST" --run role manager --by lane-lead --intervention dispatcher >/dev/null 2>"$T/err"
eq "--run role --intervention writes there before the find" "0 manager|lane-lead" "$? $(rrole)"
AFTER=$(date -u +%Y-%m-%dT%H:%MZ)
RSET=$(koto context get "$RDST" record/run | jq -r '.[] | select(.key == "role") | .set')
[[ ! $RSET < $BEFORE ]] && [[ ! $RSET > $AFTER ]] && ok "  ... its Set the write's time" || bad "  ... its Set the write's time" "$BEFORE <= $RSET <= $AFTER"
eq "  ... the other Run rows as the carry brought them" "reports-to:the human" \
    "$(koto context get "$RDST" record/run | jq -r '[.[] | select(.key != "role") | "\(.key):\(.value)"] | join(" ")')"
eq "  ... and its entry names the old role, the new one and the source" \
    "run|Run role changed from director to manager by lane-lead, an intervention from above; source: dispatcher." \
    "$(RS_SESSION=$RDST bash "$HERE/state-entry.sh" --scope roadmap --name lanes --repo "$REPO" --list | jq -r '.[-1] | "\(.kind)|\(.text)"')"
eq "  ... the source run left as it was" "director" "$(koto context get "$RSRC" record/run | jq -r '.[] | select(.key == "role") | .value')"

echo "== a carry takes the authority entries along =="
# record/authority.jsonl is a record key: core_carry copies it as it found it,
# byte for byte, while coord/authority_read.json, a context key, stays behind.
ASRC=coordinate-roadmap-grants-20260926T070000Z
ADST=coordinate-roadmap-grants-20260926T080000Z
rm -rf "$KOTO_STORE/context/$ASRC" "$KOTO_STORE/context/$ADST"
seed_session "$ASRC" "$(record_json roadmap grants)"
printf '%s\n' '{"read_at":"2026-09-26T07:00:00Z","kind":"start","authority":"merge-pr","since":"2026-09-26T06:00:00Z"}' \
    '{"read_at":"2026-09-26T07:00:00Z","kind":"start","level":"autonomous"}' | koto context add "$ASRC" record/authority.jsonl
echo '{"latest":{"read_at":"2026-09-26T07:00:00Z","lookup":"answered","state":"bound"}}' | koto context add "$ASRC" coord/authority_read.json
log_new "$ADST" "$(roadmap_vars grants)"
( PROG=carry SCOPE=roadmap NAME=grants
  . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
  core_carry "$ASRC" "$ADST" ) > /dev/null 2>"$T/err"
eq "a carry of a run holding authority entries lands" 0 $?
cmp -s "$KOTO_STORE/context/$ASRC/record/authority.jsonl" "$KOTO_STORE/context/$ADST/record/authority.jsonl" \
    && ok "  ... with record/authority.jsonl copied as it was" || bad "  ... with record/authority.jsonl copied as it was" "$(cat "$T/err")"
eq "  ... and the baseline, a context key, left behind" 1 "$([ ! -e "$KOTO_STORE/context/$ADST/coord/authority_read.json" ] && echo 1)"

echo "== a carry takes along what an earlier takeover set aside =="
rm -rf "$KOTO_STORE/context/$ASRC" "$KOTO_STORE/context/$ADST"
seed_session "$ASRC" "$(record_json roadmap grants)"
echo '[{"key":"record/holdings","name":"feat-b","value":{"unit":"Feature 9"}}]' | koto context add "$ASRC" coord/set-aside.json
log_new "$ADST" "$(roadmap_vars grants)"
( PROG=carry SCOPE=roadmap NAME=grants
  . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; RS_RETRY_PAUSE=0
  core_carry "$ASRC" "$ADST" ) > /dev/null 2>"$T/err"
eq "a carry of a run with a row still set aside lands" 0 $?
eq "  ... and the new run has the row to settle" "Feature 9" "$(koto context get "$ADST" coord/set-aside.json 2> /dev/null | jq -r '.[0].value.unit')"

echo "== state-open.sh --carry --role =="
# A discipline rotation that carries its predecessor: P, an ended rotation
# holding the given Run rows, and S, the next rotation, its find sealed
# `predecessor P`. Each case is its own discipline, so S is its scope's one
# live run.
TODAY=$(date -u +%Y-%m-%d)
dsealed() {
    log_to "$1" start_posture record_find 2026-09-26T08:01:00.000Z
    log_capture "$1" RECORD_FIND "$(bash "$HERE/coord-log.sh" seal --session "$1" --state record_find --token "$2")" 2026-09-26T08:01:00.000Z
}
# pred_rotation <discipline> <run-rows-json>: P for <discipline>, ended, its
# record holding <run-rows-json> as its Run section ([] for none). Sets P and S.
pred_rotation() {
    P=coordinate-discipline-$1-20261001T100000Z S=coordinate-discipline-$1-20261008T100000Z
    log_new "$P" "$(discipline_vars "$1")"; dsealed "$P" found
    record_json discipline "$1" | jq -c --argjson r "$2" '. + {written: "2026-10-01T10:00:00Z"} | if $r == [] then . else .run = $r end' > "$T/pred.json"
    session_keys "$P" "$T/pred.json"
    jq -nc '{start: "2026-10-01", end: "2026-10-07", host_repo: "acme/widgets", predecessor: null}' | koto context add "$P" record/rotation
    touch "$KOTO_STORE/sessions/$P/.terminal"
    log_new "$S" "$(discipline_vars "$1")"; dsealed "$S" "predecessor $P"
}
srole() { koto context get "$S" record/run | jq -r '[.[] | select(.key == "role")] | if length == 0 then "none" else (.[0] | "\(.value)|\(.set_by)") end'; }
sentries() { bash "$HERE/state-entry.sh" --session "$S" --list; }
MGR='[{"key": "role", "value": "manager", "set_by": "the human", "set": "2026-10-01T10:00Z"}]'
db_init

pred_rotation roleless '[]'
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director 2>"$T/err"); rc=$?
eq "--carry --role director on a role-less copy carries" "0 carried=$P" "$rc $(printf '%s\n' "$OUT" | grep '^carried=')"
eq "  ... adding the row, set by the start's --role" "director|start --role" "$(srole)"
eq "  ... in the seed: no role entry" 0 "$(sentries | jq '[.[] | select(.text | startswith("Run role"))] | length')"

pred_rotation keeps "$MGR"
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director 2>"$T/err"); rc=$?
eq "--carry --role director on a copy holding manager carries" "0 carried=$P" "$rc $(printf '%s\n' "$OUT" | grep '^carried=')"
eq "  ... and the copy keeps manager" "manager|the human" "$(srole)"
SNAP=$(session_snapshot "$S")
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director 2>"$T/err"); rc=$?
eq "  ... run again it reads as carried, changing no key" "0 carried=$P $SNAP" "$rc $(printf '%s\n' "$OUT" | grep '^carried=') $(session_snapshot "$S")"

pred_rotation change "$MGR"
BEFORE=$(date -u +%Y-%m-%dT%H:%MZ)
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director --role-change-by "the human" --role-change-source person 2>"$T/err"); rc=$?
AFTER=$(date -u +%Y-%m-%dT%H:%MZ)
eq "--carry --role director with the change flags on a copy holding manager carries" "0 carried=$P" "$rc $(printf '%s\n' "$OUT" | grep '^carried=')"
eq "  ... replacing the row, set by who intervened" "director|the human" "$(srole)"
CSET=$(koto context get "$S" record/run | jq -r '.[] | select(.key == "role") | .set')
[[ ! $CSET < $BEFORE ]] && [[ ! $CSET > $AFTER ]] && ok "  ... at the write's time" || bad "  ... at the write's time" "$BEFORE <= $CSET <= $AFTER"
eq "  ... with the intervention write's entry" \
    "Run role changed from manager to director by the human, an intervention from above; source: person." \
    "$(sentries | jq -r '[.[] | select(.text | startswith("Run role"))] | last | .text')"
eq "  ... and the predecessor still holding manager" manager "$(koto context get "$P" record/run | jq -r '.[0].value')"

pred_rotation oneflag "$MGR"
bash "$HERE/state-open.sh" --session "$S" --carry --role director --role-change-by "the human" >/dev/null 2>"$T/err"
eq "--carry with --role-change-by alone is a usage error" 64 $?
bash "$HERE/state-open.sh" --session "$S" --carry --role director --role-change-source person >/dev/null 2>"$T/err"
eq "  ... and with --role-change-source alone" 64 $?
eq "  ... neither carrying anything" none "$(session_snapshot "$S")"

# A carry that landed without the change, then run again with it (a run cut
# short before the change was written): the re-run writes the change before it
# reads as carried.
pred_rotation landed "$MGR"
bash "$HERE/state-open.sh" --session "$S" --carry --role manager >/dev/null 2>"$T/err"
eq "a carry lands holding manager" "0 manager|the human" "$? $(srole)"
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director --role-change-by lane-lead --role-change-source dispatcher 2>"$T/err"); rc=$?
eq "  ... run again with the change flags it reads as carried" "0 carried=$P" "$rc $(printf '%s\n' "$OUT" | grep '^carried=')"
eq "  ... having written the change" "director|lane-lead" "$(srole)"
eq "  ... through the intervention write" \
    "Run role changed from manager to director by lane-lead, an intervention from above; source: dispatcher." \
    "$(sentries | jq -r '[.[] | select(.text | startswith("Run role"))] | last | .text')"
N=$(sentries | jq length); SNAP=$(session_snapshot "$S")
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role director --role-change-by lane-lead --role-change-source dispatcher 2>"$T/err"); rc=$?
eq "  ... and a third run writes nothing more" "0 carried=$P $SNAP $N" \
    "$rc $(printf '%s\n' "$OUT" | grep '^carried=') $(session_snapshot "$S") $(sentries | jq length)"

pred_rotation lateroll '[]'
bash "$HERE/state-open.sh" --session "$S" --carry >/dev/null 2>"$T/err"
eq "a role-less carry lands with no --role and no row" "0 none" "$? $(srole)"
OUT=$(bash "$HERE/state-open.sh" --session "$S" --carry --role manager 2>"$T/err"); rc=$?
eq "  ... run again with --role it reads as carried" "0 carried=$P" "$rc $(printf '%s\n' "$OUT" | grep '^carried=')"
eq "  ... having written the row, set by the start's --role" "manager|start --role" "$(srole)"
grep -Eq '^(pr create|pr ready|api --method (POST|DELETE|PUT))' "$GH_DB.calls" && bad "no role write reached GitHub" "$(cat "$GH_DB.calls")" || ok "no role write reached GitHub"

echo "== a fenced record is made readable: core_fit_carried =="
# What koto's fence copied as it was, with none of core_carry's checks.
FIT=coordinate-roadmap-fit-20260926T090000Z
fit() { # the opener's call; its output in $T/fit.out
    ( PROG=fit SCOPE=roadmap NAME=fit SESSION=$FIT SKIP_CHECKS=0 REPO=$REPO
      . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; . "$HERE/state-write-core.sh"; . "$HERE/dispatch-common.sh"; RS_RETRY_PAUSE=0
      core_fit_carried "$FIT" ) > "$T/fit.out" 2> "$T/err"
}
fkey() { printf '%s' "$2" | koto context add "$FIT" "$1" > /dev/null; }
fget() { koto context get "$FIT" "$1"; }
freads() { RS_SESSION=$FIT bash "$HERE/state-read.sh" --session "$FIT" --record > /dev/null 2>&1; echo $?; }
fnames() { tr ',' '\n' < "$T/fit.out" | sort | tr '\n' ' ' | sed 's/^ *//; s/ *$//'; }
fseed() {
    rm -rf "$KOTO_STORE/context/$FIT"
    seed_session "$FIT" "$(record_json roadmap fit | jq -c --argjson a "$(holding feat-a)" --argjson b "$(holding feat-b '{"unit":"Feature 3"}')" \
        '.holdings = [$a, $b] | .run = [{key: "role", value: "manager", set_by: "the human", set: "2026-09-26T07:00Z"}]')"
    found_session "$FIT" "$(roadmap_vars fit)"
    fkey legs/req-1/work-on '{"request":"req-1","leg":"work-on","topic":"feat-a","state":"open"}'
    fkey legs/req-0/work-on '{"request":"req-0","worker":"feat-a"}'
    fkey record/entries/000001 '{"n":1,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"a note"}'
}
fseed; fkey record/authority.jsonl '{"read_at":"2026-09-26T07:00:00Z","kind":"start","authority":"merge"}'; SNAP=$(session_snapshot "$FIT")
fit; eq "a record that reads: nothing is set aside" "0 " "$? $(cat "$T/fit.out")"
eq "  ... and no key changes" "$SNAP" "$(session_snapshot "$FIT")"

fseed
fkey record/holdings "$(fget record/holdings | jq -c '.[1].lane = "plugins"')"
fkey record/deferrals '{"not":"a list"}'
fkey record/notes '"later"'
fkey legs/req-2/work-on '{"request":"another","leg":"work-on"}'
fkey wait_target '[]'; fkey leg_consumed 'x'
fkey record/meta "$(fget record/meta | jq -c '.pending = true')"
A_ROW=$(fget record/holdings | jq -cS '.[0]')
fit; eq "a record of another shape is fitted" 0 $?
[ -s "$T/err" ] && cat "$T/err"
eq "  ... naming everything it set aside" "deferrals:all holdings:feat-b legs/req-2/work-on:all meta:pending notes:all wait_target:all" "$(fnames)"
eq "  ... each value kept whole" '"plugins" {"not":"a list"} "later" "another" []' \
    "$(fget coord/set-aside.json | jq -r '(map({(.name + " " + .key): .value}) | add) as $v
        | [$v["feat-b record/holdings"].lane, $v["all record/deferrals"], $v["all record/notes"], $v["all legs/req-2/work-on"].request, $v["all wait_target"]] | map(tojson) | join(" ")')"
eq "  ... the row that reads left as it was" "[$A_ROW]" "$(fget record/holdings | jq -cS .)"
eq "  ... the keys that don't read gone, the rest kept" "legs/req-0/work-on legs/req-1/work-on " \
    "$(for k in record/deferrals record/notes legs/req-0/work-on legs/req-1/work-on legs/req-2/work-on wait_target leg_consumed; do koto context exists "$FIT" "$k" && printf '%s ' "$k"; done)"
eq "  ... the cut-short write marked over" false "$(fget record/meta | jq -r .pending)"
eq "  ... and the record reads" 0 "$(freads)"
SNAP=$(session_snapshot "$FIT"); WAS=$(fnames)
fit; eq "run again it changes nothing, and says the same" "0 $WAS $SNAP" "$? $(fnames) $(session_snapshot "$FIT")"

# The predecessor's parent's words are dropped, not set aside, in a record
# that otherwise reads and beside a row that doesn't.
fseed; fkey record/standing "$(jq -nc "$WORDS")"; fkey record/meta "$(fget record/meta | jq -c 'del(.standing_used)')"
fit; eq "a fenced record's parent-word rows are dropped, nothing set aside for them" "0 s8 0" \
    "$? $(fget record/standing | jq -r '[.[].standing] | join(" ")') $(fnames | grep -c standing)"
eq "  ... their ids stay spent" 10 "$(fget record/meta | jq -r .standing_used)"
eq "  ... and the record reads" 0 "$(freads)"
fseed; fkey record/standing "$(jq -nc "$WORDS")"; fkey record/meta "$(fget record/meta | jq -c '.standing_used = 10')"
fit; eq "  ... the same when nothing else needs fitting" "0  s8" "$? $(cat "$T/fit.out") $(fget record/standing | jq -r '[.[].standing] | join(" ")')"
SNAP=$(session_snapshot "$FIT")
fit; eq "  ... and run again it changes nothing" "0 $SNAP" "$? $(session_snapshot "$FIT")"
fseed; fkey record/standing "$(jq -nc "$WORDS | .[0].lane = \"plugins\"")"
fit; eq "  ... a row that doesn't read is set aside, the parent-word rows still dropped" "0 standing:s8 []" \
    "$? $(cat "$T/fit.out") $(fget record/standing)"

# A missing key reads as it does everywhere: a section with no rows.
fseed; koto context remove "$FIT" record/holdings > /dev/null; koto context remove "$FIT" record/run > /dev/null
fit; eq "missing sections set nothing aside, and the record reads" "0  0" "$? $(cat "$T/fit.out") $(freads)"
# Every decision id stays spent when the section can't be read.
fseed; fkey record/decisions '{"next":7,"entries":[{"decision":"9","ballot":"x"}],"later":1}'
fit; eq "a decisions section of another shape keeps its next id above every one named" "0 10 []" "$? $(fget record/decisions | jq -rc '"\(.next) \(.entries)"')"
case ",$(cat "$T/fit.out")," in *,decisions:9,*) ok "  ... naming the entry" ;; *) bad "  ... naming the entry" "$(cat "$T/fit.out")" ;; esac
# Cut short between the aside key and the record: the next call finishes it.
fseed; fkey record/holdings "$(fget record/holdings | jq -c '.[1].lane = "plugins"')"; WAS=$(fget record/holdings)
fit; fkey record/holdings "$WAS"; fit
eq "a call cut short after the first write is finished by the next, nothing doubled" "0 holdings:feat-b 1" "$? $(cat "$T/fit.out") $(fget coord/set-aside.json | jq length)"
# What an earlier takeover set aside stays until it is settled, and each item
# has a name of its own.
fseed; fkey coord/set-aside.json '[{"key":"record/holdings","name":"feat-b","value":{"unit":"Feature 9"}},{"key":"record/notes","name":"all","value":"earlier"}]'
fkey record/holdings "$(fget record/holdings | jq -c '.[1].lane = "plugins"')"
fit; eq "items set aside before are kept beside the new one, each named apart" "0 holdings:feat-b holdings:feat-b-2 notes:all" "$? $(fnames)"
eq "  ... with their own values" "Feature 9 plugins earlier" \
    "$(fget coord/set-aside.json | jq -r '[(.[] | select(.name == "feat-b") | .value.unit), (.[] | select(.name == "feat-b-2") | .value.lane), (.[] | select(.name == "all") | .value)] | join(" ")')"
SNAP=$(session_snapshot "$FIT"); WAS=$(fnames)
fit; eq "  ... and again, the same" "0 $WAS $SNAP" "$? $(fnames) $(session_snapshot "$FIT")"
fseed; fkey coord/set-aside.json '{"not":"a list"}'
fit; eq "a set-aside key of another shape is an item itself" '0 coord/set-aside.json:all {"not":"a list"}' "$? $(fnames) $(fget coord/set-aside.json | jq -c '.[0].value')"

echo "== an item is settled: set-aside.sh =="
aside() { bash "$HERE/set-aside.sh" --session "$FIT" --scope roadmap --name fit --repo "$REPO" --skip-session-checks "$@" 2> "$T/err"; }
fseed; fkey coord/set-aside.json '[{"key":"record/holdings","name":"feat-b","value":{"unit":"Feature 9"}},{"key":"record/notes","name":"all","value":"earlier"}]'
eq "with no --settle it lists them" 'item=holdings:feat-b value={"unit":"Feature 9"}|item=notes:all value="earlier"|left=2|' "$(aside | tr '\n' '|')"
SNAP=$(session_snapshot "$FIT")
OUT=$(aside --settle holdings:other); eq "a name nothing has is refused, saying what is there" "65  1 $SNAP" "$? $OUT $(grep -c 'holdings:feat-b, notes:all' "$T/err") $(session_snapshot "$FIT")"
OUT=$(aside --settle holdings:feat-b); eq "one is dropped, the other left" '0 settled=holdings:feat-b value={"unit":"Feature 9"}|left=1| notes:all' "$? $(tr '\n' '|' <<< "$OUT") $(fit; fnames)"
OUT=$(aside --settle notes:all); eq "the last one settled removes the key" "0 1" "$? $(koto context exists "$FIT" coord/set-aside.json; echo $?)"
eq "with nothing set aside it says so" "left=0" "$(aside)"
KOTO_READ_FAIL=$FIT aside > /dev/null; eq "a failed read is no empty list" 2 $?
bash "$HERE/set-aside.sh" --session "$FIT" --settle > /dev/null 2>&1; eq "--settle needs a name" 64 $?

echo "== the flush's retry follows koto's code, not its message =="
# core_flush_window decides by the `code` of the object koto prints; the
# message text is only read from a koto that prints no code. FK_OUT is what
# the stand-in flush prints (exit 3), each call counted in $T/fk-calls.
mkdir -p "$T/fk"
cat > "$T/fk/koto" <<'EOF'
#!/usr/bin/env bash
echo x >> "$FK_CALLS"
printf '%s\n' "$FK_OUT"
exit 3
EOF
chmod +x "$T/fk/koto"
flush_tries() { # flush_tries <koto output>: how many flushes core_flush_window made
    rm -f "$T/fk-calls"
    ( PROG=carry; KOTO_BIN="$T/fk/koto"; FK_CALLS="$T/fk-calls"; FK_OUT=$1; export FK_CALLS FK_OUT
      . "$HERE/state-common.sh"; . "$HERE/state-write-core.sh"; CORE_FLUSH_PAUSES="0 0 0"
      core_flush_window "$DST" "$T/fk-err" ) > /dev/null 2>&1
    wc -l < "$T/fk-calls" | tr -d ' '
}
eq "push_owed (unreachable) is tried four times" 4 \
    "$(flush_tries '{"error":"x","code":"push_owed","reason":"unreachable","applied":true}')"
eq "  ... whatever its message says, a session conflict's text included" 4 \
    "$(flush_tries '{"error":"session conflict: local version 3","code":"push_owed","reason":"unreachable"}')"
eq "  ... and session_lookup_failed too" 4 \
    "$(flush_tries '{"error":"x","code":"session_lookup_failed","reason":"unreachable"}')"
eq "push_owed with rejected credentials is tried once" 1 \
    "$(flush_tries '{"error":"x","code":"push_owed","reason":"credentials_rejected"}')"
eq "session_conflict is tried once, with a message that reads like an unreachable bucket" 1 \
    "$(flush_tries '{"error":"the bucket could not be reached","code":"session_conflict"}')"
eq "store_mismatch is tried once" 1 "$(flush_tries '{"error":"x","code":"store_mismatch"}')"
eq "a koto that prints no code: a conflict's text is tried once" 1 \
    "$(flush_tries 'session conflict: local version 3 (machine a), remote version 4 (machine b)')"
eq "  ... and an unreachable bucket's text four times" 4 \
    "$(flush_tries '{"error":"flush failed: the bucket could not be reached"}')"

echo "== a stop on a failed flush names koto's code and what it owes =="
printf 'warning: something on stderr\n%s\n' \
    '{"error":"the push did not reach the bucket","code":"push_owed","reason":"unreachable","applied":true,"owed":[{"object":"state_log"},{"object":"context","key":"record/run"},{"object":"version_record"}],"push_command":"koto session flush s"}' \
    > "$T/why"
eq "core_koto_why leads with the code, then the owed list, then koto's error" \
    "code push_owed; owed: state_log, context record/run, version_record; the push did not reach the bucket" \
    "$( PROG=carry; . "$HERE/state-common.sh"; . "$HERE/state-write-core.sh"; core_koto_why "$T/why")"
printf 'session conflict: local version 3\n' > "$T/why"
eq "  ... and a koto with no code is quoted as it printed" "session conflict: local version 3" \
    "$( PROG=carry; . "$HERE/state-common.sh"; . "$HERE/state-write-core.sh"; core_koto_why "$T/why")"
big_record
: > "$KOTO_STORE/wcalls"
cat > "$T/wkoto-owed" <<EOF
#!/usr/bin/env bash
if [ "\${1:-} \${2:-}" = "session flush" ]; then
    [ "\${3:-}" = --help ] && { echo "Usage: koto session flush <NAME>"; exit 0; }
    printf '%s\n' '{"error":"push owed","code":"push_owed","reason":"unreachable","applied":true,"owed":[{"object":"state_log"}]}'
    exit 3
fi
exec "$T/wkoto/koto" "\$@"
EOF
chmod +x "$T/wkoto-owed"
( export KOTO_BIN="$T/wkoto-owed"; carry "$SRC" "$DST" ) > /dev/null 2>"$T/err"
eq "a carry whose flush stays push_owed stops (11)" 11 $?
grep -q "failed closing its write window: code push_owed; owed: state_log; push owed" "$T/err" \
    && ok "  ... naming the code and the owed list" || bad "  ... naming the code and the owed list" "$(cat "$T/err")"

done_tests state-carry_test
