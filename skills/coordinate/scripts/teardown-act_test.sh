#!/usr/bin/env bash
# teardown-act_test.sh -- a held answer from niwa leads to one round of acts and
# one more ask (docs/designs/current/DESIGN-coordinator-teardown-question.md,
# Decision 3): `teardown-pass.sh run --cleanup` over a finished worker, through
# teardown-ask.sh and teardown-act.sh, in a scratch workspace with stand-ins
# for niwa, git's push, Claude Code and gh.
#
# Everything the run touches is under this test's own temporary directory. The
# niwa stand-in logs every call and records a violation when it is called from,
# or told about, a path outside that directory; the suite fails if it records
# one. The git stand-in runs the real git for everything but a push, which it
# logs, with the settings it was given, and answers itself.
#
# Covers:
#   - a held branch whose pull request merged is released with `niwa release
#     add`, and niwa is asked once more: removed, the pass done, the row
#     retired;
#   - a held unpushed commit with no merged pull request is pushed to the URL
#     the unit's row recorded, passed explicitly, through the hardened
#     invocation, and niwa is asked once more;
#   - uncommitted work is committed first, adding only tracked files and the
#     files the record lists, then pushed; a path that looks like a secret
#     refuses the commit and the unit stays held with one ask;
#   - a held answer naming the unit's own live session runs `niwa stop`; a
#     session that isn't the unit's gets no act;
#   - a second held answer ends the act: the items named, two asks and never
#     three (exit 4, kept: the stand-in's pull request carries no head; the
#     accounting and the forced ask are teardown-defect_test.sh's);
#   - every act is a `Teardown held:` entry on the record;
#   - a unit whose dispatch id niwa's listing doesn't carry gets no act and one
#     ask.
#
# Usage: bash skills/coordinate/scripts/teardown-act_test.sh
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
        [ -e "$STUB/act-fails" ] && exit 1
        touch "$STUB/acted" ;;
    reap)
        # The removal question: removable, logged apart from the cleanup calls.
        echo "niwa reap $*" >>"$STUB/reap.log"
        for last; do :; done
        # unreached-after: niwa runs out of time on the question after the acts.
        if [ -e "$STUB/unreached-after" ] && [ -e "$STUB/acted" ]; then
            jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: false, out_of_time: "gate", checks: []}]}'
            exit 0
        fi
        jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: ["scan", "hand", "gate", "session", "liveness"], units: [{instance: $n, reached: true, removal_answer: "removed", checks: []}]}' ;;
    cleanup)
        echo "niwa $*" >>"$STUB/log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        if [ ! -e "$STUB/acted" ] || [ -e "$STUB/sticky" ]; then
            jq -nc --slurpfile l "$STUB/loss" '{schema: "niwa.refusal/v1", command: "cleanup", reason: "unpushed-work", detail: "held", losses: $l, records: [], removal_answer: "held"}'
            exit 1
        fi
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
    "pr view 600 --repo acme/widgets --json state,mergeCommit")
        echo '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"}}' ;;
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
# A git subcommand a case names in $STUB/git-fails fails, as on a host where
# it can't run; $STUB/git-short makes hash-object --stdin-paths give one hash
# however many paths it is handed.
if [ -s "$STUB/git-fails" ]; then
    case " $* " in *" $(cat "$STUB/git-fails") "*)
        echo "git $* [failed]" >>"$STUB/gitlog"; echo "fatal: cannot run" >&2; exit 128 ;;
    esac
fi
if [ -e "$STUB/git-short" ]; then
    case " $* " in *" hash-object "*" --stdin-paths "*)
        echo "git $* [short]" >>"$STUB/gitlog"; "$REAL_GIT" "$@" | head -n 1; exit 0 ;;
    esac
fi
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

echo "== a held branch whose pull request merged is released =="
setup acme/widgets "$LOSS_COMMITS"
clone widgets
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "niwa was asked twice, with one release between" "2 1" "$(cleanup_calls) $(count_log '^niwa release ')"
eq "  ... the release is the fixed form, with the merged pull request" "niwa release add tsuku+w5 --repo widgets --branch feat/w5 --pr 600" "$(grep '^niwa release ' "$STUB/log")"
eq "  ... in order: ask, release, ask" "cleanup release cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
eq "no push ran" 0 "$(grep -c ' push ' "$STUB/gitlog")"
case "$(entries)" in *"released feat/w5 of widgets"*"merged pull request acme/widgets#600"*) ok "the release is a Teardown held entry" ;; *) bad "the release is a Teardown held entry" "$(entries)" ;; esac
retire; eq "  ... and --retire takes the row out" "0 []" "$? [$(rows)]"

echo "== a held unpushed commit with no merged pull request is pushed =="
setup acme/gadgets '{"repo":"gadgets","kind":"unpushed","detail":"1 commit on feat/w5"}'
clone gadgets
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "niwa was asked twice, with no release" "2 0" "$(cleanup_calls) $(count_log '^niwa release ')"
P=$(grep ' push ' "$STUB/gitlog")
eq "one push ran" 1 "$(printf '%s\n' "$P" | grep -c .)"
case "$P" in *"push --no-verify https://github.com/acme/gadgets.git refs/heads/feat/w5:refs/heads/feat/w5"*) ok "  ... to the URL the unit's row recorded, with the branch spelled out" ;; *) bad "  ... to the URL the unit's row recorded" "$P" ;; esac
case "$P" in *"example.invalid"*) bad "  ... never the clone's configured remote" "$P" ;; *) ok "  ... never the clone's configured remote" ;; esac
for s in "core.hooksPath=/dev/null" "core.fsmonitor=" "protocol.allow=never" "protocol.https.allow=always" "url.https://github.com/acme/gadgets.git.insteadOf=https://github.com/acme/gadgets.git" "url.https://github.com/acme/gadgets.git.pushInsteadOf=https://github.com/acme/gadgets.git" "GIT_ALLOW_PROTOCOL=https"; do
    case "$P" in *"$s"*) ok "  ... with $s" ;; *) bad "  ... with $s" "$P" ;; esac
done
case "$(entries)" in *"pushed feat/w5 of gadgets to https://github.com/acme/gadgets.git"*) ok "the push is a Teardown held entry" ;; *) bad "the push is a Teardown held entry" "$(entries)" ;; esac

echo "== uncommitted work is committed first, then pushed =="
setup acme/gadgets '{"repo":"gadgets","kind":"dirty","detail":"3 files on feat/w5"}'
clone gadgets
printf 'two\n' >"$IP/gadgets/a.txt"            # tracked, changed
printf 'listed\n' >"$IP/gadgets/notes.txt"     # untracked, listed by the record
printf 'stray\n' >"$IP/gadgets/scratch.txt"    # untracked, not listed
printf 'gadgets/notes.txt\n' | koto context add "$SR" coord/unit_files/w5 >/dev/null
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "niwa was asked twice" 2 "$(cleanup_calls)"
# The instance is gone after removal; what the commit held is read from the
# push's own repository, and how git ran from the call log.
UI=$(grep ' update-index ' "$STUB/gitlog")
case "$UI" in *"core.hooksPath=/dev/null"*"core.fsmonitor="*|*"core.fsmonitor="*"core.hooksPath=/dev/null"*) ok "the commit ran through the hardened invocation" ;; *) bad "the commit ran through the hardened invocation" "$UI" ;; esac
case "$UI" in *",a.txt"*) ok "the tracked change went in" ;; *) bad "the tracked change went in" "$UI" ;; esac
case "$UI" in *",notes.txt"*) ok "the listed untracked file went in" ;; *) bad "the listed untracked file went in" "$UI" ;; esac
eq "the pushed tree holds the tracked files and the listed one, and not the unlisted one" "a.txt b.txt notes.txt" "$(tr '\n' ' ' <"$STUB/pushed-tree" | sed 's/ $//')"
eq "the pushed branch is the teardown's commit on top of the worker's" "2" "$(grep -c . "$STUB/pushed-log")"
eq "no add, commit, status or ls-files -m ran, which would run the clone's own filters" "0" "$(grep -c ' add \| commit \|ls-files -m\| status ' "$STUB/gitlog")"
eq "the commit came before the push" "commit-tree push" "$(grep -o ' commit-tree \| push ' "$STUB/gitlog" | tr -d ' ' | tr '\n' ' ' | sed 's/ $//')"
[ ! -e "$T/hook-ran" ] && ok "the clone's own hook never ran" || bad "the clone's own hook never ran" ""
[ ! -e "$T/filter-ran" ] && ok "the clone's own clean filter never ran" || bad "the clone's own clean filter never ran" ""
[ ! -e "$T/ssh-ran" ] && ok "the clone's own ssh command never ran" || bad "the clone's own ssh command never ran" ""
PG=$(grep ' push ' "$STUB/gitlog")
case "$PG" in *"--git-dir="*) ok "the push is made from a repository of the pass's own" ;; *) bad "the push is made from a repository of the pass's own" "$PG" ;; esac
case "$PG" in *"$IP"*) bad "the push never names the clone" "$PG" ;; *) ok "the push never names the clone" ;; esac
case "$PG" in *"http.proxy"*|*"evil.invalid"*) bad "the clone's own settings are not passed" "$PG" ;; *) ok "the clone's own settings are not passed" ;; esac
case "$(entries)" in *"committed 2 path(s) of gadgets on feat/w5"*"pushed feat/w5 of gadgets"*) ok "the commit and the push are Teardown held entries" ;; *) bad "the commit and the push are Teardown held entries" "$(entries)" ;; esac

echo "== a change check that can't run stops the pass, and nothing is removed =="
for how in hash-object ls-files diff-index short; do
    setup acme/gadgets '{"repo":"gadgets","kind":"dirty","detail":"1 file on feat/w5"}'
    clone gadgets
    printf 'two\n' >"$IP/gadgets/a.txt"
    if [ "$how" = short ]; then touch "$STUB/git-short"; else printf '%s' "$how" >"$STUB/git-fails"; fi
    # Each case is a first pass that couldn't check (the count is per unit).
    printf '{"count":0}\n' | koto context add "$SR" coord/teardown_unchecked/tsuku_w5.json >/dev/null
    pass
    rm -f "$STUB/git-fails" "$STUB/git-short"
    eq "$how: the pass exits 5, could not check, asked again later" 5 "$RC"
    case "$LAST" in *"could not check"*) ok "$how: the last line says it could not check" ;; *) bad "$how: the last line says it could not check" "$LAST" ;; esac
    eq "$how: no commit and no push ran, and niwa was asked once" "0 0 1" "$(grep -c ' commit-tree ' "$STUB/gitlog") $(grep -c ' push ' "$STUB/gitlog") $(cleanup_calls)"
    eq "$how: no forced ask and no destroy" "0 0" "$(count_log 'discard-unpushed') $(count_log '^niwa destroy')"
    eq "$how: nothing was committed in the clone" 1 "$("$REAL_GIT" -C "$IP/gadgets" rev-list --count HEAD)"
    eq "$how: the change is still in the worktree" two "$(cat "$IP/gadgets/a.txt")"
    case "$(entries)" in *"could not check"*) ok "$how: a Teardown held entry says it could not check" ;; *) bad "$how: a Teardown held entry says it could not check" "$(entries)" ;; esac
    left_held "$how"
done

echo "== a path that looks like a secret refuses the commit =="
for secret in .env server.pem api_key.txt credentials.json; do
    setup acme/gadgets '{"repo":"gadgets","kind":"dirty","detail":"1 file on feat/w5"}'
    clone gadgets
    printf 'x\n' >"$IP/gadgets/a.txt"
    printf 's\n' >"$IP/gadgets/$secret"
    printf 'gadgets/%s\n' "$secret" | koto context add "$SR" coord/unit_files/w5 >/dev/null
    pass
    eq "$secret: the pass exits 2 with the unit held" 2 "$RC"
    eq "$secret: no commit and no push ran, and niwa was asked once" "0 0 1" "$(grep -c ' commit-tree ' "$STUB/gitlog") $(grep -c ' push ' "$STUB/gitlog") $(cleanup_calls)"
    eq "$secret: nothing was committed in the clone" 1 "$("$REAL_GIT" -C "$IP/gadgets" rev-list --count HEAD)"
    case "$(entries)" in *"secret"*) ok "$secret: the refusal is a Teardown held entry" ;; *) bad "$secret: the refusal is a Teardown held entry" "$(entries)" ;; esac
    left_held "$secret"
done

echo "== a held answer naming the unit's own live session runs niwa stop =="
setup acme/widgets '{"repo":"widgets","kind":"session","session":"tsuku+w5"}'
clone widgets
pass
eq "the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "  ... niwa was asked twice with one stop between" "2 1" "$(cleanup_calls) $(count_log '^niwa stop ')"
eq "  ... the stop is on the instance" "niwa stop tsuku+w5" "$(grep '^niwa stop ' "$STUB/log")"
eq "  ... in order: ask, stop, ask" "cleanup stop cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
setup acme/widgets '{"repo":"widgets","kind":"session","session":"someone-elses-session"}'
clone widgets
pass
eq "a session that isn't the unit's: exit 2, no stop, one ask" "2 0 1" "$RC $(count_log '^niwa stop ') $(cleanup_calls)"
left_held "a foreign session"

echo "== a second held answer ends the act =="
setup acme/widgets "$LOSS_COMMITS"
clone widgets
touch "$STUB/sticky"
pass
eq "the pass exits 4: kept, the item has no reason to be discarded (the stand-in's pull request has no head to compare)" 4 "$RC"
case "$LAST" in *"kept at ask: held"*"not discarded; unaccounted"*) ok "the last line says held and kept after the acts" ;; *) bad "the last line says held and kept after the acts" "$LAST" ;; esac
eq "niwa was asked twice and never a third time, after one release" "2 1" "$(cleanup_calls) $(count_log '^niwa release ')"
eq "the stored answer is the second one, with the item" "held 1 unpushed" "$(jq -r '"\(.answer) \(.losses | length) \(.losses[0].kind)"' "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
eq "two held entries and the release, all on the record" 3 "$(entries | grep -c .)"
case "$(entries)" in *"again after the acts"*) ok "the second held answer is recorded as again after the acts" ;; *) bad "the second held answer is recorded as again after the acts" "$(entries)" ;; esac
left_held "held again"
# The pass run again finishes: acts once more and asks once more, still held.
rm -f "$STUB/sticky" "$STUB/acted"
pass
eq "run again with the archive reused, the unit is removed" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "  ... one archive" 1 "$(ls -d "$T/archive"/*w5-"$JID" | wc -l | tr -d ' ')"

echo "== held, then not reached after the acts: no second cleanup and no forced one =="
setup acme/widgets "$LOSS_COMMITS"
clone widgets
touch "$STUB/sticky" "$STUB/unreached-after"
pass
eq "the pass exits 5 after one release" "5 1" "$RC $(count_log '^niwa release ')"
case "$LAST" in *"not checked yet"*"gate ran out of time"*) ok "  ... the last line says it isn't checked yet" ;; *) bad "  ... the last line says it isn't checked yet" "$LAST" ;; esac
eq "  ... only the first ask ran a cleanup, and nothing was forced" "1 0" "$(cleanup_calls) $(count_log 'discard-unpushed')"
[ -d "$IP" ] && ok "  ... and the instance is still there" || bad "  ... and the instance is still there" "$IP"

echo "== a pass stopped between the act and the second ask finishes when run again =="
# The act was done and the second ask never made: the next pass's first ask
# already says removed, so nothing is acted on again and niwa is asked once.
setup acme/widgets "$LOSS_COMMITS"
clone widgets
touch "$STUB/acted"
pass
eq "the pass is done with one ask, no release and no push" "0 1 0 0" "$RC $(cleanup_calls) $(count_log '^niwa release ') $(grep -c ' push ' "$STUB/gitlog")"

echo "== a commits item and an uncommitted item for one branch: the committed head is pushed =="
setup acme/gadgets '{"repo":"gadgets","kind":"unpushed","detail":"1 commit on feat/w5"}'
jq -nc '{repo:"gadgets",kind:"dirty",detail:"1 file on feat/w5"}' >>"$STUB/loss"
clone gadgets
printf 'three\n' >"$IP/gadgets/a.txt"
pass
eq "the pass is done" "0" "$RC"
eq "  ... the last push holds the teardown's commit" "2" "$(grep -c . "$STUB/pushed-log")"

echo "== an act that fails ends the pass without a second ask =="
setup acme/widgets "$LOSS_COMMITS"
clone widgets
touch "$STUB/act-fails"
pass
eq "exit 2, one ask, one release attempted" "2 1 1" "$RC $(cleanup_calls) $(count_log '^niwa release ')"
left_held "a failed release"

echo "== a lineage that doesn't match gets no act =="
setup acme/widgets "$LOSS_COMMITS" d-other
clone widgets
pass
eq "exit 2 with one ask and no act" "2 1 0 0" "$RC $(cleanup_calls) $(count_log '^niwa release ') $(grep -c ' push ' "$STUB/gitlog")"
case "$LAST" in *"incomplete at ask: held"*"no act: "*) ok "the last line says held and no act" ;; *) bad "the last line says held and no act" "$LAST" ;; esac
case "$(entries)" in *"no act on tsuku+w5"*"dispatch id"*) ok "the refusal is a Teardown held entry" ;; *) bad "the refusal is a Teardown held entry" "$(entries)" ;; esac
left_held "lineage"
setup acme/widgets "$LOSS_COMMITS"
clone widgets
rm -f "$STUB/row.json"
pass
eq "no row for the unit in the record: exit 2, one ask, no act" "2 1 0" "$RC $(cleanup_calls) $(count_log '^niwa release ')"
setup acme/widgets "$LOSS_COMMITS"
clone widgets
sed -i.bak 's/^dispatch .*/dispatch -/' "$VERDICT_FILE"
pass
eq "a verdict with no dispatch id: exit 2, one ask, no act" "2 1 0" "$RC $(cleanup_calls) $(count_log '^niwa release ')"

[ -z "$(cat "$T/violations" 2>/dev/null)" ] && ok "no case called anything outside the scratch root" || bad "no case called anything outside the scratch root" "$(cat "$T/violations")"
done_tests teardown-act_test
