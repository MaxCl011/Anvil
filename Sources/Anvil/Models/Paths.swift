import Foundation

/// Centralized self-contained storage layout under ~/Library/Application Support/Anvil
enum AnvilPaths {
    static let appSupportRoot: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Anvil", isDirectory: true)
    }()

    static let enginesDir = appSupportRoot.appendingPathComponent("Engines", isDirectory: true)
    static let sharedFrameworksDir = enginesDir.appendingPathComponent("SharedFrameworks", isDirectory: true)
    static let layersDir = appSupportRoot.appendingPathComponent("Layers", isDirectory: true)
    static let bottlesDir = appSupportRoot.appendingPathComponent("Bottles", isDirectory: true)
    static let toolsDir = appSupportRoot.appendingPathComponent("Tools", isDirectory: true)
    static let downloadsDir = appSupportRoot.appendingPathComponent("Downloads", isDirectory: true)
    static let iconsDir = appSupportRoot.appendingPathComponent("Icons", isDirectory: true)

    static let mullionDir = layersDir.appendingPathComponent("Mullion", isDirectory: true)
    static let dxmtDir = layersDir.appendingPathComponent("DXMT", isDirectory: true)
    static let dxvkDir = layersDir.appendingPathComponent("DXVK", isDirectory: true)
    static let d3dmetalDir = layersDir.appendingPathComponent("D3DMetal", isDirectory: true)

    static let winetricksScript = toolsDir.appendingPathComponent("winetricks")
    static let enginesMetadataFile = appSupportRoot.appendingPathComponent("engines.json")
    static let layersMetadataFile = appSupportRoot.appendingPathComponent("layers.json")
    static let bottlesMetadataFile = appSupportRoot.appendingPathComponent("bottles.json")
    static let settingsFile = appSupportRoot.appendingPathComponent("settings.json")

    static func ensureDirectoriesExist() {
        let fm = FileManager.default
        let dirs = [
            appSupportRoot,
            enginesDir,
            layersDir,
            bottlesDir,
            toolsDir,
            downloadsDir,
            iconsDir,
            mullionDir,
            dxmtDir,
            dxvkDir,
            d3dmetalDir
        ]
        for dir in dirs {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
