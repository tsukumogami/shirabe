#!/usr/bin/env bash
# roadmap-held.sh -- the roadmap's own held pull request: the one pull request
# that closes the roadmap's issue while a manager drives the roadmap
# (docs/designs/current/DESIGN-roadmap-held-pull-request.md).
#
# With the held pull request setting on (scripts/held-setting.sh prints
# held=on), a manager holds a unit only while a pull request closing its
# issue is open. take-check.sh opens one for each milestone it takes and
# closes the recorded ones at every release; this script opens, keeps and
# finishes the roadmap's, beside the milestones' in the roadmap's repository,
# through the held scripts under skills/execute/scripts/held/.
#
# Every subcommand reads, in order and before any GitHub call: the run's
# facts (coord-log.sh vars), the setting, the roadmap's issue (session key
# coord/roadmap_issue, stored by start-check.sh) and the roadmap's entry in
# coord/held.json ({"<issue ref>": "<pr ref>"}, take-check.sh's shape). Each
# value is checked against its grammar first, and the roadmap's issue must be
# in the roadmap's own repository. A discipline run, or a roadmap that names
# no issue, has nothing to hold: every subcommand prints held=off and exits 0.
#
#   take       with the setting off, held=off. Otherwise held-open.sh on the
#              roadmap's issue, branch docs/roadmap-<n>: it reuses a pull
#              request the record holds and runs the race read itself. Exit 0
#              records the pull request in coord/held.json and prints
#              held=taken; its exit 3 or 4 is declined (3).
#   check      the held pull request's state: the setting changed under the
#              run (9: a pull request recorded while it reads off, or none
#              recorded while it reads on); closed (6); merged (7); open but
#              no longer among the issue's open closing pull requests as
#              held-read.sh prints them (8). Then held-check.sh, whose
#              withdraw (its exit 4) is declined (3). Last, the refresh: a
#              refresh still pending is a note (refresh=pending), not a
#              stop; a moved head or a conflict is refused (4). Before the
#              refresh, a held head carrying Done while a milestone on the
#              default branch no longer closes goes back to a draft (gh pr
#              ready --undo) first and then gets the revert commit, `Return
#              the roadmap to active`, so a ready pull request always carries
#              Done; it prints draft=back and a reopened= line per
#              milestone, and a failed revert is 5. Prints
#              held=ok.
#   refresh    keeps the held branch current without a rebase or a force
#              push: when the default branch's head isn't in the held head's
#              history (GitHub's compare reads behind or diverged), GitHub's
#              update-branch merges it in, pinned to expected_head_sha, and
#              the head is polled until it moves, bounded. Prints
#              held=refreshed and refreshed=<sha>, the head it ends on,
#              whether or not it called update-branch. A head that doesn't
#              move in time exits 11; a 422 (the head moved under the call,
#              or the merge conflicts) exits 4 with next= naming the pull
#              request for a person to restore; a 403 or 404 exits 2 with
#              next= naming the access the login needs. Nothing is retried.
#              Runs check's reads first. No template state runs it alone:
#              check and close-out run the same step. It stays so a person
#              can run the step by itself, and roadmap-held_test.sh drives
#              the step's own exits (11, 4, 2) through it.
#   close-out  runs check's reads, then refuses (4, one blocker= line each)
#              while a milestone on the default branch doesn't close (the
#              reading closeout-read.sh uses) or a sub-issue of the roadmap's
#              issue is open, naming that sub-issue's own open closing pull
#              request from held-read.sh (its via=roadmap line, the roadmap's
#              own pull request, not counting). It refreshes and needs the
#              refresh to land (11 otherwise). It commits the Done move on
#              the held branch with held-lib.sh's hl_contents_commit and the
#              fixed message `Mark the roadmap done`, pinned to the file's
#              blob at the held head, and skips the write when the head
#              already carries it. The move changes the frontmatter `status:
#              Active` to Done and the first line of `## Status`, when it
#              reads Active, to Done, and regenerates the table and graph
#              (state-common.sh lib_roadmap_regen), which a milestone's
#              landing can leave behind; a regeneration that fails is 2. A
#              held head carrying any other change is refused (4). The held
#              commit's diff against the default branch must be exactly that
#              move: one file, the roadmap, whose content at that commit is
#              the default branch's with the move made (4 otherwise). The diff is read by commit, never
#              from the pull request, which GitHub shows late after a write.
#              Then held-body.sh describe gives the pull request a title and
#              a body in place of the ones it opened with, its closing line
#              kept, since they become the commit the merge writes. Then
#              `gh pr ready`, then, once the pull request shows the commit
#              (11 when it doesn't in the wait) and when
#              the run's posture reads merge:permit (posture-read.sh
#              --no-seal), skills/execute/scripts/merge-exec.sh <repo> <pr>
#              <head it checked> <message file "Mark the roadmap done">,
#              which computes its own verdict and merges pinned to that
#              head; on merge-called, a live read of MERGED, then
#              held-mark.sh --state merged, and held=merged. Without the
#              grant, with merge-exec's refusal, or with the pull request
#              not yet reading merged, it exits 10 (held=ready-waiting) with
#              next= naming why, and one failing= line for each check that
#              is failing on it. A refusal that is only a wait (a pending
#              verdict: a check still running) exits 11
#              (held=refresh-pending) instead, and the next close-out merges.
#              A cancelled check is neither failing nor a refusal once a
#              newer check of its name replaced it, or once the newest
#              later run of its workflow, for the same event, that wasn't
#              skipped, passed its job or is still going (work-on's
#              checks-superseded.sh). A pull request already merged with the
#              roadmap Done on the default branch is a person's merge: it is
#              marked merged and reads held=merged; merged with the roadmap
#              not Done is 7. check's reads can decline it (3).
#   hand-back  the gate before a hand-back releases the roadmap: refuses (4,
#              one blocker= line each) while the run's record holds a Work
#              row of kind verdict-owed or a side effect in flight, read as
#              closeout-read.sh reads them; otherwise prints held=clear.
#              With no held pull request to hand back (the setting off and
#              none recorded, or a roadmap naming no issue) it reads
#              held=clear without reading the record. It makes no GitHub
#              call and closes nothing: the release state after it closes
#              the held pull request, and no milestone's held pull request
#              is touched.
#
# Usage:
#   roadmap-held.sh take    --session S [--seal|--verdict]
#   roadmap-held.sh check   --session S [--seal|--verdict]
#   roadmap-held.sh refresh --session S
#   roadmap-held.sh close-out --session S [--seal|--verdict]
#   roadmap-held.sh hand-back --session S [--seal|--verdict]
#
# Output: key=value lines on stdout, held=<word> first; every non-zero exit
# prints one next= line. With --seal the lines go to stderr, the detail to
# context key coord/roadmap_held.json ({subcommand, verdict, lines}), a
# declined verdict's reason to failure_reason, and stdout carries one verdict
# token sealed to the subcommand's state (coord-log.sh seal), which the
# template captures and coord-verdict.sh routes:
#   take   roadmap_held_take    held-off, held-taken, held-declined
#   check  roadmap_held_check   held-off, held-ok, held-declined, held-closed,
#                               held-merged-early, held-unlinked,
#                               held-setting-changed, held-blocked
#   close-out roadmap_held_close held-off, held-merged, held-ready-waiting,
#                               held-refresh-pending, and check's stops,
#                               held-declined included
#   hand-back roadmap_hand_back held-clear, held-blocked
# A token is the word, then the pull request as owner/repo/n when there is
# one (a koto capture can't hold `#`). --verdict does what --seal does, then
# hands the sealed token to coord-verdict.sh and exits with its code, so a
# command gate runs this one script and needs no shell variable to carry the
# token between two.
#
# Exit codes: 0 success; 2 a read failed or a value didn't check, nothing
# written; 3 declined; 4 refused, or a state a person must restore; 5 a
# write failed part way, run it again to finish; 6 the held pull request was
# closed; 7 it was merged before close-out; 8 it no longer closes the
# roadmap's issue; 9 the setting changed; 10 ready and waiting for whoever
# merges roadmap changes; 11 the refresh, the pull request's head or its
# checks are still pending, so the close-out runs again; 64 usage. With
# --seal, 3, 4 and 6 to 11 print their token and exit 0; 2, 5 and 64 stay as
# they are, so the state's fallback names the failure.
#
# GitHub: gh pr view (state, draft, head, url); GET repos/R (default branch)
# and repos/R/compare/<default>...<commit> (status, files); PUT
# repos/R/pulls/N/update-branch
# with expected_head_sha; the roadmap's contents at a ref and, for the Done
# move, PUT repos/R/contents/<path> (hl_contents_commit); GET
# repos/R/issues/N/sub_issues; gh pr ready and gh pr ready --undo; and what
# the held scripts, skills/execute/scripts/merge-exec.sh,
# skills/work-on/scripts/pr-checks.sh and
# skills/work-on/scripts/checks-superseded.sh (GET repos/R/actions/runs at the
# head, and the jobs of a later run that passed, only for a cancelled check no
# newer check of its name answers) call.
# hand-back calls none of them.
#
# Test hooks: HELD_SCRIPTS_DIR names the directory holding held-open.sh,
# held-read.sh, held-check.sh and held-mark.sh; ROADMAP_HELD_POSTURE_BIN
# names posture-read.sh; ROADMAP_HELD_WAIT_SECONDS (60) and
# ROADMAP_HELD_POLL_SECONDS (5) bound the refresh's wait for the head to move.
#
# Requires: bash 3.2+, gh, jq, koto.
set -uo pipefail

PROG=roadmap-held
HERE=$(cd "$(dirname "$0")" && pwd)
HELD_DIR=${HELD_SCRIPTS_DIR:-"$HERE/../../execute/scripts/held"}
SETTING="$HERE/../../../scripts/held-setting.sh"
POSTURE=${ROADMAP_HELD_POSTURE_BIN:-"$HERE/posture-read.sh"}
# The one merge call, always the sibling skill's: nothing in the environment
# names another.
MERGE_EXEC="$HERE/../../execute/scripts/merge-exec.sh"
HELD_BODY="$HERE/../../execute/scripts/held/held-body.sh"
PR_CHECKS="$HERE/../../work-on/scripts/pr-checks.sh"
SUPERSEDED="$HERE/../../work-on/scripts/checks-superseded.sh"
WAIT=${ROADMAP_HELD_WAIT_SECONDS:-60}
POLL=${ROADMAP_HELD_POLL_SECONDS:-5}
# NAME, REPO and NO_SEAL look unused here, but state-common.sh's lib_facts
# and lib_emit read them under set -u: they must be set before it is sourced.
SESSION= SCOPE= NAME= REPO= DEFAULT_BRANCH=
NO_SEAL=1 SEAL=0 VERDICT=0
SUB=${1-}
[ $# -gt 0 ] && shift

usage() {
    sed -n '/^# Usage:/,/^# Output:/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
    echo "next=run roadmap-held.sh take|check|refresh|close-out|hand-back --session S [--seal]"
    exit 64
}
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --seal) SEAL=1; shift ;;
        --verdict) SEAL=1 VERDICT=1; shift ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
case "$SUB" in
    take) STATE=roadmap_held_take ;;
    check) STATE=roadmap_held_check ;;
    refresh) [ "$SEAL" = 0 ] || usage; STATE= ;;
    close-out) STATE=roadmap_held_close ;;
    hand-back) STATE=roadmap_hand_back ;;
    *) usage ;;
esac
[[ $WAIT =~ ^[0-9]+$ ]] && [[ $POLL =~ ^[0-9]+$ ]] || usage
. "$HERE/state-common.sh"
. "$HERE/../../execute/scripts/held/held-lib.sh"
lib_facts

T=$(mktemp -d "${TMPDIR:-/tmp}/roadmap-held.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
: > "$T/out"

RH_RE_REF='^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]{0,9})$'
PR= PRN= RMI= RMN=

line() { sed -n "s/^$1=//p" "$2" | sed -n 1p; }
say() { printf '%s\n' "$*" >> "$T/out"; }
ctx_get() {
    "$KOTO" context exists "$SESSION" "$1" > /dev/null 2>&1 || return 1
    "$KOTO" context get "$SESSION" "$1" > "$2" 2> /dev/null || fail "koto context get $1 failed" "check koto and tick again"
}
ctx_put() {
    "$KOTO" context add "$SESSION" "$1" --from-file "$2" > /dev/null 2>&1 \
        || fail "koto context add $1 failed" "check koto and tick again"
}

# fail <reason> <next> [<rc>]: a read failed or a value didn't check (2), or a
# write failed part way (5). Never sealed.
fail() {
    echo "$PROG: $1" >&2
    say "next=$2"
    cat "$T/out"
    exit "${3:-2}"
}

# finish <word> <rc> [<next>]: the verdict. Plainly, the lines and the exit
# code; with --seal, the lines on stderr and the sealed token on stdout.
finish() {
    local word=$1 rc=$2 tok sealed
    { printf 'held=%s\n' "${word#held-}"; cat "$T/out"; } > "$T/lines"
    [ -n "${3-}" ] && printf 'next=%s\n' "$3" >> "$T/lines"
    if [ "$SEAL" = 0 ]; then
        cat "$T/lines"
        exit "$rc"
    fi
    cat "$T/lines" >&2
    jq -n --arg s "$SUB" --arg v "$word" --rawfile l "$T/lines" \
        '{subcommand: $s, verdict: $v, lines: ($l | split("\n") | map(select(. != "")))}' > "$T/detail.json" \
        || fail "jq failed" "check jq and tick again"
    if [ "$rc" -ne 0 ]; then
        printf '%s: %s\n' "$STATE" "$(line next "$T/lines")" > "$T/reason"
        ctx_put failure_reason "$T/reason"
    fi
    tok=$word
    [ -n "$PR" ] && tok="$word ${PR%#*}/${PR##*#}"
    NO_SEAL=0
    if [ "$VERDICT" = 1 ]; then
        ctx_put coord/roadmap_held.json "$T/detail.json"
        sealed=$(bash "$HERE/coord-log.sh" seal --session "$SESSION" --state "$STATE" --token "$tok") \
            || fail "cannot seal the verdict" "check koto and tick again"
        bash "$HERE/coord-verdict.sh" --session "$SESSION" --state "$STATE" --capture "$sealed"
        exit $?
    fi
    lib_emit "$STATE" "$tok" coord/roadmap_held.json "$T/detail.json"
}

# setting_read: SETTING_ON 1 or 0. A setting that can't be read is a failed
# read.
setting_read() {
    local s
    s=$(bash "$SETTING" < /dev/null 2> "$T/setting.err") || {
        fail "the held pull request setting can't be read" "$(sed -n 's/^next=//p' <<< "$s" | sed -n 1p)"
    }
    case "$s" in
        held=on) SETTING_ON=1 ;;
        held=off*) SETTING_ON=0 ;;
        *) fail "the held pull request setting read as [$s]" "set SHIRABE_HELD_PR to on or off" ;;
    esac
}

# roadmap_issue: RMI, the roadmap's issue, "" when it names none or the run is
# a discipline rotation; RMN its number. It must be in the roadmap's own
# repository.
roadmap_issue() {
    RMI= RMN=
    [ "$SCOPE" = roadmap ] || return 0
    ctx_get coord/roadmap_issue "$T/rmi" && RMI=$(tr -d '\n\r' < "$T/rmi")
    [ "$RMI" = none ] && RMI=
    [ -n "$RMI" ] || return 0
    [[ $RMI =~ $RH_RE_REF ]] || fail "the roadmap's issue [$RMI] is not owner/repo#n" "fix the roadmap's frontmatter issue"
    RMN=${BASH_REMATCH[2]}
    [ "${BASH_REMATCH[1]}" = "$REPO" ] \
        || fail "the roadmap's issue $RMI is not in the roadmap's repository $REPO" "move the roadmap's issue to $REPO, or name one there"
}

# held_pr: PR, the pull request coord/held.json records for the roadmap's
# issue ("" when none), and PRN its number.
held_pr() {
    PR= PRN=
    [ -n "$RMI" ] || return 0
    ctx_get coord/held.json "$T/held.json" || return 0
    PR=$(jq -r --arg i "$RMI" '.[$i] // "" | strings' "$T/held.json" 2> /dev/null) \
        || fail "coord/held.json is not a JSON object" "check the session's coord/held.json"
    [ -n "$PR" ] || return 0
    [[ $PR =~ $RH_RE_REF ]] && [ "${BASH_REMATCH[1]}" = "$REPO" ] \
        || fail "coord/held.json names [$PR] for $RMI, not a pull request in $REPO" "check the session's coord/held.json"
    PRN=${BASH_REMATCH[2]}
}

# pr_view: the held pull request's PR_STATE, PR_DRAFT, PR_HEAD, PR_HEADREF and
# PR_URL, each checked.
# default_branch: DEFAULT_BRANCH, read from GitHub once per run; the close-out
# and the refresh inside it both need it.
default_branch() {
    [ -n "${DEFAULT_BRANCH:-}" ] && return 0
    lib_default_branch || fail "cannot read $REPO's default branch" "check gh's access to $REPO and tick again"
}

pr_view() {
    gh pr view "$PRN" --repo "$REPO" --json state,isDraft,headRefOid,headRefName,url \
        --jq '[.state, (.isDraft | tostring), .headRefOid, .headRefName, .url] | @tsv' \
        > "$T/pr.tsv" 2> "$T/pr.err" < /dev/null \
        || fail "the read of $PR failed: $(lib_scrub < "$T/pr.err" | tr '\n' ' ')" "check gh's access to $REPO and tick again"
    IFS=$'\t' read -r PR_STATE PR_DRAFT PR_HEAD PR_HEADREF PR_URL < "$T/pr.tsv" || true
    case "$PR_STATE" in OPEN|CLOSED|MERGED) ;; *) fail "the read of $PR named no state" "tick again" ;; esac
    case "$PR_DRAFT" in true|false) ;; *) fail "the read of $PR named no draft flag" "tick again" ;; esac
    [[ $PR_HEAD =~ $RE_SHA ]] || fail "the read of $PR named no head commit" "tick again"
    [[ $PR_HEADREF =~ ^[A-Za-z0-9._/-]+$ ]] || fail "the read of $PR named no head branch" "tick again"
    case "$PR_URL" in "https://github.com/$REPO/pull/$PRN") ;; *) PR_URL="https://github.com/$REPO/pull/$PRN" ;; esac
}

# check_reads: the reads check and close-out share, up to the race check.
# Returns with the pull request open and linked, or finishes.
check_reads() {
    local rc
    if [ "$SETTING_ON" = 0 ]; then
        [ -z "$PR" ] && finish held-off 0
        say "pr=$PR"
        finish held-setting-changed 9 "the run recorded $PR while the setting was on and it now reads off; set SHIRABE_HELD_PR back to on, or a person closes $PR and the run starts again"
    fi
    [ -n "$PR" ] || finish held-setting-changed 9 "the run took $RMI with the setting off and it now reads on; set SHIRABE_HELD_PR back to off, or hand the roadmap back and take it again"
    say "pr=$PR"
    pr_view
    say "url=$PR_URL"
    case "$PR_STATE" in
        CLOSED) finish held-closed 6 "$PR_URL was closed; a person reopens it, or hands the roadmap back" ;;
        MERGED) return 0 ;;
    esac
    rc=0
    bash "$HELD_DIR/held-read.sh" --issue "$RMI" --session "$SESSION" > "$T/read" 2> "$T/read.err" < /dev/null || rc=$?
    [ "$rc" -eq 0 ] || fail "the held read of $RMI failed: $(lib_scrub < "$T/read.err" | tr '\n' ' ')" "$(line next "$T/read")"
    awk -v p="pr=$PR" '$1 == p && $NF != "via=roadmap" { f = 1 } END { exit !f }' "$T/read" \
        || finish held-unlinked 8 "$PR_URL no longer closes $RMI; a person restores \"Closes #$RMN\" in its body, or hands the roadmap back"
    rc=0
    bash "$HELD_DIR/held-check.sh" --pr "$PR" --session "$SESSION" > "$T/check" 2> "$T/check.err" < /dev/null || rc=$?
    case "$rc" in
        0) ;;
        3|4)
            [ -n "$(line yielded_to "$T/check")" ] && say "yielded_to=$(line yielded_to "$T/check")"
            if [ "$(line login "$T/check")" = keep ]; then takes_keep "$RMI"; fi
            finish held-declined 3 "$(line next "$T/check")"
            ;;
        *) fail "the race check of $PR failed: $(lib_scrub < "$T/check.err" | tr '\n' ' ')" "$(line next "$T/check")" ;;
    esac
}

# refresh_core: merge the default branch into the held branch when its head
# isn't in the held head's history. Returns 0 (REFRESHED, PR_HEAD the head
# now), 4 (RF_NEXT for a person) or 11 (RF_NEXT); a failed read or a refused
# call fails 2.
refresh_core() {
    local st rc=0 now waited=0
    RF_NEXT=
    default_branch
    st=$(gh api --method GET "repos/$REPO/compare/$DEFAULT_BRANCH...$PR_HEAD" --jq .status 2> "$T/cmp.err" < /dev/null) \
        || fail "the compare of $DEFAULT_BRANCH with $PR's head failed: $(lib_scrub < "$T/cmp.err" | tr '\n' ' ')" "check gh's access to $REPO and tick again"
    case "$st" in
        identical|ahead) REFRESHED=$PR_HEAD; return 0 ;;
        behind|diverged) ;;
        *) fail "the compare of $DEFAULT_BRANCH with $PR's head read [$st]" "tick again" ;;
    esac
    gh api --method PUT "repos/$REPO/pulls/$PRN/update-branch" -f "expected_head_sha=$PR_HEAD" \
        > /dev/null 2> "$T/upd.err" < /dev/null || rc=$?
    if [ "$rc" -ne 0 ]; then
        if grep -q 'HTTP 422' "$T/upd.err"; then
            RF_NEXT="the held branch of $PR_URL moved, or can't take $DEFAULT_BRANCH without a conflict; a person restores it to a merge of $DEFAULT_BRANCH, with no force push, and the run goes on"
            return 4
        fi
        grep -Eq 'HTTP (403|404)' "$T/upd.err" \
            && fail "GitHub refused the update of $PR's branch" "the login needs write access to contents and pull requests on $REPO to update $PR_URL"
        fail "the update of $PR's branch failed: $(lib_scrub < "$T/upd.err" | tr '\n' ' ')" "tick again"
    fi
    while :; do
        now=$(gh pr view "$PRN" --repo "$REPO" --json headRefOid --jq .headRefOid 2> /dev/null < /dev/null) || now=
        if [[ $now =~ $RE_SHA ]] && [ "$now" != "$PR_HEAD" ]; then
            PR_HEAD=$now REFRESHED=$now
            return 0
        fi
        [ "$POLL" -gt 0 ] && [ "$waited" -lt "$WAIT" ] || break
        sleep "$POLL"
        waited=$((waited + POLL))
    done
    RF_NEXT="GitHub hasn't finished updating $PR_URL; the next check runs the refresh again"
    return 11
}

# refresh_step: refresh_core for check (pending is a note) and refresh.
refresh_step() {
    local rc=0
    refresh_core || rc=$?
    case "$rc" in
        0) say "refreshed=$REFRESHED" ;;
        4) finish held-blocked 4 "$RF_NEXT" ;;
        11)
            [ "$SUB" = check ] || finish held-refresh-pending 11 "$RF_NEXT"
            say "refresh=pending"
            ;;
    esac
}

# fm_status <file>: the roadmap's frontmatter status.
fm_status() {
    awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
         NR > 1 && /^status:[ \t]*/ { sub(/^status:[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print; exit }' "$1"
}

# status_move <from> <to> <in> <out>: the roadmap's own status moved, the
# frontmatter `status:` line and the first line of `## Status` when it reads
# <from>. Nothing else changes. Fails when the frontmatter doesn't read <from>.
status_move() {
    [ "$(fm_status "$3")" = "$1" ] || return 1
    awk -v from="$1" -v to="$2" '
        NR == 1 { fm = ($0 == "---") ; print; next }
        fm && $0 == "---" { fm = 0; print; next }
        fm && $0 ~ "^status:[ \t]*" from "[ \t\r]*$" && !moved { sub(from, to); moved = 1; print; next }
        !fm && $0 == "## Status" { sect = 1; print; next }
        sect && /^## / { sect = 0 }
        sect && $0 != "" { if (index($0, from) == 1) $0 = to substr($0, length(from) + 1); sect = 0 }
        { print }' "$3" > "$4"
}

# done_move <in> <out>: the close-out's own edit, the status moved from Active
# to Done and the table and graph (on v4 its Progress rows too) regenerated
# from the milestones' sections, so the finished roadmap doesn't say two
# things about one milestone. Fails like status_move, or 2 when the
# regeneration fails, its reason in $T/regen.err.
done_move() {
    status_move Active Done "$1" "$2.plain" || return 1
    (lib_roadmap_regen "$2.plain" "$2" "$(basename "$ROADMAP_READ")") 2> "$T/regen.err" || return 2
}

# blocked_milestones <roadmap.md>: one blocker= line per item that doesn't
# close; returns 1 when there is none.
blocked_milestones() {
    lib_roadmap_features "$1" > "$T/features.json" || fail "cannot parse the roadmap's milestones" "check the roadmap on $DEFAULT_BRANCH"
    [ "$(jq length "$T/features.json")" -gt 0 ] || { say "blocker=the roadmap lists no milestone"; return 0; }
    jq -r '.[] | select(.closes | not) | "blocker=\(.id) reads \(.status)"' "$T/features.json" > "$T/open.txt"
    [ -s "$T/open.txt" ] || return 1
    cat "$T/open.txt" >> "$T/out"
}

# open_sub_issues: one blocker= line per open sub-issue of the roadmap's
# issue, naming its own open closing pull request; returns 1 when every
# sub-issue is closed.
open_sub_issues() {
    local n st ref prs found=1
    gh api --method GET "repos/$REPO/issues/$RMN/sub_issues" --paginate --jq '.[] | "\(.number) \(.state)"' \
        > "$T/subs" 2> "$T/subs.err" < /dev/null \
        || fail "cannot read $RMI's sub-issues: $(lib_scrub < "$T/subs.err" | tr '\n' ' ')" "check gh's access to $REPO and tick again"
    while read -r n st; do
        [[ $n =~ ^[1-9][0-9]*$ ]] || fail "$RMI's sub-issues read [$n]" "tick again"
        [ "$st" = open ] || continue
        ref="$REPO#$n"
        prs=$(bash "$HELD_DIR/held-read.sh" --issue "$ref" --session "$SESSION" 2> /dev/null < /dev/null \
            | sed -n 's/^pr=\([^ ]*\) .*/\1 &/p' | grep -v ' via=roadmap' | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ *$//') || prs=
        say "blocker=$ref is open${prs:+, its pull request $prs}"
        found=0
    done < "$T/subs"
    return "$found"
}

# ---- take -------------------------------------------------------------------
do_take() {
    local rc=0 pr url
    [ -n "$RMI" ] && [ "$SETTING_ON" = 1 ] || finish held-off 0
    bash "$HELD_DIR/held-open.sh" --issue "$RMI" --branch "docs/roadmap-$RMN" --next-name --session "$SESSION" \
        > "$T/open" 2> "$T/open.err" < /dev/null || rc=$?
    case "$rc" in
        0)
            pr=$(line pr "$T/open"); url=$(line url "$T/open")
            [[ $pr =~ $RH_RE_REF ]] && [ "${BASH_REMATCH[1]}" = "$REPO" ] \
                || fail "held-open.sh printed no pull request in $REPO for $RMI" "tick again"
            ctx_get coord/held.json "$T/held.json" || echo '{}' > "$T/held.json"
            jq -c --arg i "$RMI" --arg p "$pr" '.[$i] = $p' "$T/held.json" > "$T/held.new" 2> /dev/null \
                || fail "coord/held.json is not a JSON object" "check the session's coord/held.json"
            ctx_put coord/held.json "$T/held.new"
            PR=$pr
            say "pr=$pr"
            case "$url" in https://github.com/*) say "url=$url" ;; esac
            finish held-taken 0
            ;;
        3|4)
            [ -n "$(line yielded_to "$T/open")" ] && say "yielded_to=$(line yielded_to "$T/open")"
            [ -n "$(line contested "$T/open")" ] && say "contested=$(line contested "$T/open")"
            if [ "$(line login "$T/open")" = keep ]; then takes_keep "$RMI"; fi
            finish held-declined 3 "$(line next "$T/open")"
            ;;
        *) fail "held-open.sh failed for $RMI: $(lib_scrub < "$T/open.err" | tr '\n' ' ')" "$(line next "$T/open")" ;;
    esac
}

# ---- check ------------------------------------------------------------------
do_check() {
    [ -n "$RMI" ] || finish held-off 0
    check_reads
    [ "$PR_STATE" = MERGED ] && finish held-merged-early 7 "$PR_URL merged before the roadmap's close-out; a person checks the roadmap on the default branch, and the run stops"
    back_to_draft
    refresh_step
    finish held-ok 0
}

# back_to_draft: a held head carrying Done while a milestone on the default
# branch no longer closes goes back to a draft first, so a ready pull request
# always carries Done, and then gets the revert commit. An interrupted return
# (a draft still carrying Done) gets the revert alone.
# The held head is read at $ROADMAP, the opening path, because the revert
# undoes this script's own Done move, which never moves the file; the
# default branch is read through lib_roadmap_at, which sets $ROADMAP_READ to
# the path it found, so its diagnostics name that path.
back_to_draft() {
    local rc=0 blob base
    lib_file_at "$ROADMAP" "$PR_HEAD" "$T/head.md"
    case $? in
        0) ;;
        1) return 0 ;;
        *) fail "cannot read $ROADMAP at $PR's head" "check gh's access to $REPO and tick again" ;;
    esac
    [ "$(fm_status "$T/head.md")" = Done ] || return 0
    default_branch
    lib_roadmap_at "$DEFAULT_BRANCH" "$T/main.md"
    case $? in
        0)
            cp "$T/out" "$T/out.keep"; : > "$T/open.txt"
            blocked_milestones "$T/main.md" || return 0
            { cat "$T/out.keep"; sed 's/^blocker=/reopened=/' "$T/open.txt"; } > "$T/out"
            ;;
        1) say "reopened=$ROADMAP is not on $DEFAULT_BRANCH" ;;
        *) fail "cannot read $ROADMAP_READ on $DEFAULT_BRANCH" "check gh's access to $REPO and tick again" ;;
    esac
    if [ "$PR_DRAFT" != true ]; then
        gh pr ready "$PRN" --repo "$REPO" --undo > /dev/null 2> "$T/undo.err" < /dev/null \
            || fail "returning $PR to a draft failed: $(lib_scrub < "$T/undo.err" | tr '\n' ' ')" "check gh's access to $REPO and tick again"
        PR_DRAFT=true
    fi
    status_move Done Active "$T/head.md" "$T/active.md" || fail "cannot move $ROADMAP back to Active" "tick again"
    # The close-out's commit may have corrected the table and graph too. When
    # the head is that commit's content, it goes back to the copy the branch
    # last had from the default branch, so nothing is left to conflict with it.
    base=$(gh api --method GET "repos/$REPO/compare/$DEFAULT_BRANCH...$PR_HEAD" --jq .merge_base_commit.sha 2> /dev/null < /dev/null) || base=
    if [[ $base =~ $RE_SHA ]] && lib_file_at "$ROADMAP" "$base" "$T/base.md" \
        && (done_move "$T/base.md" "$T/base.done") 2> /dev/null && cmp -s "$T/head.md" "$T/base.done"; then
        cp "$T/base.md" "$T/active.md"
    fi
    blob=$(gh api --method GET "repos/$REPO/contents/$ROADMAP?ref=$PR_HEAD" --jq .sha 2> /dev/null < /dev/null) || blob=
    [[ $blob =~ $RE_SHA ]] || fail "cannot read $ROADMAP's blob at $PR's head" "tick again" 5
    hl_contents_commit "$REPO" "$PR_HEADREF" "$ROADMAP" "$T/active.md" "Return the roadmap to active" "$blob" > "$T/commit" 2> "$T/commit.err" || rc=$?
    case "$rc" in
        0) say "draft=back"; say "$(sed -n 1p "$T/commit")" ;;
        *) fail "$PR is a draft again, and the revert commit failed: $(lib_scrub < "$T/commit.err" | tr '\n' ' ')" "run the check again: it finishes the revert" 5 ;;
    esac
    pr_view
}

# not_taken_over: stops when another session has taken the run over
# (coord-log.sh fence, the check land-merge.sh makes), or when that can't be
# read: its successor closes the roadmap out, so this session writes no more.
not_taken_over() {
    local f
    f=$(bash "$HERE/coord-log.sh" fence --session "$SESSION" 2> /dev/null < /dev/null)
    case $? in
        1) ;;
        0) fail "$(jq -r '.by' <<< "$f") has taken the run over, so $PR is its to close out" "stop: tick nothing more on $SESSION" ;;
        *) fail "whether another session has taken $SESSION over couldn't be read" "tick again" ;;
    esac
}

# ---- close-out --------------------------------------------------------------
# describe_pr: the title and body the pull request merges with, written over
# the ones it opened with. Text a person wrote there stays.
describe_pr() {
    local name rc=0
    name=$(basename "$ROADMAP_READ" .md); name=${name#ROADMAP-}
    {
        printf 'Marks the %s roadmap as done. Every milestone in it has landed or\nwas dropped, so nothing is left to build from it.\n\nCloses #%s.\n\n---\n\n' "$name" "$RMN"
        if cmp -s "$T/done.md" "$T/done.md.plain"; then
            printf 'The only change is the status in `%s`,\nfrom Active to Done.\n' "$ROADMAP_READ"
        else
            printf 'The status in `%s`\nmoves from Active to Done, and its table and graph now give each milestone\nthe status its own section has. No milestone'"'"'s section changes.\n' "$ROADMAP_READ"
        fi
    } > "$T/describe.md"
    bash "$HELD_BODY" describe --pr "$PR" --session "$SESSION" --title "docs(roadmap): mark $name done" \
        --body "$T/describe.md" > "$T/described" 2> "$T/described.err" < /dev/null || rc=$?
    [ "$rc" = 0 ] || fail "writing $PR's title and body failed: $(lib_scrub < "$T/described.err" | tr '\n' ' ')" "$(line next "$T/described")" 5
    case "$(line text "$T/described")" in
        none) fail "$PR isn't in the fleet's record, so its title and body weren't written" "take the roadmap again so its pull request is in the fleet's record, then run the close-out again" ;;
    esac
}

# ready_waiting <why>: the pull request waits for a person. Each check failing
# on it is named first, since no person can merge past a required one.
ready_waiting() {
    local failing
    # A cancelled check a newer run answers for isn't failing, as in the merge
    # verdict: checks-superseded.sh drops it first.
    bash "$PR_CHECKS" "$PRN" --repo "$REPO" --json name,bucket,startedAt,workflow,link \
        2> /dev/null < /dev/null | bash "$SUPERSEDED" --repo "$REPO" --head "$PR_HEAD" 2> /dev/null \
        | jq -r '[.[] | select(.bucket == "fail" or .bucket == "cancel") | .name] | unique | .[]' \
        > "$T/checks"
    lib_scrub < "$T/checks" | awk 'NR <= 10 { print "failing=" substr($0, 1, 120) }' >> "$T/out"
    failing=$(sed -n 's/^failing=//p' "$T/out" | tr '\n' ',' | sed 's/,$//; s/,/, /g')
    finish held-ready-waiting 10 "${failing:+these checks fail on $PR_URL: $failing. Fix what each one names first. }$1"
}

# head_shows <sha>: wait for the pull request to show the commit just made.
head_shows() {
    local waited=0
    while :; do
        pr_view
        [ "$PR_HEAD" = "$1" ] && return 0
        [ "$POLL" -gt 0 ] && [ "$waited" -lt "$WAIT" ] || break
        sleep "$POLL"
        waited=$((waited + POLL))
    done
    finish held-refresh-pending 11 "$PR_URL doesn't show the commit $1 yet; the close-out runs again and goes on once it does"
}

# The roadmap is read on the default branch through lib_roadmap_at, and every
# read and write after it uses the path it found, $ROADMAP_READ.
do_close() {
    local rc blob files posture why mline commit
    [ -n "$RMI" ] || finish held-off 0
    check_reads
    default_branch
    lib_roadmap_at "$DEFAULT_BRANCH" "$T/main.md"
    case $? in
        0) ;;
        1) say "blocker=$(lib_roadmap_where) is not on $DEFAULT_BRANCH"; finish held-blocked 4 "put the roadmap back on $DEFAULT_BRANCH, and the close-out runs again" ;;
        *) fail "cannot read $ROADMAP_READ on $DEFAULT_BRANCH" "check gh's access to $REPO and tick again" ;;
    esac
    if [ "$PR_STATE" = MERGED ]; then
        [ "$(fm_status "$T/main.md")" = Done ] \
            || finish held-merged-early 7 "$PR_URL merged before the roadmap's close-out; a person checks the roadmap on the default branch, and the run stops"
        mark_merged
    fi
    if blocked_milestones "$T/main.md"; then
        finish held-blocked 4 "each milestone named reads Done, Verified or Dropped on $DEFAULT_BRANCH before the roadmap closes"
    fi
    if open_sub_issues; then
        finish held-blocked 4 "each sub-issue named closes, through its own pull request, before the roadmap closes"
    fi
    rc=0
    refresh_core || rc=$?
    case "$rc" in
        0) say "refreshed=$REFRESHED" ;;
        4) finish held-blocked 4 "$RF_NEXT" ;;
        11) finish held-refresh-pending 11 "$RF_NEXT" ;;
    esac
    pr_view
    rc=0
    done_move "$T/main.md" "$T/done.md" || rc=$?
    case "$rc" in
        0) ;;
        1) say "blocker=$ROADMAP_READ reads $(fm_status "$T/main.md") on $DEFAULT_BRANCH, not Active"; finish held-blocked 4 "a person sets the roadmap Active on $DEFAULT_BRANCH, or closes $PR_URL" ;;
        *) fail "regenerating $ROADMAP_READ's table and graph failed: $(lib_scrub < "$T/regen.err" | tr '\n' ' ')" "run shirabe roadmap populate on $ROADMAP_READ, fix what it names on $DEFAULT_BRANCH, and run the close-out again" ;;
    esac
    lib_file_at "$ROADMAP_READ" "$PR_HEAD" "$T/head.md"
    case $? in
        0) ;;
        1) say "blocker=$ROADMAP_READ is not on the held branch"; finish held-blocked 4 "a person restores $ROADMAP_READ on $PR_URL's branch, with no force push" ;;
        *) fail "cannot read $ROADMAP_READ at $PR's head" "check gh's access to $REPO and tick again" ;;
    esac
    if ! cmp -s "$T/head.md" "$T/done.md"; then
        cmp -s "$T/head.md" "$T/main.md" || cmp -s "$T/head.md" "$T/done.md.plain" || {
            say "blocker=the held branch carries a change to $ROADMAP_READ other than the move to Done"
            finish held-blocked 4 "a person restores $PR_URL's branch to $DEFAULT_BRANCH's content, with no force push"
        }
        blob=$(gh api --method GET "repos/$REPO/contents/$ROADMAP_READ?ref=$PR_HEAD" --jq .sha 2> /dev/null < /dev/null) || blob=
        [[ $blob =~ $RE_SHA ]] || fail "cannot read $ROADMAP_READ's blob at $PR's head" "tick again"
        rc=0
        hl_contents_commit "$REPO" "$PR_HEADREF" "$ROADMAP_READ" "$T/done.md" "Mark the roadmap done" "$blob" > "$T/commit" 2> "$T/commit.err" || rc=$?
        case "$rc" in
            0) say "$(sed -n 1p "$T/commit")"; PR_HEAD=$(line commit "$T/commit") ;;
            3) fail "$PR's branch moved under the Done commit" "run the close-out again: it reads the branch fresh" 5 ;;
            *) fail "the Done commit on $PR failed: $(lib_scrub < "$T/commit.err" | tr '\n' ' ')" "run the close-out again: it finishes the commit" 5 ;;
        esac
    fi
    commit=$PR_HEAD
    # The diff the merge would land: exactly done_move's. Read between
    # commits: the pull request itself shows a commit some seconds after it.
    files=$(gh api --method GET "repos/$REPO/compare/$DEFAULT_BRANCH...$commit" --jq '.files[].filename' 2> /dev/null < /dev/null) \
        || fail "cannot read the files $commit changes" "tick again"
    lib_file_at "$ROADMAP_READ" "$PR_HEAD" "$T/check.md" || fail "cannot read $ROADMAP_READ at $PR's head" "tick again"
    if [ "$files" != "$ROADMAP_READ" ] || ! cmp -s "$T/check.md" "$T/done.md"; then
        say "blocker=$PR's diff is not exactly the roadmap's move to Done"
        finish held-blocked 4 "a person removes every other change from $PR_URL's branch, with no force push, and the close-out runs again"
    fi
    describe_pr
    if [ "$PR_DRAFT" = true ]; then
        not_taken_over
        gh pr ready "$PRN" --repo "$REPO" > /dev/null 2> "$T/ready.err" < /dev/null \
            || fail "marking $PR ready failed: $(lib_scrub < "$T/ready.err" | tr '\n' ' ')" "run the close-out again: it marks it ready" 5
    fi
    say "ready=yes"
    posture=$(bash "$POSTURE" --session "$SESSION" --no-seal 2> /dev/null < /dev/null) || posture=
    case " $posture " in
        *" merge:permit "*) ;;
        *)
            why=$(printf '%s\n' "$posture" | tr ' ' '\n' | sed -n 's/^merge:\([a-z]*\)$/\1/p' | sed -n 1p)
            ready_waiting "the run's posture reads merge:${why:-unread}, so a person who merges roadmap changes merges $PR_URL"
            ;;
    esac
    head_shows "$commit"
    # The merge goes through merge-exec.sh, the repository's one merge call:
    # it computes its own verdict at the head checked above and merges pinned
    # to it, with the fixed message below.
    printf 'Mark the roadmap done\n' > "$T/merge.msg"
    not_taken_over
    rc=0
    mline=$(bash "$MERGE_EXEC" "$REPO" "$PRN" "$PR_HEAD" "$T/merge.msg" 2> "$T/merge.err" < /dev/null) || rc=$?
    case "$rc:$mline" in
        0:merge-called:*) ;;
        0:merge-refused:not-merged:merge-call-failed)
            why="GitHub refused the merge"
            if grep -Eiq 'HTTP 40[13]|permission|not authorized' "$T/merge.err"; then why="the login can't merge on $REPO"
            elif grep -Eiq 'merge method|squash' "$T/merge.err"; then why="$REPO doesn't allow the merge method"
            elif grep -Eiq 'HTTP 409|modified' "$T/merge.err"; then why="$PR's head moved after the close-out checked it"
            elif grep -Eiq 'protected|required|review' "$T/merge.err"; then why="a branch rule on $DEFAULT_BRANCH holds the merge"
            fi
            ready_waiting "$why; a person who merges roadmap changes merges $PR_URL"
            ;;
        0:merge-refused:pending:*)
            # A check still running, or GitHub still computing the merge
            # state, is a wait: the close-out runs again and merges then.
            finish held-refresh-pending 11 "the merge verdict reads ${mline#merge-refused:}: $PR_URL's checks are still running; the close-out runs again and merges once they finish"
            ;;
        0:merge-refused:*)
            ready_waiting "the merge verdict reads ${mline#merge-refused:}; a person who merges roadmap changes merges $PR_URL"
            ;;
        *) fail "the merge of $PR failed: $(lib_scrub < "$T/merge.err" | tr '\n' ' ')" "tick again" ;;
    esac
    # merge-called isn't merged: only a live read of MERGED marks it.
    pr_view
    [ "$PR_STATE" = MERGED ] \
        || finish held-ready-waiting 10 "GitHub took the merge call and $PR reads $PR_STATE; the close-out runs again and marks it once it reads merged"
    mark_merged
}

# mark_merged: the record marks the pull request merged; held=merged.
mark_merged() {
    local rc=0
    bash "$HELD_DIR/held-mark.sh" --pr "$PR" --state merged --session "$SESSION" > "$T/mark" 2> "$T/mark.err" < /dev/null || rc=$?
    case "$rc" in
        0|3) finish held-merged 0 ;;
        *) fail "$PR merged, and marking it merged failed: $(lib_scrub < "$T/mark.err" | tr '\n' ' ')" "run the close-out again: it marks it merged" 5 ;;
    esac
}

# ---- hand-back --------------------------------------------------------------
do_hand_back() {
    local rc=0
    # No held pull request to hand back: the hand-back goes on as it did.
    [ -n "$RMI" ] && { [ "$SETTING_ON" = 1 ] || [ -n "$PR" ]; } || finish held-clear 0
    lib_run_found || fail "the run has no found record" "tick again"
    rs_record "$T/rec.json" "side_effects work" || rc=$?
    [ "$rc" = 0 ] || fail "cannot read the record: $(lib_scrub < "$T/rec.json.err" 2> /dev/null | head -1)" "tick again"
    jq -r '((.work // [])[] | select(.kind == "verdict-owed") | "blocker=\(.item): its verdict is owed"),
        ((.side_effects // [])[] | "blocker=\(.action) \(.target) is in flight")' "$T/rec.json" > "$T/hb.txt" \
        || fail "cannot read the record" "tick again"
    if [ -s "$T/hb.txt" ]; then
        cat "$T/hb.txt" >> "$T/out"
        finish held-blocked 4 "give each owed verdict and confirm or drop each side effect, and the hand-back runs again"
    fi
    finish held-clear 0
}

# ---- refresh ----------------------------------------------------------------
do_refresh() {
    [ -n "$RMI" ] || finish held-off 0
    check_reads
    [ "$PR_STATE" = MERGED ] && finish held-merged-early 7 "$PR_URL merged before the roadmap's close-out; a person checks the roadmap on the default branch, and the run stops"
    refresh_step
    finish held-refreshed 0
}

setting_read
roadmap_issue
held_pr
case "$SUB" in
    take) do_take ;;
    check) do_check ;;
    refresh) do_refresh ;;
    close-out) do_close ;;
    hand-back) do_hand_back ;;
esac
