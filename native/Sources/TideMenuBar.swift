import AppKit

struct TideLiquidAccents: Equatable {
    var palette: TideLiquidPalette = .classic
    var customWaveHex: String?
    var customTideHex: String?

    init() {}

    init(preferences: Preferences) {
        palette = preferences.effectiveLiquidPalette
        customWaveHex = preferences.customWaveHex
        customTideHex = preferences.customTideHex
    }

    func colors(dark: Bool) -> (wave: NSColor, tide: NSColor) {
        if palette == .classic {
            return (TidePalette.rgb(0xFF7A45), TidePalette.rgb(0x7B6CFF))
        }
        func color(_ kind: TideQuotaKind) -> NSColor {
            NSColor(kind.liquidColors(dark: dark, palette: palette, customWaveHex: customWaveHex,
                                      customTideHex: customTideHex).surface)
        }
        return (color(.short), color(.long))
    }
}

struct TideMenuPicture: Equatable {
    let style: TideMenuStyle
    let short: Double?
    let long: Double?
    let text: String
    let prefix: String
    let suffix: String
    let showIcon: Bool
    let low: Double
    let high: Double
    let stale: Bool
    var trailingIcon = false
    var accents = TideLiquidAccents()
    var radarBadge: RadarBadge?

    @MainActor static func make(account: AppState, preferences p: Preferences, style: TideMenuStyle? = nil) -> Self {
        let bucket = account.bucket
        func value(_ window: QuotaWindow?, shown: Bool) -> Double? {
            guard shown, account.verified, let window, !window.isResetPending(at: account.now) else { return nil }
            return window.remaining
        }
        let style = style ?? p.menuStyle
        let short = value(bucket?.primary, shown: p.showPrimary)
        let long = value(bucket?.secondary, shown: p.showSecondary)
        let minimum = [short, long].compactMap { $0 }.min()
        let text: String
        if (style == .bars || style == .bottles), let short, let long {
            text = QuotaPresentation.percent(short).replacingOccurrences(of: "%", with: "") + "/" + QuotaPresentation.percent(long).replacingOccurrences(of: "%", with: "")
        } else {
            text = p.showPrimary || p.showSecondary ? minimum.map(QuotaPresentation.percent) ?? "--" : ""
        }
        var prefix: [String] = [], suffix: [String] = []
        var afterQuota = false
        var trailingIcon = false
        for element in p.menuElements {
            if element == .shortQuota || element == .longQuota {
                if element.enabled(in: p) { afterQuota = true }
                continue
            }
            let label: String?
            switch element {
            case .reset:
                label = [(p.showPrimaryReset, bucket?.primary), (p.showSecondaryReset, bucket?.secondary)]
                    .compactMap { shown, window in
                        shown ? window?.resetDate.map { window?.isResetPending(at: account.now) == true ? "--" : QuotaPresentation.time($0) } : nil
                    }.joined(separator: " · ")
            case .plan: label = p.showPlan ? account.snapshot?.planType?.capitalized : nil
            case .icon: trailingIcon = afterQuota; label = nil
            case .forecast: label = p.tideShowForecast == true ? account.tideProjection?.exhaustion.map { QuotaPresentation.time($0) + " 用完" } : nil
            default: label = nil
            }
            if let label, !label.isEmpty {
                if afterQuota { suffix.append(label) } else { prefix.append(label) }
            }
        }
        let separator = p.useSeparator ? " " + p.separator + " " : " "
        let hasQuota = !text.isEmpty || p.showIcon
        let before = prefix.joined(separator: separator) + (!prefix.isEmpty && hasQuota && p.useSeparator ? separator : "")
        let after = (!suffix.isEmpty && hasQuota && p.useSeparator ? separator : "") + suffix.joined(separator: separator)
        return Self(style: style, short: short, long: long, text: !hasQuota && before.isEmpty && after.isEmpty ? "CodexUsageBar" : text,
                    prefix: before, suffix: after, showIcon: p.showIcon, low: p.tideLowThreshold ?? 20,
                    high: p.tideHighThreshold ?? 50, stale: account.isStale, trailingIcon: trailingIcon, accents: TideLiquidAccents(preferences: p))
    }

    var imageDescription: String { [prefix, text, suffix].filter { !$0.isEmpty }.joined(separator: "，") }

    var shouldPulse: Bool { style == .mini && showIcon && !stale && ([short, long].compactMap { $0 }.min() ?? 100) < low }

    func image(dark: Bool? = nil, dimmedSignal: Bool = false) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let labelColor = dark.map { $0 ? NSColor.white : NSColor.black } ?? .labelColor
        func label(_ value: String) -> NSAttributedString { NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: labelColor]) }
        let before = label(prefix)
        let after = label(suffix)
        let amount = label(text + (stale && text != "--" ? "*" : ""))
        let symbolWidth: CGFloat = !showIcon ? 0 : style == .bars ? 32 : style == .bottles ? 20 : style == .mini ? 14 : 24
        let amountWidth = ceil(amount.size().width)
        let beforeWidth = prefix.isEmpty ? 0 : ceil(before.size().width) + 2
        let afterWidth = suffix.isEmpty ? 0 : ceil(after.size().width) + 2
        let width = amountWidth + symbolWidth + beforeWidth + afterWidth + 2
        let dark = dark ?? (NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let colors = accents.colors(dark: dark)
        let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
            let y = (22 - amount.size().height) / 2
            before.draw(at: NSPoint(x: 1, y: y))
            if showIcon {
                let x = beforeWidth + 1 + (trailingIcon ? amountWidth + 3 : 0)
                if let radarBadge {
                    radarBadge.draw(in: NSRect(x: x, y: 2, width: symbolWidth - 3, height: 18), color: labelColor)
                } else {
                    drawSymbol(at: x, ink: labelColor, colors: colors, dimmedSignal: dimmedSignal)
                }
            }
            amount.draw(at: NSPoint(x: beforeWidth + (trailingIcon ? 0 : symbolWidth) + 1, y: y))
            after.draw(at: NSPoint(x: width - afterWidth, y: y))
            return true
        }
        image.cacheMode = .never
        image.accessibilityDescription = imageDescription
        return image
    }

    private func drawSymbol(at x: CGFloat, ink: NSColor, colors: (wave: NSColor, tide: NSColor), dimmedSignal: Bool) {
        let track = ink.withAlphaComponent(0.22)
        let (coral, indigo) = colors
        switch style {
        case .bottles:
            Self.drawBottles(at: x, short: short, long: long, ink: ink, colors: colors, low: low)
        case .bars:
            for (value, y, color) in [(long, CGFloat(12), indigo), (short, CGFloat(6), coral)] {
                let rect = NSRect(x: x, y: y, width: 26, height: 4)
                track.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
                if let value, value > 0 {
                    color.setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: rect.width * value / 100, height: 4), xRadius: 2, yRadius: 2).fill()
                }
            }
        case .mini:
            if let remaining = [short, long].compactMap({ $0 }).min() {
                TidePalette.rgb(remaining >= high ? 0x22C493 : remaining >= low ? 0xFFB020 : 0xFF4D5E)
                    .withAlphaComponent(dimmedSignal ? 0.4 : 1).setFill()
            } else { track.setFill() }
            NSBezierPath(ovalIn: NSRect(x: x, y: 7, width: 8, height: 8)).fill()
        default:
            let center = NSPoint(x: x + 9, y: 11)
            for (value, radius, color) in [(short, CGFloat(7.7), coral), (long, CGFloat(3.8), indigo)] {
                if radius < 5 && value == nil { continue }
                let circle = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                circle.lineWidth = 2.6; track.setStroke(); circle.stroke()
                if let value, value > 0 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 3.6 * value, clockwise: true)
                    arc.lineWidth = 2.6; arc.lineCapStyle = .round; color.setStroke(); arc.stroke()
                }
            }
        }
    }

    fileprivate static func drawBottles(at x: CGFloat, short: Double?, long: Double?, ink: NSColor,
                                        colors: (wave: NSColor, tide: NSColor), low: Double) {
        for (offset, remaining, color) in [(CGFloat(0), short, colors.wave), (CGFloat(9), long, colors.tide)] {
            let rect = NSRect(x: x + offset, y: 4, width: 6.5, height: 14)
            let bottle = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            ink.withAlphaComponent(0.12).setFill()
            bottle.fill()
            if let remaining, remaining > 0 {
                NSGraphicsContext.saveGraphicsState()
                bottle.addClip()
                color.setFill()
                NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: rect.width,
                                          height: rect.height * min(remaining, 100) / 100)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            let border = (remaining ?? 100) < low ? TidePalette.rgb(0xFF4D5E) : ink.withAlphaComponent(0.55)
            border.setStroke()
            bottle.lineWidth = 1
            bottle.stroke()
        }
    }

}

struct DualTideMenuPicture: Equatable {
    struct Segment: Equatable {
        enum Kind: Equatable { case codex, antigravity, alert }
        let kind: Kind
        let badge: String
        let short: Double?
        let long: Double?
        let shortReset: String?
        let longReset: String?
        let stale: Bool

        var lowestRemaining: Double? { [short, long].compactMap { $0 }.min() }
    }

    let style: TideMenuStyle
    let segments: [Segment]
    let showIcon: Bool
    let showLabels: Bool
    let useSeparator: Bool
    let separator: String
    let low: Double
    let high: Double
    let usesCustomThresholds: Bool
    let primaryColorRules: [PercentageColorRule]?
    let secondaryColorRules: [PercentageColorRule]?
    var accents = TideLiquidAccents()
    var radarBadge: RadarBadge?

    @MainActor static func make(owner: AppState, preferences p: Preferences, style: TideMenuStyle? = nil) -> Self? {
        guard p.isAntigravityEnabled else { return nil }
        let style = style ?? p.menuStyle
        let low = p.tideLowThreshold ?? 20
        let high = p.tideHighThreshold ?? 50
        let sep = ["|", "·", "/", "—"].contains(p.separator) ? p.separator : "|"

        let codexAccount = owner.menuBarAccount
        let codexBucket = codexAccount.bucket
        func extract(_ window: QuotaWindow?, verified: Bool, now: Date, shown: Bool) -> Double? {
            guard shown, verified, let window, !window.isResetPending(at: now) else { return nil }
            return window.remaining
        }
        func extractReset(_ window: QuotaWindow?, verified: Bool, now: Date, shown: Bool) -> String? {
            guard shown, verified, let window, let date = window.resetDate, !window.isResetPending(at: now) else { return nil }
            if (window.windowDurationMins ?? 300) >= 1440 {
                return String(ResetCreditSummary.expiryLabel(date).dropFirst(5).prefix(5))
            }
            return QuotaPresentation.time(date)
        }
        let showShortReset = p.showPrimaryReset || style == .stack
        let showLongReset = p.showSecondaryReset || style == .stack
        let codexShort = extract(codexBucket?.primary, verified: codexAccount.verified, now: codexAccount.now, shown: p.showPrimary)
        let codexLong = extract(codexBucket?.secondary, verified: codexAccount.verified, now: codexAccount.now, shown: p.showSecondary)
        let codexReset = extractReset(codexBucket?.primary, verified: codexAccount.verified, now: codexAccount.now, shown: showShortReset)
        let codexLongReset = extractReset(codexBucket?.secondary, verified: codexAccount.verified, now: codexAccount.now, shown: showLongReset)

        let ag = owner.antigravity
        let agPinned = ag.pinnedGroup
        let agShort = extract(agPinned?.primary, verified: ag.verified, now: ag.now, shown: p.showPrimary)
        let agLong = extract(agPinned?.secondary, verified: ag.verified, now: ag.now, shown: p.showSecondary)
        let agReset = extractReset(agPinned?.primary ?? agPinned?.secondary, verified: ag.verified, now: ag.now, shown: showShortReset)
        let agLongReset = extractReset(agPinned?.secondary, verified: ag.verified, now: ag.now, shown: showLongReset)
        let agLowest = ag.lowestGroup()
        let agAlert = agLowest.map { $0.remaining < low } ?? false

        let codexSegment = Segment(kind: .codex, badge: "C",
                                   short: codexShort, long: codexLong, shortReset: codexReset, longReset: codexLongReset, stale: codexAccount.isStale)
        let agSegment = Segment(kind: agAlert && agPinned?.id == agLowest?.group.id ? .alert : .antigravity,
                                badge: "G", short: agShort, long: agLong, shortReset: agReset, longReset: agLongReset, stale: ag.isStale)

        let segments: [Segment]
        switch p.effectiveDualMenuBarMode {
        case .dual:
            segments = [codexSegment, agSegment]
        case .single:
            segments = [p.effectiveDualMenuBarSinglePin == .codex ? codexSegment : agSegment]
        case .smart:
            if let lowest = agLowest, lowest.remaining < low {
                let alertShort = extract(lowest.group.primary, verified: ag.verified, now: ag.now, shown: p.showPrimary)
                let alertLong = extract(lowest.group.secondary, verified: ag.verified, now: ag.now, shown: p.showSecondary)
                let alertReset = extractReset(lowest.group.primary ?? lowest.group.secondary, verified: ag.verified, now: ag.now, shown: showShortReset)
                let alertLongReset = extractReset(lowest.group.secondary, verified: ag.verified, now: ag.now, shown: showLongReset)
                let alertSeg = Segment(kind: .alert, badge: "!G",
                                       short: alertShort, long: alertLong, shortReset: alertReset, longReset: alertLongReset, stale: ag.isStale)
                segments = [codexSegment, alertSeg]
            } else {
                segments = [codexSegment]
            }
        }
        return Self(
            style: style,
            segments: segments,
            showIcon: p.showIcon,
            showLabels: p.showLabels,
            useSeparator: p.useSeparator,
            separator: sep,
            low: low,
            high: high,
            usesCustomThresholds: p.tideLowThreshold != nil || p.tideHighThreshold != nil,
            primaryColorRules: p.primaryColorRules,
            secondaryColorRules: p.secondaryColorRules,
            accents: TideLiquidAccents(preferences: p)
        )
    }

    var shouldPulse: Bool {
        guard style == .mini && showIcon else { return false }
        return segments.contains { seg in
            !seg.stale && (seg.lowestRemaining ?? 100) < low
        }
    }

    var imageDescription: String {
        segments.map { seg in
            let text = style == .bottles ? bottlesText(seg) : seg.lowestRemaining.map(QuotaPresentation.percent) ?? "--"
            return "\(seg.badge) \(text)"
        }.joined(separator: "，")
    }

    private func bottlesText(_ segment: Segment) -> String {
        if let short = segment.short, let long = segment.long {
            return String(QuotaPresentation.percent(short).dropLast()) + "/" + String(QuotaPresentation.percent(long).dropLast())
        }
        return (segment.short ?? segment.long).map(QuotaPresentation.percent) ?? "--"
    }

    @MainActor func percentageColors(_ remaining: Double?, shortWindow: Bool) -> [NSColor] {
        guard let remaining else { return [] }
        return [MenuBarRenderer.percentageColor(
            remaining: remaining,
            rules: shortWindow ? primaryColorRules : secondaryColorRules,
            thresholds: usesCustomThresholds ? (low, high) : nil
        )]
    }

    @MainActor func image(dark: Bool? = nil, dimmedSignal: Bool = false) -> NSImage {
        let ink = dark == false ? NSColor.black : NSColor.white
        let badgeFont = NSFont.systemFont(ofSize: 9.5, weight: .semibold)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let stackFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        let stackBadgeFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)

        let joiner = useSeparator ? " \(separator) " : " "
        if style == .stack {
            let resetInk = dark == false ? NSColor.black : NSColor.white

            // Single-source stacked layout: classic 7d on top + 5h on bottom, each with its reset time
            // e.g.  [C] 7d 62% | 11-26
            //           5h 84% | 14:54
            if segments.count == 1, let seg = segments.first {
                let suffix = seg.stale ? "*" : ""
                let topPrefix = showLabels ? "7d " : ""
                let botPrefix = showLabels ? "5h " : ""
                var stackRows: [NSAttributedString] = []

                if seg.long != nil || seg.short == nil {
                    let pctText = seg.long.map { QuotaPresentation.percent($0) + suffix } ?? "--"
                    let resetPart = seg.longReset.map { joiner + $0 } ?? ""
                    let line = NSMutableAttributedString(
                        attributedString: MenuBarRenderer.attributed(
                            topPrefix + pctText,
                            colors: percentageColors(seg.long, shortWindow: false),
                            font: stackFont,
                            foreground: ink
                        )
                    )
                    if !resetPart.isEmpty {
                        line.append(NSAttributedString(string: resetPart, attributes: [.font: stackFont, .foregroundColor: resetInk]))
                    }
                    stackRows.append(line)
                }
                if seg.short != nil || seg.long == nil {
                    let pctText = seg.short.map { QuotaPresentation.percent($0) + suffix } ?? "--"
                    let resetPart = seg.shortReset.map { joiner + $0 } ?? ""
                    let line = NSMutableAttributedString(
                        attributedString: MenuBarRenderer.attributed(
                            botPrefix + pctText,
                            colors: percentageColors(seg.short, shortWindow: true),
                            font: stackFont,
                            foreground: ink
                        )
                    )
                    if !resetPart.isEmpty {
                        line.append(NSAttributedString(string: resetPart, attributes: [.font: stackFont, .foregroundColor: resetInk]))
                    }
                    stackRows.append(line)
                }

                let badgeAttr = NSAttributedString(
                    string: seg.badge,
                    attributes: [.font: badgeFont, .foregroundColor: seg.kind == .alert ? TidePalette.rgb(0xFF4D5E) : ink]
                )
                let badgeW: CGFloat = showIcon ? max(15, ceil(badgeAttr.size().width) + 7) : 0
                let leadingW: CGFloat = showIcon ? (badgeW + 5) : 0
                let textW = ceil(stackRows.map { $0.size().width }.max() ?? 0)
                let width = max(24, leadingW + textW + 4)

                let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
                    if showIcon, let radarBadge, seg.kind == .codex {
                        radarBadge.draw(in: NSRect(x: 2, y: 2, width: badgeW, height: 18), color: ink)
                    } else if showIcon {
                        let pillColor = seg.kind == .alert
                            ? TidePalette.rgb(0xFF4D5E).withAlphaComponent(0.20)
                            : ink.withAlphaComponent(0.14)
                        let pillRect = NSRect(x: 2, y: 4.5, width: badgeW, height: 13)
                        pillColor.setFill()
                        NSBezierPath(roundedRect: pillRect, xRadius: 3.5, yRadius: 3.5).fill()
                        let bSize = badgeAttr.size()
                        badgeAttr.draw(at: NSPoint(x: 2 + (badgeW - bSize.width) / 2, y: (22 - bSize.height) / 2))
                    }
                    for (index, row) in stackRows.enumerated() {
                        let y: CGFloat = stackRows.count == 1 ? 5 : (index == 0 ? 10.5 : -0.5)
                        row.draw(at: NSPoint(x: 2 + leadingW, y: y))
                    }
                    return true
                }
                image.cacheMode = .never
                image.accessibilityDescription = imageDescription
                return image
            }

            // Dual-source stacked layout: one compact row per platform showing 5h remaining + reset time
            // e.g.  C  84% · 14:54
            //       G  46% · 14:24
            let rows: [(badge: NSAttributedString, value: NSAttributedString, reset: NSAttributedString)] = segments.prefix(2).map { seg in
                let isAlert = seg.kind == .alert
                let badgeAttr = NSAttributedString(
                    string: seg.badge,
                    attributes: [.font: stackBadgeFont, .foregroundColor: isAlert ? TidePalette.rgb(0xFF4D5E) : ink]
                )
                let shownVal = seg.short ?? seg.long
                let suffix = seg.stale && shownVal != nil ? "*" : ""
                let valText = shownVal.map { QuotaPresentation.percent($0) + suffix } ?? "--"
                let valAttr = MenuBarRenderer.attributed(
                    valText,
                    colors: percentageColors(shownVal, shortWindow: seg.short != nil),
                    font: stackFont,
                    foreground: ink
                )
                let resetText = seg.shortReset.map { joiner + $0 } ?? ""
                let resetAttr = NSAttributedString(
                    string: resetText,
                    attributes: [.font: stackFont, .foregroundColor: resetInk]
                )
                return (badgeAttr, valAttr, resetAttr)
            }

            let badgeColW = ceil(rows.map { $0.badge.size().width }.max() ?? 0)
            let valColW = ceil(rows.map { $0.value.size().width }.max() ?? 0)
            let resetColW = ceil(rows.map { $0.reset.size().width }.max() ?? 0)
            let width = max(24, badgeColW + 5 + valColW + resetColW + 4)

            let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
                for (index, row) in rows.enumerated() {
                    let y: CGFloat = rows.count == 1 ? 5 : (index == 0 ? 10.5 : -0.5)
                    let xBadge: CGFloat = 2
                    let xVal = xBadge + badgeColW + 5
                    // Right-align percentages so reset times align cleanly across both rows.
                    let valOffset = valColW - ceil(row.value.size().width)
                    if let radarBadge, segments[index].kind == .codex {
                        radarBadge.draw(in: NSRect(x: xBadge, y: y + 1, width: badgeColW, height: 10), color: ink)
                    } else {
                        row.badge.draw(at: NSPoint(x: xBadge, y: y))
                    }
                    row.value.draw(at: NSPoint(x: xVal + valOffset, y: y))
                    row.reset.draw(at: NSPoint(x: xVal + valColW, y: y))
                }
                return true
            }
            image.cacheMode = .never
            image.accessibilityDescription = imageDescription
            return image
        }

        struct MeasuredSegment {
            let segment: Segment
            let badgeAttr: NSAttributedString
            let badgeWidth: CGFloat
            let graphicWidth: CGFloat
            let textAttr: NSAttributedString?
            let totalWidth: CGFloat
        }

        var measured: [MeasuredSegment] = []
        for seg in segments {
            let isAlert = seg.kind == .alert
            let badgeColor = isAlert ? TidePalette.rgb(0xFF4D5E) : ink
            let badgeAttr = NSAttributedString(string: seg.badge, attributes: [.font: badgeFont, .foregroundColor: badgeColor])
            let badgeWidth: CGFloat = seg.badge.isEmpty ? 0 : max(15, ceil(badgeAttr.size().width) + 7)
            let suffix = seg.stale ? "*" : ""
            let shownVal = seg.short ?? seg.long
            let graphicW: CGFloat = !showIcon ? 0 : (style == .bars ? 28 : style == .bottles ? 20 : style == .mini ? 12 : 21)
            let label = style == .bottles ? bottlesText(seg) + (shownVal == nil ? "" : suffix)
                : shownVal.map { QuotaPresentation.percent($0) + suffix } ?? "--"
            let resetPart = seg.shortReset.map { joiner + $0 } ?? ""
            let colors = style == .legacy ? percentageColors(shownVal, shortWindow: seg.short != nil) : []
            let textAttr = MenuBarRenderer.attributed(label + resetPart, colors: colors, font: numFont, foreground: ink)
            let textW = ceil(textAttr.size().width)
            let total = (badgeWidth > 0 ? badgeWidth + 4 : 0) + graphicW + textW
            measured.append(MeasuredSegment(segment: seg, badgeAttr: badgeAttr, badgeWidth: badgeWidth, graphicWidth: graphicW,
                                            textAttr: textAttr, totalWidth: total))
        }

        let dividerGap: CGFloat = 11
        let width = max(24, measured.reduce(0) { $0 + $1.totalWidth } + CGFloat(max(0, measured.count - 1)) * dividerGap + 4)
        let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
            var cursor: CGFloat = 2
            let track = ink.withAlphaComponent(0.22)
            let (coral, indigo) = accents.colors(dark: dark != false)
            for (index, item) in measured.enumerated() {
                if index > 0 {
                    let lineX = cursor + 4
                    ink.withAlphaComponent(0.22).setFill()
                    NSBezierPath(rect: NSRect(x: lineX, y: 5, width: 1, height: 12)).fill()
                    cursor += dividerGap
                }
                if item.badgeWidth > 0, let radarBadge, item.segment.kind == .codex {
                    radarBadge.draw(in: NSRect(x: cursor, y: 2, width: item.badgeWidth, height: 18), color: ink)
                    cursor += item.badgeWidth + 4
                } else if item.badgeWidth > 0 {
                    let pillColor = item.segment.kind == .alert
                        ? TidePalette.rgb(0xFF4D5E).withAlphaComponent(0.20)
                        : ink.withAlphaComponent(0.14)
                    let pillRect = NSRect(x: cursor, y: 4.5, width: item.badgeWidth, height: 13)
                    pillColor.setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 3.5, yRadius: 3.5).fill()
                    let bSize = item.badgeAttr.size()
                    item.badgeAttr.draw(at: NSPoint(x: cursor + (item.badgeWidth - bSize.width) / 2, y: (22 - bSize.height) / 2))
                    cursor += item.badgeWidth + 4
                }
                if showIcon {
                    switch style {
                    case .bottles:
                        TideMenuPicture.drawBottles(at: cursor, short: item.segment.short, long: item.segment.long,
                                                    ink: ink, colors: (coral, indigo), low: low)
                    case .bars:
                        for (value, y, color) in [(item.segment.long, CGFloat(12), indigo), (item.segment.short, CGFloat(6), coral)] {
                            let rect = NSRect(x: cursor, y: y, width: 24, height: 4)
                            track.setFill()
                            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
                            if let value, value > 0 {
                                color.setFill()
                                NSBezierPath(roundedRect: NSRect(x: cursor, y: y, width: rect.width * value / 100, height: 4), xRadius: 2, yRadius: 2).fill()
                            }
                        }
                    case .mini:
                        if let remaining = item.segment.lowestRemaining {
                            TidePalette.statusRGB(remaining, low: low, high: high)
                                .withAlphaComponent(dimmedSignal ? 0.4 : 1).setFill()
                        } else { track.setFill() }
                        NSBezierPath(ovalIn: NSRect(x: cursor, y: 7, width: 8, height: 8)).fill()
                    default:
                        let center = NSPoint(x: cursor + 8.5, y: 11)
                        for (value, radius, color) in [(item.segment.short, CGFloat(7.2), coral), (item.segment.long, CGFloat(3.6), indigo)] {
                            if radius < 5 && value == nil { continue }
                            let circle = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                            circle.lineWidth = 2.4; track.setStroke(); circle.stroke()
                            if let value, value > 0 {
                                let arc = NSBezierPath()
                                arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 3.6 * value, clockwise: true)
                                arc.lineWidth = 2.4; arc.lineCapStyle = .round; color.setStroke(); arc.stroke()
                            }
                        }
                    }
                    cursor += item.graphicWidth
                }
                if let textAttr = item.textAttr {
                    let tSize = textAttr.size()
                    textAttr.draw(at: NSPoint(x: cursor, y: (22 - tSize.height) / 2))
                    cursor += ceil(tSize.width)
                }
            }
            return true
        }
        image.cacheMode = .never
        image.accessibilityDescription = imageDescription
        return image
    }
}
