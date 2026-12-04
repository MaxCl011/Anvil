import Foundation

struct DiagnosticCheck: Identifiable {
    let id = UUID()
    let title: String
    let passed: Bool
    let detail: String
}

enum GameDiagnostics {
    /// Runs a fast preflight health check on a bottle + engine + graphics stack
    static func runBottleChecks(bottle: Bottle, engine: InstalledEngine?) -> [DiagnosticCheck] {
        var checks: [DiagnosticCheck] = []
        let fm = FileManager.default

        checks.append(DiagnosticCheck(
            title: "Rosetta 2 (x86_64 Translation)",
            passed: ShellRunner.isRosettaInstalled(),
            detail: ShellRunner.isRosettaInstalled() ? "Installed and ready" : "Missing — install via softwareupdate --install-rosetta"
        ))

        if let engine {
            let binOK = fm.isExecutableFile(atPath: engine.wineBinaryPath)
            checks.append(DiagnosticCheck(
                title: "Wine Engine (\(engine.name))",
                passed: binOK,
                detail: binOK ? "\(engine.version) at \(engine.wineRootPath)" : "Wine binary missing on disk"
            ))
        } else {
            checks.append(DiagnosticCheck(
                title: "Wine Engine",
                passed: false,
                detail: "No engine assigned or installed"
            ))
        }

        let sys32OK = fm.fileExists(atPath: bottle.system32URL.appendingPathComponent("kernel32.dll").path)
        checks.append(DiagnosticCheck(
            title: "Windows C: Drive Prefix",
            passed: sys32OK,
            detail: sys32OK ? "Valid Win64 prefix (system32 populated)" : "Incomplete prefix — recreate bottle"
        ))

        let resolved = GraphicsLayerManager.shared.resolveBackend(bottle.graphicsBackend, forEngine: engine)
        let layerOK = GraphicsLayerManager.shared.isBackendAvailable(resolved)
        checks.append(DiagnosticCheck(
            title: "Graphics Layer (\(bottle.graphicsBackend == .auto ? "Auto → \(resolved.shortBadge)" : resolved.displayName))",
            passed: layerOK,
            detail: layerOK ? "Isolated per-bottle staging ready (\(resolved.targetAPI))" : "\(resolved.displayName) is not installed yet"
        ))

        if bottle.metalFX {
            if resolved == .d3dmetal {
                let ngxOK = fm.fileExists(atPath: AnvilPaths.d3dmetalDir.appendingPathComponent("lib/wine/x86_64-windows/nvngx-on-metalfx.dll").path)
                checks.append(DiagnosticCheck(
                    title: "DLSS → MetalFX & Frame Generation",
                    passed: ngxOK,
                    detail: ngxOK ? "nvngx-on-metalfx.dll + D3DM_ENABLE_METALFX=1 ready" : "Imported GPTK DMG does not contain nvngx-on-metalfx.dll (requires GPTK 2/3/4)"
                ))
            } else if resolved == .mullion {
                let ngxOK = fm.fileExists(atPath: AnvilPaths.mullionDir.appendingPathComponent("x86_64-windows/nvngx.dll").path)
                checks.append(DiagnosticCheck(
                    title: "Mullion DLSS → MetalFX Upscaling",
                    passed: ngxOK,
                    detail: ngxOK ? "MULLION_ENABLE_NVEXT=1 + nvngx.dll ready (upgrade to Apple D3DMetal for full Frame Gen)" : "Mullion nvngx.dll missing — reinstall Mullion"
                ))
            } else if resolved == .dxmt {
                checks.append(DiagnosticCheck(
                    title: "DXMT MetalFX Spatial Upscaling",
                    passed: true,
                    detail: String(format: "DXMT_METALFX_SPATIAL_SWAPCHAIN=1 at %.2fx scale", bottle.metalFXScale)
                ))
            }
        }

        // Disk space check
        if let freeGB = availableDiskSpaceGB() {
            checks.append(DiagnosticCheck(
                title: "Free Disk Space",
                passed: freeGB >= 2.0,
                detail: String(format: "%.1f GB available%@", freeGB, freeGB < 2.0 ? " — low disk space may break shader caches or game installs" : "")
            ))
        }

        return checks
    }

    /// Scans Wine process output for common known failure patterns and returns actionable fix hints
    static func analyzeLaunchOutput(stdout: String, stderr: String, exitCode: Int32) -> [String] {
        let combined = (stdout + "\n" + stderr).lowercased()
        var hints: [String] = []

        if combined.contains("error code: 998") || combined.contains("failed to load dll from the list") {
            hints.append("Hint: Error 998 is usually caused by a missing Visual C++ runtime or custom proxy DLL. Install `vcrun2022` in the Winetricks tab and keep Auto-load Proxy DLLs enabled.")
        }
        if combined.contains("0x3008") {
            hints.append("Hint: Steam 0x3008 occurs on Wine 9 engines with 2026 Steam builds. Switch this bottle to Sikarugir Wine 10.0.")
        }
        if combined.contains("bcryptexportkey") || combined.contains("failed to poll auth session") {
            hints.append("Hint: Steam auth failed due to the Wine 11.7+ BCrypt regression. Switch this bottle to Sikarugir Wine 10.0 or Wine Staging 11.6.")
        }
        if combined.contains("easyanticheat") || combined.contains("battleye") || combined.contains("vgk.sys") {
            hints.append("Hint: Kernel-level anti-cheat (EAC / BattlEye / Vanguard) cannot run under Wine on macOS.")
        }
        if combined.contains("mfplat") && combined.contains("not implemented") {
            hints.append("Hint: Missing Media Foundation video codec — try installing `mf` in Winetricks if cutscenes show a black screen.")
        }
        if combined.contains("no space left on device") {
            hints.append("Hint: Disk is full — free up storage so Wine and Metal shader caches can write.")
        }
        return hints
    }

    static func availableDiskSpaceGB() -> Double? {
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        guard let bytes = attrs?[.systemFreeSize] as? NSNumber else { return nil }
        return bytes.doubleValue / 1_073_741_824.0
    }
}
