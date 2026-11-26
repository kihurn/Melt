import AppKit

enum Section: String, CaseIterable {
    case overview = "Overview"
    case cleanup = "Cleanup"
    case settings = "Settings"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private lazy var monitor = SystemMonitor(preferences: preferences)
    private lazy var cleanup = CleanupController(monitor: monitor, preferences: preferences)
    private lazy var window = MainWindowController(app: self, monitor: monitor, cleanup: cleanup, preferences: preferences)
    private lazy var statusMenu = MenuController(app: self, monitor: monitor, preferences: preferences)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let holder = NSMenuItem()
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Melt", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        holder.submenu = menu
        mainMenu.addItem(holder)
        let windowHolder = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowHolder.submenu = windowMenu
        mainMenu.addItem(windowHolder)
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu

        monitor.changed = { [weak self] in
            self?.statusMenu.updateBadge()
            self?.window.update()
        }
        _ = statusMenu
        monitor.start()
        if CommandLine.arguments.contains("--measure-closed-window") {
            // Load the normal window and controller while leaving the current app in front.
            window.select(.overview)
            window.window?.close()
        } else {
            showWindow(section: .overview)
        }
    }

    func showWindow(section: Section? = nil) {
        monitor.refresh()
        window.select(section)
        if window.window?.isMiniaturized == true { window.window?.deminiaturize(nil) }
        NSApp.activate()
        window.showWindow(nil)
        window.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettings() { showWindow(section: .settings) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { monitor.logSummary() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func setQuiet(until: Date?) {
        preferences.quietUntil = until
        monitor.quietChanged()
    }
}
