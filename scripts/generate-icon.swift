#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-icon-\(UUID().uuidString)")
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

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

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let size = CGFloat(pixelSize)
    let inset = size * 0.08
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = size * 0.22

    let bgPath = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.14, green: 0.16, blue: 0.20, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: -90)

    NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
    bgPath.lineWidth = max(1.0, size * 0.012)
    bgPath.stroke()

    let paperW = size * 0.46
    let paperH = size * 0.56
    let paperRect = NSRect(
        x: (size - paperW) * 0.5,
        y: (size - paperH) * 0.5,
        width: paperW,
        height: paperH
    )
    let paperPath = NSBezierPath(roundedRect: paperRect, xRadius: size * 0.05, yRadius: size * 0.05)
    NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.94, alpha: 1.0).setFill()
    paperPath.fill()

    let lineColor = NSColor(calibratedRed: 0.22, green: 0.25, blue: 0.30, alpha: 0.85)
    let accentColor = NSColor(calibratedRed: 0.20, green: 0.52, blue: 0.96, alpha: 1.0)

    let padX = paperW * 0.16
    let lineH = max(1.5, size * 0.032)
    let lineGap = size * 0.085
    let startY = paperRect.maxY - paperH * 0.28

    let widths: [CGFloat] = [0.62, 0.68, 0.54, 0.40]
    for (idx, frac) in widths.enumerated() {
        let y = startY - CGFloat(idx) * lineGap
        let bar = NSRect(x: paperRect.minX + padX, y: y, width: paperW * frac, height: lineH)
        let barPath = NSBezierPath(roundedRect: bar, xRadius: lineH * 0.5, yRadius: lineH * 0.5)
        (idx == 0 ? accentColor : lineColor).setFill()
        barPath.fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (px, filename) in sizes {
    guard let data = renderIcon(pixelSize: px) else {
        fputs("Failed to render \(px)px icon\n", stderr)
        exit(1)
    }
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputPath]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
