import Foundation

final class WinetricksManager {
    static let shared = WinetricksManager()
    private let downloadURL = URL(string: "https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks")!

    private init() {}

    var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: AnvilPaths.winetricksScript.path)
    }

    func ensureInstalled(
        forceUpdate: Bool = false,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws {
        AnvilPaths.ensureDirectoriesExist()
        if isInstalled && !forceUpdate { return }

        progress("Downloading Winetricks…", nil)
        log(.info, "Fetching latest Winetricks script from GitHub…")
        _ = try await DownloadManager.shared.downloadFile(from: downloadURL, to: AnvilPaths.winetricksScript) { frac, _, _ in
            progress("Downloading Winetricks…", frac)
        }

        _ = try await ShellRunner.shared.run(
            executable: "/bin/chmod",
            arguments: ["+x", AnvilPaths.winetricksScript.path]
        )
        log(.success, "Winetricks ready at \(AnvilPaths.winetricksScript.path)")
    }

    func runVerb(
        _ verb: String,
        in bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws {
        try await ensureInstalled(log: log, progress: progress)

        let cleanVerb = verb.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanVerb.isEmpty else {
            throw AnvilError.message("Please enter a valid Winetricks verb.")
        }

        progress("Installing '\(cleanVerb)' in \(bottle.name)…", nil)
        var env = BottleManager.shared.buildEnvironment(for: bottle, engine: engine, settings: settings)
        env["WINE"] = engine.wineBinaryPath
        env["WINESERVER"] = engine.wineserverPath
        env["WINEPREFIX"] = bottle.path
        // Ensure Homebrew tools (cabextract, 7z, etc.) are discoverable if installed
        let currentPath = env["PATH"] ?? ""
        env["PATH"] = "\(engine.wineRootURL.appendingPathComponent("bin").path):/opt/homebrew/bin:/usr/local/bin:\(currentPath)"

        log(.command, "winetricks -q \(cleanVerb)")
        let result = try await ShellRunner.shared.run(
            executable: "/bin/bash",
            arguments: [AnvilPaths.winetricksScript.path, "-q", cleanVerb],
            environment: env,
            workingDirectory: bottle.url,
            useRosetta: false,
            onStdout: { chunk in
                for line in chunk.split(separator: "\n", omittingEmptySubsequences: true) {
                    log(.stdout, String(line))
                }
            },
            onStderr: { chunk in
                for line in chunk.split(separator: "\n", omittingEmptySubsequences: true) {
                    log(.stderr, String(line))
                }
            }
        )

        if result.exitCode != 0 {
            throw AnvilError.message("Winetricks '\(cleanVerb)' exited with status \(result.exitCode). Check the Live Console for details.")
        }
        log(.success, "Winetricks verb '\(cleanVerb)' installed in \(bottle.name).")
    }
}
