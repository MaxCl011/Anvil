import Foundation

struct ComponentUpdateItem: Identifiable {
    enum Kind {
        case engine(InstalledEngine, EngineCatalogItem)
        case recommendedEngine(EngineCatalogItem)
        case dxmt
        case dxvk
        case winetricks
        case d3dmetalLocalDMG(URL)
        case d3dmetalAppleCheck
    }

    enum State: Equatable {
        case upToDate
        case updateAvailable
        case manualCheck
        case updating(Double?)
        case updated
        case failed(String)
    }

    let id: String
    let name: String
    let currentVersion: String
    let latestVersion: String
    let detail: String
    let kind: Kind
    var state: State

    var isInstallable: Bool {
        switch state {
        case .updateAvailable, .failed:
            if case .d3dmetalAppleCheck = kind { return false }
            return true
        default:
            return false
        }
    }
}

final class UpdateManager {
    static let shared = UpdateManager()
    private init() {}

    /// Queries GitHub releases + local Downloads for newer Wine engines, DXMT, DXVK, Winetricks, and Apple GPTK DMGs.
    func checkAllUpdates(
        engines: [InstalledEngine],
        layers: InstalledLayersMetadata
    ) async -> [ComponentUpdateItem] {
        var results: [ComponentUpdateItem] = []

        // 1. Check each installed catalog engine (and also suggest WineCX 26.3 if not installed yet)
        var checkedCatalogIDs: Set<String> = []
        for engine in engines {
            guard let catID = engine.catalogID,
                  let catalogItem = EngineCatalogItem.catalog.first(where: { $0.id == catID }) else { continue }
            checkedCatalogIDs.insert(catID)

            do {
                let resolved = try await DownloadManager.shared.resolveGitHubAsset(
                    owner: catalogItem.repoOwner,
                    repo: catalogItem.repoName,
                    tag: catalogItem.releaseTag,
                    assetPrefix: catalogItem.assetPrefix,
                    assetSuffix: catalogItem.assetSuffix
                )
                let latestLabel: String = {
                    let base = resolved.asset.name
                        .replacingOccurrences(of: ".tar.xz", with: "")
                        .replacingOccurrences(of: ".tar.gz", with: "")
                    return base == "Libraries" ? resolved.tag : base
                }()

                let isNewer = !versionsMatch(installed: engine.version, latestTag: resolved.tag, latestAsset: latestLabel)
                results.append(ComponentUpdateItem(
                    id: "engine-\(engine.id.uuidString)",
                    name: engine.name,
                    currentVersion: engine.version,
                    latestVersion: latestLabel,
                    detail: isNewer
                        ? "New release \(latestLabel) available from \(catalogItem.repoOwner)/\(catalogItem.repoName)"
                        : "Running latest release from \(catalogItem.repoOwner)/\(catalogItem.repoName)",
                    kind: .engine(engine, catalogItem),
                    state: isNewer ? .updateAvailable : .upToDate
                ))
            } catch {
                results.append(ComponentUpdateItem(
                    id: "engine-\(engine.id.uuidString)",
                    name: engine.name,
                    currentVersion: engine.version,
                    latestVersion: "Check failed",
                    detail: error.localizedDescription,
                    kind: .engine(engine, catalogItem),
                    state: .failed(error.localizedDescription)
                ))
            }
        }

        // Suggest upgrading to WineCX 26.3 if the user doesn't have it installed yet
        if let cx26 = EngineCatalogItem.catalog.first(where: { $0.id == "wine-cx-26" }),
           !checkedCatalogIDs.contains(cx26.id) {
            if let resolved = try? await DownloadManager.shared.resolveGitHubAsset(
                owner: cx26.repoOwner, repo: cx26.repoName, tag: cx26.releaseTag,
                assetPrefix: cx26.assetPrefix, assetSuffix: cx26.assetSuffix
            ) {
                results.insert(ComponentUpdateItem(
                    id: "rec-\(cx26.id)",
                    name: cx26.name,
                    currentVersion: "Not installed",
                    latestVersion: resolved.tag,
                    detail: "Prebuilt Wine 11.23 + CrossOver 26.3 patches available on GitHub (\(ByteCountFormatter.string(fromByteCount: resolved.asset.size, countStyle: .file)))",
                    kind: .recommendedEngine(cx26),
                    state: .updateAvailable
                ), at: 0)
            }
        }

        // 2. Check DXMT (3Shain/dxmt)
        do {
            let resolved = try await DownloadManager.shared.resolveGitHubAsset(
                owner: "3Shain", repo: "dxmt", tag: nil,
                assetPrefix: "dxmt-", assetSuffix: ".tar.gz"
            )
            let current = GraphicsLayerManager.shared.isDXMTInstalled ? (layers.dxmtVersion ?? "Installed") : "Not installed"
            let needsUpdate = !GraphicsLayerManager.shared.isDXMTInstalled || current != resolved.tag
            results.append(ComponentUpdateItem(
                id: "layer-dxmt",
                name: "DXMT (DirectX 10/11 → Metal)",
                currentVersion: current,
                latestVersion: resolved.tag,
                detail: needsUpdate ? "Update to \(resolved.tag) from 3Shain/dxmt" : "Up to date (\(resolved.tag))",
                kind: .dxmt,
                state: needsUpdate ? .updateAvailable : .upToDate
            ))
        } catch {
            results.append(ComponentUpdateItem(
                id: "layer-dxmt",
                name: "DXMT (DirectX 10/11 → Metal)",
                currentVersion: layers.dxmtVersion ?? "Unknown",
                latestVersion: "Check failed",
                detail: error.localizedDescription,
                kind: .dxmt,
                state: .failed(error.localizedDescription)
            ))
        }

        // 3. Check DXVK (Gcenx/DXVK-macOS)
        do {
            let resolved = try await DownloadManager.shared.resolveGitHubAsset(
                owner: "Gcenx", repo: "DXVK-macOS", tag: nil,
                assetPrefix: "dxvk-macOS-", assetSuffix: ".tar.gz",
                excluding: ["builtin"]
            )
            let current = GraphicsLayerManager.shared.isDXVKInstalled ? (layers.dxvkVersion ?? "Installed") : "Not installed"
            let needsUpdate = !GraphicsLayerManager.shared.isDXVKInstalled || current != resolved.tag
            results.append(ComponentUpdateItem(
                id: "layer-dxvk",
                name: "DXVK + MoltenVK (DirectX 9–11)",
                currentVersion: current,
                latestVersion: resolved.tag,
                detail: needsUpdate ? "Update to \(resolved.tag) from Gcenx/DXVK-macOS" : "Up to date (\(resolved.tag))",
                kind: .dxvk,
                state: needsUpdate ? .updateAvailable : .upToDate
            ))
        } catch {
            results.append(ComponentUpdateItem(
                id: "layer-dxvk",
                name: "DXVK + MoltenVK (DirectX 9–11)",
                currentVersion: layers.dxvkVersion ?? "Unknown",
                latestVersion: "Check failed",
                detail: error.localizedDescription,
                kind: .dxvk,
                state: .failed(error.localizedDescription)
            ))
        }

        // 4. Check Winetricks (latest master commit date vs local file modification date)
        let wtStatus = await checkWinetricksUpdate()
        results.append(wtStatus)

        // 5. Check Apple GPTK / D3DMetal (detect newer DMG in ~/Downloads or offer Apple Developer check)
        let currentD3DM = GraphicsLayerManager.shared.isD3DMetalInstalled ? (layers.d3dmetalVersion ?? "Installed") : "Not installed"
        if let localDMG = GPTKAutoDetector.shared.bestLocalGPTKDMG(),
           localDMG.lastPathComponent != layers.d3dmetalSourceDMG || !GraphicsLayerManager.shared.isD3DMetalInstalled {
            results.append(ComponentUpdateItem(
                id: "layer-d3dmetal",
                name: "Apple D3DMetal (Game Porting Toolkit)",
                currentVersion: currentD3DM,
                latestVersion: localDMG.lastPathComponent,
                detail: "Newer GPTK DMG detected in your Downloads — ready to auto-import!",
                kind: .d3dmetalLocalDMG(localDMG),
                state: .updateAvailable
            ))
        } else {
            results.append(ComponentUpdateItem(
                id: "layer-d3dmetal",
                name: "Apple D3DMetal (Game Porting Toolkit)",
                currentVersion: currentD3DM,
                latestVersion: layers.d3dmetalSourceDMG ?? "Apple Developer",
                detail: "Apple hosts GPTK updates behind Apple Developer sign-in. Click Check Apple Developer to download & auto-import newer betas.",
                kind: .d3dmetalAppleCheck,
                state: .manualCheck
            ))
        }

        return results
    }

    private func versionsMatch(installed: String, latestTag: String, latestAsset: String) -> Bool {
        let cur = installed.lowercased()
        let tag = latestTag.lowercased()
        let asset = latestAsset.lowercased()
        if cur == tag || cur == asset || cur.contains(tag) || cur.contains(asset) {
            return true
        }
        // Handle Wine version strings like "wine-10.0 (Sikarugir)" vs "WS12WineSikarugir10.0_8"
        if asset.contains("10.0") && cur.contains("10.0") && cur.contains("sikarugir") {
            return true
        }
        if asset.contains("24.0.7") && cur.contains("24.0.7") {
            return true
        }
        return false
    }

    private func checkWinetricksUpdate() async -> ComponentUpdateItem {
        let installed = WinetricksManager.shared.isInstalled
        let localDate: Date? = installed
            ? (try? FileManager.default.attributesOfItem(atPath: AnvilPaths.winetricksScript.path)[.modificationDate] as? Date)
            : nil

        var request = URLRequest(url: URL(string: "https://api.github.com/repos/Winetricks/winetricks/commits?path=src/winetricks&per_page=1")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Anvil-macOS/1.0", forHTTPHeaderField: "User-Agent")

        struct CommitWrapper: Decodable {
            struct CommitInfo: Decodable {
                struct Committer: Decodable { let date: String }
                let committer: Committer
            }
            let sha: String
            let commit: CommitInfo
        }

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let commits = try JSONDecoder().decode([CommitWrapper].self, from: data)
            if let latest = commits.first {
                let shortSHA = String(latest.sha.prefix(7))
                let iso = ISO8601DateFormatter()
                let remoteDate = iso.date(from: latest.commit.committer.date)
                let needsUpdate: Bool
                if !installed {
                    needsUpdate = true
                } else if let localDate, let remoteDate {
                    needsUpdate = remoteDate > localDate.addingTimeInterval(60)
                } else {
                    needsUpdate = false
                }
                return ComponentUpdateItem(
                    id: "tool-winetricks",
                    name: "Winetricks (Game Runtimes & Fixes)",
                    currentVersion: installed ? (localDate?.formatted(date: .abbreviated, time: .omitted) ?? "Installed") : "Not installed",
                    latestVersion: "commit \(shortSHA)",
                    detail: needsUpdate ? "Newer Winetricks runtime fixes available on GitHub" : "Up to date (commit \(shortSHA))",
                    kind: .winetricks,
                    state: needsUpdate ? .updateAvailable : .upToDate
                )
            }
        } catch {}

        return ComponentUpdateItem(
            id: "tool-winetricks",
            name: "Winetricks (Game Runtimes & Fixes)",
            currentVersion: installed ? "Installed" : "Not installed",
            latestVersion: "Latest",
            detail: installed ? "Installed locally" : "Ready to install from Winetricks/winetricks",
            kind: .winetricks,
            state: installed ? .upToDate : .updateAvailable
        )
    }
}
