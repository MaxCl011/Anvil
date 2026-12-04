import Foundation

/// Graphics translation layer options for DirectX -> Metal / Vulkan
enum GraphicsBackend: String, Codable, CaseIterable, Identifiable {
    case auto = "auto"
    case d3dmetal = "d3dmetal"
    case mullion = "mullion"
    case dxmt = "dxmt"
    case dxvk = "dxvk"
    case wined3d = "wined3d"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto (Recommended)"
        case .d3dmetal: return "D3DMetal"
        case .mullion: return "Mullion"
        case .dxmt: return "DXMT"
        case .dxvk: return "DXVK + MoltenVK"
        case .wined3d: return "WineD3D"
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return "Auto"
        case .d3dmetal: return "D3DMetal"
        case .mullion: return "Mullion"
        case .dxmt: return "DXMT"
        case .dxvk: return "DXVK"
        case .wined3d: return "WineD3D"
        }
    }

    var subtitle: String {
        switch self {
        case .auto: return "Automatically selects the best installed layer (D3DMetal or Mullion for DX12, DXMT for Unity/DX11, with DXVK & WineD3D fallback)"
        case .d3dmetal: return "DirectX 11 & 12 → Apple Metal (Best performance, stability & DLSS Frame Gen for AAA DX12)"
        case .mullion: return "DirectX 10, 11 & 12 → Apple Metal (Free open-source DX12 out of the box; upgrade to Apple D3DMetal for best AAA performance)"
        case .dxmt: return "DirectX 10 & 11 → Apple Metal (Open source, low overhead for DX11 & Unity)"
        case .dxvk: return "DirectX 9–11 → Vulkan → Metal (Great compatibility for older DX9–11)"
        case .wined3d: return "Built-in OpenGL/Vulkan fallback (Legacy DirectX 7–9 titles)"
        }
    }

    var targetAPI: String {
        switch self {
        case .auto: return "Smart Metal Selection"
        case .d3dmetal: return "Apple Metal (DX11/12)"
        case .mullion: return "Open Metal (DX10/11/12)"
        case .dxmt: return "Apple Metal (DX10/11)"
        case .dxvk: return "Vulkan → Metal (DX9–11)"
        case .wined3d: return "OpenGL / Builtin"
        }
    }
}

/// Source catalog definition for downloadable open-source Wine engines
struct EngineCatalogItem: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let badge: String
    let repoOwner: String
    let repoName: String
    let releaseTag: String? // nil = latest release
    let assetPrefix: String
    let assetSuffix: String
    let requiresSikarugirFrameworks: Bool
    let recommended: Bool
}

extension EngineCatalogItem {
    static let catalog: [EngineCatalogItem] = [
        EngineCatalogItem(
            id: "wine-sikarugir-10",
            name: "Sikarugir Wine 10.0",
            subtitle: "Proven stable Wine 10 gaming build + macOS Frameworks — full Steam UI, Epic, D3DMetal 4, DXMT & MSync support",
            badge: "Wine 10",
            repoOwner: "Sikarugir-App",
            repoName: "Engines",
            releaseTag: "v1.0",
            assetPrefix: "WS12WineSikarugir10.0",
            assetSuffix: ".tar.xz",
            requiresSikarugirFrameworks: true,
            recommended: true
        ),
        EngineCatalogItem(
            id: "wine-cx-26",
            name: "WineCX 26.3 (CrossOver 26.3 + Wine 11.23)",
            subtitle: "Prebuilt Wine 11.23 with CrossOver 26.3 patches & D3DMetal forwarding (experimental)",
            badge: "CrossOver 26.3",
            repoOwner: "dappermint",
            repoName: "winecx-gptk",
            releaseTag: nil,
            assetPrefix: "Libraries",
            assetSuffix: ".tar.gz",
            requiresSikarugirFrameworks: false,
            recommended: false
        ),
        EngineCatalogItem(
            id: "wine-cx-24",
            name: "WineCX 24.0.7 (CrossOver Base)",
            subtitle: "CodeWeavers' CrossOver 24 (Wine 9) engine + macOS Frameworks — great for DX11/DX12 standalone games",
            badge: "CrossOver 24",
            repoOwner: "Sikarugir-App",
            repoName: "Engines",
            releaseTag: "v1.0",
            assetPrefix: "WS12WineCX24.0.7",
            assetSuffix: ".tar.xz",
            requiresSikarugirFrameworks: true,
            recommended: false
        ),
        EngineCatalogItem(
            id: "wine-staging-11-6",
            name: "Wine Staging 11.6 (macOS)",
            subtitle: "Self-contained Wine 11.6 Staging (pre-BCrypt regression) with MoltenVK 1.4 & GStreamer",
            badge: "Wine 11.6",
            repoOwner: "Gcenx",
            repoName: "macOS_Wine_builds",
            releaseTag: "11.6_1",
            assetPrefix: "wine-staging-",
            assetSuffix: "-macos-x64.tar.xz",
            requiresSikarugirFrameworks: false,
            recommended: false
        ),
        EngineCatalogItem(
            id: "wine-gptk-3",
            name: "GPTK 3.0 Wine (Apple Base)",
            subtitle: "Self-contained Apple Game Porting Toolkit Wine bundle built for D3DMetal",
            badge: "GPTK 3",
            repoOwner: "Gcenx",
            repoName: "game-porting-toolkit",
            releaseTag: nil,
            assetPrefix: "game-porting-toolkit-",
            assetSuffix: ".tar.xz",
            requiresSikarugirFrameworks: false,
            recommended: false
        )
    ]
}

/// An installed Wine engine managed or imported by Anvil
struct InstalledEngine: Identifiable, Codable, Hashable {
    let id: UUID
    var catalogID: String?
    var releaseTag: String? = nil
    var name: String
    var version: String
    var installPath: String     // Root folder in Engines/ or imported path
    var wineRootPath: String    // Folder containing bin/ and lib/
    var wineBinaryPath: String  // Path to wine64 or wine
    var wineserverPath: String  // Path to wineserver
    var installedAt: Date
    var isImported: Bool

    var wineRootURL: URL { URL(fileURLWithPath: wineRootPath) }
    var wineBinaryURL: URL { URL(fileURLWithPath: wineBinaryPath) }
    var wineserverURL: URL { URL(fileURLWithPath: wineserverPath) }
    var installURL: URL { URL(fileURLWithPath: installPath) }

    var existsOnDisk: Bool {
        FileManager.default.isExecutableFile(atPath: wineBinaryPath)
    }
}

/// Metadata tracking installed graphics translation layers
struct InstalledLayersMetadata: Codable {
    var mullionVersion: String?
    var mullionInstalledAt: Date?
    var dxmtVersion: String?
    var dxmtInstalledAt: Date?
    var dxvkVersion: String?
    var dxvkInstalledAt: Date?
    var d3dmetalVersion: String?
    var d3dmetalInstalledAt: Date?
    var d3dmetalSourceDMG: String?
}
