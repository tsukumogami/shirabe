# Tool Diagnostic Discards

The committed enumeration of every call site that discards a declared tool's
diagnostic output, and the policy that governs adding one. Normative prose, like
[`wip-hygiene.md`](wip-hygiene.md) and
[`tool-declaration-policy.md`](tool-declaration-policy.md): no skill loads this
file, and it is reviewed as part of a PR. `scripts/check-tool-diagnostic-discards.sh`
reads the record block below and fails a PR in either direction -- a discarding
site missing from the list, or a listed record matching nothing.

## The rule

No verification performed by the load-time check, and no call site for a tool
named in any `skills/<name>/requires.tsv`, may discard that tool's diagnostic
output or ignore its exit status. Discarding covers redirection to `/dev/null`
in any spelling, capture into a variable that is never read, and any other route
by which the text reaches nobody.

A site MAY discard where failure is an expected outcome it handles, and is then
recorded here, naming the site and the exit status the fallback is entered on.
A site that discards and is absent from this file fails the scan.

**No judgment about whether a discard was reasonable is made at scan time.**
That judgment moved into this file, which is the entire point. `shirabe#279` was
silent because its call site redirected stderr to `/dev/null` and did not check
the exit status; "the fallback is not a masked failure" was the exact judgment
whoever wrote that site made at the call site, and got wrong. The control is not
that the scan is clever. The control is that the judgment is written down where
a named reviewer reads it.

## Commit convention

A new entry MAY land in the same PR as the code it exempts -- splitting them
would mean landing code that fails CI and fixing it afterward. The entry MUST be
its own commit in that PR, so it is reviewable as a decision rather than buried
in a diff about something else.

**No adjudicator is named, and that is a known gap.** "It costs a reviewed
edit" is a claim about a process, and a process with no owner is not a control:
today an addition needs whoever happened to be on the PR, not a reviewer who
owns this decision. A `CODEOWNERS` entry is the obvious mechanism and was
deliberately not added here, because this repository has no `CODEOWNERS` file
and introducing the first one changes review mechanics repository-wide — that
is a maintainer's decision, not a side effect of shipping a check. It also only
binds if branch protection sets `require_code_owner_reviews`; without that the
file is inert, which is the same silent-no-op this document exists to prevent.

Until an owner is named, the enumeration is enforced mechanically (an
unenumerated discard fails CI) and adjudicated socially (the same-PR,
own-commit rule above keeps the decision visible in review). The mechanical
half holds on its own. The social half is discipline, and should be read as
discipline rather than as a gate.

## Record format

The canonical records live in the single ```` ```tsv ```` fenced block below.
Tab-separated, six fields, one record per line. Lines beginning with `#` are
comments. The block is the only ```` ```tsv ```` fence in the file; the scan
rejects the file if there is more than one.

| # | Field | Meaning |
|---|---|---|
| 1 | `path` | Repo-relative path to the file holding the site. Never carries a `:lineno` suffix. |
| 2 | `command` | The source line, whitespace-trimmed, byte-for-byte otherwise. |
| 3 | `count` | How many byte-identical trimmed copies of that line the file holds. |
| 4 | `exit-status` | The status the fallback is entered on. Comma-separated when a site has more than one expected failure status. |
| 5 | `justification` | One sentence saying why this site may discard its diagnostic. Mandatory. |
| 6 | `citation` | The reviewed record that admitted the entry. Mandatory, and never `-`. |

Field six is never `-` because a discard with no incident behind it is an
unexamined discard. For the seed batch the citation is
`PLAN-skill-preflight-checks.md#issue-17`, the reviewed decision that adjudicated
all 23 at once; the entries carrying `shirabe#279` are the ones whose discard
class is the incident's own, listed under "Flagged for remediation" below. A new
entry cites the issue that motivated it, not the seed citation.

Free text in field five is not a contradiction of the argument that kept a
justification field out of `requires.tsv`. This file is on the review path -- CI
joins on fields one through three and a human reads five and six -- and it is
never read at skill load, never rendered into model context, and never a source
of truth for behaviour. Its whole job is to make a human judgment reviewable,
which is what free text is for.

### The join key

The key is `path` plus the **trimmed source line**, plus the occurrence count.
Never `path:lineno`.

Line numbers drift whenever anything above a site is edited, so a `path:lineno`
key would break the build on unrelated changes and, worse, a stale key would go
on silencing whichever site had drifted into that line number. Keying on the
trimmed line tolerates reindentation but breaks on an edit to the command itself,
which is correct: changing what the command does should force the exemption back
through review. The count field catches a third byte-identical copy appearing
where two were adjudicated.

## What the scan considers in scope

Four redirect shapes:

```text
2>/dev/null
&>/dev/null
2>&1 >/dev/null
>/dev/null 2>&1
```

The fourth is in scope because the rule's own text forbids redirection to
`/dev/null` in any spelling, and `>/dev/null 2>&1` discards stderr just as
completely as the other three. It matches six more real sites. A bare
`>/dev/null` with no stderr clause is **not** in scope: only stdout is discarded
and the diagnostic still reaches the reader.

Plus a second arm: a `VAR=$(...)` capture of a declared tool's output where
`$VAR` is never read anywhere in the file. That arm runs against `*.sh` only.
In `.md` templates it false-positives on the first file it touches --
`skills/execute/koto-templates/execute.md` assigns `CASCADE_STATUS` and never
references it in shell, but the surrounding prose instructs the agent to submit
it, so the consumer is an agent reading prose rather than a shell reading a
variable.

Tool names come from the declarations rather than a hardcoded list, so the
scan's scope grows with them. Today: `gh`, `git`, `jq`, `koto`, `python3`,
`shirabe`.

Test files are out of scope: `*_test.sh` and anything under an `evals/`
directory.

The declared-tool test never sees a `path:lineno:` prefix. Where a `grep -n`
pipeline would have to strip it, the scan reads each file directly and tests
the source line alone, which is the same guarantee obtained by construction.

Either way the guarantee is required, not cosmetic:
`skills/work-on/koto-templates/work-on.md`'s `go test ./... 2>/dev/null` is
charged to `koto` the moment the prefix is in the text, because `koto` appears
in the directory name `skills/work-on/koto-templates/`. Since the enumeration
must itself cover `koto-templates/`, that false-positive class is guaranteed to
recur, and the test suite asserts that exact line is not charged to `koto`
while a real `koto` call in the same directory still is.

### Tools held in a variable

A script that has to locate a tool usually resolves it first and calls it
through a variable: `KOTO=${KOTO_BIN:-koto}`, then
`"$KOTO" status "$id" 2>/dev/null`. That call has no literal name for the tool
test to find, so the scan reads each file's assignments (never running them)
and charges a variable to the declared tool its value resolves to. Both arms
see it.

Traced, on a line whose first word is the assignment, with an optional
`export`, `readonly`, `local`, `declare` or `typeset` and optional quotes around
the value:

```text
VAR=tool                      VAR=$(command -v tool)
VAR=${OTHER:-tool}            VAR=${OTHER:-$(command -v tool)}
VAR=/any/path/tool            VAR="$DIR/tool"
```

`$(which tool)`, the backtick spellings and a probe with its own `2>/dev/null`
count like `$(command -v tool)`. The `:=`, `-` and `=` expansions count like
`:-`, and `OTHER` is charged along with `VAR`, since it's the override for the
same tool. A value that only
contains the name, such as `koto-open.sh` or `"koto failed"`, isn't a binding.

A file also takes the bindings of each file it sources with `.` or `source`,
recursively. That's how `board-record.sh` gets `KOTO` from `state-common.sh`
through `board-lib.sh`. The path has to be literal, or start with one `$NAME/`,
`${NAME}/`, `$(dirname "$0")/` or `$(dirname "${BASH_SOURCE[0]}")/`, which is
read as the sourcing file's directory, quoted or not. The path ends at the
first operator after it, so `. "$HERE/lib.sh" || exit 2` is followed. A sourced
file's `local` bindings stay inside its functions. A sourced file outside the
scanned tree, a lib under `scripts/` for instance, lends its bindings all the
same. It is read for them, never reported as a site.

A variable is charged only at command position: `$VAR`, `"$VAR"`, `${VAR}` or
`"${VAR}"` at the start of the line, after a case arm's pattern that starts
the line or follows `in`, `;;`, `;&` or `;;&`
(`case "$x" in a|b) "$VAR" ...`), or after `;`, `&`, `|`, `(`, `{`, `!`, a
backtick, or one of `then`, `do`, `else`, `elif`, `if`, `while`, `until`,
`exec`, `command` and `time`. A variable holding the name as data isn't
charged: an argument, a message, or a directory with a path after it
(`"$CACHE"/run.sh`).
`command -v "$VAR"` falls under the carve-out below.

These aren't traced:

- a copy (`A=$B`), an array element, indirect expansion, `eval`, or a nested
  default
- an assignment that isn't the line's first word, such as
  `[ -n "$X" ] || K=koto` or `local a K=koto`
- a variable set only by a caller or the environment
- a call behind an env prefix (`FOO=1 "$VAR" ...`) or a runner such as
  `timeout`, `xargs`, `env`, `nohup` or `sudo`
- a tool wrapped in a shell function
- a case arm whose pattern is quoted or expands a variable
- a source path spelled any other way

When the scan landed, no discard in `skills/` called a declared tool through
any of these. A probe that charged every variable at command position
on a discard line found only sites the trace already covers. A site that needs
one of these shapes is enumerated by hand, with a comment line in the record
block naming the shape. Any traced assignment charges its variable, even when
another assignment in the same file gives it a different value. Command
position is judged without tracking quotes, so a separator inside a string
(`echo "a; $K"`) can charge a name held as data. That errs toward a finding,
which a record or a rewrite settles, never toward a miss.

Like a literal call, a variable-held call is judged on the line holding the
redirect. A command continued with `\` whose redirect sits on a later line
than the tool isn't seen, whether the tool is named or held.

The trace applies wherever the scan runs, and by default that's `skills/`.
Scripts under `scripts/`, such as `scripts/assert-koto-floor.sh`, are outside
the default scan for literal and held calls alike. Pointing the scan at them
brings their variable-held calls in too.

### The `command -v` carve-out

`command -v <tool>` is carved out, measured rather than assumed:

```text
$ out=$(command -v definitely-not-a-real-tool 2>&1); echo "${#out} $?"
0 1
```

Zero bytes across both streams, exit 1. There is no diagnostic to discard, and
the declared tool is never executed -- `command -v` is a shell builtin doing a
PATH lookup. Every such site in the corpus already tests the exit status.

Folding the eight of them in would add entries whose "exit status the fallback is
entered on" is a property of the shell rather than of the tool, diluting a list
whose only value is that a reader can scan it for genuine risk.

The carve-out is applied by removing `command -v <word>` from a line before the
declared-tool test, not by dropping the whole line. A line that probes with
`command -v` and then calls the tool for real still counts.

## The seed arithmetic

Reproduced against the tree as it stands, not carried over from the design:

| Step | Count |
|---|---|
| Raw hits for the four shapes under `skills/` | 181 |
| ... excluding test files (`*_test.sh`, `evals/`) | 43 |
| ... naming a declared tool, after stripping `path:lineno:` | 31 |
| ... of which the three shapes the acceptance criteria name | 25 |
| ... after the `command -v` carve-out (8 sites) | **23** |
| Distinct records after the trimmed-line join key | **21** |

The design predicted 33 / 25 / 23 for the three middle rows and 22 records. The
first two differ by exactly the two `koto context get` sites in
`skills/execute/koto-templates/execute.md` that were remediated before this file
was written: they now redirect stderr to `$SETTLED_ERR` and check `$?`, so they
fall outside every in-scope shape by construction. 33 - 2 = 31 and 25 - 2 = 23,
so the entry count lands where the design put it.

The record count does not: the design expected one pair of byte-identical lines
and there are two, both in `skills/work-on/scripts/run-cascade.sh` -- the
`finding_count` capture at two call sites and `git add "$target" 2>/dev/null || true`
in the `transition_prd` and `transition_brief` arms. 23 entries in 21 records,
not 22. Recorded here rather than reconciled, because the count field carries
the difference and the scan checks it.

The seed is a seed and the tree moved under it. The scan reports its own
current numbers on every clean run -- **26 sites in 24 records** as this is
written -- and that line, not the table above, is the figure to trust. The
three-site delta is the whole of it: `shirabe validate` absorbed the
upstream-status rule and `skills/plan/scripts/validate-plan.sh` went with its
two records; `skills/execute/koto-templates/execute.md` gained the
`koto context add` write and its verifying read; `skills/plan/scripts/plan-to-tasks.sh`
gained the repo-root probe and the outline-envelope parse; and
`skills/scope/scripts/check-citations.sh` arrived with a work-tree predicate.
The paragraph in `execute.md` that *explains* those two koto redirects is not
among them: it names the shape inside backticks and runs nothing, which the
redirect arm's inline-code carve-out is there to tell apart.

## Flagged for remediation

Five entries are enumerated so the tree is green today, and are flagged as
discards that should be fixed rather than kept. (A sixth, `execute.md`'s
`git push -u origin impl/<slug> 2>/dev/null || true`, is fixed: the push now
goes through `skills/execute/scripts/push-and-record.sh`, which reports a failed
push with its own exit code and records nothing.) Each carries `shirabe#279` in
field six because each is that incident's own class: a failure that is silenced
and then reported as success.

`shirabe#279` is **closed** — it was fixed at its own call site. The citation
names the canonical example of the class, not open work. A reader chasing an
entry here should read #279 for what the failure looks like and then fix the
site named in field one, which is still live.

- **`skills/work-on/scripts/run-cascade.sh`, the three `git add` sites.** All
  three append to `STAGED_FILES` and record the step as `"ok"` unconditionally.
  A `git add` that fails leaves the file unstaged while the cascade reports it
  staged and goes on to commit, so the artifact silently does not land. The
  `|| true` is doing nothing for the caller that checking the status would not
  do better.
- **`skills/plan/scripts/create-issues-batch.sh`, the milestone lookup.** A
  `gh api` failure (auth, rate limit, network) yields an empty
  `existing_milestone`, and the very next branch creates a milestone that may
  already exist. The fallback is not equivalent work.
- **`skills/plan/scripts/create-issues-batch.sh`, the Pass 3 body fetch.** A
  failed fetch yields an empty `current_body`, `check_placeholders ""` passes,
  and the placeholder-validation pass reports clean on an issue it never read.

## Records

```tsv
#schema	tool-diagnostic-discards/v1
#path	command	count	exit-status	justification	citation
skills/execute/koto-templates/execute.md	git checkout impl/{{PLAN_SLUG}} 2>/dev/null || git checkout -b impl/{{PLAN_SLUG}}	1	1	Branch-existence probe: exit 1 means the shared branch does not exist yet and the -b fallback creates it, reaching the same end state. Re-adjudicated unchanged when the shell-derived slug became the declared {{PLAN_SLUG}}.	DESIGN-koto-default-action-adoption.md#c5
skills/coordinate/scripts/board-lib.sh	"$KOTO" context exists "$child" review_round.json </dev/null >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate: exit 1 is the worker that recorded no round there, which falls through to the round its report carried; rc is captured and any other status returns 2 with its own error naming koto's status, so the tick reads again.	shirabe#1114
skills/coordinate/scripts/state-common.sh	ARRIVAL_UNIT=$(printf '%s' "$ev" | jq -r '.fields.unit // "" | tostring') || lib_die2 "the wait evidence is not JSON"	1	2,5	Nothing is discarded: jq's stderr is not redirected, and a failure exits 2 through lib_die2 naming the unparseable wait evidence. ARRIVAL_UNIT is lib_unreported_arrival's output, read by board-record.sh, which sources this file, and a read in a sourcing file is outside what the unread-variable arm traces.	shirabe#1519
skills/coordinate/scripts/state-common.sh	ARRIVAL_EVENT=$(printf '%s' "$ev" | jq -r '.fields.event // "" | tostring') || lib_die2 "the wait evidence is not JSON"	1	2,5	Nothing is discarded: jq's stderr is not redirected, and a failure exits 2 through lib_die2 naming the unparseable wait evidence. ARRIVAL_EVENT is lib_unreported_arrival's output, read by board-record.sh, which sources this file, and a read in a sourcing file is outside what the unread-variable arm traces.	shirabe#2770
skills/execute/scripts/record-settled-branch.sh	DEFAULT=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)	1	1	resolving the default branch is a probe whose failure is the ordinary case: refs/remotes/origin/HEAD is absent in a clone that never fetched it. The empty result is handled by ${DEFAULT:-main} and by main and master being named literally in the same case statement, so a failed resolution cannot leave the default-branch refusal satisfied by every branch.	DESIGN-koto-default-action-adoption.md#c2
skills/work-on/scripts/run-cascade.sh	finding_count=$(jq -r '.findings | length' <<< "$output" 2>/dev/null) || finding_count=""	2	5	The captured output is not guaranteed to be JSON; a parse failure sets the empty sentinel the very next conditional tests for.	PLAN-skill-preflight-checks.md#issue-17
skills/work-on/scripts/run-cascade.sh	REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {	1	128	Handled: the block emits a structured cascade_status=skipped error naming "not a git repository" and exits 1.	PLAN-skill-preflight-checks.md#issue-17
skills/work-on/scripts/run-cascade.sh	git add "$new_path" 2>/dev/null || git add "$target" 2>/dev/null || true	1	128	Post-move and pre-move paths are both tried because only one exists, but the trailing guard also swallows the case where neither stages.	shirabe#279
skills/work-on/scripts/run-cascade.sh	git add "$target" 2>/dev/null || true	2	128	Staging a path finalize-chain just reported, where a failure is silenced and the step is still recorded ok.	shirabe#279
skills/work-on/scripts/run-cascade.sh	errmsg=$(echo "$FINALIZE_ERR" | jq -r '.error // empty' 2>/dev/null) || errmsg=""	1	5	The captured stderr may not be JSON; the empty sentinel routes to the head -1 fallback that prints the raw text instead.	PLAN-skill-preflight-checks.md#issue-17
skills/work-on/scripts/result-fields.sh	if ! "$KOTO" context exists "$SESSION" "$1" >/dev/null 2>&1; then	1	1	Key-existence predicate: exit status IS the result (an unset result field reads as empty), and the context get that follows keeps koto's stderr, so a store that can't be read still reports itself there and exits 2.	shirabe#2677
skills/plan/scripts/build-dependency-graph.sh	if ! echo "$input" | jq -e 'type == "array"' >/dev/null 2>&1; then	1	1,5	Used as a predicate over untrusted stdin; the branch emits its own json_error naming the expected shape.	PLAN-skill-preflight-checks.md#issue-17
skills/deliver/scripts/deliver-open.sh	if LISTING=$("$KOTO" session list </dev/null 2>/dev/null); then	1	1,2	The listing only decides whether the probe can be skipped, and any failure leaves LISTED=unknown so the probe and the open run exactly as they did before the listing existed, each reporting koto's own refusals.	shirabe#1278
skills/deliver/scripts/deliver-open.sh	err=$("$KOTO" session cleanup "$SESSION" </dev/null 2>&1 >/dev/null)	1	0	Only stdout is discarded: stderr is captured and printed back in full on any failure, and after a successful cleanup only koto's retention warning about a session this invocation's own probe made is dropped, because it would name a seconds-old session as if a kept one had been lost.	shirabe#1278
skills/plan/scripts/plan-to-tasks.sh	root=$(git rev-parse --show-toplevel 2>/dev/null) || root=""	1	128	Repo-root probe inside resolve_shirabe_bin: outside a repo there is no target/ to look in, the empty sentinel skips both probes, and the caller's die_input names every way to supply the binary.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/plan-to-tasks.sh	schema=$(printf '%s' "$envelope" | jq -r '.schema // empty' 2>/dev/null) || schema=""	1	5	The envelope is not guaranteed to be JSON; the empty sentinel fails the very next schema comparison, which reports the version skew by name.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/create-issues-batch.sh	repo=$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null)	1	1	Handled: the next conditional tests for an empty result, logs a named error and exits 1.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/create-issues-batch.sh	2>/dev/null | jq -r --arg title "$MILESTONE" '.[] | select(.title == $title) | .number' 2>/dev/null || true)	1	1,5	Milestone-existence probe, but an API failure is indistinguishable from absence and the fallback creates a possibly-duplicate milestone.	shirabe#279
skills/plan/scripts/create-issues-batch.sh	if gh issue edit "$github_number" --body "$body" >/dev/null 2>&1; then	1	1	Status is tested and the else branch logs the failed issue number, though gh's own reason for the failure is lost.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/create-issues-batch.sh	current_body=$(gh issue view "$github_number" --json body --jq '.body' 2>/dev/null || true)	1	1	A failed fetch yields an empty body that the placeholder check then passes, reporting clean on an issue never read.	shirabe#279
skills/plan/scripts/render-template.sh	if ! echo "$input" | jq -e '.' >/dev/null 2>&1; then	1	5	Parse predicate over untrusted stdin; the branch emits its own json_error naming invalid JSON.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/render-template.sh	if ! echo "$input" | jq -e '.complexity' >/dev/null 2>&1; then	1	1	Field-presence predicate; jq exits 1 on a null result and the branch names the missing field.	PLAN-skill-preflight-checks.md#issue-17
skills/plan/scripts/render-template.sh	if ! echo "$input" | jq -e '.goal' >/dev/null 2>&1; then	1	1	Field-presence predicate; jq exits 1 on a null result and the branch names the missing field.	PLAN-skill-preflight-checks.md#issue-17
skills/scope/scripts/check-citations.sh	git rev-parse --is-inside-work-tree >/dev/null 2>&1 \	1	128	Work-tree predicate guarding the git grep sweep below; the || branch calls die_incomplete "not inside a git work tree", which is the actionable form of what was discarded.	PLAN-skill-preflight-checks.md#issue-17
skills/work-on/references/scripts/extract-context.sh	issue_body=$(gh issue view "$issue" ${repo_args[@]+"${repo_args[@]}"} --json body --jq '.body' 2>/dev/null) || {	1	1	Handled: the block emits json_failed "Failed to fetch issue", naming the issue's repository when it is another one, and exits, so the caller gets a structured failure. Re-adjudicated unchanged when the call gained --repo for an issue in another repository.	shirabe#1030
# shirabe#304 -- /work-on retry clearing. Each retry path removes the keys
# its re-entry re-reads. Both redirects are deliberate: the block prints its
# own diagnostic, and `exists` is read for its exit status, not its text.
skills/work-on/references/phases/phase-4a-scrutiny.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-4a-scrutiny.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-4b-review.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-4b-review.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-4c-qa.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-4c-qa.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-4d-light.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-4d-light.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-3-analysis.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-3-analysis.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-4-implementation.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-4-implementation.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/work-on/references/phases/phase-5-finalization.md	koto context remove <WF> "$KEY" >/dev/null 2>&1	1	3	the block prints its own diagnostic naming the key and the way out, so koto's text would be duplicate noise; the exit status is captured into REMOVE_STATUS and tested on the next line rather than ignored	shirabe#304
skills/work-on/references/phases/phase-5-finalization.md	if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then	1	3	exit status IS the result being read here -- present or absent -- so there is no diagnostic to lose, and koto's stdout would corrupt the block's own output	shirabe#304
skills/coordinate/scripts/reconcile-check.sh	b=$(jq -r --arg p "$1" '.blobs[$p] // (if .truncated then "?" else "absent" end)' "$TREE" 2>/dev/null) || return 1	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-check.sh	OUT=$(rd_deadline "$DEADLINE" koto request get "$REQ" </dev/null 2>/dev/null)	1	non-zero,124	A failed or late read of GitHub, the host or koto becomes a not_verified fact, a refusal or a stop carrying its own reason; the tool text is replaced by that reason and never taken as a result.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-check.sh	OUT=$(rd_deadline "$DEADLINE" koto decisions history "$IDENTITY" </dev/null 2>/dev/null)	1	non-zero,124	A failed or late read of an owner question's history becomes a not_verified fact naming its own reason, so the row stays where the record put it and is never read as closed.	shirabe#2306
skills/coordinate/scripts/reconcile-check.sh	&& OUT=$(rd_deadline "$DEADLINE" koto decisions content read "$IDENTITY" </dev/null 2>/dev/null); then	1	non-zero,124	A failed or late read of an open owner question's wording leaves the wording null, so the row falls back to the pointer to the question and never shows the tool's text as koto's recommendation.	shirabe#2333
skills/coordinate/scripts/worker-join.sh	pkill -KILL -P "$pid" 2>/dev/null; kill -KILL "$pid" 2>/dev/null	1	1	Stopping the children of a process that may already have ended: no match (exit 1) is the ordinary case, and the kill beside it handles the process itself.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/worker-join.sh	pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null	1	1	Stopping the children of a process that may already have ended: no match (exit 1) is the ordinary case, and the kill beside it handles the process itself.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	fact=$(jq -c '.' "$R/$id.out" 2>/dev/null | head -1)	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	if [ "$clipped" = 1 ] && printf '%s' "$fact" | jq -e '.status != "ok" and ((.reason // "") | test("timed out"))' >/dev/null 2>&1; then	1	1,2,4,5	The jq test is the validation of untrusted JSON: a false result or a parse error is the expected not-this-shape outcome, handled by the branch it guards.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	if [ -z "$fact" ] || ! printf '%s' "$fact" | jq -e '(.kind | type) == "string" and (.status | type) == "string"' >/dev/null 2>&1; then	1	1,2,4,5	The jq test is the validation of untrusted JSON: a false result or a parse error is the expected not-this-shape outcome, handled by the branch it guards.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	koto context get "$SESSION" reconcile/report.json > "$T/back.json" 2>/dev/null || die "the stored report can't be read back"	1	non-zero,124	A failed or late read of GitHub, the host or koto becomes a not_verified fact, a refusal or a stop carrying its own reason; the tool text is replaced by that reason and never taken as a result.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	pkill -TERM -P "${RUN_PIDS[$i]}" 2>/dev/null; kill -TERM "${RUN_PIDS[$i]}" 2>/dev/null	1	1	Stopping the children of a process that may already have ended: no match (exit 1) is the ordinary case, and the kill beside it handles the process itself.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	REASON=$(printf '%s' "$REC" | jq -r '.reason // empty' 2>/dev/null)	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-pass.sh	if [ "$ORC" != 0 ] || ! OWE=$(jq -cen 'input | select((.kind == "owe") and (.status | type) == "string")' <<< "$OWE" 2>/dev/null); then	1	1,2,4,5	The jq test is the validation of the owe step's untrusted output: a false result or a parse error is the expected not-this-shape outcome, which the branch it guards records as a not_verified fact with its own reason.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-read.sh	NAME=$(printf '%s' "$FACTS" | jq -r '.name // empty' 2>/dev/null)	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-read.sh	REPO=$(printf '%s' "$FACTS" | jq -r '.repo // empty' 2>/dev/null)	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-read.sh	SCOPE=$(printf '%s' "$FACTS" | jq -r '.scope // empty' 2>/dev/null)	1	2,4,5	Reading a field from JSON this script or its own read produced: unparseable input leaves the value empty, and the value is then checked against a fixed pattern before any use.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-read.sh	jq -c '. + {unparseable: []}' "$T/view.json" > "$T/record.json" 2>/dev/null \	1	2,5	The view is the state this script's own deadline-bounded session read just wrote; jq failing on it refuses the read as failed (5), naming the record's response as unreadable, so nothing is reported from it.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-read.sh	IDS=$(jq -c 'if type == "object" then . else {} end' "$T/rec.identity" 2>/dev/null) || IDS='{}'	1	2,4,5	Reading the identity map rs_record wrote beside the record: one that can't be read leaves no kept identities, so reconcile-check pairs each holding by its full topic and an ambiguous pairing reads not stopped, never confirmed.	DESIGN-cf3-record-matches-niwa.md
skills/coordinate/scripts/reconcile-report-get.sh	jq -e '.schema == "coordinate-reconcile-report/v1"' "$T/report.json" >/dev/null 2>&1 \	1	1,2,4,5	The jq test is the validation of untrusted JSON: a false result or a parse error is the expected not-this-shape outcome, handled by the branch it guards.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-report-get.sh	elif ! jq -er --arg ask "$ask" --slurpfile named "$T/named.jsonl" "$says" "$T/pending.json" 2>/dev/null; then	1	1,2,4,5	The listing is read as untrusted JSON, and jq's message can quote the owner's answers in it. A listing that can't be read becomes the reason the report prints, and the first line of shirabe's own error goes to stderr.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-report-get.sh	koto context get "$SESSION" "$KEY" > "$T/report.json" 2>/dev/null || fail 2 "context key $KEY can't be read"	1	non-zero,124	A failed or late read of GitHub, the host or koto becomes a not_verified fact, a refusal or a stop carrying its own reason; the tool text is replaced by that reason and never taken as a result.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-report.sh	SCHEMA=$(printf '%s' "$INPUT" | jq -r '.schema? // empty' 2>/dev/null)	1	2,4,5	Reading the schema field of the input document: unparseable input leaves it empty, and the script then refuses the input with exit 65 as not a facts document.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/reconcile-report.sh	if ! printf '%s' "$INPUT" | jq -e '(.header | type) == "object" and ([.changes, .holdings, .waiting, .nowhere_else, .side_effects, .deferrals, .not_verified] | all(type == "array"))' >/dev/null 2>&1; then	1	1,2,4,5	The jq test is the validation of untrusted JSON: a false result or a parse error is the expected not-this-shape outcome, handled by the branch it guards.	DESIGN-coordinate-reconcile.md (a read that fails or runs late is not verified)
skills/coordinate/scripts/unit-cost.sh	uc_jq() { jq "$@" 2>/dev/null; }	1	1,2,4,5	The cost capture's one jq wrapper over files the worker or GitHub wrote (koto state, ledgers, transcripts, run lists): a jq message can quote that input, which must never reach the one stderr line the teardown pass prints, so every caller acts on the status instead and turns a failure into that figure's invalid input.	skills/coordinate/references/unit-cost.md (Evidence, not proof: the capture reads its sources as untrusted input)
# DESIGN-resume-convention.md Decision 2 -- /scope's state and prior-run facts
# live as session keys, and the resume scripts read them as predicates: exit 1
# is the ordinary key-absent row outcome, any other status is captured and
# turned into the probe's cannot-tell or the caller's own refusal, and the
# publish-side removal warns and defers to cleanup rather than failing a
# publish that already succeeded.
skills/scope/scripts/check-recorded-intent.sh	"$KOTO" context exists "$SESSION" work/prior-run.md >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate: exit 1 is the no-prior-run row; rc is captured and any status outside 0 and 1 is refused by the branch below, which dies with its own error naming the command and status.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
skills/scope/scripts/check-recorded-intent.sh	"$KOTO" context exists "$SESSION" work/state.md >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate: exit 1 is the no-state row; rc is captured and any status outside 0 and 1 is refused by the branch below, which dies with its own error naming the command and status.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
skills/scope/scripts/check-recorded-intent.sh	PRIOR=$("$KOTO" context get "$SESSION" work/prior-run.md 2>/dev/null) \	1	non-zero	The key was proved present one line above; a read failing anyway falls to the || branch, which dies with its own error naming the unreadable key rather than treating the empty value as a recorded intent.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
skills/scope/scripts/publish-scoping-pr.sh	koto context remove "${KOTO_TICK_SESSION:-$SESSION}" work/prior-run.md >/dev/null 2>&1 \	1	non-zero	The PR exists by this line, so a failed removal must not report the publish as failed: the || branch prints its own warning naming the key, and the cleanup phase removes it too.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
skills/scope/scripts/resolve-intent.sh	"$KOTO" context exists "$SESSION" "$1" >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate over the two state keys: exit 1 is the absent-key fallthrough to the next intent source; rc is captured and other statuses surface as the script's own cannot-read error.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
skills/scope/scripts/resolve-intent.sh	out=$("$KOTO" context get "$SESSION" "$1" 2>/dev/null && printf '.') \	1	non-zero	The read follows a passed existence check; the || branch reports a read that fails anyway as the script's own error instead of parsing an empty document.	DESIGN-resume-convention.md#d2 (finished-run facts travel in keys, read as status-tested predicates)
# The coordinate engine suites' shared setup: helpers that sat in
# coordinate_engine_test.sh, out of scope as a test file, until the suite was
# split into four parts sourcing one testdata file. Test-only reads whose empty
# result is the value the calling assertion compares.
skills/coordinate/scripts/testdata/coordinate-engine-lib.sh	now_at() { koto status "$S" 2>/dev/null | jq -r '.current_state // .state // empty'; }	1	non-zero	Test helper: a run koto cannot report reads as an empty state. Where a case asserts on it, its eq names the state it wanted against the empty one it got; where a tick loop polls it, an empty state never matches the state the loop waits for, so the loop runs to its bound and the eq after it fails.	references/tool-diagnostic-discards.md (test files are out of scope; moved from coordinate_engine_test.sh)
skills/coordinate/scripts/testdata/coordinate-engine-lib.sh	pickf() { (cd "$WD" && koto context get "$S" coord/pick.json 2>/dev/null); }	1	1	Test helper: an absent pick fact reads as empty, which the case's assertion over it fails on and names, so the discard hides no failure.	references/tool-diagnostic-discards.md (test files are out of scope; moved from coordinate_engine_test.sh)
# The owed-answer suites' shared setup: a helper that sat in owed-answer_test.sh until three
# suites sourced one testdata file.
skills/coordinate/scripts/testdata/owed-answer-lib.sh	key() { koto context get "$SR" "coord/owed-answer/$1.json" 2>/dev/null; }	1	non-zero	Test helper: a stored answer that can't be read comes back empty. Most cases compare its content and fail on that; three expect it gone or without a match and would also pass if the read failed, so the cases around them have to show that the store can be read.	references/tool-diagnostic-discards.md (test files are out of scope; moved from owed-answer_test.sh)
# The late test edit suites' shared setup: helpers that sat in
# test-change-routes_test.sh until two suites sourced one testdata file.
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	RESP=$(koto next "$1" --with-data @"$EVIDENCE" --no-cleanup 2>/dev/null)	1	non-zero	Test helper: a refused tick is an outcome the cases ask for. The state is read right after it, and the assertion on that state names where the run is.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	RESP=$(koto next "$1" --no-cleanup 2>/dev/null)	1	non-zero	Test helper: as the tick with evidence. The state read right after it is what the cases assert on.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	STATE=$(koto status "$1" 2>/dev/null | jq -r '.current_state // empty')	1	non-zero	Test helper: a run koto can't report reads as an empty state, which no case expects, so the assertion after it fails and shows the empty one.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	jq -s --arg st "$2" '[.[] | select(.type == "transitioned" and .payload.to == $st)] | length' "$(slog "$1")" 2>/dev/null	1	2,5	Test helper: a log that can't be read gives no count, and every case compares the count with a number, so it fails.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	[ "$STATE" != done_blocked ] || why=", ended with [$(koto context get "$S" failure_reason 2>/dev/null)]"	1	non-zero	Test helper: adds the run's reason to a failure already being reported. Without it the message has an empty reason and the case still fails.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	ledger() { koto context get "$1" test_change_ledger.jsonl 2>/dev/null; }	1	1	Test helper: a ledger that isn't there reads as empty, which the cases compare with the lines they want.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	printf '# Issue %s\n\n## Acceptance Criteria\n\n- [ ] greet prints the greeting the issue asks for\n' "$n" | koto context add "$s" context.md >/dev/null 2>&1	1	non-zero	Test helper: writes part of a fixture. Without the context the walk doesn't get past analysis, and the check at its end fails naming the state.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	printf 'plan\n' | koto context add "$s" plan.md >/dev/null 2>&1	1	non-zero	Test helper: writes part of a fixture. Without the plan the walk doesn't get past analysis, and the check at its end fails naming the state.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	git rev-parse HEAD | koto context add "$1" impl_base >/dev/null 2>&1	1	non-zero	Test helper: writes part of a fixture. Without the base test-change.sh can't decide, so the case doesn't reach the state it names.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	koto context add "$1" review_level_rules.tsv < "$PLUGIN_ROOT/skills/work-on/references/review-level-rules.tsv" >/dev/null 2>&1	1	non-zero	Test helper: writes part of a fixture. Without the rules test-change.sh can't decide, so the case doesn't reach the state it names.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
skills/work-on/scripts/testdata/test-change-routes-testlib.sh	printf '{"ts":"t","event":"determine","kind":"change","source":"none"}\n' | koto context add "$1" fix_kind.jsonl >/dev/null 2>&1	1	non-zero	Test helper: writes part of a fixture. Without a recorded kind the fix's gates don't pass, so the case doesn't reach the state it names.	references/tool-diagnostic-discards.md (test files are out of scope; moved from test-change-routes_test.sh)
# shirabe resume-import (issue 3 of the coordinator session record): the
# opener's import and resume decision, and the closing report's host facts. Each
# read's failure lands on a refusal, a fallback the next line names, or a carry
# that keeps the record.
skills/coordinate/scripts/coordinate-open.sh	COMPILED=$("$KOTO" template compile "$TEMPLATE" 2>/dev/null </dev/null) || COMPILED=	2	non-zero	A template koto can't compile leaves the hash empty, and the next line ends the start as failed=template_compile with its own message before anything is opened or imported.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
skills/coordinate/scripts/coordinate-open.sh	CODE=$(jq -r '.error.code // empty' "$DIR/out" 2>/dev/null)	1	2,5	Reads the code from koto's error output after the import already failed; output that isn't koto's JSON error reads as no code, and the next line refuses as import_failed with koto's exit status.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
skills/coordinate/scripts/coordinate-open.sh	[ -n "$TEXT" ] || TEXT=$(jq -r '.error.message // empty' "$DIR/out" 2>/dev/null | head -c 400)	1	2,5	Reads koto's message only when the wording file has none for the code; output that isn't koto's JSON error falls back to naming koto's exit status, and the refusal line is printed either way.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
skills/coordinate/scripts/coordinate-open.sh	at=$("$KOTO" status "$1" 2>/dev/null </dev/null | jq -r '.current_state // empty' 2>/dev/null)	1	non-zero	moved_lines, run after an older koto's import was resumed, only to say where the run stands: an unreadable state prints state=unknown and a note that the run reconciles when it next reaches wait, whose own check sends it through moved.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
skills/coordinate/scripts/coordinate-open.sh	HELP=$("$KOTO" context list --help < /dev/null 2>/dev/null) || HELP=	1	non-zero	A feature probe of the installed koto: a koto without `context list` or its `--prefix` flag failing here is the expected outcome, read as that feature missing, and the start is refused as store-unsupported, naming it; the help text is never a result.	DESIGN-coordinator-record-teardown.md (the koto feature probe moves into coordinate-open.sh as the store-unsupported refusal)
skills/coordinate/scripts/coordinate-open.sh	"$KOTO" cancel "$SESSION" </dev/null >/dev/null 2>&1 || echo "coordinate-open: $SESSION couldn't be cancelled; cancel it before starting again" >&2	1	non-zero	Cancelling the run this start just opened, on the way out of a start the legacy importer stopped: the stop's own reason is what the operator reads, and a cancel that fails says so on its own line naming the run to cancel.	DESIGN-coordinator-record-teardown.md (The legacy importer: a refusal stops the start)
skills/coordinate/scripts/coordinate-open.sh	[ "$("$KOTO" context get "$IMPORT" coord/source.json < /dev/null 2>/dev/null | jq -r '.source // empty' 2>/dev/null)" = session ] \	1	non-zero,2,4,5	Whether the imported run's find recorded the session: a key that is absent or unreadable, or JSON that doesn't parse, reads as not recorded, and the import is refused as session-source with its own reason.	DESIGN-coordinator-session-record.md (Decision 6: a run whose find never ran is no resume candidate)
skills/coordinate/scripts/coordinate-report.sh	if [ -n "$(printf '%s' "$PAYLOAD" | jq -r '.source_session // empty' 2>/dev/null)" ]; then	1	2,5	The host facts come from state-read.sh --host or default to {}; facts that aren't JSON print no import lines, the report's other lines are unchanged, and the reconcile report names the source independently.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
skills/coordinate/scripts/state-read.sh	0) src=$(jq -r '.source // ""' "$d/src" 2>/dev/null) ;;	1	2,5	coord/source.json is written only by the find, through jq; a value jq can't parse reads as a run not on the session store, the same as an absent key, so the start opens a new run as with no session here rather than resuming it.	DESIGN-coordinator-session-record.md (Decision 6: resume, carry and import; shirabe#767)
# A coordinator's successor continues its run: run-facts treats a successor
# holding its carried record as found, and the liveness probe reads Claude job
# state files and a run's koto log. Each discard below is a presence or parse
# probe whose failure has one reading, stated beside it.
skills/coordinate/scripts/coord-log.sh	"$KOTO" context exists "$SESSION" koto/superseded-carry-complete </dev/null >/dev/null 2>&1 \	1	non-zero	Only asked once the run's own find hasn't run: a successor without the carry's completion marker hasn't found a record, so run-facts exits 1 as it did before the takeover existed.	DESIGN-coordinate-successor-continues.md (Decision 1: the successor continues through koto's fence)
skills/coordinate/scripts/coord-log.sh	"$KOTO" context exists "$SESSION" record/meta </dev/null >/dev/null 2>&1 || exit 1	1	non-zero	Asked first, once the run's own find hasn't run: a run without record/meta holds no record, and run-facts exits 1, read as not found.	DESIGN-coordinate-successor-continues.md (Decision 1: the successor continues through koto's fence)
skills/coordinate/scripts/coord-log.sh	|| "$KOTO" context get "$SESSION" coord/source.json </dev/null 2>/dev/null \	1	non-zero	The import's marker, asked only when the takeover's is absent: a run with no coord/source.json gives jq nothing, so the probe fails and run-facts exits 1, read as not found. Only the legacy import writes the marker before the find runs (shirabe#2557).	shirabe#2557
skills/coordinate/scripts/coord-log.sh	DEC=$("$KOTO" decisions list "$SESSION" --format v1 --kind judgment 2>/dev/null) || DEC='{}'	1	non-zero	Read only under directed-since --cited, to find decision entries that cite a directed move. Decisions that can't be read cite nothing, so every directed move is still reported and the caller refuses it: the failure closes toward the old refusal and never lets a move through.	shirabe#2790
skills/coordinate/scripts/coord-log.sh	| jq -e '.imported == true' >/dev/null 2>&1 || exit 1	1	non-zero	The import marker's test: a coord/source.json without imported true, or one jq can't parse, is not the marker, and run-facts exits 1, read as not found.	shirabe#2557
skills/coordinate/scripts/dispatch-common.sh	[ "$(jq -r '.sessionId // "" | strings' "$f" 2>/dev/null)" = "$sid" ] || continue	1	2,5	A Claude job state file that is unreadable or not JSON names no session, so the search goes on to the next job; the liveness probe then falls back to the run's koto log.	DESIGN-coordinate-successor-continues.md (the liveness probe)
skills/coordinate/scripts/dispatch-common.sh	[ "$(jq -r '.name // "" | strings' "$f" 2>/dev/null)" = "$name" ] || continue	1	2,5	The same search by name: a state file that can't be read names no one, and the search goes on.	DESIGN-coordinate-successor-continues.md (the liveness probe)
skills/coordinate/scripts/dispatch-common.sh	name=$(jq -r '.name // "" | strings' "$home/jobs/$job/state.json" 2>/dev/null) || return 1	1	2,5	The caller's own job state file: one that can't be read gives no name, dc_claude_name returns 1, and the opener resumes rather than taking over, saying so on stderr.	DESIGN-coordinate-successor-continues.md (the liveness probe)
skills/coordinate/scripts/dispatch-common.sh	if jq -e 'select(.type == "workflow_cancelled")' "$log" >/dev/null 2>&1; then	1	1,5	Whether the run's koto log records a cancel: no match is the common answer, and a line jq can't parse reads as not cancelled, after which the job and event-age checks still decide.	DESIGN-coordinate-successor-continues.md (the liveness probe)
skills/coordinate/scripts/dispatch-common.sh	last=$(jq -r 'select(.type != "session_imported") | .timestamp // empty' "$log" 2>/dev/null | tail -n 1)	1	5	The log's last event time, koto's session_imported aside: a line that isn't JSON stops the read there, so the time read is an earlier event's or none, and the probe can only lean toward not live; with no timed event the next line returns 2 saying so, which the takeover reports as predecessor_stopped=no.	DESIGN-coordinate-successor-continues.md (the liveness probe)
skills/coordinate/scripts/dispatch-common.sh	at=$(jq -rn --arg t "$last" '$t | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601' 2>/dev/null) \	2	5	A timestamp jq can't parse as ISO 8601: the continuation returns 2 naming the unreadable time, which the takeover reports as predecessor_stopped=no.	DESIGN-coordinate-successor-continues.md (the liveness probe)
# The plan/v2 outline gate reads a plan through `shirabe plan outlines`. A
# shirabe older than plan/v2 cannot read a step plan, which is the failure
# these two lines expect: the first read keeps its stdout clean for jq, and
# on failure the second read captures the first stderr line for the refusal.
skills/work-on/scripts/step-detail-check.sh	if ! ENVELOPE=$("$BIN" plan outlines "$REAL" 2>/dev/null); then	1	non-zero	The read that feeds jq keeps stderr out of the envelope; a shirabe that cannot read the plan (an older one on a step plan) takes the branch below, which reads again for the diagnostic and refuses with exit 2 quoting it.	DESIGN-functional-steps.md (step-detail-check.sh: a step plan's work waits until its step is detailed, and the check refuses a plan it cannot read)
skills/work-on/scripts/step-detail-check.sh	why=$("$BIN" plan outlines "$REAL" 2>&1 >/dev/null | sed -n 1p)	1	non-zero	Only stdout is discarded: stderr goes into the capture, and its first line, control characters stripped and cut to 240 characters, is quoted in the refusal the caller sees.	DESIGN-functional-steps.md (step-detail-check.sh: a step plan's work waits until its step is detailed, and the check refuses a plan it cannot read)
# A worker reports to its run's newest member: resolve-coordinator.sh walks
# the supersede chain and reads the member's record, and the handover lists
# each untold worker's koto sessions. Each read below that fails has one
# reading, stated beside it, and none is a value the caller acts on unchecked.
skills/coordinate/scripts/dispatch-common.sh	next=$(jq -r 'select(.type == "session_superseded") | .payload.by // "" | strings' "$log" 2>/dev/null | tail -n 1) || return 1	1	2,5	A run's koto log jq can't parse fails the pipeline under every caller's pipefail, so dc_newest_member returns 1, the chain can't be read, and the worker reports to the address its brief names.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/handover-classify.sh	KS=$("$KOTO" session list --execution-dir "$IPATH" </dev/null 2>/dev/null \	1	non-zero	A session list that fails for a worker's instance stops the handover with exit 2 naming the instance, so no worker is classified from a read that didn't happen.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	dir=$("$KOTO" session dir "$1" </dev/null 2>/dev/null) || return 1	1	non-zero	A session koto can't find has no directory: key returns 1, the value it feeds is empty, and the resolve exits 1 naming what was missing, so the worker reports to the address its brief names.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	ed=$(head -n 1 "$dir/koto-$1.state.jsonl" 2>/dev/null | jq -r '.execution_dir // "" | strings' 2>/dev/null)	1	non-zero	A log header that can't be read or parsed leaves the execution directory empty, and the context read below runs from the current directory, koto's own default, instead.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	(cd "$ed" && "$KOTO" context get "$1" "$2" </dev/null 2>/dev/null)	1	non-zero	A context key that is absent or unreadable prints nothing, and the caller's check on the value exits 1 naming what was missing, so the worker reports to the address its brief names.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	"$KOTO" context get "$1" "$2" </dev/null 2>/dev/null	1	non-zero	The same read without an execution directory: an absent or unreadable key prints nothing, and the caller's check on the value exits 1 naming what was missing.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	DSCOPE=$(key "$DISP" record/meta | jq -c '.scope // empty' 2>/dev/null)	1	non-zero,2,5	The dispatcher's record/meta, unread or not JSON, leaves the scope empty, and the next line exits 1 saying the dispatcher holds no record naming its run.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	MSCOPE=$(key "$MEMBER" record/meta | jq -c '.scope // empty' 2>/dev/null)	1	non-zero,2,5	The newest member's record/meta, unread or not JSON, leaves the scope empty, and the next line exits 1 saying the member holds no record naming its run.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	ADDR=$(key "$MEMBER" record/run | jq -r '[(. // [])[] | select(.key == "coordinator") | .value][0] // "" | strings' 2>/dev/null)	1	non-zero,2,5	The member's Run section, unread or not JSON, leaves the address empty, which fails the session-name check on the next line, and the resolve exits 1 saying the member names no coordinator address.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
skills/coordinate/scripts/resolve-coordinator.sh	TDONE=$(key "$MEMBER" record/meta | jq -r 'if (.takeover | type) == "object" then (.takeover_done == true | tostring) else "none" end' 2>/dev/null)	1	non-zero,2,5	The newest member's record/meta, unread or not JSON, leaves the value empty, which matches neither true, false nor none, and the resolve exits 1 saying the member's record/meta can't be read.	DESIGN-coordinate-successor-continues.md (Decision 4: the coordinator address, pending workers and reaching the newest member)
# ps is declared by /coordinate and /work-on (shirabe#1329), which brings
# their existing process reads into scope. Each asks about one pid or the
# process table, and an empty answer or exit 1 is the ordinary "no such
# process" reading the caller is written around. A missing ps now fails the
# load-time check instead of reaching these lines as exit 127.
skills/coordinate/scripts/dispatch-common.sh	if kill -0 "$pid" 2>/dev/null || ps -p "$pid" >/dev/null 2>&1; then	1	1	ps exits 1 when no process holds the pid, which with kill -0 also failing is the answer dc_job_finished asks for: the job is not running, and its state file decides the rest.	shirabe#1329
skills/work-on/scripts/run-verification.sh	case "$(ps -p "$pid" -o command= 2>/dev/null)" in	1	1	A pid that ended between kill -0 and this read prints no command and matches no arm, so lock_live returns 1 and the lock is treated as stale, which is what an ended supervisor means.	shirabe#1329
skills/work-on/scripts/run-verification.sh	git -C "$ROOT" diff --quiet HEAD "$BASE_RESOLVED" -- "$wf" 2>/dev/null \	1	1,128	Exit 1 is a workflow file that differs from the default branch's, and a git failure (128) is taken the same way, so the job is never dropped on the workflow's triggers alone, only once nothing at the pull request's head has been able to report it for the whole window, and this line prints nothing about the failure.	shirabe#3006
skills/work-on/scripts/run-verification.sh	if [ "$pr_head" != "$HEAD_SHA" ] && ! git -C "$ROOT" merge-base --is-ancestor "$HEAD_SHA" "$pr_head" 2>/dev/null; then	1	1,128	Exit 1 is a HEAD the pull request does not have and 128 is a git failure, a pull request head this checkout has not fetched among them, and either way --twins returns 2, which holds the run, with a message that says HEAD is not in the pull request, which a failure does not establish, and does not say that git failed.	shirabe#3006
skills/work-on/scripts/run-verification.sh	if status=$(koto status "$SESSION" 2>/dev/null) \	1	non-zero	A status koto can't give means this shell can't tell whose store the session belongs to, and the start then prints a NOT CHECKED warning that says so and names the command that checks the record, so the failure is never read as no record.	shirabe#3066
skills/work-on/scripts/run-verification.sh	&& status=$(jq -r 'if type == "object" then (if .store then "other" else "own" end) else empty end' <<<"$status" 2>/dev/null); then	1	non-zero	A status that isn't JSON is taken the same way as one koto can't give: the start prints the NOT CHECKED warning, which says that koto here couldn't say which store the session belongs to.	shirabe#3066
skills/work-on/scripts/verification-lib.sh	ps -A -o pgid= 2>/dev/null | awk -v g="$1" '$1 == g { c++ } END { print c + 0 }'	1	non-zero	A table read that fails counts the group as 0, so the process bound passes that poll while the time limit and the kill of the group after the job still apply.	shirabe#1329
skills/work-on/scripts/test-change.sh	ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'	1	1	A pid that has ended gives an empty start time, which differs from the one the lock recorded, so take_lock breaks the lock as its owner's, gone or reused.	shirabe#1329
skills/work-on/koto-templates/work-on.md	command: 'test -x "{{PLUGIN_ROOT}}/skills/work-on/scripts/probe.sh" || exit 0; SHIRABE_GATE_LOG="{{SESSION_DIR}}/koto-{{SESSION_NAME}}.state.jsonl" "{{PLUGIN_ROOT}}/skills/work-on/scripts/probe.sh" leak-pr "{{SESSION_DIR}}" "$(koto context get "{{SESSION_NAME}}" impl_base 2>/dev/null)" "{{ISSUE_NUMBER}}" "{{ISSUE_REPO}}"; case $? in 0) exit 0 ;; 1) exit 1 ;; esac; exit 2'	3	non-zero	The leak gate reads impl_base with koto context get; a missing key prints nothing, and leak-pr then falls back to the merge base with origin/HEAD or holds with exit 2, so the discard hides no decision and keeps koto from echoing anything into the gate output.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	git merge-base HEAD origin/HEAD 2>/dev/null	1	non-zero	The fallback base for a run whose impl_base is missing; a failure leaves the base empty and the leak gate holds with exit 2, and the leak gates print no tool output so nothing they read can echo the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	if [ -n "$1" ] && b=$(git rev-parse --verify --quiet --end-of-options "$1^{commit}" 2>/dev/null); then	1	1,128	A base that does not name a commit falls through to the origin/HEAD merge base; the leak gates send every tool's stderr to /dev/null so an error can't echo matched content.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '(.comments // [])[] | .body // ""' "$tmp/pr.json" >"$tmp/comments" 2>/dev/null || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the comment text that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '(.reviews // [])[] | .body // ""' "$tmp/pr.json" >"$tmp/reviews" 2>/dev/null || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the review text that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '.[]? | .body // ""' "$tmp/inline.json" >"$tmp/inline" 2>/dev/null || exit 2	1	non-zero	An inline-comment read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the comment text that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '.[]? | .body // ""' "$tmp/issue.json" >"$tmp/issue" 2>/dev/null || exit 2	1	non-zero	An issue-comment read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the comment text that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '.body // ""' "$tmp/pr.json" >"$tmp/body" 2>/dev/null || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the body that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	jq -r '.title // ""' "$tmp/pr.json" >"$tmp/title" 2>/dev/null || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote the title that holds the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	line=$(jq -cn --arg id "$1" --arg m "$2" '{rule_id: $id, level: "error", message: $m}' 2>/dev/null) || return 1	1	1	A finding jq can't build makes the caller exit 6 (check) or 2 (leak gates), the could-not-decide codes, and nothing half-built reaches the gate output.	docs/guides/probe.md#the-check
skills/work-on/scripts/probe.sh	num=$(jq -r '.number // empty' "$tmp/pr.json" 2>/dev/null) || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote what gh returned, which may hold the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/work-on/scripts/probe.sh	url=$(jq -r '.url // empty' "$tmp/pr.json" 2>/dev/null) || exit 2	1	non-zero	A pull request read jq can't parse exits 2 and holds the run; the stderr is dropped because it could quote what gh returned, which may hold the value.	docs/guides/probe.md#keeping-the-value-out-of-public-places
skills/execute/scripts/execute-open.sh	koto context exists "$session" review_round.json </dev/null >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate before a replace: exit 1 is a session with no round, which carries nothing; rc is captured and any other status marks the read failed, so a replace prints the one warning naming the session and review-round.sh.	shirabe#1367
skills/execute/scripts/execute-open.sh	if koto context get "$session" review_round.json </dev/null >"$ROUND_FILE" 2>/dev/null; then	1	non-zero	A failed read marks the round unread, and only a replace acts on it, by printing the one warning naming the session and review-round.sh; koto's own text would be a second stderr line for the same failure.	shirabe#1367
skills/execute/scripts/execute-open.sh	if ! jq -s -e 'length == 1 and (.[0] | type) == "object"' <"$ROUND_FILE" >/dev/null 2>&1; then	1	non-zero	The shape check of a round about to be carried: any failure, a parse error included, means the value isn't one JSON object, which is reported as the one warning naming the session and review-round.sh, and nothing is written.	shirabe#1367
skills/execute/scripts/execute-open.sh	elif ! koto context add "$session" review_round.json <"$ROUND_FILE" >/dev/null 2>&1; then	1	non-zero	A failed write of the carried round is reported as the one warning naming the session and review-round.sh, and the open goes on with its stdout and exit unchanged; koto's own text would be a second stderr line for the same failure.	shirabe#1367
skills/deliver/scripts/deliver-open.sh	"$KOTO" context exists "$session" review_round.json </dev/null >/dev/null 2>&1 || rc=$?	1	1	Key-existence predicate before the probe: exit 1 is a session with no round, which carries nothing; rc is captured and any other status marks the read failed, so an accepted replace or attach prints the one warning naming the session and review-round.sh.	shirabe#1367
skills/deliver/scripts/deliver-open.sh	if "$KOTO" context get "$session" review_round.json </dev/null >"$ROUND_FILE" 2>/dev/null; then	1	non-zero	A failed read marks the round unread, and only an accepted replace or attach acts on it, by printing the one warning naming the session and review-round.sh; koto's own text would be a second stderr line for the same failure.	shirabe#1367
skills/deliver/scripts/deliver-open.sh	if ! jq -s -e 'length == 1 and (.[0] | type) == "object"' <"$ROUND_FILE" >/dev/null 2>&1; then	1	non-zero	The shape check of a round about to be carried: any failure, a parse error included, means the value isn't one JSON object, which is reported as the one warning naming the session and review-round.sh, and nothing is written.	shirabe#1367
skills/deliver/scripts/deliver-open.sh	elif ! "$KOTO" context add "$session" review_round.json <"$ROUND_FILE" >/dev/null 2>&1; then	1	non-zero	A failed write of the carried round is reported as the one warning naming the session and review-round.sh, and the open goes on with its stdout and exit unchanged; koto's own text would be a second stderr line for the same failure.	shirabe#1367
skills/coordinate/scripts/coord-log.sh	if canon=$(jq . "$manifest" 2>/dev/null) && [ "$canon" = "$(cat "$manifest" 2>/dev/null)" ]; then	1	2,5	continues_of's read of a session's local context manifest is only a shortcut: a missing or unreadable manifest (2) or one jq can't parse (5) leaves the predecessor unset, and the read falls back to koto's own listing of the continues relation, which reads or refuses the manifest with its own message; a failed listing returns 2, and chain-start and predecessor each die naming the session.	shirabe#1824
skills/coordinate/scripts/state-holding.sh	if ! JNAME=$(jq -er '.name | strings' "$JF" 2>/dev/null); then	1	2,4,5	Retiring a dispatch-failed holding reads each Claude job state file's name: a file that can't be read (2), has no string name (4) or isn't JSON (5) could be the topic's worker, so the retire refuses with exit 65 naming the job; jq's own text would be a second stderr line for the same refusal.	shirabe#1612
skills/coordinate/scripts/state-holding.sh	if JROW=$(jq -ce 'select(type == "object") | {pid}' "$JF" 2>/dev/null) \	1	2,4,5	An unnamed job's state file read for its pid row: a file that can't be read (2), isn't a JSON object (4) or isn't JSON (5) leaves the job not ruled out as finished, so it falls to the cwd check and then to the retire's refusal with exit 65 naming the job; jq's own text would be a second stderr line for the same refusal.	shirabe#1937
skills/coordinate/scripts/state-holding.sh	if JCWD=$(jq -er 'select(type == "object") | .cwd | strings' "$JF" 2>/dev/null); then	1	2,4,5	An unnamed job's state file read for its cwd: a file that can't be read (2), has no string cwd (4) or isn't JSON (5) leaves the job unplaced, so the retire refuses with exit 65 naming the job; jq's own text would be a second stderr line for the same refusal.	shirabe#1937
# shirabe#1910 -- --reroot-plan asks whether the run was rebound into this
# checkout. A session bound to a directory that is not a git checkout is not.
skills/execute/scripts/record-coord-setup.sh	exec_dir=$(git -C "$exec_dir" rev-parse --show-toplevel 2>/dev/null) || return 1	1	128	A session whose execution_dir isn't a git checkout, such as a workspace root, isn't bound here, and that keep is meant to be quiet; the recorded plan_abs is kept and the caller prints plan_abs=kept.	shirabe#1910
# The two background reads of /coordinate (report_questions, pick_facts): the
# count they share, and the two keys pick_facts reads back to save itself a
# read or a write, neither of which exists on a first visit.
skills/coordinate/scripts/background-lib.sh	STOPPED=$(printf '%s' "$runs" | jq -r '.stderr' | sed -n "s/^$PROG: reading //p" | tail -1)	1	5	Nothing is discarded: jq reads the failed run's stored stderr as a field, its own stderr isn't redirected, and the same JSON was parsed three times just above.	shirabe#2270
skills/coordinate/scripts/pick-facts.sh	|| ! "$KOTO" context get "$DRIFT_SESSION" coord/merged_told.json < /dev/null 2>/dev/null \	1	1	A key that isn't there yet is the ordinary case on a first visit, and any other failed read is taken the same way: the visit goes to the record's entries, whose own read reports its failure.	shirabe#3007
skills/coordinate/scripts/pick-facts.sh	"$KOTO" context get "$SESSION" coord/pick_slice.json < /dev/null 2>/dev/null | cmp -s - "$T/pick_slice.json" \	1	1	A slice that is missing or can't be read compares as different, so it is written, and a store that is really down fails that write, which is reported.	shirabe#3041
skills/coordinate/scripts/pick-facts.sh	"$KOTO" context get "$OPEN_SESSION" coord/open_prs.json < /dev/null 2>/dev/null > "$T/open.was" || : > "$T/open.was"	1	1	A key that isn't there yet is the ordinary case on a first visit, and any other failed read is taken the same way: the key is written anew from this visit's lists. A repository whose list failed this time then has no entry, so wait-watch.sh --check names a pull request too many, never one too few.	shirabe#3452
# The build-output cleanup: clean-build-output.sh and the records library it
# shares with the verification runner. The script's output is one line per
# declared path plus its own build-output: lines, and it exits 0 on every
# outcome. Each probe below turns a failure into one of those lines or into a
# reading that keeps the path, so a tool's text would only repeat it.
skills/work-on/scripts/build-output-lib.sh	d=$(git -C "$root" rev-parse --git-path shirabe-build-output 2>/dev/null) || return 1	1	128	bo_dir's contract is to return 1 and print nothing when git can't name the records directory; every caller names that failure itself, the script as its shirabe-build-output failed line and the deleter by exiting with nothing removed.	DESIGN-build-output.md (Decision 3: rename into the git directory, then delete detached)
skills/work-on/scripts/build-output-lib.sh	status=$(jq -r '.status' "$rec" 2>/dev/null) || return 1	1	2,5	The record parsed one line above, so a read failing now means it was replaced or removed in between, and a record that doesn't parse reads ended, as bo_record_live's contract says.	DESIGN-build-output.md (Decision 3: rename into the git directory, then delete detached)
skills/work-on/scripts/build-output-lib.sh	pid=$(jq -r '.pid' "$rec" 2>/dev/null) || return 1	1	2,5	The same read for the pid: a record that stops parsing reads ended, and the next line also refuses a pid that isn't a number.	DESIGN-build-output.md (Decision 3: rename into the git directory, then delete detached)
skills/work-on/scripts/build-output-lib.sh	cmd=$(ps -p "$pid" -o command= 2>/dev/null) || return 1	1	1	A pid that ended between kill -0 and this read is the ordinary no-such-process answer, and bo_record_live reads it ended, which is what a deleter that has exited means.	DESIGN-build-output.md (Decision 3: rename into the git directory, then delete detached)
skills/work-on/scripts/clean-build-output.sh	top=$(git -C "$p" rev-parse --show-toplevel 2>/dev/null) || return 1	1	128	phys_root's callers print the actionable line, that the directory is not a work tree root and nothing was removed or the cleanup is off; git's own text would be a second line for the same refusal.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	pid=$(jq -r '.pid' "$rec" 2>/dev/null)	1	2,5	The deleter's wait for its own pid, after the record parsed: a failed read leaves the pid empty, which never matches, so the loop polls again and gives up at its bound saying the record never named it and nothing was removed.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { say "not in a work tree, removed nothing"; exit 0; }	1	128	The block prints build-output: not in a work tree, removed nothing, which is the actionable form of what git would say, and exits 0 as every outcome does.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	if git -C "$root" ls-files --error-unmatch -- CLAUDE.local.md >/dev/null 2>&1; then	1	1,128	Tracked-file predicate on the switch file: exit 1 (untracked) is the ordinary answer, for which git prints a did-not-match error on every normal run; a 128 reads untracked too, and the per-path ls-files reads then fail the same way and keep every path as tracked.	DESIGN-build-output.md (Decision 2: the switch)
skills/work-on/scripts/clean-build-output.sh	[ "$(jq -r '.status' "$rec" 2>/dev/null)" = running ] || continue	1	2,5	The record parsed on the line above; a read failing now reads as not running, so the reaper leaves the record and its trash alone.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	sha=$(git -C "$ROOT" rev-parse --verify -q "$BASE^{commit}" 2>/dev/null) || return 1	1	1,128	A base that names no commit returns 1, and the caller prints build-output: base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	head=$(git -C "$ROOT" rev-parse --verify -q HEAD 2>/dev/null) || return 1	1	1,128	An unborn or unreadable HEAD returns 1, and the caller prints build-output: base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	git -C "$ROOT" merge-base --is-ancestor "$sha" "$head" 2>/dev/null || return 1	1	1,128	Ancestry predicate: exit 1 (not an ancestor of HEAD) is the designed refusal, and it and an unreadable commit both print build-output: base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	git -C "$ROOT" merge-base --is-ancestor "$sha" "$ref" 2>/dev/null || return 1	1	1,128	The same predicate against the ref default_remote_ref resolved: a base past the default branch is refused as base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	entry=$(git -C "$ROOT" ls-tree "$sha" -- "$MAP_PATH" 2>/dev/null) || return 1	1	128	A tree git can't read prints build-output: base unreadable, removed nothing; a base with no map exits 0 with empty output, which the next line reads as nothing declared.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	json=$(git -C "$ROOT" show "$sha:$MAP_PATH" 2>/dev/null) || return 1	1	128	The map was listed one line above; a show that fails anyway prints build-output: base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	printf '%s' "$json" | jq -se 'length == 1 and (.[0] | type == "object")' >/dev/null 2>&1 || return 1	1	1,5	Shape predicate over the map committed at the base: false or a parse error is the expected unreadable-map outcome, printed as build-output: base unreadable, removed nothing.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	out=$(git -C "$ROOT" ls-files -- "$q" 2>/dev/null) || return 0	1	128	A listing git can't make reads as tracked, so the path is kept and reported tracked: the failure fails safe and nothing is removed on it.	DESIGN-build-output.md (The script's contract)
skills/work-on/scripts/clean-build-output.sh	elif ! GIT_LITERAL_PATHSPECS=0 git -C "$ROOT" check-ignore -q -- "$disk" 2>/dev/null; then	1	1,128	Ignore predicate: exit 1 (not ignored) is the ordinary not-ignored refusal, and a 128 reads the same, so the path is kept.	DESIGN-build-output.md (The script's contract)
skills/coordinate/scripts/dispatch-worker.sh	by=$(jq -r '.by // "" | strings' <<<"$fence" 2>/dev/null) || return 0	1	5	A fence answer jq can't parse names no successor run, so the caller goes on to its existing exit 8, which names the refused write.	shirabe#1861
skills/coordinate/scripts/dispatch-worker.sh	claimed=$(printf '%s' "$rows" | jq -c --arg t "$TOPIC" '[.[]? | select(.worker != $t) | .identity | objects]' 2>/dev/null) || claimed='[]'	1	2,4,5	The other holdings' kept identities, read from the record this run just listed: rows that can't be parsed claim nothing, and wj_liveness then pairs by the holding's own identity or the full-topic match alone.	DESIGN-cf3-record-matches-niwa.md
skills/coordinate/scripts/dispatch-worker.sh	old_did=$(printf '%s' "$ROW" | jq -r '.identity.dispatch_id // "" | strings' 2>/dev/null) || old_did=""	1	2,4,5	Reading a field from the holding row this run read: unparseable input leaves the old dispatch id empty, so wj_storable keeps nothing from it and only the session id is stored.	DESIGN-cf3-record-matches-niwa.md
skills/coordinate/scripts/dispatch-worker.sh	old_sid=$(printf '%s' "$ROW" | jq -r '.identity.session_id // "" | strings' 2>/dev/null) || old_sid=""	1	2,4,5	Reading a field from the holding row this run read: unparseable input leaves the old session id empty, so wj_storable keeps nothing from it and only the session id is stored.	DESIGN-cf3-record-matches-niwa.md
skills/coordinate/scripts/dispatch-worker.sh	row=$(printf '%s' "$ans" | jq -c 'select(.liveness == "live") | .row' 2>/dev/null) || row=""	1	2,4,5	Reading wj_liveness's own answer: one that can't be parsed reads as no live row, so the handover stores the session id alone and no listing identity.	DESIGN-cf3-record-matches-niwa.md
# ci-fix-tests.sh is ci_monitor's ci_fix_tests_judged gate (shirabe#1730): exit 0
# lets the run go on and exit 2 holds it, naming what it couldn't
# decide. Each probe below fails into that exit 2 with a line of its own, so
# the tool's text would only repeat the reason the gate already prints.
skills/execute/scripts/ci-fix-tests.sh	command -v jq >/dev/null 2>&1 || undecided "jq is not on PATH"	1	1	command -v prints nothing worth keeping when jq is absent, and the gate exits 2 saying jq is not on PATH, so it holds rather than passing.	shirabe#1730
skills/execute/scripts/ci-fix-tests.sh	command -v koto >/dev/null 2>&1 || undecided "koto is not on PATH"	1	1	The same probe for koto: an absent koto exits 2 saying so, and the gate holds rather than passing.	shirabe#1730
skills/execute/scripts/ci-fix-tests.sh	HEAD=$(git rev-parse -q --verify "$AT^{commit}" 2>/dev/null) || undecided "$AT names no commit"	1	1,128	A commit to judge that this clone doesn't hold, or a directory that is no repository, exits 2 naming it, and the gate holds.	shirabe#3427
skills/execute/scripts/pr-head-tests.sh	git cat-file -e "$sha^{commit}" 2>/dev/null && return 0	1	1,128	An existence probe: a commit this clone doesn't hold is the ordinary case the fetch on the next line is for.	shirabe#3427
skills/execute/scripts/pr-head-tests.sh	git cat-file -e "$sha^{commit}" 2>/dev/null	1	1,128	The same probe after the fetch, whose own stderr is kept: a commit still missing exits 2, or is named as undecided, with the pull request and the commit in the message.	shirabe#3427
skills/execute/scripts/ci-fix-tests.sh	jq -e 'type == "array" and all(.[]; (.name | type) == "string")' "$WORK/children.json" >/dev/null 2>&1 \	1	1,2,4,5	The shape check of koto's children listing: false or unparseable both exit 2 saying koto did not answer a list of sessions, and the gate holds.	shirabe#1730
skills/execute/scripts/ci-fix-tests.sh	git cat-file -e "$3^{commit}" 2>/dev/null || undecided "$1's $2 $3 names no commit here"	1	1,128	A recorded start or head this clone doesn't hold exits 2 naming the child and the sha, and the gate holds.	shirabe#3427
skills/execute/scripts/ci-fix-tests.sh	git merge-base --is-ancestor "$3" "$HEAD" 2>/dev/null || undecided "$1's $2 $3 is not an ancestor of HEAD"	1	1,128	Ancestry predicate: exit 1 (not an ancestor) is an expected answer, and it and any other failure exit 2 naming the child and the sha, so the gate holds.	shirabe#3427
skills/execute/scripts/ci-fix-tests.sh	git rev-list "$start..$end" > "$WORK/stretch" 2>/dev/null || undecided "could not list the commits from $start to $end"	1	128	Both commits were checked by commit_of just above, so a listing that still fails exits 2 naming the range, and the gate holds.	shirabe#3427
skills/execute/scripts/ci-fix-tests.sh	dist=$(git rev-list --count "$end..$HEAD" 2>/dev/null) || undecided "could not count the commits from $end to HEAD"	1	128	The same two checked commits: a count that still fails exits 2 naming the range, and the gate holds.	shirabe#3427
skills/execute/scripts/ci-fix-tests.sh	git merge-base --is-ancestor "$other" "$MAIN" 2>/dev/null || continue	1	1,128	Ancestry predicate over a merge's second parent: exit 1 is a merge of something other than the default branch, and a failure is read the same way, so all the merge brings in counts as unjudged and the gate holds on it.	shirabe#3427
# shirabe#2278 -- scope-open's no_local_copy refusal. jq is asked one yes-or-no
# question about koto's status answer; any failure to answer it leaves the
# open on the same refusal it already gives.
skills/scope/scripts/scope-open.sh	if printf '%s' "$status" | jq -e 'type == "object" and .code == "session_unlocated" and .reason == "no_local_copy"' >/dev/null 2>&1; then	1	non-zero	A predicate on koto's status answer: a false result, output that isn't JSON, or jq missing all fall through to the generic failed-read refusal (failed=waiting, exit 70), so nothing opens and only the clearer message is lost.	shirabe#2278
# panel-scope.sh's due-item reads: no failure below reads as less review --
# the script refuses, or a fix-diff review stays planned.
skills/work-on/scripts/panel-scope.sh	sed 's/$/^{commit}/' "$WORK/judged.at" | git cat-file --batch-check='%(objectname)' > "$WORK/judged.commit" 2>/dev/null \	1	non-zero	A judged_at that names no commit here is a "missing" line on stdout with exit 0, which leaves the judgment uncounted. Any failure refuses (65, or 2 under --due-items) saying git could not look the commits up, so no test is read as due or as judged.	shirabe#3074
skills/work-on/scripts/panel-scope.sh	git rev-list --stdin < "$WORK/judged.revs" > "$WORK/judged.off" 2>/dev/null \	1	non-zero	The commits it is given exist, by the lookup above, so any failure is a fault: it refuses (65, or 2 under --due-items) saying git could not tell which are in HEAD's history, so no test is read as due or as judged.	shirabe#3074
skills/work-on/scripts/panel-scope.sh	git diff --no-renames --name-only "$FIXBASE" HEAD > "$WORK/fixpaths" 2>/dev/null || : > "$WORK/fixpaths"	1	128	A fix diff git can't list leaves the path list empty, which keeps the fix-diff review planned beside the re-verifier, so the failure costs a review and drops none.	DESIGN-acceptance-write-drift.md (Decision 2: how the panels and the re-verifier judge due items)
# cut-capture.sh's cc_send, under the cut capture gates. The gate exits 0 and
# prints nothing whatever happens, and cmd_gate already sends every stream of
# cc_gate to /dev/null, so a tool's text here has no reader. Each failure
# below either sends nothing or leaves a cut pending for the next gate.
skills/coordinate/scripts/cut-capture.sh	if ! "$KOTO" context get "$1" "$LEDGER_KEY" </dev/null >"$2" 2>/dev/null; then	1	non-zero	A ledger that can't be read is told apart on the next line: exit 1 from the existence check is a run that has sent nothing yet, and any other status sends nothing, so an unread ledger never resends a cut.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	"$KOTO" context exists "$1" "$LEDGER_KEY" </dev/null >/dev/null 2>&1	1	1	Key-existence predicate: exit 1 is the run with no ledger yet, which starts an empty one; the status is tested on the next line and any other value sends nothing.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	cause=$(printf '%s' "$line" | jq -r '."cut.cause" // ""' 2>/dev/null) || continue	1	5	The same record whose id parsed above: a cause jq can't read skips the record, leaving the cut pending for the next gate rather than sending it past the crash check.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
skills/coordinate/scripts/cut-capture.sh	csess=$(printf '%s' "$line" | jq -r '."cut.session" // ""' 2>/dev/null) || continue	1	5	A crash record whose session jq can't read is skipped, as is one whose session fails the id pattern on the next line: a crash is never sent unless the ledger can be checked for that session's earlier crash.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
skills/coordinate/scripts/cut-capture.sh	id=$(printf '%s' "$line" | jq -r '."cut.id" // ""' 2>/dev/null) || continue	1	5	A computed record jq can't parse names no cut, so it is skipped and the next record is read; the id is then checked against a fixed pattern before any use.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	at=$(printf '%s' "$line" | jq -r '."cut.at" // ""' 2>/dev/null) || at=""	1	5	The same record parsed one line above; a time that can't be read is written to the ledger as 0, and the id beside it is what the ledger is matched on.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	$(printf '%s' "$line" | jq -r 'to_entries[] | "\(.key)=\(.value)"' 2>/dev/null)	1	5	The record's fields for the sender, from a record whose id parsed two lines above: a parse failure now gives the sender fewer fields, and the sender's own field checks decide the event; a send that fails leaves the cut off the ledger, pending for the next gate.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	"$KOTO" context add "$s" "$LEDGER_KEY" --from-file "$d/ledger.new" </dev/null >/dev/null 2>&1	1	non-zero	Written after each cut is sent, with no reader for its text: a ledger write that fails leaves that cut off the ledger, so the next gate may send it again, and the design accepts a repeat over a lost cut.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	&& "$KOTO" context add "$s" "$RETRY_KEY" --from-file "$d/retries" </dev/null >/dev/null 2>&1	1	non-zero	Clears a sent cut's retry line: a write that fails leaves the old count on telemetry/cut-retries, and a count for a cut already on the ledger is never read, since a sent cut is skipped before its tries are.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
# cut-capture.sh's one-cut passes, under the gate's and the reap's hard cap.
# cmd_gate and cmd_reap discard every stream of what they run, so a tool's
# text here has no reader. Each failure below computes less, or leaves a cut
# pending for a later pass; none sends a cut twice or out of order.
skills/coordinate/scripts/cut-capture.sh	if ! "$KOTO" context get "$1" "$RETRY_KEY" </dev/null >"$2" 2>/dev/null; then	1	non-zero	A retry list that can't be read is told apart on the next line: exit 1 from the existence check is a run with no overruns yet, which starts an empty list, and any other status ends the pass with nothing computed.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	"$KOTO" context exists "$1" "$RETRY_KEY" </dev/null >/dev/null 2>&1	1	1	Key-existence predicate: exit 1 is the run with no retry list yet, which starts an empty one; the status is tested on the next line and any other value computes nothing.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	&& "$KOTO" context add "$r" "$RETRY_KEY" --from-file "$d/retries" </dev/null >/dev/null 2>&1	1	non-zero	Records an overrun, the pass's last step: a write that fails loses one try, so the cut is retried once more before it is given up, and the pass already ends there.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	tail -n "+$(($2 + 1))" "$1" 2>/dev/null | jq -R -n -r --argjson b "$2" 2>/dev/null '	1	2,5	Finds the turn after a boundary: a transcript tail or jq can't read gives no turn, and a cut with no turn after its boundary isn't finished, so it prints nothing and stays pending.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	| jq -R -n -c --rawfile e "$2" 2>/dev/null '{mode: "bounds",	1	2,5	Lists the boundaries a pass computes cuts for: an events file or transcript jq can't read gives no boundary list, so no cut is computed this pass and every cut stays pending for the next.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	wf=$(jq -R -n -r 'first(inputs | select(length > 0) | (fromjson? // empty)) | .workflow // "" | strings' 2>/dev/null \	1	2,5	Reads the run's workflow name from its events log: a log jq can't read gives none, so no earlier koto next tick is added to the window and the cut is computed from the window alone.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	| jq -R -r --arg wf "$wf" 2>/dev/null '($wf | gsub("\\."; "\\.")) as $re	1	2,5	Finds the koto next calls before the window: a failure gives no calls, so no earlier tick is added to the window and the cut is computed from the window alone.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	| jq -R -r -n --rawfile k "$d/kpat" 2>/dev/null '($k | split("\n") | map(select(length > 0))) as $ids	1	2,5	Finds the result of the last koto next tick before the window: a failure leaves it empty, so that tick's call and result aren't added and the cut is computed from the window alone.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	if [ "$s" -gt 1 ] && [ -n "$(head -n "$((s - 1))" "$t" | jq -R -n 2>/dev/null 'first(inputs | (fromjson? // null)	1	2,5	Asks whether a user line comes before the window: a failure gives no answer, so the window's first user line is taken as the session's first, and the cut is still computed and sent.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
skills/coordinate/scripts/cut-capture.sh	grep -F '"tool_use"' "$1" 2>/dev/null | jq -r -n --rawfile t /dev/stdin --argjson ft "$FILE_TOOLS" '	1	2,5	Lists the file paths the interval's calls name, for the reread count: a transcript grep or jq can't read gives no paths, so the cut reports fewer rereads rather than none sent, as the full read did before.	DESIGN-coordinator-succession-context-breakdown.md (the cut capture gates send each cut once)
# cut-capture.sh's crash path, under the gate's stale check and niwa's reap.
# cmd_gate and cmd_reap discard every stream of what they run, so a tool's
# text here has no reader either. Each failure below sends nothing, or sends
# the crash with less context, and never sends one twice.
skills/coordinate/scripts/cut-capture.sh	head -n 1 "$1" | jq -r 'if type == "object" then (.execution_dir // "" | strings) else "" end' 2>/dev/null	1	5	A log header jq can't parse names no execution directory: the caller takes it as empty, every path in the crash record stays private, and the crash is still sent.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
skills/coordinate/scripts/cut-capture.sh	lin=$(jq -r '.lineage // "" | strings' "$d/driver.meta" 2>/dev/null) || lin=""	1	2,5	A driver record jq can't open or parse gives no lineage: the next line checks it against the id pattern, and the crash is sent without one.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
skills/coordinate/scripts/cut-capture.sh	last=$("$KOTO" context get "$s" "$STALE_KEY" </dev/null 2>/dev/null) || last=""	1	non-zero	A run with no stale-check stamp yet, the usual first pass, or one koto can't read: either way the check runs now, and its sends go through the ledger, so an extra pass sends nothing twice.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
skills/coordinate/scripts/cut-capture.sh	"$KOTO" context add "$s" "$STALE_KEY" --from-file "$d/stamp" </dev/null >/dev/null 2>&1 || return 0	1	non-zero	A stamp that can't be written skips this pass, so a koto that can't write is never walked across every live run on each gate; the next gate tries again.	DESIGN-coordinator-succession-context-breakdown.md (a session that dies still gets its record)
# review-level.sh's local rules read: outside a git repository there is no
# default-branch tip or merge-base to read the local file at.
skills/work-on/scripts/review-level.sh	if git rev-parse --git-dir >/dev/null 2>&1; then	1	128	Repository predicate: outside a git repository there is no commit to read the local rules file at, so the shipped rules apply alone and the stored copy's header says `# repo-local rules: none` with `rules_commit` `none`, which names the case git's text would.	DESIGN-shirabe-review-level-by-risk.md (Decision 2: an additive local file read from the default-branch tip)
# review-level.sh report: each read below falls back to a `-` in the session's row, or to the report's exit 2, when the session's record can't be read.
skills/work-on/scripts/review-level.sh	[ "$(jq -nr --arg d "$1" '$d | strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d") == $d' 2>/dev/null)" = true ]	1	5	Date predicate: jq's strptime error on a date that is not a calendar date is the predicate's false, and report then refuses the --since value with its own usage message naming it.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	if sdir=$(koto session dir "$s" 2>/dev/null) && [ -n "$sdir" ]; then	1	non-zero	A session koto can't place has no state log to read: its row's started and issue columns stay -, and --since keeps a session whose start is unknown.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	started=$(jq -Rrn 'first(inputs) | fromjson? | .created_at // empty | strings' "$log" 2>/dev/null)	1	2,5	A state log whose first line is JSON but not an object makes jq exit 5 (a first line that is not JSON at all already gives an empty start, through fromjson?), and one jq can't open exits 2: either way the row's started column stays -, and --since keeps a session whose start is unknown.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	out=$(jq -r "$VERDICT_COUNTS_JQ" "$WORK/verdicts" 2>/dev/null)	1	2,5	A verdict ledger jq can't read gives no counts: the row's blocking, light_blocking and blocking_security columns keep their - defaults.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	terminal=$(koto status "$s" 2>/dev/null \	1	non-zero	A session koto can't report on has no terminal state to name: the jq after it reads nothing and the row's terminal column stays -.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	| jq -r 'if .is_terminal == true then (.current_state // "-" | tostring) else "-" end' 2>/dev/null)	1	2,5	A status jq can't parse names no terminal state: the row's terminal column stays -.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	fix_round=$(jq -r '.round // empty | tostring' "$WORK/fix_round" 2>/dev/null)	1	2,5	A fix-round record jq can't read gives no round: the row's fix_round column stays -.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	nlines=$(jq -r '.lines // empty | tostring' "$WORK/facts_r" 2>/dev/null)	1	2,5	A facts record jq can't read gives no line count: the row's lines column stays -.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	nfiles=$(jq -r '.files // empty | tostring' "$WORK/facts_r" 2>/dev/null)	1	2,5	A facts record jq can't read gives no file count: the row's files column stays -.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	final=$(jq -Rrn "$REPORT_DEFS"' [inputs | fromjson? | select(type == "object")] | final_level' "$WORK/ledger" 2>/dev/null)	1	3,5	The read only decides whether the light audit runs; the row's final column comes from the report's own read. report creates the ledger file before it reads koto, empty when there is no ledger, and fromjson? drops lines that aren't JSON while the valid ones still count, so ordinary input never fails. Only a defect in the report's definitions (exit 3 if they don't compile, 5 at run time) leaves final empty: the audit is skipped and the row's audit column keeps its - default.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	if out=$(koto decisions list "$s" --format v1 --kind verdict 2>/dev/null); then	1	non-zero	The else branch says on stderr that the session's light-audit decisions could not be listed, and report exits 2.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/work-on/scripts/review-level.sh	out=$(printf '%s\n' "$out" | jq -r "$AUDIT_JQ" 2>/dev/null)	1	2,5	Decisions jq can't read give no audit result: the case after it takes anything but pending, no-miss or miss as unreadable, and report exits 2.	DESIGN-shirabe-review-level-by-risk.md (Decision 5: reading the light share and the light blocking rate)
skills/execute/scripts/held/held-adopt.sh	ORIGIN=$(git remote get-url origin 2>/dev/null) || ORIGIN=""	1	2	A checkout with no origin remote names no repository to adopt in, so the script prints adopted=none and changes nothing.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	HEAD=$(git symbolic-ref --quiet --short HEAD 2>/dev/null) || HEAD=""	1	1	A detached head names no branch a pull request could be on, so the script prints adopted=none and changes nothing.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	"$KOTO" context exists "$SESSION" held_adopted </dev/null >/dev/null 2>&1	1	1	Exit 1 is the key being absent, the case that goes on to adopt; the case statement after it fails every other status with a message naming the session.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	printf '%s' "$1" | "$KOTO" context add "$SESSION" held_adopted >/dev/null 2>&1 \	1	non-zero	A failed write stops the script through failed, which names the session and the key it could not record.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	USER_JSON=$(gh api user </dev/null 2>/dev/null) || failed "gh api user failed"	1	non-zero	A failed login read stops the script through failed with a message naming the call, before anything is written.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	LOGIN=$(jq -r 'if type == "object" then (.login // "") else "" end' <<<"$USER_JSON" 2>/dev/null) \	1	non-zero	A login reply that is not a JSON object stops the script through failed, which says so, before anything is written.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-adopt.sh	H=$(gh pr view "$n" --repo "$r" --json headRefName </dev/null 2>/dev/null | jq -r '.headRefName // ""') \	1	non-zero	A failed read of an indexed pull request stops the script through failed, which names the read, and an empty head is refused on the next line.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-take.sh	elif "$KOTO_CMD" context exists "$SESSION" work/held_keep >/dev/null 2>&1; then	1	1,2	Existence probe for the keep mark before a ready take clears it: exit 1 is the usual no-mark answer and skips the remove; any other status goes on to the remove, whose failure stops the script through failed naming the session.	DESIGN-fleet-held-pull-request.md (Decision 3: Reading a holder, opening early, settling a race)
skills/execute/scripts/held/held-take.sh	"$KOTO_CMD" context remove "$SESSION" work/held_keep >/dev/null 2>&1 \	1	non-zero	A failed remove stops the script through failed, which names the session and says to check that its store can write, so the dropped text is replaced by a message naming the call.	DESIGN-fleet-held-pull-request.md (Decision 3: Reading a holder, opening early, settling a race)
skills/work-on/scripts/run-cascade.sh	! git cat-file -e "HEAD:./$plan" 2>/dev/null || return 1	1	128	Tests whether HEAD still holds the PLAN; exit 128 is the PLAN being gone, the case that goes on to resume a finished cascade, and a PLAN still present returns 1 so the caller reports it missing in its own words.	DESIGN-roadmap-held-pull-request.md (Decision 2: how the held branch is kept current)
skills/work-on/scripts/run-cascade.sh	sha=$(git log -1 --format=%H -- "$plan" 2>/dev/null) || return 1	1	non-zero	Finds the commit that deleted the PLAN; a failed read returns 1, and the caller says the PLAN is missing, so nothing is resumed on an unread history.	DESIGN-roadmap-held-pull-request.md (Decision 2: how the held branch is kept current)
skills/execute/scripts/held/held-own.sh	BASE=$(printf '%s' "$REPO_JSON" | jq -r 'if type == "object" then (.default_branch // "") else "" end' 2>/dev/null) \	1	non-zero	A repository reply that is not a JSON object ends the lookup through read_error, which says so and prints the next= retry line.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-own.sh	LOGIN=$(printf '%s' "$USER_JSON" | jq -r 'if type == "object" then (.login // "") else "" end' 2>/dev/null) \	1	non-zero	A login reply that is not a JSON object ends the lookup through read_error, which says so and prints the next= retry line.	DESIGN-fleet-held-pull-request.md (Phase 2: Ownership on the record, no tool content written)
skills/execute/scripts/held/held-lib.sh	git check-ref-format --branch "$name" >/dev/null 2>&1 || return 0	1	non-zero	A name git refuses is the case this predicate exists to find: held_branch_bad returns 0 (bad), and held_branch_check prints the next= line naming a branch to use and returns 2. Its stderr would only repeat that the name is invalid.	DESIGN-fleet-held-pull-request.md (Decision 7: the branch is named from the work)
skills/execute/scripts/held/held-lib.sh	blob=$(gh api --method GET "repos/$slug/contents/$path?ref=$branch" --jq .sha </dev/null 2>/dev/null) \	1	non-zero	A failed read of the file's current blob ends hl_contents_commit with exit 2 and a message naming the file and the branch, before any write; a reply that is no sha is refused the same way on the next line.	DESIGN-fleet-held-pull-request.md (Decision 5: Replacing marker and body ownership, old pull requests, CI staging)
skills/execute/scripts/held/held-open.sh	git check-ref-format --branch "$BRANCH" >/dev/null 2>&1 \	1	non-zero	A name git refuses stops the script through fail before any git or gh call, with a next= line naming a work-named branch to pass. Its stderr would only repeat that the name is invalid.	DESIGN-fleet-held-pull-request.md (Decision 3: reading a holder, opening early, settling a race)
skills/execute/scripts/held/held-open.sh	| .number' 2>/dev/null) || fail "gh pr list returned something that is not a list of pull requests" 2 "$NEXT_RETRY"	1	non-zero	A pull request list jq cannot read stops the pending recovery through fail, which says the reply was not a list and prints the next= retry line, before anything is written.	DESIGN-fleet-held-pull-request.md (Decision 3: reading a holder, opening early, settling a race)
skills/execute/scripts/held/held-open.sh	DEF=$(printf '%s' "$REPO_JSON" | jq -r 'if type == "object" then (.default_branch // "") else "" end' 2>/dev/null)	1	non-zero	A repository reply jq cannot read leaves the default branch empty, which hl_valid_branch refuses on the next line: the script stops through fail naming the repository, with the next= retry line, before anything is written.	DESIGN-fleet-held-pull-request.md (Decision 3: reading a holder, opening early, settling a race)
skills/execute/scripts/held/held-take.sh	put() { printf '%s' "$2" | "$KOTO_CMD" context add "$SESSION" "$1" >/dev/null 2>&1; }	1	non-zero	Every caller checks the exit: store and the work/held_pr write stop the take with held=failed and a next= line naming the session koto couldn't write; failed() is already stopping and adds only its own record. koto's stderr would repeat that the write failed.	DESIGN-fleet-held-pull-request.md (Decision 4: one pull request from the first step to merge)
skills/execute/scripts/held/held-take.sh	REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner </dev/null 2>/dev/null) \	1	non-zero	A repository gh can't read stops the take through failed, which records held=failed and prints a next= line saying to check gh auth status and the network; nothing is opened.	DESIGN-fleet-held-pull-request.md (Decision 4: one pull request from the first step to merge)
skills/execute/scripts/held/held-take.sh	BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) && [ "$BRANCH" != HEAD ] \	1	non-zero	A branch git can't read stops the take through failed, which records held=failed and prints a next= line saying to check out the work's branch; nothing is opened.	DESIGN-fleet-held-pull-request.md (Decision 4: one pull request from the first step to merge)
skills/scope/scripts/publish-scoping-pr.sh	git rebase --abort >/dev/null 2>&1 || true	1	non-zero	The rebase onto origin's held branch already failed and said why on stderr; the abort only undoes it, and the publish stops through fail scope:push with a next= line saying to rebase by hand. An abort that fails leaves the rebase in progress, which that next= line's manual rebase meets first.	DESIGN-fleet-held-pull-request.md (Decision 4: one pull request from the first step to merge)
skills/coordinate/scripts/state-holding.sh	jq -e '.holdings | type == "array"' "$T/parsed.json" >/dev/null 2>&1 || lib_die2 "the record's Holdings can't be read"	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	"$GIT" init -q --bare --template= "$gd" >/dev/null 2>&1 || return 1	1	1	Builds a scratch bare repository for the push; git's text is dropped and any failure returns 1, which the push act reports as a failed act with its own message and the unit stays kept.	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	"$KOTO" context get "$SESSION" coord/teardown_answer.json >"$T/answer.json" 2>/dev/null \	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	&& jq -e --arg i "$INSTANCE" '.answer == "held" and .instance == $i' "$T/answer.json" >/dev/null 2>&1 \	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	&& jq -e --arg t "$TOPIC" 'type == "object" and .worker == $t' "$T/row.json" >/dev/null 2>&1 \	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	(cd "$ROOT" && "$NIWA" list --json </dev/null) >"$T/list.json" 2>/dev/null \	1	1	Reads niwa's instance list for the lineage test; niwa's text is dropped and any failure takes the lineage refusal path, which names the unreadable list and gives the unit no act.	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	oid=$(jq -r 'select(.state == "MERGED") | .mergeCommit.oid // empty' <<<"$st" 2>/dev/null)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	"$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1	1	1,2	Existence probe for the unit's file list: exit 1 is the expected 'no list recorded' answer and any other status is taken as unreadable, which ends the act as a could-not-check (exit 5) with no further act.	shirabe#2849
skills/coordinate/scripts/teardown-act.sh	0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" >"$T/uf" 2>/dev/null || cannot_check "the unit's file list can't be read" ;;	1	1,2	Reads the unit's file list once the probe says it exists; koto's text is dropped and a failed read ends the act as a could-not-check with its own message, so nothing is committed or removed on a guess.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	"$KOTO" context add "$SESSION" "coord/teardown_defect/$SAN.json" --from-file "$T/defect.json" >/dev/null 2>&1 \	1	1	Stores a small marker row; koto's text is dropped and a failed store is reported with the script's own message (a defect row or the could-not-check count) and the pass ends, so nothing is silently lost.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	"$KOTO" context add "$SESSION" "coord/teardown_retry/$SAN.json" --from-file "$T/retry.new" >/dev/null 2>&1 \	1	1	Stores a small marker row; koto's text is dropped and a failed store is reported with the script's own message (a defect row or the could-not-check count) and the pass ends, so nothing is silently lost.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	"$KOTO" context get "$SESSION" "coord/teardown_retry/$SAN.json" >"$T/retry.json" 2>/dev/null || : >"$T/retry.json"	1	1	Reads the stored could-not-check count; no stored row is the normal first-time case and yields an empty file, read as a count of zero.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	&& DROW=$("$KOTO" context get "$SESSION" "coord/teardown_defect/$SAN.json" 2>/dev/null) \	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	&& [ "$(jq -r '.fingerprint // ""' <<<"$DROW" 2>/dev/null)" = "$(fingerprint "$T/answer.json")" ]; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	&& [ "$(jq -r '.key // ""' <<<"$row" 2>/dev/null)" = "$key" ]; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	&& jq -e --arg t "$TOPIC" 'type == "object" and .worker == $t' "$T/row.json" >/dev/null 2>&1 \	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	(cd "$ROOT" && "$NIWA" list --json </dev/null) >"$T/list.json" 2>/dev/null || lineage_fail "niwa list could not be read"	1	1	Reads niwa's instance list for the lineage test; niwa's text is dropped and any failure takes the lineage refusal path, which names the unreadable list and gives the unit no act.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	CNT=$(jq -r '.count // 0' "$T/retry.json" 2>/dev/null) || CNT=0	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	LASTP=$(jq -r '.pass // ""' "$T/retry.json" 2>/dev/null) || LASTP=""	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	else verdict(.removal_answer; "niwa kept the instance: \((.reason // "no reason") | clean)") end' "$T/out" >"$T/verdict" 2>/dev/null	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	fingerprint() { jq -S -c '[.answer, .reason, .losses, .checks]' "$1" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	if ! "$KOTO" context get "$SESSION" coord/teardown_judgment.json >"$T/judgment.json" 2>/dev/null \	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	if row=$("$KOTO" context get "$SESSION" "coord/teardown_defect/$SAN.json" 2>/dev/null) \	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	|| ! jq -e --arg i "$INSTANCE" 'type == "object" and .instance == $i and (.accounted | type == "array")' "$T/judgment.json" >/dev/null 2>&1; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-ask.sh	printf '%s\n' "$(jq -nc --arg w "niwa printed nothing for the removal question (status $QRC): $(tail -n 1 "$T/qerr" 2>/dev/null | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" '{answer: "could-not-check", why: $w, checks: []}')" >"$T/qverdict"	1	1	The last line of niwa's stderr is only quoted, capped, in the reason for a removal question niwa printed nothing for; an unreadable capture leaves the quote empty while the reason still carries the exit status, and the unit is kept as could-not-check either way.	shirabe#2882
skills/coordinate/scripts/teardown-defect.sh	"$KOTO" context add "$SESSION" "$ROWKEY" --from-file "$T/row.json" >/dev/null 2>&1 || die2 "cannot store the defect row"	1	1	Stores a small marker row; koto's text is dropped and a failed store is reported with the script's own message (a defect row or the could-not-check count) and the pass ends, so nothing is silently lost.	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	PX=$(printf '%s' "$EV" | jq -r '.fields.pass_exit // ""' 2>/dev/null | tr -cd 'A-Za-z0-9_-' | cut -c1-12)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	TOPIC=$("$KOTO" context get "$SESSION" teardown_topic 2>/dev/null) || TOPIC=""	1	1	Reads the teardown topic from the session; a missing key is expected on a first call and leaves TOPIC empty, which the script then reports as the unresolved topic in its own defect entry.	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	WHY=$("$KOTO" context get "$SESSION" coord/teardown_confirm.json 2>/dev/null | jq -r '.reason // ""' 2>/dev/null | clean 300)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	WHY=$("$KOTO" context get "$SESSION" teardown_handoff 2>/dev/null | sed -n '/^reason /{s///p;q;}' | clean 300)	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	WHY=$(printf '%s' "$EV" | jq -r '.fields.pass_last // ""' 2>/dev/null | clean 300)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-defect.sh	if ROW=$("$KOTO" context get "$SESSION" "$ROWKEY" 2>/dev/null) && [ "$(jq -r '.key // ""' <<<"$ROW" 2>/dev/null)" = "$KEY" ]; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	"$KOTO" context add "$SESSION" "coord/teardown_kept/$SAN.json" --from-file "$T/kept.json" >/dev/null 2>&1 || :	1	1	Stores the kept-unit fingerprint that stops the same kept entry being written again; a failed store is expected to cost only a repeated entry on a later pass, and the entry itself was already recorded above.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	"$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1	1	1,2	Existence probe for the unit's file list: exit 1 is the expected 'no list recorded' answer and any other status is taken as unreadable, handled by the caller as an unproven claim (the unit is left kept), not as absence.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	"$KOTO" context get "$SESSION" coord/teardown_answer.json >"$T/held.json" 2>/dev/null || incomplete "the stored answer could not be read"	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" 2>/dev/null >"$T/unit_files" || UF_OK=0 ;;	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	if [ "$("$KOTO" context get "$SESSION" "coord/teardown_kept/$SAN.json" 2>/dev/null | jq -r '.fingerprint // ""' 2>/dev/null)" != "$fp" ]; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	oid=$(jq -r 'select(.state == "MERGED") | .mergeCommit.oid // empty' <<<"$st" 2>/dev/null)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	ph=$(jq -r '.headRefOid // empty' <<<"$st" 2>/dev/null)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	rowbranch=$(jq -r '.branch // ""' "$T/row.json" 2>/dev/null)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	rowrepo=$(jq -r '.repo // ""' "$T/row.json" 2>/dev/null)	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	"$KOTO" context add "$SESSION" "coord/teardown_unchecked/$san.json" --from-file "$T/unchecked.json" >/dev/null 2>&1 \	2	1	Stores the pass's own could-not-check count; koto's text is dropped and a failed store is reported with the script's own message, and the pass still ends without acting, so a lost count only delays the defect.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	"$KOTO" context exists "$SESSION" "coord/teardown_unchecked/$san.json" >/dev/null 2>&1 || return 0	1	1,2	Existence probe for the could-not-check count before a reset: no count is the normal case and needs no reset, and an unreadable store leaves the count as it was, which can only bring the defect sooner.	shirabe#2849
skills/coordinate/scripts/teardown-pass.sh	cnt=$("$KOTO" context get "$SESSION" "coord/teardown_unchecked/$san.json" 2>/dev/null | jq -r '.count // 0' 2>/dev/null) || cnt=0	1	1,2,5	Reads the stored could-not-check count; no stored row is the normal first-time case and reads as zero, and the pass ends without acting whatever the count.	shirabe#2849
skills/coordinate/scripts/teardown-row-gate.sh	TOPIC=$("$KOTO" context get "$2" teardown_topic 2>/dev/null) || exit 2	1	1	Reads the teardown topic from the session; a missing or unreadable key exits 2 with no row-gate answer, so the caller refuses to proceed.	shirabe#2849
skills/coordinate/scripts/unit-files.sh	"$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1 || RC=$?	1	1,2	Existence probe for the unit's file list: exit 1 is the expected 'no list recorded' answer and any other status is taken as unreadable, handled by the caller as an unproven claim (the unit is left kept), not as absence.	shirabe#2849
skills/coordinate/scripts/unit-files.sh	0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" >"$T/old" 2>/dev/null || fail "the unit's file list can't be read" ;;	1	1,2	Reads a key the coordinator stored; a missing or unreadable key takes the script's own fallback, which names the thing that could not be read and ends the pass without acting.	shirabe#2849
skills/coordinate/scripts/unit-files.sh	jq -e --argjson l "$PR_LIMIT" 'type == "array" and length < $l and all(.[]; ((.files // []) | length) < 100)' "$T/prs" >/dev/null 2>&1 \	1	1,5	Tests that the pull requests GitHub listed fill neither cap; jq's text is dropped and any failure, a full page or input that is not a list, ends the script with exit 2 and its own message, so the pass calls nothing scratch on a list that may be cut short.	shirabe#2849
skills/coordinate/scripts/state-holding.sh	if jq -e --arg t "$TOPIC" 'any(.holdings[]; .worker == $t)' "$T/parsed.json" >/dev/null 2>&1; then	1	1,2,5	Reads a field from JSON or a stored value this script or its caller wrote; unparseable or absent input yields an empty value or a failed test, and the caller treats that as the safe answer (no act, kept, or a named could-not-read refusal).	shirabe#2849
skills/coordinate/scripts/dispatch-worker.sh	"$KOTO" context get "$SESSION" "$OWED_KEY" </dev/null >"$WORK/owed.json" 2>/dev/null || return 1	1	non-zero	Reads the owed marker a launch left: absent is the normal answer for a dispatch that wasn't cut, and a store that can't be read takes the same path, a holding that reads `dispatched` with nothing to finish; the holding itself was read before this with its own refusal.	shirabe#2980
skills/coordinate/scripts/land-merge.sh	jq -nc --arg p "$REPO#$PR" --arg s "$SHA" '{landed: $p, sha: $s}' >"$MS.sent" 2>/dev/null \	1	1,2	Builds the marker that the `landed` event went out. Telemetry is best effort and the merge has landed whatever this says: a marker not written only means a run started again sends the event twice.	shirabe#2980
skills/coordinate/scripts/land-merge.sh	&& "$KOTO" context add "$SESSION" "$SENT_KEY" --from-file "$MS.sent" </dev/null >/dev/null 2>&1 || :	1	non-zero	Stores the marker that the `landed` event went out. Telemetry is best effort and the merge has landed whatever this says: a marker not stored only means a run started again sends the event twice.	shirabe#2980
skills/coordinate/scripts/land-merge.sh	"$KOTO" context get "$SESSION" "$SENT_KEY" </dev/null 2>/dev/null \	1	non-zero	Reads the marker that the `landed` event went out: no marker is the normal answer on a first run, and one that can't be read sends the event again rather than losing it.	shirabe#2980
skills/coordinate/scripts/land-merge.sh	| jq -e --arg p "$REPO#$PR" --arg s "$SHA" '.landed == $p and .sha == $s' >/dev/null 2>&1	1	1,2,4,5	Compares the `landed` marker with this merge: no marker, another merge's or one jq can't parse sends the event again rather than losing it.	shirabe#2980
skills/coordinate/scripts/land-merge.sh	&& jq -e --arg s "$SHA" '.state == "MERGED" and .headRefOid == $s' "$MS.live" >/dev/null 2>&1	1	1,2,4,5	Whether GitHub has the pull request merged at the verified head: an answer jq can't parse is not that, so the merge stays refused with exit 11 and the refusal the script already printed.	shirabe#2980
skills/coordinate/scripts/progress-view.sh	AUTH=$("$KOTO" context get "$SESSION" coord/authority_read.json </dev/null 2>/dev/null | jq -r '	1	1,2	Reads the authority baseline for a display line only: a run that hasn't written one yet (exit 1) and a key that can't be read both leave AUTH empty, so the view prints no Authority line. No step decides from it, and no grant is ever shown in its place.	DESIGN-coordinator-authority-on-resume.md (Decision 4: the record of what the run holds)
skills/execute/scripts/step-group.sh	koto context exists "$1" "$key" </dev/null >/dev/null 2>&1 || rc=$?	1	1,2	Existence probe for a child's hand-out record: exit 1 is the expected 'not handed out yet', and any other failure sends no session_opened event. The step is already handed out and printed by then, and next's output must not change over a cost event, so what is lost is one event.	shirabe#1425
skills/execute/scripts/step-group.sh	koto context add "$1" "$key" >/dev/null 2>&1 <<<"$stamp" || continue	1	non-zero	Stores a child's hand-out record before its session_opened event is sent: a failed write, or a here-string bash can't make, sends no event, since a later next couldn't tell it had been sent. The time is read on the line before, so a failing date still shows its error. The step is already handed out and printed by then, and next's output must not change over a cost event, so what is lost is one event.	shirabe#1425
skills/execute/scripts/step-group.sh	started() { ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }	1	1	A pid that has ended gives an empty start time, which differs from the one the lock recorded, so take_opened_lock replaces the lock as one whose holder is gone; where ps gives nothing for a live pid either, a lock written without a start time is held while any process has that pid, and one written with a start time is replaced though its holder may live. The lock only guards sending a child's session_opened event, so what can go wrong is an event not sent or sent twice, and next's output and exit code don't change.	shirabe#1425
skills/work-on/scripts/start-suite.sh	TOP=$(git rev-parse --show-toplevel 2>/dev/null) || TOP=""	1	128	A suite may run outside a repository. Its result then holds no commit and no content id, so it never counts as passed at HEAD.	shirabe#3498
skills/work-on/scripts/suite-start-lib.sh	[ -n "$key" ] || key=$(git rev-parse --show-toplevel 2>/dev/null) || key=$PWD	1	128	Outside a repository the lock is named for the present directory instead, which is as good a name.	shirabe#3498
```

## Running the scan

```text
scripts/check-tool-diagnostic-discards.sh                # scans <repo>/skills
scripts/check-tool-diagnostic-discards.sh PATH [PATH...] # scans files or directories
scripts/check-tool-diagnostic-discards.sh --enumeration FILE PATH
```

Exit 0 when the live sites and the records agree exactly, 1 on any finding, 2 on
a usage or environment error (including a temporary directory lost mid-run).
The `static-checks` job of `.github/workflows/ci-static.yml` runs it on
every PR touching `skills/`, this file, or the script.
