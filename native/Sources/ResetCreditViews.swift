import SwiftUI

@MainActor
struct ResetCreditReminderSettingsView: View {
    let radar: ResetRadarController
    @ObservedObject var controller: ResetCreditReminderController
    @ObservedObject var lowQuota: LowQuotaReminderController

    var body: some View {
        Form {
            RadarSettings(radar: radar, openSettings: controller.openSystemSettings)
            Section(L10n.t("用完预测", en: "Usage Forecast")) {
                Toggle(L10n.t("预计在重置前用完时提醒", en: "Notify if quota may run out before reset"), isOn: Binding(get: { lowQuota.forecastEnabled }, set: { value in
                    Task { await lowQuota.setForecastEnabled(value) }
                })).disabled(lowQuota.isUpdating)
                Text(L10n.t("根据最近 30 分钟的已核验额度估算，仅提醒当前登录账号。", en: "Estimates use the last 30 minutes of verified quota for the active account."))
                    .font(.caption).foregroundStyle(.secondary)
                if lowQuota.permission == .denied {
                    Button(L10n.t("在系统设置中允许通知", en: "Allow Notifications in System Settings")) { controller.openSystemSettings() }
                }
            }
            Section(L10n.t("低额度提醒", en: "Low Quota")) {
                Toggle(L10n.t("剩余额度达到阈值时提醒", en: "Notify when remaining quota reaches the threshold"), isOn: Binding(get: { lowQuota.enabled }, set: { value in
                    Task { await lowQuota.setEnabled(value) }
                })).disabled(lowQuota.isUpdating)
                Picker(L10n.t("提醒阈值", en: "Threshold"), selection: Binding(get: { lowQuota.threshold }, set: { lowQuota.setThreshold($0) })) {
                    ForEach(LowQuotaReminderController.thresholds, id: \.self) { value in
                        Text("\(value)%").tag(value)
                    }
                }.disabled(lowQuota.isUpdating)
                Text(L10n.t("当前登录账号的每个额度窗口在每次重置前最多提醒一次。", en: "The active account gets at most one reminder per window before each reset."))
                    .font(.caption).foregroundStyle(.secondary)
                if lowQuota.permission == .denied {
                    Button(L10n.t("在系统设置中允许通知", en: "Allow Notifications in System Settings")) { controller.openSystemSettings() }
                } else if lowQuota.permission == .unavailable {
                    Text(L10n.t("当前运行方式不支持通知。", en: "Notifications are unavailable in this environment.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L10n.t("额度恢复提醒", en: "Quota Recovery")) {
                Toggle(L10n.t("额度重置恢复可用时提醒", en: "Notify when quota is restored after reset"), isOn: Binding(get: { lowQuota.recoveryEnabled }, set: { value in
                    Task { await lowQuota.setRecoveryEnabled(value) }
                })).disabled(lowQuota.isUpdating)
                Text(L10n.t("Codex 5h / 7d 窗口或已启用的 Antigravity 模型组曾降至提醒阈值或更低，核验重置后额度已恢复时提醒一次。", en: "Get one reminder when a Codex window or monitored Antigravity group that reached the threshold is verified to have recovered after a reset."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L10n.t("重置卡到期提醒", en: "Reset Credit Expiry")) {
                Toggle(L10n.t("到期前 24 小时提醒", en: "Remind 24 hours before expiry"), isOn: Binding(get: { controller.enabled }, set: { value in
                    Task { await controller.setEnabled(value) }
                })).disabled(controller.isUpdating)
                Picker(L10n.t("提醒范围", en: "Reminder Scope"), selection: Binding(get: { controller.scope }, set: { controller.setScope($0) })) {
                    ForEach(ResetCreditReminderScope.allCases, id: \.self) { scope in
                        Text(scope.title).tag(scope)
                    }
                }.disabled(controller.isUpdating)
                Text(L10n.t("首次开启时请求 macOS 通知权限。通知只包含到期时间，不包含账号信息，也不会自动使用重置卡。", en: "macOS requests notification permission on first use. Reminders show the expiry time and leave account details and credit redemption to you."))
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent(L10n.t("系统通知", en: "System Notifications"), value: permissionLabel)
                Text(controller.message).font(.caption).foregroundStyle(.secondary)
                if controller.permission == .denied {
                    Button(L10n.t("打开系统通知设置", en: "Open Notification Settings")) { controller.openSystemSettings() }
                }
            }
            Section(L10n.t("提醒规则", en: "Reminder Rules")) {
                Text(L10n.t("每张卡在到期前 24 小时提醒一次；开启或唤醒时若已进入 24 小时范围，会在成功核验后补提醒。", en: "Each credit gets one reminder 24 hours before expiry. If reminders are enabled or the Mac wakes within that period, the reminder is sent after verification."))
                Text(L10n.t("同一账号、同一卡片的提醒会持久去重。发现卡片已使用、过期或账号变化后，取消对应提醒。只有数量而没有到期时间时不推算日期。", en: "Reminders are tracked per account and credit. They are cancelled when verification finds a redeemed or expired credit, or an account change. Scheduling requires an expiry date."))
                Text(L10n.t("开启提醒后每 15 分钟核验卡片状态，并在已知提醒时刻前额外核验；手动刷新可立即确认其他设备的变化。", en: "When reminders are on, credits are checked every 15 minutes and again before scheduled reminders. Refresh manually to check changes from other devices."))
            }.font(.caption)
            Section(L10n.t("系统投递", en: "Notification Delivery")) {
                Text(L10n.t("已安排的本地通知在正常退出应用后仍可投递。通知基于最近一次成功核验，其他设备用卡后须再次核验才能取消。电脑关机、休眠或专注模式可能让提醒延后。", en: "macOS can deliver scheduled notifications after the app quits. Redeeming a credit on another device cancels its reminder after the next verification. Shutdown, sleep, or Focus can delay delivery."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
        .onAppear { controller.refreshPermission() }
        .task { await lowQuota.refreshPermission() }
    }
    private var permissionLabel: String {
        switch controller.permission {
        case .unknown: return L10n.t("尚未申请", en: "Not Requested")
        case .allowed: return L10n.t("已允许", en: "Allowed")
        case .denied: return L10n.t("未允许", en: "Denied")
        case .unavailable: return L10n.t("当前运行方式不支持", en: "Unavailable")
        }
    }
}
