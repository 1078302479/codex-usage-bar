import AppKit
import SwiftUI

struct ActivityHeatmap: NSViewRepresentable {
    let activity: TokenActivity
    let now: Date
    var compact = false
    var tint: NSColor? = nil
    var themeID = "indigo"
    var hapticsEnabled = false
    func makeNSView(context: Context) -> ActivityHeatmapView { ActivityHeatmapView() }
    func updateNSView(_ view: ActivityHeatmapView, context: Context) {
        view.compact = compact
        view.tint = tint
        view.themeID = themeID
        view.hapticsEnabled = hapticsEnabled
        view.update(days: TokenActivity.heatmapDays(now: now), values: activity.dailyValues)
    }
}

/// Own the tracking area and paint the tooltip in the same surface as the cells.
/// This works in a transient NSPopover without waiting for AppKit's help manager.
@MainActor
final class ActivityHeatmapView: NSView {
    static let compactHeight: CGFloat = 52
    private static let compactGap: CGFloat = 2.5
    private var days: [String] = []
    private var values: [String: Double] = [:]
    private var hovered: Int?
    private var tracking: NSTrackingArea?
    var compact = false
    var tint: NSColor? = nil
    var themeID = "indigo"
    var hapticsEnabled = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(days: [String], values: [String: Double]) {
        self.days = days; self.values = values
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("Token 活动热力图，最近 26 周。悬停或点击日期查看用量。")
        needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    private var cellWidth: CGFloat {
        compact ? max(1, (bounds.width - 25 * Self.compactGap) / 26) : max(1, (bounds.width - 22 - 25 * 3) / 26)
    }
    private var cellHeight: CGFloat { compact ? (Self.compactHeight - 6 * Self.compactGap) / 7 : 10 }
    private var origin: NSPoint { compact ? .zero : NSPoint(x: 22, y: 22) }
    private var columnStep: CGFloat { cellWidth + (compact ? Self.compactGap : 3) }
    private var rowStep: CGFloat { cellHeight + (compact ? Self.compactGap : 3) }
    private func cellRect(_ index: Int) -> NSRect {
        NSRect(x: origin.x + CGFloat(index / 7) * columnStep, y: origin.y + CGFloat(index % 7) * rowStep, width: cellWidth, height: cellHeight)
    }
    func index(at point: NSPoint) -> Int? {
        guard days.count == 182 else { return nil }
        let week = Int(floor((point.x - origin.x) / columnStep))
        let day = Int(floor((point.y - origin.y) / rowStep))
        guard (0..<26).contains(week), (0..<7).contains(day) else { return nil }
        let index = week * 7 + day
        return cellRect(index).contains(point) ? index : nil
    }
    private func track(_ event: NSEvent, haptic: Bool = false) {
        let next = index(at: convert(event.locationInWindow, from: nil))
        if next != hovered {
            if haptic, hapticsEnabled, next != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            hovered = next
            setAccessibilityValue(next.map { detail($0) } ?? "未选择日期")
            needsDisplay = true
        }
    }
    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseMoved(with event: NSEvent) { track(event, haptic: true) }
    override func mouseDragged(with event: NSEvent) { track(event) }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); track(event) }
    override func mouseExited(with event: NSEvent) { hovered = nil; setAccessibilityValue("未选择日期"); needsDisplay = true }
    override func keyDown(with event: NSEvent) {
        guard !days.isEmpty else { return }
        let delta: Int
        switch event.keyCode { case 123: delta = -7; case 124: delta = 7; case 125: delta = 1; case 126: delta = -1; default: super.keyDown(with: event); return }
        hovered = max(0, min(days.count - 1, (hovered ?? days.count - 1) + delta))
        setAccessibilityValue(detail(hovered!)); needsDisplay = true
    }
    private func detail(_ index: Int) -> String {
        let day = days[index]
        return day + " · " + (values[day].map { $0.formatted(.number.precision(.fractionLength(0))) + " Token" } ?? "未返回数据")
    }
    private func text(_ value: String, at point: NSPoint, size: CGFloat = 9, color: NSColor = .secondaryLabelColor, weight: NSFont.Weight = .regular) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let resolved = dark && color == .secondaryLabelColor ? NSColor(srgbRed: 0.69, green: 0.72, blue: 0.77, alpha: 1) : color
        (value as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: resolved])
    }
    static func palette(themeID: String, dark: Bool, tint: NSColor? = nil) -> [NSColor] {
        let hex: [UInt32]
        switch (themeID, dark) {
        case ("github", false): hex = [0xEBEDF0, 0x9BE9A8, 0x40C463, 0x30A14E, 0x216E39]
        case ("github", true): hex = [0x161B22, 0x0E4429, 0x006D32, 0x26A641, 0x39D353]
        case ("lava", false): hex = [0xF5ECE9, 0xFFC9B7, 0xFF9677, 0xE95E41, 0xAB392A]
        case ("lava", true): hex = [0x302523, 0x64312D, 0x9D4438, 0xDD6145, 0xFF9474]
        case ("mono", false): hex = [0xECECEF, 0xC9C9CF, 0x9898A1, 0x61616C, 0x282831]
        case ("mono", true): hex = [0x27272D, 0x505059, 0x747480, 0xA7A7B0, 0xDDDDE4]
        case (_, false): hex = [0xF2F1EC, 0xDDD8FF, 0xB5ABFF, 0x9282FF, 0x6853DD]
        case (_, true): hex = [0x272A32, 0x44386D, 0x6555A0, 0x8B76DE, 0xB0A0FF]
        }
        let colors = hex.map {
            NSColor(srgbRed: CGFloat(($0 >> 16) & 255) / 255, green: CGFloat(($0 >> 8) & 255) / 255,
                    blue: CGFloat($0 & 255) / 255, alpha: 1)
        }
        guard let tint else { return colors }
        return [colors[0]] + [0.24, 0.48, 0.76, 1.0].map { tint.withAlphaComponent($0) }
    }

    static func level(value: Double, peak: Double) -> Int {
        guard value > 0, peak > 0 else { return 0 }
        return max(1, Int(ceil(sqrt(min(1, value / peak)) * 4)))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard days.count == 182 else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let peak = values.values.max() ?? 0
        let palette = Self.palette(themeID: themeID, dark: dark, tint: tint)
        if !compact {
            var previousMonth = ""
            for week in 0..<26 {
                let key = days[week * 7]
                let month = String(key.prefix(7))
                if month != previousMonth {
                    if week < 25 && (week > 0 || (Int(key.suffix(2)) ?? 31) <= 7) { text(String(Int(key.dropFirst(5).prefix(2)) ?? 0) + "月", at: NSPoint(x: cellRect(week * 7).minX, y: 2)) }
                    previousMonth = month
                }
            }
            for (row, name) in [(1, "一"), (3, "三"), (5, "五")] {
                text(name, at: NSPoint(x: 0, y: 22 + CGFloat(row) * 13), size: 8)
            }
        }
        for index in days.indices {
            let rect = cellRect(index)
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            let value = values[days[index]]
            palette[Self.level(value: value ?? 0, peak: peak)].setFill()
            path.fill()
            if value == nil && !compact && !dark {
                NSColor.separatorColor.withAlphaComponent(0.30).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
            if hovered == index {
                NSColor.controlAccentColor.setStroke(); path.lineWidth = 1.5; path.stroke()
            }
        }
        if !compact {
            text("悬停或点击查看", at: NSPoint(x: 0, y: 121), size: 9)
            text("少", at: NSPoint(x: bounds.width - 88, y: 121), size: 8)
            for level in 0..<5 {
                palette[level].setFill()
                NSBezierPath(roundedRect: NSRect(x: bounds.width - 72 + CGFloat(level) * 11, y: 122, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
            }
            text("多", at: NSPoint(x: bounds.width - 12, y: 121), size: 8)
        }
        if let hovered {
            let cell = cellRect(hovered)
            let width: CGFloat = 160; let height: CGFloat = 40
            let x = max(0, min(bounds.width - width, cell.midX - width / 2))
            let preferredY = cell.minY >= 45 ? cell.minY - height - 4 : cell.maxY + 5
            let y = max(0, min(bounds.height - height, preferredY))
            let tooltip = NSRect(x: x, y: y, width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.22); shadow.shadowBlurRadius = 5; shadow.shadowOffset = NSSize(width: 0, height: 1); shadow.set()
            NSColor(white: dark ? 0.24 : 0.13, alpha: 1).setFill()
            NSBezierPath(roundedRect: tooltip, xRadius: 6, yRadius: 6).fill()
            NSGraphicsContext.restoreGraphicsState()
            let foreground = NSColor(white: dark ? 0.91 : 1, alpha: 1)
            text(days[hovered], at: NSPoint(x: x + 9, y: y + 5), size: 9, color: foreground.withAlphaComponent(0.75))
            let value = values[days[hovered]].map { $0.formatted(.number.precision(.fractionLength(0))) + " Token" } ?? "未返回数据"
            text(value, at: NSPoint(x: x + 9, y: y + 20), size: 11, color: foreground, weight: .medium)
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
