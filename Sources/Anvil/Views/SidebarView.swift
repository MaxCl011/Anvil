import SwiftUI
import AppKit

struct SidebarView: View {
    @EnvironmentObject private var appState: AppState
    @State private var bottleToDelete: Bottle?

    var body: some View {
        VStack(spacing: 0) {
            // Subtle brand header anchored in the sidebar
            HStack(spacing: 9) {
                AnvilMarkView(size: 24)
                Text("Anvil")
                    .font(.headline.weight(.semibold))
                Spacer()
                if appState.hasRunningApps {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("Running")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .help("Windows applications are currently active")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            List(selection: $appState.selection) {
                Section("Bottles") {
                    if appState.bottles.isEmpty {
                        Button {
                            appState.showCreateBottleSheet = true
                        } label: {
                            Label("New Bottle…", systemImage: "plus.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                    } else {
                        ForEach(appState.bottles) { bottle in
                            bottleRow(bottle)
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
                                    Button("Kill Bottle Processes") {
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
                    Label("Game Launchers", systemImage: "gamecontroller")
                        .tag(SidebarSelection.launchers)

                    HStack {
                        Label("Engines & Layers", systemImage: "square.stack.3d.up")
                        Spacer()
                        if appState.pendingUpdateCount > 0 {
                            Text("\(appState.pendingUpdateCount)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(AnvilTheme.ember, in: Capsule())
                        }
                    }
                    .tag(SidebarSelection.enginesAndLayers)

                    if appState.settings.interfaceMode == .advanced || appState.selection == .console {
                        HStack {
                            Label("Console", systemImage: "terminal")
                            Spacer()
                            if !appState.consoleEntries.isEmpty {
                                Text("\(appState.consoleEntries.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                        }
                        .tag(SidebarSelection.console)
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 236, max: 290)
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

    private func bottleRow(_ bottle: Bottle) -> some View {
        let engine = appState.engine(for: bottle)
        let resolved = GraphicsLayerManager.shared.resolveBackend(bottle.graphicsBackend, forEngine: engine)
        let layerLabel = bottle.graphicsBackend == .auto
            ? "Auto · \(resolved.shortBadge)"
            : bottle.graphicsBackend.shortBadge

        return HStack(spacing: 9) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 13))
                .foregroundStyle(AnvilTheme.ember)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(bottle.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(layerLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
