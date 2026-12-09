import SwiftUI
import AppKit

@MainActor
struct QuotaPanelView: View {
    @ObservedObject var state: AppState
    let openSettings: () -> Void
    @StateObject private var interaction = Interaction()
    @Environment(\.colorScheme) private var colorScheme

    private final class Interaction: ObservableObject {
        @Published var quickSkinExpanded = false
    }

    var body: some View {
        let tab = state.effectivePlatformTab
        let theme = TideTheme(skin: state.preferences.effectiveSkin)
        let shape = RoundedRectangle(cornerRadius: theme.panelRadius, style: .circular)
        VStack(spacing: 0) {
            if state.preferences.isAntigravityEnabled {
                DualPlatformTopNav(owner: state, antigravity: state.antigravity)
            }
            if tab == .codex {
                TidePanelHeader(owner: state, controller: state.dualClient, showsRefreshButton: !state.preferences.isAntigravityEnabled)
                if !state.accountPickerPresented {
                    HStack(spacing: 8) {
                        HStack(spacing: 2) {
                            ForEach(TideViewMode.allCases) { mode in
                                let selected = state.preferences.effectiveViewMode == mode
                                Button {
                                    guard mode != state.preferences.effectiveViewMode else { return }
                                    state.preferences.tideViewMode = mode
                                    TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                                } label: {
                                    Text(mode.title)
                                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                        .foregroundStyle(selected ? theme.ink : theme.secondary)
                                        .padding(.horizontal, 10).padding(.vertical, 3.5)
                                        .background(selected ? theme.card : Color.clear, in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 5 : 7, style: .circular))
                                        .overlay {
                                            if selected { RoundedRectangle(cornerRadius: theme.skin == .terminal ? 5 : 7, style: .circular).strokeBorder(theme.line) }
                                        }
                                        .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2.5)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 9, style: .circular))
                        .overlay { RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 9, style: .circular).strokeBorder(theme.line) }
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { interaction.quickSkinExpanded.toggle() }
                            TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "paintpalette.fill").font(.system(size: 9.5))
                                Text(state.preferences.effectiveSkin.title)
                                Image(systemName: interaction.quickSkinExpanded ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold))
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(interaction.quickSkinExpanded ? TidePalette.indigo : theme.secondary)
                            .padding(.horizontal, 8.5).padding(.vertical, 4.5)
                            .background(interaction.quickSkinExpanded ? TidePalette.indigo.opacity(0.13) : theme.surface, in: Capsule())
                            .overlay { Capsule().strokeBorder(interaction.quickSkinExpanded ? TidePalette.indigo.opacity(0.45) : theme.line) }
                        }
                        .buttonStyle(.plain)
                        .help(L10n.t("展开快捷皮肤与液面配色面板", en: "Toggle quick skin & palette picker"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                    if interaction.quickSkinExpanded {
                        quickSkinDrawer(theme: theme)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            AppUpdateBanner(updates: state.appUpdates)
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch tab {
                    case .overview:
                        DualOverviewPanelView(owner: state, antigravity: state.antigravity, openSettings: openSettings)
                    case .codex:
                        OrbitPanelContent(owner: state, controller: state.dualClient, openSettings: openSettings)
                    case .antigravity:
                        AntigravityDetailPanelView(owner: state, antigravity: state.antigravity, openSettings: openSettings)
                    }
                }
                .padding(.top, 4).padding(.bottom, 2)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PanelContentHeightKey.self, value: proxy.size.height)
                })
            }
            .frame(maxHeight: .infinity)
            if !(tab == .codex && state.accountPickerPresented) {
                TidePanelFooter(owner: state, account: state.displayedAccount, openSettings: openSettings)
            }
        }
        .overlay(alignment: .bottom) { resizeHandle }
        .frame(width: OrbitLayout.panelWidth, height: state.panelHeight)
        .onPreferenceChange(PanelContentHeightKey.self) { height in
            Task { @MainActor in state.panelContentMeasured(height) }
        }
        .onChange(of: state.accountPickerPresented) { _, _ in
            interaction.quickSkinExpanded = false
            state.panelPreferredHeight = nil; state.onPanelResize?(nil)
        }
        .onChange(of: state.activePlatformTab) { _, _ in
            interaction.quickSkinExpanded = false
            state.panelPreferredHeight = nil; state.onPanelResize?(nil)
        }
        .onChange(of: interaction.quickSkinExpanded) { _, _ in
            state.panelPreferredHeight = nil; state.onPanelResize?(nil)
        }
        .font(TideTypography.body)
        .fontDesign(theme.fontDesign)
        .foregroundStyle(theme.ink)
        .environment(\.tidePanelPreferences, state.preferences)
        .background {
            if theme.skin == .glass {
                ZStack {
                    TideGlassMaterial()
                    theme.background
                }.allowsHitTesting(false)
            } else {
                theme.background
            }
        }
        .clipShape(shape)
        .overlay {
            if theme.skin == .glass {
                shape.strokeBorder(theme.line, lineWidth: 1.2).allowsHitTesting(false)
            } else if theme.skin != .tide {
                shape.strokeBorder(theme.line, lineWidth: 1).allowsHitTesting(false)
            }
        }
    }

    private func quickSkinDrawer(theme: TideTheme) -> some View {
        let dark = colorScheme == .dark
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(TideSkin.allCases) { skin in
                    let selected = state.preferences.effectiveSkin == skin
                    Button {
                        var next = state.preferences
                        next.tideSkin = skin
                        next.heatmapTheme = skin.recommendedHeatmapTheme(for: next.effectiveLiquidPalette)
                        state.preferences = next
                        TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                switch skin {
                                case .tide:
                                    LinearGradient(colors: [TidePalette.color(0xFF9035), TidePalette.color(0x7B6CFF)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                case .glass:
                                    LinearGradient(colors: [Color.white.opacity(0.85), TidePalette.indigo.opacity(0.32), TidePalette.green.opacity(0.30)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                                case .mono:
                                    HStack(spacing: 0) { TidePalette.color(0x171717); TidePalette.color(0xECECE8) }
                                case .terminal:
                                    ZStack {
                                        TidePalette.color(0x0B110D)
                                        Text("[██░]").font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(TidePalette.color(0x72FF9D))
                                    }
                                }
                            }
                            .frame(height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .circular))
                            .overlay { RoundedRectangle(cornerRadius: 5, style: .circular).strokeBorder(theme.line) }
                            Text(skin.title)
                                .font(.system(size: 10, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? theme.ink : theme.secondary)
                                .lineLimit(1)
                        }
                        .padding(5)
                        .frame(maxWidth: .infinity)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .circular))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .circular)
                                .strokeBorder(selected ? TidePalette.indigo : theme.line, lineWidth: selected ? 1.5 : 1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 5) {
                ForEach([TideLiquidPalette.classic, .aurora, .sunset, .ocean, .matcha]) { preset in
                    let selected = state.preferences.effectiveLiquidPalette == preset
                    let w = TideQuotaKind.short.liquidColors(dark: dark, skin: .tide, palette: preset).surface
                    let t = TideQuotaKind.long.liquidColors(dark: dark, skin: .tide, palette: preset).surface
                    Button {
                        var next = state.preferences
                        next.tideLiquidPalette = preset
                        next.heatmapTheme = next.effectiveSkin.recommendedHeatmapTheme(for: preset)
                        state.preferences = next
                        TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                    } label: {
                        HStack(spacing: 3.5) {
                            HStack(spacing: -3) {
                                Circle().fill(w).frame(width: 9, height: 9)
                                Circle().fill(t).frame(width: 9, height: 9)
                            }
                            Text(preset.title).font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                        }
                        .padding(.horizontal, 6.5).padding(.vertical, 3.5)
                        .frame(maxWidth: .infinity)
                        .background(theme.surface, in: Capsule())
                        .overlay { Capsule().strokeBorder(selected ? TidePalette.indigo : theme.line, lineWidth: selected ? 1.4 : 1) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(9)
        .background(theme.card, in: RoundedRectangle(cornerRadius: theme.cardRadius - 4, style: .circular))
        .overlay { RoundedRectangle(cornerRadius: theme.cardRadius - 4, style: .circular).strokeBorder(theme.line) }
    }

    private var resizeHandle: some View {
        Color.clear.frame(width: 88, height: 5)
            .contentShape(Rectangle())
            .help(L10n.t("拖动调整弹窗高度", en: "Drag to resize the panel"))
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if state.panelDragStart == nil { state.panelDragStart = state.panelHeight }
                    state.onPanelResize?((state.panelDragStart ?? state.panelHeight) + value.translation.height)
                }
                .onEnded { _ in state.panelDragStart = nil })
    }
}

@MainActor
private struct TidePanelHeader: View {
    @ObservedObject var owner: AppState
    @ObservedObject var controller: DualClientController
    var showsRefreshButton: Bool = true

    var body: some View {
        let displayed = owner.displayedAccount
        let theme = TideTheme(skin: owner.preferences.effectiveSkin)
        let pace = displayed === owner ? owner.tidePace : displayed.tidePace(lowThreshold: owner.preferences.tideLowThreshold ?? 20)
        let id = owner.homeAccounts.first { $0.state === displayed }?.id ?? "primary"
        let active = controller.detected && controller.activeProfileID == id
        HStack(spacing: 10) {
            Button { owner.accountPickerPresented.toggle() } label: {
                HStack(spacing: 10) {
                    TideAvatar(index: owner.tideAvatarIndex(id))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displayed.snapshot?.accountLabel ?? "CodexUsageBar")
                            .font(TideTypography.account).foregroundStyle(theme.ink).lineLimit(1)
                        HStack(spacing: 6) {
                            if active {
                                Circle().fill(TidePalette.green).frame(width: 6, height: 6)
                                    .background(TidePalette.green.opacity(0.25), in: Circle().inset(by: -3))
                            }
                            Text(active ? L10n.t("当前登录", en: "Active login") : (displayed.snapshot != nil ? L10n.t("正在查看", en: "Viewing") : displayed.updateStatus.title))
                            if let plan = displayed.snapshot?.planType {
                                Text(plan.uppercased()).font(.system(size: 9.5, weight: .bold)).tracking(0.3)
                                    .foregroundStyle(theme.skin == .terminal ? theme.ink : theme.skin == .mono ? theme.background : .white)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background {
                                        if theme.skin == .terminal {
                                            RoundedRectangle(cornerRadius: 4).fill(Color.clear)
                                        } else if theme.skin == .mono {
                                            RoundedRectangle(cornerRadius: 4).fill(theme.ink)
                                        } else {
                                            LinearGradient(colors: [TidePalette.coral, TidePalette.indigo], startPoint: .leading, endPoint: .trailing)
                                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                        }
                                    }
                                    .overlay {
                                        if theme.skin == .terminal {
                                            RoundedRectangle(cornerRadius: 4).strokeBorder(theme.ink, lineWidth: 1)
                                        }
                                    }
                            }
                            if owner.preferences.effectiveShowMoodBadge {
                                let badgeTint: Color = pace == .low ? TidePalette.red : pace == .surging ? TidePalette.coral : pace == .full ? TidePalette.green : TidePalette.indigo
                                Text(pace.badgeTitle)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(theme.skin == .mono ? (pace == .low ? TidePalette.red : theme.ink) : badgeTint)
                                    .lineLimit(1).fixedSize()
                                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                                    .background((theme.skin == .mono ? theme.ink.opacity(0.07) : badgeTint.opacity(0.13)), in: Capsule())
                            }
                        }.font(TideTypography.caption).foregroundStyle(theme.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: owner.accountPickerPresented ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(TidePalette.tertiary)
                }
                .padding(.leading, 6).padding(.trailing, 10)
                .frame(height: 44)
                .background(theme.surface,
                            in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : (theme.skin == .tide ? 14 : theme.cardRadius), style: .circular))
                .overlay {
                    RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : (theme.skin == .tide ? 14 : theme.cardRadius), style: .circular)
                        .strokeBorder(theme.line)
                }
            }.buttonStyle(.plain).accessibilityLabel(L10n.t("查看账号", en: "View accounts"))
            let pinTitle = owner.isFloatingWidgetPinned
                ? L10n.t("取消桌面固定", en: "Unpin from Desktop")
                : L10n.t("固定到桌面", en: "Pin to Desktop")
            Button { owner.onToggleFloatingWidget?() } label: {
                Image(systemName: owner.isFloatingWidgetPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13.5, weight: .medium)).frame(width: 32, height: 32)
            }
            .buttonStyle(.plain).foregroundStyle(owner.isFloatingWidgetPinned ? TidePalette.indigo : theme.secondary)
            .background(owner.isFloatingWidgetPinned ? TidePalette.indigo.opacity(0.14) : theme.surface,
                        in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 10, style: .circular))
            .overlay {
                RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 10, style: .circular)
                    .strokeBorder(theme.line)
            }
            .help(pinTitle).accessibilityLabel(pinTitle)
            if showsRefreshButton {
                Button { owner.refreshAllAccounts() } label: {
                    if owner.isRefreshing { ProgressView().controlSize(.small).frame(width: 32, height: 32) }
                    else { Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32) }
                }
                .buttonStyle(.plain).foregroundStyle(theme.secondary)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 10, style: .circular))
                .overlay {
                    RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 10, style: .circular)
                        .strokeBorder(theme.line)
                }
                .disabled(owner.isRefreshing).keyboardShortcut("r").accessibilityLabel(L10n.t("刷新额度", en: "Refresh quota"))
            }
        }
        .padding(.horizontal, 14).padding(.top, showsRefreshButton ? 14 : 2).padding(.bottom, showsRefreshButton ? 10 : 6)
        if !active, controller.detected, !owner.accountPickerPresented, displayed.snapshot != nil {
            Button(L10n.t("正在查看备用账号 · 返回当前", en: "Viewing backup account · Return to active account")) {
                owner.selectedAccountID = controller.activeProfileID
                owner.showingSecondAccountDetails = controller.activeSecondary
            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(TidePalette.indigo).padding(.bottom, 6)
        }
    }
}

@MainActor
private struct TidePanelFooter: View {
    @ObservedObject var owner: AppState
    @ObservedObject var account: AppState
    let openSettings: () -> Void

    var body: some View {
        let status = account.updateStatus
        let theme = TideTheme(skin: owner.preferences.effectiveSkin)
        HStack(spacing: 8) {
            Button(action: openSettings) {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape").font(.system(size: 9.5, weight: .regular))
                    Text(L10n.t("设置", en: "Settings"))
                    key("⌘,", theme: theme)
                }
            }.keyboardShortcut(",")
            Button { owner.refreshAllAccounts() } label: {
                HStack(spacing: 4) { Text(L10n.t("刷新", en: "Refresh")); key("⌘R", theme: theme) }
            }.disabled(owner.isRefreshing)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Circle().fill(status == .verified ? TidePalette.green : status.isWarning ? TidePalette.amber : theme.tertiary)
                    .frame(width: 9, height: 9)
                Text((status == .verified ? account.lastSuccessfulAt ?? account.snapshot?.observedAt : nil)
                    .map { QuotaPresentation.time($0) + " " + status.title } ?? status.title)
                    .lineLimit(1)
            }.help(account.statusDetail)
            Button(L10n.t("退出", en: "Quit")) { NSApp.terminate(nil) }.padding(.leading, 5)
        }
        .buttonStyle(.plain).font(.system(size: 11.5, weight: .regular)).foregroundStyle(theme.tertiary)
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 14)
    }

    private func key(_ title: String, theme: TideTheme) -> some View {
        Text(title).font(TideTypography.mono).foregroundStyle(theme.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.line))
    }
}

private struct PanelContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

@MainActor
struct LoginItemSettingsView: View {
    @ObservedObject var controller: LoginItemController
    var body: some View {
        Section(L10n.t("启动", en: "Startup")) {
            Toggle(L10n.t("登录时自动启动", en: "Launch at login"), isOn: Binding(get: { controller.isOn }, set: { controller.setEnabled($0) }))
                .disabled(controller.isUpdating)
            Text(controller.statusText).font(.caption).foregroundStyle(.secondary)
            if controller.status == .requiresApproval {
                Button(L10n.t("打开系统登录项设置", en: "Open Login Items Settings")) { controller.openSystemSettings() }
            }
            if let error = controller.errorMessage { Text(error).font(.caption).foregroundStyle(.orange) }
            Text(L10n.t("建议将应用移到“应用程序”文件夹后开启。移动应用后请重新确认登录项状态。", en: "Move the app to Applications before enabling this. Check the login item again after moving the app."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { controller.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in controller.refresh() }
    }
}
