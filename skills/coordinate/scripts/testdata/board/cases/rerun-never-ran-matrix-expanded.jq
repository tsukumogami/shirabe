# Run 101 was cancelled before its matrix expanded, so attempt 1 lists the two
# jobs under their plain names with no step, and was then re-run: attempt 2
# passed, its jobs named with their matrix values. The plain names recur in no
# later attempt, and they still don't count (shirabe#3103).
# expect: verified
# check: .reasons == [] and .counts.jobs == 5 and .counts.jobs_ran == 4 and .superseded == [{run: 101, name: "wf-101", latest_attempt: 2, earlier: [1]}]
include "lib";
def never(id; name): job(id; name; "cancelled"; null; []);
def second(j): j | .run_attempt = 2;
.runs.workflow_runs[0].run_attempt = 2
| ."jobs-101" = jobs([never(1001; "gate-suites"), never(1003; "gate"),
                     second(job(1004; "gate-suites (ubuntu-latest, 1)"; "success"; "GitHub Actions 1"; [step("success")])),
                     second(job(1005; "gate-suites (ubuntu-latest, 2)"; "success"; "GitHub Actions 2"; [step("success")])),
                     second(job(1006; "gate (ubuntu-latest)"; "success"; "GitHub Actions 3"; [step("success")])),
                     second(skipped_job(1007; "notes"))])
