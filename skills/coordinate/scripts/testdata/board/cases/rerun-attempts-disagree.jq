# The run says attempt 3 and passed, but the listing stops at attempt 2: which
# attempt answered isn't settled, so the job that never ran counts (shirabe#3103).
# expect: not-run job-not-run
# check: [.reasons[].job] == [1001]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 3
| ."annotations-1001" = []
| ."jobs-101" = jobs([never(1001; "gate"),
                     second(job(1004; "gate (ubuntu-latest)"; "success"; "GitHub Actions 2"; [step("success")]))])
