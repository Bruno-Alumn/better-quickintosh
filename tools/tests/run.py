#!/usr/bin/env python3
"""Run every test of tools/tests/test_*.py, spread over a few processes.

Each test has its own temporary home, so they do not depend on each other. Prints
"Ran N tests" and the output of what failed; exits 1 if a test failed or did not run.
"""
import os
import re
import subprocess
import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


def names(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from names(item)
        else:
            yield item.id()


def main():
    sys.path.insert(0, str(HERE))
    loader = unittest.TestLoader()
    tests = sorted(names(loader.discover(str(HERE), pattern="test_*.py")))
    if loader.errors:
        print("\n".join(loader.errors))
        return 1
    jobs = max(1, min(4, (os.cpu_count() or 2) // 2, len(tests)))
    # Dealt out like cards: slow tests of one kind sit next to each other in the list.
    running = [subprocess.Popen([sys.executable, "-m", "unittest", *tests[i::jobs]], cwd=HERE, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT) for i in range(jobs)]
    ran, failed = 0, False
    for process in running:
        out = process.communicate()[0]
        ran += sum(int(n) for n in re.findall(r"^Ran (\d+) tests?", out, re.M))
        if process.returncode:
            failed = True
            print(out)
    print(f"Ran {ran} tests")
    if ran != len(tests):
        print(f"{len(tests)} tests were found, but {ran} ran")
    return int(failed or ran != len(tests))


if __name__ == "__main__":
    sys.exit(main())
