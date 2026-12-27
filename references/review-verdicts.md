# Review Verdict Blocks

A document jury seat (the /brief, /prd, /design, /review-plan, /vision,
/strategy and /roadmap reviewers) ends its output with one fenced block that says, per rubric item and section,
whether the document passed. `scripts/review-events.sh` reads the block and
records it as telemetry through `koto review record`. Recording never changes
a verdict, a gate or what the skill does next: the seat's own PASS or FAIL line
is still what the orchestrator acts on.

/design also acts on the block itself: `skills/design/scripts/accept-design.sh`
reads it from the recorded reviews and refuses to set a design to Accepted while
a seat's last review has no block, one that can't be read, one with a FAIL or one
with no entry for a question of the seat's prompt. It
reads more strictly than the telemetry, which drops an entry it can't use and
records the rest: one malformed entry, an entry that gives its question, section
or verdict twice, a second block, a verdict outside the
block, quoted ones included, or another fence after it makes the whole verdict
unreadable. It doesn't look `rule_id` up in the registry, so an entry under an
unknown id counts like any other. A seat that reads a fix ends its file with the
same block (step 6.4a of
`skills/design/references/phases/phase-6-final-review.md`). Such a read is no
round of its own: none of the calls below is made for it.

## The block

The block is the last thing in the seat's output, fenced and tagged
`review-verdicts`, holding a JSON array:

````
```review-verdicts
[
  {"rule_id": "rs-021", "section": "problem-statement", "verdict": "PASS"},
  {"rule_id": "rs-011", "section": "user-journeys", "verdict": "FAIL"}
]
```
````

- `rule_id` is the rubric item's id, as the seat's prompt lists it. Every
  rubric item has an entry in `references/rule-registry.json`.
- `section` is the slug of the section the item was judged on: the format's
  required `##` heading, lower case, with each run of other characters turned
  into one hyphen (`Scope Boundary` is `scope-boundary`), or `frontmatter`, or
  `document` for an item about the whole document. An item judged on several
  sections gets one entry per section.
- `verdict` is `PASS` or `FAIL`.

One entry per rubric item per section judged. A seat that couldn't judge an
item leaves it out rather than guessing.

The /vision, /strategy and /roadmap seats each have one rubric item standing
for the rest of the seat's verdict (`rs-064` to `rs-072`), judged on
`document`. Their criteria get ids of their own when the per-item telemetry is
wanted. Two of those seats already split one item off, below.

## Items the document criteria are compared with

Each document criterion (`references/jev-criteria.md`) is compared with the
jury's verdict on the same rule id and section key, so the seat that reads
the rule judges it as an item of its own. A seat's FAIL on an unrelated item
never lands on the criterion's id.

| Rule | Section key | Format | Seat | Item |
|------|-------------|--------|------|------|
| `rs-073` | `scope-boundary` | BRIEF | content-quality | 7: each Scope Boundary bullet names what the feature covers or leaves out, not a mechanism, path or command |
| `rs-073` | `milestones` | ROADMAP | annotation-boundary | item 5's Evidence-clause bullets; `rs-072` keeps the rest |
| `rs-074` | `bet-specific-falsifiability` | STRATEGY | bet-quality | the falsifier items, 3 to 6; `rs-067` keeps items 1 and 2 |
| `rs-009` | `document` | PRD | clarity | 6: two passages sharing a number or backticked term contradict each other |
| `rs-009` | `document` | DESIGN | architecture | 5: the same question, over the whole document |

`rs-011`, `rs-012` and `rs-013` already had items of their own: content-quality
items 3 and 10 in /brief, and clarity item 3 in /prd.
Each section key is declared in both review vocabularies
(`koto-templates/skill-session.md`, and `skills/scope/koto-templates/scope.md`
for the formats /scope runs), and `scripts/review-events_test.sh` records each
pair through a stub seat.

## What the script trusts

Seats read documents their authors control, so the script trusts nothing a
seat writes:

- The seat's name comes from the skill's own seat list and the pinned file
  name, never from the seat's output.
- An entry whose rule id the registry doesn't hold (`rule-registry.sh
  resolve` fails or can't run) is dropped, and so is an entry whose verdict
  isn't `PASS` or `FAIL`, or that isn't an object of three strings.
- A section outside the format's closed list (its required sections from
  `references/doc-check-phases.json`, plus `frontmatter` and `document`) is
  recorded as `document`.
- A parse error or a dropped entry is reported on stderr by entry number and
  field, never by the text the seat wrote.

A seat whose output has no block, a block that doesn't parse as a JSON array,
or no valid entry records one verdict: FAIL on `rs-verdict-missing`, section
`document`. That keeps a seat that ignored the format visible in the
telemetry instead of silently absent.

## The calls

The skill's jury reference makes three calls around each round, all best
effort (a koto without `koto review record`, a missing session or a refused
batch prints one line on stderr and the skill goes on):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" round-started --skill <skill> --topic <topic> --doc <path> --seat-count <n> [--fallback]
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" verdicts --skill <skill> --topic <topic> --doc <path> --dir <verdicts-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" decision --skill <skill> --topic <topic> --doc <path> --decision <decision>
```

The /vision, /strategy and /roadmap juries add `--doc-format <skill>` to each
call: koto records the format on every record and no document type, which it
keeps for the other four.

`round-started` goes beside the `review-packet.sh` call, before the seats are
spawned, and after the pre-jury document check
(`references/doc-check-steps.md`); pass `--fallback` when the round runs as the serial self-jury.
`verdicts` goes just before `skill-session.sh ingest`, which removes the
directory. `decision` goes after the orchestrator decides what follows the
round: `rerun`, `fix_and_proceed`, `loop_back`, `proceed` or `stop`.

A fix made after a round's FAIL verdicts is recorded with
`scripts/doc-events.sh fix --answers jury_fail`, which reads the FAIL entries
of the seats' ingested files with the same parser
(`scripts/lib/review-verdicts.sh`) and joins each rubric item to the document
check that decides it through the registry's `held_by`.

## The criteria step

The /brief, /prd, /design (its final review), /strategy and /roadmap juries
grade the document's criteria in shadow around each round, and record how each
criterion agreed with the jury:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" grade --doc <path> --format <format> --topic <topic> --skill <skill>
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" agreement --format <format> --topic <topic> --skill <skill>
```

`grade` goes right after the pre-jury document check exits 0 and before
`round-started`. For each criterion `references/doc-criteria.json` lists for
the format, it starts a throwaway child koto session of the run's session from
the criterion's template and ticks it once, the format's children in parallel,
then cancels any child left waiting or still running at the 180-second
deadline. The run's own session is never ticked, and nothing koto or the
decider answers reaches the skill: the script prints one summary line and, per
criterion it couldn't grade, one fixed line (`old_koto`, `no_python`,
`refused_template`, `name_taken`, `init_failed`, `deadline`, or `cancelled:
waiting` for a child the decider left without a verdict). A template or slicer
that differs from its pin in `references/doc-criteria.json` runs nothing. The
children it ran go in `doc-criteria/latest.json` of `<skill>-<topic>`.

`agreement` goes right after `verdicts`. It names, per criterion, the child
`latest.json` holds (or `none`, and `none` for all when `latest.json` was
graded for another round) and records `criteria-agreement` for the round
`round-started` last opened; koto computes the criterion's verdict from the
child's records, the jury's from the round's verdicts on the same rule id and
section key (the table above), and the agreement between them. On a koto
without that record it prints one line and records nothing.

Both always exit 0. `scripts/doc-criteria_test.sh` drives them against a real
koto and a stub decider; `scripts/doc-criteria-wiring_test.sh` checks the ten
call sites and that a run records the same states, check exits, rounds and
verdicts with the step and without it.
