import Foundation

struct CrossOverBottleCandidate: Identifiable, Hashable {
    let id: String
    let name: String
    let sourceURL: URL
    let windowsVersion: WindowsVersion
    let graphicsBackend: GraphicsBackend
    let syncMode: SyncMode
    let metalFX: Bool
    let metalHUD: Bool
    let enableMetal4: Bool
    let enableDXR: Bool
    let advertiseAVX: Bool
    let retinaMode: Bool
    let customEnvVars: [EnvVarItem]
    let shortcutCount: Int
    let hasCrossOverSaves: Bool
}

struct CrossOverMigrationResult {
    let migratedBottles: [Bottle]
    let failed: [(name: String, error: String)]
}

/// Discovers CrossOver bottles in `~/Library/Application Support/CrossOver/Bottles`
/// and physically moves them into Anvil with zero extra disk usage, preserving games,
/// save folders (`users/crossover`), bottle settings (`cxbottle.conf`), and shortcuts (`.lnk`).
final class CrossOverMigrator {
    static let shared = CrossOverMigrator()
    private init() {}

    var crossOverBottlesRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CrossOver/Bottles", isDirectory: true)
    }

    var hasCrossOverBottles: Bool {
        !discoverBottles().isEmpty
    }

    func discoverBottles() -> [CrossOverBottleCandidate] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: crossOverBottlesRoot.path),
              let entries = try? fm.contentsOfDirectory(
                at: crossOverBottlesRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        var results: [CrossOverBottleCandidate] = []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let driveC = entry.appendingPathComponent("drive_c", isDirectory: true)
            guard fm.fileExists(atPath: driveC.path) else { continue }

            let conf = parseCXBottleConf(at: entry.appendingPathComponent("cxbottle.conf"))
            let retina = detectRetinaMode(in: entry.appendingPathComponent("user.reg"))
            let shortcuts = discoverShortcutFiles(in: entry)
            let hasSaves = fm.fileExists(atPath: driveC.appendingPathComponent("users/crossover").path)

            results.append(
                CrossOverBottleCandidate(
                    id: entry.lastPathComponent,
                    name: entry.lastPathComponent,
                    sourceURL: entry,
                    windowsVersion: conf.windowsVersion,
                    graphicsBackend: conf.graphicsBackend,
                    syncMode: conf.syncMode,
                    metalFX: conf.metalFX,
                    metalHUD: conf.metalHUD,
                    enableMetal4: conf.enableMetal4,
                    enableDXR: conf.enableDXR,
                    advertiseAVX: conf.advertiseAVX,
                    retinaMode: retina,
                    customEnvVars: conf.extraEnvVars,
                    shortcutCount: shortcuts.count,
                    hasCrossOverSaves: hasSaves
                )
            )
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Physically moves selected CrossOver bottles into `AnvilPaths.bottlesDir` (zero-copy rename on APFS).
    func migrateBottles(
        _ candidates: [CrossOverBottleCandidate],
        defaultEngineID: UUID?,
        existingBottleNames: Set<String>,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) -> CrossOverMigrationResult {
        AnvilPaths.ensureDirectoriesExist()
        let fm = FileManager.default
        var migrated: [Bottle] = []
        var failed: [(name: String, error: String)] = []
        var usedNames = existingBottleNames

        for candidate in candidates {
            do {
                guard fm.fileExists(atPath: candidate.sourceURL.path) else {
                    throw AnvilError.message("Bottle folder no longer exists at \(candidate.sourceURL.path)")
                }

                // Choose unique display name & destination directory
                let displayName = uniqueName(base: candidate.name, existing: usedNames)
                usedNames.insert(displayName)
                let destURL = uniqueDestinationURL(for: displayName)

                log(.info, "Moving CrossOver bottle '\(candidate.name)' → \(destURL.lastPathComponent) (zero-copy)…")
                try fm.moveItem(at: candidate.sourceURL, to: destURL)

                // Link drive_c/users/<macUser> -> crossover so existing CrossOver game saves carry over seamlessly
                linkCrossOverUserProfileForSaves(in: destURL, log: log)

                // Ensure dosdevices/c: is a clean relative symlink to ../drive_c
                ensureRelativeDriveCSymlink(in: destURL)

                // Extract pinned programs & game shortcuts from CrossOver cxmenu + Start Menu + Desktop .lnk files
                let programs = extractPinnedPrograms(in: destURL)

                let bottle = Bottle(
                    name: displayName,
                    path: destURL.path,
                    engineID: defaultEngineID,
                    windowsVersion: candidate.windowsVersion,
                    graphicsBackend: candidate.graphicsBackend,
                    syncMode: candidate.syncMode,
                    retinaMode: candidate.retinaMode,
                    metalHUD: candidate.metalHUD,
                    metalFX: candidate.metalFX,
                    enableMetal4: candidate.enableMetal4,
                    enableDXR: candidate.enableDXR,
                    advertiseAVX: candidate.advertiseAVX,
                    customEnvVars: candidate.customEnvVars,
                    pinnedPrograms: programs
                )

                migrated.append(bottle)
                log(.success, "Migrated '\(displayName)' (\(programs.count) shortcut\(programs.count == 1 ? "" : "s"), saves preserved).")
            } catch {
                log(.stderr, "Failed to migrate '\(candidate.name)': \(error.localizedDescription)")
                failed.append((candidate.name, error.localizedDescription))
            }
        }

        return CrossOverMigrationResult(migratedBottles: migrated, failed: failed)
    }

    // MARK: - Save-File Preservation & Prefix Fixups

    private func linkCrossOverUserProfileForSaves(in bottleURL: URL, log: @escaping @Sendable (LogLevel, String) -> Void) {
        let fm = FileManager.default
        let usersDir = bottleURL.appendingPathComponent("drive_c/users", isDirectory: true)
        let cxUserDir = usersDir.appendingPathComponent("crossover", isDirectory: true)
        guard fm.fileExists(atPath: cxUserDir.path) else { return }

        let macUser = NSUserName()
        guard !macUser.isEmpty, macUser.lowercased() != "crossover" else { return }

        let targetUserLink = usersDir.appendingPathComponent(macUser)
        if !fm.fileExists(atPath: targetUserLink.path) {
            do {
                try fm.createSymbolicLink(atPath: targetUserLink.path, withDestinationPath: "crossover")
                log(.info, "Linked drive_c/users/\(macUser) → crossover to preserve all CrossOver game saves.")
            } catch {
                log(.warning, "Could not link user saves folder: \(error.localizedDescription)")
            }
        }
    }

    private func ensureRelativeDriveCSymlink(in bottleURL: URL) {
        let fm = FileManager.default
        let dosdevices = bottleURL.appendingPathComponent("dosdevices", isDirectory: true)
        let cLink = dosdevices.appendingPathComponent("c:")
        guard fm.fileExists(atPath: dosdevices.path) else { return }
        if let dest = try? fm.destinationOfSymbolicLink(atPath: cLink.path), dest.hasPrefix("/") {
            try? fm.removeItem(at: cLink)
            try? fm.createSymbolicLink(atPath: cLink.path, withDestinationPath: "../drive_c")
        }
    }

    // MARK: - cxbottle.conf & user.reg Parsing

    private struct ParsedCXConf {
        var windowsVersion: WindowsVersion = .win10
        var graphicsBackend: GraphicsBackend = .auto
        var syncMode: SyncMode = .msync
        var metalFX: Bool = false
        var metalHUD: Bool = false
        var enableMetal4: Bool = true
        var enableDXR: Bool = false
        var advertiseAVX: Bool = true
        var extraEnvVars: [EnvVarItem] = []
    }

    private func parseCXBottleConf(at url: URL) -> ParsedCXConf {
        var result = ParsedCXConf()
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return result }

        var section = ""
        var bottleSection: [String: String] = [:]
        var envSection: [String: String] = [:]

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast())
                continue
            }
            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let rawKey = line[..<eqIdx].trimmingCharacters(in: .whitespaces)
            let rawVal = line[line.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces)
            let key = unquote(rawKey)
            let val = unquote(rawVal)

            if section == "Bottle" {
                bottleSection[key] = val
            } else if section == "EnvironmentVariables" {
                envSection[key] = val
            }
        }

        // Windows Version from Template or WindowsVersion
        let template = (bottleSection["Template"] ?? bottleSection["WindowsVersion"] ?? "").lowercased()
        if template.contains("win11") {
            result.windowsVersion = .win11
        } else if template.contains("win7") {
            result.windowsVersion = .win7
        } else {
            result.windowsVersion = .win10
        }

        // Sync Mode
        if envSection["WINEMSYNC"] == "1" {
            result.syncMode = .msync
        } else if envSection["WINEESYNC"] == "1" {
            result.syncMode = .esync
        } else if envSection["WINEMSYNC"] == "0" && envSection["WINEESYNC"] == "0" {
            result.syncMode = .none
        }

        // Graphics Backend
        let backendRaw = (envSection["CX_GRAPHICS_BACKEND"] ?? "").lowercased()
        switch backendRaw {
        case "d3dmetal": result.graphicsBackend = .d3dmetal
        case "dxmt": result.graphicsBackend = .dxmt
        case "dxvk": result.graphicsBackend = .dxvk
        case "wined3d": result.graphicsBackend = .wined3d
        default:
            if envSection["D3DMETAL"] == "1" {
                result.graphicsBackend = .d3dmetal
            } else if envSection["DXMT"] == "1" {
                result.graphicsBackend = .dxmt
            } else if envSection["DXVK"] == "1" {
                result.graphicsBackend = .dxvk
            } else {
                result.graphicsBackend = .auto
            }
        }

        // DLSS / MetalFX, HUD, Metal 4, DXR, AVX
        result.metalFX = (envSection["D3DM_ENABLE_METALFX"] == "1") || (envSection["DXMT_ENABLE_NVEXT"] == "1")
        result.metalHUD = (envSection["MTL_HUD_ENABLED"] == "1") || (envSection["D3DM_SHOW_HUD_STATS"] == "1")
        if let mtl4 = envSection["D3DM_MTL4"] { result.enableMetal4 = (mtl4 != "0") }
        result.enableDXR = (envSection["D3DM_SUPPORT_DXR"] == "1")
        if let avx = envSection["ROSETTA_ADVERTISE_AVX"] { result.advertiseAVX = (avx != "0") }

        // Preserve any extra user-defined environment variables
        let managedKeys: Set<String> = [
            "CX_BOTTLE_CREATOR_APPID", "CX_GRAPHICS_BACKEND", "WINEMSYNC", "WINEESYNC",
            "D3DM_ENABLE_METALFX", "DXMT_ENABLE_NVEXT", "MTL_HUD_ENABLED", "D3DM_SHOW_HUD_STATS",
            "D3DM_MTL4", "D3DM_SUPPORT_DXR", "ROSETTA_ADVERTISE_AVX", "D3DMETAL", "DXMT", "DXVK",
            "WINE_ENABLE_NVAPI", "PROMPT"
        ]
        for (k, v) in envSection.sorted(by: { $0.key < $1.key }) {
            if managedKeys.contains(k) || k.hasPrefix("CX_") || v.isEmpty { continue }
            result.extraEnvVars.append(EnvVarItem(key: k, value: v, isEnabled: true))
        }

        return result
    }

    private func detectRetinaMode(in userRegURL: URL) -> Bool {
        guard let text = try? String(contentsOf: userRegURL, encoding: .utf8) else { return false }
        return text.contains("\"RetinaMode\"=\"Y\"") || text.contains("\"RetinaMode\"=\"y\"")
    }

    private func unquote(_ s: String) -> String {
        var out = s
        if out.hasPrefix("\"") && out.hasSuffix("\"") && out.count >= 2 {
            out = String(out.dropFirst().dropLast())
        }
        return out
    }

    // MARK: - Shortcut Discovery & Windows .lnk Extraction

    private func discoverShortcutFiles(in bottleURL: URL) -> [URL] {
        let fm = FileManager.default
        let driveC = bottleURL.appendingPathComponent("drive_c", isDirectory: true)
        var lnkFiles: [URL] = []
        var seen = Set<String>()

        // 1. Parse CrossOver cxmenu shell wrappers for referenced Windows .lnk paths
        let cxmenuDir = bottleURL.appendingPathComponent("desktopdata/cxmenu", isDirectory: true)
        if let enumerator = fm.enumerator(at: cxmenuDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "lnk" {
                if let script = try? String(contentsOf: fileURL, encoding: .utf8),
                   let winPath = extractQuotedWindowsPath(fromCXMenuScript: script),
                   let resolved = resolveWindowsPath(winPath, inDriveC: driveC),
                   resolved.pathExtension.lowercased() == "lnk" {
                    let key = resolved.path.lowercased()
                    if !seen.contains(key) {
                        seen.insert(key)
                        lnkFiles.append(resolved)
                    }
                }
            }
        }

        // 2. Also scan Windows Desktop & Start Menu directly inside drive_c
        let searchRoots = [
            driveC.appendingPathComponent("users/Public/Desktop", isDirectory: true),
            driveC.appendingPathComponent("users/crossover/Desktop", isDirectory: true),
            driveC.appendingPathComponent("users/crossover/AppData/Roaming/Microsoft/Windows/Start Menu", isDirectory: true),
            driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu", isDirectory: true)
        ]

        for root in searchRoots where fm.fileExists(atPath: root.path) {
            if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "lnk" {
                    let key = fileURL.path.lowercased()
                    if !seen.contains(key) {
                        seen.insert(key)
                        lnkFiles.append(fileURL)
                    }
                }
            }
        }

        return lnkFiles
    }

    private func extractPinnedPrograms(in bottleURL: URL) -> [ProgramProfile] {
        let fm = FileManager.default
        let driveC = bottleURL.appendingPathComponent("drive_c", isDirectory: true)
        let lnkFiles = discoverShortcutFiles(in: bottleURL)

        var programs: [ProgramProfile] = []
        var seenExes = Set<String>()

        let skipNameTokens = ["uninstall", "unins", "readme", "help", "license", "website", "support", "repair", "crash"]

        for lnkURL in lnkFiles {
            let shortcutName = lnkURL.deletingPathExtension().lastPathComponent
            let lowerName = shortcutName.lowercased()
            if skipNameTokens.contains(where: { lowerName.contains($0) }) { continue }

            guard let parsed = parseWindowsLNK(at: lnkURL),
                  let exeURL = resolveWindowsPath(parsed.targetPath, inDriveC: driveC),
                  exeURL.pathExtension.lowercased() == "exe",
                  fm.fileExists(atPath: exeURL.path) else {
                continue
            }

            let exeLower = exeURL.lastPathComponent.lowercased()
            if skipNameTokens.contains(where: { exeLower.contains($0) }) { continue }

            let canonical = exeURL.path.lowercased()
            guard !seenExes.contains(canonical) else { continue }
            seenExes.insert(canonical)

            programs.append(
                ProgramProfile(
                    name: shortcutName,
                    executablePath: exeURL.path,
                    arguments: parsed.arguments
                )
            )
        }

        // Also pin any known game launcher executables present in drive_c if not already captured via .lnk
        for launcher in LauncherRecipe.catalog {
            for subpath in launcher.expectedExeSubpaths {
                let candidate = driveC.appendingPathComponent(subpath)
                if fm.fileExists(atPath: candidate.path) {
                    let canonical = candidate.path.lowercased()
                    if !seenExes.contains(canonical) {
                        seenExes.insert(canonical)
                        programs.insert(
                            ProgramProfile(
                                name: launcher.name,
                                executablePath: candidate.path,
                                arguments: launcher.defaultLaunchArgs
                            ),
                            at: 0
                        )
                    }
                    break
                }
            }
        }

        return programs
    }

    private func extractQuotedWindowsPath(fromCXMenuScript script: String) -> String? {
        guard let range = script.range(of: "--start \"") else { return nil }
        let rest = script[range.upperBound...]
        guard let endQuote = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<endQuote])
    }

    /// Case-insensitive resolution of `C:\...` or `C:/...` into `<bottle>/drive_c/...`
    private func resolveWindowsPath(_ winPath: String, inDriveC driveC: URL) -> URL? {
        var cleaned = winPath.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "\\", with: "/")
        if cleaned.lowercased().hasPrefix("c:/") {
            cleaned = String(cleaned.dropFirst(3))
        } else if cleaned.lowercased().hasPrefix("c:") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasPrefix("/") { cleaned.removeFirst() }
        guard !cleaned.isEmpty else { return nil }

        let direct = driveC.appendingPathComponent(cleaned)
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }

        // Walk components case-insensitively
        var current = driveC
        let fm = FileManager.default
        for component in cleaned.split(separator: "/").map(String.init) {
            let exact = current.appendingPathComponent(component)
            if fm.fileExists(atPath: exact.path) {
                current = exact
                continue
            }
            guard let items = try? fm.contentsOfDirectory(atPath: current.path),
                  let match = items.first(where: { $0.caseInsensitiveCompare(component) == .orderedSame }) else {
                return nil
            }
            current = current.appendingPathComponent(match)
        }
        return current
    }

    // MARK: - Minimal Pure-Swift Microsoft Shell Link (.lnk) Binary Parser

    private struct ParsedLNK {
        let targetPath: String
        let arguments: String
    }

    private func parseWindowsLNK(at url: URL) -> ParsedLNK? {
        guard let data = try? Data(contentsOf: url), data.count >= 0x4C else { return nil }
        // HeaderSize must be 0x0000004C
        guard readUInt32(data, at: 0) == 0x4C else { return nil }

        let flags = readUInt32(data, at: 0x14)
        let hasTargetIDList = (flags & 0x01) != 0
        let hasLinkInfo = (flags & 0x02) != 0
        let hasName = (flags & 0x04) != 0
        let hasRelativePath = (flags & 0x08) != 0
        let hasWorkingDir = (flags & 0x10) != 0
        let hasArguments = (flags & 0x20) != 0
        let isUnicode = (flags & 0x80) != 0

        var offset = 0x4C

        if hasTargetIDList {
            guard offset + 2 <= data.count else { return nil }
            let idListSize = Int(readUInt16(data, at: offset))
            offset += 2 + idListSize
        }

        var localBasePath: String?
        if hasLinkInfo {
            guard offset + 4 <= data.count else { return nil }
            let linkInfoStart = offset
            let linkInfoSize = Int(readUInt32(data, at: linkInfoStart))
            if linkInfoSize >= 0x1C && linkInfoStart + linkInfoSize <= data.count {
                let headerSize = Int(readUInt32(data, at: linkInfoStart + 4))
                let infoFlags = readUInt32(data, at: linkInfoStart + 8)
                let hasVolumeAndLocal = (infoFlags & 0x01) != 0

                if hasVolumeAndLocal {
                    if headerSize >= 0x24,
                       let uBaseOff = Optional(Int(readUInt32(data, at: linkInfoStart + 0x1C))),
                       uBaseOff > 0,
                       let baseStr = readUTF16NullTerminated(data, at: linkInfoStart + uBaseOff) {
                        let uSuffixOff = Int(readUInt32(data, at: linkInfoStart + 0x20))
                        let suffix = uSuffixOff > 0 ? (readUTF16NullTerminated(data, at: linkInfoStart + uSuffixOff) ?? "") : ""
                        localBasePath = baseStr + suffix
                    } else {
                        let baseOff = Int(readUInt32(data, at: linkInfoStart + 0x10))
                        let suffixOff = Int(readUInt32(data, at: linkInfoStart + 0x18))
                        if baseOff > 0, let baseStr = readASCIINullTerminated(data, at: linkInfoStart + baseOff) {
                            let suffix = suffixOff > 0 ? (readASCIINullTerminated(data, at: linkInfoStart + suffixOff) ?? "") : ""
                            localBasePath = baseStr + suffix
                        }
                    }
                }
            }
            offset = linkInfoStart + linkInfoSize
        }

        var relativePath: String?
        var arguments = ""

        if hasName { _ = readCountedString(data, offset: &offset, isUnicode: isUnicode) }
        if hasRelativePath { relativePath = readCountedString(data, offset: &offset, isUnicode: isUnicode) }
        if hasWorkingDir { _ = readCountedString(data, offset: &offset, isUnicode: isUnicode) }
        if hasArguments {
            let rawArgs = readCountedString(data, offset: &offset, isUnicode: isUnicode) ?? ""
            arguments = rawArgs
                .replacingOccurrences(of: "\0", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let target = localBasePath, target.lowercased().hasSuffix(".exe") {
            return ParsedLNK(targetPath: target, arguments: arguments)
        }
        if let rel = relativePath, rel.lowercased().hasSuffix(".exe") {
            let cleanedRel = rel.replacingOccurrences(of: ".\\", with: "")
            return ParsedLNK(targetPath: "C:\\\(cleanedRel)", arguments: arguments)
        }

        // Fallback: scan binary for an embedded C:\...\.exe path string
        if let scanned = scanForEmbeddedExePath(in: data) {
            return ParsedLNK(targetPath: scanned, arguments: arguments)
        }
        return nil
    }

    private func scanForEmbeddedExePath(in data: Data) -> String? {
        guard let ascii = String(data: data, encoding: .isoLatin1) else { return nil }
        let pattern = #"[Cc]:\\[^\x00-\x1F\"<>|]+\.exe"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: ascii, range: NSRange(ascii.startIndex..., in: ascii)),
           let range = Range(match.range, in: ascii) {
            return String(ascii[range])
        }
        return nil
    }

    private func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private func readASCIINullTerminated(_ data: Data, at offset: Int) -> String? {
        guard offset >= 0 && offset < data.count else { return nil }
        var end = offset
        while end < data.count && data[end] != 0 { end += 1 }
        return String(data: data[offset..<end], encoding: .utf8)
            ?? String(data: data[offset..<end], encoding: .isoLatin1)
    }

    private func readUTF16NullTerminated(_ data: Data, at offset: Int) -> String? {
        guard offset >= 0 && offset + 2 <= data.count else { return nil }
        var end = offset
        while end + 1 < data.count && !(data[end] == 0 && data[end + 1] == 0) {
            end += 2
        }
        return String(data: data[offset..<end], encoding: .utf16LittleEndian)
    }

    private func readCountedString(_ data: Data, offset: inout Int, isUnicode: Bool) -> String? {
        guard offset + 2 <= data.count else { return nil }
        let charCount = Int(readUInt16(data, at: offset))
        offset += 2
        let byteCount = isUnicode ? charCount * 2 : charCount
        guard offset + byteCount <= data.count else { return nil }
        let slice = data[offset..<(offset + byteCount)]
        offset += byteCount
        if isUnicode {
            return String(data: slice, encoding: .utf16LittleEndian)
        } else {
            return String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1)
        }
    }

    private func uniqueName(base: String, existing: Set<String>) -> String {
        if !existing.contains(base) { return base }
        var i = 2
        while existing.contains("\(base) (\(i))") { i += 1 }
        return "\(base) (\(i))"
    }

    private func uniqueDestinationURL(for displayName: String) -> URL {
        let fm = FileManager.default
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = displayName.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = cleaned.isEmpty ? "Migrated-Bottle" : cleaned
        var candidate = AnvilPaths.bottlesDir.appendingPathComponent(safe, isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = AnvilPaths.bottlesDir.appendingPathComponent("\(safe)-\(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }
}
