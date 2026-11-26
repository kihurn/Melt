import AppKit
import ServiceManagement

private final class ActionButton: NSButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .rounded
        target = self
        action = #selector(invoke)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func invoke() { handler() }
}

func actionButton(_ title: String, _ handler: @escaping () -> Void) -> NSButton {
    ActionButton(title: title, handler: handler)
}

func detail(_ text: String, weight: NSFont.Weight = .regular) -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = .systemFont(ofSize: NSFont.systemFontSize, weight: weight)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

final class MainWindowController: NSWindowController {
    private unowned let app: AppDelegate
    private let monitor: SystemMonitor
    private let cleanup: CleanupController
    private let preferences: Preferences
    private var section = Section.overview
    private var settingsStatus = ""
    private let scroll = NSScrollView()
    private let nav: NSSegmentedControl
    private let pages = Section.allCases

    init(app: AppDelegate, monitor: SystemMonitor, cleanup: CleanupController, preferences: Preferences) {
        self.app = app
        self.monitor = monitor
        self.cleanup = cleanup
        self.preferences = preferences
        nav = NSSegmentedControl(labels: Section.allCases.map(\.rawValue), trackingMode: .selectOne, target: nil, action: nil)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 500),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Melt"
        window.minSize = NSSize(width: 510, height: 370)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        nav.target = self
        nav.action = #selector(navigate)
        nav.selectedSegment = 0
        nav.setAccessibilityLabel("Melt sections")

        guard let content = window.contentView else { return }
        nav.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        content.addSubview(nav)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            nav.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            nav.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            scroll.topAnchor.constraint(equalTo: nav.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        cleanup.changed = { [weak self] in self?.render() }
    }

    required init?(coder: NSCoder) { nil }

    @objc private func navigate() { select(pages[nav.selectedSegment]) }

    func select(_ requested: Section?) {
        if let requested {
            section = requested
            if requested == .cleanup { cleanup.selectRunning(false) }
            scroll.contentView.scroll(to: .zero)
        }
        nav.selectedSegment = pages.firstIndex(of: section) ?? 0
        monitor.refresh()
        render()
    }

    func update() {
        if window?.isVisible == true && window?.isMiniaturized == false { render() }
    }

    private func render() {
        guard let window else { return }
        let document = FlippedView()
        let contents = NSStackView()
        contents.orientation = .vertical
        contents.alignment = .leading
        contents.spacing = 10
        contents.translatesAutoresizingMaskIntoConstraints = false
        let heading = detail(section.rawValue)
        heading.font = .systemFont(ofSize: 26, weight: .semibold)
        contents.addArrangedSubview(heading)
        contents.setCustomSpacing(18, after: heading)

        switch section {
        case .overview: renderOverview(in: contents)
        case .cleanup: cleanup.render(in: contents, window: window)
        case .settings: renderSettings(in: contents, window: window)
        }

        let origin = scroll.contentView.bounds.origin
        document.addSubview(contents)
        scroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            contents.topAnchor.constraint(equalTo: document.topAnchor, constant: 15),
            contents.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 28),
            contents.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -28),
            contents.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        for view in contents.arrangedSubviews {
            view.widthAnchor.constraint(lessThanOrEqualTo: contents.widthAnchor).isActive = true
        }
        window.contentView?.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(
            NSRect(origin: origin, size: scroll.contentView.bounds.size)).origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        window.recalculateKeyViewLoop()
    }

    private func renderOverview(in stack: NSStackView) {
        if let battery = monitor.battery {
            stack.addArrangedSubview(detail("Battery \(battery.percent)% · \(battery.onBattery ? "On battery" : "Connected to power")"))
        } else {
            stack.addArrangedSubview(detail("Battery reading unavailable"))
        }
        stack.addArrangedSubview(detail("Memory pressure · \(monitor.pressure?.label ?? "Unavailable")"))
        if monitor.battery?.onBattery == true {
            stack.addArrangedSubview(detail(monitor.trendAvailable ? "Battery trend available" : "Battery trend unavailable · Awaiting continuous readings"))
        }
        stack.addArrangedSubview(actionButton("Check Now") { [weak self] in self?.monitor.checkNow() })
        stack.addArrangedSubview(detail(monitor.checkStatus))
        let hasSuggestions = !monitor.currentSuggestions.isEmpty
        stack.addArrangedSubview(detail(hasSuggestions ? "Cleanup suggestions available" : "No cleanup suggestions right now"))
        stack.addArrangedSubview(actionButton("Review Cleanup") { [weak self] in self?.select(.cleanup) })

        let quiet = detail("Quiet Work Session", weight: .semibold)
        stack.addArrangedSubview(quiet)
        if preferences.quiet, let until = preferences.quietUntil {
            stack.addArrangedSubview(detail(until == .distantFuture ? "Active until ended" :
                "Active until \(until.formatted(date: .omitted, time: .shortened))"))
            stack.addArrangedSubview(actionButton("End Quiet Session") { [weak self] in self?.app.setQuiet(until: nil) })
        } else {
            stack.addArrangedSubview(detail("Pause automatic checks and prompts. Manual cleanup stays available."))
            let hour = actionButton("Quiet for One Hour") { [weak self] in
                self?.app.setQuiet(until: Date().addingTimeInterval(3600))
            }
            let indefinite = actionButton("Quiet Until Ended") { [weak self] in
                self?.app.setQuiet(until: .distantFuture)
            }
            stack.addArrangedSubview(NSStackView(views: [hour, indefinite]))
        }
    }

    private func renderSettings(in stack: NSStackView, window: NSWindow) {
        let service = SMAppService.mainApp
        let status = service.status
        let login = actionButton(status == .enabled ? "Turn Off Launch at Login" :
            status == .requiresApproval ? "Open Login Items Settings" : "Turn On Launch at Login") { [weak self] in
            do {
                switch status {
                case .enabled: try service.unregister()
                case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
                default: try service.register()
                }
                self?.settingsStatus = ""
            } catch {
                self?.settingsStatus = "Could not change launch at login. \(error.localizedDescription)"
            }
            self?.render()
        }
        let loginStatus: String
        switch status {
        case .enabled: loginStatus = "On"
        case .notRegistered: loginStatus = "Off"
        case .requiresApproval: loginStatus = "Needs approval in System Settings"
        case .notFound: loginStatus = "Unavailable"
        @unknown default: loginStatus = "Unavailable"
        }
        stack.addArrangedSubview(detail("Launch at login · \(loginStatus)", weight: .semibold))
        stack.addArrangedSubview(login)
        if !settingsStatus.isEmpty { stack.addArrangedSubview(detail(settingsStatus)) }

        renderAppSet("Excluded Apps", add: "Exclude App…", identifiers: preferences.excluded,
                     in: stack, window: window) { [weak self] id, insert in
            if insert { self?.preferences.excluded.insert(id) }
            else { self?.preferences.excluded.remove(id) }
        }
        stack.addArrangedSubview(detail("Opt in per app to allow suggestions when Melt cannot determine whether it is working. Exclusions take precedence."))
        renderAppSet("Suggestions With Unknown Work Status", add: "Opt In an App…", identifiers: preferences.optedIn,
                     in: stack, window: window) { [weak self] id, insert in
            if insert { self?.preferences.optedIn.insert(id) }
            else { self?.preferences.optedIn.remove(id) }
        }
    }

    private func renderAppSet(_ title: String, add: String, identifiers: Set<String>, in stack: NSStackView,
                              window: NSWindow, change: @escaping (String, Bool) -> Void) {
        stack.addArrangedSubview(detail(title, weight: .semibold))
        for id in identifiers.sorted() {
            let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                .map { FileManager.default.displayName(atPath: $0.path) } ?? id
            let remove = actionButton("Remove") { [weak self] in
                change(id, false)
                self?.monitor.clearSuggestions()
            }
            remove.setAccessibilityLabel("Remove \(name) from \(title)")
            stack.addArrangedSubview(NSStackView(views: [detail(name), remove]))
        }
        stack.addArrangedSubview(actionButton(add) { [weak self, weak window] in
            guard let self, let window else { return }
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.applicationBundle]
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.prompt = "Choose App"
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
                change(id, true)
                self?.monitor.clearSuggestions()
            }
        })
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
