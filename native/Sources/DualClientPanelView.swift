import SwiftUI

@MainActor
struct DualClientPanelView: View {
    @Environment(\.orbitPreview) private var preview
    @Environment(\.tidePanelPreferences) private var preferences
    @ObservedObject var controller: DualClientController
    var hideDesktopClosedHint: Bool = false

    static func isVisible(_ controller: DualClientController, hideDesktopClosedHint: Bool = false) -> Bool {
        if controller.isSwitching || controller.switchPhase != .idle || switchError(controller) != nil {
            return true
        }
        if !controller.detected {
            if hideDesktopClosedHint && controller.isDesktopClosed { return false }
            return true
        }
        return false
    }

    private static func switchError(_ controller: DualClientController) -> String? {
        controller.message.flatMap { text in
            if text.hasPrefix("已按所选账号") || text.hasPrefix("Launched with") || text.hasPrefix("Restarted with") {
                return nil
            }
            return text
        }
    }

    var body: some View {
        let theme = TideTheme(skin: preferences.effectiveSkin)
        VStack(alignment: .leading, spacing: 6) {
            if controller.switchPhase != .idle {
                phaseCard(theme: theme)
            } else if !controller.detected && !(hideDesktopClosedHint && controller.isDesktopClosed) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(statusText, systemImage: "info.circle")
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if controller.detectionIssue != nil && !controller.isSwitching {
                        Button(L10n.t("重新核验", en: "Re-verify")) { controller.detectRunningAccount(force: true) }
                            .buttonStyle(.link).disabled(preview || controller.detecting)
                    }
                }
                .font(.system(size: 10.5))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(theme.line) }
            }
            if let message = Self.switchError(controller) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(TidePalette.amber)
                        .padding(.top, 1)
                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        controller.dismissSwitchStatus()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.tertiary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.t("关闭提示", en: "Dismiss"))
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(TidePalette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .circular))
                .overlay { RoundedRectangle(cornerRadius: 11, style: .circular).strokeBorder(TidePalette.amber.opacity(0.32)) }
            }
        }
    }

    @ViewBuilder
    private func phaseCard(theme: TideTheme) -> some View {
        switch controller.switchPhase {
        case .idle:
            EmptyView()
        case .verifying(_, let label, let launching):
            progressBanner(theme: theme,
                           text: launching
                            ? L10n.t("正在核验 \(label) 并准备启动…", en: "Verifying \(label) before launch…")
                            : L10n.t("正在核验 \(label) 登录…", en: "Verifying \(label) login…"))
        case .closing(_, _, let slow):
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if slow {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(TidePalette.amber)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(slow
                         ? L10n.t("ChatGPT 尚未退出，请检查是否有未保存内容", en: "ChatGPT is still open. Check for unsaved work.")
                         : L10n.t("正在退出 ChatGPT…", en: "Quitting ChatGPT…"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                if slow {
                    HStack(spacing: 8) {
                        Button {
                            controller.activateDesktopClient()
                        } label: {
                            Label(L10n.t("前往 ChatGPT", en: "Open ChatGPT"), systemImage: "macwindow")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .circular))
                                .overlay { RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(theme.line) }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.ink)

                        Button {
                            controller.forceRestartPendingSwitch()
                        } label: {
                            Label(L10n.t("强制重启", en: "Force Restart"), systemImage: "bolt.fill")
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(TidePalette.red, in: RoundedRectangle(cornerRadius: 8, style: .circular))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(slow ? TidePalette.amber.opacity(0.12) : theme.card,
                        in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular))
            .overlay {
                RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular)
                    .strokeBorder(slow ? TidePalette.amber.opacity(0.4) : theme.line)
            }
        case .launching(_, let label):
            progressBanner(theme: theme,
                           text: L10n.t("正在以 \(label) 启动 ChatGPT…", en: "Launching ChatGPT as \(label)…"))
        case .succeeded(_, let label, let launched):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(TidePalette.green)
                Text(launched
                     ? L10n.t("已以 \(label) 启动客户端", en: "Launched client as \(label)")
                     : L10n.t("已切换至 \(label) 并重启客户端", en: "Switched to \(label) and restarted"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.ink)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button {
                    controller.dismissSwitchStatus()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.tertiary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("关闭提示", en: "Dismiss"))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(TidePalette.green.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular))
            .overlay {
                RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular)
                    .strokeBorder(TidePalette.green.opacity(0.35))
            }
        }
    }

    private func progressBanner(theme: TideTheme, text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.ink)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(theme.card, in: RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular))
        .overlay {
            RoundedRectangle(cornerRadius: theme.skin == .terminal ? 6 : 13, style: .circular)
                .strokeBorder(TidePalette.indigo.opacity(0.35))
        }
    }

    private var statusText: String {
        if controller.isSwitching { return L10n.t("正在切换账号并重启客户端…", en: "Switching account and restarting client…") }
        if controller.detecting { return L10n.t("正在识别 Codex 当前账号…", en: "Detecting active Codex account…") }
        return controller.detectionIssue?.rawValue ?? L10n.t("正在识别 Codex 当前账号…", en: "Detecting active Codex account…")
    }
}
