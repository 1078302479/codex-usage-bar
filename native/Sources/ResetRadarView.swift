import SwiftUI

struct RadarSettings: View {
    @ObservedObject var radar: ResetRadarController
    let openSettings: () -> Void
    var body: some View {
        Section(L10n.t("Codex 重置雷达", en: "Codex Reset Radar")) {
            Toggle(L10n.t("启用重置雷达", en: "Enable reset radar"),
                   isOn: Binding(get: { radar.enabled }, set: { radar.setEnabled($0) }))
            Text(L10n.t("每 5 分钟查询公开消息，不上传账号或额度。个人恢复仅在平台重置前后 30 分钟内检测到提前回升时提示。",
                        en: "Checks public news every 5 minutes. Account and quota stay local. Early recovery is matched within 30 minutes of a platform reset."))
                .font(.caption).foregroundStyle(.secondary)
            Link("Data: codex-reset.com", destination: ResetRadarClient.source).font(.caption)
            if radar.enabled {
                Text(L10n.t("预告和平台重置各提示 24 小时。时间均按\(RadarReport.zoneLabel)显示。", en: "Signals and platform resets each appear for up to 24 hours. Times use \(RadarReport.zoneLabel)."))
                    .font(.caption).foregroundStyle(.secondary)
                DisclosureGroup(isExpanded: $radar.historyVisible) {
                    TimelineView(.everyMinute) { context in
                        VStack(spacing: 4) {
                            if let previous = radar.report.previousReset(at: context.date, excluding: nil) {
                                PreviousResetCard(previous: previous, accent: TidePalette.coral)
                            }
                            RadarHistory(report: radar.report, now: context.date, compact: false)
                        }
                    }
                } label: {
                    Label(L10n.t("最近 30 天重置记录", en: "Reset history · Last 30 days"), systemImage: "calendar")
                }
                ForEach(ResetRadarController.Alert.allCases, id: \.self) { alert in
                    Toggle(alert.title, isOn: Binding(get: { radar.alerts.contains(alert) }, set: { value in
                        Task { await radar.toggle(alert, value) }
                    }))
                }
                DisclosureGroup(L10n.t("测试与诊断", en: "Tests and diagnostics")) {
                    if let status = radar.deliveryStatus { Text(status).font(.caption) }
                    if radar.failed { Text(L10n.t("部分数据未更新，将自动重试。", en: "Some data is stale. Retrying automatically.")) }
                    HStack {
                        Button(L10n.t("模拟预告", en: "Preview signal")) {
                            radar.simulate(preview: true)
                        }
                        Button(L10n.t("模拟重置", en: "Preview reset")) {
                            radar.simulate(preview: false)
                        }
                        Button(L10n.t("发送测试通知", en: "Send test alert")) {
                            Task { await radar.sendTest() }
                        }.disabled(radar.testing)
                    }
                    if let status = radar.testStatus { Text(status).font(.caption) }
                    Text(L10n.t("模拟会打开菜单栏弹窗，2 分钟后自动结束。系统横幅请用「发送测试通知」。",
                                en: "Simulations open the menu bar panel for two minutes. Use Send test alert for a system banner."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if radar.denied {
                    Button(L10n.t("在系统设置中允许通知", en: "Allow Notifications in System Settings"), action: openSettings)
                }
            }
        }
    }
}

private struct PreviousResetCard: View {
    let previous: (date: Date, elapsed: String)
    let accent: Color

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Label(L10n.t("上次重置时间", en: "Previous reset"), systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                Text(AppLocalization.formatDate(previous.date, format: "yyyy-MM-dd HH:mm:ss"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
            }
            Spacer()
            Text(previous.elapsed)
                .lineLimit(1).minimumScaleFactor(0.8)
                .font(.system(size: 13, weight: .bold))
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(accent.opacity(0.2), in: Capsule())
        }
        .monospacedDigit().padding(10)
        .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct RadarHistory: View {
    let report: RadarReport
    let now: Date
    let compact: Bool
    private final class Interaction: ObservableObject {
        @Published var detailsVisible = false
        @Published var hoveredDay: Date?
    }
    @StateObject private var interaction = Interaction()

    var body: some View {
        let days = report.days(ending: now)
        let start = days.first ?? now
        let events = report.events.filter { (start...now).contains($0.date) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(compact ? L10n.t("近 30 天", en: "Last 30 days") : RadarReport.zoneLabel)
                    .fontWeight(.semibold)
                Spacer()
                Text(AppLocalization.formatDate(start, format: "MM-dd") + L10n.t("  —  今天", en: "  —  Today"))
                    .foregroundStyle(.secondary).opacity(interaction.hoveredDay == nil ? 1 : 0)
            }
            if events.isEmpty {
                Text(report.updated == nil ? L10n.t("暂无可用数据", en: "No data available") :
                        L10n.t("近 30 天没有重置或发卡记录", en: "No resets or credits in the last 30 days"))
                    .foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    lane(.reset, days: days, events: events)
                    lane(.credit, days: days, events: events)
                }
                .padding(10)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    if let day = interaction.hoveredDay {
                        let hits = events.filter { AppLocalization.calendar.isDate($0.date, inSameDayAs: day) }
                        let resets = hits.filter { $0.kind == .reset }.count
                        let credits = hits.count - resets
                        Text(AppLocalization.formatDate(day, format: "MM-dd") +
                             L10n.t("  ·  重置 \(resets) 次  ·  发卡 \(credits) 次", en: "  ·  Resets \(resets)  ·  Credits \(credits)"))
                            .font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.black.opacity(0.92), in: Capsule())
                            .offset(y: -24).allowsHitTesting(false)
                    }
                }
                if compact {
                    Button {
                        interaction.detailsVisible.toggle()
                    } label: {
                        Label(interaction.detailsVisible ? L10n.t("收起明细", en: "Hide details") : L10n.t("展开明细", en: "Show details"),
                              systemImage: interaction.detailsVisible ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                }
                if !compact || interaction.detailsVisible {
                    ForEach(events.prefix(compact ? 4 : events.count)) { event in
                        HStack(spacing: 8) {
                            Image(systemName: event.kind == .reset ? "bolt.fill" : "ticket.fill")
                                .foregroundStyle(event.kind == .reset ? TidePalette.coral : TidePalette.indigo)
                                .frame(width: 16)
                            Text(event.kind == .reset ? L10n.t("平台重置", en: "Platform reset") : L10n.t("重置卡发放", en: "Reset credit"))
                                .fontWeight(.medium)
                            Spacer(minLength: 2)
                            Text(AppLocalization.formatDate(event.date, format: "MM-dd   HH:mm"))
                                .foregroundStyle(.secondary)
                            if let url = event.url {
                                Link(destination: url) {
                                    Label(L10n.t("原文", en: "Source"), systemImage: "arrow.up.right")
                                        .labelStyle(.iconOnly).frame(width: 20, height: 20)
                                }.buttonStyle(.borderless)
                            } else {
                                Color.clear.frame(width: 20, height: 20)
                            }
                        }
                        .help(event.summary)
                    }
                }
            }
        }
        .font(compact ? .caption : .callout).monospacedDigit()
        .padding(.vertical, compact ? 0 : 8)
    }

    private func lane(_ kind: RadarEvent.Kind, days: [Date], events: [RadarEvent]) -> some View {
        let calendar = AppLocalization.calendar
        let items = events.filter { $0.kind == kind }
        let grouped = Dictionary(grouping: items) { calendar.startOfDay(for: $0.date) }
        let color = kind == .reset ? TidePalette.coral : TidePalette.indigo
        return HStack(spacing: 8) {
            HStack {
                Text(kind == .reset ? L10n.t("重置", en: "Resets") : L10n.t("发卡", en: "Credits"))
                Spacer(minLength: 2)
                Text("\(items.count)").bold()
            }.frame(width: compact ? 62 : 80)
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    let hits = grouped[day] ?? []
                    RoundedRectangle(cornerRadius: 2)
                        .fill(hits.isEmpty ? Color.secondary.opacity(0.16) : color)
                        .frame(height: compact ? 12 : 18)
                        .overlay {
                            if interaction.hoveredDay == day {
                                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.primary.opacity(0.65))
                            }
                        }
                        .padding(.horizontal, 1)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { interaction.hoveredDay = day }
                            else if interaction.hoveredDay == day { interaction.hoveredDay = nil }
                        }
                }
            }.accessibilityHidden(true)
        }
    }
}

struct ResetRadarView: View {
    @ObservedObject var radar: ResetRadarController
    private var demo: RadarReport? { radar.simulation }
    let settings: () -> Void

    var body: some View {
        if radar.showsPanelCard(at: Date()) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                if radar.showsPanelCard(at: context.date) {
                    card(now: context.date)
                }
            }
        }
    }

    private func card(now: Date) -> some View {
        let report = demo ?? radar.report
        let local = demo == nil ? radar.localResult : nil
        let focus = report.highlight(now: now, recovered: local != nil)
        let signal = focus.kind == .preview
        let stale = radar.failed || radar.report.updated.map { now.timeIntervalSince($0) > 1800 } == true
        let accent: Color = switch focus.kind {
        case .preview: TidePalette.indigo
        case .credit: .purple
        case .recovery: TidePalette.green
        case .reset: TidePalette.coral
        case .history: TidePalette.indigo
        }
        let symbol = switch focus.kind {
        case .preview: RadarBadge.preview.rawValue
        case .credit: "ticket.fill"
        case .recovery: "checkmark.circle.fill"
        case .reset: RadarBadge.reset.rawValue
        case .history: "dot.radiowaves.left.and.right"
        }
        let headline = switch focus.kind {
        case .preview where report.recentReset(at: now) != nil:
            L10n.t("Codex 已重置 · 下次预告", en: "Codex reset · Next forecast")
        case .preview: ResetRadarController.Alert.preview.headline
        case .credit: ResetRadarController.Alert.credit.headline
        case .recovery: ResetRadarController.Alert.recovery.headline
        case .reset: ResetRadarController.Alert.reset.headline
        case .history: L10n.t("Codex 重置雷达", en: "Codex reset radar")
        }
        let open = radar.expanded || demo != nil
        return VStack(alignment: .leading, spacing: 8) {
            Button { if demo != nil { radar.endSimulation() } else { radar.expanded.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                        .foregroundStyle(accent).frame(width: 36, height: 36)
                        .background(accent.opacity(0.13), in: Circle())
                        .overlay { Circle().strokeBorder(accent.opacity(0.35)) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if demo != nil {
                                Text(L10n.t("模拟", en: "Demo")).font(.caption.bold()).foregroundStyle(.purple)
                            }
                            Text(headline).font(.system(size: 14, weight: .bold))
                                .lineLimit(2).minimumScaleFactor(0.9)
                            if stale { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        }
                        Group {
                            if signal {
                                Text(report.target?.label ?? L10n.t("时间待确认 · 查看预告详情", en: "Time unconfirmed · View details"))
                                    .lineLimit(2)
                            } else if focus.kind == .recovery, let local {
                                Text(local)
                            } else if let event = focus.event {
                                Text(stamp(event.date) + " · " + RadarReport.zoneLabel)
                                    .lineLimit(2).minimumScaleFactor(0.9)
                            } else {
                                Text(stale ? L10n.t("暂不可用", en: "Unavailable") : L10n.t("查询中…", en: "Checking…"))
                            }
                        }.foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    if let timing = signal ? report.target?.countdown(at: now) : focus.event.map({ elapsed($0.date, now: now) }) {
                        VStack(alignment: .trailing, spacing: 2) {
                            if signal {
                                Text(L10n.t("倒计时", en: "Countdown")).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(timing).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        }.fixedSize()
                    }
                    Image(systemName: demo != nil ? "xmark" : open ? "chevron.up" : "chevron.down").font(.caption2)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let previous = radar.previousReset(at: now, focus: focus) {
                PreviousResetCard(previous: previous, accent: accent)
            }
            if open {
                Divider()
                if signal && demo == nil {
                    Link(L10n.t("查看预告详情 ↗", en: "View signal details ↗"), destination: ResetRadarClient.source)
                }
                if demo == nil && !signal {
                    ForEach(radar.accountResults, id: \.self) { result in
                        Text(result).font(.caption.monospacedDigit())
                    }
                }
                RadarHistory(report: radar.report, now: now, compact: true)
                if demo == nil {
                    Button {
                        radar.historyVisible = true
                        settings()
                    } label: {
                        Label(L10n.t("全部重置记录", en: "All reset records"), systemImage: "calendar")
                    }.buttonStyle(.borderless)
                }
                if let time = radar.report.updated {
                    Text(L10n.t("时间线更新于 ", en: "Timeline updated ") + stamp(time) + " · " + RadarReport.zoneLabel)
                        .foregroundStyle(.secondary)
                }
                if stale { Text(L10n.t("部分数据未更新，稍后自动重试。", en: "Some data unavailable. Will retry.")).foregroundStyle(.orange) }
            }
            if demo != nil {
                HStack {
                    Button(signal ? L10n.t("模拟重置", en: "Preview reset") : L10n.t("模拟预告", en: "Preview signal")) {
                        radar.simulate(preview: !signal, openPanel: false)
                    }
                    Spacer()
                    Button(L10n.t("结束模拟", en: "End simulation")) { radar.endSimulation() }
                }.controlSize(.small)
                Text(L10n.t("仅模拟顶部事件，历史记录为真实数据。2 分钟后自动结束。", en: "Only the alert is simulated. History is real. Demo ends in 2 minutes."))
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Link("Data: codex-reset.com", destination: ResetRadarClient.source)
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    if !open && !signal {
                        Button(L10n.t("查看详情", en: "Details")) { radar.expanded = true }.buttonStyle(.borderless)
                    } else if radar.alerts.isEmpty && !radar.denied {
                        Button {
                            Task { await radar.enableMainAlerts() }
                        } label: {
                            Label(L10n.t("开启预告和重置提醒", en: "Enable reset alerts"), systemImage: "bell.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .foregroundStyle(.white).background(Color.indigo, in: Capsule())
                        }.buttonStyle(.plain)
                    } else {
                        Button(action: settings) {
                            Label(radar.denied ? L10n.t("通知未授权", en: "Allow alerts") : L10n.t("提醒设置", en: "Alerts"),
                                  systemImage: radar.denied ? "bell.slash.fill" : "bell.badge.fill")
                                .font(.caption.bold())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .font(.system(size: 11.5)).padding(12)
        .background(LinearGradient(colors: [accent.opacity(0.13), .clear], startPoint: .topLeading, endPoint: .center), in: RoundedRectangle(cornerRadius: 16))
        .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(accent.opacity(0.32)) }
    }

    private func elapsed(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes == 0 { return L10n.t("刚刚", en: "Now") }
        if minutes < 60 { return L10n.t("\(minutes)分钟前", en: "\(minutes)m ago") }
        if minutes < 1440 { return L10n.t("\(minutes / 60)小时前", en: "\(minutes / 60)h ago") }
        return L10n.t("\(minutes / 1440)天前", en: "\(minutes / 1440)d ago")
    }

    private func stamp(_ time: Date) -> String {
        AppLocalization.formatDate(time, format: "MM-dd HH:mm")
    }
}
