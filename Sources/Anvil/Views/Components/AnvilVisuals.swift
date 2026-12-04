import SwiftUI
import AppKit

enum AnvilTheme {
    /// Forge Ember — restrained signature accent adapting cleanly to light and dark appearances
    static let ember = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(red: 0.95, green: 0.54, blue: 0.22, alpha: 1.0)
        } else {
            return NSColor(red: 0.80, green: 0.36, blue: 0.10, alpha: 1.0)
        }
    })

    static let emberBright = Color(red: 1.0, green: 0.68, blue: 0.28)
    static let emberDeep = Color(red: 0.72, green: 0.26, blue: 0.08)

    static let surfaceCard = Color(nsColor: .controlBackgroundColor)
    static let surfaceWindow = Color(nsColor: .windowBackgroundColor)
    static let subtleBorder = Color.primary.opacity(0.09)
    static let elevatedBorder = Color.primary.opacity(0.14)
}

/// Exact geometric Anvil silhouette matching AppIcon.icns
struct AnvilLogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let x0 = rect.minX
        let y0 = rect.minY

        func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
            // Normalized coordinates (origin top-left), mapped directly from build-app.sh icon vector
            CGPoint(x: x0 + w * nx, y: y0 + h * ny)
        }

        var path = Path()
        // Horn tip (left) across flat table to heel (right)
        path.move(to: pt(0.17, 0.37))
        path.addLine(to: pt(0.80, 0.37))
        path.addLine(to: pt(0.80, 0.50))
        path.addCurve(
            to: pt(0.66, 0.58),
            control1: pt(0.74, 0.52),
            control2: pt(0.68, 0.54)
        )
        // Tapered waist down to wide forged base
        path.addLine(to: pt(0.73, 0.73))
        path.addLine(to: pt(0.29, 0.73))
        path.addLine(to: pt(0.37, 0.57))
        // Horn underside curve back to tip
        path.addCurve(
            to: pt(0.17, 0.37),
            control1: pt(0.25, 0.54),
            control2: pt(0.17, 0.45)
        )
        path.closeSubpath()
        return path
    }
}

/// Pure vector Anvil emblem without the app-icon container (for inline marks & monochrome uses)
struct AnvilGlyphView: View {
    var size: CGFloat = 20
    var tint: Color = AnvilTheme.ember

    var body: some View {
        AnvilLogoShape()
            .fill(tint)
            .frame(width: size, height: size)
    }
}

/// Forged-steel & molten-ember Anvil brand icon matching AppIcon.icns
struct AnvilMarkView: View {
    var size: CGFloat = 28

    var body: some View {
        let cornerRadius = size * 0.225
        ZStack {
            // Forged steel squircle
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.17, green: 0.18, blue: 0.21),
                            Color(red: 0.08, green: 0.09, blue: 0.11)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Warm ember underglow
            RadialGradient(
                colors: [
                    Color(red: 0.95, green: 0.45, blue: 0.12).opacity(0.38),
                    Color(red: 0.95, green: 0.45, blue: 0.12).opacity(0.0)
                ],
                center: UnitPoint(x: 0.5, y: 0.78),
                startRadius: 0,
                endRadius: size * 0.52
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            // Molten amber anvil silhouette
            AnvilLogoShape()
                .fill(
                    LinearGradient(
                        colors: [
                            AnvilTheme.emberBright,
                            Color(red: 0.90, green: 0.41, blue: 0.12),
                            AnvilTheme.emberDeep
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            // Crisp metallic sheen along the top anvil face
            Path { p in
                p.move(to: CGPoint(x: size * 0.20, y: size * 0.382))
                p.addLine(to: CGPoint(x: size * 0.785, y: size * 0.382))
            }
            .stroke(
                Color.white.opacity(0.45),
                style: StrokeStyle(lineWidth: max(0.8, size * 0.016), lineCap: .round)
            )

            // Subtle rim highlight
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: max(0.75, size * 0.014))
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: size * 0.12, y: size * 0.04)
    }
}

/// Semantic pill badge with restrained contrast
struct StatusPill: View {
    let text: String
    let tint: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }
}

/// Interactive Windows → Wine → Graphics Layer → Metal chain with quick layer switcher
struct TranslationPipelineStrip: View {
    let windowsVersion: WindowsVersion
    let engine: InstalledEngine?
    let backend: GraphicsBackend
    let backendInstalled: Bool
    let syncMode: SyncMode
    var onSelectBackend: ((GraphicsBackend) -> Void)? = nil

    var body: some View {
        let resolved = GraphicsLayerManager.shared.resolveBackend(backend, forEngine: engine)
        let layerTitle = backend == .auto ? "Auto · \(resolved.shortBadge)" : backend.shortBadge
        let layerSubtitle = backend == .auto
            ? "Smart selection"
            : (backendInstalled ? backend.shortRole : "Not installed")

        HStack(spacing: 6) {
            pipelineNode(
                icon: "macwindow",
                title: windowsVersion.shortName,
                subtitle: "64-bit",
                tint: .secondary
            )
            chevron
            pipelineNode(
                icon: "cpu",
                title: engine?.name ?? "No Engine",
                subtitle: syncMode == .none ? "Standard sync" : syncMode.rawValue.uppercased(),
                tint: .secondary
            )
            chevron
            if let onSelectBackend {
                Menu {
                    ForEach(GraphicsBackend.allCases) { candidate in
                        let ready = GraphicsLayerManager.shared.isBackendAvailable(candidate)
                        Button {
                            onSelectBackend(candidate)
                        } label: {
                            HStack {
                                Text(candidate == .auto
                                     ? "Auto (Recommended)"
                                     : (ready ? "\(candidate.shortBadge) — \(candidate.shortRole)" : "\(candidate.shortBadge) (Not Installed)"))
                                if candidate == backend {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        pipelineNode(
                            icon: "square.stack.3d.up.fill",
                            title: layerTitle,
                            subtitle: layerSubtitle,
                            tint: backendInstalled ? AnvilTheme.ember : .orange
                        )
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        (backendInstalled ? AnvilTheme.ember : Color.orange).opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder((backendInstalled ? AnvilTheme.ember : Color.orange).opacity(0.24), lineWidth: 0.75)
                    )
                }
                .menuStyle(.borderlessButton)
                .help("Click to switch graphics layer")
            } else {
                pipelineNode(
                    icon: "square.stack.3d.up.fill",
                    title: layerTitle,
                    subtitle: layerSubtitle,
                    tint: backendInstalled ? AnvilTheme.ember : .orange
                )
            }
            chevron
            pipelineNode(
                icon: "display",
                title: "Apple Metal",
                subtitle: ShellRunner.isAppleSilicon ? "Apple Silicon" : "macOS GPU",
                tint: .secondary
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AnvilTheme.surfaceCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AnvilTheme.subtleBorder, lineWidth: 1)
        )
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.quaternary)
    }

    private func pipelineNode(icon: String, title: String, subtitle: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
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
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(AnvilTheme.ember)
                    .frame(width: size, height: size)
                    .background(AnvilTheme.ember.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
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
            VStack(spacing: 0) {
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

                        VStack(alignment: .leading, spacing: 1) {
                            Text(task.title)
                                .font(.callout.weight(.medium))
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
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.bar)
                    .overlay(Divider(), alignment: .bottom)
                }
            }
        }
    }
}

extension GraphicsBackend {
    /// Concise 2-3 word label for tile pickers and inline switchers
    var shortRole: String {
        switch self {
        case .auto: return "Best available"
        case .d3dmetal: return "DX11 & DX12"
        case .mullion: return "DX10–12 (Open)"
        case .dxmt: return "DX10 & DX11"
        case .dxvk: return "DX9 – DX11"
        case .wined3d: return "Legacy / OpenGL"
        }
    }
}
