#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Anvil.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
VERSION_FILE="$ROOT_DIR/VERSION"

if [[ -n "${1:-}" ]]; then
  APP_VERSION="${1#v}"
  APP_VERSION="${APP_VERSION#V}"
  printf '%s\n' "$APP_VERSION" > "$VERSION_FILE"
elif [[ -f "$VERSION_FILE" ]]; then
  APP_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
  APP_VERSION="${APP_VERSION#v}"
else
  APP_VERSION="1.0.0"
  printf '%s\n' "$APP_VERSION" > "$VERSION_FILE"
fi

echo "🔨 Building Anvil v${APP_VERSION} (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/Anvil"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "❌ Compiled binary not found at $BIN_PATH"
  exit 1
fi

echo "📦 Assembling Anvil.app..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Anvil"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Anvil</string>
    <key>CFBundleExecutable</key>
    <string>Anvil</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>app.anvil.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Anvil</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

echo "🎨 Generating AppIcon.icns..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]

func renderIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(size)
    let inset = s * 0.08
    let cardRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = cardRect.width * 0.225

    // Background squircle with dark forged steel gradient
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    let bgGradient = NSGradient(colors: [
        NSColor(red: 0.16, green: 0.17, blue: 0.20, alpha: 1.0),
        NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
    ])!
    bgGradient.draw(in: bgPath, angle: -90)

    // Subtle ember glow from beneath the anvil
    NSGraphicsContext.current?.saveGraphicsState()
    bgPath.addClip()
    let glow = NSGradient(starting: NSColor(red: 0.95, green: 0.45, blue: 0.12, alpha: 0.36),
                          ending: NSColor(red: 0.95, green: 0.45, blue: 0.12, alpha: 0.0))!
    glow.draw(fromCenter: NSPoint(x: s * 0.5, y: s * 0.22), radius: 0,
              toCenter: NSPoint(x: s * 0.5, y: s * 0.28), radius: s * 0.46, options: [])
    NSGraphicsContext.current?.restoreGraphicsState()

    // Crisp rim highlight
    NSColor(white: 1.0, alpha: 0.14).setStroke()
    bgPath.lineWidth = max(1, s * 0.012)
    bgPath.stroke()

    // Geometric Anvil silhouette in molten amber gradient
    let anvil = NSBezierPath()
    // Top face & horn (left-pointing horn, flat table, heel)
    anvil.move(to: NSPoint(x: s * 0.17, y: s * 0.63))
    anvil.line(to: NSPoint(x: s * 0.80, y: s * 0.63))
    anvil.line(to: NSPoint(x: s * 0.80, y: s * 0.50))
    anvil.curve(to: NSPoint(x: s * 0.66, y: s * 0.42),
                controlPoint1: NSPoint(x: s * 0.74, y: s * 0.48),
                controlPoint2: NSPoint(x: s * 0.68, y: s * 0.46))
    // Waist right
    anvil.line(to: NSPoint(x: s * 0.73, y: s * 0.27))
    anvil.line(to: NSPoint(x: s * 0.29, y: s * 0.27))
    // Waist left
    anvil.line(to: NSPoint(x: s * 0.37, y: s * 0.43))
    // Horn underside curve
    anvil.curve(to: NSPoint(x: s * 0.17, y: s * 0.63),
                controlPoint1: NSPoint(x: s * 0.25, y: s * 0.46),
                controlPoint2: NSPoint(x: s * 0.17, y: s * 0.55))
    anvil.close()

    let emberGradient = NSGradient(colors: [
        NSColor(red: 1.00, green: 0.68, blue: 0.28, alpha: 1.0),
        NSColor(red: 0.90, green: 0.41, blue: 0.12, alpha: 1.0),
        NSColor(red: 0.72, green: 0.26, blue: 0.08, alpha: 1.0)
    ])!
    emberGradient.draw(in: anvil, angle: -85)

    // Metallic top-edge sheen on the anvil face
    let sheen = NSBezierPath()
    sheen.move(to: NSPoint(x: s * 0.20, y: s * 0.62))
    sheen.line(to: NSPoint(x: s * 0.79, y: s * 0.62))
    NSColor(white: 1.0, alpha: 0.45).setStroke()
    sheen.lineWidth = max(1, s * 0.015)
    sheen.lineCapStyle = .round
    sheen.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let rep = renderIcon(size: px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

if [[ -d "$ROOT_DIR/Resources/LauncherIcons" ]]; then
  mkdir -p "$RESOURCES_DIR/LauncherIcons"
  cp -R "$ROOT_DIR/Resources/LauncherIcons/"* "$RESOURCES_DIR/LauncherIcons/"
fi

if [[ -f "$ROOT_DIR/Sources/AnvilDockIcon/AnvilDockIcon.m" ]]; then
  echo "🧩 Building universal libAnvilDockIcon.dylib..."
  clang -fobjc-arc -dynamiclib -O2 \
    -arch x86_64 -arch arm64 \
    -mmacosx-version-min=14.0 \
    -framework Foundation -framework CoreGraphics \
    -install_name "@rpath/libAnvilDockIcon.dylib" \
    "$ROOT_DIR/Sources/AnvilDockIcon/AnvilDockIcon.m" \
    -o "$RESOURCES_DIR/libAnvilDockIcon.dylib"
fi

echo "🔏 Ad-hoc signing Anvil.app..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ Built $APP_BUNDLE"
