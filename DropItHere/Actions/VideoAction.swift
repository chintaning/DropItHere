@preconcurrency import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum VideoOutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case mp4 = "MP4"
    case mov = "MOV"
    case m4v = "M4V"
    case m4a = "M4A (Audio)"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .m4v: return "m4v"
        case .m4a: return "m4a"
        }
    }

    var avFileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4v: return .m4v
        case .m4a: return .m4a
        }
    }
}

enum VideoCompressionPreset: String, CaseIterable, Sendable {
    case hevcLossless = "Visually Lossless (HEVC)"
    case uhd4K = "4K (2160p)"
    case fhd1080p = "1080p (Full HD)"
    case hd720p = "720p (HD)"
    case sd540p = "540p (Compact)"
    case compact = "Compact (Medium)"
    case passthrough = "Original Quality"

    var exportPreset: String {
        switch self {
        case .hevcLossless: return AVAssetExportPresetHEVCHighestQuality
        case .uhd4K: return AVAssetExportPreset3840x2160
        case .fhd1080p: return AVAssetExportPreset1920x1080
        case .hd720p: return AVAssetExportPreset1280x720
        case .sd540p: return AVAssetExportPreset960x540
        case .compact: return AVAssetExportPresetMediumQuality
        case .passthrough: return AVAssetExportPresetHighestQuality
        }
    }

    var filenameSuffix: String {
        switch self {
        case .hevcLossless: return "-hevc"
        case .uhd4K: return "-4k"
        case .fhd1080p: return "-1080p"
        case .hd720p: return "-720p"
        case .sd540p: return "-540p"
        case .compact: return "-compressed"
        case .passthrough: return ""
        }
    }
}

struct VideoAction: DropAction {
    let format: VideoOutputFormat
    let compression: VideoCompressionPreset
    private let tempStorage: TempStorage

    var title: String {
        format == .m4a ? "Extract Audio (M4A)" : "\(compression.rawValue) (\(format.rawValue))"
    }

    var iconName: String {
        format == .m4a ? "waveform" : "film"
    }

    init(
        format: VideoOutputFormat = .mp4,
        compression: VideoCompressionPreset = .hevcLossless,
        tempStorage: TempStorage = .shared
    ) {
        self.format = format
        self.compression = compression
        self.tempStorage = tempStorage
    }

    static func isVideoURL(_ url: URL) -> Bool {
        if let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .movie) || type.conforms(to: .video) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "avi", "mkv", "webm"].contains(ext)
    }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty && urls.contains(where: Self.isVideoURL)
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        try await execute(urls: urls, onProgress: nil)
    }

    func execute(urls: [URL], onProgress: ActionProgressHandler?) async throws -> ActionResult {
        let videoURLs = urls.filter(Self.isVideoURL)
        guard !videoURLs.isEmpty else {
            throw DropActionError.unsupportedInput("No supported video files found.")
        }

        var outputURLs: [URL] = []
        var totalBefore: Int64 = 0
        var totalAfter: Int64 = 0
        var lastBadge: String?
        let totalCount = Double(videoURLs.count)
        let verb = format == .m4a ? "Extracting audio" : "Exporting"
        let progressVerb = format == .m4a ? "Extracting" : "Exporting"

        for (index, url) in videoURLs.enumerated() {
            let beforeSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            totalBefore += beforeSize

            let exportedURL = try await exportVideo(at: url) { fileProgress in
                let overall = (Double(index) + fileProgress) / totalCount
                let pct = Int((overall * 100).rounded())
                onProgress?(overall, "\(progressVerb) \(pct)%")
            }
            let afterSize = (try? exportedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            totalAfter += afterSize

            outputURLs.append(exportedURL)
            lastBadge = ImageAction.formatSavingsBadge(before: beforeSize, after: afterSize)
        }

        onProgress?(1.0, "\(progressVerb) 100%")

        let summaryBadge = outputURLs.count == 1
            ? lastBadge
            : ImageAction.formatSavingsBadge(before: totalBefore, after: totalAfter)

        let message = outputURLs.count == 1
            ? "\(verb): \(outputURLs[0].lastPathComponent) (\(summaryBadge ?? format.rawValue))"
            : "\(verb) \(outputURLs.count) videos (\(summaryBadge ?? format.rawValue))"

        return ActionResult(
            producedURLs: outputURLs,
            badgeText: summaryBadge,
            statusMessage: message
        )
    }

    private func exportVideo(
        at sourceURL: URL,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let desiredPreset = format == .m4a ? AVAssetExportPresetAppleM4A : compression.exportPreset
        let isCompatible = await AVAssetExportSession.compatibility(
            ofExportPreset: desiredPreset,
            with: asset,
            outputFileType: format.avFileType
        )

        let resolvedPreset: String
        if isCompatible {
            resolvedPreset = desiredPreset
        } else if format == .m4a {
            resolvedPreset = AVAssetExportPresetAppleM4A
        } else {
            resolvedPreset = AVAssetExportPresetHighestQuality
        }

        guard let session = AVAssetExportSession(asset: asset, presetName: resolvedPreset) else {
            throw DropActionError.processingFailed("Could not initialize video exporter for \(sourceURL.lastPathComponent).")
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let suffix = format == .m4a ? "" : compression.filenameSuffix
        let destURL = tempStorage.uniqueURL(for: "\(baseName)\(suffix).\(format.fileExtension)")

        let supportedTypes = session.supportedFileTypes
        let outputFileType = supportedTypes.contains(format.avFileType)
            ? format.avFileType
            : (supportedTypes.first ?? .mp4)

        session.outputURL = destURL
        session.outputFileType = outputFileType
        session.shouldOptimizeForNetworkUse = true

        nonisolated(unsafe) let exportSession = session
        let progressTask = Task {
            onProgress?(0.0)
            while !Task.isCancelled {
                onProgress?(Double(exportSession.progress))
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
        defer { progressTask.cancel() }

        await session.export()
        progressTask.cancel()

        if let error = session.error {
            throw DropActionError.processingFailed("Video export failed: \(error.localizedDescription)")
        }
        guard session.status == .completed else {
            throw DropActionError.processingFailed("Video export did not complete.")
        }

        return destURL
    }
}
