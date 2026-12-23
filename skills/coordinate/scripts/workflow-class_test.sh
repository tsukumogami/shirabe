#!/usr/bin/env bash
# workflow-class_test.sh -- which edits to a workflow file an ordinary second
# look may clear, and which need a director's decision. Each case is a base
# file and a head file; the patch GitHub would list is built with git, and a
# gh stand-in serves the list's contents reads.
#
# Usage: bash skills/coordinate/scripts/workflow-class_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/workflow-class-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
CLASS="$HERE/workflow-class.sh"
HEAD=0123456789abcdef0123456789abcdef01234567
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_T/calls"
[ -f "$GH_T/contents.fail" ] && { echo "gh: HTTP 502" >&2; exit 1; }
[ -f "$GH_T/contents" ] && cat "$GH_T/contents"
STUB
chmod +x "$T/bin/gh"
PATH="$T/bin:$PATH"
export PATH GH_T="$T"

cat > "$T/base.yml" <<'YML'
name: CI

# What the checks are for.
on:
  push:
    branches: [main]
  pull_request:
    paths:
      - 'src/**'
      - '!src/docs/**'
  workflow_dispatch:

env:
  GITHUB_TOKEN: ${{ github.token }}

jobs:
  test:
    strategy:
      matrix:
        slice: [1, 2]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - name: Unit
        run: bash scripts/unit_test.sh
      - name: Folded
        run: >
          cargo test
          --all
      - name: Literal
        run: |
          cargo build \
            --locked
          cargo test
      - name: Last
        run: bash scripts/last_test.sh
YML

# entry <head-file> [path] [status] [jq filter]: the one-entry files list.
entry() {
    local p adds dels
    git diff --no-index --no-color "$T/base.yml" "$1" > "$T/diff" || :
    sed -n '/^@@/,$p' "$T/diff" > "$T/patch"
    adds=$(grep -c '^+' "$T/patch" || :)
    dels=$(grep -c '^-' "$T/patch" || :)
    jq -n --rawfile p "$T/patch" --arg f "${2:-.github/workflows/ci.yml}" --arg s "${3:-modified}" \
        --argjson a "$adds" --argjson d "$dels" \
        "[{filename: \$f, status: \$s, additions: \$a, deletions: \$d, changes: (\$a + \$d), patch: (\$p | rtrimstr(\"\n\"))}] | ${4:-.}" > "$T/files.json"
    jq -n --arg c "$(base64 < "$1" | tr -d '\n')" '{type: "file", encoding: "base64", content: $c}' > "$T/contents"
}
# want <ordinary|director> <label>: the class of $T/files.json.
want() {
    local out rc
    out=$(bash "$CLASS" --repo o/r --head "$HEAD" --files "$T/files.json" 2> "$T/err"); rc=$?
    if [ "$rc" -eq 0 ] && [ "${out%% *}" = "$1" ]; then ok "$2"; else bad "$2" "want $1, got [$out] rc=$rc $(head -2 "$T/err")"; fi
}
# after <line-regex> <<text: the base with stdin's lines after the first line
# matching the regex, as $T/head.yml, classified.
after() {
    cat > "$T/ins"
    awk -v re="$1" -v f="$T/ins" '{ print } !d && $0 ~ re { while ((getline l < f) > 0) print l; d = 1 }' "$T/base.yml" > "$T/head.yml"
    cmp -s "$T/base.yml" "$T/head.yml" && bad "fixture: [$1] matched nothing"
    entry "$T/head.yml"
}
# edit <sed expression>: the base edited, as $T/head.yml.
edit() { sed "$1" "$T/base.yml" > "$T/head.yml"; cmp -s "$T/base.yml" "$T/head.yml" && bad "fixture: [$1] changed nothing"; entry "$T/head.yml"; }

echo "== ordinary =="
after '^# What' <<< '# A second line.'; want ordinary "a comment line at the top"
after 'src/docs' <<< "      - 'scripts/**'"; want ordinary "a path added to an existing paths list"
after 'last_test' <<'Y'
      - name: Another suite
        run: bash scripts/another_test.sh
Y
want ordinary "a new step of a name and one literal test script"
after 'last_test' <<< '      - run: python3 scripts/x_test.py'; want ordinary "a new step of one literal test script"
after '^name:' <<< ''; want ordinary "a blank line"

echo "== a new step ahead of an existing one =="
# It runs before a check that was there, and can change what that check reads.
after 'unit_test' <<< '      - run: bash scripts/x_test.sh'; want director "a new test step in the middle of a job"
after '^    steps:' <<< '      - run: bash scripts/x_test.sh'; want director "a new test step at the start of a job"

echo "== an added line that isn't lined up with the list it seems to join =="
after 'src/docs' <<< "        - 'scripts/**'"; want director "a path indented deeper than the paths beside it"
after 'src/docs' <<< "    - 'scripts/**'"; want director "a path indented less than the paths beside it"
sed "s|- 'src/\*\*'|- src/a|" "$T/base.yml" > "$T/b2" && cp "$T/base.yml" "$T/b0" && cp "$T/b2" "$T/base.yml"
after '- src/a' <<< '        - scripts/b'; want director "a deeper entry YAML folds into the path above it"
cp "$T/b0" "$T/base.yml"

echo "== an added line that narrows when checks run =="
after 'workflow_dispatch' <<'Y'
  pull_request_review:
    paths:
      - 'src/**'
Y
want director "a trigger with a first paths filter"
after 'branches: \[main\]' <<'Y'
    paths:
      - 'src/**'
Y
want director "a first paths key on an event that had none"
after 'src/docs' <<< "    branches: [main]"; want director "a first branches key"
after 'src/docs' <<< "    paths-ignore: ['a/**']"; want director "a paths-ignore key"
after 'src/docs' <<< "      - '!scripts/**'"; want director "a negated path"
after 'src/docs' <<< '      - !scripts/x'; want director "a negated path, unquoted"
sed 's/    paths:/    paths-ignore:/' "$T/base.yml" > "$T/b2"; cp "$T/base.yml" "$T/keep"; cp "$T/b2" "$T/base.yml"
after 'src/docs' <<< "      - 'scripts/**'"; want director "a path under paths-ignore"
cp "$T/keep" "$T/base.yml"

echo "== a comment that isn't one =="
after 'run: >' <<< '          # cargo'; want director "a comment line inside a folded run block"
after 'cargo build' <<< '          # note'; want director "a comment after a line ending in a backslash"
after '^          cargo test$' <<< '          # note'; want director "a comment inside a run block"
after '^          cargo test$' <<< '    # out'; want director "a comment that ends a run block early, leaving the rest unreadable"
after '^# What' <<< '# actionlint: ignore'; want director "a comment a checker reads as an exemption"
after 'fetch-depth' <<< '	# tab'; want director "a tab-indented line"
# YAML 1.1 ends a line at these, so what follows one isn't part of the comment.
for c in '\302\205' '\342\200\250' '\342\200\251' '\013' '\014' '\033'; do
    after 'last_test' <<< "        # note$(printf "$c")        if: false"; want director "a comment holding the character $c"
done
after 'last_test' <<< '# café — a note'; want ordinary "a comment in other letters"
for c in nosemgrep NOLINT 'pragma: off' 'suppress this'; do
    after 'last_test' <<< "        # $c"; want director "a comment a checker reads: $c"
done

echo "== a test step that isn't one literal script call =="
for c in 'bash scripts/x_test.sh || true' 'exit 0' 'set +e' 'bash scripts/x_test.sh | tail' 'A=1 bash scripts/x_test.sh' \
    'bash scripts/x_test.sh; true' 'echo A=1 >> $GITHUB_ENV' 'echo /x >> $GITHUB_PATH' 'bash scripts/x_test.sh --skip' \
    'bash ../x_test.sh' 'bash scripts/../x_test.sh' 'bash scripts/x.sh' 'bash /tmp/x_test.sh' 'bash ${{ inputs.x }}_test.sh' '|' '>' ''; do
    after 'last_test' <<< "      - run: $c"; want director "a step running [$c]"
done
after '^          cargo test$' <<< '          bash scripts/x_test.sh'; want director "a test line added to an existing run block"
for k in 'uses: actions/cache@v4' 'if: false' 'continue-on-error: true' 'env: {A: b}' 'shell: bash' 'permissions: write-all' \
    'secrets: inherit' 'working-directory: x' 'timeout-minutes: 1' 'id: x' 'name: again'; do
    after 'last_test' <<Y
      - name: X
        $k
        run: bash scripts/x_test.sh
Y
    want director "a step with [$k]"
done
after 'last_test' <<< '      - name: only a name'; want director "a step with no run"
after 'name: Unit' <<'Y'
        run: bash scripts/x_test.sh
      - name: Stolen
Y
want director "a step that takes another step's name or run"
sed 's/^    runs-on: ubuntu-latest/&\
    defaults:\
      run:\
        shell: sh/' "$T/base.yml" > "$T/b2"; cp "$T/b2" "$T/base.yml"
after 'last_test' <<< '      - run: bash scripts/x_test.sh'; want director "a test step where the job sets its own shell"
cp "$T/keep" "$T/base.yml"
for k in 'if: false' 'continue-on-error: true'; do
    after 'runs-on' <<< "    $k"; want director "a job key [$k]"
    after 'name: Unit' <<< "        $k"; want director "a key on an existing step [$k]"
done
after '^jobs' <<'Y'
  other:
    runs-on: ubuntu-latest
    steps:
      - run: bash scripts/x_test.sh
Y
want director "a whole new job"
after 'GITHUB_TOKEN' <<< '  A: b'; want director "an env value"

echo "== removals, permissions, secrets and releases =="
edit '/unit_test/d'; want director "a removed line"
edit '/^# What/d'; want director "a removed comment"
edit 's/slice: \[1, 2\]/slice: [1]/'; want director "a changed line"
after '^name:' <<'Y'
permissions:
  contents: write
Y
want director "added permissions"
for l in 'permissions: write-all' 'permissions:
  contents: write' 'x: ${{ secrets.TOKEN }}' 'x: ${{ SECRETS.TOKEN }}'; do
    { cat "$T/keep"; printf '%s\n' "$l"; } > "$T/base.yml"
    after '^# What' <<< '# more'; want director "a file holding [$(printf '%s' "$l" | tr '\n' ' ')], whatever the edit"
done
sed 's/^  workflow_dispatch:/  release:/' "$T/keep" > "$T/base.yml"
after '^# What' <<< '# more'; want director "a file a release starts"
sed 's/^    branches: \[main\]/    tags: [v1]/' "$T/keep" > "$T/base.yml"
after '^# What' <<< '# more'; want director "a file a tag starts"
sed 's/^  workflow_dispatch:/  pull_request_target:/' "$T/keep" > "$T/base.yml"
after '^# What' <<< '# more'; want director "a file pull_request_target starts"
# on <text>: the base with <text> as its whole `on`, then an ordinary edit.
on() {
    { printf 'name: CI\n\n# What the checks are for.\n%s\n\n' "$1"; sed -n '/^env:/,$p' "$T/keep"; } > "$T/base.yml"
    after '^# What' <<< '# more'
}
on 'on: release'; want director "a release trigger as the whole of on"
on "on: 'release'"; want director "  ... quoted"
on 'on: [pull_request, release]'; want director "  ... in a flow list"
on 'on:
  - pull_request
  - release'; want director "  ... in a block list"
on 'on:
  pull_request:
  create:'; want director "a create trigger, which a new tag fires"
on 'on: deployment'; want director "an event this doesn't know"
on 'on: push'; want director "a push with no branches, which a tag fires"
on 'on: [push, pull_request]'; want director "  ... in a flow list"
on 'on:
  push:
    paths: [src]'; want director "  ... with only paths"
on 'on:
  push:
    branches:
  pull_request:'; want director "  ... with branches left empty"
on 'x: y'; want director "a file with no on"
on 'on: pull_request'; want ordinary "a file only pull requests start"
on 'on: [pull_request, workflow_dispatch]'; want ordinary "  ... or a hand, in a flow list"
on 'on:
  - pull_request
  - merge_group'; want ordinary "  ... or a merge queue, in a block list"
on 'on:
  push:
    branches-ignore:
      - wip
  schedule:
    - cron: "0 0 * * *"
  workflow_call:'; want ordinary "a push held to branches, a schedule and a call"
cp "$T/keep" "$T/base.yml"
after '^# What' <<< '# more'
entry "$T/head.yml" .github/workflows/release.yml; want director "a release workflow, by its name"
entry "$T/head.yml" .github/workflows/npm-Publish.yml; want director "a publish workflow, by its name"

echo "== files that are never ordinary =="
entry "$T/head.yml" .github/CODEOWNERS; want director "CODEOWNERS"
entry "$T/head.yml" .github/actions/x/action.yml; want director "an action"
entry "$T/head.yml" .github/workflows/ci.yml added; want director "a new workflow file"
entry "$T/head.yml" .github/workflows/ci.yml removed; want director "a deleted workflow file"
entry "$T/head.yml" .github/workflows/ci.yml renamed '.[0].previous_filename = ".github/workflows/old.yml"'; want director "a renamed workflow file"
entry "$T/head.yml" old.yml renamed '.[0].previous_filename = ".github/workflows/ci.yml"'; want director "a workflow file moved away"
entry "$T/head.yml" .github/workflows/run.sh; want director "a file under workflows/ that isn't YAML"

echo "== what can't be read is never ordinary =="
entry "$T/head.yml" "" "" 'del(.[0].patch)'; want director "no patch in the list"
entry "$T/head.yml" "" "" '.[0].additions = 5'; want director "a patch that doesn't match its counts"
entry "$T/head.yml"; jq '.content = ""' "$T/contents" > "$T/c2" && mv "$T/c2" "$T/contents"; want director "a file with no content (over the API's size)"
entry "$T/head.yml"; jq -n --arg c "$(base64 < "$T/base.yml" | tr -d '\n')" '{type: "file", encoding: "base64", content: $c}' > "$T/contents"
want director "a patch that isn't the head's"
for l in 'x: "open' 'x: &a b' 'x: *a' 'x: {a: b' '? x' 'x: a
  continued' '- y' '"q": 1'; do
    { cat "$T/keep"; printf '%s\n' "$l"; } > "$T/base.yml"
    after '^# What' <<< '# more'; want director "a file with a line outside the forms read here [$(printf '%s' "$l" | tr '\n' ' ')]"
done
cp "$T/keep" "$T/base.yml"
after '^# What' <<< '# more'
jq '. + [{filename: "CODEOWNERS", status: "modified", additions: 1, deletions: 0, patch: "@@ -1 +1,2 @@\n a\n+b"}]' "$T/files.json" > "$T/f2" && mv "$T/f2" "$T/files.json"
want director "one ordinary file beside one that isn't"
after '^# What' <<< '# more'
jq '[{filename: "src/a", status: "removed", additions: 0, deletions: 9}] + .' "$T/files.json" > "$T/f2" && mv "$T/f2" "$T/files.json"
want ordinary "files the rule doesn't cover aren't judged"
echo '[{"filename":"src/a","status":"modified"}]' > "$T/files.json"; want none "no covered file"
after '^# What' <<< '# more'; touch "$T/contents.fail"
bash "$CLASS" --repo o/r --head "$HEAD" --files "$T/files.json" > "$T/out" 2>/dev/null; rc=$?
if [ "$rc" = 2 ] && [ ! -s "$T/out" ]; then ok "a contents read that fails: exit 2, no class"; else bad "a failed read" "rc=$rc $(cat "$T/out")"; fi
rm -f "$T/contents.fail"
bash "$CLASS" --repo o/r --head nope --files "$T/files.json" >/dev/null 2>&1; [ $? = 64 ] && ok "a malformed head is usage" || bad "a malformed head"

echo
echo "workflow-class: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
