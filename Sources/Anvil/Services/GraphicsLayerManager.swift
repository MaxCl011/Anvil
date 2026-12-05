import Foundation

/// Tracks DLLs staged into a bottle's system32/syswow64 and the active isolated `.anvil-engine` configuration.
struct DeployedLayerManifest: Codable {
    var backend: GraphicsBackend
    var engineID: UUID?
    var engineWineRootPath: String?
    var layerVersionStamp: String?
    var metalFXEnabled: Bool?
    var deployedSystem32Files: [String]
    var deployedSyswow64Files: [String]
    var deployedSystem32Sizes: [String: UInt64]?
    var deployedSteamCEFDir: String? = nil
    var deployedSteamCEFFiles: [String]? = nil
}

/// Legacy manifest format used before per-bottle isolation; kept solely to restore stock files on existing engines.
private struct LegacyEngineOverlayManifest: Codable {
    var backend: GraphicsBackend
    var files: [String]
    var backedUp: [String]
}

struct PreparedBottleRuntime {
    let resolvedBackend: GraphicsBackend
    let wineRootURL: URL
    let wineBinaryPath: String
    let wineserverPath: String
    let environment: [String: String]
    let steamCEFIsolationActive: Bool
}

final class GraphicsLayerManager {
    static let shared = GraphicsLayerManager()
    private init() {}

    func loadMetadata() -> InstalledLayersMetadata {
        guard let data = try? Data(contentsOf: AnvilPaths.layersMetadataFile),
              let meta = try? JSONDecoder().decode(InstalledLayersMetadata.self, from: data) else {
            return InstalledLayersMetadata()
        }
        return meta
    }

    func saveMetadata(_ meta: InstalledLayersMetadata) {
        AnvilPaths.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(meta) {
            try? data.write(to: AnvilPaths.layersMetadataFile, options: .atomic)
        }
    }

    var isMullionInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: AnvilPaths.mullionDir.appendingPathComponent("x86_64-windows/d3d12.dll").path)
            && fm.fileExists(atPath: AnvilPaths.mullionDir.appendingPathComponent("x86_64-windows/winemetal.dll").path)
            && fm.fileExists(atPath: AnvilPaths.mullionDir.appendingPathComponent("x86_64-unix/winemetal.so").path)
    }

    var isDXMTInstalled: Bool {
        FileManager.default.fileExists(atPath: AnvilPaths.dxmtDir.appendingPathComponent("x86_64-windows/d3d11.dll").path)
    }

    var isDXVKInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x64/d3d11.dll").path)
            || fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x86_64-windows/d3d11.dll").path)
    }

    var hasDXVKFullDXGI: Bool {
        let fm = FileManager.default
        return (fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x64/d3d11.dll").path)
                && fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x64/dxgi.dll").path))
            || (fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x86_64-windows/d3d11.dll").path)
                && fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x86_64-windows/dxgi.dll").path))
    }

    var isD3DMetalInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: AnvilPaths.d3dmetalDir.appendingPathComponent("lib/external/D3DMetal.framework").path)
            && fm.fileExists(atPath: AnvilPaths.d3dmetalDir.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll").path)
    }

    func isBackendAvailable(_ backend: GraphicsBackend) -> Bool {
        switch backend {
        case .auto: return true
        case .d3dmetal: return isD3DMetalInstalled
        case .mullion: return isMullionInstalled
        case .dxmt: return isDXMTInstalled
        case .dxvk: return isDXVKInstalled
        case .wined3d: return true
        }
    }

    /// Returns whether the given Wine engine is ABI-compatible with Apple's D3DMetal `.so` forwarders.
    func supportsD3DMetal(engine: InstalledEngine?) -> Bool {
        guard let engine else { return true }
        let descriptor = "\(engine.catalogID ?? "") \(engine.name) \(engine.version) \(engine.wineRootPath)".lowercased()
        if descriptor.contains("winecx") || descriptor.contains("crossover") || descriptor.contains("gptk") || descriptor.contains("sikarugir") {
            return true
        }
        if descriptor.contains("staging") || descriptor.contains("devel") || descriptor.contains("wine-11.") {
            return false
        }
        return true
    }

    /// Resolves `.auto` to the best concrete installed graphics backend using engine, curated game profile, and folder hints.
    func resolveBackend(
        _ requested: GraphicsBackend,
        forEngine engine: InstalledEngine? = nil,
        forExecutablePath exePath: String? = nil
    ) -> GraphicsBackend {
        let canUseD3DMetal = isD3DMetalInstalled && supportsD3DMetal(engine: engine)

        guard requested == .auto else {
            if isBackendAvailable(requested) {
                return requested
            }
            if requested == .d3dmetal && isMullionInstalled {
                return .mullion
            }
            return .wined3d
        }

        // 1. Check curated per-game compatibility database first
        if let exePath, let profile = GameProfileDatabase.match(forExecutablePath: exePath) {
            let preferred = profile.recommendedBackend
            if preferred == .d3dmetal {
                if canUseD3DMetal { return .d3dmetal }
                if isMullionInstalled { return .mullion }
            }
            if preferred == .mullion {
                if isMullionInstalled { return .mullion }
                if canUseD3DMetal { return .d3dmetal }
            }
            if preferred == .dxmt && isDXMTInstalled { return .dxmt }
            if preferred == .dxvk && isDXVKInstalled { return .dxvk }
        }

        // 2. Inspect executable folder for engine/API markers
        if let exePath {
            let exeURL = URL(fileURLWithPath: exePath)
            let dir = exeURL.deletingLastPathComponent()
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let lowerEntries = Set(entries.map { $0.lowercased() })

            let hasDX12Markers = lowerEntries.contains("d3d12.dll")
                || lowerEntries.contains("d3d12core.dll")
                || lowerEntries.contains("dstorage.dll")
                || lowerEntries.contains("nvngx_dlss.dll")
                || exeURL.lastPathComponent.lowercased().contains("dx12")

            let hasUnityOrDX11Markers = lowerEntries.contains("unityplayer.dll")
                || lowerEntries.contains("unitycrashhandler64.exe")
                || lowerEntries.contains("unitycrashhandler32.exe")
                || lowerEntries.contains("mono")
                || lowerEntries.contains("gameassembly.dll")

            let hasLegacyDX9Markers = lowerEntries.contains("d3d9.dll")
                || lowerEntries.contains("d3dx9_43.dll")

            if hasDX12Markers {
                if canUseD3DMetal { return .d3dmetal }
                if isMullionInstalled { return .mullion }
                if isDXMTInstalled { return .dxmt }
                if isDXVKInstalled { return .dxvk }
                return .wined3d
            }
            if hasUnityOrDX11Markers {
                if isDXMTInstalled { return .dxmt }
                if isMullionInstalled { return .mullion }
                if canUseD3DMetal { return .d3dmetal }
                if isDXVKInstalled { return .dxvk }
                return .wined3d
            }
            if hasLegacyDX9Markers {
                if isDXVKInstalled { return .dxvk }
                if isDXMTInstalled { return .dxmt }
                if isMullionInstalled { return .mullion }
                if canUseD3DMetal { return .d3dmetal }
                return .wined3d
            }
        }

        if canUseD3DMetal { return .d3dmetal }
        if isMullionInstalled { return .mullion }
        if isDXMTInstalled { return .dxmt }
        if isDXVKInstalled { return .dxvk }
        return .wined3d
    }

    // MARK: - Install Mullion (dttdrv/mullion — Open-Source DirectX 10/11/12 → Metal)

    func installMullion(
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> String {
        AnvilPaths.ensureDirectoriesExist()
        progress("Fetching latest Mullion release from dttdrv/mullion…", nil)

        let resolved = try await DownloadManager.shared.resolveGitHubAsset(
            owner: "dttdrv", repo: "mullion", tag: nil,
            assetPrefix: "mullion-", assetSuffix: ".tar.gz",
            includePrereleases: true
        )

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: "mullion")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let archive = scratch.appendingPathComponent(resolved.asset.name)
        log(.info, "Downloading Mullion \(resolved.tag) (\(resolved.asset.name))…")

        _ = try await DownloadManager.shared.downloadFile(
            from: resolved.asset.browserDownloadURL, to: archive, expectedSize: resolved.asset.size
        ) { frac, _, _ in
            progress("Downloading Mullion \(resolved.tag)…", frac)
        }

        let staging = scratch.appendingPathComponent("extract", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        progress("Extracting Mullion \(resolved.tag)…", nil)
        let res = try await ShellRunner.shared.run(executable: "/usr/bin/tar", arguments: ["-xzf", archive.path, "-C", staging.path])
        guard res.exitCode == 0 else {
            throw AnvilError.message("Failed to extract Mullion: \(res.stderr)")
        }

        let fm = FileManager.default
        try? fm.removeItem(at: AnvilPaths.mullionDir)
        try fm.createDirectory(at: AnvilPaths.mullionDir, withIntermediateDirectories: true)
        try copyMatchingSubfolders(
            from: staging,
            into: AnvilPaths.mullionDir,
            names: ["x86_64-unix", "x86_64-windows", "i386-windows", "aarch64-unix", "aarch64-windows"]
        )

        guard isMullionInstalled else {
            throw AnvilError.message("Mullion archive layout was not recognized (x86_64-windows/d3d12.dll or winemetal.so missing).")
        }
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/xattr", arguments: ["-drs", "com.apple.quarantine", AnvilPaths.mullionDir.path])

        var meta = loadMetadata()
        meta.mullionVersion = resolved.tag
        meta.mullionInstalledAt = Date()
        saveMetadata(meta)
        log(.success, "Installed Mullion \(resolved.tag) (Open-Source DX10/11/12 → Metal)")
        return resolved.tag
    }

    // MARK: - Install DXMT (3Shain/dxmt)

    func installDXMT(
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> String {
        AnvilPaths.ensureDirectoriesExist()
        progress("Fetching latest DXMT release from 3Shain/dxmt…", nil)

        let resolved = try await DownloadManager.shared.resolveGitHubAsset(
            owner: "3Shain", repo: "dxmt", tag: nil,
            assetPrefix: "dxmt-", assetSuffix: ".tar.gz"
        )

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: "dxmt")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let archive = scratch.appendingPathComponent(resolved.asset.name)
        log(.info, "Downloading DXMT \(resolved.tag) (\(resolved.asset.name))…")

        _ = try await DownloadManager.shared.downloadFile(
            from: resolved.asset.browserDownloadURL, to: archive, expectedSize: resolved.asset.size
        ) { frac, _, _ in
            progress("Downloading DXMT \(resolved.tag)…", frac)
        }

        let staging = scratch.appendingPathComponent("extract", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        progress("Extracting DXMT \(resolved.tag)…", nil)
        let res = try await ShellRunner.shared.run(executable: "/usr/bin/tar", arguments: ["-xzf", archive.path, "-C", staging.path])
        guard res.exitCode == 0 else {
            throw AnvilError.message("Failed to extract DXMT: \(res.stderr)")
        }

        let fm = FileManager.default
        try? fm.removeItem(at: AnvilPaths.dxmtDir)
        try fm.createDirectory(at: AnvilPaths.dxmtDir, withIntermediateDirectories: true)
        try copyMatchingSubfolders(from: staging, into: AnvilPaths.dxmtDir, names: ["x86_64-unix", "x86_64-windows", "i386-windows"])

        guard isDXMTInstalled else {
            throw AnvilError.message("DXMT archive layout was not recognized (x86_64-windows/d3d11.dll missing).")
        }
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/xattr", arguments: ["-drs", "com.apple.quarantine", AnvilPaths.dxmtDir.path])

        var meta = loadMetadata()
        meta.dxmtVersion = resolved.tag
        meta.dxmtInstalledAt = Date()
        saveMetadata(meta)
        log(.success, "Installed DXMT \(resolved.tag)")
        return resolved.tag
    }

    // MARK: - Install DXVK-macOS (Gcenx/DXVK-macOS)

    func installDXVK(
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> String {
        AnvilPaths.ensureDirectoriesExist()
        progress("Fetching DXVK-macOS release…", nil)

        let resolved = try await DownloadManager.shared.resolveGitHubAsset(
            owner: "Gcenx", repo: "DXVK-macOS", tag: "v1.10.3-20230507",
            assetPrefix: "dxvk-macOS-", assetSuffix: ".tar.gz",
            excluding: ["builtin"]
        )

        let scratch = try DownloadManager.shared.makeScratchDirectory(label: "dxvk")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let archive = scratch.appendingPathComponent(resolved.asset.name)
        log(.info, "Downloading DXVK \(resolved.tag) (\(resolved.asset.name))…")

        _ = try await DownloadManager.shared.downloadFile(
            from: resolved.asset.browserDownloadURL, to: archive, expectedSize: resolved.asset.size
        ) { frac, _, _ in
            progress("Downloading DXVK \(resolved.tag)…", frac)
        }

        let staging = scratch.appendingPathComponent("extract", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        progress("Extracting DXVK \(resolved.tag)…", nil)
        let res = try await ShellRunner.shared.run(executable: "/usr/bin/tar", arguments: ["-xzf", archive.path, "-C", staging.path])
        guard res.exitCode == 0 else {
            throw AnvilError.message("Failed to extract DXVK: \(res.stderr)")
        }

        let fm = FileManager.default
        try? fm.removeItem(at: AnvilPaths.dxvkDir)
        try fm.createDirectory(at: AnvilPaths.dxvkDir, withIntermediateDirectories: true)
        try copyMatchingSubfolders(from: staging, into: AnvilPaths.dxvkDir, names: ["x64", "x32", "x86_64-windows", "i386-windows"])

        guard isDXVKInstalled else {
            throw AnvilError.message("DXVK archive layout was not recognized (x64/d3d11.dll missing).")
        }
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/xattr", arguments: ["-drs", "com.apple.quarantine", AnvilPaths.dxvkDir.path])

        var meta = loadMetadata()
        meta.dxvkVersion = resolved.tag
        meta.dxvkInstalledAt = Date()
        saveMetadata(meta)
        log(.success, "Installed DXVK \(resolved.tag)")
        return resolved.tag
    }

    // MARK: - Import Apple Game Porting Toolkit / D3DMetal DMG

    func importD3DMetalDMG(
        dmgURL: URL,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> String {
        AnvilPaths.ensureDirectoriesExist()
        var mounted: [URL] = []
        defer {
            for mp in mounted.reversed() {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                p.arguments = ["detach", mp.path, "-force", "-quiet"]
                try? p.run()
                p.waitUntilExit()
                try? FileManager.default.removeItem(at: mp)
            }
        }

        func mount(_ image: URL) async throws -> URL {
            let mp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("anvil-gptk-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: mp, withIntermediateDirectories: true)
            log(.command, "hdiutil attach \"\(image.lastPathComponent)\"")
            let r = try await ShellRunner.shared.run(
                executable: "/usr/bin/hdiutil",
                arguments: ["attach", image.path, "-nobrowse", "-readonly", "-noverify", "-mountpoint", mp.path]
            )
            guard r.exitCode == 0 else {
                try? FileManager.default.removeItem(at: mp)
                throw AnvilError.message("Could not mount \(image.lastPathComponent): \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            mounted.append(mp)
            return mp
        }

        progress("Mounting \(dmgURL.lastPathComponent)…", nil)
        var root = try await mount(dmgURL)
        var redistLib = locateRedistLib(in: root)

        if redistLib == nil {
            let nested = findFiles(withExtension: "dmg", under: root, maxDepth: 2)
                .sorted { a, _ in a.lastPathComponent.localizedCaseInsensitiveContains("evaluation") }
            guard let inner = nested.first else {
                throw AnvilError.message("This DMG doesn't contain D3DMetal. Pick Apple's \"Game Porting Toolkit\" DMG (or the \"Evaluation environment for Windows games\" DMG inside it).")
            }
            progress("Mounting nested \(inner.lastPathComponent)…", nil)
            log(.info, "Found nested image: \(inner.lastPathComponent)")
            root = try await mount(inner)
            redistLib = locateRedistLib(in: root)
        }

        guard let libDir = redistLib else {
            throw AnvilError.message("D3DMetal.framework was not found in \(dmgURL.lastPathComponent).")
        }

        progress("Copying D3DMetal and Wine forwarders…", 0.5)
        let fm = FileManager.default
        let target = AnvilPaths.d3dmetalDir.appendingPathComponent("lib", isDirectory: true)
        try? fm.removeItem(at: AnvilPaths.d3dmetalDir)
        try fm.createDirectory(at: AnvilPaths.d3dmetalDir, withIntermediateDirectories: true)
        try fm.copyItem(at: libDir, to: target)

        guard isD3DMetalInstalled else {
            throw AnvilError.message("GPTK layout not recognized (expected redist/lib/wine/x86_64-windows/d3d11.dll).")
        }

        var version = dmgURL.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ")
        let plistCandidates = [
            target.appendingPathComponent("external/D3DMetal.framework/Resources/Info.plist"),
            target.appendingPathComponent("external/D3DMetal.framework/Versions/A/Resources/Info.plist")
        ]
        for plist in plistCandidates {
            if let dict = NSDictionary(contentsOf: plist), let v = dict["CFBundleShortVersionString"] as? String {
                version = "D3DMetal \(v)"
                break
            }
        }

        var meta = loadMetadata()
        meta.d3dmetalVersion = version
        meta.d3dmetalInstalledAt = Date()
        meta.d3dmetalSourceDMG = dmgURL.lastPathComponent
        saveMetadata(meta)

        progress("Imported \(version)", 1.0)
        log(.success, "Imported \(version) from \(dmgURL.lastPathComponent)")
        return version
    }

    // MARK: - Per-Bottle Isolated Graphics Layer & Runtime Staging

    /// Restores any legacy shared-engine overlay left from older Anvil versions so shared engines stay 100% stock & read-only.
    func restoreLegacyEngineOverlayIfNeeded(engine: InstalledEngine) {
        let fm = FileManager.default
        let manifestURL = engine.wineRootURL.appendingPathComponent(".anvil-overlay.json")
        let backup = engine.wineRootURL.appendingPathComponent(".anvil-backup", isDirectory: true)
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(LegacyEngineOverlayManifest.self, from: data) else {
            return
        }
        let engineLib = engine.wineRootURL.appendingPathComponent("lib", isDirectory: true)
        let backedUpSet = Set(manifest.backedUp)
        for rel in manifest.files {
            let dst = engineLib.appendingPathComponent(rel)
            try? fm.removeItem(at: dst)
            if backedUpSet.contains(rel) {
                let bak = backup.appendingPathComponent(rel)
                if fm.fileExists(atPath: bak.path) {
                    try? fm.moveItem(at: bak, to: dst)
                }
            }
        }
        try? fm.removeItem(at: manifestURL)
        try? fm.removeItem(at: backup)
    }

    /// Prepares a completely isolated per-bottle `.anvil-engine` symlink shim + system32/syswow64 DLL staging + verified MetalFX/DXR/FPS env vars.
    /// The shared Wine engine in `Anvil/Engines/` is NEVER modified, so multiple bottles can run D3DMetal and DXMT simultaneously.
    func prepareBottleRuntime(
        _ requestedBackend: GraphicsBackend,
        for bottle: Bottle,
        engine: InstalledEngine,
        executablePath: String? = nil,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) throws -> PreparedBottleRuntime {
        restoreLegacyEngineOverlayIfNeeded(engine: engine)

        var backend = resolveBackend(requestedBackend, forEngine: engine, forExecutablePath: executablePath)
        // If Graphics is Auto and Steam is already running in this bottle on a compatible backend
        // (e.g. D3DMetal/Mullion running a DX11 game like Descenders, or DXMT/DXVK running another DX11 game),
        // keep Steam's live backend instead of killing Steam to switch layers.
        if requestedBackend == .auto,
           findSteamCEFDirectory(in: bottle) != nil,
           isSteamClientRunning(),
           let oldData = try? Data(contentsOf: bottle.deployedLayerManifestURL),
           let old = try? JSONDecoder().decode(DeployedLayerManifest.self, from: oldData),
           old.engineID == engine.id,
           old.backend != backend,
           isBackendAvailable(old.backend) {
            let activeSupportsRequested: Bool = {
                switch old.backend {
                case .d3dmetal, .mullion:
                    return true // D3DMetal and Mullion support DX10, DX11, and DX12
                case .dxmt, .dxvk:
                    return backend == .dxmt || backend == .dxvk || backend == .wined3d
                default:
                    return false
                }
            }()
            if activeSupportsRequested {
                log(.info, "Keeping active Steam session on \(old.backend.displayName) instead of restarting Steam to switch to \(backend.displayName).")
                backend = old.backend
            }
        } else if requestedBackend == .auto {
            log(.info, "Graphics Auto selected \(backend.displayName) for \(engine.name) (isolated per-bottle)")
        } else if requestedBackend == .d3dmetal && !supportsD3DMetal(engine: engine) {
            log(.warning, "D3DMetal may crash on \(engine.name); use Sikarugir Wine 10.0, WineCX 24, or GPTK 3.0 Wine.")
        } else if requestedBackend != backend {
            log(.warning, "\(requestedBackend.displayName) is not installed — falling back to \(backend.displayName).")
        }

        // 1. Check whether the bottle's isolated `.anvil-engine` shim & staged DLLs are already up-to-date
        let fm = FileManager.default
        let meta = loadMetadata()
        let supportsSteamCEFIsolation = (backend == .mullion || backend == .d3dmetal || backend == .dxmt)
        let steamCEFDir = supportsSteamCEFIsolation ? findSteamCEFDirectory(in: bottle) : nil
        let steamCEFIsolationActive = (supportsSteamCEFIsolation && steamCEFDir != nil && hasDXVKFullDXGI)
        let cefTag = steamCEFIsolationActive ? "cef-dxvk-full" : "std"
        let versionStamp: String = {
            switch backend {
            case .d3dmetal: return "d3dm:\(meta.d3dmetalVersion ?? "local"):\(cefTag):ngx2"
            case .mullion: return "mullion:\(meta.mullionVersion ?? "local"):\(cefTag)"
            case .dxmt: return "dxmt:\(meta.dxmtVersion ?? "local"):\(cefTag)"
            case .dxvk: return "dxvk:\(meta.dxvkVersion ?? "local")"
            default: return "builtin"
            }
        }()
        let wineBinName = engine.wineBinaryURL.lastPathComponent
        let cachedIsoRoot = isolatedEngineURL(for: bottle, backend: backend)
        let cachedWineBin = cachedIsoRoot.appendingPathComponent("bin/\(wineBinName)").path
        let cachedWineserver = cachedIsoRoot.appendingPathComponent("bin/wineserver").path
        let cachedWineLoader = cachedIsoRoot.appendingPathComponent("lib/wine/x86_64-unix/wine").path

        var reuseIsolatedTree = false
        var reuseStagedDLLs = false

        let shimIntact = fm.isExecutableFile(atPath: cachedWineBin)
            && fm.isExecutableFile(atPath: cachedWineserver)
            && (!fm.fileExists(atPath: engine.wineRootURL.appendingPathComponent("lib/wine/x86_64-unix/wine").path)
                || fm.isExecutableFile(atPath: cachedWineLoader))

        if let oldData = try? Data(contentsOf: bottle.deployedLayerManifestURL),
           let old = try? JSONDecoder().decode(DeployedLayerManifest.self, from: oldData) {
            let matchesEngine = old.engineID == engine.id
                && old.engineWineRootPath == engine.wineRootPath
                && old.layerVersionStamp == versionStamp
            let matchesConfig = matchesEngine
                && old.backend == backend
                && old.metalFXEnabled == bottle.metalFX

            if matchesEngine && shimIntact {
                // Verify the cached tree belongs to this engine/version via a lightweight stamp file inside the tree
                let stampPath = cachedIsoRoot.appendingPathComponent(".anvil-tree-stamp").path
                let expectedStamp = "\(engine.id.uuidString)|\(engine.wineRootPath)|\(versionStamp)"
                if (try? String(contentsOfFile: stampPath, encoding: .utf8)) == expectedStamp {
                    reuseIsolatedTree = true
                }
            }

            if matchesConfig && reuseIsolatedTree {
                // Verify Wine (e.g. wineboot --update) didn't overwrite our staged DLLs with stock WineD3D
                let expectedSizes = old.deployedSystem32Sizes ?? [:]
                let dllsIntact = !expectedSizes.isEmpty && old.deployedSystem32Files.allSatisfy { fileName in
                    let p = bottle.system32URL.appendingPathComponent(fileName).path
                    guard let attrs = try? fm.attributesOfItem(atPath: p),
                          let actualSize = attrs[.size] as? UInt64 else { return false }
                    if let expected = expectedSizes[fileName] {
                        return actualSize == expected
                    }
                    return true
                }
                if dllsIntact {
                    reuseStagedDLLs = true
                }
            } else if !matchesConfig {
                // Stop any warm wineserver / background helpers from the previous backend or engine
                // so newly staged DLLs (e.g. switching DXMT -> DXVK for Steam) take effect cleanly.
                killBottleWineserver(for: bottle, oldManifest: old, engine: engine)
                cleanDeployedDLLs(old, in: bottle, engine: engine)
                try? fm.removeItem(at: bottle.deployedLayerManifestURL)
            }
        } else if shimIntact {
            let stampPath = cachedIsoRoot.appendingPathComponent(".anvil-tree-stamp").path
            let expectedStamp = "\(engine.id.uuidString)|\(engine.wineRootPath)|\(versionStamp)"
            if (try? String(contentsOfFile: stampPath, encoding: .utf8)) == expectedStamp {
                reuseIsolatedTree = true
            }
        }

        // 2. Build isolated per-bottle `.anvil-engine-<backend>` tree only when missing or engine/layer changed
        let isolatedRoot: URL
        if reuseIsolatedTree {
            isolatedRoot = cachedIsoRoot
        } else {
            isolatedRoot = try buildIsolatedEngineTree(
                for: bottle,
                engine: engine,
                backend: backend,
                destinationURL: cachedIsoRoot,
                stamp: "\(engine.id.uuidString)|\(engine.wineRootPath)|\(versionStamp)"
            )
        }
        let wineBinaryPath = isolatedRoot.appendingPathComponent("bin/\(wineBinName)").path
        let wineserverPath = isolatedRoot.appendingPathComponent("bin/wineserver").path

        var env: [String: String] = [:]
        var deployedSys32: [String] = []
        var deployedWow64: [String] = []
        var deployedSteamCEFFiles: [String] = []

        let isCEFStoreLauncher: Bool = {
            guard let exePath = executablePath else { return false }
            let lower = URL(fileURLWithPath: exePath).lastPathComponent.lowercased()
            return [
                "steam.exe", "epicgameslauncher.exe", "eadesktop.exe",
                "ubisoftconnect.exe", "battle.net.exe", "battle.net launcher.exe", "galaxyclient.exe"
            ].contains(lower)
        }()

        switch backend {
        case .d3dmetal where isD3DMetalInstalled:
            let d3dmWin64 = AnvilPaths.d3dmetalDir.appendingPathComponent("lib/wine/x86_64-windows")
            if !reuseStagedDLLs {
                deployedSys32 = copyDLLs(from: d3dmWin64, to: bottle.system32URL)
            }

            if let cefDir = steamCEFDir {
                deployedSteamCEFFiles = stageSteamCEFDXVK(into: cefDir, bottle: bottle, env: &env)
            }

            let extDir = isolatedRoot.appendingPathComponent("lib/external").path
            let isoLib = isolatedRoot.appendingPathComponent("lib").path
            let engineParent = engine.wineRootURL.deletingLastPathComponent().path
            env["DYLD_FALLBACK_LIBRARY_PATH"] = "\(extDir):\(isoLib):\(engineParent):\(AnvilPaths.sharedFrameworksDir.path):/usr/lib"

            // When Steam CEF isolation is active, d3d11/d3d12/d3d12core/dxgi overrides live in Wine's
            // HKCU\Software\Wine\DllOverrides so AppDefaults\steamwebhelper.exe\DllOverrides isolates Steam's UI on DXVK.
            // Always force vulkan-1=b so Wine's builtin winevulkan is used instead of bundled Windows vulkan-1.dll (e.g. Steam cef.win64/vulkan-1.dll).
            var overrides = steamCEFIsolationActive ? "vulkan-1=b" : "d3d11,d3d12,d3d12core,dxgi=n,b;vulkan-1=b"

            // Verified D3DMetal 4.0 env vars
            if bottle.enableMetal4 {
                env["D3DM_MTL4"] = "1"
            }
            if bottle.enableDXR {
                env["D3DM_SUPPORT_DXR"] = "1"
            }
            if bottle.maxFPS > 0 {
                env["D3DM_MAX_FPS"] = "\(bottle.maxFPS)"
            }
            if bottle.metalHUD {
                env["D3DM_SHOW_HUD_STATS"] = "1"
            }

            // Real DLSS -> MetalFX Upscaling & Frame Generation bridge.
            // Skip D3DM_ENABLE_METALFX on un-isolated CEF store launchers to prevent Chromium GPU process crashes;
            // when Steam CEF is isolated on DXVK, steamwebhelper never loads D3DMetal so games launched by Steam can inherit it safely.
            let isSteamExe = executablePath.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == "steam.exe" } ?? false
            let skipMetalFXForLauncher = isCEFStoreLauncher && !(isSteamExe && steamCEFIsolationActive)
            if bottle.metalFX && !skipMetalFXForLauncher {
                env["D3DM_ENABLE_METALFX"] = "1"
                env["WINE_ENABLE_NVAPI"] = "1"
                // Do NOT set D3DM_NVNGX_PATH to a macOS Unix path: D3DMetal's DXGIAdapter::nvngxDLLLocation()
                // parses D3DM_NVNGX_PATH as a Windows path via nt_to_unix_file_name(), and a Unix path fails
                // lookup and wipes HKLM\Software\NVIDIA Corporation\Global\NGXCore\FullPath.
                // Leaving it unset lets D3DMetal auto-discover C:\windows\system32\nvngx.dll cleanly.
                if !reuseStagedDLLs {
                    // Expose nvngx-on-metalfx.dll as nvngx.dll & _nvngx.dll in system32 for Streamline / DLSS discovery
                    let nvngxSrc = d3dmWin64.appendingPathComponent("nvngx-on-metalfx.dll")
                    if fm.fileExists(atPath: nvngxSrc.path) {
                        for alias in ["nvngx.dll", "_nvngx.dll"] {
                            let dst = bottle.system32URL.appendingPathComponent(alias)
                            try? fm.removeItem(at: dst)
                            if (try? fm.copyItem(at: nvngxSrc, to: dst)) != nil {
                                deployedSys32.append(alias)
                            }
                        }
                    }
                }
                if !steamCEFIsolationActive {
                    overrides = overrides.isEmpty ? "nvapi64,nvngx,_nvngx=n,b" : "\(overrides);nvapi64,nvngx,_nvngx=n,b"
                }
                log(.info, "DLSS → MetalFX Upscaling & Frame Generation active (D3DM_ENABLE_METALFX=1, NVAPI + NGX staged)")
            } else if bottle.metalFX && skipMetalFXForLauncher {
                log(.info, "Skipping D3DM_ENABLE_METALFX on store launcher UI to prevent CEF GPU process crashes.")
            } else if !bottle.metalFX {
                // Remove any stale nvngx aliases left from an earlier MetalFX-enabled run so NVIDIA Streamline
                // does not try to initialize nvngx-on-metalfx.dll while D3DM_ENABLE_METALFX is disabled.
                for stale in ["nvngx.dll", "_nvngx.dll"] {
                    try? fm.removeItem(at: bottle.system32URL.appendingPathComponent(stale))
                }
            }
            if !overrides.isEmpty {
                env["WINEDLLOVERRIDES"] = overrides
            }
            if steamCEFIsolationActive {
                log(.info, "Steam CEF UI isolated on DXVK + builtin DXGI while games run on Apple D3DMetal (DX11/12 → Metal).")
            }

        case .mullion where isMullionInstalled:
            if !reuseStagedDLLs {
                deployedSys32 = copyDLLs(from: AnvilPaths.mullionDir.appendingPathComponent("x86_64-windows"), to: bottle.system32URL)
                deployedWow64 = copyDLLs(from: AnvilPaths.mullionDir.appendingPathComponent("i386-windows"), to: bottle.syswow64URL)
            }

            // Stage DXVK 64-bit d3d11/d3d10core next to steamwebhelper.exe so Steam's Chromium CEF UI
            // renders cleanly via DXVK + Wine builtin dxgi while every game runs on Mullion (DX10/11/12 -> Metal).
            if let cefDir = steamCEFDir {
                deployedSteamCEFFiles = stageSteamCEFDXVK(into: cefDir, bottle: bottle, env: &env)
            }

            // When Steam CEF isolation is active, d3d11/d3d10core/dxgi/d3d12/d3d12core overrides live in Wine's
            // HKCU\Software\Wine\DllOverrides so AppDefaults\steamwebhelper.exe\DllOverrides can override them per-process.
            // Always force vulkan-1=b so Steam's bundled Windows cef.win64/vulkan-1.dll never shadows Wine's builtin winevulkan.
            var overrides = steamCEFIsolationActive
                ? "winemetal=n,b;vulkan-1=b"
                : "d3d12,d3d12core,d3d11,d3d10core,dxgi,winemetal=n,b;vulkan-1=b"

            // Verified Mullion D3D12 env vars
            try? fm.createDirectory(at: bottle.mullionCacheURL, withIntermediateDirectories: true)
            env["MULLION_SHADER_CACHE_PATH"] = bottle.mullionCacheURL.path
            env["MULLION_D3D12_METAL4"] = bottle.enableMetal4 ? "1" : "0"
            env["MULLION_D3D12_RAYTRACING"] = bottle.enableDXR ? "1" : "0"

            let isSteamExe = executablePath.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == "steam.exe" } ?? false
            let skipMetalFXForLauncher = isCEFStoreLauncher && !(isSteamExe && steamCEFIsolationActive)
            if bottle.metalFX && !skipMetalFXForLauncher {
                env["MULLION_ENABLE_NVEXT"] = "1"
                env["WINE_ENABLE_NVAPI"] = "1"
                if !steamCEFIsolationActive {
                    overrides += ";nvapi64,nvngx=n,b"
                }
                log(.info, "Mullion DLSS → MetalFX active (MULLION_ENABLE_NVEXT=1, NVAPI + NGX staged)")
            }
            env["WINEDLLOVERRIDES"] = overrides

            if bottle.maxFPS > 0 {
                env["MULLION_CONFIG"] = "d3d11.preferredMaxFrameRate=\(bottle.maxFPS);d3d12.preferredMaxFrameRate=\(bottle.maxFPS)"
            }
            if steamCEFIsolationActive {
                log(.info, "Steam CEF UI isolated on DXVK + builtin DXGI while games run on Mullion (DX10/11/12 → Metal).")
            }
            if !isD3DMetalInstalled {
                log(.info, "Running on Mullion (free open-source DX10/11/12). Tip: upgrade to Apple D3DMetal in Engines & Layers for best AAA DX12 performance.")
            }

        case .dxmt where isDXMTInstalled:
            if !reuseStagedDLLs {
                deployedSys32 = copyDLLs(from: AnvilPaths.dxmtDir.appendingPathComponent("x86_64-windows"), to: bottle.system32URL)
                deployedWow64 = copyDLLs(from: AnvilPaths.dxmtDir.appendingPathComponent("i386-windows"), to: bottle.syswow64URL)
            }

            if let cefDir = steamCEFDir {
                deployedSteamCEFFiles = stageSteamCEFDXVK(into: cefDir, bottle: bottle, env: &env)
            }

            // CRITICAL: Force Wine to load DXMT's native Metal DLLs instead of falling back to stock WineD3D!
            // Always force vulkan-1=b so Steam's bundled Windows cef.win64/vulkan-1.dll never shadows Wine's builtin winevulkan.
            var overrides = steamCEFIsolationActive
                ? "winemetal=n,b;vulkan-1=b"
                : "d3d11,d3d10core,dxgi,winemetal=n,b;vulkan-1=b"

            // Persistent per-bottle DXMT Metal shader cache (eliminates "Failed to set Metal cache path")
            try? fm.createDirectory(at: bottle.dxmtCacheURL, withIntermediateDirectories: true)
            env["DXMT_SHADER_CACHE"] = "1"
            env["DXMT_SHADER_CACHE_PATH"] = bottle.dxmtCacheURL.path

            var dxmtConfigParts: [String] = []
            if bottle.metalFX {
                // Match CrossOver 26.3: expose NVIDIA DLSS/NVAPI extensions only for games with native DLSS support;
                // non-DLSS games remain untouched at their default native rendering.
                env["DXMT_ENABLE_NVEXT"] = "1"
                env["WINE_ENABLE_NVAPI"] = "1"
                if !steamCEFIsolationActive {
                    overrides += ";nvapi64,nvngx=n,b"
                }
                log(.info, "DLSS extension enabled for DXMT (DXMT_ENABLE_NVEXT=1 — native DLSS games only)")
            }
            env["WINEDLLOVERRIDES"] = overrides
            if bottle.maxFPS > 0 {
                dxmtConfigParts.append("d3d11.preferredMaxFrameRate=\(bottle.maxFPS)")
            }
            if !dxmtConfigParts.isEmpty {
                env["DXMT_CONFIG"] = dxmtConfigParts.joined(separator: ";")
            }

        case .dxvk where isDXVKInstalled:
            let src64 = fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x64").path)
                ? AnvilPaths.dxvkDir.appendingPathComponent("x64") : AnvilPaths.dxvkDir.appendingPathComponent("x86_64-windows")
            let src32 = fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x32").path)
                ? AnvilPaths.dxvkDir.appendingPathComponent("x32") : AnvilPaths.dxvkDir.appendingPathComponent("i386-windows")
            if !reuseStagedDLLs {
                deployedSys32 = copyDLLs(from: src64, to: bottle.system32URL)
                deployedWow64 = copyDLLs(from: src32, to: bottle.syswow64URL)
            }
            let dxvkCacheURL = bottle.url.appendingPathComponent(".dxvk-cache", isDirectory: true)
            try? fm.createDirectory(at: dxvkCacheURL, withIntermediateDirectories: true)
            // macOS DXVK repacks omit dxgi.dll so Wine's builtin dxgi is used; force dxgi=b when not shipped by DXVK
            // so stray native dxgi.dll files (e.g. from DXMT or CrossOver) cannot hijack DXVK swapchains.
            // Always force vulkan-1=b so bundled Windows vulkan-1.dll (e.g. Steam cef.win64/vulkan-1.dll) cannot crash DXVK.
            let dxvkShipsDXGI = fm.fileExists(atPath: src64.appendingPathComponent("dxgi.dll").path)
            env["WINEDLLOVERRIDES"] = dxvkShipsDXGI
                ? "d3d11,d3d10core,dxgi=n,b;vulkan-1=b"
                : "d3d11,d3d10core=n,b;dxgi,vulkan-1=b"
            env["MVK_CONFIG_RESUME_LOST_DEVICE"] = "1"
            env["DXVK_STATE_CACHE_PATH"] = dxvkCacheURL.path
            env["DXVK_LOG_LEVEL"] = "none"
            if bottle.dxvkAsync { env["DXVK_ASYNC"] = "1" }
            if bottle.maxFPS > 0 { env["DXVK_FRAME_RATE"] = "\(bottle.maxFPS)" }
            if bottle.metalHUD { env["DXVK_HUD"] = "fps,gpuload,memory" }

        default:
            break
        }

        if !reuseStagedDLLs {
            var sizes: [String: UInt64] = [:]
            for fileName in deployedSys32 {
                let p = bottle.system32URL.appendingPathComponent(fileName).path
                if let attrs = try? fm.attributesOfItem(atPath: p),
                   let sz = attrs[.size] as? UInt64 {
                    sizes[fileName] = sz
                }
            }
            let manifest = DeployedLayerManifest(
                backend: backend,
                engineID: engine.id,
                engineWineRootPath: engine.wineRootPath,
                layerVersionStamp: versionStamp,
                metalFXEnabled: bottle.metalFX,
                deployedSystem32Files: deployedSys32,
                deployedSyswow64Files: deployedWow64,
                deployedSystem32Sizes: sizes,
                deployedSteamCEFDir: deployedSteamCEFFiles.isEmpty ? nil : steamCEFDir?.path,
                deployedSteamCEFFiles: deployedSteamCEFFiles.isEmpty ? nil : deployedSteamCEFFiles
            )
            if let data = try? JSONEncoder().encode(manifest) {
                try? data.write(to: bottle.deployedLayerManifestURL, options: .atomic)
            }
        }

        return PreparedBottleRuntime(
            resolvedBackend: backend,
            wineRootURL: isolatedRoot,
            wineBinaryPath: wineBinaryPath,
            wineserverPath: wineserverPath,
            environment: env,
            steamCEFIsolationActive: steamCEFIsolationActive
        )
    }

    func isolatedEngineURL(for bottle: Bottle, backend: GraphicsBackend) -> URL {
        bottle.url.appendingPathComponent(".anvil-engine-\(backend.rawValue)", isDirectory: true)
    }

    /// Creates `<bottle>/.anvil-engine-<backend>/` as a lightweight symlink mirror of `engine.wineRootURL`,
    /// overriding only the bottle's selected graphics backend DLLs & Unix `.so` / frameworks.
    private func buildIsolatedEngineTree(
        for bottle: Bottle,
        engine: InstalledEngine,
        backend: GraphicsBackend,
        destinationURL: URL,
        stamp: String
    ) throws -> URL {
        let fm = FileManager.default
        let isoRoot = destinationURL
        let stockRoot = engine.wineRootURL

        // Rebuild cleanly
        if fm.fileExists(atPath: isoRoot.path) {
            try fm.removeItem(at: isoRoot)
        }
        try fm.createDirectory(at: isoRoot, withIntermediateDirectories: true)

        // Link top-level entries of stock wineRoot except `bin` and `lib`
        // (`bin` uses APFS hard links so Wine's realpath(argv[0]) resolves inside `<bottle>/.anvil-engine/`)
        let topEntries = (try? fm.contentsOfDirectory(at: stockRoot, includingPropertiesForKeys: nil)) ?? []
        for entry in topEntries {
            let name = entry.lastPathComponent
            if name == "lib" || name == "bin" || name.hasPrefix(".anvil-") { continue }
            try fm.createSymbolicLink(at: isoRoot.appendingPathComponent(name), withDestinationURL: entry)
        }

        // Create real `bin/` with APFS hard-linked binaries (0 extra bytes) so Wine anchors its dll path to `.anvil-engine/`
        let isoBin = isoRoot.appendingPathComponent("bin", isDirectory: true)
        let stockBin = stockRoot.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: isoBin, withIntermediateDirectories: true)
        let binEntries = (try? fm.contentsOfDirectory(at: stockBin, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
        for entry in binEntries {
            let dst = isoBin.appendingPathComponent(entry.lastPathComponent)
            let isSym = (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false
            if isSym {
                if let target = try? fm.destinationOfSymbolicLink(atPath: entry.path) {
                    try? fm.createSymbolicLink(atPath: dst.path, withDestinationPath: target)
                }
            } else {
                do {
                    try fm.linkItem(at: entry, to: dst)
                } catch {
                    try? fm.copyItem(at: entry, to: dst)
                }
            }
        }

        // Link SharedFrameworks into bottle root so wineserver's @loader_path/../../ always resolves
        let engineParent = stockRoot.deletingLastPathComponent()
        if let parentDylibs = try? fm.contentsOfDirectory(at: engineParent, includingPropertiesForKeys: nil) {
            for item in parentDylibs where item.pathExtension == "dylib" || item.pathExtension == "framework" {
                let dst = bottle.url.appendingPathComponent(item.lastPathComponent)
                // Keep bottle root clean — rely on DYLD_FALLBACK_LIBRARY_PATH + isoLib links below
                _ = dst
            }
        }

        // Mirror `lib/` entries, keeping `lib/wine` real so we can override DLLs/Unix modules per-bottle
        let isoLib = isoRoot.appendingPathComponent("lib", isDirectory: true)
        let stockLib = stockRoot.appendingPathComponent("lib", isDirectory: true)
        try fm.createDirectory(at: isoLib, withIntermediateDirectories: true)

        let libEntries = (try? fm.contentsOfDirectory(at: stockLib, includingPropertiesForKeys: nil)) ?? []
        for entry in libEntries {
            let name = entry.lastPathComponent
            if name == "wine" || name == "external" { continue }
            try? fm.createSymbolicLink(at: isoLib.appendingPathComponent(name), withDestinationURL: entry)
        }

        // Mirror `lib/wine/` subdirectories (x86_64-windows, i386-windows, x86_64-unix, etc.) with per-file symlinks
        let isoWine = isoLib.appendingPathComponent("wine", isDirectory: true)
        let stockWine = stockLib.appendingPathComponent("wine", isDirectory: true)
        try fm.createDirectory(at: isoWine, withIntermediateDirectories: true)

        let wineSubdirs = (try? fm.contentsOfDirectory(at: stockWine, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for sub in wineSubdirs {
            let name = sub.lastPathComponent
            let isDir = (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let dstSub = isoWine.appendingPathComponent(name, isDirectory: isDir)
            if isDir && (name == "x86_64-windows" || name == "i386-windows" || name == "x86_64-unix") {
                try fm.createDirectory(at: dstSub, withIntermediateDirectories: true)
                let files = (try? fm.contentsOfDirectory(at: sub, includingPropertiesForKeys: nil)) ?? []
                let hardLinkUnixFiles: Set<String> = [
                    "ntdll.so", "wine", "wine64", "wine-preloader", "wine64-preloader"
                ]
                for file in files {
                    let dstFile = dstSub.appendingPathComponent(file.lastPathComponent)
                    if name == "x86_64-unix" && hardLinkUnixFiles.contains(file.lastPathComponent) {
                        // APFS hard-link loader binaries & ntdll.so (0 extra bytes) so realpath(argv[0]) and dladdr()
                        // anchor Wine strictly inside `.anvil-engine-<backend>/` on WineCX 26.3+ and all engines!
                        let resolvedSource = file.resolvingSymlinksInPath()
                        do {
                            try fm.linkItem(at: resolvedSource, to: dstFile)
                        } catch {
                            try? fm.copyItem(at: resolvedSource, to: dstFile)
                        }
                    } else {
                        try? fm.createSymbolicLink(at: dstFile, withDestinationURL: file)
                    }
                }
            } else {
                try? fm.createSymbolicLink(at: dstSub, withDestinationURL: sub)
            }
        }

        // Overlay this bottle's chosen backend symlinks ONLY inside `<bottle>/.anvil-engine/lib/`
        switch backend {
        case .d3dmetal where isD3DMetalInstalled:
            let d3dmLib = AnvilPaths.d3dmetalDir.appendingPathComponent("lib", isDirectory: true)
            let d3dmExt = d3dmLib.appendingPathComponent("external", isDirectory: true)
            if fm.fileExists(atPath: d3dmExt.path) {
                try? fm.createSymbolicLink(at: isoLib.appendingPathComponent("external"), withDestinationURL: d3dmExt)
            }
            let d3dmWin64Dir = d3dmLib.appendingPathComponent("wine/x86_64-windows")
            let d3dmUnix64Dir = d3dmLib.appendingPathComponent("wine/x86_64-unix")
            let isoWin64 = isoWine.appendingPathComponent("x86_64-windows")
            let isoUnix64 = isoWine.appendingPathComponent("x86_64-unix")
            symlinkOverlayFiles(from: d3dmWin64Dir, into: isoWin64)
            symlinkOverlayFiles(from: d3dmUnix64Dir, into: isoUnix64)
            // Alias nvngx-on-metalfx.dll/.so as nvngx & _nvngx inside the isolated tree so Wine builtin
            // lookups (especially under Steam CEF isolation) resolve both PE and Unix forwarders cleanly.
            let nvngxPE = d3dmWin64Dir.appendingPathComponent("nvngx-on-metalfx.dll")
            if fm.fileExists(atPath: nvngxPE.path) {
                for alias in ["nvngx.dll", "_nvngx.dll"] {
                    let dst = isoWin64.appendingPathComponent(alias)
                    try? fm.removeItem(at: dst)
                    try? fm.createSymbolicLink(at: dst, withDestinationURL: nvngxPE)
                }
            }
            let nvngxUnix = d3dmUnix64Dir.appendingPathComponent("nvngx-on-metalfx.so")
            if fm.fileExists(atPath: nvngxUnix.path) {
                for alias in ["nvngx.so", "_nvngx.so"] {
                    let dst = isoUnix64.appendingPathComponent(alias)
                    try? fm.removeItem(at: dst)
                    try? fm.createSymbolicLink(at: dst, withDestinationURL: nvngxUnix)
                }
            }

        case .mullion where isMullionInstalled:
            symlinkOverlayFiles(from: AnvilPaths.mullionDir.appendingPathComponent("x86_64-windows"), into: isoWine.appendingPathComponent("x86_64-windows"))
            symlinkOverlayFiles(from: AnvilPaths.mullionDir.appendingPathComponent("i386-windows"), into: isoWine.appendingPathComponent("i386-windows"))
            symlinkOverlayFiles(from: AnvilPaths.mullionDir.appendingPathComponent("x86_64-unix"), into: isoWine.appendingPathComponent("x86_64-unix"))

        case .dxmt where isDXMTInstalled:
            symlinkOverlayFiles(from: AnvilPaths.dxmtDir.appendingPathComponent("x86_64-windows"), into: isoWine.appendingPathComponent("x86_64-windows"))
            symlinkOverlayFiles(from: AnvilPaths.dxmtDir.appendingPathComponent("i386-windows"), into: isoWine.appendingPathComponent("i386-windows"))
            symlinkOverlayFiles(from: AnvilPaths.dxmtDir.appendingPathComponent("x86_64-unix"), into: isoWine.appendingPathComponent("x86_64-unix"))

        default:
            // Stock engine external folder if it had one
            let stockExt = stockLib.appendingPathComponent("external")
            if fm.fileExists(atPath: stockExt.path) {
                try? fm.createSymbolicLink(at: isoLib.appendingPathComponent("external"), withDestinationURL: stockExt)
            }
        }

        try? stamp.write(
            to: isoRoot.appendingPathComponent(".anvil-tree-stamp"),
            atomically: true,
            encoding: .utf8
        )
        return isoRoot
    }

    private func symlinkOverlayFiles(from sourceDir: URL, into destDir: URL, excluding: Set<String> = []) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceDir.path) else { return }
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let items = (try? fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil)) ?? []
        for item in items {
            if excluding.contains(item.lastPathComponent.lowercased()) { continue }
            let dst = destDir.appendingPathComponent(item.lastPathComponent)
            try? fm.removeItem(at: dst)
            try? fm.createSymbolicLink(at: dst, withDestinationURL: item)
        }
    }

    private func stageSteamCEFDXVK(into cefDir: URL, bottle: Bottle, env: inout [String: String]) -> [String] {
        guard hasDXVKFullDXGI else { return [] }
        let fm = FileManager.default
        let dxvk64 = fm.fileExists(atPath: AnvilPaths.dxvkDir.appendingPathComponent("x64").path)
            ? AnvilPaths.dxvkDir.appendingPathComponent("x64")
            : AnvilPaths.dxvkDir.appendingPathComponent("x86_64-windows")
        var staged: [String] = []
        for dll in ["d3d11.dll", "d3d10core.dll", "dxgi.dll"] {
            let src = dxvk64.appendingPathComponent(dll)
            let dst = cefDir.appendingPathComponent(dll)
            if fm.fileExists(atPath: src.path) {
                let needsCopy: Bool = {
                    guard let srcSz = (try? fm.attributesOfItem(atPath: src.path)[.size] as? UInt64),
                          let dstSz = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? UInt64) else { return true }
                    return srcSz != dstSz
                }()
                if needsCopy {
                    try? fm.removeItem(at: dst)
                    _ = try? fm.copyItem(at: src, to: dst)
                }
                if fm.fileExists(atPath: dst.path) {
                    staged.append(dll)
                }
            }
        }
        let dxvkCacheURL = bottle.url.appendingPathComponent(".dxvk-cache", isDirectory: true)
        try? fm.createDirectory(at: dxvkCacheURL, withIntermediateDirectories: true)
        env["MVK_CONFIG_RESUME_LOST_DEVICE"] = "1"
        env["DXVK_STATE_CACHE_PATH"] = dxvkCacheURL.path
        env["DXVK_LOG_LEVEL"] = "none"
        return staged
    }

    func findSteamCEFDirectory(in bottle: Bottle) -> URL? {
        let fm = FileManager.default
        let candidates = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/bin/cef/cef.win64", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/bin/cef/cef.win64", isDirectory: true)
        ]
        for dir in candidates {
            if fm.fileExists(atPath: dir.appendingPathComponent("steamwebhelper.exe").path) {
                return dir
            }
        }
        return nil
    }

    func findSteamExecutable(in bottle: Bottle) -> URL? {
        let fm = FileManager.default
        let candidates = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steam.exe"),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/steam.exe")
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    func isSteamClientRunning() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-if", "steam\\.exe"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Helpers

    private func locateRedistLib(in root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator {
            if url.lastPathComponent == "D3DMetal.framework" {
                return url.deletingLastPathComponent().deletingLastPathComponent()
            }
            if url.pathExtension == "framework" || url.pathExtension == "app" || url.lastPathComponent == "gptk-sample" {
                enumerator.skipDescendants()
            }
        }
        return nil
    }

    private func findFiles(withExtension ext: String, under root: URL, maxDepth: Int) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let url as URL in enumerator {
            if enumerator.level > maxDepth { enumerator.skipDescendants(); continue }
            if url.pathExtension.lowercased() == ext { out.append(url) }
        }
        return out
    }

    private func killBottleWineserver(for bottle: Bottle, oldManifest: DeployedLayerManifest, engine: InstalledEngine) {
        let fm = FileManager.default
        let oldIsoServer = isolatedEngineURL(for: bottle, backend: oldManifest.backend)
            .appendingPathComponent("bin/wineserver").path
        let candidates = [oldIsoServer, engine.wineserverPath]
        guard let serverPath = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else { return }

        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = bottle.path
        env["WINEDEBUG"] = "-all"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: serverPath)
        proc.arguments = ["-k"]
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {}

        // Also terminate any orphaned steamwebhelper/steam processes when switching backends on a Steam bottle
        // so stale Chromium IPC shared-memory mappings cannot block the next Steam launch.
        if findSteamCEFDirectory(in: bottle) != nil {
            let pkill = Process()
            pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            pkill.arguments = ["-9", "-if", "steamwebhelper\\.exe|steam\\.exe"]
            pkill.standardOutput = FileHandle.nullDevice
            pkill.standardError = FileHandle.nullDevice
            try? pkill.run()
            pkill.waitUntilExit()
        }

        // Wait briefly for the previous wineserver to release its prefix socket before starting the new backend
        Thread.sleep(forTimeInterval: 0.4)
    }

    private func cleanDeployedDLLs(_ manifest: DeployedLayerManifest, in bottle: Bottle, engine: InstalledEngine) {
        let fm = FileManager.default
        let engineWin64 = engine.wineRootURL.appendingPathComponent("lib/wine/x86_64-windows")
        let engineWin32 = engine.wineRootURL.appendingPathComponent("lib/wine/i386-windows")

        for (files, dir, builtinDir) in [
            (manifest.deployedSystem32Files, bottle.system32URL, engineWin64),
            (manifest.deployedSyswow64Files, bottle.syswow64URL, engineWin32)
        ] {
            for filename in files {
                let target = dir.appendingPathComponent(filename)
                try? fm.removeItem(at: target)
                let builtin = builtinDir.appendingPathComponent(filename)
                if fm.fileExists(atPath: builtin.path) {
                    try? fm.copyItem(at: builtin, to: target)
                }
            }
        }

        if let cefDirPath = manifest.deployedSteamCEFDir,
           let cefFiles = manifest.deployedSteamCEFFiles {
            let cefDir = URL(fileURLWithPath: cefDirPath)
            for filename in cefFiles {
                try? fm.removeItem(at: cefDir.appendingPathComponent(filename))
            }
        }
    }

    private func copyDLLs(from sourceDir: URL, to destDir: URL) -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceDir.path) else { return [] }
        try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var copied: [String] = []
        let files = (try? fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension.lowercased() == "dll" {
            let dst = destDir.appendingPathComponent(file.lastPathComponent)
            try? fm.removeItem(at: dst)
            if (try? fm.copyItem(at: file, to: dst)) != nil {
                copied.append(file.lastPathComponent)
            }
        }
        return copied
    }

    private func copyMatchingSubfolders(from root: URL, into destination: URL, names: [String]) throws {
        let fm = FileManager.default
        let targetSet = Set(names)
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }

        for case let item as URL in enumerator where targetSet.contains(item.lastPathComponent) {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                let dst = destination.appendingPathComponent(item.lastPathComponent)
                try? fm.removeItem(at: dst)
                try fm.copyItem(at: item, to: dst)
                enumerator.skipDescendants()
            }
        }
    }
}
