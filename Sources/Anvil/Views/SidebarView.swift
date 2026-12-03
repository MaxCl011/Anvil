import SwiftUI
import AppKit

struct SidebarView: View {
    @EnvironmentObject private var appState: AppState
    @State private var bottleToDelete: Bottle?

    var body: some View {
        List(selection: $appState.selection) {
            Section("Bottles") {
                if appState.bottles.isEmpty {
                    Text("No bottles yet")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(appState.bottles) { bottle in
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox.fill")
                                .foregroundStyle(AnvilTheme.ember)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(bottle.name)
                                    .lineLimit(1)
                                Text("\(bottle.windowsVersion.shortName) • \(bottle.graphicsBackend.shortBadge)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(SidebarSelection.bottle(bottle.id))
                        .contextMenu {
                            Button("Run Executable…") {
                                appState.runExecutablePicker(in: bottle)
                            }
                            Button("Open C: Drive in Finder") {
                                NSWorkspace.shared.open(bottle.driveCURL)
                            }
                            Divider()
                            Button("Clone Bottle") {
                                appState.cloneBottle(bottle)
                            }
                            Button("Kill Wine Processes") {
                                appState.killWineServer(in: bottle)
                            }
                            Divider()
                            Button("Delete Bottle…", role: .destructive) {
                                bottleToDelete = bottle
                            }
                        }
                    }
                }
            }

            Section("Forge") {
                Label("Engines & Layers", systemImage: "cpu")
                    .tag(SidebarSelection.enginesAndLayers)

                Label("Game Launchers", systemImage: "gamecontroller")
                    .tag(SidebarSelection.launchers)

                HStack {
                    Label("Live Console", systemImage: "terminal")
                    Spacer()
                    if !appState.consoleEntries.isEmpty {
                        Text("\(appState.consoleEntries.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .tag(SidebarSelection.console)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 205, ideal: 235, max: 290)
        .confirmationDialog(
            "Delete \"\(bottleToDelete?.name ?? "")\"?",
            isPresented: Binding(
                get: { bottleToDelete != nil },
                set: { if !$0 { bottleToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Bottle and Files", role: .destructive) {
                if let target = bottleToDelete {
                    appState.deleteBottle(target)
                }
                bottleToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                bottleToDelete = nil
            }
        } message: {
            Text("This permanently deletes the bottle's Windows C: drive and all installed games inside it.")
        }
    }
}
