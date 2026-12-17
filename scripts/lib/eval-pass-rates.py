#!/usr/bin/env python3
"""eval-pass-rates.py - build and stamp shirabe's eval pass-rate record.

The record (schema eval-pass-rates/v1) is the release asset
eval-pass-rates.json. scripts/release-eval-check.sh calls this script; see
docs/designs/current/DESIGN-evals-at-release.md (Decision 3, Security Considerations).

Usage:
  eval-pass-rates.py merge --previous <file or ->... [--no-baseline-reason <text>]
      [--summary <file>]... [--selected <skill>]... --version <v>
      --last-tag <tag or ''> [--confirmed <a,b>] [--tolerance <rate>] --out <file>
  eval-pass-rates.py stamp --record <file> --version <v> [--measured <skill>]...

merge
  Builds the record from this run's script-cases-summary/v1 files, written by
  scripts/lib/script-cases.py (Decision 3 of
  docs/designs/current/DESIGN-skill-regression-detection.md), and the previous
  releases' records, writes it to --out and prints a comparison table.
  - --previous repeats, newest release first. Each previous record only
    supplies the baseline a failing case is labelled against; nothing from it
    is carried into the record this run writes.
  - Every previous record is untrusted. Anything wrong with one (missing,
    over the size cap, unparseable, another schema, any field check failing)
    leaves it out of the baseline, with a warning naming the field and never
    its value. No usable record at all means "no baseline". A previous record
    may hold entries a model-graded run wrote before that path was removed;
    they are validated like any other and never match a script baseline.
  - Every summary is held to script-cases-summary/v1; a file under another
    schema is ignored, so its skills read as having no summary.
  - The record holds the --selected skills and nothing else, since the
    release runs every skill. Each entry is runs 1, runs_passed 1 when every
    case passed and 0 otherwise, assertions_passed and assertions_graded the
    cases passed and run, pass_rate their rate rounded to four places when at
    least one case ran, models ["script"], the summary's scenario_set, cases
    [{name, verdict}] in the summary's order and measured_at --version. A
    skill that ran no case gets the entry with zero counts, cases [] and no
    pass_rate; it is not a failure. The runner's id, reason, refused,
    uncovered and unrounded pass_rate are left out.
  - A summary entry is held to case names matching [A-Za-z0-9._-]+, verdicts
    pass or fail, cases_passed at most cases_run, as many cases as cases_run
    and as many passing ones as cases_passed, and an `uncovered`, when
    present, of true or false. A file that breaks it is ignored, so its
    skills read as having no summary.
  - A selected skill with no readable summary entry is an infrastructure
    failure, recorded as exit_code 2.
  - Each failing case prints "case <skill>/<case>: <label>", labelled against
    the skill's baseline: the newest entry among the previous records whose
    models is exactly ["script"] and that has a pass_rate, whatever its
    scenario set. "regressed" when the case passed there or the skill's rate
    is below that entry's; otherwise "still failing" when the case failed
    there; otherwise "failing, no baseline".
  - The exit never reads the baseline, and --tolerance, still accepted as a
    rate from 0 to 1, changes nothing. Any failing case exits 5, the output
    ending with "confirm: RELEASE_CONFIRMED_DROPS=<every skill with a failing
    case>", unless --confirmed names every one of those skills, when it
    prints "confirmed: <skill>" for each and exits 0.
  Exit codes: 0 clean; 1 a selected skill has no readable summary entry (an
  infrastructure failure outranks a failing case); 5 a failing case not
  covered by --confirmed; 2 usage.
  A record entry's cases must be a list of {name, verdict} objects under the
  same name and verdict rule, or the record is unusable.

stamp
  Sets the record's version, and measured_at of each --measured skill present
  in it, to --version, leaving every other skill untouched.
  Exit codes: 0 stamped; 1 the record is missing or invalid; 2 usage.
"""

import argparse
import json
import math
import os
import re
import sys
import tempfile

SCHEMA = "eval-pass-rates/v1"
SCRIPT_SUMMARY_SCHEMA = "script-cases-summary/v1"
SIZE_CAP = 1024 * 1024

SEMVER_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
TAG_RE = re.compile(r"^v[0-9]+\.[0-9]+\.[0-9]+$")
SKILL_RE = re.compile(r"^[a-z0-9][a-z0-9-]*$")
MODEL_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:-]*$")
SCENARIO_SET_RE = re.compile(r"^sha256:[0-9a-f]{64}$")
# Matched with fullmatch: a "$" anchor would let a trailing newline through.
CASE_NAME_RE = re.compile(r"[A-Za-z0-9._-]+")
VERDICTS = ("pass", "fail")
SCRIPT_MODELS = ("script",)

COUNT_FIELDS = ("runs", "runs_passed", "assertions_passed", "assertions_graded")
# The session model of an entry measured without an explicit EVAL_MODEL: the
# claude CLI's own default. Records written before the field existed are read
# as this.
DEFAULT_SESSION = "default"
INFRA_EXITS = (2, 3, 4)


class Invalid(Exception):
    """A field check failed. The message names the field, never its value."""


def is_count(value):
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def rate_of(passed, graded):
    return round(passed / graded, 4)


def check_counts(entry, where):
    for field in COUNT_FIELDS:
        if not is_count(entry.get(field)):
            raise Invalid("%s.%s is not a non-negative integer" % (where, field))
    if entry["runs_passed"] > entry["runs"]:
        raise Invalid("%s.runs_passed exceeds %s.runs" % (where, where))
    if entry["assertions_passed"] > entry["assertions_graded"]:
        raise Invalid("%s.assertions_passed exceeds %s.assertions_graded" % (where, where))


def check_models(models, where):
    if not isinstance(models, list):
        raise Invalid("%s.models is not a list" % where)
    for model in models:
        if not isinstance(model, str) or not MODEL_RE.match(model):
            raise Invalid("%s.models has an invalid model" % where)


def session_model_of(entry, where):
    """The entry's session_model, DEFAULT_SESSION when it has none."""
    if "session_model" not in entry:
        return DEFAULT_SESSION
    value = entry["session_model"]
    if not isinstance(value, str) or not MODEL_RE.match(value):
        raise Invalid("%s.session_model is not a model name" % where)
    return value


def scenario_set_of(entry, where):
    """The entry's scenario_set, None when it has none (written before the field existed)."""
    if "scenario_set" not in entry:
        return None
    value = entry["scenario_set"]
    if not isinstance(value, str) or not SCENARIO_SET_RE.match(value):
        raise Invalid("%s.scenario_set is not a sha256: digest" % where)
    return value


def clean_cases(cases, where):
    """Validate a cases list; return it rebuilt as [{name, verdict}]."""
    if not isinstance(cases, list):
        raise Invalid("%s.cases is not a list" % where)
    out = []
    for item in cases:
        if not isinstance(item, dict):
            raise Invalid("%s.cases has an item that is not an object" % where)
        name = item.get("name")
        if not isinstance(name, str) or not CASE_NAME_RE.fullmatch(name):
            raise Invalid("%s.cases has an invalid case name" % where)
        verdict = item.get("verdict")
        if not isinstance(verdict, str) or verdict not in VERDICTS:
            raise Invalid("%s.cases has a verdict that is not pass or fail" % where)
        out.append({"name": name, "verdict": verdict})
    return out


def clean_record_entry(entry, where):
    """Validate one skill entry of a record; return it rebuilt from the field list."""
    if not isinstance(entry, dict):
        raise Invalid("%s is not an object" % where)
    check_counts(entry, where)
    check_models(entry.get("models"), where)
    measured_at = entry.get("measured_at")
    if not isinstance(measured_at, str) or not SEMVER_RE.match(measured_at):
        raise Invalid("%s.measured_at is not a semver version" % where)
    out = {field: entry[field] for field in COUNT_FIELDS}
    out["models"] = list(entry["models"])
    out["measured_at"] = measured_at
    session_model = session_model_of(entry, where)
    if "session_model" in entry:
        out["session_model"] = session_model
    scenario_set = scenario_set_of(entry, where)
    if scenario_set is not None:
        out["scenario_set"] = scenario_set
    if "cases" in entry:
        out["cases"] = clean_cases(entry["cases"], where)
    has_rate = "pass_rate" in entry
    has_exit = "exit_code" in entry
    if has_rate and has_exit:
        raise Invalid("%s has both pass_rate and exit_code" % where)
    if has_rate:
        rate = entry["pass_rate"]
        if (isinstance(rate, bool) or not isinstance(rate, (int, float))
                or not math.isfinite(rate) or rate < 0 or rate > 1):
            raise Invalid("%s.pass_rate is not a finite number in [0, 1]" % where)
        if entry["assertions_graded"] == 0:
            raise Invalid("%s.pass_rate is present with no graded assertion" % where)
        expected = rate_of(entry["assertions_passed"], entry["assertions_graded"])
        if abs(rate - expected) > 0.00005:
            raise Invalid("%s.pass_rate disagrees with the counts" % where)
        out["pass_rate"] = expected
    if has_exit:
        code = entry["exit_code"]
        if isinstance(code, bool) or code not in INFRA_EXITS:
            raise Invalid("%s.exit_code is not 2, 3 or 4" % where)
        out["exit_code"] = code
    return out


def clean_record(data):
    """Validate a whole record; return it rebuilt from the field list."""
    if not isinstance(data, dict):
        raise Invalid("the record is not an object")
    if data.get("schema") != SCHEMA:
        raise Invalid("schema is not %s" % SCHEMA)
    version = data.get("version")
    if not isinstance(version, str) or not SEMVER_RE.match(version):
        raise Invalid("version is not a semver version")
    last_tag = data.get("last_tag")
    if not isinstance(last_tag, str) or (last_tag != "" and not TAG_RE.match(last_tag)):
        raise Invalid("last_tag is not a v<major>.<minor>.<patch> tag")
    skills = data.get("skills")
    if not isinstance(skills, dict):
        raise Invalid("skills is not an object")
    clean = {}
    for name, entry in skills.items():
        if not isinstance(name, str) or not SKILL_RE.match(name):
            raise Invalid("skills has an invalid skill name")
        clean[name] = clean_record_entry(entry, "skills.%s" % name)
    return {"schema": SCHEMA, "version": version, "last_tag": last_tag, "skills": clean}


def read_json_capped(path):
    """Read a JSON file under the size cap. Raises Invalid with a reason."""
    try:
        size = os.path.getsize(path)
    except OSError:
        raise Invalid("the file is missing")
    if size > SIZE_CAP:
        raise Invalid("the file is over the %d-byte size cap" % SIZE_CAP)
    try:
        with open(path, "rb") as fh:
            raw = fh.read(SIZE_CAP + 1)
        return json.loads(raw.decode("utf-8"))
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        raise Invalid("the file does not parse as JSON")


def load_previous(path, reason):
    """Return (record or None, warning or None)."""
    if path == "-":
        return None, reason or "no previous record"
    try:
        return clean_record(read_json_capped(path)), None
    except Invalid as exc:
        return None, str(exc)


def compose_baseline(paths, reason):
    """Read the previous records, ordered newest first.

    Returns (history, warnings). history maps each skill to its entries with
    a pass_rate, newest first, for finding the skill's script baseline. When
    no record was usable history is empty and the last warning says why.
    """
    records = []
    warnings = []
    why = reason or ("no previous record was usable" if len(paths) > 1 else "no previous record")
    for index, path in enumerate(paths):
        record, warning = load_previous(path, reason)
        if record is not None:
            records.append(record)
        elif len(paths) > 1:
            # Among several, a "-" (no record for that release) is nothing to
            # report; with one path, its reason is the whole baseline's.
            if path != "-":
                warnings.append("previous record %d ignored: %s" % (index + 1, warning))
        else:
            why = warning
    if not records:
        warnings.append("no baseline: %s" % why)
        return {}, warnings
    history = {}
    for record in records:
        for name, entry in record["skills"].items():
            if "pass_rate" in entry:
                history.setdefault(name, []).append(entry)
    return history, warnings


def clean_script_summary_entry(entry, where):
    """Validate one skill entry of a script-cases-summary/v1 file; return the
    fields the record uses, rebuilt."""
    if not isinstance(entry, dict):
        raise Invalid("%s is not an object" % where)
    for field in ("cases_run", "cases_passed"):
        if not is_count(entry.get(field)):
            raise Invalid("%s.%s is not a non-negative integer" % (where, field))
    run, passed = entry["cases_run"], entry["cases_passed"]
    if passed > run:
        raise Invalid("%s.cases_passed exceeds %s.cases_run" % (where, where))
    cases = clean_cases(entry.get("cases"), where)
    if len(cases) != run:
        raise Invalid("%s.cases does not hold %s.cases_run cases" % (where, where))
    if sum(1 for case in cases if case["verdict"] == "pass") != passed:
        raise Invalid("%s.cases does not hold %s.cases_passed passing cases" % (where, where))
    if "uncovered" in entry and not isinstance(entry["uncovered"], bool):
        raise Invalid("%s.uncovered is not true or false" % where)
    out = {"cases_run": run, "cases_passed": passed, "cases": cases}
    scenario_set = scenario_set_of(entry, where)
    if scenario_set is not None:
        out["scenario_set"] = scenario_set
    return out


def load_summaries(paths):
    """Collect this run's summary entries by skill, every file held to
    SCRIPT_SUMMARY_SCHEMA. Returns (entries, warnings)."""
    entries = {}
    warnings = []
    for index, path in enumerate(paths):
        where = "summary %d" % (index + 1)
        try:
            data = read_json_capped(path)
            if not isinstance(data, dict) or data.get("schema") != SCRIPT_SUMMARY_SCHEMA:
                raise Invalid("schema is not %s" % SCRIPT_SUMMARY_SCHEMA)
            skills = data.get("skills")
            if not isinstance(skills, dict):
                raise Invalid("skills is not an object")
            found = {}
            for name, entry in skills.items():
                if not isinstance(name, str) or not SKILL_RE.match(name):
                    raise Invalid("skills has an invalid skill name")
                found[name] = clean_script_summary_entry(entry, "skills.%s" % name)
            entries.update(found)
        except Invalid as exc:
            warnings.append("%s ignored: %s" % (where, exc))
    return entries, warnings


def script_entry(summary, version):
    """The record entry for a skill this run measured, or one that failed."""
    if summary is None:
        entry = {field: 0 for field in COUNT_FIELDS}
        entry.update({"models": [], "measured_at": version, "exit_code": 2})
        return entry
    run, passed = summary["cases_run"], summary["cases_passed"]
    entry = {"runs": 1, "runs_passed": 1 if passed == run else 0,
             "assertions_passed": passed, "assertions_graded": run,
             "models": list(SCRIPT_MODELS)}
    if "scenario_set" in summary:
        entry["scenario_set"] = summary["scenario_set"]
    entry["cases"] = list(summary["cases"])
    entry["measured_at"] = version
    if run:
        entry["pass_rate"] = rate_of(passed, run)
    return entry


def script_baseline(history, name):
    """The skill's newest script measurement with a pass_rate, whatever its
    scenario set, or None."""
    for earlier in history.get(name, []):
        if earlier["models"] == list(SCRIPT_MODELS):
            return earlier
    return None


def case_label(entry, case, base):
    """How a failing case of this run reads against the skill's baseline."""
    if base is None:
        return "failing, no baseline"
    verdicts = {c["name"]: c["verdict"] for c in base.get("cases", [])}
    if verdicts.get(case) == "pass" or entry["pass_rate"] < base["pass_rate"]:
        return "regressed"
    if verdicts.get(case) == "fail":
        return "still failing"
    return "failing, no baseline"


def write_atomic(path, data):
    directory = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".eval-pass-rates.")
    try:
        with os.fdopen(fd, "w") as fh:
            json.dump(data, fh, indent=2, sort_keys=True)
            fh.write("\n")
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def fmt_rate(entry):
    if entry is None:
        return "-"
    if "pass_rate" in entry:
        return "%.4f" % entry["pass_rate"]
    if "exit_code" in entry:
        return "exit %d" % entry["exit_code"]
    return "-"


class UsageError(Exception):
    pass


def parse_skill_list(text, flag):
    names = [n for n in text.split(",") if n] if text else []
    for name in names:
        if not SKILL_RE.match(name):
            raise UsageError("%s has an invalid skill name" % flag)
    return names


def cmd_merge(args):
    if not SEMVER_RE.match(args.version):
        raise UsageError("--version is not a semver version")
    if args.last_tag and not TAG_RE.match(args.last_tag):
        raise UsageError("--last-tag is not a v<major>.<minor>.<patch> tag")
    for name in args.selected:
        if not SKILL_RE.match(name):
            raise UsageError("--selected has an invalid skill name")
    confirmed = set(parse_skill_list(args.confirmed, "--confirmed"))
    try:
        tolerance = float(args.tolerance)
    except ValueError:
        raise UsageError("--tolerance is not a number")
    if not math.isfinite(tolerance) or tolerance < 0 or tolerance > 1:
        raise UsageError("--tolerance is not a rate from 0 to 1")
    # Accepted and checked so a caller that still passes it keeps working;
    # a script run's exit never reads the baseline, so it changes nothing.

    history, baseline_warnings = compose_baseline(args.previous, args.no_baseline_reason)
    for message in baseline_warnings:
        print("warning: %s" % message)
    summaries, summary_warnings = load_summaries(args.summary)
    for message in summary_warnings:
        print("warning: %s" % message)
    return merge_script(args, history, summaries, confirmed)


def merge_script(args, history, summaries, confirmed):
    """merge: the record from this run alone, a label for each failing case,
    and an exit that never reads the baseline."""
    selected = sorted(set(args.selected))
    skills = {}
    for name in selected:
        if name not in summaries:
            print("warning: no summary for %s" % name)
        skills[name] = script_entry(summaries.get(name), args.version)

    record = {"schema": SCHEMA, "version": args.version, "last_tag": args.last_tag,
              "skills": skills}
    write_atomic(args.out, record)

    print("")
    print("%-24s %-10s %-10s %s" % ("skill", "current", "previous", "measured at"))
    infra = []
    failing = []
    labels = []
    for name in selected:
        entry = skills[name]
        base = script_baseline(history, name)
        print("%-24s %-10s %-10s %s" % (name, fmt_rate(entry), fmt_rate(base),
                                        base["measured_at"] if base else "-"))
        if name not in summaries:
            infra.append(name)
            continue
        failed = [case["name"] for case in entry["cases"] if case["verdict"] == "fail"]
        if failed:
            failing.append(name)
        for case in failed:
            labels.append("case %s/%s: %s" % (name, case, case_label(entry, case, base)))
    print("record: %s" % args.out)
    if labels:
        print("")
        for line in labels:
            print(line)

    if infra:
        print("")
        for name in infra:
            print("infrastructure failure: %s (no summary, recorded as exit 2)" % name)
        return 1
    if any(name not in confirmed for name in failing):
        print("")
        print("confirm: RELEASE_CONFIRMED_DROPS=%s" % ",".join(failing))
        return 5
    for name in failing:
        print("confirmed: %s" % name)
    return 0


def cmd_stamp(args):
    if not SEMVER_RE.match(args.version):
        raise UsageError("--version is not a semver version")
    for name in args.measured:
        if not SKILL_RE.match(name):
            raise UsageError("--measured has an invalid skill name")
    try:
        record = clean_record(read_json_capped(args.record))
    except Invalid as exc:
        print("error: the record is invalid: %s" % exc, file=sys.stderr)
        return 1
    record["version"] = args.version
    for name in args.measured:
        if name in record["skills"]:
            record["skills"][name]["measured_at"] = args.version
    write_atomic(args.record, record)
    return 0


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise UsageError(message)


def main(argv):
    parser = Parser(prog="eval-pass-rates.py")
    sub = parser.add_subparsers(dest="command")
    merge = sub.add_parser("merge")
    merge.error = parser.error
    merge.add_argument("--previous", action="append", required=True)
    merge.add_argument("--no-baseline-reason", default="")
    merge.add_argument("--summary", action="append", default=[])
    merge.add_argument("--selected", action="append", default=[])
    merge.add_argument("--version", required=True)
    merge.add_argument("--last-tag", required=True)
    merge.add_argument("--confirmed", default="")
    merge.add_argument("--tolerance", default="0")
    merge.add_argument("--out", required=True)
    stamp = sub.add_parser("stamp")
    stamp.error = parser.error
    stamp.add_argument("--record", required=True)
    stamp.add_argument("--version", required=True)
    stamp.add_argument("--measured", action="append", default=[])
    try:
        args = parser.parse_args(argv)
        if args.command == "merge":
            return cmd_merge(args)
        if args.command == "stamp":
            return cmd_stamp(args)
        raise UsageError("a command is required: merge or stamp")
    except UsageError as exc:
        print("usage error: %s" % exc, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
