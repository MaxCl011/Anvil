import Foundation

enum LogLevel: String, CaseIterable, Identifiable {
    case info = "INFO"
    case command = "CMD"
    case stdout = "OUT"
    case stderr = "ERR"
    case success = "OK"
    case warning = "WARN"

    var id: String { rawValue }
}

struct ConsoleEntry: Identifiable, Hashable {
    let id = UUID()
    let timestamp: Date
    let source: String
    let level: LogLevel
    let message: String
}

struct BackgroundTaskStatus: Identifiable {
    let id = UUID()
    var title: String
    var detail: String
    var progress: Double? // nil = indeterminate
}
