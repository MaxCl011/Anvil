import Foundation

struct GitHubRelease: Decodable {
    let tagName: String
    let name: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case draft
        case prerelease
        case assets
    }
}

struct GitHubAsset: Decodable {
    let name: String
    let size: Int64
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadURL = "browser_download_url"
    }
}

/// Bridges URLSessionDownloadDelegate callbacks (progress + completion) to async/await.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Double?, Int64, Int64) -> Void
    private var continuation: CheckedContinuation<Int64, Error>?
    private let lock = NSLock()
    private var lastReport = Date.distantPast

    init(destination: URL, onProgress: @escaping @Sendable (Double?, Int64, Int64) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func setContinuation(_ c: CheckedContinuation<Int64, Error>) {
        lock.lock(); continuation = c; lock.unlock()
    }

    private func finish(_ result: Result<Int64, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastReport) > 0.2 else { return }
        lastReport = now
        let frac = totalBytesExpectedToWrite > 0
            ? min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) : nil
        onProgress(frac, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // The temp file is deleted when this method returns, so move it now.
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(.failure(AnvilError.message("Download failed with HTTP \(http.statusCode) from \(downloadTask.originalRequest?.url?.host ?? "server")")))
            return
        }
        do {
            let fm = FileManager.default
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: location, to: destination)
            let size = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
            finish(.success(size))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }
}

final class DownloadManager {
    static let shared = DownloadManager()

    private init() {}

    /// Resolves a GitHub release (latest or specific tag, optionally including pre-releases) and picks the newest matching asset.
    func resolveGitHubAsset(
        owner: String,
        repo: String,
        tag: String?,
        assetPrefix: String,
        assetSuffix: String,
        excluding: [String] = [],
        includePrereleases: Bool = false
    ) async throws -> (tag: String, asset: GitHubAsset) {
        let urlString: String
        if let tag {
            urlString = "https://api.github.com/repos/\(owner)/\(repo)/releases/tags/\(tag)"
        } else if includePrereleases {
            urlString = "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=10"
        } else {
            urlString = "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
        }

        guard let url = URL(string: urlString) else {
            throw AnvilError.message("Invalid GitHub release URL: \(urlString)")
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Anvil-macOS/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let hint = status == 403 ? " (GitHub rate limit — try again in a few minutes)" : ""
            throw AnvilError.message("GitHub API returned HTTP \(status) for \(owner)/\(repo)\(hint)")
        }

        // Compare only the variable part between prefix and suffix, numerically and literally,
        // so "_7" > "_2" > "" (base build) and "v0.80" > "v0.9".
        func variablePart(_ name: String) -> String {
            String(name.dropFirst(assetPrefix.count).dropLast(assetSuffix.count))
        }

        func pickBestAsset(in release: GitHubRelease) -> GitHubAsset? {
            let matches = release.assets.filter { asset in
                asset.name.hasPrefix(assetPrefix)
                    && asset.name.hasSuffix(assetSuffix)
                    && !excluding.contains(where: { asset.name.contains($0) })
            }
            return matches.sorted {
                variablePart($0.name).compare(variablePart($1.name), options: [.numeric, .literal]) == .orderedDescending
            }.first
        }

        if tag == nil && includePrereleases {
            let releases = try JSONDecoder().decode([GitHubRelease].self, from: data)
            for release in releases where release.draft != true {
                if let best = pickBestAsset(in: release) {
                    return (release.tagName, best)
                }
            }
            throw AnvilError.message("No matching release asset (\(assetPrefix)*\(assetSuffix)) found in \(owner)/\(repo).")
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard let best = pickBestAsset(in: release) else {
            throw AnvilError.message("No matching release asset (\(assetPrefix)*\(assetSuffix)) found in \(owner)/\(repo).")
        }
        return (release.tagName, best)
    }

    /// Creates a unique scratch directory per operation so concurrent tasks never share files.
    func makeScratchDirectory(label: String) throws -> URL {
        let dir = AnvilPaths.downloadsDir.appendingPathComponent("\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Downloads a file to disk with progress. Verifies size when `expectedSize` is known.
    func downloadFile(
        from url: URL,
        to destinationURL: URL,
        expectedSize: Int64? = nil,
        onProgress: @escaping @Sendable (Double?, Int64, Int64) -> Void
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let delegate = DownloadDelegate(destination: destinationURL, onProgress: onProgress)
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60
        config.httpAdditionalHeaders = ["User-Agent": "Anvil-macOS/1.0"]
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let written: Int64 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.setContinuation(continuation)
                session.downloadTask(with: url).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }

        if let expectedSize, expectedSize > 0, written != expectedSize {
            try? FileManager.default.removeItem(at: destinationURL)
            throw AnvilError.message("Download incomplete: got \(ByteCountFormatter.string(fromByteCount: written, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: expectedSize, countStyle: .file)). Please try again.")
        }
        onProgress(1.0, written, written)
        return destinationURL
    }
}
