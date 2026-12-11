import SwiftUI

/// sRGB components (0...1) for one theme token, kept as raw values so
/// tests can pin the ported palette without rendering.
public struct RGBAColor: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
        a = alpha
    }

    public var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    public var hexValue: UInt32 {
        let ri = UInt32((r * 255).rounded())
        let gi = UInt32((g * 255).rounded())
        let bi = UInt32((b * 255).rounded())
        return (ri << 16) | (gi << 8) | bi
    }
}

/// Port of the `:root` / `.dark` CSS variables from src/index.css
/// (oklch converted to sRGB; neutrals follow the standard ramp).
public struct AppPalette: Sendable {
    public var background: RGBAColor
    public var foreground: RGBAColor
    public var card: RGBAColor
    public var cardForeground: RGBAColor
    public var popover: RGBAColor
    public var popoverForeground: RGBAColor
    public var primary: RGBAColor
    public var primaryForeground: RGBAColor
    public var secondary: RGBAColor
    public var secondaryForeground: RGBAColor
    public var muted: RGBAColor
    public var mutedForeground: RGBAColor
    public var accent: RGBAColor
    public var accentForeground: RGBAColor
    public var border: RGBAColor
    public var input: RGBAColor
    public var ring: RGBAColor
    public var destructive: RGBAColor
    public var sidebar: RGBAColor
    public var sidebarForeground: RGBAColor
    public var sidebarPrimary: RGBAColor
    public var sidebarPrimaryForeground: RGBAColor
    public var sidebarAccent: RGBAColor
    public var sidebarAccentForeground: RGBAColor
    public var sidebarBorder: RGBAColor
    public var sidebarRing: RGBAColor

    public static let light = AppPalette(
        background: RGBAColor(hex: 0xFFFFFF),
        foreground: RGBAColor(hex: 0x0A0A0A),
        card: RGBAColor(hex: 0xFFFFFF),
        cardForeground: RGBAColor(hex: 0x0A0A0A),
        popover: RGBAColor(hex: 0xFFFFFF),
        popoverForeground: RGBAColor(hex: 0x0A0A0A),
        primary: RGBAColor(hex: 0x171717),
        primaryForeground: RGBAColor(hex: 0xFAFAFA),
        secondary: RGBAColor(hex: 0xF5F5F5),
        secondaryForeground: RGBAColor(hex: 0x171717),
        muted: RGBAColor(hex: 0xF5F5F5),
        mutedForeground: RGBAColor(hex: 0x737373),
        accent: RGBAColor(hex: 0xF5F5F5),
        accentForeground: RGBAColor(hex: 0x171717),
        border: RGBAColor(hex: 0xE5E5E5),
        input: RGBAColor(hex: 0xE5E5E5),
        ring: RGBAColor(hex: 0xA1A1A1),
        destructive: RGBAColor(hex: 0xE7000B),
        sidebar: RGBAColor(hex: 0xFAFAFA),
        sidebarForeground: RGBAColor(hex: 0x0A0A0A),
        sidebarPrimary: RGBAColor(hex: 0x171717),
        sidebarPrimaryForeground: RGBAColor(hex: 0xFAFAFA),
        sidebarAccent: RGBAColor(hex: 0xF5F5F5),
        sidebarAccentForeground: RGBAColor(hex: 0x171717),
        sidebarBorder: RGBAColor(hex: 0xE5E5E5),
        sidebarRing: RGBAColor(hex: 0xA1A1A1),
    )

    public static let dark = AppPalette(
        background: RGBAColor(hex: 0x0C0D0F),
        foreground: RGBAColor(hex: 0xFAFAFA),
        card: RGBAColor(hex: 0x161719),
        cardForeground: RGBAColor(hex: 0xFAFAFA),
        popover: RGBAColor(hex: 0x161719),
        popoverForeground: RGBAColor(hex: 0xFAFAFA),
        primary: RGBAColor(hex: 0xE5E5E5),
        primaryForeground: RGBAColor(hex: 0x171717),
        secondary: RGBAColor(hex: 0x252629),
        secondaryForeground: RGBAColor(hex: 0xFAFAFA),
        muted: RGBAColor(hex: 0x252629),
        mutedForeground: RGBAColor(hex: 0xA1A1A1),
        accent: RGBAColor(hex: 0x252629),
        accentForeground: RGBAColor(hex: 0xFAFAFA),
        border: RGBAColor(hex: 0xFFFFFF, alpha: 0.12),
        input: RGBAColor(hex: 0xFFFFFF, alpha: 0.15),
        ring: RGBAColor(hex: 0x737373),
        destructive: RGBAColor(hex: 0xFF6467),
        sidebar: RGBAColor(hex: 0x101214),
        sidebarForeground: RGBAColor(hex: 0xFAFAFA),
        sidebarPrimary: RGBAColor(hex: 0x1447E6),
        sidebarPrimaryForeground: RGBAColor(hex: 0xFAFAFA),
        sidebarAccent: RGBAColor(hex: 0x1E1F22),
        sidebarAccentForeground: RGBAColor(hex: 0xFAFAFA),
        sidebarBorder: RGBAColor(hex: 0xFFFFFF, alpha: 0.10),
        sidebarRing: RGBAColor(hex: 0x737373),
    )

    public static func resolve(_ scheme: ColorScheme) -> AppPalette {
        scheme == .dark ? dark : light
    }
}

public enum ThemeMode: String, CaseIterable {
    case system
    case light
    case dark

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension Font {
    /// JetBrains Mono is the app-wide font (sans and mono alike), matching
    /// the Tauri build's `--font-sans`/`--font-mono` setup.
    public static func appFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        // PostScript name of the variable font's default instance; the
        // family name ("JetBrains Mono") does not resolve reliably for
        // variable fonts via Font.custom on macOS.
        Font.custom("JetBrainsMono-Regular", size: size).weight(weight)
    }

    public static func monoFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        appFont(size: size, weight: weight)
    }
}
