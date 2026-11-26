import AppKit
import CoreGraphics
import IOKit.ps
import MeltCore
import OSLog

struct Battery: Equatable {
    let percent: Int
    let onBattery: Bool

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = values[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = values[kIOPSMaxCapacityKey] as? Int, maximum > 0,
                  let state = values[kIOPSPowerSourceStateKey] as? String else { continue }
            return Self(percent: 100 * current / maximum, onBattery: state == kIOPSBatteryPowerValue)
        }
        return nil
    }
}

enum MemoryPressure: Int32 {
    case normal = 1, warning = 2, critical = 4

    static func read() -> Self? {
        var value: Int32 = 0
        var size = MemoryLayout.size(ofValue: value)
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0 else { return nil }
        return Self(rawValue: value)
    }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

struct CleanupRow {
    let instance: AppInstance
    let id: String
    let name: String
    let observed: BackgroundStart?
    let reading: AppReading?
    let sampledAt: TimeInterval
    let session: Int
    let reason: String?
}

final class SystemMonitor {
    private let preferences: Preferences
    private let workspace = NSWorkspace.shared
    private var memorySource: DispatchSourceMemoryPressure?
    private var powerSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var pressureTimer: Timer?
    private var batteryTimer: Timer?
    private var quietTimer: Timer?
    private var suggestionTimer: Timer?
    private var discharge = DischargeTrend()
    private var pressureEpisode = PressureEpisode()
    private var sleeping = false
    private var locked = false
    private var sessionActive = true
    private var history = BackgroundHistory<AppInstance>()
    private var session = 0
    private var pendingManual = false
    private var unreviewed = false
    private let log = Logger(subsystem: "app.melt.local", category: "Monitoring")

    private(set) var battery: Battery?
    private(set) var pressure: MemoryPressure?
    private(set) var suggestions: [CleanupRow] = []
    private(set) var scanCount = 0
    private(set) var promptCount = 0
    private(set) var powerEventCount = 0
    private(set) var checkStatus = "Check Now reads current app footprints."
    var changed: (() -> Void)?
    private var available: Bool { !sleeping && !locked && sessionActive }
    var trendAvailable: Bool { discharge.available(at: uptime) && battery?.onBattery == true }
    var hasUnreviewedSuggestions: Bool { unreviewed && !currentSuggestions.isEmpty && !preferences.quiet }

    var currentSuggestions: [CleanupRow] {
        let excluded = preferences.excluded
        let snoozed = preferences.snoozed
        let optedIn = preferences.optedIn
        let front = workspace.frontmostApplication?.processIdentifier
        let now = uptime
        return suggestions.filter { row in
            available && now - row.sampledAt <= 180 &&
            !excluded.contains(row.id) && !snoozed.contains(row.id) &&
            optedIn.contains(row.id) && liveApp(row) != nil && front != row.instance.pid
        }
    }

    init(preferences: Preferences) { self.preferences = preferences }

    func start() {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        locked = session?["CGSSessionScreenIsLocked"] as? Bool ?? false
        sessionActive = session?[kCGSessionOnConsoleKey as String] as? Bool ?? true
        recordRunning()
        watchWorkspace(NSWorkspace.didActivateApplicationNotification) { monitor, notice in
            let app = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            monitor.recordRunning(activated: app.flatMap(AppInstance.init))
        }
        watchWorkspace(NSWorkspace.didLaunchApplicationNotification) { monitor, _ in monitor.recordRunning() }
        watchWorkspace(NSWorkspace.didTerminateApplicationNotification) { monitor, _ in
            monitor.recordRunning()
            let count = monitor.suggestions.count
            monitor.suggestions = monitor.currentSuggestions
            if count != monitor.suggestions.count { monitor.changed?() }
        }
        watchWorkspace(NSWorkspace.willSleepNotification) { monitor, _ in monitor.sleeping = true; monitor.resetObservation() }
        watchWorkspace(NSWorkspace.didWakeNotification) { monitor, _ in monitor.sleeping = false; monitor.resetObservation() }
        watchWorkspace(NSWorkspace.sessionDidResignActiveNotification) { monitor, _ in monitor.sessionActive = false; monitor.resetObservation() }
        watchWorkspace(NSWorkspace.sessionDidBecomeActiveNotification) { monitor, _ in monitor.sessionActive = true; monitor.resetObservation() }
        for (name, isLocked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: .init(name), object: nil, queue: .main
            ) { [weak self] _ in
                self?.locked = isLocked
                self?.resetObservation()
            })
        }

        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, let flags = self.memorySource?.data else { return }
            self.observePressure(flags.contains(.critical) ? .critical : flags.contains(.warning) ? .warning : .normal)
        }
        source.resume()
        memorySource = source

        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<SystemMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.powerEventCount += 1
            monitor.observePower()
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        scheduleQuietExpiration()
        observePower()
        if let level = MemoryPressure.read() { observePressure(level) }
    }

    deinit {
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        memorySource?.cancel()
        for token in observers {
            workspace.notificationCenter.removeObserver(token)
            DistributedNotificationCenter.default().removeObserver(token)
        }
    }

    private func watchWorkspace(_ name: Notification.Name, _ handler: @escaping (SystemMonitor, Notification) -> Void) {
        observers.append(workspace.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notice in
            if let self { handler(self, notice) }
        })
    }

    func refresh() {
        battery = Battery.read()
        pressure = MemoryPressure.read() ?? (memorySource == nil ? nil : pressure)
    }

    private func recordRunning(activated: AppInstance? = nil) {
        guard available else { return }
        let now = uptime
        let current = workspace.frontmostApplication.flatMap(AppInstance.init)
        if let activated { history.activated(activated, at: now) }
        let running = Set(workspace.runningApplications.compactMap { app in
            app.activationPolicy == .regular ? AppInstance(app) : nil
        })
        history.reconcile(running: running, front: current, at: now)
        let count = suggestions.count
        suggestions.removeAll { $0.instance == current || $0.instance == activated }
        if count != suggestions.count { changed?() }
    }

    private func resetObservation() {
        pressureTimer?.invalidate()
        batteryTimer?.invalidate()
        pressureEpisode = PressureEpisode()
        discharge.reset()
        session += 1
        history.reset()
        clearSuggestions()
        recordRunning()
        observePower()
        if let level = MemoryPressure.read() { observePressure(level) }
    }

    func quietChanged() {
        pressureTimer?.invalidate()
        pressureEpisode.cancel()
        batteryTimer?.invalidate()
        discharge.reset()
        clearSuggestions()
        scheduleQuietExpiration()
        changed?()
    }

    private func scheduleQuietExpiration() {
        quietTimer?.invalidate()
        guard let end = preferences.quietUntil, end != .distantFuture, end > Date() else { return }
        quietTimer = schedule(after: end.timeIntervalSinceNow) { [weak self] in self?.quietChanged() }
    }

    private func schedule(after seconds: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer.scheduledTimer(withTimeInterval: max(0, seconds), repeats: false) { _ in action() }
        timer.tolerance = min(0.5, seconds / 10)
        return timer
    }

    private func observePressure(_ level: MemoryPressure) {
        pressure = level
        let delay = pressureEpisode.update(elevated: level != .normal, at: uptime,
                                           allowed: available && !preferences.quiet)
        if level == .normal { pressureTimer?.invalidate() }
        if let delay {
            pressureTimer = schedule(after: delay) { [weak self] in
                guard let self, let verified = MemoryPressure.read() else { return }
                self.pressure = verified
                if self.pressureEpisode.confirm(elevated: verified != .normal, at: uptime,
                                                allowed: self.available && !self.preferences.quiet) {
                    self.publish(self.rows(trigger: .memory), unsolicited: true)
                } else {
                    self.changed?()
                }
            }
        }
        changed?()
    }

    private func observePower() {
        let oldBattery = battery
        let oldAvailability = trendAvailable
        battery = Battery.read()
        guard available, !preferences.quiet, let battery, battery.onBattery else {
            batteryTimer?.invalidate()
            discharge.reset()
            if oldBattery != battery || oldAvailability != trendAvailable { changed?() }
            return
        }
        if let trend = discharge.observe(battery.percent, at: uptime) { sampleBattery(trend) }
        if oldBattery != battery || oldAvailability != trendAvailable { changed?() }
    }

    private func sampleBattery(_ trend: DischargeReading) {
        guard batteryTimer?.isValid != true, let initial = capture() else { return }
        batteryTimer = schedule(after: 10) { [weak self] in
            guard let self, self.canSampleBattery, let middle = self.capture() else { return }
            self.batteryTimer = self.schedule(after: 10) { [weak self] in
                guard let self, self.canSampleBattery, let end = self.capture() else { return }
                self.publish(self.rows(trigger: .battery, snapshots: [initial, middle, end], discharge: trend),
                             unsolicited: true)
            }
        }
    }

    private var canSampleBattery: Bool {
        available && !preferences.quiet && Battery.read()?.onBattery == true
    }

    private func capture() -> ProcessSnapshot? {
        scanCount += 1
        log.notice("Process scan \(self.scanCount, privacy: .public)")
        return ProcessSampler.capture(running: workspace.runningApplications)
    }

    func checkNow() {
        refresh()
        guard !pendingManual else { return }
        pendingManual = true
        checkStatus = "Checking app readings…"
        changed?()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingManual = false
            guard self.available, let snapshot = self.capture() else {
                self.checkStatus = "App readings unavailable."
                self.changed?()
                return
            }
            self.checkStatus = "Check complete. Open Cleanup to review app readings."
            self.publish(self.rows(trigger: .manual, snapshots: [snapshot]), unsolicited: false)
        }
    }

    func runningApps() -> [CleanupRow] { rows(trigger: nil) }

    private func rows(trigger: Trigger?, snapshots: [ProcessSnapshot] = [], discharge: DischargeReading? = nil) -> [CleanupRow] {
        guard available else { return [] }
        let snapshot = snapshots.last ?? capture()
        let now = snapshot?.at ?? uptime
        let front = workspace.frontmostApplication?.processIdentifier
        let exclusions = preferences.excluded
        let optIns = preferences.optedIn
        let snoozes = preferences.snoozed
        var candidates: [(row: CleanupRow, score: Double)] = []
        for app in workspace.runningApplications {
            guard let id = userAppID(app), !exclusions.contains(id), let instance = AppInstance(app) else { continue }
            let reading = snapshot?.apps[instance]
            let observed = history.start(for: instance)
            var score = Double(reading?.footprint ?? 0)
            var reason: String?
            if let trigger {
                guard !snoozes.contains(id) else { continue }
                var observation = Observation(id: id, age: observed.map { now - $0.at },
                                              footprint: reading?.footprint, optedIn: optIns.contains(id))
                observation.identityKnown = reading != nil
                observation.activeWork = reading?.activeWork == true || snapshots.contains { $0.apps[instance]?.activeWork == true }
                observation.foreground = front == instance.pid
                if snapshots.count == 3 {
                    observation.cpu = [snapshots[1].cores(since: snapshots[0], for: instance),
                                       snapshots[2].cores(since: snapshots[1], for: instance)].compactMap { $0 }
                }
                guard !rank([observation], trigger: trigger, quiet: preferences.quiet).isEmpty else { continue }
                switch trigger {
                case .memory: reason = "Memory pressure was elevated in two checks."
                case .manual: reason = "Check Now found a large estimated footprint."
                case .battery:
                    guard let discharge, let cores = observation.cpu.min() else { continue }
                    score = cores
                    let usage = cores.formatted(.number.precision(.fractionLength(1)))
                    reason = "Battery fell \(discharge.points) percentage points over \(Int(discharge.seconds / 60)) min. This app averaged at least \(usage) CPU cores in both checks. CPU use is an energy proxy."
                }
            }
            let row = CleanupRow(instance: instance, id: id, name: app.localizedName ?? id,
                                 observed: observed, reading: reading, sampledAt: now, session: session, reason: reason)
            candidates.append((row, score))
        }
        return candidates.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.row.name != $1.row.name { return $0.row.name < $1.row.name }
            return $0.row.instance.pid < $1.row.instance.pid
        }.map(\.row)
    }

    func liveApp(_ row: CleanupRow) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: row.instance.pid),
              AppInstance(app) == row.instance, userAppID(app) == row.id else { return nil }
        return app
    }

    func quitAllowed(_ row: CleanupRow, manual: Bool) -> Bool {
        guard available, row.session == session, !preferences.excluded.contains(row.id) else { return false }
        if manual { return true }
        guard currentSuggestions.contains(where: { $0.instance == row.instance && $0.sampledAt == row.sampledAt }),
              let latest = capture()?.apps[row.instance], latest.started == row.reading?.started else { return false }
        return !latest.activeWork
    }

    private func publish(_ rows: [CleanupRow], unsolicited: Bool) {
        suggestionTimer?.invalidate()
        suggestions = rows
        if !rows.isEmpty {
            suggestionTimer = schedule(after: 180) { [weak self] in self?.clearSuggestions() }
        }
        unreviewed = unsolicited && !rows.isEmpty
        if unreviewed {
            promptCount += 1
            log.notice("Automatic suggestion badge \(self.promptCount, privacy: .public)")
        }
        changed?()
    }

    func acknowledge() {
        guard unreviewed else { return }
        unreviewed = false
        changed?()
    }

    func removeSuggestions(for id: String) {
        suggestions.removeAll { $0.id == id }
        changed?()
    }

    func logSummary() {
        log.notice("Session ended. Process scans: \(self.scanCount, privacy: .public). Automatic prompts: \(self.promptCount, privacy: .public). Power events: \(self.powerEventCount, privacy: .public).")
    }

    func clearSuggestions() {
        suggestionTimer?.invalidate()
        suggestions = []
        unreviewed = false
        changed?()
    }
}
