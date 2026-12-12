import Foundation

/// Persisted daily usage ledger for Monobrowse's fixed 20-minute budget and anti-tampering checks.
public struct DailyLedger: Codable, Sendable, Equatable {
    /// Local rollover day formatted as `YYYY-MM-DD`, where each day begins at 4:00 AM local time.
    public var dateKey: String
    /// Total active foreground browsing seconds consumed during this rollover day.
    public var secondsUsed: Int
    /// Extra seconds purchased today via StoreKit consumable overrides. Never rolls over past 4:00 AM.
    public var bonusSecondsPurchased: Int
    /// Number of paid overrides completed during this rollover day.
    public var overrideCount: Int
    /// Latest wall-clock timestamp recorded, used to reject backward system clock tampering.
    public var lastRecordedDate: Date
    /// Last observed monotonic system uptime (`ProcessInfo.processInfo.systemUptime`).
    public var lastSystemUptime: TimeInterval

    public init(
        dateKey: String,
        secondsUsed: Int = 0,
        bonusSecondsPurchased: Int = 0,
        overrideCount: Int = 0,
        lastRecordedDate: Date = Date(),
        lastSystemUptime: TimeInterval = 0
    ) {
        self.dateKey = dateKey
        self.secondsUsed = max(0, secondsUsed)
        self.bonusSecondsPurchased = max(0, bonusSecondsPurchased)
        self.overrideCount = max(0, overrideCount)
        self.lastRecordedDate = lastRecordedDate
        self.lastSystemUptime = max(0, lastSystemUptime)
    }

    /// Creates a fresh zero-usage ledger for the rollover day containing `date`.
    public static func fresh(
        for date: Date,
        uptime: TimeInterval,
        calendar: Calendar = .current,
        resetHour: Int = MonobrowseConstants.resetHourLocal
    ) -> DailyLedger {
        DailyLedger(
            dateKey: DailyDateKeyCalculator.dateKey(for: date, calendar: calendar, resetHour: resetHour),
            secondsUsed: 0,
            bonusSecondsPurchased: 0,
            overrideCount: 0,
            lastRecordedDate: date,
            lastSystemUptime: uptime
        )
    }

    /// Total daily allowance including today's paid overrides.
    public func totalBudgetSeconds(baseBudget: Int = MonobrowseConstants.dailyBudgetSeconds) -> Int {
        max(0, baseBudget) + max(0, bonusSecondsPurchased)
    }

    /// Remaining seconds for the current rollover day, clamped at 0.
    public func remainingSeconds(baseBudget: Int = MonobrowseConstants.dailyBudgetSeconds) -> Int {
        max(0, totalBudgetSeconds(baseBudget: baseBudget) - max(0, secondsUsed))
    }

    /// Monotonically merges a local ledger with a secondary ledger (e.g. CloudKit).
    /// - Newer `dateKey` (lexicographical `YYYY-MM-DD`) wins.
    /// - For the same `dateKey`, usage, bonus seconds, override count, and recorded date take the maximum.
    /// - Local `lastSystemUptime` is preserved so another device's uptime cannot skew local monotonic deltas.
    public static func merge(local: DailyLedger, remote: DailyLedger) -> DailyLedger {
        let latestDate = max(local.lastRecordedDate, remote.lastRecordedDate)

        if local.dateKey > remote.dateKey {
            var merged = local
            merged.lastRecordedDate = latestDate
            return merged
        }

        if remote.dateKey > local.dateKey {
            return DailyLedger(
                dateKey: remote.dateKey,
                secondsUsed: remote.secondsUsed,
                bonusSecondsPurchased: remote.bonusSecondsPurchased,
                overrideCount: remote.overrideCount,
                lastRecordedDate: latestDate,
                lastSystemUptime: local.lastSystemUptime
            )
        }

        return DailyLedger(
            dateKey: local.dateKey,
            secondsUsed: max(local.secondsUsed, remote.secondsUsed),
            bonusSecondsPurchased: max(local.bonusSecondsPurchased, remote.bonusSecondsPurchased),
            overrideCount: max(local.overrideCount, remote.overrideCount),
            lastRecordedDate: latestDate,
            lastSystemUptime: local.lastSystemUptime > 0 ? local.lastSystemUptime : remote.lastSystemUptime
        )
    }
}

/// Pure date helpers for computing the 4:00 AM local daily budget boundary.
public enum DailyDateKeyCalculator {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Computes the rollover `YYYY-MM-DD` date key for `date`.
    /// Times before `resetHour:00` local time belong to the previous calendar day.
    public static func dateKey(
        for date: Date,
        calendar: Calendar = .current,
        resetHour: Int = MonobrowseConstants.resetHourLocal
    ) -> String {
        let hour = calendar.component(.hour, from: date)
        let effectiveDate: Date
        if hour < resetHour {
            let startOfDay = calendar.startOfDay(for: date)
            effectiveDate = calendar.date(byAdding: .day, value: -1, to: startOfDay) ?? date
        } else {
            effectiveDate = date
        }

        let components = calendar.dateComponents([.year, .month, .day], from: effectiveDate)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", locale: posixLocale, year, month, day)
    }

    /// Computes the next strictly-future `resetHour:00:00` local reset instant after `date`.
    public static func nextResetDate(
        after date: Date,
        calendar: Calendar = .current,
        resetHour: Int = MonobrowseConstants.resetHourLocal
    ) -> Date {
        let target = DateComponents(hour: resetHour, minute: 0, second: 0)
        if let next = calendar.nextDate(
            after: date,
            matching: target,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        ) {
            return next
        }
        return date.addingTimeInterval(24 * 60 * 60)
    }
}
