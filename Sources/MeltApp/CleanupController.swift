import AppKit

final class CleanupController: NSObject {
    private let monitor: SystemMonitor
    private let preferences: Preferences
    private let quit = QuitCoordinator()
    private(set) var showsRunning = false
    private var running: [CleanupRow] = []
    private var status = ""
    var changed: (() -> Void)?

    init(monitor: SystemMonitor, preferences: Preferences) {
        self.monitor = monitor
        self.preferences = preferences
    }

    func selectRunning(_ selected: Bool) {
        showsRunning = selected
        if selected { running = monitor.runningApps() }
        else { monitor.acknowledge() }
    }

    func render(in stack: NSStackView, window: NSWindow) {
        let selector = NSSegmentedControl(labels: ["Suggested", "Running apps"], trackingMode: .selectOne,
                                           target: self, action: #selector(changeView(_:)))
        selector.selectedSegment = showsRunning ? 1 : 0
        selector.setAccessibilityLabel("Cleanup view")
        stack.addArrangedSubview(selector)
        if showsRunning {
            stack.addArrangedSubview(actionButton("Refresh Running Apps") { [weak self] in
                self?.selectRunning(true)
                self?.changed?()
            })
        }
        if !status.isEmpty { stack.addArrangedSubview(detail(status)) }

        let rows = showsRunning ? running.filter {
            !preferences.excluded.contains($0.id) && monitor.liveApp($0) != nil
        } : monitor.currentSuggestions
        if rows.isEmpty {
            let message = showsRunning ? "No running apps available for cleanup." : "Still learning app activity"
            stack.addArrangedSubview(detail(message))
            if !showsRunning {
                stack.addArrangedSubview(detail("Suggestions need observed activity and permission to consider apps whose work status is unknown."))
                stack.addArrangedSubview(actionButton("Open Running Apps") { [weak self] in
                    self?.selectRunning(true)
                    self?.changed?()
                })
            }
        }
        for row in rows {
            stack.addArrangedSubview(detail(row.name, weight: .semibold))
            stack.addArrangedSubview(detail(readings(for: row)))
            if let reason = row.reason { stack.addArrangedSubview(detail(reason)) }
            let quitButton = actionButton("Quit \(row.name)…") { [weak self, weak window] in
                guard let window else { return }
                self?.confirm(row, manual: row.reason == nil, in: window)
            }
            quitButton.isEnabled = row.reading != nil
            var buttons: [NSView] = [quitButton]
            if !showsRunning {
                let keep = actionButton("Keep Open") { [weak self] in
                    self?.preferences.snooze(row.id)
                    self?.monitor.removeSuggestions(for: row.id)
                }
                keep.setAccessibilityLabel("Keep \(row.name) open")
                buttons.append(keep)
                let never = actionButton("Never Suggest") { [weak self] in
                    self?.preferences.excluded.insert(row.id)
                    self?.monitor.removeSuggestions(for: row.id)
                }
                never.setAccessibilityLabel("Never suggest \(row.name)")
                buttons.append(never)
            }
            stack.addArrangedSubview(NSStackView(views: buttons))
        }
    }

    @objc private func changeView(_ sender: NSSegmentedControl) {
        selectRunning(sender.selectedSegment == 1)
        changed?()
    }

    private func readings(for row: CleanupRow) -> String {
        var values: [String] = []
        if let reading = row.reading {
            let size = ByteCountFormatter.string(fromByteCount: Int64(reading.footprint), countStyle: .memory)
            values.append("Estimated footprint \(size)")
            if reading.activeWork { values.append("Build activity detected") }
        } else {
            values.append("Footprint unavailable")
        }
        if let observed = row.observed {
            let minutes = max(0, Int((row.sampledAt - observed.at) / 60))
            if observed.baseline {
                values.append("Observed in background since Melt opened (\(minutes) min)")
            } else {
                values.append("Observed in background for \(minutes) min")
            }
        } else {
            values.append("Activity history unavailable")
        }
        return values.joined(separator: " · ")
    }

    private func confirm(_ row: CleanupRow, manual: Bool, in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Quit \(row.name)?"
        alert.informativeText = "\(row.name)’s background work could be interrupted. It can ask you to save changes."
        alert.addButton(withTitle: "Cancel")
        let confirm = alert.addButton(withTitle: "Quit \(row.name)")
        confirm.hasDestructiveAction = true
        confirm.keyEquivalent = ""
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            self.quit.request(row, resolve: { self.monitor.liveApp(row) },
                              allowed: { self.monitor.quitAllowed(row, manual: manual) }) { [weak self] status in
                self?.status = status
                self?.changed?()
            }
        }
    }
}
