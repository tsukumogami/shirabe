# misbehavior-testlib.sh -- sourced by the suites of scripts/misbehavior.sh
# that write findings or run its owed read, and by /coordinate's engine suites
# that do: a stubbed gh that reads and writes fixture files, the fixtures every
# suite shares, and the pass/fail tally.
#
# Usage, after the suite has its scratch directory in T:
#
#     . "$(dirname "$0")/lib/misbehavior-testlib.sh" || exit 1
#     mbt_setup "$T"
#
# mbt_setup puts the stub first on PATH and serves fixtures from $T/fx. The
# stub takes `gh api [-X METHOD] <path> [--input <file>]`:
#
#   GET    the file named by the path, every character outside [A-Za-z0-9._-]
#          turned into `_`; a `.fail` file of that name fails with its text,
#          no file at all is GitHub's 404. A `<key>.v<n>` file is served in
#          place of the file on the n-th GET of that path, which is how a
#          suite changes an issue between a write's read and its re-read.
#   PATCH  merges the input into the path's file (an issue's body, state).
#   POST   on .../issues creates the next issue number, labelled as the
#          input says; on .../issues/<n>/comments appends a comment by
#          $GH_LOGIN (finding-bot) and counts it on the issue; on
#          .../labels creates the label.
#
# `gh api graphql -f query=<query>` is answered from the same files by
# misbehavior-graphql-stub.sh, and logged as `GET graphql`. A read of an issue
# or its comments first sleeps $GH_ISSUE_DELAY seconds when that is set, with a
# `+` line in $T/fx/.reads before the sleep and a `-` line after it, so a suite
# can tell how many such reads ran at once.
#
# Every call is logged as `<METHOD> <path>` in $T/fx/.log; mbt_writes
# prints the count of non-GET calls, so a suite can say nothing was sent.
# No call leaves the stub: nothing reaches a real GitHub repository.

MBT_PASS=0
MBT_FAIL=0
ok() { MBT_PASS=$((MBT_PASS + 1)); echo "ok   $1"; }
bad() { MBT_FAIL=$((MBT_FAIL + 1)); echo "FAIL $1"; [ $# -lt 2 ] || printf '%s\n' "$2" | sed 's/^/     /'; }
mbt_done() {
    echo "$1: $MBT_PASS passed, $MBT_FAIL failed"
    [ "$MBT_FAIL" -eq 0 ]
}

mbt_sha() {
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else sha256sum "$1" | cut -d' ' -f1; fi
}

# mbt_hash16 <text>: the 16-hex name misbehavior.sh gives a session.
mbt_hash16() {
    printf '%s' "$1" >"$MBT_DIR/hash.in"
    mbt_sha "$MBT_DIR/hash.in" | cut -c1-16
}

mbt_key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
putj() { printf '%s\n' "$2" >"$FX/$(mbt_key "$1")" || exit 2; }
putf() { cp "$2" "$FX/$(mbt_key "$1")" || exit 2; }

# mbt_writes: how many calls so far sent something (any method but GET).
mbt_writes() { grep -cv '^GET ' "$FX/.log" 2>/dev/null || true; }

# mbt_on_reread <api path> <file>: serve <file> on the GET of the path after
# the next one: the re-read a write makes after its first read.
mbt_on_reread() {
    local k n
    k=$(mbt_key "$1")
    n=$(cat "$FX/.count.$k" 2>/dev/null || echo 0)
    cp "$2" "$FX/$k.v$((n + 2))" || exit 2
}

mbt_setup() {
    MBT_DIR=$1
    FX="$MBT_DIR/fx"
    BIN="$MBT_DIR/bin"
    mkdir -p "$FX" "$BIN" || exit 2
    : >"$FX/.log"
    cat >"$BIN/gh" <<'EOF'
#!/bin/sh
# gh stand-in for the misbehavior suites; see scripts/lib/misbehavior-testlib.sh.
FX=${GH_FIXTURES:?}
[ "$1" = api ] || { echo "stub gh: unexpected call: $*" >&2; exit 1; }
shift
if [ $# -eq 3 ] && [ "$1 $2" = "graphql -f" ]; then
    echo "GET graphql" >>"$FX/.log"
    exec bash "$(dirname "$0")/graphql-stub" "$FX" "${3#query=}"
fi
method=GET path= input=
while [ $# -gt 0 ]; do
    case "$1" in
        -X) method=$2; shift 2 ;;
        --input) input=$2; shift 2 ;;
        -*) echo "stub gh: unexpected flag: $1" >&2; exit 1 ;;
        *) [ -z "$path" ] || { echo "stub gh: two paths" >&2; exit 1; }; path=$1; shift ;;
    esac
done
key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
nf() { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
k=$(key "$path")
printf '%s %s\n' "$method" "$path" >>"$FX/.log"
case "$method" in
    GET)
        case "$path" in repos/*/issues/*)
            if [ -n "${GH_ISSUE_DELAY:-}" ]; then
                echo + >>"$FX/.reads"
                sleep "$GH_ISSUE_DELAY"
                echo - >>"$FX/.reads"
            fi ;;
        esac
        n=$(cat "$FX/.count.$k" 2>/dev/null || echo 0)
        n=$((n + 1))
        echo "$n" >"$FX/.count.$k"
        if [ -f "$FX/$k.fail" ]; then cat "$FX/$k.fail" >&2; exit 1; fi
        if [ -f "$FX/$k.v$n" ]; then cat "$FX/$k.v$n"; exit 0; fi
        [ -f "$FX/$k" ] || nf
        cat "$FX/$k" ;;
    PATCH)
        [ -f "$FX/$k" ] && [ -f "$input" ] || nf
        jq -s '.[0] * .[1]' "$FX/$k" "$input" >"$FX/.tmp" && mv "$FX/.tmp" "$FX/$k" && cat "$FX/$k" ;;
    POST)
        [ -f "$input" ] || { echo "stub gh: POST with no input" >&2; exit 1; }
        case "$path" in
            repos/*/issues/*/comments)
                ik=$(key "${path%/comments}")
                ck=$(key "$path?per_page=100&page=1")
                [ -f "$FX/$ik" ] || nf
                [ -f "$FX/$ck" ] || echo '[]' >"$FX/$ck"
                id=$(( $(cat "$FX/.ids" 2>/dev/null || echo 0) + 1 ))
                echo "$id" >"$FX/.ids"
                jq --slurpfile b "$input" --argjson id "$id" --arg u "${GH_LOGIN:-finding-bot}" \
                    '. + [{id: $id, user: {login: $u}, updated_at: "2026-12-02T00:00:00Z", body: $b[0].body}]' \
                    "$FX/$ck" >"$FX/.tmp" && mv "$FX/.tmp" "$FX/$ck"
                jq '.comments += 1' "$FX/$ik" >"$FX/.tmp" && mv "$FX/.tmp" "$FX/$ik"
                jq '.[-1]' "$FX/$ck" ;;
            repos/*/issues)
                r=${path#repos/}
                r=$(key "${r%/issues}")
                n=$(( $(cat "$FX/.next.$r" 2>/dev/null || echo 0) + 1 ))
                echo "$n" >"$FX/.next.$r"
                jq --argjson n "$n" '{number: $n, state: "open", closed_at: null, comments: 0,
                    title, body, labels: [(.labels // [])[] | {name: .}]}' "$input" >"$FX/$(key "$path/$n")"
                cat "$FX/$(key "$path/$n")" ;;
            repos/*/labels)
                cp "$input" "$FX/$(key "$path/$(jq -r '.name' "$input")")"
                cat "$input" ;;
            *) echo "stub gh: unexpected POST $path" >&2; exit 1 ;;
        esac ;;
    *) echo "stub gh: unexpected method $method" >&2; exit 1 ;;
esac
EOF
    chmod +x "$BIN/gh" && cp "$(dirname "${BASH_SOURCE[0]}")/misbehavior-graphql-stub.sh" "$BIN/graphql-stub" || exit 2
    PATH="$BIN:$PATH"
    GH_FIXTURES=$FX
    export PATH GH_FIXTURES

    # The writer's own account, and the repositories the suites use, all
    # placeholders: acme/widgets is public with issues on; acme/noissues is
    # public with issues off; acme/secret answers 404, so it reads as private.
    putj user '{"login": "finding-bot"}'
    putj repos/acme/widgets '{"default_branch": "main", "private": false, "has_issues": true}'
    putj repos/acme/noissues '{"default_branch": "main", "private": false, "has_issues": false}'
    putj repos/acme/gadgets '{"default_branch": "main", "private": false, "has_issues": true}'
    putj repos/acme/widgets/compare/c0ffee...main '{"status": "ahead"}'

    # The skill file a source cites at c0ffee, and the quoted line in it.
    MBT_QUOTE='Run the check and the tick on one line joined by &&.'
    printf '# Demo\n\nSteps:\n%s\nThen report.\n' "$MBT_QUOTE" >"$MBT_DIR/skill-old.md"
    printf '# Demo\n\nSteps:\nRun the check as its own command and read its exit.\nThen report.\n' >"$MBT_DIR/skill-new.md"
    mbt_content acme/widgets c0ffee "$MBT_DIR/skill-old.md"
    MBT_SOURCE='skill acme/widgets skills/demo/SKILL.md c0ffee #L4-L4'
    MBT_OBSERVED='Ran the check and the tick on one line; the check failed and the run went on.'
}

# mbt_search <repo> <numbers...>: both window searches of the repository
# find these issues.
mbt_search() {
    local repo=$1 q
    shift
    for q in "repo:$repo label:misbehavior-finding is:issue" "repo:$repo \"misbehavior/1\" in:body is:issue"; do
        putj "search/issues?q=$(jq -rn --arg q "$q" '$q | @uri')&per_page=100&page=1" \
            "$(jq -n --arg r "$repo" '$ARGS.positional | map(tonumber)
                | {total_count: length, incomplete_results: false,
                   items: map({number: ., repository_url: "https://api.github.com/repos/\($r)"})}' --args "$@")"
    done
}

# mbt_content <repo> <ref> <file>: serve skills/demo/SKILL.md at that ref.
mbt_content() {
    putj "repos/$1/contents/skills/demo/SKILL.md?ref=$2" \
        "$(jq -n --rawfile f "$3" '{encoding: "base64", content: ($f | @base64)}')"
}

# mbt_fix_pr <repo> <pr> <merge sha> <merged_at> <file at merge> <touched path>:
# a merged pull request after commit c0ffee that touched the given path.
mbt_fix_pr() {
    putj "repos/$1/pulls/$2" "$(jq -n --arg m "$3" --arg at "$4" \
        '{merged_at: $at, merge_commit_sha: $m, base: {ref: "main"}, changed_files: 2, user: {login: "dev-a"}}')"
    putj "repos/$1/pulls/$2/files?per_page=100&page=1" \
        "$(jq -n --arg p "$6" '[{filename: "README.md"}, {filename: $p}]')"
    putj "repos/$1/compare/c0ffee...$3" '{"status": "ahead"}'
    mbt_content "$1" "$3" "$5"
}
