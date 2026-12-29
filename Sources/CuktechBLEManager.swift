import Foundation
import SwiftUI
import AppKit
import CoreBluetooth
import Combine
import UniformTypeIdentifiers

@MainActor
final class CuktechManager: NSObject, ObservableObject, Identifiable {
    let tabID = UUID()
    var id: UUID { tabID }

    /// Optional profile bound to this Finder tab (nil = fresh setup tab)
    @Published var boundProfile: SavedChargerProfile?
    var onProfileUpdated: ((SavedChargerProfile) -> Void)?

    // MARK: - App Localization

    @Published var appLanguage: AppLanguage = AppLanguage(
        rawValue: UserDefaults.standard.string(forKey: "cuktech_app_language") ?? "system"
    ) ?? .system {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "cuktech_app_language")
        }
    }

    var l10n: L10n {
        L10n(isVi: appLanguage.effectiveIsVietnamese)
    }

    var tabDisplayName: String {
        if let name = boundProfile?.name, !name.isEmpty { return name }
        if !lastDeviceName.isEmpty { return lastDeviceName }
        return l10n.t("Củ sạc mới", "New Charger")
    }

    // MARK: - Published Telemetry & Settings

    @Published var connectionState: BLEConnectionState = .idle
    @Published var ports: [PortState]
    @Published var settings = ChargerSettings()
    @Published var uptimeSeconds: Int = 0
    @Published var peakWatts: Double = 0.0
    @Published var sampleCount: Int = 0
    @Published var isRecordingSession: Bool = false
    @Published var recordedSamples: [PowerSample] = []
    @Published var connectedRSSI: Int = 0
    @Published var connectedMAC: String = ""
    @Published var history: [PowerSample] = []

    // BLE Discovery, Multi-Charger Profiles, Auto-Connect & Auth
    @Published var bluetoothAuthorization: CBManagerState = .unknown
    @Published var isScanning: Bool = false
    @Published var discoveredDevices: [DiscoveredBLEDevice] = []
    @Published var selectedDeviceID: UUID?
    @Published var savedProfiles: [SavedChargerProfile] = []
    @Published var activeProfileID: UUID? {
        didSet {
            if let id = activeProfileID {
                UserDefaults.standard.set(id.uuidString, forKey: "cuktech_active_profile_id")
            } else {
                UserDefaults.standard.removeObject(forKey: "cuktech_active_profile_id")
            }
            syncLegacyFieldsFromActiveProfile()
        }
    }
    @Published var bleTokenHex: String = UserDefaults.standard.string(forKey: "cuktech_ble_token") ?? ""
    @Published var autoConnectEnabled: Bool = {
        if UserDefaults.standard.object(forKey: "cuktech_auto_connect") == nil { return true }
        return UserDefaults.standard.bool(forKey: "cuktech_auto_connect")
    }() {
        didSet {
            UserDefaults.standard.set(autoConnectEnabled, forKey: "cuktech_auto_connect")
            if autoConnectEnabled && !isBLEAuthenticated && hasSavedDevice {
                attemptAutoReconnect()
            }
        }
    }
    @Published var lastDeviceUUIDString: String = UserDefaults.standard.string(forKey: "cuktech_last_device_uuid") ?? ""
    @Published var lastDeviceMAC: String = UserDefaults.standard.string(forKey: "cuktech_last_device_mac") ?? ""
    @Published var lastDeviceName: String = UserDefaults.standard.string(forKey: "cuktech_last_device_name") ?? ""
    @Published var logs: [BLELogEntry] = []

    private var userInitiatedDisconnect = false
    private var autoReconnectTask: Task<Void, Never>?
    private var autoConnectPendingScan = false
    private var connectingProfileID: UUID?

    // CoreBluetooth internals
    private var centralManager: CBCentralManager?
    private var peripheralsByID: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var charsByUUID: [String: CBCharacteristic] = [:]

    // MiBLE Standard Auth + Parcel + MIoT Spec v2 session internals
    private var miBLESession: MiBLESession?
    private var authChannel: MiBLEParcelChannel?
    private var specCmdChannel: MiBLEParcelChannel?
    private var specNotifyChannel: MiBLEParcelChannel?
    private var authCtrlWaiter: CheckedContinuation<Data, Error>?
    private var authCtrlTimeoutTask: Task<Void, Never>?
    private var notifyWaiters: [String: (cont: CheckedContinuation<Void, Error>, timeout: Task<Void, Never>)] = [:]
    private var pendingSpecRequests: [UInt16: (cont: CheckedContinuation<DecodedSpecFrame, Error>, timeout: Task<Void, Never>)] = [:]
    private var nextTID: UInt16 = 1
    private var specVersion: UInt8 = 2
    private var bleTask: Task<Void, Never>?
    private var connectTimeoutTask: Task<Void, Never>?
    private var scanTimeoutTask: Task<Void, Never>?
    private var blePollTimer: Timer?
    private var authRetryCount: Int = 0
    private var lastConnectTargetDevice: DiscoveredBLEDevice?
    private var lastConnectTargetProfile: SavedChargerProfile?
    private var lastDiscoveryUIUpdate: [UUID: Date] = [:]

    // Strict FIFO async lock so user writes NEVER collide with 2s telemetry polling on 001A
    private var isSpecBusy: Bool = false
    private var specLockWaiters: [CheckedContinuation<Void, Never>] = []
    private var pollHoldUntil: Date = .distantPast

    // MARK: - Computed Telemetry

    var totalWatts: Double {
        ports.reduce(0) { $0 + $1.watts }
    }

    var totalMaxWatts: Double { 120.0 }

    var totalUtilization: Double {
        min(max(totalWatts / totalMaxWatts, 0), 1)
    }

    var totalEnergyWh: Double {
        ports.reduce(0) { $0 + $1.energyWh }
    }

    var totalEnergyMah: Double {
        ports.reduce(0) { $0 + $1.energyMah }
    }

    var totalCurrentA: Double {
        ports.reduce(0) { $0 + $1.current }
    }

    /// Primary active voltage (highest wattage active port, or highest active voltage)
    var primaryVoltageV: Double {
        if let top = ports.filter({ $0.watts > 0.05 }).max(by: { $0.watts < $1.watts }) {
            return top.voltage
        }
        return ports.map(\.voltage).max() ?? 0.0
    }

    var primaryProtocolSummary: String {
        let active = ports.filter { $0.isEnabled && $0.watts > 0.05 }
        if active.isEmpty { return "Đang chờ tải" }
        let unique = Array(NSOrderedSet(array: active.map { $0.protocolBadgeText })) as? [String] ?? []
        return unique.prefix(2).joined(separator: " · ")
    }

    var activePortCount: Int {
        ports.filter { $0.isEnabled && $0.watts > 0.1 }.count
    }

    func filteredHistory(for window: ChartTimeWindow) -> [PowerSample] {
        guard let maxSec = window.maxSeconds else { return history }
        let cutoff = Date().addingTimeInterval(-maxSec)
        let subset = history.filter { $0.timestamp >= cutoff }
        return subset.count >= 2 ? subset : Array(history.suffix(30))
    }

    var formattedUptime: String {
        let h = uptimeSeconds / 3600
        let m = (uptimeSeconds % 3600) / 60
        let s = uptimeSeconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    var activeProfile: SavedChargerProfile? {
        if let boundProfile { return boundProfile }
        if let id = activeProfileID, let found = savedProfiles.first(where: { $0.id == id }) {
            return found
        }
        return savedProfiles.first
    }

    var isTokenValid: Bool {
        if let p = boundProfile { return p.isTokenValid }
        if let p = activeProfile, p.isTokenValid { return true }
        if savedProfiles.contains(where: { $0.isTokenValid }) { return true }
        return MiBLESession.parseHexToken(bleTokenHex) != nil
    }

    var isBLEAuthenticated: Bool {
        if case .connected = connectionState, miBLESession?.keys != nil {
            return true
        }
        return false
    }

    var hasSavedDevice: Bool {
        if let p = boundProfile {
            return !p.bleUUID.isEmpty || !p.normalizedMAC.isEmpty
        }
        if let p = activeProfile, (!p.bleUUID.isEmpty || !p.normalizedMAC.isEmpty) { return true }
        return !lastDeviceUUIDString.isEmpty || !lastDeviceMAC.isEmpty
    }

    // MARK: - Init

    convenience init(boundProfile: SavedChargerProfile?, appLanguage: AppLanguage) {
        self.init(isFleetTab: true, initialProfile: boundProfile, language: appLanguage)
    }

    override convenience init() {
        self.init(isFleetTab: false, initialProfile: nil, language: nil)
    }

    private init(isFleetTab: Bool, initialProfile: SavedChargerProfile?, language: AppLanguage?) {
        self.ports = PortID.allCases.map { pid in
            PortState(
                id: pid,
                isEnabled: true,
                isPluggedIn: false,
                deviceLabel: "",
                voltage: 0,
                current: 0,
                watts: 0,
                energyWh: 0,
                energyMah: 0,
                activeProtocol: .idle,
                negotiatedMaxWatts: 0
            )
        }

        super.init()
        if let language {
            self.appLanguage = language
        }

        if isFleetTab {
            self.boundProfile = initialProfile
            if let p = initialProfile {
                self.bleTokenHex = p.tokenHex
                self.lastDeviceName = p.name
                self.lastDeviceMAC = p.normalizedMAC
                self.lastDeviceUUIDString = p.bleUUID
                self.connectedMAC = p.normalizedMAC
                addLog(.info, "Tab \"\(p.name)\"\(p.accountLabel.isEmpty ? "" : " (\(p.accountLabel))") · Token \(p.maskedToken)")
            } else {
                self.bleTokenHex = ""
                self.lastDeviceName = ""
                self.lastDeviceMAC = ""
                self.lastDeviceUUIDString = ""
                addLog(.info, "Tab củ sạc mới — hãy thêm Token hoặc quét QR Mi Home để kết nối.")
            }
            ensureCentralManager()
        } else {
            loadSavedProfiles()
            addLog(.info, "Khởi tạo CUKTECH 10 Ultra Control (AD1204U · MiBLE StandardAuth + MIoT Spec v2)")
            ensureCentralManager()
        }
    }

    func applyBoundProfile(_ profile: SavedChargerProfile) {
        self.boundProfile = profile
        self.bleTokenHex = profile.tokenHex
        self.lastDeviceName = profile.name
        self.lastDeviceMAC = profile.normalizedMAC
        self.lastDeviceUUIDString = profile.bleUUID
        if !profile.normalizedMAC.isEmpty {
            self.connectedMAC = profile.normalizedMAC
        }
        addLog(.crypto, "Đã cập nhật hồ sơ \"\(profile.name)\"\(profile.normalizedMAC.isEmpty ? "" : " [\(profile.normalizedMAC)]")")
    }

    // MARK: - Multi-Charger / Multi-Token Profiles Persistence

    private func loadSavedProfiles() {
        if let data = UserDefaults.standard.data(forKey: "cuktech_saved_profiles_v1"),
           let decoded = try? JSONDecoder().decode([SavedChargerProfile].self, from: data) {
            savedProfiles = decoded
        }

        // Auto-migrate legacy single-token storage so existing users keep their charger seamlessly
        if savedProfiles.isEmpty && MiBLESession.parseHexToken(bleTokenHex) != nil {
            let migrated = SavedChargerProfile(
                name: lastDeviceName.isEmpty ? "CUKTECH 10 Ultra" : lastDeviceName,
                accountLabel: "Mặc định",
                mac: SavedChargerProfile.normalizeMAC(lastDeviceMAC),
                bleUUID: lastDeviceUUIDString,
                tokenHex: bleTokenHex.trimmingCharacters(in: .whitespacesAndNewlines),
                lastConnectedAt: Date()
            )
            savedProfiles = [migrated]
            persistSavedProfiles()
        }

        if let savedActiveStr = UserDefaults.standard.string(forKey: "cuktech_active_profile_id"),
           let savedActiveUUID = UUID(uuidString: savedActiveStr),
           savedProfiles.contains(where: { $0.id == savedActiveUUID }) {
            activeProfileID = savedActiveUUID
        } else {
            activeProfileID = savedProfiles.first?.id
        }
        syncLegacyFieldsFromActiveProfile()
    }

    private func persistSavedProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(data, forKey: "cuktech_saved_profiles_v1")
        }
    }

    private func syncLegacyFieldsFromActiveProfile() {
        guard let p = activeProfile else { return }
        bleTokenHex = p.tokenHex
        lastDeviceName = p.name
        if !p.normalizedMAC.isEmpty { lastDeviceMAC = p.normalizedMAC }
        if !p.bleUUID.isEmpty { lastDeviceUUIDString = p.bleUUID }
        UserDefaults.standard.set(bleTokenHex, forKey: "cuktech_ble_token")
        UserDefaults.standard.set(lastDeviceName, forKey: "cuktech_last_device_name")
        UserDefaults.standard.set(lastDeviceMAC, forKey: "cuktech_last_device_mac")
        UserDefaults.standard.set(lastDeviceUUIDString, forKey: "cuktech_last_device_uuid")
    }

    func upsertProfile(_ profile: SavedChargerProfile, setActive: Bool = true) {
        var normalized = profile
        normalized.mac = SavedChargerProfile.normalizeMAC(profile.mac)
        normalized.tokenHex = profile.tokenHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        if normalized.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            normalized.name = "CUKTECH 10 Ultra #\(savedProfiles.count + 1)"
        }

        if let idx = savedProfiles.firstIndex(where: { $0.id == normalized.id }) {
            savedProfiles[idx] = normalized
        } else if !normalized.mac.isEmpty,
                  let macIdx = savedProfiles.firstIndex(where: { $0.normalizedMAC == normalized.mac }) {
            normalized.id = savedProfiles[macIdx].id
            if normalized.bleUUID.isEmpty { normalized.bleUUID = savedProfiles[macIdx].bleUUID }
            savedProfiles[macIdx] = normalized
        } else {
            savedProfiles.append(normalized)
        }

        persistSavedProfiles()
        if setActive || activeProfileID == nil {
            activeProfileID = normalized.id
        }
        addLog(.crypto, "Đã lưu hồ sơ \"\(normalized.name)\"\(normalized.mac.isEmpty ? "" : " [\(normalized.mac)]") · Token \(normalized.maskedToken)")
    }

    func importCloudDevices(_ devices: [CloudDeviceInfo], accountLabel: String) -> [SavedChargerProfile] {
        var imported: [SavedChargerProfile] = []
        let cleanAccount = accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        for dev in devices {
            let token = dev.bestBLEToken
            guard MiBLESession.parseHexToken(token) != nil else { continue }
            let mac = SavedChargerProfile.normalizeMAC(dev.mac)
            let existing = savedProfiles.first(where: { !mac.isEmpty && $0.normalizedMAC == mac })
            let profile = SavedChargerProfile(
                id: existing?.id ?? UUID(),
                name: dev.name.isEmpty ? "CUKTECH 10 Ultra" : dev.name,
                accountLabel: cleanAccount.isEmpty ? (existing?.accountLabel ?? "") : cleanAccount,
                mac: mac,
                bleUUID: existing?.bleUUID ?? "",
                tokenHex: token,
                lastConnectedAt: existing?.lastConnectedAt
            )
            upsertProfile(profile, setActive: imported.isEmpty)
            imported.append(profile)
        }
        return imported
    }

    func deleteProfile(_ id: UUID) {
        let wasActive = (activeProfileID == id)
        if wasActive && isBLEAuthenticated {
            disconnectBLE(userInitiated: true)
        }
        savedProfiles.removeAll { $0.id == id }
        persistSavedProfiles()
        if wasActive {
            activeProfileID = savedProfiles.first?.id
            if savedProfiles.isEmpty {
                bleTokenHex = ""
                lastDeviceUUIDString = ""
                lastDeviceMAC = ""
                lastDeviceName = ""
                UserDefaults.standard.removeObject(forKey: "cuktech_ble_token")
                UserDefaults.standard.removeObject(forKey: "cuktech_last_device_uuid")
                UserDefaults.standard.removeObject(forKey: "cuktech_last_device_mac")
                UserDefaults.standard.removeObject(forKey: "cuktech_last_device_name")
            }
        }
        addLog(.ble, "Đã xóa 1 hồ sơ củ sạc khỏi danh sách.")
    }

    func matchingProfile(for device: DiscoveredBLEDevice) -> SavedChargerProfile? {
        if let mac = device.advertisedMAC, !mac.isEmpty {
            let norm = SavedChargerProfile.normalizeMAC(mac)
            if let byMAC = savedProfiles.first(where: { !$0.normalizedMAC.isEmpty && $0.normalizedMAC == norm }) {
                return byMAC
            }
        }
        let idStr = device.id.uuidString
        if let byUUID = savedProfiles.first(where: { !$0.bleUUID.isEmpty && $0.bleUUID == idStr }) {
            return byUUID
        }
        return nil
    }

    func resolveTokenForCurrentConnection(peripheralID: UUID, mac: String) -> (tokenData: Data, profile: SavedChargerProfile?)? {
        // 0. If this tab is bound to a specific charger profile, ALWAYS use its own token!
        if let bp = boundProfile, let data = MiBLESession.parseHexToken(bp.tokenHex) {
            return (data, bp)
        }
        // 1. Explicit profile user clicked to connect
        if let cid = connectingProfileID,
           let p = savedProfiles.first(where: { $0.id == cid }),
           let data = MiBLESession.parseHexToken(p.tokenHex) {
            return (data, p)
        }
        // 2. Exact MAC match across ALL saved accounts/chargers
        let normMAC = SavedChargerProfile.normalizeMAC(mac)
        if !normMAC.isEmpty,
           let p = savedProfiles.first(where: { $0.normalizedMAC == normMAC }),
           let data = MiBLESession.parseHexToken(p.tokenHex) {
            return (data, p)
        }
        // 3. CoreBluetooth UUID match
        let uuidStr = peripheralID.uuidString
        if let p = savedProfiles.first(where: { $0.bleUUID == uuidStr }),
           let data = MiBLESession.parseHexToken(p.tokenHex) {
            return (data, p)
        }
        // 4. Currently selected active profile
        if let p = activeProfile, let data = MiBLESession.parseHexToken(p.tokenHex) {
            return (data, p)
        }
        // 5. Fallback legacy single token
        if let data = MiBLESession.parseHexToken(bleTokenHex) {
            return (data, nil)
        }
        return nil
    }

    func connectToProfile(_ profile: SavedChargerProfile) {
        activeProfileID = profile.id
        connectingProfileID = profile.id
        syncLegacyFieldsFromActiveProfile()
        let needsDisconnectDelay = isBLEAuthenticated || activePeripheral != nil
        if needsDisconnectDelay {
            disconnectBLE(userInitiated: false)
        }
        userInitiatedDisconnect = false
        authRetryCount = 0

        // Reset port telemetry immediately when switching to another charger
        for i in ports.indices {
            ports[i].watts = 0
            ports[i].voltage = 0
            ports[i].current = 0
            ports[i].energyWh = 0
            ports[i].energyMah = 0
            ports[i].activeProtocol = .idle
            ports[i].isPluggedIn = false
        }
        history.removeAll()
        peakWatts = 0
        sampleCount = 0

        let proceed = { [weak self] in
            guard let self else { return }
            if let matchedBLE = self.discoveredDevices.first(where: { dev in
                let macOk = !profile.normalizedMAC.isEmpty && (dev.advertisedMAC?.uppercased() == profile.normalizedMAC)
                let idOk = !profile.bleUUID.isEmpty && dev.id.uuidString == profile.bleUUID
                return macOk || idOk
            }) {
                self.connectToDevice(matchedBLE, profileOverride: profile)
                return
            }
            self.attemptAutoReconnect(targetProfile: profile)
        }

        if needsDisconnectDelay {
            // Give CoreBluetooth & charger firmware 400ms to cleanly finish releasing the previous GATT link
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                proceed()
            }
        } else {
            proceed()
        }
    }

    // MARK: - Logging & Token

    func addLog(_ level: BLELogEntry.Level, _ message: String) {
        let entry = BLELogEntry(timestamp: Date(), level: level, message: message)
        logs.insert(entry, at: 0)
        if logs.count > 160 {
            logs.removeLast(logs.count - 160)
        }
    }

    func saveToken(_ newToken: String? = nil) {
        if let newToken {
            bleTokenHex = newToken
        }
        let cleaned = bleTokenHex.trimmingCharacters(in: .whitespacesAndNewlines)
        bleTokenHex = cleaned
        UserDefaults.standard.set(cleaned, forKey: "cuktech_ble_token")
        if MiBLESession.parseHexToken(cleaned) != nil {
            addLog(.crypto, "Đã lưu BLE Token hợp lệ (\(cleaned.count / 2) bytes). Sẵn sàng xác thực StandardAuth.")
        } else {
            addLog(.warn, "Token phải là 24 hoặc 32 ký tự hex (12 hoặc 16 bytes).")
        }
    }

    private func saveLastConnectedDevice(id: UUID, name: String, mac: String, profile: SavedChargerProfile?) {
        let resolvedName = profile?.name ?? (name.isEmpty ? "CUKTECH 10 Ultra" : name)
        lastDeviceUUIDString = id.uuidString
        lastDeviceName = resolvedName
        let normMAC = SavedChargerProfile.normalizeMAC(mac)
        if !normMAC.isEmpty {
            lastDeviceMAC = normMAC
            UserDefaults.standard.set(normMAC, forKey: "cuktech_last_device_mac")
        }
        UserDefaults.standard.set(lastDeviceUUIDString, forKey: "cuktech_last_device_uuid")
        UserDefaults.standard.set(lastDeviceName, forKey: "cuktech_last_device_name")

        if var bp = boundProfile {
            bp.bleUUID = id.uuidString
            if !normMAC.isEmpty { bp.mac = normMAC }
            bp.lastConnectedAt = Date()
            boundProfile = bp
            onProfileUpdated?(bp)
        } else if let p = profile, let idx = savedProfiles.firstIndex(where: { $0.id == p.id }) {
            savedProfiles[idx].bleUUID = id.uuidString
            if !normMAC.isEmpty { savedProfiles[idx].mac = normMAC }
            savedProfiles[idx].lastConnectedAt = Date()
            activeProfileID = p.id
            persistSavedProfiles()
        }
    }

    func forgetSavedDevice() {
        autoReconnectTask?.cancel()
        autoReconnectTask = nil
        autoConnectPendingScan = false
        lastDeviceUUIDString = ""
        lastDeviceMAC = ""
        lastDeviceName = ""
        UserDefaults.standard.removeObject(forKey: "cuktech_last_device_uuid")
        UserDefaults.standard.removeObject(forKey: "cuktech_last_device_mac")
        UserDefaults.standard.removeObject(forKey: "cuktech_last_device_name")
        addLog(.ble, "Đã xóa thông tin thiết bị đã lưu.")
    }

    // MARK: - History & Session Recording

    private func appendHistoryPoint() {
        let w = totalWatts
        if w > peakWatts { peakWatts = w }
        sampleCount += 1
        let sample = PowerSample(
            timestamp: Date(),
            totalWatts: w,
            primaryVoltageV: primaryVoltageV,
            totalCurrentA: totalCurrentA,
            c1Watts: ports[0].watts,
            c2Watts: ports[1].watts,
            c3Watts: ports[2].watts,
            aWatts: ports[3].watts
        )
        history.append(sample)
        if history.count > 1800 {
            history.removeFirst(history.count - 1800)
        }
        if isRecordingSession {
            recordedSamples.append(sample)
        }
    }

    func toggleRecordingSession() {
        if isRecordingSession {
            isRecordingSession = false
            addLog(.info, "Đã dừng ghi phiên đo (\(recordedSamples.count) mẫu đã lưu).")
        } else {
            recordedSamples.removeAll()
            resetSessionEnergy()
            isRecordingSession = true
            addLog(.info, "Bắt đầu ghi phiên đo công suất / dung lượng thực tế…")
        }
    }

    func exportCSV() {
        let dataset = !recordedSamples.isEmpty ? recordedSamples : history
        guard !dataset.isEmpty else {
            addLog(.warn, "Chưa có dữ liệu mẫu để xuất CSV.")
            return
        }

        let panel = NSSavePanel()
        panel.title = "Xuất dữ liệu đo CUKTECH 10 Ultra (CSV / Excel)"
        panel.allowedContentTypes = [.commaSeparatedText]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "CUKTECH-10-Ultra-\(stamp).csv"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var csv = "\u{FEFF}Timestamp,Total_W,Primary_V,Total_A,C1_W,C2_W,C3_W,A_W\n"
        for s in dataset {
            csv += String(
                format: "%@,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f\n",
                df.string(from: s.timestamp),
                s.totalWatts, s.primaryVoltageV, s.totalCurrentA,
                s.c1Watts, s.c2Watts, s.c3Watts, s.aWatts
            )
        }

        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            addLog(.info, "Đã xuất \(dataset.count) mẫu ra file \(url.lastPathComponent).")
        } catch {
            addLog(.warn, "Xuất CSV thất bại: \(error.localizedDescription)")
        }
    }

    // MARK: - High-Level Hardware Controls (Live BLE)

    func togglePort(_ portID: PortID) {
        guard let idx = ports.firstIndex(where: { $0.id == portID }) else { return }
        guard isBLEAuthenticated else {
            addLog(.warn, "Chưa kết nối củ sạc để bật/tắt \(portID.displayName).")
            return
        }
        let newState = !ports[idx].isEnabled
        ports[idx].isEnabled = newState
        addLog(.miot, "Cổng \(portID.displayName) → \(newState ? "BẬT" : "TẮT")")
        let mask = CuktechBitfieldCodec.encodePortMask(
            c1: ports[0].isEnabled,
            c2: ports[1].isEnabled,
            c3: ports[2].isEnabled,
            a: ports[3].isEnabled
        )
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidPortCtrl, mask)], verifyPIID: MiBLEConstants.piidPortCtrl)
    }

    func toggleAllPorts(enabled: Bool) {
        guard isBLEAuthenticated else {
            addLog(.warn, "Chưa kết nối củ sạc để điều khiển nguồn.")
            return
        }
        for idx in ports.indices { ports[idx].isEnabled = enabled }
        addLog(.miot, enabled ? "Bật toàn bộ 4 cổng sạc." : "Ngắt toàn bộ 4 cổng sạc.")
        let mask: UInt8 = enabled ? 0x0F : 0x00
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidPortCtrl, mask)], verifyPIID: MiBLEConstants.piidPortCtrl)
    }

    /// Re-negotiate port by toggling port bit off for 1.2s then back on
    func softResetPort(_ portID: PortID) {
        guard isBLEAuthenticated else { return }
        guard let idx = ports.firstIndex(where: { $0.id == portID }) else { return }
        ports[idx].isResetting = true
        addLog(.miot, "Khởi động lại cổng \(portID.displayName) để thương lượng lại PD/PPS…")

        Task {
            let offMask = CuktechBitfieldCodec.encodePortMask(
                c1: portID == .c1 ? false : ports[0].isEnabled,
                c2: portID == .c2 ? false : ports[1].isEnabled,
                c3: portID == .c3 ? false : ports[2].isEnabled,
                a:  portID == .usbA ? false : ports[3].isEnabled
            )
            _ = try? await setProperties([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidPortCtrl, offMask)])
            try? await Task.sleep(for: .seconds(1.2))
            let onMask = CuktechBitfieldCodec.encodePortMask(
                c1: portID == .c1 ? true : ports[0].isEnabled,
                c2: portID == .c2 ? true : ports[1].isEnabled,
                c3: portID == .c3 ? true : ports[2].isEnabled,
                a:  portID == .usbA ? true : ports[3].isEnabled
            )
            _ = try? await setProperties([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidPortCtrl, onMask)])
            if let i = self.ports.firstIndex(where: { $0.id == portID }) {
                self.ports[i].isResetting = false
                self.ports[i].isEnabled = true
            }
            self.addLog(.miot, "Cổng \(portID.displayName) đã bật lại và hoàn tất tái thương lượng.")
        }
    }

    func setSceneMode(_ scene: SceneMode) {
        guard isBLEAuthenticated else { return }
        settings.sceneMode = scene
        addLog(.miot, "Kịch bản (PIID 5) → \(l10n.sceneTitle(scene)) (\(scene.rawValue))")
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidSceneMode, scene.rawValue)], verifyPIID: MiBLEConstants.piidSceneMode)
    }

    func setPortDelayEnabled(_ portID: PortID, enabled: Bool) {
        guard let idx = ports.firstIndex(where: { $0.id == portID }) else { return }
        if enabled {
            let mins = ports[idx].timerMinutes > 0 ? ports[idx].timerMinutes : 60
            setPortTimer(portID, minutes: mins)
        } else {
            setPortTimer(portID, minutes: 0)
        }
    }

    func setPortTimer(_ portID: PortID, minutes: Int) {
        guard isBLEAuthenticated else { return }
        guard let idx = ports.firstIndex(where: { $0.id == portID }) else { return }
        let clamped = max(0, min(1440, minutes))
        ports[idx].timerMinutes = clamped
        ports[idx].delayEnabled = clamped > 0
        addLog(.miot, "Tắt nguồn trễ \(portID.displayName) → \(clamped == 0 ? "Tắt" : "\(clamped) phút")")
        let mask = CuktechBitfieldCodec.encodePortMask(
            c1: ports[0].delayEnabled,
            c2: ports[1].delayEnabled,
            c3: ports[2].delayEnabled,
            a: ports[3].delayEnabled
        )
        sendWriteAsync([
            .uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidDelayDownSetting, mask),
            .uint16(MiBLEConstants.siidCharger, portID.delayTimePIID, UInt16(clamped))
        ])
    }

    func setUSBAAlwaysOn(_ enabled: Bool) {
        guard isBLEAuthenticated else { return }
        settings.usbAAlwaysOn = enabled
        addLog(.miot, "Sạc nhỏ giọt USB-A (4h) → \(enabled ? "BẬT" : "TẮT") (PIID 15)")
        sendWriteAsync([.bool(MiBLEConstants.siidCharger, MiBLEConstants.piidUSBAAlwaysOn, enabled)], verifyPIID: MiBLEConstants.piidUSBAAlwaysOn)
    }

    func setScreenTimeout(_ timeout: ScreenTimeoutOption) {
        guard isBLEAuthenticated else { return }
        settings.screenTimeout = timeout
        addLog(.miot, "Thời gian sáng màn hình → \(l10n.screenTimeoutLabel(timeout)) (PIID 6=\(timeout.rawValue))")
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidScreenSaveTime, timeout.rawValue)], verifyPIID: MiBLEConstants.piidScreenSaveTime)
    }

    func setScreenLanguage(_ lang: ScreenLanguageOption) {
        guard isBLEAuthenticated else { return }
        settings.screenLanguage = lang
        addLog(.miot, "Ngôn ngữ màn hình TFT → \(lang.label) (PIID 13=\(lang.rawValue))")
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidScreenLanguage, lang.rawValue)], verifyPIID: MiBLEConstants.piidScreenLanguage)
    }

    func setScreenOffWhileIdle(_ enabled: Bool) {
        guard isBLEAuthenticated else { return }
        settings.screenOffWhileIdle = enabled
        addLog(.miot, "Tự động tắt màn hình → \(enabled ? "BẬT" : "TẮT") (PIID 19)")
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidScreenOffWhileIdle, enabled ? 1 : 0)], verifyPIID: MiBLEConstants.piidScreenOffWhileIdle)
    }

    func setScreenDirectionLock(_ locked: Bool) {
        guard isBLEAuthenticated else { return }
        settings.screenDirectionLock = locked
        addLog(.miot, "Khóa xoay màn hình (PIID 20) → \(locked ? "KHÓA (1)" : "TỰ XOAY (0)")")
        sendWriteAsync([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidScreenDirectionLock, locked ? 1 : 0)], verifyPIID: MiBLEConstants.piidScreenDirectionLock)
    }

    func setProtocolSwitches(_ switches: ExtendedProtocolSwitches) {
        guard isBLEAuthenticated else { return }
        var sanitized = switches
        if !sanitized.c1PD { sanitized.c1PPS = false }
        if !sanitized.c2PD { sanitized.c2PPS = false }
        settings.protocolSwitches = sanitized

        let encoded = CuktechBitfieldCodec.encodeProtocolCtlExtend(sanitized)
        addLog(.miot, "Ghi chuẩn sạc xả (PIID 21 = 0x\(String(format: "%08X", encoded)))")
        sendWriteAsync(
            [.uint32(MiBLEConstants.siidCharger, MiBLEConstants.piidProtocolCtlExtend, encoded)],
            verifyPIID: MiBLEConstants.piidProtocolCtlExtend
        )
    }

    func factoryResetSettings() {
        guard isBLEAuthenticated else { return }
        addLog(.miot, "Gửi lệnh khôi phục cài đặt mặc định (Action 2.1)…")
        Task {
            do {
                _ = try await sendAction(siid: MiBLEConstants.siidCharger, aiid: MiBLEConstants.aiidResetSetting)
                addLog(.miot, "Đã khôi phục cài đặt gốc thành công. Đang đồng bộ lại…")
                try await refreshAllFromHardware()
            } catch {
                addLog(.warn, "Lỗi khôi phục cài đặt: \(error.localizedDescription)")
            }
        }
    }

    func resetSessionEnergy() {
        for idx in ports.indices {
            ports[idx].energyWh = 0
            ports[idx].energyMah = 0
        }
        peakWatts = totalWatts
        sampleCount = 0
        addLog(.info, "Đã đặt lại bộ đếm phiên đo (0.00 Wh · 0.0 mAh).")
    }

    func manualRefreshHardware() {
        guard isBLEAuthenticated else { return }
        Task {
            do {
                try await refreshAllFromHardware()
                addLog(.miot, "Đã đồng bộ dữ liệu trực tiếp từ củ sạc.")
            } catch {
                addLog(.warn, "Lỗi làm mới telemetry: \(error.localizedDescription)")
            }
        }
    }

    private func sendWriteAsync(_ reqs: [PropertyWriteReq], verifyPIID: UInt16? = nil) {
        pollHoldUntil = Date().addingTimeInterval(2.5)
        Task {
            do {
                let rsp = try await setProperties(reqs)
                let summary = rsp.properties.map { "(\($0.siid).\($0.piid):code=\($0.code))" }.joined(separator: " ")
                if !summary.isEmpty {
                    addLog(.miot, "ACK ghi thuộc tính: \(summary)")
                }
                if let piid = verifyPIID {
                    try? await Task.sleep(for: .milliseconds(350))
                    try? await getProperties([PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: piid)])
                }
            } catch {
                addLog(.warn, "Gửi lệnh MIoT thất bại: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - CoreBluetooth Scanning & Connection

    private func ensureCentralManager() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: .main)
        }
    }

    func startScanning() {
        ensureCentralManager()
        guard let central = centralManager else { return }
        guard central.state == .poweredOn else {
            connectionState = .error("Bluetooth chưa bật hoặc chưa cấp quyền")
            addLog(.warn, "CoreBluetooth chưa sẵn sàng (state=\(central.state.rawValue)).")
            return
        }
        discoveredDevices.removeAll()
        peripheralsByID.removeAll()
        isScanning = true
        connectionState = .scanning

        // Include OS-already-connected 0xFE95 peripherals (works even when not actively advertising!)
        let connected = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: MiBLEConstants.miBLEServiceUUID)])
        for p in connected {
            peripheralsByID[p.identifier] = p
            let rawName = (p.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName.isEmpty ? "CUKTECH 10 Ultra [OS đã kết nối]" : rawName
            discoveredDevices.append(DiscoveredBLEDevice(
                id: p.identifier,
                name: name,
                rssi: -45,
                isCuktechCandidate: true,
                productIDHex: "0x660E",
                advertisedMAC: nil,
                lastSeen: Date()
            ))
        }

        central.scanForPeripherals(withServices: nil, options: [
            CBCentralManagerScanOptionAllowDuplicatesKey: false
        ])
        scanTimeoutTask?.cancel()
        scanTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, self.isScanning else { return }
            self.stopScanning()
            self.addLog(.ble, "Đã tự động dừng quét BLE sau 15 giây để tiết kiệm CPU/pin.")
        }
        addLog(.ble, "Bắt đầu quét BLE tìm gói quảng bá Xiaomi 0xFE95 / Product ID 0x660E…")
    }

    func stopScanning() {
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        centralManager?.stopScan()
        isScanning = false
        if case .scanning = connectionState {
            connectionState = .idle
        }
    }

    func attemptAutoReconnect(targetProfile: SavedChargerProfile? = nil) {
        let target = targetProfile ?? activeProfile
        let targetUUIDStr = target?.bleUUID.isEmpty == false ? target!.bleUUID : lastDeviceUUIDString
        let targetMAC = target?.normalizedMAC.isEmpty == false ? target!.normalizedMAC : SavedChargerProfile.normalizeMAC(lastDeviceMAC)
        let targetName = target?.name.isEmpty == false ? target!.name : (lastDeviceName.isEmpty ? "CUKTECH 10 Ultra" : lastDeviceName)
        let hasValidToken = (target?.isTokenValid == true) || isTokenValid

        guard (targetProfile != nil || autoConnectEnabled), hasValidToken else { return }
        guard !targetUUIDStr.isEmpty || !targetMAC.isEmpty else {
            if targetProfile != nil {
                autoConnectPendingScan = true
                connectingProfileID = target?.id
                addLog(.ble, "Chưa có MAC/UUID cho \"\(targetName)\" — đang quét BLE tìm củ sạc…")
                startScanning()
            }
            return
        }
        guard !isBLEAuthenticated else { return }
        ensureCentralManager()
        guard let central = centralManager, central.state == .poweredOn else {
            return
        }

        connectingProfileID = target?.id

        // 1. Try direct CoreBluetooth retrieval by saved UUID (fastest, no scan needed)
        if let savedUUID = UUID(uuidString: targetUUIDStr),
           let known = central.retrievePeripherals(withIdentifiers: [savedUUID]).first {
            peripheralsByID[known.identifier] = known
            let dev = DiscoveredBLEDevice(
                id: known.identifier,
                name: targetName,
                rssi: -50,
                isCuktechCandidate: true,
                productIDHex: "0x660E",
                advertisedMAC: targetMAC.isEmpty ? nil : targetMAC,
                lastSeen: Date()
            )
            if !discoveredDevices.contains(where: { $0.id == dev.id }) {
                discoveredDevices.insert(dev, at: 0)
            }
            addLog(.ble, "Đang kết nối tới \"\(targetName)\"\(targetMAC.isEmpty ? "" : " [\(targetMAC)]")…")
            connectToDevice(dev, profileOverride: target)
            return
        }

        // 2. Try OS-level already-connected 0xFE95 peripheral ONLY if it matches our saved UUID (or no MAC/UUID filter)
        let osList = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: MiBLEConstants.miBLEServiceUUID)])
        if let osConnected = osList.first(where: { p in
            if !targetUUIDStr.isEmpty { return p.identifier.uuidString == targetUUIDStr }
            return targetMAC.isEmpty
        }) {
            peripheralsByID[osConnected.identifier] = osConnected
            let dev = DiscoveredBLEDevice(
                id: osConnected.identifier,
                name: targetName,
                rssi: -45,
                isCuktechCandidate: true,
                productIDHex: "0x660E",
                advertisedMAC: targetMAC.isEmpty ? nil : targetMAC,
                lastSeen: Date()
            )
            if !discoveredDevices.contains(where: { $0.id == dev.id }) {
                discoveredDevices.insert(dev, at: 0)
            }
            addLog(.ble, "Tìm thấy thiết bị đang kết nối ở mức hệ điều hành — tự động kết nối lại…")
            connectToDevice(dev, profileOverride: target)
            return
        }

        // 3. Fallback: scan and auto-connect as soon as saved MAC / UUID is spotted
        autoConnectPendingScan = true
        addLog(.ble, "Đang quét tìm \"\(targetName)\" (\(targetMAC.isEmpty ? "0x660E" : targetMAC))…")
        startScanning()
    }

    func connectToDevice(_ device: DiscoveredBLEDevice, profileOverride: SavedChargerProfile? = nil) {
        guard let peripheral = peripheralsByID[device.id] else {
            addLog(.warn, "Không tìm thấy peripheral \(device.name).")
            return
        }
        let matchedProfile = profileOverride ?? matchingProfile(for: device)
        if let mp = matchedProfile {
            activeProfileID = mp.id
            connectingProfileID = mp.id
        } else {
            connectingProfileID = nil
        }

        lastConnectTargetDevice = device
        lastConnectTargetProfile = matchedProfile
        userInitiatedDisconnect = false
        autoConnectPendingScan = false
        autoReconnectTask?.cancel()
        connectTimeoutTask?.cancel()
        stopScanning()
        bleTask?.cancel()
        blePollTimer?.invalidate()
        selectedDeviceID = device.id
        connectedRSSI = device.rssi
        connectedMAC = device.advertisedMAC ?? matchedProfile?.normalizedMAC ?? lastDeviceMAC
        activePeripheral = peripheral
        charsByUUID.removeAll()
        peripheral.delegate = self
        let displayLabel = matchedProfile?.name ?? device.name
        connectionState = .connecting(displayLabel)
        addLog(.ble, "Đang kết nối GATT tới \(displayLabel) [\(connectedMAC.isEmpty ? String(device.id.uuidString.prefix(8)) : connectedMAC)]…")

        // Guard against CoreBluetooth hanging indefinitely on cached/stale UUIDs
        connectTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(7))
            guard let self, !Task.isCancelled else { return }
            if case .connecting = self.connectionState {
                self.addLog(.warn, "Kết nối GATT quá 7 giây không phản hồi — hủy kết nối cũ và quét lại BLE…")
                if let p = self.activePeripheral {
                    self.centralManager?.cancelPeripheralConnection(p)
                }
                self.activePeripheral = nil
                self.autoConnectPendingScan = true
                self.startScanning()
            }
        }

        // If peripheral is ALREADY connected in CoreBluetooth, skip straight to service discovery!
        if peripheral.state == .connected {
            connectTimeoutTask?.cancel()
            addLog(.ble, "Peripheral đã kết nối sẵn — khám phá lại dịch vụ 0xFE95…")
            peripheral.discoverServices([CBUUID(string: MiBLEConstants.miBLEServiceUUID)])
        } else {
            centralManager?.connect(peripheral, options: nil)
        }
    }

    func disconnectBLE(userInitiated: Bool = true) {
        if userInitiated {
            userInitiatedDisconnect = true
            autoConnectPendingScan = false
            autoReconnectTask?.cancel()
            autoReconnectTask = nil
            authRetryCount = 0
        }
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        bleTask?.cancel()
        bleTask = nil
        blePollTimer?.invalidate()
        blePollTimer = nil
        authChannel?.reset()
        specCmdChannel?.reset()
        specNotifyChannel?.reset()
        authCtrlTimeoutTask?.cancel()
        authCtrlTimeoutTask = nil
        if let w = authCtrlWaiter {
            authCtrlWaiter = nil
            w.resume(throwing: CancellationError())
        }
        let nWaiters = notifyWaiters
        notifyWaiters.removeAll()
        for (_, entry) in nWaiters {
            entry.timeout.cancel()
            entry.cont.resume(throwing: CancellationError())
        }
        let pending = pendingSpecRequests
        pendingSpecRequests.removeAll()
        for (_, entry) in pending {
            entry.timeout.cancel()
            entry.cont.resume(throwing: CancellationError())
        }
        isSpecBusy = false
        let lockWaiters = specLockWaiters
        specLockWaiters.removeAll()
        for w in lockWaiters { w.resume() }

        if let peripheral = activePeripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        charsByUUID.removeAll()
        miBLESession = nil
        connectionState = .idle
    }

    private func enableNotify(peripheral: CBPeripheral, characteristic: CBCharacteristic, timeoutSeconds: Double = 4.0) async throws {
        let key = MiBLEConstants.normalizeUUID(characteristic.uuid.uuidString)
        if characteristic.isNotifying {
            return
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if let prev = self.notifyWaiters.removeValue(forKey: key) {
                    prev.timeout.cancel()
                    prev.cont.resume(throwing: CancellationError())
                }
                let timeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self, let entry = self.notifyWaiters.removeValue(forKey: key) else { return }
                    entry.cont.resume(throwing: NSError(
                        domain: "CoreBluetooth",
                        code: -1003,
                        userInfo: [NSLocalizedDescriptionKey: "Bật Notify cho \(key) quá thời gian (\(Int(timeoutSeconds))s)."]
                    ))
                }
                self.notifyWaiters[key] = (cont, timeout)
                peripheral.setNotifyValue(true, for: characteristic)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let entry = self.notifyWaiters.removeValue(forKey: key) else { return }
                entry.timeout.cancel()
                entry.cont.resume(throwing: CancellationError())
            }
        }
    }

    // MARK: - GATT Write Helper (Auto-aligns with CoreBluetooth characteristic properties)

    private func writeGATT(uuid: String, data: Data) {
        let key = MiBLEConstants.normalizeUUID(uuid)
        guard let peripheral = activePeripheral,
              let ch = charsByUUID[key] else { return }
        let writeType: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        peripheral.writeValue(data, for: ch, type: writeType)
    }

    // MARK: - Complete Real MiBLE Standard Auth + MIoT-BLE Spec v2 Handshake

    private func beginMiBLEHandshake(deviceName: String) {
        guard let peripheral = activePeripheral,
              let resolved = resolveTokenForCurrentConnection(peripheralID: peripheral.identifier, mac: connectedMAC) else {
            connectionState = .error("Thiếu BLE Token 12 bytes")
            addLog(.warn, "Đã kết nối GATT nhưng chưa có BLE Token hợp lệ cho thiết bị này. Hãy thêm Token hoặc quét QR Mi Home!")
            return
        }
        let tokenData = resolved.tokenData
        let usedProfile = resolved.profile
        let displayTitle = usedProfile?.name ?? deviceName
        if let up = usedProfile {
            addLog(.crypto, "Dùng hồ sơ \"\(up.name)\"\(up.accountLabel.isEmpty ? "" : " (\(up.accountLabel))") · Token \(up.maskedToken)")
        }

        guard let chAuthCtrl = charsByUUID[MiBLEConstants.charAuthCtrlUUID],
              let chAuthData = charsByUUID[MiBLEConstants.charAuthDataUUID],
              let chSpecCmd  = charsByUUID[MiBLEConstants.charSpecCmdUUID],
              let chSpecNtf  = charsByUUID[MiBLEConstants.charSpecNotifyUUID] else {
            connectionState = .error("Thiếu GATT characteristics 0xFE95")
            addLog(.warn, "Thiết bị không có đủ characteristics 0010/0019/001A/001B.")
            return
        }

        // Build parcel channels
        authChannel = MiBLEParcelChannel(
            name: "0019",
            writeFn: { [weak self] data in self?.writeGATT(uuid: MiBLEConstants.charAuthDataUUID, data: data) }
        )
        specCmdChannel = MiBLEParcelChannel(
            name: "001A",
            writeFn: { [weak self] data in self?.writeGATT(uuid: MiBLEConstants.charSpecCmdUUID, data: data) },
            onParcel: { [weak self] parcel in self?.handleSpecParcel(parcel) }
        )
        specNotifyChannel = MiBLEParcelChannel(
            name: "001B",
            writeFn: { [weak self] data in self?.writeGATT(uuid: MiBLEConstants.charSpecNotifyUUID, data: data) },
            onParcel: { [weak self] parcel in self?.handleSpecParcel(parcel) }
        )

        bleTask?.cancel()
        bleTask = Task {
            do {
                self.connectionState = .authenticating(deviceName)

                // Step 1: Subscribe 0019 & 0010 notifications AND WAIT FOR REAL CCCD CONFIRMATION!
                self.addLog(.ble, "Đang bật Notify cho 0019 & 0010…")
                try await self.enableNotify(peripheral: peripheral, characteristic: chAuthData)
                try await self.enableNotify(peripheral: peripheral, characteristic: chAuthCtrl)
                try await Task.sleep(for: .milliseconds(120))

                // Step 2: Standard Auth login start (24 00 00 00 -> 0010)
                self.addLog(.crypto, "Bước 1/4: Gửi Login Start (24000000) tới 0010 và gửi AppRand (0x0B) qua 0019…")
                self.writeGATT(uuid: MiBLEConstants.charAuthCtrlUUID, data: MiBLEConstants.authCmdLoginStart)
                try await Task.sleep(for: .milliseconds(120))

                let appRand = MiBLESession.generateAppRand()
                try await self.authChannel!.send(dataType: MiBLEConstants.parcelTypeAppRand, payload: appRand, ackTimeout: 5.0)

                // Step 3: Receive dev_rand (0x0D) and dev_confirm (0x0C) in either order
                var devRand: Data?
                var devConfirm: Data?
                while devRand == nil || devConfirm == nil {
                    let parcel = try await self.authChannel!.receive(timeoutSeconds: 8.0)
                    if parcel.dataType == MiBLEConstants.parcelTypeDevRand {
                        devRand = parcel.payload
                    } else if parcel.dataType == MiBLEConstants.parcelTypeDevConfirm {
                        devConfirm = parcel.payload
                    }
                }

                // Step 4: HKDF-SHA256 + Verify dev_confirm HMAC
                self.addLog(.crypto, "Bước 2/4: Nhận DevRand & DevConfirm — dẫn xuất khóa HKDF-SHA256 và xác minh HMAC…")
                let session = MiBLESession()
                let keys = session.deriveKeys(token: tokenData, appRand: appRand, devRand: devRand!)
                guard MiBLESession.verifyDevConfirm(devKey: keys.devKey, devRand: devRand!, appRand: appRand, devConfirm: devConfirm!) else {
                    throw NSError(domain: "MiBLEAuth", code: 10, userInfo: [NSLocalizedDescriptionKey: "Sai BLE Token! HMAC DevConfirm không khớp với củ sạc này."])
                }

                // Step 5: Send app_confirm (0x0A) & wait for 21xxxxxx on 0010
                self.addLog(.crypto, "Bước 3/4: HMAC hợp lệ! Gửi AppConfirm (0x0A) và chờ phản hồi 0x21 từ 0010…")
                let appConfirm = MiBLESession.computeAppConfirm(appKey: keys.appKey, appRand: appRand, devRand: devRand!)
                try await self.authChannel!.send(dataType: MiBLEConstants.parcelTypeAppConfirm, payload: appConfirm, ackTimeout: 5.0)

                let authRsp = try await self.waitForAuthCtrlResult(timeoutSeconds: 6.0)
                guard let first = authRsp.first, first == MiBLEConstants.authRspLoginOKPrefix else {
                    throw NSError(domain: "MiBLEAuth", code: 11, userInfo: [NSLocalizedDescriptionKey: "Thiết bị từ chối đăng nhập trên 0010: \(authRsp.hexString)"])
                }

                self.miBLESession = session
                self.authRetryCount = 0
                self.addLog(.crypto, "Bước 4/4: StandardAuth thành công! Bật kênh mã hóa AES-128-CCM (001A/001B)…")

                // Step 6: Subscribe 001A & 001B with confirmed CCCD
                try await self.enableNotify(peripheral: peripheral, characteristic: chSpecCmd)
                try await self.enableNotify(peripheral: peripheral, characteristic: chSpecNtf)
                if let chFW = self.charsByUUID[MiBLEConstants.charFirmwareUUID] {
                    peripheral.readValue(for: chFW)
                }
                try await Task.sleep(for: .milliseconds(120))

                // Step 7: MIoT-BLE Spec protocol_exchange (0xF0)
                let exTID = self.allocateTID()
                let exFrame = MIoTSpecCodec.encodeProtocolExchange(tid: exTID, version: 2)
                if let rsp = try? await self.sendSpecRequest(exFrame, tid: exTID) {
                    if rsp.version >= 2 { self.specVersion = rsp.version }
                }
                self.addLog(.miot, "Đã thiết lập MIoT-BLE Spec v\(self.specVersion). Đang đọc dữ liệu thật từ củ sạc…")

                self.connectionState = .connected(displayTitle)
                if let pID = self.activePeripheral?.identifier {
                    self.saveLastConnectedDevice(id: pID, name: displayTitle, mac: self.connectedMAC, profile: usedProfile)
                }
                self.connectingProfileID = nil
                self.history.removeAll()
                self.uptimeSeconds = 0
                self.peakWatts = 0
                self.sampleCount = 0
                for idx in self.ports.indices {
                    self.ports[idx].energyWh = 0
                    self.ports[idx].energyMah = 0
                }

                // Step 8: Enter foreground (2.14 = 2) to enable live unsolicited telemetry pushes!
                _ = try? await self.setProperties([.uint8(MiBLEConstants.siidCharger, MiBLEConstants.piidEnter, 2)])
                try await self.refreshAllFromHardware()
                self.startHardwarePolling()

            } catch is CancellationError {
                return
            } catch {
                let nsErr = error as NSError
                self.addLog(.warn, "Lỗi xác thực / kết nối: \(error.localizedDescription)")

                // Always tear down stale half-authenticated GATT link so charger resets its MiBLE state machine
                if let p = self.activePeripheral {
                    self.centralManager?.cancelPeripheralConnection(p)
                }
                self.activePeripheral = nil
                self.miBLESession = nil

                // If NOT a wrong-token HMAC mismatch, automatically retry cleanly up to 2 times!
                let isWrongToken = (nsErr.domain == "MiBLEAuth" && nsErr.code == 10)
                if !isWrongToken && !self.userInitiatedDisconnect && self.authRetryCount < 2,
                   let targetDev = self.lastConnectTargetDevice {
                    self.authRetryCount += 1
                    let attempt = self.authRetryCount
                    self.connectionState = .authenticating("\(displayTitle) (thử lại \(attempt)/2)")
                    self.addLog(.ble, "Reset phiên BLE cũ — tự động thử kết nối lại lần \(attempt)/2 sau 1 giây…")
                    self.autoReconnectTask?.cancel()
                    self.autoReconnectTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(1.0))
                        guard let self, !Task.isCancelled, !self.userInitiatedDisconnect else { return }
                        self.connectToDevice(targetDev, profileOverride: self.lastConnectTargetProfile)
                    }
                } else {
                    self.connectionState = .error(error.localizedDescription)
                }
            }
        }
    }

    private func waitForAuthCtrlResult(timeoutSeconds: Double) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                if let prev = self.authCtrlWaiter {
                    self.authCtrlWaiter = nil
                    self.authCtrlTimeoutTask?.cancel()
                    prev.resume(throwing: CancellationError())
                }
                self.authCtrlWaiter = cont
                self.authCtrlTimeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self, let pending = self.authCtrlWaiter else { return }
                    self.authCtrlWaiter = nil
                    self.authCtrlTimeoutTask = nil
                    pending.resume(throwing: NSError(
                        domain: "MiBLEAuth",
                        code: -1004,
                        userInfo: [NSLocalizedDescriptionKey: "Hết thời gian chờ phản hồi xác thực trên 0010 (\(Int(timeoutSeconds))s)."]
                    ))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let pending = self.authCtrlWaiter else { return }
                self.authCtrlWaiter = nil
                self.authCtrlTimeoutTask?.cancel()
                self.authCtrlTimeoutTask = nil
                pending.resume(throwing: CancellationError())
            }
        }
    }

    // MARK: - MIoT-BLE Spec Request / Response & Hardware Telemetry (Serialized Lock)

    private func acquireSpecLock() async {
        if !isSpecBusy {
            isSpecBusy = true
            return
        }
        await withCheckedContinuation { cont in
            specLockWaiters.append(cont)
        }
    }

    private func releaseSpecLock() {
        if !specLockWaiters.isEmpty {
            let next = specLockWaiters.removeFirst()
            next.resume()
        } else {
            isSpecBusy = false
        }
    }

    private func allocateTID() -> UInt16 {
        let tid = nextTID
        nextTID = (nextTID % 0xFFFE) + 1
        return tid
    }

    private func sendSpecRequest(_ frameBytes: Data, tid: UInt16) async throws -> DecodedSpecFrame {
        await acquireSpecLock()
        defer { releaseSpecLock() }

        guard let session = miBLESession, let cmdChan = specCmdChannel else {
            throw NSError(domain: "MIoT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Chưa kết nối phiên mã hóa."])
        }
        let encrypted = try session.encryptToDevice(frameBytes)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let timeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(8))
                    guard let self, let entry = self.pendingSpecRequests.removeValue(forKey: tid) else { return }
                    entry.cont.resume(throwing: NSError(
                        domain: "MIoT",
                        code: -1005,
                        userInfo: [NSLocalizedDescriptionKey: "Hết thời gian chờ phản hồi MIoT (tid=\(tid))."]
                    ))
                }
                self.pendingSpecRequests[tid] = (cont, timeout)
                Task { @MainActor [weak self] in
                    do {
                        try await cmdChan.send(dataType: MiBLEConstants.parcelTypeSpec, payload: encrypted, ackTimeout: 5.0)
                    } catch {
                        if let entry = self?.pendingSpecRequests.removeValue(forKey: tid) {
                            entry.timeout.cancel()
                            entry.cont.resume(throwing: error)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let entry = self.pendingSpecRequests.removeValue(forKey: tid) else { return }
                entry.timeout.cancel()
                entry.cont.resume(throwing: CancellationError())
            }
        }
    }

    private func handleSpecParcel(_ parcel: ReceivedParcel) {
        guard let session = miBLESession else { return }
        do {
            let plain = try session.decryptFromDevice(parcel.payload)
            guard let frame = MIoTSpecCodec.decodeFrame(plain) else { return }

            if frame.opcode == .propertiesChanged {
                applyHardwarePropertiesBatch(frame.properties)
                appendHistoryPoint()
                return
            }

            if let entry = pendingSpecRequests.removeValue(forKey: frame.tid) {
                entry.timeout.cancel()
                entry.cont.resume(returning: frame)
            } else if frame.opcode == .protocolExchange, let firstKey = pendingSpecRequests.keys.first,
                      let entry = pendingSpecRequests.removeValue(forKey: firstKey) {
                entry.timeout.cancel()
                entry.cont.resume(returning: frame)
            }
        } catch {
            addLog(.warn, "Giải mã gói MIoT AES-CCM thất bại: \(error.localizedDescription)")
        }
    }

    private func getProperties(_ reqs: [PropertyReadReq]) async throws {
        // Batch max 6 properties per BLE request, apply all decoded values in ONE SwiftUI update!
        var collected: [DecodedPropertyValue] = []
        for start in stride(from: 0, to: reqs.count, by: 6) {
            let chunk = Array(reqs[start..<min(start + 6, reqs.count)])
            let tid = allocateTID()
            let frame = MIoTSpecCodec.encodeGetProperties(tid: tid, reqs: chunk, version: specVersion)
            let rsp = try await sendSpecRequest(frame, tid: tid)
            collected.append(contentsOf: rsp.properties)
        }
        if !collected.isEmpty {
            applyHardwarePropertiesBatch(collected)
        }
    }

    private func setProperties(_ reqs: [PropertyWriteReq]) async throws -> DecodedSpecFrame {
        let tid = allocateTID()
        let frame = MIoTSpecCodec.encodeSetProperties(tid: tid, reqs: reqs, version: specVersion)
        return try await sendSpecRequest(frame, tid: tid)
    }

    private func sendAction(siid: UInt8, aiid: UInt8) async throws -> DecodedSpecFrame {
        let tid = allocateTID()
        let frame = MIoTSpecCodec.encodeAction(tid: tid, siid: siid, aiid: aiid, version: specVersion)
        return try await sendSpecRequest(frame, tid: tid)
    }

    private func refreshAllFromHardware() async throws {
        // Device info
        try await getProperties([
            PropertyReadReq(siid: MiBLEConstants.siidDeviceInfo, piid: MiBLEConstants.piidManufacturer),
            PropertyReadReq(siid: MiBLEConstants.siidDeviceInfo, piid: MiBLEConstants.piidModel),
            PropertyReadReq(siid: MiBLEConstants.siidDeviceInfo, piid: MiBLEConstants.piidSerialNumber),
            PropertyReadReq(siid: MiBLEConstants.siidDeviceInfo, piid: MiBLEConstants.piidFirmwareRevision)
        ])
        // Live 4-port telemetry + negotiated protocols
        try await getProperties([
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC1),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC2),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC3),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoA),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidC1C2Protocol),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidC3AProtocol)
        ])
        // Settings
        try await getProperties([
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidSceneMode),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidScreenSaveTime),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidDelayDownSetting),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidDelayTimeC1),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidDelayTimeC2),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidDelayTimeC3),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidDelayTimeA),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidScreenLanguage),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidUSBAAlwaysOn),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortCtrl),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidScreenOffWhileIdle),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidScreenDirectionLock),
            PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidProtocolCtlExtend)
        ])
        appendHistoryPoint()
    }

    private func startHardwarePolling() {
        blePollTimer?.invalidate()
        blePollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isBLEAuthenticated else { return }
                self.uptimeSeconds += 2
                // Integrate Wh & mAh in a single batched ports assignment
                var updatedPorts = self.ports
                var changedEnergy = false
                for i in updatedPorts.indices where updatedPorts[i].watts > 0.01 {
                    updatedPorts[i].energyWh += updatedPorts[i].watts * (2.5 / 3600.0)
                    updatedPorts[i].energyMah += (updatedPorts[i].current * 1000.0) * (2.5 / 3600.0)
                    changedEnergy = true
                }
                if changedEnergy { self.ports = updatedPorts }

                guard Date() >= self.pollHoldUntil, !self.isSpecBusy else { return }
                try? await self.getProperties([
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC1),
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC2),
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoC3),
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidPortInfoA),
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidC1C2Protocol),
                    PropertyReadReq(siid: MiBLEConstants.siidCharger, piid: MiBLEConstants.piidC3AProtocol)
                ])
                self.appendHistoryPoint()
            }
        }
    }

    /// Apply a batch of MIoT properties onto local copies first so SwiftUI re-renders ONCE instead of 8-10 times!
    private func applyHardwarePropertiesBatch(_ props: [DecodedPropertyValue]) {
        var newPorts = ports
        var newSettings = settings
        var portsDirty = false
        var settingsDirty = false

        for prop in props {
            guard prop.code == 0, let val = prop.value else { continue }

            if prop.siid == MiBLEConstants.siidDeviceInfo {
                switch prop.piid {
                case MiBLEConstants.piidManufacturer:
                    if let s = val.asString, s != newSettings.manufacturer { newSettings.manufacturer = s; settingsDirty = true }
                case MiBLEConstants.piidModel:
                    if let s = val.asString, s != newSettings.hardwareModel { newSettings.hardwareModel = s; settingsDirty = true }
                case MiBLEConstants.piidSerialNumber:
                    if let s = val.asString, s != newSettings.serialNumber { newSettings.serialNumber = s; settingsDirty = true }
                case MiBLEConstants.piidFirmwareRevision:
                    if let s = val.asString, s != newSettings.firmwareVersion { newSettings.firmwareVersion = s; settingsDirty = true }
                default: break
                }
                continue
            }

            guard prop.siid == MiBLEConstants.siidCharger else { continue }

            switch prop.piid {
            case MiBLEConstants.piidPortInfoC1...MiBLEConstants.piidPortInfoA:
                let idx = Int(prop.piid - 1)
                guard idx < newPorts.count, let raw = val.asUInt64 else { continue }
                let d = CuktechBitfieldCodec.decodePortInfo(UInt32(truncatingIfNeeded: raw), port: newPorts[idx].id)
                newPorts[idx].voltage = d.v
                newPorts[idx].current = d.a
                newPorts[idx].watts = d.w
                newPorts[idx].isPluggedIn = (d.status == 1 || d.status == 0x11 || d.w > 0)
                newPorts[idx].sharedC3A = d.sharedC3A
                newPorts[idx].deviceLabel = newPorts[idx].isPluggedIn ? "Đang sạc (\(String(format: "%.1fV · %.1fA", d.v, d.a)))" : "Không có thiết bị"
                if !newPorts[idx].isPluggedIn { newPorts[idx].activeProtocol = .idle }
                portsDirty = true

            case MiBLEConstants.piidC1C2Protocol:
                if let raw = val.asUInt64 {
                    let (c1, c2) = CuktechBitfieldCodec.decodeDualProtocol(UInt32(truncatingIfNeeded: raw))
                    newPorts[0].activeProtocol = c1.0
                    newPorts[0].negotiatedMaxWatts = c1.1
                    newPorts[1].activeProtocol = c2.0
                    newPorts[1].negotiatedMaxWatts = c2.1
                    portsDirty = true
                }

            case MiBLEConstants.piidC3AProtocol:
                if let raw = val.asUInt64 {
                    let (c3, a) = CuktechBitfieldCodec.decodeDualProtocol(UInt32(truncatingIfNeeded: raw))
                    newPorts[2].activeProtocol = c3.0
                    newPorts[2].negotiatedMaxWatts = c3.1
                    newPorts[3].activeProtocol = a.0
                    newPorts[3].negotiatedMaxWatts = a.1
                    portsDirty = true
                }

            case MiBLEConstants.piidSceneMode:
                if let raw = val.asUInt64, let m = SceneMode(rawValue: UInt8(truncatingIfNeeded: raw)) {
                    newSettings.sceneMode = m; settingsDirty = true
                }

            case MiBLEConstants.piidScreenSaveTime:
                if let raw = val.asUInt64, let t = ScreenTimeoutOption(rawValue: UInt8(truncatingIfNeeded: raw)) {
                    newSettings.screenTimeout = t; settingsDirty = true
                }

            case MiBLEConstants.piidScreenLanguage:
                if let raw = val.asUInt64, let l = ScreenLanguageOption(rawValue: UInt8(truncatingIfNeeded: raw)) {
                    newSettings.screenLanguage = l; settingsDirty = true
                }

            case MiBLEConstants.piidUSBAAlwaysOn:
                if let b = val.asBool { newSettings.usbAAlwaysOn = b; settingsDirty = true }

            case MiBLEConstants.piidPortCtrl:
                if let raw = val.asUInt64 {
                    let m = UInt8(truncatingIfNeeded: raw)
                    newPorts[0].isEnabled = (m & 0x01) != 0
                    newPorts[1].isEnabled = (m & 0x02) != 0
                    newPorts[2].isEnabled = (m & 0x04) != 0
                    newPorts[3].isEnabled = (m & 0x08) != 0
                    portsDirty = true
                }

            case MiBLEConstants.piidDelayDownSetting:
                if let raw = val.asUInt64 {
                    let m = UInt8(truncatingIfNeeded: raw)
                    newPorts[0].delayEnabled = (m & 0x01) != 0
                    newPorts[1].delayEnabled = (m & 0x02) != 0
                    newPorts[2].delayEnabled = (m & 0x04) != 0
                    newPorts[3].delayEnabled = (m & 0x08) != 0
                    portsDirty = true
                }

            case MiBLEConstants.piidDelayTimeC1...MiBLEConstants.piidDelayTimeA:
                let idx = Int(prop.piid - MiBLEConstants.piidDelayTimeC1)
                if idx < newPorts.count, let raw = val.asUInt64 {
                    newPorts[idx].timerMinutes = Int(raw); portsDirty = true
                }

            case MiBLEConstants.piidScreenOffWhileIdle:
                if let b = val.asBool { newSettings.screenOffWhileIdle = b; settingsDirty = true }

            case MiBLEConstants.piidScreenDirectionLock:
                if let b = val.asBool { newSettings.screenDirectionLock = b; settingsDirty = true }

            case MiBLEConstants.piidProtocolCtlExtend:
                if let raw = val.asUInt64 {
                    let decoded = CuktechBitfieldCodec.decodeProtocolCtlExtend(UInt32(truncatingIfNeeded: raw))
                    newSettings.protocolSwitches = decoded
                    settingsDirty = true
                    addLog(.miot, "Đồng bộ PIID 21 = 0x\(String(format: "%08X", UInt32(truncatingIfNeeded: raw)))")
                }

            default:
                break
            }
        }

        if portsDirty && newPorts != ports { ports = newPorts }
        if settingsDirty && newSettings != settings { settings = newSettings }
    }
}

// MARK: - CBCentralManagerDelegate

extension CuktechManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            self.bluetoothAuthorization = central.state
            switch central.state {
            case .poweredOn:
                self.addLog(.ble, "CoreBluetooth đã sẵn sàng (Powered On).")
                if self.autoConnectEnabled && self.isTokenValid && self.hasSavedDevice && !self.isBLEAuthenticated && !self.userInitiatedDisconnect {
                    self.attemptAutoReconnect()
                }
            case .poweredOff:
                self.addLog(.warn, "Bluetooth trên Mac đang tắt.")
            case .unauthorized:
                self.addLog(.warn, "Ứng dụng chưa được cấp quyền Bluetooth trong Privacy & Security.")
            default: break
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? "Thiết bị BLE"
        let serviceDataMap = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]
        let fe95Data = serviceDataMap?[CBUUID(string: MiBLEConstants.miBLEServiceUUID)]
        let parsedBeacon = fe95Data.flatMap { MiBeaconAdvertisement.parse(serviceData: $0) }

        let nameMatches = localName.localizedCaseInsensitiveContains("cuktech")
            || localName.localizedCaseInsensitiveContains("ad1204")
            || localName.localizedCaseInsensitiveContains("njcuk")
        let isCandidate = (parsedBeacon?.isCuktech10Ultra == true) || nameMatches || (fe95Data != nil)

        let rssiInt = RSSI.intValue
        guard rssiInt < 0 && rssiInt > -98 else { return }
        guard isCandidate || peripheral.name != nil else { return }

        let displayName = (parsedBeacon?.isCuktech10Ultra == true) ? "CUKTECH 10 Ultra (AD1204U)" : localName
        let productHex = parsedBeacon.map { String(format: "0x%04X", $0.productID) }
        let mac = parsedBeacon?.macAddress

        Task { @MainActor in
            self.peripheralsByID[peripheral.identifier] = peripheral
            let item = DiscoveredBLEDevice(
                id: peripheral.identifier,
                name: displayName,
                rssi: rssiInt,
                isCuktechCandidate: isCandidate,
                productIDHex: productHex,
                advertisedMAC: mac,
                lastSeen: Date()
            )
            if let existing = self.discoveredDevices.firstIndex(where: { $0.id == item.id }) {
                self.discoveredDevices[existing] = item
            } else {
                self.discoveredDevices.append(item)
                self.discoveredDevices.sort { lhs, rhs in
                    if lhs.isCuktechCandidate != rhs.isCuktechCandidate { return lhs.isCuktechCandidate }
                    return lhs.rssi > rhs.rssi
                }
                if parsedBeacon?.isCuktech10Ultra == true {
                    self.addLog(.ble, "Phát hiện CUKTECH 10 Ultra! ProductID=\(productHex ?? "") MAC=\(mac ?? "N/A") RSSI=\(rssiInt) dBm")
                }
            }

            // Auto-connect if scanning for a target saved charger profile
            if self.autoConnectPendingScan && !self.userInitiatedDisconnect {
                let targetProfile = self.connectingProfileID.flatMap { cid in self.savedProfiles.first(where: { $0.id == cid }) } ?? self.activeProfile
                let targetUUID = targetProfile?.bleUUID.isEmpty == false ? targetProfile!.bleUUID : self.lastDeviceUUIDString
                let targetMAC = targetProfile?.normalizedMAC.isEmpty == false ? targetProfile!.normalizedMAC : SavedChargerProfile.normalizeMAC(self.lastDeviceMAC)

                let idMatch = !targetUUID.isEmpty && item.id.uuidString == targetUUID
                let macMatch = !targetMAC.isEmpty && (item.advertisedMAC?.uppercased() == targetMAC)
                let pdidMatch = targetMAC.isEmpty && targetUUID.isEmpty && item.isCuktechCandidate
                if idMatch || macMatch || pdidMatch {
                    self.addLog(.ble, "Khớp thiết bị đã lưu (\(targetProfile?.name ?? item.name)) — đang tự động kết nối…")
                    self.connectToDevice(item, profileOverride: targetProfile)
                }
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let pID = peripheral.identifier
        let rawName = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName.isEmpty ? "CUKTECH 10 Ultra" : rawName
        Task { @MainActor in
            guard self.activePeripheral?.identifier == pID else { return }
            self.connectTimeoutTask?.cancel()
            self.connectTimeoutTask = nil
            self.addLog(.ble, "Kết nối GATT thành công tới \(name). Đang khám phá dịch vụ 0xFE95…")
            peripheral.discoverServices([CBUUID(string: MiBLEConstants.miBLEServiceUUID)])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let pID = peripheral.identifier
        let errText = error?.localizedDescription ?? "Không rõ nguyên nhân"
        Task { @MainActor in
            guard self.activePeripheral?.identifier == pID else { return }
            self.connectTimeoutTask?.cancel()
            self.connectTimeoutTask = nil
            self.connectionState = .error(errText)
            self.addLog(.warn, "Kết nối thất bại: \(errText)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let pID = peripheral.identifier
        Task { @MainActor in
            // Ignore late disconnect notifications from an already-replaced or intentionally-reset peripheral
            guard self.activePeripheral?.identifier == pID else { return }
            self.blePollTimer?.invalidate()
            self.blePollTimer = nil
            self.miBLESession = nil
            self.activePeripheral = nil
            self.connectionState = .idle
            self.addLog(.ble, "Đã ngắt kết nối Bluetooth.")
            if self.autoConnectEnabled && self.isTokenValid && self.hasSavedDevice && !self.userInitiatedDisconnect {
                self.addLog(.ble, "Tự động kết nối lại sau 3 giây…")
                self.autoReconnectTask?.cancel()
                self.autoReconnectTask = Task {
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    self.attemptAutoReconnect()
                }
            }
        }
    }
}

// MARK: - CBPeripheralDelegate

extension CuktechManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        Task { @MainActor in
            if let error {
                self.addLog(.warn, "Lỗi discoverServices: \(error.localizedDescription)")
                return
            }
            for service in services {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        let rawName = (peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceName = rawName.isEmpty ? "CUKTECH 10 Ultra" : rawName
        Task { @MainActor in
            var discoveredKeys: [String] = []
            for ch in chars {
                let norm = MiBLEConstants.normalizeUUID(ch.uuid.uuidString)
                self.charsByUUID[norm] = ch
                discoveredKeys.append(norm)
            }
            self.addLog(.ble, "Tìm thấy \(chars.count) GATT characteristics trong 0xFE95: [\(discoveredKeys.joined(separator: ", "))]")
            self.beginMiBLEHandshake(deviceName: deviceName)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let key = MiBLEConstants.normalizeUUID(characteristic.uuid.uuidString)
        let errText = error?.localizedDescription
        Task { @MainActor in
            if let entry = self.notifyWaiters.removeValue(forKey: key) {
                entry.timeout.cancel()
                if let errText {
                    entry.cont.resume(throwing: NSError(domain: "CoreBluetooth", code: -1006, userInfo: [NSLocalizedDescriptionKey: "Notify \(key) lỗi: \(errText)"]))
                } else {
                    entry.cont.resume()
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value, !data.isEmpty else { return }
        let uuid = MiBLEConstants.normalizeUUID(characteristic.uuid.uuidString)
        Task { @MainActor in
            switch uuid {
            case MiBLEConstants.charFirmwareUUID:
                let fw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
                if !fw.isEmpty {
                    self.settings.firmwareVersion = fw
                    self.addLog(.ble, "Firmware phần cứng (0004): \(fw)")
                }
            case MiBLEConstants.charAuthCtrlUUID:
                if let waiter = self.authCtrlWaiter {
                    self.authCtrlWaiter = nil
                    self.authCtrlTimeoutTask?.cancel()
                    self.authCtrlTimeoutTask = nil
                    waiter.resume(returning: data)
                }
            case MiBLEConstants.charAuthDataUUID:
                self.authChannel?.handleNotification(data)
            case MiBLEConstants.charSpecCmdUUID:
                self.specCmdChannel?.handleNotification(data)
            case MiBLEConstants.charSpecNotifyUUID:
                self.specNotifyChannel?.handleNotification(data)
            default:
                break
            }
        }
    }
}
