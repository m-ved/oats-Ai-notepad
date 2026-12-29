#!/bin/zsh
# Offline speaker benchmark. Usage: Scripts/SpeakerProbe/run.sh [model folder] [--long | --real]
# Builds the app's adapter with the pinned SpeakerKit source. Never downloads.
set -eu
cd "${0:A:h}/../.."
D=DerivedData/SpeakerProbe
P=${SPEAKER_PRODUCTS:-DerivedData/Build/Products/Release}
K=${MEETINGENGINE_PACKAGE_CACHE:-DerivedData/SourcePackages}/checkouts/argmax-oss-swift
R=a2e6e622cb6d26dda8df9f3182bd72575432e655
mkdir -p "$D"
[[ $(git -C "$K" rev-parse HEAD) == $R && -z $(git -C "$K" status --porcelain) ]] || { echo "Unexpected or modified Argmax source"; exit 1; }
[[ -f $P/WhisperKit.o && -f $P/ArgmaxCore.o ]] || { echo "Run Scripts/check.sh build first, or set SPEAKER_PRODUCTS"; exit 1; }
flags=(-module-cache-path "$D/cache" -target arm64-apple-macos14.2 -I "$P" -O -whole-module-optimization)
stamp="$R $(xcrun swiftc --version 2>/dev/null | head -1) $(shasum "$P/WhisperKit.o" "$P/ArgmaxCore.o" | shasum)"
if [[ ! -f $D/SpeakerKit.o || "$(cat "$D/stamp" 2>/dev/null)" != "$stamp" ]]; then
    xcrun swiftc "${flags[@]}" -module-name SpeakerKit -emit-module -emit-module-path "$D/SpeakerKit.swiftmodule" \
        -c "$K"/Sources/SpeakerKit/**/*.swift -o "$D/SpeakerKit.o"
    print -r -- "$stamp" > "$D/stamp"
fi
xcrun swiftc "${flags[@]}" -I "$D" -parse-as-library -module-name SpeakerProbe \
    Sources/Transcription/TranscriptionTypes.swift Sources/Speakers/*.swift Scripts/SpeakerProbe/Probe.swift \
    "$D/SpeakerKit.o" "$P/WhisperKit.o" "$P/ArgmaxCore.o" -o "$D/probe"
python3 Scripts/SpeakerProbe/test_score.py
python3 Scripts/SpeakerProbe/benchmark.py "$D" "${1:-LocalModels/SpeakerKit}" "${@:2}"
