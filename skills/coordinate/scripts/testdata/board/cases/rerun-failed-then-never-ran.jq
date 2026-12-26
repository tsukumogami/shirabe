# Attempt 1 ran lint and it failed, attempt 2 never started it, and attempt 3
# passed without listing it: lint ran and never passed, so its last entry still
# counts (shirabe#3103).
# expect: not-run job-not-run
# check: [.reasons[].job] == [1005]
include "lib";
def attempt(n; j): j | .run_attempt = n;
.runs.workflow_runs[0].run_attempt = 3
| ."jobs-101" = jobs([job(1003; "lint"; "failure"; "GitHub Actions 1"; [step("success"), step("failure")]),
                     attempt(2; job(1005; "lint"; "cancelled"; null; [])),
                     attempt(3; job(1004; "gate (ubuntu-latest)"; "success"; "GitHub Actions 2"; [step("success")]))])
