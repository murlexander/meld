import SwiftUI

extension Color {
    /// Meld's teal, for symbols, outlines and selection.
    static let meldAccent = teal(light: (0.16, 0.49, 0.47), dark: (0.28, 0.65, 0.62), contrastLight: (0.05, 0.36, 0.34), contrastDark: (0.48, 0.88, 0.84))
    /// The same teal under white text and symbols, at 4.5:1 or more in every appearance.
    static let meldFill = teal(light: (0.16, 0.49, 0.47), dark: (0.16, 0.49, 0.47), contrastLight: (0.05, 0.36, 0.34), contrastDark: (0.05, 0.36, 0.34))

    private typealias RGB = (Double, Double, Double)
    private static func teal(light: RGB, dark: RGB, contrastLight: RGB, contrastDark: RGB) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let (r, g, b): RGB
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: (r, g, b) = dark
            case .accessibilityHighContrastAqua: (r, g, b) = contrastLight
            case .accessibilityHighContrastDarkAqua: (r, g, b) = contrastDark
            default: (r, g, b) = light
            }
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        })
    }
}
