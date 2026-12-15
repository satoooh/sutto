#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path> [optional-256px-png-path]\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let previewPngPath = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil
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
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = nsCtx
    nsCtx.imageInterpolation = .high
    nsCtx.shouldAntialias = true

    let s = CGFloat(pixelSize)
    let inset = s * 0.095
    let squircleRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = squircleRect.width * 0.2237
    let bgPath = NSBezierPath(roundedRect: squircleRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Subtle outer ambient drop shadow matching macOS HIG icon grid
    NSGraphicsContext.saveGraphicsState()
    let outerShadow = NSShadow()
    outerShadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.34)
    outerShadow.shadowOffset = NSSize(width: 0, height: -s * 0.018)
    outerShadow.shadowBlurRadius = s * 0.036
    outerShadow.set()
    NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0).setFill()
    bgPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Refined graphite-slate backdrop with soft top-lit depth
    NSGraphicsContext.saveGraphicsState()
    bgPath.addClip()
    let bgGradient = NSGradient(
        colorsAndLocations:
            (NSColor(srgbRed: 0.175, green: 0.190, blue: 0.225, alpha: 1.0), 0.0),
            (NSColor(srgbRed: 0.115, green: 0.125, blue: 0.152, alpha: 1.0), 0.55),
            (NSColor(srgbRed: 0.082, green: 0.089, blue: 0.112, alpha: 1.0), 1.0)
    )
    bgGradient?.draw(in: squircleRect, angle: -90)

    // Subtle radial top highlight for tactile glass-slate polish
    let topGlow = NSGradient(
        starting: NSColor(srgbRed: 0.45, green: 0.62, blue: 1.0, alpha: 0.10),
        ending: NSColor(srgbRed: 0.45, green: 0.62, blue: 1.0, alpha: 0.0)
    )
    topGlow?.draw(
        fromCenter: NSPoint(x: s * 0.5, y: squircleRect.maxY * 0.96),
        radius: 0,
        toCenter: NSPoint(x: s * 0.5, y: squircleRect.maxY * 0.68),
        radius: squircleRect.width * 0.58,
        options: []
    )
    NSGraphicsContext.restoreGraphicsState()

    // Inner specular rim stroke
    let rimRect = squircleRect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004))
    let rimPath = NSBezierPath(roundedRect: rimRect, xRadius: cornerRadius - s * 0.004, yRadius: cornerRadius - s * 0.004)
    NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.13).setStroke()
    rimPath.lineWidth = max(1.0, s * 0.008)
    rimPath.stroke()

    // Crisp lifted paper sheet (slightly wider proportion echoing Sutto's clean page)
    let paperW = s * 0.48
    let paperH = s * 0.56
    let paperRect = NSRect(
        x: (s - paperW) * 0.5,
        y: (s - paperH) * 0.5 - s * 0.006,
        width: paperW,
        height: paperH
    )
    let paperRadius = s * 0.064
    let paperPath = NSBezierPath(roundedRect: paperRect, xRadius: paperRadius, yRadius: paperRadius)

    NSGraphicsContext.saveGraphicsState()
    let paperShadow = NSShadow()
    paperShadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42)
    paperShadow.shadowOffset = NSSize(width: 0, height: -s * 0.022)
    paperShadow.shadowBlurRadius = s * 0.055
    paperShadow.set()
    NSColor(srgbRed: 0.985, green: 0.988, blue: 0.992, alpha: 1.0).setFill()
    paperPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Paper vertical micro-gradient + delicate hairline edge
    NSGraphicsContext.saveGraphicsState()
    paperPath.addClip()
    let paperGradient = NSGradient(
        starting: NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0),
        ending: NSColor(srgbRed: 0.945, green: 0.952, blue: 0.964, alpha: 1.0)
    )
    paperGradient?.draw(in: paperRect, angle: -90)

    // Subtle right-half tint suggesting Split View / Read mode at a glance
    let splitRect = NSRect(x: paperRect.midX, y: paperRect.minY, width: paperRect.width * 0.5, height: paperRect.height)
    NSColor(srgbRed: 0.05, green: 0.10, blue: 0.22, alpha: 0.032).setFill()
    splitRect.fill()

    let creasePath = NSBezierPath()
    creasePath.move(to: NSPoint(x: paperRect.midX, y: paperRect.minY + paperH * 0.08))
    creasePath.line(to: NSPoint(x: paperRect.midX, y: paperRect.maxY - paperH * 0.08))
    NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.06).setStroke()
    creasePath.lineWidth = max(1.0, s * 0.005)
    creasePath.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // Signature typography strokes + glowing vertical caret ("開いて、すぐ書く。")
    let padX = paperW * 0.155
    let contentW = paperW - padX * 2
    let topY = paperRect.maxY - paperH * 0.245

    // Caret bar (Sutto's signature electric macOS blue)
    let caretW = max(1.6, s * 0.024)
    let caretH = max(5.0, s * 0.088)
    let caretRect = NSRect(
        x: paperRect.minX + padX,
        y: topY - caretH * 0.34,
        width: caretW,
        height: caretH
    )
    let caretPath = NSBezierPath(roundedRect: caretRect, xRadius: caretW * 0.5, yRadius: caretW * 0.5)
    NSGraphicsContext.saveGraphicsState()
    let caretGlow = NSShadow()
    caretGlow.shadowColor = NSColor(srgbRed: 0.05, green: 0.48, blue: 0.98, alpha: 0.45)
    caretGlow.shadowOffset = .zero
    caretGlow.shadowBlurRadius = s * 0.022
    caretGlow.set()
    NSColor(srgbRed: 0.039, green: 0.467, blue: 0.965, alpha: 1.0).setFill()
    caretPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Heading stroke beside the caret
    let headH = max(1.6, s * 0.034)
    let headStartX = caretRect.maxX + s * 0.024
    let headW = contentW - (headStartX - (paperRect.minX + padX)) * 1.15
    let headRect = NSRect(x: headStartX, y: topY - headH * 0.12, width: max(2, headW), height: headH)
    NSColor(srgbRed: 0.11, green: 0.125, blue: 0.155, alpha: 0.92).setFill()
    NSBezierPath(roundedRect: headRect, xRadius: headH * 0.5, yRadius: headH * 0.5).fill()

    // Clean body lines below
    let lineH = max(1.2, s * 0.025)
    let lineGap = s * 0.078
    let bodyFracs: [(CGFloat, CGFloat)] = [
        (0.92, 0.52),
        (0.76, 0.42),
        (0.84, 0.42),
        (0.54, 0.32)
    ]
    for (idx, item) in bodyFracs.enumerated() {
        let y = topY - s * 0.115 - CGFloat(idx) * lineGap
        let bar = NSRect(x: paperRect.minX + padX, y: y, width: contentW * item.0, height: lineH)
        NSColor(srgbRed: 0.15, green: 0.17, blue: 0.21, alpha: item.1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: lineH * 0.5, yRadius: lineH * 0.5).fill()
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
    if px == 256, filename == "icon_256x256.png", let previewPngPath {
        let previewURL = URL(fileURLWithPath: previewPngPath)
        try FileManager.default.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: previewURL)
    }
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputPath]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
