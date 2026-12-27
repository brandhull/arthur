import SwiftUI
import ArthurKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum Theme {
    /// Brandon's preferred base color — used for "Arthur", buttons, and the
    /// Tasks/Daily Note section headings in light mode, and (via
    /// darkNavyBackground below) the "Navy" dark-mode background option.
    /// Matches Bits' navy exactly, for consistency across Brandon's apps.
    static let baseColor = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x14 / 255) // #101014

    /// Light mode background: a very light grey, not pure white.
    static let lightBackground = Color(red: 0.953, green: 0.953, blue: 0.961) // ~#F3F3F5

    /// Dark mode background — Navy (Brandon compared it live against a
    /// Charcoal candidate via Settings; Navy won and Charcoal was removed).
    static let darkNavyBackground = baseColor

    /// Dark mode heading/button text — a light grey, not pure white, per
    /// Brandon's request. #D3D3D3 (211/255 each channel) — matched to the
    /// text color he settled on in Maverick's own recent readability pass.
    static let darkText = Color(red: 211.0 / 255.0, green: 211.0 / 255.0, blue: 211.0 / 255.0)

    static let accentBright = Color(red: 0.357, green: 0.608, blue: 1.0)   // #5B9BFF, still used for the checkbox fill
    /// The most subtle of the three blues in the app icon (#36568A) — fill for buttons.
    static let buttonBlue = Color(red: 0x36 / 255, green: 0x56 / 255, blue: 0x8A / 255)
    static let accentDim    = Color(red: 0.18, green: 0.30, blue: 0.47)

    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkNavyBackground : lightBackground
    }

    /// Resolves Config.appearance against the live system scheme — shared by
    /// every sheet (Settings, Add Task, Add Note, Quick Capture) so each can
    /// apply the same Theme.background(...)/preferredColorScheme(...) pairing
    /// AgendaView uses, instead of falling back to the generic system sheet
    /// background (which is what made Navy vs. Charcoal look identical in
    /// Settings — it was never reading darkStyle at all).
    static func effectiveScheme(appearance: AppearanceMode, system: ColorScheme) -> ColorScheme {
        switch appearance {
        case .system: return system
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Primary text/button color: baseColor in light mode, light grey in dark
    /// mode (never pure white/black at either end).
    static func primary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkText : baseColor
    }

    /// Concrete secondary/placeholder text color — NOT the same as
    /// `.foregroundStyle(.secondary)`. That's SwiftUI's *hierarchical*
    /// `.secondary` token, which tints relative to whatever ancestor
    /// `.foregroundStyle` is active rather than resolving to an absolute
    /// color. Quick Capture and Add Note's outer containers set
    /// `.foregroundStyle(Theme.primary(...))`, so a plain `.secondary`
    /// placeholder inside them came out visibly tinted navy-grey instead
    /// of the neutral system grey Tasks/Daily Note's placeholders show
    /// (their `.secondary` isn't nested under that override). Use this
    /// concrete color for any placeholder text so it matches everywhere
    /// regardless of ancestor styling — same fix pattern as
    /// `Color.primary` vs the hierarchical `.primary` token earlier.
    static func secondaryText(_ scheme: ColorScheme) -> Color {
        #if os(iOS)
        return Color(UIColor.secondaryLabel)
        #else
        return Color(NSColor.secondaryLabelColor)
        #endif
    }

    /// A dark neutral used only as the selected-pill fill/text pairing below
    /// — not a page background option (that's darkNavyBackground alone now).
    static let darkNeutral = Color(red: 0.11, green: 0.11, blue: 0.12)

    /// Selected-filter pill colors — explicitly not the system accent blue
    /// (Brandon: "I don't want that blue, even if it was from Bits"). Dark
    /// mode: light grey fill, dark neutral text. Light mode: dark neutral
    /// fill, light grey text — the inverse of the mode's own
    /// background/text pairing.
    static func selectedFilterBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkText : darkNeutral
    }
    static func selectedFilterForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkNeutral : darkText
    }

    static func inputFontSize() -> CGFloat {
        #if os(macOS)
        return 14
        #else
        return 20
        #endif
    }

    /// Height of the pill buttons.
    static func controlHeight() -> CGFloat {
        34
    }

    static let borderOpacity: Double = 0.2
    static let borderWidth: CGFloat = 0.5

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkNeutral : .white
    }
    static let cornerRadius: CGFloat = 10
}
