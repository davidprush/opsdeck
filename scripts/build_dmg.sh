#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT_REAL="$(cd "$ROOT_DIR" && pwd -P)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/OpsDeck.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="${OPSDECK_DMG_OUT:-$DIST_DIR/OpsDeck-2.0.6.dmg}"

BUILD_FLAGS=(
  -Xcc "-ffile-prefix-map=$ROOT_DIR=."
  -Xcxx "-ffile-prefix-map=$ROOT_DIR=."
  -Xswiftc -file-prefix-map -Xswiftc "$ROOT_DIR=."
  -Xswiftc -debug-prefix-map -Xswiftc "$ROOT_DIR=."
  -Xcc "-ffile-prefix-map=$ROOT_DIR/.build/checkouts=deps"
  -Xcxx "-ffile-prefix-map=$ROOT_DIR/.build/checkouts=deps"
  -Xswiftc -file-prefix-map -Xswiftc "$ROOT_DIR/.build/checkouts=deps"
  -Xswiftc -debug-prefix-map -Xswiftc "$ROOT_DIR/.build/checkouts=deps"
  -Xcc "-ffile-prefix-map=$HOME=."
  -Xcxx "-ffile-prefix-map=$HOME=."
  -Xswiftc -file-prefix-map -Xswiftc "$HOME=."
  -Xswiftc -debug-prefix-map -Xswiftc "$HOME=."
)
if [ "$ROOT_REAL" != "$ROOT_DIR" ]; then
  BUILD_FLAGS+=(
    -Xcc "-ffile-prefix-map=$ROOT_REAL=."
    -Xcxx "-ffile-prefix-map=$ROOT_REAL=."
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT_REAL=."
    -Xswiftc -debug-prefix-map -Xswiftc "$ROOT_REAL=."
    -Xcc "-ffile-prefix-map=$ROOT_REAL/.build/checkouts=deps"
    -Xcxx "-ffile-prefix-map=$ROOT_REAL/.build/checkouts=deps"
    -Xswiftc -file-prefix-map -Xswiftc "$ROOT_REAL/.build/checkouts=deps"
    -Xswiftc -debug-prefix-map -Xswiftc "$ROOT_REAL/.build/checkouts=deps"
  )
fi

echo "=== Building standalone native mlx-swift OpsDeck release binary (-j 2 to respect swap cap) ==="
cd "$ROOT_DIR"
swift build -c release -j 2 "${BUILD_FLAGS[@]}" --product OpsDeckApp
swift build -c release -j 2 "${BUILD_FLAGS[@]}" --product opsdeckctl

BIN_DIR="$(swift build -c release --show-bin-path)"
rm -rf "$APP_DIR" "$DMG_STAGING" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/OpsDeckApp" "$APP_DIR/Contents/MacOS/OpsDeck"
cp "$BIN_DIR/opsdeckctl" "$APP_DIR/Contents/MacOS/opsdeckctl"
chmod +x "$APP_DIR/Contents/MacOS/OpsDeck" "$APP_DIR/Contents/MacOS/opsdeckctl"

echo "=== Stripping local debug symbols from release binaries ==="
strip -S -x "$APP_DIR/Contents/MacOS/OpsDeck" "$APP_DIR/Contents/MacOS/opsdeckctl"

echo "=== Bundling native mlx-swift Metal shader library (mlx.metallib / Cmlx bundle) ==="
METALLIB_FOUND=0
for bundle in "$BIN_DIR"/mlx-swift_Cmlx.bundle "$BIN_DIR"/*.bundle; do
  if [ -d "$bundle" ]; then
    cp -R "$bundle" "$APP_DIR/Contents/Resources/"
    cp -R "$bundle" "$APP_DIR/Contents/MacOS/"
    echo "Bundled resource bundle: $(basename "$bundle")"
  fi
done

METALLIB_SRC="$(find "$BIN_DIR" "$ROOT_DIR/.build" -maxdepth 6 \( -name "mlx.metallib" -o -name "default.metallib" \) -type f 2>/dev/null | head -n 1 || true)"
if [ -n "$METALLIB_SRC" ] && [ -f "$METALLIB_SRC" ]; then
  cp "$METALLIB_SRC" "$APP_DIR/Contents/Resources/mlx.metallib"
  cp "$METALLIB_SRC" "$APP_DIR/Contents/MacOS/mlx.metallib"
  METALLIB_FOUND=1
  echo "Bundled mlx.metallib from: $METALLIB_SRC ($(ls -lh "$METALLIB_SRC" | awk '{print $5}'))"
fi

if [ "$METALLIB_FOUND" -eq 0 ]; then
  echo "ERROR: mlx.metallib / default.metallib was not found in $BIN_DIR or .build!" >&2
  exit 1
fi

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>OpsDeck</string>
    <key>CFBundleExecutable</key>
    <string>OpsDeck</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.opsdeck.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>OpsDeck</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.6</string>
    <key>CFBundleVersion</key>
    <string>208</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>OpsDeck discovers and pairs nearby Apple Silicon Macs over Thunderbolt, Ethernet, or Wi-Fi using 6-digit codes checked against each Mac's signed identity key.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_opsdeck._tcp</string>
    </array>
</dict>
</plist>
PLIST

echo "=== Bundling OpsDeck macOS 27 app icon (Icon Composer AppIcon + icns fallback) ==="
ICON_SRC="$ROOT_DIR/Resources/Icons"
ICON_COMPILE_DIR="$DIST_DIR/icon-compile"
rm -rf "$ICON_COMPILE_DIR"
mkdir -p "$ICON_COMPILE_DIR"

if xcrun actool "$ICON_SRC/AppIcon.icon" \
    --compile "$ICON_COMPILE_DIR" \
    --output-format human-readable-text \
    --output-partial-info-plist "$ICON_COMPILE_DIR/partial.plist" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --minimum-deployment-target 15.0 \
    --platform macosx \
    2>&1; then
  cp "$ICON_COMPILE_DIR/Assets.car" "$ICON_SRC/Assets.car"
  cp "$ICON_COMPILE_DIR/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
  echo "Compiled fresh Assets.car via actool"
elif [ -s "$ICON_SRC/Assets.car" ]; then
  cp "$ICON_SRC/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
  echo "Using precompiled Assets.car"
else
  echo "ERROR: Assets.car is missing or empty" >&2
  exit 1
fi

cp "$ICON_SRC/OpsDeck.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
if [ ! -s "$APP_DIR/Contents/Resources/AppIcon.icns" ]; then
  echo "ERROR: AppIcon.icns is missing or empty" >&2
  exit 1
fi
echo "Bundled AppIcon.icns ($(ls -lh "$APP_DIR/Contents/Resources/AppIcon.icns" | awk '{print $5}'))"

echo "=== Bundling LICENSE, NOTICE and LICENSES into OpsDeck.app ==="
LIC_DIR="$APP_DIR/Contents/Resources/Licenses"
rm -rf "$LIC_DIR"
mkdir -p "$LIC_DIR/LICENSES"
cp "$ROOT_DIR/LICENSE" "$LIC_DIR/LICENSE"
cp "$ROOT_DIR/NOTICE" "$LIC_DIR/NOTICE"
cp -R "$ROOT_DIR/LICENSES/." "$LIC_DIR/LICENSES/"
chmod 755 "$LIC_DIR" "$LIC_DIR/LICENSES"
find "$LIC_DIR" -type f -exec chmod 644 {} +
if [ ! -s "$LIC_DIR/LICENSE" ] || [ ! -s "$LIC_DIR/NOTICE" ]; then
  echo "ERROR: LICENSE or NOTICE missing from app bundle" >&2
  exit 1
fi

echo "=== Ad-hoc codesigning OpsDeck.app (zero password prompts) ==="
codesign --force --sign - --identifier com.opsdeck.ctl "$APP_DIR/Contents/MacOS/opsdeckctl"
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "=== Creating drag-to-Applications OpsDeck.dmg ==="
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "$DMG_STAGING/OpsDeck.app"
ln -s /Applications "$DMG_STAGING/Applications"

hdiutil create \
    -volname "OpsDeck" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

chmod 644 "$DMG_PATH"
(cd "$(dirname "$DMG_PATH")" && shasum -a 256 "$(basename "$DMG_PATH")") | tee "$DMG_PATH.sha256"
chmod 644 "$DMG_PATH.sha256"
ls -lh "$DMG_PATH"
