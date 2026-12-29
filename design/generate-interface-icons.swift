import AppKit
import Foundation

// Generates raster fallbacks for pre-iOS 13 RetroLive targets. These images are
// intended only for the Apple-platform apps in this repository.
let icons: [(fileName: String, symbolName: String)] = [
    ("RLVFlashAuto", "bolt.badge.a.fill"),
    ("RLVFlashOn", "bolt.fill"),
    ("RLVFlashOff", "bolt.slash.fill"),
    ("RLVSwitchCamera", "arrow.triangle.2.circlepath"),
    ("RLVTransfer", "square.and.arrow.up"),
    ("RLVLiveEffect", "livephoto"),
    ("RLVLiveEffectOff", "livephoto.slash")
]

let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("legacy-camera/RetroLiveCamera/Resources/InterfaceIcons", isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

func writePNG(_ canvas: NSImage, name: String, scale: Int) throws {
    guard let tiff = canvas.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Could not render \(name)")
    }
    let suffix = scale == 1 ? "" : "@\(scale)x"
    try png.write(to: outputDirectory.appendingPathComponent("\(name)\(suffix).png"))
}

for scale in 1...3 {
    let pixelSize = 24 * CGFloat(scale)
    let canvasSize = NSSize(width: pixelSize, height: pixelSize)
    // Match the original three-ring glyph in UIKit's top-left coordinate system.
    let filter = NSImage(size: canvasSize, flipped: true) { _ in
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSColor.white.setStroke()
        for center in [NSPoint(x: 12, y: 8.5), NSPoint(x: 8.5, y: 15), NSPoint(x: 15.5, y: 15)] {
            let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 4.75, y: center.y - 4.75, width: 9.5, height: 9.5))
            ring.lineWidth = 1.25
            ring.stroke()
        }
        return true
    }
    try writePNG(filter, name: "RLVFilter", scale: scale)

    for icon in icons {
        // Leave a small optical margin so wide/tall symbols are not clipped by
        // the fixed 24-point fallback canvas.
        // Balance the solid bolts with the outlined filter and Live controls.
        let pointSize: CGFloat = icon.fileName.hasPrefix("RLVFlash") ? 15.5 : 18
        let pointConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize * CGFloat(scale), weight: .semibold)
        let colorConfiguration = NSImage.SymbolConfiguration(paletteColors: [.white, .white, .white])
        guard let base = NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: nil),
              let symbol = base.withSymbolConfiguration(pointConfiguration.applying(colorConfiguration)) else {
            fatalError("SF Symbol is unavailable: \(icon.symbolName)")
        }

        let canvas = NSImage(size: canvasSize, flipped: false) { rect in
            let symbolSize = symbol.size
            let drawRect = NSRect(
                x: rect.midX - symbolSize.width / 2,
                y: rect.midY - symbolSize.height / 2,
                width: symbolSize.width,
                height: symbolSize.height
            )
            symbol.draw(in: drawRect)
            return true
        }
        try writePNG(canvas, name: icon.fileName, scale: scale)
    }
}
