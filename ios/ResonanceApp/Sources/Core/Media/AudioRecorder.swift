import Foundation
// AVFoundation re-exports the AVFAudio symbols used here; the analyzer does not attribute them.
// swiftlint:disable:next unused_import
import AVFoundation
import os
import UIKit

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "resonance", category: "AudioRecorder")

/// A closed recording file, judged by the file itself and not by what the screen last showed.
struct FinishedRecording: Equatable {
    let url: URL
    let durationSeconds: Int

    /// Nil only if there is nothing to keep. A file that cannot be read stays, with the measured time.
    static func inspect(_ url: URL, meteredSeconds: TimeInterval) -> FinishedRecording? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size > 0 else { return nil }
        var seconds = meteredSeconds
        if let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 {
            seconds = Double(file.length) / file.fileFormat.sampleRate
        }
        return FinishedRecording(url: url, durationSeconds: max(1, Int(seconds.rounded())))
    }
}

@MainActor
final class AudioRecorder: NSObject, ObservableObject {
    enum RecorderError: LocalizedError {
        case failedToStart
        case storageFull

        var errorDescription: String? {
            switch self {
            case .failedToStart: String(localized: "The recording could not be started.")
            case .storageFull: String(localized: "Less than 200 MB are free on this device. Free some space before recording.")
            }
        }
    }

    /// Why a recording ended without the person stopping it.
    enum UnexpectedStop: Equatable {
        case interrupted, storageOrEncoder, sizeLimit
    }

    @Published var isRecording: Bool = false
    @Published var duration: TimeInterval = 0
    /// Normalized 0…1 average input level for live feedback (not stored as analysis).
    @Published private(set) var averageLevel: Double = 0
    /// Set when the system ended the take. The file is closed and complete up to that point.
    @Published private(set) var unexpectedStop: UnexpectedStop?

    private var recorder: AVAudioRecorder?
    private(set) var lastURL: URL?
    private var timer: Timer?
    private var interruptionObserver: NSObjectProtocol?

    /// Below the server's limit, so that a very long take ends early instead of being refused.
    private static let maximumFileBytes: UInt64 = 95_000_000

    func startRecording(to url: URL) throws {
        guard RecordingBudget.hasFreeSpace(RecordingBudget.minimumFreeBytesForAudio, at: url) else {
            throw RecorderError.storageFull
        }
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)

        do {
            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder?.isMeteringEnabled = true
            recorder?.delegate = self
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }

        guard recorder?.record() == true else {
            recorder = nil
            lastURL = nil
            averageLevel = 0
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw RecorderError.failedToStart
        }

        lastURL = url
        unexpectedStop = nil
        isRecording = true
        // Nobody touches the screen while playing, and a locked screen would end the take.
        ScreenAwake.hold(.recording)
        observeInterruptions()
        startTimer()
    }

    /// Closes the file. The result is nil if nothing was recorded.
    @discardableResult
    func stopRecording() -> FinishedRecording? {
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        averageLevel = 0
        stopTimer()
        ScreenAwake.release(.recording)
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        interruptionObserver = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            logger.warning("Failed to deactivate audio session after recording: \(error.localizedDescription)")
        }
        guard let lastURL else { return nil }
        FileStore.setFileProtection(url: lastURL)
        return FinishedRecording.inspect(lastURL, meteredSeconds: duration)
    }

    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.reportUnexpectedStop(.interrupted) }
        }
    }

    private func reportUnexpectedStop(_ reason: UnexpectedStop) {
        guard isRecording, unexpectedStop == nil else { return }
        unexpectedStop = reason
    }

    private func startTimer() {
        duration = 0
        averageLevel = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateMeters() }
        }
    }

    private func updateMeters() {
        // After an internal stop `currentTime` falls back to 0; the last real value stays.
        guard let recorder, recorder.isRecording else { return }
        let previousSecond = Int(duration)
        duration = max(duration, recorder.currentTime)
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        // Map typical speech/instrument range (~-50…0 dB) into 0…1.
        averageLevel = min(max(Double((power + 50) / 50), 0.02), 1)
        if Int(duration) != previousSecond, Int(duration).isMultiple(of: 10),
           Self.fileSize(of: recorder.url) >= Self.maximumFileBytes {
            reportUnexpectedStop(.sizeLimit)
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private static func fileSize(of url: URL) -> UInt64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
    }
}

extension AudioRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.reportUnexpectedStop(.storageOrEncoder) }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in self?.reportUnexpectedStop(.storageOrEncoder) }
    }
}
