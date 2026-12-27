#!/bin/bash
#
# Собирает ChikiBam.app из SwiftPM-пакета без Xcode.
# Использование:
#   scripts/build.sh [--debug|--release] [--universal] [--no-sign]
#   SIGN_IDENTITY="ChikiBam Dev" scripts/build.sh --release --universal
#
#   --debug       отладочная сборка (по умолчанию)
#   --release     оптимизированная сборка
#   --universal   arm64 + x86_64, склейка через lipo
#   --no-sign     не подписывать бандл
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ChikiBam"
BUNDLE_ID="com.chikibam.app"
MIN_MACOS="14.2"

CONFIGURATION="debug"
UNIVERSAL=0
SIGN=1
SIGN_IDENTITY="${SIGN_IDENTITY:--}" # "-" = ad-hoc

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug) CONFIGURATION="debug" ;;
    --release) CONFIGURATION="release" ;;
    --universal) UNIVERSAL=1 ;;
    --no-sign) SIGN=0 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "build.sh: неизвестный аргумент: $1" >&2; exit 1 ;;
  esac
  shift
done

BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

# Предпочитаем тулчейн из ~/Library/Developer/Toolchains (его ставит скрипт scripts/install-swift.sh),
# иначе — swift из PATH.
if [[ -z "${SWIFT:-}" ]]; then
  for t in "$HOME"/Library/Developer/Toolchains/*.xctoolchain/usr/bin/swift; do
    [[ -x "$t" ]] && SWIFT="$t"
  done
  SWIFT="${SWIFT:-swift}"
fi

echo "==> Компилятор: $("$SWIFT" --version | head -1)"

cd "$ROOT"

if [[ $UNIVERSAL -eq 1 ]]; then
  echo "==> ChikiBam: сборка ($CONFIGURATION, universal)"
  for triple in "arm64-apple-macosx$MIN_MACOS" "x86_64-apple-macosx$MIN_MACOS"; do
    "$SWIFT" build -c "$CONFIGURATION" --product "$APP_NAME" --triple "$triple"
  done
  ARM_BIN="$("$SWIFT" build -c "$CONFIGURATION" --triple "arm64-apple-macosx$MIN_MACOS" --show-bin-path)/$APP_NAME"
  X86_BIN="$("$SWIFT" build -c "$CONFIGURATION" --triple "x86_64-apple-macosx$MIN_MACOS" --show-bin-path)/$APP_NAME"
  mkdir -p "$BUILD_DIR"
  STAGE_BIN="$BUILD_DIR/$APP_NAME.universal"
  lipo -create "$ARM_BIN" "$X86_BIN" -output "$STAGE_BIN"
  lipo -info "$STAGE_BIN"
else
  echo "==> ChikiBam: сборка ($CONFIGURATION, $(uname -m))"
  "$SWIFT" build -c "$CONFIGURATION" --product "$APP_NAME"
  STAGE_BIN="$("$SWIFT" build -c "$CONFIGURATION" --show-bin-path)/$APP_NAME"
fi

echo "==> Бандл: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$STAGE_BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  echo "build.sh: нет Resources/AppIcon.icns (сгенерируйте: python3 scripts/make-icon.py)" >&2
fi

if [[ $SIGN -eq 1 ]]; then
  echo "==> Подпись: $SIGN_IDENTITY (hardened runtime)"
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --identifier "$BUNDLE_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  echo "==> Подпись пропущена (--no-sign)"
fi

echo "==> Готово: $APP"
