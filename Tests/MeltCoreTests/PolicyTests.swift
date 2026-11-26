import Foundation
import Testing
import MeltCore

struct PolicyTests {
    @Test func testAgeIdentityAndWorkProtection() {
        var app = Observation(id: "editor", age: 2699, footprint: 600 << 20, optedIn: true)
        #expect(!(app.eligible(for: .memory)))
        app.age = 2700
        #expect(app.eligible(for: .memory))
        app.age = nil
        #expect(!(app.eligible(for: .memory)))
        app.age = 2700
        app.identityKnown = false
        #expect(!(app.eligible(for: .memory)))
        app.identityKnown = true
        app.activeWork = true
        #expect(!(app.eligible(for: .memory)))
        app.activeWork = false
        app.optedIn = false
        #expect(!(app.eligible(for: .memory)))
    }

    @Test func testRankingAndVetoes() {
        let chrome = Observation(id: "chrome", age: 4500, footprint: 900 << 20, optedIn: true)
        let editor = Observation(id: "editor", age: 4000, footprint: 700 << 20, optedIn: true)
        #expect(rank([editor, chrome], trigger: .memory).map(\.id) == ["chrome", "editor"])
        #expect(rank([chrome, editor], trigger: .memory, excluded: ["chrome"]).map(\.id) == ["editor"])
        #expect(rank([editor], trigger: .memory, snoozed: ["editor"]).isEmpty)
        #expect(rank([editor], trigger: .memory, quiet: true).isEmpty)
        var foreground = editor
        foreground.foreground = true
        #expect(rank([foreground], trigger: .memory).isEmpty)
    }

    @Test func testTwoCPUIntervals() {
        var app = Observation(id: "editor", age: 2700, footprint: nil, optedIn: true)
        app.cpu = [2, 0.5]
        #expect(!(app.eligible(for: .battery)))
        app.cpu = [1, 1]
        #expect(app.eligible(for: .battery))
    }

    @Test func testBatteryCoalescesAndInvalidates() {
        var trend = DischargeTrend()
        #expect(trend.observe(80, at: 0) == nil)
        #expect(trend.observe(80, at: 0) == nil)
        #expect(trend.observe(74, at: 1200)?.points == 6)
        #expect(trend.observe(74, at: 1200) == nil)
        #expect(trend.observe(73, at: 1440) == nil)
        trend.reset()
        #expect(trend.observe(16, at: 1500) == nil)
        #expect(trend.observe(15, at: 2700) == nil)
        #expect(trend.observe(8, at: 4601) == nil)
        trend.reset()
        #expect(trend.observe(80, at: 5000) == nil)
        #expect(trend.observe(nil, at: 5600) == nil)
        #expect(trend.observe(74, at: 6200) == nil)
    }

    @Test func testHealthyIdleAndSustainedPressureReplay() {
        var episode = PressureEpisode()
        for time in stride(from: 0.0, through: 1800, by: 60) {
            let schedule = episode.update(elevated: false, at: time, allowed: true)
            #expect(schedule == nil)
        }

        let app = Observation(id: "editor", age: 2700, footprint: 600 << 20, optedIn: true)
        let scheduled = episode.update(elevated: true, at: 1801, allowed: true)
        #expect(scheduled == 20)
        let duplicate = episode.update(elevated: true, at: 1803, allowed: true)
        #expect(duplicate == nil)
        let early = episode.confirm(elevated: true, at: 1810, allowed: true)
        #expect(!early)
        let confirmed = episode.confirm(elevated: true, at: 1821, allowed: true)
        #expect(confirmed)
        #expect(rank([app], trigger: .memory).map(\.id) == ["editor"])
        let repeatConfirmation = episode.confirm(elevated: true, at: 1841, allowed: true)
        #expect(!repeatConfirmation)
        let recovered = episode.update(elevated: false, at: 1842, allowed: true)
        #expect(recovered == nil)
        let later = episode.update(elevated: true, at: 1843, allowed: true)
        #expect(later == 20)
        let normalized = episode.update(elevated: false, at: 1844, allowed: true)
        #expect(normalized == nil)
        let canceled = episode.confirm(elevated: true, at: 1863, allowed: true)
        #expect(!canceled)
    }

    @Test func testQuietExpirationCancelsPressureWithoutBacklog() {
        let now = Date(timeIntervalSince1970: 1000)
        let end = now.addingTimeInterval(3600)
        #expect(isQuiet(until: end, now: now))
        #expect(!isQuiet(until: end, now: end))

        var episode = PressureEpisode()
        let scheduled = episode.update(elevated: true, at: 10, allowed: true)
        #expect(scheduled == 20)
        episode.cancel()
        let canceled = episode.confirm(elevated: true, at: 30, allowed: false)
        #expect(!canceled)
        let noBacklog = episode.update(elevated: true, at: 3610, allowed: true)
        #expect(noBacklog == nil)
    }

    @Test func testQuitRevalidation() {
        #expect(canQuit(expected: 10, current: 10, elapsed: 30, foreground: false, excluded: false))
        #expect(!(canQuit(expected: 10, current: 11, elapsed: 30, foreground: false, excluded: false)))
        #expect(!(canQuit(expected: 10, current: 10, elapsed: 181, foreground: false, excluded: false)))
        #expect(!(canQuit(expected: 10, current: 10, elapsed: 30, foreground: true, excluded: false)))
        #expect(!(canQuit(expected: 10, current: 10, elapsed: 30, foreground: false, excluded: true)))
    }
    @Test func testRapidForegroundRoundTripResetsHistory() {
        var history = BackgroundHistory<String>()
        history.reconcile(running: ["A", "B"], front: "A", at: 0)
        #expect(history.start(for: "B")?.baseline == true)
        history.activated("B", at: 2800)
        history.reconcile(running: ["A", "B"], front: "A", at: 2801)
        #expect(history.start(for: "B")?.at == 2801)
        #expect(history.start(for: "B")?.baseline == false)
        history.reset()
        #expect(history.start(for: "B") == nil)
    }

    @Test func testBatteryUsesQualifyingWindowAndRequiresFreshRearm() {
        var trend = DischargeTrend()
        #expect(trend.observe(80, at: 0) == nil)
        #expect(trend.observe(80, at: 900) == nil)
        #expect(trend.observe(75, at: 1800)?.points == 5)
        #expect(trend.available(at: 1800))
        #expect(!trend.available(at: 3601))
        #expect(trend.observe(77, at: 1900) == nil)
        #expect(trend.observe(69, at: 2000) == nil)
        #expect(trend.observe(69, at: 2900) == nil)
        #expect(trend.observe(74, at: 3000) == nil)
        #expect(trend.observe(68, at: 3900)?.points == 6)
    }

    @Test func testLateTerminationAndRetryAfterSaveTimeout() {
        var attempt = QuitAttempt()
        #expect(!attempt.canRetry)
        attempt.timedOut()
        #expect(attempt.canRetry)
        let firstExit = attempt.terminated()
        let repeatExit = attempt.terminated()
        #expect(firstExit)
        #expect(!repeatExit)
    }
}
