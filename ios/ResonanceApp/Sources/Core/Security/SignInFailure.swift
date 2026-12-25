import Foundation

/// Why a sign-in failed, in terms of what the person can do about it.
enum SignInFailure: Equatable {
    case offline
    case serverUnreachable
    case insecureConnection
    case tooManyAttempts
    case expired
    case denied
    case noAccount
    case providerUnavailable
    case misconfigured(reference: String?)
    case serverProblem(reference: String?)
    case credentialsNotSaved

    init(_ error: Error) {
        switch error {
        case let error as APIError: self = Self.failure(for: error.error)
        case let error as URLError: self = Self.failure(for: error)
        case is KeychainStoreError, is AuthSessionPersistenceError, is CocoaError: self = .credentialsNotSaved
        default: self = .serverProblem(reference: nil)
        }
    }

    /// The fixed reasons the server appends to the callback address. Unknown text is never shown.
    init(callbackReason: String) {
        switch callbackReason {
        case "access_denied": self = .denied
        case "expired": self = .expired
        case "provider_unavailable": self = .providerUnavailable
        case "rate_limited": self = .tooManyAttempts
        default: self = .serverProblem(reference: nil)
        }
    }

    private static func failure(for body: APIError.APIErrorBody) -> Self {
        switch body.code {
        case "RATE_LIMITED": .tooManyAttempts
        case "INVALID_CODE": .expired
        case "USER_NOT_FOUND": .noAccount
        case "VALIDATION_ERROR", "AUTH_NOT_CONFIGURED", "DEV_AUTH_LOCAL_ONLY", "NOT_FOUND":
            .misconfigured(reference: body.requestId)
        default: .serverProblem(reference: body.requestId)
        }
    }

    private static func failure(for error: URLError) -> Self {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: .offline
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed: .serverUnreachable
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .appTransportSecurityRequiresSecureConnection:
            .insecureConnection
        default: .serverProblem(reference: nil)
        }
    }

    var message: String {
        switch self {
        case .offline:
            String(localized: "You are offline. Connect to the internet and sign in again.")
        case .serverUnreachable:
            String(localized: "The server cannot be reached. Try again in a few minutes.")
        case .insecureConnection:
            String(localized: "No secure connection to the server was possible. Check the network you are using.")
        case .tooManyAttempts:
            String(localized: "Too many sign-ins from this network. Wait a minute and try again.")
        case .expired:
            String(localized: "This sign-in took too long. Sign in again.")
        case .denied:
            String(localized: "The sign-in was declined.")
        case .noAccount:
            String(localized: "This account is not set up here. Contact your course administrator.")
        case .providerUnavailable:
            String(localized: "The sign-in service of your institution is not available. Try again later.")
        case let .misconfigured(reference):
            Self.append(reference, to: String(localized: "Sign-in is not set up correctly on the server."))
        case let .serverProblem(reference):
            Self.append(reference, to: String(localized: "The server had a problem. Try again later."))
        case .credentialsNotSaved:
            String(localized: "Your sign-in could not be saved on this device. Unlock the device and try again.")
        }
    }

    private static func append(_ reference: String?, to message: String) -> String {
        guard let reference else { return message }
        return message + " " + String(localized: "Request ID: \(reference)")
    }
}
