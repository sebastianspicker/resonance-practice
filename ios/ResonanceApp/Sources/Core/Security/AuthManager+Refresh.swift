import Foundation

// Coordinates a single shared refresh task so concurrent callers cannot rotate tokens independently.

/// A refreshed session that could not be stored locally; the old refresh token is already rotated.
private struct RefreshedSessionPersistenceError: Error {
  let underlying: Error
}

extension AuthManager {
  /// Server codes that mean the refresh token itself is no longer valid.
  static let refreshRejectionCodes: Set<String> = [
    "INVALID_REFRESH",
    "REFRESH_REVOKED",
    "REFRESH_MISMATCH",
    "REFRESH_ALREADY_USED",
    "USER_NOT_FOUND"
  ]

  /// The access token was refused; a refresh can recover the session.
  static let accessTokenRejectionCodes: Set<String> = ["MISSING_AUTH", "INVALID_TOKEN"]

  /// True only for failures after which the session cannot recover by retrying later.
  /// Network errors, timeouts, rate limits and server errors keep the session.
  static func refreshFailureEndsSession(_ error: Error) -> Bool {
    if error is RefreshedSessionPersistenceError { return true }
    guard let apiError = error as? APIError else { return false }
    return refreshRejectionCodes.contains(apiError.error.code)
  }

  /// Reuses any in-flight refresh and accepts its result only for the originating refresh token.
  /// `force` refreshes even when the local expiry check passes, e.g. after the server rejected
  /// the access token. False if the session could not be renewed.
  @discardableResult
  func refreshIfNeeded(force: Bool = false) async -> Bool {
    guard let session else { return false }
    if let existingTask = refreshTask {
      return await awaitRefreshTask(existingTask, refreshToken: session.refreshToken)
    }
    guard force || isAccessTokenExpired(session.accessToken) else { return true }
    let refreshTaskID = UUID()
    let refreshToken = session.refreshToken
    self.refreshTaskID = refreshTaskID
    let task = Task { [weak self] in
      guard let self else { return }
      defer {
        if self.refreshTaskID == refreshTaskID {
          self.refreshTask = nil
          self.refreshTaskID = nil
        }
      }
      let refreshed = try await self.apiClient.refreshTokens(refreshToken: refreshToken)
      guard !Task.isCancelled, self.session?.refreshToken == refreshToken else { return }
      do {
        try self.persistSession(
          AuthSession(
            accessToken: refreshed.accessToken, refreshToken: refreshed.refreshToken,
            userId: session.userId, displayName: session.displayName,
            globalRole: session.globalRole))
      } catch {
        throw RefreshedSessionPersistenceError(underlying: error)
      }
    }
    refreshTask = task
    return await awaitRefreshTask(task, refreshToken: refreshToken)
  }

  @discardableResult
  func awaitRefreshTask(_ task: Task<Void, Error>, refreshToken: String) async -> Bool {
    do {
      try await task.value
      return true
    } catch {
      guard session?.refreshToken == refreshToken else { return session != nil }
      guard Self.refreshFailureEndsSession(error) else {
        Self.logger.warning(
          "Token refresh failed; keeping session for retry: \(error.localizedDescription)")
        return false
      }
      Self.logger.error("Token refresh rejected, signing out: \(error.localizedDescription)")
      authError = String(localized: "Your session has ended. Sign in again; your entries are still here.")
      signOut(revokingRemoteSession: false)
      return false
    }
  }

  /// Runs a request with a valid access token. If the server refuses the token anyway, it is renewed
  /// once and the request repeated.
  func withAccessToken<Value>(
    _ operation: @MainActor (String) async throws -> Value
  ) async throws -> Value {
    await refreshIfNeeded()
    guard let session else { throw URLError(.userAuthenticationRequired) }
    do {
      return try await operation(session.accessToken)
    } catch let error as APIError where Self.accessTokenRejectionCodes.contains(error.error.code) {
      let isStillCurrent = self.session?.accessToken == session.accessToken
      await refreshIfNeeded(force: isStillCurrent)
      guard let renewed = self.session, renewed.userId == session.userId,
        renewed.accessToken != session.accessToken
      else { throw error }
      return try await operation(renewed.accessToken)
    }
  }

  func isAccessTokenExpired(_ token: String) -> Bool {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count >= 2 else { return true }
    var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(
      of: "_", with: "/")
    let remainder = base64.count % 4
    if remainder != 0 { base64 += String(repeating: "=", count: 4 - remainder) }
    guard let data = Data(base64Encoded: base64),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let exp = json["exp"] as? TimeInterval
    else { return true }
    return Date(timeIntervalSince1970: exp).timeIntervalSinceNow < 60
  }
}
