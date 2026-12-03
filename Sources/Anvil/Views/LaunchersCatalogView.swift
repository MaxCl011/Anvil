import SwiftUI

struct LaunchersCatalogView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedTargetBottleID: UUID? = nil // nil = Create dedicated bottle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("One-Click Game Launchers")
                            .font(.title2.weight(.semibold))
                        Text("Downloads official Windows installers directly from each publisher and configures MSync, AVX, and Metal translation automatically.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Picker("Install Target", selection: $selectedTargetBottleID) {
                        Text("New Dedicated Bottle").tag(Optional<UUID>.none)
                        if !appState.bottles.isEmpty {
                            Divider()
                            ForEach(appState.bottles) { bottle in
                                Text("Into: \(bottle.name)").tag(Optional(bottle.id))
                            }
                        }
                    }
                    .frame(width: 230)
                }

                if appState.engines.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Install a Wine engine in Engines & Layers first before installing game launchers.")
                            .font(.callout)
                        Spacer()
                        Button("Go to Engines & Layers") {
                            appState.selection = .enginesAndLayers
                        }
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 14) {
                    ForEach(LauncherRecipe.catalog) { recipe in
                        launcherCard(recipe)
                    }
                }
            }
            .padding(22)
        }
    }

    private func launcherCard(_ recipe: LauncherRecipe) -> some View {
        let targetBottle = selectedTargetBottleID.flatMap { appState.bottle(for: $0) }
        let chosenBackend = appState.bestAvailableBackend(preferring: recipe.recommendedBackend)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: recipe.iconSymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(AnvilTheme.ember.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.name)
                        .font(.headline)
                    Text(recipe.vendor)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(text: chosenBackend.shortBadge, tint: AnvilTheme.ember)
            }

            Text(recipe.description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(recipe.notes)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            HStack {
                Text(recipe.isMSI ? "Official .msi Installer" : "Official .exe Installer")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    appState.installLauncher(recipe, targetBottle: targetBottle)
                } label: {
                    Label(targetBottle == nil ? "Install in New Bottle" : "Install in \(targetBottle!.name)", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(AnvilTheme.ember)
                .controlSize(.small)
                .disabled(appState.engines.isEmpty || appState.isBusy(recipe.id))
            }
        }
        .padding(16)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AnvilTheme.subtleBorder))
    }
}
