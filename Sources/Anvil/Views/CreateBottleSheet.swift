import SwiftUI

struct CreateBottleSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var windowsVersion: WindowsVersion = .win10
    @State private var selectedEngineID: UUID?
    @State private var graphicsBackend: GraphicsBackend = .auto
    @State private var syncMode: SyncMode = .msync

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                AnvilMarkView(size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Create New Bottle")
                        .font(.title3.weight(.semibold))
                    Text("Each bottle is an isolated Windows C: drive with its own graphics and performance profile.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if appState.engines.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("No Wine Engine Installed", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout.weight(.semibold))
                    Text("Install Wine Staging (macOS) or GPTK 3.0 Wine in Engines & Layers before creating a bottle.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            Form {
                TextField("Bottle Name", text: $name, prompt: Text("e.g. Steam Games, Cyberpunk 2077"))

                Picker("Windows Version", selection: $windowsVersion) {
                    ForEach(WindowsVersion.allCases) { ver in
                        Text(ver.displayName).tag(ver)
                    }
                }

                Picker("Wine Engine", selection: $selectedEngineID) {
                    ForEach(appState.engines) { engine in
                        Text("\(engine.name) (\(engine.version))").tag(Optional(engine.id))
                    }
                }
                .disabled(appState.engines.isEmpty)

                Picker("Graphics Layer", selection: $graphicsBackend) {
                    ForEach(GraphicsBackend.allCases) { backend in
                        let available = GraphicsLayerManager.shared.isBackendAvailable(backend)
                        Text(available ? backend.displayName : "\(backend.displayName) (Not installed yet)")
                            .tag(backend)
                    }
                }

                Picker("Synchronization", selection: $syncMode) {
                    ForEach(SyncMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if appState.engines.isEmpty {
                    Button("Open Engines & Layers") {
                        appState.selection = .enginesAndLayers
                        dismiss()
                    }
                }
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
        .padding(20)
        .frame(width: 480)
        .onAppear {
            selectedEngineID = appState.defaultEngine?.id
            windowsVersion = appState.settings.defaultWindowsVersion
            graphicsBackend = appState.bestAvailableBackend(preferring: appState.settings.defaultGraphicsBackend)
            syncMode = appState.settings.defaultSyncMode
        }
    }
}
