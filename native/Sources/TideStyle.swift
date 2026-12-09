import AppKit
import SwiftUI

enum TidePalette {
    static let coral = color(0xFF7A45)
    static let indigo = color(0x7B6CFF)
    static let green = color(0x22C493)
    static let amber = color(0xFFB020)
    static let red = color(0xFF4D5E)
    // The prototype composites its translucent dark shell over the preview canvas.
    // Use the resulting color so the macOS material behind the panel cannot shift it.
    static var background: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? rgb(0x232327)
                : rgb(0xFCFBF9).withAlphaComponent(0.96)
        })
    }
    static var card: Color { adaptive(0xFFFFFF, 0x1F2128) }
    static var surface: Color { adaptive(0xF5F4F0, 0x272A32) }
    static var tank: Color { adaptive(0xF4F3EF, 0x2A2D35) }
    static var ink: Color { adaptive(0x17191E, 0xF3F3F5) }
    static var secondary: Color { adaptive(0x5E616A, 0xA6A9B2) }
    static var tertiary: Color { adaptive(0x9A9CA3, 0x6C6F78) }
    static var line: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? rgb(0xFFFFFF).withAlphaComponent(0.07)
                : rgb(0x14161E).withAlphaComponent(0.08)
        })
    }
    static var sidebar: Color { adaptive(0xF1EFEB, 0x1B1D23) }
    static var settingsSurface: Color { adaptive(0xF6F5F2, 0x272A32) }

    static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
                blue: Double(value & 255) / 255, alpha: 1)
    }

    static func color(_ value: UInt32) -> Color { Color(nsColor: rgb(value)) }

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }

    static func statusRGB(_ remaining: Double, preferences: Preferences) -> NSColor {
        statusRGB(remaining, low: preferences.tideLowThreshold ?? 20, high: preferences.tideHighThreshold ?? 50)
    }

    static func statusRGB(_ remaining: Double, low: Double, high: Double) -> NSColor {
        rgb(remaining >= high ? 0x22C493 : remaining >= low ? 0xFFB020 : 0xFF4D5E)
    }
}

enum TideQuotaKind {
    case short, long

    var marker: Color { self == .short ? TidePalette.coral : TidePalette.indigo }

    func liquidColors(
        dark: Bool, skin: TideSkin = .tide, palette: TideLiquidPalette = .classic,
        customWaveHex: String? = nil, customTideHex: String? = nil, lowAlert: Bool = false
    ) -> (surface: Color, bottom: Color) {
        let stops: (UInt32, UInt32)
        if lowAlert {
            if skin == .mono {
                stops = dark ? (0xFF4D5E, 0xB32432) : (0xE11D48, 0xFB7185)
            } else {
                stops = (0xFF4D5E, 0xFF8A65)
            }
        } else if skin == .mono {
            switch (self, dark) {
            case (.short, false): stops = (0x262626, 0x4A4A4A)
            case (.long, false):  stops = (0x525252, 0x737373)
            case (.short, true):  stops = (0x585858, 0x323232)
            case (.long, true):   stops = (0x484848, 0x292929)
            }
        } else {
            switch palette {
            case .classic:
                stops = classicStops(dark: dark)
            case .aurora:
                stops = self == .short ? (0x00C6A7, 0x5EEAD4) : (0x3B82F6, 0x93C5FD)
            case .sunset:
                stops = self == .short ? (0xFF5E8E, 0xFDA4AF) : (0xFF9A44, 0xFCD34D)
            case .ocean:
                stops = self == .short ? (0x0EA5E9, 0x7DD3FC) : (0x4338CA, 0x818CF8)
            case .matcha:
                stops = self == .short ? (0x22C55E, 0x86EFAC) : (0x0D9488, 0x5EEAD4)
            case .custom:
                let fallback = classicStops(dark: dark)
                let hex = self == .short ? customWaveHex : customTideHex
                if let rgb = Self.parseHex(hex) {
                    let r = min(255, ((rgb >> 16) & 255) + 36)
                    let g = min(255, ((rgb >> 8) & 255) + 36)
                    let b = min(255, (rgb & 255) + 36)
                    stops = (rgb, (r << 16) | (g << 8) | b)
                } else {
                    stops = fallback
                }
            }
        }
        return (TidePalette.color(stops.0), TidePalette.color(stops.1))
    }

    private func classicStops(dark: Bool) -> (UInt32, UInt32) {
        switch (self, dark) {
        case (.short, false): (0xFF9C47, 0xFFBC85)
        case (.long, false):  (0x887BFF, 0xB5AAFF)
        case (.short, true):  (0xFF7A45, 0xE56A48)
        case (.long, true):   (0x7B6CFF, 0x5E52D6)
        }
    }

    private static func parseHex(_ hex: String?) -> UInt32? {
        guard let hex else { return nil }
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
        guard digits.utf8.count == 6, digits.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        return UInt32(digits, radix: 16)
    }
}

struct TideTheme {
    let skin: TideSkin

    var panelRadius: CGFloat {
        switch skin {
        case .tide, .glass: 22
        case .mono: 12
        case .terminal: 8
        }
    }

    var cardRadius: CGFloat {
        switch skin {
        case .tide, .glass: 18
        case .mono: 8
        case .terminal: 6
        }
    }

    var tankRadius: CGFloat {
        switch skin {
        case .tide, .glass: 24
        case .mono: 10
        case .terminal: 6
        }
    }

    var fontDesign: Font.Design { skin == .terminal ? .monospaced : .default }
    var ink: Color {
        skin == .terminal ? TidePalette.adaptive(0x112416, 0x72FF9D) : TidePalette.ink
    }
    var secondary: Color {
        skin == .terminal ? ink.opacity(0.82) : TidePalette.secondary
    }
    var tertiary: Color {
        skin == .terminal ? ink.opacity(0.68) : TidePalette.tertiary
    }
    var background: Color {
        switch skin {
        case .tide: TidePalette.background
        case .glass: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? TidePalette.rgb(0x1C202C).withAlphaComponent(0.58)
                : NSColor.white.withAlphaComponent(0.56)
        })
        case .mono: TidePalette.adaptive(0xF8F8F6, 0x111111)
        case .terminal: TidePalette.adaptive(0xF3F5EF, 0x0B110D)
        }
    }
    var card: Color {
        switch skin {
        case .tide: TidePalette.card
        case .glass: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? TidePalette.rgb(0x283146).withAlphaComponent(0.58)
                : NSColor.white.withAlphaComponent(0.68)
        })
        case .mono: TidePalette.adaptive(0xFFFFFF, 0x181818)
        case .terminal: TidePalette.adaptive(0xFAFBF7, 0x101913)
        }
    }
    var surface: Color {
        switch skin {
        case .tide: TidePalette.surface
        case .glass: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.10)
                : NSColor.white.withAlphaComponent(0.58)
        })
        case .mono: TidePalette.adaptive(0xF1F1EE, 0x222222)
        case .terminal: TidePalette.adaptive(0xE8ECE2, 0x152219)
        }
    }
    var tank: Color {
        switch skin {
        case .tide: TidePalette.tank
        case .glass: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? TidePalette.rgb(0x161D2C).withAlphaComponent(0.60)
                : NSColor.white.withAlphaComponent(0.56)
        })
        case .mono: TidePalette.adaptive(0xF2F2EF, 0x1C1C1C)
        case .terminal: TidePalette.adaptive(0xE7EBE0, 0x0D1610)
        }
    }
    var line: Color {
        switch skin {
        case .tide: TidePalette.line
        case .glass: Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor.white.withAlphaComponent(0.24)
                : NSColor.white.withAlphaComponent(0.86)
        })
        case .mono: ink.opacity(0.16)
        case .terminal: TidePalette.adaptive(0x115E2B, 0x72FF9D).opacity(0.26)
        }
    }
}

private struct TidePanelPreferencesKey: EnvironmentKey {
    static let defaultValue = Preferences()
}

extension EnvironmentValues {
    var tidePanelPreferences: Preferences {
        get { self[TidePanelPreferencesKey.self] }
        set { self[TidePanelPreferencesKey.self] = newValue }
    }
}

struct TideGlassMaterial: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            VisualEffectBackdrop(dark: scheme == .dark)
            if scheme == .dark {
                LinearGradient(colors: [
                    TidePalette.color(0x1B2438).opacity(0.70),
                    TidePalette.color(0x271E2E).opacity(0.62),
                    TidePalette.color(0x182A2E).opacity(0.68)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [
                    TidePalette.color(0xEDF3FD).opacity(0.76),
                    TidePalette.color(0xFAF1F0).opacity(0.68),
                    TidePalette.color(0xECF6F1).opacity(0.74)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            LinearGradient(colors: [
                Color.white.opacity(scheme == .dark ? 0.14 : 0.65),
                Color.clear
            ], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.16))
        }
    }

    private struct VisualEffectBackdrop: NSViewRepresentable {
        let dark: Bool
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.blendingMode = .behindWindow
            view.state = .active
            return view
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {
            view.material = dark ? .hudWindow : .popover
        }
    }
}

enum TideTypography {
    static let body = Font.system(size: 13, weight: .medium)
    static let account = Font.system(size: 13, weight: .semibold)
    static let section = Font.system(size: 12, weight: .bold)
    static let subheading = Font.system(size: 12, weight: .semibold)
    static let caption = Font.system(size: 11, weight: .regular)
    static let metadata = Font.system(size: 11, weight: .medium)
    static let metric = Font.system(size: 18, weight: .heavy)
    static let mono = Font.system(size: 10, weight: .regular, design: .monospaced)
}

struct TideAvatar: View {
    let index: Int
    var size: CGFloat = 30
    @Environment(\.tidePanelPreferences) private var preferences

    static func label(_ index: Int) -> String {
        index < 26 ? String(UnicodeScalar(65 + index)!) : String(index + 1)
    }

    var body: some View {
        let skin = preferences.effectiveSkin
        let theme = TideTheme(skin: skin)
        let colors: [(UInt32, UInt32)] = [(0xFF8A50, 0xFF4D7A), (0x7B6CFF, 0x4DB6FF), (0x22C493, 0x14A0A0)]
        let pair = colors[index % colors.count]
        let radius: CGFloat = skin == .terminal ? 5 : size / 3
        Text(Self.label(index))
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(skin == .terminal ? theme.ink : skin == .mono ? theme.background : .white)
            .frame(width: size, height: size)
            .background {
                if skin == .terminal {
                    RoundedRectangle(cornerRadius: radius, style: .circular).fill(Color.clear)
                } else if skin == .mono {
                    RoundedRectangle(cornerRadius: radius, style: .circular).fill(theme.ink)
                } else {
                    LinearGradient(colors: [TidePalette.color(pair.0), TidePalette.color(pair.1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
                }
            }
            .overlay {
                if skin == .terminal {
                    RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(theme.ink, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

struct TideRings: View {
    let short: Double?
    let long: Double?
    var size: CGFloat = 36
    var stroke: CGFloat = 4

    var body: some View {
        ZStack {
            ring(short, color: TidePalette.coral, diameter: size)
            if long != nil {
                ring(long, color: TidePalette.indigo, diameter: size - 2 * stroke - 4)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func ring(_ value: Double?, color: Color, diameter: CGFloat) -> some View {
        ZStack {
            Circle().strokeBorder(TidePalette.ink.opacity(0.14), lineWidth: stroke)
            if let value, value > 0 {
                Circle().inset(by: stroke / 2).trim(from: 0, to: value / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }.frame(width: diameter, height: diameter)
    }
}

extension AppState {
    func tideAvatarLabel(_ id: String) -> String { TideAvatar.label(tideAvatarIndex(id)) }
}
