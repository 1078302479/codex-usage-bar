import SwiftUI
import AppKit

/// Layout and visual tokens shared by the quota panel and settings window.
enum OrbitLayout {
    static let panelWidth: CGFloat = 372
    static let defaultPanelHeight: CGFloat = 820
    static let settingsSize = CGSize(width: 860, height: 650)

    static func settingsFrame(in visibleFrame: CGRect) -> CGRect {
        let horizontalInset = min(16, visibleFrame.width / 16)
        let verticalInset = min(16, visibleFrame.height / 16)
        let available = visibleFrame.insetBy(dx: horizontalInset, dy: verticalInset)
        let width = min(settingsSize.width, available.width)
        let height = min(settingsSize.height, available.height)
        return CGRect(x: visibleFrame.midX - width / 2, y: visibleFrame.midY - height / 2,
                      width: width, height: height)
    }
}

struct OrbitPreviewKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var orbitPreview: Bool {
        get { self[OrbitPreviewKey.self] }
        set { self[OrbitPreviewKey.self] = newValue }
    }
}

extension View {
    func orbitCard(cornerRadius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        return background {
            shape.fill(PanelPalette.background)
                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        }
        .overlay { shape.strokeBorder(PanelPalette.border).allowsHitTesting(false) }
    }
}

struct OrbitActionStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .foregroundStyle(prominent ? PanelPalette.background : PanelPalette.primary)
            .background(prominent ? PanelPalette.primary : PanelPalette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(prominent ? Color.clear : PanelPalette.border, lineWidth: 1) }
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

@MainActor
struct OrbitMark: View {
    var size: CGFloat = 26
    private static let appIcon: NSImage? = {
        let bundle = Bundle.main
        guard let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String else { return nil }
        let file = (name as NSString).pathExtension.isEmpty ? name + ".icns" : name
        return bundle.url(forResource: file, withExtension: nil).flatMap { NSImage(contentsOf: $0) }
    }()

    var body: some View {
        Group {
            if let appIcon = Self.appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                HStack(spacing: 0) {
                    Text("›").font(.system(size: size * 0.8, weight: .medium))
                    Text("_").font(.system(size: size * 0.52, weight: .medium)).foregroundStyle(PanelPalette.shortRing)
                }
                .foregroundStyle(PanelPalette.background).frame(width: size, height: size)
                .background(PanelPalette.primary, in: RoundedRectangle(cornerRadius: size * 0.3))
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
struct OrbitSwitchButton: View {
    @ObservedObject var owner: AppState
    @ObservedObject var account: AppState
    @ObservedObject var controller: DualClientController
    let profileID: String
    var expanded = false
    var subtle = false
    var title = "切换账号"
    @Environment(\.orbitPreview) private var preview
    @StateObject private var resetHolder = ResetHolder()

    @MainActor
    private final class ResetHolder: ObservableObject {
        var task: Task<Void, Never>?
        func arm(owner: AppState, profileID: String) {
            cancel()
            task = Task { [weak owner] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                if owner?.pendingSwitchConfirmation == profileID {
                    withAnimation(.easeOut(duration: 0.14)) { owner?.pendingSwitchConfirmation = nil }
                }
            }
        }
        func cancel() { task?.cancel(); task = nil }
    }

    private var directLaunch: Bool { controller.canLaunchDirectly(profileID) }
    private var enabled: Bool { owner.canSwitchAccount(profileID) }
    private var confirming: Bool { owner.pendingSwitchConfirmation == profileID && !directLaunch }
    private var switchingThis: Bool { controller.isSwitching && controller.targetProfileID == profileID }

    var body: some View {
        HStack(spacing: 4) {
            if confirming {
                Button {
                    resetHolder.cancel()
                    withAnimation(.easeOut(duration: 0.14)) { owner.pendingSwitchConfirmation = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .frame(width: 24, height: 30)
                        .foregroundStyle(PanelPalette.secondary)
                        .background(PanelPalette.background, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(PanelPalette.border) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("取消切换", en: "Cancel switch"))
            }
            Button {
                if directLaunch || confirming {
                    executeSwitch()
                } else {
                    if !preview { TideFeedback.haptic(.alignment, enabled: owner.preferences.effectiveHapticEnabled) }
                    withAnimation(.easeInOut(duration: 0.14)) { owner.pendingSwitchConfirmation = profileID }
                    resetHolder.arm(owner: owner, profileID: profileID)
                }
            } label: {
                HStack(spacing: 5) {
                    if switchingThis {
                        ProgressView().controlSize(.mini)
                    } else if directLaunch {
                        Image(systemName: "play.fill").font(.system(size: 9.5))
                    } else if !confirming {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    Text(buttonText)
                }.frame(maxWidth: expanded ? .infinity : nil)
            }
            .buttonStyle(OrbitAccountSwitchStyle(subtle: subtle && !confirming, destructive: confirming))
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.45)
            .help(directLaunch
                  ? L10n.t("直接以此账号启动 ChatGPT 客户端", en: "Launch ChatGPT with this account")
                  : (confirming
                     ? L10n.t("再次点击确认重启 ChatGPT，请先保存任务", en: "Click again to confirm restarting ChatGPT")
                     : L10n.t("点击后二次确认，将重启客户端切换至此账号", en: "Click to confirm switching and restarting client")))
            .accessibilityLabel(directLaunch
                                ? L10n.t("以 \(account.snapshot?.accountLabel ?? "此账号") 启动客户端", en: "Launch client with \(account.snapshot?.accountLabel ?? "this account")")
                                : L10n.t("切换至 \(account.snapshot?.accountLabel ?? "此账号") 并重启客户端", en: "Switch to \(account.snapshot?.accountLabel ?? "this account") and restart client"))
        }
        .onDisappear {
            resetHolder.cancel()
            if owner.pendingSwitchConfirmation == profileID { owner.pendingSwitchConfirmation = nil }
        }
    }

    private var buttonText: String {
        if switchingThis { return L10n.t("切换中…", en: "Switching…") }
        if directLaunch { return L10n.t("启动", en: "Launch") }
        if confirming { return preview ? L10n.t("模拟切换", en: "Simulate") : L10n.t("确认重启", en: "Restart") }
        return title
    }

    private func executeSwitch() {
        resetHolder.cancel()
        owner.pendingSwitchConfirmation = nil
        if preview, let scope = account.snapshot?.accountScope {
            _ = controller.confirmProfile(scope: scope)
            owner.selectedAccountID = profileID
        } else {
            TideFeedback.haptic(.levelChange, enabled: owner.preferences.effectiveHapticEnabled)
            TideFeedback.playSound(.click, enabled: owner.preferences.effectiveSoundEnabled)
            controller.switchToProfile(profileID, cliPath: owner.preferences.cliPath)
        }
    }
}

struct OrbitAccountSwitchStyle: ButtonStyle {
    var subtle: Bool
    var destructive: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 30)
            .foregroundStyle(destructive ? Color.white : (subtle ? PanelPalette.primary : PanelPalette.background))
            .background(
                destructive ? TidePalette.red : (subtle ? PanelPalette.background : PanelPalette.primary),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(destructive ? Color.clear : (subtle ? PanelPalette.primary.opacity(0.25) : Color.clear)) }
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}
