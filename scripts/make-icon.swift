import AppKit
import Foundation

let dimension = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: dimension,
    pixelsHigh: dimension,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Could not create bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

let canvas = NSRect(x: 0, y: 0, width: dimension, height: dimension)
let plate = NSBezierPath(
    roundedRect: canvas.insetBy(dx: 20, dy: 20),
    xRadius: 210,
    yRadius: 210
)

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.16, green: 0.52, blue: 0.98, alpha: 1),
    NSColor(srgbRed: 0.02, green: 0.16, blue: 0.40, alpha: 1)
])
gradient?.draw(in: plate, angle: -90)

NSColor.white.withAlphaComponent(0.18).setStroke()
plate.lineWidth = 10
plate.stroke()

if let base = NSImage(systemSymbolName: "battery.75percent", accessibilityDescription: nil) {
    let palette = NSImage.SymbolConfiguration(paletteColors: [.white])
    let sizing = NSImage.SymbolConfiguration(pointSize: 520, weight: .semibold)
    let configuration = sizing.applying(palette)
    let symbol = base.withSymbolConfiguration(configuration) ?? base

    let width: CGFloat = 600
    let height: CGFloat = width / 2.2
    let rect = NSRect(
        x: (CGFloat(dimension) - width) / 2,
        y: (CGFloat(dimension) - height) / 2,
        width: width,
        height: height
    )
    symbol.draw(in: rect)
}

NSGraphicsContext.restoreGraphicsState()

let directory = URL(fileURLWithPath: "build", isDirectory: true)
try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not encode PNG\n", stderr)
    exit(1)
}
try png.write(to: directory.appendingPathComponent("icon-1024.png"))
print("Wrote build/icon-1024.png")
