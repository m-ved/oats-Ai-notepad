#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-build}"
JOBS="${UI_BUILD_JOBS:-2}"

# Strictly isolated DerivedData inside MeetingEngine-UI only.
DERIVED="$ROOT/DerivedData"

case "$MODE" in
  build)
    nice -n 10 xcodebuild \
      -project "$ROOT/MeetingEngineUIPreview.xcodeproj" \
      -scheme MeetingEngineUIPreview \
      -configuration Release \
      -derivedDataPath "$DERIVED" \
      -jobs "$JOBS" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
      build
    ;;
  debug)
    nice -n 10 xcodebuild \
      -project "$ROOT/MeetingEngineUIPreview.xcodeproj" \
      -scheme MeetingEngineUIPreview \
      -configuration Debug \
      -derivedDataPath "$DERIVED" \
      -jobs "$JOBS" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
      build
    ;;
  test)
    nice -n 10 xcodebuild \
      -project "$ROOT/MeetingEngineUIPreview.xcodeproj" \
      -scheme MeetingEngineUIPreview \
      -configuration Debug \
      -derivedDataPath "$DERIVED" \
      -jobs "$JOBS" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
      test
    ;;
  *)
    echo "Usage: $0 [build|debug|test]"
    exit 1
    ;;
esac
