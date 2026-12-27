#!/bin/zsh
# Phase 0B.1.1 baseline runner. Uses the production transcription path.
# Does not change decoder settings. Generated audio stays outside Git.
set -eu
cd "${0:A:h}/.."

models=${MEETINGENGINE_MODELS:-LocalModels}
models=${models:A}
bench=${MEETINGENGINE_ASR_ROOT:-$PWD/Benchmarks}
bench=${bench:A}
experiments=${1:-A,B,C,D,E1,E2,F,G,H,J}
paced_flag=${2:-}
if [[ "${paced_flag}" == "--paced" || "${paced_flag}" == "paced" ]]; then
    paced_flag=--paced
fi
derived=${MEETINGENGINE_BUILD_DIR:-$PWD/DerivedData/ASRBaseline}

if [[ ! -f "$bench/Manifests/suite.json" ]]; then
    python3 Scripts/generate-asr-fixtures.py --out "$bench"
fi

mkdir -p "$bench/Reports" "$derived"
python3 - "$bench/Reports/run-metadata.json" <<'PY'
import json, subprocess, sys
from pathlib import Path
out = Path(sys.argv[1])
def capture(cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.STDOUT).strip()
    except Exception:
        return "unknown"
payload = {
    "gitCommit": capture(["git", "rev-parse", "HEAD"]),
    "swiftVersion": capture(["xcrun", "swift", "--version"]).splitlines()[0],
}
out.write_text(json.dumps(payload, indent=2) + "\n")
PY
if [[ "${MEETINGENGINE_SKIP_BUILD:-}" != 1 ]]; then
xcodebuild -project MeetingEngine.xcodeproj -scheme MeetingEngine -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    -clonedSourcePackagesDirPath "$PWD/DerivedData/SourcePackages" \
    -disableAutomaticPackageResolution ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ASR_BASELINE_BENCHMARK' \
    EXCLUDED_SOURCE_FILE_NAMES=MeetingEngineApp.swift \
    PRODUCT_BUNDLE_IDENTIFIER=local.meetingengine.asrbaseline build > "$bench/Reports/build.log" || {
        tail -60 "$bench/Reports/build.log"; exit 1
    }
fi

app="$derived/Build/Products/Release/Oats AI-Notepad.app"
ent="$bench/Reports/Probe.entitlements"
plutil -create xml1 "$ent"
plutil -insert com\\.apple\\.security\\.app-sandbox -bool YES "$ent"
key='com\.apple\.security\.temporary-exception\.files\.absolute-path\.read-only'
plutil -insert "$key" -array "$ent"
plutil -insert "$key.0" -string "$models/" "$ent"
plutil -insert "$key.1" -string "$bench/" "$ent"
# Reports must be writable for incremental checkpoints.
write_key='com\.apple\.security\.temporary-exception\.files\.absolute-path\.read-write'
plutil -insert "$write_key" -array "$ent"
plutil -insert "$write_key.0" -string "$bench/Reports/" "$ent"
codesign --force --sign - --entitlements "$ent" "$app"
codesign --verify --strict "$app"

run_model() {
    typeset model=$1
    typeset out="$bench/Reports/${model}${paced_flag:+-paced}.json"
    echo "Starting baseline for $model experiments=$experiments ${paced_flag}"
    "$app/Contents/MacOS/Oats AI-Notepad" "$models" "$bench" "$model" \
        "$bench/Manifests/suite.json" "$out" --experiments "$experiments" --resume ${paced_flag} \
        > "$bench/Reports/${model}${paced_flag:+-paced}.log" 2>&1 || {
            tail -40 "$bench/Reports/${model}${paced_flag:+-paced}.log"; exit 1
        }
}

# One model at a time, identical fixtures.
run_model openai_whisper-small
run_model openai_whisper-large-v3-v20240930_turbo_632MB
python3 Scripts/compare-asr-results.py --root "$bench"
echo "Baseline reports: $bench/Reports"
