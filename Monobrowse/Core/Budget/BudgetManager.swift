import Foundation
import Observation
import os

/// Thread-safe handle that owns and cancels the active 1-second session ticker task without Swift 6 deinit isolation issues.
private final class TickerTaskHandle: Sendable {
    private let storage = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    func replace(with newTask: Task<Void, Never>?) {
        let previous = storage.withLock { current -> Task<Void, Never>? in
            let old = current
            current = newTask
            return old
        }
        previous?.cancel()
    }

    func cancel() {
        replace(with: nil)
    }

    deinit {
        cancel()
    }
}

/// Core Time Budgeting, 5-Minute Auto-Close, 2FA Background Grace, and Anti-Tampering Engine.
@MainActor
@Observable
public final class BudgetManager: BudgetControlling {
    public static let shared = BudgetManager()

    /// Launch argument supported in DEBUG builds to force an immediate hard-lockout state for UI verification.
    public static let debugLockedOutArgument = "-monobrowse-locked-out"

    // MARK: - Observable State

    /// Current persisted daily usage ledger.
    public private(set) var ledger: DailyLedger

    /// Remaining seconds in the current 5-minute browsing session.
    public private(set) var sessionRemainingSeconds: Int = MonobrowseConstants.sessionLimitSeconds

    /// Whether a webpage browsing session is currently active.
    public private(set) var isSessionActive: Bool = false

    /// Current monochrome warning banner state (60s, 30s, 10s before session or daily expiration).
    public private(set) var warningLevel: SessionWarningLevel = .none

    // MARK: - Callbacks

    /// Invoked when the 5-minute active session countdown reaches 0 (while daily budget still remains).
    public var onSessionExpired: (() -> Void)?

    /// Invoked when the daily budget reaches 0 and hard lockout engages.
    public var onDailyBudgetExhausted: (() -> Void)?

    // MARK: - Computed Properties (`BudgetControlling`)

    public var dailyRemainingSeconds: Int {
        ledger.remainingSeconds()
    }

    public var isLockedOut: Bool {
        dailyRemainingSeconds <= 0
    }

    public var overridesUsedToday: Int {
        ledger.overrideCount
    }

    public var secondsUntilDailyReset: TimeInterval {
        let now = nowProvider()
        let effectiveNow = max(now, ledger.lastRecordedDate)
        let nextReset = DailyDateKeyCalculator.nextResetDate(
            after: effectiveNow,
            calendar: calendar,
            resetHour: MonobrowseConstants.resetHourLocal
        )
        return max(0, nextReset.timeIntervalSince(effectiveNow))
    }

    // MARK: - Dependencies & Internal State

    @ObservationIgnored private let store: any LedgerStoring
    @ObservationIgnored private let cloudSync: any CloudKitLedgerSyncing
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let nowProvider: () -> Date
    @ObservationIgnored private let uptimeProvider: () -> TimeInterval
    @ObservationIgnored private let autoStartTicker: Bool
    @ObservationIgnored private let tickerHandle = TickerTaskHandle()

    @ObservationIgnored private var isAppInBackground: Bool = false
    @ObservationIgnored private var lastTickUptime: TimeInterval?
    @ObservationIgnored private var fractionalActiveSeconds: TimeInterval = 0
    @ObservationIgnored private var backgroundedAtUptime: TimeInterval?
    @ObservationIgnored private var suppressInitialPersistence: Bool = false

    // MARK: - Initialization

    public init(
        store: any LedgerStoring = KeychainLedgerStore(),
        cloudSync: any CloudKitLedgerSyncing = CloudKitLedgerSync(),
        calendar: Calendar = .current,
        nowProvider: @escaping () -> Date = { Date() },
        uptimeProvider: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        autoStartTicker: Bool = true,
        launchArguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.store = store
        self.cloudSync = cloudSync
        self.calendar = calendar
        self.nowProvider = nowProvider
        self.uptimeProvider = uptimeProvider
        self.autoStartTicker = autoStartTicker

        let now = nowProvider()
        let uptime = max(0, uptimeProvider())

        if let saved = store.load() {
            self.ledger = saved
        } else {
            let fresh = DailyLedger.fresh(
                for: now,
                uptime: uptime,
                calendar: calendar,
                resetHour: MonobrowseConstants.resetHourLocal
            )
            self.ledger = fresh
            store.save(fresh)
        }

        #if DEBUG
        if launchArguments.contains(Self.debugLockedOutArgument) {
            // Apply an in-memory hard lockout for Simulator/UI verification without poisoning Keychain state.
            self.suppressInitialPersistence = true
            self.ledger = DailyLedger(
                dateKey: DailyDateKeyCalculator.dateKey(
                    for: now,
                    calendar: calendar,
                    resetHour: MonobrowseConstants.resetHourLocal
                ),
                secondsUsed: MonobrowseConstants.dailyBudgetSeconds,
                bonusSecondsPurchased: 0,
                overrideCount: 0,
                lastRecordedDate: now,
                lastSystemUptime: uptime
            )
            return
        }
        #endif

        refreshDailyResetIfNeeded()

        if autoStartTicker {
            Task { [weak self] in
                await self?.syncWithCloudKit()
            }
        }
    }

    // MARK: - Session Lifecycle

    @discardableResult
    public func startSession() -> Bool {
        refreshDailyResetIfNeeded()

        guard !isLockedOut else {
            return false
        }

        let currentUptime = max(0, uptimeProvider())

        if isSessionActive {
            if !isAppInBackground {
                if lastTickUptime == nil {
                    lastTickUptime = currentUptime
                }
                startTickerIfNeeded()
            }
            updateWarningLevel()
            return true
        }

        isSessionActive = true
        if sessionRemainingSeconds <= 0 {
            sessionRemainingSeconds = MonobrowseConstants.sessionLimitSeconds
        }
        fractionalActiveSeconds = 0
        backgroundedAtUptime = nil
        lastTickUptime = isAppInBackground ? nil : currentUptime
        updateWarningLevel()

        if !isAppInBackground {
            startTickerIfNeeded()
        }

        return true
    }

    public func endSession() {
        if isSessionActive && !isAppInBackground {
            flushElapsedActiveTime(notifyIfExpired: false)
        }

        tickerHandle.cancel()
        isSessionActive = false
        warningLevel = .none
        lastTickUptime = nil
        fractionalActiveSeconds = 0
        backgroundedAtUptime = nil

        persistLedger()
        triggerBackgroundCloudSync()
    }

    // MARK: - Foreground / Background (2FA Grace Window)

    public func handleAppDidEnterBackground() {
        guard !isAppInBackground else {
            return
        }

        if isSessionActive {
            flushElapsedActiveTime(notifyIfExpired: false)
        }

        isAppInBackground = true
        tickerHandle.cancel()
        lastTickUptime = nil
        fractionalActiveSeconds = 0

        if isSessionActive {
            backgroundedAtUptime = max(0, uptimeProvider())
        } else {
            backgroundedAtUptime = nil
        }

        persistLedger()
        triggerBackgroundCloudSync()
    }

    /// Returns `true` if the app stayed in the background longer than 60 seconds (or rebooted / locked out)
    /// and the active session was ended so the caller must tear down and wipe the `WKWebView`.
    @discardableResult
    public func handleAppWillEnterForeground() -> Bool {
        isAppInBackground = false
        refreshDailyResetIfNeeded()
        triggerBackgroundCloudSync()

        guard isSessionActive else {
            backgroundedAtUptime = nil
            return false
        }

        if isLockedOut {
            endSession()
            return true
        }

        let currentUptime = max(0, uptimeProvider())
        let backgroundDuration: TimeInterval

        if let startedAt = backgroundedAtUptime {
            if currentUptime < startedAt {
                // Device rebooted while backgrounded: cannot preserve ephemeral session.
                backgroundDuration = MonobrowseConstants.backgroundWipeSeconds + 1
            } else {
                backgroundDuration = currentUptime - startedAt
            }
        } else {
            backgroundDuration = 0
        }

        backgroundedAtUptime = nil

        if backgroundDuration > MonobrowseConstants.backgroundWipeSeconds {
            endSession()
            return true
        }

        // Within <=60s grace window (including <30s 2FA app switch): preserve session without billing background time.
        lastTickUptime = currentUptime
        fractionalActiveSeconds = 0
        updateWarningLevel()
        startTickerIfNeeded()
        return false
    }

    // MARK: - Paid Override & Daily Reset

    public func creditPaidOverride(seconds: Int = MonobrowseConstants.overrideBonusSeconds) {
        refreshDailyResetIfNeeded()
        guard seconds > 0 else {
            return
        }

        suppressInitialPersistence = false
        let now = nowProvider()
        let uptime = max(0, uptimeProvider())

        ledger.bonusSecondsPurchased += seconds
        ledger.overrideCount += 1
        ledger.lastRecordedDate = max(ledger.lastRecordedDate, now)
        ledger.lastSystemUptime = uptime

        persistLedger()
        updateWarningLevel()
        triggerBackgroundCloudSync()
    }

    public func refreshDailyResetIfNeeded() {
        let now = nowProvider()
        let uptime = max(0, uptimeProvider())

        // Anti-clock-spoofing: if system clock moved earlier than the recorded high-water mark, never reset.
        guard now >= ledger.lastRecordedDate else {
            return
        }

        let candidateDateKey = DailyDateKeyCalculator.dateKey(
            for: now,
            calendar: calendar,
            resetHour: MonobrowseConstants.resetHourLocal
        )

        // Only advance forward when crossing a 4:00 AM rollover boundary into a strictly newer YYYY-MM-DD key.
        if candidateDateKey > ledger.dateKey {
            suppressInitialPersistence = false
            ledger = DailyLedger.fresh(
                for: now,
                uptime: uptime,
                calendar: calendar,
                resetHour: MonobrowseConstants.resetHourLocal
            )
            if !isSessionActive {
                sessionRemainingSeconds = MonobrowseConstants.sessionLimitSeconds
            }
            persistLedger()
            updateWarningLevel()
            triggerBackgroundCloudSync()
            return
        }

        if now > ledger.lastRecordedDate {
            ledger.lastRecordedDate = now
            ledger.lastSystemUptime = uptime
            persistLedger()
        }
    }

    // MARK: - Monotonic Tick & Cloud Sync

    /// Advances active session and daily usage based on monotonic system uptime.
    /// Called automatically every second during an active foreground session, and callable directly in unit tests.
    public func tick() {
        refreshDailyResetIfNeeded()
        flushElapsedActiveTime(notifyIfExpired: true)
    }

    /// Synchronizes the local ledger monotonically with CloudKit Private Database.
    public func syncWithCloudKit() async {
        guard !suppressInitialPersistence else {
            return
        }

        let snapshot = ledger
        let synced = await cloudSync.sync(local: snapshot)
        let merged = DailyLedger.merge(local: ledger, remote: synced)

        guard merged != ledger else {
            return
        }

        ledger = merged
        persistLedger()

        if isSessionActive && isLockedOut {
            tickerHandle.cancel()
            isSessionActive = false
            sessionRemainingSeconds = MonobrowseConstants.sessionLimitSeconds
            warningLevel = .none
            lastTickUptime = nil
            fractionalActiveSeconds = 0
            backgroundedAtUptime = nil
            onDailyBudgetExhausted?()
        } else {
            updateWarningLevel()
        }
    }

    // MARK: - Formatting Helpers

    /// Formats non-negative seconds as `MM:SS` using POSIX ASCII digits (e.g., `04:12`, `20:00`).
    public static func formatMMSS(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remainder = clamped % 60
        return String(format: "%02d:%02d", locale: Locale(identifier: "en_US_POSIX"), minutes, remainder)
    }

    /// Formats a reset countdown interval in human-readable monochrome form (e.g., `"5h 12m"`, `"45m"`, `"< 1m"`).
    public static func formatCountdown(_ interval: TimeInterval) -> String {
        let clamped = max(0, interval)
        if clamped == 0 {
            return "0m"
        }

        let totalMinutes = Int(clamped) / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "< 1m"
    }

    // MARK: - Private Helpers

    private func flushElapsedActiveTime(notifyIfExpired: Bool) {
        guard isSessionActive, !isAppInBackground else {
            return
        }

        let currentUptime = max(0, uptimeProvider())
        let now = nowProvider()

        guard let previousUptime = lastTickUptime else {
            lastTickUptime = currentUptime
            updateWarningLevel()
            return
        }

        lastTickUptime = currentUptime

        // Clamp anomalies if device rebooted (uptime < previousUptime).
        let rawDelta = currentUptime - previousUptime
        guard rawDelta > 0 else {
            updateWarningLevel()
            return
        }

        fractionalActiveSeconds += rawDelta
        let wholeSeconds = Int(fractionalActiveSeconds.rounded(.towardZero))
        guard wholeSeconds > 0 else {
            updateWarningLevel()
            return
        }
        fractionalActiveSeconds -= TimeInterval(wholeSeconds)

        let billableSeconds = min(wholeSeconds, sessionRemainingSeconds, dailyRemainingSeconds)
        if billableSeconds > 0 {
            suppressInitialPersistence = false
            ledger.secondsUsed += billableSeconds
            ledger.lastRecordedDate = max(ledger.lastRecordedDate, now)
            ledger.lastSystemUptime = currentUptime
            sessionRemainingSeconds = max(0, sessionRemainingSeconds - billableSeconds)
            persistLedger()
        }

        if dailyRemainingSeconds <= 0 {
            tickerHandle.cancel()
            isSessionActive = false
            sessionRemainingSeconds = MonobrowseConstants.sessionLimitSeconds
            warningLevel = .none
            lastTickUptime = nil
            fractionalActiveSeconds = 0
            backgroundedAtUptime = nil
            persistLedger()
            triggerBackgroundCloudSync()
            if notifyIfExpired {
                onDailyBudgetExhausted?()
            }
            return
        }

        if sessionRemainingSeconds <= 0 {
            tickerHandle.cancel()
            isSessionActive = false
            sessionRemainingSeconds = MonobrowseConstants.sessionLimitSeconds
            warningLevel = .none
            lastTickUptime = nil
            fractionalActiveSeconds = 0
            backgroundedAtUptime = nil
            persistLedger()
            triggerBackgroundCloudSync()
            if notifyIfExpired {
                onSessionExpired?()
            }
            return
        }

        updateWarningLevel()
    }

    private func updateWarningLevel() {
        guard isSessionActive else {
            warningLevel = .none
            return
        }

        let effectiveRemaining = min(sessionRemainingSeconds, dailyRemainingSeconds)
        if effectiveRemaining <= 0 {
            warningLevel = .none
        } else if effectiveRemaining <= 10 {
            warningLevel = .tenSecondsLeft
        } else if effectiveRemaining <= 30 {
            warningLevel = .thirtySecondsLeft
        } else if effectiveRemaining <= 60 {
            warningLevel = .oneMinuteLeft
        } else {
            warningLevel = .none
        }
    }

    private func startTickerIfNeeded() {
        guard autoStartTicker, isSessionActive, !isAppInBackground else {
            return
        }

        let task = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                guard !Task.isCancelled else {
                    return
                }
                self?.tick()
            }
        }
        tickerHandle.replace(with: task)
    }

    private func persistLedger() {
        guard !suppressInitialPersistence else {
            return
        }
        store.save(ledger)
    }

    private func triggerBackgroundCloudSync() {
        guard autoStartTicker, !suppressInitialPersistence else {
            return
        }
        Task { [weak self] in
            await self?.syncWithCloudKit()
        }
    }
}
