import Foundation

/// Scans common macOS folders for Apple Game Porting Toolkit DMGs and watches ~/Downloads
/// so newly downloaded DMGs are auto-imported the instant Chrome/Safari finishes writing them.
final class GPTKAutoDetector {
    static let shared = GPTKAutoDetector()

    private var watchTimer: Timer?
    private var sizeTracker: [String: Int64] = [:]
    private var baselineFiles: Set<String> = []

    private init() {}

    /// Searches ~/Downloads and ~/Desktop for Apple GPTK / Evaluation Environment DMGs (newest first).
    func findLocalGPTKDMGs() -> [URL] {
        let fm = FileManager.default
        let searchDirs = [
            fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        ].compactMap { $0 }

        var matches: [(url: URL, modified: Date)] = []
        for dir in searchDirs {
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for file in files where isLikelyGPTKDMG(file) {
                let vals = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey])
                guard vals?.isRegularFile == true, (vals?.fileSize ?? 0) > 10_000_000 else { continue }
                matches.append((file, vals?.contentModificationDate ?? .distantPast))
            }
        }

        return matches
            .sorted { $0.modified > $1.modified }
            .map(\.url)
    }

    func bestLocalGPTKDMG() -> URL? {
        findLocalGPTKDMGs().first
    }

    func isLikelyGPTKDMG(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "dmg" else { return false }
        let name = url.lastPathComponent.lowercased()
        // Ignore partial browser downloads
        if name.hasSuffix(".crdownload") || name.hasSuffix(".download") || name.hasSuffix(".part") {
            return false
        }
        return name.contains("game_porting_toolkit")
            || name.contains("game porting toolkit")
            || name.contains("evaluation environment for windows games")
            || name.contains("gptk")
    }

    /// Starts watching ~/Downloads for a completed Apple GPTK DMG download.
    /// Waits until the file size is >10MB and completely stable across two consecutive checks before firing.
    @MainActor
    func startWatchingDownloads(includeExisting: Bool = false, onReady: @escaping @MainActor (URL) -> Void) {
        stopWatchingDownloads()
        let fm = FileManager.default
        guard let downloadsDir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }

        sizeTracker = [:]
        if includeExisting {
            baselineFiles = []
        } else {
            let existing = (try? fm.contentsOfDirectory(atPath: downloadsDir.path)) ?? []
            baselineFiles = Set(existing)
        }

        watchTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in
                GPTKAutoDetector.shared.pollDownloads(downloadsDir: downloadsDir, onReady: onReady)
            }
        }
    }

    @MainActor
    private func pollDownloads(downloadsDir: URL, onReady: @escaping @MainActor (URL) -> Void) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: downloadsDir,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for file in files where isLikelyGPTKDMG(file) {
            let name = file.lastPathComponent
            if baselineFiles.contains(name) { continue }
            if fm.fileExists(atPath: file.path + ".download") || fm.fileExists(atPath: file.path + ".crdownload") {
                continue
            }
            let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard vals?.isRegularFile == true, let size = vals?.fileSize, size > 10_000_000 else { continue }

            let size64 = Int64(size)
            if let prev = sizeTracker[file.path], prev == size64 {
                stopWatchingDownloads()
                onReady(file)
                return
            } else {
                sizeTracker[file.path] = size64
            }
        }
    }

    @MainActor
    func stopWatchingDownloads() {
        watchTimer?.invalidate()
        watchTimer = nil
        sizeTracker = [:]
    }
}
