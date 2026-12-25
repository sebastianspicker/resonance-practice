import Foundation
import os

// Persists the optional iCalendar subscription URL in the keychain.

private let calendarSubscriptionLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "resonance",
    category: "CalendarSubscriptionStore"
)

/// The legacy defaults key is a persisted-data migration boundary for installed alpha builds.
enum CalendarSubscriptionStore {
    private static let keychainKey = "calendarSubscriptionURL"
    private static let legacyDefaultsKey = "icalURL"

    /// Loads the secure value and performs the one-way installed-alpha migration when possible.
    static func load() -> String {
        do {
            if let stored = try KeychainStore.read(keychainKey) {
                return stored
            }

            if let legacy = UserDefaults.standard.string(forKey: legacyDefaultsKey), legacy.isEmpty == false {
                try KeychainStore.store(legacy, for: keychainKey)
                UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
                return legacy
            }
        } catch {
            calendarSubscriptionLogger.error("Failed to load the calendar subscription: \(error.localizedDescription)")
        }

        return ""
    }

    /// Stores a trimmed URL or treats an empty value as an explicit removal.
    static func save(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try KeychainStore.removeStoredValue(for: keychainKey)
        } else {
            try KeychainStore.store(trimmed, for: keychainKey)
        }
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
    }

    /// Removes and verifies both secure and legacy copies before reporting success.
    static func removeStoredURL() throws {
        try KeychainStore.removeStoredValue(for: keychainKey)
        UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        guard try KeychainStore.read(keychainKey) == nil,
              UserDefaults.standard.string(forKey: legacyDefaultsKey) == nil else {
            throw CalendarSubscriptionStoreError.removalVerificationFailed
        }
    }
}

enum CalendarSubscriptionStoreError: LocalizedError {
    case removalVerificationFailed

    var errorDescription: String? {
        String(localized: "The calendar link could not be removed. Try again.")
    }
}
