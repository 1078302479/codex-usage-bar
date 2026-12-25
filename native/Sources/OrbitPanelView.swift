import SwiftUI

@MainActor
struct OrbitPanelContent: View {
    @ObservedObject var owner: AppState
    @ObservedObject var controller: DualClientController
    let openSettings: () -> Void

    var body: some View {
        let account = owner.displayedAccount
        let displayedID = owner.homeAccounts.first { $0.state === account }?.id ?? "primary"
        let isActive = controller.detected && controller.activeProfileID == displayedID
        let showsSwitchBanner = !owner.accountPickerPresented
            && account.snapshot != nil
            && !controller.isSwitching
            && ((controller.detected && !isActive) || controller.isDesktopClosed)
        VStack(spacing: owner.preferences.panelCompact == true ? 7 : 10) {
            if !owner.accountPickerPresented {
                ResetRadarView(radar: owner.radar) {
                    owner.settingsTab = .reminders
                    openSettings()
                }
            }
            if owner.accountPickerPresented {
                TideAccountDrawer(owner: owner, controller: controller, openSettings: openSettings)
            } else if let retryAt = account.nextRetryAt {
                reconnect(account: account, at: retryAt)
            } else if owner.homeAccounts.isEmpty {
                emptyAccount
            } else {
                if showsSwitchBanner {
                    TideAccountSwitchBanner(owner: owner, controller: controller, account: account, profileID: displayedID)
                        .id(displayedID)
                }
                if DualClientPanelView.isVisible(controller, hideDesktopClosedHint: showsSwitchBanner) {
                    DualClientPanelView(controller: controller, hideDesktopClosedHint: showsSwitchBanner)
                }
                TideAccountOverview(owner: owner, account: account, openSettings: openSettings)
            }
        }
        .padding(.horizontal, 14)
    }

    private func reconnect(account: AppState, at retryAt: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 8) {
                Text("🌊").font(.system(size: 34))
                Text("连接中断，正在重连").font(.system(size: 15, weight: .semibold))
                Text("\(account.errorMessage ?? "Codex App Server 没有响应。")\n将在 \(max(0, Int(ceil(retryAt.timeIntervalSince(context.date))))) 秒后重试")
                    .font(.system(size: 12)).foregroundStyle(TidePalette.secondary)
                    .multilineTextAlignment(.center)
                Button("立即重试") { account.refresh(reason: "手动刷新") }
                    .buttonStyle(OrbitActionStyle(prominent: true))
            }
            .padding(22).frame(maxWidth: .infinity)
            .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private var emptyAccount: some View {
        let desktopFound = FileManager.default.fileExists(atPath: DualClientController.desktopPath)
        return VStack(spacing: 8) {
            TideRings(short: 100, long: 100, size: 64, stroke: 6)
            Text(owner.isRefreshing ? "正在核验账号…" : desktopFound ? "已找到本机 Codex" : "开始监测 Codex")
                .font(.system(size: 15, weight: .semibold))
            Text((desktopFound ? DualClientController.desktopPath + "\n" : "") + owner.statusDetail).font(.system(size: 12))
                .foregroundStyle(TidePalette.secondary).multilineTextAlignment(.center)
            Button("开始监测") { owner.refreshAllAccounts() }
                .buttonStyle(OrbitActionStyle(prominent: true)).disabled(owner.isRefreshing)
            Button("管理账号") { owner.settingsTab = .accounts; openSettings() }
                .buttonStyle(.link).font(.system(size: 11))
        }
        .padding(22).frame(maxWidth: .infinity)
    }
}

@MainActor
private struct TideAccountOverview: View {
    @ObservedObject var owner: AppState
    @ObservedObject var account: AppState
    let openSettings: () -> Void

    private var visibleModules: [TidePanelModule] {
        let preferences = owner.preferences
        switch preferences.effectiveViewMode {
        case .mini: return [.tanks]
        case .standard: return preferences.effectiveModuleOrder.filter { [.tanks, .forecast, .credits].contains($0) }
        case .full: return preferences.effectiveModuleOrder.filter { !preferences.effectiveHiddenModules.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(visibleModules) { module in
                switch module {
                case .tanks: tanks
                case .forecast: forecast
                case .credits:
                    TideCreditsCard(account: account) {
                        owner.settingsTab = .reminders
                        openSettings()
                    }
                case .summary:
                    TideActivityCard(account: account, showHeatmap: false)
                case .heatmap:
                    TideActivityCard(account: account, showSummary: false)
                }
            }
        }
    }

    private var spacing: CGFloat { owner.preferences.panelCompact == true ? 7 : 10 }

    private var tanks: some View {
        let bucket = account.bucket
        let singleSecondary = account.isFreeAccount && bucket?.primary == nil
        return VStack(spacing: spacing) {
            if let buckets = account.snapshot?.buckets, buckets.count > 1 {
                Picker(L10n.t("额度", en: "Quota"), selection: Binding(get: { bucket?.id ?? "codex" }, set: { account.preferences.selectedBucket = $0 })) {
                    ForEach(buckets) { Text($0.displayName).tag($0.id) }
                }.font(.system(size: 11))
            }
            HStack(spacing: 10) {
                TideTank(account: account, window: singleSecondary ? bucket?.secondary : bucket?.primary,
                         title: account.isFreeAccount ? L10n.t("周期额度", en: "Quota Window") : L10n.t("浪 · ", en: "Wave · ") + (bucket?.primary?.label.replacingOccurrences(of: L10n.t("窗口", en: " window"), with: "") ?? L10n.t("短周期", en: "Short")),
                         kind: singleSecondary ? .long : .short)
                if !account.isFreeAccount {
                    TideTank(account: account, window: bucket?.secondary, title: L10n.t("潮 · ", en: "Tide · ") + (bucket?.secondary?.label.replacingOccurrences(of: L10n.t("窗口", en: " window"), with: "") ?? L10n.t("长周期", en: "Long")),
                             kind: .long)
                }
            }
            if account.updateStatus.isWarning {
                Label(account.statusDetail, systemImage: account.updateStatus.symbol)
                    .font(.system(size: 10)).foregroundStyle(TidePalette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if bucket?.spendControlReached == true || bucket?.rateLimitReachedType != nil {
                Label(L10n.t("服务商报告了使用限制，请同时查看客户端提示。", en: "The provider reported a usage restriction. Check the client for details."), systemImage: "exclamationmark.triangle")
                    .font(.system(size: 10)).foregroundStyle(TidePalette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var forecast: some View {
        let bucket = account.bucket
        let recommendation = owner.tideRecommendation(for: account).flatMap { target in
            target.state.bucket?.primary?.remaining.map { (target.id, owner.tideAvatarLabel(target.id), $0) }
        }
        let reset = bucket?.primary?.resetDate.flatMap { $0 > account.now ? $0 : nil }
        return TideForecastCard(projection: account.tideProjection, reset: reset, windowLabel: bucket?.primary?.shortLabel ?? L10n.t("短周期", en: "Short"),
                         recommendation: recommendation, longTerm: account.tideLongTermProjection) {
            owner.selectedAccountID = $0
            owner.accountPickerPresented = false
        }
    }
}

@MainActor
extension AppState {
    func tideRecommendation(for displayed: AppState) -> (id: String, state: AppState)? {
        let current = displayed.bucket?.primary?.remaining ?? 0
        guard displayed.tideProjection?.exhaustion != nil else { return nil }
        return homeAccounts.filter { entry in
            let account = entry.state
            return account !== displayed && canSwitchAccount(entry.id) && account.updateStatus == .verified
                && (account.bucket?.primary?.remaining ?? 0) > current
        }.max { left, right in
            @MainActor func availableTime(_ account: AppState) -> TimeInterval {
                (account.tideProjection?.exhaustion ?? account.bucket?.primary?.resetDate ?? account.now)
                    .timeIntervalSince(account.now)
            }
            let leftTime = floor(availableTime(left.state) / 60)
            let rightTime = floor(availableTime(right.state) / 60)
            if leftTime != rightTime { return leftTime < rightTime }
            let leftShort = left.state.bucket?.primary?.remaining ?? 0
            let rightShort = right.state.bucket?.primary?.remaining ?? 0
            if leftShort != rightShort { return leftShort < rightShort }
            return (left.state.bucket?.secondary?.remaining ?? 0) < (right.state.bucket?.secondary?.remaining ?? 0)
        }
    }
}

@MainActor
private struct TideAccountDrawer: View {
    @ObservedObject var owner: AppState
    @ObservedObject var controller: DualClientController
    @Environment(\.orbitPreview) private var preview
    let openSettings: () -> Void

    var body: some View {
        let recommendation = owner.tideRecommendation(for: owner.menuBarAccount)
        VStack(alignment: .leading, spacing: 6) {
            Text(controller.isDesktopClosed
                 ? L10n.t("选择账号 · 点击查看额度或启动客户端", en: "Select an account to view quota or launch client")
                 : L10n.t("选择账号 · 点击查看额度，可在面板顶部一键切换", en: "Select an account to view quota and switch from the panel"))
                .font(.system(size: 11, weight: .bold)).tracking(0.4)
                .foregroundStyle(TidePalette.tertiary).padding(.leading, 4)
            ForEach(owner.homeAccounts, id: \.id) { entry in
                TideAccountRow(owner: owner, account: entry.state, id: entry.id, recommended: recommendation?.id == entry.id) {
                    owner.selectedAccountID = entry.id
                    owner.accountPickerPresented = false
                }
            }
            if DualClientPanelView.isVisible(controller) { DualClientPanelView(controller: controller) }
            HStack {
                Button(L10n.t("＋ 添加账号", en: "＋ Add Account")) { owner.addAccount() }.disabled(preview)
                Spacer()
                Button(L10n.t("管理账号 →", en: "Manage Accounts →")) { owner.settingsTab = .accounts; openSettings() }
            }
            .font(.system(size: 12)).foregroundStyle(TidePalette.secondary)
            .buttonStyle(.plain).padding(.horizontal, 8).padding(.top, 5)
        }.padding(.vertical, 5)
    }
}

@MainActor
private struct TideAccountRow: View {
    @ObservedObject var owner: AppState
    @ObservedObject var account: AppState
    let id: String
    let recommended: Bool
    let select: () -> Void

    var body: some View {
        let quota = QuotaPresentation.accountQuota(snapshot: account.snapshot, verified: account.verified && !account.isSigningOut, now: account.now)
        let current = owner.dualClient.detected && owner.dualClient.activeProfileID == id
        let selected = owner.displayedAccount === account
        Button(action: select) {
            HStack(spacing: 12) {
                TideAvatar(index: owner.tideAvatarIndex(id), size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.snapshot?.accountLabel ?? L10n.t("账号待核验", en: "Awaiting verification")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(account.snapshot?.planType?.capitalized ?? L10n.t("待核验", en: "Unverified"))
                        if current { Text(L10n.t("· ● 当前登录", en: "· ● Active")).foregroundStyle(TidePalette.green) }
                        else if quota.cached { Text(L10n.t("· 上次核验", en: "· Cached")) }
                        else if let count = account.snapshot?.resetCredits?.availableCount { Text(L10n.t("· \(count) 张重置卡", en: "· \(count) credits")) }
                    }.font(.system(size: 11)).foregroundStyle(TidePalette.secondary)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 3) {
                    ForEach(quota.windows) { window in
                        let rules = window.id == 0 ? owner.preferences.primaryColorRules : owner.preferences.secondaryColorRules
                        let color = window.remaining.flatMap { MenuBarRenderer.colorHex(remaining: $0, rules: owner.preferences.followsQuotaColors ? rules : nil) }
                            .map { Color(nsColor: MenuBarRenderer.color($0)) }
                        Text(window.label + " " + (window.remaining.map(QuotaPresentation.percent) ?? "--"))
                            .foregroundStyle(quota.cached ? TidePalette.secondary : color ?? (window.id == 0 ? TidePalette.coral : TidePalette.indigo))
                    }
                }.font(.system(size: 11, design: .monospaced))
                TideRings(short: quota.windows.first?.remaining, long: quota.windows.dropFirst().first?.remaining)
            }
            .padding(10).frame(maxWidth: .infinity)
            .background((selected && !current) || recommended ? TidePalette.card : .clear, in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(current ? TidePalette.green.opacity(0.45) : TidePalette.indigo.opacity(0.45), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if recommended {
                    Text(L10n.t("推荐 · 能撑最久", en: "Best pick")).font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(TidePalette.indigo, in: Capsule()).offset(x: -12, y: -6)
                }
            }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel((account.snapshot?.accountLabel ?? L10n.t("账号待核验", en: "Awaiting verification")) + "，" + quota.summary)
    }
}

@MainActor
private struct TideAccountSwitchBanner: View {
    @ObservedObject var owner: AppState
    @ObservedObject var controller: DualClientController
    @ObservedObject var account: AppState
    let profileID: String
    @Environment(\.orbitPreview) private var preview
    @Environment(\.tidePanelPreferences) private var preferences
    @StateObject private var interaction = Interaction()

    @MainActor
    private final class Interaction: ObservableObject {
        @Published var confirming = false
        var resetTask: Task<Void, Never>?

        func arm() {
            resetTask?.cancel()
            confirming = true
            resetTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                withAnimation(.easeOut(duration: 0.16)) { self?.confirming = false }
            }
        }

        func cancel() {
            resetTask?.cancel()
            resetTask = nil
            confirming = false
        }
    }

    var body: some View {
        let theme = TideTheme(skin: preferences.effectiveSkin)
        let letter = owner.tideAvatarLabel(profileID)
        let directLaunch = controller.canLaunchDirectly(profileID)
        let enabled = preview || owner.canSwitchAccount(profileID)
        let radius: CGFloat = theme.skin == .terminal ? 6 : 14

        HStack(spacing: 8) {
            if interaction.confirming && !directLaunch {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(TidePalette.coral)
                    Text(L10n.t("将重启 ChatGPT，请先保存任务", en: "Restarts ChatGPT. Save work first."))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Button(L10n.t("取消", en: "Cancel")) {
                    withAnimation(.easeOut(duration: 0.15)) { interaction.cancel() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.secondary)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .circular))
                .keyboardShortcut(.cancelAction)

                Button {
                    executeSwitch()
                } label: {
                    Text(preview ? L10n.t("模拟切换", en: "Simulate") : L10n.t("确认重启", en: "Restart"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(
                            LinearGradient(colors: [TidePalette.coral, TidePalette.red], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .circular)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(directLaunch ? TidePalette.amber : TidePalette.indigo)
                        .frame(width: 6.5, height: 6.5)
                    if directLaunch {
                        Text(L10n.t("ChatGPT 未运行", en: "ChatGPT not running"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                    } else {
                        Text(L10n.t("正在查看 \(letter)", en: "Viewing \(letter)"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.ink)
                            .lineLimit(1)
                        Button(L10n.t("返回当前", en: "Back")) {
                            owner.selectedAccountID = controller.activeProfileID
                            owner.showingSecondAccountDetails = controller.activeSecondary
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TidePalette.indigo)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    if directLaunch {
                        executeSwitch()
                    } else {
                        if !preview {
                            TideFeedback.haptic(.alignment, enabled: owner.preferences.effectiveHapticEnabled)
                        }
                        withAnimation(.easeInOut(duration: 0.16)) { interaction.arm() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: directLaunch ? "play.fill" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .bold))
                        Text(directLaunch
                             ? L10n.t("以 \(letter) 启动", en: "Launch \(letter)")
                             : L10n.t("切换到 \(letter) 并重启", en: "Switch to \(letter)"))
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.skin == .terminal ? theme.ink : theme.skin == .mono ? theme.background : .white)
                    .padding(.horizontal, 10).padding(.vertical, 5.5)
                    .background {
                        if theme.skin == .terminal {
                            RoundedRectangle(cornerRadius: 6, style: .circular).fill(Color.clear)
                        } else if theme.skin == .mono {
                            RoundedRectangle(cornerRadius: 8, style: .circular).fill(theme.ink)
                        } else {
                            LinearGradient(
                                colors: directLaunch ? [TidePalette.green, TidePalette.indigo] : [TidePalette.coral, TidePalette.indigo],
                                startPoint: .leading, endPoint: .trailing
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .circular))
                        }
                    }
                    .overlay {
                        if theme.skin == .terminal {
                            RoundedRectangle(cornerRadius: 6, style: .circular).strokeBorder(theme.ink, lineWidth: 1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
                .help(directLaunch
                      ? L10n.t("直接以所选账号启动 ChatGPT 客户端", en: "Launch ChatGPT with the selected account")
                      : (enabled
                         ? L10n.t("点击后二次确认，将重启 ChatGPT 切换至此账号", en: "Click to confirm switching and restarting ChatGPT")
                         : L10n.t("请先完成该账号核验后再切换", en: "Verify this account before switching")))
                .accessibilityLabel(directLaunch
                                    ? L10n.t("以 \(account.snapshot?.accountLabel ?? letter) 启动客户端", en: "Launch client with \(account.snapshot?.accountLabel ?? letter)")
                                    : L10n.t("切换到 \(account.snapshot?.accountLabel ?? letter) 并重启客户端", en: "Switch to \(account.snapshot?.accountLabel ?? letter) and restart client"))
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            interaction.confirming && !directLaunch
                ? TidePalette.coral.opacity(0.11)
                : theme.card,
            in: RoundedRectangle(cornerRadius: radius, style: .circular)
        )
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .circular)
                .strokeBorder(
                    interaction.confirming && !directLaunch
                        ? TidePalette.coral.opacity(0.45)
                        : (directLaunch ? TidePalette.amber.opacity(0.35) : TidePalette.indigo.opacity(0.32)),
                    lineWidth: 1
                )
        }
        .onDisappear { interaction.cancel() }
        .onChange(of: controller.isSwitching) { _, switching in
            if switching { interaction.cancel() }
        }
    }

    private func executeSwitch() {
        interaction.cancel()
        if preview {
            _ = controller.confirmProfile(scope: account.snapshot?.accountScope)
            return
        }
        guard owner.canSwitchAccount(profileID) else { return }
        TideFeedback.haptic(.levelChange, enabled: owner.preferences.effectiveHapticEnabled)
        TideFeedback.playSound(.click, enabled: owner.preferences.effectiveSoundEnabled)
        controller.switchToProfile(profileID, cliPath: owner.preferences.cliPath)
    }
}
