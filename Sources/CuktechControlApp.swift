import SwiftUI
import AppKit

@main
struct CuktechControlApp: App {
    @StateObject private var fleet = ChargerFleetManager()

    var body: some Scene {
        WindowGroup("CUKTECH 10 Ultra", id: "dashboard") {
            FleetDashboardRootView(fleet: fleet)
                .containerBackground(.ultraThinMaterial, for: .window)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(fleet.l10n.t("Tab củ sạc mới", "New Charger Tab")) {
                    fleet.openNewUnboundTab()
                }
                .keyboardShortcut("t", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button(fleet.l10n.t("Tab trước", "Previous Tab")) {
                    fleet.selectPreviousTab()
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])

                Button(fleet.l10n.t("Tab tiếp theo", "Next Tab")) {
                    fleet.selectNextTab()
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])

                Divider()

                ForEach(0..<9, id: \.self) { idx in
                    if idx < fleet.tabs.count {
                        Button(fleet.tabs[idx].tabDisplayName) {
                            fleet.selectTab(at: idx)
                        }
                        .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                    }
                }
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(fleet: fleet)
        } label: {
            MenuBarStatusLabel(fleet: fleet)
        }
        .menuBarExtraStyle(.window)
    }
}
