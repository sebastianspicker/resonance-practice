import Foundation

extension SyncQueueItem {
    private var payload: OutboxPayload? {
        taskType.flatMap { try? OutboxEnvelope.decode(payloadJSON: payloadJSON, taskType: $0).envelope.payload }
    }

    /// The entry this work belongs to, if it names one.
    var entryID: String? { payload?.entryID }

    /// The recording this upload is about.
    var artifactID: String? {
        guard case let .artifact(artifact)? = payload else { return nil }
        return artifact.artifactId
    }
}

// Answers "what is still on its way?" from the stored queue, so that no screen has to remember it.

enum DeliveryProgress: Equatable {
    case waiting, failed
}

enum FeedbackDelivery: Equatable {
    case waiting, failed, sent
}

@MainActor
enum OutboxSummary {
    /// Queued submissions of one owner by entry ID.
    static func submissions(in items: [SyncQueueItem], ownerId: String) -> [String: DeliveryProgress] {
        progress(of: .submitEntry, in: items, ownerId: ownerId) { $0.entryID }
    }

    /// Submitted work that a teacher deleted here and that the server has not confirmed yet.
    static func deletions(in items: [SyncQueueItem], ownerId: String) -> [String: DeliveryProgress] {
        progress(of: .deleteEntry, in: items, ownerId: ownerId) { $0.entryID }
    }

    /// State of feedback written on this device, by the ID of the entry or recording it is about.
    /// Feedback without a queue item has been accepted by the server.
    static func feedback(
        in items: [SyncQueueItem], written: [LocalFeedback], ownerId: String
    ) -> [String: FeedbackDelivery] {
        var result: [String: FeedbackDelivery] = [:]
        for feedback in written where feedback.parentEntry == nil { result[feedback.targetId] = .sent }
        for (target, progress) in progress(of: .postFeedback, in: items, ownerId: ownerId, key: { $0.targetID }) {
            result[target] = progress == .failed ? .failed : .waiting
        }
        return result
    }

    private static func progress(
        of type: SyncTaskType, in items: [SyncQueueItem], ownerId: String, key: (OutboxPayload) -> String?
    ) -> [String: DeliveryProgress] {
        var result: [String: DeliveryProgress] = [:]
        for item in items where item.taskType == type && item.ownerId == ownerId {
            guard let decoded = try? OutboxEnvelope.decode(payloadJSON: item.payloadJSON, taskType: type),
                  let id = key(decoded.envelope.payload) else { continue }
            if item.queueStatus == .failed || result[id] == .failed {
                result[id] = .failed
            } else {
                result[id] = .waiting
            }
        }
        return result
    }
}
