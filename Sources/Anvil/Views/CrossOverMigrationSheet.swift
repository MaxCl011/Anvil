import SwiftUI

struct CrossOverMigrationSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: Set<String> = []
    @State private var migratedCount: Int? = nil

    private var selectedCandidates: [CrossOverBottleCandidate] {
        appState.crossOverCandidates.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 14) {
                AnvilMarkView(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Migrate from CrossOver")
                        .font(.title2.weight(.semibold))
                    Text("Move bottles, games, saves, shortcuts, and settings directly into Anvil.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isMigratingCrossOver {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            // Zero-copy physical move notice
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .foregroundStyle(AnvilTheme.ember)
                    .padding(.top, 1)
                Text("Anvil moves each bottle folder directly instead of copying, so migration uses zero extra disk space and keeps every installed game and save file intact. Make sure CrossOver is closed before migrating.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(AnvilTheme.ember.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.ember.opacity(0.22)))

            if let count = migratedCount, appState.crossOverCandidates.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.green)
                    Text("Migrated \(count) Bottle\(count == 1 ? "" : "s")")
                        .font(.headline)
                    Text("Your games, saves, shortcuts, and bottle settings are now ready in Anvil.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 170)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
            } else if appState.crossOverCandidates.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No CrossOver Bottles Found")
                        .font(.headline)
                    Text("Checked ~/Library/Application Support/CrossOver/Bottles")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 170)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Found \(appState.crossOverCandidates.count) Bottle\(appState.crossOverCandidates.count == 1 ? "" : "s")")
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Button(selectedIDs.count == appState.crossOverCandidates.count ? "Deselect All" : "Select All") {
                            if selectedIDs.count == appState.crossOverCandidates.count {
                                selectedIDs.removeAll()
                            } else {
                                selectedIDs = Set(appState.crossOverCandidates.map(\.id))
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AnvilTheme.ember)
                    }

                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(appState.crossOverCandidates.enumerated()), id: \.element.id) { idx, bottle in
                                candidateRow(bottle)
                                if idx < appState.crossOverCandidates.count - 1 {
                                    Divider()
                                        .padding(.leading, 40)
                                }
                            }
                        }
                        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                    }
                    .frame(maxHeight: 240)
                }
            }

            // Footer
            HStack {
                Button("Refresh") {
                    appState.refreshCrossOverCandidates()
                    selectedIDs = Set(appState.crossOverCandidates.map(\.id))
                }
                .disabled(appState.isMigratingCrossOver)

                Spacer()

                Button(migratedCount != nil && appState.crossOverCandidates.isEmpty ? "Done" : "Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                if !appState.crossOverCandidates.isEmpty {
                    Button {
                        appState.migrateCrossOverBottles(selectedCandidates) { count in
                            migratedCount = (migratedCount ?? 0) + count
                            selectedIDs = Set(appState.crossOverCandidates.map(\.id))
                            if appState.crossOverCandidates.isEmpty {
                                // Let user see confirmation or dismiss cleanly
                            }
                        }
                    } label: {
                        Text(appState.isMigratingCrossOver
                             ? "Moving Bottles…"
                             : "Move \(selectedCandidates.count) Bottle\(selectedCandidates.count == 1 ? "" : "s")")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AnvilTheme.ember)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedCandidates.isEmpty || appState.isMigratingCrossOver)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear {
            appState.refreshCrossOverCandidates()
            selectedIDs = Set(appState.crossOverCandidates.map(\.id))
        }
    }

    private func candidateRow(_ item: CrossOverBottleCandidate) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        var tags: [String] = [item.windowsVersion.shortName]
        if item.graphicsBackend != .auto { tags.append(item.graphicsBackend.shortBadge) }
        if item.syncMode == .msync { tags.append("MSync") }
        if item.metalFX { tags.append("DLSS") }
        if item.shortcutCount > 0 { tags.append("\(item.shortcutCount) shortcut\(item.shortcutCount == 1 ? "" : "s")") }
        if item.hasCrossOverSaves { tags.append("Saves") }

        return Button {
            if isSelected {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isSelected ? AnvilTheme.ember : Color.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(tags.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
