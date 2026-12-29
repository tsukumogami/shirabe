#!/usr/bin/env bash
# roadmap-held_test.sh -- roadmap-held.sh, the roadmap's own held pull
# request, against the coordinate gh and koto stand-ins with the held scripts
# stood in (HELD_SCRIPTS_DIR). No case reaches GitHub.
#
# Covers:
#   take: the setting off, a roadmap with no issue, and a discipline run are
#     held=off with no held script called; on, held-open.sh runs on the
#     roadmap's issue and docs/roadmap-<n>, and coord/held.json maps the issue
#     to its pull request; run again it passes the reuse through; held-open's
#     exit 3 or 4 declines (3) with its next= and writes nothing; its failure
#     is 2; an issue outside the roadmap's repository is refused (2) before
#     any held script runs; --seal prints one token sealed to
#     roadmap_held_take, the detail in coord/roadmap_held.json.
#   check: held=ok on an open, linked pull request the race check keeps; the
#     setting changed (9) both ways; closed (6), merged (7), no longer linked
#     (8, a via=roadmap line not counting), held-check's withdraw and its 3
#     declined (3, yielded_to= passed through), a failed read (2, nothing
#     written); a declined token under --seal writes failure_reason.
#   refresh: a current head calls nothing; a behind one is merged into
#     through update-branch pinned to the head read, run again changing
#     nothing; a head that doesn't move is 11 (check: refresh=pending, ok); a
#     422 is 4 naming the pull request; a 403 is 2 naming the access.
#   close-out: an open milestone refuses (4, blocker= per milestone) with
#     nothing written; with every milestone closing it commits the Done move
#     ("Mark the roadmap done", the frontmatter and the Status line only),
#     checks the diff is exactly that, marks the pull request ready and, with
#     merge:permit, merges it through merge-exec.sh (stood in, in a
#     localized plugin tree) at the checked head with the fixed message, and
#     marks it merged once it reads merged (held=merged); run again after the
#     merge it reads held=merged with no second write; without the grant,
#     with the merge refused, with merge-exec's verdict refusing, or with the
#     pull request not reading merged after the call, 10 naming why; a head
#     carrying another change, or a diff with another file, refuses (4); a
#     branch moved under the Done commit, a Done commit that fails, and a
#     merge whose mark fails are each 5, and run again each finishes; a
#     refresh that doesn't land in the wait is 11, with no Done commit;
#     merged before the close-out with the roadmap not Done is 7.
#   back to draft: check on a ready pull request whose head carries Done
#     while a milestone on the default branch reopened makes it a draft
#     before the revert commit ("Return the roadmap to active") and reads
#     held=ok with draft=back; a draft still carrying Done gets the revert
#     alone; a head carrying Done with every milestone closing is left as it
#     is; a failed revert is 5.
#   sub-issues: an open sub-issue of the roadmap's issue refuses the
#     close-out (4), naming it and its own open closing pull request (not the
#     roadmap's via=roadmap line), with nothing written; every sub-issue
#     closed lets it go on.
#   hand-back: refuses (4) listing each verdict-owed row and each side effect
#     in flight, held=clear (0) on a clear record, making no GitHub call and
#     calling no held script; with nothing held (the setting off and none
#     recorded, or no issue) held=clear without reading the record; --seal
#     seals to roadmap_hand_back.
#   every case: no title, body or commit message carries a marker, a tool's
#     name or the session's id.
#
# Usage: bash skills/coordinate/scripts/roadmap-held_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
CL="$HERE/coord-log.sh"
# merge_standin <path> <dir>: a stand-in merge-exec.sh. It logs its arguments
# to <dir>/merge-exec.calls and its message file to <dir>/merge-exec.msg. With
# <dir>/merge-exec.out it prints that line; otherwise it makes the one merge
# call on the gh stand-in and prints merge-exec's line for the result.
merge_standin() {
    cat > "$1" <<EOS
#!/usr/bin/env bash
echo "\$1 \$2 \$3" >> "$2/merge-exec.calls"
cat "\$4" > "$2/merge-exec.msg"
if [ -f "$2/merge-exec.out" ]; then cat "$2/merge-exec.out"; exit 0; fi
if gh pr merge "\$2" --repo "\$1" --squash --match-head-commit "\$3" > /dev/null < /dev/null; then
    echo "merge-called:squash:\$3"
else
    echo "merge-refused:not-merged:merge-call-failed"
fi
EOS
    chmod +x "$1"
}

# roadmap-held.sh runs from a localized plugin tree whose merge-exec.sh is the
# stand-in: the script always takes the sibling skill's merge-exec.sh.
REPO_ROOT=$(cd "$HERE/../../.." && pwd)
PLUG="$T/plugin"
mkdir -p "$PLUG/skills/coordinate/scripts" "$PLUG/skills/execute/scripts"
for e in "$REPO_ROOT"/* "$REPO_ROOT"/.[a-z]*; do [ "${e##*/}" = skills ] || ln -s "$e" "$PLUG/${e##*/}"; done
for e in "$REPO_ROOT"/skills/*; do case "${e##*/}" in coordinate|execute) ;; *) ln -s "$e" "$PLUG/skills/${e##*/}" ;; esac; done
for e in "$REPO_ROOT"/skills/coordinate/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$PLUG/skills/coordinate/${e##*/}"; done
for e in "$REPO_ROOT"/skills/coordinate/scripts/*; do ln -s "$e" "$PLUG/skills/coordinate/scripts/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$PLUG/skills/execute/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/scripts/*; do [ "${e##*/}" = merge-exec.sh ] || ln -s "$e" "$PLUG/skills/execute/scripts/${e##*/}"; done
MX="$T/mx"
mkdir -p "$MX"
merge_standin "$PLUG/skills/execute/scripts/merge-exec.sh" "$MX"
RH="$PLUG/skills/coordinate/scripts/roadmap-held.sh"

# The held scripts, stood in: each logs its arguments to $FX/calls, prints
# $FX/<name>.out and exits with $FX/<name>.rc (0 and nothing when absent).
# Called with --issue <owner/repo#n>, it prints $FX/<name>.<n>.out instead
# when that file is there (stand_for).
FX="$T/held"
mkdir -p "$FX"
for s in held-open held-read held-check held-mark; do
    cat > "$FX/$s.sh" <<EOS
#!/usr/bin/env bash
echo "$s \$*" >> "$FX/calls"
n=
while [ \$# -gt 0 ]; do [ "\$1" = --issue ] && n=\${2##*#}; shift; done
if [ -n "\$n" ] && [ -f "$FX/$s.\$n.out" ]; then cat "$FX/$s.\$n.out"; exit 0; fi
[ -f "$FX/$s.out" ] && cat "$FX/$s.out"
exit "\$(cat "$FX/$s.rc" 2>/dev/null || echo 0)"
EOS
done
export HELD_SCRIPTS_DIR="$FX"
stand() { # stand <script> <rc> [<output>]
    echo "$2" > "$FX/$1.rc"
    printf '%s' "${3-}" > "$FX/$1.out"
}
stand_for() { printf '%s' "$3" > "$FX/$1.$2.out"; } # stand_for <script> <issue n> <output>
held_calls() { grep -c -- "$1" "$FX/calls" 2>/dev/null || true; }
ctx() { cat "$KOTO_STORE/context/$S/$1" 2>/dev/null; }
put() { printf '%s' "$2" > "$T/put"; koto context add "$S" "$1" --from-file "$T/put" > /dev/null; }

RP=docs/roadmaps/ROADMAP-plugin-system.md
S=coordinate-roadmap-plugin-system-20260926T080000Z
roadmap() { # roadmap <status> <ms1> <ms2>
    printf -- '---\nschema: roadmap/v3\nstatus: %s\nissue: acme/widgets#100\n---\n\n# ROADMAP: plugin system\n\n## Status\n\n%s\n\n## Milestones\n\n### Milestone 1: Loader\n**Issue:** acme/widgets#101\n**Dependencies:** None\n**Status:** %s\n\n### Milestone 2: Registry\n**Issue:** acme/widgets#102\n**Dependencies:** Milestone 1\n**Status:** %s\n' "$1" "$1" "$2" "$3"
}
file_at() { db '.files["acme/widgets"][$k] = $t' --arg k "$1:$2" --arg t "$3"; }
pr_add() { # pr_add <n> <state> <draft> [<head-branch>]
    db '.prs += [{repo: "acme/widgets", number: $n, title: "Plugin system", state: $s,
        body: "Closes #100.\n\nThe description is written when there is work to show.\n", isDraft: $d,
        isCrossRepository: false, baseRefName: "main", headRefName: $h, headRefOid: $o, author: "coord", editor: null}]
        | .branches["acme/widgets"][$h] = $o | .history["acme/widgets"] = [$m]' \
        --argjson n "$1" --arg s "$2" --argjson d "$3" --arg h "${4:-docs/roadmap-100}" --arg o "$SHA_HEAD" --arg m "$SHA_MAIN"
}
# behind: the held head no longer has the default branch's tip in its history.
behind() { db 'del(.history)'; }
writes() { grep -E '^(issue|pr) (edit|create|close|ready|merge)|--method (POST|PATCH|PUT|DELETE)' "$GH_DB.calls"; }
# fresh [<scope>]: a new run, the setting on, the roadmap's issue stored.
fresh() {
    rm -rf "$KOTO_STORE/sessions/$S" "$KOTO_STORE/context/$S"
    : > "$FX/calls"; rm -f "$FX"/*.out "$FX"/*.rc
    rm -f "$MX"/merge-exec.*
    db_init
    file_at main "$RP" "$(roadmap Active Done 'In progress')"
    found_session "$S" "$(roadmap_vars plugin-system)"
    seed_session "$S" "$(record_json roadmap plugin-system)"
    put coord/roadmap_issue acme/widgets#100
    export SHIRABE_HELD_PR=on
}
run() { bash "$RH" "$@" --session "$S" > "$T/out" 2> "$T/err"; RC=$?; }
out() { sed -n "s/^$1=//p" "$T/out" | sed -n 1p; }
OPENED='pr=acme/widgets#200
url=https://github.com/acme/widgets/pull/200
state=held
'
# held: the take has recorded #200 for the roadmap's issue, in the run and in
# its fleet's record, which the real held-body.sh reads.
HF=0123456789abcdef0123456789abcdef
held() {
    put coord/held.json '{"acme/widgets#100":"acme/widgets#200"}'
    put fleet_id "$HF"
    mkdir -p "$KOTO_STORE/context/fleet-$HF/held/acme/widgets"
    jq -nc '{branch: "docs/roadmap-100", issue: "acme/widgets#100", number: 200, plan: null, repo: "acme/widgets", state: "held"}' \
        > "$KOTO_STORE/context/fleet-$HF/held/acme/widgets/200.json"
}
LINKED='holder=mine
pr=acme/widgets#200 class=mine silent=no
'

echo "== take =="
fresh
export SHIRABE_HELD_PR=off
run take
eq "the setting off is held=off, exit 0" "0 off" "$RC $(out held)"
eq "  ... and calls no held script" 0 "$(held_calls held-)"
unset SHIRABE_HELD_PR
run take
eq "the setting unset is held=off too" "0 off" "$RC $(out held)"
export SHIRABE_HELD_PR=maybe
for sub in take check; do
    run "$sub"
    eq "an unreadable setting stops $sub: exit 2, no held script called" "2 0" "$RC $(held_calls held-)"
done
export SHIRABE_HELD_PR=on
put coord/roadmap_issue none
run take
eq "a roadmap that names no issue is held=off" "0 off 0" "$RC $(out held) $(held_calls held-)"

fresh
stand held-open 0 "$OPENED"
run take
eq "take opens the held pull request: held=taken, exit 0" "0 taken acme/widgets#200" "$RC $(out held) $(out pr)"
eq "  ... through held-open.sh on the roadmap's issue and docs/roadmap-100" 1 \
    "$(held_calls "^held-open --issue acme/widgets#100 --branch docs/roadmap-100 --next-name --session $S$")"
eq "  ... and coord/held.json maps the issue to it" '{"acme/widgets#100":"acme/widgets#200"}' "$(ctx coord/held.json | jq -c .)"
eq "  ... printing its url" https://github.com/acme/widgets/pull/200 "$(out url)"
put coord/held.json '{"acme/widgets#101":"acme/widgets#201"}'
run take
eq "take resumes: run again it passes held-open's reuse through" "0 taken" "$RC $(out held)"
eq "  ... keeping a milestone's entry beside the roadmap's" '{"acme/widgets#101":"acme/widgets#201","acme/widgets#100":"acme/widgets#200"}' \
    "$(ctx coord/held.json | jq -c .)"
eq "  ... and makes no GitHub write of its own" "" "$(writes)"

for rc in 3 4; do
    fresh
    stand held-open "$rc" 'yielded_to=acme/widgets#150
next=acme/widgets#150 holds acme/widgets#100; take another roadmap
'
    run take
    eq "held-open exit $rc declines: exit 3, held=declined" "3 declined" "$RC $(out held)"
    eq "  ... passing yielded_to and next through" "acme/widgets#150|acme/widgets#150 holds acme/widgets#100; take another roadmap" "$(out yielded_to)|$(out next)"
    eq "  ... and writes nothing to coord/held.json" "" "$(ctx coord/held.json)"
done
fresh
stand held-open 2 'next=check gh and tick again
'
run take
eq "a held-open failure is exit 2, with its next=" "2 check gh and tick again" "$RC $(out next)"
eq "  ... and nothing recorded" "" "$(ctx coord/held.json)"
fresh
put coord/roadmap_issue acme/gadgets#100
run take
eq "an issue outside the roadmap's repository is refused (2)" 2 "$RC"
eq "  ... before any held script runs" 0 "$(held_calls held-)"
put coord/roadmap_issue 'acme/widgets#1x'
run take
eq "an issue that isn't owner/repo#n is refused (2)" "2 0" "$RC $(held_calls held-)"

fresh
stand held-open 0 "$OPENED"
log_to "$S" take_roadmap_write roadmap_held_take
run take --seal
TOK=$(cat "$T/out")
eq "--seal prints one sealed token" "held-taken acme/widgets/200" "${TOK% sealed:*}"
bash "$CL" check --session "$S" --state roadmap_held_take --sealed "$TOK" > /dev/null \
    && ok "  ... sealed to roadmap_held_take" || bad "  ... sealed to roadmap_held_take" "$TOK"
eq "  ... the lines on stderr" taken "$(sed -n 's/^held=//p' "$T/err")"
eq "  ... and the detail in coord/roadmap_held.json" "take held-taken" "$(ctx coord/roadmap_held.json | jq -r '"\(.subcommand) \(.verdict)"')"

# The command gate's form: one script, sealed and routed, with no shell
# variable carrying the token between two commands.
fresh
stand held-open 0 "$OPENED"
log_to "$S" take_roadmap_write roadmap_held_take
run take --verdict
eq "--verdict exits with coord-verdict.sh's code for held-taken" 111 "$RC"
eq "  ... and leaves the detail in coord/roadmap_held.json" "take held-taken" "$(ctx coord/roadmap_held.json | jq -r '"\(.subcommand) \(.verdict)"')"
fresh
put coord/roadmap_issue acme/gadgets#100
log_to "$S" take_roadmap_write roadmap_held_take
run take --verdict
eq "--verdict keeps a refused read's 2, unsealed" 2 "$RC"

echo "== discipline =="
SD=coordinate-discipline-ci-health-20260926T070000Z
found_session "$SD" "$(discipline_vars ci-health)"
bash "$RH" take --session "$SD" > "$T/out" 2>&1; RC=$?
eq "a discipline run has nothing to hold" "0 off" "$RC $(out held)"
bash "$RH" check --session "$SD" > "$T/out" 2>&1; RC=$?
eq "  ... nor to check" "0 off" "$RC $(out held)"

echo "== check =="
fresh; held; pr_add 200 OPEN true
stand held-read 0 "$LINKED"
run check
eq "check reads ok on an open, linked pull request" "0 ok acme/widgets#200" "$RC $(out held) $(out pr)"
eq "  ... reading the roadmap's issue and the race check" "1 1" \
    "$(held_calls "^held-read --issue acme/widgets#100 --session $S$") $(held_calls "^held-check --pr acme/widgets#200 --session $S$")"
put coord/roadmap_issue none
run check
eq "a roadmap with no issue checks held=off" "0 off" "$RC $(out held)"

fresh; held; pr_add 200 OPEN true
export SHIRABE_HELD_PR=off
run check
eq "a pull request recorded while the setting now reads off: 9" "9 setting-changed" "$RC $(out held)"
case "$(out next)" in *"acme/widgets#200"*) ok "  ... next= names it" ;; *) bad "  ... next= names it" "$(cat "$T/out")" ;; esac
eq "  ... with nothing read on GitHub" "" "$(cat "$GH_DB.calls")"
rm -rf "$KOTO_STORE/context/$S/coord/held.json"
run check
eq "the setting off with nothing recorded is held=off" "0 off" "$RC $(out held)"
export SHIRABE_HELD_PR=on
run check
eq "the setting on with nothing recorded: 9" "9 setting-changed" "$RC $(out held)"

fresh; held; pr_add 200 CLOSED true
run check
eq "a closed pull request: 6" "6 closed" "$RC $(out held)"
fresh; held; pr_add 200 MERGED true
run check
eq "a pull request merged before close-out: 7" "7 merged-early" "$RC $(out held)"
eq "  ... with no held read" 0 "$(held_calls held-read)"
fresh; held; pr_add 200 OPEN true
stand held-read 0 'holder=free
'
run check
eq "an open pull request no longer closing the issue: 8" "8 unlinked" "$RC $(out held)"
case "$(out next)" in *'"Closes #100"'*) ok "  ... next= names the closing line to restore" ;; *) bad "  ... next= names the closing line to restore" "$(cat "$T/out")" ;; esac
stand held-read 0 'holder=mine
pr=acme/widgets#200 class=mine silent=no via=roadmap
'
run check
eq "  ... a via=roadmap line doesn't count as linked" 8 "$RC"
eq "  ... and no race check ran" 0 "$(held_calls held-check)"

fresh; held; pr_add 200 OPEN true
stand held-read 0 "$LINKED"
stand held-check 4 'state=withdrawn
yielded_to=acme/widgets#150
next=acme/widgets#150 holds acme/widgets#100; hand the roadmap back
'
run check
eq "held-check's withdraw declines: 3" "3 declined acme/widgets#150" "$RC $(out held) $(out yielded_to)"
put coord/takes.json '[{"issue":"acme/widgets#100","action":"took","login":"coord","time":"t"}]'
run check
eq "  ... and the login is still owed back" took "$(ctx coord/takes.json | jq -r 'last | .action')"
stand held-check 4 'login=keep
state=withdrawn
yielded_to=acme/widgets#150
next=acme/widgets#150 holds acme/widgets#100; hand the roadmap back
'
run check
eq "a withdraw to the login's own pull request declines and keeps the login" "3 kept coord" "$RC $(ctx coord/takes.json | jq -r 'last | .action + " " + .login')"
stand held-check 3 'next=the record does not hold acme/widgets#200
'
run check
eq "held-check's 3 declines too" "3 declined" "$RC $(out held)"
stand held-check 2 'next=tick again
'
run check
eq "held-check's failure is 2" 2 "$RC"
rm -f "$FX/held-check.rc" "$FX/held-check.out"
stand held-read 2 'next=check gh and tick again
'
run check
eq "a failed held read is 2, with its next=" "2 check gh and tick again" "$RC $(out next)"
db '.fail = [{match: "pr view", rc: 1, stderr: "gh: HTTP 502"}]'
run check
eq "a failed pull request read is 2" 2 "$RC"
eq "  ... and nothing was written" "" "$(writes)"

fresh; held; pr_add 200 CLOSED true
log_to "$S" dispatch_check roadmap_held_check
run check --seal
TOK=$(cat "$T/out")
eq "a closed pull request seals held-closed" "held-closed acme/widgets/200" "${TOK% sealed:*}"
case "$(ctx failure_reason)" in "roadmap_held_check: https://github.com/acme/widgets/pull/200 was closed"*) ok "  ... and writes failure_reason" ;; *) bad "  ... and writes failure_reason" "$(ctx failure_reason)" ;; esac

echo "== refresh =="
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
fresh; held; pr_add 200 OPEN true
stand held-read 0 "$LINKED"
run check
eq "a held head that has the default branch is current: no update-branch" "0 ok $SHA_HEAD" "$RC $(out held) $(out refreshed)"
eq "  ... and nothing written" "" "$(writes)"
behind
run check
NEW=$(jq -r '.prs[] | select(.number == 200) | .headRefOid' "$GH_DB")
eq "a behind head is merged into through update-branch, and check reads ok" "0 ok $NEW" "$RC $(out held) $(out refreshed)"
eq "  ... pinned to the head it read" 1 "$(grep -c "^api repos/acme/widgets/pulls/200/update-branch --method PUT -f expected_head_sha=$SHA_HEAD\$\|^api --method PUT repos/acme/widgets/pulls/200/update-branch -f expected_head_sha=$SHA_HEAD\$" "$GH_DB.calls")"
eq "  ... a merge: the new head's parents are the old head and the default branch's tip" "$SHA_HEAD $SHA_MAIN" "$(jq -r --arg s "$NEW" '.commits[$s].parents | join(" ")' "$GH_DB")"
run refresh
eq "refresh run again on a current head changes nothing" "0 refreshed $NEW 1" "$RC $(out held) $(out refreshed) $(grep -c update-branch "$GH_DB.calls")"
fresh; held; pr_add 200 OPEN true; behind
stand held-read 0 "$LINKED"
db '.update_branch = "slow"'
run refresh
eq "a head that doesn't move in the wait: refresh exits 11" "11 refresh-pending" "$RC $(out held)"
case "$(out next)" in *"next check runs the refresh again"*) ok "  ... next= says the next check refreshes" ;; *) bad "  ... next= says the next check refreshes" "$(cat "$T/out")" ;; esac
run check
eq "  ... and check reads ok with refresh=pending" "0 ok pending" "$RC $(out held) $(out refresh)"
db 'del(.update_branch) | .fail = [{match: "update-branch", rc: 1, stderr: "gh: merge conflict between base and head (HTTP 422)"}]'
run check
eq "a 422 from update-branch is refused: 4, for a person" "4 blocked" "$RC $(out held)"
case "$(out next)" in *"https://github.com/acme/widgets/pull/200"*"no force push"*) ok "  ... next= names the pull request to restore" ;; *) bad "  ... next= names the pull request to restore" "$(cat "$T/out")" ;; esac
run refresh
eq "  ... refresh too" 4 "$RC"
db '.fail = [{match: "update-branch", rc: 1, stderr: "gh: Resource not accessible by integration (HTTP 403)"}]'
run refresh
eq "a 403 is exit 2" 2 "$RC"
case "$(out next)" in *"write access to contents and pull requests on acme/widgets"*) ok "  ... next= names the access the login needs" ;; *) bad "  ... next= names the access the login needs" "$(cat "$T/out")" ;; esac
eq "no call forces or rebases" "" "$(grep -iE 'force|rebase|\+refs' "$GH_DB.calls")"
bash "$RH" refresh --session "$S" --seal > /dev/null 2>&1; eq "refresh has no sealed form" 64 $?
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS

# A stand-in shirabe: `roadmap populate <file>` regenerates the file's Table:
# line from its milestones' Status lines, as the real one regenerates the
# table and graph, and fails while $T/populate.fail exists. Anything else goes
# to the host's shirabe, when there is one.
REAL_SHIRABE=$(command -v shirabe || true)
mkdir -p "$T/shbin"
cat > "$T/shbin/shirabe" <<EOS
#!/usr/bin/env bash
if [ "\${1-} \${2-}" = "roadmap populate" ]; then
    [ ! -e "$T/populate.fail" ] || { echo "the graph can't be drawn" >&2; exit 2; }
    awk 'NR == FNR { if (/^### /) t = \$2 substr(\$3, 1, length(\$3) - 1); if (/^\*\*Status:\*\* / && t != "") { s = s " " t "=" substr(\$0, 13); t = "" } next }
         /^Table:/ { print "Table:" s; next } { print }' "\$3" "\$3" > "\$3.new" && mv "\$3.new" "\$3"
    exit
fi
[ -n "$REAL_SHIRABE" ] && exec "$REAL_SHIRABE" "\$@"
exit 127
EOS
chmod +x "$T/shbin/shirabe"
PATH="$T/shbin:$PATH"

echo "== close-out =="
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
POST="$T/posture"
posture() { printf '#!/usr/bin/env bash\necho "readable merge:%s close:permit teardown:permit release:deny"\n' "$1" > "$POST"; }
export ROADMAP_HELD_POSTURE_BIN="$POST"
DONE_RM=$(roadmap Done Done Done)
closing() { # closing [<merge posture>]: every milestone closes, #200 held and drafted.
    fresh; held
    file_at main "$RP" "$(roadmap Active Done Done)"
    file_at docs/roadmap-100 "$RP" "$(roadmap Active Done Done)"
    pr_add 200 OPEN true
    db '.pr_files["acme/widgets#200"] = [$p]' --arg p "$RP"
    stand held-read 0 "$LINKED"
    posture "${1:-permit}"
}
workflow_files() { # the runs' workflows, on both branches; none starts on ready_for_review
    local b w
    for b in main docs/roadmap-100; do
        for w in gate ci unit docs old; do
            file_at "$b" ".github/workflows/$w.yml" $'on:\n  pull_request:\n    branches: [main]\n'
        done
    done
}
main_rm() { jq -r --arg k "main:$RP" '.files["acme/widgets"][$k]' "$GH_DB"; }
head_rm() { jq -r --arg k "docs/roadmap-100:$RP" '.files["acme/widgets"][$k]' "$GH_DB"; }
pr200() { jq -r ".prs[] | select(.number == 200) | $1" "$GH_DB"; }

closing
file_at main "$RP" "$(roadmap Active Done 'In progress')"
run close-out
eq "a milestone still open refuses the close-out: 4" "4 blocked" "$RC $(out held)"
eq "  ... naming it on a blocker= line" "Milestone 2 reads In progress" "$(out blocker)"
eq "  ... and nothing written" "" "$(writes)"

closing
run close-out
eq "every milestone closing, the grant on: close-out merges, held=merged" "0 merged" "$RC $(out held)"
eq "  ... the Done move is one commit with the fixed message" "Mark the roadmap done" "$(jq -r '[.commits[] | .message // empty] | join(",")' "$GH_DB")"
eq "  ... moving the frontmatter and the Status line, nothing else" "$DONE_RM" "$(main_rm)"
eq "  ... the pull request marked ready, then merged" "false MERGED" "$(pr200 .isDraft) $(pr200 .state)"
eq "  ... a squash merge pinned to the head it checked" 1 "$(grep -c "^pr merge 200 --repo acme/widgets --squash --match-head-commit $(pr200 .headRefOid)\$" "$GH_DB.calls")"
eq "  ... and the record marks it merged" 1 "$(held_calls "^held-mark --pr acme/widgets#200 --state merged --session $S$")"
eq "  ... through merge-exec.sh, given the repository, the pull request and that head" \
    "acme/widgets 200 $(pr200 .headRefOid)" "$(cat "$MX/merge-exec.calls")"
eq "  ... with the fixed message" "Mark the roadmap done" "$(cat "$MX/merge-exec.msg")"
eq "  ... its title a Conventional Commits one" "docs(roadmap): mark plugin-system done" "$(pr200 .title)"
printf '%s\n' "$(pr200 .body)" > "$T/pr-body.md"
PART1=$(sed '/^---$/,$d' "$T/pr-body.md")
case "$PART1" in *"Marks the plugin-system roadmap as done."*"Closes #100."*) ok "  ... its body describes the change and closes the roadmap's issue, above the ---" ;; *) bad "  ... its body describes the change and closes the roadmap's issue, above the ---" "$(cat "$T/pr-body.md")" ;; esac
eq "  ... with one --- line, and the opening text gone" "1 0" "$(grep -c '^---$' "$T/pr-body.md") $(grep -c 'description is written when' "$T/pr-body.md")"
eq "  ... written before it was marked ready" "edit ready" "$(sed -n -E 's/^pr (edit|ready) .*/\1/p' "$GH_DB.calls" | tr '\n' ' ' | sed 's/ $//')"
if command -v shirabe > /dev/null && shirabe validate --help 2>&1 | grep -q -- --pr-body; then
    shirabe validate --pr-body "$T/pr-body.md" --pr-title "$(pr200 .title)" > "$T/v" 2>&1 \
        && ok "  ... and shirabe validate passes both" || bad "  ... and shirabe validate passes both" "$(cat "$T/v")"
fi
rm -f "$MX/merge-exec.calls"
N=$(writes | wc -l | tr -d ' ')
run close-out
eq "run again after the merge: held=merged, no second write" "0 merged $N" "$RC $(out held) $(writes | wc -l | tr -d ' ')"
eq "  ... the record marked again, which it takes" 2 "$(held_calls '^held-mark ')"
eq "  ... and merge-exec.sh isn't called again" "" "$(cat "$MX/merge-exec.calls" 2>/dev/null)"

# Another session took the run over: nothing is marked ready or merged, the
# second time with the takeover coming after the pull request was made ready.
closing
FENCED='{"by":"coordinate-roadmap-plugin-system-20260926T115900Z"}'
log_ev "$S" session_superseded "$FENCED"
run close-out
eq "a run taken over marks nothing ready and merges nothing" "2 true OPEN" "$RC $(pr200 .isDraft) $(pr200 .state)"
case "$(cat "$T/err")" in *"coordinate-roadmap-plugin-system-20260926T115900Z has taken the run over"*) ok "  ... naming the run that holds it" ;; *) bad "  ... naming the run that holds it" "$(cat "$T/err")" ;; esac
closing
log_ev "$S" session_superseded "$FENCED"
LOGF="$KOTO_STORE/sessions/$S/koto-$S.state.jsonl"
tail -1 "$LOGF" > "$T/fence.line"; sed '$d' "$LOGF" > "$T/log" && cp "$T/log" "$LOGF"
printf '#!/usr/bin/env bash\ncat "%s" >> "%s"\necho "readable merge:permit close:permit teardown:permit release:deny"\n' "$T/fence.line" "$LOGF" > "$POST"
run close-out
eq "  ... nor when the takeover comes after it was made ready: no merge" "2 false OPEN" "$RC $(pr200 .isDraft) $(pr200 .state)"
eq "  ... merge-exec.sh never called" "" "$(cat "$MX/merge-exec.calls" 2>/dev/null)"

# merge-exec.sh's own verdict refuses: 10, naming the verdict; nothing marked.
closing
echo "merge-refused:not-mergeable:checks-pending" > "$MX/merge-exec.out"
run close-out
eq "merge-exec's verdict refusing: 10" "10 ready-waiting OPEN" "$RC $(out held) $(pr200 .state)"
case "$(out next)" in *"merge verdict reads not-mergeable:checks-pending"*) ok "  ... next= names the verdict" ;; *) bad "  ... next= names the verdict" "$(cat "$T/out")" ;; esac
eq "  ... not marked merged" 0 "$(held_calls '^held-mark ')"
# A pending verdict is a wait, not a person's merge: 11, and the close-out
# runs again. The live sequence: an edit's new run still going.
closing
echo "merge-refused:pending:checks" > "$MX/merge-exec.out"
run close-out
eq "merge-exec's verdict pending: 11, a wait, never ready-waiting" "11 refresh-pending OPEN" "$RC $(out held) $(pr200 .state)"
case "$(out next)" in *"checks are still running; the close-out runs again"*) ok "  ... next= says the close-out runs again" ;; *) bad "  ... next= says the close-out runs again" "$(cat "$T/out")" ;; esac
eq "  ... not marked merged" 0 "$(held_calls '^held-mark ')"
# merge-called with the pull request not reading merged: 10, nothing marked.
closing
echo "merge-called:squash:$SHA_HEAD" > "$MX/merge-exec.out"
run close-out
eq "merge-called but the pull request still open: 10" "10 ready-waiting" "$RC $(out held)"
case "$(out next)" in *"reads OPEN"*) ok "  ... next= says it doesn't read merged yet" ;; *) bad "  ... next= says it doesn't read merged yet" "$(cat "$T/out")" ;; esac
eq "  ... not marked merged" 0 "$(held_calls '^held-mark ')"
rm -f "$MX/merge-exec.out"

for g in confirm deny unread; do
    closing "$g"
    run close-out
    eq "the posture's merge:$g leaves it ready and waiting: 10" "10 ready-waiting false OPEN" "$RC $(out held) $(pr200 .isDraft) $(pr200 .state)"
done
case "$(out next)" in *"merge:unread"*"merges https://github.com/acme/widgets/pull/200"*) ok "  ... next= names the posture and the pull request" ;; *) bad "  ... next= names the posture and the pull request" "$(cat "$T/out")" ;; esac
eq "  ... the Done commit made once, the head already carrying it" 1 "$(jq '[.commits[] | select(.message == "Mark the roadmap done")] | length' "$GH_DB")"
posture permit
run close-out
eq "  ... and the grant on a later run merges it" "0 merged" "$RC $(out held)"
eq "  ... without a second Done commit" 1 "$(jq '[.commits[] | select(.message == "Mark the roadmap done")] | length' "$GH_DB")"


# Text a person wrote stays; a body with no --- gets the part below it.
closing confirm
db '(.prs[] | select(.number == 200)) |= (.title = "docs: close the plugin roadmap" | .body = "All of it shipped.\n\nCloses #100.\n\n---\n\nNotes.")'
run close-out
eq "a title and body someone wrote are left alone" "10 docs: close the plugin roadmap 0" "$RC $(pr200 .title) $(grep -c '^pr edit' "$GH_DB.calls")"
closing confirm
db '(.prs[] | select(.number == 200)).body = "All of it shipped.\n\nCloses #100."'
run close-out
eq "  ... and a body with no --- keeps its words above one" "All of it shipped.|Closes #100.|---|" "$(pr200 .body | awk 'NF && n++ < 3 { printf "%s|", $0 }')"
closing confirm
db '.fail = [{match: "pr edit", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
run close-out
eq "a title and body that can't be written: 5, still a draft" "5 true" "$RC $(pr200 .isDraft)"

# A failing check is named, beside whoever merges.
closing confirm
db '.pr_checks = {"acme/widgets#200": [{name: "title-lint", bucket: "fail"}, {name: "build", bucket: "pass"}, {name: "docs", bucket: "pending"}]}'
run close-out
eq "ready and waiting with a failing check: 10, the check named" "10 title-lint" "$RC $(sed -n 's/^failing=//p' "$T/out" | tr '\n' ' ' | sed 's/ $//')"
case "$(out next)" in "these checks fail on https://github.com/acme/widgets/pull/200: title-lint."*"merges https://github.com/acme/widgets/pull/200") ok "  ... next= names it first, then who merges" ;; *) bad "  ... next= names it first, then who merges" "$(cat "$T/out")" ;; esac
# Two runs of pr-body cancelled by the edits that replaced them, the third
# still running: none of them is failing. A cancelled run with nothing newer
# still is.
closing confirm
db '.pr_checks = {"acme/widgets#200": [
    {name: "pr-body", workflow: "PR body", bucket: "cancel", startedAt: "2026-12-20T21:20:01Z"},
    {name: "pr-body", workflow: "PR body", bucket: "cancel", startedAt: "2026-12-20T21:21:30Z"},
    {name: "pr-body", workflow: "PR body", bucket: "pending", startedAt: "2026-12-20T21:23:00Z"},
    {name: "lint", workflow: "CI", bucket: "cancel", startedAt: "2026-12-20T21:19:00Z"}]}'
run close-out
eq "cancelled runs a newer run replaced aren't failing; the lone cancelled run is" "10 lint" "$RC $(sed -n 's/^failing=//p' "$T/out" | tr '\n' ' ' | sed 's/ $//')"
# A matrix job cancelled before it expanded, under its plain name: the newer
# run of its workflow passed, so it isn't failing. The one whose workflow has
# no newer run is, and so are the ones whose newer run failed or skipped the
# job, or passed it only before the cancelled run was re-run (shirabe#2972).
# The head is the Done commit the close-out makes, so the runs are listed at
# whatever head is asked for, and the read is checked to ask for that commit.
closing confirm
workflow_files
db '.pr_checks = {"acme/widgets#200": [
    {name: "gate", workflow: "Gate", bucket: "cancel", startedAt: "2026-12-23T06:33:31Z", link: "https://github.com/acme/widgets/actions/runs/71/job/710"},
    {name: "gate (ubuntu-latest)", workflow: "Gate", bucket: "pass", startedAt: "2026-12-23T06:33:20Z", link: "https://github.com/acme/widgets/actions/runs/72/job/720"},
    {name: "lint", workflow: "CI", bucket: "cancel", startedAt: "2026-12-23T06:19:00Z", link: "https://github.com/acme/widgets/actions/runs/73/job/730"},
    {name: "unit", workflow: "Unit", bucket: "cancel", startedAt: "2026-12-23T06:33:31Z", link: "https://github.com/acme/widgets/actions/runs/74/job/740"},
    {name: "docs", workflow: "Docs", bucket: "cancel", startedAt: "2026-12-23T06:33:31Z", link: "https://github.com/acme/widgets/actions/runs/76/job/760"},
    {name: "old-pass", workflow: "Old", bucket: "cancel", startedAt: "2026-12-23T06:50:05Z", link: "https://github.com/acme/widgets/actions/runs/78/job/780"}]}
  | .run_jobs = {"72": [{id: 720, name: "gate (ubuntu-latest)", status: "completed", conclusion: "success", run_attempt: 1}],
                 "77": [{id: 770, name: "docs", status: "completed", conclusion: "skipped", run_attempt: 1}],
                 "79": [{id: 790, name: "old-pass", status: "completed", conclusion: "success", run_attempt: 1},
                        {id: 791, name: "other", status: "completed", conclusion: "success", run_attempt: 2}]}
  | .runs = [
    {repo: "acme/widgets", databaseId: 71, headSha: "@head", workflowId: 9, path: ".github/workflows/gate.yml", event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:31:42Z"},
    {repo: "acme/widgets", databaseId: 72, headSha: "@head", workflowId: 9, path: ".github/workflows/gate.yml", attempt: 1, event: "pull_request", status: "completed", conclusion: "success", createdAt: "2026-12-23T06:33:13Z", startedAt: "2026-12-23T06:33:13Z"},
    {repo: "acme/widgets", databaseId: 73, headSha: "@head", workflowId: 8, path: ".github/workflows/ci.yml", event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:31:42Z"},
    {repo: "acme/widgets", databaseId: 74, headSha: "@head", workflowId: 7, path: ".github/workflows/unit.yml", event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:31:42Z"},
    {repo: "acme/widgets", databaseId: 75, headSha: "@head", workflowId: 7, path: ".github/workflows/unit.yml", event: "pull_request", status: "completed", conclusion: "failure", createdAt: "2026-12-23T06:33:13Z", startedAt: "2026-12-23T06:33:13Z"},
    {repo: "acme/widgets", databaseId: 76, headSha: "@head", workflowId: 6, path: ".github/workflows/docs.yml", event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:31:42Z"},
    {repo: "acme/widgets", databaseId: 77, headSha: "@head", workflowId: 6, path: ".github/workflows/docs.yml", attempt: 1, event: "pull_request", status: "completed", conclusion: "success", createdAt: "2026-12-23T06:33:13Z", startedAt: "2026-12-23T06:33:13Z"},
    {repo: "acme/widgets", databaseId: 78, headSha: "@head", workflowId: 5, path: ".github/workflows/old.yml", attempt: 2, event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:50:00Z"},
    {repo: "acme/widgets", databaseId: 79, headSha: "@head", workflowId: 5, path: ".github/workflows/old.yml", attempt: 2, event: "pull_request", status: "completed", conclusion: "success", createdAt: "2026-12-23T06:33:13Z", startedAt: "2026-12-23T07:30:00Z"}]'
run close-out
eq "shirabe#2972: a matrix job cancelled before it expanded isn't failing once its job passed in the newer run" "10 docs lint old-pass unit" "$RC $(sed -n 's/^failing=//p' "$T/out" | tr '\n' ' ' | sed 's/ $//')"
eq "  ... and the runs are read at the Done commit" "$(pr200 .headRefOid)" "$(sed -n 's/.*actions\/runs?head_sha=\([0-9a-f]*\).*/\1/p' "$GH_DB.calls" | sort -u)"

# The newer run is on attempt 2 and its jobs listing ends at attempt 1.
closing confirm
workflow_files
db '.pr_checks = {"acme/widgets#200": [
    {name: "gate", workflow: "Gate", bucket: "cancel", startedAt: "2026-12-23T06:33:31Z", link: "https://github.com/acme/widgets/actions/runs/71/job/710"}]}
  | .run_jobs = {"72": [{id: 720, name: "gate", status: "completed", conclusion: "success", run_attempt: 1}]}
  | .runs = [
    {repo: "acme/widgets", databaseId: 71, headSha: "@head", workflowId: 9, path: ".github/workflows/gate.yml", event: "pull_request", status: "completed", conclusion: "cancelled", createdAt: "2026-12-23T06:31:42Z", startedAt: "2026-12-23T06:31:42Z"},
    {repo: "acme/widgets", databaseId: 72, headSha: "@head", workflowId: 9, path: ".github/workflows/gate.yml", attempt: 2, event: "pull_request", status: "completed", conclusion: "success", createdAt: "2026-12-23T06:33:13Z", startedAt: "2026-12-23T07:30:00Z"}]'
run close-out
eq "shirabe#2972: a jobs listing behind the newer run's attempt leaves the cancelled check failing" "10 gate" "$RC $(sed -n 's/^failing=//p' "$T/out")"

# GitHub shows the pull request's new head some reads after the commit.
export ROADMAP_HELD_WAIT_SECONDS=3 ROADMAP_HELD_POLL_SECONDS=1
closing
db '.pr_lag = 2'
run close-out
eq "a pull request that shows the Done commit late: the close-out waits and merges" "0 merged" "$RC $(out held)"
eq "  ... with one Done commit" 1 "$(jq '[.commits[] | select(.message == "Mark the roadmap done")] | length' "$GH_DB")"
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
closing
db '.pr_lag = 9'
run close-out
eq "one that doesn't show it in the wait: 11, and not blocked on its own commit" "11 refresh-pending OPEN" "$RC $(out held) $(pr200 .state)"
eq "  ... the merge not called" "" "$(cat "$MX/merge-exec.calls" 2>/dev/null)"

closing
db '.fail = [{match: "pr merge", rc: 1, stderr: "gh: Merge method squash merging is not allowed on this repository (HTTP 405)"}]'
run close-out
eq "a refused merge: 10" "10 ready-waiting" "$RC $(out held)"
case "$(out next)" in *"doesn't allow the merge method"*) ok "  ... next= says why" ;; *) bad "  ... next= says why" "$(cat "$T/out")" ;; esac
eq "  ... not marked merged" 0 "$(held_calls '^held-mark ')"

closing
file_at docs/roadmap-100 "$RP" "$(roadmap Active Done Done)
an edit"
run close-out
eq "a held head carrying another change to the roadmap refuses: 4" "4 blocked" "$RC $(out held)"
eq "  ... with nothing written" "" "$(writes)"
closing
db '.pr_files["acme/widgets#200"] += ["README.md"]'
run close-out
eq "a diff with a second file refuses: 4" "4 blocked" "$RC $(out held)"
eq "  ... and it isn't marked ready or merged" "true OPEN" "$(pr200 .isDraft) $(pr200 .state)"
closing
db '.fail = [{match: "--method PUT repos/acme/widgets/contents/", rc: 1, stderr: "gh: is at 1234 but expected 5678 (HTTP 409)"}]'
run close-out
eq "the branch moved under the Done commit: 5, run again to finish" 5 "$RC"
closing
db '.fail = [{match: "--method PUT repos/acme/widgets/contents/", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
run close-out
eq "a Done commit that fails: 5, not marked ready or merged" "5 true OPEN" "$RC $(pr200 .isDraft) $(pr200 .state)"
case "$(out next)" in *"finishes the commit"*) ok "  ... next= says a second run finishes it" ;; *) bad "  ... next= says a second run finishes it" "$(cat "$T/out")" ;; esac
db 'del(.fail)'
run close-out
eq "  ... and run again it finishes and merges" "0 merged" "$RC $(out held)"
closing
behind; db '.update_branch = "slow"'
run close-out
eq "close-out with a refresh that doesn't land in the wait: 11" "11 refresh-pending" "$RC $(out held)"
eq "  ... with no Done commit, not marked ready" "0 true" "$(writes | grep -c 'contents/') $(pr200 .isDraft)"
db 'del(.update_branch)'
closing
stand held-mark 1 "held-mark: cannot write the record"
run close-out
eq "merged, and a mark that fails: 5" "5 MERGED" "$RC $(pr200 .state)"
case "$(out next)" in *"marks it merged"*) ok "  ... next= says a second run marks it" ;; *) bad "  ... next= says a second run marks it" "$(cat "$T/out")" ;; esac
stand held-mark 0
run close-out
eq "  ... and run again it reads the merge and marks it" "0 merged" "$RC $(out held)"

closing
db '(.prs[] | select(.number == 200)).state = "MERGED"'
run close-out
eq "merged before close-out, the roadmap not Done on main: 7" "7 merged-early" "$RC $(out held)"
closing
db '(.prs[] | select(.number == 200)).state = "MERGED"'
file_at main "$RP" "$DONE_RM"
run close-out
eq "merged by a person with the roadmap Done: held=merged, marked" "0 merged 1" "$RC $(out held) $(held_calls '^held-mark ')"
log_to "$S" roadmap_close roadmap_held_close
run close-out --seal
TOK=$(cat "$T/out")
eq "--seal prints held-merged with the pull request" "held-merged acme/widgets/200" "${TOK% sealed:*}"
bash "$CL" check --session "$S" --state roadmap_held_close --sealed "$TOK" > /dev/null \
    && ok "  ... sealed to roadmap_held_close" || bad "  ... sealed to roadmap_held_close" "$TOK"
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS

echo "== the close-out's table and graph =="
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
# tabled <status> <ms1> <ms2> <table ms1> <table ms2>: a roadmap with the
# generated sections, the table possibly behind.
tabled() { printf '%s\n\n## Implementation Issues\n\nTable: Milestone1=%s Milestone2=%s\n\n## Dependency Graph\n' "$(roadmap "$1" "$2" "$3")" "$4" "$5"; }
closing
file_at main "$RP" "$(tabled Active Done Done Done 'Not started')"
file_at docs/roadmap-100 "$RP" "$(tabled Active Done Done Done 'Not started')"
run close-out
eq "a table left behind is corrected with the move to Done, and merged" "0 merged" "$RC $(out held)"
eq "  ... the finished roadmap agrees with itself, and nothing else changed" "$(tabled Done Done Done Done Done)" "$(main_rm)"
eq "  ... in the one commit" "Mark the roadmap done" "$(jq -r '[.commits[] | .message // empty] | join(",")' "$GH_DB")"
eq "  ... which the pull request's text says" 1 "$(pr200 .body | grep -c 'its table and graph now give each milestone')"
# The status alone was committed (an earlier version's close-out, or one a
# person made): the close-out finishes it.
closing
file_at main "$RP" "$(tabled Active Done Done Done 'Not started')"
file_at docs/roadmap-100 "$RP" "$(tabled Done Done Done Done 'Not started')"
run close-out
eq "a head with the status moved and the table behind is finished" "0 merged" "$RC $(out held)"
eq "  ... to the same end" "$(tabled Done Done Done Done Done)" "$(main_rm)"
closing
file_at main "$RP" "$(tabled Active Done Done Done 'Not started')"
file_at docs/roadmap-100 "$RP" "$(tabled Active Done Done Done 'Not started')"
: > "$T/populate.fail"
run close-out
eq "a table that can't be regenerated stops the close-out: 2, nothing written" "2 " "$RC $(writes)"
case "$(out next)" in *"shirabe roadmap populate"*) ok "  ... next= names the command" ;; *) bad "  ... next= names the command" "$(cat "$T/out")" ;; esac
rm -f "$T/populate.fail"
# The held head carries the whole close-out commit and Milestone 2 reopens:
# the branch goes back to what it had from the default branch.
BASE_AT=b000000000000000000000000000000000000001
fresh; held
file_at main "$RP" "$(tabled Active Done 'In progress' Done 'In progress')"
file_at "$BASE_AT" "$RP" "$(tabled Active Done Done Done 'Not started')"
file_at docs/roadmap-100 "$RP" "$(tabled Done Done Done Done Done)"
pr_add 200 OPEN false
db '.merge_base["acme/widgets"] = {($k): $b, ($h): $b}' --arg k "main...$SHA_HEAD" --arg h "main...docs/roadmap-100" --arg b "$BASE_AT"
stand held-read 0 "$LINKED"
run check
eq "a milestone reopened after it: held=ok, draft=back" "0 ok back" "$RC $(out held) $(out draft)"
eq "  ... and the branch's table goes back with the status" "$(tabled Active Done Done Done 'Not started')" "$(head_rm)"
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS

echo "== back to draft =="
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
reopened() { # reopened <draft>: the head carries Done, Milestone 2 reopened on main.
    fresh; held
    file_at main "$RP" "$(roadmap Active Done 'In progress')"
    file_at docs/roadmap-100 "$RP" "$DONE_RM"
    pr_add 200 OPEN "$1"
    stand held-read 0 "$LINKED"
}
undo_then_commit() { # the undo's line comes before the revert's PUT
    awk '/^pr ready 200 --repo acme\/widgets --undo/ { u = NR } /--method PUT repos\/acme\/widgets\/contents\// { p = NR } END { print (u && p && u < p) ? "yes" : "no" }' "$GH_DB.calls"
}
reopened false
run check
eq "a ready pull request carrying Done with a milestone reopened: held=ok, draft=back" "0 ok back" "$RC $(out held) $(out draft)"
eq "  ... a draft again" true "$(pr200 .isDraft)"
eq "  ... made a draft before the revert commit" yes "$(undo_then_commit)"
eq "  ... which has the fixed message" "Return the roadmap to active" "$(jq -r '[.commits[] | .message // empty] | join(",")' "$GH_DB")"
eq "  ... and returns the roadmap to Active, nothing else" "$(roadmap Active Done Done)" "$(head_rm)"
eq "  ... naming the milestone that reopened" "Milestone 2 reads In progress" "$(out reopened)"
eq "  ... with no blocker= line" "" "$(out blocker)"
run check
eq "  ... run again it changes nothing" "0 ok  1" "$RC $(out held) $(out draft) $(jq '[.commits[] | select(.message)] | length' "$GH_DB")"
reopened true
run check
eq "a draft still carrying Done (an interrupted return) gets the revert alone" "0 ok back 0" "$RC $(out held) $(out draft) $(grep -c -- '--undo' "$GH_DB.calls")"
reopened false
file_at main "$RP" "$(roadmap Active Done Done)"
run check
eq "a head carrying Done with every milestone closing is left as it is" "0 ok  false" "$RC $(out held) $(out draft) $(pr200 .isDraft)"
eq "  ... with nothing written" "" "$(writes)"
reopened false
db '.fail = [{match: "--method PUT repos/acme/widgets/contents/", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'
run check
eq "a failed revert is 5, the pull request already a draft" "5 true" "$RC $(pr200 .isDraft)"
db 'del(.fail)'
run check
eq "  ... and run again it finishes the revert" "0 ok back" "$RC $(out held) $(out draft)"
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS

echo "== sub-issues =="
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0
subs() { # subs <101 state> <102 state>
    db '.issues += [{repo: "acme/widgets", number: 101, title: "Loader", body: "", state: $a, author: "coord", editor: null},
            {repo: "acme/widgets", number: 102, title: "Registry", body: "", state: $b, author: "coord", editor: null}]
        | .sub_issues["acme/widgets#100"] = [101, 102]' --arg a "$1" --arg b "$2"
}
closing
subs closed open
stand_for held-read 102 'holder=mine
pr=acme/widgets#200 class=mine silent=no via=roadmap
pr=acme/widgets#212 class=mine silent=no
'
run close-out
eq "an open sub-issue refuses the close-out: 4" "4 blocked" "$RC $(out held)"
eq "  ... naming it and its own pull request, not the roadmap's" "acme/widgets#102 is open, its pull request acme/widgets#212" "$(out blocker)"
eq "  ... one blocker= line, the closed sub-issue not named" 1 "$(grep -c '^blocker=' "$T/out")"
eq "  ... and nothing written" "" "$(writes)"
eq "  ... read on the sub-issue" 1 "$(held_calls "^held-read --issue acme/widgets#102 --session $S$")"
closing
subs open open
stand_for held-read 101 'holder=none
'
stand_for held-read 102 'holder=none
'
run close-out
eq "two open sub-issues with no pull request: two blocker= lines" "4 2" "$RC $(grep -c '^blocker=' "$T/out")"
eq "  ... each naming only the sub-issue" "acme/widgets#101 is open" "$(out blocker)"
closing
subs closed closed
run close-out
eq "every sub-issue closed lets the close-out go on" "0 merged" "$RC $(out held)"
eq "  ... the sub-issues read through GitHub's sub-issues API" 1 "$(grep -c '^api --method GET repos/acme/widgets/issues/100/sub_issues' "$GH_DB.calls")"
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS ROADMAP_HELD_POSTURE_BIN

echo "== hand-back =="
SE='{action: "merge", target: "acme/widgets#12", verified_head: "2222222222222222222222222222222222222222", attempted: "2026-09-26T10:00Z", how_to_confirm: "gh pr view 12"}'
OWED='{item: "Milestone 2", kind: "verdict-owed", who: "none", next: "verdict owed since 2026-09-26", wakes: "0", updated: "2026-09-26T07:00Z"}'
reseed() { # reseed <jq on the record>
    rm -rf "$KOTO_STORE/sessions/$S"
    found_session "$S" "$(roadmap_vars plugin-system)"
    seed_session "$S" "$(record_json roadmap plugin-system | jq -c "$1")"
}
fresh; held
reseed ".work = [$OWED] | .side_effects = [$SE]"
: > "$GH_DB.calls"; : > "$FX/calls"
run hand-back
eq "a verdict owed and a side effect in flight refuse the hand-back: 4" "4 blocked 2" "$RC $(out held) $(grep -c '^blocker=' "$T/out")"
eq "  ... naming the milestone first" "Milestone 2: its verdict is owed" "$(out blocker)"
grep -q '^blocker=merge acme/widgets#12 is in flight$' "$T/out" && ok "  ... and the side effect" || bad "  ... and the side effect" "$(cat "$T/out")"
eq "  ... no GitHub call, no held script" "0 0" "$(wc -l < "$GH_DB.calls" | tr -d ' ') $(wc -l < "$FX/calls" | tr -d ' ')"
reseed ".side_effects = [$SE]"
run hand-back
eq "a side effect alone refuses too" "4 blocked" "$RC $(out held)"
reseed "."
run hand-back
eq "a clear record: held=clear, exit 0" "0 clear" "$RC $(out held)"
eq "  ... still no GitHub call" 0 "$(wc -l < "$GH_DB.calls" | tr -d ' ')"
reseed ".work = [$OWED]"
export SHIRABE_HELD_PR=off
run hand-back
eq "the setting off with a pull request recorded still gates" "4 blocked" "$RC $(out held)"
put coord/held.json '{}'
run hand-back
eq "the setting off and nothing recorded: held=clear, the record not read" "0 clear" "$RC $(out held)"
export SHIRABE_HELD_PR=on
put coord/roadmap_issue none
run hand-back
eq "a roadmap naming no issue: held=clear" "0 clear" "$RC $(out held)"
put coord/roadmap_issue acme/widgets#100
held
reseed "."
log_to "$S" roadmap_close_step roadmap_hand_back
run hand-back --seal
TOK=$(cat "$T/out")
eq "--seal prints held-clear with the pull request" "held-clear acme/widgets/200" "${TOK% sealed:*}"
bash "$CL" check --session "$S" --state roadmap_hand_back --sealed "$TOK" > /dev/null \
    && ok "  ... sealed to roadmap_hand_back" || bad "  ... sealed to roadmap_hand_back" "$TOK"

echo "== the template's gates, run twice =="
# coordinate.md runs take, check and close-out as one command gate each, with
# a 120-second limit, and koto runs a gate again on every tick that stays in
# the state. Each gate here is the template's own command, run twice on the
# same fixtures: the second run finds the first's work and routes the same
# way, opening nothing and committing nothing again.
TPL="$REPO_ROOT/skills/coordinate/koto-templates/coordinate.md"
gate_cmd() { # gate_cmd <state>: the state's gate command, substituted
    awk -v st="  $1:" '$0 == st { f = 1; next } f && /^  [a-z_0-9]+:$/ { exit } f && /^        command: / { sub(/^        command: \x27/, ""); sub(/\x27$/, ""); print; exit }' "$TPL" \
        | sed -e "s#{{PLUGIN_ROOT}}#$PLUG#g" -e "s#{{SESSION_NAME}}#$S#g"
}
gate_twice() { # gate_twice <state>: RC1 and RC2, the two runs' exits
    G=$(gate_cmd "$1")
    sh -c "$G" > /dev/null 2> "$T/err"; RC1=$?
    sh -c "$G" > /dev/null 2> "$T/err"; RC2=$?
}
for st in roadmap_held_take roadmap_held_check roadmap_held_close; do
    case "$(gate_cmd "$st")" in
        *roadmap-held.sh*--verdict) ok "gate $st: runs roadmap-held.sh, which seals and routes its own token" ;;
        *) bad "gate $st: runs roadmap-held.sh, which seals and routes its own token" "$(gate_cmd "$st")" ;;
    esac
    eq "gate $st: ... with a 120-second limit" 120 \
        "$(awk -v st="  $st:" '$0 == st { f = 1; next } f && /^  [a-z_0-9]+:$/ { exit } f && /^        timeout: / { print $2; exit }' "$TPL")"
done

# take: held-open's second answer is the reuse, as the real one gives.
fresh
stand held-open 0 "$OPENED"
log_to "$S" take_roadmap_write roadmap_held_take
gate_twice roadmap_held_take
eq "take gate twice: held-taken (111) both times" "111 111" "$RC1 $RC2"
eq "  ... held-open asked each time for the same issue and branch, never a second branch" 2 \
    "$(grep -c '^held-open .*docs/roadmap-100' "$FX/calls")"
eq "  ... and coord/held.json still maps the issue to its one pull request" '{"acme/widgets#100":"acme/widgets#200"}' "$(ctx coord/held.json | jq -c .)"

# check: an open, linked pull request reads held-ok both times, writing nothing.
fresh; held; pr_add 200 OPEN true; stand held-read 0 "$LINKED"; stand held-check 0 "held=ok"
log_to "$S" dispatch_check roadmap_held_check
gate_twice roadmap_held_check
eq "check gate twice: held-ok (113) both times" "113 113" "$RC1 $RC2"
eq "  ... and nothing written to GitHub" "" "$(writes)"

# close-out: one Done commit, one merge, the second run reading it merged.
export ROADMAP_HELD_WAIT_SECONDS=0 ROADMAP_HELD_POLL_SECONDS=0 ROADMAP_HELD_POSTURE_BIN="$POST"
closing
log_to "$S" roadmap_close roadmap_held_close
gate_twice roadmap_held_close
eq "close-out gate twice: held-merged (119) both times" "119 119" "$RC1 $RC2"
eq "  ... one Done commit" 1 "$(jq '[.commits[] | select(.message == "Mark the roadmap done")] | length' "$GH_DB")"
eq "  ... one merge" 1 "$(wc -l < "$MX/merge-exec.calls" | tr -d ' ')"
eq "  ... and the pull request marked ready once" 1 "$(grep -c '^pr ready 200' "$GH_DB.calls")"
unset ROADMAP_HELD_WAIT_SECONDS ROADMAP_HELD_POLL_SECONDS ROADMAP_HELD_POSTURE_BIN

echo "== no identifying text =="
HITS=$(jq -r '.prs[] | .title, .body' "$GH_DB" | grep -nE -i -e '<!--' -e shirabe -e koto -e niwa -e "$S" -e '^[a-z_]+=' || true)
eq "no title or body carries a marker, a tool's name or the session" "" "$HITS"

bash "$RH" check > /dev/null 2>&1; eq "no --session is a usage error" 64 $?
bash "$RH" frob --session "$S" > /dev/null 2>&1; eq "an unknown subcommand is a usage error" 64 $?

done_tests roadmap-held
