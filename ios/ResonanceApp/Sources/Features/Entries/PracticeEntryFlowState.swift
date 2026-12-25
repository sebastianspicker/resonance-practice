import Foundation

// Which step an entry is on, and how far its submission has got.

enum PracticeEntryStage {
  case record, reflect, check, receipt, details

  static func initial(for entry: LocalPracticeEntry, section: String?) -> Self {
    if section == "feedback" || entry.status == .reviewed { return .details }
    if entry.status != .draft { return .receipt }
    if section == "guided-check" { return .check }
    return entry.artifacts.isEmpty || section == "guided-record" ? .record : .reflect
  }
}

/// Delivery state comes from durable work and authoritative entry status, never upload completion alone.
enum PracticeDeliveryState: Equatable {
  case unqueued, queued, sending, failed, submitted, reviewed

  static func resolve(
    status: EntryStatus, submission: DeliveryProgress?, hasFailedRecording: Bool, isOnline: Bool
  ) -> Self {
    if status == .reviewed { return .reviewed }
    if status == .submitted { return .submitted }
    guard let submission else { return .unqueued }
    if submission == .failed || hasFailedRecording { return .failed }
    return isOnline ? .sending : .queued
  }

  var title: String {
    switch self {
    case .unqueued: String(localized: "Not submitted yet")
    case .queued: String(localized: "Waiting for a connection")
    case .sending: String(localized: "Being sent")
    case .failed: String(localized: "Not sent")
    case .submitted: String(localized: "Submitted")
    case .reviewed: String(localized: "Feedback received")
    }
  }
}

enum MarkSource: Equatable {
  case own
  case feedback(String)
}

/// Takes over a reflection that changed elsewhere, unless something was typed here meanwhile.
func rebasedReflection(typed: String, previous: String?, current: String?) -> String {
  typed == (previous ?? "") ? current ?? "" : typed
}
