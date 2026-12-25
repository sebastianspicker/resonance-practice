import Foundation

/// What happens to a queue item after the server answered its command.
enum CommandOutcome {
    case finished
    /// The intent still stands, but it needs a new command.
    case sendAgain(OutboxPayload)
}

@MainActor
final class TaskExecutor {
    let apiClient: APIClient
    let store: QueueStore
    let session: URLSession

    init(apiClient: APIClient, store: QueueStore, session: URLSession) {
        self.apiClient = apiClient
        self.store = store
        self.session = session
    }
}
