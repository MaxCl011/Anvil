import SwiftUI
import AppKit

enum BottleDetailTab: String, CaseIterable, Identifiable {
    case programs = "Programs"
    case performance = "Graphics & Settings"
    case winetricks = "Runtimes"
    case tools = "Tools"

    var id: String { rawValue }
}

struct BottleDetailView: View {
    @EnvironmentObject private var appState: AppState
    let bottleID: UUID

    @State private var selectedTab: BottleDetailTab = .programs
    @State private var showProgramEditor = false
    @State private var editingProgram: ProgramProfile?
    @State private var showRuntimesSheet = false
    @State private var scannedExecutables: [URL] = []
    @State private var diagnosticChecks: [DiagnosticCheck] = []
    @State private var showAdvancedEngine = false

    private var bottle: Bottle? {
        appState.bottle(for: bottleID)
    }

    var body: some View {
        if let bottle {
            Group {
                if appState.settings.interfaceMode == .normal {
                    normalModeLayout(for: bottle)
                } else {
                    advancedModeLayout(for: bottle)
                }
            }
            .sheet(isPresented: $showProgramEditor) {
                ProgramEditorSheet(bottle: bottle, existing: editingProgram) { saved in
                    var updated = bottle
                    if let idx = updated.pinnedPrograms.firstIndex(where: { $0.id == saved.id }) {
                        updated.pinnedPrograms[idx] = saved
                    } else {
                        updated.pinnedPrograms.append(saved)
                    }
                    appState.updateBottle(updated)
                }
            }
            .sheet(isPresented: $showRuntimesSheet) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Runtimes — \(bottle.name)")
                            .font(.headline)
                        Spacer()
                        Button("Done") { showRuntimesSheet = false }
                            .keyboardShortcut(.defaultAction)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    Divider()
                    WinetricksView(bottle: bottle)
                        .environmentObject(appState)
                }
                .frame(width: 640, height: 500)
            }
            .onAppear {
                appState.prewarmBottle(bottle)
                appState.scanAndAutoPinInstalledGames(in: bottle.id)
            }
            .onChange(of: bottleID) { _, _ in
                scannedExecutables = []
                diagnosticChecks = []
                if let current = appState.bottle(for: bottleID) {
                    appState.prewarmBottle(current)
                    appState.scanAndAutoPinInstalledGames(in: current.id)
                }
            }
        }
    }

    // MARK: - Normal Mode (CrossOver-style Main Canvas + Right Inspector Sidebar)

    private func normalModeLayout(for bottle: Bottle) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                compactHeaderSection(for: bottle)
                    .padding(.horizontal, 22)
                    .padding(.top, 16)
                    .padding(.bottom, 14)

                Divider()

                programsTab(for: bottle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            normalInspectorSidebar(for: bottle)
                .frame(width: 266)
                .frame(maxHeight: .infinity)
                .background(AnvilTheme.surfaceCard.opacity(0.55))
        }
    }

    private func compactHeaderSection(for bottle: Bottle) -> some View {
        let activeEngine = appState.engine(for: bottle)
        let resolved = GraphicsLayerManager.shared.resolveBackend(bottle.graphicsBackend, forEngine: activeEngine)
        let layerSummary = bottle.graphicsBackend == .auto ? "Auto · \(resolved.shortBadge)" : bottle.graphicsBackend.shortBadge

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bottle.name)
                    .font(.title2.weight(.semibold))
                Text("\(layerSummary) · \(activeEngine?.name ?? "Default Engine")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                NSWorkspace.shared.open(bottle.driveCURL)
            } label: {
                Label("Open C: Drive", systemImage: "folder")
            }

            Button {
                appState.runExecutablePicker(in: bottle)
            } label: {
                Label("Run .exe / .msi", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
        }
    }

    private func normalInspectorSidebar(for bottle: Bottle) -> some View {
        let binding = bottleBinding(for: bottle)
        let activeEngine = appState.engine(for: bottle)
        let resolved = GraphicsLayerManager.shared.resolveBackend(bottle.graphicsBackend, forEngine: activeEngine)
        let backendReady = GraphicsLayerManager.shared.isBackendAvailable(bottle.graphicsBackend)

        let msyncBinding = Binding<Bool>(
            get: { bottle.syncMode == .msync },
            set: { enabled in
                var updated = bottle
                updated.syncMode = enabled ? .msync : .esync
                appState.updateBottle(updated, applyRegistryIfNeeded: bottle)
            }
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Graphics Section
                VStack(alignment: .leading, spacing: 8) {
                    inspectorSectionTitle("Graphics")

                    Picker("Graphics", selection: binding.graphicsBackend) {
                        ForEach(GraphicsBackend.allCases) { backend in
                            let ready = GraphicsLayerManager.shared.isBackendAvailable(backend)
                            if backend == .auto {
                                Text("Auto (\(resolved.shortBadge))").tag(backend)
                            } else {
                                Text(ready ? backend.shortBadge : "\(backend.shortBadge) (Install)").tag(backend)
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    if backendReady {
                        Text(bottle.graphicsBackend == .auto
                             ? "Using \(resolved.shortBadge) · \(resolved.shortRole)"
                             : bottle.graphicsBackend.shortRole)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        compactMissingLayerButton(for: bottle.graphicsBackend)
                    }

                    if (bottle.graphicsBackend == .mullion || resolved == .mullion) && !GraphicsLayerManager.shared.isD3DMetalInstalled {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "bolt.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(AnvilTheme.ember)
                                Text("Upgrade for Better DX12")
                                    .font(.caption.weight(.semibold))
                            }
                            Text("You're using Mullion (free built-in DX12). Upgrade to Apple D3DMetal for higher AAA FPS, fewer glitches & DLSS Frame Gen.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button {
                                appState.openD3DMetalUpgradeGuide(for: bottle.id)
                            } label: {
                                Label("How to Upgrade…", systemImage: "book.pages")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(AnvilTheme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AnvilTheme.ember.opacity(0.26)))
                        .padding(.top, 2)
                    }
                }

                Divider()

                // Condensed Settings Toggles
                VStack(alignment: .leading, spacing: 11) {
                    inspectorSectionTitle("Settings")

                    inspectorToggleRow("MSync", subtitle: "Low-overhead sync", isOn: msyncBinding)

                    inspectorToggleRow("DLSS", subtitle: "In-game DLSS & Frame Gen", isOn: binding.metalFX)

                    inspectorToggleRow("Metal 4", subtitle: "Apple Silicon pipeline", isOn: binding.enableMetal4)
                    inspectorToggleRow("Ray Tracing (DXR)", subtitle: "M3 and newer", isOn: binding.enableDXR)
                    inspectorToggleRow("FPS Overlay", subtitle: "Metal HUD stats", isOn: binding.metalHUD)
                    inspectorToggleRow("High-DPI", subtitle: "Retina scaling", isOn: binding.retinaMode)

                    HStack {
                        Text("FPS Limit")
                            .font(.callout.weight(.medium))
                        Spacer()
                        Picker("FPS Limit", selection: binding.maxFPS) {
                            Text("Unlimited").tag(0)
                            Text("30").tag(30)
                            Text("60").tag(60)
                            Text("90").tag(90)
                            Text("120").tag(120)
                            Text("144").tag(144)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 96)
                    }
                    .padding(.top, 2)
                }

                Divider()

                // Bottle Actions
                VStack(alignment: .leading, spacing: 6) {
                    inspectorSectionTitle("Actions")

                    inspectorActionRow(title: "Open C: Drive", symbol: "folder") {
                        NSWorkspace.shared.open(bottle.driveCURL)
                    }
                    inspectorActionRow(title: "Install Runtimes…", symbol: "shippingbox") {
                        showRuntimesSheet = true
                    }
                    inspectorActionRow(title: "Clone Bottle", symbol: "doc.on.doc") {
                        appState.cloneBottle(bottle)
                    }
                    inspectorActionRow(title: "Kill Bottle Processes", symbol: "xmark.circle", isDestructive: true) {
                        appState.killWineServer(in: bottle)
                    }
                }

                Divider()

                Button {
                    appState.setInterfaceMode(.advanced)
                } label: {
                    HStack(spacing: 6) {
                        Text("Advanced Settings")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
    }

    private func inspectorSectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    private func inspectorToggleRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(AnvilTheme.ember)
        }
    }

    private func inspectorActionRow(title: String, symbol: String, isDestructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.caption)
                    .frame(width: 16)
                Text(title)
                    .font(.callout)
                Spacer()
            }
            .foregroundStyle(isDestructive ? Color.red : Color.primary)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func compactMissingLayerButton(for backend: GraphicsBackend) -> some View {
        switch backend {
        case .mullion:
            Button(appState.isBusy("mullion") ? "Installing Mullion…" : "Install Mullion") {
                appState.installMullion()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
            .disabled(appState.isBusy("mullion"))
        case .dxmt:
            Button(appState.isBusy("dxmt") ? "Installing DXMT…" : "Install DXMT") {
                appState.installDXMT()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
            .disabled(appState.isBusy("dxmt"))
        case .dxvk:
            Button(appState.isBusy("dxvk") ? "Installing DXVK…" : "Install DXVK") {
                appState.installDXVK()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
            .disabled(appState.isBusy("dxvk"))
        case .d3dmetal:
            if let dmg = appState.detectedGPTKDMG {
                Button("Import GPTK DMG") {
                    appState.importD3DMetalDMG(at: dmg)
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)
                .disabled(appState.isBusy("d3dmetal"))
            } else {
                Button("Download Apple GPTK") {
                    appState.startGuidedGPTKDownload()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)
            }
        default:
            Button("Manage Layers") {
                appState.selection = .enginesAndLayers
            }
            .controlSize(.small)
        }
    }

    // MARK: - Advanced Mode (Full Pipeline + 4 Tabs)

    private func advancedModeLayout(for bottle: Bottle) -> some View {
        VStack(spacing: 0) {
            headerSection(for: bottle)
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 12)

            Picker("Section", selection: $selectedTab) {
                ForEach(BottleDetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 22)
            .padding(.bottom, 12)

            Divider()

            Group {
                switch selectedTab {
                case .programs:
                    programsTab(for: bottle)
                case .performance:
                    performanceTab(for: bottle)
                case .winetricks:
                    WinetricksView(bottle: bottle)
                case .tools:
                    toolsTab(for: bottle)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Advanced Header & Interactive Pipeline

    private func headerSection(for bottle: Bottle) -> some View {
        let activeEngine = appState.engine(for: bottle)
        let backendReady = GraphicsLayerManager.shared.isBackendAvailable(bottle.graphicsBackend)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(bottle.name)
                            .font(.title2.weight(.semibold))
                        if bottle.metalFX {
                            StatusPill(text: "MetalFX", tint: AnvilTheme.ember)
                        }
                        if bottle.metalHUD {
                            StatusPill(text: "FPS HUD", tint: .secondary)
                        }
                    }
                    Text("\(bottle.pinnedPrograms.count) pinned \(bottle.pinnedPrograms.count == 1 ? "app" : "apps") · \(bottle.windowsVersion.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    NSWorkspace.shared.open(bottle.driveCURL)
                } label: {
                    Label("Open C: Drive", systemImage: "folder")
                }

                Button {
                    appState.runExecutablePicker(in: bottle)
                } label: {
                    Label("Run .exe / .msi", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
            }

            TranslationPipelineStrip(
                windowsVersion: bottle.windowsVersion,
                engine: activeEngine,
                backend: bottle.graphicsBackend,
                backendInstalled: backendReady,
                syncMode: bottle.syncMode,
                onSelectBackend: { newBackend in
                    var updated = bottle
                    updated.graphicsBackend = newBackend
                    appState.updateBottle(updated, applyRegistryIfNeeded: bottle)
                }
            )
        }
    }

    // MARK: - Programs Tab

    private func programsTab(for bottle: Bottle) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Pinned Apps & Games")
                        .font(.headline)
                    Spacer()
                    Button {
                        scannedExecutables = BottleManager.shared.scanInstalledExecutables(in: bottle)
                    } label: {
                        Label("Scan C: Drive", systemImage: "magnifyingglass")
                    }
                    Button {
                        editingProgram = nil
                        showProgramEditor = true
                    } label: {
                        Label("Pin Program…", systemImage: "pin")
                    }
                }

                if bottle.pinnedPrograms.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("No Pinned Games Yet")
                            .font(.headline)
                        Text("Run an installer, add a game store from Launchers, or scan C: Drive to pin games here.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 400)
                        HStack(spacing: 10) {
                            Button("Run Installer…") {
                                appState.runExecutablePicker(in: bottle)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)

                            Button("Browse Launchers") {
                                appState.selection = .launchers
                            }

                            Button("Scan C: Drive") {
                                scannedExecutables = BottleManager.shared.scanInstalledExecutables(in: bottle)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 255), spacing: 12)], spacing: 12) {
                        ForEach(bottle.pinnedPrograms) { program in
                            ProgramCardView(
                                program: program,
                                bottle: bottle,
                                activeEngine: appState.engine(for: bottle),
                                runState: appState.programState(for: program.id),
                                isFirstBootLaunching: appState.firstBootLaunchingIDs.contains(program.id),
                                onPlay: {
                                    appState.runExecutable(
                                        at: program.executablePath,
                                        arguments: program.arguments,
                                        in: bottle,
                                        program: program
                                    )
                                },
                                onQuit: {
                                    appState.quitProgram(program, in: bottle)
                                },
                                onEdit: {
                                    editingProgram = program
                                    showProgramEditor = true
                                },
                                onApplyProfile: { profile in
                                    appState.applyGameProfile(profile, to: bottle)
                                },
                                onUnpin: {
                                    var updated = bottle
                                    updated.pinnedPrograms.removeAll { $0.id == program.id }
                                    let canonicalPath = URL(fileURLWithPath: program.executablePath).standardizedFileURL.path.lowercased()
                                    if !updated.ignoredAutoPinPaths.contains(canonicalPath) {
                                        updated.ignoredAutoPinPaths.append(canonicalPath)
                                    }
                                    appState.updateBottle(updated)
                                }
                            )
                        }
                    }
                }

                if !scannedExecutables.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Found on C: Drive (\(scannedExecutables.count))")
                                .font(.headline)
                            Spacer()
                            Button("Hide") { scannedExecutables = [] }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(scannedExecutables.prefix(25).enumerated()), id: \.element) { idx, exeURL in
                                HStack(spacing: 10) {
                                    ExecutableIconView(executablePath: exeURL.path, fallbackSymbol: "app.dashed", size: 26)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(exeURL.deletingPathExtension().lastPathComponent)
                                            .font(.callout.weight(.medium))
                                        Text(exeURL.path.replacingOccurrences(of: bottle.driveCURL.path + "/", with: "C:\\"))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Button("Pin") {
                                        var updated = bottle
                                        let newProg = ProgramProfile(
                                            name: exeURL.deletingPathExtension().lastPathComponent,
                                            executablePath: exeURL.path
                                        )
                                        if !updated.pinnedPrograms.contains(where: { $0.executablePath == exeURL.path }) {
                                            updated.pinnedPrograms.append(newProg)
                                            appState.updateBottle(updated)
                                        }
                                    }
                                    .controlSize(.small)

                                    Button("Run") {
                                        appState.runExecutable(at: exeURL.path, in: bottle)
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.borderedProminent)
                                    .tint(AnvilTheme.ember)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                if idx < min(scannedExecutables.count, 25) - 1 {
                                    Divider()
                                        .padding(.leading, 48)
                                }
                            }
                        }
                        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                    }
                }
            }
            .padding(22)
        }
    }

    // MARK: - Graphics & Settings Tab (Advanced Mode)

    private func performanceTab(for bottle: Bottle) -> some View {
        let binding = bottleBinding(for: bottle)
        let activeEngine = appState.engine(for: bottle)
        let resolvedAuto = GraphicsLayerManager.shared.resolveBackend(.auto, forEngine: activeEngine)

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Graphics Layer")
                            .font(.headline)
                        Spacer()
                        if bottle.graphicsBackend == .auto {
                            Text("Active: \(resolvedAuto.shortBadge)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(GraphicsBackend.allCases) { candidate in
                            let selected = bottle.graphicsBackend == candidate
                            let ready = GraphicsLayerManager.shared.isBackendAvailable(candidate)
                            let roleText = candidate == .auto ? "Smart (\(resolvedAuto.shortBadge))" : candidate.shortRole

                            Button {
                                binding.graphicsBackend.wrappedValue = candidate
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Text(candidate.shortBadge)
                                            .font(.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        Circle()
                                            .fill(ready ? (selected ? AnvilTheme.ember : Color.green.opacity(0.75)) : Color.orange)
                                            .frame(width: 6, height: 6)
                                    }
                                    Text(ready ? roleText : "Not installed")
                                        .font(.caption2)
                                        .foregroundStyle(ready ? Color.secondary : Color.orange)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? AnvilTheme.ember.opacity(0.11) : AnvilTheme.surfaceCard,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            selected ? AnvilTheme.ember : AnvilTheme.subtleBorder,
                                            lineWidth: selected ? 1.5 : 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text(bottle.graphicsBackend.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !GraphicsLayerManager.shared.isBackendAvailable(bottle.graphicsBackend) {
                        missingLayerInlineBar(for: bottle.graphicsBackend)
                    } else if (bottle.graphicsBackend == .mullion || (bottle.graphicsBackend == .auto && resolvedAuto == .mullion))
                                && !GraphicsLayerManager.shared.isD3DMetalInstalled {
                        mullionUpgradeCalloutBar(for: bottle)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Display & Performance")
                        .font(.headline)

                    VStack(spacing: 0) {
                        settingToggleRow(
                            title: "DLSS (via MetalFX)",
                            subtitle: "Exposes native DLSS and Frame Generation in supported games. Non-DLSS games stay at default.",
                            isOn: binding.metalFX
                        )

                        Divider().padding(.leading, 14)

                        settingToggleRow(
                            title: "Metal Performance HUD",
                            subtitle: "Shows live FPS, frame time, and GPU utilization in-game.",
                            isOn: binding.metalHUD
                        )

                        Divider().padding(.leading, 14)

                        settingToggleRow(
                            title: "Metal 4 Optimizations",
                            subtitle: "Uses Apple's Metal 4 GPU pipeline on supported macOS versions.",
                            isOn: binding.enableMetal4
                        )

                        Divider().padding(.leading, 14)

                        settingToggleRow(
                            title: "DirectX Raytracing (DXR)",
                            subtitle: "Hardware ray tracing on Apple M3, M4, and M5 GPUs.",
                            isOn: binding.enableDXR
                        )

                        Divider().padding(.leading, 14)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Frame Rate Limit")
                                    .font(.callout.weight(.medium))
                                Text("Cap frame rate to reduce heat and stabilize frame pacing.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Frame Rate Limit", selection: binding.maxFPS) {
                                Text("Max").tag(0)
                                Text("30").tag(30)
                                Text("60").tag(60)
                                Text("90").tag(90)
                                Text("120").tag(120)
                                Text("144").tag(144)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 280)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                        Divider().padding(.leading, 14)

                        settingToggleRow(
                            title: "Retina High-DPI Mode",
                            subtitle: "Renders Windows apps at native Mac display sharpness.",
                            isOn: binding.retinaMode
                        )
                    }
                    .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                }

                VStack(alignment: .leading, spacing: 0) {
                    DisclosureGroup(isExpanded: $showAdvancedEngine) {
                        VStack(spacing: 0) {
                            Divider()

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Wine Engine")
                                        .font(.callout.weight(.medium))
                                    Text("Runtime used to execute Windows binaries in this bottle.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Picker("Wine Engine", selection: binding.engineID) {
                                    Text("Default Engine").tag(Optional<UUID>.none)
                                    Divider()
                                    ForEach(appState.engines) { engine in
                                        Text("\(engine.name) (\(engine.version))").tag(Optional(engine.id))
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 260)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)

                            Divider().padding(.leading, 14)

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Windows Version")
                                        .font(.callout.weight(.medium))
                                    Text("Reported OS version inside this bottle.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Picker("Windows Version", selection: binding.windowsVersion) {
                                    ForEach(WindowsVersion.allCases) { ver in
                                        Text(ver.displayName).tag(ver)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 220)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)

                            Divider().padding(.leading, 14)

                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Thread Synchronization")
                                        .font(.callout.weight(.medium))
                                    Text(bottle.syncMode.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Picker("Synchronization", selection: binding.syncMode) {
                                    ForEach(SyncMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 220)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)

                            Divider().padding(.leading, 14)

                            settingToggleRow(
                                title: "Advertise AVX / AVX2",
                                subtitle: "Required by many modern AAA games on Rosetta 2.",
                                isOn: binding.advertiseAVX
                            )

                            Divider().padding(.leading, 14)

                            settingToggleRow(
                                title: "DXVK Async Shaders",
                                subtitle: "Reduces shader stutter when using the DXVK backend.",
                                isOn: binding.dxvkAsync
                            )

                            Divider().padding(.leading, 14)

                            settingToggleRow(
                                title: "Auto-Load Game Folder DLLs",
                                subtitle: "Applies local proxy DLLs and dlllist.txt overrides for mods and fixes.",
                                isOn: binding.autoLoadLocalDLLs
                            )

                            Divider().padding(.leading, 14)

                            settingToggleRow(
                                title: "First-Boot Launch Notice",
                                subtitle: "Shows a note on a game's first launch that shader compilation takes longer.",
                                isOn: Binding(
                                    get: { appState.settings.showFirstBootNotice },
                                    set: {
                                        appState.settings.showFirstBootNotice = $0
                                        appState.saveSettings()
                                    }
                                )
                            )
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Engine & Compatibility")
                                    .font(.callout.weight(.semibold))
                                Text("\(activeEngine?.name ?? "Default Engine") · \(bottle.windowsVersion.shortName) · \(bottle.syncMode.rawValue.uppercased())")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showAdvancedEngine.toggle()
                            }
                        }
                    }
                }
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
            }
            .padding(22)
        }
    }

    private func settingToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(AnvilTheme.ember)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func mullionUpgradeCalloutBar(for bottle: Bottle) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "bolt.shield.fill")
                .font(.title3)
                .foregroundStyle(AnvilTheme.ember)
            VStack(alignment: .leading, spacing: 2) {
                Text("Using Mullion (Free Built-In DX12) — Performance Upgrade Available")
                    .font(.callout.weight(.semibold))
                Text("Upgrade to Apple D3DMetal (free with any Apple Account) for higher AAA DirectX 12 FPS, better stability, and full DLSS → MetalFX Frame Generation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Button("How to Upgrade…") {
                appState.openD3DMetalUpgradeGuide(for: bottle.id)
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(AnvilTheme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.ember.opacity(0.28)))
    }

    private func missingLayerInlineBar(for backend: GraphicsBackend) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("\(backend.displayName) isn't installed yet.")
                .font(.callout)
            Spacer()
            compactMissingLayerButton(for: backend)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.24)))
    }

    // MARK: - Tools Tab (Advanced Mode)

    private func toolsTab(for bottle: Bottle) -> some View {
        let binding = bottleBinding(for: bottle)

        return Form {
            Section("Windows Utilities") {
                HStack(spacing: 10) {
                    Button("Wine Configuration") {
                        appState.runWineUtility("winecfg", in: bottle)
                    }
                    Button("Registry Editor") {
                        appState.runWineUtility("regedit", in: bottle)
                    }
                    Button("Task Manager") {
                        appState.runWineUtility("taskmgr", in: bottle)
                    }
                    Button("Command Prompt") {
                        appState.runWineUtility("cmd", in: bottle)
                    }
                }
            }

            Section("Environment Variables") {
                if bottle.customEnvVars.isEmpty {
                    Text("No custom environment variables set for this bottle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(binding.customEnvVars) { $item in
                        HStack(spacing: 8) {
                            Toggle("", isOn: $item.isEnabled).labelsHidden()
                            TextField("KEY", text: $item.key)
                                .font(.system(.body, design: .monospaced))
                            Text("=").foregroundStyle(.secondary)
                            TextField("VALUE", text: $item.value)
                                .font(.system(.body, design: .monospaced))
                            Button {
                                var updated = bottle
                                updated.customEnvVars.removeAll { $0.id == item.id }
                                appState.updateBottle(updated)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button {
                    var updated = bottle
                    updated.customEnvVars.append(EnvVarItem(key: "", value: ""))
                    appState.updateBottle(updated)
                } label: {
                    Label("Add Variable", systemImage: "plus.circle")
                }
            }

            Section("Bottle Health") {
                let checks = diagnosticChecks.isEmpty
                    ? GameDiagnostics.runBottleChecks(bottle: bottle, engine: appState.engine(for: bottle))
                    : diagnosticChecks
                ForEach(checks) { check in
                    HStack(spacing: 10) {
                        Image(systemName: check.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.passed ? .green : .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(check.title)
                                .font(.callout.weight(.medium))
                            Text(check.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Re-run Checks") {
                    diagnosticChecks = GameDiagnostics.runBottleChecks(bottle: bottle, engine: appState.engine(for: bottle))
                }
            }

            Section("Maintenance") {
                HStack(spacing: 10) {
                    Button("Reveal Bottle Folder") {
                        NSWorkspace.shared.open(bottle.url)
                    }
                    Button("Clone Bottle") {
                        appState.cloneBottle(bottle)
                    }
                    Spacer()
                    Button("Kill Bottle Processes", role: .destructive) {
                        appState.killWineServer(in: bottle)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func bottleBinding(for bottle: Bottle) -> Binding<Bottle> {
        Binding(
            get: { appState.bottle(for: bottle.id) ?? bottle },
            set: { newValue in
                let old = appState.bottle(for: bottle.id)
                appState.updateBottle(newValue, applyRegistryIfNeeded: old)
            }
        )
    }
}

private struct ProgramCardView: View {
    let program: ProgramProfile
    let bottle: Bottle
    let activeEngine: InstalledEngine?
    let runState: ProgramRunState
    let isFirstBootLaunching: Bool
    let onPlay: () -> Void
    let onQuit: () -> Void
    let onEdit: () -> Void
    let onApplyProfile: (GameCompatProfile) -> Void
    let onUnpin: () -> Void

    @State private var isHovered = false

    var body: some View {
        let effectiveBackend = program.graphicsOverride ?? bottle.graphicsBackend
        let resolvedBackend = GraphicsLayerManager.shared.resolveBackend(
            effectiveBackend,
            forEngine: activeEngine,
            forExecutablePath: program.executablePath
        )
        let matchedProfile = GameProfileDatabase.match(forExecutablePath: program.executablePath)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ExecutableIconView(
                    executablePath: program.executablePath,
                    fallbackSymbol: program.iconSymbol,
                    size: 40
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(program.name)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(effectiveBackend == .auto ? "Auto · \(resolvedBackend.shortBadge)" : effectiveBackend.shortBadge)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(program.graphicsOverride != nil ? AnvilTheme.ember : Color.secondary)
                        if matchedProfile != nil {
                            Text("·")
                                .foregroundStyle(.quaternary)
                            Text("Optimized")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                Menu {
                    Button("Edit Launch Profile…", action: onEdit)
                    if let matchedProfile {
                        Button("Apply \(matchedProfile.title) Settings") {
                            onApplyProfile(matchedProfile)
                        }
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: program.executablePath)])
                    }
                    Divider()
                    Button("Unpin Program", role: .destructive, action: onUnpin)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack {
                switch runState {
                case .launching:
                    Text(isFirstBootLaunching ? "First boot takes longer…" : "Starting game…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .running:
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("Running")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                case .idle:
                    if let last = program.lastLaunchedAt {
                        Text("Played \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(URL(fileURLWithPath: program.executablePath).lastPathComponent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                switch runState {
                case .idle:
                    Button(action: onPlay) {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .controlSize(.small)

                case .launching:
                    Button {} label: {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Launching…")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(true)

                case .running:
                    Button(role: .destructive, action: onQuit) {
                        Label("Quit", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isHovered ? AnvilTheme.elevatedBorder : AnvilTheme.subtleBorder, lineWidth: 1)
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
