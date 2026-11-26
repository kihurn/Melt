import Foundation
import Testing
@testable import MeltApp

struct ProcessSamplerTests {
    private let editor = AppInstance(pid: 100, launched: Date(timeIntervalSince1970: 1))
    private let separate = AppInstance(pid: 200, launched: Date(timeIntervalSince1970: 2))

    private func process(_ parent: Int32, start: UInt64, cpu: UInt64 = 0,
                         footprint: UInt64 = 10, name: String = "helper") -> ProcessReading {
        ProcessReading(parent: parent, started: start, cpu: cpu, footprint: footprint, name: name)
    }

    @Test func nearestAppAncestorAndBuildVeto() {
        let readings: [Int32: ProcessReading] = [
            100: process(1, start: 10),
            200: process(100, start: 20),
            201: process(200, start: 21, name: "swift-frontend"),
            300: process(100, start: 5), // Parent PID had been reused.
            400: process(499, start: 40)
        ]
        let snapshot = ProcessSampler.group(readings, roots: [100: editor, 200: separate], at: 0)
        #expect(snapshot.apps[editor]?.footprint == 10)
        #expect(snapshot.apps[separate]?.footprint == 20)
        #expect(snapshot.apps[editor]?.activeWork == false)
        #expect(snapshot.apps[separate]?.activeWork == true)
        #expect(snapshot.owners[300] == nil)
        #expect(snapshot.owners[400] == nil)
    }

    @Test func calculatesOnlyContinuousCPUAndNeverUsesReusedPID() {
        let roots = [editor.pid: editor]
        let a = ProcessSampler.group([
            100: process(1, start: 1, cpu: 3_000_000_000),
            101: process(100, start: 2, cpu: 0)
        ], roots: roots, at: 0)
        let b = ProcessSampler.group([
            100: process(1, start: 1, cpu: 13_000_000_000),
            101: process(100, start: 3, cpu: 50_000_000_000)
        ], roots: roots, at: 10)
        let c = ProcessSampler.group([100: process(1, start: 9, cpu: 100_000_000_000)], roots: roots, at: 20)
        #expect(b.cores(since: a, for: editor) == 1)
        #expect(c.cores(since: b, for: editor) == nil)
    }
}
