# Run 101 failed "Unit Tests", run 103 was cancelled before the job started (no
# step at all), and run 104 passed with it skipped. A job that never ran is no
# verdict on the code, so the failure stands.
# expect: unverified run-conclusion job-conclusion
# check: .superseded == [{run: 103, name: "wf-101", by: 104}]
include "lib";
."jobs-101".jobs[0].conclusion = "failure" | .runs.workflow_runs[0].conclusion = "failure"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "cancelled"; "2026-10-21T07:02:00Z"),
                                      later(101; 104; "completed"; "success"; "2026-10-21T07:03:00Z")])
| ."jobs-103" = jobs([job(1003; "Unit Tests"; "cancelled"; null; [])])
| ."jobs-104" = jobs([skipped_job(1004; "Unit Tests"), job(1005; "lint"; "success"; "GitHub Actions 4"; [step("success")])])
| ctx(map(if .name == "Unit Tests" then .conclusion = "FAILURE" | .databaseId = 1001 else . end))
