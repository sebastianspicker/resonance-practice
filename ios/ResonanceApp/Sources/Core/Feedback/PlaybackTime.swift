import Foundation

// One written form for every position and length in a recording: 0:42, 12:05, 1:04:20.

enum PlaybackTime {
    static func text(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        return text(Int(min(seconds, 359_999).rounded(.down)))
    }

    static func text(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3_600
        let minutes = total % 3_600 / 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, total % 60)
        }
        return String(format: "%d:%02d", minutes, total % 60)
    }
}
