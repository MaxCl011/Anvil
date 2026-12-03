import Foundation
import AppKit

struct AppReleaseUpdate: Identifiable, Equatable {
    let id: String
    let version: String
    let tagName: String
    let releaseName: String
    let releaseNotes: String
    let releasePageURL: URL
    let downloadURL: URL
    let assetName: String
    let assetSize: Int64
    let isDMG: Bool
}

/// Checks GitHub Releases (`MaxCl011/Anvil`) for newer versions of Anvil.app,
/// downloads the release `.dmg` or `.zip`, replaces the running `.app` bundle in-place,
/// and automatically relaunches the updated app.
final class AppSelfUpdater {
    static let shared = AppSelfUpdater()
    private init() {}

    static let repoOwner = "MaxCl011"
    static let repoName = "Anvil"

    var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    private struct GitHubReleasePayload: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool?
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64
        }
    }

    /// Checks GitHub Releases for a newer Anvil app release. Returns `nil` if already up-to-date or no releases exist yet.
    func checkForAppUpdate() async -> AppReleaseUpdate? {
        let latestURL = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases/latest")!
        if let release = await fetchRelease(from: latestURL),
           let update = makeUpdateIfNewer(from: release) {
            return update
        }

        // Fallback to /releases list in case the newest release is marked as a prerelease
        let listURL = URL(string: "https://api.github.com/repos/\(Self.repoOwner)/\(Self.repoName)/releases?per_page=5")!
        if let releases = await fetchReleaseList(from: listURL) {
            for release in releases where release.draft != true {
                if let update = makeUpdateIfNewer(from: release) {
                    return update
                }
            }
        }
        return nil
    }

    private func fetchRelease(from url: URL) async -> GitHubReleasePayload? {
        var req = URLRequest(url: url)
        req.setValue("Anvil/\(currentAppVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode(GitHubReleasePayload.self, from: data)
    }

    private func fetchReleaseList(from url: URL) async -> [GitHubReleasePayload]? {
        var req = URLRequest(url: url)
        req.setValue("Anvil/\(currentAppVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return try? JSONDecoder().decode([GitHubReleasePayload].self, from: data)
    }

    private func makeUpdateIfNewer(from release: GitHubReleasePayload) -> AppReleaseUpdate? {
        let latestVersion = normalizeVersion(release.tag_name)
        let current = normalizeVersion(currentAppVersion)
        guard isVersion(latestVersion, newerThan: current) else { return nil }

        // Prefer .dmg asset, fallback to .zip asset
        let dmgAsset = release.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        let zipAsset = release.assets.first { $0.name.lowercased().hasSuffix(".zip") }
        guard let asset = dmgAsset ?? zipAsset,
              let dlURL = URL(string: asset.browser_download_url),
              let pageURL = URL(string: release.html_url) else {
            return nil
        }

        return AppReleaseUpdate(
            id: release.tag_name,
            version: latestVersion,
            tagName: release.tag_name,
            releaseName: (release.name?.isEmpty == false ? release.name! : "Anvil \(latestVersion)"),
            releaseNotes: (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            releasePageURL: pageURL,
            downloadURL: dlURL,
            assetName: asset.name,
            assetSize: asset.size,
            isDMG: asset.name.lowercased().hasSuffix(".dmg")
        )
    }

    /// Downloads the release DMG/ZIP, extracts the new Anvil.app, schedules an atomic in-place swap,
    /// and returns so the caller can terminate cleanly while the helper replaces & relaunches Anvil.app.
    func downloadAndPrepareInPlaceUpdate(
        _ update: AppReleaseUpdate,
        progress: @escaping @Sendable (String, Double?) -> Void,
        log: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws {
        let currentAppURL = Bundle.main.bundleURL
        guard currentAppURL.pathExtension.lowercased() == "app" else {
            throw AnvilError.message("In-place updates require running from Anvil.app (not a raw SwiftPM debug binary).")
        }

        let fm = FileManager.default
        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("AnvilSelfUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        let archiveURL = stagingRoot.appendingPathComponent(update.assetName)
        log(.info, "Downloading \(update.assetName) from GitHub Releases…")
        progress("Downloading Anvil \(update.version)…", 0.05)

        _ = try await DownloadManager.shared.downloadFile(
            from: update.downloadURL,
            to: archiveURL,
            expectedSize: update.assetSize
        ) { frac, _, _ in
            progress("Downloading Anvil \(update.version)…", frac.map { 0.05 + $0 * 0.75 })
        }

        let stagedAppURL = stagingRoot.appendingPathComponent("Anvil.app", isDirectory: true)

        if update.isDMG {
            progress("Extracting Anvil \(update.version) from DMG…", 0.85)
            let mountDir = stagingRoot.appendingPathComponent("mnt", isDirectory: true)
            try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

            let attach = try await ShellRunner.shared.run(
                executable: "/usr/bin/hdiutil",
                arguments: ["attach", "-nobrowse", "-readonly", "-mountpoint", mountDir.path, archiveURL.path]
            )
            guard attach.exitCode == 0 else {
                try? fm.removeItem(at: stagingRoot)
                throw AnvilError.message("Failed to mount update DMG: \(attach.stderr)")
            }
            defer {
                let detach = Process()
                detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                detach.arguments = ["detach", mountDir.path, "-quiet", "-force"]
                try? detach.run()
                detach.waitUntilExit()
            }

            guard let foundApp = findAppBundle(in: mountDir) else {
                try? fm.removeItem(at: stagingRoot)
                throw AnvilError.message("Anvil.app was not found inside \(update.assetName).")
            }

            let copyRes = try await ShellRunner.shared.run(
                executable: "/usr/bin/ditto",
                arguments: [foundApp.path, stagedAppURL.path]
            )
            guard copyRes.exitCode == 0 else {
                try? fm.removeItem(at: stagingRoot)
                throw AnvilError.message("Failed to extract Anvil.app: \(copyRes.stderr)")
            }
        } else {
            progress("Extracting Anvil \(update.version) archive…", 0.85)
            let unzipDir = stagingRoot.appendingPathComponent("unzip", isDirectory: true)
            try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
            let unzip = try await ShellRunner.shared.run(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", archiveURL.path, unzipDir.path]
            )
            guard unzip.exitCode == 0, let foundApp = findAppBundle(in: unzipDir) else {
                try? fm.removeItem(at: stagingRoot)
                throw AnvilError.message("Failed to extract Anvil.app from \(update.assetName).")
            }
            try fm.moveItem(at: foundApp, to: stagedAppURL)
        }

        // Verify the extracted bundle contains a real executable
        let newExec = stagedAppURL.appendingPathComponent("Contents/MacOS/Anvil").path
        guard fm.isExecutableFile(atPath: newExec) else {
            try? fm.removeItem(at: stagingRoot)
            throw AnvilError.message("Downloaded Anvil.app appears incomplete or corrupted.")
        }

        progress("Preparing restart…", 0.95)
        _ = try? await ShellRunner.shared.run(executable: "/usr/bin/xattr", arguments: ["-drs", "com.apple.quarantine", stagedAppURL.path])

        // Write & launch detached helper script that waits for Anvil to quit, replaces the .app in-place, and relaunches it
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let scriptURL = stagingRoot.appendingPathComponent("apply-update.sh")
        let targetPath = currentAppURL.path
        let stagedPath = stagedAppURL.path
        let rootPath = stagingRoot.path

        let script = """
        #!/bin/sh
        OLD_PID=\(currentPID)
        TARGET=\(shellQuote(targetPath))
        STAGED=\(shellQuote(stagedPath))
        STAGING_ROOT=\(shellQuote(rootPath))

        # Wait for the running Anvil instance to exit cleanly
        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ $i -lt 75 ]; do
          sleep 0.2
          i=$((i + 1))
        done

        # Replace the app bundle in-place (fallback to macOS admin prompt if /Applications is root-owned)
        if [ -w "$(dirname "$TARGET")" ] && [ -w "$TARGET" ]; then
          rm -rf "$TARGET" && mv "$STAGED" "$TARGET"
        else
          /usr/bin/osascript -e "do shell script \\"rm -rf '$TARGET' && mv '$STAGED' '$TARGET' && xattr -drs com.apple.quarantine '$TARGET'\\" with administrator privileges"
        fi

        if [ -d "$TARGET" ]; then
          /usr/bin/open "$TARGET"
        fi

        rm -rf "$STAGING_ROOT"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [scriptURL.path]
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()

        log(.success, "Anvil \(update.version) staged — restarting to finish update…")
        progress("Restarting into Anvil \(update.version)…", 1.0)
    }

    private func findAppBundle(in dir: URL) -> URL? {
        let fm = FileManager.default
        let direct = dir.appendingPathComponent("Anvil.app")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            if let app = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
                return app
            }
        }
        return nil
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func normalizeVersion(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        return cleaned
    }

    /// Numeric semantic version comparison (`1.0.10` > `1.0.2`, `1.1` > `1.0.9`)
    func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = lhs.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let b = rhs.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
