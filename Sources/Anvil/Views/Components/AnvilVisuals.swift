import SwiftUI

enum AnvilTheme {
    /// Forge Ember — restrained signature accent adapting cleanly to light and dark appearances
    static let ember = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(red: 0.95, green: 0.56, blue: 0.24, alpha: 1.0)
        } else {
            return NSColor(red: 0.80, green: 0.37, blue: 0.11, alpha: 1.0)
        }
    })

    static let surfaceCard = Color(nsColor: .controlBackgroundColor)
    static let subtleBorder = Color.primary.opacity(0.09)
}

/// Custom geometric Anvil mark used sparingly in brand moments
struct AnvilMarkView: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [AnvilTheme.ember, AnvilTheme.ember.opacity(0.75)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "hammer.fill")
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

/// Semantic pill badge with accessible contrast
struct StatusPill: View {
    let text: String
    let tint: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
            }
            Text(text)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.5))
    }
}

/// Anvil's signature visual element: shows the live Windows → Wine → Graphics Layer → Apple Metal chain
struct TranslationPipelineStrip: View {
    let windowsVersion: WindowsVersion
    let engine: InstalledEngine?
    let backend: GraphicsBackend
    let backendInstalled: Bool
    let syncMode: SyncMode

    var body: some View {
        HStack(spacing: 8) {
            pipelineNode(
                icon: "macwindow",
                title: windowsVersion.shortName,
                subtitle: "Win64",
                tint: .secondary
            )
            chevron
            pipelineNode(
                icon: "cpu",
                title: engine?.name ?? "No Engine",
                subtitle: syncMode == .none ? "Standard Sync" : syncMode.rawValue.uppercased(),
                tint: .blue
            )
            chevron
            let resolved = GraphicsLayerManager.shared.resolveBackend(backend, forEngine: engine)
            let layerTitle = backend == .auto ? "Auto (\(resolved.shortBadge))" : backend.shortBadge
            let layerSubtitle = backend == .auto ? "Smart Metal" : (backendInstalled ? "Ready" : "Not Installed")
            pipelineNode(
                icon: "cube.transparent",
                title: layerTitle,
                subtitle: layerSubtitle,
                tint: backendInstalled ? AnvilTheme.ember : .orange
            )
            chevron
            pipelineNode(
                icon: "sparkles",
                title: "Apple Metal",
                subtitle: ShellRunner.isAppleSilicon ? "Apple Silicon" : "macOS GPU",
                tint: .green
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AnvilTheme.subtleBorder, lineWidth: 1)
        )
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.tertiary)
    }

    private func pipelineNode(icon: String, title: String, subtitle: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Displays the real embedded Windows `.exe` icon (extracted via PEIconExtractor) with a graceful SF Symbol fallback
struct ExecutableIconView: View {
    let executablePath: String
    var fallbackSymbol: String = "gamecontroller.fill"
    var size: CGFloat = 36

    @State private var loadedImage: NSImage?

    var body: some View {
        Group {
            if let image = loadedImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(AnvilTheme.ember)
                    .frame(width: size, height: size)
                    .background(AnvilTheme.ember.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            }
        }
        .task(id: executablePath) {
            guard !executablePath.isEmpty else {
                loadedImage = nil
                return
            }
            let path = executablePath
            let img = await Task.detached(priority: .utility) {
                PEIconExtractor.shared.icon(forExecutablePath: path)
            }.value
            loadedImage = img
        }
    }
}

/// Non-blocking live banner showing active downloads / Wine setup tasks
struct ActiveTasksBanner: View {
    let tasks: [BackgroundTaskStatus]

    var body: some View {
        if !tasks.isEmpty {
            VStack(spacing: 6) {
                ForEach(tasks) { task in
                    HStack(spacing: 12) {
                        if let progress = task.progress {
                            ProgressView(value: progress)
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .font(.callout.weight(.semibold))
                            if !task.detail.isEmpty {
                                Text(task.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        if let progress = task.progress {
                            Text("\(Int(progress * 100))%")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial)
                    .overlay(Divider(), alignment: .bottom)
                }
            }
        }
    }
}
