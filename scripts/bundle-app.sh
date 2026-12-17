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
# App icon: Resources/AppIcon.icns is generated from assets/AppIcon-1024.png.
ICON_SRC="$ROOT_DIR/Resources/AppIcon.icns"
[ -f "$ICON_SRC" ] || { echo "Missing app icon: $ICON_SRC" >&2; exit 1; }
for res in "$ROOT_DIR/Resources/"*; do
  [ -e "$res" ] || continue
  [ "$(basename "$res")" = "Info.plist" ] && continue
  cp -R "$res" "$CONTENTS_DIR/Resources/"
done
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$CONTENTS_DIR/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$CONTENTS_DIR/Info.plist"
if [ -n "${LUMI_APP_VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $LUMI_APP_VERSION" "$CONTENTS_DIR/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $LUMI_APP_VERSION" "$CONTENTS_DIR/Info.plist"
fi
chmod +x "$MACOS_DIR/LumiLite"
# Signing: a fixed identity keeps the Keychain "Always Allow" grant across rebuilds.
# LUMI_CODESIGN_IDENTITY wins; else a local "LumiLite Dev" cert (scripts/setup-dev-cert.sh); else ad-hoc.
SIGN_IDENTITY="${LUMI_CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
  IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  case "$IDENTITIES" in
    *'"LumiLite Dev"'*) SIGN_IDENTITY="LumiLite Dev" ;;
  esac
fi
SIGN_ARG="${SIGN_IDENTITY:--}"
# Sign inside-out (nested bundles/libraries, main executable, then .app) instead of deprecated --deep.
while IFS= read -r -d '' nested; do
  codesign --force --sign "$SIGN_ARG" "$nested"
done < <(find "$CONTENTS_DIR" -depth \( -name "*.framework" -o -name "*.dylib" -o -name "*.so" -o -name "*.xpc" -o -name "*.appex" -o -name "*.app" \) -print0)
codesign --force --sign "$SIGN_ARG" "$MACOS_DIR/LumiLite"
codesign --force --sign "$SIGN_ARG" "$APP_DIR"
if [ -n "$SIGN_IDENTITY" ]; then
  echo "Signed with: $SIGN_IDENTITY"
else
  echo "Note: ad-hoc signed; Keychain may ask again after each rebuild (run scripts/setup-dev-cert.sh once to stop that)."
fi

echo "Bundled: $APP_DIR"
