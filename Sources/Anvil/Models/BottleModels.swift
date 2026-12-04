import Foundation

enum WindowsVersion: String, Codable, CaseIterable, Identifiable {
    case win11 = "win11"
    case win10 = "win10"
    case win81 = "win81"
    case win7 = "win7"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .win11: return "Windows 11 (64-bit)"
        case .win10: return "Windows 10 (64-bit)"
        case .win81: return "Windows 8.1 (64-bit)"
        case .win7: return "Windows 7 (64-bit)"
        }
    }

    var shortName: String {
        switch self {
        case .win11: return "Win 11"
        case .win10: return "Win 10"
        case .win81: return "Win 8.1"
        case .win7: return "Win 7"
        }
    }
}

enum SyncMode: String, Codable, CaseIterable, Identifiable {
    case msync = "msync"
    case esync = "esync"
    case none = "none"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .msync: return "MSync (Recommended)"
        case .esync: return "ESync"
        case .none: return "Disabled"
        }
    }

    var description: String {
        switch self {
        case .msync: return "Mach semaphore synchronization — lowest CPU overhead on macOS"
        case .esync: return "Eventfd-based synchronization — fallback if a game has MSync issues"
        case .none: return "Standard wineserver sync — highest compatibility for legacy apps"
        }
    }
}

struct EnvVarItem: Identifiable, Codable, Hashable {
    let id: UUID
    var key: String
    var value: String
    var isEnabled: Bool

    init(id: UUID = UUID(), key: String, value: String, isEnabled: Bool = true) {
        self.id = id
        self.key = key
        self.value = value
        self.isEnabled = isEnabled
    }
}

struct ProgramProfile: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var executablePath: String      // Relative to bottle or absolute path to .exe
    var arguments: String
    var workingDirectory: String?
    var iconSymbol: String
    var graphicsOverride: GraphicsBackend? // nil = inherit bottle setting
    var customEnvVars: [EnvVarItem]
    var lastLaunchedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        executablePath: String,
        arguments: String = "",
        workingDirectory: String? = nil,
        iconSymbol: String = "gamecontroller.fill",
        graphicsOverride: GraphicsBackend? = nil,
        customEnvVars: [EnvVarItem] = [],
        lastLaunchedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.iconSymbol = iconSymbol
        self.graphicsOverride = graphicsOverride
        self.customEnvVars = customEnvVars
        self.lastLaunchedAt = lastLaunchedAt
    }
}

struct Bottle: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var path: String
    var engineID: UUID?
    var windowsVersion: WindowsVersion
    var graphicsBackend: GraphicsBackend
    var syncMode: SyncMode
    var retinaMode: Bool
    var metalHUD: Bool
    var metalFX: Bool
    var metalFXScale: Double
    var enableMetal4: Bool
    var enableDXR: Bool
    var maxFPS: Int
    var advertiseAVX: Bool
    var dxvkAsync: Bool
    var autoLoadLocalDLLs: Bool
    var customEnvVars: [EnvVarItem]
    var pinnedPrograms: [ProgramProfile]
    var ignoredAutoPinPaths: [String]
    var installedVerbs: [String]
    var createdAt: Date
    var lastUsedAt: Date?

    var url: URL { URL(fileURLWithPath: path) }
    var driveCURL: URL { url.appendingPathComponent("drive_c", isDirectory: true) }
    var system32URL: URL { driveCURL.appendingPathComponent("windows/system32", isDirectory: true) }
    var syswow64URL: URL { driveCURL.appendingPathComponent("windows/syswow64", isDirectory: true) }
    var deployedLayerManifestURL: URL { url.appendingPathComponent(".anvil-layer-manifest.json") }
    var isolatedEngineURL: URL { url.appendingPathComponent(".anvil-engine", isDirectory: true) }
    var dxmtCacheURL: URL { url.appendingPathComponent(".dxmt-cache", isDirectory: true) }
    var mullionCacheURL: URL { url.appendingPathComponent(".mullion-cache", isDirectory: true) }

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        engineID: UUID? = nil,
        windowsVersion: WindowsVersion = .win10,
        graphicsBackend: GraphicsBackend = .auto,
        syncMode: SyncMode = .msync,
        retinaMode: Bool = false,
        metalHUD: Bool = false,
        metalFX: Bool = false,
        metalFXScale: Double = 1.5,
        enableMetal4: Bool = true,
        enableDXR: Bool = false,
        maxFPS: Int = 0,
        advertiseAVX: Bool = true,
        dxvkAsync: Bool = true,
        autoLoadLocalDLLs: Bool = true,
        customEnvVars: [EnvVarItem] = [],
        pinnedPrograms: [ProgramProfile] = [],
        ignoredAutoPinPaths: [String] = [],
        installedVerbs: [String] = [],
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.engineID = engineID
        self.windowsVersion = windowsVersion
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.retinaMode = retinaMode
        self.metalHUD = metalHUD
        self.metalFX = metalFX
        self.metalFXScale = metalFXScale
        self.enableMetal4 = enableMetal4
        self.enableDXR = enableDXR
        self.maxFPS = maxFPS
        self.advertiseAVX = advertiseAVX
        self.dxvkAsync = dxvkAsync
        self.autoLoadLocalDLLs = autoLoadLocalDLLs
        self.customEnvVars = customEnvVars
        self.pinnedPrograms = pinnedPrograms
        self.ignoredAutoPinPaths = ignoredAutoPinPaths
        self.installedVerbs = installedVerbs
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        engineID = try c.decodeIfPresent(UUID.self, forKey: .engineID)
        windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? .win10
        graphicsBackend = try c.decodeIfPresent(GraphicsBackend.self, forKey: .graphicsBackend) ?? .auto
        syncMode = try c.decodeIfPresent(SyncMode.self, forKey: .syncMode) ?? .msync
        retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? false
        metalHUD = try c.decodeIfPresent(Bool.self, forKey: .metalHUD) ?? false
        metalFX = try c.decodeIfPresent(Bool.self, forKey: .metalFX) ?? false
        metalFXScale = try c.decodeIfPresent(Double.self, forKey: .metalFXScale) ?? 1.5
        enableMetal4 = try c.decodeIfPresent(Bool.self, forKey: .enableMetal4) ?? true
        enableDXR = try c.decodeIfPresent(Bool.self, forKey: .enableDXR) ?? false
        maxFPS = try c.decodeIfPresent(Int.self, forKey: .maxFPS) ?? 0
        advertiseAVX = try c.decodeIfPresent(Bool.self, forKey: .advertiseAVX) ?? true
        dxvkAsync = try c.decodeIfPresent(Bool.self, forKey: .dxvkAsync) ?? true
        autoLoadLocalDLLs = try c.decodeIfPresent(Bool.self, forKey: .autoLoadLocalDLLs) ?? true
        customEnvVars = try c.decodeIfPresent([EnvVarItem].self, forKey: .customEnvVars) ?? []
        pinnedPrograms = try c.decodeIfPresent([ProgramProfile].self, forKey: .pinnedPrograms) ?? []
        ignoredAutoPinPaths = try c.decodeIfPresent([String].self, forKey: .ignoredAutoPinPaths) ?? []
        installedVerbs = try c.decodeIfPresent([String].self, forKey: .installedVerbs) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
    }
}

enum InterfaceMode: String, Codable, CaseIterable, Identifiable {
    case normal = "normal"
    case advanced = "advanced"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .advanced: return "Advanced"
        }
    }
}

struct AppSettings: Codable {
    var defaultEngineID: UUID?
    var defaultGraphicsBackend: GraphicsBackend = .auto
    var defaultWindowsVersion: WindowsVersion = .win10
    var defaultSyncMode: SyncMode = .msync
    var wineDebugLevel: String = "-all"
    var autoOpenConsoleOnLaunch: Bool = false
    var interfaceMode: InterfaceMode = .normal
    var showFirstBootNotice: Bool = true

    init(
        defaultEngineID: UUID? = nil,
        defaultGraphicsBackend: GraphicsBackend = .auto,
        defaultWindowsVersion: WindowsVersion = .win10,
        defaultSyncMode: SyncMode = .msync,
        wineDebugLevel: String = "-all",
        autoOpenConsoleOnLaunch: Bool = false,
        interfaceMode: InterfaceMode = .normal,
        showFirstBootNotice: Bool = true
    ) {
        self.defaultEngineID = defaultEngineID
        self.defaultGraphicsBackend = defaultGraphicsBackend
        self.defaultWindowsVersion = defaultWindowsVersion
        self.defaultSyncMode = defaultSyncMode
        self.wineDebugLevel = wineDebugLevel
        self.autoOpenConsoleOnLaunch = autoOpenConsoleOnLaunch
        self.interfaceMode = interfaceMode
        self.showFirstBootNotice = showFirstBootNotice
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultEngineID = try c.decodeIfPresent(UUID.self, forKey: .defaultEngineID)
        defaultGraphicsBackend = try c.decodeIfPresent(GraphicsBackend.self, forKey: .defaultGraphicsBackend) ?? .auto
        defaultWindowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .defaultWindowsVersion) ?? .win10
        defaultSyncMode = try c.decodeIfPresent(SyncMode.self, forKey: .defaultSyncMode) ?? .msync
        wineDebugLevel = try c.decodeIfPresent(String.self, forKey: .wineDebugLevel) ?? "-all"
        autoOpenConsoleOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoOpenConsoleOnLaunch) ?? false
        interfaceMode = try c.decodeIfPresent(InterfaceMode.self, forKey: .interfaceMode) ?? .normal
        showFirstBootNotice = try c.decodeIfPresent(Bool.self, forKey: .showFirstBootNotice) ?? true
    }
}
