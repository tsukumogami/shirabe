# Run 101 completed cancelled and its jobs listing answers 404, so the run is
# unread (shirabe#2526), but a later run of its workflow at the head, on the
# same event, completed success. The cancelled run is still replaced, and
# superseded whole, yet it is still named unread: without its listing, its
# CANCELLED check run for the required `Unit Tests` can't be told apart from
# the head's, so it can't turn a green head red. The board is error:board-read
# on a jobs-unread reason naming run 101, never unverified.
# expect: error:board-read jobs-unread
# check: any(.reasons[]; .code == "jobs-unread" and .run == 101 and .name == "wf-101") and .superseded == [{run: 101, name: "wf-101", by: 103}]
include "lib";
del(."jobs-101") | .__rc."jobs-101" = 1 | .__err."jobs-101" = "gh: Not Found (HTTP 404)"
| .runs.workflow_runs[0].conclusion = "cancelled"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "success"; "2026-10-21T07:02:00Z")])
| ."jobs-103" = jobs([job(1003; "Unit Tests"; "success"; "GitHub Actions 3"; [step("success")])])
| ctx(map(if .name == "Unit Tests" then .conclusion = "CANCELLED" | .databaseId = 1001 | .isRequired = true else . end)
      + [check_of(1003; "Unit Tests"; "COMPLETED"; "SUCCESS"; true)])
