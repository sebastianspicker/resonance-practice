import Foundation
import os

/// What an error means for the person. Technical wording stays in the log.
enum ErrorText {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "resonance", category: "Errors")

    static func message(for error: Error) -> String {
        logger.error("\(String(describing: error), privacy: .private)")
        return switch error {
        case let error as APIError:
            SyncErrorText.message(for: error.error.code)
        case let error as URLError:
            message(for: error)
        case is KeychainStoreError, is AuthSessionPersistenceError, is LocalProfileLifecycleError,
             is FileStoreError, is SyncError, is DecodingError, is EncodingError:
            String(localized: "This could not be completed. Unlock the device and try again.")
        default:
            // The app's other errors are localized, and the system translates its own.
            error.localizedDescription
        }
    }

    private static func message(for error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            String(localized: "You are offline. Try again when you are connected.")
        case .userAuthenticationRequired:
            String(localized: "Your session has ended. Sign in again to continue.")
        default:
            String(localized: "The server cannot be reached. Try again in a few minutes.")
        }
    }
}
