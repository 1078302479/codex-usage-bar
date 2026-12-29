import AppKit

enum RadarBadge: String {
    case preview = "dot.radiowaves.left.and.right"
    case reset = "bolt.fill"

    @MainActor var glyph: NSImage {
        let image = NSImage(size: TideAppIcon.menuGlyph.size, flipped: false) { rect in
            draw(in: rect, color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    func draw(in rect: NSRect, color: NSColor) {
        guard let symbol = NSImage(systemSymbolName: rawValue, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [color])) else { return }
        let scale = min(rect.width / symbol.size.width, rect.height / symbol.size.height)
        let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                               width: size.width, height: size.height))
    }
}

@MainActor
enum TideAppIcon {
    static let menuGlyph: NSImage = {
        guard let url = Bundle.main.url(forResource: "TideMenuGlyph", withExtension: "png"),
              let glyph = NSImage(contentsOf: url) else {
            return ProviderIcon.codex()
        }
        glyph.size = NSSize(width: 17, height: 17)
        glyph.isTemplate = true
        return glyph
    }()
}
