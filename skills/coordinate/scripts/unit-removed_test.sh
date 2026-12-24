#!/usr/bin/env bash
# unit-removed_test.sh -- unit-removed.sh: the on-reap step and start, which
# launch no sweep while the automatic sweep is retired pending #1410, and the
# sweep run by hand over removal records on disk, a stub Claude home, koto
# sessions and a koto request, the gh and koto stand-ins, the real record
# scripts and the real cost capture (unit-cost.sh). The stand-ins are reached
# through wrappers on PATH that carry their stores.
#
# Covers: record and start each print one line saying the sweep is retired
# and exit 0; record writes no removal record and makes no removals
# directory; neither launches a sweep (a perl and a nohup on PATH log any
# launch), a removal already in R is left as it is, and a sweep run by hand
# still captures it. A unit niwa removed, whose koto work-on session ran in
# the instance and whose koto request names a live coordinator holding the
# leg key, captured end to end by a sweep run by hand while its capture is
# held on a fifo (the suite checks nothing is posted, then releases it): the
# coordinator's session holds one cost entry whose "niwa.dispatch.id" is the
# reap key, with the worker's tokens and every session's state times
# measured, dispatch from the koto request, and the figures that needed the
# removed job or a pull request not recoverable, no source; the removed-mode
# archive and its teardown.json; the record deleted; every gh call the sweep
# makes runs with an empty GH_CONFIG_DIR of the sweep's own and the (dummy)
# GITHUB_TOKEN and GH_HOST it was given. requested_by ended: the entry goes to
# the scope slug's one live run. With no GH_TOKEN the sweep still archives,
# keeps the record pending github with its attempt counted, posts nothing, and
# the stub gh records no call. A request whose requested_by holds no leg key
# for it: the record kept, no coordinator, nothing posted, its removals.log
# line written, and, its removal more than 24 hours old, a stale line after
# it; restored, the next sweep captures it. A pending github record is
# captured by a later sweep with the token, and one whose unit is already
# recorded is deleted, already recorded. Two sweeps over one record capture it
# once, the second passing it over; a record written while a sweep runs is
# handled by it; a lock whose holder is gone is taken over; a sweep with no
# record makes no call and writes no log. A record outside its shape deleted.
# Each refusal of record (no reap key, a key
# equal to the session id, a key starting with -, a path holding .., a path
# outside the directory record runs in, the workspace root itself with or
# without a trailing /, a path with a trailing / or a newline, a session id
# that isn't one, a removals directory that is a
# symbolic link or not mode 0700): one line, no record, exit 0. The script or
# a library it sources writable by someone other than the user (others, or a
# group that isn't the user's private one: another member, another account's
# primary group, not the user's primary group, or no getent to say): record
# and start refuse with one line naming every such file and the chmod that
# fixes them, and exit 3; group-writable by the user's private group, as a
# umask of 0002 leaves every file, the step runs. record's check also covers
# the cut capture's three files (cut-capture.sh, cut-breakdown.jq,
# cut-classes.tsv), start's doesn't; a record that passes its checks runs the
# cut capture's reap once with the niwa variables, its output and status
# discarded, and a refusal runs no reap. A second removal of the same dispatch id, at
# the same path or another, leaves the record already there as it is.
#
# Usage: bash skills/coordinate/scripts/unit-removed_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
export HOME="$T/home" XDG_STATE_HOME="$T/state" XDG_DATA_HOME="$T/data" KOTO_REQUESTS="$T/requests"
unset TEARDOWN_ARCHIVE_DIR TEARDOWN_KOTO_SESSIONS TEARDOWN_CLAUDE_HOME NIWA_REAP_KEY NIWA_SESSION_ID NIWA_INSTANCE_PATH
# A dummy token for the stub gh: the sweep makes GitHub calls only with one.
export GH_TOKEN=stub-token
mkdir -p "$HOME" "$KOTO_REQUESTS"
UR="$HERE/unit-removed.sh"
RA="$HERE/state-entry.sh"
FX="$HERE/testdata/unit-cost"
KEY=2026-10-01-feat-x-0a1b2c3d
S=coordinate-roadmap-x-20261001T080000Z
S2=coordinate-roadmap-x-20261002T080000Z
# The workspace root as the shell names it (a TMPDIR ending in / would put
# // in a path built from $T), as niwa names an instance under it.
mkdir -p "$T/ws"
WS=$(cd "$T/ws" && pwd)
IP="$WS/inst-feat-x"
SID=0a1b2c3d-77aa
DID=dsp-feat-x.7
R="$XDG_STATE_HOME/shirabe/removals"

# The stand-ins with their stores, on PATH for the sweep and its capture. A
# fifo at $T/hold.<tool> holds that tool's next call until the suite writes
# to it. Each call logs the GitHub environment it was given, one
# `<GH_CONFIG_DIR>|<entries in it>|<GITHUB_TOKEN>|<GH_HOST>` line in
# $T/<tool>.env.
mkdir -p "$T/bin"
for tool in koto gh; do
    cat >"$T/bin/$tool" <<EOF
#!/bin/sh
if [ -p '$T/hold.$tool' ]; then cat '$T/hold.$tool' >/dev/null; rm -f '$T/hold.$tool'; fi
n=0
[ -n "\${GH_CONFIG_DIR:-}" ] && n=\$(ls -A "\$GH_CONFIG_DIR" 2>/dev/null | wc -l | tr -d ' ')
printf '%s|%s|%s|%s\n' "\${GH_CONFIG_DIR:-}" "\$n" "\${GITHUB_TOKEN:-}" "\${GH_HOST:-}" >>'$T/$tool.env'
GH_DB='$GH_DB' KOTO_STORE='$KOTO_STORE' KOTO_COMPILED_HASH=feedface
export GH_DB KOTO_STORE KOTO_COMPILED_HASH
exec '$HERE/testdata/$tool' "\$@"
EOF
    chmod +x "$T/bin/$tool"
done
PATH="$T/bin:$PATH"
export PATH

# rec <reap key> <session id> <instance path> [script]: the on-reap step as
# niwa runs it, from the workspace root; an empty value is left unset.
rec() {
    local s=${4:-$UR}
    set -- "${1:-}" "${2:-}" "${3:-}"
    (
        cd "$WS" || exit 9
        [ -n "$1" ] && export NIWA_REAP_KEY="$1"
        [ -n "$2" ] && export NIWA_SESSION_ID="$2"
        [ -n "$3" ] && export NIWA_INSTANCE_PATH="$3"
        bash "$s" record
    )
}
# count <path>...: how many of the paths exist (an unmatched glob stays a pattern).
count() {
    local n=0 p
    for p in "$@"; do [ -e "$p" ] && n=$((n + 1)); done
    echo "$n"
}
nrecords() { count "$R"/*.json; }
# newrec <dispatch id> <session id> <instance path>: a record removed now.
newrec() {
    jq -n -c --arg d "$1" --arg s "$2" --arg p "$3" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{schema: "unit-removal/1", dispatch_id: $d, session_id: $s, instance_path: $p, removed_at: $at, attempts: 0, last: null}' >"$R/$1.json"
}
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
# manifest_ok <archive>: ok when every MANIFEST line's file has its hash and size.
manifest_ok() {
    local h b p
    [ -s "$1/MANIFEST" ] || { echo "no MANIFEST"; return; }
    while read -r h b p; do
        [ "$(sha <"$1/$p")" = "$h" ] && [ "$(wc -c <"$1/$p" | tr -d ' ')" = "$b" ] || { echo "bad $p"; return; }
    done <"$1/MANIFEST"
    echo ok
}
# costs <session>: the session's cost entries' objects, as a JSON array.
costs() {
    bash "$RA" --session "$1" --list 2>/dev/null | jq -c '[.[] | select(.kind == "cost") | .text
        | (capture("```json\n(?<j>[^\n]*)\n```") // empty) | .j | fromjson]'
}

# coordinator <session>: a live run for ROADMAP-x, its record in its session,
# holding nothing (the unit is already off Holdings).
coordinator() {
    rm -rf "$KOTO_STORE/context/$1" "$KOTO_STORE/sessions/$1"
    found_session "$1" "$(roadmap_vars x)"
    record_json roadmap x | jq -c '.written = "2026-10-01T08:00:00Z"' >"$T/rec.json"
    session_keys "$1" "$T/rec.json"
}
# seed: GitHub's side (no pull request), the coordinator $S holding the leg key
# its dispatch wrote, and the unit's surviving state: its transcripts under the
# Claude home, its koto sessions with their execution directory in the
# instance, and its koto request, requested by $S.
seed() {
    db_init
    rm -rf "$KOTO_STORE/sessions"/coordinate-* "$KOTO_STORE/context"/coordinate-*
    coordinator "$S"
    printf '%s' '{"request":"r_dispatch_x","leg":"deliver","topic":"feat-x","state":"taken"}' | koto context add "$S" legs/r_dispatch_x/deliver
    rm -rf "$HOME/.claude" "$HOME/.koto" "$KOTO_REQUESTS" "$XDG_DATA_HOME"
    ENC=$(printf '%s' "$IP" | sed 's/[^A-Za-z0-9]/-/g')
    mkdir -p "$HOME/.claude/projects/$ENC" "$HOME/.koto/sessions" "$KOTO_REQUESTS"
    cp -R "$FX/archive/$KEY/claude-projects/-work-inst-feat-x/." "$HOME/.claude/projects/$ENC/"
    for d in "$FX/archive/$KEY/koto"/*/; do
        n=$(basename "$d")
        cp -R "$d" "$HOME/.koto/sessions/$n"
        f="$HOME/.koto/sessions/$n/koto-$n.state.jsonl"
        { head -n 1 "$f" | jq -c --arg e "$IP" '.execution_dir = $e'; tail -n +2 "$f"; } >"$f.new" && mv "$f.new" "$f"
    done
    cp -R "$FX/requests/." "$KOTO_REQUESTS/"
    jq -c --arg s "$S" '.requested_by = $s' "$FX/requests/r_dispatch_x/request.jsonl" >"$KOTO_REQUESTS/r_dispatch_x/request.jsonl"
}

echo "== a removed unit, captured in its coordinator's session =="
# record and start no longer launch the sweep (#1409), so the suite writes the
# removal record and runs the sweep by hand, in the background while its
# capture is held. The held sweep's GitHub reads get a 60 s bound instead of
# the default 8 s (UNIT_COST_FETCH_SECS), so only the suite's release ends the
# hold. The record lock is a file (shirabe#1846), so the wait tests -e.
seed
rm -rf "$R" "$T/gh.env"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
mkfifo "$T/hold.gh"
(export GITHUB_TOKEN=stub-token-2 GH_HOST=github.com; UNIT_COST_FETCH_SECS=60 bash "$UR" sweep >"$T/sweep0.out" 2>&1) &
SW0=$!
i=0
until [ -e "$R/.$DID.lock" ] || [ "$i" -ge 150 ]; do sleep 0.2; i=$((i + 1)); done
# Read from the store directly, not through the capture's own list: the
# capture is held at its first GitHub read, before it lists or posts anything.
# "seen": the wait ended because the lock appeared, not at its limit.
eq "a sweep run by hand holds the record's lock, nothing posted yet" "seen|1|0" \
    "$([ "$i" -lt 150 ] && echo seen)|$(count "$R/.$DID.lock")|$(count "$KOTO_STORE/context/$S/record/entries"/*)"
# Released later than the capture's default bound on a GitHub read (8 s), as a
# loaded host can: the hold has to last until the suite releases it.
sleep 9
(printf 'go\n' >"$T/hold.gh") 2>/dev/null &
WP=$!
wait "$SW0"
kill "$WP" 2>/dev/null
wait "$WP" 2>/dev/null
eq "  ... the sweep, released, ends with the record captured and deleted" "$DID: captured|0" "$(cat "$T/sweep0.out")|$(nrecords)"
if [ -p "$T/hold.gh" ]; then
    rm -f "$T/hold.gh"
    bad "  ... the capture's first GitHub read was the one held" "the fifo was never read"
else
    ok "  ... the capture's first GitHub read was the one held"
fi
# Every gh call the sweep made ran with an empty GH_CONFIG_DIR of the sweep's
# own and with GITHUB_TOKEN and GH_HOST passed through.
eq "  ... each of the sweep's gh calls had an empty GH_CONFIG_DIR, GITHUB_TOKEN and GH_HOST" "yes|ok" \
    "$([ -s "$T/gh.env" ] && echo yes)|$(awk -F'|' '$1 !~ /\/unit-removed\.[^\/]*\/gh-config$/ || $2 != "0" || $3 != "stub-token-2" || $4 != "github.com" { print "bad: " $0; exit } END { if (NR) print "ok" }' "$T/gh.env" | head -n 1)"
E=$(costs "$S")
eq "the coordinator's session holds one cost entry" 1 "$(jq length <<<"$E")"
eq "  ... its niwa.dispatch.id the reap key" "$DID" "$(jq -r '.[0]["niwa.dispatch.id"]' <<<"$E")"
eq "  ... keyed by the removed-mode archive" "feat-x-0a1b2c3d" "$(jq -r '.[0].key | sub("^[0-9]{4}-[0-9]{2}-[0-9]{2}-"; "")' <<<"$E")"
eq "  ... the worker's tokens measured: its main transcript and subagent in the instance's directory" "measured 90" "$(jq -r '.[0].tokens.worker | "\(.state) \(.output)"' <<<"$E")"
eq "  ... every session's state times measured, the work-on sessions' among them" "5|true|2" \
    "$(jq -r '.[0].sessions | "\(length)|\(all(.[]; .figures.span_min.state == "measured" and (.states | type) == "object"))|\(map(select(.unit_session)) | length)"' <<<"$E")"
eq "  ... dispatch from the koto request" "2026-10-01T09:00:00.000Z measured koto-request" "$(jq -r '.[0].dispatch | "\(.value) \(.state) \(.source)"' <<<"$E")"
eq "  ... the figures that needed the job or a pull request not recoverable, no source" \
    "not recoverable no source|not recoverable no source|not recoverable no source" \
    "$(jq -r '.[0] | . as $e | ["dispatch_to_green_min", "dispatch_to_merge_min", "failing_heads"]
        | map(. as $k | "\($e.figures[$k].state) \([$e.missing[] | select(.figure == $k) | .reason][0])") | join("|")' <<<"$E")"
A=$(ls -d "$XDG_DATA_HOME/teardown-archive/"*-feat-x-0a1b2c3d 2>/dev/null)
eq "the archive is the pass's removed-mode one" '{"topic":"feat-x","instance":{"name":null,"path":"'"$IP"'"},"job":{"id":"0a1b2c3d","session":"'"$SID"'"},"removed":true,"niwa":{"dispatch_id":"'"$DID"'","reason":null}}' \
    "$(cat "$A/teardown.json" 2>&1)"
eq "  ... with the MANIFEST, its digest, the README, RESULT and the copies" "MANIFEST MANIFEST.sha256 README.md RESULT claude-projects koto teardown.json unit-cost.json" \
    "$(ls "$A" 2>&1 | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
eq "  ... the five koto sessions and the project directory" "5|$ENC" "$(count "$A/koto"/*)|$(ls "$A/claude-projects")"
eq "  ... and every MANIFEST line matches its file" ok "$(manifest_ok "$A")"

echo "== requested_by ended: the scope slug's one live run =="
# Run by hand: record no longer launches the sweep (#1409).
seed
log_end "$S"
coordinator "$S2"
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
eq "a sweep run by hand captures the record and deletes it" "$DID: captured|0" "$(bash "$UR" sweep)|$(nrecords)"
eq "  ... the entry is in the live run, none in the ended one" "1|0" "$(costs "$S2" | jq length)|$(costs "$S" | jq length)"

echo "== no GitHub token: archived, kept pending github, no GitHub call =="
# Run by hand: record no longer launches the sweep (#1409).
seed
unset GH_TOKEN
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
reset_calls
eq "a sweep run by hand keeps the record, pending github, its attempt counted" "$DID: pending github|1|pending github" \
    "$(bash "$UR" sweep)|$(jq -r '"\(.attempts)|\(.last.outcome)"' "$R/$DID.json" 2>&1)"
eq "  ... the stub gh records no call" "" "$(calls)"
eq "  ... the archive is still made" ok "$(manifest_ok "$(ls -d "$XDG_DATA_HOME/teardown-archive/"*-feat-x-0a1b2c3d 2>/dev/null)")"
eq "  ... and nothing is posted" 0 "$(count "$KOTO_STORE/context/$S/record/entries"/*)"
export GH_TOKEN=stub-token
eq "a later sweep with the token captures it into the dispatch's coordinator and deletes the record" "$DID: captured|0|1" \
    "$(bash "$UR" sweep)|$(nrecords)|$(costs "$S" | jq length)"
jq -n -c --arg d "$DID" --arg s "$SID" --arg p "$IP" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema: "unit-removal/1", dispatch_id: $d, session_id: $s, instance_path: $p, removed_at: $at, attempts: 0, last: null}' >"$R/$DID.json"
eq "a record whose unit is already recorded is deleted, already recorded, with no second entry" "$DID: already recorded|0|1" \
    "$(bash "$UR" sweep)|$(nrecords)|$(costs "$S" | jq length)"

echo "== two units in one sweep: each MANIFEST lists its own links =="
# The second unit is the first one's surviving state under another instance
# path and session id, with no symbolic link of its own.
seed
IP2="$WS/inst-feat-y"
SID2=1b2c3d4e-88bb
ENC2=$(printf '%s' "$IP2" | sed 's/[^A-Za-z0-9]/-/g')
cp -R "$HOME/.claude/projects/$ENC" "$HOME/.claude/projects/$ENC2"
for f in $(cd "$HOME/.claude/projects/$ENC2" && find . -type f -name '*.jsonl'); do
    sed "s|$IP|$IP2|g" "$HOME/.claude/projects/$ENC2/$f" >"$T/two.jsonl" && cat "$T/two.jsonl" >"$HOME/.claude/projects/$ENC2/$f"
done
mkdir -p "$HOME/.koto/sessions/deliver-y"
cp "$HOME/.koto/sessions/deliver-x/request-leg.toml" "$HOME/.koto/sessions/deliver-y/"
head -n 1 "$HOME/.koto/sessions/deliver-x/koto-deliver-x.state.jsonl" | jq -c --arg e "$IP2" '.execution_dir = $e' \
    >"$HOME/.koto/sessions/deliver-y/koto-deliver-y.state.jsonl"
ln -s /nowhere "$HOME/.claude/projects/$ENC/a-link"
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
newrec dsp-feat-y.8 "$SID2" "$IP2"
bash "$UR" sweep >"$T/two.out"
A1=$(ls -d "$XDG_DATA_HOME/teardown-archive/"*-feat-x-0a1b2c3d 2>/dev/null)
A2=$(ls -d "$XDG_DATA_HOME/teardown-archive/"*-feat-x-1b2c3d4e 2>/dev/null)
eq "the first unit's MANIFEST lists its link" "claude-projects/$ENC/a-link" "$(sed -n 's/^link [^ ]* //p' "$A1/MANIFEST" 2>&1)"
eq "  ... and the second's, swept after it, lists none" "yes|" "$([ -s "$A2/MANIFEST" ] && echo yes)|$(sed -n 's/^link [^ ]* //p' "$A2/MANIFEST" 2>&1)"
eq "  ... each MANIFEST line of the second matching its file" ok "$(manifest_ok "$A2")"

echo "== a second sweep the same day whose copy stops halfway =="
# It copies over the archive the first sweep left. cp is an exported function
# that fails on one session file and runs the real command otherwise.
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec dsp-feat-y.8 "$SID2" "$IP2"
eq "the first sweep's archive has its digest" yes "$([ -s "$A2/MANIFEST.sha256" ] && echo yes)"
(cp() { case "${2:-}" in */koto-deliver-y.state.jsonl) return 1 ;; esac; command cp "$@"; }
 export -f cp
 bash "$UR" sweep >"$T/half.out")
eq "the sweep says the read failed" "dsp-feat-y.8: read failed" "$(cat "$T/half.out")"
eq "  ... and the digest is gone, so nothing takes the mix for whole" "yes|" \
    "$([ -s "$A2/MANIFEST" ] && echo yes)|$([ -e "$A2/MANIFEST.sha256" ] && echo there)"

echo "== a request with no leg key: no coordinator =="
seed
koto context remove "$S" legs/r_dispatch_x/deliver
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
jq -n -c --arg d "$DID" --arg s "$SID" --arg p "$IP" \
    '{schema: "unit-removal/1", dispatch_id: $d, session_id: $s, instance_path: $p, removed_at: "2026-10-01T12:00:00Z", attempts: 0, last: null}' >"$R/$DID.json"
# Its removal is weeks old, so the sweep lists it stale as well.
eq "the sweep keeps the record, no coordinator, and lists it stale" "$DID: no coordinator
$DID: stale" "$(bash "$UR" sweep)"
eq "  ... the record is still there and nothing is posted" "1|0" "$(nrecords)|$(costs "$S" | jq length)"
eq "  ... removals.log holds a line for each, a UTC time first" "$DID no coordinator|$DID stale|0" \
    "$(cut -d' ' -f2- "$R/removals.log" | tr '\n' '|' | sed 's/|$//')|$(grep -Evc '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ' "$R/removals.log")"
# A kept record is retried whatever its outcome: the sweep never branches on
# last.outcome, so no coordinator here and pending github above stand for the
# rest (a failed post, a read failure, a timeout), which the stubs can't cause.
printf '%s' '{"request":"r_dispatch_x","leg":"deliver","topic":"feat-x","state":"taken"}' | koto context add "$S" legs/r_dispatch_x/deliver
eq "  ... with the leg key back, the next sweep captures it and deletes the record" "$DID: captured|0|1" \
    "$(bash "$UR" sweep)|$(nrecords)|$(costs "$S" | jq length)"
printf '{"schema":"unit-removal/1","dispatch_id":"x y"}\n' >"$R/bad.json"
# The record above was captured, so none is left once bad.json goes.
eq "a record outside its shape is deleted, invalid input" "bad.json: invalid input|0" \
    "$(bash "$UR" sweep | grep '^bad.json'; [ -e "$R/bad.json" ] && echo kept)|$(nrecords)"

echo "== record refuses, with one line, no record and exit 0 =="
# refused <label> <reap key> <session id> <instance path> [script]
refused() {
    local out rc
    out=$(rec "$2" "$3" "$4" "${5:-}")
    rc=$?
    eq "$1: exit 0, one line, no record" "0|1|0" "$rc|$(printf '%s\n' "$out" | grep -c .)|$(nrecords)"
}
rm -rf "$R"
refused "no reap key" "" "$SID" "$IP"
refused "a reap key equal to the session id" "$SID" "$SID" "$IP"
refused "a reap key starting with -" "-x" "$SID" "$IP"
refused "an instance path holding .." "$DID" "$SID" "$WS/a/../inst-feat-x"
refused "an instance path outside the directory record runs in" "$DID" "$SID" "$T/elsewhere/inst-feat-x"
refused "the workspace root itself" "$DID" "$SID" "$WS"
refused "the workspace root with a trailing /" "$DID" "$SID" "$WS/"
refused "an instance path with a trailing /" "$DID" "$SID" "$IP/"
refused "an instance path holding a newline" "$DID" "$SID" "$WS/inst
x"
refused "a session id that isn't one" "$DID" "not-a-sid" "$IP"
mkdir -p "$T/real-removals" "$(dirname "$R")"
chmod 700 "$T/real-removals"
ln -s "$T/real-removals" "$R"
refused "a removals directory that is a symbolic link" "$DID" "$SID" "$IP"
eq "  ... nothing written through the link" 0 "$(count "$T/real-removals"/*)"
rm -f "$R"
mkdir -p "$R"
chmod 755 "$R"
refused "a removals directory not mode 0700" "$DID" "$SID" "$IP"
chmod 700 "$R"

echo "== a file writable by someone else: refused, exit 3; the user's private group is not someone else =="
# A copy of the script and its libraries, and stand-ins for id and getent, so
# each case reads the same on any host whatever its umask and its groups. The
# copy's group is whatever the host gave it (FG); the stand-ins say whether
# FG is the user's primary group and who else is in it.
mkdir -p "$T/copy" "$T/ids"
cp "$UR" "$HERE/archive-common.sh" "$HERE/dispatch-common.sh" "$HERE/cut-breakdown.jq" "$HERE/cut-classes.tsv" "$T/copy/"
# The copy's cut-capture.sh is a stand-in that logs each call, with the niwa
# variables it was given, prints on both streams and fails, so the suite sees
# when record runs the reap and that record's own output and status ignore it.
cat >"$T/copy/cut-capture.sh" <<EOF
#!/bin/sh
printf '%s|%s|%s\n' "\$*" "\${NIWA_SESSION_ID:-}" "\${NIWA_INSTANCE_PATH:-}" >>'$T/reap.log'
echo reap-out
echo reap-err >&2
exit 5
EOF
reaps() { if [ -f "$T/reap.log" ]; then grep -c . "$T/reap.log"; else echo 0; fi; }
# The copy's directory as the script names it, resolved with pwd -P: on macOS
# TMPDIR is a symlink into /private/var and ends in /, so a path built from $T
# differs from the one the refusal prints.
CP=$(cd -P "$T/copy" && pwd -P) || exit 1
CU="$CP/unit-removed.sh"
FG=$(ls -ldn -- "$CU" | awk '{ print $4 }')
REAL_ID=$(command -v id)
# ids <primary gid> <group's members> <another account with FG as primary, or ''> [nogetent]
ids() {
    cat >"$T/ids/id" <<EOF
#!/bin/sh
case "\$*" in -g) echo '$1' ;; -un) echo me ;; *) exec '$REAL_ID' "\$@" ;; esac
EOF
    if [ "${4:-}" = nogetent ]; then
        printf '#!/bin/sh\nexit 127\n' >"$T/ids/getent"
    else
        cat >"$T/ids/getent" <<EOF
#!/bin/sh
case "\$1" in
group) [ "\$2" = '$FG' ] && echo 'me:x:$FG:$2' ;;
passwd) echo 'me:x:4242:$FG::/home/me:/bin/sh'; if [ -n '$3' ]; then echo '$3'; fi ;;
*) exit 2 ;;
esac
EOF
    fi
    chmod +x "$T/ids/id" "$T/ids/getent"
}
# modes <label> <script mode> <libraries' mode>: record from the copy, with
# the stand-ins. The cut capture's three files take the libraries' mode.
modes() {
    chmod "$2" "$CU"
    chmod "$3" "$CP/archive-common.sh" "$CP/dispatch-common.sh" "$CP/cut-capture.sh" "$CP/cut-breakdown.jq" "$CP/cut-classes.tsv"
    OUT=$(PATH="$T/ids:$PATH"; rec "$DID" "$SID" "$IP" "$CU")
    RC=$?
}
# mode_refused <label>: the last modes run refused: exit 3, one line, no
# record, and no reap.
mode_refused() {
    eq "$1: exit 3, one line, no record, no reap" "3|1|0|0" "$RC|$(printf '%s\n' "$OUT" | grep -c .)|$(nrecords)|$(reaps)"
}
ids "$FG" "" ""
modes "every file go-w" 755 644
eq "every file go-w: the step runs" "0|unit-removed: the automatic sweep is retired pending #1410; nothing recorded" "$RC|$OUT"
eq "  ... and runs the reap once, with the niwa variables, its output and status discarded" "reap|$SID|$IP" "$(cat "$T/reap.log" 2>/dev/null)"
# Each refusal of record's variables comes before the reap, so none runs it.
rm -f "$T/reap.log"
for c in "no reap key||$SID|$IP" "a session id that isn't one|$DID|not-a-sid|$IP" \
    "an instance path outside the directory record runs in|$DID|$SID|$T/elsewhere/inst-feat-x"; do
    IFS='|' read -r label k s p <<EOF
$c
EOF
    OUT=$(PATH="$T/ids:$PATH"; rec "$k" "$s" "$p" "$CU")
    eq "$label: refused before the reap, which doesn't run" "0|1|0" "$?|$(printf '%s\n' "$OUT" | grep -c .)|$(reaps)"
done
chmod 646 "$CP/cut-breakdown.jq"
OUT=$(PATH="$T/ids:$PATH"; rec "$DID" "$SID" "$IP" "$CU")
RC=$?
mode_refused "the cut capture's cut-breakdown.jq writable by others"
eq "  ... the one line names it and the remedy" \
    "unit-removed: cut-breakdown.jq writable by group or others; nothing recorded; chmod go-w $CP/cut-breakdown.jq" "$OUT"
OUT=$(PATH="$T/ids:$PATH"; bash "$CU" start)
eq "start, which runs no reap, doesn't check the cut capture's files" \
    "0|unit-removed: the automatic sweep is retired pending #1410; no sweep started" "$?|$OUT"
chmod 644 "$CP/cut-breakdown.jq"
rm -f "$T/reap.log"
modes "the script group-writable, its group the user's private group" 775 644
eq "the script group-writable, its group the user's private one: the step runs" "0|unit-removed: the automatic sweep is retired pending #1410; nothing recorded" "$RC|$OUT"
modes "every file group-writable, the user's private group" 775 664
eq "every file group-writable, the user's private group: the step runs" "0|unit-removed: the automatic sweep is retired pending #1410; nothing recorded" "$RC|$OUT"
rm -f "$T/reap.log"
modes "the script writable by others" 757 644
mode_refused "the script writable by others, its group the user's private one"
ids "$FG" "other" ""
modes "group with another member" 775 644
mode_refused "the script group-writable, its group holding another member"
ids "$FG" "me,other" ""
modes "group with the user and another member" 775 644
mode_refused "the script group-writable, its group holding the user and another member"
ids "$FG" "" "other:x:4343:$FG::/home/other:/bin/sh"
modes "another account's primary group" 775 644
mode_refused "the script group-writable, its group another account's primary group too"
ids "$((FG + 1))" "" ""
modes "not the user's primary group" 775 644
mode_refused "the script group-writable, its group not the user's primary group"
ids "$FG" "" "" nogetent
modes "no getent" 775 644
mode_refused "the script group-writable, the group unreadable (no getent)"
ids "$FG" "other" ""
modes "every file group-writable by a shared group" 775 664
mode_refused "every file group-writable by a shared group"
eq "  ... the one line names all six files and the remedy" \
    "unit-removed: unit-removed.sh archive-common.sh dispatch-common.sh cut-capture.sh cut-breakdown.jq cut-classes.tsv writable by group or others; nothing recorded; chmod go-w $CU $CP/archive-common.sh $CP/dispatch-common.sh $CP/cut-capture.sh $CP/cut-breakdown.jq $CP/cut-classes.tsv" "$OUT"
OUT=$(PATH="$T/ids:$PATH"; bash "$CU" start)
eq "start refuses the same files: exit 3, the same line" \
    "3|unit-removed: unit-removed.sh archive-common.sh dispatch-common.sh writable by group or others; nothing started; chmod go-w $CU $CP/archive-common.sh $CP/dispatch-common.sh" "$?|$OUT"

echo "== a second removal of the same dispatch id =="
# record used to rewrite the record here, keeping removed_at at the same
# instance path and replacing it at another; it writes none now (#1409).
rm -rf "$R"
mkdir -p "$R"
chmod 700 "$R"
OTHER="$WS/inst-other"
jq -n -c --arg p "$OTHER" '{schema: "unit-removal/1", dispatch_id: "dsp-other.1", session_id: "0b0b0b0b-1111",
    instance_path: $p, removed_at: "2026-01-01T00:00:00Z", attempts: 0, last: null}' >"$R/dsp-other.1.json"
cp "$R/dsp-other.1.json" "$T/other.before"
rec dsp-other.1 0b0b0b0b-1111 "$OTHER" >/dev/null
eq "at the same instance path leaves the record already there as it is" same "$(cmp -s "$R/dsp-other.1.json" "$T/other.before" && echo same)"
rec dsp-other.1 0b0b0b0b-1111 "$OTHER-2" >/dev/null
eq "at another instance path leaves it as it is too" "same|1" "$(cmp -s "$R/dsp-other.1.json" "$T/other.before" && echo same)|$(nrecords)"

echo "== one capture per record: the record lock =="
seed
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
mkfifo "$T/hold.gh"
# Only the first sweep, the one held, gets the 60 s bound, as above; the second
# sweep has to pass over the lock, not wait on it.
UNIT_COST_FETCH_SECS=60 bash "$UR" sweep >"$T/sweep1.out" 2>&1 &
SW1=$!
i=0
until [ -e "$R/.$DID.lock" ] || [ "$i" -ge 150 ]; do sleep 0.2; i=$((i + 1)); done
SEEN=$([ "$i" -lt 150 ] && echo seen)
# Written while the first sweep runs, at a path no koto session ran in.
newrec dsp-late.1 0c0c0c0c-2222 "$WS/inst-late"
eq "a second sweep passes over the record the first holds, and handles the one written since" \
    "seen|$DID: held by another sweep
dsp-late.1: no coordinator" "$SEEN|$(bash "$UR" sweep)"
# Released later than the capture's own bound on a GitHub read, as above.
sleep 9
(printf 'go\n' >"$T/hold.gh") 2>/dev/null &
WP=$!
wait "$SW1"
kill "$WP" 2>/dev/null
wait "$WP" 2>/dev/null
rm -f "$T/hold.gh"
eq "  ... the first captures it once" "1|0" "$(costs "$S" | jq length)|$(count "$R/$DID.json")"
eq "  ... and, reading the directory again before it exits, handles the record written meanwhile" \
    "$DID: captured
dsp-late.1: no coordinator" "$(cat "$T/sweep1.out")"
eq "  ... no lock is left behind" 0 "$(count "$R/.$DID.lock" "$R/.dsp-late.1.lock")"
seed
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
sh -c 'exit 0' &
GONE=$!
wait "$GONE"
mkdir "$R/.$DID.lock"
printf '%s %s\n' "$GONE" "$(date +%s)" >"$R/.$DID.lock/owner"
eq "a record lock whose holder's pid is gone is taken over and the capture runs" "$DID: captured|1" \
    "$(bash "$UR" sweep)|$(costs "$S" | jq length)"
seed
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
sleep 30 &
LIVE=$!
printf '%s %s\n' "$LIVE" "$(date +%s)" >"$R/.$DID.lock"
eq "a record lock file a live sweep holds: passed over" "$DID: held by another sweep|0" \
    "$(bash "$UR" sweep)|$(costs "$S" | jq length)"
kill "$LIVE" 2>/dev/null
wait "$LIVE" 2>/dev/null
eq "  ... and once its holder is gone, taken over and the capture runs" "$DID: captured|1" \
    "$(bash "$UR" sweep)|$(costs "$S" | jq length)"

echo "== ac_lock: racing takers =="
# Five processes take one lock at once, under a mkdir that reports success for
# a directory that already exists, the way uutils mkdir (Ubuntu 26.04) did
# when it lost the race to create one. The one that gets the lock holds it
# until the others have given up.
RACE="$T/race"
rm -rf "$RACE"
mkdir -p "$RACE/bin"
printf '#!/bin/sh\nexec %s -p "$@"\n' "$(command -v mkdir)" >"$RACE/bin/mkdir"
chmod +x "$RACE/bin/mkdir"
PIDS=""
for i in 1 2 3 4 5; do
    PATH="$RACE/bin:$PATH" bash -c '
        . "$1/archive-common.sh"
        if ac_lock "$2/lock" 60 0; then
            : >"$2/in.$$"
            n=0
            until [ -e "$2/release" ] || [ "$n" -ge 150 ]; do sleep 0.1; n=$((n + 1)); done
            ac_unlock "$2/lock"
        else
            : >"$2/out.$$"
        fi' _ "$HERE" "$RACE" &
    PIDS="$PIDS $!"
done
n=0
until [ "$(ls "$RACE" | grep -c '^out\.')" -ge 4 ] || [ "$n" -ge 150 ]; do sleep 0.1; n=$((n + 1)); done
eq "five takers racing for one ac_lock: exactly one wins" 1 "$(ls "$RACE" | grep -c '^in\.')"
: >"$RACE/release"
# shellcheck disable=SC2086
wait $PIDS
eq "  ... and the lock is gone once it lets go" 0 "$(count "$RACE/lock")"

echo "== a sweep with no record does nothing =="
rm -rf "$R" "$T/gh.env" "$T/koto.env"
mkdir -p "$R" && chmod 700 "$R"
OUT=$(bash "$UR" sweep)
eq "exit 0, no output, no gh or koto call, no log" "0||0" "$?|$OUT|$(count "$T/gh.env" "$T/koto.env" "$R/removals.log")"

echo "== removals.log past 1 MiB keeps its last 1,000 lines =="
rm -rf "$R"
mkdir -p "$R" && chmod 700 "$R"
awk 'BEGIN { s = sprintf("%600s", ""); gsub(/ /, "x", s); for (i = 0; i < 2000; i++) print "2026-01-01T00:00:00Z old " s }' >"$R/removals.log"
newrec dsp-long.1 0d0d0d0d-3333 "$WS/inst-long"
OUT=$(bash "$UR" sweep)
eq "a sweep that logs past 1 MiB trims the log to its last 1,000 lines, its own line last" "1000|dsp-long.1 no coordinator" \
    "$(wc -l <"$R/removals.log" | tr -d ' ')|$(tail -n 1 "$R/removals.log" | cut -d' ' -f2-)"

echo "== record and start launch no sweep: retired pending #1410 =="
# This replaces the case where start ran the sweep in the background (#1409).
# The step launched the sweep through perl, else nohup, so a perl and a nohup
# first on PATH log any launch instead of running it. A removal the sweep would
# capture is left in R to show that none ran.
seed
rm -rf "$R" "$T/launched"
mkdir -p "$T/launch-bin"
for tool in perl nohup; do
    cat >"$T/launch-bin/$tool" <<EOF
#!/bin/sh
printf '%s %s\n' '$tool' "\$*" >>'$T/launched'
EOF
    chmod +x "$T/launch-bin/$tool"
done
OUT=$(PATH="$T/launch-bin:$PATH"; rec "$DID" "$SID" "$IP")
eq "record exits 0, printing one line: the sweep is retired" "0|unit-removed: the automatic sweep is retired pending #1410; nothing recorded" "$?|$OUT"
eq "  ... writing no removal record and making no removals directory" 0 "$(count "$R")"
mkdir -p "$R" && chmod 700 "$R"
newrec "$DID" "$SID" "$IP"
cp "$R/$DID.json" "$T/rec.before"
OUT=$(PATH="$T/launch-bin:$PATH"; bash "$UR" start)
eq "start exits 0, printing one line: the sweep is retired" "0|unit-removed: the automatic sweep is retired pending #1410; no sweep started" "$?|$OUT"
# A launch runs in the background, so give one a moment to log.
i=0
until [ -e "$T/launched" ] || [ "$i" -ge 10 ]; do sleep 0.2; i=$((i + 1)); done
eq "neither record nor start launches a detached sweep" "" "$(cat "$T/launched" 2>/dev/null)"
eq "  ... the removal already in R is untouched, no lock taken, nothing logged or posted" "same|0|0" \
    "$(cmp -s "$R/$DID.json" "$T/rec.before" && echo same)|$(count "$R/.$DID.lock" "$R/removals.log")|$(costs "$S" | jq length)"
eq "a sweep run by hand still captures it" "$DID: captured|0|1" "$(bash "$UR" sweep)|$(nrecords)|$(costs "$S" | jq length)"

done_tests unit-removed_test
