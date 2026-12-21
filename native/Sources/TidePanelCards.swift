import AppKit
import SwiftUI

@MainActor
struct TideWindowTank: View {
    let window: QuotaWindow?
    let verified: Bool
    let now: Date
    let title: String
    let kind: TideQuotaKind
    var stale: Bool = false
    var skin: TideSkin = .tide
    var palette: TideLiquidPalette = .classic
    var customWaveHex: String? = nil
    var customTideHex: String? = nil
    var pace: TidePace = .calm
    var lowThreshold: Double = 20
    var compact = false
    var flexibleHeight = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @StateObject private var hover = Hover()

    private final class Hover: ObservableObject {
        @Published var location: CGPoint?
    }

    var body: some View {
        let amount = QuotaPresentation.value(window, verified: verified, now: now)
        let remaining = amount == "--" ? nil : window?.remaining
        let fraction = (remaining ?? 0) / 100
        let lowAlert = remaining.map { $0 < lowThreshold } ?? false
        let liquid = kind.liquidColors(dark: scheme == .dark, skin: skin, palette: palette,
                                      customWaveHex: customWaveHex, customTideHex: customTideHex, lowAlert: lowAlert)
        let reset = QuotaPresentation.resetLabel(window, now: now)
        let theme = TideTheme(skin: skin)
        let aboveLiquid = fraction <= 0.30 || skin == .terminal
        let liftAboveSurface = fraction <= 0.30 && skin != .terminal
        let reduceMotion = accessibilityReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let shape = RoundedRectangle(cornerRadius: theme.tankRadius, style: .circular)
        GeometryReader { frame in
            let bottomPadding = liftAboveSurface ? (frame.size.height * fraction + (compact ? 6 : 12)) : (compact ? 8 : 12)
            ZStack(alignment: .topLeading) {
                theme.tank
                if fraction > 0 {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
                        fluid(fraction: fraction, colors: liquid,
                              time: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate,
                              showBubbles: !reduceMotion && pace == .surging && !lowAlert,
                              lowAlert: lowAlert)
                    }
                    .opacity(skin == .terminal ? 0.14 : 1)
                    .accessibilityHidden(true)
                }
                if let hoverLocation = hover.location {
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)),
                                     with: .radialGradient(Gradient(colors: [.white.opacity(0.20), .clear]),
                                                           center: hoverLocation, startRadius: 0, endRadius: 70))
                    }.accessibilityHidden(true)
                }
                if stale {
                    let tint = skin == .mono ? theme.secondary : TidePalette.amber
                    Text(L10n.t("缓存", en: "Cached"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(tint.opacity(0.2), in: Capsule())
                        .frame(maxWidth: .infinity, alignment: .topTrailing)
                        .padding(.top, 11).padding(.trailing, 12)
                }
                if flexibleHeight && frame.size.height < 80 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 10, weight: .semibold))
                        Text(amount)
                            .font(.system(size: 20, weight: .heavy))
                        let detail = verified ? QuotaPresentation.resetCountdown(window, now: now) : nil
                        Text(detail ?? (verified && window?.isResetPending(at: now) == true ? reset : "—"))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    tankLabels(amount: amount, remaining: remaining, fraction: fraction, liquid: liquid,
                               theme: theme, lowAlert: lowAlert)
                    countdown(reset: reset, aboveLiquid: aboveLiquid)
                        .padding(.horizontal, compact ? 10 : 16)
                        .padding(.bottom, bottomPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(theme.line, lineWidth: 1).allowsHitTesting(false)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): hover.location = location
                case .ended: hover.location = nil
                }
            }
        }
        .frame(height: flexibleHeight ? nil : compact ? 112 : 178)
        .fontDesign(theme.fontDesign)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + L10n.t("，剩余 ", en: ", remaining ") + amount + L10n.t("，", en: ", ") + reset)
    }

    private func tankLabels(amount: String, remaining: Double?, fraction: Double, liquid: (surface: Color, bottom: Color),
                            theme: TideTheme, lowAlert: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 7) {
            HStack(spacing: 6) {
                let marker = skin == .mono ? (lowAlert ? liquid.surface : theme.ink) : (skin == .terminal ? theme.ink : liquid.surface)
                RoundedRectangle(cornerRadius: 2).fill(marker).frame(width: 7, height: 7)
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(amount.replacingOccurrences(of: "%", with: ""))
                    .font(.system(size: compact ? 32 : 46, weight: .heavy)).tracking(compact ? -1 : -2)
                if remaining != nil { Text("%").font(.system(size: compact ? 13 : 18, weight: .bold)).opacity(0.6) }
            }.monospacedDigit().foregroundStyle(theme.ink)
            if skin == .terminal && !flexibleHeight {
                let filled = Int((fraction * 10).rounded(.down))
                Text("[" + String(repeating: "█", count: filled) + String(repeating: "░", count: 10 - filled) + "]")
                    .font(TideTypography.mono).foregroundStyle(theme.ink)
            }
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.top, compact ? 8 : 13)
    }

    private func countdown(reset: String, aboveLiquid: Bool) -> some View {
        let theme = TideTheme(skin: skin)
        let ink = aboveLiquid ? theme.ink : Color.white
        let secondary = aboveLiquid ? theme.secondary : Color.white
        return VStack(alignment: .leading, spacing: 3) {
            if let date = window?.resetDate, date > now, verified {
                Text(tideDuration(date.timeIntervalSince(now)))
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
                let sameDay = AppLocalization.calendar.isDate(date, inSameDayAs: now)
                let resetTime = AppLocalization.formatDate(date, format: sameDay ? "HH:mm" : "MM-dd HH:mm")
                if !compact {
                    Text(L10n.t("后重置 · \(resetTime)", en: "Until reset · \(resetTime)"))
                        .font(TideTypography.caption).lineLimit(1).minimumScaleFactor(0.75)
                }
            } else {
                Text(reset).font(TideTypography.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .monospacedDigit().foregroundStyle(secondary)
        .shadow(color: aboveLiquid ? .clear : .black.opacity(0.22), radius: 2, y: 1)
    }

    private func fluid(fraction: Double, colors: (surface: Color, bottom: Color), time: Double,
                       showBubbles: Bool, lowAlert: Bool) -> some View {
        Canvas { context, size in
            drawFluid(into: &context, size: size, fraction: fraction, colors: colors,
                      time: time, showBubbles: showBubbles, lowAlert: lowAlert)
        }
        .allowsHitTesting(false)
    }

    private func drawFluid(into context: inout GraphicsContext, size: CGSize, fraction: Double,
                           colors: (surface: Color, bottom: Color), time: Double,
                           showBubbles: Bool, lowAlert: Bool) {
        let level: CGFloat = size.height * CGFloat(1 - fraction)
        let amplitude: CGFloat = lowAlert || pace == .low ? 1.7 : (pace == .surging ? 5 : 3)
        let speed: Double = lowAlert || pace == .low ? 1.1 : (pace == .surging ? 4.2 : 2)
        let period: Double = 2 * .pi / speed
        let phase: Double = time.truncatingRemainder(dividingBy: period) * speed
        let back = wavePath(size: size, level: level - 3, amplitude: amplitude * 0.8, phase: -phase + .pi)
        let front = wavePath(size: size, level: level, amplitude: amplitude, phase: phase)
        let backAlpha: Double = skin == .glass ? 0.28 : 0.34
        let frontAlpha: Double = skin == .glass ? 0.68 : 0.86
        context.fill(back, with: .color(colors.surface.opacity(backAlpha)))
        let gradient = Gradient(colors: [colors.surface.opacity(frontAlpha), colors.bottom.opacity(frontAlpha)])
        context.fill(front, with: .linearGradient(gradient,
                                                  startPoint: CGPoint(x: 0, y: level),
                                                  endPoint: CGPoint(x: 0, y: size.height)))
        if showBubbles {
            var bubbles = context
            bubbles.clip(to: front)
            let liquidHeight: CGFloat = size.height - level
            for index in 0..<6 {
                let offset = Double(index)
                let progress = (time * (0.19 + offset * 0.012) + offset * 0.31).truncatingRemainder(dividingBy: 1)
                let x: CGFloat = size.width * CGFloat(offset + 1) / 7 + CGFloat(sin(phase + offset) * 3)
                let y: CGFloat = size.height - CGFloat(progress) * liquidHeight
                let diameter = CGFloat(2 + index % 3)
                let bubble = Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter))
                bubbles.fill(bubble, with: .color(.white.opacity(0.34 * sin(progress * .pi))))
            }
        }
    }

    private func wavePath(size: CGSize, level: CGFloat, amplitude: CGFloat, phase: Double) -> Path {
        Path { path in
            for index in 0...48 {
                let position = Double(index) / 48
                let x: CGFloat = size.width * CGFloat(position)
                var y: CGFloat = level + amplitude * CGFloat(sin(position * 4 * .pi + phase))
                if let hoverLocation = hover.location {
                    let dx = Double(x - hoverLocation.x) / 24
                    let dy = Double(level - hoverLocation.y) / 42
                    let ripple = 4 * exp(-(dx * dx + dy * dy)) * cos(dx * 2.5 - phase)
                    y -= CGFloat(ripple)
                }
                let point = CGPoint(x: x, y: min(size.height, y))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
        }
    }
}

@MainActor
struct TideTank: View {
    @ObservedObject var account: AppState
    let window: QuotaWindow?
    let title: String
    let kind: TideQuotaKind
    var compact = false
    var flexibleHeight = false
    @Environment(\.tidePanelPreferences) private var preferences

    var body: some View {
        TideWindowTank(
            window: window,
            verified: account.verified && !account.isSigningOut,
            now: account.now,
            title: title,
            kind: kind,
            skin: preferences.effectiveSkin,
            palette: preferences.effectiveLiquidPalette,
            customWaveHex: preferences.customWaveHex,
            customTideHex: preferences.customTideHex,
            pace: account.tidePace(lowThreshold: preferences.tideLowThreshold ?? 20),
            lowThreshold: preferences.tideLowThreshold ?? 20,
            compact: compact,
            flexibleHeight: flexibleHeight
        )
    }
}

func tideDuration(_ seconds: TimeInterval) -> String {
    let minutes = Int(max(0, min(4_300_000_000, seconds / 60)).rounded(.up))
    let hours = minutes / 60
    if hours >= 24 { return L10n.t("\(hours / 24) 天 \(hours % 24) 小时", en: "\(hours / 24)d \(hours % 24)h") }
    if hours > 0 { return L10n.t("\(hours) 小时 \(minutes % 60) 分", en: "\(hours)h \(minutes % 60)m") }
    return L10n.t("\(minutes) 分钟", en: "\(minutes)m")
}

private struct TideCard<Content: View>: View {
    var spacing: CGFloat = 8
    var bottomPadding: CGFloat = 12
    var outlined = false
    @ViewBuilder var content: () -> Content
    @Environment(\.tidePanelPreferences) private var preferences

    var body: some View {
        let theme = TideTheme(skin: preferences.effectiveSkin)
        let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .circular)
        let border: CGFloat = outlined ? 1 : 0
        VStack(alignment: .leading, spacing: spacing, content: content)
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, bottomPadding)
            .padding(border)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: shape)
            .foregroundStyle(theme.ink)
            .overlay {
                if outlined || theme.skin == .glass { shape.strokeBorder(theme.line, lineWidth: 1).allowsHitTesting(false) }
            }
    }
}

@MainActor
struct TideForecastCard: View {
    let projection: TideQuotaHistory.Projection?
    let reset: Date?
    let windowLabel: String
    let recommendation: (id: String, label: String, remaining: Double)?
    var longTerm: TideQuotaHistory.LongTermProjection? = nil
    let select: (String) -> Void

    @Environment(\.tidePanelPreferences) private var preferences
    private var theme: TideTheme { TideTheme(skin: preferences.effectiveSkin) }

    var body: some View {
        if let projection {
            TideCard(spacing: 4, bottomPadding: 11.5) {
                HStack {
                    Text(L10n.t("用完预测 · 最近 30 分钟", en: "Usage Forecast · Last 30 Min"))
                        .font(TideTypography.subheading).foregroundStyle(theme.secondary)
                    Spacer(minLength: 2)
                    if let recommendation {
                        Button(L10n.t("切换到 \(recommendation.label) · \(QuotaPresentation.percent(recommendation.remaining)) →", en: "Switch to \(recommendation.label) · \(QuotaPresentation.percent(recommendation.remaining)) →")) { select(recommendation.id) }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(TidePalette.indigo.opacity(0.14), in: Capsule()).foregroundStyle(TidePalette.indigo)
                    } else if projection.paceStatus == .safe {
                        Text(L10n.t("✓ 节奏安全", en: "✓ On track")).font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(TidePalette.green.opacity(0.15), in: Capsule()).foregroundStyle(TidePalette.green)
                    } else if projection.paceStatus == .tight {
                        Text(L10n.t("余量偏紧", en: "Tight margin")).font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(TidePalette.amber.opacity(0.15), in: Capsule()).foregroundStyle(TidePalette.amber)
                    }
                }.frame(minHeight: 24)
                Group {
                    if let end = projection.exhaustion {
                        let time = Text(QuotaPresentation.time(end)).bold().foregroundColor(TidePalette.red)
                        let early = tideDuration(projection.reset.timeIntervalSince(end))
                        if AppLocalization.isEnglish {
                            Text("At this pace, \(windowLabel) quota runs out at \(time), \(early) before reset.")
                        } else {
                            Text("按当前速度，\(windowLabel) 额度会在 \(time) 用完，比重置早 \(early)。")
                        }
                    } else {
                        let remaining = projection.remainingAtReset
                        let rounded = remaining.rounded()
                        let percent = QuotaPresentation.percent(abs(remaining - rounded) < 0.05 && (1...99).contains(rounded) ? rounded : remaining)
                        let isTight = projection.paceStatus == .tight
                        let amount = Text(percent).bold().foregroundColor(isTight ? TidePalette.amber : TidePalette.green)
                        if isTight {
                            if AppLocalization.isEnglish {
                                if remaining < 1 {
                                    Text("At this pace, \(amount) will remain at reset—watch your usage.")
                                } else {
                                    Text("At this pace, only about \(amount) will remain at reset—watch your usage.")
                                }
                            } else {
                                if remaining < 1 {
                                    Text("按当前速度，重置时仅剩 \(amount)，注意控制用量。")
                                } else {
                                    Text("按当前速度，重置时仅剩约 \(amount)，注意控制用量。")
                                }
                            }
                        } else {
                            if AppLocalization.isEnglish {
                                Text("At this pace, about \(amount) will remain at reset.")
                            } else {
                                Text("按当前速度，重置时大约还剩 \(amount)，可以放心用。")
                            }
                        }
                    }
                }.frame(minHeight: 19.5, alignment: .topLeading)
                TideProjectionChart(projection: projection, reset: reset).frame(height: 68).padding(.top, 4)
                if let longTerm {
                    Rectangle().fill(theme.line).frame(height: 1).padding(.vertical, 3)
                    longTermFooter(longTerm)
                }
            }.font(TideTypography.body).foregroundStyle(theme.ink).lineSpacing(3)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(theme.tertiary.opacity(0.55))
                        .frame(width: 7, height: 7)
                    HStack(spacing: 4) {
                        Text(L10n.t("用完预测", en: "Usage Forecast")).fontWeight(.semibold).foregroundStyle(theme.ink)
                        Text(L10n.t("· 正在收集近 30 分钟样本", en: "· Collecting 30 minutes of data")).foregroundStyle(theme.secondary)
                    }
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    if let reset {
                        Text(QuotaPresentation.time(reset) + L10n.t(" 重置", en: " reset"))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.tertiary)
                    }
                }
                if let longTerm {
                    longTermFooter(longTerm)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.card, in: RoundedRectangle(cornerRadius: theme.skin == .tide ? 14 : theme.cardRadius, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: theme.skin == .tide ? 14 : theme.cardRadius, style: .circular).strokeBorder(theme.line) }
        }
    }

    private func longTermFooter(_ trend: TideQuotaHistory.LongTermProjection) -> some View {
        let text: String
        let color: Color
        if trend.exhaustion != nil {
            let days = trend.estimatedDaysRemaining ?? 0
            let daysText = days < 1
                ? L10n.t("约 \((days * 24).formatted(.number.precision(.fractionLength(0...1)).locale(AppLocalization.activeLocale))) 小时", en: "about \((days * 24).formatted(.number.precision(.fractionLength(0...1)).locale(AppLocalization.activeLocale))) hours")
                : L10n.t("约 \(days.formatted(.number.precision(.fractionLength(1)).locale(AppLocalization.activeLocale))) 天", en: "about \(days.formatted(.number.precision(.fractionLength(1)).locale(AppLocalization.activeLocale))) days")
            text = L10n.t("\(trend.windowLabel) 趋势 · 按近 24h 节奏预计可用 \(daysText)，将早于重置用完", en: "\(trend.windowLabel) trend · At the last 24h pace, quota will last \(daysText) and run out before reset")
            color = TidePalette.coral
        } else {
            text = L10n.t("\(trend.windowLabel) 趋势 · 按近 24h 节奏可撑到重置（余约 \(QuotaPresentation.percent(trend.remainingAtReset))）", en: "\(trend.windowLabel) trend · At the last 24h pace, about \(QuotaPresentation.percent(trend.remainingAtReset)) will remain at reset")
            color = theme.secondary
        }
        return Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct TideProjectionChart: View {
    let projection: TideQuotaHistory.Projection?
    let reset: Date?

    @Environment(\.tidePanelPreferences) private var preferences
    private var theme: TideTheme { TideTheme(skin: preferences.effectiveSkin) }

    var body: some View {
        Canvas { context, size in
            let width = max(1, size.width - 16)
            let floor = size.height - 12
            guard let projection, let first = projection.samples.first, let last = projection.samples.last else {
                drawAxes(context, width: width, floor: floor, reset: reset)
                return
            }
            let total = max(1, projection.reset.timeIntervalSince(first.date))
            let observed = last.date.timeIntervalSince(first.date)
            let middle = width * CGFloat(observed / total)
            let range = max(12, first.remaining)
            func height(_ remaining: Double) -> CGFloat { 6 + (floor - 6) * CGFloat((first.remaining - remaining) / range) }
            let points = projection.samples.map { sample in
                CGPoint(x: middle * CGFloat(sample.date.timeIntervalSince(first.date) / observed), y: min(floor, height(sample.remaining)))
            }
            guard let start = points.first, let current = points.last else { return }
            let color = projection.exhaustion == nil ? TidePalette.coral : TidePalette.red
            var line = Path(); line.move(to: start)
            for point in points.dropFirst() { line.addLine(to: point) }
            var area = line; area.addLine(to: CGPoint(x: current.x, y: floor)); area.addLine(to: CGPoint(x: 0, y: floor)); area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.28), color.opacity(0)]),
                                                      startPoint: start, endPoint: CGPoint(x: 0, y: floor)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            let timeAfterCurrent = projection.reset.timeIntervalSince(last.date)
            let x = projection.exhaustion.map { date -> CGFloat in
                let fraction = date.timeIntervalSince(last.date) / timeAfterCurrent
                return middle + (width - middle) * CGFloat(min(1, max(0, fraction)))
            } ?? width
            let end = CGPoint(x: x, y: min(floor, height(projection.remainingAtReset)))
            context.stroke(Path { $0.move(to: current); $0.addLine(to: end) }, with: .color(color),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 4]))
            drawAxes(context, width: width, floor: floor, reset: projection.reset)
            let dot = Path(ellipseIn: CGRect(x: current.x - 4, y: current.y - 4, width: 8, height: 8))
            context.fill(dot, with: .color(theme.card))
            context.stroke(dot, with: .color(color), lineWidth: 2)
            if let exhaustion = projection.exhaustion {
                context.fill(Path(ellipseIn: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7)), with: .color(color))
                context.draw(Text(QuotaPresentation.time(exhaustion) + L10n.t(" 用完", en: " depleted")).font(.system(size: 9.5, weight: .bold)).foregroundColor(color),
                             at: CGPoint(x: min(width - 27, max(27, end.x)), y: end.y - 11))
            }
            context.draw(Text(QuotaPresentation.time(first.date)).font(.system(size: 9.5)).foregroundColor(theme.tertiary), at: CGPoint(x: 0, y: size.height), anchor: .bottomLeading)
            context.draw(Text(L10n.t("现在", en: "Now")).font(.system(size: 9.5, weight: .semibold)).foregroundColor(theme.secondary), at: CGPoint(x: min(width - 94, max(40, middle)), y: size.height), anchor: .bottom)
        }.accessibilityLabel(projection == nil ? L10n.t("额度趋势等待样本", en: "Waiting for quota trend data") : L10n.t("额度趋势。实线是近期实际额度变化，虚线是预测。", en: "Quota trend. Solid lines show actual usage. Dashed lines show the forecast."))
    }

    private func drawAxes(_ context: GraphicsContext, width: CGFloat, floor: CGFloat, reset: Date?) {
        context.stroke(Path { path in
            path.move(to: CGPoint(x: 0, y: floor))
            path.addLine(to: CGPoint(x: width, y: floor))
        }, with: .color(theme.line))
        if let reset {
            context.stroke(Path { path in
                path.move(to: CGPoint(x: width, y: 4))
                path.addLine(to: CGPoint(x: width, y: floor))
            }, with: .color(theme.tertiary), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            context.draw(Text(QuotaPresentation.time(reset) + L10n.t(" 重置", en: " reset")).font(.system(size: 9.5, weight: .regular))
                .foregroundColor(theme.tertiary), at: CGPoint(x: width, y: floor + 12), anchor: .bottomTrailing)
        }
    }
}

@MainActor
struct TideCreditsCard: View {
    @ObservedObject var account: AppState
    let openSettings: () -> Void

    @Environment(\.tidePanelPreferences) private var preferences
    private var theme: TideTheme { TideTheme(skin: preferences.effectiveSkin) }

    var body: some View {
        let summary = account.verified ? account.snapshot?.resetCredits : nil
        let tickets = summary?.availableDetails ?? []
        TideCard(outlined: true) {
            HStack {
                Text(L10n.t("重置卡", en: "Reset Credits") + (summary?.availableCount.map { L10n.t(" · \($0) 张可用", en: " · \($0) available") } ?? ""))
                    .font(TideTypography.section).foregroundStyle(theme.secondary)
                Spacer()
                Button(action: openSettings) {
                    HStack(spacing: 4) {
                        Image(systemName: "bell")
                            .font(.system(size: 10.5, weight: .medium))
                            .accessibilityHidden(true)
                        Text(L10n.t("提前 24h 提醒", en: "Remind 24h before expiry"))
                    }.font(TideTypography.caption)
                }.buttonStyle(.plain).foregroundStyle(theme.tertiary)
                    .help(L10n.t("打开提醒设置。提醒跟随当前登录账号。", en: "Open reminder settings. Reminders follow the active account."))
            }.frame(minHeight: 17.5)
            if tickets.isEmpty {
                Text(summary?.availableCount == 0 ? L10n.t("当前没有可用重置卡。", en: "No reset credits available.") : L10n.t("重置卡到期时间待核验", en: "Reset credit expiry awaiting verification"))
                    .font(.system(size: 11)).foregroundStyle(theme.secondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(tickets.prefix(3)) { credit in ticket(credit) }
                    ForEach(tickets.count..<max(tickets.count, 3), id: \.self) { index in
                        emptyTicket(index < (summary?.availableCount ?? tickets.count) ? L10n.t("待核验", en: "Unverified") : L10n.t("暂无更多", en: "No more credits"))
                    }
                }
                if tickets.count > 3 {
                    Button(account.resetCreditsExpanded ? L10n.t("收起明细", en: "Hide details") : L10n.t("查看全部 \(tickets.count) 张", en: "Show all \(tickets.count)")) { account.resetCreditsExpanded.toggle() }
                        .buttonStyle(.link).font(.system(size: 11))
                }
                if account.resetCreditsExpanded {
                    ForEach(tickets.dropFirst(3)) { credit in
                        Text(credit.expiryDate.map(ResetCreditSummary.expiryLabel) ?? L10n.t("到期时间待核验", en: "Expiry awaiting verification"))
                            .font(.system(size: 11, design: .monospaced))
                    }
                }
            }
            if account.isStale || (summary?.availableCount ?? 0) > tickets.count {
                Text(account.isStale ? L10n.t("上次核验记录", en: "Last verified") : L10n.t("部分到期日期待核验", en: "Some expiry dates are unverified"))
                    .font(.system(size: 10)).foregroundStyle(theme.secondary)
            }
        }
    }

    private func emptyTicket(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5))
            .foregroundStyle(theme.tertiary)
            .frame(maxWidth: .infinity, minHeight: 65.5)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .circular)
                    .strokeBorder(theme.line, style: StrokeStyle(lineWidth: 1.5, dash: [3, 1.5]))
            }
    }

    private func ticket(_ credit: ResetCredit) -> some View {
        let seconds = credit.expiryDate?.timeIntervalSince(account.now)
        let hot = seconds.map { $0 > 0 && $0 <= 72 * 3600 } ?? false
        let days = seconds.flatMap { $0 > 0 ? Int($0 / 86400) : nil }
        let date = credit.expiryDate.map { AppLocalization.formatDate($0, format: "MM-dd HH:mm") } ?? L10n.t("日期待核验", en: "Expiry unverified")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if let days {
                    Text(days == 0 ? "<1" : "\(days)").font(.system(size: 19, weight: .heavy))
                    Text(L10n.t("天", en: "d")).font(.system(size: 11, weight: .semibold))
                        .opacity(0.72)
                } else { Text(seconds == nil ? L10n.t("待确认", en: "Unverified") : L10n.t("已到期", en: "Expired")).font(.system(size: 13, weight: .semibold)) }
            }.monospacedDigit().frame(height: 21, alignment: .bottomLeading)
            Text(date).font(.system(size: 9.8, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(hot ? Color.white.opacity(0.85) : theme.tertiary)
                .frame(height: 14).padding(.top, 13.5)
        }
        .foregroundStyle(hot ? Color.white : theme.ink)
        .padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 8)
        .frame(maxWidth: .infinity, minHeight: 65.5, alignment: .topLeading)
        .background {
            if hot { LinearGradient(colors: [TidePalette.coral, TidePalette.color(0xFF4D7A)], startPoint: .topLeading, endPoint: .bottomTrailing) }
            else { TidePalette.adaptive(0xF2F1EC, 0x272A32) }
        }
        .overlay {
            GeometryReader { geometry in
                Path { path in
                    path.move(to: CGPoint(x: 10, y: 37.75))
                    path.addLine(to: CGPoint(x: geometry.size.width - 10, y: 37.75))
                }.stroke(hot ? Color.white.opacity(0.42) : TidePalette.adaptive(0x14161E, 0xFFFFFF).opacity(0.14),
                         style: StrokeStyle(lineWidth: 1.5, dash: [3, 1.5]))
                ForEach([CGFloat.zero, geometry.size.width], id: \.self) { x in
                    Circle().fill(theme.card).frame(width: 10, height: 10)
                        .position(x: x, y: geometry.size.height * 0.60)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .circular))
        .help(credit.expiryDate.map { ResetCreditSummary.expiryLabel($0) + AppLocalization.timeZoneNoteSuffix } ?? date)
    }
}

@MainActor
struct TideActivityCard: View {
    @ObservedObject var account: AppState
    var showSummary = true
    var showHeatmap = true
    @StateObject private var interaction = Interaction()
    private final class Interaction: ObservableObject { @Published var details = false }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.tidePanelPreferences) private var preferences
    private var theme: TideTheme { TideTheme(skin: preferences.effectiveSkin) }

    var body: some View {
        TideCard(outlined: true) {
            HStack {
                Text(showHeatmap && showSummary ? L10n.t("Token 活动", en: "Token Activity")
                     : (showSummary ? TidePanelModule.summary.title : TidePanelModule.heatmap.title))
                    .font(TideTypography.section).foregroundStyle(theme.secondary)
                Spacer()
                if showSummary, let date = account.activityUpdatedAt {
                    Button(L10n.t("官方统计 · ", en: "Official stats · ") + QuotaPresentation.time(date)) { interaction.details.toggle() }.buttonStyle(.plain)
                        .font(TideTypography.caption).foregroundStyle(theme.tertiary).help(L10n.t("打开完整 Token 活动", en: "View all token activity"))
                } else if showHeatmap, account.verified, let activity = account.tokenActivity {
                    Button {
                        TideShareWindowPresenter.shared.show(activity: activity, now: account.now,
                                                            dark: colorScheme == .dark, preferences: account.preferences)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 9.5, weight: .semibold))
                            Text(L10n.t("生成战报卡", en: "Share Card"))
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(TidePalette.indigo)
                        .padding(.horizontal, 9).padding(.vertical, 3.5)
                        .background(TidePalette.indigo.opacity(0.13), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.frame(minHeight: 17.5)
            if account.verified, let activity = account.tokenActivity {
                if showSummary {
                    let summary = activity.summary
                    HStack(alignment: .top, spacing: 6) {
                        metric(Text(TokenActivity.count(summary?.lifetimeTokens)), L10n.t("累计", en: "Total"))
                        metric(Text(TokenActivity.count(summary?.peakDailyTokens)), L10n.t("单日峰值", en: "Daily Peak"))
                        metric(streak(summary), L10n.t("连续 / 最长", en: "Current / Longest"))
                        metric(Text(turn(summary?.longestRunningTurnSec)), L10n.t("最长单轮", en: "Longest Turn"))
                    }
                }
                if showHeatmap {
                    if activity.dailyUsageBuckets != nil {
                        ActivityHeatmap(activity: activity, now: account.now, compact: true,
                                        themeID: account.preferences.effectiveHeatmapTheme.rawValue,
                                        hapticsEnabled: account.preferences.effectiveHapticEnabled)
                            .frame(height: ActivityHeatmapView.compactHeight).padding(.top, 1)
                    } else if !showSummary {
                        Text(L10n.t("尚未取得每日用量", en: "Daily usage unavailable"))
                            .font(.system(size: 11)).foregroundStyle(theme.secondary)
                    }
                    let hasStreak = TokenActivity.valid(activity.summary?.currentStreakDays).map { $0 >= 7 } ?? false
                    let hasPeak = TokenActivity.valid(activity.summary?.peakDailyTokens).map { $0 >= 10_000_000 } ?? false
                    if hasStreak || hasPeak || showSummary {
                        HStack(spacing: 5) {
                            if let streak = TokenActivity.valid(activity.summary?.currentStreakDays), streak >= 7 {
                                milestone(L10n.t("🔥 连续 \(TokenActivity.count(streak)) 天", en: "🔥 \(TokenActivity.count(streak))-day streak"))
                            }
                            if let peak = TokenActivity.valid(activity.summary?.peakDailyTokens), peak >= 10_000_000 {
                                let millions = (peak / 1_000_000).formatted(.number.precision(.fractionLength(0...1))) + "M"
                                milestone(L10n.t("⚡ 单日峰值 \(millions)", en: "⚡ Daily peak \(millions)"))
                            }
                            Spacer(minLength: 0)
                            if showSummary {
                                Button {
                                    TideShareWindowPresenter.shared.show(activity: activity, now: account.now,
                                                                        dark: colorScheme == .dark, preferences: account.preferences)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "square.and.arrow.up").font(.system(size: 9.5, weight: .semibold))
                                        Text(L10n.t("生成战报卡", en: "Share Card"))
                                    }
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(TidePalette.indigo)
                                    .padding(.horizontal, 9).padding(.vertical, 3.5)
                                    .background(TidePalette.indigo.opacity(0.13), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else {
                Text(account.activityError ?? L10n.t("尚未取得账号统计", en: "Account statistics unavailable")).font(.system(size: 11)).foregroundStyle(theme.secondary)
            }
        }.sheet(isPresented: $interaction.details) {
            VStack {
                TokenActivityView(state: account)
                Button(L10n.t("关闭", en: "Close")) { interaction.details = false }.keyboardShortcut(.cancelAction)
            }.padding(14).frame(width: 420).background(TidePalette.background)
        }
    }

    private func milestone(_ title: String) -> some View {
        Text(title).font(.system(size: 10, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.72)
            .foregroundStyle(theme.secondary)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(theme.line, in: Capsule())
            .help(title)
    }

    private func metric(_ value: Text, _ label: String) -> some View {
        VStack(alignment: .center, spacing: 2) {
            value.font(.system(size: 13.5, weight: .heavy)).tracking(-0.3)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(theme.ink)
                .frame(height: 19)
            Text(label).font(.system(size: 10)).foregroundStyle(theme.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(height: 14)
        }
        .padding(.vertical, 7).padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 5 : 10, style: .circular))
    }

    private func streak(_ summary: TokenActivity.Summary?) -> Text {
        guard let current = TokenActivity.valid(summary?.currentStreakDays),
              let longest = TokenActivity.valid(summary?.longestStreakDays) else { return Text("—") }
        let suffix = Text(" / " + TokenActivity.count(longest) + L10n.t("天", en: "d")).font(.system(size: 10.5, weight: .bold))
        return Text("\(TokenActivity.count(current))\(suffix)")
    }

    private func turn(_ value: Double?) -> String {
        guard let value = TokenActivity.valid(value), value < Double(Int.max) else { return "—" }
        let seconds = Int(value)
        return seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(seconds / 60)′\(seconds % 60)″"
    }
}


extension HeatmapColorTheme {
    var tint: NSColor? {
        switch self {
        case .indigo: nil
        case .github: TidePalette.rgb(0x2DA44E)
        case .lava: TidePalette.rgb(0xE4562A)
        case .mono: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.92, alpha: 1)
                : NSColor(white: 0.18, alpha: 1)
        }
        }
    }
}
