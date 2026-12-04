import SwiftUI

struct CreateBottleSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var windowsVersion: WindowsVersion = .win10
    @State private var selectedEngineID: UUID?
    @State private var graphicsBackend: GraphicsBackend = .auto
    @State private var syncMode: SyncMode = .msync
    @State private var showAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AnvilMarkView(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Bottle")
                        .font(.title3.weight(.semibold))
                    Text("Isolated Windows C: drive with its own graphics layer and settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if appState.engines.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Install a Wine engine first to create a bottle.")
                        .font(.callout)
                    Spacer()
                    Button("Quick Setup") {
                        dismiss()
                        appState.buildInitialSetupChecklist()
                        appState.showSetupWizard = true
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("Bottle Name", text: $name, prompt: Text("Steam, Cyberpunk 2077, Indie Games…"))
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Graphics Layer")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(GraphicsBackend.allCases) { backend in
                            let selected = graphicsBackend == backend
                            let available = GraphicsLayerManager.shared.isBackendAvailable(backend)
                            Button {
                                graphicsBackend = backend
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(backend.shortBadge)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Text(available ? backend.shortRole : "Not installed")
                                        .font(.system(size: 10))
                                        .foregroundStyle(available ? Color.secondary : Color.orange)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(
                                    selected ? AnvilTheme.ember.opacity(0.12) : AnvilTheme.surfaceCard,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(selected ? AnvilTheme.ember : AnvilTheme.subtleBorder, lineWidth: selected ? 1.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                DisclosureGroup("Engine & Windows Options", isExpanded: $showAdvanced) {
                    VStack(spacing: 10) {
                        HStack {
                            Text("Wine Engine")
                                .font(.callout)
                            Spacer()
                            Picker("", selection: $selectedEngineID) {
                                ForEach(appState.engines) { engine in
                                    Text("\(engine.name) (\(engine.version))").tag(Optional(engine.id))
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                            .disabled(appState.engines.isEmpty)
                        }

                        HStack {
                            Text("Windows Version")
                                .font(.callout)
                            Spacer()
                            Picker("", selection: $windowsVersion) {
                                ForEach(WindowsVersion.allCases) { ver in
                                    Text(ver.displayName).tag(ver)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        HStack {
                            Text("Sync Mode")
                                .font(.callout)
                            Spacer()
                            Picker("", selection: $syncMode) {
                                ForEach(SyncMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.callout.weight(.medium))
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Create Bottle") {
                    guard let engineID = selectedEngineID,
                          let engine = appState.engines.first(where: { $0.id == engineID }) else { return }
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    appState.createBottle(
                        name: trimmed.isEmpty ? "Gaming Bottle" : trimmed,
                        engine: engine,
                        windowsVersion: windowsVersion,
                        graphicsBackend: graphicsBackend,
                        syncMode: syncMode
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)
                .disabled(appState.engines.isEmpty || selectedEngineID == nil)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear {
            selectedEngineID = appState.defaultEngine?.id
            windowsVersion = appState.settings.defaultWindowsVersion
            graphicsBackend = appState.bestAvailableBackend(preferring: appState.settings.defaultGraphicsBackend)
            syncMode = appState.settings.defaultSyncMode
        }
    }
}
