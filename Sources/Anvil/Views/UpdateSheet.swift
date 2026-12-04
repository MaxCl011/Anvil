import SwiftUI
import AppKit

struct UpdateSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private var installableComponentCount: Int {
        appState.availableUpdates.filter(\.isInstallable).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 14) {
                AnvilMarkView(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Updates")
                        .font(.title2.weight(.semibold))
                    Text(statusSubtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isCheckingUpdates || appState.isInstallingUpdates || appState.isUpdatingApp {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            // Anvil Application Self-Update Card
            anvilAppUpdateCard

            // Engines & Graphics Layers List
            if appState.isCheckingUpdates && appState.availableUpdates.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Checking releases and local downloads…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(appState.availableUpdates.enumerated()), id: \.element.id) { idx, item in
                            updateRow(item)
                            if idx < appState.availableUpdates.count - 1 {
                                Divider()
                                    .padding(.leading, 46)
                            }
                        }
                    }
                    .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                }
                .frame(maxHeight: 280)
            }

            // Footer
            HStack(spacing: 10) {
                Button {
                    appState.checkForUpdates(openSheet: false)
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .disabled(appState.isCheckingUpdates || appState.isInstallingUpdates || appState.isUpdatingApp)

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if installableComponentCount > 0 {
                    Button {
                        appState.installAllAvailableUpdates()
                    } label: {
                        Label(
                            appState.isInstallingUpdates
                                ? "Installing…"
                                : "Update Layers (\(installableComponentCount))",
                            systemImage: "arrow.down.circle.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .disabled(appState.isInstallingUpdates || appState.isCheckingUpdates || appState.isUpdatingApp)
                }
            }
        }
        .padding(24)
        .frame(width: 600)
        .onAppear {
            if appState.availableUpdates.isEmpty && !appState.isCheckingUpdates {
                appState.checkForUpdates(openSheet: false)
            }
        }
    }

    private var anvilAppUpdateCard: some View {
        let currentVer = AppSelfUpdater.shared.currentAppVersion
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AnvilMarkView(size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Anvil App")
                            .font(.callout.weight(.semibold))
                        if let update = appState.appUpdate {
                            versionBadge(current: "v\(currentVer)", latest: "v\(update.version)", hasUpdate: true)
                        } else {
                            Text("v\(currentVer)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(appState.appUpdate != nil
                         ? "Downloads the latest GitHub release and replaces Anvil.app in place."
                         : "Up to date (checked github.com/\(AppSelfUpdater.repoOwner)/\(AppSelfUpdater.repoName))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 10)

                if let update = appState.appUpdate {
                    if appState.isUpdatingApp {
                        HStack(spacing: 6) {
                            if let p = appState.appUpdateProgress {
                                ProgressView(value: p)
                                    .tint(AnvilTheme.ember)
                                    .frame(width: 72)
                                Text("\(Int(p * 100))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    } else {
                        Button("Notes") {
                            NSWorkspace.shared.open(update.releasePageURL)
                        }
                        .controlSize(.small)

                        Button("Update & Relaunch") {
                            appState.installAppUpdate()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AnvilTheme.ember)
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                    }
                } else {
                    Text("Current")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
            }

            if let update = appState.appUpdate, !update.releaseNotes.isEmpty {
                Text(update.releaseNotes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(.leading, 44)
            }
        }
        .padding(14)
        .background(
            appState.appUpdate != nil ? AnvilTheme.ember.opacity(0.08) : AnvilTheme.surfaceCard,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(appState.appUpdate != nil ? AnvilTheme.ember.opacity(0.28) : AnvilTheme.subtleBorder)
        )
    }

    private var statusSubtitle: String {
        if appState.isUpdatingApp {
            return appState.appUpdateStatus.isEmpty ? "Updating Anvil…" : appState.appUpdateStatus
        }
        if appState.isCheckingUpdates {
            return "Checking Anvil app, Wine engines, Mullion, DXMT, DXVK, Winetricks, and Apple GPTK…"
        }
        if appState.isInstallingUpdates {
            return "Installing engine and layer updates…"
        }
        let total = installableComponentCount + (appState.appUpdate != nil ? 1 : 0)
        if total > 0 {
            return "\(total) update\(total == 1 ? "" : "s") ready to install."
        }
        return "Anvil, engines, and graphics layers are up to date."
    }

    private func updateRow(_ item: ComponentUpdateItem) -> some View {
        HStack(spacing: 12) {
            stateIcon(item.state)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.callout.weight(.medium))
                    versionBadge(current: item.currentVersion, latest: item.latestVersion, hasUpdate: item.isInstallable)
                }
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 12)

            rowAction(item)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func versionBadge(current: String, latest: String, hasUpdate: Bool) -> some View {
        if hasUpdate {
            HStack(spacing: 4) {
                Text(current)
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(latest)
                    .foregroundStyle(AnvilTheme.ember)
                    .fontWeight(.semibold)
            }
            .font(.caption.monospaced())
        } else {
            Text(current)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func rowAction(_ item: ComponentUpdateItem) -> some View {
        switch item.state {
        case .updating(let progress):
            if let progress {
                HStack(spacing: 6) {
                    ProgressView(value: progress)
                        .tint(AnvilTheme.ember)
                        .frame(width: 68)
                    Text("\(Int(progress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        case .updated:
            Text("Updated")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .upToDate:
            Text("Current")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .updateAvailable:
            Button("Install") {
                appState.installSingleUpdate(item.id)
            }
            .buttonStyle(.borderedProminent)
            .tint(AnvilTheme.ember)
            .controlSize(.small)
            .disabled(appState.isInstallingUpdates || appState.isUpdatingApp)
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
            .disabled(appState.isInstallingUpdates || appState.isUpdatingApp)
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
            Image(systemName: "arrow.up.right.circle")
                .foregroundStyle(.secondary)
        case .updating:
            ProgressView()
                .controlSize(.mini)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}
