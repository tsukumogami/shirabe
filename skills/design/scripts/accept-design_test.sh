#!/usr/bin/env bash
# accept-design_test.sh -- can /design set a design to Accepted while a
# reviewer's recorded verdict isn't a pass, or on a text no reviewer passed?
#
# The approval cases run what step 6.8 of
# skills/design/references/phases/phase-6-final-review.md tells the agent to
# run: when its first step names accept-design.sh they run that script, and
# otherwise they make the plain status change the step asks for. So they check
# the procedure an agent follows, not only the script.
#
# The session store and the `shirabe` are stand-ins: the koto from
# scripts/lib/doc-check-testlib.sh, and a `shirabe transition` that rewrites
# both status lines. One case uses the real `shirabe` when there is one, since
# the text comparison has to survive the real transition; with
# DESIGN_REQUIRE_SHIRABE=1 (the Linux job that builds it) a missing one fails.
#
# Usage: accept-design_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
ROOT_DIR=$(cd "$SCRIPT_DIR/../../.." && pwd -P)
SUT="$SCRIPT_DIR/accept-design.sh"
PHASE6="$ROOT_DIR/skills/design/references/phases/phase-6-final-review.md"
DOC=docs/designs/DESIGN-t.md
S=design-t
ARCH=research/phase6_architecture-review.md
SEC=research/phase6_security-review.md
TEXT=research/phase6_reviewed-text.md

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() {
    printf 'FAIL: %s\n' "$*"
    FAIL_COUNT=$((FAIL_COUNT + 1))
    [ ! -s "$OUT" ] || sed 's/^/    /' "$OUT"
}
# ok <label> <condition command...>
ok() { local l=$1; shift; if "$@"; then pass "$l"; else fail "$l"; fi; }

for tool in git jq awk sed diff; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/accept-design-test.XXXXXX") || exit 2
WORKDIR=$(cd -P "$WORKDIR" && pwd -P) || exit 2
cleanup() { case "${WORKDIR:-}" in */accept-design-test.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup
OUT="$WORKDIR/out"
: > "$OUT"

REAL_SHIRABE=$(command -v shirabe 2>/dev/null || true)
# shellcheck source=../../../scripts/lib/doc-check-testlib.sh
. "$ROOT_DIR/scripts/lib/doc-check-testlib.sh"
dct_setup "$WORKDIR"
mkdir -p "$WORKDIR/transition-bin"
cat > "$WORKDIR/transition-bin/shirabe" <<'STUB'
#!/usr/bin/env bash
[ "$1" = transition ] || exit 2
echo "$*" >> "$STUB_LOG"
awk -v to="$3" '/^status:/ && !f { print "status: " to; f = 1; next }
    /^## Status/ { print; s = 1; next } s && NF { print to; s = 0; next } { print }' "$2" > "$2.new" && mv "$2.new" "$2"
STUB
chmod +x "$WORKDIR/transition-bin/shirabe"
export PATH="$WORKDIR/transition-bin:$PATH"

# --- fixtures -------------------------------------------------------------------

# review <rule:verdict>...: a reviewer's file, one entry per argument.
review() {
    local a
    printf 'Findings.\n\n```review-verdicts\n['
    for a in "$@"; do
        [ "$a" = "$1" ] || printf ','
        printf '\n  {"rule_id": "%s", "section": "document", "verdict": "%s"}' "${a%%:*}" "${a#*:}"
    done
    printf '\n]\n```\n'
}

# asked <seat>: the questions its prompt in step 6.1 asks, by id.
asked() {
    awk -v seat="$1" '/^\*\*.* reviewer:\*\*$/ { on = (tolower($0) == "**" seat " reviewer:**") }
        on { print } on && /^Return only/ { exit }' "$PHASE6" | tr '\n' ' ' | grep -oE '[0-9] rs-[0-9]{3}' | cut -d' ' -f2
}
asked architecture > "$WORKDIR/asked-architecture"
asked security > "$WORKDIR/asked-security"

# full <seat> <rule:verdict>...: a review of the whole design. The seat's other
# questions pass.
full() {
    local seat=$1 q
    shift
    for q in $(< "$WORKDIR/asked-$seat"); do
        case " $* " in *" $q:"*) ;; *) set -- "$@" "$q:PASS" ;; esac
    done
    review "$@"
}

run() { ( cd "$REPO" && "$SUT" "$@" ) > "$OUT" 2>&1; }
said() { grep -qF -- "$1" "$OUT"; }
status_is() { grep -qx "status: $1" "$REPO/$DOC" && awk '/^## Status/ { s = 1; next } s && NF { print; exit }' "$REPO/$DOC" | grep -qx "$1"; }
transitions() { grep -c '^transition' "$STUB_LOG"; }

# design <name>: a repository with a design at Proposed and a live session.
design() {
    dct_repo "$1"
    mkdir -p "$REPO/docs/designs"
    cat > "$REPO/$DOC" <<'EOF'
---
schema: design/v1
status: Proposed
problem: |
  A problem.
---

# DESIGN: t

## Status

Proposed

## Solution Architecture

The cache holds 100 entries.

## Security Considerations

Tokens are kept in memory.
EOF
    dct_commit "docs(design): add design for t"
    dct_session "$S"
}

# round <architecture verdict> <security verdict>: both reviews on record, on
# the text as it stands, the way steps 6.1 and 6.2 leave them. It does without
# the script where there is none: on the code before the fix, the first case
# has to fail on what step 6.8 does, not here.
round() {
    local d="$WORKDIR/reviews"
    rm -rf "$d"; mkdir -p "$d"
    [ ! -x "$SUT" ] || ( cd "$REPO" && "$SUT" reviewed-text --topic t --dir "$d" ) >/dev/null 2>&1
    [ ! -f "$d/phase6_reviewed-text.md" ] || dct_put "$S" "$TEXT" < "$d/phase6_reviewed-text.md"
    full architecture rs-047:PASS "rs-048:$1" | dct_put "$S" "$ARCH"
    full security rs-051:PASS "rs-052:$2" | dct_put "$S" "$SEC"
}

edit() { sed "s/$1/$2/" "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"; }

# reread <seat> <approach-changed> <rule:verdict>...: one whole re-read.
reread() {
    local seat=$1 approach=$2 d="$WORKDIR/reread"
    shift 2
    rm -rf "$d"; mkdir -p "$d"
    run start-reread --topic t --seat "$seat" --dir "$d" || return 1
    cp "$d/phase6_$seat-packet.md" "$WORKDIR/packet"
    { printf 'approach-changed: %s\n\n' "$approach"; review "$@"; } > "$d/phase6_$seat-recheck.md"
    run record-reread --topic t --seat "$seat" --dir "$d"
}

# approve: what step 6.8 has the agent run once the verdict is Approved.
approve() {
    if awk '/^\*\*If approved:\*\*/ { on = 1 } on && /^2\. / { exit } on' "$PHASE6" | grep -qF 'accept-design.sh" accept'; then
        run accept --topic t
    else
        ( cd "$REPO" && shirabe transition "$DOC" Accepted ) > "$OUT" 2>&1
    fi
}

# --- the acceptance criteria -----------------------------------------------------

design failed
round PASS FAIL
approve; RC=$?
if status_is Accepted; then
    fail "step 6.8 sets Accepted without looking at the recorded verdicts: the security reviewer failed this design"
else
    pass "a failed verdict with no later pass: step 6.8 leaves the design at Proposed"
fi
ok "  and it exits 1 and names the reviewer" eval '[ "$RC" -eq 1 ] && said "the security reviewer failed the design (rs-052)" && said "--seat security" && ! said "architecture reviewer"'
edit 100 50
approve
ok "a fix nobody re-read doesn't lift the refusal" eval '! status_is Accepted && said "the security reviewer failed the design"'

reread security no rs-052:FAIL
approve
ok "a failed re-read is refused, and counted" eval '! status_is Accepted && said "failed re-reads: 1"'
edit 50 60
reread security no rs-052:PASS
ok "  and the next packet holds that report, not the first one" eval 'grep -qF "rs-052" "$WORKDIR/packet" && ! grep -qF "rs-051" "$WORKDIR/packet"'
BEFORE=$(dct_key "$S" "$ARCH" | cksum)
approve; RC=$?
ok "after that reviewer passes the fix the design is Accepted, with no new verdict from the other" \
    eval '[ "$RC" -eq 0 ] && status_is Accepted && [ "$(dct_key "$S" "$ARCH" | cksum)" = "$BEFORE" ]'

design other-seat
round FAIL FAIL
reread architecture no rs-048:PASS
approve
ok "one reviewer's pass doesn't stand in for the other's" eval '! status_is Accepted && said "the security reviewer failed" && ! said "the architecture reviewer failed"'

design both-failed
round FAIL FAIL
edit 100 50
reread architecture no rs-048:PASS
reread security no rs-052:PASS
ok "  and the second one still gets the whole fix, though the first has passed it" grep -qx "+The cache holds 50 entries." "$WORKDIR/packet"
approve
ok "  both passes: Accepted" status_is Accepted

design approach
round PASS FAIL
edit "The cache holds 100 entries" "There is no cache"
reread security yes rs-052:PASS
approve
ok "a fix that changes the approach is refused until a full round, though the re-read passed" \
    eval '! status_is Accepted && said "the security reviewer said the fix changes the approach" && said "both reviewers"'
ok "  and no further re-read can lift it" eval '! reread security no rs-052:PASS && said "both reviewers" && ! run check --topic t'
round PASS PASS
approve
ok "  and a full round that passes does" status_is Accepted
round PASS FAIL
ok "  and a pass from an earlier round doesn't count in a later one" eval '! run check --topic t && said "the security reviewer failed"'

design clean
round PASS PASS
KEYS=$(ls "$STUB_KOTO_DIR/s/$S")
approve; RC=$?
ok "a design every reviewer passed is Accepted by the one command, which writes no key" \
    eval '[ "$RC" -eq 0 ] && status_is Accepted && [ "$(transitions)" -eq 1 ] && [ "$(ls "$STUB_KOTO_DIR/s/$S")" = "$KEYS" ]'

# --- a verdict that is missing or can't be read ------------------------------------

# unread <label> <what the refusal says> [<who reviews again>]
unread() {
    local label=$1 want=$2 who=${3:-both reviewers}
    approve
    RC=$?
    if [ "$RC" -eq 1 ] && ! status_is Accepted && said "$want" && said "$who"; then pass "$label"; else fail "$label (exit $RC)"; fi
}
design missing
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
unread "a reviewer with no record isn't a pass" "the security reviewer's verdict is missing" "the security reviewer alone"
full security rs-051:PASS rs-052:PASS | dct_put "$S" "$SEC"
approve
ok "  and that reviewer's own review is enough" status_is Accepted

# alone <seat> <approach-changed, or -> <rule:verdict>...: that seat reviews
# the whole design again.
alone() {
    local seat=$1 approach=$2 d="$WORKDIR/alone"
    shift 2
    rm -rf "$d"; mkdir -p "$d"
    run reviewed-text --topic t --seat "$seat" --dir "$d"
    { [ "$approach" = - ] || printf 'approach-changed: %s\n' "$approach"; full "$seat" "$@"; } | dct_put "$S" "research/phase6_$seat-review.md"
}
design alone
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
edit 100 200
alone security no rs-051:PASS rs-052:PASS
ok "a reviewer alone gets the changes since the round" grep -qx "+The cache holds 200 entries." "$WORKDIR/alone/phase6_security-change.md"
run check --topic t; RC=$?
ok "a reviewer alone passes the text it read, edits since the round included" [ "$RC" -eq 0 ]
edit 200 100
approve
ok "  and undoing such an edit is a change like any other" eval '! status_is Accepted && said "in: Solution Architecture"'
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
alone security no rs-051:PASS rs-052:FAIL
edit "in memory" "on disk"
reread security no rs-052:PASS
ok "  and one who fails it re-reads from the text it reviewed" eval 'grep -qF "on disk" "$WORKDIR/packet" && ! grep -qF " entries" "$WORKDIR/packet"'
approve
ok "  after which the design is Accepted" status_is Accepted
round PASS PASS
ok "  and a new round forgets that text" eval '! dct_key "$S" research/phase6_security-reviewed-text.md >/dev/null 2>&1'

design alone-approach
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
edit "The cache holds 100 entries" "There is no cache"
alone security - rs-051:PASS rs-052:PASS
unread "  and has to say whether they alter the approach" "the security reviewer didn't say whether" "the security reviewer alone"
alone security yes rs-051:PASS rs-052:PASS
unread "  and a yes is a full round" "the security reviewer said the changes since the round alter the approach"

design alone-stopped
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
edit "The cache holds 100 entries" "There is no cache"
D="$WORKDIR/stopped"; mkdir -p "$D"
echo old > "$D/phase6_security-change.md"
run reviewed-text --topic t --seat security --dir "$D"
ok "  whose text is on record before the review is, so a stop between them loses no answer" \
    eval 'dct_key "$S" research/phase6_security-reviewed-text.md | grep -qF "There is no cache"'
review rs-051:PASS rs-052:PASS | dct_put "$S" "$SEC"
edit "There is no cache" "The cache holds 100 entries"
run reviewed-text --topic t --seat security --dir "$D"
unread "  and whose old review never counts for the text it is asked to read next" "the security reviewer's verdict is missing" "the security reviewer alone"
ok "  nor is an old diff left for it" [ ! -e "$D/phase6_security-change.md" ]

design alone-unchanged
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
alone security - rs-051:PASS rs-052:PASS
approve
ok "  but is asked nothing more when the text is the round's" eval 'status_is Accepted && [ ! -e "$WORKDIR/alone/phase6_security-change.md" ]'

# A directory used twice still holds the earlier reviewer's file.
design reused-dir
round PASS FAIL
edit 100 200
D="$WORKDIR/reused"; mkdir -p "$D"
run start-reread --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
edit "in memory" "on disk"
run start-reread --topic t --seat security --dir "$D"; RC=$?
ok "a second re-read isn't started where an earlier one's reviewer may still write" \
    eval '[ "$RC" -eq 1 ] && said "in a new directory" && [ -f "$D/phase6_security-recheck.md" ]'
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "  and the earlier one counts for the text it read, not for a later one" \
    eval '[ "$RC" -eq 0 ] && ! run check --topic t && said "changed since a reviewer last passed it"'

# Two re-reads of one text by one seat, the first given up for the second.
# two_open <the verdict and the approach the second one records>
two_open() {
    round PASS FAIL
    OLD="$WORKDIR/older"; NEW="$WORKDIR/newer"
    rm -rf "$OLD" "$NEW"; mkdir -p "$OLD" "$NEW"
    run start-reread --topic t --seat security --dir "$OLD"
    run start-reread --topic t --seat security --dir "$NEW"
    { echo "approach-changed: $2"; review "rs-052:$1"; } > "$NEW/phase6_security-recheck.md"
    run record-reread --topic t --seat security --dir "$NEW"
}
# older <verdict> <approach>: the one given up is recorded after all.
older() {
    { echo "approach-changed: $2"; review "rs-052:$1"; } > "$OLD/phase6_security-recheck.md"
    run record-reread --topic t --seat security --dir "$OLD"
}
design two-open
two_open FAIL no
older PASS no; RC=$?
ok "a pass from a re-read given up for a newer one doesn't lift the newer one's fail" \
    eval '[ "$RC" -eq 1 ] && said "another re-read by the security reviewer" && said "nothing was recorded"'
approve
ok "  so the design isn't Accepted" eval '! status_is Accepted && said "the security reviewer failed the design"'
reread security no rs-052:PASS
approve
ok "  until that reviewer passes a re-read started since" status_is Accepted
design two-open-fail
two_open PASS no
older FAIL no; RC=$?
ok "a fail from the older one is recorded, and counts" eval '[ "$RC" -eq 0 ] && ! run check --topic t && said "the security reviewer failed the design"'
design two-open-questions
round PASS PASS
full security rs-051:FAIL rs-052:FAIL | dct_put "$S" "$SEC"
OLD="$WORKDIR/older"; NEW="$WORKDIR/newer"
rm -rf "$OLD" "$NEW"; mkdir -p "$OLD" "$NEW"
run start-reread --topic t --seat security --dir "$OLD"
edit 100 200
run start-reread --topic t --seat security --dir "$NEW"
{ echo "approach-changed: no"; echo "Newer finding."; review rs-051:FAIL rs-052:PASS; } > "$NEW/phase6_security-recheck.md"
run record-reread --topic t --seat security --dir "$NEW"
{ echo "approach-changed: no"; echo "Older finding."; review rs-051:PASS rs-052:FAIL; } > "$OLD/phase6_security-recheck.md"
run record-reread --topic t --seat security --dir "$OLD"; RC=$?
ok "a late fail adds to the questions the newer re-read failed" \
    eval '[ "$RC" -eq 0 ] && ! run check --topic t && said "failed the design (rs-051 rs-052)"'
ok "  so a pass on its own question alone isn't recorded" eval '! reread security no rs-052:PASS && said "failed rs-051 before"'
approve
ok "  and the design isn't Accepted" eval '! status_is Accepted'
ok "  and the next packet holds both reports" eval 'grep -qx "Newer finding\." "$WORKDIR/packet" && grep -qx "Older finding\." "$WORKDIR/packet"'
reread security no rs-051:PASS rs-052:PASS
approve
ok "  until that reviewer passes both" status_is Accepted
design two-open-approach
two_open PASS no
older PASS yes; RC=$?
ok "  and so is its word that the approach changed" eval '[ "$RC" -eq 0 ] && ! run check --topic t && said "both reviewers"'
design reused-dir-again
round PASS FAIL
edit 100 200
CUT="$WORKDIR/cut-off"; mkdir -p "$CUT"
echo "half a packet" > "$CUT/phase6_security-packet.md"
run start-reread --topic t --seat security --dir "$CUT"; RC=$?
ok "while a start that was cut off can be repeated in the same directory" \
    eval '[ "$RC" -eq 0 ] && [ -f "$CUT/phase6_security-round" ] && ! grep -q "half a packet" "$CUT/phase6_security-packet.md"'
{ echo "approach-changed: no"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
run start-reread --topic t --seat security --dir "$D"
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "a re-read left in the directory isn't recorded for a later text" eval '[ "$RC" -eq 1 ] && said "wrote no" && ! run check --topic t'
review rs-047:PASS > "$D/phase6_architecture-review.md"
review rs-051:PASS > "$D/phase6_security-review.md"
run reviewed-text --topic t --dir "$D"
ok "  nor a review for a later round" eval '[ -f "$D/phase6_reviewed-text.md" ] && ! ls "$D" | grep -q -- "-review.md"'
design reused-alone
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
review rs-051:PASS > "$D/phase6_security-review.md"
run reviewed-text --topic t --seat security --dir "$D"; RC=$?
ok "  nor for a reviewer who reviews alone" eval '[ "$RC" -eq 0 ] && [ ! -e "$D/phase6_security-review.md" ]'

design reused-other-seat
D="$WORKDIR/other-seat"; mkdir -p "$D"
round PASS FAIL
rm "$STUB_KOTO_DIR/s/$S/research_phase6_architecture-review.md"
review rs-051:PASS rs-052:PASS > "$D/phase6_security-review.md"
echo old > "$D/phase6_reviewed-text.md"
run reviewed-text --topic t --seat architecture --dir "$D"
ok "  nor the other reviewer's, or the round's text" [ "$(ls "$D")" = phase6_architecture-reviewed-text.md ]

design old-start
round FAIL FAIL
D="$WORKDIR/old-start"; mkdir -p "$D"
edit 100 200
run start-reread --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
round PASS FAIL
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "a re-read started in an earlier round isn't recorded in a later one" \
    eval '[ "$RC" -eq 1 ] && said "earlier round" && ! run check --topic t && said "the security reviewer failed"'

design old-alone
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
D="$WORKDIR/old-alone"; mkdir -p "$D"
run reviewed-text --topic t --seat security --dir "$D"
full security rs-051:PASS rs-052:PASS > "$D/phase6_security-review.md"
edit 100 200
alone security no rs-051:PASS
for f in review reviewed-text; do dct_put "$S" "research/phase6_security-$f.md" < "$D/phase6_security-$f.md"; done
run check --topic t; RC=$?
ok "a lone review ingested late counts for the text it read, not a newer one" eval '[ "$RC" -eq 1 ] && said "in: Solution Architecture"'

design neither
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_architecture-review.md" "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
run check --topic t; RC=$?
ok "no verdict from either reviewer: a full round, though the text is on record" \
    eval '[ "$RC" -eq 1 ] && said "next: both reviewers" && ! said "alone"'

design replaced
round PASS FAIL
edit 100 200
reread security no rs-052:PASS
run check --topic t; RC=$?
echo "Another text." | dct_put "$S" "$TEXT"
ok "a re-read counts only beside the text its round read" eval '[ "$RC" -eq 0 ] && ! run check --topic t'
round PASS FAIL
edit 200 300
reread security no rs-052:PASS
run check --topic t; RC=$?
full security rs-051:FAIL rs-052:PASS | dct_put "$S" "$SEC"
ok "  and beside the reviews it answers" eval '[ "$RC" -eq 0 ] && ! run check --topic t && said "the security reviewer failed the design (rs-051)"'

design two-sections
round PASS PASS
two() { printf '```review-verdicts\n[{"rule_id": "rs-052", "section": "solution-architecture", "verdict": "%s"},\n {"rule_id": "rs-052", "section": "security-considerations", "verdict": "FAIL"}]\n```\n' "$1"; }
OTHERS='{"rule_id": "rs-051", "verdict": "PASS"}, {"rule_id": "rs-053", "verdict": "PASS"}, {"rule_id": "rs-054", "verdict": "PASS"}, '
two FAIL | sed "2s/\\[/[$OTHERS/" | dct_put "$S" "$SEC"
D="$WORKDIR/two-sections"; mkdir -p "$D"
edit 100 200
run start-reread --topic t --seat security --dir "$D"
ok "a question failed in two sections is listed for each" \
    grep -qx "rs-052/security-considerations rs-052/solution-architecture" "$D/phase6_security-packet.md"
{ echo "approach-changed: no"; two PASS | sed '3d; s/},$/}]/'; } > "$D/phase6_security-recheck.md"
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "  and a pass on one of them doesn't clear the other" \
    eval '[ "$RC" -eq 1 ] && said "failed rs-052/security-considerations before" && ! run check --topic t'
{ echo "approach-changed: no"; two PASS | sed 's/FAIL/PASS/'; } > "$D/phase6_security-recheck.md"
ok "  while a pass on both does" eval 'run record-reread --topic t --seat security --dir "$D" && run check --topic t'

design not-alone
round PASS FAIL
reread security yes rs-052:PASS
D="$WORKDIR/not-alone"; mkdir -p "$D"
run reviewed-text --topic t --seat architecture --dir "$D"; RC=$?
ok "a reviewer with a verdict on record doesn't review alone, so an old pass gets no new text" \
    eval '[ "$RC" -eq 1 ] && [ -z "$(ls "$D")" ]'
design not-alone-pass
round PASS PASS
run reviewed-text --topic t --seat architecture --dir "$D"; RC=$?
ok "  nor when nothing is due" eval '[ "$RC" -eq 1 ] && said "has a verdict on record" && [ -z "$(ls "$D")" ]'

# The review keys of a round that ended are still there when a run stops at
# Draft and starts again from step 6.1.
design stale
round PASS PASS
edit 100 200
D="$WORKDIR/stale"; mkdir -p "$D"
run reviewed-text --topic t --dir "$D"
dct_put "$S" "$TEXT" < "$D/phase6_reviewed-text.md"
full security rs-051:PASS rs-052:PASS | dct_put "$S" "$SEC"
unread "a reviewer who returns nothing in a new round isn't covered by an old pass" \
    "the architecture reviewer's verdict is missing" "the architecture reviewer alone"

# bad <label>: the security review is $WORKDIR/bad. Not on stdin: a pipeline
# would run this in a subshell, and its failures would go uncounted.
bad() {
    round PASS PASS
    dct_put "$S" "$SEC" < "$WORKDIR/bad"
    unread "$1" "the security reviewer's verdict can't be read" "the security reviewer alone"
}
design unreadable
echo "All good, PASS." > "$WORKDIR/bad"
bad "a review with no verdict block isn't a pass"
printf '```review-verdicts\n[{"rule_id": "rs-051"\n```\n' > "$WORKDIR/bad"
bad "a block that isn't JSON isn't a pass"
printf '```review-verdicts\n[]\n```\n' > "$WORKDIR/bad"
bad "an empty block isn't a pass"
review rs-051:PASS rs-052:MAYBE > "$WORKDIR/bad"
bad "a verdict that is neither PASS nor FAIL isn't a pass"
review rs-051:PASS rs-052:pass > "$WORKDIR/bad"
bad "a verdict in lower case isn't one, as references/review-verdicts.md has it"
printf '```review-verdicts\n[{"rule_id": "rs-051", "section": "document", "verdict": "PASS"}, "FAIL"]\n```\n' > "$WORKDIR/bad"
bad "an entry that isn't an object isn't skipped"
{ review rs-051:PASS; printf '```review-verdicts\n[{"rule_id": "rs-051", "verdict": "FAIL"}'; } > "$WORKDIR/bad"
bad "a last block cut off isn't replaced by an earlier one"

# One block, one value: jq answers for the last of several, so an earlier one
# written wrong, or one that fails the design, must not go unseen.
P52='[{"rule_id": "rs-052", "section": "document", "verdict": "PASS"}]'
F51='{"rule_id": "rs-051", "section": "document", "verdict": "FAIL"}'
for first in '[{"rule_id": "rs-051", "section": "document", "verdict": "Fail"}]' "$F51" "[$F51]" "$P52" null; do
    printf '```review-verdicts\n%s\n%s\n```\n' "$first" "$P52" > "$WORKDIR/bad"
    bad "a block that holds $first before a passing array isn't a pass"
done
printf '```review-verdicts\n%s\n%s\n```\n' "$P52" "[$F51]" > "$WORKDIR/bad"
bad "a block that holds a failing array after a passing one isn't read as either"
printf '```review-verdicts\n\n```\n' > "$WORKDIR/bad"
bad "a block that holds nothing isn't a pass"

design two-values
round PASS FAIL
edit 100 200
D="$WORKDIR/two-values"; mkdir -p "$D"
run start-reread --topic t --seat security --dir "$D"
printf 'approach-changed: no\n\n```review-verdicts\n[{"rule_id": "rs-052", "section": "document", "verdict": "Fail"}]\n%s\n```\n' "$P52" > "$D/phase6_security-recheck.md"
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "a re-read whose block holds two values isn't recorded" eval '[ "$RC" -eq 1 ] && said "no review-verdicts block that can be read"'
approve; RC=$?
ok "  and the design stays refused" eval '[ "$RC" -ne 0 ] && status_is Proposed'

# An entry answers once: jq keeps the last of two equal keys. The reviews are
# whole but for that, so nothing else refuses them.
# twice <old> <new>: a full passing security review with <old> replaced once.
twice() { full security rs-051:PASS | awk -v old="$1" -v new="$2" '
    !done && (i = index($0, old)) { $0 = substr($0, 1, i - 1) new substr($0, i + length(old)); done = 1 } { print }'; }
PASSED='"verdict": "PASS"'
for both in '"verdict": "FAIL", "verdict": "PASS"' '"verdict": "PASS", "verdict": "FAIL"' '"verdict": "PASS", "Verdict": "FAIL"' \
        '"verdict": {}, "verdict": "PASS"' '"verdict": "PASS", "final_verdict": "FAIL"' \
        '"verdict": "PASS", "note": {"verdict": "FAIL"}'; do
    twice "$PASSED" "$both" > "$WORKDIR/bad"
    bad "an entry that holds $both isn't a pass"
done
twice '"rule_id": "rs-051"' '"rule_id": "rs-052", "rule_id": "rs-051"' > "$WORKDIR/bad"
bad "nor is one that names two questions"
twice "$PASSED" '"verdict": "PASS", "note": {"a": 1, "b": 2}' > "$WORKDIR/good"
round PASS PASS
dct_put "$S" "$SEC" < "$WORKDIR/good"
ok "  while an entry with a note of its own is read" run check --topic t

design twice-reread
round PASS FAIL
edit 100 200
D="$WORKDIR/twice-reread"; mkdir -p "$D"
run start-reread --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; twice "$PASSED" '"verdict": "FAIL", "verdict": "PASS"'; } > "$D/phase6_security-recheck.md"
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "a re-read whose entry holds two verdicts isn't recorded" eval '[ "$RC" -eq 1 ] && said "no review-verdicts block that can be read"'
approve; RC=$?
ok "  and the design stays refused" eval '[ "$RC" -ne 0 ] && status_is Proposed'
design unreadable-fences

{ review rs-051:PASS; printf '\n  ```review-verdicts json\n  [{"rule_id": "rs-052", "verdict": "FAIL"}]\n  ```\n'; } > "$WORKDIR/bad"
bad "a later block with a wrong fence isn't passed over"
{ review rs-051:FAIL; echo; review rs-051:PASS; } > "$WORKDIR/bad"
bad "a second block doesn't hide a failed one before it"
{ printf '```review-verdicts\n[{"rule_id": "rs-051", "verdict": "FAIL"}]\n'; review rs-051:PASS; } > "$WORKDIR/bad"
bad "  nor one that was never closed"
printf '```review-verdicts\n[{"rule_id": "rs-051", "section": 3, "verdict": "PASS"}]\n```\n' > "$WORKDIR/bad"
bad "a section that isn't a string isn't one"
for fence in '```review-verdicts json' '````review-verdicts' '  ```review-verdicts' '```json'; do
    { printf '%s\n[{"rule_id": "rs-051", "verdict": "FAIL"}]\n```\n\n' "$fence"; review rs-051:PASS; } > "$WORKDIR/bad"
    bad "an earlier block that opens with '$fence' isn't passed over"
done
{ printf 'The design says:\n\n```json\n{"verdict": "PASS"}\n```\n\n'; review rs-051:PASS; } > "$WORKDIR/bad"
bad "nor is a quoted verdict"
ok "  and the refusal says what the review may not hold" said "quoted text included"
{ printf 'The design says:\n\n```\na quote\n```\n\n'; full security rs-051:PASS; printf '\nThat is all.\n'; } > "$WORKDIR/good"
round PASS PASS
dct_put "$S" "$SEC" < "$WORKDIR/good"
ok "  while a quote before the block and plain text after it change nothing" run check --topic t

# --- a question left unanswered ------------------------------------------------------

# reset: what step 6.2 does on rerun and step 6.7 on a revision: the status goes
# back to Draft, and every key under research/phase6_ goes.
reset() {
    local k
    ( cd "$REPO" && shirabe transition "$DOC" Draft ) >/dev/null
    for k in "$STUB_KOTO_DIR/s/$S"/research_phase6_*; do
        "$KOTO_BIN" context remove "$S" "research/${k##*/research_}" >/dev/null
    done
}
design skipped-after-fail
round PASS FAIL
run check --topic t; RC=$?
reset
ok "the reset before a new round leaves no record of the failed question" \
    eval '[ "$RC" -eq 1 ] && status_is Draft && ! ls "$STUB_KOTO_DIR/s/$S" | grep -q phase6'
round PASS PASS
review rs-051:PASS | dct_put "$S" "$SEC"
( cd "$REPO" && shirabe transition "$DOC" Proposed ) >/dev/null
unread "so a new round that skips the question isn't a pass" \
    "the security reviewer's verdict leaves out rs-052 rs-053 rs-054" "the security reviewer alone"
alone security - rs-052:PASS
approve
ok "  and that reviewer's review of every question is enough" status_is Accepted

design skipped-both
round PASS PASS
review rs-047:PASS | dct_put "$S" "$ARCH"
review rs-051:PASS | dct_put "$S" "$SEC"
unread "both reviewers leaving questions out makes a full round" "the architecture reviewer's verdict leaves out rs-048"
design skipped-alone
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
edit 100 200
alone security no
{ echo "approach-changed: no"; review rs-051:PASS rs-052:PASS rs-053:PASS; } | dct_put "$S" "$SEC"
unread "a lone review that leaves one out isn't a pass" "the security reviewer's verdict leaves out rs-054" "the security reviewer alone"

# The script's list and the prompts': a question only the prompt asks could be
# left out unseen, and one only the script holds would refuse every review.
design questions
for seat in architecture security; do
    list=$(< "$WORKDIR/asked-$seat")
    label="the script asks for the questions of the $seat prompt, no more and no fewer"
    bad=""
    [ -n "$list" ] || bad=" none found in the prompt"
    round PASS PASS
    run check --topic t || bad="$bad refused with all answered"
    for q in $list; do
        set --
        for other in $list; do [ "$other" = "$q" ] || set -- "$@" "$other:PASS"; done
        review "$@" | dct_put "$S" "research/phase6_$seat-review.md"
        if run check --topic t || ! grep -qE "the $seat reviewer's verdict leaves out $q\$" "$OUT"; then bad="$bad $q"; fi
    done
    if [ -z "$bad" ]; then pass "$label"; else fail "$label:$bad"; fi
done

# --- a design already under way when the script arrived ------------------------------

design no-text
round PASS PASS
rm "$STUB_KOTO_DIR/s/$S/research_phase6_reviewed-text.md"
unread "reviews from before the text was kept: refused, with the way on" "the text the reviewers read isn't on record"
design no-session
round PASS PASS
rm -rf "$STUB_KOTO_DIR/s/$S"
unread "a session that is gone: refused, with the way on" "the architecture reviewer's verdict is missing; the security reviewer's verdict is missing"

# --- a pass on an older text ---------------------------------------------------------

design older
round PASS PASS
edit "in memory" "on disk"
approve
ok "text changed after the last pass: refused, naming the section and that one reviewer is enough" \
    eval '! status_is Accepted && said "in: Security Considerations" && said "one reviewer, of either seat"'
edit 100 200
reread architecture no rs-047:PASS
ok "  the packet holds the diff and every section touched" \
    eval 'grep -qx -- "-The cache holds 100 entries." "$WORKDIR/packet" && grep -qx "+Tokens are kept on disk." "$WORKDIR/packet" && ! grep -qF "# Your last report" "$WORKDIR/packet"'
approve
ok "  one reviewer's pass covers both edits" status_is Accepted

design older-after-reread
round PASS FAIL
edit 100 200
reread security no rs-052:PASS
edit "in memory" "on disk"
approve
ok "text changed after a passing re-read: refused" eval '! status_is Accepted && said "in: Security Considerations"'
reread security no rs-051:FAIL
ok "  the next reviewer gets only the change since that pass" eval 'grep -qF "on disk" "$WORKDIR/packet" && ! grep -qF "200 entries" "$WORKDIR/packet"'
approve
ok "  and a reviewer who fails the change blocks it" eval '! status_is Accepted && said "the security reviewer failed the design (rs-051)" && said "failed re-reads: 1"'
reread architecture no rs-047:PASS
reread security no rs-051:PASS
ok "  whose next packet still shows it, though the other reviewer passed it since" grep -qF "on disk" "$WORKDIR/packet"

design late-failure
round PASS FAIL
reread security no rs-052:FAIL
reread security no rs-052:FAIL
reread security no rs-052:PASS
edit 100 200
reread security no rs-051:FAIL
approve
ok "failed re-reads are counted from the reviewer's last pass" eval '! status_is Accepted && said "failed re-reads: 1"'

design edited-meanwhile
round PASS PASS
edit 100 200
D="$WORKDIR/meanwhile"; mkdir -p "$D"
run start-reread --topic t --seat architecture --dir "$D"
edit "in memory" "on disk"
{ echo "approach-changed: no"; review rs-047:PASS; } > "$D/phase6_architecture-recheck.md"
run record-reread --topic t --seat architecture --dir "$D"
approve
ok "an edit made while the reviewer reads isn't passed with it" eval '! status_is Accepted && said "in: Security Considerations"'

design two-changes
round PASS PASS
: > "$WORKDIR/asked"
for change in "100 200" "memory disk"; do
    edit ${change% *} ${change#* }
    run check --topic t
    cat "$OUT" >> "$WORKDIR/asked"
    reread architecture no rs-047:PASS
done
approve
ok "two small changes after a pass, one after the other: two short reads, never a full round" \
    eval 'status_is Accepted && [ "$(grep -c "one reviewer, of either seat" "$WORKDIR/asked")" -eq 2 ] && ! grep -qF "both reviewers" "$WORKDIR/asked"'

design own-steps
round PASS PASS
sed 's/^problem: |/decision: |\
  A decision.\
problem: |/' "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
( cd "$REPO" && shirabe transition "$DOC" Draft && shirabe transition "$DOC" Proposed )
approve
ok "step 6.5's own summaries and status moves aren't a change to read" status_is Accepted

# --- the re-read's own rules -----------------------------------------------------------

design rules
round PASS FAIL
D="$WORKDIR/rules"; mkdir -p "$D"
edit 100 50
run start-reread --topic t --seat security --dir "$D"
ok "a failed seat's packet holds its questions, its report and the fix" \
    eval 'grep -qx "rs-052" "$D/phase6_security-packet.md" && grep -qF "Findings." "$D/phase6_security-packet.md" && grep -qx "+The cache holds 50 entries." "$D/phase6_security-packet.md"'
norecord() { # <label> <what it says>
    run record-reread --topic t --seat security --dir "$D"; RC=$?
    if [ "$RC" -eq 1 ] && said "$2" && said "nothing was recorded" && ! run check --topic t; then pass "$1"; else fail "$1 (exit $RC)"; fi
}
norecord "a re-read with no file is refused" "wrote no"
review rs-052:PASS > "$D/phase6_security-recheck.md"
norecord "a re-read that doesn't say whether the approach changed is refused" "approach-changed"
for line in '**approach-changed: yes**' '**approach-changed**: yes' 'Approach-changed: yes' 'APPROACH-CHANGED: yes' 'approach changed: yes'; do
    { printf '%s\n\napproach-changed: no\n\n' "$line"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
    norecord "  so is one that says '$line' beside a no" "approach-changed"
done
printf 'approach-changed: no\n' > "$D/phase6_security-recheck.md"
norecord "a re-read with no verdict is refused" "review-verdicts block"
{ echo "approach-changed: no"; review rs-051:PASS; } > "$D/phase6_security-recheck.md"
norecord "a re-read that skips the question it failed is refused" "rs-052"

design undecided
round PASS PASS
( cd "$REPO" && KOTO_BIN=no-such-koto "$SUT" accept --topic t ) > "$OUT" 2>&1; RC=$?
ok "no koto: exit 2, not Accepted" eval '[ "$RC" -eq 2 ] && ! status_is Accepted'
cat > "$WORKDIR/failing-koto" <<STUB
#!/usr/bin/env bash
[ "\$2" != "\$FAIL_ON" ] || exit 3
exec "$KOTO_BIN" "\$@"
STUB
chmod +x "$WORKDIR/failing-koto"
( cd "$REPO" && FAIL_ON=exists KOTO_BIN="$WORKDIR/failing-koto" "$SUT" accept --topic t ) > "$OUT" 2>&1; RC=$?
ok "a koto that can't say whether a verdict is there: exit 2, not Accepted" eval '[ "$RC" -eq 2 ] && ! status_is Accepted && said "could not say"'
D="$WORKDIR/undecided"; mkdir -p "$D"
( cd "$REPO" && FAIL_ON=remove KOTO_BIN="$WORKDIR/failing-koto" "$SUT" reviewed-text --topic t --dir "$D" ) > "$OUT" 2>&1; RC=$?
ok "an earlier round's record that can't be removed stops the new one" eval '[ "$RC" -eq 2 ] && said "could not remove" && [ -z "$(ls "$D")" ]'
rm "$STUB_KOTO_DIR/s/$S/research_phase6_security-review.md"
( cd "$REPO" && FAIL_ON=add KOTO_BIN="$WORKDIR/failing-koto" "$SUT" reviewed-text --topic t --seat security --dir "$D" ) > "$OUT" 2>&1; RC=$?
ok "so does a text for one reviewer that can't be stored" eval '[ "$RC" -eq 2 ] && said "could not store the text"'
round PASS PASS
run record-reread --topic t --seat security --dir "$D"; RC=$?
ok "a re-read nobody started can't be recorded" eval '[ "$RC" -eq 2 ] && said "start-reread writes it"'
run start-reread --topic t --seat security --dir "$WORKDIR/no-such-dir"; RC=$?
ok "a directory that isn't there is refused" eval '[ "$RC" -eq 2 ] && said "--dir is not a directory"'
edit 100 200
run start-reread --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
( cd "$REPO" && FAIL_ON=add KOTO_BIN="$WORKDIR/failing-koto" "$SUT" record-reread --topic t --seat security --dir "$D" ) > "$OUT" 2>&1; RC=$?
ok "a re-read koto didn't store isn't reported recorded, and its file is kept" \
    eval '[ "$RC" -eq 2 ] && ! said "recorded:" && [ -f "$D/phase6_security-recheck.md" ]'
run record-reread --topic t --seat security --dir "$D"
ok "  so the same command again records it" run check --topic t
run check --topic ../t; RC=$?
ok "a topic that isn't a slug is refused" eval '[ "$RC" -eq 2 ] && said "--topic must match"'
run start-reread --topic t --seat ../x --dir "$D"; RC=$?
ok "a seat /design doesn't have is refused" eval '[ "$RC" -eq 2 ] && said "--seat must be one of"'
mkdir -p "$WORKDIR/failing-bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORKDIR/failing-bin/shirabe"
chmod +x "$WORKDIR/failing-bin/shirabe"
( cd "$REPO" && PATH="$WORKDIR/failing-bin:$PATH" "$SUT" accept --topic t ) > "$OUT" 2>&1; RC=$?
ok "a transition that fails isn't reported accepted" eval '[ "$RC" -eq 2 ] && ! said "accepted:"'
run accept --topic t --force yes; RC=$?
ok "no option skips the check" eval '[ "$RC" -eq 2 ] && ! status_is Accepted'
edit "status: Proposed" "status: Draft"
run accept --topic t; RC=$?
ok "a Draft isn't accepted" eval '[ "$RC" -eq 1 ] && said "step 6.5" && ! grep -qx "status: Accepted" "$REPO/$DOC"'

# --- a command that fails ------------------------------------------------------------------

# Whatever command fails, the script never goes on as if it had an answer. A
# stand-in for each one it runs fails the call whose number is FAIL_AT, so a
# case is repeated with every call failing in turn. PATH holds nothing but the
# stand-ins: a command the script starts to use has to be added here, since
# without that the undisturbed run fails.
SWEEP="$WORKDIR/sweep"
mkdir -p "$SWEEP/bin"
export REAL_PATH="$PATH"
cat > "$SWEEP/stand-in" <<'STUB'
#!/usr/bin/env bash
# Two calls in one pipeline ask at the same time; creating the file decides.
set -C
n=1
while ! { : > "$TRY/calls/$n"; } 2>/dev/null; do n=$((n + 1)); done
set +C
name=${0##*/}
if [ "$n" -eq "$FAIL_AT" ]; then
    echo "$name" > "$TRY/failed"
    [ "$name" != jq ] || exit 5
    exit 2
fi
PATH=$REAL_PATH
[ "$name" != koto ] || name=$REAL_KOTO
exec "$name" "$@"
STUB
printf '#!/usr/bin/env bash\nPATH=$REAL_PATH\nexec shirabe "$@"\n' > "$SWEEP/bin/shirabe"
chmod +x "$SWEEP/stand-in" "$SWEEP/bin/shirabe"
for tool in awk cat cmp comm cp cut diff dirname git grep jq koto mktemp paste rm sed sort tail tr; do
    ln -s "$SWEEP/stand-in" "$SWEEP/bin/$tool"
done
for tool in bash env; do ln -s "$(command -v "$tool")" "$SWEEP/bin/$tool"; done

# try <n> <subcommand> [<option>...]: one run whose call <n> fails, none for 0,
# on its own copy of the design, the session and the reviewers' files.
try() {
    local n=$1 rc=0
    local t="$SWEEP/try-$n"
    shift
    rm -rf "$t"
    mkdir -p "$t/calls" "$t/tmp" "$t/after/repo"
    cp -R "$REPO/docs" "$t/after/repo/docs"
    cp -R "$STUB_KOTO_DIR" "$t/after/koto"
    cp -R "$D" "$t/after/dir"
    [ "$1" = check ] || [ "$1" = accept ] || set -- "$@" --dir "$t/after/dir"
    ( cd "$t/after/repo" && TRY="$t" FAIL_AT="$n" REAL_KOTO="$KOTO_BIN" KOTO_BIN="$SWEEP/bin/koto" \
        STUB_KOTO_DIR="$t/after/koto" TMPDIR="$t/tmp" PATH="$SWEEP/bin" "$SUT" "$@" ) > "$t/said" 2>&1 || rc=$?
    sed "s|$t|TRY|g" "$t/said" > "$t/after/said"
    echo "$rc" > "$t/rc"
}

# held <n>: whether that run ended in one of the three ways it may:
#   - undecided (2), and the design isn't Accepted;
#   - refused, saying that it's the verdict it can't read, when jq failed;
#   - in every way like the undisturbed run, so the failure changed nothing.
held() {
    local t="$SWEEP/try-$1" rc
    rc=$(cat "$t/rc")
    if [ "$rc" -eq 2 ]; then
        ! grep -qx "status: Accepted" "$t/after/repo/$DOC"
        return
    fi
    if [ "$rc" -eq 1 ] && [ "$(cat "$t/failed")" = jq ] \
        && grep -qE "verdict can't be read|block that can be read" "$t/said"; then
        return 0
    fi
    [ "$rc" -eq "$(cat "$SWEEP/try-0/rc")" ] && diff -r "$SWEEP/try-0/after" "$t/after" >/dev/null 2>&1
}

# each_call_fails <label> <exit> <subcommand> [<option>...]: <exit> is what the
# undisturbed run ends with.
each_call_fails() {
    local label=$1 want=$2 n=0 calls wrong=""
    shift 2
    try 0 "$@"
    cp "$SWEEP/try-0/said" "$OUT"
    calls=$(ls "$SWEEP/try-0/calls" | wc -l | tr -d ' ')
    while [ "$n" -lt "$calls" ]; do
        n=$((n + 1))
        try "$n" "$@" &
        [ $((n % 4)) -ne 0 ] || wait
    done
    wait
    n=0
    while [ "$n" -lt "$calls" ]; do
        n=$((n + 1))
        held "$n" || wrong="$wrong $n:$(cat "$SWEEP/try-$n/failed" 2>/dev/null)"
    done
    ok "$label ($calls calls${wrong:+; went on after$wrong})" \
        eval '[ "$(cat "$SWEEP/try-0/rc")" -eq "$want" ] && [ "$calls" -gt 5 ] && [ -z "$wrong" ]'
}

D="$WORKDIR/call-fails"; mkdir -p "$D"
design sweep-clean
round PASS PASS
each_call_fails "a clean design isn't accepted on a call that failed" 0 accept --topic t
design sweep-failed
round PASS FAIL
each_call_fails "nor is a failed one" 1 accept --topic t
# A file an earlier read left, which has to be gone or named.
review rs-052:PASS > "$D/phase6_security-recheck.md"
each_call_fails "a new round isn't started with an earlier one's record left" 0 reviewed-text --topic t
edit 100 200
each_call_fails "a packet isn't reported written with a part missing" 0 start-reread --topic t --seat security
run start-reread --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; review rs-051:PASS; } > "$D/phase6_security-recheck.md"
each_call_fails "a re-read that skips the question it failed isn't recorded" 1 record-reread --topic t --seat security
{ echo "approach-changed: no"; review rs-052:PASS; } > "$D/phase6_security-recheck.md"
each_call_fails "a re-read isn't recorded as anything but what it says" 0 record-reread --topic t --seat security
run record-reread --topic t --seat security --dir "$D"
each_call_fails "a design whose re-read passed isn't accepted on a call that failed" 0 accept --topic t
# The round passed, a late change was failed, and the text went back to what
# the round had passed: only the stored re-read still refuses it.
design sweep-reread
round PASS PASS
edit 100 200
reread security no rs-051:FAIL
edit 200 100
each_call_fails "nor is one whose last re-read failed" 1 accept --topic t
design sweep-late
round PASS PASS
edit 100 200
each_call_fails "nor is one that changed after its last pass" 1 accept --topic t
# The security reviewer returned nothing, and reviews alone after a change.
design sweep-alone
round PASS PASS
"$KOTO_BIN" context remove "$S" "$SEC" >/dev/null 2>&1
edit 100 200
each_call_fails "a lone review isn't started with the old text on record" 0 reviewed-text --topic t --seat security
run reviewed-text --topic t --seat security --dir "$D"
{ echo "approach-changed: no"; full security rs-051:PASS; } | dct_put "$S" "$SEC"
each_call_fails "nor is one a seat reviewed alone accepted on a call that failed" 0 accept --topic t
{ echo "approach-changed: yes"; full security rs-051:PASS; } | dct_put "$S" "$SEC"
each_call_fails "  or when that seat said the approach changed" 1 accept --topic t
# A re-read's pass on record from a round before this one.
design sweep-stale
round PASS FAIL
reread security no rs-052:PASS
{ full security rs-051:PASS rs-052:FAIL; echo "Another round."; } | dct_put "$S" "$SEC"
each_call_fails "nor on an earlier round's re-read" 1 accept --topic t

design again
round PASS PASS
approve
approve; RC=$?
ok "accepting an Accepted design again changes nothing" eval '[ "$RC" -eq 0 ] && status_is Accepted'

# --- awkward designs ---------------------------------------------------------------------

design fenced
printf '\n```koto next``` runs it.\n\n- ~~~~markdown\n  ~~~\n## Status\n\nTokens are encrypted\n  ~~~~\n- ~~~md\n  Text.\n  ~~~\n' > "$WORKDIR/fence"
sed "/^# DESIGN: t/r $WORKDIR/fence" "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
printf '\n## Tab\there\n\nOne line.\n' >> "$REPO/$DOC"
round PASS PASS
edit "are encrypted" "are public"
approve
ok "a heading inside a code fence isn't the status section" eval '! status_is Accepted && said "in: (before the first section)"'
edit "are public" "are encrypted"
edit "in memory" "on disk"
run check --topic t
ok "  and the sections after the fence are still told apart" said "in: Security Considerations"
edit "One line" "Another line"
reread security no rs-051:PASS
ok "  and a tab in a heading leaves the packet's sections as they are" eval 'grep -qx "Another line." "$WORKDIR/packet" && grep -qx "$(printf "## Tab\there")" "$WORKDIR/packet"'
design not-a-status
sed 's/^Proposed$/Tokens are encrypted/' "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
round PASS PASS
edit "are encrypted" "are public"
run check --topic t; RC=$?
ok "text under Status that isn't a status is compared too" eval '[ "$RC" -eq 1 ] && said "in: Status"'
design crlf
round PASS PASS
sed "s/\$/$(printf '\r')/" "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
run check --topic t; RC=$?
ok "CRLF line endings are named as the problem" eval '[ "$RC" -eq 2 ] && said "CRLF"'
design cr-late
round PASS PASS
awk -v cr="$(printf '\r')" '$0 == "---" && ++n == 2 { $0 = $0 cr } { print }' "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
run check --topic t; RC=$?
ok "  on any line" eval '[ "$RC" -eq 2 ] && said "CRLF"'
design unclosed
round PASS PASS
awk '$0 == "---" && ++n == 2 { $0 = "--- " } { print }' "$REPO/$DOC" > "$REPO/$DOC.new" && mv "$REPO/$DOC.new" "$REPO/$DOC"
edit "in memory" "on a public page"
run check --topic t; RC=$?
ok "frontmatter that never closes is refused, since no edit would show" eval '[ "$RC" -eq 2 ] && said "no frontmatter that can be read"'
design latin1
round PASS PASS
printf 'caf\351\n' >> "$REPO/$DOC"
run check --topic t; RC=$?
ok "so is text that isn't UTF-8" eval '[ "$RC" -eq 2 ] && said "UTF-8"'

design nul
round PASS PASS
printf 'a\000b\n' >> "$REPO/$DOC"
run check --topic t; RC=$?
ok "and so is a NUL byte, which would hide every change from diff" eval '[ "$RC" -eq 2 ] && said "NUL"'

# --- the texts ------------------------------------------------------------------------

for call in reviewed-text check start-reread record-reread; do
    ok "the phase file runs accept-design.sh $call" grep -qF "accept-design.sh\" $call " "$PHASE6"
done
# auto_kept <phase file>: step 6.8 sends --auto through the script like a
# person's approval, forbids the edit by hand, and says nothing else of --auto.
auto_kept() {
    local text
    text=$(awk '/^### 6\.8 / { on = 1; next } on && /^### / { exit } on' "$1" | tr -s ' \n' ' ')
    case "$text" in
        *"This script is the only way: "*" for a person's approval and under \`--auto\` alike."*" Never edit the status by hand. 2. "*) ;;
        *) return 1 ;;
    esac
    [ "$(grep -o -- '--auto' <<<"$text" | wc -l)" -eq 1 ]
}
ok "step 6.8 gives --auto no way to edit the status by hand" auto_kept "$PHASE6"
sed 's/^   Never edit the status by hand\.$/   Under `--auto`, set the status in the file yourself./' "$PHASE6" > "$WORKDIR/auto-1"
sed 's/^   Never edit the status by hand\.$/& Under `--auto`, you may./' "$PHASE6" > "$WORKDIR/auto-2"
sed "s/^   for a person's approval and under \`--auto\` alike\.\$/   for a person's approval./" "$PHASE6" > "$WORKDIR/auto-3"
for n in 1 2 3; do
    ok "  and a text that does is caught ($n)" eval '! cmp -s "$PHASE6" "$WORKDIR/auto-$n" && ! auto_kept "$WORKDIR/auto-$n"'
done
DESIGN_TEXTS="$ROOT_DIR/skills/design/SKILL.md $ROOT_DIR/skills/design/references/design-format.md $ROOT_DIR/skills/design/references/lifecycle.md $PHASE6"
label="every text that says how a design becomes Accepted names accept-design.sh"
bad=""
for f in $DESIGN_TEXTS; do grep -qF 'accept-design.sh' "$f" || bad="$bad ${f#"$ROOT_DIR"/}"; done
: > "$OUT"
if [ -z "$bad" ]; then pass "$label"; else fail "$label; missing in:$bad"; fi
label="no /design text sets Accepted another way"
if grep -nE 'shirabe transition [^ ]+ Accepted|Change status from "Proposed" to "Accepted"' $DESIGN_TEXTS > "$OUT"; then fail "$label"; else pass "$label"; fi

# --- the real transition --------------------------------------------------------------

if [ -n "$REAL_SHIRABE" ]; then
    rm -f "$WORKDIR/transition-bin/shirabe"
    ln -s "$REAL_SHIRABE" "$WORKDIR/transition-bin/shirabe"
    design real
    round PASS PASS
    ( cd "$REPO" && shirabe transition "$DOC" Draft && shirabe transition "$DOC" Proposed ) > "$OUT" 2>&1
    approve
    ok "the real shirabe transition: its status moves aren't a change, and accept sets Accepted" status_is Accepted
elif [ "${DESIGN_REQUIRE_SHIRABE:-}" = 1 ]; then
    fail "the real-transition case: no shirabe on PATH, and DESIGN_REQUIRE_SHIRABE=1"
else
    echo "note: no shirabe on PATH; the real-transition case didn't run"
fi

echo
echo "accept-design_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
