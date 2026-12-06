#!/usr/bin/env python3
"""Record the app for the store's preview video, and put the video together.

    scripts/store_video.py record --device "iPhone 18 Pro Max" --out build/preview/iphone
    storeframe video fastlane/frames/frames.json --platform ios --device none --size iphone \
        --recording-size 1320x2868 --out build/preview/iphone/pro [--lite]
    scripts/store_video.py compose --recording build/preview/iphone --frames build/preview/iphone/pro \
        --out build/preview/app-preview-iphone-pro.mp4

`record` boots the simulator, sets the status bar to 9:41, starts
`xcrun simctl io recordVideo` and runs `PreviewVideoTests`, which walks the app
through the scenes and writes the time of each step to steps.json.

storeframe draws a frame per beat of frames.json's `video` section: the caption
above, a hole for the footage, and the end card. `compose` cuts each beat from
the recording at the app's own speed, puts it under its frame, adds the end card
and encodes what the App Store takes: H.264 High at 30 fps, about 11 Mbps, and a
silent stereo AAC track.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build" / "screenshots"

STATUS_BAR = [
    "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
    "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "discharging",
    "--batteryLevel", "100",
]

# Each of frames.json's video beats: the step of PreviewVideoTests just before
# its first action, and the one after its last. A beat runs from a moment before
# the first to a moment after the last. Where that is longer than frames.json
# gives the beat, it plays faster: between taps the screen stands still, so it is
# mostly the test's waiting that goes.
BEATS = {
    "01-browser": ("browser", "opened"),
    "02-highlight": ("select", "bold"),
    "03-tools": ("bold", "centered"),
    "04-read": ("menu", "read"),
    "05-sheet": ("sheet", "summed"),
    "06-new": ("create", "created"),
}
BEFORE = 0.3        # seconds kept before a beat's first step
AFTER = 0.4         # and after its last
HOLD = 0.3          # the shortest a still screen is kept: enough to see what a tap did
FASTEST = 1.7       # more than this, and the test waits too long in that beat

# How long a beat ends on its last moment, at the app's own speed: the new
# total stays as long as on Android.
END_HOLD = {"05-sheet": 1.2}
END_HOLD_DEFAULT = 0.5

# The beats seen 2x, as on Android, onto the line the test noted. A crop of the
# recording: the app does not let a page being edited be pinched larger. The
# crop moves with a 0.4 s eased pan where the line moves.
ZOOM = 2.0
PAN = 0.4
ZOOMED = {
    # where the line is, then where it moves to, and from which step
    "02-highlight": [(None, "select"), ("tapped", "selected")],
    "03-tools": [(None, "centering"), ("centering", "after-centering"), ("following", "centered")],
}

# What counts as the screen changing: a blinking caret does not.
CHANGE = "mpdecimate=hi=64*48:lo=64*16:frac=0.05"

# What the App Store takes for an app preview.
ENCODE = ["-c:v", "libx264", "-profile:v", "high", "-level:v", "4.0", "-pix_fmt", "yuv420p",
          # constant: still footage would otherwise come out far under Apple's 10-12 Mbps
          "-b:v", "11M", "-minrate", "11M", "-maxrate", "11M", "-bufsize", "11M",
          "-x264-params", "nal-hrd=cbr", "-r", "30",
          "-c:a", "aac", "-b:a", "256k", "-ar", "48000", "-ac", "2", "-movflags", "+faststart"]


def run(*command: str, **kwargs) -> subprocess.CompletedProcess:
    print("$ " + " ".join(command), flush=True)
    return subprocess.run(command, check=True, **kwargs)


def udid(devices: list[str]) -> str:
    """The newest iOS runtime's simulator of the first of these names there is."""
    listing = json.loads(subprocess.run(
        ["xcrun", "simctl", "list", "devices", "available", "-j"],
        check=True, capture_output=True, text=True).stdout)["devices"]
    # the version is the numbers after iOS-; some runtimes add a name after them
    versioned = {key: [int(part) for part in found.group(1).split("-")]
                 for key in listing if (found := re.search(r"SimRuntime\.iOS-(\d+(?:-\d+)*)", key))}
    runtimes = sorted(versioned, key=versioned.get)
    for device in devices:
        for runtime in reversed(runtimes):
            for found in listing[runtime]:
                if found["name"] == device:
                    print(f"recording on {device}, {runtime.rsplit('.', 1)[1]}")
                    return found["udid"]
    raise SystemExit(f"no simulator called any of {devices}")


def record(devices: list[str], out: Path) -> int:
    # absolute: the test runs elsewhere, and writes its steps here
    out = out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    for stale in ("recording.mov", "steps.json", "started.txt"):
        (out / stale).unlink(missing_ok=True)

    simulator = udid(devices)
    subprocess.run(["xcrun", "simctl", "boot", simulator], capture_output=True)
    run("xcrun", "simctl", "bootstatus", simulator, "-b", stdout=subprocess.DEVNULL)
    # without a network the push service retries without end and starves the app (see the Fastfile)
    stopped = subprocess.run(["xcrun", "simctl", "spawn", simulator, "launchctl", "bootout",
                              "system/com.apple.apsd"], capture_output=True, text=True)
    if stopped.returncode:
        print(f"warning: could not stop the push service: {stopped.stderr.strip()}", file=sys.stderr)
    run("xcrun", "simctl", "status_bar", simulator, "override", *STATUS_BAR)

    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", simulator, "recordVideo", "--codec=h264", "--force",
         str(out / "recording.mov")],
        stderr=subprocess.PIPE, text=True)
    # the recording begins when simctl says so, which is where its time 0 is
    for line in recorder.stderr:
        if "Recording started" in line:
            (out / "started.txt").write_text(f"{time.time()}\n")
            break
    if not (out / "started.txt").exists():
        recorder.wait(timeout=30)
        raise SystemExit("error: simctl never started recording")

    environment = dict(os.environ, TEST_RUNNER_ODR_PREVIEW_DIR=str(out))
    test = subprocess.run(
        ["xcodebuild", "test", "-project", "OpenDocumentReader.xcodeproj", "-scheme", "ODR Screenshots",
         "-derivedDataPath", str(BUILD), "-destination", f"platform=iOS Simulator,id={simulator}",
         "-only-testing:OpenDocumentReaderUITests/PreviewVideoTests"],
        cwd=ROOT, env=environment)

    recorder.send_signal(signal.SIGINT)
    recorder.wait(timeout=120)

    if test.returncode:
        print("error: the walk through the app failed; the recording shows where", file=sys.stderr)
    return test.returncode


def ffmpeg() -> str:
    found = os.environ.get("FFMPEG") or shutil.which("ffmpeg")
    if not found:
        raise SystemExit("compose needs ffmpeg (brew install ffmpeg, or FFMPEG=<path>)")
    return found


def compose(recording: Path, frames: Path, out: Path) -> int:
    started = float((recording / "started.txt").read_text())
    walk = json.loads((recording / "steps.json").read_text())
    steps = {step["name"]: step["time"] - started for step in walk["steps"]}
    where = {step["name"]: step["frame"] for step in walk["steps"] if "frame" in step}
    pixels = size(recording / "recording.mov")
    scale = pixels[0] / walk["screen"][0]
    video = json.loads((frames / "video.json").read_text())
    width, height = video["size"]

    # one input per beat, cut from the recording; then the overlays; then the end card
    inputs, filters, parts = [], [], []
    for beat in video["beats"]:
        first, last = BEATS[beat["name"]]
        if first not in steps or last not in steps:
            raise SystemExit(f"the test never reached {beat['name']}")
        seconds = float(beat["seconds"])
        begin = steps[first] - BEFORE
        span = steps[last] + AFTER - begin
        # a beat with little going on keeps longer stills, rather than end on one
        changes = changing(recording / "recording.mov", begin, span)
        # the last moment is held at the app's own speed, after the rest
        ending = END_HOLD.get(beat["name"], END_HOLD_DEFAULT)
        for hold in (HOLD, 0.45, 0.6, 0.8, 1.0, 1.3, 1.6, 2.0, 2.5, 3.0):
            kept = moving(changes, span, hold)
            length = sum(end - start for start, end in kept)
            if length >= seconds - ending:
                break
        speed = max(1.0, length / (seconds - ending))
        if speed > FASTEST:
            print(f"warning: {beat['name']} plays {speed:.1f}x as fast; the test waits too long in it",
                  file=sys.stderr)
        print(f"{beat['name']}: {span:.1f} s recorded, {length:.1f} s kept with stills of {hold} s, "
              f"{speed:.2f}x")
        clip = len(inputs)
        inputs += ["-ss", f"{begin:.3f}", "-t", f"{span:.3f}", "-i", str(recording / "recording.mov")]
        inputs += ["-loop", "1", "-t", f"{seconds:.3f}", "-i", str(frames / beat["overlay"])]
        box = beat["screen"]
        number = len(parts)
        pieces = "".join(f"[p{number}_{k}]" for k in range(len(kept)))
        filters.append(
            f"[{clip_index(inputs, clip)}:v]fps=30,{zoom(beat['name'], steps, where, begin, speed, scale, pixels)}"
            f"split={len(kept)}"
            + "".join(f"[s{number}_{k}]" for k in range(len(kept))) + ";"
            + ";".join(f"[s{number}_{k}]trim=start={start:.3f}:end={end:.3f},setpts=PTS-STARTPTS[p{number}_{k}]"
                       for k, (start, end) in enumerate(kept)) + ";"
            + f"{pieces}concat=n={len(kept)}:v=1:a=0,setpts=PTS/{speed:.4f},fps=30,scale={box['w']}:{box['h']},setsar=1,"
            f"pad={width}:{height}:{box['x']}:{box['y']}:black[r{number}];"
            f"[r{number}][{clip_index(inputs, clip) + 1}:v]overlay=0:0:shortest=1,format=yuv420p,"
            # the simulator writes a frame only when the screen changes: hold the last one
            f"tpad=stop_mode=clone:stop_duration={seconds:.3f},trim=duration={seconds:.3f},"
            f"setpts=PTS-STARTPTS[v{number}]")
        parts.append(f"[v{number}]")
    if "end" in video:
        seconds = float(video["end"].get("seconds") or 2)
        index = count_inputs(inputs)
        inputs += ["-loop", "1", "-t", f"{seconds:.3f}", "-i", str(frames / video["end"]["image"])]
        filters.append(f"[{index}:v]fps=30,scale={width}:{height},setsar=1,format=yuv420p[end]")
        parts.append("[end]")

    silence = count_inputs(inputs)
    inputs += ["-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000"]
    filters.append(f"{''.join(parts)}concat=n={len(parts)}:v=1:a=0[video]")

    out.parent.mkdir(parents=True, exist_ok=True)
    run(ffmpeg(), "-y", "-loglevel", "error", "-hide_banner", *inputs, "-filter_complex", ";".join(filters),
        "-map", "[video]", "-map", f"{silence}:a", "-shortest", *ENCODE, str(out))
    print(f"wrote {out}")
    return 0


def size(recording: Path) -> tuple[int, int]:
    """The recording's width and height in pixels."""
    found = subprocess.run([ffmpeg(), "-hide_banner", "-i", str(recording)],
                           capture_output=True, text=True).stderr
    width, height = re.search(r"Video:.*?, (\d{2,5})x(\d{2,5})", found).groups()
    return int(width), int(height)


def zoom(name: str, steps: dict, where: dict, begin: float, speed: float, scale: float,
         pixels: tuple[int, int]) -> str:
    """A crop onto the noted line for a zoomed beat, as an ffmpeg filter and a
    comma; nothing for the others. Its time is the recording's from begin."""
    if name not in ZOOMED:
        return ""
    width, height = pixels
    w, h = round(width / ZOOM / 2) * 2, round(height / ZOOM / 2) * 2

    def corner(frame: list[float]) -> tuple[float, float]:
        # the part of the line on screen: on a zoomed page it runs on past the edge
        x, y, fw, fh = (value * scale for value in frame)
        left, right = max(x, 0), min(x + fw, width)
        middle_y = y + min(fh, 30 * scale) / 2
        # a line wider than the crop shows from its start, as it is read
        start = (left + right) / 2 - w / 2 if right - left <= w else left - 12 * scale
        return (min(max(start, 0), width - w), min(max(middle_y - h / 2, 0), height - h))

    moves = [(at, to) for at, to in ZOOMED[name] if to in where and (at is None or at in steps)]
    x, y = corner(where[moves[0][1]])
    position_x, position_y = f"{x:.1f}", f"{y:.1f}"
    for at, to in moves[1:]:
        tx, ty = corner(where[to])
        start = steps[at] - begin
        # eased: smoothstep over PAN seconds of the film, so PAN * speed of the recording
        p = f"clip((t-{start:.3f})/{PAN * speed:.3f},0,1)"
        ease = f"({p})*({p})*(3-2*({p}))"
        position_x = f"{position_x}+({tx - x:.1f})*{ease}"
        position_y = f"{position_y}+({ty - y:.1f})*{ease}"
        x, y = tx, ty
    return f"crop={w}:{h}:'{position_x}':'{position_y}',"


def changing(recording: Path, begin: float, span: float) -> list[float]:
    """When the screen changes from begin on, in seconds from begin."""
    found = subprocess.run(
        [ffmpeg(), "-hide_banner", "-ss", f"{begin:.3f}", "-t", f"{span:.3f}", "-i", str(recording),
         "-vf", f"{CHANGE},showinfo", "-f", "null", "-"],
        check=True, capture_output=True, text=True).stderr
    return [float(time) for time in re.findall(r"pts_time:([0-9.]+)", found)]


def moving(changes: list[float], span: float, hold: float) -> list[tuple[float, float]]:
    """The parts of a beat to keep, as (start, end): all of it but stills, which
    are cut to hold."""
    kept, cursor = [], 0.0
    for change in changes + [span]:
        if change - cursor > hold + 0.2:
            # the still after cursor: keep hold of it, then a moment before the next change
            kept.append((cursor, cursor + hold))
            cursor = change - 0.1
    kept.append((cursor, span))
    # join what touches
    joined = [kept[0]]
    for start, end in kept[1:]:
        if start <= joined[-1][1] + 1e-3:
            joined[-1] = (joined[-1][0], end)
        else:
            joined.append((start, end))
    return [(start, end) for start, end in joined if end - start > 0.02]


def count_inputs(arguments: list[str]) -> int:
    return arguments.count("-i")


def clip_index(arguments: list[str], position: int) -> int:
    """The input number of the -i that starts at ``position`` in the arguments."""
    return arguments[:position].count("-i")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    recording = commands.add_parser("record")
    recording.add_argument("--device", action="append",
                           help="simulator name, repeatable: the first there is records; "
                                "default iPhone 18 Pro Max")
    recording.add_argument("--out", type=Path, default=ROOT / "build" / "preview" / "iphone")
    composing = commands.add_parser("compose")
    composing.add_argument("--recording", type=Path, default=ROOT / "build" / "preview" / "iphone")
    composing.add_argument("--frames", type=Path, required=True, help="storeframe video's --out")
    composing.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    if args.command == "record":
        return record(args.device or ["iPhone 18 Pro Max"], args.out)
    return compose(args.recording, args.frames, args.out)


if __name__ == "__main__":
    sys.exit(main())
