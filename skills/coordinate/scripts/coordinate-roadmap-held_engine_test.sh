#!/usr/bin/env bash
# coordinate-roadmap-held_engine_test.sh -- the roadmap's own held pull
# request, the shipped coordinate.md driven through real koto with held pull
# requests on (SHIRABE_HELD_PR=on). roadmap-held.sh is the real one; the held
# scripts it calls (held-open, held-read, held-check, held-mark, and the
# held-release take-check.sh calls) are stood in for on a second plugin root,
# as take-release_engine_test.sh does. gh is the DB stand-in.
#
# Proves:
#   R1. a roadmap issue already the login's opens the roadmap's held pull
#       request at roadmap_held_take, on docs/roadmap-100, recorded in
#       coord/held.json, and the start goes on to reconcile;
#   R2. held-open's yield to another account's pull request declines the run
#       at release_roadmap_declined, which hands the issue back and ends
#       declined;
#   R2a. a yield to a pull request of the same login (login=keep) ends the run
#       declined with the login still assigned and no command to remove it;
#   R3. a dispatch passes roadmap_held_check between dispatch_check and
#       take_milestone while the held pull request is open and linked;
#   R4. a closed held pull request stops the dispatch at
#       roadmap_held_blocked, the reason in coord/roadmap_held.json;
#   R5. a roadmap whose features all read Done passes roadmap_held_close: the
#       Done commit lands on the held branch, the pull request is marked
#       ready and merged through merge-exec.sh under the posture's merge
#       grant, and the run reaches roadmap_close_step; a hand-back from
#       there passes roadmap_hand_back to release_roadmap_handed_over;
#   R6. a refused merge leaves it ready and stops at roadmap_held_blocked,
#       never at a hand-back;
#   R7. across every case, GitHub's writes are the login's assignee edits and
#       the held pull request's own fixed-text writes, none forced.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
export UNIT_CLAIM_RETRY_DELAY=0

rm_text() { # rm_text <feature status>: a roadmap naming issue #100
    roadmap_text Active | sed "s/\*\*Status:\*\* Planned/**Status:** $1/" | awk 'NR == 2 { print "issue: acme/widgets#100" } { print }'
}
issue() { db '.issues += [{repo: "acme/widgets", number: $n, title: "i", body: "", state: "open", author: "alice", editor: null, assignees: $a}]' \
    --argjson n "$1" --argjson a "$2"; }
ctx() { (cd "$WD" && koto context get "$S" "$1" 2>/dev/null); }
run_cmd() { local c; c=$(ctx "$1" | jq -r ".$2"); (cd "$WD" && eval "$c" > /dev/null); }
pr200() { jq -r ".prs[] | select(.number == 200) | $1" "$GH_DB"; }
: > "$T/writes"
keep_writes() { grep -E '^(issue|pr) (edit|comment|close|reopen|ready|merge)|--method (POST|PATCH|PUT|DELETE)' "$GH_DB.calls" >> "$T/writes"; }

# The held plugin root: every script links to the repository's, the held
# scripts beside take-check.sh's directory are stand-ins. Each logs its
# arguments to $FX/calls; held-read prints $FX/read-<n> (holder=free when
# absent); held-open prints $FX/open.out and exits with $FX/open.rc.
FX="$T/heldfx"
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
HP="$T/plugin-held"
mkdir -p "$FX" "$HP/skills/coordinate/scripts" "$HP/skills/execute/scripts/held"
for e in "$REPO_ROOT"/* "$REPO_ROOT"/.[a-z]*; do [ "${e##*/}" = skills ] || ln -s "$e" "$HP/${e##*/}"; done
for e in "$REPO_ROOT"/skills/*; do case "${e##*/}" in coordinate|execute) ;; *) ln -s "$e" "$HP/skills/${e##*/}" ;; esac; done
for e in "$REPO_ROOT"/skills/coordinate/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$HP/skills/coordinate/${e##*/}"; done
for e in "$REPO_ROOT"/skills/coordinate/scripts/*; do ln -s "$e" "$HP/skills/coordinate/scripts/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/*; do [ "${e##*/}" = scripts ] || ln -s "$e" "$HP/skills/execute/${e##*/}"; done
for e in "$REPO_ROOT"/skills/execute/scripts/*; do case "${e##*/}" in held|merge-exec.sh) ;; *) ln -s "$e" "$HP/skills/execute/scripts/${e##*/}" ;; esac; done
merge_standin "$HP/skills/execute/scripts/merge-exec.sh" "$FX"
# held-lib.sh is sourced and held-body.sh runs as shipped, neither stood in.
for s in held-lib held-body; do ln -s "$REPO_ROOT/skills/execute/scripts/held/$s.sh" "$HP/skills/execute/scripts/held/$s.sh"; done
for s in held-read held-open held-check held-mark held-release; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "%s/calls"\n' "$s" "$FX" > "$HP/skills/execute/scripts/held/$s.sh"
done
printf 'n=${2##*#}; if [ -f "%s/read-$n" ]; then cat "%s/read-$n"; else echo holder=free; fi\n' "$FX" "$FX" >> "$HP/skills/execute/scripts/held/held-read.sh"
printf 'cat "%s/open.out"; exit "$(cat "%s/open.rc")"\n' "$FX" "$FX" >> "$HP/skills/execute/scripts/held/held-open.sh"
printf 'echo state=released\n' >> "$HP/skills/execute/scripts/held/held-release.sh"
printf 'echo state=merged\n' >> "$HP/skills/execute/scripts/held/held-mark.sh"
held_calls() { grep -c -- "$1" "$FX/calls"; }
PR=$HP PS=$HP/skills/coordinate/scripts
export SHIRABE_HELD_PR=on

RP_OF() { printf 'docs/roadmaps/ROADMAP-%s.md' "$1"; }
# held_start <name> <feature status>: a fresh run whose roadmap issue #100
# is already the login's, held-open answering with #200.
held_start() {
    rm -f "$FX"/read-*; : > "$FX/calls"
    printf 'pr=acme/widgets#200\nurl=https://github.com/acme/widgets/pull/200\nstate=held\n' > "$FX/open.out"; echo 0 > "$FX/open.rc"
    db_init
    issue 100 '["coord"]'; issue 101 '[]'; issue 102 '[]'
    ROADMAP_TEXT=$(rm_text "$2") seed_roadmap "$1"
    seed_record "$1"
    open_run "$1"
}
# held_pr <name> <state> <draft>: #200 on GitHub, closing #100 from
# docs/roadmap-100, its head holding the default branch's roadmap; and
# held-read lists it for #100. The fleet the start gave the run records it, as
# the stood-in held-open doesn't.
held_pr() {
    (cd "$WD" && . "$REPO_ROOT/skills/execute/scripts/held/held-lib.sh" \
        && hl_held_json acme/widgets 200 'acme/widgets#100' docs/roadmap-100 held | hl_write "$(koto context get "$S" fleet_id)" held/acme/widgets/200.json) \
        || bad "the fleet's record holds #200" ""
    db '.prs += [{repo: "acme/widgets", number: 200, title: "Roadmap", body: "Closes #100.", state: $s, isDraft: $d,
            isCrossRepository: false, baseRefName: "main", headRefName: "docs/roadmap-100", headRefOid: $o, author: "coord", editor: null}]
        | .branches["acme/widgets"]["docs/roadmap-100"] = $o | .history["acme/widgets"] = [$m]
        | .files["acme/widgets"]["docs/roadmap-100:" + $p] = .files["acme/widgets"]["main:" + $p]
        | .pr_files["acme/widgets#200"] = [$p]' \
        --arg s "$2" --argjson d "$3" --arg o "$SHA_HEAD" --arg m "$SHA_MAIN" --arg p "$(RP_OF "$1")"
    printf 'holder=mine\npr=acme/widgets#200 class=mine silent=no\n' > "$FX/read-100"
}

echo "== R1. the roadmap's held pull request opens at the take =="
held_start r1 Planned
eq "the start goes on to reconcile" reconcile "$(at)"
from_to take_roadmap roadmap_held_take && from_to roadmap_held_take start_posture \
    && ok "  ... through roadmap_held_take" || bad "  ... through roadmap_held_take" "$(now_at)"
eq "  ... held-open ran once, on the roadmap's issue and docs/roadmap-100" 1 \
    "$(held_calls "^held-open --issue acme/widgets#100 --branch docs/roadmap-100 --next-name --session $S$")"
eq "  ... and coord/held.json maps the issue to its pull request" '{"acme/widgets#100":"acme/widgets#200"}' "$(ctx coord/held.json | jq -c .)"
eq "  ... the detail reads held-taken" held-taken "$(ctx coord/roadmap_held.json | jq -r .verdict)"
keep_writes

echo "== R2. a yield to another account's pull request declines the run =="
held_start r2 Planned
printf 'yielded_to=acme/widgets#150\nnext=acme/widgets#150 holds acme/widgets#100; take another roadmap\n' > "$FX/open.out"; echo 4 > "$FX/open.rc"
eq "the start holds at release_roadmap_declined" release_roadmap_declined "$(at)"
case "$(ctx failure_reason)" in *"acme/widgets#150"*) ok "  ... the reason names the other pull request" ;; *) bad "  ... the reason names the other pull request" "$(ctx failure_reason)" ;; esac
run_cmd coord/release.json remove
eq "  ... and once the login is gone ends declined" done_declined "$(at)"
eq "  ... nothing recorded in coord/held.json" "" "$(ctx coord/held.json | jq -r '.["acme/widgets#100"] // empty' 2>/dev/null)"
keep_writes

echo "== R2a. a yield to the login's own other session leaves the login assigned =="
held_start r2a Planned
printf 'yielded_to=acme/widgets#150\nlogin=keep\nnext=acme/widgets#150 holds acme/widgets#100; take another roadmap\n' > "$FX/open.out"; echo 4 > "$FX/open.rc"
eq "the start ends declined at once" done_declined "$(at)"
eq "  ... with no command that removes the login" "" "$(ctx coord/release.json | jq -r '.remove // empty')"
eq "  ... the login still assigned, recorded as kept" '["coord"] adopted kept' \
    "$(jq -c '.issues[] | select(.number == 100) | .assignees' "$GH_DB") $(ctx coord/takes.json | jq -r 'map(.action) | join(" ")')"
keep_writes

echo "== R3. a dispatch passes the held check =="
held_start r3 Planned
held_pr r3 OPEN true
at > /dev/null
at --with-data '{"reconciled":"reported"}' > /dev/null
eq "a dispatch reaches take_milestone" take_milestone "$(at --with-data '{"choice":"dispatch","unit":"feat-1"}')"
from_to dispatch_check roadmap_held_check && from_to roadmap_held_check take_milestone \
    && ok "  ... through roadmap_held_check" || bad "  ... through roadmap_held_check" "$(now_at)"
eq "  ... which read held-ok" held-ok "$(ctx coord/roadmap_held.json | jq -r .verdict)"
eq "  ... the race check ran on #200" 1 "$(held_calls "^held-check --pr acme/widgets#200 --session $S$")"
keep_writes

echo "== R4. a closed held pull request stops the dispatch =="
held_start r4 Planned
held_pr r4 CLOSED true
at > /dev/null
at --with-data '{"reconciled":"reported"}' > /dev/null
eq "a dispatch stops at roadmap_held_blocked" roadmap_held_blocked "$(at --with-data '{"choice":"dispatch","unit":"feat-1"}')"
eq "  ... the detail reads held-closed" held-closed "$(ctx coord/roadmap_held.json | jq -r .verdict)"
case "$(ctx failure_reason)" in *"https://github.com/acme/widgets/pull/200 was closed"*) ok "  ... the reason names the pull request" ;; *) bad "  ... the reason names the pull request" "$(ctx failure_reason)" ;; esac
eq "  ... noted goes back to wait" wait "$(at --with-data '{"noted":"noted"}')"
keep_writes

echo "== R5. the close-out merges the held pull request, and a hand-back passes =="
held_start r5 Done
held_pr r5 OPEN true
at > /dev/null
eq "every feature Done: the close reaches roadmap_close_step" roadmap_close_step "$(at --with-data '{"reconciled":"reported"}')"
from_to roadmap_close roadmap_held_close && from_to roadmap_held_close roadmap_close_step \
    && ok "  ... through roadmap_held_close" || bad "  ... through roadmap_held_close" "$(now_at)"
eq "  ... the Done commit is on the held branch" "Mark the roadmap done" "$(jq -r '[.commits[] | .message // empty] | join(",")' "$GH_DB")"
eq "  ... the roadmap reads Done on main once merged" Done \
    "$(jq -r --arg k "main:$(RP_OF r5)" '.files["acme/widgets"][$k]' "$GH_DB" | awk '/^status:/ { print $2; exit }')"
eq "  ... the pull request ready and merged" "false MERGED" "$(pr200 .isDraft) $(pr200 .state)"
eq "  ... with a title and a body of its own, closing the issue" "docs(roadmap): mark r5 done 1 1" \
    "$(pr200 .title) $(pr200 .body | grep -c '^Closes #100\.$') $(pr200 .body | grep -c '^---$')"
eq "  ... a squash merge pinned to the head" 1 "$(grep -c '^pr merge 200 --repo acme/widgets --squash --match-head-commit ' "$GH_DB.calls")"
eq "  ... through merge-exec.sh (stood in), once" 1 "$(grep -c "^acme/widgets 200 " "$FX/merge-exec.calls" 2>/dev/null)"
eq "  ... the record marked merged" 1 "$(held_calls "^held-mark --pr acme/widgets#200 --state merged --session $S$")"
eq "a hand-back passes roadmap_hand_back to the release" release_roadmap_handed_over "$(at --with-data '{"step":"handed_over"}')"
from_to roadmap_close_step roadmap_hand_back && ok "  ... through roadmap_hand_back" || bad "  ... through roadmap_hand_back" "$(now_at)"
keep_writes

echo "== R6. a refused merge waits ready, at roadmap_held_blocked =="
held_start r6 Done
held_pr r6 OPEN true
db '.fail = [{match: "pr merge", rc: 1, stderr: "gh: Merge method squash merging is not allowed on this repository (HTTP 405)"}]'
at > /dev/null
eq "the close stops at roadmap_held_blocked" roadmap_held_blocked "$(at --with-data '{"reconciled":"reported"}')"
eq "  ... the detail reads held-ready-waiting" held-ready-waiting "$(ctx coord/roadmap_held.json | jq -r .verdict)"
eq "  ... ready, not merged, not closed" "false OPEN 0" "$(pr200 .isDraft) $(pr200 .state) $(held_calls '^held-release')"
keep_writes
unset SHIRABE_HELD_PR

echo "== R7. the writes =="
eq "every write is an assignee edit of coord or the held pull request's own" "" \
    "$(grep -vE '^issue edit [0-9]+ --repo acme/widgets --(add|remove)-assignee coord$|^pr edit 200 --repo acme/widgets --title docs\(roadmap\): mark r[0-9] done --body-file |^pr ready 200 --repo acme/widgets$|^pr merge 200 --repo acme/widgets --squash --match-head-commit [0-9a-f]{40}$|^api --method PUT repos/acme/widgets/contents/docs/roadmaps/ROADMAP-r[0-9]\.md ' "$T/writes")"
eq "  ... none forced" "" "$(grep -iE 'force|rebase' "$T/writes")"

echo
echo "coordinate-roadmap-held: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
