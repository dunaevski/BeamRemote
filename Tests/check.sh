#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
xcrun swiftc Shared/House.swift Shared/BridgeClient.swift Tests/IP.swift Tests/main.swift -o "$tmp/BeamTests"
"$tmp/BeamTests"
