# Run 101 was cancelled and holds a failed job, as a job summing up cancelled
# ones ends; a later run of the workflow passed and skipped that job. A
# cancelled run with a later completed run of its key is superseded whole, so
# the failed job goes with it. checks-read.sh reads the same head as passed.
# expect: verified
# check: .superseded == [{run: 101, name: "wf-101", by: 103}]
include "lib";
."jobs-101".jobs[0].conclusion = "failure" | .runs.workflow_runs[0].conclusion = "cancelled"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "success"; "2026-10-21T07:02:00Z")])
| ."jobs-103" = jobs([skipped_job(1003; "Unit Tests"), job(1004; "lint"; "success"; "GitHub Actions 3"; [step("success")])])
| ctx(map(if .name == "Unit Tests" then .conclusion = "FAILURE" | .databaseId = 1001 else . end))
