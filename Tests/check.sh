#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc Shared/{House,Relay}.swift Native/ADBWire.swift Native/MiLinkWire.swift Vendor/Network/CommandNetwork/{SecondConfigurationResponse,VolumeLevel}.swift Tests/main.swift -o "$tmp/BeamTests"
"$tmp/BeamTests"
xcrun swiftc Packages/itsytv-core/Sources/ItsytvCore/Protocol/{OPACK,SiriVoice}.swift Tests/siri.swift -o "$tmp/SiriTests"
"$tmp/SiriTests"
