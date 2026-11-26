import Foundation

public struct BackgroundStart {
    public let at: TimeInterval
    public let baseline: Bool
}

public struct BackgroundHistory<ID: Hashable> {
    private var foreground: ID?
    private var background: [ID: BackgroundStart] = [:]
    private var initial = true

    public init() {}

    public func start(for id: ID) -> BackgroundStart? { background[id] }

    public mutating func activated(_ id: ID, at now: TimeInterval) {
        updateFront(id, at: now)
    }

    public mutating func reconcile(running: Set<ID>, front: ID?, at now: TimeInterval) {
        updateFront(front, at: now)
        background = background.filter { running.contains($0.key) }
        for id in running where id != front && background[id] == nil {
            background[id] = BackgroundStart(at: now, baseline: initial)
        }
        initial = false
    }

    public mutating func reset() {
        foreground = nil
        background = [:]
        initial = false
    }

    private mutating func updateFront(_ next: ID?, at now: TimeInterval) {
        if let foreground, foreground != next {
            background[foreground] = BackgroundStart(at: now, baseline: false)
        }
        if let next { background.removeValue(forKey: next) }
        foreground = next
    }
}
