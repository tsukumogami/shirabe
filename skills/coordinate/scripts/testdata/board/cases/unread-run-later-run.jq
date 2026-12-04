# Run 101 completed success but its jobs listing answers 404, so the run is
# unread (shirabe#2526). A later run of its workflow at the head, on the same
# event, completed success with a job of another name. Nobody read run 101's
# jobs, so the later run can't answer for them: the run isn't superseded, and
# the board is error:board-read on a jobs-unread reason naming it.
# expect: error:board-read jobs-unread
# check: any(.reasons[]; .code == "jobs-unread" and .run == 101 and .name == "wf-101") and .superseded == []
include "lib";
del(."jobs-101") | .__rc."jobs-101" = 1 | .__err."jobs-101" = "gh: Not Found (HTTP 404)"
| .runs = runs(.runs.workflow_runs + [later(101; 103; "completed"; "success"; "2026-10-21T07:02:00Z")])
| ."jobs-103" = jobs([job(1003; "Integration"; "success"; "GitHub Actions 3"; [step("success")])])
| ctx(. + [check_of(1003; "Integration"; "COMPLETED"; "SUCCESS"; false)])
