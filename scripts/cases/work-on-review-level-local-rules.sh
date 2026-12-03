#!/usr/bin/env bash
# work-on-review-level-local-rules.sh -- the script case for the repository
# rules review-level.sh reads from the default-branch tip.
#
# Usage: scripts/cases/work-on-review-level-local-rules.sh
#
# On a scratch repository whose origin/HEAD names a tip holding
# .claude/shirabe-extensions/review-level-rules.tsv, and a work branch forked
# before the tip's newest line with an uncommitted edit of its own:
#
#   - `review-level.sh rules` prints the shipped rules, the default-tip header
#     naming the tip, then the tip's file, and exits 0;
#   - `classify --local` with that file folds case and puts
#     INTERNAL/x/Y.go in the file's class;
#   - a tip whose file adds a cap makes `rules` exit 64 naming the file, the
#     commit and the line;
#   - `rules --check` accepts shirabe's own local rules file.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. It needs git and jq and no koto, and contacts no remote:
# origin/HEAD is set with update-ref, as a fetch would leave it.
#
# Exit codes: 0 every check passed, 1 one failed, 2 usage.

set -uo pipefail
[ "$#" -eq 0 ] || { echo "usage: work-on-review-level-local-rules.sh"; exit 2; }

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/skills/work-on/scripts/review-level.sh"
SHIPPED="$ROOT/skills/work-on/references/review-level-rules.tsv"
OWN="$ROOT/.claude/shirabe-extensions/review-level-rules.tsv"
LOCAL=.claude/shirabe-extensions/review-level-rules.tsv

FAIL=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAIL=1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/rl-local.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
g() { git -C "$WORK/repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }

mkdir -p "$WORK/repo/.claude/shirabe-extensions"
git init -q -b main "$WORK/repo" || exit 1
printf 'x\n' > "$WORK/repo/readme.md"
printf 'class\tcorex\tInternal/X/**\n' > "$WORK/repo/$LOCAL"
g add -A && g commit -q -m init || exit 1
g checkout -q -b work || exit 1
g checkout -q main || exit 1
printf 'class\tcorex\tInternal/X/**\nrule\tfull\tclass:corex\n' > "$WORK/repo/$LOCAL"
g commit -q -am tighten || exit 1
TIP=$(g rev-parse HEAD)
g update-ref refs/remotes/origin/main "$TIP" || exit 1
g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || exit 1
g checkout -q work || exit 1
printf '# an uncommitted edit\n' > "$WORK/repo/$LOCAL"

{ cat "$SHIPPED"; printf '# repo-local rules: %s at %s (default-tip)\n' "$LOCAL" "$TIP"; g show "$TIP:$LOCAL"; } > "$WORK/expected"
(cd "$WORK/repo" && bash "$SCRIPT" rules) > "$WORK/got" 2> "$WORK/err"
rc=$?
[ "$rc" -eq 0 ] && cmp -s "$WORK/expected" "$WORK/got" \
    && pass "rules prints the shipped rules, the default-tip header and the tip's file" \
    || fail "rules exited $rc or printed something else: $(diff "$WORK/expected" "$WORK/got" | head -5) $(cat "$WORK/err")"

g show "$TIP:$LOCAL" > "$WORK/tip.tsv"
out=$(bash "$SCRIPT" classify --local "$WORK/tip.tsv" INTERNAL/x/Y.go 2>&1)
printf '%s\n' "$out" | awk -F'\t' '$2 ~ /(^|,)corex(,|$)/ { f = 1 } END { exit !f }' \
    && pass "classify --local folds case: INTERNAL/x/Y.go is in corex" \
    || fail "classify --local printed [$out]"

g checkout -q -f main || exit 1
printf 'cap\tlight\tlines<=200\tfiles<=5\tclasses=docs\n' >> "$WORK/repo/$LOCAL"
g commit -q -am "add a cap" || exit 1
BAD=$(g rev-parse HEAD)
g update-ref refs/remotes/origin/main "$BAD" || exit 1
(cd "$WORK/repo" && bash "$SCRIPT" rules) > /dev/null 2> "$WORK/err"
rc=$?
grep -qF "local rules $LOCAL at $BAD, line 3: " "$WORK/err" && [ "$rc" -eq 64 ] \
    && pass "a cap in the tip's file exits 64 naming the file, the commit and the line" \
    || fail "rules exited $rc: $(cat "$WORK/err")"

bash "$SCRIPT" rules --check "$OWN" > /dev/null 2> "$WORK/err" \
    && pass "rules --check accepts shirabe's own local rules file" \
    || fail "rules --check refused shirabe's own file: $(cat "$WORK/err")"

exit "$FAIL"
