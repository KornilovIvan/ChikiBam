#!/bin/bash
#
# Ставит официальный тулчейн Swift 6.0.3 в ~/Library/Developer/Toolchains.
# Не требует Xcode, Apple ID и sudo. Нужен для `swift test` (Swift Testing)
# и swift-format: в Command Line Tools их нет (XCTest без Xcode недоступен).
#
set -euo pipefail

VERSION="6.0.3"
TOOLCHAIN_DIR="$HOME/Library/Developer/Toolchains/swift-${VERSION}-RELEASE.xctoolchain"
URL="https://download.swift.org/swift-${VERSION}-release/xcode/swift-${VERSION}-RELEASE/swift-${VERSION}-RELEASE-osx.pkg"
PKG="/tmp/swift-${VERSION}-RELEASE-osx.pkg"
EXPAND="/tmp/swift-${VERSION}-pkg"

if [[ -x "$TOOLCHAIN_DIR/usr/bin/swift" ]]; then
  echo "Уже установлено: $TOOLCHAIN_DIR"
  "$TOOLCHAIN_DIR/usr/bin/swift" --version
  exit 0
fi

echo "==> Скачивание $URL"
curl -L --fail -o "$PKG" "$URL"

echo "==> Распаковка"
rm -rf "$EXPAND"
pkgutil --expand-full "$PKG" "$EXPAND"

echo "==> Установка в $TOOLCHAIN_DIR"
mkdir -p "$HOME/Library/Developer/Toolchains"
mv "$EXPAND/swift-${VERSION}-RELEASE-osx-package.pkg/Payload" "$TOOLCHAIN_DIR"

rm -rf "$EXPAND" "$PKG"

"$TOOLCHAIN_DIR/usr/bin/swift" --version
echo "==> Готово. Путь к компилятору: $TOOLCHAIN_DIR/usr/bin"
