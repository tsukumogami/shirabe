# The latest attempt only skipped jobs: nothing in it ran and passed, so the job
# attempt 1 never ran still counts (shirabe#3103).
# expect: not-run job-not-run
# check: [.reasons[].job] == [1001]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 2
| ."annotations-1001" = []
| ."jobs-101" = jobs([never(1001; "gate"), second(skipped_job(1004; "gate (ubuntu-latest)"))])
