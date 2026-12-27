# state-read.sh -- the one reader of a coordinator record's state. A library:
# `. "$HERE/state-read.sh"` after state-common.sh (it needs the facts
# lib_facts sets). Run as a script, it also prints one read (see Usage).
#
# Every script that needs the record's state reads it here. The record lives in
# the coordinator's own koto session, one key per section (record/holdings,
# record/deferrals, record/side-effects, record/reversals, record/decisions,
# record/holds, record/run, record/standing, record/work; a section the record
# doesn't hold has no key), with record/meta naming its scope and written time;
# a discipline rotation also keeps its window and reasoning in record/rotation
# and record/reasoning. The record is assembled from those keys and handed out
# as state-schema.jq's normalize_state gives it, so every caller gets the same
# JSON from one state. record/meta is read before and after the sections, and
# the read is taken again, up to three times, while a write is part way through
# (meta marked pending, or the two meta reads differing). The session read is
# the run's (SESSION), or RS_SESSION when a caller names another, as the tests
# do with the override flags.
#
#   rs_record <out> [<fields>]
#       The run's record. With <fields> (state fields separated by spaces,
#       such as "holdings deferrals"), only those sections; without, all
#       nine. Each is got directly, with no record/ listing, so the read's
#       koto calls don't grow with the record's entries (shirabe#1308,
#       #1315). Under rs_once_begin it is answered from the step's read
#       when that read covers it. A field the record has no section for is
#       refused (2).
#       Writes <out> (the record, normalize_state's JSON),
#       <out>.state (the keys as assembled, pushed heads included),
#       <out>.pushed (the pushed heads, {worker topic: sha}), <out>.identity
#       (the kept worker identities, {worker topic: identity}), <out>.meta
#       (record/meta as the read found it, standing_used included) and
#       <out>.err (the read's stderr, or the rule the state breaks).
#       Returns 0 read; 2 the read failed; 4 the session holds no record/meta
#       (session-absent, the reason in <out>.err); 12 the session record was
#       still being written after three re-reads (record-changed); 65 the
#       session's record is another scope's or breaks a rule of
#       state-schema.jq.
#   rs_record_api <out> [<session> [<fields>]]
#       The record of <session> ($SESSION when not given), its scope, name and
#       host from that run's facts (coord-log.sh run-facts), for the land check
#       and the merge, which name the session they read; only <fields>'
#       sections when given, and from the step's read (rs_once_begin) when it
#       holds that session's record and covers them. Writes <out> and its
#       side files, for the caller's own scratch directory to clean up.
#       Returns 0 read; 2 the read failed or the record breaks a rule.
#   rs_facts <parsed-record> <topic>
#       Prints one holding's facts, from a record rs_record or rs_record_api
#       parsed: {topic, unit, repo, pull_request, number, branch, verified_head,
#       phase, dispatch_status, return_path, holds, pauses}. holds are the Holds
#       rows on the holding's pull request; pauses the Standing pause and
#       go-ahead rows pause-read.sh reads. It adds pushed_head when the holding
#       keeps one. Returns 0 printed; 1 no holding has that topic; 2 the record
#       couldn't be read.
#   rs_carry_bound <run-start-minute>
#       Prints, of the Deferrals rows in the JSON array on stdin, the earliest
#       minute of a carry dated before the run start, the bound the
#       chain-start walk needs; nothing when no carry is. Returns 1 when the
#       rows can't be read.
#   rs_once_begin <dir> [<fields>]
#       One record read per step (shirabe#1094, #1095). Creates <dir> and
#       exports RS_ONCE=<dir> and RS_ONCE_FIELDS=<fields>. From then on
#       rs_record, in this process and in every script it runs (they inherit
#       both), answers from one read of the run's record: the first rs_record
#       assembles the record's keys into <dir>, and the rest take their files
#       from there. With <fields> the step's read is of those sections only,
#       and serves every read of some of them, each handed only the sections
#       it asked for; a whole read in such a step is made live (shirabe#1315).
#       Without <fields> the step's read is the whole record, which serves
#       every read. A read of another record (another session, scope or
#       name), or of a section the step's read doesn't hold, is made live, as
#       without RS_ONCE, and a read that fails is never kept. Returns 2 when
#       <dir> can't be made.
#
#       What this bounds is the number of reads a step makes, not the cost of
#       one. An assembly is still one koto call per section key, and two for
#       an absent one (koto has no multi-key get), and the reconcile deadlines stay 8 and 12
#       seconds rather than growing with the record. On koto's cloud backend
#       each call is a bucket round trip of 0.3 to 1 s, so there the calls are
#       the cost, and a step that reads the record more than once can pass a
#       30-second action limit (shirabe#1156). A deadline that grew with the
#       record would instead let a slow read hide a hung one.
#   rs_once_drop
#       Forgets the step's read, so the next read is live. state-write-core.sh
#       calls it before it writes and again once the write lands, so nothing in
#       the step reads the record as it was before the step's own write, not
#       even a reader running beside the writer; a read still out when the
#       write came, a timed-out read's surviving child among them, lands where
#       no later read looks. Without RS_ONCE it does nothing.
#
# Usage (as a script):
#   state-read.sh --session S --record
#   state-read.sh --session S --facts <topic>
#   state-read.sh --session S --host
#   state-read.sh --session S --meta
#   state-read.sh --session S --run
#   state-read.sh --run --workspace W --session S
#   state-read.sh --meta --workspace W --session S
#   state-read.sh --predecessors [--workspace W] --session S
#   state-read.sh --candidate --scope roadmap|discipline --name N --hash H [--today YYYY-MM-DD]
#                    (the opener, before any session of its own: rs_resume_candidate)
#   state-read.sh --scope roadmap|discipline --name N --repo O/R --facts <topic>|--record
#                    (tests: RS_SESSION names the session holding the record)
#
# A person reads the state through koto's own view of the session (`koto
# context get` on its record/ keys); --record prints the record as rs_record
# hands it to every reader (normalize_state's JSON, one line), and refuses a
# record that breaks a rule of state-schema.jq (65, the rule on stderr, naming
# the row: `standing.s3: ...`); --host prints record/host, the object
# rs_host reads; --meta prints record/meta as it stands, pending or not, or
# {} when the session holds none (coordinate-open.sh reads a run's driver
# and takeover fields there). --run prints record/run, the Run section's rows
# as one JSON array, or [] when the record holds no Run section; it needs no
# found record, so it reads a run whose find hasn't sealed one (a candidate
# before its start, a carry before its find). It is the one read of the Run
# `role` row (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1). A
# read that fails, or a key that isn't an array, exits 2 with nothing on
# stdout, never as an empty section, so a failed read can't pass for a run
# with no role.
#
# --run --workspace W reads the same key of a session in another workspace's
# part of koto's cloud bucket, where it is (`koto --workspace W context list`
# and `context get`), writing nothing: an import's source before `koto
# session import` (coordinate-open.sh). Presence comes from the listing, since
# `context get` exits the same for a missing key and an unreadable bucket.
# --meta --workspace W reads record/meta there the same way, printing {} when
# the source holds none: the import judges the source's template by the
# fingerprint record/meta names before koto copies anything.
#
# --predecessors prints the runs S continues, one name a line, nothing for
# none: koto's continues relation (the names under S's koto/links/continues/
# keys: a takeover, an import's copy), a discipline rotation's predecessor
# (record/rotation's `predecessor`), the run a carry, takeover or successor
# start joined S to (S's coord/predecessor, which coordinate-open.sh writes
# beside chain/parent), and, for a run opened before that join, a run a carry
# linked S to (a koto/links/dispatched-by/ key naming a run of S's own scope,
# coordinate-<slug>-<stamp>; a dispatcher is another scope's run). It is the
# one reader that names a run's predecessors, here or,
# with --workspace W, where the source is.
#
# With --workspace, a read koto refuses (workspace_needs_cloud on the local
# backend, workspace_not_found, session_not_found, invalid_workspace, or any
# other code koto gives) exits 3, printing `refused=<code>` on stdout and
# koto's message on stderr; any other failed read exits 2. Neither is ever
# printed as role-less or as no predecessor.
#
# Exit codes (as a script): 0 printed; 1 no holding has that topic; 2 a read
# failed; 3 (--workspace) koto refused the read; 4 the session holds no
# record/meta; 12 the session record was still being written; 64 usage; 65
# (--record) the record is another scope's or breaks a rule of
# state-schema.jq.
#
# Requires: bash 3.2+, jq, koto, and state-common.sh, state-schema.jq,
# coord-log.sh and pause-read.sh beside this file.

RS_LOADED=1
# The session store's section keys, as `<state field>:<key under record/>`
# pairs (docs/designs/DESIGN-coordinator-session-record.md, Decision 3).
# A section the record doesn't hold has no key.
RS_SECTIONS="holdings:holdings deferrals:deferrals side_effects:side-effects reversals:reversals decisions:decisions holds:holds run:run standing:standing work:work"
# Every section's state field, the whole record's read.
RS_FIELDS_ALL="holdings deferrals side_effects reversals decisions holds run standing work"
# How long a reader waits before re-reading a session record a write is part way
# through, in seconds; tests set 0.
RS_RETRY_PAUSE=${RS_RETRY_PAUSE:-1}
# How many seconds after a record write lock was taken a process may read as
# started and still be its holder (rs_lock_live): `ps` and the lock both keep
# whole seconds, and the host's clock can step.
RS_LOCK_SLACK=5

# The record's write lock (shirabe#2059). Every write that changes record/meta
# or a section key (state-write-core.sh core_lock) holds it from its read of
# record/meta to its last key, so two writers never both pass the compare on
# the written time. It is a file in the session's own directory, the path
# `koto session dir` prints for the session name, so every writer on the host
# finds the same one, and it holds its owner, `<pid> <epoch secs>`.
#
# rs_write_lock_path <session>: the lock's path. Returns 1 when koto can't
# name the session's directory.
rs_write_lock_path() {
    local d
    d=$("${KOTO:-${KOTO_BIN:-koto}}" session dir "$1" < /dev/null 2> /dev/null) && [ -n "$d" ] || return 1
    printf '%s/record-write.lock\n' "$d"
}

# rs_pid_started <pid>: the epoch second the process started, from how long ps
# says it has run ([[dd-]hh:]mm:ss). The clock is read before ps, so a slow ps
# never makes a start read late. Returns 1 when ps can't say.
rs_pid_started() {
    local now e re='^(([0-9]+)-)?(([0-9]+):)?([0-9]+):([0-9]+)$'
    now=$(date +%s)
    e=$(ps -o etime= -p "$1" 2> /dev/null) || return 1
    e=${e//[[:space:]]/}
    [[ $e =~ $re ]] || return 1
    echo $((now - (10#${BASH_REMATCH[2]:-0} * 86400 + 10#${BASH_REMATCH[4]:-0} * 3600 + 10#${BASH_REMATCH[5]} * 60 + 10#${BASH_REMATCH[6]})))
}

# rs_lock_live <lock path>: 0 when the lock is held by a live process, however
# long it has held it, or names no owner yet (its holder has made it and not
# written it, for at most a moment); 1 when there is no lock, or its holder is
# gone: no process has its id, or the one that has it started after the lock
# was taken, so the id was given out again. A start ps can't tell leaves the
# lock held: taking a live writer's lock would mix two writes, and waiting
# costs the caller a retry.
rs_lock_live() {
    local own pid at start
    [ -e "$1" ] || return 1
    own=$(cat -- "$1" 2> /dev/null) || own=
    [ -n "$own" ] || return 0
    pid=${own%% *} at=${own##* }
    case "$pid$at" in '' | *[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2> /dev/null || return 1
    start=$(rs_pid_started "$pid") || return 0
    [ "$start" -le $((10#$at + RS_LOCK_SLACK)) ]
}

# rs_write_locked <session>: 0 when a writer holds the session's record write
# lock, or the lock can't be found (a reader then waits, as before); 1 when no
# live writer holds it. A record/meta marked pending while no writer holds the
# lock was left by a writer that stopped part way: every writer marks it only
# while it holds the lock and clears it before letting go.
rs_write_locked() {
    local p
    p=$(rs_write_lock_path "$1") || return 0
    rs_lock_live "$p"
}

# rs_list <session> <prefix> <file>: the session's keys under <prefix>, koto's
# JSON array, into <file>. Returns 0 listed; 2 the listing failed or isn't an
# array (koto's reason appended to <file>.err). Presence is read from a listing,
# never from `context exists`: on koto's cloud backend an exists of a missing key
# retries its 404 for about a second, and a record has several absent sections.
rs_list() {
    local k=${KOTO:-${KOTO_BIN:-koto}}
    "$k" context list "$1" --prefix "$2" < /dev/null > "$3" 2>> "$3.err" || return 2
    jq -e 'type == "array"' "$3" > /dev/null 2>> "$3.err" || return 2
}

# rs_key <session> <key> <file>: a key's content into <file>. Returns 0 read; 1
# the key is absent; 2 a read failed (koto's reason appended to <file>.err).
rs_key() {
    local k=${KOTO:-${KOTO_BIN:-koto}}
    : > "$3.keys.err"
    rs_list "$1" "$2" "$3.keys" || { cat "$3.keys.err" >> "$3.err"; return 2; }
    jq -e --arg key "$2" 'index($key) != null' "$3.keys" > /dev/null || return 1
    "$k" context get "$1" "$2" < /dev/null > "$3" 2>> "$3.err" || return 2
}

# rs_assemble <meta-file> <section-dir>: the record as the state's JSON,
# the scope and written time from meta and one field per section file present.
rs_assemble() {
    local m=$1 d=$2 pair field
    jq '{scope: .scope, written: .written}' "$m" > "$d/.acc" || return 1
    for pair in $RS_SECTIONS; do
        field=${pair%%:*}
        [ -f "$d/$field" ] || continue
        jq --arg f "$field" --slurpfile v "$d/$field" '. + {($f): $v[0]}' "$d/.acc" > "$d/.next" || return 1
        mv "$d/.next" "$d/.acc"
    done
    cat "$d/.acc"
}

# rs_session_state <session> <out> [<fields>]: the session's record, assembled
# from its keys into <out> as the state's JSON, with `written` from
# record/meta. record/meta is read before and after the section keys, and the
# whole read is taken again, up to three times, while meta is marked pending by
# a writer that holds the record's write lock (rs_write_locked) or the two meta
# reads differ: a write changes its sections between two meta writes. A
# pending mark no live writer holds the lock for is a stopped writer's, read
# past. Returns 0 assembled; 2 a read failed or a key isn't one JSON document;
# 4 the session holds no record/meta (session-absent), the reason in <out>.err;
# 12 the record was still being written after three re-reads.
#
# <fields>, when given, is a space-separated list of state fields (holdings,
# deferrals, ...): only those sections are read. Without it all nine are.
# Either way each section is got directly, and the record/ listing, which
# names every entry key, is never made. A get that fails is told apart from an
# absent section by a listing of that one key, so the read's calls don't grow
# with the entries (shirabe#1308, #1315).
rs_session_state() {
    local s=$1 out=$2 only=${3:-} try k=${KOTO:-${KOTO_BIN:-koto}}
    : > "$out.err"
    for try in 0 1 2 3; do
        [ "$try" -eq 0 ] || sleep "$RS_RETRY_PAUSE"
        # record/meta is got directly; only a get that fails lists the key, to
        # tell a session with no record (absent) from a failed read. A record
        # that is there costs one koto call here, not two. A first get that
        # failed and a fallback that then reads the key is a read, and the
        # first get's error is dropped with it.
        if ! "$k" context get "$s" record/meta < /dev/null > "$out.m1" 2> "$out.m1.err"; then
            rs_key "$s" record/meta "$out.m1"
            case $? in
                0) ;;
                1) echo "${PROG:-state-read}: session-absent: session $s holds no record/meta; the record's state isn't on this host" >> "$out.err"; return 4 ;;
                *) cat "$out.m1.err" >> "$out.err"; return 2 ;;
            esac
        fi
        # -s, since jq without it runs nothing on an empty file and answers
        # for the last of two documents.
        jq -es 'if length != 1 then error("record/meta isn'"'"'t exactly one JSON document")
            else .[0] | type == "object" and (.written | type) == "string" end' "$out.m1" > /dev/null 2>> "$out.err" || return 2
        # A pending mark is a write part way through while a writer holds
        # the lock; with none holding it, the mark is a stopped writer's, and
        # the sections are read as they stand, each key whole, so the next
        # write can replace them and clear the mark.
        if [ "$(jq -r '.pending // false' "$out.m1")" = true ] && rs_write_locked "$s"; then
            continue
        fi
        rm -rf "$out.sec"; mkdir -p "$out.sec" || return 2
        # Every section is got directly, the whole record's nine or <fields>'
        # few: the record/ listing, which names every entry key, is never made
        # (shirabe#1315).
        rs_sections_direct "$s" "$out" "${only:-$RS_FIELDS_ALL}"
        case $? in 0) ;; 1) continue ;; *) return 2 ;; esac
        "$k" context get "$s" record/meta < /dev/null > "$out.m2" 2>> "$out.err" || return 2
        [ "$(jq -cS . "$out.m1")" = "$(jq -cS . "$out.m2")" ] || continue
        rs_assemble "$out.m1" "$out.sec" > "$out" 2>> "$out.err" || return 2
        return 0
    done
    echo "${PROG:-state-read}: record-changed: session $s's record was still being written after three re-reads" >> "$out.err"
    return 12
}

# rs_sections_direct <session> <out> <fields>: rs_session_state's read of only
# <fields>' sections into <out>.sec, each got directly. A get that fails lists
# that one key (its prefix names no entry): not listed is an absent section,
# listed is a failed read unless record/meta moved since <out>.m1, which a
# write that removed the key since does. Returns 0 read; 1 record/meta moved,
# so the caller reads again; 2 a read failed or a key isn't exactly one JSON
# document.
#
# The gets don't depend on each other, so they run together, as background
# jobs, and so do the listings of the ones that failed; each answer is then
# read in RS_SECTIONS order, so the outcome is the one a read making them in
# turn gives, and a get or listing past the section that decides it is made
# and ignored. One after another, a check's gets cost a koto call each, which
# on a loaded host outran koto's 30-second action limit (shirabe#1406). The
# closing record/meta get still follows them all.
rs_sections_direct() {
    local s=$1 out=$2 only=$3 pair field key pids= j rc= lrc= k=${KOTO:-${KOTO_BIN:-koto}}
    for pair in $RS_SECTIONS; do
        field=${pair%%:*}
        case " $only " in *" $field "*) ;; *) continue ;; esac
        "$k" context get "$s" "record/${pair#*:}" < /dev/null > "$out.sec/$field" 2> "$out.sec.err.$field" &
        pids="$pids $field:$!"
    done
    # rc holds `<field>:<exit status>` for each get.
    for j in $pids; do
        field=${j%%:*}
        wait "${j#*:}" && rc="$rc $field:0" || rc="$rc $field:$?"
    done
    # The listings of the gets that failed, together too; lrc as rc.
    pids=
    for pair in $RS_SECTIONS; do
        field=${pair%%:*}
        case "$rc " in *" $field:0 "*) continue ;; *" $field:"*) ;; *) continue ;; esac
        rm -f "$out.sec/$field"
        : > "$out.one.$field.err"
        rs_list "$s" "record/${pair#*:}" "$out.one.$field" &
        pids="$pids $field:$!"
    done
    for j in $pids; do
        field=${j%%:*}
        wait "${j#*:}" && lrc="$lrc $field:0" || lrc="$lrc $field:$?"
    done
    for pair in $RS_SECTIONS; do
        field=${pair%%:*} key=${pair#*:}
        case "$rc " in *" $field:"*) ;; *) continue ;; esac
        case "$rc " in *" $field:0 "*)
            jq -es --arg key "record/$key" 'if length == 1 then .[0] else error("\($key) isn'"'"'t exactly one JSON document") end' \
                "$out.sec/$field" > /dev/null 2>> "$out.err" || return 2
            continue ;;
        esac
        case "$lrc " in *" $field:0 "*) ;; *) cat "$out.one.$field.err" >> "$out.err"; return 2 ;; esac
        # Only jq's 1 says the key isn't listed; above that jq itself failed.
        jq -e --arg key "record/$key" 'index($key) != null' "$out.one.$field" > /dev/null 2>> "$out.err"
        case $? in 0) ;; 1) continue ;; *) return 2 ;; esac
        cat "$out.sec.err.$field" >> "$out.err"
        "$k" context get "$s" record/meta < /dev/null > "$out.m2" 2>> "$out.err" || return 2
        [ "$(jq -cS . "$out.m1")" = "$(jq -cS . "$out.m2")" ] && return 2
        return 1
    done
}

# rs_session_read <out> <session> <scope> <name> [<fields>]: the files
# rs_record writes: <out> the record as state-schema.jq's normalize_state
# gives it, <out>.state the keys as assembled (pushed heads included),
# <out>.pushed the pushed heads, {worker topic: sha}, <out>.identity the
# kept worker identities, {worker topic: identity}, and <out>.meta the
# record/meta the read was taken at. normalize_state is what gives every
# reader the same JSON for one state (PRD R19). With <fields>, only those
# sections are read (rs_session_state), checked and handed out: <out> holds
# no other section, so a caller never takes one it didn't read for empty.
# Returns rs_session_state's codes; 65 record/meta names another scope, or the
# state breaks a rule of state-schema.jq (the reason in <out>.err).
rs_session_read() {
    local out=$1 s=$2 scope=$3 name=$4 only=${5:-} rc f
    : > "$out.err"
    [ -n "$s" ] || { echo "${PROG:-state-read}: the session store needs the run's session" >> "$out.err"; return 2; }
    # A field the record has no section for would read as absent: refuse it.
    for f in $only; do
        case " $RS_SECTIONS " in *" $f:"*) ;; *)
            echo "${PROG:-state-read}: $f is not a section of the record" >> "$out.err"; return 2 ;;
        esac
    done
    rs_session_state "$s" "$out.state" "$only"; rc=$?
    cat "$out.state.err" >> "$out.err"
    [ $rc -eq 0 ] || return $rc
    cp "$out.state.m1" "$out.meta" || return 2
    if [ "$(jq -c '.scope' "$out.state")" != "$(jq -nc --arg k "$scope" --arg n "$name" '{kind: $k, name: $n}')" ]; then
        echo "${PROG:-state-read}: session $s's record/meta is for another scope than $scope:$name" >> "$out.err"
        return 65
    fi
    # A holding's last pushed head (PRD R17) is kept beside its row: 40 hex or
    # empty, never part of the state. It is read into <out>.pushed, {worker
    # topic: sha}.
    if ! jq -e '[(.holdings // [])[] | (.pushed_head // "")] | all(type == "string" and test("^([0-9a-f]{40})?$"))' "$out.state" > /dev/null 2>> "$out.err"; then
        echo "${PROG:-state-read}: session $s's record/holdings holds a pushed_head that isn't 40 hex" >> "$out.err"
        return 65
    fi
    jq '[(.holdings // [])[] | select((.pushed_head // "") != "") | {(.worker): .pushed_head}] | add // {}' "$out.state" > "$out.pushed" || return 2
    # A holding's worker identity is kept beside its row the same way, and read
    # into <out>.identity, {worker topic: identity}, each one cleaned
    # (state-schema.jq identity_clean): a member that fails its shape is left
    # out, never refused, and a holding left with none is absent.
    jq -L "$HERE" 'include "state-schema";
        [(.holdings // [])[] | select(has("identity")) | (.identity | identity_clean) as $i
         | select($i != {}) | {(.worker): $i}] | add // {}' "$out.state" > "$out.identity" || return 2
    if ! jq -L "$HERE" --arg only "$only" 'include "state-schema";
            if has("holdings") then .holdings |= map(del(.pushed_head, .identity)) else . end | normalize_state([])
            | if $only == "" then . else ($only | split(" ")) as $o
                | with_entries(select(.key == "scope" or .key == "written" or (.key as $k | $o | index($k)) != null)) end' \
            "$out.state" > "$out" 2> "$out.check"; then
        grep -q 'refused: ' "$out.check" || { cat "$out.check" >> "$out.err"; return 2; }
        echo "${PROG:-state-read}: session $s's record doesn't read back: $(sed -n 's/.*refused: //p' "$out.check" | head -1)" >> "$out.err"
        return 65
    fi
}

# rs_scope_sessions <scope> <name>: this host's coordinator sessions of the
# scope, coordinate-<slug>-<stamp> (the slug coord-log.sh slug derives, as
# coordinate-open.sh names them), that hold record/meta, one name per line,
# oldest stamp first. A child session is never one: a coordinator run is a root.
# A session koto answers isn't here (session_migrated, moved to another host
# by an import; session_not_found) holds no record here and is left out, and
# so is one rs_migrated says was imported elsewhere, which koto 0.32.0 and
# later still list and read here as the copy's read-only predecessor. Any
# other refused listing leaves it unknown whether the session holds a record,
# so it is never printed; with <unreadable-file> given, it is appended there
# as `<session><TAB><koto's reason>`, oldest first, and without it, it is left
# out as before. Returns 2 when the session list can't be read.
rs_scope_sessions() {
    local d s slug why
    slug=$(bash "$HERE/coord-log.sh" slug --scope "$1" --name "$2") || return 2
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    "${KOTO:-${KOTO_BIN:-koto}}" session list < /dev/null > "$d/list" 2> "$d/err" || { rm -rf "$d"; return 2; }
    jq -r --arg p "coordinate-$slug-" '.[] | select(.parent_workflow == null) | .id
        | select(startswith($p) and (ltrimstr($p) | test("^[0-9]{8}T[0-9]{6}Z$")))' "$d/list" \
        2> "$d/err" | LC_ALL=C sort > "$d/names" || { rm -rf "$d"; return 2; }
    while IFS= read -r s; do
        : > "$d/keys.err"
        if ! rs_list "$s" record/meta "$d/keys"; then
            # koto puts its refusal on stdout (the listing) or stderr: both, on one line.
            why=$(cat "$d/keys" "$d/keys.err" 2> /dev/null)
            why=$(tr -s '\t\n' '  ' <<< "$why")
            why=${why:0:400}
            case "$why" in *session_migrated*|*session_not_found*) continue ;; esac
            [ -z "${3:-}" ] || printf '%s\t%s\n' "$s" "$why" >> "$3"
            continue
        fi
        jq -e 'index("record/meta") != null' "$d/keys" > /dev/null || continue
        rs_migrated "$s" || printf '%s\n' "$s"
    done < "$d/names"
    rm -rf "$d"
}

# rs_migrated <session>: exit 0 when koto says the session was imported
# elsewhere: `koto dashboard <session> --detail`, a read that changes nothing,
# answers it with a `migrated` object naming the copy. Any other answer,
# a koto that can't give one included, is 1. coord-log.sh's migrated_away
# asks the same.
rs_migrated() {
    "${KOTO:-${KOTO_BIN:-koto}}" dashboard "$1" --detail < /dev/null \
        | jq -e '.migrated | type == "object"' > /dev/null
}

# rs_resume_candidate <scope> <name> <shipped-hash>: what a start on this host
# does with the scope's sessions that hold a record (PRD R12; Decision 6). It
# looks at the newest by stamp of rs_scope_sessions (named
# coordinate-<slug>-<stamp>, a root session, holding record/meta) and prints
# {session, action, live, reason}:
#   resume  it is live and the scope's only live run, koto compiled it from the
#           shipped template or one the compat table beside it lists at the
#           shipped compat number, it passes provenance, its find recorded the
#           session store (coord/source.json), and it has no directed
#           transition: the start keeps it, opening and cancelling nothing.
#           A run whose PLUGIN_ROOT is another plugin root, and whose compiled
#           template declares it rebindable, is resumed with `rebind: true`:
#           the opener re-attaches it with this plugin's root
#   carry   it holds a record but fails one of the run checks
#           (finished, cancelled, a template outside the compat table,
#           provenance, another plugin root it can't be rebound from, a
#           directed transition, another live run): the start opens a new run
#           and copies its record/ and legs/ keys into it through the write core
#   none    no session here holds a record, or the newest's find never
#           recorded the session (no coord/source.json reading session): the
#           start opens a new run
#   unreadable
#           a session of the scope newer than every holder (or with no
#           holder at all) whose record/meta listing koto refused, so it may
#           hold the record (shirabe#1257): reason is koto's, code is
#           bound-elsewhere when koto refused it as bound to another
#           directory (session_bound_elsewhere), and live is false, since
#           nothing about it could be read. The opener refuses the start
# At discipline scope the window rule comes first
# (docs/designs/current/DESIGN-coordinator-record-teardown.md, Decision 3): the
# newest rotation is resumed or carried only while it is open (rs_rotation_open,
# against <today>); one that has ended, by date or by closing, is `none`, so the
# start opens the next rotation as a new run and its find carries the
# predecessor. There is never a second open rotation of a discipline on a host.
# live is whether that session is a live run, which the opener cancels on a
# carry. Returns 0 printed; 2 a read failed.
# rs_handed_to_caller <session>: <session> dispatched this Claude session
# (CLAUDE_CODE_SESSION_ID) as its successor (coord/successor_id), holds no
# record/reasoning (its rotation wasn't closed). Whether it is still live is
# judged below, as for any candidate. A successor that came after the
# hand-over's deadline (coord/successor_late) counts only while the run is
# live. Returns 0 it is; 1 it isn't; 2 a read failed, which is never taken for
# a run handed to nobody.
rs_handed_to_caller() {
    local id=${CLAUDE_CODE_SESSION_ID:-} slug d rc live
    [[ $id =~ ^[0-9a-f][0-9a-f-]{7,63}$ ]] || return 1
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    rs_key "$1" coord/successor_id "$d/id"; rc=$?
    if [ $rc -eq 1 ] || { [ $rc -eq 0 ] && [ "$(cat "$d/id")" != "$id" ]; }; then
        rs_key "$1" coord/successor_late "$d/late"; rc=$?
        if [ $rc -eq 0 ]; then
            slug=${1#coordinate-}
            live=$(bash "$HERE/coord-log.sh" live-session --scope-slug "${slug%-*}" --all 2> /dev/null)
            case $? in 0|1) ;; *) rm -rf "$d"; return 2 ;; esac
            [ "$(cat "$d/late")" = "$id" ] && grep -qxF -- "$1" <<< "$live" || rc=1
        fi
    fi
    if [ $rc -eq 0 ]; then
        rs_key "$1" record/reasoning "$d/reasoning"
        case $? in 0) rc=1 ;; 1) rc=0 ;; *) rc=2 ;; esac
    fi
    rm -rf "$d"
    return $rc
}
rs_resume_candidate() {
    local scope=$1 name=$2 hash=$3 today=${4:-$(date -u +%Y-%m-%d)} holders s slug live d src reason= u
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    holders=$(rs_scope_sessions "$scope" "$name" "$d/unreadable") || { rm -rf "$d"; return 2; }
    s=$(printf '%s\n' "$holders" | grep -v '^$' | tail -1)
    # Names sort by stamp, so the newest unreadable session is the last line,
    # and it outranks every holder older than it.
    u=$(tail -1 "$d/unreadable" 2> /dev/null)
    if [ -n "$u" ] && { [ -z "$s" ] || [[ ${u%%$'\t'*} > $s ]]; }; then
        jq -nc --arg s "${u%%$'\t'*}" --arg r "${u#*$'\t'}" '{session: $s, action: "unreadable", live: false, reason: $r}
            + (if $r | test("session_bound_elsewhere") then {code: "bound-elsewhere"} else {} end)'
        rm -rf "$d"
        return 0
    fi
    rm -rf "$d"
    if [ -z "$s" ]; then
        jq -nc '{session: null, action: "none", live: false, reason: "no session here holds a record"}'
        return 0
    fi
    if [ "$scope" = discipline ]; then
        rs_rotation_open "$s" "$today"
        case $? in
            0) ;;
            1) # A rotation past its end date that was handed to this session
               # (its coord/successor_id is this Claude session's id) and never
               # closed is still this session's to take over, so the lane and
               # the reasoning the rotation owes move with it; the successor
               # ends the rotation at rotation_end.
               rs_handed_to_caller "$s"
               case $? in
                   0) ;;
                   1) jq -nc --arg s "$s" '{session: $s, action: "none", live: false, reason: "its rotation has ended: a start opens the next rotation"}'
                      return 0 ;;
                   *) return 2 ;;
               esac ;;
            3) jq -nc --arg s "$s" '{session: $s, action: "none", live: false, reason: "it holds no rotation window"}'
               return 0 ;;
            *) return 2 ;;
        esac
    fi
    slug=$(bash "$HERE/coord-log.sh" slug --scope "$scope" --name "$name") || return 2
    live=$(bash "$HERE/coord-log.sh" live-session --scope-slug "$slug" --all 2>/dev/null)
    case $? in 0|1) ;; *) return 2 ;; esac
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    rs_key "$s" coord/source.json "$d/src"
    case $? in
        0) src=$(jq -r '.source // ""' "$d/src" 2>/dev/null) ;;
        1) src= ;;
        *) rm -rf "$d"; return 2 ;;
    esac
    rm -rf "$d"
    # A successor that took the run over (koto init --supersede) holds the
    # record its predecessor's find found, carried at the fence, before its
    # own find has run: the carry's completion marker stands for the source.
    if [ "$src" != session ] && "${KOTO:-${KOTO_BIN:-koto}}" context exists "$s" koto/superseded-carry-complete < /dev/null > /dev/null 2>&1; then
        src=session
    fi
    if [ "$src" != session ]; then
        jq -nc --arg s "$s" '{session: $s, action: "none", live: false, reason: "its store isn'"'"'t session"}'
        return 0
    fi
    # A run is resumed when this plugin can drive its template: the shipped
    # template itself, or one the compat table lists at the shipped compat
    # number (coord-log.sh compat). A run whose PLUGIN_ROOT is another plugin
    # root is resumed with `rebind` when its compiled template lets koto move
    # it (the opener re-attaches it with this root), and carried otherwise.
    # The two reasons a takeover refuses on instead of carrying also carry a
    # code: several-live (ambiguous-scope) and template (template-incompatible).
    local rebind=false root run_root code=
    if ! grep -qxF -- "$s" <<< "$live"; then reason="it is finished or cancelled"
    elif [ "$(printf '%s\n' "$live" | grep -c .)" -gt 1 ]; then reason="another run of the scope is live" code=several-live
    elif [ "$("$HERE/coord-log.sh" template-hash --session "$s" 2>/dev/null)" != "$hash" ] \
        && ! bash "$HERE/coord-log.sh" compat --session "$s" > /dev/null 2>&1; then
        reason="koto compiled it from a template this plugin's compat table doesn't list at its compat number" code=template
    else
        root=$(bash "$HERE/coord-log.sh" plugin-root --session "$s" 2>/dev/null) || return 2
        run_root=$(printf '%s' "$root" | jq -r '.root') || return 2
        # A root that no longer exists on this host is another plugin's: cd's
        # complaint about it says nothing the comparison doesn't.
        if [ "$(cd "$run_root" 2>/dev/null && pwd -P)" != "$(cd "$HERE/../../.." && pwd -P)" ]; then
            if [ "$(printf '%s' "$root" | jq -r '.rebind')" = true ]; then rebind=true
            else reason="its plugin root is another plugin's, and its template doesn't let koto rebind it"; fi
        fi
        if [ -z "$reason" ] && [ "$rebind" = false ] && ! bash "$HERE/coord-log.sh" provenance --session "$s" > /dev/null 2>&1; then
            reason="it fails provenance"
        fi
    fi
    if [ -z "$reason" ]; then
        bash "$HERE/coord-log.sh" directed-since --session "$s" --from 0 > /dev/null 2>&1
        case $? in 0) ;; 1) reason="it has a directed transition" ;; *) return 2 ;; esac
    fi
    jq -nc --arg s "$s" --arg r "$reason" --arg c "$code" --argjson b "$rebind" --argjson l "$(grep -qxF -- "$s" <<< "$live" && echo true || echo false)" \
        '{session: $s, action: (if $r == "" then "resume" else "carry" end), live: $l, reason: (if $r == "" then "the live run" else $r end)}
         + (if $r == "" and $b then {rebind: true} else {} end) + (if $c == "" then {} else {code: $c} end)'
}

# rs_host <session> <out>: the host facts a record keeps in record/host, as a
# JSON object into <out>: where its state came from on an import
# (source_workspace, source_session, template_hash) and where its crash set's
# files live (rules:<label>, briefs:<label>, friction). They describe this
# host, so they never leave it and never join the state. {} when the
# session holds none. Returns 0; 2 a read failed or the key isn't an object.
rs_host() {
    rs_key "$1" record/host "$2"
    case $? in
        0) jq -e 'type == "object"' "$2" > /dev/null 2>> "$2.err" || return 2 ;;
        1) echo '{}' > "$2" ;;
        *) return 2 ;;
    esac
}

# rs_rotation <session> <out>: a discipline rotation's window,
# record/rotation, {start, end, host_repo, predecessor}, into <out>.
# Returns 0 read; 1 the session holds none; 2 a read failed or it isn't an
# object with the three dates and host as strings.
rs_rotation() {
    rs_key "$1" record/rotation "$2"
    case $? in
        0) jq -e 'type == "object" and (.start | type) == "string" and (.end | type) == "string"
                  and (.host_repo | type) == "string"' "$2" > /dev/null 2>> "$2.err" || return 2 ;;
        1) return 1 ;;
        *) return 2 ;;
    esac
}

# rs_reasoning <session> <out>: the reasoning a rotation left for the next one,
# record/reasoning, a JSON string, into <out> as that string's JSON. Returns 0
# read; 1 the session holds none; 2 a read failed or it isn't a string.
rs_reasoning() {
    rs_key "$1" record/reasoning "$2"
    case $? in
        0) jq -e 'type == "string"' "$2" > /dev/null 2>> "$2.err" || return 2 ;;
        1) return 1 ;;
        *) return 2 ;;
    esac
}

# rs_rotation_open <session> <today>: the window rule
# (docs/designs/current/DESIGN-coordinator-record-teardown.md, Decision 3). A
# rotation is open while <today> (a UTC date, the time of the start) is on or
# before its record/rotation end and it holds no record/reasoning, which closing
# a rotation writes. Returns 0 open; 1 ended; 3 the session holds no
# record/rotation; 2 a read failed.
rs_rotation_open() {
    local d rc end
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    rs_rotation "$1" "$d/rot"; rc=$?
    case $rc in 0) ;; 1) rm -rf "$d"; return 3 ;; *) rm -rf "$d"; return 2 ;; esac
    end=$(jq -r '.end' "$d/rot")
    rs_key "$1" record/reasoning "$d/reason"; rc=$?
    rm -rf "$d"
    case $rc in
        0) return 1 ;;
        1) ;;
        *) return 2 ;;
    esac
    [ "$2" \> "$end" ] && return 1
    return 0
}

# ---- one read per step (rs_once_begin, rs_once_drop) -------------------------
# The step's read lives in $RS_ONCE/read.<n>, where n ($RS_ONCE/gen, 0 when
# absent) counts the step's writes: key (which record it is) and the files
# rs_session_read writes for a json read (s, s.err, s.md, s.raw, s.pushed, s.identity).
#
# A write moves n on before it removes the old read. A deadline stops a read's
# process but not always its children, so a read the step gave up on can land
# after a write: it lands under the n it started at, which no reader looks at
# any more, and the step never takes the record from before its own write.

rs_once_begin() {
    mkdir -p "$1" || return 2
    RS_ONCE=$(cd "$1" && pwd) || return 2
    RS_ONCE_FIELDS=${2:-}
    export RS_ONCE RS_ONCE_FIELDS
}

# rs_fields_cover <held> <wanted>: 0 when a read of <held>'s sections holds
# every one <wanted> names. An empty list is the whole record: it covers any
# list, and only it covers a whole read.
rs_fields_cover() {
    local f
    [ -z "$1" ] && return 0
    [ -n "$2" ] || return 1
    for f in $2; do
        case " $1 " in *" $f "*) ;; *) return 1 ;; esac
    done
}

# rs_once_gen: the step's write count, n.
rs_once_gen() {
    local g
    g=$(cat "$RS_ONCE/gen" 2> /dev/null) || g=0
    [[ $g =~ ^[0-9]+$ ]] || g=0
    printf '%s\n' "$g"
}

rs_once_drop() {
    local g t
    [ -n "${RS_ONCE:-}" ] && [ -d "$RS_ONCE" ] || return 0
    g=$(rs_once_gen)
    t=$(mktemp "$RS_ONCE/gen.XXXXXX") || { rm -rf "$RS_ONCE"/read.*; return 0; }
    echo $((g + 1)) > "$t" && mv "$t" "$RS_ONCE/gen" || rm -f "$t"
    rm -rf "$RS_ONCE/read.$g"
    return 0
}

# rs_once_record <out> [<fields>]: rs_record from the step's read, made now
# unless it is already there. The step's read is of the sections rs_once_begin
# named, or of the whole record when it named none; a read it doesn't cover
# (a whole read in a step that named sections, or a section it didn't name)
# is made live and never held. A read of some sections is handed only those,
# as a live read of them would be. Returns rs_record's codes, or 99 when the
# step wrote while it read, the read held is another record's or doesn't
# cover the one asked for, and the caller reads live.
rs_once_record() {
    local out=$1 want=${2:-} s=${RS_SESSION:-${SESSION:-}} key g r d rc fill f
    # A field the record has no section for is the live read's to refuse.
    for f in $want; do
        case " $RS_SECTIONS " in *" $f:"*) ;; *) return 99 ;; esac
    done
    key="$SCOPE $NAME $s"
    g=$(rs_once_gen)
    r=$RS_ONCE/read.$g
    if [ ! -f "$r/key" ]; then
        fill=${RS_ONCE_FIELDS:-}
        rs_fields_cover "$fill" "$want" || return 99
        d=$(mktemp -d "$RS_ONCE/fill.XXXXXX") || return 99
        rs_session_read "$d/s" "$s" "$SCOPE" "$NAME" "$fill"; rc=$?
        if [ $rc -ne 0 ]; then
            cp "$d/s.err" "$out.err" 2> /dev/null || : > "$out.err"
            rm -rf "$d"
            return $rc
        fi
        printf '%s\n' "$fill" > "$d/fields"
        printf '%s\n' "$key" > "$d/key"
        # Two readers of one step may fill at once: the first to arrive is
        # kept, and a later one finds it there (its own copy lands inside, unread).
        [ -d "$r" ] || mv "$d" "$r" 2> /dev/null
        rm -rf "$d"
        [ "$(rs_once_gen)" = "$g" ] || return 99
    fi
    [ -f "$r/key" ] && [ "$(cat "$r/key")" = "$key" ] || return 99
    rs_fields_cover "$(cat "$r/fields" 2> /dev/null)" "$want" || return 99
    cp "$r/s.err" "$out.err" && cp "$r/s.meta" "$out.meta" || return 99
    if [ -z "$want" ] || [ "$want" = "$(cat "$r/fields")" ]; then
        cp "$r/s" "$out" && cp "$r/s.state" "$out.state" && cp "$r/s.pushed" "$out.pushed" && cp "$r/s.identity" "$out.identity" || return 99
        return 0
    fi
    for f in s s.state; do
        jq --arg w "$want" '($w | split(" ")) as $o
            | with_entries(select(.key == "scope" or .key == "written" or (.key as $k | $o | index($k)) != null))' \
            "$r/$f" > "$out${f#s}" 2> /dev/null || return 99
    done
    case " $want " in
        *" holdings "*) cp "$r/s.pushed" "$out.pushed" && cp "$r/s.identity" "$out.identity" || return 99 ;;
        *) echo '{}' > "$out.pushed"; echo '{}' > "$out.identity" ;;
    esac
}

# rs_record <out> [<fields>]
rs_record() {
    local out=$1 only=${2:-} rc
    # The step's one read (rs_once_begin), when it covers this one.
    if [ -n "${RS_ONCE:-}" ]; then
        rs_once_record "$out" "$only"; rc=$?
        [ $rc -eq 99 ] || return $rc
    fi
    rs_session_read "$out" "${RS_SESSION:-${SESSION:-}}" "$SCOPE" "$NAME" "$only"
}

# rs_record_api <out> [<session> [<fields>]]: the record of a run named by its
# session, only <fields>' sections when given; from the step's one read when
# that session's record is the one the step holds.
rs_record_api() {
    local out=$1 only=${3:-} facts rrepo scope name rc
    local SESSION=${2:-${SESSION:-}}
    facts=$(bash "$HERE/coord-log.sh" run-facts --session "$SESSION") || return 2
    rrepo=$(printf '%s' "$facts" | jq -r '.repo // ""')
    scope=$(printf '%s' "$facts" | jq -r '.scope // ""')
    name=$(printf '%s' "$facts" | jq -r '.name // ""')
    case "$scope" in roadmap|discipline) ;; *) return 2 ;; esac
    [[ $rrepo =~ $RE_REPO ]] || return 2
    rc=99
    if [ -n "${RS_ONCE:-}" ]; then
        SCOPE=$scope NAME=$name RS_SESSION=$SESSION rs_once_record "$out" "$only"; rc=$?
    fi
    [ $rc -eq 99 ] && { rs_session_read "$out" "$SESSION" "$scope" "$name" "$only"; rc=$?; }
    cat "$out.err" >&2
    [ $rc -eq 0 ] || return 2
}

# rs_facts <parsed-record> <topic>
rs_facts() {
    local f=$1 topic=$2 row unit d s
    jq -e --arg t "$topic" 'any(.holdings[]?; .worker == $t)' "$f" > /dev/null 2>&1 || {
        jq -e . "$f" > /dev/null 2>&1 || return 2
        return 1
    }
    row=$(jq -c --arg t "$topic" '[.holdings[] | select(.worker == $t)][0]' "$f") || return 2
    unit=$(printf '%s' "$row" | jq -r '.unit')
    d=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || return 2
    jq '{standing: (.standing // [])}' "$f" > "$d/standing" || { rm -rf "$d"; return 2; }
    jq -nc --arg u "$unit" '[$u]' > "$d/units"
    s=${RS_SESSION:-${SESSION:-}}
    if ! bash "$HERE/pause-read.sh" --standing "$d/standing" --units "$d/units" ${s:+--session "$s"} > "$d/pauses" 2> /dev/null; then
        rm -rf "$d"; return 2
    fi
    # The holding's pushed head, kept beside the row (rs_session_read's
    # <parsed>.pushed): present only when one is kept.
    if [ -s "$f.pushed" ]; then cp "$f.pushed" "$d/pushed"; else echo '{}' > "$d/pushed"; fi
    jq -c --argjson row "$row" --slurpfile p "$d/pauses" --slurpfile h "$d/pushed" '
        ($row.pull_request | capture("^\\[#(?<n>[0-9]+)\\]\\(https://github\\.com/(?<r>[^/]+/[^/]+)/pull/[0-9]+\\)$") // {n: "", r: ""}) as $pr
        | (if $pr.r == "" then "" else ($pr.r + "#" + $pr.n) end) as $on
        | {topic: $row.worker, unit: $row.unit, repo: $row.repo, pull_request: $row.pull_request,
           number: $pr.n, branch: $row.branch, verified_head: $row.verified_head, phase: $row.phase,
           dispatch_status: $row.dispatch_status, return_path: $row.return_path,
           holds: (if $on == "" then [] else [(.holds // [])[] | select((.on | ascii_downcase) == ($on | ascii_downcase))] end),
           pauses: {rows: [(.standing // [])[] | select(.kind == "pause" or .kind == "go-ahead")],
                    read: $p[0], paused: ($p[0].covers[$row.unit] // $p[0].all // null)}}
        | if $h[0][$row.worker] then . + {pushed_head: $h[0][$row.worker]} else . end' "$f"
    local rc=$?
    rm -rf "$d"
    [ $rc -eq 0 ] || return 2
}

# RS_RE_CARRIED: a carry's Disposition, `carried <time>: <reason>` or
# `carried <time> until <time>: <reason>`, as deferral-check.sh's judge_row
# reads it.
RS_RE_CARRIED='^carried ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z)( until ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z))?: (.+)$'

# rs_carry_bound <run-start-minute>: of the Deferrals rows in the JSON array
# on stdin, the earliest minute (YYYY-MM-DDTHH:MM) of a carry dated before the
# run start's minute, or nothing when there is none. Returns 1 when the rows
# can't be read. The one bound reconcile-pass.sh and deferral-check.sh put on
# the chain-start walk (shirabe#1548): judge_row compares a carry's minute
# with the chain start, which is no later than the run start, so a carry at or
# after the run start is never before it, and only an earlier one needs the
# walk. Each Disposition is read as judge_row reads it: trailing newlines
# dropped, as its command substitution drops them, and any other newline made
# a character the pattern's `.` still matches. A carry time judge_row finds
# malformed is judged without the chain start; taking it here only makes the
# walk longer.
rs_carry_bound() {
    local lines d m b=
    lines=$(jq -r 'def chomp: if endswith("\n") then .[:-1] | chomp else . end;
        .[] | (if type == "object" then .disposition // "" else "" end) | tostring | chomp | gsub("\n"; "\u0001")') || return 1
    while IFS= read -r d; do
        [[ $d =~ $RS_RE_CARRIED ]] || continue
        m=${BASH_REMATCH[1]:0:16}
        [[ $m < $1 ]] || continue
        if [ -z "$b" ] || [[ $m < $b ]]; then b=$m; fi
    done <<< "$lines"
    printf '%s' "$b"
}

# ---- run as a script --------------------------------------------------------

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -uo pipefail
    PROG=state-read
    HERE=$(cd "$(dirname "$0")" && pwd)
    SESSION= SCOPE= NAME= REPO= ACTION= TOPIC= HASH= TODAY= WORKSPACE=
    rs_usage() { sed -n '/^# Usage (as a script):/,/^# Exit codes/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
    while [ $# -gt 0 ]; do
        case "$1" in
            --session) [ $# -ge 2 ] || rs_usage; SESSION=$2; shift 2 ;;
            --scope) [ $# -ge 2 ] || rs_usage; SCOPE=$2; shift 2 ;;
            --name) [ $# -ge 2 ] || rs_usage; NAME=$2; shift 2 ;;
            --repo) [ $# -ge 2 ] || rs_usage; REPO=$2; shift 2 ;;
            --host) ACTION=host; shift ;;
            --meta) ACTION=meta; shift ;;
            --run) ACTION=run; shift ;;
            --predecessors) ACTION=predecessors; shift ;;
            --workspace) [ $# -ge 2 ] && [ -z "$WORKSPACE" ] && [ -n "$2" ] || rs_usage; WORKSPACE=$2; shift 2 ;;
            --candidate) ACTION=candidate; shift ;;
            --hash) [ $# -ge 2 ] || rs_usage; HASH=$2; shift 2 ;;
            --today) [ $# -ge 2 ] || rs_usage; TODAY=$2; shift 2 ;;
            --facts) [ $# -ge 2 ] || rs_usage; ACTION=facts; TOPIC=$2; shift 2 ;;
            --record) ACTION=record; shift ;;
            *) rs_usage ;;
        esac
    done
    [ -n "$ACTION" ] || rs_usage
    . "$HERE/state-common.sh"
    case "$ACTION" in
        candidate)
            # Before any session exists: the scope and name, and the shipped
            # template's hash, come from the opener.
            [[ $SCOPE =~ ^(roadmap|discipline)$ ]] && [[ $NAME =~ $RE_NAME ]] && [[ $HASH =~ ^[0-9a-f]{64}$ ]] || rs_usage
            [ -z "$TODAY" ] || lib_valid_date "$TODAY" || rs_usage
            rs_resume_candidate "$SCOPE" "$NAME" "$HASH" "$TODAY"; exit $? ;;
    esac
    # The reads that name the session alone, here or (--workspace) where it
    # is in another workspace's part of the bucket: they read no log of it,
    # so they need none on this host.
    [ -z "$WORKSPACE" ] || [ "$ACTION" = run ] || [ "$ACTION" = meta ] || [ "$ACTION" = predecessors ] || rs_usage
    if [ -n "$WORKSPACE" ] || [ "$ACTION" = predecessors ]; then
        [ -n "$SESSION" ] && [ -z "$SCOPE$NAME$REPO" ] || rs_usage
        [[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "$PROG: --session is not a koto session name" >&2; exit 64; }
        RS_T=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
        trap 'rm -rf "$RS_T"' EXIT
        SR_KOTO=${KOTO:-${KOTO_BIN:-koto}}
        # sr_call <out> <koto args...>: koto, with --workspace when given,
        # stdout into <out>; a failure leaves koto's code and message (on
        # stdout, where koto puts a refusal) in SR_CODE and SR_MSG.
        sr_call() {
            local out=$1; shift
            SR_CODE= SR_MSG=
            if [ -n "$WORKSPACE" ]; then set -- --workspace "$WORKSPACE" "$@"; fi
            "$SR_KOTO" "$@" < /dev/null > "$out" 2> "$out.err" && return 0
            SR_CODE=$(jq -r '(.error | objects | .code) // .code // empty' "$out" 2> /dev/null)
            SR_MSG=$(jq -r '(.error | if type == "object" then .message else . end) // empty' "$out" 2> /dev/null)
            [ -n "$SR_MSG" ] || SR_MSG=$(lib_scrub < "$out.err" | head -3)
            return 1
        }
        # sr_fail <what>: a refusal koto made with --workspace exits 3, any
        # other failure 2.
        sr_fail() {
            local why
            why=$(lib_scrub <<< "$SR_MSG"); why=${why:0:400}
            if [ -n "$WORKSPACE" ] && [[ $SR_CODE =~ ^[a-z_]+$ ]]; then
                echo "refused=$SR_CODE"
                echo "$PROG: koto refused $1 in $WORKSPACE ($SR_CODE): $why" >&2
                exit 3
            fi
            echo "$PROG: $1 failed${SR_CODE:+ ($SR_CODE)}: $why" >&2
            exit 2
        }
        # sr_has <keys-file> <key>: the listing names <key>.
        sr_has() { jq -e --arg k "$2" 'type == "array" and index($k) != null' "$1" > /dev/null 2>&1; }
        sr_list() { # sr_list <out> <prefix>: a listing that is an array, or sr_fail
            sr_call "$1" context list "$SESSION" --prefix "$2" || sr_fail "the listing of $SESSION's $2"
            jq -e 'type == "array"' "$1" > /dev/null 2>&1 || { SR_CODE= SR_MSG="not a key list"; sr_fail "the listing of $SESSION's $2"; }
        }
        case "$ACTION" in
            run)
                sr_list "$RS_T/keys" record/run
                if sr_has "$RS_T/keys" record/run; then
                    sr_call "$RS_T/run" context get "$SESSION" record/run || sr_fail "the read of $SESSION's record/run"
                    jq -e 'type == "array"' "$RS_T/run" > /dev/null 2>&1 || { echo "$PROG: record/run isn't a JSON array" >&2; exit 2; }
                    jq -c . "$RS_T/run" || exit 2
                else
                    echo '[]'
                fi
                exit 0 ;;
            meta)
                # Only with --workspace: the local --meta below reads through
                # rs_key, which needs no listing.
                sr_list "$RS_T/keys" record/meta
                if sr_has "$RS_T/keys" record/meta; then
                    sr_call "$RS_T/meta" context get "$SESSION" record/meta || sr_fail "the read of $SESSION's record/meta"
                    jq -c . "$RS_T/meta" 2> /dev/null || { echo "$PROG: record/meta isn't JSON" >&2; exit 2; }
                else
                    echo '{}'
                fi
                exit 0 ;;
            predecessors)
                sr_list "$RS_T/cont" koto/links/continues/
                jq -r '.[] | ltrimstr("koto/links/continues/") | select(. != "")' "$RS_T/cont" > "$RS_T/names" || exit 2
                sr_list "$RS_T/rkeys" record/rotation
                if sr_has "$RS_T/rkeys" record/rotation; then
                    sr_call "$RS_T/rot" context get "$SESSION" record/rotation || sr_fail "the read of $SESSION's record/rotation"
                    jq -r 'if type == "object" then (.predecessor // empty | strings) else error("not an object") end' "$RS_T/rot" >> "$RS_T/names" 2> /dev/null \
                        || { echo "$PROG: $SESSION's record/rotation isn't an object" >&2; exit 2; }
                fi
                # The run a carry, a takeover or a successor's start joined
                # this one to (coordinate-open.sh's join_pred).
                sr_list "$RS_T/pkeys" coord/predecessor
                if sr_has "$RS_T/pkeys" coord/predecessor; then
                    sr_call "$RS_T/pred" context get "$SESSION" coord/predecessor || sr_fail "the read of $SESSION's coord/predecessor"
                    { cat "$RS_T/pred"; echo; } >> "$RS_T/names"
                fi
                # A run opened before the join held that run as a
                # dispatched-by link naming a run of its own scope:
                # coordinate-<slug>-<stamp>, the slug read off the name.
                SR_SLUG=${SESSION#coordinate-}; SR_SLUG=${SR_SLUG%-*}
                sr_list "$RS_T/disp" koto/links/dispatched-by/
                jq -r --arg re "^coordinate-${SR_SLUG}-[0-9]{8}T[0-9]{6}Z$" \
                    '.[] | ltrimstr("koto/links/dispatched-by/") | select(test($re))' "$RS_T/disp" >> "$RS_T/names" || exit 2
                awk 'NF && !seen[$0]++' "$RS_T/names"
                exit 0 ;;
        esac
    fi
    lib_facts
    case "$ACTION" in
        host)
            RS_T=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
            trap 'rm -rf "$RS_T"' EXIT
            rs_host "${RS_SESSION:-$SESSION}" "$RS_T/host" \
                || { echo "$PROG: record/host couldn't be read: $(lib_scrub < "$RS_T/host.err" | head -3)" >&2; exit 2; }
            jq -c . "$RS_T/host"
            exit 0 ;;
        meta)
            RS_T=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
            trap 'rm -rf "$RS_T"' EXIT
            rs_key "${RS_SESSION:-$SESSION}" record/meta "$RS_T/meta"
            case $? in
                0) jq -c . "$RS_T/meta" 2> /dev/null || { echo "$PROG: record/meta isn't JSON" >&2; exit 2; } ;;
                1) echo '{}' ;;
                *) echo "$PROG: record/meta couldn't be read: $(lib_scrub < "$RS_T/meta.err" | head -3)" >&2; exit 2 ;;
            esac
            exit 0 ;;
        run)
            RS_T=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
            trap 'rm -rf "$RS_T"' EXIT
            rs_key "${RS_SESSION:-$SESSION}" record/run "$RS_T/run"
            case $? in
                0) jq -e 'type == "array"' "$RS_T/run" > /dev/null 2>&1 || { echo "$PROG: record/run isn't a JSON array" >&2; exit 2; }
                   jq -c . "$RS_T/run" || exit 2 ;;
                1) echo '[]' ;;
                *) echo "$PROG: record/run couldn't be read: $(lib_scrub < "$RS_T/run.err" | head -3)" >&2; exit 2 ;;
            esac
            exit 0 ;;
    esac
    [ "$ACTION" != facts ] || [[ $TOPIC =~ $RE_TOPIC ]] || { echo "$PROG: the topic is not a dispatch topic" >&2; exit 64; }
    lib_run_found || { echo "$PROG: the run has no record yet" >&2; exit 2; }
    RS_T=$(mktemp -d "${TMPDIR:-/tmp}/state-read.XXXXXX") || { echo "$PROG: cannot make a temporary directory" >&2; exit 2; }
    trap 'rm -rf "$RS_T"' EXIT
    rs_record "$RS_T/rec"
    case $? in
        0) ;;
        4) lib_scrub < "$RS_T/rec.err" >&2; exit 4 ;;
        12) lib_scrub < "$RS_T/rec.err" >&2; exit 12 ;;
        65) if [ "$ACTION" = record ]; then
                echo "$PROG: refused: $(lib_scrub < "$RS_T/rec.err" | head -3)" >&2; exit 65
            fi
            echo "$PROG: the record couldn't be read: $(lib_scrub < "$RS_T/rec.err" | head -3)" >&2; exit 2 ;;
        *) echo "$PROG: the record couldn't be read: $(lib_scrub < "$RS_T/rec.err" | head -3)" >&2; exit 2 ;;
    esac
    if [ "$ACTION" = record ]; then
        jq -c . "$RS_T/rec" || exit 2
        exit 0
    fi
    rs_facts "$RS_T/rec" "$TOPIC"
    exit $?
fi
