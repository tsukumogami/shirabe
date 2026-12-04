# Run 101 was cancelled (its job cancelled after steps ran), and a later run of
# the same workflow at the same head, on the same event, completed success
# with jobs of other names (shirabe#2526). A cancelled run with a later
# completed run of its key is superseded whole, by that later run: verified,
# with no run-conclusion.
# expect: verified
# check: .superseded == [{run: 101, name: "wf-101", by: 103}] and all(.reasons[]; .code != "run-conclusion")
include "lib";
.runs.workflow_runs[0].conclusion = "cancelled"
| ."jobs-101".jobs[0] |= (.conclusion = "cancelled" | .steps = [step("success"), step("cancelled")])
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "success"; "2026-10-21T07:02:00Z")])
| ."jobs-103" = jobs([job(1003; "Integration"; "success"; "GitHub Actions 3"; [step("success")])])
| ctx(map(if .name == "Unit Tests" then .conclusion = "CANCELLED" | .databaseId = 1001 else . end)
      + [check_of(1003; "Integration"; "COMPLETED"; "SUCCESS"; false)])
