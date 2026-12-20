#!/usr/bin/env python3
"""Checks one language's captures for what only a look at them shows: a document
that was not drawn yet, and a status bar that lost its 9:41 and full signal when
the simulator restarted.

  scripts/check_captures.py fastlane/screenshots/de-DE
"""

import sys
from pathlib import Path

from PIL import Image

# Portrait widths from here up are iPads, as in store_screenshots.py
IPAD_WIDTH = 1500

# The page, clear of the bars above it, and the signal bars at the top right,
# as shares of the picture: left, top, right, bottom
PAGE = (0.05, 0.22, 0.95, 0.90)
SIGNAL = {"iphone": (0.705, 0.025, 0.764, 0.042), "ipad": (0.906, 0.007, 0.927, 0.016)}

# The share of the page in one shade from which it counts as blank, and the
# share of dark pixels full signal bars have at least
BLANK = 0.995
FULL_SIGNAL = 0.15


def crop(picture, box):
    width, height = picture.size
    left, top, right, bottom = box
    return picture.crop((int(left * width), int(top * height), int(right * width), int(bottom * height)))


def one_shade(picture):
    """The largest share of the page that is within six grey levels."""
    levels = crop(picture, PAGE).histogram()
    return max(sum(levels[low:low + 6]) for low in range(251)) / sum(levels)


def signal(picture):
    levels = crop(picture, SIGNAL[kind(picture)]).histogram()
    return sum(levels[:90]) / sum(levels)


def kind(picture):
    return "ipad" if picture.width >= IPAD_WIDTH else "iphone"


def problems(path):
    with Image.open(path) as opened:
        picture = opened.convert("L")
    if one_shade(picture) >= BLANK:
        yield f"{path}: the page is blank"
    if signal(picture) < FULL_SIGNAL:
        yield f"{path}: the status bar does not show full signal, so not 9:41 either"


def main():
    pictures = sorted(Path(sys.argv[1]).glob("*.png"))
    found = [problem for path in pictures for problem in problems(path)]
    if not pictures:
        found = [f"{sys.argv[1]}: no pictures"]
    for problem in found:
        print(f"error: {problem}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
