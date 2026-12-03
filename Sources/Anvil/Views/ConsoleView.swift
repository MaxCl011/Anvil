import SwiftUI
import AppKit

struct ConsoleView: View {
    @EnvironmentObject private var appState: AppState
    @State private var searchText = ""
    @State private var selectedLevel: LogLevel? = nil
    @State private var autoScroll = true

    private var filteredEntries: [ConsoleEntry] {
        appState.consoleEntries.filter { entry in
            if let level = selectedLevel, entry.level != level { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return entry.message.lowercased().contains(q) || entry.source.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search Wine / Metal / DXMT logs…", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AnvilTheme.subtleBorder))

                Picker("Level", selection: $selectedLevel) {
                    Text("All Levels").tag(Optional<LogLevel>.none)
                    Divider()
                    ForEach(LogLevel.allCases) { level in
                        Text(level.rawValue).tag(Optional(level))
                    }
                }
                .frame(width: 120)

                Toggle("Auto-scroll", isOn: $autoScroll)
                    .toggleStyle(.checkbox)

                Button("Copy") {
                    let dump = filteredEntries.map {
                        "[\($0.timestamp.formatted(date: .omitted, time: .standard))] [\($0.level.rawValue)] [\($0.source)] \($0.message)"
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dump, forType: .string)
                }

                Button("Clear") {
                    appState.clearConsole()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filteredEntries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.timestamp.formatted(date: .omitted, time: .standard))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 68, alignment: .leading)

                                Text(entry.level.rawValue)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(color(for: entry.level))
                                    .frame(width: 38, alignment: .leading)

                                Text("[\(entry.source)]")
                                    .foregroundStyle(.secondary)

                                Text(entry.message)
                                    .textSelection(.enabled)
                                    .foregroundStyle(.primary)
                            }
                            .font(.system(size: 11.5, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: appState.consoleEntries.count) { _, _ in
                    if autoScroll, let last = filteredEntries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return .blue
        case .command: return AnvilTheme.ember
        case .stdout: return .primary
        case .stderr: return .red
        case .success: return .green
        case .warning: return .orange
        }
    }
}
