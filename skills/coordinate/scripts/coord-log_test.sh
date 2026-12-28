#!/usr/bin/env bash
# coord-log_test.sh -- coord-log.sh and coord-verdict.sh over prepared session
# logs, offline, through the koto stand-in. The engine test proves the same
# behaviour against real koto; this one runs everywhere, including the bash
# 3.2 floor and macOS, where shasum rather than sha256sum does the hashing.
#
# Covers: seal and check (latest visit, --any-visit, an edited hash, another
# state's or session's seal, an unsealed token), seal --file and check --key,
# capture with and without --for and --state, directed-since, run-facts (the
# found tokens it accepts, no record number, and no run-store subcommand),
# run-start, action-runs (what counts as a failed run, and only since the
# latest entry), vars, entered, entry, evidence (--where, --has), captures,
# keys-before, unit (the message and leg paths), count, slug, live-session --all, live-runs, wakes,
# wake-record (each cause, a ring resolved to report or question, causes naming a
# question that arrived beside a report, the unit
# from the holding on the leg, every non-acting path, and that it writes nothing),
# result-line (a report's or progress message's last result block, the latest
# carrying the key, never another unit's, a merged event's, a line outside a
# block or an unterminated block; an indented block trimmed), the refusal of
# a header whose schema_version isn't 1, provenance by template hash and
# plugin root (and, after the plugin is rewritten in place, by the template
# path koto compiled the run from and the compiled copy it runs), and
# coord-verdict.sh's exit codes for a valid, a stale and an unknown token,
# its refusal of the retired handoff file's `predecessor handoff:<sha>`, and
# the detail it prints on a hold at record and verified_confirm: this visit's
# expectation and reason, and no value when the key is absent, unreadable or
# from another visit or verdict, the exit code 4 throughout.
#
# Usage: bash skills/coordinate/scripts/coord-log_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
CL="$HERE/coord-log.sh"
CV="$HERE/coord-verdict.sh"

run_suite() { # run_suite <label>: every case, under the current PATH
    local S=coordinate-demo-20260926T080000Z L=$1
    rm -rf "$KOTO_STORE/sessions/$S" "$KOTO_STORE/context/$S"
    found_session "$S" "$(roadmap_vars demo)"
    # A per-unit capture beside the find's, sealed at the same visit, for the
    # --for reads below.
    log_capture "$S" PER_UNIT "$(bash "$CL" seal --session "$S" --state record_find --token "pick 7")"
    CAP1=$(bash "$CL" capture --session "$S" --name RECORD_FIND)
    bash "$CL" check --session "$S" --state record_find --sealed "$CAP1" && ok "$L: check accepts the latest visit" || bad "$L: check accepts the latest visit"
    eq "$L: run-facts names the scope, name and host, and no record number" '{"scope":"roadmap","name":"demo","repo":"acme/widgets"}' "$(bash "$CL" run-facts --session "$S")"
    bash "$CL" run-store --session "$S" > /dev/null 2>&1; eq "$L: run-store is no subcommand" 64 $?
    eq "$L: run-start" 2026-09-26T08:00:00.000Z "$(bash "$CL" run-start --session "$S")"
    eq "$L: vars" roadmap "$(bash "$CL" vars --session "$S" | jq -r .SCOPE)"
    bash "$CL" entered --session "$S" --state record_find; eq "$L: entered finds a visited state" 0 $?
    bash "$CL" entered --session "$S" --state dispatch; eq "$L: entered reports an unvisited state" 1 $?
    eq "$L: current is the latest transition's target and its sequence" "reconcile 5" "$(bash "$CL" current --session "$S")"
    bash "$CV" --session "$S" --state record_find --capture "$CAP1"; eq "$L: coord-verdict maps found to 10" 10 $?
    bash "$CV" --session "$S" --state record_find --capture "found 8 ${CAP1#found }" 2>/dev/null; eq "$L: an edited token is refused" 1 $?
    bash "$CV" --session "$S" --state record_find --capture "found" 2>/dev/null; eq "$L: an unsealed token is refused" 1 $?
    bash "$CV" --session "$S" --state reconcile --capture "$CAP1" 2>/dev/null; eq "$L: another state's seal is refused" 1 $?
    B=$(bash "$CL" seal --session "$S" --state record_find --token "bogus 1")
    bash "$CV" --session "$S" --state record_find --capture "$B"; eq "$L: an unknown verdict exits 3" 3 $?
    # A second visit supersedes the first seal.
    log_to "$S" reconcile record_find
    log_capture "$S" PER_UNIT "$(bash "$CL" seal --session "$S" --state record_find --token "pick 9")"
    log_capture "$S" RECORD_FIND "$(bash "$CL" seal --session "$S" --state record_find --token found)"
    bash "$CV" --session "$S" --state record_find --capture "$CAP1" 2>/dev/null; eq "$L: a superseded seal is refused" 1 $?
    bash "$CL" check --session "$S" --state record_find --sealed "$CAP1" --any-visit && ok "$L: --any-visit accepts an earlier real visit" || bad "$L: --any-visit accepts an earlier real visit"
    bash "$CL" capture --session "$S" --name PER_UNIT --for 7 --state record_find >/dev/null 2>&1; eq "$L: capture --state refuses a superseded value" 1 $?
    bash "$CL" capture --session "$S" --name PER_UNIT --for 7 --state record_find --any-visit >/dev/null && ok "$L: capture --any-visit accepts a per-unit value" || bad "$L: capture --any-visit accepts a per-unit value"
    eq "$L: capture reads the latest" "pick 9" "$(bash "$CL" capture --session "$S" --name PER_UNIT | cut -d' ' -f1-2)"
    eq "$L: run-facts still reads the latest find" roadmap "$(bash "$CL" run-facts --session "$S" | jq -r .scope)"
    # The find's other tokens: none and malformed are no found record; a
    # number after found is no token this find seals.
    for tok in none malformed "found 7" "found 7 session" "move 7"; do
        log_to "$S" reconcile record_find
        log_capture "$S" RECORD_FIND "$(bash "$CL" seal --session "$S" --state record_find --token "$tok")"
        bash "$CL" run-facts --session "$S" > /dev/null 2>&1; eq "$L: run-facts after \`$tok\` has no found record" 1 $?
    done
    log_to "$S" reconcile record_find
    log_capture "$S" RECORD_FIND "$(bash "$CL" seal --session "$S" --state record_find --token found)"
    bash "$CL" capture --session "$S" --name NOPE; eq "$L: an absent capture exits 1" 1 $?
    # Another session's seal.
    S2=coordinate-other-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S2"; found_session "$S2" "$(roadmap_vars other)"
    bash "$CL" check --session "$S" --state record_find --sealed "$(bash "$CL" capture --session "$S2" --name RECORD_FIND)" --any-visit 2>/dev/null; eq "$L: another session's seal is refused" 1 $?
    # seal --file and check --key.
    printf '{"verdict":"durable"}' > "$T/v.json"
    SF=$(bash "$CL" seal --session "$S" --state record_find --file "$T/v.json" --key coord/v)
    eq "$L: check --key prints the verified bytes" '{"verdict":"durable"}' "$(bash "$CL" check --session "$S" --state record_find --sealed "$SF" --key coord/v)"
    printf 'forged' > "$KOTO_STORE/context/$S/coord/v"
    bash "$CL" check --session "$S" --state record_find --sealed "$SF" --key coord/v >/dev/null 2>&1; eq "$L: an edited context value is refused" 1 $?
    # directed-since.
    bash "$CL" directed-since --session "$S" --from 0 >/dev/null; eq "$L: no directed transition" 0 $?
    log_ev "$S" directed_transition '{"from":"record_find","to":"dispatch"}'
    OUT=$(bash "$CL" directed-since --session "$S" --from 0); eq "$L: a directed transition is reported" 1 $?
    case "$OUT" in *"record_find->dispatch"*) ok "$L: the report names the edge" ;; *) bad "$L: the report names the edge" "$OUT" ;; esac
    # template-hash: the header's hash, which a resume compares itself.
    eq "$L: template-hash prints the header's hash" feedface "$(bash "$CL" template-hash --session "$S")"
    # provenance: the stand-in compiles to $KOTO_COMPILED_HASH.
    bash "$CL" provenance --session "$S"; eq "$L: provenance passes for the matching template hash" 0 $?
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S" 2>/dev/null; eq "$L: provenance fails for another template" 1 $?
    S3=coordinate-alien-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S3"; found_session "$S3" "$(roadmap_vars alien | jq -c '.PLUGIN_ROOT = "/elsewhere"')"
    bash "$CL" provenance --session "$S3" 2>/dev/null; eq "$L: provenance fails for another plugin root" 1 $?
    # The plugin rewritten in place since the run opened: the shipped template
    # now compiles to another hash, but koto opened the run from the shipped
    # template's path and still holds the compiled copy it runs it from.
    local SHIPPED="$PLUGIN_ROOT_REAL/skills/coordinate/koto-templates/coordinate.md" S5=coordinate-swap-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S5"; found_session "$S5" "$(roadmap_vars swap)"
    H5=$(opened_from "$S5" "$SHIPPED" '{"compiled":"as opened"}')
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S5"; eq "$L: provenance passes after the plugin is rewritten in place" 0 $?
    rm -f "$KOTO_STORE/cache/$H5.json"
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S5" 2>/dev/null; eq "$L: provenance fails once the run's compiled copy is gone" 1 $?
    opened_from "$S5" "$SHIPPED" '{"compiled":"as opened"}' >/dev/null
    printf 'edited' > "$KOTO_STORE/cache/$H5.json"
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S5" 2>/dev/null; eq "$L: provenance fails when the run's compiled copy no longer matches its hash" 1 $?
    # A reinstall that left the shipped template uncompilable.
    opened_from "$S5" "$SHIPPED" '{"compiled":"as opened"}' >/dev/null
    KOTO_COMPILE_FAIL=1 bash "$CL" provenance --session "$S5"; eq "$L: provenance passes when the rewritten template doesn't compile" 0 $?
    # koto opened the run through a symlink to the shipped directory.
    rm -rf "$T/linked"; ln -s "$PLUGIN_ROOT_REAL/skills/coordinate/koto-templates" "$T/linked"
    opened_from "$S5" "$T/linked/coordinate.md" '{"compiled":"as opened"}' >/dev/null
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S5"; eq "$L: provenance passes for a source directory reached through a symlink" 0 $?
    # A foreign session: opened from a real copy of the template at another path.
    local S6=coordinate-foreign-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S6"; found_session "$S6" "$(roadmap_vars foreign)"
    mkdir -p "$T/elsewhere"; cp "$SHIPPED" "$T/elsewhere/coordinate.md"
    opened_from "$S6" "$T/elsewhere/coordinate.md" '{"compiled":"foreign"}' >/dev/null
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S6" 2>/dev/null; eq "$L: provenance fails for a session opened from another template path" 1 $?
    opened_from "$S6" "$PLUGIN_ROOT_REAL/skills/coordinate/koto-templates/other.md" '{"compiled":"foreign"}' >/dev/null
    KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S6" 2>/dev/null; eq "$L: provenance fails for another template beside the shipped one" 1 $?
    # A relative source directory names no fixed place, so it never matches,
    # even one that would resolve to the shipped directory from here.
    opened_from "$S6" "skills/coordinate/koto-templates/coordinate.md" '{"compiled":"foreign"}' >/dev/null
    (cd "$PLUGIN_ROOT_REAL" && KOTO_COMPILED_HASH=deadbeef bash "$CL" provenance --session "$S6" 2>/dev/null); eq "$L: provenance fails for a relative source directory" 1 $?
    bash "$CL" frobnicate 2>/dev/null; eq "$L: an unknown subcommand is a usage error" 64 $?
    event_reads "$L"
}

event_reads() { # event_reads <label>: entry, evidence, captures, unit, count, slug, live-session --all, the schema check
    local S=coordinate-events-20260926T080000Z L=$1
    rm -rf "$KOTO_STORE/sessions/$S" "$KOTO_STORE/context/$S"
    log_new "$S" "$(roadmap_vars events)"                                      # seq 1-2
    log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:00:00.000Z   # 3
    log_to "$S" wait report_facts                                              # 4
    log_evidence "$S" wait '{"event":"merged","unit":"beta"}'                  # 5
    log_evidence "$S" wait '{"event":"tick"}'                                  # 6
    eq "$L: entry prints the seq and the source" "4 wait" "$(bash "$CL" entry --session "$S" --state report_facts)"
    bash "$CL" entry --session "$S" --state report_facts --before 4; eq "$L: entry before the only entry is none" 1 $?
    eq "$L: entry --with-time adds the entry's timestamp" "4 wait 2026-09-26T10:00:00.000Z" "$(bash "$CL" entry --session "$S" --state report_facts --with-time)"
    bash "$CL" entry --session "$S" --state wait --with-time >/dev/null 2>&1; eq "$L: entry --with-time into a state never entered is none" 1 $?
    local S2=coordinate-twice-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S2" "$KOTO_STORE/context/$S2"
    log_new "$S2" "$(roadmap_vars twice)"                                      # seq 1-2
    log_to "$S2" pick_facts wait 2026-09-26T09:00:00.000Z                     # 3
    log_to "$S2" wait decision_apply 2026-09-26T09:05:00.000Z                 # 4
    log_to "$S2" pick_facts wait 2026-09-26T09:10:00.000Z                     # 5
    eq "$L: entry --with-time into a state entered twice is the latest" "5 pick_facts 2026-09-26T09:10:00.000Z" "$(bash "$CL" entry --session "$S2" --state wait --with-time)"
    eq "$L: entry --with-time --before takes the earlier one" "3 pick_facts 2026-09-26T09:00:00.000Z" "$(bash "$CL" entry --session "$S2" --state wait --before 5 --with-time)"
    # entries is entry for each state at once: the same "<seq> <from>" as
    # entry prints, the latest when a state was entered twice, and "0" where
    # entry finds none, in the order asked. A directed transition and a
    # rewind count as entries, as they do for entry, and an entry with no
    # "from" prints the empty from entry prints.
    log_ev "$S2" directed_transition '{"from":"wait","to":"jumped"}'           # 6
    log_ev "$S2" rewound '{"to":"rewound_into"}'                               # 7
    local want="" st e
    for st in wait decision_apply never_entered pick_facts jumped rewound_into; do
        e=$(bash "$CL" entry --session "$S2" --state "$st") || e=0
        want="$want$st $e
"
    done
    eq "$L: entries is entry for each state, in order" "$want" "$(bash "$CL" entries --session "$S2" --states wait,decision_apply,never_entered,pick_facts,jumped,rewound_into)
"
    bash "$CL" entries --session "$S2" --states 'wait,Bad State' >/dev/null 2>&1; eq "$L: entries refuses a state name outside [a-z0-9_]" 64 $?
    bash "$CL" entries --session "$S2" >/dev/null 2>&1; eq "$L: entries needs --states" 64 $?
    # A log jq can't read is a read failure, never a "0" that reads as no entry.
    cp "$KOTO_STORE/sessions/$S2/koto-$S2.state.jsonl" "$T/twice"
    printf '{"seq":8,"type":"transitioned","payload":{"to":"wait"\n' >> "$KOTO_STORE/sessions/$S2/koto-$S2.state.jsonl"
    out=$(bash "$CL" entries --session "$S2" --states wait 2>/dev/null); rc=$?
    eq "$L: entries on a log with a broken line is a read failure" 2 "$rc"
    eq "$L: ... and prints nothing" "" "$out"
    cp "$T/twice" "$KOTO_STORE/sessions/$S2/koto-$S2.state.jsonl"
    eq "$L: evidence is the latest in the state" 6 "$(bash "$CL" evidence --session "$S" --state wait | jq .seq)"
    eq "$L: evidence --before bounds the window" 3 "$(bash "$CL" evidence --session "$S" --state wait --before 5 | jq .seq)"
    eq "$L: evidence --after bounds the window" 6 "$(bash "$CL" evidence --session "$S" --state wait --after 5 | jq .seq)"
    eq "$L: evidence --where matches a field" 3 "$(bash "$CL" evidence --session "$S" --state wait --where event=report | jq .seq)"
    eq "$L: evidence --where with alternatives matches either" 5 "$(bash "$CL" evidence --session "$S" --state wait --where 'event=report|merged' | jq .seq)"
    eq "$L: evidence --where alternatives that match nothing are none" 1 "$(bash "$CL" evidence --session "$S" --state wait --where 'event=nope|never' >/dev/null; echo $?)"
    eq "$L: evidence --where twice matches both" 5 "$(bash "$CL" evidence --session "$S" --state wait --where event=merged --where unit=beta | jq .seq)"
    bash "$CL" evidence --session "$S" --state wait --where unit=gamma; eq "$L: evidence --where with no match is none" 1 $?
    eq "$L: evidence --all is every match, oldest first" "3 5" \
        "$(bash "$CL" evidence --session "$S" --state wait --where 'event=report|merged' --all | jq .seq | tr '\n' ' ' | sed 's/ $//')"
    bash "$CL" evidence --session "$S" --state wait --where unit=gamma --all; eq "$L: evidence --all with no match is none" 1 $?
    eq "$L: evidence --has skips evidence without the field" 5 "$(bash "$CL" evidence --session "$S" --state wait --has unit | jq .seq)"
    bash "$CL" evidence --session "$S" --state wait --where noequals 2>/dev/null; eq "$L: --where without FIELD=VALUE is a usage error" 64 $?
    # unit: the message path.
    eq "$L: unit is the latest wait evidence naming a unit" "topic beta" "$(bash "$CL" unit --session "$S")"
    eq "$L: unit --event takes that event's evidence" "topic alpha" "$(bash "$CL" unit --session "$S" --event report)"
    eq "$L: unit --event with alternatives takes the latest of either" "topic beta" "$(bash "$CL" unit --session "$S" --event 'report|merged')"
    eq "$L: unit --event takes the evidence even when it names no unit" "topic " "$(bash "$CL" unit --session "$S" --event tick)"
    eq "$L: unit --before bounds the window" "topic alpha" "$(bash "$CL" unit --session "$S" --before 5)"
    bash "$CL" unit --session "$S" --before 3; eq "$L: unit with no arrival is none" 1 $?
    # unit: the leg path.
    log_to "$S" wait leg_pick                                                  # 7
    log_capture "$S" WAIT_REQ "req-1 sealed:7:ab"                              # 8
    log_to "$S" leg_pick wait_leg                                              # 9
    log_capture "$S" WAIT_LEG execute                                          # 10
    log_to "$S" wait_leg take_report 2026-09-26T10:30:00.000Z                  # 11
    eq "$L: unit on the leg path names the leg" "leg req-1:execute" "$(bash "$CL" unit --session "$S")"
    eq "$L: unit on the leg path ignores --event" "leg req-1:execute" "$(bash "$CL" unit --session "$S" --event report)"
    eq "$L: unit before the leg arrival is the message's" "topic beta" "$(bash "$CL" unit --session "$S" --before 11)"
    log_capture "$S" WAIT_REQ "req-2"                                          # 12
    eq "$L: unit reads the leg captures before the entry into take_report" "leg req-1:execute" "$(bash "$CL" unit --session "$S")"
    log_evidence "$S" wait '{"event":"report","unit":"gamma"}'                 # 13
    eq "$L: a later message arrival wins over the leg" "topic gamma" "$(bash "$CL" unit --session "$S")"
    log_to "$S" wait leg_pick; log_capture "$S" WAIT_REQ "Bad:Req"             # 14 15
    log_to "$S" leg_pick wait_leg; log_to "$S" wait_leg take_report            # 16 17
    bash "$CL" unit --session "$S" >/dev/null 2>&1; eq "$L: a leg whose captures are not a request id is unusable" 3 $?
    log_to "$S" record take_report                                             # 18
    eq "$L: an entry into take_report from elsewhere is not the leg path" "topic gamma" "$(bash "$CL" unit --session "$S")"
    # captures.
    eq "$L: captures lists every value, oldest first" "req-1 sealed:7:ab|req-2|Bad:Req" \
        "$(bash "$CL" captures --session "$S" --name WAIT_REQ | jq -r .value | tr '\n' '|' | sed 's/|$//')"
    eq "$L: captures carries each one's seq" "8 12" "$(bash "$CL" captures --session "$S" --name WAIT_REQ --before 15 | jq -r .seq | tr '\n' ' ' | sed 's/ $//')"
    eq "$L: captures --after bounds the window" 15 "$(bash "$CL" captures --session "$S" --name WAIT_REQ --after 12 | jq -r .seq)"
    bash "$CL" captures --session "$S" --name NOPE; eq "$L: no capture of the name is none" 1 $?
    # keys-before: the keys whose every logged write is before a time, by the
    # log's own times, whatever order they were written in. A key written
    # again since, or in the time's own second, is left out.
    local S4=coordinate-keys-20260926T080000Z
    rm -rf "$KOTO_STORE/sessions/$S4" "$KOTO_STORE/context/$S4"
    log_new "$S4" "$(roadmap_vars keys)"
    log_ev "$S4" context_added '{"key":"record/entries/000001"}' 2026-09-26T09:00:00.000Z
    log_ev "$S4" context_added '{"key":"record/entries/000002"}' 2026-09-26T09:00:00.000Z
    log_ev "$S4" context_added '{"key":"record/entries/000004"}' 2026-09-26T10:00:00.100Z
    log_ev "$S4" context_added '{"key":"record/entries/000003"}' 2026-09-26T09:59:59.900Z
    log_ev "$S4" context_added '{"key":"record/entries/000001"}' 2026-09-26T10:01:00.000Z
    log_ev "$S4" context_added '{"key":"record/meta"}' 2026-09-26T09:00:00.000Z
    eq "$L: keys-before lists the keys last written before the time, under the prefix" "record/entries/000002 record/entries/000003" \
        "$(bash "$CL" keys-before --session "$S4" --prefix record/entries/ --before-time 2026-09-26T10:00:00.500Z | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
    OUT=$(bash "$CL" keys-before --session "$S4" --prefix record/entries/ --before-time 2026-09-26T08:00:00Z); eq "$L: keys-before with none is empty, exit 0" "0 " "$? $OUT"
    bash "$CL" keys-before --session "$S4" --prefix record/entries/ >/dev/null 2>&1; eq "$L: keys-before needs --before-time" 64 $?
    bash "$CL" keys-before --session "$S4" --prefix record/entries/ --before-time yesterday >/dev/null 2>&1; eq "$L: keys-before refuses a time that isn't ISO-8601" 64 $?
    printf '{"seq":9,"type":"context_added"\n' >> "$KOTO_STORE/sessions/$S4/koto-$S4.state.jsonl"
    OUT=$(bash "$CL" keys-before --session "$S4" --prefix record/entries/ --before-time 2026-09-26T10:00:00Z 2>/dev/null); eq "$L: keys-before on a log with a broken line is a read failure, printing nothing" "2 " "$? $OUT"
    # count, slug, live-session --all.
    eq "$L: count is the events after the header" 18 "$(bash "$CL" count --session "$S")"
    eq "$L: slug lowercases, dashes and squeezes" discipline-ci-health "$(bash "$CL" slug --scope discipline --name CI_Health..)"
    eq "$L: slug of a roadmap" roadmap-plugin-system "$(bash "$CL" slug --scope roadmap --name plugin-system)"
    local S2=coordinate-events-20260926T090000Z
    rm -rf "$KOTO_STORE/sessions/$S2"; log_new "$S2" "$(roadmap_vars events)"
    bash "$CL" live-session --scope-slug events >/dev/null 2>&1; eq "$L: two live sessions are several" 3 $?
    eq "$L: live-session --all lists both" "$S $S2" "$(bash "$CL" live-session --scope-slug events --all | sort | tr '\n' ' ' | sed 's/ $//')"
    # live-runs lists every live coordinator run whatever its scope, sorted,
    # one id per line; a session whose name isn't a run id is never listed.
    local lr
    rm -rf "$KOTO_STORE/sessions/task_not-a-run"; log_new task_not-a-run "$(roadmap_vars events)"
    lr=$(bash "$CL" live-runs); eq "$L: live-runs exits 0 with a live run" 0 $?
    grep -qxF "$S" <<<"$lr" && grep -qxF "$S2" <<<"$lr" && ok "$L: live-runs lists both live runs" \
        || bad "$L: live-runs lists both live runs" "$lr"
    [ "$lr" = "$(printf '%s\n' "$lr" | LC_ALL=C sort)" ] && ok "$L: live-runs prints its ids sorted" \
        || bad "$L: live-runs prints its ids sorted" "$lr"
    grep -qvE '^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$' <<<"$lr" \
        && bad "$L: live-runs lists only run ids" "$lr" || ok "$L: live-runs lists only run ids"
    log_end task_not-a-run
    log_end "$S2"
    lr=$(bash "$CL" live-runs)
    grep -qxF "$S2" <<<"$lr" && bad "$L: live-runs skips an ended run" "$lr" || ok "$L: live-runs skips an ended run"
    eq "$L: live-session --all skips an ended one" "$S" "$(bash "$CL" live-session --scope-slug events --all)"
    log_end "$S"
    bash "$CL" live-session --scope-slug events --all; eq "$L: live-session --all with none live" 1 $?
    # live-runs with no live run prints nothing and exits 1. Earlier cases
    # leave other runs live in this store, so it reads a store of its own
    # holding only the ended run and the session that isn't a run.
    local none="$T/live-runs-none"
    rm -rf "$none"; mkdir -p "$none/sessions"
    cp -R "$KOTO_STORE/sessions/$S" "$KOTO_STORE/sessions/task_not-a-run" "$none/sessions/"
    [ -d "$KOTO_STORE/cache" ] && cp -R "$KOTO_STORE/cache" "$none/"
    lr=$(KOTO_STORE="$none" bash "$CL" live-runs 2>&1); eq "$L: live-runs with no live run exits 1" 1 $?
    eq "$L: live-runs with no live run prints nothing" "" "$lr"
    # A header this reader doesn't know is refused, not misread.
    sed 's/"schema_version":1/"schema_version":2/' "$KOTO_STORE/sessions/$S/koto-$S.state.jsonl" > "$T/v2"
    cp "$T/v2" "$KOTO_STORE/sessions/$S/koto-$S.state.jsonl"
    bash "$CL" count --session "$S" 2>"$T/err"; eq "$L: a schema_version 2 log is refused" 2 $?
    grep -q 'schema_version 2' "$T/err" && ok "$L: the refusal names the schema version" || bad "$L: the refusal names the schema version" "$(cat "$T/err")"
    sed 's/"schema_version":2,//' "$T/v2" > "$KOTO_STORE/sessions/$S/koto-$S.state.jsonl"
    bash "$CL" entry --session "$S" --state wait 2>/dev/null; eq "$L: a header without schema_version is refused" 2 $?
    # The header is read without jq only when it is a flat object of plain
    # values with schema_version 1, once; every other header still goes to jq,
    # so what jq refuses is still refused and what it reads is still read.
    sed 1d "$T/v2" > "$T/events"
    header_is() { { printf '%s\n' "$1"; cat "$T/events"; } > "$KOTO_STORE/sessions/$S/koto-$S.state.jsonl"; }
    header_is "{\"schema_version\":1,\"workflow\":\"$S\",\"n\":0,\"t\":true"
    bash "$CL" count --session "$S" 2>/dev/null; eq "$L: a header cut off after schema_version 1 is refused" 2 $?
    header_is "{\"schema_version\":1,\"workflow\":\"$S\",\"schema_version\":2}"
    bash "$CL" count --session "$S" 2>"$T/err"; eq "$L: a header naming schema_version twice is read as jq reads it" 2 $?
    grep -q 'schema_version 2' "$T/err" && ok "$L: ... and refused as version 2" || bad "$L: ... and refused as version 2" "$(cat "$T/err")"
    header_is "{\"schema_version\":1,\"workflow\":\"$S\",\"n\":0,\"t\":true,\"z\":null}"
    eq "$L: a flat header of plain values is read" "$(( $(wc -l < "$T/events") ))" "$(bash "$CL" count --session "$S")"
    header_is "{\"schema_version\":1,\"workflow\":\"$S\",\"v\":{\"a\":[\"b\"]},\"s\":\"a\\\\b\"}"
    eq "$L: a nested header with escapes, as koto writes, is read" "$(( $(wc -l < "$T/events") ))" "$(bash "$CL" count --session "$S")"
    # Two more shapes the jq-free check must hand to jq: an empty first line
    # (jq reads nothing, so it is refused) and a value that isn't an integer
    # (jq reads it, so it is read).
    header_is ""
    bash "$CL" count --session "$S" 2>"$T/err"; eq "$L: an empty header line is refused" 2 $?
    grep -q 'schema_version none' "$T/err" && ok "$L: ... naming no schema version" || bad "$L: ... naming no schema version" "$(cat "$T/err")"
    header_is "{\"schema_version\":1,\"workflow\":\"$S\",\"ratio\":0.5}"
    eq "$L: a flat header with a float value is read" "$(( $(wc -l < "$T/events") ))" "$(bash "$CL" count --session "$S")"
}

run_suite default
# The macOS path: no sha256sum on PATH, so shasum hashes.
if command -v shasum >/dev/null 2>&1; then
    mkdir -p "$T/nosha"
    for tool in bash sh env cat sed awk grep head tail tr cut wc sort mktemp rm mkdir cp mv ln chmod date basename dirname printf jq shasum perl dd od; do
        p=$(command -v "$tool" 2>/dev/null) && ln -sf "$p" "$T/nosha/$tool"
    done
    OLDPATH=$PATH
    PATH="$HERE/testdata:$T/nosha"
    if command -v sha256sum >/dev/null 2>&1; then bad "shasum path: sha256sum is still visible"
    else run_suite shasum; fi
    PATH=$OLDPATH
else
    echo "note: shasum not present; the macOS hashing path was not exercised here"
fi
echo "== a discipline rotation's find tokens =="
DS=coordinate-discipline-ci-20260926T080000Z
DP=coordinate-discipline-ci-20260919T080000Z
HANDOFF="handoff:$SHA_MAIN"
log_new "$DS" "$(discipline_vars ci)"
log_to "$DS" start_posture record_find
# disc_tok <token>: a new visit to record_find sealing <token>; prints the sealed capture.
disc_tok() {
    log_to "$DS" record_open record_find
    local v
    v=$(bash "$CL" seal --session "$DS" --state record_find --token "$1")
    log_capture "$DS" RECORD_FIND "$v"
    printf '%s\n' "$v"
}
for tok in first found "predecessor $DP"; do
    disc_tok "$tok" > /dev/null
    eq "run-facts after \`$tok\` at discipline scope" '{"scope":"discipline","name":"ci","repo":"acme/widgets"}' "$(bash "$CL" run-facts --session "$DS")"
done
V=$(disc_tok "predecessor $DP")
bash "$CV" --session "$DS" --state record_find --capture "$V"; eq "coord-verdict routes predecessor <session> as predecessor-session" 206 $?
V=$(disc_tok first)
bash "$CV" --session "$DS" --state record_find --capture "$V"; eq "  ... and first" 205 $?
V=$(disc_tok "predecessor $HANDOFF")
bash "$CV" --session "$DS" --state record_find --capture "$V" 2> "$T/err"; eq "the handoff file bridge's predecessor handoff:<sha> is refused as no verdict" 3 $?
grep -q 'unknown verdict word' "$T/err" && ok "  ... naming it unknown" || bad "  ... naming it unknown" "$(cat "$T/err")"
bash "$CL" run-facts --session "$DS" > /dev/null 2>&1; eq "  ... and run-facts reads it as no found record" 1 $?
V=$(disc_tok "predecessor 22")
bash "$CV" --session "$DS" --state record_find --capture "$V" 2> /dev/null; eq "a GitHub rotation's predecessor <n> is no verdict either" 3 $?
bash "$CL" run-facts --session "$DS" > /dev/null 2>&1; eq "  ... nor a found record" 1 $?
for w in unauthorized move rendered unparseable handoff-missing title-stale land handed-over closed-unmerged session-rotation; do
    V=$(disc_tok "$w 1")
    bash "$CV" --session "$DS" --state record_find --capture "$V" 2> /dev/null; eq "coord-verdict knows no $w" 3 $?
done
echo "== a hold at record or verified_confirm prints its detail =="
# hold <state> <detail JSON, or none>: coord-verdict.sh on a `waiting` sealed at
# <state>'s latest visit, with that detail in the key; sets ERR and RC.
hold() {
    local k="$KOTO_STORE/context/$HS/coord/record_confirm.json"
    mkdir -p "${k%/*}"; rm -f "$k"
    [ "$2" = none ] || printf '%s' "$2" > "$k"
    bash "$CV" --session "$HS" --state "$1" --capture "$(bash "$CL" seal --session "$HS" --state "$1" --token waiting)" > "$T/out" 2> "$T/err"; RC=$?
    ERR=$(cat "$T/err")
}
HS=coordinate-roadmap-holds-20260926T080000Z
found_session "$HS" "$(roadmap_vars holds)"
detail() { jq -nc --arg v "$1" --arg n "$2" '{verdict: $v, visit: $n, expectation: "a row\nfor alpha", reason: "not yet:\ta row"}'; }
for st in record verified_confirm; do
    log_to "$HS" wait "$st"
    OLD=$(bash "$CL" entry --session "$HS" --state "$st"); OLD=${OLD%% *}
    log_to "$HS" wait "$st"
    NEW=$(bash "$CL" entry --session "$HS" --state "$st"); NEW=${NEW%% *}
    hold "$st" "$(detail waiting "$NEW")"
    eq "$st: a hold still exits 4" 4 "$RC"
    eq "$st: it prints the expectation, then the reason last, a line each" "$st expects: a row for alpha
$st not met: not yet: a row" "$(tail -n 2 <<<"$ERR")"
    eq "$st: and nothing on stdout" "" "$(cat "$T/out")"
    while IFS='|' read -r what d; do
        hold "$st" "$d"
        eq "$st: $what: still exits 4" 4 "$RC"
        case "$ERR" in *alpha*|*"a row"*) bad "$st: $what: prints no value" "$ERR" ;; *) ok "$st: $what: prints no value" ;; esac
        case "$(tail -n 1 <<<"$ERR")" in *"couldn't be read"*) ok "$st: $what: says so, last" ;; *) bad "$st: $what: says so, last" "$ERR" ;; esac
    done <<EOF
no key|none
an unreadable key|a row {
an earlier visit's detail|$(detail waiting "$OLD")
another verdict's detail|$(detail confirmed "$NEW")
a detail with no visit|{"verdict":"waiting","expectation":"a row","reason":"a row"}
EOF
done
log_to "$HS" wait land
hold land "$(detail waiting "$NEW")"
eq "a hold at another state exits 4" 4 "$RC"
eq "  ... and prints only its own line" 1 "$(wc -l < "$T/err" | tr -d ' ')"

echo "== wakes =="
WS=coordinate-roadmap-wakes-20260926T080000Z
found_session "$WS" "$(roadmap_vars wakes)"
log_to "$WS" reconcile wait 2026-09-26T08:02:00.000Z
log_evidence "$WS" wait '{"event":"progress","unit":"alpha","report":"checkpoint"}' 2026-09-26T08:10:00.000Z
log_evidence "$WS" wait '{"event":"report","unit":"alpha","report":"ready"}' 2026-09-26T08:20:00.000Z
log_evidence "$WS" wait '{"event":"leg"}' 2026-09-26T08:30:00.000Z
log_capture "$WS" WAIT_REQ "req_b" 2026-09-26T08:30:01.000Z
log_evidence "$WS" wait '{"event":"leg"}' 2026-09-26T08:35:00.000Z
log_capture "$WS" WAIT_REQ "none" 2026-09-26T08:35:01.000Z
log_evidence "$WS" wait '{"event":"quiet"}' 2026-09-26T09:00:00.000Z
log_capture "$WS" QUIET "first-silence alpha gamma sealed:9:abc" 2026-09-26T09:00:01.000Z
log_evidence "$WS" wait '{"event":"quiet"}' 2026-09-26T09:10:00.000Z
log_capture "$WS" QUIET "quiet-none sealed:11:abc" 2026-09-26T09:10:01.000Z
log_evidence "$WS" wait '{"event":"resume"}' 2026-09-26T09:20:00.000Z
log_evidence "$WS" wait '{"event":"retire","unit":"alpha"}' 2026-09-26T09:30:00.000Z
log_evidence "$WS" wait '{"event":"merged","unit":"alpha"}' 2026-09-26T09:40:00.000Z
eq "every wake attributed: messages and merged by unit, a leg by its request, a quiet sweep by the topics it named, the rest to the run; retire is no wake" \
    '{"":3,"alpha":4,"gamma":1,"leg req_b":1}' "$(bash "$HERE/coord-log.sh" wakes --session "$WS" | jq -cS .)"
eq "--after-time counts only the wakes after it" '{"":2,"alpha":1}' \
    "$(bash "$HERE/coord-log.sh" wakes --session "$WS" --after-time 2026-09-26T09:05:00Z | jq -cS .)"
eq "a run with no wakes prints an empty object" '{}' "$(bash "$HERE/coord-log.sh" wakes --session "$WS" --after-time 2026-09-26T10:00:00Z | jq -c .)"
log_evidence "$WS" wait '{"event":"checks","unit":"beta","wake":"checks"}' 2026-09-26T10:10:00.000Z
eq "a checks event counts as a wake for its unit" '{"beta":1}' \
    "$(bash "$HERE/coord-log.sh" wakes --session "$WS" --after-time 2026-09-26T10:00:00Z | jq -cS .)"

echo "== wake-record =="
# One run, a wake every ten minutes. alpha's holding is on leg req_a, so a ring
# whose leg_pick read req_a is alpha's; req_q matches no holding.
WR=coordinate-roadmap-wakerec-20260926T080000Z
found_session "$WR" "$(roadmap_vars wakerec)"
seed_session "$WR" "$(record_json roadmap wakerec | jq -c --argjson a "$(holding alpha '{"return_path":"leg req_a:work-on"}')" --argjson b "$(holding beta)" '.holdings = [$a, $b]')"
log_to "$WR" reconcile wait 2026-09-26T08:02:00.000Z
# wr_path <time> <from> <to>...: the transitions of one tick, from <from> on.
wr_path() { local ts=$1 prev=$2; shift 2; for s in "$@"; do log_to "$WR" "$prev" "$s" "$ts"; prev=$s; done; }
# 08:10 a ring whose leg tick took in alpha's leg result; the follow-up leg tick
# (no wake) found nothing more and stays in the ring's window.
log_evidence "$WR" wait '{"event":"leg","wake":"ring"}' 2026-09-26T08:10:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T08:10:01.000Z
log_capture "$WR" WAIT_REQ req_a 2026-09-26T08:10:01.000Z
wr_path 2026-09-26T08:10:02.000Z leg_pick wait_leg take_report report_facts report_questions
log_capture "$WR" QUESTIONS "none sealed:40:abc" 2026-09-26T08:10:03.000Z
wr_path 2026-09-26T08:10:04.000Z report_questions classify_report wait
log_evidence "$WR" wait '{"event":"leg"}' 2026-09-26T08:11:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T08:11:01.000Z
log_capture "$WR" WAIT_REQ none 2026-09-26T08:11:01.000Z
log_to "$WR" leg_pick wait 2026-09-26T08:11:01.000Z
# 08:20 a ring whose leg tick entered a question, on a request no holding names.
log_evidence "$WR" wait '{"event":"leg","wake":"ring"}' 2026-09-26T08:20:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T08:20:01.000Z
log_capture "$WR" WAIT_REQ req_q 2026-09-26T08:20:01.000Z
wr_path 2026-09-26T08:20:02.000Z leg_pick wait_leg take_report report_facts report_questions
log_capture "$WR" QUESTIONS "questions 1 keyseal:50:abc sealed:50:abc" 2026-09-26T08:20:03.000Z
wr_path 2026-09-26T08:20:04.000Z report_questions decision_open wait
# 08:30 a ring that found neither: leg_pick offered none.
log_evidence "$WR" wait '{"event":"leg","wake":"ring"}' 2026-09-26T08:30:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T08:30:01.000Z
log_capture "$WR" WAIT_REQ none 2026-09-26T08:30:01.000Z
log_to "$WR" leg_pick wait 2026-09-26T08:30:01.000Z
# 08:40-08:42 checks finishes checks_facts read stale, closed and unreadable.
m=40
for v in stale closed unreadable; do
    log_evidence "$WR" wait '{"event":"checks","unit":"beta","wake":"checks"}' "2026-09-26T08:$m:00.000Z"
    log_to "$WR" wait checks_facts "2026-09-26T08:$m:01.000Z"
    log_capture "$WR" CHECKS "$v sealed:60:abc" "2026-09-26T08:$m:01.000Z"
    log_to "$WR" checks_facts wait "2026-09-26T08:$m:02.000Z"
    m=$((m + 1))
done
# 08:50 a checks finish that told the worker.
log_evidence "$WR" wait '{"event":"checks","unit":"beta","wake":"checks"}' 2026-09-26T08:50:00.000Z
wr_path 2026-09-26T08:50:01.000Z wait checks_facts checks_notify wait
# 09:00 a bound whose silence check found nobody quiet; 09:05 one that did.
log_evidence "$WR" wait '{"event":"quiet","wake":"bound"}' 2026-09-26T09:00:00.000Z
log_to "$WR" wait quiet_check 2026-09-26T09:00:01.000Z
log_capture "$WR" QUIET "quiet-none sealed:70:abc" 2026-09-26T09:00:01.000Z
log_to "$WR" quiet_check wait 2026-09-26T09:00:02.000Z
log_evidence "$WR" wait '{"event":"quiet","wake":"bound"}' 2026-09-26T09:05:00.000Z
wr_path 2026-09-26T09:05:01.000Z wait quiet_check status_message wait
# 09:10 a worker's report by message; 09:15 a director's message; 09:20 a
# progress message ticked with no wake; 09:25 a person's decision tick, no wake;
# 09:26 a leg tick with no wake that follows no ring.
log_evidence "$WR" wait '{"event":"report","unit":"alpha","report":"ready","wake":"message"}' 2026-09-26T09:10:00.000Z
wr_path 2026-09-26T09:10:01.000Z wait take_report report_facts report_questions classify_report wait
log_evidence "$WR" wait '{"event":"director-hold","unit":"","message":"hold","from":"dir","wake":"message"}' 2026-09-26T09:15:00.000Z
wr_path 2026-09-26T09:15:01.000Z wait director_hold wait
log_evidence "$WR" wait '{"event":"progress","unit":"beta","report":"halfway"}' 2026-09-26T09:20:00.000Z
wr_path 2026-09-26T09:20:01.000Z wait take_report report_facts report_questions wait
log_evidence "$WR" wait '{"event":"decision"}' 2026-09-26T09:25:00.000Z
wr_path 2026-09-26T09:25:01.000Z wait decision_apply wait
log_evidence "$WR" wait '{"event":"leg"}' 2026-09-26T09:26:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T09:26:01.000Z
log_to "$WR" leg_pick wait 2026-09-26T09:26:01.000Z
# 09:30 a worker's report by message that arrived with a question the worker
# raised to the run in the same moment: report_questions read it.
log_evidence "$WR" wait '{"event":"report","unit":"alpha","report":"ready","wake":"message"}' 2026-09-26T09:30:00.000Z
wr_path 2026-09-26T09:30:01.000Z wait take_report report_facts report_questions
log_capture "$WR" QUESTIONS "questions 1 keyseal:80:abc sealed:80:abc" 2026-09-26T09:30:02.000Z
wr_path 2026-09-26T09:30:03.000Z report_questions decision_open wait
# 09:35 a ring whose follow-up leg ticks took in one leg result with a question
# and one without.
log_evidence "$WR" wait '{"event":"leg","wake":"ring"}' 2026-09-26T09:35:00.000Z
log_to "$WR" wait leg_pick 2026-09-26T09:35:01.000Z
log_capture "$WR" WAIT_REQ req_a 2026-09-26T09:35:01.000Z
wr_path 2026-09-26T09:35:02.000Z leg_pick wait_leg take_report report_facts report_questions
log_capture "$WR" QUESTIONS "none sealed:90:abc" 2026-09-26T09:35:03.000Z
wr_path 2026-09-26T09:35:04.000Z report_questions classify_report wait
log_evidence "$WR" wait '{"event":"leg"}' 2026-09-26T09:36:00.000Z
wr_path 2026-09-26T09:36:01.000Z wait leg_pick wait_leg take_report report_facts report_questions
log_capture "$WR" QUESTIONS "questions 1 keyseal:91:abc sealed:91:abc" 2026-09-26T09:36:02.000Z
wr_path 2026-09-26T09:36:03.000Z report_questions decision_open wait

BEFORE_LOG=$(cat "$KOTO_STORE/sessions/$WR/koto-$WR.state.jsonl")
BEFORE_CTX=$(session_snapshot "$WR")
REC=$(bash "$CL" wake-record --session "$WR"); eq "wake-record exits 0" 0 $?
# wr_line <n>: the n-th wake (1-based) as "time cause unit acted".
wr_line() { printf '%s\n' "$REC" | sed -n "${1}p" | jq -r '"\(.time) \(.cause) [\(.unit)] \(.acted)"'; }
eq "one line per wake: the follow-up leg ticks, the decision and the unmarked leg tick are none" 14 "$(printf '%s\n' "$REC" | grep -c .)"
eq "every line is {time, cause, causes, unit, acted}" true "$(printf '%s\n' "$REC" | jq -s 'all(keys == ["acted", "cause", "causes", "time", "unit"])')"
# wr_causes <n>: the n-th wake's causes, space-joined.
wr_causes() { printf '%s\n' "$REC" | sed -n "${1}p" | jq -r '.causes | join(" ")'; }
eq "causes starts with cause, so a one-arrival wake lists just it" "report|question|report|checks|bound|report|message" \
    "$(for n in 1 2 3 4 8 10 11; do wr_causes "$n"; done | tr '\n' '|' | sed 's/|$//')"
eq "a report that arrived with a question raised in the same moment is a report wake naming the question too" \
    "2026-09-26T09:30:00.000Z report [alpha] true|report question" "$(wr_line 13)|$(wr_causes 13)"
eq "a ring that took in a leg result with a question and one without names both, the question first" \
    "2026-09-26T09:35:00.000Z question [alpha] true|question report" "$(wr_line 14)|$(wr_causes 14)"
eq "a ring that took in a leg result is a report, its unit the holding on the leg it read, acted" \
    "2026-09-26T08:10:00.000Z report [alpha] true" "$(wr_line 1)"
eq "a ring that entered a question (QUESTIONS read questions) is a question; no holding on its request, so leg <request>" \
    "2026-09-26T08:20:00.000Z question [leg req_q] true" "$(wr_line 2)"
eq "a ring that found neither is a report with no unit, not acted (leg_pick offered none)" \
    "2026-09-26T08:30:00.000Z report [] false" "$(wr_line 3)"
eq "a checks finish read stale didn't act" "2026-09-26T08:40:00.000Z checks [beta] false" "$(wr_line 4)"
eq "  ... nor one read closed" "2026-09-26T08:41:00.000Z checks [beta] false" "$(wr_line 5)"
eq "  ... nor one read unreadable" "2026-09-26T08:42:00.000Z checks [beta] false" "$(wr_line 6)"
eq "a checks finish that went on to checks_notify acted" "2026-09-26T08:50:00.000Z checks [beta] true" "$(wr_line 7)"
eq "a bound whose silence check read quiet-none didn't act" "2026-09-26T09:00:00.000Z bound [] false" "$(wr_line 8)"
eq "a bound that found a quiet worker acted" "2026-09-26T09:05:00.000Z bound [] true" "$(wr_line 9)"
eq "a worker's report by message is a report for its unit" "2026-09-26T09:10:00.000Z report [alpha] true" "$(wr_line 10)"
eq "any other message is a message" "2026-09-26T09:15:00.000Z message [] true" "$(wr_line 11)"
eq "a progress message ticked with no wake is still a wake, a message" "2026-09-26T09:20:00.000Z message [beta] true" "$(wr_line 12)"
eq "--after-time keeps only the wakes after it" "2026-09-26T09:05:00.000Z 2026-09-26T09:10:00.000Z" \
    "$(bash "$CL" wake-record --session "$WR" --after-time 2026-09-26T09:00:00Z | jq -r .time | sed -n '1,2p' | tr '\n' ' ' | sed 's/ $//')"
eq "the command wrote nothing to the log" "$BEFORE_LOG" "$(cat "$KOTO_STORE/sessions/$WR/koto-$WR.state.jsonl")"
eq "  ... nor to the session's context" "$BEFORE_CTX" "$(session_snapshot "$WR")"
eq "wake-record on a run with no wakes prints nothing" "" "$(bash "$CL" wake-record --session "$WR" --after-time 2026-09-26T10:00:00Z)"
bash "$CL" wake-record > /dev/null 2>&1; eq "wake-record with no --session: usage" 64 $?
# The path events take now: wait, resume_read, the event's state. The hop
# through resume_read is no act, on a wake that did nothing or on one that did.
WN=coordinate-roadmap-wakeread-20260926T080000Z
log_new "$WN" "$(roadmap_vars wakeread)"
wn_wake() { # wn_wake <minute> <wait evidence> <state>...: one wake's whole tick
    local ts="2026-09-26T08:$1:00.000Z" prev=wait s
    log_evidence "$WN" wait "$2" "$ts"; shift 2
    for s in "$@"; do log_to "$WN" "$prev" "$s" "$ts"; prev=$s; done
}
wn_wake 10 '{"event":"leg","wake":"ring"}' resume_read leg_pick wait
wn_wake 20 '{"event":"checks","unit":"beta","wake":"checks"}' resume_read checks_facts wait
wn_wake 30 '{"event":"quiet","wake":"bound"}' resume_read quiet_check wait
wn_wake 35 '{"event":"failure","unit":"","wake":"message"}' resume_read wait
wn_wake 40 '{"event":"checks","unit":"beta","wake":"checks"}' resume_read checks_facts checks_notify wait
wn_wake 50 '{"event":"quiet","wake":"bound"}' resume_read quiet_check status_message wait
wn_wake 55 '{"event":"resume","wake":"message"}' resume_read pick_facts
eq "through resume_read: a ring, a checks finish, a bound and a refused failure that found nothing didn't act; the ones that went on did" \
    "false false false false true true true" "$(bash "$CL" wake-record --session "$WN" | jq -r .acted | tr '\n' ' ' | sed 's/ $//')"
# A look at a leg that is still open is no act: leg_pick opens it, and
# wait_leg's rescan and back both need it open. Anything that isn't open
# leaves wait_leg another way (a result by take_report or origin_hold; a
# refused, abandoned or missing leg by leg_spent; a question by take_report)
# and keeps the wake acted, a rescan before it included.
WN=coordinate-roadmap-wakeopen-20260926T080000Z
log_new "$WN" "$(roadmap_vars wakeopen)"
RING='{"event":"leg","wake":"ring"}'
wn_wake 10 "$RING" resume_read leg_pick wait_leg wait
log_capture "$WN" WAIT_REQ req_a 2026-09-26T08:10:00.000Z
wn_wake 15 "$RING" resume_read leg_pick wait_leg leg_pick wait_leg wait
wn_wake 20 "$RING" leg_pick wait_leg leg_pick wait
wn_wake 25 "$RING" resume_read leg_pick wait_leg take_report report_facts report_questions classify_report wait
log_capture "$WN" WAIT_REQ req_a 2026-09-26T08:25:00.000Z
wn_wake 30 "$RING" resume_read leg_pick wait_leg leg_pick wait_leg take_report report_facts wait
wn_wake 35 "$RING" resume_read leg_pick wait_leg leg_spent wait
wn_wake 40 "$RING" resume_read leg_pick wait_leg leg_pick wait_leg leg_spent record
wn_wake 45 "$RING" resume_read leg_pick wait_leg origin_hold
wn_wake 50 "$RING" resume_read leg_pick wait_leg take_report report_facts report_questions
log_capture "$WN" QUESTIONS "questions 1 keyseal:50:abc sealed:50:abc" 2026-09-26T08:50:00.000Z
for s in decision_open wait; do log_to "$WN" report_questions "$s" 2026-09-26T08:50:01.000Z; done
WO=$(bash "$CL" wake-record --session "$WN" | jq -r '"\(.time[14:16]) \(.cause) [\(.unit)] \(.acted)"')
wo_line() { grep "^$1 " <<<"$WO"; }
eq "a ring that opened an open leg and went back brought nothing: report, no unit, not acted" "10 report [] false" "$(wo_line 10)"
eq "  ... a rescan before the way back included" "15 report [] false" "$(wo_line 15)"
eq "  ... and a rescan that found nothing to open" "20 report [] false" "$(wo_line 20)"
eq "a ring that took in a result acted, and keeps its unit" "25 report [leg req_a] true" "$(wo_line 25)"
eq "  ... one found by a rescan too" "30 report [] true" "$(wo_line 30)"
eq "a ring that found a refused, abandoned or missing leg acted" "35 report [] true" "$(wo_line 35)"
eq "  ... one found by a rescan too" "40 report [] true" "$(wo_line 40)"
eq "a ring whose result went to origin_hold acted" "45 report [] true" "$(wo_line 45)"
eq "a ring that took in a question is a question, and acted" "50 question [] true" "$(wo_line 50)"

echo "== ring-tick =="
RT=coordinate-roadmap-ringtick-20260926T080000Z
log_new "$RT" "$(roadmap_vars ringtick)"
rt() { bash "$CL" ring-tick --session "$RT" > "$T/out" 2> "$T/err"; echo $?; }
eq "no wait evidence: not a ring's" 1 "$(rt)"
log_evidence "$RT" wait "$RING" 2026-09-26T08:10:00.000Z
eq "a leg tick with wake ring is a ring's" 0 "$(rt)"
log_to "$RT" wait_leg take_report 2026-09-26T08:10:01.000Z
log_to "$RT" classify_report wait 2026-09-26T08:10:02.000Z
log_evidence "$RT" wait '{"event":"leg"}' 2026-09-26T08:11:00.000Z
eq "  ... and so is the leg tick that follows it" 0 "$(rt)"
eq "  ... which prints nothing" "" "$(cat "$T/out" "$T/err")"
log_to "$RT" leg_pick wait 2026-09-26T08:11:01.000Z
log_evidence "$RT" wait '{"event":"leg"}' 2026-09-26T08:12:00.000Z
eq "once leg_pick has offered none, the next leg tick isn't" 1 "$(rt)"
log_evidence "$RT" wait "$RING" 2026-09-26T08:20:00.000Z
log_evidence "$RT" wait '{"event":"quiet"}' 2026-09-26T08:21:00.000Z
eq "a quiet tick isn't" 1 "$(rt)"
log_evidence "$RT" wait '{"event":"leg"}' 2026-09-26T08:22:00.000Z
eq "  ... nor the leg tick after it, a ring before it or not" 1 "$(rt)"
log_evidence "$RT" wait '{"event":"leg","wake":"message"}' 2026-09-26T08:23:00.000Z
eq "a leg tick with another wake isn't" 1 "$(rt)"
bash "$CL" ring-tick --session coordinate-roadmap-absent-20260926T080000Z > /dev/null 2>&1; eq "a log that can't be read: 2" 2 $?
bash "$CL" ring-tick > /dev/null 2>&1; eq "ring-tick with no --session: usage" 64 $?
# The holdings can't be read: a ring's unit falls back to leg <request>.
mv "$KOTO_STORE/context/$WR/record" "$T/wr-record"
eq "with no readable holdings a ring's unit is leg <request>" "leg req_a" \
    "$(bash "$CL" wake-record --session "$WR" | sed -n 1p | jq -r .unit)"
mv "$T/wr-record" "$KOTO_STORE/context/$WR/record"

echo "== result-line =="
RS=coordinate-roadmap-results-20260926T080000Z
found_session "$RS" "$(roadmap_vars results)"
log_to "$RS" reconcile wait 2026-09-26T08:02:00.000Z
# msg <event> <unit> <report>: one wait evidence carrying a message.
msg() { log_evidence "$RS" wait "$(jq -nc --arg e "$1" --arg u "$2" --arg r "$3" '{event: $e, unit: $u, report: $r}')"; }
rl() { bash "$CL" result-line --session "$RS" "$@"; }
BLOCK=$(printf 'Ready.\n\n=== RESULT ===\nsession=issue_7\npr=https://github.com/acme/widgets/pull/7\nreview_round={"a":1}\n=== END RESULT ===\n')
bash "$CL" result-line --session "$RS" --unit alpha --line review_round > /dev/null; eq "no message from the unit: exit 1" 1 $?
msg report alpha "$BLOCK"
eq "a report's result block: the line's value and the block's session" '{"session":"issue_7","value":"{\"a\":1}"}' \
    "$(rl --unit alpha --line review_round | jq -c '{session, value}')"
eq "  ... with the evidence's sequence" true "$(rl --unit alpha --line review_round | jq '.seq > 0')"
rl --unit beta --line review_round > /dev/null; eq "another unit's report: exit 1" 1 $?
rl --unit alpha --line warning > /dev/null; eq "a key the block doesn't carry: exit 1" 1 $?
msg progress alpha "$(printf '%s' "$BLOCK" | sed 's/"a":1/"a":2/')"
eq "a later progress message with the line wins" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg report alpha "$(printf 'Done.\n\n=== RESULT ===\nsession=issue_7\n=== END RESULT ===\n')"
eq "a later block without the line leaves the earlier one" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg merged alpha "$(printf '%s' "$BLOCK" | sed 's/"a":1/"a":3/')"
eq "a merged event's message isn't read" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg report alpha "$(printf 'review_round={"a":4}\n')"
eq "the line outside a block isn't read" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg report alpha "$(printf '=== RESULT ===\nreview_round={"a":5}\n')"
eq "a block that never ends isn't read" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg report alpha "$(printf '=== RESULT ===\nreview_round={"a":6}\n=== END RESULT ===\nlater\n=== RESULT ===\nsession=x\n=== END RESULT ===\n')"
eq "only the message's last block counts" '{"a":2}' "$(rl --unit alpha --line review_round | jq -r .value)"
msg report alpha "$(printf '```\n  === RESULT ===\n  session=issue_8\n  review_round={"a":7}  \n  === END RESULT ===\n```\n')"
eq "an indented block in a fence is read, its lines trimmed" 'issue_8 {"a":7}' "$(rl --unit alpha --line review_round | jq -r '"\(.session) \(.value)"')"
# Without --all nothing changed: the exact line, for a block with pr= lines.
msg report gamma "$(printf '=== RESULT ===\nsession=issue_9\npr=https://github.com/acme/widgets/pull/9\npr=https://github.com/acme/widgets/pull/10\nreview_round={"a":9}\n=== END RESULT ===\n')"
rl --unit gamma --line review_round > "$T/one"
eq "the line is the four keys, in their order" \
    '{"seq":N,"timestamp":"T","session":"issue_9","value":"{\"a\":9}"}' \
    "$(sed -E 's/"seq":[0-9]+/"seq":N/; s/"timestamp":"[^"]*"/"timestamp":"T"/' "$T/one")"
eq "--all: every report with the line, latest first" '{"a":7} {"a":2} {"a":1}' \
    "$(rl --unit alpha --line review_round --all | jq -r .value | tr '\n' ' ' | sed 's/ $//')"
eq "  ... the latest being the one read without it" "$(rl --unit alpha --line review_round)" \
    "$(rl --unit alpha --line review_round --all | head -n 1 | jq -c 'del(.prs)')"
eq "  ... each with its block's pr= values" '["https://github.com/acme/widgets/pull/9","https://github.com/acme/widgets/pull/10"]' \
    "$(rl --unit gamma --line review_round --all | jq -c .prs)"
eq "  ... and none is []" '[]' "$(rl --unit alpha --line review_round --all | head -n 1 | jq -c .prs)"
rl --unit beta --line review_round --all > "$T/none"; eq "--all with no such report: exit 1, nothing printed" "1 0" "$? $(wc -c < "$T/none" | tr -d ' ')"
BROKEN=coordinate-roadmap-broken-20260926T080000Z
found_session "$BROKEN" "$(roadmap_vars broken)"
RS=$BROKEN; msg report alpha "$BLOCK"; RS=coordinate-roadmap-results-20260926T080000Z
printf '{"type": "evidence_sub\n' >> "$KOTO_STORE/sessions/$BROKEN/koto-$BROKEN.state.jsonl"
bash "$CL" result-line --session "$BROKEN" --unit alpha --line review_round --all > "$T/none" 2>/dev/null
eq "--all over a log with a line that isn't JSON: exit 2, nothing printed" "2 0" "$? $(wc -c < "$T/none" | tr -d ' ')"
bash "$CL" result-line --session no-such-run --unit alpha --line review_round --all > /dev/null 2>&1
eq "--all with no log: exit 2" 2 $?
rl --unit alpha --line Review-Round > /dev/null 2>&1; eq "a key outside [a-z][a-z0-9_]*: usage" 64 $?
rl --unit alpha > /dev/null 2>&1; eq "no --line: usage" 64 $?

echo "== action-runs =="
AR=coordinate-runs-20260926T080000Z
found_session "$AR" "$(roadmap_vars runs)"
ar() { bash "$CL" action-runs --session "$AR" --state report_questions 2>/dev/null; }
act() { log_ev "$AR" default_action_executed "$(jq -nc --arg s "$1" --argjson c "$2" --arg e "$3" '{state: $s, exit_code: $c, stderr: $e}')"; }
ar > /dev/null; eq "action-runs: a state never entered exits 2" 2 $?
log_to "$AR" reconcile report_questions 2026-09-26T09:30:00.000Z
eq "action-runs: a fresh entry has no failed run and no run" '0||2026-09-26T09:30:00.000Z' "$(ar | jq -r '"\(.failed)|\(.run)|\(.entered)"')"
log_ev "$AR" background_started '{"state":"report_questions","run_id":"r1"}'
act report_questions -1 "first"
act report_facts 2 "another state's"
log_ev "$AR" background_started '{"state":"report_questions","run_id":"r2"}'
act report_questions 137 "second"
act report_questions 0 ""
eq "action-runs: a loss and a signal count, a good run and another state's don't; stderr is the last one's" "2|r2|second" "$(ar | jq -r '"\(.failed)|\(.run)|\(.stderr)"')"
act report_questions -1 ""
eq "action-runs: a last failed run that wrote nothing leaves stderr empty" "3|" "$(ar | jq -r '"\(.failed)|\(.stderr)"')"
[ -d "$(ar | jq -r '.dir')" ] && ok "action-runs: dir is the session's directory" || bad "action-runs: dir is the session's directory" "$(ar)"
log_to "$AR" report_questions wait; log_to "$AR" report_facts report_questions
eq "action-runs: a new entry starts again" "0|" "$(ar | jq -r '"\(.failed)|\(.run)"')"
bash "$CL" action-runs --session "$AR" > /dev/null 2>&1; eq "action-runs: no --state: usage" 64 $?

echo "== live-runs --execution-dir =="
# Only the runs koto lists under the directory, by whole components; with no
# run there, exit 1 after that one list; a koto that refuses the flag, exit 4.
XS="$T/live-runs-dir"
rm -rf "$XS"; mkdir -p "$XS/sessions"
xrun() { # xrun <id> <execution_dir> [parent]
    mkdir -p "$XS/sessions/$1"
    jq -nc --arg w "$1" --arg e "$2" '{schema_version: 1, workflow: $w, execution_dir: $e, created_at: "2026-09-26T08:00:00.000Z"}' \
        >"$XS/sessions/$1/koto-$1.state.jsonl"
    [ -z "${3:-}" ] || printf '%s\n' "$3" >"$XS/sessions/$1/.parent"
}
xrun coordinate-a-20260926T080000Z /x/inst
xrun coordinate-b-20260926T080000Z /x/inst/public/repo
xrun coordinate-c-20260926T080000Z /x/inst2
xrun coordinate-d-20260926T080000Z /x/inst /x/parent
xrun issue_7 /x/inst
xlr() { KOTO_STORE="$XS" bash "$CL" live-runs "$@" 2>/dev/null; }
eq "live-runs --execution-dir lists the root runs at and under the directory" \
    "coordinate-a-20260926T080000Z coordinate-b-20260926T080000Z" "$(xlr --execution-dir /x/inst | tr '\n' ' ' | sed 's/ $//')"
eq "live-runs with no option still lists every root run on the host" \
    "coordinate-a-20260926T080000Z coordinate-b-20260926T080000Z coordinate-c-20260926T080000Z" "$(xlr | tr '\n' ' ' | sed 's/ $//')"
: >"$XS/calls"
xlr --execution-dir /x/none; eq "live-runs --execution-dir with no run there exits 1" 1 $?
eq "  ... after one koto call" "session list --execution-dir /x/none" "$(cat "$XS/calls")"
KOTO_NO_EXEC_DIR=1 xlr --execution-dir /x/inst; eq "a koto that refuses --execution-dir: exit 4" 4 $?
KOTO_STORE="$XS" bash "$CL" live-runs --execution-dir >/dev/null 2>&1; eq "--execution-dir with no value: usage" 64 $?

done_tests coord-log
