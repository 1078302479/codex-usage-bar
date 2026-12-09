import Foundation
import Network

struct RecoveryPolicy: Sendable {
    var retryDelays: [TimeInterval] = [5, 15, 30, 60, 120, 300]
    var mergeDelay: TimeInterval = 1
    var wakeDelay: TimeInterval = 2

    func delay(at attempt: Int) -> TimeInterval {
        retryDelays[min(max(0, attempt), retryDelays.count - 1)]
    }
}

enum UpdateStatus: Equatable {
    case waiting, checking, verified, stale, resetPending, sleeping
    case failed(CodexFailure)

    var title: String {
        switch self {
        case .waiting: return L10n.t("尚未核验", en: "Unverified")
        case .checking: return L10n.t("正在核验", en: "Checking")
        case .verified: return L10n.t("已核验", en: "Verified")
        case .stale: return L10n.t("数据已过期", en: "Stale")
        case .resetPending: return L10n.t("重置待确认", en: "Reset pending")
        case .sleeping: return L10n.t("休眠暂停", en: "Paused during sleep")
        case .failed(let failure):
            switch failure {
            case .networkUnavailable: return L10n.t("网络请求失败", en: "Network error")
            case .serviceUnavailable: return L10n.t("服务暂不可用", en: "Service unavailable")
            case .timeout: return L10n.t("核验超时", en: "Check timed out")
            case .processStopped: return L10n.t("连接已断开", en: "Disconnected")
            case .authRequired: return L10n.t("需要登录", en: "Sign-in required")
            case .unsupported: return L10n.t("版本不兼容", en: "Unsupported version")
            case .missingCLI: return L10n.t("未找到 Codex", en: "Codex not found")
            case .permissionDenied: return L10n.t("启动被阻止", en: "Launch blocked")
            case .invalidResponse: return L10n.t("数据无法识别", en: "Unrecognized response")
            case .accountChanged: return L10n.t("账号变化待核验", en: "Account changed")
            case .noQuota: return L10n.t("暂无套餐额度", en: "No quota available")
            }
        }
    }
    var symbol: String {
        switch self {
        case .verified: return "checkmark.shield"
        case .waiting, .checking: return "arrow.triangle.2.circlepath"
        case .sleeping: return "moon"
        case .stale, .resetPending: return "clock"
        case .failed(.networkUnavailable): return "wifi.exclamationmark"
        case .failed(.authRequired): return "person.crop.circle.badge.exclamationmark"
        case .failed: return "exclamationmark.triangle"
        }
    }
    var isWarning: Bool {
        switch self { case .stale, .resetPending, .failed: return true; default: return false }
    }
}

/// Reachability is a retry hint, not proof that the quota service is reachable.
final class ConnectivityMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    init(onChange: @escaping @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { onChange($0.status == .satisfied) }
    }
    func start() { monitor.start(queue: DispatchQueue(label: "com.usagebar.connectivity", qos: .utility)) }
    func stop() { monitor.cancel() }
}
