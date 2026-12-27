#!/usr/bin/env bash
# check-tool-diagnostic-discards_test.sh -- Test harness for
# check-tool-diagnostic-discards.sh
#
# The case that matters most is the negative fixture: a site that discards a
# declared tool's diagnostics and is absent from the enumeration must fail the
# scan. That is the whole control -- `shirabe#279` was a site whose author
# decided at the call site that the fallback was not a masked failure, and was
# wrong. If an unenumerated discard can pass, nothing here does anything.
#
# The second class of case is the false positives the design named in advance:
# `koto` matching a directory name, and the unread-variable arm firing on a .md
# template whose consumer is an agent reading prose.
#
# The third is a tool held in a variable (shirabe#418): each traced
# assignment shape, a binding made in a sourced lib, and the name held as
# data rather than at command position, which must stay out.
#
# Usage: scripts/check-tool-diagnostic-discards_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CHECK="$SCRIPT_DIR/check-tool-diagnostic-discards.sh"

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo -e "${RED}FAIL${NC}: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

TMPS=()
cleanup() { for d in "${TMPS[@]:-}"; do [ -n "$d" ] && rm -rf "$d"; done; }
ktg_on_exit cleanup

WORK=$(mktemp -d) || exit 1; TMPS+=("$WORK")
TAB=$'\t'

# --- fixture builders -------------------------------------------------------

# new_fixture NAME -- a fixture repo root at $WORK/NAME holding skills/NAME/.
# Paths reported by the scan are relative to that root, so an enumeration
# record names `skills/NAME/<file>` exactly as it would in the real tree.
#
# The enumeration lives OUTSIDE the fixture root. Inside it, the scan would
# find the record block's own command text and charge the enumeration as a
# live site -- which is exactly why the real file lives in references/ and the
# real scan targets skills/.
FIXTURE=""
FNAME=""
ENUM=""
new_fixture() {
  FNAME="$1"
  FIXTURE="$WORK/$FNAME"
  ENUM="$WORK/$FNAME.enum.md"
  mkdir -p "$FIXTURE/skills/$FNAME"
  : > "$FIXTURE/skills/$FNAME/requires.tsv"
  : > "$ENUM"
}

# add_requires TOOL -- declare a tool in the fixture's requires.tsv.
add_requires() {
  printf '%s\t-\t-\talways\n' "$1" >> "$FIXTURE/skills/$FNAME/requires.tsv"
}

# add_file BASENAME LINE... -- a scanned file under skills/NAME/.
add_file() {
  local base="$1"; shift
  local dir
  dir="$(dirname "$FIXTURE/skills/$FNAME/$base")"
  mkdir -p "$dir"
  printf '%s\n' "$@" > "$FIXTURE/skills/$FNAME/$base"
}

# enum_open / enum_record / enum_close -- write the ```tsv record block.
enum_open() {
  {
    echo "# Fixture enumeration"
    echo
    echo '```tsv'
    echo "#schema${TAB}tool-diagnostic-discards/v1"
  } > "$ENUM"
}
enum_record() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$6" >> "$ENUM"
}
enum_raw() { printf '%s\n' "$1" >> "$ENUM"; }
enum_close() { echo '```' >> "$ENUM"; }

run_check() {
  bash "$CHECK" --enumeration "$ENUM" "$FIXTURE"
}

assert_accepts() {
  local label="$1" out rc
  out=$(run_check 2>&1); rc=$?
  if [ "$rc" -eq 0 ]; then
    pass "$label"
  else
    fail "$label -- expected exit 0, got $rc: $out"
  fi
}

assert_rejects() {
  local label="$1" needle="$2" out rc
  out=$(run_check 2>&1); rc=$?
  if [ "$rc" -eq 0 ]; then
    fail "$label -- expected exit 1, but the check passed"
  elif [ "$rc" -ne 1 ]; then
    fail "$label -- expected exit 1, got $rc: $out"
  else
    case "$out" in
      *"$needle"*) pass "$label" ;;
      *) fail "$label -- exited 1 but did not say '$needle'; got: $out" ;;
    esac
  fi
}

WHY="Failure is the expected outcome and the fallback does equivalent work."
CITE="shirabe#279"

# --- Case 1: the tree as it stands is green ---------------------------------
# The check is only useful if it holds against the repo it guards, and against
# the enumeration seeded for that repo.
out=$(bash "$CHECK" 2>&1); rc=$?
if [ "$rc" -eq 0 ]; then
  pass "current tree passes ($out)"
else
  fail "current tree should pass; got: $out"
fi

# --- Case 2 (NEGATIVE FIXTURE): a discard absent from the enumeration -------
# The control. Without this the file is decoration.
new_fixture unenumerated
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open; enum_close
assert_rejects "an unenumerated discarding site is rejected" "is not enumerated"

# --- Case 3: the same site, enumerated --------------------------------------
new_fixture enumerated
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open
enum_record 'skills/enumerated/probe.sh' 'gh issue view 5 2>/dev/null || true' 1 1 "$WHY" "$CITE"
enum_close
assert_accepts "the same site with a record is accepted"

# --- Case 4: a record matching nothing ---------------------------------------
# The other direction. Without it the list rots into a permanent allowlist.
new_fixture stale
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'echo nothing here'
enum_open
enum_record 'skills/stale/probe.sh' 'gh issue view 5 2>/dev/null || true' 1 1 "$WHY" "$CITE"
enum_close
assert_rejects "a stale record is rejected" "matches no live site"

# --- Case 5: the count field catches a third copy ---------------------------
new_fixture count-drift
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash' \
  '    git add a 2>/dev/null || true' \
  '    git add a 2>/dev/null || true' \
  '    git add a 2>/dev/null || true'
enum_open
enum_record 'skills/count-drift/probe.sh' 'git add a 2>/dev/null || true' 2 128 "$WHY" "$CITE"
enum_close
assert_rejects "a third byte-identical copy is rejected" "enumerated 2 time(s), found 3"

# --- Case 6: reindentation does not break the key ---------------------------
# The key is the trimmed line, so moving a site into a deeper block is not a
# re-adjudication.
new_fixture reindent
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash' 'if true; then' '        git add a 2>/dev/null || true' 'fi'
enum_open
enum_record 'skills/reindent/probe.sh' 'git add a 2>/dev/null || true' 1 128 "$WHY" "$CITE"
enum_close
assert_accepts "reindenting an enumerated site keeps the exemption"

# --- Case 7: editing the command revokes the exemption ----------------------
# Changing what the command does forces it back through review.
new_fixture edited
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash' 'git add -A 2>/dev/null || true'
enum_open
enum_record 'skills/edited/probe.sh' 'git add a 2>/dev/null || true' 1 128 "$WHY" "$CITE"
enum_close
assert_rejects "an edited command loses its exemption" "is not enumerated"

# --- Case 8: 'koto' in a directory name is not a koto call site -------------
# skills/work-on/koto-templates/work-on.md:441 is `go test ./... 2>/dev/null`.
# Charging it to `koto` because the directory is named koto-templates/ is the
# false positive the enumeration guarantees will recur, since the enumeration
# must itself cover koto-templates/.
new_fixture koto-dirname
add_requires koto
add_file 'koto-templates/work-on.md' 'Run the suite:' '        command: "[ ! -f go.mod ] || go test ./... 2>/dev/null"'
enum_open; enum_close
assert_accepts "'go test ./... 2>/dev/null' under koto-templates/ is not charged to koto"

# --- Case 9: a real koto call in the same directory IS charged --------------
# Case 8 must not be passing because the directory is skipped.
new_fixture koto-real
add_requires koto
add_file 'koto-templates/work-on.md' 'Read the key:' 'koto context get sess key 2>/dev/null || true'
enum_open; enum_close
assert_rejects "a real koto call under koto-templates/ is charged" "is not enumerated"

# --- Case 10: the fourth redirect shape ------------------------------------
# `>/dev/null 2>&1` is not in the acceptance criteria's three shapes, and it
# discards stderr just as completely. Six live sites use it.
new_fixture fourth-shape
add_requires jq
add_file 'probe.sh' '#!/usr/bin/env bash' 'if ! echo x | jq -e . >/dev/null 2>&1; then exit 1; fi'
enum_open; enum_close
assert_rejects "'>/dev/null 2>&1' is in scope" "is not enumerated"

# --- Case 11: the '&>/dev/null' and '2>&1 >/dev/null' shapes ----------------
new_fixture other-shapes
add_requires git
add_file 'a.sh' '#!/usr/bin/env bash' 'git status &>/dev/null || true'
add_file 'b.sh' '#!/usr/bin/env bash' 'git status 2>&1 >/dev/null || true'
enum_open
enum_record 'skills/other-shapes/a.sh' 'git status &>/dev/null || true' 1 128 "$WHY" "$CITE"
enum_close
assert_rejects "'2>&1 >/dev/null' is in scope too" "skills/other-shapes/b.sh"

# --- Case 12: a bare '>/dev/null' is not in scope ---------------------------
# Only stdout goes; the diagnostic still reaches the reader.
new_fixture stdout-only
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash' 'git status >/dev/null'
enum_open; enum_close
assert_accepts "a bare '>/dev/null' with stderr intact is not in scope"

# --- Case 13: the 'command -v' carve-out ------------------------------------
# Measured: zero bytes across both streams, exit 1, the declared tool never
# executed. Eight live sites, all of which already test the status.
new_fixture command-v
add_requires jq
add_requires shirabe
add_file 'probe.sh' '#!/usr/bin/env bash' \
  'if ! command -v jq &>/dev/null; then exit 1; fi' \
  'if command -v shirabe >/dev/null 2>&1; then echo yes; fi'
enum_open; enum_close
assert_accepts "'command -v <tool>' sites are carved out"

# --- Case 14: a probe-then-call line still counts ---------------------------
# The carve-out removes the `command -v <word>` text, not the whole line.
new_fixture command-v-plus
add_requires jq
add_file 'probe.sh' '#!/usr/bin/env bash' 'command -v jq >/dev/null && jq -r . f 2>/dev/null'
enum_open; enum_close
assert_rejects "a line that probes and then calls the tool still counts" "is not enumerated"

# --- Case 15: the unread-variable arm, in a .sh file ------------------------
new_fixture unread-sh
add_requires jq
add_file 'probe.sh' '#!/usr/bin/env bash' 'RESULT=$(jq -r .status f.json)' 'echo done'
enum_open; enum_close
assert_rejects "a capture nobody reads is a finding in a .sh file" "is not enumerated"

# --- Case 16: the same shape in a .md template is NOT a finding -------------
# skills/execute/koto-templates/execute.md assigns CASCADE_STATUS and never
# references it in shell, but the prose around it instructs the agent to submit
# it. The consumer is an agent reading prose, so the arm is *.sh only.
new_fixture unread-md
add_requires jq
add_file 'koto-templates/execute.md' \
  'Submit the cascade status koto reports:' \
  'CASCADE_STATUS=$(echo "$RESULT" | jq -r ".cascade_status")' \
  'Submit `CASCADE_STATUS` as the state result.'
enum_open; enum_close
assert_accepts "an unread capture in a .md template is not a finding"

# --- Case 16b: a backticked redirect is prose, not a call site --------------
# skills/execute/koto-templates/execute.md explains why the two koto calls
# above it may redirect: "appending `2>/dev/null` to a koto call is the routine
# operator response". The paragraph names the shape and names koto, and it runs
# nothing. The carve-out is narrow -- ONLY a span whose entire content is one
# of the four shapes -- so the two cases below must split.
new_fixture backticked-shape
add_requires koto
add_file 'koto-templates/execute.md' \
  'Both diagnostics go to stdout, not stderr. Appending `2>/dev/null` to a koto call is the routine operator response.'
enum_open; enum_close
assert_accepts "a backticked-only redirect in prose naming a tool is not a site"

new_fixture backticked-command
add_requires koto
add_file 'koto-templates/execute.md' \
  'Read the key with `koto context get sess key 2>/dev/null` before submitting.'
enum_open; enum_close
assert_rejects "a backtick span holding a whole command is still a site" "is not enumerated"

# The scan skips a line with no `>/dev/null` in it before anything else looks
# at it. These are the lines where that and the removal of a span could
# disagree: every other backticked shape, a redirect the removal itself joins
# together, one beside a span, and a last line that ends without a newline.
new_fixture backticked-others
add_requires koto
add_file 'koto-templates/execute.md' \
  'Never add `&>/dev/null` to a koto call.' \
  'Never add `2>&1 >/dev/null` to a koto call.' \
  'Never add `>/dev/null 2>&1` to a koto call.'
enum_open; enum_close
assert_accepts "the other three backticked shapes are not sites either"

new_fixture joined-redirect
add_requires koto
add_file 'koto-templates/execute.md' 'koto next run 2>/dev`2>/dev/null`/null'
enum_open; enum_close
assert_rejects "a redirect that removing a span joins together is a site" "is not enumerated"

new_fixture beside-a-span
add_requires koto
add_file 'koto-templates/execute.md' 'koto next run &>/dev/null # not `2>/dev/null`'
enum_open; enum_close
assert_rejects "a redirect beside a backticked one is a site" "is not enumerated"

new_fixture no-final-newline
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash'
printf 'git status 2>/dev/null' >> "$FIXTURE/skills/$FNAME/probe.sh"
enum_open; enum_close
assert_rejects "a site on a last line with no newline is found" "is not enumerated"

# --- Case 17: a capture that IS read is not a finding -----------------------
new_fixture read-var
add_requires jq
add_file 'probe.sh' '#!/usr/bin/env bash' 'RESULT=$(jq -r .status f.json)' 'echo "$RESULT"'
enum_open; enum_close
assert_accepts "a capture that is read is not a finding"

# --- Case 18: tool names come from the declarations -------------------------
# An undeclared tool is out of scope; declaring it brings the site in. A
# hardcoded list would freeze the scan's scope at the moment it was written.
new_fixture undeclared
add_requires git
add_file 'probe.sh' '#!/usr/bin/env bash' 'cargo build 2>/dev/null || true'
enum_open; enum_close
assert_accepts "a site for an undeclared tool is out of scope"

new_fixture now-declared
add_requires git
add_requires cargo
add_file 'probe.sh' '#!/usr/bin/env bash' 'cargo build 2>/dev/null || true'
enum_open; enum_close
assert_rejects "declaring the tool brings its site into scope" "is not enumerated"

# --- Case 19: test files are out of scope -----------------------------------
new_fixture test-files
add_requires gh
add_file 'probe_test.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
add_file 'evals/test-cli.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open; enum_close
assert_accepts "*_test.sh and evals/ are out of scope"

# --- Case 20: field six is mandatory and never '-' --------------------------
# A discard with no incident behind it is an unexamined discard.
new_fixture no-citation
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open
enum_record 'skills/no-citation/probe.sh' 'gh issue view 5 2>/dev/null || true' 1 1 "$WHY" '-'
enum_close
assert_rejects "a '-' citation is rejected" "citation field is empty or '-'"

# --- Case 21: the justification is mandatory too ----------------------------
new_fixture no-why
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open
enum_record 'skills/no-why/probe.sh' 'gh issue view 5 2>/dev/null || true' 1 1 '-' "$CITE"
enum_close
assert_rejects "a '-' justification is rejected" "justification field is empty"

# --- Case 22: a record with the wrong field count ---------------------------
new_fixture five-fields
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open
enum_raw "skills/five-fields/probe.sh${TAB}gh issue view 5 2>/dev/null || true${TAB}1${TAB}1${TAB}$WHY"
enum_close
assert_rejects "a five-field record is rejected" "expected 6"

# --- Case 23: a 'path:lineno' key is rejected -------------------------------
# Line numbers drift, and a stale key would go on silencing whichever site
# drifted into that number.
new_fixture lineno-key
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'gh issue view 5 2>/dev/null || true'
enum_open
enum_record 'skills/lineno-key/probe.sh:2' 'gh issue view 5 2>/dev/null || true' 1 1 "$WHY" "$CITE"
enum_close
assert_rejects "a path:lineno key is rejected" "carries a ':lineno' suffix"

# --- Case 24: a nonexistent path is a usage error ---------------------------
out=$(bash "$CHECK" "$WORK/does-not-exist" 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then
  pass "a nonexistent path exits 2 (usage), not 1 (finding)"
else
  fail "a nonexistent path should exit 2; got $rc: $out"
fi

# --- Case 25: an enumeration with no record block ---------------------------
new_fixture no-block
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'echo hi'
printf 'Just prose, no fence.\n' > "$ENUM"
out=$(run_check 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then
  pass "an enumeration with no \`\`\`tsv block exits 2"
else
  fail "missing record block should exit 2; got $rc: $out"
fi

# --- Case 26: two record blocks is ambiguous, not a guess -------------------
new_fixture two-blocks
add_requires gh
add_file 'probe.sh' '#!/usr/bin/env bash' 'echo hi'
enum_open; enum_close
enum_open2() { { echo '```tsv'; echo '```'; } >> "$ENUM"; }
enum_open2
out=$(run_check 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then
  pass "two \`\`\`tsv blocks exit 2 rather than guessing which is canonical"
else
  fail "two record blocks should exit 2; got $rc: $out"
fi

# --- Case 27 (NEGATIVE FIXTURE): a discard through a variable ---------------
# shirabe#418. A script that has to locate a tool resolves it first and calls
# it through a variable, and that call carries no literal name. The variable
# is charged to the tool its assignment resolves to.
new_fixture var-held
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' 'KOTO=${KOTO_BIN:-koto}' '"$KOTO" status "$id" 2>/dev/null || true'
enum_open; enum_close
assert_rejects "a discard through a variable holding a declared tool is charged" "is not enumerated"

new_fixture var-held-enumerated
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' 'KOTO=${KOTO_BIN:-koto}' '"$KOTO" status "$id" 2>/dev/null || true'
enum_open
enum_record 'skills/var-held-enumerated/probe.sh' '"$KOTO" status "$id" 2>/dev/null || true' 1 1 "$WHY" "shirabe#418"
enum_close
assert_accepts "the same variable-held site with a record is accepted"

# --- Case 28: the same call with its diagnostic kept -------------------------
new_fixture var-held-kept
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' 'KOTO=${KOTO_BIN:-koto}' \
  '"$KOTO" status "$id" 2>"$ERR" || cat "$ERR" >&2' \
  '"$KOTO" context add "$S" k --from-file f >/dev/null || exit 1'
enum_open; enum_close
assert_accepts "a variable-held call that keeps its diagnostic passes"

# --- Case 29: a variable holding a tool's name as data -----------------------
# Only command position counts. The name as an argument, a message, or the
# subject of a `command -v` probe runs nothing.
new_fixture var-as-data
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' 'KOTO=koto' \
  'echo "running $KOTO" 2>/dev/null' \
  'printf "%s\n" "$KOTO" >/dev/null 2>&1' \
  'grep -q "$KOTO" list.txt 2>/dev/null || true' \
  'if ! command -v "$KOTO" >/dev/null 2>&1; then exit 127; fi' \
  'MSG="koto failed"' \
  '"$MSG" 2>/dev/null || true'
enum_open; enum_close
assert_accepts "a variable holding a tool's name as data is not charged"

# --- Case 30: each traced assignment shape -----------------------------------
# One fixture per shape, each with a single unenumerated discard, so a shape
# the pass stops resolving shows up by name.
shape_case() {
  local label="$1" assign="$2" call="$3"
  new_fixture "shape-$label"
  add_requires koto
  add_file 'probe.sh' '#!/usr/bin/env bash' 'f() {' "  $assign" "  $call" '}'
  enum_open; enum_close
  assert_rejects "assignment shape '$assign' is traced" "is not enumerated"
}
shape_case plain       'K=koto'                           '"$K" status 2>/dev/null'
shape_case quoted      'K="koto"'                         '$K status 2>/dev/null'
shape_case command-v   'K=$(command -v koto)'             '"$K" status 2>/dev/null'
shape_case command-vq  'K="$(command -v koto)"'           '"${K}" status 2>/dev/null'
shape_case command-vr  'K=$(command -v koto 2>/dev/null)' '"$K" status 2>/dev/null'
shape_case which       'K=$(which koto)'                  '"$K" status 2>/dev/null'
shape_case backtick    'K=`command -v koto`'              '"$K" status 2>/dev/null'
shape_case default     'K="${KOTO_BIN:-koto}"'            'x=$("$K" status 2>/dev/null)'
shape_case default-eq  'K=${KOTO_BIN:=koto}'              'true && "$K" status 2>/dev/null'
shape_case default-cv  'K=${KOTO_BIN:-$(command -v koto)}' '"$K" status 2>/dev/null'
shape_case path        'K=/opt/koto/bin/koto'             '"$K" status &>/dev/null'
shape_case path-var    'K="$HOME/.local/bin/koto"'        'if "$K" status 2>/dev/null; then :; fi'
shape_case local       'local K=koto'                     '"$K" status 2>/dev/null'
shape_case readonly    'readonly K=koto'                  '"$K" status 2>/dev/null'
shape_case export      'export K=koto'                    '"$K" status 2>/dev/null'
shape_case declare     'declare -r K=koto'                '"$K" status 2>/dev/null'

# The override variable in `${OTHER:-tool}` holds the same tool.
shape_case override    'K=${KOTO_BIN:-koto}'              '"$KOTO_BIN" status 2>/dev/null'

# A one-line case arm runs its command right after the pattern. The literal
# `a) koto status 2>/dev/null ;;` is charged, so the held form must be too.
shape_case case-arm    'K=koto'                           'a|b) "$K" status 2>/dev/null ;;'
shape_case case-star   'K=koto'                           '*) $K status 2>/dev/null ;;'
shape_case case-inline 'K=koto'                           'case "$x" in a) "$K" status 2>/dev/null ;; esac'
shape_case case-after  'K=koto'                           'case "$x" in a) : ;; b) "$K" status 2>/dev/null ;; esac'
shape_case case-fall   'K=koto'                           'case "$x" in a) : ;& b) "$K" status 2>/dev/null ;;& esac'

new_fixture case-arm-data
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' 'K=koto' 'case "$1" in' \
  '  a) echo "$K" 2>/dev/null ;;' \
  '  b) [ -x "$K" ] 2>/dev/null ;;' 'esac' \
  'case "$1" in a) echo "$K" 2>/dev/null ;; b) printf %s "$K" 2>/dev/null ;; esac'
enum_open; enum_close
assert_accepts "a case arm using the variable as data is not charged"

# --- Case 31: a value that only contains a tool's name is not a binding -----
# `koto-open.sh` is not `koto`, and a path whose last segment is something else
# is not a call of the tool its directory is named after.
new_fixture not-a-binding
add_requires koto
add_file 'probe.sh' '#!/usr/bin/env bash' \
  'KOTO_OPEN="$HERE/../scripts/koto-open.sh"' \
  'bash "$KOTO_OPEN" --alloc-dir 2>/dev/null || true' \
  'D=/opt/koto/bin' \
  '"$D" status 2>/dev/null || true' \
  'M="koto status"' \
  '$M 2>/dev/null || true' \
  'CACHE=/var/cache/koto' \
  '"$CACHE"/run.sh 2>/dev/null || true' \
  '${CACHE}/run.sh 2>/dev/null || true'
enum_open; enum_close
assert_accepts "a value merely containing a tool's name is not a binding"

# --- Case 32: the unread-capture arm sees a variable-held tool too ----------
new_fixture var-unread
add_requires jq
add_file 'probe.sh' '#!/usr/bin/env bash' 'JQ=$(command -v jq)' 'OUT=$("$JQ" -r .x f.json)' 'echo done'
enum_open; enum_close
assert_rejects "a variable-held capture nobody reads is a finding" "is not enumerated"

# --- Case 33: a binding in a sourced lib -------------------------------------
# The coordinate scripts set KOTO in a shared lib and call it from the script
# that sources it.
new_fixture sourced
add_requires koto
add_file 'lib.sh' 'KOTO=${KOTO_BIN:-koto}' 'helper() { local K2=koto; "$K2" version; }'
add_file 'main.sh' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' \
  '. "$HERE/lib.sh"' '"$KOTO" session dir "$S" 2>/dev/null || exit 2'
enum_open; enum_close
assert_rejects "a binding made in a sourced lib is charged in the sourcing file" "skills/sourced/main.sh"

# The lib's `local` binding belongs to its function, not to the caller.
new_fixture sourced-local
add_requires koto
add_file 'lib.sh' 'helper() { local K2=koto; "$K2" version; }'
add_file 'main.sh' '#!/usr/bin/env bash' '. "${HERE}/lib.sh"' '"$K2" version 2>/dev/null || exit 2'
enum_open; enum_close
assert_accepts "a sourced lib's local binding does not reach the caller"

# Two levels, the way board-record.sh reaches state-common.sh through
# board-lib.sh, with the source paths spelled the other supported ways.
new_fixture sourced-chain
add_requires koto
add_file 'common.sh' 'export KOTO=koto'
add_file 'mid.sh' 'source "$(dirname "${BASH_SOURCE[0]}")/common.sh"'
add_file 'sub/main.sh' '#!/usr/bin/env bash' '. "$(dirname "$0")/../mid.sh"' \
  'st=$("$KOTO" status "$id" 2>/dev/null) || continue'
enum_open; enum_close
assert_rejects "a binding two sourced levels down is charged" "skills/sourced-chain/sub/main.sh"

# The other supported spellings of the source path, unquoted and with the
# failure handling the coordinate scripts put after it.
source_case() {
  local label="$1" line="$2"
  new_fixture "src-$label"
  add_requires koto
  add_file 'lib.sh' 'KOTO=koto'
  add_file 'main.sh' '#!/usr/bin/env bash' "$line" '"$KOTO" status 2>/dev/null || true'
  enum_open; enum_close
  assert_rejects "source spelling '$line' is followed" "skills/src-$label/main.sh"
}
source_case braced     '. ${HERE}/lib.sh'
source_case dirname    'source $(dirname "$0")/lib.sh'
source_case dirnameq   '. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" || exit 2'
source_case handled    '. "$HERE/lib.sh" || { echo "cannot source" >&2; exit 2; }'
source_case literal    '. lib.sh'

# A prefix that is not one plain name is computed at run time and not read.
new_fixture src-computed
add_requires koto
add_file 'lib.sh' 'KOTO=koto'
add_file 'main.sh' '#!/usr/bin/env bash' '. "$HERE$SUB/lib.sh"' '"$KOTO" status 2>/dev/null || true'
enum_open; enum_close
assert_accepts "a source path under a computed prefix is not followed"

# A lib nobody sources lends its bindings to nobody.
new_fixture unsourced
add_requires koto
add_file 'lib.sh' 'KOTO=koto'
add_file 'main.sh' '#!/usr/bin/env bash' '"$KOTO" status 2>/dev/null || true'
enum_open; enum_close
assert_accepts "a binding in a file that is not sourced does not reach another file"

# A cycle of sources terminates.
new_fixture sourced-cycle
add_requires koto
add_file 'a.sh' '. "$HERE/b.sh"' 'KA=koto'
add_file 'b.sh' '. "$HERE/a.sh"' '"$KA" status 2>/dev/null || true'
enum_open; enum_close
assert_rejects "a source cycle terminates and still charges the binding" "skills/sourced-cycle/b.sh"

# A work directory that can't be made (shirabe#926). Unchecked, WORK was empty
# and every work file went to the filesystem root; the check then reported
# what it couldn't read back. It's a usage error now, raised before any
# write. The check runs from a throwaway directory with a mktemp that always
# fails first on PATH.
mkdir -p "$WORK/mkt-bin" "$WORK/mkt-cwd"
printf '#!/bin/sh\nexit 1\n' > "$WORK/mkt-bin/mktemp"
chmod +x "$WORK/mkt-bin/mktemp"
out=$(cd "$WORK/mkt-cwd" && PATH="$WORK/mkt-bin:$PATH" bash "$CHECK" --enumeration "$ENUM" "$FIXTURE" 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then pass "a failed mktemp is a usage error (2)"; else fail "a failed mktemp exited $rc, expected 2: $out"; fi
case "$out" in
  *"cannot make a temporary directory"*) pass "  ... that says so" ;;
  *) fail "  ... that says so: $out" ;;
esac
if [ -z "$(ls -A "$WORK/mkt-cwd")" ]; then pass "  ... and writes nothing where it ran"; else fail "  ... and writes nothing where it ran: $(ls -A "$WORK/mkt-cwd")"; fi

# A work directory that disappears mid-run (shirabe#2222). Unchecked, every
# write into it and every read back failed with "No such file or directory",
# the join came back empty, the error count stayed 0, and the check printed
# OK with empty counts and exited 0. The seam is the PATH stub above: a mktemp
# that hands out a known directory, and a find that removes that directory
# before running the real find. The check calls find only after it has set up
# its work files, so the directory is gone while the run is under way. The
# fixture holds an unenumerated site, so a run that finished would exit 1.
REAL_FIND=$(command -v find)
VANISH="$WORK/vanish-scratch"
mkdir -p "$WORK/vanish-bin"
printf '#!/bin/sh\nmkdir -p "%s" || exit 1\necho "%s"\n' "$VANISH" "$VANISH" > "$WORK/vanish-bin/mktemp"
printf '#!/bin/sh\nrm -rf "%s"\nexec "%s" "$@"\n' "$VANISH" "$REAL_FIND" > "$WORK/vanish-bin/find"
chmod +x "$WORK/vanish-bin/mktemp" "$WORK/vanish-bin/find"
new_fixture vanished-scratch
add_requires koto
add_file 'run.sh' 'koto status 2>/dev/null || true'
enum_open; enum_close
out=$(PATH="$WORK/vanish-bin:$PATH" bash "$CHECK" --enumeration "$ENUM" "$FIXTURE" 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then pass "a work directory lost mid-run is an environment error (2)"; else fail "a work directory lost mid-run exited $rc, expected 2: $out"; fi
case "$out" in
  *"temporary directory $VANISH is gone or unreadable"*) pass "  ... that names the cause" ;;
  *) fail "  ... that names the cause: $out" ;;
esac
case "$out" in
  *"check-tool-diagnostic-discards: OK"*) fail "  ... and never prints OK: $out" ;;
  *) pass "  ... and never prints OK" ;;
esac

# --- Case 34: a narrowed run reads the repository's declarations ------------
# shirabe#2221. A narrowed run over one skill read only the requires.tsv under
# its target, so a discard of a tool another skill declares went unreported
# there and was reported by the whole-repository run. The fixture is a
# repository of its own: a copy of the checker sits in its scripts/, so the
# copy's REPO_ROOT is the fixture root and the case controls every
# declaration. The enumeration stays outside the fixture, as for every case.
INREPO="$WORK/inrepo"
INCHECK="$INREPO/scripts/check-tool-diagnostic-discards.sh"
NEEDLE="discards a declared tool's diagnostics and is not enumerated"
mkdir -p "$INREPO/scripts" "$INREPO/skills/coordinate" "$INREPO/skills/decision/scripts"
cp "$CHECK" "$INCHECK"
printf 'pkill\t-\t-\talways\n' > "$INREPO/skills/coordinate/requires.tsv"
printf 'jq\t-\t-\talways\n' > "$INREPO/skills/decision/requires.tsv"
printf '%s\n' 'pkill -P "$w" 2>/dev/null' > "$INREPO/skills/decision/scripts/reap.sh"
ENUM="$WORK/inrepo.enum.md"
enum_open; enum_close

# The issue's reproduction: no flag, one skill, the tool declared only by
# another skill.
label="A narrowed run over one skill reports a discard of a tool declared only by another skill"
out=$(bash "$INCHECK" --enumeration "$ENUM" "$INREPO/skills/decision" 2>&1); rc=$?
case "$rc:$out" in
  1:*"$NEEDLE"*) pass "$label" ;;
  *) fail "$label -- expected exit 1 saying '$NEEDLE', got $rc: $out" ;;
esac

# The inside-the-repository test compares physical paths, so a target reached
# through a symlink to the repository is still inside it.
ln -s "$INREPO" "$WORK/inrepo-link"
out=$(bash "$INCHECK" --enumeration "$ENUM" "$WORK/inrepo-link/skills/decision" 2>&1); rc=$?
case "$rc:$out" in
  1:*"$NEEDLE"*) pass "  ... and through a symlink to the repository" ;;
  *) fail "  ... and through a symlink to the repository -- expected exit 1 saying '$NEEDLE', got $rc: $out" ;;
esac

# Mixed targets, one inside the repository and one outside, keep the
# targets' own declarations: pkill is declared by neither.
mkdir -p "$WORK/outside/skills/outside"
printf 'jq\t-\t-\talways\n' > "$WORK/outside/skills/outside/requires.tsv"
out=$(bash "$INCHECK" --enumeration "$ENUM" "$INREPO/skills/decision" "$WORK/outside" 2>&1); rc=$?
case "$rc:$out" in
  0:*"check-tool-diagnostic-discards: OK"*) pass "  ... but mixed targets read the targets' own declarations" ;;
  *) fail "  ... but mixed targets read the targets' own declarations -- expected exit 0, got $rc: $out" ;;
esac

# --declarations still overrides the default.
out=$(bash "$INCHECK" --enumeration "$ENUM" --declarations "$INREPO/skills/decision" "$INREPO/skills/decision" 2>&1); rc=$?
case "$rc:$out" in
  0:*"check-tool-diagnostic-discards: OK"*) pass "  ... and --declarations still overrides it" ;;
  *) fail "  ... and --declarations still overrides it -- expected exit 0, got $rc: $out" ;;
esac

echo
echo "check-tool-diagnostic-discards_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
