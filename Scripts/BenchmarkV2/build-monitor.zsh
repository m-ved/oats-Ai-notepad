#!/bin/zsh
set -eu
cd "${0:A:h}/../.."
destination=${1:-DerivedData/Phase0B12-Validated}
mkdir -p "$destination"
app="$destination/.monitor-build/Oats AI-Notepad Benchmark Monitor.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -target arm64-apple-macos14.2 Scripts/BenchmarkV2/Progress.swift -o "$app/Contents/MacOS/BenchmarkMonitor"
python3 - "$app/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as f:
    plistlib.dump({"CFBundleIdentifier":"local.meetingengine.benchmark-monitor",
        "CFBundleExecutable":"BenchmarkMonitor","CFBundlePackageType":"APPL",
        "CFBundleName":"Oats AI-Notepad Benchmark Monitor",
        "CFBundleDisplayName":"Oats AI-Notepad Benchmark Monitor","CFBundleVersion":"1",
        "CFBundleShortVersionString":"2.0","LSMinimumSystemVersion":"14.2"}, f)
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "$destination/Oats AI-Notepad Benchmark Monitor.app"
codesign --verify --strict "$destination/Oats AI-Notepad Benchmark Monitor.app"
print "$destination/Oats AI-Notepad Benchmark Monitor.app"
