#!/usr/bin/env python3
"""Check an App Store In-App Event's copy, and draw its pictures from the store captures."""
# Usage:
#   scripts/store_event.py check [--event fastlane/events/1.54]
#   scripts/store_event.py media [--event ...] [--captured fastlane/screenshots] [--locales all]
#
# --event defaults to the newest version under fastlane/events. The pictures are
# not committed: the release run draws them from the captures of its screenshots run.
#
# An event has a card (16:9) and a details page (9:16). Apple sets the event's
# name and description over the lower part of both, and asks for media without
# text, logos, borders or gradients, so the pictures are the app's own screens
# in drawn phones, on a flat store colour with thin line drawings behind them.

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EVENTS = ROOT / "fastlane" / "events"
CAPTURED = ROOT / "fastlane" / "screenshots"

sys.path.insert(0, str(Path(__file__).resolve().parent))
from store_screenshots import FALLBACK, LOCALES  # noqa: E402

# App Store Connect's limits, in characters.
LIMITS = {"name": 30, "short": 50, "long": 120}

APPS = ("pro", "lite")

# Words the stores turn down, or that would promise the free app something it
# only has with Pro. Matched as whole words, case ignored.
REFUSED = (
    "best", "#1", "free", "price",
    "beste", "kostenlos", "gratis", "gratuit", "gratuito", "grátis", "darmowy", "darmowe",
    "бесплатно", "бесплатный", "ücretsiz", "mejor", "meilleur", "migliore", "najlepszy", "melhor",
    "лучший", "en iyi", "bäst", "मुफ़्त", "मुफ्त", "सबसे अच्छा",
)

# Currency signs and amounts: Apple rejects prices in event text.
PRICE = re.compile(r"[$€£¥₹₽₺]|\b\d+[.,]\d{2}\b")

# What the pictures show, by app: the capture names the screenshot test writes.
SCREENS = {
    "pro": ("01-browser", "04-edit", "03-sheet"),
    "lite": ("01-browser", "04-edit-lite", "03-sheet"),
}

# Output sizes: the largest Apple takes, so the pictures stay sharp on big screens.
CARD = (3840, 2160)
DETAIL = (2160, 3840)

BACKGROUND = "#90acd6"   # the store pictures' blue
LINES = (255, 255, 255, 110)


# -- copy ---------------------------------------------------------------------

def load(event: Path) -> dict:
    return {locale: fields for locale, fields in json.loads((event / "copy.json").read_text()).items()
            if not locale.startswith("_")}


def fields(entry: dict, app: str) -> dict[str, str]:
    return {"name": entry["name"], "short": entry["short"], "long": entry["long"][app]}


def check(event: Path) -> int:
    copy = load(event)
    problems = []

    missing = sorted(set(LOCALES) - set(copy))
    extra = sorted(set(copy) - set(LOCALES))
    if missing:
        problems.append(f"no copy for {', '.join(missing)}")
    if extra:
        problems.append(f"copy for locales the store does not list: {', '.join(extra)}")

    for locale, entry in sorted(copy.items()):
        for app in APPS:
            for field, text in fields(entry, app).items():
                where = f"{locale} {app} {field}"
                if len(text) > LIMITS[field]:
                    problems.append(f"{where}: {len(text)} characters, the limit is {LIMITS[field]}")
                if text != text.strip() or "  " in text:
                    problems.append(f"{where}: stray spaces")
                lowered = text.lower()
                for word in REFUSED:
                    if re.search(rf"(?<!\w){re.escape(word)}(?!\w)", lowered):
                        problems.append(f"{where}: says \"{word}\"")
                if PRICE.search(text):
                    problems.append(f"{where}: looks like a price")

    width = max(len(locale) for locale in copy)
    for locale, entry in sorted(copy.items()):
        lengths = "  ".join(f"{app} {len(entry['long'][app]):3}" for app in APPS)
        print(f"{locale:<{width}}  name {len(entry['name']):2}  short {len(entry['short']):2}  long: {lengths}")

    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)

    return 1 if problems else 0


# -- media --------------------------------------------------------------------

def capture(captured: Path, locale: str, screen: str) -> Path | None:
    """The newest iPhone capture of a screen, falling back to English."""
    for folder in (locale, FALLBACK):
        found = sorted((captured / folder).glob(f"iPhone*-{screen}.png"), reverse=True)
        if found:
            return found[0]
    return None


class Pen:
    """Thin lines on a mask twice the canvas size, scaled down for smooth edges."""

    SCALE = 2

    def __init__(self, size: tuple[int, int], stroke: float):
        from PIL import Image, ImageDraw

        self.size = size
        self.mask = Image.new("L", (size[0] * self.SCALE, size[1] * self.SCALE), 0)
        self.draw = ImageDraw.Draw(self.mask)
        self.stroke = max(1, round(stroke * self.SCALE))

    def _p(self, point):
        return (point[0] * self.size[0] * self.SCALE, point[1] * self.size[1] * self.SCALE)

    def line(self, points):
        self.draw.line([self._p(p) for p in points], fill=255, width=self.stroke, joint="curve")
        for p in (points[0], points[-1]):
            x, y = self._p(p)
            r = self.stroke / 2
            self.draw.ellipse((x - r, y - r, x + r, y + r), fill=255)

    def box(self, left, top, right, bottom):
        self.line([(left, top), (right, top), (right, bottom), (left, bottom), (left, top)])

    def arc(self, centre, radius_x, start, end, steps=48):
        """An arc in canvas fractions; ``radius_x`` is a fraction of the width, kept round."""
        aspect = self.size[0] / self.size[1]
        points = []
        for step in range(steps + 1):
            angle = math.radians(start + (end - start) * step / steps)
            points.append((centre[0] + radius_x * math.cos(angle),
                           centre[1] + radius_x * aspect * math.sin(angle)))
        self.line(points)

    def ink(self, canvas, colour):
        from PIL import Image

        mask = self.mask.resize(self.size, Image.LANCZOS)
        layer = Image.new("RGBA", self.size, colour[:3] + (0,))
        layer.putalpha(mask.point(lambda value: value * colour[3] // 255))
        canvas.alpha_composite(layer)


def skyline(pen: Pen, left: float, right: float, ground: float, unit: float, seed: int) -> None:
    """A row of houses and towers on one ground line, some with windows."""
    import random

    rng = random.Random(seed)
    aspect = pen.size[0] / pen.size[1]
    pen.line([(left, ground), (right, ground)])
    x = left + unit * 0.4
    while x < right - unit:
        width = unit * rng.choice((0.8, 1.0, 1.3, 1.6))
        height = unit * aspect * rng.choice((1.2, 1.8, 2.6, 3.4, 4.2))
        if x + width > right:
            break
        top = ground - height
        if rng.random() < 0.3:
            # a house: a roof instead of a flat top
            pen.line([(x, ground), (x, top), (x + width / 2, top - unit * aspect * 0.6),
                      (x + width, top), (x + width, ground)])
        else:
            pen.line([(x, ground), (x, top), (x + width, top), (x + width, ground)])
        if height > unit * aspect * 2 and rng.random() < 0.7:
            # windows: small panes in rows, not marks that would read as dashes
            rows = int(height / (unit * aspect * 0.7)) - 1
            pane = width * 0.16
            for row in range(rows):
                y = top + unit * aspect * 0.55 * (row + 1)
                for column in (0.24, 0.60):
                    pen.box(x + width * column, y, x + width * column + pane, y + pane * aspect)
        x += width + unit * rng.choice((0.15, 0.3, 0.5))


def sound(pen: Pen, centre: tuple[float, float], unit: float, facing: int = 1) -> None:
    """A speaker and three waves, for reading aloud."""
    aspect = pen.size[0] / pen.size[1]
    x, y = centre
    s = unit * 0.5
    pen.line([(x - s * facing, y - s * aspect * 0.5), (x - s * 0.4 * facing, y - s * aspect * 0.5),
              (x, y - s * aspect), (x, y + s * aspect), (x - s * 0.4 * facing, y + s * aspect * 0.5),
              (x - s * facing, y + s * aspect * 0.5), (x - s * facing, y - s * aspect * 0.5)])
    for ring in (1, 2, 3):
        start, end = (-40, 40) if facing > 0 else (140, 220)
        pen.arc((x, y), unit * 0.45 * ring, start, end)


def page(pen: Pen, left: float, top: float, unit: float, pencil: bool = True) -> None:
    """A page with a folded corner and lines of text, and a pencil across it."""
    aspect = pen.size[0] / pen.size[1]
    width, height, fold = unit * 1.6, unit * 2.1 * aspect, unit * 0.45
    right, bottom = left + width, top + height
    pen.line([(left, top), (right - fold, top), (right, top + fold * aspect), (right, bottom),
              (left, bottom), (left, top)])
    pen.line([(right - fold, top), (right - fold, top + fold * aspect), (right, top + fold * aspect)])
    for row, share in enumerate((0.62, 0.75, 0.75, 0.5)):
        y = top + height * (0.32 + row * 0.15)
        pen.line([(left + width * 0.16, y), (left + width * (0.16 + share * 0.7), y)])
    if pencil:
        # a pencil lying across the lower right corner, tip down to the left
        tip = (left + width * 0.62, top + height * 0.86)
        length, thick = unit * 1.5, unit * 0.18
        angle = math.radians(-50)
        dx, dy = math.cos(angle), math.sin(angle)
        nx, ny = -dy, dx

        def at(along, across):
            return (tip[0] + (dx * along + nx * across) * 1.0,
                    tip[1] + (dy * along + ny * across) * aspect)

        cone = thick * 1.6
        pen.line([at(0, 0), at(cone, thick / 2), at(length, thick / 2), at(length, -thick / 2),
                  at(cone, -thick / 2), at(0, 0)])
        pen.line([at(cone, thick / 2), at(cone, -thick / 2)])
        pen.line([at(length - thick * 1.2, thick / 2), at(length - thick * 1.2, -thick / 2)])


def new_page(pen: Pen, left: float, top: float, unit: float) -> None:
    """A blank page with a plus, for a new document."""
    aspect = pen.size[0] / pen.size[1]
    width, height = unit * 1.3, unit * 1.7 * aspect
    pen.box(left, top, left + width, top + height)
    cx, cy, arm = left + width / 2, top + height / 2, unit * 0.3
    pen.line([(cx - arm, cy), (cx + arm, cy)])
    pen.line([(cx, cy - arm * aspect), (cx, cy + arm * aspect)])


def gear(pen: Pen, centre: tuple[float, float], unit: float, teeth: int = 8) -> None:
    """A cog, as in Settings."""
    aspect = pen.size[0] / pen.size[1]
    outer, inner = unit * 0.55, unit * 0.42
    points = []
    for tooth in range(teeth):
        base = 2 * math.pi * tooth / teeth
        for offset, radius in ((-0.17, inner), (-0.11, outer), (0.11, outer), (0.17, inner)):
            angle = base + offset * 2 * math.pi / teeth * 2.2
            points.append((centre[0] + radius * math.cos(angle), centre[1] + radius * aspect * math.sin(angle)))
    pen.line(points + points[:1])
    pen.arc(centre, unit * 0.18, 0, 360)


def sparkle(pen: Pen, centre: tuple[float, float], unit: float) -> None:
    """A four-pointed star, for what's new."""
    aspect = pen.size[0] / pen.size[1]
    x, y, r, waist = centre[0], centre[1], unit * 0.35, unit * 0.08
    pen.line([(x, y - r * aspect), (x + waist, y - waist * aspect), (x + r, y), (x + waist, y + waist * aspect),
              (x, y + r * aspect), (x - waist, y + waist * aspect), (x - r, y), (x - waist, y - waist * aspect),
              (x, y - r * aspect)])


def phone(canvas, path: Path, *, left: float, top: float, width: float) -> None:
    from PIL import Image
    from storeframe import Layout
    from storeframe import devices

    # no foot: the phone is sized by ``width`` alone
    layout = Layout(screen_left=left, screen_top=top, screen_width=width, foot=-1.0)
    devices.draw(canvas, Image.open(path), "iphone-pro-max", layout)


def card(shots: list[Path]):
    """16:9: the edit in the middle, the file browser and a spreadsheet either side."""
    from PIL import Image

    canvas = Image.new("RGBA", CARD, BACKGROUND)
    pen = Pen(CARD, stroke=CARD[0] * 0.0016)
    skyline(pen, -0.02, 1.02, 0.86, 0.030, seed=154)
    page(pen, 0.055, 0.12, 0.050)
    new_page(pen, 0.165, 0.34, 0.040)
    sparkle(pen, (0.245, 0.12), 0.040)
    gear(pen, (0.775, 0.16), 0.055)
    sound(pen, (0.875, 0.36), 0.060)
    sparkle(pen, (0.94, 0.12), 0.030)
    pen.ink(canvas, LINES)

    browser, edit, sheet = shots
    # the lowest part stays clear: Apple sets the name and description there
    phone(canvas, browser, left=0.270, top=0.230, width=0.165)
    phone(canvas, sheet, left=0.565, top=0.230, width=0.165)
    phone(canvas, edit, left=0.405, top=0.100, width=0.190)

    return canvas.convert("RGB")


def detail(shots: list[Path]):
    """9:16: the edit, large and a little off centre, with the drawings around it."""
    from PIL import Image

    canvas = Image.new("RGBA", DETAIL, BACKGROUND)
    pen = Pen(DETAIL, stroke=DETAIL[0] * 0.0028)
    skyline(pen, -0.02, 1.02, 0.66, 0.060, seed=541)
    page(pen, 0.06, 0.08, 0.110)
    gear(pen, (0.86, 0.10), 0.110)
    sound(pen, (0.83, 0.33), 0.110)
    new_page(pen, 0.07, 0.36, 0.090)
    sparkle(pen, (0.32, 0.05), 0.070)
    sparkle(pen, (0.92, 0.47), 0.050)
    pen.ink(canvas, LINES)

    _, edit, _ = shots
    phone(canvas, edit, left=0.20, top=0.085, width=0.60)

    return canvas.convert("RGB")


def media(event: Path, captured: Path, locales: list[str]) -> int:
    out = event / "media"
    failed = False
    for app in APPS:
        for locale in locales:
            shots = [capture(captured, locale, screen) for screen in SCREENS[app]]
            if not all(shots):
                missing = [s for s, p in zip(SCREENS[app], shots) if not p]
                print(f"error: {app} {locale}: no capture of {', '.join(missing)} in {captured}",
                      file=sys.stderr)
                failed = True
                continue

            folder = out / app / locale
            folder.mkdir(parents=True, exist_ok=True)
            for name, draw in (("card", card), ("detail", detail)):
                path = folder / f"{name}.jpg"
                draw(shots).save(path, quality=90, optimize=True, progressive=True)
                print(f"{path}  from {', '.join(p.name for p in shots)}")

    return 1 if failed else 0


def newest_event() -> Path:
    versions = [path for path in EVENTS.iterdir() if (path / "copy.json").exists()]
    if not versions:
        raise SystemExit(f"no event under {EVENTS}")
    return max(versions, key=lambda path: tuple(int(part) for part in re.findall(r"\d+", path.name)))


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("check", "media"))
    parser.add_argument("--event", type=Path, default=None)
    parser.add_argument("--captured", type=Path, default=CAPTURED)
    parser.add_argument("--locales", default="en-US",
                        help="comma separated, or 'all' for every store locale")
    args = parser.parse_args()
    args.event = args.event or newest_event()

    if args.command == "check":
        return check(args.event)

    locales = list(LOCALES) if args.locales == "all" else [l.strip() for l in args.locales.split(",")]
    return media(args.event, args.captured, locales)


if __name__ == "__main__":
    sys.exit(main())
