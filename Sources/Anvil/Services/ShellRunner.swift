import Foundation

struct CommandResult {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

enum AnvilError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

private final class LockedDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ data: Data) {
        lock.lock()
        storage.append(data)
        lock.unlock()
    }

    func utf8String() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: storage, encoding: .utf8) ?? ""
    }
}

final class ShellRunner {
    static let shared = ShellRunner()

    private let lock = NSLock()
    private var activeProcesses: [UUID: Process] = [:]

    private init() {}

    /// Checks whether Rosetta 2 is available on Apple Silicon (always true on Intel Macs)
    static func isRosettaInstalled() -> Bool {
        #if arch(arm64)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        p.arguments = ["-x86_64", "/usr/bin/true"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
        #else
        return true
        #endif
    }

    static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// Runs an executable asynchronously with optional live output callbacks
    @discardableResult
    func run(
        executable: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        workingDirectory: URL? = nil,
        useRosetta: Bool = false,
        onSpawned: (@Sendable (Int32) -> Void)? = nil,
        onStdout: (@Sendable (String) -> Void)? = nil,
        onStderr: (@Sendable (String) -> Void)? = nil
    ) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let taskID = UUID()

            // Note: Do NOT wrap x86_64 binaries with `/usr/bin/arch -x86_64` — `/usr/bin/arch` is
            // SIP-protected and macOS strips DYLD_FALLBACK_LIBRARY_PATH when invoking it.
            // macOS launches x86_64-only Mach-O binaries (wine, wine64, wineserver) under Rosetta 2 directly.
            _ = useRosetta
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            if let environment {
                process.environment = environment
            }
            if let workingDirectory {
                process.currentDirectoryURL = workingDirectory
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdoutBuffer = LockedDataBuffer()
            let stderrBuffer = LockedDataBuffer()

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                stdoutBuffer.append(data)
                if let str = String(data: data, encoding: .utf8) {
                    onStdout?(str)
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                stderrBuffer.append(data)
                if let str = String(data: data, encoding: .utf8) {
                    onStderr?(str)
                }
            }

            process.terminationHandler = { [weak self] proc in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let remErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                if !remOut.isEmpty {
                    stdoutBuffer.append(remOut)
                    if let str = String(data: remOut, encoding: .utf8) { onStdout?(str) }
                }
                if !remErr.isEmpty {
                    stderrBuffer.append(remErr)
                    if let str = String(data: remErr, encoding: .utf8) { onStderr?(str) }
                }
                let finalOut = stdoutBuffer.utf8String()
                let finalErr = stderrBuffer.utf8String()

                self?.removeProcess(id: taskID)

                continuation.resume(returning: CommandResult(
                    exitCode: proc.terminationStatus,
                    stdout: finalOut,
                    stderr: finalErr
                ))
            }

            do {
                self.registerProcess(id: taskID, process: process)
                try process.run()
                onSpawned?(process.processIdentifier)
            } catch {
                self.removeProcess(id: taskID)
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    var hasActiveProcesses: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeProcesses.values.contains { $0.isRunning }
    }

    func terminateAllRunningProcesses(force: Bool = false) {
        lock.lock()
        let procs = Array(activeProcesses.values)
        if force {
            activeProcesses.removeAll()
        }
        lock.unlock()

        for proc in procs where proc.isRunning {
            if force {
                kill(proc.processIdentifier, SIGKILL)
            } else {
                proc.terminate()
            }
        }
    }

    private func registerProcess(id: UUID, process: Process) {
        lock.lock()
        activeProcesses[id] = process
        lock.unlock()
    }

    private func removeProcess(id: UUID) {
        lock.lock()
        activeProcesses.removeValue(forKey: id)
        lock.unlock()
    }
}
