import AVFoundation
import Combine
import Foundation

// Plays practice audio and lesson videos, from this device or from the server, for students and teachers.

/// Prefers the protected local file and asks for a short-lived address only when it is needed.
@MainActor
struct RecordingSource {
    let apiClient: APIClient
    let authManager: AuthManager
    var fileManager: FileManager = .default

    func url(artifactID: String, localPath: String = "") async throws -> URL {
        if !localPath.isEmpty, fileManager.fileExists(atPath: localPath) {
            return URL(fileURLWithPath: localPath)
        }
        return try await authManager.withAccessToken { [apiClient] token in
            try await apiClient.fetchArtifactDownloadURL(accessToken: token, artifactId: artifactID).downloadUrl
        }
    }
}

/// One recording at a time. Everything published follows the actual player, so a phone call or
/// unplugged headphones show up as a pause.
@MainActor
final class RecordingPlayer: ObservableObject {
    @Published private(set) var recordingID: String?
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var errorMessage: String?

    /// For `VideoPlayer`. Control playback through this object.
    let player: AVPlayer

    private var resolve: (() async throws -> URL)?
    private var loadTask: Task<Void, Never>?
    private var renewedAt: Date?
    /// Jumps this object asked for and the player has not finished.
    private var pendingSeeks = 0
    private var wantsToPlay = false
    private var timeObservation: TimeObservation?
    private var subscriptions: Set<AnyCancellable> = []
    private var itemSubscriptions: Set<AnyCancellable> = []
    private let activateAudioSession: @MainActor (Bool) -> Void

    init(
        player: AVPlayer = AVPlayer(),
        activateAudioSession: @escaping @MainActor (Bool) -> Void = RecordingPlayer.setPlaybackSession
    ) {
        self.player = player
        self.activateAudioSession = activateAudioSession
        observePlayer()
    }

    // MARK: - Loading

    /// Prepares a recording. `source` is asked again when a server address has expired meanwhile.
    func load(
        _ id: String, expectedDuration: TimeInterval = 0, at start: TimeInterval = 0, thenPlay: Bool = false,
        source: @escaping () async throws -> URL
    ) {
        stop()
        recordingID = id
        resolve = source
        duration = expectedDuration
        currentTime = start
        wantsToPlay = thenPlay
        renewedAt = nil
        open()
    }

    /// Tries the same recording again from where it stopped.
    func retry() {
        guard recordingID != nil else { return }
        renewedAt = nil
        open()
    }

    private func open() {
        guard let resolve else { return }
        loadTask?.cancel()
        errorMessage = nil
        isLoading = true
        loadTask = Task { [weak self] in
            do {
                let url = try await resolve()
                try Task.checkCancellation()
                self?.use(AVPlayerItem(url: url))
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
    }

    private func use(_ item: AVPlayerItem) {
        observe(item)
        prepareAudioSession()
        player.replaceCurrentItem(with: item)
        // The position may have been changed while the address was on its way.
        if currentTime > 0 { seek(to: currentTime) }
        if wantsToPlay { play() }
    }

    // MARK: - Transport

    func play() {
        wantsToPlay = true
        guard player.currentItem != nil else {
            if recordingID != nil, !isLoading { retry() }
            return
        }
        activateAudioSession(true)
        if duration > 0, currentTime >= duration - 0.2 { seek(to: 0) }
        player.play()
    }

    func pause() {
        wantsToPlay = false
        player.pause()
    }

    func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    /// Shows the new position at once, also while paused.
    func seek(to time: TimeInterval) {
        let target = min(max(time, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
        currentTime = target
        guard player.currentItem != nil else { return }
        pendingSeeks += 1
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pendingSeeks -= 1 }
        }
    }

    func skip(by seconds: TimeInterval) { seek(to: currentTime + seconds) }

    func play(from time: TimeInterval) {
        seek(to: time)
        play()
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        itemSubscriptions.removeAll()
        let hadItem = player.currentItem != nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        resolve = nil
        recordingID = nil
        wantsToPlay = false
        isLoading = false
        isPlaying = false
        currentTime = 0
        duration = 0
        errorMessage = nil
        if hadItem { activateAudioSession(false) }
    }

    // MARK: - Following the player

    private func observePlayer() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated { self?.isPlaying = status != .paused }
            }
            .store(in: &subscriptions)
        let token = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.show(time.seconds) }
        }
        timeObservation = TimeObservation(player: player, token: token)
#if os(iOS)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .compactMap { $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt }
            .filter { $0 == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.pause() } }
            .store(in: &subscriptions)
#endif
    }

    private func show(_ seconds: TimeInterval) {
        guard isPlaying, seconds.isFinite else { return }
        currentTime = seconds
    }

    /// The video has controls of its own. A mark set after using them has to get the time that is shown.
    private func followJump() {
        guard !isPlaying, pendingSeeks == 0 else { return }
        let seconds = player.currentTime().seconds
        if seconds.isFinite { currentTime = seconds }
    }

    private func observe(_ item: AVPlayerItem) {
        itemSubscriptions.removeAll()
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                MainActor.assumeIsolated {
                    guard let self, let item else { return }
                    self.itemStatusChanged(status, item: item)
                }
            }
            .store(in: &itemSubscriptions)
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] _ in MainActor.assumeIsolated { self?.recover(from: item?.error) } }
            .store(in: &itemSubscriptions)
        center.publisher(for: AVPlayerItem.timeJumpedNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.followJump() } }
            .store(in: &itemSubscriptions)
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }
            .store(in: &itemSubscriptions)
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, item: AVPlayerItem) {
        switch status {
        case .readyToPlay:
            isLoading = false
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 { duration = seconds }
        case .failed:
            recover(from: item.error)
        default:
            break
        }
    }

    private func finish() {
        wantsToPlay = false
        currentTime = duration
        activateAudioSession(false)
    }

    /// Server addresses are valid for 15 minutes. A failure is answered with a fresh address and the
    /// old position. If the fresh one fails within a minute, something else is wrong and is shown.
    private func recover(from error: Error?) {
        if let renewedAt, Date().timeIntervalSince(renewedAt) < 60 {
            fail(error)
            return
        }
        renewedAt = Date()
        open()
    }

    private func fail(_ error: Error?) {
        itemSubscriptions.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        isLoading = false
        wantsToPlay = false
        errorMessage = PlaybackFailure.message(for: error)
        activateAudioSession(false)
    }

    /// Only the category, which stops nobody's music. The video's own play button does not come through
    /// `play()` and would otherwise stay silent with the ring switch off.
    private func prepareAudioSession() {
#if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
#endif
    }

    private static func setPlaybackSession(active: Bool) {
#if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if active { try? session.setCategory(.playback, mode: .default) }
        try? session.setActive(active, options: active ? [] : .notifyOthersOnDeactivation)
#endif
    }
}

/// AVPlayer requires its time observer to be removed before it goes away.
private final class TimeObservation {
    private let player: AVPlayer
    private let token: Any

    init(player: AVPlayer, token: Any) {
        self.player = player
        self.token = token
    }

    deinit { player.removeTimeObserver(token) }
}

enum PlaybackFailure {
    static func message(for error: Error?) -> String {
        if let error = error as? APIError {
            switch error.error.code {
            case "ARTIFACT_NOT_FOUND", "ENTRY_NOT_FOUND":
                return String(localized: "This recording no longer exists.")
            case "ENTRY_ACCESS_DENIED", "COURSE_ACCESS_DENIED", "STUDENT_ONLY", "TEACHER_ONLY":
                return String(localized: "You no longer have access to this recording.")
            default:
                return String(localized: "The recording could not be loaded. Try again.")
            }
        }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return String(localized: "You are offline. The recording plays when you are connected again.")
            case .userAuthenticationRequired:
                return String(localized: "Sign in again to play this recording.")
            default:
                break
            }
        }
        return String(localized: "The recording could not be loaded. Try again.")
    }
}
