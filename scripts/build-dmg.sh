#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Anvil.app"

SKIP_BUILD=false
REQUESTED_VERSION=""

for arg in "$@"; do
  case "$arg" in
    --skip-build)
      SKIP_BUILD=true
      ;;
    *)
      if [[ -z "$REQUESTED_VERSION" ]]; then
        REQUESTED_VERSION="${arg#v}"
        REQUESTED_VERSION="${REQUESTED_VERSION#V}"
      fi
      ;;
  esac
done

if [[ "$SKIP_BUILD" == "false" || ! -d "$APP_BUNDLE" ]]; then
  if [[ -n "$REQUESTED_VERSION" ]]; then
    "$ROOT_DIR/scripts/build-app.sh" "$REQUESTED_VERSION"
  else
    "$ROOT_DIR/scripts/build-app.sh"
  fi
elif [[ -n "$REQUESTED_VERSION" ]]; then
  printf '%s\n' "$REQUESTED_VERSION" > "$ROOT_DIR/VERSION"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $REQUESTED_VERSION" "$APP_BUNDLE/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $REQUESTED_VERSION" "$APP_BUNDLE/Contents/Info.plist"
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "1.0.0")"
VOL_NAME="Anvil"
OUT_DMG="$BUILD_DIR/Anvil-${VERSION}.dmg"
RW_DMG="$BUILD_DIR/Anvil-${VERSION}-rw.dmg"
STAGING_DIR="$BUILD_DIR/dmg-staging"
BG_DIR="$STAGING_DIR/.background"
MOUNT_POINT="/Volumes/$VOL_NAME"

echo "💿 Staging DMG for Anvil $VERSION..."
rm -rf "$STAGING_DIR" "$RW_DMG" "$OUT_DMG"
mkdir -p "$STAGING_DIR" "$BG_DIR"

cp -R "$APP_BUNDLE" "$STAGING_DIR/Anvil.app"
ln -s /Applications "$STAGING_DIR/Applications"

# Use Anvil's forged AppIcon as the mounted DMG volume icon
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

# Generate a clean 640x400 (@2x = 1280x800) Finder DMG background
echo "🎨 Generating DMG window background..."
swift - "$BG_DIR/background.png" <<'SWIFT'
import AppKit

let outPath = CommandLine.arguments[1]
let width = 1280
let height = 800

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = NSSize(width: 640, height: 400)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let bounds = NSRect(x: 0, y: 0, width: 640, height: 400)

// Deep forged-slate background
let bg = NSGradient(colors: [
    NSColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1.0),
    NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
])!
bg.draw(in: bounds, angle: -90)

// Subtle warm ember ambient glow in center
let glow = NSGradient(
    starting: NSColor(red: 0.94, green: 0.48, blue: 0.16, alpha: 0.14),
    ending: NSColor(red: 0.94, green: 0.48, blue: 0.16, alpha: 0.0)
)!
glow.draw(
    fromCenter: NSPoint(x: 320, y: 210), radius: 0,
    toCenter: NSPoint(x: 320, y: 210), radius: 220, options: []
)

// Clean subtle arrow between Anvil (x=180) and Applications (x=460)
let arrowY: CGFloat = 205
let shaft = NSBezierPath()
shaft.move(to: NSPoint(x: 286, y: arrowY))
shaft.line(to: NSPoint(x: 350, y: arrowY))
shaft.lineWidth = 2.5
shaft.lineCapStyle = .round
NSColor(red: 0.95, green: 0.54, blue: 0.22, alpha: 0.85).setStroke()
shaft.stroke()

let head = NSBezierPath()
head.move(to: NSPoint(x: 340, y: arrowY + 8))
head.line(to: NSPoint(x: 352, y: arrowY))
head.line(to: NSPoint(x: 340, y: arrowY - 8))
head.lineWidth = 2.5
head.lineCapStyle = .round
head.lineJoinStyle = .round
head.stroke()

// Subtle instruction text at bottom
let caption = "Drag Anvil into Applications to install"
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
    .foregroundColor: NSColor(white: 1.0, alpha: 0.55)
]
let size = caption.size(withAttributes: attrs)
caption.draw(at: NSPoint(x: (640 - size.width) / 2, y: 34), withAttributes: attrs)

NSGraphicsContext.restoreGraphicsState()

let pngData = rep.representation(using: .png, properties: [:])!
try pngData.write(to: URL(fileURLWithPath: outPath))
SWIFT

# Detach any previously mounted Anvil volume cleanly
if [[ -d "$MOUNT_POINT" ]]; then
  hdiutil detach "$MOUNT_POINT" -quiet -force || true
fi

echo "📦 Creating writable disk image..."
hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "$STAGING_DIR" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -ov "$RW_DMG" >/dev/null

echo "🪟 Styling Finder DMG layout..."
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk '/\/Volumes\//{print $1; exit}')"
sleep 1

# Enable custom volume icon if SetFile is present
if command -v SetFile >/dev/null 2>&1 && [[ -f "$MOUNT_POINT/.VolumeIcon.icns" ]]; then
  SetFile -a C "$MOUNT_POINT" || true
fi

# Configure Finder icon positions & background image (best-effort; skipped gracefully if headless)
osascript <<EOF || true
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 140, 840, 540}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 108
    set background picture of viewOptions to file ".background:background.png"
    set position of item "Anvil.app" of container window to {180, 195}
    set position of item "Applications" of container window to {460, 195}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF

sync
hdiutil detach "$DEVICE" -quiet || hdiutil detach "$MOUNT_POINT" -quiet -force

echo "🗜️ Compressing final DMG..."
hdiutil convert "$RW_DMG" \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov -o "$OUT_DMG" >/dev/null

rm -rf "$RW_DMG" "$STAGING_DIR"

DMG_SIZE="$(du -h "$OUT_DMG" | awk '{print $1}')"
SHA256="$(shasum -a 256 "$OUT_DMG" | awk '{print $1}')"
echo "✅ Built $OUT_DMG ($DMG_SIZE)"
echo "🔒 SHA-256: $SHA256"
echo "🏷️  GitHub Release tag to use: v${VERSION}"
