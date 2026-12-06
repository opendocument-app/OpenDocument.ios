#!/bin/bash
# install-simulator.sh <iOS version> <device type>...
#
# Makes sure this machine has a simulator of the first of these device types that
# runs <iOS version>, downloading that iOS if it is missing, and boots it. The store pictures and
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
  # its progress line many times a second, so only the last of them
  xcodebuild -downloadPlatform iOS -buildVersion "$ios" | grep -v "%" || true
  found=$(runtime)
fi
if [ -z "$found" ]; then
  echo "error: no iOS $ios simulator, even after downloading it" >&2
  exit 1
fi

# the device's udid, if this iOS has one of that name
udid() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
for device in json.load(sys.stdin)["devices"].get(sys.argv[1], []):
    if device["name"] == sys.argv[2]:
        print(device["udid"])
        break
' "$found" "$1"
}

# Booted here rather than by the tests: an iOS just downloaded is still being set
# up for a while, and the first boot on CI ended with the simulator shut down.
boot() {
  for try in 1 2 3 4 5 6 7 8 9 10; do
    xcrun simctl boot "$1" 2>/dev/null || true
    if xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 \
        && xcrun simctl list devices | grep -F "$1" | grep -q "(Booted)"; then
      echo "booted $2 on iOS $ios"
      return 0
    fi
    echo "$2 did not boot, try $try"
    sleep 15
  done
  echo "error: $2 on iOS $ios never booted" >&2
  return 1
}

for device in "$@"; do
  made=$(udid "$device")
  if [ -n "$made" ]; then
    echo "$device on iOS $ios is there"
  # a device type too new for this iOS is refused: then the next one
  elif made=$(xcrun simctl create "$device" "$device" "$found" 2>/dev/null); then
    echo "made $device on iOS $ios"
  else
    continue
  fi
  boot "$made" "$device"
  exit
done

echo "error: none of $* runs iOS $ios" >&2
exit 1
