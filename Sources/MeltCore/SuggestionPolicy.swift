import Foundation

public enum Trigger: Equatable {
    case memory, battery, manual
}

public struct Observation {
    public let id: String
    public var age: TimeInterval?
    public var footprint: UInt64?
    public var optedIn: Bool
    public var identityKnown = true
    public var activeWork = false
    public var foreground = false
    public var cpu: [Double] = []

    public init(id: String, age: TimeInterval?, footprint: UInt64?, optedIn: Bool) {
        self.id = id
        self.age = age
        self.footprint = footprint
        self.optedIn = optedIn
    }

    public func eligible(for trigger: Trigger) -> Bool {
        guard identityKnown, !activeWork, !foreground, optedIn,
              let age, age >= 45 * 60 else { return false }
        switch trigger {
        case .memory, .manual: return (footprint ?? 0) >= 512 << 20
        case .battery: return cpu.count == 2 && cpu.allSatisfy { $0 >= 1 }
        }
    }

    func score(for trigger: Trigger) -> Double {
        switch trigger {
        case .battery: return cpu.min() ?? 0
        case .memory, .manual: return Double(footprint ?? 0)
        }
    }
}

public func rank(_ apps: [Observation], trigger: Trigger, excluded: Set<String> = [],
                 snoozed: Set<String> = [], quiet: Bool = false) -> [Observation] {
    guard !quiet || trigger == .manual else { return [] }
    return apps.filter { !excluded.contains($0.id) && !snoozed.contains($0.id) && $0.eligible(for: trigger) }
        .sorted {
            let a = $0.score(for: trigger)
            let b = $1.score(for: trigger)
            return a == b ? $0.id < $1.id : a > b
        }
}

public struct PressureEpisode {
    private var elevated = false
    private var started: TimeInterval?
    private static let confirmationDelay: TimeInterval = 20

    public init() {}

    public mutating func update(elevated: Bool, at now: TimeInterval, allowed: Bool) -> TimeInterval? {
        defer { self.elevated = elevated }
        guard elevated, allowed else {
            cancel()
            return nil
        }
        guard !self.elevated else { return nil }
        started = now
        return Self.confirmationDelay
    }

    public mutating func confirm(elevated: Bool, at now: TimeInterval, allowed: Bool) -> Bool {
        guard let started, now - started >= Self.confirmationDelay else { return false }
        cancel()
        return elevated && allowed
    }

    public mutating func cancel() { started = nil }
}

public struct DischargeReading {
    public let points: Int
    public let seconds: TimeInterval
}

public struct DischargeTrend {
    private var readings: [(at: TimeInterval, percent: Int)] = []
    private var last: TimeInterval?
    private var firedAt: TimeInterval?

    public init() {}

    public func available(at now: TimeInterval) -> Bool {
        guard let last, now >= last, now - last <= 1800 else { return false }
        return readings.contains { (900...1800).contains(last - $0.at) }
    }

    public mutating func reset() { self = Self() }

    public mutating func observe(_ percent: Int?, at now: TimeInterval) -> DischargeReading? {
        guard let percent else {
            reset()
            return nil
        }
        if let last, now < last || now - last > 1800 { reset() }
        last = now
        readings.removeAll { now - $0.at > 1800 }

        // Collapse bursts while retaining stable charge observations.
        if let prior = readings.last, now - prior.at < 30, prior.percent == percent {
            return nil
        }
        let windows = readings.filter { now - $0.at >= 900 && $0.at >= (firedAt ?? 0) }
        readings.append((now, percent))
        let qualifying = windows.first { sample in
            let loss = sample.percent - percent
            return loss >= 5 && Double(loss) * 3600 >= 15 * (now - sample.at)
        }
        if let firedAt {
            if !windows.isEmpty, qualifying == nil {
                readings.removeAll { $0.at < firedAt }
                self.firedAt = nil
            }
            return nil
        }
        guard let qualifying else { return nil }
        firedAt = now
        return DischargeReading(points: qualifying.percent - percent, seconds: now - qualifying.at)
    }
}

public func isQuiet(until: Date?, now: Date) -> Bool {
    until.map { $0 > now } ?? false
}

public func canQuit(expected: UInt64, current: UInt64?, elapsed: TimeInterval,
                    foreground: Bool, excluded: Bool) -> Bool {
    expected == current && (0...180).contains(elapsed) && !foreground && !excluded
}

public struct QuitAttempt {
    private enum State { case waiting, timedOut, exited }
    private var state = State.waiting

    public init() {}

    public var canRetry: Bool { state == .timedOut }

    public mutating func timedOut() {
        if state == .waiting { state = .timedOut }
    }

    public mutating func terminated() -> Bool {
        guard state != .exited else { return false }
        state = .exited
        return true
    }
}
