import Foundation
import SwiftUI
import AppKit
import CoreGraphics

enum ProgramRunState: Equatable {
    case idle
    case launching(pid: Int32?)
    case running(pid: Int32?)

    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    var isLaunching: Bool {
        if case .launching = self { return true }
        return false
    }

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var pid: Int32? {
        switch self {
        case .idle: return nil
        case .launching(let pid), .running(let pid): return pid
        }
    }
}

enum SidebarSelection: Hashable {
    case bottle(UUID)
    case enginesAndLayers
    case launchers
    case console
}

struct SetupStepState: Identifiable {
    enum Status {
        case pending
        case running(Double?)
        case done
        case needsAction
        case failed
    }

    let id: String
    var title: String
    var detail: String
    var status: Status
}

@MainActor
final class AppState: ObservableObject {
    @Published var engines: [InstalledEngine] = []
    @Published var layers: InstalledLayersMetadata = InstalledLayersMetadata()
    @Published var bottles: [Bottle] = []
    @Published var settings: AppSettings = AppSettings()

    @Published var selection: SidebarSelection? = .enginesAndLayers
    @Published var consoleEntries: [ConsoleEntry] = []
    @Published var activeTasks: [BackgroundTaskStatus] = []
    @Published var alertError: String?
    @Published var showCreateBottleSheet = false
    @Published var showSetupWizard = false
    @Published var showUpdateSheet = false
    @Published var showCrossOverMigrationSheet = false
    @Published var showD3DMetalUpgradeGuide = false
    @Published var d3dmetalGuideTargetBottleID: UUID? = nil
    @Published var crossOverCandidates: [CrossOverBottleCandidate] = []
    @Published var isMigratingCrossOver = false
    @Published var availableUpdates: [ComponentUpdateItem] = []
    @Published var isCheckingUpdates = false
    @Published var isInstallingUpdates = false
    @Published var appUpdate: AppReleaseUpdate? = nil
    @Published var isDismissedAppUpdateBanner = false
    @Published var isDismissedComponentUpdateBanner = false
    @Published var isUpdatingApp = false
    @Published var appUpdateProgress: Double? = nil
    @Published var appUpdateStatus: String = ""
    @Published var setupSteps: [SetupStepState] = []
    @Published var isRunningAutoSetup = false
    @Published var detectedGPTKDMG: URL?
    @Published var isWatchingDownloadsForGPTK = false
    @Published var isRosettaInstalled: Bool = true
    @Published var hasRunningApps: Bool = false
    @Published var quitRequested: Bool = false
    @Published var launchingGameTitle: String? = nil
    @Published var launchingGameDetail: String? = nil
    @Published var launchOverlayID: UUID = UUID()
    @Published var hasPlayedStartupSplash: Bool = false
    @Published var programStates: [UUID: ProgramRunState] = [:]
    @Published var firstBootLaunchingIDs: Set<UUID> = []
    @Published var crossOverPreflight: CrossOverSourcePreflight?
    private var launchWatchers: [UUID: Task<Void, Never>] = [:]
    private var programExecutables: [UUID: String] = [:]
    private var monitorTickCount: Int = 0
    private var autoScanInFlight: Set<UUID> = []
    /// Keys of installs currently running (engine catalog IDs, "dxmt", "dxvk", "d3dmetal", "crossover-source", launcher IDs)
    @Published var inFlight: Set<String> = []
    private var processMonitorTimer: Timer?

    func isBusy(_ key: String) -> Bool { inFlight.contains(key) }

    init() {
        AnvilPaths.ensureDirectoriesExist()
        isRosettaInstalled = ShellRunner.isRosettaInstalled()
        loadAll()

        if let firstBottle = bottles.first {
            selection = .bottle(firstBottle.id)
        } else {
            selection = .enginesAndLayers
        }

        appendLog(source: "Anvil", level: .info, message: "Anvil ready. Storage: \(AnvilPaths.appSupportRoot.path)")
        if !isRosettaInstalled {
            appendLog(source: "System", level: .warning, message: "Rosetta 2 is not installed. Run `softwareupdate --install-rosetta` to execute x86_64 Windows apps.")
        }
        startProcessMonitor()
        refreshDetectedGPTKDMG()
        refreshCrossOverCandidates()
        buildInitialSetupChecklist()

        // Pre-warm the initially selected bottle in the background for faster first launch
        if let selected = selectedBottle {
            prewarmBottle(selected)
        }

        // First-launch auto-bootstrap: if core Wine / DXMT / DXVK are missing, show Setup Wizard and auto-install everything including Mullion!
        let needsCoreSetup = engines.isEmpty
            || !GraphicsLayerManager.shared.isDXMTInstalled
            || !GraphicsLayerManager.shared.isDXVKInstalled
        if needsCoreSetup {
            showSetupWizard = true
            runFirstLaunchAutoSetup()
            // Still check for a newer Anvil app release on startup
            checkForUpdatesOnStartup(includeComponents: false)
        } else {
            // Existing users upgrading to 1.0.6+: auto-download Mullion silently so DX12 works out of the box,
            // and upgrade DXVK if native x64/dxgi.dll (needed for Steam CEF isolation under Metal backends) is missing.
            if !GraphicsLayerManager.shared.isMullionInstalled {
                installMullion()
            }
            if !GraphicsLayerManager.shared.hasDXVKFullDXGI {
                installDXVK()
            }
            // Check for Anvil app, Mullion, DXMT, DXVK, Wine engine, and Winetricks updates on every startup
            checkForUpdatesOnStartup(includeComponents: true)
        }
    }

    private func startProcessMonitor() {
        processMonitorTimer?.invalidate()
        processMonitorTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshRunningAppsStatus()
            }
        }
        Task { await refreshRunningAppsStatus() }
    }

    func prewarmBottle(_ bottle: Bottle) {
        guard let engine = engine(for: bottle) else { return }
        BottleManager.shared.prewarmBottle(bottle, engine: engine, settings: settings)
    }

    func programState(for programID: UUID) -> ProgramRunState {
        programStates[programID] ?? .idle
    }

    func refreshRunningAppsStatus() async {
        let trackedExes = programExecutables
        let currentStates = programStates

        let (running, stillAliveIDs) = await Task.detached(priority: .utility) { () -> (Bool, Set<UUID>) in
            let shellActive = ShellRunner.shared.hasActiveProcesses

            // Check for active Wine game/app processes (exclude idle pre-warmed wineserver)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            p.arguments = ["-if", "wine-preloader|wine64-preloader|\\.exe"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            var anyWineApp = shellActive
            if !anyWineApp {
                do {
                    try p.run()
                    p.waitUntilExit()
                    anyWineApp = (p.terminationStatus == 0)
                } catch {}
            }

            // Verify tracked running programs are still alive
            var alive = Set<UUID>()
            for (progID, state) in currentStates where state.isRunning {
                if let pid = state.pid, pid > 0, kill(pid, 0) == 0 {
                    alive.insert(progID)
                    continue
                }
                if let exePath = trackedExes[progID], Self.isExecutableRunning(exePath) {
                    alive.insert(progID)
                }
            }
            return (anyWineApp || !alive.isEmpty, alive)
        }.value

        hasRunningApps = running
        if !running && quitRequested {
            quitRequested = false
        }

        // Reset any previously-running program that has since exited
        for (progID, state) in programStates where state.isRunning && !stillAliveIDs.contains(progID) {
            programStates[progID] = .idle
            programExecutables.removeValue(forKey: progID)
        }

        // Periodically (~every 7.5s) auto-pin newly installed games while a launcher/installer is running
        monitorTickCount += 1
        if running && monitorTickCount % 5 == 0 {
            for bottle in bottles {
                scanAndAutoPinInstalledGames(in: bottle.id)
            }
        }
    }

    /// Scans Steam/Epic/GOG/EA/Ubisoft/Battle.net manifests and Desktop/Start Menu shortcuts in a bottle
    /// and automatically pins any newly installed games/apps (respecting previously unpinned paths).
    func scanAndAutoPinInstalledGames(in bottleID: UUID) {
        guard !autoScanInFlight.contains(bottleID),
              let bottle = bottle(for: bottleID) else { return }
        autoScanInFlight.insert(bottleID)

        Task {
            defer { autoScanInFlight.remove(bottleID) }
            let newlyFound = await Task.detached(priority: .utility) {
                InstalledGameDiscovery.shared.discoverNewPrograms(in: bottle)
            }.value

            guard !newlyFound.isEmpty,
                  let idx = bottles.firstIndex(where: { $0.id == bottleID }) else { return }

            var existing = Set(bottles[idx].pinnedPrograms.map { URL(fileURLWithPath: $0.executablePath).standardizedFileURL.path.lowercased() })
            let ignored = Set(bottles[idx].ignoredAutoPinPaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path.lowercased() })
            var addedNames: [String] = []

            for prog in newlyFound {
                let key = URL(fileURLWithPath: prog.executablePath).standardizedFileURL.path.lowercased()
                guard !existing.contains(key), !ignored.contains(key) else { continue }
                existing.insert(key)
                bottles[idx].pinnedPrograms.append(prog)
                addedNames.append(prog.name)
            }

            if !addedNames.isEmpty {
                saveBottles()
                let label = addedNames.joined(separator: ", ")
                appendLog(source: bottles[idx].name, level: .success, message: "Auto-pinned newly installed app\(addedNames.count == 1 ? "" : "s"): \(label)")
            }
        }
    }

    nonisolated private static func isExecutableRunning(_ exePath: String) -> Bool {
        let exeName = URL(fileURLWithPath: exePath).lastPathComponent
        guard !exeName.isEmpty else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-if", exeName]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    nonisolated private static func hasVisibleGameWindow(matchingPID targetPID: Int32?, exeName: String) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let lowerExe = exeName.lowercased().replacingOccurrences(of: ".exe", with: "")
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for win in list {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? Int32, ownerPID != ownPID else { continue }
            guard let layer = win[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let bounds = win[kCGWindowBounds as String] as? [String: Any],
                  let w = bounds["Width"] as? Double,
                  let h = bounds["Height"] as? Double,
                  w >= 160, h >= 120 else { continue }

            let ownerName = (win[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            let windowTitle = (win[kCGWindowName as String] as? String ?? "").lowercased()

            if let targetPID, ownerPID == targetPID {
                return true
            }
            if ownerName.contains("wine") || ownerName.contains(lowerExe) || (!lowerExe.isEmpty && windowTitle.contains(lowerExe)) {
                return true
            }
        }
        return false
    }

    func loadAll() {
        engines = EngineManager.shared.loadEngines()
        layers = GraphicsLayerManager.shared.loadMetadata()
        bottles = BottleManager.shared.loadBottles()
        if let data = try? Data(contentsOf: AnvilPaths.settingsFile),
           let loaded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = loaded
        }

        // Auto-select first installed engine as default if none set
        if settings.defaultEngineID == nil || !engines.contains(where: { $0.id == settings.defaultEngineID }) {
            settings.defaultEngineID = engines.first?.id
        }
    }

    func saveSettings() {
        AnvilPaths.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: AnvilPaths.settingsFile, options: .atomic)
        }
    }

    func setInterfaceMode(_ mode: InterfaceMode) {
        guard settings.interfaceMode != mode else { return }
        settings.interfaceMode = mode
        saveSettings()
    }

    func saveBottles() {
        BottleManager.shared.saveBottles(bottles)
    }

    var defaultEngine: InstalledEngine? {
        if let id = settings.defaultEngineID, let match = engines.first(where: { $0.id == id }) {
            return match
        }
        return engines.first
    }

    func engine(for bottle: Bottle) -> InstalledEngine? {
        if let id = bottle.engineID, let match = engines.first(where: { $0.id == id }) {
            return match
        }
        return defaultEngine
    }

    func bottle(for id: UUID) -> Bottle? {
        bottles.first(where: { $0.id == id })
    }

    var selectedBottle: Bottle? {
        if case .bottle(let id) = selection {
            return bottle(for: id)
        }
        return nil
    }

    func bestAvailableBackend(preferring preferred: GraphicsBackend) -> GraphicsBackend {
        if preferred == .auto {
            return .auto
        }
        return GraphicsLayerManager.shared.resolveBackend(preferred)
    }

    // MARK: - Logging & Tasks

    func appendLog(source: String, level: LogLevel, message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        consoleEntries.append(ConsoleEntry(timestamp: Date(), source: source, level: level, message: trimmed))
        if consoleEntries.count > 3000 {
            consoleEntries.removeFirst(consoleEntries.count - 3000)
        }
    }

    func clearConsole() {
        consoleEntries.removeAll()
    }

    private func beginTask(title: String, detail: String = "") -> UUID {
        let task = BackgroundTaskStatus(title: title, detail: detail, progress: nil)
        activeTasks.append(task)
        return task.id
    }

    private func updateTask(id: UUID, detail: String, progress: Double?) {
        if let idx = activeTasks.firstIndex(where: { $0.id == id }) {
            activeTasks[idx].detail = detail
            activeTasks[idx].progress = progress
        }
    }

    private func endTask(id: UUID) {
        activeTasks.removeAll { $0.id == id }
    }

    // MARK: - Engine Actions

    func installEngine(_ item: EngineCatalogItem) {
        guard !isBusy(item.id) else { return }
        inFlight.insert(item.id)
        let taskID = beginTask(title: "Installing \(item.name)", detail: "Contacting GitHub…")
        Task {
            defer { inFlight.remove(item.id) }
            do {
                let engine = try await EngineManager.shared.installCatalogEngine(
                    item,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "Engine", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                engines.append(engine)
                EngineManager.shared.saveEngines(engines)
                if settings.defaultEngineID == nil {
                    settings.defaultEngineID = engine.id
                    saveSettings()
                }
            } catch {
                appendLog(source: "Engine", level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func importLocalEngine() {
        let panel = NSOpenPanel()
        panel.title = "Select a Wine .app Bundle or Wine Root Folder"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let engine = try EngineManager.shared.importLocalEngine(from: url)
                engines.append(engine)
                EngineManager.shared.saveEngines(engines)
                if settings.defaultEngineID == nil {
                    settings.defaultEngineID = engine.id
                    saveSettings()
                }
                appendLog(source: "Engine", level: .success, message: "Imported engine '\(engine.name)' from \(url.path)")
            } catch {
                alertError = error.localizedDescription
            }
        }
    }

    func deleteEngine(_ engine: InstalledEngine) {
        do {
            try EngineManager.shared.removeEngine(engine)
            engines.removeAll { $0.id == engine.id }
            EngineManager.shared.saveEngines(engines)
            if settings.defaultEngineID == engine.id {
                settings.defaultEngineID = engines.first?.id
                saveSettings()
            }
            appendLog(source: "Engine", level: .info, message: "Removed engine '\(engine.name)'.")
        } catch {
            alertError = error.localizedDescription
        }
    }

    func setDefaultEngine(_ engine: InstalledEngine) {
        settings.defaultEngineID = engine.id
        saveSettings()
    }

    func refreshCrossOverPreflight() {
        Task {
            crossOverPreflight = await CrossOverSourceBuilder.shared.preflightCheck()
        }
    }

    func buildCrossOverFromSource() {
        guard !isBusy("crossover-source") else { return }
        inFlight.insert("crossover-source")
        let taskID = beginTask(title: "Building CrossOver Wine from Source", detail: "Checking CodeWeavers source & prerequisites…")
        Task {
            defer { inFlight.remove("crossover-source") }
            do {
                let preflight = await CrossOverSourceBuilder.shared.preflightCheck()
                crossOverPreflight = preflight
                let engine = try await CrossOverSourceBuilder.shared.buildFromSource(
                    preflight: preflight,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "CrossOver Source", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                engines.insert(engine, at: 0)
                EngineManager.shared.saveEngines(engines)
                settings.defaultEngineID = engine.id
                saveSettings()
            } catch {
                appendLog(source: "CrossOver Source", level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func applyGameProfile(_ profile: GameCompatProfile, to bottle: Bottle) {
        var updated = bottle
        updated.graphicsBackend = profile.recommendedBackend
        updated.syncMode = profile.recommendedSync
        updated.metalFX = profile.recommendMetalFX
        updated.enableMetal4 = profile.recommendMetal4
        updated.advertiseAVX = profile.recommendAVX
        updateBottle(updated)
        appendLog(source: bottle.name, level: .success, message: "Applied '\(profile.title)' profile (\(profile.recommendedBackend.displayName), \(profile.recommendedSync.rawValue)\(profile.recommendMetalFX ? ", MetalFX" : "")).")
    }

    // MARK: - Graphics Layers

    func openD3DMetalUpgradeGuide(for bottleID: UUID? = nil) {
        d3dmetalGuideTargetBottleID = bottleID
        refreshDetectedGPTKDMG()
        showD3DMetalUpgradeGuide = true
    }

    func installMullion() {
        guard !isBusy("mullion") else { return }
        inFlight.insert("mullion")
        let taskID = beginTask(title: "Installing Mullion", detail: "Checking dttdrv/mullion…")
        updateSetupStep(id: "mullion", detail: "Downloading Mullion…", status: .running(nil))
        Task {
            defer { inFlight.remove("mullion") }
            do {
                let ver = try await GraphicsLayerManager.shared.installMullion(
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "Mullion", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in
                            self.updateTask(id: taskID, detail: detail, progress: frac)
                            self.updateSetupStep(id: "mullion", detail: detail, status: .running(frac))
                        }
                    }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()
                updateSetupStep(id: "mullion", detail: "Mullion \(ver) ready", status: .done)
            } catch {
                appendLog(source: "Mullion", level: .stderr, message: error.localizedDescription)
                updateSetupStep(id: "mullion", detail: error.localizedDescription, status: .failed)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func installDXMT() {
        guard !isBusy("dxmt") else { return }
        inFlight.insert("dxmt")
        let taskID = beginTask(title: "Installing DXMT", detail: "Checking 3Shain/dxmt…")
        Task {
            defer { inFlight.remove("dxmt") }
            do {
                _ = try await GraphicsLayerManager.shared.installDXMT(
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "DXMT", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()
            } catch {
                appendLog(source: "DXMT", level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func installDXVK() {
        guard !isBusy("dxvk") else { return }
        inFlight.insert("dxvk")
        let taskID = beginTask(title: "Installing DXVK", detail: "Checking Gcenx/DXVK-macOS…")
        Task {
            defer { inFlight.remove("dxvk") }
            do {
                _ = try await GraphicsLayerManager.shared.installDXVK(
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "DXVK", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()
            } catch {
                appendLog(source: "DXVK", level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func importD3DMetalDMG() {
        let panel = NSOpenPanel()
        panel.title = "Select Apple Game Porting Toolkit DMG"
        panel.message = "Choose the Game Porting Toolkit (.dmg) downloaded from Apple Developer."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.diskImage]

        guard panel.runModal() == .OK, let dmgURL = panel.url else { return }
        importD3DMetalDMG(at: dmgURL)
    }

    func importD3DMetalDMG(at dmgURL: URL) {
        guard !isBusy("d3dmetal") else { return }
        inFlight.insert("d3dmetal")
        stopWatchingDownloadsForGPTK()

        let taskID = beginTask(title: "Importing D3DMetal", detail: dmgURL.lastPathComponent)
        updateSetupStep(id: "d3dmetal", detail: "Importing \(dmgURL.lastPathComponent)…", status: .running(nil))
        Task {
            defer { inFlight.remove("d3dmetal") }
            do {
                let version = try await GraphicsLayerManager.shared.importD3DMetalDMG(
                    dmgURL: dmgURL,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "D3DMetal", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in
                            self.updateTask(id: taskID, detail: detail, progress: frac)
                            self.updateSetupStep(id: "d3dmetal", detail: detail, status: .running(frac))
                        }
                    }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()
                updateSetupStep(id: "d3dmetal", detail: "\(version) installed", status: .done)
            } catch {
                appendLog(source: "D3DMetal", level: .stderr, message: error.localizedDescription)
                updateSetupStep(id: "d3dmetal", detail: error.localizedDescription, status: .failed)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func refreshDetectedGPTKDMG() {
        detectedGPTKDMG = GPTKAutoDetector.shared.bestLocalGPTKDMG()
    }

    /// Opens Apple Developer GPTK downloads and automatically watches ~/Downloads to import the DMG once finished.
    func startGuidedGPTKDownload() {
        if let url = URL(string: "https://developer.apple.com/download/all/?q=game%20porting%20toolkit") {
            NSWorkspace.shared.open(url)
        }
        isWatchingDownloadsForGPTK = true
        appendLog(source: "D3DMetal", level: .info, message: "Watching ~/Downloads — Anvil will auto-import Apple's Game Porting Toolkit DMG as soon as your browser finishes downloading it.")
        GPTKAutoDetector.shared.startWatchingDownloads(includeExisting: false) { [weak self] dmgURL in
            guard let self else { return }
            self.isWatchingDownloadsForGPTK = false
            self.detectedGPTKDMG = dmgURL
            self.appendLog(source: "D3DMetal", level: .success, message: "Detected finished download: \(dmgURL.lastPathComponent) — auto-importing D3DMetal!")
            self.importD3DMetalDMG(at: dmgURL)
        }
    }

    func stopWatchingDownloadsForGPTK() {
        GPTKAutoDetector.shared.stopWatchingDownloads()
        isWatchingDownloadsForGPTK = false
    }

    // MARK: - Check for Updates & Install Updates

    var installableComponentUpdateCount: Int {
        availableUpdates.filter(\.isInstallable).count
    }

    var pendingUpdateCount: Int {
        installableComponentUpdateCount + (appUpdate != nil ? 1 : 0)
    }

    /// Runs on every startup to check for newer Anvil releases and (when core setup is complete) newer Mullion, DXMT, DXVK, Wine, and Winetricks versions.
    func checkForUpdatesOnStartup(includeComponents: Bool = true) {
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)

            let foundApp = await AppSelfUpdater.shared.checkForAppUpdate()
            if let foundApp {
                appUpdate = foundApp
                isDismissedAppUpdateBanner = false
                appendLog(source: "Updates", level: .info, message: "Anvil \(foundApp.version) is available on GitHub Releases.")
            }

            guard includeComponents, !isRunningAutoSetup, !isCheckingUpdates else { return }
            isCheckingUpdates = true
            defer { isCheckingUpdates = false }
            refreshDetectedGPTKDMG()
            let currentEngines = engines
            let currentLayers = layers
            let items = await UpdateManager.shared.checkAllUpdates(engines: currentEngines, layers: currentLayers)
            availableUpdates = items

            let installable = items.filter(\.isInstallable)
            if !installable.isEmpty {
                isDismissedComponentUpdateBanner = false
                let names = installable.map { "\($0.name) (\($0.latestVersion))" }.joined(separator: ", ")
                appendLog(source: "Updates", level: .info, message: "Startup check found \(installable.count) component update(s): \(names)")
            } else {
                appendLog(source: "Updates", level: .info, message: "Startup update check complete — Mullion, layers, and engines are up to date.")
            }
        }
    }

    func installAppUpdate() {
        guard let update = appUpdate, !isUpdatingApp else { return }
        isUpdatingApp = true
        appUpdateProgress = 0.0
        appUpdateStatus = "Starting download…"
        let taskID = beginTask(title: "Updating Anvil to \(update.version)", detail: "Downloading \(update.assetName)…")

        Task {
            do {
                try await AppSelfUpdater.shared.downloadAndPrepareInPlaceUpdate(
                    update,
                    progress: { detail, frac in
                        Task { @MainActor in
                            self.appUpdateStatus = detail
                            self.appUpdateProgress = frac
                            self.updateTask(id: taskID, detail: detail, progress: frac)
                        }
                    },
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) }
                    }
                )
                endTask(id: taskID)
                // Give helper script a brief beat, then terminate cleanly so it replaces Anvil.app and relaunches
                try? await Task.sleep(nanoseconds: 250_000_000)
                NSApp.terminate(nil)
            } catch {
                endTask(id: taskID)
                isUpdatingApp = false
                appUpdateProgress = nil
                appUpdateStatus = ""
                appendLog(source: "Updates", level: .stderr, message: "App update failed: \(error.localizedDescription)")
                alertError = "Could not update Anvil: \(error.localizedDescription)"
            }
        }
    }

    func checkForUpdates(openSheet: Bool = true) {
        if openSheet {
            showUpdateSheet = true
        }
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        refreshDetectedGPTKDMG()
        appendLog(source: "Updates", level: .info, message: "Checking for Anvil app, Wine, Mullion, DXMT, DXVK, Winetricks, and GPTK updates…")

        let currentEngines = engines
        let currentLayers = layers
        Task {
            defer { isCheckingUpdates = false }
            async let appCheck = AppSelfUpdater.shared.checkForAppUpdate()
            async let componentCheck = UpdateManager.shared.checkAllUpdates(engines: currentEngines, layers: currentLayers)

            let foundApp = await appCheck
            let items = await componentCheck

            appUpdate = foundApp
            if foundApp != nil {
                isDismissedAppUpdateBanner = false
            }
            availableUpdates = items
            let count = items.filter(\.isInstallable).count + (foundApp != nil ? 1 : 0)
            appendLog(
                source: "Updates",
                level: count > 0 ? .info : .success,
                message: count > 0 ? "Found \(count) available update(s)." : "Anvil, engines, and graphics layers are up to date."
            )
        }
    }

    func installAllAvailableUpdates() {
        guard !isInstallingUpdates else { return }
        let ids = availableUpdates.filter(\.isInstallable).map(\.id)
        guard !ids.isEmpty else { return }
        isInstallingUpdates = true
        Task {
            defer { isInstallingUpdates = false }
            for id in ids {
                await performSingleUpdate(id: id)
            }
            appendLog(source: "Updates", level: .success, message: "Finished installing updates.")
        }
    }

    func installSingleUpdate(_ id: String) {
        guard !isInstallingUpdates else { return }
        isInstallingUpdates = true
        Task {
            defer { isInstallingUpdates = false }
            await performSingleUpdate(id: id)
        }
    }

    private func setUpdateState(id: String, state: ComponentUpdateItem.State) {
        if let idx = availableUpdates.firstIndex(where: { $0.id == id }) {
            availableUpdates[idx].state = state
        }
    }

    private func performSingleUpdate(id: String) async {
        guard let item = availableUpdates.first(where: { $0.id == id }) else { return }
        setUpdateState(id: id, state: .updating(nil))

        do {
            switch item.kind {
            case .engine(let oldEngine, let catalogItem):
                let newEngine = try await EngineManager.shared.installCatalogEngine(
                    catalogItem,
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                // Migrate any bottles + default engine from oldEngine -> newEngine cleanly
                for i in bottles.indices where bottles[i].engineID == oldEngine.id {
                    bottles[i].engineID = newEngine.id
                }
                saveBottles()
                if settings.defaultEngineID == oldEngine.id {
                    settings.defaultEngineID = newEngine.id
                    saveSettings()
                }
                try? EngineManager.shared.removeEngine(oldEngine)
                engines.removeAll { $0.id == oldEngine.id }
                engines.insert(newEngine, at: 0)
                EngineManager.shared.saveEngines(engines)

            case .recommendedEngine(let catalogItem):
                let newEngine = try await EngineManager.shared.installCatalogEngine(
                    catalogItem,
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                engines.insert(newEngine, at: 0)
                EngineManager.shared.saveEngines(engines)
                settings.defaultEngineID = newEngine.id
                saveSettings()

            case .mullion:
                _ = try await GraphicsLayerManager.shared.installMullion(
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()

            case .dxmt:
                _ = try await GraphicsLayerManager.shared.installDXMT(
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()

            case .dxvk:
                _ = try await GraphicsLayerManager.shared.installDXVK(
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()

            case .winetricks:
                try await WinetricksManager.shared.ensureInstalled(
                    forceUpdate: true,
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )

            case .d3dmetalLocalDMG(let dmgURL):
                _ = try await GraphicsLayerManager.shared.importD3DMetalDMG(
                    dmgURL: dmgURL,
                    log: { level, msg in Task { @MainActor in self.appendLog(source: "Updates", level: level, message: msg) } },
                    progress: { _, frac in Task { @MainActor in self.setUpdateState(id: id, state: .updating(frac)) } }
                )
                layers = GraphicsLayerManager.shared.loadMetadata()

            case .d3dmetalAppleCheck:
                startGuidedGPTKDownload()
                setUpdateState(id: id, state: .manualCheck)
                return
            }

            setUpdateState(id: id, state: .updated)
        } catch {
            appendLog(source: "Updates", level: .stderr, message: "\(item.name) update failed: \(error.localizedDescription)")
            setUpdateState(id: id, state: .failed(error.localizedDescription))
            alertError = error.localizedDescription
        }
    }

    func buildInitialSetupChecklist() {
        let hasEngine = !engines.isEmpty
        let hasMullion = GraphicsLayerManager.shared.isMullionInstalled
        let hasDXMT = GraphicsLayerManager.shared.isDXMTInstalled
        let hasDXVK = GraphicsLayerManager.shared.isDXVKInstalled
        let hasWinetricks = WinetricksManager.shared.isInstalled
        let hasD3DM = GraphicsLayerManager.shared.isD3DMetalInstalled
        let recommendedEngineName = EngineCatalogItem.catalog.first?.name ?? "Sikarugir Wine 10.0"

        setupSteps = [
            SetupStepState(
                id: "rosetta",
                title: "Rosetta 2 (x86_64 Translation)",
                detail: isRosettaInstalled ? "Installed" : "Installing Rosetta 2…",
                status: isRosettaInstalled ? .done : .pending
            ),
            SetupStepState(
                id: "engine",
                title: recommendedEngineName,
                detail: hasEngine ? "\(defaultEngine?.name ?? "Installed") ready" : "Pending automatic download",
                status: hasEngine ? .done : .pending
            ),
            SetupStepState(
                id: "mullion",
                title: "Mullion (Free DirectX 10, 11 & 12 → Metal)",
                detail: hasMullion ? "\(layers.mullionVersion ?? "Installed") ready" : "Pending automatic download",
                status: hasMullion ? .done : .pending
            ),
            SetupStepState(
                id: "dxmt",
                title: "DXMT (DirectX 10/11 → Apple Metal)",
                detail: hasDXMT ? "\(layers.dxmtVersion ?? "Installed") ready" : "Pending automatic download",
                status: hasDXMT ? .done : .pending
            ),
            SetupStepState(
                id: "dxvk",
                title: "DXVK + MoltenVK (DirectX 9–11 Fallback)",
                detail: hasDXVK ? "\(layers.dxvkVersion ?? "Installed") ready" : "Pending automatic download",
                status: hasDXVK ? .done : .pending
            ),
            SetupStepState(
                id: "winetricks",
                title: "Winetricks (Game Runtimes)",
                detail: hasWinetricks ? "Installed" : "Pending automatic download",
                status: hasWinetricks ? .done : .pending
            ),
            SetupStepState(
                id: "d3dmetal",
                title: "Apple D3DMetal (Optional AAA DX12 Upgrade)",
                detail: hasD3DM
                    ? "\(layers.d3dmetalVersion ?? "Installed") ready"
                    : (detectedGPTKDMG != nil ? "Found \(detectedGPTKDMG!.lastPathComponent) — will auto-import" : "Optional performance upgrade over Mullion — see step-by-step guide"),
                status: hasD3DM ? .done : (detectedGPTKDMG != nil ? .pending : .needsAction)
            )
        ]
    }

    private func updateSetupStep(id: String, detail: String, status: SetupStepState.Status) {
        if let idx = setupSteps.firstIndex(where: { $0.id == id }) {
            setupSteps[idx].detail = detail
            setupSteps[idx].status = status
        }
    }

    /// Automatically installs all open-source components (Wine 10.0, DXMT, DXVK, Winetricks) + auto-imports any GPTK DMG found in ~/Downloads.
    func runFirstLaunchAutoSetup() {
        guard !isRunningAutoSetup else { return }
        isRunningAutoSetup = true
        refreshDetectedGPTKDMG()
        buildInitialSetupChecklist()

        Task {
            defer { isRunningAutoSetup = false }

            // 1. Rosetta 2
            if !isRosettaInstalled {
                updateSetupStep(id: "rosetta", detail: "Installing Rosetta 2…", status: .running(nil))
                _ = try? await ShellRunner.shared.run(executable: "/usr/sbin/softwareupdate", arguments: ["--install-rosetta", "--agree-to-license"])
                isRosettaInstalled = ShellRunner.isRosettaInstalled()
                updateSetupStep(id: "rosetta", detail: isRosettaInstalled ? "Installed" : "Please run softwareupdate --install-rosetta", status: isRosettaInstalled ? .done : .failed)
            }

            // 2. Default Wine 10.0 Engine + SharedFrameworks
            if engines.isEmpty, let rec = EngineCatalogItem.catalog.first {
                updateSetupStep(id: "engine", detail: "Downloading \(rec.name)…", status: .running(nil))
                do {
                    let engine = try await EngineManager.shared.installCatalogEngine(
                        rec,
                        log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                        progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "engine", detail: detail, status: .running(frac)) } }
                    )
                    engines.append(engine)
                    EngineManager.shared.saveEngines(engines)
                    settings.defaultEngineID = engine.id
                    saveSettings()
                    updateSetupStep(id: "engine", detail: "\(engine.name) ready", status: .done)
                } catch {
                    appendLog(source: "Setup", level: .stderr, message: error.localizedDescription)
                    updateSetupStep(id: "engine", detail: error.localizedDescription, status: .failed)
                }
            }

            // 3. Mullion (Free open-source DX10/11/12 -> Metal)
            if !GraphicsLayerManager.shared.isMullionInstalled {
                updateSetupStep(id: "mullion", detail: "Downloading Mullion…", status: .running(nil))
                do {
                    let ver = try await GraphicsLayerManager.shared.installMullion(
                        log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                        progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "mullion", detail: detail, status: .running(frac)) } }
                    )
                    layers = GraphicsLayerManager.shared.loadMetadata()
                    updateSetupStep(id: "mullion", detail: "Mullion \(ver) ready", status: .done)
                } catch {
                    appendLog(source: "Setup", level: .stderr, message: error.localizedDescription)
                    updateSetupStep(id: "mullion", detail: error.localizedDescription, status: .failed)
                }
            }

            // 4. DXMT
            if !GraphicsLayerManager.shared.isDXMTInstalled {
                updateSetupStep(id: "dxmt", detail: "Downloading DXMT…", status: .running(nil))
                do {
                    let ver = try await GraphicsLayerManager.shared.installDXMT(
                        log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                        progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "dxmt", detail: detail, status: .running(frac)) } }
                    )
                    layers = GraphicsLayerManager.shared.loadMetadata()
                    updateSetupStep(id: "dxmt", detail: "DXMT \(ver) ready", status: .done)
                } catch {
                    updateSetupStep(id: "dxmt", detail: error.localizedDescription, status: .failed)
                }
            }

            // 4. DXVK
            if !GraphicsLayerManager.shared.isDXVKInstalled {
                updateSetupStep(id: "dxvk", detail: "Downloading DXVK…", status: .running(nil))
                do {
                    let ver = try await GraphicsLayerManager.shared.installDXVK(
                        log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                        progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "dxvk", detail: detail, status: .running(frac)) } }
                    )
                    layers = GraphicsLayerManager.shared.loadMetadata()
                    updateSetupStep(id: "dxvk", detail: "DXVK \(ver) ready", status: .done)
                } catch {
                    updateSetupStep(id: "dxvk", detail: error.localizedDescription, status: .failed)
                }
            }

            // 5. Winetricks
            if !WinetricksManager.shared.isInstalled {
                updateSetupStep(id: "winetricks", detail: "Downloading Winetricks…", status: .running(nil))
                do {
                    try await WinetricksManager.shared.ensureInstalled(
                        log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                        progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "winetricks", detail: detail, status: .running(frac)) } }
                    )
                    updateSetupStep(id: "winetricks", detail: "Ready", status: .done)
                } catch {
                    updateSetupStep(id: "winetricks", detail: error.localizedDescription, status: .failed)
                }
            }

            // 6. Auto-import D3DMetal if a GPTK DMG already exists in ~/Downloads or ~/Desktop!
            if !GraphicsLayerManager.shared.isD3DMetalInstalled {
                refreshDetectedGPTKDMG()
                if let dmg = detectedGPTKDMG {
                    updateSetupStep(id: "d3dmetal", detail: "Auto-importing \(dmg.lastPathComponent)…", status: .running(nil))
                    do {
                        let ver = try await GraphicsLayerManager.shared.importD3DMetalDMG(
                            dmgURL: dmg,
                            log: { level, msg in Task { @MainActor in self.appendLog(source: "Setup", level: level, message: msg) } },
                            progress: { detail, frac in Task { @MainActor in self.updateSetupStep(id: "d3dmetal", detail: detail, status: .running(frac)) } }
                        )
                        layers = GraphicsLayerManager.shared.loadMetadata()
                        updateSetupStep(id: "d3dmetal", detail: "\(ver) auto-imported", status: .done)
                    } catch {
                        updateSetupStep(id: "d3dmetal", detail: error.localizedDescription, status: .failed)
                    }
                } else {
                    updateSetupStep(id: "d3dmetal", detail: "Optional — click Download from Apple below for auto-import", status: .needsAction)
                }
            }
        }
    }

    // MARK: - Bottle Actions

    func createBottle(
        name: String,
        engine: InstalledEngine,
        windowsVersion: WindowsVersion,
        graphicsBackend: GraphicsBackend,
        syncMode: SyncMode
    ) {
        let taskID = beginTask(title: "Creating '\(name)'", detail: "Initializing Wine prefix…")
        let currentSettings = settings
        Task {
            do {
                let bottle = try await BottleManager.shared.createBottle(
                    name: name,
                    engine: engine,
                    windowsVersion: windowsVersion,
                    graphicsBackend: graphicsBackend,
                    syncMode: syncMode,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: name, level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                bottles.append(bottle)
                saveBottles()
                selection = .bottle(bottle.id)
            } catch {
                appendLog(source: name, level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func updateBottle(_ updated: Bottle, applyRegistryIfNeeded old: Bottle? = nil) {
        guard let idx = bottles.firstIndex(where: { $0.id == updated.id }) else { return }
        bottles[idx] = updated
        saveBottles()

        guard let engine = engine(for: updated) else { return }
        let currentSettings = settings

        if let old,
           old.graphicsBackend != updated.graphicsBackend
            || old.syncMode != updated.syncMode
            || old.metalFX != updated.metalFX {
            BottleManager.shared.clearPrewarmCache(for: updated.id)
            if old.graphicsBackend != updated.graphicsBackend || old.syncMode != updated.syncMode {
                Task {
                    await BottleManager.shared.killWineServer(
                        bottle: updated,
                        engine: engine,
                        settings: currentSettings,
                        log: { level, msg in
                            Task { @MainActor in self.appendLog(source: updated.name, level: level, message: msg) }
                        }
                    )
                    await self.refreshRunningAppsStatus()
                }
            }
        }

        if let old, old.windowsVersion != updated.windowsVersion {
            Task {
                try? await BottleManager.shared.applyWindowsVersion(
                    updated.windowsVersion,
                    bottle: updated,
                    engine: engine,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: updated.name, level: level, message: msg) }
                    }
                )
            }
        }
        if let old, old.retinaMode != updated.retinaMode {
            Task {
                try? await BottleManager.shared.applyRetinaMode(
                    enabled: updated.retinaMode,
                    bottle: updated,
                    engine: engine,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: updated.name, level: level, message: msg) }
                    }
                )
            }
        }
    }

    func cloneBottle(_ bottle: Bottle) {
        do {
            let cloned = try BottleManager.shared.cloneBottle(bottle, newName: "\(bottle.name) Copy")
            bottles.append(cloned)
            saveBottles()
            selection = .bottle(cloned.id)
            appendLog(source: "Bottle", level: .success, message: "Cloned '\(bottle.name)' → '\(cloned.name)'")
        } catch {
            alertError = error.localizedDescription
        }
    }

    func deleteBottle(_ bottle: Bottle) {
        do {
            try BottleManager.shared.deleteBottle(bottle)
            bottles.removeAll { $0.id == bottle.id }
            saveBottles()
            if case .bottle(let id) = selection, id == bottle.id {
                selection = bottles.first.map { .bottle($0.id) } ?? .enginesAndLayers
            }
            appendLog(source: "Bottle", level: .info, message: "Deleted bottle '\(bottle.name)'.")
        } catch {
            alertError = error.localizedDescription
        }
    }

    func refreshCrossOverCandidates() {
        crossOverCandidates = CrossOverMigrator.shared.discoverBottles()
    }

    func migrateCrossOverBottles(
        _ selected: [CrossOverBottleCandidate],
        onComplete: ((Int) -> Void)? = nil
    ) {
        guard !selected.isEmpty, !isMigratingCrossOver else { return }
        isMigratingCrossOver = true
        let defaultEngineID = defaultEngine?.id
        let existingNames = Set(bottles.map(\.name))
        let taskID = beginTask(
            title: "Migrating from CrossOver",
            detail: "Moving \(selected.count) bottle\(selected.count == 1 ? "" : "s") (zero extra storage)…"
        )

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                CrossOverMigrator.shared.migrateBottles(
                    selected,
                    defaultEngineID: defaultEngineID,
                    existingBottleNames: existingNames,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "CrossOver", level: level, message: msg) }
                    }
                )
            }.value

            if !result.migratedBottles.isEmpty {
                bottles.append(contentsOf: result.migratedBottles)
                saveBottles()
                if let first = result.migratedBottles.first {
                    selection = .bottle(first.id)
                    prewarmBottle(first)
                }
            }

            if !result.failed.isEmpty {
                let summary = result.failed.map { "\($0.name): \($0.error)" }.joined(separator: "\n")
                alertError = "Some bottles could not be moved:\n\(summary)"
            }

            refreshCrossOverCandidates()
            endTask(id: taskID)
            isMigratingCrossOver = false
            onComplete?(result.migratedBottles.count)
        }
    }

    func runExecutablePicker(in bottle: Bottle) {
        let panel = NSOpenPanel()
        panel.title = "Run Windows Executable in \(bottle.name)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = bottle.driveCURL

        guard panel.runModal() == .OK, let fileURL = panel.url else { return }
        runExecutable(at: fileURL.path, in: bottle)
    }

    func runExecutable(at path: String, arguments: String = "", in bottle: Bottle, program: ProgramProfile? = nil) {
        guard let engine = engine(for: bottle) else {
            alertError = "No Wine engine installed. Install an engine in Engines & Layers first."
            return
        }

        if settings.autoOpenConsoleOnLaunch {
            selection = .console
        }

        // Determine whether this is the game's first launch before stamping lastLaunchedAt
        let isFirstBoot = (program?.lastLaunchedAt == nil)

        if let idx = bottles.firstIndex(where: { $0.id == bottle.id }) {
            bottles[idx].lastUsedAt = Date()
            if let program, let pIdx = bottles[idx].pinnedPrograms.firstIndex(where: { $0.id == program.id }) {
                bottles[idx].pinnedPrograms[pIdx].lastLaunchedAt = Date()
            }
            saveBottles()
        }

        let parsedArgs = BottleManager.parseArguments(arguments)
        let currentSettings = settings
        let workDir = program?.workingDirectory.map { URL(fileURLWithPath: $0) }
        let launchName = program?.name ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let exeName = URL(fileURLWithPath: path).lastPathComponent

        launchingGameTitle = launchName
        launchingGameDetail = (isFirstBoot && settings.showFirstBootNotice)
            ? "First boot will take longer while Wine and shaders initialize."
            : nil
        launchOverlayID = UUID()
        hasRunningApps = true
        quitRequested = false

        if let program {
            launchWatchers[program.id]?.cancel()
            programStates[program.id] = .launching(pid: nil)
            programExecutables[program.id] = path
            if isFirstBoot && settings.showFirstBootNotice {
                firstBootLaunchingIDs.insert(program.id)
            } else {
                firstBootLaunchingIDs.remove(program.id)
            }

            // Watch for the game's actual on-screen window so the button switches from Launching… → Quit the moment it opens
            let progID = program.id
            launchWatchers[progID] = Task { [weak self] in
                let start = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard let self, !Task.isCancelled else { return }
                    let current = self.programStates[progID] ?? .idle
                    guard current.isLaunching else { return }

                    let pid = current.pid
                    let visible = await Task.detached(priority: .utility) {
                        Self.hasVisibleGameWindow(matchingPID: pid, exeName: exeName)
                    }.value

                    if visible {
                        self.programStates[progID] = .running(pid: pid)
                        self.firstBootLaunchingIDs.remove(progID)
                        return
                    }

                    // Fallback: if the spawned process has been running for >18s (e.g. tray/headless launcher), mark running
                    if Date().timeIntervalSince(start) > 18, let pid, kill(pid, 0) == 0 {
                        self.programStates[progID] = .running(pid: pid)
                        self.firstBootLaunchingIDs.remove(progID)
                        return
                    }
                }
            }
        }

        // Launch Wine immediately in parallel with the swirling splash (zero artificial delay!)
        Task {
            do {
                let res = try await BottleManager.shared.runExecutable(
                    path: path,
                    arguments: parsedArgs,
                    workingDirectory: workDir,
                    bottle: bottle,
                    engine: engine,
                    settings: currentSettings,
                    program: program,
                    onSpawned: { pid in
                        if let program {
                            Task { @MainActor in
                                if self.programStates[program.id]?.isLaunching == true {
                                    self.programStates[program.id] = .launching(pid: pid)
                                }
                            }
                        }
                    },
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                    }
                )
                appendLog(source: bottle.name, level: res.exitCode == 0 ? .success : .warning, message: "Process exited with code \(res.exitCode).")
            } catch {
                appendLog(source: bottle.name, level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }

            if let program {
                // If a launcher spawned a detached child .exe that is still running, keep Quit active until it exits
                let stillAlive = await Task.detached(priority: .utility) {
                    Self.isExecutableRunning(path)
                }.value
                if stillAlive {
                    if programStates[program.id]?.isLaunching == true {
                        programStates[program.id] = .running(pid: nil)
                    }
                } else {
                    launchWatchers[program.id]?.cancel()
                    launchWatchers.removeValue(forKey: program.id)
                    programStates[program.id] = .idle
                    firstBootLaunchingIDs.remove(program.id)
                    programExecutables.removeValue(forKey: program.id)
                }
            }

            // Auto-pin any newly installed games/apps after an installer or launcher exits
            scanAndAutoPinInstalledGames(in: bottle.id)
        }
    }

    func quitProgram(_ program: ProgramProfile, in bottle: Bottle) {
        let pid = programStates[program.id]?.pid
        launchWatchers[program.id]?.cancel()
        launchWatchers.removeValue(forKey: program.id)
        programStates[program.id] = .idle
        programExecutables.removeValue(forKey: program.id)

        Task {
            await BottleManager.shared.quitProgram(
                executablePath: program.executablePath,
                pid: pid,
                log: { level, msg in
                    Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                }
            )
            await refreshRunningAppsStatus()
        }
    }

    func runWineUtility(_ utility: String, in bottle: Bottle) {
        guard let engine = engine(for: bottle) else {
            alertError = "No Wine engine installed."
            return
        }
        let currentSettings = settings
        Task {
            do {
                try await BottleManager.shared.runWineUtility(
                    utility,
                    bottle: bottle,
                    engine: engine,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                    }
                )
            } catch {
                alertError = error.localizedDescription
            }
        }
    }

    func killWineServer(in bottle: Bottle) {
        guard let engine = engine(for: bottle) else { return }
        for prog in bottle.pinnedPrograms {
            launchWatchers[prog.id]?.cancel()
            launchWatchers.removeValue(forKey: prog.id)
            programStates[prog.id] = .idle
            programExecutables.removeValue(forKey: prog.id)
        }
        let currentSettings = settings
        Task {
            await BottleManager.shared.killWineServer(
                bottle: bottle,
                engine: engine,
                settings: currentSettings,
                log: { level, msg in
                    Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                }
            )
            await refreshRunningAppsStatus()
        }
    }

    /// Gracefully asks all running Windows apps to quit, revealing the Force Quit button until they exit.
    func quitAllApplications() {
        quitRequested = true
        appendLog(source: "System", level: .info, message: "Requesting all running Windows applications to quit…")
        let currentSettings = settings
        let allBottles = bottles

        Task {
            for bottle in allBottles {
                if let engine = engine(for: bottle) {
                    await BottleManager.shared.gracefulQuitBottle(
                        bottle: bottle,
                        engine: engine,
                        settings: currentSettings,
                        log: { level, msg in
                            Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                        }
                    )
                }
            }
            ShellRunner.shared.terminateAllRunningProcesses(force: false)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await refreshRunningAppsStatus()
        }
    }

    /// Immediately kills all Wine processes and hides Force Quit once everything has stopped.
    func forceQuitAllApplications() {
        appendLog(source: "System", level: .warning, message: "Force quitting all running Windows applications…")
        for (_, watcher) in launchWatchers { watcher.cancel() }
        launchWatchers.removeAll()
        programStates.removeAll()
        programExecutables.removeAll()
        ShellRunner.shared.terminateAllRunningProcesses(force: true)
        let currentSettings = settings
        let allBottles = bottles

        Task {
            for bottle in allBottles {
                if let engine = engine(for: bottle) {
                    await BottleManager.shared.killWineServer(
                        bottle: bottle,
                        engine: engine,
                        settings: currentSettings,
                        log: { level, msg in
                            Task { @MainActor in self.appendLog(source: bottle.name, level: level, message: msg) }
                        }
                    )
                }
            }
            _ = try? await ShellRunner.shared.run(executable: "/usr/bin/pkill", arguments: ["-9", "-f", "Application Support/Anvil/Engines|\\.anvil-engine"])
            _ = try? await ShellRunner.shared.run(executable: "/usr/bin/pkill", arguments: ["-9", "-x", "wineserver"])
            try? await Task.sleep(nanoseconds: 400_000_000)
            await refreshRunningAppsStatus()
            if !hasRunningApps {
                quitRequested = false
                appendLog(source: "System", level: .success, message: "All Windows applications closed.")
            }
        }
    }

    func killAllProcesses() {
        forceQuitAllApplications()
    }

    // MARK: - Winetricks

    func runWinetricksVerb(_ verb: String, in bottle: Bottle) {
        guard let engine = engine(for: bottle) else {
            alertError = "No Wine engine installed."
            return
        }
        let taskID = beginTask(title: "Winetricks: \(verb)", detail: "Preparing \(bottle.name)…")
        let currentSettings = settings
        Task {
            do {
                try await WinetricksManager.shared.runVerb(
                    verb,
                    in: bottle,
                    engine: engine,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: "Winetricks", level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )
                if let idx = bottles.firstIndex(where: { $0.id == bottle.id }),
                   !bottles[idx].installedVerbs.contains(verb) {
                    bottles[idx].installedVerbs.append(verb)
                    saveBottles()
                }
            } catch {
                appendLog(source: "Winetricks", level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    // MARK: - One-Click Launcher Installers

    func installLauncher(_ recipe: LauncherRecipe, targetBottle: Bottle?) {
        guard let engine = defaultEngine else {
            alertError = "Install a Wine engine in Engines & Layers before installing \(recipe.name)."
            return
        }

        let taskID = beginTask(title: "Installing \(recipe.name)", detail: "Preparing bottle…")
        guard !isBusy(recipe.id) else { endTask(id: taskID); return }
        inFlight.insert(recipe.id)
        let currentSettings = settings
        let chosenBackend: GraphicsBackend = .auto

        Task {
            defer { inFlight.remove(recipe.id) }
            do {
                let bottle: Bottle
                if let existing = targetBottle {
                    bottle = existing
                } else {
                    let created = try await BottleManager.shared.createBottle(
                        name: recipe.recommendedBottleName,
                        engine: engine,
                        windowsVersion: recipe.recommendedWindowsVersion,
                        graphicsBackend: chosenBackend,
                        syncMode: .msync,
                        settings: currentSettings,
                        log: { level, msg in
                            Task { @MainActor in self.appendLog(source: recipe.name, level: level, message: msg) }
                        },
                        progress: { detail, frac in
                            Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                        }
                    )
                    bottles.append(created)
                    saveBottles()
                    selection = .bottle(created.id)
                    bottle = created
                }

                let pinned = try await LauncherInstaller.shared.downloadAndInstall(
                    recipe: recipe,
                    bottle: bottle,
                    engine: engine,
                    settings: currentSettings,
                    log: { level, msg in
                        Task { @MainActor in self.appendLog(source: recipe.name, level: level, message: msg) }
                    },
                    progress: { detail, frac in
                        Task { @MainActor in self.updateTask(id: taskID, detail: detail, progress: frac) }
                    }
                )

                if let pinned, let idx = bottles.firstIndex(where: { $0.id == bottle.id }) {
                    if !bottles[idx].pinnedPrograms.contains(where: { $0.executablePath == pinned.executablePath }) {
                        bottles[idx].pinnedPrograms.append(pinned)
                        saveBottles()
                    }
                    // Steam installs silently via `/S`, so launch it automatically with Anvil's `-no-cef-sandbox`
                    // + bootstrap update auto-relaunch handling so the user goes straight to Steam's update & login UI.
                    if recipe.id == "steam" {
                        runExecutable(at: pinned.executablePath, arguments: pinned.arguments, in: bottles[idx], program: pinned)
                    }
                }
            } catch {
                appendLog(source: recipe.name, level: .stderr, message: error.localizedDescription)
                alertError = error.localizedDescription
            }
            endTask(id: taskID)
        }
    }

    func installRosettaPrompt() {
        Task {
            appendLog(source: "System", level: .command, message: "softwareupdate --install-rosetta --agree-to-license")
            let res = try? await ShellRunner.shared.run(
                executable: "/usr/sbin/softwareupdate",
                arguments: ["--install-rosetta", "--agree-to-license"]
            )
            isRosettaInstalled = ShellRunner.isRosettaInstalled()
            if res?.exitCode == 0 || isRosettaInstalled {
                appendLog(source: "System", level: .success, message: "Rosetta 2 installed successfully.")
            } else {
                alertError = "Could not install Rosetta 2 automatically. Run `softwareupdate --install-rosetta` in Terminal."
            }
        }
    }
}
