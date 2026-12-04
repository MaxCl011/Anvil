import Foundation

/// Curated per-game compatibility profile (CrossOver CrossTie-style recommendations & launch tweaks).
struct GameCompatProfile: Identifiable, Hashable {
    let id: String
    let title: String
    let exePatterns: [String]          // Case-insensitive executable names or folder substrings
    let recommendedBackend: GraphicsBackend
    let recommendedSync: SyncMode
    let recommendMetalFX: Bool
    let recommendMetal4: Bool
    let recommendAVX: Bool
    let defaultArgs: String
    let extraEnv: [String: String]
    let recommendedVerbs: [String]
    let notes: String
}

enum GameProfileDatabase {
    static let profiles: [GameCompatProfile] = [
        GameCompatProfile(
            id: "schedule-1",
            title: "Schedule I",
            exePatterns: ["schedule i.exe", "schedule 1.exe", "schedulei.exe"],
            recommendedBackend: .dxmt,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "Unity DX11 — runs smoothly on DXMT with MSync enabled."
        ),
        GameCompatProfile(
            id: "descenders",
            title: "Descenders",
            exePatterns: ["descenders.exe"],
            recommendedBackend: .dxmt,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "Unity DX11 — DXMT gives low frame-time variance. Install vcrun2022 if custom DLLs fail."
        ),
        GameCompatProfile(
            id: "cyberpunk-2077",
            title: "Cyberpunk 2077",
            exePatterns: ["cyberpunk2077.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "--launcher-skip",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "DX12 — Enable DLSS → MetalFX + Metal 4 for upscaling and Frame Generation."
        ),
        GameCompatProfile(
            id: "elden-ring",
            title: "Elden Ring",
            exePatterns: ["eldenring.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "DX12 — Requires offline launch (EAC disabled) for Wine/macOS. Use D3DMetal + MSync."
        ),
        GameCompatProfile(
            id: "rdr2",
            title: "Red Dead Redemption 2",
            exePatterns: ["rdr2.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "-ignorepipelinecache",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "DX12 — Switch in-game Graphics API to DirectX 12 and enable DLSS → MetalFX."
        ),
        GameCompatProfile(
            id: "witcher-3",
            title: "The Witcher 3",
            exePatterns: ["witcher3.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "--launcher-skip",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "DX12 Next-Gen uses D3DMetal + DLSS → MetalFX; DX11 mode also runs great on DXMT."
        ),
        GameCompatProfile(
            id: "gta-v",
            title: "Grand Theft Auto V",
            exePatterns: ["gta5.exe", "gta5_enhanced.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "Story mode works smoothly with D3DMetal or DXMT (BattlEye blocks GTA Online under Wine)."
        ),
        GameCompatProfile(
            id: "hogwarts-legacy",
            title: "Hogwarts Legacy",
            exePatterns: ["hogwartslegacy.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "UE4 DX12 — D3DMetal + DLSS → MetalFX recommended."
        ),
        GameCompatProfile(
            id: "black-myth-wukong",
            title: "Black Myth: Wukong",
            exePatterns: ["b1-win64-shipping.exe", "b1_benchmark.exe", "b1.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "-saferender",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "UE5 DX12 — Launches with -saferender and disables crashing FSR 3 Optical Flow Frame Generation on D3DMetal / Mullion."
        ),
        GameCompatProfile(
            id: "god-of-war",
            title: "God of War / Ragnarök",
            exePatterns: ["gow.exe", "gowr.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "D3DMetal + DLSS → MetalFX + AVX required."
        ),
        GameCompatProfile(
            id: "spider-man",
            title: "Marvel's Spider-Man",
            exePatterns: ["spider-man.exe", "milesmorales.exe", "spider-man2.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "DX12 — Supports DLSS → MetalFX Upscaling and Frame Generation."
        ),
        GameCompatProfile(
            id: "palworld",
            title: "Palworld",
            exePatterns: ["palworld-win64-shipping.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: true,
            recommendMetal4: true,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "UE5 — D3DMetal + DLSS → MetalFX + MSync."
        ),
        GameCompatProfile(
            id: "unity-coop",
            title: "Unity Co-op (Lethal Company / R.E.P.O. / Phasmophobia / Valheim)",
            exePatterns: ["lethal company.exe", "repo.exe", "content warning.exe", "phasmophobia.exe", "valheim.exe"],
            recommendedBackend: .dxmt,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: ["vcrun2022"],
            notes: "Unity DX11 — DXMT delivers top FPS with automatic BepInEx / mod proxy DLL support."
        ),
        GameCompatProfile(
            id: "steam-client",
            title: "Steam Client",
            exePatterns: ["steam.exe"],
            recommendedBackend: .d3dmetal,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "-no-cef-sandbox",
            extraEnv: [:],
            recommendedVerbs: [],
            notes: "Isolates Steam's Chromium CEF UI on DXVK while games launched from Steam run natively on D3DMetal or Mullion (full DX11/DX12 → Metal)."
        ),
        GameCompatProfile(
            id: "epic-games-launcher",
            title: "Epic Games Launcher",
            exePatterns: ["epicgameslauncher.exe"],
            recommendedBackend: .dxmt,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "-opengl",
            extraEnv: [:],
            recommendedVerbs: [],
            notes: "Uses -opengl on DXMT to prevent UE4/CEF null-pointer GPU crashes on launch."
        ),
        GameCompatProfile(
            id: "ubisoft-connect",
            title: "Ubisoft Connect",
            exePatterns: [
                "ubisoftconnect.exe",
                "upc.exe",
                "ubisoftgamelauncher.exe",
                "ubisoftgamelauncher64.exe",
                "ubisoftconnectservicesinstaller.exe"
            ],
            recommendedBackend: .dxvk,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: [],
            notes: "Uses 32-bit + 64-bit DXVK so Ubisoft Connect's 32-bit CEF window renders cleanly instead of drawing a blank dark grey box."
        ),
        GameCompatProfile(
            id: "trackmania",
            title: "Trackmania",
            exePatterns: ["trackmania.exe"],
            recommendedBackend: .dxvk,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: [],
            notes: "DirectX 11 + Ubisoft Connect — DXVK renders both Ubisoft Connect's 32-bit CEF login window and Trackmania cleanly."
        ),
        GameCompatProfile(
            id: "cef-store-launchers",
            title: "EA App / Battle.net / GOG Galaxy",
            exePatterns: [
                "eadesktop.exe",
                "battle.net.exe",
                "battle.net launcher.exe",
                "galaxyclient.exe"
            ],
            recommendedBackend: .dxvk,
            recommendedSync: .msync,
            recommendMetalFX: false,
            recommendMetal4: false,
            recommendAVX: true,
            defaultArgs: "",
            extraEnv: [:],
            recommendedVerbs: [],
            notes: "Uses DXVK (32-bit + 64-bit) for reliable Chromium/CEF GPU compositing on macOS."
        )
    ]

    static func match(forExecutablePath exePath: String) -> GameCompatProfile? {
        let lowerFile = URL(fileURLWithPath: exePath).lastPathComponent.lowercased()
        let lowerPath = exePath.lowercased()
        for profile in profiles {
            if profile.exePatterns.contains(where: { lowerFile == $0 || lowerPath.contains("/\($0)") }) {
                return profile
            }
        }
        return nil
    }
}
