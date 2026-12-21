import SwiftUI
import AppKit

@MainActor
struct DualPlatformTopNav: View {
    @ObservedObject var owner: AppState
    @ObservedObject var antigravity: AntigravityState

    private var hasLowAlert: Bool {
        let low = owner.preferences.tideLowThreshold ?? 20
        return antigravity.lowestGroup().map { $0.remaining < low } ?? false
    }

    private var isRefreshing: Bool {
        owner.isRefreshing || antigravity.isRefreshing
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 18) {
                tabButton(.overview, shortcut: "1")
                tabButton(.codex, shortcut: "2")
                tabButton(.antigravity, shortcut: "3", alert: hasLowAlert)
            }
            Spacer(minLength: 8)
            Button { owner.refreshAllAccounts() } label: {
                if isRefreshing {
                    ProgressView().controlSize(.small).frame(width: 28, height: 28)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 28, height: 28)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(TidePalette.secondary)
            .contentShape(Rectangle())
            .disabled(isRefreshing)
            .keyboardShortcut("r")
            .padding(.bottom, 7)
            .accessibilityLabel(L10n.t("刷新双平台额度", en: "Refresh quota for both providers"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(TidePalette.line).frame(height: 1)
        }
        .padding(.bottom, 8)
    }

    private func tabButton(_ tab: PanelPlatformTab, shortcut: KeyEquivalent, alert: Bool = false) -> some View {
        let selected = owner.effectivePlatformTab == tab
        return Button {
            owner.activePlatformTab = tab
        } label: {
            VStack(spacing: 9) {
                HStack(spacing: 5) {
                    Text(tab.title)
                        .font(.system(size: 13, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? TidePalette.ink : TidePalette.tertiary)
                    if alert {
                        Circle()
                            .fill(TidePalette.red)
                            .frame(width: 6, height: 6)
                            .background(TidePalette.red.opacity(0.24), in: Circle().inset(by: -2))
                    }
                }
                Rectangle()
                    .fill(selected ? TidePalette.ink : Color.clear)
                    .frame(height: 2)
                    .clipShape(Capsule())
            }
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut, modifiers: .command)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
struct DualOverviewPanelView: View {
    @ObservedObject var owner: AppState
    @ObservedObject var antigravity: AntigravityState
    let openSettings: () -> Void

    private var compact: Bool { owner.preferences.panelCompact == true }
    private var lowThreshold: Double { owner.preferences.tideLowThreshold ?? 20 }
    private var highThreshold: Double { owner.preferences.tideHighThreshold ?? 50 }

    var body: some View {
        VStack(spacing: compact ? 8 : 10) {
            ResetRadarView(radar: owner.radar) {
                owner.settingsTab = .reminders
                openSettings()
            }
            codexOverviewCard
            antigravityOverviewCard
            resetTimelineCard
            styleSwitcherRow
        }
        .padding(.horizontal, 14)
    }

    private func statusColor(_ remaining: Double?, stale: Bool = false) -> Color {
        guard !stale, let remaining else { return TidePalette.secondary }
        if remaining >= highThreshold { return TidePalette.green }
        if remaining >= lowThreshold { return TidePalette.amber }
        return TidePalette.red
    }

    // MARK: - Codex 总览卡片（跟随「展示风格」同步切换：详细卡片 / 极简双环 / 紧凑色条）
    private var codexOverviewCard: some View {
        let style = owner.preferences.effectiveAntigravityOverviewStyle
        let primary = owner.menuBarAccount
        let primaryID = owner.homeAccounts.first { $0.state === primary }?.id ?? "primary"
        let bucket = primary.bucket
        let backup = owner.orderedBackupAccounts.first
        let credits = primary.verified ? primary.snapshot?.resetCredits : nil
        let hotCreditDays = credits?.availableDetails.compactMap { credit -> Int? in
            guard let sec = credit.expiryDate?.timeIntervalSince(primary.now), sec > 0, sec <= 72 * 3600 else { return nil }
            return Int(sec / 86400)
        }.min()
        let creditExpiry = hotCreditDays.map { days in
            let amount = days == 0 ? "<1" : String(days)
            return L10n.t(" · \(amount)天临期", en: " · Expires in \(amount)d")
        } ?? ""
        let activitySummary = primary.tokenActivity?.summary
        let projection = primary.tideProjection

        return Button {
            owner.activePlatformTab = .codex
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    TideAvatar(index: owner.tideAvatarIndex(primaryID), size: 26)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Codex · " + (primary.snapshot?.accountLabel ?? L10n.t("等待核验", en: "Awaiting verification")))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TidePalette.ink)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(primary.verified ? TidePalette.green : TidePalette.amber)
                                .frame(width: 6, height: 6)
                            Text(codexSubtitle(primary: primary, summary: activitySummary))
                                .font(.system(size: 10.5))
                                .foregroundStyle(TidePalette.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if let plan = primary.snapshot?.planType {
                        Text(plan.uppercased())
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(LinearGradient(colors: [TidePalette.coral, TidePalette.indigo], startPoint: .leading, endPoint: .trailing),
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                }

                switch style {
                case .detail:
                    HStack(spacing: 8) {
                        codexWindowMeter(
                            title: L10n.t("浪 · ", en: "Wave · ") + (bucket?.primary?.shortLabel ?? "5h"),
                            window: bucket?.primary,
                            verified: primary.verified && !primary.isSigningOut,
                            now: primary.now,
                            barColor: TidePalette.coral,
                            footer: codexShortFooter(window: bucket?.primary, verified: primary.verified, now: primary.now, projection: projection)
                        )
                        if !primary.isFreeAccount {
                            codexWindowMeter(
                                title: L10n.t("潮 · ", en: "Tide · ") + (bucket?.secondary?.shortLabel ?? "7d"),
                                window: bucket?.secondary,
                                verified: primary.verified && !primary.isSigningOut,
                                now: primary.now,
                                barColor: TidePalette.indigo,
                                footer: codexLongFooter(window: bucket?.secondary, verified: primary.verified, now: primary.now)
                            )
                        }
                    }
                case .rings:
                    codexCleanRings(primary: primary, primaryID: primaryID, backup: backup, projection: projection)
                case .bars:
                    codexCompactBars(primary: primary, primaryID: primaryID, backup: backup, projection: projection)
                }

                if style == .detail && (backup != nil || credits?.availableCount != nil) {
                    Divider().overlay(TidePalette.line)
                    HStack {
                        if let backup {
                            let letter = owner.tideAvatarLabel(backup.id)
                            let shortText = QuotaPresentation.value(backup.state.bucket?.primary, verified: backup.state.verified, now: backup.state.now)
                            let longText = QuotaPresentation.value(backup.state.bucket?.secondary, verified: backup.state.verified, now: backup.state.now)
                            HStack(spacing: 3) {
                                Text(L10n.t("备号 \(letter):", en: "Backup \(letter):"))
                                Text("5h \(shortText)")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(statusColor(backup.state.bucket?.primary?.remaining, stale: !backup.state.verified))
                                Text("/ 7d \(longText)")
                            }
                        } else {
                            Text(primary.updateStatus.title)
                        }
                        Spacer(minLength: 4)
                        if let count = credits?.availableCount {
                            Text(L10n.t("\(count) 张重置卡", en: "Reset credits: \(count)") + creditExpiry)
                                .fontWeight(hotCreditDays != nil ? .bold : .regular)
                                .foregroundStyle(hotCreditDays != nil ? TidePalette.coral : TidePalette.secondary)
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(TidePalette.secondary)
                    .monospacedDigit()
                } else if style != .detail, let count = credits?.availableCount {
                    Divider().overlay(TidePalette.line)
                    HStack {
                        Text(L10n.t("\(count) 张重置卡", en: "Reset credits: \(count)") + creditExpiry)
                            .fontWeight(hotCreditDays != nil ? .bold : .regular)
                            .foregroundStyle(hotCreditDays != nil ? TidePalette.coral : TidePalette.secondary)
                        Spacer()
                        Text(primary.updateStatus.title).foregroundStyle(TidePalette.tertiary)
                    }
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 18, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(TidePalette.line) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func codexCleanRings(primary: AppState, primaryID: String, backup: (id: String, state: AppState)?, projection: TideQuotaHistory.Projection?) -> some View {
        let rows: [(title: String, account: AppState, isCurrent: Bool, proj: TideQuotaHistory.Projection?)] =
            [(L10n.t("主号 ", en: "Primary ") + owner.tideAvatarLabel(primaryID), primary, true, projection)]
            + (backup.map { [(L10n.t("备号 ", en: "Backup ") + owner.tideAvatarLabel($0.id), $0.state, false, $0.state.tideProjection)] } ?? [])
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                let b = item.account.bucket
                let valid = item.account.verified && !item.account.isSigningOut
                let shortRem = valid ? b?.primary?.remaining : nil
                let longRem = valid ? b?.secondary?.remaining : nil
                let lowShort = shortRem.map { $0 < lowThreshold } ?? false
                if index > 0 { Divider().overlay(TidePalette.line) }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(item.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(TidePalette.ink)
                            if item.isCurrent {
                                Circle().fill(TidePalette.green).frame(width: 6, height: 6)
                            }
                            if lowShort {
                                Text(L10n.t("告急", en: "Low"))
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(TidePalette.red)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(TidePalette.red.opacity(0.15), in: Capsule())
                            }
                        }
                        Text(codexShortFooter(window: b?.primary, verified: valid, now: item.account.now, projection: item.proj))
                            .font(.system(size: 10.5))
                            .foregroundStyle(lowShort ? TidePalette.red : TidePalette.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        if let p = b?.primary {
                            let t = QuotaPresentation.value(p, verified: valid, now: item.account.now)
                            Text("\(p.shortLabel) \(t)")
                                .fontWeight(.bold)
                                .foregroundStyle(statusColor(shortRem, stale: !valid))
                        }
                        if !item.account.isFreeAccount, let s = b?.secondary {
                            let t = QuotaPresentation.value(s, verified: valid, now: item.account.now)
                            Text("\(s.shortLabel) \(t)")
                                .fontWeight(.semibold)
                                .foregroundStyle(statusColor(longRem, stale: !valid))
                        }
                    }
                    .font(.system(size: 11, design: .monospaced))
                    TideRings(short: shortRem ?? longRem, long: item.account.isFreeAccount ? nil : longRem, size: 32, stroke: 3.5)
                }
                .padding(.vertical, 7)
            }
        }
    }

    private func codexCompactBars(primary: AppState, primaryID: String, backup: (id: String, state: AppState)?, projection: TideQuotaHistory.Projection?) -> some View {
        let rows: [(title: String, account: AppState, isCurrent: Bool, proj: TideQuotaHistory.Projection?)] =
            [(L10n.t("主号 ", en: "Primary ") + owner.tideAvatarLabel(primaryID), primary, true, projection)]
            + (backup.map { [(L10n.t("备号 ", en: "Backup ") + owner.tideAvatarLabel($0.id), $0.state, false, $0.state.tideProjection)] } ?? [])
        return VStack(spacing: 10) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                let b = item.account.bucket
                let valid = item.account.verified && !item.account.isSigningOut
                let lowShort = valid && (b?.primary?.remaining.map { $0 < lowThreshold } ?? false)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        HStack(spacing: 5) {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(TidePalette.ink)
                            if item.isCurrent {
                                Circle().fill(TidePalette.green).frame(width: 6, height: 6)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(codexShortFooter(window: b?.primary, verified: valid, now: item.account.now, projection: item.proj))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(lowShort ? TidePalette.red : TidePalette.tertiary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        if let p = b?.primary {
                            codexCompactBarSegment(label: p.shortLabel, window: p, verified: valid, now: item.account.now, color: lowShort ? TidePalette.red : TidePalette.coral)
                        }
                        if !item.account.isFreeAccount, let s = b?.secondary {
                            codexCompactBarSegment(label: s.shortLabel, window: s, verified: valid, now: item.account.now, color: TidePalette.indigo)
                        }
                    }
                }
            }
        }
    }

    private func codexCompactBarSegment(label: String, window: QuotaWindow, verified: Bool, now: Date, color: Color) -> some View {
        let text = QuotaPresentation.value(window, verified: verified, now: now)
        let rem = text == "--" ? nil : window.remaining
        let frac = max(0, min(1, (rem ?? 0) / 100))
        return HStack(spacing: 6) {
            Text(label).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(TidePalette.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TidePalette.tank)
                    Capsule().fill(color).frame(width: geo.size.width * frac)
                }
            }.frame(height: 5)
            Text(text)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(statusColor(rem, stale: !verified))
        }
    }

    private func codexSubtitle(primary: AppState, summary: TokenActivity.Summary?) -> String {
        var parts = [primary.verified ? L10n.t("当前登录", en: "Active login") : primary.updateStatus.title]
        if let lifetime = summary?.lifetimeTokens, lifetime.isFinite, lifetime > 0 {
            parts.append(L10n.t("累计 ", en: "Total ") + TokenActivity.count(lifetime))
        }
        if let streak = TokenActivity.valid(summary?.currentStreakDays) {
            parts.append(L10n.t("连续 \(Int(streak)) 天", en: "\(Int(streak))d streak"))
        }
        return parts.joined(separator: " · ")
    }

    private func codexShortFooter(window: QuotaWindow?, verified: Bool, now: Date, projection: TideQuotaHistory.Projection?) -> String {
        guard verified, let date = window?.resetDate, date > now else {
            return QuotaPresentation.resetLabel(window, now: now)
        }
        let reset = QuotaPresentation.time(date) + L10n.t(" 重置", en: " reset")
        if let projection {
            if let exhaust = projection.exhaustion {
                return L10n.t("预计 \(QuotaPresentation.time(exhaust)) 用完", en: "May run out at \(QuotaPresentation.time(exhaust))")
            }
            return reset + L10n.t(" · 预计剩 ", en: " · Forecast remaining: ") + QuotaPresentation.percent(projection.remainingAtReset)
        }
        return (QuotaPresentation.resetCountdown(window, now: now) ?? "") + " · " + reset
    }

    private func codexLongFooter(window: QuotaWindow?, verified: Bool, now: Date) -> String {
        guard verified, let date = window?.resetDate, date > now else {
            return QuotaPresentation.resetLabel(window, now: now)
        }
        let dayLabel = AppLocalization.formatDate(date, format: "MM-dd HH:mm")
        let countdown = compactDuration(date.timeIntervalSince(now))
        return L10n.t("\(countdown) · \(dayLabel) 重置", en: "\(countdown) · Resets \(dayLabel)")
    }

    private func codexWindowMeter(title: String, window: QuotaWindow?, verified: Bool, now: Date, barColor: Color, footer: String) -> some View {
        let text = QuotaPresentation.value(window, verified: verified, now: now)
        let remaining = text == "--" ? nil : window?.remaining
        let fraction = max(0, min(1, (remaining ?? 0) / 100))
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(barColor).frame(width: 6.5, height: 6.5)
                    Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(TidePalette.secondary)
                }
                Spacer(minLength: 2)
                Text(text)
                    .font(.system(size: 16.5, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(!verified ? TidePalette.secondary : (remaining.map { $0 < lowThreshold } == true ? TidePalette.red : TidePalette.ink))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TidePalette.tank)
                    Capsule().fill(barColor).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 5.5)
            Text(footer)
                .font(.system(size: 10))
                .foregroundStyle(TidePalette.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TidePalette.surface, in: RoundedRectangle(cornerRadius: 13, style: .circular))
    }

    // MARK: - Antigravity 总览卡片（三种可记住展示风格：双列详细 / 极简双环 / 紧凑色条）
    private var antigravityOverviewCard: some View {
        let style = owner.preferences.effectiveAntigravityOverviewStyle
        let unread = antigravity.groups.isEmpty
        let stale = !antigravity.verified || antigravity.isStale
        let pinnedName = antigravity.pinnedGroup?.shortTag ?? owner.preferences.effectiveAntigravityPinnedGroup

        return VStack(alignment: .leading, spacing: 11) {
            Button {
                owner.activePlatformTab = .antigravity
            } label: {
                HStack(spacing: 9) {
                    Text("G")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(LinearGradient(colors: [TidePalette.green, TidePalette.color(0x3B82F6)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 8, style: .circular))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Antigravity · " + (unread ? L10n.t("未连接", en: "Disconnected") : (antigravity.snapshot?.accountLabel ?? L10n.t("等待核验", en: "Awaiting verification"))))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(TidePalette.ink)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(unread ? TidePalette.red : stale ? TidePalette.amber : TidePalette.green)
                                .frame(width: 6, height: 6)
                            Text(antigravity.sourceMode.shortTitle + (unread ? " · " + antigravity.statusTitle : (stale ? L10n.t(" · 缓存", en: " · Cached") : L10n.t(" · 菜单栏固定 \(pinnedName)", en: " · Menu bar: \(pinnedName)"))))
                                .font(.system(size: 10.5))
                                .foregroundStyle(TidePalette.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if !unread {
                        let tierText = antigravityDisplayTier(owner: owner, antigravity: antigravity)
                        Text(tierText)
                            .font(.system(size: 10, weight: .bold)).tracking(0.3)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(LinearGradient(colors: [TidePalette.coral, TidePalette.indigo], startPoint: .leading, endPoint: .trailing),
                                        in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if unread {
                Button {
                    owner.activePlatformTab = .antigravity
                } label: {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .padding(.top, 1)
                        Text(antigravity.statusDetail)
                            .font(.system(size: 11))
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(TidePalette.amber)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TidePalette.amber.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            } else {
                switch style {
                case .detail:
                    antigravityDetailColumns(stale: stale)
                case .rings:
                    antigravityCleanRings(stale: stale)
                case .bars:
                    antigravityCompactBars(stale: stale)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 18, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(TidePalette.line) }
    }

    // 风格 A：两列并排详细对照卡（与 Codex 两列完美对齐、零三层套娃）
    private func antigravityDetailColumns(stale: Bool) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: min(2, max(1, antigravity.groups.count)))
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(antigravity.groups) { group in
                let pinned = group.id == antigravity.pinnedGroupID
                let projection = antigravity.projection(for: group)
                let shortRem = group.primary?.remaining
                let isLow = shortRem.map { $0 < lowThreshold } ?? false

                Button {
                    antigravity.selectedGroupID = group.id
                    owner.activePlatformTab = .antigravity
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Text(group.name.replacingOccurrences(of: " / GPT", with: ""))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(TidePalette.ink)
                                    .lineLimit(1)
                                if pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(TidePalette.green)
                                }
                            }
                            Spacer(minLength: 2)
                            agPaceBadge(group: group, projection: projection)
                        }

                        if let primary = group.primary {
                            agColumnMetric(
                                label: primary.shortLabel,
                                window: primary,
                                verified: antigravity.verified,
                                stale: stale,
                                barColor: isLow ? TidePalette.red : TidePalette.coral
                            )
                        }
                        if let secondary = group.secondary {
                            agColumnMetric(
                                label: secondary.shortLabel,
                                window: secondary,
                                verified: antigravity.verified,
                                stale: stale,
                                barColor: TidePalette.indigo
                            )
                        }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TidePalette.surface, in: RoundedRectangle(cornerRadius: 13, style: .circular))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(group.name) · \(group.modelsDescription)")
            }
        }
    }

    private func agColumnMetric(label: String, window: QuotaWindow, verified: Bool, stale: Bool, barColor: Color) -> some View {
        let text = QuotaPresentation.value(window, verified: verified || stale, now: antigravity.now)
        let rem = text == "--" ? nil : window.remaining
        let fraction = max(0, min(1, (rem ?? 0) / 100))
        let foot: String
        if let date = window.resetDate, date > antigravity.now {
            let cd = compactDuration(date.timeIntervalSince(antigravity.now))
            let at = (window.windowDurationMins ?? 300) >= 1440
                ? AppLocalization.formatDate(date, format: "MM-dd HH:mm")
                : QuotaPresentation.time(date)
            foot = "\(cd) · \(at)"
        } else {
            foot = QuotaPresentation.resetLabel(window, now: antigravity.now)
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(barColor).frame(width: 6, height: 6)
                    Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(TidePalette.secondary)
                }
                Spacer(minLength: 2)
                Text(text + (stale && text != "--" ? "*" : ""))
                    .font(.system(size: 14, weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(stale ? TidePalette.secondary : (rem.map { $0 < lowThreshold } == true ? TidePalette.red : TidePalette.ink))
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TidePalette.tank)
                    Capsule().fill(barColor).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 4.5)
            Text(foot)
                .font(.system(size: 9.8, design: .monospaced))
                .foregroundStyle(TidePalette.tertiary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func agPaceBadge(group: AntigravityQuotaGroup, projection: TideQuotaHistory.Projection?) -> some View {
        if group.isWeekOnly {
            Text(L10n.t("周额", en: "Weekly"))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(TidePalette.green)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(TidePalette.green.opacity(0.14), in: Capsule())
        } else if let projection {
            if let exhaust = projection.exhaustion {
                Text(QuotaPresentation.time(exhaust) + L10n.t("完", en: " depleted"))
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(TidePalette.red)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(TidePalette.red.opacity(0.15), in: Capsule())
            } else {
                Text(L10n.t("剩 ", en: "Left: ") + QuotaPresentation.percent(projection.remainingAtReset))
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(TidePalette.green)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(TidePalette.green.opacity(0.14), in: Capsule())
            }
        } else if let minRem = group.minimumRemaining(at: antigravity.now), minRem < lowThreshold {
            Text(L10n.t("告急", en: "Low"))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(TidePalette.red)
                .padding(.horizontal, 6).padding(.vertical, 1.5)
                .background(TidePalette.red.opacity(0.15), in: Capsule())
        }
    }

    // 风格 B：极简双环行
    private func antigravityCleanRings(stale: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(antigravity.groups.enumerated()), id: \.element.id) { index, group in
                let pinned = group.id == antigravity.pinnedGroupID
                let projection = antigravity.projection(for: group)
                let shortRem = group.primary?.remaining
                let longRem = group.secondary?.remaining
                let lowShort = shortRem.map { $0 < lowThreshold } ?? false

                if index > 0 { Divider().overlay(TidePalette.line) }
                Button {
                    antigravity.selectedGroupID = group.id
                    owner.activePlatformTab = .antigravity
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(group.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(TidePalette.ink)
                                if pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(TidePalette.green)
                                }
                                if lowShort {
                                    Text(L10n.t("告急", en: "Low"))
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(TidePalette.red)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(TidePalette.red.opacity(0.15), in: Capsule())
                                }
                            }
                            Text(agResetSummary(group: group, projection: projection))
                                .font(.system(size: 10.5))
                                .foregroundStyle(lowShort ? TidePalette.red : TidePalette.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            if let primary = group.primary {
                                let t = QuotaPresentation.value(primary, verified: antigravity.verified || stale, now: antigravity.now)
                                Text("\(primary.shortLabel) \(t)\(stale && t != "--" ? "*" : "")")
                                    .fontWeight(.bold)
                                    .foregroundStyle(statusColor(shortRem, stale: stale))
                            }
                            if let secondary = group.secondary {
                                let t = QuotaPresentation.value(secondary, verified: antigravity.verified || stale, now: antigravity.now)
                                Text("\(secondary.shortLabel) \(t)\(stale && t != "--" ? "*" : "")")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(statusColor(longRem, stale: stale))
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        TideRings(short: shortRem ?? longRem, long: group.primary == nil ? nil : longRem, size: 32, stroke: 3.5)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // 风格 C：紧凑色条
    private func antigravityCompactBars(stale: Bool) -> some View {
        VStack(spacing: 11) {
            ForEach(antigravity.groups) { group in
                let pinned = group.id == antigravity.pinnedGroupID
                let projection = antigravity.projection(for: group)
                let lowShort = group.primary?.remaining.map { $0 < lowThreshold } ?? false

                Button {
                    antigravity.selectedGroupID = group.id
                    owner.activePlatformTab = .antigravity
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            HStack(spacing: 5) {
                                Text(group.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(TidePalette.ink)
                                if pinned {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(TidePalette.green)
                                }
                            }
                            Spacer(minLength: 4)
                            Text(agResetSummary(group: group, projection: projection))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(lowShort ? TidePalette.red : TidePalette.tertiary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            if let primary = group.primary {
                                compactBarSegment(
                                    label: primary.shortLabel,
                                    window: primary,
                                    stale: stale,
                                    color: lowShort ? TidePalette.red : TidePalette.coral
                                )
                            }
                            if let secondary = group.secondary {
                                compactBarSegment(
                                    label: secondary.shortLabel,
                                    window: secondary,
                                    stale: stale,
                                    color: TidePalette.indigo
                                )
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func compactBarSegment(label: String, window: QuotaWindow, stale: Bool, color: Color) -> some View {
        let text = QuotaPresentation.value(window, verified: antigravity.verified || stale, now: antigravity.now)
        let rem = text == "--" ? nil : window.remaining
        let frac = max(0, min(1, (rem ?? 0) / 100))
        return HStack(spacing: 6) {
            Text(label).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(TidePalette.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TidePalette.tank)
                    Capsule().fill(color).frame(width: geo.size.width * frac)
                }
            }.frame(height: 5)
            Text(text + (stale && text != "--" ? "*" : ""))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(statusColor(rem, stale: stale))
        }
    }

    private func agResetSummary(group: AntigravityQuotaGroup, projection: TideQuotaHistory.Projection?) -> String {
        if let exhaust = projection?.exhaustion {
            return L10n.t("预计 \(QuotaPresentation.time(exhaust)) 用完", en: "May run out at \(QuotaPresentation.time(exhaust))")
        }
        if let date = group.primary?.resetDate, date > antigravity.now {
            let base = QuotaPresentation.time(date) + L10n.t(" 重置", en: " reset")
            if let proj = projection {
                return base + L10n.t(" · 预计剩 ", en: " · Forecast remaining: ") + QuotaPresentation.percent(proj.remainingAtReset)
            }
            return base
        }
        if let date = group.secondary?.resetDate, date > antigravity.now {
            return AppLocalization.formatDate(date, format: "MM-dd HH:mm") + L10n.t(" 重置", en: " reset")
        }
        return group.modelsDescription
    }

    // MARK: - 今日重置时间轴
    private struct TimelineNode: Identifiable {
        let id: String
        let date: Date
        let timeText: String
        let label: String
        let color: Color
        let isDanger: Bool
        let action: () -> Void
    }

    private var resetTimelineCard: some View {
        let now = owner.now
        let codex = owner.menuBarAccount
        var upcoming: [TimelineNode] = []

        if codex.verified, let reset = codex.bucket?.primary?.resetDate, reset > now {
            upcoming.append(TimelineNode(
                id: "codex-reset",
                date: reset,
                timeText: QuotaPresentation.time(reset),
                label: L10n.t("Codex 重置", en: "Codex reset"),
                color: TidePalette.coral,
                isDanger: false
            ) { owner.activePlatformTab = .codex })
        }

        var urgentAlert: (group: AntigravityQuotaGroup, date: Date)?
        for group in antigravity.groups where antigravity.verified {
            if let proj = antigravity.projection(for: group), let exhaust = proj.exhaustion, exhaust > now {
                if urgentAlert == nil || exhaust < urgentAlert!.date {
                    urgentAlert = (group, exhaust)
                }
                upcoming.append(TimelineNode(
                    id: "ag-exhaust-" + group.id,
                    date: exhaust,
                    timeText: QuotaPresentation.time(exhaust),
                    label: L10n.t("\(group.shortTag) 见底", en: "\(group.shortTag) depleted"),
                    color: TidePalette.red,
                    isDanger: true
                ) {
                    antigravity.selectedGroupID = group.id
                    owner.activePlatformTab = .antigravity
                })
            } else if let reset = group.primary?.resetDate ?? group.secondary?.resetDate, reset > now {
                let text = group.primary?.resetDate != nil
                    ? QuotaPresentation.time(reset)
                    : String(ResetCreditSummary.expiryLabel(reset).dropFirst(5))
                upcoming.append(TimelineNode(
                    id: "ag-reset-" + group.id,
                    date: reset,
                    timeText: text,
                    label: L10n.t("\(group.shortTag) 重置", en: "\(group.shortTag) reset"),
                    color: group.id == "gemini" ? TidePalette.green : TidePalette.indigo,
                    isDanger: false
                ) {
                    antigravity.selectedGroupID = group.id
                    owner.activePlatformTab = .antigravity
                })
            }
        }

        let sorted = upcoming.sorted { $0.date < $1.date }.prefix(3)
        let nodes = [TimelineNode(id: "now", date: now, timeText: QuotaPresentation.time(now), label: L10n.t("现在", en: "Now"), color: TidePalette.ink, isDanger: false, action: {})] + sorted

        let message: String
        if let urgent = urgentAlert {
            message = L10n.t("\(urgent.group.name) 预计 \(QuotaPresentation.time(urgent.date)) 见底，建议先分流到其他健康模型组或 Codex。", en: "\(urgent.group.name) may run out at \(QuotaPresentation.time(urgent.date)). Consider another model group or Codex.")
        } else if antigravity.groups.isEmpty {
            message = L10n.t("当前仅显示 Codex 节点；接入 Antigravity 后将合并展示各组重置顺序。", en: "Connect Antigravity to see reset times alongside Codex.")
        } else if let first = sorted.first {
            message = L10n.t("最近一次额度刷新在 \(first.timeText)（\(first.label)），当前双平台节奏安全。", en: "Next: \(first.label) at \(first.timeText). Both providers are on track.")
        } else {
            message = L10n.t("正在等待最新核验时间点。", en: "Waiting for verified reset times.")
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("今日重置时间轴", en: "Reset Timeline"))
                    .font(TideTypography.section)
                    .foregroundStyle(TidePalette.secondary)
                Spacer()
                Text(urgentAlert != nil ? L10n.t("将提前见底", en: "May run out early") : L10n.t("✓ 节奏安全", en: "✓ On track"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(urgentAlert != nil ? TidePalette.red : TidePalette.green)
                    .padding(.horizontal, 8).padding(.vertical, 2.5)
                    .background((urgentAlert != nil ? TidePalette.red : TidePalette.green).opacity(0.15), in: Capsule())
            }
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(TidePalette.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ZStack(alignment: .top) {
                Rectangle()
                    .fill(TidePalette.line)
                    .frame(height: 1.5)
                    .padding(.horizontal, 8)
                    .padding(.top, 5)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                        let alignment: HorizontalAlignment = index == 0 ? .leading : (index == nodes.count - 1 ? .trailing : .center)
                        Button(action: node.action) {
                            VStack(alignment: alignment, spacing: 3) {
                                Circle()
                                    .fill(node.isDanger ? TidePalette.red : TidePalette.card)
                                    .frame(width: 9, height: 9)
                                    .overlay {
                                        Circle().strokeBorder(node.color, lineWidth: 2)
                                    }
                                Text(node.timeText)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(node.isDanger ? TidePalette.red : TidePalette.ink)
                                    .padding(.top, 2)
                                Text(node.label)
                                    .font(.system(size: 10))
                                    .foregroundStyle(node.isDanger ? TidePalette.red : TidePalette.tertiary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : alignment == .trailing ? .trailing : .center)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 18, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(TidePalette.line) }
    }

    // MARK: - 底部展示风格持久切换（同时控制 Codex 与 Antigravity 总览卡片）
    private var styleSwitcherRow: some View {
        HStack {
            Text(L10n.t("展示风格 · 自动记住", en: "Display Style · Saved Automatically"))
                .font(.system(size: 11))
                .foregroundStyle(TidePalette.tertiary)
            Spacer()
            HStack(spacing: 3) {
                ForEach(AntigravityOverviewStyle.allCases) { style in
                    let selected = owner.preferences.effectiveAntigravityOverviewStyle == style
                    Button {
                        owner.preferences.effectiveAntigravityOverviewStyle = style
                    } label: {
                        Text(style.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(selected ? TidePalette.ink : TidePalette.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3.5)
                            .background(selected ? TidePalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .shadow(color: selected ? .black.opacity(0.06) : .clear, radius: 1.5, y: 0.5)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(TidePalette.surface, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 2)
    }

    private func compactDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, min(4_300_000_000, seconds / 60)).rounded(.up))
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24)d\(hours % 24)h" }
        if hours > 0 { return "\(hours)h\(minutes % 60)m" }
        return "\(minutes)m"
    }
}

// MARK: - Antigravity 详情页（v3：44pt 双模型组顶栏与 Codex 严丝合缝对齐 + 极简对照卡 + 轻量来源行）
@MainActor
struct AntigravityDetailPanelView: View {
    @ObservedObject var owner: AppState
    @ObservedObject var antigravity: AntigravityState
    let openSettings: () -> Void

    private var compact: Bool { owner.preferences.panelCompact == true }
    private var lowThreshold: Double { owner.preferences.tideLowThreshold ?? 20 }

    var body: some View {
        VStack(spacing: compact ? 8 : 10) {
            if antigravity.groups.isEmpty {
                emptyOrSetupCard
            } else if let group = antigravity.selectedGroup {
                agGroupSwitcher(selected: group)
                if !antigravity.verified || antigravity.isStale || antigravity.lastFailure != nil {
                    staleOrWarningBanner
                }
                tanksRow(group)
                if !group.isWeekOnly {
                    forecastCard(for: group)
                }
                agCompareCard
                agMetaLine
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
    }

    // 44pt 双模型组切换器（带行尾图钉固定菜单栏 G，与 Codex 44pt 账号药丸水平对齐）
    private func agGroupSwitcher(selected: AntigravityQuotaGroup) -> some View {
        let stale = !antigravity.verified || antigravity.isStale
        return HStack(spacing: 4) {
            ForEach(antigravity.groups) { group in
                let active = group.id == selected.id
                let pinned = group.id == antigravity.pinnedGroupID
                let shortRem = group.primary?.remaining
                let isLow = !stale && (shortRem.map { $0 < lowThreshold } ?? false)
                let shortStr = group.primary.map { QuotaPresentation.value($0, verified: antigravity.verified || stale, now: antigravity.now) }
                let longStr = group.secondary.map { QuotaPresentation.value($0, verified: antigravity.verified || stale, now: antigravity.now) }
                let joinedSub = [shortStr.map { "5h \($0)" }, longStr.map { "7d \($0)" }].compactMap { $0 }.joined(separator: " · ")
                let subLine = joinedSub.isEmpty ? "--" : joinedSub

                HStack(spacing: 6) {
                    Button {
                        antigravity.selectedGroupID = group.id
                    } label: {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(group.name)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(active ? TidePalette.ink : TidePalette.secondary)
                                .lineLimit(1)
                            Text(subLine)
                                .font(.system(size: 10, weight: isLow ? .bold : .regular, design: .monospaced))
                                .foregroundStyle(isLow ? TidePalette.red : TidePalette.tertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        owner.preferences.effectiveAntigravityPinnedGroup = group.id
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .font(.system(size: 10))
                            .foregroundStyle(pinned ? TidePalette.green : TidePalette.tertiary)
                            .frame(width: 22, height: 22)
                            .background(pinned ? TidePalette.green.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(pinned ? L10n.t("已固定到菜单栏 G", en: "Pinned to menu bar G") : L10n.t("固定到菜单栏 G", en: "Pin to menu bar G"))
                }
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(active ? TidePalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .circular))
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(TidePalette.line)
                    }
                }
                .shadow(color: active ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
            }
        }
        .padding(4)
        .frame(height: 44)
        .background(TidePalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .circular))
    }

    private var emptyOrSetupCard: some View {
        let failure = antigravity.lastFailure
        let title: String
        switch failure {
        case .missingCLI: title = L10n.t("未检测到 Antigravity CLI", en: "Antigravity CLI not found")
        case .authRequired: title = L10n.t("等待完成 Google 登录", en: "Waiting for Google sign-in")
        case .statuslineWaiting: title = L10n.t("等待状态栏 JSON 推送", en: "Waiting for status bar JSON")
        default: title = antigravity.isRefreshing ? L10n.t("正在核验 Antigravity…", en: "Verifying Antigravity…") : L10n.t("连接 Antigravity", en: "Connect Antigravity")
        }

        return VStack(spacing: 10) {
            TideRings(short: failure == .missingCLI ? nil : 100, long: failure == .missingCLI ? nil : 100, size: 58, stroke: 5.5)
            Text(title).font(.system(size: 15, weight: .bold))
            Text(antigravity.statusDetail)
                .font(.system(size: 12))
                .foregroundStyle(TidePalette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let hint = antigravity.actionHint {
                Text(hint)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TidePalette.green)
            }
            HStack(spacing: 8) {
                Button(antigravity.isRefreshing ? L10n.t("正在核验…", en: "Verifying…") : L10n.t("重新检测", en: "Check Again")) {
                    antigravity.actionHint = nil
                    antigravity.refresh(manual: true)
                }
                .buttonStyle(OrbitActionStyle(prominent: true))
                .disabled(antigravity.isRefreshing)

                if failure == .authRequired {
                    Button(L10n.t("复制登录命令", en: "Copy Sign-In Command")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("agy", forType: .string)
                        antigravity.actionHint = L10n.t("已复制 agy 命令，请在终端启动并完成登录", en: "agy command copied. Run it in Terminal and sign in.")
                    }
                    .buttonStyle(OrbitActionStyle())
                } else if antigravity.sourceMode == .statusline {
                    Button(L10n.t("复制 /statusline 配置", en: "Copy /statusline Configuration")) {
                        let cmd = AntigravityClient.statuslineConfigureCommand()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        antigravity.actionHint = L10n.t("已复制配置命令，请在 agy 内粘贴执行", en: "Configuration command copied. Paste it into agy.")
                    }
                    .buttonStyle(OrbitActionStyle())
                } else {
                    Button(L10n.t("打开连接设置", en: "Open Connection Settings")) {
                        owner.settingsTab = .connection
                        openSettings()
                    }
                    .buttonStyle(OrbitActionStyle())
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .circular).strokeBorder(TidePalette.line) }
    }

    private var staleOrWarningBanner: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .padding(.top, 1)
            Text(antigravity.statusDetail)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(TidePalette.amber)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TidePalette.amber.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
    }

    private func tanksRow(_ group: AntigravityQuotaGroup) -> some View {
        let stale = !antigravity.verified || antigravity.isStale
        return HStack(spacing: 10) {
            if let primary = group.primary {
                TideWindowTank(
                    window: primary,
                    verified: antigravity.verified || stale,
                    now: antigravity.now,
                    title: L10n.t("浪 · ", en: "Wave · ") + primary.label.replacingOccurrences(of: L10n.t("窗口", en: " window"), with: ""),
                    kind: .short,
                    stale: stale
                )
            }
            if let secondary = group.secondary {
                TideWindowTank(
                    window: secondary,
                    verified: antigravity.verified || stale,
                    now: antigravity.now,
                    title: L10n.t("潮 · ", en: "Tide · ") + secondary.label.replacingOccurrences(of: L10n.t("窗口", en: " window"), with: ""),
                    kind: .long,
                    stale: stale
                )
            }
        }
    }

    // 极简「模型组对照」双行色条卡（零重复图钉、零长文案）
    private var agCompareCard: some View {
        let stale = !antigravity.verified || antigravity.isStale
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("模型组对照", en: "Model Groups"))
                    .font(TideTypography.section)
                    .foregroundStyle(TidePalette.secondary)
                Spacer()
                Text(L10n.t("5h / 7d 剩余", en: "5h / 7d Remaining"))
                    .font(TideTypography.metadata)
                    .foregroundStyle(TidePalette.tertiary)
            }
            VStack(spacing: 0) {
                ForEach(Array(antigravity.groups.enumerated()), id: \.element.id) { index, group in
                    let pinned = group.id == antigravity.pinnedGroupID
                    let lowShort = !stale && (group.primary?.remaining.map { $0 < lowThreshold } ?? false)
                    if index > 0 { Divider().overlay(TidePalette.line) }
                    Button {
                        antigravity.selectedGroupID = group.id
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(group.name)
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundStyle(TidePalette.ink)
                                        .lineLimit(1)
                                    if pinned {
                                        Circle()
                                            .fill(TidePalette.green)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                if let reset = group.primary?.resetDate ?? group.secondary?.resetDate, reset > antigravity.now {
                                    let t = group.primary?.resetDate != nil
                                        ? QuotaPresentation.time(reset)
                                        : String(ResetCreditSummary.expiryLabel(reset).dropFirst(5))
                                    Text(t + L10n.t(" 重置", en: " reset"))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(TidePalette.tertiary)
                                }
                            }
                            .frame(width: 92, alignment: .leading)

                            VStack(spacing: 5) {
                                if let primary = group.primary {
                                    compareBarLine(
                                        label: primary.shortLabel,
                                        window: primary,
                                        stale: stale,
                                        barColor: lowShort ? TidePalette.red : TidePalette.coral,
                                        valueColor: lowShort ? TidePalette.red : (stale ? TidePalette.secondary : TidePalette.ink),
                                        bold: true
                                    )
                                }
                                if let secondary = group.secondary {
                                    compareBarLine(
                                        label: secondary.shortLabel,
                                        window: secondary,
                                        stale: stale,
                                        barColor: TidePalette.indigo,
                                        valueColor: TidePalette.secondary,
                                        bold: false
                                    )
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 18, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(TidePalette.line) }
    }

    private func compareBarLine(label: String, window: QuotaWindow, stale: Bool, barColor: Color, valueColor: Color, bold: Bool) -> some View {
        let text = QuotaPresentation.value(window, verified: antigravity.verified || stale, now: antigravity.now)
        let rem = text == "--" ? nil : window.remaining
        let frac = max(0, min(1, (rem ?? 0) / 100))
        return HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(TidePalette.secondary)
                .frame(width: 20, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(TidePalette.tank)
                    Capsule().fill(barColor).frame(width: geo.size.width * frac)
                }
            }
            .frame(height: 5)
            Text(text + (stale && text != "--" ? "*" : ""))
                .font(.system(size: 10.5, weight: bold ? .bold : .semibold, design: .monospaced))
                .foregroundStyle(valueColor)
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func forecastCard(for group: AntigravityQuotaGroup) -> some View {
        let projection = antigravity.projection(for: group)
        let reset = group.primary?.resetDate.flatMap { $0 > antigravity.now ? $0 : nil }
        let otherGroup = antigravity.groups.first { $0.id != group.id && ($0.primary?.remaining ?? 0) > (group.primary?.remaining ?? 0) }
        let recommendation: (id: String, label: String, remaining: Double)?
        if projection?.exhaustion != nil {
            if let other = otherGroup, let rem = other.primary?.remaining {
                recommendation = (other.id, other.name, rem)
            } else if owner.menuBarAccount.verified, let codexRem = owner.menuBarAccount.bucket?.primary?.remaining {
                recommendation = ("__codex__", "Codex", codexRem)
            } else {
                recommendation = nil
            }
        } else {
            recommendation = nil
        }

        return TideForecastCard(
            projection: projection,
            reset: reset,
            windowLabel: group.primary?.shortLabel ?? L10n.t("短周期", en: "Short"),
            recommendation: recommendation
        ) { targetID in
            if targetID == "__codex__" {
                owner.activePlatformTab = .codex
            } else {
                antigravity.selectedGroupID = targetID
            }
        }
    }

    // 底部轻量来源元信息行（优雅承接账号来源与套餐标签）
    private var agMetaLine: some View {
        let identity = antigravity.snapshot?.accountEmail != nil
            ? (antigravity.snapshot?.accountLabel ?? L10n.t("本机登录", en: "Local login"))
            : L10n.t("本机登录", en: "Local login")
        let pinnedName = antigravity.pinnedGroup?.name ?? "Gemini"
        let tierText = antigravityDisplayTier(owner: owner, antigravity: antigravity)
        return HStack {
            HStack(spacing: 6) {
                Text("G")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(LinearGradient(colors: [TidePalette.green, TidePalette.color(0x3B82F6)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 5, style: .circular))
                Text("\(antigravity.sourceMode.shortTitle) · \(identity)")
                Text(tierText)
                    .font(.system(size: 9, weight: .bold)).tracking(0.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(LinearGradient(colors: [TidePalette.coral, TidePalette.indigo], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 4))
            }
            Spacer()
            Text(L10n.t("菜单栏 G 显示 \(pinnedName)", en: "Menu bar G shows \(pinnedName)"))
        }
        .font(.system(size: 10.5))
        .foregroundStyle(TidePalette.tertiary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

@MainActor
private func antigravityDisplayTier(owner: AppState, antigravity: AntigravityState) -> String {
    if let detected = antigravity.snapshot?.planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !detected.isEmpty {
        return detected.uppercased()
    }
    let override = owner.preferences.effectiveAntigravityPlanOverride
    if !override.isEmpty {
        return override.uppercased()
    }
    return "AGY"
}
