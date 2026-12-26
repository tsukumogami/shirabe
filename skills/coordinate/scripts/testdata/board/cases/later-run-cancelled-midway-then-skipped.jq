# Run 101 failed "Unit Tests", run 103 was cancelled in the middle of it, and
# run 104 passed with it skipped. The job run 103 cut short counts as one that
# ran, so it supersedes the failure, and run 103 goes whole: verified, though
# the job's only finished result is a failure. That gap is #3392's, which wants
# unverified; this pins today's answer. checks-read.sh already says failed, and
# board-verdict_test.sh asserts both.
# expect: verified
# check: .superseded == [{run: 101, name: "wf-101", by: 104}, {run: 103, name: "wf-101", by: 104}]
include "lib";
."jobs-101".jobs[0].conclusion = "failure" | .runs.workflow_runs[0].conclusion = "failure"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "cancelled"; "2026-10-21T07:02:00Z"),
                                      later(101; 104; "completed"; "success"; "2026-10-21T07:03:00Z")])
| ."jobs-103" = jobs([job(1003; "Unit Tests"; "cancelled"; "GitHub Actions 3"; [step("success"), step("cancelled")])])
| ."jobs-104" = jobs([skipped_job(1004; "Unit Tests"), job(1005; "lint"; "success"; "GitHub Actions 4"; [step("success")])])
| ctx(map(if .name == "Unit Tests" then .conclusion = "FAILURE" | .databaseId = 1001 else . end))
