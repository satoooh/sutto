import Foundation

public struct SRGBColorComponents: Sendable, Equatable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public func contrastRatio(against background: SRGBColorComponents) -> Double {
        let l1 = relativeLuminance
        let l2 = background.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
}

/// Shared sRGB palette constants consumed by both `SuttoTheme` (AppKit) and automated WCAG contrast tests
/// so theme colors and contrast assertions cannot drift.
public enum SuttoPalette {
    public static let canvasLight = SRGBColorComponents(r: 1.000, g: 1.000, b: 1.000)
    public static let canvasDark = SRGBColorComponents(r: 0.118, g: 0.118, b: 0.118)

    public static let syntaxMarkerLight = SRGBColorComponents(r: 0.445, g: 0.445, b: 0.475)
    public static let syntaxMarkerLightHighContrast = SRGBColorComponents(r: 0.300, g: 0.300, b: 0.330)
    public static let syntaxMarkerDark = SRGBColorComponents(r: 0.545, g: 0.545, b: 0.575)
    public static let syntaxMarkerDarkHighContrast = SRGBColorComponents(r: 0.720, g: 0.720, b: 0.745)

    public static let primaryInkLight = SRGBColorComponents(r: 0.114, g: 0.114, b: 0.122)
    public static let primaryInkDark = SRGBColorComponents(r: 0.961, g: 0.961, b: 0.969)

    public static let secondaryInkLight = SRGBColorComponents(r: 0.431, g: 0.431, b: 0.451)
    public static let secondaryInkLightHighContrast = SRGBColorComponents(r: 0.260, g: 0.260, b: 0.280)
    public static let secondaryInkDark = SRGBColorComponents(r: 0.596, g: 0.596, b: 0.616)
    public static let secondaryInkDarkHighContrast = SRGBColorComponents(r: 0.780, g: 0.780, b: 0.800)
}
