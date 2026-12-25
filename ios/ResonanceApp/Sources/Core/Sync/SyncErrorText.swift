import Foundation

/// What failed work means for the person, and what they can do. Input is the code stored with the queue item.
enum SyncErrorText {
    static func message(for code: String?, task: SyncTaskType? = nil) -> String {
        if task == .deleteEntry, code == SyncErrorCode.versionConflict {
            return String(localized: "The submission changed after you loaded it. Discard this deletion, open the submission again and delete it there.")
        }
        return message(forCode: code)
    }

    private static func message(forCode code: String?) -> String {
        switch code {
        case SyncErrorCode.offline:
            String(localized: "There is no connection. It is sent as soon as you are online.")
        case SyncErrorCode.timeout, SyncErrorCode.network, "UPLOAD_RETRY_LATER", "STORAGE_UNAVAILABLE", "INTERNAL_ERROR":
            String(localized: "The server could not be reached. Everything is saved on this device.")
        case "RATE_LIMITED":
            String(localized: "Too many requests at once. Wait a moment and try again.")
        case "CONSENT_REQUIRED":
            String(localized: "Confirm first that everyone in the recording agrees.")
        case SyncErrorCode.versionConflict:
            String(localized: "This entry was changed on another device. Open it to choose a version.")
        case SyncErrorCode.recordingNotUploaded:
            String(localized: "A recording of this entry has not been transferred yet. Send it again or remove it.")
        case SyncErrorCode.changeNotSent:
            String(localized: "A change to this entry has to be sent first. Try again.")
        case SyncErrorCode.entryNotSynced:
            String(localized: "The entry itself has to be sent first. Try again.")
        case SyncErrorCode.fileMissing:
            String(localized: "The recording file is no longer on this device. Remove the recording and record again.")
        case SyncErrorCode.fileUnreadable, "UPLOAD_INVALID":
            String(localized: "The recording file is damaged or has an unsupported format. Remove it and record again.")
        case SyncErrorCode.fileLocked:
            String(localized: "The recording can be sent once the device is unlocked.")
        case "MISSING_AUTH", "INVALID_TOKEN", "INVALID_REFRESH", "REFRESH_REVOKED", "REFRESH_MISMATCH", "REFRESH_ALREADY_USED":
            String(localized: "Your session has ended. Sign in again to continue.")
        case "INVALID_ROLE", "STUDENT_ONLY", "TEACHER_ONLY", "TEACHER_REQUIRED", "ENTRY_ACCESS_DENIED", "COURSE_ACCESS_DENIED":
            String(localized: "You do not have access to this entry any more. Ask the course teacher.")
        case "NOT_FOUND", "ENTRY_NOT_FOUND", "ENTRY_DELETED", "ARTIFACT_NOT_FOUND", "COURSE_NOT_FOUND":
            String(localized: "This entry no longer exists on the server.")
        case "ENTRY_LOCKED":
            String(localized: "The entry has already been submitted and cannot be changed.")
        case "ENTRY_NOT_SUBMITTED":
            String(localized: "The entry has not been submitted, so it cannot get feedback.")
        case "VALIDATION_ERROR", "INVALID_TARGET", SyncErrorCode.invalidLocalData:
            String(localized: "The server did not accept this change. Check the entry and try again.")
        case let code?:
            String(localized: "This could not be sent. Try again. (\(code))")
        case nil:
            String(localized: "This could not be sent. Try again.")
        }
    }
}
