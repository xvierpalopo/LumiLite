#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
APP_DIR="$ROOT_DIR/build/LumiLite.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

cd "$ROOT_DIR"
# shellcheck disable=SC2086
swift build -c "$CONFIG" ${SWIFT_BUILD_FLAGS:-}

# shellcheck disable=SC2086
BIN_PATH="$(swift build -c "$CONFIG" ${SWIFT_BUILD_FLAGS:-} --show-bin-path)/LumiLite"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$CONTENTS_DIR/Resources"
cp "$BIN_PATH" "$MACOS_DIR/LumiLite"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
for res in "$ROOT_DIR/Resources/"*; do
  [ -e "$res" ] || continue
  [ "$(basename "$res")" = "Info.plist" ] && continue
  cp -R "$res" "$CONTENTS_DIR/Resources/"
done
chmod +x "$MACOS_DIR/LumiLite"
codesign --force --deep --sign - "$APP_DIR"

echo "Bundled: $APP_DIR"
