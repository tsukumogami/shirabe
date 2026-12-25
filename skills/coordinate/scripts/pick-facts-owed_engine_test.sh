#!/usr/bin/env bash
# pick-facts-owed_engine_test.sh -- a run at pick_facts when the shared store
# doesn't confirm a write and koto answers it `push_owed` (shirabe#3327): the
# write is kept on this host, its push is still owed, and the command exits 3.
# The shipped coordinate.md is driven through real koto, with the coordinate
# engine suites' setup and helpers (testdata/coordinate-engine-lib.sh).
#
# Which write is refused doesn't depend on timing. The store is the fake S3
# server of testdata/cloud-hosts.sh, and its fault file makes the uploads of
# the one write a case names answer 500, so real koto gives its real answer
# every time.
#
# One run, five visits to pick_facts, since opening a run is most of the cost:
#   1. a tick answered push_owed before the read, and two during it;
#   2. the read's write of coord/pick.json answered push_owed;
#   3. the same, three times in a row;
#   4. a merge told, then the write of coord/pick_slice.json answered push_owed;
#   5. an ordinary visit after it, which must not tell the merge again.
# Each ends with an explicit check that the run owes the store nothing; visit 1
# also shows that check seeing a write that is owed.
#
# The two writes refused are the ones that end a read. The merge's entry and
# coord/merged_told.json aren't refused here: the read goes on after a failure
# of either, and pick-facts_test.sh covers that with a stand-in koto.
#
# Needs koto, jq, git and python3; skips itself (exit 87) without them.
# Usage: bash skills/coordinate/scripts/pick-facts-owed_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
command -v python3 >/dev/null 2>&1 || suite_skip "python3 not on PATH -- the engine cases did not run"
. "$HERE/testdata/cloud-hosts.sh"
ktg_on_exit 's3_stop; case "$T" in */coordinate-test.*) rm -rf "$T" ;; esac'
s3_start || { echo "FAIL: the fake S3 server didn't start"; exit 1; }

# This suite's own HOME names the fake server, and nothing goes on unless koto
# resolves it: a run here must never reach a real bucket.
mkdir -p "$HOME/.koto"
cat > "$HOME/.koto/config.toml" <<CONFIG
[session]
backend = "cloud"
[session.cloud]
endpoint = "$S3_ENDPOINT"
bucket = "$S3_BUCKET"
region = "us-east-1"
path_style = true
access_key = "test"
secret_key = "test"
check_window_secs = 0
CONFIG
RESOLVED=$(cd "$T/work" && echo "$(koto config get session.backend) $(koto config get session.cloud.endpoint) $(koto config get session.cloud.bucket)")
[ "$RESOLVED" = "cloud $S3_ENDPOINT $S3_BUCKET" ] || { echo "FAIL: koto doesn't resolve the fake S3 server; stopping before it writes a session"; exit 1; }

# While this file is there the store refuses every upload whose key ends as one
# of its lines says: the session's records and the context keys alike. So the
# write refused is the one made while the file is there.
FAULT="$T/s3/port.fail-put"
refuse() { printf '%s\n' .json .jsonl > "$FAULT"; }
confirm() { rm -f "$FAULT"; }

# koto, with files in $T steering a `context add`; every other call goes
# straight to the real one. It is a file since a command koto runs doesn't see
# a variable exported here.
#   adds    each key written, in order
#   owe     "<key> <n>": the next n writes of that key can't be uploaded; what
#           koto answered each goes to owed.log, its exit code first
#   slow    while it exists the write of coord/pick.json waits; `held` appears
#           once one does, every earlier write of the read being over by then
REAL_KOTO=$(type -P koto)
cat > "$T/bin/koto" <<STAND_IN
#!/usr/bin/env bash
[ "\${1-} \${2-}" = "context add" ] || exec "$REAL_KOTO" "\$@"
echo "\$4" >> "$T/adds"
if [ "\$4" = coord/pick.json ] && [ -f "$T/slow" ]; then
    : > "$T/held"
    while [ -f "$T/slow" ]; do sleep 0.1; done
fi
key= n=0
[ ! -f "$T/owe" ] || read -r key n < "$T/owe"
[ "\$4" = "\$key" ] && [ "\$n" -gt 0 ] || exec "$REAL_KOTO" "\$@"
echo "\$key \$((n - 1))" > "$T/owe"
printf '%s\n' .json .jsonl > "$FAULT"
"$REAL_KOTO" "\$@" > "$T/owed.out"; rc=\$?
rm -f "$FAULT"
echo "\$rc \$(jq -r '"\(.code) applied=\(.applied)"' "$T/owed.out")" >> "$T/owed.log"
cat "$T/owed.out"
exit \$rc
STAND_IN
chmod +x "$T/bin/koto"
hash -r

# raw [koto next args...]: exactly one tick of $S, unlike the lib's tick, which
# waits a background run out. Sets OUT, koto's answer, and RC.
raw() { OUT=$(cd "$WD" && command koto next "$S" "$@" --no-cleanup 2>"$T/tick.err"); RC=$?; }
state() { printf '%s' "$OUT" | jq -r '.state // empty'; }
action() { printf '%s' "$OUT" | jq -r '(.blocking_conditions // [])[] | select(.name == "__action__") | .status' 2>/dev/null; }
answer() { printf '%s' "$OUT" | jq -r --arg rc "$RC" '"\($rc) \(.code) applied=\(.applied) \(.state // "-")"'; }
owed() { (cd "$WD" && koto status "$S" | jq -c '.owed'); }
failed() { (cd "$WD" && bash "$PS/coord-log.sh" action-runs --session "$S" --state pick_facts | jq -r '.failed'); }
started() { jq -s '[.[] | select(.type == "background_started" and .payload.state == "pick_facts")] | length' "$(logf)"; }
# joined <separator>: the lines of stdin in one. In bash, as is the counting loop
# in visit 1: run-tests.sh gives a suite a PATH with no paste and no seq.
joined() { local line all=; while IFS= read -r line; do all="$all${all:+$1}$line"; done; printf '%s' "$all"; }
adds() { grep -cxF "$1" "$T/adds"; }
pr_state() { pickf | jq -r '[.holdings[] | select(.worker == "feat-1") | .pr_state] | join(",")'; }
merged_entries() { (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list | jq '[.[] | select(.text | test("#12.*merged on GitHub outside the run"))] | length'); }
merged_told() { (cd "$WD" && koto context get "$S" coord/merged_told.json 2>/dev/null) | jq 'if type == "array" then length else "none" end' 2>/dev/null; }

# read_on: wait the read out and tick, as the directive says to, until the run
# has left pick_facts. SEEN is what each tick answered: the action's status
# while it is there, then the state it reached. A tick koto refuses ends it.
read_on() {
    local n
    SEEN=
    for n in 1 2 3 4 5 6 7 8 9 10; do
        (cd "$WD" && bash "$PS/pick-facts.sh" --hold --session "$S" --at-most 120) > /dev/null 2>&1
        raw
        [ "$RC" = 0 ] || { SEEN="$SEEN $(answer)"; break; }
        [ "$(state)" = pick_facts ] || { SEEN="$SEEN $(state)"; break; }
        SEEN="$SEEN $(action)"
    done
    SEEN=${SEEN# }
}
RESUME='{"event":"resume"}'
HOLD='{"choice":"hold"}'
# visit [<key> <n>]: from wait, one resume and the read, the next n writes of
# <key> refused.
visit() {
    : > "$T/adds"; : > "$T/owed.log"; rm -f "$T/owe"
    [ $# -eq 0 ] || echo "$1 $2" > "$T/owe"
    raw --with-data "$RESUME"
    [ "$RC $(state)" = "0 pick_facts" ] || bad "the resume reaches pick_facts" "$OUT"
    read_on
}
# back <case>: to wait for the next visit, from pick or pick_unread, whichever
# of the two this one ended at.
back() {
    case "$(state)" in pick_unread) raw --with-data '{"go":"wait"}' ;; *) raw --with-data "$HOLD" ;; esac
    [ "$(state)" = wait ] || bad "$1: back to wait" "$OUT"
}

db '.prs = [{repo: "acme/widgets", number: 12, title: "feat", body: "", state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
    mergeStateStatus: "CLEAN"}]' --arg h "$H"
bt_board complete-board
# A work-on holding: its worker doesn't merge, so a merge seen on GitHub is one
# made elsewhere, which the read tells.
ROW=$(land_row | jq -c '.entry_point = "work-on"')
# To wait by hand rather than through the lib's to_pick, which ticks while the
# read writes: on a store like this one such a tick can be answered push_owed.
SEEN=
seed_roadmap owedpick
seed_record owedpick "$(record_json roadmap owedpick | jq -c --argjson h "$ROW" '.holdings = [$h]')"
if open_run owedpick && raw && [ "$(state)" = reconcile ]; then
    raw --with-data '{"reconciled":"reported"}'
    read_on
    raw --with-data "$HOLD"
fi
if [ "$(state)" != wait ]; then
    bad "reach wait" "$SEEN $OUT $(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
    echo "pick-facts-owed: $PASS passed, $FAIL failed"
    exit 1
fi
eq "the run stands at wait, owing nothing" null "$(owed)"

echo "== 1. ticks answered push_owed before and during the read =="
STARTED=$(started)
: > "$T/adds"; rm -f "$T/held"; : > "$T/slow"
refuse
raw --with-data "$RESUME"
confirm
eq "1: the resume tick is answered push_owed, its write applied" "3 push_owed applied=true resume_read" "$(answer)"
raw
eq "1: the next tick starts the read" "0 pick_facts running" "$RC $(state) $(action)"
# At its last write the read has no other left that could meet the fault. The
# wait ends well before its limit, which is the read's own, 300 seconds.
for ((n = 0; n < 3000; n++)); do [ ! -f "$T/held" ] || break; sleep 0.1; done
if [ -f "$T/held" ]; then ok "1: the read is held at its last write"; else bad "1: the read is held at its last write" "it wrote: $(joined ' ' < "$T/adds")"; fi
refuse
raw
eq "1: a tick during the read is answered push_owed, its write applied" "3 push_owed applied=true pick_facts" "$(answer)"
eq "1: that write is owed" true "$(owed | jq '. != null')"
raw
eq "1: the one after it changes nothing, the store still refusing" "3 push_owed applied=false" "$(answer | cut -d' ' -f1-3)"
confirm
raw
eq "1: once the store answers, the read is still running" "0 pick_facts running" "$RC $(state) $(action)"
rm -f "$T/slow"
read_on
eq "1: and that read takes the run to pick" pick "$SEEN"
eq "1: it is the one read of this visit, and it didn't fail" "1 0" "$(($(started) - STARTED)) $(failed)"
eq "1: nothing is owed at the end" null "$(owed)"
back 1

echo "== 2. the read's write of coord/pick.json answered push_owed =="
visit coord/pick.json 1
eq "2: koto answered that write push_owed" "3 push_owed applied=true" "$(cat "$T/owed.log")"
eq "2: the read counts as failed, the next tick starts it again, and it reaches pick" "failed running pick" "$SEEN"
eq "2: one failed read" 1 "$(failed)"
eq "2: the facts are written again" "2 OPEN" "$(adds coord/pick.json) $(pr_state)"
eq "2: nothing is owed at the end" null "$(owed)"
back 2

echo "== 3. three reads in a row answered push_owed =="
visit coord/pick.json 3
eq "3: koto answered each push_owed" "3 push_owed applied=true|3 push_owed applied=true|3 push_owed applied=true" "$(joined '|' < "$T/owed.log")"
eq "3: after the third the run goes to pick_unread" "failed running failed running failed running pick_unread" "$SEEN"
eq "3: three failed reads" 3 "$(failed)"
eq "3: nothing is owed at the end" null "$(owed)"
back 3

echo "== 4. a merge told, then the write of coord/pick_slice.json answered push_owed =="
eq "4: no merge is told yet" 0 "$(merged_entries)"
db '.prs[0].state = "MERGED"'
visit coord/pick_slice.json 1
eq "4: koto answered that write push_owed" "3 push_owed applied=true" "$(cat "$T/owed.log")"
eq "4: the refused read had told the merge first" "coord/merged_told.json coord/pick_slice.json" \
    "$(grep -xE 'coord/(merged_told|pick_slice)\.json' "$T/adds" | head -n 2 | joined ' ')"
eq "4: the read starts again and reaches pick" "failed running pick" "$SEEN"
eq "4: with the facts of a complete read" MERGED "$(pr_state)"
eq "4: the merge is told once, in one entry" "1 1 1" "$(merged_entries) $(merged_told) $(adds coord/merged_told.json)"
eq "4: nothing is owed at the end" null "$(owed)"
back 4

echo "== 5. the visit after it =="
visit
eq "5: reaches pick" pick "$SEEN"
eq "5: and doesn't tell the merge again" "1 1 0" "$(merged_entries) $(merged_told) $(adds coord/merged_told.json)"
eq "5: nothing is owed at the end" null "$(owed)"

echo
echo "pick-facts-owed: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
