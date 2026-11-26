import AppKit
import Darwin

var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

struct AppInstance: Hashable {
    let pid: pid_t
    let launched: Date

    init(pid: pid_t, launched: Date) {
        self.pid = pid
        self.launched = launched
    }

    init?(_ app: NSRunningApplication) {
        guard let launched = app.launchDate else { return nil }
        self.init(pid: app.processIdentifier, launched: launched)
    }
}

struct ProcessReading {
    let parent: pid_t
    let started: UInt64
    let cpu: UInt64
    let footprint: UInt64
    let name: String

    static func read(_ pid: pid_t) -> Self? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard status == 0 else { return nil }
        var after = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &after, size) == size,
              info.pbi_start_tvsec == after.pbi_start_tvsec,
              info.pbi_start_tvusec == after.pbi_start_tvusec,
              info.pbi_ppid == after.pbi_ppid else { return nil }

        let name = withUnsafeBytes(of: &info.pbi_name) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return Self(parent: pid_t(info.pbi_ppid), started: usage.ri_proc_start_abstime,
                    cpu: usage.ri_user_time + usage.ri_system_time,
                    footprint: usage.ri_phys_footprint, name: name)
    }
}

struct AppReading {
    let started: UInt64
    var footprint: UInt64 = 0
    var activeWork = false
}

struct ProcessSnapshot {
    let at: TimeInterval
    let processes: [pid_t: ProcessReading]
    let owners: [pid_t: AppInstance]
    let apps: [AppInstance: AppReading]

    func cores(since prior: Self, for app: AppInstance) -> Double? {
        let elapsed = at - prior.at
        guard elapsed >= 8, elapsed <= 15,
              let previousRoot = prior.apps[app]?.started, apps[app]?.started == previousRoot else { return nil }
        var delta: Double = 0
        for (pid, owner) in owners where owner == app && prior.owners[pid] == app {
            guard let current = processes[pid], let old = prior.processes[pid],
                  current.started == old.started, current.cpu >= old.cpu else { continue }
            delta += Double(current.cpu - old.cpu)
        }
        return delta / 1_000_000_000 / elapsed
    }
}

enum ProcessSampler {
    static let buildTools: Set<String> = [
        "xcodebuild", "XCBBuildService", "SwiftBuildService", "swift-build", "swift-frontend",
        "swiftc", "clang", "clang++", "ninja", "make", "cmake", "cargo", "rustc", "gradle",
        "bazel", "msbuild", "ld", "xctest"
    ]

    static func capture(running: [NSRunningApplication]) -> ProcessSnapshot? {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 256)
        let count = pids.withUnsafeMutableBytes {
            proc_listallpids($0.baseAddress, Int32($0.count))
        }
        guard count > 0, count < pids.count else { return nil }

        var processes: [pid_t: ProcessReading] = [:]
        for pid in pids.prefix(Int(count)) where pid > 1 {
            processes[pid] = ProcessReading.read(pid)
        }

        let roots = Dictionary(running.compactMap { app -> (pid_t, AppInstance)? in
            guard app.activationPolicy == .regular,
                  let instance = AppInstance(app),
                  let live = NSRunningApplication(processIdentifier: instance.pid),
                  AppInstance(live) == instance, !live.isTerminated else { return nil }
            if let first = processes[instance.pid], ProcessReading.read(instance.pid)?.started != first.started {
                processes.removeValue(forKey: instance.pid)
                return nil
            }
            return (instance.pid, instance)
        }, uniquingKeysWith: { _, last in last })

        return group(processes, roots: roots, at: uptime)
    }

    static func group(_ processes: [pid_t: ProcessReading], roots: [pid_t: AppInstance],
                      at time: TimeInterval) -> ProcessSnapshot {
        var apps: [AppInstance: AppReading] = [:]
        var owners: [pid_t: AppInstance] = [:]
        for (pid, process) in processes {
            var child = process
            var cursor = pid
            var visited: Set<pid_t> = []
            while cursor > 1, visited.insert(cursor).inserted {
                if let app = roots[cursor] {
                    owners[pid] = app
                    apps[app, default: AppReading(started: child.started)].footprint += process.footprint
                    if pid != cursor, buildTools.contains(process.name) {
                        apps[app]?.activeWork = true
                    }
                    break
                }
                guard let parent = processes[child.parent], parent.started <= child.started else { break }
                cursor = child.parent
                child = parent
            }
        }
        return ProcessSnapshot(at: time, processes: processes, owners: owners, apps: apps)
    }
}

func userAppID(_ app: NSRunningApplication) -> String? {
    guard app.activationPolicy == .regular, !app.isTerminated,
          app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
          let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
    let path = url.resolvingSymlinksInPath().path
    let builtInUserApps: Set<String> = ["com.apple.TextEdit", "com.apple.Safari", "com.apple.Terminal",
                                       "com.apple.Preview", "com.apple.mail", "com.apple.Music",
                                       "com.apple.QuickTimePlayerX", "com.apple.MobileSMS"]
    guard path.hasSuffix(".app"),
          !path.hasPrefix("/System/") || builtInUserApps.contains(id), !path.hasPrefix("/Library/"),
          !path.hasPrefix("/usr/"), !path.hasPrefix("/bin/"), !path.hasPrefix("/sbin/") else { return nil }
    let protected = ["com.apple.finder", "com.apple.systempreferences", "com.apple.keychainaccess",
                     "com.microsoft.wdav", "com.crowdstrike", "com.sentinelone", "com.sophos",
                     "com.malwarebytes", "com.bitdefender", "com.symantec", "com.mcafee",
                     "com.jamf", "com.eset", "org.safeexambrowser", "io.tailscale"]
    let normalized = id.lowercased()
    guard !protected.contains(where: { normalized == $0 || normalized.hasPrefix($0 + ".") }) else { return nil }
    return id
}
