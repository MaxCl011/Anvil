import SwiftUI
import AppKit

enum BottleDetailTab: String, CaseIterable, Identifiable {
    case programs = "Programs"
    case performance = "Graphics & Performance"
    case winetricks = "Winetricks"
    case tools = "Tools & Env"

    var id: String { rawValue }
}

struct BottleDetailView: View {
    @EnvironmentObject private var appState: AppState
    let bottleID: UUID

    @State private var selectedTab: BottleDetailTab = .programs
    @State private var showProgramEditor = false
    @State private var editingProgram: ProgramProfile?
    @State private var scannedExecutables: [URL] = []
    @State private var diagnosticChecks: [DiagnosticCheck] = []

    private var bottle: Bottle? {
        appState.bottle(for: bottleID)
    }

    var body: some View {
        if let bottle {
            VStack(spacing: 0) {
                headerSection(for: bottle)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 12)

                Picker("Section", selection: $selectedTab) {
                    ForEach(BottleDetailTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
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
            .onChange(of: bottleID) { _, _ in
                scannedExecutables = []
            }
        }
    }

    // MARK: - Header & Signature Pipeline

    private func headerSection(for bottle: Bottle) -> some View {
        let activeEngine = appState.engine(for: bottle)
        let backendReady = GraphicsLayerManager.shared.isBackendAvailable(bottle.graphicsBackend)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(bottle.name)
                            .font(.title2.weight(.semibold))
                        if bottle.metalHUD {
                            StatusPill(text: "Metal HUD", tint: .green, symbol: "gauge.with.dots.needle.67percent")
                        }
                        if bottle.metalFX {
                            StatusPill(text: "MetalFX", tint: .purple, symbol: "sparkles")
                        }
                    }
                    Text(bottle.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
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
                syncMode: bottle.syncMode
            )
        }
    }

    // MARK: - Programs Tab

    private func programsTab(for bottle: Bottle) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Pinned Games & Apps")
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
                    VStack(spacing: 10) {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 30))
                            .foregroundStyle(.secondary)
                        Text("No Pinned Programs Yet")
                            .font(.headline)
                        Text("Run an installer (.exe / .msi), install a store from Game Launchers, or scan your C: drive to pin games with custom launch profiles.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        HStack(spacing: 10) {
                            Button("Run Installer…") {
                                appState.runExecutablePicker(in: bottle)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)

                            Button("Scan Installed .exe Files") {
                                scannedExecutables = BottleManager.shared.scanInstalledExecutables(in: bottle)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(30)
                    .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                        ForEach(bottle.pinnedPrograms) { program in
                            programCard(program, in: bottle)
                        }
                    }
                }

                if !scannedExecutables.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Discovered on C: Drive (\(scannedExecutables.count))")
                                .font(.headline)
                            Spacer()
                            Button("Hide") { scannedExecutables = [] }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(scannedExecutables.prefix(25).enumerated()), id: \.element) { idx, exeURL in
                                HStack(spacing: 10) {
                                    ExecutableIconView(executablePath: exeURL.path, fallbackSymbol: "app.dashed", size: 24)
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
                                }
                            }
                        }
                        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                    }
                }
            }
            .padding(20)
        }
    }

    private func programCard(_ program: ProgramProfile, in bottle: Bottle) -> some View {
        let activeEngine = appState.engine(for: bottle)
        let effectiveBackend = program.graphicsOverride ?? bottle.graphicsBackend
        let resolvedBackend = GraphicsLayerManager.shared.resolveBackend(
            effectiveBackend,
            forEngine: activeEngine,
            forExecutablePath: program.executablePath
        )
        let matchedProfile = GameProfileDatabase.match(forExecutablePath: program.executablePath)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ExecutableIconView(
                    executablePath: program.executablePath,
                    fallbackSymbol: program.iconSymbol,
                    size: 38
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(program.name)
                        .font(.headline)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        StatusPill(
                            text: effectiveBackend == .auto ? "Auto→\(resolvedBackend.shortBadge)" : effectiveBackend.shortBadge,
                            tint: program.graphicsOverride != nil ? .purple : .secondary
                        )
                        if matchedProfile != nil {
                            StatusPill(text: "Profile", tint: .blue, symbol: "sparkles")
                        }
                    }
                }

                Spacer()

                Menu {
                    Button("Edit Launch Profile…") {
                        editingProgram = program
                        showProgramEditor = true
                    }
                    if let matchedProfile {
                        Button("Apply '\(matchedProfile.title)' Bottle Settings") {
                            appState.applyGameProfile(matchedProfile, to: bottle)
                        }
                    }
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: program.executablePath)])
                    }
                    Divider()
                    Button("Unpin Program", role: .destructive) {
                        var updated = bottle
                        updated.pinnedPrograms.removeAll { $0.id == program.id }
                        appState.updateBottle(updated)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Text(URL(fileURLWithPath: program.executablePath).lastPathComponent)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack {
                if let last = program.lastLaunchedAt {
                    Text("Played \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Ready to launch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    appState.runExecutable(
                        at: program.executablePath,
                        arguments: program.arguments,
                        in: bottle,
                        program: program
                    )
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
    }

    // MARK: - Graphics & Performance Tab

    private func performanceTab(for bottle: Bottle) -> some View {
        let binding = bottleBinding(for: bottle)

        return Form {
            Section("Engine & Windows Environment") {
                Picker("Wine Engine", selection: binding.engineID) {
                    Text("Use Default Engine").tag(Optional<UUID>.none)
                    Divider()
                    ForEach(appState.engines) { engine in
                        Text("\(engine.name) (\(engine.version))").tag(Optional(engine.id))
                    }
                }

                Picker("Windows Version", selection: binding.windowsVersion) {
                    ForEach(WindowsVersion.allCases) { ver in
                        Text(ver.displayName).tag(ver)
                    }
                }
            }

            Section("DirectX → Metal Translation Layer") {
                Picker("Graphics Backend", selection: binding.graphicsBackend) {
                    ForEach(GraphicsBackend.allCases) { backend in
                        let ready = GraphicsLayerManager.shared.isBackendAvailable(backend)
                        if backend == .auto {
                            let resolved = GraphicsLayerManager.shared.resolveBackend(.auto, forEngine: appState.engine(for: bottle))
                            Text("Auto — Smart Metal (Currently \(resolved.shortBadge))")
                                .tag(backend)
                        } else {
                            Text(ready ? "\(backend.displayName) — \(backend.targetAPI)" : "\(backend.displayName) (Not Installed)")
                                .tag(backend)
                        }
                    }
                }

                Text(bottle.graphicsBackend.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !GraphicsLayerManager.shared.isBackendAvailable(bottle.graphicsBackend) {
                    HStack {
                        Label("\(bottle.graphicsBackend.displayName) isn't installed yet.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                        Spacer()
                        Button("Manage Layers") {
                            appState.selection = .enginesAndLayers
                        }
                    }
                }

                Toggle("Metal Performance HUD (FPS / GPU Overlay)", isOn: binding.metalHUD)
                Toggle("DLSS → MetalFX Upscaling & Frame Generation", isOn: binding.metalFX)
                if bottle.metalFX {
                    Picker("DXMT Spatial Upscale Factor", selection: binding.metalFXScale) {
                        Text("1.25× (Quality)").tag(1.25)
                        Text("1.50× (Balanced)").tag(1.5)
                        Text("1.75× (Performance)").tag(1.75)
                        Text("2.00× (Ultra Performance)").tag(2.0)
                    }
                    Text("On D3DMetal, exposes NVIDIA DLSS & Frame Generation in-game via MetalFX (stages nvapi64 + nvngx-on-metalfx + NGX registry). On DXMT, enables MetalFX Spatial Swapchain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Metal 4 Pipeline Optimizations (D3DM_MTL4)", isOn: binding.enableMetal4)
                Toggle("DirectX Raytracing — DXR (Apple M3/M4/M5)", isOn: binding.enableDXR)
                Picker("Frame Rate Limit", selection: binding.maxFPS) {
                    Text("Unlimited").tag(0)
                    Text("30 FPS").tag(30)
                    Text("60 FPS").tag(60)
                    Text("90 FPS").tag(90)
                    Text("120 FPS").tag(120)
                    Text("144 FPS").tag(144)
                }
                Toggle("DXVK Async Shader Compilation", isOn: binding.dxvkAsync)
            }

            Section("CPU, Sync & Display") {
                Picker("Synchronization", selection: binding.syncMode) {
                    ForEach(SyncMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Text(bottle.syncMode.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Advertise AVX / AVX2 to Rosetta 2 (Required for modern AAA games)", isOn: binding.advertiseAVX)
                Toggle("Auto-load Game Folder Proxy DLLs (Mods / Shims / dlllist.txt)", isOn: binding.autoLoadLocalDLLs)
                Toggle("High-Resolution / Retina Mode", isOn: binding.retinaMode)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tools & Environment Tab

    private func toolsTab(for bottle: Bottle) -> some View {
        let binding = bottleBinding(for: bottle)

        return Form {
            Section("Windows Utilities") {
                HStack(spacing: 10) {
                    Button("Wine Configuration (winecfg)") {
                        appState.runWineUtility("winecfg", in: bottle)
                    }
                    Button("Registry Editor (regedit)") {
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

            Section("Bottle Environment Variables") {
                if bottle.customEnvVars.isEmpty {
                    Text("No bottle-wide environment variables configured.")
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
                    Label("Add Environment Variable", systemImage: "plus.circle")
                }
            }

            Section("Bottle Health & Preflight Diagnostics") {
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
                Button("Re-run Diagnostics") {
                    diagnosticChecks = GameDiagnostics.runBottleChecks(bottle: bottle, engine: appState.engine(for: bottle))
                }
            }

            Section("Maintenance") {
                HStack(spacing: 12) {
                    Button("Open Bottle Folder") {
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
