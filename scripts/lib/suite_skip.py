"""suite_skip.py -- the Python twin of scripts/lib/suite-skip.sh.

A unittest suite whose tests all skip (a whole class behind
`@unittest.skipUnless(shutil.which("koto"), ...)` with koto absent, say)
ends with `OK (skipped=N)` and exit 0, which every launcher reads as a pass.
main() runs the suite the way unittest.main() does and, when at least one
test ran and every test that ran was skipped, prints one
`SUITE-SKIPPED: <reason>` line and exits SUITE_SKIP_CODE, so a launcher
reports the suite `self-skipped`. Any other run exits with unittest's own
code: 0 when it passed, 1 when a test failed or errored.

SUITE_SKIP_CODE must equal SUITE_SKIP_CODE in suite-skip.sh;
scripts/lib/suite-run_test.sh keeps the two equal.

Usage, in place of unittest.main():

    sys.path.append(<path to scripts/lib>)
    import suite_skip
    if __name__ == "__main__":
        suite_skip.main()
"""

import sys
import unittest

SUITE_SKIP_CODE = 87


def main(**kwargs):
    """Run unittest.main(**kwargs) and exit as the module docstring says."""
    kwargs["exit"] = False
    program = unittest.main(**kwargs)
    result = program.result
    ran = result.testsRun
    if ran > 0 and len(result.skipped) == ran and result.wasSuccessful():
        reasons = []
        for _, why in result.skipped:
            why = " ".join(str(why).split())
            if why and why not in reasons:
                reasons.append(why)
        reason = "; ".join(reasons) or "every test skipped"
        sys.stdout.flush()
        print("SUITE-SKIPPED: %s (all %d tests skipped)" % (reason, ran))
        sys.stdout.flush()
        sys.exit(SUITE_SKIP_CODE)
    # unittest.main's own code from Python 3.12 on: 5 when nothing ran.
    if ran == 0 and not result.skipped and sys.version_info >= (3, 12):
        sys.exit(5)
    sys.exit(0 if result.wasSuccessful() else 1)
