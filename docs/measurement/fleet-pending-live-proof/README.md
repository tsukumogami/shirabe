# Fleet pending live proof

`/shirabe:pending` is meant to list the open questions in one session's part of
a fleet, and nothing else. This record holds the live check of that: a
three-level tree of real sessions, five seeded questions, the list each of three
sessions was expected to show, and what each one showed.

**Result:** all three lists matched. They were taken on 2026-12-22 on one macOS
machine. An earlier run of the same check did not match; the first finding below
says why.

The behaviour checked is specified in
[PRD-fleet-pending-scope](../../prds/PRD-fleet-pending-scope.md) and designed in
[DESIGN-fleet-pending-scope](../../designs/current/DESIGN-fleet-pending-scope.md).
The check closes step 14 of
[PLAN-decision-escalation-ladder](../../plans/PLAN-decision-escalation-ladder.md).

## How this differs from the check as planned

- **One machine, not two.** The plan put one lane on a second machine. The owner
  dropped the second machine on 2026-12-16, so every session ran on machine 1
  and there are three version readings, not six. Nothing here shows the listing
  working across machines.
- **The owner didn't type the command in the three sessions.** The plan had the
  owner type `/shirabe:pending` at the top coordinator, at a lane's manager and
  at a worker. The owner typed it twice, both times in the session one level
  above the tree. The first time, the session followed the skill and listed at
  its coordinate run: a complete list with no questions. It then read again at
  its own anchor and got exactly the five. The second time it went straight to
  the anchor and got the five. The empty first list is
  [#2942](https://github.com/tsukumogami/shirabe/issues/2942), still open.

  That session is the manager that ran this check. It ran
  `shirabe question pending` at each of the three sessions itself. Those three
  outputs are the ones kept here; the lists from the owner's two tries aren't.
- **The owner accepted that as the check.** Asked in a question prompt whether it
  counts, with the difference spelled out, the owner chose "Count it". They had
  been told in chat about the empty first list before that. koto reads the answer
  as verified. The three outputs kept here were taken a few minutes after that
  question was raised.
- **The five dogfooding events of step 14 weren't run.** This check says nothing
  about them.

## Names used here

Session ids, session and anchor names and the machine's name are replaced by role
names, the same way in every file. Where a session's anchor, its workflow session
and its id each had their own name, they share one role name unless the table says
otherwise. Nothing else in the pasted output was changed. One value is left as koto
printed it: `dispatcher_prefix`, a hash that stands for a workspace.

| Role name | What it is |
|-----------|------------|
| session above the tree | The manager session that dispatched the top coordinator and ran this check |
| top coordinator | The top of the tree under test |
| lane A manager | Lane A's first manager; it handed over during the staging |
| lane A manager run | The coordinate run that manager drove |
| lane A successor | The session that took lane A over, and its manager when the lists were taken |
| lane A successor run | The coordinate run the successor drives |
| lane A worker | A worker lane A's first manager dispatched |
| lane B manager | Lane B's manager |
| lane B worker | A live worker in lane B |
| lane B archived worker | A lane B worker archived after it raised its question |
| machine 1 | The one machine used |

## Files

| File | Holds |
|------|-------|
| `origins.jsonl` | `koto session origin` for lane A's two managers and the three workers, saved before the test sessions were removed |
| `origins-after-cleanup.jsonl` | The same read for the top coordinator and lane B's manager, taken on 2026-12-22 after the test sessions were removed |
| `decisions.jsonl` | `koto decisions show` for the five questions, one per line, question 1 first |
| `listing-top-coordinator.json` | `shirabe question pending` at the top coordinator |
| `listing-lane-a-successor.json` | The same at lane A's manager, which is the successor |
| `listing-lane-a-worker.json` | The same at lane A's worker |

## Versions

Read on machine 1:

```text
koto: koto 0.59.1 (2dc473af 2026-12-20T20:23:45Z)
niwa: niwa version 0.67.7
shirabe binary and plugin: v0.75.0
```

## The tree

```text
session above the tree
└── top coordinator
    ├── lane A manager            (handed over to lane A successor)
    │   └── lane A worker
    ├── lane A successor          (changed_by: correction)
    └── lane B manager
        ├── lane B worker
        └── lane B archived worker
```

Each line comes from `koto session origin`, in the two origins files. The
worker still names lane A's first manager as its dispatcher, since that is who
dispatched it. The successor lists the worker's questions because it took that
manager's run over.

The successor's origin reads `changed_by: correction` because its dispatcher link
was repaired by hand; the first finding has the reason.

## The five questions

All five were raised on 2026-12-17. `decisions.jsonl` has the full output for
each. Every label starts with `live-proof-`.

| # | Label, after `live-proof-` | Raised by | Waits on | What it tests |
|---|-------|-----------|----------|---------------|
| 1 | `q1-lane-a-worker-owner` | lane A worker | the owner | A worker's question to the owner |
| 2 | `q2-lane-b-worker-owner` | lane B worker | the owner | The same in the other lane |
| 3 | `q3-lane-a-worker-passed-up` | lane A worker | lane A's manager | A question passed up to the worker's manager |
| 4 | `q4-lane-b-archived-owner` | lane B archived worker | the owner | A question whose raiser is archived |
| 5 | `q5-lane-a-manager-owner` | lane A manager run | the owner | A question whose lane handed over to a successor |

## Expected lists

Written on 2026-12-17, before any listing was run:

| Session | Expected |
|---------|----------|
| top coordinator | exactly questions 1, 2, 3, 4 and 5 |
| lane A successor | exactly questions 1, 3 and 5 |
| lane A worker | exactly questions 1 and 3 |

Two more expectations were written with them. Question 4 shows its raiser as
finished or retired, and question 5 shows once, beside the successor. A list with
any part unread counts as a mismatch.

## Results

| Session | Listed | Unread parts | Against the expected list |
|---------|--------|--------------|---------------------------|
| top coordinator | 1, 2, 3, 4, 5 | none | match |
| lane A successor | 1, 3, 5 | none | match |
| lane A worker | 1, 3 | none | match |

What the output shows beyond the counts:

- Each listing reads `"listing":"complete"`, with `unread` and `tree_unread`
  empty.
- Question 4 has `"raiser_ended":true` at the top coordinator, the only list that
  expects it.
- Question 5 appears once in each list that expects it. Its `raised_by` is the
  lane A manager run and its `raised_by_now` is the lane A successor run.
- Question 3 was passed up to lane A's first manager. Its `waiting_on_now` is the
  lane A successor run in all three lists.
- Every question names the machine that raised it, its age and who it waits on.

## Findings

Each entry came up while building the listing, while staging, running or fixing
this check, or in other tools that show the questions or start the sessions.
States are as read on GitHub on
2026-12-22. "Not in 0.59.1" marks a koto fix merged on `main` that the koto used
for the lists above didn't have.

### The run that didn't match

| Finding | Settled by |
|---------|------------|
| At lane A's successor, the lane's worker questions were missing. niwa 0.63.0 had put the successor's dispatcher back to the session it replaced ([niwa#1348](https://github.com/tsukumogami/niwa/issues/1348)). | Closed by [niwa#1351](https://github.com/tsukumogami/niwa/pull/1351), `9d275804f`, in niwa v0.64.0. The link already overwritten in this tree was repaired by hand with `koto session anchor correct`, so the match above is on a repaired link. |

### Who dispatched whom

| Finding | Settled by |
|---------|------------|
| A session start could report that a dispatcher correction wasn't written when nothing was wrong ([niwa#826](https://github.com/tsukumogami/niwa/issues/826)). | Closed by [niwa#1385](https://github.com/tsukumogami/niwa/pull/1385), `24cad632d` |
| A session start could report a dispatcher correction that changed nothing ([niwa#1358](https://github.com/tsukumogami/niwa/issues/1358)). | Closed by [niwa#1374](https://github.com/tsukumogami/niwa/pull/1374), `4ebdd3fc6` |
| An interrupted anchor open left out its dispatcher link, and no later open wrote it ([koto#1111](https://github.com/tsukumogami/koto/issues/1111)). | Closed by [koto#1127](https://github.com/tsukumogami/koto/pull/1127), `e9cc9fb51`; not in 0.59.1 |
| A dispatcher link that failed to write was never retried, so the session's questions went missing with nothing marked unread ([koto#1126](https://github.com/tsukumogami/koto/issues/1126)). | Closed by [koto#1134](https://github.com/tsukumogami/koto/pull/1134), `286080928`; not in 0.59.1 |
| The repair in koto#1127 reports a link as recorded while its push is still owed. | Open: [koto#1131](https://github.com/tsukumogami/koto/issues/1131) |
| A new anchor for a session that took over a run goes back to the old dispatcher. | Open: [koto#1098](https://github.com/tsukumogami/koto/issues/1098) |
| A correction killed after its log entry never writes the new dispatcher's pointer. | Open: [koto#1121](https://github.com/tsukumogami/koto/issues/1121) |
| An open interrupted while creating a successor makes every later open create another anchor. | Open: [koto#1128](https://github.com/tsukumogami/koto/issues/1128) |
| The chain a decision records follows link files, not the anchor's dispatcher. | Open: [koto#1136](https://github.com/tsukumogami/koto/issues/1136) |
| shirabe finds a question's tree by climbing origins and stops at an anchor whose dispatcher link is missing. | Open: [#2918](https://github.com/tsukumogami/shirabe/issues/2918) |

### Which questions a listing shows

| Finding | Settled by |
|---------|------------|
| A question passed up out of its raiser's tree dropped out of the raiser's listing ([koto#920](https://github.com/tsukumogami/koto/issues/920)). | Closed by [koto#929](https://github.com/tsukumogami/koto/pull/929), `a510be42a` |
| Carrying a question to the successor of a session with no dispatcher was refused ([koto#978](https://github.com/tsukumogami/koto/issues/978)). | Closed by [koto#981](https://github.com/tsukumogami/koto/pull/981), `2015a0858` |
| Cleaning up a superseded run quietly reopened questions its successor had answered ([koto#1101](https://github.com/tsukumogami/koto/issues/1101)). | Closed by [koto#1151](https://github.com/tsukumogami/koto/pull/1151), `c733f8b02`; not in 0.59.1 |
| Three smaller points left from the review of koto#1151. | Open: [koto#1160](https://github.com/tsukumogami/koto/issues/1160) |
| Another host still lists a question that a lane's successor answered. | Open: [koto#1124](https://github.com/tsukumogami/koto/issues/1124) |
| A listing taken at a coordinator's run misses questions below the session's anchor and still reads complete. The owner's first typed `/shirabe:pending` hit it and listed no questions. It didn't change the three lists above. | Open: [#2942](https://github.com/tsukumogami/shirabe/issues/2942) |

### Handing a lane over

| Finding | Settled by |
|---------|------------|
| At roadmap scope the first manager ended before its successor started, so the lane's questions stayed behind ([#2841](https://github.com/tsukumogami/shirabe/issues/2841)). | Closed by [#2914](https://github.com/tsukumogami/shirabe/pull/2914), `095158dd1` |
| A manager that handed over waited forever when its successor never took over ([#2844](https://github.com/tsukumogami/shirabe/issues/2844)). | Closed by [#2914](https://github.com/tsukumogami/shirabe/pull/2914), `095158dd1` |
| A worker's report didn't open questions addressed to its manager's earlier run ([#2833](https://github.com/tsukumogami/shirabe/issues/2833)). | Closed by [#2928](https://github.com/tsukumogami/shirabe/pull/2928), `16449547c` |
| Picking up a crashed run by carrying it leaves its open questions behind. | Open: [#2902](https://github.com/tsukumogami/shirabe/issues/2902) |
| A successor whose id was never kept can't take a live run over when the template's compatibility number has changed. | Open: [#2916](https://github.com/tsukumogami/shirabe/issues/2916) |
| Three small things seen while staging: `koto decisions show` won't take a question's identity, the dispatcher correction failed at start, and the successor brief refused its own inputs. | Open: [#2829](https://github.com/tsukumogami/shirabe/issues/2829). [#2929](https://github.com/tsukumogami/shirabe/pull/2929), `15f27fd76`, fixed the refusal of a "nothing merges" line, and niwa#1385 fixed the correction at start. |
| The check changed in #2929 also accepts lines that only put a condition on a step. | Open: [#2931](https://github.com/tsukumogami/shirabe/issues/2931) |

### Speed

| Finding | Settled by |
|---------|------------|
| Listing and prompting for the owner's questions timed out at 25 seconds on a busy store ([#2746](https://github.com/tsukumogami/shirabe/issues/2746)). | Closed. [#2747](https://github.com/tsukumogami/shirabe/pull/2747), `58d74cf84`, lists what is readable when the read stops at its cap. |
| The top session's listing took 16.7 to 23.5 seconds early on, and 18.9 seconds on 2026-12-20. | Open: [koto#1166](https://github.com/tsukumogami/koto/issues/1166). [koto#954](https://github.com/tsukumogami/koto/issues/954) and [koto#889](https://github.com/tsukumogami/koto/issues/889), earlier issues about slow decision reads, are closed. |
| `shirabe question answer` couldn't record the owner's pick, because the same slow read used up the time all its reads share. | Open: [#2941](https://github.com/tsukumogami/shirabe/issues/2941) |

### How the questions look to the owner

| Finding | Settled by |
|---------|------------|
| The seeded questions looked like real ones to the owner in other tools. | Settled by [#2943](https://github.com/tsukumogami/shirabe/pull/2943), which adds this record: the [question commands guide](../../guides/question-commands.md#shirabe-question-raise) now has a test question's text start with "TEST FIXTURE, don't answer". |
| bunki, the desktop app, lists the owner's questions but can't answer them from the screen. | Open: [bunki#186](https://github.com/tsukumogami/bunki/issues/186) |
| bunki shows a finished asker as unknown, and links a carried question to the earlier manager. | Open: [bunki#187](https://github.com/tsukumogami/bunki/issues/187) |
| bunki shows a question whose pull request has merged as still waiting, because koto's record still holds it open. | Open: [bunki#191](https://github.com/tsukumogami/bunki/issues/191) |

## Keeping it

This is a record of one check at fixed versions. Nothing loads it and no CI job
re-runs it. The test sessions have been removed, so the lists can't be taken
again from this tree.
