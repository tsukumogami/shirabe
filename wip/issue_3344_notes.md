# Notes: shirabe#3344

Plan: the real-tree copy in scripts/check-skill_test.sh keeps its evals.json files; stand-ins replace
every script a case may run except `check-handoff.sh deliver execute` (deliver 34).

- Unchanged copy = control: execute's check finds, runs and passes every case that touches it.
- Rename merged -> landed: execute's and deliver's checks fail, naming deliver 34 and `landed`.
- "14 of 14" becomes: the cases that ran equal the listed row (EXECUTE_CASES / DELIVER_CASES).
- The line put into the copy's check-handoff.sh must land exactly once, or the case fails saying so.

Planted breaks to see red (in copies): runner drops other skills' cases; runner drops one case;
deliver 34 made a stand-in; check-handoff blind to the rename; the same for the deliver line; the
inserted line lands zero times or twice. Then: a slow 15th execute case adds no time.

Order: baseline (cores 0-3) -> edit -> breaks -> draft PR -> main in after #3345 -> panels -> go.
