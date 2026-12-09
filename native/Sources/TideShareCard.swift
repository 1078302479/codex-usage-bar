import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum TideShareRatio: String, CaseIterable, Identifiable, Sendable {
    case landscape16x9, portrait4x5

    var id: Self { self }
    var title: String {
        switch self {
        case .landscape16x9: L10n.t("16:9 横版", en: "16:9 Landscape")
        case .portrait4x5: L10n.t("4:5 竖版", en: "4:5 Portrait")
        }
    }
}

enum TideShareCardRenderer {
    // The report takes activity aggregates, with no access to account state.
    @MainActor
    static func render(activity: TokenActivity, now: Date, ratio: TideShareRatio, dark: Bool,
                       heatmapTheme: HeatmapColorTheme, waveColor: NSColor, tideColor: NSColor) -> NSImage {
        let portrait = ratio == .portrait4x5
        let width = portrait ? 840 : 1120
        let height = portrait ? 1050 : 630
        let size = NSSize(width: width, height: height)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }

        func rgb(_ light: UInt32, _ night: UInt32) -> NSColor { TidePalette.rgb(dark ? night : light) }
        let ink = rgb(0x212238, 0xF3F1FC)
        let secondary = rgb(0x5C5973, 0xB6B1CE)
        let panel = rgb(0xFFFFFF, 0x25233A).withAlphaComponent(0.88)
        let margin: CGFloat = portrait ? 52 : 56
        let contentWidth = size.width - 2 * margin

        func rect(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
            NSRect(x: x, y: size.height - top - h, width: w, height: h)
        }
        func rounded(_ bounds: NSRect, radius: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        }
        func text(_ value: String, x: CGFloat, top: CGFloat, width: CGFloat, size fontSize: CGFloat,
                  weight: NSFont.Weight, color: NSColor, digits: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight)
                              : NSFont.systemFont(ofSize: fontSize, weight: weight)
            (value as NSString).draw(in: rect(x, top, width, fontSize + 12), withAttributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style
            ])
        }

        let canvas = NSRect(origin: .zero, size: size)
        NSGradient(starting: rgb(0xF7F3FF, 0x1D1833), ending: rgb(0xECEFFC, 0x111423))?
            .draw(in: canvas, angle: -55)
        if let glow = NSGradient(starting: tideColor.withAlphaComponent(dark ? 0.25 : 0.18),
                                 ending: tideColor.withAlphaComponent(0)) {
            let center = CGPoint(x: size.width * 0.76, y: size.height * 0.90)
            glow.draw(fromCenter: center, radius: 0, toCenter: center, radius: size.width * 0.62, options: [])
        }
        let logoBounds = rect(margin, margin, 56, 56)
        for (inset, color) in [(CGFloat(5), waveColor), (CGFloat(17), tideColor)] {
            let ring = NSBezierPath(ovalIn: logoBounds.insetBy(dx: inset, dy: inset))
            ring.lineWidth = 5
            color.setStroke()
            ring.stroke()
        }
        text(L10n.t("CodexUsageBar · 潮汐编程战报", en: "CodexUsageBar · Tide Coding Report"),
             x: margin + 73, top: margin + 7, width: contentWidth - 73, size: portrait ? 31 : 38,
             weight: .bold, color: ink)

        func metricValue(_ value: Double?, format: (Double) -> String) -> String {
            TokenActivity.valid(value).map(format) ?? "—"
        }
        func tokens(_ value: Double) -> String {
            for (unit, suffix) in [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")] where value >= unit {
                return (value / unit).formatted(.number.precision(.fractionLength(0...1))) + suffix
            }
            return value.formatted(.number.precision(.fractionLength(0)))
        }
        let summary = activity.summary
        let metrics = [
            (L10n.t("累计 Token", en: "Total Tokens"), metricValue(summary?.lifetimeTokens, format: tokens)),
            (L10n.t("单日峰值", en: "Daily Peak"), metricValue(summary?.peakDailyTokens, format: tokens)),
            (L10n.t("连续天数", en: "Streak"), metricValue(summary?.currentStreakDays) {
                $0.formatted(.number.precision(.fractionLength(0))) + L10n.t(" 天", en: " d")
            }),
            (L10n.t("最长单轮", en: "Longest Turn"), metricValue(summary?.longestRunningTurnSec) {
                guard $0 < Double(Int.max) else { return "—" }
                let seconds = Int($0)
                if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
                return "\(seconds / 60)m \(seconds % 60)s"
            })
        ]
        let columns = portrait ? 2 : 4
        let spacing: CGFloat = 16
        let metricWidth = (contentWidth - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let metricHeight: CGFloat = portrait ? 132 : 114
        let metricTop: CGFloat = portrait ? 160 : 136
        for (index, metric) in metrics.enumerated() {
            let x = margin + CGFloat(index % columns) * (metricWidth + spacing)
            let top = metricTop + CGFloat(index / columns) * (metricHeight + spacing)
            rounded(rect(x, top, metricWidth, metricHeight), radius: 20, color: panel)
            text(metric.0, x: x + 20, top: top + 16, width: metricWidth - 40, size: 18, weight: .medium, color: secondary)
            text(metric.1, x: x + 20, top: top + 46, width: metricWidth - 40, size: 35, weight: .bold, color: ink, digits: true)
        }

        let heatTop: CGFloat = portrait ? 474 : 274
        let footerTop = size.height - margin - 27
        let heatHeight = footerTop - heatTop - 22
        rounded(rect(margin, heatTop, contentWidth, heatHeight), radius: 24, color: panel)
        text(L10n.t("最近 26 周", en: "Last 26 Weeks"), x: margin + 24, top: heatTop + 20,
             width: contentWidth - 48, size: 22, weight: .semibold, color: ink)
        let gap: CGFloat = 5
        let availW = contentWidth - 48
        let availH = heatHeight - 80
        let cell = min((availW - gap * 25) / 26, (availH - gap * 6) / 7)
        let gridX = margin + (contentWidth - (26 * cell + 25 * gap)) / 2
        let gridTop = heatTop + 56 + (availH - (7 * cell + 6 * gap)) / 2
        let days = TokenActivity.heatmapDays(now: now)
        let values = activity.dailyValues
        let peak = values.values.max() ?? 0
        let palette = ActivityHeatmapView.palette(themeID: heatmapTheme.rawValue, dark: dark)
        for (index, day) in days.enumerated() {
            let level = ActivityHeatmapView.level(value: values[day] ?? 0, peak: peak)
            rounded(rect(gridX + CGFloat(index / 7) * (cell + gap), gridTop + CGFloat(index % 7) * (cell + gap),
                         cell, cell), radius: 4, color: palette[level])
        }
        text(now.formatted(date: .long, time: .omitted), x: margin, top: footerTop,
             width: contentWidth, size: 18, weight: .medium, color: secondary)

        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    static func pngData(from image: NSImage) -> Data? {
        image.representations.compactMap { $0 as? NSBitmapImageRep }.first?.representation(using: .png, properties: [:])
    }
}

@MainActor
struct TideShareCardSheet: View {
    let activity: TokenActivity
    let now: Date
    let dark: Bool
    let heatmapTheme: HeatmapColorTheme
    let waveColor: NSColor
    let tideColor: NSColor
    let close: () -> Void

    private final class Interaction: ObservableObject {
        @Published var ratio: TideShareRatio = .landscape16x9
        @Published var status = ""
        @Published var isSaving = false
    }

    @StateObject private var interaction = Interaction()

    var body: some View {
        let image = TideShareCardRenderer.render(activity: activity, now: now, ratio: interaction.ratio, dark: dark,
                                                 heatmapTheme: heatmapTheme, waveColor: waveColor, tideColor: tideColor)
        VStack(spacing: 14) {
            Picker(L10n.t("比例", en: "Aspect ratio"), selection: $interaction.ratio) {
                ForEach(TideShareRatio.allCases) { option in
                    Text(option == .landscape16x9 ? "16:9" : "4:5").tag(option).accessibilityLabel(option.title)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 192)

            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 520, height: 345)
                .accessibilityLabel(L10n.t("战报卡预览", en: "Report card preview"))

            HStack {
                Text(interaction.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("复制图片", en: "Copy Image")) { copy(image) }
                Button(L10n.t("保存 PNG…", en: "Save PNG…")) { save(image) }
                    .disabled(interaction.isSaving)
                Button(L10n.t("关闭", en: "Close"), action: close)
                    .keyboardShortcut(.cancelAction)
                    .disabled(interaction.isSaving)
            }
        }
        .padding(18)
        .onChange(of: interaction.ratio) { interaction.status = "" }
    }

    private func copy(_ image: NSImage) {
        guard let data = TideShareCardRenderer.pngData(from: image) else {
            interaction.status = L10n.t("无法生成 PNG", en: "Could not encode PNG")
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        interaction.status = pasteboard.setData(data, forType: .png)
            ? L10n.t("已复制", en: "Copied")
            : L10n.t("复制失败", en: "Copy failed")
    }

    private func save(_ image: NSImage) {
        guard let window = TideShareWindowPresenter.shared.window,
              let data = TideShareCardRenderer.pngData(from: image) else {
            interaction.status = L10n.t("无法生成 PNG", en: "Could not encode PNG")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Tide-Coding-Report-" + TokenActivity.dayKey(now) + ".png"
        interaction.isSaving = true
        panel.beginSheetModal(for: window) { response in
            interaction.isSaving = false
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                interaction.status = L10n.t("已保存", en: "Saved")
            } catch {
                interaction.status = L10n.t("保存失败", en: "Save failed")
            }
        }
    }
}

@MainActor
final class TideShareWindowPresenter: NSObject, NSWindowDelegate {
    static let shared = TideShareWindowPresenter()
    private(set) var window: NSWindow?

    func show(activity: TokenActivity, now: Date, dark: Bool, preferences: Preferences) {
        if let window, window.attachedSheet != nil {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let colors = TideLiquidAccents(preferences: preferences).colors(dark: dark)
        let host = NSHostingController(rootView: TideShareCardSheet(
            activity: activity, now: now, dark: dark, heatmapTheme: preferences.effectiveHeatmapTheme,
            waveColor: colors.wave, tideColor: colors.tide, close: { [weak self] in self?.window?.close() }
        ))
        let reportWindow: NSWindow
        if let window {
            reportWindow = window
            reportWindow.contentViewController = host
        } else {
            reportWindow = NSWindow(contentViewController: host)
            reportWindow.styleMask = [.titled, .closable]
            reportWindow.title = L10n.t("潮汐编程战报", en: "Tide Coding Report")
            reportWindow.isReleasedWhenClosed = false
            reportWindow.delegate = self
            reportWindow.center()
            window = reportWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        reportWindow.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}
