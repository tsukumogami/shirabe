# Run 101 was re-run: its job failed in attempt 1 and passed in attempt 2, and
# the jobs listing (filter=all) returns both attempts together (shirabe#2524).
# Each job name is judged by its latest attempt, so the board verifies.
# expect: verified
# check: .superseded == [{run: 101, name: "wf-101", latest_attempt: 2, earlier: [1]}] and .counts.jobs == 2 and .counts.jobs_ran == 2
include "lib";
.runs.workflow_runs[0].run_attempt = 2
| ."jobs-101" = jobs([job(1001; "Unit Tests"; "failure"; "GitHub Actions 1"; [step("success"), step("failure")]),
                     (job(1003; "Unit Tests"; "success"; "GitHub Actions 3"; [step("success"), step("success")]) | .run_attempt = 2)])
