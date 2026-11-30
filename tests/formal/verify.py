#!/usr/bin/env python3
"""Run the bounded gesture contract against gesture.h with CBMC 6.11.0."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
from mutations import MUTATIONS
from toolchain import resolve_cbmc


ROOT = Path(__file__).resolve().parents[2]
HARNESS = ROOT / "tests/formal/gesture_contract.c"
CASES = (
    "continuous", "fresh_hold_threshold", "released_layer", "ordinary_typing", "system_shortcuts",
    "orphan_releases", "recovery", "replay_policy", "arbitrary_inputs",
)
CHECKS = (
    "--bounds-check", "--pointer-check", "--signed-overflow-check",
    "--unsigned-overflow-check", "--div-by-zero-check",
)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cbmc", default=os.environ.get("CBMC"))
    parser.add_argument("--case", choices=CASES)
    parser.add_argument("--mutations", action="store_true", help="also break scratch copies of production C, then recheck the original")
    args = parser.parse_args()
    output = ROOT / "build/formal"
    output.mkdir(parents=True, exist_ok=True)
    (output / "summary.json").write_text('{"status":"RUNNING"}\n')
    cbmc = resolve_cbmc(args.cbmc, ROOT)
    version = subprocess.check_output([cbmc, "--version"], text=True).strip()
    if version.split()[0] != "6.11.0":
        raise RuntimeError(f"Expected CBMC 6.11.0; found {version}")

    source = ROOT / "gesture.h"
    source_text = source.read_text()
    source_digest = digest(source)
    cases = [args.case] if args.case else CASES
    checked_files = ("gesture.h", "tests/formal/gesture_contract.c", "tests/formal/verify.py",
                     "tests/formal/mutations.py", "tests/formal/toolchain.py")
    checked_hashes = {name: digest(ROOT / name) for name in checked_files}
    report = {
        "status": "RUNNING",
        "cbmc": version,
        "source_sha256": checked_hashes,
        "working_tree_dirty": bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT, text=True)),
        "source_commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
        "gesture_sha256": source_digest,
        "harness_sha256": digest(HARNESS),
        "bounds": {"holds": 3, "choices_per_hold": 3, "arbitrary_events": 8, "max_delay_ns": 2000000000, "unwind": 9},
        "runs": [],
    }
    behaviors = set()
    killed_behaviors = set()

    def run(case, label, header_dir=ROOT, coverage=False, expected=()):
        command = [cbmc, str(HARNESS), "-I", str(header_dir), "--function", case,
                   "--drop-unused-functions", "--unwind", "9", "--json-ui", *CHECKS]
        if coverage:
            command += ["-D", "VERIFY_REACHABILITY", "--cover", "cover"]
        else:
            command += ["--unwinding-assertions"]
        log = output / f"{label}.json"
        started = time.monotonic()
        with log.open("w") as stream:
            process = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT, timeout=300)
        duration = round(time.monotonic() - started, 3)
        try:
            records = json.loads(log.read_text())
        except (json.JSONDecodeError, UnicodeError) as error:
            raise RuntimeError(f"Invalid CBMC output; inspect {log}") from error
        properties = [p for record in records for p in record.get("result", [])]
        failures = [p for p in properties if p["status"] != "SUCCESS"]
        failed_descriptions = {p["description"] for p in failures}
        goals = [g for record in records for g in record.get("goals", [])
                 if g.get("sourceLocation", {}).get("function") == case]
        statuses = [record["cProverStatus"] for record in records if "cProverStatus" in record]
        if coverage:
            passed = process.returncode == 0 and bool(goals) and all(g["status"] == "satisfied" for g in goals)
            detail = f"{sum(g['status'] == 'satisfied' for g in goals)}/{len(goals)} reachability goals"
        elif expected:
            passed = process.returncode == 10 and set(expected).issubset(failed_descriptions)
            killed_behaviors.update(failed_descriptions)
            detail = f"expected counterexample found for {len(expected)} behavior checks"
        else:
            passed = process.returncode == 0 and statuses == ["success"] and bool(properties) and not failures
            behaviors.update(p["description"] for p in properties
                             if ".assertion." in p["property"] and
                             p.get("sourceLocation", {}).get("function") == case)
            detail = f"{len(properties)} properties, including memory and arithmetic checks"
        report["runs"].append({
            "label": label, "case": case, "passed": passed, "exit_code": process.returncode,
            "seconds": duration, "command": command, "log": str(log.relative_to(ROOT)),
            "expected_failures": list(expected), "failures": sorted(failed_descriptions),
            "goals": [{"goal": g["goal"], "description": g["description"], "status": g["status"]} for g in goals],
        })
        (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
        print(f"{'PASS' if passed else 'FAIL'} {label}: {detail} ({duration:.2f}s)", flush=True)
        if not passed:
            for failure in sorted(failed_descriptions):
                print(f"  {failure}", flush=True)
            raise RuntimeError(f"Check failed; inspect {log}")

    for case in cases:
        run(case, f"{case}.proof")
        run(case, f"{case}.reachability", coverage=True)

    if args.mutations:
        for name, case, before, after, expected in MUTATIONS:
            if case not in cases:
                continue
            if source_text.count(before) != 1:
                raise RuntimeError(f"Mutation {name} needs one exact source anchor; review it against gesture.h")
            with tempfile.TemporaryDirectory(prefix=f"{name}-", dir=output) as scratch:
                header = Path(scratch) / "gesture.h"
                header.write_text(source_text.replace(before, after, 1))
                run(case, f"mutation.{name}", header.parent, expected=expected)
        if digest(source) != source_digest:
            raise RuntimeError("gesture.h changed during verification; rerun on a stable source")
        for case in cases:
            run(case, f"{case}.restored")
        missing = behaviors - killed_behaviors
        report["mutation_behavior_coverage"] = {
            "killed": sorted(behaviors & killed_behaviors), "missing": sorted(missing),
        }
        (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
        if missing:
            raise RuntimeError("Add a mutation witness for these behavior checks: " + "; ".join(sorted(missing)))
        print(f"PASS mutation witnesses: {len(behaviors)}/{len(behaviors)} behavior assertions failed on a production mutation", flush=True)
    if digest(source) != source_digest:
        raise RuntimeError("gesture.h changed during verification; rerun on a stable source")
    if any(digest(ROOT / name) != checksum for name, checksum in checked_hashes.items()):
        raise RuntimeError("Verification sources changed during the run; rerun on stable source")
    report["status"] = "PASSED"
    report["complete_suite"] = not args.case and args.mutations
    (output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    print("Scope: bounded production gesture C only; no native delivery, foreground, or physical keyboard claim.", flush=True)
    print("Evidence: build/formal/summary.json", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError) as error:
        summary = ROOT / "build/formal/summary.json"
        if summary.exists():
            report = json.loads(summary.read_text())
            report.update(status="FAILED", complete_suite=False, error=str(error))
            summary.write_text(json.dumps(report, indent=2) + "\n")
        print(f"FAIL: {error}", file=sys.stderr)
        sys.exit(1)
