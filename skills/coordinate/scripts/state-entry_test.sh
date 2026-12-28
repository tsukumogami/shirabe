#!/usr/bin/env bash
# state-entry_test.sh -- state-entry.sh, the one way an entry is written to
# the coordinator record: a key in the run's session, read back as a list.
#
# Covers: two entries written to a roadmap record and read back in order with
# their host-clock stamps, the coordinator's address as author, kind and text,
# each a record/entries/<n> key holding {n, stamp, kind, text}, nothing written
# on GitHub; `@` and `&` kept exactly; blank edge lines trimmed; no
# coordinator row leaving the author empty; an entry on a discipline record;
# the refusals: no session (10), an empty entry, a control character, an entry
# over the budget, an unknown kind, an outward kind (cost, milestone-verdict,
# goal-fit, milestone-failure) without --on, a goal-fit entry with `--on none`
# (a milestone-verdict, milestone-failure or cost entry is written with
# `--on none`, under its kind), and on a public host a private repository (as
# owner/repo#n and as a link), a home-directory path and a token-shaped
# string, without echoing it; what is fine: a tab and CRLF line endings, a
# public repository, and a private repository on a private host; a failed
# entry write (11); the sequence: two entries sharing a stamp kept in order, a
# number another writer took moving to the next, at most three times
# (entry-exists); --repost of an entry that stays in the session, and --repost
# without --on, refused; usage errors. Posting on an item (--on) is
# state-entry-on_test.sh's.
#
# The alignment entry: a well-formed seven-line text of each call written and
# kept in the session, under its kind, with every source form accepted; and
# every refusal alignment_check makes, each 65 with nothing written: a
# missing, extra or reordered line, a blank line, an empty value, a first
# line naming another pull request, a head that isn't 40 hex, a call, Read,
# source, Evidence item, follow-up or Action outside its set, `fits with
# follow-ups` with no follow-up, another call with one, `diverges` with
# Sources `none` or an Action other than `hold`, `hold` on another call, a
# one-line read on a call other than `fits`, and a text over 16 KiB; and
# `--kind alignment` with no --on (65).
#
# The reads of a long record: eight at once and never a ninth; a record of 298
# entries whose reads finish out of order listed byte for byte as a reader
# taking them one at a time lists it; an empty record; a read that fails, even
# after printing the whole entry, prints half of one, or is killed, first,
# middle or last, each exit 2 with the entry named and nothing printed; one
# koto answers with nothing or null, listed as before; and a list that a
# failed read or a signal ends, leaving no read and no temporary file.
#
# --written-since: an older entry between newer ones left out while the newer
# on both sides are listed, in the full list's order and shape; an entry that
# can't be read failing the bounded list, named, only when it is in it.
#
# Usage: bash skills/coordinate/scripts/state-entry_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RA="$HERE/state-entry.sh"

SR=coordinate-roadmap-plugin-system-20260926T150000Z
export RS_SESSION=$SR
RM=(--scope roadmap --name plugin-system --repo "$REPO")
seed() {
    db_init
    seed_session "$SR" "$(record_json roadmap plugin-system)"
    rm -rf "$KOTO_STORE/context/$SR/record/entries" "$KOTO_STORE/context/$SR/record/posted" "$KOTO_STORE/context/$SR/record/archive"
    jq -nc '[{key: "coordinator", value: "coord", set_by: "alice", set: "2026-10-07T09:00Z"}]' | koto context add "$SR" record/run
}
entry() { printf '%s\n' "$1" > "$T/entry.txt"; }
list() { bash "$RA" "$@" --list; }
key() { koto context get "$SR" "record/entries/$1"; }
gh_writes() { grep -E 'issue (create|edit|close)|pr (create|edit)|comment|--method (POST|PUT|PATCH|DELETE)' "$GH_DB.calls"; }
STAMP_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'

echo "== append and read back =="
seed
entry "Dispatched Feature 2 to worker-f2; the brief names the cap of two."
OUT=$(bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" 2>"$T/err"); rc=$?
eq "an entry is written" "0 record/entries/000001" "$rc $OUT"
eq "  ... as {n, stamp, kind, text}" '["kind","n","stamp","text"]' "$(key 000001 | jq -c 'keys')"
eq "  ... nothing written on GitHub" "" "$(gh_writes)"
printf 'Asked @alice about the release.\n\nShe said go.\n' > "$T/entry2.txt"
OUT=$(bash "$RA" "${RM[@]}" --kind entry --text-file "$T/entry2.txt" 2>"$T/err"); rc=$?
eq "a second entry is written" "0 record/entries/000002" "$rc $OUT"
L=$(list "${RM[@]}" 2>"$T/err"); eq "the list reads" 0 $?
eq "both entries, oldest first" "1 2" "$(printf '%s' "$L" | jq -r 'map(.id | tostring) | join(" ")')"
eq "  ... created is the stamp" "true" "$(printf '%s' "$L" | jq -r 'all(.[]; .created == .stamp)')"
stamps=$(printf '%s' "$L" | jq -r '.[].stamp')
grep -Evq "$STAMP_RE" <<<"$stamps" && bad "  ... each with a host-clock stamp to the second" "$L" || ok "  ... each with a host-clock stamp to the second"
eq "  ... the author (the coordinator Run row) and kind" "coord entry coord entry" "$(printf '%s' "$L" | jq -r 'map("\(.author) \(.kind)") | join(" ")')"
eq "  ... the text as written" "Dispatched Feature 2 to worker-f2; the brief names the cap of two." "$(printf '%s' "$L" | jq -r '.[0].text')"
eq "  ... a multi-line text kept whole, @ kept" "$(printf 'Asked @alice about the release.\n\nShe said go.')" "$(printf '%s' "$L" | jq -r '.[1].text')"
eq "  ... neither edited" "false false" "$(printf '%s' "$L" | jq -r 'map(.edited | tostring) | join(" ")')"
eq "  ... the text carries no trailing newline" '"Dispatched Feature 2 to worker-f2; the brief names the cap of two."' "$(printf '%s' "$L" | jq -c '.[0].text')"
eq "  ... in the list's shape" '["author","created","edited","id","kind","stamp","text"]' "$(printf '%s' "$L" | jq -c '.[0] | keys')"
printf '  \n\t\nkeep &#64;this & @that\n \n' > "$T/amp.txt"
bash "$RA" "${RM[@]}" --text-file "$T/amp.txt" >/dev/null 2>"$T/err"
eq "blank-only edge lines are trimmed, and & and @ come back exactly" "keep &#64;this & @that" "$(list "${RM[@]}" | jq -r '.[-1].text')"
eq "a read writes nothing on GitHub" "" "$(gh_writes)"
rm -rf "$KOTO_STORE/context/$SR/record/run"
eq "a record with no coordinator row lists an empty author" "" "$(list "${RM[@]}" | jq -r '.[0].author')"
eq "no entry so far is marked as archived" "" "$(ls "$KOTO_STORE/context/$SR/record/archive" 2>/dev/null)"
entry "Decisions 3, settled, moved out of the record body as it held them."
OUT=$(bash "$RA" "${RM[@]}" --kind decisions --text-file "$T/entry.txt" 2>"$T/err"); rc=$?
eq "a decisions entry is written" "0 record/entries/000004" "$rc $OUT"
eq "  ... with its marker, record/archive/<n> holding {n}" '000004 {"n":4}' \
    "$(ls "$KOTO_STORE/context/$SR/record/archive") $(koto context get "$SR" record/archive/000004)"
KOTO_FAIL_ADD=record/archive/000005 bash "$RA" "${RM[@]}" --kind decisions --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; rc=$?
eq "  ... and a failed marker write writes no entry (11)" "11 000004" "$rc $(ls "$KOTO_STORE/context/$SR/record/entries" | tail -1)"

echo "== discipline scope =="
SD=coordinate-discipline-perf-20260926T150000Z
db_init
seed_session "$SD" "$(record_json discipline perf)"
DM=(--scope discipline --name perf --repo "$REPO")
entry "Rotation opened."
OUT=$(RS_SESSION=$SD bash "$RA" "${DM[@]}" --text-file "$T/entry.txt" 2>"$T/err"); rc=$?
eq "an entry on a discipline record" "0 record/entries/000001" "$rc $OUT"
eq "  ... read back" "Rotation opened." "$(RS_SESSION=$SD list "${DM[@]}" | jq -r '.[0].text')"
eq "  ... in its own session" "Rotation opened." "$(koto context get "$SD" record/entries/000001 | jq -r .text)"

echo "== refusals =="
seed
entry "x"
RS_SESSION= bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "no session holding the entries is refused" 10 $?
printf '\n  \n\n' > "$T/blank.txt"
bash "$RA" "${RM[@]}" --text-file "$T/blank.txt" >/dev/null 2>"$T/err"; eq "an empty entry is refused" 65 $?
printf 'a bell \007 here\n' > "$T/ctl.txt"
bash "$RA" "${RM[@]}" --text-file "$T/ctl.txt" >/dev/null 2>"$T/err"; eq "a control character is refused" 65 $?
printf 'tabs\tand\r\nCRLF are fine\n' > "$T/ok.txt"
bash "$RA" "${RM[@]}" --text-file "$T/ok.txt" >/dev/null 2>"$T/err"; eq "a tab and CRLF line endings are fine" 0 $?
head -c 60001 /dev/zero | tr '\0' 'a' > "$T/big.txt"
bash "$RA" "${RM[@]}" --text-file "$T/big.txt" >/dev/null 2>"$T/err"; eq "an entry over the budget is refused" 65 $?
bash "$RA" "${RM[@]}" --kind gossip --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "an unknown kind is a usage error" 64 $?
N0=$(list "${RM[@]}" | jq length)
for k in cost milestone-verdict goal-fit milestone-failure; do
    bash "$RA" "${RM[@]}" --kind "$k" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a $k entry without --on is refused" 65 $?
done
grep -q -- '--on none' "$T/err" && ok "  ... naming --on" || bad "  ... naming --on" "$(cat "$T/err")"
eq "  ... with nothing written" "$N0" "$(list "${RM[@]}" | jq length)"
bash "$RA" "${RM[@]}" --kind milestone-verdict --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a milestone-verdict entry is written with --on none" 0 $?
eq "  ... under its kind" "milestone-verdict" "$(list "${RM[@]}" | jq -r '.[-1].kind')"
bash "$RA" "${RM[@]}" --kind milestone-verdicts --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "  ... and a kind close to it is still a usage error" 64 $?
bash "$RA" "${RM[@]}" --kind goal-fit --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a goal-fit entry with --on none is refused" 65 $?
bash "$RA" "${RM[@]}" --kind goal_fit --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "  ... and goal_fit is a usage error" 64 $?
bash "$RA" "${RM[@]}" --kind milestone-failure --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a milestone-failure entry is written with --on none" 0 $?
eq "  ... under its kind" "milestone-failure" "$(list "${RM[@]}" | jq -r '.[-1].kind')"
bash "$RA" "${RM[@]}" --kind milestone-failures --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "  ... and a kind close to it is still a usage error" 64 $?
bash "$RA" "${RM[@]}" --kind cost --on none --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a cost entry is written with --on none" 0 $?
eq "  ... nothing posted" "" "$(gh_writes)"
entry "Blocked on acme/secret#5 landing."
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a private repository on a public host is refused" 65 $?
grep -q 'acme/secret' "$T/err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/err")"
entry "See https://github.com/acme/secret/pull/3 for why."
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "  ... as a link too" 65 $?
entry "Waiting on acme/gadgets#346, which is public."
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a public repository is fine" 0 $?
# The fixtures below are built at run time, so the repository never carries a
# home-directory path or a token-shaped string itself.
entry "The log is in /ho""me/someone/run.log."
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a home-directory path is refused" 65 $?
entry "token gh""p_abcdefghijklmnopqrstuvwxyz0123 leaked"
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a token-shaped string is refused" 65 $?
grep -q ghp_ "$T/err" && bad "  ... without echoing it" "$(cat "$T/err")" || ok "  ... without echoing it"
db '.repos["acme/widgets"].private = true'
entry "Blocked on acme/secret#5 landing."
bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a private host may name a private repository" 0 $?
NEXT=$(printf 'record/entries/%06d' $(( $(list "${RM[@]}" | jq length) + 1 )))
KOTO_FAIL_ADD=$NEXT bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; eq "a failed entry write is 11" 11 $?
koto context exists "$SR" "$NEXT" && bad "  ... with no key written" "" || ok "  ... with no key written"
eq "nothing in the refusals reached GitHub" "" "$(gh_writes)"

echo "== the sequence =="
# A host clock frozen at one second, so two entries share a stamp.
mkdir -p "$T/frozen"
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in +*) echo 2026-10-12T15:00:00Z; exit 0 ;; esac; done\nexec /bin/date "$@"\n' > "$T/frozen/date"
chmod +x "$T/frozen/date"
FROZEN=(env PATH="$T/frozen:$PATH")
seed
entry "first"; O1=$("${FROZEN[@]}" bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" 2>"$T/err")
entry "second"; O2=$("${FROZEN[@]}" bash "$RA" "${RM[@]}" --kind answer --text-file "$T/entry.txt" 2>"$T/err")
eq "two entries are keys in sequence" "record/entries/000001 record/entries/000002" "$O1 $O2"
L=$(list "${RM[@]}" 2>"$T/err")
eq "  ... listed in sequence order, though their stamps are equal" "1:first 2:second" "$(printf '%s' "$L" | jq -r '[.[] | "\(.id):\(.text)"] | join(" ")')"
eq "  ... sharing the stamp" "2026-10-12T15:00:00Z 2026-10-12T15:00:00Z" "$(printf '%s' "$L" | jq -r 'map(.stamp) | join(" ")')"
# A number another writer took between the list and the write moves to the next.
koto context add "$SR" record/entries/000003 < <(jq -nc '{n: 3, stamp: "2026-10-12T15:00:01Z", kind: "entry", text: "by another writer"}')
entry "third"; O=$(KOTO_LIST_HIDE=2 bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" 2>"$T/err")
eq "a taken number moves to the next" record/entries/000004 "$O"
eq "  ... leaving the other writer's entry as it was" "by another writer" "$(key 000003 | jq -r .text)"
koto context add "$SR" record/entries/000005 < <(jq -nc '{n: 5, stamp: "2026-10-12T15:00:02Z", kind: "entry", text: "x"}')
koto context add "$SR" record/entries/000006 < <(jq -nc '{n: 6, stamp: "2026-10-12T15:00:03Z", kind: "entry", text: "y"}')
koto context add "$SR" record/entries/000007 < <(jq -nc '{n: 7, stamp: "2026-10-12T15:00:04Z", kind: "entry", text: "z"}')
entry "fourth"; KOTO_LIST_HIDE=4 bash "$RA" "${RM[@]}" --text-file "$T/entry.txt" >/dev/null 2>"$T/err"; rc=$?
eq "  ... at most three times, then entry-exists" 65 "$rc"
grep -q 'entry-exists' "$T/err" && ok "  ... naming entry-exists" || bad "  ... naming entry-exists" "$(cat "$T/err")"
bash "$RA" "${RM[@]}" --repost 2 --on acme/widgets#12 >/dev/null 2>"$T/err"; eq "--repost of an entry that stays in the session is refused" 65 $?
bash "$RA" "${RM[@]}" --repost 2 >/dev/null 2>"$T/err"; eq "--repost without --on is refused" 65 $?
eq "nothing in the sequence reached GitHub" "" "$(gh_writes)"

echo "== usage =="
entry "x"
bash "$RA" "${RM[@]}" >/dev/null 2>&1; eq "no text file and no --list" 64 $?
bash "$RA" --scope roadmap --name plugin-system --text-file "$T/entry.txt" >/dev/null 2>&1; eq "the addressed form without --repo" 64 $?
bash "$RA" "${RM[@]}" --ref 7 --text-file "$T/entry.txt" >/dev/null 2>&1; eq "--ref is no option" 64 $?
bash "$RA" "${RM[@]}" --list --text-file "$T/entry.txt" >/dev/null 2>&1; eq "--list with a text file" 64 $?
bash "$RA" "${RM[@]}" --list --on none >/dev/null 2>&1; eq "--list with --on" 64 $?
bash "$RA" "${RM[@]}" --kind cost --on acme/widgets --text-file "$T/entry.txt" >/dev/null 2>&1; eq "a malformed --on" 64 $?
bash "$RA" "${RM[@]}" --kind answer --on none --text-file "$T/entry.txt" >/dev/null 2>&1; eq "--on with a kind that stays in the session" 64 $?
bash "$RA" "${RM[@]}" --repost 2 --on none >/dev/null 2>&1; eq "--repost --on none" 64 $?
bash "$RA" "${RM[@]}" --repost two --on acme/widgets#12 >/dev/null 2>&1; eq "--repost of no number" 64 $?

echo "== alignment entries =="
seed
ALH=0123456789abcdef0123456789abcdef01234567
ALS="roadmap docs/roadmaps/ROADMAP-plugin-system.md at $SHA_MAIN Feature 2 clause 1"
# al <call> [Read] [Sources] [Evidence] [Follow-ups] [Action]: a seven-line
# alignment text on acme/widgets#12 at ALH, in $T/al.txt.
al() {
    printf 'Alignment: acme/widgets#12 at %s -- %s\nRead: %s\nSources: %s\nReason: %s\nEvidence: %s\nFollow-ups: %s\nAction: %s\n' \
        "$ALH" "$1" "${2:-full}" "${3:-$ALS}" "the loader skips the manifest the roadmap names" "${4:-1 not met}" "${5:-none}" "${6:-hold}" > "$T/al.txt"
}
alw() { bash "$RA" "${RM[@]}" --kind alignment --on acme/widgets#12 --text-file "$T/al.txt" 2>"$T/err"; }
al diverges
OUT=$(alw); rc=$?
eq "a well-formed diverges call is written" "0 record/entries/000001" "$rc $OUT"
eq "  ... under its kind, its text as written" "alignment|$(cat "$T/al.txt")" "$(key 000001 | jq -r '"\(.kind)|\(.text)"')"
eq "  ... kept in the session, nothing on GitHub" "" "$(gh_writes)"
al fits full "standing s1; decision 3; lane feat-a acme/gadgets#4; lane feat-b docs/designs/x.md; strategy docs/STRATEGY.md at $SHA_MAIN The bet" "1 met; 2 met" none merge
OUT=$(alw); rc=$?
eq "a fits call naming every other source form is written" "0 record/entries/000002" "$rc $OUT"
al fits one-line none none none recommend
OUT=$(alw); rc=$?
eq "a one-line fits call with no sources is written" "0 record/entries/000003" "$rc $OUT"
al "fits with follow-ups" full "$ALS" "1 met" "new: document the flag; new: a second loader" recommend
OUT=$(alw); rc=$?
eq "a fits with follow-ups call is written" "0 record/entries/000004" "$rc $OUT"
N0=$(list "${RM[@]}" | jq length)
# refused <label>: the text in $T/al.txt is refused, 65, nothing written.
refused() {
    alw >/dev/null; local rc=$?
    eq "$1" "65 $N0" "$rc $(list "${RM[@]}" | jq length)"
}
al diverges; sed '7d' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "a missing line is refused, nothing written"
al diverges; printf 'Note: an eighth line\n' >> "$T/al.txt"
refused "an extra line is refused"
al diverges; awk 'NR == 2 { r = $0; next } NR == 3 { print; print r; next } { print }' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "a reordered line is refused"
al diverges; awk 'NR == 3 { print; print ""; next } { print }' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "a blank line between the lines is refused"
al diverges; sed 's/^Reason: .*/Reason: /' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "an empty Reason is refused"
al diverges; sed 's/acme\/widgets#12/acme\/widgets#13/' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "a first line naming another pull request is refused"
grep -q 'names acme/widgets#13, not acme/widgets#12' "$T/err" && ok "  ... naming both" || bad "  ... naming both" "$(cat "$T/err")"
ALH=0123456789abcdef; al diverges
refused "a head that isn't 40 hex is refused"
ALH=0123456789ABCDEF0123456789ABCDEF01234567; al diverges
refused "  ... and one in upper case"
ALH=0123456789abcdef0123456789abcdef01234567
al "fits, mostly" full "$ALS" "1 met" none merge
refused "a call outside fits, fits with follow-ups and diverges is refused"
al diverges skimmed
refused "a Read outside full and one-line is refused"
al diverges full "a hunch"
refused "a source of no known form is refused"
al diverges full "roadmap docs/roadmaps/ROADMAP-plugin-system.md at $SHA_MAIN Feature 2"
refused "  ... and a roadmap source with no clause"
al diverges full "$ALS" "1 mostly"
refused "an Evidence item that isn't met or not met is refused"
al "fits with follow-ups" full "$ALS" "1 met" "document the flag" recommend
refused "a follow-up that isn't \`new: <title>\` is refused"
al diverges full "$ALS" "1 not met" none block
refused "an Action outside merge, recommend, hold and none is refused"
al "fits with follow-ups" full "$ALS" "1 met" none recommend
refused "fits with follow-ups and Follow-ups none is refused"
al fits full "$ALS" "1 met" "new: document the flag" merge
refused "fits with a follow-up is refused"
al diverges full none
refused "diverges with Sources none is refused"
al diverges full "$ALS" "1 not met" none none
refused "diverges with an Action other than hold is refused"
al fits full "$ALS" "1 met" none hold
refused "Action hold on a fits call is refused"
al diverges one-line
refused "a one-line read on a diverges call is refused"
al "fits with follow-ups" one-line "$ALS" "1 met" "new: document the flag" recommend
refused "  ... and on a fits with follow-ups call"
al diverges; { head -c 16400 /dev/zero | tr '\0' 'a'; echo; } > "$T/long"
awk -v l="$(cat "$T/long")" 'NR == 4 { print "Reason: " l; next } { print }' "$T/al.txt" > "$T/al.new" && mv "$T/al.new" "$T/al.txt"
refused "an alignment text over 16 KiB is refused"
al diverges
bash "$RA" "${RM[@]}" --kind alignment --text-file "$T/al.txt" >/dev/null 2>"$T/err"; rc=$?
eq "an alignment entry with no --on is refused" "65 $N0" "$rc $(list "${RM[@]}" | jq length)"
eq "nothing in the alignment cases reached GitHub" "" "$(gh_writes)"

echo "== a long record's reads =="
# A koto in front of the stand-in, for the entry reads of --list alone. In
# $READS it keeps `live/`, one file per read that is out, `counts`, how many
# each read saw out at once, and `pids`. READS_FILL=<n> holds the first reads
# until n are out at once (or 5 s pass) and then long enough for one more to
# start if nothing limits it. READS_STALL holds every read but READS_BAD's for
# 20 s, longer than any case waits.
# READS_JITTER makes every eighth read finish after the ones behind it.
# READS_BAD=<key number>:<fail|half|killed|lost|empty|blank|null> spoils that one read.
mkdir -p "$T/par"
cat > "$T/par/koto" <<EOS
#!/usr/bin/env bash
REAL="$HERE/testdata/koto"
EOS
cat >> "$T/par/koto" <<'EOS'
case "${1-} ${2-} ${4-}" in "context get record/entries/"*) ;; *) exec "$REAL" "$@" ;; esac
n=${4##*/}
live() { local f c=0; for f in "$READS/live"/*; do [ ! -e "$f" ] || c=$((c + 1)); done; echo "$c"; }
: > "$READS/live/$$"
echo "$$" >> "$READS/pids"
how=; [ "${READS_BAD%%:*}" != "$n" ] || how=${READS_BAD#*:}
if [ -n "${READS_FILL:-}" ] && [ ! -e "$READS/full" ]; then
    i=0
    while [ ! -e "$READS/full" ] && [ "$i" -lt 50 ]; do
        [ "$(live)" -lt "$READS_FILL" ] || : > "$READS/full"
        sleep 0.1; i=$((i + 1))
    done
    : > "$READS/full"
    sleep 0.3
fi
[ -z "${READS_JITTER:-}" ] || [ $((10#$n % 8)) -ne 1 ] || sleep 0.05
live >> "$READS/counts"
[ -n "$how" ] || [ -z "${READS_STALL:-}" ] || exec sleep 20
rm -f "$READS/live/$$"
f="$KOTO_STORE/context/$3/$4"
case "$how" in
    "") exec "$REAL" "$@" ;;
    fail) echo "the store is busy" >&2; exit 1 ;;
    lost) cat "$f"; exit 1 ;;
    empty) exit 0 ;;
    blank) echo; exit 0 ;;
    null) echo null; exit 0 ;;
    half) head -c $(($(wc -c < "$f") / 2)) "$f"; exit 0 ;;
    killed) head -c 10 "$f"; kill -KILL $$ ;;
esac
EOS
chmod +x "$T/par/koto"
export READS="$T/reads"
reads_reset() { rm -rf "$READS"; mkdir -p "$READS/live"; : > "$READS/counts"; : > "$READS/pids"; }
# reads_left: the reads that are still running.
reads_left() { local p; while IFS= read -r p; do ! kill -0 "$p" 2>/dev/null || echo "$p"; done < "$READS/pids"; }
par_list() { PATH="$T/par:$PATH" list "${RM[@]}"; }
# entries <n>: a record of n entries, written straight to the stand-in's store.
entries() {
    local i d="$KOTO_STORE/context/$SR/record/entries"
    seed
    mkdir -p "$d"
    for ((i = 1; i <= $1; i++)); do
        printf '{"n":%d,"stamp":"2026-10-12T15:00:00Z","kind":"entry","text":"note %d \\u001e\\t\\"q\\" \\u00e9 caf\303\251"}\n' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
# one_by_one: the list as the script made it when it read one entry at a time.
one_by_one() {
    koto context list --prefix record/entries/ "$SR" | jq -r '.[]' | LC_ALL=C sort | while IFS= read -r k; do
        koto context get "$SR" "$k"; echo
    done | jq -s -c --arg a coord 'map({id: .n, created: .stamp, stamp, author: $a, kind, text, edited: false})'
}

entries 20; reads_reset
READS_FILL=8 par_list > "$T/out" 2>"$T/err"; rc=$?
most=$(sort -n "$READS/counts" | tail -1)
if [ "$rc $most" = "0 8" ]; then ok "a list has eight reads out at once, and never a ninth"
elif [ "${most:-0}" -le 1 ]; then bad "a list has eight reads out at once, and never a ninth" "it read the entries one after the other (exit $rc)"
else bad "a list has eight reads out at once, and never a ninth" "exit $rc, $most at once"; fi
eq "  ... each entry read once" 20 "$(($(wc -l < "$READS/pids")))"

entries 300; reads_reset
D="$KOTO_STORE/context/$SR/record/entries"
rm "$D/000017" "$D/000200"                             # numbers missing from the sequence
jq . "$D/000009" > "$T/pretty" && cp "$T/pretty" "$D/000009"   # an entry over several lines
printf '%s' "$(cat "$D/000033")" > "$D/000033"         # one with no line break at its end
jq -nc --arg t "$(head -c 50000 /dev/zero | tr '\0' 'x')" '{n: 41, stamp: "2026-10-12T15:00:00Z", kind: "answer", text: $t}' > "$D/000041"
one_by_one > "$T/want"
READS_JITTER=1 par_list > "$T/out" 2>"$T/err"; rc=$?
eq "298 entries that finish out of order list as they did one at a time" "0 298" "$rc $(jq length "$T/want")"
cmp "$T/want" "$T/out" > "$T/cmp" 2>&1 && ok "  ... byte for byte" || bad "  ... byte for byte" "$(cat "$T/cmp")"
entries 0; reads_reset
eq "a record with no entries lists none" "[]" "$(par_list 2>"$T/err")"

entries 30
for how in fail half killed lost; do
    for n in 000001 000013 000030; do
        reads_reset
        READS_BAD=$n:$how par_list > "$T/out" 2>"$T/err"; rc=$?
        eq "a read of $n that comes back $how fails the list, printing nothing" "2 0" "$rc $(($(wc -c < "$T/out")))"
        grep -q "record/entries/$n" "$T/err" && ok "  ... naming the entry" || bad "  ... naming the entry" "$(cat "$T/err")"
    done
done
# koto answering with nothing, or with null, isn't a failed read: nothing adds
# no entry, and null one with null fields, as when each was read in turn.
for how in empty blank null; do
    for n in 000001 000013 000030; do
        reads_reset
        READS_BAD=$n:$how PATH="$T/par:$PATH" one_by_one > "$T/want"
        reads_reset
        READS_BAD=$n:$how par_list > "$T/out" 2>"$T/err"; rc=$?
        eq "a read of $n that answers $how lists as it did one at a time" "0 same" "$rc $(cmp -s "$T/want" "$T/out" && echo same)"
    done
done
# --refuse-empty, the teardown pass's list, fails on such an answer instead.
for how in empty blank null; do
    for n in 000001 000013 000030; do
        reads_reset
        READS_BAD=$n:$how PATH="$T/par:$PATH" list "${RM[@]}" --refuse-empty > "$T/out" 2>"$T/err"; rc=$?
        eq "with --refuse-empty a read of $n that answers $how fails the list, printing nothing" "2 0" "$rc $(($(wc -c < "$T/out")))"
        grep -q "record/entries/$n reads back with no entry in it" "$T/err" && ok "  ... naming the entry" || bad "  ... naming the entry" "$(cat "$T/err")"
    done
done
reads_reset; par_list > "$T/want" 2>"$T/err"
reads_reset; PATH="$T/par:$PATH" list "${RM[@]}" --refuse-empty > "$T/out" 2>"$T/err"; rc=$?
eq "  ... and a whole record lists the same with it" "0 same" "$rc $(cmp -s "$T/want" "$T/out" && echo same)"
entry "x"
bash "$RA" "${RM[@]}" --refuse-empty --text-file "$T/entry.txt" >/dev/null 2>"$T/err"
eq "--refuse-empty without --list is a usage error" "64 30" "$? $(par_list 2>"$T/err" | jq length)"
reads_reset
READS_BAD=000013:fail par_list > /dev/null 2>"$T/err"
grep -q "the store is busy" "$T/err" && ok "a failed read's reason is said" || bad "a failed read's reason is said" "$(cat "$T/err")"

# What a list leaves behind when it ends early. Its temporary directory goes
# under $LT, and the reads never answer.
LT="$T/list-tmp"; mkdir -p "$LT"
reads_reset
START=$SECONDS
READS_BAD=000001:fail READS_STALL=1 TMPDIR="$LT" par_list > /dev/null 2>"$T/err"; rc=$?
eq "a failed read ends the list without waiting on the rest" "2 yes" "$rc $([ $((SECONDS - START)) -lt 10 ] && echo yes)"
eq "  ... with no read left running and no temporary file" "" "$(reads_left)$(ls -A "$LT")"
for s in TERM:143 HUP:129 INT:130; do
    reads_reset
    # Job control, since a background job otherwise starts with INT ignored.
    set -m
    (READS_STALL=1 TMPDIR="$LT" PATH="$T/par:$PATH" exec bash "$RA" "${RM[@]}" --list > "$T/out" 2>"$T/err") &
    pid=$!
    set +m
    i=0; while [ "$(($(wc -l < "$READS/pids")))" -lt 8 ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    kill -"${s%:*}" "$pid"
    # One that hasn't ended in 5 s isn't going to.
    i=0; while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    kill -KILL "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null; rc=$?
    eq "a list stopped by ${s%:*} mid-read exits ${s#*:}, printing nothing" "${s#*:} 0" "$rc $(($(wc -c < "$T/out")))"
    left=$(reads_left)
    eq "  ... with no read left running and no temporary file" "" "$left$(ls -A "$LT")"
    [ -z "$left" ] || kill $left 2>/dev/null
    rm -rf "${LT:?}"/*
done

echo "== --list --written-since =="
SL=coordinate-roadmap-since-20260926T080000Z
found_session "$SL" "$(roadmap_vars plugin-system)"
old_entries "$SL" 3
for i in 4 5; do
    printf '{"n":%d,"stamp":"2026-09-26T10:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" | koto context add "$SL" "record/entries/00000$i"
done
log_ev "$SL" context_added '{"key":"record/entries/000004"}' 2026-09-26T10:00:00.000Z
since() { bash "$RA" --session "$SL" --list "$@" 2>"$T/err" | jq -c 'map(.id)'; }
eq "--list alone lists every entry" "[1,2,3,4,5]" "$(unset RS_SESSION; since)"
eq "--written-since leaves out what the log shows is older, keeping its own second and an entry the log doesn't show" "[4,5]" \
    "$(unset RS_SESSION; since --written-since 2026-09-26T10:00:00.900Z)"
(unset RS_SESSION; bash "$RA" --session "$SL" --list --written-since yesterday >/dev/null 2>&1); eq "a time that isn't one is a failed read, never a short list" 2 $?
# An entry with an earlier logged time between newer ones: each key is judged by
# its own latest write, so the search doesn't end at it.
SM2=coordinate-roadmap-mixed-20260926T080000Z
found_session "$SM2" "$(roadmap_vars plugin-system)"
i=0
for t in 2026-09-26T10:00:00 2026-01-01T00:00:00 2026-09-26T10:00:01 2026-01-02T00:00:00 2026-09-26T10:00:02; do
    i=$((i + 1))
    printf '{"n":%d,"stamp":"%sZ","kind":"entry","text":"note %d"}' "$i" "$t" "$i" | koto context add "$SM2" "record/entries/00000$i"
    log_ev "$SM2" context_added "{\"key\":\"record/entries/00000$i\"}" "$t.000Z"
done
mixed() { (unset RS_SESSION; bash "$RA" --session "$SM2" --list "$@" 2>"$T/err"); }
eq "an older entry between newer ones is left out, and the newer on both sides are listed" "[1,3,5]" \
    "$(mixed --written-since 2026-09-26T00:00:00Z | jq -c 'map(.id)')"
eq "  ... in the full list's order and shape" "$(mixed | jq -c '[.[0, 2, 4]]')" "$(mixed --written-since 2026-09-26T00:00:00Z | jq -c .)"
eq "  ... and one written again since is listed" "[1,2,3,5]" \
    "$(log_ev "$SM2" context_added '{"key":"record/entries/000002"}' 2026-09-26T10:00:03.000Z; mixed --written-since 2026-09-26T00:00:00Z | jq -c 'map(.id)')"
# One the bound leaves out isn't needed; one it holds fails the read, named.
printf 'not json' > "$KOTO_STORE/context/$SM2/record/entries/000004"
eq "an entry before the bound that can't be read doesn't fail the bounded list" "[1,2,3,5]" "$(mixed --written-since 2026-09-26T00:00:00Z | jq -c 'map(.id)')"
printf 'not json' > "$KOTO_STORE/context/$SM2/record/entries/000005"
mixed --written-since 2026-09-26T00:00:00Z > "$T/out"; rc=$?
eq "  ... one since the bound fails it, printing nothing" "2 0" "$rc $(($(wc -c < "$T/out")))"
grep -q 'record/entries/000005' "$T/err" && ok "  ... naming it" || bad "  ... naming it" "$(cat "$T/err")"
bash "$RA" --session "$SL" --written-since 2026-09-26T10:00:00Z --text-file "$T/entry.txt" >/dev/null 2>&1; eq "--written-since without --list" 64 $?

done_tests state-entry_test
