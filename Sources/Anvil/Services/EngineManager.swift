import Foundation

final class EngineManager {
    static let shared = EngineManager()
    private init() {}

    func loadEngines() -> [InstalledEngine] {
        guard let data = try? Data(contentsOf: AnvilPaths.enginesMetadataFile),
              let engines = try? JSONDecoder().decode([InstalledEngine].self, from: data) else {
            return []
        }
        return engines.filter { $0.existsOnDisk }
    }

    func saveEngines(_ engines: [InstalledEngine]) {
        AnvilPaths.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(engines) {
            try? data.write(to: AnvilPaths.enginesMetadataFile, options: .atomic)
        }
    }

    /// Downloads, extracts, de-quarantines, and registers an engine from the GitHub catalog
    func installCatalogEngine(
        _ item: EngineCatalogItem,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> InstalledEngine {
        AnvilPaths.ensureDirectoriesExist()
        progress("Checking latest release for \(item.name)…", nil)
        log(.info, "Resolving GitHub release from \(item.repoOwner)/\(item.repoName)…")

        let resolved = try await DownloadManager.shared.resolveGitHubAsset(
            owner: item.repoOwner,
            repo: item.repoName,
            tag: item.releaseTag,
            assetPrefix: item.assetPrefix,
            assetSuffix: item.assetSuffix
        )

        let asset = resolved.asset
        let versionLabel: String = {
            let base = asset.name
                .replacingOccurrences(of: ".tar.xz", with: "")
                .replacingOccurrences(of: ".tar.gz", with: "")
            return base == "Libraries" ? resolved.tag : base
        }()
        log(.info, "Found \(asset.name) [\(resolved.tag)] (\(ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)))")

        // Guard against running out of disk space during download + extraction (~3.2x compressed archive size)
        let neededGB = max(1.2, (Double(asset.size) * 3.2) / 1_073_741_824.0)
        if let freeGB = GameDiagnostics.availableDiskSpaceGB(), freeGB < neededGB {
            throw AnvilError.message(String(format: "Not enough free disk space to install %@ (needs ~%.1f GB free, currently %.1f GB free).", item.name, neededGB, freeGB))
        }

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: item.id)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let archiveURL = scratch.appendingPathComponent(asset.name)
        let totalStr = ByteCountFormatter.string(fromByteCount: asset.size, countStyle: .file)
        _ = try await DownloadManager.shared.downloadFile(
            from: asset.browserDownloadURL,
            to: archiveURL,
            expectedSize: asset.size
        ) { frac, done, _ in
            let doneStr = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
            progress("Downloading \(asset.name) (\(doneStr) / \(totalStr))", frac)
        }

        let targetDir = AnvilPaths.enginesDir.appendingPathComponent("\(item.id)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        progress("Extracting \(asset.name)…", nil)
        log(.command, "tar -xf \(asset.name) -C \(targetDir.lastPathComponent)")
        let tarResult = try await ShellRunner.shared.run(
            executable: "/usr/bin/tar",
            arguments: ["-xf", archiveURL.path, "-C", targetDir.path]
        )

        guard tarResult.exitCode == 0 else {
            try? FileManager.default.removeItem(at: targetDir)
            throw AnvilError.message("Failed to extract engine archive: \(tarResult.stderr)")
        }

        progress("Preparing macOS security attributes…", nil)
        _ = try? await ShellRunner.shared.run(
            executable: "/usr/bin/xattr",
            arguments: ["-drs", "com.apple.quarantine", targetDir.path]
        )

        guard let discovered = discoverWineRoot(in: targetDir) else {
            try? FileManager.default.removeItem(at: targetDir)
            throw AnvilError.message("Extracted archive did not contain a valid Wine binary (bin/wine64 or bin/wine).")
        }

        if item.requiresSikarugirFrameworks {
            try await ensureSikarugirFrameworks(log: log, progress: progress)
            linkSharedFrameworks(intoEngineDir: targetDir, wineRoot: discovered.wineRoot)
        }

        progress("Verifying Wine & wineserver runtime…", nil)
        let verifyEnv = [
            "DYLD_FALLBACK_LIBRARY_PATH": "\(targetDir.path):\(discovered.wineRoot.appendingPathComponent("lib").path):\(AnvilPaths.sharedFrameworksDir.path):/usr/lib"
        ]
        let wineCheck = try await ShellRunner.shared.run(
            executable: discovered.wineBinary.path,
            arguments: ["--version"],
            environment: verifyEnv,
            useRosetta: true
        )
        let serverCheck = try await ShellRunner.shared.run(
            executable: discovered.wineserver.path,
            arguments: ["--version"],
            environment: verifyEnv,
            useRosetta: true
        )
        guard wineCheck.exitCode == 0 && serverCheck.exitCode == 0 else {
            try? FileManager.default.removeItem(at: targetDir)
            let err = [wineCheck.stderr, serverCheck.stderr].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            throw AnvilError.message("Engine failed runtime verification (missing macOS libraries): \(err)")
        }

        let detectedVersion = wineCheck.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        log(.success, "Installed \(item.name) (\(detectedVersion.isEmpty ? versionLabel : detectedVersion))")
        return InstalledEngine(
            id: UUID(),
            catalogID: item.id,
            releaseTag: resolved.tag,
            name: item.name,
            version: detectedVersion.isEmpty ? versionLabel : detectedVersion,
            installPath: targetDir.path,
            wineRootPath: discovered.wineRoot.path,
            wineBinaryPath: discovered.wineBinary.path,
            wineserverPath: discovered.wineserver.path,
            installedAt: Date(),
            isImported: false
        )
    }

    /// Imports an existing local Wine .app bundle (e.g. Wine Staging, GPTK, CrossOver) or Wine root directory
    func importLocalEngine(from url: URL, customName: String? = nil) throws -> InstalledEngine {
        guard let discovered = discoverWineRoot(in: url) else {
            throw AnvilError.message("Could not locate bin/wine64 or bin/wine inside \(url.lastPathComponent).")
        }

        let cleanName = customName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (cleanName?.isEmpty == false ? cleanName! : url.deletingPathExtension().lastPathComponent)

        return InstalledEngine(
            id: UUID(),
            catalogID: nil,
            name: displayName,
            version: "Imported",
            installPath: url.path,
            wineRootPath: discovered.wineRoot.path,
            wineBinaryPath: discovered.wineBinary.path,
            wineserverPath: discovered.wineserver.path,
            installedAt: Date(),
            isImported: true
        )
    }

    func removeEngine(_ engine: InstalledEngine) throws {
        // Never delete user-imported external folders (like /Applications/CrossOver.app)
        if !engine.isImported, engine.installPath.hasPrefix(AnvilPaths.enginesDir.path) {
            if FileManager.default.fileExists(atPath: engine.installPath) {
                try FileManager.default.removeItem(at: engine.installURL)
            }
        }
    }

    /// Recursively discovers a Wine root folder containing `bin/wine64` (or `bin/wine`) and `bin/wineserver`
    func discoverWineRoot(in baseURL: URL) -> (wineRoot: URL, wineBinary: URL, wineserver: URL)? {
        let fm = FileManager.default

        // Fast-path common macOS layouts
        let candidateRoots = [
            baseURL,
            baseURL.appendingPathComponent("Libraries/Wine", isDirectory: true),
            baseURL.appendingPathComponent("Wine", isDirectory: true),
            baseURL.appendingPathComponent("Contents/Resources/wine", isDirectory: true),
            baseURL.appendingPathComponent("Contents/SharedSupport/CrossOver", isDirectory: true),
            baseURL.appendingPathComponent("wswine.bundle", isDirectory: true),
            baseURL.appendingPathComponent("wine", isDirectory: true)
        ]

        for root in candidateRoots {
            if let match = verifyWineRoot(root) {
                return match
            }
        }

        // Deep scan up to 5 levels deep for bin/wine64 or bin/wine
        guard let enumerator = fm.enumerator(
            at: baseURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var wineBinaryCandidate: URL?
        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            if (name == "wine64" || name == "wine") && itemURL.deletingLastPathComponent().lastPathComponent == "bin" {
                let root = itemURL.deletingLastPathComponent().deletingLastPathComponent()
                if let match = verifyWineRoot(root) {
                    return match
                }
                if wineBinaryCandidate == nil {
                    wineBinaryCandidate = itemURL
                }
            }
        }

        if let bin = wineBinaryCandidate {
            let binDir = bin.deletingLastPathComponent()
            let root = binDir.deletingLastPathComponent()
            let server = binDir.appendingPathComponent("wineserver")
            return (root, bin, server)
        }
        return nil
    }

    /// Downloads Sikarugir's shared macOS Frameworks (libinotify, FreeType, GnuTLS, MoltenVK, SDL2, GStreamer) once.
    func ensureSikarugirFrameworks(
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws {
        let fm = FileManager.default
        let sentinel = AnvilPaths.sharedFrameworksDir.appendingPathComponent("libinotify.0.dylib")
        if fm.fileExists(atPath: sentinel.path) { return }

        progress("Downloading macOS Wine Frameworks (one-time)…", nil)
        log(.info, "Fetching shared macOS Frameworks from Sikarugir-App/Template…")
        let resolved = try await DownloadManager.shared.resolveGitHubAsset(
            owner: "Sikarugir-App",
            repo: "Template",
            tag: "v1.0",
            assetPrefix: "Template-",
            assetSuffix: ".tar.xz"
        )

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: "frameworks")
        defer { try? fm.removeItem(at: scratch) }
        let archive = scratch.appendingPathComponent(resolved.asset.name)
        let totalStr = ByteCountFormatter.string(fromByteCount: resolved.asset.size, countStyle: .file)
        _ = try await DownloadManager.shared.downloadFile(
            from: resolved.asset.browserDownloadURL,
            to: archive,
            expectedSize: resolved.asset.size
        ) { frac, done, _ in
            let doneStr = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
            progress("Downloading Wine Frameworks (\(doneStr) / \(totalStr))", frac)
        }

        let extractDir = scratch.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        progress("Extracting macOS Wine Frameworks…", nil)
        let res = try await ShellRunner.shared.run(executable: "/usr/bin/tar", arguments: ["-xf", archive.path, "-C", extractDir.path])
        guard res.exitCode == 0 else {
            throw AnvilError.message("Failed to extract Wine Frameworks: \(res.stderr)")
        }

        guard let frameworksSrc = findFrameworksDirectory(in: extractDir) else {
            throw AnvilError.message("Template archive did not contain Contents/Frameworks.")
        }

        try? fm.removeItem(at: AnvilPaths.sharedFrameworksDir)
        try fm.copyItem(at: frameworksSrc, to: AnvilPaths.sharedFrameworksDir)
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/xattr", arguments: ["-drs", "com.apple.quarantine", AnvilPaths.sharedFrameworksDir.path])
        log(.success, "Installed shared macOS Wine Frameworks to \(AnvilPaths.sharedFrameworksDir.path)")
    }

    private func findFrameworksDirectory(in extractDir: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return nil
        }
        for case let url as URL in enumerator {
            if url.lastPathComponent == "Frameworks" && url.deletingLastPathComponent().lastPathComponent == "Contents" {
                return url
            }
        }
        return nil
    }

    /// Symlinks SharedFrameworks dylibs/frameworks into both the engine root (for wineserver @rpath) and wineRoot/lib (for .so modules)
    func linkSharedFrameworks(intoEngineDir engineDir: URL, wineRoot: URL) {
        let fm = FileManager.default
        let fwDir = AnvilPaths.sharedFrameworksDir
        guard let items = try? fm.contentsOfDirectory(at: fwDir, includingPropertiesForKeys: nil) else { return }
        let libDir = wineRoot.appendingPathComponent("lib", isDirectory: true)
        try? fm.createDirectory(at: libDir, withIntermediateDirectories: true)

        for item in items {
            let name = item.lastPathComponent
            let rootLink = engineDir.appendingPathComponent(name)
            if !fm.fileExists(atPath: rootLink.path) {
                try? fm.createSymbolicLink(at: rootLink, withDestinationURL: item)
            }
            let libLink = libDir.appendingPathComponent(name)
            if !fm.fileExists(atPath: libLink.path) {
                try? fm.createSymbolicLink(at: libLink, withDestinationURL: item)
            }
        }
    }

    private func verifyWineRoot(_ root: URL) -> (wineRoot: URL, wineBinary: URL, wineserver: URL)? {
        let fm = FileManager.default
        let binDir = root.appendingPathComponent("bin", isDirectory: true)
        let wine64 = binDir.appendingPathComponent("wine64")
        let wine = binDir.appendingPathComponent("wine")
        let wineserver = binDir.appendingPathComponent("wineserver")

        if fm.isExecutableFile(atPath: wine64.path) {
            return (root, wine64, wineserver)
        }
        if fm.isExecutableFile(atPath: wine.path) {
            return (root, wine, wineserver)
        }
        return nil
    }
}
