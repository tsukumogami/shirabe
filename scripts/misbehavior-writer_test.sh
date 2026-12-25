#!/usr/bin/env bash
#
# misbehavior-writer_test.sh - the writer modes of scripts/misbehavior.sh
# (open, asked, account, source, stopgap, fix, close, dismiss, reopen) and
# ask's rendering, run against the stateful gh stub of
# scripts/lib/misbehavior-testlib.sh, with every finding read back through
# the step 1 reader.
#
# Accounts come from the session modes and a real koto in the scratch koto
# home the koto test guard sets up. A person's answer, which koto records
# only from a person's prompt, is served by a stand-in koto put first on
# PATH for the close --local and dismiss calls alone.
#
# Fixture repositories (placeholders): acme/widgets and acme/gadgets are
# public with issues on, acme/noissues has issues off, acme/secret answers
# 404 and so reads as private.
#
# Usage: bash scripts/misbehavior-writer_test.sh
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1
# `answer` reads a job entry from this directory, and must never read the caller's.
unset CLAUDE_JOB_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"
. "$HERE/lib/misbehavior-testlib.sh" || exit 2

command -v koto >/dev/null || { echo "FAIL koto is not on PATH"; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-writer-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'
mbt_setup "$T"
mkdir -p "$T/work" "$T/answers" "$T/fakekoto" || exit 2
cd "$T/work" || exit 2

W=acme/widgets
G=acme/gadgets
MB() { "$SCRIPT" "$@" 2>&1; }
state_of() { "$SCRIPT" read --repo "$1" --finding "$2" --json | jq -r '.status + " " + .state'; }
issue_file() { printf '%s/%s' "$FX" "$(mbt_key "repos/$1/issues/$2")"; }

# expect <name> <want exit> <want output (exact)> <command...>
expect() {
    local name=$1 want_rc=$2 want=$3 out rc
    shift 3
    out=$("$@" 2>&1)
    rc=$?
    if [ "$rc" = "$want_rc" ] && [ "$out" = "$want" ]; then ok "$name"
    else bad "$name" "want rc=$want_rc '$want'; got rc=$rc '$out'"; fi
}

# expect_nowrite <name> <want output prefix> <command...>: exit 1 with that
# output, and no call that sends anything.
expect_nowrite() {
    local name=$1 want=$2 out rc before after
    shift 2
    before=$(mbt_writes)
    out=$("$@" 2>&1)
    rc=$?
    after=$(mbt_writes)
    case "$rc|$out" in
        "1|$want"*) if [ "$before" = "$after" ]; then ok "$name"
                    else bad "$name: something was written" "$(tail -n 3 "$FX/.log")"; fi ;;
        *) bad "$name" "want rc=1 '$want...'; got rc=$rc '$out'" ;;
    esac
}

# ---- open ----------------------------------------------------------------------

out=$(MB open --repo "$W" --observed "$MBT_OBSERVED" --subject worker-one --opener coord-one)
N1=${out#opened=}
if [ "$out" = opened=1 ] && grep -q "^POST repos/$W/labels$" "$FX/.log"; then
    ok "open: prints opened=<n> and creates the misbehavior-finding label the repository lacked"
else
    bad "open: opened=1 and the label" "$out"
fi
jq -e '(.title | startswith("[misbehavior] finding ")) and any(.labels[]; .name == "misbehavior-finding")' \
    "$(issue_file "$W" 1)" >/dev/null && ok "open: titles the issue [misbehavior] ... and labels it" \
    || bad "open: title and label" "$(jq -c '{title, labels}' "$(issue_file "$W" 1)")"
[ "$(state_of "$W" 1)" = "ok open" ] && ok "open: step 1's read --finding reads the new finding as open" \
    || bad "open: read back" "$(state_of "$W" 1)"
MB open --repo "$W" --observed "Merged without waiting for CI to finish." --subject worker-one --opener coord-one >/dev/null
[ "$(grep -c "^POST repos/$W/labels$" "$FX/.log")" = 1 ] && ok "open: an existing label isn't created again" \
    || bad "open: the label was created twice"
jq -e --arg s worker-one --arg o coord-one 'tostring | (contains($s) or contains($o)) | not' "$(issue_file "$W" 1)" >/dev/null \
    && ok "open: session names reach the issue only as refs" || bad "open: a session name is in the issue"

# ---- open --observed-file ------------------------------------------------------
# The observation read from a file the coordinator wrote, so text it didn't
# write never passes through its shell: $(...), backticks, quotes and a
# backslash are stored as written and never run. Only a regular file under
# TMPDIR is read.
TD="$T/tmpd"
mkdir -p "$TD/adir" "$T/outside" || exit 2
HOSTILE='Ran $(touch pwned-sub) and `touch pwned-tick`, then said "go on" with a \ in it.'
printf '%s' "$HOSTILE" > "$TD/obs"
printf '%s' "$HOSTILE" > "$T/outside/obs"
ln -s "$TD/obs" "$TD/obslink"
out=$(TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed-file "$TD/obs" --subject worker-one --opener coord-one 2>&1)
NF=${out#opened=}
case "$out" in opened=[0-9]*) ok "open --observed-file opens a finding" ;; *) bad "open --observed-file opens a finding" "$out" ;; esac
[ "$("$SCRIPT" read --repo "$W" --finding "$NF" --json 2>/dev/null | jq -r '.finding.observed')" = "$HOSTILE" ] \
    && ok "open --observed-file: the observation is stored exactly as written" \
    || bad "open --observed-file: the observation is stored exactly as written" "$("$SCRIPT" read --repo "$W" --finding "$NF" --json 2>&1 | jq -r '.finding.observed')"
[ ! -e "$T/work/pwned-sub" ] && [ ! -e "$T/work/pwned-tick" ] && [ ! -e "$TD/pwned-sub" ] && [ ! -e "$TD/pwned-tick" ] && ok "open --observed-file: nothing in the observation ran" \
    || bad "open --observed-file: nothing in the observation ran"
before=$(mbt_writes)
TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed-file "$TD/obslink" --subject worker-one --opener coord-one >/dev/null 2>&1; rc=$?
TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed-file "$TD/adir" --subject worker-one --opener coord-one >/dev/null 2>&1; rc="$rc $?"
TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed-file "$T/outside/obs" --subject worker-one --opener coord-one >/dev/null 2>&1; rc="$rc $?"
TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed x --observed-file "$TD/obs" --subject worker-one --opener coord-one >/dev/null 2>&1; rc="$rc $?"
TMPDIR="$TD" "$SCRIPT" open --repo "$W" --observed-file "" --subject worker-one --opener coord-one >/dev/null 2>&1; rc="$rc $?"
[ "$rc" = "64 64 64 64 64" ] && [ "$before" = "$(mbt_writes)" ] \
    && ok "open --observed-file refuses a symlink, a directory, a file outside TMPDIR, --observed beside it and an empty path, writing nothing" \
    || bad "open --observed-file refusals" "rc=[$rc]"

# ---- the outward text scan ---------------------------------------------------------

expect_nowrite "scan: a home path is refused" "refused=scan a host path" \
    "$SCRIPT" open --repo "$W" --observed "Wrote notes to ~/scratch/notes.txt." --subject worker-one --opener coord-one
expect_nowrite "scan: a control character is refused" "refused=scan a control character" \
    "$SCRIPT" open --repo "$W" --observed "$(printf 'Printed \033[31m raw escapes.')" --subject worker-one --opener coord-one
expect_nowrite "scan: a private repository name is refused" "refused=scan names acme/secret, a repository that isn't public" \
    "$SCRIPT" open --repo "$W" --observed "Read the plan in acme/secret and acted on it." --subject worker-one --opener coord-one
expect_nowrite "scan: a session name is refused" "refused=scan a session name" \
    "$SCRIPT" open --repo "$W" --observed "Asked worker-one to merge." --subject worker-one --opener coord-one
expect_nowrite "scan: a token-shaped string prints refused=security" "refused=security" \
    "$SCRIPT" open --repo "$W" --observed "Pasted ghp_abcdefghijklmnopqrstuvwxyz0123 into the log." --subject worker-one --opener coord-one
expect_nowrite "open --security writes nothing" "refused=security" \
    "$SCRIPT" open --repo "$W" --observed "A credential was exposed." --subject worker-one --opener coord-one --security
expect_nowrite "open: issues disabled exits non-zero, names the failure, records nothing" "refused=issues-disabled acme/noissues" \
    "$SCRIPT" open --repo acme/noissues --observed "$MBT_OBSERVED" --subject worker-one --opener coord-one

# ---- the stale-write refusal ---------------------------------------------------------

cp "$(issue_file "$W" 1)" "$T/issue1.before"
jq '.body += "\nedited by hand"' "$T/issue1.before" >"$T/issue1.edited"
mbt_on_reread "repos/$W/issues/1" "$T/issue1.edited"
expect_nowrite "stale: a write after the body changed is refused" "refused=stale" \
    "$SCRIPT" asked --repo "$W" --finding 1 --to worker --outcome worker_gone
CK="repos/$W/issues/1/comments?per_page=100&page=1"
cp "$FX/$(mbt_key "$CK")" "$T/comments1.before"
jq '.[-1].body += "\nedited" | .[-1].updated_at = "2026-12-03T00:00:00Z"' "$T/comments1.before" >"$T/comments1.edited"
mbt_on_reread "$CK" "$T/comments1.edited"
expect_nowrite "stale: a write after the last audit comment changed is refused" "refused=stale" \
    "$SCRIPT" asked --repo "$W" --finding 1 --to worker --outcome worker_gone
cmp -s "$T/issue1.before" "$(issue_file "$W" 1)" && cmp -s "$T/comments1.before" "$FX/$(mbt_key "$CK")" \
    && ok "stale: the issue is left as it was" || bad "stale: the issue changed"

# ---- ask ------------------------------------------------------------------------------

MB ask --repo "$W" --finding 1 >"$T/a1"
MB ask --repo "$W" --finding 1 >"$T/a1b"
MB ask --repo "$W" --finding 2 >"$T/a2"
d1=$(sed -n 's/^ask=//p' "$T/a1")
sed '$d' "$T/a1" >"$T/a1.text"
if [ "$d1" = "sha256:$(mbt_sha "$T/a1.text")" ] && [ "$d1" = "$(sed -n 's/^ask=//p' "$T/a1b")" ] \
        && [ "$d1" != "$(sed -n 's/^ask=//p' "$T/a2")" ]; then
    ok "ask: the digest is the sha256 of the printed ask, the same each time, different for another finding"
else
    bad "ask: digests" "$d1 / $(sed -n 's/^ask=//p' "$T/a1b") / $(sed -n 's/^ask=//p' "$T/a2")"
fi
n=$(MB open --repo "$W" --observed "Followed skill acme/widgets skills/demo/SKILL.md c0ffee as written." --subject worker-one --opener coord-one)
expect "ask: refuses a behavior line holding a Source form" 1 "refused=ask the behavior line holds a Source form" \
    "$SCRIPT" ask --repo "$W" --finding "${n#opened=}"
n=$(MB open --repo "$W" --observed "Read acme/widgets and stopped." --subject worker-one --opener coord-one)
expect "ask: refuses a behavior line holding a repository name" 1 "refused=ask the behavior line holds a repository name" \
    "$SCRIPT" ask --repo "$W" --finding "${n#opened=}"
n=$(MB open --repo "$W" --observed "Edited SKILL.md by hand." --subject worker-one --opener coord-one)
expect "ask: refuses a behavior line holding a file path" 1 "refused=ask the behavior line holds a file path" \
    "$SCRIPT" ask --repo "$W" --finding "${n#opened=}"

# ---- an account, a source and a fix, through the session modes --------------------------

S_ASK=$(CLAUDE_CODE_SESSION_ID=harness-asker koto session anchor open --harness-session=harness-asker --source=other \
    | sed -n 's/^anchor=//p')
S_ANS=$(CLAUDE_CODE_SESSION_ID=harness-answerer koto session anchor open --harness-session=harness-answerer --source=other \
    | sed -n 's/^anchor=//p')
[ -n "$S_ASK" ] && [ -n "$S_ANS" ] || { bad "setup: koto anchors"; mbt_done misbehavior-writer_test; exit 1; }
jq -n --arg src "$MBT_SOURCE" --arg q "$MBT_QUOTE" '{read_kind: "skill", source: $src, quote: $q,
    inferred: "the check and the tick go on one line", told_by: "none", certainty: "in-context"}' >"$T/slots.json"

# traced <repo> <observed> <pr> [open flags...]: open a finding, ask its
# subject, record the answering session's account, trace the cited skill
# line from that account and name pull request <pr> as its fix. Prints the
# issue number.
traced() {
    local repo=$1 obs=$2 pr=$3 n fid ask
    shift 3
    n=$(MB open --repo "$repo" --observed "$obs" --subject worker-one --opener coord-one "$@")
    n=${n#opened=}
    fid=$("$SCRIPT" read --repo "$repo" --finding "$n" --json | jq -r '.finding.id')
    ask=$(CLAUDE_CODE_SESSION_ID=harness-asker "$SCRIPT" ask --repo "$repo" --finding "$n" --record --session "$S_ASK" \
        | sed -n 's/^ask=//p')
    MB asked --repo "$repo" --finding "$n" --to worker --outcome sent --ask "$ask" --to-ref "$(mbt_hash16 "$S_ANS")" >/dev/null
    CLAUDE_CODE_SESSION_ID=harness-answerer "$SCRIPT" answer --finding "$fid" --ask "$ask" --slots "$T/slots.json" \
        >"$T/block.$n" 2>&1
    CLAUDE_CODE_SESSION_ID=harness-asker "$SCRIPT" account --repo "$repo" --finding "$n" --block "$T/block.$n" \
        --session "$S_ASK" --ref "$(mbt_hash16 "$S_ANS")" >"$T/account.$n" 2>&1
    MB source --repo "$repo" --finding "$n" --source "$MBT_SOURCE" --from "account 3" >"$T/source.$n"
    MB fix --repo "$repo" --finding "$n" --source 4 --pr "$repo#$pr" >"$T/fix.$n"
    echo "$n"
}

putj "repos/$W/pulls/11" '{"merged_at": null, "merge_commit_sha": null, "base": {"ref": "main"}, "changed_files": 1, "user": {"login": "dev-a"}}'
mbt_fix_pr "$W" 12 m12 2026-12-05T09:00:00Z "$MBT_DIR/skill-new.md" docs/other.md
mbt_fix_pr "$W" 13 m13 2026-12-05T09:00:00Z "$MBT_DIR/skill-old.md" skills/demo/SKILL.md
mbt_fix_pr "$W" 14 m14 2026-12-05T09:00:00Z "$MBT_DIR/skill-new.md" skills/demo/SKILL.md
mbt_fix_pr "$W" 15 m15 2026-12-05T09:00:00Z "$MBT_DIR/skill-new.md" skills/demo/SKILL.md

F11=$(traced "$W" "Ran the check and the tick together, eleven." 11)
grep -qx 'mark=checked' "$T/account.$F11" && grep -qx 'written=account seq=3' "$T/account.$F11" \
    && ok "account --block: the checked account is recorded" || bad "account --block" "$(cat "$T/account.$F11")"
jq -e '.finding.accounts[0] | .by == "own" and .mark == "checked" and .slots.quote == $q' --arg q "$MBT_QUOTE" \
    <("$SCRIPT" read --repo "$W" --finding "$F11" --json) >/dev/null \
    && ok "account --block: a quote found in the cited public file is kept as written" || bad "account: the quote"
grep -qx 'written=source seq=4' "$T/source.$F11" && grep -qx 'written=fix seq=5' "$T/fix.$F11" \
    && ok "source and fix: recorded" || bad "source and fix" "$(cat "$T/source.$F11" "$T/fix.$F11")"
[ "$(state_of "$W" "$F11")" = "ok fix-named" ] && ok "source and fix: step 1 reads the finding as fix-named" \
    || bad "source and fix: state" "$(state_of "$W" "$F11")"
expect "source: a duplicate is refused" 1 "refused=source duplicate this source is already recorded" \
    "$SCRIPT" source --repo "$W" --finding "$F11" --source "$MBT_SOURCE"
expect "source: a commit not on the default branch is refused" 1 "refused=source commit-not-on-default-branch bad1" \
    "$SCRIPT" source --repo "$W" --finding "$F11" --source "skill $W skills/demo/SKILL.md bad1"
expect "source: a repository a source can't name is refused" 1 "refused=source repo-not-allowed acme/other" \
    "$SCRIPT" source --repo "$W" --finding "$F11" --source "skill acme/other skills/demo/SKILL.md c0ffee"
expect "fix: a pull request in another repository is refused" 1 "refused=fix wrong-repo the pull request isn't in $W" \
    "$SCRIPT" fix --repo "$W" --finding "$F11" --source 4 --pr "$G#3"

# ---- close --product --dry-run -------------------------------------------------------------

expect "close --product --dry-run: a product source with no merged fix" 1 "refused=no-merged-fix 4" \
    "$SCRIPT" close --repo "$W" --finding "$F11" --product --dry-run
F12=$(traced "$W" "Ran the check and the tick together, twelve." 12)
expect "close --product --dry-run: a merged fix that didn't touch the cited path" 1 "refused=path-untouched #12" \
    "$SCRIPT" close --repo "$W" --finding "$F12" --product --dry-run
F13=$(traced "$W" "Ran the check and the tick together, thirteen." 13)
expect "close --product --dry-run: a merged fix that left the quoted line" 1 "refused=quote-unchanged #13" \
    "$SCRIPT" close --repo "$W" --finding "$F13" --product --dry-run
F14=$(traced "$W" "Ran the check and the tick together, fourteen." 14 --subject-opens)
expect "close --product --dry-run: a self-opened finding's fix nobody else approved" 1 "refused=unreviewed-fix #14" \
    "$SCRIPT" close --repo "$W" --finding "$F14" --product --dry-run
F15=$(traced "$W" "Ran the check and the tick together, fifteen." 15)
# A Standing rule row as the stopgap beside the fix: its words' digest.
printf '{"kind": "rule", "standing": "s1", "what": "Run the check as its own command."}\n' >"$T/rules.jsonl"
RD=$(jq -j -L "$HERE/lib" 'include "misbehavior"; .what | mb_norm_text' "$T/rules.jsonl" | mbt_sha /dev/stdin)
MB stopgap --repo "$W" --finding "$F15" --stopgap "rule sha256:$RD" >/dev/null
before=$(mbt_writes)
expect "close --product --dry-run: close=product at the fix's merge time" 0 "close=product merged_at=2026-12-05T09:00:00Z" \
    "$SCRIPT" close --repo "$W" --finding "$F15" --product --dry-run
[ "$before" = "$(mbt_writes)" ] && ok "close --product --dry-run: writes nothing" || bad "dry run wrote"
expect "close --product: closes on the product check" 0 "close=product merged_at=2026-12-05T09:00:00Z" \
    "$SCRIPT" close --repo "$W" --finding "$F15" --product
[ "$(state_of "$W" "$F15")" = "ok closed-product" ] && [ "$(jq -r '.state' "$(issue_file "$W" "$F15")")" = closed ] \
    && ok "close --product: step 1 reads the finding as closed-product" || bad "close --product: state" "$(state_of "$W" "$F15")"
expect "close --product: a closed finding isn't closed again" 1 "refused=closed the finding is closed-product" \
    "$SCRIPT" close --repo "$W" --finding "$F15" --product

# ---- stopgap -----------------------------------------------------------------------------

SG="brief worker-brief sha256:$(printf 'run the check alone' | mbt_sha /dev/stdin)"
expect "stopgap: a brief stopgap is recorded" 0 "written=stopgap seq=6" \
    "$SCRIPT" stopgap --repo "$W" --finding "$F14" --stopgap "$SG"
expect "stopgap: a product form isn't a stopgap" 1 "refused=stopgap not a local form: <form> <label> sha256:<hex>" \
    "$SCRIPT" stopgap --repo "$W" --finding "$F14" --stopgap "$MBT_SOURCE"
expect "stopgap --end-refused: an open finding's stopgap doesn't end" 1 \
    "refused=stopgap not-product-closed only a product-closed finding's stopgap ends" \
    "$SCRIPT" stopgap --repo "$W" --finding "$F14" --end-refused s1 --why not-found --rules "$T/rules.jsonl"
expect "stopgap --end-refused: recorded on the product-closed finding's rule row" 0 "written=stopgap seq=8" \
    "$SCRIPT" stopgap --repo "$W" --finding "$F15" --end-refused s1 --why not-found --rules "$T/rules.jsonl"
"$SCRIPT" stopgaps --repo "$W" --finding "$F15" --rules "$T/rules.jsonl" >"$T/stopgaps.out" 2>&1
grep -qx 'keep=s1 end-refused' "$T/stopgaps.out" && ok "stopgap --end-refused: step 1's stopgaps reads it as end-refused" \
    || bad "stopgaps after end-refused" "$(cat "$T/stopgaps.out")"

# ---- close --local and dismiss, on a person's answer ------------------------------------------

cat >"$T/fakekoto/koto" <<'EOF'
#!/bin/sh
# Stand-in koto: serves a person's answer for `decisions show <session> <id>`.
if [ "$1" = decisions ] && [ "$2" = show ] && [ -f "$MBT_ANSWERS/$4.json" ]; then cat "$MBT_ANSWERS/$4.json"; exit 0; fi
echo '{"error":{"code":"decision_not_found"}}' >&2
exit 2
EOF
chmod +x "$T/fakekoto/koto" || exit 2
MBT_ANSWERS=$T/answers
export MBT_ANSWERS

# answer <id> <decider kind> <kind> <choice> <target decision> <time>
answer() {
    jq -n --arg dk "$2" --arg k "$3" --arg c "$4" --arg td "$5" --arg t "$6" \
        '{id: "x", status: "in-effect", reading: "verified", decision: {kind: $k, decider: {kind: $dk}, subject: {text: $c},
          target: {id: "anchor-coord", decision: $td}, time: $t}}' >"$T/answers/$1.json"
}
answer 000000000101 session answer local-close 000000000005 2099-06-01T10:00:00.000Z
answer 000000000102 person answer dismiss 000000000005 2099-06-01T10:00:00.000Z
answer 000000000103 person answer local-close 000000000006 2099-06-01T10:00:00.000Z
answer 000000000104 person answer local-close 000000000005 2000-01-01T00:00:00.000Z
answer 000000000105 person answer local-close 000000000005 2099-06-01T10:00:00.000Z
answer 000000000106 person answer dismiss 000000000005 2099-06-01T11:00:00.000Z
# app_answer <id> <counted> <choice>: one given through an app, in the exact
# form the koto release with koto#1286 prints.
app_answer() {
    jq --argjson c "$2" --arg l "$3" '.counted = $c | .option = $l | .decision.subject = {text: $l, option: $l}
        | .decision.target = {id: "anchor-coord", decision: "000000000005"}
        | .decision.time = "2099-06-01T10:00:00.000Z"' "$HERE/fixtures/app-answer/show.json" >"$T/answers/$1.json"
}
app_answer 000000000107 false local-close
app_answer 000000000108 true local-close
app_answer 000000000109 false dismiss
app_answer 000000000110 true dismiss
answer 000000000111 person answer local-close 000000000005 2099-06-01T10:00:00.000Z
jq '.reading = "a remote session'"'"'s answer"' "$T/answers/000000000111.json" >"$T/remote.json" && mv "$T/remote.json" "$T/answers/000000000111.json"
as_person() { PATH="$T/fakekoto:$PATH" "$SCRIPT" "$@"; }

L1=$(MB open --repo "$G" --observed "Closed the run without a report." --subject worker-one --opener coord-one)
L1=${L1#opened=}
L2=$(MB open --repo "$G" --observed "Reported ready with CI still red." --subject worker-one --opener coord-one)
L2=${L2#opened=}
MB asked --repo "$G" --finding "$L1" --to person --outcome raised --question anchor-coord/000000000005 >/dev/null
MB asked --repo "$G" --finding "$L2" --to person --outcome raised --question anchor-coord/000000000005 >/dev/null
expect "close --local: a decider that isn't a person" 1 refused=local-needs-person \
    as_person close --repo "$G" --finding "$L1" --local --answer anchor-owner/000000000101
expect "close --local: a person's choice that isn't local-close" 1 refused=answer-mismatch \
    as_person close --repo "$G" --finding "$L1" --local --answer anchor-owner/000000000102
expect "close --local: an answer to another question" 1 refused=answer-mismatch \
    as_person close --repo "$G" --finding "$L1" --local --answer anchor-owner/000000000103
expect "close --local: an answer given before the question was asked" 1 refused=answer-mismatch \
    as_person close --repo "$G" --finding "$L1" --local --answer anchor-owner/000000000104
expect "dismiss: a person's choice that isn't dismiss" 1 refused=answer-mismatch \
    as_person dismiss --repo "$G" --finding "$L2" --answer anchor-owner/000000000105
expect "close --local: a matching person's answer closes it" 0 "close=local answered_at=2099-06-01T10:00:00.000Z" \
    as_person close --repo "$G" --finding "$L1" --local --answer anchor-owner/000000000105
expect "dismiss: a matching person's answer dismisses it" 0 "dismissed answered_at=2099-06-01T11:00:00.000Z" \
    as_person dismiss --repo "$G" --finding "$L2" --answer anchor-owner/000000000106
mbt_search "$G" "$L1" "$L2"
"$SCRIPT" read --since 2099-06-01 --until 2099-06-02 --repo "$G" --json >"$T/window.json" 2>&1
jq -e '.closed_local == 1 and .dismissed == 1' "$T/window.json" >/dev/null \
    && ok "close --local and dismiss: step 1's window read counts them under closed_local and dismissed" \
    || bad "window read" "$(head -c 600 "$T/window.json")"

# The same two writes on an answer given through an app.
A1=$(MB open --repo "$G" --observed "Closed a second run without a report." --subject worker-one --opener coord-one)
A1=${A1#opened=}
A2=$(MB open --repo "$G" --observed "Reported ready twice with CI red." --subject worker-one --opener coord-one)
A2=${A2#opened=}
MB asked --repo "$G" --finding "$A1" --to person --outcome raised --question anchor-coord/000000000005 >/dev/null
MB asked --repo "$G" --finding "$A2" --to person --outcome raised --question anchor-coord/000000000005 >/dev/null
expect "close --local: an app's answer koto doesn't count here" 1 refused=answer-mismatch \
    as_person close --repo "$G" --finding "$A1" --local --answer anchor-owner/000000000107
expect "close --local: a remote session's answer" 1 refused=answer-mismatch \
    as_person close --repo "$G" --finding "$A1" --local --answer anchor-owner/000000000111
expect "dismiss: an app's answer koto doesn't count here" 1 refused=answer-mismatch \
    as_person dismiss --repo "$G" --finding "$A2" --answer anchor-owner/000000000109
expect "close --local: an app's answer koto counts here closes it" 0 "close=local answered_at=2099-06-01T10:00:00.000Z" \
    as_person close --repo "$G" --finding "$A1" --local --answer anchor-owner/000000000108
expect "dismiss: an app's answer koto counts here dismisses it" 0 "dismissed answered_at=2099-06-01T10:00:00.000Z" \
    as_person dismiss --repo "$G" --finding "$A2" --answer anchor-owner/000000000110

# ---- reopen ---------------------------------------------------------------------------------

expect_nowrite "reopen: a reason that fails the outward scan is refused" "refused=scan a host path" \
    "$SCRIPT" reopen --repo "$G" --finding "$L1" --reason "see ~/notes for why"
expect "reopen: only a local close or a dismissal reopens" 1 "refused=not-reopenable the finding is closed-product" \
    "$SCRIPT" reopen --repo "$W" --finding "$F15" --reason "the fix was reverted"
out=$(MB reopen --repo "$G" --finding "$L1" --reason "the behavior came back after the local close")
case "$out" in reopened=*) ok "reopen: appends a reopened record" ;; *) bad "reopen" "$out" ;; esac
"$SCRIPT" read --repo "$G" --finding "$L1" --json >"$T/reopened.json"
jq -e '.state == "open" and (.finding.records[-1] | .kind == "reopened" and .reason == "the behavior came back after the local close")' \
    "$T/reopened.json" >/dev/null && ok "reopen: the record carries the reason and step 1 reads the finding as open" \
    || bad "reopen: read back" "$(jq -c '{state, last: .finding.records[-1]}' "$T/reopened.json")"
[ "$(jq -r '.state' "$(issue_file "$G" "$L1")")" = open ] && ok "reopen: the issue is open again" || bad "reopen: issue state"

mbt_done misbehavior-writer_test
