# test-classify.sh -- the test files a unit's committed diff touched, each
# labelled by the shape of its change.
#
# Sourced, never run. Defines one function:
#
#   test_classify <base> <head> <rules-file>
#
# run from inside the repository. It diffs <base> to <head> (commits, so only
# committed changes count), keeps the paths the `test` class of <rules-file>
# matches, and prints one tab-separated row per path:
#
#   <label>\t<path>\t<digest>
#
# <label> is
#   added      the file is new, or its diff removes no line
#   edited     the file is deleted, its diff removes at least one line, it is
#              a binary file that changed, or its type changed
#   unchanged  a rename (or copy) that changes no line
# <path> is the path at <head> (the old path for a deleted file), and <digest>
# is its blob id at <head>, or `deleted`.
#
# A rename is judged on both of its paths: when either is in the class the row
# is printed, so a test moved out of the class with edits is still `edited`.
#
# <rules-file> is review-level-rules.tsv's format (class <name> <glob>); only
# its `test` class lines are read. Callers pass the copy `review-level.sh init`
# stored in the run's context (`review_level_rules.tsv`), so the class is the
# one at the run's base and a unit can't narrow it. Globs are bash `case`
# patterns on the repository-relative path, `*` matching `/` too, and a
# leading `**/` also matching no directory, as review-level.sh reads them.
#
# Returns 0 with the rows printed (none when no test file changed), or 2 when
# a commit doesn't resolve, a diff fails or its two lists don't name the same
# paths, or the rules file has no `test` class; a line on standard error says
# which and nothing is printed.
#
# Apart from the two test_hunks functions below, and test_classify_unit for a test
# that lost a line since a panel recorded and has no row, nothing here starts a
# program per path: one test and hundreds take the same number.
#
# And one more, for the readers that judge a unit's test changes:
#
#   test_classify_unit <base> <head> <rules-file> [<red-record-file> [<ledger-file>]]
#
# test_classify's rows, with a fix's reproducing tests and harness files also
# labelled `edited` when their blob id at <head> differs from the one the red
# recorded (red-first.sh's `red_first.json`, `.red.tests` and `.red.harness`):
# a reproducing test changed after its red is an edit even when it only gained
# lines, and one outside the `test` class is added as a row of its own. With no
# record file, or an empty one, the rows are test_classify's. <ledger-file> is a copy
# of the run's `verdict_ledger.json`: with it, a test the unit added is labelled
# `edited` too once a line of it went since a panel last recorded
# (_tc_since_judged). Returns what
# test_classify returns, or 2 when the record doesn't parse, its blobs can't be
# read, or main's own changes (below) can't be listed.
#
# test_classify_unit diffs from test_classify_base's answer, not from <base>
# as given:
#
#   test_classify_base <base> <head>
#
# prints the commit the unit's own changes start from. That is <base> (the
# run's impl_base) unless the branch has since merged the default branch:
# then it is the merge-base of <head> with the default branch, when <base> is
# an ancestor of it, so tests main added or edited, already accepted there,
# aren't counted as the unit's. The default branch is origin's HEAD, else
# origin/main, else a local main. A shared branch's base isn't on the default
# branch, so it stays <base>; so does any base when no default branch
# resolves, and when <head> is itself on the default branch (the merge-base
# is <head>, so nothing would be left to classify). Always returns 0.
#
# When the base stays <base> because it isn't an ancestor of that merge-base,
# a merge of main still brings main's tests into the diff, so
# test_classify_unit drops each row whose file <head> holds exactly as the
# merge-base does and that main changed after the branch left it (its blob at
# the merge-base differs from the one at the merge-base of <base> and the
# merge-base). A test the branch also changed keeps its row, and so does a
# unit's revert of an earlier edit to main's content, since main didn't
# change that file. A unit edit identical to main's own is dropped with it.
#
# And two for the readers that show an edited test's hunks to a reviewer:
#
#   test_hunks <base> <head> <path>
#
# prints the path's diff from <base> to <head> (`git diff -M`), with a
# rename's old path in the pathspec too, so it shows as the rename it is.
#
#   test_hunks_cut <base> <head> <paths-file>
#
# prints, one per line, each path of <paths-file> (one per line, in order)
# whose hunks don't fit: each path's test_hunks is counted in turn against
# TEST_HUNKS_CAP bytes (40960 unless set), and a path whose hunks would cross
# it is cut, its bytes not counted, and the next path tried. A packet shows
# the hunks of every path not printed and names every printed one as cut;
# panel-scope.sh --record asks the same question, so a judgment of a cut item
# counts only when its seat cited reading the file. Always returns 0.
#
#   fenced <file>
#
# prints the file's text in a block it can't close, for text the packet's
# writer didn't write. The visible text is left in <file>.vis, so a caller can
# tell whether a character was dropped.
#
# The comparison with the red's record is a function of its own:
#
#   test_classify_red_changed <head> <red-record-file>
#
# prints `<path>\t<blob at head, or deleted>` for each reproducing test and
# harness file whose blob at <head> differs from the one the red recorded.
# Nothing for an empty or absent record. Returns 0, or 2 when the record
# doesn't parse or the blobs can't be read. review-level.sh reads it as the
# `red_test_edited` fact: a fix's own reproducing test rewritten after its red.
#
# Callers: skills/work-on/scripts/red-first.sh, for the tests a red copies onto
# the base; skills/work-on/scripts/test-change.sh (the hold),
# skills/work-on/scripts/review-level.sh (the `tests_edited` floor),
# scripts/review-packet.sh (the packet's test section) and
# skills/work-on/scripts/panel-scope.sh (the judgments a round needs) through
# test_classify_unit, so all four agree on which test was edited, except that
# review-level.sh passes no <ledger-file>: a test the unit added and edited after
# a panel judged it doesn't raise the floor.
#
# Written for the bash 3.2 floor: no associative arrays, no mapfile.

_tc_glob_match() {
    # shellcheck disable=SC2254
    case "$1" in $2) return 0 ;; esac
    case "$2" in
        '**/'*)
            # shellcheck disable=SC2254
            case "$1" in ${2#\*\*/}) return 0 ;; esac
            ;;
    esac
    return 1
}

# _tc_is_test <path> <globs, newline-separated>
_tc_is_test() {
    local g
    while IFS= read -r g; do
        [ -n "$g" ] || continue
        _tc_glob_match "$1" "$g" && return 0
    done <<EOF
$2
EOF
    return 1
}

test_classify() {
    local base="$1" head="$2" rules="$3" globs tab
    tab=$(printf '\t')
    git cat-file -e "$base^{commit}" 2>/dev/null || { echo "test-classify: base [$base] names no commit" >&2; return 2; }
    git cat-file -e "$head^{commit}" 2>/dev/null || { echo "test-classify: head [$head] names no commit" >&2; return 2; }
    [ -f "$rules" ] || { echo "test-classify: rules file [$rules] is not a file" >&2; return 2; }
    globs=$(awk -F '\t' '$1 == "class" && $2 == "test" && $3 != "" { print $3 }' "$rules")
    [ -n "$globs" ] || { echo "test-classify: the rules file has no test class" >&2; return 2; }

    # Both diffs are read with -z, which keeps any byte a path can hold. --raw
    # gives each path's status and its blob id at <head> in the one call, so no
    # path needs a git call of its own.
    local w
    w=$(mktemp -d "${TMPDIR:-/tmp}/test-classify.XXXXXX") || { echo "test-classify: could not create a temporary directory" >&2; return 2; }
    git diff --raw -z --no-abbrev -M "$base" "$head" > "$w/raw" 2>/dev/null \
        || { rm -rf "$w"; echo "test-classify: git diff --raw failed" >&2; return 2; }
    git diff --numstat -z -M "$base" "$head" > "$w/numstat" 2>/dev/null \
        || { rm -rf "$w"; echo "test-classify: git diff --numstat failed" >&2; return 2; }
    if ! _tc_rows "$w/raw" "$w/numstat" "$globs" > "$w/rows"; then
        rm -rf "$w"
        echo "test-classify: git diff's --raw and --numstat lists don't name the same paths" >&2
        return 2
    fi
    cat "$w/rows"
    rm -rf "$w"
    return 0
}

# _tc_rows <raw-file> <numstat-file> <globs> prints test_classify's rows from
# the two lists of one diff. git writes both in the same order, so they are
# read side by side, each raw record with the next numstat record. bash's
# read -d '' splits on the NULs.
#
#   raw      ":<mode> <mode> <old blob> <new blob> <status>\0<path>\0"
#   numstat  "<added>\t<removed>\t<path>\0"
#
# For a rename or copy, raw has "<old>\0<new>\0" as its path, and numstat an
# empty path followed by "<old>\0<new>\0". Returns 1 when a record is cut
# short, the two paths differ, or a list has records left over: a path only
# one list has must not read as one with no changed line.
_tc_rows() {
    local globs="$3" tab rec st blob p1 p2 path added removed label digest
    tab=$(printf '\t')
    {
    while IFS= read -r -d '' rec <&3; do
        st=${rec##* }
        blob=${rec% *}
        blob=${blob##* }
        case "$blob" in ""|*[!0-9a-f]*) return 1 ;; esac
        IFS= read -r -d '' p1 <&3 || return 1
        p2=""
        case "$st" in
            R*|C*) IFS= read -r -d '' p2 <&3 || return 1 ;;
        esac
        path="$p1"
        [ -z "$p2" ] || path="$p2"

        IFS= read -r -d '' rec <&4 || return 1
        added=${rec%%"$tab"*}
        rec=${rec#*"$tab"}
        removed=${rec%%"$tab"*}
        rec=${rec#*"$tab"}
        if [ -z "$rec" ]; then
            IFS= read -r -d '' rec <&4 || return 1
            IFS= read -r -d '' rec <&4 || return 1
        fi
        [ "$rec" = "$path" ] || return 1

        if ! _tc_is_test "$path" "$globs"; then
            [ -n "$p2" ] && _tc_is_test "$p1" "$globs" || continue
        fi
        case "$st" in
            D*) label=edited ;;
            A*) label=added ;;
            T*) label=edited ;;
            *)
                if [ "$added" = "-" ] || [ "$removed" = "-" ]; then
                    label=edited
                elif [ "$removed" -gt 0 ] 2>/dev/null; then
                    label=edited
                elif [ "$added" -gt 0 ] 2>/dev/null; then
                    label=added
                else
                    label=unchanged
                fi
                ;;
        esac
        case "$st" in
            D*) digest=deleted ;;
            *) digest=$blob ;;
        esac
        printf '%s\t%s\t%s\n' "$label" "$path" "$digest"
    done
    # Nothing may be left in either list, a record cut before its NUL included.
    [ -z "$rec" ] || return 1
    IFS= read -r -d '' rec <&4 && return 1
    [ -z "$rec" ]
    } 3< "$1" 4< "$2"
}

# _tc_default_ref prints the default branch's ref: origin's HEAD, else
# origin/main, else a local main; nothing when none resolves.
_tc_default_ref() {
    local ref
    ref=$(git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null) || ref=""
    if [ -z "$ref" ]; then
        if git rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1; then
            ref=refs/remotes/origin/main
        elif git rev-parse -q --verify refs/heads/main >/dev/null 2>&1; then
            ref=refs/heads/main
        fi
    fi
    [ -z "$ref" ] || printf '%s\n' "$ref"
}

# _tc_differ <from> <to> <file> writes to <file>, one per line, each path whose
# object differs between the two commits, a path only one of them has
# included. Trees are listed too (-t), so a path that is a file at one commit
# and a directory at the other is there; a path whose mode alone changed isn't.
# A newline in a path becomes the byte 001, so the path stays one line, one
# that matches no row, since a row holds no newline. The `""` makes awk compare
# the ids as text: two that look like numbers could compare equal. Returns 1
# when git fails or its output is cut short, so a failed read is never
# "nothing differs".
_tc_differ() {
    git diff-tree -r -t -z --raw --no-abbrev --no-renames "$1" "$2" > "$3.raw" 2>/dev/null || return 1
    # Two steps, not a pipe: a caller without pipefail would miss tr failing.
    LC_ALL=C tr '\n\000' '\001\n' < "$3.raw" > "$3.lines" || return 1
    LC_ALL=C awk '
        NR % 2 { if ($0 !~ /^:/) { bad = 1; exit } differs = ($3 "" != $4 ""); next }
        differs { print }
        END { exit (bad || NR % 2) }' "$3.lines" > "$3"
}

# _tc_main_only <base> <head> <rows> drops, from the rows file, every row
# whose test the default branch brought in through a merge after a base that
# isn't on the default branch: the path's blob at <head> equals its blob at
# the merge-base of <head> and the default branch, and that differs from its
# blob at the merge-base of <base> and that merge-base. Changes nothing when
# the default branch doesn't resolve, <head> is on it, <base> is an ancestor
# of the merge-base (test_classify_base moved the base already), <base> and
# the merge-base share no history, or a call that asks one of these fails:
# every row is kept then, so no test is lost. Two git calls answer for every
# row; returns 1, with the rows as they were, when one of them fails.
_tc_main_only() {
    local base="$1" head="$2" rows="$3" ref mb fork
    ref=$(_tc_default_ref)
    [ -n "$ref" ] || return 0
    head=$(git rev-parse -q --verify "$head^{commit}" 2>/dev/null) || return 0
    mb=$(git merge-base "$head" "$ref" 2>/dev/null) || return 0
    [ -n "$mb" ] && [ "$mb" != "$head" ] || return 0
    ! git merge-base --is-ancestor "$base" "$mb" 2>/dev/null || return 0
    fork=$(git merge-base "$base" "$mb" 2>/dev/null) || return 0
    [ -n "$fork" ] || return 0
    _tc_differ "$mb" "$head" "$rows.own" && _tc_differ "$fork" "$mb" "$rows.main" || return 1
    LC_ALL=C awk '
        FILENAME == ARGV[1] { own[$0]; next }
        FILENAME == ARGV[2] { main[$0]; next }
        { p = $0; sub(/^[^\t]*\t/, "", p); sub(/\t.*$/, "", p) }
        (p in own) || !(p in main) { print }' \
        "$rows.own" "$rows.main" "$rows" > "$rows.kept" || return 1
    mv "$rows.kept" "$rows"
}

test_classify_base() {
    local base="$1" head="$2" ref mb
    ref=$(_tc_default_ref)
    head=$(git rev-parse -q --verify "$head^{commit}" 2>/dev/null) || head=""
    if [ -n "$ref" ] && [ -n "$head" ] && mb=$(git merge-base "$head" "$ref" 2>/dev/null) && [ -n "$mb" ] \
        && [ "$mb" != "$head" ] && git merge-base --is-ancestor "$base" "$mb" 2>/dev/null; then
        printf '%s\n' "$mb"
    else
        printf '%s\n' "$base"
    fi
    return 0
}

test_classify_red_changed() {
    local head="$1" record="$2" w
    [ -s "$record" ] || return 0
    w=$(mktemp -d "${TMPDIR:-/tmp}/test-classify.XXXXXX") || { echo "test-classify: could not create a temporary directory" >&2; return 2; }
    if ! jq -r 'if type != "object" then error("not an object") else . end
                | (.red // {}) | ((.tests // []) + (.harness // []))[] | "\(.path)\t\(.blob)"' \
            "$record" > "$w/list" 2>/dev/null; then
        rm -rf "$w"
        echo "test-classify: the red record does not parse" >&2
        return 2
    fi
    # One git call reads every path's blob at <head>, one answer for each line
    # asked: the id, or the name asked for and `missing`. Any other answer, or
    # another number of answers, is a failed read, never a deleted test.
    if ! LC_ALL=C awk -F '\t' '$1 != ""' "$w/list" > "$w/asked" \
        || ! LC_ALL=C awk -F '\t' '{ print head ":" $1 }' head="$head" "$w/asked" > "$w/names" \
        || ! git cat-file --batch-check='%(objectname)' < "$w/names" > "$w/blobs" 2>/dev/null \
        || ! LC_ALL=C awk -F '\t' '
            FILENAME == ARGV[1] { blob[FNR] = $0; answers = FNR; next }
            {
                asked = FNR
                cur = blob[FNR]
                if (cur == head ":" $1 " missing") cur = "deleted"
                else if (cur !~ /^[0-9a-f]+$/ || length(cur) < 40) { bad = 1; exit }
                if (cur "" != $2 "") print $1 "\t" cur
            }
            END { exit (bad || asked != answers) }' \
            "$w/blobs" head="$head" "$w/asked" > "$w/changed"; then
        rm -rf "$w"
        echo "test-classify: could not read the red's tests at $head" >&2
        return 2
    fi
    cat "$w/changed"
    rm -rf "$w"
    return 0
}

# _tc_main_dropped <head> <path> <commits-file>: 0 when the default branch, not
# the unit, deleted or renamed the path that <head> no longer has: at each of the
# commits that holds it, the default branch held it as it was there, and the
# default branch merged into <head> doesn't. Anything it can't settle, a commit
# already on the default branch and several merge bases included, is a no.
_tc_main_dropped() {
    local head="$1" path="$2" ref now before at held main seen=""
    ref=$(_tc_default_ref)
    [ -n "$ref" ] || return 1
    now=$(git merge-base --all "$head" "$ref" 2>/dev/null) || return 1
    head=$(git rev-parse -q --verify "$head^{commit}" 2>/dev/null) || return 1
    case "$now" in ''|"$head"|*[!0-9a-f]*) return 1 ;; esac
    # ls-tree prints nothing for a path that isn't there and fails when it can't
    # look, which rev-parse and cat-file don't tell apart.
    held=$(git ls-tree --full-tree "$now" -- "$path" 2>/dev/null) || return 1
    [ -z "$held" ] || return 1
    while IFS= read -r at; do
        held=$(git ls-tree --full-tree "$at" -- "$path" 2>/dev/null) || return 1
        [ -n "$held" ] || continue
        before=$(git merge-base --all "$at" "$ref" 2>/dev/null) || return 1
        case "$before" in ''|"$at"|*[!0-9a-f]*) return 1 ;; esac
        main=$(git ls-tree --full-tree "$before" -- "$path" 2>/dev/null) || return 1
        [ "$main" = "$held" ] || return 1
        seen=1
    done < "$3"
    [ -n "$seen" ]
}

# _tc_since_judged <base> <head> <rules-file> <ledger-file> <rows-file>
# rewrites the rows against what the panels last judged. A test the unit itself
# added is `added` against <base> whatever happens to it later, so an `added`
# row becomes `edited` when a line of the file was removed since a panel last
# recorded, and a test that was there then, and is in neither <base> nor
# <head>, gets an `edited` row with the digest `deleted`, unless it was the
# default branch's test and that branch is what dropped it. A panel's last record
# is the commit closest to <head> among its seats' judged_at and its
# re-verifier's head in verdict_ledger.json; one outside <head>'s history says
# nothing, and with no panel recorded the rows stay as they are. A test that
# only gained lines stays `added`. Returns 1 on a failed read.
_tc_since_judged() {
    local base="$1" head="$2" rules="$3" ledger="$4" rows="$5" w="$5.d" panel at n rc said tab path globs
    tab=$(printf '\t')
    [ -s "$ledger" ] || return 0
    mkdir "$w" || return 1
    jq -r 'if type != "object" then error("not an object") else . end
        | [ ((.seats // {}) | to_entries[] | {p: (.key | split("/")[0]), c: .value.judged_at?}),
            ((.reverified // {}) | to_entries[] | {p: .key, c: .value.head?}) ]
        | unique | .[] | select((.c | type) == "string" and (.c | test("^[0-9a-f]{40}$")))
        | "\(.p)\t\(.c)"' "$ledger" > "$w/recorded" 2>/dev/null || return 1
    while IFS="$tab" read -r panel at; do
        rc=0
        said=$(git merge-base --is-ancestor "$at" "$head" 2>&1) || rc=$?
        # Exit 1 with something on stderr is git's no only when the whole history can
        # be read. ask_merge_base in default-merge.sh has the same rule, and says why;
        # not every script that sources this file sources that one.
        if [ "$rc" = 1 ]; then
            [ -n "$said" ] || continue
            ! git rev-list --count "$at" "$head" -- >/dev/null 2>&1 || continue
        fi
        # Neither yes nor no: a commit this clone doesn't hold is outside the
        # history too, and any other failure is no answer.
        if [ "$rc" != 0 ]; then
            git cat-file -e "$at^{commit}" 2>/dev/null || continue
            return 1
        fi
        n=$(git rev-list --count "$at..$head") || return 1
        printf '%s\t%s\t%s\n' "$n" "$panel" "$at"
    done < "$w/recorded" > "$w/distances"
    LC_ALL=C sort -n "$w/distances" | LC_ALL=C awk -F '\t' '!($2 in seen) { seen[$2]; if (!($3 in out)) { out[$3]; print $3 } }' > "$w/last" || return 1
    [ -s "$w/last" ] || return 0
    # The paths that lost a line since any panel's last record. No pipeline
    # around the loop: a failed diff has to return from the function.
    while IFS= read -r at; do
        git diff --no-renames --numstat -z "$at" "$head" > "$w/numstat" || return 1
        LC_ALL=C tr '\000' '\n' < "$w/numstat" | LC_ALL=C awk -F '\t' 'NF > 2 && $2 != "0" { sub(/^[^\t]*\t[^\t]*\t/, ""); print }' || return 1
    done < "$w/last" > "$w/lost.all"
    LC_ALL=C sort -u "$w/lost.all" > "$w/lost" || return 1
    globs=$(awk -F '\t' '$1 == "class" && $2 == "test" && $3 != "" { print $3 }' "$rules")
    LC_ALL=C awk -F '\t' 'FILENAME == ARGV[1] { row[$2]; next } !($0 in row)' "$rows" "$w/lost" > "$w/norow" || return 1
    while IFS= read -r path; do
        _tc_is_test "$path" "$globs" || continue
        git cat-file -e "$base:$path" 2>/dev/null && continue
        git cat-file -e "$head:$path" 2>/dev/null && continue
        ! _tc_main_dropped "$head" "$path" "$w/last" || continue
        printf 'edited\t%s\tdeleted\n' "$path"
    done < "$w/norow" > "$w/gone"
    LC_ALL=C awk -F '\t' -v OFS='\t' 'FILENAME == ARGV[1] { lost[$0]; next }
        $1 == "added" && ($2 in lost) { $1 = "edited" } { print }' "$w/lost" "$rows" > "$w/next" || return 1
    cat "$w/next" "$w/gone" > "$rows"
}

test_classify_unit() {
    local base="$1" head="$2" rules="$3" record="${4:-}" ledger="${5:-}" w rc
    git cat-file -e "$base^{commit}" 2>/dev/null && base=$(test_classify_base "$base" "$head")
    w=$(mktemp -d "${TMPDIR:-/tmp}/test-classify.XXXXXX") || { echo "test-classify: could not create a temporary directory" >&2; return 2; }
    test_classify "$base" "$head" "$rules" > "$w/rows"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        rm -rf "$w"
        return "$rc"
    fi
    if [ -n "$ledger" ] && ! _tc_since_judged "$base" "$head" "$rules" "$ledger" "$w/rows"; then
        rm -rf "$w"
        echo "test-classify: could not compare the tests with what the panels last judged" >&2
        return 2
    fi
    if ! _tc_main_only "$base" "$head" "$w/rows"; then
        rm -rf "$w"
        echo "test-classify: could not tell the default branch's tests from the unit's" >&2
        return 2
    fi
    if [ -n "$record" ] && [ -s "$record" ]; then
        if ! test_classify_red_changed "$head" "$record" > "$w/red"; then
            rm -rf "$w"
            return 2
        fi
        # A row whose path the red's list names becomes `edited`; a listed path
        # with no row gets one, after the others.
        if ! LC_ALL=C awk -F '\t' -v OFS='\t' '
                FILENAME == ARGV[1] { if (!($1 in cur)) { cur[$1] = $2; order[++n] = $1 } next }
                $2 in cur { seen[$2]; $1 = "edited" }
                { print }
                END { for (i = 1; i <= n; i++) if (!(order[i] in seen)) print "edited", order[i], cur[order[i]] }' \
                "$w/red" "$w/rows" > "$w/rows.next"; then
            rm -rf "$w"
            echo "test-classify: could not join the red's tests to the unit's" >&2
            return 2
        fi
        mv "$w/rows.next" "$w/rows"
    fi
    cat "$w/rows"
    rm -rf "$w"
    return 0
}

TEST_HUNKS_CAP=${TEST_HUNKS_CAP:-40960}

test_hunks() {
    local base="$1" head="$2" path="$3" old
    old=$(git diff --name-status -M "$base" "$head" 2>/dev/null \
        | awk -F '\t' -v p="$path" '$1 ~ /^R/ && $3 == p { print $2; exit }')
    if [ -n "$old" ]; then
        git diff -M "$base" "$head" -- "$old" "$path"
    else
        git diff -M "$base" "$head" -- "$path"
    fi
}

test_hunks_cut() {
    local base="$1" head="$2" list="$3" path n used=0
    [ -f "$list" ] || return 0
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        n=$(test_hunks "$base" "$head" "$path" 2>/dev/null | LC_ALL=C wc -c | tr -d '[:space:]')
        if [ $((used + ${n:-0})) -gt "$TEST_HUNKS_CAP" ]; then
            printf '%s\n' "$path"
        else
            used=$((used + ${n:-0}))
        fi
    done < "$list"
    return 0
}

# fenced <file>: the file's text between two fences of backticks, each longer
# than any backtick run the text holds, so the text can neither close its own
# block nor start a heading of the packet's. Control characters other than
# newline are dropped first.
fenced() {
    local n fence
    LC_ALL=C tr -d '\000-\011\013-\037\177' < "$1" > "$1.vis"
    n=$(LC_ALL=C awk '{ s = $0; while (match(s, /`+/)) { if (RLENGTH > m) m = RLENGTH; s = substr(s, RSTART + RLENGTH) } }
                      END { print m + 0 }' "$1.vis")
    [ "$n" -ge 3 ] || n=2
    fence=$(printf '%*s' "$((n + 1))" '' | tr ' ' '`')
    echo "${fence}text"
    cat "$1.vis"
    [ -z "$(tail -c 1 "$1.vis")" ] || echo
    echo "$fence"
}
