# A job that ran and concluded success, but GitHub lists no steps for it
# (shirabe#2528): not job-no-succeeded-step. The board verifies, with a
# steps-unlisted note naming the job; its log (which the stand-in has) is
# never read.
# expect: verified
# check: [.notes[] | select(.code == "steps-unlisted") | {run, job, name}] == [{run: 101, job: 1001, name: "Unit Tests"}] and all(.notes[]; .code != "steps-unlisted" or (.detail | type) == "string")
include "lib";
."jobs-101".jobs[0].steps = []
| ."joblog-1001" = "2026-10-21T07:01:00Z ##[group]Run make test\n2026-10-21T07:01:05Z ok\n"
