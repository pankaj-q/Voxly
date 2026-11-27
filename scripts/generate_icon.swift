import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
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

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let corner = CGFloat(px) * 0.22
    let bgPath = NSBezierPath(roundedRect: rect.insetBy(dx: CGFloat(px) * 0.04, dy: CGFloat(px) * 0.04), xRadius: corner, yRadius: corner)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.16, alpha: 1.0),
        NSColor(calibratedRed: 0.16, green: 0.12, blue: 0.28, alpha: 1.0)
    ])!
    gradient.draw(in: bgPath, angle: -45)

    // Subtle border
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    bgPath.lineWidth = max(1.0, CGFloat(px) * 0.015)
    bgPath.stroke()

    // Draw 5 crisp waveform bars
    let heights: [CGFloat] = [0.22, 0.44, 0.62, 0.44, 0.22]
    let barWidth = CGFloat(px) * 0.075
    let spacing = CGFloat(px) * 0.055
    let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * spacing
    let startX = (CGFloat(px) - totalWidth) / 2.0

    for (idx, hRatio) in heights.enumerated() {
        let barHeight = CGFloat(px) * hRatio
        let x = startX + CGFloat(idx) * (barWidth + spacing)
        let y = (CGFloat(px) - barHeight) / 2.0
        let barRect = NSRect(x: x, y: y, width: barWidth, height: barHeight)
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barWidth / 2, yRadius: barWidth / 2)

        if idx == 2 {
            NSColor(calibratedRed: 0.48, green: 0.67, blue: 1.0, alpha: 1.0).setFill()
        } else {
            NSColor(calibratedWhite: 1.0, alpha: 0.92).setFill()
        }
        barPath.fill()
    }

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: outputDir.appendingPathComponent(filename))
    }
}
