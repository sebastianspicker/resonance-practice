import Foundation

/// Names what exists only on this device, before someone deletes it. Nil means it could not be counted.
enum UnsyncedWorkText {
    static func title(for work: UnsyncedLocalWork?) -> String {
        guard let work else { return String(localized: "Work that was never sent may be lost") }
        guard !work.isEmpty else { return String(localized: "Everything on this device has been sent") }
        var parts: [String] = []
        if work.entries > 0 { parts.append(String(localized: "\(work.entries) entries")) }
        if work.recordings > 0 { parts.append(String(localized: "\(work.recordings) recordings")) }
        if work.queuedChanges > 0 { parts.append(String(localized: "\(work.queuedChanges) changes")) }
        if work.feedbackDrafts > 0 { parts.append(String(localized: "\(work.feedbackDrafts) feedback drafts")) }
        return String(localized: "Never sent: \(parts.formatted(.list(type: .and)))")
    }

    static func advice(for work: UnsyncedLocalWork?) -> String {
        work?.isEmpty == true
            ? String(localized: "Deleting removes the copies on this device. They stay on the server.")
            : String(localized: "This work exists only here. Deleting it cannot be undone.")
    }
}
