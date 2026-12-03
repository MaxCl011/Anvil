import SwiftUI

struct UpdateSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private var installableCount: Int {
        appState.availableUpdates.filter(\.isInstallable).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AnvilMarkView(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Anvil Updates")
                        .font(.title2.weight(.semibold))
                    Text(statusSubtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isCheckingUpdates || appState.isInstallingUpdates {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if appState.isCheckingUpdates && appState.availableUpdates.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Checking GitHub releases and local Downloads for updates…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(appState.availableUpdates.enumerated()), id: \.element.id) { idx, item in
                            updateRow(item)
                            if idx < appState.availableUpdates.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                }
                .frame(maxHeight: 340)
            }

            HStack(spacing: 10) {
                Button {
                    appState.checkForUpdates(openSheet: false)
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isCheckingUpdates || appState.isInstallingUpdates)

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if installableCount > 0 {
                    Button {
                        appState.installAllAvailableUpdates()
                    } label: {
                        Label(
                            appState.isInstallingUpdates
                                ? "Installing Updates…"
                                : "Install Updates (\(installableCount))",
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .keyboardShortcut(.defaultAction)
                    .disabled(appState.isInstallingUpdates || appState.isCheckingUpdates)
                }
            }
        }
        .padding(22)
        .frame(width: 610)
        .onAppear {
            if appState.availableUpdates.isEmpty && !appState.isCheckingUpdates {
                appState.checkForUpdates(openSheet: false)
            }
        }
    }

    private var statusSubtitle: String {
        if appState.isCheckingUpdates {
            return "Checking Wine engines, DXMT, DXVK, Winetricks, and Apple GPTK…"
        }
        if appState.isInstallingUpdates {
            return "Installing updates in the background…"
        }
        if installableCount > 0 {
            return "\(installableCount) update\(installableCount == 1 ? "" : "s") ready to install."
        }
        return "All open-source engines and graphics layers are up to date."
    }

    private func updateRow(_ item: ComponentUpdateItem) -> some View {
        HStack(spacing: 12) {
            stateIcon(item.state)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.callout.weight(.semibold))
                    Text("\(item.currentVersion) → \(item.latestVersion)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            rowAction(item)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func rowAction(_ item: ComponentUpdateItem) -> some View {
        switch item.state {
        case .updating(let progress):
            if let progress {
                ProgressView(value: progress)
                    .frame(width: 80)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        case .updated:
            StatusPill(text: "Updated", tint: .green, symbol: "checkmark")
        case .upToDate:
            StatusPill(text: "Up to Date", tint: .green, symbol: "checkmark")
        case .updateAvailable:
            Button("Install") {
                appState.installSingleUpdate(item.id)
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
            .disabled(appState.isInstallingUpdates)
        case .manualCheck:
            Button(appState.isWatchingDownloadsForGPTK ? "Watching…" : "Check Apple") {
                appState.startGuidedGPTKDownload()
            }
            .controlSize(.small)
        case .failed:
            Button("Retry") {
                appState.installSingleUpdate(item.id)
            }
            .controlSize(.small)
            .disabled(appState.isInstallingUpdates)
        }
    }

    @ViewBuilder
    private func stateIcon(_ state: ComponentUpdateItem.State) -> some View {
        switch state {
        case .upToDate, .updated:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .updateAvailable:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(AnvilTheme.ember)
        case .manualCheck:
            Image(systemName: "safari.fill")
                .foregroundStyle(.blue)
        case .updating:
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(AnvilTheme.ember)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
