#!/bin/zsh
set -eu
cd "${0:A:h}/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/oats-recovery.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
ulimit -c 0
xcrun swiftc -O -module-cache-path "$scratch/modules" Sources/Transcription/TranscriptionTypes.swift \
    Sources/Speakers/{MeetingSpeakers,SpeakerDiarization,RecordedApplicationAudio,TranscriptEcho}.swift \
    Sources/UI/MeetingDocuments.swift Sources/UI/MeetingRecovery.swift Scripts/RecoveryValidation/main.swift -o "$scratch/probe"
for scenario in force crash; do
    probe_result=0
    "$scratch/probe" "$scenario" "$scratch/$scenario" || probe_result=$?
    if [[ $scenario = force ]]; then [[ $probe_result = 137 ]]; else [[ $probe_result = 134 ]]; fi
    "$scratch/probe" verify "$scratch/$scenario"
done
if [[ ${1:-} = --profile ]]; then
    "$scratch/probe" seed-profile "$scratch/profile"
    "$scratch/probe" measure-profile "$scratch/profile"
fi
