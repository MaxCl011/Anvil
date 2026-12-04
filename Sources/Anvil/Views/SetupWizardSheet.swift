import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum SetupPage: Int, CaseIterable, Identifiable {
    case welcome = 0
    case core = 1
    case d3dmetal = 2
    case ready = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .welcome: return "Welcome"
        case .core: return "Core Engine"
        case .d3dmetal: return "DirectX 12"
        case .ready: return "Ready"
        }
    }
}

struct SetupWizardSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var currentPage: SetupPage = .welcome
    @State private var isDropTargeted = false
    @State private var showCrossOverMigration = false
    @State private var showD3DMetalUpgradeGuide = false

    private var coreSteps: [SetupStepState] {
        appState.setupSteps.filter { $0.id != "d3dmetal" }
    }

    private var allCoreReady: Bool {
        !appState.engines.isEmpty
            && GraphicsLayerManager.shared.isMullionInstalled
            && GraphicsLayerManager.shared.isDXMTInstalled
            && GraphicsLayerManager.shared.isDXVKInstalled
    }

    private var coreProgress: Double {
        guard !coreSteps.isEmpty else { return allCoreReady ? 1.0 : 0.0 }
        let sum = coreSteps.reduce(0.0) { acc, step in
            switch step.status {
            case .done: return acc + 1.0
            case .running(let p): return acc + (p ?? 0.35)
            default: return acc
            }
        }
        return min(1.0, sum / Double(coreSteps.count))
    }

    var body: some View {
        VStack(spacing: 0) {
            stepHeaderBar
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 14)

            Divider()

            // Page body
            Group {
                switch currentPage {
                case .welcome:
                    welcomePage
                case .core:
                    coreInstallPage
                case .d3dmetal:
                    d3dmetalPage
                case .ready:
                    readyPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(24)

            Divider()

            footerBar
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(width: 590, height: 540)
        .sheet(isPresented: $showCrossOverMigration) {
            CrossOverMigrationSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $showD3DMetalUpgradeGuide) {
            D3DMetalUpgradeGuideSheet(targetBottleID: nil)
                .environmentObject(appState)
        }
        .onAppear {
            appState.refreshDetectedGPTKDMG()
            appState.refreshCrossOverCandidates()
            if appState.setupSteps.isEmpty {
                appState.buildInitialSetupChecklist()
            }
        }
    }

    // MARK: - Step Progress Header

    private var stepHeaderBar: some View {
        HStack(spacing: 8) {
            ForEach(SetupPage.allCases) { page in
                let isCurrent = page == currentPage
                let isCompleted = page.rawValue < currentPage.rawValue

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        currentPage = page
                    }
                } label: {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(isCurrent ? AnvilTheme.ember : (isCompleted ? Color.green : Color.primary.opacity(0.10)))
                                .frame(width: 20, height: 20)
                            if isCompleted {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                            } else {
                                Text("\(page.rawValue + 1)")
                                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(isCurrent ? .white : .secondary)
                            }
                        }

                        Text(page.label)
                            .font(.caption.weight(isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)

                if page != SetupPage.allCases.last {
                    Rectangle()
                        .fill(isCompleted ? Color.green.opacity(0.45) : AnvilTheme.subtleBorder)
                        .frame(height: 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Page 1: Welcome

    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AnvilMarkView(size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Anvil")
                        .font(.title2.weight(.semibold))
                    Text("Set up Wine and DirectX-to-Metal layers in a few quick steps.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if !appState.isRosettaInstalled {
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
                    Button("Install Rosetta") {
                        appState.installRosettaPrompt()
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(spacing: 0) {
                welcomeRow(
                    icon: "cpu",
                    title: "Core Engine & Free DirectX 9–12",
                    detail: "Installs Sikarugir Wine 10.0, Mullion (DX10–12), DXMT, DXVK, and Winetricks automatically."
                )
                Divider().padding(.leading, 46)
                welcomeRow(
                    icon: "bolt.shield.fill",
                    title: "Apple D3DMetal Performance Upgrade (Optional)",
                    detail: "Upgrade from Mullion to Apple's D3DMetal anytime for peak AAA DX12 FPS and full DLSS Frame Gen."
                )
                Divider().padding(.leading, 46)
                welcomeRow(
                    icon: "gamecontroller.fill",
                    title: "Install Game Launchers",
                    detail: "Finish directly on the Game Launchers tab to add Steam, Epic, Battle.net, and more."
                )
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))

            crossOverMigrateCallout

            Spacer()
        }
    }

    private var crossOverMigrateCallout: some View {
        let count = appState.crossOverCandidates.count
        return HStack(spacing: 12) {
            Image(systemName: "arrow.right.circle.fill")
                .font(.title3)
                .foregroundStyle(AnvilTheme.ember)
            VStack(alignment: .leading, spacing: 2) {
                Text(count > 0 ? "Found \(count) CrossOver Bottle\(count == 1 ? "" : "s")" : "Switching from CrossOver?")
                    .font(.callout.weight(.semibold))
                Text("Move existing bottles, games, saves, and settings with zero extra storage.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Migrate from CrossOver…") {
                showCrossOverMigration = true
            }
            .controlSize(.small)
        }
        .padding(12)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
    }

    private func welcomeRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AnvilTheme.ember)
                .frame(width: 24, height: 24)
                .background(AnvilTheme.ember.opacity(0.11), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Page 2: Core Engine & Open-Source Layers

    private var coreInstallPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Core Engine & Graphics Layers")
                        .font(.title3.weight(.semibold))
                    Text(appState.isRunningAutoSetup
                         ? "Downloading and verifying required components…"
                         : (allCoreReady ? "All core components are installed." : "Click Install to download missing components."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isRunningAutoSetup {
                    Text("\(Int(coreProgress * 100))%")
                        .font(.callout.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                } else if !allCoreReady {
                    Button("Install Missing") {
                        appState.runFirstLaunchAutoSetup()
                    }
                    .controlSize(.small)
                }
            }

            if appState.isRunningAutoSetup {
                ProgressView(value: coreProgress)
                    .tint(AnvilTheme.ember)
            }

            VStack(spacing: 0) {
                ForEach(Array(coreSteps.enumerated()), id: \.element.id) { idx, step in
                    HStack(spacing: 12) {
                        stepIcon(step.status)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conciseTitle(for: step))
                                .font(.callout.weight(.medium))
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 10)
                        stepAccessory(step.status)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if idx < coreSteps.count - 1 {
                        Divider().padding(.leading, 46)
                    }
                }
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))

            Spacer()
        }
    }

    // MARK: - Page 3: DirectX 12 & DLSS (Apple D3DMetal)

    private var d3dmetalPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Optional Upgrade: Apple D3DMetal")
                    .font(.title3.weight(.semibold))
                Text("Mullion is already being installed automatically for free DirectX 10–12 support. Upgrading to Apple's D3DMetal gives higher AAA DX12 performance, fewer glitches, and full DLSS Frame Generation.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if GraphicsLayerManager.shared.isD3DMetalInstalled {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple D3DMetal Installed")
                            .font(.callout.weight(.semibold))
                        Text("Version \(appState.layers.d3dmetalVersion ?? "Ready") — DirectX 12, Metal 4, DXR, and DLSS → MetalFX are unlocked.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(16)
                .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "square.stack.3d.up.fill")
                            .foregroundStyle(AnvilTheme.ember)
                        Text("Import Apple Game Porting Toolkit")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        if appState.isWatchingDownloadsForGPTK {
                            StatusPill(text: "Watching Downloads", tint: .blue, symbol: "eye")
                        }
                    }

                    if let dmg = appState.detectedGPTKDMG {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.zipper")
                                .foregroundStyle(AnvilTheme.ember)
                            Text("Found \(dmg.lastPathComponent) in Downloads.")
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(appState.isBusy("d3dmetal") ? "Importing…" : "Import Now") {
                                appState.importD3DMetalDMG(at: dmg)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AnvilTheme.ember)
                            .disabled(appState.isBusy("d3dmetal"))
                        }
                        .padding(10)
                        .background(AnvilTheme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Text("1. Click Download from Apple and sign in with your Apple Account.\n2. Save the Game Porting Toolkit .dmg to Downloads — Anvil imports it automatically.\nOr drag and drop the .dmg file right here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 10) {
                            Button {
                                appState.startGuidedGPTKDownload()
                            } label: {
                                Label(
                                    appState.isWatchingDownloadsForGPTK ? "Open Apple Downloads Again" : "Download from Apple",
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

                            Button("Step-by-Step Guide") {
                                showD3DMetalUpgradeGuide = true
                            }
                        }
                    }
                }
                .padding(16)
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

            Spacer()
        }
    }

    // MARK: - Page 4: Ready to Play → Game Launchers

    private var readyPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Ready to Play")
                    .font(.title2.weight(.semibold))
                Text("Next, pick a game launcher to install into its own preconfigured bottle.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            // Installed summary
            VStack(spacing: 0) {
                summaryRow(
                    title: "Wine Engine",
                    value: appState.defaultEngine.map { "\($0.name) (\($0.version))" } ?? (appState.isRunningAutoSetup ? "Installing…" : "Not installed"),
                    ok: !appState.engines.isEmpty
                )
                Divider().padding(.leading, 14)
                summaryRow(
                    title: "DirectX 10–12 (Mullion · Built-In)",
                    value: GraphicsLayerManager.shared.isMullionInstalled ? (appState.layers.mullionVersion ?? "Installed") : "Pending",
                    ok: GraphicsLayerManager.shared.isMullionInstalled
                )
                Divider().padding(.leading, 14)
                summaryRow(
                    title: "DirectX 10 & 11 (DXMT)",
                    value: GraphicsLayerManager.shared.isDXMTInstalled ? (appState.layers.dxmtVersion ?? "Installed") : "Pending",
                    ok: GraphicsLayerManager.shared.isDXMTInstalled
                )
                Divider().padding(.leading, 14)
                summaryRow(
                    title: "DirectX 9–11 (DXVK)",
                    value: GraphicsLayerManager.shared.isDXVKInstalled ? (appState.layers.dxvkVersion ?? "Installed") : "Pending",
                    ok: GraphicsLayerManager.shared.isDXVKInstalled
                )
                Divider().padding(.leading, 14)
                summaryRow(
                    title: "Apple D3DMetal (Optional Upgrade)",
                    value: GraphicsLayerManager.shared.isD3DMetalInstalled ? (appState.layers.d3dmetalVersion ?? "Installed") : "Using Mullion (upgrade anytime)",
                    ok: GraphicsLayerManager.shared.isD3DMetalInstalled
                )
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))

            // Preview row of real game launcher icons
            HStack(spacing: 12) {
                ForEach(LauncherRecipe.catalog) { launcher in
                    LauncherBrandIconView(launcherID: launcher.id, size: 36)
                        .help(launcher.name)
                }
                Spacer()
                Text("6 one-click launchers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)

            Spacer()
        }
    }

    private func summaryRow(title: String, value: String, ok: Bool) -> some View {
        HStack {
            Text(title)
                .font(.callout.weight(.medium))
            Spacer()
            HStack(spacing: 6) {
                Text(value)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(ok ? Color.green : Color.secondary)
                    .font(.caption)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Footer Navigation

    private var footerBar: some View {
        HStack(spacing: 10) {
            if currentPage != .welcome {
                Button("Back") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        currentPage = SetupPage(rawValue: currentPage.rawValue - 1) ?? .welcome
                    }
                }
            } else {
                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            Spacer()

            switch currentPage {
            case .welcome:
                Button("Continue") {
                    if !allCoreReady && !appState.isRunningAutoSetup {
                        appState.runFirstLaunchAutoSetup()
                    }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        currentPage = .core
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)

            case .core:
                Button(appState.isRunningAutoSetup ? "Continue While Installing" : "Continue") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        currentPage = .d3dmetal
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)

            case .d3dmetal:
                if !GraphicsLayerManager.shared.isD3DMetalInstalled {
                    Button("Skip for Now") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            currentPage = .ready
                        }
                    }
                }
                Button("Continue") {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        currentPage = .ready
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)

            case .ready:
                if !appState.crossOverCandidates.isEmpty {
                    Button("Migrate from CrossOver…") {
                        showCrossOverMigration = true
                    }
                }
                Button("Open Game Launchers") {
                    appState.selection = .launchers
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Helpers

    private func conciseTitle(for step: SetupStepState) -> String {
        switch step.id {
        case "wine", "engine": return "Wine Engine"
        case "mullion": return "Mullion (Free DirectX 10–12)"
        case "dxmt": return "DXMT (DirectX 10 & 11)"
        case "dxvk": return "DXVK (DirectX 9–11)"
        case "winetricks": return "Winetricks Runtimes"
        default: return step.title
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

    @ViewBuilder
    private func stepAccessory(_ status: SetupStepState.Status) -> some View {
        switch status {
        case .pending:
            Text("Pending")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .running(let progress):
            if let progress {
                HStack(spacing: 6) {
                    ProgressView(value: progress)
                        .tint(AnvilTheme.ember)
                        .frame(width: 72)
                    Text("\(Int(progress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        case .done:
            Text("Installed")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .needsAction:
            Text("Optional")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed:
            StatusPill(text: "Failed", tint: .red)
        }
    }

    @ViewBuilder
    private func stepIcon(_ status: SetupStepState.Status) -> some View {
        switch status {
        case .pending:
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        case .running:
            ProgressView()
                .controlSize(.mini)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .needsAction:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(AnvilTheme.ember)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
