#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_NAME="CUKTECH 10 Ultra"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_STAGE="$BUILD_DIR/dmg_stage"
DMG_PATH="$BUILD_DIR/CUKTECH-10-Ultra-1.2.0.dmg"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "Compiling CuktechControl (macOS 26 Liquid Glass)..."
swiftc -O -parse-as-library \
    -framework AppKit \
    -framework SwiftUI \
    -framework CoreBluetooth \
    -framework CoreImage \
    -framework CryptoKit \
    -framework Security \
    "$PROJECT_DIR/Sources/Models.swift" \
    "$PROJECT_DIR/Sources/AppLocalization.swift" \
    "$PROJECT_DIR/Sources/MiBLECrypto.swift" \
    "$PROJECT_DIR/Sources/XiaomiCloudQR.swift" \
    "$PROJECT_DIR/Sources/CuktechBLEManager.swift" \
    "$PROJECT_DIR/Sources/ChargerFleetManager.swift" \
    "$PROJECT_DIR/Sources/GlassComponents.swift" \
    "$PROJECT_DIR/Sources/DashboardViews.swift" \
    "$PROJECT_DIR/Sources/MenuBarView.swift" \
    "$PROJECT_DIR/Sources/CuktechControlApp.swift" \
    -o "$MACOS_DIR/CuktechControl"

cp "$PROJECT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"

echo "Generating macOS 26 Liquid Glass AppIcon.icns..."
swift - "$RESOURCES_DIR/AppIcon.icns" <<'SWIFT'
import AppKit

let outPath = CommandLine.arguments[1]
let entries: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

func renderIconPNG(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = rect.width * 0.23

    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep luminous Tahoe gradient
    let bgColors = [
        NSColor(calibratedRed: 0.07, green: 0.16, blue: 0.28, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.15, alpha: 1.0).cgColor
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    // Radiant cyan liquid glow orb
    let orbColors = [
        NSColor(calibratedRed: 0.12, green: 0.80, blue: 1.0, alpha: 0.55).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.45, blue: 1.0, alpha: 0.20).cgColor,
        NSColor(calibratedRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.0).cgColor
    ] as CFArray
    let orbGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: orbColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawRadialGradient(
        orbGrad,
        startCenter: CGPoint(x: s * 0.5, y: s * 0.52),
        startRadius: s * 0.04,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.52),
        endRadius: s * 0.44,
        options: []
    )

    // Upper Liquid Glass specular sheen
    let sheenRect = CGRect(x: pad, y: s * 0.52, width: rect.width, height: rect.height * 0.52)
    let sheenColors = [
        NSColor.white.withAlphaComponent(0.28).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor
    ] as CFArray
    let sheenGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sheenColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(sheenGrad, start: CGPoint(x: s * 0.5, y: rect.maxY), end: CGPoint(x: s * 0.5, y: sheenRect.minY), options: [])

    // Inner glass rim
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.strokePath()

    // Frosted inner circular lens
    let lensR = s * 0.285
    let lensRect = CGRect(x: s * 0.5 - lensR, y: s * 0.5 - lensR, width: lensR * 2, height: lensR * 2)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.11).cgColor)
    ctx.fillEllipse(in: lensRect)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
    ctx.setLineWidth(max(1, s * 0.014))
    ctx.strokeEllipse(in: lensRect)

    // Crisp lightning bolt (CUKTECH 10 Ultra)
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: s * 0.54, y: s * 0.72))
    bolt.addLine(to: CGPoint(x: s * 0.37, y: s * 0.48))
    bolt.addLine(to: CGPoint(x: s * 0.49, y: s * 0.48))
    bolt.addLine(to: CGPoint(x: s * 0.46, y: s * 0.28))
    bolt.addLine(to: CGPoint(x: s * 0.63, y: s * 0.52))
    bolt.addLine(to: CGPoint(x: s * 0.51, y: s * 0.52))
    bolt.closeSubpath()

    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.05, color: NSColor.cyan.withAlphaComponent(0.65).cgColor)
    ctx.addPath(bolt)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var body = Data()
var pngCache: [Int: Data] = [:]
for (fourCC, px) in entries {
    let png = pngCache[px] ?? renderIconPNG(px: px)
    pngCache[px] = png
    body.append(fourCC.data(using: .ascii)!)
    var chunkLen = UInt32(8 + png.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)
try! icns.write(to: URL(fileURLWithPath: outPath))
SWIFT

echo "Signing bundle (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign -v --deep "$APP_BUNDLE"

echo "Staging macOS DMG contents..."
rm -rf "$DMG_STAGE" "$DMG_PATH"
mkdir -p "$DMG_STAGE"
cp -R "$APP_BUNDLE" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"

if [[ "${1:-}" != "--skip-dmg" ]]; then
    echo "Packaging macOS DMG installer..."
    hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$DMG_STAGE" \
        -ov \
        -format UDZO \
        "$DMG_PATH"
    rm -rf "$DMG_STAGE"
fi

echo "Build complete:"
echo "  App: $APP_BUNDLE"
echo "  DMG: $DMG_PATH"
