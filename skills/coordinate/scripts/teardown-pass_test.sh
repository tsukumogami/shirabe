#!/usr/bin/env bash
# teardown-pass_test.sh -- the pass's own checks on the fields it builds
# commands from.
#
# A sealed verdict can't carry a bad instance name: teardown-handoff.sh
# refuses one when it seals (teardown-handoff_test.sh covers that). The
# pass still checks every field it builds a command from, so a verdict that
# somehow carried one would stop there. This feeds such verdicts straight to
# `teardown-pass.sh run` through a stand-in for `teardown-handoff.sh read`,
# and asserts each is refused before any niwa, claude or gh command runs.
#
# It also runs whole passes over a stand-in instance, job and workspace, with
# the real unit-cost.sh and stand-ins for the record scripts it calls, to pin
# the cost capture's place and its guard: the capture's comment POST comes
# before `niwa destroy`; and a crashing capture, a gh that hangs past every
# read's and the post's deadline, a failing post, and a capture hung past the
# pass's own capture deadline each leave the exit code, the last line and
# RESULT as a capturing pass leaves them, add exactly one warning line on
# stderr, and leave no capture process running.
#
# And what the pass archives: the instance's own Claude Code project
# directory and a worktree's (the worker's main transcript, three subagent
# transcripts across the two, and a relocated copy repeating two of the
# worker's message ids) are copied whole into claude-projects/ and listed in
# the README; a sibling instance's directory sharing the name's prefix is not
# archived and is listed `cwd outside the instance`; a symbolic link is
# never followed and is listed; nothing is written to transcript/; a file
# that can't be copied refuses the pass before any destroy; an unreadable
# linked pull request leaves the pass done (credit never gates); and a
# capture whose credit reads hang still ends inside TEARDOWN_CAPTURE_SECS.
#
# And the worker's open questions, through stand-ins for koto's open read and
# its carry: of three the worker raised, the one waiting on another session is
# carried to the coordinator's session (the pass's --session), recorded there,
# the reason naming the retirement, before niwa destroy; the one waiting on a
# person is left there and named in one record entry, before niwa destroy too;
# and the one already waiting on the coordinator is named as needing no carry;
# the pass is done. A pass stopped after that entry and run again adds none. A
# person's question missing from their list refuses with nothing carried, and
# an entry that can't be written, or a record that can't be listed, refuses
# before any destroy. One koto won't carry refuses the pass at `questions`,
# naming it and koto's reason, with no destroy; an open read that fails
# refuses with nothing carried.
#
# And the remove step after niwa destroy took the job itself: a failed
# `claude rm`, whatever it printed (No job matching, No session matching,
# permission denied), for a job with no directory and no row that niwa no
# longer lists ends the pass done, RESULT saying destroy already removed it;
# the same rm while the job's directory, a dangling link in its place or its
# row is still there, or niwa still lists the instance by name or by path, or
# either listing can't be read, ends it incomplete at remove, rm's message
# first in the reason.
#
# And the destroy itself: niwa gets `destroy <name>`, never forced, with
# stdin /dev/null though the pass's own stdin holds a typed confirmation.
# niwa's loss-scan refusal, its running-session refusal, a one-line refusal,
# a 600-character one (capped at 400 with `...`), a refusal with no output,
# and an exit 0 that leaves the instance directory each end the pass
# incomplete at destroy, exit 2, the reason on RESULT's one line, niwa called
# once, no claude rm, the instance listed and on disk and the job kept.
#
# And the retired event, through a stand-in for scripts/emit-event.sh in the
# whole passes' plugin tree: one call, before niwa destroy, naming the topic,
# the session, the verdict's job session, dispatch id and one pull request,
# no outcome word (the pass reads no verdict that carries one), with or
# without a surviving session, and the request a coordinator opened as the archived
# sessions name it, each left out when the pass lacks it; a refused pass
# sends none; and a helper that exits non-zero or is missing leaves the exit
# code, output, stderr and RESULT as they were.
#
# And removed mode's read of the worker, worker-join.sh's: a worker niwa
# lists, a listing that fails, the instance path or an instance directory
# for the topic still on disk, a paired Claude Code job unfinished, and an
# agents read that fails with a paired job each refuse the pass, nothing
# destroyed; gone, off the disk and every paired job finished is done.
#
# And `confirm` over an archive of 3,000 files: it confirms inside its
# archive read's bound, reading sizes with a few wc runs rather than one
# process per file; a file cut short, gone or replaced by a link, a MANIFEST
# cut short or added to after the pass, a missing MANIFEST.sha256, a RESULT
# that isn't done, and either listing still naming the unit are each
# incomplete with the reason; a listing that fails is incomplete with its
# cause; a size read held past its deadline is incomplete at the deadline
# and leaves nothing running. A whole pass writes
# MANIFEST.sha256 with the MANIFEST's digest.
#
# And `check`, confirm's reads for one topic's verdict: it confirms (exit 0)
# a removed verdict whose unit both listings no longer show, with a whole
# archive or with `job -` and none, and an ordinary verdict whose instance and
# job are gone with a whole archive; it doesn't (exit 1, the reason printed)
# for another topic, an ordinary instance niwa still lists, an instance or a
# job still listed at the path, the job still listed, a RESULT that isn't
# done, or a surviving session with no archive; it stores no context key and
# seals nothing; and it takes no --keyseal and needs a dispatch topic.
#
# And build trees in the job's tmp/: a cargo target dir under another name
# (CACHEDIR.TAG) holding a node_modules, a repo's target/ (.rustc_info.json),
# a node_modules holding another, a cargo home (.package-cache) and, with
# tmp/ itself marked as a target dir, a build profile directory at its top
# (.cargo-lock) are left out, each outermost tree listed once in SKIPPED and
# the README with its bytes, a link to one not followed; the scratch beside
# them and the near misses (a target/ with no marker, a CACHEDIR.TAG without
# the signature, a .rustc_info.json without rustc_fingerprint, a marker in
# tmp/ itself) are archived; SKIPPED is in the MANIFEST and confirm passes the archive. A
# tmp/ with no build tree writes no SKIPPED and no README line, archives
# every file in find's order, and confirms.
#
# Usage: bash skills/coordinate/scripts/teardown-pass_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-pass-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */teardown-pass-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# The plugin tree: the pass and its libraries, with a stand-in reader that
# prints whatever verdict the case put in $T/verdict.
S="$T/plugin/skills/coordinate/scripts"
mkdir -p "$S" "$T/bin" "$T/ws/.niwa"
cp "$HERE/teardown-pass.sh" "$HERE/dispatch-common.sh" "$HERE/archive-common.sh" "$HERE/worker-join.sh" "$HERE/state-schema.jq" "$S/"
cat >"$S/teardown-handoff.sh" <<'EOF'
#!/usr/bin/env bash
cat "$VERDICT_FILE"
EOF
# Every tool the pass could run past its checks logs and fails.
for tool in niwa claude gh koto; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\nexit 97\n' "$tool" "$T" >"$T/bin/$tool"
done
chmod +x "$S"/*.sh "$T/bin"/*
: >"$T/ws/.niwa/workspace.toml"
: >"$T/ws/.niwa/instance.json"
# Its own HOME and koto home, inside the scratch directory, so suites run
# side by side share no path.
export VERDICT_FILE="$T/verdict" PATH="$T/bin:$PATH" HOME="$T/home" KOTO_SESSIONS_BASE="$T/koto-home"
mkdir -p "$HOME" "$KOTO_SESSIONS_BASE"

KS=keyseal:7:0000000000000000000000000000000000000000000000000000000000000000
# verdict <name> <path> <job> <session>: a ready verdict with those fields.
verdict() {
    printf 'topic w5\ninstance %s %s\njob %s %s\ntranscript /t/x.jsonl\npr acme/widgets#600 %s\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\ninventory sealed:1:%s\nkeyseal %s\n' \
        "$1" "$2" "$3" "$4" 0123456789012345678901234567890123456789 "${KS#keyseal:7:}" "$KS" >"$VERDICT_FILE"
}
# refused <label> <reason>: the pass refuses the verdict with the reason and runs nothing.
refused() {
    : >"$T/calls"
    out=$(cd "$T/ws" && bash "$S/teardown-pass.sh" run --session s --keyseal "$KS" 2>&1)
    rc=$?
    [ "$rc" = 1 ] && ok "$1: refused" || bad "$1: refused" "exit $rc: $out"
    case "$out" in *"$2"*) ok "$1: says why" ;; *) bad "$1: says why" "$out" ;; esac
    [ -s "$T/calls" ] && bad "$1: no tool runs" "$(cat "$T/calls")" || ok "$1: no tool runs"
}

verdict --workspace /i/w5 4b3597d2 4b3597d2-6184-4a48
refused "an instance name that starts with a dash" "instance name is not a plain name"
verdict '' /i/w5 4b3597d2 4b3597d2-6184-4a48
refused "an empty instance name" "instance name is not a plain name"
verdict 'tsuku w5' /i/w5 4b3597d2 4b3597d2-6184-4a48
refused "a name holding a space, which splits the line into a relative path" "instance path is not absolute"
verdict tsuku+w5 relative/w5 4b3597d2 4b3597d2-6184-4a48
refused "a relative instance path" "instance path is not absolute"
verdict tsuku+w5 /i/w5 ';rm' 4b3597d2-6184-4a48
refused "a job id that isn't one" "job id is not a job id"
verdict tsuku+w5 /i/w5 4b3597d2 'x y'
refused "a session id that isn't one" "session id is not a session id"

# `instance - <path>` stands only beside `removed yes`, and beside it the
# instance name must be `-`. `job -` also stands beside a named instance (a
# worker whose Claude session was removed by hand), but then only --cleanup
# runs it.
verdict - /i/w5 4b3597d2 4b3597d2-6184-4a48
refused "instance - without removed yes" "instance name is not a plain name"
verdict tsuku+w5 /i/w5 4b3597d2 4b3597d2-6184-4a48
sed -i.bak 's/^job .*/job -/' "$VERDICT_FILE"
refused "job - without removed yes, without --cleanup" "a verdict with no job is torn down only with --cleanup"
verdict tsuku+w5 /i/w5 4b3597d2 4b3597d2-6184-4a48
printf 'removed yes\n' >>"$VERDICT_FILE"
refused "removed yes beside a named instance" "must be -"
verdict - relative/w5 4b3597d2 4b3597d2-6184-4a48
printf 'removed yes\n' >>"$VERDICT_FILE"
refused "removed yes with a relative path" "instance path is not absolute"
verdict - /i/w5 ';rm' 4b3597d2-6184-4a48
printf 'removed yes\n' >>"$VERDICT_FILE"
refused "removed yes with a job id that isn't one" "job id is not a job id"

# ---------------------------------------------------------------------------
# Whole passes, and the cost capture inside them.
#
# A second plugin tree with the real pass, its libraries and
# unit-cost.sh; stand-ins for the verdict reader and the record
# scripts the capture calls (run facts, the Holdings row, the entry list and
# the post, which goes through the stand-in gh). niwa, claude and gh log every
# call to one file, so the order of the POST and the destroy can be read.
export ST="$T/st"
mkdir -p "$ST"
P2="$T/plugin2/skills/coordinate/scripts"
B2="$T/bin2"
mkdir -p "$P2" "$B2"
cp "$HERE/teardown-pass.sh" "$HERE/dispatch-common.sh" "$HERE/archive-common.sh" "$HERE/unit-cost.sh" "$HERE/worker-join.sh" "$HERE/state-schema.jq" "$P2/"
cp "$S/teardown-handoff.sh" "$P2/"
cat >"$P2/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = run-facts ] || exit 64
echo '{"scope":"roadmap","name":"x","repo":"acme/widgets","ref":"7"}'
EOF
cat >"$P2/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
echo '{"unit":"Feature 4: The example","worker":"w5"}'
EOF
cat >"$P2/state-entry.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in
    *" --list "*)
        [ -f "$ST/entries-fail" ] && { echo "state-entry: a read failed" >&2; exit 2; }
        if [ -f "$ST/entries.json" ]; then cat "$ST/entries.json"; else echo '[]'; fi
        exit 0 ;;
esac
f=""
while [ $# -gt 0 ]; do [ "$1" = --text-file ] && f=$2; shift; done
case "$(head -n 1 "$f")" in
    "Open question "*|"Answered question "*)
        echo "entry $(head -n 1 "$f")" >>"$ST/log"
        [ -f "$ST/entry-fails" ] && { echo "state-entry: the write failed" >&2; exit 11; }
        { [ -f "$ST/entries.json" ] && cat "$ST/entries.json" || echo '[]'; } | jq -c --rawfile t "$f" '. + [{id: (length + 1), kind: "entry", text: ($t | rtrimstr("\n"))}]' >"$ST/entries.tmp" \
            && mv "$ST/entries.tmp" "$ST/entries.json"
        exit ;;
esac
cp "$f" "$ST/posted.txt"
gh api --method POST repos/acme/widgets/issues/7/comments --input "$f" --jq .html_url
EOF
cp "$P2/unit-cost.sh" "$T/unit-cost.real"
# A gh that hangs: it records its pid and becomes a sleep, so a deadline that
# stops it leaves nothing behind and a test can ask whether it is gone.
cat >"$B2/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >>"$ST/log"
hang() { [ -f "$ST/hang" ] || return 0; echo $$ >>"$ST/pids"; exec sleep 30; }
case "$*" in
    "pr view 600 --repo acme/widgets --json state,mergeCommit")
        echo '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"}}' ;;
    "api repos/acme/widgets/issues/comments/1") echo '{"body":"handed off"}' ;;
    "pr view 600 --repo acme/widgets --json mergedAt,headRefName") hang; echo '{"mergedAt":"2026-10-01T11:30:00Z","headRefName":"feat/w5"}' ;;
    "api --method GET repos/acme/widgets/pulls/600/commits --paginate") echo '[{"sha":"0123456789012345678901234567890123456789"}]' ;;
    "api --method GET repos/acme/widgets/actions/runs?head_sha=0123456789012345678901234567890123456789&per_page=100&page=1")
        echo '{"total_count":1,"workflow_runs":[{"id":7,"head_sha":"0123456789012345678901234567890123456789","run_attempt":1,"status":"completed","conclusion":"success","updated_at":"2026-10-01T11:00:00Z"}]}' ;;
    "api --method GET repos/acme/widgets --jq .private") echo false ;;
    # A branch read for a unit that ended with no pull request (shirabe#1075):
    # $ST/branch says `absent` or how far the branch runs ahead.
    "api repos/acme/widgets/git/ref/heads/feat/w5 --jq .ref")
        [ "$(cat "$ST/branch" 2>/dev/null)" = absent ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        echo refs/heads/feat/w5 ;;
    "api repos/acme/widgets --jq .default_branch") echo main ;;
    "api repos/acme/widgets/compare/main...feat/w5 --jq .ahead_by") cat "$ST/branch" ;;
    "pr view 601 --repo acme/widgets --json state,createdAt,mergedAt,mergeCommit,headRefName,baseRefName,headRepositoryOwner")
        hang; echo "HTTP 502" >&2; exit 1 ;;
    "pr view 6"[0-9][0-9]" --repo acme/widgets --json state,createdAt,mergedAt,mergeCommit,headRefName,baseRefName,headRepositoryOwner")
        hang
        [ -f "$ST/slow" ] && { echo $$ >>"$ST/pids"; exec sleep 30; }
        echo '{"state":"MERGED","createdAt":"2026-10-01T10:00:00Z","mergedAt":"2026-10-01T10:30:00Z","mergeCommit":{"oid":"0123456789012345678901234567890123456789"},"headRefName":"feat/w5-b","baseRefName":"main","headRepositoryOwner":{"login":"acme"}}' ;;
    "api --method POST "*)
        hang
        [ -f "$ST/post-fails" ] && { echo "HTTP 502" >&2; exit 1; }
        echo "https://github.com/acme/widgets/issues/7#issuecomment-5" ;;
    *) echo "gh stand-in: unexpected $*" >&2; exit 9 ;;
esac
EOF
cat >"$B2/niwa" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    list) [ -f "$ST/list-fails" ] && { echo "niwa stand-in: list failed" >&2; exit 1; }
          cat "$ST/niwa.json" ;;
    destroy)
        echo "niwa $*" >>"$ST/log"
        # Its argv, and whether its stdin is /dev/null, one pair per call.
        { printf '%s\n' "$*"; if [ /dev/fd/0 -ef /dev/null ]; then echo stdin=devnull; else echo stdin=other; fi; } >>"$ST/destroy.calls"
        # $ST/destroy-mode makes it refuse as unforced niwa does, removing
        # nothing: its loss scan, its running-session check, a one-line
        # refusal, a 600-character one, a refusal with no output, or an exit
        # 0 that leaves the instance directory where it was.
        case "$(cat "$ST/destroy-mode" 2>/dev/null)" in
            scan)
                echo
                echo "  acme-widgets: 1 stash (stash@{0}: WIP on feat/w5)" >&2
                echo 'Type "tsuku+w5" to confirm deletion (or Ctrl-C to abort):' >&2
                echo "Error: tsuku+w5 holds work that would be lost; nothing was destroyed" >&2
                exit 1 ;;
            session)
                echo "niwa: tsuku+w5 is still needed:" >&2
                echo "  - session demo-running-session is running" >&2
                echo "1 instance kept; nothing was destroyed"
                exit 1 ;;
            short) echo "Error: tsuku+w5 is locked by another niwa command" >&2; exit 1 ;;
            long) printf '%0600d\n' 0 | tr 0 x >&2; exit 1 ;;
            silent) exit 3 ;;
            stays) exit 0 ;;
        esac
        echo '[]' >"$ST/niwa.json"
        rm -rf "$IP"
        # niwa 0.34.1 on: destroy removes the instance's owning job too, its
        # directory and its row; a case can leave the row behind.
        [ -f "$ST/destroy-takes-job" ] && [ ! -f "$ST/dir-stays" ] && rm -rf "$HOME/.claude/jobs/$JID"
        [ -f "$ST/destroy-takes-job" ] && [ ! -f "$ST/row-stays" ] && echo '[]' >"$ST/agents.json"
        # Or leave a dangling link where the job's directory was.
        [ -f "$ST/dir-dangles" ] && ln -s "$ST/no-such-job" "$HOME/.claude/jobs/$JID"
        # And a case can have the instance outlive its destroy: the
        # listing it saved there is put back.
        [ -f "$ST/instance-stays" ] && cp "$ST/instance-stays" "$ST/niwa.json"
        # Or have a listing fail to be read from here on.
        [ -f "$ST/list-fails-after" ] && : >"$ST/list-fails"
        [ -f "$ST/agents-fails-after" ] && : >"$ST/agents-fails"
        : ;;
    *) exit 64 ;;
esac
EOF
cat >"$B2/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    agents) [ -f "$ST/agents-fails" ] && { echo "claude stand-in: agents failed" >&2; exit 1; }
            cat "$ST/agents.json" ;;
    rm)
        echo "claude $*" >>"$ST/log"
        [ -f "$ST/rm-says" ] && { cat "$ST/rm-says" >&2; exit 1; }
        echo '[]' >"$ST/agents.json" ;;
    *) exit 64 ;;
esac
EOF
# koto answers the question step's open reads: `open --at s` with every
# person's question from all the $ST/open.*.json, as koto lists them at the
# session that dispatched the runs, and `open --at` any other session with
# $ST/open.<session>.json when a case wrote one, else no open question. A
# session's listing of its decisions is $ST/listing.<session>.json when a case
# wrote one, else empty. It reads every session's origin as
# dispatched by the workflow session s, lists for a person the questions
# waiting on them in every $ST/open.*.json (none when $ST/not-listed exists),
# and carries a question unless $ST/carry-refused names its decision id (the
# last argument), which it refuses as outside the raiser's tree, exit 2,
# writing nothing. A session raised what $ST/raised.<session>.json says, else
# nothing. A question's history is $ST/history.<decision id>.json when a case
# wrote one, else the holder its open read gives and no entries, carried or
# not; a carry puts $ST/carried.<decision id>.json in its place when a case
# wrote that. Anything else fails as before.
cat >"$B2/koto" <<'EOF'
#!/usr/bin/env bash
echo "koto $*" >>"$ST/log"
case "$1 $2 $3" in
    "decisions open --at")
        [ -f "$ST/open-fails" ] && { echo '{"error":{"code":"read_deadline"}}'; exit 4; }
        if [ "$4" = s ]; then cat "$ST"/open.*.json 2>/dev/null | jq -sc '{at: "s", v: 1, questions: [.[].questions[] | select(.addressee.kind == "person")]}'
        elif [ -f "$ST/open.$4.json" ]; then cat "$ST/open.$4.json"; else echo '{"at":"'"$4"'","questions":[],"v":1}'; fi ;;
    "decisions open --person="*)
        cat "$ST"/open.*.json | jq -sc --arg p "${3#--person=}" --arg none "$([ -f "$ST/not-listed" ] && echo 1)" '{person: $p, v: 1,
            questions: (if $none == "1" then [] else [.[].questions[] | select(.addressee.kind == "person" and .addressee.handle == $p)] end)}' ;;
    "decisions raised "*)
        if [ -f "$ST/raised.$3.json" ]; then cat "$ST/raised.$3.json"; else echo '{"session":"'"$3"'","needs":[],"v":1}'; fi ;;
    "decisions history "*)
        if [ -f "$ST/history.${3##*/}.json" ]; then cat "$ST/history.${3##*/}.json"
        else cat "$ST"/open.*.json | jq -sce --arg q "$3" '[.[].questions[] | select(.identity == $q)][0] | {open: true, addressee, entries: []}'; fi ;;
    "decisions list "*)
        if [ -f "$ST/listing.$3.json" ]; then cat "$ST/listing.$3.json"; else echo '{"v":1,"session":"'"$3"'","decisions":[]}'; fi ;;
    "session origin --")
        echo '{"session":"'"$4"'","via":null,"origin":{"state":"dispatched","dispatcher":"s","dispatcher_kind":"workflow"}}' ;;
    "decisions carry --in")
        for last in "$@"; do :; done
        if [ -f "$ST/carry-refused" ] && grep -qxF -- "$last" "$ST/carry-refused"; then
            echo '{"code":"recipient_outside_tree","command":"decisions carry","error":"outside the fleet tree; nothing was written"}'; exit 2
        fi
        [ ! -f "$ST/carried.$last.json" ] || cp "$ST/carried.$last.json" "$ST/history.$last.json"
        echo '{"counts":true,"id":"000000000001","session":"s","status":"in-effect","v":1}' ;;
    *) exit 97 ;;
esac
EOF
cp "$HERE/teardown-questions.sh" "$P2/"
chmod +x "$P2"/*.sh "$B2"/*
# The event helper's stand-in, where the repository keeps it relative to the
# pass: each call's arguments, one per line and then `--`, appended to
# $ST/emit.calls, and one line in $ST/log so its place beside the destroy can
# be read; it prints on both streams and exits with $ST/emit.rc (0 without
# it), all of which the pass must ignore.
mkdir -p "$T/plugin2/scripts"
cat >"$T/plugin2/scripts/emit-event.sh" <<'EOF'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo --; } >>"$ST/emit.calls"
echo "emit-event $*" >>"$ST/log"
echo "emit-event stand-in: stdout"
echo "emit-event stand-in: stderr" >&2
exit "$(cat "$ST/emit.rc" 2>/dev/null || echo 0)"
EOF

# Exported: the niwa stand-in's destroy removes the instance directory
# and this job's directory.
export IP="$T/inst/w5"
export JID=4b3597d2
SID=$JID-6184-4a48
# Claude Code's project directories: the instance's own (ENC), a worktree's
# under it, and a sibling instance's whose name extends this one's.
ENC=$(printf '%s' "$IP" | sed 's/[^A-Za-z0-9]/-/g')
PJ="$HOME/.claude/projects"
TR="$PJ/$ENC/$SID.jsonl"
COPY=$JID-aaaa-bbbb
export TEARDOWN_CLAUDE_HOME="$HOME/.claude" TEARDOWN_KOTO_SESSIONS="$T/ksess" TEARDOWN_ARCHIVE_DIR="$T/archive" \
    KOTO_REQUESTS="$T/requests" UNIT_COST_FETCH_SECS=1 UNIT_COST_LIST_SECS=2 UNIT_COST_POST_SECS=2
# msg <id> <output tokens> <cwd>: one assistant line.
msg() { printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:00:30.000Z","message":{"id":"%s","usage":{"input_tokens":1,"output_tokens":%s}}}\n' "$3" "$1" "$2"; }
# setup_run: a fresh instance, job, transcripts, worker session and request,
# both listings, an empty log, and the real unit-cost.sh. The worker's
# transcript links pull request 601 (unreadable) and 602 (created at 10:00,
# linked 20 seconds later: credited).
setup_run() {
    rm -rf "$T/archive" "$T/ksess" "$T/requests" "$TEARDOWN_CLAUDE_HOME" "$IP" "$ST" "$T/outside"
    mkdir -p "$ST" "$IP" "$PJ/$ENC/$SID/subagents" "$PJ/$ENC-wt/$SID/subagents" "$PJ/$ENC-2" "$T/outside" \
        "$TEARDOWN_CLAUDE_HOME/jobs/$JID" "$T/ksess/issue_7" "$T/requests/r_w5"
    : >"$ST/log"
    : >"$ST/pids"
    { msg m1 7 "$IP"; msg m2 3 "$IP"
      printf '{"type":"pr-link","prNumber":601,"prRepository":"acme/widgets","timestamp":"2026-10-01T10:00:20.000Z"}\n'
      printf '{"type":"pr-link","prNumber":602,"prRepository":"acme/widgets","timestamp":"2026-10-01T10:00:20.000Z"}\n'; } >"$TR"
    msg s1 1 "$IP" >"$PJ/$ENC/$SID/subagents/agent-1.jsonl"
    msg s2 2 "$IP/wt" >"$PJ/$ENC-wt/$SID/subagents/agent-2.jsonl"
    msg s3 4 "$IP/wt" >"$PJ/$ENC-wt/$SID/subagents/agent-3.jsonl"
    { msg m1 7 "$IP"; msg m2 3 "$IP"; msg r1 5 "$IP/wt"; } >"$PJ/$ENC-wt/$COPY.jsonl"
    msg x1 900 "$IP-2" >"$PJ/$ENC-2/$JID-cccc-dddd.jsonl"
    msg far 800 "$IP" >"$T/outside/far.jsonl"
    ln -s "$T/outside/far.jsonl" "$PJ/$ENC/linked.jsonl"
    printf '{"state":"done","createdAt":"2026-10-01T09:00:00.000Z","sessionId":"%s"}\n' "$SID" >"$TEARDOWN_CLAUDE_HOME/jobs/$JID/state.json"
    jq -nc --arg e "$IP" '{schema_version: 1, workflow: "issue_7", template_name: "work-on", template_source_file: "work-on.md", execution_dir: $e}' \
        >"$T/ksess/issue_7/koto-issue_7.state.jsonl"
    printf '{"seq":1,"timestamp":"2026-10-01T09:00:01.000Z","type":"evidence_submitted","payload":{"state":"entry","fields":{"mode":"issue_backed"}}}\n' \
        >>"$T/ksess/issue_7/koto-issue_7.state.jsonl"
    printf 'request_id = "r_w5"\n' >"$T/ksess/issue_7/request-leg.toml"
    printf '{"created_at":"2026-10-01T08:59:00.000Z","requested_by":"coordinator"}\n' >"$T/requests/r_w5/request.jsonl"
    jq -nc --arg p "$IP" '[{name: "tsuku+w5", path: $p}]' >"$ST/niwa.json"
    jq -nc --arg p "$IP" --arg s "$SID" '[{id: "4b3597d2", cwd: $p, sessionId: $s, state: "done"}]' >"$ST/agents.json"
    printf 'topic w5\ninstance tsuku+w5 %s\njob 4b3597d2 %s\ntranscript %s\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nkeyseal %s\n' \
        "$IP" "$SID" "$TR" "$KS" >"$VERDICT_FILE"
    cp "$T/unit-cost.real" "$P2/unit-cost.sh"
}
# run_pass: one pass; RC, OUT (stdout), ERR (stderr), LAST, ARCHD, RES.
# Its stdin holds a typed confirmation, so a niwa that read the pass's stdin
# would take it; the pass must give niwa /dev/null instead.
run_pass() {
    OUT=$(printf 'tsuku+w5\n' | (cd "$T/ws" && PATH="$B2:$PATH" bash "$P2/teardown-pass.sh" run --session s --keyseal "$KS" 2>"$ST/err"))
    RC=$?
    ERR=$(cat "$ST/err")
    LAST=$(printf '%s\n' "$OUT" | tail -n 1)
    ARCHD=$(ls -d "$T/archive"/w5-4b3597d2 2>/dev/null | head -n 1)
    RES=$(cut -d' ' -f1 "$ARCHD/RESULT" 2>/dev/null)
}
line_of() { grep -n -- "$1" "$ST/log" | head -n 1 | cut -d: -f1; }
# unchanged <label>: the pass ended as a capturing pass ends, with one warning.
unchanged() {
    [ "$RC" = 0 ] && ok "$1: exit 0" || bad "$1: exit 0" "exit $RC: $OUT $ERR"
    [ "$LAST" = "$BASE_LAST" ] && ok "$1: the same last line" || bad "$1: the same last line" "[$LAST] vs [$BASE_LAST]"
    [ "$RES" = "done" ] && ok "$1: RESULT says done" || bad "$1: RESULT says done" "$RES"
    [ -n "$(line_of 'niwa destroy')" ] && ok "$1: the instance is destroyed" || bad "$1: the instance is destroyed" "$(cat "$ST/log")"
    n=$(printf '%s\n' "$ERR" | grep -c .)
    w=$(printf '%s\n' "$ERR" | grep -c '^teardown-pass: capture: no cost entry (status [0-9]*): ')
    [ "$n" = 1 ] && [ "$w" = 1 ] && ok "$1: exactly one warning line" || bad "$1: exactly one warning line" "$ERR"
    # A TERM is delivered, not awaited: give a stopped process a moment to go.
    tries=0
    while :; do
        left=""
        for p in $(cat "$ST/pids"); do kill -0 "$p" 2>/dev/null && left="$left $p"; done
        [ -z "$left" ] || [ "$tries" -ge 20 ] && break
        tries=$((tries + 1))
        sleep 0.1
    done
    if [ -z "$left" ]; then
        ok "$1: no capture process left running"
    else
        bad "$1: no capture process left running" "$left"
        for p in $left; do kill "$p" 2>/dev/null; done
    fi
}

echo "== a pass with the cost capture =="
setup_run
run_pass
BASE_LAST="teardown-pass: done $ARCHD"
[ "$RC" = 0 ] && [ "$LAST" = "$BASE_LAST" ] && [ "$RES" = "done" ] && ok "the pass is done" || bad "the pass is done" "exit $RC: $OUT $ERR"
[ -z "$ERR" ] && ok "a capture that posts prints no warning" || bad "a capture that posts prints no warning" "$ERR"
POST=$(line_of 'gh api --method POST repos/acme/widgets/issues/7/comments')
DESTROY=$(line_of 'niwa destroy tsuku+w5')
[ -n "$POST" ] && [ -n "$DESTROY" ] && [ "$POST" -lt "$DESTROY" ] && ok "the comment POST comes before niwa destroy" \
    || bad "the comment POST comes before niwa destroy" "$(cat "$ST/log")"
eq_() { [ "$2" = "$3" ] && ok "$1" || bad "$1" "want [$2], got [$3]"; }
eq_ "niwa destroy gets the name alone and stdin /dev/null, though the pass's stdin holds a typed confirmation" \
    "destroy tsuku+w5|stdin=devnull" "$(tr '\n' '|' <"$ST/destroy.calls" 2>&1 | sed 's/|$//')"
[ ! -e "$IP" ] && ok "  ... and the instance directory is gone" || bad "  ... and the instance directory is gone" "$IP"
eq_ "the archive keeps unit-cost.json, keyed by its name" "unit-cost/1 ${ARCHD##*/} issue" \
    "$(jq -r '"\(.schema) \(.key) \(.plan_shape.value)"' "$ARCHD/unit-cost.json" 2>&1)"
grep -qxF '`unit-cost.json`, when present, is the cost capture'"'"'s derived summary and is not in the MANIFEST.' "$ARCHD/README.md" \
    && ok "the README says what unit-cost.json is" || bad "the README says what unit-cost.json is" "$(cat "$ARCHD/README.md")"
grep -q 'unit-cost.json' "$ARCHD/MANIFEST" && bad "unit-cost.json is not in the MANIFEST" || ok "unit-cost.json is not in the MANIFEST"
eq_ "MANIFEST.sha256 records the MANIFEST's digest" "$(sha256 <"$ARCHD/MANIFEST")  MANIFEST" "$(cat "$ARCHD/MANIFEST.sha256" 2>&1)"
grep -q '^`MANIFEST.sha256` holds the MANIFEST' "$ARCHD/README.md" \
    && ok "the README says what MANIFEST.sha256 is" || bad "the README says what MANIFEST.sha256 is" "$(cat "$ARCHD/README.md")"
eq_ "the posted text opens with the summary line" "Cost of w5 (${ARCHD##*/}): 1 sessions, 17 output tokens, dispatch to merge 151.0 min." \
    "$(head -n 1 "$ST/posted.txt")"
for f in "$ENC/$SID.jsonl" "$ENC/$SID/subagents/agent-1.jsonl" "$ENC-wt/$SID/subagents/agent-2.jsonl" "$ENC-wt/$SID/subagents/agent-3.jsonl" "$ENC-wt/$COPY.jsonl"; do
    [ -f "$ARCHD/claude-projects/$f" ] && ok "archived: claude-projects/$f" || bad "archived: claude-projects/$f" "$(cd "$ARCHD" && find . | sort)"
done
grep -q " claude-projects/$ENC-wt/$COPY.jsonl\$" "$ARCHD/MANIFEST" && ok "  ... each in the MANIFEST" || bad "  ... each in the MANIFEST" "$(cat "$ARCHD/MANIFEST")"
[ -e "$ARCHD/claude-projects/$ENC-2" ] && bad "a sibling instance's directory sharing the name's prefix is not archived" || ok "a sibling instance's directory sharing the name's prefix is not archived"
[ -e "$ARCHD/claude-projects/$ENC/linked.jsonl" ] && bad "a symbolic link is never followed or copied" || ok "a symbolic link is never followed or copied"
[ -e "$ARCHD/transcript" ] && bad "nothing is written to transcript/" || ok "nothing is written to transcript/"
eq_ "the README lists the directories taken and skipped, and the link" \
    "- Project directory taken: $ENC|- Project directory taken: $ENC-wt|- Project directory skipped (cwd outside the instance): $ENC-2|- Symbolic link skipped: claude-projects/$ENC/linked.jsonl" \
    "$(grep -e '^- Project directory' -e '^- Symbolic link' "$ARCHD/README.md" | tr '\n' '|' | sed 's/|$//')"
eq_ "only the user can read what the pass wrote" "drwx------|drwx------" \
    "$(ls -ld "$ARCHD/claude-projects" | cut -c1-10)|$(ls -ld "$ARCHD/claude-projects/$ENC-wt/$SID" | cut -c1-10)"
eq_ "the worker row: its transcript and three subagents in two directories; nested only the copy's own message" "5 17|1 5" \
    "$(jq -r '"\(.tokens.worker.messages) \(.tokens.worker.output)|\(.tokens.nested.messages) \(.tokens.nested.output)"' "$ARCHD/unit-cost.json" 2>&1)"
eq_ "an unreadable linked pull request is left out and the pass is done: credit never gates" "acme/widgets#600 holding|acme/widgets#602 session|read failed|0 done" \
    "$(jq -r '"\([.pulls[] | "\(.repo)#\(.number) \(.via)"] | join("|"))|\([.missing[] | select(.figure == "pulls") | .reason] | join(","))"' "$ARCHD/unit-cost.json" 2>&1)|$RC $RES"
eq_ "  ... green read from the run on the pull request's head, the pull request named" "121 measured|acme/widgets#600" \
    "$(jq -r '"\(.figures.dispatch_to_green_min.value) \(.figures.dispatch_to_green_min.state)|\(.pulls[0].repo)#\(.pulls[0].number)"' "$ARCHD/unit-cost.json" 2>&1)"

echo "== the retired event =="
emits() { cat "$ST/emit.calls" 2>/dev/null; }
# setup_run's archived session names its request with no leg, made by a
# requester that isn't a coordinator run, so the capture's rule finds none;
# coord_request makes it one a coordinator opened.
coord_request() {
    printf 'request_id = "r_w5"\nleg_name = "work-on"\n' >"$T/ksess/issue_7/request-leg.toml"
    printf '{"created_at":"2026-10-01T08:59:00.000Z","requested_by":"coordinate-roadmap-x-20261001T085800Z","coordinator_of_record":"coordinate-w5"}\n' \
        >"$T/requests/r_w5/request.jsonl"
}
# removed_verdict [job-line]: the verdict of a unit torn down outside the
# pass, its instance and job gone from both listings.
removed_verdict() {
    rm -rf "$IP"
    echo '[]' >"$ST/niwa.json"
    echo '[]' >"$ST/agents.json"
    printf 'topic w5\ninstance - %s\n%s\n%s\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nremoved yes\nkeyseal %s\n' \
        "$IP" "${1:-job 4b3597d2 $SID}" "$([ -n "${1:-}" ] || printf 'transcript %s' "$TR")" "$KS" | grep . >"$VERDICT_FILE"
}
setup_run
coord_request
printf 'dispatch disp.w5.0001\n' >>"$VERDICT_FILE"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "retired: the pass is done" || bad "retired: the pass is done" "exit $RC: $OUT $ERR"
eq_ "retired: one event, every field the pass has, the koto dir the workspace root" \
    "$(printf '%s\n' event --scope unit-cost --kind retired --koto-dir "$T/ws" unit.topic=w5 unit.request=r_w5 unit.koto_session=s \
        "unit.worker_session=$SID" unit.worker_dispatch=disp.w5.0001 \
        unit.pr=github.com/acme/widgets#600 --)" \
    "$(emits)"
SENT=$(line_of 'emit-event event --scope unit-cost --kind retired')
DESTROY=$(line_of 'niwa destroy tsuku+w5')
[ -n "$SENT" ] && [ -n "$DESTROY" ] && [ "$SENT" -lt "$DESTROY" ] && ok "  ... sent before niwa destroy" \
    || bad "  ... sent before niwa destroy" "$(cat "$ST/log")"
setup_run
run_pass
eq_ "retired: no coordinator request in the archive and no dispatch id, so neither is sent" \
    "$(printf '%s\n' event --scope unit-cost --kind retired --koto-dir "$T/ws" unit.topic=w5 unit.koto_session=s \
        "unit.worker_session=$SID" unit.pr=github.com/acme/widgets#600 --)" \
    "$(emits)"
setup_run
coord_request
removed_verdict
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ -z "$(line_of 'niwa destroy')" ] && ok "retired, removed mode: the pass is done, nothing destroyed" \
    || bad "retired, removed mode: the pass is done, nothing destroyed" "exit $RC: $OUT $ERR"
eq_ "  ... removed mode sends no outcome" \
    "$(printf '%s\n' event --scope unit-cost --kind retired --koto-dir "$T/ws" unit.topic=w5 unit.request=r_w5 unit.koto_session=s \
        "unit.worker_session=$SID" unit.pr=github.com/acme/widgets#600 --)" \
    "$(emits)"
setup_run
removed_verdict 'job -'
run_pass
[ "$RC" = 0 ] && [ "$LAST" = "teardown-pass: done: the unit was removed outside the pass and no Claude Code session of it survives; nothing archived" ] \
    && ok "retired, no session survived: the pass is done, nothing archived" || bad "retired, no session survived: the pass is done, nothing archived" "exit $RC: $OUT $ERR"
eq_ "  ... still retired, with no archive to name a request and no session" \
    "$(printf '%s\n' event --scope unit-cost --kind retired --koto-dir "$T/ws" unit.topic=w5 unit.koto_session=s \
        unit.pr=github.com/acme/widgets#600 --)" \
    "$(emits)"
setup_run
(cd "$T/ws" && PATH="$B2:$PATH" bash "$P2/teardown-pass.sh" run --session s --keyseal "keyseal:8:${KS#keyseal:7:}" >/dev/null 2>&1)
eq_ "a refused pass sends nothing" "1|" "$?|$(emits)"
# A helper that exits non-zero, and one that is missing, leave the pass's exit
# code, output, stderr and RESULT as a helper that works leaves them.
setup_run
coord_request
run_pass
WANT="$RC|$OUT|$ERR|$RES"
setup_run
coord_request
echo 3 >"$ST/emit.rc"
run_pass
eq_ "a helper that exits 3: the same exit, output, stderr and RESULT" "$WANT" "$RC|$OUT|$ERR|$RES"
eq_ "  ... and it was called" 1 "$(grep -c '^retired$' "$ST/emit.calls" 2>/dev/null)"
setup_run
coord_request
mv "$T/plugin2/scripts/emit-event.sh" "$T/emit-event.aside"
run_pass
mv "$T/emit-event.aside" "$T/plugin2/scripts/emit-event.sh"
eq_ "a missing helper: the same exit, output, stderr and RESULT" "$WANT" "$RC|$OUT|$ERR|$RES"

echo "== a job that runs from a directory inside the instance (shirabe#1243) =="
setup_run
jq -c --arg c "$IP/wt" '[.[] | .cwd = $c]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "a sealed job whose cwd is a worktree under the instance: the pass is done" \
    || bad "a sealed job whose cwd is a worktree under the instance: the pass is done" "exit $RC: $OUT $ERR"
setup_run
jq -c --arg c "$IP-2" '[.[] | .cwd = $c]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
run_pass
[ "$RC" = 1 ] && [ "$LAST" = "teardown-pass: refused: job 4b3597d2 is no longer the job of $IP with session $SID" ] \
    && ok "a job whose cwd moved to a sibling sharing the path as a prefix: refused" \
    || bad "a job whose cwd moved to a sibling sharing the path as a prefix: refused" "exit $RC: $LAST"
setup_run
removed_verdict
jq -nc --arg c "$IP/wt" '[{id: "77aa77aa", cwd: $c}]' >"$ST/agents.json"
run_pass
[ "$RC" = 1 ] && [ "$LAST" = "teardown-pass: refused: claude agents lists a job for $IP" ] \
    && ok "removed mode, a job still listed under the instance path: refused" \
    || bad "removed mode, a job still listed under the instance path: refused" "exit $RC: $LAST"

echo "== removed mode reads the worker as worker-join.sh does =="
# rrefused <label> <reason>: the removed pass refuses, exit 1, nothing destroyed.
rrefused() {
    run_pass
    [ "$RC" = 1 ] && [ "$LAST" = "teardown-pass: refused: $2" ] && [ -z "$(line_of 'niwa destroy')" ] \
        && ok "removed mode, $1: refused" || bad "removed mode, $1: refused" "exit $RC: $LAST"
}
PJOB="$TEARDOWN_CLAUDE_HOME/jobs/""77aa77aa"
# pjob <state>: a Claude Code job named for the worker's session, in <state>.
pjob() {
    mkdir -p "$PJOB"
    printf '{"state":"%s","name":"w5-1a2b3c4d","sessionId":"77aa77aa-''0000-4000-8000-000000000000"}\n' "$1" >"$PJOB/state.json"
}
setup_run
removed_verdict
echo '[{"name":"ws+w5-''1a2b3c4d","path":"/elsewhere","session_name":"w5-1a2b3c4d"}]' >"$ST/niwa.json"
rrefused "the worker reads live" "niwa lists an instance for w5 (session w5-1a2b3c4d, instance ws+w5-""1a2b3c4d)"
setup_run
removed_verdict
: >"$ST/list-fails"
rrefused "the worker reads unknown (the listing fails)" "whether the worker of w5 is gone can't be told from niwa's listing (listing-failed)"
setup_run
removed_verdict
mkdir -p "$IP"
rrefused "gone, but the instance path is still a directory" "niwa lists no instance for w5, but $IP is still on disk"
setup_run
removed_verdict
mkdir -p "$T/ws/ws+w5-""1a2b3c4d"
rrefused "gone, but an instance directory for the topic is still on disk" "niwa lists no instance for w5, but its instance directory $T/ws/ws+w5-""1a2b3c4d is still on disk"
rm -rf "$T/ws/ws+w5-""1a2b3c4d"
setup_run
removed_verdict
pjob working
rrefused "gone, but a paired job is unfinished" "a Claude Code job of w5's worker is still running on this host"
setup_run
removed_verdict
pjob done
: >"$ST/agents-fails"
rrefused "gone, but the agents read fails with a paired job" "the Claude Code jobs of w5's worker could not be read"
setup_run
removed_verdict
pjob done
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ -z "$(line_of 'niwa destroy')" ] \
    && ok "removed mode, gone, off the disk, every paired job finished: the pass is done" \
    || bad "removed mode, gone, off the disk, every paired job finished: the pass is done" "exit $RC: $OUT $ERR"

echo "== a pass stopped just before niwa destroy and run again =="
# Everything before the destroy is done (the archive, the capture) and nothing
# is removed; the second pass finishes the removal, with one destroy in all.
. "$HERE/testdata/test_cut.sh"
setup_run
cd "$T/ws" || exit 1
PATH="$B2:$PATH" cut_run before 'niwa destroy *' bash "$P2/teardown-pass.sh" run --session s --keyseal "$KS"
cd "$HERE" || exit 1
cut_hit && [ -e "$IP" ] && [ ! -e "$ST/destroy.calls" ] && ok "the pass is stopped before niwa destroy, the instance still there" \
    || bad "the pass is stopped before niwa destroy, the instance still there" "$(cat "$T/cut/out" "$T/cut/err")"
run_pass
[ "$RC" = 0 ] && [ "$LAST" = "teardown-pass: done $ARCHD" ] && [ "$RES" = "done" ] && ok "  ... run again, the pass is done" \
    || bad "  ... run again, the pass is done" "exit $RC: $OUT $ERR"
eq_ "  ... and niwa destroy was called once over both passes" "destroy tsuku+w5|stdin=devnull" "$(tr '\n' '|' <"$ST/destroy.calls" 2>&1 | sed 's/|$//')"
[ ! -e "$IP" ] && ok "  ... and the instance directory is gone" || bad "  ... and the instance directory is gone" "$IP"

echo "== a job niwa destroy already removed =="
setup_run
: >"$ST/destroy-takes-job"
printf "No job matching '%s'\n" "$JID" >"$ST/rm-says"
run_pass
[ "$RC" = 0 ] && [ "$LAST" = "teardown-pass: done $ARCHD" ] && [ "$RES" = "done" ] && ok "rm finds no job after destroy took it: the pass is done" \
    || bad "rm finds no job after destroy took it: the pass is done" "exit $RC: $OUT $ERR"
[ -n "$(line_of "claude rm $JID")" ] && ok "  ... rm did run" || bad "  ... rm did run" "$(cat "$ST/log")"
case "$(cat "$ARCHD/RESULT" 2>&1)" in
    "done "*" (remove: job $JID was already removed by niwa destroy)") ok "  ... RESULT says the remove step was already done by destroy" ;;
    *) bad "  ... RESULT says the remove step was already done by destroy" "$(cat "$ARCHD/RESULT" 2>&1)" ;;
esac
# shirabe#2451: the harness now words it No session matching. The pass reads
# the listings, never rm's wording, so this ends done too.
setup_run
: >"$ST/destroy-takes-job"
printf "No session matching '%s'\n" "$JID" >"$ST/rm-says"
run_pass
[ "$RC" = 0 ] && [ "$LAST" = "teardown-pass: done $ARCHD" ] && [ "$RES" = "done" ] \
    && ok "rm says No session matching after destroy took the job: the pass is done" \
    || bad "rm says No session matching after destroy took the job: the pass is done" "exit $RC: $LAST"
case "$(cat "$ARCHD/RESULT" 2>&1)" in
    "done "*" (remove: job $JID was already removed by niwa destroy)") ok "  ... RESULT says the remove step was already done by destroy" ;;
    *) bad "  ... RESULT says the remove step was already done by destroy" "$(cat "$ARCHD/RESULT" 2>&1)" ;;
esac
# rm_fails <label> <reason>: rm failed and the job isn't gone everywhere it
# is read, or a listing can't be read: the pass stays incomplete, rm's
# message first in the reason, whatever rm said.
rm_fails() {
    run_pass
    [ "$RC" = 2 ] && ok "$1: incomplete, exit 2" || bad "$1: incomplete, exit 2" "exit $RC: $OUT $ERR"
    case "$LAST" in "teardown-pass: incomplete at remove: claude rm failed: "*"$2") ok "  ... at remove, naming why" ;; *) bad "  ... at remove, naming why" "$LAST" ;; esac
    case "$(cat "$ARCHD/RESULT" 2>&1)" in "incomplete at remove: "*) ok "  ... RESULT says incomplete" ;; *) bad "  ... RESULT says incomplete" "$(cat "$ARCHD/RESULT" 2>&1)" ;; esac
}
setup_run
printf "No job matching '%s'\n" "$JID" >"$ST/rm-says"
rm_fails "rm finds no job while its directory and row are still there" "jobs/$JID is still there"
setup_run
printf "No job matching '%s'\n" "$JID" >"$ST/rm-says"
: >"$ST/destroy-takes-job"
: >"$ST/row-stays"
rm_fails "rm finds no job while the agents listing still has it" "claude agents still lists job $JID"
setup_run
printf "No job matching '%s'\n" "$JID" >"$ST/rm-says"
: >"$ST/destroy-takes-job"
: >"$ST/dir-stays"
rm_fails "rm finds no job while its directory is still there, its row gone" "jobs/$JID is still there"
setup_run
printf "No job matching '%s'\n" "$JID" >"$ST/rm-says"
: >"$ST/destroy-takes-job"
cp "$ST/niwa.json" "$ST/instance-stays"
rm_fails "rm finds no job while niwa still lists the instance" "niwa still lists tsuku+w5"
# rm's wording is never read: any failure, the job gone everywhere, is done.
setup_run
: >"$ST/destroy-takes-job"
printf 'permission denied\n' >"$ST/rm-says"
run_pass
[ "$RC" = 0 ] && [ "$LAST" = "teardown-pass: done $ARCHD" ] && [ "$RES" = "done" ] \
    && ok "any other rm failure, the job gone everywhere: the pass is done" \
    || bad "any other rm failure, the job gone everywhere: the pass is done" "exit $RC: $LAST"
case "$(cat "$ARCHD/RESULT" 2>&1)" in
    "done "*" (remove: job $JID was already removed by niwa destroy)") ok "  ... RESULT says the remove step was already done by destroy" ;;
    *) bad "  ... RESULT says the remove step was already done by destroy" "$(cat "$ARCHD/RESULT" 2>&1)" ;;
esac
# The same checks under the harness's present wording, one failing at a time.
NSM="No session matching '$JID'"
rm_case() { setup_run; printf '%s\n' "$NSM" >"$ST/rm-says"; : >"$ST/destroy-takes-job"; }
rm_case; : >"$ST/row-stays"
rm_fails "No session matching while the agents listing still has the job" "$NSM; claude agents still lists job $JID"
rm_case; jq -nc '[{name: "tsuku+w5", path: "/elsewhere/w5"}]' >"$ST/instance-stays"
rm_fails "No session matching while niwa still lists the instance by name" "$NSM; niwa still lists tsuku+w5"
rm_case; jq -nc --arg p "$IP" '[{name: "tsuku+other", path: $p}]' >"$ST/instance-stays"
rm_fails "No session matching while niwa still lists the instance by path" "$NSM; niwa still lists tsuku+w5"
rm_case; : >"$ST/dir-stays"
rm_fails "No session matching while the job directory is still there" "$NSM; $HOME/.claude/jobs/$JID is still there"
rm_case; : >"$ST/dir-dangles"
rm_fails "No session matching while a dangling link stands for the job directory" "$NSM; $HOME/.claude/jobs/$JID is still there"
rm_case; : >"$ST/agents-fails-after"
rm_fails "No session matching while the agents listing can't be read" "$NSM; claude agents could not be read"
rm_case; : >"$ST/list-fails-after"
rm_fails "No session matching while the niwa listing can't be read" "$NSM; niwa list could not be read"

# The destroy is never forced and niwa decides: its argv is the name alone,
# its stdin /dev/null though the pass's stdin holds a typed confirmation, and
# any refusal leaves the instance and the job where they were, with niwa's
# words carried as data on RESULT's one line.
echo "== niwa destroy refuses =="
# refuses_destroy <label> <reason>: incomplete at destroy, exit 2, niwa called
# once, no claude rm, the instance still listed and on disk, the job kept.
refuses_destroy() {
    run_pass
    [ "$RC" = 2 ] && ok "$1: incomplete, exit 2" || bad "$1: incomplete, exit 2" "exit $RC: $OUT $ERR"
    eq_ "  ... the last line carries the reason" "teardown-pass: incomplete at destroy: $2" "$LAST"
    eq_ "  ... RESULT carries it on one line" "incomplete at destroy: $2" "$(cat "$ARCHD/RESULT" 2>&1)"
    eq_ "  ... niwa destroy is called once, unforced, stdin /dev/null" "destroy tsuku+w5|stdin=devnull" "$(tr '\n' '|' <"$ST/destroy.calls" 2>&1 | sed 's/|$//')"
    [ -z "$(line_of 'claude rm')" ] && ok "  ... no claude rm" || bad "  ... no claude rm" "$(cat "$ST/log")"
    if [ -d "$IP" ] && [ -d "$HOME/.claude/jobs/$JID" ] && jq -e --arg p "$IP" 'any(.[]; .path == $p)' "$ST/niwa.json" >/dev/null; then
        ok "  ... the instance is still listed and on disk, the job kept"
    else
        bad "  ... the instance is still listed and on disk, the job kept" "$(cat "$ST/niwa.json")"
    fi
}
LBL="niwa destroy refused (niwa's words, data only): "
setup_run; echo scan >"$ST/destroy-mode"
refuses_destroy "a loss-scan refusal" \
    "${LBL}acme-widgets: 1 stash (stash@{0}: WIP on feat/w5); Error: tsuku+w5 holds work that would be lost; nothing was destroyed"
setup_run; echo session >"$ST/destroy-mode"
refuses_destroy "a running-session refusal" \
    "${LBL}niwa: tsuku+w5 is still needed:; - session demo-running-session is running; 1 instance kept; nothing was destroyed"
setup_run; echo short >"$ST/destroy-mode"
refuses_destroy "a one-line refusal" "${LBL}Error: tsuku+w5 is locked by another niwa command"
setup_run; echo long >"$ST/destroy-mode"
refuses_destroy "a 600-character refusal" "${LBL}$(printf '%0397d' 0 | tr 0 x)..."
R=${LAST#"teardown-pass: incomplete at destroy: $LBL"}
eq_ "  ... capped at exactly 400 characters" 400 "${#R}"
setup_run; echo silent >"$ST/destroy-mode"
refuses_destroy "a refusal with no output" "${LBL}exit 3, no output"
setup_run; echo stays >"$ST/destroy-mode"
refuses_destroy "an exit 0 that leaves the instance directory" "niwa destroy exited 0 but $IP is still there"

echo "== a crashing capture =="
setup_run
printf '#!/usr/bin/env bash\necho "unit-cost: crashed" >&2\nexit 3\n' >"$P2/unit-cost.sh"
run_pass
unchanged "a crashing capture"
case "$ERR" in *"(status 3): unit-cost: crashed"*) ok "  ... the warning names its status and last line" ;; *) bad "  ... the warning names its status and last line" "$ERR" ;; esac

echo "== a gh that hangs =="
setup_run
: >"$ST/hang"
START=$(date +%s)
run_pass
unchanged "a gh hung past every deadline"
[ $(($(date +%s) - START)) -lt 20 ] && ok "  ... the pass returns within the deadlines" || bad "  ... the pass returns within the deadlines" "$(($(date +%s) - START))s"
[ -s "$ST/pids" ] && ok "  ... the hung gh did run" || bad "  ... the hung gh did run" "$(cat "$ST/log")"

echo "== a failing post =="
setup_run
: >"$ST/post-fails"
run_pass
unchanged "a failing post"
[ -n "$(line_of 'gh api --method POST')" ] && ok "  ... the post was tried" || bad "  ... the post was tried" "$(cat "$ST/log")"

echo "== a file that can't be copied =="
if [ "$(id -u)" = 0 ]; then
    echo "skip: root reads a file of any mode"
else
    setup_run
    printf 'memory\n' >"$PJ/$ENC/memory.md"
    chmod 000 "$PJ/$ENC/memory.md"
    run_pass
    chmod 600 "$PJ/$ENC/memory.md"
    [ "$RC" = 1 ] && ok "the pass refuses, exit 1" || bad "the pass refuses, exit 1" "exit $RC: $OUT"
    case "$LAST" in "teardown-pass: refused: cannot copy $PJ/$ENC/memory.md") ok "  ... naming the file" ;; *) bad "  ... naming the file" "$LAST" ;; esac
    case "$(cat "$ARCHD/RESULT" 2>&1)" in "refused at preserve: "*) ok "  ... RESULT says refused" ;; *) bad "  ... RESULT says refused" "$(cat "$ARCHD/RESULT" 2>&1)" ;; esac
    [ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ] && ok "  ... and no niwa destroy or claude rm runs" || bad "  ... and no niwa destroy or claude rm runs" "$(cat "$ST/log")"
fi

echo "== the worker's open questions =="
# open_q <session> <identity>...: the session's open read lists each
# identity as raised by issue_7, the first waiting on the coordinator's
# session s, the second on person:owner and any other on session:issue_7b.
open_q() {
    local s=$1
    shift
    printf '%s\n' "$@" | jq -R . | jq -sc --arg s "$s" '{at: $s, v: 1, questions: [to_entries[] | {identity: .value, id: (.value | split("/")[1]),
        session: "issue_7", relation: "raised",
        addressee: (if .key == 0 then {kind: "session", name: "s"} elif .key == 1 then {kind: "person", handle: "owner"}
            else {kind: "session", name: "issue_7b"} end)}]}' >"$ST/open.$s.json"
}
RSN='the unit w5 was retired at teardown, so the question moves to s, which dispatched it'
STAYS="it stays there, for that person to answer, so it isn't carried"
# entries_for <identity>: how many record entries name it
entries_for() { [ -f "$ST/entries.json" ] || { echo 0; return; }; jq --arg q "$1" '[.[] | select(.text | contains($q))] | length' "$ST/entries.json"; }
no_removal() { [ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ]; }
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "a worker with three open questions: the pass is done" || bad "a worker with three open questions: the pass is done" "exit $RC: $OUT $ERR"
C2=$(line_of "koto decisions carry --in s --to session:s --reason $RSN --by=session -- issue_7 000000000006")
E1=$(line_of 'entry Open question aaaa/000000000004 ')
DESTROY=$(line_of 'niwa destroy tsuku+w5')
[ -n "$C2" ] && [ -n "$DESTROY" ] && [ "$C2" -lt "$DESTROY" ] \
    && ok "  ... the one waiting on another session is carried to the coordinator, recorded in its session, the reason naming the retirement, before niwa destroy" \
    || bad "  ... the one waiting on another session is carried to the coordinator, recorded in its session, the reason naming the retirement, before niwa destroy" "$(cat "$ST/log")"
[ -z "$(line_of 'koto decisions carry .* 000000000002$')" ] && ok "  ... and the one already waiting on it isn't carried" || bad "  ... and the one already waiting on it isn't carried" "$(cat "$ST/log")"
[ -z "$(line_of 'koto decisions carry .* 000000000004$')" ] && ok "  ... and neither is the one waiting on a person" || bad "  ... and neither is the one waiting on a person" "$(cat "$ST/log")"
case "$OUT" in *"teardown-pass: left aaaa/000000000002 waiting on session:s: it already waits on the dispatcher, so it needs no carry"*"teardown-pass: left aaaa/000000000004 waiting on person:owner: $STAYS"*"teardown-pass: carried aaaa/000000000006 to session:s"*) ok "  ... and the pass says so" ;;
    *) bad "  ... and the pass says so" "$OUT" ;; esac
[ "$(jq -r '.[0].text' "$ST/entries.json" 2>&1)" = "Open question aaaa/000000000004 stays with person:owner: its unit, w5, is being torn down and the session that asked is over, so this session acts on the answer. Read it with: koto decisions history aaaa/000000000004" ] \
    && [ "$(jq length "$ST/entries.json")" = 1 ] && [ -n "$E1" ] && [ "$E1" -lt "$DESTROY" ] \
    && ok "  ... and the record names that question, once, before niwa destroy" \
    || bad "  ... and the record names that question, once, before niwa destroy" "$(cat "$ST/entries.json" "$ST/log" 2>&1)"

# A pass that stopped after the entry, then the same pass again.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004
echo scan >"$ST/destroy-mode"
run_pass
[ "$RC" = 2 ] && [ "$(entries_for aaaa/000000000004)" = 1 ] && ok "a pass stopped after the entry leaves one entry" \
    || bad "a pass stopped after the entry leaves one entry" "exit $RC: $OUT"
rm "$ST/destroy-mode"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ "$(entries_for aaaa/000000000004)" = 1 ] \
    && case "$OUT" in *"the record already names the question aaaa/000000000004"*) true ;; *) false ;; esac \
    && ok "  ... and the next pass is done, with still one entry" || bad "  ... and the next pass is done, with still one entry" "exit $RC: $OUT $(cat "$ST/entries.json")"

# Two questions with two persons, and an entry on the record already for a
# question of another unit: each of the two gets its own entry.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
jq -c '.questions[2].addressee = {kind: "person", handle: "alice"}' "$ST/open.issue_7.json" >"$ST/open.tmp" && mv "$ST/open.tmp" "$ST/open.issue_7.json"
printf '%s\n' '[{"id":1,"kind":"entry","text":"Open question bbbb/000000000004 stays with person:owner: its unit, w9, is being torn down"}]' >"$ST/entries.json"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ -z "$(line_of 'koto decisions carry')" ] \
    && [ "$(jq -r '.[1:][].text | split(": ")[0]' "$ST/entries.json")" = "Open question aaaa/000000000004 stays with person:owner
Open question aaaa/000000000006 stays with person:alice" ] \
    && ok "two questions waiting on two persons: neither is carried, and the record names each beside another unit's" \
    || bad "two questions waiting on two persons: neither is carried, and the record names each beside another unit's" "exit $RC: $OUT $(cat "$ST/entries.json")"

# answered_q <session> <identity>: <session> raised it and person:owner
# answered it; no run cites the answer.
answered_q() {
    jq -nc --arg s "$1" --arg q "$2" '{session: $s, v: 1, needs: [{identity: $q, id: ($q | split("/")[1]), session: $s, state: "settled",
        decider: {kind: "person", handle: {source: "observed", value: "owner"}}}]}' >"$ST/raised.$1.json"
    printf '%s\n' '{"open":false,"entries":[]}' >"$ST/history.${2##*/}.json"
}
setup_run
answered_q issue_7 aaaa/000000000004
echo scan >"$ST/destroy-mode"
run_pass
A1="$RC $(entries_for aaaa/000000000004)"
rm "$ST/destroy-mode"
run_pass
[ "$A1" = "2 1" ] && [ "$RC" = 0 ] && [ "$RES" = done ] && [ "$(jq length "$ST/entries.json")" = 1 ] \
    && [ "$(jq -r '.[0].text' "$ST/entries.json")" = "Answered question aaaa/000000000004, answered by person:owner: its unit, w5, is being torn down and no run has used the answer, so this session acts on it. Read it with: koto decisions history aaaa/000000000004" ] \
    && ok "a question a person answered and no run used gets one entry naming it and them, over two passes" \
    || bad "a question a person answered and no run used gets one entry naming it and them, over two passes" "first $A1, exit $RC: $OUT $(cat "$ST/entries.json" 2>&1)"

# Refused with the question open, so nothing is recorded; answered before the
# pass runs again.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
printf '000000000006\n' >"$ST/carry-refused"
run_pass
A1="$RC $(entries_for aaaa/000000000004)"
rm "$ST/carry-refused"
open_q issue_7 aaaa/000000000002
answered_q issue_7 aaaa/000000000004
run_pass
[ "$A1" = "1 0" ] && [ "$RC" = 0 ] && [ "$RES" = done ] && [ "$(entries_for "Answered question aaaa/000000000004, answered by person:owner")" = 1 ] \
    && ok "a question answered between a refused pass and the next is recorded by the next" \
    || bad "a question answered between a refused pass and the next is recorded by the next" "first $A1, exit $RC: $OUT $(cat "$ST/entries.json" 2>&1)"

# Recorded while open, answered before the next pass: the entry already says
# who acts on the answer.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004
echo scan >"$ST/destroy-mode"
run_pass
rm "$ST/destroy-mode"
open_q issue_7 aaaa/000000000002
answered_q issue_7 aaaa/000000000004
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ "$(entries_for aaaa/000000000004)" = 1 ] \
    && ok "a question recorded while open and answered since keeps its one entry" \
    || bad "a question recorded while open and answered since keeps its one entry" "exit $RC: $OUT $(cat "$ST/entries.json" 2>&1)"

# The next pass over that record, with one entry koto answers with nothing at
# exit 0. The list is read by the real state-entry.sh, from a koto that holds
# the entries the stand-in wrote.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004
echo scan >"$ST/destroy-mode"
run_pass
rm "$ST/destroy-mode"
A1="$RC $(entries_for aaaa/000000000004)"
mkdir -p "$T/entrykoto"
cat >"$T/entrykoto/koto" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
    "context list") jq -c '[.[] | "record/entries/00000\(.id)"]' "$ST/entries.json" ;;
    "context get")
        echo x >>"$ST/entry-reads"
        [ -f "$ST/entry-empty" ] || jq -c --arg k "${4##*/}" '.[] | select("00000\(.id)" == $k) | {n: .id, stamp: "2026-10-12T15:00:00Z", kind, text}' "$ST/entries.json" ;;
    *) echo "unexpected: $*" >&2; exit 97 ;;
esac
EOF
chmod +x "$T/entrykoto/koto"
cp "$P2/state-entry.sh" "$T/state-entry.writes"
cat >"$P2/state-entry.sh" <<EOF
#!/usr/bin/env bash
case " \$* " in *" --list "*) PATH="$T/entrykoto:\$PATH" exec bash "$HERE/state-entry.sh" --scope roadmap --name x --repo acme/widgets "\$@" ;; esac
exec bash "$T/state-entry.writes" "\$@"
EOF
: >"$ST/entry-empty"
run_pass
[ "$A1" = "2 1" ] && [ "$RC" = 1 ] && [ -s "$ST/entry-reads" ] && [ "$(jq length "$ST/entries.json")" = 1 ] \
    && case "$LAST" in "teardown-pass: refused: "*"record/entries/000001 reads back with no entry in it"*) true ;; *) false ;; esac \
    && ok "an entry that reads back empty refuses the pass, naming its key, and no second entry is written" \
    || bad "an entry that reads back empty refuses the pass, naming its key, and no second entry is written" "first $A1, exit $RC: $OUT $ERR $(cat "$ST/entries.json")"
rm "$ST/entry-empty"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ "$(jq length "$ST/entries.json")" = 1 ] \
    && ok "  ... and once it reads again the pass is done, with still one entry" \
    || bad "  ... and once it reads again the pass is done, with still one entry" "exit $RC: $OUT $ERR $(cat "$ST/entries.json")"
cp "$T/state-entry.writes" "$P2/state-entry.sh"

# A decision file koto names as unreadable in the unit's session, and a pass
# whose koto listing says so before anything is carried.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
echo '{"v":1,"session":"issue_7","decisions":[{"session":"issue_7","id":"000000000009","status":"unreadable","reason":"integrity","detail":"missing field `kind`"}]}' >"$ST/listing.issue_7.json"
run_pass
[ "$RC" = 1 ] && no_removal && [ "$(entries_for aaaa)" = 0 ] && [ -z "$(line_of 'koto decisions carry')" ] \
    && case "$LAST" in "teardown-pass: refused: a question of the unit wasn't carried: "*"issue_7 (000000000009: missing field \`kind\`)"*) true ;; *) false ;; esac \
    && ok "a decision file koto can't read refuses the pass, with nothing carried, recorded or removed" \
    || bad "a decision file koto can't read refuses the pass, with nothing carried, recorded or removed" "exit $RC: $OUT $ERR"

# koto's history says after the carry that it took the question from a person.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
jq -c '.questions[2] | {open: true, addressee, entries: [{entry: "carried", counted: true, from: "person:owner", to: "session:s"}]}' "$ST/open.issue_7.json" >"$ST/carried.000000000006.json"
run_pass
[ "$RC" = 1 ] && no_removal && [ "$(entries_for aaaa)" = 0 ] \
    && case "$LAST" in "teardown-pass: refused: "*"aaaa/000000000006 waited on person:owner when it was carried to session:s"*) true ;; *) false ;; esac \
    && ok "a carry that took a question from a person refuses the pass, naming both, with nothing recorded or removed" \
    || bad "a carry that took a question from a person refuses the pass, naming both, with nothing recorded or removed" "exit $RC: $OUT"

# The same history already there when the pass starts: an earlier carry took it.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
jq -c '.questions[2] | {open: true, addressee, entries: [{entry: "carried", counted: true, from: "person:owner", to: "session:other"}]}' "$ST/open.issue_7.json" >"$ST/history.000000000006.json"
run_pass
[ "$RC" = 1 ] && no_removal && [ "$(entries_for aaaa)" = 0 ] && [ -z "$(line_of 'koto decisions carry')" ] \
    && case "$OUT" in *"left aaaa/000000000006 waiting on session:"*": a carry took it from person:owner"*) true ;; *) false ;; esac \
    && ok "a question an earlier carry took from a person refuses the pass before any carry" \
    || bad "a question an earlier carry took from a person refuses the pass before any carry" "exit $RC: $OUT"

# No Claude Code session of a removed unit survived, but its koto session did.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
removed_verdict 'job -'
run_pass
[ "$RC" = 0 ] && case "$LAST" in "teardown-pass: done: "*"; nothing archived") true ;; *) false ;; esac \
    && [ -n "$(line_of "koto decisions carry --in s --to session:s --reason $RSN --by=session -- issue_7 000000000006")" ] \
    && [ "$(entries_for "Open question aaaa/000000000004 stays with person:owner")" = 1 ] \
    && ok "a verdict with job -: the unit's questions are carried and recorded as for any other" \
    || bad "a verdict with job -: the unit's questions are carried and recorded as for any other" "exit $RC: $OUT $(cat "$ST/log")"

setup_run
open_q issue_7 aaaa/000000000004 aaaa/000000000006
: >"$ST/not-listed"
removed_verdict 'job -'
run_pass
[ "$RC" = 1 ] && [ -z "$(emits)" ] && [ -z "$(line_of 'koto decisions carry')" ] && [ "$(entries_for aaaa)" = 0 ] \
    && case "$LAST" in "teardown-pass: refused: a question of the unit wasn't carried: "*) true ;; *) false ;; esac \
    && ok "  ... and a question that can't be left refuses it, with nothing carried, recorded or retired" \
    || bad "  ... and a question that can't be left refuses it, with nothing carried, recorded or retired" "exit $RC: $OUT $(emits)"

setup_run
removed_verdict 'job -'
rm -rf "$T/ksess"
run_pass
eq_ "job - and no koto session store to look in: refused, naming it" \
    "1|teardown-pass: refused: the koto session store $T/ksess can't be read, so this can't tell whether the unit left an open question|" "$RC|$LAST|$(emits)"
setup_run
removed_verdict 'job -'
mkdir -p "$T/ksess"
chmod 000 "$T/ksess"
run_pass
chmod 755 "$T/ksess"
eq_ "  ... and one that is there and can't be read: the same" \
    "1|teardown-pass: refused: the koto session store $T/ksess can't be read, so this can't tell whether the unit left an open question|" "$RC|$LAST|$(emits)"

# A session of the store that can't be read may be the unit's, beside others
# that read well: with a job and without one, nothing is carried or recorded.
# Nothing is removed either, which only a unit that is still there can show.
unread_session() { # <case>
    eq_ "$1" "1|teardown-pass: refused: 1 session of koto's store can't be read ($T/ksess/issue_8), so this can't tell whether the unit left an open question|||0" \
        "$RC|$LAST|$(emits)|$(line_of 'koto decisions carry')|$(entries_for aaaa)"
    no_removal && ok "  ... and nothing was removed" || bad "  ... and nothing was removed" "$OUT"
}
for v in job nojob; do
    setup_run
    open_q issue_7 aaaa/000000000002 aaaa/000000000004
    [ "$v" = job ] || removed_verdict 'job -'
    mkdir -p "$T/ksess/issue_8"
    cp "$T/ksess/issue_7/koto-issue_7.state.jsonl" "$T/ksess/issue_8/koto-issue_8.state.jsonl"
    chmod 000 "$T/ksess/issue_8"
    run_pass
    chmod 755 "$T/ksess/issue_8"
    unread_session "$v: a session folder that can't be read refuses the pass, naming it"
done
# The folder can be listed but not entered, and the log alone can't be read.
for m in 'a-x issue_8' '000 issue_8/koto-issue_8.state.jsonl'; do
    setup_run
    open_q issue_7 aaaa/000000000002 aaaa/000000000004
    mkdir -p "$T/ksess/issue_8"
    cp "$T/ksess/issue_7/koto-issue_7.state.jsonl" "$T/ksess/issue_8/koto-issue_8.state.jsonl"
    chmod "${m%% *}" "$T/ksess/${m#* }"
    run_pass
    chmod u+rwX "$T/ksess/issue_8"
    unread_session "a session with chmod $m refuses the pass, naming it"
done
for h in '' '{"schema_version":1,' '[]'; do
    setup_run
    open_q issue_7 aaaa/000000000002 aaaa/000000000004
    mkdir -p "$T/ksess/issue_8"
    printf '%s\n' "$h" >"$T/ksess/issue_8/koto-issue_8.state.jsonl"
    run_pass
    unread_session "a session whose log starts with [$h] refuses the pass, naming it"
done
# koto leaves a question out of its listings, with no error, when the file
# that holds it can't be read or parsed, and shows one passed up to a person
# as still waiting on its first holder when the pass-up's file can't, which
# koto keeps under aimed/. The session may be any: a question raised outside
# the unit can wait on the unit, and its holder's session can hold the
# pass-up.
AIMED=aimed/bbbb-0008
decision_in() { # <session> [<folder>]: its log and one file in koto's folder, decisions unless named, in DF
    local d="$T/ksess/$1/ctx/koto/${2:-decisions}"
    mkdir -p "$d"
    [ -f "$T/ksess/$1/koto-$1.state.jsonl" ] || cp "$T/ksess/issue_7/koto-issue_7.state.jsonl" "$T/ksess/$1/koto-$1.state.jsonl"
    DF="$d/000000000002"
    printf '{"id":"000000000002",\n "kind":"escalate"}\n' >"$DF"
}
# issue_9's file reads well and comes right after the damaged one.
for a in decisions "$AIMED" copies/bbbb-0008; do
    for v in job nojob; do
        for h in '' '{"id":' '[]'; do
            setup_run
            open_q issue_7 aaaa/000000000002 aaaa/000000000004
            [ "$v" = job ] || removed_verdict 'job -'
            decision_in issue_9 "$a"
            decision_in issue_7 "$a"
            decision_in issue_8 "$a"
            printf '%s' "$h" >"$DF"
            run_pass
            unread_session "$v: a session with a file in $a holding [$h] refuses the pass, naming it"
        done
    done
done
for p in ctx ctx/koto ctx/koto/decisions ctx/koto/decisions/000000000002 \
    ctx/koto/aimed "ctx/koto/$AIMED" "ctx/koto/$AIMED/000000000002" \
    ctx/koto/copies ctx/koto/copies/bbbb-0008 ctx/koto/copies/bbbb-0008/000000000002 ctx/koto/packs; do
    setup_run
    open_q issue_7 aaaa/000000000002 aaaa/000000000004
    case "$p" in
        ctx/koto/aimed*) decision_in issue_8 "$AIMED" ;;
        ctx/koto/copies*) decision_in issue_8 copies/bbbb-0008 ;;
        *) decision_in issue_8 ;;
    esac
    [ "$p" != ctx/koto/packs ] || mkdir "$T/ksess/issue_8/$p"
    chmod 000 "$T/ksess/issue_8/$p"
    run_pass
    chmod 755 "$T/ksess/issue_8/$p"
    unread_session "a session whose $p can't be read refuses the pass, naming it"
done
setup_run
for s in issue_7 issue_8; do
    decision_in "$s"
    decision_in "$s" "$AIMED"
    decision_in "$s" copies/bbbb-0008
    mkdir "$T/ksess/$s/ctx/koto/packs"
    : >"$T/ksess/$s/ctx/koto/packs/replaced"
done
run_pass
[ "$RC" = 0 ] && ok "files in koto's folders that read well, over several lines too, don't stop the pass" \
    || bad "files in koto's folders that read well, over several lines too, don't stop the pass" "exit $RC: $OUT"

setup_run
mkdir -p "$T/ksess/issue_8" "$T/ksess/issue_9"
printf '{"schema_version":1,"workflow":"issue_8"}\n' >"$T/ksess/issue_8/koto-issue_8.state.jsonl"
run_pass
[ "$RC" = 0 ] && ok "a session whose header names no directory, and a folder with no session log, don't stop the pass" \
    || bad "a session whose header names no directory, and a folder with no session log, don't stop the pass" "exit $RC: $OUT"

setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
: >"$ST/not-listed"
run_pass
[ "$RC" = 1 ] && no_removal && [ -z "$(line_of 'koto decisions carry')" ] && [ "$(entries_for aaaa/000000000004)" = 0 ] \
    && case "$LAST" in "teardown-pass: refused: a question of the unit wasn't carried: "*"nothing was carried: aaaa/000000000004") true ;; *) false ;; esac \
    && ok "a person's question missing from their list refuses the pass, naming it, with nothing carried, recorded or destroyed" \
    || bad "a person's question missing from their list refuses the pass, naming it, with nothing carried, recorded or destroyed" "exit $RC: $OUT"

# A list of the questions step that the pass can't write, at its start or
# partway (LATE, at the first basename, so the line of the unit's second
# session is lost): a folder stands in its place. Passed over, it would show
# no question. questions.out, which teardown-questions.sh prints to, is emptied
# at that script's first sort instead: its lines are lost, though it exits 0.
# person.left fails late at the grep that fills it, which exits 2.
# With `closed` the script starts with its output closed and exits 74.
mkdir -p "$T/blockbin"
cat >"$T/blockbin/mktemp" <<EOF
#!$(command -v bash)
D=\$($(command -v mktemp) "\$@") || exit 1
case "\$D" in */teardown-pass.*)
    echo "\$D" >"$T/blockdir"
    [ -n "\$LATE" ] || $(command -v mkdir) "\$D/\$BLOCK" ;;
esac
echo "\$D"
EOF
cat >"$T/blockbin/basename" <<EOF
#!$(command -v bash)
L=\$($(command -v cat) "$T/blockdir")/\$BLOCK
[ -z "\$LATE" ] || [ ! -f "\$L" ] || { $(command -v rm) "\$L"; $(command -v mkdir) "\$L"; }
exec $(command -v basename) "\$@"
EOF
cat >"$T/blockbin/sort" <<EOF
#!$(command -v bash)
L=\$($(command -v cat) "$T/blockdir")/questions.out
[ "\$BLOCK \$LATE" != "questions.out late" ] || [ ! -f "\$L" ] || { $(command -v rm) "\$L"; : >"\$L"; }
exec $(command -v sort) "\$@"
EOF
cat >"$T/blockbin/grep" <<EOF
#!$(command -v bash)
case "\$BLOCK \$LATE \$*" in "person.left late "*"^(left "*) echo "grep: write error" >&2; exit 2 ;; esac
exec $(command -v grep) "\$@"
EOF
cat >"$T/blockbin/bash" <<EOF
#!$(command -v bash)
case "\$BLOCK \$LATE \$1" in "questions.out closed "*/teardown-questions.sh) exec $(command -v bash) "\$@" >&- ;; esac
exec $(command -v bash) "\$@"
EOF
chmod +x "$T/blockbin/mktemp" "$T/blockbin/basename" "$T/blockbin/sort" "$T/blockbin/grep" "$T/blockbin/bash"
while read -r list late; do
    setup_run
    if [ -n "$late" ]; then
        mkdir -p "$T/ksess/issue_8"
        cp "$T/ksess/issue_7/koto-issue_7.state.jsonl" "$T/ksess/issue_8/koto-issue_8.state.jsonl"
    fi
    open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006
    LATE=$late BLOCK=$list PATH="$T/blockbin:$PATH" run_pass
    # person.left is written after the carries, and what questions.out lost is
    # only seen after them; the others are written before.
    case "$list $late" in "person.left "|"person.left late"|"questions.out late"|"questions.out closed") early="" ;; *) early=1 ;; esac
    [ "$RC" = 1 ] && no_removal && [ "$(entries_for aaaa)" = 0 ] && { [ -z "$early" ] || [ -z "$(line_of 'koto decisions carry')" ]; } \
        && case "$LAST" in "teardown-pass: refused: can't write its list $list, so "*) true ;; *) false ;; esac \
        && ok "the list $list can't be written${late:+, $late}: refuses the pass naming it, with nothing recorded or removed" \
        || bad "the list $list can't be written${late:+, $late}: refuses the pass naming it, with nothing recorded or removed" "exit $RC: $OUT $ERR"
done <<EOF
decisions
decisions.read
koto.dirs
ksess.names
ksess.names late
questions.out
questions.out late
questions.out closed
person.left
person.left late
EOF

# The list of decision files fails partway, at a session's second file. No
# program runs between the two, so a printf function the pass's bash takes from
# the environment makes the list read-only, once the first file is noted.
setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004
decision_in issue_8
cp "$DF" "${DF%/*}/000000000004"
(
    printf() {
        builtin printf "$@"
        case "${2:-}" in */issue_8/ctx/koto/decisions/*) chmod 400 "$T/decisions" ;; esac
    }
    export -f printf
    run_pass
    builtin printf '%s\n' "$OUT" >"$ST/late.out"
    exit "$RC"
)
RC=$?
OUT=$(cat "$ST/late.out")
LAST=$(printf '%s\n' "$OUT" | tail -n 1)
unread_session "a decision file that can't be noted partway refuses the pass, naming its session"

for how in entries-fail entry-fails; do
    setup_run
    open_q issue_7 aaaa/000000000002 aaaa/000000000004
    : >"$ST/$how"
    run_pass
    [ "$RC" = 1 ] && no_removal && case "$LAST" in "teardown-pass: refused: "*"aaaa/000000000004"*) true ;; *) false ;; esac \
        && ok "$how: a question left with a person that the record can't name refuses the pass before anything is removed" \
        || bad "$how: a question left with a person that the record can't name refuses the pass before anything is removed" "exit $RC: $OUT"
done

setup_run
open_q issue_7 aaaa/000000000002 aaaa/000000000004 aaaa/000000000006 aaaa/000000000008
printf '000000000006\n' >"$ST/carry-refused"
run_pass
[ "$RC" = 1 ] && ok "a question koto won't carry refuses the pass, exit 1" || bad "a question koto won't carry refuses the pass, exit 1" "exit $RC: $OUT"
case "$LAST" in "teardown-pass: refused: a question of the unit wasn't carried: could not carry aaaa/000000000006 to session:s; carried before it: none") ok "  ... naming it" ;;
    *) bad "  ... naming it" "$LAST" ;; esac
case "$OUT" in *"left aaaa/000000000006 waiting on session:issue_7b: koto refused the carry to session:s: recipient_outside_tree"*) ok "  ... and koto's reason" ;;
    *) bad "  ... and koto's reason" "$OUT" ;; esac
case "$OUT" in *"left aaaa/000000000008 waiting on session:issue_7b: not tried, since the carry of aaaa/000000000006 failed"*) ok "  ... and the question after it, not tried" ;;
    *) bad "  ... and the question after it, not tried" "$OUT" ;; esac
case "$(cat "$ARCHD/RESULT" 2>&1)" in "refused at questions: "*) ok "  ... RESULT says refused at questions" ;; *) bad "  ... RESULT says refused at questions" "$(cat "$ARCHD/RESULT" 2>&1)" ;; esac
[ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ] && ok "  ... and no niwa destroy or claude rm runs" || bad "  ... and no niwa destroy or claude rm runs" "$(cat "$ST/log")"

setup_run
: >"$ST/open-fails"
run_pass
[ "$RC" = 1 ] && case "$LAST" in "teardown-pass: refused: a question of the unit wasn't carried: koto decisions open --at issue_7 failed: read_deadline"*) true ;; *) false ;; esac \
    && ok "an open read that fails refuses the pass, naming the session" || bad "an open read that fails refuses the pass, naming the session" "exit $RC: $LAST"
[ -z "$(line_of 'koto decisions carry')" ] && [ -z "$(line_of 'niwa destroy')" ] && ok "  ... with nothing carried or destroyed" || bad "  ... with nothing carried or destroyed" "$(cat "$ST/log")"

# twenty_hung_links: link pull requests 610 to 629 after 601 and make their
# reads hang, for the two cases below.
twenty_hung_links() {
    for n in 610 611 612 613 614 615 616 617 618 619 620 621 622 623 624 625 626 627 628 629; do
        printf '{"type":"pr-link","prNumber":%s,"prRepository":"acme/widgets","timestamp":"2026-10-01T10:00:20.000Z"}\n' "$n" >>"$TR"
    done
    : >"$ST/slow"
}
# timed_capture: run unit-cost.sh through a wrapper that writes the capture's
# own seconds to $ST/capture-secs, so the pass's other steps aren't counted.
timed_capture() {
    cp "$T/unit-cost.real" "$P2/unit-cost-timed.sh"
    printf '#!/usr/bin/env bash\ns=$(date +%%s)\nbash "%s/unit-cost-timed.sh" "$@"\nrc=$?\necho $(($(date +%%s) - s)) >"%s/capture-secs"\nexit $rc\n' \
        "$P2" "$ST" >"$P2/unit-cost.sh"
}

echo "== credit reads that hang =="
setup_run
twenty_hung_links
timed_capture
TEARDOWN_CAPTURE_SECS=12 UNIT_COST_BUDGET_SECS=5 run_pass
CAPTURE=$(cat "$ST/capture-secs" 2>/dev/null)
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "twenty hung credit reads: the pass is done" || bad "twenty hung credit reads: the pass is done" "exit $RC: $OUT $ERR"
[ -z "$ERR" ] && ok "  ... the capture ended inside TEARDOWN_CAPTURE_SECS: no warning" || bad "  ... the capture ended inside TEARDOWN_CAPTURE_SECS: no warning" "$ERR"
# The capture alone, not the whole pass: the pass's setup and its other steps
# run on the same loaded runner and aren't what this bound is about.
[ -n "$CAPTURE" ] && [ "$CAPTURE" -lt 12 ] && ok "  ... the capture took ${CAPTURE}s" \
    || bad "  ... the capture ended inside TEARDOWN_CAPTURE_SECS" "capture ${CAPTURE:-not recorded}s"
# One pulls reason, whichever came first. Which one that is depends on how much
# of the 5-second budget the capture spent before its first read, so the case
# below checks the order with a budget no runner spends first.
eq_ "  ... the entry keeps one pulls reason" "1" \
    "$(jq -r '[.missing[] | select(.figure == "pulls")] | length' "$ARCHD/unit-cost.json" 2>&1)"
STARTED=$(grep -c . "$ST/pids")
[ "$STARTED" -lt 21 ] && ok "  ... the budget stopped the credit reads ($STARTED of 21 hung reads began)" \
    || bad "  ... the budget stopped the credit reads" "$STARTED of 21 began"
[ -s "$ST/posted.txt" ] && ok "  ... and posted" || bad "  ... and posted" ""
tries=0
while :; do
    left=""
    for p in $(cat "$ST/pids"); do kill -0 "$p" 2>/dev/null && left="$left $p"; done
    [ -z "$left" ] || [ "$tries" -ge 20 ] && break
    tries=$((tries + 1))
    sleep 0.1
done
[ -z "$left" ] && ok "  ... no read left running" || { bad "  ... no read left running" "$left"; for p in $left; do kill "$p" 2>/dev/null; done; }

echo "== an unreadable pull request before hung reads =="
# 601 is read first and fails. Each hung read after it is cut at its own
# 2-second bound, and the 20-second budget runs out partway through them, so a
# time limit follows the read failure. The entry keeps the first reason. The
# budget is several times what a loaded runner spends before the first read,
# which is what makes the order this case checks hold on any runner.
setup_run
twenty_hung_links
UNIT_COST_BUDGET_SECS=20 UNIT_COST_FETCH_SECS=2 run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "an unreadable pull request before hung reads: the pass is done" \
    || bad "an unreadable pull request before hung reads: the pass is done" "exit $RC: $OUT $ERR"
eq_ "  ... the entry keeps one pulls reason, the first: read failed" "read failed" \
    "$(jq -r '[.missing[] | select(.figure == "pulls") | .reason] | join(",")' "$ARCHD/unit-cost.json" 2>&1)"
tries=0
while :; do
    left=""
    for p in $(cat "$ST/pids"); do kill -0 "$p" 2>/dev/null && left="$left $p"; done
    [ -z "$left" ] || [ "$tries" -ge 20 ] && break
    tries=$((tries + 1))
    sleep 0.1
done
[ -z "$left" ] && ok "  ... no read left running" || { bad "  ... no read left running" "$left"; for p in $left; do kill "$p" 2>/dev/null; done; }

echo "== a capture past the pass's capture deadline =="
setup_run
printf '#!/usr/bin/env bash\necho $$ >>"$ST/pids"\nexec sleep 30\n' >"$P2/unit-cost.sh"
START=$(date +%s)
TEARDOWN_CAPTURE_SECS=2 run_pass
unchanged "a capture past the deadline"
case "$ERR" in *"(status 124)"*) ok "  ... the warning names the deadline" ;; *) bad "  ... the warning names the deadline" "$ERR" ;; esac
[ $(($(date +%s) - START)) -lt 15 ] && ok "  ... the pass returns at the deadline" || bad "  ... the pass returns at the deadline" "$(($(date +%s) - START))s"

# ---------------------------------------------------------------------------
# confirm over an archive of a few thousand files (shirabe#999: a per-file
# check outran koto's 30-second action bound). The real pass and library;
# stand-ins for the verdict reader, coord-log (it records each call and
# prints the token),
# koto's context add (it keeps the detail), the two listings, and a wc
# that logs each run and can be made slow, so a case can count the processes
# the size check starts and hold it past its deadline.
echo "== confirm over a large archive =="
P3="$T/plugin3/skills/coordinate/scripts"
B3="$T/bin3"
C3="$T/c3"
mkdir -p "$P3" "$B3" "$C3"
cp "$HERE/teardown-pass.sh" "$HERE/dispatch-common.sh" "$HERE/archive-common.sh" "$HERE/worker-join.sh" "$HERE/state-schema.jq" "$S/teardown-handoff.sh" "$P3/"
cat >"$P3/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$C3/coord-log.calls"
while [ $# -gt 0 ]; do [ "$1" = --token ] && echo "$2"; shift; done
EOF
cat >"$B3/koto" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "context add" ] && [ "$5" = --from-file ] || exit 64
cp "$6" "$C3/detail.json"
EOF
printf '#!/bin/sh\ncat "$C3/niwa.json"\n' >"$B3/niwa"
printf '#!/bin/sh\ncat "$C3/agents.json"\n' >"$B3/claude"
REALWC=$(command -v wc)
cat >"$B3/wc" <<EOF
#!/bin/sh
# A wc -c run over more than one file is the size listing; any other passes.
if [ "\$1" = -c ] && [ \$# -gt 2 ]; then
    echo \$\$ >>"\$C3/wc.log"
    [ -f "\$C3/slow" ] && exec sleep 30
    [ -f "\$C3/fails" ] && { echo "wc: ./x: Input/output error" >&2; exit 1; }
fi
exec "$REALWC" "\$@"
EOF
chmod +x "$P3"/*.sh "$B3"/*
export C3
CA="$T/carchive/2026-10-21-w5-4b3597d2"
NFILES=3000
# setup_confirm: a done archive of NFILES files, with the MANIFEST and the
# digest the pass writes, both listings without the unit, and a fresh log.
setup_confirm() {
    rm -rf "$T/carchive" "$C3/slow" "$C3/fails" "$C3/detail.json"
    mkdir -p "$CA/job/tmp"
    : >"$C3/wc.log"
    : >"$C3/coord-log.calls"
    echo '[]' >"$C3/niwa.json"
    echo '[]' >"$C3/agents.json"
    printf 'topic w5\ninstance tsuku+w5 /i/w5\njob 4b3597d2 4b3597d2-6184-4a48\ntranscript /t/x.jsonl\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nkeyseal %s\n' \
        "$KS" >"$T/cverdict"
    local i=0 d=""
    : >"$CA/MANIFEST"
    while [ "$i" -lt "$NFILES" ]; do
        [ $((i % 500)) = 0 ] && { d="job/tmp/d$((i / 500))"; mkdir -p "$CA/$d"; }
        printf 'file %05d\n' "$i" >"$CA/$d/f $i"
        printf '%064d 11 %s\n' 0 "$d/f $i" >>"$CA/MANIFEST"
        i=$((i + 1))
    done
    printf '%s  MANIFEST\n' "$(sha256 <"$CA/MANIFEST")" >"$CA/MANIFEST.sha256"
    printf 'done 2026-10-21T00:00:00Z\n' >"$CA/RESULT"
}
# run_confirm: one confirm; CRC, COUT (the sealed word), CWHY (the reason
# stored), CSECS.
run_confirm() {
    local s
    s=$(date +%s)
    COUT=$(cd "$T/ws" && PATH="$B3:$PATH" VERDICT_FILE="$T/cverdict" TEARDOWN_ARCHIVE_DIR="$T/carchive" \
        DC_COORD_LOG="$P3/coord-log.sh" bash "$P3/teardown-pass.sh" confirm --session s 2>/dev/null)
    CRC=$?
    CSECS=$(($(date +%s) - s))
    CWHY=$(jq -r '.reason' "$C3/detail.json" 2>&1)
}
# refuses <label> <reason>: confirm says incomplete with the reason.
refuses() {
    run_confirm
    [ "$CRC" = 0 ] && [ "$COUT" = teardown-incomplete ] && ok "$1: incomplete" || bad "$1: incomplete" "exit $CRC: $COUT"
    case "$CWHY" in *"$2"*) ok "  ... says why" ;; *) bad "  ... says why" "$CWHY" ;; esac
}

setup_confirm
run_confirm
[ "$CRC" = 0 ] && [ "$COUT" = teardown-confirmed ] && ok "$NFILES files, the unit gone: confirmed" || bad "$NFILES files, the unit gone: confirmed" "exit $CRC: $COUT ($CWHY)"
[ "$CSECS" -lt 15 ] && ok "  ... within the archive read's own bound (${CSECS}s)" || bad "  ... within the archive read's own bound" "${CSECS}s"
NWC=$(grep -c . "$C3/wc.log")
[ "$NWC" -ge 1 ] && [ "$NWC" -le 40 ] && ok "  ... the sizes come from a listing, not a process per file ($NWC wc runs)" \
    || bad "  ... the sizes come from a listing, not a process per file" "$NWC wc runs for $NFILES files"

setup_confirm
printf 'file\n' >"$CA/job/tmp/d3/f 1700"
refuses "a file cut short" "job/tmp/d3/f 1700 in the archive is not the size the MANIFEST records"
setup_confirm
rm "$CA/job/tmp/d5/f 2999"
refuses "a file gone" "job/tmp/d5/f 2999 is missing from the archive"
setup_confirm
rm "$CA/job/tmp/d0/f 7"
ln -s "$CA/job/tmp/d0/f 8" "$CA/job/tmp/d0/f 7"
refuses "a file replaced by a link to one of its size" "job/tmp/d0/f 7 is missing from the archive"
setup_confirm
sed -i.bak '$d' "$CA/MANIFEST" && rm -f "$CA/MANIFEST.bak"
refuses "a MANIFEST cut short after the pass" "the archive's MANIFEST is not the one the pass recorded"
setup_confirm
printf '%064d 5 job/tmp/d0/f 1\n' 0 >>"$CA/MANIFEST"
refuses "a MANIFEST line added after the pass" "the archive's MANIFEST is not the one the pass recorded"
setup_confirm
rm "$CA/MANIFEST.sha256"
refuses "no MANIFEST.sha256" "the archive has no MANIFEST.sha256"
setup_confirm
printf 'refused at preserve: x\n' >"$CA/RESULT"
refuses "a RESULT that isn't done" "RESULT doesn't say done"
setup_confirm
echo '[{"name":"tsuku+w5","path":"/i/w5"}]' >"$C3/niwa.json"
refuses "niwa still lists the instance" "niwa still lists tsuku+w5"
setup_confirm
echo '[{"id":"4b3597d2"}]' >"$C3/agents.json"
refuses "claude still lists the job" "claude agents still lists job 4b3597d2"

setup_confirm
: >"$C3/fails"
refuses "a listing that fails" "the archive's files could not be listed: wc: ./x: Input/output error"

setup_confirm
: >"$C3/slow"
TEARDOWN_CONFIRM_SECS=1 refuses "a size read past its deadline" "could not be checked within 1 seconds"
[ "$CSECS" -lt 10 ] && ok "  ... returns at the deadline (${CSECS}s)" || bad "  ... returns at the deadline" "${CSECS}s"
tries=0
while :; do
    left=""
    for p in $(cat "$C3/wc.log"); do kill -0 "$p" 2>/dev/null && left="$left $p"; done
    [ -z "$left" ] || [ "$tries" -ge 20 ] && break
    tries=$((tries + 1))
    sleep 0.1
done
[ -z "$left" ] && ok "  ... and leaves no read running" || { bad "  ... and leaves no read running" "$left"; for p in $left; do kill "$p" 2>/dev/null; done; }

# ---------------------------------------------------------------------------
# check (shirabe#1593, shirabe#1148): confirm's reads for one topic's verdict,
# answered by the exit code, with nothing stored and nothing sealed, so
# state-holding.sh --retire can ask it at destroy, before teardown_confirm.
echo "== check: a removed teardown, read-only =="
NFILES=3
# setup_check [job-line]: confirm's archive and listings, under the removed
# verdict of w5 (its instance `-`, its path /i/w5).
setup_check() {
    setup_confirm
    printf 'topic w5\ninstance - /i/w5\n%s\ntranscript /t/x.jsonl\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nremoved yes\nkeyseal %s\n' \
        "${1:-job 4b3597d2 4b3597d2-6184-4a48}" "$KS" >"$T/cverdict"
}
# run_check <args...>: one check; KRC, KOUT (stdout and stderr).
run_check() {
    KOUT=$(cd "$T/ws" && PATH="$B3:$PATH" VERDICT_FILE="$T/cverdict" TEARDOWN_ARCHIVE_DIR="$T/carchive" \
        DC_COORD_LOG="$P3/coord-log.sh" bash "$P3/teardown-pass.sh" check "$@" 2>&1)
    KRC=$?
}
# unconfirmed <label> <reason>: check exits 1 with the reason.
unconfirmed() {
    run_check --session s --topic w5
    [ "$KRC" = 1 ] && ok "$1: not confirmed" || bad "$1: not confirmed" "exit $KRC: $KOUT"
    case "$KOUT" in *"$2"*) ok "  ... says why" ;; *) bad "  ... says why" "$KOUT" ;; esac
}
# wrote_nothing <label>: no context key stored and no verdict sealed. The seal
# is read from the stand-in's call record, not from the output, so a seal
# call whose word never reaches stdout still fails (third item of shirabe#1626).
wrote_nothing() {
    [ ! -e "$C3/detail.json" ] && [ -f "$C3/coord-log.calls" ] && ! grep -q '^seal' "$C3/coord-log.calls" \
        && ! grep -qx 'teardown-\(confirmed\|incomplete\)' <<<"$KOUT" \
        && ok "$1" || bad "$1" "$KOUT $(cat "$C3/detail.json" 2>/dev/null) calls: $(cat "$C3/coord-log.calls" 2>/dev/null)"
}

setup_check
run_check --session s --topic w5
[ "$KRC" = 0 ] && ok "a removed verdict, the unit gone, the archive whole: confirmed" \
    || bad "a removed verdict, the unit gone, the archive whole: confirmed" "exit $KRC: $KOUT"
wrote_nothing "  ... storing nothing and sealing nothing"
# A confirmed removed verdict's reason starts with the marker state-holding.sh
# --retire reads (shirabe#1196).
case "$KOUT" in *"teardown-confirmed: removed outside the run: "*) ok "  ... its reason carries the removed marker" ;;
    *) bad "  ... its reason carries the removed marker" "$KOUT" ;; esac
setup_check 'job -'
rm -rf "$T/carchive"
run_check --session s --topic w5
[ "$KRC" = 0 ] && ok "a removed verdict with job -, no archive: confirmed" \
    || bad "a removed verdict with job -, no archive: confirmed" "exit $KRC: $KOUT"
wrote_nothing "  ... storing nothing and sealing nothing"
case "$KOUT" in *"teardown-confirmed: removed outside the run: "*) ok "  ... its reason carries the removed marker" ;;
    *) bad "  ... its reason carries the removed marker" "$KOUT" ;; esac
# Its pull request merged, so the reason never says nothing did (shirabe#1833).
case "$KOUT" in *"no pull request of it merged"*) bad "  ... and doesn't say nothing merged" "$KOUT" ;;
    *) ok "  ... and doesn't say nothing merged" ;; esac
setup_check
run_check --session s --topic w6
[ "$KRC" = 1 ] && ok "another topic's check: not confirmed" || bad "another topic's check: not confirmed" "exit $KRC: $KOUT"
case "$KOUT" in *"the verdict is for w5, not w6"*) ok "  ... says why" ;; *) bad "  ... says why" "$KOUT" ;; esac
wrote_nothing "  ... storing nothing and sealing nothing"
# An ordinary pass, the pass's own destroy, is confirmed the same way
# (shirabe#1148): --retire asks it at destroy whether or not the verdict says
# `removed yes`.
setup_confirm
run_check --session s --topic w5
[ "$KRC" = 0 ] && ok "an ordinary verdict, the unit gone, the archive whole: confirmed" \
    || bad "an ordinary verdict, the unit gone, the archive whole: confirmed" "exit $KRC: $KOUT"
wrote_nothing "  ... storing nothing and sealing nothing"
case "$KOUT" in *"removed outside the run"*) bad "  ... its reason carries no removed marker" "$KOUT" ;;
    *) ok "  ... its reason carries no removed marker" ;; esac
setup_confirm
echo '[{"name":"tsuku+w5","path":"/elsewhere"}]' >"$C3/niwa.json"
unconfirmed "an ordinary verdict whose instance niwa still lists by name" "niwa still lists tsuku+w5"
wrote_nothing "  ... storing nothing and sealing nothing"
setup_check
echo '[{"name":"tsuku+w5b","path":"/i/w5"}]' >"$C3/niwa.json"
unconfirmed "niwa lists an instance at the path" "niwa still lists"
setup_check
echo '[{"id":"77aa77aa","cwd":"/i/w5"}]' >"$C3/agents.json"
unconfirmed "claude lists a job at the path" "claude agents lists a job in /i/w5"
setup_check
echo '[{"id":"77aa77aa","cwd":"/i/w5/public/repo"}]' >"$C3/agents.json"
unconfirmed "claude lists a job under the path (shirabe#1243)" "claude agents lists a job in /i/w5"
setup_check
echo '[{"id":"77aa77aa","cwd":"/i/w5-other"}]' >"$C3/agents.json"
run_check --session s --topic w5
case "$KOUT" in *"lists a job in /i/w5"*) bad "a job in a sibling sharing the path as a prefix is not the unit's" "$KOUT" ;;
    *) ok "a job in a sibling sharing the path as a prefix is not the unit's" ;; esac
setup_check
echo '[{"id":"4b3597d2","cwd":"/elsewhere"}]' >"$C3/agents.json"
unconfirmed "claude still lists the job" "claude agents still lists job 4b3597d2"
setup_check
printf 'refused at preserve: x\n' >"$CA/RESULT"
unconfirmed "a RESULT that isn't done" "RESULT doesn't say done"
setup_check
rm -rf "$T/carchive"
unconfirmed "a surviving session with no archive" "no single archive for w5"
wrote_nothing "  ... storing nothing and sealing nothing"
case "$KOUT" in *"an archive left by a teardown outside the run is not"*) ok "  ... and says an archive left outside the run is not read" ;;
    *) bad "  ... and says an archive left outside the run is not read" "$KOUT" ;; esac
setup_check
run_check --session s
eq_ "check without --topic is a usage error" 64 "$KRC"
run_check --session s --topic w5 --keyseal "$KS"
eq_ "check with --keyseal is a usage error" 64 "$KRC"
run_check --session s --topic 'a/b'
eq_ "check with a topic that isn't a dispatch topic is a usage error" 64 "$KRC"
(cd "$T/ws" && PATH="$B3:$PATH" VERDICT_FILE="$T/cverdict" bash "$P3/teardown-pass.sh" confirm --session s --topic w5 >/dev/null 2>&1)
eq_ "confirm with --topic is a usage error" 64 "$?"

# ---------------------------------------------------------------------------
# Build trees in the job's tmp/ (shirabe#1106): a whole pass with the real
# pass, then confirm over the archive it made.
JT="$TEARDOWN_CLAUDE_HOME/jobs/$JID/tmp"
SIG='Signature: 8a477f597d28d172789f06886806bc55'
# scratch_tmp: scratch files and the near misses a build tree's rule must
# keep: a target/ with no marker, a CACHEDIR.TAG without the signature, a
# .rustc_info.json with no rustc_fingerprint, and a marker in tmp/ itself.
scratch_tmp() {
    mkdir -p "$JT/sub" "$JT/repo/src" "$JT/web/src" "$JT/notes/target" "$JT/tag" "$JT/ri"
    printf 'notes\n' >"$JT/notes.md"
    printf 'scratch\n' >"$JT/sub/scratch file.txt"
    printf 'fn main() {}\n' >"$JT/repo/src/main.rs"
    printf 'app\n' >"$JT/web/src/app.js"
    printf 'plan\n' >"$JT/notes/target/plan.md"
    printf 'not a tag\n' >"$JT/tag/CACHEDIR.TAG"
    printf '{"other":1}\n' >"$JT/ri/.rustc_info.json"
    printf '%s\n' "$SIG" >"$JT/CACHEDIR.TAG"
}
# confirm_archive: confirm over the archive run_pass made, both listings
# without the unit; CRC, COUT, CWHY.
confirm_archive() {
    rm -f "$C3/slow" "$C3/fails" "$C3/detail.json"
    echo '[]' >"$C3/niwa.json"
    echo '[]' >"$C3/agents.json"
    COUT=$(cd "$T/ws" && PATH="$B3:$PATH" TEARDOWN_ARCHIVE_DIR="$T/archive" DC_COORD_LOG="$P3/coord-log.sh" \
        bash "$P3/teardown-pass.sh" confirm --session s 2>/dev/null)
    CRC=$?
    CWHY=$(jq -r '.reason' "$C3/detail.json" 2>&1)
}

echo "== build trees in the job's tmp/ =="
setup_run
scratch_tmp
# A cargo target dir under another name, its marker CACHEDIR.TAG, holding a
# node_modules of its own; a repo's target/, marked by .rustc_info.json;
# node_modules nested in node_modules; a cargo home; a link to a tree; and,
# with scratch_tmp's CACHEDIR.TAG making tmp/ itself a target dir, a build
# profile directory at its top, marked by .cargo-lock.
mkdir -p "$JT/ct/debug" "$JT/ct/inner/node_modules" "$JT/repo/target/release" \
    "$JT/web/node_modules/a/node_modules/b" "$JT/ch/registry/cache" "$JT/debug/deps"
printf '%s\n# cargo\n' "$SIG" >"$JT/ct/CACHEDIR.TAG"
printf '%0100d' 0 >"$JT/ct/debug/big"
: >"$JT/ct/debug/.cargo-lock"
: >"$JT/debug/.cargo-lock"
printf '%040d' 0 >"$JT/debug/deps/libx.rlib"
printf 'x\n' >"$JT/ct/inner/node_modules/y"
printf '{"rustc_fingerprint":1,"outputs":{}}\n' >"$JT/repo/target/.rustc_info.json"
printf '%0200d' 0 >"$JT/repo/target/release/app"
printf '%050d' 0 >"$JT/web/node_modules/a/index.js"
printf '%025d' 0 >"$JT/web/node_modules/a/node_modules/b/index.js"
: >"$JT/ch/.package-cache"
printf '%0300d' 0 >"$JT/ch/registry/cache/x.crate"
ln -s "$JT/web/node_modules" "$JT/nm-link"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "build trees in tmp/: the pass is done" || bad "build trees in tmp/: the pass is done" "exit $RC: $OUT $ERR"
eq_ "SKIPPED lists each outermost tree, its marker and its bytes" \
    "300 .package-cache job/tmp/ch|154 CACHEDIR.TAG job/tmp/ct|40 .cargo-lock job/tmp/debug|237 .rustc_info.json job/tmp/repo/target|75 node_modules job/tmp/web/node_modules" \
    "$(tr '\n' '|' <"$ARCHD/SKIPPED" 2>&1 | sed 's/|$//')"
for d in ch ct debug repo/target web/node_modules nm-link; do
    [ -e "$ARCHD/job/tmp/$d" ] && bad "left out of the archive: job/tmp/$d" "$(cd "$ARCHD" && find job | sort)" || ok "left out of the archive: job/tmp/$d"
done
for f in notes.md "sub/scratch file.txt" repo/src/main.rs web/src/app.js notes/target/plan.md tag/CACHEDIR.TAG ri/.rustc_info.json CACHEDIR.TAG; do
    [ -f "$ARCHD/job/tmp/$f" ] && ok "kept: job/tmp/$f" || bad "kept: job/tmp/$f" "$(cd "$ARCHD" && find job | sort)"
done
grep -q ' SKIPPED$' "$ARCHD/MANIFEST" && ok "SKIPPED is in the MANIFEST" || bad "SKIPPED is in the MANIFEST" "$(cat "$ARCHD/MANIFEST")"
eq_ "the MANIFEST lists the 8 kept tmp/ files and nothing under a tree" 8 "$(grep -v '^link ' "$ARCHD/MANIFEST" | grep -c ' job/tmp/')"
eq_ "MANIFEST.sha256 records the MANIFEST's digest" "$(sha256 <"$ARCHD/MANIFEST")  MANIFEST" "$(cat "$ARCHD/MANIFEST.sha256" 2>&1)"
eq_ "the README lists each tree left out" \
    "- Build tree skipped (.package-cache, 300 bytes): job/tmp/ch|- Build tree skipped (CACHEDIR.TAG, 154 bytes): job/tmp/ct|- Build tree skipped (.cargo-lock, 40 bytes): job/tmp/debug|- Build tree skipped (.rustc_info.json, 237 bytes): job/tmp/repo/target|- Build tree skipped (node_modules, 75 bytes): job/tmp/web/node_modules" \
    "$(grep '^- Build tree skipped' "$ARCHD/README.md" | tr '\n' '|' | sed 's/|$//')"
grep -q '^`SKIPPED`, in the MANIFEST, lists each build tree' "$ARCHD/README.md" \
    && ok "the README says what SKIPPED is" || bad "the README says what SKIPPED is" "$(cat "$ARCHD/README.md")"
confirm_archive
[ "$CRC" = 0 ] && [ "$COUT" = teardown-confirmed ] && ok "confirm passes an archive with trees left out" \
    || bad "confirm passes an archive with trees left out" "exit $CRC: $COUT ($CWHY)"

echo "== a tmp/ with no build tree =="
setup_run
scratch_tmp
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "no build tree: the pass is done" || bad "no build tree: the pass is done" "exit $RC: $OUT $ERR"
[ -e "$ARCHD/SKIPPED" ] && bad "no SKIPPED is written" "$(cat "$ARCHD/SKIPPED")" || ok "no SKIPPED is written"
grep -q -e 'SKIPPED' -e 'Build tree' "$ARCHD/README.md" "$ARCHD/MANIFEST" && bad "neither the README nor the MANIFEST mentions one" "$(cat "$ARCHD/README.md")" \
    || ok "neither the README nor the MANIFEST mentions one"
eq_ "every tmp/ file is archived and in the MANIFEST, in find's order" \
    "$(cd "$JT" && find . -type f | sed 's|^\./|job/tmp/|')" "$(sed -n 's/^[^ ]* [^ ]* \(job\/tmp\/.*\)/\1/p' "$ARCHD/MANIFEST")"
eq_ "the archive holds what a pass held before trees were left out" \
    "MANIFEST|MANIFEST.sha256|README.md|RESULT|claude-projects|job|koto|teardown.json|unit-cost.json" "$(LC_ALL=C ls "$ARCHD" | tr '\n' '|' | sed 's/|$//')"
confirm_archive
[ "$CRC" = 0 ] && [ "$COUT" = teardown-confirmed ] && ok "and confirm passes it" || bad "and confirm passes it" "exit $CRC: $COUT ($CWHY)"

# ---------------------------------------------------------------------------
# A removed teardown with no handoff comment (shirabe#1529): the verdict says
# `handoff none`. The pass re-reads no comment, appends one entry that stands
# in for the link before it says done, and confirm and check read the result
# as they read any removed pass's.
echo "== a removed teardown with no handoff comment =="
# none_verdict [job-line]: removed_verdict's, its handoff line `handoff none`.
none_verdict() {
    removed_verdict "$@"
    sed -i.bak 's/^handoff .*/handoff none/' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
}
MSHA=0123456789012345678901234567890123456789
# run_check_here: check over the run's own verdict and archive; KRC, KOUT.
run_check_here() {
    KOUT=$(cd "$T/ws" && PATH="$B3:$PATH" TEARDOWN_ARCHIVE_DIR="$T/archive" DC_COORD_LOG="$P3/coord-log.sh" \
        bash "$P3/teardown-pass.sh" check --session s --topic w5 2>&1)
    KRC=$?
}
cp "$P2/state-entry.sh" "$T/state-entry.stand-in"

setup_run
none_verdict 'job -'
run_pass
eq_ "no handoff comment, no session survived: done, nothing archived" \
    "0|teardown-pass: done: the unit was removed outside the pass and no Claude Code session of it survives; nothing archived" "$RC|$LAST"
eq_ "  ... the entry stands in for the link" \
    "Teardown of w5 closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance w5, Claude Code lists no job there, no Claude Code session of the worker survived, and its pull request merged (#600 at $MSHA). No handoff comment exists on the pull request, so this entry stands in for the link." \
    "$(cat "$ST/posted.txt" 2>&1)"
eq_ "  ... no comment is read" "" "$(line_of 'issues/comments/1')"
[ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ] && ok "  ... nothing destroyed or removed" || bad "  ... nothing destroyed or removed" "$(cat "$ST/log")"
eq_ "  ... the retired event still goes" 1 "$(grep -c '^retired$' "$ST/emit.calls" 2>/dev/null)"
confirm_archive
eq_ "  ... confirm confirms it with no archive" "0 teardown-confirmed" "$CRC $COUT"
run_check_here
eq_ "  ... and check confirms it" 0 "$KRC"

setup_run
coord_request
none_verdict
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ -z "$(line_of 'niwa destroy')" ] && ok "no handoff comment, the worker's session survived: done, archived, nothing destroyed" \
    || bad "no handoff comment, the worker's session survived: done, archived, nothing destroyed" "exit $RC: $OUT $ERR"
eq_ "  ... the README's Handoff line says none" \
    "- Handoff: none (removed outside the pass with no handoff comment; see the record entry)" \
    "$(grep '^- Handoff:' "$ARCHD/README.md" 2>&1)"
eq_ "  ... the entry, written after the cost entry, names the worker's session" \
    "Teardown of w5 closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance w5, Claude Code lists no job there, the worker's session $SID is not live, and its pull request merged (#600 at $MSHA). No handoff comment exists on the pull request, so this entry stands in for the link." \
    "$(cat "$ST/posted.txt" 2>&1)"
eq_ "  ... no comment is read" "" "$(line_of 'issues/comments/1')"
confirm_archive
eq_ "  ... confirm passes the archive" "0 teardown-confirmed" "$CRC $COUT"
run_check_here
eq_ "  ... and check confirms it" 0 "$KRC"

# A stopped verdict can't say none: only a unit removed outside the pass
# lost its worker before the comment.
setup_run
sed -i.bak 's/^handoff .*/handoff none/' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
run_pass
eq_ "a stopped verdict with handoff none: refused" \
    "1|teardown-pass: refused: a verdict without a handoff link is not a removed teardown" "$RC|$LAST"
[ -z "$(line_of 'niwa destroy')" ] && [ ! -e "$ST/posted.txt" ] && ok "  ... nothing destroyed, no entry" || bad "  ... nothing destroyed, no entry" "$(cat "$ST/log")"

# The entry is the record of why the row may go: a pass that can't write it
# never says done.
printf '#!/usr/bin/env bash\ncase " $* " in *" --kind entry "*) echo "state-entry: refused: the record is locked" >&2; exit 65 ;; esac\nexec bash "%s" "$@"\n' \
    "$T/state-entry.stand-in" >"$P2/state-entry.sh"
setup_run
none_verdict 'job -'
run_pass
eq_ "no handoff comment, the entry not written, no session survived: refused" \
    "1|teardown-pass: refused: the entry standing in for the handoff link could not be written: state-entry: refused: the record is locked" "$RC|$LAST"
eq_ "  ... and no retired event" "" "$(emits)"
setup_run
none_verdict
run_pass
eq_ "no handoff comment, the entry not written, the session archived: refused" \
    "1|teardown-pass: refused: the entry standing in for the handoff link could not be written: state-entry: refused: the record is locked" "$RC|$LAST"
case "$(cat "$ARCHD/RESULT" 2>&1)" in "refused at entry: "*) ok "  ... RESULT says refused, never done" ;; *) bad "  ... RESULT says refused, never done" "$(cat "$ARCHD/RESULT" 2>&1)" ;; esac
confirm_archive
eq_ "  ... so confirm doesn't confirm it" "0 teardown-incomplete" "$CRC $COUT"
run_check_here
eq_ "  ... nor does check" 1 "$KRC"
cp "$T/state-entry.stand-in" "$P2/state-entry.sh"

# The pull request is still re-read: one not merged at the verdict's commit
# refuses, as with a link.
setup_run
none_verdict 'job -'
sed -i.bak "s/^pr acme\/widgets#600 .*/pr acme\/widgets#600 $(printf '%040d' 9)/" "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
run_pass
eq_ "no handoff comment, the pull request not merged at the verdict's commit: refused" \
    "1|teardown-pass: refused: acme/widgets#600 is not merged at $(printf '%040d' 9)" "$RC|$LAST"
[ ! -e "$ST/posted.txt" ] && ok "  ... no entry" || bad "  ... no entry" "$(cat "$ST/posted.txt")"

# ---------------------------------------------------------------------------
# A removed teardown before anything merged (shirabe#1833): the verdict says
# `pr none` beside `handoff none`. The pass re-reads no pull request, its entry
# says none merged, and check confirms it with the removed marker.
echo "== a removed teardown with nothing merged =="
# prnone_verdict [job-line]: none_verdict's, its pr line `pr none`.
prnone_verdict() {
    none_verdict "$@"
    sed -i.bak 's/^pr .*/pr none/' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
}
setup_run
prnone_verdict 'job -'
run_pass
eq_ "nothing merged, no session survived: done, nothing archived" \
    "0|teardown-pass: done: the unit was removed outside the pass and no Claude Code session of it survives; nothing archived" "$RC|$LAST"
eq_ "  ... the entry says no pull request of it merged" \
    "Teardown of w5 closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance w5, Claude Code lists no job there, no Claude Code session of the worker survived, and no pull request of it merged. No handoff comment exists, so this entry stands in for the link." \
    "$(cat "$ST/posted.txt" 2>&1)"
eq_ "  ... no pull request is read" "" "$(line_of 'gh pr view')"
[ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ] && ok "  ... nothing destroyed or removed" || bad "  ... nothing destroyed or removed" "$(cat "$ST/log")"
eq_ "  ... the retired event names no pull request" \
    "$(printf '%s\n' event --scope unit-cost --kind retired --koto-dir "$T/ws" unit.topic=w5 unit.koto_session=s --)" \
    "$(emits)"
confirm_archive
eq_ "  ... confirm confirms it with no archive" "0 teardown-confirmed" "$CRC $COUT"
run_check_here
eq_ "  ... and check confirms it" 0 "$KRC"
case "$KOUT" in *"teardown-confirmed: removed outside the run: "*) ok "  ... its reason carries the removed marker" ;;
    *) bad "  ... its reason carries the removed marker" "$KOUT" ;; esac
case "$KOUT" in *"; no pull request of it merged") ok "  ... and ends saying nothing merged" ;;
    *) bad "  ... and ends saying nothing merged" "$KOUT" ;; esac

setup_run
coord_request
prnone_verdict
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && [ -z "$(line_of 'niwa destroy')" ] && ok "nothing merged, the worker's session survived: done, archived, nothing destroyed" \
    || bad "nothing merged, the worker's session survived: done, archived, nothing destroyed" "exit $RC: $OUT $ERR"
eq_ "  ... the README's Merged pull request line says none" \
    "- Merged pull request: none" "$(grep '^- Merged pull request:' "$ARCHD/README.md" 2>&1)"
eq_ "  ... the entry names the worker's session and says nothing merged" \
    "Teardown of w5 closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance w5, Claude Code lists no job there, the worker's session $SID is not live, and no pull request of it merged. No handoff comment exists, so this entry stands in for the link." \
    "$(cat "$ST/posted.txt" 2>&1)"
eq_ "  ... no pull request is read" "" "$(line_of 'gh pr view 600 --repo acme/widgets --json state,mergeCommit')"
confirm_archive
eq_ "  ... confirm passes the archive" "0 teardown-confirmed" "$CRC $COUT"
run_check_here
eq_ "  ... and check confirms it" 0 "$KRC"
case "$KOUT" in *"teardown-confirmed: removed outside the run: "*) ok "  ... its reason carries the removed marker" ;;
    *) bad "  ... its reason carries the removed marker" "$KOUT" ;; esac
case "$KOUT" in *"; no pull request of it merged") ok "  ... and ends saying nothing merged" ;;
    *) bad "  ... and ends saying nothing merged" "$KOUT" ;; esac

# `pr none` stands only alone: beside `removed yes` and `handoff none`, or
# beside a handoff link and a branch line (shirabe#1075).
setup_run
removed_verdict 'job -'
sed -i.bak 's/^pr .*/pr none/' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
run_pass
eq_ "pr none beside a handoff link with no branch line: refused" "1|teardown-pass: refused: a pr none line beside a handoff link needs the verdict's branch line" "$RC|$LAST"
[ -z "$(line_of 'niwa destroy')" ] && [ ! -e "$ST/posted.txt" ] && ok "  ... nothing destroyed, no entry" || bad "  ... nothing destroyed, no entry" "$(cat "$ST/log")"
setup_run
sed -i.bak -e 's/^pr .*/pr none/' -e 's/^handoff .*/handoff none/' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
run_pass
eq_ "pr none and handoff none without removed yes: refused" "1|teardown-pass: refused: a pr none line with handoff none stands only in a removed verdict" "$RC|$LAST"
[ -z "$(line_of 'niwa destroy')" ] && [ ! -e "$ST/posted.txt" ] && ok "  ... nothing destroyed, no entry" || bad "  ... nothing destroyed, no entry" "$(cat "$ST/log")"
setup_run
prnone_verdict 'job -'
printf 'pr acme/widgets#600 %s\n' "$MSHA" >>"$VERDICT_FILE"
run_pass
eq_ "pr none next to another pr line: refused" "1|teardown-pass: refused: a pr none line stands only as the verdict's one pr line" "$RC|$LAST"
[ ! -e "$ST/posted.txt" ] && ok "  ... no entry" || bad "  ... no entry" "$(cat "$ST/posted.txt")"
# A verdict with no pr line at all still refuses as before.
setup_run
none_verdict 'job -'
sed -i.bak '/^pr /d' "$VERDICT_FILE" && rm -f "$VERDICT_FILE.bak"
run_pass
eq_ "a removed handoff none verdict with no pr line: refused" \
    "1|teardown-pass: refused: the verdict names no merged pull request" "$RC|$LAST"


# ---------------------------------------------------------------------------
# A stopped unit that ended with no pull request (shirabe#1075): the verdict
# says `pr none` beside a handoff link on the unit's issue and a branch line.
# The pass re-reads the comment and the branch, archives and
# destroys as for any stopped unit; check confirms it with a reason that ends
# saying nothing merged and naming the handoff, which --retire reads.
echo "== a stopped unit that ended with no pull request =="
ILINK="https://github.com/acme/widgets/issues/591#issuecomment-1"
# nopr_verdict <branch line>: the verdict's pr line becomes the branch line
# and `pr none`, its handoff the link on the issue.
nopr_verdict() {
    awk -v b="$1" -v h="$ILINK" '/^pr /{ print "branch " b; print "pr none"; next } /^handoff /{ print "handoff " h; next } { print }' \
        "$VERDICT_FILE" >"$VERDICT_FILE.new" && mv "$VERDICT_FILE.new" "$VERDICT_FILE"
}
setup_run
nopr_verdict none
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "no branch: the pass is done" || bad "no branch: the pass is done" "exit $RC: $OUT $ERR"
[ -n "$(line_of 'niwa destroy tsuku+w5')" ] && [ -n "$(line_of 'claude rm 4b3597d2')" ] && ok "  ... the instance and the job are removed" \
    || bad "  ... the instance and the job are removed" "$(cat "$ST/log")"
eq_ "  ... no pull request or branch is read" "" "$(line_of 'gh pr view 600 --repo acme/widgets --json state,mergeCommit')$(line_of 'git/ref')"
[ -n "$(line_of 'gh api repos/acme/widgets/issues/comments/1')" ] && ok "  ... the handoff comment is read again" || bad "  ... the handoff comment is read again" "$(cat "$ST/log")"
eq_ "  ... the README's Merged pull request line says none" "- Merged pull request: none" "$(grep '^- Merged pull request:' "$ARCHD/README.md" 2>&1)"
confirm_archive
eq_ "  ... confirm passes it" "0 teardown-confirmed" "$CRC $COUT"
eq_ "  ... its reason says nothing merged and names the handoff" \
    "the instance and the job are gone and the archive is whole; no pull request of it merged; handoff $ILINK" "$CWHY"
run_check_here
eq_ "  ... and check confirms it" 0 "$KRC"
case "$KOUT" in *"removed outside the run"*) bad "  ... without the removed marker" "$KOUT" ;; *) ok "  ... without the removed marker" ;; esac
case "$KOUT" in *"; no pull request of it merged; handoff $ILINK") ok "  ... ending with the handoff" ;; *) bad "  ... ending with the handoff" "$KOUT" ;; esac

# An empty branch: read again, still nothing beyond its base.
setup_run
nopr_verdict "acme/widgets feat/w5"
printf '0\n' >"$ST/branch"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "an empty branch: the pass is done" || bad "an empty branch: the pass is done" "exit $RC: $OUT $ERR"
[ -n "$(line_of 'gh api repos/acme/widgets/compare/main...feat/w5 --jq .ahead_by')" ] && ok "  ... the branch is read again" || bad "  ... the branch is read again" "$(cat "$ST/log")"
setup_run
nopr_verdict "acme/widgets feat/w5"
printf 'absent\n' >"$ST/branch"
run_pass
[ "$RC" = 0 ] && [ "$RES" = done ] && ok "a branch GitHub doesn't have: the pass is done" || bad "a branch GitHub doesn't have: the pass is done" "exit $RC: $OUT $ERR"
# A branch that gained a commit since the seal refuses, nothing removed.
setup_run
nopr_verdict "acme/widgets feat/w5"
printf '2\n' >"$ST/branch"
run_pass
eq_ "a branch with unique commits: refused" \
    "1|teardown-pass: refused: the branch feat/w5 in acme/widgets now holds 2 commits beyond its default branch" "$RC|$LAST"
[ -z "$(line_of 'niwa destroy')" ] && [ -z "$(line_of 'claude rm')" ] && ok "  ... nothing destroyed or removed" || bad "  ... nothing destroyed or removed" "$(cat "$ST/log")"
# A branch line beside a merged pull request refuses.
setup_run
printf 'branch none\n' >>"$VERDICT_FILE"
run_pass
eq_ "a branch line beside a merged pull request: refused" "1|teardown-pass: refused: a branch line stands only beside pr none" "$RC|$LAST"
# A removed unit with a link on its issue and no branch: done, its reason
# keeps the removed marker and names the handoff.
setup_run
removed_verdict 'job -'
nopr_verdict none
run_pass
eq_ "removed, no branch, a handoff on the issue: done, nothing archived" \
    "0|teardown-pass: done: the unit was removed outside the pass and no Claude Code session of it survives; nothing archived" "$RC|$LAST"
[ ! -e "$ST/posted.txt" ] && ok "  ... no entry stands in for the link" || bad "  ... no entry stands in for the link" "$(cat "$ST/posted.txt")"
run_check_here
case "$KRC $KOUT" in "0 "*"teardown-confirmed: removed outside the run: "*"; no pull request of it merged; handoff $ILINK") ok "  ... check confirms it, removed, naming the handoff" ;;
    *) bad "  ... check confirms it, removed, naming the handoff" "$KRC $KOUT" ;; esac

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
