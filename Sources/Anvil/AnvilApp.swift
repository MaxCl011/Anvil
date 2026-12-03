import SwiftUI
import AppKit

final class AnvilAppDelegate: NSObject, NSApplicationDelegate {
    var openMainWindowAction: (() -> Void)?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindowAction?()
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
            }
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
}

@main
struct AnvilApp: App {
    @NSApplicationDelegateAdaptor(AnvilAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        Window("Anvil", id: "main") {
            MainWindowHost(appDelegate: appDelegate)
                .environmentObject(appState)
                .frame(minWidth: 880, minHeight: 580)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Bottle…") {
                    appDelegate.openMainWindowAction?()
                    appState.showCreateBottleSheet = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Show Anvil Window") {
                    appDelegate.openMainWindowAction?()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu("Forge") {
                Button("Run Executable in Selected Bottle…") {
                    if let bottle = appState.selectedBottle {
                        appState.runExecutablePicker(in: bottle)
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.selectedBottle == nil)

                Divider()

                Button("Engines & Graphics Layers") {
                    appState.selection = .enginesAndLayers
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Quick Setup Wizard…") {
                    appState.buildInitialSetupChecklist()
                    appState.showSetupWizard = true
                }

                Button("Check for Updates…") {
                    appState.checkForUpdates(openSheet: true)
                }
                .keyboardShortcut("u", modifiers: .command)

                Button("Game Launchers") {
                    appState.selection = .launchers
                }
                .keyboardShortcut("2", modifiers: [.command, .option])

                Button("Live Console") {
                    appState.selection = .console
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Divider()

                Button(appState.settings.interfaceMode == .normal ? "Switch to Advanced Mode" : "Switch to Normal Mode") {
                    appState.setInterfaceMode(appState.settings.interfaceMode == .normal ? .advanced : .normal)
                }
                .keyboardShortcut("a", modifiers: [.command, .option])

                Divider()

                Button("Quit All Applications") {
                    appState.quitAllApplications()
                }
                .keyboardShortcut("k", modifiers: .command)

                if appState.quitRequested {
                    Button("Force Quit All Applications") {
                        appState.forceQuitAllApplications()
                    }
                    .keyboardShortcut("k", modifiers: [.command, .option])
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}

private struct MainWindowHost: View {
    let appDelegate: AnvilAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainView()
            .onAppear {
                appDelegate.openMainWindowAction = { [openWindow] in
                    openWindow(id: "main")
                }
            }
    }
}
