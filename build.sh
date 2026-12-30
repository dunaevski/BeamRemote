#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash prepare.sh
out=$(mktemp -d)
xcodebuild -project Beam.xcodeproj -target Beam -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO SYMROOT="$out/products" OBJROOT="$out/obj" CONFIGURATION_BUILD_DIR="$out/Payload" build
test -x "$out/Payload/Beam.app/Beam"
test -s "$out/Payload/Beam.app/client.p12"
test -s "$out/Payload/Beam.app/client.der"
(cd "$out" && zip -qry Beam.ipa Payload/Beam.app)
cp "$out/Beam.ipa" Beam.ipa
unzip -tq Beam.ipa
