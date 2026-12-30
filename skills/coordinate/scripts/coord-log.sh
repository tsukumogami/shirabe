#!/usr/bin/env bash
# coord-log.sh -- read a /coordinate session's koto log: seal a check's verdict
# to the visit that produced it, check a seal, read an engine-written capture,
# find directed transitions, and derive the run's facts.
#
# Every check state in coordinate.md runs a script that prints one verdict
# token, sealed with `seal`, which the engine captures. A capture is written
# only by the engine, so a gate that reads it in the same advance reads the
# check's own answer. The seal ties that answer to one visit (the sequence
# number of the log's entry into the state), which is what lets a later reader
# refuse a capture left over from an earlier visit. The seal's hash has no key
# and covers only what the coordinator can read, so it is a consistency check,
# not a secret: what makes a seal trustworthy is that readers take it from the
# log themselves, never from an argument the coordinator passes.
#
# `koto next --to` could move a session past a gate before koto 0.14.0 (koto#251); `directed-since`
# is how every write script detects that and refuses.
#
# Usage:
#   coord-log.sh seal --session S --state ST (--token T | --file F --key K)
#       --token: prints "T sealed:<seq>:<sha256>".
#       --file/--key: stores F's bytes in context key K, prints "sealed:<seq>:<sha256>".
#       Exit 0 sealed; 2 no readable log or no entry into ST; 66 koto context failed.
#   coord-log.sh check --session S --state ST --sealed V [--key K] [--any-visit]
#       Exit 0 valid (with --key, prints the verified context bytes); 1 invalid
#       (hash mismatch, another session's or state's seal, a visit that isn't
#       the latest entry into ST unless --any-visit, unsealed input); 2 read failure.
#   coord-log.sh capture --session S --name N [--for KEY] [--state ST [--any-visit]]
#       Prints the latest engine-written value of capture N (with --for, the
#       latest whose second word is KEY). With --state, the value is printed only
#       when its seal checks against ST: sealed at the latest entry into ST, or
#       with --any-visit at any real entry (a per-unit read, where later visits
#       concern other units). Exit 0 found; 1 absent or its seal fails; 2 read
#       failure.
#   coord-log.sh directed-since --session S --from SEQ [--cited]
#       Prints "seq from->to" per directed transition after SEQ. Exit 0 none;
#       1 some; 2 read failure. With --cited, a transition the run's opener
#       decided first on its escalation target's answer is passed over: an
#       in-effect settled judgment in S's own decisions, in the state it moved
#       from, recorded before it, whose subject is `what=transition <to>`,
#       whose observed harness is one koto recorded for the anchor holding S
#       (its koto/links/held-by/ link), and whose basis names a question S
#       raised, by that harness, on the visit the move leaves, that its
#       escalation target answered `go on to <to>` before the move, the
#       state's name as it is or with spaces for its underscores: a
#       person whose answer counts on this machine, or an anchor above S's
#       holder along koto's dispatched-by links (or a session such an anchor
#       holds), answered by a harness behind that anchor (target_said). The harness checks catch
#       mistakes, not a hostile caller (target_said says why).
#       Only a check on the caller's own run passes --cited; a check on
#       another session's run never does.
#   coord-log.sh run-facts --session S
#       Prints {"scope","name","repo"}. Exit 0; 1 no found record in the run
#       (the find's sealed token is `found`, the run's own session holding the
#       record, or at discipline scope `first` or `predecessor
#       coordinate-<slug>-<stamp>`, the rotation record_open or
#       predecessor_carry puts there). A run whose record was carried in
#       before its own find runs has found it too: it holds record/meta and a
#       carry marker, koto/superseded-carry-complete for a successor that
#       took a run over (koto init --supersede), or coord/source.json with
#       `imported: true` for a run the legacy importer read a record into,
#       until its find's first tick overwrites it. 2 read failure.
#   coord-log.sh fence --session S
#       Prints S's fence, the first session_superseded event in its log, as
#       {"by","by_session_id","claude_session"}: the successor koto init
#       --supersede named and the Claude session that ran it ("" when the
#       environment gave none). Exit 0 fenced; 1 not fenced; 2 read failure.
#   coord-log.sh run-start --session S       Prints the header's created_at.
#   coord-log.sh chain-start --session S [--back-to TIME] [--deadline SECS]
#                            [--from CURSOR] [--id]
#       Prints the created_at of the earliest run in S's chain: the runs that
#       led to S, as koto's links give them, whatever the runs are named. The
#       walk goes back from S one member at a time. A member's continues
#       relation (koto/links/continues/<pred>, written when a run takes
#       another over; koto lets a session continue at most one) names the run
#       before it, whatever that run's state, so a run that took over has its
#       predecessor's chain start as its own.
#       A member with no relation falls back to the run coordinate-open.sh
#       joined it to when it carried that run (coord/predecessor, beside
#       chain/parent), or, for a run opened before that join, the
#       dispatched-by link it wrote instead
#       (koto/links/dispatched-by/<run>), either followed only to a cancelled run of
#       the same scope and name (SCOPE and the roadmap or discipline, as the
#       runs opened with them; a member without both, which no coordinator
#       run is, has no such link): coordinate-open.sh cancels the live run it
#       replaces, so that is a restart, while a rotation's predecessor ended
#       at a terminal state and a coordinator that dispatched this one runs
#       another scope; neither joins the chain. Of several such links, the
#       newest run. A member with neither is the chain start. Names decide
#       nothing, so a cancelled run named like S that S holds no link to (one
#       a person cancelled before starting S by hand, or one carried before
#       coordinate-open.sh linked carried runs) is not in the chain. A run
#       whose log can't be read ends the chain at the member that names it,
#       which only makes the chain shorter; a run met twice ends it too, and the
#       walk stops after 1024 runs. Exit 0; 2 S's own log or a member's
#       links can't be read.
#       The walk reads every member's links, so a long chain can take longer
#       than a caller has (shirabe#1548). Three flags bound it; with none of
#       them the walk and its output are as above.
#       --back-to TIME (YYYY-MM-DDTHH:MM[:SS[.fff]]Z) stops the walk, before
#       each hop, once the earliest start it has met is at or before TIME's
#       minute, so S's own start can end it with no hop, and prints that
#       earliest start. The bound rests on one precondition: no run in the
#       chain started before the run it continues or carried, as runs opened
#       one after another on one clock do. Under it the time printed is good
#       only for comparing a time at or after TIME's minute with the chain
#       start: such a time is before the printed start exactly when it is
#       before the chain start. Holding the earliest start met, not the last,
#       means a clock that ran back between two members can't make the walk
#       stop on, or print, a start later than one it has already passed.
#       --deadline SECS (a whole number) stops the walk once SECS seconds have
#       passed since the call began, and prints `partial CURSOR`, exit 3. It
#       is checked before each hop after the call's first, before the walk
#       looks for a run before the member, so a call can stop with no hop
#       left; the resume then makes none and prints the start. A call always
#       makes one hop when one is left, so --deadline 0 makes exactly one hop
#       per call.
#       --from CURSOR resumes the walk a partial line stopped: CURSOR is the
#       rest of that line, "<hops> <start> <earliest> <member> <seen...>":
#       the hops made, the member's own start, the earliest start met so far,
#       the member reached and the members seen from S on, space-separated.
#       The cycle and 1024-run rules count across resumes. A cursor that isn't
#       one this walk could have printed for S (its seen list not starting at
#       S, a hop count over 1024 or not its length, a member that isn't the
#       last seen, a start that isn't the member's own created_at, an
#       earliest start after it, or with no hop made other than it) is a
#       usage error.
#       --id prints, in place of a time, the session_id in the header of the
#       run the walk ended at: the chain's first run, the lineage its cuts are
#       sent under. Exit 1 when that header holds none. A partial line is
#       printed as without it.
#   coord-log.sh predecessor --session S
#       Prints the run S took over: the one its continues relation names,
#       read as chain-start reads it. A restart's dispatched-by link is not
#       followed. Exit 0 printed; 1 no relation, or the run it names has no
#       readable log; 2 S's log or its relation can't be read.
#   coord-log.sh provenance --session S [--template PATH]
#       Exit 0 when the session's template is one this plugin can drive and
#       its PLUGIN_ROOT, as koto applies it now (the value it opened with,
#       folded with every rebind), is this script's plugin root; 1 otherwise;
#       2 read failure. A template this plugin can drive is one whose
#       structure (template-fingerprint.jq over the compiled copy koto runs
#       the session from) the compat table beside the shipped template
#       (coordinate.compat.json) lists at the table's compat number, or the
#       shipped template itself: one that
#       compiles today to the header's template_hash, or (the plugin rewritten
#       in place since the run opened) the template koto compiled the run from
#       by its own path, when the compiled copy koto runs it from still hashes
#       to template_hash. --template is for tests that run a localized copy;
#       its table is the .compat.json beside it.
#   coord-log.sh compat --session S [--template PATH]
#       Prints "<run's compat> <shipped compat> <run's fingerprint>". The run's
#       compat is the template_compat its record/meta keeps when the
#       template_fingerprint beside it is the run's fingerprint, else the
#       compat table's, `-` when the table doesn't list its template's
#       structure (the fingerprint `unreadable` when the compiled copy the run
#       runs from can't be read).
#       Exit 0 when the table lists the run's fingerprint at the shipped compat
#       number; 1 otherwise; 2 the log or the table can't be read.
#   coord-log.sh compat --fingerprint F [--template PATH]
#       The same line and exit status for a template structure given by its
#       fingerprint, with no session here: the compat is the table's, `-`
#       when it doesn't list F. An import judges a source's template this way
#       before koto copies the run (coordinate-open.sh).
#   coord-log.sh plugin-root --session S
#       Prints {"root","rebind"}: the run's PLUGIN_ROOT as koto applies it now,
#       and whether the compiled template the run runs from declares it
#       rebindable (so `koto init --attach-live` can move it). Exit 0; 2 read
#       failure.
#   coord-log.sh template-hash --session S
#       Prints the template_hash in S's header, the hash of the template koto
#       compiled the run from, which a resume compares with the shipped
#       template's (provenance passes a run whose plugin was rewritten in place
#       since, so it can't tell). Exit 0; 1 the header has none; 2 S's log can't
#       be read.
#   coord-log.sh live-session --scope-slug SLUG [--all]
#       Prints the one live coordinate-SLUG-* session. Exit 0; 1 none; 3 several.
#       A run that is finished, cancelled or taken over (its log holds a
#       session_superseded event) isn't live, and neither is one imported to
#       another host (koto's dashboard detail says it migrated).
#       With --all, prints every live one, one per line. Exit 0; 1 none.
#   coord-log.sh live-runs [--execution-dir DIR]
#       Prints every live coordinate run in the local koto store, whatever its
#       scope: each root session named coordinate-<slug>-<UTC stamp> that
#       live-session would call live, one per line, sorted. Exit 0; 1 none.
#       With --execution-dir, only the runs `koto session list
#       --execution-dir DIR` returns, the sessions whose recorded
#       execution_dir is DIR or under it: one list, and with no run among
#       them, exit 1 with no other koto call. Exit 4 when koto refuses that
#       list or it doesn't parse, as a koto without the flag would.
#   coord-log.sh slug --scope SCOPE --name NAME
#       Prints the scope slug sessions are named by: `<scope>-<name>` lowercased,
#       every character outside [a-z0-9-] made `-`, runs of `-` squeezed, one
#       trailing `-` trimmed. Reads no session. Exit 0.
#   coord-log.sh vars --session S
#       Prints the workflow_initialized variables object as compact JSON, the
#       run's scope, roadmap or discipline, and host. Exit 0; 2 read failure.
#   coord-log.sh entered --session S --state ST
#       Exit 0 when the log shows any entry into ST in this run; 1 none; 2 read
#       failure. Write scripts ask it whether the run has dispatched yet.
#   coord-log.sh current --session S
#       Prints "<state> <seq>": the state the session is in now, the target of
#       the log's latest transition (transitioned, directed or rewound), and
#       that entry's sequence. Exit 0; 1 no transition; 2 read failure.
#       state-decision.sh binds each write mode to its state with it.
#   coord-log.sh entry --session S --state ST [--before SEQ] [--with-time]
#       Prints "<seq> <from>" for the latest entry into ST (transitioned,
#       directed or rewound), before SEQ when given; --with-time adds the
#       entry's timestamp as a third word. Exit 0; 1 none; 2 read failure.
#   coord-log.sh entries --session S --states ST[,ST...]
#       What `entry` would print for each state, in one read of the log: one
#       line per state, in the order given, "<state> <seq> <from>" for its
#       latest entry or "<state> 0" when the log has none (koto numbers a
#       log's events from 1; the header carries no seq, so 0 is never one).
#       A state name is [a-z0-9_]+. Exit 0; 2 read failure.
#   coord-log.sh evidence --session S --state ST [--after SEQ] [--before SEQ]
#                         [--where FIELD=VALUE]... [--has FIELD] [--all]
#       Prints {"seq","timestamp","fields"} for the latest evidence submitted at
#       ST in that window. --where keeps evidence whose FIELD, as a string (""
#       when absent), is VALUE, or one of the values VALUE lists separated by
#       `|` (`event=report|progress`); --has keeps evidence whose FIELD is set
#       (not null or false); --all prints every match, oldest first, one per
#       line. Exit 0; 1 none; 2 read failure.
#   coord-log.sh captures --session S --name N [--after SEQ] [--before SEQ]
#       Prints {"seq","timestamp","value"} for every engine-written capture of N
#       in that window, oldest first, one per line; no seal is checked. Exit 0;
#       1 none; 2 read failure.
#   coord-log.sh keys-before --session S --prefix P --before-time T
#       Prints the context keys under P that the log shows were last written
#       before T (an ISO-8601 UTC time), one a line: those whose every logged
#       write is in an earlier second than T's. A key written in T's own second
#       or later, or whose write the log doesn't show, isn't printed, so a
#       caller that skips the printed keys skips only what can't have been
#       written since T. The writes are koto's `context_added` events, logged
#       since koto 0.9.0. Exit 0, printing nothing for none; 2 read failure.
#   coord-log.sh unit --session S [--before SEQ] [--event E]
#       The unit the run's latest arrival names, before SEQ when given. An
#       arrival is a `wait` evidence naming a unit (with --event, any `wait`
#       evidence whose event is E, or one of the events E lists separated by
#       `|`, naming a unit or not), or the leg path: the
#       latest entry into take_report, when it came from wait_leg. Prints
#       `topic <unit>` (the evidence's unit, unchecked, possibly empty) or
#       `leg <request>:<leg>` (the first words of the latest WAIT_REQ and
#       WAIT_LEG captures before that entry), whichever arrival is later.
#       Exit 0; 1 no arrival; 3 a leg whose captures are not a request id and a
#       leg; 2 read failure.
#   coord-log.sh action-runs --session S --state ST
#       The runs of ST's default action since the latest entry into ST, as
#       koto logged them: {"entry","entered","failed","stderr","run","dir"}.
#       entry and entered are that entry's sequence and timestamp. failed
#       counts the default_action_executed events whose exit_code isn't 0:
#       koto writes one for every run that ended badly (a non-zero exit, a
#       signal, its time limit, a runner that is gone with no result, a runner
#       that couldn't start) on the tick that reports it, so before the next
#       run starts; a run still going isn't in it. stderr is what the last of
#       those runs wrote there. run is the latest background run's id, ""
#       when none started, and dir the session's directory, whose runs/<run>/
#       holds that run's files. Exit 0; 2 no readable log or no entry into ST.
#   coord-log.sh count --session S
#       Prints how many events the log holds. Exit 0; 2 read failure.
#   coord-log.sh wakes --session S [--after-time T]
#       The run's wakes, attributed (docs/designs/current/DESIGN-coordinate-paused-state.md,
#       Decision 4): a wake is `wait` evidence whose event is report, progress,
#       leg, quiet, merged, checks or resume, after T (an ISO-8601 time; every
#       wake when absent). report, progress, merged and checks count for their
#       evidence's unit; leg for `leg <request>`, the request of the first WAIT_REQ
#       capture after it and before the next `wait` evidence, when it read
#       one; quiet for each topic the first QUIET capture after it named
#       silent; anything else, resume included, for the run. Prints one JSON
#       object, {"<topic>" | "leg <request>" | "": count}. Exit 0; 2 read
#       failure.
#   coord-log.sh wake-record --session S [--after-time T]
#       Every wake after T, one JSON line each, oldest first:
#       {"time","cause","causes","unit","acted"} (docs/designs/current/DESIGN-cf1-manager-wait.md,
#       Decision Outcome). A wake is `wait` evidence carrying `wake`, or with
#       no `wake` a report, progress or checks event (a worker's message, or a
#       checks finish ticked by hand). Its window runs to the next `wait`
#       evidence, except that the follow-up `leg` ticks after a ring, which
#       carry no `wake`, stay in the ring's window. That holds after leg_pick
#       has offered none too, unlike ring-tick below: a plain `leg` tick made
#       later for a quiet worker still counts in the ring's window.
#       cause: `checks` and `bound` as the wake says (a checks event is
#       `checks` whatever its `wake`); a `message` (or unmarked) wake is
#       `report` for a report event and `message` for any other; a `ring` is
#       `question` when a QUESTIONS capture in its window reads `questions`,
#       and `report` otherwise, a ring that found neither included. So a
#       `report` with acted false is a ring whose ticks took nothing in, not a
#       worker's report. (A worker's report reads so only while its own tick
#       is unfinished, before the run has left resume_read.) Acted true alone
#       doesn't make a ring a report either: one that found a refused,
#       abandoned or missing leg reads so too.
#       The capture that tells the two rings apart is QUESTIONS, the verdict
#       report_questions seals into the log: a leg tick that entered a
#       question took it in through report_questions, whose `questions`
#       verdict is the one that opens its entry (decision_open), while a leg
#       result with no question reads `none`. wait_target's `unentered` list
#       would not do: it is a context key, not in the log, and lists questions
#       waiting on the run, not the one a tick entered.
#       causes: every arrival the wake carried, `cause` first, so a reader of
#       `cause` alone reads what it always did. One wake can carry more than
#       one: a worker that raises a question to the run as it sends its report
#       arrives as one `report` (or `message`) wake whose report_questions read
#       `questions`. So any wake whose window holds a QUESTIONS capture reading
#       `questions` lists `question` too, and a ring whose cause is `question`
#       lists `report` too when another QUESTIONS capture in its window read
#       anything else (a leg result with no question beside the one that
#       raised). Each cause appears once.
#       unit: the evidence's unit; for a ring, the topic of the holding whose
#       return path is `leg <request>:<leg>`, the request being the first
#       WAIT_REQ capture in its window that names one (state-holding.sh
#       --list, read only when a ring named a request); the log holds the
#       request, not the topic. `leg <request>` when no holding does or the
#       holdings can't be read, and "" when the window named no request or
#       the ring acted on nothing; for a bound, "".
#       acted: false exactly when every transition in the window is one of
#       wait->leg_pick and leg_pick->wait (leg_pick offering none),
#       leg_pick->wait_leg, wait_leg->leg_pick and wait_leg->wait (a look at
#       a leg that is still open, `rescan` and `back` included),
#       wait->checks_facts and checks_facts->wait (stale, closed or
#       unreadable) or wait->quiet_check and quiet_check->wait (quiet-none),
#       or the window has no transition. Those are the only edges from the
#       four states back to wait. The two edges out of wait_leg are
#       taken only while its gate reads the leg open: a result, a question,
#       and a refused, abandoned or missing leg leave it for take_report,
#       origin_hold or leg_spent, which count as acting. An event leaves wait
#       through resume_read, which reads the run's authority and goes on to
#       the event's state, so wait->resume_read, resume_read to leg_pick,
#       checks_facts or quiet_check, and
#       resume_read->wait don't count as acting either; the direct edges are
#       those of a log from before resume_read. Writes nothing. Exit 0; 2 read failure.
#   coord-log.sh ring-tick --session S
#       Whether the `leg` tick being made is a ring's: the latest `wait`
#       evidence is a leg event with `wake: ring`, or one with no `wake`
#       that follows a ring's, with no leg_pick->wait (leg_pick offered none)
#       in between. Any other leg tick, one made for a worker gone quiet
#       included, isn't. wait-target.sh select asks it before it opens a leg
#       that is still open. Prints nothing. Exit 0 a ring's; 1 not; 2 read
#       failure.
#   coord-log.sh result-line --session S --unit TOPIC --line KEY [--all]
#       A line of a message-path worker's result block, as its report
#       carried it. Of the `wait` evidence whose event is report or progress
#       and whose unit is TOPIC, the latest whose report holds a result block
#       (the last `=== RESULT ===` line, through the `=== END RESULT ===`
#       after it; render-result.sh prints it) with a `KEY=` line in it. Lines
#       are compared trimmed. Prints {"seq","timestamp","session","value"}:
#       session the block's `session=` value ("" when it has none), value the
#       text after `KEY=` on the block's last such line. KEY is
#       [a-z][a-z0-9_]*. Exit 0; 1 none; 2 read failure.
#       With --all, every such report rather than the latest, one line each,
#       latest first, each with `prs` beside the four: the values of the
#       block's `pr=` lines, in order. A log that can't be parsed is a read
#       failure, with nothing printed.
#
# Exit 64 on usage errors, everywhere.
set -uo pipefail

# Every check script calls this one many times per run, so it spends no process
# it doesn't need: its directory comes from $0 without `dirname`, and a
# subcommand that needs another one's answer calls it in-process.
case "$0" in */*) HERE=${0%/*}; HERE=$(cd "${HERE:-/}" && pwd) ;; *) HERE=$(pwd) ;; esac
KOTO=${KOTO_BIN:-koto}

usage() { sed -n '/^# Usage:/,/^# Exit 64/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
die() { echo "coord-log: $*" >&2; exit 2; }

# sha256: the hex digest of stdin, the first word of the tool's output, taken
# in the shell; every seal and check hashes, so a `cut` here would start one
# more process per call.
sha256() {
    local h
    if command -v sha256sum >/dev/null 2>&1; then h=$(sha256sum) || return 1
    else h=$(shasum -a 256) || return 1; fi
    printf '%s\n' "${h%% *}"
}

# session_log <session> -> path of the state log. The one place any script
# finds a session's log: every other script reads it through the subcommands
# below. A header whose schema_version isn't 1 is a format this reader doesn't
# know, so the log is refused rather than misread.
# FLAT_HEADER: `{"schema_version":1` then any number of `,"key":value`, where a
# key is a string with no quote, backslash or control character and a value is
# such a string, an integer without leading zeros, true, false or null; then
# `}`. Every line it matches is valid JSON with no nesting.
FLAT_HEADER='^\{"schema_version":1(,"[^"\\[:cntrl:]]*":("[^"\\[:cntrl:]]*"|-?(0|[1-9][0-9]*)|true|false|null))*\}$'
session_log() {
    local dir f v line=
    dir=$("$KOTO" session dir "$1") || return 1
    f="$dir/koto-$1.state.jsonl"
    [ -r "$f" ] || return 1
    # A header that is a flat JSON object of plain values (no escapes, no
    # nesting), schema_version 1 first and only once, is read without starting
    # jq: the pattern admits only valid JSON, so jq would say 1 for it too.
    # Anything else, koto's own nested header included, goes to jq as before,
    # so a header jq refuses is still refused here.
    # The case refuses a second "schema_version" after the first, since jq
    # reads the last of duplicate keys.
    IFS= read -r line < "$f" || true
    if [[ $line =~ $FLAT_HEADER ]] && case "${line#*'"schema_version"'}" in *'"schema_version"'*) false ;; esac; then
        v=1
    else
        v=$(printf '%s\n' "$line" | jq -c '.schema_version') || v=unreadable
    fi
    if [ "$v" != 1 ]; then
        echo "coord-log: $1's log header has schema_version ${v:-none}; this reader knows 1" >&2
        return 1
    fi
    printf '%s\n' "$f"
}

# continues_of <session> <its log>: prints the run the session continues, the
# name under its koto/links/continues/ (koto lets a session continue at most
# one), or an empty line when it holds no such relation. Returns 2 when the
# relation can't be listed, 3 when the listing isn't a key list.
#
# The relation is read first as the session's local context manifest holds
# it, without a koto call. koto's listing is this manifest's keys, plus any
# key only the bucket holds, sorted; every local write or removal of the link
# updates the manifest, a take-back after a failed push and an import's
# rewrite included, which the session log can miss. The manifest is read only
# when it is the bytes jq prints for it (koto writes it pretty-printed, so a
# byte-order mark, a duplicate key, a non-integer number or a stray escape
# fails) and is one document of koto's manifest shape, {"keys": {<key>:
# {"created_at": <string>, "size": <unsigned integer>, "hash": <string>,
# "writer": <string or absent>}}}. Any other manifest, and one that names no
# continues key, falls back to the listing, which then reads, or refuses, the
# manifest as koto does. Two cases read differently. A session whose manifest
# names one predecessor while the bucket alone holds a second that sorts
# first: koto refuses a second predecessor, so only a race between two hosts
# writing the link leaves that state. And a member imported into another
# workspace: the listing refuses it, which only the bucket can tell, while its
# local manifest still names the predecessor it had before the import.
continues_of() {
    local manifest=${2%/*}/ctx/manifest.json canon prev= rel
    if canon=$(jq . "$manifest" 2>/dev/null) && [ "$canon" = "$(cat "$manifest" 2>/dev/null)" ]; then
        prev=$(jq -rs --arg p koto/links/continues/ 'if length == 1 then .[0] else error("not one document") end
            | .keys
            | if type == "object" and all(.[]; type == "object"
                    and (.created_at | type == "string") and (.hash | type == "string")
                    and (.writer | . == null or type == "string")
                    and (.size | type == "number" and (tojson | test("^(0|[1-9][0-9]{0,19})$") and (length < 20 or . <= "18446744073709551615"))))
                then [keys[] | select(startswith($p))] else error("not a manifest") end
            | .[0] // "" | ltrimstr($p)' "$manifest" 2>/dev/null) || prev=
    fi
    if [ -z "$prev" ]; then
        rel=$("$KOTO" context list "$1" --prefix koto/links/continues/ </dev/null) || return 2
        prev=$(printf '%s' "$rel" | jq -r '.[0] // "" | ltrimstr("koto/links/continues/")') || return 3
    fi
    printf '%s\n' "$prev"
}

# migrated_away <session>: exit 0 when koto says the session was imported
# elsewhere. `koto dashboard <session> --detail` is a read that changes
# nothing and answers such a session with a `migrated` object naming the copy;
# `koto status` doesn't say. state-read.sh's rs_migrated asks the same.
migrated_away() {
    "$KOTO" dashboard "$1" --detail </dev/null | jq -e '.migrated | type == "object"' >/dev/null
}

# live_run <session>: exit 0 when the run is live, the rule live-session and
# live-runs share. A terminal run isn't, nor one cancelled, nor one another
# session took over (its log holds session_superseded: koto refuses every
# write to it, so its successor is the live run), nor one imported to another
# host (koto 0.32.0 and later answer its reads and refuse every write,
# session_migrated, so the copy is the live run). The import is asked last,
# as it's one more koto call; a koto that can't answer leaves the run live.
live_run() {
    local st log
    st=$("$KOTO" status "$1") || return 1
    [ "$(printf '%s' "$st" | jq -r '.is_terminal')" = false ] || return 1
    log=$(session_log "$1") || return 1
    jq -e 'select(.type == "workflow_cancelled")' "$log" >/dev/null && return 1
    jq -e 'select(.type == "session_superseded")' "$log" >/dev/null && return 1
    migrated_away "$1" && return 1
    return 0
}

# events <log>: every event line (the header has no "type").
events() { jq -c 'select(.type != null)' "$1"; }

latest_entry() { # latest_entry <log> <state> -> seq of the latest entry, or empty
    jq -r --arg s "$2" 'select((.type == "transitioned" or .type == "directed_transition" or .type == "rewound") and .payload.to == $s) | .seq' "$1" | tail -1
}

is_entry() { # is_entry <log> <state> <seq>
    jq -e --arg s "$2" --argjson q "$3" 'select(.seq == $q and (.type == "transitioned" or .type == "directed_transition" or .type == "rewound") and .payload.to == $s)' "$1" >/dev/null
}

seal_hash() { printf '%s|%s|%s|%s' "$1" "$2" "$3" "$4" | sha256; }

# anchor_harnesses <anchor>: the harness ids koto recorded each time it opened
# <anchor> (the anchor_started events in the anchor's own log), as a JSON
# array; [] for a name that isn't a readable anchor.
anchor_harnesses() {
    local log
    [[ $1 =~ ^[A-Za-z][A-Za-z0-9._~-]*$ ]] || { echo '[]'; return 0; }
    log=$(session_log "$1") || { echo '[]'; return 0; }
    jq -s -c 'if .[0].kind == "anchor"
        then [.[] | select(.type == "anchor_started") | .payload.harness_session | strings | select(length > 0)] | unique
        else [] end' "$log" || echo '[]'
}

# one_link <session> <kind>: the one name under <session>'s koto/links/<kind>/
# (koto writes those links; agents can't write under koto/), or nothing when
# it holds none, more than one, or can't be read. Read failures fail closed.
one_link() {
    local l
    l=$("$KOTO" context list "$1" --prefix "koto/links/$2/" </dev/null) || return 0
    jq -r --arg p "koto/links/$2/" 'if type == "array" and length == 1 then .[0] | ltrimstr($p) else empty end' <<<"$l" || true
}

# holder_anchor <session>: the anchor holding <session> (its held-by link,
# written at the init the anchor made).
holder_anchor() { one_link "$1" held-by; }

# escalation_chain <anchor>: the anchors and sessions above <anchor> as koto
# links them, each one's dispatched-by link in turn, nearest first, as a JSON
# array; at most 32 hops, stopping at a name already met. A question passed
# up goes to one of them; <anchor> itself is never in it.
escalation_chain() {
    local cur=$1 next seen=" $1 " out='[]' n=0
    while [ "$n" -lt 32 ]; do
        [[ $cur =~ ^[A-Za-z][A-Za-z0-9._~-]*$ ]] || break
        next=$(one_link "$cur" dispatched-by)
        [ -n "$next" ] || break
        case "$seen" in *" $next "*) break ;; esac
        out=$(jq -c --arg n "$next" '. + [$n]' <<<"$out") || break
        seen="$seen$next " cur=$next n=$((n + 1))
    done
    printf '%s\n' "$out"
}

# target_said <session> <question id> <openers> <to> <chain>: koto shows the
# question <session> raised as <question id>, by one of <openers> (a JSON
# array of harness ids: every harness koto recorded opening the run's holder,
# more than one when the anchor was opened again), answered by the run's
# escalation target. That is a person whose answer counts on this machine when
# a person is the addressee; otherwise the addressee must be in <chain> (escalation_chain of the run's
# holder, so never the opener's own anchor or a sibling's), or a session held
# by an anchor in it, and the answer's observed harness one behind that
# anchor. The answer, in effect, reads `go on to <to>`, case and outer spaces
# aside, with the state's name as it is or with spaces for its underscores.
# Either form can come: a question's option gives the exact name when the run
# may be on shirabe 0.85.0 or older, which counts no other, and may give it
# with spaces when it isn't. A character that can't continue a state
# name may follow (a space or punctuation other than `-`, `.`, `~` and `_`),
# but not a space, tab or line break and then a letter, a digit or one of
# those four: `go on to record find` names `record_find` and never `record`.
# The answer's text
# is the only text read; the citing decision's text is never read. The
# question was raised on the visit the move leaves (its log_seq at or after
# <entered>, the last entry into the from-state, and before <move seq>), and
# its answer was recorded before <move time> by koto's clock, so an answer
# given after the move or to an earlier wedge cites nothing. Returns 0 cited,
# 1 otherwise, a koto read failure included: reads fail closed.
#
# This stops mistakes, not a hostile caller: koto reads an observed harness
# from the caller's CLAUDE_CODE_SESSION_ID, which the caller sets, and the
# escalation target's harness id is in plain text in its anchor's
# anchor_started event, so a process that sets that variable can answer as
# the target. It keeps a run from moving on its own say-so, a sibling's, or
# a stale or missing answer, so the move rests on the answer it was meant to.
target_said() {
    local s=$1 q=$2 openers=$3 to=$4 chain=$5 entered=$6 mseq=$7 mtime=$8 raise ident hist kind name as aid shown want text held atime said
    local re_time='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'
    case "$q" in '' | *[!0-9]*) return 1 ;; esac
    case "$entered$mseq" in '' | *[!0-9]*) return 1 ;; esac
    [[ $mtime =~ $re_time ]] || return 1
    raise=$("$KOTO" decisions show "$s" "$q" </dev/null) || return 1
    jq -e --argjson o "$openers" --argjson e "$entered" --argjson m "$mseq" '(.status == null or .status == "in-effect")
        and .decision.kind == "escalate" and .decision.outcome == "escalated"
        and (.decision.log_seq | type) == "number" and .decision.log_seq >= $e and .decision.log_seq < $m
        and .decision.decider.harness.source == "observed"
        and (.decision.decider.harness.value as $h | $o | index($h)) != null' <<<"$raise" >/dev/null || return 1
    # The question's identity is koto's `<raiser's session id>/<decision id>`,
    # the raiser's id read from the raise itself (written before the floor
    # reached a koto with `decisions raised` to list it).
    ident=$(jq -r --arg s "$s" --arg q "$q" '.decision.session
        | if .name == $s and (.id | type) == "string" and (.id | length) > 0 then "\(.id)/\($q)" else empty end' <<<"$raise") || return 1
    [ -n "$ident" ] || return 1
    hist=$("$KOTO" decisions history "$ident" </dev/null) || return 1
    jq -e '.open == false and .answer.outcome == "answered"' <<<"$hist" >/dev/null || return 1
    kind=$(jq -r '.addressee.kind // "" | strings' <<<"$hist")
    name=$(jq -r '.addressee.name // "" | strings' <<<"$hist")
    as=$(jq -r '.answer.session // "" | strings' <<<"$hist")
    aid=$(jq -r '.answer.id // "" | strings' <<<"$hist")
    text=$(jq -r '.answer.text // "" | strings' <<<"$hist")
    atime=$(jq -r '.answer.time // "" | strings' <<<"$hist")
    [ -n "$as" ] && [ -n "$aid" ] || return 1
    # The answer is in another session's log, so the move's log position can't
    # order it: koto's own times do, both written in one fixed UTC format, so
    # they compare as strings. Same-millisecond ties are refused.
    [[ $atime =~ $re_time ]] && [[ $atime < $mtime ]] || return 1
    shown=$("$KOTO" decisions show "$as" "$aid" </dev/null) || return 1
    jq -e '.status == null or .status == "in-effect"' <<<"$shown" >/dev/null || return 1
    case "$kind" in
        person)
            # An answer counts as the person's when koto reads it verified, or
            # reads it as given through an app (`program`) and says it counts
            # on this machine; the reading alone is never enough.
            # koto shows reading at the top level; older shows kept it inside
            # the decision, which origin-hold.sh reads the same way.
            jq -e '((.reading // .decision.reading) as $r
                    | $r == "verified" or ($r == "program" and .counted == true))
                and (.decision.decider.kind == "person")' <<<"$shown" >/dev/null || return 1 ;;
        anchor | session)
            if [ "$kind" = anchor ]; then held=$name; else held=$(holder_anchor "$name"); fi
            [ -n "$held" ] || return 1
            jq -e --arg a "$held" --arg n "$name" 'index($a) != null or index($n) != null' <<<"$chain" >/dev/null || return 1
            want=$(anchor_harnesses "$held")
            jq -e --argjson w "$want" '.decision.decider.harness.source == "observed"
                and (.decision.decider.harness.value as $h | ($h | length > 0) and ($w | index($h)) != null)' <<<"$shown" >/dev/null || return 1 ;;
        *) return 1 ;;
    esac
    text=$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    for said in "go on to $to" "go on to ${to//_/ }"; do
        case "$text" in
            "$said") return 0 ;;
            "$said"[!a-z0-9_.~-]*) [[ ${text#"$said"} =~ ^[[:space:]]+[[:alnum:]_.~-] ]] || return 0 ;;
        esac
    done
    return 1
}

# effective_root <log>: the run's PLUGIN_ROOT as koto applies it now, the
# value it opened with folded with every variables_rebound event in log order
# (a later rebind wins, as koto folds them).
effective_root() {
    jq -rn '[inputs | select(.type == "workflow_initialized" or .type == "variables_rebound")
             | .payload.variables.PLUGIN_ROOT // empty] | last // empty' "$1"
}

# scope_key <log>: "<SCOPE> <roadmap slug or discipline>" from the variables
# the run opened with, or empty when either is missing, as in a session that
# isn't a coordinator run. The name is run-facts' own derivation below; change
# the two together.
scope_key() {
    jq -r 'select(.type == "workflow_initialized") | .payload.variables
        | [(.SCOPE // ""), (if .SCOPE == "roadmap" then (.ROADMAP // "" | split("/") | last | sub("^ROADMAP-"; "") | sub("\\.md$"; "")) else (.DISCIPLINE // "") end)]
        | if any(. == "") then "" else join(" ") end' "$1" 2>/dev/null | head -1
}

# run_copy <log>: the compiled template koto runs the session from (the
# template_path its workflow_initialized event records), when readable.
run_copy() {
    local p
    p=$(jq -r 'select(.type == "workflow_initialized") | .payload.template_path // empty' "$1" | head -1)
    [ -n "$p" ] && [ -r "$p" ] && printf '%s\n' "$p"
}

# run_fingerprint <log>: the structural fingerprint of the compiled template
# the session runs from (template-fingerprint.sh, the same program CI records
# the table with), or nothing when that copy can't be read.
run_fingerprint() {
    local p
    p=$(run_copy "$1") || return 1
    bash "$HERE/template-fingerprint.sh" "$p" 2>/dev/null
}

# compat_verdict <fingerprint> <table>: 0 when the compat table lists the
# template structure <fingerprint> at the table's own (shipped) compat number;
# 1 when it lists it at another number or not at all; 2 when the table can't
# be read.
compat_verdict() {
    [ -r "$2" ] || return 2
    jq -e 'type == "object" and (.compat | type == "number") and (.fingerprints | type == "object")' "$2" >/dev/null || return 2
    [ -n "$1" ] || return 1
    jq -e --arg f "$1" '.fingerprints[$f] == .compat' "$2" >/dev/null && return 0
    return 1
}

# default_template: coordinate.md as shipped beside this script.
default_template() { printf '%s/skills/coordinate/koto-templates/coordinate.md' "$(cd "$HERE/../../.." && pwd -P)"; }

SESSION= STATE= TOKEN= FILE= KEY= SEALED= NAME= FOR= FROM= TEMPLATE= SLUG= AFTER= BEFORE=
SCOPE= EVENT= HAS= AFTER_TIME= STATES= UNIT= LINE= BACK_TO= DEADLINE= FINGERPRINT= EXEC_DIR=
PREFIX= BEFORE_TIME=
WHERE='[]'
ANY=0 ALL=0 WITH_TIME=0 WANT_ID=0 CITED=0
CMD=${1-}
[ -n "$CMD" ] || usage
shift
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --state) [ $# -ge 2 ] || usage; STATE=$2; shift 2 ;;
        --states) [ $# -ge 2 ] || usage; STATES=$2; shift 2 ;;
        --token) [ $# -ge 2 ] || usage; TOKEN=$2; shift 2 ;;
        --file) [ $# -ge 2 ] || usage; FILE=$2; shift 2 ;;
        --key) [ $# -ge 2 ] || usage; KEY=$2; shift 2 ;;
        --sealed) [ $# -ge 2 ] || usage; SEALED=$2; shift 2 ;;
        --name) [ $# -ge 2 ] || usage; NAME=$2; shift 2 ;;
        --for) [ $# -ge 2 ] || usage; FOR=$2; shift 2 ;;
        --from) [ $# -ge 2 ] || usage; FROM=$2; shift 2 ;;
        --after) [ $# -ge 2 ] || usage; AFTER=$2; shift 2 ;;
        --after-time) [ $# -ge 2 ] || usage; AFTER_TIME=$2; shift 2 ;;
        --before) [ $# -ge 2 ] || usage; BEFORE=$2; shift 2 ;;
        --before-time) [ $# -ge 2 ] || usage; BEFORE_TIME=$2; shift 2 ;;
        --prefix) [ $# -ge 2 ] || usage; PREFIX=$2; shift 2 ;;
        --template) [ $# -ge 2 ] || usage; TEMPLATE=$2; shift 2 ;;
        --fingerprint) [ $# -ge 2 ] || usage; FINGERPRINT=$2; shift 2 ;;
        --scope-slug) [ $# -ge 2 ] || usage; SLUG=$2; shift 2 ;;
        --scope) [ $# -ge 2 ] || usage; SCOPE=$2; shift 2 ;;
        --event) [ $# -ge 2 ] || usage; EVENT=$2; shift 2 ;;
        --has) [ $# -ge 2 ] || usage; HAS=$2; shift 2 ;;
        --unit) [ $# -ge 2 ] || usage; UNIT=$2; shift 2 ;;
        --line) [ $# -ge 2 ] || usage; LINE=$2; shift 2 ;;
        --back-to) [ $# -ge 2 ] || usage; BACK_TO=$2; shift 2 ;;
        --deadline) [ $# -ge 2 ] || usage; DEADLINE=$2; shift 2 ;;
        --execution-dir) [ $# -ge 2 ] || usage; EXEC_DIR=$2; [ -n "$EXEC_DIR" ] || usage; shift 2 ;;
        --where) [ $# -ge 2 ] || usage
            case "$2" in ?*=*) ;; *) usage ;; esac
            WHERE=$(jq -nc --argjson w "$WHERE" --arg f "${2%%=*}" --arg v "${2#*=}" '$w + [[$f, $v]]') || usage
            shift 2 ;;
        --any-visit) ANY=1; shift ;;
        --cited) CITED=1; shift ;;
        --all) ALL=1; shift ;;
        --with-time) WITH_TIME=1; shift ;;
        --id) WANT_ID=1; shift ;;
        *) usage ;;
    esac
done

need() { for v in "$@"; do eval "[ -n \"\${$v}\" ]" || usage; done; }

# The log this run has already read. It starts empty whatever the environment
# holds: a reader only ever takes the log from koto, never from its caller.
LOG=

# cmd_check: the `check` subcommand, on SESSION, STATE, SEALED, KEY and ANY,
# reading LOG when this process has read it already. It ends the process with
# its exit status, so a caller that goes on afterwards runs it in a subshell,
# setting the variables it reads (SESSION, STATE, SEALED, KEY, ANY) to what the
# subcommand would have been given.
cmd_check() {
    need SESSION STATE SEALED
    [ -n "$LOG" ] || LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    case "$SEALED" in
        *' sealed:'*) BODY=${SEALED% sealed:*}; SEAL=${SEALED##* sealed:} ;;
        sealed:*) BODY=; SEAL=${SEALED#sealed:} ;;
        *) echo "coord-log: unsealed" >&2; exit 1 ;;
    esac
    SEQ=${SEAL%%:*}
    HASH=${SEAL#*:}
    case "$SEQ" in ''|*[!0-9]*) echo "coord-log: malformed seal" >&2; exit 1 ;; esac
    case "$HASH" in *[!0-9a-f]*|'') echo "coord-log: malformed seal" >&2; exit 1 ;; esac
    if [ "$ANY" = 1 ]; then
        is_entry "$LOG" "$STATE" "$SEQ" || { echo "coord-log: seq $SEQ is not an entry into $STATE" >&2; exit 1; }
    else
        [ "$(latest_entry "$LOG" "$STATE")" = "$SEQ" ] || { echo "coord-log: seq $SEQ is not the latest entry into $STATE" >&2; exit 1; }
    fi
    if [ -n "$KEY" ]; then
        [ -z "$BODY" ] || usage
        T=$(mktemp "${TMPDIR:-/tmp}/coord-log.XXXXXX")
        trap 'rm -f "$T"' EXIT
        "$KOTO" context get "$SESSION" "$KEY" > "$T" || die "cannot read context key $KEY"
        DIGEST=$(sha256 < "$T")
        [ "$(seal_hash "$SESSION" "$STATE" "$SEQ" "$DIGEST")" = "$HASH" ] || { echo "coord-log: $KEY does not match its seal" >&2; exit 1; }
        cat "$T"
    else
        [ -n "$BODY" ] || { echo "coord-log: a file seal needs --key" >&2; exit 1; }
        [ "$(seal_hash "$SESSION" "$STATE" "$SEQ" "$BODY")" = "$HASH" ] || { echo "coord-log: the token does not match its seal" >&2; exit 1; }
    fi
}

# found_token <token> <scope>: 0 when the find's token, its seal stripped,
# names a record this run holds or is putting in its own session: `found` (the
# run's session holds it), and at discipline scope `first` (the rotation
# record_open opens there) or `predecessor coordinate-<slug>-<stamp>` (the
# predecessor the run carries in).
found_token() {
    case "$1" in
        found) return 0 ;;
        first) [ "$2" = discipline ] ;;
        "predecessor "*)
            [ "$2" = discipline ] && [[ ${1#predecessor } =~ ^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$ ]] ;;
        *) return 1 ;;
    esac
}

# cmd_capture: the `capture` subcommand, on SESSION, NAME, FOR, STATE and ANY,
# as cmd_check is for `check`.
cmd_capture() {
    need SESSION NAME
    [ -n "$LOG" ] || LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    V=$(jq -r --arg n "$NAME" --arg f "$FOR" 'select(.type == "variable_captured" and .payload.key == $n) | .payload.value
        | select($f == "" or ((split(" ") | .[1]) == $f))' "$LOG" | tail -1)
    [ -n "$V" ] || exit 1
    if [ -n "$STATE" ]; then
        (SEALED=$V KEY=; cmd_check) >/dev/null || exit 1
    fi
    printf '%s\n' "$V"
}

case "$CMD" in
seal)
    need SESSION STATE
    { [ -n "$TOKEN" ] && [ -z "$FILE$KEY" ]; } || { [ -z "$TOKEN" ] && [ -n "$FILE" ] && [ -n "$KEY" ]; } || usage
    case "$TOKEN" in *'
'*) usage ;; esac
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    SEQ=$(latest_entry "$LOG" "$STATE")
    [ -n "$SEQ" ] || die "the log has no entry into $STATE"
    if [ -n "$TOKEN" ]; then
        printf '%s sealed:%s:%s\n' "$TOKEN" "$SEQ" "$(seal_hash "$SESSION" "$STATE" "$SEQ" "$TOKEN")"
    else
        [ -r "$FILE" ] || usage
        "$KOTO" context add "$SESSION" "$KEY" --from-file "$FILE" >/dev/null || { echo "coord-log: koto context add failed" >&2; exit 66; }
        DIGEST=$(sha256 < "$FILE")
        printf 'sealed:%s:%s\n' "$SEQ" "$(seal_hash "$SESSION" "$STATE" "$SEQ" "$DIGEST")"
    fi
    ;;
check) cmd_check ;;
capture) cmd_capture ;;
directed-since)
    need SESSION FROM
    case "$FROM" in *[!0-9]*) usage ;; esac
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    OUT=$(jq -r --argjson q "$FROM" 'select(.type == "directed_transition" and .seq > $q) | "\(.seq) \(.payload.from)->\(.payload.to)"' "$LOG")
    if [ -n "$OUT" ] && [ "$CITED" = 1 ]; then
        # The run's own decisions, read from koto, never from an argument: a
        # --to is cited by an in-effect settled judgment recorded in this run,
        # in the state the move left, before the move, whose subject is
        # `transition <the state it moved to>`. Its writer is the run's opener
        # as far as koto records it: its observed harness is one koto recorded
        # for the anchor holding the run (decider.session names the run
        # written into, not the writer, so it proves nothing). Its basis names
        # a question this run raised on the visit the move leaves, which its
        # escalation target answered `go on to <that state>` before the move
        # (target_said): a person whose answer counts on this machine, or an
        # anchor above the run's holder as koto links them, never the opener's own anchor or a
        # sibling's. A run with no holder, an entry with no harness, and an
        # entry citing no such answer cite nothing. OPENERS is a set on
        # purpose: an anchor opened again records its harness again. The
        # harness match catches mistakes, not a hostile caller, who can set
        # CLAUDE_CODE_SESSION_ID to any harness id (target_said says more).
        # Decisions that can't be read cite nothing: every --to is reported.
        DEC=$("$KOTO" decisions list "$SESSION" --format v1 --kind judgment 2>/dev/null) || DEC='{}'
        HOLDER=$(holder_anchor "$SESSION")
        OPENERS='[]' CHAIN='[]'
        if [ -n "$HOLDER" ]; then
            OPENERS=$(anchor_harnesses "$HOLDER")
            CHAIN=$(escalation_chain "$HOLDER")
        fi
        OUT=$(printf '%s\n' "$OUT" | while read -r seq edge; do
            f=${edge%%->*} t=${edge#*->} ok=
            # The visit the move leaves (the last entry into its from-state
            # before it) and the move's own time, both from the run's log.
            ENTERED=$(jq -r --arg s "$f" --argjson n "$seq" 'select((.type == "transitioned" or .type == "directed_transition" or .type == "rewound")
                and .payload.to == $s and .seq < $n) | .seq' "$LOG" | tail -1)
            MTIME=$(jq -r --argjson n "$seq" 'select(.seq == $n) | .timestamp | strings' "$LOG" | tail -1)
            if [ "$OPENERS" != '[]' ] && [ -n "$ENTERED" ] && [ -n "$MTIME" ]; then
                for q in $(jq -r --arg s "$SESSION" --arg f "$f" --arg w "transition $t" --argjson n "$seq" --argjson o "$OPENERS" '
                    (.decisions // [])[]
                    | select(.status == "in-effect" and .session == $s)
                    | .decision
                    | select(.kind == "judgment" and .outcome == "settled" and .state == $f and .subject.what == $w
                        and .session.name == $s and .decider.kind == "session"
                        and .decider.harness.source == "observed"
                        and (.decider.harness.value as $h | ($h | length > 0) and ($o | index($h)) != null)
                        and (.log_seq | type) == "number" and .log_seq < $n)
                    | .basis[]? | select(.session == $s) | .id | strings' <<<"$DEC"); do
                    target_said "$SESSION" "$q" "$OPENERS" "$t" "$CHAIN" "$ENTERED" "$seq" "$MTIME" && { ok=1; break; }
                done
            fi
            [ -n "$ok" ] || printf '%s %s\n' "$seq" "$edge"
        done)
    fi
    [ -z "$OUT" ] && exit 0
    printf '%s\n' "$OUT"
    exit 1
    ;;
run-start)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    head -1 "$LOG" | jq -er '.created_at' || die "no created_at in the header"
    ;;
chain-start)
    need SESSION
    # A koto session name, as koto's session-ID rule takes one: a letter,
    # then letters, digits, `.`, `_`, `~` or `-` (`~` is koto's own, for the
    # epoch branches a rewind makes). So no member the walk can reach makes a
    # cursor its own resume refuses.
    RE_NAME='[A-Za-z][A-Za-z0-9._~-]*'
    RE_TIME='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]{1,9})?)?Z'
    RE_CURSOR="^(0|[1-9][0-9]{0,3}) ($RE_TIME) ($RE_TIME) ($RE_NAME)(( $RE_NAME)+)\$"
    RE_SECS='^(0|[1-9][0-9]{0,5})$'
    RE_TIME_ONLY="^$RE_TIME\$"
    [ -z "$BACK_TO" ] || [[ $BACK_TO =~ $RE_TIME_ONLY ]] || usage
    [ -z "$DEADLINE" ] || [[ $DEADLINE =~ $RE_SECS ]] || usage
    if [ -n "$FROM" ]; then
        # A cursor is taken only in the shape a partial line prints it, for
        # this S: the seen list starts at S and holds hops + 1 distinct
        # names, the last of them the member, so a resume can't skip the
        # cycle or 1024-run rules, or walk another session's chain. Its
        # start is checked against the member's own header below, so the
        # check doesn't rest on whoever kept the cursor; its earliest start
        # is one the walk met, so never after that start, and with no hop
        # made, that start itself.
        [[ $FROM =~ $RE_CURSOR ]] || usage
        HOPS=${BASH_REMATCH[1]} START=${BASH_REMATCH[2]} LEAST=${BASH_REMATCH[5]}
        CUR=${BASH_REMATCH[8]} LIST=${BASH_REMATCH[9]}
        [ "$HOPS" -le 1024 ] || usage
        ! [[ ${LEAST:0:16} > ${START:0:16} ]] || usage
        [ "$HOPS" -gt 0 ] || [ "$LEAST" = "$START" ] || usage
        SEEN=" " n=0 last=
        for id in $LIST; do
            case "$SEEN" in *" $id "*) usage ;; esac
            [ "$n" -gt 0 ] || [ "$id" = "$SESSION" ] || usage
            SEEN="$SEEN$id " n=$((n + 1)) last=$id
        done
        [ "$n" = $((HOPS + 1)) ] && [ "$last" = "$CUR" ] || usage
        CUR_LOG=$(session_log "$CUR") || die "no readable log for $CUR"
        AT=$(head -1 "$CUR_LOG" | jq -er '.created_at') || die "no created_at in $CUR's header"
        [ "$AT" = "$START" ] || usage
    else
        LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
        START=$(head -1 "$LOG" | jq -er '.created_at') || die "no created_at in the header"
        CUR=$SESSION CUR_LOG=$LOG SEEN=" $SESSION " HOPS=0 LEAST=$START
    fi
    BEGAN=$SECONDS MOVED=0
    while [ "$HOPS" -lt 1024 ]; do
        # Minutes compare as strings: every time here is the same fixed
        # width up to its minute.
        if [ -n "$BACK_TO" ] && ! [[ ${LEAST:0:16} > ${BACK_TO:0:16} ]]; then break; fi
        if [ -n "$DEADLINE" ] && [ "$MOVED" = 1 ] && [ $((SECONDS - BEGAN)) -ge "$DEADLINE" ]; then
            # A start that isn't a time would make a cursor no resume takes.
            [[ $START =~ $RE_TIME_ONLY ]] || die "$CUR's created_at is not a time"
            [[ $LEAST =~ $RE_TIME_ONLY ]] || die "a created_at the walk met is not a time"
            LIST=${SEEN# }
            printf 'partial %s %s %s %s %s\n' "$HOPS" "$START" "$LEAST" "$CUR" "${LIST% }"
            exit 3
        fi
        PREV=$(continues_of "$CUR" "$CUR_LOG")
        case $? in
            0) ;;
            3) die "$CUR's continues relation isn't a key list" ;;
            *) die "can't list $CUR's continues relation" ;;
        esac
        if [ -n "$PREV" ]; then
            PREV_LOG=$(session_log "$PREV") || break
        else
            # No relation: the run this one carried, if it was a restart.
            DBY=$("$KOTO" context list "$CUR" --prefix koto/links/dispatched-by/ </dev/null) || die "can't list $CUR's dispatched-by links"
            # The run a carry joined this one to (coord/predecessor), and a
            # run opened before the join's dispatched-by link to it.
            JOIN=$("$KOTO" context list "$CUR" --prefix coord/predecessor </dev/null) || die "can't list $CUR's coord/predecessor"
            if printf '%s' "$JOIN" | jq -e 'index("coord/predecessor") != null' >/dev/null; then
                JOIN=$("$KOTO" context get "$CUR" coord/predecessor </dev/null) || die "can't read $CUR's coord/predecessor"
                [[ $JOIN =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || JOIN=
            else
                # jq -e exits 1 when the key is absent; anything else is a
                # listing it couldn't parse, which jq has said on stderr.
                [ $? -eq 1 ] || die "can't parse $CUR's coord/predecessor listing"
                JOIN=
            fi
            WANT=$(scope_key "$CUR_LOG")
            [ -n "$WANT" ] || break
            PREV= PREV_LOG= PREV_AT=
            for id in $JOIN $(printf '%s' "$DBY" | jq -r '.[] | ltrimstr("koto/links/dispatched-by/")'); do
                L=$(session_log "$id") || continue
                jq -e 'select(.type == "workflow_cancelled")' "$L" >/dev/null || continue
                [ "$(scope_key "$L")" = "$WANT" ] || continue
                AT=$(head -1 "$L" | jq -er '.created_at') || continue
                if [ -z "$PREV" ] || [[ $AT > $PREV_AT ]]; then PREV=$id PREV_LOG=$L PREV_AT=$AT; fi
            done
            [ -n "$PREV" ] || break
        fi
        case "$SEEN" in *" $PREV "*) break ;; esac
        START=$(head -1 "$PREV_LOG" | jq -er '.created_at') || die "no created_at in $PREV's header"
        CUR=$PREV CUR_LOG=$PREV_LOG SEEN="$SEEN$PREV " HOPS=$((HOPS + 1)) MOVED=1
        if [[ ${START:0:16} < ${LEAST:0:16} ]]; then LEAST=$START; fi
    done
    # --id: the header session_id of the member the walk ended at.
    if [ "$WANT_ID" = 1 ]; then
        head -1 "$CUR_LOG" | jq -er '.session_id | strings | select(length > 0)' || exit 1
        exit 0
    fi
    # With no bound the start printed is the last member's, as it always was.
    if [ -n "$BACK_TO" ]; then printf '%s\n' "$LEAST"; else printf '%s\n' "$START"; fi
    ;;
predecessor)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    PREV=$(continues_of "$SESSION" "$LOG")
    case $? in
        0) ;;
        3) die "$SESSION's continues relation isn't a key list" ;;
        *) die "can't list $SESSION's continues relation" ;;
    esac
    [ -n "$PREV" ] || exit 1
    session_log "$PREV" >/dev/null || exit 1
    printf '%s\n' "$PREV"
    ;;
fence)
    need SESSION
    LOG=$(session_log "$SESSION") || exit 2
    FENCE=$(jq -cn 'first(inputs | select(.type == "session_superseded") | .payload
        | {by: (.by // ""), by_session_id: (.by_session_id // ""), claude_session: (.actor.claude_session // "")})' "$LOG" 2>/dev/null) \
        || exit 2
    [ -n "$FENCE" ] || exit 1
    printf '%s\n' "$FENCE"
    ;;
run-facts)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    VARS=$(jq -c 'select(.type == "workflow_initialized") | .payload.variables' "$LOG" | head -1)
    [ -n "$VARS" ] || die "no workflow_initialized event"
    # A run whose record was carried in before its own find has run holds it
    # too: record/meta, and a carry marker saying how it came. A successor
    # that took the run over (koto init --supersede) holds
    # koto/superseded-carry-complete, the record its predecessor found,
    # carried at the fence. A run the legacy importer read a GitHub record
    # into holds coord/source.json with `imported: true`, which only the
    # importer's write core (core_import_meta) writes and the find's first
    # tick overwrites (shirabe#2557).
    if ! { FOUND=$(NAME=RECORD_FIND FOR= STATE= ANY=0; cmd_capture) \
            && found_token "${FOUND% sealed:*}" "$(printf '%s' "$VARS" | jq -r '.SCOPE // ""')" \
            && (STATE=record_find SEALED=$FOUND KEY= ANY=1; cmd_check) >/dev/null 2>&1; }; then
        "$KOTO" context exists "$SESSION" record/meta </dev/null >/dev/null 2>&1 || exit 1
        "$KOTO" context exists "$SESSION" koto/superseded-carry-complete </dev/null >/dev/null 2>&1 \
            || "$KOTO" context get "$SESSION" coord/source.json </dev/null 2>/dev/null \
                | jq -e '.imported == true' >/dev/null 2>&1 || exit 1
    fi
    printf '%s' "$VARS" | jq -c '{
        scope: .SCOPE,
        name: (if .SCOPE == "roadmap" then (.ROADMAP | split("/") | last | sub("^ROADMAP-"; "") | sub("\\.md$"; "")) else .DISCIPLINE end),
        repo: .HOST_REPO}'
    ;;
provenance)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    HASH=$(head -1 "$LOG" | jq -r '.template_hash // empty')
    ROOT=$(effective_root "$LOG")
    MINE=$(cd "$HERE/../../.." && pwd -P)
    [ -n "$ROOT" ] && [ "$(cd "$ROOT" 2>/dev/null && pwd -P)" = "$MINE" ] || { echo "coord-log: PLUGIN_ROOT is not this plugin" >&2; exit 1; }
    [ -n "$TEMPLATE" ] || TEMPLATE=$(default_template)
    [ -n "$HASH" ] || { echo "coord-log: the session's header has no template_hash" >&2; exit 1; }
    # A run compiled from a template whose structure the shipped compat table
    # lists at the shipped compat number is one this plugin's scripts can
    # drive, whatever its directive text (coordinate.compat.json; CI's
    # check-template-compat.sh keeps the table honest).
    compat_verdict "$(run_fingerprint "$LOG")" "${TEMPLATE%.md}.compat.json" && exit 0
    # A template that doesn't compile (a reinstall left half-written, say)
    # proves nothing either way, so it falls through to the check below.
    COMPILED=$("$KOTO" template compile "$TEMPLATE") || COMPILED=
    [ -n "$COMPILED" ] && [ "$HASH" = "$(basename "$COMPILED" .json)" ] && exit 0
    # The template no longer compiles to the hash the session opened under:
    # a foreign session, or the plugin rewritten in place since the run
    # opened. koto runs a session from the compiled copy it cached at init,
    # whose content hashes to template_hash (coord-log_engine_test.sh pins
    # this against real koto), so a rewrite leaves the run's own contract
    # unchanged. What tells the two apart is where koto recorded compiling it
    # from: the session passes when that is this template's own path, given
    # absolute, and its compiled copy is still there, whole.
    { IFS= read -r SRC_DIR; IFS= read -r SRC_FILE; } <<EOF
$(head -1 "$LOG" | jq -r '(.template_source_dir // ""), (.template_source_file // "")')
EOF
    RUN_COPY=$(jq -r 'select(.type == "workflow_initialized") | .payload.template_path // empty' "$LOG" | head -1)
    TEMPLATE_DIR=$(cd "$(dirname "$TEMPLATE")" 2>/dev/null && pwd -P) || TEMPLATE_DIR=
    case "$SRC_DIR" in /*) ;; *) SRC_DIR= ;; esac
    if [ -n "$SRC_DIR" ] && [ -n "$TEMPLATE_DIR" ] && [ "$(cd "$SRC_DIR" 2>/dev/null && pwd -P)" = "$TEMPLATE_DIR" ] \
        && [ "$(basename "$SRC_FILE")" = "$(basename "$TEMPLATE")" ] \
        && [ -n "$RUN_COPY" ] && [ -r "$RUN_COPY" ] && [ "$(sha256 < "$RUN_COPY")" = "$HASH" ]; then
        exit 0
    fi
    echo "coord-log: the session was not created from $TEMPLATE" >&2
    exit 1
    ;;
compat)
    if [ -n "$FINGERPRINT" ]; then
        # A fingerprint given directly: the table's verdict alone, since there
        # is no session here whose record/meta could name its own compat.
        [ -z "$SESSION" ] || usage
        [[ $FINGERPRINT =~ ^[0-9a-f]{64}$ ]] || usage
        [ -n "$TEMPLATE" ] || TEMPLATE=$(default_template)
        TABLE=${TEMPLATE%.md}.compat.json
        compat_verdict "$FINGERPRINT" "$TABLE"
        RC=$?
        [ $RC -eq 2 ] && die "the compat table $TABLE can't be read"
        jq -r --arg f "$FINGERPRINT" '"\(.fingerprints[$f] // "-") \(.compat) \($f)"' "$TABLE"
        exit $RC
    fi
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    FP=$(run_fingerprint "$LOG") || FP=
    [ -n "$TEMPLATE" ] || TEMPLATE=$(default_template)
    TABLE=${TEMPLATE%.md}.compat.json
    compat_verdict "$FP" "$TABLE"
    RC=$?
    [ $RC -eq 2 ] && die "the compat table $TABLE can't be read"
    # The run's own compat, as its record/meta keeps it (template_compat,
    # written when the run started, was carried or was taken over;
    # shirabe#1333), when it was recorded for the structure the run runs: a
    # run whose fingerprint the table no longer lists still names its compat.
    # A run with none recorded, or a record naming another structure, is
    # looked up in the table. The exit status is the table's verdict either way.
    # record/meta is read through the record's seam (state-read.sh --meta),
    # the one script outside the entry writer that reads a record/ key.
    OWN=
    [ -z "$FP" ] || OWN=$(bash "$HERE/state-read.sh" --session "$SESSION" --meta < /dev/null 2> /dev/null \
        | jq -r --arg f "$FP" 'objects | select(.template_fingerprint == $f) | .template_compat
            | select(type == "number" and . >= 1 and . == floor)' 2> /dev/null)
    jq -r --arg f "$FP" --arg own "$OWN" '"\(if $own != "" then $own elif $f == "" then "-" else (.fingerprints[$f] // "-") end) \(.compat) \(if $f == "" then "unreadable" else $f end)"' "$TABLE"
    exit $RC
    ;;
plugin-root)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    ROOT=$(effective_root "$LOG")
    REBIND=false
    if RUN_COPY=$(run_copy "$LOG") && jq -e '.variables.PLUGIN_ROOT.rebind == true' "$RUN_COPY" >/dev/null; then
        REBIND=true
    fi
    jq -nc --arg r "$ROOT" --argjson b "$REBIND" '{root: $r, rebind: $b}'
    ;;
template-hash)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    HASH=$(head -1 "$LOG" | jq -r '.template_hash // empty')
    [ -n "$HASH" ] || { echo "coord-log: the session's header has no template_hash" >&2; exit 1; }
    printf '%s\n' "$HASH"
    ;;
live-session)
    need SLUG
    case "$SLUG" in *[!a-z0-9-]*) usage ;; esac
    LIVE=
    n=0
    # A run's name is coordinate-<slug>-<UTC stamp>; matching the stamp keeps a
    # longer slug (a -v2 roadmap) from reading as this scope's run.
    for id in $("$KOTO" session list | jq -r --arg p "coordinate-$SLUG-" '.[] | select(.parent_workflow == null) | .id | select(startswith($p) and (.[($p | length):] | test("^[0-9]{8}T[0-9]{6}Z$")))'); do
        live_run "$id" || continue
        [ "$ALL" = 1 ] && printf '%s\n' "$id"
        LIVE=$id
        n=$((n + 1))
    done
    [ $n -eq 0 ] && exit 1
    [ "$ALL" = 1 ] && exit 0
    [ $n -gt 1 ] && { echo "coord-log: several live sessions for $SLUG" >&2; exit 3; }
    printf '%s\n' "$LIVE"
    ;;
live-runs)
    n=0
    RUN_IDS='select(.parent_workflow == null) | .id | strings | select(test("^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$"))'
    if [ -n "$EXEC_DIR" ]; then
        # Only the sessions koto finds at or under the directory: one list,
        # and no other koto call when none of them is a run.
        IDS=$("$KOTO" session list --execution-dir "$EXEC_DIR" </dev/null) || exit 4
        IDS=$(printf '%s' "$IDS" | jq -r ".sessions | if type == \"array\" then .[] else error(\"rows\") end | $RUN_IDS") || exit 4
        IDS=$(printf '%s\n' "$IDS" | LC_ALL=C sort)
    else
        IDS=$("$KOTO" session list | jq -r ".[] | $RUN_IDS" | LC_ALL=C sort)
    fi
    for id in $IDS; do
        live_run "$id" || continue
        printf '%s\n' "$id"
        n=$((n + 1))
    done
    [ $n -eq 0 ] && exit 1
    exit 0
    ;;
slug)
    need SCOPE NAME
    SLUG=$(printf '%s-%s' "$SCOPE" "$NAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9-\n' '-' | tr -s '-')
    printf '%s\n' "${SLUG%-}"
    ;;
action-runs)
    need SESSION STATE
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    OUT=$(jq -nc --arg s "$STATE" --arg dir "${LOG%/*}" '
        reduce (inputs | select(.type != null)) as $e (null;
            if ($e.type == "transitioned" or $e.type == "directed_transition" or $e.type == "rewound") and $e.payload.to == $s then
                {entry: $e.seq, entered: $e.timestamp, failed: 0, stderr: "", run: "", dir: $dir}
            elif . == null or $e.payload.state != $s then .
            elif $e.type == "default_action_executed" and $e.payload.exit_code != 0 then
                .failed += 1 | .stderr = ($e.payload.stderr // "")
            elif $e.type == "background_started" then .run = ($e.payload.run_id // "")
            else . end) // empty' "$LOG") || die "cannot read $LOG"
    [ -n "$OUT" ] || die "the log has no entry into $STATE"
    printf '%s\n' "$OUT"
    ;;
count)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    N=$(wc -l < "$LOG") || die "cannot read $LOG"
    echo $((N - 1))
    ;;
vars)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    VARS=$(jq -c 'select(.type == "workflow_initialized") | .payload.variables' "$LOG" | head -1)
    [ -n "$VARS" ] || die "no workflow_initialized event"
    printf '%s\n' "$VARS"
    ;;
entered)
    need SESSION STATE
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    [ -n "$(latest_entry "$LOG" "$STATE")" ] || exit 1
    ;;
current)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    CUR=$(jq -r 'select(.type == "transitioned" or .type == "directed_transition" or .type == "rewound") | "\(.payload.to) \(.seq)"' "$LOG" | tail -1)
    [ -n "$CUR" ] || exit 1
    printf '%s\n' "$CUR"
    ;;
entries)
    # `entry` for several states in one pass, for a check script that would
    # otherwise start this script once per state. A log jq can't read ends
    # in a read failure (jq prints only after reading the whole log), as
    # `entry` does under pipefail, never in a "0" that reads as no entry.
    need SESSION STATES
    re='^[a-z0-9_]+(,[a-z0-9_]+)*$'
    [[ $STATES =~ $re ]] || usage
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    jq -nr --arg ss "$STATES" '($ss | split(",")) as $want
        | reduce (inputs | select((.type == "transitioned" or .type == "directed_transition" or .type == "rewound")
                and (.payload.to as $t | $want | index([$t]) != null))) as $e
            ({}; .[$e.payload.to] = "\($e.seq) \($e.payload.from // "")")
        | . as $m | $want[] | if $m[.] then "\(.) \($m[.])" else "\(.) 0" end' "$LOG" || die "cannot read $LOG"
    ;;
keys-before)
    need SESSION PREFIX BEFORE_TIME
    re='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z$'
    [[ $BEFORE_TIME =~ $re ]] || usage
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    # Each key's latest write, to the second. A write with no readable time
    # counts as later than any T, so its key is never printed.
    jq -nr --arg p "$PREFIX" --arg t "${BEFORE_TIME:0:19}" --arg re "$re" '
        reduce (inputs | select(.type == "context_added" and (.payload.key | type == "string" and startswith($p)))) as $e
            ({}; .[$e.payload.key] = ([.[$e.payload.key] // "",
                ($e.timestamp | if type == "string" and test($re) then .[0:19] else "~" end)] | max))
        | to_entries[] | select(.value < $t) | .key' "$LOG" || die "cannot read $LOG"
    ;;
entry|evidence|captures)
    if [ "$CMD" = captures ]; then need SESSION NAME; else need SESSION STATE; fi
    for n in "$AFTER" "$BEFORE"; do case "$n" in *[!0-9]*) usage ;; esac; done
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    A=${AFTER:-0} B=${BEFORE:-}
    case "$CMD" in
    entry)
        OUT=$(jq -r --arg s "$STATE" --arg b "$B" 'select((.type == "transitioned" or .type == "directed_transition" or .type == "rewound")
            and .payload.to == $s and ($b == "" or .seq < ($b | tonumber)))
            | "\(.seq) \(.payload.from // "")" + (if $t == 1 then " \(.timestamp)" else "" end)' --argjson t "$WITH_TIME" "$LOG" | tail -1) || die "cannot read $LOG"
        ;;
    evidence)
        OUT=$(jq -c --arg s "$STATE" --argjson a "$A" --arg b "$B" --argjson w "$WHERE" --arg h "$HAS" '
            select(.type == "evidence_submitted" and .payload.state == $s
                and .seq > $a and ($b == "" or .seq < ($b | tonumber)))
            | (.payload.fields // {}) as $f
            | select(all($w[]; ($f[.[0]] // "" | tostring) as $v
                    | (.[1] | if . == "" then [""] else split("|") end) | index([$v]) != null)
                and ($h == "" or ($f[$h] // null) != null))
            | {seq, timestamp, fields: $f}' "$LOG" | if [ "$ALL" = 1 ]; then cat; else tail -1; fi) || die "cannot read $LOG"
        ;;
    captures)
        OUT=$(jq -c --arg n "$NAME" --argjson a "$A" --arg b "$B" 'select(.type == "variable_captured" and .payload.key == $n
            and .seq > $a and ($b == "" or .seq < ($b | tonumber))) | {seq, timestamp, value: .payload.value}' "$LOG") || die "cannot read $LOG"
        ;;
    esac
    [ -n "$OUT" ] || exit 1
    printf '%s\n' "$OUT"
    ;;
unit)
    need SESSION
    case "$BEFORE" in *[!0-9]*) usage ;; esac
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    OUT=$(jq -rs --arg b "$BEFORE" --arg ev "$EVENT" '
        [.[] | select(.type != null and ($b == "" or .seq < ($b | tonumber)))] as $e
        | def cap($k; $q): [$e[] | select(.type == "variable_captured" and .payload.key == $k and .seq < $q)] | last
            | (.payload.value // "") | tostring | split(" ") | .[0] // "";
          ([$e[] | select((.type == "transitioned" or .type == "directed_transition" or .type == "rewound")
            and .payload.to == "take_report")] | last) as $leg
        | ([$e[] | select(.type == "evidence_submitted" and .payload.state == "wait"
            and (if $ev == "" then (.payload.fields.unit // null) != null
                 else ((.payload.fields.event // "") | tostring) as $got | ($ev | split("|") | index([$got]) != null) end))] | last) as $w
        | if $leg != null and ($leg.payload.from // "") == "wait_leg" and ($w == null or $leg.seq > $w.seq) then
            cap("WAIT_REQ"; $leg.seq) as $r | cap("WAIT_LEG"; $leg.seq) as $l
            | if ($r | test("^[a-z0-9_][a-z0-9_-]{0,63}$")) and ($l | test("^[a-z0-9_-]+$")) then "leg \($r):\($l)" else "unusable" end
          elif $w != null then "topic \(($w.payload.fields.unit // "") | tostring)"
          else empty end' "$LOG") || die "cannot read $LOG"
    [ -n "$OUT" ] || exit 1
    [ "$OUT" = unusable ] && { echo "coord-log: the leg captures are not a request id and a leg" >&2; exit 3; }
    printf '%s\n' "$OUT"
    ;;
wakes)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    # One pass over the log: a wake stays open until the next `wait` evidence,
    # and the first WAIT_REQ or QUIET capture inside it says what it was for.
    jq -cn --arg t "$AFTER_TIME" '
        def secs: (. // "") | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0;
        def close: if .open == null then . else .keys += (.open.k // [""]) | .open = null end;
        ($t | if . == "" then null else secs end) as $cut
        | reduce (inputs | select(.type != null)) as $x ({open: null, keys: []};
            if $x.type == "evidence_submitted" and $x.payload.state == "wait" then
              close
              | (($x.payload.fields // {}) | (.event // "") | tostring) as $ev
              | (($x.payload.fields // {}) | (.unit // "") | tostring) as $u
              | if ($cut != null and ($x.timestamp | secs) <= $cut) then .
                elif ($ev == "report" or $ev == "progress" or $ev == "merged" or $ev == "checks") then .open = {ev: $ev, k: [$u]}
                elif ($ev == "leg" or $ev == "quiet") then .open = {ev: $ev, k: null}
                elif $ev == "resume" then .open = {ev: $ev, k: [""]}
                else . end
            elif $x.type == "variable_captured" and .open != null and .open.k == null then
              (($x.payload.value // "") | tostring | sub(" sealed:.*$"; "") | split(" ")) as $w
              | if .open.ev == "leg" and $x.payload.key == "WAIT_REQ" then
                  .open.k = [if ($w[0] // "") == "" or $w[0] == "none" then "" else "leg " + $w[0] end]
                elif .open.ev == "quiet" and $x.payload.key == "QUIET" then
                  .open.k = ((if ($w[0] == "first-silence" or $w[0] == "second-silence") then $w[1:] else [] end)
                             | if length == 0 then [""] else . end)
                else . end
            else . end)
        | close
        | reduce .keys[] as $k ({}; .[$k] += 1)' "$LOG" || die "cannot read $LOG"
    ;;
wake-record)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    # One pass over the log builds each wake's window (see the header); the
    # cause, unit and acted are read from it after.
    WAKES=$(jq -cn --arg t "$AFTER_TIME" '
        def secs: (. // "") | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0;
        def close: if .cur == null then . else .out += [.cur] | .cur = null end;
        def word: (. // "") | tostring | sub(" sealed:.*$"; "") | split(" ") | .[0] // "";
        ($t | if . == "" then null else secs end) as $cut
        | reduce (inputs | select(.type != null)) as $x ({cur: null, out: []};
            if $x.type == "evidence_submitted" and $x.payload.state == "wait" then
              ($x.payload.fields // {}) as $f
              | (($f.event // "") | tostring) as $ev
              | ($f.wake // null) as $wk
              | if $wk == null and $ev == "leg" and .cur != null and .cur.wake == "ring" then .
                else close
                  | if ($wk != null and ($wk | type) == "string") or $ev == "report" or $ev == "progress" or $ev == "checks" then
                      .cur = {time: $x.timestamp, wake: ($wk // (if $ev == "checks" then "checks" else "message" end)),
                              ev: $ev, unit: (($f.unit // "") | tostring), trans: [], req: null, questions: false, results: false}
                    else . end
                end
            elif .cur == null then .
            elif ($x.type == "transitioned" or $x.type == "directed_transition" or $x.type == "rewound") then
              .cur.trans += ["\(($x.payload.from // "") | tostring)>\(($x.payload.to // "") | tostring)"]
            elif $x.type == "variable_captured" and $x.payload.key == "WAIT_REQ" and .cur.req == null then
              ($x.payload.value | word) as $r | if $r == "" or $r == "none" then . else .cur.req = $r end
            elif $x.type == "variable_captured" and $x.payload.key == "QUESTIONS" then
              if ($x.payload.value | word) == "questions" then .cur.questions = true else .cur.results = true end
            else . end)
        | close
        | .out[]
        | select($cut == null or ((.time | secs) > $cut))
        | ["wait>resume_read", "resume_read>wait",
           "wait>leg_pick", "resume_read>leg_pick", "leg_pick>wait",
           "leg_pick>wait_leg", "wait_leg>leg_pick", "wait_leg>wait",
           "wait>checks_facts", "resume_read>checks_facts", "checks_facts>wait",
           "wait>quiet_check", "resume_read>quiet_check", "quiet_check>wait"] as $noop
        | (if .ev == "checks" or .wake == "checks" then "checks"
           elif .wake == "bound" then "bound"
           elif .wake == "ring" then (if .questions then "question" else "report" end)
           elif .ev == "report" then "report"
           else "message" end) as $cause
        | any(.trans[]; . as $s | $noop | index([$s]) == null) as $acted
        | {time,
           cause: $cause,
           causes: ([$cause]
                    + (if .questions and $cause != "question" then ["question"] else [] end)
                    + (if .wake == "ring" and $cause == "question" and .results then ["report"] else [] end)),
           unit: (if .wake == "bound" and .ev != "checks" then "" else .unit end),
           req: (if .wake == "ring" and $acted then .req else null end),
           acted: $acted}' "$LOG") || die "cannot read $LOG"
    [ -n "$WAKES" ] || exit 0
    # A ring's unit is its request's holding topic; the holdings are read only
    # when some ring named a request, and a failed read leaves `leg <request>`.
    HOLD='[]'
    if printf '%s\n' "$WAKES" | jq -e 'select(.req != null)' > /dev/null; then
        HOLD=$(bash "$HERE/state-holding.sh" --session "$SESSION" --list 2> /dev/null) || HOLD='[]'
        printf '%s' "$HOLD" | jq -e 'type == "array"' > /dev/null 2>&1 || HOLD='[]'
    fi
    printf '%s\n' "$WAKES" | jq -c --argjson h "$HOLD" '
        . as $w
        | {time, cause, causes,
           unit: (if .req == null then .unit
                  else ([$h[] | select((.return_path // "") | tostring | startswith("leg \($w.req):")) | .worker] | first)
                       // "leg \($w.req)" end),
           acted}' || die "cannot read the wakes"
    ;;
ring-tick)
    need SESSION
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    RING=$(jq -n '
        reduce (inputs | select(.type != null)) as $x (false;
            if $x.type == "evidence_submitted" and $x.payload.state == "wait" then
              ($x.payload.fields // {}) as $f
              | $f.event == "leg" and ($f.wake == "ring" or (. and ($f.wake // null) == null))
            elif ($x.type == "transitioned" or $x.type == "directed_transition" or $x.type == "rewound")
              and $x.payload.from == "leg_pick" and $x.payload.to == "wait" then false
            else . end)' "$LOG") || die "cannot read $LOG"
    [ "$RING" = true ] || exit 1
    ;;
result-line)
    need SESSION UNIT LINE
    [[ $LINE =~ ^[a-z][a-z0-9_]*$ ]] || usage
    LOG=$(session_log "$SESSION") || die "no readable log for $SESSION"
    # Each line trimmed, so a block the coordinator pasted indented or inside
    # a code fence reads the same; the message's last block is its result.
    OUT=$(jq -c --arg u "$UNIT" --arg k "$LINE" --argjson all "$ALL" '
        def trim: sub("^[ \t]+"; "") | sub("[ \t\r]+$"; "");
        select(.type == "evidence_submitted" and .payload.state == "wait")
        | (.payload.fields // {}) as $f
        | select(($f.event // "" | tostring) as $ev | $ev == "report" or $ev == "progress")
        | select(($f.unit // "" | tostring) == $u)
        | ($f.report // "" | tostring | split("\n") | map(trim)) as $l
        | ([range(0; $l | length) | select($l[.] == "=== RESULT ===")] | last) as $open
        | select($open != null)
        | ([range($open + 1; $l | length) | select($l[.] == "=== END RESULT ===")] | first) as $close
        | select($close != null)
        | $l[$open + 1:$close] as $block
        | ([$block[] | select(startswith($k + "="))] | last) as $v
        | select($v != null)
        | {seq, timestamp,
           session: ([$block[] | select(startswith("session=")) | ltrimstr("session=")] | last // ""),
           value: ($v | ltrimstr($k + "="))}
          + (if $all == 1 then {prs: [$block[] | select(startswith("pr=")) | ltrimstr("pr=")]} else {} end)' "$LOG" \
        | if [ "$ALL" = 1 ]; then jq -sc 'reverse | .[]'; else tail -1; fi) || die "cannot read $LOG"
    [ -n "$OUT" ] || exit 1
    printf '%s\n' "$OUT"
    ;;
*) usage ;;
esac
