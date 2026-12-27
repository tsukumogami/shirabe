# state-write-core.sh -- the coordinator record's one write path. Sourced, never
# run, and only by the agent-run write scripts (state-write.sh, which
# state-holding.sh calls, state-holding.sh itself for --not-its, which needs
# only the lock, the decision writer, the hold writer, the stored-set
# writer, the opener for its seeding writes and coordinate-open.sh for the
# carry, and the legacy importer in ../legacy-import for its import); no check
# script sources it, which keeps state-common.sh's promise that everything a
# check sources only reads.
#
# The record lives in the coordinator's koto session (state-read.sh).
# core_write re-reads it and writes the next state whole, after the checks
# state-write.sh's header lists; every check from the state's own on lives
# here.
# core_write_host writes the record's record/host, the one key outside its
# tables and account; only state-stored-set.sh --host calls it.
# Four of core_write's checks, in brief:
#   - the Decisions section may be changed only by a script that sets
#     DECISIONS_WRITER=1 after sourcing this file, which resets it to 0, so a
#     value in the environment never counts (exit 65). Only
#     state-decision.sh sets it; a structure test holds every other script
#     to that;
#   - the Holds section likewise, through HOLDS_WRITER=1, which only
#     state-hold.sh sets; even it may only add a hold or stamp a blank
#     Lifted cell, never drop or change a hold (exit 65);
#   - the stored set's sections (Run, Standing, Work) likewise, through
#     STATE_WRITER=1, which only state-stored-set.sh sets (exit 65), except a
#     milestone's verdict-owed Work row, which changes only through
#     VERDICT_WRITER=1, which only roadmap-status.sh sets (exit 65), and a
#     rework Work row, which only VERDICT_WRITER adds or changes and either
#     writer removes (exit 65).
# The writer hands core_write the next state's JSON (STATE_FILE), which passes
# state-schema.jq's normalize_state (core_validate) before the live record is
# read: every column's grammar, the worker and pull request link shapes, the
# Holds, stored set and Decisions rules, and the home-path and token checks over
# every string, each refused with the module's `refused: ` message (exit 65).
# The private-repository check over every string runs again once the named
# repositories' visibility is read (with the ones state-stored-set.sh read for
# a new rule row's Source and What), still before any key is written. No body is rendered and no
# size limit applies: the state lives in the session's keys.
#
# The last step (core_write_session; docs/designs/DESIGN-coordinator-session-record.md,
# Decision 4) writes the changed section keys between two writes of
# record/meta. Each key's owner is its section's owner, so the owner checks
# above are the one-writer-per-key rule. A section is changed when its next
# value differs from the live one; Standing is compared with its key as the
# session stores it, so a row stored outside the normal form (a blank Source
# kept as `"source": ""`) is written back in it, and a Standing already in it
# is left byte for byte by a write that doesn't touch it.
#
# The caller's contract:
#   - it has sourced state-common.sh, run lib_facts and lib_write_guard
#     (except coordinate-open.sh for the carry, whose source stays live until
#     the carry lands, so its new run isn't yet the scope's one live run), and
#     set PROG, HERE, SESSION, SCOPE, NAME, REPO and STATE_FILE, the next state
#     as JSON carrying the written time of the version it was built from, in a
#     file of the writer's own private directory (mode 0600), which the writer
#     removes after the write (naming its directory in CORE_CLEANUP does that);
#     a writer that may change the Decisions section sets DECISIONS_WRITER=1
#     after sourcing this file;
#   - it runs without `set -e`: core_write reads the status of commands that
#     fail by design;
#   - core_write takes over the global T (its own temporary directory) and
#     the EXIT trap, which removes it, so a caller keeps nothing it needs in
#     $T. A caller with a scratch directory of its own names it in
#     CORE_CLEANUP, and the trap removes that too; any other EXIT trap the
#     caller set is replaced;
#   - core_write exits on every refusal and failure (10, 11, 12, 2, 65)
#     and returns only after a write, having printed the session that holds
#     the record.
# state-open.sh refuses a first state carrying a Decisions section, and seeds
# the run's keys through core_write.

# Closed by default at the moment this file is sourced, so a value in the
# environment never counts; the decision writer opens it after sourcing.
DECISIONS_WRITER=0
HOLDS_WRITER=0
STATE_WRITER=0
VERDICT_WRITER=0
# SESSION_SEED=1 makes the write the first one into a session holding no
# record/meta, or only the pending one an unfinished seed left; only
# state-open.sh sets it, to open a record or carry a predecessor rotation's
# sections into a new one. A structure test holds it to that script.
SESSION_SEED=0
# START_WRITER=1 lets a write land before the run's find has sealed its
# record, in a session that holds one (core_live still reads it, and refuses
# a session holding none): the Run section's `rules` digests a start writes,
# which come after a carry or the seed record_open makes and before the find
# runs again. Only state-stored-set.sh --rule-files sets it.
START_WRITER=0
# IMPORT_WRITER=1 opens core_import and core_import_meta, the legacy importer's
# write of a GitHub record's state into a session that holds no record
# (docs/designs/current/DESIGN-coordinator-record-teardown.md, "The legacy
# importer"); only skills/coordinate/legacy-import/import.sh sets it, and a
# structure test holds every script here to that.
IMPORT_WRITER=0
# AUTHORITY_WRITER=1 opens core_write_authority, the append to
# record/authority.jsonl; only authority-refresh.sh sets it, and a structure
# test holds every script here to that.
AUTHORITY_WRITER=0
# A holding's last pushed head (Decision 9; PRD R17) lives beside its row in
# record/holdings and never in the state a reader is handed: every Holdings write
# carries each row's value forward by Worker, and only state-write.sh
# --pushed-head, which state-holding.sh alone passes, sets one (CORE_PUSHED_SET=1
# with CORE_PUSHED_TOPIC and CORE_PUSHED_HEAD, 40 hex or empty to clear it).
CORE_PUSHED_SET=0 CORE_PUSHED_TOPIC= CORE_PUSHED_HEAD=
# A holding's worker identity (state-schema.jq identity_shapes) is kept beside
# its row the same way and carried forward by Worker; only state-write.sh
# --identity sets one (CORE_IDENTITY_SET=1 with CORE_IDENTITY_TOPIC and
# CORE_IDENTITY_JSON, the cleaned object, {} to clear it).
CORE_IDENTITY_SET=0 CORE_IDENTITY_TOPIC= CORE_IDENTITY_JSON='{}'
# The template compat a run was compiled at and its template's structural
# fingerprint, kept in record/meta as template_compat and template_fingerprint
# (shirabe#1333), so the run's compat stays known once a later compat table
# drops its fingerprint (coord-log.sh compat reads them). They are written
# where record/meta is born, by a seed, a carry and the legacy import, and by
# coordinate-open.sh's takeover over the predecessor's carried pair; every
# other write keeps them.
# The highest Standing id number the record has given out, kept in record/meta
# as standing_used so the next id is chosen without reading every entry
# (shirabe#1283). A write keeps it as record/meta has it; state-stored-set.sh
# --standing raises it to the id it gives out (CORE_STANDING_USED, a whole
# number); a seed into a session holding no entry, and a carry, set it.
CORE_STANDING_USED=
# What state-stored-set.sh read for a rule row before it calls core_write:
# the host's visibility (CORE_HOST_PRIVATE, true or false), which core_write
# then uses rather than reading it again, and, on a public host, the
# repositories the row names that aren't public (CORE_NOT_PUBLIC, comma
# separated), which join the list core_write gathers, so the schema refuses
# the row naming them. Empty, core_write reads the host itself, as it does
# for every other write.
CORE_HOST_PRIVATE= CORE_NOT_PUBLIC=
# The record's write lock this process holds (core_lock), and how long a
# writer waits for one another writer holds, in seconds, before it is refused
# record-changed (12).
CORE_LOCK= CORE_LOCK_WAIT=${CORE_LOCK_WAIT:-60}

# core_lock <session>: take the session's record write lock
# (state-read.sh rs_write_lock_path; shirabe#2059), a file created with bash's
# noclobber (one O_EXCL open), holding `<pid> <epoch secs>`. A lock whose
# holder is gone, or whose process id a later process now has
# (rs_lock_live), is taken over: renamed aside and removed when the renamed
# copy still names the owner judged stale. Its age alone never makes it stale.
# One a live writer holds is waited for, a second at a time, for at most
# CORE_LOCK_WAIT seconds, then the write is refused record-changed (12), which
# every caller retries on the fresh record. The lock is released by
# core_unlock, which the EXIT trap also runs, so a writer that exits on any
# path lets it go; one killed outright leaves its pid, which is then gone.
core_lock() {
    local s=$1 p own side waited=0 blank=0 prev
    [ -z "$CORE_LOCK" ] || return 0
    p=$(rs_write_lock_path "$s") || lib_die2 "cannot find session $s's directory for the record's write lock"
    # A seed may be the session's first write, made before its directory
    # holds anything; every other write's session already holds the record.
    if [ ! -d "${p%/*}" ]; then
        [ "$SESSION_SEED" = 1 ] && mkdir -p "${p%/*}" 2> /dev/null \
            || lib_die2 "session $s's directory isn't there for the record's write lock"
    fi
    while :; do
        if (set -C && printf '%s %s\n' "$$" "$(date +%s)" > "$p") 2> /dev/null; then
            CORE_LOCK=$p
            # A prior EXIT trap is chained only when this shell set it: the
            # top shell, or the subshell the core set its own trap in
            # (CORE_TRAP_DEPTH). Inside a ( ) subshell, trap -p still prints
            # the parent's trap, which bash reset there; chaining that text
            # would run the parent's cleanup when the subshell exits and
            # remove the parent's scratch directory under it.
            prev=
            if [ "$BASH_SUBSHELL" = 0 ] || [ "${CORE_TRAP_DEPTH:-}" = "$BASH_SUBSHELL" ]; then
                prev=$(trap -p EXIT)
                prev=${prev#"trap -- "} prev=${prev%" EXIT"}
                [ -n "$prev" ] && eval "prev=$prev"
            fi
            # shellcheck disable=SC2064
            trap "core_unlock; ${prev:-:}" EXIT
            return 0
        fi
        own=$(cat -- "$p" 2> /dev/null) || own=
        if [ -z "$own" ] && [ -e "$p" ] && [ "$blank" -lt 2 ]; then
            blank=$((blank + 1))
        elif ! rs_lock_live "$p" || [ -z "$own" ]; then
            side="$p.stale.$$"
            if mv -- "$p" "$side" 2> /dev/null; then
                # Another writer took the lock between the read and the move:
                # put it back, unless the lock has been taken again since.
                [ "$(cat -- "$side" 2> /dev/null)" = "$own" ] || (set -C && cat -- "$side" > "$p") 2> /dev/null
                rm -f -- "$side"
            fi
            continue
        fi
        if [ "$waited" -ge "$CORE_LOCK_WAIT" ]; then
            echo "$PROG: refused: record-changed: session $s's record is being written by another writer; re-read it and redo the change" >&2
            exit 12
        fi
        sleep 1
        waited=$((waited + 1))
    done
}

# core_unlock: release the record write lock this process holds; a lock
# another process holds is left alone.
core_unlock() {
    [ -n "$CORE_LOCK" ] || return 0
    case "$(cat -- "$CORE_LOCK" 2> /dev/null)" in "$$ "*) rm -f -- "$CORE_LOCK" ;; esac
    CORE_LOCK=
}

# core_live: the live record, read through the seam, and every check against it:
# the record this scope's, the compare on the written time, and the section
# owners. Sets BASE, URL and the live files in $T. A seeding write
# (SESSION_SEED) has no live record and skips it.
core_live() {
    local live_rc
    rs_record "$T/live.json"; live_rc=$?
    [ $live_rc -eq 2 ] && lib_die2 "cannot read the record: $(lib_scrub < "$T/live.json.err" | head -1)"
    [ $live_rc -eq 4 ] && { lib_scrub < "$T/live.json.err" >&2; exit 10; }
    [ $live_rc -eq 12 ] && { lib_scrub < "$T/live.json.err" >&2; exit 12; }
    # A session holding another scope's record holds no record of this one.
    if [ $live_rc -eq 65 ] && [ -s "$T/live.json.state" ] \
        && [ "$(jq -c '.scope' "$T/live.json.state")" != "$(jq -nc --arg k "$SCOPE" --arg n "$NAME" '{kind: $k, name: $n}')" ]; then
        echo "$PROG: refused: $(lib_record_name) holds another scope's record, not this $SCOPE's" >&2
        exit 10
    fi
    URL=${RS_SESSION:-$SESSION}
    # Compare and swap on the written time. The state carries the written time
    # of the version it was edited from; the live record must still carry that
    # time, or someone wrote the record since it was read and this write would
    # lose their change. A live record that no longer reads back as this
    # scope's has changed too.
    BASE=$(jq -r '.written // ""' "$T/parsed.json")
    if [ $live_rc -eq 0 ]; then
        LIVE_W=$(jq -r '.written // ""' "$T/live.json")
    else
        LIVE_W="(a record that doesn't read back: $(lib_scrub < "$T/live.json.err" | head -1))"
    fi
    if [ -z "$BASE" ] || [ "$BASE" != "$LIVE_W" ]; then
        echo "$PROG: refused: record-changed: $(lib_record_name) was written at $LIVE_W, but this state was edited from ${BASE:-no version}; re-read it and redo the change" >&2
        exit 12
    fi
    # The Decisions section changes only through the decision writer, which
    # checks each transition; any other write must carry it as the live record
    # has it.
    if [ "$DECISIONS_WRITER" != 1 ]; then
        NEW_D=$(jq -cS '.decisions // null' "$T/parsed.json") && LIVE_D=$(jq -cS '.decisions // null' "$T/live.json") \
            || lib_die2 "cannot compare the Decisions sections"
        if [ "$NEW_D" != "$LIVE_D" ]; then
            echo "$PROG: refused: the Decisions section changes only through state-decision.sh; carry it as the live record has it" >&2
            exit 65
        fi
    fi
    # The Holds section changes only through the hold writer, and even it may
    # only add a hold or stamp a blank Lifted cell: every live hold stays, with
    # every other cell as it was.
    NEW_H=$(jq -cS '.holds // []' "$T/parsed.json") && LIVE_H=$(jq -cS '.holds // []' "$T/live.json") \
        || lib_die2 "cannot compare the Holds sections"
    if [ "$HOLDS_WRITER" != 1 ]; then
        if [ "$NEW_H" != "$LIVE_H" ]; then
            echo "$PROG: refused: the Holds section changes only through state-hold.sh; carry it as the live record has it" >&2
            exit 65
        fi
    # Read from the files, not argv: a long-lived record's Holds section can
    # outgrow the 128 KiB one argument may hold on Linux (shirabe#2042).
    elif ! jq -n -e --slurpfile np "$T/parsed.json" --slurpfile lp "$T/live.json" '
            ($np[0].holds // []) as $n | ($lp[0].holds // []) as $l
            | all($l[]; . as $o | [$n[] | select(.hold == $o.hold)] as $m
                | ($m | length) == 1
                  and ($m[0] | del(.lifted)) == ($o | del(.lifted))
                  and ($o.lifted == "" or $m[0].lifted == $o.lifted))' > /dev/null; then
        echo "$PROG: refused: a hold is never removed or changed, only added or lifted once" >&2
        exit 65
    fi

    # A milestone's verdict-owed Work row changes only through
    # roadmap-status.sh, which writes it at the landed tick and clears it
    # when the verdict's roadmap edit is confirmed.
    if [ "$VERDICT_WRITER" != 1 ]; then
        NEW_V=$(jq -cS '[(.work // [])[] | select(.kind == "verdict-owed")]' "$T/parsed.json") \
            && LIVE_V=$(jq -cS '[(.work // [])[] | select(.kind == "verdict-owed")]' "$T/live.json") \
            || lib_die2 "cannot compare the verdict-owed rows"
        if [ "$NEW_V" != "$LIVE_V" ]; then
            echo "$PROG: refused: a verdict-owed Work row changes only through roadmap-status.sh; carry the rows as the live record has them" >&2
            exit 65
        fi
        # A rework row is written only there too, at the confirmation of a
        # changes-needed verdict or a reopen; state-stored-set.sh may only remove
        # one.
        if ! jq -e --slurpfile live "$T/live.json" '
                [(.work // [])[] | select(.kind == "rework")] as $n
                | [($live[0].work // [])[] | select(.kind == "rework")] as $l
                | all($n[]; . as $r | any($l[]; . == $r))' "$T/parsed.json" > /dev/null; then
            echo "$PROG: refused: a rework Work row is written only by roadmap-status.sh --confirm; carry the rows as the live record has them" >&2
            exit 65
        fi
    fi
    # The stored set's other rows change only through state-stored-set.sh, and a
    # rework row leaves through it or roadmap-status.sh.
    if [ "$STATE_WRITER" != 1 ]; then
        NEW_S=$(jq -cS '{run: (.run // []), standing: (.standing // []), work: [(.work // [])[] | select(.kind != "verdict-owed" and .kind != "rework")]}' "$T/parsed.json") \
            && LIVE_S=$(jq -cS '{run: (.run // []), standing: (.standing // []), work: [(.work // [])[] | select(.kind != "verdict-owed" and .kind != "rework")]}' "$T/live.json") \
            || lib_die2 "cannot compare the stored set's sections"
        if [ "$NEW_S" != "$LIVE_S" ]; then
            echo "$PROG: refused: the Run, Standing and Work sections change only through state-stored-set.sh; carry them as the live record has them" >&2
            exit 65
        fi
        if [ "$VERDICT_WRITER" != 1 ] && [ "$(jq -cS '[(.work // [])[] | select(.kind == "rework")]' "$T/parsed.json")" != "$(jq -cS '[(.work // [])[] | select(.kind == "rework")]' "$T/live.json")" ]; then
            echo "$PROG: refused: a rework Work row leaves only through state-stored-set.sh --done or roadmap-status.sh; carry the rows as the live record has them" >&2
            exit 65
        fi
    fi

}

# core_write_session <state-file>: the write's last step, for the next state in
# normal form with its new written time. record/meta is read once more and the
# write refused record-changed (12) unless its written time is the one the
# caller edited from (a seeding write needs no record/meta at all); then
# record/meta is marked pending, each section key whose JSON changed is written
# (a section the state no longer holds loses its key), and record/meta is written
# last with the new time, its standing_used kept, raised to CORE_STANDING_USED
# when that is set, or started on a seed (CORE_STANDING_USED above). A failure
# after the first key changed exits 11; the
# pending mark tells a reader not to trust the sections until a write clears it.
core_write_session() {
    local s=${RS_SESSION:-$SESSION} pair field key rc RESEED= LIVE_SEC STALE=
    [ -n "$s" ] || lib_die2 "the session store needs the run's session"
    [ "$1" = "$T/next-state.json" ] || cp "$1" "$T/next-state.json" || lib_die2 "cannot copy the state"
    # The lock is held from this read of record/meta to the last key, so no
    # other writer passes the compare below until this write has landed.
    core_lock "$s"
    rs_key "$s" record/meta "$T/meta.now"; rc=$?
    if [ "$SESSION_SEED" = 1 ]; then
        # A seed that stopped part way left record/meta pending with no written
        # time, which no finished write leaves: seeding again finishes it.
        [ $rc -eq 1 ] || { [ $rc -eq 0 ] && jq -e '.pending == true and .written == ""' "$T/meta.now" > /dev/null; } \
            || { echo "$PROG: refused: session $s already holds a record" >&2; exit 65; }
        RESEED=$([ $rc -eq 0 ] && echo 1)
        jq -nc --argjson sc "$(jq -c .scope "$T/next-state.json")" --argjson tc "$(core_compat_meta "$s")" \
            '{scope: $sc, store: "session", written: "", pending: false} + $tc' > "$T/meta.now"
        : > "$T/live.json"
    else
        [ $rc -eq 0 ] || lib_die2 "cannot read session $s's record/meta"
        if [ "$(jq -r '.written' "$T/meta.now")" != "$BASE" ]; then
            echo "$PROG: refused: record-changed: session $s's record was written at $(jq -r '.written' "$T/meta.now"), but this state was edited from $BASE; re-read it and redo the change" >&2
            exit 12
        fi
        # Marked pending while this writer holds the lock: a writer stopped
        # part way through, after its mark and before its last key. Its
        # written time is still the one this state was edited from, so the
        # write goes on, and writes every section the state holds, since a
        # key the stopped writer changed may differ from the copy read.
        [ "$(jq -r '.pending // false' "$T/meta.now")" = true ] && STALE=1
    fi
    # record/meta is written twice, here and after the last section, and both
    # stay: a writer stopped in between leaves this mark, the only sign that the
    # sections may hold half a write. The next writer then writes every section
    # (STALE above), and a reader waits for a live writer (state-read.sh).
    # state-entry.sh's checked_before relies on it too: no write changes the Run
    # coordinator row without changing record/meta.
    jq -c '.pending = true' "$T/meta.now" > "$T/meta.pending"
    "$KOTO" context add "$s" record/meta --from-file "$T/meta.pending" < /dev/null > /dev/null 2> "$T/k.err" \
        || { echo "$PROG: the session write failed: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
    # A seed lists the session's record keys once: a re-seed removes the section
    # keys the unfinished seed left that this state doesn't hold, and a session
    # holding no entry starts standing_used at the seeded Standing rows' highest
    # id, since no entry names another.
    if [ "$SESSION_SEED" = 1 ]; then
        rs_list "$s" record/ "$T/reseed-keys" || lib_die2 "cannot list session $s's record keys: $(lib_scrub < "$T/reseed-keys.err")"
        if ! jq -e 'any(.[]; startswith("record/entries/"))' "$T/reseed-keys" > /dev/null; then
            jq -c --slurpfile st "$T/next-state.json" \
                '.standing_used = ([($st[0].standing // [])[] | .standing[1:] | tonumber] | max // 0)' \
                "$T/meta.now" > "$T/meta.seeded" && mv "$T/meta.seeded" "$T/meta.now" || lib_die2 "jq failed"
        fi
    fi
    # The live holdings as the session keeps them, pushed heads included (the
    # parsed live record has them stripped): each row's head is carried forward
    # by Worker, and CORE_PUSHED_* sets one.
    if [ -s "$T/live.json" ] && [ -s "$T/live.json.state" ]; then
        jq -c '.holdings // []' "$T/live.json.state" > "$T/live-holdings.json" || lib_die2 "jq failed"
    else
        echo '[]' > "$T/live-holdings.json"
    fi
    for pair in $RS_SECTIONS; do
        field=${pair%%:*} key=${pair#*:}
        if jq -e --arg f "$field" 'has($f)' "$T/next-state.json" > /dev/null; then
            jq -c --arg f "$field" '.[$f]' "$T/next-state.json" > "$T/sec.new"
            LIVE_SEC=$( [ -s "$T/live.json" ] && jq -cS --arg f "$field" 'if has($f) then .[$f] else empty end' "$T/live.json")
            # Standing is compared with the key as the session stores it, not
            # as the reader normalized it: a row whose stored form isn't the
            # normal form (a blank Source kept as `"source": ""`) is written
            # back in it, and a row already in it is left byte for byte.
            if [ "$field" = standing ] && [ -s "$T/live.json" ] && [ -s "$T/live.json.state" ]; then
                LIVE_SEC=$(jq -cS 'if has("standing") then .standing else empty end' "$T/live.json.state")
            fi
            if [ "$field" = holdings ]; then
                jq -c --slurpfile live "$T/live-holdings.json" --arg set "$CORE_PUSHED_SET" --arg t "$CORE_PUSHED_TOPIC" --arg h "$CORE_PUSHED_HEAD" \
                    --arg iset "$CORE_IDENTITY_SET" --arg it "$CORE_IDENTITY_TOPIC" --argjson ij "$CORE_IDENTITY_JSON" '
                    ($live[0] | map(select((.pushed_head // "") != "") | {(.worker): .pushed_head}) | add // {}) as $p
                    | ($live[0] | map(select((.identity // {}) != {}) | {(.worker): .identity}) | add // {}) as $i
                    | map(. as $r | (if $set == "1" and $r.worker == $t then $h else ($p[$r.worker] // "") end) as $v
                          | if $v == "" then del(.pushed_head) else . + {pushed_head: $v} end
                          | (if $iset == "1" and $r.worker == $it then $ij else ($i[$r.worker] // {}) end) as $w
                          | if $w == {} then del(.identity) else . + {identity: $w} end)' "$T/sec.new" > "$T/sec.merged" \
                    || lib_die2 "jq failed"
                mv "$T/sec.merged" "$T/sec.new"
                LIVE_SEC=$( [ -s "$T/live.json" ] && jq -cS '.' "$T/live-holdings.json")
            fi
            if [ -z "$STALE" ] && [ -n "$LIVE_SEC" ] && [ "$LIVE_SEC" = "$(jq -cS . "$T/sec.new")" ]; then
                continue
            fi
            "$KOTO" context add "$s" "record/$key" --from-file "$T/sec.new" < /dev/null > /dev/null 2> "$T/k.err" \
                || { echo "$PROG: the session write failed part way, at record/$key: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
        elif { [ -s "$T/live.json" ] && jq -e --arg f "$field" 'has($f)' "$T/live.json" > /dev/null; } \
            || { [ -n "${RESEED:-}" ] && jq -e --arg key "record/$key" 'index($key) != null' "$T/reseed-keys" > /dev/null; }; then
            "$KOTO" context remove "$s" "record/$key" < /dev/null > /dev/null 2> "$T/k.err" \
                || { echo "$PROG: the session write failed part way, removing record/$key: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
        fi
    done
    jq -c --arg w "$(jq -r '.written' "$T/next-state.json")" --arg u "$CORE_STANDING_USED" '.written = $w | .pending = false
        | if $u == "" then . else .standing_used = ([(.standing_used | if type == "number" then . else 0 end), ($u | tonumber)] | max) end' \
        "$T/meta.now" > "$T/meta.next" || lib_die2 "jq failed"
    "$KOTO" context add "$s" record/meta --from-file "$T/meta.next" < /dev/null > /dev/null 2> "$T/k.err" \
        || { echo "$PROG: the session write failed part way, at record/meta: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
    core_unlock
}

# core_write_host <json-file>: replace the run's record/host with the object in
# <json-file>, the host facts state-stored-set.sh --host merged and checked (PRD R14,
# R17). Only state-stored-set.sh calls it, which a structure test holds; it writes
# no section and no entry, since host facts never leave the host. Exits 10 when
# the session holds no record (no record/meta), 11 when the write fails, 2 when
# a read fails.
core_write_host() {
    local s=${RS_SESSION:-$SESSION} d
    [ -n "$s" ] || lib_die2 "record/host needs the run's session"
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-host.XXXXXX") || lib_die2 "mktemp failed"
    rs_key "$s" record/meta "$d/meta"
    case $? in
        0) ;;
        1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
    esac
    "$KOTO" context add "$s" record/host --from-file "$1" < /dev/null > /dev/null 2> "$d/k.err" \
        || { echo "$PROG: the record/host write failed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    rm -rf "$d"
}

# core_write_authority <lines-file>: append the JSON lines in <lines-file> to
# the run's record/authority.jsonl, the entries of what the run held and since
# when (DESIGN-coordinator-authority-on-resume.md, Decision 4). Append-only:
# the key is read and written whole under the record's write lock, so two
# appends never lose one another, and no line already there is changed. Needs
# AUTHORITY_WRITER=1, which only authority-refresh.sh sets (exit 65 without
# it). An empty file writes nothing. Exits 10 when the session holds no record
# (no record/meta), 12 when the lock isn't had within CORE_LOCK_WAIT, 11 when
# the write fails, 2 when a read fails.
core_write_authority() {
    local s=${RS_SESSION:-$SESSION} d
    [ "$AUTHORITY_WRITER" = 1 ] || { echo "$PROG: refused: record/authority.jsonl changes only through authority-refresh.sh" >&2; exit 65; }
    [ -n "$s" ] || lib_die2 "record/authority.jsonl needs the run's session"
    [ -s "$1" ] || return 0
    jq -e . "$1" > /dev/null 2>&1 || lib_die2 "the authority entries aren't JSON lines"
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-authority.XXXXXX") || lib_die2 "mktemp failed"
    rs_key "$s" record/meta "$d/meta"
    case $? in
        0) ;;
        1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
    esac
    core_lock "$s"
    rs_key "$s" record/authority.jsonl "$d/old"
    case $? in
        0) ;;
        1) : > "$d/old" ;;
        *) core_unlock; rm -rf "$d"; lib_die2 "cannot read session $s's record/authority.jsonl" ;;
    esac
    { grep . "$d/old"; cat "$1"; } > "$d/next"
    "$KOTO" context add "$s" record/authority.jsonl --from-file "$d/next" < /dev/null > /dev/null 2> "$d/k.err" \
        || { echo "$PROG: the record/authority.jsonl write failed: $(lib_scrub < "$d/k.err")" >&2; core_unlock; rm -rf "$d"; exit 11; }
    core_unlock
    rm -rf "$d"
}

# core_compat_meta <session>: the run's template_compat and
# template_fingerprint as a JSON object for record/meta, from coord-log.sh
# compat: the compat the table beside the run's plugin lists its fingerprint
# at. A table never renumbers a fingerprint (check-template-compat.sh), so that
# is the compat the run was compiled at. {} when the fingerprint can't be read
# or the table doesn't list it: the record then says nothing rather than
# something wrong, and a reader falls back to the table as before.
core_compat_meta() {
    local c f
    read -r c _ f <<EOF
$(bash "$HERE/coord-log.sh" compat --session "$1" < /dev/null 2> /dev/null)
EOF
    if [[ $c =~ ^[1-9][0-9]*$ ]] && [[ $f =~ ^[0-9a-f]{64}$ ]]; then
        jq -nc --argjson c "$c" --arg f "$f" '{template_compat: $c, template_fingerprint: $f}'
    else
        echo '{}'
    fi
}

# core_write_meta <session> <jq filter> [jq args...]: rewrite the run's
# record/meta with <filter> applied, for the fields a takeover keeps there
# (driver, takeover, takeover_done; DESIGN-coordinate-successor-continues.md),
# and the run chain (sessions, lineage;
# DESIGN-coordinator-succession-context-breakdown.md).
# Every other write keeps them, since core_write_session changes only written,
# pending and standing_used, and the filter keeps standing_used as it is. One
# key replaced whole, and never while a write holds it
# pending. Only coordinate-open.sh calls it, and state-open.sh for the run
# chain after a seed it made. Exits 10 the session holds no
# record; 12 its record is being written; 65 the filter failed; 11 the write
# failed; 2 a read failed.
core_write_meta() {
    local s=$1 f=$2 d
    shift 2
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-meta.XXXXXX") || lib_die2 "mktemp failed"
    core_lock "$s"
    rs_key "$s" record/meta "$d/meta"
    case $? in
        0) ;;
        1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
    esac
    jq -e '.pending != true' "$d/meta" > /dev/null 2>&1 \
        || { rm -rf "$d"; echo "$PROG: refused: session $s's record is being written" >&2; exit 12; }
    jq -c "$@" "$f" "$d/meta" > "$d/next" 2> /dev/null \
        || { rm -rf "$d"; echo "$PROG: refused: the record/meta filter failed" >&2; exit 65; }
    "$KOTO" context add "$s" record/meta --from-file "$d/next" < /dev/null > /dev/null 2> "$d/k.err" \
        || { echo "$PROG: the record/meta write failed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    core_unlock
    rm -rf "$d"
}

# core_carry_withdraw <to>: remove record/meta from the run a carry wrote into
# when the carry didn't land (shirabe#1257), so it holds no record and a later
# start never takes its copy for the record; the keys copied before it stay,
# unread. It lives here because only the write core removes a record/ key (a
# structure test holds every other script to that). Only coordinate-open.sh
# calls it, before cancelling that run. Returns
# 0 removed or never written; 1 the listing or the removal failed.
core_carry_withdraw() {
    local d rc=0
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-withdraw.XXXXXX") || return 1
    rs_list "$1" record/meta "$d/keys" || { rm -rf "$d"; return 1; }
    if jq -e 'index("record/meta") != null' "$d/keys" > /dev/null; then
        "$KOTO" context remove "$1" record/meta < /dev/null > /dev/null 2>&1 || rc=1
    fi
    rm -rf "$d"
    return $rc
}

# core_write_pushed: set one holding's pushed head (CORE_PUSHED_TOPIC,
# CORE_PUSHED_HEAD: 40 hex, or empty to clear it) by rewriting record/holdings
# alone, the one key that keeps it. The head is no field of the state, so the
# state, its written time and every other key stay as they are, and none of the
# state's checks apply: no live re-read, validation or visibility read
# (shirabe#1094, #1095). Only state-write.sh calls it, for --pushed-head with
# no state file. One key replaced whole is never seen half written, so the write
# needs no pending mark. Exits 65 on a malformed head or a topic no holding
# has; 10 when the run has no found record or the session holds none; 11 when
# the write fails; 2 when a read fails. Prints the session holding the record.
core_write_pushed() {
    local s=${RS_SESSION:-$SESSION} d
    [[ $CORE_PUSHED_HEAD =~ ^([0-9a-f]{40})?$ ]] || { echo "$PROG: refused: a pushed head is 40 hex, or empty to clear it" >&2; exit 65; }
    lib_run_found || { echo "$PROG: refused: the run has no found record" >&2; exit 10; }
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-pushed.XXXXXX") || lib_die2 "mktemp failed"
    # Under the record's write lock, so a whole-state write can't land
    # between this read of record/holdings and its write.
    core_lock "$s"
    rs_key "$s" record/holdings "$d/holdings"
    case $? in
        0) ;;
        1) rs_key "$s" record/meta "$d/meta"
           case $? in
               1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
               0) rm -rf "$d"; echo "$PROG: refused: no holding's Worker is $CORE_PUSHED_TOPIC" >&2; exit 65 ;;
           esac
           rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/holdings" ;;
    esac
    jq -e --arg t "$CORE_PUSHED_TOPIC" 'type == "array" and any(.[]; .worker == $t)' "$d/holdings" > /dev/null 2>&1 \
        || { rm -rf "$d"; echo "$PROG: refused: no holding's Worker is $CORE_PUSHED_TOPIC" >&2; exit 65; }
    jq -c --arg t "$CORE_PUSHED_TOPIC" --arg h "$CORE_PUSHED_HEAD" '
        map(if .worker == $t then (if $h == "" then del(.pushed_head) else . + {pushed_head: $h} end) else . end)' \
        "$d/holdings" > "$d/holdings.new" || { rm -rf "$d"; lib_die2 "jq failed"; }
    # The step's shared read is forgotten before the write and once it lands,
    # as core_write forgets it.
    rs_once_drop
    if [ "$(jq -cS . "$d/holdings")" != "$(jq -cS . "$d/holdings.new")" ]; then
        "$KOTO" context add "$s" record/holdings --from-file "$d/holdings.new" < /dev/null > /dev/null 2> "$d/k.err" \
            || { echo "$PROG: the record/holdings write failed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
        rs_once_drop
    fi
    core_unlock
    rm -rf "$d"
    printf '%s\n' "$s"
}

# core_identity_load <topic> <file>: take the identity state-write.sh
# --identity names, a JSON object kept cleaned (state-schema.jq
# identity_clean: a member that fails its shape is dropped, the rest kept);
# {} clears the kept one. Exits 65 when the file doesn't hold a JSON object.
core_identity_load() {
    jq -e 'type == "object"' "$2" > /dev/null 2>&1 \
        || { echo "$PROG: refused: an identity is a JSON object, {} to clear it" >&2; exit 65; }
    CORE_IDENTITY_JSON=$(jq -c -L "$HERE" 'include "state-schema"; identity_clean' "$2") || lib_die2 "jq failed"
    CORE_IDENTITY_SET=1 CORE_IDENTITY_TOPIC=$1
}

# core_write_identity: set one holding's worker identity (CORE_IDENTITY_TOPIC,
# CORE_IDENTITY_JSON, {} to clear it) by rewriting record/holdings alone, as
# core_write_pushed sets a pushed head: the state, its written time and every
# other key and row stay as they are. Its exit codes are core_write_pushed's.
core_write_identity() {
    local s=${RS_SESSION:-$SESSION} d
    lib_run_found || { echo "$PROG: refused: the run has no found record" >&2; exit 10; }
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-identity.XXXXXX") || lib_die2 "mktemp failed"
    core_lock "$s"
    rs_key "$s" record/holdings "$d/holdings"
    case $? in
        0) ;;
        1) rs_key "$s" record/meta "$d/meta"
           case $? in
               1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
               0) rm -rf "$d"; echo "$PROG: refused: no holding's Worker is $CORE_IDENTITY_TOPIC" >&2; exit 65 ;;
           esac
           rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/holdings" ;;
    esac
    jq -e --arg t "$CORE_IDENTITY_TOPIC" 'type == "array" and any(.[]; .worker == $t)' "$d/holdings" > /dev/null 2>&1 \
        || { rm -rf "$d"; echo "$PROG: refused: no holding's Worker is $CORE_IDENTITY_TOPIC" >&2; exit 65; }
    jq -c --arg t "$CORE_IDENTITY_TOPIC" --argjson i "$CORE_IDENTITY_JSON" '
        map(if .worker == $t then (if $i == {} then del(.identity) else . + {identity: $i} end) else . end)' \
        "$d/holdings" > "$d/holdings.new" || { rm -rf "$d"; lib_die2 "jq failed"; }
    rs_once_drop
    if [ "$(jq -cS . "$d/holdings")" != "$(jq -cS . "$d/holdings.new")" ]; then
        "$KOTO" context add "$s" record/holdings --from-file "$d/holdings.new" < /dev/null > /dev/null 2> "$d/k.err" \
            || { echo "$PROG: the record/holdings write failed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
        rs_once_drop
    fi
    core_unlock
    rm -rf "$d"
    printf '%s\n' "$s"
}

# core_write_rotation <key> <json-file>: a discipline rotation's own key,
# record/rotation (its window, host and predecessor) or record/reasoning (what
# it leaves the next rotation), written whole. They describe the rotation, not
# its rows, so they are no section and the state a reader is handed never
# carries them.
# Only state-stored-set.sh writes them, with STATE_WRITER=1 (the structure test
# holds it there); the caller has checked the value. Exits 65 refused (not the
# state writer, another key, or not discipline scope); 10 the session holds no
# record (no record/meta); 11 the write failed; 2 a read failed.
core_write_rotation() {
    local key=$1 s=${RS_SESSION:-$SESSION} d
    case "$key" in record/rotation|record/reasoning) ;; *) echo "$PROG: refused: $key is not a rotation key" >&2; exit 65 ;; esac
    [ "$STATE_WRITER" = 1 ] || { echo "$PROG: refused: $key changes only through state-stored-set.sh" >&2; exit 65; }
    [ "$SCOPE" = discipline ] || { echo "$PROG: refused: $key belongs to a discipline rotation" >&2; exit 65; }
    [ -n "$s" ] || lib_die2 "$key needs the run's session"
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-rotation.XXXXXX") || lib_die2 "mktemp failed"
    rs_key "$s" record/meta "$d/meta"
    case $? in
        0) ;;
        1) rm -rf "$d"; echo "$PROG: refused: session $s holds no record" >&2; exit 10 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $s's record/meta" ;;
    esac
    rs_once_drop
    "$KOTO" context add "$s" "$key" --from-file "$2" < /dev/null > /dev/null 2> "$d/k.err" \
        || { echo "$PROG: the $key write failed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    rs_once_drop
    rm -rf "$d"
}

# core_flush_window <to> <errfile>: close a carry's write window with
# `koto session flush <to>`, trying again when the push fails on its way to
# the bucket (shirabe#1955). A failed push leaves koto's batch open and the
# window's adds in <to>'s local copy, so the flush alone is retried, never an
# add. koto's own split decides what a retry can clear, read from the `code`
# of the JSON object koto prints (core_flush_retryable): only a push the
# bucket didn't take for want of reaching it (`push_owed` with any reason but
# `credentials_rejected`) and a lookup that couldn't finish
# (`session_lookup_failed`) are tried again; every other code (a
# `session_conflict` needs `koto session resolve`, a `store_mismatch` or a
# migrated session refuses every write) fails on its first try. A koto that
# prints no code (0.51.0 and older answer a failed flush with text) is read
# by its message as before. A retry runs after each pause in
# CORE_FLUSH_PAUSES, seconds, default "2 5 10": four tries in all. koto's
# last output is left in <errfile>. Returns 0 flushed, 1 not.
CORE_FLUSH_PAUSES=${CORE_FLUSH_PAUSES:-2 5 10}
core_flush_window() {
    local to=$1 err=$2 p
    for p in $CORE_FLUSH_PAUSES -; do
        "$KOTO" session flush "$to" < /dev/null > "$err" 2>&1 && return 0
        core_flush_retryable "$err" || return 1
        [ "$p" = - ] && return 1
        sleep "$p"
    done
}

# core_koto_object <file>: the last line of <file> that parses as a JSON
# object carrying a string `code`, compact on one line; nothing when there is
# none. koto prints its error object on stdout as one line; anything else in
# <file> (warnings on stderr) is passed over.
core_koto_object() {
    jq -cR 'fromjson? | objects | select(.code | type == "string")' "$1" 2> /dev/null | tail -n 1
}

# core_flush_retryable <errfile>: 0 when the failed flush whose output is in
# <errfile> may clear on a retry, 1 when it can't (see core_flush_window).
core_flush_retryable() {
    local obj code reason
    obj=$(core_koto_object "$1")
    if [ -n "$obj" ]; then
        code=$(jq -r '.code' <<< "$obj")
        reason=$(jq -r '.reason // "" | strings' <<< "$obj")
        case "$code" in
            push_owed) [ "$reason" != credentials_rejected ] ;;
            session_lookup_failed) return 0 ;;
            *) return 1 ;;
        esac
        return
    fi
    ! grep -q 'session conflict:\|session_migrated\|session_bound_elsewhere' "$1"
}

# core_koto_why <errfile>: koto's failure in <errfile>, scrubbed, for a
# message that stops on it. When koto's object carries a `code`, the line
# leads with it, then the `owed` objects it lists (each `object`, and its
# `key` when it names one), then koto's `error`; otherwise it is the scrubbed
# text as koto printed it.
core_koto_why() {
    local obj
    obj=$(core_koto_object "$1")
    if [ -n "$obj" ]; then
        jq -r '"code " + .code
            + (if (.owed | type) == "array" and (.owed | length) > 0
               then "; owed: " + ([.owed[] | if type == "object" then ((.object // "?" | tostring) + (if .key then " " + (.key | tostring) else "" end)) else tostring end] | join(", "))
               else "" end)
            + (if .error then "; " + (.error | tostring) else "" end)' <<< "$obj" | lib_scrub
        return
    fi
    lib_scrub < "$1"
}

# core_carry_check <dir>: check that the values core_carry read are JSON, in one
# jq start however many there are, and collect the Standing ids the entries
# name. <dir>/checked has a line a key, in the order they were read: the file
# in <dir> holding its value, a space and the key. Marker n, <dir>/m.<n>, is the
# string `<mark> <n> <1 when the n-th key is an entry, else 0>`. jq reads files
# given together as one stream, so a value cut short could be completed by the
# next file's. The markers stop that: one goes before each value and one after
# the last, each on its own line, and a value passes only when the next marker
# in order follows it at the top level. A value that runs on swallows or breaks
# that marker, one jq can't parse ends the stream, and one that is empty or
# ends in null or false has the marker turned down, so the last marker accepted
# names the first bad value, and the rest go unread. What passes
# is what `jq -e .` passes on the file alone: one or more JSON values, the last
# of them neither null nor false. xargs starts as many `cat`s as a long list of
# files needs to fit the command line. Returns 0 with the ids on stdout, one a
# line; 1 with the bad key on stdout; 2 when a command failed.
core_carry_check() {
    local d=$1 n=0 f k e mark rc at
    # mktemp's random suffix, so no value in the record can hold a marker.
    mark="carry-mark-${d##*.}"
    : > "$d/files"
    while IFS=' ' read -r f k; do
        n=$((n + 1)) e=0
        case "$k" in record/entries/*) e=1 ;; esac
        printf '\n"%s %d %d"\n' "$mark" "$n" "$e" > "$d/m.$n" || return 2
        printf 'm.%d\n%s\n' "$n" "$f" >> "$d/files" || return 2
    done < "$d/checked"
    printf '\n"%s %d 0"\n' "$mark" "$((n + 1))" > "$d/m.$((n + 1))" || return 2
    printf 'm.%d\n' "$((n + 1))" >> "$d/files" || return 2
    (cd "$d" && xargs cat < files > stream) || return 2
    jq -rn --arg mark "$mark " 'label $done
        | foreach inputs as $v ({n: 0, ok: true, entry: false};
            if ($v | type == "string" and startswith($mark)) then
                ($v[($mark | length):] | split(" ")) as $m
                | if .ok and $m[0] == "\(.n + 1)" then {n: (.n + 1), ok: false, entry: ($m[1] == "1"), at: true}
                  else {stop: true} end
            else .at = false | .ok = ($v != null and $v != false) end;
            if .stop then break $done
            elif .at then "at \(.n)"
            elif .entry then $v | .text? // empty | strings | scan("^(s[1-9][0-9]*)") | "id " + .[0][1:]
            else empty end)' "$d/stream" > "$d/marks" 2> /dev/null
    rc=$?
    at=$(sed -n 's/^at //p' "$d/marks" | tail -n 1)
    # jq exits 5 on input it can't parse. Any other failure, a full disk among
    # them, says nothing about a value.
    case $rc in 0|5) ;; *) return 2 ;; esac
    [ -n "$at" ] || return 2
    [ "$at" -eq "$((n + 1))" ] || { sed -n "${at}s/^[^ ]* //p" "$d/checked" || return 2; return 1; }
    [ "$rc" -eq 0 ] || return 2
    sed -n 's/^id //p' "$d/marks" || return 2
}

# core_carry <from> <to> [<carrier>] [<chain>]: copy a record, its state and its
# account, from run <from> into the new run <to> on this host: every record/
# and legs/ key (PRD R12; Decision 6), and what an earlier takeover set aside
# (coord/set-aside.json), but three. record/standing is copied without its
# parent-word rows, which are the source's own parent's word: this run may have
# another parent, so a narrowing or rule row one of them lifted is in force
# again here until its own parent lifts it. record/meta is written fresh
# (below), with <chain>'s `sessions` and `lineage` (a JSON object, the run
# chain the opener reads from the source) when given, so the chain lands in
# that one write. And given <carrier>, the name of the Claude session carrying it,
# record/run is copied with the carrier's own coordinator row when the
# source's names anyone else (lib_carrier_row: the row a `--run coordinator`
# write makes, `told` and `pending` rows dropped), so the row lands with the
# copy and the writers' driver check passes the carrier's writes after it;
# then it prints `carrier_row=<carrier>` once the carry has landed, for the
# opener to post that write's entry. The source is read through the seam, so it
# passes every check a read makes: it assembles and reads back as this scope's
# record (SCOPE, NAME) under state-schema.jq's rules, and holds only
# well-formed pushed heads. The target must hold no record. Every key is read
# and checked before any is written: its name against the session store's
# names and its value (JSON, or for record/posted/<n> a comment URL on an issue
# or pull request, the item an outward entry was posted on), so a refusal or a
# failed read writes nothing into the new run. The JSON check is one jq over
# all those values (core_carry_check) but record/run's, which has its own, so a long
# record starts no more of them than a short one (shirabe#3022); a key the loop
# stops at is reported only once the values read before it have passed, so the
# first key at fault is the one named. Each key is then copied from the file
# its read left, one get and one add per key: koto has no multi-key context
# read (koto#512) or write. Outside a tick, koto's cloud backend pushes
# the key, the manifest and the state file on every add, which is where a long
# record's carry spent its time (shirabe#1337), so on a koto with `koto session
# flush` (0.31.0 and later; requires.tsv's mode:carry record), read once from
# its --help as the takeover reads `koto init --help`, the adds go in a write
# window: each runs with KOTO_WRITE_WINDOW set to <to> on that command only,
# and one `koto session flush <to>` pushes them together. On an older koto the
# adds run without it, each pushing as before. record/meta goes last, after the
# flush and outside the window, with the source's written time and
# a standing_used no lower than any Standing id the source's meta, entries or
# rows name (read from the entries as they are checked, so no extra call):
# until it lands the new run holds no record, so a carry cut short, its flush
# included, leaves nothing a start would resume, and the next start carries
# again. The flush is tried again on a failure a retry can clear
# (core_flush_window); one that still fails exits 11 with koto's last message,
# as a failed add does. Only
# coordinate-open.sh calls it, which a structure test holds. Exits 10 the
# source holds no record; 12 it was being written; 65 refused (the reason on
# stderr); 11 a write failed; 2 a read failed.
core_carry() {
    local from=$1 to=$2 carrier=${3:-} chain=${4:-'{}'} d k n f b rc secs help win= crow= why= whyrc=65
    jq -e 'type == "object"' <<< "$chain" > /dev/null 2>&1 || chain='{}'
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-carry.XXXXXX") || lib_die2 "mktemp failed"
    rs_session_read "$d/rec" "$from" "$SCOPE" "$NAME"; rc=$?
    case $rc in
        0) ;;
        4) lib_scrub < "$d/rec.err" >&2; rm -rf "$d"; exit 10 ;;
        12) lib_scrub < "$d/rec.err" >&2; rm -rf "$d"; exit 12 ;;
        65) echo "$PROG: refused: session $from's record doesn't read back as this scope's:" >&2; lib_scrub < "$d/rec.err" >&2; rm -rf "$d"; exit 65 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $from's record" ;;
    esac
    rs_key "$to" record/meta "$d/to-meta"
    case $? in
        1) ;;
        0) rm -rf "$d"; echo "$PROG: refused: session $to already holds a record" >&2; exit 65 ;;
        *) rm -rf "$d"; lib_die2 "cannot read session $to's record/meta" ;;
    esac
    rs_list "$from" record/ "$d/rk" && rs_list "$from" legs/ "$d/lk" && rs_list "$from" coord/set-aside.json "$d/ak" || { rm -rf "$d"; lib_die2 "cannot list session $from's keys"; }
    secs=" $(for p in $RS_SECTIONS; do printf 'record/%s ' "${p#*:}"; done)"
    jq -r '.[]' "$d/rk" "$d/lk" "$d/ak" > "$d/keys" || { rm -rf "$d"; lib_die2 "jq failed"; }
    # Key n's value is kept in $d/v.n until the writes below, and listed in
    # $d/checked for the one JSON check after the loop. A key the loop itself
    # refuses or can't read ends it, with the reason kept in $why.
    : > "$d/checked"
    n=0
    while IFS= read -r k; do
        case "$k" in
            record/meta) continue ;;
            # A rotation's window and its reasoning go with it on a restart,
            # and so do the entries of what the run held and since when.
            record/host|record/rotation|record/reasoning|record/authority.jsonl) ;;
            record/entries/*|record/posted/*|record/archive/*) [[ $k =~ ^record/(entries|posted|archive)/[0-9]{6}$ ]] || { why="refused: session $from holds a key named $k"; break; } ;;
            record/*) case "$secs" in *" $k "*) ;; *) why="refused: session $from holds a key named $k, not one of the session store's"; break ;; esac ;;
            legs/*) [[ $k =~ ^legs/[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$ ]] || { why="refused: session $from holds a key named $k"; break; } ;;
        esac
        n=$((n + 1))
        "$KOTO" context get "$from" "$k" < /dev/null > "$d/v.$n" 2> "$d/k.err" || { why="cannot read $k: $(lib_scrub < "$d/k.err")" whyrc=2; break; }
        case "$k" in
            record/posted/*)
                [[ $(cat "$d/v.$n") =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(issues|pull)/[1-9][0-9]*#issuecomment-[0-9]+$ ]] \
                    || { why="refused: $k isn't a comment URL on an issue or a pull request"; break; } ;;
            # Checked here, as it was read, before the carrier's row goes in.
            record/run)
                jq -e . "$d/v.$n" > /dev/null 2>&1 || { why="refused: $k isn't JSON"; break; }
                lib_carrier_row "$d/v.$n" "$d/v.$n.carrier" "$carrier" "$(date -u +%Y-%m-%dT%H:%MZ)"
                case $? in
                    0) mv "$d/v.$n.carrier" "$d/v.$n" || { why="cannot keep the carrier's row" whyrc=2; break; }
                       crow=$carrier ;;
                    1) ;;
                    *) why="refused: $k isn't a JSON array"; break ;;
                esac ;;
            *)
                # jq skips a byte order mark at the start of its input only, so
                # a value that begins with one is checked without it.
                f=v.$n b=
                IFS= read -r -n 3 b < "$d/v.$n"
                case "$b" in $'\xef\xbb\xbf'*) f=c.$n; tail -c +4 "$d/v.$n" > "$d/$f" || { rm -rf "$d"; lib_die2 "cannot keep $k"; } ;; esac
                printf '%s %s\n' "$f" "$k" >> "$d/checked" || { rm -rf "$d"; lib_die2 "cannot keep $k"; } ;;
        esac
    done < "$d/keys"
    # The ids the entries name go to standing_used below.
    core_carry_check "$d" > "$d/used"
    case $? in
        0) ;;
        1) k=$(cat "$d/used"); rm -rf "$d"; echo "$PROG: refused: $k isn't JSON" >&2; exit 65 ;;
        *) rm -rf "$d"; lib_die2 "cannot check session $from's values" ;;
    esac
    [ -z "$why" ] || { rm -rf "$d"; echo "$PROG: $why" >&2; exit "$whyrc"; }
    # The JSON check is done, the entries' ids are collected and nothing is
    # written yet, so rows a copy is to leave behind can be dropped here, from
    # the key's $d/v.n: earlier, the check would judge the rewritten value.
    # The source's parent-word rows are the ones left behind: they are its own
    # parent's word. The writes below read v.n even where the check read c.n.
    # The record's reader takes a key's first value, so the first is what is
    # looked at and kept; a key holding no such row keeps the source's bytes.
    # A malformed row isn't judged here: it is carried as it was.
    n=$(sed -n 's/^[vc]\.\([0-9]*\) record\/standing$/\1/p' "$d/checked") || { rm -rf "$d"; lib_die2 "cannot find record/standing among the values read"; }
    if [ -n "$n" ]; then
        jq -se '.[0] | any(arrays[]; type == "object" and .kind == "parent-word")' "$d/v.$n" > /dev/null 2> "$d/k.err"
        case $? in
            0) jq -sc '.[0] | map(select((type == "object" and .kind == "parent-word") | not))' "$d/v.$n" > "$d/v.$n.kept" 2> "$d/k.err" && mv "$d/v.$n.kept" "$d/v.$n" \
                   || { b=$(lib_scrub < "$d/k.err"); rm -rf "$d"; lib_die2 "cannot leave the parent-word rows out of record/standing: $b"; } ;;
            1) ;;
            *) b=$(lib_scrub < "$d/k.err"); rm -rf "$d"; lib_die2 "cannot look for parent-word rows in record/standing: $b" ;;
        esac
    fi
    # Every key passed: copy them in the order they were read, in a write
    # window when this koto has one.
    help=$("$KOTO" session flush --help < /dev/null 2> /dev/null) || help=
    case "$help" in *"koto session flush"*) win=$to ;; esac
    n=0
    while IFS= read -r k; do
        [ "$k" = record/meta ] && continue
        n=$((n + 1))
        if [ -n "$win" ]; then
            KOTO_WRITE_WINDOW=$win "$KOTO" context add "$to" "$k" --from-file "$d/v.$n"
        else
            "$KOTO" context add "$to" "$k" --from-file "$d/v.$n"
        fi < /dev/null > /dev/null 2> "$d/k.err" \
            || { echo "$PROG: the carry into $to failed at $k: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    done < "$d/keys"
    # The window closes before anything else asks koto about <to>: a command
    # on it without the variable would push the window's writes itself. koto
    # may say why a flush failed on either stream.
    if [ -n "$win" ]; then
        core_flush_window "$to" "$d/k.err" \
            || { echo "$PROG: the carry into $to failed closing its write window: $(core_koto_why "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    fi
    # The highest of the source's own standing_used, the ids the entries name
    # and the Standing rows': the next id in the new run is above all of them.
    # The new run's own template compat, never the source's: the two may run
    # different templates. Before standing_used, in the order a seed leaves.
    jq -c --rawfile e "$d/used" --slurpfile m "$d/rec.meta" --argjson tc "$(core_compat_meta "$to")" --argjson ch "$chain" '
        {scope, store: "session", written, pending: false} + $tc
        + {standing_used: ([($m[0].standing_used | if type == "number" then . else 0 end),
                            ($e | split("\n")[] | select(. != "") | tonumber),
                            ((.standing // [])[] | .standing[1:] | tonumber)] | max)}
        + ($ch | {sessions, lineage} | with_entries(select(.value != null)))' \
        "$d/rec.state" > "$d/meta" || { rm -rf "$d"; lib_die2 "jq failed"; }
    "$KOTO" context add "$to" record/meta --from-file "$d/meta" < /dev/null > /dev/null 2> "$d/k.err" \
        || { echo "$PROG: the carry into $to failed at record/meta: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
    rm -rf "$d"
    [ -z "$crow" ] || printf 'carrier_row=%s\n' "$crow"
}

# core_fit_carried <session>: make what koto's fence copied into this
# successor readable here. The fence copies the predecessor's keys as they
# are, without the checks core_carry makes, and by then the predecessor drives
# no more, so a record one row of which this version can't read would leave
# the takeover stuck halfway with the predecessor's questions behind it
# (tsukumogami/shirabe#2844). Each row and key this version reads stays as
# written, but a Standing parent-word row: that is the predecessor's own
# parent's word, which core_carry leaves behind too, so it is dropped here, and
# its entry keeps what it said. Each one it can't read is moved out of the
# record into the context key coord/set-aside.json, an array of
# {key, name, value}, never dropped and never reinterpreted:
#   - a section's row that state-schema.jq refuses, alone or beside the rows
#     kept before it (an unknown column, a value of another shape, a missing
#     required cell), and a holding's malformed pushed_head by itself;
#   - a section that isn't a list, and a record/ key this version doesn't
#     know. A decisions section keeps a `next` above every id it named;
#   - a leg key that isn't an object, or names another request or leg than its
#     own key, an unknown state, or a field that isn't a string (a field it
#     lacks is no reason: dispatch-common.sh's dc_leg_get serves it); and a
#     wait_target wait-target.sh can't read, with leg_consumed.
# An absent cell the schema lets be blank reads as blank, and an absent
# section as one with no rows, as everywhere. record/meta gets this scope, a
# `written` time and `pending: false` when it lacks them: no writer is left to
# finish a write the fence cut short, and `meta:pending` says the last one may
# be half made. The entries, the rotation, the reasoning, the authority
# entries, the brief input and telemetry/ are left alone: their readers take
# each as it stands.
# The set-aside key is written first and record/meta last, so one cut short is
# finished by the next call, which keeps what the first set aside. Prints
# everything set aside for this session, `<section>:<name>` comma-separated,
# or nothing. Only coordinate-open.sh calls it, with dispatch-common.sh sourced
# for a leg key's states and fields. Exits 12 another writer holds
# the record; 65 the record still doesn't read; 11 a write failed; 2 a read
# failed.
core_fit_carried() {
    local s=$1 d k n=0 p
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-fit.XXXXXX") || lib_die2 "mktemp failed"
    core_lock "$s"
    : > "$d/keys"
    for p in record/ legs/ wait_target coord/set-aside.json; do
        rs_list "$s" "$p" "$d/list" && jq -r '.[] | select(test("^record/(entries|posted|archive)/") | not)' "$d/list" >> "$d/keys" \
            || { rm -rf "$d"; lib_die2 "cannot list session $s's $p keys"; }
    done
    : > "$d/all"
    while IFS= read -r k; do
        "$KOTO" context get "$s" "$k" < /dev/null > "$d/v" 2> "$d/k.err" || { rm -rf "$d"; lib_die2 "cannot read $k: $(lib_scrub < "$d/k.err")"; }
        jq -c -Rs --arg k "$k" '{key: $k, value: (. as $t | try fromjson catch $t)}' "$d/v" >> "$d/all" || { rm -rf "$d"; lib_die2 "jq failed"; }
    done < "$d/keys"
    jq -c -s -L "$HERE" --arg kind "$SCOPE" --arg name "$NAME" --arg now "$(lib_now)" --arg secs "$RS_SECTIONS" \
        --arg re "$DC_RE_LEG_STATE" --arg lf "$DC_LEG_FIELDS" '
        include "state-schema";
        def base: {scope: {kind: $kind, name: $name}, written: $now};
        def good: try (normalize_state([]) | true) catch false;
        def bare($f): if $f == "holdings" then map(if type == "object" then del(.pushed_head, .identity) else . end) else . end;
        def reads($f): . as $v | base + {($f): ($v | bare($f))} | good;
        def rowname($f): (if type == "object"
            then [{holdings: (.worker // .unit), run: .key, standing: .standing, work: .item, decisions: .decision,
                   deferrals: .deferral, side_effects: .action, reversals: .reversed, holds: .on}[$f] | strings, (numbers | tostring)][0]
            else null end) // "";
        # A row list, each row kept when it reads beside those kept before it.
        def fit_rows($f; reads_with): . as $rows
            | reduce range(length) as $i ({keep: [], drop: []};
                ($rows[$i]) as $r
                | (if $f == "holdings" and ($r | type) == "object" and ($r | has("pushed_head"))
                       and ($r.pushed_head // "" | type == "string" and test("^([0-9a-f]{40})?$") | not)
                   then {row: ($r | del(.pushed_head)), part: $r.pushed_head} else {row: $r} end) as $c
                | (.keep + [$c.row]) as $try
                | if ($try | reads_with)
                  then .keep = $try | if $c | has("part") then .drop += [{name: "\($r | rowname($f)).pushed_head", value: $c.part}] else . end
                  else .drop += [{name: (($r | rowname($f)) | if . == "" then "row\($i + 1)" else . end), value: $r}] end);
        def ids: [.. | objects | .decision? | (numbers, (strings | select(test("^[0-9]{1,6}$")) | tonumber))];
        def fit_decisions: . as $d
            | ([$d | if type == "object" then .next else empty end | numbers | floor | select(. < 1000000)] + [$d | ids[] + 1] + [1] | max) as $next
            | ([$d | if type == "object" then .entries else empty end | arrays][0] // []) as $rows
            | ($rows | fit_rows("decisions"; . as $e | base + {decisions: {next: $next, entries: $e}} | good)) as $f
            | ({next: $next, entries: $f.keep}) as $plain
            | if ($d | type) != "object" then {value: $plain, drop: [{name: "all", value: $d}]}
              else ($plain + ($d | with_entries(select(.key == "archived" or .key == "kept")))) as $whole
                | (if base + {decisions: $whole} | good then $whole else $plain end) as $value
                | {$value, drop: ($f.drop + (if ($value | del(.entries)) == ($d | del(.entries)) then []
                    else [{name: "fields", value: ($d | del(.entries))}] end))} end;
        ($secs | split(" ") | map(split(":") | {("record/" + .[1]): .[0]}) | add) as $field
        | (map({(.key): .value}) | add // {}) as $in
        | reduce (.[] | select(.key != "coord/set-aside.json")) as $k ({set: {}, drop: [], aside: []};
            $k.key as $key | $field[$key] as $f
            | (if $f == "standing" and ($k.value | type) == "array"
               then $k.value | map(select((type == "object" and .kind == "parent-word") | not)) else $k.value end) as $v
            | if $v == $k.value then . else .set[$key] = $v end
            | if $f == "decisions" then
                (if $v | reads($f) then . else ($v | fit_decisions) as $r
                    | .set[$key] = $r.value | .aside += [$r.drop[] | . + {key: $key}] end)
              elif $f != null then
                (if ($v | type) != "array" then .drop += [$key] | .aside += [{key: $key, name: "all", value: $v}]
                 elif ($v | reads($f)) and ($f != "holdings"
                     or all($v[]; (.pushed_head // "") | type == "string" and test("^([0-9a-f]{40})?$"))) then .
                 else ($v | fit_rows($f; reads($f))) as $r
                    | .set[$key] = $r.keep | .aside += [$r.drop[] | . + {key: $key}] end)
              elif $key == "record/meta" then
                (if ($v | type) == "object" then $v else {} end) as $m
                | ($m + {scope: base.scope, pending: false}
                    | if (.written | type) == "string" then . else .written = $now end
                    | if (.standing_used | type) == "number" then .
                      else .standing_used = ([0] + [$in["record/standing"] | arrays[] | objects | .standing | strings
                          | select(test("^s[0-9]{1,6}$")) | .[1:] | tonumber] | max) end) as $n
                | if $n == $v then .
                  # Only standing_used is missing: a reader derives it from the
                  # rows, so it is written only when parent-word rows, whose
                  # ids stay spent, are dropped from them.
                  elif $n == ({pending: false} + $m + {standing_used: $n.standing_used}) then
                    (if any($in["record/standing"] | arrays[] | objects; .kind == "parent-word") then .set[$key] = $n else . end)
                  else .set[$key] = $n
                    | .aside += [(if ($v | type) != "object" then {name: "all"} elif $m.scope != $n.scope then {name: "scope"}
                          elif $m.pending == true then {name: "pending"} else {name: "fields"} end) + {key: $key, value: $v}] end
              elif $key == "record/host" then
                (if ($v | type) == "object" then . else .drop += [$key] | .aside += [{key: $key, name: "all", value: $v}] end)
              elif $key == "record/rotation" or $key == "record/reasoning" or $key == "record/authority.jsonl" then .
              elif $key | startswith("record/") then .drop += [$key] | .aside += [{key: $key, name: "all", value: $v}]
              elif $key | test("^legs/[^/]+/[^/]+$") then
                ($key | split("/")) as $n
                | (if ($v | type) == "object" and ($v.request // $n[1]) == $n[1] and ($v.leg // $n[2]) == $n[2]
                       and ($v.state | . == null or (type == "string" and test($re)))
                       and all(("topic", ($lf | split(" ")[])) as $f | $v[$f]; . == null or type == "string")
                   then . else .drop += [$key] | .aside += [{key: $key, name: "all", value: $v}] end)
              elif $key == "wait_target" then
                (if ($v | type) == "object" and ($v.path | type) == "string"
                       and ($v.path != "leg" or (($v.request | type == "string" and test("^[a-z0-9_][a-z0-9_-]{0,63}$"))
                            and ($v.leg | type == "string" and test("^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$"))))
                   then . else .drop += ["leg_consumed", $key] | .aside += [{key: $key, name: "all", value: $v}] end)
              else . end)
        | . as $out
        # Every section together, as a reader takes them.
        | if (reduce ($field | to_entries[]) as $e (base;
                ($out.set[$e.key] // (if ($out.drop | index($e.key)) then null else $in[$e.key] end)) as $v
                | if $v == null then . else .[$e.value] = ($v | if $e.value == "holdings" then bare("holdings") else . end) end) | good)
          then . else error("the fitted record does not read") end
        # What an earlier takeover set aside and nobody has settled stays, and
        # each item keeps a label of its own, which set-aside.sh settles it by.
        | def item: type == "object" and (.key | type) == "string" and (.name | type) == "string";
          $in["coord/set-aside.json"] as $was
        | .aside += (if $was == null then [] elif ($was | type) != "array" then [{key: "coord/set-aside.json", name: "all", value: $was}]
                     else [$was[] | select(item | not) | {key: "coord/set-aside.json", name: "item", value: .}] end)
        | .all = (reduce (.aside[] | .name |= .[0:80]) as $a ([$was | arrays[] | select(item)]; . as $have
                | if any($have[]; .key == $a.key and .value == $a.value and (.name == $a.name or (.name | startswith($a.name + "-")))) then .
                  else . + [first(($a.name, (range(2; 10000) | "\($a.name)-\(.)")) as $n | ($a + {name: $n})
                      | aside_label as $l | select(any($have[]; aside_label == $l) | not))] end) | sort)
        | .names = [.all[] | aside_label]' \
        "$d/all" > "$d/fit" 2> "$d/k.err" \
        || { echo "$PROG: refused: session $s's carried record couldn't be made readable: $(lib_scrub < "$d/k.err" | head -3)" >&2; rm -rf "$d"; exit 65; }
    if [ "$(jq '(.aside | length) + (.set | length)' "$d/fit")" != 0 ]; then
        if [ "$(jq '.aside | length' "$d/fit")" != 0 ]; then
            jq -c '.all' "$d/fit" > "$d/v"
            core_fit_put "$s" coord/set-aside.json "$d"
        fi
        while IFS= read -r k; do
            [ -n "$k" ] || continue
            "$KOTO" context exists "$s" "$k" < /dev/null > /dev/null 2>&1 || continue
            "$KOTO" context remove "$s" "$k" < /dev/null > /dev/null 2> "$d/k.err" \
                || { echo "$PROG: $k, set aside, couldn't be removed: $(lib_scrub < "$d/k.err")" >&2; rm -rf "$d"; exit 11; }
        done <<EOF
$(jq -r '.drop[]' "$d/fit")
EOF
        while IFS= read -r k; do
            [ -n "$k" ] || continue
            jq -c --arg k "$k" '.set[$k]' "$d/fit" > "$d/v"
            core_fit_put "$s" "$k" "$d"
        done <<EOF
$(jq -r '.set | (keys - ["record/meta"])[], (if has("record/meta") then "record/meta" else empty end)' "$d/fit")
EOF
    fi
    core_unlock
    jq -r '.names | join(",")' "$d/fit"
    rm -rf "$d"
}
# core_fit_put <session> <key> <dir>: core_fit_carried's write of <dir>/v.
core_fit_put() {
    "$KOTO" context add "$1" "$2" --from-file "$3/v" < /dev/null > /dev/null 2> "$3/k.err" && return 0
    echo "$PROG: the write of $2 into $1 failed: $(lib_scrub < "$3/k.err")" >&2
    rm -rf "$3"
    exit 11
}

# core_validate <state-file> [<out>]: the state's JSON checked by
# state-schema.jq's normalize_state, with the repositories the host can't show
# public ($PRIVATE), before anything is written; <out>, when given, gets the
# state in the normal form a reader is handed. A state that breaks a rule is
# refused with the module's `refused: ` message (exit 65).
core_validate() {
    if jq -L "$HERE" --arg private "$PRIVATE" 'include "state-schema";
            normalize_state($private | split(",") | map(select(. != "")))' "$1" > "${2:-/dev/null}" 2> "$T/schema.err" < /dev/null; then
        return 0
    fi
    grep -q 'refused: ' "$T/schema.err" || lib_die2 "state-schema.jq failed: $(lib_scrub < "$T/schema.err")"
    echo "$PROG: refused: $(sed -n 's/.*refused: //p' "$T/schema.err" | head -1 | lib_scrub)" >&2
    [ -z "$PRIVATE" ] || echo "$PROG: private, or unreadable from the public host $REPO: $PRIVATE" >&2
    exit 65
}

# core_import <state-file> <entries-file> [<rotation-file>]: the legacy
# importer's write of a GitHub record's state, as its own parser read it, into
# the run's session, which must hold no record/meta. The state passes
# core_validate whole before any key is written; each section key is then
# written whole (a section the state doesn't hold loses its key), each entry in
# <entries-file>, a JSON array of {n, stamp, kind, text} numbered from 1, as
# record/entries/<n> (an entry key numbered past the last is removed), a
# `decisions` entry with its marker record/archive/<n> as state-entry.sh writes
# one (a marker on any other number is removed), and at
# discipline scope <rotation-file>, {start, end, host_repo, predecessor: null},
# as record/rotation. record/meta is left to core_import_meta, which the
# importer calls last, so an import cut short leaves no record and the next
# start imports again, rewriting the same keys. Both need IMPORT_WRITER=1.
# Exits 65 refused (the reason on stderr); 11 a write failed; 2 a read failed.
core_import() {
    local s=${RS_SESSION:-$SESSION} pair field key n
    core_import_open "$s"
    PRIVATE=
    core_validate "$1"
    jq -e 'type == "array" and (to_entries | all(.key as $i | .value | type == "object"
            and keys == ["kind", "n", "stamp", "text"] and .n == $i + 1
            and (.stamp | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
            and (.kind | type == "string" and test("^[a-z][a-z-]*$")) and (.text | type) == "string"))' "$2" > /dev/null 2>&1 \
        || { echo "$PROG: refused: the entries are not a list of {n, stamp, kind, text} numbered from 1" >&2; exit 65; }
    if [ "$SCOPE" = discipline ]; then
        [ -n "${3:-}" ] && jq -e --arg r "$REPO" 'type == "object" and keys == ["end", "host_repo", "predecessor", "start"]
                and .predecessor == null and .host_repo == $r and (.start | type) == "string" and (.end | type) == "string"' "$3" > /dev/null 2>&1 \
            && lib_valid_date "$(jq -r .start "$3")" && lib_valid_date "$(jq -r .end "$3")" \
            && [ ! "$(jq -r .end "$3")" \< "$(jq -r .start "$3")" ] \
            || { echo "$PROG: refused: a discipline import needs its rotation, {start, end, host_repo, predecessor: null}" >&2; exit 65; }
    fi
    rs_list "$s" record/ "$T/keys" || lib_die2 "cannot list session $s's record keys: $(lib_scrub < "$T/keys.err")"
    for pair in $RS_SECTIONS; do
        field=${pair%%:*} key=${pair#*:}
        if jq -e --arg f "$field" 'has($f)' "$1" > /dev/null; then
            jq -c --arg f "$field" '.[$f]' "$1" > "$T/sec"
            core_import_add "$s" "record/$key" "$T/sec"
        elif jq -e --arg k "record/$key" 'index($k) != null' "$T/keys" > /dev/null; then
            core_import_remove "$s" "record/$key"
        fi
    done
    n=$(jq length "$2")
    for i in $(jq -r 'keys[]' "$2"); do
        jq -c --argjson i "$i" '.[$i]' "$2" > "$T/entry"
        if [ "$(jq -r .kind "$T/entry")" = decisions ]; then
            jq -c '{n}' "$T/entry" > "$T/marker"
            core_import_add "$s" "record/archive/$(printf '%06d' $((i + 1)))" "$T/marker"
        fi
        core_import_add "$s" "record/entries/$(printf '%06d' $((i + 1)))" "$T/entry"
    done
    for key in $(jq -r --argjson n "$n" '.[] | select(test("^record/entries/[0-9]{6}$")) | select((ltrimstr("record/entries/") | tonumber) > $n)' "$T/keys"); do
        core_import_remove "$s" "$key"
    done
    # A marker an earlier, cut-short import left on an entry this one doesn't
    # write as a decisions entry.
    for key in $(jq -r --slurpfile e "$2" '[$e[0][] | select(.kind == "decisions") | .n] as $d
            | .[] | select(test("^record/archive/[0-9]{6}$")) | select((ltrimstr("record/archive/") | tonumber) as $m | $d | index($m) | not)' "$T/keys"); do
        core_import_remove "$s" "$key"
    done
    [ "$SCOPE" != discipline ] || core_import_add "$s" record/rotation "$3"
}

# core_import_meta <state-file>: the import's last write, record/meta with the
# state's scope and written time and the run's template compat; from then the
# session holds the record. Just before it, coord/source.json reading session,
# as the run's find leaves it: the resume candidate (state-read.sh
# rs_resume_candidate) resumes or carries only a holder whose source reads
# session, and a run whose first tick never came would otherwise read as
# holding no record to the next start while its find, and every later run's,
# counts it as the record's holder (shirabe#2557). Its `imported: true` is the
# import's carry marker: with record/meta, coord-log.sh run-facts reads the
# record as found before the find has run, as it reads a takeover's carry.
# Nothing else writes the marker, and the find writes the key again, without
# it, on its first tick.
core_import_meta() {
    local s=${RS_SESSION:-$SESSION}
    core_import_open "$s"
    jq -nc '{source: "session", reason: "imported: the legacy importer read the record into this session", imported: true}' > "$T/source" || lib_die2 "jq failed"
    core_import_add "$s" coord/source.json "$T/source"
    jq -c --argjson tc "$(core_compat_meta "$s")" '{scope, store: "session", written, pending: false} + $tc' "$1" > "$T/meta" || lib_die2 "jq failed"
    core_import_add "$s" record/meta "$T/meta"
}

# core_import_open <session>: the checks both import writes make first: the
# importer's flag, and a session holding no record/meta.
core_import_open() {
    [ "$IMPORT_WRITER" = 1 ] || { echo "$PROG: refused: only the legacy importer imports a record" >&2; exit 65; }
    [ -n "$1" ] || lib_die2 "the import needs the run's session"
    T=$(mktemp -d "${TMPDIR:-/tmp}/state-import.XXXXXX") || lib_die2 "cannot make a temporary directory"
    trap 'rm -rf "$T" ${CORE_CLEANUP:+"$CORE_CLEANUP"}' EXIT
    CORE_TRAP_DEPTH=$BASH_SUBSHELL
    rs_key "$1" record/meta "$T/meta.now"
    case $? in
        1) ;;
        0) echo "$PROG: refused: session $1 already holds a record" >&2; exit 65 ;;
        *) lib_die2 "cannot read session $1's record/meta: $(lib_scrub < "$T/meta.now.err")" ;;
    esac
}
core_import_add() { # core_import_add <session> <key> <file>
    "$KOTO" context add "$1" "$2" --from-file "$3" < /dev/null > /dev/null 2> "$T/k.err" \
        || { echo "$PROG: the import into $1 failed at $2: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
}
core_import_remove() { # core_import_remove <session> <key>
    "$KOTO" context remove "$1" "$2" < /dev/null > /dev/null 2> "$T/k.err" \
        || { echo "$PROG: the import into $1 failed removing $2: $(lib_scrub < "$T/k.err")" >&2; exit 11; }
}

core_write() {
    # Every write but a seed goes to a run whose find sealed its record.
    if [ "$SESSION_SEED" != 1 ] && [ "$START_WRITER" != 1 ]; then
        lib_run_found || { echo "$PROG: refused: the run has no found record" >&2; exit 10; }
    fi

    T=$(mktemp -d "${TMPDIR:-/tmp}/state-write.XXXXXX") || lib_die2 "cannot make a temporary directory"
    trap 'rm -rf "$T" ${CORE_CLEANUP:+"$CORE_CLEANUP"}' EXIT
    CORE_TRAP_DEPTH=$BASH_SUBSHELL

    # The next state, as the writer built it from the version it read (its
    # written time that version's), checked whole by state-schema.jq before the
    # live record is read: every rule but the private-repository scan, which
    # needs the visibility reads below and runs once they are made.
    jq -e 'type == "object"' "$STATE_FILE" > /dev/null 2>&1 \
        || { echo "$PROG: refused: the state file doesn't hold a JSON object" >&2; exit 65; }
    if [ "$(jq -c '.scope' "$STATE_FILE")" != "$(jq -nc --arg k "$SCOPE" --arg n "$NAME" '{kind: $k, name: $n}')" ]; then
        echo "$PROG: refused: the state is not a $SCOPE record for $NAME" >&2
        exit 65
    fi
    PRIVATE=
    core_validate "$STATE_FILE" "$T/parsed.json"

    # A pushed head (state-write.sh --pushed-head) is kept beside a holding
    # the record has.
    if [ "$CORE_PUSHED_SET" = 1 ]; then
        [[ $CORE_PUSHED_HEAD =~ ^([0-9a-f]{40})?$ ]] || { echo "$PROG: refused: a pushed head is 40 hex, or empty to clear it" >&2; exit 65; }
        jq -e --arg t "$CORE_PUSHED_TOPIC" 'any(.holdings[]; .worker == $t)' "$T/parsed.json" > /dev/null \
            || { echo "$PROG: refused: no holding's Worker is $CORE_PUSHED_TOPIC" >&2; exit 65; }
    fi
    # So is a worker identity (state-write.sh --identity).
    if [ "$CORE_IDENTITY_SET" = 1 ]; then
        jq -e --arg t "$CORE_IDENTITY_TOPIC" 'any(.holdings[]; .worker == $t)' "$T/parsed.json" > /dev/null \
            || { echo "$PROG: refused: no holding's Worker is $CORE_IDENTITY_TOPIC" >&2; exit 65; }
    fi
    if [ "$SESSION_SEED" = 1 ]; then
        BASE=$(jq -r '.written // ""' "$T/parsed.json")
        URL=${RS_SESSION:-$SESSION}
    else
        core_live
    fi

    # A public host never names a private repository: not in a Holdings Repo,
    # not in a Pull request link, not in a hold's or a pause's On or Until, not in a Side
    # effects Target (an owner/repo token, owner/repo#n, or a github.com URL),
    # and not in any other string of the state. A named repository the host can't read
    # (404) can't be shown public, so it is refused too. This finds the
    # repositories the state names and reads each one's visibility; the checks
    # below refuse a value naming any on the list (state-schema.jq's names_repo, the one
    # test of whether a cell names a repository, and scan_strings over every string).
    # A Standing row's Source is checked here only as the stored-set writer
    # read it for the row it writes (CORE_NOT_PUBLIC): a stored row is never
    # checked again, so a repository made private later can't make the record
    # unreadable.
    PRIVATE=
    if [ -n "$CORE_HOST_PRIVATE" ]; then
        HOST_PRIVATE=$CORE_HOST_PRIVATE
    else
        HOST_PRIVATE=$(gh api --method GET "repos/$REPO" --jq .private 2> /dev/null < /dev/null) || lib_die2 "cannot read $REPO's visibility"
    fi
    if [ "$HOST_PRIVATE" = false ]; then
        PRIVATE=$CORE_NOT_PUBLIC
        # A cell that holds only a repository (Side effects Target) is read for
        # any owner/repo token. Decisions text is prose, where "and/or" or
        # "CI/CD" is not a repository, so only its unambiguous forms count
        # there, as state-schema.jq's text_named_repos reads them for a record entry
        # too: a github.com/<owner>/<repo> link and <owner>/<repo>#<n>.
        jq -r -L "$HERE" 'include "state-schema";
            def clean: sub("\\.git$"; "") | sub("\\.+$"; "");
            def links: scan("github\\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)") | .[0] | clean;
            [ (.holdings[] | .repo, (.pull_request | pr_link_parts | .r)),
              ((.holds // [])[] | (.on | sub("#.*$"; "")),
                (.until | split(" ") | if .[0] == "merged" then (.[1] | sub("#.*$"; "")) elif .[0] == "tag" then .[1] else empty end)),
              ((.standing // [])[] | ((.on // "") | select(test("/")) | if startswith("release ") then split(" ")[1] else sub("#.*$"; "") end),
                ((.until // "") | split(" ") | if .[0] == "merged" then (.[1] | sub("#.*$"; "")) elif .[0] == "tag" then .[1] else empty end)),
              ((.side_effects[] | (.target // "")) | tostring
                | ( links,
                    (gsub("[A-Za-z][A-Za-z0-9+.-]*://[^\\s)\\]>]*"; " ")
                     | scan("(?:^|[\\s(\\[<,;:])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?=#[0-9]|[\\s)\\]>,;:]|$)") | .[0] | clean) )),
              (((.decisions.entries // [])[] | .[d_text_cols[]] // "") | tostring | text_named_repos[]),
              (. as $rec | state_secs[] | .key as $k | (($rec[$k] // [])[] | .[s_text_cols[$k][]] // "") | text_named_repos[]),
              (.. | strings | text_named_repos[]) ]
            | map(select(. != "")) | unique | .[]' "$T/parsed.json" > "$T/named" || lib_die2 "jq failed"
        while IFS= read -r r; do
            [[ $r =~ $RE_REPO ]] || { echo "$PROG: refused: $r is not owner/repo" >&2; exit 65; }
            [ "$r" = "$REPO" ] && continue
            if ! P=$(gh api --method GET "repos/$r" --jq .private 2> "$T/v.err" < /dev/null); then
                grep -q 'HTTP 404' "$T/v.err" || lib_die2 "cannot read $r's visibility"
                P=unreadable
            fi
            [ "$P" = false ] || PRIVATE="$PRIVATE${PRIVATE:+,}$r"
        done < "$T/named"
    fi

    # The named repositories the host can't show public are refused now, the
    # one rule the first check couldn't run.
    [ -z "$PRIVATE" ] || core_validate "$T/parsed.json" "$T/checked.json"
    # The state is always written with this script's own written time: the
    # time the coordinator's state carries is never trusted, because
    # state-confirm.sh reads it as proof a write came after an event. Once the
    # run has entered dispatch, deferrals already filed or closed are dropped
    # first.
    cp "$T/parsed.json" "$T/next.json"
    if lib_dispatched && lib_drop_disposed "$T/parsed.json" "$T/dropped.json"; then
        mv "$T/dropped.json" "$T/next.json"
    fi
    # The new written time differs from the one this state was edited from,
    # so a writer that read the same version is refused when this lands.
    # Written times are to the second: a write landing in the second of the
    # version it replaces waits for the next.
    local now try
    for try in 1 2 3 4; do
        now=$(lib_now)
        [ "$now" != "$BASE" ] && break
        [ "$try" -lt 4 ] || lib_die2 "the clock didn't move past the record's written time, $BASE"
        sleep 1
    done
    jq --arg w "$now" '.written = $w' "$T/next.json" > "$T/next-state.json" || lib_die2 "jq failed"
    # A step's shared read (state-read.sh rs_once_begin) is the record as it
    # was before this write: forget it, so a read after the write is live. It
    # is forgotten again once the write lands, since a reader running beside
    # this one (the pass's settle and legs) may have read in between.
    rs_once_drop
    core_write_session "$T/next-state.json"
    rs_once_drop
    printf '%s\n' "$URL"
}
