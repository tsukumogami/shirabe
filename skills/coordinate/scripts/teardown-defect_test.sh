#!/usr/bin/env bash
# teardown-defect_test.sh -- what ends a held or could-not-check unit without a
# person (docs/designs/current/DESIGN-coordinator-teardown-question.md, Decision 3):
# the accounting and the forced ask, the unit kept when an item has no reason,
# the could-not-check count and the one defect entry per unit and cause, all
# through `teardown-pass.sh run --cleanup` and teardown-ask.sh in a scratch
# workspace with stand-ins for niwa, git's push, Claude Code and gh.
#
# Covers four outcomes and the rules around them:
#   - a held unit whose every item is accounted for (merged pull request with
#     the branch's own head, a stash and an untracked file nobody names) is
#     bundled into the archive, accounted in the record and asked with
#     --discard-unpushed: removed, the row retired;
#   - a held unit with an unaccounted item stays on disk with one `Teardown
#     kept:` finding naming it, exit 4, no discard, and a rerun adds no second;
#   - three could-not-check passes end in exactly one defect entry, two answers
#     in one pass count once, and any other answer resets the count;
#   - a rerun of a defect adds no second entry and asks no forced question;
#   - a forced ask niwa refuses is a defect (exit 12); a lineage that doesn't
#     match exits 13 and asks nothing; missing bundles are a defect and ask
#     nothing;
#   - no outcome raises a question or adds a reserved step;
#   - teardown-defect.sh itself, cut after each of its writes and run again,
#     leaves one entry and one row, and no cut leaves a row that says an entry
#     exists when it doesn't.
#
# Everything the run touches is under this test's own temporary directory. The
# niwa stand-in logs every call and records a violation when it is called from
# a path outside that directory; the suite fails if it records one.
#
# Usage: bash skills/coordinate/scripts/teardown-defect_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"
REAL_GIT=$(command -v git)
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P)

PLUGIN="$T/plugin/skills/coordinate/scripts"
mkdir -p "$PLUGIN" "$T/bin" "$T/ws/.niwa"
cp "$HERE"/*.sh "$HERE"/*.jq "$HERE"/*.tsv "$PLUGIN/"
cp -R "$HERE/testdata" "$PLUGIN/testdata"
mkdir -p "$T/plugin/scripts"
cp -R "$HERE/../../../scripts/lib" "$T/plugin/scripts/lib"
cat >"$PLUGIN/teardown-handoff.sh" <<'EOF'
#!/usr/bin/env bash
cat "$VERDICT_FILE"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$PLUGIN/unit-cost.sh"
# The record's entry writer: each entry's text is kept, one per line, in
# $STUB/entries (state-entry.sh itself is covered by its own suite).
cat >"$PLUGIN/state-entry.sh" <<'EOF'
#!/usr/bin/env bash
f=""
while [ $# -gt 0 ]; do case "$1" in --text-file) f=$2; shift ;; esac; shift; done
cat "$f" >>"$STUB/entries"; echo >>"$STUB/entries"
EOF
# The record's Holdings read: the row the case wrote, or none.
cat >"$PLUGIN/holding-read.sh" <<'EOF'
#!/usr/bin/env bash
[ -s "$STUB/row.json" ] || exit 1
cat "$STUB/row.json"
EOF
: >"$T/ws/.niwa/workspace.toml"
: >"$T/ws/.niwa/instance.json"

export HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export STUB="$T/st" SCRATCH="$T" VERDICT_FILE="$T/verdict"
export TEARDOWN_CLAUDE_HOME="$HOME/.claude" TEARDOWN_KOTO_SESSIONS="$T/ksess" TEARDOWN_ARCHIVE_DIR="$T/archive" KOTO_REQUESTS="$T/requests"
export DC_RECORD_HOLDING="$PLUGIN/holding-read.sh"
export GIT="$T/bin/git-wrap" REAL_GIT

# niwa: `list --json` prints $STUB/niwa.json. `cleanup` answers from $STUB/mode:
# `held` is held with $STUB/loss as its one item until an act marked
# $STUB/acted (and never again when $STUB/sticky exists), then removed.
# `release add` and `stop` log, check the scratch root and mark the act.
cat >"$T/bin/niwa" <<'EOF'
#!/usr/bin/env bash
violate() { echo "$*" >>"$SCRATCH/violations"; }
case "$1" in
    list) cat "$STUB/niwa.json" ;;
    release | stop)
        echo "niwa $*" >>"$STUB/log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        touch "$STUB/acted" ;;
    reap)
        # The removal question: removable, logged apart from the cleanup calls.
        echo "niwa reap $*" >>"$STUB/reap.log"
        for last; do :; done
        # $STUB/qmode: `held` holds the unit on a scan check naming widgets and
        # its branch until an act marked $STUB/acted, `held-sticky` always.
        qm=$(cat "$STUB/qmode" 2>/dev/null || echo removed)
        if [ "$qm" = held-sticky ] || { [ "$qm" = held ] && [ ! -e "$STUB/acted" ]; }; then
            # Shaped like a real niwa.verdicts/v1 document: a scan check per
            # repo with structured items (the repo relative to the instance,
            # $STUB/qrepo, default widgets); or a session check with the id in
            # $STUB/qsession; or, with $STUB/qnoitems, scan checks that carry
            # no items, as an older niwa's do.
            jq -nc --arg n "$last" --arg repos "$(cat "$STUB/qrepo" 2>/dev/null || echo widgets)" --arg sess "$(cat "$STUB/qsession" 2>/dev/null)" --argjson noitems "$([ -e "$STUB/qnoitems" ] && echo true || echo false)" '
                ($repos | split(" ") | map(select(. != ""))) as $rs
                | (if $sess != "" then [{check: "session", answer: "held", paths: [], evidence: "a session is running", sessions: [$sess], due: false}]
                   else ($rs | map(. as $r | {check: "scan", answer: "held", paths: [$r], evidence: "\($r): branch feat/w5: 1 commit ahead of origin", due: false}
                        + (if $noitems then {} else {items: [{repo: $r, kind: "unpushed", branch: "feat/w5"}]} end))) end) as $cs
                | {schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: true, removal_answer: "held", checks: $cs}]}'
            exit 0
        fi
        jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: true, removal_answer: "removed", checks: []}]}' ;;
    cleanup)
        echo "niwa $*" >>"$STUB/log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        forced=0
        case " $* " in *" --discard-unpushed "*) forced=1 ;; esac
        mode=$(cat "$STUB/mode")
        held() { jq -nc --slurpfile l "$STUB/loss" '{schema: "niwa.refusal/v1", command: "cleanup", reason: "unpushed-work", detail: "held", losses: $l, records: [], removal_answer: "held"}'; exit 1; }
        case "$mode" in
            cnc) echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"fetch-failed","detail":"x","checks":[{"name":"remote","outcome":"failed"}],"records":[],"removal_answer":"could-not-check"}'; exit 1 ;;
            held-forced) held ;;
            held) [ "$forced" = 1 ] || held ;;
        esac
        rm -rf "$IP"; echo '[]' >"$STUB/niwa.json"; echo '[]' >"$STUB/agents.json"
        echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"4b3597d2"},"records":[{"name":"instance","outcome":"removed"}],"removal_answer":"removed"}' ;;
    *) echo "niwa $*" >>"$STUB/log"; echo "niwa $*" >>"$STUB/other"; exit 97 ;;
esac
EOF
cat >"$T/bin/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    agents) cat "$STUB/agents.json" ;;
    *) echo "claude $*" >>"$STUB/log"; exit 97 ;;
esac
EOF
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    "pr list "*) [ -e "$STUB/prlist-fails" ] && { echo "HTTP 502" >&2; exit 1; }
        [ -s "$STUB/prlist.json" ] && { cat "$STUB/prlist.json"; exit 0; }
        exec "$TESTDATA_GH" "$@" ;;
    "pr view 600 --repo acme/widgets --json state,mergeCommit")
        echo '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"}}' ;;
    "pr view 600 --repo acme/widgets --json state,mergeCommit,headRefOid")
        printf '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"},"headRefOid":"%s"}\n' "$(cat "$STUB/pr_head")" ;;
    "api repos/acme/widgets/issues/comments/1") echo '{"body":"handed off"}' ;;
    *) exec "$TESTDATA_GH" "$@" ;;
esac
EOF
# git: a push is logged with its settings and answered; anything else is git.
cat >"$T/bin/git-wrap" <<'EOF'
#!/usr/bin/env bash
case " $* " in
    *" push "*)
        echo "git $* [GIT_ALLOW_PROTOCOL=${GIT_ALLOW_PROTOCOL-unset}]" >>"$STUB/gitlog"
        case "$PWD$*" in *"$SCRATCH"* | *teardown-act.*) ;; *) echo "git push outside the scratch root" >>"$SCRATCH/violations" ;; esac
        # What the pushed branch holds, read from the repository the push is
        # made from (a bare one of the pass's own, never the clone).
        for a in "$@"; do case "$a" in --git-dir=*) gd=${a#--git-dir=} ;; esac; done
        [ -z "${gd-}" ] || {
            "$REAL_GIT" --git-dir="$gd" ls-tree -r --name-only refs/heads/feat/w5 >"$STUB/pushed-tree" 2>/dev/null
            "$REAL_GIT" --git-dir="$gd" log -1 --format=%s refs/heads/feat/w5 >"$STUB/pushed-subject" 2>/dev/null
            "$REAL_GIT" --git-dir="$gd" log --format=%H refs/heads/feat/w5 >"$STUB/pushed-log" 2>/dev/null
        }
        [ -e "$STUB/act-fails" ] && exit 1
        touch "$STUB/acted"
        exit 0 ;;
esac
echo "git $*" >>"$STUB/gitlog"
exec "$REAL_GIT" "$@"
EOF
export TESTDATA_GH="$HERE/testdata/gh"
chmod +x "$PLUGIN"/*.sh "$T/bin"/*
PATH="$T/bin:$PATH"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
KS=keyseal:7:0000000000000000000000000000000000000000000000000000000000000000
export IP="$T/inst/w5"
JID=4b3597d2
SID=$JID-6184-4a48
DID=disp1234
ENC=$(printf '%s' "$IP" | sed 's/[^A-Za-z0-9]/-/g')
TR="$HOME/.claude/projects/$ENC/$SID.jsonl"
W_RM=(--scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks)
hw() { RS_SESSION=$SR bash "$PLUGIN/state-holding.sh" "${W_RM[@]}" "$@"; }
rows() { session_state "$SR" | jq -r '.holdings | map(.worker) | join(" ")'; }

# clone <name>: a clone under the instance on feat/w5 with one commit, a
# configured remote that must never be used, and a hook that must never run.
clone() {
    local d="$IP/$1"
    mkdir -p "$d"
    (cd "$d" && "$REAL_GIT" init -q -b feat/w5 && "$REAL_GIT" config user.email t@example.com && "$REAL_GIT" config user.name t \
        && "$REAL_GIT" remote add origin "https://example.invalid/not-this.git" \
        && printf 'one\n' >a.txt && printf 'keep\n' >b.txt && "$REAL_GIT" add a.txt b.txt && "$REAL_GIT" commit -q -m first \
        && mkdir -p .git/hooks && printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$T" >.git/hooks/pre-commit && chmod +x .git/hooks/pre-commit \
        && printf '* filter=evil\n' >.gitattributes \
        && "$REAL_GIT" config filter.evil.clean "touch '$T/filter-ran'; cat" \
        && "$REAL_GIT" config filter.evil.smudge "touch '$T/filter-ran'; cat" \
        && "$REAL_GIT" config http.proxy "http://127.0.0.1:9" \
        && "$REAL_GIT" config core.sshCommand "touch '$T/ssh-ran'; false" \
        && "$REAL_GIT" config url.https://evil.invalid/.insteadOf https://github.com/)
}

# setup <repo in the unit's row> <loss json> [dispatch id niwa lists]: a fresh
# instance, finished job, transcript, both listings, the sealed verdict, the
# record with the unit's merged row, the unit's row for the act and an empty log.
setup() {
    rm -rf "$T/archive" "$T/ksess" "$T/requests" "$HOME/.claude" "$IP" "$STUB" "$T/hook-ran" "$T/filter-ran" "$T/ssh-ran"
    mkdir -p "$STUB" "$IP" "$HOME/.claude/projects/$ENC" "$HOME/.claude/jobs/$JID" "$T/ksess"
    : >"$STUB/log"; : >"$STUB/gitlog"; : >"$STUB/entries"
    printf '%s\n' "$2" >"$STUB/loss"
    holding w5 "$(jq -nc --arg r "$1" '{repo: $r, branch: "feat/w5"}')" >"$STUB/row.json"
    printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:00:30.000Z","message":{"id":"m1","usage":{"input_tokens":1,"output_tokens":7}}}\n' "$IP" >"$TR"
    printf '{"state":"done","createdAt":"2026-10-01T09:00:00.000Z","sessionId":"%s"}\n' "$SID" >"$HOME/.claude/jobs/$JID/state.json"
    jq -nc --arg p "$IP" --arg d "${3:-$DID}" '[{name: "tsuku+w5", path: $p, dispatch_id: $d}]' >"$STUB/niwa.json"
    jq -nc --arg p "$IP" --arg s "$SID" '[{id: "4b3597d2", cwd: $p, sessionId: $s, state: "done"}]' >"$STUB/agents.json"
    printf 'topic w5\ninstance tsuku+w5 %s\njob %s %s\ntranscript %s\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\ndispatch %s\nkeyseal %s\n' \
        "$IP" "$JID" "$SID" "$TR" "$DID" "$KS" >"$VERDICT_FILE"
    db_init
    seed_session "$SR" "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding w5 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" '.holdings = [$a]')"
}
# shellcheck disable=SC2034 # ERR is there to read when a case fails
pass() {
    OUT=$(printf 'tsuku+w5\n' | (cd "$T/ws" && bash "$PLUGIN/teardown-pass.sh" run --cleanup --session "$SR" --keyseal "$KS" 2>"$STUB/err"))
    RC=$?
    ERR=$(cat "$STUB/err")
    LAST=$(printf '%s\n' "$OUT" | tail -n 1)
    ARCHD=$(ls -d "$T/archive"/*w5-"$JID" 2>/dev/null | head -n 1)
    RES=$(head -1 "$ARCHD/RESULT" 2>/dev/null)
}
cleanup_calls() { grep -c '^niwa cleanup ' "$STUB/log"; }
retire() { (cd "$T/ws" && hw --topic w5 --retire) >"$T/retire.out" 2>"$T/retire.err"; }
entries() { grep '^Teardown held:' "$STUB/entries" 2>/dev/null; }
count_log() { grep -c -- "$1" "$STUB/log"; }
left_held() {
    [ -d "$IP" ] && ok "$1: the instance is still there" || bad "$1: the instance is still there" "$IP"
    eq "$1: the row stays in the record" w5 "$(rows)"
}

LOSS_COMMITS='{"repo":"widgets","kind":"unpushed","detail":"1 commit on feat/w5"}'


LOSS_COMMITS='{"repo":"widgets","kind":"unpushed","detail":"1 commit on feat/w5"}'
defects() { grep '^Teardown defect:' "$STUB/entries" 2>/dev/null; }
kept_entries() { grep '^Teardown kept:' "$STUB/entries" 2>/dev/null; }
# prhead: the pull request's head is the branch's head (the merged diff carries
# the item's changes).
prhead() { "$REAL_GIT" -C "$IP/widgets" rev-parse refs/heads/feat/w5 >"$STUB/pr_head"; }
reset_coord() { rm -rf "$KOTO_STORE/context/$SR/coord"; }
ask() { (cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 "$@" 2>"$STUB/ask.err"); }
forced_calls() { grep -c -- '--discard-unpushed' "$STUB/log"; }
# reap_calls: how many removal questions were asked. Each plain cleanup ask is
# preceded by one; a forced ask is not.
reap_calls() { cat "$STUB/reap.log" 2>/dev/null | grep -c .; }
cnt() { jq -r .count "$KOTO_STORE/context/$SR/coord/teardown_retry/tsuku_w5.json"; }

echo "== a fully accounted held unit is discarded and its row retired =="
setup acme/widgets "$LOSS_COMMITS"
jq -nc '{repo:"widgets",kind:"stash",detail:"1 stash"}' >>"$STUB/loss"
jq -nc '{repo:"widgets",kind:"untracked",detail:"2 untracked files"}' >>"$STUB/loss"
reset_coord
clone widgets
prhead
echo held >"$STUB/mode"
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "niwa was asked three times, the last with --discard-unpushed" "3 1" "$(cleanup_calls) $(forced_calls)"
eq "  ... in order: ask, release, ask, forced ask" "cleanup release cleanup cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... the question was asked before each plain ask only, not before the forced one" "2" "$(reap_calls)"
LASTASK=$(grep '^niwa cleanup' "$STUB/log" | tail -n 1)
case "$LASTASK" in *"--discard-unpushed tsuku+w5") true ;; *) false ;; esac && ok "  ... the flag stands before the instance name" || bad "  ... the flag stands before the instance name" "$(tail -n 2 "$STUB/log")"
if [ -s "$ARCHD/bundles/widgets.bundle" ] && "$REAL_GIT" bundle verify "$ARCHD/bundles/widgets.bundle" >/dev/null 2>&1; then ok "the archive holds a bundle of the unpushed commits, and it verifies"; else bad "the archive holds a bundle of the unpushed commits" "$(ls "$ARCHD" 2>&1)"; fi
ACC=$(grep '^Teardown accounting:' "$STUB/entries")
case "$ACC" in *"acme/widgets#600 merged"*"scratch of the worker: stash"*"scratch of the worker: untracked"*) ok "the accounting names each item and its reason" ;; *) bad "the accounting names each item and its reason" "$ACC" ;; esac
eq "the judgment is in the record" "tsuku+w5 widgets" "$(jq -r '"\(.instance) \(.bundles | join(" "))"' "$KOTO_STORE/context/$SR/coord/teardown_judgment.json")"
eq "no defect and no kept finding" "0 0" "$(defects | grep -c .) $(kept_entries | grep -c .)"
retire; eq "  ... and --retire takes the row out" "0 []" "$? [$(rows)]"

echo "== a held question answer gets the acts, then the question again, then cleanup =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
prhead
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "  ... the question was asked twice, the cleanup once, never forced" "2 1 0" "$(reap_calls) $(cleanup_calls) $(forced_calls)"
eq "  ... in order: the release the acts made, then the cleanup" "release cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
case "$(grep '^niwa release' "$STUB/log")" in *"--repo widgets --branch feat/w5 --pr 600"*) ok "  ... the release names the repository and branch from the check" ;; *) bad "  ... the release names the repository and branch from the check" "$(cat "$STUB/log")" ;; esac
eq "no defect and no kept finding" "0 0" "$(defects | grep -c .) $(kept_entries | grep -c .)"
retire; eq "  ... and --retire takes the row out" "0 []" "$? [$(rows)]"

echo "== a held question naming a clone as group/repo acts on that clone =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone tools/widgets
prhead_group() { "$REAL_GIT" -C "$IP/tools/widgets" rev-parse refs/heads/feat/w5 >"$STUB/pr_head"; }
prhead_group
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
echo tools/widgets >"$STUB/qrepo"
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
case "$(grep '^niwa release' "$STUB/log")" in *"--repo tools/widgets --branch feat/w5 --pr 600"*) ok "  ... the release names the clone by its path under the instance" ;; *) bad "  ... the release names the clone by its path under the instance" "$(cat "$STUB/log")" ;; esac
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
prhead
echo removed >"$STUB/mode"
echo held-sticky >"$STUB/qmode"
echo "../widgets" >"$STUB/qrepo"
pass
eq "a repo path with .. gets no act and no cleanup" "0 0" "$(grep -c '^niwa release' "$STUB/log") $(cleanup_calls)"
rm -f "$STUB/qrepo"

echo "== a group/repo clone is bundled under its whole path =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone tools/widgets
"$REAL_GIT" -C "$IP/tools/widgets" rev-parse refs/heads/feat/w5 >"$STUB/pr_head"
echo removed >"$STUB/mode"
echo held-sticky >"$STUB/qmode"
echo tools/widgets >"$STUB/qrepo"
pass
eq "the pass is done after the accounting and the forced ask" "0 teardown-pass: done $ARCHD" "$RC $LAST"
[ -s "$ARCHD/bundles/tools~widgets.bundle" ] && ok "  ... the bundle is named from the whole path" || bad "  ... the bundle is named from the whole path" "$(ls -R "$ARCHD" 2>&1 | head)"
eq "  ... the judgment names that bundle" "tools~widgets" "$(jq -r '.bundles | join(" ")' "$KOTO_STORE/context/$SR/coord/teardown_judgment.json")"

echo "== two clones sharing a last part in different groups are not acted on =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone a/widgets
clone b/widgets
"$REAL_GIT" -C "$IP/a/widgets" rev-parse refs/heads/feat/w5 >"$STUB/pr_head"
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
echo "a/widgets b/widgets" >"$STUB/qrepo"
pass
eq "the pass exits 2: nothing acted on, nothing removed" 2 "$RC"
eq "  ... no release, no push, no cleanup" "0 0 0" "$(grep -c '^niwa release' "$STUB/log") $(grep -c ' push ' "$STUB/gitlog") $(cleanup_calls)"
case "$(cat "$STUB/entries")" in *"two held repositories are both named widgets"*) ok "  ... the record says the two share a name" ;; *) bad "  ... the record says the two share a name" "$(cat "$STUB/entries")" ;; esac
left_held "same-named clones"

echo "== a question-derived session item reaches niwa stop, for the unit's own session only =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
printf '%s-6184-4a48-9e0a-%s\n' 4b3597d2 0123456789ab >"$STUB/qsession"
pass
eq "the unit's own session id (a full UUID of its job): stopped, then asked again, then done" "0 1" "$RC $(grep -c '^niwa stop' "$STUB/log")"
eq "  ... in order: stop, cleanup" "stop cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
setup acme/widgets "$LOSS_COMMITS"
reset_coord
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
printf '%s-6184-4a48-9e0a-%s\n' deadbeef 0123456789ab >"$STUB/qsession"
pass
eq "another session's id: no stop, no cleanup, the unit kept" "2 0 0" "$RC $(grep -c '^niwa stop' "$STUB/log") $(cleanup_calls)"
left_held "another session"

echo "== a check with no items (an older niwa) gets no act and no cleanup =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
prhead
echo removed >"$STUB/mode"
echo held >"$STUB/qmode"
: >"$STUB/qnoitems"
pass
eq "the pass exits 2" 2 "$RC"
eq "  ... no act ran (no release, stop or push) and cleanup was never called" "0 0 0 0" "$(grep -c '^niwa release' "$STUB/log") $(grep -c '^niwa stop' "$STUB/log") $(grep -c ' push ' "$STUB/gitlog") $(cleanup_calls)"
left_held "no items"

echo "== a question still held after the acts goes on to the accounting, never to cleanup =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
prhead
echo held-forced >"$STUB/mode"
echo held-sticky >"$STUB/qmode"
pass
eq "the pass exits 2 on the forced ask's refusal" 2 "$RC"
eq "  ... the question was asked twice, and the only cleanup was the forced one" "2 1 1" "$(reap_calls) $(cleanup_calls) $(forced_calls)"
eq "  ... one defect entry, no kept finding" "1 0" "$(defects | grep -c .) $(kept_entries | grep -c .)"
left_held "still-held question"

echo "== a file list that can't be refreshed proves nothing scratch =="
setup acme/widgets "$LOSS_COMMITS"
jq -nc '{repo:"widgets",kind:"stash",detail:"1 stash"}' >>"$STUB/loss"
jq -nc '{repo:"widgets",kind:"untracked",detail:"2 untracked files"}' >>"$STUB/loss"
reset_coord
clone widgets
prhead
echo held >"$STUB/mode"
touch "$STUB/prlist-fails"
pass
eq "the pass exits 5, could not check, asked again later" 5 "$RC"
case "$LAST" in *"could not check"*"nothing was discarded"*) ok "  ... the last line says it could not check" ;; *) bad "  ... the last line says it could not check" "$LAST" ;; esac
eq "  ... niwa was never asked with --discard-unpushed" 0 "$(forced_calls)"
[ ! -d "$ARCHD/bundles" ] && ok "  ... nothing was bundled" || bad "  ... nothing was bundled" "$(ls "$ARCHD/bundles")"
eq "  ... no kept finding and no defect" "0 0" "$(kept_entries | grep -c .) $(defects | grep -c .)"
left_held "an unrefreshed file list"
# It is a could-not-check like niwa's: bounded at three passes in a row.
rm -f "$STUB/acted"; pass
eq "pass 2: exit 5, no defect" "5 0" "$RC $(defects | grep -c .)"
rm -f "$STUB/acted"; pass
eq "pass 3: exit 2, one defect entry" "2 1" "$RC $(defects | grep -c .)"
case "$(defects)" in *"key tsuku+w5|could-not-check:unchecked"*"No question was raised"*) ok "  ... the entry names the unit and the cause" ;; *) bad "  ... the entry names the unit and the cause" "$(defects)" ;; esac
eq "  ... still nothing discarded" 0 "$(forced_calls)"
rm -f "$STUB/acted"; pass
eq "pass 4: exit 2, and no second defect entry" "2 1" "$RC $(defects | grep -c .)"
left_held "after the defect"
# Once the list can be read, the pass goes on and the count resets.
rm -f "$STUB/prlist-fails" "$STUB/acted"
pass
eq "with the list readable: the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "  ... and the count is reset" 0 "$(jq -r .count "$KOTO_STORE/context/$SR/coord/teardown_unchecked/tsuku_w5.json")"

echo "== a file list that may be cut short proves nothing scratch =="
for cap in prs files; do
    setup acme/widgets "$LOSS_COMMITS"
    jq -nc '{repo:"widgets",kind:"stash",detail:"1 stash"}' >>"$STUB/loss"
    jq -nc '{repo:"widgets",kind:"untracked",detail:"2 untracked files"}' >>"$STUB/loss"
    reset_coord
    clone widgets
    prhead
    echo held >"$STUB/mode"
    if [ "$cap" = prs ]; then
        jq -nc '[range(50) | {headRepositoryOwner: {login: "acme"}, files: [{path: "docs/x\(.).md"}]}]' >"$STUB/prlist.json"
    else
        jq -nc '[{headRepositoryOwner: {login: "acme"}, files: [range(100) | {path: "src/f\(.).go"}]}]' >"$STUB/prlist.json"
    fi
    pass
    rm -f "$STUB/prlist.json"
    eq "$cap cap reached: exit 5, never a forced ask" "5 0" "$RC $(forced_calls)"
    case "$LAST" in *"could not check"*) ok "  ... the last line says it could not check" ;; *) bad "  ... the last line says it could not check" "$LAST" ;; esac
    left_held "the $cap cap"
done

echo "== an item with no reason keeps the unit =="
setup acme/widgets "$LOSS_COMMITS"
jq -nc '{repo:"widgets",kind:"stash",detail:"1 stash"}' >>"$STUB/loss"
reset_coord
clone widgets
printf 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef\n' >"$STUB/pr_head"   # the pull request carries something else
echo held >"$STUB/mode"
pass
eq "the pass exits 4, distinct from a defect" 4 "$RC"
case "$LAST" in *"kept at ask"*) ok "the last line says kept" ;; *) bad "the last line says kept" "$LAST" ;; esac
eq "niwa was asked twice and never with --discard-unpushed" "2 0" "$(cleanup_calls) $(forced_calls)"
eq "RESULT says kept" "kept at ask" "$(printf '%s' "$RES" | cut -c1-11)"
left_held "kept"
K=$(kept_entries)
eq "one Teardown kept finding" 1 "$(printf '%s\n' "$K" | grep -c .)"
case "$K" in *"unpushed in widgets on feat/w5"*) ok "  ... naming the unaccounted commits" ;; *) bad "  ... naming the unaccounted commits" "$K" ;; esac
case "$K" in *"stash in widgets"*) bad "  ... and not the stash, which is scratch" "$K" ;; *) ok "  ... and not the stash, which is scratch" ;; esac
eq "no defect" 0 "$(defects | grep -c .)"
[ ! -d "$ARCHD/bundles" ] && ok "nothing was bundled" || bad "nothing was bundled" "$(ls "$ARCHD/bundles")"
# The same pass again with the act undone: the finding is not repeated.
rm -f "$STUB/acted"
pass
eq "a rerun exits 4 again" 4 "$RC"
eq "  ... and adds no second finding" 1 "$(kept_entries | grep -c .)"
# An untracked file the record lists as a deliverable is no scratch.
setup acme/widgets '{"repo":"widgets","kind":"untracked","detail":"1 file","path":"notes.txt"}'
reset_coord
clone widgets
prhead
echo held >"$STUB/mode"
printf 'widgets/notes.txt\n' | koto context add "$SR" "coord/unit_files/w5" >/dev/null
pass
eq "an untracked deliverable the record names: kept, exit 4" 4 "$RC"
eq "  ... nothing discarded" 0 "$(forced_calls)"

echo "== three could-not-check passes end in one defect =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
echo cnc >"$STUB/mode"
pass
eq "pass 1: exit 5, one ask, no defect" "5 1 0" "$RC $(cleanup_calls) $(defects | grep -c .)"
case "$LAST" in *"incomplete at ask: could-not-check"*) ok "  ... the last line says could-not-check" ;; *) bad "  ... the last line says could-not-check" "$LAST" ;; esac
eq "  ... the count is 1" 1 "$(cnt)"
left_held "pass 1"
pass
eq "pass 2: exit 5, no defect, count 2" "5 0 2" "$RC $(defects | grep -c .) $(cnt)"
pass
eq "pass 3: exit 2, one defect entry" "2 1" "$RC $(defects | grep -c .)"
case "$LAST" in *"defect"*) ok "  ... the last line says defect" ;; *) bad "  ... the last line says defect" "$LAST" ;; esac
case "$(defects)" in *"key tsuku+w5|could-not-check:fetch-failed"*"Remedies tried"*) ok "  ... the entry carries the key, niwa's answer and the remedies" ;; *) bad "  ... the entry carries the key, niwa's answer and the remedies" "$(defects)" ;; esac
left_held "pass 3"
pass
eq "pass 4, a rerun: still exactly one defect entry" 1 "$(defects | grep -c .)"
case "$LAST" in *"already on the record"*) ok "  ... the rerun says so" ;; *) bad "  ... the rerun says so" "$LAST" ;; esac
pass
eq "pass 5: still one" 1 "$(defects | grep -c .)"
eq "no release or stop ran" "0 0" "$(count_log '^niwa release ') $(count_log '^niwa stop ')"

echo "== the count: one pass counts once, another answer resets =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
echo cnc >"$STUB/mode"
ask --pass-id p1 >/dev/null; ask --pass-id p1 >/dev/null
eq "two answers in one pass count once" 1 "$(cnt)"
ask --pass-id p2 >/dev/null
eq "a second pass makes it 2" 2 "$(cnt)"
echo held-forced >"$STUB/mode"
ask --pass-id p3 >/dev/null; RCH=$?
eq "a held answer resets the count" "10 0" "$RCH $(cnt)"
echo cnc >"$STUB/mode"
ask --pass-id p4 >/dev/null; ask --pass-id p5 >/dev/null; RC5=$?
eq "two more in a row are not yet a defect" "11 2 0" "$RC5 $(cnt) $(defects | grep -c .)"
ask --pass-id p6 >/dev/null; RC6=$?
eq "the third in a row is a defect, exit 12, one entry" "12 3 1" "$RC6 $(cnt) $(defects | grep -c .)"

echo "== a forced ask that niwa refuses is a defect, once =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
prhead
echo held-forced >"$STUB/mode"
pass
eq "the pass exits 2 after the forced ask" "2 1" "$RC $(forced_calls)"
eq "  ... and the question was asked before each plain ask only" "$(( $(cleanup_calls) - $(forced_calls) ))" "$(reap_calls)"
eq "one defect entry" 1 "$(defects | grep -c .)"
case "$(defects)" in *"key tsuku+w5|forced:unpushed-work"*"--discard-unpushed"*) ok "  ... naming the forced ask" ;; *) bad "  ... naming the forced ask" "$(defects)" ;; esac
left_held "refused forced ask"
rm -f "$STUB/acted"
pass
eq "a rerun adds no second entry and makes no second forced ask" "1 1" "$(defects | grep -c .) $(forced_calls)"

echo "== a lineage that doesn't match exits 13 and asks nothing =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
echo held >"$STUB/mode"
jq -nc --arg i tsuku+w5 '{instance: $i, accounted: ["x"], bundles: []}' | koto context add "$SR" coord/teardown_judgment.json >/dev/null
ask --discard-unpushed --dispatch d-other --path "$IP" --topic w5 --archive "$T/archive/x" >/dev/null; RCL=$?
eq "exit 13 and niwa was never asked" "13 0" "$RCL $(cleanup_calls)"
ask --discard-unpushed --dispatch "$DID" --path "$IP" --topic w5 --archive "$T/archive/x" >/dev/null; RCL=$?
eq "the right dispatch id: the forced ask runs and removes" "0 1" "$RCL $(cleanup_calls)"

echo "== missing bundles are a defect and ask nothing =="
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
echo held >"$STUB/mode"
jq -nc --arg i tsuku+w5 '{instance: $i, accounted: ["x"], bundles: ["widgets"]}' | koto context add "$SR" coord/teardown_judgment.json >/dev/null
mkdir -p "$T/archive/y"
ask --discard-unpushed --dispatch "$DID" --path "$IP" --topic w5 --archive "$T/archive/y" >/dev/null; RCB=$?
eq "exit 12, niwa never asked, one defect entry" "12 0 1" "$RCB $(cleanup_calls) $(defects | grep -c .)"
setup acme/widgets "$LOSS_COMMITS"
reset_coord
clone widgets
ask --discard-unpushed --dispatch "$DID" --path "$IP" --topic w5 --archive "$T/archive/y" >/dev/null; RCB=$?
eq "no accounting in the record: exit 12, niwa never asked, one defect entry" "12 0 1" "$RCB $(cleanup_calls) $(defects | grep -c .)"
case "$(defects | tail -n 1)" in *"no-accounting"*) ok "the entry names the cause" ;; *) bad "the entry names the cause" "$(defects | tail -n 1)" ;; esac

# Read here too: the cases below start $STUB afresh, and with it this file.
eq "no other niwa command ran" "" "$(cat "$STUB/other" 2>/dev/null)"

echo "== teardown-defect.sh cut at each point between its writes and run again =="
. "$HERE/testdata/test_cut.sh"
# With the real entry writer, so the entry is counted in the record itself.
defect_setup() {
    setup acme/widgets "$LOSS_COMMITS"
    reset_coord
    found_session "$SR" "$(roadmap_vars plugin-system)"
    log_to "$SR" destroy teardown_confirm
    log_to "$SR" teardown_confirm teardown_defect
    printf 'w5' | koto context add "$SR" teardown_topic
    printf '{"reason":"the instance is still there"}' | koto context add "$SR" coord/teardown_confirm.json
}
defect_row() { jq -r .key "$KOTO_STORE/context/$SR/coord/teardown_defect/unit-w5.json" 2>/dev/null; }
defect_entries() { bash "$HERE/state-entry.sh" --session "$SR" --list 2>/dev/null | jq '[.[] | select(.text | startswith("Teardown defect: key w5|confirm-incomplete."))] | length'; }
n=0
while :; do
    n=$((n + 1))
    defect_setup
    CUT_NTH=$n cut_run after 'koto context add *' bash "$HERE/teardown-defect.sh" --session "$SR"
    cut_hit || break
    if [ -z "$(defect_row)" ] || [ "$(defect_entries)" = 1 ]; then ok "cut after write $n: no row says an entry exists that doesn't"
    else bad "cut after write $n: no row says an entry exists that doesn't" "row $(defect_row), $(defect_entries) entries"; fi
    OUT=$(bash "$HERE/teardown-defect.sh" --session "$SR" 2>"$T/err"); rc=$?
    eq "cut after write $n and run again: leaves one entry and one row" "0 1 w5|confirm-incomplete" "$rc $(defect_entries) $(defect_row)"
    case "$OUT" in "defect-recorded sealed:"*) ok "  ... and the rerun seals defect-recorded" ;; *) bad "  ... and the rerun seals defect-recorded" "$OUT $(cat "$T/err")" ;; esac
done
if [ "$n" -gt 2 ]; then ok "the cuts covered both writes"; else bad "the cuts covered both writes" "$((n - 1)) cut: $(cat "$T/cut/err")"; fi
eq "a run that isn't cut leaves one entry and one row" "0 1 w5|confirm-incomplete" "$CUT_RC $(defect_entries) $(defect_row)"
bash "$HERE/teardown-defect.sh" --session "$SR" >/dev/null 2>&1
eq "  ... and a second visit adds no second entry" "0 1" "$? $(defect_entries)"

# The step has koto's 30 seconds and each entry is a koto process, so neither
# it nor a run again after a cut reads the entries written before it arrived.
defect_setup
old_entries "$SR" 20
entry_reader "$T/reader"
PATH="$T/reader:$PATH" CUT_NTH=1 cut_run after 'koto context add * record/entries/*' bash "$HERE/teardown-defect.sh" --session "$SR"
cut_hit && ok "a defect on a record of 20 older entries is cut after its entry" || bad "a defect on a record of 20 older entries is cut after its entry" "$(cat "$T/cut/err")"
PATH="$T/reader:$PATH" bash "$HERE/teardown-defect.sh" --session "$SR" >/dev/null 2>"$T/err"; rc=$?
eq "  ... and run again: one entry and one row" "0 1 w5|confirm-incomplete" "$rc $(defect_entries) $(defect_row)"
eq "  ... having read its own entry and none of the older ones" record/entries/000021 "$(LC_ALL=C sort -u "$T/reader/entry-reads")"

# Cut between its two writes, and the entry can't be read when it runs again:
# koto answers it with nothing (empty), or its read or the list of the entries
# fails. That isn't a record without the entry, so nothing is written and the
# step stops; the run after that finds the entry.
# The text file a refusal leaves for its command stays in this test's folder.
export TMPDIR="$T"
mkdir -p "$T/noentry"
cat >"$T/noentry/koto" <<EOF
#!/usr/bin/env bash
case "\$NOENTRY \$*" in
    "empty context get "*" record/entries/"*) exit 0 ;;
    "get context get "*" record/entries/"*|"list context list --prefix record/entries/ "*) echo "made up" >&2; exit 3 ;;
esac
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/noentry/koto"
for how in empty get list; do
    defect_setup
    CUT_NTH=1 cut_run after 'koto context add * record/entries/*' bash "$HERE/teardown-defect.sh" --session "$SR"
    cut_hit && ok "a defect cut after its entry, before one that can't be read ($how)" || bad "a defect cut after its entry, before one that can't be read ($how)" "$(cat "$T/cut/err")"
    OUT=$(NOENTRY=$how PATH="$T/noentry:$PATH" bash "$HERE/teardown-defect.sh" --session "$SR" 2>"$T/err"); rc=$?
    eq "  ... run again: stops with no second entry, no row and no verdict" "2 1  " "$rc $(defect_entries) $(defect_row) $OUT"
    grep -q "cannot list the record's entries: " "$T/err" && ok "  ... saying that the entries can't be listed" || bad "  ... saying that the entries can't be listed" "$(cat "$T/err")"
    bash "$HERE/teardown-defect.sh" --session "$SR" >/dev/null 2>"$T/err"; rc=$?
    eq "  ... and once it reads again: one entry and one row" "0 1 w5|confirm-incomplete" "$rc $(defect_entries) $(defect_row)"
done

# Another entry, written since the run came here, that always reads back empty:
# the step can't go on by itself, and the commands it prints get it through
# while that entry stays empty. --entry takes only this defect's entry.
defect_setup
echo "An entry that has nothing to do with the defect." >"$T/other.txt"
OTHER=$(bash "$HERE/state-entry.sh" --session "$SR" --kind entry --text-file "$T/other.txt" 2>"$T/err")
echo "Another one, which can be read." >"$T/other.txt"
READS=$(bash "$HERE/state-entry.sh" --session "$SR" --kind entry --text-file "$T/other.txt" 2>>"$T/err")
eq "a defect beside another entry that reads back empty: both others are there" "record/entries/000001 record/entries/000002" "$OTHER $READS"
mkdir -p "$T/oneempty"
cat >"$T/oneempty/koto" <<EOF
#!/usr/bin/env bash
case "\$*" in "context get "*" $OTHER") exit 0 ;; esac
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/oneempty/koto"
OUT=$(PATH="$T/oneempty:$PATH" bash "$HERE/teardown-defect.sh" --session "$SR" 2>"$T/err"); rc=$?
eq "  ... the step stops with nothing written" "2 0  " "$rc $(defect_entries) $(defect_row) $OUT"
grep -qF "$OTHER reads back empty and may be this defect" "$T/err" && ok "  ... and names the empty entry" || bad "  ... and names the empty entry" "$(cat "$T/err")"
sed -n 's/^1\. .* out: //p' "$T/err" >"$T/hand1.sh"
sed -n 's/^2\. .*file first): //p' "$T/err" >"$T/hand2.sh"
sed -n 's/^3\. .*tick again: //p' "$T/err" >"$T/hand3.txt"
hand() { PATH="$T/oneempty:$PATH" bash "$@"; }
eq "  ... the first command lists the other entry only" "2" "$(hand "$T/hand1.sh" 2>>"$T/err" | jq -r 'map(.id) | join(" ")')"
for bad_one in "$OTHER" "$READS" 000009; do
    sed "s|<id>|$bad_one|" "$T/hand3.txt" >"$T/hand3.sh"
    hand "$T/hand3.sh" >/dev/null 2>"$T/hand.err"; rc=$?
    eq "  ... --entry $bad_one is refused and stores no row" "65 " "$rc $(defect_row)"
    grep -q "isn't this defect's" "$T/hand.err" && ok "  ...   and says why" || bad "  ...   and says why" "$(cat "$T/hand.err")"
done
WROTE=$(hand "$T/hand2.sh" 2>"$T/hand.err"); rc=$?
eq "  ... the second command writes the defect" "0 record/entries/000003 1" "$rc $WROTE $(defect_entries)"
sed "s|<id>|$WROTE|" "$T/hand3.txt" >"$T/hand3.sh"
# jq failing on the list isn't an answer about the entry.
mkdir -p "$T/badjq"
cat >"$T/badjq/jq" <<EOF
#!/usr/bin/env bash
case "\$*" in *'any(.[]; .id == \$n'*) echo "jq: error: planted failure" >&2; exit 5 ;; esac
exec "$(command -v jq)" "\$@"
EOF
chmod +x "$T/badjq/jq"
PATH="$T/badjq:$PATH" hand "$T/hand3.sh" >/dev/null 2>"$T/hand.err"; rc=$?
eq "  ... jq failing on the list stops --entry with 2 and stores no row" "2 " "$rc $(defect_row)"
grep -q "planted failure" "$T/hand.err" && ok "  ...   and gives jq's words" || bad "  ...   and gives jq's words" "$(cat "$T/hand.err")"
OUT=$(hand "$T/hand3.sh" 2>"$T/hand.err"); rc=$?
eq "  ... the third stores its row, with no verdict" "0 w5|confirm-incomplete " "$rc $(defect_row) $OUT"
OUT=$(PATH="$T/oneempty:$PATH" bash "$HERE/teardown-defect.sh" --session "$SR" 2>"$T/err"); rc=$?
eq "  ... and the step then finishes, the defect there once" "0 1" "$rc $(defect_entries)"
case "$OUT" in "defect-recorded sealed:"*) ok "  ... sealing defect-recorded" ;; *) bad "  ... sealing defect-recorded" "$OUT $(cat "$T/err")" ;; esac
bash "$HERE/teardown-defect.sh" --session "$SR" --entry x >/dev/null 2>&1
eq "--entry with something that isn't a number is a usage error" 64 "$?"

# A reason the record refuses (a home-directory path, on a public host) is
# refused every time, and the entry now goes first: without its own answer the
# defect would never be recorded and every visit would end here.
defect_setup
printf '{"reason":"the instance is still at /ho''me/someone/ws"}' | koto context add "$SR" coord/teardown_confirm.json
OUT=$(bash "$HERE/teardown-defect.sh" --session "$SR" 2>"$T/err"); rc=$?
eq "a reason the record refuses: the entry is written without it, once, with its row" "0 1 w5|confirm-incomplete" "$rc $(defect_entries) $(defect_row)"
case "$(bash "$HERE/state-entry.sh" --session "$SR" --list 2>/dev/null | jq -r '.[].text')" in
    *"/ho""me/someone"*) bad "  ... saying the reason can't be kept" "the path is in the record" ;;
    *"its reason can't be kept in this record"*) ok "  ... saying the reason can't be kept" ;;
    *) bad "  ... saying the reason can't be kept" "$OUT $(cat "$T/err")" ;;
esac
bash "$HERE/teardown-defect.sh" --session "$SR" >/dev/null 2>&1
eq "  ... and a second visit adds no second entry" "0 1" "$? $(defect_entries)"

echo "== nothing here raises a question or adds a step =="
eq "no other niwa command ran" "" "$(cat "$STUB/other" 2>/dev/null)"
[ -z "$(cat "$T/violations" 2>/dev/null)" ] && ok "no case called anything outside the scratch root" || bad "no case called anything outside the scratch root" "$(cat "$T/violations")"
done_tests teardown-defect_test
