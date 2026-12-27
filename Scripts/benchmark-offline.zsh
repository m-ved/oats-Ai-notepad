#!/bin/zsh
# Development-only integration run. Resolve the locked development packages first.
set -eu
cd "${0:A:h}/.."
models=${1:-LocalModels}
models=${models:A}
out=${2:-$(mktemp -d -t meetingengine-asr)}
mkdir -p "$out"
out=${out:A}
fixtures="$out/fixtures"
mkdir -p "$fixtures"
function fixture {
    typeset name=$1 voice=$2 rate=$3 phrase=$4
    say -v "$voice" -r "$rate" -o "$fixtures/$name.aiff" "$phrase"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$fixtures/$name.aiff" "$fixtures/$name.wav"
}
fixture english Samantha 155 'The blue folder is on the table. Please bring it to the meeting on Monday.'
fixture indianEnglish Rishi 165 'The new office will open on Thursday. Please send the report to the team.'
fixture hindi Lekha 150 'आज हमारी बैठक सुबह दस बजे है। कृपया नई रिपोर्ट साथ लाएँ।'
fixture hinglish Lekha 160 'आज हमारी team meeting है। Please share the report कल सुबह।'
fixture fast Samantha 255 'The blue folder is on the table. Please bring it to the meeting on Monday.'

# The benchmark differs from the shipping target only in its entry point and signing.
dd="$PWD/DerivedData/OfflineBenchmark"
xcodebuild -project MeetingEngine.xcodeproj -scheme MeetingEngine -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$dd" \
    -clonedSourcePackagesDirPath "$PWD/DerivedData/SourcePackages" \
    -disableAutomaticPackageResolution ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) OFFLINE_INFERENCE_BENCHMARK' \
    EXCLUDED_SOURCE_FILE_NAMES=MeetingEngineApp.swift \
    PRODUCT_BUNDLE_IDENTIFIER=local.meetingengine.offlineprobe build > "$out/build.log" || {
        tail -60 "$out/build.log"; exit 1
    }
app="$dd/Build/Products/Release/Oats AI-Notepad.app"
# Create paths as plist values so shell metacharacters/XML in a path are harmless.
ent="$out/Probe.entitlements"
plutil -create xml1 "$ent"
plutil -insert com\\.apple\\.security\\.app-sandbox -bool YES "$ent"
key='com\.apple\.security\.temporary-exception\.files\.absolute-path\.read-only'
plutil -insert "$key" -array "$ent"
plutil -insert "$key.0" -string "$models/" "$ent"
plutil -insert "$key.1" -string "$fixtures/" "$ent"
codesign --force --sign - --entitlements "$ent" "$app"
codesign --verify --strict "$app"

for model in openai_whisper-small openai_whisper-large-v3-v20240930_turbo_632MB; do
    echo "Starting sandboxed benchmark for $model"
    "$app/Contents/MacOS/Oats AI-Notepad" "$models" "$fixtures" "$model" > "$out/$model.log" 2>&1 || {
        tail -40 "$out/$model.log"; exit 1
    }
    sed -n 's/^MEETINGENGINE_OFFLINE_REPORT //p' "$out/$model.log" > "$out/$model.json"
    test -s "$out/$model.json"
done
echo "Checking the same Small model after process restart"
"$app/Contents/MacOS/Oats AI-Notepad" "$models" "$fixtures" openai_whisper-small --restart > "$out/restart.log" 2>&1 || {
    tail -40 "$out/restart.log"; exit 1
}
sed -n 's/^MEETINGENGINE_OFFLINE_REPORT //p' "$out/restart.log" > "$out/restart.json"
test -s "$out/restart.json"
echo "Synthetic reports and fixtures: $out"
