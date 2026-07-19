#!/usr/bin/env python3
"""Assert that an Emacs screenshot contains native physical cursor blocks."""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path


COMPONENT_RE = re.compile(
    r"^\s*\d+:\s+(\d+)x(\d+)\+(\d+)\+(\d+)\s+"
    r"[\d.]+,[\d.]+\s+(\d+)\s+srgb\(255,255,255\)\s*$"
)


def main() -> int:
    if len(sys.argv) != 3:
        print(
            f"usage: {Path(sys.argv[0]).name} SCREENSHOT X:Y[,X:Y...]",
            file=sys.stderr,
        )
        return 2

    screenshot = Path(sys.argv[1])
    try:
        expected = [
            tuple(map(int, position.split(":")))
            for position in sys.argv[2].split(",")
        ]
    except ValueError:
        print("expected coordinates must use X:Y[,X:Y...]", file=sys.stderr)
        return 2
    if not expected or any(len(position) != 2 for position in expected):
        print("at least one X:Y coordinate is required", file=sys.stderr)
        return 2
    if not screenshot.is_file():
        print(f"screenshot is missing: {screenshot}", file=sys.stderr)
        return 1

    command = [
        "magick",
        str(screenshot),
        "-fuzz",
        "8%",
        "-fill",
        "black",
        "+opaque",
        "#ff1744",
        "-fill",
        "white",
        "-opaque",
        "#ff1744",
        "-morphology",
        "Close",
        "Rectangle:3x3",
        "-define",
        "connected-components:verbose=true",
        "-connected-components",
        "4",
        "null:",
    ]
    result = subprocess.run(command, check=False, text=True, capture_output=True)
    report = result.stdout + result.stderr
    if result.returncode != 0:
        print(report, file=sys.stderr, end="")
        return result.returncode

    # A cursor cell in the fixed Xvfb fixture is 8x17 pixels.  Permit modest
    # font/backend variance while rejecting toolbar icons and isolated pixels.
    cursors = []
    for line in report.splitlines():
        match = COMPONENT_RE.match(line)
        if not match:
            continue
        width, height, x, y, area = map(int, match.groups())
        if 6 <= width <= 12 and 13 <= height <= 22 and area >= 70:
            cursors.append((width, height, x, y, area))

    actual_positions = sorted((x, y) for _, _, x, y, _ in cursors)
    expected_positions = sorted(expected)
    tolerance = 2
    positions_match = (
        len(actual_positions) == len(expected_positions)
        and all(
            abs(actual_x - expected_x) <= tolerance
            and abs(actual_y - expected_y) <= tolerance
            for (actual_x, actual_y), (expected_x, expected_y)
            in zip(actual_positions, expected_positions)
        )
    )
    if not positions_match:
        print(
            f"expected physical cursors near {expected_positions}, found "
            f"{actual_positions}; components={cursors}",
            file=sys.stderr,
        )
        return 1

    print(f"pixel-cursors={len(cursors)} components={cursors}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
