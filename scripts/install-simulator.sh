#!/bin/bash
# install-simulator.sh <iOS version> <device type>...
#
# Makes sure this machine has a simulator of the first of these device types that
# runs <iOS version>, downloading that iOS if it is missing. The store pictures and
# videos are taken on an older iOS than Xcode's own: on a new iOS 27 simulator the
# file browser's Recents stays empty, and the first picture and the video start there.
set -euo pipefail

ios=$1
shift

# the runtime's identifier, such as com.apple.CoreSimulator.SimRuntime.iOS-26-5
runtime() {
  xcrun simctl list runtimes -j | python3 -c '
import json, sys
ios = sys.argv[1]
for runtime in json.load(sys.stdin)["runtimes"]:
    if runtime["platform"] == "iOS" and runtime["isAvailable"] \
            and (runtime["version"] == ios or runtime["version"].startswith(ios + ".")):
        print(runtime["identifier"])
        break
' "$ios"
}

found=$(runtime)
if [ -z "$found" ]; then
  echo "downloading iOS $ios"
  xcodebuild -downloadPlatform iOS -buildVersion "$ios"
  found=$(runtime)
fi
if [ -z "$found" ]; then
  echo "error: no iOS $ios simulator, even after downloading it" >&2
  exit 1
fi

# A just-downloaded runtime builds its shared cache on first use, and remounts
# while it does: booted simulators shut down and its devices vanish for a while.
# Built here, before anything runs on it. Quick when the cache is there.
xcrun simctl runtime dyld_shared_cache update "$found"

have=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print("\n".join(device["name"] for device in json.load(sys.stdin)["devices"].get(sys.argv[1], [])))
' "$found")

for device in "$@"; do
  if grep -qxF "$device" <<<"$have"; then
    echo "$device on iOS $ios is there"
    exit 0
  fi
  # a device type too new for this iOS is refused: then the next one
  if xcrun simctl create "$device" "$device" "$found" >/dev/null 2>&1; then
    echo "made $device on iOS $ios"
    exit 0
  fi
done

echo "error: none of $* runs iOS $ios" >&2
exit 1
