#!/usr/bin/env python3
"""Tests for scripts/lib/check-evals-shape.py: the tier-2 release-subset rule,
the script-graded case shape, and the hand-off targets.
Also how scripts/lib/script-cases.py selects, prints and records a scenario
that has a name and no number.
Also --case-parts, the parts of the scripts under scripts/cases/: RealTreeTest
runs it on the checkout, the one run of it a pull request gets.

Usage: python3 scripts/lib/check-evals-shape_test.py

Writes throwaway evals.json files and fixture repositories (each its own
`git init`) and runs the checker on them. Copies of the real tree, made once
into a temporary repository, take the case deletions and the template
mutations, so the checkout is never changed. Every check runs with no koto on
PATH: the shape check reads templates as text. The older rules (names,
prompts, criteria, the reference-only exemption) are covered by
scripts/check-skill_test.sh.

Needs git. koto is needed only by test_verdicts_are_the_same_with_koto_on_path,
which runs the checker again with koto on PATH and fails without it.
"""

import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "check-evals-shape.py")
RUNNER = os.path.join(HERE, "script-cases.py")
RECORD = os.path.join(HERE, "eval-pass-rates.py")
ROOT = os.path.dirname(os.path.dirname(HERE))
_TMP = tempfile.TemporaryDirectory()

# A PATH with python3 and git but no koto, so no verdict can lean on it.
NOKOTO_BIN = os.path.join(_TMP.name, "nokoto-bin")
os.mkdir(NOKOTO_BIN)
os.symlink(sys.executable, os.path.join(NOKOTO_BIN, "python3"))
_GIT = shutil.which("git")
if _GIT:
    os.symlink(_GIT, os.path.join(NOKOTO_BIN, "git"))
NOKOTO_PATH = NOKOTO_BIN + os.pathsep + "/usr/bin" + os.pathsep + "/bin"


def constant(path, name):
    spec = importlib.util.spec_from_file_location("loaded", path)
    module = importlib.util.module_from_spec(spec)
    # No __pycache__ left beside the script in the work tree.
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return getattr(module, name)


def env(koto=False):
    out = dict(os.environ)
    if not koto:
        out["PATH"] = NOKOTO_PATH
    return out


def shape(evals_path, skill_md, koto=False):
    proc = subprocess.run([sys.executable, SCRIPT, evals_path, skill_md],
                          capture_output=True, text=True, env=env(koto))
    return proc.returncode, proc.stdout + proc.stderr


def case_parts(*args):
    proc = subprocess.run([sys.executable, SCRIPT, "--case-parts"] + list(args),
                          capture_output=True, text=True, env=env())
    return proc.returncode, proc.stdout + proc.stderr


def git(repo, *args):
    subprocess.run(["git", "-C", repo] + list(args), check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def write(path, text, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
    if mode is not None:
        os.chmod(path, mode)


def scenario(name, tier=1, **extra):
    entry = {"grader": "description", "name": name, "prompt": "do " + name,
             "expectations": ["it works"]}
    if tier != 1:
        entry["tier"] = tier
    entry.update(extra)
    return entry


class ShapeCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.skill_md = os.path.join(self.tmp.name, "SKILL.md")
        with open(self.skill_md, "w") as fh:
            fh.write("# skill\n")

    def tearDown(self):
        self.tmp.cleanup()

    def check(self, evals):
        path = os.path.join(self.tmp.name, "evals.json")
        with open(path, "w") as fh:
            json.dump({"evals": evals}, fh)
        return shape(path, self.skill_md)


class ReleaseSubsetTest(ShapeCase):
    def test_one_release_per_behaviour_passes(self):
        rc, out = self.check([
            scenario("plan-a"),
            scenario("merge-a", tier=2, behaviour="merge-refused", release=True),
            scenario("merge-b", tier=2, behaviour="merge-refused"),
            scenario("resume-a", tier=2, behaviour="resume", release=True),
        ])
        self.assertEqual(rc, 0, out)
        self.assertIn("shape ok", out)

    def test_tier1_only_suite_needs_nothing(self):
        rc, out = self.check([scenario("plan-a"), scenario("plan-b")])
        self.assertEqual(rc, 0, out)

    def test_tier2_without_behaviour_fails(self):
        rc, out = self.check([scenario("merge-a", tier=2, release=True)])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'merge-a' (#1): a tier-2 entry needs a kebab-case `behaviour`", out)

    def test_behaviour_with_no_release_fails(self):
        rc, out = self.check([scenario("merge-a", tier=2, behaviour="merge-refused"),
                              scenario("merge-b", tier=2, behaviour="merge-refused")])
        self.assertEqual(rc, 1, out)
        self.assertIn("behaviour 'merge-refused' needs exactly one `\"release\": true` entry, has 0",
                      out)

    def test_behaviour_with_two_releases_fails_naming_both(self):
        rc, out = self.check([
            scenario("merge-a", tier=2, behaviour="merge-refused", release=True),
            scenario("merge-b", tier=2, behaviour="merge-refused", release=True),
        ])
        self.assertEqual(rc, 1, out)
        self.assertIn("has 2: eval 'merge-a' (#1), eval 'merge-b' (#2)", out)

    def test_release_must_be_true(self):
        rc, out = self.check([scenario("merge-a", tier=2, behaviour="m", release=True),
                              scenario("merge-b", tier=2, behaviour="m", release=False)])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'merge-b' (#2): `release` is only ever `true`", out)

    def test_tier1_entry_with_behaviour_or_release_fails(self):
        for extra in ({"behaviour": "x"}, {"release": True}):
            with self.subTest(extra=extra):
                rc, out = self.check([scenario("plan-a", **extra)])
                self.assertEqual(rc, 1, out)
                self.assertIn("belong on tier-2 entries", out)

    def test_name_with_a_comma_fails(self):
        rc, out = self.check([scenario("plan,a")])
        self.assertEqual(rc, 1, out)
        self.assertIn("`name` can't contain a comma", out)

    def test_the_release_record_holds_names_to_the_same_rule(self):
        self.assertEqual(constant(SCRIPT, "CASE_NAME").pattern,
                         constant(RECORD, "CASE_NAME_RE").pattern)

    def test_a_name_with_other_characters_fails(self):
        # Two of these would be reported under one name, or not recorded.
        for bad in ("walk: one", "walk one", "35 walk", "walk\n"):
            with self.subTest(name=bad):
                rc, out = self.check([scenario(bad)])
                self.assertEqual(rc, 1, out)
                self.assertIn("`name` may hold only letters, digits, `.`, `_` and `-`", out)

    def test_tier_outside_one_and_two_fails(self):
        # Every reader takes tier-2 as `tier` other than 1; a 3, a "2" or a
        # boolean would read differently to different readers (shirabe#880).
        for bad in (3, 0, "2", True, None):
            entry = scenario("merge-a", tier=2, behaviour="merge-refused", release=True)
            entry["tier"] = bad
            rc, out = self.check([entry])
            self.assertEqual(rc, 1, (bad, out))
            self.assertIn("`tier` is 1 or 2 (absent means 1), not %s" % json.dumps(bad), out)
            self.assertNotIn("behaviour", out, (bad, out))

    def test_tier_one_and_two_pass(self):
        rc, out = self.check([scenario("plan-a", tier=1),
                              scenario("merge-a", tier=2, behaviour="merge-refused", release=True)])
        self.assertEqual(rc, 0, out)

    def test_behaviour_must_be_kebab_case(self):
        rc, out = self.check([scenario("merge-a", tier=2, behaviour="Merge Refused", release=True)])
        self.assertEqual(rc, 1, out)
        self.assertIn("needs a kebab-case `behaviour`", out)


class RepeatedIdTest(ShapeCase):
    """Older scenarios carry a number, and no two entries in one file share one."""

    def test_a_repeated_id_fails_naming_both(self):
        rc, out = self.check([scenario("plan-a", id=70), scenario("plan-b", id=71),
                              scenario("plan-c", id=70)])
        self.assertIn("repeated id 70", out)
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'plan-c' (#3): repeated id 70, also on eval 'plan-a' (#1)", out)
        self.assertNotIn("plan-b", out)

    def test_a_repeat_with_a_script_case_fails(self):
        # A script case is checked apart from the graded rules; its id is
        # compared with every other entry's all the same.
        fx = Fixture()
        self.addCleanup(fx.close)
        rc, out = fx.check([scenario("plan-a", id=34), script_case()])
        self.assertIn("repeated id 34", out)
        self.assertEqual(rc, 1, out)
        rc, out = fx.check([scenario("plan-a", id=33), script_case()])
        self.assertEqual(rc, 0, out)

    def test_distinct_ids_pass(self):
        rc, out = self.check([scenario("plan-a", id=1), scenario("plan-b", id=2)])
        self.assertEqual(rc, 0, out)

    def test_entries_without_an_id_are_not_compared(self):
        rc, out = self.check([scenario("plan-a"), scenario("plan-b")])
        self.assertEqual(rc, 0, out)

    def test_one_and_true_are_not_the_same_id(self):
        rc, out = self.check([scenario("plan-a", id=1), scenario("plan-b", id=True)])
        self.assertEqual(rc, 0, out)


class RepeatedNameTest(ShapeCase):
    """A scenario is selected by its name, so no two entries in one file share one."""

    def test_a_repeated_name_fails_naming_both(self):
        for ids in ({}, {"id": 1}):
            with self.subTest(ids=ids):
                rc, out = self.check([scenario("plan-a", **ids), scenario("plan-b"),
                                      scenario("plan-a")])
                self.assertEqual(rc, 1, out)
                self.assertIn("eval 'plan-a' (#3): repeated name \"plan-a\", also on "
                              "eval 'plan-a' (#1)", out)
                self.assertNotIn("plan-b", out)

    def test_a_repeat_with_a_script_case_fails(self):
        fx = Fixture()
        self.addCleanup(fx.close)
        name = "handoff-execute-contract"
        rc, out = fx.check([scenario(name), script_case(name)])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval '%s' (#2): repeated name \"%s\", also on eval '%s' (#1)"
                      % (name, name, name), out)

    def test_a_null_number_counts_as_none(self):
        rc, out = self.check([scenario("plan-a", id=None), scenario("plan-b", id=None)])
        self.assertEqual(rc, 0, out)

    def test_a_missing_name_is_not_a_repeat(self):
        nameless = scenario("plan-a")
        del nameless["name"]
        rc, out = self.check([nameless, dict(nameless)])
        self.assertEqual(rc, 1, out)
        self.assertIn("missing or empty `name`", out)
        self.assertNotIn("repeated", out)


def script_case(name="handoff-execute-contract", **extra):
    entry = {"id": 34, "name": name, "grader": "script", "handoff": "execute",
             "run": "scripts/check-handoff.sh deliver execute"}
    entry.update(extra)
    return entry


class Fixture:
    """A fixture repository: its own `git init`, a stand-in check-handoff.sh,
    scripts/lib/script-cases.py copied in, and the skills a case names."""

    def __init__(self, skill="deliver", others=("execute",)):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = os.path.realpath(self.tmp.name)
        self.skill = skill
        write(self.path("scripts/check-handoff.sh"), "#!/bin/sh\nexit 0\n", 0o755)
        write(self.path("scripts/release-eval-check.sh"), "#!/bin/sh\nexit 0\n", 0o755)
        write(self.path("scripts/check-handoff.routes.tsv"), "# from, to, suite\n"
              "deliver\texecute\tskills/deliver/scripts/a_test.sh\n"
              "deliver\texecute\tskills/deliver/scripts/b_test.sh\tB_SECTION/2\n")
        os.makedirs(self.path("scripts/lib"))
        shutil.copy(RUNNER, self.path("scripts/lib/script-cases.py"))
        write(self.path("skills/%s/SKILL.md" % skill), "# %s\n" % skill)
        for other in others:
            os.makedirs(self.path("skills/%s" % other), exist_ok=True)
        git(self.root, "init", "-q")
        self.commit()

    def path(self, rel):
        return os.path.join(self.root, rel)

    def commit(self):
        git(self.root, "add", "-A")

    def template(self, name, text):
        write(self.path("skills/%s/koto-templates/%s" % (self.skill, name)), text)

    def evals(self, evals):
        write(self.path("skills/%s/evals/evals.json" % self.skill), json.dumps({"evals": evals}))

    def check(self, evals=None):
        if evals is not None:
            self.evals(evals)
        return shape(self.path("skills/%s/evals/evals.json" % self.skill),
                     self.path("skills/%s/SKILL.md" % self.skill))

    def runner(self):
        proc = subprocess.run([sys.executable, self.path("scripts/lib/script-cases.py"),
                               self.skill], capture_output=True, text=True, env=env())
        return proc.returncode, proc.stdout + proc.stderr

    def close(self):
        self.tmp.cleanup()


def numberless(name, **extra):
    """script_case() with no number."""
    entry = script_case(name, **extra)
    del entry["id"]
    return entry


class NumberlessTest(unittest.TestCase):
    """A scenario with a name and no number, from the shape check to the summary."""

    def setUp(self):
        self.fx = Fixture()
        self.addCleanup(self.fx.close)

    def run_cases(self, *args):
        proc = subprocess.run([sys.executable, self.fx.path("scripts/lib/script-cases.py")]
                              + list(args), capture_output=True, text=True, env=env())
        return proc.returncode, proc.stdout, proc.stderr

    def summary(self, evals, *args):
        self.fx.evals(evals)
        path = self.fx.path("summary.json")
        rc, out, err = self.run_cases("deliver", "--summary-out", path, *args)
        self.assertEqual(rc, 0, out + err)
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)["skills"]["deliver"], out

    def test_it_passes_the_shape_check(self):
        rc, out = self.fx.check([scenario("plan-a"), numberless("walk"), script_case()])
        self.assertEqual(rc, 0, out)

    def test_it_is_selected_and_recorded_by_name(self):
        entry, out = self.summary([script_case(), numberless("walk"), numberless("resume")],
                                  "--scenario", "walk")
        self.assertEqual(out, "PASS walk\nscript cases: 1 of 1 passed\n")
        self.assertEqual(entry["cases"], [{"name": "walk", "verdict": "pass"}])

    def test_every_line_prints_the_name_alone(self):
        self.fx.evals([numberless("walk"),
                       numberless("stray", run="scripts/release-eval-check.sh"),
                       scenario("described"), {"name": "ungraded"}])
        rc, out, err = self.run_cases("--all", "--jobs", "2")
        self.assertEqual(rc, 1, out + err)
        lines = out.splitlines()
        self.assertIn("PASS walk", lines)
        self.assertTrue([ln for ln in lines if ln.startswith("FAIL stray: refused: ")], out)
        self.assertIn("DESCRIBED described", lines)
        self.assertIn("REFUSED ungraded: graded cases don't run", lines)
        self.assertRegex(err, r"(?m)^script-cases: took deliver walk: [0-9.]+ s$")
        rc, out, err = self.run_cases("--for", "deliver", "--list")
        self.assertEqual((rc, out), (0, "deliver walk\ndeliver stray\n"), err)

    def test_start_and_end_lines_print_the_name_alone(self):
        self.fx.evals([numberless("walk")])
        # --times-fd wants a descriptor of its own, so a shell opens one.
        proc = subprocess.run(["/bin/sh", "-c", 'exec "$0" "$1" --for deliver --times-fd 3 3>&2',
                               sys.executable, self.fx.path("scripts/lib/script-cases.py")],
                              capture_output=True, text=True, env=env())
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("script case started: deliver walk\n", proc.stdout)
        ended = r"(?m)^script case ended: deliver walk: pass, [0-9.]+ s$"
        self.assertRegex(proc.stdout, ended)
        self.assertRegex(proc.stderr, ended)

    def test_a_numbered_scenario_keeps_its_line_and_fingerprint(self):
        entry, out = self.summary([script_case()])
        self.assertIn("PASS 34 handoff-execute-contract\n", out)
        self.assertEqual(entry["cases"],
                         [{"id": 34, "name": "handoff-execute-contract", "verdict": "pass"}])
        # The value stored for this scenario before numbers became optional.
        self.assertEqual(entry["scenario_set"], "sha256:58b000b396f90060601bd7c36f7c41ef5382688c46892223eb9a5f0a7d2568c1")

    def test_a_numberless_scenario_is_fingerprinted_by_name(self):
        def stored(*evals):
            return self.summary(list(evals))[0]["scenario_set"]
        self.assertNotEqual(stored(numberless("walk")), stored(numberless("stroll")))

    def test_a_name_is_never_fingerprinted_as_a_number(self):
        def stored(entry):
            return self.summary([entry])[0]["scenario_set"]
        self.assertNotEqual(stored(numberless("35")), stored(script_case("35", id=35)))
        self.assertNotEqual(stored(numberless("35")), stored(script_case("35", id="35")))


class TwoBranchesTest(unittest.TestCase):
    """Two branches that each add a scenario by name, at different places in the
    file, merge in either order with nothing to renumber."""

    ORDERS = (("near-top", "near-end"), ("near-end", "near-top"))

    def git(self, *args):
        git(self.fx.root, "-c", "user.name=test", "-c", "user.email=test@example.invalid",
            "-c", "commit.gpgsign=false", *args)

    def commit(self, evals):
        write(self.fx.path("skills/deliver/evals/evals.json"),
              json.dumps({"evals": evals}, indent=2) + "\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "scenarios")

    def merge(self, near_top, near_end, order):
        """Merge two branches that each add one entry; return the merged names."""
        self.fx = Fixture()
        self.addCleanup(self.fx.close)
        base = [scenario("plan-a", id=1), scenario("plan-b", id=2),
                scenario("plan-c", id=3), script_case()]
        self.commit(base)
        self.git("branch", "start")
        for branch, evals in (("near-top", base[:1] + [near_top] + base[1:]),
                              ("near-end", base[:3] + [near_end] + base[3:])):
            self.git("checkout", "-q", "-b", branch, "start")
            self.commit(evals)
        self.git("checkout", "-q", "-b", "merged", "start")
        for branch in order:
            self.git("merge", "-q", "--no-ff", "--no-edit", branch)
        with open(self.fx.path("skills/deliver/evals/evals.json"), encoding="utf-8") as fh:
            return [entry["name"] for entry in json.load(fh)["evals"]]

    def test_two_names_merge_in_either_order(self):
        for order in self.ORDERS:
            with self.subTest(order=order):
                names = self.merge(scenario("resume"), numberless("walk"), order)
                self.assertEqual(names, ["plan-a", "resume", "plan-b", "plan-c", "walk",
                                         "handoff-execute-contract"])
                rc, out = self.fx.check()
                self.assertEqual(rc, 0, out)

    def test_the_same_number_merges_and_is_refused(self):
        self.merge(scenario("resume", id=35), script_case("walk", id=35), self.ORDERS[0])
        rc, out = self.fx.check()
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'walk' (#5): repeated id 35, also on eval 'resume' (#2)", out)


class ScriptCaseTest(unittest.TestCase):
    """A `grader: script` case needs name, run and handoff, and no prompt or criteria."""

    def setUp(self):
        self.fx = Fixture()

    def tearDown(self):
        self.fx.close()

    def check(self, evals):
        return self.fx.check(evals)

    def test_script_case_without_prompt_or_expectations_passes(self):
        rc, out = self.check([scenario("plan-a"), script_case()])
        self.assertEqual(rc, 0, out)
        self.assertIn("shape ok", out)

    def test_script_case_needs_run_handoff_and_name(self):
        for key in ("run", "handoff", "name"):
            for bad in (None, "", "  "):
                with self.subTest(key=key, bad=bad):
                    entry = script_case()
                    if bad is None:
                        del entry[key]
                    else:
                        entry[key] = bad
                    rc, out = self.check([entry])
                    self.assertEqual(rc, 1, out)
                    if key == "name":
                        self.assertIn("missing or empty `name`", out)
                    else:
                        self.assertIn("a `grader: script` case needs a non-empty `%s`" % key, out)

    def test_script_case_carrying_prompt_or_expectations_fails(self):
        for key, value in (("prompt", "do it"), ("expectations", ["it works"])):
            with self.subTest(key=key):
                rc, out = self.check([script_case(**{key: value})])
                self.assertEqual(rc, 1, out)
                self.assertIn("eval 'handoff-execute-contract' (#1): a `grader: script` case "
                              "runs a command, so it carries no `%s`" % key, out)

    def test_graded_case_still_needs_prompt_and_expectations(self):
        no_prompt = scenario("plan-a")
        del no_prompt["prompt"]
        no_criteria = scenario("plan-b")
        del no_criteria["expectations"]
        rc, out = self.check([script_case(), no_prompt, no_criteria])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'plan-a' (#2): missing or empty `prompt`", out)
        self.assertIn("eval 'plan-b' (#3): needs a non-empty `expectations` or `assertions` list",
                      out)

    def test_unknown_grader_keeps_graded_rules(self):
        entry = script_case(grader="scripted")
        rc, out = self.check([entry])
        self.assertEqual(rc, 1, out)
        self.assertIn("missing or empty `prompt`", out)
        self.assertIn("eval 'handoff-execute-contract' (#1): `grader` is \"scripted\"; "
                      "it is \"script\" or \"description\"", out)

    def test_handoff_and_run_disagree(self):
        rc, out = self.check([script_case(handoff="scope")])
        self.assertEqual(rc, 1, out)
        self.assertIn("its `handoff` is `scope`, but its `run` checks the hand-off to `execute`",
                      out)

    def test_run_from_another_skill(self):
        os.makedirs(self.fx.path("skills/work-on"))
        rc, out = self.check([script_case(handoff="work-on",
                                          run="scripts/check-handoff.sh execute work-on")])
        self.assertEqual(rc, 1, out)
        self.assertIn("its `run` checks the hand-off from `execute`, a skill other than "
                      "`deliver`, whose file holds the case", out)


class GraderTest(ShapeCase):
    """Every case declares its grader: "script" or "description"."""

    def test_missing_grader_is_refused_naming_the_case(self):
        entry = scenario("plan-a")
        del entry["grader"]
        rc, out = self.check([scenario("plan-b"), entry])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'plan-a' (#2): no `grader`", out)
        self.assertNotIn("plan-b", out)

    def test_unknown_grader_is_refused_naming_the_case(self):
        for bad in ("model", "Description", "", 1, None, True):
            with self.subTest(bad=bad):
                rc, out = self.check([scenario("plan-a", grader=bad)])
                self.assertEqual(rc, 1, out)
                self.assertIn("eval 'plan-a' (#1): `grader` is %s; it is \"script\" or "
                              "\"description\"" % json.dumps(bad), out)

    def test_description_is_accepted(self):
        rc, out = self.check([scenario("plan-a")])
        self.assertEqual(rc, 0, out)
        self.assertIn("shape ok", out)

    def test_description_keeps_the_prose_rules(self):
        entry = scenario("plan-a")
        del entry["prompt"]
        rc, out = self.check([entry])
        self.assertEqual(rc, 1, out)
        self.assertIn("eval 'plan-a' (#1): missing or empty `prompt`", out)
        self.assertNotIn("grader", out)

    def test_script_is_accepted(self):
        fx = Fixture()
        self.addCleanup(fx.close)
        rc, out = fx.check([scenario("plan-a", id=1), script_case()])
        self.assertEqual(rc, 0, out)
        self.assertIn("shape ok", out)


class ContainmentTest(unittest.TestCase):
    """The shape check refuses every `run` the runner refuses, with the same rule."""

    @classmethod
    def setUpClass(cls):
        cls.fx = Fixture()
        fx = cls.fx
        write(fx.path("scripts/cases/untracked.sh"), "#!/bin/sh\nexit 0\n", 0o755)
        os.makedirs(fx.path("scripts/cases"), exist_ok=True)
        os.symlink("../check-handoff.sh", fx.path("scripts/cases/link.sh"))
        git(fx.root, "add", "scripts/cases/link.sh")

    @classmethod
    def tearDownClass(cls):
        cls.fx.close()

    def test_each_break_is_refused_by_both_with_one_rule(self):
        runs = [
            "scripts/release-eval-check.sh deliver execute",
            "scripts/cases/untracked.sh",
            "scripts/cases/link.sh deliver execute",
            "scripts/check-handoff.sh .. execute",
            "scripts/check-handoff.sh --all execute",
            "scripts/check-handoff.sh deliver;id execute",
            "scripts/check-handoff.sh deliver nosuchskill",
            "scripts/check-handoff.sh deliver",
            "scripts/check-handoff.sh deliver execute contract contract",
            "scripts/check-handoff.sh deliver execute nosuchpart",
            "scripts/check-handoff.sh deliver execute b_test.sh",
            "scripts/check-handoff.sh deliver execute b_test.sh.3-of-2",
        ]
        for run in runs:
            with self.subTest(run=run):
                words = run.split(" ")
                handoff = words[2] if words[0] == "scripts/check-handoff.sh" and len(words) > 2 \
                    else "execute"
                rc, out = self.fx.check([script_case(handoff=handoff, run=run)])
                self.assertEqual(rc, 1, out)
                rrc, rout = self.fx.runner()
                self.assertEqual(rrc, 1, rout)
                m = re.search(r"^FAIL 34 handoff-execute-contract: refused: (.*)$", rout, re.M)
                self.assertIsNotNone(m, rout)
                rule = m.group(1)
                self.assertIn("handoff-execute-contract' (#1): %s" % rule, out)

    def test_a_wrong_key_or_mark_is_refused_by_both(self):
        for more in ({"allone": True}, {"Alone": True}, {"alone": "true"}, {"alone": 1}, {"alone": None},
                     {"timeout": 0}, {"timeout": "60"}, {"timeout": 301}, {"timeout": 600},
                     {"timeout": 600, "alone": False}, {"timeout": 601, "alone": True}):
            with self.subTest(more=more):
                rc, out = self.fx.check([script_case(**more)])
                self.assertEqual(rc, 1, out)
                rrc, rout = self.fx.runner()
                self.assertEqual(rrc, 1, rout)
                m = re.search(r"^FAIL 34 handoff-execute-contract: refused: (.*)$", rout, re.M)
                self.assertIsNotNone(m, rout)
                self.assertIn("handoff-execute-contract' (#1): %s" % m.group(1), out)

    def test_a_contained_run_passes_both(self):
        for more in {}, {"alone": True}, {"alone": False}, {"timeout": 5}, {"timeout": 300}, \
                {"timeout": 600, "alone": True}:
            with self.subTest(more=more):
                rc, out = self.fx.check([script_case(**more)])
                self.assertEqual(rc, 0, out)
                rrc, rout = self.fx.runner()
                self.assertEqual(rrc, 0, rout)


class HandoffPartsTest(unittest.TestCase):
    """A hand-off split over cases by part has a case for every part."""

    PARTS = ("contract", "a_test.sh", "b_test.sh.1-of-2", "b_test.sh.2-of-2")

    def setUp(self):
        self.fx = Fixture()
        self.addCleanup(self.fx.close)

    def check(self, *parts):
        return self.fx.check([
            script_case("case-%d" % i, id=i,
                        run=" ".join(["scripts/check-handoff.sh deliver execute", part]).strip())
            for i, part in enumerate(parts)])

    def test_a_case_per_part_passes(self):
        rc, out = self.check(*self.PARTS)
        self.assertEqual(rc, 0, out)

    def test_each_missing_part_is_named(self):
        for part in self.PARTS:
            with self.subTest(part=part):
                rc, out = self.check(*[p for p in self.PARTS if p != part])
                self.assertEqual(rc, 1, out)
                self.assertIn("none runs its part `%s`; add a case whose `run` is "
                              "`scripts/check-handoff.sh deliver execute %s`" % (part, part), out)
                self.assertEqual(out.count("none runs its part"), 1, out)

    def test_a_case_with_no_part_runs_them_all(self):
        rc, out = self.check("", "a_test.sh")
        self.assertEqual(rc, 0, out)

    def test_a_table_the_parts_cant_be_read_from_is_refused(self):
        row = "deliver\texecute\tskills/deliver/scripts/%s\n"
        for table, rule in (
                (row % "a_test.sh\tB_SECTION", "is not from, to, suite and an optional"),
                (row % "a_test.sh\tB_SECTION/0", "is not from, to, suite and an optional"),
                (row % "a_test.sh" + row % "x/a_test.sh", "two suites of one file name"),
                ("# none\n", "from deliver to execute no suite")):
            with self.subTest(table=table):
                write(self.fx.path("scripts/check-handoff.routes.tsv"), table)
                rc, out = self.check("contract")
                self.assertEqual(rc, 1, out)
                self.assertIn(rule, out)


class CasePartsTest(unittest.TestCase):
    """Each part a script under scripts/cases/ accepts is run by exactly one case."""

    NONE = '[ "$#" -eq 0 ] || { echo "usage: x.sh"; exit 2; }\n'
    ONE = '[ "$#" -eq 1 ] && [ "$1" = a ] || { echo "usage: x.sh a"; exit 2; }\n'
    CASE = ('case "$1" in\n    # the parts\n    a|b) ;;\n\n    c-d) exec bash c_test.sh ;;\n'
            '    *) echo "usage: x.sh <a|b|c-d>"; exit 2 ;;\nesac\n')

    def setUp(self):
        self.fx = Fixture()
        self.addCleanup(self.fx.close)

    def check(self, body, *runs, skill="deliver", name="x.sh"):
        """The verdict on one script with this body and a case per run."""
        write(self.fx.path("scripts/cases/" + name), "#!/usr/bin/env bash\n" + body, 0o755)
        write(self.fx.path("skills/%s/evals/evals.json" % skill), json.dumps({"evals": [
            script_case("case-%d" % i, id=i, run=("scripts/cases/x.sh " + run).strip())
            for i, run in enumerate(runs)]}))
        return case_parts(self.fx.root)

    USAGE = 'usage() { echo "usage: x.sh <a|b|c-d>"; exit 2; }\n'
    USAGE_CASE = CASE.replace('echo "usage: x.sh <a|b|c-d>"; exit 2', "usage")

    def test_a_script_that_takes_no_part_passes(self):
        # Beside one that takes a part, since a tree with none is refused.
        write(self.fx.path("scripts/cases/none.sh"),
              "#!/usr/bin/env bash\n# not $1\n" + self.NONE + 'ok() { echo "$1"; }\n', 0o755)
        rc, out = self.check(self.ONE, "a")
        self.assertEqual(rc, 0, out)
        self.assertIn("1 parts", out)

    def test_an_argument_read_above_the_parts_line_fails(self):
        for read in ('[ "${1:-}" = lint ] && exec bash lint.sh', 'if [ "$1" = lint ]; then exit 0; fi',
                     "PART=$1", 'set -- "$@"', 'main "$*"', "shift", "for part; do", "set -- lint",
                     '[ "${!#}" = lint ] && exit 0', 'n=1; PART=${!n}', "select part; do",
                     "  case $1 in lint) exit 0 ;; esac"):
            for body, parts in ((self.NONE, ()), (self.ONE, ("a",)), (self.CASE, ("a", "b", "c-d"))):
                with self.subTest(read=read, body=body):
                    rc, out = self.check(read + "\n" + body, *parts)
                    self.assertEqual(rc, 1, out)
                    self.assertIn("scripts/cases/x.sh: can't tell which parts it takes: %r reads an "
                                  "argument above" % read.strip(), out)

    def test_an_argument_counted_above_or_read_below_passes(self):
        body = '[ "$#" -eq 1 ] || { echo "usage: x.sh"; exit 2; }\n# $1 is the part\n' + self.CASE
        rc, out = self.check(body + 'PART=$1\nok() { echo "$2"; }\n', "a", "b", "c-d")
        self.assertEqual(rc, 0, out)

    def test_a_case_per_part_passes(self):
        for body, parts in ((self.CASE, ("a", "b", "c-d")), (self.ONE, ("a",)),
                            (self.CASE.replace('"$1"', '"${1:-}"'), ("a", "b", "c-d")),
                            (self.USAGE + self.USAGE_CASE, ("a", "b", "c-d"))):
            with self.subTest(body=body):
                rc, out = self.check(body, *parts)
                self.assertEqual(rc, 0, out)
                self.assertIn("%d parts" % len(parts), out)

    def test_a_part_named_nowhere_fails(self):
        for body, parts in ((self.CASE, ("a", "b", "c-d")), (self.ONE, ("a",))):
            for part in parts:
                with self.subTest(body=body, part=part):
                    rc, out = self.check(body, *[p for p in parts if p != part])
                    self.assertEqual(rc, 1, out)
                    self.assertEqual(out.strip(), "scripts/cases/x.sh: no case runs its part `%s`; "
                                     "add a `grader: script` case whose `run` is "
                                     "`scripts/cases/x.sh %s`" % (part, part))

    def test_a_part_named_twice_fails_naming_the_cases(self):
        rc, out = self.check(self.CASE, "a", "b", "c-d", "b")
        self.assertEqual(rc, 1, out)
        self.assertEqual(out.strip(), "scripts/cases/x.sh: 2 cases run its part `b`, not one: "
                         "skills/deliver/evals/evals.json: eval 'case-1' (#2); "
                         "skills/deliver/evals/evals.json: eval 'case-3' (#4)")

    def test_cases_are_counted_over_every_skill(self):
        self.check(self.CASE, "a", "b")
        rc, out = self.check(self.CASE, "c-d", skill="execute")
        self.assertEqual(rc, 0, out)
        rc, out = self.check(self.CASE, "c-d", "a", skill="execute")
        self.assertEqual(rc, 1, out)
        self.assertIn("2 cases run its part `a`", out)

    def test_only_a_script_case_counts(self):
        self.check(self.ONE)
        self.fx.evals([scenario("prose", run="scripts/cases/x.sh a")])
        rc, out = case_parts(self.fx.root)
        self.assertEqual(rc, 1, out)
        self.assertIn("no case runs its part `a`", out)

    def test_a_script_whose_parts_cant_be_read_fails(self):
        refusal = '    *) echo "usage: x.sh <a|b|c-d>"; exit 2 ;;\n'
        for name, body in (
                ("no form", 'exec bash "$1_test.sh"\n'),
                ("a no-part line that refuses nothing", '[ "$#" -eq 0 ] || PART=$1\n'),
                ("two forms", self.NONE + self.CASE),
                ("an indented case", self.CASE.replace("case", "  case", 1)),
                ("another spelling of $1", self.CASE.replace('"$1"', '"${1:?}"')),
                ("a many-line arm", self.CASE.replace("a|b) ;;", "a|b)\n        true\n        ;;")),
                ("two arms on a line", self.CASE.replace("a|b) ;;", "a) ;; b) ;;")),
                ("a glob arm", self.CASE.replace("a|b)", "a*)")),
                ("no refusal", self.CASE.replace(refusal, "")),
                ("a last arm that accepts", self.CASE.replace("; exit 2 ;;", " ;;")),
                ("a last arm that exits 0", self.CASE.replace("exit 2", "exit 0")),
                ("a last arm that runs a part",
                 self.CASE.replace("*) echo", '*) [ "$1" = e ] && exec bash e.sh; echo')),
                ("a no-part line that runs a part",
                 '[ "$#" -eq 0 ] || { exec bash "$1_test.sh"; exit 1; }\n'),
                ("a message that runs a command", self.NONE.replace("x.sh", "$(bash $1.sh)")),
                ("a usage that isn't there", self.USAGE_CASE),
                ("a usage that returns", 'usage() { echo "usage: x.sh"; }\n' + self.USAGE_CASE),
                ("a usage that exits 0", self.USAGE.replace("exit 2", "exit 0") + self.USAGE_CASE)):
            with self.subTest(form=name):
                rc, out = self.check(body, "a", "b", "c-d")
                self.assertEqual(rc, 1, out)
                self.assertIn("scripts/cases/x.sh: can't tell which parts it takes: ", out)

    def test_a_script_in_a_folder_is_checked(self):
        rc, out = self.check(self.ONE, name="sub/y.sh")
        self.assertEqual(rc, 1, out)
        self.assertIn("scripts/cases/sub/y.sh: no case runs its part `a`", out)

    def test_a_tree_with_no_part_is_refused(self):
        rc, out = self.check(self.NONE, "")
        self.assertEqual(rc, 1, out)
        self.assertIn("nothing was checked", out)

    def test_cases_that_cant_be_read_fail(self):
        self.check(self.ONE, "a")
        write(self.fx.path("skills/execute/evals/evals.json"), "{")
        rc, out = case_parts(self.fx.root)
        self.assertEqual(rc, 1, out)
        self.assertIn("skills/execute/evals/evals.json: its cases can't be read", out)


class OneLimitTest(unittest.TestCase):
    """The suites on coordinate's hand-off to /deliver don't share a case's limit."""

    def test_no_case_runs_every_suite_of_the_edge(self):
        with open(os.path.join(ROOT, "skills", "coordinate", "evals", "evals.json"),
                  encoding="utf-8") as fh:
            runs = [c.get("run") for c in json.load(fh)["evals"] if c.get("handoff") == "deliver"]
        self.assertNotIn("scripts/check-handoff.sh coordinate deliver", runs,
                         "one case runs all the suites of the hand-off to /deliver, so they "
                         "share one 300 s limit")


DIRECTIVE_BODY = "\n## work\n\nRun `/shirabe:review --koto-leg={{REQ}}:review`.\n"
SOURCES = {
    "gate": ("---\nname: demo\ninitial_state: work\nstates:\n  work:\n    gates:\n"
             "      review_leg:\n        type: request-leg\n        request: \"{{REQ}}\"\n"
             "        leg: review\n    transitions:\n      - target: done\n"
             "  done:\n    terminal: true\n---\n\n## work\n\nWait.\n",
             ["request-leg gate review_leg in state work"]),
    "directive": ("---\nname: demo\ninitial_state: work\nstates:\n  work:\n"
                  "    transitions:\n      - target: done\n  done:\n    terminal: true\n---\n"
                  + DIRECTIVE_BODY,
                  ["--koto-leg=<req>:review in the directive of state work"]),
    "default_template": ("---\nname: demo\ninitial_state: work\nstates:\n  work:\n"
                         "    materialize_children:\n      from_field: tasks\n"
                         "      default_template: ../../review/koto-templates/review.md\n"
                         "  done:\n    terminal: true\n---\n\n## work\n\nSpawn.\n",
                         ["`default_template: ../../review/koto-templates/review.md` "
                          "reference in state work"]),
}
REVIEW_CASE = {"name": "handoff-review", "grader": "script", "handoff": "review",
               "run": "scripts/check-handoff.sh demo review"}


class DerivationTest(unittest.TestCase):
    """Targets come from the templates, one source at a time."""

    def setUp(self):
        self.fx = Fixture(skill="demo", others=("review",))

    def tearDown(self):
        self.fx.close()

    def test_each_source_needs_a_case(self):
        for kind, (text, needles) in sorted(SOURCES.items()):
            with self.subTest(source=kind):
                self.fx.template("demo.md", text)
                rc, out = self.fx.check([scenario("plan-a")])
                self.assertEqual(rc, 1, out)
                self.assertIn("hand-off target `review`", out)
                self.assertIn("skills/demo/koto-templates/demo.md", out)
                for needle in needles:
                    self.assertIn(needle, out)
                rc, out = self.fx.check([scenario("plan-a"), REVIEW_CASE])
                self.assertEqual(rc, 0, out)
                self.assertIn("hand-off targets: review", out)
                os.remove(self.fx.path("skills/demo/koto-templates/demo.md"))

    def test_a_mermaid_file_derives_nothing(self):
        for kind, (text, _) in sorted(SOURCES.items()):
            with self.subTest(source=kind):
                self.fx.template("demo.mermaid.md", text)
                rc, out = self.fx.check([scenario("plan-a")])
                self.assertEqual(rc, 0, out)
                self.assertIn("hand-off targets: none", out)

    def test_a_templated_directive_leg_needs_a_declaration(self):
        self.fx.template("demo.md", SOURCES["directive"][0].replace(":review`", ":{{LEG}}`"))
        rc, out = self.fx.check([scenario("plan-a")])
        self.assertEqual(rc, 1, out)
        self.assertIn("is a templated leg (`{{LEG}}`) with no declared target", out)
        self.assertIn("directive of state work of skills/demo/koto-templates/demo.md", out)
        # A declared target must answer a leg.
        write(self.fx.path("skills/review/SKILL.md"), "# review\n")
        rc, out = self.fx.check([scenario("plan-a"), REVIEW_CASE])
        self.assertEqual(rc, 1, out)
        self.assertIn("declares `review` for the templated leg, but skills/review/SKILL.md "
                      "doesn't declare --koto-leg", out)
        write(self.fx.path("skills/review/SKILL.md"), "# review\n\nTakes --koto-leg.\n")
        rc, out = self.fx.check([scenario("plan-a"), REVIEW_CASE])
        self.assertEqual(rc, 0, out)
        self.assertIn("hand-off targets: review (declared for the templated leg)", out)

    def test_a_templated_gate_leg_needs_a_declaration(self):
        self.fx.template("demo.md", SOURCES["gate"][0].replace("leg: review", 'leg: "{{LEG}}"'))
        rc, out = self.fx.check([scenario("plan-a")])
        self.assertEqual(rc, 1, out)
        self.assertIn("The request-leg gate review_leg in state work of "
                      "skills/demo/koto-templates/demo.md is a templated leg (`{{LEG}}`) "
                      "with no declared target", out)


class RealTreeTest(unittest.TestCase):
    """The real tree, and copies of it in a temporary repository."""

    @classmethod
    def setUpClass(cls):
        cls.copy = os.path.join(_TMP.name, "tree")
        os.mkdir(cls.copy)
        files = subprocess.run(["git", "-C", ROOT, "ls-files", "-co", "--exclude-standard", "-z"],
                               check=True, capture_output=True).stdout
        pack = subprocess.Popen(["tar", "-cf", "-", "--null", "-T", "-"], cwd=ROOT,
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        unpack = subprocess.Popen(["tar", "-xf", "-", "-C", cls.copy], stdin=pack.stdout)
        pack.stdout.close()
        pack.stdin.write(files)
        pack.stdin.close()
        if pack.wait() != 0 or unpack.wait() != 0:
            raise RuntimeError("could not copy the tree")
        git(cls.copy, "init", "-q")
        git(cls.copy, "add", "-A")
        cls.saved = {}

    def tearDown(self):
        for path, text in self.saved.items():
            write(path, text)
        self.saved.clear()

    def edit(self, rel, change):
        path = os.path.join(self.copy, rel)
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
        self.saved.setdefault(path, text)
        new = change(text)
        self.assertNotEqual(new, text, "the mutation of %s changed nothing" % rel)
        write(path, new)

    def edit_evals(self, skill, change):
        def apply(text):
            data = json.loads(text)
            data["evals"] = change(data["evals"])
            return json.dumps(data, indent=2) + "\n"
        self.edit("skills/%s/evals/evals.json" % skill, apply)

    def check_copy(self, skill, koto=False):
        return shape(os.path.join(self.copy, "skills", skill, "evals", "evals.json"),
                     os.path.join(self.copy, "skills", skill, "SKILL.md"), koto)

    def test_every_skill_passes_and_lists_its_targets(self):
        want = {"deliver": "execute, scope", "execute": "work-on",
                "coordinate": "coordinate, deliver, execute, scope, work-on (declared for the templated leg)"}
        seen = 0
        for skill in sorted(os.listdir(os.path.join(ROOT, "skills"))):
            evals = os.path.join(ROOT, "skills", skill, "evals", "evals.json")
            if not os.path.isfile(evals):
                continue
            seen += 1
            with self.subTest(skill=skill):
                rc, out = shape(evals, os.path.join(ROOT, "skills", skill, "SKILL.md"))
                self.assertEqual(rc, 0, out)
                self.assertIn("shape ok; hand-off targets: %s\n" % want.get(skill, "none"), out)
        self.assertGreater(seen, 3)

    def test_every_case_part_is_run_by_exactly_one_case(self):
        rc, out = case_parts()
        self.assertEqual(rc, 0, out)

    def test_a_case_pointed_at_another_part_fails(self):
        # shirabe#3097: every case still passes, `fleet` runs twice and `walk` never.
        script = "scripts/cases/coordinate-roadmap-held.sh"

        def repoint(evals):
            for c in evals:
                if c.get("run") == script + " walk":
                    c["run"] = script + " fleet"
            return evals
        self.edit_evals("coordinate", repoint)
        rc, out = self.check_copy("coordinate")
        self.assertEqual(rc, 0, out)
        rc, out = case_parts(self.copy)
        self.assertEqual(rc, 1, out)
        self.assertIn(script + ": no case runs its part `walk`", out)
        self.assertIn(script + ": 2 cases run its part `fleet`, not one: ", out)
        self.assertEqual(len(out.splitlines()), 2, out)

    def test_a_new_part_with_no_case_fails(self):
        self.edit("scripts/cases/coordinate-roadmap-held.sh",
                  lambda t: t.replace("    *) usage ;;", "    fourth) exit 0 ;;\n    *) usage ;;"))
        rc, out = case_parts(self.copy)
        self.assertEqual(rc, 1, out)
        self.assertIn("coordinate-roadmap-held.sh: no case runs its part `fourth`", out)

    def test_verdicts_are_the_same_with_koto_on_path(self):
        if shutil.which("koto") is None:
            self.fail("koto is not on PATH, so the with-koto half can't run")
        self.assertIsNone(shutil.which("koto", path=NOKOTO_PATH))
        for skill in ("coordinate", "deliver", "execute", "scope"):
            with self.subTest(skill=skill):
                self.assertEqual(self.check_copy(skill), self.check_copy(skill, koto=True))
        self.edit_evals("deliver", lambda e: [c for c in e
                                             if c.get("name") != "handoff-scope-contract"])
        self.assertEqual(self.check_copy("deliver"), self.check_copy("deliver", koto=True))

    def test_deleting_a_case_names_its_target(self):
        for skill, name, needles in (
                ("deliver", "handoff-scope-contract",
                 ["`scope`", "skills/deliver/koto-templates/deliver.md",
                  "gate scope_leg in state scope_run"]),
                ("deliver", "handoff-execute-contract",
                 ["`execute`", "skills/deliver/koto-templates/deliver.md",
                  "gate exec_leg in state execute_run"]),
                ("execute", "handoff-work-on-contract",
                 ["`work-on`", "`default_template: ../../work-on/koto-templates/"
                  "work-on.md` reference in state spawn_and_await of "
                  "skills/execute/koto-templates/execute.md"])):
            with self.subTest(case=name):
                # Every case naming the same target goes, so the target is left
                # with none: a skill may keep more than one case per target.
                def drop(e, name=name):
                    target = next(c.get("handoff") for c in e if c.get("name") == name)
                    return [c for c in e if c.get("handoff") != target]
                self.edit_evals(skill, drop)
                rc, out = self.check_copy(skill)
                self.assertEqual(rc, 1, out)
                self.assertIn("has no `grader: script` case naming it in `handoff`", out)
                for needle in needles:
                    self.assertIn(needle, out)
                self.tearDown()

    def test_a_new_gate_needs_a_case(self):
        gate = ("      work_on_leg:\n        type: request-leg\n        request: \"{{REQ}}\"\n"
                "        leg: work-on\n")
        self.edit("skills/deliver/koto-templates/deliver.md",
                  lambda t: t.replace("    gates:\n      exec_leg:\n",
                                      "    gates:\n" + gate + "      exec_leg:\n", 1))
        rc, out = self.check_copy("deliver")
        self.assertEqual(rc, 1, out)
        self.assertIn("hand-off target `work-on` (from the request-leg gate work_on_leg in "
                      "state execute_run of skills/deliver/koto-templates/deliver.md)", out)
        self.edit_evals("deliver", lambda e: e + [{
            "name": "handoff-work-on-contract", "grader": "script",
            "handoff": "work-on", "run": "scripts/check-handoff.sh deliver work-on"}])
        rc, out = self.check_copy("deliver")
        self.assertEqual(rc, 0, out)
        self.assertIn("hand-off targets: execute, scope, work-on", out)

    def test_coordinate_without_its_cases_names_the_templated_leg(self):
        self.edit_evals("coordinate", lambda e: [c for c in e if c.get("grader") != "script"])
        rc, out = self.check_copy("coordinate")
        self.assertEqual(rc, 1, out)
        self.assertIn("The request-leg gate leg_result in state wait_leg of "
                      "skills/coordinate/koto-templates/coordinate.md is a templated leg "
                      "(`{{WAIT_LEG}}`) with no declared target", out)

    def test_a_declared_target_must_take_a_leg(self):
        self.edit_evals("coordinate", lambda e: e + [{
            "name": "handoff-plan-contract", "grader": "script",
            "handoff": "plan", "run": "scripts/check-handoff.sh coordinate plan"}])
        rc, out = self.check_copy("coordinate")
        self.assertEqual(rc, 1, out)
        self.assertIn("declares `plan` for the templated leg, but skills/plan/SKILL.md "
                      "doesn't declare --koto-leg", out)

    def test_handoff_and_run_agree_on_the_real_cases(self):
        def retarget(evals):
            for c in evals:
                if c.get("name") == "handoff-scope-contract":
                    c["handoff"] = "execute"
            return evals
        self.edit_evals("deliver", retarget)
        rc, out = self.check_copy("deliver")
        self.assertEqual(rc, 1, out)
        self.assertIn("its `handoff` is `execute`, but its `run` checks the hand-off to `scope`",
                      out)
        self.tearDown()
        self.edit_evals("deliver", lambda e: e + [{
            "name": "other-skill", "grader": "script", "handoff": "work-on",
            "run": "scripts/check-handoff.sh execute work-on"}])
        rc, out = self.check_copy("deliver")
        self.assertEqual(rc, 1, out)
        self.assertIn("its `run` checks the hand-off from `execute`, a skill other than "
                      "`deliver`", out)


if __name__ == "__main__":
    try:
        unittest.main()
    finally:
        _TMP.cleanup()
