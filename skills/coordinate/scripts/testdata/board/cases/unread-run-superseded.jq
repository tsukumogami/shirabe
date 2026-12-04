# Run 101 completed cancelled and its jobs listing answers 404, so the run is
# unread (shirabe#2526), but a later run of its workflow at the head, on the
# same event, completed success. A cancelled run with a later completed run
# of its key was replaced, so it is superseded whole and its read doesn't
# matter: verified, with no jobs-unread.
# expect: verified
# check: .superseded == [{run: 101, name: "wf-101", by: 103}] and all(.reasons[]; .code != "jobs-unread")
include "lib";
del(."jobs-101") | .__rc."jobs-101" = 1 | .__err."jobs-101" = "gh: Not Found (HTTP 404)"
| .runs.workflow_runs[0].conclusion = "cancelled"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "success"; "2026-10-21T07:02:00Z")])
| ."jobs-103" = jobs([job(1003; "Unit Tests"; "success"; "GitHub Actions 3"; [step("success")])])
| ctx(. + [check_of(1003; "Unit Tests"; "COMPLETED"; "SUCCESS"; false)])
