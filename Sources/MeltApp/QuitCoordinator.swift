import AppKit
import MeltCore

final class QuitCoordinator {
    private struct Pending {
        let id = UUID()
        let observer: NSObjectProtocol
        var attempt = QuitAttempt()
    }

    private var pending: [AppInstance: Pending] = [:]

    func request(_ row: CleanupRow, resolve: () -> NSRunningApplication?,
                 allowed: () -> Bool, report: @escaping (String) -> Void) {
        if let request = pending[row.instance], !request.attempt.canRetry {
            report("A quit request for \(row.name) is already pending.")
            return
        }
        guard allowed(), let live = resolve(), let expected = row.reading?.started,
              canQuit(expected: expected, current: ProcessReading.read(row.instance.pid)?.started,
                      elapsed: uptime - row.sampledAt, foreground: live.isActive ||
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == row.instance.pid,
                      excluded: false),
              let exact = resolve(), !exact.isActive else {
            report("\(row.name) changed or its reading expired. Refresh Cleanup and try again.")
            return
        }

        finish(row.instance)
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                          object: nil, queue: .main) { [weak self] notice in
            guard let self, let exited = notice.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  exited == exact || AppInstance(exited) == row.instance,
                  self.pending[row.instance]?.attempt.terminated() == true else { return }
            self.finish(row.instance)
            report("\(row.name) quit.")
        }
        let request = Pending(observer: observer)
        pending[row.instance] = request
        guard exact.terminate() else {
            finish(row.instance)
            report(exact.isTerminated ? "\(row.name) quit." : "macOS could not ask \(row.name) to quit.")
            return
        }
        report("Asked \(row.name) to quit.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.pending[row.instance]?.id == request.id else { return }
            if exact.isTerminated {
                self.finish(row.instance)
                report("\(row.name) quit.")
            } else {
                self.pending[row.instance]?.attempt.timedOut()
                report("\(row.name) is still open. Check the app for a save dialog.")
            }
        }
    }

    private func finish(_ instance: AppInstance) {
        if let request = pending.removeValue(forKey: instance) {
            NSWorkspace.shared.notificationCenter.removeObserver(request.observer)
        }
    }

    deinit {
        for request in pending.values {
            NSWorkspace.shared.notificationCenter.removeObserver(request.observer)
        }
    }
}
