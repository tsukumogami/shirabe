#!/usr/bin/env bash
# teardown-ask_test.sh -- the teardown pass that asks niwa one question
# (docs/designs/current/DESIGN-coordinator-teardown-question.md): `teardown-pass.sh
# run --cleanup` over a finished worker, through teardown-ask.sh, in a scratch
# workspace with a stand-in niwa, Claude Code and gh.
#
# Everything the run touches is under this test's own temporary directory: the
# workspace, the instance, home, the Claude home, the koto store and the
# archive root. The niwa stand-in logs every call and records a violation when
# it is called from, or told about, a path outside that directory; the suite
# fails if it records one.
#
# Covers:
#   - a removed answer: the pass prints done and exits 0; the stand-in's call
#     log shows exactly one cleanup call for the instance and no destroy; the
#     unit's archive exists once, its MANIFEST checks (`check` confirms it),
#     and the real `state-holding.sh --retire` takes the unit's row out of the
#     record; the stored answer says removed; nobody is asked anything;
#   - output the pass can't read (not JSON, an unknown schema, an unknown
#     answer word, a success document that says held, a refusal that says
#     removed, nothing at all): could-not-check, the instance and its job left
#     live, no removal, a non-zero exit, RESULT incomplete at ask;
#   - a held answer: the same, the held items kept in the stored answer;
#   - `cleanup-incomplete` whose instance record reads removed and whose only
#     failed record is the session record kept for a reap: read as removed,
#     the pass done, the row retired; with the instance record failed: not.
#   - a document niwa's question can't be read from (not an object, a unit that
#     isn't an object, checks that aren't an array, a check with no string name,
#     a `judgment` that isn't an array of strings naming all five families,
#     including one missing a family): could-not-check;
#   - a held answer's losses are only its held checks; checks and paths are
#     capped at 50 and 20;
#   - the forced ask (--discard-unpushed) never asks the removal question;
#   - a name that could be read as a flag is a usage error and niwa isn't run.
#
# Usage: bash skills/coordinate/scripts/teardown-ask_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P)

# The plugin tree: every script of the skill, with a stand-in reader for the
# sealed verdict, which prints whatever the case put in $VERDICT_FILE.
PLUGIN="$T/plugin/skills/coordinate/scripts"
mkdir -p "$PLUGIN" "$T/bin" "$T/ws/.niwa"
cp "$HERE"/*.sh "$HERE"/*.jq "$HERE"/*.tsv "$PLUGIN/"
cp -R "$HERE/testdata" "$PLUGIN/testdata"
# The shared libraries the record scripts source, where they look for them.
mkdir -p "$T/plugin/scripts"
cp -R "$HERE/../../../scripts/lib" "$T/plugin/scripts/lib"
cat >"$PLUGIN/teardown-handoff.sh" <<'EOF'
#!/usr/bin/env bash
cat "$VERDICT_FILE"
EOF
# The cost capture is not under test; it is a child the pass ignores.
printf '#!/usr/bin/env bash\nexit 0\n' >"$PLUGIN/unit-cost.sh"
: >"$T/ws/.niwa/workspace.toml"
: >"$T/ws/.niwa/instance.json"

export HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"
export STUB="$T/st" SCRATCH="$T" VERDICT_FILE="$T/verdict"
export TEARDOWN_CLAUDE_HOME="$HOME/.claude" TEARDOWN_KOTO_SESSIONS="$T/ksess" TEARDOWN_ARCHIVE_DIR="$T/archive" KOTO_REQUESTS="$T/requests"

# niwa: `list --json` prints $STUB/niwa.json; `cleanup` logs its call, checks it
# stays in the scratch root, and answers as $STUB/mode says. Anything else, and
# `destroy` in particular, is logged and fails.
cat >"$T/bin/niwa" <<'EOF'
#!/usr/bin/env bash
violate() { echo "$*" >>"$SCRATCH/violations"; }
case "$1" in
    list) cat "$STUB/niwa.json" ;;
    reap)
        # The removal question: logs its call and answers as $STUB/qmode says
        # (removable when no mode is set).
        echo "niwa $*" >>"$STUB/log"
        echo "niwa $*" >>"$STUB/reap.log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        J='["scan","hand","gate","session","liveness"]'
        doc() { jq -nc "{schema: \"niwa.verdicts/v1\", judgment: $J, units: [$1]}"; }
        U='{instance: "tsuku+w5", reached: true, removal_answer: "removed", checks: []}'
        case "$(cat "$STUB/qmode" 2>/dev/null || echo removed)" in
            removed) doc "$U" ;;
            held) doc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{check: "scan", answer: "held", paths: ["widgets/a.txt", "widgets/b.txt"]}, {check: "lock", answer: "could-not-check", paths: []}]}' ;;
            cnc) doc '{instance: "tsuku+w5", reached: true, removal_answer: "could-not-check", checks: [{check: "gate", answer: "could-not-check", paths: ["before_remove"]}]}' ;;
            sleep) sleep 6 ;;
            exit3) exit 3 ;;
            exit1) exit 1 ;;
            nonzero-doc) doc "$U"; exit 1 ;;
            garbage) echo 'not json at all' ;;
            unknown-schema) jq -nc "{schema: \"niwa.verdicts/v9\", judgment: $J, units: [$U]}" ;;
            other-instance) doc '{instance: "tsuku+other", reached: true, removal_answer: "removed", checks: []}' ;;
            not-reached) doc '{instance: "tsuku+w5", reached: false, removal_answer: "removed", checks: []}' ;;
            no-judgment) jq -nc "{schema: \"niwa.verdicts/v1\", units: [$U]}" ;;
            few-families) jq -nc "{schema: \"niwa.verdicts/v1\", judgment: [\"scan\",\"hand\",\"gate\"], units: [$U]}" ;;
            judgment-object) jq -nc "{schema: \"niwa.verdicts/v1\", judgment: {scan: [], hand: [], gate: [], session: [], liveness: []}, units: [$U]}" ;;
            judgment-not-strings) jq -nc "{schema: \"niwa.verdicts/v1\", judgment: [\"scan\",\"hand\",\"gate\",\"session\",3], units: [$U]}" ;;
            doc-array) echo '[]' ;;
            unit-not-object) jq -nc "{schema: \"niwa.verdicts/v1\", judgment: $J, units: [\"x\"]}" ;;
            checks-not-array) doc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: "scan"}' ;;
            check-no-name) doc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{answer: "held", paths: []}]}' ;;
            items) doc "$(jq -nc --arg s1 "$(printf '%s-6184-4a48-9e0a-%s' 4b3597d2 000000000001)" --arg s2 "$(printf '%s-6184-4a48-9e0a-%s' 4b3597d2 000000000002)" '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [
                {check: "repository", paths: ["tools/app"], evidence: "tools/app: stashes: stash@{0}", answer: "held", due: false},
                {check: "repository", paths: ["tools/app/new-file.txt"], evidence: "tools/app: untracked files: new-file.txt", answer: "held", due: false},
                {check: "scan", paths: ["tools/app"], evidence: "tools/app: 1 modified or staged file: tracked.txt", items: [{repo: "tools/app", kind: "dirty"}], answer: "held", due: false},
                {check: "scan", paths: ["tools/app"], evidence: "tools/app: 1 untracked file: new-file.txt", items: [{repo: "tools/app", kind: "untracked"}], answer: "held", due: false},
                {check: "scan", paths: ["tools/app"], evidence: "tools/app: branch unpushed-work: 2 commits not on any remote default branch", items: [{repo: "tools/app", kind: "local-only", branch: "unpushed-work"}], answer: "held", due: false},
                {check: "scan", paths: ["tools/app"], evidence: "tools/app: 1 stash entry", items: [{repo: "tools/app", kind: "stash"}], answer: "held", due: false},
                {check: "forge", paths: ["tools/lib"], evidence: "tools/lib: branch fix/x: its pull request merged", items: [{repo: "tools/lib", kind: "unlanded", branch: "fix/x"}], answer: "held", due: false},
                {check: "scan", paths: ["tools/app"], evidence: "tools/app: branch feat/z could not be checked", items: [{repo: "tools/app", kind: "unverified", branch: "feat/z"}], answer: "could-not-check", due: false},
                {check: "session", paths: [], evidence: "a session is running", sessions: [$s1, $s2], answer: "held", due: false},
                {check: "scan", paths: ["old"], evidence: "old: 1 modified or staged file: a (an older niwa: no items)", answer: "held", due: false}]}')" ;;
            many-items) doc "$(jq -nc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{check: "scan", answer: "held", paths: ["tools/app"], items: [range(60) | {repo: "tools/app\(.)", kind: "dirty"}]}]}')" ;;
            many-sessions) doc "$(jq -nc --arg p "$(printf '%s-6184-4a48-9e0a-' 4b3597d2)" '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{check: "session", answer: "held", paths: [], sessions: [range(25) | "\($p)0123456789\(. + 10)"]}]}')" ;;
            many) doc "$(jq -nc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [range(60) | {check: "c\(.)", answer: "held", paths: [range(30) | "p\(.)"]}]}')" ;;
            unknown-word) doc '{instance: "tsuku+w5", reached: true, removal_answer: "reap", checks: []}' ;;
            two-units) jq -nc "{schema: \"niwa.verdicts/v1\", judgment: $J, units: [$U, $U]}" ;;
            removed-with-check) doc '{instance: "tsuku+w5", reached: true, removal_answer: "removed", checks: [{check: "scan", answer: "held", paths: ["x"]}]}' ;;
            held-no-held-check) doc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{check: "lock", answer: "could-not-check", paths: []}]}' ;;
            bad-check-answer) doc '{instance: "tsuku+w5", reached: true, removal_answer: "held", checks: [{check: "scan", answer: "fine", paths: []}]}' ;;
            control) printf '%s\n' '{"schema":"niwa.verdicts/v1","judgment":["scan","hand","gate","session","liveness"],"units":[{"instance":"tsuku+w5","reached":true,"removal_answer":"held","checks":[{"check":"scan","answer":"held","paths":["a\u001b[31mred\rb\nc"]}]}]}' ;;
        esac ;;
    cleanup)
        echo "niwa $*" >>"$STUB/log"
        case "$PWD" in "$SCRATCH"/*) ;; *) violate "cwd $PWD" ;; esac
        shift
        name="" ws=""
        while [ $# -gt 0 ]; do
            case "$1" in
                --json) ;;
                --workspace) ws=$2; shift ;;
                *) name=$1 ;;
            esac
            shift
        done
        case "$ws" in "$SCRATCH"/*) ;; *) violate "workspace $ws" ;; esac
        [ "$name" = tsuku+w5 ] || violate "name $name"
        removed() { rm -rf "$IP"; echo '[]' >"$STUB/niwa.json"; echo '[]' >"$STUB/agents.json"; }
        case "$(cat "$STUB/mode")" in
            removed)
                removed
                echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"4b3597d2"},"records":[{"name":"agent-entry","outcome":"removed"},{"name":"instance","outcome":"removed"},{"name":"session-record","outcome":"removed"}],"removal_answer":"removed"}' ;;
            garbage) echo 'Error: tsuku+w5 could not be cleaned up' ;;
            unknown-schema) echo '{"schema":"niwa.other/v9","removal_answer":"removed"}' ;;
            unknown-word) echo '{"schema":"niwa.refusal/v1","reason":"unpushed-work","removal_answer":"maybe"}' ;;
            success-held) echo '{"schema":"niwa.cleanup/v1","records":[],"removal_answer":"held"}' ;;
            refusal-removed) echo '{"schema":"niwa.refusal/v1","reason":"unpushed-work","removal_answer":"removed"}'; exit 1 ;;
            success-bad-status) removed; echo '{"schema":"niwa.cleanup/v1","records":[],"removal_answer":"removed"}'; exit 3 ;;
            empty) exit 3 ;;
            held)
                echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"unpushed-work","detail":"1 repository holds work","losses":[{"repo":"widgets","kind":"unpushed","detail":"1 commit on feat/w5"}],"records":[],"removal_answer":"held"}'; exit 1 ;;
            partial-ok)
                rm -rf "$IP"; echo '[]' >"$STUB/niwa.json"; echo '[]' >"$STUB/agents.json"
                echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"cleanup-incomplete","detail":"the on-reap command failed","records":[{"name":"agent-entry","outcome":"removed"},{"name":"instance","outcome":"removed"},{"name":"session-record","outcome":"failed","reason":"kept for niwa reap"}],"removal_answer":"could-not-check"}'; exit 1 ;;
            partial-bad)
                echo '{"schema":"niwa.refusal/v1","command":"cleanup","reason":"cleanup-incomplete","detail":"removing the instance failed","records":[{"name":"agent-entry","outcome":"removed"},{"name":"instance","outcome":"failed","reason":"permission denied"},{"name":"session-record","outcome":"not-attempted"}],"removal_answer":"could-not-check"}'; exit 1 ;;
        esac ;;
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
# gh: the two reads the pass makes of the merged pull request and its handoff
# comment; anything else goes to the record tests' own stand-in.
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    "pr view 600 --repo acme/widgets --json state,mergeCommit")
        echo '{"state":"MERGED","mergeCommit":{"oid":"0123456789012345678901234567890123456789"}}' ;;
    "api repos/acme/widgets/issues/comments/1") echo '{"body":"handed off"}' ;;
    *) exec "$TESTDATA_GH" "$@" ;;
esac
EOF
export TESTDATA_GH="$HERE/testdata/gh"
chmod +x "$PLUGIN"/*.sh "$T/bin"/*
PATH="$T/bin:$PATH"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
KS=keyseal:7:0000000000000000000000000000000000000000000000000000000000000000
export IP="$T/inst/w5"
JID=4b3597d2
SID=$JID-6184-4a48
ENC=$(printf '%s' "$IP" | sed 's/[^A-Za-z0-9]/-/g')
TR="$HOME/.claude/projects/$ENC/$SID.jsonl"
W_RM=(--scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks)
hw() { RS_SESSION=$SR bash "$PLUGIN/state-holding.sh" "${W_RM[@]}" "$@"; }
rows() { session_state "$SR" | jq -r '.holdings | map(.worker) | join(" ")'; }

# setup <mode>: a fresh instance, finished job, transcript, both listings, the
# sealed verdict, the record with the unit's merged row, and an empty log.
setup() {
    rm -rf "$T/archive" "$T/ksess" "$T/requests" "$HOME/.claude" "$IP" "$STUB"
    mkdir -p "$STUB" "$IP" "$HOME/.claude/projects/$ENC" "$HOME/.claude/jobs/$JID" "$T/ksess"
    : >"$STUB/log"
    printf '%s\n' "$1" >"$STUB/mode"
    printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:00:30.000Z","message":{"id":"m1","usage":{"input_tokens":1,"output_tokens":7}}}\n' "$IP" >"$TR"
    printf '{"state":"done","createdAt":"2026-10-01T09:00:00.000Z","sessionId":"%s"}\n' "$SID" >"$HOME/.claude/jobs/$JID/state.json"
    jq -nc --arg p "$IP" '[{name: "tsuku+w5", path: $p}]' >"$STUB/niwa.json"
    jq -nc --arg p "$IP" --arg s "$SID" '[{id: "4b3597d2", cwd: $p, sessionId: $s, state: "done"}]' >"$STUB/agents.json"
    printf 'topic w5\ninstance tsuku+w5 %s\njob %s %s\ntranscript %s\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nkeyseal %s\n' \
        "$IP" "$JID" "$SID" "$TR" "$KS" >"$VERDICT_FILE"
    db_init
    rm -rf "$KOTO_STORE/context/$SR/coord"
    seed_session "$SR" "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding w5 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" '.holdings = [$a]')"
}
# pass [flags]: one pass, with stdin holding a typed confirmation niwa must
# not read. RC, OUT, LAST, ARCHD, RES.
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
# left_live <label>: nothing was removed, the unit is still whole.
left_live() {
    [ -d "$IP" ] && ok "$1: the instance directory is still there" || bad "$1: the instance directory is still there" "$IP"
    eq "$1: niwa still lists it" 1 "$(jq 'length' "$STUB/niwa.json")"
    eq "$1: Claude Code still lists the job" 1 "$(jq 'length' "$STUB/agents.json")"
    eq "$1: the row stays in the record" w5 "$(rows)"
    eq "$1: niwa was asked once" 1 "$(cleanup_calls)"
    grep -q '^claude rm\|^niwa destroy' "$STUB/log" && bad "$1: no rm and no destroy" "$(cat "$STUB/log")" || ok "$1: no rm and no destroy"
}

echo "== a removed answer =="
setup removed
pass
eq "the pass prints done and exits 0" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "niwa was called once with cleanup, for that instance, and never with destroy" "1 0" \
    "$(cleanup_calls) $(grep -c 'destroy' "$STUB/log")"
eq "  ... the call is cleanup --json at the scratch workspace, the name last" "niwa cleanup --json --workspace $T/ws tsuku+w5" "$(grep '^niwa cleanup ' "$STUB/log")"
eq "the unit has one archive directory" 1 "$(ls -d "$T/archive"/*w5-"$JID" | wc -l | tr -d ' ')"
[ -s "$ARCHD/MANIFEST" ] && [ -s "$ARCHD/MANIFEST.sha256" ] && ok "  ... with a MANIFEST and its digest" || bad "  ... with a MANIFEST and its digest" "$(ls "$ARCHD")"
case "$RES" in done*) ok "  ... and RESULT says done" ;; *) bad "  ... and RESULT says done" "$RES" ;; esac
(cd "$T/ws" && bash "$PLUGIN/teardown-pass.sh" check --session "$SR" --topic w5) >"$T/check.out" 2>&1
eq "  ... and its MANIFEST checks" 0 $?
[ ! -e "$IP" ] && ok "the instance is gone" || bad "the instance is gone" "$IP"
eq "the stored answer says removed" "removed tsuku+w5" "$(jq -r '"\(.answer) \(.instance)"' "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
eq "the row is in the record before the retire" w5 "$(rows)"
retire; rc=$?
eq "--retire takes the row out of the record" "0 []" "$rc [$(rows)]"
[ -z "$(cat "$T/violations" 2>/dev/null)" ] && ok "nothing was called outside the scratch root" || bad "nothing was called outside the scratch root" "$(cat "$T/violations")"
grep -q 'question\|surface\|person' <<<"$OUT" && bad "nobody is asked anything" "$OUT" || ok "nobody is asked anything"

echo "== output the pass can't read is could-not-check =="
for mode in garbage unknown-schema unknown-word success-held refusal-removed success-bad-status empty; do
    setup "$mode"
    pass
    case "$mode" in
        success-bad-status)
            # niwa removed it and then exited non-zero: the answer is still
            # could-not-check, since the pass can't tell what else failed; a
            # later pass asks again and finds the instance already gone.
            eq "$mode: the pass exits 5 at ask" "5" "$RC"
            case "$LAST" in *"incomplete at ask: could-not-check"*) ok "$mode: says could-not-check at ask" ;; *) bad "$mode: says could-not-check at ask" "$LAST" ;; esac
            continue ;;
    esac
    eq "$mode: the pass exits 5" 5 "$RC"
    case "$LAST" in *"incomplete at ask: could-not-check"*) ok "$mode: the last line says could-not-check at ask" ;; *) bad "$mode: the last line says could-not-check at ask" "$LAST" ;; esac
    case "$RES" in "incomplete at ask:"*) ok "$mode: RESULT says incomplete at ask" ;; *) bad "$mode: RESULT says incomplete at ask" "$RES" ;; esac
    eq "$mode: the stored answer is could-not-check" could-not-check "$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
    left_live "$mode"
done

echo "== a held answer =="
setup held
pass
eq "the pass exits 2" 2 "$RC"
case "$LAST" in *"incomplete at ask: held"*) ok "the last line says held at ask" ;; *) bad "the last line says held at ask" "$LAST" ;; esac
eq "the stored answer keeps the held item" "held 1 unpushed" \
    "$(jq -r '"\(.answer) \(.losses | length) \(.losses[0].kind)"' "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
left_live "held"

echo "== cleanup-incomplete =="
setup partial-ok
pass
eq "the instance gone and only the session record kept: the pass is done" "0 teardown-pass: done $ARCHD" "$RC $LAST"
eq "  ... the stored answer says removed" removed "$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
retire; rc=$?
eq "  ... and the row is retired" "0 []" "$rc [$(rows)]"
setup partial-bad
pass
eq "the instance record failed: the pass exits 5" 5 "$RC"
eq "  ... the stored answer says could-not-check" could-not-check "$(jq -r .answer "$KOTO_STORE/context/$SR/coord/teardown_answer.json")"
left_live "partial-bad"

echo "== the removal question comes first =="
setup removed
pass
eq "a removable answer: the pass is done" "0" "$RC"
eq "  ... the call log shows the question, then the cleanup" "reap cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... the question is reap --verdict-only --json, the name after --" "niwa reap --verdict-only --json -- tsuku+w5" "$(grep '^niwa reap ' "$STUB/log")"

# asked <mode> <label>: a question answered as <mode> keeps the unit and never cleans up.
asked() {
    setup removed
    printf '%s\n' "$1" >"$STUB/qmode"
    pass
}
no_cleanup() {
    eq "$1: niwa cleanup was never called" 0 "$(cleanup_calls)"
    eq "$1: the question was asked once" 1 "$(grep -c '^niwa reap ' "$STUB/log")"
    [ -d "$IP" ] && ok "$1: the instance directory is still there" || bad "$1: the instance directory is still there" "$IP"
    eq "$1: the row stays in the record" w5 "$(rows)"
}
STORED="$KOTO_STORE/context/$SR/coord/teardown_answer.json"

echo "== a held question answer =="
asked held
eq "the pass exits 2" 2 "$RC"
case "$LAST" in *"incomplete at ask: held"*) ok "the last line says held at ask" ;; *) bad "the last line says held at ask" "$LAST" ;; esac
eq "the stored answer is held, with niwa's checks as given" \
    'held [{"check":"scan","answer":"held","evidence":"","paths":["widgets/a.txt","widgets/b.txt"],"items":[],"sessions":[]},{"check":"lock","answer":"could-not-check","evidence":"","paths":[],"items":[],"sessions":[]}]' \
    "$(jq -c '"\(.answer) \(.checks | tojson)"' -r "$STORED")"
eq "  ... only the held check is a loss, not the could-not-check one" "1 2" "$(jq -r '"\(.losses | length) \(.checks | length)"' "$STORED")"
no_cleanup "held"
# the ask on its own prints each check's name, answer and paths
(cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 </dev/null >"$T/ask.out" 2>&1)
eq "teardown-ask.sh exits 10 on held" 10 $?
grep -q 'check scan: held: widgets/a.txt, widgets/b.txt' "$T/ask.out" && grep -q 'check lock: could-not-check:' "$T/ask.out" \
    && ok "  ... and prints each check's name, answer and paths" || bad "  ... and prints each check's name, answer and paths" "$(cat "$T/ask.out")"
eq "  ... its last line says held" "teardown-ask: held:" "$(tail -n 1 "$T/ask.out" | cut -c1-19)"

asked many
eq "a long answer: the stored checks are the first 50, each with the first 20 paths" "50 20 c49" "$(jq -r '"\(.checks | length) \(.checks[0].paths | length) \(.checks[-1].check)"' "$STORED")"
eq "a long answer: a truncated item with no repo keeps the unit's list from looking complete" "truncated  1" "$(jq -r '[.losses[] | select(.kind == "truncated")] | "\(.[0].kind) \(.[0].repo) \(length)"' "$STORED")"
(cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 </dev/null >"$T/ask.out" 2>&1)
eq "  ... and 50 check lines are printed" 50 "$(grep -c '^teardown-ask:   check ' "$T/ask.out")"

# The shape of the `items` stub is that of a real `niwa reap --verdict-only
# --json` document (niwa.verdicts/v1) from a niwa that gives scan and forge
# checks structured `items` ({repo, kind, branch?}, the repo relative to the
# instance as group/repo) and session checks `sessions`; a `repository` check
# carries neither, and neither does a check from an older niwa.
asked items
eq "the held checks become items from their structured fields, never from evidence text" \
    "|repository||;|repository||;tools/app|dirty||;tools/app|untracked||;tools/app|local-only|unpushed-work|;tools/app|stash||;tools/lib|unlanded|fix/x|;|session||$(printf '%s-6184-4a48-9e0a-%s' 4b3597d2 000000000001);|session||$(printf '%s-6184-4a48-9e0a-%s' 4b3597d2 000000000002);|scan||" \
    "$(jq -r '[.losses[] | "\(.repo)|\(.kind)|\(.branch // "")|\(.session // "")"] | join(";")' "$STORED")"
eq "  ... the could-not-check check is no item" 10 "$(jq '.losses | length' "$STORED")"

asked many-items
eq "more than 50 items in a check: the 50 kept and a truncated item" "51 1" "$(jq -r '"\(.losses | length) \([.losses[] | select(.kind == "truncated")] | length)"' "$STORED")"
asked many-sessions
eq "more than 20 sessions in a check: the 20 kept and a truncated item" "21 1" "$(jq -r '"\(.losses | length) \([.losses[] | select(.kind == "truncated")] | length)"' "$STORED")"
asked items
eq "an answer within every cap names no truncated item" 0 "$(jq -r '[.losses[] | select(.kind == "truncated")] | length' "$STORED")"

echo "== a could-not-check question answer =="
asked cnc
eq "the pass exits 5" 5 "$RC"
case "$LAST" in *"incomplete at ask: could-not-check"*) ok "the last line says could-not-check at ask" ;; *) bad "the last line says could-not-check at ask" "$LAST" ;; esac
eq "the stored answer keeps the check" "could-not-check gate" "$(jq -r '"\(.answer) \(.checks[0].check)"' "$STORED")"
no_cleanup "could-not-check"
(cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 </dev/null >"$T/ask.out" 2>&1)
eq "teardown-ask.sh exits 11 on could-not-check" 11 $?
grep -q 'check gate: could-not-check: before_remove' "$T/ask.out" && ok "  ... and prints the check" || bad "  ... and prints the check" "$(cat "$T/ask.out")"

echo "== a question niwa can't answer keeps the unit =="
for mode in sleep exit3 exit1 nonzero-doc garbage unknown-schema other-instance not-reached no-judgment few-families judgment-object judgment-not-strings doc-array unit-not-object checks-not-array check-no-name \
    unknown-word two-units removed-with-check held-no-held-check bad-check-answer; do
    setup removed
    printf '%s\n' "$mode" >"$STUB/qmode"
    OUT=$(printf 'tsuku+w5\n' | (cd "$T/ws" && TEARDOWN_ASK_SECS=2 bash "$PLUGIN/teardown-pass.sh" run --cleanup --session "$SR" --keyseal "$KS" 2>"$STUB/err"))
    RC=$?
    eq "$mode: the pass exits 5" 5 "$RC"
    eq "$mode: the stored answer is could-not-check" could-not-check "$(jq -r .answer "$STORED")"
    case "$mode" in
        sleep | exit3 | exit1) want="printed nothing" ;;
        nonzero-doc) want="exited 1" ;;
        garbage | doc-array) want="no JSON object" ;;
        unknown-schema) want="a schema this pass does not read" ;;
        other-instance) want="another instance" ;;
        not-reached) want="did not reach" ;;
        no-judgment | few-families | judgment-object | judgment-not-strings) want="names no judgment" ;;
        unit-not-object) want="a unit this pass does not read" ;;
        checks-not-array) want="checks this pass does not read" ;;
        check-no-name | bad-check-answer) want="a check this pass does not read" ;;
        unknown-word) want="an answer word this pass does not read" ;;
        two-units) want="exactly one unit" ;;
        removed-with-check) want="removed beside named checks" ;;
        held-no-held-check) want="names no held check" ;;
        *) want="UNSET" ;;
    esac
    case "$(jq -r .why "$STORED")" in *"$want"*) ok "$mode: rejected for the right reason ($want)" ;; *) bad "$mode: rejected for the right reason ($want)" "$(jq -r .why "$STORED")" ;; esac
    no_cleanup "$mode"
done
# no niwa on PATH: the helper is run with a PATH that has no niwa.
setup removed
mkdir -p "$T/nobin"
for tool in jq bash sed awk tr cut grep cat date mktemp rm mkdir sleep head tail sort uniq dirname basename sha256sum shasum koto git; do
    p=$(command -v "$tool" 2>/dev/null) && ln -sf "$p" "$T/nobin/$tool"
done
(cd "$T/ws" && PATH="$T/nobin:/usr/bin:/bin" NIWA=niwa-not-here bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 </dev/null >"$T/ask.out" 2>&1)
eq "no niwa: teardown-ask.sh exits 11" 11 $?
eq "  ... and nothing was called" 0 "$(grep -c '^niwa ' "$STUB/log")"
eq "  ... the stored answer is could-not-check" could-not-check "$(jq -r .answer "$STORED")"

echo "== the forced ask doesn't ask the question =="
setup removed
jq -nc --arg p "$IP" '[{name: "tsuku+w5", path: $p, dispatch_id: "disp1"}]' >"$STUB/niwa.json"
jq -nc '{instance: "tsuku+w5", accounted: [], bundles: []}' >"$T/judgment.json"
koto context add "$SR" coord/teardown_judgment.json --from-file "$T/judgment.json" >/dev/null 2>&1
mkdir -p "$T/archive/forced"
printf '#!/usr/bin/env bash\necho '"'"'{"worker":"w5"}'"'"'\n' >"$T/row-read.sh"
(cd "$T/ws" && DC_RECORD_HOLDING="$T/row-read.sh" bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 --discard-unpushed --dispatch disp1 --path "$IP" --topic w5 --archive "$T/archive/forced" </dev/null >"$T/ask.out" 2>&1)
FRC=$?
eq "the forced ask reaches niwa cleanup and exits 0" "0 1" "$FRC $(cleanup_calls)"
[ "$FRC" = 0 ] || cat "$T/ask.out" >&2
eq "  ... and the reap question was never asked" 0 "$(grep -c '^niwa reap ' "$STUB/log")"
[ ! -s "$STUB/reap.log" ] && ok "  ... the stand-in's reap log is empty" || bad "  ... the stand-in's reap log is empty" "$(cat "$STUB/reap.log")"

echo "== the cleanup stays a second guard =="
setup held
pass
eq "a removable question answer and a cleanup refusal: the pass exits 2" 2 "$RC"
eq "  ... the question and the cleanup were both asked" "reap cleanup" "$(awk '{print $2}' "$STUB/log" | tr '\n' ' ' | sed 's/ $//')"
left_live "second guard"

echo "== niwa's words are data =="
setup removed
printf 'unknown-word\n' >"$STUB/qmode"
pass
eq "an unknown answer word: kept" 5 "$RC"
asked control
eq "control characters in an item: the unit is kept" 2 "$RC"
(cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance tsuku+w5 </dev/null >"$T/ask.out" 2>&1)
eq "  ... held, exit 10" 10 $?
if LC_ALL=C grep -q '[[:cntrl:]]' "$T/ask.out"; then bad "  ... no control character reaches the output" "$(od -c "$T/ask.out" | head -5)"; else ok "  ... no control character reaches the output"; fi
if jq -r '.checks[].paths[]' "$STORED" | LC_ALL=C grep -q '[[:cntrl:]]'; then bad "  ... none is stored either" "$(cat "$STORED")"; else ok "  ... none is stored either"; fi
eq "  ... the item text is otherwise kept" "a[31mredbc" "$(jq -r '.checks[0].paths[0]' "$STORED")"

echo "== a name read as a flag =="
setup removed
(cd "$T/ws" && bash "$PLUGIN/teardown-ask.sh" --session "$SR" --instance --force </dev/null >"$T/ask.out" 2>&1)
eq "teardown-ask.sh refuses it as usage" 64 $?
eq "  ... and niwa isn't run" 0 "$(cleanup_calls)"

[ -z "$(cat "$T/violations" 2>/dev/null)" ] && ok "no case called anything outside the scratch root" || bad "no case called anything outside the scratch root" "$(cat "$T/violations")"
done_tests teardown-ask_test
