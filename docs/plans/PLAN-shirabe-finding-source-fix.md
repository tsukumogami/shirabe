---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: default
split_rationale: |
  Hard Constraint. The design lands its four phases as four pull requests in
  order, and steps 3 and 4 each wait on merges that change the same files:
  step 3 on tsukumogami/shirabe#2299 and the fixes for issues #2302 and
  #2333, all merged, and step 4 on tsukumogami/shirabe#2321. Steps 1 and 2 add only new files and
  can land before those merges, which one pull request couldn't do.
tracking_level: none
upstream: docs/designs/DESIGN-shirabe-finding-source-fix.md
milestone: "Closing a misbehavior finding at its source"
step_count: 4
---

# PLAN: Closing a misbehavior finding at its source

## Status

Active

The upstream design moves from Proposed to Planned with this plan. Nothing is
filed: this is a step plan at tracking level `none`, and each step lands as
its own pull request in shirabe.

## Scope Summary

A misbehavior finding becomes one GitHub issue labelled `misbehavior-finding`
in the run's host repository, written only by a new script,
`scripts/misbehavior.sh`. The session that misbehaved is asked where it
learned the wrong usage by a fixed, script-rendered message, and answers by
recording its own account as a koto judgment that the coordinator checks and
copies with a mark. `coordinate` gains a `misbehavior` event, a
`finding_facts` check state and four write states, plus a reconcile gap and a
close-out blocker; `work-on` answers asks from prose. A product close needs a
merged pull request in the source's own repository that removed the quoted
line. A stopgap never closes a finding; a local close or a dismissal needs a
person's recorded answer and is counted.

Every fix lands in the product, as a skill, tool, template, default or
document, with evidence that holds in a freshly set-up repository. That is
this plan's own requirement, and each step's check is written to show it.

## Decomposition Strategy

Walking skeleton, kept to the design's four phases, one step and one pull
request each, in the design's order. Step 1 is the read path end to end: from
a finding's issue and its audit comments, through the `misbehavior/1` library
and the product check, to a printed state and a window's share, run on
fixture issues behind a stubbed `gh`. Everything later writes or routes what
that reader decides. Step 2 adds the writer, the ask and the answer, so a
person can open a finding, trace it and see a local-only close refused by
hand. Step 3 puts the coordinate route in front of the script, and step 4
gives `/work-on` its answer step and adopters a guide.

Steps 1 and 2 add `scripts/misbehavior.sh` and its tests and change no
skill's behavior. Steps 3 and 4 change skill behavior: step 3 the coordinate
skill's template, scripts and references, step 4 the work-on skill's
SKILL.md.

Two limits the design states are carried as criteria on the steps that own
them. The person-gated local close and dismissal sit on step 2, which builds
`close --local` and `dismiss`. The GitHub-with-issues limit, and the
uncounted misbehavior nobody opens, sit on step 1, whose reader counts only
issues, and on step 2, whose `open` fails loudly where issues are disabled.
Step 3 carries two more that the coordinate route owns: a roadmap can close
with a finding still waiting on its fix, since the reconcile gap and the
close-out blocker list such a finding without holding it, and a stopgap rule
row ends only once a release holds the fix, not at the merge.

## Steps

### Step 1: misbehavior.sh read derives a finding's state and the window share from its issue

**Goal**: The reader crosses from GitHub to a printed answer: it finds findings by the `misbehavior-finding` label and the `misbehavior/1` body marker, rebuilds each record from its audit comments, re-runs the product check against the fix pull requests, and prints a finding's derived state or a window's share. It runs on fixture issues served by a stubbed `gh`: one finding closed by a product fix, one closed locally, one dismissed, one open, one with an edited body and one opened by a stranger.

**Acceptance Criteria**:

- [x] `misbehavior.sh read --finding <n> --json` on the product-closed fixture prints the record with its state re-derived as closed by product, and its close time is the fix's `merged_at`, not the issue's `closed_at`.
- [x] A further fixture, kept out of the window sets below, whose fix pull request merged but left the quoted line in the cited path doesn't read as closed by product, even with the GitHub issue itself closed.
- [x] A fixture whose body changed after its last audit comment is reported under `edited` and left out of every count; one whose first audit comment comes from an account without write access is reported under `foreign` and not counted.
- [x] `misbehavior.sh read --repo <fixture> --since <date> --until <date>` over the six fixtures prints `closed: 2`, `closed_product: 1`, `closed_local: 1`, `share_local: 0.5`, `dismissed: 1`, `share_dismissed` of one in three (0.33 to two places), `open: 1` and `bar: 0.25`, with the edited and stranger fixtures in neither `closed` nor `open`, and exits 1.
- [x] A second fixture set with three findings closed by product and one closed locally, and no dismissal, prints `share_local: 0.25` and exits 0; a window with nothing closed prints `share_local: null` and exits 0.
- [x] When the stubbed `gh` returns a rate limit, a result-cap hit or a truncated page, the read exits 2 and prints no partial count.
- [x] An issue that carries the `misbehavior/1` marker without the label is counted and reported under `unlabelled`.
- [x] `misbehavior.sh stopgaps` prints `keep=s<n> unreleased <owner/repo>` for a product-closed finding whose fix no published release holds, `keep=s<n> not-installed <owner/repo>` when a release holds it but the running version is older, `end=s<n>` once the fixture release list holds the merge commit and the running version is at or past that release, and `keep=s<n> local-close` for a locally closed finding.
- [x] Stated limit, carried for the milestone verdict: the record lives only in GitHub issues, so it works on GitHub hosts with issues enabled, and a misbehavior nobody opens as a finding appears in no count. The fixture sets' counts above come from their issues alone.

**Check**: From a clone, run the step's reader test with `PATH` set to put its stubbed `gh` first, then run `scripts/misbehavior.sh read --repo <fixture repo> --since 2026-12-01 --until 2026-12-28` the same way. Look for `closed: 2` and `share_local: 0.5` against `bar: 0.25` with exit 1, the edited fixture under `edited` and the stranger's under `foreign`.

**Dependencies**: None

**Files**: `scripts/misbehavior.sh`, the shared `misbehavior/1` jq library, the reader's tests and fixtures

### Step 2: a finding can be opened, asked, answered, traced and refused a local-only close by hand

**Goal**: The writer and session modes sit on top of step 1's reader. A person running `misbehavior.sh` opens a finding as a labelled issue, renders the fixed ask, has the asked session record its own account as a koto judgment, checks that account, traces its sources and stopgaps, records a fix, and closes only when the product check passes. It runs against a stubbed `gh` and a scratch koto home with two harness session ids, one asking and one answering.

**Acceptance Criteria**:

- [x] `misbehavior.sh open` prints `opened=<n>`, creates the `misbehavior-finding` label when the repository lacks it, titles the issue `[misbehavior] ...`, and step 1's `read --finding <n> --json` reads the new finding back as open.
- [x] An observation holding a home path, a control character or a private repository name is refused with `refused=scan <why>` and nothing reaches GitHub; a token-shaped string prints `refused=security`, and `open --security` writes nothing to GitHub.
- [x] A write made after the issue body or its last audit comment changed since the write's own read is refused, and the issue is left as it was.
- [x] `misbehavior.sh ask` prints the ask and `ask=sha256:<hex>`, where the digest is the sha256 of the printed ask bytes: the same finding gives the same digest every time, and another finding or a changed behavior line gives a different one. It refuses a behavior line that holds a Source form, a repository name or a file path.
- [x] `misbehavior.sh answer`, run in the answering session, records a koto judgment whose decider is that session and prints an `=== SOURCE ACCOUNT ===` block; slots holding a host path or a secret-shaped string are refused before anything is recorded.
- [x] `misbehavior.sh check`, run from the asking session, prints `mark=checked` for that block; it prints `mark=refused <why>` for an account recorded under the asking session's own harness when the ask wasn't a self-ask, for a block whose `ask` slot doesn't equal the digest of the ask recorded, and for a block whose digest doesn't match the stored judgment's reason.
- [x] `close --product --dry-run` exits 1 with `refused=stopgap-only` on a finding whose only recorded change is a brief stopgap, with `refused=no-merged-fix <seq>` when a product source has no merged fix, with `refused=path-untouched #<pr>` for a merged fix that didn't touch the cited path, with `refused=quote-unchanged #<pr>` for one that left the quoted line in place, and with `refused=unreviewed-fix #<pr>` on a self-opened finding whose fix nobody else approved; it exits 0 with `close=product merged_at=<time>`, the time equal to the fixture fix's merge time, once that fix merged in the source's repository, touched the cited path and removed the quoted line.
- [x] `misbehavior.sh reopen --reason <text>` on a locally closed finding appends a `reopened` record carrying that reason, a reason that fails the outward text scan is refused, and step 1's `read --finding <n> --json` reads the finding as open again.
- [x] Stated limit, carried for the milestone verdict: a finding may also close locally or be dismissed, but only on a person's recorded answer. `close --local --answer <id>` and `dismiss --answer <id>` exit 1 with `refused=local-needs-person` when the cited decision's decider isn't a person and `refused=answer-mismatch` when it doesn't answer the finding's latest question to a person or its choice isn't `local-close` for `close --local` or `dismiss` for `dismiss`; with a matching person's answer they succeed, and step 1's read counts the result under `closed_local` or `dismissed`. The milestone outcome names only the product close; this person-gated path stays and is counted.
- [x] Stated limit, carried for the milestone verdict: `open` against a repository with issues disabled exits non-zero, names the failure and records nothing, so findings are held only where GitHub issues are enabled.
- [x] The structure test fails when any script other than `misbehavior.sh` writes an issue carrying the `misbehavior-finding` label, or when anything other than its `answer` and `ask --record` modes calls `koto decisions record`.

**Check**: From a clone, run the step's functional test, which sets a scratch koto home and two harness session ids and puts a stubbed `gh` first on `PATH`. It runs `ask`, `answer` and `check`, then `close --product --dry-run`. Look for `mark=checked` on the answering session's block, `mark=refused` on the block recorded under the asking session's harness, and exit 1 with `refused=stopgap-only` on the stopgap-only fixture.

**Dependencies**: Step 1

**Files**: `scripts/misbehavior.sh`, its writer and session tests, the structure test

### Step 3: a coordinator ticked with event misbehavior asks, traces and refuses a local-only close

Starts on main after tsukumogami/shirabe#2299 and the fixes for #2302 and #2333 have merged. #2299 is a pull request, merged 2026-12-03. #2302 and #2333 are issues, each closed as completed by a merged pull request: #2302 by #2335 (merged 2026-12-01; it didn't change `reconcile-pass.sh`), and #2333 by #2350 (merged 2026-12-03; it changed `reconcile-pass.sh` among others). All three have merged, so the step branches from main as it stands.

**Goal**: The coordinate route sits in front of step 2's `scripts/misbehavior.sh`. A coordinator ticked at `wait` with `event: misbehavior` enters the check state `finding_facts`, whose action `finding-facts.sh` reads the finding's issue, checks any SOURCE ACCOUNT block it was handed, writes `coord/finding.json` and prints one sealed verdict that `coord-verdict.sh` routes to `finding_open`, `finding_ask`, `finding_trace`, `finding_close` or back to `wait`; each write state returns to `finding_facts`, so every write is confirmed by the next read of the issue. Workers' briefs say how to answer a `=== SOURCE ASK ===` message, their results carry the accounts they recorded, and the reconcile gate and roadmap close-out hold a finding that still owes a step. `misbehavior.sh` gains the two reader modes the coordinate checks call, `read --open` and `read --owed`. It runs on the compiled template in a scratch koto home under `$TMPDIR`, with stubbed harness session ids and a stubbed `gh` first on `PATH`.

**Acceptance Criteria**:

- [x] `coordinate.md`'s `wait` takes `misbehavior` in its `event` enum and a string field `finding`; its edge to `finding_facts` assigns `finding_input`, `finding_topic` and `finding_ref`, and every write state's edge back to `finding_facts` clears `finding_input`. `coordinate-template-structure_engine_test.sh` passes with `finding_facts` held to the check-state contract (no accepts block, its one command gate `coord-verdict.sh --state finding_facts` over its own capture) and `finding_open`, `finding_ask`, `finding_trace` and `finding_close` in the state set it pins.
- [x] `coord-verdict.sh` maps `finding-new` to 220, `ask-owed` 221, `ask-pending` 222, `account-in` 223, `ask-expired` 224, `fix-pending` 225, `closable` 226, `stopgap-live` 227, `settled` 228, `fix-in` 229 and `person-owed` 230, and `finding_facts` routes those and `refused` (62) and `unreadable` (172) along the edges the design's table names. `coord-verdict-table_test.sh` passes, with an arm for every word in the `finding_facts` group.
- [x] Over fixture issues behind the stubbed `gh`, `finding-facts.sh --session S` prints one sealed verdict per fixture and writes `coord/finding.json`. Where more than one row holds it prints the first in the design's order (`unreadable`, `refused`, `finding-new`, `account-in`, `fix-in`, `closable`, `stopgap-live`, `ask-expired`, `ask-owed`, `person-owed`, `ask-pending`, `fix-pending`, `settled`), so a fixture holding both an arrived block and an ask past its 24 hours reads `account-in`. It reads only records after the latest `reopened` record: a reopened fixture whose earlier question a person answered reads `ask-owed`, and its `coord/finding.json` carries no `person_answer`.
- [x] When the stubbed `gh` makes `misbehavior.sh read --finding` exit 2, `finding_facts` reads `unreadable`, goes to `wait`, and the step's output names the input `finding_input` held; an edited or foreign issue, or a block for another finding, reads `refused`.
- [x] With the clock stubbed, an `asked` record `sent` or `self` that no account answers reads `ask-pending` within 24 hours of its time and `ask-expired` past them; a `refused` or `worker_gone` ask reads `ask-expired` at once. A fixture whose latest `by: own` account at the highest asked level reads `told_by: brief`, names no product source and doesn't read `unknown` reads `ask-owed` for the next level up, and one with three levels asked doesn't.
- [x] `finding_open` takes `opened: filed | queued | refused`. A tick on a new observation runs `misbehavior.sh open`, adding `--subject-opens` when `finding_topic` is empty, and `filed` assigns the `opened=<n>` number to `finding`; ticking the same observation again files nothing, and the stubbed `gh` records one issue created. When the stubbed `gh` makes `open` fail, `queued` goes to `record` with a Deferrals row `misbehavior: <observed>` (`misbehavior: security` for a security-relevant one), and `closeout-read.sh` then reads `deferrals` on that row; a security-relevant one also raises a `shirabe question` to a person. `refused` goes to `wait`. A recurrence tick naming an existing issue runs `open --recurs <n>`: on a locally closed or dismissed fixture it appends a `reopened` record and the next read is `ask-owed`, and on a product-closed fixture it opens a new issue carrying `recurs: <owner/repo>#<n>`.
- [x] `finding_ask` takes `asked: sent | self | raised | refused | worker_gone`. On `ask-owed` it runs `misbehavior.sh ask --record` and writes the outcome with `misbehavior.sh asked`; on `person-owed` it raises a `shirabe question` with the options `local-close` and `dismiss` and writes `asked --to person --question <id>`, outcome `raised`. Once a person answers, `finding-facts.sh` writes `person_answer: {decision, choice}` into `coord/finding.json` from the question named in the latest `asked` record `to: person`. An answer whose decider isn't a person, or that answers an earlier question than that one, never reads `closable`.
- [x] `finding_trace` takes only `traced: written`, back to `finding_facts`, and reports `written` even when a `misbehavior.sh` write it ran printed `refused=`. On `account-in` it writes `misbehavior.sh account --block` and one `source` per product source the account names, none for a slot reading `unknown`, and one `stopgap` per correction already applied; on `ask-expired` it writes `account --reading`. A traced fixture naming no product source reads `person-owed` next, and one naming a product source with no fix reads `fix-pending`. On `fix-in` it writes one `misbehavior.sh fix` naming the pull request, and the next read is `closable` once that fix passes the product check, `fix-pending` while it doesn't.
- [x] A fixture whose only recorded change is a stopgap never reads `closable`, and `finding_close` running `misbehavior.sh close --product` on it anyway exits 1 with `refused=stopgap-only`, reported `closed: refused` and sent back to `finding_facts`; the finding stays open. On `closable` with a passing product fix, `close --product` closes it; with `person_answer.choice` `local-close` or `dismiss` it runs `close --local --answer <id>` or `dismiss --answer <id>`; a close that exits 2 reports `read_failed` and goes to `wait`.
- [x] A product-closed fixture whose `misbehavior.sh stopgaps` prints `end=s<n>` reads `stopgap-live`; `finding_close` runs `state-stored-set.sh --end s<n> --by <session>`, after which the row is gone and the finding reads `settled`. When `--end` refuses, it writes `misbehavior.sh stopgap --end-refused s<n> --why not-found|changed|write-failed`, reports `end_refused` and goes to `wait`, and `stopgaps` then prints `keep=s<n> end-refused`, so the finding no longer reads `stopgap-live`.
- [x] `misbehavior.sh read --open --repo R` lists the open findings and the product-closed ones whose stopgaps still print `end=`; `read --owed --opener <hash> --session S` lists each finding that opener opened with the step it owes, and exits 2 with no partial list when a read fails. Over the same fixtures, the step `read --owed` lists for a finding is the verdict `finding-facts.sh` prints for it with no tick input, and `read --owed` lists `closable` once a person's answer is in koto, with no tick.
- [x] `state-handover.sh --check` exits 1 with the gap `finding-owed #<n> <step>` for a fixture finding owing `ask-owed`, `ask-expired`, `person-owed`, `closable` or `stopgap-live`, its fix a `misbehavior` tick naming the finding; a finding at `ask-pending` or `fix-pending` raises no gap, and a failed read raises `findings-unread`.
- [x] `closeout-read.sh` reads `findings`, after `deferrals`, with the reason `finding-owed #<n> <step>`, also for a finding at `ask-pending`; `coord-verdict.sh` maps `findings` to 137 and `roadmap_close` routes it to `roadmap_blocked`.
- [x] `reconcile-pass.sh`'s sealed report carries the `misbehavior.sh read --open --repo <host>` result graded `measured`, and `coordinate-report.sh` ends with a `findings_open=<n>` line, `findings_open=0` for a run with none.
- [x] `render-brief.sh`'s Reporting section holds, for every worker, one paragraph saying a message headed `=== SOURCE ASK ===` is answered with `misbehavior.sh answer` and the block it prints is sent back, that the ask changes nothing about the work, and that the worker files no issue. `render-result.sh` prints one `source_account=<finding id> <decision id> sha256:<digest>` line per account the session recorded and none for a session with none. `render-brief_test.sh` and `render-result_engine_test.sh` pin both.
- [x] `SKILL.md` says under Ticking that a finding about any session's behavior goes through the `misbehavior` event and is never closed by a rule row or a brief line alone, and gains "Answering a source ask"; `references/loop.md` gains "A Misbehavior Finding" (when to send the event, the 24-hour bound, the told-by chain and the self-ask); `references/state-keys.md` gives the `misbehavior: <observed>` Deferrals form and how a stopgap rule row ends, and `state-schema_test.sh` passes with the schema unchanged; `rotation_end`'s directive asks the reasoning to name the open findings, with the state's structure unchanged.
- [x] `scripts/check-template-compat.sh` exits 0 at the step's head: `coordinate.compat.json`'s compat number is raised past its value at the step's base with the new fingerprint listed, and its `gate_scripts` digest is the one for the changed scripts the template's gates and actions reach, `finding-facts.sh` now among them.
- [x] `misbehavior-structure_test.sh` still passes, so no coordinate script writes an issue carrying the `misbehavior-finding` label or records a `source ask` or `source account` judgment; `skills/coordinate/evals/evals.json` gains scenarios for the `misbehavior` route, with ids after the highest at the step's base; and no `skills/work-on/` file changes.
- [x] Stated limit, carried for the milestone verdict: a roadmap can close with a finding still waiting on its fix or on a person's answer. A fixture finding at `fix-pending` raises no `finding-owed` gap and doesn't hold the `findings` blocker; it stays open in its issue and counts in `findings_open=`.
- [x] Stated limit, carried for the milestone verdict: a stopgap rule row ends only once a published release holds the fix and the running version is at or past it, not at the merge. A product-closed fixture whose fix no release holds prints `keep=s<n> unreleased <owner/repo>`, reads `settled` rather than `stopgap-live`, and its rule row stays.

**Check**: From a clone, run `skills/coordinate/scripts/coordinate-finding_engine_test.sh`, which compiles the template into a scratch koto home under `$TMPDIR`, sets stubbed harness session ids and puts a stubbed `gh` first on `PATH`, then ticks a coordinator at `wait` with `event: misbehavior` on a new observation and on each fixture finding. Look for the session log passing `finding_facts`, `finding_open`, `finding_ask`, `finding_trace` and `finding_close`, exit 1 with `refused=stopgap-only` on the stopgap-only fixture's close, `state-handover.sh --check` exiting 1 with `finding-owed #<n> ask-owed`, and `closeout-read.sh` reading `findings` on that same `ask-owed` fixture. Then run `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md` and look for exit 0.

**Dependencies**: Step 2

**Files**: `skills/coordinate/koto-templates/coordinate.md` and `coordinate.compat.json`, the new `skills/coordinate/scripts/finding-facts.sh`, the coordinate scripts the Implementation Sequence lists for step 3 with `coordinate-report.sh` and `reconcile-report.sh` (which builds the sealed reconcile report that carries the `read --open` result), `scripts/misbehavior.sh`'s `read --open` and `read --owed` and the shared `misbehavior/1` jq library, `SKILL.md`, `references/loop.md` and `references/state-keys.md`, the new `coordinate-finding_engine_test.sh`, the changed scripts' own tests and the reader's tests for the two new modes, the template guard tests and fixtures, and the skill's eval scenarios

### Step 4: a work-on run answers a source ask, and adopters get a guide to findings

Starts only after tsukumogami/shirabe#2321 has merged, rebased on main after it: a `/work-on` run answers a source ask without ticking, a run with no coordinator opens, asks itself and traces its own finding, and a guide under `docs/guides/` tells adopters what a finding is, how to report one and how to read the share.

## Implementation Sequence

The steps run in order. Step 1 can start at once, and step 2 follows it;
neither touches a file that exists on main today.

Step 3 starts only after tsukumogami/shirabe#2299 and the fixes for issues
#2302 and #2333 have merged, and its branch starts from main after them; all
three have. It changes
`skills/coordinate/koto-templates/coordinate.md`, `references/loop.md`,
`references/state-keys.md`, `SKILL.md`, `render-brief.sh`,
`render-result.sh`, `coord-verdict.sh`, `closeout-read.sh`,
`reconcile-pass.sh`, `state-handover.sh` and `state-stored-set.sh`, files
those changes also touched: pull request #2299 changed `state-keys.md`,
`state-handover.sh`, `state-stored-set.sh` and `standing-provenance.sh`;
#2302 was closed by pull request #2335, which changed `SKILL.md`,
`progress-view.sh` and `requires.tsv` among others, but not
`reconcile-pass.sh`; and #2333 was closed by pull request #2350, which
changed `reconcile-pass.sh` among others. Step 4 starts only
after tsukumogami/shirabe#2321 has merged, since it adds two subsections after
the Decision Capture section that pull request changes, rebased on main after
it.

After each of those merges, the step it gates re-reads `coordinate.md`,
`render-brief.sh`, `standing-provenance.sh`, `state-keys.md`,
`state-handover.sh`, `reconcile-pass.sh`, `closeout-read.sh` and
`skills/work-on/SKILL.md`, along with every other file in its list above,
before it builds, so it
starts from the merged text rather than the text this plan was written
against.

The plan's owner details step 3 once step 2's work reaches its terminal, and
step 4 once step 3's does, each in a commit that touches only this plan.
