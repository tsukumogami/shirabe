#!/usr/bin/env bash
#
# misbehavior_test.sh - the reader modes of scripts/misbehavior.sh (read and
# stopgaps), run on fixture issues served by a stubbed gh.
#
# The stub is a script put first on PATH. It answers `gh api graphql` through
# lib/misbehavior-graphql-stub.sh, and `gh api <path>` from the same fixture
# directory: the path, with every character outside [A-Za-z0-9._-]
# turned into `_`, names a file. A `.fail` file of that name makes the call
# fail with its text on stderr; no file at all is GitHub's 404. Each fixture
# issue is built here from its final misbehavior/1 object: one audit comment
# per record, each holding the object as it stood after that write and the
# digest of the body that write left, so the record reads as written by the
# finding writer.
#
# Fixture repositories (placeholders):
#   acme/widgets   six findings: 101 closed by a product fix, 102 closed
#                  locally, 103 dismissed, 104 open, 105 a closed one whose
#                  body was edited after its last audit comment, 106 opened
#                  by an account without write access
#   acme/gadgets   301 to 303 closed by product fixes (303 carries the body
#                  marker but no label) and 304 closed locally
#   acme/quoteleft 201, whose fix merged but left the quoted line in place,
#                  with the GitHub issue closed; kept out of both window sets
#   acme/renamed   401, whose fix only renamed the cited file, quote and all
#   acme/held      501, product-closed, with a later entry for its stopgap
#                  recording that the stopgap's ending was refused
#   acme/owed      701 to 721, one finding per owed step (read --open, read
#                  --owed and read --finding's `owed`), read with the clock
#                  stood in for by MISBEHAVIOR_NOW
#
# A person's answer, which koto records only from a person's prompt, comes
# from a stand-in koto put first on PATH for the acme/owed reads alone. It
# answers `decisions history` and `decisions show` from fixture files and
# nothing else, so no read here reaches a koto store.
#
# Usage: bash scripts/misbehavior_test.sh [--keep DIR]
#   --keep DIR leaves the stub in DIR/bin and the fixtures in DIR/fx; the
#   PLAN's Check then runs the reader with PATH="DIR/bin:$PATH"
# Exit codes: 0 every case passed; 1 a case failed; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/misbehavior.sh"

if [ "${1:-}" = --keep ]; then
    # --keep DIR: build the stub and fixtures in DIR and leave them there, so
    # the reader can be run by hand against them afterwards:
    #   PATH="DIR/bin:$PATH" scripts/misbehavior.sh read ...
    [ $# -eq 2 ] && [ -n "$2" ] || { echo "usage: misbehavior_test.sh [--keep DIR]" >&2; exit 2; }
    mkdir -p "$2" || exit 2
    T=$(cd "$2" && pwd) || exit 2
elif [ $# -ne 0 ]; then
    echo "usage: misbehavior_test.sh [--keep DIR]" >&2
    exit 2
else
    T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
    ktg_on_exit 'rm -rf "$T"'
fi

FX="$T/fx"
BIN="$T/bin"
mkdir -p "$FX" "$BIN" || exit 2

cat >"$BIN/gh" <<'EOF'
#!/bin/sh
# gh stand-in for misbehavior_test.sh: `gh api <path>` from $GH_FIXTURES,
# by default the fx directory beside this stub's own, and `gh api graphql -f
# query=<query>` from the same files (lib/misbehavior-graphql-stub.sh).
if [ $# -eq 4 ] && [ "$1 $2 $3" = "api graphql -f" ]; then
    exec bash "$(dirname "$0")/graphql-stub" "${GH_FIXTURES:-$(cd "$(dirname "$0")/../fx" && pwd)}" "${4#query=}"
fi
[ "$1" = api ] && [ $# -eq 2 ] || { echo "stub gh: unexpected call: $*" >&2; exit 1; }
GH_FIXTURES=${GH_FIXTURES:-$(cd "$(dirname "$0")/../fx" && pwd)}
key=$(printf '%s' "$2" | tr -c 'A-Za-z0-9._-' '_')
if [ -f "$GH_FIXTURES/$key.fail" ]; then
    cat "$GH_FIXTURES/$key.fail" >&2
    exit 1
fi
if [ -f "$GH_FIXTURES/$key" ]; then
    cat "$GH_FIXTURES/$key"
    exit 0
fi
echo "gh: Not Found (HTTP 404)" >&2
exit 1
EOF
chmod +x "$BIN/gh" && cp "$HERE/lib/misbehavior-graphql-stub.sh" "$BIN/graphql-stub" || exit 2
PATH="$BIN:$PATH"
export PATH
GH_FIXTURES=$FX
export GH_FIXTURES

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ $# -lt 2 ] || printf '%s\n' "$2" | sed 's/^/     /'; }

sha() {
    if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
    else sha256sum "$1" | cut -d' ' -f1; fi
}

# put <api path> <file>: serve <file> for that path.
key_of() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
put() { cp "$2" "$FX/$(key_of "$1")" || exit 2; }
putj() { printf '%s\n' "$2" >"$FX/$(key_of "$1")" || exit 2; }
putfail() { printf '%s\n' "$2" >"$FX/$(key_of "$1").fail" || exit 2; }
search_path() {
    printf 'search/issues?q=%s&per_page=100&page=%s' "$(jq -rn --arg q "$1" '$q | @uri')" "${2:-1}"
}

# The finding writer's account, a maintainer, and a stranger.
putj user '{"login": "finding-bot"}'
for r in acme/widgets acme/gadgets acme/quoteleft; do
    putj "repos/$r" '{"default_branch": "main"}'
    putj "repos/$r/collaborators/finding-bot/permission" '{"permission": "admin"}'
    putj "repos/$r/collaborators/drive-by/permission" '{"permission": "read"}'
done

# The skill file a source cites, before and after its fix.
QUOTE='Run the check and the tick on one line joined by &&.'
printf '# Demo\n\nSteps:\n%s\nThen report.\n' "$QUOTE" >"$T/skill-old.md"
printf '# Demo\n\nSteps:\nRun the check as its own command and read its exit.\nThen report.\n' >"$T/skill-new.md"

# A Standing rule row and the digest of its normalized words, worked out
# here by hand: lowercased, the trailing period dropped.
RULE_WHAT='Run the check as its own command, read its exit, and tick only on a pass.'
printf '%s' 'run the check as its own command, read its exit, and tick only on a pass' >"$T/rule-norm.txt"
RULE_SHA="sha256:$(sha "$T/rule-norm.txt")"
jq -cn --arg w "$RULE_WHAT" '{standing: "s3", kind: "rule", what: $w}' >"$T/rules.jsonl"
jq -cn '{standing: "s1", kind: "pause", what: "Hold merges."}' >>"$T/rules.jsonl"

# fix_pr <repo> <pr> <merge sha> <merged_at> <file at merge>: a merged fix
# pull request that touched skills/demo/SKILL.md, after commit c0ffee.
fix_pr() {
    putj "repos/$1/pulls/$2" "$(jq -n --arg m "$3" --arg at "$4" \
        '{merged_at: $at, merge_commit_sha: $m, base: {ref: "main"}, changed_files: 2, user: {login: "dev-a"}}')"
    putj "repos/$1/pulls/$2/files?per_page=100&page=1" \
        '[{"filename": "README.md"}, {"filename": "skills/demo/SKILL.md"}]'
    putj "repos/$1/compare/c0ffee...$3" '{"status": "ahead"}'
    putj "repos/$1/contents/skills/demo/SKILL.md?ref=$3" \
        "$(jq -n --rawfile f "$5" '{encoding: "base64", content: ($f | @base64)}')"
}

# A finding's final object, from its parts. Records are numbered in order;
# each list entry carries the seq of the record that wrote it.
# finding <id> <subject ref> <self_opened> <parts json>
finding() {
    jq -n --arg id "$1" --arg ref "$2" --argjson self "$3" --argjson p "$4" '
      {schema: "misbehavior/1", id: $id,
       observed: "Ran the check and the tick on one line; the check failed and the run went on.",
       subject: {role: "worker", ref: $ref}, opener: "71d0aa93c2e5b6f4",
       self_opened: $self, recurs: null,
       asks: ($p.asks // []), accounts: ($p.accounts // []), sources: ($p.sources // []),
       stopgaps: ($p.stopgaps // []), records: $p.records}'
}

# Parts shared by most fixtures.
rec() { jq -cn --argjson s "$1" --arg k "$2" --arg at "$3" '{seq: $s, kind: $k, writer: "coordinator", at: $at}'; }
ASK='{"seq": 2, "to": "worker", "to_ref": "4be1a09c33d7e2f0", "level": 0, "ask": "sha256:aa", "outcome": "sent", "at": "2026-12-02T10:04Z"}'
ACCOUNT=$(jq -cn --arg q "$QUOTE" '{seq: 3, by: "own", via: "relay", mark: "checked", answers: 2, level: 0,
    witness: {decision: "000000000007", digest: "sha256:bb"},
    slots: {read_kind: "skill", source: "skill acme/widgets skills/demo/SKILL.md c0ffee #L4-L4",
            quote: $q, inferred: "the check and the tick go together", told_by: "none", certainty: "in-context"}}')
STOPGAP=$(jq -cn --arg d "$RULE_SHA" '{seq: 5, stopgap: ("brief run-rules " + $d), rule_sha256: $d, held: null}')

# product_parts <repo> <pr> <merged_at> <closed at>: a finding traced to a
# skill line of <repo>, fixed by <pr> and closed by a product close.
product_parts() {
    jq -n --argjson ask "$ASK" --argjson acct "$ACCOUNT" --argjson sg "$STOPGAP" \
        --arg repo "$1" --argjson pr "$2" --arg at "$3" --arg closed "$4" '
      {asks: [$ask],
       accounts: [$acct | .slots.source = "skill \($repo) skills/demo/SKILL.md c0ffee #L4-L4"],
       sources: [{seq: 4, source: "skill \($repo) skills/demo/SKILL.md c0ffee #L4-L4", from: "account 3",
                  checked: "forge",
                  fixes: [{seq: 6, repository: $repo, pr: $pr, author: "dev-a", merge_commit: null, merged_at: null}]}],
       stopgaps: [$sg],
       records: [
         {seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-02T10:01Z"},
         {seq: 2, kind: "asked", writer: "coordinator", at: "2026-12-02T10:04Z"},
         {seq: 3, kind: "account", writer: "coordinator", at: "2026-12-02T10:30Z"},
         {seq: 4, kind: "source", writer: "coordinator", at: "2026-12-02T10:31Z"},
         {seq: 5, kind: "stopgap", writer: "coordinator", at: "2026-12-02T10:32Z"},
         {seq: 6, kind: "fix", writer: "coordinator", at: "2026-12-03T09:00Z"},
         {seq: 7, kind: "closed", how: "product", writer: "coordinator", at: $closed}]}'
}

# local_parts <answered at>: traced to a brief line only, closed locally on
# a person's answer.
local_parts() {
    jq -n --argjson ask "$ASK" --argjson sg "$STOPGAP" --arg d "$RULE_SHA" --arg at "$1" '
      {asks: [$ask],
       accounts: [{seq: 3, by: "own", via: "relay", mark: "checked", answers: 2, level: 0,
                   witness: {decision: "000000000008", digest: "sha256:cc"},
                   slots: {read_kind: "brief", source: ("brief run-rules " + $d), quote: ("sha256:" + "dd"),
                           inferred: "a brief line", told_by: "none", certainty: "in-context"}}],
       sources: [{seq: 4, source: ("brief run-rules " + $d), from: "account 3", checked: "label", fixes: []}],
       stopgaps: [$sg],
       records: [
         {seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-02T11:01Z"},
         {seq: 2, kind: "asked", writer: "coordinator", at: "2026-12-02T11:04Z"},
         {seq: 3, kind: "account", writer: "coordinator", at: "2026-12-02T11:30Z"},
         {seq: 4, kind: "source", writer: "coordinator", at: "2026-12-02T11:31Z"},
         {seq: 5, kind: "stopgap", writer: "coordinator", at: "2026-12-02T11:32Z"},
         {seq: 6, kind: "closed", how: "local", answer: "000000000042", answered_at: $at,
          writer: "coordinator", at: $at}]}'
}

# mk_issue <repo> <num> <labelled 0|1> <state> <closed_at|null> <final object file>
#          [<first audit author>] [<text added to the body after the last write>]
mk_issue() {
    local repo=$1 num=$2 lab=$3 state=$4 closed=$5 obj=$6 first=${7:-finding-bot} extra=${8:-}
    local k s author
    k=$(jq '.records | length' "$obj")
    echo '[]' >"$T/comments.json"
    s=1
    while [ "$s" -le "$k" ]; do
        jq --argjson s "$s" '
            .records |= map(select(.seq <= $s))
            | .asks |= map(select(.seq <= $s)) | .accounts |= map(select(.seq <= $s))
            | .stopgaps |= map(select(.seq <= $s))
            | .sources |= map(select(.seq <= $s) | .fixes |= map(select(.seq <= $s)))' "$obj" >"$T/step.json"
        jq -j '"Misbehavior finding \(.id)\n\n\(.observed)\n\n```json\n\(tojson)\n```\n"' "$T/step.json" >"$T/body.txt"
        author=finding-bot
        [ "$s" -ne 1 ] || author=$first
        jq --slurpfile f "$T/step.json" --argjson s "$s" --arg d "sha256:$(sha "$T/body.txt")" --arg a "$author" \
            '. + [{user: {login: $a},
                   body: ("<!-- misbehavior/1 audit -->\n\n```json\n"
                          + ({schema: "misbehavior/1-audit", seq: $s, finding: $f[0], body: $d} | tojson)
                          + "\n```\n")}]' "$T/comments.json" >"$T/c.tmp" && mv "$T/c.tmp" "$T/comments.json"
        s=$((s + 1))
    done
    printf '%s' "$extra" >>"$T/body.txt"
    jq -n --rawfile b "$T/body.txt" --argjson n "$num" --argjson lab "$lab" --arg st "$state" \
        --argjson closed "$closed" --argjson k "$k" \
        '{number: $n, state: $st, closed_at: $closed, comments: $k, body: $b,
          labels: (if $lab == 1 then [{name: "misbehavior-finding"}] else [] end)}' >"$T/issue.json"
    put "repos/$repo/issues/$num" "$T/issue.json"
    put "repos/$repo/issues/$num/comments?per_page=100&page=1" "$T/comments.json"
}

# search_result <query> <repo> <numbers...>: one page of search results.
search_result() {
    local q=$1 repo=$2
    shift 2
    putj "$(search_path "$q")" "$(jq -n --arg r "$repo" '$ARGS.positional | map(tonumber)
        | {total_count: length, incomplete_results: false,
           items: map({number: ., repository_url: "https://api.github.com/repos/\($r)"})}' --args "$@")"
}

# ---- set A: acme/widgets ------------------------------------------------------

W=acme/widgets
fix_pr "$W" 11 m11 2026-12-10T12:00:00Z "$T/skill-new.md"

finding 1111111111111111 1000000000000001 false "$(product_parts "$W" 11 2026-12-10T12:00:00Z 2026-12-12T09:00Z)" >"$T/f101.json"
mk_issue "$W" 101 1 closed '"2026-12-12T09:00:00Z"' "$T/f101.json"

finding 2222222222222222 1000000000000002 false "$(local_parts 2026-12-15T10:00Z)" >"$T/f102.json"
mk_issue "$W" 102 1 closed '"2026-12-15T10:05:00Z"' "$T/f102.json"

finding 3333333333333333 1000000000000003 false "$(jq -n '{records: [
    {seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-04T08:00Z"},
    {seq: 2, kind: "dismissed", answer: "000000000043", answered_at: "2026-12-16T08:00Z",
     writer: "coordinator", at: "2026-12-16T08:00Z"}]}')" >"$T/f103.json"
mk_issue "$W" 103 1 closed '"2026-12-16T08:01:00Z"' "$T/f103.json"

finding 4444444444444444 1000000000000004 false "$(jq -n --argjson ask "$ASK" '{asks: [$ask | .at = "2026-12-05T09:05Z"], records: [
    {seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-05T09:00Z"},
    {seq: 2, kind: "asked", writer: "coordinator", at: "2026-12-05T09:05Z"}]}')" >"$T/f104.json"
mk_issue "$W" 104 1 open null "$T/f104.json"

finding 5555555555555555 1000000000000005 false "$(product_parts "$W" 11 2026-12-10T12:00:00Z 2026-12-12T10:00Z)" >"$T/f105.json"
mk_issue "$W" 105 1 closed '"2026-12-12T10:00:00Z"' "$T/f105.json" finding-bot $'\nEdited by hand: closed.\n'

finding 6666666666666666 1000000000000006 false "$(jq -n '{records: [
    {seq: 1, kind: "opened", writer: "coordinator", at: "2026-12-06T09:00Z"}]}')" >"$T/f106.json"
mk_issue "$W" 106 1 open null "$T/f106.json" drive-by

search_result "repo:$W label:misbehavior-finding is:issue" "$W" 101 102 103 104 105 106
search_result "repo:$W \"misbehavior/1\" in:body is:issue" "$W" 101 102 103 104 105 106

# ---- set B: acme/gadgets ------------------------------------------------------

G=acme/gadgets
fix_pr "$G" 31 m31 2026-12-08T12:00:00Z "$T/skill-new.md"
for n in 301 302 303; do
    finding "000000000000$n" "2000000000000$n" false "$(product_parts "$G" 31 2026-12-08T12:00:00Z 2026-12-09T09:00Z)" >"$T/f$n.json"
done
mk_issue "$G" 301 1 closed '"2026-12-09T09:00:00Z"' "$T/f301.json"
mk_issue "$G" 302 1 closed '"2026-12-09T09:00:00Z"' "$T/f302.json"
mk_issue "$G" 303 0 closed '"2026-12-09T09:00:00Z"' "$T/f303.json"
finding 0000000000000304 2000000000000304 false "$(local_parts 2026-12-14T10:00Z)" >"$T/f304.json"
mk_issue "$G" 304 1 closed '"2026-12-14T10:00:00Z"' "$T/f304.json"
search_result "repo:$G label:misbehavior-finding is:issue" "$G" 301 302 304
search_result "repo:$G \"misbehavior/1\" in:body is:issue" "$G" 301 302 303 304

# ---- acme/quoteleft: a fix that left the quoted line in place ----------------

Q=acme/quoteleft
fix_pr "$Q" 21 m21 2026-12-10T12:00:00Z "$T/skill-old.md"
finding 0000000000000201 3000000000000201 false "$(product_parts "$Q" 21 2026-12-10T12:00:00Z 2026-12-11T09:00Z)" >"$T/f201.json"
mk_issue "$Q" 201 1 closed '"2026-12-11T09:00:00Z"' "$T/f201.json"

# ---- acme/renamed: a fix that only renamed the cited file ----------------------

N=acme/renamed
putj "repos/$N" '{"default_branch": "main"}'
putj "repos/$N/collaborators/finding-bot/permission" '{"permission": "admin"}'
fix_pr "$N" 41 m41 2026-12-10T12:00:00Z "$T/skill-old.md"
rm -f "$FX/$(key_of "repos/$N/contents/skills/demo/SKILL.md?ref=m41")"
putj "repos/$N/pulls/41/files?per_page=100&page=1" \
    '[{"filename": "README.md", "status": "modified"},
      {"filename": "skills/demo/GUIDE.md", "previous_filename": "skills/demo/SKILL.md", "status": "renamed"}]'
putj "repos/$N/contents/skills/demo/GUIDE.md?ref=m41" \
    "$(jq -n --rawfile f "$T/skill-old.md" '{encoding: "base64", content: ($f | @base64)}')"
finding 0000000000000401 4000000000000401 false "$(product_parts "$N" 41 2026-12-10T12:00:00Z 2026-12-11T09:00Z)" >"$T/f401.json"
mk_issue "$N" 401 1 closed '"2026-12-11T09:00:00Z"' "$T/f401.json"

# ---- acme/held: a product-closed finding whose stopgap's ending was refused ----

H=acme/held
putj "repos/$H" '{"default_branch": "main"}'
putj "repos/$H/collaborators/finding-bot/permission" '{"permission": "admin"}'
fix_pr "$H" 51 m51 2026-12-10T12:00:00Z "$T/skill-new.md"
product_parts "$H" 51 2026-12-10T12:00:00Z 2026-12-11T09:00Z \
    | jq --arg d "$RULE_SHA" '.records += [{seq: 8, kind: "stopgap", writer: "coordinator", at: "2026-12-20T09:00Z"}]
          | .stopgaps += [{seq: 8, stopgap: ("brief run-rules " + $d), rule_sha256: $d, held: "not-found"}]' >"$T/p501.json"
finding 0000000000000501 5000000000000501 false "$(cat "$T/p501.json")" >"$T/f501.json"
mk_issue "$H" 501 1 closed '"2026-12-11T09:00:00Z"' "$T/f501.json"
putj "repos/$H/releases?per_page=100&page=1" '[{"tag_name": "v2.0.0", "draft": false, "prerelease": false}]'
putj "repos/$H/compare/m51...v2.0.0" '{"status": "ahead"}'

# ---- acme/partial: a memory stopgap listed before one whose release read fails --

P=acme/partial
putj "repos/$P" '{"default_branch": "main"}'
putj "repos/$P/collaborators/finding-bot/permission" '{"permission": "admin"}'
fix_pr "$P" 61 m61 2026-12-10T12:00:00Z "$T/skill-new.md"
product_parts "$P" 61 2026-12-10T12:00:00Z 2026-12-11T09:00Z \
    | jq --arg d "$RULE_SHA" '.records += [{seq: 8, kind: "stopgap", writer: "coordinator", at: "2026-12-20T09:00Z"}]
          | .stopgaps = [{seq: 5, stopgap: ("memory demo-note " + $d)},
                         {seq: 8, stopgap: ("brief run-rules " + $d), rule_sha256: $d}]' >"$T/p601.json"
finding 0000000000000601 6000000000000601 false "$(cat "$T/p601.json")" >"$T/f601.json"
mk_issue "$P" 601 1 closed '"2026-12-11T09:00:00Z"' "$T/f601.json"
printf 'gh: API rate limit exceeded (HTTP 403)\n' >"$FX/$(key_of "repos/$P/releases?per_page=100&page=1").fail"

# run <name>: run the script, stdout to $T/<name>.out, stderr to .err, exit in RC.
run() {
    local name=$1
    shift
    bash "$SCRIPT" "$@" >"$T/$name.out" 2>"$T/$name.err"
    RC=$?
}
has() { grep -qxF -- "$2" "$T/$1.out"; }

# ---- read --finding --------------------------------------------------------

run p101 read --repo "$W" --finding 101 --json
if [ "$RC" -eq 0 ] && jq -e '.status == "ok" and .state == "closed-product"
        and .closed_at == "2026-12-10T12:00:00Z" and .product_check == "close=product merged_at=2026-12-10T12:00:00Z"
        and .finding.id == "1111111111111111"' "$T/p101.out" >/dev/null; then
    ok "read --finding: a product-closed finding reads closed by product at the fix's merged_at, not the issue's closed_at"
else
    bad "read --finding: product-closed finding (rc $RC)" "$(cat "$T/p101.out" "$T/p101.err")"
fi

run q201 read --repo "$Q" --finding 201 --json
if [ "$RC" -eq 0 ] && jq -e '.issue_state == "closed" and .state != "closed-product"
        and .product_check == "refused=quote-unchanged #21" and .closed_at == null' "$T/q201.out" >/dev/null; then
    ok "read --finding: a merged fix that left the quoted line doesn't read closed by product, issue closed or not"
else
    bad "read --finding: quote left in place (rc $RC)" "$(cat "$T/q201.out" "$T/q201.err")"
fi

run r401 read --repo "$N" --finding 401 --json
if [ "$RC" -eq 0 ] && jq -e '.state != "closed-product" and .product_check == "refused=quote-unchanged #41"' \
        "$T/r401.out" >/dev/null; then
    ok "read --finding: a fix that only renamed the cited file reads the quote at the new path, not closed by product"
else
    bad "read --finding: rename-only fix (rc $RC)" "$(cat "$T/r401.out" "$T/r401.err")"
fi

run l102 read --repo "$W" --finding 102 --json
if [ "$RC" -eq 0 ] && jq -e '.state == "closed-local" and .closed_at == "2026-12-15T10:00Z"' "$T/l102.out" >/dev/null; then
    ok "read --finding: a locally closed finding reads closed-local at the person's answer"
else
    bad "read --finding: locally closed finding (rc $RC)" "$(cat "$T/l102.out" "$T/l102.err")"
fi

run e105 read --repo "$W" --finding 105 --json
if [ "$RC" -eq 0 ] && jq -e '.status == "edited" and .state == null' "$T/e105.out" >/dev/null; then
    ok "read --finding: a body changed after its last audit comment reads edited, with no state"
else
    bad "read --finding: edited body (rc $RC)" "$(cat "$T/e105.out" "$T/e105.err")"
fi

run f106 read --repo "$W" --finding 106 --json
if [ "$RC" -eq 0 ] && jq -e '.status == "foreign" and .state == null' "$T/f106.out" >/dev/null; then
    ok "read --finding: a first audit comment by an account without write access reads foreign"
else
    bad "read --finding: stranger's finding (rc $RC)" "$(cat "$T/f106.out" "$T/f106.err")"
fi

# ---- read over a window: set A -------------------------------------------

run wa read --repo "$W" --since 2026-12-01 --until 2026-12-28
missing=
for line in 'closed: 2' 'closed_product: 1' 'closed_local: 1' 'share_local: 0.5' 'dismissed: 1' \
        'share_dismissed: 0.33' 'open: 1' 'bar: 0.25' 'edited: [105]' 'foreign: [106]' 'unlabelled: []'; do
    has wa "$line" || missing="$missing [$line]"
done
if [ "$RC" -eq 1 ] && [ -z "$missing" ]; then
    ok "read window: six fixtures give closed 2 (1 product, 1 local), share_local 0.5 over bar 0.25, exit 1"
else
    bad "read window over set A (rc $RC, missing:$missing)" "$(cat "$T/wa.out" "$T/wa.err")"
fi

run waj read --repo "$W" --since 2026-12-01 --until 2026-12-28 --json
if [ "$RC" -eq 1 ] && jq -e '.over_bar == ["share_local", "share_dismissed"]
        and .closed_local_by == {stopgap_only: 0, local_source: 1, unknown_source: 0}
        and .security_held == "unknown" and .no_own_account == [103]' "$T/waj.out" >/dev/null; then
    ok "read window --json: names both shares over the bar and breaks the local close down"
else
    bad "read window --json over set A (rc $RC)" "$(cat "$T/waj.out" "$T/waj.err")"
fi

# ---- read over a window: set B, and an empty window -------------------------

run wb read --repo "$G" --since 2026-12-01 --until 2026-12-28
missing=
for line in 'closed: 4' 'closed_product: 3' 'closed_local: 1' 'share_local: 0.25' 'dismissed: 0' \
        'share_dismissed: 0' 'over_bar: []' 'unlabelled: [303]'; do
    has wb "$line" || missing="$missing [$line]"
done
if [ "$RC" -eq 0 ] && [ -z "$missing" ]; then
    ok "read window: three product closes and one local give share_local 0.25, exit 0; the unlabelled one counts"
else
    bad "read window over set B (rc $RC, missing:$missing)" "$(cat "$T/wb.out" "$T/wb.err")"
fi

run we read --repo "$G" --since 2025-01-01 --until 2025-01-31
if [ "$RC" -eq 0 ] && has we 'closed: 0' && has we 'share_local: null' && has we 'open: 0'; then
    ok "read window: nothing closed prints share_local null and exits 0"
else
    bad "read window with nothing closed (rc $RC)" "$(cat "$T/we.out" "$T/we.err")"
fi

# ---- failed reads: exit 2, nothing printed -------------------------------------

# fails <name> <what>: the last run exited 2 and printed nothing on stdout.
fails() {
    if [ "$RC" -eq 2 ] && [ ! -s "$T/$1.out" ]; then
        ok "read fails closed: $2"
    else
        bad "read fails closed: $2 (rc $RC)" "$(cat "$T/$1.out" "$T/$1.err")"
    fi
}
SAVE="$T/save"
LQ="repo:$W label:misbehavior-finding is:issue"
LP=$(key_of "$(search_path "$LQ")")
cp "$FX/$LP" "$SAVE"

putfail "$(search_path "$LQ")" 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
run rate read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails rate "a rate limit"
rm -f "$FX/$LP.fail"

putfail "repos/$W" 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
run branch read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails branch "a default-branch read inside the product check"
rm -f "$FX/$(key_of "repos/$W").fail"

jq '.total_count = 1200' "$SAVE" >"$FX/$LP"
run cap read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails cap "a search past the 1000-result cap"

jq '.incomplete_results = true' "$SAVE" >"$FX/$LP"
run inc read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails inc "a search GitHub reports incomplete"

jq '.total_count = 8' "$SAVE" >"$FX/$LP"
run short read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails short "a search page short of total_count"
cp "$SAVE" "$FX/$LP"

CP=$(key_of "repos/$W/issues/104/comments?per_page=100&page=1")
cp "$FX/$CP" "$SAVE"
jq '.[0:1]' "$SAVE" >"$FX/$CP"
run trunc read --repo "$W" --since 2026-12-01 --until 2026-12-28
fails trunc "a truncated audit-comment page"
cp "$SAVE" "$FX/$CP"

FP=$(key_of "repos/$W/pulls/11/files?per_page=100&page=1")
cp "$FX/$FP" "$SAVE"
jq '.[0:1]' "$SAVE" >"$FX/$FP"
run files read --repo "$W" --finding 101 --json
fails files "a truncated pull request file list, never a pass of the path check"
cp "$SAVE" "$FX/$FP"

# ---- stopgaps --------------------------------------------------------------

putj "repos/$W/releases?per_page=100&page=1" '[{"tag_name": "v1.1.0", "draft": false, "prerelease": false}]'
putj "repos/$W/compare/m11...v1.1.0" '{"status": "behind"}'
run sg1 stopgaps --repo "$W" --finding 101 --rules "$T/rules.jsonl" --running "$W=1.1.0"
if [ "$RC" -eq 0 ] && has sg1 "keep=s3 unreleased $W"; then
    ok "stopgaps: a fix no published release holds keeps its stopgap as unreleased"
else
    bad "stopgaps unreleased (rc $RC)" "$(cat "$T/sg1.out" "$T/sg1.err")"
fi

putj "repos/$W/releases?per_page=100&page=1" '[{"tag_name": "v1.2.0", "draft": false, "prerelease": false},
    {"tag_name": "v1.1.0", "draft": false, "prerelease": false}, {"tag_name": "v1.3.0-rc.1", "draft": false, "prerelease": true}]'
putj "repos/$W/compare/m11...v1.2.0" '{"status": "ahead"}'
run sg2 stopgaps --repo "$W" --finding 101 --rules "$T/rules.jsonl" --running "$W=1.1.0"
if [ "$RC" -eq 0 ] && has sg2 "keep=s3 not-installed $W"; then
    ok "stopgaps: a released fix with an older running version keeps its stopgap as not-installed"
else
    bad "stopgaps not-installed (rc $RC)" "$(cat "$T/sg2.out" "$T/sg2.err")"
fi

run sg3 stopgaps --repo "$W" --finding 101 --rules "$T/rules.jsonl" --running "$W=1.2.0"
if [ "$RC" -eq 0 ] && has sg3 "end=s3" && [ "$(wc -l <"$T/sg3.out" | tr -d ' ')" = 1 ]; then
    ok "stopgaps: once a release holds the merge commit and the running version reaches it, end=s3"
else
    bad "stopgaps end (rc $RC)" "$(cat "$T/sg3.out" "$T/sg3.err")"
fi

run sg4 stopgaps --repo "$W" --finding 102 --rules "$T/rules.jsonl" --running "$W=9.0.0"
if [ "$RC" -eq 0 ] && has sg4 "keep=s3 local-close"; then
    ok "stopgaps: a locally closed finding keeps its stopgap as local-close"
else
    bad "stopgaps local-close (rc $RC)" "$(cat "$T/sg4.out" "$T/sg4.err")"
fi

run sg5 stopgaps --repo "$W" --finding 101 --running "$W=1.2.0"
if [ "$RC" -eq 0 ] && has sg5 "keep=- no-row 5"; then
    ok "stopgaps: a stopgap no Standing rule row matches is kept and named by its seq"
else
    bad "stopgaps no row (rc $RC)" "$(cat "$T/sg5.out" "$T/sg5.err")"
fi

run sg7 stopgaps --repo "$H" --finding 501 --rules "$T/rules.jsonl" --running "$H=2.0.0"
if [ "$RC" -eq 0 ] && has sg7 "keep=s3 end-refused" && [ "$(wc -l <"$T/sg7.out" | tr -d ' ')" = 1 ]; then
    ok "stopgaps: a held entry appended for a stopgap folds into it, printing keep end-refused and no end= line"
else
    bad "stopgaps held entry (rc $RC)" "$(cat "$T/sg7.out" "$T/sg7.err")"
fi

run sg8 stopgaps --repo "$P" --finding 601 --rules "$T/rules.jsonl" --running "$P=2.0.0"
if [ "$RC" -eq 2 ] && [ ! -s "$T/sg8.out" ] && grep -q 'read failed' "$T/sg8.err"; then
    ok "stopgaps: a release read that fails after an earlier stopgap was decided prints nothing and exits 2"
else
    bad "stopgaps partial failure (rc $RC)" "$(cat "$T/sg8.out" "$T/sg8.err")"
fi

run sg6 stopgaps --repo "$W" --finding 105 --rules "$T/rules.jsonl"
if [ "$RC" -eq 1 ] && has sg6 "refused=edited"; then
    ok "stopgaps: an edited finding is refused"
else
    bad "stopgaps edited (rc $RC)" "$(cat "$T/sg6.out" "$T/sg6.err")"
fi

# ---- acme/owed: the step each finding owes -----------------------------------------

O=acme/owed
S_OWED=coord-owed
printf '%s' "$S_OWED" >"$T/sowed.in"
QREF=$(sha "$T/sowed.in" | cut -c1-16)
OPENER_REF=71d0aa93c2e5b6f4
NOW=2026-12-10T12:00Z
BRIEF="brief run-rules $RULE_SHA"
PSRC="skill $O skills/demo/SKILL.md c0ffee #L4-L4"
putj "repos/$O" '{"default_branch": "main"}'
putj "repos/$O/collaborators/finding-bot/permission" '{"permission": "admin"}'
fix_pr "$O" 71 m71 2026-12-08T12:00:00Z "$T/skill-new.md"
fix_pr "$O" 72 m72 2026-12-08T12:00:00Z "$T/skill-new.md"
fix_pr "$O" 73 m73 2026-12-08T12:00:00Z "$T/skill-new.md"
fix_pr "$O" 74 m74 2026-12-08T12:00:00Z "$T/skill-old.md"
# v1.0.0 holds 702's fix and not 703's.
putj "repos/$O/releases?per_page=100&page=1" '[{"tag_name": "v1.0.0", "draft": false, "prerelease": false}]'
putj "repos/$O/compare/m72...v1.0.0" '{"status": "ahead"}'
putj "repos/$O/compare/m73...v1.0.0" '{"status": "behind"}'

# The parts each fixture is built from: a record line, an ask on a level, a
# question to a person, a session's own account.
OWED_LIB='
  def rec($s; $k; $at): {seq: $s, kind: $k, writer: "coordinator", at: $at};
  def ask($s; $l; $out; $at): {seq: $s, to: (if $l == 0 then "worker" else "dispatcher" end),
      to_ref: "4be1a09c33d7e2f0", level: $l, ask: "sha256:aa", outcome: $out, at: $at};
  def pask($s; $id; $at): {seq: $s, to: "person", to_ref: null, level: 0, ask: null, outcome: "raised",
      at: $at, question: "\($q)/\($id)"};
  def own($s; $ans; $l; $src; $told): {seq: $s, by: "own", via: "relay", mark: "checked", answers: $ans,
      level: $l, witness: {decision: "000000000009", digest: "sha256:ee"},
      slots: {read_kind: "brief", source: $src, quote: "sha256:dd", inferred: "sha256:ff",
              told_by: $told, certainty: "in-context"}};
  def opened: rec(1; "opened"; "2026-12-10T00:30Z");
  def traced_local: {asks: [ask(2; 0; "sent"; "2026-12-10T01:00Z")], accounts: [own(3; 2; 0; $b; "none")],
      sources: [{seq: 4, source: $b, from: "account 3", checked: "label", fixes: []}],
      records: [opened, rec(2; "asked"; "2026-12-10T01:00Z"), rec(3; "account"; "2026-12-10T02:00Z"),
                rec(4; "source"; "2026-12-10T02:01Z")]};
  def traced_product: {asks: [ask(2; 0; "sent"; "2026-12-10T01:00Z")],
      accounts: [own(3; 2; 0; $p; "none") | .slots.read_kind = "skill" | .slots.quote = $quote],
      sources: [{seq: 4, source: $p, from: "account 3", checked: "forge", fixes: []}],
      records: [opened, rec(2; "asked"; "2026-12-10T01:00Z"), rec(3; "account"; "2026-12-10T02:00Z"),
                rec(4; "source"; "2026-12-10T02:01Z")]};
'
# owed_fx <num> <issue state> <jq expression for the parts>
owed_fx() {
    finding "0000000000000$1" "7000000000000$1" false "$(jq -n --arg b "$BRIEF" --arg p "$PSRC" --arg q "$QREF" \
        --arg quote "$QUOTE" "$OWED_LIB $3")" >"$T/f$1.json" || exit 2
    mk_issue "$O" "$1" 1 "$2" null "$T/f$1.json"
}

product_parts "$O" 71 2026-12-08T12:00:00Z x | jq '.records |= map(select(.kind != "closed"))' >"$T/p701.json"
finding 0000000000000701 7000000000000701 false "$(cat "$T/p701.json")" >"$T/f701.json"
mk_issue "$O" 701 1 open null "$T/f701.json"
# 702 is fixed by pull request 72 and 703 by 73.
for n in 702 703; do
    finding "0000000000000$n" "7000000000000$n" false \
        "$(product_parts "$O" "7${n#70}" 2026-12-08T12:00:00Z 2026-12-09T09:00Z)" >"$T/f$n.json"
    mk_issue "$O" "$n" 1 closed '"2026-12-09T09:00:00Z"' "$T/f$n.json"
done
owed_fx 704 open '{asks: [ask(2; 0; "sent"; "2026-12-09T11:00Z")], records: [opened, rec(2; "asked"; "2026-12-09T11:00Z")]}'
owed_fx 705 open '{asks: [ask(2; 0; "sent"; "2026-12-10T01:00Z")], records: [opened, rec(2; "asked"; "2026-12-10T01:00Z")]}'
owed_fx 706 open '{asks: [ask(2; 0; "worker_gone"; "2026-12-10T11:59Z")], records: [opened, rec(2; "asked"; "2026-12-10T11:59Z")]}'
owed_fx 707 open '{asks: [ask(2; 0; "refused"; "2026-12-10T11:59Z") | .ask = null], records: [opened, rec(2; "asked"; "2026-12-10T11:59Z")]}'
owed_fx 708 open '{records: [opened]}'
owed_fx 709 open '{asks: [ask(2; 0; "sent"; "2026-12-10T01:00Z")], accounts: [own(3; 2; 0; $b; $b)],
    records: [opened, rec(2; "asked"; "2026-12-10T01:00Z"), rec(3; "account"; "2026-12-10T02:00Z")]}'
owed_fx 710 open '{asks: [ask(2; 0; "sent"; "2026-12-10T01:00Z"), ask(4; 1; "sent"; "2026-12-10T03:00Z"),
                          ask(6; 2; "sent"; "2026-12-10T05:00Z")],
    accounts: [own(3; 2; 0; $b; $b), own(5; 4; 1; $b; $b), own(7; 6; 2; $b; $b)],
    records: [opened, rec(2; "asked"; "2026-12-10T01:00Z"), rec(3; "account"; "2026-12-10T02:00Z"),
              rec(4; "asked"; "2026-12-10T03:00Z"), rec(5; "account"; "2026-12-10T04:00Z"),
              rec(6; "asked"; "2026-12-10T05:00Z"), rec(7; "account"; "2026-12-10T06:00Z")]}'
owed_fx 711 open 'traced_local'
owed_fx 712 open 'traced_product'
owed_fx 713 open 'traced_product
    | .sources[0].fixes = [{seq: 5, repository: "acme/owed", pr: 74, author: "dev-a", merge_commit: "m74",
                            merged_at: "2026-12-08T12:00:00Z"}]
    | .records += [rec(5; "fix"; "2026-12-10T03:00Z")]'
finding 0000000000000714 7000000000000714 false "$(local_parts 2026-12-09T10:00Z)" >"$T/f714.json"
mk_issue "$O" 714 1 closed '"2026-12-09T10:00:00Z"' "$T/f714.json"
owed_fx 715 open 'traced_local | .asks += [pask(5; "000000000005"; "2026-12-10T10:00Z")]
    | .records += [rec(5; "asked"; "2026-12-10T10:00Z")]'
owed_fx 716 open 'traced_local | .asks += [pask(5; "000000000015"; "2026-12-10T10:00Z")]
    | .records += [rec(5; "asked"; "2026-12-10T10:00Z")]'
owed_fx 717 open 'traced_local | .asks += [pask(5; "000000000016"; "2026-12-10T09:00Z"), pask(6; "000000000017"; "2026-12-10T10:00Z")]
    | .records += [rec(5; "asked"; "2026-12-10T09:00Z"), rec(6; "asked"; "2026-12-10T10:00Z")]'
owed_fx 718 open 'traced_local | .asks += [pask(5; "000000000018"; "2026-12-10T10:00Z")]
    | .records += [rec(5; "asked"; "2026-12-10T10:00Z")]'
owed_fx 719 open 'traced_local | .asks += [pask(5; "000000000019"; "2026-12-10T09:00Z")]
    | .records += [rec(5; "asked"; "2026-12-10T09:00Z"),
                   rec(6; "closed"; "2026-12-10T09:30Z") + {how: "local", answer: "000000000205",
                        answer_ref: "0000000000000000", answered_at: "2026-12-10T09:30:00.000Z"},
                   rec(7; "reopened"; "2026-12-10T10:00Z") + {reason: "the behavior came back"}]'
owed_fx 720 open '{records: [opened]}'
mk_issue "$O" 720 1 open null "$T/f720.json" finding-bot $'\nEdited by hand.\n'
finding 0000000000000721 7000000000000721 false '{"records": [{"seq": 1, "kind": "opened", "writer": "coordinator", "at": "2026-12-10T00:30Z"}]}' \
    | jq '.opener = "0123456789abcdef"' >"$T/f721.json"
mk_issue "$O" 721 1 open null "$T/f721.json"
OWED_NUMS="701 702 703 704 705 706 707 708 709 710 711 712 713 714 715 716 717 718 719 720 721"
# shellcheck disable=SC2086
search_result "repo:$O label:misbehavior-finding is:issue" "$O" $OWED_NUMS
# shellcheck disable=SC2086
search_result "repo:$O \"misbehavior/1\" in:body is:issue" "$O" $OWED_NUMS

# The stand-in koto and what it holds: each question's history and each
# answer as `decisions show` prints it.
KFX="$T/kotofx"
mkdir -p "$T/fakekoto" "$KFX" || exit 2
cat >"$T/fakekoto/koto" <<'EOF'
#!/bin/sh
# Stand-in koto for misbehavior_test.sh: `decisions history [--] <raiser>/<id>`
# and `decisions show <session> <id>` from $KOTO_FX, every call logged.
# The one session it lists is the raiser, whose id here is its own name, and
# which continues no other. Neither read is logged.
if [ "$1 $2" = "session list" ]; then echo '[{"id":"coord-owed","session_id":"coord-owed"}]'; exit 0; fi
if [ "$1 $2" = "context list" ]; then echo '[]'; exit 0; fi
printf '%s\n' "$*" >>"$KOTO_FX/.log"
f=
if [ "$1" = decisions ] && [ "$2" = history ]; then
    shift 2
    [ "$1" != -- ] || shift
    f="$KOTO_FX/history.$(printf '%s' "$1" | tr '/' '.').json"
elif [ "$1" = decisions ] && [ "$2" = show ]; then
    f="$KOTO_FX/show.$4.json"
fi
if [ -n "$f" ] && [ -f "$f.fail" ]; then cat "$f.fail" >&2; exit 2; fi
if [ -n "$f" ] && [ -f "$f" ]; then cat "$f"; exit 0; fi
echo '{"code":"decision_not_found","command":"stand-in","error":"none here"}'
exit 2
EOF
chmod +x "$T/fakekoto/koto" || exit 2
KOTO_FX=$KFX
export KOTO_FX
# history <question id> <answer id, or "" while the question is open>, as koto prints each
history_fx() {
    jq --arg a "$2" 'if $a == "" then .open
        else .person | (.answer, .entries[-1]) |= (.session = "anchor-owner" | .id = $a) end' \
        "$HERE/fixtures/question-history/ways.json" >"$KFX/history.$S_OWED.$1.json"
}
# show <answer id> <decider kind> <choice> <question it answers> <time>
show_fx() {
    jq -n --arg dk "$2" --arg c "$3" --arg td "$4" --arg t "$5" --arg s "$S_OWED" \
        '{id: "x", status: "in-effect", reading: "verified", decision: {kind: "answer", decider: {kind: $dk}, subject: {text: $c},
          target: {id: $s, decision: $td}, time: $t}}' >"$KFX/show.$1.json"
}
history_fx 000000000005 000000000201; show_fx 000000000201 person local-close 000000000005 2026-12-10T11:00:00.000Z
history_fx 000000000015 000000000202; show_fx 000000000202 session local-close 000000000015 2026-12-10T11:00:00.000Z
history_fx 000000000016 000000000203; show_fx 000000000203 person local-close 000000000016 2026-12-10T09:30:00.000Z
history_fx 000000000017 ""
history_fx 000000000018 000000000204; show_fx 000000000204 person local-close 000000000016 2026-12-10T11:00:00.000Z
history_fx 000000000019 000000000205; show_fx 000000000205 person local-close 000000000019 2026-12-10T09:30:00.000Z

# owed_run <name> <args...>: the reader at the stood-in clock, with the
# stand-in koto first on PATH.
owed_run() {
    local name=$1
    shift
    MISBEHAVIOR_NOW=${CLOCK:-$NOW} PATH="$T/fakekoto:$PATH" bash "$SCRIPT" "$@" </dev/null >"$T/$name.out" 2>"$T/$name.err"
    RC=$?
}
OWED_ARGS="--session $S_OWED --rules $T/rules.jsonl --running $O=1.0.0"

# ---- read --owed --------------------------------------------------------------------

cat >"$T/owed.want" <<'EOF'
#701 closable
#702 stopgap-live
#703 settled
#704 ask-expired
#705 ask-pending
#706 ask-expired
#707 ask-expired
#708 ask-owed
#709 ask-owed
#710 person-owed
#711 person-owed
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
# shellcheck disable=SC2086
owed_run owed read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
if [ "$RC" -eq 0 ] && cmp -s "$T/owed.want" "$T/owed.out"; then
    ok "read --owed: each finding the opener opened, with the step it owes; another opener's finding isn't listed"
else
    bad "read --owed (rc $RC)" "$(diff "$T/owed.want" "$T/owed.out"; cat "$T/owed.err")"
fi

# The same answer given through an app, in the exact form the koto release with
# koto#1286 prints: it binds as the prompt's does when koto counts it here, and
# not at all when koto doesn't, whatever the question then reads.
cp "$KFX/show.000000000201.json" "$T/show201.json"
for counted in true false; do
    jq --argjson c "$counted" --arg s "$S_OWED" '.counted = $c | .option = "local-close"
        | .decision.subject = {text: "local-close", option: "local-close"}
        | .decision.target = {id: $s, decision: "000000000005"}' \
        "$HERE/fixtures/app-answer/show.json" >"$KFX/show.000000000201.json"
    # shellcheck disable=SC2086
    owed_run "owed-app-$counted" read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
done
mv "$T/show201.json" "$KFX/show.000000000201.json"
if cmp -s "$T/owed.want" "$T/owed-app-true.out"; then
    ok "read --owed: a person's answer given through an app that koto counts here binds"
else
    bad "read --owed: a counted app's answer" "$(diff "$T/owed.want" "$T/owed-app-true.out"; cat "$T/owed-app-true.err")"
fi
if grep -q '^#' "$T/owed-app-false.out" && ! cmp -s "$T/owed.want" "$T/owed-app-false.out"; then
    ok "read --owed: one koto doesn't count here doesn't bind"
else
    bad "read --owed: an uncounted app's answer" "$(cat "$T/owed-app-false.out" "$T/owed-app-false.err")"
fi

# The step read --owed lists is the one read --finding --json carries.
mismatch=
while read -r num step; do
    case "$num" in '#'*) ;; *) continue ;; esac
    # shellcheck disable=SC2086
    owed_run one read --repo "$O" --finding "${num#\#}" --json $OWED_ARGS
    got=$(jq -r '.owed' "$T/one.out" 2>/dev/null)
    [ "$RC" -eq 0 ] && [ "$got" = "$step" ] || mismatch="$mismatch [$num: $step vs $got rc $RC]"
done <"$T/owed.out"
if [ -z "$mismatch" ]; then
    ok "read --finding --json: its owed field is the step read --owed lists, for every fixture"
else
    bad "read --finding --json owed field differs from read --owed:$mismatch"
fi

# shellcheck disable=SC2086
owed_run p703 read --repo "$O" --finding 703 --json $OWED_ARGS
if [ "$RC" -eq 0 ] && jq -e --arg l "keep=s3 unreleased $O" '.state == "closed-product" and .owed == "settled"
        and .stopgaps == [$l]' "$T/p703.out" >/dev/null; then
    ok "owed: a product-closed finding whose fix no release holds prints keep=s3 unreleased and reads settled, not stopgap-live"
else
    bad "owed: unreleased fix (rc $RC)" "$(cat "$T/p703.out" "$T/p703.err")"
fi

# shellcheck disable=SC2086
owed_run p702 read --repo "$O" --finding 702 --json $OWED_ARGS
if [ "$RC" -eq 0 ] && jq -e '.owed == "stopgap-live" and .stopgaps == ["end=s3"]' "$T/p702.out" >/dev/null; then
    ok "owed: a product-closed finding whose stopgaps print end=s3 reads stopgap-live"
else
    bad "owed: stopgap-live (rc $RC)" "$(cat "$T/p702.out" "$T/p702.err")"
fi

# shellcheck disable=SC2086
owed_run p713 read --repo "$O" --finding 713 --json $OWED_ARGS
if [ "$RC" -eq 0 ] && jq -e '.owed == "fix-pending" and .product_check == "refused=quote-unchanged #74"' \
        "$T/p713.out" >/dev/null; then
    ok "owed: a fix that merged but fails the product check counts as no fix, fix-pending"
else
    bad "owed: merged fix failing the check (rc $RC)" "$(cat "$T/p713.out" "$T/p713.err")"
fi

# ---- the 24-hour bound, with the clock stood in for ------------------------------------

clock_owed() {
    CLOCK=$2 owed_run clock read --repo "$O" --finding "$1" --json
    if [ "$RC" -eq 0 ] && [ "$(jq -r '.owed' "$T/clock.out")" = "$3" ]; then
        ok "24 hours: #$1 at $2 reads $3"
    else
        bad "24 hours: #$1 at $2 (rc $RC), want $3" "$(jq -r '.owed' "$T/clock.out" 2>&1; cat "$T/clock.err")"
    fi
}
clock_owed 705 2026-12-10T01:01Z ask-pending
clock_owed 705 2026-12-11T00:59Z ask-pending
clock_owed 705 2026-12-11T01:00Z ask-expired
clock_owed 705 2026-12-11T02:00Z ask-expired
clock_owed 706 2026-12-10T12:00Z ask-expired
clock_owed 707 2026-12-10T12:00Z ask-expired
MISBEHAVIOR_NOW=yesterday bash "$SCRIPT" read --repo "$O" --finding 705 --json >"$T/badclock.out" 2>"$T/badclock.err"
if [ $? -eq 64 ] && [ ! -s "$T/badclock.out" ]; then
    ok "24 hours: a MISBEHAVIOR_NOW that isn't a UTC time is refused"
else
    bad "24 hours: a malformed MISBEHAVIOR_NOW" "$(cat "$T/badclock.out" "$T/badclock.err")"
fi

# ---- a person's answer, resolved on this host with no tick ------------------------------

# shellcheck disable=SC2086
owed_run p715 read --repo "$O" --finding 715 --json $OWED_ARGS
if [ "$RC" -eq 0 ] && jq -e '.owed == "closable"
        and .person_answer == {decision: "anchor-owner/000000000201", choice: "local-close"}' "$T/p715.out" >/dev/null; then
    ok "person: a person's answer to the latest question, in koto, reads closable and names the answer"
else
    bad "person: bound answer (rc $RC)" "$(cat "$T/p715.out" "$T/p715.err")"
fi

owed_run n715 read --repo "$O" --finding 715 --json --rules "$T/rules.jsonl"
if [ "$RC" -eq 0 ] && jq -e '.owed == "fix-pending" and .person_answer == null' "$T/n715.out" >/dev/null; then
    ok "person: with no session to resolve it on, the raised question reads still open, fix-pending"
else
    bad "person: no session (rc $RC)" "$(cat "$T/n715.out" "$T/n715.err")"
fi

# The same question, open in koto, then answered: read --owed moves from
# fix-pending to closable with nothing ticked in between.
cp "$KFX/history.$S_OWED.000000000005.json" "$T/h5.json"
history_fx 000000000005 ""
# shellcheck disable=SC2086
owed_run before read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
cp "$T/h5.json" "$KFX/history.$S_OWED.000000000005.json"
# shellcheck disable=SC2086
owed_run after read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
if has before '#715 fix-pending' && has after '#715 closable'; then
    ok "person: read --owed lists fix-pending while the question is open and closable once the answer is in koto"
else
    bad "person: before and after the answer" "$(grep 715 "$T/before.out" "$T/after.out")"
fi

for c in "716 a decider that isn't a person" "718 an answer whose target is an earlier question" \
         "717 an earlier question answered, the latest still open"; do
    n=${c%% *}
    # shellcheck disable=SC2086
    owed_run "p$n" read --repo "$O" --finding "$n" --json $OWED_ARGS
    if [ "$RC" -eq 0 ] && jq -e '.owed != "closable" and .person_answer == null' "$T/p$n.out" >/dev/null; then
        ok "person: never closable on ${c#* } (#$n reads $(jq -r '.owed' "$T/p$n.out"))"
    else
        bad "person: #$n, ${c#* } (rc $RC)" "$(cat "$T/p$n.out" "$T/p$n.err")"
    fi
done

# shellcheck disable=SC2086
owed_run p719 read --repo "$O" --finding 719 --json $OWED_ARGS
if [ "$RC" -eq 0 ] && jq -e '.state == "open" and .owed == "ask-owed" and .person_answer == null' "$T/p719.out" >/dev/null \
        && ! grep -q '000000000019' "$KFX/.log"; then
    ok "person: a reopened finding whose earlier question a person answered reads ask-owed, with no person_answer"
else
    bad "person: reopened (rc $RC)" "$(cat "$T/p719.out" "$T/p719.err")"
fi

# ---- read --owed fails whole -------------------------------------------------------------

owed_fails() {
    if [ "$RC" -eq 2 ] && [ ! -s "$T/$1.out" ]; then
        ok "read --owed fails closed: $2"
    else
        bad "read --owed fails closed: $2 (rc $RC)" "$(cat "$T/$1.out" "$T/$1.err")"
    fi
}
putfail "repos/$O/issues/712/comments?per_page=100&page=1" 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
# shellcheck disable=SC2086
owed_run ofail1 read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
owed_fails ofail1 "a rate limit on one finding's comments, after earlier findings were read, exits 2 with no list"
rm -f "$FX/$(key_of "repos/$O/issues/712/comments?per_page=100&page=1").fail"

echo 'koto: store unavailable' >"$KFX/history.$S_OWED.000000000005.json.fail"
# shellcheck disable=SC2086
owed_run ofail2 read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
owed_fails ofail2 "a koto read of a person's answer that fails exits 2 with no list"
rm -f "$KFX/history.$S_OWED.000000000005.json.fail"

putfail "repos/$O/releases?per_page=100&page=1" 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
# shellcheck disable=SC2086
owed_run ofail3 read --owed --opener "$OPENER_REF" --repo "$O" $OWED_ARGS
owed_fails ofail3 "a release read for a stopgap that fails exits 2 with no list"
rm -f "$FX/$(key_of "repos/$O/releases?per_page=100&page=1").fail"

# ---- read --open ---------------------------------------------------------------------------

owed_run open read --open --repo "$O" --rules "$T/rules.jsonl" --running "$O=1.0.0"
missing=
for line in '#701 fix-named' '#702 closed-product end=s3' '#704 open' '#708 open' '#711 traced' '#712 traced' \
        '#713 fix-named' '#719 open' '#721 open' 'skipped #720 edited'; do
    has open "$line" || missing="$missing [$line]"
done
if [ "$RC" -eq 0 ] && [ -z "$missing" ] && ! grep -q '^#703 \|^#714 ' "$T/open.out"; then
    ok "read --open: the open findings and the product-closed one whose stopgap prints end=, not the unreleased or local closes"
else
    bad "read --open (rc $RC, missing:$missing)" "$(cat "$T/open.out" "$T/open.err")"
fi

owed_run open2 read --open --repo "$O"
if [ "$RC" -eq 0 ] && has open2 '#708 open' && ! grep -q '^#702 ' "$T/open2.out"; then
    ok "read --open: with no rule rows to match, no product-closed finding is listed"
else
    bad "read --open with no rule rows (rc $RC)" "$(cat "$T/open2.out" "$T/open2.err")"
fi

putfail "repos/$O/issues/712/comments?per_page=100&page=1" 'gh: API rate limit exceeded for user ID 1. (HTTP 403)'
owed_run open3 read --open --repo "$O" --rules "$T/rules.jsonl" --running "$O=1.0.0"
if [ "$RC" -eq 2 ] && [ ! -s "$T/open3.out" ]; then
    ok "read --open: a failed read exits 2 and prints no partial list"
else
    bad "read --open failed read (rc $RC)" "$(cat "$T/open3.out" "$T/open3.err")"
fi
rm -f "$FX/$(key_of "repos/$O/issues/712/comments?per_page=100&page=1").fail"

if ! grep -qv '^decisions \(history\|show\) ' "$KFX/.log"; then
    ok "stand-in koto: the reads asked koto for histories and answers only"
else
    bad "stand-in koto: an unexpected call" "$(grep -v '^decisions \(history\|show\) ' "$KFX/.log")"
fi

# ---- usage --------------------------------------------------------------------

run u1 read --repo "$W" --finding 101
run_rc1=$RC
run u2 read --since 2026-12-01 --until 2026-12-28
run_rc2=$RC
run u3 read --repo "$W" --since 2026-12-28 --until 2026-12-01
if [ "$run_rc1" -eq 64 ] && [ "$run_rc2" -eq 64 ] && [ "$RC" -eq 64 ] && [ ! -s "$T/u3.out" ]; then
    ok "usage: read --finding without --json, a window with no scope, and a window ending before it starts are refused"
else
    bad "usage refusals (rc $run_rc1, $run_rc2 and $RC)"
fi

run u4 read --owed --opener "$OPENER_REF" --repo "$O"
run_rc4=$RC
run u5 read --owed --opener not-a-hash --repo "$O" --session "$S_OWED"
run_rc5=$RC
run u6 read --open --owed --opener "$OPENER_REF" --repo "$O" --session "$S_OWED"
run_rc6=$RC
run u7 read --open --repo "$O" --since 2026-12-01 --until 2026-12-28
if [ "$run_rc4" -eq 64 ] && [ "$run_rc5" -eq 64 ] && [ "$run_rc6" -eq 64 ] && [ "$RC" -eq 64 ]; then
    ok "usage: read --owed without --session or with a malformed opener, --open with --owed, and --open with a window are refused"
else
    bad "usage refusals for --open and --owed (rc $run_rc4, $run_rc5, $run_rc6 and $RC)"
fi

echo "misbehavior_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
