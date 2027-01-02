#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
# A build takes 600 MB and is useless once the IPA is ready.
# Xcode may still be writing there for a moment.
trap 'rm -rf "$out" 2>/dev/null || { sleep 3; rm -rf "$out"; }' EXIT
xcodebuild -project Beam.xcodeproj -scheme Beam -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$out/build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir "$out/Payload"
ditto "$out/build/Build/Products/Release-iphoneos/Beam.app" "$out/Payload/Beam.app"
test -x "$out/Payload/Beam.app/Beam"
test -x "$out/Payload/Beam.app/PlugIns/BeamWidgets.appex/BeamWidgets"
test -s "$out/Payload/Beam.app/Assets.car"
name=$(python3 Tests/stamp_build.py "$out/Payload/Beam.app")
echo "Сборка $name"
(cd "$out" && zip -qry Beam.ipa Payload/Beam.app)
unzip -tq "$out/Beam.ipa"
python3 Tests/verify_ipa.py "$out/Beam.ipa"
cp "$out/Beam.ipa" Beam.ipa
echo "IPA в папке проекта — $PWD/Beam.ipa"
if [[ "$(uname -s)" == Darwin && "${CI:-}" != true ]]; then
  downloads="$HOME/Downloads"
  destination="$downloads/$name.ipa"
  number=1
  while [[ -e "$destination" || -L "$destination" ]]; do
    destination="$downloads/$name ($number).ipa"
    number=$((number+1))
  done
  if mkdir -p "$downloads" && cp -n "$out/Beam.ipa" "$destination"; then
    echo "Копия в Загрузках — $destination"
    open -R "$destination" || true
  else
    echo "Не удалось записать в Загрузки. Проверьте доступ Терминала к папке." >&2
    open -R "$PWD/Beam.ipa" || true
  fi
fi
