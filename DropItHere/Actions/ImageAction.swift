import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImageAction: DropAction {
    let format: ImageOutputFormat
    let quality: Double
    let maxPixelDimension: Int?
    let scaleFactor: Double?
    private let tempStorage: TempStorage

    var title: String {
        if let maxPixelDimension {
            return "\(format.rawValue) (\(maxPixelDimension)px)"
        }
        if let scaleFactor {
            return "\(format.rawValue) (\(Int(scaleFactor * 100))%)"
        }
        return "Compress (\(format.rawValue))"
    }

    var iconName: String { "photo.badge.arrow.down" }

    init(
        format: ImageOutputFormat,
        quality: Double,
        maxPixelDimension: Int? = nil,
        scaleFactor: Double? = nil,
        tempStorage: TempStorage = .shared
    ) {
        self.format = format
        self.quality = min(max(quality, 0.1), 1.0)
        self.maxPixelDimension = maxPixelDimension
        self.scaleFactor = scaleFactor
        self.tempStorage = tempStorage
    }

    static func isImageURL(_ url: URL) -> Bool {
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "bmp"].contains(ext)
    }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty && urls.contains(where: Self.isImageURL)
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        try await execute(urls: urls, onProgress: nil)
    }

    func execute(urls: [URL], onProgress: ActionProgressHandler?) async throws -> ActionResult {
        let imageURLs = urls.filter(Self.isImageURL)
        guard !imageURLs.isEmpty else {
            throw DropActionError.unsupportedInput("No supported image files found.")
        }

        var outputURLs: [URL] = []
        var totalOriginalBytes: Int64 = 0
        var totalOutputBytes: Int64 = 0
        var lastBadge: String?
        let total = Double(imageURLs.count)

        for (index, url) in imageURLs.enumerated() {
            let originalSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            totalOriginalBytes += originalSize

            let encodedURL = try encodeImage(at: url)
            let newSize = (try? encodedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            totalOutputBytes += newSize

            outputURLs.append(encodedURL)
            lastBadge = Self.formatSavingsBadge(before: originalSize, after: newSize)

            let progress = Double(index + 1) / total
            let pct = Int((progress * 100).rounded())
            onProgress?(progress, "Exporting \(pct)%")
        }

        let summaryBadge = outputURLs.count == 1
            ? lastBadge
            : Self.formatSavingsBadge(before: totalOriginalBytes, after: totalOutputBytes)

        let message = outputURLs.count == 1
            ? "Exported \(outputURLs[0].lastPathComponent) (\(summaryBadge ?? format.rawValue))"
            : "Exported \(outputURLs.count) images (\(summaryBadge ?? format.rawValue))"

        return ActionResult(
            producedURLs: outputURLs,
            badgeText: summaryBadge,
            statusMessage: message
        )
    }

    /// Exports each image into multiple PNG sizes (e.g. 128, 256, 512, 1024px) onto the shelf.
    func executeMultiSizePNG(
        urls: [URL],
        sizes: [Int] = [128, 256, 512, 1024],
        onProgress: ActionProgressHandler? = nil
    ) async throws -> ActionResult {
        let imageURLs = urls.filter(Self.isImageURL)
        guard !imageURLs.isEmpty else {
            throw DropActionError.unsupportedInput("No supported image files found.")
        }

        var produced: [URL] = []
        let totalSteps = Double(max(imageURLs.count * sizes.count, 1))
        var completedSteps = 0

        for url in imageURLs {
            for size in sizes {
                let singleAction = ImageAction(
                    format: .png,
                    quality: 1.0,
                    maxPixelDimension: size,
                    tempStorage: tempStorage
                )
                let outURL = try singleAction.encodeImage(at: url, suffix: "-\(size)px")
                produced.append(outURL)
                completedSteps += 1
                let progress = Double(completedSteps) / totalSteps
                let pct = Int((progress * 100).rounded())
                onProgress?(progress, "Exporting \(pct)%")
            }
        }

        return ActionResult(
            producedURLs: produced,
            badgeText: "\(sizes.count) PNG sizes",
            statusMessage: "Exported \(produced.count) PNGs (\(sizes.map { "\($0)px" }.joined(separator: ", ")))"
        )
    }

    func encodeImage(at sourceURL: URL, suffix: String = "") throws -> URL {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw DropActionError.processingFailed("Could not decode image \(sourceURL.lastPathComponent).")
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation]

        let cgImage: CGImage
        if let maxDim = resolveTargetMaxDimension(source: source, properties: properties) {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim
            ]
            guard let resized = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                throw DropActionError.processingFailed("Could not resize image \(sourceURL.lastPathComponent).")
            }
            cgImage = resized
        } else {
            guard let fullImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw DropActionError.processingFailed("Could not decode image \(sourceURL.lastPathComponent).")
            }
            cgImage = fullImage
        }

        let targetUTType = resolveTargetUTType()
        let ext = targetUTType == UTType.jpeg ? "jpg" : format.fileExtension
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = tempStorage.uniqueURL(for: "\(baseName)\(suffix).\(ext)")

        guard let destination = CGImageDestinationCreateWithURL(
            destURL as CFURL,
            targetUTType.identifier as CFString,
            1,
            nil
        ) else {
            throw DropActionError.processingFailed("Could not create image encoder for \(format.rawValue).")
        }

        var options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        if maxPixelDimension == nil, scaleFactor == nil, let orientation {
            options[kCGImagePropertyOrientation] = orientation
        }

        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw DropActionError.processingFailed("Failed to write \(format.rawValue) image.")
        }

        return destURL
    }

    private func resolveTargetMaxDimension(source: CGImageSource, properties: [CFString: Any]?) -> Int? {
        if let maxPixelDimension {
            return max(16, maxPixelDimension)
        }
        if let scaleFactor {
            let width = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let height = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let maxSide = max(width, height)
            if maxSide > 0 {
                return max(16, Int(Double(maxSide) * scaleFactor))
            }
        }
        return nil
    }

    private func resolveTargetUTType() -> UTType {
        let supportedTypes = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        switch format {
        case .webp:
            return supportedTypes.contains(UTType.webP.identifier) ? .webP : .jpeg
        case .jpg:
            return .jpeg
        case .png:
            return .png
        case .heic:
            return supportedTypes.contains(UTType.heic.identifier) ? .heic : .jpeg
        case .tiff:
            return .tiff
        }
    }

    static func formatSavingsBadge(before: Int64, after: Int64) -> String {
        let beforeStr = ByteCountFormatter.string(fromByteCount: before, countStyle: .file)
        let afterStr = ByteCountFormatter.string(fromByteCount: after, countStyle: .file)
        return "\(beforeStr) → \(afterStr)"
    }
}
