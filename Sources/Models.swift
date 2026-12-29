import SwiftUI
import Foundation

// MARK: - Navigation

enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Tổng quan"
    case ports = "Cổng & Giao thức"
    case display = "Màn hình TFT"
    case bluetooth = "Kết nối BLE"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "bolt.gauge.open"
        case .ports: return "cable.connector.horizontal"
        case .display: return "display"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        }
    }

    var accentColor: Color {
        switch self {
        case .overview: return .cyan
        case .ports: return .blue
        case .display: return .indigo
        case .bluetooth: return .mint
        }
    }
}

// MARK: - BLE Connection State

enum BLEConnectionState: Equatable {
    case idle
    case scanning
    case connecting(String)
    case authenticating(String)
    case connected(String)
    case error(String)

    var label: String {
        switch self {
        case .idle: return "Chưa kết nối"
        case .scanning: return "Đang quét BLE…"
        case .connecting(let name): return "Đang kết nối \(name)…"
        case .authenticating(let name): return "Xác thực MiBLE (\(name))…"
        case .connected(let name): return "BLE · \(name)"
        case .error(let msg): return "Lỗi: \(msg)"
        }
    }

    var isOnline: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusColor: Color {
        switch self {
        case .connected: return .green
        case .scanning, .connecting, .authenticating: return .orange
        case .error: return .red
        case .idle: return .secondary
        }
    }
}

// MARK: - Real CUKTECH 10 Ultra Hardware Enums (MIoT Spec njcuk.fitting.ad1204)

enum SceneMode: UInt8, CaseIterable, Identifiable {
    case aiSmart = 1
    case digitalEco = 2
    case turboSingle = 3
    case balanced = 4

    var id: UInt8 { rawValue }

    var title: String {
        switch self {
        case .aiSmart: return "AI"
        case .digitalEco: return "Kết hợp"
        case .turboSingle: return "Đơn"
        case .balanced: return "Đôi"
        }
    }

    var icon: String {
        switch self {
        case .aiSmart: return "sparkles"
        case .digitalEco: return "laptopcomputer.and.iphone"
        case .turboSingle: return "bolt.fill"
        case .balanced: return "waveform.circle"
        }
    }
}

enum ScreenTimeoutOption: UInt8, CaseIterable, Identifiable {
    case min1 = 5
    case min5 = 1
    case min10 = 2
    case min30 = 3
    case alwaysOn = 4

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .min1: return "1 phút"
        case .min5: return "5 phút"
        case .min10: return "10 phút"
        case .min30: return "30 phút"
        case .alwaysOn: return "Luôn bật"
        }
    }
}

enum ScreenLanguageOption: UInt8, CaseIterable, Identifiable {
    case english = 0
    case chinese = 1

    var id: UInt8 { rawValue }

    var label: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        }
    }
}

// MARK: - Charging Protocols

enum ChargingProtocol: String, CaseIterable, Identifiable, Codable {
    case idle = "NONE"
    case v5 = "5V"
    case pd = "PD"
    case pps = "PPS"
    case ufcs = "UFCS"
    case qc = "QC"
    case afc = "AFC"
    case fcp = "FCP"
    case scp = "SCP"

    var id: String { rawValue }

    var displayLabel: String {
        self == .idle ? "Idle" : rawValue
    }

    var color: Color {
        switch self {
        case .idle: return .secondary
        case .v5: return .teal
        case .pd: return .cyan
        case .pps: return .blue
        case .ufcs: return .mint
        case .qc: return .purple
        case .afc, .fcp, .scp: return .orange
        }
    }

    static func fromHardwareName(_ name: String) -> ChargingProtocol {
        switch name.uppercased() {
        case "5V": return .v5
        case "PD", "PD 3.1": return .pd
        case "PPS": return .pps
        case "UFCS": return .ufcs
        case "QC", "QC 5": return .qc
        case "AFC": return .afc
        case "FCP": return .fcp
        case "SCP": return .scp
        default: return .idle
        }
    }
}

struct ExtendedProtocolSwitches: Equatable, Codable {
    var c1PD: Bool = true
    var c1PPS: Bool = true
    var c1UFCS: Bool = true
    var c2PD: Bool = true
    var c2PPS: Bool = true
    var c2UFCS: Bool = true
    var c3SCP: Bool = true
    var c3UFCS: Bool = true
    var aSCP: Bool = true
    var aUFCS: Bool = true
}

// MARK: - Ports (CUKTECH 10 Ultra: 3x USB-C + 1x USB-A)

enum PortID: String, CaseIterable, Identifiable, Codable {
    case c1 = "C1"
    case c2 = "C2"
    case c3 = "C3"
    case usbA = "A"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .c1: return "USB-C1"
        case .c2: return "USB-C2"
        case .c3: return "USB-C3"
        case .usbA: return "USB-A"
        }
    }

    var maxWatts: Double {
        switch self {
        case .c1: return 120.0
        case .c2: return 120.0
        case .c3: return 44.0
        case .usbA: return 33.0
        }
    }

    var connectorSymbol: String {
        switch self {
        case .usbA: return "rectangle.inset.filled"
        default: return "capsule.inset.filled"
        }
    }

    var tint: Color {
        switch self {
        case .c1: return Color(red: 0.16, green: 0.72, blue: 1.0)
        case .c2: return Color(red: 0.34, green: 0.56, blue: 1.0)
        case .c3: return Color(red: 0.25, green: 0.86, blue: 0.72)
        case .usbA: return Color(red: 1.0, green: 0.64, blue: 0.22)
        }
    }

    var bitIndex: Int {
        switch self {
        case .c1: return 0
        case .c2: return 1
        case .c3: return 2
        case .usbA: return 3
        }
    }

    var delayTimePIID: UInt16 {
        switch self {
        case .c1: return 9
        case .c2: return 10
        case .c3: return 11
        case .usbA: return 12
        }
    }
}

struct PortState: Identifiable, Equatable {
    let id: PortID
    var isEnabled: Bool
    var isPluggedIn: Bool
    var deviceLabel: String
    var voltage: Double       // V
    var current: Double       // A
    var watts: Double         // W
    var energyWh: Double      // Session Wh
    var energyMah: Double = 0 // Session mAh
    var activeProtocol: ChargingProtocol
    var negotiatedMaxWatts: Int = 0
    var sharedC3A: Bool = false
    var delayEnabled: Bool = false
    var timerMinutes: Int = 0
    var isResetting: Bool = false

    var utilization: Double {
        guard id.maxWatts > 0 else { return 0 }
        return min(max(watts / id.maxWatts, 0), 1)
    }

    var statusText: String {
        if isResetting { return "Đang reset PD…" }
        if !isEnabled { return "Đã tắt" }
        if watts > 0.05 || isPluggedIn { return "Đang xả ra" }
        return "Chờ tải"
    }

    var protocolBadgeText: String {
        if isResetting { return "RESET" }
        if !isEnabled { return "OFF" }
        if activeProtocol == .idle && watts <= 0.05 { return "Chờ tải" }
        if negotiatedMaxWatts > 0 {
            return "\(activeProtocol.displayLabel) · \(negotiatedMaxWatts)W"
        }
        if voltage >= 5.0 && watts > 0.05 {
            return "\(activeProtocol.displayLabel) · \(Int(voltage.rounded()))V"
        }
        return activeProtocol.displayLabel
    }
}

// MARK: - Power History Sample & Time Window

enum ChartTimeWindow: String, CaseIterable, Identifiable {
    case min1 = "1 phút"
    case min5 = "5 phút"
    case all = "Tất cả"

    var id: String { rawValue }

    var maxSeconds: TimeInterval? {
        switch self {
        case .min1: return 60
        case .min5: return 300
        case .all: return nil
        }
    }
}

struct PowerSample: Identifiable {
    let id = UUID()
    let timestamp: Date
    let totalWatts: Double
    let primaryVoltageV: Double
    let totalCurrentA: Double
    let c1Watts: Double
    let c2Watts: Double
    let c3Watts: Double
    let aWatts: Double
}

// MARK: - Display & Device Settings (1.57" TFT Screen)

enum ScreenRotation: Int, CaseIterable, Identifiable {
    case deg0 = 0
    case deg90 = 90
    case deg180 = 180
    case deg270 = 270

    var id: Int { rawValue }
    var label: String { "\(rawValue)°" }
}

enum ScreenThemeStyle: String, CaseIterable, Identifiable {
    case telemetry = "Đa cổng chi tiết"
    case minimal = "Tổng công suất lớn"
    case waveform = "Đồ thị thời gian thực"

    var id: String { rawValue }
}

struct ChargerSettings: Equatable {
    var sceneMode: SceneMode = .aiSmart
    var screenTimeout: ScreenTimeoutOption = .min5
    var screenLanguage: ScreenLanguageOption = .english
    var screenOffWhileIdle: Bool = false
    var screenDirectionLock: Bool = false
    var usbAAlwaysOn: Bool = false
    var protocolSwitches = ExtendedProtocolSwitches()
    var specV2Supported: Bool = true

    // Local preview styling for the virtual 1.57" TFT mirror
    var previewBrightness: Double = 0.88
    var previewRotation: ScreenRotation = .deg0
    var previewTheme: ScreenThemeStyle = .telemetry

    // Hardware identity read via MIoT Service 1 & GATT 0004
    var manufacturer: String = "CUKTECH"
    var hardwareModel: String = "njcuk.fitting.ad1204"
    var serialNumber: String = ""
    var firmwareVersion: String = "2.1.2_0042"
}

// MARK: - Discovered BLE Device, Cloud Device & Logs

struct DiscoveredBLEDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let isCuktechCandidate: Bool
    let productIDHex: String?
    let advertisedMAC: String?
    let lastSeen: Date
}

struct CloudDeviceInfo: Identifiable, Equatable {
    let id: String // did
    let name: String
    let model: String
    let mac: String
    let token: String
    let beaconkey: String

    var bestBLEToken: String {
        !token.isEmpty ? token : beaconkey
    }
}

struct SavedChargerProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var accountLabel: String = ""
    var mac: String = ""
    var bleUUID: String = ""
    var tokenHex: String
    var lastConnectedAt: Date? = nil

    var normalizedMAC: String {
        Self.normalizeMAC(mac)
    }

    var isTokenValid: Bool {
        MiBLESession.parseHexToken(tokenHex) != nil
    }

    var maskedToken: String {
        let t = tokenHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 10 else { return t }
        return "\(t.prefix(6))…\(t.suffix(4))"
    }

    static func normalizeMAC(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "-", with: ":")
        if !cleaned.contains(":") && cleaned.count == 12 {
            return stride(from: 0, to: 12, by: 2).map { i -> String in
                let s = cleaned.index(cleaned.startIndex, offsetBy: i)
                let e = cleaned.index(s, offsetBy: 2)
                return String(cleaned[s..<e])
            }.joined(separator: ":")
        }
        return cleaned
    }
}

struct BLELogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let level: Level
    let message: String

    enum Level: String {
        case info = "INFO"
        case ble = "BLE"
        case crypto = "AUTH"
        case miot = "MIoT"
        case warn = "WARN"

        var color: Color {
            switch self {
            case .info: return .secondary
            case .ble: return .cyan
            case .crypto: return .purple
            case .miot: return .mint
            case .warn: return .orange
            }
        }
    }
}
