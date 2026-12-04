import SwiftUI

struct MainView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showSplash = false
    @State private var contentRevealed = false

    private var modeBinding: Binding<InterfaceMode> {
        Binding(
            get: { appState.settings.interfaceMode },
            set: { appState.setInterfaceMode($0) }
        )
    }

    var body: some View {
        ZStack {
            NavigationSplitView {
                SidebarView()
            } detail: {
                VStack(spacing: 0) {
                    if !appState.isRosettaInstalled {
                        rosettaWarningBanner
                    }
                    if let appUpdate = appState.appUpdate, !appState.isDismissedAppUpdateBanner {
                        appUpdateBanner(appUpdate)
                    } else if appState.installableComponentUpdateCount > 0 && !appState.isDismissedComponentUpdateBanner {
                        componentUpdateBanner
                    }
                    ActiveTasksBanner(tasks: appState.activeTasks)
                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(currentTitle)
            .opacity(contentRevealed ? 1.0 : 0.0)
            .scaleEffect(contentRevealed || reduceMotion ? 1.0 : 0.985)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Picker("Mode", selection: modeBinding) {
                        ForEach(InterfaceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 152)
                    .help("Switch between Normal (condensed inspector) and Advanced (all Wine tools)")
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        appState.showCreateBottleSheet = true
                    } label: {
                        Label("New Bottle", systemImage: "plus")
                    }
                    .help("Create a new bottle (⌘N)")

                    if let bottle = appState.selectedBottle {
                        Button {
                            appState.runExecutablePicker(in: bottle)
                        } label: {
                            Label("Run", systemImage: "play.fill")
                        }
                        .help("Run a .exe or .msi in \(bottle.name) (⌘R)")
                    }

                    Button {
                        appState.checkForUpdates(openSheet: true)
                    } label: {
                        Label(
                            appState.pendingUpdateCount > 0
                                ? "Updates (\(appState.pendingUpdateCount))"
                                : "Updates",
                            systemImage: appState.pendingUpdateCount > 0
                                ? "arrow.down.circle.fill"
                                : "arrow.clockwise"
                        )
                    }
                    .help("Check for engine and graphics layer updates (⌘U)")

                    Button {
                        appState.quitAllApplications()
                    } label: {
                        Label("Quit All Apps", systemImage: "xmark.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Quit all running Windows applications (⌘K)")

                    if appState.quitRequested {
                        Button(role: .destructive) {
                            appState.forceQuitAllApplications()
                        } label: {
                            Label("Force Quit", systemImage: "bolt.slash.fill")
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .help("Force quit all unresponsive Windows applications (⌘⌥K)")
                    }
                }
            }

            // App launch splash (runs once on cold startup; reopening a closed window is instant)
            if showSplash {
                AnvilSplashView(
                    onRevealStart: {
                        withAnimation(.easeOut(duration: reduceMotion ? 0.22 : 0.48)) {
                            contentRevealed = true
                        }
                    },
                    onFinished: {
                        contentRevealed = true
                        showSplash = false
                        appState.hasPlayedStartupSplash = true
                    }
                )
                .zIndex(10)
            }

            // Game launch splash (same Anvil swirling semi-circles animation before a game starts)
            if let launchingGame = appState.launchingGameTitle {
                AnvilSplashView(
                    subtitle: "Launching \(launchingGame)",
                    detail: appState.launchingGameDetail,
                    onFinished: {
                        appState.launchingGameTitle = nil
                        appState.launchingGameDetail = nil
                    }
                )
                .id(appState.launchOverlayID)
                .zIndex(12)
            }
        }
        .onAppear {
            if !appState.hasPlayedStartupSplash {
                showSplash = true
                contentRevealed = false
            } else {
                showSplash = false
                contentRevealed = true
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
        .sheet(isPresented: $appState.showCrossOverMigrationSheet) {
            CrossOverMigrationSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showD3DMetalUpgradeGuide) {
            D3DMetalUpgradeGuideSheet(targetBottleID: appState.d3dmetalGuideTargetBottleID)
                .environmentObject(appState)
        }
        .alert(
            "Anvil",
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
            return "Engines & Layers"
        case .launchers:
            return "Game Launchers"
        case .console:
            return "Console"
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

    private func appUpdateBanner(_ update: AppReleaseUpdate) -> some View {
        HStack(spacing: 12) {
            AnvilMarkView(size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text("Anvil \(update.version) is available")
                    .font(.callout.weight(.semibold))
                Text(appState.isUpdatingApp
                     ? (appState.appUpdateStatus.isEmpty ? "Downloading update…" : appState.appUpdateStatus)
                     : "You're running \(AppSelfUpdater.shared.currentAppVersion). Update in place and relaunch automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()

            if appState.isUpdatingApp {
                if let progress = appState.appUpdateProgress {
                    ProgressView(value: progress)
                        .tint(AnvilTheme.ember)
                        .frame(width: 110)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            } else {
                Button("Details") {
                    appState.showUpdateSheet = true
                }
                .controlSize(.small)

                Button("Update & Relaunch") {
                    appState.installAppUpdate()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)

                Button {
                    appState.isDismissedAppUpdateBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AnvilTheme.ember.opacity(0.09))
        .overlay(Divider(), alignment: .bottom)
    }

    private var componentUpdateBanner: some View {
        let installable = appState.availableUpdates.filter(\.isInstallable)
        let summary = installable.prefix(3).map { "\($0.name.components(separatedBy: " (").first ?? $0.name) (\($0.latestVersion))" }.joined(separator: ", ")
        let extra = installable.count > 3 ? " +\(installable.count - 3) more" : ""

        return HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(AnvilTheme.ember)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(installable.count) Layer & Engine Update\(installable.count == 1 ? "" : "s") Available")
                    .font(.callout.weight(.semibold))
                Text(appState.isInstallingUpdates ? "Installing updates…" : "\(summary)\(extra)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()

            if appState.isInstallingUpdates {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("Details") {
                    appState.showUpdateSheet = true
                }
                .controlSize(.small)

                Button("Update Now") {
                    appState.installAllAvailableUpdates()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)

                Button {
                    appState.isDismissedComponentUpdateBanner = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(AnvilTheme.ember.opacity(0.08))
        .overlay(Divider(), alignment: .bottom)
    }

    private var rosettaWarningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Rosetta 2 Required")
                    .font(.callout.weight(.semibold))
                Text("Install Rosetta 2 so Wine can run Windows apps on Apple Silicon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Install Rosetta 2") {
                appState.installRosettaPrompt()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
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
