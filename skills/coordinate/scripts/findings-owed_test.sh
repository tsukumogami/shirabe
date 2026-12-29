#!/usr/bin/env bash
# findings-owed_test.sh -- the step each misbehavior finding a run opened owes,
# read three ways over the same fixtures (testdata/owed-fixtures.sh, the
# acme/owed findings one per owed step, re-keyed to the run coord-owed):
# misbehavior.sh read --owed, finding-facts.sh, and what the handover gate
# and the close-out read do with it (docs/designs/DESIGN-shirabe-finding-source-fix.md).
#
# Covers:
#   - agreement: for every `#<n> <step>` line read --owed prints, finding-facts.sh
#     with that finding and no tick input reads `<step> <n>`; the finding it
#     lists as skipped reads refused, and another opener's isn't listed;
#   - state-handover.sh --check lists `finding-owed #<n> <step>` for each
#     finding at ask-owed, ask-expired, judge-owed, person-owed, closable or
#     stopgap-live, its fix a misbehavior tick naming the finding, and none for
#     ask-pending, fix-pending, settled or skipped; the read without --check prints every
#     finding under findings, the skipped one with its status; a read past
#     its limit holds the gate as findings-unread, never as none owed;
#   - closeout-read.sh reads findings while one owes a step or waits on an
#     ask (ask-pending), naming the first, and ready when every finding is
#     fix-pending, settled or skipped;
#   - coordinate-report.sh's findings_open counts the host's open, traced and
#     fix-named findings, a fix-pending one among them;
#   - a product-closed finding whose fix no release holds: stopgaps prints
#     `keep=s1 unreleased acme/owed`, read --owed lists it settled, it holds
#     neither the gate nor the close, and the Standing rule row s1 stays.
#
# GitHub is the fixtures' gh stand-in for misbehavior.sh's reads and
# testdata/gh for every other call; koto is testdata/koto, with a person's
# answers from the fixtures' stand-in. Nothing reaches GitHub or a real koto
# home.
#
# Usage: bash skills/coordinate/scripts/findings-owed_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
. "$HERE/testdata/owed-fixtures.sh"
MB="$PLUGIN_ROOT_REAL/scripts/misbehavior.sh"

# The handover read's other sources, stood in: no Claude jobs, and a shirabe
# that lists no unseen answer.
mkdir -p "$T/claude/jobs"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/claude-cli"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "question pending" ] || exit 2\necho "{\\"unseen\\": []}"\n' > "$T/shirabe-stand-in"
chmod +x "$T/claude-cli" "$T/shirabe-stand-in"
export DC_CLAUDE_HOME="$T/claude" DC_CLAUDE_CLI="$T/claude-cli" SHIRABE_BIN="$T/shirabe-stand-in"
# The findings read's deadline, raised from 20 seconds. When the read still
# fetched one finding after another, all twenty fixture findings took 8 to 10
# seconds through the stand-ins on a busy host and ran past 20 on a hosted
# macOS runner, which left the handover read with no findings at all. The room
# stays for a slow runner. This suite checks what the read says, and sets the limit
# to a second for the one case that runs past it; state-handover_test.sh covers
# a read that fails.
export FINDINGS_READ_DEADLINE=120

if ! of_build; then
    bad "setup: the acme/owed fixtures"
    done_tests findings-owed
    exit 1
fi

# gate: the handover gate's finding lines, kept in G one per line as
# `<gap>`, and GRC its exit.
gate() {
    bash "$HERE/state-handover.sh" --session "$OF_SESSION" --check > /dev/null 2> "$T/gate"
    GRC=$?
    G=$(sed -n 's/^  \(finding-owed #[0-9]* [a-z-]*\): .*/\1/p; s/^  \(findings-unread\): .*/\1/p' "$T/gate")
}
closeout() { bash "$HERE/closeout-read.sh" --session "$OF_SESSION" --no-seal 2> "$T/close.err"; }

echo "== read --owed and finding-facts.sh agree =="
bash "$MB" read --owed --opener "$OF_REF" --repo "$OF_REPO" --session "$OF_SESSION" < /dev/null > "$T/owed.out" 2> "$T/owed.err"
eq "read --owed exits 0" 0 $?
cat > "$T/owed.want" <<'EOF'
#701 closable
#702 stopgap-live
#703 settled
#704 ask-expired
#705 ask-pending
#706 ask-expired
#707 ask-expired
#708 ask-owed
#709 ask-owed
#710 judge-owed
#711 judge-owed
#712 fix-pending
#713 fix-pending
#714 settled
#715 closable
#716 person-owed
#717 fix-pending
#718 person-owed
#719 ask-owed
skipped #720 edited
EOF
eq "  ... a line per finding the run opened, one per owed step; another opener's #721 not listed" \
    "$(cat "$T/owed.want")" "$(cat "$T/owed.out")"
MISMATCH='' N=0
while read -r a b c <&3; do
    case "$a" in
        '#'*) n=${a#\#} want="$b $n" ;;
        skipped) n=${b#\#} want="refused $n" ;;
        *) MISMATCH="$MISMATCH [a line of another shape: $a $b $c]"; continue ;;
    esac
    printf '%s' "$n" | koto context add "$OF_SESSION" finding
    got=$(bash "$HERE/finding-facts.sh" --session "$OF_SESSION" --no-seal < /dev/null 2>> "$T/ff.err")
    [ "$got" = "$want" ] || MISMATCH="$MISMATCH [#$n: read --owed $want, finding-facts $got]"
    N=$((N + 1))
done 3< "$T/owed.out"
eq "finding-facts.sh with no tick input reads the step read --owed lists, for all 20" "20 " "$N $MISMATCH"

echo "== the handover gate =="
of_only
gate
eq "every finding: the gate exits 1" 1 "$GRC"
eq "  ... listing finding-owed for each that owes a step, none for ask-pending, fix-pending, settled or skipped" \
    "finding-owed #701 closable
finding-owed #702 stopgap-live
finding-owed #704 ask-expired
finding-owed #706 ask-expired
finding-owed #707 ask-expired
finding-owed #708 ask-owed
finding-owed #709 ask-owed
finding-owed #710 judge-owed
finding-owed #711 judge-owed
finding-owed #715 closable
finding-owed #716 person-owed
finding-owed #718 person-owed
finding-owed #719 ask-owed" "$G"
grep -q '^  finding-owed #708 ask-owed: at wait, tick misbehavior naming the finding' "$T/gate" \
    && grep -q '"event": "misbehavior", "finding": "708"' "$T/gate" \
    && ok "  ... each fix a misbehavior tick naming the finding" || bad "  ... each fix a misbehavior tick naming the finding" "$(cat "$T/gate")"
bash "$HERE/state-handover.sh" --session "$OF_SESSION" > "$T/handover.json" 2> "$T/handover.err"
eq "the read without --check prints all 20 under findings, the skipped one with its status" \
    "0 20 {\"finding\":720,\"skipped\":\"edited\"}" \
    "$? $(jq '.findings | length' "$T/handover.json") $(jq -c '.findings[] | select(.finding == 720)' "$T/handover.json")"
of_only 708
gate
eq "ask-owed alone: the gate exits 1 with finding-owed #708 ask-owed" "1 finding-owed #708 ask-owed" "$GRC $G"
# A gh that takes 4 seconds for each read of an issue or its comments.
mkdir -p "$T/slowbin"
cat > "$T/slowbin/gh" <<EOF
#!/bin/sh
case "\${2-}" in repos/*/issues/*) sleep 4 ;; esac
exec "$T/ofbin/gh" "\$@"
EOF
chmod +x "$T/slowbin/gh"
KEEP_PATH=$PATH
PATH="$T/slowbin:$PATH" FINDINGS_READ_DEADLINE=1
gate
PATH=$KEEP_PATH FINDINGS_READ_DEADLINE=120
eq "ask-owed alone, read past the limit: the gate exits 1 with findings-unread" "1 findings-unread" "$GRC $G"
grep -q 'findings-unread: .*ran past its 1-second deadline' "$T/gate" \
    && ok "  ... naming the limit it ran past" || bad "  ... naming the limit it ran past" "$(cat "$T/gate")"
of_only 705 712 713 717
gate
eq "ask-pending and fix-pending raise no gap" "0 " "$GRC $G$(sed -n "s/^  \([^:]*\): .*/ \1/p" "$T/gate" | tr -d "\n")"
of_only 703 714 720
gate
eq "settled and skipped raise no gap" "0 " "$GRC $G$(sed -n "s/^  \([^:]*\): .*/ \1/p" "$T/gate" | tr -d "\n")"

echo "== the close-out read =="
of_only
eq "every finding: closeout-read reads findings" findings "$(closeout)"
grep -q 'finding-owed #701 closable: tick misbehavior naming the finding' "$T/close.err" \
    && ok "  ... naming the first, finding-owed #701 closable" || bad "  ... naming the first" "$(cat "$T/close.err")"
of_only 705
eq "an ask still inside its 24 hours holds the close: findings" findings "$(closeout)"
grep -q 'finding-owed #705 ask-pending' "$T/close.err" && ok "  ... naming #705 ask-pending" || bad "  ... naming #705 ask-pending" "$(cat "$T/close.err")"
of_only 712 713 717
eq "fix-pending findings hold nothing: ready" ready "$(closeout)"
of_only 703 714 720
eq "settled and skipped findings hold nothing: ready" ready "$(closeout)"
of_only

echo "== findings_open =="
# report <numbers...>: coordinate-report's last line with the searches
# finding only those issues.
report() {
    of_only "$@"
    jq -nc '{is_terminal: true, result: {status: "success", payload: {outcome: "closed", scope: "roadmap", host: "acme/owed"}}}' \
        | bash "$HERE/coordinate-report.sh" --session "$OF_SESSION" 2> "$T/report.err" | tail -1
}
eq "a fix-pending finding counts in findings_open" findings_open=1 "$(report 712)"
eq "a product-closed and a settled finding don't" findings_open=0 "$(report 703 714)"
eq "the open ones counted, the closed and skipped not" findings_open=1 "$(report 703 712 720)"

echo "== a fix no release holds yet =="
bash "$MB" stopgaps --repo "$OF_REPO" --finding 703 --session "$OF_SESSION" < /dev/null > "$T/sg703" 2> "$T/sg703.err"
eq "stopgaps prints keep=s1 unreleased acme/owed" "0 keep=s1 unreleased acme/owed" "$? $(cat "$T/sg703")"
bash "$MB" stopgaps --repo "$OF_REPO" --finding 702 --session "$OF_SESSION" < /dev/null > "$T/sg702" 2> "$T/sg702.err"
eq "  ... where the released fix of #702 prints end=s1" "0 end=s1" "$? $(cat "$T/sg702")"
of_only 703
gate
eq "  ... #703 holds no gap" "0 " "$GRC $G$(sed -n "s/^  \([^:]*\): .*/ \1/p" "$T/gate" | tr -d "\n")"
eq "  ... and doesn't hold the close" ready "$(closeout)"
eq "  ... and the Standing rule row s1 stays" s1 "$(session_state "$OF_SESSION" | jq -r '[.standing[].standing] | join(" ")')"

done_tests findings-owed
