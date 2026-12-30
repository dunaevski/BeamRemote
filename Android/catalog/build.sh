#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
tools="${BUILD_TOOLS:-$sdk/build-tools/35.0.0}"
jar="${ANDROID_JAR:-$sdk/platforms/android-35/android.jar}"
out=$(mktemp -d)
if [ -n "${ECJ:-}" ]; then
  java -jar "$ECJ" -1.8 -proc:none -encoding UTF-8 -classpath "$jar" -d "$out" BeamCatalog.java
else
  javac -source 8 -target 8 -encoding UTF-8 -classpath "$jar" -d "$out" BeamCatalog.java
fi
"$tools/d8" --min-api 26 --lib "$jar" --output "$out" "$out/BeamCatalog.class"
cp "$out/classes.dex" BeamCatalog.dex
