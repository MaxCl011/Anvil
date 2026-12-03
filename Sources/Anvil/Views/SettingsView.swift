import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showCrossOverMigration = false

    var body: some View {
        Form {
            Section("Interface") {
                Picker("Interface Mode", selection: $appState.settings.interfaceMode) {
                    ForEach(InterfaceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show first-boot notice (first game launch takes longer)", isOn: $appState.settings.showFirstBootNotice)
            }

            Section("New Bottle Defaults") {
                Picker("Default Wine Engine", selection: $appState.settings.defaultEngineID) {
                    Text("Auto (First Installed)").tag(Optional<UUID>.none)
                    ForEach(appState.engines) { engine in
                        Text("\(engine.name) (\(engine.version))").tag(Optional(engine.id))
                    }
                }

                Picker("Default Graphics Layer", selection: $appState.settings.defaultGraphicsBackend) {
                    ForEach(GraphicsBackend.allCases) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }

                Picker("Default Windows Version", selection: $appState.settings.defaultWindowsVersion) {
                    ForEach(WindowsVersion.allCases) { ver in
                        Text(ver.displayName).tag(ver)
                    }
                }

                Picker("Default Synchronization", selection: $appState.settings.defaultSyncMode) {
                    ForEach(SyncMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("Diagnostics & Debugging") {
                Picker("WINEDEBUG Level", selection: $appState.settings.wineDebugLevel) {
                    Text("Quiet (-all) — Best FPS").tag("-all")
                    Text("Errors Only (err+all,fixme-all)").tag("err+all,fixme-all")
                    Text("DLL Loader (+loaddll)").tag("+loaddll")
                    Text("Verbose (fixme+all,err+all)").tag("fixme+all,err+all")
                }

                Toggle("Switch to Live Console when launching a game", isOn: $appState.settings.autoOpenConsoleOnLaunch)
            }

            Section("Migration") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Migrate from CrossOver")
                        Text(appState.crossOverCandidates.isEmpty
                             ? "Move CrossOver bottles, games, saves, and shortcuts with zero extra disk usage."
                             : "\(appState.crossOverCandidates.count) CrossOver bottle\(appState.crossOverCandidates.count == 1 ? "" : "s") ready to move.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Migrate from CrossOver…") {
                        showCrossOverMigration = true
                    }
                }
            }

            Section("System & Storage") {
                HStack {
                    Text("Rosetta 2 Status")
                    Spacer()
                    StatusPill(
                        text: appState.isRosettaInstalled ? "Installed" : "Missing",
                        tint: appState.isRosettaInstalled ? .green : .orange
                    )
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Anvil Data Folder")
                        Text(AnvilPaths.appSupportRoot.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.open(AnvilPaths.appSupportRoot)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 500)
        .sheet(isPresented: $showCrossOverMigration) {
            CrossOverMigrationSheet()
                .environmentObject(appState)
        }
        .onAppear {
            appState.refreshCrossOverCandidates()
        }
        .onChange(of: appState.settings.defaultEngineID) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.defaultGraphicsBackend) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.defaultWindowsVersion) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.defaultSyncMode) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.wineDebugLevel) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.autoOpenConsoleOnLaunch) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.interfaceMode) { _, _ in appState.saveSettings() }
        .onChange(of: appState.settings.showFirstBootNotice) { _, _ in appState.saveSettings() }
    }
}
