import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct EnginesAndLayersView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isD3DMDropTargeted = false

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
            AnvilMarkView(size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text("Anvil Forge Stack")
                    .font(.title2.weight(.semibold))
                Text("Self-contained open-source Wine engines and DirectX → Metal translation layers stored in Application Support.")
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
            .tint(appState.pendingUpdateCount > 0 ? AnvilTheme.ember : .accentColor)

            Button {
                appState.buildInitialSetupChecklist()
                appState.showSetupWizard = true
            } label: {
                Label("Quick Setup…", systemImage: "wand.and.stars")
            }
            Button {
                appState.importLocalEngine()
            } label: {
                Label("Import Local Wine…", systemImage: "folder.badge.plus")
            }
        }
    }

    // MARK: - Graphics Translation Layers

    private var graphicsLayersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Graphics Translation Layers")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                // D3DMetal (Streamlined Auto-Detect + Downloads Watcher + Drag-and-Drop Apple GPTK)
                layerCard(
                    title: "D3DMetal (Apple GPTK)",
                    badge: "DX11 & DX12 → Metal",
                    description: appState.isWatchingDownloadsForGPTK
                        ? "Watching ~/Downloads… As soon as Apple's Game Porting Toolkit DMG finishes downloading, Anvil will auto-import it!"
                        : "Apple's official DX12/11 + DLSS→MetalFX layer. Click Download & Auto-Import, or drag & drop a GPTK .dmg right onto this card.",
                    installedVersion: GraphicsLayerManager.shared.isD3DMetalInstalled
                        ? (appState.layers.d3dmetalVersion ?? "Installed")
                        : nil,
                    accent: AnvilTheme.ember
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let detected = appState.detectedGPTKDMG {
                            Button {
                                appState.importD3DMetalDMG(at: detected)
                            } label: {
                                Label("Auto-Import \(detected.lastPathComponent)", systemImage: "bolt.fill")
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
                                    appState.isWatchingDownloadsForGPTK ? "Watching Downloads…" : "Download & Auto-Import",
                                    systemImage: appState.isWatchingDownloadsForGPTK ? "eye.fill" : "safari.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appState.detectedGPTKDMG == nil ? AnvilTheme.ember : .secondary)
                            .controlSize(.small)
                            .disabled(appState.isBusy("d3dmetal"))

                            Button("Pick .dmg…") {
                                appState.importD3DMetalDMG()
                            }
                            .controlSize(.small)
                            .disabled(appState.isBusy("d3dmetal"))
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(AnvilTheme.ember, lineWidth: isD3DMDropTargeted ? 2 : 0)
                )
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

                // DXMT (3Shain/dxmt)
                layerCard(
                    title: "DXMT",
                    badge: "DX10 & DX11 → Metal",
                    description: "Open-source Metal-native Direct3D 11 translation layer (3Shain/dxmt). Same fast DX11 engine used in modern CrossOver.",
                    installedVersion: GraphicsLayerManager.shared.isDXMTInstalled
                        ? (appState.layers.dxmtVersion ?? "Installed")
                        : nil,
                    accent: .blue
                ) {
                    Button {
                        appState.installDXMT()
                    } label: {
                        Label(
                            GraphicsLayerManager.shared.isDXMTInstalled ? "Update DXMT" : "Install Latest DXMT",
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .controlSize(.small)
                    .disabled(appState.isBusy("dxmt"))
                }

                // DXVK + MoltenVK (Gcenx/DXVK-macOS)
                layerCard(
                    title: "DXVK + MoltenVK",
                    badge: "DX9–11 → Vulkan → Metal",
                    description: "Open-source DirectX to Vulkan translation (Gcenx/DXVK-macOS) with async shaders for older DX9, DX10, and DX11 games.",
                    installedVersion: GraphicsLayerManager.shared.isDXVKInstalled
                        ? (appState.layers.dxvkVersion ?? "Installed")
                        : nil,
                    accent: .teal
                ) {
                    Button {
                        appState.installDXVK()
                    } label: {
                        Label(
                            GraphicsLayerManager.shared.isDXVKInstalled ? "Update DXVK" : "Install DXVK",
                            systemImage: "arrow.down.circle.fill"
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
        badge: String,
        description: String,
        installedVersion: String?,
        accent: Color,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(badge)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(accent)
                }
                Spacer()
                if let ver = installedVersion {
                    StatusPill(text: ver, tint: .green, symbol: "checkmark.circle.fill")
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
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
    }

    // MARK: - Installed Wine Engines

    private var installedEnginesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Installed Wine Engines (\(appState.engines.count))")
                    .font(.headline)
                Spacer()
            }

            if appState.engines.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(AnvilTheme.ember)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Step 1: Install a Wine Engine")
                            .font(.callout.weight(.semibold))
                        Text("Download Wine Staging (macOS) or GPTK 3.0 Wine below to unlock bottle creation.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let rec = EngineCatalogItem.catalog.first {
                        Button(appState.isBusy(rec.id) ? "Installing…" : "Install \(rec.name)") {
                            appState.installEngine(rec)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AnvilTheme.ember)
                        .disabled(appState.isBusy(rec.id))
                    }
                }
                .padding(14)
                .background(AnvilTheme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.ember.opacity(0.25)))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(appState.engines.enumerated()), id: \.element.id) { idx, engine in
                        let isDefault = appState.defaultEngine?.id == engine.id
                        HStack(spacing: 12) {
                            Image(systemName: "cpu.fill")
                                .foregroundStyle(isDefault ? AnvilTheme.ember : .secondary)
                                .frame(width: 24)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(engine.name)
                                        .font(.callout.weight(.semibold))
                                    Text(engine.version)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                    if isDefault {
                                        StatusPill(text: "Default", tint: AnvilTheme.ember)
                                    }
                                    if engine.isImported {
                                        StatusPill(text: "Imported", tint: .blue)
                                    }
                                }
                                Text(engine.wineRootPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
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
            Text("Available Open-Source Engines")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(Array(EngineCatalogItem.catalog.enumerated()), id: \.element.id) { idx, item in
                    let alreadyInstalled = appState.engines.contains { $0.catalogID == item.id }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(item.name)
                                    .font(.callout.weight(.semibold))
                                StatusPill(text: item.badge, tint: item.recommended ? AnvilTheme.ember : .secondary)
                                if item.recommended {
                                    StatusPill(text: "Recommended", tint: .green)
                                }
                            }
                            Text(item.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Source: github.com/\(item.repoOwner)/\(item.repoName)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()

                        Button {
                            appState.installEngine(item)
                        } label: {
                            Label(appState.isBusy(item.id) ? "Installing…" : (alreadyInstalled ? "Reinstall" : "Download"), systemImage: "arrow.down.circle")
                        }
                        .controlSize(.small)
                        .disabled(appState.isBusy(item.id))
                        .buttonStyle(.borderedProminent)
                        .tint(item.recommended ? AnvilTheme.ember : .accentColor)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    if idx < EngineCatalogItem.catalog.count - 1 {
                        Divider()
                    }
                }
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
        }
    }

    // MARK: - Build Wine Directly from CodeWeavers CrossOver Source

    private var crossOverSourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compile Latest CrossOver Wine from Source")
                .font(.headline)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("CrossOver \(appState.crossOverPreflight?.latestVersion ?? "26.3.0") Public Source")
                                .font(.callout.weight(.semibold))
                            StatusPill(text: "CodeWeavers LGPL", tint: AnvilTheme.ember)
                        }
                        Text("Downloads CodeWeavers' latest open-source tarball directly from media.codeweavers.com and compiles a native WoW64 Wine engine locally on your Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        appState.buildCrossOverFromSource()
                    } label: {
                        Label(
                            appState.isBusy("crossover-source") ? "Building…" : "Build from Source",
                            systemImage: "hammer.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .controlSize(.small)
                    .disabled(appState.isBusy("crossover-source") || !(appState.crossOverPreflight?.isReadyToBuild ?? false))
                }

                if let pf = appState.crossOverPreflight {
                    HStack(spacing: 12) {
                        StatusPill(
                            text: String(format: "%.1f GB Free (15 GB req)", pf.freeDiskGB),
                            tint: pf.freeDiskGB >= CrossOverSourcePreflight.minimumDiskGB ? .green : .orange,
                            symbol: pf.freeDiskGB >= CrossOverSourcePreflight.minimumDiskGB ? "checkmark.circle.fill" : "externaldrive.badge.exclamationmark"
                        )
                        StatusPill(text: "mingw-w64", tint: pf.hasMingw ? .green : .orange, symbol: pf.hasMingw ? "checkmark" : "xmark")
                        StatusPill(text: "bison & flex", tint: (pf.hasBison && pf.hasFlex) ? .green : .orange, symbol: (pf.hasBison && pf.hasFlex) ? "checkmark" : "xmark")
                        StatusPill(text: "\(pf.cpuCores) Cores", tint: .secondary, symbol: "cpu")
                    }

                    if !pf.missingRequirements.isEmpty {
                        Text("Before building: " + pf.missingRequirements.joined(separator: " • "))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(14)
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
        }
    }
}
