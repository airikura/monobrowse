import SwiftUI
import UIKit

/// Strict low-dopamine grayscale design system for Monobrowse.
/// Zero accent colors, zero badges, zero celebratory animations.
public enum MonoTheme {
    // MARK: - Core 5-Stop Grayscale Palette (PRD)

    /// Pure black (`#000000`)
    public static let black = Color(uiColor: uiBlack)
    /// Dark elevated surface (`#1C1C1E`)
    public static let surfaceDark = Color(uiColor: uiSurfaceDark)
    /// Neutral mid gray (`#8E8E93`)
    public static let midGray = Color(uiColor: uiMidGray)
    /// Light elevated surface (`#F2F2F7`)
    public static let surfaceLight = Color(uiColor: uiSurfaceLight)
    /// Pure white (`#FFFFFF`)
    public static let white = Color(uiColor: uiWhite)

    // MARK: - Adaptive Monochrome Semantic Colors

    /// Primary screen background (`#FFFFFF` Light / `#000000` Dark).
    public static let background = adaptive(light: uiWhite, dark: uiBlack)

    /// Primary foreground text and iconography (`#000000` Light / `#FFFFFF` Dark).
    public static let primaryText = adaptive(light: uiBlack, dark: uiWhite)

    /// Secondary captions, hints, and muted labels (`#8E8E93`).
    public static let secondaryText = midGray

    /// Grouped containers, text fields, and pills (`#F2F2F7` Light / `#1C1C1E` Dark).
    public static let surface = adaptive(light: uiSurfaceLight, dark: uiSurfaceDark)

    /// Crisp monochrome hairline borders.
    public static let hairlineBorder = adaptive(
        light: uiMidGray.withAlphaComponent(0.35),
        dark: uiMidGray.withAlphaComponent(0.35)
    )

    /// High-contrast monochrome button fill (`#000000` Light / `#FFFFFF` Dark).
    public static let buttonBackground = adaptive(light: uiBlack, dark: uiWhite)

    /// High-contrast monochrome button label (`#FFFFFF` Light / `#000000` Dark).
    public static let buttonForeground = adaptive(light: uiWhite, dark: uiBlack)

    /// Subtle inverted status surface for calm monochrome warnings.
    public static let warningSurface = adaptive(light: uiBlack, dark: uiWhite)

    /// Text on `warningSurface`.
    public static let warningForeground = adaptive(light: uiWhite, dark: uiBlack)

    // MARK: - Typography

    /// Monospace timer typography for top status pills and budget counters.
    public static let timerFont: Font = .system(.caption, design: .monospaced).monospacedDigit()

    /// Slightly larger monospace typography for banners and settings readouts.
    public static let timerBodyFont: Font = .system(.footnote, design: .monospaced).monospacedDigit()

    // MARK: - Layout Metrics

    public static let cornerRadius: CGFloat = 10
    public static let pillCornerRadius: CGFloat = 8
    public static let horizontalPadding: CGFloat = 20

    // MARK: - Private UIColor Primitives

    private static let uiBlack = UIColor(red: 0x00 / 255.0, green: 0x00 / 255.0, blue: 0x00 / 255.0, alpha: 1.0)
    private static let uiSurfaceDark = UIColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
    private static let uiMidGray = UIColor(red: 0x8E / 255.0, green: 0x8E / 255.0, blue: 0x93 / 255.0, alpha: 1.0)
    private static let uiSurfaceLight = UIColor(red: 0xF2 / 255.0, green: 0xF2 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0)
    private static let uiWhite = UIColor(red: 0xFF / 255.0, green: 0xFF / 255.0, blue: 0xFF / 255.0, alpha: 1.0)

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traitCollection in
            traitCollection.userInterfaceStyle == .dark ? dark : light
        })
    }
}
