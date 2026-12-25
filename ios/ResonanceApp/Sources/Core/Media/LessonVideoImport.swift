import AVFoundation
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

// Brings a lesson video from Files or Photos into the media folder, smaller if one upload could not hold it.

enum LessonVideoImport {
    enum ImportError: LocalizedError {
        case tooLong(minutes: Int)
        case unreadable
        case notConverted

        var errorDescription: String? {
            switch self {
            case let .tooLong(minutes):
                String(localized: "This video is too long, even in lower quality. It has \(minutes) minutes. Import a shorter part.")
            case .unreadable:
                String(localized: "This video cannot be read. Choose another file.")
            case .notConverted:
                String(localized: "The video could not be made smaller. Keep the app open, check the free space and try again.")
            }
        }
    }

    struct ImportedVideo {
        let url: URL
        let durationSeconds: Int
    }

    /// Smaller versions, best first. The first one that fits is used.
    private static let presets = [
        AVAssetExportPreset1280x720, AVAssetExportPreset960x540, AVAssetExportPreset640x480
    ]

    /// Runs off the main actor, because a provider may deliver a large file slowly.
    nonisolated static func bring(_ source: URL, forEntry entryId: String) async throws -> ImportedVideo {
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: source)
        guard let (isPlayable, duration) = try? await asset.load(.isPlayable, .duration), isPlayable,
              duration.seconds.isFinite, duration.seconds > 0 else { throw ImportError.unreadable }
        let seconds = max(1, Int(duration.seconds.rounded()))
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let destination: URL
        if Int64(size) <= ServerLimits.maxUploadSizeBytes {
            let fileExtension = source.pathExtension.isEmpty ? "mp4" : source.pathExtension
            destination = FileStore.createVideoFileURL(entryId: entryId, fileExtension: fileExtension)
            try FileManager.default.copyItem(at: source, to: destination)
        } else {
            destination = FileStore.createVideoFileURL(entryId: entryId)
            try await reduce(asset, to: destination, seconds: seconds)
        }
        FileStore.setFileProtection(url: destination)
        return ImportedVideo(url: destination, durationSeconds: seconds)
    }

    private nonisolated static func reduce(_ asset: AVURLAsset, to destination: URL, seconds: Int) async throws {
        for preset in presets {
            guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            export.outputURL = destination
            export.outputFileType = .mp4
            export.shouldOptimizeForNetworkUse = true
            if let estimate = try? await export.estimatedOutputFileLengthInBytes,
               estimate > ServerLimits.maxUploadSizeBytes { continue }
            await export.export()
            let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let isComplete = export.status == .completed && size > 0
            if isComplete, Int64(size) <= ServerLimits.maxUploadSizeBytes { return }
            FileStore.deleteFileIfExists(atPath: destination.path)
            try Task.checkCancellation()
            // Only a finished file says something about its length. This one was interrupted.
            guard isComplete else { throw ImportError.notConverted }
        }
        throw ImportError.tooLong(minutes: max(1, seconds / 60))
    }
}

/// A video chosen in Photos, received as a file and never held in memory.
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // The received file disappears when this closure returns.
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }

    func deleteTemporaryCopy() { try? FileManager.default.removeItem(at: url) }
}
