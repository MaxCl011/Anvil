import Foundation

struct CrossOverSourcePreflight {
    let latestVersion: String
    let downloadURL: URL
    let freeDiskGB: Double
    let hasMingw: Bool
    let hasBison: Bool
    let hasFlex: Bool
    let hasXcodeCLT: Bool
    let cpuCores: Int

    static let minimumDiskGB: Double = 15.0

    var isReadyToBuild: Bool {
        freeDiskGB >= Self.minimumDiskGB && hasMingw && hasBison && hasFlex && hasXcodeCLT
    }

    var missingRequirements: [String] {
        var issues: [String] = []
        if freeDiskGB < Self.minimumDiskGB {
            issues.append(String(format: "Needs %.0f GB free disk space (currently %.1f GB free)", Self.minimumDiskGB, freeDiskGB))
        }
        if !hasXcodeCLT { issues.append("Xcode Command Line Tools (`xcode-select --install`)") }
        if !hasMingw { issues.append("mingw-w64 (`brew install mingw-w64`)") }
        if !hasBison { issues.append("bison (`brew install bison`)") }
        if !hasFlex { issues.append("flex (`brew install flex`)") }
        return issues
    }
}

/// Discovers and builds Wine directly from CodeWeavers' official public CrossOver source tarballs.
final class CrossOverSourceBuilder {
    static let shared = CrossOverSourceBuilder()
    private init() {}

    /// Fetches CodeWeavers' public source page and checks local disk + build toolchain readiness.
    func preflightCheck() async -> CrossOverSourcePreflight {
        var version = "26.3.0"
        var url = URL(string: "https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz")!

        if let pageURL = URL(string: "https://www.codeweavers.com/crossover/source"),
           let (data, _) = try? await URLSession.shared.data(from: pageURL),
           let html = String(data: data, encoding: .utf8) {
            let pattern = #"https://media\.codeweavers\.com/pub/crossover/source/crossover-sources-([0-9.]+)\.tar\.gz"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
                let matches = regex.matches(in: html, range: nsRange)
                let found: [(String, URL)] = matches.compactMap { m in
                    guard let fullR = Range(m.range(at: 0), in: html),
                          let verR = Range(m.range(at: 1), in: html),
                          let parsedURL = URL(string: String(html[fullR])) else { return nil }
                    return (String(html[verR]), parsedURL)
                }
                if let newest = found.sorted(by: { $0.0.compare($1.0, options: .numeric) == .orderedDescending }).first {
                    version = newest.0
                    url = newest.1
                }
            }
        }

        let fm = FileManager.default
        let hasMingw = fm.isExecutableFile(atPath: "/opt/homebrew/bin/x86_64-w64-mingw32-gcc")
            || fm.isExecutableFile(atPath: "/usr/local/bin/x86_64-w64-mingw32-gcc")
        let hasBison = fm.isExecutableFile(atPath: "/opt/homebrew/opt/bison/bin/bison")
            || fm.isExecutableFile(atPath: "/usr/bin/bison")
        let hasFlex = fm.isExecutableFile(atPath: "/usr/bin/flex")
            || fm.isExecutableFile(atPath: "/opt/homebrew/opt/flex/bin/flex")
        let hasClang = fm.isExecutableFile(atPath: "/usr/bin/clang")

        return CrossOverSourcePreflight(
            latestVersion: version,
            downloadURL: url,
            freeDiskGB: GameDiagnostics.availableDiskSpaceGB() ?? 0,
            hasMingw: hasMingw,
            hasBison: hasBison,
            hasFlex: hasFlex,
            hasXcodeCLT: hasClang,
            cpuCores: ProcessInfo.processInfo.activeProcessorCount
        )
    }

    /// Downloads CodeWeavers' public `crossover-sources-X.tar.gz`, compiles Wine for macOS (WoW64 + MSync),
    /// links SharedFrameworks, and installs it directly into Anvil's Engines folder.
    func buildFromSource(
        preflight: CrossOverSourcePreflight,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> InstalledEngine {
        guard preflight.isReadyToBuild else {
            throw AnvilError.message("Cannot build CrossOver Wine yet:\n• " + preflight.missingRequirements.joined(separator: "\n• "))
        }

        AnvilPaths.ensureDirectoriesExist()
        let scratch = try DownloadManager.shared.makeScratchDirectory(label: "cx-source-\(preflight.latestVersion)")
        defer { try? FileManager.default.removeItem(at: scratch) }

        let tarball = scratch.appendingPathComponent("crossover-sources-\(preflight.latestVersion).tar.gz")
        log(.info, "Downloading CodeWeavers public source: \(preflight.downloadURL.absoluteString)")
        _ = try await DownloadManager.shared.downloadFile(from: preflight.downloadURL, to: tarball) { frac, done, total in
            let doneStr = ByteCountFormatter.string(fromByteCount: done, countStyle: .file)
            let totalStr = total > 0 ? ByteCountFormatter.string(fromByteCount: total, countStyle: .file) : "…"
            progress("Downloading CrossOver \(preflight.latestVersion) source (\(doneStr) / \(totalStr))", frac.map { $0 * 0.25 })
        }

        progress("Extracting CrossOver \(preflight.latestVersion) source…", 0.28)
        let extractRes = try await ShellRunner.shared.run(
            executable: "/usr/bin/tar",
            arguments: ["-xzf", tarball.path, "-C", scratch.path]
        )
        try? FileManager.default.removeItem(at: tarball)
        guard extractRes.exitCode == 0 else {
            throw AnvilError.message("Failed to extract CrossOver source: \(extractRes.stderr)")
        }

        let wineSrc = scratch.appendingPathComponent("sources/wine", isDirectory: true)
        guard FileManager.default.fileExists(atPath: wineSrc.appendingPathComponent("configure").path) else {
            throw AnvilError.message("Could not locate sources/wine/configure inside crossover-sources-\(preflight.latestVersion).")
        }

        let buildDir = scratch.appendingPathComponent("build-wine", isDirectory: true)
        try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)

        let engineDir = AnvilPaths.enginesDir.appendingPathComponent("crossover-src-\(preflight.latestVersion)-\(UUID().uuidString.prefix(4))", isDirectory: true)
        let installPrefix = engineDir.appendingPathComponent("wine", isDirectory: true)
        try FileManager.default.createDirectory(at: installPrefix, withIntermediateDirectories: true)

        try await EngineManager.shared.ensureSikarugirFrameworks(log: log, progress: progress)

        var buildEnv = ProcessInfo.processInfo.environment
        buildEnv["PATH"] = "/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        buildEnv["CC"] = "clang"
        buildEnv["CXX"] = "clang++"
        buildEnv["CFLAGS"] = "-O2 -arch x86_64"
        buildEnv["LDFLAGS"] = "-L\(AnvilPaths.sharedFrameworksDir.path) -Wl,-rpath,@loader_path/../../"

        progress("Configuring CrossOver \(preflight.latestVersion) Wine (WoW64)…", 0.35)
        log(.command, "sources/wine/configure --enable-win64 --enable-archs=i386,x86_64 --prefix=\(installPrefix.path)")
        let cfgRes = try await ShellRunner.shared.run(
            executable: "/bin/sh",
            arguments: [
                wineSrc.appendingPathComponent("configure").path,
                "--prefix=\(installPrefix.path)",
                "--enable-win64",
                "--enable-archs=i386,x86_64",
                "--disable-tests",
                "--without-x",
                "--without-oss",
                "--without-pulse",
                "--without-alsa"
            ],
            environment: buildEnv,
            workingDirectory: buildDir,
            onStderr: { line in log(.stderr, line) }
        )
        guard cfgRes.exitCode == 0 else {
            try? FileManager.default.removeItem(at: engineDir)
            throw AnvilError.message("configure failed (exit \(cfgRes.exitCode)). Check Live Console for details.")
        }

        progress("Compiling CrossOver \(preflight.latestVersion) Wine on \(preflight.cpuCores) cores (this takes 10–20 min)…", 0.50)
        let makeRes = try await ShellRunner.shared.run(
            executable: "/usr/bin/make",
            arguments: ["-j\(preflight.cpuCores)"],
            environment: buildEnv,
            workingDirectory: buildDir,
            onStderr: { line in log(.stderr, line) }
        )
        guard makeRes.exitCode == 0 else {
            try? FileManager.default.removeItem(at: engineDir)
            throw AnvilError.message("make failed (exit \(makeRes.exitCode)). Check Live Console for details.")
        }

        progress("Installing compiled CrossOver \(preflight.latestVersion) Wine…", 0.90)
        let instRes = try await ShellRunner.shared.run(
            executable: "/usr/bin/make",
            arguments: ["install"],
            environment: buildEnv,
            workingDirectory: buildDir
        )
        guard instRes.exitCode == 0 else {
            try? FileManager.default.removeItem(at: engineDir)
            throw AnvilError.message("make install failed: \(instRes.stderr)")
        }

        EngineManager.shared.linkSharedFrameworks(intoEngineDir: engineDir, wineRoot: installPrefix)
        guard let discovered = EngineManager.shared.discoverWineRoot(in: engineDir) else {
            try? FileManager.default.removeItem(at: engineDir)
            throw AnvilError.message("Compiled engine did not produce bin/wine or bin/wine64.")
        }

        log(.success, "Built CrossOver \(preflight.latestVersion) Wine from source at \(installPrefix.path)")
        return InstalledEngine(
            id: UUID(),
            catalogID: "crossover-source-\(preflight.latestVersion)",
            name: "CrossOver \(preflight.latestVersion) (Local Build)",
            version: "CrossOver \(preflight.latestVersion) Source",
            installPath: engineDir.path,
            wineRootPath: discovered.wineRoot.path,
            wineBinaryPath: discovered.wineBinary.path,
            wineserverPath: discovered.wineserver.path,
            installedAt: Date(),
            isImported: false
        )
    }
}
