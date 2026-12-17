import AppKit
import SwiftUI
import NotchBoxCore

@MainActor
final class NotchBoxAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        terminateOlderDuplicateInstances()
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupMenuBarStatusItem()

        let rootView = NotchRootView(
            onOpenPalette: { CommandPaletteController.shared.toggle() },
            onOpenSettings: { SettingsWindowController.shared.show() }
        )
        NotchWindowController.shared.start(rootView: rootView)

        HotKeyManager.shared.onAction = { action in
            switch action {
            case .toggleNotch:
                NotchViewModel.shared.toggle()
            case .commandPalette:
                CommandPaletteController.shared.toggle()
            case .openClipboard:
                NotchViewModel.shared.open(tab: .clipboard, sticky: true)
            case .screenOCR:
                CaptureManager.shared.capture(.ocrText)
            case .toggleMic:
                AudioDeviceManager.shared.toggleMicMute()
            }
        }
        HotKeyManager.shared.registerDefaults()

        LocalAPIServer.shared.startIfEnabled()
        GmailStore.shared.start()
        GoogleCalendarStore.shared.start()
        TransfersMonitor.shared.start()
        _ = NowPlayingAndLyricsStore.shared
        _ = ClipboardStore.shared
        _ = SystemStatsMonitor.shared
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = URLSchemeRouter.handle(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NowPlayingAndLyricsStore.shared.stopCameraMirror()
        TimerStore.shared.setKeepAwake(enabled: false)
        TimerStore.shared.stopAmbient()
        CaptureManager.shared.stopVideoRecordingIfRunning()
        TransfersMonitor.shared.stop()
        LocalAPIServer.shared.stop()
        HotKeyManager.shared.unregisterAll()
        NotchWindowController.shared.stop()
    }

    private func terminateOlderDuplicateInstances() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where app.processIdentifier != myPID {
            app.terminate()
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit NotchBox", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBarStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchBox")
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle NotchBox (⌃⌥Space)", action: #selector(toggleNotch), keyEquivalent: "")
        menu.addItem(withTitle: "Command Palette (⌃⌥K)", action: #selector(openPalette), keyEquivalent: "k")
        menu.addItem(.separator())

        let tabsMenu = NSMenu()
        for tab in NotchTab.allCases {
            let mi = NSMenuItem(title: tab.title, action: #selector(openSpecificTab(_:)), keyEquivalent: "")
            mi.representedObject = tab.rawValue
            tabsMenu.addItem(mi)
        }
        let tabsRoot = NSMenuItem(title: "Open Notch Tab", action: nil, keyEquivalent: "")
        tabsRoot.submenu = tabsMenu
        menu.addItem(tabsRoot)

        menu.addItem(withTitle: "Start 25m Focus Timer", action: #selector(startFocus), keyEquivalent: "")
        menu.addItem(withTitle: "Capture Screen Text (OCR)", action: #selector(captureOCR), keyEquivalent: "")
        menu.addItem(withTitle: "Camera Mirror", action: #selector(openMirror), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit NotchBox", action: #selector(quitApp), keyEquivalent: "q")

        for mi in menu.items { mi.target = self }
        for mi in tabsMenu.items { mi.target = self }
        item.menu = menu
        self.statusItem = item
    }

    @objc private func toggleNotch() { NotchViewModel.shared.toggle() }
    @objc private func openPalette() { CommandPaletteController.shared.show() }
    @objc private func startFocus() { TimerStore.shared.startPomodoro() }
    @objc private func captureOCR() { CaptureManager.shared.capture(.ocrText) }
    @objc private func openMirror() { NowPlayingAndLyricsStore.shared.toggleCameraMirror() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    @objc private func openSpecificTab(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let tab = NotchTab(rawValue: raw) {
            NotchViewModel.shared.open(tab: tab, sticky: true)
        }
    }
}

@main
struct NotchBoxExecutable {
    static func main() {
        let app = NSApplication.shared
        let delegate = NotchBoxAppDelegate()
        app.delegate = delegate
        app.run()
    }
}
