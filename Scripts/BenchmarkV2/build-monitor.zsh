#!/bin/zsh
set -eu
cd "${0:A:h}/../.."
destination=${1:-DerivedData/Phase0B12-Validated}
mkdir -p "$destination"
app="$destination/.monitor-build/MeetingEngine Benchmark Monitor.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.2 Scripts/BenchmarkV2/Progress.swift -o "$app/Contents/MacOS/BenchmarkMonitor"
python3 - "$app/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"CFBundleIdentifier":"local.meetingengine.benchmark-monitor",
        "CFBundleExecutable":"BenchmarkMonitor","CFBundlePackageType":"APPL",
        "CFBundleName":"MeetingEngine Benchmark Monitor","CFBundleVersion":"1",
        "CFBundleShortVersionString":"2.0","LSMinimumSystemVersion":"14.2"}, f)
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "$destination/MeetingEngine Benchmark Monitor.app"
codesign --verify --strict "$destination/MeetingEngine Benchmark Monitor.app"
print "$destination/MeetingEngine Benchmark Monitor.app"
