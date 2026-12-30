#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
xcodebuild -project Beam.xcodeproj -scheme Beam -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$out/build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir "$out/Payload"
ditto "$out/build/Build/Products/Release-iphoneos/Beam.app" "$out/Payload/Beam.app"
test -x "$out/Payload/Beam.app/Beam"
test -x "$out/Payload/Beam.app/PlugIns/BeamWidgets.appex/BeamWidgets"
test -s "$out/Payload/Beam.app/Assets.car"
(cd "$out" && zip -qry Beam.ipa Payload/Beam.app)
cp "$out/Beam.ipa" Beam.ipa
unzip -tq Beam.ipa
mv "$out/Payload/Beam.app/PlugIns" "$out/PlugIns"
(cd "$out" && zip -qry Beam-Lite.ipa Payload/Beam.app)
cp "$out/Beam-Lite.ipa" Beam-Lite.ipa
unzip -tq Beam-Lite.ipa
