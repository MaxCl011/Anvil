import Foundation

struct LauncherRecipe: Identifiable, Hashable {
    let id: String
    let name: String
    let vendor: String
    let description: String
    let iconSymbol: String
    let accentHex: String
    let downloadURL: URL
    let installerFilename: String
    let isMSI: Bool
    let recommendedBackend: GraphicsBackend
    let recommendedWindowsVersion: WindowsVersion
    let recommendedBottleName: String
    let expectedExeSubpaths: [String]
    let defaultLaunchArgs: String
    let notes: String
}

extension LauncherRecipe {
    static let catalog: [LauncherRecipe] = [
        LauncherRecipe(
            id: "steam",
            name: "Steam",
            vendor: "Valve",
            description: "Full Windows Steam client with Steamworks, Workshop, and DirectX 11/12 gaming.",
            iconSymbol: "gamecontroller.fill",
            accentHex: "#1B83D6",
            downloadURL: URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!,
            installerFilename: "SteamSetup.exe",
            isMSI: false,
            recommendedBackend: .d3dmetal,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "Steam",
            expectedExeSubpaths: [
                "Program Files (x86)/Steam/steam.exe",
                "Program Files/Steam/steam.exe"
            ],
            defaultLaunchArgs: "",
            notes: "Runs natively with WineCX 24 + D3DMetal 4 or DXMT with MSync enabled."
        ),
        LauncherRecipe(
            id: "epic",
            name: "Epic Games Launcher",
            vendor: "Epic Games",
            description: "Install and run Epic Games Store library titles and Unreal Engine games.",
            iconSymbol: "sparkles.rectangle.stack.fill",
            accentHex: "#4E5460",
            downloadURL: URL(string: "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi")!,
            installerFilename: "EpicGamesLauncherInstaller.msi",
            isMSI: true,
            recommendedBackend: .dxmt,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "Epic Games",
            expectedExeSubpaths: [
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe"
            ],
            defaultLaunchArgs: "-opengl",
            notes: "Installed automatically via msiexec. DXMT or D3DMetal recommended for Unreal Engine 4/5."
        ),
        LauncherRecipe(
            id: "battlenet",
            name: "Battle.net",
            vendor: "Blizzard",
            description: "Play Overwatch 2, Diablo IV, World of Warcraft, and Hearthstone.",
            iconSymbol: "bolt.shield.fill",
            accentHex: "#009AE4",
            downloadURL: URL(string: "https://downloader.battle.net/download/getInstaller?os=win&installer=Battle.net-Setup.exe")!,
            installerFilename: "Battle.net-Setup.exe",
            isMSI: false,
            recommendedBackend: .d3dmetal,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "Battle.net",
            expectedExeSubpaths: [
                "Program Files (x86)/Battle.net/Battle.net Launcher.exe",
                "Program Files (x86)/Battle.net/Battle.net.exe"
            ],
            defaultLaunchArgs: "",
            notes: "AVX advertisement is enabled by default for Diablo IV and modern Blizzard titles."
        ),
        LauncherRecipe(
            id: "ea",
            name: "EA App",
            vendor: "Electronic Arts",
            description: "Run EA Play and Electronic Arts Windows titles.",
            iconSymbol: "play.square.stack.fill",
            accentHex: "#FF4747",
            downloadURL: URL(string: "https://origin-a.akamaihd.net/EA-Desktop-Client-Download/installer-releases/EAappInstaller.exe")!,
            installerFilename: "EAappInstaller.exe",
            isMSI: false,
            recommendedBackend: .d3dmetal,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "EA App",
            expectedExeSubpaths: [
                "Program Files/Electronic Arts/EA Desktop/EA Desktop/EADesktop.exe"
            ],
            defaultLaunchArgs: "",
            notes: "Note: Games requiring kernel-level EA Javelin Anti-Cheat cannot run under Wine."
        ),
        LauncherRecipe(
            id: "ubisoft",
            name: "Ubisoft Connect",
            vendor: "Ubisoft",
            description: "Access Assassin's Creed, Far Cry, Anno, and other Ubisoft PC games.",
            iconSymbol: "globe.americas.fill",
            accentHex: "#0070FF",
            downloadURL: URL(string: "https://static3.cdn.ubi.com/orbit/launcher_installer/UbisoftConnectInstaller.exe")!,
            installerFilename: "UbisoftConnectInstaller.exe",
            isMSI: false,
            recommendedBackend: .d3dmetal,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "Ubisoft Connect",
            expectedExeSubpaths: [
                "Program Files (x86)/Ubisoft/Ubisoft Game Launcher/UbisoftConnect.exe"
            ],
            defaultLaunchArgs: "",
            notes: "D3DMetal works best for recent DirectX 12 Ubisoft releases."
        ),
        LauncherRecipe(
            id: "gog",
            name: "GOG Galaxy",
            vendor: "GOG",
            description: "DRM-free PC gaming library with cloud saves and offline installers.",
            iconSymbol: "star.circle.fill",
            accentHex: "#86328A",
            downloadURL: URL(string: "https://webinstallers.gog-statics.com/download/GOG_Galaxy_2.0.exe")!,
            installerFilename: "GOG_Galaxy_2.0.exe",
            isMSI: false,
            recommendedBackend: .dxmt,
            recommendedWindowsVersion: .win10,
            recommendedBottleName: "GOG Galaxy",
            expectedExeSubpaths: [
                "Program Files (x86)/GOG Galaxy/GalaxyClient.exe"
            ],
            defaultLaunchArgs: "",
            notes: "Great choice for DRM-free titles — Cyberpunk 2077, Witcher 3, Baldur's Gate 3, and classics."
        )
    ]
}

struct WinetricksVerb: Identifiable, Hashable {
    let id: String
    let name: String
    let category: Category
    let description: String

    enum Category: String, CaseIterable, Identifiable {
        case runtimes = "Runtimes & C++"
        case directx = "DirectX & Audio"
        case fonts = "Fonts & Media"
        case dotnet = ".NET Framework"

        var id: String { rawValue }
    }

    static let curated: [WinetricksVerb] = [
        WinetricksVerb(id: "vcrun2022", name: "Visual C++ 2015–2022", category: .runtimes, description: "Required by almost all modern Windows games and launchers"),
        WinetricksVerb(id: "vcrun2013", name: "Visual C++ 2013", category: .runtimes, description: "Needed by many 2013–2018 games"),
        WinetricksVerb(id: "vcrun2010", name: "Visual C++ 2010", category: .runtimes, description: "Legacy C++ runtime for older Steam/GOG titles"),
        WinetricksVerb(id: "d3dcompiler_47", name: "D3DCompiler 47", category: .directx, description: "Direct3D shader compiler DLL used by Unity & Unreal games"),
        WinetricksVerb(id: "d3dcompiler_43", name: "D3DCompiler 43", category: .directx, description: "Legacy DX11 shader compiler"),
        WinetricksVerb(id: "d3dx9", name: "DirectX 9 Extensions", category: .directx, description: "d3dx9_*.dll pack for classic DirectX 9 games"),
        WinetricksVerb(id: "d3dx11_43", name: "DirectX 11 Extensions", category: .directx, description: "d3dx11_43 helper library"),
        WinetricksVerb(id: "xact", name: "XACT Audio", category: .directx, description: "Fixes missing audio/voice lines in older Microsoft/Xbox ports"),
        WinetricksVerb(id: "faudio", name: "FAudio", category: .directx, description: "Open-source XAudio2 reimplementation for crisp game audio"),
        WinetricksVerb(id: "physx", name: "NVIDIA PhysX", category: .directx, description: "CPU PhysX runtime for Batman Arkham, Borderlands, Metro, etc."),
        WinetricksVerb(id: "corefonts", name: "MS Core Fonts", category: .fonts, description: "Arial, Times New Roman, Verdana — fixes missing launcher text"),
        WinetricksVerb(id: "allfonts", name: "All Common Fonts", category: .fonts, description: "Comprehensive Windows font pack for Japanese/CJK and UI text"),
        WinetricksVerb(id: "mf", name: "Media Foundation", category: .fonts, description: "Fixes black-screen cutscenes in Resident Evil, Yakuza, and AAA titles"),
        WinetricksVerb(id: "dotnet48", name: ".NET Framework 4.8", category: .dotnet, description: "Required by mod managers, launchers, and C# games"),
        WinetricksVerb(id: "dotnetdesktop6", name: ".NET 6 Desktop Runtime", category: .dotnet, description: "Modern .NET desktop apps and modding tools"),
        WinetricksVerb(id: "dotnetdesktop8", name: ".NET 8 Desktop Runtime", category: .dotnet, description: "Latest .NET 8 desktop apps and game utilities")
    ]
}
