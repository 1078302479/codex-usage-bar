import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsTab {
    var title: String {
        switch self {
        case .accounts: return L10n.t("账号", en: "Account")
        case .menuBar: return L10n.t("菜单栏", en: "Menu Bar")
        case .appearance: return L10n.t("外观", en: "Appearance")
        case .connection: return L10n.t("连接与更新", en: "Connection & Updates")
        case .reminders: return L10n.t("通知", en: "Notifications")
        case .about: return L10n.t("关于", en: "About")
        }
    }
    var symbol: String {
        switch self {
        case .accounts: return "person.2"
        case .menuBar: return "menubar.rectangle"
        case .appearance: return "circle.lefthalf.filled"
        case .connection: return "arrow.triangle.2.circlepath"
        case .reminders: return "bell"
        case .about: return "info.circle"
        }
    }
    var subtitle: String {
        switch self {
        case .accounts: return L10n.t("查看额度和切换登录是两件事，互不影响。", en: "View quota for any monitored account without switching your login.")
        case .menuBar: return L10n.t("修改即时生效，上方预览会跟着更新。", en: "Changes take effect immediately and appear in the preview.")
        case .appearance: return L10n.t("让界面与你的工作环境保持一致。", en: "Adjust how CodexUsageBar looks and displays information.")
        case .connection: return L10n.t("管理客户端连接、额度核验与应用版本。", en: "Manage client connections, quota checks, and app updates.")
        case .reminders: return L10n.t("跟随客户端当前登录账号。", en: "Reminders follow the account signed in to the client.")
        case .about: return L10n.t("一个专注于 Codex 额度的菜单栏工具。", en: "A menu bar app for tracking Codex quotas.")
        }
    }
}

@MainActor
struct UsageSettingsView: View {
    @ObservedObject var state: AppState
    var size = OrbitLayout.settingsSize
    @Environment(\.orbitPreview) private var preview
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var widgetApps = WidgetApps()

    private final class WidgetApps: ObservableObject {
        @Published var running: [NSRunningApplication] = []

        @MainActor func refresh() {
            running = NSWorkspace.shared.runningApplications
        }
    }
    private var compactWidth: Bool { size.width < 720 }
    private func bind<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { state.preferences[keyPath: key] }, set: { state.preferences[keyPath: key] = $0 })
    }
    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([SettingsTab.accounts, .menuBar, .reminders, .appearance, .connection, .about], id: \.self) { tab in
                        Button { state.settingsTab = tab } label: {
                            HStack(spacing: 10) {
                                Image(systemName: tab.symbol).font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white).frame(width: 22, height: 22)
                                    .background(navColor(tab), in: RoundedRectangle(cornerRadius: 6))
                                Text(tab.title).font(.system(size: 13, weight: state.settingsTab == tab ? .semibold : .regular))
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(state.settingsTab == tab ? TidePalette.card : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).accessibilityAddTraits(state.settingsTab == tab ? .isSelected : [])
                    }
                    Spacer()
                    Text(state.appUpdates.currentVersion + " · Tide")
                        .font(.system(size: 11)).foregroundStyle(TidePalette.tertiary)
                        .padding(10)
                }
                .padding(.horizontal, 10).padding(.top, 37).padding(.bottom, 14)
                .frame(minHeight: size.height)
            }
            .frame(width: compactWidth ? 155 : 210).background(TidePalette.sidebar)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(state.settingsTab.title).font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                        Text(state.settingsTab == .reminders && state.reminders.scope == .allAccounts
                             ? L10n.t("重置卡到期提醒覆盖所有已监测账号。", en: "Reset credit expiry reminders cover all monitored accounts.") : state.settingsTab.subtitle)
                            .font(.system(size: 12.5)).foregroundStyle(TidePalette.tertiary)
                    }
                    Spacer()
                }.padding(.horizontal, compactWidth ? 18 : 30).padding(.top, 28).padding(.bottom, 12)
                settingsContent.id(state.settingsTab)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(TidePalette.card)
        }
        .foregroundStyle(TidePalette.ink).tint(TidePalette.indigo)
        .frame(width: size.width, height: size.height)
        .onAppear {
            state.cliDraft = state.preferences.cliPath
            state.antigravity.cliDraft = state.preferences.antigravityCLIPath ?? ""
        }
        .alert(L10n.t("删除账号？", en: "Remove account?"), isPresented: Binding(get: { state.pendingAccountDeletion != nil }, set: { if !$0 { state.cancelAccountDeletion() } })) {
            Button(L10n.t("取消", en: "Cancel"), role: .cancel) { state.cancelAccountDeletion() }
            Button(L10n.t("确认删除", en: "Remove Account"), role: .destructive) { state.confirmAccountDeletion() }
        } message: { Text(L10n.t("将退出并移除该账号，重新使用时需要登录。本地项目、聊天和模型配置会保留。", en: "This signs out and removes the account. Sign in again to use it. Local projects, chats, and model settings are preserved.")) }
    }
    @ViewBuilder private var settingsContent: some View {
        switch state.settingsTab {
        case .accounts: accountsPage
        case .menuBar: menuPage
        case .appearance: appearancePage
        case .connection: connectionPage
        case .reminders:
            VStack(alignment: .leading, spacing: 0) {
                Text(state.reminderAccount.map { L10n.t("当前登录账号：", en: "Active account: ") + ($0.snapshot?.accountLabel ?? L10n.t("等待核验", en: "Awaiting verification")) } ?? L10n.t("等待确认当前登录账号", en: "Identifying the active account"))
                    .font(.caption).foregroundStyle(PanelPalette.secondary).padding(.horizontal, 30).padding(.top, 12)
                ResetCreditReminderSettingsView(radar: state.radar, controller: state.reminders, lowQuota: state.lowQuotaReminders).disabled(preview)
            }
        case .about: aboutPage
        }
    }
    private func navColor(_ tab: SettingsTab) -> Color {
        switch tab {
        case .accounts: TidePalette.indigo
        case .menuBar: TidePalette.coral
        case .reminders: TidePalette.red
        case .appearance: TidePalette.color(0x3A3D45)
        case .connection: TidePalette.green
        case .about: TidePalette.color(0x9A9CA3)
        }
    }

    private var accountsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let verifiedCounts = state.homeAccounts.compactMap { $0.state.verified ? $0.state.snapshot?.resetCredits?.availableCount : nil }
                Text(L10n.t("\(state.homeAccounts.count) 个账号", en: "Accounts: \(state.homeAccounts.count)") + (verifiedCounts.count == state.homeAccounts.count ? L10n.t(" · 共 \(verifiedCounts.reduce(0, +)) 张重置卡", en: " · Reset credits: \(verifiedCounts.reduce(0, +))") : ""))
                    .font(.system(size: 11, weight: .bold)).tracking(0.8).foregroundStyle(TidePalette.tertiary)
                if DualClientPanelView.isVisible(state.dualClient) { DualClientPanelView(controller: state.dualClient) }
                if let message = state.accountManagementMessage {
                    Label(message, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(TidePalette.red)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: compactWidth ? 1 : 2),
                          alignment: .leading, spacing: 12) {
                    ForEach(state.orderedAccounts, id: \.id) { entry in
                        AccountSettingsCard(owner: state, account: entry.state, controller: state.dualClient, profileID: entry.id)
                    }
                    Button { state.addAccount() } label: {
                        VStack(spacing: 4) {
                            Text(L10n.t("＋ 添加账号", en: "＋ Add Account")).font(.system(size: 13, weight: .semibold))
                            Text(L10n.t("通过官方网页登录", en: "Sign in on the official website")).font(.system(size: 11))
                        }
                        .frame(maxWidth: .infinity, minHeight: 130)
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(TidePalette.tertiary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(TidePalette.tertiary)
                }
            }.padding(.horizontal, 30).padding(.top, 10).padding(.bottom, 24)
        }.disabled(preview)
    }

    private var menuPage: some View { TideMenuSettings(owner: state) }

    private var appearancePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. 皮肤引擎 + 液面双色一键点选
                workbenchCard {
                    HStack {
                        Text(L10n.t("皮肤引擎（Theme Pack）", en: "Skin Engine (Theme Pack)"))
                            .font(.system(size: 12.5, weight: .bold))
                        Spacer()
                        Picker("", selection: bind(\.appearance)) {
                            ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 196)
                    }
                    HStack(spacing: 10) {
                        ForEach(TideSkin.allCases) { skin in
                            skinPreviewCard(skin)
                        }
                    }
                    Divider().overlay(TidePalette.line)
                    HStack(spacing: 6) {
                        Text(L10n.t("液面双色", en: "Liquid"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(TidePalette.secondary)
                        ForEach(TideLiquidPalette.allCases) { preset in
                            paletteSwatchButton(preset)
                        }
                        Spacer(minLength: 0)
                    }
                    if state.preferences.effectiveLiquidPalette == .custom {
                        HStack(spacing: 16) {
                            ColorPicker(L10n.t("浪 · 5h 主色", en: "Wave · 5h"),
                                        selection: customLiquidColor(\.customWaveHex, kind: .short), supportsOpacity: false)
                            ColorPicker(L10n.t("潮 · 7d 主色", en: "Tide · 7d"),
                                        selection: customLiquidColor(\.customTideHex, kind: .long), supportsOpacity: false)
                            Spacer()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(TidePalette.settingsSurface, in: RoundedRectangle(cornerRadius: 9, style: .circular))
                        .overlay { RoundedRectangle(cornerRadius: 9, style: .circular).strokeBorder(TidePalette.line) }
                    }
                }

                desktopWidgetCard

                // 2. 弹窗模块编排
                workbenchCard {
                    HStack {
                        Text(L10n.t("弹窗模块编排", en: "Panel Modules"))
                            .font(.system(size: 12.5, weight: .bold))
                        Spacer()
                        Text(L10n.t("在「完整」档位生效", en: "Applies in Full mode"))
                            .font(.system(size: 11))
                            .foregroundStyle(TidePalette.tertiary)
                    }
                    moduleOrganizer
                }

                // 3. 左右双栏：热力图配色 & 节奏微标签  |  Force Touch 触感 & 轻音效
                HStack(alignment: .top, spacing: 12) {
                    workbenchCard {
                        Text(L10n.t("热力图配色 & 节奏微标签", en: "Heatmap & Mood Badge"))
                            .font(.system(size: 12, weight: .bold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(HeatmapColorTheme.allCases) { theme in
                                let selected = state.preferences.effectiveHeatmapTheme == theme
                                Button {
                                    state.preferences.heatmapTheme = theme
                                    TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                                } label: {
                                    Text(theme.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(selected ? .white : TidePalette.secondary)
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .frame(maxWidth: .infinity)
                                        .background(selected ? TidePalette.ink : TidePalette.settingsSurface, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider().overlay(TidePalette.line)
                        Toggle(L10n.t("顶栏显示状态节奏徽章", en: "Show mood badge in header"),
                               isOn: appearanceBinding(\.showMoodBadge, effective: \.effectiveShowMoodBadge))
                            .toggleStyle(.switch).controlSize(.small)
                            .font(.system(size: 11.5))
                    }
                    .frame(maxWidth: .infinity)

                    workbenchCard {
                        HStack {
                            Text(L10n.t("Force Touch 触感 & 轻音效", en: "Haptics & Sound"))
                                .font(.system(size: 12, weight: .bold))
                            Spacer()
                            Toggle("", isOn: appearanceBinding(\.soundFeedbackEnabled, effective: \.effectiveSoundEnabled))
                                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                                .help(L10n.t("开启潮汐轻音效", en: "Enable tide sound effects"))
                        }
                        Toggle(L10n.t("触控板微震动反馈", en: "Force Touch haptics"),
                               isOn: appearanceBinding(\.hapticFeedbackEnabled, effective: \.effectiveHapticEnabled))
                            .toggleStyle(.switch).controlSize(.small)
                            .font(.system(size: 11.5))
                        HStack(spacing: 6) {
                            soundPreview(L10n.t("💧 满血水滴", en: "💧 Refill"), kind: .refill)
                            soundPreview(L10n.t("🌊 退潮提示", en: "🌊 Low"), kind: .low)
                            soundPreview(L10n.t("⚙️ 切号咔嗒", en: "⚙️ Click"), kind: .click)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                // 4. 弹窗尺寸、语言、时区与自启动
                workbenchCard {
                    Text(L10n.t("语言、时区与系统", en: "Language, Time Zone & System"))
                        .font(.system(size: 12.5, weight: .bold))
                    HStack(spacing: 14) {
                        Picker(L10n.t("语言", en: "Language"), selection: Binding(
                            get: { state.preferences.effectiveAppLanguage },
                            set: { state.preferences.appLanguage = $0 }
                        )) {
                            ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Picker(L10n.t("时区", en: "Time Zone"), selection: Binding(
                            get: { state.preferences.effectiveTimeZoneMode },
                            set: { state.preferences.timeZoneMode = $0 }
                        )) {
                            ForEach(TimeZonePreference.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }.font(.system(size: 12))
                    Divider().overlay(TidePalette.line)
                    HStack(spacing: 18) {
                        Toggle(L10n.t("紧凑信息密度", en: "Compact layout"),
                               isOn: Binding(get: { state.preferences.panelCompact == true }, set: { state.preferences.panelCompact = $0 }))
                            .toggleStyle(.switch).controlSize(.small)
                        Toggle(L10n.t("固定为适屏高度", en: "Fit panel to screen"),
                               isOn: Binding(get: { state.preferences.panelFitsScreen == true }, set: { state.preferences.panelFitsScreen = $0 }))
                            .toggleStyle(.switch).controlSize(.small)
                        Spacer()
                    }.font(.system(size: 11.5))
                    Divider().overlay(TidePalette.line)
                    LoginItemSettingsView(controller: state.loginItem).disabled(preview)
                }
            }
            .padding(.horizontal, compactWidth ? 18 : 26)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .disabled(preview)
    }

    private func workbenchCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 14, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .circular).strokeBorder(TidePalette.line) }
    }

    private var desktopWidgetCard: some View {
        let preferences = state.preferences
        return workbenchCard {
            HStack {
                Text(L10n.t("桌面摆件", en: "Desktop Widget"))
                    .font(.system(size: 12.5, weight: .bold))
                Spacer()
                Button(state.isFloatingWidgetPinned
                       ? L10n.t("关闭桌面摆件", en: "Close Desktop Widget")
                       : L10n.t("打开桌面摆件", en: "Open Desktop Widget")) {
                    state.onToggleFloatingWidget?()
                }
                .controlSize(.small)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(FloatingWidgetStyle.allCases) { style in
                    widgetOption(style.title, selected: preferences.effectiveFloatingStyle == style) {
                        state.preferences.floatingWidgetStyle = style
                        TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
                    }
                }
            }
            Divider().overlay(TidePalette.line)
            Picker(L10n.t("显示条件", en: "Visibility"), selection: Binding(
                get: { state.preferences.effectiveFloatingAppRule },
                set: { state.preferences.floatingWidgetAppRule = $0 }
            )) {
                ForEach(FloatingWidgetAppRule.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if preferences.effectiveFloatingAppRule != .always {
                widgetAppPicker(selected: preferences.effectiveFloatingBundleIDs)
            }
        }
        .onAppear { widgetApps.refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            widgetApps.refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            widgetApps.refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            widgetApps.refresh()
        }
    }

    private func widgetOption(_ title: String, selected: Bool, symbol: String? = nil,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).lineLimit(1)
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(selected ? TidePalette.card : TidePalette.secondary)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(selected ? TidePalette.ink : TidePalette.settingsSurface, in: Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityAddTraits(selected && symbol == nil ? .isSelected : [])
    }

    private func widgetAppPicker(selected: [String]) -> some View {
        let columns = [GridItem(.adaptive(minimum: 110), spacing: 6, alignment: .leading)]
        var seen = Set(selected)
        let running = widgetApps.running.filter { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else { return false }
            return seen.insert(id).inserted
        }
        return VStack(alignment: .leading, spacing: 8) {
            if selected.isEmpty {
                Text(L10n.t("添加应用后生效", en: "Applies after you add an app"))
                    .font(.system(size: 11)).foregroundStyle(TidePalette.secondary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                    ForEach(selected, id: \.self) { id in
                        let name = widgetAppName(id)
                        widgetOption(name, selected: true, symbol: "xmark") {
                            state.preferences.floatingWidgetBundleIDs = state.preferences.effectiveFloatingBundleIDs.filter { $0 != id }
                        }
                        .accessibilityLabel(L10n.t("移除 \(name)", en: "Remove \(name)"))
                    }
                }
            }
            if !running.isEmpty {
                Text(L10n.t("快速添加运行中的应用", en: "Add Running Apps"))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(TidePalette.secondary)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                    ForEach(Array(running.prefix(8)), id: \.processIdentifier) { app in
                        if let id = app.bundleIdentifier {
                            let name = app.localizedName ?? widgetAppName(id)
                            widgetOption(name, selected: false, symbol: "plus") { addWidgetApp(id) }
                                .accessibilityLabel(L10n.t("添加 \(name)", en: "Add \(name)"))
                        }
                    }
                }
            }
            Button(L10n.t("＋ 选择其他应用…", en: "+ Choose Another App…"), action: chooseWidgetApp)
                .controlSize(.small)
        }
    }

    private func widgetAppName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        let bundle = Bundle(url: url)
        return (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }

    private func addWidgetApp(_ id: String) {
        let selected = state.preferences.effectiveFloatingBundleIDs
        guard !id.isEmpty, !selected.contains(id) else { return }
        state.preferences.floatingWidgetBundleIDs = selected + [id]
    }

    private func chooseWidgetApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        addWidgetApp(id)
    }

    private func skinPreviewCard(_ skin: TideSkin) -> some View {
        let selected = state.preferences.effectiveSkin == skin
        return Button {
            var next = state.preferences
            next.tideSkin = skin
            next.heatmapTheme = skin.recommendedHeatmapTheme(for: next.effectiveLiquidPalette)
            state.preferences = next
            TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    switch skin {
                    case .tide:
                        LinearGradient(colors: [TidePalette.color(0xFF9035), TidePalette.color(0xFDAC6D), TidePalette.color(0x7B6CFF)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    case .glass:
                        LinearGradient(colors: [Color.white.opacity(0.85), TidePalette.indigo.opacity(0.28), TidePalette.green.opacity(0.28)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    case .mono:
                        HStack(spacing: 0) { TidePalette.color(0x171717); TidePalette.color(0xECECE8) }
                    case .terminal:
                        ZStack {
                            TidePalette.color(0x0B110D)
                            Text("[████░░] 78%").font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(TidePalette.color(0x72FF9D))
                        }
                    }
                }
                .frame(height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .circular).strokeBorder(TidePalette.line) }

                Text(skin == .glass ? L10n.t("Liquid Glass", en: "Liquid Glass") : skin.title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(TidePalette.ink)
                    .lineLimit(1)
                Text(skin.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(TidePalette.secondary)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TidePalette.settingsSurface, in: RoundedRectangle(cornerRadius: 12, style: .circular))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .circular)
                    .strokeBorder(selected ? TidePalette.indigo : TidePalette.line, lineWidth: selected ? 1.8 : 1)
            }
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 14, style: .circular)
                        .stroke(TidePalette.indigo.opacity(0.18), lineWidth: 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func paletteSwatchButton(_ preset: TideLiquidPalette) -> some View {
        let selected = state.preferences.effectiveLiquidPalette == preset
        let waveColor = TideQuotaKind.short.liquidColors(dark: colorScheme == .dark, skin: .tide, palette: preset,
                                                         customWaveHex: state.preferences.customWaveHex,
                                                         customTideHex: state.preferences.customTideHex).surface
        let tideColor = TideQuotaKind.long.liquidColors(dark: colorScheme == .dark, skin: .tide, palette: preset,
                                                        customWaveHex: state.preferences.customWaveHex,
                                                        customTideHex: state.preferences.customTideHex).surface
        return Button {
            var next = state.preferences
            next.tideLiquidPalette = preset
            next.heatmapTheme = next.effectiveSkin.recommendedHeatmapTheme(for: preset)
            state.preferences = next
            TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
        } label: {
            HStack(spacing: 5) {
                HStack(spacing: -4) {
                    Circle().fill(waveColor).frame(width: 11, height: 11).overlay { Circle().strokeBorder(TidePalette.card, lineWidth: 1.2) }
                    Circle().fill(tideColor).frame(width: 11, height: 11).overlay { Circle().strokeBorder(TidePalette.card, lineWidth: 1.2) }
                }
                Text(preset.title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(TidePalette.ink).lineLimit(1)
            }
            .padding(.leading, 5).padding(.trailing, 8).padding(.vertical, 4)
            .background(TidePalette.settingsSurface, in: Capsule())
            .overlay { Capsule().strokeBorder(selected ? TidePalette.indigo : TidePalette.line, lineWidth: selected ? 1.5 : 1) }
        }
        .buttonStyle(.plain)
    }

    private func customLiquidColor(_ key: WritableKeyPath<Preferences, String?>, kind: TideQuotaKind) -> Binding<Color> {
        Binding {
            kind.liquidColors(dark: colorScheme == .dark, palette: state.preferences.effectiveLiquidPalette,
                              customWaveHex: state.preferences.customWaveHex,
                              customTideHex: state.preferences.customTideHex).surface
        } set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
                Int((min(1, max(0, $0)) * 255).rounded())
            }
            state.preferences.tideLiquidPalette = .custom
            state.preferences[keyPath: key] = String(format: "%02X%02X%02X", channels[0], channels[1], channels[2])
        }
    }

    private var moduleOrganizer: some View {
        let order = state.preferences.effectiveModuleOrder
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(order) { module in
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(TidePalette.tertiary)
                    Text(module.title).font(.system(size: 12, weight: .medium))
                    Spacer()
                    moduleMoveButton(module, offset: -1).disabled(module == order.first)
                    moduleMoveButton(module, offset: 1).disabled(module == order.last)
                    Toggle("", isOn: Binding(
                        get: { !state.preferences.effectiveHiddenModules.contains(module) },
                        set: { visible in
                            var hidden = state.preferences.effectiveHiddenModules
                            if visible { hidden.remove(module) } else { hidden.insert(module) }
                            state.preferences.tideHiddenModules = order.filter { hidden.contains($0) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(module == .tanks)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(TidePalette.settingsSurface, in: RoundedRectangle(cornerRadius: 9, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .circular).strokeBorder(TidePalette.line) }
            }
        }
    }

    private func moduleMoveButton(_ module: TidePanelModule, offset: Int) -> some View {
        let title = offset < 0 ? L10n.t("上移", en: "Move Up") : L10n.t("下移", en: "Move Down")
        return Button {
            var order = state.preferences.effectiveModuleOrder
            guard let index = order.firstIndex(of: module), order.indices.contains(index + offset) else { return }
            order.swapAt(index, index + offset)
            state.preferences.tideModuleOrder = order
            TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
        } label: {
            Image(systemName: offset < 0 ? "arrow.up" : "arrow.down")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(TidePalette.card, in: RoundedRectangle(cornerRadius: 6, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 6, style: .circular).strokeBorder(TidePalette.line) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(TidePalette.secondary)
        .help(title)
        .accessibilityLabel(module.title + " · " + title)
    }

    private func appearanceBinding<T>(_ key: WritableKeyPath<Preferences, T?>,
                                      effective: KeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { state.preferences[keyPath: effective] }, set: { state.preferences[keyPath: key] = $0 })
    }

    private func soundPreview(_ title: String, kind: TideFeedback.SoundKind) -> some View {
        Button {
            TideFeedback.playSound(kind, enabled: true, force: true)
            TideFeedback.haptic(.alignment, enabled: state.preferences.effectiveHapticEnabled)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(TidePalette.ink)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(TidePalette.settingsSurface, in: RoundedRectangle(cornerRadius: 8, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(TidePalette.line) }
        }
        .buttonStyle(.plain)
    }

    private var connectionPage: some View {
        Form {

                Section(L10n.t("本机 Codex", en: "Local Codex")) {
                    LabeledContent(L10n.t("账号", en: "Account"), value: state.snapshot?.accountLabel ?? L10n.t("尚未核验", en: "Unverified"))
                    LabeledContent(L10n.t("套餐", en: "Plan"), value: state.snapshot?.planType?.capitalized ?? L10n.t("未知", en: "Unknown"))
                    HStack {
                        TextField(L10n.t("Codex 路径（留空自动发现）", en: "Codex path (blank for auto-detect)"), text: $state.cliDraft).font(.system(size: 11))
                        Button(L10n.t("选择…", en: "Choose…")) { chooseCLI() }.disabled(preview)
                        Button(L10n.t("应用", en: "Apply")) { state.preferences.cliPath = state.cliDraft.trimmingCharacters(in: .whitespacesAndNewlines); state.refresh(reason: "应用连接设置") }.disabled(preview)
                    }
                    Text(L10n.t("可选择 Codex / ChatGPT 应用或 codex 可执行文件；留空自动发现。", en: "Choose the Codex or ChatGPT app, or the codex executable. Leave blank for auto-detection."))
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = state.errorMessage { Text(error).font(.caption).foregroundStyle(.orange) }
                    Button(L10n.t("复制 Codex 登录命令", en: "Copy Codex Sign-In Command")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("codex login", forType: .string) }
                    Text(L10n.t("登录由 Codex 管理。应用不复制认证文件，不保存 token；CLI 和桌面客户端可能使用不同账号，请核对来源。", en: "Codex manages sign-in. CodexUsageBar does not copy authentication files or store tokens. The CLI and desktop app may use different accounts."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                AntigravityConnectionSection(state: state, antigravity: state.antigravity, preview: preview)
                Section(L10n.t("额度更新", en: "Quota Updates")) {
                    Picker(L10n.t("更新方式", en: "Update Mode"), selection: bind(\.refreshMode)) {
                        ForEach(RefreshMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(L10n.t("默认跟随本机客户端额度变化，并在面板显示时每 15 秒、后台每 60 秒补充核验额度，避免漏掉重置卡或其他设备的变化。补查不拉取 Token 统计，休眠时暂停，失败后按退避策略重试。", en: "The app follows local client changes and checks quota every 15 seconds with the panel open and every 60 seconds in the background. These checks skip token statistics, pause during sleep, and retry with increasing delays after failures."))
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent(L10n.t("当前状态", en: "Status"), value: state.updateStatus.title)
                    Text(state.statusDetail).font(.caption)
                        .foregroundStyle(state.updateStatus.isWarning ? Color.orange : Color.secondary)
                    LabeledContent(L10n.t("更新方式", en: "Update Mode"), value: state.watchDescription)
                    LabeledContent(L10n.t("最近更新", en: "Last Update"), value: state.timestampLabel)
                    if let date = state.lastClientChange { LabeledContent(L10n.t("客户端变化", en: "Last Client Change"), value: QuotaPresentation.time(date)) }
                    Button(state.isRefreshing ? L10n.t("正在核验…", en: "Verifying…") : L10n.t("立即核验登录与额度", en: "Verify Account and Quota")) { state.refresh() }.disabled(state.isRefreshing || preview)
                }
                AppUpdateSettings(updates: state.appUpdates).disabled(preview)
                Section(L10n.t("数据口径", en: "How Quota Is Calculated")) {
                    Text(L10n.t("直接展示服务商返回的已用比例，以 100 − 已用计算剩余；两个窗口不相加。日志只用于触发核验，不覆盖当前账号额度。重置时间到达后等待新响应，不凭空补成 100%。", en: "Remaining quota is 100% minus the usage reported by the provider, calculated separately for each window. Logs trigger verification. When a reset is due, the display waits for confirmation from the provider."))
                        .font(.caption).foregroundStyle(.secondary)
                }

        }.formStyle(.grouped)
    }
    private var aboutPage: some View {
        ScrollView {
            VStack(spacing: 14) {
                OrbitMark(size: 50)
                    .padding(.top, 24)
                Text("CodexUsageBar").font(.system(size: 24, weight: .semibold)).tracking(-0.6)
                Text(L10n.t("让额度、重置时间与工作节奏，一目了然。", en: "See quota and reset times at a glance.")).font(.system(size: 12)).foregroundStyle(PanelPalette.secondary)
                Text("v" + state.appUpdates.currentVersion).font(.caption).foregroundStyle(PanelPalette.secondary)
                VStack(spacing: 0) {
                    Link(destination: URL(string: "https://github.com/1078302479/codex-usage-bar")!) {
                        HStack { Text(L10n.t("GitHub 项目", en: "GitHub Project")); Spacer(); Image(systemName: "arrow.up.right") }.padding(15)
                    }
                    Divider()
                    Button { state.settingsTab = .connection } label: {
                        HStack { Text(L10n.t("版本与更新", en: "Version & Updates")); Spacer(); Image(systemName: "chevron.right") }.padding(15)
                    }.buttonStyle(.plain)
                }.font(.system(size: 12)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(PanelPalette.border) }.padding(.top, 16)
                Text(L10n.t("独立社区项目，与 OpenAI 没有隶属关系。额度和 Token 数据来自本机 Codex 客户端，时间使用“外观”中选择的时区。", en: "Independent community project unaffiliated with OpenAI. Quota and token data come from the local Codex client. Times use the time zone selected in Appearance."))
                    .font(.system(size: 11)).foregroundStyle(PanelPalette.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity).padding(.horizontal, 30).padding(.bottom, 28)
        }
    }
    private func chooseCLI() {
        guard !preview else { return }
        let picker = NSOpenPanel(); picker.canChooseDirectories = false; picker.canChooseFiles = true
        picker.allowsMultipleSelection = false; picker.prompt = L10n.t("选择 Codex", en: "Choose Codex")
        picker.message = L10n.t("选择 Codex / ChatGPT 应用或 codex 可执行文件，应用会自动定位内置 CLI。", en: "Choose the Codex or ChatGPT app, or the codex executable. The built-in CLI will be located automatically.")
        if picker.runModal() == .OK, let url = picker.url { state.cliDraft = url.path }
    }
}

@MainActor
private struct AntigravityConnectionSection: View {
    @ObservedObject var state: AppState
    @ObservedObject var antigravity: AntigravityState
    let preview: Bool

    var body: some View {
        Section(L10n.t("Google Antigravity（可选扩展）", en: "Google Antigravity (Optional)")) {
            Toggle(L10n.t("启用 Antigravity 额度监测", en: "Monitor Antigravity Quota"), isOn: Binding(
                get: { state.preferences.isAntigravityEnabled },
                set: { enabled in
                    state.preferences.isAntigravityEnabled = enabled
                    if enabled { state.activePlatformTab = .overview }
                }
            ))
            Text(L10n.t("开启后在主弹窗顶部出现「总览 / Codex / Antigravity」切换，并在菜单栏支持双源同显、低额优先或单源固定。关闭后恢复仅显示 Codex。", en: "Enable Overview, Codex, and Antigravity tabs in the panel. The menu bar can show both providers, prioritize low quota, or pin one provider. Turning this off returns to Codex only."))
                .font(.caption).foregroundStyle(.secondary)

            if state.preferences.isAntigravityEnabled {
                Picker(L10n.t("数据来源", en: "Data Source"), selection: Binding(
                    get: { state.preferences.effectiveAntigravitySourceMode },
                    set: { state.preferences.effectiveAntigravitySourceMode = $0 }
                )) {
                    ForEach(AntigravityDataSourceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(state.preferences.effectiveAntigravitySourceMode.detail)
                    .font(.caption).foregroundStyle(.secondary)

                if state.preferences.effectiveAntigravitySourceMode == .cli {
                    HStack {
                        TextField(L10n.t("agy 路径（留空自动发现）", en: "agy path (blank for auto-detect)"), text: $antigravity.cliDraft).font(.system(size: 11))
                        Button(L10n.t("选择…", en: "Choose…")) { chooseAgyCLI() }.disabled(preview)
                        Button(L10n.t("应用", en: "Apply")) {
                            state.preferences.antigravityCLIPath = antigravity.cliDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        }.disabled(preview)
                    }
                    Button(L10n.t("复制 Antigravity 启动命令 (agy)", en: "Copy Antigravity Launch Command (agy)")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("agy", forType: .string)
                        antigravity.actionHint = L10n.t("已复制 agy 命令，请在终端启动并完成登录。", en: "agy command copied. Run it in Terminal and sign in.")
                    }
                } else {
                    LabeledContent(L10n.t("监听快照文件", en: "Watched Snapshot File"), value: AntigravityClient.defaultStatuslineFileURL.lastPathComponent)
                    Button(L10n.t("生成桥接脚本并复制 /statusline 命令", en: "Create Bridge Script and Copy /statusline Command")) {
                        let cmd = AntigravityClient.statuslineConfigureCommand()
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                        antigravity.actionHint = L10n.t("已生成桥接脚本并复制：\(cmd)", en: "Bridge script created and command copied: \(cmd)")
                    }
                    Text(L10n.t("在 Antigravity CLI 会话内粘贴该 /statusline 命令后，会话更新状态栏时会自动将只读 JSON 写入本机快照文件。", en: "Paste the /statusline command into an Antigravity CLI session. Status bar updates will write read-only JSON to a local snapshot file."))
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let hint = antigravity.actionHint {
                    Text(hint).font(.caption).foregroundStyle(TidePalette.green)
                }

                LabeledContent(L10n.t("已核验账号", en: "Verified Account"), value: antigravity.snapshot?.accountLabel ?? L10n.t("尚未核验", en: "Unverified"))
                Picker(L10n.t("套餐标签", en: "Plan Label"), selection: Binding(
                    get: { state.preferences.effectiveAntigravityPlanOverride },
                    set: { state.preferences.effectiveAntigravityPlanOverride = $0 }
                )) {
                    Text(antigravity.snapshot?.planTier.map { L10n.t("自动检测（\($0)）", en: "Auto-detect (\($0))") } ?? L10n.t("自动检测", en: "Auto-detect")).tag("")
                    Text("AI Pro").tag("AI PRO")
                    Text("AI Ultra").tag("AI ULTRA")
                    Text("Free").tag("FREE")
                    Text("Enterprise").tag("ENTERPRISE")
                }
                Text(L10n.t("agy /usage 暂不返回套餐字段；可在上方手动指定套餐标签，或切换为状态栏 JSON 自动读取。", en: "agy /usage does not report the plan. Choose a label manually or switch to status bar JSON to detect it automatically."))
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(L10n.t("当前状态", en: "Status"), value: antigravity.statusTitle)
                Text(antigravity.statusDetail)
                    .font(.caption)
                    .foregroundStyle(antigravity.lastFailure != nil ? Color.orange : Color.secondary)
                LabeledContent(L10n.t("最近更新", en: "Last Update"), value: antigravity.timestampLabel)
                Button(antigravity.isRefreshing ? L10n.t("正在核验…", en: "Verifying…") : L10n.t("立即核验 Antigravity", en: "Verify Antigravity")) {
                    antigravity.refresh(manual: true)
                }
                .disabled(antigravity.isRefreshing || preview)
            }
        }
    }

    private func chooseAgyCLI() {
        guard !preview else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.prompt = L10n.t("选择 agy", en: "Choose agy")
        picker.message = L10n.t("选择 Antigravity 应用或 agy 可执行文件，留空自动发现。", en: "Choose the Antigravity app or agy executable. Leave blank for auto-detection.")
        if picker.runModal() == .OK, let url = picker.url {
            antigravity.cliDraft = url.path
        }
    }
}
