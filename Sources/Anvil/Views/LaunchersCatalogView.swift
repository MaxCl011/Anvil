import SwiftUI

struct LaunchersCatalogView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedTargetBottleID: UUID? = nil // nil = Create dedicated bottle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Game Launchers")
                            .font(.title2.weight(.semibold))
                        Text("Install official Windows game stores with preconfigured Metal and sync settings.")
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
                    .frame(width: 220)
                }

                if appState.engines.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Install a Wine engine first before installing game launchers.")
                            .font(.callout)
                        Spacer()
                        Button("Quick Setup") {
                            appState.buildInitialSetupChecklist()
                            appState.showSetupWizard = true
                        }
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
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
                LauncherBrandIconView(launcherID: recipe.id, size: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text(recipe.name)
                        .font(.headline)
                    Text(recipe.vendor)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusPill(text: chosenBackend.shortBadge, tint: .secondary)
            }

            Text(recipe.description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            HStack {
                Text(recipe.isMSI ? "Official .msi" : "Official .exe")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    appState.installLauncher(recipe, targetBottle: targetBottle)
                } label: {
                    Text(appState.isBusy(recipe.id)
                         ? "Installing…"
                         : (targetBottle == nil ? "Install" : "Install in \(targetBottle!.name)"))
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
