#!/usr/bin/env bash
# Build a macOS DMG for the current host architecture.
#
# The bundled engine is a single-architecture PyInstaller binary, so the DMG is
# named for the host architecture even though the Flutter app may be universal.
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="$(awk -F'[+ ]' '/^version:/{print $2; exit}' pubspec.yaml)"
if [ -z "$VERSION" ]; then
  echo "Cannot read version from pubspec.yaml" >&2
  exit 1
fi

HOST_ARCH="$(uname -m)"
case "$HOST_ARCH" in
  arm64) DMG_ARCH="arm64" ;;
  x86_64) DMG_ARCH="x86_64" ;;
  *)
    echo "Unsupported macOS architecture: $HOST_ARCH" >&2
    exit 1
    ;;
esac

if [ "${SKIP_ENGINE:-0}" != "1" ]; then
  ./scripts/build_engine.sh
fi

if [ "${SKIP_FLUTTER:-0}" != "1" ]; then
  flutter pub get
  flutter build macos --release
fi

APP="build/macos/Build/Products/Release/OpenNote.app"
if [ ! -d "$APP" ]; then
  echo "Missing app bundle: $APP" >&2
  exit 1
fi

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [ "$APP_VERSION" != "$VERSION" ]; then
  echo "Version mismatch: pubspec=$VERSION app=$APP_VERSION" >&2
  exit 1
fi

# Optional Developer ID signing. Without it the DMG still builds, but Gatekeeper
# will show the usual "unidentified developer" warning on other Macs.
if [ -n "${MACOS_SIGN_IDENTITY:-}" ]; then
  echo "Signing with identity: $MACOS_SIGN_IDENTITY"
  codesign --force --deep --options runtime --timestamp \
    --sign "$MACOS_SIGN_IDENTITY" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
fi

mkdir -p dist
DMG="dist/OpenNote-v${VERSION}-mac_${DMG_ARCH}.dmg"
rm -f "$DMG"

if command -v create-dmg >/dev/null 2>&1; then
  # Finder window bounds include the ~28pt titlebar. 680x528 therefore leaves a
  # 680x500 content area for dmg_bg.png (1360x1000 at 144dpi, i.e. 680x500pt).
  args=(
    --volname "OpenNote ${VERSION}"
    --window-size 680 528
    --window-pos 200 120
    --icon-size 100
    --icon "OpenNote.app" 180 230
    --app-drop-link 500 230
    --hide-extension "OpenNote.app"
  )
  background=""
  if [ -n "${DMG_BACKGROUND:-}" ]; then
    background="$DMG_BACKGROUND"
  elif [ -f build_assets/dmg_bg.png ]; then
    background="build_assets/dmg_bg.png"
  elif [ -f build_assets/dmg_bg.jpg ]; then
    background="build_assets/dmg_bg.jpg"
  fi
  if [ -n "$background" ]; then
    args+=(--background "$background")
  fi
  if [ -f build_assets/license.rtf ]; then
    args+=(--eula build_assets/license.rtf)
  fi
  if ! create-dmg "${args[@]}" "$DMG" "$APP"; then
    echo "create-dmg failed; falling back to hdiutil" >&2
    rm -f "$DMG"
    hdiutil create \
      -volname "OpenNote ${VERSION}" \
      -srcfolder "$APP" \
      -ov -format UDZO \
      "$DMG"
  fi
else
  echo "create-dmg not found; falling back to a plain hdiutil DMG" >&2
  hdiutil create \
    -volname "OpenNote ${VERSION}" \
    -srcfolder "$APP" \
    -ov -format UDZO \
    "$DMG"
fi

if [ ! -f "$DMG" ]; then
  echo "DMG was not created" >&2
  exit 1
fi
echo "Built $DMG"
