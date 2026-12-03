# Anvil

**Anvil** is a free, native macOS (Swift + SwiftUI) Windows gaming & app compatibility manager built on the same open-source Wine and DirectX-to-Metal translation stack used by CrossOver.

## Features

- **Self-Contained Engine Manager** — Download open-source Wine engines directly into `~/Library/Application Support/Anvil/Engines/`:
  - **WineCX 24 (CrossOver Base)** via `Sikarugir-App/Engines`
  - **Sikarugir Wine 11.0** (modern WoW64 + msync)
  - **GPTK 3.0 Wine** via `Gcenx/game-porting-toolkit`
  - **Wine Staging** via `Gcenx/macOS_Wine_builds`
  - Import any local Wine `.app` bundle or root folder
- **Full Graphics Translation Stack**:
  - **DXMT** (`3Shain/dxmt`) — DirectX 10/11 → Apple Metal
  - **DXVK + MoltenVK** (`Gcenx/DXVK-macOS`) — DirectX 9–11 → Vulkan → Metal
  - **D3DMetal (Apple Game Porting Toolkit)** — 1-click **Import GPTK DMG** flow (keeps Apple's proprietary binaries legally user-supplied)
  - **WineD3D** — Built-in fallback for legacy DirectX titles
- **CrossOver-Grade Performance Toggles**:
  - `MSync` / `ESync` synchronization
  - `ROSETTA_ADVERTISE_AVX=1` (AVX/AVX2 for modern AAA games)
  - Metal Performance HUD (`MTL_HUD_ENABLED=1`) & MetalFX upscaling
  - High-Resolution / Retina mode & Windows 10/11 version switching
- **One-Click Game Launchers**: Steam, Epic Games Launcher, Battle.net, EA App, Ubisoft Connect, and GOG Galaxy
- **Built-in Winetricks UI**: Curated gaming runtimes (`vcrun2022`, `d3dcompiler_47`, `faudio`, `mf`, `dotnet48`, etc.) + custom verbs
- **Per-Game Launch Profiles & Live Console**: Custom arguments, environment variables, per-game graphics backend overrides, and real-time Wine/Metal logs

## Quick Start

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open build/Anvil.app
```

### Recommended First-Run Setup Inside Anvil

1. Open **Engines & Layers** in the sidebar.
2. Click **Download** on **WineCX 24 (CrossOver Base)** (or **Sikarugir Wine 11.0**).
3. Click **Install Latest DXMT** (for DirectX 10/11 games) and **Install DXVK** (for DX9–11 fallback).
4. *(Optional for DirectX 12 AAA games)* Download Apple's free **Game Porting Toolkit** `.dmg` from Apple Developer and click **Import GPTK DMG…** to unlock **D3DMetal**.
5. Go to **Game Launchers** and click **Install in New Bottle** on **Steam** (or press `⌘N` to create a custom bottle).
