#!/bin/zsh
set -eu
cd "${0:A:h}/.."
case "${1:-test}" in
    build) action=build; configuration=Release ;;
    test) action=test; configuration=Debug ;;
    *) echo 'Usage: Scripts/check.sh [build|test]' >&2; exit 2 ;;
esac
package_options=()
if [[ -n "${MEETINGENGINE_PACKAGE_CACHE:-}" ]]; then
    package_options=(-clonedSourcePackagesDirPath "$MEETINGENGINE_PACKAGE_CACHE" -disableAutomaticPackageResolution)
fi
xcodebuild "${package_options[@]}" -project MeetingEngine.xcodeproj -scheme MeetingEngine \
    -destination 'platform=macOS,arch=arm64' -configuration "$configuration" \
    -derivedDataPath "${MEETINGENGINE_BUILD_DIR:-DerivedData}" -parallel-testing-enabled NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES "$action"
