#!/usr/bin/env python3
"""Prove retained input regressions reject real historical sources."""

import argparse
import os
from pathlib import Path
import platform
import re
import shlex
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build" / "correct-history"
CC = shlex.split(os.environ.get("CC", "cc"))


def command(args):
    print("$ " + shlex.join(map(str, args)), flush=True)
    result = subprocess.run(args, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    if result.returncode:
        print(result.stdout, end="")
        raise SystemExit(result.returncode)
    return result.stdout


def source_at(revision):
    present = subprocess.run(["git", "cat-file", "-e", f"{revision}^{{commit}}"],
                             cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if present.returncode:
        raise SystemExit(f"Missing historical commit {revision}; fetch full Git history (actions/checkout fetch-depth: 0)")
    directory = BUILD / revision
    directory.mkdir(parents=True, exist_ok=True)
    for name in ("gesture.h", "input_darwin.m"):
        content = command(["git", "show", f"{revision}:{name}"])
        (directory / name).write_text(content)
    return directory


def check(test, source, label, expected_failures=()):
    native = test.endswith(".m")
    binary = BUILD / label
    args = CC + ["-Wall", "-Wextra", "-Werror"]
    if native:
        args += ["-Wno-unused-parameter",
                 f'-DPUCK_INPUT_IMPLEMENTATION="{source / "input_darwin.m"}"']
    else:
        args += ["-std=c11", f'-DARENA_GESTURE_HEADER="{source / "gesture.h"}"']
    args += [str(ROOT / "tests" / test)]
    if native:
        args += ["-framework", "Cocoa", "-framework", "ApplicationServices",
                 "-framework", "Carbon"]
    command(args + ["-o", str(binary)])
    outputs = []
    selected_failures = expected_failures if native and expected_failures else (None,)
    for selected in selected_failures:
        environment = os.environ.copy()
        environment.pop("PUCK_TEST_CASE", None)
        invocation = [str(binary)]
        if selected:
            case = selected.removeprefix("FAIL ").split(": expected ", 1)[0]
            environment["PUCK_TEST_CASE"] = case
            invocation = ["env", f"PUCK_TEST_CASE={case}", str(binary)]
        printed_command = "$ " + shlex.join(invocation)
        print(printed_command, flush=True)
        result = subprocess.run([binary], cwd=ROOT, env=environment, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        outputs.append(printed_command + "\n" + result.stdout)
        (BUILD / f"{label}.log").write_text("\n".join(outputs))
        for line in result.stdout.splitlines():
            if line.startswith("FAIL") or "failures" in line:
                print(line)
        if expected_failures:
            if result.returncode != 1:
                raise SystemExit(f"FAIL {label}: expected behavior failure exit 1, got {result.returncode}")
            if selected and not re.search(r"\b1 checks, 1 failures\b", result.stdout):
                raise SystemExit(f"FAIL {label}: the named native case did not run exactly once")
            for failure in (selected,) if selected else expected_failures:
                if failure not in result.stdout:
                    raise SystemExit(f"FAIL {label}: missing historical counterexample: {failure}")
        elif result.returncode:
            raise SystemExit(f"FAIL {label}: current source exited {result.returncode}")
    if expected_failures:
        print(f"PASS {label}: rejected the historical source for every named counterexample")
    else:
        print(f"PASS {label}: current source passed the same behavior checks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--native", action="store_true",
                        help="also prove callback regressions on macOS; services are substituted")
    args = parser.parse_args()
    if args.native and platform.system() != "Darwin":
        print("BLOCKED native history proof requires macOS and its SDK; no native test ran")
        return 77
    BUILD.mkdir(parents=True, exist_ok=True)
    check("gesture_review_test.c", ROOT, "current-typing")
    before_typing = source_at("b5422f4119529dca47cb73e4005197290cb3a8b3")
    check("gesture_review_test.c", before_typing, "historical-typing", (
        "FAIL plain text repeats after releasing Command must start typing protection",
        "FAIL ordinary typing protection survives listener continuity recovery",
        "FAIL ordinary repeats remain typing after listener recovery",
    ))
    if not args.native:
        print("PASS portable history proof; native callback proof was not requested")
        return 0

    native_tests = ("input_focus_test.m", "arena_input_test.m")
    for index, test in enumerate(native_tests):
        check(test, ROOT, f"current-native-{index}")
    check("input_focus_test.m", source_at("ee9f19b9204a3f4efbfb15865f3e39ac7beb8e16"), "historical-launch-order", (
        "FAIL an older asynchronous launch cannot take focus after the newer target: expected *, got *!",
        "FAIL stopping the listener invalidates an outstanding activation: expected , got !",
    ))
    check("arena_input_test.m", before_typing, "historical-later-input", (
        "FAIL later Command Space focus is not stolen by an outstanding launch: expected sS, got sS!",
    ))
    before_finalizer = source_at("eefc1648e245ba5a0bd81909174478b6718c3275")
    check("arena_input_test.m", before_finalizer, "historical-bypass-input", (
        "FAIL ordinary input after last mapping removal supersedes deferred launch: expected xX, got xX!",
        "FAIL mouse input after last mapping removal supersedes deferred launch: expected m, got m!",
        "FAIL mouse input during Secure Input cancels an outstanding activation: expected m, got m!",
        "FAIL if Secure Input delivers a key, passing it cancels the outstanding request: expected xX, got xX!",
    ))
    print("PASS native history proof; callback services were substituted, with no physical keyboard or Tinycast acceptance")
    return 0


if __name__ == "__main__":
    sys.exit(main())
