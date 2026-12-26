# Attempt 2 passed but doesn't list lint, which ran and failed in attempt 1: a
# job that ran still counts, whatever the later attempt says (shirabe#3103).
# expect: unverified job-conclusion
# check: [.reasons[].job] == [1003]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 2
| ."jobs-101" = jobs([never(1001; "gate"), job(1003; "lint"; "failure"; "GitHub Actions 1"; [step("success"), step("failure")]),
                     second(job(1004; "gate (ubuntu-latest)"; "success"; "GitHub Actions 2"; [step("success")]))])
