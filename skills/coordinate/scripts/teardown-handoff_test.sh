#!/usr/bin/env bash
# teardown-handoff_test.sh -- the handoff seal's refusals for a stopped unit.
#
# Runs `teardown-handoff.sh --seal` in a plugin tree whose instance lookup
# (teardown-locate.sh) is a stand-in printing the listed instance, with the
# koto stand-in (testdata/koto) holding teardown_topic, a coord-log.sh
# stand-in for the seals and the teardown evidence, and stand-ins for
# state-holding.sh, niwa, claude and gh. A durable, merged, handed-off
# worker seals a ready verdict naming its instance, job, transcript, pull
# request, handoff and dispatch id. Each refusal seals `refused` with its
# reason, prints `handoff-refused`, and runs nothing but the listings: a
# pull request merged only from a fork's branch of the same name; no handoff
# link; a handoff on another unit's pull request; a handoff comment that
# doesn't exist; two jobs in the instance; and an instance name that isn't a
# plain name.
#
# A unit that ends with no pull request (shirabe#1075), its handoff on the
# unit's issue: a holding with no branch, an empty branch and a branch GitHub
# doesn't have seal `pr none` beside a `branch` line; a branch with commits
# beyond its base, a link anywhere but the issue, no link, and a unit that
# names no issue refuse; a branch read that fails stops the seal.
#
# The outcome line (shirabe#1424): the unit's last classification, in either
# mode. A look-up that fails, hangs, answers anything else or would start too
# late leaves the same ready verdict without the line; a refused verdict
# never has one.
#
# The job line follows the job's own state file and the listing's pid, never
# the listing's state, which Claude Code 2.1.309 reports as working for every
# job. A job listed working with no pid or a dead one, whose state file reads
# done, stopped or failed, passes, as does one whose listing state is missing
# or unknown. A live pid refuses whatever the state file says; a state file
# reading working refuses whatever the listing says; so do a state file in an
# unknown state, no state file, and a pid that isn't one.
#
# Removed mode, against a koto home of many unrelated sessions: the seal
# recovers the instance path from the one header for the topic and opens only
# the headers that name the topic's slug, never a symlinked one; with no koto
# session store the path comes from a transcript; only unrelated sessions, or
# two instances for the topic, refuse. With only unrelated sessions, a canary
# header that names the topic's instance through a JSON escape stays
# unparsed, so the refusal shows no unrelated header was parsed, whatever
# read it; the same header, once grep can see the slug, recovers the path.
# Whether the worker is gone is worker-join.sh's: a worker niwa lists (by
# the topic or by the instance name the record keeps) refuses, two sessions
# for the topic refuse, and a listing that fails stops the seal; a gone
# worker whose instance directory is still on disk, or whose paired Claude
# Code job is unfinished, refuses, and one whose paired job can't be checked
# because the agents read fails stops the seal; gone, off the disk and every
# paired job finished is ready.
#
# teardown-pass_engine_test.sh keeps one refusal (an unmerged pull request)
# to prove the refused arm reaches surface in real koto, and drives the
# removed mode end to end.
#
# Usage: bash skills/coordinate/scripts/teardown-handoff_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-handoff-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */teardown-handoff-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing [$3] in [$2]" ;; esac; }

# --- the plugin tree and its stand-ins --------------------------------------------------------

S="$T/plugin/skills/coordinate/scripts"
BIN="$T/bin"
mkdir -p "$S" "$BIN"
cp "$HERE/teardown-handoff.sh" "$HERE/dispatch-common.sh" "$HERE/state-common.sh" "$HERE/worker-join.sh" "$HERE/state-schema.jq" "$S/"
# state-common.sh, for the tag rule a milestone tag is matched by, sources the
# shared claim library from the plugin's scripts/lib.
mkdir -p "$T/plugin/scripts/lib"
cp "$HERE/../../../scripts/lib/claim-state.sh" "$T/plugin/scripts/lib/"

# teardown-locate.sh: the instance niwa lists for the topic; with
# $ST/inventory-rc, it answers that code (5: niwa lists none).
cat >"$S/teardown-locate.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = --session ] || exit 64
cat "$ST/inventory"
[ -f "$ST/inventory-rc" ] && exit "$(cat "$ST/inventory-rc")"
exit 0
EOF
# coord-log.sh: a file seal stores the file under ctx/<key> and prints a
# token over it; a token seal is logged and printed back sealed; the
# inventory's capture is a sealed token; the latest entry into teardown and
# the evidence there come from $ST/teardown-ev.
cat >"$S/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
sha() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
cmd="$1"; shift
A_file="" A_key="" A_token="" A_state="" A_after=""
while [ $# -gt 0 ]; do
    case "$1" in
        --unit) A_unit=$2; shift 2 ;;
        --session) A_session=$2; shift 2 ;;
        --name|--where) shift 2 ;;
        --key) A_key=$2; shift 2 ;;
        --state) A_state=$2; shift 2 ;;
        --file) A_file=$2; shift 2 ;;
        --token) A_token=$2; shift 2 ;;
        --after) A_after=$2; shift 2 ;;
        *) exit 64 ;;
    esac
done
case "$cmd" in
    seal)
        if [ -n "$A_file" ]; then
            cp "$A_file" "$ST/ctx/$A_key"
            printf 'sealed:7:%s\n' "$(sha <"$A_file")"
        else
            printf '%s\n' "$A_token" >>"$ST/tokens"
            printf '%s sealed:8:%064d\n' "$A_token" 0
        fi ;;
    capture) printf 'sealed:6:%064d\n' 0 ;;
    entry) [ "$A_state" = teardown ] || exit 1; echo "4 wait" ;;
    evidence)
        [ "$A_state" = teardown ] && [ "$A_after" = 4 ] || exit 64
        printf '{"seq":5,"timestamp":"t","fields":%s}\n' "$(cat "$ST/teardown-ev")" ;;
    classified)
        [ -f "$ST/classified" ] || exit 1
        printf '%s %s\n' "$A_session" "$A_unit" >"$ST/classified-for"
        cat "$ST/classified"
        if [ -f "$ST/classified-hangs" ]; then
            sleep 60 &
            echo $! >"$ST/hang.pid"
            wait
        fi
        exit "$(cat "$ST/classified-rc" 2>/dev/null || echo 0)" ;;
    *) exit 64 ;;
esac
EOF
# state-holding.sh --read: the holding's row; --list: Holdings, that one row.
cat >"$S/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --list "*) jq -c '[.]' "$ST/row.json"; exit 0 ;; esac
cat "$ST/row.json"
EOF
# niwa list and claude agents read their listings ($ST/niwa-fail and
# $ST/agents-fail fail them); any other call is logged.
cat >"$BIN/niwa" <<'EOF'
#!/usr/bin/env bash
[ "$1" = list ] && [ -f "$ST/niwa-fail" ] && { echo "niwa stand-in: list failed" >&2; exit 1; }
[ "$1" = list ] && { cat "$ST/niwa.json"; exit 0; }
printf 'niwa %s\n' "$*" >>"$ST/calls"; exit 64
EOF
cat >"$BIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1" = agents ] && [ -f "$ST/agents-fail" ] && { echo "claude stand-in: agents failed" >&2; exit 1; }
[ "$1" = agents ] && { cat "$ST/agents.json"; exit 0; }
printf 'claude %s\n' "$*" >>"$ST/calls"; exit 64
EOF
# gh: merged pull requests by branch, and a comment by id.
cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 $2" = "pr list" ]; then cat "$ST/merged.json"; exit 0; fi
case "$1 ${2-}" in
    "api repos/"*/issues/comments/*)
        f="$ST/comment-${2##*/}.json"
        [ -f "$f" ] && { cat "$f"; exit 0; }
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
printf 'gh %s\n' "$*" >>"$ST/calls"; exit 64
EOF
chmod +x "$S"/*.sh "$BIN"/*

W="$T/ws"
mkdir -p "$W/.niwa"
: >"$W/.niwa/workspace.toml"
: >"$W/.niwa/instance.json"
export KOTO_STORE="$T/koto" KOTO="$HERE/testdata/koto" NIWA="$BIN/niwa" CLAUDE_CLI="$BIN/claude" GH="$BIN/gh"
export TEARDOWN_CLAUDE_HOME="$T/claude" HOME="$T/home"
mkdir -p "$KOTO_STORE/context/coord" "$HOME"

# --- the worker w5 ----------------------------------------------------------------------------

INST="$W/tsuku+w5"
JOB=4b3597d2
SID=4b3597d2-6184-4a48-ab7f-802b6a29
TR="$TEARDOWN_CLAUDE_HOME/projects/$(printf '%s' "$INST" | sed 's/[^A-Za-z0-9]/-/g')/$SID.jsonl"
URL="https://github.com/acme/widgets/pull/600#issuecomment-1001"
MERGE=0123456789abcdef0123456789abcdef01234567
mkdir -p "$(dirname "$TR")"
printf '{"type":"user"}\n' >"$TR"
printf 'w5' >"$KOTO_STORE/context/coord/teardown_topic"
N=0
# fixture: a durable, merged, handed-off w5 whose job is finished the way
# Claude Code 2.1.309 shows it: listed as working with no pid, and its own
# state file reading done. It builds a fresh state directory with no
# removed-mode session store: rfixture exports TEARDOWN_KOTO_SESSIONS after
# calling this, so a case built here never reads the store a removed-mode
# case left behind.
fixture() {
    unset TEARDOWN_KOTO_SESSIONS
    N=$((N + 1))
    export ST="$T/state-$N"
    mkdir -p "$ST/ctx"
    printf 'found\ninstance %s\ntopic w5\n' "$INST" >"$ST/inventory"
    printf '{"teardown":"stopped","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
    printf '{"worker":"w5","unit":"#591","repo":"acme/widgets","branch":"feat/w5"}\n' >"$ST/row.json"
    printf '[{"name":"tsuku+w5","path":"%s","session_name":"w5-1a2b3c4d","dispatch_id":"dsp-01"}]\n' "$INST" >"$ST/niwa.json"
    printf '[{"id":"%s","cwd":"%s","sessionId":"%s","name":"w5-1a2b3c4d","state":"working"}]\n' "$JOB" "$INST" "$SID" >"$ST/agents.json"
    jobstate done
    printf '[{"number":600,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"acme"}}]\n' "$MERGE" >"$ST/merged.json"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/600","body":"what only the worker knew"}\n' >"$ST/comment-1001.json"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/599","body":"another unit"}\n' >"$ST/comment-1002.json"
    : >"$ST/calls"
}
# jobstate <state>: the job's own state file reads that state.
jobstate() {
    mkdir -p "$TEARDOWN_CLAUDE_HOME/jobs/$JOB"
    printf '{"state":"%s","sessionId":"%s"}\n' "$1" "$SID" >"$TEARDOWN_CLAUDE_HOME/jobs/$JOB/state.json"
}
# listed <jq filter>: the job's listing row, changed by the filter.
listed() { jq -c "[.[] | $1]" "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"; }
seal() { (cd "$W" && bash "$S/teardown-handoff.sh" --seal --session coord 2>"$T/seal.err"); }
verdict() { cat "$ST/ctx/teardown_handoff" 2>/dev/null; }
# refused <label> <reason>: the seal refuses with the reason, sealed, running
# nothing beyond the listings and reads.
refused() {
    local out rc
    out=$(seal); rc=$?
    eq  "$1: exit 0" 0 "$rc"
    case "$out" in "handoff-refused sealed:"*) ok "$1: prints handoff-refused" ;; *) bad "$1: prints handoff-refused" "$out $(cat "$T/seal.err")" ;; esac
    eq  "$1: the verdict is refused" refused "$(verdict | sed -n 1p)"
    has "$1: the verdict says why" "$(verdict | sed -n 2p)" "$2"
    eq  "$1: nothing else ran" "" "$(cat "$ST/calls")"
}

# --- ready: the control the refusals are measured against --------------------------------------

fixture
OUT=$(seal); RC=$?
eq  "ready: exit 0" 0 "$RC"
case "$OUT" in "handoff-ready keyseal:7:"*) ok "ready: prints handoff-ready with the verdict's key seal" ;; *) bad "ready: prints handoff-ready with the verdict's key seal" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "ready: the verdict names the topic, instance, job, transcript, pull request, handoff, dispatch id" \
    "ready|topic w5|instance tsuku+w5 $INST|job $JOB $SID|transcript $TR|pr acme/widgets#600 $MERGE|handoff $URL|dispatch dsp-01" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "ready: nothing else ran" "" "$(cat "$ST/calls")"

# --- the outcome line: the unit's last classification (shirabe#1424) ---------------------------
#
# The control's verdict above has no such line, its unit having no
# classification. Every way the look-up has no answer gives that same
# verdict, ready.
PLAIN=$(verdict)
for w in done blocked needs_fix; do
    fixture
    echo "$w" >"$ST/classified"
    OUT=$(seal); RC=$?
    case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a unit last classified $w is ready" ;; *) bad "a unit last classified $w is ready" "$OUT $(cat "$T/seal.err")" ;; esac
    eq "  ... and its verdict gains the outcome line alone" "$PLAIN
outcome $w" "$(verdict)"
    eq "  ... looked up in this session, for this unit" "coord w5" "$(cat "$ST/classified-for" 2>/dev/null)"
done
# no_outcome <label>: the seal is ready on the plain verdict.
no_outcome() {
    local out rc
    out=$(seal); rc=$?
    case "$rc $out" in "0 handoff-ready keyseal:7:"*) ok "$1: ready" ;; *) bad "$1: ready" "$out $(cat "$T/seal.err")" ;; esac
    eq "$1: no outcome line" "$PLAIN" "$(verdict)"
}
for w in removed '' 'done blocked' "done
blocked"; do
    fixture
    printf '%s\n' "$w" >"$ST/classified"
    no_outcome "a look-up answering [$(printf '%s' "$w" | tr '\n' '/')]"
done
# coord-log.sh seals the verdict too, so it can't be missing altogether: 64 is
# one too old to know the look-up. One that finds no jq or koto exits 2, and
# 127 is a shell that can't start it.
for c in "1 with no answer" "2 on a failed read" "64 not knowing the look-up" "127 not started"; do
    fixture
    echo done >"$ST/classified"
    echo "${c%% *}" >"$ST/classified-rc"
    no_outcome "a look-up that exits $c"
done
fixture
echo done >"$ST/classified"
: >"$ST/classified-hangs"
SECONDS=0
no_outcome "a look-up that hangs"
[ "$SECONDS" -lt 10 ] && ok "  ... and the seal didn't wait for it" || bad "  ... and the seal didn't wait for it" "$SECONDS s"
HUNG=$(cat "$ST/hang.pid" 2>/dev/null)
for i in 1 2 3 4 5; do kill -0 "$HUNG" 2>/dev/null || break; sleep 1; done
[ -n "$HUNG" ] && ! kill -0 "$HUNG" 2>/dev/null && ok "  ... and nothing of it is left running" || bad "  ... and nothing of it is left running" "pid [$HUNG]"
# A bash started with SECONDS in its environment counts on from there, so the
# seal takes its reads to have used 20 seconds already.
fixture
echo done >"$ST/classified"
OUT=$(export SECONDS=20; seal)
case "$OUT" in "handoff-ready keyseal:7:"*) ok "a seal whose reads were slow: ready" ;; *) bad "a seal whose reads were slow: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq "  ... with no outcome line" "$PLAIN" "$(verdict)"
[ ! -e "$ST/classified-for" ] && ok "  ... and the look-up never ran" || bad "  ... and the look-up never ran" "it ran"
fixture
echo done >"$ST/classified"
printf '{"teardown":"stopped"}' >"$ST/teardown-ev"
refused "a refused verdict, whatever the classification" "no handoff link"
case "$(verdict)" in *$'\noutcome '*) bad "  ... has no outcome line" "$(verdict)" ;; *) ok "  ... has no outcome line" ;; esac

# --- refusals --------------------------------------------------------------------------------

fixture
printf '[{"number":601,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"someone"}}]\n' "$MERGE" >"$ST/merged.json"
refused "a merged pull request from a fork's branch of the same name" "no pull request from feat/w5 in acme/widgets is merged"

fixture
printf '{"teardown":"stopped"}' >"$ST/teardown-ev"
refused "no handoff link" "no handoff link"

fixture
printf '{"teardown":"stopped","handoff":"https://github.com/acme/widgets/pull/599#issuecomment-1002"}' >"$ST/teardown-ev"
refused "a handoff on another unit's pull request" "neither a merged pull request of the unit nor its issue"

fixture
printf '{"teardown":"stopped","handoff":"https://github.com/acme/widgets/pull/600#issuecomment-9999"}' >"$ST/teardown-ev"
refused "a handoff comment that doesn't exist" "doesn't exist"

fixture
jq -c '. + [.[0] | .id = "9c9c9c9c" | .sessionId = "9c9c9c9c-0000-4000-8000-00000000"]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
refused "two jobs in the instance" "$JOB, 9c9c9c9c"

# --- a job that runs from a directory inside the instance (shirabe#1243) -----------------------
#
# A worker resumed in place from one of its instance's worktrees has that
# worktree as its job's cwd. The job is the instance's all the same; a
# directory that only shares the instance path as a string prefix is not.
fixture
listed ".cwd = \"$INST/.niwa/worktrees/repo-1a2b\""
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a job in a worktree under the instance is ready" ;; *) bad "a job in a worktree under the instance is ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
has "  ... and the verdict names that job" "$(verdict)" "job $JOB $SID"

fixture
jq -c --arg c "$INST/public/repo" '. + [.[0] | .id = "9c9c9c9c" | .sessionId = "9c9c9c9c-0000-4000-8000-00000000" | .cwd = $c]' "$ST/agents.json" >"$ST/a.tmp" && mv "$ST/a.tmp" "$ST/agents.json"
refused "two jobs under one instance, one at its path and one below it" "2 Claude Code jobs ran in $INST ($JOB, 9c9c9c9c)"

fixture
listed ".cwd = \"$INST-other\""
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a job in a sibling directory that shares the instance path as a prefix is no job of the instance: ready" ;; *) bad "a job in a sibling directory that shares the instance path as a prefix is no job of the instance: ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
has "  ... and the verdict says job -" "$(verdict)" "job -"
case "$(verdict)" in *$'\ntranscript '*) bad "  ... with no transcript line" "$(verdict)" ;; *) ok "  ... with no transcript line" ;; esac
has "  ... and still names the instance" "$(verdict)" "instance "

# A worker whose Claude session was removed by hand: Claude Code lists no job
# at all, niwa still lists the instance. The verdict is ready with `job -`.
fixture
echo '[]' >"$ST/agents.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "no job listed at all is ready" ;; *) bad "no job listed at all is ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
has "  ... and the verdict says job -" "$(verdict)" "job -"

# --- a pull request in another repository (shirabe#1581) ---------------------------------------
#
# The holding's repo is acme/widgets and its pull_request link names
# acme/gadgets, where the pull request merged. This gh answers by repository,
# as GitHub would: merged-<owner>_<repo>.json for a pull request list, none
# where there is no such file, and each read is logged to $ST/reads.
BIN2="$T/bin-by-repo"
mkdir -p "$BIN2"
cat >"$BIN2/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 $2" = "pr list" ]; then
    repo="" prev=""
    for a in "$@"; do [ "$prev" = --repo ] && repo=$a; prev=$a; done
    printf 'pr list %s\n' "$repo" >>"$ST/reads"
    f="$ST/merged-$(printf '%s' "$repo" | tr / _).json"
    if [ -f "$f" ]; then cat "$f"; else echo '[]'; fi
    exit 0
fi
case "$1 ${2-}" in
    "api repos/"*/issues/comments/*)
        printf '%s\n' "$2" >>"$ST/reads"
        f="$ST/comment-${2##*/}.json"
        [ -f "$f" ] && { cat "$f"; exit 0; }
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
printf 'gh %s\n' "$*" >>"$ST/calls"; exit 64
EOF
chmod +x "$BIN2/gh"
GURL="https://github.com/acme/gadgets/pull/600#issuecomment-1003"
# xfixture <pull_request cell>: fixture, with the row's link, the pull
# request merged in acme/gadgets only, and a handoff on it there.
xfixture() {
    fixture
    jq -c --arg p "$1" '. + {pull_request: $p}' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
    mv "$ST/merged.json" "$ST/merged-acme_gadgets.json"
    printf '{"teardown":"stopped","handoff":"%s"}' "$GURL" >"$ST/teardown-ev"
    printf '{"issue_url":"https://api.github.com/repos/acme/gadgets/issues/600","body":"what only the worker knew"}\n' >"$ST/comment-1003.json"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"on the unit'"'"'s issue"}\n' >"$ST/comment-1004.json"
    : >"$ST/reads"
}
GLINK='[#600](https://github.com/acme/gadgets/pull/600)'
export GH="$BIN2/gh"

xfixture "$GLINK"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "elsewhere: a pull request merged in the repository the link names is ready" ;; *) bad "elsewhere: a pull request merged in the repository the link names is ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
has "elsewhere: the verdict names the pull request in that repository" "$(verdict)" "pr acme/gadgets#600 $MERGE"
has "elsewhere: and the handoff on it" "$(verdict)" "handoff $GURL"
eq  "elsewhere: the merged pull requests and the comment are read there" "pr list acme/gadgets|repos/acme/gadgets/issues/comments/1003" "$(tr '\n' '|' <"$ST/reads" | sed 's/|$//')"

xfixture "$GLINK"
printf '{"teardown":"stopped","handoff":"https://github.com/acme/widgets/issues/591#issuecomment-1004"}' >"$ST/teardown-ev"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "elsewhere: a handoff on the unit's issue in the holding's repo is ready" ;; *) bad "elsewhere: a handoff on the unit's issue in the holding's repo is ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
eq  "elsewhere: that comment is read in the holding's repo" "pr list acme/gadgets|repos/acme/widgets/issues/comments/1004" "$(tr '\n' '|' <"$ST/reads" | sed 's/|$//')"

xfixture "$GLINK"
printf '{"teardown":"stopped","handoff":"https://github.com/acme/widgets/pull/600#issuecomment-1001"}' >"$ST/teardown-ev"
refused "elsewhere: a handoff on #600 in the holding's repo, where it is not the unit's" "the handoff comment is on #600, which is neither a merged pull request of the unit nor its issue"

xfixture "$GLINK"
printf '{"teardown":"stopped","handoff":"https://github.com/acme/tools/pull/600#issuecomment-1003"}' >"$ST/teardown-ev"
refused "elsewhere: a handoff in a third repository" "the handoff comment is in acme/tools, not the holding's acme/widgets or its pull request's acme/gadgets"

# A link that names no repository is looked up in the holding's repo.
xfixture '[#600]'
refused "a link naming no repository, the pull request merged elsewhere" "no pull request from feat/w5 in acme/widgets is merged"
xfixture '[#600]'
mv "$ST/merged-acme_gadgets.json" "$ST/merged-acme_widgets.json"
printf '{"teardown":"stopped","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a link naming no repository, merged in the holding's repo, is ready" ;; *) bad "a link naming no repository, merged in the holding's repo, is ready" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac
has "  ... and names the pull request there" "$(verdict)" "pr acme/widgets#600 $MERGE"
export GH="$BIN/gh"

# --- the job line: finished by its state file and its pid (shirabe#1182) -----------------------
#
# The listing's state is activity, not lifecycle: Claude Code 2.1.309 lists
# every job as working, a stopped one included (the ready control above). A
# job passes when its own state file reads done, stopped or failed and the
# listing shows no live pid; a disagreement in the running direction, a live
# pid or a state file reading working, refuses whatever the other source says.
# A live pid is this shell's; a dead one is a reaped child's.
sleep 0 &
DEAD=$!
wait "$DEAD"
# passes <label>: the seal is ready and its verdict carries the job line.
passes() {
    local out rc
    out=$(seal); rc=$?
    eq  "$1: exit 0" 0 "$rc"
    case "$out" in "handoff-ready keyseal:"*) ok "$1: prints handoff-ready" ;; *) bad "$1: prints handoff-ready" "$out $(cat "$T/seal.err")" ;; esac
    has "$1: the verdict carries the job line" "$(verdict | tr '\n' '|')" "|job $JOB $SID|"
    eq  "$1: nothing else ran" "" "$(cat "$ST/calls")"
}

for s in stopped failed; do
    fixture
    jobstate "$s"
    passes "listed working, no pid, a state file reading $s"
done
fixture
listed ".pid = $DEAD"
passes "listed working with a dead pid, a state file reading done"
fixture
listed 'del(.state)'
passes "a listing row with no state, a state file reading done"
fixture
listed '.state = "waiting"'
passes "a listing state the script doesn't know, a state file reading done"

for s in done stopped failed; do
    fixture
    listed ".state = \"done\" | .pid = $$"
    jobstate "$s"
    refused "a live pid, a state file reading $s" "job $JOB is still running (pid $$)"
done
for l in working done; do
    fixture
    listed ".state = \"$l\""
    jobstate working
    refused "a state file reading working, listed $l with no pid" "the state file of job $JOB reads working"
done
fixture
jobstate waiting
refused "a state file in a state the script doesn't know" "reads [waiting], which isn't known to be finished"
fixture
rm -f "$TEARDOWN_CLAUDE_HOME/jobs/$JOB/state.json"
refused "a job with no state file" "job $JOB has no state file"
fixture
listed '.pid = "1234x"'
refused "a pid that isn't one" "which is not a pid"

# An instance name niwa lists that isn't a plain name never reaches a command.
fixture
jq -c '[.[] | .name = "--workspace"]' "$ST/niwa.json" >"$ST/n.tmp" && mv "$ST/n.tmp" "$ST/niwa.json"
refused "an instance name that isn't a plain name" "not a plain instance name"

# --- removed: the instance path from a large koto home ---------------------------------------------
#
# A unit torn down outside the pass: the inventory answers absent, the
# evidence says removed, and niwa and Claude Code list nothing. The instance
# path comes from the one koto session header whose execution_dir sits under
# `<anything>+w5-<8 hex>` directly in the workspace root. The koto home also
# holds 300 unrelated sessions, and a `head` stand-in on PATH logs every
# session file the seal opens, so the test sees that only the headers naming
# the topic's slug are read. The instance names are put together at run time
# from their parts, as in teardown-pass_engine_test.sh.
inst() { printf '%s+w5-%s' "$1" "$2"; }
RINST="$W/$(inst tsuku 5e6f7a8b)"
REAL_HEAD=$(command -v head)
CB="$T/countbin"
mkdir -p "$CB"
cat >"$CB/head" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
    case "$a" in "$TEARDOWN_KOTO_SESSIONS"/*) printf '%s\n' "$a" >>"$ST/opened" ;; esac
done
exec "$REAL_HEAD" "$@"
EOF
chmod +x "$CB/head"
export REAL_HEAD
# header <session name> <execution_dir> [extra field]: one koto session file.
header() {
    mkdir -p "$TEARDOWN_KOTO_SESSIONS/$1"
    printf '{"schema_version":1,"workflow":"%s","execution_dir":"%s"%s}\n{"seq":1}\n' "$1" "$2" "${3-}" \
        >"$TEARDOWN_KOTO_SESSIONS/$1/koto-$1.state.jsonl"
}
# unrelated <n>: n sessions of other units, some in other instances under the
# workspace root and some outside it, none naming w5's slug.
unrelated() {
    local i=0 dirs=""
    while [ "$i" -lt "$1" ]; do
        dirs="$dirs $TEARDOWN_KOTO_SESSIONS/other-$i"
        i=$((i + 1))
    done
    # shellcheck disable=SC2086
    mkdir -p $dirs
    i=0
    while [ "$i" -lt "$1" ]; do
        if [ $((i % 2)) = 0 ]; then
            ed="$W/tsuku+other$i-0a0b0c0d/public/repo"
        else
            ed="$T/elsewhere/$i"
        fi
        printf '{"schema_version":1,"workflow":"other-%s","execution_dir":"%s"}\n{"seq":1}\n' "$i" "$ed" \
            >"$TEARDOWN_KOTO_SESSIONS/other-$i/koto-other-$i.state.jsonl"
        i=$((i + 1))
    done
}
# rfixture: the worker w5, removed outside the pass, with its own session store.
rfixture() {
    fixture
    export TEARDOWN_KOTO_SESSIONS="$ST/koto-sessions"
    mkdir -p "$TEARDOWN_KOTO_SESSIONS"
    printf 'absent\ntopic w5\n' >"$ST/inventory"
    printf '5' >"$ST/inventory-rc"
    printf '{"teardown":"removed","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
    printf '[]\n' >"$ST/niwa.json"
    printf '[]\n' >"$ST/agents.json"
    : >"$ST/opened"
}
# cseal: the seal, with the counting head first on PATH; its output in OUT
# and its exit code in RC.
cseal() {
    local saved=$PATH
    export PATH="$CB:$PATH"
    OUT=$(seal)
    RC=$?
    export PATH="$saved"
}
RVERDICT="ready|topic w5|removed yes|instance - $RINST|job -|pr acme/widgets#600 $MERGE|handoff $URL|dispatch -"

# 300 unrelated sessions, the worker's own, and a decoy that names the slug
# but records a directory outside the workspace root.
rfixture
unrelated 300
header wk-rm "$RINST/public/repo"
header wk-far "$T/far/repo" ",\"note\":\"$(inst x 3c4d5e6f)\""
cseal
eq  "removed, 300 unrelated sessions: exit 0" 0 "$RC"
case "$OUT" in "handoff-ready keyseal:7:"*) ok "removed, 300 unrelated sessions: prints handoff-ready" ;; *) bad "removed, 300 unrelated sessions: prints handoff-ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "removed, 300 unrelated sessions: the verdict names the recovered instance path" "$RVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "removed, 300 unrelated sessions: only the two headers naming the slug were opened" \
    "$TEARDOWN_KOTO_SESSIONS/wk-far/koto-wk-far.state.jsonl|$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl" \
    "$(sort "$ST/opened" | tr '\n' '|' | sed 's/|$//')"
eq  "removed, 300 unrelated sessions: nothing else ran" "" "$(cat "$ST/calls")"

# A job still listed in a directory under the recovered path means the unit
# wasn't removed (shirabe#1243); one in a sibling sharing the prefix doesn't.
rfixture
header wk-rm "$RINST/public/repo"
printf '[{"id":"9c9c9c9c","cwd":"%s/public/repo","sessionId":"9c9c9c9c-0000-4000-8000-00000000"}]\n' "$RINST" >"$ST/agents.json"
refused "removed, a job still listed under the instance path" "Claude Code lists job 9c9c9c9c in $RINST; it was not removed"
rfixture
header wk-rm "$RINST/public/repo"
printf '[{"id":"9c9c9c9c","cwd":"%s-other","sessionId":"9c9c9c9c-0000-4000-8000-00000000"}]\n' "$RINST" >"$ST/agents.json"
cseal
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "removed, a job in a sibling sharing the path as a prefix is not the unit's" ;; *) bad "removed, a job in a sibling sharing the path as a prefix is not the unit's" "$OUT $(cat "$T/seal.err") $(verdict)" ;; esac

# Whether the worker is gone is worker-join.sh's answer (wj_liveness), and a
# gone worker still needs its instance directory off the disk and no paired
# Claude Code job running here (wj_instance_dirs, wj_jobs_clear).
# nostop <label> <reason>: the seal stops (exit 2), saying why, nothing sealed.
nostop() {
    cseal
    eq  "$1: exit 2" 2 "$RC"
    has "$1: says why" "$(cat "$T/seal.err")" "$2"
    eq  "$1: no verdict" "" "$(verdict)"
}
RNAME=$(basename "$RINST")
RSESS=${RNAME#*+}
PJOB="$TEARDOWN_CLAUDE_HOME/jobs/""77aa77aa"
# pjob <state>: a Claude Code job named for the worker's session, in <state>.
pjob() {
    mkdir -p "$PJOB"
    printf '{"state":"%s","name":"%s","sessionId":"77aa77aa-''0000-4000-8000-000000000000"}\n' "$1" "$RSESS" >"$PJOB/state.json"
}
# Live: niwa lists a session named for the topic.
rfixture
header wk-rm "$RINST/public/repo"
jq -nc --arg n "$RNAME" --arg p "$RINST" --arg s "$RSESS" '[{name: $n, path: $p, session_name: $s}]' >"$ST/niwa.json"
refused "removed, the worker reads live" "niwa lists an instance for w5 (session $RSESS, instance $RNAME); it was not removed"
# Live by the kept identity: the record keeps the instance's name, and niwa
# lists that instance under a session name the topic wouldn't match.
rfixture
header wk-rm "$RINST/public/repo"
jq -c --arg n "$RNAME" '.identity = {instance_name: $n}' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
jq -nc --arg n "$RNAME" '[{name: $n, path: "/elsewhere", session_name: "renamed-0f0f0f0f"}]' >"$ST/niwa.json"
refused "removed, the worker reads live by its kept instance name" "niwa lists an instance for w5 (session renamed-0f0f0f0f, instance $RNAME)"
# Unknown: two sessions for the topic, and a listing that can't be read.
rfixture
header wk-rm "$RINST/public/repo"
printf '[{"name":"a+w5-''11111111","session_name":"w5-11111111"},{"name":"b+w5-''22222222","session_name":"w5-22222222"}]\n' >"$ST/niwa.json"
refused "removed, the worker reads unknown (two sessions)" "whether the worker of w5 is gone can't be told from niwa's listing (ambiguous)"
rfixture
header wk-rm "$RINST/public/repo"
: >"$ST/niwa-fail"
nostop "removed, the worker reads unknown (the listing fails)" "niwa list could not be read (listing-failed)"
# Gone, but the instance directory is still on disk.
rfixture
header wk-rm "$RINST/public/repo"
mkdir -p "$RINST"
refused "removed, gone but the instance directory is on disk" "niwa lists no instance for w5, but its instance directory $RINST is still on disk"
rm -r "$RINST"
# Gone, but a job paired with the worker is unfinished.
rfixture
header wk-rm "$RINST/public/repo"
pjob working
refused "removed, gone but a paired job is unfinished" "a Claude Code job of w5's worker is still running on this host"
# Gone, a paired job reads done, but the agents read that would show its pid
# fails.
rfixture
header wk-rm "$RINST/public/repo"
pjob done
: >"$ST/agents-fail"
nostop "removed, gone but the agents read fails with a paired job" "the Claude Code jobs of w5's worker could not be read"
# Gone, the directory off the disk and every paired job finished: ready.
rfixture
header wk-rm "$RINST/public/repo"
pjob done
cseal
eq  "removed, gone, no directory, every paired job finished: ready" "0|$RVERDICT" "$RC|$(verdict | tr '\n' '|' | sed 's/|$//')"
rfixture
header wk-rm "$RINST/public/repo"
echo blocked >"$ST/classified"
cseal
eq  "removed, last classified blocked: the verdict gains the outcome line alone" "0|$RVERDICT|outcome blocked" "$RC|$(verdict | tr '\n' '|' | sed 's/|$//')"
rm -rf "$PJOB"

# A header symlinked into the store is never read, even when it names the slug.
rfixture
unrelated 4
header wk-rm "$RINST/public/repo"
mkdir -p "$TEARDOWN_KOTO_SESSIONS/wk-link"
ln -s "$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl" "$TEARDOWN_KOTO_SESSIONS/wk-link/koto-wk-link.state.jsonl"
cseal
eq  "removed, a symlinked header: the verdict names the instance path" "$RVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "removed, a symlinked header: it isn't opened" "$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl" "$(cat "$ST/opened")"

# No koto session store at all: the path comes from a transcript's cwd.
rfixture
# rm, not rmdir: rmdir isn't on run-tests.sh's PATH, and the store it left in
# place passed this case without testing a missing store.
rm -r "$TEARDOWN_KOTO_SESSIONS"
[ -e "$TEARDOWN_KOTO_SESSIONS" ] && bad "removed, no koto session store: the fixture has no store" "$TEARDOWN_KOTO_SESSIONS is still there"
RPD="$TEARDOWN_CLAUDE_HOME/projects/$(printf '%s' "$RINST" | sed 's/[^A-Za-z0-9]/-/g')"
RJOB=9f8e7d6c
RSID="$RJOB-1111-4222-8333-444455556666"
mkdir -p "$RPD"
printf '{"type":"user","timestamp":"2026-10-01T09:00:00.000Z","cwd":"%s","sessionId":"%s"}\n' "$RINST" "$RSID" >"$RPD/$RSID.jsonl"
cseal
eq  "removed, no koto session store: exit 0" 0 "$RC"
eq  "removed, no koto session store: the path and job come from the transcript" \
    "ready|topic w5|removed yes|instance - $RINST|job $RJOB $RSID|transcript $RPD/$RSID.jsonl|pr acme/widgets#600 $MERGE|handoff $URL|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
rm -rf "$RPD"

# Only unrelated sessions and no transcript: no candidate, refused. One of
# them is a canary whose header spells the `+` in w5's instance as a JSON
# unicode escape: jq reads it as a path candidate() accepts, but grep's
# fixed string doesn't match the file, so the prefilter never hands it on. A
# seal that opened the unrelated headers by any means (head, sed, read) and
# parsed them would recover the canary's path and turn ready, so the refusal
# and the verdict's silence on that path hold without the head stand-in.
# The doubled backslash is shell quoting: the file must hold the six-character
# escape, never a plain `+`, or grep would match the canary and the case would
# prove nothing.
CANARY="$W/tsuku\\u002bw5-5e6f7a8b/public/repo"
rfixture
unrelated 20
header canary "$CANARY"
cseal
case "$OUT" in "handoff-refused sealed:"*) ok "removed, only unrelated sessions: prints handoff-refused" ;; *) bad "removed, only unrelated sessions: prints handoff-refused" "$OUT $(cat "$T/seal.err")" ;; esac
has "removed, only unrelated sessions: the verdict says why" "$(verdict | sed -n 2p)" "no instance path for w5 could be recovered"
case "$(verdict)" in
    *"$RINST"*) bad "removed, only unrelated sessions: no header was parsed, the canary's path isn't recovered" "$(verdict)" ;;
    *) ok "removed, only unrelated sessions: no header was parsed, the canary's path isn't recovered" ;;
esac
eq  "removed, only unrelated sessions: no header was opened through head" "" "$(cat "$ST/opened")"

# The canary's control: the same header with the slug also written plainly in
# a later field, so grep hands it on. The seal must recover the instance path
# from the escaped execution_dir; were candidate() to stop accepting it, the
# case above would pass without testing anything.
rfixture
unrelated 4
header canary "$CANARY" ',"note":"+w5-"'
cseal
eq  "removed, the canary's control: a header grep hands on recovers the canary's path" "$RVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"

# Two sessions in two instances for the topic: two candidates, refused.
rfixture
unrelated 20
header wk-rm "$RINST/public/repo"
header wk-rm2 "$W/$(inst other 2b3c4d5e)"
cseal
case "$OUT" in "handoff-refused sealed:"*) ok "removed, two candidates: prints handoff-refused" ;; *) bad "removed, two candidates: prints handoff-refused" "$OUT $(cat "$T/seal.err")" ;; esac
has "removed, two candidates: the verdict names both" "$(verdict | sed -n 2p)" "2 instance paths for w5 were recovered"

# A merged holding whose worker was torn down outside the pass, with no
# handoff comment (shirabe#1529): niwa lists no instance, Claude Code lists no
# job, the pull request merged, and the gone worker never wrote a comment, so
# the evidence says removed with no handoff. The seal is ready, and the
# verdict says `handoff none` where a link would be.
rfixture
header wk-rm "$RINST/public/repo"
# The worker's own koto session last moved long ago: it is over.
printf '{"seq":2,"timestamp":"2026-10-01T09:00:00.000Z","type":"transitioned"}\n' \
    >>"$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl"
printf '{"teardown":"removed"}' >"$ST/teardown-ev"
cseal
eq  "removed, no handoff comment: exit 0" 0 "$RC"
case "$OUT" in "handoff-ready keyseal:7:"*) ok "removed, no handoff comment: prints handoff-ready" ;; *) bad "removed, no handoff comment: prints handoff-ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "removed, no handoff comment: the verdict says handoff none" \
    "ready|topic w5|removed yes|instance - $RINST|job -|pr acme/widgets#600 $MERGE|handoff none|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "removed, no handoff comment: nothing else ran" "" "$(cat "$ST/calls")"

# The same unit, with the worker's transcript left behind, so the worker's
# session id is known. Each case below changes one thing that says the
# worker is not over; with none of them the seal is ready.
# nfixture: removed, no link, the worker's koto session idle since
# 2026-10-01T09:00:00Z, and its transcript in the instance's project directory.
nfixture() {
    rfixture
    header wk-rm "$RINST/public/repo"
    printf '{"seq":2,"timestamp":"2026-10-01T09:00:00.000Z","type":"transitioned"}\n' \
        >>"$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl"
    printf '{"teardown":"removed"}' >"$ST/teardown-ev"
    rm -rf "$RPD" "$TEARDOWN_CLAUDE_HOME/jobs/$RJOB"
    mkdir -p "$RPD"
    printf '{"type":"user","timestamp":"2026-10-01T09:00:00.000Z","cwd":"%s","sessionId":"%s"}\n' "$RINST" "$RSID" >"$RPD/$RSID.jsonl"
}
NVERDICT="ready|topic w5|removed yes|instance - $RINST|job $RJOB $RSID|transcript $RPD/$RSID.jsonl|pr acme/widgets#600 $MERGE|handoff none|dispatch -"
nfixture
cseal
eq  "removed, no handoff comment, the worker's transcript left: exit 0" 0 "$RC"
eq  "removed, no handoff comment, the worker's transcript left: the verdict names its session and says handoff none" "$NVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"

# Its job finished: its own state file says so.
nfixture
mkdir -p "$TEARDOWN_CLAUDE_HOME/jobs/$RJOB"
printf '{"state":"done","sessionId":"%s"}\n' "$RSID" >"$TEARDOWN_CLAUDE_HOME/jobs/$RJOB/state.json"
cseal
eq  "removed, no handoff comment, the worker's job state reads done: the verdict says handoff none" "$NVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"

nfixture
printf '[{"id":"%s","cwd":"%s/elsewhere","sessionId":"%s","state":"working"}]\n' "$RJOB" "$T" "$RSID" >"$ST/agents.json"
refused "removed, no handoff comment, Claude Code lists a job for the worker's session" "the worker's session $RSID is still live: Claude Code lists job $RJOB"

nfixture
mkdir -p "$TEARDOWN_CLAUDE_HOME/jobs/$RJOB"
printf '{"state":"working","sessionId":"%s"}\n' "$RSID" >"$TEARDOWN_CLAUDE_HOME/jobs/$RJOB/state.json"
refused "removed, no handoff comment, the worker's job state reads working" "the worker's session $RSID is still live: the state file of job $RJOB reads working"
rm -rf "$TEARDOWN_CLAUDE_HOME/jobs/$RJOB"

# The worker's koto session moved a minute ago: live.
nfixture
NOW_EPOCH=$(jq -rn '"2026-10-01T09:00:00Z" | fromdateiso8601')
export DC_NOW=$((NOW_EPOCH + 60))
refused "removed, no handoff comment, the worker's koto session moved a minute ago" "the worker's koto session wk-rm is still live: its last event is 60s old"
# Cancelled a minute ago: over.
nfixture
printf '{"seq":3,"timestamp":"2026-10-01T09:00:00.000Z","type":"workflow_cancelled"}\n' \
    >>"$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl"
cseal
eq  "removed, no handoff comment, the worker's koto session was cancelled a minute ago: the verdict says handoff none" "$NVERDICT" "$(verdict | tr '\n' '|' | sed 's/|$//')"
unset DC_NOW

# A worker's koto session with no event time can't be judged: the seal stops
# (exit 2, tick again), and no verdict is sealed.
nfixture
header wk-rm "$RINST/public/repo"
cseal
eq  "removed, no handoff comment, a worker session with no event time: exit 2" 2 "$RC"
has "removed, no handoff comment, a worker session with no event time: says why" "$(cat "$T/seal.err")" "the worker's koto session wk-rm has no timed event"
eq  "removed, no handoff comment, a worker session with no event time: no verdict" "" "$(verdict)"
nfixture
printf 'not json\n' >>"$TEARDOWN_KOTO_SESSIONS/wk-rm/koto-wk-rm.state.jsonl"
cseal
eq  "removed, no handoff comment, a worker session log that can't be read: exit 2" 2 "$RC"
has "removed, no handoff comment, a worker session log that can't be read: says why" "$(cat "$T/seal.err")" "the worker's koto session wk-rm can't be read"

# A link that is there is checked in full, never read as none.
nfixture
printf '{"teardown":"removed","handoff":"not a link"}' >"$ST/teardown-ev"
refused "removed with a malformed handoff link" "the handoff link is not a GitHub comment link"

# A worker torn down outside the pass before any pull request of it merged
# (shirabe#1833): removed, no link, nothing merged from the branch. Once the
# worker is shown to be over, the verdict says `pr none` beside `handoff none`.
nfixture
printf '[]\n' >"$ST/merged.json"
cseal
eq  "removed, no handoff comment, nothing merged: exit 0" 0 "$RC"
case "$OUT" in "handoff-ready keyseal:7:"*) ok "removed, no handoff comment, nothing merged: prints handoff-ready" ;; *) bad "removed, no handoff comment, nothing merged: prints handoff-ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "removed, no handoff comment, nothing merged: the verdict says pr none and handoff none" \
    "ready|topic w5|removed yes|instance - $RINST|job $RJOB $RSID|transcript $RPD/$RSID.jsonl|pr none|handoff none|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "removed, no handoff comment, nothing merged: nothing else ran" "" "$(cat "$ST/calls")"
# The same with the worker's koto session moved a minute ago: live, refused.
nfixture
printf '[]\n' >"$ST/merged.json"
export DC_NOW=$((NOW_EPOCH + 60))
refused "removed, no handoff comment, nothing merged, the worker's koto session moved a minute ago" "the worker's koto session wk-rm is still live: its last event is 60s old"
unset DC_NOW
# The same unit whose holding names no branch (shirabe#1075): the worker never
# cut one, so there is nothing to list, and the verdict is the same.
nfixture
printf '[]\n' >"$ST/merged.json"
jq -c '.branch = ""' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
cseal
eq  "removed, no branch, no handoff comment: the verdict says pr none and handoff none" \
    "ready|topic w5|removed yes|instance - $RINST|job $RJOB $RSID|transcript $RPD/$RSID.jsonl|pr none|handoff none|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
# And with a handoff comment on its issue: ready, `branch none` beside it.
nfixture
printf '[]\n' >"$ST/merged.json"
jq -c '.branch = ""' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
printf '{"teardown":"removed","handoff":"https://github.com/acme/widgets/issues/591#issuecomment-1005"}' >"$ST/teardown-ev"
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"findings"}\n' >"$ST/comment-1005.json"
cseal
eq  "removed, no branch, a handoff comment on the issue: ready with branch none and pr none" \
    "ready|topic w5|removed yes|instance - $RINST|job $RJOB $RSID|transcript $RPD/$RSID.jsonl|branch none|pr none|handoff https://github.com/acme/widgets/issues/591#issuecomment-1005|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
# A removed unit whose evidence carries a link, with nothing merged, refuses
# as before.
nfixture
printf '[]\n' >"$ST/merged.json"
printf '{"teardown":"removed","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
refused "removed with a handoff link, nothing merged" "no pull request from feat/w5 in acme/widgets is merged"
rm -rf "$RPD"
# A stopped unit with nothing merged refuses as before, link or none.
fixture
printf '[]\n' >"$ST/merged.json"
refused "stopped, nothing merged" "no pull request from feat/w5 in acme/widgets is merged"
fixture
printf '[]\n' >"$ST/merged.json"
printf '{"teardown":"stopped"}' >"$ST/teardown-ev"
refused "stopped, no handoff link, nothing merged" "no pull request from feat/w5 in acme/widgets is merged"

# --- a unit that ends with no pull request (shirabe#1075) --------------------------------------
#
# A report-only unit, or a worker stopped before it pushed: nothing merged,
# and the handoff comment is on the unit's issue (#591). This gh answers the
# branch reads from $ST/branch, `absent` (GitHub has no such branch) or the
# number of commits it runs ahead of the default branch, and $ST/branch-fail
# fails them; every read is logged to $ST/reads.
BIN3="$T/bin-branch"
mkdir -p "$BIN3"
cat >"$BIN3/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 $2" = "pr list" ]; then printf 'pr list\n' >>"$ST/reads"; cat "$ST/merged.json"; exit 0; fi
case "$1 ${2-}" in
    "api repos/"*/issues/comments/*)
        printf '%s\n' "$2" >>"$ST/reads"
        f="$ST/comment-${2##*/}.json"
        [ -f "$f" ] && { cat "$f"; exit 0; }
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
    "api repos/acme/widgets/git/ref/heads/"*)
        printf '%s\n' "$2" >>"$ST/reads"
        [ -f "$ST/branch-fail" ] && { echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1; }
        [ "$(cat "$ST/branch")" = absent ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        echo "refs/heads/${2#repos/acme/widgets/git/ref/heads/}"; exit 0 ;;
    "api repos/acme/widgets")
        printf '%s\n' "$2" >>"$ST/reads"; echo main; exit 0 ;;
    "api repos/acme/widgets/compare/"*)
        printf '%s\n' "$2" >>"$ST/reads"; cat "$ST/branch"; exit 0 ;;
esac
printf 'gh %s\n' "$*" >>"$ST/calls"; exit 64
EOF
chmod +x "$BIN3/gh"
export GH="$BIN3/gh"
IURL="https://github.com/acme/widgets/issues/591#issuecomment-1005"
# ofixture <branch> <ahead>: fixture, nothing merged, the holding's branch
# (empty for none), the branch read's answer, and a handoff on the issue.
ofixture() {
    fixture
    printf '[]\n' >"$ST/merged.json"
    jq -c --arg b "$1" '.branch = $b' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
    printf '%s\n' "$2" >"$ST/branch"
    printf '{"teardown":"stopped","handoff":"%s"}' "$IURL" >"$ST/teardown-ev"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"findings, and why no pull request"}\n' >"$ST/comment-1005.json"
    : >"$ST/reads"
}
OTAIL="handoff $IURL|dispatch dsp-01"
OHEAD="ready|topic w5|instance tsuku+w5 $INST|job $JOB $SID|transcript $TR"

# No branch: ready, with branch none and pr none; no pull request is listed.
ofixture "" absent
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "no branch, a handoff on the issue: ready" ;; *) bad "no branch, a handoff on the issue: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "no branch: the verdict says branch none and pr none beside the handoff" "$OHEAD|branch none|pr none|$OTAIL" "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "no branch: only the handoff comment is read" "repos/acme/widgets/issues/comments/1005" "$(tr '\n' '|' <"$ST/reads" | sed 's/|$//')"
eq  "no branch: nothing else ran" "" "$(cat "$ST/calls")"

# An empty branch, pushed with nothing beyond the default branch: ready.
ofixture feat/w5 0
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "an empty branch, a handoff on the issue: ready" ;; *) bad "an empty branch, a handoff on the issue: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "an empty branch: the verdict names the branch beside pr none" "$OHEAD|branch acme/widgets feat/w5|pr none|$OTAIL" "$(verdict | tr '\n' '|' | sed 's/|$//')"
eq  "an empty branch: the branch is read against the default branch" \
    "pr list|repos/acme/widgets/git/ref/heads/feat/w5|repos/acme/widgets|repos/acme/widgets/compare/main...feat/w5|repos/acme/widgets/issues/comments/1005" \
    "$(tr '\n' '|' <"$ST/reads" | sed 's/|$//')"

# A branch GitHub doesn't have (never pushed; the inventory read the
# instance durable): ready, and no compare is made.
ofixture feat/w5 absent
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a branch never pushed: ready" ;; *) bad "a branch never pushed: ready" "$OUT $(cat "$T/seal.err")" ;; esac
has "a branch never pushed: the verdict names the branch" "$(verdict)" "branch acme/widgets feat/w5"
eq  "a branch never pushed: no compare" "pr list|repos/acme/widgets/git/ref/heads/feat/w5|repos/acme/widgets/issues/comments/1005" "$(tr '\n' '|' <"$ST/reads" | sed 's/|$//')"

# A branch with unique commits (an unmerged pull request's, say) is refused.
ofixture feat/w5 3
refused "a branch with commits beyond its base" "no pull request from feat/w5 in acme/widgets is merged, and feat/w5 holds 3 commits beyond acme/widgets's default branch"
eq  "a branch with commits beyond its base: the comment isn't read" "" "$(grep comments "$ST/reads")"

# A branch read that fails stops the seal (exit 2, tick again).
ofixture feat/w5 0
: >"$ST/branch-fail"
OUT=$(seal); RC=$?
eq  "a branch read that fails: exit 2" 2 "$RC"
has "a branch read that fails: says why" "$(cat "$T/seal.err")" "the branch feat/w5 in acme/widgets could not be read: gh: Bad Gateway (HTTP 502)"
eq  "a branch read that fails: no verdict" "" "$(verdict)"

# A branch name the API path can't take as it is refuses.
ofixture 'feat/../w5' 0
refused "a branch name with a .. component" "the branch name [feat/../w5] is not one this check reads"

# The link must be on the unit's issue.
ofixture "" absent
printf '{"teardown":"stopped","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
refused "no branch, a handoff on a pull request" "the holding names no branch, and the handoff link is not a comment on the unit's issue acme/widgets#591"
ofixture "" absent
printf '{"teardown":"stopped","handoff":"https://github.com/acme/tools/issues/591#issuecomment-1005"}' >"$ST/teardown-ev"
refused "no branch, a handoff on an issue of another repository" "the handoff link is not a comment on the unit's issue acme/widgets#591"
ofixture "" absent
printf '{"teardown":"stopped"}' >"$ST/teardown-ev"
refused "no branch, no handoff link" "the holding names no branch, and teardown: stopped carried no handoff link"
ofixture "" absent
jq -c '.unit = "spike-koto-547"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
refused "no branch, a unit that names no issue" "the holding names no branch, and the unit names no issue in acme/widgets for its handoff comment"
# A unit named by its milestone tag names the issue the pick's facts list for
# it, so a milestone dropped before its pull request opened is handed back.
ofixture "" absent
jq -c '.unit = "Milestone 1"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
mkdir -p "$KOTO_STORE/context/coord/coord"
printf '{"units":[{"unit":"Milestone 2","issue":"acme/widgets#592"},{"unit":"Milestone 1","issue":"acme/widgets#591"}]}\n' >"$KOTO_STORE/context/coord/coord/pick.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a milestone tag with no pull request: ready" ;; *) bad "a milestone tag with no pull request: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "  ... the verdict says branch none and pr none beside the handoff on its issue" "$OHEAD|branch none|pr none|$OTAIL" "$(verdict | tr '\n' '|' | sed 's/|$//')"
ofixture "" absent
jq -c '.unit = "Milestone 1: the alpha note"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a milestone tag with its title: ready" ;; *) bad "a milestone tag with its title: ready" "$OUT $(cat "$T/seal.err")" ;; esac
ofixture "" absent
jq -c '.unit = "Feature 1"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "Feature 1 names the pick's Milestone 1, by the shared tag rule: ready" ;; *) bad "Feature 1 names the pick's Milestone 1: ready" "$OUT $(cat "$T/seal.err")" ;; esac
ofixture "" absent
jq -c '.unit = "Feature 1: the alpha note"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "Feature 1 with a title: ready" ;; *) bad "Feature 1 with a title: ready" "$OUT $(cat "$T/seal.err")" ;; esac
ofixture "" absent
jq -c '.unit = "Milestone 2"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
refused "a milestone tag whose issue isn't the link's" "the holding names no branch, and the handoff link is not a comment on the unit's issue acme/widgets#592"
ofixture "" absent
jq -c '.unit = "Milestone 3"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
refused "a milestone tag the pick doesn't list" "the holding names no branch, and the unit names no issue in acme/widgets for its handoff comment"
printf '{"units":[{"unit":"Milestone 1","issue":"acme/tools#591"}]}\n' >"$KOTO_STORE/context/coord/coord/pick.json"
ofixture "" absent
jq -c '.unit = "Milestone 1"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
refused "a milestone tag whose issue is in another repository" "the holding names no branch, and the unit names no issue in acme/widgets for its handoff comment"
ofixture "" absent
jq -c '.unit = "Milestone 1"' "$ST/row.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/row.json"
OUT=$(KOTO_BOUND_ELSEWHERE=coord/pick.json seal); RC=$?
eq "a pick whose presence koto can't answer: exit 2, not a unit with no issue" 2 "$RC"
has "  ... it says the pick's facts could not be checked" "$(cat "$T/seal.err")" "the pick's facts could not be checked"
rm -f "$KOTO_STORE/context/coord/coord/pick.json"
# The handoff comment names nothing that identifies the run behind it.
ofixture "" absent
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"Handoff for worker `w5`: findings."}\n' >"$ST/comment-1005.json"
refused "a handoff comment naming the worker's topic" "the handoff comment names [w5], which identifies the run behind it; edit the comment to say what the work found and what remains, in the repository's own terms"
ofixture "" absent
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"See session %s."}\n' "$SID" >"$ST/comment-1005.json"
refused "a handoff comment naming the worker's session id" "the handoff comment names [$SID]"
ofixture "" absent
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"Retired by coord on the person'"'"'s word."}\n' >"$ST/comment-1005.json"
refused "a handoff comment naming this session" "the handoff comment names [coord]"
ofixture "" absent
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/591","body":"The w5x parser and w5-era notes stay; nothing else remains."}\n' >"$ST/comment-1005.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "  ... a word that only contains the topic is not the topic: ready" ;; *) bad "  ... a word containing the topic was refused" "$OUT $(cat "$T/seal.err")" ;; esac
# The comment is still read back: one that doesn't exist refuses.
ofixture "" absent
rm "$ST/comment-1005.json"
refused "no branch, a handoff comment that doesn't exist" "the handoff comment doesn't exist"
# A merged pull request still takes the merged route, the branch unread.
ofixture feat/w5 3
printf '[{"number":600,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"acme"}}]\n' "$MERGE" >"$ST/merged.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "merged, a handoff on the issue: ready" ;; *) bad "merged, a handoff on the issue: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "merged: the verdict names the pull request, no branch line" "$OHEAD|pr acme/widgets#600 $MERGE|$OTAIL" "$(verdict | tr '\n' '|' | sed 's/|$//')"
export GH="$BIN/gh"

# --- a stopped worker whose instance is already gone reads as removed -------------------------
#
# The coordinator submitted `teardown: stopped`, but by the time of the seal
# niwa lists no instance for the topic (the locator answers 5): the worker was
# removed first, which niwa records as `already-gone` at the ask. That is a
# removal, sealed in removed mode like a hand-removed one beside it, not a
# refusal that ends at teardown_defect. A job Claude Code still lists in the
# instance's path refuses, as it does for `removed`.
echo "== a stopped worker whose instance is already gone =="
rfixture
printf '{"teardown":"stopped","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
header wk-rm "$RINST/public/repo"
cseal
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "stopped, no instance niwa lists: ready" ;; *) bad "stopped, no instance niwa lists: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "stopped, no instance niwa lists: the verdict reads as a removal, as a hand-removed one does" \
    "ready|topic w5|removed yes|instance - $RINST|job -|pr acme/widgets#600 $MERGE|handoff $URL|dispatch -" \
    "$(verdict | tr '\n' '|' | sed 's/|$//')"
rfixture
printf '{"teardown":"stopped","handoff":"%s"}' "$URL" >"$ST/teardown-ev"
header wk-rm "$RINST/public/repo"
printf '[{"id":"9c9c9c9c","cwd":"%s","sessionId":"%s","name":"w5-1a2b3c4d","state":"working"}]\n' "$RINST" "$SID" >"$ST/agents.json"
refused "stopped, no instance niwa lists, a job still listed in its path" "Claude Code lists job 9c9c9c9c in $RINST; it was not removed"

# The locator's answer 3 (the topic is not a dispatch topic) is a refusal the
# run takes to teardown_defect, not a failed read the run would tick again.
fixture
printf '3' >"$ST/inventory-rc"
refused "the locator finds teardown_topic is not a dispatch topic" "the locator says teardown_topic is not a dispatch topic"

# --- a report unit seals on its handoff comment alone (shirabe#1270) ---------------------------
#
# The holding's result kind is `report`: no pull request, no verified head,
# and a handoff comment on GitHub. This gh answers `api user` with the
# coordinator's login and reads the comment's author and time from the
# comment file.
echo "== a report unit =="
BIN4="$T/bin-report"
mkdir -p "$BIN4"
cat >"$BIN4/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 $2" = "pr list" ]; then cat "$ST/merged.json"; exit 0; fi
case "$1 ${2-}" in
    "api user")
        cat "$ST/me"; exit 0 ;;
    "api repos/"*/issues/comments/*)
        printf '%s\n' "$2" >>"$ST/reads"
        f="$ST/comment-${2##*/}.json"
        [ -f "$f" ] && { cat "$f"; exit 0; }
        echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
printf 'gh %s\n' "$*" >>"$ST/calls"; exit 64
EOF
chmod +x "$BIN4/gh"
export GH="$BIN4/gh"
RURL="https://github.com/acme/widgets/issues/700#issuecomment-1007"
RKROW='{"worker":"w5","unit":"#591","repo":"acme/widgets","branch":"","result_kind":"report","dispatched":"2026-09-26","pull_request":"","verified_head":""}'
# kfixture: a stopped w5 holding of result kind report, dispatched
# 2026-09-26, nothing merged, with a comment by the coordinator after that.
kfixture() {
    fixture
    printf '[]\n' >"$ST/merged.json"
    printf 'coordinator-bot\n' >"$ST/me"
    printf '%s\n' "$RKROW" >"$ST/row.json"
    printf '{"teardown":"stopped","handoff":"%s"}' "$RURL" >"$ST/teardown-ev"
    printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"coordinator-bot"},"created_at":"2026-09-27T10:00:00Z","body":"Findings: the parser is slow, and why."}\n' >"$ST/comment-1007.json"
    : >"$ST/reads"
}
kfixture
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a report unit, its comment on an issue that isn't its own: ready" ;; *) bad "a report unit, its comment on an issue that isn't its own: ready" "$OUT $(cat "$T/seal.err")" ;; esac
eq  "a report unit: the verdict says branch none and pr none beside the handoff" \
    "ready|topic w5|instance tsuku+w5 $INST|job $JOB $SID|transcript $TR|branch none|pr none|handoff $RURL|dispatch dsp-01" "$(verdict | tr '\n' '|' | sed 's/|$//')"
kfixture
printf '%s\n' "$RKROW" | jq -c '.branch = "feat/w5"' >"$ST/row.json"
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a report unit with a branch: ready, the branch unread" ;; *) bad "a report unit with a branch: ready" "$OUT $(cat "$T/seal.err")" ;; esac
kfixture
printf '{"teardown":"stopped"}' >"$ST/teardown-ev"
refused "a report unit with no handoff link" "the holding is a report, and teardown: stopped carried no handoff link"
kfixture
printf '{"teardown":"removed"}' >"$ST/teardown-ev"
refused "a report unit with no link, its instance still listed" "teardown: removed, but niwa still lists the instance"
# The unit's record expects a pull request: a report can't leave without one.
kfixture
printf '%s\n' "$RKROW" | jq -c '.pull_request = "[#600](https://github.com/acme/widgets/pull/600)"' >"$ST/row.json"
refused "a report unit whose row links a pull request" "its row links a pull request or holds a verified head"
kfixture
printf '%s\n' "$RKROW" | jq -c '.branch = "feat/w5"' >"$ST/row.json"
printf '[{"number":600,"mergeCommit":{"oid":"%s"},"headRepositoryOwner":{"login":"acme"}}]\n' "$MERGE" >"$ST/merged.json"
refused "a report unit whose branch has a merged pull request" "a pull request from feat/w5 in acme/widgets merged"
kfixture
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"someone-else"},"created_at":"2026-09-27T10:00:00Z","body":"Findings."}\n' >"$ST/comment-1007.json"
refused "a report comment posted by another login" "was not posted by the coordinator's own login"
kfixture
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"coordinator-bot"},"created_at":"2026-09-20T10:00:00Z","body":"Findings."}\n' >"$ST/comment-1007.json"
refused "a report comment posted before the holding was dispatched" "posted before the holding was dispatched on 2026-09-26"
kfixture
printf '{"teardown":"stopped","handoff":"https://github.com/acme/gadgets/issues/700#issuecomment-1007"}' >"$ST/teardown-ev"
refused "a report comment in another repository" "the handoff comment is in acme/gadgets, not the holding's acme/widgets"
kfixture
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"coordinator-bot"},"created_at":"2026-09-27T10:00:00Z","body":"Ran it in %s and found nothing."}\n' "$INST" >"$ST/comment-1007.json"
refused "a report comment naming the instance path" "the handoff comment names the instance's path"
kfixture
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"coordinator-bot"},"created_at":"2026-09-27T10:00:00Z","body":"Used %s_abcdefghijklmnopqrstuvwx to read it."}\n' "gh""p" >"$ST/comment-1007.json"
refused "a report comment holding a token-shaped string" "holds a token-shaped string"
kfixture
printf '{"issue_url":"https://api.github.com/repos/acme/widgets/issues/700","user":{"login":"coordinator-bot"},"created_at":"2026-09-27T10:00:00Z","body":"Handoff for worker `w5`."}\n' >"$ST/comment-1007.json"
refused "a report comment naming the worker's topic" "the handoff comment names [w5]"
kfixture
rm "$ST/comment-1007.json"
refused "a report comment that doesn't exist" "the handoff comment doesn't exist"
# A pull request unit is unchanged: the report checks don't apply to it, and
# the coordinator's login is never asked for.
fixture
OUT=$(seal); RC=$?
case "$RC $OUT" in "0 handoff-ready keyseal:7:"*) ok "a pull request unit: the report checks don't apply" ;; *) bad "a pull request unit: the report checks don't apply" "$OUT $(cat "$T/seal.err")" ;; esac
export GH="$BIN/gh"

# --- ready: the holding read doesn't grow with the entries (shirabe#1315) ---------------------
#
# The holding comes from the real state-holding.sh, reading the record the
# coord session holds: Holdings alone, got directly, and record/ never
# listed, so the same seal on a record with 300 entries makes the same koto
# calls as on one with 3, and reads no entry. The session's log is the run's
# start and its found record, sealed at record_find, so the real reader takes
# the run's facts from it.
echo "== ready: the koto calls don't grow with the entries (shirabe#1315) =="
LOG="$KOTO_STORE/sessions/coord/koto-coord.state.jsonl"
mkdir -p "$(dirname "$LOG")"
{
    printf '{"schema_version":1,"workflow":"coord","template_hash":"feedface","created_at":"2026-09-26T08:00:00.000Z","template_name":"coordinate"}\n'
    jq -nc --arg p "$(cd "$HERE/../../.." && pwd -P)" '{seq: 1, timestamp: "2026-09-26T08:00:00.000Z", type: "workflow_initialized",
        payload: {template_path: "x", variables: {SCOPE: "roadmap", ROADMAP: "docs/roadmaps/ROADMAP-demo.md", DISCIPLINE: "", HOST_REPO: "acme/widgets", PLUGIN_ROOT: $p}}}'
    printf '{"seq":2,"timestamp":"2026-09-26T08:01:00.000Z","type":"transitioned","payload":{"from":"start","to":"record_find","condition_type":"auto"}}\n'
} >"$LOG"
FOUND=$(KOTO_BIN="$KOTO" bash "$HERE/coord-log.sh" seal --session coord --state record_find --token found)
jq -nc --arg v "$FOUND" '{seq: 3, timestamp: "2026-09-26T08:01:00.000Z", type: "variable_captured", payload: {key: "RECORD_FIND", value: $v}}' >>"$LOG"
# th_calls <entries>: the seal's output with the real holding reader, on a
# record holding w5's row and <entries> entries, and its koto calls, kept in
# $T/th.calls.
th_calls() {
    local r="$KOTO_STORE/context/coord/record" i
    fixture
    export KOTO_BIN="$KOTO" DC_RECORD_HOLDING="$HERE/state-holding.sh"
    rm -rf "$r"
    mkdir -p "$r/entries"
    printf '{"scope":{"kind":"roadmap","name":"demo"},"store":"session","written":"2026-09-26T09:00:00Z","pending":false}' >"$r/meta"
    printf '[{"unit":"#591","entry_point":"/shirabe:deliver","mode":"--auto","phase":"executing","dispatch_status":"dispatched","return_path":"message","worker":"w5","repo":"acme/widgets","branch":"feat/w5","verified_head":"","dispatched":"2026-09-26","pull_request":""}]' >"$r/holdings"
    for ((i = 1; i <= $1; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" >"$r/entries/$(printf '%06d' "$i")"
    done
    : >"$KOTO_STORE/calls"
    printf '%s %s' "$(seal)" "$(wc -l <"$KOTO_STORE/calls" | tr -d ' ')"
    cp "$KOTO_STORE/calls" "$T/th.calls"
}
FEW=$(th_calls 3)
MANY=$(th_calls 300)
case "$FEW" in "handoff-ready keyseal:"*) ok "the seal with the real holding reader is ready" ;; *) bad "the seal with the real holding reader is ready" "$FEW $(cat "$T/seal.err")" ;; esac
eq  "the same verdict and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq  "  ... reading no entry and never listing record/" "0 0" \
    "$(grep -c '^context get [^ ]* record/entries/' "$T/th.calls") $(grep -c '^context list [^ ]* --prefix record/$' "$T/th.calls")"
eq  "  ... and of the record, only Holdings is got, once" "record/holdings" \
    "$(sed -n 's|^context get coord \(record/[a-z-]*\)$|\1|p' "$T/th.calls" | grep -vx record/meta | tr '\n' ' ' | sed 's/ $//')"

printf '\nteardown-handoff: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
