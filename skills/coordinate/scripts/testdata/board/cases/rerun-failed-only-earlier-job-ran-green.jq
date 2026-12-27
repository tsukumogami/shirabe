# A re-run of the failed jobs only: attempt 2 lists the job it ran again and not
# the one attempt 1 passed, which still counts as a job that ran (shirabe#3103).
# expect: verified
# check: .counts.jobs == 3 and .counts.jobs_ran == 3
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 2
| ."jobs-101" = jobs([job(1001; "Unit Tests"; "success"; "GitHub Actions 1"; [step("success")]), never(1003; "gate"),
                     second(job(1004; "gate (ubuntu-latest)"; "success"; "GitHub Actions 2"; [step("success")]))])
