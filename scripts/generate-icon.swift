#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path> [optional-256px-png-path]\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let previewPngPath = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : nil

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

    // Soft ambient macOS Dock shadow
    NSGraphicsContext.saveGraphicsState()
    let outerShadow = NSShadow()
    outerShadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30)
    outerShadow.shadowOffset = NSSize(width: 0, height: -s * 0.018)
    outerShadow.shadowBlurRadius = s * 0.036
    outerShadow.set()
    NSColor(srgbRed: 0.11, green: 0.13, blue: 0.18, alpha: 1.0).setFill()
    bgPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Deep slate-sapphire Liquid Glass backdrop
    NSGraphicsContext.saveGraphicsState()
    bgPath.addClip()
    let bgGradient = NSGradient(
        colorsAndLocations:
            (NSColor(srgbRed: 0.155, green: 0.185, blue: 0.255, alpha: 1.0), 0.0),
            (NSColor(srgbRed: 0.102, green: 0.120, blue: 0.168, alpha: 1.0), 0.55),
            (NSColor(srgbRed: 0.070, green: 0.082, blue: 0.118, alpha: 1.0), 1.0)
    )
    bgGradient?.draw(in: squircleRect, angle: -90)

    let topSheen = NSGradient(
        starting: NSColor(srgbRed: 0.55, green: 0.74, blue: 1.0, alpha: 0.15),
        ending: NSColor(srgbRed: 0.55, green: 0.74, blue: 1.0, alpha: 0.0)
    )
    topSheen?.draw(
        fromCenter: NSPoint(x: s * 0.42, y: squircleRect.maxY * 0.98),
        radius: 0,
        toCenter: NSPoint(x: s * 0.46, y: squircleRect.maxY * 0.65),
        radius: squircleRect.width * 0.64,
        options: []
    )
    NSGraphicsContext.restoreGraphicsState()

    // Crisp Liquid Glass inner rim
    let rimRect = squircleRect.insetBy(dx: max(0.5, s * 0.005), dy: max(0.5, s * 0.005))
    let rimPath = NSBezierPath(roundedRect: rimRect, xRadius: cornerRadius - s * 0.005, yRadius: cornerRadius - s * 0.005)
    NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.18).setStroke()
    rimPath.lineWidth = max(1.0, s * 0.009)
    rimPath.stroke()

    // Elevated white document page with folded top-right dog-ear
    let paperW = s * 0.49
    let paperH = s * 0.57
    let paperX = s * 0.215
    let paperY = s * 0.21
    let fold = s * 0.115
    let pr = s * 0.052

    let pagePath = NSBezierPath()
    pagePath.move(to: NSPoint(x: paperX + pr, y: paperY))
    pagePath.line(to: NSPoint(x: paperX + paperW - pr, y: paperY))
    pagePath.appendArc(
        withCenter: NSPoint(x: paperX + paperW - pr, y: paperY + pr),
        radius: pr,
        startAngle: -90,
        endAngle: 0
    )
    pagePath.line(to: NSPoint(x: paperX + paperW, y: paperY + paperH - fold))
    pagePath.line(to: NSPoint(x: paperX + paperW - fold, y: paperY + paperH))
    pagePath.line(to: NSPoint(x: paperX + pr, y: paperY + paperH))
    pagePath.appendArc(
        withCenter: NSPoint(x: paperX + pr, y: paperY + paperH - pr),
        radius: pr,
        startAngle: 90,
        endAngle: 180
    )
    pagePath.line(to: NSPoint(x: paperX, y: paperY + pr))
    pagePath.appendArc(
        withCenter: NSPoint(x: paperX + pr, y: paperY + pr),
        radius: pr,
        startAngle: 180,
        endAngle: 270
    )
    pagePath.close()

    NSGraphicsContext.saveGraphicsState()
    let pageShadow = NSShadow()
    pageShadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.40)
    pageShadow.shadowOffset = NSSize(width: -s * 0.006, height: -s * 0.022)
    pageShadow.shadowBlurRadius = s * 0.052
    pageShadow.set()
    NSColor.white.setFill()
    pagePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    pagePath.addClip()
    let pageRect = NSRect(x: paperX, y: paperY, width: paperW, height: paperH)
    let pageGrad = NSGradient(
        starting: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        ending: NSColor(srgbRed: 0.945, green: 0.955, blue: 0.972, alpha: 1.0)
    )
    pageGrad?.draw(in: pageRect, angle: -90)

    // Folded corner flap
    let flapPath = NSBezierPath()
    flapPath.move(to: NSPoint(x: paperX + paperW - fold, y: paperY + paperH))
    flapPath.line(to: NSPoint(x: paperX + paperW - fold, y: paperY + paperH - fold + s * 0.018))
    flapPath.appendArc(
        withCenter: NSPoint(x: paperX + paperW - fold + s * 0.018, y: paperY + paperH - fold + s * 0.018),
        radius: s * 0.018,
        startAngle: 180,
        endAngle: 270
    )
    flapPath.line(to: NSPoint(x: paperX + paperW, y: paperY + paperH - fold))
    flapPath.close()
    NSColor(srgbRed: 0.84, green: 0.87, blue: 0.92, alpha: 1.0).setFill()
    flapPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Crisp electric-blue Markdown '#' glyph on the page
    let hashX = paperX + paperW * 0.165
    let hashY = paperY + paperH * 0.615
    let hashSize = s * 0.112
    let hashStroke = max(1.5, s * 0.022)
    let accentBlue = NSColor(srgbRed: 0.039, green: 0.486, blue: 0.985, alpha: 1.0)

    let hashPath = NSBezierPath()
    hashPath.lineWidth = hashStroke
    hashPath.lineCapStyle = .round
    // Two slightly slanted vertical strokes
    let slant = hashSize * 0.14
    hashPath.move(to: NSPoint(x: hashX + hashSize * 0.26, y: hashY))
    hashPath.line(to: NSPoint(x: hashX + hashSize * 0.26 + slant, y: hashY + hashSize))
    hashPath.move(to: NSPoint(x: hashX + hashSize * 0.68, y: hashY))
    hashPath.line(to: NSPoint(x: hashX + hashSize * 0.68 + slant, y: hashY + hashSize))
    // Two horizontal crossbars
    hashPath.move(to: NSPoint(x: hashX + hashSize * 0.05, y: hashY + hashSize * 0.32))
    hashPath.line(to: NSPoint(x: hashX + hashSize * 0.96, y: hashY + hashSize * 0.32))
    hashPath.move(to: NSPoint(x: hashX + hashSize * 0.12, y: hashY + hashSize * 0.68))
    hashPath.line(to: NSPoint(x: hashX + hashSize * 1.02, y: hashY + hashSize * 0.68))
    accentBlue.setStroke()
    hashPath.stroke()

    // Clean editorial text lines below '#'
    let linePadX = paperX + paperW * 0.165
    let lineMaxW = paperW * 0.67
    let lineH = max(1.4, s * 0.027)
    let lineSpecs: [(CGFloat, CGFloat, CGFloat)] = [
        (0.475, 0.88, 0.72),
        (0.375, 0.72, 0.42),
        (0.275, 0.52, 0.34)
    ]
    for (yFrac, wFrac, alpha) in lineSpecs {
        let bar = NSRect(x: linePadX, y: paperY + paperH * yFrac, width: lineMaxW * wFrac, height: lineH)
        NSColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: alpha).setFill()
        NSBezierPath(roundedRect: bar, xRadius: lineH * 0.5, yRadius: lineH * 0.5).fill()
    }

    // Sculpted angled writing stylus/pen resting diagonally at lower-right (instantly reads "Write")
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: s * 0.685, yBy: s * 0.455)
    transform.rotate(byDegrees: -38)
    transform.concat()

    let penW = s * 0.105
    let penH = s * 0.38
    let tipH = s * 0.105
    let penShadow = NSShadow()
    penShadow.shadowColor = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.38)
    penShadow.shadowOffset = NSSize(width: s * 0.012, height: -s * 0.024)
    penShadow.shadowBlurRadius = s * 0.042
    penShadow.set()

    // Unified pen silhouette for crisp shadow
    let penOutline = NSBezierPath()
    let halfW = penW * 0.5
    let bodyBottom = -penH * 0.42
    let bodyTop = penH * 0.58
    penOutline.move(to: NSPoint(x: 0, y: bodyBottom - tipH))
    penOutline.line(to: NSPoint(x: -halfW, y: bodyBottom))
    penOutline.line(to: NSPoint(x: -halfW, y: bodyTop - halfW))
    penOutline.appendArc(
        withCenter: NSPoint(x: 0, y: bodyTop - halfW),
        radius: halfW,
        startAngle: 180,
        endAngle: 0,
        clockwise: true
    )
    penOutline.line(to: NSPoint(x: halfW, y: bodyBottom))
    penOutline.close()
    NSColor(srgbRed: 0.12, green: 0.52, blue: 0.99, alpha: 1.0).setFill()
    penOutline.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Draw detailed pen layers without re-applying outer shadow
    NSGraphicsContext.saveGraphicsState()
    transform.concat()
    penOutline.addClip()

    // Metallic blue-cobalt barrel with soft cylindrical sheen
    let barrelRect = NSRect(x: -halfW, y: bodyBottom, width: penW, height: bodyTop - bodyBottom)
    let barrelGrad = NSGradient(
        colorsAndLocations:
            (NSColor(srgbRed: 0.22, green: 0.62, blue: 1.00, alpha: 1.0), 0.0),
            (NSColor(srgbRed: 0.04, green: 0.45, blue: 0.96, alpha: 1.0), 0.52),
            (NSColor(srgbRed: 0.02, green: 0.31, blue: 0.76, alpha: 1.0), 1.0)
    )
    barrelGrad?.draw(in: barrelRect, angle: 0)

    // Subtle silver collar ring
    let ringRect = NSRect(x: -halfW, y: bodyBottom, width: penW, height: s * 0.026)
    NSColor(srgbRed: 0.92, green: 0.95, blue: 0.99, alpha: 0.92).setFill()
    ringRect.fill()

    // Warm ivory wood/metal cone + dark graphite tip
    let tipCone = NSRect(x: -halfW, y: bodyBottom - tipH, width: penW, height: tipH)
    let coneGrad = NSGradient(
        starting: NSColor(srgbRed: 0.97, green: 0.97, blue: 0.99, alpha: 1.0),
        ending: NSColor(srgbRed: 0.80, green: 0.84, blue: 0.90, alpha: 1.0)
    )
    coneGrad?.draw(in: tipCone, angle: 0)

    let nibRect = NSRect(x: -halfW, y: bodyBottom - tipH, width: penW, height: tipH * 0.42)
    NSColor(srgbRed: 0.12, green: 0.14, blue: 0.19, alpha: 1.0).setFill()
    nibRect.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func run() throws -> Int32 {
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("sutto-icon-\(UUID().uuidString)")
    let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    for (px, filename) in sizes {
        guard let data = renderIcon(pixelSize: px) else {
            fputs("Failed to render \(px)px icon\n", stderr)
            return 1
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
    return process.terminationStatus
}

let exitCode = try run()
exit(exitCode)
