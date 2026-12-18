#!/usr/bin/env bash
# teardown-rerun_test.sh -- a `teardown-pass.sh run --cleanup` stopped after
# its archive was taken and before niwa answered finishes when it is run again,
# on the same UTC day or a later one
# (docs/designs/current/DESIGN-coordinator-teardown-question.md).
#
# One scratch workspace with a stand-in niwa, Claude Code and gh. The niwa
# stand-in fails the ask for a unit that has an `ask-fails` file, and a stand-in
# `date` moves the UTC day the pass reads.
#
# Covers:
#   - the archive is <topic>-<job id>, no date in its name; its README says
#     the day it was first taken and the job id;
#   - a pass stopped at the ask, run again a day later, reuses the directory:
#     one archive, the one niwa answer that removed the instance, the row
#     retired, the README's first-taken day unchanged;
#   - a transcript that grew since the MANIFEST is copied again and the MANIFEST
#     and MANIFEST.sha256 are rewritten so the archive still checks;
#   - a directory that fails its check (a file at the wrong size, or a
#     MANIFEST.sha256 mismatch) is moved to <name>.partial-<n> with nothing
#     deleted, and a fresh archive is built;
#   - a symbolic link is recorded in the MANIFEST as a link and its target is
#     never read;
#   - an archive an older pass named with the date in front is reused for the
#     same topic and job id, not taken again.
#
# Usage: bash skills/coordinate/scripts/teardown-rerun_test.sh
# Exit codes: 0 all pass; 1 a failure. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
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
: >"$T/ws/.niwa/workspace.toml"
: >"$T/ws/.niwa/instance.json"

export HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/config"
mkdir -p "$HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME"
export STUB="$T/st" SCRATCH="$T" VERDICT_FILE="$T/verdict"
export TEARDOWN_CLAUDE_HOME="$HOME/.claude" TEARDOWN_KOTO_SESSIONS="$T/ksess" TEARDOWN_ARCHIVE_DIR="$T/archive" KOTO_REQUESTS="$T/requests"

# niwa: `cleanup` logs its call. A unit with $STUB/ask-fails-<name> gets a
# failed ask (output that is no document, exit 1); any other removes its
# instance and its job row and answers removed.
cat >"$T/bin/niwa" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    list) cat "$STUB/niwa.json" ;;
    reap)
        # The removal question: removable, logged apart from the cleanup calls.
        echo "niwa reap $*" >>"$STUB/reap.log"
        for last; do :; done
        jq -nc --arg n "$last" '{schema: "niwa.verdicts/v1", judgment: {scan: [], hand: [], gate: [], session: [], liveness: []}, units: [{instance: $n, reached: true, removal_answer: "removed", checks: []}]}' ;;
    cleanup)
        echo "niwa $*" >>"$STUB/log"
        name="${*: -1}"
        w=${name#tsuku+}
        if [ -f "$STUB/ask-fails-$w" ]; then echo "niwa: the cleanup was interrupted" >&2; exit 1; fi
        rm -rf "$SCRATCH/inst/$w"
        jq -c --arg n "$name" 'map(select(.name != $n))' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
        jq -c --arg p "$SCRATCH/inst/$w" 'map(select(.cwd != $p))' "$STUB/agents.json" >"$STUB/agents.tmp" && mv "$STUB/agents.tmp" "$STUB/agents.json"
        echo '{"schema":"niwa.cleanup/v1","session":{"short_id":"x"},"records":[{"name":"instance","outcome":"removed"}],"removal_answer":"removed"}' ;;
    *) echo "niwa $*" >>"$STUB/log"; exit 97 ;;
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
# date: the real one, with the day of a `+%Y-%m-%d...` format replaced by
# $FAKE_DAY when it is set, so a rerun can happen on a later UTC day.
REAL_DATE=$(command -v date)
cat >"$T/bin/date" <<EOF
#!/usr/bin/env bash
out=\$("$REAL_DATE" "\$@") || exit \$?
if [ -n "\${FAKE_DAY:-}" ]; then
    case "\$*" in *+%Y-%m-%d*) out=\$(printf '%s' "\$out" | sed "s/^[0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}/\$FAKE_DAY/") ;; esac
fi
printf '%s\n' "\$out"
EOF
export TESTDATA_GH="$HERE/testdata/gh"
chmod +x "$PLUGIN"/*.sh "$T/bin"/*
PATH="$T/bin:$PATH"

SR=coordinate-roadmap-plugin-system-20260926T070000Z
KS=keyseal:7:0000000000000000000000000000000000000000000000000000000000000000
W_RM=(--scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks)
hw() { RS_SESSION=$SR bash "$PLUGIN/state-holding.sh" "${W_RM[@]}" "$@"; }
rows() { session_state "$SR" | jq -r '.holdings | map(.worker) | join(" ")'; }
cleanup_calls() { grep -c "^niwa cleanup .* $1\$" "$STUB/log"; }

# unit <topic> <job id>: one finished worker's instance, job, transcript,
# verdict file ($T/v-<topic>) and the two listings' rows. Its transcript's
# path is kept in TR_<topic>.
unit() {
    local w=$1 jid=$2 ip="$T/inst/$1" sid enc tr
    sid=$jid-6184-4a48
    enc=$(printf '%s' "$ip" | sed 's/[^A-Za-z0-9]/-/g')
    tr="$HOME/.claude/projects/$enc/$sid.jsonl"
    mkdir -p "$ip" "$HOME/.claude/projects/$enc" "$HOME/.claude/jobs/$jid"
    printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:00:30.000Z","message":{"id":"m1","usage":{"input_tokens":1,"output_tokens":7}}}\n' "$ip" >"$tr"
    printf '{"state":"done","createdAt":"2026-10-01T09:00:00.000Z","sessionId":"%s"}\n' "$sid" >"$HOME/.claude/jobs/$jid/state.json"
    printf 'topic %s\ninstance tsuku+%s %s\njob %s %s\ntranscript %s\npr acme/widgets#600 0123456789012345678901234567890123456789\nhandoff https://github.com/acme/widgets/pull/600#issuecomment-1\nkeyseal %s\n' \
        "$w" "$w" "$ip" "$jid" "$sid" "$tr" "$KS" >"$T/v-$w"
    jq -c --arg n "tsuku+$w" --arg p "$ip" '. + [{name: $n, path: $p}]' "$STUB/niwa.json" >"$STUB/niwa.tmp" && mv "$STUB/niwa.tmp" "$STUB/niwa.json"
    jq -c --arg p "$ip" --arg s "$sid" --arg j "$jid" '. + [{id: $j, cwd: $p, sessionId: $s, state: "done"}]' "$STUB/agents.json" >"$STUB/agents.tmp" && mv "$STUB/agents.tmp" "$STUB/agents.json"
    touch "$STUB/ask-fails-$w"
    eval "TR_$w=\$tr"
    eval "PD_$w=\$HOME/.claude/projects/\$enc"
}

mkdir -p "$STUB" "$T/ksess" "$T/outside"
: >"$STUB/log"
echo '[]' >"$STUB/niwa.json"
echo '[]' >"$STUB/agents.json"
unit w5 4b3597d2
unit w6 5c4608e3
unit w7 6d5719f4
unit w8 7e6820a5
db_init
found_session "$SR" "$(roadmap_vars plugin-system)"
seed_session "$SR" "$(record_json roadmap plugin-system | jq -c \
    --argjson a "$(holding w5 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson b "$(holding w6 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson c "$(holding w7 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" \
    --argjson d "$(holding w8 '{"verified_head":"3333333333333333333333333333333333333333","pull_request":""}')" '.holdings = [$a, $b, $c, $d]')"

# pass <topic>: one --cleanup pass for that unit. RC, OUT, LAST.
pass() {
    OUT=$(printf 'tsuku+%s\n' "$1" | (cd "$T/ws" && VERDICT_FILE="$T/v-$1" bash "$PLUGIN/teardown-pass.sh" run --cleanup --session "$SR" --keyseal "$KS" 2>"$STUB/err"))
    RC=$?
    ERR=$(cat "$STUB/err")
    LAST=$(printf '%s\n' "$OUT" | tail -n 1)
}
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
nentries() { ls "$T/archive" 2>/dev/null | grep -c "$1"; }

echo "== a pass stopped at the ask =="
# A link in the instance's project directory to a file outside it, holding a
# sentinel the archive must never hold.
printf 'SENTINEL-NEVER-ARCHIVED\n' >"$T/outside/secret"
ln -s "$T/outside/secret" "$PD_w5/linked.jsonl"
export FAKE_DAY=2026-10-21
pass w5
eq "the pass stopped at the ask exits 5" 5 "$RC"
case "$LAST" in *"incomplete at ask"*) ok "the last line says incomplete at ask" ;; *) bad "the last line says incomplete at ask" "$LAST $ERR" ;; esac
eq "the archive is named <topic>-<job id>, no date" "w5-4b3597d2" "$(ls "$T/archive")"
A="$T/archive/w5-4b3597d2"
grep -qx -- '- First taken: 2026-10-21T.*' "$A/README.md" && ok "the README says the day it was first taken" || bad "the README says the day it was first taken" "$(cat "$A/README.md")"
grep -qx -- '- Job id: 4b3597d2' "$A/README.md" && ok "the README records the job id" || bad "the README records the job id" "$(cat "$A/README.md")"
grep -q '^link [0-9a-f]\{64\} claude-projects/.*/linked.jsonl$' "$A/MANIFEST" && ok "the link is recorded in the MANIFEST as a link" || bad "the link is recorded in the MANIFEST as a link" "$(cat "$A/MANIFEST")"
[ ! -e "$A/claude-projects/$(basename "$PD_w5")/linked.jsonl" ] && ok "the link is not copied" || bad "the link is not copied" ""
grep -rq 'SENTINEL-NEVER-ARCHIVED' "$A" && bad "the link's target is never read" "found in the archive" || ok "the link's target is never read"
eq "the MANIFEST's digest is recorded" "$(sha256 <"$A/MANIFEST")  MANIFEST" "$(cat "$A/MANIFEST.sha256")"
ROW_BEFORE=$(rows)

echo "== the pass run again on a later day =="
printf '{"type":"assistant","cwd":"%s","timestamp":"2026-10-01T09:05:00.000Z","message":{"id":"m2","usage":{"input_tokens":1,"output_tokens":9}}}\n' "$T/inst/w5" >>"$TR_w5"
rm -f "$STUB/ask-fails-w5"
export FAKE_DAY=2026-10-22
pass w5
eq "the rerun exits 0" 0 "$RC"
case "$LAST" in "teardown-pass: done "*) ok "the rerun says done" ;; *) bad "the rerun says done" "$LAST $ERR" ;; esac
eq "one archive exists, no second" 1 "$(ls "$T/archive" | wc -l | tr -d ' ')"
eq "it is the same directory" "w5-4b3597d2" "$(ls "$T/archive")"
eq "niwa was asked twice in all, the second time it removed the instance" 2 "$(cleanup_calls tsuku+w5)"
[ ! -e "$T/inst/w5" ] && ok "the instance is gone" || bad "the instance is gone" ""
grep -q '^done ' "$A/RESULT" && ok "RESULT says done" || bad "RESULT says done" "$(cat "$A/RESULT")"
grep -qx -- '- First taken: 2026-10-21T.*' "$A/README.md" && ok "the README still says the first day" || bad "the README still says the first day" "$(cat "$A/README.md")"
eq "the archive holds the larger transcript" "$(wc -l <"$TR_w5" | tr -d ' ')" "$(wc -l <"$A/claude-projects/$(basename "$PD_w5")/$(basename "$TR_w5")" | tr -d ' ')"
eq "the MANIFEST's digest is rewritten" "$(sha256 <"$A/MANIFEST")  MANIFEST" "$(cat "$A/MANIFEST.sha256")"
SZ=$(awk -v p="claude-projects/$(basename "$PD_w5")/$(basename "$TR_w5")" '{ r = $0; sub(/^[^ ]+ [^ ]+ /, "", r); if (r == p) print $2 }' "$A/MANIFEST")
eq "the MANIFEST records the larger size" "$(wc -c <"$TR_w5" | tr -d ' ')" "$SZ"
(cd "$T/ws" && VERDICT_FILE="$T/v-w5" bash "$PLUGIN/teardown-pass.sh" check --session "$SR" --topic w5) >"$T/check.out" 2>&1
eq "the archive checks whole: the check confirms" 0 "$?"
(cd "$T/ws" && VERDICT_FILE="$T/v-w5" hw --topic w5 --retire) >"$T/retire.out" 2>"$T/retire.err"
eq "--retire takes the row out of the record" "0 w6 w7 w8" "$? $(rows)"
case "$ROW_BEFORE" in *w5*) ok "the row was there before" ;; *) bad "the row was there before" "$ROW_BEFORE" ;; esac

echo "== an archive that fails its check is moved aside =="
export FAKE_DAY=2026-10-21
pass w6
eq "w6: the first pass stops at the ask" 5 "$RC"
B="$T/archive/w6-5c4608e3"
# A file at the wrong size: the transcript cut short.
BT="$B/claude-projects/$(basename "$PD_w6")/$(basename "$TR_w6")"
head -c 20 "$BT" >"$BT.cut" && mv "$BT.cut" "$BT"
CUT_SUM=$(sha256 <"$BT")
rm -f "$STUB/ask-fails-w6"
export FAKE_DAY=2026-10-22
pass w6
eq "w6: the rerun exits 0" 0 "$RC"
[ -d "$T/archive/w6-5c4608e3.partial-1" ] && ok "the broken directory is at <name>.partial-1" || bad "the broken directory is at <name>.partial-1" "$(ls "$T/archive")"
eq "nothing in the moved directory was deleted or changed" "$CUT_SUM" "$(sha256 <"$T/archive/w6-5c4608e3.partial-1/claude-projects/$(basename "$PD_w6")/$(basename "$TR_w6")")"
[ -f "$T/archive/w6-5c4608e3.partial-1/MANIFEST" ] && [ -f "$T/archive/w6-5c4608e3.partial-1/README.md" ] && ok "  ... its MANIFEST and README are still there" || bad "  ... its MANIFEST and README are still there" ""
eq "a fresh archive stands beside it" "w6-5c4608e3 w6-5c4608e3.partial-1" "$(ls "$T/archive" | grep w6 | tr '\n' ' ' | sed 's/ $//')"
eq "the fresh one holds the whole transcript" "$(sha256 <"$TR_w6")" "$(sha256 <"$B/claude-projects/$(basename "$PD_w6")/$(basename "$TR_w6")")"
grep -q '^done ' "$B/RESULT" && ok "the fresh archive's RESULT says done" || bad "the fresh archive's RESULT says done" "$(cat "$B/RESULT" 2>&1)"

echo "== a MANIFEST.sha256 mismatch is moved aside too =="
export FAKE_DAY=2026-10-21
pass w7
eq "w7: the first pass stops at the ask" 5 "$RC"
C="$T/archive/w7-6d5719f4"
printf '%s  MANIFEST\n' "0000000000000000000000000000000000000000000000000000000000000000" >"$C/MANIFEST.sha256"
rm -f "$STUB/ask-fails-w7"
export FAKE_DAY=2026-10-22
pass w7
eq "w7: the rerun exits 0" 0 "$RC"
[ -d "$T/archive/w7-6d5719f4.partial-1" ] && ok "the mismatched directory is at <name>.partial-1" || bad "the mismatched directory is at <name>.partial-1" "$(ls "$T/archive")"
eq "its mismatched digest file is untouched" "0000000000000000000000000000000000000000000000000000000000000000  MANIFEST" "$(cat "$T/archive/w7-6d5719f4.partial-1/MANIFEST.sha256")"

echo "== an archive an older pass named with the date is reused =="
export FAKE_DAY=2026-10-01
pass w8
eq "w8: the first pass stops at the ask" 5 "$RC"
mv "$T/archive/w8-7e6820a5" "$T/archive/2026-10-01-w8-7e6820a5"
rm -f "$STUB/ask-fails-w8"
export FAKE_DAY=2026-10-22
pass w8
eq "w8: the rerun exits 0" 0 "$RC"
eq "no archive without the date was made" 0 "$(ls "$T/archive" | grep -c '^w8-')"
eq "the older one is the only archive of w8" "2026-10-01-w8-7e6820a5" "$(ls "$T/archive" | grep w8)"
grep -q '^done ' "$T/archive/2026-10-01-w8-7e6820a5/RESULT" && ok "its RESULT says done" || bad "its RESULT says done" "$(cat "$T/archive/2026-10-01-w8-7e6820a5/RESULT")"
grep -qx -- '- First taken: 2026-10-01T.*' "$T/archive/2026-10-01-w8-7e6820a5/README.md" && ok "its README keeps the day it was first taken" || bad "its README keeps the day it was first taken" "$(cat "$T/archive/2026-10-01-w8-7e6820a5/README.md")"
(cd "$T/ws" && VERDICT_FILE="$T/v-w8" bash "$PLUGIN/teardown-pass.sh" check --session "$SR" --topic w8) >"$T/check.out" 2>&1
eq "the check confirms the older archive" 0 "$?"

echo "== no unrelated tool ran =="
grep -q 'destroy\|^claude rm' "$STUB/log" && bad "niwa destroy and claude rm were never called" "$(cat "$STUB/log")" || ok "niwa destroy and claude rm were never called"
done_tests teardown-rerun_test
