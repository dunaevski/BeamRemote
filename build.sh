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
unzip -tq "$out/Beam.ipa"
python3 Tests/verify_ipa.py "$out/Beam.ipa"
cp "$out/Beam.ipa" Beam.ipa
