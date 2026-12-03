import SwiftUI
import AppKit

struct ProgramEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let bottle: Bottle
    let existing: ProgramProfile?
    let onSave: (ProgramProfile) -> Void

    @State private var name: String = ""
    @State private var executablePath: String = ""
    @State private var arguments: String = ""
    @State private var iconSymbol: String = "gamecontroller.fill"
    @State private var graphicsOverride: GraphicsBackend? = nil
    @State private var envVars: [EnvVarItem] = []

    private let iconOptions = [
        "gamecontroller.fill",
        "flame.fill",
        "bolt.shield.fill",
        "sparkles",
        "terminal.fill",
        "macwindow",
        "star.fill",
        "cube.fill"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ExecutableIconView(
                    executablePath: executablePath,
                    fallbackSymbol: iconSymbol,
                    size: 40
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(existing == nil ? "Pin Program or Game" : "Edit Launch Profile")
                        .font(.title3.weight(.semibold))
                    Text("Uses the executable's embedded icon automatically when available.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Form {
                Section("Application") {
                    TextField("Display Name", text: $name, prompt: Text("e.g. Cyberpunk 2077"))

                    HStack {
                        TextField("Executable (.exe)", text: $executablePath, prompt: Text("/path/to/game.exe"))
                        Button("Browse…") {
                            chooseExe()
                        }
                    }

                    TextField("Launch Arguments", text: $arguments, prompt: Text("e.g. -dx12 -skipIntro"))

                    Picker("Icon", selection: $iconSymbol) {
                        ForEach(iconOptions, id: \.self) { symbol in
                            Label(symbol, systemImage: symbol).tag(symbol)
                        }
                    }
                }

                Section("Graphics Override") {
                    Picker("Graphics Layer", selection: $graphicsOverride) {
                        Text("Inherit Bottle Setting (\(bottle.graphicsBackend.displayName))")
                            .tag(Optional<GraphicsBackend>.none)
                        Divider()
                        ForEach(GraphicsBackend.allCases) { backend in
                            Text(backend.displayName).tag(Optional(backend))
                        }
                    }
                }

                Section("Per-Program Environment Variables") {
                    if envVars.isEmpty {
                        Text("No custom variables. Add overrides like DXMT_CONFIG or WINEDLLOVERRIDES.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach($envVars) { $item in
                            HStack(spacing: 8) {
                                Toggle("", isOn: $item.isEnabled)
                                    .labelsHidden()
                                TextField("KEY", text: $item.key)
                                    .font(.system(.body, design: .monospaced))
                                Text("=")
                                    .foregroundStyle(.secondary)
                                TextField("VALUE", text: $item.value)
                                    .font(.system(.body, design: .monospaced))
                                Button {
                                    envVars.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Button {
                        envVars.append(EnvVarItem(key: "", value: ""))
                    } label: {
                        Label("Add Variable", systemImage: "plus.circle")
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save Profile") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = cleanName.isEmpty
                        ? URL(fileURLWithPath: executablePath).deletingPathExtension().lastPathComponent
                        : cleanName
                    let profile = ProgramProfile(
                        id: existing?.id ?? UUID(),
                        name: finalName,
                        executablePath: executablePath.trimmingCharacters(in: .whitespacesAndNewlines),
                        arguments: arguments,
                        workingDirectory: existing?.workingDirectory,
                        iconSymbol: iconSymbol,
                        graphicsOverride: graphicsOverride,
                        customEnvVars: envVars.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty },
                        lastLaunchedAt: existing?.lastLaunchedAt
                    )
                    onSave(profile)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .keyboardShortcut(.defaultAction)
                .disabled(executablePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540, height: 500)
        .onAppear {
            if let existing {
                name = existing.name
                executablePath = existing.executablePath
                arguments = existing.arguments
                iconSymbol = existing.iconSymbol
                graphicsOverride = existing.graphicsOverride
                envVars = existing.customEnvVars
            }
        }
    }

    private func chooseExe() {
        let panel = NSOpenPanel()
        panel.title = "Select Windows Executable"
        panel.directoryURL = bottle.driveCURL
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            executablePath = url.path
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                name = url.deletingPathExtension().lastPathComponent
            }
        }
    }
}
