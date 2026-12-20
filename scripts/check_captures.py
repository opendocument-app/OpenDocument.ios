#!/usr/bin/env python3
"""Checks one language's captures for what only a look at them shows: a document
that was not drawn yet, and a status bar that lost its 9:41 and full signal when
the simulator restarted.

  scripts/check_captures.py fastlane/screenshots/de-DE --ios 26.5
"""

import argparse
import sys
from pathlib import Path

from PIL import Image

# The page, clear of the bars above it, as shares of the picture: left, top,
# right, bottom
PAGE = (0.05, 0.22, 0.95, 0.90)

# The same for the signal bars, by the size of the picture. They were measured
# on this iOS, and sit elsewhere on others, so only its pictures are checked.
SIGNAL_IOS = "26"
SIGNAL = {
    (1320, 2868): (0.705, 0.025, 0.764, 0.042),  # iPhone 17 Pro Max
    (2064, 2752): (0.906, 0.007, 0.927, 0.016),  # iPad Pro 13-inch (M5)
}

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
    levels = crop(picture, SIGNAL[picture.size]).histogram()
    return sum(levels[:90]) / sum(levels)


def problems(path, ios):
    with Image.open(path) as opened:
        picture = opened.convert("L")
    if one_shade(picture) >= BLANK:
        yield f"{path}: the page is blank"
    if ios.split(".")[0] != SIGNAL_IOS or picture.size not in SIGNAL:
        print(f"note: {path}: no known place for the signal bars, so 9:41 is not checked")
    elif signal(picture) < FULL_SIGNAL:
        yield f"{path}: the status bar does not show full signal, so not 9:41 either"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--ios", required=True, help="the iOS the pictures are of, such as 26.5")
    args = parser.parse_args()

    pictures = sorted(args.directory.glob("*.png"))
    found = [problem for path in pictures for problem in problems(path, args.ios)]
    if not pictures:
        found = [f"{args.directory}: no pictures"]
    for problem in found:
        print(f"error: {problem}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
