#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
tools="${BUILD_TOOLS:-$sdk/build-tools/35.0.0}"
jar="${ANDROID_JAR:-$sdk/platforms/android-35/android.jar}"
out=$(mktemp -d)
mkdir "$out/classes"
"$tools/aapt2" compile --dir res -o "$out/res.zip"
"$tools/aapt2" link -I "$jar" --manifest AndroidManifest.xml -o "$out/base.apk" "$out/res.zip"
if [ -n "${ECJ:-}" ]; then
 java -jar "$ECJ" -1.8 -proc:none -encoding UTF-8 -classpath "$jar" -d "$out/classes" src/*.java
else
 javac -source 8 -target 8 -encoding UTF-8 -classpath "$jar" -d "$out/classes" src/*.java
fi
"$tools/d8" --min-api 26 --lib "$jar" --output "$out" "$out"/classes/local/beam/bridge/*.class
(cd "$out" && zip -q base.apk classes.dex)
"$tools/zipalign" -f 4 "$out/base.apk" "$out/aligned.apk"
umask 077
key="${BEAM_ANDROID_KEY:-$HOME/.beam/helper.jks}"
mkdir -p "$(dirname "$key")"
if [ ! -f "$key" ]; then
 openssl rand -hex 32 > "$key.pass"
 keytool -genkeypair -keystore "$key" -storepass:file "$key.pass" -keyalg RSA -keysize 3072 -validity 7300 -alias beam -dname CN=Beam
fi
"$tools/apksigner" sign --ks "$key" --ks-pass "file:$key.pass" --out BeamTV.apk "$out/aligned.apk"
"$tools/apksigner" verify --verbose BeamTV.apk
