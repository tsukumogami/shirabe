---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: default
split_rationale: |
  Hard Constraint. The design lands its four phases as four pull requests in
  order, and steps 3 and 4 each wait on merges of open pull requests that
  change the same files: step 3 on tsukumogami/shirabe#2299, #2302 and #2333,
  step 4 on tsukumogami/shirabe#2321. Steps 1 and 2 add only new files and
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

## Steps

### Step 1: misbehavior.sh read derives a finding's state and the window share from its issue

**Goal**: The reader crosses from GitHub to a printed answer: it finds findings by the `misbehavior-finding` label and the `misbehavior/1` body marker, rebuilds each record from its audit comments, re-runs the product check against the fix pull requests, and prints a finding's derived state or a window's share. It runs on fixture issues served by a stubbed `gh`: one finding closed by a product fix, one closed locally, one dismissed, one open, one with an edited body and one opened by a stranger.

**Acceptance Criteria**:

- [ ] `misbehavior.sh read --finding <n> --json` on the product-closed fixture prints the record with its state re-derived as closed by product, and its close time is the fix's `merged_at`, not the issue's `closed_at`.
- [ ] A further fixture, kept out of the window sets below, whose fix pull request merged but left the quoted line in the cited path doesn't read as closed by product, even with the GitHub issue itself closed.
- [ ] A fixture whose body changed after its last audit comment is reported under `edited` and left out of every count; one whose first audit comment comes from an account without write access is reported under `foreign` and not counted.
- [ ] `misbehavior.sh read --repo <fixture> --since <date> --until <date>` over the six fixtures prints `closed: 2`, `closed_product: 1`, `closed_local: 1`, `share_local: 0.5`, `dismissed: 1`, `share_dismissed` of one in three (0.33 to two places), `open: 1` and `bar: 0.25`, with the edited and stranger fixtures in neither `closed` nor `open`, and exits 1.
- [ ] A second fixture set with three findings closed by product and one closed locally, and no dismissal, prints `share_local: 0.25` and exits 0; a window with nothing closed prints `share_local: null` and exits 0.
- [ ] When the stubbed `gh` returns a rate limit, a result-cap hit or a truncated page, the read exits 2 and prints no partial count.
- [ ] An issue that carries the `misbehavior/1` marker without the label is counted and reported under `unlabelled`.
- [ ] `misbehavior.sh stopgaps` prints `keep=s<n> unreleased <owner/repo>` for a product-closed finding whose fix no published release holds, `keep=s<n> not-installed <owner/repo>` when a release holds it but the running version is older, `end=s<n>` once the fixture release list holds the merge commit and the running version is at or past that release, and `keep=s<n> local-close` for a locally closed finding.
- [ ] Stated limit, carried for the milestone verdict: the record lives only in GitHub issues, so it works on GitHub hosts with issues enabled, and a misbehavior nobody opens as a finding appears in no count. The fixture sets' counts above come from their issues alone.

**Check**: From a clone, run the step's reader test with `PATH` set to put its stubbed `gh` first, then run `scripts/misbehavior.sh read --repo <fixture repo> --since 2026-12-01 --until 2026-12-28` the same way. Look for `closed: 2` and `share_local: 0.5` against `bar: 0.25` with exit 1, the edited fixture under `edited` and the stranger's under `foreign`.

**Dependencies**: None

**Files**: `scripts/misbehavior.sh`, the shared `misbehavior/1` jq library, the reader's tests and fixtures

### Step 2: a finding can be opened, asked, answered, traced and refused a local-only close by hand

**Goal**: The writer and session modes sit on top of step 1's reader. A person running `misbehavior.sh` opens a finding as a labelled issue, renders the fixed ask, has the asked session record its own account as a koto judgment, checks that account, traces its sources and stopgaps, records a fix, and closes only when the product check passes. It runs against a stubbed `gh` and a scratch koto home with two harness session ids, one asking and one answering.

**Acceptance Criteria**:

- [ ] `misbehavior.sh open` prints `opened=<n>`, creates the `misbehavior-finding` label when the repository lacks it, titles the issue `[misbehavior] ...`, and step 1's `read --finding <n> --json` reads the new finding back as open.
- [ ] An observation holding a home path, a control character or a private repository name is refused with `refused=scan <why>` and nothing reaches GitHub; a token-shaped string prints `refused=security`, and `open --security` writes nothing to GitHub.
- [ ] A write made after the issue body or its last audit comment changed since the write's own read is refused, and the issue is left as it was.
- [ ] `misbehavior.sh ask` prints the ask and `ask=sha256:<hex>`, where the digest is the sha256 of the printed ask bytes: the same finding gives the same digest every time, and another finding or a changed behavior line gives a different one. It refuses a behavior line that holds a Source form, a repository name or a file path.
- [ ] `misbehavior.sh answer`, run in the answering session, records a koto judgment whose decider is that session and prints an `=== SOURCE ACCOUNT ===` block; slots holding a host path or a secret-shaped string are refused before anything is recorded.
- [ ] `misbehavior.sh check`, run from the asking session, prints `mark=checked` for that block; it prints `mark=refused <why>` for an account recorded under the asking session's own harness when the ask wasn't a self-ask, for a block whose `ask` slot doesn't equal the digest of the ask recorded, and for a block whose digest doesn't match the stored judgment's reason.
- [ ] `close --product --dry-run` exits 1 with `refused=stopgap-only` on a finding whose only recorded change is a brief stopgap, with `refused=no-merged-fix <seq>` when a product source has no merged fix, with `refused=path-untouched #<pr>` for a merged fix that didn't touch the cited path, with `refused=quote-unchanged #<pr>` for one that left the quoted line in place, and with `refused=unreviewed-fix #<pr>` on a self-opened finding whose fix nobody else approved; it exits 0 with `close=product merged_at=<time>`, the time equal to the fixture fix's merge time, once that fix merged in the source's repository, touched the cited path and removed the quoted line.
- [ ] `misbehavior.sh reopen --reason <text>` on a locally closed finding appends a `reopened` record carrying that reason, a reason that fails the outward text scan is refused, and step 1's `read --finding <n> --json` reads the finding as open again.
- [ ] Stated limit, carried for the milestone verdict: a finding may also close locally or be dismissed, but only on a person's recorded answer. `close --local --answer <id>` and `dismiss --answer <id>` exit 1 with `refused=local-needs-person` when the cited decision's decider isn't a person and `refused=answer-mismatch` when it doesn't answer the finding's latest question to a person or its choice isn't `local-close` for `close --local` or `dismiss` for `dismiss`; with a matching person's answer they succeed, and step 1's read counts the result under `closed_local` or `dismissed`. The milestone outcome names only the product close; this person-gated path stays and is counted.
- [ ] Stated limit, carried for the milestone verdict: `open` against a repository with issues disabled exits non-zero, names the failure and records nothing, so findings are held only where GitHub issues are enabled.
- [ ] The structure test fails when any script other than `misbehavior.sh` writes an issue carrying the `misbehavior-finding` label, or when anything other than its `answer` and `ask --record` modes calls `koto decisions record`.

**Check**: From a clone, run the step's functional test, which sets a scratch koto home and two harness session ids and puts a stubbed `gh` first on `PATH`. It runs `ask`, `answer` and `check`, then `close --product --dry-run`. Look for `mark=checked` on the answering session's block, `mark=refused` on the block recorded under the asking session's harness, and exit 1 with `refused=stopgap-only` on the stopgap-only fixture.

**Dependencies**: Step 1

**Files**: `scripts/misbehavior.sh`, its writer and session tests, the structure test

### Step 3: a coordinator ticked with event misbehavior asks, traces and refuses a local-only close

Starts only after tsukumogami/shirabe#2299, #2302 and #2333 have merged, rebased on main after them: a coordinator ticked with `event: misbehavior` passes `finding_open`, `finding_ask`, `finding_trace` and `finding_close`, its workers' briefs say how to answer an ask, and the reconcile gap and the close-out blocker hold an untraced finding.

### Step 4: a work-on run answers a source ask, and adopters get a guide to findings

Starts only after tsukumogami/shirabe#2321 has merged, rebased on main after it: a `/work-on` run answers a source ask without ticking, a run with no coordinator opens, asks itself and traces its own finding, and a guide under `docs/guides/` tells adopters what a finding is, how to report one and how to read the share.

## Implementation Sequence

The steps run in order. Step 1 can start at once, and step 2 follows it;
neither touches a file that exists on main today.

Step 3 starts only after tsukumogami/shirabe#2299, #2302 and #2333 have
merged, and its branch is rebased on main after them. It changes
`skills/coordinate/koto-templates/coordinate.md`, `references/loop.md`,
`references/state-keys.md`, `SKILL.md`, `render-brief.sh`,
`render-result.sh`, `coord-verdict.sh`, `closeout-read.sh`,
`reconcile-pass.sh`, `state-handover.sh` and `state-stored-set.sh`, which
those pull requests also change: #2299 touches `state-keys.md`,
`state-handover.sh`, `state-stored-set.sh` and `standing-provenance.sh`, and
#2302 and #2333 touch `reconcile-pass.sh` among others. Step 4 starts only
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
