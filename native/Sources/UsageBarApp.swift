import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    let state: AppState
    private(set) var statusItem: NSStatusItem!
    let popover = NSPopover()
    private(set) var settingsWindow: NSWindow?
    private(set) var panelWindow: NSWindow?
    private(set) var floatingPanel: NSPanel?
    private var lastExternalFrontmostBundleID: String?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var menuImageKey: MenuImageKey?
    private var signalTimer: Timer?
    private var signalDimmed = false

    private struct MenuImageKey: Equatable {
        let radarBadge: RadarBadge?
        let stacked: Bool
        let picture: TideMenuPicture?
        let dualPicture: DualTideMenuPicture?
        let lines: [String]
        let showIcon: Bool
        let appearance: AppAppearance
        let colors: [[NSColor]]
    }

    init(state: AppState = AppState()) {
        self.state = state
        super.init()
    }

    func configurePresentation() {
        NSApplication.shared.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self; button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
        popover.behavior = .transient
        popover.delegate = self
        state.onPanelResize = { [weak self] height in self?.resizePopover(requestedHeight: height) }
        state.onToggleFloatingWidget = { [weak self] in self?.toggleFloatingWidget() }
        state.radar.onShowSimulation = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.radar.simulation != nil else { return }
                self.state.accountPickerPresented = false
                if self.state.effectivePlatformTab == .antigravity { self.state.activePlatformTab = .codex }
                self.showPopover()
            }
        }
        state.radar.onMenuChange = { [weak self] in self?.updatePresentation() }
        state.onDisplayChange = { [weak self] in self?.updatePresentation() }
        updatePresentation()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = self
        configurePresentation()
        state.start()
        state.appUpdates.start()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.state.pause() }
        })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.state.resume(); self?.state.appUpdates.checkIfDue() }
        })
        for event in [NSWorkspace.didActivateApplicationNotification,
                      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] note in
                let desktopProcessChanged = note.name != NSWorkspace.didActivateApplicationNotification &&
                    (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .bundleURL?.path == DualClientController.desktopPath
                Task { @MainActor in
                    guard let self else { return }
                    self.updateFloatingWidgetVisibility()
                    if desktopProcessChanged && !self.state.paused {
                        self.state.dualClient.desktopProcessChanged()
                    }
                }
            })
        }
        if state.preferences.floatingWidgetPinned == true {
            openFloatingWidget()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.showPopover() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        state.reminders.refreshPermission()
        Task { await state.lowQuotaReminders.refreshPermission() }
        state.panelOpened()
        if settingsWindow == nil && panelWindow == nil && !popover.isShown { showPopover() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let identifier = response.notification.request.identifier
        let radarEvent = identifier.hasPrefix("usagebar.radar.")
        let action = response.actionIdentifier
        let profile = response.notification.request.content.userInfo["recommendedProfileID"] as? String
        guard action != LowQuotaReminder.later else { return }
        await MainActor.run {
            if identifier == "usagebar.test.radar" && self.state.radar.enabled {
                self.state.radar.simulate(preview: false)
                return
            }
            if radarEvent && self.state.radar.enabled {
                self.state.radar.endSimulation()
                if !self.state.radar.report.showsCard(at: Date()) {
                    self.state.radar.historyVisible = true
                    self.state.settingsTab = .reminders
                    self.openSettings()
                    return
                }
                self.state.accountPickerPresented = false
                self.state.activePlatformTab = .codex
                self.state.radar.expanded = true
            }
            self.showPopover()
            if action == LowQuotaReminder.showRecommendation, let profile, self.state.canSwitchAccount(profile) {
                self.state.selectedAccountID = profile
                self.state.accountPickerPresented = false
                if self.state.preferences.isAntigravityEnabled { self.state.activePlatformTab = .codex }
            }
        }
    }

    private var notificationLanguageIsEnglish: Bool?

    private func updateNotificationCategories() {
        let isEnglish = AppLocalization.isEnglish
        guard notificationLanguageIsEnglish != isEnglish else { return }
        notificationLanguageIsEnglish = isEnglish
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: LowQuotaReminder.forecastCategory, actions: [
                UNNotificationAction(identifier: LowQuotaReminder.showRecommendation, title: L10n.t("查看备用账号", en: "View Backup Account"), options: .foreground),
                UNNotificationAction(identifier: LowQuotaReminder.later, title: L10n.t("稍后", en: "Later"))
            ], intentIdentifiers: [])
        ])
    }

    private func updatePresentation() {
        settingsWindow?.title = L10n.t("CodexUsageBar 设置", en: "CodexUsageBar Settings")
        if Bundle.main.bundleIdentifier != nil { updateNotificationCategories() }
        updateWindowAppearance()
        updateFloatingWidgetVisibility()
        guard let button = statusItem?.button else { return }
        let displayed = state.menuBarAccount
        let radarBadge = state.radar.menuBadge
        var dualPicture = DualTideMenuPicture.make(owner: state, preferences: state.preferences)
        let lines = dualPicture == nil ? QuotaPresentation.stackedLines(snapshot: displayed.snapshot, preferences: state.preferences, verified: displayed.verified, now: displayed.now) : []
        let colors = dualPicture == nil ? MenuBarRenderer.stackedColors(snapshot: displayed.snapshot, preferences: state.preferences, verified: displayed.verified, now: displayed.now) : []
        let style = state.preferences.menuStyle
        let stacked = dualPicture == nil && style == .stack
        var picture = dualPicture == nil && style != .stack && style != .legacy ? TideMenuPicture.make(account: displayed, preferences: state.preferences) : nil
        picture?.radarBadge = radarBadge
        dualPicture?.radarBadge = radarBadge
        let imageKey = MenuImageKey(radarBadge: radarBadge, stacked: stacked, picture: picture, dualPicture: dualPicture,
                                   lines: stacked ? lines : [],
                                   showIcon: state.preferences.showIcon, appearance: state.preferences.appearance,
                                   colors: colors)
        updateSignalTimer(for: picture, dual: dualPicture)
        if let dualPicture {
            if menuImageKey != imageKey { button.image = dualPicture.image(dimmedSignal: signalDimmed) }
            button.imagePosition = .imageOnly
            if !button.title.isEmpty { button.title = "" }
        } else if let picture {
            if menuImageKey != imageKey { button.image = picture.image(dimmedSignal: signalDimmed) }
            button.imagePosition = .imageOnly
            if !button.title.isEmpty { button.title = "" }
        } else if stacked {
            if menuImageKey != imageKey {
                button.image = MenuBarRenderer.stackedImage(lines: lines, showIcon: state.preferences.showIcon, colors: colors, radarBadge: radarBadge)
            }
            button.imagePosition = .imageOnly
            // Install the replacement artwork before removing the old title.
            // An empty variable-length item can otherwise collapse during layout.
            if !button.title.isEmpty { button.title = "" }
        } else {
            let title = MenuBarRenderer.title(snapshot: displayed.snapshot, preferences: state.preferences, verified: displayed.verified, now: displayed.now)
            if !button.attributedTitle.isEqual(to: title) { button.attributedTitle = title }
            if state.preferences.showIcon {
                if menuImageKey != imageKey { button.image = radarBadge?.glyph ?? TideAppIcon.menuGlyph }
                button.imagePosition = .imageLeading
            } else {
                // Restore text rendering when leaving the stacked image layout.
                button.imagePosition = .noImage
                button.image = nil
            }
        }
        menuImageKey = imageKey
        var tooltipLines = [
            state.secondAccount == nil ? "CodexUsageBar" : ("CodexUsageBar · " + state.accountRole(state.dualClient.activeProfileID ?? "primary")),
            displayed.snapshot?.accountLabel ?? L10n.t("账号待核验", en: "Account awaiting verification"),
            displayed.updateStatus.title,
            displayed.statusDetail,
            displayed.timestampLabel,
            displayed.watchDescription
        ]
        if state.preferences.isAntigravityEnabled {
            let ag = state.antigravity
            tooltipLines.append("— Antigravity (\(ag.sourceMode.shortTitle)) —")
            tooltipLines.append((ag.snapshot?.accountLabel ?? "Antigravity") + " · " + ag.statusTitle)
            if let pinned = ag.pinnedGroup {
                tooltipLines.append(L10n.t("固定组：\(pinned.name) · \(ag.timestampLabel)", en: "Pinned group: \(pinned.name) · \(ag.timestampLabel)"))
            }
        }
        if radarBadge != nil {
            let radar = state.radar.simulation ?? state.radar.report
            let focus = radar.highlight(now: Date(), recovered: false)
            let notice = focus.kind == .preview ? ResetRadarController.Alert.preview.headline : ResetRadarController.Alert.reset.headline
            let detail = focus.event.map { AppLocalization.formatDate($0.date, format: "MM-dd HH:mm") + " · " + RadarReport.zoneLabel } ?? radar.target?.label ?? ""
            tooltipLines.insert((state.radar.simulation == nil ? "" : L10n.t("模拟 · ", en: "Demo · ")) + notice + " " + detail, at: 0)
        }
        button.toolTip = tooltipLines.joined(separator: "\n")
        button.setAccessibilityLabel("CodexUsageBar " + (dualPicture?.imageDescription ?? picture?.imageDescription ?? (stacked ? lines.joined(separator: "，") : displayed.menuTitle)))
    }

    private func updateWindowAppearance() {
        let appearance: NSAppearance?
        switch state.preferences.appearance {
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .light: appearance = NSAppearance(named: .aqua)
        case .system: appearance = nil
        }
        // AppKit owns appearance for the native hosts. A SwiftUI preferredColorScheme
        // can retain the previous forced scheme when changed back to nil.
        popover.appearance = appearance
        popover.contentViewController?.view.appearance = appearance
        settingsWindow?.appearance = appearance
        settingsWindow?.contentView?.appearance = appearance
        panelWindow?.appearance = appearance
        panelWindow?.contentView?.appearance = appearance
        floatingPanel?.appearance = appearance
        floatingPanel?.contentView?.appearance = appearance
        floatingPanel?.alphaValue = state.preferences.effectiveFloatingOpacity
        floatingPanel?.hasShadow = !state.preferences.effectiveFloatingStyle.isCodexStyle
    }

    private func openFloatingWidget() {
        guard floatingPanel == nil else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? statusItem?.button?.window?.screen ?? NSScreen.main
        let panel = TideFloatingWidgetPanel(state: state, screen: screen)
        floatingPanel = panel
        panel.delegate = self
        updateWindowAppearance()
        state.isFloatingWidgetPinned = true
        updateFloatingWidgetVisibility()
    }

    private func toggleFloatingWidget() {
        if floatingPanel != nil {
            closeFloatingWidget(clearPreference: true)
        } else {
            state.preferences.floatingWidgetPinned = true
            openFloatingWidget()
        }
        TideFeedback.haptic(.levelChange, enabled: state.preferences.effectiveHapticEnabled)
        TideFeedback.playSound(.click, enabled: state.preferences.effectiveSoundEnabled)
    }

    private func closeFloatingWidget(clearPreference: Bool = false) {
        if clearPreference { state.preferences.floatingWidgetPinned = false }
        guard let panel = floatingPanel else { return }
        saveFloatingWidgetFrame(panel)
        panel.delegate = nil
        panel.close()
        panel.contentViewController = nil
        floatingPanel = nil
        state.isFloatingWidgetPinned = false
    }

    private func saveFloatingWidgetFrame(_ panel: NSWindow) {
        let frame = panel.frame
        var preferences = state.preferences
        let changed = preferences.floatingWidgetWidth != frame.size.width
            || preferences.floatingWidgetHeight != frame.size.height
            || preferences.floatingWidgetX != frame.origin.x
            || preferences.floatingWidgetY != frame.origin.y
        guard changed else { return }
        preferences.floatingWidgetWidth = frame.size.width
        preferences.floatingWidgetHeight = frame.size.height
        preferences.floatingWidgetX = frame.origin.x
        preferences.floatingWidgetY = frame.origin.y
        state.preferences = preferences
    }

    private func updateFloatingWidgetVisibility() {
        let workspace = NSWorkspace.shared
        let active = workspace.frontmostApplication?.bundleIdentifier
        if let active, active != Bundle.main.bundleIdentifier {
            lastExternalFrontmostBundleID = active
        }
        guard let panel = floatingPanel, state.isFloatingWidgetPinned else { return }
        let effectiveFrontmost = active == Bundle.main.bundleIdentifier ? lastExternalFrontmostBundleID : active
        let running = Set(workspace.runningApplications.compactMap(\.bundleIdentifier))
        let allowSelf = settingsWindow?.isVisible == true
        let shouldShow = state.preferences.shouldShowFloatingWidget(
            frontmostBundleID: allowSelf ? active : effectiveFrontmost,
            runningBundleIDs: running,
            allowSelf: allowSelf
        )
        if shouldShow && !panel.isVisible { panel.orderFront(nil) }
        if !shouldShow && panel.isVisible { panel.orderOut(nil) }
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel = floatingPanel, notification.object as? NSWindow === panel else { return }
        saveFloatingWidgetFrame(panel)
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel = floatingPanel, notification.object as? NSWindow === panel else { return }
        saveFloatingWidgetFrame(panel)
    }

    private func updateSignalTimer(for picture: TideMenuPicture?, dual: DualTideMenuPicture?) {
        let pulse = (picture?.shouldPulse == true || dual?.shouldPulse == true) && !state.paused && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard pulse else {
            signalTimer?.invalidate()
            if signalDimmed {
                if let dual { statusItem.button?.image = dual.image() }
                else if let picture { statusItem.button?.image = picture.image() }
            }
            signalTimer = nil
            signalDimmed = false
            return
        }
        guard signalTimer == nil else { return }
        signalTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let dual = self.menuImageKey?.dualPicture, dual.shouldPulse {
                    self.signalDimmed.toggle()
                    self.statusItem.button?.image = dual.image(dimmedSignal: self.signalDimmed)
                } else if let picture = self.menuImageKey?.picture, picture.shouldPulse {
                    self.signalDimmed.toggle()
                    self.statusItem.button?.image = picture.image(dimmedSignal: self.signalDimmed)
                }
            }
        }
    }

    @objc private func statusClicked() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp, let button = statusItem.button {
            let menu = NSMenu()
            appendQuickSwitchMenuItems(to: menu)
            let refresh = NSMenuItem(title: L10n.t("核验额度", en: "Refresh Quota"), action: #selector(refreshQuota), keyEquivalent: "r"); refresh.target = self; menu.addItem(refresh)
            let settings = NSMenuItem(title: L10n.t("设置…", en: "Settings…"), action: #selector(openSettings), keyEquivalent: ","); settings.target = self; menu.addItem(settings)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: L10n.t("退出 CodexUsageBar", en: "Quit CodexUsageBar"), action: #selector(quit), keyEquivalent: "q"); quit.target = self; menu.addItem(quit)
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        } else if popover.isShown { popover.performClose(nil) } else { showPopover() }
    }

    private func appendQuickSwitchMenuItems(to menu: NSMenu) {
        let controller = state.dualClient
        if controller.isSwitching {
            let switching = NSMenuItem(title: L10n.t("正在切换账号并重启客户端…", en: "Switching account and restarting client…"), action: nil, keyEquivalent: "")
            switching.isEnabled = false
            menu.addItem(switching)
            if controller.isWaitingForSlowClose {
                let openClient = NSMenuItem(title: L10n.t("前往 ChatGPT 处理未保存内容", en: "Open ChatGPT"), action: #selector(activateDesktopFromMenu), keyEquivalent: "")
                openClient.target = self
                menu.addItem(openClient)
                let force = NSMenuItem(title: L10n.t("强制重启 ChatGPT", en: "Force Restart ChatGPT"), action: #selector(forceRestartFromMenu), keyEquivalent: "")
                force.target = self
                menu.addItem(force)
            }
            menu.addItem(.separator())
            return
        }

        let accounts = state.homeAccounts
        guard !accounts.isEmpty else { return }
        let directLaunch = controller.isDesktopClosed
        let targets = accounts.filter { state.canSwitchAccount($0.id) }
        guard !targets.isEmpty || (accounts.count > 1 && controller.detectionIssue != nil) else { return }

        if controller.detected, let activeID = controller.activeProfileID,
           let activeEntry = accounts.first(where: { $0.id == activeID }) {
            let letter = state.tideAvatarLabel(activeID)
            let name = activeEntry.state.snapshot?.accountLabel ?? letter
            let header = NSMenuItem(title: L10n.t("当前登录：\(letter) · \(name)", en: "Active: \(letter) · \(name)"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        } else if directLaunch {
            let header = NSMenuItem(title: L10n.t("ChatGPT 未运行 · 选择账号启动", en: "ChatGPT not running · Launch as"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        }

        if !targets.isEmpty {
            let container: NSMenu
            if targets.count > 4 {
                let sub = NSMenu()
                let parent = NSMenuItem(
                    title: directLaunch
                        ? L10n.t("以指定账号启动 ChatGPT", en: "Launch ChatGPT as")
                        : L10n.t("切换账号并重启 ChatGPT", en: "Switch Account & Restart"),
                    action: nil, keyEquivalent: ""
                )
                parent.submenu = sub
                menu.addItem(parent)
                container = sub
            } else {
                container = menu
            }

            for entry in targets {
                let letter = state.tideAvatarLabel(entry.id)
                let label = entry.state.snapshot?.accountLabel ?? letter
                let shortQuota = QuotaPresentation.value(entry.state.bucket?.primary, verified: entry.state.verified && !entry.state.isSigningOut, now: entry.state.now)
                let quotaSuffix = shortQuota == "--" ? "" : " · 5h \(shortQuota)"
                let title = directLaunch
                    ? L10n.t("以 \(letter) 启动（\(label)\(quotaSuffix)）", en: "Launch \(letter) (\(label)\(quotaSuffix))")
                    : L10n.t("切换到 \(letter) 并重启（\(label)\(quotaSuffix)）", en: "Switch to \(letter) (\(label)\(quotaSuffix))")
                let item = NSMenuItem(title: title, action: #selector(quickSwitchAccountFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id
                container.addItem(item)
            }
        } else if controller.detectionIssue != nil && !directLaunch {
            let retry = NSMenuItem(title: L10n.t("重新识别 ChatGPT 当前账号", en: "Re-detect Active ChatGPT Account"), action: #selector(redetectDesktopFromMenu), keyEquivalent: "")
            retry.target = self
            menu.addItem(retry)
        }
        menu.addItem(.separator())
    }

    @objc private func quickSwitchAccountFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, state.canSwitchAccount(id) else { return }
        TideFeedback.haptic(.levelChange, enabled: state.preferences.effectiveHapticEnabled)
        TideFeedback.playSound(.click, enabled: state.preferences.effectiveSoundEnabled)
        state.dualClient.switchToProfile(id, cliPath: state.preferences.cliPath)
    }

    @objc private func activateDesktopFromMenu() {
        state.dualClient.activateDesktopClient()
    }

    @objc private func forceRestartFromMenu() {
        state.dualClient.forceRestartPendingSwitch()
    }

    @objc private func redetectDesktopFromMenu() {
        state.dualClient.detectRunningAccount(force: true)
    }

    func showPopover() {
        settingsWindow?.close()
        NSApp.activate(ignoringOtherApps: true)
        if let panelWindow {
            state.setPanelVisible(true)
            panelWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard let button = statusItem.button else { return }
        if popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: QuotaPanelView(state: state, openSettings: { [weak self] in self?.openSettings() }))
        }
        state.now = Date()
        updatePresentation()
        resizePopover(requestedHeight: nil)
        state.panelOpened(); popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        state.setPanelVisible(popover.isShown)
        popover.contentViewController?.view.window?.makeKey()
        if !popover.isShown { showPanelWindow() }
    }

    func showPanelWindow() {
        settingsWindow?.close()
        closePopoverImmediately()
        if let panelWindow { panelWindow.makeKeyAndOrderFront(nil); return }
        popover.contentViewController = nil
        let host = NSHostingController(rootView: QuotaPanelView(state: state, openSettings: { [weak self] in self?.openSettings() }))
        let window = NSWindow(contentViewController: host)
        window.title = "CodexUsageBar"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        panelWindow = window
        state.setPanelVisible(true)
        updatePresentation()
        window.makeKeyAndOrderFront(nil)
    }
    func popoverDidClose(_ notification: Notification) {
        // Detach the SwiftUI observer tree so background quota/timer publications
        // cannot recompute or redraw a hidden panel. Business state stays alive.
        guard !popover.isShown else { return }
        if panelWindow == nil { state.setPanelVisible(false) }
        popover.contentViewController = nil
        state.panelDragStart = nil
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panelWindow {
            window.delegate = nil
            window.contentViewController = nil
            panelWindow = nil
            state.setPanelVisible(false)
            return
        }
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        window.delegate = nil
        window.contentViewController = nil
        settingsWindow = nil
        updateFloatingWidgetVisibility()
    }
    func windowDidMiniaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panelWindow { state.setPanelVisible(false) }
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panelWindow {
            state.setPanelVisible(true); state.panelOpened()
        }
    }

    private func resizePopover(requestedHeight: CGFloat?) {
        guard let button = statusItem?.button else { return }
        let available = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let maximum = max(160, available - 24)
        if let requestedHeight { state.panelPreferredHeight = requestedHeight }
        let chromeHeight: CGFloat
        if state.preferences.isAntigravityEnabled {
            switch state.effectivePlatformTab {
            case .codex:
                chromeHeight = state.accountPickerPresented ? 104 : 176
            case .overview, .antigravity:
                chromeHeight = 96
            }
        } else {
            chromeHeight = state.accountPickerPresented ? 68 : 138
        }
        // Header, footer and resize grip remain outside the scrollable content.
        // Fit the full content height whenever the screen has room so tabs avoid unnecessary scrollbars.
        let automatic = state.preferences.panelFitsScreen == true
            ? min(maximum, OrbitLayout.defaultPanelHeight)
            : (state.panelContentHeight > 0 ? min(maximum, ceil(state.panelContentHeight) + chromeHeight) : min(maximum, OrbitLayout.defaultPanelHeight))
        let desired = state.panelPreferredHeight ?? automatic
        let height = min(maximum, max(240, desired))
        let width = OrbitLayout.panelWidth
        guard abs(state.panelHeight - height) > 0.5 || popover.contentSize.height != height || popover.contentSize.width != width else { return }
        state.panelHeight = height
        let size = NSSize(width: width, height: height)
        popover.contentViewController?.preferredContentSize = size
        popover.contentSize = size
    }
    @objc private func refreshQuota() { state.refreshAllAccounts() }
    private func closePopoverImmediately() {
        let animates = popover.animates
        popover.animates = false
        popover.performClose(nil)
        popover.animates = animates
    }

    @objc func openSettings() {
        let sourceScreen = popover.contentViewController?.view.window?.screen ?? panelWindow?.screen
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? statusItem?.button?.window?.screen ?? NSScreen.main
        closePopoverImmediately()
        panelWindow?.close()
        if settingsWindow == nil {
            let screenFrame = sourceScreen?.visibleFrame ?? CGRect(origin: .zero, size: OrbitLayout.settingsSize)
            let frame = OrbitLayout.settingsFrame(in: screenFrame)
            let host = NSHostingController(rootView: UsageSettingsView(state: state, size: frame.size))
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.title = L10n.t("CodexUsageBar 设置", en: "CodexUsageBar Settings")
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.setFrame(frame, display: false)
            settingsWindow = window; updatePresentation()
        }
        NSApp.activate(ignoringOtherApps: true)
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.makeKeyAndOrderFront(nil)
        updateFloatingWidgetVisibility()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showPopover(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { await state.stop(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        closeFloatingWidget()
        signalTimer?.invalidate()
        state.appUpdates.stop()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

#if !STABILITY_TEST
@main
struct CodexUsageBarApplication {
    @MainActor static func main() {
        let app = NSApplication.shared
        if let id = Bundle.main.bundleIdentifier,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            running.activate(options: []); return
        }
        let delegate = AppDelegate(); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
