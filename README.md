<p align="center">
  <img src="docs/images/banner.svg" alt="Anvil — Native macOS Windows gaming manager built on Wine and Apple Metal">
</p>

<h1 align="center">Anvil</h1>

<p align="center">
  A free, native macOS alternative to CrossOver for running Windows games and apps on Apple Silicon.<br>
  Built in Swift &amp; SwiftUI on top of open-source Wine, Mullion, DXMT, DXVK, and Apple's D3DMetal.
</p>

<p align="center">
  <a href="https://github.com/MaxCl011/Anvil/releases/latest">
    <img alt="Latest Release" src="https://img.shields.io/github/v/release/MaxCl011/Anvil?label=release&color=E6691F&style=flat">
  </a>
  <img alt="Apple Silicon M1+" src="https://img.shields.io/badge/Apple%20Silicon-M1%2B-282B33?style=flat">
  <img alt="macOS 14 or newer" src="https://img.shields.io/badge/macOS-14%2B-0071E3?style=flat">
  <img alt="SwiftUI Native" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=flat">
  <img alt="DirectX 9 to 12 via Metal" src="https://img.shields.io/badge/DirectX%209--12-Apple%20Metal-2EA44F?style=flat">
  <a href="LICENSE">
    <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-lightgrey?style=flat">
  </a>
</p>

<p align="center">
  <a href="https://github.com/MaxCl011/Anvil/releases/latest">Download DMG</a>
  &nbsp;&middot;&nbsp;
  <a href="#what-anvil-does">Features</a>
  &nbsp;&middot;&nbsp;
  <a href="#graphics-translation-stack">Graphics Layers</a>
  &nbsp;&middot;&nbsp;
  <a href="#migrating-from-crossover">Migrate from CrossOver</a>
  &nbsp;&middot;&nbsp;
  <a href="#building-from-source">Build from Source</a>
</p>

<p align="center">
  <img src="Resources/LauncherIcons/steam.png" width="32" height="32" alt="Steam">&nbsp;&nbsp;
  <img src="Resources/LauncherIcons/epic.png" width="32" height="32" alt="Epic Games">&nbsp;&nbsp;
  <img src="Resources/LauncherIcons/battlenet.png" width="32" height="32" alt="Battle.net">&nbsp;&nbsp;
  <img src="Resources/LauncherIcons/ea.png" width="32" height="32" alt="EA App">&nbsp;&nbsp;
  <img src="Resources/LauncherIcons/ubisoft.png" width="32" height="32" alt="Ubisoft Connect">&nbsp;&nbsp;
  <img src="Resources/LauncherIcons/gog.png" width="32" height="32" alt="GOG Galaxy">
</p>

> [!NOTE]
> **DirectX 10, 11 &amp; 12 work out of the box** via open-source **Mullion**, **DXMT**, and **DXVK** — no Apple sign-in required. **Apple D3DMetal** is a free, optional user-supplied upgrade for the best AAA DirectX 12 performance and DLSS Frame Generation. Anvil does not redistribute Apple's proprietary Game Porting Toolkit binaries; open the in-app **Upgrade to D3DMetal** guide (during setup or in **Engines &amp; Layers**) to download from Apple — Anvil watches `~/Downloads` (or accepts drag-and-drop) and installs D3DMetal automatically.

> [!IMPORTANT]
> **Kernel-level anti-cheat games** (such as Valorant, Fortnite, Call of Duty: Warzone, or titles using EA Javelin / Vanguard / BattlEye kernel drivers) cannot run under Wine on macOS. Single-player, co-op, and user-mode multiplayer titles work great.

---

## What Anvil does

Anvil automates the entire Wine + Metal gaming stack into a clean, native macOS app with zero terminal commands required.

| Capability | What it does |
| --- | --- |
| **Guided first-run setup** | Automatically downloads and verifies **Sikarugir Wine 10.0** (with optional **WineCX 26.3**, **WineCX 24.0.7**, **Wine Staging 11.6**, and **GPTK 3.0** in the engine catalog), **Mullion**, **DXMT**, **DXVK**, and **Winetricks**, offers a guided **Apple D3DMetal** upgrade, and drops you straight into one-click game launchers. |
| **Per-bottle graphics isolation** | Builds lightweight APFS hard-linked `.anvil-engine-<backend>` shims per bottle so one bottle can run **D3DMetal** or **Mullion** while another runs **DXMT** simultaneously — without mutating shared Wine engines — and cleanly resets `wineserver` whenever you switch graphics backends or sync modes. |
| **Launcher &amp; game compatibility** | Isolates **Steam**'s Chromium UI (`steamwebhelper.exe`) onto per-process DXVK so Steam renders cleanly while games run natively on D3DMetal, Mullion, or DXMT. Automatically routes Steam-DRM titles through `steam.exe -applaunch`, starts and waits for Steam login for `OnlineFix64.dll` games, configures 32/64-bit DXVK for **Ubisoft Connect** &amp; Trackmania, passes `-opengl` for **Epic Games Launcher** on DXMT, and applies game-specific safeguards (including `-saferender` and FSR 3 Optical Flow crash protection for **Black Myth: Wukong**). |
| **Automatic game discovery** | Scans bottles in the background for installed **Steam** (`.acf`), **Epic Games** (`.item`), **GOG** (`goggame-*.info`), **EA App**, **Ubisoft Connect**, **Battle.net**, and `.lnk` titles and auto-pins them to your library while remembering any games you choose to unpin. |
| **Normal &amp; Advanced modes** | **Normal mode** puts everyday toggles (Graphics Layer, MSync, DLSS, Metal 4, DXR, FPS Overlay, High-DPI, FPS Limit) and the guided D3DMetal upgrade sheet in a CrossOver-style right sidebar. **Advanced mode** exposes the full translation pipeline, `winecfg`, `regedit`, environment variables, diagnostics, and live logs. |
| **Fast warm launches** | Silently pre-warms bottles and primes page caches, keeps a persistent `wineserver` hot in RAM, preserves active Steam sessions on **Auto** instead of restarting Steam mid-session, caches Mullion/DXMT/DXVK shaders per bottle, and tracks live game state (`Play` &rarr; `Launching…` &rarr; `Quit`). |
| **Zero-copy CrossOver migration** | Physically moves existing CrossOver bottles into Anvil using APFS instant moves (0 extra disk space), links `drive_c/users/crossover` so all game saves carry over, links `Wow6432Node\Valve` for 64-bit SteamAPI compatibility, and imports `cxbottle.conf` settings and `.lnk` shortcuts. |
| **Native macOS polish** | Extracts embedded Windows `.exe` icons (up to 256&times;256), automatically wraps opaque square game icons into native **macOS squircles in the Dock** via `libAnvilDockIcon.dylib` (while preserving transparent icons), restores windows cleanly on Dock click, and includes a built-in updater for Anvil, Wine engines, and graphics layers. |

---

## Graphics translation stack

Each bottle defaults to **Auto**, which picks the best installed translation layer per game using engine compatibility, curated game profiles, and executable directory inspection — or you can switch layers in one click.

| Layer | DirectX API | Best for | Source |
| --- | --- | --- | --- |
| **Auto** | Smart Metal selection | Everyday play — picks D3DMetal or Mullion for DX12/AAA, DXMT for Unity/DX11, DXVK/WineD3D fallback, and preserves active Steam sessions | Built-in |
| **D3DMetal** | DirectX 11 &amp; 12 &rarr; Metal | Best AAA DX12 performance &amp; stability, **DLSS &rarr; MetalFX** upscaling &amp; Frame Gen, Metal 4, DXR | Apple Game Porting Toolkit (optional user DMG) |
| **Mullion** | DirectX 10, 11 &amp; 12 &rarr; Metal | Free open-source DX12 out of the box with Metal 4, DXR, DLSS &rarr; MetalFX, and persistent shader cache | [`dttdrv/mullion`](https://github.com/dttdrv/mullion) |
| **DXMT** | DirectX 10 &amp; 11 &rarr; Metal | Fast, low-overhead Metal translation for DX11 &amp; Unity titles with persistent shader cache | [`3Shain/dxmt`](https://github.com/3Shain/dxmt) |
| **DXVK + MoltenVK** | DirectX 9–11 &rarr; Vulkan &rarr; Metal | Older DirectX 9–11 games (plus isolated 32/64-bit Steam &amp; Ubisoft CEF UI) with async shader cache | [`Gcenx/DXVK-macOS`](https://github.com/Gcenx/DXVK-macOS) |
| **WineD3D** | Legacy OpenGL / Built-in | Older DirectX 7–9 applications | Bundled in Wine |

### Bottle sidebar settings

| Toggle | Under the hood | What it does |
| --- | --- | --- |
| **Graphics Layer** | Per-bottle shim + `WINEDLLOVERRIDES` | Switches between `Auto`, `D3DMetal`, `Mullion`, `DXMT`, `DXVK`, and `WineD3D`. |
| **MSync** | `WINEMSYNC=1` | Uses Mach semaphores for Windows thread sync (higher FPS, lower CPU overhead). |
| **DLSS** | `D3DM_ENABLE_METALFX=1` / `MULLION_ENABLE_NVEXT=1` / `DXMT_ENABLE_NVEXT=1` | Exposes native DLSS &amp; Frame Generation via MetalFX + NGX staging in supported games. Non-DLSS games stay at default. |
| **Metal 4** | `D3DM_MTL4=1` / `MULLION_D3D12_METAL4=1` | Enables Apple's Metal 4 pipeline optimizations in D3DMetal and Mullion. |
| **Ray Tracing (DXR)** | `D3DM_SUPPORT_DXR=1` / `MULLION_D3D12_RAYTRACING=1` | Enables hardware DirectX Raytracing on Apple M3, M4, and M5 GPUs. |
| **FPS Overlay** | `MTL_HUD_ENABLED=1` / `DXVK_HUD` | Shows Apple's Metal Performance HUD (FPS, frame time, GPU/RAM stats). |
| **High-DPI** | `RetinaMode=y` | Renders Windows apps at native Mac Retina resolution. |
| **FPS Limit** | `D3DM_MAX_FPS` / `MULLION_CONFIG` / `DXMT_CONFIG` / `DXVK_FRAME_RATE` | Caps frame rate across D3DMetal, Mullion, DXMT, and DXVK for steadier pacing and lower thermals. |

---

## Migrating from CrossOver

Already have games installed in CrossOver? Open **Setup** or **Anvil &rarr; Settings &rarr; Migrate from CrossOver…**:

1. Anvil scans `~/Library/Application Support/CrossOver/Bottles/` and lists every bottle with its detected settings and shortcuts.
2. Selected bottles are **physically moved** into `~/Library/Application Support/Anvil/Bottles/` on APFS — taking **0 extra storage** and keeping every installed game intact.
3. Because CrossOver stores Windows saves under `drive_c/users/crossover/` while standard Wine uses your macOS username, Anvil automatically symlinks `drive_c/users/<you>` &rarr; `crossover` so every save file carries over.
4. Bottle settings from `cxbottle.conf` / `user.reg`, desktop/Start Menu `.lnk` shortcuts, and Steam's `Wow6432Node\Valve` registry link (for 64-bit `steam_api64.dll` games) are imported and repaired automatically.

---

## Installing Anvil

### From GitHub Releases (Recommended)

1. Download the latest **`Anvil-<version>.dmg`** from [GitHub Releases](https://github.com/MaxCl011/Anvil/releases/latest).
2. Open the `.dmg` and drag **Anvil** into **Applications**.
3. On first launch, since release builds are ad-hoc signed, if macOS shows a quarantine warning run:
   ```bash
   xattr -cr /Applications/Anvil.app
   ```
   *(Or approve it once in **System Settings &rarr; Privacy &amp; Security &rarr; Open Anyway**.)*
4. Future releases update automatically in-place from inside Anvil (**Updates &rarr; Update &amp; Relaunch**) without triggering Gatekeeper again.

### Requirements

- **Apple Silicon Mac** (M1, M2, M3, M4, or M5)
- **macOS 14 Sonoma** or newer (macOS 15+ / 26+ recommended for Metal 4 &amp; D3DMetal 4)
- **Rosetta 2** (Anvil checks automatically and offers one-click install if missing)

---

## Building from source

Requires Xcode Command Line Tools (`swift` and `clang`) on macOS 14+.

```bash
git clone https://github.com/MaxCl011/Anvil.git
cd Anvil

# Build Anvil.app (uses the version in VERSION)
./scripts/build-app.sh
open build/Anvil.app

# Build and package a styled drag-to-Applications DMG with a specific version
./scripts/build-dmg.sh 1.0.9

# Build, tag, push, and publish a GitHub Release automatically (interactive or CLI)
./scripts/release.sh
./scripts/release.sh v1.0.9 --install
```

Passing a version to `./scripts/build-dmg.sh 1.0.9` updates `VERSION`, stamps `Info.plist`, packages `build/Anvil-1.0.9.dmg`, and prints the SHA-256 and exact GitHub Release tag (`v1.0.9`). Running `./scripts/release.sh` automates the full release flow — updating `VERSION`, building the app and DMG, committing/tagging/pushing the exact version tag you enter, and publishing the GitHub Release with the DMG attached (supports `gh` CLI, `GITHUB_TOKEN`, or your macOS Keychain git credentials; optional `--notes`, `--draft`, `--prerelease`, `--install`, and `--no-commit`).

---

## Where things are

| Path | What it holds |
| --- | --- |
| `Sources/Anvil/Models/` | Bottle, engine, graphics layer, launcher, and console data models |
| `Sources/Anvil/Services/` | `BottleManager`, `GraphicsLayerManager`, `EngineManager`, `InstalledGameDiscovery`, `CrossOverMigrator`, `AppSelfUpdater`, `PEIconExtractor`, `GameProfileDatabase`, `UpdateManager`, `ShellRunner` |
| `Sources/Anvil/Views/` | Native SwiftUI views — Normal Mode inspector, Advanced Mode tabs, guided setup wizard, D3DMetal upgrade guide (`D3DMetalUpgradeGuideSheet`), update sheet, launch splash animation |
| `Sources/AnvilDockIcon/` | Universal (`x86_64` + `arm64`) `libAnvilDockIcon.dylib` that renders opaque square Windows icons as native macOS squircles in the Dock |
| `Resources/LauncherIcons/` | Bundled 128&times;128 PNG icons for Steam, Epic Games, Battle.net, EA App, Ubisoft Connect, and GOG Galaxy |
| `scripts/build-app.sh` | Compiles Swift release binary, universal Dock icon dylib, programmatic `AppIcon.icns`, and signs `build/Anvil.app` |
| `scripts/build-dmg.sh` | Generates the forged-slate DMG background and packages a compressed `UDZO` installer image |
| `scripts/release.sh` | End-to-end release publisher — prompts for a version tag, builds the app &amp; DMG, tags/pushes, and publishes the GitHub Release with the DMG attached |
| `scripts/build-crossover-wine.sh` | Optional local compiler for CodeWeavers' public LGPL CrossOver Wine source tarballs |
| `VERSION` | Single source of truth for the app bundle and DMG version |

All runtime data (engines, graphics layers, bottles, shader caches, extracted icons, and settings) is stored in `~/Library/Application Support/Anvil/`.

---

## Acknowledgements &amp; legal

Anvil stands on the shoulders of the open-source macOS Wine ecosystem:

- **[WineHQ](https://www.winehq.org/)** &amp; **[CodeWeavers](https://www.codeweavers.com/crossover/source)** for Wine and published LGPL CrossOver Wine sources
- **[`dappermint/winecx-gptk`](https://github.com/dappermint/winecx-gptk)**, **[`Sikarugir-App/Engines`](https://github.com/Sikarugir-App/Engines)**, and **[`Gcenx`](https://github.com/Gcenx)** for prebuilt macOS Wine engines and DXVK-macOS
- **[`dttdrv/mullion`](https://github.com/dttdrv/mullion)** for open-source Metal-native Direct3D 10/11/12 translation
- **[`3Shain/dxmt`](https://github.com/3Shain/dxmt)** for Metal-native Direct3D 10/11 translation
- **Apple** for Metal, Rosetta 2, and the Game Porting Toolkit

Anvil is not affiliated with or endorsed by CodeWeavers, Valve, Epic Games, Blizzard, Electronic Arts, Ubisoft, GOG, Microsoft, or Apple. All product names, trademarks, and brand icons are the property of their respective owners and are used solely to identify official third-party installers. No proprietary game files, Windows binaries, or Apple D3DMetal files are distributed in this repository.

Anvil is open-source software licensed under the [MIT License](LICENSE) and provided **"as is"** without warranty of any kind. Users are responsible for complying with the license terms of any third-party software they download or run (including Apple's Game Porting Toolkit license and game publisher EULAs).
