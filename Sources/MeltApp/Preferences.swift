import Foundation
import MeltCore

final class Preferences {
    private let store = UserDefaults.standard
    private var snoozes: [String: TimeInterval] = [:]

    var excluded: Set<String> {
        get { Set(store.stringArray(forKey: "ExcludedApps") ?? []) }
        set { store.set(newValue.sorted(), forKey: "ExcludedApps") }
    }

    var optedIn: Set<String> {
        get { Set(store.stringArray(forKey: "UnknownWorkOptIns") ?? []) }
        set { store.set(newValue.sorted(), forKey: "UnknownWorkOptIns") }
    }

    var quietUntil: Date? {
        get { store.object(forKey: "QuietUntil") as? Date }
        set { store.set(newValue, forKey: "QuietUntil") }
    }

    var quiet: Bool { isQuiet(until: quietUntil, now: Date()) }

    func snooze(_ id: String) { snoozes[id] = uptime + 3600 }

    var snoozed: Set<String> {
        snoozes = snoozes.filter { $0.value > uptime }
        return Set(snoozes.keys)
    }
}
