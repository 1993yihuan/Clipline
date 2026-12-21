// Generates the Tendedero macOS app icon from assets/app-icon-source.png,
// clipped to the standard 824pt rounded-rect icon grid with a soft warm shadow.
// Usage: swift scripts/make-icon.swift [out.png]
import AppKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"

let scriptURL = URL(fileURLWithPath: #filePath).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let sourceURL = repoRoot.appendingPathComponent("assets/app-icon-source.png")

guard FileManager.default.fileExists(atPath: sourceURL.path) else {
    fail("Error: Icon source not found at \(sourceURL.path)")
}
guard let sourceImage = NSImage(contentsOf: sourceURL),
      let sourceCG = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("Error: Failed to load valid image from \(sourceURL.path)")
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fail("Error: Failed to allocate bitmap image representation")
}

NSGraphicsContext.saveGraphicsState()
guard let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
    fail("Error: Failed to create graphics context")
}
NSGraphicsContext.current = graphicsContext
let ctx = graphicsContext.cgContext
ctx.interpolationQuality = .high

func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

// Body, following the macOS icon grid: 824pt square, 100pt margin.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

// Soft warm drop shadow suitable for light paper-toned artwork.
ctx.saveGState()
let shadow = NSShadow()
shadow.shadowColor = srgb(64, 52, 40, 0.24)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
srgb(247, 244, 235).setFill()
shape.fill()
ctx.restoreGState()

// Draw source artwork clipped to the rounded-rect icon body.
ctx.saveGState()
shape.addClip()

let srcWidth = CGFloat(sourceCG.width)
let srcHeight = CGFloat(sourceCG.height)
// Gentle 5% centered crop improves Dock/16px legibility while preserving generous margins around the rope knots.
let cropFraction: CGFloat = 0.05
let cropSquare = min(srcWidth, srcHeight) * (1 - 2 * cropFraction)
let cropRect = CGRect(
    x: (srcWidth - cropSquare) / 2,
    y: (srcHeight - cropSquare) / 2,
    width: cropSquare,
    height: cropSquare
)
if let croppedCG = sourceCG.cropping(to: cropRect) {
    ctx.draw(croppedCG, in: body)
} else {
    ctx.draw(sourceCG, in: body)
}

// Subtle warm inner top-lit rim and gentle edge definition for light backgrounds.
let innerHighlight = NSBezierPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), xRadius: 183.5, yRadius: 183.5)
innerHighlight.lineWidth = 3
srgb(255, 253, 248, 0.55).setStroke()
innerHighlight.stroke()

shape.lineWidth = 2
srgb(148, 134, 114, 0.20).setStroke()
shape.stroke()

ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fail("Error: Failed to encode PNG data")
}
do {
    try pngData.write(to: URL(fileURLWithPath: out))
} catch {
    fail("Error: Failed to write icon to \(out): \(error.localizedDescription)")
}
