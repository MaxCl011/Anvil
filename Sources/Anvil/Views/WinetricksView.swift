import SwiftUI

struct WinetricksView: View {
    @EnvironmentObject private var appState: AppState
    let bottle: Bottle

    @State private var searchText = ""
    @State private var customVerb = ""

    private var filteredVerbs: [WinetricksVerb] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return WinetricksVerb.curated }
        return WinetricksVerb.curated.filter {
            $0.id.lowercased().contains(q)
                || $0.name.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter gaming runtimes (e.g. vcrun2022, d3dcompiler_47)…", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AnvilTheme.subtleBorder))

                Divider().frame(height: 22)

                TextField("Custom verb…", text: $customVerb)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)

                Button("Run Verb") {
                    let v = customVerb.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !v.isEmpty else { return }
                    appState.runWinetricksVerb(v, in: bottle)
                    customVerb = ""
                }
                .disabled(customVerb.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(WinetricksVerb.Category.allCases) { category in
                        let items = filteredVerbs.filter { $0.category == category }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(category.rawValue)
                                    .font(.headline)

                                VStack(spacing: 0) {
                                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, verb in
                                        let installed = bottle.installedVerbs.contains(verb.id)
                                        HStack(spacing: 12) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 8) {
                                                    Text(verb.name)
                                                        .font(.callout.weight(.semibold))
                                                    Text(verb.id)
                                                        .font(.caption.monospaced())
                                                        .foregroundStyle(.secondary)
                                                    if installed {
                                                        StatusPill(text: "Installed", tint: .green, symbol: "checkmark")
                                                    }
                                                }
                                                Text(verb.description)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Button(installed ? "Reinstall" : "Install") {
                                                appState.runWinetricksVerb(verb.id, in: bottle)
                                            }
                                            .controlSize(.small)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)

                                        if idx < items.count - 1 {
                                            Divider()
                                        }
                                    }
                                }
                                .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
    }
}
