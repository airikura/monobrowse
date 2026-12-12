import CloudKit
import Foundation

/// Secondary cloud persistence abstraction for monotonic cross-reinstall / cross-device ledger sync.
public protocol CloudKitLedgerSyncing: Sendable {
    func fetchLedger() async -> DailyLedger?
    func pushLedger(_ ledger: DailyLedger) async
    func sync(local: DailyLedger) async -> DailyLedger
}

public extension CloudKitLedgerSyncing {
    func sync(local: DailyLedger) async -> DailyLedger {
        guard let remote = await fetchLedger() else {
            await pushLedger(local)
            return local
        }

        let merged = DailyLedger.merge(local: local, remote: remote)
        if merged != remote {
            await pushLedger(merged)
        }
        return merged
    }
}

/// CloudKit Private Database sync backing Monobrowse's `DailyLedger` as a secondary source of truth.
/// Merges monotonically (max `dateKey` / max `secondsUsed`) and degrades silently when offline,
/// in Simulator, during tests, or when iCloud entitlements are absent.
public final class CloudKitLedgerSync: CloudKitLedgerSyncing {
    private static let recordType = "DailyLedger"
    private static let recordName = "monobrowse-daily-ledger-v1"

    private enum Field {
        static let dateKey = "dateKey"
        static let secondsUsed = "secondsUsed"
        static let bonusSecondsPurchased = "bonusSecondsPurchased"
        static let overrideCount = "overrideCount"
        static let lastRecordedDate = "lastRecordedDate"
        static let lastSystemUptime = "lastSystemUptime"
    }

    private let containerIdentifier: String?
    private let allowInSimulator: Bool
    private let isEnabled: Bool

    public init(
        containerIdentifier: String? = nil,
        allowInSimulator: Bool = false,
        isEnabled: Bool = (Bundle.main.object(forInfoDictionaryKey: "MonobrowseCloudKitEnabled") as? Bool) ?? false
    ) {
        self.containerIdentifier = containerIdentifier
        self.allowInSimulator = allowInSimulator
        self.isEnabled = isEnabled
    }

    public func fetchLedger() async -> DailyLedger? {
        guard let database = availablePrivateDatabase() else {
            return nil
        }

        let recordID = CKRecord.ID(recordName: Self.recordName)
        do {
            let record = try await database.record(for: recordID)
            return Self.ledger(from: record)
        } catch {
            // Silently degrade on missing record, offline state, unauthenticated iCloud, or missing entitlement.
            return nil
        }
    }

    public func pushLedger(_ ledger: DailyLedger) async {
        guard let database = availablePrivateDatabase() else {
            return
        }

        let recordID = CKRecord.ID(recordName: Self.recordName)

        do {
            let record: CKRecord
            let ledgerToSave: DailyLedger

            if let existing = try? await database.record(for: recordID) {
                record = existing
                if let remoteLedger = Self.ledger(from: existing) {
                    ledgerToSave = DailyLedger.merge(local: ledger, remote: remoteLedger)
                } else {
                    ledgerToSave = ledger
                }
            } else {
                record = CKRecord(recordType: Self.recordType, recordID: recordID)
                ledgerToSave = ledger
            }

            Self.populate(record: record, from: ledgerToSave)
            _ = try await database.save(record)
        } catch let ckError as CKError where ckError.code == .serverRecordChanged {
            guard let serverRecord = ckError.serverRecord else {
                return
            }
            let merged: DailyLedger
            if let remoteLedger = Self.ledger(from: serverRecord) {
                merged = DailyLedger.merge(local: ledger, remote: remoteLedger)
            } else {
                merged = ledger
            }
            Self.populate(record: serverRecord, from: merged)
            _ = try? await database.save(serverRecord)
        } catch {
            // Silently degrade when offline or unavailable.
        }
    }

    private func availablePrivateDatabase() -> CKDatabase? {
        // CloudKit throws an uncatchable Obj-C CKException if CKContainer is accessed
        // without the com.apple.developer.icloud-services entitlement on a physical device.
        // Only enable once iCloud/CloudKit capability & container are provisioned.
        guard isEnabled else {
            return nil
        }

        // Never touch CKContainer during unit tests where provisioning/entitlements are absent.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return nil
        }

        #if targetEnvironment(simulator)
        guard allowInSimulator else {
            return nil
        }
        #endif

        // Only attempt CloudKit when the device has an active iCloud identity token.
        guard FileManager.default.ubiquityIdentityToken != nil else {
            return nil
        }

        let container: CKContainer
        if let containerIdentifier {
            container = CKContainer(identifier: containerIdentifier)
        } else {
            container = CKContainer.default()
        }
        return container.privateCloudDatabase
    }

    private static func ledger(from record: CKRecord) -> DailyLedger? {
        guard let dateKey = record[Field.dateKey] as? String else {
            return nil
        }

        let secondsUsed = (record[Field.secondsUsed] as? NSNumber)?.intValue ?? 0
        let bonusSeconds = (record[Field.bonusSecondsPurchased] as? NSNumber)?.intValue ?? 0
        let overrideCount = (record[Field.overrideCount] as? NSNumber)?.intValue ?? 0
        let lastRecordedDate = (record[Field.lastRecordedDate] as? Date) ?? Date.distantPast
        let lastSystemUptime = (record[Field.lastSystemUptime] as? NSNumber)?.doubleValue ?? 0

        return DailyLedger(
            dateKey: dateKey,
            secondsUsed: secondsUsed,
            bonusSecondsPurchased: bonusSeconds,
            overrideCount: overrideCount,
            lastRecordedDate: lastRecordedDate,
            lastSystemUptime: lastSystemUptime
        )
    }

    private static func populate(record: CKRecord, from ledger: DailyLedger) {
        record[Field.dateKey] = ledger.dateKey as CKRecordValue
        record[Field.secondsUsed] = NSNumber(value: ledger.secondsUsed)
        record[Field.bonusSecondsPurchased] = NSNumber(value: ledger.bonusSecondsPurchased)
        record[Field.overrideCount] = NSNumber(value: ledger.overrideCount)
        record[Field.lastRecordedDate] = ledger.lastRecordedDate as CKRecordValue
        record[Field.lastSystemUptime] = NSNumber(value: ledger.lastSystemUptime)
    }
}

/// No-op CloudKit sync implementation useful for offline or isolated unit testing.
public struct NoOpCloudKitLedgerSync: CloudKitLedgerSyncing {
    public init() {}

    public func fetchLedger() async -> DailyLedger? {
        nil
    }

    public func pushLedger(_ ledger: DailyLedger) async {}

    public func sync(local: DailyLedger) async -> DailyLedger {
        local
    }
}
