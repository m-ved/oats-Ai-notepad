#!/bin/zsh
# Use a new build tree and grant this developer probe only its local input/output paths.
set -eu
cd "${0:A:h}/../.."
if (( $# != 3 )); then
  print -u2 'Usage: build-probe.zsh NEW_BUILD_DIR MODEL_DIR RUN_DIR'
  exit 2
fi
derived=${1:A}
models=${2:A}
runpath=${3:A}
[[ ! -e $derived && -d $models && $runpath != / ]] || exit 2
mkdir -p "$derived" "$runpath"
xcodebuild -project MeetingEngine.xcodeproj -scheme MeetingEngine -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
  -clonedSourcePackagesDirPath "${MEETINGENGINE_PACKAGE_CACHE:-$PWD/DerivedData/SourcePackages}" \
  -disableAutomaticPackageResolution 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ASR_OBSERVABILITY' \
  EXCLUDED_SOURCE_FILE_NAMES=MeetingEngineApp.swift ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
app="$derived/Build/Products/Release/Oats AI-Notepad.app"
python3 - "$derived/probe.plist" "$models/" "$runpath/" <<'PY'
import plistlib,sys
with open(sys.argv[1], "xb") as f:
    plistlib.dump({"com.apple.security.app-sandbox": True,
        "com.apple.security.temporary-exception.files.absolute-path.read-only": [sys.argv[2]],
        "com.apple.security.temporary-exception.files.absolute-path.read-write": [sys.argv[3]]}, f)
PY
codesign --force --sign - --entitlements "$derived/probe.plist" "$app"
codesign --verify --strict "$app"
print "$app/Contents/MacOS/Oats AI-Notepad"
