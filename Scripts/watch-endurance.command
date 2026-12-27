#!/bin/zsh
set -eu
cd "${0:A:h}/.."
mkdir -p DerivedData/Monitor
swiftc -module-cache-path "$PWD/DerivedData/Monitor/cache" Scripts/watch-endurance.swift -o DerivedData/Monitor/EnduranceMonitor
exec DerivedData/Monitor/EnduranceMonitor "$PWD/Benchmarks/Reports" "$@"
