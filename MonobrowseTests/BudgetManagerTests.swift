import Foundation
import os
import XCTest
@testable import Monobrowse

private final class MockCloudKitLedgerSync: CloudKitLedgerSyncing {
    private struct State: Sendable {
        var remoteLedger: DailyLedger?
        var pushedLedgers: [DailyLedger] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(remoteLedger: DailyLedger? = nil) {
        self.state = OSAllocatedUnfairLock(initialState: State(remoteLedger: remoteLedger))
    }

    var remoteLedger: DailyLedger? {
        get { state.withLock { $0.remoteLedger } }
        set { state.withLock { $0.remoteLedger = newValue } }
    }

    var pushedLedgers: [DailyLedger] {
        state.withLock { $0.pushedLedgers }
    }

    func fetchLedger() async -> DailyLedger? {
        state.withLock { $0.remoteLedger }
    }

    func pushLedger(_ ledger: DailyLedger) async {
        state.withLock {
            $0.remoteLedger = ledger
            $0.pushedLedgers.append(ledger)
        }
    }
}

@MainActor
final class BudgetManagerTests: XCTestCase {
    private let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0,
        second: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return utcCalendar.date(from: components)!
    }

    // MARK: - 4:00 AM Reset Boundary

    func testDateKeyBoundaryAt4AM() {
        let beforeReset = makeDate(year: 2026, month: 4, day: 12, hour: 3, minute: 59, second: 59)
        let atReset = makeDate(year: 2026, month: 4, day: 12, hour: 4, minute: 0, second: 0)
        let midDay = makeDate(year: 2026, month: 4, day: 12, hour: 15, minute: 30, second: 0)

        XCTAssertEqual(
            DailyDateKeyCalculator.dateKey(for: beforeReset, calendar: utcCalendar, resetHour: 4),
            "2026-04-11"
        )
        XCTAssertEqual(
            DailyDateKeyCalculator.dateKey(for: atReset, calendar: utcCalendar, resetHour: 4),
            "2026-04-12"
        )
        XCTAssertEqual(
            DailyDateKeyCalculator.dateKey(for: midDay, calendar: utcCalendar, resetHour: 4),
            "2026-04-12"
        )
    }

    func testNextResetDateCalculation() {
        let beforeReset = makeDate(year: 2026, month: 4, day: 12, hour: 3, minute: 59, second: 59)
        let expectedSameDayReset = makeDate(year: 2026, month: 4, day: 12, hour: 4, minute: 0, second: 0)
        XCTAssertEqual(
            DailyDateKeyCalculator.nextResetDate(after: beforeReset, calendar: utcCalendar, resetHour: 4),
            expectedSameDayReset
        )

        let atReset = makeDate(year: 2026, month: 4, day: 12, hour: 4, minute: 0, second: 0)
        let expectedNextDayReset = makeDate(year: 2026, month: 4, day: 13, hour: 4, minute: 0, second: 0)
        XCTAssertEqual(
            DailyDateKeyCalculator.nextResetDate(after: atReset, calendar: utcCalendar, resetHour: 4),
            expectedNextDayReset
        )
    }

    func testDailyResetAcross4AMBoundary() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 3, minute: 50, second: 0)
        var uptime: TimeInterval = 1_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertEqual(manager.ledger.dateKey, "2026-04-11")
        XCTAssertTrue(manager.startSession())
        uptime += 120
        now = now.addingTimeInterval(120)
        manager.tick()
        manager.endSession()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_080)

        // Advance to 03:59:59 — still same rollover day, must NOT reset.
        now = makeDate(year: 2026, month: 4, day: 12, hour: 3, minute: 59, second: 59)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-11")
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_080)

        // Advance to 04:00:00 — crosses boundary, must reset to full 1,200s.
        now = makeDate(year: 2026, month: 4, day: 12, hour: 4, minute: 0, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-12")
        XCTAssertEqual(manager.dailyRemainingSeconds, MonobrowseConstants.dailyBudgetSeconds)
    }

    // MARK: - Anti-Clock-Spoofing & Monotonic Uptime

    func testBackwardClockSpoofingDoesNotResetBudget() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 18, minute: 0, second: 0)
        var uptime: TimeInterval = 5_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertTrue(manager.startSession())
        uptime += 200
        now = now.addingTimeInterval(200)
        manager.tick()
        manager.endSession()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_000)

        // User sets clock back to previous day.
        now = makeDate(year: 2026, month: 4, day: 11, hour: 10, minute: 0, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-12")
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_000)

        // User sets clock to 03:59 on 2026-04-12 and lets it roll over to 04:01 on 2026-04-12.
        now = makeDate(year: 2026, month: 4, day: 12, hour: 3, minute: 59, second: 0)
        manager.refreshDailyResetIfNeeded()
        now = makeDate(year: 2026, month: 4, day: 12, hour: 4, minute: 1, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-12")
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_000)

        // Only advancing past the true next 4:00 AM (2026-04-13 04:00) resets the budget.
        now = makeDate(year: 2026, month: 4, day: 13, hour: 4, minute: 0, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-13")
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_200)
    }

    func testMonotonicUptimeTrackingAndRebootAnomalyClamping() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 10, minute: 0, second: 0)
        var uptime: TimeInterval = 2_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertTrue(manager.startSession())

        // Wall-clock jumps backwards by 2 hours while uptime moves forward 45 seconds.
        now = now.addingTimeInterval(-7_200)
        uptime += 45
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_155)
        XCTAssertEqual(manager.sessionRemainingSeconds, 255)

        // Sub-second fractional accumulation: 0.4 + 0.4 + 0.4 = 1.2s -> 1 whole second billed.
        uptime += 0.4
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_155)
        uptime += 0.4
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_155)
        uptime += 0.4
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_154)

        // Simulated reboot anomaly where uptime drops below previous value: delta clamped to 0.
        uptime = 10
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_154)
        XCTAssertEqual(manager.sessionRemainingSeconds, 254)

        // Subsequent positive uptime resumes counting normally.
        uptime += 10
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_144)
        XCTAssertEqual(manager.sessionRemainingSeconds, 244)
    }

    // MARK: - 5-Minute Auto-Close & Warning Milestones

    func testFiveMinuteAutoCloseAndWarningMilestones() {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 12, minute: 0, second: 0)
        var uptime: TimeInterval = 1_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        var sessionExpiredCount = 0
        var dailyExhaustedCount = 0
        manager.onSessionExpired = { sessionExpiredCount += 1 }
        manager.onDailyBudgetExhausted = { dailyExhaustedCount += 1 }

        XCTAssertTrue(manager.startSession())
        XCTAssertEqual(manager.warningLevel, .none)

        // 239s elapsed -> 61s remaining: still .none
        uptime += 239
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 61)
        XCTAssertEqual(manager.warningLevel, .none)

        // 240s elapsed -> 60s remaining: .oneMinuteLeft
        uptime += 1
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 60)
        XCTAssertEqual(manager.warningLevel, .oneMinuteLeft)
        XCTAssertEqual(manager.warningLevel.bannerText, "Closing in 1m")

        // 270s elapsed (4:30) -> 30s remaining: .thirtySecondsLeft
        uptime += 30
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 30)
        XCTAssertEqual(manager.warningLevel, .thirtySecondsLeft)
        XCTAssertEqual(manager.warningLevel.bannerText, "Closing in 30s")

        // 290s elapsed (4:50) -> 10s remaining: .tenSecondsLeft
        uptime += 20
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 10)
        XCTAssertEqual(manager.warningLevel, .tenSecondsLeft)
        XCTAssertEqual(manager.warningLevel.bannerText, "Closing in 10s")

        // 300s elapsed (5:00) -> session auto-closes
        uptime += 10
        manager.tick()
        XCTAssertEqual(sessionExpiredCount, 1)
        XCTAssertEqual(dailyExhaustedCount, 0)
        XCTAssertFalse(manager.isSessionActive)
        XCTAssertEqual(manager.warningLevel, .none)
        XCTAssertEqual(manager.dailyRemainingSeconds, 900)
    }

    // MARK: - Active-Only Counting

    func testActiveOnlyCountingDoesNotDeductWhenIdleOrBackgrounded() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 12, minute: 0, second: 0)
        var uptime: TimeInterval = 500
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        // Idle on Home/QR screen for 10 minutes -> 0s deducted.
        uptime += 600
        now = now.addingTimeInterval(600)
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_200)

        // Active browsing for 30s -> 30s deducted.
        XCTAssertTrue(manager.startSession())
        uptime += 30
        now = now.addingTimeInterval(30)
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_170)

        // End session and wait 5 minutes -> 0 additional seconds deducted.
        manager.endSession()
        uptime += 300
        now = now.addingTimeInterval(300)
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_170)
    }

    func testReturningHomePreservesPausedSessionTimerUntilExpiryOrDailyReset() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 15, minute: 0, second: 0)
        var uptime: TimeInterval = 2_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        var sessionExpiredCount = 0
        manager.onSessionExpired = { sessionExpiredCount += 1 }

        // Browse for 90s -> 210s remaining in session.
        XCTAssertTrue(manager.startSession())
        uptime += 90
        now = now.addingTimeInterval(90)
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 210)
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_110)

        // Tap Close (return to in-app Home): session pauses at 210s and does NOT reset to 300s.
        manager.endSession()
        XCTAssertFalse(manager.isSessionActive)
        XCTAssertEqual(manager.sessionRemainingSeconds, 210)
        XCTAssertEqual(manager.warningLevel, .none)

        // Sitting on Home for 2 minutes does not tick down either timer.
        uptime += 120
        now = now.addingTimeInterval(120)
        manager.tick()
        XCTAssertEqual(manager.sessionRemainingSeconds, 210)
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_110)

        // Open another URL from Home: resumes at 210s instead of restarting at 300s.
        XCTAssertTrue(manager.startSession())
        XCTAssertEqual(manager.sessionRemainingSeconds, 210)

        // Finish the remaining 210s -> 5-minute auto-close triggers and resets session to 300s.
        uptime += 210
        now = now.addingTimeInterval(210)
        manager.tick()
        XCTAssertEqual(sessionExpiredCount, 1)
        XCTAssertFalse(manager.isSessionActive)
        XCTAssertEqual(manager.sessionRemainingSeconds, 300)
        XCTAssertEqual(manager.dailyRemainingSeconds, 900)

        // Start another partial session (50s used -> 250s left), return Home, then cross 4:00 AM reset.
        XCTAssertTrue(manager.startSession())
        uptime += 50
        now = now.addingTimeInterval(50)
        manager.tick()
        manager.endSession()
        XCTAssertEqual(manager.sessionRemainingSeconds, 250)

        now = makeDate(year: 2026, month: 4, day: 13, hour: 4, minute: 0, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.sessionRemainingSeconds, 300)
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_200)
    }

    // MARK: - 2FA Background Grace Window

    func testBackgroundGraceWindowUnder30sAndUpTo60sPreservesSession() {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 14, minute: 0, second: 0)
        var uptime: TimeInterval = 1_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertTrue(manager.startSession())
        uptime += 20
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_180)
        XCTAssertEqual(manager.sessionRemainingSeconds, 280)

        // Switch to 2FA authenticator app for 25 seconds (< 30s).
        manager.handleAppDidEnterBackground()
        uptime += 25
        // Ticks while backgrounded must be ignored.
        manager.tick()
        let shouldWipeShort = manager.handleAppWillEnterForeground()

        XCTAssertFalse(shouldWipeShort)
        XCTAssertTrue(manager.isSessionActive)
        // Background duration must not be billed.
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_180)
        XCTAssertEqual(manager.sessionRemainingSeconds, 280)

        // Active browsing resumes normally for 10s.
        uptime += 10
        manager.tick()
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_170)
        XCTAssertEqual(manager.sessionRemainingSeconds, 270)

        // Exactly 60 seconds in background is still preserved (only > 60s wipes).
        manager.handleAppDidEnterBackground()
        uptime += 60
        let shouldWipeAt60 = manager.handleAppWillEnterForeground()
        XCTAssertFalse(shouldWipeAt60)
        XCTAssertTrue(manager.isSessionActive)
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_170)
    }

    func testBackgroundOver60sWipesSessionAndPreservesOriginalTimestampAcrossDuplicateCallbacks() {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 14, minute: 0, second: 0)
        var uptime: TimeInterval = 1_000
        let store = InMemoryLedgerStore()

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertTrue(manager.startSession())
        uptime += 15
        manager.tick()

        // Simulate SwiftUI .inactive followed 20s later by .background, then 45s more (65s total > 60s).
        manager.handleAppDidEnterBackground()
        uptime += 20
        manager.handleAppDidEnterBackground()
        uptime += 45

        let shouldWipe = manager.handleAppWillEnterForeground()
        XCTAssertTrue(shouldWipe)
        XCTAssertFalse(manager.isSessionActive)
        // Only the 15 active foreground seconds were billed.
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_185)
    }

    // MARK: - Hard Lockout & Paid Override

    func testHardLockoutAtZeroAndPaidOverrideDoesNotRollOverPast4AM() {
        var now = makeDate(year: 2026, month: 4, day: 12, hour: 21, minute: 0, second: 0)
        var uptime: TimeInterval = 10_000
        let initialLedger = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 1_190,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: now,
            lastSystemUptime: uptime
        )
        let store = InMemoryLedgerStore(initialLedger: initialLedger)

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        var sessionExpiredCount = 0
        var dailyExhaustedCount = 0
        manager.onSessionExpired = { sessionExpiredCount += 1 }
        manager.onDailyBudgetExhausted = { dailyExhaustedCount += 1 }

        XCTAssertEqual(manager.dailyRemainingSeconds, 10)
        XCTAssertFalse(manager.isLockedOut)
        XCTAssertTrue(manager.startSession())
        XCTAssertEqual(manager.warningLevel, .tenSecondsLeft)

        uptime += 10
        now = now.addingTimeInterval(10)
        manager.tick()

        XCTAssertTrue(manager.isLockedOut)
        XCTAssertEqual(manager.dailyRemainingSeconds, 0)
        XCTAssertFalse(manager.isSessionActive)
        XCTAssertEqual(dailyExhaustedCount, 1)
        XCTAssertEqual(sessionExpiredCount, 0)
        XCTAssertFalse(manager.startSession())

        // Paid override grants +600s (10 minutes) for today and unlocks browsing.
        manager.creditPaidOverride()
        XCTAssertFalse(manager.isLockedOut)
        XCTAssertEqual(manager.dailyRemainingSeconds, 600)
        XCTAssertEqual(manager.overridesUsedToday, 1)
        XCTAssertTrue(manager.startSession())

        // Use 100s of the override, leaving 500s unused.
        uptime += 100
        now = now.addingTimeInterval(100)
        manager.tick()
        manager.endSession()
        XCTAssertEqual(manager.dailyRemainingSeconds, 500)

        // Advance past 4:00 AM next day — unused override bonus must NOT roll over.
        now = makeDate(year: 2026, month: 4, day: 13, hour: 4, minute: 0, second: 0)
        manager.refreshDailyResetIfNeeded()
        XCTAssertEqual(manager.ledger.dateKey, "2026-04-13")
        XCTAssertEqual(manager.dailyRemainingSeconds, 1_200)
        XCTAssertEqual(manager.overridesUsedToday, 0)
        XCTAssertEqual(manager.ledger.bonusSecondsPurchased, 0)
    }

    func testDebugLockedOutLaunchArgumentForcesLockoutWithoutPoisoningStore() {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 12, minute: 0, second: 0)
        let existing = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 100,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: now,
            lastSystemUptime: 500
        )
        let store = InMemoryLedgerStore(initialLedger: existing)

        let manager = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { 500 },
            autoStartTicker: false,
            launchArguments: [BudgetManager.debugLockedOutArgument]
        )

        #if DEBUG
        XCTAssertTrue(manager.isLockedOut)
        XCTAssertEqual(manager.dailyRemainingSeconds, 0)
        // Stored ledger must remain intact for normal non-debug launches.
        XCTAssertEqual(store.load()?.secondsUsed, 100)
        #endif
    }

    // MARK: - Persistence & Monotonic CloudKit Merge

    func testLedgerMonotonicMergeRules() {
        let t1 = makeDate(year: 2026, month: 4, day: 12, hour: 10, minute: 0, second: 0)
        let t2 = makeDate(year: 2026, month: 4, day: 12, hour: 11, minute: 0, second: 0)

        let local = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 300,
            bonusSecondsPurchased: 600,
            overrideCount: 1,
            lastRecordedDate: t1,
            lastSystemUptime: 9_000
        )
        let remoteHigherUsage = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 750,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: t2,
            lastSystemUptime: 1_200
        )

        let mergedSameDay = DailyLedger.merge(local: local, remote: remoteHigherUsage)
        XCTAssertEqual(mergedSameDay.dateKey, "2026-04-12")
        XCTAssertEqual(mergedSameDay.secondsUsed, 750)
        XCTAssertEqual(mergedSameDay.bonusSecondsPurchased, 600)
        XCTAssertEqual(mergedSameDay.overrideCount, 1)
        XCTAssertEqual(mergedSameDay.lastRecordedDate, t2)
        XCTAssertEqual(mergedSameDay.lastSystemUptime, 9_000)

        let remoteNewerDay = DailyLedger(
            dateKey: "2026-04-13",
            secondsUsed: 50,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: makeDate(year: 2026, month: 4, day: 13, hour: 5, minute: 0, second: 0),
            lastSystemUptime: 500
        )
        let mergedNewerDay = DailyLedger.merge(local: local, remote: remoteNewerDay)
        XCTAssertEqual(mergedNewerDay.dateKey, "2026-04-13")
        XCTAssertEqual(mergedNewerDay.secondsUsed, 50)
    }

    func testCloudKitSyncMergesHigherRemoteUsageAndTriggersLockout() async {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 15, minute: 0, second: 0)
        let store = InMemoryLedgerStore()
        let remoteExhausted = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 1_200,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: now,
            lastSystemUptime: 2_000
        )
        let mockSync = MockCloudKitLedgerSync(remoteLedger: remoteExhausted)

        let manager = BudgetManager(
            store: store,
            cloudSync: mockSync,
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { 1_000 },
            autoStartTicker: false,
            launchArguments: []
        )

        var exhaustedFired = false
        manager.onDailyBudgetExhausted = { exhaustedFired = true }

        XCTAssertTrue(manager.startSession())
        await manager.syncWithCloudKit()

        XCTAssertTrue(manager.isLockedOut)
        XCTAssertFalse(manager.isSessionActive)
        XCTAssertTrue(exhaustedFired)
        XCTAssertEqual(store.load()?.secondsUsed, 1_200)
    }

    func testKeychainLedgerStoreRoundTrip() {
        let uniqueService = "com.monobrowse.tests.\(UUID().uuidString)"
        let store = KeychainLedgerStore(service: uniqueService, account: "test-ledger")
        defer { store.clear() }

        XCTAssertNil(store.load())

        let expected = DailyLedger(
            dateKey: "2026-04-12",
            secondsUsed: 420,
            bonusSecondsPurchased: 600,
            overrideCount: 1,
            lastRecordedDate: makeDate(year: 2026, month: 4, day: 12, hour: 16, minute: 30, second: 0),
            lastSystemUptime: 12_345.5
        )
        store.save(expected)

        let loaded = store.load()
        XCTAssertEqual(loaded, expected)
    }

    func testPersistenceSurvivesRelaunch() {
        let now = makeDate(year: 2026, month: 4, day: 12, hour: 13, minute: 0, second: 0)
        var uptime: TimeInterval = 500
        let store = InMemoryLedgerStore()

        let firstRun = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertTrue(firstRun.startSession())
        uptime += 180
        firstRun.tick()
        firstRun.endSession()
        XCTAssertEqual(firstRun.dailyRemainingSeconds, 1_020)

        // Re-instantiate manager with same store (simulating app relaunch / reinstall with surviving Keychain).
        let secondRun = BudgetManager(
            store: store,
            cloudSync: NoOpCloudKitLedgerSync(),
            calendar: utcCalendar,
            nowProvider: { now },
            uptimeProvider: { uptime + 100 },
            autoStartTicker: false,
            launchArguments: []
        )

        XCTAssertEqual(secondRun.dailyRemainingSeconds, 1_020)
        XCTAssertEqual(secondRun.ledger.secondsUsed, 180)
    }

    // MARK: - Formatting Helpers

    func testFormattingHelpers() {
        XCTAssertEqual(BudgetManager.formatMMSS(-10), "00:00")
        XCTAssertEqual(BudgetManager.formatMMSS(0), "00:00")
        XCTAssertEqual(BudgetManager.formatMMSS(5), "00:05")
        XCTAssertEqual(BudgetManager.formatMMSS(252), "04:12")
        XCTAssertEqual(BudgetManager.formatMMSS(1_200), "20:00")

        XCTAssertEqual(BudgetManager.formatCountdown(0), "0m")
        XCTAssertEqual(BudgetManager.formatCountdown(30), "< 1m")
        XCTAssertEqual(BudgetManager.formatCountdown(45 * 60), "45m")
        XCTAssertEqual(BudgetManager.formatCountdown(5 * 3_600 + 12 * 60), "5h 12m")
    }
}
