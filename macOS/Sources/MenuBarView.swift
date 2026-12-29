import SwiftUI

struct MenuBarStatusLabel: View {
    @ObservedObject var fleet: ChargerFleetManager

    var body: some View {
        MenuBarActiveTabLabel(manager: fleet.activeTab)
    }
}

private struct MenuBarActiveTabLabel: View {
    @ObservedObject var manager: CuktechManager

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.fill")
            Text(manager.isBLEAuthenticated ? String(format: "%.0fW", manager.totalWatts) : "--")
                .monospacedDigit()
        }
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var fleet: ChargerFleetManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Compact Finder-style Tab Strip inside Menu Bar when multiple chargers exist
            if fleet.tabs.count > 1 {
                HStack(spacing: 4) {
                    ForEach(fleet.tabs) { tab in
                        let selected = tab.tabID == fleet.activeTab.tabID
                        Button {
                            fleet.selectTab(tab.tabID)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(tab.connectionState.statusColor)
                                    .frame(width: 6, height: 6)
                                Text(tab.tabDisplayName)
                                    .font(.system(size: 11, weight: selected ? .bold : .medium, design: .rounded))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? Color.cyan.opacity(0.22) : Color.primary.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            MenuBarTabBodyView(manager: fleet.activeTab, openDashboard: {
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            })
        }
        .padding(14)
        .frame(width: 325)
    }
}

private struct MenuBarTabBodyView: View {
    @ObservedObject var manager: CuktechManager
    let openDashboard: () -> Void

    private var L: L10n { manager.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(
                            LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(manager.tabDisplayName)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Text(L.bleStateLabel(manager.connectionState))
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                InnerBadgePill(text: L.sceneTitle(manager.settings.sceneMode), color: .mint)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.1f", manager.totalWatts))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("W / 120W")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.2f Wh", manager.totalEnergyWh))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.cyan)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 7) {
                ForEach(manager.ports) { port in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(port.isEnabled ? port.id.tint : .secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Text(port.id.displayName)
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .frame(width: 54, alignment: .leading)
                        Text(port.isEnabled ? port.activeProtocol.displayLabel : "OFF")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(port.isEnabled ? port.activeProtocol.color : .secondary)
                        Spacer()
                        Text(String(format: "%.1fW", port.watts))
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Toggle("", isOn: Binding(
                            get: { port.isEnabled },
                            set: { _ in manager.togglePort(port.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            Divider().overlay(Color.primary.opacity(0.08))

            HStack(spacing: 8) {
                Button {
                    openDashboard()
                } label: {
                    Label(L.t("Mở Dashboard", "Open Dashboard"), systemImage: "macwindow")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .help(L.t("Thoát ứng dụng", "Quit App"))
            }
        }
    }
}
