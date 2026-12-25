import SwiftUI

// Every state is a symbol plus a word. Colour only repeats what both already say.

enum LifecycleStatus: Equatable, Hashable {
    case draft
    case localOnly
    /// A recording that is sent only with the submission.
    case onDevice
    case queued
    case processing
    case uploaded
    case submitted
    case reviewed
    case feedbackReceived
    case feedbackQueued
    case failed
    case offline

    var label: String {
        switch self {
        case .draft: String(localized: "Draft")
        case .localOnly: String(localized: "Draft on this device")
        case .onDevice: String(localized: "On this device")
        case .queued: String(localized: "Waiting to send")
        case .processing: String(localized: "Sending")
        case .uploaded: String(localized: "Transferred")
        case .submitted: String(localized: "Submitted")
        case .reviewed: String(localized: "Reviewed")
        case .feedbackReceived: String(localized: "Feedback received")
        case .feedbackQueued: String(localized: "Feedback waiting to send")
        case .failed: String(localized: "Not sent")
        case .offline: String(localized: "Offline")
        }
    }

    var symbol: String {
        switch self {
        case .draft: "pencil"
        case .localOnly, .onDevice: "iphone"
        case .queued, .feedbackQueued: "clock"
        case .processing: "arrow.up.circle"
        case .uploaded, .submitted: "checkmark.circle"
        case .reviewed, .feedbackReceived: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .offline: "wifi.slash"
        }
    }

    var color: Color {
        switch self {
        case .draft, .localOnly, .onDevice, .uploaded, .offline: AppTheme.soft
        case .submitted: AppTheme.ink
        case .queued, .feedbackQueued, .processing: AppTheme.waiting
        case .reviewed, .feedbackReceived: AppTheme.reviewed
        case .failed: AppTheme.alert
        }
    }
}

struct StatusLabel: View {
    let status: LifecycleStatus

    var body: some View {
        Label { Text(verbatim: status.label) } icon: { Image(systemName: status.symbol) }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(status.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: status.label))
    }
}

extension EntryStatus {
    /// What the student sees. A queued or failed submission comes from the outbox, not from the entry.
    func studentLifecycle(isRemoteBacked: Bool, submission: DeliveryProgress? = nil) -> LifecycleStatus {
        switch self {
        case .draft:
            switch submission {
            case .waiting: .queued
            case .failed: .failed
            case nil: isRemoteBacked ? .draft : .localOnly
            }
        case .submitted: .submitted
        case .reviewed: .feedbackReceived
        }
    }
}

extension ArtifactSyncPhase {
    var lifecycleStatus: LifecycleStatus {
        switch self {
        case .queued: .queued
        case .uploading, .confirming: .processing
        case .uploaded: .uploaded
        case .failed: .failed
        }
    }
}

extension FeedbackStatus {
    var displayLabel: String {
        switch self {
        case .accepted: String(localized: "On track")
        case .needsRevision: String(localized: "Needs revision")
        case .nextGoal: String(localized: "Next goal")
        }
    }

    var symbol: String {
        switch self {
        case .accepted: "checkmark.circle.fill"
        case .needsRevision: "arrow.counterclockwise.circle"
        case .nextGoal: "arrow.forward.circle"
        }
    }

    var color: Color {
        switch self {
        case .accepted: AppTheme.reviewed
        case .needsRevision: AppTheme.waiting
        case .nextGoal: AppTheme.ink
        }
    }
}

struct FeedbackStatusLabel: View {
    let status: FeedbackStatus

    var body: some View {
        Label { Text(verbatim: status.displayLabel) } icon: { Image(systemName: status.symbol) }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(status.color)
    }
}
