import AppKit
import QuartzCore

@MainActor
enum SuttoTheme {
    // Shared Light & Dark surfaces synchronized between AppKit and WKWebView
    static let canvasBackground = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.110, green: 0.114, blue: 0.125, alpha: 1.0) // #1C1D20
            : NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0) // #FFFFFF
    }

    static let elevatedSurface = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.145, green: 0.153, blue: 0.169, alpha: 1.0) // #25272B
            : NSColor(srgbRed: 0.961, green: 0.965, blue: 0.973, alpha: 1.0) // #F5F6F8
    }

    static let hairlineSeparator = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.09)
            : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.09)
    }

    static let primaryInk = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.925, green: 0.933, blue: 0.949, alpha: 1.0) // #ECEEF2
            : NSColor(srgbRed: 0.094, green: 0.098, blue: 0.110, alpha: 1.0) // #18191C
    }

    static let secondaryInk = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.631, green: 0.651, blue: 0.698, alpha: 1.0) // #A1A6B2
            : NSColor(srgbRed: 0.353, green: 0.376, blue: 0.420, alpha: 1.0) // #5A606B
    }

    static let segmentedTrack = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.075)
            : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.055)
    }

    static let segmentedPill = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.220, green: 0.231, blue: 0.255, alpha: 1.0) // #383B41
            : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    static let segmentedPillBorder = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.12)
            : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.08)
    }

    static let segmentedHoverFill = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.05)
            : NSColor(srgbRed: 0.06, green: 0.09, blue: 0.16, alpha: 0.04)
    }

    static let accentTint = NSColor(name: nil) { appearance in
        appearance.isDarkAppearance
            ? NSColor(srgbRed: 0.345, green: 0.651, blue: 1.000, alpha: 1.0) // #58A6FF
            : NSColor(srgbRed: 0.035, green: 0.412, blue: 0.855, alpha: 1.0) // #0969DA
    }

    // Emil Kowalski's custom ease-out curve: cubic-bezier(0.23, 1, 0.32, 1)
    static var easeOutTimingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
    }

    static var shouldReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

extension NSAppearance {
    var isDarkAppearance: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
