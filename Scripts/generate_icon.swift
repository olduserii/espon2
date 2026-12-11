import AppKit
import Foundation

let fm = FileManager.default
let assetsDir = "Resources/Assets.xcassets"
let iconDir = "\(assetsDir)/AppIcon.appiconset"
let accentDir = "\(assetsDir)/AccentColor.colorset"

try fm.createDirectory(atPath: iconDir, withIntermediateDirectories: true)
try fm.createDirectory(atPath: accentDir, withIntermediateDirectories: true)

let rootJSON = """
{
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try rootJSON.write(toFile: "\(assetsDir)/Contents.json", atomically: true, encoding: .utf8)

let accentJSON = """
{
  "colors" : [
    {
      "color" : {
        "color-space" : "srgb",
        "components" : {
          "alpha" : "1.000",
          "blue" : "0.950",
          "green" : "0.470",
          "red" : "0.060"
        }
      },
      "idiom" : "universal"
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try accentJSON.write(toFile: "\(accentDir)/Contents.json", atomically: true, encoding: .utf8)

let iconJSON = """
{
  "images" : [
    {
      "filename" : "AppIcon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try iconJSON.write(toFile: "\(iconDir)/Contents.json", atomically: true, encoding: .utf8)

let size = 1024
guard let rep = NSBitmapImageRep(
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
) else {
    fatalError("Failed to allocate bitmap")
}

NSGraphicsContext.saveGraphicsState()
guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fatalError("Failed to create NSGraphicsContext")
}
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

let rect = CGRect(x: 0, y: 0, width: size, height: size)
let bgColors = [
    NSColor(calibratedRed: 0.04, green: 0.24, blue: 0.68, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.05, green: 0.56, blue: 0.92, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.14, green: 0.78, blue: 0.88, alpha: 1.0).cgColor
] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 0.55, 1])!
cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

// Subtle Liquid Glass specular highlight
cg.setFillColor(NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor)
cg.fillEllipse(in: CGRect(x: -140, y: 520, width: 920, height: 680))

// Top paper feed sheet
let topPaper = NSBezierPath(roundedRect: NSRect(x: 312, y: 610, width: 400, height: 220), xRadius: 36, yRadius: 36)
NSColor(calibratedWhite: 0.97, alpha: 0.95).setFill()
topPaper.fill()

// Printer body
let body = NSBezierPath(roundedRect: NSRect(x: 164, y: 310, width: 696, height: 356), xRadius: 86, yRadius: 86)
NSColor(calibratedWhite: 1.0, alpha: 0.94).setFill()
body.fill()

// Dark front slot
let slot = NSBezierPath(roundedRect: NSRect(x: 248, y: 368, width: 528, height: 64), xRadius: 32, yRadius: 32)
NSColor(calibratedRed: 0.08, green: 0.16, blue: 0.30, alpha: 0.88).setFill()
slot.fill()

// Output printed sheet
let outPaper = NSBezierPath(roundedRect: NSRect(x: 300, y: 170, width: 424, height: 230), xRadius: 34, yRadius: 34)
NSColor.white.setFill()
outPaper.fill()
NSColor(calibratedWhite: 0.0, alpha: 0.08).setStroke()
outPaper.lineWidth = 6
outPaper.stroke()

// EcoTank CMYK ink bars on printer right side
let inkColors: [NSColor] = [
    NSColor(calibratedRed: 0.05, green: 0.68, blue: 0.94, alpha: 1.0),
    NSColor(calibratedRed: 0.92, green: 0.12, blue: 0.56, alpha: 1.0),
    NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.05, alpha: 1.0),
    NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.18, alpha: 1.0)
]
for (idx, col) in inkColors.enumerated() {
    let x = 672 + idx * 34
    let tank = NSBezierPath(roundedRect: NSRect(x: x, y: 505, width: 22, height: 92), xRadius: 11, yRadius: 11)
    col.setFill()
    tank.fill()
}

// Photo stripes on output sheet
let barColors: [NSColor] = [
    NSColor(calibratedRed: 0.08, green: 0.52, blue: 0.95, alpha: 0.85),
    NSColor(calibratedRed: 0.18, green: 0.76, blue: 0.82, alpha: 0.85),
    NSColor(calibratedRed: 0.82, green: 0.88, blue: 0.94, alpha: 1.0)
]
for (idx, col) in barColors.enumerated() {
    let y = 310 - idx * 46
    let w: CGFloat = idx == 2 ? 210 : 320
    let line = NSBezierPath(roundedRect: NSRect(x: 352, y: CGFloat(y), width: w, height: 24), xRadius: 12, yRadius: 12)
    col.setFill()
    line.fill()
}

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}
try png.write(to: URL(fileURLWithPath: "\(iconDir)/AppIcon-1024.png"))
print("Generated AppIcon-1024.png and Asset Catalog successfully.")
