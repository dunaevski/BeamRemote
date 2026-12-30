#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
xcrun swiftc Shared/House.swift Tests/main.swift -o "$tmp/BeamTests"
"$tmp/BeamTests"
