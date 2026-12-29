#!/bin/zsh
# A deliberately killed XCTest app host has an expected failing xcodebuild result.
# Only the freshly launched recovery test is expected to finish normally.
set -eu
cd "${0:A:h}/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/oats-host-recovery.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch/src"
git archive HEAD Sources Tests Resources MeetingEngine.xcodeproj | tar -x -C "$scratch/src"
cp Scripts/RecoveryValidation/CrashHostProbe.swift "$scratch/src/Tests/"
package_cache=${MEETINGENGINE_PACKAGE_CACHE:-$PWD/DerivedData/SourcePackages}
derived=${MEETINGENGINE_HOST_PROBE_BUILD_DIR:-$scratch/build}
cd "$scratch/src"
run_case() {
    xcodebuild -project MeetingEngine.xcodeproj -scheme MeetingEngine -configuration Debug \
        -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO \
        -clonedSourcePackagesDirPath "$package_cache" -disableAutomaticPackageResolution \
        -derivedDataPath "$derived" -resultBundlePath "$scratch/$1.xcresult" "-only-testing:MeetingEngineTests/CrashHostProbe/$1" test
}
if run_case testInterruptHostWithPendingNote > "$scratch/interrupt.log" 2>&1; then
    echo "Expected the isolated app host to terminate." >&2
    exit 1
fi
xcrun xcresulttool get test-results test-details --test-id 'CrashHostProbe/testInterruptHostWithPendingNote()' \
    --path "$scratch/testInterruptHostWithPendingNote.xcresult" > "$scratch/interrupt.json"
if [[ ! -f host-fixture/ready-to-terminate ]] || ! grep -Ei 'signal kill|signal 9|SIGKILL' "$scratch/interrupt.json" >/dev/null; then
    tail -30 "$scratch/interrupt.log" >&2
    exit 1
fi
if ! run_case testRecoverInFreshHost > "$scratch/restore.log" 2>&1; then
    tail -30 "$scratch/restore.log" >&2
    exit 1
fi
echo 'Passed: interrupted the isolated app host before its 450 ms debounce and recovered the pending draft in a fresh app host.'
