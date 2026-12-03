import SwiftUI
import AppKit

/// Displays official downloaded PNG icons for each game launcher (bundled in Resources/LauncherIcons
/// with automatic internet fetch & local disk cache fallback).
struct LauncherBrandIconView: View {
    let launcherID: String
    var size: CGFloat = 42

    @State private var loadedImage: NSImage?

    private static let fallbackDomains: [String: String] = [
        "steam": "steampowered.com",
        "epic": "dev.epicgames.com",
        "battlenet": "www.blizzard.com",
        "ea": "ea.com",
        "ubisoft": "ubisoft.com",
        "gog": "gog.com"
    ]

    var body: some View {
        let radius = size * 0.22
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(AnvilTheme.surfaceCard)

            if let image = loadedImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(AnvilTheme.subtleBorder, lineWidth: 0.75)
        )
        .task(id: launcherID) {
            loadedImage = await Self.loadIcon(for: launcherID)
        }
    }

    private static func loadIcon(for id: String) async -> NSImage? {
        // 1. Check bundled PNG in Anvil.app/Contents/Resources/LauncherIcons/<id>.png
        if let resURL = Bundle.main.resourceURL?
            .appendingPathComponent("LauncherIcons/\(id).png"),
           let img = NSImage(contentsOf: resURL) {
            return img
        }

        // 2. Check cached PNG in ~/Library/Application Support/Anvil/Icons/launcher-<id>.png
        let cacheURL = AnvilPaths.iconsDir.appendingPathComponent("launcher-\(id).png")
        if let img = NSImage(contentsOf: cacheURL) {
            return img
        }

        // 3. Download official favicon PNG from the internet and cache locally
        guard let domain = fallbackDomains[id],
              let url = URL(string: "https://t3.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON&fallback_opts=TYPE,SIZE,URL&url=https://\(domain)&size=128") else {
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let img = NSImage(data: data) else {
                return nil
            }
            AnvilPaths.ensureDirectoriesExist()
            try? data.write(to: cacheURL, options: .atomic)
            return img
        } catch {
            return nil
        }
    }
}
