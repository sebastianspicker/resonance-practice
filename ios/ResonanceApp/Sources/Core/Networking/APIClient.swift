import Foundation

/// Shared authenticated API transport whose endpoint groups use the same URL session.
@MainActor
final class APIClient {
  static let defaultMaxResponseBytes = 8 * 1024 * 1024

  let session: URLSession
  let maxResponseBytes: Int

  /// Journal text, feedback and names must not stay behind in a cache file after local data was deleted.
  static func privateConfiguration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    return configuration
  }

  init(
    session: URLSession = URLSession(configuration: APIClient.privateConfiguration()),
    maxResponseBytes: Int = APIClient.defaultMaxResponseBytes
  ) {
    precondition(maxResponseBytes > 0)
    self.session = session
    self.maxResponseBytes = maxResponseBytes
  }
}
