#!/usr/bin/env python3
"""Record the app for the store's preview video, and put the video together.

    scripts/store_video.py record --device "iPhone 18 Pro Max" --out build/preview/iphone
    storeframe video fastlane/frames/frames.json --platform ios --device iphone-pro-max --size iphone \
        --recording-size 1320x2868 --out build/preview/iphone/pro [--lite]
    scripts/store_video.py lite-frames fastlane/frames/frames.json
    scripts/store_video.py compose --recording build/preview/iphone --frames build/preview/iphone/pro \
        --out build/preview/app-preview-iphone-pro.mp4

`record` boots the simulator, sets the status bar to 9:41, starts
`xcrun simctl io recordVideo` and runs `PreviewVideoTests`, which walks the app
through the scenes and writes the time of each step to steps.json.

storeframe draws a frame per beat of frames.json's `video` section: the caption
above, a phone or iPad with a hole for the footage, and the end card. `compose` cuts each beat from
the recording at the app's own speed, puts it under its frame, adds the logo
card and the end card, and encodes what the App Store takes: H.264 High at 30 fps, about 11 Mbps, and a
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
    "06-new": ("create", "titled"),
}
BEFORE = 0.3        # seconds kept before a beat's first step
AFTER = 0.4         # and after its last
HOLD = 0.3          # the shortest a still screen is kept: enough to see what a tap did
FASTEST = 1.7       # more than this, and the test waits too long in that beat

# How long a beat ends on its last moment, at the app's own speed: the new
# total stays as long as on Android, and the marked line and the new slide's
# title long enough to read. A line turning green or bold is too small a change
# to count as moving, so without it the marking would flash by.
END_HOLD = {"02-highlight": 1.5, "05-sheet": 1.2, "06-new": 1.2}
END_HOLD_DEFAULT = 0.5

# What a beat leaves out: from a moment after one step to a moment before the
# next. A page that has just opened shows once at another scale and then lays
# itself out, which the film skips.
SKIPS = {"01-browser": ("open", "opened")}
SKIP_MARGIN = 0.6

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


def udid(devices: list[str], ios: str | None = None) -> str:
    """The simulator of the first of these names there is: on `ios`, such as 26.5, or else on
    the newest iOS that has it."""
    listing = json.loads(subprocess.run(
        ["xcrun", "simctl", "list", "devices", "available", "-j"],
        check=True, capture_output=True, text=True).stdout)["devices"]
    # the version is the numbers after iOS-; some runtimes add a name after them
    versioned = {key: [int(part) for part in found.group(1).split("-")]
                 for key in listing if (found := re.search(r"SimRuntime\.iOS-(\d+(?:-\d+)*)", key))}
    runtimes = sorted(versioned, key=versioned.get)
    if ios:
        wanted = [int(part) for part in ios.split(".")]
        runtimes = [runtime for runtime in runtimes if versioned[runtime][:len(wanted)] == wanted]
    for device in devices:
        for runtime in reversed(runtimes):
            for found in listing[runtime]:
                if found["name"] == device:
                    print(f"recording on {device}, {runtime.rsplit('.', 1)[1]}")
                    return found["udid"]
    raise SystemExit(f"no simulator called any of {devices}" + (f" on iOS {ios}" if ios else ""))


# the ODR Screenshots scheme builds the Pro app
APP = "at.tomtasche.reader"


def state(simulator: str) -> str:
    listing = json.loads(subprocess.run(["xcrun", "simctl", "list", "devices", "-j"],
                                        check=True, capture_output=True, text=True).stdout)["devices"]
    for devices in listing.values():
        for device in devices:
            if device["udid"] == simulator:
                return device["state"]
    return "missing"


def boot(simulator: str, attempts: int = 3) -> None:
    """Boots the simulator and stops its push service. On CI a simulator of a just
    downloaded iOS can shut down again right after bootstatus says it is up, so it
    has to stay up for a while before it counts as booted."""
    fresh = state(simulator) != "Booted"
    for attempt in range(1, attempts + 1):
        subprocess.run(["xcrun", "simctl", "boot", simulator], capture_output=True)
        subprocess.run(["xcrun", "simctl", "bootstatus", simulator, "-b"], stdout=subprocess.DEVNULL)
        time.sleep(10)
        if state(simulator) == "Booted":
            break
        print(f"warning: the simulator shut down after booting, try {attempt} of {attempts}",
              file=sys.stderr, flush=True)
        subprocess.run(["xcrun", "simctl", "shutdown", simulator], capture_output=True)
        time.sleep(15)
    else:
        raise SystemExit("error: the simulator does not stay booted")
    stop_push_service(simulator, 120 if fresh else 0)
    run("xcrun", "simctl", "status_bar", simulator, "override", *STATUS_BAR)


def stop_push_service(simulator: str, timeout: float) -> None:
    """Without a network the push service retries without end and starves the app
    (see the Fastfile). It starts a while after the boot, and stopping it before
    then stops nothing, so this waits for it up to `timeout` seconds."""
    deadline = time.time() + timeout
    while True:
        services = subprocess.run(["xcrun", "simctl", "spawn", simulator, "launchctl", "list"],
                                  capture_output=True, text=True).stdout
        if any(line.split()[-1:] == ["com.apple.apsd"] and not line.startswith("-")
               for line in services.splitlines()):
            break
        if time.time() >= deadline:
            if timeout:
                print("warning: the push service never started", file=sys.stderr)
            return
        time.sleep(2)
    stopped = subprocess.run(["xcrun", "simctl", "spawn", simulator, "launchctl", "bootout",
                              "system/com.apple.apsd"], capture_output=True, text=True)
    if stopped.returncode:
        print(f"warning: could not stop the push service: {stopped.stderr.strip()}", file=sys.stderr)


def walk(simulator: str, out: Path) -> int:
    """Records one walk through the app, and returns the test's exit code."""
    for stale in ("recording.mov", "steps.json", "started.txt"):
        (out / stale).unlink(missing_ok=True)

    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", simulator, "recordVideo", "--codec=h264", "--force",
         str(out / "recording.mov")],
        stderr=subprocess.PIPE, text=True)
    try:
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
        try:
            recorder.wait(timeout=120)
        except subprocess.TimeoutExpired:
            # its simulator is gone, and the recording with it
            return test.returncode or 1
        if test.returncode:
            return test.returncode
        lost = unfilmed(out)
        if lost:
            print(f"error: the recording shows nothing of {', '.join(lost)}", file=sys.stderr, flush=True)
            return 1
        return 0
    finally:
        # still there when it hangs, and in the way of the next try
        if recorder.poll() is None:
            recorder.kill()
            recorder.wait()


def unfilmed(out: Path) -> list[str]:
    """The beats the recording shows nothing of: a CI simulator now and then stops
    filming while the walk goes on."""
    started = float((out / "started.txt").read_text())
    steps = {step["name"]: step["time"] - started
             for step in json.loads((out / "steps.json").read_text())["steps"]}
    lost = []
    for beat, (first, last) in BEATS.items():
        begin = steps[first] - BEFORE
        # every beat changes the screen more than once
        if len(changing(out / "recording.mov", begin, steps[last] + AFTER - begin)) < 2:
            lost.append(beat)
    return lost


def wait_until_available(simulator: str, timeout: float = 600) -> None:
    """On CI a just downloaded iOS can drop out several times in its first half
    hour or so, and its simulators vanish until it is back."""
    deadline = time.time() + timeout
    while True:
        listing = subprocess.run(["xcrun", "simctl", "list", "devices", "available", "-j"],
                                 capture_output=True, text=True).stdout
        if simulator in listing:
            return
        if time.time() >= deadline:
            print("warning: the simulator did not come back", file=sys.stderr, flush=True)
            return
        time.sleep(10)


def record(devices: list[str], out: Path, ios: str | None = None, attempts: int = 4) -> int:
    # absolute: the test runs elsewhere, and writes its steps here
    out = out.resolve()
    out.mkdir(parents=True, exist_ok=True)

    simulator = udid(devices, ios)
    # a CI simulator now and then stalls a walk at a step that passes the next time,
    # or is lost on the way
    attempts = max(1, attempts)
    for attempt in range(1, attempts + 1):
        try:
            boot(simulator)
            failed = walk(simulator, out)
        except (SystemExit, subprocess.SubprocessError) as error:
            print(error, file=sys.stderr, flush=True)
            failed = 1
        if not failed:
            return 0
        print(f"error: the walk through the app failed, try {attempt} of {attempts}; "
              "the recording shows where", file=sys.stderr, flush=True)
        if attempt < attempts:
            # the next walk starts from a clean install and a fresh boot
            subprocess.run(["xcrun", "simctl", "uninstall", simulator, APP], capture_output=True)
            subprocess.run(["xcrun", "simctl", "shutdown", simulator], capture_output=True)
            time.sleep(60)
            wait_until_available(simulator)
    return failed


def ffmpeg() -> str:
    found = os.environ.get("FFMPEG") or shutil.which("ffmpeg")
    if not found:
        raise SystemExit("compose needs ffmpeg (brew install ffmpeg, or FFMPEG=<path>)")
    return found


def compose(recording: Path, frames: Path, out: Path) -> int:
    started = float((recording / "started.txt").read_text())
    steps = {step["name"]: step["time"] - started
             for step in json.loads((recording / "steps.json").read_text())["steps"]}
    video = json.loads((frames / "video.json").read_text())
    width, height = video["size"]

    # the logo card; one input per beat, cut from the recording, and its overlay; the end card
    inputs, filters, parts = [], [], []
    if "start" in video:
        inputs += ["-loop", "1", "-t", f"{float(video['start']['seconds']):.3f}",
                   "-i", str(frames / video["start"]["image"])]
        filters.append(f"[0:v]fps=30,scale={width}:{height},setsar=1,format=yuv420p[start]")
        parts.append("[start]")
    for beat in video["beats"]:
        first, last = BEATS[beat["name"]]
        if first not in steps or last not in steps:
            raise SystemExit(f"the test never reached {beat['name']}")
        seconds = float(beat["seconds"])
        begin = steps[first] - BEFORE
        span = steps[last] + AFTER - begin
        # a beat with little going on keeps longer stills, rather than end on one
        changes = changing(recording / "recording.mov", begin, span)
        if len(changes) < 2:
            raise SystemExit(f"error: the recording shows nothing of {beat['name']}")
        # the last moment is held at the app's own speed, after the rest
        ending = END_HOLD.get(beat["name"], END_HOLD_DEFAULT)
        skipped = None
        if beat["name"] in SKIPS:
            after, before = SKIPS[beat["name"]]
            skipped = (steps[after] - begin + SKIP_MARGIN, steps[before] - begin - SKIP_MARGIN)
        for hold in (HOLD, 0.45, 0.6, 0.8, 1.0, 1.3, 1.6, 2.0, 2.5, 3.0):
            kept = without(moving(changes, span, hold), skipped)
            length = sum(end - start for start, end in kept)
            if length >= seconds - ending:
                break
        speed = max(1.0, length / (seconds - ending))
        if speed > FASTEST:
            print(f"warning: {beat['name']} plays {speed:.1f}x as fast; the test waits too long in it",
                  file=sys.stderr)
        print(f"{beat['name']}: {span:.1f} s recorded, {length:.1f} s kept with stills of {hold} s, "
              f"{speed:.2f}x")
        clip = count_inputs(inputs)
        inputs += ["-ss", f"{begin:.3f}", "-t", f"{span:.3f}", "-i", str(recording / "recording.mov")]
        inputs += ["-loop", "1", "-t", f"{seconds:.3f}", "-i", str(frames / beat["overlay"])]
        box = beat["screen"]
        number = len(parts)
        pieces = "".join(f"[p{number}_{k}]" for k in range(len(kept)))
        filters.append(
            f"[{clip}:v]fps=30,split={len(kept)}"
            + "".join(f"[s{number}_{k}]" for k in range(len(kept))) + ";"
            + ";".join(f"[s{number}_{k}]trim=start={start:.3f}:end={end:.3f},setpts=PTS-STARTPTS[p{number}_{k}]"
                       for k, (start, end) in enumerate(kept)) + ";"
            + f"{pieces}concat=n={len(kept)}:v=1:a=0,setpts=PTS/{speed:.4f},fps=30,scale={box['w']}:{box['h']},setsar=1,"
            f"pad={width}:{height}:{box['x']}:{box['y']}:black[r{number}];"
            f"[r{number}][{clip + 1}:v]overlay=0:0:shortest=1,format=yuv420p,"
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
    kept = []
    start = previous = 0.0
    for change in changes + [span]:
        # A still is the gap between consecutive changes. A long uninterrupted
        # sequence of motion can span many holds without containing a still.
        if change - previous > hold + 0.2:
            kept.append((start, previous + hold))
            start = change - 0.1
        previous = change
    kept.append((start, span))
    return kept


def without(kept: list[tuple[float, float]], skipped: tuple[float, float] | None) -> list[tuple[float, float]]:
    """The kept parts less the skipped one."""
    if not skipped or skipped[0] >= skipped[1]:
        return kept
    cut_start, cut_end = skipped
    trimmed = []
    for start, end in kept:
        trimmed += [(start, min(end, cut_start)), (max(start, cut_end), end)]
    return [(start, end) for start, end in trimmed if end - start > 0.02]


def lite_frames(source: Path) -> Path:
    """The free app's cut says which beats show Pro tools: a beat's caption_lite takes its caption's place.

    Written next to the source, frames-lite.json, since storeframe finds the logo and the drawings from there.
    """
    design = json.loads(source.read_text())
    for beat in design["video"]["beats"]:
        lite = beat.pop("caption_lite", None)
        if lite:
            beat["caption"] = lite
    out = source.with_name("frames-lite.json")
    out.write_text(json.dumps(design, ensure_ascii=False, indent=2) + "\n")
    print(out)
    return out


def count_inputs(arguments: list[str]) -> int:
    return arguments.count("-i")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    recording = commands.add_parser("record")
    recording.add_argument("--device", action="append",
                           help="simulator name, repeatable: the first there is records; "
                                "default iPhone 18 Pro Max")
    recording.add_argument("--ios", help="the iOS to record on, such as 26.5; default the newest")
    recording.add_argument("--out", type=Path, default=ROOT / "build" / "preview" / "iphone")
    recording.add_argument("--attempts", type=int, default=4, help="walks to try before giving up")
    composing = commands.add_parser("compose")
    composing.add_argument("--recording", type=Path, default=ROOT / "build" / "preview" / "iphone")
    composing.add_argument("--frames", type=Path, required=True, help="storeframe video's --out")
    composing.add_argument("--out", type=Path, required=True)
    lite = commands.add_parser("lite-frames", help="frames.json for the free app's cut")
    lite.add_argument("source", type=Path)
    args = parser.parse_args()

    if args.command == "lite-frames":
        lite_frames(args.source)
        return 0
    if args.command == "record":
        return record(args.device or ["iPhone 18 Pro Max"], args.out, args.ios, args.attempts)
    return compose(args.recording, args.frames, args.out)


if __name__ == "__main__":
    sys.exit(main())
