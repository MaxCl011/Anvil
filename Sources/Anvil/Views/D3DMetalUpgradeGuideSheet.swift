import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Detailed, interactive step-by-step guide explaining why and how to upgrade from Mullion to Apple D3DMetal.
struct D3DMetalUpgradeGuideSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let targetBottleID: UUID?

    @State private var isDropTargeted = false

    private var targetBottle: Bottle? {
        guard let targetBottleID else { return nil }
        return appState.bottle(for: targetBottleID)
    }

    private var isD3DMetalInstalled: Bool {
        GraphicsLayerManager.shared.isD3DMetalInstalled
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    comparisonSection
                    interactiveImportCard
                    detailedStepsSection
                    tipsSection
                }
                .padding(24)
            }

            Divider()

            footerBar
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(width: 650, height: 640)
        .onAppear {
            appState.refreshDetectedGPTKDMG()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AnvilTheme.ember.opacity(0.14))
                    .frame(width: 44, height: 44)
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AnvilTheme.ember)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Upgrade from Mullion to Apple D3DMetal")
                        .font(.title3.weight(.semibold))
                    if isD3DMetalInstalled {
                        StatusPill(text: appState.layers.d3dmetalVersion ?? "Installed", tint: .green, symbol: "checkmark")
                    } else {
                        StatusPill(text: "Free Upgrade", tint: AnvilTheme.ember, symbol: "sparkles")
                    }
                }
                Text("Get higher AAA DirectX 12 performance, better stability, and full DLSS → MetalFX Frame Generation.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    // MARK: - Comparison

    private var comparisonSection: some View {
        HStack(alignment: .top, spacing: 12) {
            comparisonCard(
                title: "Mullion (Built-In)",
                badge: appState.layers.mullionVersion ?? "Open Source",
                badgeTint: .secondary,
                highlight: false,
                bullets: [
                    "Free open-source DX10, DX11 & DX12 → Metal installed automatically",
                    "Zero Apple sign-in needed — works right out of the box",
                    "Great for indie & many DX12 games, but newer/early-stage on some heavy AAA titles"
                ]
            )

            comparisonCard(
                title: "Apple D3DMetal (GPTK)",
                badge: "Best AAA DX12",
                badgeTint: AnvilTheme.ember,
                highlight: true,
                bullets: [
                    "Higher FPS & steadier frame pacing in demanding AAA DirectX 12 games",
                    "Apple's official Metal 4 pipeline with fewer shader & MSAA glitches",
                    "Full DLSS → MetalFX Upscaling + Frame Generation support",
                    "100% free with any regular Apple Account (no $99 Developer fee)"
                ]
            )
        }
    }

    private func comparisonCard(
        title: String,
        badge: String,
        badgeTint: Color,
        highlight: Bool,
        bullets: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.callout.weight(.semibold))
                Spacer()
                StatusPill(text: badge, tint: badgeTint)
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(bullets, id: \.self) { bullet in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: highlight ? "checkmark.circle.fill" : "circle.fill")
                            .font(.system(size: highlight ? 10 : 5))
                            .foregroundStyle(highlight ? AnvilTheme.ember : .secondary)
                            .padding(.top, highlight ? 3 : 5)
                        Text(bullet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            highlight ? AnvilTheme.ember.opacity(0.06) : AnvilTheme.surfaceCard,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(highlight ? AnvilTheme.ember.opacity(0.30) : AnvilTheme.subtleBorder)
        )
    }

    // MARK: - Live Import & Drop Zone

    private var interactiveImportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isD3DMetalInstalled {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple D3DMetal is Installed & Ready")
                            .font(.callout.weight(.semibold))
                        Text("Version \(appState.layers.d3dmetalVersion ?? "Ready") — Auto mode now automatically prefers D3DMetal over Mullion for DX12 games.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    if let bottle = targetBottle, bottle.graphicsBackend == .mullion {
                        Button("Switch '\(bottle.name)' to D3DMetal") {
                            var updated = bottle
                            updated.graphicsBackend = .d3dmetal
                            appState.updateBottle(updated)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AnvilTheme.ember)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.green.opacity(0.28)))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "arrow.down.doc.fill")
                            .foregroundStyle(AnvilTheme.ember)
                        Text("Quick Action — Download or Drop Apple's GPTK .dmg")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        if appState.isWatchingDownloadsForGPTK {
                            StatusPill(text: "Watching ~/Downloads", tint: .blue, symbol: "eye")
                        }
                    }

                    if let dmg = appState.detectedGPTKDMG {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.zipper")
                                .foregroundStyle(AnvilTheme.ember)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Detected \(dmg.lastPathComponent)")
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("Ready to extract and install Apple D3DMetal automatically.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(appState.isBusy("d3dmetal") ? "Importing…" : "Import Now") {
                                appState.importD3DMetalDMG(at: dmg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .disabled(appState.isBusy("d3dmetal"))
                        }
                        .padding(10)
                        .background(AnvilTheme.ember.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                appState.startGuidedGPTKDownload()
                            } label: {
                                Label(
                                    appState.isWatchingDownloadsForGPTK ? "Open Apple Downloads Again" : "Open Apple Developer Downloads",
                                    systemImage: "arrow.up.right.square"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .disabled(appState.isBusy("d3dmetal"))

                            Button("Choose .dmg…") {
                                appState.importD3DMetalDMG()
                            }
                            .disabled(appState.isBusy("d3dmetal"))

                            Spacer()

                            Text("or drag & drop .dmg here")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(14)
                .background(
                    (isDropTargeted ? AnvilTheme.ember.opacity(0.14) : AnvilTheme.surfaceCard),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? AnvilTheme.ember : AnvilTheme.elevatedBorder,
                            style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: isDropTargeted ? [] : [5, 4])
                        )
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDMGDrop(providers: providers)
                }
            }
        }
    }

    // MARK: - Detailed 5-Step Instructions

    private var detailedStepsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Step-by-Step Upgrade Instructions")
                .font(.headline)

            VStack(spacing: 0) {
                stepRow(
                    number: 1,
                    title: "Open Apple Developer Downloads",
                    detail: "Click \"Open Apple Developer Downloads\" above. Your browser will open directly to Apple's Game Porting Toolkit search results, and Anvil automatically starts watching your Downloads folder."
                )
                Divider().padding(.leading, 46)
                stepRow(
                    number: 2,
                    title: "Sign in with your regular Apple Account (100% Free)",
                    detail: "Sign in with the same Apple Account you use on your Mac or iPhone. If Apple asks you to accept the Apple Developer Agreement, click Agree — no credit card or paid $99 Developer Program membership is required."
                )
                Divider().padding(.leading, 46)
                stepRow(
                    number: 3,
                    title: "Download the newest Game Porting Toolkit .dmg",
                    detail: "Click the newest \"Game Porting Toolkit\" entry at the top of the list (for example, Game Porting Toolkit 3.0 or 4.0), expand \"View Details\", and click the .dmg download link (~150–400 MB). Save it to your Downloads folder."
                )
                Divider().padding(.leading, 46)
                stepRow(
                    number: 4,
                    title: "Automatic import into Anvil",
                    detail: "As soon as Safari or Chrome finishes saving the .dmg, Anvil automatically mounts it, extracts D3DMetal.framework and its Wine forwarders, and cleans up the mount. You can also drag the .dmg onto the box above or click \"Choose .dmg…\"."
                )
                Divider().padding(.leading, 46)
                stepRow(
                    number: 5,
                    title: "Switch your bottle (or leave it on Auto)",
                    detail: "Bottles set to Auto (Recommended) immediately upgrade DirectX 12 games from Mullion to Apple D3DMetal automatically. If you manually selected Mullion on a bottle, change its Graphics Layer to Auto or D3DMetal — then enable DLSS & Metal 4 in bottle settings for maximum FPS."
                )
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
        }
    }

    private func stepRow(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(AnvilTheme.ember.opacity(0.15))
                    .frame(width: 24, height: 24)
                Text("\(number)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(AnvilTheme.ember)
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Performance Tips

    private var tipsSection: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("Why doesn't Anvil download Apple D3DMetal automatically?")
                    .font(.caption.weight(.semibold))
                Text("Apple's Game Porting Toolkit license prohibits third-party redistribution, so Anvil automatically installs free open-source Mullion for out-of-the-box DirectX 12 and makes importing Apple's official .dmg a one-step upgrade.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if !isD3DMetalInstalled {
                Button {
                    appState.startGuidedGPTKDownload()
                } label: {
                    Label("Open Apple Downloads", systemImage: "arrow.up.right.square")
                }
                .disabled(appState.isBusy("d3dmetal"))
            }

            Spacer()

            Button("Done") {
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func handleDMGDrop(providers: [NSItemProvider]) -> Bool {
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
}
