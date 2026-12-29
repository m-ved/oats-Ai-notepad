#!/usr/bin/env python3
"""Runs the written echo cases in Tests/EchoCases.json through the current and earlier filter."""
import json
from collections import Counter

import echo

PLAYED = ["The backup job stops when the disk is nearly full.", "Please send the summary to the whole team tonight.",
          "Search was slow because the list was drawn three times."]


def meeting(case):
    lines = []
    for i, text in enumerate(PLAYED):
        lines += [{"mic": False, "start": i * 6, "end": i * 6 + 4, "text": text},
                  {"mic": True, "start": i * 6 + 0.1, "end": i * 6 + 4.1, "text": text}]
    size = max(0.5, 0.32 * len(case["app"].split()))
    length = case.get("length") or size * len(case["mic"]) / len(case["app"])
    start = 30 + case.get("offset", 0.1)
    return lines + [{"mic": False, "start": 30, "end": 30 + size, "text": case["app"]},
                    {"mic": True, "start": start, "end": start + length, "text": case["mic"]}]


def main():
    echo.build()
    cases = json.loads((echo.ROOT / "Tests/EchoCases.json").read_text())["cases"]
    results = echo.hidden([meeting(c) for c in cases])
    marked = results.pop("possible")
    for case, row in zip(cases, marked):
        if (7 in row) != case.get("possible", False):
            print("NOT AS WRITTEN, possible echo:", case["app"], "|", case["mic"])
    print(sum(7 in row for row in marked), "lines shown and marked as a possible echo")
    for version, rows in sorted(results.items()):
        wrong, found, total = Counter(), 0, Counter()
        print(f"\n{version}")
        for case, row in zip(cases, rows):
            hid = 7 in row
            total[case["hide"]] += 1
            if case["hide"]:
                found += hid
            elif hid:
                wrong[case["kind"]] += 1
            if hid != case["hide"]:
                print(f'  {"HIDDEN" if hid else "shown "} {case["kind"]:15} {case["app"]} | {case["mic"]}')
        print(f"  must stay visible: {sum(wrong.values())} of {total[False]} wrongly hidden {dict(wrong)}")
        print(f"  echoes: {found} of {total[True]} hidden")


if __name__ == "__main__":
    main()
