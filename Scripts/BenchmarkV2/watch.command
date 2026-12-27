#!/bin/zsh
set -eu
root=${0:A:h}/../..
monitor="$root/DerivedData/Phase0B12-Validated/Oats AI-Notepad Benchmark Monitor.app/Contents/MacOS/BenchmarkMonitor"
if [[ -x "$monitor" ]]; then
    exec "$monitor" "$@"
fi
exec swift "${0:A:h}/Progress.swift" "$@"
