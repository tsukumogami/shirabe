#!/usr/bin/env python3
"""Run one job's share of the macOS trial (shirabe#3015). Never merged.

Usage: run.py --check <suites.tsv>
       run.py <job> <suites.tsv> <results directory>

--check only proves the table names 85 different suites that exist here.

A run takes the job's rows in table order, one suite at a time, from the
checkout's root, under /bin/bash 3.2 with a shim that makes a nested `bash`
3.2 too, as scripts/check-bash-floor.sh's system backend does. It carries on
after a failure. Each suite may take its row's limit or the time left before
TRIAL_DEADLINE (epoch seconds), whichever is shorter, so a hang can't take the
job past its own limit. A suite that runs out of time is killed with its
process group. A suite with no time left is reported as not run.

Each result is printed, and appended to results-<job>.tsv, as it lands.
Exit 1 when any suite did not pass or skipped itself.
"""
import os
import re
import signal
import subprocess
import sys
import tempfile
import time


def rows(table):
    for line in open(table):
        if line.strip() and not line.startswith("#"):
            job, limit, suite = line.rstrip("\n").split("\t")
            yield job, int(limit), suite


def check(table):
    suites = [suite for _, _, suite in rows(table)]
    missing = [s for s in suites if not os.path.isfile(s)]
    if len(suites) != 85 or len(set(suites)) != 85 or missing:
        sys.exit(f"table: {len(suites)} rows, {len(set(suites))} different, missing {missing}")
    print("table: 85 different suites, all present")


def stop(proc):
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(proc.pid, sig)
        except (ProcessLookupError, PermissionError):
            pass
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass


def main(job, table, results):
    deadline = float(os.environ["TRIAL_DEADLINE"])
    os.makedirs(results, exist_ok=True)

    shim = tempfile.mkdtemp(prefix="trial-shim.")
    os.symlink("/bin/bash", os.path.join(shim, "bash"))
    env = dict(os.environ, PATH=shim + ":" + os.environ["PATH"])
    # The runner's own command files, and this script's setting, are no
    # suite's business.
    for name in ("GITHUB_STEP_SUMMARY", "GITHUB_OUTPUT", "GITHUB_ENV",
                 "GITHUB_PATH", "GITHUB_STATE", "TRIAL_DEADLINE"):
        env.pop(name, None)
    env["SUITE_SELECT_REQUIRE_YQ"] = "1"

    version = subprocess.run(["bash", "-c", "echo $BASH_VERSION"], env=env,
                             capture_output=True, text=True).stdout.strip()
    print(f"bash: {version}", flush=True)
    if not version.startswith("3.2"):
        sys.exit("a nested bash is not 3.2 here")

    bad = 0
    for row_job, limit, suite in rows(table):
        if row_job != job:
            continue
        log = os.path.join(results, suite.replace("/", "__") + ".log")
        allowed = min(limit, deadline - time.time())
        start = time.time()
        if allowed < 5:
            open(log, "w").close()
            status, code = "not-run", "-"
        else:
            with open(log, "wb") as out:
                proc = subprocess.Popen(["/bin/bash", suite], env=env,
                                        stdin=subprocess.DEVNULL, stdout=out,
                                        stderr=subprocess.STDOUT,
                                        start_new_session=True)
                try:
                    code = proc.wait(timeout=allowed)
                    status = {0: "passed", 87: "self-skipped"}.get(code, "failed")
                except subprocess.TimeoutExpired:
                    stop(proc)
                    status, code = "timed-out", "-"
        secs = round(time.time() - start)

        text = open(log, errors="replace").read()
        lines = text.splitlines()
        skips = [x for x in lines if re.match(r"\s*(SKIP|skip:|SUITE-SKIPPED|DISABLED)", x)]
        totals = [x for x in lines if re.search(r"\d+ (passed|checks|cases|ok)", x)]
        fails = [x for x in lines if re.match(r"\s*(FAIL|not ok)", x)]
        total = (totals or [x for x in lines if x.strip()] or [""])[-1].strip()[:200]
        record = [suite, status, str(code), str(secs), str(len(skips)),
                  total.replace("\t", " ")]
        with open(os.path.join(results, f"results-{job}.tsv"), "a") as out:
            out.write("\t".join(record) + "\n")
        print("RESULT\t" + "\t".join(record), flush=True)
        for line in skips[:20]:
            print("    " + line[:300], flush=True)
        if status in ("failed", "timed-out"):
            bad += 1
            # Indented, so no line of a suite's output is read as a workflow
            # command. The whole log is in the uploaded results.
            for line in fails[:40] + ["--- last lines ---"] + lines[-25:]:
                print("    | " + line[:300], flush=True)
        elif status == "not-run":
            bad += 1
    print(f"job {job}: {bad} did not pass", flush=True)
    sys.exit(1 if bad else 0)


if sys.argv[1] == "--check":
    check(sys.argv[2])
else:
    main(*sys.argv[1:4])
