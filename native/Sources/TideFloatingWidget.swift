import AppKit
import SwiftUI

@MainActor
struct TideFloatingWidgetView: View {
    @ObservedObject var state: AppState
    @StateObject private var interaction = Interaction()
    @Environment(\.colorScheme) private var colorScheme

    private final class Interaction: ObservableObject {
        @Published var isInside = false
    }

    var body: some View {
        let preferences = state.preferences
        let style = preferences.effectiveFloatingStyle
        let radius: CGFloat = style == .seamless ? 0 : 9
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let bgColor: Color = style == .pill
            ? TidePalette.adaptive(0xF1F1F2, 0x222225)
            : TidePalette.adaptive(0xF9F9F9, 0x171719)
        let topHairline = TidePalette.adaptive(0x000000, 0xFFFFFF).opacity(colorScheme == .dark ? 0.075 : 0.065)
        let outerHairline = TidePalette.adaptive(0x000000, 0xFFFFFF).opacity(colorScheme == .dark ? 0.085 : 0.07)

        ZStack(alignment: .top) {
            WidgetContent(account: state.menuBarAccount, style: style)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if interaction.isInside {
                controls(style: style, bgColor: bgColor)
                    .padding(.horizontal, 8)
                    .padding(.top, 3)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.tidePanelPreferences, preferences)
        .background(bgColor)
        .clipShape(shape)
        .overlay(alignment: .top) {
            if style == .seamless {
                Rectangle()
                    .fill(topHairline)
                    .frame(height: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if style == .hairline {
                shape.strokeBorder(outerHairline, lineWidth: 0.5).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if interaction.isInside {
                Image(systemName: "line.diagonal")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onHover { interaction.isInside = $0 }
    }

    private func controls(style: FloatingWidgetStyle, bgColor: Color) -> some View {
        HStack(spacing: 6) {
            Label(style.title, systemImage: "pin.fill")
                .lineLimit(1)
                .fixedSize()
                .overlay { DragHandle().accessibilityHidden(true) }
            Button {
                let styles = FloatingWidgetStyle.allCases
                let index = styles.firstIndex(of: style) ?? 0
                state.preferences.floatingWidgetStyle = styles[(index + 1) % styles.count]
                TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
            } label: {
                Image(systemName: "square.grid.2x2")
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("切换摆件样式：\(style.title)", en: "Cycle widget style: \(style.title)"))
            .accessibilityLabel(L10n.t("切换摆件样式：\(style.title)", en: "Cycle widget style: \(style.title)"))
            Slider(value: Binding(
                get: { state.preferences.effectiveFloatingOpacity },
                set: { state.preferences.floatingWidgetOpacity = $0 }
            ), in: 0.45...1) {
                Text(L10n.t("桌面摆件不透明度", en: "Desktop Widget Opacity"))
            }
            .labelsHidden()
            .controlSize(.small)
            Button { state.onToggleFloatingWidget?() } label: {
                Image(systemName: "xmark")
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("取消桌面固定", en: "Unpin from Desktop"))
            .accessibilityLabel(L10n.t("取消桌面固定", en: "Unpin from Desktop"))
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(TidePalette.adaptive(0x1D1D1F, 0xF5F5F7))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(bgColor.opacity(0.95), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(TidePalette.adaptive(0x000000, 0xFFFFFF).opacity(0.08), lineWidth: 0.5)
        )
    }

    private struct WidgetContent: View {
        @ObservedObject var account: AppState
        let style: FloatingWidgetStyle
        @Environment(\.tidePanelPreferences) private var preferences
        @Environment(\.colorScheme) private var colorScheme

        private var primary: QuotaWindow? { account.bucket?.primary }
        private var secondary: QuotaWindow? { account.bucket?.secondary }
        private var verified: Bool { account.verified && !account.isSigningOut }
        private var ink: Color { TidePalette.adaptive(0x1D1D1F, 0xF5F5F7) }
        private var labelInk: Color { TidePalette.adaptive(0x48484A, 0xC7C7CC) }
        private var tertiaryInk: Color { TidePalette.adaptive(0x8E8E93, 0x6E6E73) }
        private var barTrack: Color { TidePalette.adaptive(0x000000, 0xFFFFFF).opacity(colorScheme == .dark ? 0.11 : 0.08) }
        private var barFillPrimary: Color { TidePalette.adaptive(0x2C2C2E, 0xE5E5EA) }
        private var barFillSecondary: Color { TidePalette.adaptive(0x525257, 0xA1A1A6) }
        private var red: Color { TidePalette.adaptive(0xD9382E, 0xFF5A52) }
        private var pace: TidePace { account.tidePace(lowThreshold: preferences.tideLowThreshold ?? 20) }
        private var lowThreshold: Double { preferences.tideLowThreshold ?? 20 }
        private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

        private func remaining(_ window: QuotaWindow?) -> Double? {
            guard verified, let window, !window.isResetPending(at: account.now) else { return nil }
            return window.remaining
        }

        private func resetLine(_ window: QuotaWindow?) -> String {
            guard verified, let window else { return L10n.t("重置于 --", en: "Resets --") }
            if window.isResetPending(at: account.now) {
                return L10n.t("等待刷新核验", en: "Pending refresh")
            }
            guard let date = window.resetDate else { return L10n.t("重置于 --", en: "Resets --") }
            let formatted = AppLocalization.formatDate(date, format: "MM/dd HH:mm")
            return L10n.t("重置于 \(formatted)", en: "Resets \(formatted)")
        }

        var body: some View {
            let shortRem = remaining(primary)
            let longRem = remaining(secondary)
            let lowShort = shortRem.map { $0 < lowThreshold } ?? false
            let lowLong = longRem.map { $0 < lowThreshold } ?? false
            let hPad: CGFloat = style == .seamless ? 14 : 11
            let vPad: CGFloat = style == .seamless ? 10 : 9

            VStack(alignment: .leading, spacing: 8) {
                quotaBlock(
                    title: L10n.t("5h 额度", en: "5h Quota"),
                    pct: shortRem,
                    resetText: resetLine(primary),
                    barColor: lowShort ? red : barFillPrimary,
                    low: lowShort,
                    surging: pace == .surging
                )
                quotaBlock(
                    title: L10n.t("周额度", en: "Weekly Quota"),
                    pct: longRem,
                    resetText: resetLine(secondary),
                    barColor: lowLong ? red : barFillSecondary,
                    low: lowLong,
                    surging: false
                )
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }

        private func quotaBlock(
            title: String,
            pct: Double?,
            resetText: String,
            barColor: Color,
            low: Bool,
            surging: Bool
        ) -> some View {
            let fraction = max(0, min(1, (pct ?? 0) / 100))
            return VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(labelInk)
                    Spacer(minLength: 4)
                    Text(pct.map(QuotaPresentation.percent) ?? "--")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(low ? red : ink)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(barTrack)
                        Capsule()
                            .fill(barColor)
                            .frame(width: geo.size.width * fraction)
                            .overlay {
                                if surging && !reduceMotion && fraction > 0.05 {
                                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                                        let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.7) / 1.7
                                        let width = max(1, geo.size.width * fraction)
                                        let sheen = colorScheme == .dark ? Color.black.opacity(0.38) : Color.white.opacity(0.62)
                                        LinearGradient(colors: [.clear, sheen, .clear], startPoint: .leading, endPoint: .trailing)
                                            .frame(width: width * 0.48)
                                            .offset(x: (phase * 2.1 - 0.55) * width)
                                    }
                                    .clipShape(Capsule())
                                }
                            }
                    }
                }
                .frame(height: 3)

                Text(resetText)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(tertiaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private struct DragHandle: NSViewRepresentable {
        func makeNSView(context: Context) -> View { View() }
        func updateNSView(_ view: View, context: Context) {}

        final class View: NSView {
            override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        }
    }
}

@MainActor
final class TideFloatingWidgetPanel: NSPanel {
    private enum ResizeEdge: Hashable { case left, right, bottom, top }
    private struct ResizeDrag {
        let edges: Set<ResizeEdge>
        let pointer: NSPoint
        let frame: NSRect
    }

    private var resizeDrag: ResizeDrag?
    override var canBecomeKey: Bool { true }

    init(state: AppState, screen: NSScreen?) {
        let size = NSSize(width: state.preferences.effectiveFloatingWidth, height: state.preferences.effectiveFloatingHeight)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        minSize = NSSize(width: Preferences.floatingWidthRange.lowerBound, height: Preferences.floatingHeightRange.lowerBound)
        maxSize = NSSize(width: Preferences.floatingWidthRange.upperBound, height: Preferences.floatingHeightRange.upperBound)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = true

        let host = NSHostingController(rootView: TideFloatingWidgetView(state: state))
        host.sizingOptions = []
        contentViewController = host
        setContentSize(size)
        if let savedX = state.preferences.floatingWidgetX, savedX.isFinite,
           let savedY = state.preferences.floatingWidgetY, savedY.isFinite {
            let savedOrigin = NSPoint(x: savedX, y: savedY)
            let savedRect = NSRect(origin: savedOrigin, size: size)
            let targetScreen = NSScreen.screens.first { $0.visibleFrame.intersects(savedRect) }
                ?? screen ?? NSScreen.main
            if let bounds = targetScreen?.visibleFrame {
                let clampedX = min(max(bounds.minX, savedOrigin.x), max(bounds.minX, bounds.maxX - size.width))
                let clampedY = min(max(bounds.minY, savedOrigin.y), max(bounds.minY, bounds.maxY - size.height))
                setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
            } else {
                setFrameOrigin(savedOrigin)
            }
        } else if let bounds = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: max(bounds.minX, bounds.maxX - size.width - 18),
                                   y: max(bounds.minY, bounds.maxY - size.height - 18)))
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let point = event.locationInWindow
            let inset: CGFloat = 6
            let corner: CGFloat = 14
            let nearSide = min(point.x, frame.width - point.x) <= corner
            let nearEnd = min(point.y, frame.height - point.y) <= corner
            let hit = nearSide && nearEnd ? corner : inset
            var edges = Set<ResizeEdge>()
            if point.x <= hit { edges.insert(.left) }
            if point.x >= frame.width - hit { edges.insert(.right) }
            if point.y <= hit { edges.insert(.bottom) }
            if point.y >= frame.height - hit { edges.insert(.top) }
            if !edges.isEmpty {
                resizeDrag = ResizeDrag(edges: edges, pointer: convertPoint(toScreen: point), frame: frame)
                return
            }
        case .leftMouseDragged:
            if let drag = resizeDrag {
                let pointer = convertPoint(toScreen: event.locationInWindow)
                let dx = pointer.x - drag.pointer.x
                let dy = pointer.y - drag.pointer.y
                var next = drag.frame
                if drag.edges.contains(.left) || drag.edges.contains(.right) {
                    let left = drag.edges.contains(.left)
                    next.size.width = min(maxSize.width, max(minSize.width, drag.frame.width + (left ? -dx : dx)))
                    if left { next.origin.x = drag.frame.maxX - next.width }
                }
                if drag.edges.contains(.bottom) || drag.edges.contains(.top) {
                    let bottom = drag.edges.contains(.bottom)
                    next.size.height = min(maxSize.height, max(minSize.height, drag.frame.height + (bottom ? -dy : dy)))
                    if bottom { next.origin.y = drag.frame.maxY - next.height }
                }
                if next != frame { setFrame(next, display: true) }
                return
            }
        case .leftMouseUp:
            if resizeDrag != nil {
                resizeDrag = nil
                return
            }
        default: break
        }
        super.sendEvent(event)
    }
}
