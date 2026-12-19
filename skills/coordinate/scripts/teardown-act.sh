#!/usr/bin/env bash
# teardown-act.sh -- what a teardown pass does about the items niwa held a
# retired unit's instance for (docs/designs/current/DESIGN-coordinator-teardown-question.md,
# Decision 3), once, before the pass asks niwa again.
#
# Usage:
#   teardown-act.sh --session <s> --instance <name> --path <instance path>
#       --topic <t> --dispatch <id> [--job-session <id>] [--job <id>]
#       [--pr '<owner/repo>#<n> <sha>']...
#       Reads the held answer teardown-ask.sh stored (coord/teardown_answer.json),
#       checks the unit's lineage, and acts once on each item niwa names that
#       the coordinator caused:
#         - committed work on the unit's recorded branch whose pull request
#           merged (the verdict's --pr lines, read again from GitHub):
#           `niwa release add <instance> --repo <repo> --branch <branch> --pr <n>`;
#         - committed work with no merged pull request: a push of that branch
#           to https://github.com/<owner/repo>.git, the repository the unit's
#           Holdings row recorded at dispatch, passed explicitly, never the
#           clone's configured remote;
#         - uncommitted work: committed first, adding only tracked files that
#           changed and untracked files the unit's record lists (the context
#           key coord/unit_files/<topic>, one repository-relative path per
#           `<repo>/<path>` line), then pushed as above. A path whose name
#           matches a secret-file pattern (`.env`, `.env.*`, `*.pem`, `*key*`,
#           `credentials*`, any path component, any case) refuses the commit
#           and the item stays held;
#         - the unit's own live session (the item names the instance, its
#           path, the job's session id or the job id): `niwa stop <instance>`.
#       A held item names its clone by its path under the instance: a plain
#       name (`app`) or a group and a name (`tools/app`), each part a plain
#       name, so no `..`, no leading `/`, and the physical path stays inside
#       the instance. Its kind is read from one closed table (dispatch-common.sh,
#       DC_LOSS_CLASSES) by equality.
#       Any other item (a stash, another command's use, a gate's refusal, a
#       branch that isn't the unit's) gets no act.
#
#       Every git call runs through one invocation with hooks, fsmonitor, the
#       pager and every protocol transport off, and a push turns https on for
#       that one call only and rewrites no URL (the pushed URL is also its own
#       rewrite target, so a clone's own insteadOf entries can't change it).
#       Nothing is built from niwa's words: repository, branch and session
#       values pass fixed patterns first, and the commands are argument lists.
#
#       Lineage: the instance's row in `niwa list --json` must carry the same
#       dispatch id the sealed verdict names, and the unit's Holdings row must
#       exist. Otherwise no act runs.
#
#       Each act, refusal and failure is one `Teardown held:` entry on the
#       record (state-entry.sh). The pass asks niwa once more when this exits 0.
#
# Output: progress lines, then one last line `teardown-act: acted: <what>`,
# `teardown-act: no act: <why>`, `teardown-act: could not check: <why>` or
# `teardown-act: lineage: <why>`.
#
# Exit codes: 0 at least one act ran and succeeded; 1 no act ran or none
# succeeded; 5 what a clone holds could not be checked (git ls-files,
# hash-object or diff-index failed, the hashes don't match the files one for
# one, or the unit's file list exists and can't be read), so no further act
# ran; 13 the lineage doesn't match; 2 the answer
# could not be read or the workspace root could not be found; 64 usage.
#
# Environment: NIWA, KOTO, GH and GIT name the tools (tests); TEARDOWN_ACT_SECS
# (each git or niwa call's bound, default 120). bash 3.2.
set -uo pipefail

PROG=teardown-act
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"
NIWA="${NIWA:-niwa}"
GH="${GH:-gh}"
GIT="${GIT:-git}"
ACT_SECS="${TEARDOWN_ACT_SECS:-120}"

usage() { sed -n '/^# Usage:/,/^#       Reads the held/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }

SESSION="" INSTANCE="" IPATH="" TOPIC="" DISPATCH="" SID="" JOB=""
PRS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --instance) [ $# -ge 2 ] || usage; INSTANCE="$2"; shift 2 ;;
        --path) [ $# -ge 2 ] || usage; IPATH="$2"; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; TOPIC="$2"; shift 2 ;;
        --dispatch) [ $# -ge 2 ] || usage; DISPATCH="$2"; shift 2 ;;
        --job-session) [ $# -ge 2 ] || usage; SID="$2"; shift 2 ;;
        --job) [ $# -ge 2 ] || usage; JOB="$2"; shift 2 ;;
        --pr) [ $# -ge 2 ] || usage; PRS="$PRS$2"$'\n'; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] && [ -n "$INSTANCE" ] && [ -n "$IPATH" ] && [ -n "$TOPIC" ] || usage
grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]*$' <<<"$INSTANCE" || usage
dc_valid_topic "$TOPIC" || usage
case "$IPATH" in /*) ;; *) usage ;; esac

umask 077
T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-act.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

say() { printf '%s: %s\n' "$PROG" "$*"; }
clean() { LC_ALL=C tr -d '\000-\037\177' | cut -c1-"${1:-300}"; }

# entry <text>: one `Teardown held:` record entry. One that can't be written is
# said on stderr and changes nothing else.
entry() {
    printf 'Teardown held: %s' "$1" | clean 1500 >"$T/entry.txt"
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/entry.txt" </dev/null >"$T/entry.out" 2>"$T/entry.err" \
        || say "no record entry: $(tail -n 1 "$T/entry.err" | clean 200)" >&2
}

ROOT=$(dc_workspace_root) || { say "no workspace root found" >&2; exit 2; }

# The answer this acts on: the one teardown-ask.sh just stored, held, for this
# instance.
"$KOTO" context get "$SESSION" coord/teardown_answer.json >"$T/answer.json" 2>/dev/null \
    && jq -e --arg i "$INSTANCE" '.answer == "held" and .instance == $i' "$T/answer.json" >/dev/null 2>&1 \
    || { say "the stored answer is not a held answer for $INSTANCE" >&2; exit 2; }

# ---------------------------------------------------------------------------
# Lineage: the instance is this coordinator's own dispatch.
lineage_fail() {
    entry "no act on $INSTANCE: $1."
    say "lineage: $1"
    exit 13
}
case "$DISPATCH" in
    ''|-|invalid) lineage_fail "the sealed verdict names no dispatch id" ;;
esac
grep -Eq '^[A-Za-z0-9._:-]{1,128}$' <<<"$DISPATCH" || lineage_fail "the sealed verdict's dispatch id is not one this pass reads"
(cd "$ROOT" && "$NIWA" list --json </dev/null) >"$T/list.json" 2>/dev/null \
    || lineage_fail "niwa list could not be read"
jq -e --arg n "$INSTANCE" --arg p "$IPATH" --arg d "$DISPATCH" \
    'type == "array" and any(.[]; type == "object" and .name == $n and .path == $p and (.dispatch_id // "") == $d)' "$T/list.json" >/dev/null 2>&1 \
    || lineage_fail "niwa's listing of $INSTANCE does not carry the dispatch id the unit was sealed with"
bash "${DC_RECORD_HOLDING:-$HERE/state-holding.sh}" --read --topic "$TOPIC" --session "$SESSION" >"$T/row.json" 2>/dev/null \
    && jq -e --arg t "$TOPIC" 'type == "object" and .worker == $t' "$T/row.json" >/dev/null 2>&1 \
    || lineage_fail "the record holds no row for $TOPIC"
ROWREPO=$(jq -r '.repo // ""' "$T/row.json")
ROWBRANCH=$(jq -r '.branch // ""' "$T/row.json")
grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$ROWREPO" || lineage_fail "the unit's row names no repository"
case "/$ROWREPO/" in */./* | */../*) lineage_fail "the unit's row names no repository" ;; esac
URL="https://github.com/$ROWREPO.git"

# ---------------------------------------------------------------------------
# git, one way. The clone is the worker's: its own configuration (clean
# filters, proxies, ssh commands, rewrites) and attributes must never run. So
# nothing here uses a command that applies them to the clone's files, and the
# push is made from a throwaway repository of ours that borrows the clone's
# objects, never from the clone. Beyond that, no hook, fsmonitor, pager or
# transport runs, and a push opens https for its own call and rewrites nothing.
hg() {
    local d=$1
    shift
    GIT_ALLOW_PROTOCOL=none GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 GIT_ASKPASS='' SSH_ASKPASS='' \
        dc_with_deadline "$ACT_SECS" "$GIT" --no-pager --no-optional-locks -c core.fsmonitor= -c core.hooksPath=/dev/null \
        -c protocol.allow=never -c log.showSignature=false -c commit.gpgsign=false -C "$d" "$@"
}
# hg_in: the same call without the background deadline, for the one command
# that reads a list on stdin (a background job's stdin is /dev/null).
hg_in() {
    local d=$1
    shift
    GIT_ALLOW_PROTOCOL=none GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 GIT_ASKPASS='' SSH_ASKPASS='' \
        "$GIT" --no-pager --no-optional-locks -c core.fsmonitor= -c core.hooksPath=/dev/null \
        -c protocol.allow=never -c log.showSignature=false -c commit.gpgsign=false -C "$d" "$@"
}
# hg_push <clone dir> <branch>: pushes the branch's commit from a bare
# repository made here, whose only link to the clone is its objects directory
# (an alternate). The clone's config, attributes and hooks are never read. gh
# is the credential helper, as github-refs.sh has it, so a private repository
# the gh login can write is pushed on a host with no other helper.
hg_push() {
    local d=$1 b=$2 helper sha obj gd
    sha=$(hg "$d" rev-parse -q --verify "refs/heads/$b^{commit}" 2>/dev/null) || return 1
    obj=$(hg "$d" rev-parse --git-path objects 2>/dev/null) || return 1
    case "$obj" in /*) ;; *) obj="$d/$obj" ;; esac
    gd="$T/push.git"
    rm -rf "$gd"
    "$GIT" init -q --bare --template= "$gd" >/dev/null 2>&1 || return 1
    printf '%s\n' "$obj" >"$gd/objects/info/alternates" || return 1
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$GIT" --git-dir="$gd" -c core.hooksPath=/dev/null update-ref "refs/heads/$b" "$sha" || return 1
    helper="!$(printf '%q' "$GH") auth git-credential"
    GIT_ALLOW_PROTOCOL=https GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 GIT_ASKPASS='' SSH_ASKPASS='' \
        dc_with_deadline "$ACT_SECS" "$GIT" --no-pager --no-optional-locks -c core.fsmonitor= -c core.hooksPath=/dev/null \
        -c protocol.allow=never -c protocol.https.allow=always \
        -c "url.$URL.insteadOf=$URL" -c "url.$URL.pushInsteadOf=$URL" \
        -c core.askPass= -c credential.interactive=false -c credential.helper= \
        -c "credential.helper=$helper" --git-dir="$gd" \
        push --no-verify "$URL" "refs/heads/$b:refs/heads/$b"
}

secret_name() {
    local p=$1 c lc
    local IFS=/
    # shellcheck disable=SC2086 # split on / on purpose
    set -- $p
    for c in "$@"; do
        lc=$(printf '%s' "$c" | tr '[:upper:]' '[:lower:]')
        case "$lc" in
            .env | .env.* | *.pem | *key* | credentials*) return 0 ;;
        esac
    done
    return 1
}

# clone_dir <repo>: the physical path of the instance's clone, under the
# instance, never through a link; prints nothing when there is none.
clone_dir() {
    local d="$IPATH/$1" p
    [ -d "$d" ] && [ ! -L "$d" ] || return 1
    p=$(cd -P "$d" 2>/dev/null && pwd -P) || return 1
    case "$p" in "$IPATH"/*) printf '%s' "$p" ;; *) return 1 ;; esac
}

ACTED="" DONE=0
note_act() { ACTED="${ACTED:+$ACTED; }$1"; DONE=$((DONE + 1)); entry "acted on $INSTANCE: $1."; say "$1"; }
note_no() { ACTED="${ACTED:+$ACTED; }no act: $1"; entry "no act on $INSTANCE: $1."; say "no act: $1"; }
# cannot_check <why>: a step that reads what the worker left failed, so what is
# uncommitted is unknown. Reading every file as unchanged would treat real
# work as clean, so the act stops here, with no further act and exit 5: the
# pass leaves the unit live and removes nothing.
cannot_check() { entry "no act on $INSTANCE: could not check: $1."; say "could not check: $1"; exit 5; }

# commit_dirty <repo> <dir> <branch>: 0 committed (or nothing left to commit),
# 1 refused or failed. Only plumbing that applies no filter runs on the
# worker's files: what changed is found by hashing each tracked file as it is
# and comparing it to the index, never through a command that runs the clone's
# clean filters (ls-files -m, status, add, commit -a).
commit_dirty() {
    local repo=$1 d=$2 b=$3 p cur n=0 refused="" mode sha tree parent new ixp
    cur=$(hg "$d" symbolic-ref --short -q HEAD 2>/dev/null) || cur=""
    [ "$cur" = "$b" ] || { note_no "$repo has $cur checked out, not the unit's branch $b"; return 1; }
    # The tracked regular files, as the index has them: sha, then path.
    hg "$d" ls-files -s -z >"$T/lsfiles0" 2>"$T/git.out" \
        || cannot_check "git ls-files failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"
    tr '\0' '\n' <"$T/lsfiles0" \
        | awk -F'\t' '{ split($1, a, " "); if (a[3] == 0 && (a[1] == "100644" || a[1] == "100755")) print a[2] "\t" $2 }' >"$T/index" \
        || cannot_check "the index of $repo could not be read"
    : >"$T/present"; : >"$T/deleted"
    while IFS=$'\t' read -r sha p; do
        case "$p" in '' | /* | ../* | */../* | .. | -*) continue ;; esac
        if [ -f "$d/$p" ] && [ ! -L "$d/$p" ]; then printf '%s\n' "$p" >>"$T/present"
        elif [ ! -e "$d/$p" ] && [ ! -L "$d/$p" ]; then printf '%s\n' "$p" >>"$T/deleted"
        fi
    done <"$T/index"
    # Tracked files whose content differs from the index entry.
    : >"$T/changed"
    if [ -s "$T/present" ]; then
        hg_in "$d" hash-object --no-filters --stdin-paths <"$T/present" >"$T/hashes" 2>"$T/git.out" \
            || cannot_check "git hash-object failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"
        [ "$(grep -c . "$T/hashes")" = "$(grep -c . "$T/present")" ] \
            || cannot_check "git hash-object gave $(grep -c . "$T/hashes") hashes for $(grep -c . "$T/present") files in $repo"
        # The hashes come back one per line in the order of the paths; read
        # the two side by side (no paste: a host may not have it).
        while IFS= read -r sha <&3 && IFS= read -r p <&4; do
            grep -Eq '^[0-9a-f]{40}([0-9a-f]{24})?$' <<<"$sha" || cannot_check "git hash-object gave no hash for a file in $repo"
            grep -qxF "$sha	$p" "$T/index"
            case $? in
                0) ;;
                1) printf '%s\n' "$p" >>"$T/changed" ;;
                *) cannot_check "the hashes of $repo could not be compared" ;;
            esac
        done 3<"$T/hashes" 4<"$T/present"
    fi
    # Untracked files the unit's record lists, when they are regular files.
    # A list that doesn't exist names none; one that exists and can't be read
    # leaves what to add unknown.
    : >"$T/uf"
    "$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1
    case $? in
        0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" >"$T/uf" 2>/dev/null || cannot_check "the unit's file list can't be read" ;;
        1) ;;
        *) cannot_check "the unit's file list can't be checked" ;;
    esac
    # The unit's file list names files under the repository's own name.
    sed -n "s|^${repo##*/}/||p" "$T/uf" | sort -u >"$T/listed"
    : >"$T/listed_ok"
    while IFS= read -r p; do
        case "$p" in '' | /* | ../* | */../* | .. | -*) refused="$refused $p"; continue ;; esac
        [ -f "$d/$p" ] && [ ! -L "$d/$p" ] && printf '%s\n' "$p" >>"$T/listed_ok"
    done <"$T/listed"
    # Paths already staged, which the commit takes as they stand.
    hg "$d" diff-index --cached --name-only -z HEAD >"$T/staged0" 2>"$T/git.out" \
        || cannot_check "git diff-index failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"
    tr '\0' '\n' <"$T/staged0" >"$T/staged"
    sort -u "$T/changed" "$T/deleted" "$T/listed_ok" "$T/staged" | sed '/^$/d' >"$T/paths"
    while IFS= read -r p; do
        secret_name "$p" && refused="$refused $p"
    done <"$T/paths"
    if [ -n "$refused" ]; then
        note_no "$repo has uncommitted work with a path that looks like a secret or is not one this pass adds ($(printf '%s' "$refused" | clean 200)); nothing was committed"
        return 1
    fi
    n=$(grep -c . "$T/paths")
    [ "$n" -gt 0 ] || return 0
    # Everything goes through a throwaway index loaded from the real index's
    # entries, and the worktree's changes go into it by hash, with no filter.
    # The clone's own index is never written until the commit exists: writing
    # an index compares a file written in the same second by content, through
    # the clone's clean filter.
    rm -f "$T/idx"
    hg "$d" ls-files -s -z >"$T/lsfiles" 2>"$T/git.out" \
        && GIT_INDEX_FILE="$T/idx" hg_in "$d" update-index -z --index-info <"$T/lsfiles" >>"$T/git.out" 2>&1 \
        || { note_no "git could not read the index of $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
    while IFS= read -r p; do
        if grep -qxF "$p" "$T/deleted"; then
            GIT_INDEX_FILE="$T/idx" hg "$d" update-index --force-remove -- "$p" >"$T/git.out" 2>&1 || { note_no "git update-index failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
        elif grep -qxF "$p" "$T/changed" || grep -qxF "$p" "$T/listed_ok"; then
            sha=$(hg "$d" hash-object -w --no-filters -- "$p" 2>"$T/git.out") || { note_no "git hash-object failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
            mode=100644
            [ -x "$d/$p" ] && mode=100755
            GIT_INDEX_FILE="$T/idx" hg "$d" update-index --add --cacheinfo "$mode,$sha,$p" >"$T/git.out" 2>&1 || { note_no "git update-index failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
        fi
    done <"$T/paths"
    tree=$(GIT_INDEX_FILE="$T/idx" hg "$d" write-tree 2>"$T/git.out") || { note_no "git write-tree failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
    parent=$(hg "$d" rev-parse -q --verify HEAD 2>/dev/null) || { note_no "$repo has no commit to build on"; return 1; }
    [ "$tree" != "$(hg "$d" rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null)" ] || return 0
    # An identity only where none is configured.
    if [ -z "$(hg "$d" config --get user.email 2>/dev/null)" ]; then
        export GIT_AUTHOR_NAME=teardown GIT_AUTHOR_EMAIL=teardown@localhost GIT_COMMITTER_NAME=teardown GIT_COMMITTER_EMAIL=teardown@localhost
    fi
    new=$(hg "$d" commit-tree "$tree" -p "$parent" -m "Work left in the instance when $TOPIC was retired" 2>"$T/git.out") \
        || { note_no "git commit-tree failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
    hg "$d" update-ref -m "teardown: work left in the instance" "refs/heads/$b" "$new" "$parent" >"$T/git.out" 2>&1 \
        || { note_no "git update-ref failed in $repo: $(tail -n 1 "$T/git.out" | clean 200)"; return 1; }
    # The clone's index becomes the one the commit was made from, so the work
    # no longer reads as uncommitted. The commit stands whether or not this works.
    ixp=$(hg "$d" rev-parse --git-path index 2>/dev/null) || ixp=""
    case "$ixp" in /*) ;; *) ixp="$d/$ixp" ;; esac
    if [ -n "$ixp" ] && cp "$T/idx" "$ixp.teardown" 2>/dev/null; then
        mv -f "$ixp.teardown" "$ixp" 2>/dev/null || rm -f "$ixp.teardown"
    fi
    note_act "committed $n path(s) of $repo on $b"
    return 0
}

# push_branch <repo> <dir> <branch>
push_branch() {
    local repo=$1 d=$2 b=$3 head
    head=$(hg "$d" rev-parse -q --verify "refs/heads/$b" 2>/dev/null) || head=""
    if hg_push "$d" "$b" >"$T/git.out" 2>&1; then
        note_act "pushed $b of $repo to $URL${head:+ at $head}"
        return 0
    fi
    note_no "the push of $b of $repo to $URL failed: $(tail -n 1 "$T/git.out" | clean 200)"
    return 1
}

# pr_for <repo>: the verdict's merged pull request for the unit's branch in the
# clone <repo> names, as `<owner/repo> <n> <sha>`, read again from GitHub.
pr_for() {
    local line r n sha st oid
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        r=${line%%#*}
        n=${line#*#}; n=${n%% *}
        sha=${line##* }
        [ "${r##*/}" = "$1" ] || continue
        grep -Eq '^[0-9]+$' <<<"$n" && grep -Eq '^[0-9a-f]{40}$' <<<"$sha" || continue
        grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$r" || continue
        st=$(dc_with_deadline "$ACT_SECS" "$GH" pr view "$n" --repo "$r" --json state,mergeCommit 2>/dev/null) || continue
        oid=$(jq -r 'select(.state == "MERGED") | .mergeCommit.oid // empty' <<<"$st" 2>/dev/null)
        [ "$oid" = "$sha" ] || continue
        printf '%s %s %s' "$r" "$n" "$sha"
        return 0
    done <<<"$PRS"
    return 1
}

# ---------------------------------------------------------------------------
# The items, one line each: class, repo, branch, session, joined by US so an
# empty field stays empty. niwa's words are matched, never run.
jq -r --arg classes "$DC_LOSS_CLASSES" '
    ($classes | split("\n") | map(split("|") | {key: .[0], value: .[1]}) | from_entries) as $m
    | (.losses // [])[] | select(type == "object")
    | (($m[((.kind // "") | tostring)] // "other") | if . == "untracked" then "dirty" else . end) as $c
    | [ $c,
        ((.repo // "") | tostring),
        ((.branch // ((.detail // "") | tostring | capture("(?:^|[ ])on (?<b>[A-Za-z0-9._/-]+)$") | .b) // "") | tostring),
        ((.session // .session_id // .short_id // .target // "") | tostring) ]
    | join("\u001f")' "$T/answer.json" 2>/dev/null | awk '!seen[$0]++' >"$T/items"
if [ ! -s "$T/items" ]; then
    say "no act: the held answer names no item"
    exit 1
fi

PUSHED=""
# The last parts that more than one held clone path shares.
SHARED=$(awk -F'\037' '($1 == "dirty" || $1 == "commits") && $2 != "" { n = split($2, p, "/"); if (!(($2) in seen)) { seen[$2] = 1; c[p[n]]++ } } END { for (k in c) if (c[k] > 1) printf "%s ", k }' "$T/items")
while IFS=$'\037' read -r CLASS REPO BRANCH SESS; do
    case "$CLASS" in
        session)
            # niwa lists a session by its full id, a UUID whose first eight
            # characters are the job's short id.
            if [ -n "$SESS" ] && { [ "$SESS" = "$INSTANCE" ] || [ "$SESS" = "$IPATH" ] || [ "$SESS" = "$SID" ] || [ "$SESS" = "$JOB" ] \
                || { [ -n "$JOB" ] && { [ "$SESS" = "${JOB:0:8}" ] || { [ "${SESS:0:8}" = "$JOB" ] && grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' <<<"$SESS"; }; }; }; }; then
                if (cd "$ROOT" && dc_with_deadline "$ACT_SECS" "$NIWA" stop "$INSTANCE" </dev/null) >"$T/stop.out" 2>&1; then
                    note_act "stopped the unit's own session in $INSTANCE with niwa stop"
                else
                    note_no "niwa stop of $INSTANCE failed: $(tail -n 1 "$T/stop.out" | clean 200)"
                fi
            else
                note_no "a live session held $INSTANCE and it is not the unit's own"
            fi ;;
        dirty | commits)
            if ! dc_valid_repo_rel "$REPO"; then
                note_no "a held item names a repository this pass does not act on"
                continue
            fi
            # The unit's record names a repository by its bare name, so two held
            # clones that share a last part can't be told apart by it.
            case " $SHARED " in *" ${REPO##*/} "*)
                note_no "two held repositories are both named ${REPO##*/}, and the unit's record can't say which is its own"
                continue ;;
            esac
            if ! D=$(clone_dir "$REPO"); then
                note_no "$REPO has no clone under $INSTANCE"
                continue
            fi
            if [ -z "$BRANCH" ]; then
                BRANCH=$(hg "$D" symbolic-ref --short -q HEAD 2>/dev/null) || BRANCH=""
            fi
            if ! dc_valid_branch "$BRANCH"; then
                note_no "a held item in $REPO names no branch this pass acts on"
                continue
            fi
            if [ "$BRANCH" != "$ROWBRANCH" ] || [ "${ROWREPO##*/}" != "${REPO##*/}" ]; then
                note_no "$BRANCH of $REPO is not the unit's recorded branch and repository"
                continue
            fi
            if [ "$CLASS" = commits ] && PR=$(pr_for "${REPO##*/}"); then
                set -- $PR
                if (cd "$ROOT" && dc_with_deadline "$ACT_SECS" "$NIWA" release add "$INSTANCE" --repo "$REPO" --branch "$BRANCH" --pr "$2" </dev/null) >"$T/rel.out" 2>&1; then
                    note_act "released $BRANCH of $REPO on the proof of merged pull request $1#$2"
                else
                    note_no "niwa release add for $BRANCH of $REPO failed: $(tail -n 1 "$T/rel.out" | clean 200)"
                fi
                continue
            fi
            if [ "$CLASS" = dirty ]; then
                commit_dirty "$REPO" "$D" "$BRANCH" || continue
            fi
            HEADNOW=$(hg "$D" rev-parse -q --verify "refs/heads/$BRANCH" 2>/dev/null) || HEADNOW=""
            case " $PUSHED " in *" $REPO:$BRANCH:$HEADNOW "*) continue ;; esac
            PUSHED="$PUSHED $REPO:$BRANCH:$HEADNOW"
            push_branch "$REPO" "$D" "$BRANCH" ;;
        *) note_no "a held item of a kind this pass does not act on ($REPO)" ;;
    esac
done <"$T/items"

if [ "$DONE" -gt 0 ]; then
    say "acted: $ACTED"
    exit 0
fi
say "no act: ${ACTED:-no item called for one}"
exit 1
