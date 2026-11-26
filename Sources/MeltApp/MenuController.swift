import AppKit

final class MenuController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private unowned let app: AppDelegate
    private let monitor: SystemMonitor
    private let preferences: Preferences

    init(app: AppDelegate, monitor: SystemMonitor, preferences: Preferences) {
        self.app = app
        self.monitor = monitor
        self.preferences = preferences
        super.init()
        item.button?.image = NSImage(systemSymbolName: "drop", accessibilityDescription: "Melt")
        item.button?.toolTip = "Melt"
        item.button?.imagePosition = .imageLeft
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func updateBadge() {
        let pending = monitor.hasUnreviewedSuggestions
        item.button?.title = pending ? "•" : ""
        item.button?.setAccessibilityLabel(pending ? "Melt, cleanup suggestions available" : "Melt")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        monitor.refresh()
        menu.removeAllItems()
        add("Open Melt", #selector(open), to: menu)
        add("Review Suggestions", #selector(review), to: menu)
        add(preferences.quiet ? "End Quiet Session" : "Quiet for One Hour", #selector(quiet), to: menu)
        add("Settings…", #selector(settings), to: menu)
        menu.addItem(.separator())
        add("Quit Melt", #selector(quit), to: menu)
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu) {
        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }

    @objc private func open() { app.showWindow(section: .overview) }
    @objc private func review() { app.showWindow(section: .cleanup) }
    @objc private func settings() { app.showWindow(section: .settings) }
    @objc private func quiet() { app.setQuiet(until: preferences.quiet ? nil : Date().addingTimeInterval(3600)) }
    @objc private func quit() { NSApp.terminate(nil) }
}
