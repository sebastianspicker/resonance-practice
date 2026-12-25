@preconcurrency import AVFoundation
import Combine
import Foundation
import UIKit

// Owns permission checks, capture-session configuration, and one lesson recording at a time.

@MainActor
final class LessonCameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published private(set) var isSessionReady = false
    @Published private(set) var take = LessonTakeState.idle
    @Published private(set) var elapsedSeconds = 0
    @Published private(set) var remainingSeconds = RecordingBudget.expectedMinutes * 60
    @Published private(set) var audioLevel = 0.0
    /// Why the camera cannot film right now. Cleared when it can again.
    @Published private(set) var problem: String?
    @Published private(set) var needsPermission = false
    @Published private(set) var hasMicrophone = true
    /// What happened to the last take, for example why it ended early.
    @Published private(set) var notice: String?

    private let sessionQueue = DispatchQueue(label: "resonance.lesson-camera.session")
    private let movieOutput: AVCaptureMovieFileOutput = {
        let output = AVCaptureMovieFileOutput()
        output.maxRecordedFileSize = RecordingBudget.maximumBytes
        output.minFreeDiskSpaceLimit = 50_000_000
        // A crash loses at most this much. Shorter fragments would exceed the server's limit of file sections.
        output.movieFragmentInterval = CMTime(value: 60, timescale: 1)
        return output
    }()
    private var videoDevice: AVCaptureDevice?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var sessionSubscriptions: Set<AnyCancellable> = []
    private var timer: Timer?
    private var discardsWhenFinished = false
    /// Set when the screen went away without a decision about the take.
    private var handOver: ((URL, Int) -> Void)?

    // MARK: - Session

    /// Requests camera and microphone access before configuring a usable recording session.
    func prepare() async {
        guard !isSessionReady else { return }
        let hasVideo = await requestAccess(for: .video)
        let hasAudio = await requestAccess(for: .audio)
        guard !Task.isCancelled else { return }
        hasMicrophone = hasAudio
        guard hasVideo else {
            needsPermission = true
            problem = String(localized: "Allow the camera in Settings to film a lesson.")
            return
        }
        observeSession()
        let device = await configureSession(includeAudio: hasAudio)
        // The screen was closed while the camera started.
        guard !Task.isCancelled else { return stopSession() }
        guard let device else {
            problem = String(localized: "This device has no camera that can be used. Import a video instead.")
            return
        }
        videoDevice = device
        isSessionReady = true
        followRotation()
        startTimer()
        // Nobody touches the screen during a lesson, and a locked screen would end the take.
        ScreenAwake.hold(.camera)
    }

    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        guard previewLayer !== layer else { return }
        previewLayer = layer
        followRotation()
    }

    func stopSession() {
        timer?.invalidate()
        timer = nil
        sessionSubscriptions.removeAll()
        ScreenAwake.release(.camera)
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    // MARK: - Recording

    /// False if the camera is not ready or a take is still there. Nothing is deleted here.
    @discardableResult
    func startRecording(to url: URL) -> Bool {
        guard isSessionReady, problem == nil, take == .idle else { return false }
        guard RecordingBudget.hasFreeSpace(RecordingBudget.minimumFreeBytesForVideo, at: url) else {
            notice = String(localized: "Less than 400 MB are free on this device. Free some space before filming.")
            return false
        }
        notice = nil
        elapsedSeconds = 0
        discardsWhenFinished = false
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
           let connection = movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        take = .recording
        movieOutput.startRecording(to: url, recordingDelegate: self)
        return true
    }

    func stopRecording() {
        guard take == .recording else { return }
        take = .finishing
        movieOutput.stopRecording()
    }

    /// Deletes the take. A running one is stopped first and deleted as soon as its file is closed.
    func discardTake() {
        switch take {
        case .idle: break
        case .recording:
            discardsWhenFinished = true
            stopRecording()
        case .finishing: discardsWhenFinished = true
        case let .finished(url, _):
            FileStore.deleteFileIfExists(atPath: url.path)
            take = .idle
        }
    }

    /// The screen goes away although nobody decided about the take, for example because the session ended.
    /// The take is closed first and then handed over. Until then this object keeps itself alive.
    func leave(handingOver attach: @escaping (URL, Int) -> Void) {
        guard take.hasUnsavedVideo else { return stopSession() }
        handOver = { [self] url, seconds in
            attach(url, seconds)
            stopSession()
        }
        stopRecording()
        handOverIfFinished()
    }

    private func handOverIfFinished() {
        guard let handOver, take != .recording, take != .finishing else { return }
        self.handOver = nil
        if case let .finished(url, seconds) = take { handOver(url, seconds) } else { stopSession() }
    }

    private func finish(_ url: URL, reported seconds: Double, error: NSError?) async {
        guard !discardsWhenFinished else {
            discardsWhenFinished = false
            FileStore.deleteFileIfExists(atPath: url.path)
            take = .idle
            return
        }
        // Even after a failure everything up to the last complete section can usually be played.
        let isComplete = error == nil || error?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        var duration = seconds
        if !isComplete {
            guard let playable = await Self.playableSeconds(of: url) else {
                FileStore.deleteFileIfExists(atPath: url.path)
                notice = String(localized: "The video could not be saved. Film it again.")
                take = .idle
                return
            }
            duration = playable
        }
        guard !discardsWhenFinished else { return await finish(url, reported: seconds, error: error) }
        FileStore.setFileProtection(url: url)
        let whole = max(1, Int((duration.isFinite && duration > 0 ? duration : Double(elapsedSeconds)).rounded()))
        if let error { notice = Self.notice(for: error, length: PlaybackTime.text(whole)) }
        take = .finished(url, seconds: whole)
    }

    private nonisolated static func playableSeconds(of url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let (isPlayable, duration) = try? await asset.load(.isPlayable, .duration), isPlayable,
              duration.seconds.isFinite, duration.seconds > 0 else { return nil }
        return duration.seconds
    }

    private static func notice(for error: NSError, length: String) -> String {
        switch AVError.Code(rawValue: error.code) {
        case .maximumFileSizeReached:
            String(localized: "The video reached its size limit at \(length). Everything up to there is kept.")
        case .diskFull:
            String(localized: "The device is full. The video is kept up to \(length).")
        default:
            String(localized: "Filming was interrupted at \(length). Everything up to there is kept.")
        }
    }

    // MARK: - Configuration

    private func requestAccess(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: mediaType)
        default: false
        }
    }

    private func configureSession(includeAudio: Bool) async -> AVCaptureDevice? {
        let session = session
        let movieOutput = movieOutput
        return await withCheckedContinuation { continuation in
            sessionQueue.async {
                let camera = Self.configure(session, movieOutput: movieOutput, includeAudio: includeAudio)
                if camera != nil { session.startRunning() }
                continuation.resume(returning: camera)
            }
        }
    }

    private nonisolated static func configure(
        _ session: AVCaptureSession, movieOutput: AVCaptureMovieFileOutput, includeAudio: Bool
    ) -> AVCaptureDevice? {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
              let cameraInput = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(cameraInput) else { return nil }
        session.addInput(cameraInput)
        if includeAudio, let microphone = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input) {
            session.addInput(input)
        }
        guard session.canAddOutput(movieOutput) else { return nil }
        session.addOutput(movieOutput)
        limitBitRate(of: movieOutput)
        return camera
    }

    /// The system's own bit rate would fill an upload in about two minutes.
    private nonisolated static func limitBitRate(of output: AVCaptureMovieFileOutput) {
        if let video = output.connection(with: .video) {
            let supported = output.supportedOutputSettingsKeys(for: video)
            var settings: [String: Any] = [:]
            if supported.contains(AVVideoCodecKey) {
                settings[AVVideoCodecKey] = output.availableVideoCodecTypes.contains(.hevc)
                    ? AVVideoCodecType.hevc : AVVideoCodecType.h264
            }
            if supported.contains(AVVideoCompressionPropertiesKey) {
                settings[AVVideoCompressionPropertiesKey] = [
                    AVVideoAverageBitRateKey: RecordingBudget.videoBitsPerSecond
                ]
            }
            if !settings.isEmpty { output.setOutputSettings(settings, for: video) }
        }
    }

    // MARK: - Following the device

    /// Keeps preview and video upright, whichever way the device stands.
    private func followRotation() {
        guard let videoDevice, let previewLayer else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: videoDevice, previewLayer: previewLayer)
        rotation = coordinator
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor [weak self] in
                guard let connection = self?.previewLayer?.connection,
                      connection.isVideoRotationAngleSupported(angle) else { return }
                connection.videoRotationAngle = angle
            }
        }
    }

    private func observeSession() {
        let center = NotificationCenter.default
        center.publisher(for: AVCaptureSession.wasInterruptedNotification, object: session)
            .map { $0.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] reason in MainActor.assumeIsolated { self?.interrupted(reason) } }
            .store(in: &sessionSubscriptions)
        center.publisher(for: AVCaptureSession.interruptionEndedNotification, object: session)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.problem = nil } }
            .store(in: &sessionSubscriptions)
        center.publisher(for: AVCaptureSession.runtimeErrorNotification, object: session)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.restartSession() } }
            .store(in: &sessionSubscriptions)
    }

    private func interrupted(_ rawReason: Int?) {
        problem = switch rawReason.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:)) {
        case .videoDeviceNotAvailableWithMultipleForegroundApps:
            String(localized: "The camera works only while Resonance fills the screen.")
        case .videoDeviceNotAvailableDueToSystemPressure:
            String(localized: "The device is too warm to film. Let it cool down.")
        case .audioDeviceInUseByAnotherClient, .videoDeviceInUseByAnotherClient:
            String(localized: "Another app or a call is using the camera or the microphone.")
        default:
            String(localized: "The camera is not available right now.")
        }
    }

    private func restartSession() {
        sessionQueue.async { [weak self, session] in
            if !session.isRunning { session.startRunning() }
            let isRunning = session.isRunning
            Task { @MainActor [weak self] in
                self?.problem = isRunning
                    ? nil : String(localized: "The camera stopped working. Close this screen and open it again.")
            }
        }
    }

    // MARK: - Meters

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMeters() }
        }
    }

    private func updateMeters() {
        if let channel = movieOutput.connection(with: .audio)?.audioChannels.first {
            audioLevel = min(max(Double(channel.averagePowerLevel + 50) / 50, 0), 1)
        }
        guard take == .recording else { return }
        let recorded = movieOutput.recordedDuration.seconds
        guard recorded.isFinite, Int(recorded) != elapsedSeconds else { return }
        elapsedSeconds = Int(recorded)
        remainingSeconds = RecordingBudget.remainingSeconds(
            recordedBytes: movieOutput.recordedFileSize, elapsed: recorded)
    }
}

extension LessonCameraController: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        let seconds = output.recordedDuration.seconds
        let error = error as NSError?
        let path = outputFileURL.path
        Task { @MainActor [weak self] in
            // Without a decision this object keeps itself alive, so it is gone only after "Delete video".
            guard let self else { FileStore.deleteFileIfExists(atPath: path); return }
            await self.finish(outputFileURL, reported: seconds, error: error)
            self.handOverIfFinished()
        }
    }
}
