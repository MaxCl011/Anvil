import Foundation

final class BottleManager {
    static let shared = BottleManager()
    private let prewarmLock = NSLock()
    private var prewarmedBottles: Set<UUID> = []
    private init() {}

    func loadBottles() -> [Bottle] {
        guard let data = try? Data(contentsOf: AnvilPaths.bottlesMetadataFile),
              let bottles = try? JSONDecoder().decode([Bottle].self, from: data) else {
            return []
        }
        return bottles
    }

    func saveBottles(_ bottles: [Bottle]) {
        AnvilPaths.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(bottles) {
            try? data.write(to: AnvilPaths.bottlesMetadataFile, options: .atomic)
        }
    }

    /// Builds the full Wine + Graphics + Performance environment for executing inside a bottle
    func buildEnvironment(
        for bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        program: ProgramProfile? = nil,
        wineRootOverride: URL? = nil,
        wineBinaryOverride: String? = nil,
        wineserverOverride: String? = nil,
        extraEnv: [String: String] = [:]
    ) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Strip Xcode / host debugger DYLD injection vars so Rosetta Wine & Steam processes never inherit
        // libViewDebuggerSupport / MainThreadChecker / IDE framework overrides.
        for key in [
            "DYLD_INSERT_LIBRARIES",
            "DYLD_LIBRARY_PATH",
            "DYLD_FRAMEWORK_PATH",
            "DYLD_FALLBACK_FRAMEWORK_PATH",
            "DYLD_IMAGE_SUFFIX",
            "NSUnbufferedIO"
        ] {
            env.removeValue(forKey: key)
        }
        let effectiveRoot = wineRootOverride ?? engine.wineRootURL
        let engineBin = effectiveRoot.appendingPathComponent("bin").path
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(engineBin):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"

        env["WINEPREFIX"] = bottle.path
        env["WINEARCH"] = "win64"
        env["WINE"] = wineBinaryOverride ?? engine.wineBinaryPath
        env["WINESERVER"] = wineserverOverride ?? engine.wineserverPath
        env["WINEDEBUG"] = settings.wineDebugLevel
        // Silence noisy 150-line MoltenVK extension dump on every Wine process startup
        env["MVK_CONFIG_LOG_LEVEL"] = "0"
        // Disable Metal shader validation overhead and skip redundant Linux menu builder on macOS
        env["MTL_SHADER_VALIDATION"] = "0"
        env["WINEDLLOVERRIDES"] = "winemenubuilder.exe=d"

        // Always provide isolated + stock engine + SharedFrameworks library search paths for direct Rosetta execution
        let libExt = effectiveRoot.appendingPathComponent("lib/external").path
        let libRoot = effectiveRoot.appendingPathComponent("lib").path
        let stockLib = engine.wineRootURL.appendingPathComponent("lib").path
        let engineParent = engine.wineRootURL.deletingLastPathComponent().path
        let sharedFW = AnvilPaths.sharedFrameworksDir.path
        env["DYLD_FALLBACK_LIBRARY_PATH"] = "\(libExt):\(libRoot):\(stockLib):\(engineParent):\(sharedFW):/usr/lib"

        // Synchronization
        env.removeValue(forKey: "WINEMSYNC")
        env.removeValue(forKey: "WINEESYNC")
        switch bottle.syncMode {
        case .msync:
            env["WINEMSYNC"] = "1"
        case .esync:
            env["WINEESYNC"] = "1"
        case .none:
            break
        }

        // Apple Silicon / Rosetta 2 AVX support (critical for modern DX12 games)
        if bottle.advertiseAVX {
            env["ROSETTA_ADVERTISE_AVX"] = "1"
        }

        // Metal Performance HUD
        if bottle.metalHUD {
            env["MTL_HUD_ENABLED"] = "1"
        } else {
            env.removeValue(forKey: "MTL_HUD_ENABLED")
        }

        // Graphics backend specific env
        for (k, v) in extraEnv {
            if k == "WINEDLLOVERRIDES", let existing = env[k], !existing.isEmpty {
                env[k] = "\(existing);\(v)"
            } else if k == "DYLD_FALLBACK_LIBRARY_PATH", let existing = env[k], !existing.isEmpty {
                env[k] = "\(v):\(existing)"
            } else {
                env[k] = v
            }
        }

        // Bottle-level custom env vars
        for item in bottle.customEnvVars where item.isEnabled && !item.key.trimmingCharacters(in: .whitespaces).isEmpty {
            env[item.key.trimmingCharacters(in: .whitespaces)] = item.value
        }

        // Program-level custom env vars (highest priority)
        if let program {
            for item in program.customEnvVars where item.isEnabled && !item.key.trimmingCharacters(in: .whitespaces).isEmpty {
                env[item.key.trimmingCharacters(in: .whitespaces)] = item.value
            }
        }

        return env
    }

    /// Creates and initializes a new 64-bit Wine prefix with wineboot, Windows version, and Retina settings
    func createBottle(
        name: String,
        engine: InstalledEngine,
        windowsVersion: WindowsVersion,
        graphicsBackend: GraphicsBackend,
        syncMode: SyncMode,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void,
        progress: @escaping @Sendable (String, Double?) -> Void
    ) async throws -> Bottle {
        AnvilPaths.ensureDirectoriesExist()
        let safeFolder = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = "\(safeFolder.isEmpty ? "Bottle" : safeFolder)-\(UUID().uuidString.prefix(6))"
        let bottleURL = AnvilPaths.bottlesDir.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: bottleURL, withIntermediateDirectories: true)

        let bottle = Bottle(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            path: bottleURL.path,
            engineID: engine.id,
            windowsVersion: windowsVersion,
            graphicsBackend: graphicsBackend,
            syncMode: syncMode
        )

        progress("Initializing Wine prefix (\(name))…", 0.25)
        log(.info, "Creating bottle '\(bottle.name)' using \(engine.name)…")

        let baseEnv = buildEnvironment(for: bottle, engine: engine, settings: settings)
        let bootResult = try await ShellRunner.shared.run(
            executable: engine.wineBinaryPath,
            arguments: ["wineboot", "--init"],
            environment: baseEnv,
            useRosetta: true,
            onStdout: { line in log(.stdout, line.trimmingCharacters(in: .newlines)) },
            onStderr: { line in log(.stderr, line.trimmingCharacters(in: .newlines)) }
        )

        let system32Exists = FileManager.default.fileExists(atPath: bottle.system32URL.path)
        guard bootResult.exitCode == 0 && system32Exists else {
            try? FileManager.default.removeItem(at: bottleURL)
            let detail = bootResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw AnvilError.message(
                "Failed to initialize bottle with \(engine.name) (exit \(bootResult.exitCode)). "
                + (detail.isEmpty ? "Wine did not create drive_c/windows/system32." : detail)
            )
        }

        progress("Setting Windows version to \(windowsVersion.displayName)…", 0.65)
        try? await applyWindowsVersion(windowsVersion, bottle: bottle, engine: engine, settings: settings, log: log)

        progress("Staging \(graphicsBackend.displayName) graphics layer (per-bottle)…", 0.85)
        _ = try? GraphicsLayerManager.shared.prepareBottleRuntime(graphicsBackend, for: bottle, engine: engine, log: log)

        progress("Bottle ready", 1.0)
        log(.success, "Bottle '\(bottle.name)' initialized at \(bottle.path)")
        return bottle
    }

    func applyWindowsVersion(
        _ version: WindowsVersion,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws {
        let env = buildEnvironment(for: bottle, engine: engine, settings: settings)
        log(.command, "winecfg -v \(version.rawValue)")
        _ = try await ShellRunner.shared.run(
            executable: engine.wineBinaryPath,
            arguments: ["winecfg", "-v", version.rawValue],
            environment: env,
            useRosetta: true
        )
    }

    func applyRetinaMode(
        enabled: Bool,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws {
        let env = buildEnvironment(for: bottle, engine: engine, settings: settings)
        let flag = enabled ? "y" : "n"
        log(.command, "reg add HKCU\\Software\\Wine\\Mac Driver /v RetinaMode /d \(flag)")
        _ = try await ShellRunner.shared.run(
            executable: engine.wineBinaryPath,
            arguments: ["reg", "add", "HKCU\\Software\\Wine\\Mac Driver", "/v", "RetinaMode", "/t", "REG_SZ", "/d", flag, "/f"],
            environment: env,
            useRosetta: true
        )
    }

    /// Silently pre-warms a bottle once per session in the background:
    /// 1. Stages `.anvil-engine-<backend>` & graphics DLLs ahead of time
    /// 2. Starts persistent `wineserver -p300`
    /// 3. Runs a silent, windowless `wine cmd /c exit` to finish any pending prefix updates,
    ///    warm Rosetta 2's translation cache, and boot Wine background services into RAM
    /// 4. Lightly primes the macOS page cache for the graphics DLLs and primary pinned game binaries
    func prewarmBottle(
        _ bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings
    ) {
        guard FileManager.default.fileExists(atPath: bottle.driveCURL.path) else { return }

        prewarmLock.lock()
        let alreadyWarmed = prewarmedBottles.contains(bottle.id)
        if !alreadyWarmed {
            prewarmedBottles.insert(bottle.id)
        }
        prewarmLock.unlock()

        DispatchQueue.global(qos: .utility).async {
            // Preserve already-staged backend when set to Auto, or infer from the first pinned game
            var prewarmBackend = bottle.graphicsBackend
            var sampleExePath: String? = bottle.pinnedPrograms.first?.executablePath
            if bottle.graphicsBackend == .auto,
               let data = try? Data(contentsOf: bottle.deployedLayerManifestURL),
               let manifest = try? JSONDecoder().decode(DeployedLayerManifest.self, from: data),
               GraphicsLayerManager.shared.isBackendAvailable(manifest.backend) {
                prewarmBackend = manifest.backend
                sampleExePath = nil
            }

            // Repair HKCU\Software\Wow6432Node\Valve -> Software\Valve #link before starting wineserver
            self.ensureSteamWow64RegistryLinkIfNeeded(
                for: bottle,
                wineserverPath: engine.wineserverPath,
                environment: self.buildEnvironment(for: bottle, engine: engine, settings: settings),
                log: { _, _ in }
            )

            guard let runtime = try? GraphicsLayerManager.shared.prepareBottleRuntime(
                prewarmBackend,
                for: bottle,
                engine: engine,
                executablePath: sampleExePath,
                log: { _, _ in }
            ) else { return }

            var env = self.buildEnvironment(
                for: bottle,
                engine: engine,
                settings: settings,
                wineRootOverride: runtime.wineRootURL,
                wineBinaryOverride: runtime.wineBinaryPath,
                wineserverOverride: runtime.wineserverPath,
                extraEnv: runtime.environment
            )
            env["WINEDEBUG"] = "-all"

            // Always keep wineserver hot (idempotent if already running)
            self.ensureWarmWineserver(wineserverPath: runtime.wineserverPath, environment: env, persistSeconds: 300)

            // Only run the silent Wine service + Rosetta cold-boot pass once per bottle session
            if !alreadyWarmed {
                self.runSilentWineWarmup(wineBinaryPath: runtime.wineBinaryPath, environment: env, workingDirectory: bottle.driveCURL)
                self.warmPageCache(for: bottle, runtime: runtime)
            }
        }
    }

    func clearPrewarmCache(for bottleID: UUID? = nil) {
        prewarmLock.lock()
        if let bottleID {
            prewarmedBottles.remove(bottleID)
        } else {
            prewarmedBottles.removeAll()
        }
        prewarmLock.unlock()
    }

    private func runSilentWineWarmup(wineBinaryPath: String, environment: [String: String], workingDirectory: URL) {
        guard FileManager.default.isExecutableFile(atPath: wineBinaryPath) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: wineBinaryPath)
        proc.arguments = ["cmd", "/c", "exit"]
        proc.environment = environment
        proc.currentDirectoryURL = workingDirectory
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {}
    }

    /// Low-priority sequential read of core graphics DLLs and primary game binary (capped at 48 MB)
    /// so macOS Unified Buffer Cache already holds them hot in RAM when the user clicks Play.
    private func warmPageCache(for bottle: Bottle, runtime: PreparedBottleRuntime) {
        var candidates: [URL] = [
            bottle.system32URL.appendingPathComponent("d3d11.dll"),
            bottle.system32URL.appendingPathComponent("dxgi.dll"),
            runtime.wineRootURL.appendingPathComponent("lib/wine/x86_64-unix/winemetal.so")
        ]
        if let firstExe = bottle.pinnedPrograms.first?.executablePath {
            let exeURL = URL(fileURLWithPath: firstExe)
            candidates.append(exeURL)
            let dir = exeURL.deletingLastPathComponent()
            for common in ["UnityPlayer.dll", "GameAssembly.dll"] {
                candidates.append(dir.appendingPathComponent(common))
            }
        }

        let maxTotalBytes = 48 * 1024 * 1024
        var readSoFar = 0
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            guard readSoFar < maxTotalBytes else { break }
            guard let fh = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? fh.close() }
            while readSoFar < maxTotalBytes {
                let chunk = fh.readData(ofLength: 1024 * 1024)
                if chunk.isEmpty { break }
                readSoFar += chunk.count
            }
        }
    }

    private func syncSteamCEFIsolationRegistry(
        for bottle: Bottle,
        runtime: PreparedBottleRuntime,
        environment: [String: String],
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async {
        let fm = FileManager.default
        let stampURL = bottle.url.appendingPathComponent(".anvil-steam-cef-reg-mode")
        let currentStamp = (try? String(contentsOf: stampURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let desiredStamp: String
        let regBody: String?

        if runtime.steamCEFIsolationActive {
            desiredStamp = "metal-cef-dxvk-native-v3"
            // Clear global d3d11/d3d12/dxgi overrides so ALL games load the bottle's full builtin
            // D3DMetal / Mullion / DXMT DLLs from `.anvil-engine-<backend>/lib/wine/x86_64-windows/`,
            // while ONLY `steamwebhelper.exe` loads native DXVK d3d11/d3d10core/dxgi from `cef.win64/`,
            // forces Wine builtin `vulkan-1` (Valve ships a native Windows cef.win64/vulkan-1.dll that
            // crashes on a NULL ICD pointer under Sikarugir Wine 10.0 when DXVK loads it), and disables
            // D3D12 + NVAPI (D3DMetal's nvapi64.so conflicts with DXVK dxgi.dll in CEF).
            regBody = """
            Windows Registry Editor Version 5.00\r
            \r
            [HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r
            "d3d11"=-\r
            "d3d10core"=-\r
            "dxgi"=-\r
            "d3d12"=-\r
            "d3d12core"=-\r
            \r
            [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper.exe\\DllOverrides]\r
            "d3d11"="native"\r
            "d3d10core"="native"\r
            "dxgi"="native"\r
            "vulkan-1"="builtin"\r
            "d3d12"=""\r
            "d3d12core"=""\r
            "nvapi64"=""\r
            "nvapi"=""\r
            "nvngx"=""\r
            "_nvngx"=""\r
            """
        } else if !currentStamp.isEmpty && currentStamp != "default" {
            desiredStamp = "default"
            regBody = """
            Windows Registry Editor Version 5.00\r
            \r
            [HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r
            "d3d11"=-\r
            "d3d10core"=-\r
            "dxgi"=-\r
            "d3d12"=-\r
            "d3d12core"=-\r
            \r
            [-HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper.exe\\DllOverrides]\r
            """
        } else {
            return
        }

        guard currentStamp != desiredStamp, let regBody else { return }

        let tempDir = bottle.driveCURL.appendingPathComponent("windows/temp", isDirectory: true)
        try? fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let regFileURL = tempDir.appendingPathComponent("anvil-cef-overrides.reg")
        defer { try? fm.removeItem(at: regFileURL) }

        do {
            try regBody.write(to: regFileURL, atomically: true, encoding: .utf8)
            var regEnv = environment
            regEnv["WINEDEBUG"] = "-all"
            let res = try await ShellRunner.shared.run(
                executable: runtime.wineBinaryPath,
                arguments: ["regedit", "/S", "C:\\windows\\temp\\anvil-cef-overrides.reg"],
                environment: regEnv,
                workingDirectory: bottle.driveCURL,
                useRosetta: true
            )
            if res.exitCode == 0 {
                try? desiredStamp.write(to: stampURL, atomically: true, encoding: .utf8)
            } else {
                log(.warning, "Could not update Steam CEF DLL overrides in Wine registry (exit \(res.exitCode)).")
            }
        } catch {
            log(.warning, "Failed to write Steam CEF registry overrides: \(error.localizedDescription)")
        }
    }

    /// Repairs bottles where `HKCU\Software\Wow6432Node` exists (e.g. migrated from CrossOver) by linking
    /// `HKCU\Software\Wow6432Node\Valve` -> `HKCU\Software\Valve` via a native Wine registry `#link`.
    /// Without this, 64-bit `steam_api64.dll` (opening `Valve\Steam\ActiveProcess` with `KEY_WOW64_32KEY`)
    /// never falls back to `HKCU\Software\Valve\Steam` and fails with "Unable to initialize SteamAPI".
    private func ensureSteamWow64RegistryLinkIfNeeded(
        for bottle: Bottle,
        wineserverPath: String,
        environment: [String: String],
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) {
        guard GraphicsLayerManager.shared.findSteamCEFDirectory(in: bottle) != nil else { return }
        let userRegURL = bottle.url.appendingPathComponent("user.reg")
        guard let initialText = try? String(contentsOf: userRegURL, encoding: .utf8) else { return }

        // Only needed if HKCU\Software\Wow6432Node exists in this bottle's registry
        guard initialText.range(of: "[Software\\\\Wow6432Node\\\\", options: .caseInsensitive) != nil else {
            return
        }

        // Fast-path: already linked properly
        if hasValidWow64ValveLink(in: initialText) {
            return
        }

        // Flush and stop wineserver so our user.reg #link edit is loaded cleanly instead of overwritten
        if FileManager.default.isExecutableFile(atPath: wineserverPath) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: wineserverPath)
            proc.arguments = ["-k"]
            proc.environment = environment
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            Thread.sleep(forTimeInterval: 0.35)
        }

        guard let text = try? String(contentsOf: userRegURL, encoding: .utf8),
              !hasValidWow64ValveLink(in: text) else { return }

        // Detect user SID root from header: `;; All keys relative to REGISTRY\\User\\S-1-5-21-...`
        var baseNT = "\\Registry\\User\\S-1-5-21-0-0-0-1000"
        if let regex = try? NSRegularExpression(pattern: ";;\\s*All keys relative to\\s+(\\S+)", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           match.numberOfRanges >= 2,
           let range = Range(match.range(at: 1), in: text) {
            var rawBase = String(text[range]).replacingOccurrences(of: "\\\\", with: "\\")
            if !rawBase.hasPrefix("\\") { rawBase = "\\" + rawBase }
            if rawBase.lowercased().hasPrefix("\\registry\\") {
                rawBase = "\\Registry\\" + rawBase.dropFirst("\\registry\\".count)
            }
            baseNT = rawBase
        }

        let targetPath = baseNT + "\\Software\\Valve"
        let utf16Bytes: [UInt8] = targetPath.utf16.flatMap { unit -> [UInt8] in
            [UInt8(unit & 0xFF), UInt8((unit >> 8) & 0xFF)]
        }
        let hexString = utf16Bytes.map { String(format: "%02x", $0) }.joined(separator: ",")

        // Strip any existing [Software\\Wow6432Node\\Valve...] sections
        var outputLines: [String] = []
        var skipping = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("[") {
                let lower = line.lowercased()
                skipping = lower.hasPrefix("[software\\\\wow6432node\\\\valve]")
                    || lower.hasPrefix("[software\\\\wow6432node\\\\valve\\\\")
            }
            if !skipping {
                outputLines.append(line)
            }
        }

        let timestamp = Int(Date().timeIntervalSince1970)
        let linkBlock = """

        [Software\\\\Wow6432Node\\\\Valve] \(timestamp)
        #link
        "SymbolicLinkValue"=hex(6):\(hexString)

        """
        let updated = outputLines.joined(separator: "\n") + linkBlock
        do {
            try updated.write(to: userRegURL, atomically: true, encoding: .utf8)
            clearPrewarmCache(for: bottle.id)
            log(.info, "Linked HKCU\\Software\\Wow6432Node\\Valve → HKCU\\Software\\Valve so 64-bit SteamAPI games detect Steam.")
        } catch {
            log(.warning, "Could not update Steam Wow6432Node registry link: \(error.localizedDescription)")
        }
    }

    private func hasValidWow64ValveLink(in userRegText: String) -> Bool {
        let lines = userRegText.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            if line.lowercased().hasPrefix("[software\\\\wow6432node\\\\valve]") {
                let window = lines[(i + 1)..<min(lines.count, i + 6)]
                let hasLinkTag = window.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == "#link" }
                let hasSymVal = window.contains { $0.contains("\"SymbolicLinkValue\"=hex(6):") }
                if hasLinkTag && hasSymVal {
                    return true
                }
            }
        }
        return false
    }

    private func ensureWarmWineserver(wineserverPath: String, environment: [String: String], persistSeconds: Int = 180) {
        guard FileManager.default.isExecutableFile(atPath: wineserverPath) else { return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: wineserverPath)
        proc.arguments = ["-p\(persistSeconds)"]
        proc.environment = environment
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }

    /// Launches a Windows executable (.exe) or installer (.msi) inside the bottle using an isolated per-bottle graphics shim
    func runExecutable(
        path: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        program: ProgramProfile? = nil,
        onSpawned: (@Sendable (Int32) -> Void)? = nil,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws -> CommandResult {
        return try await runExecutableInternal(
            path: path,
            arguments: arguments,
            workingDirectory: workingDirectory,
            bottle: bottle,
            engine: engine,
            settings: settings,
            program: program,
            steamBootstrapRetriesRemaining: 2,
            onSpawned: onSpawned,
            log: log
        )
    }

    private func runExecutableInternal(
        path: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        program: ProgramProfile? = nil,
        steamBootstrapRetriesRemaining: Int,
        onSpawned: (@Sendable (Int32) -> Void)? = nil,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws -> CommandResult {
        let matchedProfile = GameProfileDatabase.match(forExecutablePath: path)
        if let matchedProfile {
            log(.info, "Matched Game Profile: \(matchedProfile.title) — \(matchedProfile.notes)")
        }

        // If this is a Steam-DRM game installed inside steamapps/common/ (e.g. Geometry Dash),
        // route the launch through `steam.exe -applaunch <appid>` so Steam authenticates DRM and opens the game cleanly.
        let steamLaunch = resolveSteamAppLaunch(forExecutablePath: path, in: bottle)
        let effectiveExecutablePath = steamLaunch?.steamExePath ?? path
        if let steamLaunch {
            log(.info, "Detected Steam-DRM game (AppID \(steamLaunch.appID)) — launching via Steam (-applaunch \(steamLaunch.appID)).")
        }

        let activeBackend = program?.graphicsOverride ?? bottle.graphicsBackend
        let backendHintPath: String = {
            if activeBackend == .auto, steamLaunch != nil {
                let gameResolved = GraphicsLayerManager.shared.resolveBackend(.auto, forEngine: engine, forExecutablePath: path)
                if gameResolved == .mullion || gameResolved == .d3dmetal {
                    return path
                }
            }
            return effectiveExecutablePath
        }()
        let runtime = try GraphicsLayerManager.shared.prepareBottleRuntime(
            activeBackend,
            for: bottle,
            engine: engine,
            executablePath: backendHintPath,
            log: log
        )
        let resolvedBackend = runtime.resolvedBackend
        var layerEnv = runtime.environment

        if let matchedProfile {
            for (k, v) in matchedProfile.extraEnv {
                layerEnv[k] = v
            }
        }

        let steamBackgroundEnv = buildEnvironment(
            for: bottle,
            engine: engine,
            settings: settings,
            wineRootOverride: runtime.wineRootURL,
            wineBinaryOverride: runtime.wineBinaryPath,
            wineserverOverride: runtime.wineserverPath,
            extraEnv: runtime.environment
        )

        if bottle.autoLoadLocalDLLs, let localOverrides = detectLocalDLLOverrides(forExecutablePath: path) {
            if let existing = layerEnv["WINEDLLOVERRIDES"], !existing.isEmpty {
                layerEnv["WINEDLLOVERRIDES"] = "\(existing);\(localOverrides)"
            } else {
                layerEnv["WINEDLLOVERRIDES"] = localOverrides
            }
            log(.info, "Auto DLL overrides: \(localOverrides)")
        }

        let env = buildEnvironment(
            for: bottle,
            engine: engine,
            settings: settings,
            program: program,
            wineRootOverride: runtime.wineRootURL,
            wineBinaryOverride: runtime.wineBinaryPath,
            wineserverOverride: runtime.wineserverPath,
            extraEnv: layerEnv
        )

        // Sync per-process Wine DllOverrides so steamwebhelper.exe uses DXVK + builtin DXGI
        // while games in a Mullion bottle load Mullion's native DX10/11/12 DLLs from system32.
        await syncSteamCEFIsolationRegistry(
            for: bottle,
            runtime: runtime,
            environment: env,
            log: log
        )

        // Ensure HKCU\Software\Wow6432Node\Valve is a live Wine registry #link to HKCU\Software\Valve
        // whenever HKCU\Software\Wow6432Node exists (e.g. CrossOver-migrated bottles), so 64-bit steam_api64.dll
        // (KEY_WOW64_32KEY) always reads steam.exe's live ActiveProcess PID and SteamClientDll64.
        ensureSteamWow64RegistryLinkIfNeeded(
            for: bottle,
            wineserverPath: runtime.wineserverPath,
            environment: env,
            log: log
        )

        // Ensure NVIDIA NGX registry path exists when DLSS -> MetalFX is enabled on D3DMetal or Mullion.
        // Verify system.reg actually contains FullPath (not just a stale marker) since misconfigured runs can clear it.
        if bottle.metalFX && (resolvedBackend == .d3dmetal || resolvedBackend == .mullion) {
            let systemRegText = (try? String(contentsOf: bottle.url.appendingPathComponent("system.reg"), encoding: .utf8)) ?? ""
            let hasNGXFullPath = systemRegText.range(of: "\"FullPath\"=\"C:\\\\windows\\\\system32\"", options: .caseInsensitive) != nil
            if !hasNGXFullPath {
                _ = try? await ShellRunner.shared.run(
                    executable: runtime.wineBinaryPath,
                    arguments: [
                        "reg", "add",
                        "HKLM\\Software\\NVIDIA Corporation\\Global\\NGXCore",
                        "/v", "FullPath", "/t", "REG_SZ", "/d", "C:\\windows\\system32", "/f"
                    ],
                    environment: env,
                    useRosetta: true
                )
            }
        }

        // Prevent known Metal translation crashes before Steam or UE5 DX12 games start (e.g. Black Myth: Wukong
        // FSR 3 Optical Flow Frame Generation passes a 0-byte compute shader that crashes D3DMetal 4.0 and fails
        // Wave64 shader compilation on Mullion, even when launched from inside Steam without -saferender).
        if resolvedBackend == .d3dmetal || resolvedBackend == .mullion {
            sanitizeIncompatibleGameConfigsIfNeeded(
                for: bottle,
                executablePath: path,
                log: log
            )
        }

        let isMSI = effectiveExecutablePath.lowercased().hasSuffix(".msi")
        var effectiveArgs = arguments
            .map { $0.replacingOccurrences(of: "\0", with: "") }
            .filter { !$0.isEmpty }
        if effectiveArgs.isEmpty, let matchedProfile, !matchedProfile.defaultArgs.isEmpty {
            effectiveArgs = Self.parseArguments(matchedProfile.defaultArgs)
        }

        if let steamLaunch {
            // Do NOT pass -cef-disable-gpu or -cef-disable-gpu-compositing: Chromium/CEF 126 software compositing
            // never flushes winemac.drv's Cocoa surface, leaving the Steam login/library window pitch black.
            // DXVK provides full D3D11 FL11_0 + cross-process swapchain support so CEF hardware compositing renders cleanly.
            var steamArgs: [String] = [
                "-no-cef-sandbox",
                "-applaunch",
                steamLaunch.appID
            ]
            steamArgs.append(contentsOf: effectiveArgs)
            effectiveArgs = steamArgs
            if resolvedBackend != .dxvk && !runtime.steamCEFIsolationActive {
                log(.warning, "Steam CEF renders best on DXVK or Mullion (with DXVK CEF isolation). Active backend (\(resolvedBackend.displayName)) may draw a black Steam window.")
            }
        } else if URL(fileURLWithPath: effectiveExecutablePath).lastPathComponent.lowercased() == "steam.exe" {
            if !effectiveArgs.contains(where: { $0.lowercased().contains("cef") }) {
                effectiveArgs.append("-no-cef-sandbox")
            }
            if resolvedBackend != .dxvk && !runtime.steamCEFIsolationActive {
                log(.warning, "Steam CEF renders best on DXVK or Mullion (with DXVK CEF isolation). Active backend (\(resolvedBackend.displayName)) may draw a black Steam window.")
            }
        } else if URL(fileURLWithPath: effectiveExecutablePath).lastPathComponent.lowercased() == "epicgameslauncher.exe" {
            if !effectiveArgs.contains(where: { $0.lowercased() == "-opengl" || $0.lowercased().hasPrefix("-d3d") }) {
                effectiveArgs.append("-opengl")
            }
        } else if ["ubisoftconnect.exe", "upc.exe", "ubisoftgamelauncher.exe"].contains(
            URL(fileURLWithPath: effectiveExecutablePath).lastPathComponent.lowercased()
        ) {
            if resolvedBackend != .dxvk {
                log(.warning, "Ubisoft Connect's 32-bit CEF UI renders best on DXVK (Graphics: Auto or DXVK). Active backend (\(resolvedBackend.displayName)) may draw a blank grey window.")
            }
        }

        let wineArgs: [String] = isMSI
            ? ["msiexec", "/i", effectiveExecutablePath] + effectiveArgs
            : [effectiveExecutablePath] + effectiveArgs

        let workDir = steamLaunch != nil
            ? URL(fileURLWithPath: effectiveExecutablePath).deletingLastPathComponent()
            : (workingDirectory ?? URL(fileURLWithPath: path).deletingLastPathComponent())
        let effectiveWorkDir = FileManager.default.fileExists(atPath: workDir.path) ? workDir : bottle.driveCURL

        // Keep wineserver warm for 3 minutes after exit so subsequent game launches are near-instant
        ensureWarmWineserver(wineserverPath: runtime.wineserverPath, environment: env, persistSeconds: 180)

        // Non-Steam OnlineFix releases (OnlineFix64.dll / OnlineFix.ini) require a live, logged-in Steam client
        // inside the same bottle (Spacewar IPC + IClientBilling). Always verify Steam is running AND has completed
        // login — starting it silently if needed, or waiting if it is still mid-boot.
        let targetExeLower = URL(fileURLWithPath: effectiveExecutablePath).lastPathComponent.lowercased()
        if steamLaunch == nil,
           targetExeLower != "steam.exe",
           requiresRunningSteamClient(forExecutablePath: path),
           let steamExe = GraphicsLayerManager.shared.findSteamExecutable(in: bottle) {
            await ensureSteamLoggedInForOnlineFix(
                steamExe: steamExe,
                runtime: runtime,
                environment: steamBackgroundEnv,
                log: log
            )
        }

        // Inject lightweight Dock squircle helper into Wine GUI processes so opaque square Windows icons
        // (like Megabonk) render as native macOS squircles in the Dock, while transparent icons (like Schedule I) stay untouched.
        var launchEnv = env
        if let dylibURL = Bundle.main.resourceURL?.appendingPathComponent("libAnvilDockIcon.dylib"),
           FileManager.default.fileExists(atPath: dylibURL.path) {
            launchEnv["ANVIL_SQUIRCLE_DOCK_ICON"] = "1"
            if let existing = launchEnv["DYLD_INSERT_LIBRARIES"], !existing.isEmpty {
                launchEnv["DYLD_INSERT_LIBRARIES"] = "\(existing):\(dylibURL.path)"
            } else {
                launchEnv["DYLD_INSERT_LIBRARIES"] = dylibURL.path
            }
        }

        let backendLabel = activeBackend == .auto ? "Auto→\(resolvedBackend.shortBadge)" : resolvedBackend.shortBadge
        log(.command, "[\(bottle.name) | \(backendLabel) | \(bottle.syncMode.rawValue)] \(wineArgs.joined(separator: " "))")

        let isDirectSteamLaunch = (targetExeLower == "steam.exe")
        let steamBootstrapLogURL = isDirectSteamLaunch
            ? URL(fileURLWithPath: effectiveExecutablePath).deletingLastPathComponent().appendingPathComponent("logs/bootstrap_log.txt")
            : nil
        let initialBootstrapLogSize: UInt64 = steamBootstrapLogURL.flatMap {
            (try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? UInt64)
        } ?? 0

        let result = try await ShellRunner.shared.run(
            executable: runtime.wineBinaryPath,
            arguments: wineArgs,
            environment: launchEnv,
            workingDirectory: effectiveWorkDir,
            useRosetta: true,
            onSpawned: onSpawned,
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

        // Steam's initial 32-bit -> 64-bit self-updater frequently writes "Update complete, launching Steam..."
        // and exits under Wine without the newly extracted steam.exe surviving the handoff.
        // Detect that cleanly and re-launch Steam automatically (which also stages DXVK CEF isolation once cef.win64 appears).
        if isDirectSteamLaunch,
           steamBootstrapRetriesRemaining > 0,
           let bootstrapURL = steamBootstrapLogURL,
           didSteamExitAfterBootstrapUpdate(logURL: bootstrapURL, previousSize: initialBootstrapLogSize) {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !GraphicsLayerManager.shared.isSteamClientRunning() {
                log(.info, "Steam finished downloading a client update and exited — relaunching Steam automatically…")
                return try await runExecutableInternal(
                    path: path,
                    arguments: arguments,
                    workingDirectory: workingDirectory,
                    bottle: bottle,
                    engine: engine,
                    settings: settings,
                    program: program,
                    steamBootstrapRetriesRemaining: steamBootstrapRetriesRemaining - 1,
                    onSpawned: onSpawned,
                    log: log
                )
            }
        }

        for hint in GameDiagnostics.analyzeLaunchOutput(stdout: result.stdout, stderr: result.stderr, exitCode: result.exitCode) {
            log(.warning, hint)
        }
        return result
    }

    private func didSteamExitAfterBootstrapUpdate(logURL: URL, previousSize: UInt64) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: logURL) else { return false }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize > 0 else { return false }
        // Only inspect text written during this launch (or last 4 KB if log rotated)
        let startOffset: UInt64 = (fileSize > previousSize)
            ? max(previousSize, fileSize > 8192 ? fileSize - 8192 : 0)
            : (fileSize > 4096 ? fileSize - 4096 : 0)
        guard fileSize != previousSize else { return false }
        try? fh.seek(toOffset: startOffset)
        guard let data = try? fh.readToEnd(),
              let delta = String(data: data, encoding: .utf8) else { return false }
        return delta.contains("Update complete, launching Steam")
            || delta.contains("Installing update...")
    }

    func runWineUtility(
        _ utility: String,
        bottle: Bottle,
        engine: InstalledEngine,
        settings: AppSettings,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws {
        let env = buildEnvironment(for: bottle, engine: engine, settings: settings)
        log(.command, "[\(bottle.name)] \(utility)")
        _ = try await ShellRunner.shared.run(
            executable: engine.wineBinaryPath,
            arguments: [utility],
            environment: env,
            workingDirectory: bottle.driveCURL,
            useRosetta: true
        )
    }

    func gracefulQuitBottle(bottle: Bottle, engine: InstalledEngine, settings: AppSettings, log: @escaping @Sendable (LogLevel, String) -> Void) async {
        let env = buildEnvironment(for: bottle, engine: engine, settings: settings)
        log(.info, "Requesting graceful quit for applications in '\(bottle.name)'…")
        _ = try? await ShellRunner.shared.run(
            executable: engine.wineBinaryPath,
            arguments: ["wineboot", "--end-session"],
            environment: env,
            useRosetta: true
        )
    }

    func killWineServer(bottle: Bottle, engine: InstalledEngine, settings: AppSettings, log: @escaping @Sendable (LogLevel, String) -> Void) async {
        clearPrewarmCache(for: bottle.id)
        let env = buildEnvironment(for: bottle, engine: engine, settings: settings)
        let activeBackend: GraphicsBackend = {
            if let data = try? Data(contentsOf: bottle.deployedLayerManifestURL),
               let manifest = try? JSONDecoder().decode(DeployedLayerManifest.self, from: data) {
                return manifest.backend
            }
            return GraphicsLayerManager.shared.resolveBackend(bottle.graphicsBackend, forEngine: engine)
        }()
        let isoServer = GraphicsLayerManager.shared
            .isolatedEngineURL(for: bottle, backend: activeBackend)
            .appendingPathComponent("bin/wineserver").path
        let serverBin = FileManager.default.isExecutableFile(atPath: isoServer) ? isoServer : engine.wineserverPath
        log(.warning, "Terminating all Wine processes in '\(bottle.name)'…")
        _ = try? await ShellRunner.shared.run(
            executable: serverBin,
            arguments: ["-k"],
            environment: env,
            useRosetta: true
        )
        if GraphicsLayerManager.shared.findSteamCEFDirectory(in: bottle) != nil {
            _ = try? await ShellRunner.shared.run(
                executable: "/usr/bin/pkill",
                arguments: ["-9", "-if", "steamwebhelper\\.exe|steam\\.exe"]
            )
        }
    }

    /// Terminates a single running game/program cleanly by PID and executable name.
    func quitProgram(executablePath: String, pid: Int32?, log: @escaping @Sendable (LogLevel, String) -> Void) async {
        let exeName = URL(fileURLWithPath: executablePath).lastPathComponent
        log(.info, "Quitting \(exeName)…")

        if let pid, pid > 0 {
            kill(pid, SIGTERM)
        }
        // Also signal any child process whose command line contains the .exe filename
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/pkill", arguments: ["-TERM", "-if", exeName])
        try? await Task.sleep(nanoseconds: 1_200_000_000)

        // Force kill if still alive
        if let pid, pid > 0, kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/pkill", arguments: ["-KILL", "-if", exeName])
    }

    func cloneBottle(_ source: Bottle, newName: String) throws -> Bottle {
        let safeFolder = newName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dstURL = AnvilPaths.bottlesDir.appendingPathComponent("\(safeFolder)-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.copyItem(at: source.url, to: dstURL)

        var cloned = source
        cloned = Bottle(
            id: UUID(),
            name: newName,
            path: dstURL.path,
            engineID: source.engineID,
            windowsVersion: source.windowsVersion,
            graphicsBackend: source.graphicsBackend,
            syncMode: source.syncMode,
            retinaMode: source.retinaMode,
            metalHUD: source.metalHUD,
            metalFX: source.metalFX,
            metalFXScale: source.metalFXScale,
            enableMetal4: source.enableMetal4,
            enableDXR: source.enableDXR,
            maxFPS: source.maxFPS,
            advertiseAVX: source.advertiseAVX,
            dxvkAsync: source.dxvkAsync,
            autoLoadLocalDLLs: source.autoLoadLocalDLLs,
            customEnvVars: source.customEnvVars,
            pinnedPrograms: source.pinnedPrograms.map { prog in
                var updated = prog
                updated.executablePath = prog.executablePath.replacingOccurrences(of: source.path, with: dstURL.path)
                return updated
            },
            installedVerbs: source.installedVerbs,
            createdAt: Date(),
            lastUsedAt: nil
        )
        return cloned
    }

    func deleteBottle(_ bottle: Bottle) throws {
        if bottle.path.hasPrefix(AnvilPaths.bottlesDir.path),
           FileManager.default.fileExists(atPath: bottle.path) {
            try FileManager.default.removeItem(at: bottle.url)
        }
    }

    /// Scans Program Files directories inside a bottle to discover installed .exe files
    func scanInstalledExecutables(in bottle: Bottle) -> [URL] {
        let fm = FileManager.default
        let searchRoots = [
            bottle.driveCURL.appendingPathComponent("Program Files", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Games", isDirectory: true)
        ]

        let ignoredNames: Set<String> = [
            "unins000.exe", "uninstall.exe", "crashhandler.exe", "crashhandler64.exe",
            "crashreporter.exe", "vc_redist.x64.exe", "vc_redist.x86.exe", "dxsetup.exe",
            "steamerrorreporter.exe", "steamerrorreporter64.exe", "streaming_client.exe",
            "write_minidump.exe", "gldriverquery.exe", "gldriverquery64.exe",
            "vulkandriverquery.exe", "vulkandriverquery64.exe"
        ]

        var found: [URL] = []
        for root in searchRoots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let url as URL in enumerator {
                let relativeComponents = url.pathComponents.count - root.pathComponents.count
                if relativeComponents > 4 {
                    enumerator.skipDescendants()
                    continue
                }
                if url.pathExtension.lowercased() == "exe" {
                    let lower = url.lastPathComponent.lowercased()
                    if !ignoredNames.contains(lower) && !lower.contains("uninst") && !lower.contains("crash") && !lower.contains("helper") {
                        found.append(url)
                    }
                }
            }
        }
        return found.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Detects whether an executable is a Steam-DRM game installed under `steamapps/common/`
    /// and returns the bottle's `steam.exe` path + Steam AppID for `-applaunch <appid>`.
    private func resolveSteamAppLaunch(forExecutablePath path: String, in bottle: Bottle) -> (steamExePath: String, appID: String)? {
        let lowerPath = path.lowercased()
        guard let commonRange = lowerPath.range(of: "/steamapps/common/") else { return nil }

        let fm = FileManager.default

        // Extract steamapps folder and the top-level installdir under steamapps/common/
        let steamappsPath = String(path[..<commonRange.lowerBound]) + "/steamapps"
        let afterCommon = String(path[commonRange.upperBound...])
        guard let installDir = afterCommon.split(separator: "/").first.map(String.init),
              !installDir.isEmpty else { return nil }

        let installRootURL = URL(fileURLWithPath: steamappsPath, isDirectory: true)
            .appendingPathComponent("common", isDirectory: true)
            .appendingPathComponent(installDir, isDirectory: true)

        // Only route through Steam if the game links Steamworks (`steam_api*.dll` or `steam_appid.txt`)
        // anywhere inside its install tree (Unreal Engine puts it in Engine/Binaries/ThirdParty/Steamworks/,
        // Unity puts it in *_Data/Plugins/x86_64/, etc.).
        guard containsSteamworksRuntime(in: installRootURL) else {
            return nil
        }

        let steamappsURL = URL(fileURLWithPath: steamappsPath, isDirectory: true)
        let steamDirURL = steamappsURL.deletingLastPathComponent()
        let steamExeCandidates = [
            steamDirURL.appendingPathComponent("steam.exe"),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steam.exe"),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/steam.exe")
        ]
        guard let steamExe = steamExeCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            return nil
        }

        guard let files = try? fm.contentsOfDirectory(at: steamappsURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        let installDirPattern = "\"installdir\"\\s+\"([^\"]+)\""
        let appIDPattern = "\"appid\"\\s+\"([^\"]+)\""
        guard let dirRegex = try? NSRegularExpression(pattern: installDirPattern, options: [.caseInsensitive]),
              let idRegex = try? NSRegularExpression(pattern: appIDPattern, options: [.caseInsensitive]) else {
            return nil
        }

        for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension.lowercased() == "acf" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let dirMatch = dirRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  dirMatch.numberOfRanges >= 2,
                  let dirRange = Range(dirMatch.range(at: 1), in: text),
                  String(text[dirRange]).caseInsensitiveCompare(installDir) == .orderedSame,
                  let idMatch = idRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  idMatch.numberOfRanges >= 2,
                  let idRange = Range(idMatch.range(at: 1), in: text) else {
                continue
            }
            let appID = String(text[idRange])
            if !appID.isEmpty {
                return (steamExe.path, appID)
            }
        }
        return nil
    }

    private func containsSteamworksRuntime(in installRoot: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: installRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return false }

        let skipDirs: Set<String> = [
            "content", "paks", "movies", "video", "videos", "audio", "sound", "sounds",
            "localization", "locales", "streamingassets", "resources", "textures", "shaders",
            "saved", "logs", "docs", "manuals", "artbook", "soundtrack"
        ]
        let baseDepth = installRoot.pathComponents.count

        for case let url as URL in enumerator {
            let depth = url.pathComponents.count - baseDepth
            let name = url.lastPathComponent.lowercased()
            if name == "steam_api.dll" || name == "steam_api64.dll" || name == "steam_appid.txt" {
                return true
            }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir && (depth >= 6 || skipDirs.contains(name)) {
                enumerator.skipDescendants()
            }
        }
        return false
    }

    /// Disables game-specific settings that trigger fatal Metal translation crashes on Apple Silicon.
    /// In particular, Black Myth: Wukong / Benchmark Tool with `("InsertFrame", "1")` initializes AMD FSR 3
    /// Optical Flow (`FFX_OPTICALFLOW`) on startup, passing a 0-byte compute shader that dereferences NULL in
    /// D3DMetal (`D3DMStageCache::CompileAndLinkStage`) and fails Wave64 compute compilation on Mullion.
    private func sanitizeIncompatibleGameConfigsIfNeeded(
        for bottle: Bottle,
        executablePath: String,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) {
        let fm = FileManager.default
        var candidateINIs: [URL] = []

        // Check Steam installs inside the bottle (covers launching the game from inside Steam too)
        let steamCommonDirs = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steamapps/common", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/steamapps/common", isDirectory: true)
        ]
        for commonDir in steamCommonDirs {
            guard let dirs = try? fm.contentsOfDirectory(at: commonDir, includingPropertiesForKeys: nil) else { continue }
            for dir in dirs {
                let lower = dir.lastPathComponent.lowercased()
                if lower.contains("wukong") || lower == "b1" {
                    candidateINIs.append(dir.appendingPathComponent("b1/Saved/Config/Windows/GameUserSettings.ini"))
                }
            }
        }

        // Also check relative to the launched executable if it lives outside Steam
        let exeURL = URL(fileURLWithPath: executablePath)
        let lowerExe = exeURL.lastPathComponent.lowercased()
        if lowerExe == "b1-win64-shipping.exe" || lowerExe == "b1_benchmark.exe" || lowerExe == "b1.exe" {
            var cursor = exeURL.deletingLastPathComponent()
            for _ in 0..<4 {
                candidateINIs.append(cursor.appendingPathComponent("Saved/Config/Windows/GameUserSettings.ini"))
                candidateINIs.append(cursor.appendingPathComponent("b1/Saved/Config/Windows/GameUserSettings.ini"))
                cursor = cursor.deletingLastPathComponent()
            }
        }

        var seenPaths: Set<String> = []
        for iniURL in candidateINIs {
            let stdPath = iniURL.standardizedFileURL.path
            guard seenPaths.insert(stdPath).inserted,
                  fm.fileExists(atPath: stdPath),
                  let content = try? String(contentsOf: iniURL, encoding: .utf8),
                  content.contains("(\"InsertFrame\", \"1\")") else {
                continue
            }

            let patched = content.replacingOccurrences(of: "(\"InsertFrame\", \"1\")", with: "(\"InsertFrame\", \"0\")")
            if patched != content {
                do {
                    try patched.write(to: iniURL, atomically: true, encoding: .utf8)
                    log(.info, "Disabled Black Myth: Wukong FSR 3 Frame Generation (InsertFrame=0) in GameUserSettings.ini to prevent D3DMetal / Mullion startup crash.")
                } catch {
                    log(.warning, "Could not update \(iniURL.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
    }

    /// Returns true if the executable's directory ships OnlineFix (`OnlineFix64.dll` / `OnlineFix.dll` / `OnlineFix.ini`),
    /// which hooks into a live Steam client inside the bottle even for non-Steam `.exe` installs.
    private func requiresRunningSteamClient(forExecutablePath exePath: String) -> Bool {
        let dir = URL(fileURLWithPath: exePath).deletingLastPathComponent()
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return false }
        let markers: Set<String> = ["onlinefix64.dll", "onlinefix.dll", "onlinefix.ini"]
        return items.contains { markers.contains($0.lowercased()) }
    }

    /// Returns the elapsed runtime (in seconds) of the newest running `steam.exe` process, or nil if not running.
    private func steamProcessElapsedSeconds() -> TimeInterval? {
        let p = Process()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "etime=,args="]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return nil }

        var minElapsed: TimeInterval? = nil
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.lowercased().contains("steam.exe"),
                  !line.lowercased().contains("steamwebhelper") else { continue }
            guard let firstSpace = line.firstIndex(where: \.isWhitespace) else { continue }
            let etimeStr = String(line[..<firstSpace])
            if let secs = Self.parsePsElapsedSeconds(etimeStr) {
                if let current = minElapsed {
                    minElapsed = min(current, secs)
                } else {
                    minElapsed = secs
                }
            }
        }
        return minElapsed
    }

    private static func parsePsElapsedSeconds(_ raw: String) -> TimeInterval? {
        // Formats: MM:SS, HH:MM:SS, D-HH:MM:SS
        var days = 0
        var timePart = raw
        if let dash = raw.firstIndex(of: "-") {
            days = Int(raw[..<dash]) ?? 0
            timePart = String(raw[raw.index(after: dash)...])
        }
        let comps = timePart.split(separator: ":").compactMap { Int($0) }
        switch comps.count {
        case 2:
            return TimeInterval(days * 86400 + comps[0] * 60 + comps[1])
        case 3:
            return TimeInterval(days * 86400 + comps[0] * 3600 + comps[1] * 60 + comps[2])
        default:
            return nil
        }
    }

    /// Checks the latest session in `Steam/logs/connection_log.txt` to determine whether Steam has
    /// finished logging in (and hasn't since logged off or disconnected).
    private func isSteamSessionLoggedIn(connectionLogURL: URL) -> Bool {
        // Verify connection_log.txt was actually written by the currently running steam.exe
        // (guards against a stale log left behind by a previously SIGKILL'd Steam session).
        if let elapsed = steamProcessElapsedSeconds(),
           let attrs = try? FileManager.default.attributesOfItem(atPath: connectionLogURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            let steamStartedAt = Date().addingTimeInterval(-elapsed)
            if modDate.addingTimeInterval(2.0) < steamStartedAt {
                return false
            }
        }

        guard let fh = try? FileHandle(forReadingFrom: connectionLogURL) else { return false }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize > 0 else { return false }
        let tailLen: UInt64 = min(fileSize, 32 * 1024)
        try? fh.seek(toOffset: fileSize - tailLen)
        guard let data = try? fh.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return false }

        // Scope strictly to the most recent Steam startup session
        let sessionText: String
        if let lastStart = text.range(of: "Client version:", options: .backwards) {
            sessionText = String(text[lastStart.lowerBound...])
        } else {
            sessionText = text
        }

        guard let lastLoggedOn = sessionText.range(
            of: "RecvMsgClientLogOnResponse() : processing complete",
            options: .backwards
        ) else {
            return false
        }

        let disconnectMarkers = ["Log session ended", "LogOff()", "ConnectionDisconnected("]
        for marker in disconnectMarkers {
            if let lastDisc = sessionText.range(of: marker, options: .backwards),
               lastDisc.lowerBound > lastLoggedOn.lowerBound {
                return false
            }
        }
        return true
    }

    private func ensureSteamLoggedInForOnlineFix(
        steamExe: URL,
        runtime: PreparedBottleRuntime,
        environment: [String: String],
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async {
        let steamDir = steamExe.deletingLastPathComponent()
        let connectionLogURL = steamDir.appendingPathComponent("logs/connection_log.txt")
        let alreadyRunning = GraphicsLayerManager.shared.isSteamClientRunning()

        // Fast-path: Steam is already running AND its current session is already logged in
        if alreadyRunning && isSteamSessionLoggedIn(connectionLogURL: connectionLogURL) {
            log(.info, "Steam is already logged in — launching OnlineFix game immediately.")
            return
        }

        let initialLogSize: UInt64 = (try? FileManager.default.attributesOfItem(atPath: connectionLogURL.path)[.size] as? UInt64) ?? 0
        let startedFreshSteam: Bool

        if alreadyRunning {
            startedFreshSteam = false
            log(.info, "Steam is still signing in — waiting for Steam login to complete before launching game…")
        } else {
            startedFreshSteam = true
            log(.info, "Detected OnlineFix runtime — starting Steam silently and waiting for Steam login (usually ~25s on cold start)…")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
            proc.arguments = ["-x86_64", runtime.wineBinaryPath, steamExe.path, "-no-cef-sandbox", "-silent"]
            proc.environment = environment
            proc.currentDirectoryURL = steamDir
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
            } catch {
                log(.warning, "Could not auto-start Steam for OnlineFix: \(error.localizedDescription)")
                return
            }
        }

        // Steam routinely pauses ~20s between SetSteamID and LogOn() during cold Wine boot (~26-28s total,
        // or ~35-45s if verifying executable checksums after a Force Quit).
        // Wait up to 75s for the actual login completion so IClientBilling is guaranteed to be published.
        let startTime = Date()
        let deadline = startTime.addingTimeInterval(75)
        var offlineDetectedAt: Date? = nil

        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 500_000_000)

            // Bail early if steam.exe exited unexpectedly after giving it a few seconds to spawn
            if Date().timeIntervalSince(startTime) > 5,
               !GraphicsLayerManager.shared.isSteamClientRunning() {
                log(.warning, "Steam exited before finishing login; launching game anyway.")
                return
            }

            if startedFreshSteam {
                if let fh = try? FileHandle(forReadingFrom: connectionLogURL) {
                    defer { try? fh.close() }
                    let fileSize = (try? fh.seekToEnd()) ?? 0
                    let readOffset = fileSize >= initialLogSize ? initialLogSize : 0
                    try? fh.seek(toOffset: readOffset)
                    if let deltaData = try? fh.readToEnd(),
                       let deltaText = String(data: deltaData, encoding: .utf8) {
                        if deltaText.contains("RecvMsgClientLogOnResponse() : processing complete") {
                            // Give steamclient64.dll 2s to publish IClientBilling & ActiveProcess
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            log(.info, "Steam logged in and ready — launching game.")
                            return
                        }
                        if offlineDetectedAt == nil,
                           (deltaText.contains("result=Offline") || deltaText.contains("No Internet") || deltaText.contains("Offline Mode")) {
                            offlineDetectedAt = Date()
                        }
                    }
                }
            } else if isSteamSessionLoggedIn(connectionLogURL: connectionLogURL) {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                log(.info, "Steam finished signing in — launching game.")
                return
            }

            // If Steam explicitly reported offline mode, give it 10s to finish offline init and proceed
            if let offlineAt = offlineDetectedAt, Date().timeIntervalSince(offlineAt) >= 10 {
                log(.info, "Steam started in offline mode — launching game.")
                return
            }
        }

        log(.warning, "Timed out waiting 75s for Steam login — launching game anyway (if you see an IClientBilling error, open Steam once and make sure 'Remember my password' is checked).")
    }

    /// Detects proxy/mod/shim DLLs next to a game executable (and optional `dlllist.txt`) so Wine loads them as native,builtin.
    private func detectLocalDLLOverrides(forExecutablePath exePath: String) -> String? {
        let exeURL = URL(fileURLWithPath: exePath)
        let dir = exeURL.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let items = try? fm.contentsOfDirectory(atPath: dir.path) else { return nil }

        // Protected graphics DLLs managed by D3DMetal / Mullion / DXMT / DXVK / Wine builtin Vulkan
        let protectedGraphics: Set<String> = [
            "d3d11", "d3d12", "d3d12core", "d3d10", "d3d10core", "dxgi", "winemetal", "vulkan-1"
        ]

        // Common Windows proxy/mod/shim DLLs that Wine otherwise satisfies with builtins
        let knownProxyDLLs: Set<String> = [
            "winmm", "winhttp", "version", "dinput8", "dsound", "dbghelp", "wsock32",
            "xinput1_3", "xinput1_4", "onlinefix64", "onlinefix", "steamoverlay64",
            "steamoverlay", "dnet", "steam_api64", "steam_api", "bink2w64", "binkw64", "cryptsp"
        ]

        var matched: [String] = []
        var seen: Set<String> = []

        for file in items where file.lowercased().hasSuffix(".dll") {
            let base = String(file.dropLast(4))
            let lower = base.lowercased()
            if knownProxyDLLs.contains(lower), !protectedGraphics.contains(lower), seen.insert(lower).inserted {
                matched.append("\(base)=n,b")
            }
        }

        // Also parse dlllist.txt if present in the game directory
        if let dllListName = items.first(where: { $0.lowercased() == "dlllist.txt" }),
           let content = try? String(contentsOf: dir.appendingPathComponent(dllListName), encoding: .utf8) {
            for rawLine in content.split(whereSeparator: \.isNewline) {
                var token = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty, !token.hasPrefix("#"), !token.hasPrefix(";") else { continue }
                if token.lowercased().hasSuffix(".dll") {
                    token = String(token.dropLast(4))
                }
                let lower = token.lowercased()
                if !protectedGraphics.contains(lower), seen.insert(lower).inserted {
                    matched.append("\(token)=n,b")
                }
            }
        }

        return matched.isEmpty ? nil : matched.joined(separator: ";")
    }

    /// Splits a shell-like argument string respecting single and double quotes
    static func parseArguments(_ raw: String) -> [String] {
        let cleaned = raw.replacingOccurrences(of: "\0", with: "")
        var result: [String] = []
        var current = ""
        var inDoubleQuotes = false
        var inSingleQuotes = false

        for ch in cleaned {
            if ch == "\"" && !inSingleQuotes {
                inDoubleQuotes.toggle()
            } else if ch == "'" && !inDoubleQuotes {
                inSingleQuotes.toggle()
            } else if ch.isWhitespace && !inDoubleQuotes && !inSingleQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}
