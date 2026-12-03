import SwiftUI

struct MainView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            VStack(spacing: 0) {
                if !appState.isRosettaInstalled {
                    rosettaWarningBanner
                }
                ActiveTasksBanner(tasks: appState.activeTasks)
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(currentTitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    appState.showCreateBottleSheet = true
                } label: {
                    Label("New Bottle", systemImage: "plus")
                }
                .help("Create a new Windows bottle (⌘N)")

                if let bottle = appState.selectedBottle {
                    Button {
                        appState.runExecutablePicker(in: bottle)
                    } label: {
                        Label("Run Executable", systemImage: "play.fill")
                    }
                    .help("Run a .exe or .msi inside \(bottle.name) (⌘R)")
                }

                Button {
                    appState.quitAllApplications()
                } label: {
                    Label("Quit All Applications", systemImage: "xmark.circle")
                        .labelStyle(.titleAndIcon)
                }
                .help("Gracefully quit all running Windows applications (⌘K)")

                if appState.quitRequested {
                    Button(role: .destructive) {
                        appState.forceQuitAllApplications()
                    } label: {
                        Label("Force Quit", systemImage: "bolt.slash.fill")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .help("Immediately kill all unresponsive Wine applications (⌘⌥K)")
                }
            }
        }
        .sheet(isPresented: $appState.showCreateBottleSheet) {
            CreateBottleSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showSetupWizard) {
            SetupWizardSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showUpdateSheet) {
            UpdateSheet()
                .environmentObject(appState)
        }
        .alert(
            "Anvil Notice",
            isPresented: Binding(
                get: { appState.alertError != nil },
                set: { if !$0 { appState.alertError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { appState.alertError = nil }
        } message: {
            Text(appState.alertError ?? "")
        }
    }

    private var currentTitle: String {
        switch appState.selection {
        case .bottle(let id):
            return appState.bottle(for: id)?.name ?? "Bottle"
        case .enginesAndLayers:
            return "Engines & Graphics Layers"
        case .launchers:
            return "Game Launchers"
        case .console:
            return "Live Console"
        case nil:
            return "Anvil"
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch appState.selection {
        case .bottle(let id):
            if let bottle = appState.bottle(for: id) {
                BottleDetailView(bottleID: bottle.id)
            } else {
                emptyBottleState
            }
        case .enginesAndLayers:
            EnginesAndLayersView()
        case .launchers:
            LaunchersCatalogView()
        case .console:
            ConsoleView()
        case nil:
            EnginesAndLayersView()
        }
    }

    private var rosettaWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Rosetta 2 Required for Windows x86_64 Games")
                    .font(.callout.weight(.semibold))
                Text("Install Apple's Rosetta 2 translation layer so Wine engines can execute Windows binaries on Apple Silicon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Install Rosetta 2") {
                appState.installRosettaPrompt()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
        .overlay(Divider(), alignment: .bottom)
    }

    private var emptyBottleState: some View {
        ContentUnavailableView {
            Label("No Bottle Selected", systemImage: "shippingbox")
        } description: {
            Text("Create a bottle to install Windows games and launchers.")
        } actions: {
            Button("Create Bottle") {
                appState.showCreateBottleSheet = true
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
        }
    }
}
