import Foundation

/// Where one lesson recording stands. Only an idle camera starts, so no take is ever replaced silently.
enum LessonTakeState: Equatable {
    case idle
    case recording
    /// The file is still being closed. Until then it can be neither used nor replaced.
    case finishing
    case finished(URL, seconds: Int)

    var hasUnsavedVideo: Bool { self != .idle }
}

/// How long a lesson video may get. One upload is limited in size, so the bit rate decides the length.
enum RecordingBudget {
    /// Enough for a mostly still picture in 720p, and for music in mono.
    static let videoBitsPerSecond = 800_000
    static let audioBitsPerSecond = 96_000
    /// Room below the server's limit, because the index of the movie is written after the last picture.
    static let maximumBytes = ServerLimits.maxUploadSizeBytes - 5_000_000
    static let minimumFreeBytesForAudio: Int64 = 200_000_000
    /// A whole lesson video has to fit.
    static let minimumFreeBytesForVideo: Int64 = 400_000_000

    /// Expected length of a whole video in minutes, for the text before filming.
    static var expectedMinutes: Int {
        Int(maximumBytes) * 8 / (videoBitsPerSecond + audioBitsPerSecond) / 60
    }

    /// Judges by what the video has needed so far. The first seconds say too little, so they use the plan.
    static func remainingSeconds(recordedBytes: Int64, elapsed: TimeInterval) -> Int {
        let planned = Double(videoBitsPerSecond + audioBitsPerSecond) / 8
        let measured = elapsed >= 10 ? Double(recordedBytes) / elapsed : planned
        return max(0, Int(Double(maximumBytes - recordedBytes) / max(measured, 1)))
    }

    /// False only if the device reports too little space. An unknown amount does not stop anyone.
    static func hasFreeSpace(_ minimum: Int64, at url: URL) -> Bool {
        let values = try? url.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return free >= minimum
    }
}
