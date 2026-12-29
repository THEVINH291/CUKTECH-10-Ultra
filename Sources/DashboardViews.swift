import SwiftUI

// MARK: - Root Multi-Tab Workspace (macOS 26 Finder-Style Device Tabs + Liquid Glass)

struct FleetDashboardRootView: View {
    @ObservedObject var fleet: ChargerFleetManager
    @State private var selectedSection: SidebarSection = .overview
    @State private var showPerPortLines = true
    @State private var showAddQRSheet = false
    @State private var showAddManualSheet = false
    @State private var editingProfile: SavedChargerProfile? = nil
    @StateObject private var qrClient = XiaomiCloudQRClient()
    @Namespace private var glassNamespace

    private var L: L10n { fleet.l10n }

    private func titleFor(_ section: SidebarSection) -> String {
        switch section {
        case .overview: return L.navOverview
        case .ports: return L.navPorts
        case .display: return L.navDisplay
        case .bluetooth: return L.navBluetooth
        }
    }

    var body: some View {
        let activeManager = fleet.activeTab
        ZStack {
            LiquidGlassBackdrop()

            NavigationSplitView {
                sidebar(activeManager: activeManager)
                    .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 265)
            } detail: {
                VStack(spacing: 0) {
                    // Authentic macOS Finder-style Tab Bar pinned at top of detail pane
                    FinderTabBar(
                        fleet: fleet,
                        onAddViaQR: {
                            qrClient.resetForNewAccount()
                            showAddQRSheet = true
                        },
                        onAddManual: {
                            showAddManualSheet = true
                        },
                        onAddEmptyTab: {
                            fleet.openNewUnboundTab()
                            selectedSection = .bluetooth
                        },
                        onEditProfile: { profile in
                            editingProfile = profile
                        }
                    )

                    Divider().overlay(Color.primary.opacity(0.08))

                    ActiveTabDetailView(
                        manager: activeManager,
                        fleet: fleet,
                        selectedSection: $selectedSection,
                        showPerPortLines: $showPerPortLines,
                        sectionTitle: titleFor(selectedSection)
                    )
                    .id(activeManager.tabID)
                }
            }
            .navigationSplitViewStyle(.balanced)
        }
        .frame(minWidth: 980, minHeight: 680)
        .sheet(isPresented: $showAddQRSheet) {
            XiaomiQRLoginSheet(
                qrClient: qrClient,
                l10n: L,
                onImportDevices: { devices, accountLabel in
                    _ = fleet.importCloudDevices(devices, accountLabel: accountLabel)
                    showAddQRSheet = false
                },
                onClose: {
                    qrClient.cancel()
                    showAddQRSheet = false
                }
            )
        }
        .sheet(isPresented: $showAddManualSheet) {
            EditChargerProfileSheet(
                existing: nil,
                l10n: L,
                onSave: { profile in
                    fleet.upsertProfileAndTab(profile, select: true, autoConnect: true)
                    showAddManualSheet = false
                },
                onCancel: { showAddManualSheet = false }
            )
        }
        .sheet(item: $editingProfile) { profile in
            EditChargerProfileSheet(
                existing: profile,
                l10n: L,
                onSave: { updated in
                    fleet.upsertProfileAndTab(updated, select: false, autoConnect: false)
                    editingProfile = nil
                },
                onCancel: { editingProfile = nil }
            )
        }
    }

    // MARK: - Floating Liquid Glass Sidebar

    private func sidebar(activeManager: CuktechManager) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 36, height: 36)
                .shadow(color: .cyan.opacity(0.35), radius: 8, y: 3)

                VStack(alignment: .leading, spacing: 1) {
                    Text("CUKTECH 10 Ultra")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("AD1204U · 120W GaN")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            GlassEffectContainer(spacing: 6) {
                VStack(spacing: 6) {
                    ForEach(SidebarSection.allCases) { section in
                        let isSelected = selectedSection == section
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                selectedSection = section
                            }
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: section.icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isSelected ? section.accentColor : .secondary)
                                    .frame(width: 22)
                                Text(titleFor(section))
                                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Capsule())
                            .glassEffect(
                                isSelected ? .regular.tint(section.accentColor.opacity(0.18)).interactive() : .identity,
                                in: Capsule()
                            )
                            .glassEffectID(section.id, in: glassNamespace)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 8)

            Spacer()

            // App Language Switcher (Shared across all tabs)
            VStack(alignment: .leading, spacing: 6) {
                Label(L.t("Ngôn ngữ ứng dụng", "App Language"), systemImage: "globe")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)

                Picker("", selection: $fleet.appLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName(isVi: L.isVi)).tag(lang)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .liquidCard(cornerRadius: 16)
            .padding(.horizontal, 10)

            // Live Mini Power Card (Observes ONLY the active tab!)
            SidebarLivePowerTile(manager: activeManager, l10n: L)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
        }
    }
}

// MARK: - Finder-Style Tab Bar (Equal-width macOS Tabs + Trailing '+' Button)

struct FinderTabBar: View {
    @ObservedObject var fleet: ChargerFleetManager
    let onAddViaQR: () -> Void
    let onAddManual: () -> Void
    let onAddEmptyTab: () -> Void
    let onEditProfile: (SavedChargerProfile) -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var L: L10n { fleet.l10n }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(fleet.tabs.enumerated()), id: \.element.tabID) { index, tab in
                    let isSelected = (fleet.activeTab.tabID == tab.tabID)
                    let prevSelected = index > 0 && (fleet.activeTab.tabID == fleet.tabs[index - 1].tabID)

                    if index > 0 && !isSelected && !prevSelected {
                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 1, height: 16)
                    }

                    FinderTabItemView(
                        tab: tab,
                        isSelected: isSelected,
                        canClose: fleet.tabs.count > 1 || tab.boundProfile != nil,
                        l10n: L,
                        onSelect: { fleet.selectTab(tab.tabID) },
                        onClose: { fleet.closeAndDeleteTab(tab.tabID) },
                        onEdit: {
                            if let p = tab.boundProfile { onEditProfile(p) }
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 18)

            // Classic Finder trailing '+' tab button
            Menu {
                Button {
                    onAddViaQR()
                } label: {
                    Label(L.t("Thêm củ sạc bằng QR Xiaomi…", "Add Charger via Xiaomi QR…"), systemImage: "qrcode.viewfinder")
                }
                Button {
                    onAddManual()
                } label: {
                    Label(L.t("Thêm củ sạc thủ công (Token)…", "Add Charger Manually (Token)…"), systemImage: "key.fill")
                }
                Divider()
                Button {
                    onAddEmptyTab()
                } label: {
                    Label(L.t("Mở tab thiết bị mới", "New Device Tab"), systemImage: "plus.rectangle")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 34, height: 32)
            .help(L.t("Thêm tab củ sạc mới (⌘T)", "Add New Charger Tab (⌘T)"))
        }
        .frame(height: 34)
        .background(
            (colorScheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.28))
                .background(.ultraThinMaterial)
        )
    }
}

struct FinderTabItemView: View {
    @ObservedObject var tab: CuktechManager
    let isSelected: Bool
    let canClose: Bool
    let l10n: L10n
    let onSelect: () -> Void
    let onClose: () -> Void
    let onEdit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        ZStack {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.white.opacity(0.75))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.65), lineWidth: 0.75)
                    )
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
            } else if isHovering {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
            }

            HStack(spacing: 6) {
                // Finder-style left hover close button (replaces/sits next to status dot cleanly)
                if canClose && isHovering {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Color.primary.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(l10n.t("Đóng & xóa tab củ sạc", "Close & Remove Tab"))
                } else {
                    Circle()
                        .fill(tab.connectionState.statusColor)
                        .frame(width: 7, height: 7)
                        .frame(width: 16, height: 16)
                }

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    Text(tab.tabDisplayName)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)

                    if let acc = tab.boundProfile?.accountLabel, !acc.isEmpty {
                        Text(acc)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .lineLimit(1)
                    }

                    if tab.isBLEAuthenticated {
                        Text(String(format: "%.1fW", tab.totalWatts))
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.cyan.opacity(0.14), in: Capsule())
                    }
                }

                Spacer(minLength: 0)

                // Symmetry spacer matching left 16px slot so tab title stays dead-centered like Finder!
                Color.clear.frame(width: 16, height: 16)
            }
            .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
        .onHover { isHovering = $0 }
        .contextMenu {
            if tab.isBLEAuthenticated {
                Button(l10n.t("Ngắt kết nối BLE", "Disconnect BLE")) {
                    tab.disconnectBLE(userInitiated: true)
                }
            } else if tab.hasSavedDevice && tab.isTokenValid {
                Button(l10n.t("Kết nối BLE", "Connect BLE")) {
                    tab.attemptAutoReconnect()
                }
            }
            if tab.boundProfile != nil {
                Button(l10n.t("Đổi tên / Sửa Token…", "Rename / Edit Token…")) {
                    onEdit()
                }
            }
            if canClose {
                Divider()
                Button(role: .destructive) {
                    onClose()
                } label: {
                    Text(l10n.t("Đóng & xóa tab này", "Close & Remove Tab"))
                }
            }
        }
    }
}

struct SidebarLivePowerTile: View {
    @ObservedObject var manager: CuktechManager
    let l10n: L10n

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(manager.tabDisplayName.uppercased())
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Circle()
                    .fill(manager.connectionState.statusColor)
                    .frame(width: 7, height: 7)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(String(format: "%.1f", manager.totalWatts))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("W")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(manager.activePortCount)/4 " + l10n.t("cổng", "ports"))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.mint)
            }

            ProgressView(value: manager.totalUtilization)
                .tint(.cyan)

            Button {
                manager.toggleAllPorts(enabled: manager.activePortCount == 0)
            } label: {
                Label(
                    manager.activePortCount > 0 ? l10n.t("Ngắt tất cả", "Turn All Off") : l10n.t("Bật tất cả", "Turn All On"),
                    systemImage: manager.activePortCount > 0 ? "power" : "bolt.fill"
                )
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .liquidCard(cornerRadius: 20)
    }
}

// MARK: - Active Tab Detail Pane (Isolated per-tab @ObservedObject)

struct ActiveTabDetailView: View {
    @ObservedObject var manager: CuktechManager
    @ObservedObject var fleet: ChargerFleetManager
    @Binding var selectedSection: SidebarSection
    @Binding var showPerPortLines: Bool
    let sectionTitle: String

    private var L: L10n { manager.l10n }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBar
                switch selectedSection {
                case .overview:
                    OverviewSectionView(
                        manager: manager,
                        showPerPortLines: $showPerPortLines
                    )
                case .ports:
                    PortsControlSectionView(manager: manager)
                case .display:
                    DisplaySettingsSectionView(manager: manager)
                case .bluetooth:
                    BluetoothSetupSectionView(manager: manager, fleet: fleet)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.automatic)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sectionTitle)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("\(manager.tabDisplayName)\(manager.connectedMAC.isEmpty ? "" : " · \(manager.connectedMAC)") · MiBLE 0xFE95")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if manager.isBLEAuthenticated {
                Button {
                    manager.disconnectBLE(userInitiated: true)
                } label: {
                    Label(L.t("Ngắt kết nối", "Disconnect"), systemImage: "xmark.circle")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            } else if manager.hasSavedDevice && manager.isTokenValid {
                Button {
                    manager.attemptAutoReconnect()
                } label: {
                    Label(L.t("Kết nối lại", "Reconnect"), systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.glassProminent)
                .tint(.cyan)
                .controlSize(.small)
            } else {
                Button {
                    selectedSection = .bluetooth
                    manager.startScanning()
                } label: {
                    Label(L.t("Quét BLE", "Scan BLE"), systemImage: "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.glassProminent)
                .tint(.cyan)
                .controlSize(.small)
            }

            StatusGlassPill(
                text: L.bleStateLabel(manager.connectionState),
                color: manager.connectionState.statusColor,
                pulse: manager.connectionState.isOnline
            )
        }
    }
}

// MARK: - 1. Overview Section (Lab Power Telemetry + Exact Mi Home Scenario Modes)

struct OverviewSectionView: View {
    @ObservedObject var manager: CuktechManager
    @Binding var showPerPortLines: Bool
    @State private var chartWindow: ChartTimeWindow = .min5

    private var L: L10n { manager.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Top Recording & Export Liquid Glass Bar (no nested glass-on-glass inside!)
            HStack(spacing: 10) {
                Button {
                    manager.toggleRecordingSession()
                } label: {
                    Label(
                        manager.isRecordingSession
                            ? L.t("Đang ghi (\(manager.recordedSamples.count) mẫu)", "Recording (\(manager.recordedSamples.count))")
                            : L.t("Ghi phiên đo thực tế", "Record Session"),
                        systemImage: manager.isRecordingSession ? "stop.circle.fill" : "record.circle"
                    )
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.borderedProminent)
                .tint(manager.isRecordingSession ? .red : .blue)
                .controlSize(.regular)

                Button {
                    manager.exportCSV()
                } label: {
                    Label(L.t("Xuất CSV / Excel", "Export CSV"), systemImage: "tablecells")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.bordered)

                Button {
                    manager.resetSessionEnergy()
                } label: {
                    Label(L.t("Reset phiên", "Reset"), systemImage: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.bordered)

                if manager.isBLEAuthenticated {
                    Button {
                        manager.manualRefreshHardware()
                    } label: {
                        Label(L.t("Đồng bộ BLE", "Sync BLE"), systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                InnerBadgePill(
                    text: String(format: "%@: %.1f mAh · %.2f Wh", L.t("Phiên", "Session"), manager.totalEnergyMah, manager.totalEnergyWh),
                    color: .mint
                )
            }
            .padding(12)
            .liquidCard(cornerRadius: 20)

            // 4 KPI Summary Cards (no heavy GlassEffectContainer over ScrollView grid)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4),
                spacing: 14
            ) {
                    kpiCard(
                        icon: "battery.100percent.bolt",
                        title: L.t("Phiên đo năng lượng", "Session Energy"),
                        value: String(format: "%.2f Wh", manager.totalEnergyWh),
                        valueColor: .green,
                        line1: String(format: "%@ %.1f mAh", L.t("Tương đương", "Approx."), manager.totalEnergyMah),
                        line2: "\(manager.formattedUptime) · \(manager.sampleCount) " + L.t("mẫu", "samples")
                    )

                    kpiCard(
                        icon: "bolt.fill",
                        title: L.t("Tổng Công suất", "Total Power"),
                        value: String(format: "%.1f W", manager.totalWatts),
                        valueColor: .orange,
                        line1: String(format: "%@: %.1f W / 120 W", L.t("Đỉnh tải", "Peak"), manager.peakWatts),
                        line2: "\(L.t("Tải", "Load")): \(Int(manager.totalUtilization * 100))% · \(manager.activePortCount)/4 " + L.t("cổng", "ports")
                    )

                    kpiCard(
                        icon: "waveform.path.ecg",
                        title: L.t("Điện áp & Dòng điện", "Voltage & Current"),
                        value: String(format: "%.2f V", manager.primaryVoltageV),
                        valueColor: Color(red: 0.25, green: 0.62, blue: 1.0),
                        line1: String(format: "%@: %.2f A", L.t("Tổng dòng", "Total Current"), manager.totalCurrentA),
                        line2: manager.primaryProtocolSummary
                    )

                    kpiCard(
                        icon: "cpu",
                        title: L.t("Kịch bản GaN", "Scenario Mode"),
                        value: L.sceneTitle(manager.settings.sceneMode),
                        valueColor: Color(red: 1.0, green: 0.36, blue: 0.48),
                        line1: manager.connectedRSSI < 0
                            ? "FW \(manager.settings.firmwareVersion) · \(manager.connectedRSSI) dBm"
                            : "FW \(manager.settings.firmwareVersion)",
                        line2: manager.isBLEAuthenticated
                            ? "MiBLE AES-128-CCM · Live"
                            : L.t("Chờ kết nối BLE", "Waiting for BLE")
                    )
                }

            // Scenarios (Kịch bản: AI Mode / Hybrid / Single / Dual — Hình 1) + USB-A trickle charging
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L.t("Kịch bản", "Scenarios"))
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))

                    HStack(spacing: 14) {
                        ForEach(SceneMode.allCases) { scene in
                            let active = manager.settings.sceneMode == scene
                            Button {
                                manager.setSceneMode(scene)
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        Circle()
                                            .fill(active ? Color.cyan.opacity(0.22) : Color.primary.opacity(0.065))
                                            .overlay(
                                                Circle().strokeBorder(active ? Color.cyan.opacity(0.55) : Color.primary.opacity(0.12), lineWidth: 1)
                                            )
                                            .frame(width: 44, height: 44)
                                        if scene == .aiSmart {
                                            Text("AI")
                                                .font(.system(size: 15, weight: .heavy, design: .rounded))
                                                .foregroundStyle(active ? .cyan : .primary)
                                        } else {
                                            Image(systemName: scene.icon)
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundStyle(active ? .cyan : .primary)
                                        }
                                    }
                                    Text(L.sceneTitle(scene))
                                        .font(.system(size: 11.5, weight: active ? .bold : .medium, design: .rounded))
                                        .foregroundStyle(active ? .primary : .secondary)
                                }
                                .frame(minWidth: 62)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Divider().frame(height: 58).overlay(Color.primary.opacity(0.1))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.t("Sạc nhỏ giọt USB-A", "USB-A trickle charging"))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text(L.t("USB-A bật trong 4 giờ", "USB-A on for 4 hours"))
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Toggle("", isOn: Binding(
                        get: { manager.settings.usbAAlwaysOn },
                        set: { manager.setUSBAAlwaysOn($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .liquidCard(cornerRadius: 22)

            // Section Header: Chi tiết từng cổng & Giao thức sạc
            HStack(alignment: .firstTextBaseline) {
                Text(L.t("Chi tiết từng cổng & Giao thức sạc", "Per-Port Telemetry & Protocols"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Text(hardwareMetadataString)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            // 4-Port Detailed Telemetry Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(manager.ports) { port in
                    PortGlassCard(
                        port: port,
                        l10n: L,
                        onToggle: { manager.togglePort(port.id) },
                        onSoftReset: { manager.softResetPort(port.id) }
                    )
                }
            }

            // Section Header: Biểu đồ thời gian thực + 1m / 5m / All pills
            HStack(alignment: .center) {
                Text(L.t("Biểu đồ thời gian thực", "Real-Time Charts"))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        ForEach(ChartTimeWindow.allCases) { win in
                            let active = chartWindow == win
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    chartWindow = win
                                }
                            } label: {
                                Text(L.chartWindowLabel(win))
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .glassEffect(
                                        active ? .regular.tint(.blue.opacity(0.32)).interactive() : .identity,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .glassEffect(.regular, in: Capsule())
                }
            }

            // Side-by-Side Dual Real-Time Charts
            let samples = manager.filteredHistory(for: chartWindow)
            HStack(spacing: 16) {
                WattageAreaChartView(
                    samples: samples,
                    currentWatts: manager.totalWatts,
                    title: L.t("Công suất (W)", "Power (W)")
                )
                VoltageCurrentChartView(
                    samples: samples,
                    currentVoltageV: manager.primaryVoltageV,
                    totalCurrentA: manager.totalCurrentA,
                    title: L.t("Điện áp (V) & Dòng điện (A)", "Voltage (V) & Current (A)"),
                    voltageLabel: L.t("Điện áp (V)", "Voltage (V)"),
                    currentLabel: L.t("Dòng điện (A)", "Current (A)")
                )
            }
        }
    }

    private var hardwareMetadataString: String {
        var parts: [String] = []
        if !manager.settings.serialNumber.isEmpty {
            parts.append("S/N: \(manager.settings.serialNumber)")
        } else if !manager.connectedMAC.isEmpty {
            parts.append("MAC: \(manager.connectedMAC)")
        }
        parts.append("FW: \(manager.settings.firmwareVersion)")
        parts.append("PID: 0x660E")
        parts.append("AES-128-CCM")
        return parts.joined(separator: "  ·  ")
    }

    private func kpiCard(
        icon: String,
        title: String,
        value: String,
        valueColor: Color,
        line1: String,
        line2: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 25, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            VStack(alignment: .leading, spacing: 2) {
                Text(line1)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)
                Text(line2)
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidCard(cornerRadius: 22, tint: valueColor.opacity(0.05))
    }
}

// MARK: - Port Liquid Glass Card

struct PortGlassCard: View {
    let port: PortState
    let l10n: L10n
    let onToggle: () -> Void
    let onSoftReset: () -> Void

    private var isActive: Bool {
        port.isEnabled && (port.watts > 0.05 || port.isPluggedIn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isActive ? Color.green : (port.isEnabled ? Color.secondary.opacity(0.45) : Color.red.opacity(0.6)))
                    .frame(width: 8, height: 8)

                Text(port.id.displayName)
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))

                Text("MAX \(Int(port.id.maxWatts))W")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                Spacer()

                InnerBadgePill(
                    text: l10n.portProtocolBadge(port),
                    color: isActive ? port.activeProtocol.color : .secondary
                )

                Toggle("", isOn: Binding(get: { port.isEnabled }, set: { _ in onToggle() }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            HStack(alignment: .lastTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%.1f", port.watts))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isActive ? .primary : .secondary)
                    Text("W")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text(l10n.portStatusText(port))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(isActive ? .green : .secondary)
            }

            HStack(spacing: 0) {
                portMetricCol(title: l10n.t("Điện áp", "Voltage"), value: String(format: "%.2f V", port.voltage), align: .leading)
                Spacer()
                portMetricCol(title: l10n.t("Dòng điện", "Current"), value: String(format: "%.2f A", port.current), align: .center)
                Spacer()
                portMetricCol(
                    title: l10n.t("Phiên đo", "Session"),
                    value: String(format: "%.1f mAh · %.2f Wh", port.energyMah, port.energyWh),
                    align: .trailing
                )
            }
            .padding(.top, 2)

            HStack(spacing: 10) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [port.id.tint.opacity(0.7), port.id.tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geo.size.width * port.utilization))
                    }
                }
                .frame(height: 6)

                Button {
                    onSoftReset()
                } label: {
                    Label("Reset PD", systemImage: "arrow.trianglehead.2.clockwise")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(!port.isEnabled || port.isResetting)
            }
        }
        .padding(16)
        .liquidCard(cornerRadius: 22, tint: isActive ? port.id.tint.opacity(0.07) : nil)
    }

    private func portMetricCol(title: String, value: String, align: HorizontalAlignment) -> some View {
        VStack(alignment: align, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(isActive ? .primary : .secondary)
        }
    }
}

// MARK: - 2. USB Ports & Protocols Section (Exact Mi Home Layout: Images 2, 3, 4, 5)

struct PortsControlSectionView: View {
    @ObservedObject var manager: CuktechManager

    private var L: L10n { manager.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // 2x2 Grid showing ALL 4 Ports (C1, C2, C3, USB-A) matching Images 2–5
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                ForEach(manager.ports) { port in
                    portDetailCard(for: port)
                }
            }
        }
    }

    private func portDetailCard(for port: PortState) -> some View {
        let isActive = port.isEnabled && (port.watts > 0.05 || port.isPluggedIn)
        let headerSubtitle = isActive
            ? String(format: "%.1fW · %@", port.watts, l10nProtocol(port))
            : (port.isEnabled ? L.t("Không có đầu ra", "No output") : L.t("Đã tắt cổng", "Port off"))

        return VStack(alignment: .leading, spacing: 14) {
            // Header: "C1 | Không có đầu ra" + round Power Button (PIID 16)
            HStack(spacing: 10) {
                Text(port.id == .usbA ? "USB-A" : port.id.rawValue)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(port.id.tint)

                Text("|")
                    .foregroundStyle(.secondary.opacity(0.5))

                Text(headerSubtitle)
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    manager.togglePort(port.id)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(port.isEnabled ? .cyan : .secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(port.isEnabled ? Color.cyan.opacity(0.18) : Color.primary.opacity(0.06))
                                .overlay(Circle().strokeBorder(port.isEnabled ? Color.cyan.opacity(0.45) : Color.primary.opacity(0.12), lineWidth: 1))
                        )
                }
                .buttonStyle(.plain)
                .help(port.isEnabled ? L.t("Tắt cổng", "Turn off port") : L.t("Bật cổng", "Turn on port"))
            }

            // Delayed Power-Off Row (Tắt nguồn trễ — PIID 8)
            HStack {
                Text(L.t("Tắt nguồn trễ", "Delayed Power-Off"))
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { port.delayEnabled && port.timerMinutes > 0 },
                    set: { manager.setPortDelayEnabled(port.id, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            // Auto-Off Time Picker (Thời gian tắt — PIID 9..12)
            HStack {
                Text(L.t("Thời gian tắt", "Auto-Off Time"))
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                Spacer()
                Picker("", selection: Binding(
                    get: { port.delayEnabled ? port.timerMinutes : 0 },
                    set: { manager.setPortTimer(port.id, minutes: $0) }
                )) {
                    Text(L.t("Chưa cài đặt", "Not set")).tag(0)
                    Text(L.t("30 phút", "30 min")).tag(30)
                    Text(L.t("1 giờ", "1 hour")).tag(60)
                    Text(L.t("2 giờ", "2 hours")).tag(120)
                    Text(L.t("4 giờ", "4 hours")).tag(240)
                    Text(L.t("8 giờ", "8 hours")).tag(480)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 130)
            }

            Divider().overlay(Color.primary.opacity(0.1))

            // Charging Protocols Section (Chuẩn sạc xả — PIID 21, exact Images 2-5)
            Text(L.t("Chuẩn sạc xả", "Charging Protocols"))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            switch port.id {
            case .c1:
                protocolRow(
                    title: "UFCS",
                    subtitle: nil,
                    isOn: manager.settings.protocolSwitches.c1UFCS
                ) { v in
                    var s = manager.settings.protocolSwitches; s.c1UFCS = v; manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "PD",
                    subtitle: L.t("Tắt PD cũng sẽ tắt PPS", "Turning off PD also disables PPS"),
                    isOn: manager.settings.protocolSwitches.c1PD
                ) { v in
                    var s = manager.settings.protocolSwitches
                    s.c1PD = v
                    if !v { s.c1PPS = false }
                    manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "PPS",
                    subtitle: nil,
                    isOn: manager.settings.protocolSwitches.c1PPS,
                    disabled: !manager.settings.protocolSwitches.c1PD
                ) { v in
                    var s = manager.settings.protocolSwitches
                    s.c1PPS = v
                    if v { s.c1PD = true }
                    manager.setProtocolSwitches(s)
                }

            case .c2:
                protocolRow(
                    title: "UFCS",
                    subtitle: nil,
                    isOn: manager.settings.protocolSwitches.c2UFCS
                ) { v in
                    var s = manager.settings.protocolSwitches; s.c2UFCS = v; manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "PD",
                    subtitle: L.t("Tắt PD cũng sẽ tắt PPS", "Turning off PD also disables PPS"),
                    isOn: manager.settings.protocolSwitches.c2PD
                ) { v in
                    var s = manager.settings.protocolSwitches
                    s.c2PD = v
                    if !v { s.c2PPS = false }
                    manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "PPS",
                    subtitle: nil,
                    isOn: manager.settings.protocolSwitches.c2PPS,
                    disabled: !manager.settings.protocolSwitches.c2PD
                ) { v in
                    var s = manager.settings.protocolSwitches
                    s.c2PPS = v
                    if v { s.c2PD = true }
                    manager.setProtocolSwitches(s)
                }

            case .c3:
                protocolRow(
                    title: "UFCS",
                    subtitle: L.t("Có hiệu lực sau khi cắm lại", "Takes effect after replugging"),
                    isOn: manager.settings.protocolSwitches.c3UFCS
                ) { v in
                    var s = manager.settings.protocolSwitches; s.c3UFCS = v; manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "SCP",
                    subtitle: L.t("Có hiệu lực sau khi cắm lại", "Takes effect after replugging"),
                    isOn: manager.settings.protocolSwitches.c3SCP
                ) { v in
                    var s = manager.settings.protocolSwitches; s.c3SCP = v; manager.setProtocolSwitches(s)
                }

            case .usbA:
                protocolRow(
                    title: "UFCS",
                    subtitle: L.t("Có hiệu lực sau khi cắm lại", "Takes effect after replugging"),
                    isOn: manager.settings.protocolSwitches.aUFCS
                ) { v in
                    var s = manager.settings.protocolSwitches; s.aUFCS = v; manager.setProtocolSwitches(s)
                }
                protocolRow(
                    title: "SCP",
                    subtitle: L.t("Có hiệu lực sau khi cắm lại", "Takes effect after replugging"),
                    isOn: manager.settings.protocolSwitches.aSCP
                ) { v in
                    var s = manager.settings.protocolSwitches; s.aSCP = v; manager.setProtocolSwitches(s)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .liquidCard(cornerRadius: 24, tint: isActive ? port.id.tint.opacity(0.05) : nil)
    }

    private func l10nProtocol(_ port: PortState) -> String {
        L.portProtocolBadge(port)
    }

    private func protocolRow(
        title: String,
        subtitle: String?,
        isOn: Bool,
        disabled: Bool = false,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(disabled ? .secondary : .primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: onChange))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.mint)
                .disabled(disabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 3. Screen Settings Section (Exact Mi Home Layout: Image 2)

struct DisplaySettingsSectionView: View {
    @ObservedObject var manager: CuktechManager

    private var L: L10n { manager.l10n }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            // Left: Live 1.57" TFT Mirror
            VStack(spacing: 14) {
                Text(L.t("MÀN HÌNH 1.57\" TFT", "1.57\" TFT DISPLAY"))
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                ChargerTFTPreview(
                    totalWatts: manager.totalWatts,
                    ports: manager.ports,
                    settings: manager.settings,
                    samples: manager.history
                )

                Text(manager.settings.screenDirectionLock
                    ? L.t("Đang khóa xoay màn hình", "Screen rotation locked")
                    : L.t("Tự xoay theo củ sạc", "Auto-rotation enabled"))
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(width: 300)
            .liquidCard(cornerRadius: 26)

            // Right: Exact 3-Row Screen Settings from Image 2
            VStack(alignment: .leading, spacing: 14) {
                // Row 1: Thời gian sáng màn hình (PIID 6)
                HStack(spacing: 12) {
                    Text(L.t("Thời gian sáng màn hình", "Screen-on time"))
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { manager.settings.screenTimeout },
                        set: { manager.setScreenTimeout($0) }
                    )) {
                        ForEach(ScreenTimeoutOption.allCases) { opt in
                            Text(L.screenTimeoutLabel(opt)).tag(opt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 130)
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Row 2: Tự động tắt màn hình (PIID 19)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.t("Tự động tắt màn hình", "Auto screen off"))
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        Text(L.t(
                            "Màn hình sẽ tắt sau 5 phút không hoạt động",
                            "Screen turns off after 5 minutes of inactivity"
                        ))
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { manager.settings.screenOffWhileIdle },
                        set: { manager.setScreenOffWhileIdle($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Row 3: Khóa màn hình — Khóa xoay màn hình (PIID 20)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L.t("Khóa màn hình", "Screen lock"))
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        Text(L.t("Khóa xoay màn hình", "Lock screen rotation"))
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { manager.settings.screenDirectionLock },
                        set: { manager.setScreenDirectionLock($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Divider().overlay(Color.primary.opacity(0.08)).padding(.vertical, 2)

                // Charger TFT Language (PIID 13) + Hardware Footer
                HStack(spacing: 12) {
                    Text(L.t("Ngôn ngữ trên củ sạc", "Charger display language"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer()
                    ForEach(ScreenLanguageOption.allCases) { lang in
                        Button(lang.label) {
                            manager.setScreenLanguage(lang)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .tint(manager.settings.screenLanguage == lang ? .blue : nil)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model · Firmware")
                            .font(.system(size: 11, design: .rounded))
                            .foregroundStyle(.secondary)
                        Text("\(manager.settings.hardwareModel) · \(manager.settings.firmwareVersion)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    }
                    Spacer()
                    Button(role: .destructive) {
                        manager.factoryResetSettings()
                    } label: {
                        Label(L.t("Khôi phục gốc", "Factory Reset"), systemImage: "arrow.counterclockwise")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            .padding(22)
            .liquidCard(cornerRadius: 26)
        }
    }
}

// MARK: - 4. Bluetooth & Multi-Account / Multi-Token Manager Section

struct BluetoothSetupSectionView: View {
    @ObservedObject var manager: CuktechManager
    @ObservedObject var fleet: ChargerFleetManager
    @StateObject private var qrClient = XiaomiCloudQRClient()
    @State private var showQRSheet = false
    @State private var editingProfile: SavedChargerProfile? = nil
    @State private var showManualAddSheet = false

    private var L: L10n { manager.l10n }

    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                // Left Card: CoreBluetooth Scanner
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(L.t("Quét CoreBluetooth (0xFE95)", "CoreBluetooth Scanner (0xFE95)"), systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 15.5, weight: .bold, design: .rounded))
                            Text(L.t("Tự ghép đúng Token theo MAC cho từng củ sạc", "Auto-matches the right saved Token by MAC for each charger"))
                                .font(.system(size: 11.5, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)

                        if manager.isScanning {
                            Button {
                                manager.stopScanning()
                            } label: {
                                Label(L.t("Dừng quét", "Stop"), systemImage: "stop.fill")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(.glass)
                        } else {
                            Button {
                                manager.startScanning()
                            } label: {
                                Label(L.t("Quét thiết bị", "Scan"), systemImage: "magnifyingglass")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(.glassProminent)
                            .tint(.cyan)
                        }
                    }

                    if manager.discoveredDevices.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: manager.isScanning ? "antenna.radiowaves.left.and.right" : "bolt.horizontal.circle")
                                .font(.system(size: 32))
                                .foregroundStyle(.cyan.opacity(0.8))
                                .symbolEffect(.pulse, isActive: manager.isScanning)
                            Text(manager.isScanning
                                ? L.t("Đang lắng nghe gói quảng bá BLE xung quanh…", "Listening for nearby BLE advertisements…")
                                : L.t("Nhấn \"Quét thiết bị\" để tìm các củ sạc CUKTECH gần máy Mac", "Click \"Scan\" to find CUKTECH chargers nearby"))
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 190)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(manager.discoveredDevices) { dev in
                                    let matched = fleet.matchingProfile(for: dev)
                                    HStack(spacing: 12) {
                                        Image(systemName: dev.isCuktechCandidate ? "bolt.circle.fill" : "dot.radiowaves.right")
                                            .font(.system(size: 18))
                                            .foregroundStyle(matched != nil ? .mint : (dev.isCuktechCandidate ? .cyan : .secondary))

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(matched?.name ?? dev.name)
                                                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                                    .lineLimit(1)
                                                if let mp = matched {
                                                    Text(mp.accountLabel.isEmpty ? L.t("Đã có Token", "Saved Token") : mp.accountLabel)
                                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                                        .foregroundStyle(.mint)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Color.mint.opacity(0.16), in: Capsule())
                                                } else if let pid = dev.productIDHex {
                                                    Text("PID \(pid)")
                                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Color.cyan.opacity(0.18), in: Capsule())
                                                }
                                            }
                                            Text("MAC: \(dev.advertisedMAC ?? "OS-connected") · RSSI \(dev.rssi) dBm")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }

                                        Spacer()

                                        if manager.isBLEAuthenticated && manager.selectedDeviceID == dev.id {
                                            Button(L.t("Ngắt", "Disconnect")) {
                                                manager.disconnectBLE()
                                            }
                                            .buttonStyle(.glass)
                                            .controlSize(.small)
                                        } else {
                                            Button(L.t("Kết nối", "Connect")) {
                                                if let mp = matched, let targetTab = fleet.tabs.first(where: { $0.boundProfile?.id == mp.id }) {
                                                    fleet.selectTab(targetTab.tabID)
                                                    if !targetTab.isBLEAuthenticated {
                                                        targetTab.connectToDevice(dev, profileOverride: mp)
                                                    }
                                                } else {
                                                    manager.connectToDevice(dev, profileOverride: matched)
                                                }
                                            }
                                            .buttonStyle(.glassProminent)
                                            .tint(matched != nil ? .mint : (dev.isCuktechCandidate ? .cyan : .blue))
                                            .controlSize(.small)
                                        }
                                    }
                                    .padding(11)
                                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                            }
                        }
                        .frame(height: 190)
                    }

                    // Auto-connect saved charger bar
                    HStack(spacing: 10) {
                        Image(systemName: "bolt.badge.automatic")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(manager.autoConnectEnabled ? .mint : .secondary)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(L.t("Tự động kết nối lại thiết bị gần nhất", "Auto-connect last used charger"))
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            if let active = manager.activeProfile {
                                Text("\(active.name)\(active.normalizedMAC.isEmpty ? "" : " · \(active.normalizedMAC)")")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(L.t("Sẽ tự kết nối lại khi mở app", "Reconnects automatically on launch"))
                                    .font(.system(size: 10.5, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Toggle("", isOn: $manager.autoConnectEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(11)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(20)
                .liquidCard(cornerRadius: 26)

                // Right Card: Multi-Account / Multi-Token Profiles Manager (Synced with Finder Tabs!)
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Label(
                            L.t("Củ sạc & Token (\(fleet.savedProfiles.count))", "Chargers & Tokens (\(fleet.savedProfiles.count))"),
                            systemImage: "key.fill"
                        )
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        Spacer()
                    }

                    Text(L.t(
                        "Mỗi củ sạc đã lưu sẽ mở thành 1 tab riêng giống Finder ở thanh trên cùng — kết nối và theo dõi song song nhiều tài khoản Xiaomi.",
                        "Each saved charger opens in its own Finder-style tab along the top — connect and monitor multiple Xiaomi accounts side by side."
                    ))
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            qrClient.resetForNewAccount()
                            showQRSheet = true
                        } label: {
                            Label(L.t("Thêm bằng QR", "Add via QR"), systemImage: "qrcode.viewfinder")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.mint)

                        Button {
                            showManualAddSheet = true
                        } label: {
                            Label(L.t("Thêm thủ công", "Add Manual"), systemImage: "plus")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                    }

                    Divider().overlay(Color.primary.opacity(0.08))

                    if fleet.savedProfiles.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "key.horizontal")
                                .font(.system(size: 26))
                                .foregroundStyle(.secondary.opacity(0.7))
                            Text(L.t("Chưa có Token nào. Nhấn \"Thêm bằng QR\" hoặc \"Thêm thủ công\".", "No tokens saved yet. Click Add via QR or Add Manual."))
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150)
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(fleet.savedProfiles) { profile in
                                    let tab = fleet.tabs.first(where: { $0.boundProfile?.id == profile.id })
                                    let isActive = (tab?.tabID == fleet.activeTab.tabID)
                                    let isLiveConnected = tab?.isBLEAuthenticated ?? false
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(isLiveConnected ? Color.green : (isActive ? Color.cyan : Color.secondary.opacity(0.35)))
                                            .frame(width: 8, height: 8)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(profile.name)
                                                    .font(.system(size: 13, weight: .bold, design: .rounded))
                                                    .lineLimit(1)
                                                if !profile.accountLabel.isEmpty {
                                                    Text(profile.accountLabel)
                                                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                                        .foregroundStyle(.cyan)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(Color.cyan.opacity(0.14), in: Capsule())
                                                }
                                            }
                                            Text("\(profile.normalizedMAC.isEmpty ? L.t("Chưa gắn MAC", "No MAC") : profile.normalizedMAC) · \(profile.maskedToken)")
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)

                                        Button(isActive ? (isLiveConnected ? L.t("Đang xem", "Active") : L.t("Kết nối", "Connect")) : L.t("Mở tab", "Open Tab")) {
                                            if let tab {
                                                fleet.selectTab(tab.tabID)
                                                if !tab.isBLEAuthenticated {
                                                    tab.attemptAutoReconnect()
                                                }
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(isLiveConnected ? .green : .cyan)
                                        .controlSize(.mini)

                                        Button {
                                            editingProfile = profile
                                        } label: {
                                            Image(systemName: "pencil")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help(L.t("Chỉnh sửa", "Edit"))

                                        Button(role: .destructive) {
                                            if let tab {
                                                fleet.closeAndDeleteTab(tab.tabID)
                                            }
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .help(L.t("Xóa", "Delete"))
                                    }
                                    .padding(10)
                                    .background(
                                        (isActive ? Color.cyan.opacity(0.08) : Color.primary.opacity(0.045)),
                                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    )
                                }
                            }
                        }
                        .frame(height: 170)
                    }
                }
                .padding(20)
                .frame(width: 400)
                .liquidCard(cornerRadius: 26)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L.t("Nhật ký giao thức BLE / MIoT", "BLE / MIoT Protocol Log"), systemImage: "terminal")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    Spacer()
                    Button(L.t("Xóa nhật ký", "Clear")) {
                        manager.logs.removeAll()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(manager.logs) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(entry.level.rawValue)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(entry.level.color)
                                    .frame(width: 40, alignment: .leading)
                                Text(entry.message)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(12)
                }
                .frame(height: 155)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(20)
            .liquidCard(cornerRadius: 26)
        }
        .sheet(isPresented: $showQRSheet) {
            XiaomiQRLoginSheet(
                qrClient: qrClient,
                l10n: L,
                onImportDevices: { devices, accountLabel in
                    _ = fleet.importCloudDevices(devices, accountLabel: accountLabel)
                    showQRSheet = false
                },
                onClose: {
                    qrClient.cancel()
                    showQRSheet = false
                }
            )
        }
        .sheet(isPresented: $showManualAddSheet) {
            EditChargerProfileSheet(
                existing: nil,
                l10n: L,
                onSave: { profile in
                    fleet.upsertProfileAndTab(profile, select: true, autoConnect: true)
                    showManualAddSheet = false
                },
                onCancel: { showManualAddSheet = false }
            )
        }
        .sheet(item: $editingProfile) { profile in
            EditChargerProfileSheet(
                existing: profile,
                l10n: L,
                onSave: { updated in
                    fleet.upsertProfileAndTab(updated, select: false, autoConnect: false)
                    editingProfile = nil
                },
                onCancel: { editingProfile = nil }
            )
        }
    }
}

// MARK: - Add / Edit Charger Profile Sheet

struct EditChargerProfileSheet: View {
    let existing: SavedChargerProfile?
    let l10n: L10n
    let onSave: (SavedChargerProfile) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var accountLabel: String = ""
    @State private var mac: String = ""
    @State private var tokenHex: String = ""

    private var isTokenValid: Bool {
        MiBLESession.parseHexToken(tokenHex) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(
                    existing == nil
                        ? l10n.t("Thêm củ sạc & Token mới", "Add New Charger & Token")
                        : l10n.t("Chỉnh sửa củ sạc", "Edit Charger Profile"),
                    systemImage: "key.viewfinder"
                )
                .font(.system(size: 16.5, weight: .bold, design: .rounded))
                Spacer()
                Button(l10n.t("Hủy", "Cancel")) { onCancel() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("Tên gợi nhớ", "Charger Name"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                TextField(l10n.t("Ví dụ: Củ sạc bàn làm việc", "e.g., Desk Charger"), text: $name)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("Ghi chú tài khoản Xiaomi (tuỳ chọn)", "Xiaomi Account Label (optional)"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                TextField(l10n.t("Ví dụ: Tài khoản chính / TK phụ CN", "e.g., Main Account / Work CN"), text: $accountLabel)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("Địa chỉ MAC Bluetooth (tuỳ chọn — dùng để tự nhận đúng sạc)", "Bluetooth MAC Address (optional — for auto-matching)"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                TextField("AA:BB:CC:DD:EE:FF", text: $mac)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("BLE Token (24 hoặc 32 ký tự hex)", "BLE Token (24 or 32 hex characters)"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                TextField("0123456789abcdef01234567", text: $tokenHex)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .monospaced))
                    .padding(10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                HStack(spacing: 6) {
                    Image(systemName: isTokenValid ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(isTokenValid ? .mint : .orange)
                    Text(isTokenValid
                        ? l10n.t("Token hợp lệ", "Valid token")
                        : l10n.t("Cần đúng 24 ký tự hex (12 bytes)", "Requires 24 hex chars (12 bytes)"))
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button(l10n.t("Lưu hồ sơ", "Save Profile")) {
                    let result = SavedChargerProfile(
                        id: existing?.id ?? UUID(),
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "CUKTECH 10 Ultra" : name,
                        accountLabel: accountLabel.trimmingCharacters(in: .whitespacesAndNewlines),
                        mac: SavedChargerProfile.normalizeMAC(mac),
                        bleUUID: existing?.bleUUID ?? "",
                        tokenHex: tokenHex.trimmingCharacters(in: .whitespacesAndNewlines),
                        lastConnectedAt: existing?.lastConnectedAt
                    )
                    onSave(result)
                }
                .buttonStyle(.glassProminent)
                .tint(.cyan)
                .disabled(!isTokenValid)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            if let existing {
                name = existing.name
                accountLabel = existing.accountLabel
                mac = existing.mac
                tokenHex = existing.tokenHex
            }
        }
    }
}

// MARK: - Native Liquid Glass Xiaomi QR Login Sheet (Supports Multiple Accounts)

struct XiaomiQRLoginSheet: View {
    @ObservedObject var qrClient: XiaomiCloudQRClient
    let l10n: L10n
    let onImportDevices: ([CloudDeviceInfo], String) -> Void
    let onClose: () -> Void

    @State private var accountLabel: String = ""

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Label(l10n.t("Thêm củ sạc bằng QR Xiaomi", "Add Chargers via Xiaomi QR"), systemImage: "qrcode.viewfinder")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                Button(l10n.t("Đóng", "Close")) { onClose() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }

            // Account label input so user can distinguish multiple Xiaomi accounts
            HStack(spacing: 10) {
                Text(l10n.t("Tên tài khoản:", "Account label:"))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                TextField(l10n.t("Ví dụ: TK chính / TK phụ", "e.g., Main / Second account"), text: $accountLabel)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, design: .rounded))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack {
                Text(l10n.t("Vùng máy chủ Mi Home:", "Mi Home Region:"))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                Picker("", selection: $qrClient.selectedServer) {
                    ForEach(XiaomiServer.allCases) { srv in
                        Text(srv.label).tag(srv)
                    }
                }
                .labelsHidden()
                .frame(width: 170)

                Spacer()

                Button {
                    qrClient.startQRLogin { devices in
                        if devices.count == 1, let only = devices.first {
                            onImportDevices([only], accountLabel)
                        }
                    }
                } label: {
                    Label(qrClient.qrSession == nil ? l10n.t("Tạo mã QR", "Generate QR") : l10n.t("Tạo lại QR", "Refresh QR"), systemImage: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                }
                .buttonStyle(.glassProminent)
                .tint(.cyan)
                .disabled(qrClient.isLoadingQR)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .frame(height: 220)

                if qrClient.isLoadingQR {
                    ProgressView(l10n.t("Đang tạo mã QR mới từ account.xiaomi.com…", "Requesting fresh QR from account.xiaomi.com…"))
                } else if let img = qrClient.qrSession?.qrImage {
                    Image(nsImage: img)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 180, height: 180)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 44))
                            .foregroundStyle(.cyan.opacity(0.75))
                        Text(l10n.t("Mỗi lần mở là phiên sạch — có thể quét bằng tài khoản Xiaomi khác nhau", "Fresh session each time — scan with any Xiaomi account"))
                            .font(.system(size: 12, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Text(qrClient.statusText)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(qrClient.errorMessage != nil ? .orange : .secondary)
                .multilineTextAlignment(.center)

            if !qrClient.fetchedDevices.isEmpty {
                HStack {
                    Text(l10n.t("Tìm thấy \(qrClient.fetchedDevices.count) thiết bị:", "Found \(qrClient.fetchedDevices.count) devices:"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    Spacer()
                    if qrClient.fetchedDevices.count > 1 {
                        Button(l10n.t("Thêm tất cả (\(qrClient.fetchedDevices.count))", "Import All (\(qrClient.fetchedDevices.count))")) {
                            onImportDevices(qrClient.fetchedDevices, accountLabel)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.mint)
                        .controlSize(.small)
                    }
                }

                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(qrClient.fetchedDevices) { dev in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(dev.name)
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                    Text("\(dev.model) · MAC \(dev.mac)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(l10n.t("Thêm", "Add")) {
                                    onImportDevices([dev], accountLabel)
                                }
                                .buttonStyle(.glassProminent)
                                .tint(.mint)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 140)
            }
        }
        .padding(24)
        .frame(width: 490)
        .onAppear {
            if qrClient.qrSession == nil {
                qrClient.startQRLogin { devices in
                    if devices.count == 1, let only = devices.first {
                        onImportDevices([only], accountLabel)
                    }
                }
            }
        }
        .onDisappear {
            qrClient.cancel()
        }
    }
}
