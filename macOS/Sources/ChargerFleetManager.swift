import Foundation
import SwiftUI
import Combine

/// Coordinates multiple CUKTECH 10 Ultra charger tabs (Finder-style multi-device workspace).
/// Each tab owns an isolated CuktechManager with its own live BLE connection, telemetry, charts, and CSV session.
@MainActor
final class ChargerFleetManager: ObservableObject {
    @Published var savedProfiles: [SavedChargerProfile] = []
    @Published var tabs: [CuktechManager] = []
    @Published var selectedTabID: UUID?

    @Published var appLanguage: AppLanguage = AppLanguage(
        rawValue: UserDefaults.standard.string(forKey: "cuktech_app_language") ?? "system"
    ) ?? .system {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "cuktech_app_language")
            for tab in tabs {
                tab.appLanguage = appLanguage
            }
        }
    }

    var l10n: L10n {
        L10n(isVi: appLanguage.effectiveIsVietnamese)
    }

    var activeTab: CuktechManager {
        if let id = selectedTabID, let found = tabs.first(where: { $0.tabID == id }) {
            return found
        }
        if let first = tabs.first {
            return first
        }
        let fallback = makeTab(for: nil)
        tabs = [fallback]
        selectedTabID = fallback.tabID
        return fallback
    }

    var connectedCount: Int {
        tabs.filter(\.isBLEAuthenticated).count
    }

    var totalFleetWatts: Double {
        tabs.filter(\.isBLEAuthenticated).reduce(0) { $0 + $1.totalWatts }
    }

    init() {
        loadProfilesAndSpawnTabs()
    }

    // MARK: - Persistence & Migration

    private func loadProfilesAndSpawnTabs() {
        if let data = UserDefaults.standard.data(forKey: "cuktech_saved_profiles_v1"),
           let decoded = try? JSONDecoder().decode([SavedChargerProfile].self, from: data) {
            savedProfiles = decoded
        }

        // Auto-migrate legacy single-token configuration seamlessly
        if savedProfiles.isEmpty {
            let legacyToken = UserDefaults.standard.string(forKey: "cuktech_ble_token") ?? ""
            if MiBLESession.parseHexToken(legacyToken) != nil {
                let legacyName = UserDefaults.standard.string(forKey: "cuktech_last_device_name") ?? "CUKTECH 10 Ultra"
                let legacyMAC = UserDefaults.standard.string(forKey: "cuktech_last_device_mac") ?? ""
                let legacyUUID = UserDefaults.standard.string(forKey: "cuktech_last_device_uuid") ?? ""
                let migrated = SavedChargerProfile(
                    name: legacyName.isEmpty ? "CUKTECH 10 Ultra" : legacyName,
                    accountLabel: "",
                    mac: SavedChargerProfile.normalizeMAC(legacyMAC),
                    bleUUID: legacyUUID,
                    tokenHex: legacyToken.trimmingCharacters(in: .whitespacesAndNewlines),
                    lastConnectedAt: Date()
                )
                savedProfiles = [migrated]
                persistProfiles()
            }
        }

        if savedProfiles.isEmpty {
            let emptyTab = makeTab(for: nil)
            tabs = [emptyTab]
            selectedTabID = emptyTab.tabID
        } else {
            tabs = savedProfiles.map { makeTab(for: $0) }
            let savedActiveStr = UserDefaults.standard.string(forKey: "cuktech_active_profile_id") ?? ""
            if let activeProfileUUID = UUID(uuidString: savedActiveStr),
               let matchingTab = tabs.first(where: { $0.boundProfile?.id == activeProfileUUID }) {
                selectedTabID = matchingTab.tabID
            } else {
                selectedTabID = tabs.first?.tabID
            }
        }
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(data, forKey: "cuktech_saved_profiles_v1")
        }
    }

    private func makeTab(for profile: SavedChargerProfile?) -> CuktechManager {
        let mgr = CuktechManager(boundProfile: profile, appLanguage: appLanguage)
        mgr.onProfileUpdated = { [weak self] updated in
            self?.syncUpdatedProfileFromTab(updated)
        }
        return mgr
    }

    private func syncUpdatedProfileFromTab(_ updated: SavedChargerProfile) {
        if let idx = savedProfiles.firstIndex(where: { $0.id == updated.id }) {
            if savedProfiles[idx] != updated {
                savedProfiles[idx] = updated
                persistProfiles()
            }
        }
    }

    // MARK: - Tab Navigation (Finder-style)

    func selectTab(_ tabID: UUID) {
        guard tabs.contains(where: { $0.tabID == tabID }) else { return }
        selectedTabID = tabID
        if let pid = tabs.first(where: { $0.tabID == tabID })?.boundProfile?.id {
            UserDefaults.standard.set(pid.uuidString, forKey: "cuktech_active_profile_id")
        }
    }

    func selectTab(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        selectTab(tabs[index].tabID)
    }

    func selectNextTab() {
        guard tabs.count > 1,
              let cur = selectedTabID,
              let idx = tabs.firstIndex(where: { $0.tabID == cur }) else { return }
        let next = (idx + 1) % tabs.count
        selectTab(tabs[next].tabID)
    }

    func selectPreviousTab() {
        guard tabs.count > 1,
              let cur = selectedTabID,
              let idx = tabs.firstIndex(where: { $0.tabID == cur }) else { return }
        let prev = (idx - 1 + tabs.count) % tabs.count
        selectTab(tabs[prev].tabID)
    }

    func openNewUnboundTab() {
        // Reuse existing unbound setup tab if already present
        if let existing = tabs.first(where: { $0.boundProfile == nil }) {
            selectTab(existing.tabID)
            return
        }
        let fresh = makeTab(for: nil)
        tabs.append(fresh)
        selectTab(fresh.tabID)
    }

    // MARK: - Profile & Tab CRUD

    @discardableResult
    func upsertProfileAndTab(_ profile: SavedChargerProfile, select: Bool = true, autoConnect: Bool = true) -> CuktechManager {
        var normalized = profile
        normalized.mac = SavedChargerProfile.normalizeMAC(profile.mac)
        normalized.tokenHex = profile.tokenHex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        if normalized.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            normalized.name = "CUKTECH 10 Ultra #\(savedProfiles.count + 1)"
        }

        // Match existing profile by ID or normalized MAC
        var targetIndex: Int? = savedProfiles.firstIndex(where: { $0.id == normalized.id })
        if targetIndex == nil && !normalized.mac.isEmpty {
            targetIndex = savedProfiles.firstIndex(where: { $0.normalizedMAC == normalized.mac })
        }

        if let idx = targetIndex {
            normalized.id = savedProfiles[idx].id
            if normalized.bleUUID.isEmpty { normalized.bleUUID = savedProfiles[idx].bleUUID }
            savedProfiles[idx] = normalized
        } else {
            savedProfiles.append(normalized)
        }
        persistProfiles()

        // Find or create matching tab
        let tab: CuktechManager
        if let existingTab = tabs.first(where: { $0.boundProfile?.id == normalized.id }) {
            existingTab.applyBoundProfile(normalized)
            tab = existingTab
        } else if let unbound = tabs.first(where: { $0.boundProfile == nil && !$0.isBLEAuthenticated }) {
            // Convert the empty setup tab into this newly saved charger tab
            unbound.applyBoundProfile(normalized)
            tab = unbound
        } else {
            let newTab = makeTab(for: normalized)
            tabs.append(newTab)
            tab = newTab
        }

        if select {
            selectTab(tab.tabID)
        }
        if autoConnect && !tab.isBLEAuthenticated {
            tab.attemptAutoReconnect()
        }
        return tab
    }

    func importCloudDevices(_ devices: [CloudDeviceInfo], accountLabel: String) -> [CuktechManager] {
        var resultTabs: [CuktechManager] = []
        let cleanAccount = accountLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        for (index, dev) in devices.enumerated() {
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
            let tab = upsertProfileAndTab(profile, select: index == 0, autoConnect: true)
            resultTabs.append(tab)
        }
        return resultTabs
    }

    func closeAndDeleteTab(_ tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.tabID == tabID }) else { return }
        let target = tabs[idx]
        target.disconnectBLE(userInitiated: true)
        if let pid = target.boundProfile?.id {
            savedProfiles.removeAll { $0.id == pid }
            persistProfiles()
        }
        tabs.remove(at: idx)

        if tabs.isEmpty {
            let emptyTab = makeTab(for: nil)
            tabs = [emptyTab]
            selectedTabID = emptyTab.tabID
        } else if selectedTabID == tabID {
            let newIdx = min(idx, tabs.count - 1)
            selectTab(tabs[newIdx].tabID)
        }
    }

    /// Find matching saved profile across the whole fleet (used to badge BLE scan results)
    func matchingProfile(for device: DiscoveredBLEDevice) -> SavedChargerProfile? {
        if let mac = device.advertisedMAC, !mac.isEmpty {
            let norm = SavedChargerProfile.normalizeMAC(mac)
            if let byMAC = savedProfiles.first(where: { !$0.normalizedMAC.isEmpty && $0.normalizedMAC == norm }) {
                return byMAC
            }
        }
        let idStr = device.id.uuidString
        return savedProfiles.first(where: { !$0.bleUUID.isEmpty && $0.bleUUID == idStr })
    }
}
