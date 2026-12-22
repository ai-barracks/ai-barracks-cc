import AppKit
import SwiftUI

/// v2 design tokens (resources/design/aibcc-v2-design-spec, §2): semantic
/// colors that keep their role in Dark (primary) and Light.
public enum Tokens {
    public static let work = Color(dark: 0x15171A, light: 0xFFFFFF)
    public static let panel = Color(dark: 0x1B1E22, light: 0xF6F7F8)
    public static let raised = Color(dark: 0x23272C, light: 0xFFFFFF)
    public static let line = Color(dark: 0x2D3238, light: 0xE3E6E9)
    public static let textPrimary = Color(dark: 0xE7E9EC, light: 0x1A1D21)
    public static let textSecondary = Color(dark: 0xA1A8B0, light: 0x5B636C)
    public static let textTertiary = Color(dark: 0x6B737C, light: 0x8C939B)
    public static let teal = Color(dark: 0x2EB5A5, light: 0x10877A)
    public static let orange = Color(dark: 0xF29A4A, light: 0xC2650F)
    public static let red = Color(dark: 0xEB5A5A, light: 0xC23A3A)
    public static let green = Color(dark: 0x5CC48A, light: 0x23874F)
    public static let idle = Color(dark: 0x5A6169, light: 0xAAB1B8)

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
    }

    public enum Radius {
        public static let row: CGFloat = 6
        public static let card: CGFloat = 10
    }

    public enum Motion {
        public static let transition = Animation.easeOut(duration: 0.16)
    }

    public enum Font {
        public static let body = SwiftUI.Font.system(size: 13)
        public static let bodyMedium = SwiftUI.Font.system(size: 13, weight: .medium)
        public static let meta = SwiftUI.Font.system(size: 11)
        public static let title = SwiftUI.Font.system(size: 14, weight: .semibold)
        public static let numeric = SwiftUI.Font.system(size: 11).monospacedDigit()
    }
}

extension Color {
    /// A color that follows the effective appearance (Dark / Light).
    public init(dark: UInt32, light: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    public convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
