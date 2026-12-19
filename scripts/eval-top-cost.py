#!/usr/bin/env python3
"""Measure the CPU cost of the local panel's streamed `top` child.

Runs `top` continuously for each candidate interval and reports CPU time as a
percentage of one core, alongside the cost per sample. `top` walks every
process on each sample, so cost scales with the sampling interval rather than
with `-n`; see TopProcessSource.defaultInterval.
"""

import argparse
import re
import subprocess
import time

TOP = "/usr/bin/top"
BASE_ARGUMENTS = ["-stats", "pid,command,cpu,mem"]


def process_cpu_seconds(pid):
    text = subprocess.check_output(["ps", "-o", "time=", "-p", str(pid)], text=True).strip()
    match = re.fullmatch(r"(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)", text)
    if not match:
        raise RuntimeError(f"unexpected ps time: {text!r}")
    days, hours, minutes, seconds = match.groups()
    return (
        int(days or 0) * 86400
        + int(hours or 0) * 3600
        + int(minutes) * 60
        + float(seconds)
    )


def measure(interval, count, extra, duration):
    arguments = [
        TOP, "-l", "0", "-s", str(interval),
        *BASE_ARGUMENTS, "-n", str(count), *extra,
    ]
    process = subprocess.Popen(
        arguments, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    )
    try:
        time.sleep(1.5)
        before = process_cpu_seconds(process.pid)
        started = time.monotonic()
        time.sleep(duration)
        ended = time.monotonic()
        after = process_cpu_seconds(process.pid)
    finally:
        process.terminate()
        process.wait()
    wall = ended - started
    cpu = after - before
    samples = wall / interval
    return cpu / wall * 100, cpu / samples * 1000


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--intervals", default="2,10,12,15,20",
        help="comma-separated sampling intervals in seconds (default: 2,10,12,15,20)",
    )
    parser.add_argument(
        "--count", type=int, default=9999,
        help="value for top's -n (default: 9999)",
    )
    parser.add_argument(
        "--extra", nargs=argparse.REMAINDER, default=[],
        help="extra top arguments, e.g. --extra -F",
    )
    parser.add_argument(
        "--duration", type=float, default=30.0,
        help="seconds to measure each candidate (default: 30)",
    )
    options = parser.parse_args()
    intervals = [int(value) for value in options.intervals.split(",")]
    print(f"{'interval':>8}  {'cost':>8}  {'per sample':>12}")
    for interval in intervals:
        duration = max(options.duration, interval * 4)
        cost, per_sample = measure(
            interval, options.count, options.extra, duration
        )
        print(f"{interval:>7}s  {cost:>7.2f}%  {per_sample:>9.1f}ms")


if __name__ == "__main__":
    main()
