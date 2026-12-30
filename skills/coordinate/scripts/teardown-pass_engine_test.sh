#!/usr/bin/env bash
# teardown-pass_engine_test.sh -- a full teardown pass in real koto.
#
# The skeleton template is cut from coordinate.md: teardown,
# teardown_handoff, destroy, teardown_confirm and teardown_defect unchanged,
# with record and surface as terminal stand-ins. koto, its session
# store and coord-log.sh are real, and so are the locator, the verdict, the
# pass and the confirm check. niwa, claude, gh and the record's
# state-holding.sh are stand-ins over a stand-in instance (a clone of a local
# origin) and a stand-in Claude Code job (a job directory, a transcript and a
# listing) under a test HOME. state-entry.sh is a stand-in too, so the cost
# capture's post can be counted.
#
# Proves: a durable, merged, handed-off worker reaches destroy with one sealed
# verdict naming its instance, job, transcript, pull request and handoff; the
# pass run with that verdict's key seal archives the instance's Claude Code
# project directory (the transcript and its subagents, in claude-projects/,
# and no transcript/), the job's state.json, timeline.jsonl and tmp/, and the
# worker's koto sessions (by
# execution directory, and nothing else), with a manifest whose hashes hold;
# it runs exactly one `niwa destroy <name>`, unforced, at the workspace root,
# and exactly one `claude rm <job>`, confirms both listings, and leaves the
# transcript where it was; with the row removed, `destroyed` passes
# teardown_confirm to record. A second pass on the same verdict refuses and
# removes nothing. teardown_handoff refuses to surface, nothing removed and
# teardown_topic cleared, when the pull request isn't merged (the seal's other
# refusals are teardown-handoff_test.sh's). The pass refuses a key seal that
# isn't the verdict's, a pull request no longer merged, and a job that since the verdict took a live pid, whose state file
# reads working, or that left the listing (the listing's state alone, which Claude Code
# 2.1.309 reports as working for every job, changes nothing); it
# reports incomplete when the removal fails after the destroy; and
# teardown_confirm refuses a `destroyed` no pass backs. The verdict carries
# niwa's dispatch id (`invalid` outside its shape) and the pass writes it into
# teardown.json, which the MANIFEST lists; the capture (the real
# unit-cost.sh, posting through a state-entry.sh stand-in) posts one `cost`
# entry.
#
# A unit torn down outside the pass (`teardown: removed`, its instance and
# job gone): the locator answers absent and the run reaches destroy with a
# `removed yes` verdict whose instance path comes from the worker's koto
# session, or from a transcript's cwd when there is none; the pass archives
# the surviving project directory (transcript and subagents) and the koto
# session with
# teardown.json (no dispatch id), posts one `cost` entry, runs no destroy and
# no rm, and teardown_confirm passes it to record, never to surface. With
# two main session transcripts the later first event is the worker's and
# keys the archive; with none the pass archives and posts nothing and still
# confirms. A `stopped` whose instance is gone goes back to teardown with
# teardown_topic kept. `removed` with the instance still listed, a job
# listed at the path, a session for the topic in niwa's listing, or two
# candidate paths ends at surface with nothing removed, and a job listed
# after the verdict makes the pass refuse. (teardown-pass_test.sh feeds the
# pass verdict fields no seal would carry.)
#
# The owner's answer after a teardown: two finished worker sessions in real
# koto, each with a question waiting on person:owner, go through the whole
# pass with the real teardown-questions.sh. The instance is gone, koto still
# holds both sessions and both questions wait on the owner, one record entry
# each. An answer given then shows in `shirabe question pending` at the
# coordinator, under `unseen`; an answer given once another run has replaced
# the coordinator shows there, and both show in the run that replaces that one.
# A worker's run with no dispatcher gets a link to the coordinator, so its
# answer shows there too. One that another run dispatched can't get one: the
# pass refuses with the instance untouched, and is done once the owner has
# answered.
# One a run asked another run, passed up to the owner by either: when the file
# koto keeps that pass-up in is cut short or can't be read, or its folder
# can't, the pass refuses with nothing carried, recorded or removed, and is
# done, leaving the question with the owner, once it reads again.
#
# Needs koto, git and jq; skips itself (exit 87) without koto. shirabe comes
# from SHIRABE_BIN, else the tree's target/release/shirabe, else PATH.
# Usage: bash skills/coordinate/scripts/teardown-pass_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
. "$HERE/../../../scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-pass-engine.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */teardown-pass-engine.*) rm -rf "$T" ;; esac'
# Its own HOME and koto home, inside the scratch directory, so suites run
# side by side share no path.
export HOME="$T/home" GIT_CEILING_DIRECTORIES="$T" KOTO_SESSIONS_BASE="$T/koto-home"
unset XDG_DATA_HOME TEARDOWN_ARCHIVE_DIR TEARDOWN_CLAUDE_HOME TEARDOWN_KOTO_SESSIONS
mkdir -p "$HOME" "$KOTO_SESSIONS_BASE"
cd "$T" || exit 1
# The real koto runs here, so its session store must be this suite's own:
# before any koto command, the directory it resolves for a session has to be
# under the scratch directory, or nothing runs.
case "$(koto session dir teardown-pass-engine-probe 2>&1)" in
    "$T"/*) ;;
    *) echo "FAIL: koto's session directory is not under $T; no engine case ran"; exit 1 ;;
esac
git config --file "$HOME/.gitconfig" user.email t@example.invalid
git config --file "$HOME/.gitconfig" user.name t

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }
has()  { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1" "missing [$3] in [$2]" ;; esac; }
. "$HERE/testdata/engine-why.sh"
why_on_fail fail

# --- the plugin tree ------------------------------------------------------------------------------

PR="$T/plugin"
S="$PR/skills/coordinate/scripts"
mkdir -p "$S" "$PR/skills/coordinate/koto-templates"
for f in teardown-ask.sh teardown-act.sh unit-files.sh; do cp "$HERE/$f" "$S/$f"; done
for f in dispatch-common.sh archive-common.sh github-refs.sh coord-log.sh \
    coord-verdict.sh teardown-handoff.sh teardown-locate.sh teardown-pass.sh teardown-defect.sh teardown-row-gate.sh unit-cost.sh worker-join.sh state-schema.jq; do
    cp "$HERE/$f" "$S/$f"
done
# The worker sessions below are hand-written state files koto can't read
# questions from, so the pass's questions step runs a stand-in that finds
# none open, up to the last section, which runs the real helper on real koto
# sessions. teardown-questions_engine_test.sh covers the helper by itself, and
# teardown-pass_test.sh the step's refusals.
printf '#!/usr/bin/env bash\necho "teardown-questions: done 0 carried"\n' >"$S/teardown-questions.sh"
export ST="$T/state"
mkdir -p "$ST"

# state-entry.sh: the record's entry list (empty) and its post, one line per
# entry posted in $ST/cost.log and a plain entry's text in $ST/entries.log.
cat >"$S/state-entry.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --list "*) echo '[]'; exit 0 ;; esac
kind="" text=""
while [ $# -gt 0 ]; do [ "$1" = --kind ] && kind=$2; [ "$1" = --text-file ] && text=$2; shift; done
printf '%s\n' "$kind" >>"$ST/cost.log"
[ "$kind" != entry ] || [ -z "$text" ] || cat "$text" >>"$ST/entries.log"
EOF

cat >"$S/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
MODE=""; TOPIC=""
while [ $# -gt 0 ]; do
    case "$1" in
        --list) MODE=list; shift ;;
        --read) MODE=read; shift ;;
        --check-row) MODE=checkrow; shift ;;
        --topic) TOPIC="$2"; shift 2 ;;
        --session) shift 2 ;;
        *) exit 64 ;;
    esac
done
case "$MODE" in
    list) cat "$ST/rows.json" ;;
    read) jq -ce --arg t "$TOPIC" '.[] | select(.worker == $t)' "$ST/rows.json" || exit 1 ;;
    checkrow) jq -e --arg t "$TOPIC" 'any(.[]; .worker == $t) | not' "$ST/rows.json" >/dev/null || exit 1 ;;
    *) exit 64 ;;
esac
EOF
BIN="$T/bin"
mkdir -p "$BIN"
# niwa: `list --json` reads the listing; `destroy <name>` is logged with the
# directory it ran in, and removes the instance and its entry. Any other
# argument, a forcing flag among them, is a usage error.
cat >"$BIN/niwa" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    list) cat "$ST/niwa.json" ;;
    destroy)
        printf '%s | %s\n' "$*" "$(pwd -P)" >>"$ST/niwa.log"
        [ "$#" = 2 ] || exit 64
        case "$2" in ''|-*) exit 64 ;; esac
        p=$(jq -r --arg n "$2" '.[] | select(.name == $n) | .path' "$ST/niwa.json")
        [ -n "$p" ] || { echo "no instance $2" >&2; exit 1; }
        rm -rf "$p"
        jq -c --arg n "$2" '[.[] | select(.name != $n)]' "$ST/niwa.json" >"$ST/n.tmp" && mv "$ST/n.tmp" "$ST/niwa.json" ;;
    reap)
        # The removal question: removable, logged apart from the cleanup calls.
        echo "niwa reap $*" >>"$ST/reap.log"
        for last; do :; done
        jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: true, removal_answer: "removed", checks: []}]}' ;;
    cleanup)
        printf '%s | %s\n' "$*" "$(pwd -P)" >>"$ST/cleanup.log"
        mode=$(cat "$ST/cleanup-mode" 2>/dev/null)
        remove() {
            p=$(jq -r '.[0].path' "$ST/niwa.json"); rm -rf "$p"; echo '[]' >"$ST/niwa.json"
            rm -rf "$HOME/.claude/jobs/4b3597d"; echo '[]' >"$ST/agents.json"
            echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"4b3597d"},"records":[{"name":"instance","outcome":"removed"}],"removal_answer":"removed"}'
        }
        held() {
            jq -nc '{schema: "niwa.refusal/v1", command: "cleanup", reason: "unpushed-work", detail: "held", losses: [{repo: "widgets", kind: "unpushed", detail: "1 commit on feat/w5"}], records: [], removal_answer: "held"}'
            exit 1
        }
        case "$mode" in
            removed) remove ;;
            held-act) if [ -e "$ST/acted" ]; then remove; else held; fi ;;
            held-sticky) held ;;
            *) echo "not json"; exit 1 ;;
        esac ;;
    release)
        printf '%s\n' "$*" >>"$ST/release.log"; touch "$ST/acted" ;;
    *) printf '%s\n' "$*" >>"$ST/niwa.log"; exit 64 ;;
esac
EOF
# claude: `agents --json --all` reads the listing; `rm <id>` is logged and
# removes the job directory and its entry, unless RM_FAILS is set.
cat >"$BIN/claude" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    agents) cat "$ST/agents.json" ;;
    rm)
        printf 'rm %s\n' "$2" >>"$ST/claude.log"
        [ -f "$ST/rm-fails" ] && { echo "cannot remove" >&2; exit 1; }
        rm -rf "$HOME/.claude/jobs/$2"
        jq -c --arg j "$2" '[.[] | select(.id != $j)]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json" ;;
    *) printf '%s\n' "$*" >>"$ST/claude.log"; exit 64 ;;
esac
EOF
# gh: merged pull requests by branch, a pull request's state, a comment, and
# trees from the local origin.
cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 $2" = "pr list" ]; then
    b="" jqf=""
    while [ $# -gt 0 ]; do case "$1" in --head) b=$2; shift ;; --jq) jqf=$2; shift ;; esac; shift; done
    f="$ST/merged-$(printf '%s' "$b" | tr / _).json"
    [ -f "$f" ] || f=/dev/null
    out=$(cat "$f"); [ -n "$out" ] || out='[]'
    if [ -n "$jqf" ]; then printf '%s' "$out" | jq -r "$jqf"; else printf '%s\n' "$out"; fi
    exit 0
fi
if [ "$1 $2" = "pr view" ]; then cat "$ST/pr-$3.json" 2>/dev/null || { echo "HTTP 404" >&2; exit 1; }; exit 0; fi
if [ "$1" = api ]; then
    case "$2" in
        repos/*/issues/comments/*)
            f="$ST/comment-${2##*/}.json"
            [ -f "$f" ] && { cat "$f"; exit 0; }
            echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
        repos/*/git/trees/*)
            sha=${2##*/trees/}; sha=${sha%%\?*}
            git --git-dir="$O" ls-tree -r "$sha" |
                jq -R -s '{truncated: false, tree: [split("\n")[] | select(length > 0) | split("\t") as $f | ($f[0] | split(" ")) as $m | {path: $f[1], type: $m[1], sha: $m[2]}]}'
            exit 0 ;;
    esac
fi
exit 0
EOF
chmod +x "$BIN"/* "$S"/*.sh
export PATH="$BIN:$PATH"

W="$T/ws"
mkdir -p "$W/.niwa"
: >"$W/.niwa/workspace.toml"
: >"$W/.niwa/instance.json"

# --- the origin --------------------------------------------------------------------------------

export O="$T/origin.git"
git init -q --bare "$O"
GHURL=https://github.com/acme/widgets
git config --file "$HOME/.gitconfig" "url.$O.insteadOf" "$GHURL"
git config --file "$HOME/.gitconfig" --add "url.$O.insteadOf" "$GHURL.git"
git config --file "$HOME/.gitconfig" protocol.file.allow always
git clone -q "$O" "$T/seed" 2>/dev/null
printf 'a\n' >"$T/seed/a.txt"
git -C "$T/seed" add a.txt && git -C "$T/seed" commit -q -m init && git -C "$T/seed" branch -M main && git -C "$T/seed" push -q origin main
git --git-dir="$O" symbolic-ref HEAD refs/heads/main
MERGE=$(git -C "$T/seed" rev-parse HEAD)

# --- the skeleton template -------------------------------------------------------------------------

SRC="$HERE/../koto-templates/coordinate.md"
UNDER="teardown teardown_handoff destroy teardown_confirm teardown_defect"
ENDS="record surface"
block() {
    awk -v s="  $1:" '
        $0 == s { on = 1; print; next }
        on && /^  [a-z_]+:$/ { exit }
        on && /^---$/ { exit }
        on { print }
    ' "$SRC"
}
TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
{
    cat <<'EOF'
---
name: coordinate
version: "1.0"
description: the teardown states, cut from coordinate.md, for teardown-pass_engine_test.sh
initial_state: entry
variables:
  PLUGIN_ROOT:
    description: plugin root
    required: true
states:
  entry:
    accepts:
      go:
        type: enum
        values: [teardown]
        required: true
    transitions:
      - target: teardown
        when:
          go: teardown
EOF
    for st in $UNDER; do block "$st"; echo; done
    for st in $ENDS; do printf '  %s:\n    terminal: true\n\n' "$st"; done
    echo '---'
    for st in entry $UNDER $ENDS; do printf '## %s\nStand-in.\n\n' "$st"; done
} >"$TPL"
koto template compile "$TPL" >/dev/null 2>"$T/compile.err" || { fail "the skeleton compiles" "$(cat "$T/compile.err")"; echo "$PASS passed, $FAIL failed"; exit 1; }
pass "the skeleton cut from coordinate.md compiles"

N=0
start() {
    N=$((N + 1))
    SESS="coord-td-$N"
    (cd "$W" && koto init "$SESS" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLUGIN_ROOT="$PR" >/dev/null 2>"$T/init.err") ||
        fail "session $SESS starts" "$(cat "$T/init.err")"
    printf 'w5' >"$T/v"; koto context add "$SESS" teardown_topic --from-file "$T/v" >/dev/null
    tick --with-data '{"go":"teardown"}'
}
tick() { (cd "$W" && why_next "$SESS" --no-cleanup "$@" >/dev/null); }
at() { (cd "$W" && koto status "$SESS" 2>/dev/null) | jq -r '.current_state // .state // "gone"'; }
ctx() { koto context get "$SESS" "$1" 2>/dev/null; }
# visits_to <state>: the log's entries into a state, one sequence number per line.
visits_to() {
    jq -r --arg s "$1" 'select((.type == "transitioned" or .type == "directed_transition") and .payload.to == $s) | .seq' \
        "$(koto session dir "$SESS")/koto-$SESS.state.jsonl" 2>/dev/null
}

# --- the stand-in worker -----------------------------------------------------------------------------

INST="$T/instances/tsuku+w5"
JOB=4b3597d
SID=4b3597d-6184-4a48-ab7f-802b6a29
# Claude Code's project directory for the instance: its path, every
# character outside [A-Za-z0-9] made `-`.
SLUG=$(printf '%s' "$INST" | sed 's/[^A-Za-z0-9]/-/g')
TR="$HOME/.claude/projects/$SLUG/$SID.jsonl"
URL="https://github.com/acme/widgets/pull/600#issuecomment-1001"
KS="$HOME/.koto/sessions"
# fixture: a fresh instance, job, transcript, koto sessions and listings for
# the worker w5, stopped the way Claude Code 2.1.309 shows it: its state file
# reads done, and the listing has no pid for it and reports it as working.
fixture() {
    rm -rf "$T/instances" "$HOME/.claude" "$HOME/.local/share/teardown-archive" "$ST"/*.json "$ST"/*.log "$ST/rm-fails" "$KS/wk-"*
    mkdir -p "$INST" "$HOME/.claude/jobs/$JOB/tmp" "$(dirname "$TR")/$SID/subagents" "$KS"
    git clone -q "$GHURL" "$INST/repo"
    printf '{"type":"user","text":"worker transcript"}\n' >"$TR"
    printf '{"agent":"sub"}\n' >"$(dirname "$TR")/$SID/subagents/a.jsonl"
    printf '{"id":"%s","state":"done"}\n' "$JOB" >"$HOME/.claude/jobs/$JOB/state.json"
    printf '{"t":"started"}\n' >"$HOME/.claude/jobs/$JOB/timeline.jsonl"
    printf 'handoff draft\n' >"$HOME/.claude/jobs/$JOB/tmp/draft.md"
    for k in wk-inst:"$INST/repo" wk-tmp:"$HOME/.claude/jobs/$JOB/tmp/run.x" wk-other:"$T/elsewhere"; do
        n=${k%%:*}; d=${k#*:}
        mkdir -p "$KS/$n"
        printf '{"schema_version":1,"workflow":"%s","execution_dir":"%s"}\n{"seq":1}\n' "$n" "$d" >"$KS/$n/koto-$n.state.jsonl"
    done
    printf '[{"name":"tsuku+w5","path":"%s","session_name":"w5-1a2b3c4d","dispatch_id":"dsp-01:7f3a.b"}]\n' "$INST" >"$ST/niwa.json"
    printf '[{"id":"%s","cwd":"%s","sessionId":"%s","name":"w5-1a2b3c4d","state":"working"}]\n' "$JOB" "$INST" "$SID" >"$ST/agents.json"
    printf '[{"worker":"w5","unit":"#591","repo":"acme/widgets","branch":"feat/w5"}]\n' >"$ST/rows.json"
    printf '[{"number":600,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"acme"}}]\n' "$MERGE" >"$ST/merged-feat_w5.json"
    printf '{"state":"MERGED","mergeCommit":{"oid":"%s"}}\n' "$MERGE" >"$ST/pr-600.json"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/600","body":"what only the worker knew"}\n' >"$ST/comment-1001.json"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/599","body":"another unit"}\n' >"$ST/comment-1002.json"
    : >"$ST/niwa.log"; : >"$ST/claude.log"; : >"$ST/cost.log"
}
stopped() { tick --with-data "{\"teardown\":\"stopped\",\"handoff\":\"${1-$URL}\"}"; }
handover() { (cd "$W" && bash "$S/teardown-handoff.sh" read --session "$SESS" 2>"$T/read.err"); }
agent_pass() { (cd "$W" && bash "$S/teardown-pass.sh" run --session "$SESS" --keyseal "$1" >"$T/pass.out" 2>&1); echo $?; }
# mode <dir>: its permission string, from ls (stat isn't on the suites' PATH).
mode() { ls -ld "$1" | cut -c1-10; }
archive() { ls -d "$HOME/.local/share/teardown-archive/w5-$JOB" 2>/dev/null | head -1; }
nothing_removed() {
    eq "$1: no destroy ran" "" "$(cat "$ST/niwa.log")"
    eq "$1: no rm ran" "" "$(cat "$ST/claude.log")"
    [ -d "$INST" ] && [ -d "$HOME/.claude/jobs/$JOB" ] && pass "$1: the instance and the job are still there" || fail "$1: the instance and the job are still there" ""
}

# --- the pass, end to end ---------------------------------------------------------------------------

fixture
start
eq  "the run starts at teardown" teardown "$(at)"
stopped
eq  "a durable, merged, handed-off worker reaches destroy" destroy "$(at)"
V=$(ctx teardown_handoff)
has "the verdict names the instance" "$V" "instance tsuku+w5 $INST"
has "the verdict names the job and its session" "$V" "job $JOB $SID"
has "the verdict names the transcript" "$V" "transcript $TR"
has "the verdict names the merged pull request" "$V" "pr acme/widgets#600 $MERGE"
has "the verdict names the handoff" "$V" "handoff $URL"
has "the verdict names niwa's dispatch id" "$V" "dispatch dsp-01:7f3a.b"
case "$V" in *"removed yes"*) fail "a stopped unit's verdict doesn't say removed" "$V" ;; *) pass "a stopped unit's verdict doesn't say removed" ;; esac
OUT=$(handover); RC=$?
eq  "the coordinator's read of the verdict succeeds" 0 "$RC"
KSEAL=$(printf '%s\n' "$OUT" | sed -n 's/^keyseal //p')
case "$KSEAL" in keyseal:*) pass "the read ends with the key seal to hand over" ;; *) fail "the read ends with the key seal to hand over" "$OUT" ;; esac
eq  "a key seal that isn't the verdict's refuses" 1 "$(agent_pass keyseal:1:0000000000000000000000000000000000000000000000000000000000000000)"
nothing_removed "a wrong key seal"
eq  "the agent's pass with the handed key seal is done" 0 "$(agent_pass "$KSEAL")"
has "the pass's last line says done" "$(tail -1 "$T/pass.out")" "teardown-pass: done"
A=$(archive)
[ -n "$A" ] && pass "the archive is under the data home, named by topic and job" || fail "the archive is under the data home" "$(ls -R "$HOME/.local" 2>&1)"
for f in "claude-projects/$SLUG/$SID.jsonl" "claude-projects/$SLUG/$SID/subagents/a.jsonl" job/state.json job/timeline.jsonl job/tmp/draft.md \
    koto/wk-inst/koto-wk-inst.state.jsonl koto/wk-tmp/koto-wk-tmp.state.jsonl teardown.json README.md MANIFEST MANIFEST.sha256 RESULT; do
    [ -f "$A/$f" ] && pass "archived: $f" || fail "archived: $f" "$(cd "$A" 2>/dev/null && find . -type f)"
done
[ -e "$A/koto/wk-other" ] && fail "a koto session run elsewhere is not archived" "" || pass "a koto session run elsewhere is not archived"
[ -e "$A/transcript" ] && fail "nothing is written to transcript/" "" || pass "nothing is written to transcript/"
has "the README lists the project directory taken" "$(cat "$A/README.md")" "- Project directory taken: $SLUG"
[ -e "$A/koto/$SESS" ] && fail "the coordinator's own session is not archived" "" || pass "the coordinator's own session is not archived"
BADSUM=0
while read -r h size rel; do
    if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum <"$A/$rel" | cut -d' ' -f1); else got=$(shasum -a 256 <"$A/$rel" | cut -d' ' -f1); fi
    [ "$got" = "$h" ] && [ "$(wc -c <"$A/$rel" | tr -d ' ')" = "$size" ] || BADSUM=$((BADSUM + 1))
done <"$A/MANIFEST"
eq  "every MANIFEST hash and size holds" 0 "$BADSUM"
eq  "the MANIFEST lists every copied file and teardown.json" 8 "$(wc -l <"$A/MANIFEST" | tr -d ' ')"
grep -q ' teardown.json$' "$A/MANIFEST" && pass "teardown.json is in the MANIFEST" || fail "teardown.json is in the MANIFEST" "$(cat "$A/MANIFEST")"
eq  "teardown.json records what the pass acted on, with niwa's dispatch id" \
    "w5|tsuku+w5|$INST|$JOB|$SID|false|dsp-01:7f3a.b|null" \
    "$(jq -r '[.topic, .instance.name, .instance.path, .job.id, .job.session, .removed, .niwa.dispatch_id, .niwa.reason] | map(tostring) | join("|")' "$A/teardown.json")"
eq  "the pass posts one cost entry" cost "$(cat "$ST/cost.log")"
eq  "exactly one destroy, of the one instance, at the workspace root" "destroy tsuku+w5 | $W" "$(cat "$ST/niwa.log")"
eq  "exactly one rm, of the one job" "rm $JOB" "$(cat "$ST/claude.log")"
[ -e "$INST" ] && fail "the instance is gone" "" || pass "the instance is gone"
[ -e "$HOME/.claude/jobs/$JOB" ] && fail "the job directory is gone" "" || pass "the job directory is gone"
[ -f "$TR" ] && pass "the transcript stays where it was" || fail "the transcript stays where it was" ""
eq  "only the user can read the archive" drwx------ "$(mode "$A")"
eq  "nor the archive root the pass created" drwx------ "$(mode "$(dirname "$A")")"
eq  "a second pass on the spent verdict refuses" 1 "$(agent_pass "$KSEAL")"
eq  "and runs no second destroy" 1 "$(wc -l <"$ST/niwa.log" | tr -d ' ')"
eq  "and no second rm" 1 "$(wc -l <"$ST/claude.log" | tr -d ' ')"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed"}'
eq  "destroyed passes teardown_confirm to record" record "$(at)"
eq  "leaving the teardown clears teardown_topic" "" "$(ctx teardown_topic)"
has "teardown_confirm says why" "$(ctx coord/teardown_confirm.json)" "the archive is whole"

# --- refusals before anything is removed --------------------------------------------------------------
#
# One refusal proves the refused arm; teardown-handoff_test.sh holds the rest
# of the seal's refusals.

fixture
printf '[]\n' >"$ST/merged-feat_w5.json"
start
stopped
eq  "an unmerged pull request: teardown_handoff refuses, and the defect goes to record" record "$(at)"
eq  "  ... by way of teardown_defect, one entry on the record" "1 entry" "$(visits_to teardown_defect | grep -c .) $(cat "$ST/cost.log")"
eq  "  ... and never surface" "" "$(visits_to surface)"
has "and the verdict says why" "$(ctx teardown_handoff)" "is merged"
nothing_removed "an unmerged pull request"
eq  "and teardown_topic is cleared" "" "$(ctx teardown_topic)"

# A root the user set up keeps its mode, and an owner in another case is
# still the holding's own.
fixture
SHARED_ROOT="$T/shared-archive"
mkdir -p "$SHARED_ROOT" && chmod 755 "$SHARED_ROOT"
printf '[{"number":600,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"ACME"}}]\n' "$MERGE" >"$ST/merged-feat_w5.json"
start
stopped
eq  "an owner login in another case is the holding's own" destroy "$(at)"
KSEAL=$(handover | sed -n 's/^keyseal //p')
eq  "a pass into a root the user set up is done" 0 "$( (cd "$W" && TEARDOWN_ARCHIVE_DIR="$SHARED_ROOT" bash "$S/teardown-pass.sh" run --session "$SESS" --keyseal "$KSEAL" >"$T/pass.out" 2>&1); echo $?)"
eq  "that root keeps its mode" drwxr-xr-x "$(mode "$SHARED_ROOT")"

# --- a defect beside an entry that always reads back empty ------------------------------------------------
#
# With the real entry writer, in a plugin tree of its own: the step stops, and
# what counts is what `koto next` shows, since that's all the coordinator sees.
# The commands are taken from there and run as they're printed. koto is real;
# the one in front answers one entry with nothing, or fails the list.

PR2="$T/plugin2"
S2="$PR2/skills/coordinate/scripts"
mkdir -p "$S2" "$PR2/skills/coordinate/koto-templates" "$PR2/scripts"
cp "$HERE"/*.sh "$HERE"/*.jq "$HERE"/*.tsv "$S2/"
cp -R "$HERE/../../../scripts/lib" "$PR2/scripts/lib"
cp "$S/state-holding.sh" "$S2/state-holding.sh"
TPL2="$PR2/skills/coordinate/koto-templates/coordinate.md"
awk '{ print } /^variables:$/ { print "  SCOPE:\n    required: true\n  DISCIPLINE:\n    required: true\n  HOST_REPO:\n    required: true" }' "$TPL" >"$TPL2"
# The text file a refusal leaves for its command stays in this test's folder.
export TMPDIR="$T"
mkdir -p "$T/front"
cat >"$T/front/koto" <<EOF
#!/usr/bin/env bash
case "\${FRONT-} \$*" in
    "list context list --prefix record/entries/ "*) echo "made up" >&2; exit 3 ;;
    "empty context get "*" record/entries/000001") exit 0 ;;
esac
exec "$(command -v koto)" "\$@"
EOF
chmod +x "$T/front/koto"
front() { (cd "$W" && FRONT=empty PATH="$T/front:$PATH" bash "$@"); }
real_defects() { (cd "$W" && bash "$S2/state-entry.sh" --session "$SESS" --list 2>/dev/null) | jq '[.[] | select(.text | startswith("Teardown defect: key w5|"))] | length'; }

fixture
printf '[]\n' >"$ST/merged-feat_w5.json"
SESS=coord-td-empty
(cd "$W" && koto init "$SESS" $KOTO_LEGACY_ENV_ARG --template "$TPL2" --var PLUGIN_ROOT="$PR2" --var SCOPE=discipline --var DISCIPLINE=upkeep --var HOST_REPO=acme/widgets >/dev/null 2>"$T/init.err") \
    || fail "the session with a record starts" "$(cat "$T/init.err")"
printf 'w5' >"$T/v"; koto context add "$SESS" teardown_topic --from-file "$T/v" >/dev/null
printf '{}' >"$T/v"; koto context add "$SESS" record/meta --from-file "$T/v" >/dev/null
printf '{"imported":true}' >"$T/v"; koto context add "$SESS" coord/source.json --from-file "$T/v" >/dev/null
tick --with-data '{"go":"teardown"}'
FRONT=list PATH="$T/front:$PATH" tick --with-data "{\"teardown\":\"stopped\",\"handoff\":\"$URL\"}"
eq  "the entries can't be listed: the run stays at teardown_defect" teardown_defect "$(at)"
echo "An entry that has nothing to do with the defect." >"$T/other.txt"
eq  "another entry is written while it waits there" record/entries/000001 "$(cd "$W" && bash "$S2/state-entry.sh" --session "$SESS" --kind entry --text-file "$T/other.txt" 2>"$T/other.err")"
(cd "$W" && FRONT=empty PATH="$T/front:$PATH" koto next "$SESS" --no-cleanup >"$T/shown.json" 2>"$T/shown.err")
eq  "that entry reads back empty: the run stays there" "teardown_defect 0" "$(at) $(real_defects)"
SHOWN=$(jq -r '.blocking_conditions[0].output.stderr' "$T/shown.json")
has "  ... koto's one-line finding says that there's a way on" "$(jq -r '.blocking_conditions[0].failure.findings[0].message' "$T/shown.json")" "the lines before this one give the commands"
has "  ... koto next shows which entry it is" "$SHOWN" "record/entries/000001 reads back empty and may be this defect"
printf '%s\n' "$SHOWN" | sed -n 's/^1\. .* out: //p' >"$T/hand1.sh"
printf '%s\n' "$SHOWN" | sed -n 's/^2\. .*file first): //p' >"$T/hand2.sh"
printf '%s\n' "$SHOWN" | sed -n 's/^3\. .*tick again: //p' >"$T/hand3.txt"
eq  "  ... and the first command, which lists no other entry" "[]" "$(front "$T/hand1.sh" 2>"$T/hand.err")"
WROTE=$(front "$T/hand2.sh" 2>"$T/hand.err")
eq  "  ... the second, which writes the defect" "record/entries/000002 1" "$WROTE $(real_defects)"
sed "s|<id>|$WROTE|" "$T/hand3.txt" >"$T/hand3.sh"
front "$T/hand3.sh" >"$T/hand.out" 2>"$T/hand.err"
eq  "  ... and the third, which stores the row" "0 1" "$? $(ctx coord/teardown_defect/unit-w5.json | jq -r .key | grep -c '^w5|')"
FRONT=empty PATH="$T/front:$PATH" tick
eq  "the next tick goes on to record, the defect there once" "record 1" "$(at) $(real_defects)"
nothing_removed "a defect beside an empty entry"

# --- the pass refuses, or stops part way --------------------------------------------------------------

fixture
start
stopped
KSEAL=$(handover | sed -n 's/^keyseal //p')
printf '{"state":"OPEN","mergeCommit":null}\n' >"$ST/pr-600.json"
eq  "a pull request no longer merged: the pass refuses" 1 "$(agent_pass "$KSEAL")"
has "and says which" "$(tail -1 "$T/pass.out")" "acme/widgets#600 is not merged"
nothing_removed "a pull request no longer merged"
tick --with-data '{"destroyed":"defect","pass_exit":"1","pass_last":"teardown-pass: refused"}'
eq  "a refused pass is a defect: it goes to record by way of teardown_defect" "record 1" "$(at) $(visits_to teardown_defect | grep -c .)"

fixture
start
stopped
KSEAL=$(handover | sed -n 's/^keyseal //p')
jq -c --argjson p "$$" '[.[] | .pid = $p]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
eq  "a job that took a live pid since the verdict: the pass refuses" 1 "$(agent_pass "$KSEAL")"
has "and says so" "$(tail -1 "$T/pass.out")" "job $JOB is no longer finished: job $JOB is still running (pid $$)"
nothing_removed "a job that took a live pid since the verdict"

fixture
start
stopped
KSEAL=$(handover | sed -n 's/^keyseal //p')
printf '{"id":"%s","state":"working"}\n' "$JOB" >"$HOME/.claude/jobs/$JOB/state.json"
eq  "a job whose state file reads working since the verdict: the pass refuses" 1 "$(agent_pass "$KSEAL")"
has "and says so" "$(tail -1 "$T/pass.out")" "the state file of job $JOB reads working"
nothing_removed "a job whose state file reads working since the verdict"

fixture
start
stopped
KSEAL=$(handover | sed -n 's/^keyseal //p')
printf '[]\n' >"$ST/agents.json"
eq  "a job gone from the listing since the verdict: the pass refuses" 1 "$(agent_pass "$KSEAL")"
has "and says so" "$(tail -1 "$T/pass.out")" "no longer the job of"
nothing_removed "a job gone from the listing since the verdict"

fixture
start
stopped
KSEAL=$(handover | sed -n 's/^keyseal //p')
: >"$ST/rm-fails"
eq  "a removal that fails after the destroy is incomplete" 2 "$(agent_pass "$KSEAL")"
has "and names the step" "$(tail -1 "$T/pass.out")" "incomplete at remove"
has "the archive's RESULT says so" "$(cat "$(archive)/RESULT")" "incomplete at remove"
tick --with-data '{"destroyed":"defect","pass_exit":"2","pass_last":"teardown-pass: incomplete at remove"}'
eq  "an incomplete pass is a defect: it goes to record by way of teardown_defect" "record 1" "$(at) $(visits_to teardown_defect | grep -c .)"

fixture
start
stopped
tick --with-data '{"destroyed":"destroyed"}'
eq  "destroyed with the row standing is refused: the run stays at destroy" destroy "$(at)"
eq  "  ... with teardown_topic still set" w5 "$(ctx teardown_topic)"
eq  "  ... and nothing went to the defect state" "" "$(visits_to teardown_defect)"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed"}'
eq  "after the row is retired, destroyed is accepted and teardown_confirm sends a pass nobody ran to record by way of teardown_defect" "record 1" "$(at) $(visits_to teardown_defect | grep -c .)"
has "and says why" "$(ctx coord/teardown_confirm.json)" "still lists"
nothing_removed "a destroyed no pass backs"

# An invalid dispatch id is never carried: the verdict says `invalid`, and
# teardown.json names the reason.
fixture
jq -c '[.[] | .dispatch_id = "has space;rm"]' "$ST/niwa.json" >"$ST/n.tmp" && mv "$ST/n.tmp" "$ST/niwa.json"
start
stopped
has "a dispatch id outside its shape is sealed as invalid" "$(ctx teardown_handoff)" "dispatch invalid"
KSEAL=$(handover | sed -n 's/^keyseal //p')
eq  "and the pass is done" 0 "$(agent_pass "$KSEAL")"
eq  "and teardown.json carries no id, with the reason" "null|invalid input" \
    "$(jq -r '"\(.niwa.dispatch_id)|\(.niwa.reason)"' "$(archive)/teardown.json")"

# --- a unit torn down outside the pass: teardown: removed ---------------------------------------
#
# The instance sits directly under the workspace root, named as niwa names
# one for the topic (`<anything>+<slug>-<8 hex>`), and is gone: niwa and
# Claude Code list nothing. What survives is the worker's koto session (its
# execution_dir under the instance) and its transcripts, in the project
# directory Claude Code names for the instance path. The instance names and
# session ids are put together at run time from their parts, so no line here
# reads as a real instance name or session id.
# inst <prefix> <8 hex>: an instance directory name for w5.
inst() { printf '%s+w5-%s' "$1" "$2"; }
RINST="$W/$(inst tsuku 1a2b3c4d)"
pdir() { printf '%s/.claude/projects/%s' "$HOME" "$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')"; }
RPD=$(pdir "$RINST")
RJOB=9f8e7d6c
RSID="$RJOB-1111-4222-8333-444455556666"
# transcript <session id> <first timestamp> [later timestamp]: a main session
# transcript in the instance's project directory, whose cwd is the instance.
transcript() {
    mkdir -p "$RPD"
    {
        printf '{"type":"summary","summary":"no timestamp here"}\n'
        printf '{"type":"user","timestamp":"%s","cwd":"%s","sessionId":"%s"}\n' "$2" "$RINST" "$1"
        printf '{"type":"assistant","timestamp":"%s","cwd":"%s","message":{"id":"m-%s","usage":{"input_tokens":3,"output_tokens":5}}}\n' "${3:-$2}" "$RINST" "$1"
    } >"$RPD/$1.jsonl"
}
# rfixture: the stand-in worker of fixture, then everything of it removed
# outside the pass, leaving one koto session and one transcript, with its
# subagents, at the removed instance's path.
rfixture() {
    fixture
    rm -rf "$INST" "$HOME/.claude/jobs/$JOB"
    printf '[]\n' >"$ST/niwa.json"
    printf '[]\n' >"$ST/agents.json"
    transcript "$RSID" 2026-10-01T09:00:00.000Z
    mkdir -p "$RPD/$RSID/subagents"
    printf '{"agent":"sub"}\n' >"$RPD/$RSID/subagents/a.jsonl"
    mkdir -p "$KS/wk-rm"
    printf '{"schema_version":1,"workflow":"wk-rm","execution_dir":"%s"}\n{"seq":1}\n' "$RINST/public/repo" >"$KS/wk-rm/koto-wk-rm.state.jsonl"
}
removed() { tick --with-data "{\"teardown\":\"removed\",\"handoff\":\"${1-$URL}\"}"; }
rarchive() { ls -d "$HOME/.local/share/teardown-archive/w5-$1" 2>/dev/null | head -1; }
nothing_run() {
    eq "$1: no destroy ran" "" "$(cat "$ST/niwa.log")"
    eq "$1: no rm ran" "" "$(cat "$ST/claude.log")"
}

rfixture
start
removed
eq  "removed, the instance and job gone: the run reaches destroy" destroy "$(at)"
V=$(ctx teardown_handoff)
has "the verdict says removed" "$V" "removed yes"
has "the verdict names the recovered instance path, with no name" "$V" "instance - $RINST"
has "the verdict names the worker's session and its job id" "$V" "job $RJOB $RSID"
has "the verdict names the surviving transcript" "$V" "transcript $RPD/$RSID.jsonl"
has "the verdict names the merged pull request" "$V" "pr acme/widgets#600 $MERGE"
has "the verdict names the handoff" "$V" "handoff $URL"
has "the verdict carries no dispatch id" "$V" "dispatch -"
KSEAL=$(handover | sed -n 's/^keyseal //p')
case "$KSEAL" in keyseal:*) pass "the coordinator's read of a removed verdict succeeds" ;; *) fail "the coordinator's read of a removed verdict succeeds" "$(cat "$T/read.err")" ;; esac
eq  "the removed pass is done" 0 "$(agent_pass "$KSEAL")"
has "its last line says done" "$(tail -1 "$T/pass.out")" "teardown-pass: done"
A=$(rarchive "$RJOB")
[ -n "$A" ] && pass "the archive is keyed by the session's job id" || fail "the archive is keyed by the session's job id" "$(ls -R "$HOME/.local/share" 2>&1)"
for f in "claude-projects/${RPD##*/}/$RSID.jsonl" "claude-projects/${RPD##*/}/$RSID/subagents/a.jsonl" koto/wk-rm/koto-wk-rm.state.jsonl teardown.json README.md MANIFEST MANIFEST.sha256 RESULT unit-cost.json; do
    [ -f "$A/$f" ] && pass "removed, archived: $f" || fail "removed, archived: $f" "$(cd "$A" 2>/dev/null && find . -type f)"
done
[ -e "$A/job" ] && fail "removed: no job files are archived (the job is gone)" "" || pass "removed: no job files are archived (the job is gone)"
eq  "removed: the MANIFEST lists the transcript, its subagent, the koto session and teardown.json" 4 "$(wc -l <"$A/MANIFEST" | tr -d ' ')"
eq  "removed: teardown.json records the removed unit, with no dispatch id" \
    "w5|null|$RINST|$RJOB|$RSID|true|null|no source" \
    "$(jq -r '[.topic, .instance.name, .instance.path, .job.id, .job.session, .removed, .niwa.dispatch_id, .niwa.reason] | map(tostring) | join("|")' "$A/teardown.json")"
eq  "removed: the pass posts one cost entry" cost "$(cat "$ST/cost.log")"
eq  "removed: the entry reads the surviving worker's tokens and niwa's missing dispatch id" "1 5|null|no source" \
    "$(jq -r '"\(.tokens.worker.messages) \(.tokens.worker.output)|\(."niwa.dispatch.id")|\([.missing[] | select(.figure == "niwa.dispatch.id") | .reason] | join(","))"' "$A/unit-cost.json")"
nothing_run "removed"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed"}'
eq  "removed: destroyed passes teardown_confirm to record" record "$(at)"
has "and teardown_confirm says the archive is whole" "$(ctx coord/teardown_confirm.json)" "the archive is whole"
eq  "and teardown_topic is cleared" "" "$(ctx teardown_topic)"
eq  "a removed unit never reaches surface or teardown_defect" "" "$(visits_to surface)$(visits_to teardown_defect)"

# No session survived: nothing to archive and nothing to post.
rfixture
rm -rf "$RPD"
start
removed
eq  "removed with no surviving session: the run reaches destroy" destroy "$(at)"
has "the verdict says job -" "$(ctx teardown_handoff)" "job -"
KSEAL=$(handover | sed -n 's/^keyseal //p')
eq  "the pass is done" 0 "$(agent_pass "$KSEAL")"
has "its last line says done" "$(tail -1 "$T/pass.out")" "teardown-pass: done"
eq  "no archive is made" "" "$(ls "$HOME/.local/share/teardown-archive" 2>/dev/null)"
eq  "no cost entry is posted" "" "$(cat "$ST/cost.log")"
nothing_run "no surviving session"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed"}'
eq  "and teardown_confirm passes it to record" record "$(at)"
has "saying no session survived" "$(ctx coord/teardown_confirm.json)" "no Claude Code session of it survived"

# stopped, but the instance is already gone: nothing is left to stop or to
# remove, and niwa has nothing to keep, so the unit reads as removed and the run
# goes on to destroy with its topic still set; destroy is what clears it.
rfixture
start
stopped
eq  "stopped with the instance gone: reads as removed, on to destroy" destroy "$(at)"
eq  "  ... teardown_topic still set for destroy" w5 "$(ctx teardown_topic)"
nothing_run "stopped with the instance gone"

# A removed that isn't: the instance still listed, a job still listed, or two
# instance paths to choose from. Each goes to surface and nothing is removed.
fixture
start
removed
eq  "removed with the instance still listed: a defect, on to record" record "$(at)"
eq  "  ... by way of teardown_defect" 1 "$(visits_to teardown_defect | grep -c .)"
has "and the verdict says it wasn't removed" "$(ctx teardown_handoff)" "was not removed"
nothing_removed "removed with the instance still listed"

rfixture
printf '[{"id":"%s","cwd":"%s","sessionId":"%s","name":"w5-1a2b3c4d","state":"done"}]\n' "$RJOB" "$RINST" "$RSID" >"$ST/agents.json"
start
removed
eq  "removed with a job still listed at the instance path: a defect, on to record" record "$(at)"
eq  "  ... by way of teardown_defect" 1 "$(visits_to teardown_defect | grep -c .)"
has "and the verdict says why" "$(ctx teardown_handoff)" "Claude Code lists job $RJOB"
nothing_run "removed with a job still listed"

rfixture
printf '[{"name":"other","path":"%s","session_name":"w5-9f9f9f9f"}]\n' "$T/elsewhere" >"$ST/niwa.json"
start
removed
eq  "removed with niwa listing an instance for the topic: a defect, on to record" record "$(at)"
eq  "  ... by way of teardown_defect" 1 "$(visits_to teardown_defect | grep -c .)"
nothing_run "removed with niwa listing a session for the topic"

rfixture
mkdir -p "$KS/wk-rm2"
printf '{"schema_version":1,"workflow":"wk-rm2","execution_dir":"%s"}\n{"seq":1}\n' "$W/$(inst other 2b3c4d5e)" >"$KS/wk-rm2/koto-wk-rm2.state.jsonl"
start
removed
eq  "removed with two candidate instance paths: a defect, on to record" record "$(at)"
eq  "  ... by way of teardown_defect" 1 "$(visits_to teardown_defect | grep -c .)"
has "and the verdict names both" "$(ctx teardown_handoff)" "2 instance paths"
nothing_run "removed with two candidate instance paths"
rm -rf "$KS/wk-rm2"

# A koto session recorded outside the workspace root is no candidate.
rfixture
mkdir -p "$KS/wk-far"
printf '{"schema_version":1,"workflow":"wk-far","execution_dir":"%s"}\n{"seq":1}\n' "$T/far/$(inst x 3c4d5e6f)/repo" >"$KS/wk-far/koto-wk-far.state.jsonl"
start
removed
eq  "a candidate outside the workspace root is ignored" destroy "$(at)"
has "the path is the one under the root" "$(ctx teardown_handoff)" "instance - $RINST"
rm -rf "$KS/wk-far"

# No koto session: the path comes from a transcript's cwd.
rfixture
rm -rf "$KS/wk-rm"
start
removed
eq  "removed with no koto session: the run reaches destroy" destroy "$(at)"
has "the path comes from the transcript's cwd" "$(ctx teardown_handoff)" "instance - $RINST"

# Two main session transcripts: the one whose first event is later is the
# worker's, even when the other's last event is later still.
rfixture
RJOB2=5a4b3c2d
RSID2="$RJOB2-aaaa-4bbb-8ccc-dddddddddddd"
transcript "$RSID" 2026-10-01T09:00:00.000Z 2026-10-03T09:00:00.000Z
transcript "$RSID2" 2026-10-02T09:00:00.000Z
start
removed
eq  "two transcripts: the run reaches destroy" destroy "$(at)"
has "the later first event is the worker's session" "$(ctx teardown_handoff)" "job 5a4b3c2d $RSID2"
KSEAL=$(handover | sed -n 's/^keyseal //p')
eq  "the pass is done" 0 "$(agent_pass "$KSEAL")"
[ -n "$(rarchive 5a4b3c2d)" ] && pass "the archive is keyed by the later session" || fail "the archive is keyed by the later session" "$(ls "$HOME/.local/share/teardown-archive" 2>&1)"
eq  "and only by it" "" "$(rarchive "$RJOB")"

# Two first events in the same second, one with a fraction: the fractional
# one is later, though compared as raw text `.1Z` sorts before `Z`.
rfixture
transcript "$RSID" 2026-10-02T09:00:05Z
transcript "$RSID2" 2026-10-02T09:00:05.1Z
start
removed
eq  "same second: the run reaches destroy" destroy "$(at)"
has "the fractional first event is the later one" "$(ctx teardown_handoff)" "job $RJOB2 $RSID2"

# The pass re-checks absence: a job that appears at the path after the
# verdict refuses, and nothing is archived as done.
rfixture
start
removed
KSEAL=$(handover | sed -n 's/^keyseal //p')
printf '[{"id":"%s","cwd":"%s","sessionId":"%s","state":"working"}]\n' "$RJOB" "$RINST" "$RSID" >"$ST/agents.json"
eq  "a job listed at the path since the verdict: the removed pass refuses" 1 "$(agent_pass "$KSEAL")"
has "and says why" "$(tail -1 "$T/pass.out")" "claude agents lists a job"
nothing_run "a job listed since the verdict"

# --- the cleanup ask: each pass exit ends at the state the directive names ------------------------------
#
# `teardown-pass.sh run --cleanup` asks niwa once (niwa's `cleanup` is the
# stand-in's), and the coordinator submits the evidence its exit code names:
# 0 destroyed (after the row is retired), 3 live, 4 kept, 5 retry, any other
# exit a defect. Each ends at record, none at surface, and no question or
# reserved step is recorded.
cleanup_pass() { # cleanup_pass <mode> <keyseal>
    printf '%s' "$1" >"$ST/cleanup-mode"
    (cd "$W" && bash "$S/teardown-pass.sh" run --cleanup --session "$SESS" --keyseal "$2" >"$T/pass.out" 2>&1)
    echo $?
}
cfixture() {
    fixture
    rm -f "$ST/acted" "$ST/release.log" "$ST/cleanup.log"
    # The clone a held item names, on the unit's branch (the act checks both).
    git clone -q "$GHURL" "$INST/widgets" && git -C "$INST/widgets" checkout -q -b feat/w5
    start
    stopped
    KSEAL=$(handover | sed -n 's/^keyseal //p')
}
no_surface() { eq "$1: no surface and no question" "" "$(visits_to surface)"; }

cfixture
eq  "removed: the cleanup pass is done" 0 "$(cleanup_pass removed "$KSEAL")"
eq  "  ... one ask" 1 "$(wc -l <"$ST/cleanup.log" | tr -d ' ')"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed","pass_exit":"0"}'
eq  "removed: destroyed goes through teardown_confirm to record" "record 0" "$(at) $(visits_to teardown_defect | grep -c .)"
eq  "  ... teardown_topic cleared" "" "$(ctx teardown_topic)"
no_surface "removed"

cfixture
eq  "held, then removed after the act: done" 0 "$(cleanup_pass held-act "$KSEAL")"
eq  "  ... a release on the merged pull request, and two asks" "1 2" "$(wc -l <"$ST/release.log" | tr -d ' ') $(wc -l <"$ST/cleanup.log" | tr -d ' ')"
printf '[]\n' >"$ST/rows.json"
tick --with-data '{"destroyed":"destroyed","pass_exit":"0"}'
eq  "held then removed: destroyed ends at record" record "$(at)"
no_surface "held then removed"

cfixture
eq  "held with no reason to discard: the pass exits 4, kept" 4 "$(cleanup_pass held-sticky "$KSEAL")"
tick --with-data '{"destroyed":"kept","pass_exit":"4"}'
eq  "kept: record, the unit left, the row kept, no defect" "record 0 w5" "$(at) $(visits_to teardown_defect | grep -c .) $(jq -r '.[0].worker' "$ST/rows.json")"
eq  "  ... teardown_topic cleared" "" "$(ctx teardown_topic)"
[ -d "$INST" ] && pass "  ... the instance is still on disk" || fail "  ... the instance is still on disk" ""
no_surface "kept"

cfixture
eq  "could-not-check: the pass exits 5" 5 "$(cleanup_pass garbage "$KSEAL")"
tick --with-data '{"destroyed":"retry","pass_exit":"5"}'
eq  "could-not-check: record, the unit left live" "record 0" "$(at) $(visits_to teardown_defect | grep -c .)"
[ -d "$INST" ] && pass "  ... the instance is still on disk" || fail "  ... the instance is still on disk" ""
no_surface "could-not-check"

cfixture
printf '{"id":"%s","state":"working"}\n' "$JOB" >"$HOME/.claude/jobs/$JOB/state.json"
jq -c --argjson p "$$" '[.[] | .pid = $p]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
LIVE_RC=$(cleanup_pass removed "$KSEAL")
case "$LIVE_RC" in 3) pass "a job still running: the pass exits 3, live" ;; *) fail "a job still running: the pass exits 3, live" "exit $LIVE_RC: $(tail -1 "$T/pass.out")" ;; esac
tick --with-data '{"destroyed":"live","pass_exit":"3"}'
eq  "live: record, no defect" "record 0" "$(at) $(visits_to teardown_defect | grep -c .)"
nothing_removed "live"
no_surface "live"

cfixture
printf '{"state":"OPEN","mergeCommit":null}\n' >"$ST/pr-600.json"
eq  "a pass that refuses exits 1" 1 "$(cleanup_pass removed "$KSEAL")"
tick --with-data '{"destroyed":"defect","pass_exit":"1","pass_last":"teardown-pass: refused: acme/widgets#600 is not merged"}'
eq  "defect: record by way of teardown_defect, one entry" "record 1 1" "$(at) $(visits_to teardown_defect | grep -c .) $(cat "$ST/cost.log" | grep -c entry)"
nothing_removed "defect"
no_surface "defect"

# --- the owner's answer after the teardown -------------------------------------------------------------

SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then SHIRABE=$SHIRABE_BIN
elif [ -x "$HERE/../../../target/release/shirabe" ]; then SHIRABE="$HERE/../../../target/release/shirabe"
else SHIRABE=$(command -v shirabe); fi
[ -n "$SHIRABE" ] || fail "no shirabe (SHIRABE_BIN, target/release/shirabe or PATH)" ""
. "$HERE/testdata/app-answer.sh"
cp "$HERE/teardown-questions.sh" "$S/teardown-questions.sh"
cat >"$T/worker.md" <<'EOF'
---
name: worker
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: end
        when:
          done: yes
  end:
    terminal: true
---

## work

Do the work.

## end

Done.
EOF
# asks <session> <question> [<dispatcher>|-]: a worker's run in the instance,
# dispatched by the coordinator unless said otherwise (`-` for nobody), raises
# a question for the owner and finishes; the question's identity in AQI, its id
# in AQ.
asks() {
    local by=(--dispatched-by "${3:-$SESS}")
    [ "${3:-}" != - ] || by=()
    (cd "$INST/repo" && koto init "$1" --template "$T/worker.md" ${by[@]+"${by[@]}"}) >"$T/ask.out" 2>&1 \
        || fail "the worker's run $1 starts" "$(cat "$T/ask.out")"
    app_ask "$1" "$2" "this week" "next week" || fail "$1 asks the owner" "$APP_WHY"
    (cd "$INST/repo" && koto next "$1" --no-cleanup --with-data '{"done":"yes"}') >"$T/ask.out" 2>&1
}
# seen <run> <identity>: the answer `shirabe question pending` shows the run
# for the question, `none` when its `unseen` list doesn't have it.
seen() {
    (cd "$W" && "$SHIRABE" question pending --in "$1") >"$T/pending.json" 2>"$T/pending.err" \
        || { echo "exit $?: $(head -c 300 "$T/pending.err")"; return; }
    jq -r --arg q "$2" '[.unseen[]? | select(.identity == $q) | .text] | if length == 0 then "none" else join(",") end' "$T/pending.json"
}
owners() { koto decisions open --person owner | jq -c --arg q "$1" '[.. | objects | select(.identity? == $q) | .identity] | unique | length'; }
# replace <old> <new>: a run that takes the coordinator's work over.
replace() {
    (cd "$W" && koto init "$2" $KOTO_LEGACY_ENV_ARG --template "$TPL" --var PLUGIN_ROOT="$PR" --continues "$1" --supersede) >"$T/ask.out" 2>&1 \
        || fail "$2 replaces $1" "$(cat "$T/ask.out")"
}

if ! app_have; then
    fail "this koto records an owner's answer given through a program" "$(koto decisions answer --help 2>&1 | head -n 3)"
else
    cfixture
    rm -f "$ST/entries.log"
    asks wq-one "When does the old scheduler go?"; Q1=$AQI ID1=$AQ
    asks wq-two "Which night does the window move to?"; Q2=$AQI ID2=$AQ
    export TEARDOWN_KOTO_SESSIONS="$(dirname "$(koto session dir wq-one)")"
    eq  "a unit with two questions for the owner: the pass is done" 0 "$(cleanup_pass removed "$KSEAL")"
    unset TEARDOWN_KOTO_SESSIONS
    [ -e "$INST" ] && fail "  ... and the instance is gone" "" || pass "  ... and the instance is gone"
    eq  "  ... each question named as left with the owner" 2 "$(grep -c '^teardown-pass: left .* waiting on person:owner: \|^left .* waiting on person:owner: ' "$T/pass.out")"
    eq  "  ... and in one record entry each, saying this session acts on the answer" "1 1" \
        "$(grep -c "^Open question $Q1 stays with person:owner: .* this session acts on the answer" "$ST/entries.log") $(grep -c "^Open question $Q2 stays with person:owner: .* this session acts on the answer" "$ST/entries.log")"
    eq  "  ... koto still holds the runs that asked, at their end" "end end" \
        "$(koto status wq-one | jq -r .current_state) $(koto status wq-two | jq -r .current_state)"
    eq  "  ... and both questions wait on the owner" "1 1" "$(owners "$Q1") $(owners "$Q2")"
    eq  "before an answer the coordinator is shown none" "none none" "$(seen "$SESS" "$Q1") $(seen "$SESS" "$Q2")"

    AQ=$ID1; app_give wq-one "next week" || fail "the owner answers after the teardown" "$APP_WHY"
    eq  "the owner's answer after the teardown reaches the coordinator" "next week" "$(seen "$SESS" "$Q1")"
    replace "$SESS" coord-td-second
    AQ=$ID2; app_give wq-two "this week" || fail "the owner answers after the coordinator was replaced" "$APP_WHY"
    eq  "a run that replaced the coordinator sees both, the one given since and the one before" "next week this week" \
        "$(seen coord-td-second "$Q1") $(seen coord-td-second "$Q2")"
    replace coord-td-second coord-td-third
    eq  "and so does the run that replaced that one" "next week this week" \
        "$(seen coord-td-third "$Q1") $(seen coord-td-third "$Q2")"

    cfixture
    rm -f "$ST/entries.log"
    asks wq-lone "Which host goes first?" -; Q1=$AQI ID1=$AQ
    export TEARDOWN_KOTO_SESSIONS="$(dirname "$(koto session dir wq-lone)")"
    eq  "a unit whose run has no dispatcher, with a question for the owner: the pass is done" 0 "$(cleanup_pass removed "$KSEAL")"
    eq  "  ... the run is linked to the coordinator" "$SESS" "$(koto session origin wq-lone | jq -r .origin.dispatcher)"
    AQ=$ID1; app_give wq-lone "next week" || fail "the owner answers wq-lone" "$APP_WHY"
    eq  "  ... and the owner's answer reaches the coordinator" "next week" "$(seen "$SESS" "$Q1")"

    cfixture
    rm -f "$ST/entries.log"
    (cd "$W" && koto init wq-stranger --template "$T/worker.md") >"$T/ask.out" 2>&1 || fail "wq-stranger starts" "$(cat "$T/ask.out")"
    asks wq-theirs "Which host goes last?" wq-stranger; Q1=$AQI ID1=$AQ
    eq  "a unit whose run another run dispatched, with a question for the owner: the pass refuses" 1 "$(cleanup_pass removed "$KSEAL")"
    has "  ... naming the question and what to do" "$(cat "$T/pass.out")" "its run wq-theirs belongs to another run, wq-stranger; wait for their answer, read it with koto decisions history $Q1, act on it, then run the teardown again"
    [ -d "$INST" ] && pass "  ... and the instance is still there" || fail "  ... and the instance is still there" ""
    eq  "  ... with no record entry" 0 "$(cat "$ST/entries.log" 2>/dev/null | grep -c "$Q1")"
    AQ=$ID1; app_give wq-theirs "next week" || fail "the owner answers wq-theirs" "$APP_WHY"
    eq  "  ... and once the owner has answered, the pass is done" 0 "$(cleanup_pass removed "$KSEAL")"
    eq  "  ... with the answer in one record entry" 1 "$(grep -c "^Answered question $Q1, answered by person:owner: " "$ST/entries.log")"

    # passed_up <tag> <raiser|holder>: a unit's run wq-<tag> asks another run
    # of the coordinator's, up-<tag>, and the raiser or that holder passes the
    # question up to the owner. The question in Q1, the file koto keeps the
    # pass-up in in UPF.
    passed_up() {
        local by="wq-$1" b
        [ "$2" = raiser ] || by="up-$1"
        (cd "$W" && koto init "up-$1" --template "$T/worker.md" --dispatched-by "$SESS") >"$T/ask.out" 2>&1 \
            && (cd "$INST/repo" && koto init "wq-$1" --template "$T/worker.md" --dispatched-by "$SESS") >"$T/ask.out" 2>&1 \
            || fail "the runs of $1 start" "$(cat "$T/ask.out")"
        jq -n --arg l "$1" '{context: "The nightly jobs run on two schedulers, and one of them has to go.", problem: "Either fits, and they differ in what an operator runs.", question: "Which one stays?",
            options: [{label: "cron", reason: "It is already on every host.", next: "I move the nightly jobs to cron."}, {label: "timers", reason: "They keep the logs in the journal.", next: "I move the nightly jobs to systemd timers."}],
            ground: "It changes operations.", waiting: [], label: $l}' >"$T/c.json"
        b=$(koto decisions record "wq-$1" --kind judgment --outcome settled --subject what=which --subject result=undecided --by session | jq -r .id)
        "$SHIRABE" question raise --in "wq-$1" --content "$T/c.json" --attempt "$b" --to "session:up-$1" >"$T/raise.out" 2>&1 \
            || fail "wq-$1 asks up-$1" "$(cat "$T/raise.out")"
        Q1=$(jq -r .identity "$T/raise.out")
        b=$(koto decisions record "$by" --kind judgment --outcome settled --subject what=pass-up --subject result=undecided --by session --basis "wq-$1:${Q1##*/}" | jq -r .id)
        koto decisions readdress --in "$by" --to person:owner --reason "for the owner" --by=session --basis "$by:$b" -- "wq-$1" "${Q1##*/}" >"$T/ask.out" 2>&1 \
            || fail "$by passes it up to the owner" "$(cat "$T/ask.out")"
        UPF=$(ls -d "$(koto session dir "$by")/ctx/koto/aimed/${Q1%/*}"/*)
        [ -f "$UPF" ] || fail "koto keeps the pass-up of $1 under aimed/" "$UPF"
    }
    # The owner's question reads as its first holder's when the pass-up's file
    # can't be read, so the pass refuses before it writes anything.
    for how in "raiser cut" "raiser mode" "raiser folder" "holder cut"; do
        by=${how% *} dmg=${how#* }
        cfixture
        rm -f "$ST/entries.log"
        passed_up "$by-$dmg" "$by"
        export TEARDOWN_KOTO_SESSIONS="$(dirname "$(koto session dir "wq-$by-$dmg")")"
        BAD=${UPF%/ctx/koto/aimed/*}
        AREA="$BAD/ctx/koto/aimed"
        cp "$UPF" "$T/up.saved"
        case "$dmg" in
            cut) head -c 200 "$T/up.saved" >"$T/up.cut"; chmod u+w "$UPF"; cat "$T/up.cut" >"$UPF" ;;
            mode) chmod 000 "$UPF" ;;
            folder) chmod 000 "$AREA" ;;
        esac
        eq  "a question the $by passed up to the owner, its pass-up damaged ($dmg): the pass refuses" 1 "$(cleanup_pass removed "$KSEAL")"
        has "  ... naming the session it couldn't read" "$(cat "$T/pass.out")" "1 session of koto's store can't be read ($BAD), so this can't tell whether the unit left an open question"
        chmod u+rwx "$AREA"
        chmod u+rw "$UPF"
        cat "$T/up.saved" >"$UPF"
        [ -d "$INST" ] && pass "  ... and the instance is still there" || fail "  ... and the instance is still there" ""
        eq  "  ... with no record entry" 0 "$(cat "$ST/entries.log" 2>/dev/null | grep -c "$Q1")"
        eq  "  ... nor a carry, and once the file reads again it waits on the owner" "0 person:owner" \
            "$(koto decisions history "$Q1" | jq -r '"\([.entries[] | select(.entry == "carried")] | length) \(.addressee | "\(.kind):\(.name // .handle)")"')"
        eq  "  ... and the pass is done, leaving it there" "0 1" "$(cleanup_pass removed "$KSEAL") $(owners "$Q1")"
        eq  "  ... with one record entry" 1 "$(grep -c "^Open question $Q1 stays with person:owner: " "$ST/entries.log")"
        # The next case has its own coordinator, which couldn't list this
        # question: its runs leave the suite's store.
        rm -rf "${KOTO_SESSIONS_BASE:?}/wq-$by-$dmg" "${KOTO_SESSIONS_BASE:?}/up-$by-$dmg"
    done

    # A decision file that is one whole JSON object, which the pass's own file
    # check accepts, but not a decision koto can place: koto lists the owner's
    # question nowhere, and its listings of open questions say nothing of it.
    # teardown-questions_engine_test.sh has every field.
    for how in "no-kind del(.kind)" "no-recipient del(.subject.recipient)"; do
        tag=${how%% *} edit=${how#* }
        cfixture
        rm -f "$ST/entries.log"
        asks "wq-$tag" "Which host goes next?"; Q1=$AQI
        DF="$(koto session dir "wq-$tag")/ctx/koto/decisions/$AQ"
        export TEARDOWN_KOTO_SESSIONS="$(dirname "$(koto session dir "wq-$tag")")"
        cp "$DF" "$T/decision.saved"
        chmod u+w "$DF"
        jq -c "$edit" "$T/decision.saved" >"$DF"
        eq  "a damaged decision file ($tag): the owner's question is on no list" 0 "$(owners "$Q1")"
        eq  "a damaged decision file ($tag): the pass refuses" 1 "$(cleanup_pass removed "$KSEAL")"
        has "  ... naming the session and the decision" "$(tail -n 1 "$T/pass.out")" "wq-$tag ($AQ"
        [ -d "$INST" ] && pass "  ... and the instance is still there" || fail "  ... and the instance is still there" ""
        eq  "  ... with no record entry" 0 "$(cat "$ST/entries.log" 2>/dev/null | grep -c "$Q1")"
        cat "$T/decision.saved" >"$DF"
        eq  "  ... and once the file is whole again the pass is done, leaving it with the owner" "0 1" "$(cleanup_pass removed "$KSEAL") $(owners "$Q1")"
        rm -rf "${KOTO_SESSIONS_BASE:?}/wq-$tag"
    done
    unset TEARDOWN_KOTO_SESSIONS
fi

echo
echo "teardown-pass engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
