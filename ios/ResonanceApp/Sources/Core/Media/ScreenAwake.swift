import UIKit

/// Keeps the screen on while something runs that a locked device would end. Several reasons can hold at
/// once, so the end of an upload does not let the screen lock during a recording.
@MainActor
enum ScreenAwake {
    enum Reason { case recording, camera, videoImport, upload }

    private static var reasons: Set<Reason> = []

    static func hold(_ reason: Reason) {
        reasons.insert(reason)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func release(_ reason: Reason) {
        reasons.remove(reason)
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
