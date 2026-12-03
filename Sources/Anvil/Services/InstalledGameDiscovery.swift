import Foundation

/// Automatically discovers games and apps installed inside a bottle by Steam, Epic Games,
/// GOG Galaxy, EA App, Ubisoft Connect, Battle.net, or standalone Windows installers so
/// Anvil can auto-pin them into the bottle without manual scanning.
final class InstalledGameDiscovery {
    static let shared = InstalledGameDiscovery()
    private init() {}

    private let skipNameTokens: [String] = [
        "uninstall", "unins", "readme", "license", "website", "support",
        "repair", "crash", "redist", "vcredist", "vc_redist", "dxsetup",
        "directx", "dotnet", "physx", "helper", "updater", "reporter",
        "overlay", "webhelper", "steamworks common", "proton", "steam linux runtime",
        "anticheat", "easyanticheat", "beservice", "battleye", "installscript",
        "cleanup", "touchup", "activationui", "link2ea", "eabackgroundservice",
        "ealaunchhelper", "easteamproxy", "upc.exe", "ubisoftgamelauncher"
    ]

    /// Returns newly discovered `ProgramProfile`s in `bottle` that are not already pinned and not in `ignoredAutoPinPaths`.
    func discoverNewPrograms(in bottle: Bottle) -> [ProgramProfile] {
        let driveC = bottle.driveCURL
        guard FileManager.default.fileExists(atPath: driveC.path) else { return [] }

        var existingPaths = Set(bottle.pinnedPrograms.map { canonical($0.executablePath) })
        let ignoredPaths = Set(bottle.ignoredAutoPinPaths.map { canonical($0) })
        var discovered: [ProgramProfile] = []

        func consider(name: String, exeURL: URL, arguments: String = "") {
            guard FileManager.default.fileExists(atPath: exeURL.path),
                  exeURL.pathExtension.lowercased() == "exe" else { return }
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty, !shouldSkip(name: cleanName, exeName: exeURL.lastPathComponent) else { return }

            let key = canonical(exeURL.path)
            guard !existingPaths.contains(key), !ignoredPaths.contains(key) else { return }
            existingPaths.insert(key)

            let cleanArgs = arguments
                .replacingOccurrences(of: "\0", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            discovered.append(
                ProgramProfile(
                    name: cleanName,
                    executablePath: exeURL.path,
                    arguments: cleanArgs
                )
            )
        }

        // 1. Steam installed games (steamapps/appmanifest_*.acf)
        for item in discoverSteamGames(in: driveC) {
            consider(name: item.name, exeURL: item.exeURL, arguments: item.arguments)
        }

        // 2. Epic Games installed titles (ProgramData/Epic/EpicGamesLauncher/Data/Manifests/*.item)
        for item in discoverEpicGames(in: driveC) {
            consider(name: item.name, exeURL: item.exeURL, arguments: item.arguments)
        }

        // 3. GOG Galaxy installed titles (goggame-*.info)
        for item in discoverGOGGames(in: driveC) {
            consider(name: item.name, exeURL: item.exeURL, arguments: item.arguments)
        }

        // 4. Desktop & Start Menu .lnk shortcuts (EA App, Ubisoft Connect, Battle.net, standalone installers)
        for item in discoverShortcutApps(in: driveC) {
            consider(name: item.name, exeURL: item.exeURL, arguments: item.arguments)
        }

        // 5. Dedicated launcher game folders fallback (EA Games, Ubisoft games)
        for item in discoverLauncherFolderGames(in: driveC) {
            consider(name: item.name, exeURL: item.exeURL, arguments: item.arguments)
        }

        return discovered
    }

    // MARK: - 1. Steam (.acf manifests)

    private struct FoundApp {
        let name: String
        let exeURL: URL
        let arguments: String
    }

    private func discoverSteamGames(in driveC: URL) -> [FoundApp] {
        let fm = FileManager.default
        let steamRoots = [
            driveC.appendingPathComponent("Program Files (x86)/Steam/steamapps", isDirectory: true),
            driveC.appendingPathComponent("Program Files/Steam/steamapps", isDirectory: true)
        ]

        var results: [FoundApp] = []
        for steamapps in steamRoots where fm.fileExists(atPath: steamapps.path) {
            guard let files = try? fm.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension.lowercased() == "acf" {
                guard let content = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let appID = parseACFValue(key: "appid", in: content) ?? ""
                // Skip Steamworks Common Redistributables (228980)
                if appID == "228980" { continue }

                // Only pin fully installed titles (StateFlags bit 4 = StateFullyInstalled)
                if let flagsStr = parseACFValue(key: "StateFlags", in: content),
                   let flags = Int(flagsStr),
                   (flags & 4) == 0 {
                    continue
                }

                guard let name = parseACFValue(key: "name", in: content),
                      let installDir = parseACFValue(key: "installdir", in: content),
                      !installDir.isEmpty else { continue }

                let gameDir = steamapps.appendingPathComponent("common/\(installDir)", isDirectory: true)
                if let exe = findPrimaryGameExecutable(in: gameDir, hintName: name) {
                    results.append(FoundApp(name: name, exeURL: exe, arguments: ""))
                }
            }
        }
        return results
    }

    private func parseACFValue(key: String, in text: String) -> String? {
        let pattern = "\"\(NSRegularExpression.escapedPattern(for: key))\"\\s+\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    // MARK: - 2. Epic Games (.item JSON manifests)

    private struct EpicManifest: Decodable {
        let DisplayName: String?
        let InstallLocation: String?
        let LaunchExecutable: String?
        let LaunchCommand: String?
        let bIsIncompleteInstall: Bool?
    }

    private func discoverEpicGames(in driveC: URL) -> [FoundApp] {
        let fm = FileManager.default
        let manifestsDir = driveC.appendingPathComponent("ProgramData/Epic/EpicGamesLauncher/Data/Manifests", isDirectory: true)
        guard fm.fileExists(atPath: manifestsDir.path),
              let files = try? fm.contentsOfDirectory(at: manifestsDir, includingPropertiesForKeys: nil) else {
            return []
        }

        var results: [FoundApp] = []
        for file in files where file.pathExtension.lowercased() == "item" {
            guard let data = try? Data(contentsOf: file),
                  let manifest = try? JSONDecoder().decode(EpicManifest.self, from: data),
                  manifest.bIsIncompleteInstall != true,
                  let name = manifest.DisplayName,
                  let installLoc = manifest.InstallLocation,
                  let launchExe = manifest.LaunchExecutable,
                  !launchExe.isEmpty else { continue }

            let combinedWinPath = installLoc.trimmingCharacters(in: CharacterSet(charactersIn: "\\/")) + "\\" + launchExe
            if let exeURL = resolveWindowsPath(combinedWinPath, inDriveC: driveC) {
                results.append(FoundApp(name: name, exeURL: exeURL, arguments: manifest.LaunchCommand ?? ""))
            }
        }
        return results
    }

    // MARK: - 3. GOG Galaxy (goggame-*.info JSON)

    private struct GOGGameInfo: Decodable {
        let name: String?
        let playTasks: [PlayTask]?

        struct PlayTask: Decodable {
            let isPrimary: Bool?
            let path: String?
            let arguments: String?
            let type: String?
        }
    }

    private func discoverGOGGames(in driveC: URL) -> [FoundApp] {
        let fm = FileManager.default
        let gogRoots = [
            driveC.appendingPathComponent("Program Files (x86)/GOG Galaxy/Games", isDirectory: true),
            driveC.appendingPathComponent("Program Files/GOG Galaxy/Games", isDirectory: true),
            driveC.appendingPathComponent("GOG Games", isDirectory: true)
        ]

        var results: [FoundApp] = []
        for root in gogRoots where fm.fileExists(atPath: root.path) {
            guard let gameDirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for gameDir in gameDirs {
                let isDir = (try? gameDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }

                if let entries = try? fm.contentsOfDirectory(at: gameDir, includingPropertiesForKeys: nil),
                   let infoFile = entries.first(where: { $0.lastPathComponent.hasPrefix("goggame-") && $0.pathExtension.lowercased() == "info" }),
                   let data = try? Data(contentsOf: infoFile),
                   let info = try? JSONDecoder().decode(GOGGameInfo.self, from: data),
                   let name = info.name {
                    let task = info.playTasks?.first(where: { $0.isPrimary == true && ($0.path?.lowercased().hasSuffix(".exe") == true) })
                        ?? info.playTasks?.first(where: { $0.path?.lowercased().hasSuffix(".exe") == true })
                    if let relPath = task?.path {
                        let normalized = relPath.replacingOccurrences(of: "\\", with: "/")
                        let exeURL = gameDir.appendingPathComponent(normalized)
                        if fm.fileExists(atPath: exeURL.path) {
                            results.append(FoundApp(name: name, exeURL: exeURL, arguments: task?.arguments ?? ""))
                            continue
                        }
                    }
                }

                // Fallback: primary .exe inside GOG game directory
                if let exe = findPrimaryGameExecutable(in: gameDir, hintName: gameDir.lastPathComponent) {
                    results.append(FoundApp(name: gameDir.lastPathComponent, exeURL: exe, arguments: ""))
                }
            }
        }
        return results
    }

    // MARK: - 4. Desktop & Start Menu Shortcuts (.lnk)

    private func discoverShortcutApps(in driveC: URL) -> [FoundApp] {
        let fm = FileManager.default
        let usersDir = driveC.appendingPathComponent("users", isDirectory: true)
        var roots: [URL] = [
            driveC.appendingPathComponent("ProgramData/Microsoft/Windows/Start Menu", isDirectory: true)
        ]

        if let userEntries = try? fm.contentsOfDirectory(at: usersDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for userDir in userEntries {
                roots.append(userDir.appendingPathComponent("Desktop", isDirectory: true))
                roots.append(userDir.appendingPathComponent("AppData/Roaming/Microsoft/Windows/Start Menu", isDirectory: true))
            }
        }

        var results: [FoundApp] = []
        var seenLinks = Set<String>()

        for root in roots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let fileURL as URL in enumerator where fileURL.pathExtension.lowercased() == "lnk" {
                let key = fileURL.resolvingSymlinksInPath().path.lowercased()
                guard !seenLinks.contains(key) else { continue }
                seenLinks.insert(key)

                let name = fileURL.deletingPathExtension().lastPathComponent
                guard let parsed = parseWindowsLNK(at: fileURL),
                      let exeURL = resolveWindowsPath(parsed.targetPath, inDriveC: driveC) else {
                    continue
                }
                // Skip built-in Windows/Wine system utilities
                let lowerPath = exeURL.path.lowercased()
                if lowerPath.contains("/windows/system32/") || lowerPath.contains("/windows/syswow64/") {
                    continue
                }
                results.append(FoundApp(name: name, exeURL: exeURL, arguments: parsed.arguments))
            }
        }
        return results
    }

    // MARK: - 5. EA Games & Ubisoft Folder Fallback

    private func discoverLauncherFolderGames(in driveC: URL) -> [FoundApp] {
        let fm = FileManager.default
        let launcherGameRoots = [
            driveC.appendingPathComponent("Program Files/EA Games", isDirectory: true),
            driveC.appendingPathComponent("Program Files (x86)/EA Games", isDirectory: true),
            driveC.appendingPathComponent("Program Files (x86)/Ubisoft/Ubisoft Game Launcher/games", isDirectory: true),
            driveC.appendingPathComponent("Program Files/Ubisoft/Ubisoft Game Launcher/games", isDirectory: true)
        ]

        var results: [FoundApp] = []
        for root in launcherGameRoots where fm.fileExists(atPath: root.path) {
            guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for gameDir in dirs {
                let isDir = (try? gameDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if let exe = findPrimaryGameExecutable(in: gameDir, hintName: gameDir.lastPathComponent) {
                    results.append(FoundApp(name: gameDir.lastPathComponent, exeURL: exe, arguments: ""))
                }
            }
        }
        return results
    }

    // MARK: - Primary Game Executable Heuristic

    private func findPrimaryGameExecutable(in gameDir: URL, hintName: String) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: gameDir.path),
              let enumerator = fm.enumerator(
                at: gameDir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return nil
        }

        let normalizedHint = alphanumericLower(hintName)
        let normalizedFolder = alphanumericLower(gameDir.lastPathComponent)
        let baseDepth = gameDir.pathComponents.count

        var bestURL: URL?
        var bestScore = Int.min

        for case let url as URL in enumerator {
            let depth = url.pathComponents.count - baseDepth
            let lowerComponent = url.lastPathComponent.lowercased()
            if lowerComponent == "_commonredist" || lowerComponent == "redist" || lowerComponent == "support" || lowerComponent == "directx" || lowerComponent == "easyanticheat" || lowerComponent == "battleye" {
                enumerator.skipDescendants()
                continue
            }
            if depth > 4 {
                enumerator.skipDescendants()
                continue
            }
            guard url.pathExtension.lowercased() == "exe" else { continue }
            guard !shouldSkip(name: url.deletingPathExtension().lastPathComponent, exeName: url.lastPathComponent) else { continue }

            let stem = alphanumericLower(url.deletingPathExtension().lastPathComponent)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            // Ignore tiny stub launchers (< 50 KB) unless nothing else exists
            var score = 0
            if stem == normalizedHint || stem == normalizedFolder { score += 500 }
            else if !normalizedHint.isEmpty && (stem.contains(normalizedHint) || normalizedHint.contains(stem)) { score += 250 }
            else if !normalizedFolder.isEmpty && (stem.contains(normalizedFolder) || normalizedFolder.contains(stem)) { score += 200 }

            // Prefer Unreal Shipping binaries & Win64 builds
            if lowerComponent.contains("win64-shipping") { score += 300 }
            if url.path.lowercased().contains("/binaries/win64/") { score += 120 }
            if depth == 1 { score += 100 }
            else if depth == 2 { score += 50 }

            score += min(size / 200_000, 150)

            if score > bestScore {
                bestScore = score
                bestURL = url
            }
        }
        return bestURL
    }

    private func shouldSkip(name: String, exeName: String) -> Bool {
        let lowerName = name.lowercased()
        let lowerExe = exeName.lowercased()
        return skipNameTokens.contains { lowerName.contains($0) || lowerExe.contains($0) }
    }

    private func alphanumericLower(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
    }

    // MARK: - Windows Path & .lnk Binary Parsing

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

    private struct ParsedLNK {
        let targetPath: String
        let arguments: String
    }

    private func parseWindowsLNK(at url: URL) -> ParsedLNK? {
        guard let data = try? Data(contentsOf: url), data.count >= 0x4C else { return nil }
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
                if (infoFlags & 0x01) != 0 {
                    if headerSize >= 0x24 {
                        let uBaseOff = Int(readUInt32(data, at: linkInfoStart + 0x1C))
                        if uBaseOff > 0, let baseStr = readUTF16NullTerminated(data, at: linkInfoStart + uBaseOff) {
                            let uSuffixOff = Int(readUInt32(data, at: linkInfoStart + 0x20))
                            let suffix = uSuffixOff > 0 ? (readUTF16NullTerminated(data, at: linkInfoStart + uSuffixOff) ?? "") : ""
                            localBasePath = baseStr + suffix
                        }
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
            arguments = (readCountedString(data, offset: &offset, isUnicode: isUnicode) ?? "")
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
        if let ascii = String(data: data, encoding: .isoLatin1),
           let regex = try? NSRegularExpression(pattern: #"[Cc]:\\[^\x00-\x1F\"<>|]+\.exe"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: ascii, range: NSRange(ascii.startIndex..., in: ascii)),
           let range = Range(match.range, in: ascii) {
            return ParsedLNK(targetPath: String(ascii[range]), arguments: arguments)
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
        return String(data: data[offset..<end], encoding: .utf8) ?? String(data: data[offset..<end], encoding: .isoLatin1)
    }

    private func readUTF16NullTerminated(_ data: Data, at offset: Int) -> String? {
        guard offset >= 0 && offset + 2 <= data.count else { return nil }
        var end = offset
        while end + 1 < data.count && !(data[end] == 0 && data[end + 1] == 0) { end += 2 }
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
        return isUnicode
            ? String(data: slice, encoding: .utf16LittleEndian)
            : (String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1))
    }
}
