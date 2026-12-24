# The later attempt failed, so it doesn't answer for the job attempt 1 never ran:
# both are reported, though another job of attempt 2 passed (shirabe#3103).
# expect: unverified job-conclusion job-not-run
# check: ([.reasons[] | select(.job) | .job] | sort) == [1001, 1004]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0] |= (.run_attempt = 2 | .conclusion = "failure")
| ."annotations-1001" = []
| ."jobs-101" = jobs([never(1001; "gate"),
                     second(job(1004; "gate (ubuntu-latest)"; "failure"; "GitHub Actions 2"; [step("success"), step("failure")])),
                     second(job(1005; "build (ubuntu-latest)"; "success"; "GitHub Actions 3"; [step("success")]))])
