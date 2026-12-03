import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SetupWizardSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AnvilMarkView(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anvil Quick Setup")
                        .font(.title2.weight(.semibold))
                    Text("Automatically installs WineCX 26.3 (CrossOver 26.3), DXMT, DXVK, Winetricks, and streamlines Apple D3DMetal.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isRunningAutoSetup {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(appState.setupSteps.enumerated()), id: \.element.id) { idx, step in
                    HStack(spacing: 12) {
                        stepIcon(step.status)
                            .frame(width: 22)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .font(.callout.weight(.semibold))
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer()

                        if case .running(let progress) = step.status {
                            if let progress {
                                ProgressView(value: progress)
                                    .frame(width: 90)
                            } else {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        } else if case .done = step.status {
                            StatusPill(text: "Ready", tint: .green)
                        } else if case .needsAction = step.status {
                            StatusPill(text: "Optional", tint: AnvilTheme.ember)
                        } else if case .failed = step.status {
                            StatusPill(text: "Failed", tint: .red)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if idx < appState.setupSteps.count - 1 {
                        Divider()
                    }
                }
            }
            .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))

            // Streamlined D3DMetal / Apple GPTK drop-and-watch box
            if !GraphicsLayerManager.shared.isD3DMetalInstalled {
                d3dmetalQuickBox
            }

            HStack {
                if !appState.isRunningAutoSetup {
                    Button("Re-run Auto Setup") {
                        appState.runFirstLaunchAutoSetup()
                    }
                }
                Spacer()
                Button(appState.isRunningAutoSetup ? "Continue in Background" : "Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 580)
        .onAppear {
            appState.refreshDetectedGPTKDMG()
            if appState.setupSteps.isEmpty {
                appState.buildInitialSetupChecklist()
            }
        }
    }

    private var d3dmetalQuickBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(AnvilTheme.ember)
                Text("Unlock DirectX 12 & DLSS Frame Gen (Apple D3DMetal)")
                    .font(.callout.weight(.semibold))
                Spacer()
                if appState.isWatchingDownloadsForGPTK {
                    StatusPill(text: "Watching Downloads…", tint: .blue, symbol: "eye.fill")
                }
            }

            if let dmg = appState.detectedGPTKDMG {
                HStack {
                    Text("Found \(dmg.lastPathComponent) in your Downloads!")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Auto-Import Now") {
                        appState.importD3DMetalDMG(at: dmg)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .controlSize(.small)
                    .disabled(appState.isBusy("d3dmetal"))
                }
            } else {
                Text("Click Download from Apple below — Anvil will watch ~/Downloads and auto-import the DMG the moment it finishes downloading, or drag & drop the .dmg right here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button {
                        appState.startGuidedGPTKDownload()
                    } label: {
                        Label("Download from Apple & Auto-Import", systemImage: "safari.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .controlSize(.small)

                    Button("Choose .dmg…") {
                        appState.importD3DMetalDMG()
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .background(
            (isDropTargeted ? AnvilTheme.ember.opacity(0.16) : AnvilTheme.ember.opacity(0.07)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? AnvilTheme.ember : AnvilTheme.ember.opacity(0.28),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [6, 4])
                )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDMGDrop(providers: providers)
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
    private func stepIcon(_ status: SetupStepState.Status) -> some View {
        switch status {
        case .pending:
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
        case .running:
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(AnvilTheme.ember)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .needsAction:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(AnvilTheme.ember)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
