# A job that never ran in the run's latest attempt is still not run, even with
# the run concluded success and another job of that attempt green (shirabe#3103).
# expect: not-run job-not-run
# check: [.reasons[].job] == [1005]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 2
| ."annotations-1005" = []
| ."jobs-101" = jobs([never(1001; "gate"),
                     second(job(1004; "gate (ubuntu-latest)"; "success"; "GitHub Actions 2"; [step("success")])),
                     second(never(1005; "deploy"))])
