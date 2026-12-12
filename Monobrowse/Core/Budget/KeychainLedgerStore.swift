import Foundation
import os
import Security

/// Persistence abstraction for storing Monobrowse's `DailyLedger`.
public protocol LedgerStoring: Sendable {
    func load() -> DailyLedger?
    func save(_ ledger: DailyLedger)
}

/// Persists `DailyLedger` JSON in the iOS Keychain so daily usage survives app deletion and reinstallation.
/// Falls back safely to an in-memory/UserDefaults backup if the Keychain returns `errSecMissingEntitlement`
/// (for example in unsigned Simulator or headless unit test environments).
public final class KeychainLedgerStore: LedgerStoring {
    private let service: String
    private let account: String
    private let accessGroup: String?
    private let fallbackCache = OSAllocatedUnfairLock<DailyLedger?>(initialState: nil)
    private let fallbackDefaultsKey: String

    public init(
        service: String = "com.monobrowse.budget.ledger",
        account: String = "daily-ledger",
        accessGroup: String? = nil
    ) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.fallbackDefaultsKey = "monobrowse.keychainFallback.\(service).\(account)"
    }

    public func load() -> DailyLedger? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            if let data = result as? Data, let ledger = decode(data) {
                fallbackCache.withLock { $0 = ledger }
                return ledger
            }
            return loadFallback()
        case errSecItemNotFound:
            return loadFallback()
        case errSecMissingEntitlement, errSecNotAvailable, errSecInteractionNotAllowed:
            return loadFallback()
        default:
            return loadFallback()
        }
    }

    public func save(_ ledger: DailyLedger) {
        fallbackCache.withLock { $0 = ledger }

        guard let data = encode(ledger) else {
            return
        }

        let query = baseQuery()
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }

            if addStatus == errSecMissingEntitlement || addStatus == errSecNotAvailable || addStatus == errSecInteractionNotAllowed {
                persistFallback(data)
            }
            return
        }

        if updateStatus == errSecMissingEntitlement || updateStatus == errSecNotAvailable || updateStatus == errSecInteractionNotAllowed {
            persistFallback(data)
        }
    }

    /// Removes the stored ledger from Keychain and fallback caches (intended for tests).
    public func clear() {
        fallbackCache.withLock { $0 = nil }
        UserDefaults.standard.removeObject(forKey: fallbackDefaultsKey)
        let query = baseQuery()
        SecItemDelete(query as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    private func encode(_ ledger: DailyLedger) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(ledger)
    }

    private func decode(_ data: Data) -> DailyLedger? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(DailyLedger.self, from: data)
    }

    private func persistFallback(_ data: Data) {
        UserDefaults.standard.set(data, forKey: fallbackDefaultsKey)
    }

    private func loadFallback() -> DailyLedger? {
        if let cached = fallbackCache.withLock({ $0 }) {
            return cached
        }
        if let data = UserDefaults.standard.data(forKey: fallbackDefaultsKey),
           let ledger = decode(data) {
            fallbackCache.withLock { $0 = ledger }
            return ledger
        }
        return nil
    }
}

/// Thread-safe in-memory ledger store for deterministic unit tests.
public final class InMemoryLedgerStore: LedgerStoring {
    private struct State: Sendable {
        var ledger: DailyLedger?
        var saveCount: Int = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(initialLedger: DailyLedger? = nil) {
        self.state = OSAllocatedUnfairLock(initialState: State(ledger: initialLedger, saveCount: 0))
    }

    public var saveCount: Int {
        state.withLock { $0.saveCount }
    }

    public func load() -> DailyLedger? {
        state.withLock { $0.ledger }
    }

    public func save(_ ledger: DailyLedger) {
        state.withLock {
            $0.ledger = ledger
            $0.saveCount += 1
        }
    }
}
