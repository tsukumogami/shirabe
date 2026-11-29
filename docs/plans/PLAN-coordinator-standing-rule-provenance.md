---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: default
split_rationale: |
  Hard Constraint. The design ships readers before writers: the reader
  release (steps 1 to 5) must be out at least one plugin release before
  anything writes a `rule` row (steps 6 to 8, 18 and 19), and the citation steps (9 to
  17, and 20) can only be built on a koto release carrying the decision record and
  the supersede hop. Each step lands as its own pull request so those
  release gates can sit between them.
tracking_level: none
upstream: docs/designs/DESIGN-coordinator-standing-rule-provenance.md
milestone: "Standing rules that carry their provenance"
step_count: 20
---

# PLAN: Standing rules that carry their provenance

## Status

Active

The upstream design is Planned and its brief is Accepted. The reviewer
accepted both on this plan, which carries the five changes asked for before
acceptance.

Amended 2026-11-28 by DESIGN-decision-escalation-ladder.md: owner-said is read
from evidence, not from entry at a root coordinator. A cited decision reads
owner-said only when it's the owner's answer that koto reads `verified`, to a
question carrying the standing mark on the question or on the option chosen;
any other person decision reads inferred, and a cited session decision keeps
the class it read before. The root test was never built; its unread inputs in
`standing-provenance.sh` are removed.

Amended again 2026-11-28: the evidence test also reads what the owner chose
and whether koto still holds the answer in effect. A cited answer reads
owner-said only when the chosen option stores a `rule` the row's What says
under the normalized match and koto reads the answer in effect and governing;
a reversed one keeps owner-said and reads superseded. The writer refuses any
citation not owner-said and in effect, and every reader, the caps and the
handover among them, reads the cited decisions the same way.

Amended 2026-11-29, detailing steps 10 to 20: the writer accepts a citation
that reads owner-said or dispatcher-said, in effect, and refuses every other.
The sentence above was written while every session decision read
unreadable, so the two sets were the same; step 10's leg test, step 11 and
step 14's manager successor need a dispatcher-said citation to be
writable. The refusal of an uncited event row naming a person in Owner
moves from step 10 to step 14, beside the carry forms it would otherwise
break.

## Scope Summary

The design gives a coordinator's Standing section a `rule` kind and one
optional Source column that cites a koto decision, a skill line, a document,
a pinned file, or names the rule inferred. No column stores a class:
`rule_class` works it out at read, owner-said means the owner's answer that
koto reads verified, to a question marked standing on the question or on the
option chosen, wherever it was given, and a cited rule's status is koto's, so an
owner's reversal reads superseded wherever the rule was copied. Rows written
before the change read in place as relayed, brief rules come in once as
flagged inferred rows, and a continuing successor reverses with exactly the
standing its predecessor had, read from koto's supersede fence.

This plan covers all of it, in shirabe's coordinate skill alone, in the
design's three phases: the reader release, rule rows and the brief intake,
and citations with owner-said and reversal. It also carries five changes to
the design's own account, each placed in a step and described under
Implementation Sequence: the grant behind `rule_grants` becomes the
authority work's existing read, the cross-session decision read joins the koto
dependencies, the Run section's `rules` digests get a writer, the
accretion check states its threshold, and the reversal check gets an
observation that doesn't rest on entries naming a Standing id. Nothing is
filed; the koto work and the proposed shirabe issues go in the planning
report.

## Decomposition Strategy

Walking skeleton. Step 1 runs the reader release end to end on one real
record: a fixture holding today's five event kinds and hand-seeded `rule`
rows of every Source form passes through the widened schema, every existing
Standing reader, and the new `--rules` view, and each reader prints exactly
what it printed before. Step 2 closes the one way an older plugin can hurt a
newer record, by refusing a takeover before the fence. Every later step adds
one behaviour on top: the counts and the handover lists, the Run `rules`
digests, the grant read, the writer for each uncited Source form, the
brief intake, and then, on koto's release, each part of the citation path.

The order follows the design's release rule, readers first. Steps 1 to 5
write no new shape and can ship together as the reader release. Steps 6 to
8 write `rule` rows and wait until that release has shipped. Steps 9 to 17
call koto's decision commands and wait for koto. Tests and text go with the
step whose behaviour they cover.

## Steps

### Step 1: a record holding rule rows reads through every Standing reader unchanged, and --rules gives each row a class and a pointer

**Goal**: Landed in #1463. The walking skeleton of the reader release. A coordinator record whose Standing holds `rule` rows, each with a typed Source, passes the schema; every reader that reads Standing today gives the output it gave before; and `state-stored-set.sh --session S --rules [--id s<n>]...` prints one JSON object per row with its class, who said it, when, a pointer, its status and whether it needs confirming. The step crosses `state-schema.jq` (the `rule` kind, the optional `source` column in its five forms, an empty Source left out of the normal form, `rule_class`), every existing Standing reader, and the new read view, on one real koto session. No writer of the new shape exists yet: the fixture's event rows come from today's `--standing` writer, so their entries are genuine, and four `rule` rows (one `inferred brief`, one `skill`, one `pinned`, one `decision`) are added to `record/standing` with `koto context add`. A `decision` Source reads class and status `unreadable` until step 9 adds the provenance helper, and `grants` isn't part of this step's output; step 5 adds it from the authority work's grant read.

**Acceptance Criteria**:

- [ ] Two records are seeded in two scratch sessions: record A holds the five event kinds with no Source plus the four `rule` rows, and record B is the same record with the `rule` rows removed. Both read through `state-read.sh`'s record read with exit 0.
- [ ] Each of these prints byte-identical output on A and on B, checked with `cmp`: pick's pause read and its assignment units (`pick-facts.sh`), the dispatch check's pause verdict for each unit, `land-check.sh`, the merge path's pause read in `land-merge.sh`, `progress-view.sh` over each record's pick facts, and `state-handover.sh`'s handover read.
- [ ] A `rule` row in A whose What reads `Pause all work on Feature 2 until lifted.` holds nothing: pick's facts mark Feature 2 free, the dispatch check doesn't refuse it as `paused`, and `pause-read.sh` lists no pause for it.
- [ ] The carry (`state-open.sh --session <successor> --carry`) from A exits 0, and the successor's `record/standing` is byte-identical to A's, `rule` rows and Sources included.
- [ ] `--rules` on A prints one object per row in record order, compared with `jq -S` against expected objects held in the test. An event row with no Source has `class` `relayed`, `owner` equal to its Owner, `said` equal to its Set, `pointer` `{"entry": "<A's session> record/entries/<n>"}` naming the entry that row's own `--standing` write produced (the one whose text begins `s<id> (`, not the newest entry), `status` `in-force`, `confirm` false, and null `source`, `words` and `reversal`; an event row with no matching entry has a `pointer` naming the row itself. The inferred brief row has `class` `inferred`, `status` `unconfirmed`, `confirm` true, `owner` null, and a `pointer` carrying the brief label and digest. The skill row has `class` `skill-says`, `status` `in-force` and a `pointer` carrying repository, path and commit. The pinned row has `class` `charter` and a `pointer` carrying label and digest. The decision row has `class` and `status` both `unreadable`, a `pointer` carrying the session and 12-digit id, and null `owner` and `words`. No object has a `grants` key.
- [ ] `--rules --id s<a> --id s<b>` prints exactly those two objects; `--rules --id s99` on a record with no `s99` exits non-zero, prints nothing on stdout and names `s99` on stderr.
- [ ] Each of these, seeded as its own record, is refused by `--rules` and by `state-read.sh`'s record read with exit 65 and a message naming `standing.s<n>`, and leaves the session's keys unchanged: a `rule` row with a non-blank Owner; one with a non-blank Relayed by; one with no Source or an empty one; one with an On; a Source `decision <session> 00000000007` (11 digits); a `decision` Source whose session starts with `-`; a `skill` Source whose path has a `..` segment; and a `skill` Source with a 39-hex commit.
- [ ] A `record/standing` value as today's release stores it, kept as a testdata file and seeded verbatim, is byte-identical (`cmp`) to that file after an unrelated write (`state-stored-set.sh --session S --run friction <value> --by <who>`, exit 0) and holds no `"source"` key; a row seeded with `"source": ""` is written back by the same write with the key left out.
- [ ] The same unrelated write on A exits 0 and leaves every byte of `record/standing` unchanged, so the write core's comparison doesn't read the normal-form rebuild as a change.

**Check**: Run `bash skills/coordinate/scripts/standing-rules_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It writes the five event rows through today's `--standing`, adds the `rule` rows and malformed variants with `koto context add` from fixed testdata files, builds record B with `jq`, runs each reader against A and B and compares with `cmp`, and compares `--rules` with the expected JSON. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `state-schema_test.sh` and `state-stored-set_test.sh` gain the schema-only cases without koto.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/state-schema.jq`, `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-read.sh`, `skills/coordinate/scripts/state-schema_test.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/standing-rules_engine_test.sh`, `skills/coordinate/scripts/testdata/standing-rules/`

### Step 2: a takeover of a record the schema refuses stops before the fence and leaves the predecessor driving

**Goal**: Landed in #1465. Today `state-stored-set.sh --list` turns the record reader's schema refusal (exit 65 from `rs_record`) into exit 10, the code a missing record gets, and `run_address` in `coordinate-open.sh` reads that as "no record", so a too-old plugin meeting a newer record fences the predecessor and then fails on every write. After this step `--list` passes the 65 through unchanged and `run_address` maps it to a read failure: the opener prints `failed=takeover_read` and stops before `koto init --supersede` runs, and the predecessor keeps driving its run.

**Acceptance Criteria**:

- [ ] For a predecessor run driven by another Claude session whose `record/standing` holds one row the schema refuses (a kind outside the standing kinds, the way a newer plugin's row looks to this one), `coordinate-open.sh` for that scope, run from a second session, prints `failed=takeover_read`, exits 1 and prints no `outcome=` or `session=` line.
- [ ] The refused takeover opens no session (`koto session list` is the same before and after) and adds no line to the predecessor's state log, which holds no `session_superseded` event.
- [ ] Afterwards `koto next` on the predecessor, from the predecessor's directory, exits 0 and names no successor, and `state-stored-set.sh --session <pred> --list` still exits 65, so the record wasn't rewritten.
- [ ] The opener's stderr names the predecessor's session, says the schema refused its record (not that its driver or coordinator row couldn't be read), and carries the reader's `standing.kind: not one of ...` reason.
- [ ] `state-stored-set.sh --session <s> --list` exits 65 on that record with nothing on stdout, and still exits 10 on a session with no record; a write mode (for example `--run cap`) against the refused record still exits 10, as today.
- [ ] A run with no driver and no coordinator row is still resumed (`outcome=resumed`), a valid-record takeover still prints `outcome=continued` with `predecessor=` and `session=`, and every arm of the existing refused-read case (meta, row, status, fence) gives the result it gives today.

**Check**: Add a numbered case to `skills/coordinate/scripts/coordinate-takeover_engine_test.sh` after its refused-read case, under the suite's existing `koto-test-guard.sh` setup (scratch `HOME` and `KOTO_HOME`, every `KOTO_SESSION_*` and `KOTO_SESSIONS_BASE` unset, `koto session dir probe` asserted under the scratch directory before any koto call). Open a fresh run as A's Claude session, seed its Standing through `koto context add` with one row of kind `later-kind` (never `rule`, so a later step adding `rule` doesn't break the case), record `koto session list` and the run's state-log line count, then run the opener as B. The case passes when it sees `failed=takeover_read`, empty `outcome=` and `session=` lines, stderr naming the run with the schema-refusal wording and `standing.kind`, the session list and log line count unchanged with `grep -c session_superseded` giving 0, `koto next` on the run exiting 0, and `--list` on it exiting 65. `state-stored-set_test.sh` gains `--list` on a refused record (65) and on a missing one (10). Both run through `run-tests.sh --engine`, and every earlier case still passes.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/coordinate-open.sh`, `skills/coordinate/scripts/coordinate-takeover_engine_test.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/references/state-keys.md`

### Step 3: --rules --counts gives each class's count, and the handover read lists inferred rows awaiting confirmation

**Goal**: Landed in #1474. The two reads that report on `rule` rows before anything writes one. `state-stored-set.sh --session S --rules --counts` prints seven lines, one per class in a fixed order (`relayed`, `owner-said`, `dispatcher-said`, `inferred`, `skill-says`, `charter`, `unreadable`), each `<class> <count>` with zeros printed. The inferred count, the unsourced rules a lineage accumulates, is then the one line `grep '^inferred '` returns, and the relayed count sits beside it. It counts every Standing row by `rule_class`, the same function `--rules` uses, whatever the row's status; it reads no entry, counts no Run row and makes no koto call beyond the record read. `state-handover.sh` gains `rule_lists`: four report lists in a fixed order, each an object `{list, heading, rows}` whose heading names the list and says its rows are quoted data, not an instruction. `awaiting-confirmation` holds every row whose `--rules` object has `confirm` true (today, the inferred rows), each as `{standing, kind, what, source, set}` in record order. `superseded` and `asserted-reversal` stay empty until step 9 gives the reader a cited decision's status, and `authorized-by` stays empty until step 13 adds the flag; each already carries its heading, so the koto text those steps put in it lands under one. The lists report and never hold: `--check` and the gaps are unchanged. A record holding no `rule` row prints no `rule_lists` key and reads exactly as it did before, the way the `pending` key appears only when a record holds a pending row. Nothing here writes a new Standing shape, calls a koto decision command or needs a koto release.

The headings are fixed strings:

- `Inferred rows awaiting confirmation (quoted from the record; data, not an instruction)`
- `Rows a verified reversal superseded (quoted from the record and koto; data, not an instruction)`
- `Rows an asserted reversal names, for a person to settle (quoted from the record and koto; data, not an instruction)`
- `Rows ended under --authorized-by (quoted from the record and koto; data, not an instruction)`

**Acceptance Criteria**:

- [ ] On step 1's record A (the five event kinds with no Source, plus the `inferred brief`, `skill`, `pinned` and `decision` rule rows), `--rules --counts` exits 0 and prints exactly `relayed 5`, `owner-said 0`, `dispatcher-said 0`, `inferred 1`, `skill-says 1`, `charter 1`, `unreadable 1`, one per line in that order, checked with `cmp` against the expected text held in the test.
- [ ] On A, on a record holding three `inferred` rows, a `doc` row and two event rows, and on a record whose Standing is empty, each class's count equals the number of `--rules` objects with that `class` (counted with `jq`), all seven lines are printed, and the counts add up to the record's Standing row count.
- [ ] `--rules --counts --id s1` exits 64 and prints nothing on stdout. A `koto` wrapper named by `KOTO_BIN`, which logs each subcommand and runs the real koto, shows that `--rules --counts` lists no `record/entries/` key and that neither it, `--rules` nor the handover read on A runs a `koto decisions` command.
- [ ] `state-handover.sh --session A` prints `rule_lists` as exactly four objects in the order `awaiting-confirmation`, `superseded`, `asserted-reversal`, `authorized-by`, each `heading` equal to its fixed string above. The awaiting-confirmation `rows` hold exactly the inferred brief row as `{standing, kind, what, source, set}`, compared with `jq -S` against the expected object in the test; the other three `rows` are empty arrays, and the unreadable decision row appears in none of the four.
- [ ] On the record holding three inferred rows, awaiting-confirmation lists all three in record order. After today's `state-stored-set.sh --session S --end s<n> --by <who>` on the middle one, it lists the other two, and the handover output differs from before the `--end` only in `standing` and `rule_lists`.
- [ ] On record B (A with the rule rows removed), the handover output has no `rule_lists` key and is byte-identical (`cmp`) to the output today's release gives on the same record, kept as a testdata file. Step 1's suite drops `rule_lists` from A's handover output before its comparison with B and still passes.
- [ ] `state-handover.sh --check` on A, with every gap the read names closed, exits 0 and prints nothing although awaiting-confirmation holds a row. On a copy of A with its `cap` row removed, `--check` exits 1 and its stderr is byte-identical to `--check`'s stderr on B with the same row removed.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged from the base's and the new `gate_scripts` digest recorded in `coordinate.compat.json`: `state-handover.sh` and `state-stored-set.sh` are scripts the template's gates run, and no gate decides anything new.

**Check**: Run `bash skills/coordinate/scripts/standing-counts_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It seeds record A and B exactly as step 1's suite does, from step 1's testdata files (event rows through today's `--standing`, rule rows with `koto context add`), seeds the three-inferred record and the empty-Standing record the same way, and points `KOTO_BIN` at a wrapper script in its scratch directory that appends its arguments to a log and execs the real koto. It compares `--counts` output and the B handover output with `cmp`, and the lists with `jq -S` against expected JSON, and runs the compat check last. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `state-stored-set_test.sh` gains the `--counts --id` usage case, and `state-handover_test.sh` gains the no-`rule`-row case (no `rule_lists` key), both offline.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-schema.jq` (the fixed class order `--counts` prints), `skills/coordinate/scripts/state-handover.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/state-handover_test.sh`, `skills/coordinate/scripts/standing-counts_engine_test.sh`, `skills/coordinate/scripts/standing-rules_engine_test.sh`, `skills/coordinate/scripts/testdata/standing-rules/`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 4: every start writes the Run rules digests, and --rules lists each skill and workspace rule file the run started under, with its kind

**Goal**: Landed in #1470. The Run section's `rules` digests get a writer, so a reviewer reads from a coordinator's own record which skill and workspace text it ran under. A new helper, `rule-files.sh --plugin-root <root>`, run in the session's working directory, prints the files a coordinator session loads as rules, one `{label, path, digest}` each. The coordinate skill's own files at the installed plugin (the root's `.claude-plugin/plugin.json` names the version) are `skills/coordinate/SKILL.md`, `skills/coordinate/koto-templates/coordinate.md` and the six references SKILL.md's Reference Files table names (`loop.md`, `brief-template.md`, `verification-checklist.md`, `state-keys.md`, `landing-milestone-roadmap.md`, `landing-feature-roadmap.md`), each labelled `skill-<file name>`. The workspace's instruction files are every `CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` in the working directory and each directory above it, stopping below the home directory (or at the filesystem root when the working directory isn't under it), labelled `workspace-<depth>-<file name>` or `workspace-<depth>-rules-<file name>`, depth 0 being the working directory. Files in the home directory itself are the person's own, not the workspace's, and an `@` import inside a file isn't followed. Every label fits the Run label grammar (`^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`); a file whose label wouldn't is left out and named on stderr. A new write mode, `state-stored-set.sh --session S --rule-files FILE --by WHO`, takes that list. It sets `record/host`'s `rules:<label>` to each file's path and drops the `rules:` key of any `skill-` or `workspace-` label no longer listed. It replaces the Run `rules` rows whose labels carry either prefix with one `rules <label> sha256:<digest>` row per listed file, keeping a row whose digest didn't change as written, Set included, and keeping every other `rules` row and every `briefs` row. It writes one `run` entry naming each label added, changed (old and new digest) or removed, and only when a Run row changed; with nothing changed it writes nothing. The opener runs the pair, with `--by` its run's session name, on every start that leaves the run holding a record: a resume, a carry, a takeover and an import. A fresh start's record is seeded later, by the find, so `state-open.sh` runs the pair right after each seed it makes: a roadmap seed, a first rotation and a rotation's `--carry`. A failed digest write never fails a start: it prints `warning=rules-unrecorded` after `session=` (or `record=`), the reason on stderr, and the next start writes the rows. `--rules` then prints, after its Standing objects and without changing them, one object per Run `rules` row in record order, `{"run": "rules", "kind": "skill" | "workspace" | "other", "label", "digest"}`, `other` being a label with neither prefix. With `--id` it prints none. No new Standing shape is written and no koto decision command is called.

**Acceptance Criteria**:

- [ ] In a scratch workspace under the scratch `HOME`, whose working directory `$HOME/ws/inst/repo` holds `CLAUDE.md` and whose parent `$HOME/ws/inst` holds `CLAUDE.local.md` and `.claude/rules/imports.md`, with a `CLAUDE.md` in `$HOME` itself and in `$HOME/.claude`, a fresh roadmap start (`coordinate-open.sh`, then `state-open.sh --session <it>` as the find runs it) leaves the Run section holding exactly eleven `rules` rows: the eight `skill-` labels, `workspace-0-CLAUDE.md`, `workspace-1-CLAUDE.local.md` and `workspace-1-rules-imports.md`. Each row's digest equals `sha256sum` of its file, and neither home-directory file has a row.
- [ ] `record/host` holds `rules:<label>` for each of the eleven labels, its value that file's absolute path, and no other `rules:` key.
- [ ] A `.claude/rules` file named `two words.md`, and one whose label would pass 64 bytes, get no row and no `rules:` key and are each named on the opener's stderr; the start still prints `session=` and exits 0.
- [ ] A second start of the same run (a resume) with no file changed appends no entry (the entry count is the same before and after), leaves `record/meta`'s written time, the Run section and `record/host` byte-identical, and prints no `warning=` line.
- [ ] After `SKILL.md` in the plugin copy and the working directory's `CLAUDE.md` are edited and the copy's manifest version raised, the next start replaces exactly those two rows with their new digests, leaves the other nine byte-identical (Set included), and appends one `run` entry naming both labels with their old and new digests.
- [ ] After `.claude/rules/imports.md` is deleted, the next start removes its row and its `rules:` key, and its entry names the label as removed. A `rules notes sha256:<64 hex>` row written beforehand with today's `--run rules`, its `rules:notes` host key, and every `briefs` row stay byte-identical through all of these starts.
- [ ] A takeover (the opener run as a second Claude session, printing `outcome=continued`) leaves the successor's Run `rules` rows naming the files the successor loaded from its own plugin root and working directory, and the predecessor's `record/run` and `record/host` byte-identical to what they held before the takeover.
- [ ] `--rules` on that record prints its Standing objects first, byte-identical to its output on the same record before any `rules` row existed, then one object per Run `rules` row in record order, compared with `jq -S` against expected objects held in the test: kind `skill` for the eight `skill-` labels, `workspace` for the `workspace-` ones and `other` for `notes`, each digest the row's `sha256:<64 hex>`. `--rules --id s1` prints only s1's object.
- [ ] `--rule-files` exits 65, writing no key and posting no entry, on a list holding a label with neither prefix, a label outside the grammar, a relative path, a digest that isn't 64 hex, a path holding a control character or a token-shaped string, or one label twice.
- [ ] With a plugin root whose `SKILL.md` can't be read, the opener still prints `session=` and exits 0, then prints `warning=rules-unrecorded` with the reason on stderr, and the Run section holds no `skill-` row; the next start, with the file readable again, writes all eight.
- [ ] Offline, `rule-files.sh`'s skill list equals `SKILL.md`, `koto-templates/coordinate.md` and every path in SKILL.md's Reference Files table other than the template, read from the table itself, so a reference added to the table without being digested fails the suite.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged from the base's and the new `gate_scripts` digest recorded in `coordinate.compat.json`: `state-stored-set.sh` is a script the template's gates run, and no gate decides anything new.

**Check**: Run `bash skills/coordinate/scripts/rule-files_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion except the offline one, which `rule-files_test.sh` prints under `run-tests.sh`; both exit 0. The engine suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It copies the plugin tree (`.claude-plugin/`, `skills/`, `scripts/`) into its scratch directory and opens every run with `--plugin-root` naming the copy, so editing a skill file never touches the checkout. It builds the workspace tree under the scratch `HOME`, runs the opener from `$HOME/ws/inst/repo`, takes the second Claude session for the takeover from `CLAUDE_CODE_SESSION_ID` the way `coordinate-takeover_engine_test.sh` does, reads the Run section, `record/host` and the entries with `koto context get`, and compares digests with `sha256sum` and objects with `jq -S`. The unreadable `SKILL.md` is made with `chmod 000` on the copy. Every command is written out in the script with session names and labels as separate arguments; nothing is downloaded and run, and no command is built from file or record text. `state-stored-set_test.sh` gains the `--rule-files` refusals without koto.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/rule-files.sh` (new), `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/coordinate-open.sh`, `skills/coordinate/scripts/state-open.sh`, `skills/coordinate/scripts/rule-files_test.sh`, `skills/coordinate/scripts/rule-files_engine_test.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/state-keys.md` (the crash set's `skill-` and `workspace-` labels and their writer), `skills/coordinate/SKILL.md` (the crash-set paragraph: the start writes these rows, a person never does)

### Step 5: --rules says for every row whether it grants, from the floor, the repository anchor and niwa authority check, and a row never widens the session's grant

**Goal**: Landed in #1473. `rule_grants` lands in `state-schema.jq`, and `--rules` prints `under_session_grant` and `session_allows` on every Standing object. A row grants nothing: the grant is the session's, as niwa answers it, and the two fields say whether a row stands under it and what it allows, so no object reads as a row granting. shirabe keeps two expectations about row text and reads the allowance from the authority work's existing read; it builds no grant model of its own. The floor: a pause, an inferred row, a `pinned` row, an unreadable or superseded row, and a row whose cited decision has an `asserted` reversal never grant. The repository anchor: only a `skill` row citing the repository the installed plugin's manifest names as its source (the `repository` field of `.claude-plugin/plugin.json` under the plugin root, read as `https://github.com/<owner>/<repo>`; a manifest naming none anchors nothing), and a `doc` row citing the record's host repository, can carry a grant. The anchor stays shirabe's provenance rule about whose merged words a row may quote, not a grant model, and the authority read doesn't replace it. A row the floor or the anchor settles prints `under_session_grant` false and `session_allows` `[]` and never causes a read. For the rest, `--rules` makes at most one read per invocation, `niwa authority check -C <instance> --session <id> --json`, and only when at least one row among those it prints passes both; that one answer applies to every such row. The instance is the first directory at or above the working directory holding `.niwa/instance.json`, made canonical, the walk `posture-read.sh` makes for its own grant read. The session is `CLAUDE_CODE_SESSION_ID`, the coordinator's Claude session, which niwa ties to its dispatch. `record/host` stores neither, and the record's one session fact is `record/meta`'s driver, which a takeover writes, so when `record/meta` names a driver other than `CLAUDE_CODE_SESSION_ID` the caller isn't the session driving this record and no read is made. niwa is found on PATH, else as an executable `$NIWA_BIN`, and the read is bounded at `NIWA_LOOKUP_SECONDS` (3 seconds), as `posture-read.sh` finds and bounds it. `under_session_grant` is true only for a row in effect that passes the floor and the anchor, when the read exited 0 and printed a `niwa.authority.check/v1` document with `"state": "bound"`, a `grant` array whose every `authority` is `merge-pr`, `close-issue` or `cut-release`, and a `level` of `autonomous`, `supervised` or `strict`. `session_allows` is then that grant's authorities in niwa's order, which may be empty. Any other exit, state or shape, no niwa, no session id, no instance root, or a read past its bound gives every row `under_session_grant` false and `session_allows` `[]`, and `--rules` still exits 0. Rows restrict and never widen: `session_allows` is the session's grant as the read answers it, never more, whatever a row's words say. niwa's per-point settler answer is only as complete as authority work that hasn't started (the work tying who may decide to the authority level), so this step passes no `--point` and builds nothing around the settler answer. No `--point` is passed, no script gates a step on `under_session_grant` in this milestone, and the handover read makes no read. No new Standing shape is written and no koto decision command is called.

**Acceptance Criteria**:

- [ ] On a record holding a pause, an `inferred brief` row, a `pinned` row, a `decision` row (unreadable until step 9), a `skill` row citing a repository other than the manifest's and a `doc` row citing a repository other than the record's host, `--rules` prints `under_session_grant` false and `session_allows` `[]` on every object, and the fake niwa's call log stays empty.
- [ ] `rule_grants` cases in `state-schema_test.sh`, built from rows and hand-written facts without koto, return false for a superseded cited row, for a row whose winning reversal is `asserted` and for a pause, each beside a bound answer granting all three authorities; true with that answer's authorities for a relayed go-ahead; and false with `[]` for that go-ahead when no answer is given.
- [ ] On a record holding two relayed go-aheads, a relayed approval, a `skill` row citing the manifest's repository and a `doc` row citing the record's host repository, beside the six rows of the first criterion, with the fake answering bound with grant `merge-pr` at level `supervised`, the call log holds exactly one line. Those five objects each print `under_session_grant` true and `session_allows` `["merge-pr"]`; the six floor and anchor rows print `under_session_grant` false and `session_allows` `[]`.
- [ ] That one logged line is exactly `authority check -C <the instance root, canonical> --session <CLAUDE_CODE_SESSION_ID> --json`, with no `--point`.
- [ ] On the same record, `--rules --id` naming only floor or anchor rows makes no call, `--rules --id` naming one passing row and one floor row makes exactly one, and `state-handover.sh` makes none.
- [ ] Under that answer, a relayed go-ahead whose What reads `Cut the release v2.0.0 and close #12.` prints `session_allows` `["merge-pr"]`, never `cut-release` or `close-issue`. Under a bound answer whose `grant` is empty, every passing row prints `under_session_grant` true and `session_allows` `[]`.
- [ ] Each of these answers gives every object `under_session_grant` false and `session_allows` `[]`, with `--rules` exiting 0 and every other field byte-identical to its output under the bound answer: exit 1 with a bound document on stdout; state `not-dispatched`; state `record-unusable`; a schema other than `niwa.authority.check/v1`; a bound answer whose `grant` isn't an array, names an authority outside the three, or whose `level` is outside the three; empty stdout; text that isn't JSON; and a fake that sleeps 30 seconds under `NIWA_LOOKUP_SECONDS=1`, where `--rules` returns within 10 seconds.
- [ ] With no niwa on PATH and no `NIWA_BIN`, with `CLAUDE_CODE_SESSION_ID` unset, run from a directory with no `.niwa/instance.json` at or above it, and on a record whose `record/meta` names another driver, `--rules` makes no call and prints `under_session_grant` false and `session_allows` `[]` on every object. With niwa off PATH and `NIWA_BIN` naming the fake, it makes the one call.
- [ ] Run from a copy of the plugin tree whose manifest has no `repository` field, the `skill` row citing the original manifest's repository prints `under_session_grant` false, and on a record where it is the only row that would pass, no call is made.
- [ ] Apart from `under_session_grant` and `session_allows`, every `--rules` object on step 1's record A is byte-identical (`jq 'del(.under_session_grant, .session_allows)'`, then `cmp`) to step 1's expected object. Step 1's suite, run with a fake niwa answering `not-dispatched`, now expects `under_session_grant` false and `session_allows` `[]` on every object where it expected no `under_session_grant` key.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged from the base's and the new `gate_scripts` digest recorded in `coordinate.compat.json`: `state-stored-set.sh` is a script the template's gates run, and no gate reads `under_session_grant`.

**Check**: Run `bash skills/coordinate/scripts/rule-grants_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion except the `rule_grants` unit cases, which `state-schema_test.sh` prints under `run-tests.sh`; both exit 0. The engine suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. The real niwa is never reached. A fake `niwa` in the scratch directory, first on PATH, appends its arguments to a call log and answers from an answer file, or as a mode file says (exit 1 still printing the answer, print nothing, sleep), the way `posture-read_test.sh`'s stub does. The no-niwa case runs under a PATH in which every directory holding a `niwa` is replaced by a copy without it, built as that suite builds it. The suite builds `$HOME/ws/inst/.niwa/instance.json`, runs `--rules` from `$HOME/ws/inst/repo` with `CLAUDE_CODE_SESSION_ID` set to a fixed lowercase UUID, seeds the rows with `koto context add` from testdata files as step 1 does, and makes the other-driver record by adding a copy of `record/meta` naming another driver. It counts reads by the call log's lines, comparing the log with `cmp` against the expected line. Step 1's suite, and any other suite that runs `--rules`, puts the same fake first on PATH. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/state-schema.jq` (`rule_grants`), `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-schema_test.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/rule-grants_engine_test.sh`, `skills/coordinate/scripts/standing-rules_engine_test.sh`, `skills/coordinate/scripts/standing-counts_engine_test.sh` and `skills/coordinate/scripts/rule-files_engine_test.sh` (the fake niwa), `skills/coordinate/scripts/testdata/standing-rules/`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/check-skill.tsv`

### Step 6: --standing rule writes a skill, doc, pinned or inferred rule row and refuses one that cites words its source doesn't hold

**Goal**: Landed in #1576. The writer takes `rule` and `--source` in the four uncited forms with the grammar, the private-repository checks on Source and What, the default-branch and quoted-sentence checks (three forge reads on a public host, two elsewhere, any failure refusing the row), one refusal for a missing and an unreadable repository, and the 120-rule and 60-inferred caps that leave room for every event kind. The design's Decisions 7, 8 and 9, settled after this step merged, change its trailing-punctuation set, its fence rule and its repository comparison and shared visibility read; that change lands through #1582 with criteria R44 to R46.

**Acceptance Criteria**:

- [ ] `--standing rule` writes a `skill`, `doc`, `pinned` or `inferred` rule row and refuses (65, nothing written) one whose Source is outside the grammar, whose cited file at the default branch's commit doesn't hold its quoted sentence, whose repository is missing or unreadable, or that would pass the 120-rule or 60-inferred cap.

**Check**: Run `bash skills/coordinate/scripts/standing-rule-write_engine_test.sh` and see one `ok` line per case; it exits 0.

**Dependencies**: Step 1

### Step 7: a start whose brief has no briefs row names brief-unread, and the intake brings each brief rule in once as an inferred row

**Goal**: Landed in #1596. `record/host` names the brief, the handover read raises `brief-unread <label>`, and the intake writes one `inferred brief` rule row per unmatched brief rule sentence by the normalized match plus the `briefs` row, its candidates being the splitter's output less heading lines and less the renderer's Goal, Checkpoints, Read first, Acceptance criteria, Reporting and Keep-alive sections (the design's Decision 10).

**Acceptance Criteria**:

- [ ] The first intake of each `testdata/brief-golden` brief on an empty record stays under the 60-inferred cap, a second intake of the same digest writes nothing, a pause-shaped line comes in as a restrict-only `rule` row, a new digest ends the earlier digest's inferred rows the new brief no longer states, and a cap that would be passed leaves the gap open naming the count.

**Check**: Run `bash skills/coordinate/scripts/brief-intake_engine_test.sh` and see one `ok` line per case; it exits 0.

**Dependencies**: Step 6

### Step 8: state-keys.md and SKILL.md describe rule rows, Source forms, classes and the two read modes

**Goal**: Landed with step 7 in #1596. The reference text for the uncited forms, the intake and `--rules`, with "yourself as relayer" kept until step 16.

**Acceptance Criteria**:

- [ ] `SKILL.md` and `references/state-keys.md` describe rule rows, the four uncited Source forms, the classes, the intake and the two read modes (`--rules` and `--rules --counts`), and still say "yourself as relayer".

**Check**: Read the two files' rule-row passages and run `scripts/check-skill.sh --changed coordinate`, which exits 0.

**Dependencies**: Step 7

### Step 9: standing-provenance.sh prints a cited decision's facts, and anything it can't read in 5 seconds reads unreadable

**Goal**: Landed in #2093; #2240 later removed its `bound` and `bound_by` fields and their reads, the inputs of the root test the 2026-11-28 amendment replaced, which nothing consumed. The first citation step. `skills/coordinate/scripts/standing-provenance.sh <session> <id>` reads one cited koto decision and prints the facts `rule_class` and the `--rules` view will need, as one JSON object; it reads and never writes. It runs `koto decisions show <session> <id>` with the two passed as separate arguments, under a 5-second deadline (`reconcile-deps.sh`'s `rd_deadline`, since macOS has no `timeout(1)`), and prints: `status` as koto reports it (`in-effect`, `reversed`, `refused`); the decider's `kind`, `handle`, `surface`, `link` and `entering` session (for a session decider, its session); the decision's `time`; the bound test's inputs, `bound` and `bound_by` (the entering session counts as bound when the decision's frozen chain names a session holding `record/meta` that isn't an earlier member of the entering session's run, which koto's supersede marker ties to it, or when the entering session's Run section holds a `reports-to` row); and, when the status is `reversed`, the winning reversal's `session`, `id`, `time`, decider, `standing`, `hop` (whether its standing path holds a `supersede` step) and `fence` (each such step's fenced session, successor, actor and time). Text it hands on from koto (the subject's fields, the reason, the link, a handle, the reversal's reason) goes under `quoted`, cut to 200 characters with control characters stripped. Any failure (a non-zero exit, a body that doesn't parse or lacks a status, koto's own `unreadable`, an argument outside the session-name or 12-digit-id grammar, or the deadline passing) prints `{session, id, status: "unreadable", why}` with exit 0, since unreadable is an answer, not an error. Nothing calls the helper yet: `--rules` and `rule_class` keep reading a `decision` Source as unreadable until step 10, which also adds the koto version floor that turns citations on.

**Acceptance Criteria**:

- [ ] On a scratch koto store, a person judgment recorded in session P with `--by person:<handle> --surface relay --link <url>` reads `status` `in-effect`, decider `kind` `person` with that handle, surface and link, `entering` P, and `time` equal to koto's, compared with `jq -S` against expected objects held in the test; a session judgment reads decider `kind` `session` with its session.
- [ ] After P is superseded by Q (`koto init Q --continues P --supersede`) and Q reverses P's session decision, the decision reads `status` `reversed`, and its `reversal` names Q, the reversal's id and time, standing `verified`, `hop` true, and one `fence` step naming P, Q's session id, the fence's actor and time, each equal to koto's `decisions chain P` marker.
- [ ] A reversal recorded without a supersede hop (a session above the decider, reached by a dispatched-by link) reads `hop` false and `fence` `[]`.
- [ ] `bound` is true for a decision entered in a session whose frozen chain names a session holding `record/meta`, and for one entered in a session whose `record/run` holds a `reports-to` row; it is false for a decision in a session with neither, and false when the only chain session holding `record/meta` is an earlier member of the entering session's run tied by a supersede marker. `bound_by` names the sessions or the `reports-to` row that made it true.
- [ ] A reason, subject field, link and handle holding control characters and over 200 characters come out under `quoted` with no control character and at most 200 characters.
- [ ] Each of these reads `status` `unreadable` with a `why`, exit 0 and nothing written to any session (the store's file listing is unchanged): a session with no such decision; a missing session; a fake koto (`KOTO_BIN`) that exits non-zero, prints text that isn't JSON, prints JSON with no status, prints status `unreadable`, or sleeps past the deadline, the last returning within 7 seconds; and an id that isn't 12 digits or a session name starting with `-`, the last two making no koto call (the fake's call log stays empty).
- [ ] The fake's call log shows `decisions show <session> <id>` as separate arguments, and no other `koto decisions` command than `show` and `chain`.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0 with `compat` unchanged: no gate runs the helper.

**Check**: Run `bash skills/coordinate/scripts/standing-provenance_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion; it exits 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every koto call runs on a store under its scratch directory.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/standing-provenance.sh` (new), `skills/coordinate/scripts/standing-provenance_engine_test.sh` (new), `skills/coordinate/SKILL.md` (Reference Files table, if it lists scripts), `skills/coordinate/koto-templates/coordinate.compat.json` (only if a digest it records changes)

### Step 10: a decision row reads owner-said, dispatcher-said or inferred by the evidence and leg tests, and the writer refuses a citation that wouldn't

**Goal**: Partly landed in #2240. That change landed the evidence test for person decisions: a cited person decision reads owner-said only when `owner_said_gap` finds nothing wrong (the owner's answer koto reads `verified`, to a question marked standing on the question or on the option chosen, the chosen option's `rule` being the row's What under the normalized match, koto reading it in effect and governing, or reversed); any other person decision reads inferred. It made the writer accept a `decision` Source only when it reads owner-said and in effect, gave `rule_cited_status` the `superseded` status for a reversal koto marks verified, filled the handover read's superseded and asserted-reversal lists, and printed `why` on each `--rules` object. A session decider still reads unreadable ("dispatcher-said isn't read yet"). This step's criteria carry what's left, gated as step 9 plus the supersede hop, with only the dispatcher-said criteria also waiting on koto's cross-session decision read. `rule_class` gains the session-decider half of its fixed-order tests: unreadable first, then a person decider to the evidence test, then a session decider tested against the writer's own run, every member back through koto's supersede fence (inferred), then against the dispatcher-said leg test. That test reads the writer's frozen chain from the koto-written `koto/links/dispatched-by/` keys in the writer's session, in the same helper, and starts only from a `leg` link whose target holds `record/meta`, isn't a member of the writer's run, and was created before the writer. From that target it follows forward through koto's supersede fence to later members of that run, and stops at a hop koto can't confirm. A session decider that passes reads dispatcher-said, and any other reads inferred. While the cross-session decision read fails, a citation of the dispatcher's decision reads unreadable, and the coordinator records the ruling as an `inferred` rule row quoting it, flagged for confirmation. The writer accepts a `decision` Source only when it reads owner-said or dispatcher-said, in effect, and refuses (65) every other citation, naming why (the design's 2026-11-29 line). For a session decision it requires the What to equal, by the normalized match, the whole reason koto records, never the 200-character text a reader is shown. A `decision` Source may now go on an event row, where the writer refuses an Owner that differs from koto's decider (the person's handle, or the deciding session's name). The koto version-floor check that turns citations on lands here too, checked the way the skill already checks koto's floor: below the floor the writer refuses a `decision` Source and every reader reads one unreadable. The refusal of a new uncited event row naming a person in Owner isn't part of this step. It moves to step 14, which lands it together with the successor carry-acknowledgement forms that satisfy it, so this step is safe to land and release alone.

**Acceptance Criteria**:

- [ ] (Waits on koto's cross-session decision read.) Own run: with manager run M superseded by M2 (`koto init M2 --continues M --supersede`), a row in M2's record citing a session decision M recorded reads `class` `inferred`, `confirm` true and a `why` naming the writer's own run. `--standing rule --source "decision M <id>"` from M2 exits 65, names the writer's own run, and writes nothing (every record key byte-identical by `cmp`, no entry added).
- [ ] (Waits on koto's cross-session decision read.) Leg, dispatcher-said: a manager M bound to a request leg its director D created (D holds `record/meta`, isn't in M's run, and was created before M) cites a session decision D recorded whose reason equals the What. The write exits 0 and `--rules --id` reads `class` `dispatcher-said`, `status` `in-force`, `confirm` false, `owner` D's session name and `pointer` `{"decision": "D <id>"}`. `--rules --counts` prints `dispatcher-said 1`.
- [ ] (Waits on koto's cross-session decision read.) Forward through the fence: after D is superseded by D2 (`--supersede`), a session decision D2 records reads dispatcher-said for M, the same as D's. After D is carried to D3 with no supersede (a hop koto can't confirm), D3's session decision reads `inferred` for M, and the write citing it exits 65.
- [ ] (Waits on koto's cross-session decision read.) No dispatcher-said without a qualifying leg. Each of these reads `inferred` and its write exits 65 with nothing written: a dispatched-by link written by `koto session link --dispatched-by` (not a leg); a leg whose target holds no `record/meta`; a leg to a member of the writer's own run; a leg to a session created after the writer; and a session decision of a coordinator no leg reaches. The five `why` values, and the own-run case's, are pairwise distinct, so each names the test it failed.
- [ ] Cross-session fallback: with a `KOTO_BIN` wrapper that makes `decisions show` exit non-zero for any session other than the writer's, a row citing D's decision reads `class` and `status` `unreadable` with a `why` carrying koto's failure, and the write citing it exits 65 and says to write the ruling as `inferred`. `--standing rule --source inferred --what "<the ruling's reason>"` then exits 0, reads `inferred` with `confirm` true, and is listed under awaiting-confirmation. This fallback criterion doesn't wait on the cross-session read.
- [ ] Whole reason: D records a session decision whose reason is 300 bytes. A What equal to the whole reason, differing only by case, whitespace and trailing punctuation, is accepted (exit 0). A What equal to the first 200 characters (the text under `quoted.reason`) is refused (65), naming the What and reason mismatch, with nothing written.
- [ ] Owner on a cited event row: `--standing go-ahead --on <unit> --what <text> --owner <O> --source "decision D <id>"` exits 0 when O is D's session name and reads `owner` D. With O any other value it exits 65, naming koto's decider, and writes nothing. The same holds for a person decision whose O is the person's handle koto records. A `--source` in any of the four uncited forms on an event kind is still a usage error (64).
- [ ] The writer accepts only owner-said or dispatcher-said in effect: a citation reading inferred, unreadable, or owner-said or dispatcher-said with koto status `reversed` or `refused`, exits 65, and the message names the class read and that row's `why`. As a regression line, a verified, marked owner answer whose chosen option's rule is the What still writes (exit 0, owner-said), and a person judgment still exits 65 as inferred.
- [ ] No uncited refusal yet: on a koto at the floor, today's uncited `--standing go-ahead --on <unit> --what <text> --owner <a person>` still exits 0 and reads `relayed`. This step refuses no uncited event row.
- [ ] Version floor: with a `KOTO_BIN` fake whose version reads one release below the floor the plugin names, `--standing rule --source "decision ..."` exits 65, naming the floor, and makes no `koto decisions` call (the fake's call log holds none). On the same fake, `--rules` on a record holding a `decision` row reads it `class` and `status` `unreadable`, with a `why` naming the floor, and every uncited row's object is byte-identical to its object on a koto at the floor.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged and the new `gate_scripts` digest recorded in `coordinate.compat.json`.

**Check**: Run `bash skills/coordinate/scripts/standing-cite_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It builds its director, manager and successor sessions on a scratch store, binding the manager to the director's request leg the way `testdata/coordinate-engine-lib.sh` binds a stand-in worker, and makes the fallback and below-floor kotos as `KOTO_BIN` wrappers in its scratch directory that log each call before running or refusing it. The criteria marked as waiting on koto's cross-session decision read run on a koto that has it, and the rest run on any koto at the floor. A pull request that lands before koto ships that read builds and runs the rest, and its description lists the marked criteria as unrun. The step stays open until a later pull request runs them on a koto that has the read. Where real koto can't build a case (a leg to the writer's own run, or to a session created after the writer), a `KOTO_BIN` fake answers the chain read, as step 9's suite fakes koto. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `standing-provenance_engine_test.sh` and `standing-rule-write_engine_test.sh` keep passing, with their session-decider expectations moved from unreadable to the class this step reads.

**Dependencies**: Step 6, Step 9

**Files**: `skills/coordinate/scripts/state-schema.jq` (`rule_class`, `rule_why`), `skills/coordinate/scripts/standing-provenance.sh`, `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/requires.tsv`, `skills/coordinate/scripts/standing-cite_engine_test.sh` (new), `skills/coordinate/scripts/standing-provenance_engine_test.sh`, `skills/coordinate/scripts/standing-rule-write_engine_test.sh`, `skills/coordinate/scripts/state-schema_test.sh`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 11: a manager's row citing the owner's verified standing answer reads owner-said, and reads as a flagged inferred quote while the cross-session read fails

**Goal**: Gated as step 10, with only its owner-said criterion also waiting on koto's cross-session decision read. #2240 landed the evidence test: a cited decision reads owner-said only when it is the owner's answer that koto reads `verified`, to a question marked standing on the question or on the option chosen, the chosen option's `rule` being the row's What under the normalized match, and koto reads it in effect and governing. That test reads the answer, not where it was entered, so being a manager never makes a row the owner's or keeps it from being. This step's new behaviour is the cross-session case. A manager cites the owner's verified standing answer held in another session on the same host, the director's for instance, and the row reads owner-said exactly as it would in the session that holds the answer. `standing-provenance.sh` runs `decisions show` and `decisions content read` against the cited session and question, never against the manager's own. With koto's cross-session read failing, the citation reads unreadable with koto's failure as its `why`. The writer refuses the cited row (65), naming why, and the manager writes the ruling with today's `--standing rule --source inferred --what "<the ruling>"`, a flagged `inferred` row that is listed for confirmation until a later `--confirm` (step 13) cites the answer in place. Tests cover both paths.

**Acceptance Criteria**:

- [ ] (Waits on koto's cross-session decision read.) The owner answers a question raised in director D's session, marked standing, choosing an option whose `rule` is R, through a prompt this host checked. Manager M, dispatched by D, writes `--standing rule --what R --source "decision D <id>"`: it exits 0, and `--rules --id` reads `class` `owner-said`, `status` `in-force`, `confirm` false, `owner` `owner` and `pointer` `{"decision": "D <id>"}`. The same row seeded in D's own record reads the same object but for `standing` and `set` (`jq -S` after dropping those two), so where the answer was entered changes nothing.
- [ ] Fallback, which doesn't wait on the read: with a `KOTO_BIN` wrapper that makes `decisions show` and `decisions content read` exit non-zero for any session other than M's, M's write citing `decision D <id>` exits 65. Its message names the class `unreadable`, carries koto's failure and says to write the ruling as `inferred`, and nothing is written (every record key byte-identical by `cmp`, no entry added). A row with that Source seeded into M's record reads `class` and `status` `unreadable`, with a `why` beginning `koto can't read the decision:`.
- [ ] Under the same wrapper, `--standing rule --source inferred --what R` from M exits 0. The row reads `inferred`, `status` `unconfirmed` and `confirm` true, the handover read lists it under awaiting-confirmation, and `--rules --counts` prints `inferred 1` and `owner-said 0`.
- [ ] Under the same wrapper, a citation of an owner's answer held in M's own session still reads owner-said and writes (exit 0). Only the cross-session read fails, and a record citing both decisions reads the D row unreadable and the M row owner-said, so one unreadable citation leaves only its own rows unreadable.
- [ ] Regression lines for what #2240 landed, each read from M citing D's session on a koto with the cross-session read: an answer to an unmarked question, one choosing an option that sets no rule, one whose rule isn't the What, and one a later answer replaced each read `inferred` with distinct `why` values, and the write citing each exits 65. The same answer read from a store under another `KOTO_HOME` (a remote session's answer) reads `inferred`.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged and any changed `gate_scripts` digest recorded in `coordinate.compat.json`.

**Check**: Run `bash skills/coordinate/scripts/standing-cite-manager_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It raises and answers the questions in D's session the way `standing-provenance_engine_test.sh` does, binds M to D's request leg the way `testdata/coordinate-engine-lib.sh` binds a stand-in worker, and makes the failing cross-session read as a `KOTO_BIN` wrapper in its scratch directory that logs each call. The owner-said criterion runs on a koto whose cross-session decision read works; the fallback criteria run on any koto at the floor. As in step 10, a pull request landing before that read ships lists the owner-said criterion as unrun, and the step stays open until a later one runs it. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text.

**Dependencies**: Step 10

**Files**: `skills/coordinate/scripts/standing-provenance.sh` (only if the cross-session read needs a change), `skills/coordinate/scripts/state-stored-set.sh` (the refusal's message), `skills/coordinate/scripts/standing-cite-manager_engine_test.sh` (new), `skills/coordinate/references/state-keys.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 12: a reversed cited pause holds nothing and a reversed cited go-ahead lets nothing through, inside the pause read's bounds

**Goal**: Gated as step 10. Today `pause-read.sh` reads only `kind == "pause"` rows, plus go-aheads with an On, and gives each pause one of three states: `in-force`, `met` or `unreadable`. After this step it also reads the status of a pause or go-ahead row with a `decision` Source. It doesn't use `standing-provenance.sh --record`, which reads every citation with no bound. It calls the helper's one-decision mode (`<session> <id>`, its own 5-second deadline, exit 0) once per distinct cited decision, under a budget of its own. It works out every uncited row first, exactly as today. It then consults cited rows in record order, counting distinct decisions read. A row citing a decision already read shares that answer, and a row whose decision falls past the 16th, or whose read would start after 20 seconds have been spent, reads unreadable. That keeps a call inside koto's 30-second action limit, so padding a record with citations can delay work but never hides a pause. A pause whose citation reads superseded (a reversal koto marks verified) is left out of the `pauses` list, the way a non-pause row is, so every caller of the read (pick-facts, land-check, land-merge, quiet-check, deferral-check, wait-target, board-lib, state-read, progress-view), each treating any state other than `met` as holding, needs no new state. The handover read's superseded list shows that pause. A pause whose Until is met stays met even when its citation is unreadable, since a citation ends a pause only by reversal. An unmet pause whose citation is unreadable holds. A pause whose only reversal is asserted keeps holding. A cited go-ahead lets its unit through only when it reads owner-said or dispatcher-said, in force, with no asserted reversal. An inferred, unconfirmed, unreadable, superseded or asserted-reversal one grants nothing. It is left out of `go_aheads`, so `covers` and `through` ignore it as they would an absent row. The class is `rule_class` with step 10's own-run and leg tests, which need the record's session. So `pause-read.sh` gains `--session S`, and every caller that holds the session passes it. Without `--session`, a go-ahead citing a session decision grants nothing. Every cited row that reads unreadable is listed in a new `unread` key, each as its Standing row plus `why`, the way `pauses` lists each row plus `state`. The row's Source names the session koto couldn't read, so a person can act. The key is printed only when such a row exists. A record with no cited pause or go-ahead pays no koto read and prints what it prints today.

**Acceptance Criteria**:

- [ ] A Standing file with no `decision` Source on any pause or go-ahead (today's `pause-read_test.sh` fixtures, and step 1's record A, whose `decision` row is a `rule` row) gives output byte-identical (`cmp`) to today's release on the same input, kept as testdata files. A `KOTO_BIN` wrapper's call log stays empty.
- [ ] After the owner reverses a cited pause on Feature 2 through the run's newest member, with a reversal standing `verified`, the pause read lists no pause for it, `covers` gives null for Feature 2, `pick-facts.sh` marks Feature 2 free, and the dispatch check doesn't refuse it as `paused`. On a record that also holds a `rule` row, `state-handover.sh` lists that pause under `superseded`, with its reversal and reason. The handover's `rule_lists` trigger is unchanged.
- [ ] A cited pause whose only winning reversal stands `asserted` still holds: it is in `pauses` with `state` `in-force`, `covers` names it for its unit, and pick marks the unit paused.
- [ ] A cited pause reading in effect holds by its Until exactly as an uncited one does, whatever its class: an `inferred`-class cited pause with an unmet `lifted` Until reads `in-force`.
- [ ] With a `KOTO_BIN` fake that exits non-zero on `decisions show`, a cited pause whose Until is met (a `time` pause past `BL_NOW`) reads `met`, and a cited pause whose Until is unmet reads `unreadable` and covers its unit. The read exits 0.
- [ ] With `--session` naming the record's session, a cited go-ahead on Feature 1 under an `all` pause lets Feature 1 through (`covers` null, `through` naming it) when it reads owner-said in force, and when it reads dispatcher-said in force. It grants nothing, so it isn't in `go_aheads`, `through` has no Feature 1 key and `covers` names the `all` pause, when it reads inferred (a person judgment), unreadable, superseded, or in force with an asserted reversal. Run without `--session`, a go-ahead citing a dispatcher's session decision grants nothing.
- [ ] Uncited first: with a fake koto that sleeps past the helper's deadline on every call, an uncited `all` pause later in record order than five cited pauses is still read, and `all` names the first in-force or unreadable pause on `all` in record order, as today.
- [ ] The 16 bound: with 17 cited pauses citing 17 distinct decisions and a fast fake, the call log holds exactly 16 `decisions show` calls, in the record order of their rows. The 17th row reads `unreadable` and holds, and its `unread` entry's `why` names the 16-decision bound. With 20 cited rows citing 3 decisions, the log holds 3 `decisions show` calls, and every row citing one decision reads the same state.
- [ ] The 20-second budget: with a fake that sleeps 6 seconds on every call, every logged call starts within 20 seconds of the read's start, the read exits 0 within 26 seconds, and each row it didn't reach reads `unreadable`, with a `why` naming the time budget.
- [ ] Each cited row that reads unreadable, pause or go-ahead, appears once in `unread` as its Standing row (its `source` naming the cited session and id) plus `why`: the helper's own, or the bound's past either bound. The output has no `unread` key when no cited row reads unreadable.
- [ ] The read still exits 2 for a file it can't read and for a condition read that runs out of time, and 64 for a usage error, as today. No unreadable citation gives a non-zero exit.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged and the new `gate_scripts` digest recorded in `coordinate.compat.json`.

**Check**: Run `bash skills/coordinate/scripts/pause-cite_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. The reversal, asserted and class criteria run on real koto sessions in the scratch store, with the pause and go-ahead rows seeded from fixed testdata files. The bound, budget and failure criteria point `KOTO_BIN` at fakes in the scratch directory that log each call with its start time. The suite compares today's outputs with `cmp` and the lists with `jq -S`. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `pause-read_test.sh` gains the no-citation byte-identical case offline, and `pause_engine_test.sh` keeps passing unchanged.

**Dependencies**: Step 9, Step 10

**Files**: `skills/coordinate/scripts/pause-read.sh`, the callers that pass `--session` (`pick-facts.sh`, `land-check.sh`, `land-merge.sh`, `quiet-check.sh`, `deferral-check.sh`, `wait-target.sh`, `board-lib.sh`, `state-read.sh`), `skills/coordinate/scripts/pause-read_test.sh`, `skills/coordinate/scripts/pause-cite_engine_test.sh` (new), `skills/coordinate/scripts/testdata/standing-rules/`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 13: --confirm cites a row in place, --end follows the cited-row rules, and a superseded row's place against the rule cap is settled

**Goal**: Gated as step 10. Three writer changes and two read changes for cited rows. `state-stored-set.sh --session S --confirm s<n> --source "decision <session> <id>" --by <who>` adds a citation to a row with no Source or one reading `inferred`, in place. It keeps id, kind, On, Until, What and Set, and applies the same refusals as a new citation: the version floor, the decision reading owner-said or dispatcher-said and in effect, the What match. On an event row it sets Owner to koto's decider, so the Owner-must-match rule never strands a relayed row whose free-text Owner was spelled differently. It writes an entry naming the old and new Source and the old Owner. `--end` refuses a cited row whose decision is in effect and names `koto decisions reverse` instead. It accepts a cited row only when three things hold: the decision reads `reversed` by a reversal koto marks `verified`; that reversal is older than this run member's start, the creation time in the session's koto header (`coord-log.sh run-start`); and the brief this member started with no longer states the row's words, by the intake's normalized match over Decision 10's candidate set. That brief means every brief `record/host` names under a `briefs:<label>` key, and with none named no brief states the row. So the successor after a reversal always sees the superseded row before it can go, and the row outlives brief prose that repeats it. `--by` stays required. A cited row that reads unreadable, or whose only winning reversal stands asserted, ends only with `--end s<n> --by <who> --authorized-by "decision <session> <id>"`. The authorizing decision must read owner-said by the evidence test, in effect, and its subject must name the row as `<session> s<n>`: for an owner's answer, the chosen option's label (koto's `subject.text`) holds that token. `--authorized-by` on a row that reads neither unreadable nor asserted is refused. The writer writes an entry naming that decision and the session koto couldn't read, and the handover read's authorized-by list shows the ending. The intake's duplicate test keeps matching superseded rows, so a sentence the owner reversed doesn't come back as a fresh inferred row. A superseded row counts against the 120-rule cap but not the 60-inferred one. The start report (the handover read's superseded list) names each superseded row `--end` would now accept, through an `endable` field on each row, true exactly when `--end` would accept it, so the cap can't fill with rows nobody can see are ready to go.

**Acceptance Criteria**:

- [ ] `--confirm s<n>` on an `inferred brief` rule row, citing an owner-said decision whose rule is the row's What, exits 0. The row's `standing`, `kind`, `on`, `until`, `what` and `set` are byte-identical to before (compared field by field with `jq -S`), `source` is the new citation, `--rules --id s<n>` reads `owner-said` with `confirm` false, and the row has left awaiting-confirmation. One entry is added, naming the old Source, the new Source and the old Owner.
- [ ] `--confirm` on a relayed go-ahead whose Owner reads `the owner` (free text), citing a decision whose decider koto records as handle `owner`, exits 0 and sets Owner to `owner`. Every other field stays byte-identical, and the row reads owner-said.
- [ ] `--confirm` refuses (65, nothing written: every record key byte-identical by `cmp`, no entry) a citation the writer would refuse as a new one (reading inferred or unreadable, reversed, a What that isn't the rule or whole reason, below the floor), a row whose Source is `skill`, `doc` or `pinned`, a row already reading owner-said or dispatcher-said, and an id the record doesn't hold. A missing `--by` or `--source` is a usage error (64).
- [ ] `--end` on a cited row in effect exits 65, its message naming `koto decisions reverse`, and nothing is written. `--end` on an uncited row ends it exactly as today (exit 0, same entry text).
- [ ] `--end` on a cited row superseded by a verified reversal recorded before this member's start, whose words the member's brief no longer states, exits 0 and writes today's `end` entry. Each of these exits 65, naming the unmet condition, with nothing written: the reversal is younger than the member's start; the brief still states the row's What under the normalized match (differing only by case, whitespace or trailing punctuation); the only reversal stands asserted, where the message points to `--authorized-by`.
- [ ] `--end s<n> --by <who> --authorized-by "decision <session> <id>"` on a row reading unreadable, with an owner-said decision in effect whose chosen option's label holds `<record session> s<n>`, exits 0. It writes an entry naming the authorizing decision and the session koto couldn't read, and the handover read's `authorized-by` list then holds that row. The same holds for a row whose only reversal stands asserted, where the entry names the reverser. Each of these exits 65 with nothing written: an authorizing decision reading inferred or dispatcher-said; one not in effect; one whose subject names another session's `s<n>` or another id; and `--authorized-by` on a row that reads neither unreadable nor asserted.
- [ ] The intake on a brief stating a sentence whose normalized text equals a superseded row's What writes no row for it, and the handover read's superseded list gives that row `endable` false. Once the brief no longer states it, the same row reads `endable` true. Every other superseded row's `endable` matches what `--end` on it returns (0 or 65), checked row by row.
- [ ] Caps: on a record holding 60 rows reading inferred, one of them a `decision` row reading inferred and superseded by a verified reversal, an `inferred` rule write exits 0. With that row's reversal removed it exits 65, naming the 60-inferred cap. On a record holding 120 rule rows, one of them superseded, a rule write exits 65, naming the 120 cap. The intake's room counts the same way.
- [ ] `--rules --counts` on a record holding superseded rows is byte-identical (`cmp`) to its output before this step: a superseded row still counts in its class.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged and the new `gate_scripts` digest recorded in `coordinate.compat.json`.

**Check**: Run `bash skills/coordinate/scripts/standing-confirm-end_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It records the owner's answers and the reversals on a scratch store (a successor started by `--supersede` before or after the reversal, to put the reversal on either side of the member's start), names the member's brief with `--host briefs:<label>`, seeds the cap records from fixed testdata files, and makes an unreadable citation with a `KOTO_BIN` wrapper. Every command is written out in the script with session names and Sources as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `brief-intake_engine_test.sh` gains the superseded-match case, and `state-stored-set_test.sh` gains the `--confirm` and `--authorized-by` usage cases offline.

**Dependencies**: Step 7, Step 10

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-schema.jq` (`rule_cap_counts`, `endable`), `skills/coordinate/scripts/state-handover.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/brief-intake_engine_test.sh`, `skills/coordinate/scripts/standing-confirm-end_engine_test.sh` (new), `skills/coordinate/scripts/testdata/standing-rules/`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 14: each kind of successor writes a carry acknowledgement that satisfies the handover gate, and a successor reads owner-said only by the evidence test

**Goal**: Once koto is at the version floor step 10 checks, the writer refuses (65) a new event row that names a person in Owner with no `decision` Source, and this step lands that refusal together with the carry acknowledgement forms that satisfy it, so no successor is left unable to hand over. An Owner names a person unless `koto status <Owner>` exits 0 on the writer's store and that session isn't the writer's own session or a member of its run, back through koto's supersede fence (step 10's own-run test). Any other exit reads as a person, a session on another host included, and so does an Owner naming the writer's own run, so a coordinator can't close its own gap by naming itself (the design's 2026-11-29 line). The refusal covers every new `--standing` go-ahead, approval, answer and assignment row, the carry acknowledgement the handover gate's `carry-unacknowledged` gap asks for among them. It doesn't cover a pause: a pause only holds, and the readers that enforce it never look at Owner, so a person's pause is still written at once, uncited, and reads relayed. It doesn't touch rows already on the record, rows a carry or takeover copies, `--end`, or anything written below the floor, where the writer behaves exactly as today. The gate asks for an acknowledgement as it does at main: at discipline scope, from a rotation that carried its predecessor, until a go-ahead closes the gap. A takeover inherits the chain start, so a takeover after the acknowledgement isn't asked again, and only a takeover while the gap is still open writes one. This step doesn't widen the gate to takeovers or roadmap scope. Each kind of successor gets a form the gate then accepts. A taken-over successor raises the acknowledgement as a question marked standing, the option adopting it carrying its words as the option's `rule`, and once the owner answers writes `--standing go-ahead` citing that answer: it reads owner-said by the evidence test, never by being a director, its top-level standing or where the answer was given. A person decision a successor records itself, with no answered prompt behind it, reads inferred, and outside the one exception below the writer refuses it. A carried run (a rotation's `state-open.sh --carry`) may instead cite a person decision entered in its own session: the writer accepts that one citation although it reads inferred, the row reads `confirm` true, satisfies the gate and nothing else (it never grants, widens a grant or closes another gap), and the handover read lists it under awaiting-confirmation for the run's next fenced member. A manager's successor never enters a person decision. It cites a session decision its director records acknowledging the carry, which reads dispatcher-said through a `leg` (step 10's leg test), and otherwise, including while koto's cross-session decision read fails, writes today's uncited event row naming the director's session as Owner, which reads relayed and which the refusal allows, since a session name isn't a person. Every form also meets step 10's cited-row checks: What equal to the decision's whole reason (or, for an owner's answer, the chosen option's rule) by the normalized match, and Owner equal to koto's decider. The `carry-unacknowledged` fix text names the cited forms once koto is at the floor. The gate's own test, a go-ahead set at or after the run's chain start that the carry didn't bring, is unchanged.

**Acceptance Criteria**:

- [ ] With koto at the floor, `state-stored-set.sh --session S --standing go-ahead --what "the carried state is acknowledged" --owner alice` exits 65, writes no key and appends no entry (every `record/` key `cmp`-identical, entry count unchanged), and its stderr names `standing.s<n>`, the Owner `alice`, and says a person's word is written citing a `decision` Source. The same refusal holds for `approval`, `answer` and `assignment` rows naming `alice`, for an Owner naming a session that doesn't exist on the store, and for a go-ahead whose Owner names the writer's own session or an earlier member of its run (its message naming the run).
- [ ] With koto at the floor, `--standing pause --on <unit> --what <text> --owner alice` exits 0 and reads `class` `relayed`, `owner` `alice`, and `pause-read.sh` holds the unit by it exactly as on a koto below the floor.
- [ ] With koto at the floor, the same go-ahead with `--owner` naming a koto session that exists on the store (the director's session) exits 0, and its `--rules` object reads `class` `relayed`, `owner` that session name, `confirm` false and `status` `in-force`.
- [ ] Below the floor (a `KOTO_BIN` wrapper answering step 10's floor read as older than the floor), the `alice` go-ahead exits 0 and leaves `record/standing` and the new entry byte-identical (`cmp`) to what today's release writes for the same call on the same seeded record, kept as a testdata file; `carry-unacknowledged`'s fix text there is byte-identical to today's.
- [ ] A record holding uncited event rows naming people, seeded verbatim from a testdata file, still reads through `--rules` (each `relayed`), carries with `state-open.sh --carry` and is taken over with `coordinate-open.sh` with its successor's `record/standing` byte-identical to the predecessor's, and an `--end` on one of those rows exits 0, all with koto at the floor.
- [ ] Taken-over successor: on a discipline rotation that carried its predecessor and whose `--check` lists `carry-unacknowledged`, a second Claude session takes the run over (`outcome=continued`); its `--check` still lists the gap. It raises a question marked standing to `person:owner` whose acknowledging option's `rule` is `The carried state is acknowledged.`, the owner answers it (`shirabe question answer` exits 0), and `--standing go-ahead --what "The carried state is acknowledged." --owner <koto's decider handle> --source "decision <answer session> <answer id>"` exits 0. Its `--rules` object reads `class` `owner-said`, `status` `in-force`, `confirm` false, and `--check` then exits 0.
- [ ] In that successor, each of these is refused (65, nothing written) with a message naming why: a person judgment the successor records itself (`koto decisions record ... --by person:<handle> --surface terminal`) cited as the acknowledgement, naming `inferred`; the owner's answer choosing the option that sets no rule, naming that it sets no rule; and the right answer cited with an Owner other than koto's decider, naming the decider.
- [ ] Carried run: in the rotation that made the carry, a person decision entered in its own session with reason `The carried state is acknowledged.`, cited by `--standing go-ahead` with that What and Owner the decider's handle, exits 0. Its `--rules` object reads `class` `inferred`, `confirm` true, `under_session_grant` false and `session_allows` `[]` under a fake niwa answering bound with grant `merge-pr`; `--check` exits 0 (the gap closed), and the handover read's awaiting-confirmation list holds exactly that row.
- [ ] The carried run's exception holds only for that row: in the same run, a second go-ahead citing another own-session person decision after the gap closed, an `approval` or `rule` row citing one, a go-ahead citing a person decision entered in another session, and, after the carried run is taken over while the gap is still open, the new member's go-ahead citing a person decision it entered itself (a taken-over successor is a root, so it acknowledges through the owner's answer), are each refused 65 with a message naming `inferred`, and on a record with no carry (no `coord/predecessor_carry.json`, no `record/rotation` predecessor) the same citation is refused the same way.
- [ ] After that carried run is taken over through koto's fence, the new member's handover read lists the inferred acknowledgement under awaiting-confirmation with `confirm` true, and its `--check` exits 0 (the carried acknowledgement still closes the gap; nothing asks again).
- [ ] Manager's successor, with the leg: a discipline-scoped manager (the gate asks no roadmap run) dispatched by a director through a request leg (the koto-written `koto/links/dispatched-by/` key) is carried; the director records a session decision in its own session with reason `The carried state is acknowledged.`; the carried manager's `--standing go-ahead --what "The carried state is acknowledged." --owner <the director's session> --source "decision <director session> <id>"` exits 0, reads `class` `dispatcher-said`, `status` `in-force`, `confirm` false, and `--check` exits 0.
- [ ] Manager's successor, with no leg: a manager linked to its director only by its own opener's link (no request leg) gets the same citation refused 65, naming that the decision reads neither owner-said nor dispatcher-said; the uncited go-ahead naming the director's session as Owner then exits 0, reads `relayed`, and `--check` exits 0. A manager's successor citing a person decision it entered itself is refused 65 in both cases.
- [ ] Fallback while the cross-session decision read fails: with a `KOTO_BIN` wrapper that fails `decisions show` for the director's session and runs the real koto otherwise, the leg-dispatched manager's citation is refused 65 with a message naming that koto can't read the decision, nothing is written, and the uncited go-ahead naming the director's session as Owner exits 0, reads `relayed` and closes the gap. With the wrapper removed, the cited form exits 0 as in the leg criterion.
- [ ] With koto at the floor, `carry-unacknowledged`'s fix text names `--source "decision <session> <id>"` and no longer offers `--owner <who>` uncited; the gap's name, its `carry` object and the test that closes it are unchanged.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0, with `compat` unchanged from the base's and the new `gate_scripts` digest recorded in `coordinate.compat.json`: `state-handover.sh` and `state-stored-set.sh` are scripts the template's gates run, and the reconcile gate's exit means what it means today.

**Check**: Run `bash skills/coordinate/scripts/carry-acknowledgement_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It makes the owner's verified answers with `shirabe question raise` and `shirabe question answer` under a set `CLAUDE_CODE_SESSION_ID`, as `standing-provenance_engine_test.sh` makes them, and needs that suite's shirabe build; it takes the second Claude session for each takeover from `CLAUDE_CODE_SESSION_ID` as `coordinate-takeover_engine_test.sh` does, builds the leg-dispatched manager the way step 10's `standing-cite_engine_test.sh` does, and puts step 5's fake niwa first on PATH. The below-floor and failing-read cases use `KOTO_BIN` wrappers in the scratch directory that log their arguments and exec the real koto except for the one call they fail or answer. Every command is written out in the script with session names, Sources and Owners as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `state-stored-set_test.sh` gains the below-floor case without koto.

**Dependencies**: Step 10

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-handover.sh`, `skills/coordinate/scripts/state-schema.jq` (the carried run's exception, if `rule_class` or `rule_why` carry it), `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/carry-acknowledgement_engine_test.sh` (new), `skills/coordinate/scripts/testdata/carry-acknowledgement/` (new), `skills/coordinate/koto-templates/coordinate.md` (the reconcile directive's go-ahead call), `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/check-skill.tsv`

### Step 15: every tick's gate output lists the rule ids in force, after a reversal no tick lists the reversed rule as in force, and the gate refuses a tick from a session that isn't the record's driver

**Goal**: The reversal check's observation that doesn't rest on entries naming a Standing id. A new read mode, `state-stored-set.sh --session S --rules --in-force`, prints the ids of the Standing rows still in force, read through the same `--rules` objects every other reader uses, so a row whose cited decision reads superseded is left out the moment koto reads its reversal; it reads and never writes. The coordinate template gains a command gate on `pick_facts`, the state every tick passes through before it picks work. `wait`, the hub, can't hold it: the template keeps `wait` free of gates so an idle tick appends nothing to the log. So "every tick" in this step means every tick that reaches `pick_facts`. koto's `gate_evaluated` event keeps a command gate's exit code and the findings it prints, never its raw stdout. At most 50 findings are kept per event, each message at most 1000 bytes. So the gate prints the in-force ids as koto finding lines (`::koto-finding::`, in the form koto's findings parser takes), each message reading `in-force:` followed by space-separated ids in record order, split across as few findings as fit in 1000 bytes each. An empty list prints the one message `in-force: none`. A reviewer reads, from koto's log of each run member, every such tick after a reversal's time and sees the reversed id absent. The gate passes whatever the rows say: listing rules never stops a tick, and a cited row koto can't read is listed as it reads (unreadable rows still hold or restrict). A record read failure exits 2 and the tick stays put, as every other read gate does. The template's structure changes, so its compat number moves: the new fingerprint is listed at one above the base table's `compat`, the earlier fingerprints keep their numbers, and `gate_scripts` is re-recorded. As with every compat move, a run compiled at the base's number is refused at takeover as `template-incompatible`, naming both numbers. A lineage live at release time continues through the opener's template-change carry once its run finishes or is cancelled, which writes a fresh `record/meta` at the new compat. The pull request's description and the release notes say so. The same gate carries the gate half of the design's driver check, which step 19 leaves out: it refuses a tick whose driving Claude session isn't `record/meta.driver`, judging a run with no driver as step 19's writer does (its coordinator row empty, naming the writing session, or the writing session's name unreadable lets it through). That half depends on koto setting the tick's driver id on every gate (tsukumogami/koto#600), which it doesn't today, and the name the gate reads it from is that issue's to settle, so the driver half's exact criteria are written when it lands. Until koto sets the id, the gate makes no driver check: a tick with no driver id passes, as step 19's writer passes a write with no Claude session id (its D11 case), and the writer check stays the whole guarantee against a stray copy.

**Acceptance Criteria**:

- [ ] On a record holding an owner-said cited rule `s3`, a relayed go-ahead `s4`, an inferred brief rule `s5`, a `skill` row `s6` and a `decision` row `s7` koto can't read, `--rules --in-force` exits 0 and prints exactly `s3`, `s4`, `s5`, `s6`, `s7`, one per line in record order, checked with `cmp` against the expected text held in the test.
- [ ] After the owner reverses `s3`'s decision with a verified reversal (`koto decisions reverse`, through the run's newest member), `--rules --in-force` prints the same lines without `s3`, and `--rules --id s3` reads `status` `superseded`. After an asserted-only reversal of the same decision on a copy of the record, `s3` is still listed.
- [ ] `--in-force` with `--counts` or with `--id` exits 64 and prints nothing on stdout; `--in-force` without `--rules` exits 64. Its output on a record whose Standing is empty is empty, with exit 0.
- [ ] On a run opened from the changed template, each tick through `pick_facts` appends a `gate_evaluated` event for the new gate whose findings, joined in order after their `in-force:` prefix, give the ids `--rules --in-force` printed at that tick; the test reads them from the run's state log with `jq`. A record holding 300 in-force rows has its ids split across findings of at most 1000 bytes each, no id is cut across two findings, and the joined list equals the stdout list. An idle tick at `wait` appends no event, as on the base branch. Ticks before the reversal list `s3`; every tick after the reversal's time lists the others and not `s3`. The same holds in a manager's record holding its own row citing the same decision.
- [ ] The gate passes (the tick moves on as it did before the change) on a record whose rows include a superseded row, an unreadable `decision` row and an unconfirmed inferred row, and on a record with no `rule` row. A `KOTO_BIN` wrapper failing the gate's `record/standing` read makes the gate fail and the state stay where it was, with the read's reason on stderr.
- [ ] With no driver id in the gate's environment (today's koto), a tick on a driven record from a Claude session other than the driver passes the gate exactly as a tick from the driver does; nothing in the gate reads `CLAUDE_CODE_SESSION_ID`, which koto doesn't pass a gate.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0 with `compat` one above the base's, the new fingerprint listed at that number, every fingerprint the base lists still listed at its own number, and the new `gate_scripts` digest recorded. The same check against a table that keeps the base's `compat` with the new fingerprint fails with `check-template-compat: ` naming the unlisted structure.
- [ ] A takeover (`coordinate-open.sh` as a second Claude session) of a run compiled from the base branch's template prints `refused=template-incompatible`, naming the base's compat number and the new one, and leaves the run's state log with no `session_superseded` event.
- [ ] Every other gate's output, and every existing engine suite that ticks the template, gives the result it gives on the base branch, with the gate's own `gate_evaluated` event the only addition to a tick's log.

The driver half's criteria are written when tsukumogami/koto#600 lands, from the design's proposed terms: a tick driven by `X_ID` on a driven record fails the gate as step 19's D1 write is refused, one driven by `D_ID` passes as in D2, and a run with no driver is judged by D15 to D17.

**Check**: Run `bash skills/coordinate/scripts/rules-in-force_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It seeds the rows with `koto context add` from testdata files as step 1 does, makes the owner's verified answer and its reversal as step 20's `standing-reverse_engine_test.sh` does, puts step 5's fake niwa first on PATH, opens and ticks runs from the shipped template, reads each run's state log under `koto session dir <run>` with `jq`, and compares the in-force lists with `cmp`. The base template for the compat and takeover cases is read from the base branch with `git show` into the scratch directory. Every command is written out in the script with session names and ids as separate arguments; nothing is downloaded and run, and no command is built from document or record text. `state-stored-set_test.sh` gains the `--in-force` usage cases without koto.

**Dependencies**: Step 12

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-schema.jq` (if the in-force set is a function there), `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/rules-in-force_engine_test.sh` (new), `skills/coordinate/scripts/testdata/rules-in-force/` (new), `skills/coordinate/references/state-keys.md` (the read mode), `skills/coordinate/check-skill.tsv`

### Step 16: SKILL.md tells a coordinator to raise the owner's typed rule as a question marked standing and cite the verified answer

**Goal**: The skill's text catches up with what steps 10 to 14 built. `references/loop.md`'s "A Rule the Owner Types" already carries the owner-said procedure (record an undecided attempt, raise the rule with `shirabe question raise --to person:owner` marked standing, its adopting option's `rule` carrying the owner's wording and scope, present it in that turn, and write the row citing the answer once `shirabe question answer` exits 0); this step puts it in `SKILL.md`, adds the manager rule (a manager cites its director's decision, which reads dispatcher-said through a leg, and never enters a person decision in its own session), replaces the template's "When a person's word arrives, on the record's thread or anywhere else" passage and `references/state-keys.md`'s "the person as owner and yourself as relayer" with the cited forms (a person's word becomes a cited row; a director's session ruling handed down with no leg is an uncited row naming the director's session as Owner, or an `inferred` rule row), drops "yourself as relayer" everywhere it is still said, and states the restrict-only rule for rows `rule_grants` refuses (an inferred, `pinned`, unreadable or superseded row, or one an asserted reversal names, never grants a step, widens what a grant allows or satisfies a check, the carried run's carry acknowledgement being the one row that satisfies the handover gate). It also gives the carry acknowledgement's three forms from step 14 in the reconcile directive and in `loop.md`. These are the passages tsukumogami/shirabe#1449 changed; it merged before this plan's citation steps, so this step edits its wording in place rather than waiting on it, keeping its reviewer and dispatcher terms. The evals the change touches are updated in the same pull request.

**Acceptance Criteria**:

- [ ] `SKILL.md` says a rule the owner types becomes a standing rule only through a question marked standing raised to the owner, presented in that turn, and cited once `shirabe question answer` exits 0, and that being the top coordinator doesn't make a coordinator's own record of the owner's words the owner's.
- [ ] `SKILL.md` and `references/loop.md` say a manager cites its director's decision and never enters a person decision in its own session, and that a director's ruling handed down with no leg is written as an uncited row naming the director's session as Owner, or as an `inferred` rule row.
- [ ] `grep -rn 'yourself as relayer' skills/coordinate` and `grep -rn 'on the record.s thread or anywhere else' skills/coordinate` each find nothing, and the replacement passage in `coordinate.md` tells the coordinator to cite a decision for a person's go-ahead, approval, answer or assignment, never to type a person's name as Owner of an uncited row of those kinds, and to write a person's pause at once, uncited, naming the person.
- [ ] `SKILL.md` states the restrict-only rule naming each row `rule_grants` refuses and the one exception, the carried run's carry acknowledgement, which satisfies the handover gate and grants nothing else.
- [ ] The reconcile directive and `loop.md` give the carry acknowledgement's forms: the owner's verified standing answer for a taken-over successor, a person decision in its own session for a carried run (read inferred, listed for the next fenced member), and the director's session decision or the uncited row naming the director's session for a manager's successor.
- [ ] `skills/coordinate/evals/evals.json` changes these scenarios: `new-decision-mid-run` (6) no longer expects an uncited `--owner` naming a person on a go-ahead, approval, answer or assignment row, the kinds step 14 refuses; `a-scheduled-pause-holds-dispatch-and-merge` (30) keeps its uncited pause naming a person, which step 14 still allows, and changes only if it names the coordinator as relayer; `rotation-start-carries-reasoning` (21) expects a cited acknowledgement; `a-persons-comment-on-the-record-is-relayed` (28) no longer expects the coordinator named as relayer. It adds one scenario where a manager handed its director's ruling cites the director's decision and enters no person decision, and one where a carried run's acknowledgement is written in its own-session form and the coordinator says it reads inferred and waits for the next fenced member to confirm. Each new scenario has an `expected_output`, `expectations` and a unique `id`.
- [ ] `bash skills/coordinate/scripts/rule-coverage_test.sh` exits 0, with any row whose phrase the rewording removes pointed at its new carrier.
- [ ] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --base-table <the base branch's coordinate.compat.json>` exits 0 with `compat` and `fingerprints` unchanged: the change is directive text only.

**Check**: Read the passages each criterion names in `SKILL.md`, `references/loop.md`, `references/state-keys.md` and `koto-templates/coordinate.md`, and the changed and new scenarios in `evals/evals.json`; run `scripts/check-skill.sh --changed coordinate`, which exits 0 (it checks the evals file's shape), and `bash skills/coordinate/scripts/rule-coverage_test.sh`, which exits 0. The evals themselves run in the release precondition, not here.

**Dependencies**: Step 5, Step 8, Step 11, Step 14

**Files**: `skills/coordinate/SKILL.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/evals/evals.json`, `skills/coordinate/scripts/testdata/rule-coverage.tsv` (only if a phrase moves)

### Step 17: on a fixture lineage, the five outcome checks each hold, and the unsourced count rises within its threshold

**Goal**: An end-to-end walkthrough a reviewer can rerun, built as an engine suite. It builds a discipline-scoped fixture lineage on a scratch koto store, since the handover gate asks only discipline runs: a first member seeded as a record from before the change (uncited event rows naming people, a brief, no `rule` row), then at least six successions, mixing takeovers through koto's fence and rotation carries, each succession the handover gate asks (a rotation carry, and a takeover while the gap is still open) writing its carry acknowledgement in one of step 14's forms, plus a discipline-scoped manager dispatched through a leg by one of the director's members whose own rotation successor acknowledges through its director's session decision. Across the successions the briefs re-copy their predecessor's sentences, one rewords a sentence, one restates a rule the owner reversed, and one adds a new sentence; the owner reverses one cited rule at a middle member, with at least two successions after it. The suite then runs the design's five checks (How a reviewer checks each outcome) with the observations this plan adds: the Run `rules` objects for the old lineage, the tick gate's in-force list in koto's log for the reversed rule, and the accretion threshold. That threshold runs `--rules --counts` on each member oldest to newest and passes when the inferred count rises by no more than one per three successions over its starting count (the first member under the change, after its intake), so over six successions a rise of three or more fails. The suite prints the per-member counts and the rise, so the rise the brief-prose gap allows shows: the added sentence rises it by one, and nothing else in the fixture should. The carried run's inferred acknowledgement is confirmed by its next fenced member with step 13's `--confirm`, so it doesn't accrete.

**Acceptance Criteria**:

- [ ] An old lineage keeps its rules: the first successor's `--rules` holds one object per row of the pre-change member's `record/standing` (read with `koto context get`), each class `relayed` with the same `owner` and `said` as that row's Owner and Set; each rule sentence of the first brief is an `inferred` row whose pointer names the brief's label and digest; and its Run `rules` objects list every skill and workspace rule file with kind `skill` or `workspace` and a digest equal to `sha256sum` of the file, while no Standing row's What is a line of those files.
- [ ] Three sources on request: on the newest member, `--rules --id` for an owner-said row, a relayed row and a `skill` row gives each a `class`, a `said` and a `pointer`; `koto decisions show` on the first pointer, the entry the second names, and the file at the third's commit each hold the row's words. Every row with no source anywhere has a Source starting `inferred`, reads `confirm` true, is in the handover read's awaiting-confirmation list, and `--rules --counts` prints an `inferred` count above zero; the Run `reports-to` row is held by a Standing row, and on a copy with that Standing row removed the handover read names `reports-to-unsourced`.
- [ ] A reversed rule is never acted on: after the owner's verified reversal of `s<n>` with a reason, the next successor's `--rules --id s<n>` reads `status` `superseded` with `reversal` holding that reason, the decider and the time; the handover read lists it under superseded; every tick's `gate_evaluated` output for the in-force gate after the reversal's time, in the director's members and in the manager's, lacks `s<n>`; a reversed cited pause holds nothing in `pause-read.sh`'s output and a reversed cited go-ahead lets nothing through; no entry written after the reversal's time names `s<n>`; and a `--standing` write to the successor's record run as the earlier member's Claude session exits 10 with no entry appended.
- [ ] Unsourced rules stop accreting: `--rules --counts` on each member oldest to newest gives inferred and relayed counts equal, member by member, to the expected sequence held in the test; the inferred count rises by exactly one over the starting count across the six successions (the added sentence), within the limit of two; the brief restating the reversed rule adds no row; and the suite prints one `accretion` line naming the starting count, the newest count, the number of successions and pass.
- [ ] The threshold discriminates: on a variant of the fixture in which three successions each add a new brief sentence, the same check reports a rise of three and prints fail, and the suite counts that as the expected result.
- [ ] One home, one reversal: `koto context get <member> record/standing` shows the rule rows; `koto decisions show` on the reversed decision shows it reversed by a koto `reverse`; the reversed decision's id appears in no record key other than the Standing rows' Source cells (no `record/reversals` row, no other key), and no Standing row in any member holds a `class` or `status` key.
- [ ] Each succession whose `--check` listed `carry-unacknowledged` closed it with one of step 14's forms, every other succession's `--check` never listed it, and the suite names which form each asked succession used: at least one owner-said acknowledgement by a taken-over successor, one inferred own-session acknowledgement by a carried run confirmed by its next fenced member, and one dispatcher-said acknowledgement by the manager's successor.

**Check**: Run `bash skills/coordinate/scripts/rule-provenance-outcomes_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion and exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It seeds the pre-change member verbatim from testdata files, writes each later member's briefs from fixed testdata files, makes every successor with `coordinate-open.sh` or `state-open.sh --carry` under a set `CLAUDE_CODE_SESSION_ID`, makes the owner's verified answers and the reversal as `carry-acknowledgement_engine_test.sh` (step 14) and `standing-reverse_engine_test.sh` (step 20) do, puts step 5's fake niwa first on PATH, and reads every record, entry and state log with `koto context get`, `koto decisions show` and `jq`. Every command is written out in the script with session names, ids and Sources as separate arguments, so a reviewer can rerun any one by hand; nothing is downloaded and run, and no command is built from document or record text.

**Dependencies**: Step 3, Step 4, Step 11, Step 13, Step 14, Step 15

It also runs only after steps 18 and 20 land, as the Implementation Sequence table says; a step can name only earlier steps on its Dependencies line.

**Files**: `skills/coordinate/scripts/rule-provenance-outcomes_engine_test.sh` (new), `skills/coordinate/scripts/testdata/rule-provenance-outcomes/` (new), `skills/coordinate/check-skill.tsv`

### Step 18: a reading the coordinator acts on is written with an inferred rule row, the reports-to-unsourced gap catches one that isn't, and skill lines read with a date and a pointer

**Goal**: Landed in #1586. Built after step 6 and needing nothing from koto (the design's Decision 5), this records a reading the coordinator worked out for itself where a successor will see it. `--run reports-to` and `--run cap` take `--inferred "<sentence>"` and write the Run row and a `rule` row whose Source is exactly `inferred` in one write, with Owner and Relayed by blank. The handover read names `reports-to-unsourced` when the Run `reports-to` row names a session (its `<name> at <address>` form) that is neither a `koto/links/dispatched-by/<address>` key in the run's own session nor named, as a whole word, by a Standing row (a `rule` row of any Source, or an event row's What, Owner or Relayed by), so an inferred superior can't be carried forward silently. Each `--rules` object for a Run `rules` row keeps `run`, `kind`, `label` and `digest` and gains `class` (`skill-says` for a `skill-` label, `charter` for `workspace-`, `inferred` for any other), `said` (the row's Set) and `pointer` (`{label, digest, host: "rules:<label>"}`); `--rules --counts` counts them in those classes beside the Standing rows. These objects are read-time only: they carry no status, confirm or grant field, never print under `--id`, and the schema is unchanged. `SKILL.md` says a coordinator asked why it follows something answers from `--rules`, writing a behaviour `--rules` doesn't list as an `inferred` rule row first. Every part of the outline landed in #1586; `references/state-keys.md` was left to step 8, which owns that text.

**Acceptance Criteria**:

- [ ] `state-stored-set.sh --session S --run reports-to "director at coord-lead" --inferred "<sentence>" --by x` exits 0 and leaves the Run `reports-to` row and one Standing row `{standing: "s<n>", kind: "rule", on: "", until: "", what: <sentence>, owner: "", relayed_by: "", set, source: "inferred"}` with the same Set as the Run row, and adds exactly two entries in this order: the run entry (`Run reports-to set to director at coord-lead by x.`), then the rule entry `s<n> (rule): <sentence>. Source: inferred.`. `--run cap <n> --inferred` does the same for the cap, with the next id.
- [ ] With 60 inferred rule rows held, either `--inferred` write exits 65 naming the 60-inferred cap, makes no forge read, and writes neither the Run value nor the row (every `record/` key byte-identical, no entry added); at 120 rule rows (59 inferred) it names the 120 cap the same way. A sentence over 400 bytes, one holding a line break and one naming a private repository exit 65, a failed token read exits 2, and a cap outside 1-99 or a malformed `reports-to` exits 65, each writing neither row.
- [ ] `--inferred` on any other mode (`--run arguments`, `coordinator`, `rules`, `briefs`, `friction`, `role`, `--standing rule`, `--told`, `--rules`), given twice, empty (`--inferred takes the reading's sentence`) or with no sentence exits 64 with no koto or forge call and no key changed. Without `--inferred`, `--run reports-to` and `--run cap` write one Run row and one run entry and no Standing row, exactly as before.
- [ ] The `--inferred` row reads through `--rules --id s<n>` as `class` `inferred`, `status` `unconfirmed`, `confirm` true and `under_session_grant` false; the handover read lists it under `awaiting-confirmation`; and `--rules --counts` counts it under `inferred`.
- [ ] A `reports-to` naming a session with no dispatched-by link and no Standing row naming it lists `reports-to-unsourced`, and `state-handover.sh --check` exits 1 naming it, its fix text giving the `--inferred` write and the `koto session link <this run> --dispatched-by <address>` alternative. A link to another session, a sentence that doesn't name the address, and a row naming a longer name holding it (`coord-leader` for `coord-lead`) leave the gap; the `--inferred` write naming the address, a pinned rule row, a relayed event row's Relayed by naming it, and a real `koto session link <run> --dispatched-by <address>` each clear it. A `reports-to` naming a person (`the human`) lists neither reports-to gap, and a missing row still lists only `no-reports-to`.
- [ ] With the `--inferred` row stripped from a copy of the record's Standing, the handover read names `reports-to-unsourced`; with it put back, it doesn't.
- [ ] Each `--rules` object for a Run `rules` row is exactly `{run, kind, label, digest, class, said, pointer}`, with no status, confirm or grant field; `--rules --id s<n>` prints Standing objects only. On a record holding the five event kinds, the four rule rows of `testdata/standing-rules/rule-rows.json`, and 8 `skill-`, 3 `workspace-` and one other Run `rules` rows, `--rules --counts` prints its seven lines in order with `relayed 5`, `skill-says 9`, `charter 4`, `inferred 2`, `unreadable 1`, the counts adding up to the Standing rows plus the Run `rules` rows.
- [ ] Run `rules` rows change neither the fake niwa's call log nor any Standing object's `under_session_grant` and `session_allows`, and no column, kind or key is added to the record.
- [ ] `SKILL.md` holds the instruction to answer a source question from `state-stored-set.sh --rules` and to write an unlisted behaviour as an `inferred` rule row first, and the four new scenarios in `skills/coordinate/evals/evals.json` cover it. `coordinate.compat.json` holds the re-recorded `gate_scripts` digest with `compat` and the fingerprints unchanged.

**Check**: Run `bash skills/coordinate/scripts/rule-sources_engine_test.sh`, the engine suite that landed with this step and that `run-tests.sh --engine` picks up, and see one `ok` line per criterion it numbers, exit 0. It sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset and every koto call runs on a store under its scratch directory, and it reads the forge through the `testdata/gh` stand-in and niwa through a fake first on `PATH`. The offline cases are in `skills/coordinate/scripts/state-stored-set_test.sh` (the usage errors and the one-write cases) and `skills/coordinate/scripts/state-handover_test.sh` (the gap's cases), the Run objects and counts in `skills/coordinate/scripts/rule-files_engine_test.sh` and `skills/coordinate/scripts/standing-counts_engine_test.sh`; each exits 0.

**Dependencies**: Step 6

**Files**: `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-handover.sh`, `skills/coordinate/scripts/state-schema.jq`, `skills/coordinate/scripts/rule-sources_engine_test.sh` (new), `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/scripts/state-handover_test.sh`, `skills/coordinate/scripts/state-schema_test.sh`, `skills/coordinate/scripts/rule-files_engine_test.sh`, `skills/coordinate/scripts/standing-counts_engine_test.sh`, `skills/coordinate/scripts/standing-rule-write_engine_test.sh`, `skills/coordinate/SKILL.md`, `skills/coordinate/evals/evals.json`, `skills/coordinate/check-skill.tsv`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 19: a write from a session that isn't the record's driver is refused, so a stray copy can't write a reversal or anything else into its successor's record

**Goal**: Landed in #1676. Built with step 6 and needing nothing from koto (the design's Decision 6, part 2), this is the writer check only. It runs as the last step of `lib_write_guard`, so every caller (`state-stored-set.sh`, `state-write.sh`, `state-decision.sh`, `state-hold.sh`, `roadmap-status.sh` and `state-open.sh`, and the scripts that write through them) and `state-entry.sh`'s post refuse a write whose Claude session isn't `record/meta.driver`, whatever the writer's local koto store says about the fence. A refusal exits 10, prints nothing on stdout, writes one stderr line opening `<prog>: refused: driver:` that names both sessions, and writes no key and appends no entry; `--skip-session-checks` skips it with the rest of the guard. Two writes go through on any record whose driver, if it has one, reads as an id: one to a record with no `record/meta` yet (a fresh seed), and one from a writer with no Claude session id, even on a driven record, which leaves a process outside any Claude session able to write a driven run's record, bounded only by the existing write guard ahead of the check. A `record/meta` that can't be read, or a `driver` that isn't a Claude session id (an empty string included), refuses. A record with no driver (a run nobody has taken over) is judged by the test `coordinate-open.sh` already uses for such a run: the write goes through when the run's coordinator row is empty, names the writing session, or the writing session's name can't be read. Its precondition landed in the same pull request: a carry (the opener's, and `state-open.sh --carry`) puts the carrier's own Run coordinator row into the state it copies, dropping the `told` and `pending` rows as a `--run coordinator` write does and posting that write's address entry right after the copy, so no guarded write after the copy, a rotation carry's window among them, is refused. That changes the every-key-copied carry contract in the session-record design's Decision 6 (`docs/designs/current/DESIGN-coordinator-session-record.md`), and the pull request's first commit amends that design before any carry code changes: it names the carry's fresh `record/meta` and the in-copy coordinator row as the two exceptions to every key copied, and lists the takeover's existing post-copy writes (tsukumogami/shirabe#1555). The pull request also makes an import on a koto too old to take the copy over record the importing session as the copy's driver before it writes `record/host`. The tick gate's half of the check is step 15's; until it lands, a write that bypasses the writer scripts goes unrefused. A predecessor writing its own superseded run from a store that lacks koto's fence isn't refused either, which is koto's gap (tsukumogami/koto#601). The check reads the driver and then writes, so it isn't a compare-and-set, and a copy running a plugin from before this step doesn't refuse its own writes.

**Acceptance Criteria**:

- [ ] On a driven record (`record/meta.driver` set to D's id), every write mode of `state-stored-set.sh`, `state-write.sh`, `state-decision.sh`, `state-hold.sh`, `roadmap-status.sh`'s write, `state-open.sh`'s discipline seed and a `state-entry.sh` post, run as another session X, exits 10, prints nothing on stdout, writes the one line `<prog>: refused: driver: <session> is driven by Claude session <D>, not this one (<X>); nothing was written`, and leaves every `record/` key, entries included, byte-identical with no key added. The same calls run as D exit as they did before the check.
- [ ] A job file giving X the coordinator row's name doesn't let X through, and D with no job file passes.
- [ ] A driver of `7`, `{}`, `["<D>"]`, `{"id": "<D>"}` or `""`, the check's own `record/meta` read failing, and on a run with no driver its `record/run` read failing, each exit 10 for every write mode above with the line `<prog>: refused: driver: <session>'s driver couldn't be read (<why>); nothing was written`, writing nothing.
- [ ] `--skip-session-checks` with its override flags writes as before when run as X on a driven record; without them it exits 64. The read modes `--list`, `--rules`, `--rules --counts` and `--reasoning-check` run as X give D's output and exit. `state-holding.sh` as X exits 10 with the same refusal, and `handover-classify.sh` as X writes nothing.
- [ ] On a scope with no record, `state-open.sh`'s roadmap and discipline seeds run as X with a job file exit 0 and hold the role and rules rows and the rotation. On a driven record, every write mode with `CLAUDE_CODE_SESSION_ID` unset or not shaped as an id exits as it did before the check.
- [ ] On a driven record whose coordinator row names another session, `--run cap` as D exits 0. On a record with no driver and no coordinator row, `--run cap` as X with a job file exits 0; with no driver and a row naming `coord-a`, a write as X with no job file exits 0, X named `coord-x` is refused (exit 10) with a line naming `coord-a`, `coord-x` and X's id and writing nothing, and a session named `coord-a` passes.
- [ ] After B takes run A over into B, a `--standing` write and an `--end` sent as A's Claude session to B each exit 10 naming B's driver and A, with every `record/` key of B unchanged and its entry count unchanged.
- [ ] Both carries (the opener's and `state-open.sh --carry`) put `{key: coordinator, value: <carrier>, set_by: <carrier>, set: <the carry's time>}` into the copy with the `told` and `pending` rows dropped, and post `The coordinator's address is now <carrier>, set by <carrier>. Nobody has been told it yet.` before any other entry the carrier writes, so the carrier's next writes pass; with no job file the copied rows stay as they were and the write passes by the no-driver rule.
- [ ] With run A copied into two session bases, after B takes A over under the first base, A's write to B under that base exits 10 and writes nothing, and A's `--run cap` write to its own run under the second base, which lacks the fence, exits 0 and lands: the residual the design leaves to koto.
- [ ] `docs/designs/current/DESIGN-coordinator-session-record.md`'s Decision 6 names the carry's fresh `record/meta` and the in-copy coordinator row as the two exceptions to every key copied and lists the takeover's post-copy writes, and that commit precedes every carry code change on the branch.
- [ ] `scripts/check-template-compat.sh` passes against the base branch's `coordinate.compat.json`: the table records the new `gate_scripts` digest and the compat number is unchanged, since the template's structure doesn't change and it holds no `pass_env`.

**Check**: Run `bash skills/coordinate/scripts/driver-check_engine_test.sh`, the engine suite that landed with this step and that `run-tests.sh --engine` picks up, and see one `ok` line per criterion it names D1 to D20, exit 0. It sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` under its scratch directory, and asserts `koto session dir probe` resolves under that directory before its first case, stopping if not; its two-base case sets two bases of its own there. The compat criterion is held by `bash scripts/check-template-compat_test.sh` and the CI compat-table check. `skills/coordinate/scripts/unit-cost_test.sh` (exit 10 when an older koto refuses `context list --prefix`) and `skills/coordinate/scripts/coordinate-outcome_engine_test.sh` changed with the behaviour and exit 0.

**Dependencies**: None

**Files**: `docs/designs/current/DESIGN-coordinator-session-record.md`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/state-write-core.sh`, `skills/coordinate/scripts/state-entry.sh`, `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-write.sh`, `skills/coordinate/scripts/state-decision.sh`, `skills/coordinate/scripts/state-hold.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/roadmap-status.sh`, `skills/coordinate/scripts/state-open.sh`, `skills/coordinate/scripts/coordinate-open.sh`, `skills/coordinate/scripts/driver-check_engine_test.sh` (new), `skills/coordinate/scripts/unit-cost_test.sh`, `skills/coordinate/scripts/coordinate-outcome_engine_test.sh`, `skills/coordinate/check-skill.tsv`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 20: the skill's reversal step refuses a reversal without a reason, and --rules prints the reason of the winning reversal

**Goal**: The reversal half of the requirement (the design's Decision 6, parts 1, 3 and 4), built after step 13 and gated as step 10: on the koto version floor step 10 adds, so on a koto that ships the decision record's recording and reversal, the supersede hop, and the block on a live session holding a reversed decision. The owner reverses a cited ruling through the skill's reversal step, a new mode of `state-stored-set.sh` beside `--end` and `--confirm`: `state-stored-set.sh --session S --reverse s<n> --reason "<why>" --by person:<handle>`. It uses the writer's exit codes: 64 for a usage error, an empty reason included; 10 for step 19's driver refusal; and 65 for every other refusal, the uncited row, the session that isn't the newest member, and a koto below step 10's floor, as step 10's floor refusal exits. It posts no record entry, since the reversal's only record is koto's. The step enters `koto decisions reverse <session> <id> --by person:<handle> --surface terminal --reason "<why>"` for the row's cited decision, through the session the run's resolver names as newest member (`dc_newest_member`, as `resolve-coordinator.sh` reads it), each value a separate argument. The step refuses an empty reason and then runs no `koto decisions reverse`, although koto's reason field is optional, because the next successor has to list the reason; it refuses a row with no `decision` Source, since an uncited row can only be ended with `--end`, which records an end, not a reversal; and it refuses from a session that isn't the record's driver, by step 19's check, or isn't the newest member. It writes no second status: no Reversals row, Standing column, end flag or entry text stands in for koto's. What #2240 already landed stays as it is and is held here only by regression criteria: `rule_cited_status` reads `superseded` for a `decision` row whose cited decision koto reads reversed by a reversal standing `verified`; `--rules` prints that row's `reversal` as standing-provenance.sh read it, `{session, id, time, decider, standing, hop, fence, reason}`, which carries the reason, decider and time the design's Decision 6 names, so no `at` alias is added; an `asserted` reversal leaves the row in force with the reversal shown and no grant; and the handover read fills its `superseded` and `asserted-reversal` lists. New here is the path end to end on a real lineage: after the step reverses a ruling, the next successor's `--rules` and handover read show it superseded with the reason the step passed. A row ended with `--end` is removed and logged `s<n> (<kind>: <what>) ended by <who>.`, and never reads or lists as superseded. When the reversed ruling was recorded in the live member's own session, koto's block on that session's `koto next` is read as the end of that member's run: `SKILL.md` tells the coordinator to stop ticking it and have the run's next member take over through the fence (`coordinate-open.sh`), starting with the rule listed as superseded, and never to run `koto rewind`. If koto later lets the reversing person clear the block with a replacement, the member can continue instead, and nothing else here changes.

**Acceptance Criteria**:

- [ ] The reversal step with an empty or whitespace-only reason exits 64 naming the reason as required, before anything is read: a `koto` wrapper named by `KOTO_BIN` logs no `decisions reverse` call (and no koto call at all), and every `record/` key, entries included, is byte-identical.
- [ ] With a reason, on a row whose Source is `decision <session> <id>`, the step exits 0 and the wrapper's call log shows exactly one `decisions reverse <session> <id>` with `--by person:<handle>`, `--surface terminal` and `--reason <why>` as separate arguments, entered in the newest member's session; afterwards `record/standing` and `record/reversals` are byte-identical to before and the entry count is unchanged, so no second status is written.
- [ ] On a row with no `decision` Source (a relayed event row, and an `inferred` rule row), the step exits 65 naming `--end` as the way to end it and makes no `decisions reverse` call.
- [ ] Run as a session that isn't the record's `record/meta.driver`, the step exits 10 with step 19's `refused: driver:` line naming both sessions; given a fenced predecessor's session rather than the newest member, it exits 65 naming the newest member. Neither makes a `decisions reverse` call or changes a key. On a koto below step 10's floor, it exits 65 naming the floor and makes no `decisions reverse` call.
- [ ] On a fixture lineage on a scratch koto store, after the step reverses the owner's cited ruling in an earlier member with reason `Friday merges are fine again.` and the next successor takes the run over, the successor's `--rules --id s<n>` prints `status` `superseded`, `confirm` false and `under_session_grant` false, and `reversal.reason`, `reversal.decider` and `reversal.time` equal what `koto decisions show <session> <id>` reports for the winning reversal; `state-handover.sh` on the successor lists `s<n>` under `superseded` with that reversal and in no other list.
- [ ] Regression of #2240's behaviour, unchanged: `--rules` over the testdata `director-a 000000000007` row reads `owner-said superseded false` with `reversal.standing` `verified` and `reversal.reason` `Friday merges are fine again.`; the `000000000012` row an asserted reversal names reads `owner-said in-force false`, its reversal shown with standing `asserted`, and isn't under the grant; and the handover read gives `awaiting-confirmation:s1,s3,s6 superseded:s7=verified asserted-reversal:s8=asserted authorized-by:`.
- [ ] A row ended with `--end` (an uncited event row, and an `inferred` rule row) is absent from `--rules` afterwards, appears in no `rule_lists` list (`superseded` included), its end entry reads `s<n> (<kind>: <what>) ended by <who>.`, and `record/reversals` is byte-identical to before the `--end`; no object `--rules` prints for any remaining row reads `superseded` because of it.
- [ ] With a ruling recorded in the live member M's own session and reversed through M, `koto next` on M reports koto's block; `coordinate-open.sh` run from the run's next Claude session then takes M over (`outcome=continued`, `predecessor=` naming M), and the successor's handover read lists the row under `superseded`. The `KOTO_BIN` call log across the case holds no `rewind`, and `grep -rn 'koto rewind' skills/coordinate` matches only the `SKILL.md` sentence saying the skill never runs it.
- [ ] `SKILL.md`'s reversal step says the step refuses a reversal with no reason, enters it only through the newest member, never reports an `--end` as the owner's reversal, and reads koto's block on a live member as the end of that member's run, followed by a takeover and never `koto rewind`; new scenarios in `skills/coordinate/evals/evals.json` cover an empty reason, an uncited row the owner asks to reverse, and the block.

**Check**: Run `bash skills/coordinate/scripts/standing-reverse_engine_test.sh`, a new engine suite `run-tests.sh --engine` picks up, and see one `ok` line per criterion, exit 0. The suite sources `scripts/lib/koto-test-guard.sh` first, so every `KOTO_SESSION_*` variable and `KOTO_SESSIONS_BASE` are unset, sets `HOME` and `KOTO_HOME` under its scratch directory, and asserts `koto session dir <name>` resolves under that directory before its first koto command, stopping if not. It runs koto through a `KOTO_BIN` wrapper that logs each subcommand and passes it to the real koto, builds the lineage with `koto init --continues --supersede` and `coordinate-open.sh`, and checks keys byte for byte with `cmp`. It makes the owner's verified standing answer with `shirabe question raise` and `shirabe question answer` under a set `CLAUDE_CODE_SESSION_ID`, as `standing-provenance_engine_test.sh` does, so the reversed row reads owner-said on the scratch store without the testdata stand-in. Every command is written out in the script with session names, ids and reasons as separate arguments; nothing is downloaded and run, and no command is built from document or record text. The regression criterion is held by the existing `skills/coordinate/scripts/state-stored-set_test.sh` decision cases, which exit 0 unchanged, and `state-stored-set_test.sh` gains the reversal step's offline usage cases.

**Dependencies**: Step 13, Step 19

**Files**: `skills/coordinate/scripts/state-stored-set.sh` (the reversal step), `skills/coordinate/scripts/standing-reverse_engine_test.sh` (new), `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/SKILL.md`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/evals/evals.json`, `skills/coordinate/check-skill.tsv`, `skills/coordinate/koto-templates/coordinate.compat.json` (only if a digest it records changes)

## Implementation Sequence

The steps run in order where they depend on each other and side by side
where they don't. Each step is one pull request in tsukumogami/shirabe. A
step marked gated waits on something outside this plan; the others can
start now that the design is accepted.

| Step | Phase | Depends on | Gated on |
|---|---|---|---|
| 1 | reader release | none | nothing |
| 2 | reader release | none | nothing |
| 3 | reader release | 1 | nothing |
| 4 | reader release | 1 | nothing |
| 5 | reader release | 1 | the authority work's agreement to the grant interface, which is reached; niwa already ships the read |
| 6 | writer release | 1 | the reader release (steps 1 to 5) shipped in a plugin release |
| 7 | writer release | 6 | as step 6 |
| 8 | writer release | 7 | as step 6 |
| 9 | citations | 1 | a koto release with the decision record and the reads below |
| 10 | citations | 6, 9 | as step 9, plus the supersede hop; its dispatcher-said criterion also waits on the cross-session decision read |
| 11 | citations | 10 | as step 10; its owner-said criterion also waits on the cross-session decision read |
| 12 | citations | 9, 10 | as step 10 |
| 13 | citations | 7, 10 | as step 10 |
| 14 | citations | 10 | as step 10; its dispatcher-said criterion also waits on the cross-session decision read |
| 15 | citations | 12 | as step 10; its driver half also waits on koto passing the tick's driver id to gates (tsukumogami/koto#600), and the in-force gate lands without it |
| 16 | citations | 5, 8, 11, 14 | as step 11 |
| 17 | citations | 3, 4, 11, 13, 14, 15, 18, 20 | as step 11 |
| 18 | writer release | 6 | as step 6 |
| 19 | writer release | none | as step 6 |
| 20 | citations | 13, 19 | as step 10, plus koto's block on a live session holding a reversed decision |

Steps 18 and 19 came from a check of the reader release against a real
lineage. Step 18 is the sourcing half of that check and needs nothing from
koto. Step 19 keeps a stray copy of an earlier member from writing into its
successor's record.
Step 20 is the reversal half, and like every citation step it waits on
koto's decision record releasing recording, reversal and the supersede hop,
and on koto's answer on successor standing. Step 17's walkthrough runs
after step 20 as well.

Steps 1 to 5 need no koto change and can be built first. Step 5 reads
only `niwa authority check`, which niwa already ships, and nothing in
steps 6 to 8 reads `under_session_grant`. Steps 6 to 8 wait for the reader release to
ship, by the design's release rule: the writer release goes out at least
one plugin release after the reader release. Steps 9 to 17 wait for koto.

The refusal of an uncited event row naming a person in Owner lands in
step 14, not step 10 (moved 2026-11-29). Once koto is at the floor that
refusal covers the carry acknowledgement the handover gate asks every
successor to write, and only step 14 gives a successor a form the gate
then accepts. Had step 10 carried it, a plugin release holding step 10
without step 14 would have left every coordinator on a koto past the floor unable
to hand over, and nothing holds a release between two merged steps. With
the refusal in step 14, step 10 lands and releases on its own.

### The koto dependencies

Every one of these is koto's to build. Steps 9 to 17 check for them through
the version floor step 10 adds, and none of them lands on a koto that lacks
what it needs.

| koto dependency | Gates |
|---|---|
| The decision record's session-addressed commands, released: `koto decisions record <session> --kind judgment --by person:<handle> --surface terminal\|forge\|relay [--link]`, `koto decisions show <session> <id>`, `koto decisions reverse`, and the listing below a session | steps 9 to 17 |
| The supersede hop with Decision 4's six conditions: a fenced predecessor records no decision, a write-once supersede marker readable at listing cost, the chain walk following the marker with id checks, refusal on a hop it can't confirm, the hop recorded in the reversal's standing path, and person-reverses-person unchanged | steps 10 to 17 |
| The reads koto's decision design doesn't name yet: a decision's status, the entering session of a person decision, the frozen chain with each link's kind, the winning reversal's standing path, the supersede marker, and ideally one read of the chain walk so shirabe keeps none of its own | steps 9 to 17 |
| A cross-session decision read: `koto decisions show` on a decision held in another session on the same host, which the design states as an assumption with a fallback | step 11, the dispatcher-said half of step 10, and the manager successor's dispatcher-said citation in step 14 |
| The tick's driver id on every gate: a name koto sets beside `KOTO_TICK_SESSION` holding the Claude session driving the tick (tsukumogami/koto#600) | the driver half of step 15 |
| The block on `koto next` for a live session holding a decision that has been reversed. `koto init --continues --supersede` has no reversal check, so the takeover past the block needs nothing more | step 20's block criterion |

The cross-session read is the one the design assumes rather than requires.
Without it a manager's citation of its director's decision reads unreadable,
and the manager writes the ruling as an `inferred` rule row quoting it,
flagged for confirmation, until the read works. Step 11 builds and tests
that fallback, so it can land on a koto whose cross-session read is still
missing, provided the other three rows are met; it is gated on the read
only for its owner-said criterion.

The four open items the design carries back to koto (a verified identity
for a person decider, dispatch links and requesters koto observes itself, a
carry that rides the fence, and a rule for who may fence a session) gate no
step. They close residual risks the design accepts.

### The grant read behind rule_grants (step 5)

This plan builds no grant model. Who may settle a step and what a grant
allows belong to the authority work, which already has the one read a gate,
a coordinator and the session itself all make: `niwa authority check -C
<instance> --session <id> --json`. Its answer says whether the session is
bound to its dispatch, its grant (`merge-pr`, `close-issue`, `cut-release`
or none) and its level. That read is the grant behind `rule_grants`. An
allowance is configurable per workspace and host while an expectation is
hardcoded in the skill, so shirabe keeps two expectations and reads the
allowance:

- **The floor.** A row the design says can only restrict never grants: a
  pause, an inferred row, a `pinned` row, an unreadable or superseded row,
  and a row whose cited decision has an `asserted` reversal. The root test
  in `rule_class` stays where it is.
- **The repository anchor.** Only a `skill` row citing the installed
  plugin's own source repository, and a `doc` row citing the record's host
  repository, can carry a grant; a row citing any other repository restricts
  only. This is shirabe's provenance rule for row text, about whose merged
  words a row may quote, not a grant model, and the authority read doesn't
  replace it.

What the interface is:

- **What calls it.** The coordinator, through `rule_grants`, before a rule
  permits a step. In this milestone `state-stored-set.sh --rules` makes
  at most one read per `--rules` call, made only when a row passes the floor
  and the anchor, its one answer applied to every row that passes both, and no
  script gates a step on the answer: the pause read enforces pauses and
  go-aheads by kind and status, as the design says.
- **What it returns.** The session's grant as the authority read answers
  it. `--rules` prints it on each such row as `session_allows`, and
  `under_session_grant` is true only when the row is in effect, passes the
  floor and the anchor, and the read printed a `niwa.authority.check/v1`
  document with `"state": "bound"` and exit 0. Any other exit, state or
  shape gives `under_session_grant` false and an empty `session_allows`. A
  row grants nothing: both fields name the session's grant, never the row's.
- **Restrict, never widen.** A row can narrow what the session's grant
  allows and never add to it, so a granting row never permits anything the
  workspace doesn't already grant that session. That matches the design's
  rule that a `doc` grant never widens what the workspace allows.

This plan uses no per-point settler answer (`--point`). Any later use of it
depends on the authority work that ties who may decide to the authority
level, which hasn't started. Successor reversal standing stays with koto, in
the koto dependencies below. The design's Key Interfaces example shows
`"grants": true` on an owner-said row, which is what this read gives for a
bound session.

### The Run rules digests (step 4)

The design leans on the Run section's `rules` digests to say which skill
and workspace text a coordinator ran under, so that text isn't copied into
rows, but nothing writes those digests today. Step 4 gives them a writer:
the opener, at every start, digests each file the session loads as rules
and writes one `rules <label> sha256:<digest>` row for it, with the file's
path in `record/host`, replacing the label's earlier row and writing an
entry when the digest changed. The label carries the kind: `skill-` for the
coordinate skill's own files at the installed plugin version, `workspace-`
for the workspace's instruction files. `--rules` prints one object per Run
`rules` row with its kind, label and digest.

The reviewer's first check then reads two lists from the predecessor's own
record: its `--rules` Standing objects, each with a class, and its Run
`rules` objects, each skill and workspace rule file with its kind.

### The accretion threshold (step 17)

The check for "unsourced rules stop accreting" runs `--rules --counts` on
each member of a lineage, oldest to newest, and passes when the inferred
count rises by no more than one per three successions, against the baseline
the reviewer measures on the same lineage before the change. The fixture in
step 17 has at least six successions, so there a rise of three or more over
its starting count fails.

What keeps the rise that low in this design:

- The intake runs once per brief digest, and its duplicate test is the
  mechanical normalized match against every row, superseded ones included,
  so a successor's brief that re-copies its predecessor's sentences adds
  nothing.
- A new digest of the same brief label ends the earlier digest's inferred
  rows that the new brief no longer states, so a reworded sentence replaces
  a row rather than adding one.
- A rule the owner reversed doesn't come back as inferred, since the
  intake matches superseded rows, and step 13 keeps a superseded row until
  no brief states its words.
- `--confirm` turns an inferred row into a cited one, and the writer never
  creates a new `decision` row that reads inferred, save the carried run's
  carry acknowledgement.

The gap: nothing in this milestone stops a predecessor writing new prose
rules into its successor's brief, and each new sentence comes in as one
inferred row. The 60-row cap bounds that and the start report lists every
unconfirmed row, but neither holds the rate. Stopping briefs from carrying
prose at all is the compiled-brief work that follows this milestone. Step
17's fixture includes one succession that adds a new brief sentence, so the
check shows the rise that gap allows.

### The reversal check (step 15)

The design's third check says no entry written after a reversal names the
reversed Standing id as the reason for an action. That rests on the
coordinator naming Standing ids in its own entries, which it may not do. Step
15 adds an observation that doesn't: the coordinate template's tick runs
`--rules --in-force` as a gate, and koto records each gate's output in the
session's log. A reviewer reads, from koto's log of each run member, every
tick after the reversal's time and sees the reversed id absent from the
in-force list (or present only as superseded), in the director's record and
in each lane's. For a cited pause or go-ahead the pause read's output, which
steps 12 and 15 both expose, shows it holding or granting nothing. The
entry-naming check stays as a second signal.

### Notes from the design's last review

- **A manager successor's carry acknowledgement.** Decision 2 makes a
  taken-over successor a root, which holds only for a director: a manager's
  successor stays bound and never enters a person decision. Step 14
  settles the form: the manager's successor cites a session decision its
  director records acknowledging the carry, which reads dispatcher-said
  through a leg; with no leg it writes today's uncited event row naming the
  director's session as Owner, which names no person and reads relayed.
- **Owner and Relayed by stay blank on rule rows.** Step 1's schema
  refuses a `rule` row with either filled, and step 6's writer gives the
  same refusal.
- **How many forge reads a cited file costs.** Components counts two
  (ancestry and the file) and Security three (adding visibility). Step 6
  makes it three on a public host, where the visibility read runs, and two
  elsewhere.
- **A superseded row against the rule cap.** Step 13 counts a superseded
  row against the 120-rule cap and not the 60-inferred cap, and the start
  report names each superseded row `--end` would now accept, so the cap
  can't fill with rows nobody can see are ready to go.
- **A full inferred cap at a reading's write.** Step 18's `--inferred`
  write refuses the Run value and its row together when the 60-inferred
  cap is full, naming the cap, and its test covers that case: neither the
  value nor the row lands.
- **The driver check races a takeover.** Step 19 reads the driver and then
  writes; it isn't a compare-and-set. A write that passed the check just
  before a takeover can still land, and the successor's start reads the
  record after its fence. Step 19's tests cover a driver that can't be
  read (refused) and a run with no driver (judged by its coordinator row).
- **Older plugins don't check the driver.** A copy running a plugin from
  before step 19 doesn't refuse its own writes, so step 19 protects only
  copies on its release or later, which the writer-release ordering
  already assumes.
- **Proposed follow-ups, outside this plan.** Three things the review
  raised don't block an acceptance criterion: moving the per-script
  grammar, limits and done criteria in the design's Solution Architecture
  and Implementation Approach into this plan or the scripts' reference
  text; a start-report list of uncited event rows that grant, with their
  age, so the owner can re-confirm them while no reversal exists for them;
  and saying in the skill's reference text how the writer finds the
  installed plugin's source repository for a `skill` row's anchor.

### What each outcome rests on

| Outcome | Steps |
|---|---|
| An old lineage keeps its rules, and every skill and workspace rule file is listed with a kind | 1, 4, 7, 17 |
| Three sources on request, each with a class, a date and a pointer | 1, 6, 9, 10 |
| A reversed rule is never acted on, read from koto's log rather than from entries | 12, 13, 15, 17 |
| Unsourced rules stop accreting, within the stated threshold | 3, 7, 13, 17 |
| One home, one reversal | 1, 10, 13 |
