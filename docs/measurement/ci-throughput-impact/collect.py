#!/usr/bin/env python3
"""Fetch the GitHub Actions records the CI throughput impact report reads.

Usage: collect.py <cache-dir> [repo ...]
       collect.py --statuses <cache-dir>

Writes, under <cache-dir>/<repo>/:
  runs-<window>.jsonl   every workflow run created in the window (all events)
  jobs/<run_id>.json    the jobs of every attempt of a run the report reads:
                        pull_request runs, and push or schedule runs of the
                        macOS floor workflow on main
  pulls.json            pull requests updated since the before window opened
  statuses/<sha>.json   (--statuses) the commit statuses of each shirabe
                        pull-request head pushed after shirabe#2490 merged

Every record comes from the REST API through `gh api`:
  GET /repos/tsukumogami/<repo>/actions/runs?created=<from>..<to>&per_page=100
  GET /repos/tsukumogami/<repo>/actions/runs/<id>/jobs?filter=all&per_page=100
  GET /repos/tsukumogami/<repo>/pulls?state=all&sort=updated&direction=desc&per_page=100
  GET /repos/tsukumogami/shirabe/commits/<sha>/statuses?per_page=100

The listing is split into time slices small enough that none returns more than
the API's 1000-result ceiling. The script is resumable: a slice or a run whose
file exists is not fetched again. It keeps RESERVE calls of the hourly core
limit free for other clients, sleeping until the reset when it reaches them,
and waits INTERVAL seconds before each call so it never bursts.
"""
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone

ORG = "tsukumogami"
REPOS = ["shirabe", "koto", "niwa", "bunki"]
# Windows are half-open [start, end) in UTC, seven days each.
WINDOWS = {
    "before": ("2026-11-24T00:00:00Z", "2026-12-01T00:00:00Z"),
    "after": ("2026-12-03T00:00:00Z", "2026-12-10T00:00:00Z"),
}
RESERVE = int(os.environ.get("RESERVE", "2000"))
WORKERS = int(os.environ.get("WORKERS", "1"))
# Seconds each worker waits before a call, to cap the call rate per minute.
INTERVAL = float(os.environ.get("INTERVAL", "1"))
FLOOR_WORKFLOW = ".github/workflows/macos-floor.yml"
# shirabe#2490 (skip list entries a local run signed off) merged at this time.
SIGNOFF_FROM = "2026-12-03T21:44:42Z"


def gh(path):
    for attempt in range(5):
        p = subprocess.run(["gh", "api", path], capture_output=True, text=True)
        if p.returncode == 0:
            return json.loads(p.stdout)
        time.sleep(5 * (attempt + 1))
    raise RuntimeError(f"gh api {path} failed: {p.stderr.strip()}")


_calls = 0


def throttle():
    global _calls
    time.sleep(INTERVAL)
    _calls += 1
    if _calls % 25:
        return
    while True:
        core = gh("rate_limit")["resources"]["core"]
        if core["remaining"] > RESERVE:
            return
        wait = max(30, core["reset"] - int(time.time()) + 5)
        print(f"rate: {core['remaining']} left, sleeping {wait}s", file=sys.stderr)
        time.sleep(wait)


def ts(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)


def fmt(d):
    return d.strftime("%Y-%m-%dT%H:%M:%SZ")


def list_slice(repo, start, end):
    """Runs created in [start, end); splits the slice when it holds 1000 or more."""
    q = f"created={fmt(start)}..{fmt(end - timedelta(seconds=1))}"
    base = f"repos/{ORG}/{repo}/actions/runs?{q}&per_page=100"
    throttle()
    first = gh(base + "&page=1")
    total = first["total_count"]
    if total >= 1000 and end - start > timedelta(minutes=10):
        mid = start + (end - start) / 2
        mid = mid.replace(microsecond=0)
        return list_slice(repo, start, mid) + list_slice(repo, mid, end)
    runs = list(first["workflow_runs"])
    page = 2
    while len(runs) < total and page <= 10:
        throttle()
        runs += gh(base + f"&page={page}")["workflow_runs"]
        page += 1
    return runs


def list_runs(cache, repo, window):
    out = os.path.join(cache, repo, f"runs-{window}.jsonl")
    if os.path.exists(out):
        return [json.loads(l) for l in open(out)]
    start, end = (ts(x) for x in WINDOWS[window])
    runs = []
    t = start
    while t < end:
        nxt = min(t + timedelta(hours=6), end)
        runs += list_slice(repo, t, nxt)
        t = nxt
    seen = {}
    for r in runs:
        seen[r["id"]] = r
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out + ".tmp", "w") as f:
        for r in sorted(seen.values(), key=lambda r: r["created_at"]):
            f.write(json.dumps(r) + "\n")
    os.rename(out + ".tmp", out)
    return list(seen.values())


def wants_jobs(run):
    # A run whose conclusion is skipped started no job on a runner: every one
    # of its jobs was skipped, so it is counted as zero jobs without a read.
    if run["conclusion"] == "skipped":
        return False
    if run["event"] == "pull_request":
        return True
    return run["path"] == FLOOR_WORKFLOW and run["head_branch"] == "main"


def fetch_jobs(cache, repo, run):
    out = os.path.join(cache, repo, "jobs", f"{run['id']}.json")
    if os.path.exists(out):
        return
    base = f"repos/{ORG}/{repo}/actions/runs/{run['id']}/jobs?filter=all&per_page=100"
    throttle()
    first = gh(base + "&page=1")
    jobs = list(first["jobs"])
    page = 2
    while len(jobs) < first["total_count"]:
        throttle()
        jobs += gh(base + f"&page={page}")["jobs"]
        page += 1
    with open(out + ".tmp", "w") as f:
        json.dump(jobs, f)
    os.rename(out + ".tmp", out)


def fetch_statuses(cache, repo, sha):
    """Commit statuses of a pull request head; local sign-offs are posted as
    statuses whose context starts with local-ci/ (scripts/local-ci-post.sh)."""
    out = os.path.join(cache, repo, "statuses", f"{sha}.json")
    if os.path.exists(out):
        return
    throttle()
    st = []
    page = 1
    while True:
        batch = gh(f"repos/{ORG}/{repo}/commits/{sha}/statuses?per_page=100&page={page}")
        st += batch
        if len(batch) < 100:
            break
        page += 1
    with open(out + ".tmp", "w") as f:
        json.dump(st, f)
    os.rename(out + ".tmp", out)


def fetch_pulls(cache, repo):
    """Pull requests updated since the before window opened, newest first."""
    out = os.path.join(cache, repo, "pulls.json")
    if os.path.exists(out):
        return
    since = WINDOWS["before"][0]
    pulls = []
    page = 1
    while True:
        throttle()
        batch = gh(f"repos/{ORG}/{repo}/pulls?state=all&sort=updated&direction=desc"
                   f"&per_page=100&page={page}")
        pulls += [p for p in batch if p["updated_at"] >= since]
        if len(batch) < 100 or batch[-1]["updated_at"] < since:
            break
        page += 1
    with open(out + ".tmp", "w") as f:
        json.dump(pulls, f)
    os.rename(out + ".tmp", out)


def usage(problem):
    sys.exit(f"collect.py: {problem}\n" + __doc__.split("\n\n")[1])


def main():
    args = sys.argv[1:]
    statuses = args[:1] == ["--statuses"]
    if statuses:
        args = args[1:]
    # Check every argument before any call: a stray flag taken as the cache
    # directory would start a multi-hour read into the wrong place.
    if not args:
        usage("no cache directory given")
    if any(a.startswith("-") for a in args):
        usage(f"unknown option {next(a for a in args if a.startswith('-'))}")
    if statuses and len(args) > 1:
        usage("--statuses takes only the cache directory")
    unknown = [r for r in args[1:] if r not in REPOS]
    if unknown:
        usage(f"unknown repository {unknown[0]}; choose from {', '.join(REPOS)}")
    if statuses:
        cache = args[0]
        repo = "shirabe"
        os.makedirs(os.path.join(cache, repo, "statuses"), exist_ok=True)
        runs = list_runs(cache, repo, "after")
        shas = sorted({r["head_sha"] for r in runs
                       if r["event"] == "pull_request" and r["created_at"] >= SIGNOFF_FROM})
        with ThreadPoolExecutor(WORKERS) as ex:
            list(ex.map(lambda s: fetch_statuses(cache, repo, s), shas))
        return
    cache = args[0]
    repos = args[1:] or REPOS
    for repo in repos:
        os.makedirs(os.path.join(cache, repo, "jobs"), exist_ok=True)
        fetch_pulls(cache, repo)
        for window in ("after", "before"):
            runs = list_runs(cache, repo, window)
            todo = [r for r in runs if wants_jobs(r)]
            print(f"{repo} {window}: {len(runs)} runs, {len(todo)} to read jobs for",
                  file=sys.stderr)
            if os.environ.get("LIST_ONLY"):
                continue
            with ThreadPoolExecutor(WORKERS) as ex:
                list(ex.map(lambda r: fetch_jobs(cache, repo, r), todo))


if __name__ == "__main__":
    main()
