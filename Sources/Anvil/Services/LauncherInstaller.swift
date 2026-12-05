import Foundation

final class LauncherInstaller {
    static let shared = LauncherInstaller()
    private init() {}

    /// Downloads an official Windows game store installer and launches it inside the target bottle
    func downloadAndInstall(
        recipe: LauncherRecipe,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> ProgramProfile? {
        AnvilPaths.ensureDirectoriesExist()

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: recipe.id)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let installerURL = scratch.appendingPathComponent(recipe.installerFilename)
        log(.info, "Downloading official \(recipe.name) installer from \(recipe.vendor)…")

        _ = try await DownloadManager.shared.downloadFile(from: recipe.downloadURL, to: installerURL) { frac, done, total in
            let doneStr = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
            let totalStr = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "…"
            progress("Downloading \(recipe.name) (\(doneStr) / \(totalStr))", frac)
        }

        progress("Running \(recipe.name) installer in '\(bottle.name)'…", nil)
        // Steam's official NSIS installer supports `/S` for a clean ~3s silent install that drops steam.exe
        // without auto-launching an unflagged bootstrapper (which lacks `-no-cef-sandbox` and stalls after its first self-update).
        let installerArgs: [String] = (recipe.id == "steam") ? ["/S"] : []
        var result = try await BottleManager.shared.runExecutable(
            path: installerURL.path,
            arguments: installerArgs,
            bottle: bottle,
            engine: engine,
            settings: settings,
            log: log
        )

        let fm = FileManager.default
        if recipe.id == "steam" {
            let steamInstalled = recipe.expectedExeSubpaths.contains {
                fm.fileExists(atPath: bottle.driveCURL.appendingPathComponent($0).path)
            }
            if !steamInstalled {
                log(.warning, "Silent Steam install did not produce steam.exe — falling back to interactive installer.")
                result = try await BottleManager.shared.runExecutable(
                    path: installerURL.path,
                    arguments: [],
                    bottle: bottle,
                    engine: engine,
                    settings: settings,
                    log: log
                )
            }
        }

        if result.exitCode != 0 {
            log(.warning, "\(recipe.name) installer exited with status \(result.exitCode).")
        } else {
            log(.success, "\(recipe.name) installer finished.")
        }

        // Auto-detect the installed launcher executable so we can pin it automatically
        for subpath in recipe.expectedExeSubpaths {
            let candidate = bottle.driveCURL.appendingPathComponent(subpath)
            if fm.fileExists(atPath: candidate.path) {
                return ProgramProfile(
                    name: recipe.name,
                    executablePath: candidate.path,
                    arguments: recipe.defaultLaunchArgs,
                    iconSymbol: recipe.iconSymbol,
                    graphicsOverride: nil
                )
            }
        }

        // Fallback: scan installed executables for matching filename (e.g. steam.exe)
        let targetNames = Set(recipe.expectedExeSubpaths.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() })
        let scanned = BottleManager.shared.scanInstalledExecutables(in: bottle)
        if let match = scanned.first(where: { targetNames.contains($0.lastPathComponent.lowercased()) }) {
            return ProgramProfile(
                name: recipe.name,
                executablePath: match.path,
                arguments: recipe.defaultLaunchArgs,
                iconSymbol: recipe.iconSymbol,
                graphicsOverride: nil
            )
        }
        return nil
    }
}
