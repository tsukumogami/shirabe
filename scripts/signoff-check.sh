#!/usr/bin/env bash
# signoff-check.sh -- which suite-list entries a hosted job may skip because a
# local run already signed them off on the pull request's head commit.
#
# A local run (scripts/local-ci.sh) that passes a unit posts a commit status
# on the commit it tested when that commit is pushed (scripts/local-ci-post.sh):
#   context      local-ci/<unit id>@<linux|macos>
#   state        success
#   description  def=<map blob> base=<default-branch commit>
# This script decides, for each entry of a suite list a hosted job is about to
# run, whether such a sign-off stands for it. It never waits for one: what is
# on the commit when it asks is all it reads.
#
# Usage: signoff-check.sh --repo <owner/repo> --sha <head sha> --base <commit>
#                         --list <list path from the root> [--platform linux|macos]
#                         -- <entry>...
#
#   --sha       the pull request's head commit, where the statuses are
#   --base      the commit the hosted run merged the pull request with (on a
#               pull_request run, the merge commit's first parent)
#   --list      the suite list the entries are on, as a unit's `run` names it
#   --platform  the job's platform; the host's own when not given
#
# Run it from the root of the hosted checkout: the verification map is read
# from the tree there (.claude/shirabe-extensions/verification-map.json) and
# history from its repository. GH_TOKEN is gh's token; without one nothing is
# read.
#
# An entry is skipped only when every unit whose `run` is
# `scripts/run-suites.sh --list <list> --only <entry>` has a valid sign-off,
# and at least one unit does. A sign-off is valid when all of these hold:
#   1. the newest result named `local-ci/<id>@<p>` on the head commit, across
#      statuses and check runs (scripts/signoff-read.sh), is a status with
#      state success, posted by an account of type User, not a Bot or an App;
#   2. p fits the unit's class: linux for a linux-bound unit (and one with no
#      class), the job's platform for a per-platform unit, either for a
#      neutral one, which is valid when either context is;
#   3. the description is exactly `def=<hex> base=<hex>`;
#   4. the map at `base` (git rev-parse <base>:<map>) is the blob `def`, and
#      the unit the tested tree's map defines is the one that map defines;
#   5. `base` is an ancestor of --base, and no commit from `base` to --base
#      (merges included, by what each brought onto the first parent) touches:
#      the unit's paths, or the entry's when the unit has none (an entry
#      whose paths are `*` is refused on any change); the map; the list; the
#      suite runner and its protected files (SUITE_RUN_PROTECTED in
#      scripts/lib/suite-run.sh, .github/actions/, .github/workflows/); the
#      local runner (scripts/local-ci.sh, scripts/local-ci/); the drift check
#      (scripts/check-ci-coverage.sh, scripts/ci-coverage-lib.sh,
#      skills/work-on/scripts/verification-lib.sh); and this check and its
#      reader.
# Two kinds of entry are never skipped: the drift check's (an entry whose
# command names scripts/check-ci-coverage.sh) and an entry no unit names.
# And nothing is skipped at all when the pull request itself changes a file
# that decides or performs the skip, read from
# `git diff --name-only <--base>...<--sha>`: the runner's protected files
# (_sr_protected in scripts/lib/suite-run.sh: SUITE_RUN_PROTECTED, the list,
# .github/actions/, .github/workflows/), every scripts/ci/*.list, the map,
# the local runner and its poster and pre-push hook, the drift check, and
# this check, its reader and the start-of-job step. A diff that can't be
# computed (a head commit the clone doesn't have) skips nothing either.
#
# Output, on stdout, one line per entry in the order given:
#   signoff: skip <entry>: signed off locally (<context>[, <context>...])
#   signoff: run <entry>: <why not>
# The skip lines are the set of entries to skip.
#
# Exit codes: 0 every entry decided; 1 the check could not be made (a missing
# tool or token, a read that failed, a map that can't be read), every entry
# then printed as `run`; 2 usage. Anything unexpected means run, never skip.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
MAP=.claude/shirabe-extensions/verification-map.json

usage() {
    echo "usage: signoff-check.sh --repo <owner/repo> --sha <sha> --base <commit> --list <file> [--platform linux|macos] -- <entry>..." >&2
    exit 2
}

REPO="" SHA="" MBASE="" LIST="" PLATFORM=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --repo) [ "$#" -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --sha) [ "$#" -ge 2 ] || usage; SHA=$2; shift 2 ;;
        --base) [ "$#" -ge 2 ] || usage; MBASE=$2; shift 2 ;;
        --list) [ "$#" -ge 2 ] || usage; LIST=$2; shift 2 ;;
        --platform) [ "$#" -ge 2 ] || usage; PLATFORM=$2; shift 2 ;;
        --) shift; break ;;
        *) usage ;;
    esac
done
[ "$#" -gt 0 ] || usage
[ -n "$LIST" ] || usage
if [ -z "$PLATFORM" ]; then
    case "$(uname -s 2>/dev/null)" in
        Darwin) PLATFORM=macos ;;
        *) PLATFORM=linux ;;
    esac
fi
case "$PLATFORM" in linux|macos) ;; *) usage ;; esac

# none_skipped <why>: every entry runs, and the check could not be made.
none_skipped() {
    local e
    for e in "${ENTRIES[@]}"; do
        echo "signoff: run $e: $1"
    done
    exit 1
}
ENTRIES=("$@")

is_hex() {
    case "$1" in ""|*[!0-9a-f]*) return 1 ;; esac
    [ "${#1}" -eq 40 ] || [ "${#1}" -eq 64 ]
}

is_hex "$SHA" || none_skipped "the head commit is not a commit id"
is_hex "$MBASE" || none_skipped "the merged-with base is not a commit id"
[ -n "$REPO" ] || none_skipped "no repository was given"
[ -n "${GH_TOKEN:-}" ] || none_skipped "GH_TOKEN is not set, so no sign-off can be read"
command -v jq >/dev/null 2>&1 || none_skipped "jq is not on the search path"
command -v git >/dev/null 2>&1 || none_skipped "git is not on the search path"
git rev-parse -q --verify "$MBASE^{commit}" >/dev/null 2>&1 \
    || none_skipped "this clone has no commit $MBASE, the merged-with base"
[ -f "$LIST" ] || none_skipped "$LIST is not a file"
[ -f "$MAP" ] || none_skipped "the tree has no $MAP"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/signoff-check.XXXXXX") || none_skipped "no temporary directory"
trap 'rm -rf "$TMP"' EXIT

jq -e '.coverage | type == "array"' "$MAP" >/dev/null 2>&1 \
    || none_skipped "the tree's $MAP has no readable coverage section"

# The list's entries, through the runner's own parser.
# shellcheck source=scripts/lib/suite-run.sh
. "$HERE/lib/suite-run.sh" || none_skipped "the suite runner's library can't be read"
SUITE_RUN_LABEL=signoff
suite_run_load_list "$LIST" 2>"$TMP/err" || none_skipped "$LIST can't be read: $(head -c 200 "$TMP/err")"

# The files that decide or perform the skip, besides what the runner's
# library already protects (_sr_protected: SUITE_RUN_PROTECTED, the list,
# .github/actions/, .github/workflows/).
SIGNOFF_PROTECTED="$MAP
scripts/local-ci.sh
scripts/local-ci-post.sh
scripts/local-ci-pre-push.sh
scripts/check-ci-coverage.sh
scripts/ci-coverage-lib.sh
skills/work-on/scripts/verification-lib.sh
scripts/signoff-check.sh
scripts/signoff-read.sh
scripts/signoff-decide.sh"

# decides_skip <path>: a change to the path has to run every entry.
decides_skip() {
    _sr_protected "$1" "$LIST" && return 0
    grep -Fqx -- "$1" <<<"$SIGNOFF_PROTECTED" && return 0
    case "$1" in
        scripts/local-ci/*|scripts/ci/*.list) return 0 ;;
    esac
    return 1
}

# A pull request that changes one of them skips nothing: the check and its
# rules would otherwise be the pull request's own.
if ! PR_CHANGED=$(git diff --name-only --no-renames "$MBASE...$SHA" 2>/dev/null); then
    none_skipped "the pull request's changed paths ($MBASE...$SHA) can't be computed"
fi
while IFS= read -r p; do
    [ -n "$p" ] || continue
    if decides_skip "$p"; then
        for e in "${ENTRIES[@]}"; do
            echo "signoff: run $e: the pull request changes $p, which decides or performs the skip"
        done
        exit 0
    fi
done <<EOF
$PR_CHANGED
EOF

# entry_index <name>: its index in the loaded list, or nothing.
entry_index() {
    local i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        if [ "${SR_NAME[$i]}" = "$1" ]; then
            echo "$i"
            return 0
        fi
        i=$((i + 1))
    done
    return 1
}

# units_of <entry>: the units of the tree's map that name it, one compact
# JSON object per line.
units_of() {
    jq -c --arg l "$LIST" --arg e "$1" \
        '.coverage[] | select(.run == ["scripts/run-suites.sh", "--list", $l, "--only", $e])' "$MAP"
}

# contexts_of <unit json>: the contexts that may stand for it on this job.
contexts_of() {
    local id class
    id=$(printf '%s' "$1" | jq -r '.id | strings')
    class=$(printf '%s' "$1" | jq -r '.class // "linux-bound"')
    [ -n "$id" ] || return 1
    case "$class" in
        neutral) echo "local-ci/$id@linux"; echo "local-ci/$id@macos" ;;
        per-platform) echo "local-ci/$id@$PLATFORM" ;;
        *) echo "local-ci/$id@linux" ;;
    esac
}

# The contexts every unit of every entry could be signed off under, read at
# once.
: >"$TMP/contexts"
for e in "${ENTRIES[@]}"; do
    units_of "$e" >"$TMP/units" 2>/dev/null || continue
    while IFS= read -r u; do
        [ -n "$u" ] || continue
        contexts_of "$u" >>"$TMP/contexts" || true
    done <"$TMP/units"
done
STATUSES=""
if [ -s "$TMP/contexts" ]; then
    # shellcheck disable=SC2046 # one context per word; a context has no blank
    if ! bash "$HERE/signoff-read.sh" "$REPO" "$SHA" $(sort -u "$TMP/contexts") >"$TMP/read" 2>"$TMP/err"; then
        none_skipped "the sign-offs could not be read: $(head -c 200 "$TMP/err" | tr '\n' ' ')"
    fi
    STATUSES="$TMP/read"
fi

# glob_hit <mode> <globs, one per line>: the first changed path in
# $TMP/changed a glob matches. mode `unit` reads a map glob (`*` stays within
# a directory, `**` crosses), mode `entry` a list glob (`*` crosses /).
glob_hit() {
    jq -rn --arg mode "$1" --arg globs "$2" --rawfile changed "$TMP/changed" '
        def rx:
          if $mode == "unit" then
            gsub("(?<c>[.+()^$|{}\\[\\]?\\\\])"; "\\\(.c)")
            | gsub("\\*\\*/"; "\u0001") | gsub("\\*\\*"; "\u0002") | gsub("\\*"; "[^/]*")
            | gsub("\u0001"; "(.*/)?") | gsub("\u0002"; ".*")
          else
            gsub("(?<c>[.+()^$|{}\\\\])"; "\\\(.c)")
            | gsub("\\*"; ".*") | gsub("\\?"; ".")
          end
          | "^" + . + "$";
        ($globs | split("\n") | map(select(. != "") | rx)) as $res
        | first($changed | split("\n")[] | select(. != "") as $p
                | select(any($res[]; . as $r | $p | test($r))) | $p) // empty'
}

# context_verdict <context> <unit json> <entry index>: prints `ok` or the
# reason it is not valid.
context_verdict() {
    local ctx=$1 unit=$2 i=$3 line kind state type desc def base blob p hit globs mode
    line=$(awk -F'\t' -v n="$ctx" '$1 == n' "$STATUSES" 2>/dev/null | head -1)
    if [ -z "$line" ]; then echo "$ctx was not read"; return; fi
    kind=$(printf '%s\n' "$line" | cut -f2)
    state=$(printf '%s\n' "$line" | cut -f3)
    type=$(printf '%s\n' "$line" | cut -f5)
    desc=$(printf '%s\n' "$line" | cut -f7)
    case "$kind" in
        none) echo "no sign-off $ctx on the head commit"; return ;;
        status) ;;
        *) echo "the newest $ctx on the head commit is a $kind, not a status"; return ;;
    esac
    if [ "$state" != success ]; then echo "the newest $ctx is $state"; return; fi
    if [ "$type" != User ]; then echo "$ctx was posted by a $type account, not a User"; return; fi
    case "$desc" in
        "def="*" base="*) ;;
        *) echo "$ctx has the description '$desc', not def=<hex> base=<hex>"; return ;;
    esac
    def=${desc#def=}
    def=${def%% *}
    base=${desc#* base=}
    if ! is_hex "$def" || ! is_hex "$base" || [ "$desc" != "def=$def base=$base" ]; then
        echo "$ctx has the description '$desc', not def=<hex> base=<hex>"
        return
    fi
    if ! git rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; then
        git fetch -q --no-tags origin "$base" >/dev/null 2>&1 || true
        if ! git rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; then
            echo "$ctx names the base $base, which this clone does not have and could not fetch"
            return
        fi
    fi
    blob=$(git rev-parse -q --verify "$base:$MAP" 2>/dev/null) || blob=""
    if [ "$blob" != "$def" ]; then
        echo "$ctx names def=$def, and the map at its base is ${blob:-missing}"
        return
    fi
    if ! git show "$base:$MAP" 2>/dev/null \
        | jq -e --argjson u "$unit" '[.coverage[]? | select(.id == $u.id)] == [$u]' >/dev/null 2>&1; then
        echo "the tested tree's definition of the unit differs from the signed map's at $base"
        return
    fi
    if ! git merge-base --is-ancestor "$base" "$MBASE" 2>/dev/null; then
        echo "$ctx names the base $base, which is not an ancestor of the merged-with commit $MBASE"
        return
    fi
    if ! git log --format= --name-only --no-renames --diff-merges=first-parent "$base..$MBASE" \
            >"$TMP/changed" 2>/dev/null; then
        echo "the commits from $base to $MBASE can't be read"
        return
    fi
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        if decides_skip "$p"; then
            echo "$p changed on the default branch since $base"
            return
        fi
    done <"$TMP/changed"
    if printf '%s' "$unit" | jq -e 'has("paths")' >/dev/null 2>&1; then
        mode=unit
        globs=$(printf '%s' "$unit" | jq -r '.paths[]? | strings')
    else
        mode=entry
        globs=$(printf '%s\n' "${SR_PATHS[$i]}" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    fi
    if [ "$mode" = entry ] && grep -qx '\*' <<<"$globs"; then
        p=$(grep -m1 . "$TMP/changed" || true)
        if [ -n "$p" ]; then
            echo "the entry's paths are *, and $p changed on the default branch since $base"
            return
        fi
    fi
    if [ -n "$globs" ]; then
        if ! hit=$(glob_hit "$mode" "$globs" 2>/dev/null); then
            echo "the unit's paths could not be compared with the changes since $base"
            return
        fi
        if [ -n "$hit" ]; then
            echo "$hit, one of the unit's paths, changed on the default branch since $base"
            return
        fi
    fi
    echo ok
}

for e in "${ENTRIES[@]}"; do
    if ! i=$(entry_index "$e"); then
        echo "signoff: run $e: $LIST has no such entry"
        continue
    fi
    case "${SR_CMD[$i]}" in
        *scripts/check-ci-coverage.sh*)
            echo "signoff: run $e: the drift check is never skipped"
            continue
            ;;
    esac
    if ! units_of "$e" >"$TMP/units" 2>/dev/null; then
        echo "signoff: run $e: the map's units can't be read"
        continue
    fi
    if [ ! -s "$TMP/units" ]; then
        echo "signoff: run $e: no unit names this entry"
        continue
    fi
    signed=""
    why=""
    while IFS= read -r u; do
        [ -n "$u" ] || continue
        unit_ok=""
        unit_why=""
        while IFS= read -r ctx; do
            [ -n "$ctx" ] || continue
            v=$(context_verdict "$ctx" "$u" "$i")
            if [ "$v" = ok ]; then
                unit_ok=$ctx
                break
            fi
            unit_why="${unit_why:+$unit_why; }$v"
        done <<EOF
$(contexts_of "$u")
EOF
        if [ -z "$unit_ok" ]; then
            why=${unit_why:-"the unit has no id"}
            break
        fi
        signed="${signed:+$signed, }$unit_ok"
    done <"$TMP/units"
    if [ -n "$why" ] || [ -z "$signed" ]; then
        echo "signoff: run $e: ${why:-no sign-off}"
    else
        echo "signoff: skip $e: signed off locally ($signed)"
    fi
done
exit 0
