import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case vietnamese = "vi"
    case english = "en"

    var id: String { rawValue }

    var effectiveIsVietnamese: Bool {
        switch self {
        case .vietnamese: return true
        case .english: return false
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.lowercased().hasPrefix("vi")
        }
    }

    func displayName(isVi: Bool) -> String {
        switch self {
        case .system: return isVi ? "Theo hệ thống" : "System Default"
        case .vietnamese: return "Tiếng Việt"
        case .english: return "English"
        }
    }
}

/// Concise reactive string localizer (Vietnamese / English)
struct L10n {
    let isVi: Bool

    func t(_ vi: String, _ en: String) -> String {
        isVi ? vi : en
    }

    // Sidebar
    var navOverview: String { t("Tổng quan", "Overview") }
    var navPorts: String { t("Cổng USB", "USB Port") }
    var navDisplay: String { t("Cài đặt màn hình", "Screen Settings") }
    var navBluetooth: String { t("Kết nối BLE", "BLE Connection") }

    // Scenarios (Exact English from Image 1 -> Vietnamese translation)
    func sceneTitle(_ mode: SceneMode) -> String {
        switch mode {
        case .aiSmart:     return t("Chế độ AI", "AI Mode")
        case .digitalEco:  return t("Kết hợp", "Hybrid")
        case .turboSingle: return t("Đơn", "Single")
        case .balanced:    return t("Đôi", "Dual")
        }
    }

    func screenTimeoutLabel(_ opt: ScreenTimeoutOption) -> String {
        switch opt {
        case .min1:     return t("1 phút", "1 min")
        case .min5:     return t("5 phút", "5 min")
        case .min10:    return t("10 phút", "10 min")
        case .min30:    return t("30 phút", "30 min")
        case .alwaysOn: return t("Luôn bật", "Always On")
        }
    }

    func bleStateLabel(_ state: BLEConnectionState) -> String {
        switch state {
        case .idle: return t("Chưa kết nối", "Disconnected")
        case .scanning: return t("Đang quét BLE…", "Scanning BLE…")
        case .connecting(let n): return t("Đang kết nối \(n)…", "Connecting \(n)…")
        case .authenticating(let n): return t("Xác thực MiBLE (\(n))…", "Authenticating (\(n))…")
        case .connected(let n): return "BLE · \(n)"
        case .error(let msg): return t("Lỗi: \(msg)", "Error: \(msg)")
        }
    }

    func chartWindowLabel(_ win: ChartTimeWindow) -> String {
        switch win {
        case .min1: return t("1 phút", "1 min")
        case .min5: return t("5 phút", "5 min")
        case .all:  return t("Tất cả", "All")
        }
    }

    func portStatusText(_ port: PortState) -> String {
        if port.isResetting { return t("Đang reset PD…", "Resetting PD…") }
        if !port.isEnabled { return t("Đã tắt", "Off") }
        if port.watts > 0.05 || port.isPluggedIn { return t("Đang xả ra", "Outputting") }
        return t("Không có đầu ra", "No output")
    }

    func portProtocolBadge(_ port: PortState) -> String {
        if port.isResetting { return "RESET" }
        if !port.isEnabled { return "OFF" }
        if port.activeProtocol == .idle && port.watts <= 0.05 { return t("Chờ tải", "Idle") }
        if port.negotiatedMaxWatts > 0 {
            return "\(port.activeProtocol.displayLabel) · \(port.negotiatedMaxWatts)W"
        }
        if port.voltage >= 5.0 && port.watts > 0.05 {
            return "\(port.activeProtocol.displayLabel) · \(Int(port.voltage.rounded()))V"
        }
        return port.activeProtocol.displayLabel
    }
}
