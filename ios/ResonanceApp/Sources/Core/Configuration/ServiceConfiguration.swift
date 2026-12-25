import Foundation

// Centralizes validated runtime endpoints and security identity for Core services.
enum ServiceConfiguration {
    private static let loopbackAPIBaseURL = URL(string: "http://localhost:4000")!

    /// The server of this build, or nil if an installed build was made without one.
    static let configuredAPIBaseURL = resolveAPIBaseURL(
        environment: ProcessInfo.processInfo.environment["RESONANCE_API_BASE"],
        bundled: Bundle.main.object(forInfoDictionaryKey: "ResonanceAPIBaseURL") as? String,
        isDevelopmentBuild: isDevelopmentBuild
    )

    /// Sign-in is blocked before any request while no server is configured, so the fallback is never used
    /// by an installed build.
    static let apiBaseURL = configuredAPIBaseURL ?? loopbackAPIBaseURL

    private static var isDevelopmentBuild: Bool {
#if DEBUG
        true
#else
        false
#endif
    }

    /// A development build takes the scheme's variable, then the build setting, then the local server.
    /// An installed build takes only its build setting, and only over HTTPS.
    static func resolveAPIBaseURL(environment: String?, bundled: String?, isDevelopmentBuild: Bool) -> URL? {
        guard isDevelopmentBuild else {
            return validOrigin(bundled).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
        }
        return validOrigin(environment) ?? validOrigin(bundled) ?? loopbackAPIBaseURL
    }

    /// Accepts an address without credentials, path, query or fragment, because API routes start at the root.
    private static func validOrigin(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
              let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil,
              url.user == nil,
              url.password == nil,
              url.path.isEmpty || url.path == "/",
              url.query == nil,
              url.fragment == nil else {
            return nil
        }
        return url
    }

    static let authCallbackScheme = "resonance"
    static let authCallbackURL = URL(string: "resonance://auth-callback")!

    static func authLoginURL(codeChallenge: String) -> URL {
        var components = URLComponents(url: apiBaseURL.appendingPathComponent("auth/login"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "app_code_challenge", value: codeChallenge)]
        return components?.url ?? apiBaseURL.appendingPathComponent("auth/login")
    }

    static func isExpectedAuthCallback(_ url: URL) -> Bool {
        let expected = authCallbackURL
        return url.scheme?.lowercased() == expected.scheme?.lowercased()
            && url.host?.lowercased() == expected.host?.lowercased()
            && url.port == expected.port
            && url.path == expected.path
            && url.user == nil
            && url.password == nil
    }

    static func apiV1URL(path: String) -> URL {
        guard var components = URLComponents(url: apiBaseURL, resolvingAgainstBaseURL: false) else {
            return apiBaseURL
        }
        components.path = "/api/v1/\(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
        return components.url ?? apiBaseURL
    }
    static let keychainNamespace: String = {
        let base = apiBaseURL.absoluteString.lowercased()
        let sanitized = base
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return sanitized.isEmpty ? "resonance-default" : "resonance-\(sanitized)"
    }()
}
