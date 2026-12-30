#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo 'Установи Xcode из App Store, открой его и установи поддержку iOS. Затем повтори запуск.'
  exit 1
fi
echo 'Собираю Beam.ipa для iPhone…'
bash build.sh 2>&1 | tee Beam-build.log
echo "Готово: $PWD/Beam.ipa"
open -R "$PWD/Beam.ipa"
