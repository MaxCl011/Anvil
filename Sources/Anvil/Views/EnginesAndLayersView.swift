import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EnginesAndLayersView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isD3DMDropTargeted = false
    @State private var showSourceBuilder = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroIntro
                graphicsLayersSection
                installedEnginesSection
                engineCatalogSection
                crossOverSourceSection
            }
            .padding(22)
        }
        .onAppear {
            appState.refreshCrossOverPreflight()
            appState.refreshDetectedGPTKDMG()
        }
    }

    private var heroIntro: some View {
        HStack(spacing: 14) {
            AnvilMarkView(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Engines & Graphics Layers")
                    .font(.title2.weight(.semibold))
                Text("Manage Wine runtimes and DirectX-to-Metal translation layers.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                appState.checkForUpdates(openSheet: true)
            } label: {
                Label(
                    appState.pendingUpdateCount > 0 ? "Install Updates (\(appState.pendingUpdateCount))" : "Check for Updates",
                    systemImage: appState.pendingUpdateCount > 0 ? "arrow.down.circle.fill" : "arrow.clockwise"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)

            Button {
                appState.buildInitialSetupChecklist()
                appState.showSetupWizard = true
            } label: {
                Label("Quick Setup", systemImage: "wand.and.stars")
            }

            Menu {
                Button("Import Local Wine Engine…") {
                    appState.importLocalEngine()
                }
                Button("Import Apple GPTK .dmg…") {
                    appState.importD3DMetalDMG()
                }
                Divider()
                Button("Reveal Data Folder in Finder") {
                    NSWorkspace.shared.open(AnvilPaths.appSupportRoot)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    // MARK: - Graphics Translation Layers

    private var graphicsLayersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Graphics Layers")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                // D3DMetal (Apple GPTK)
                layerCard(
                    title: "Apple D3DMetal",
                    role: "DirectX 11 & 12 · DLSS → MetalFX",
                    description: appState.isWatchingDownloadsForGPTK
                        ? "Watching Downloads — Anvil will import Apple's GPTK .dmg as soon as the download completes."
                        : "Best for modern DirectX 12 titles and DLSS Frame Generation. Download from Apple or drop a .dmg here.",
                    installedVersion: GraphicsLayerManager.shared.isD3DMetalInstalled
                        ? (appState.layers.d3dmetalVersion ?? "Installed")
                        : nil,
                    highlightBorder: isD3DMDropTargeted
                ) {
                    VStack(alignment: .leading, spacing: 7) {
                        if let detected = appState.detectedGPTKDMG {
                            Button {
                                appState.importD3DMetalDMG(at: detected)
                            } label: {
                                Label("Import \(detected.lastPathComponent)", systemImage: "arrow.down.circle.fill")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .controlSize(.small)
                            .disabled(appState.isBusy("d3dmetal"))
                        }

                        HStack(spacing: 8) {
                            Button {
                                appState.startGuidedGPTKDownload()
                            } label: {
                                Label(
                                    appState.isWatchingDownloadsForGPTK ? "Watching Downloads…" : "Download from Apple",
                                    systemImage: appState.isWatchingDownloadsForGPTK ? "eye" : "arrow.up.right.square"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appState.detectedGPTKDMG == nil ? AnvilTheme.ember : .secondary)
                            .controlSize(.small)
                            .disabled(appState.isBusy("d3dmetal"))

                            Button("Choose .dmg…") {
                                appState.importD3DMetalDMG()
                            }
                            .controlSize(.small)
                            .disabled(appState.isBusy("d3dmetal"))

                            Button("Guide") {
                                appState.openD3DMetalUpgradeGuide()
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isD3DMDropTargeted) { providers in
                    guard let provider = providers.first else { return false }
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        guard let data = item as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil),
                              url.pathExtension.lowercased() == "dmg" else { return }
                        Task { @MainActor in
                            appState.importD3DMetalDMG(at: url)
                        }
                    }
                    return true
                }

                // Mullion (dttdrv/mullion)
                layerCard(
                    title: "Mullion",
                    role: "DirectX 10, 11 & 12 → Metal (Open Source)",
                    description: GraphicsLayerManager.shared.isD3DMetalInstalled
                        ? "Free open-source DX10/11/12 → Metal translation layer auto-installed and updated from dttdrv/mullion."
                        : "Free open-source DX10/11/12 → Metal installed automatically with zero Apple login. Upgrade to Apple D3DMetal for best AAA DX12 performance & Frame Gen.",
                    installedVersion: GraphicsLayerManager.shared.isMullionInstalled
                        ? (appState.layers.mullionVersion ?? "Installed")
                        : nil,
                    highlightBorder: false
                ) {
                    HStack(spacing: 8) {
                        Button {
                            appState.installMullion()
                        } label: {
                            Label(
                                appState.isBusy("mullion")
                                    ? "Installing…"
                                    : (GraphicsLayerManager.shared.isMullionInstalled ? "Update Mullion" : "Install Mullion"),
                                systemImage: "arrow.down.circle"
                            )
                        }
                        .controlSize(.small)
                        .disabled(appState.isBusy("mullion"))

                        if !GraphicsLayerManager.shared.isD3DMetalInstalled {
                            Button("Upgrade to D3DMetal…") {
                                appState.openD3DMetalUpgradeGuide()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .controlSize(.small)
                        }
                    }
                }

                // DXMT (3Shain/dxmt)
                layerCard(
                    title: "DXMT",
                    role: "DirectX 10 & 11 → Metal",
                    description: "Fast open-source Metal translation for DX10/DX11 and Unity games with MetalFX spatial scaling.",
                    installedVersion: GraphicsLayerManager.shared.isDXMTInstalled
                        ? (appState.layers.dxmtVersion ?? "Installed")
                        : nil,
                    highlightBorder: false
                ) {
                    Button {
                        appState.installDXMT()
                    } label: {
                        Label(
                            appState.isBusy("dxmt")
                                ? "Installing…"
                                : (GraphicsLayerManager.shared.isDXMTInstalled ? "Update DXMT" : "Install DXMT"),
                            systemImage: "arrow.down.circle"
                        )
                    }
                    .controlSize(.small)
                    .disabled(appState.isBusy("dxmt"))
                }

                // DXVK + MoltenVK
                layerCard(
                    title: "DXVK + MoltenVK",
                    role: "DirectX 9–11 → Vulkan → Metal",
                    description: "Mature open-source translation with async shader compilation for older DirectX 9–11 titles.",
                    installedVersion: GraphicsLayerManager.shared.isDXVKInstalled
                        ? (appState.layers.dxvkVersion ?? "Installed")
                        : nil,
                    highlightBorder: false
                ) {
                    Button {
                        appState.installDXVK()
                    } label: {
                        Label(
                            appState.isBusy("dxvk")
                                ? "Installing…"
                                : (GraphicsLayerManager.shared.isDXVKInstalled ? "Update DXVK" : "Install DXVK"),
                            systemImage: "arrow.down.circle"
                        )
                    }
                    .controlSize(.small)
                    .disabled(appState.isBusy("dxvk"))
                }
            }
        }
    }

    private func layerCard<Actions: View>(
        title: String,
        role: String,
        description: String,
        installedVersion: String?,
        highlightBorder: Bool,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(role)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let ver = installedVersion {
                    StatusPill(text: ver, tint: .green, symbol: "checkmark")
                } else {
                    StatusPill(text: "Not Installed", tint: .secondary)
                }
            }

            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)
            actions()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    highlightBorder ? AnvilTheme.ember : AnvilTheme.subtleBorder,
                    lineWidth: highlightBorder ? 1.5 : 1
                )
        )
    }

    // MARK: - Installed Wine Engines

    private var installedEnginesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Installed Engines")
                .font(.headline)

            if appState.engines.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(AnvilTheme.ember)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No Wine Engine Installed")
                            .font(.callout.weight(.semibold))
                        Text("Install the recommended engine below or run Quick Setup to get started.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let rec = EngineCatalogItem.catalog.first {
                        Button(appState.isBusy(rec.id) ? "Installing…" : "Install \(rec.badge)") {
                            appState.installEngine(rec)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AnvilTheme.ember)
                        .disabled(appState.isBusy(rec.id))
                    }
                }
                .padding(14)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(appState.engines.enumerated()), id: \.element.id) { idx, engine in
                        let isDefault = appState.defaultEngine?.id == engine.id
                        HStack(spacing: 12) {
                            Image(systemName: "cpu")
                                .foregroundStyle(isDefault ? AnvilTheme.ember : .secondary)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(engine.name)
                                        .font(.callout.weight(.medium))
                                    Text(engine.version)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                    if isDefault {
                                        StatusPill(text: "Default", tint: AnvilTheme.ember)
                                    }
                                    if engine.isImported {
                                        StatusPill(text: "Imported", tint: .secondary)
                                    }
                                }
                                Text(engine.wineRootPath)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            if !isDefault {
                                Button("Set Default") {
                                    appState.setDefaultEngine(engine)
                                }
                                .controlSize(.small)
                            }

                            Button(role: .destructive) {
                                appState.deleteEngine(engine)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .controlSize(.small)
                            .help("Remove engine")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        if idx < appState.engines.count - 1 {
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

    // MARK: - Downloadable Engine Catalog

    private var engineCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Available Engines")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(Array(EngineCatalogItem.catalog.enumerated()), id: \.element.id) { idx, item in
                    let alreadyInstalled = appState.engines.contains { $0.catalogID == item.id }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(item.name)
                                    .font(.callout.weight(.medium))
                                if item.recommended {
                                    StatusPill(text: "Recommended", tint: AnvilTheme.ember)
                                }
                            }
                            Text(item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("github.com/\(item.repoOwner)/\(item.repoName)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }

                        Spacer(minLength: 12)

                        if item.recommended && !alreadyInstalled {
                            Button {
                                appState.installEngine(item)
                            } label: {
                                Text(appState.isBusy(item.id) ? "Installing…" : "Download")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .controlSize(.small)
                            .disabled(appState.isBusy(item.id))
                        } else {
                            Button {
                                appState.installEngine(item)
                            } label: {
                                Text(appState.isBusy(item.id) ? "Installing…" : (alreadyInstalled ? "Reinstall" : "Download"))
                            }
                            .controlSize(.small)
                            .disabled(appState.isBusy(item.id))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    if idx < EngineCatalogItem.catalog.count - 1 {
                        Divider()
                            .padding(.leading, 14)
                    }
                }
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
        }
    }

    // MARK: - Build Wine Directly from CodeWeavers CrossOver Source (Progressive Disclosure)

    private var crossOverSourceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: $showSourceBuilder) {
                VStack(alignment: .leading, spacing: 12) {
                    Divider()

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("CrossOver \(appState.crossOverPreflight?.latestVersion ?? "26.3.0") LGPL Source")
                                .font(.callout.weight(.semibold))
                            Text("Compiles CodeWeavers' latest public source tarball locally on your Mac. Requires 15 GB free space and Homebrew build tools.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            appState.buildCrossOverFromSource()
                        } label: {
                            Label(
                                appState.isBusy("crossover-source") ? "Building…" : "Build from Source",
                                systemImage: "hammer"
                            )
                        }
                        .controlSize(.small)
                        .disabled(appState.isBusy("crossover-source") || !(appState.crossOverPreflight?.isReadyToBuild ?? false))
                    }
                    .padding(.horizontal, 14)

                    if let pf = appState.crossOverPreflight {
                        HStack(spacing: 10) {
                            StatusPill(
                                text: String(format: "%.1f GB free (15 GB req)", pf.freeDiskGB),
                                tint: pf.freeDiskGB >= CrossOverSourcePreflight.minimumDiskGB ? .green : .orange
                            )
                            StatusPill(text: "mingw-w64", tint: pf.hasMingw ? .green : .orange, symbol: pf.hasMingw ? "checkmark" : "xmark")
                            StatusPill(text: "bison & flex", tint: (pf.hasBison && pf.hasFlex) ? .green : .orange, symbol: (pf.hasBison && pf.hasFlex) ? "checkmark" : "xmark")
                            StatusPill(text: "\(pf.cpuCores) cores", tint: .secondary)
                        }
                        .padding(.horizontal, 14)

                        if !pf.missingRequirements.isEmpty {
                            Text("Requirements: " + pf.missingRequirements.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 14)
                        }
                    }
                }
                .padding(.bottom, 14)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Build CrossOver from Source (Advanced)")
                            .font(.callout.weight(.medium))
                        Text("Optional local compilation from CodeWeavers' public source archive.")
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
                        showSourceBuilder.toggle()
                    }
                }
            }
        }
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
    }
}
