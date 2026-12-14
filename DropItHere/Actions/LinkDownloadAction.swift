@preconcurrency import AVFoundation
import Foundation

enum LinkDownloadPreset: String, CaseIterable, Sendable {
    case bestMP4 = "Best MP4"
    case hd1080p = "1080p MP4"
    case hd720p = "720p MP4"
    case audioM4A = "Audio Only (M4A)"

    func formatArguments(hasFfmpeg: Bool) -> [String] {
        let sortArgs = ["-S", "vcodec:h264,acodec:aac"]
        switch self {
        case .bestMP4:
            if hasFfmpeg {
                return sortArgs + [
                    "-f",
                    "b[ext=mp4][vcodec!=none][acodec!=none]/bv*[ext=mp4]+ba[ext=m4a]/bv*+ba/b[vcodec!=none]",
                    "--merge-output-format", "mp4"
                ]
            }
            return sortArgs + [
                "-f",
                "b[ext=mp4][vcodec!=none][acodec!=none]/(bv*[ext=mp4][vcodec!=none],ba[ext=m4a])/b[vcodec!=none][acodec!=none]/b[vcodec!=none]"
            ]
        case .hd1080p:
            if hasFfmpeg {
                return sortArgs + [
                    "-f",
                    "b[height<=1080][ext=mp4][vcodec!=none][acodec!=none]/bv*[height<=1080][ext=mp4]+ba[ext=m4a]/bv*[height<=1080]+ba/b[vcodec!=none]",
                    "--merge-output-format", "mp4"
                ]
            }
            return sortArgs + [
                "-f",
                "b[height<=1080][ext=mp4][vcodec!=none][acodec!=none]/(bv*[height<=1080][ext=mp4][vcodec!=none],ba[ext=m4a])/b[height<=1080][vcodec!=none][acodec!=none]/b[vcodec!=none]"
            ]
        case .hd720p:
            if hasFfmpeg {
                return sortArgs + [
                    "-f",
                    "b[height<=720][ext=mp4][vcodec!=none][acodec!=none]/bv*[height<=720][ext=mp4]+ba[ext=m4a]/bv*[height<=720]+ba/b[vcodec!=none]",
                    "--merge-output-format", "mp4"
                ]
            }
            return sortArgs + [
                "-f",
                "b[height<=720][ext=mp4][vcodec!=none][acodec!=none]/(bv*[height<=720][ext=mp4][vcodec!=none],ba[ext=m4a])/b[height<=720][vcodec!=none][acodec!=none]/b[vcodec!=none]"
            ]
        case .audioM4A:
            if hasFfmpeg {
                return ["-f", "ba[ext=m4a]/ba", "-x", "--audio-format", "m4a"]
            }
            return ["-f", "ba[ext=m4a]/ba"]
        }
    }
}

struct LinkDownloadAction: DropAction {
    let preset: LinkDownloadPreset
    let customYtDlpPath: String?
    private let tempStorage: TempStorage

    var title: String { "Download \(preset.rawValue)" }
    var iconName: String { preset == .audioM4A ? "waveform" : "arrow.down.circle.fill" }

    init(
        preset: LinkDownloadPreset = .bestMP4,
        customYtDlpPath: String? = nil,
        tempStorage: TempStorage = .shared
    ) {
        self.preset = preset
        self.customYtDlpPath = customYtDlpPath
        self.tempStorage = tempStorage
    }

    static func isWeblocURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "webloc"
    }

    static func extractURL(fromWebloc url: URL) -> URL? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let urlString = plist["URL"] as? String else {
            return nil
        }
        return URL(string: urlString)
    }

    static var managedYtDlpURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("DropItHere", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent("yt-dlp")
    }

    static func resolveYtDlpExecutable(customPath: String? = nil) -> URL? {
        let fm = FileManager.default
        if let customPath, !customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (customPath as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                return URL(fileURLWithPath: expanded)
            }
        }

        if fm.isExecutableFile(atPath: managedYtDlpURL.path) {
            return managedYtDlpURL
        }

        let candidates = [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            "/opt/local/bin/yt-dlp",
            "/usr/bin/yt-dlp"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static func installManagedYtDlp() async throws -> URL {
        guard let downloadURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos") else {
            throw DropActionError.processingFailed("Invalid yt-dlp download URL.")
        }

        let (tempFileURL, response) = try await URLSession.shared.download(from: downloadURL)
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw DropActionError.processingFailed("Download failed (HTTP \(httpResponse.statusCode)).")
        }

        let destURL = managedYtDlpURL
        let binDir = destURL.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.moveItem(at: tempFileURL, to: destURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destURL.path)
        return destURL
    }

    static func resolveFfmpegDirectory() -> String? {
        let fm = FileManager.default
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"] {
            if fm.isExecutableFile(atPath: "\(dir)/ffmpeg") {
                return dir
            }
        }
        return nil
    }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty && urls.contains(where: Self.isWeblocURL)
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        let weblocURLs = urls.filter(Self.isWeblocURL)
        guard !weblocURLs.isEmpty else {
            throw DropActionError.unsupportedInput("No web link (.webloc) items found.")
        }

        guard let ytDlpURL = Self.resolveYtDlpExecutable(customPath: customYtDlpPath) else {
            throw DropActionError.processingFailed(
                "yt-dlp not found. Install it via `brew install yt-dlp` or set its path in Settings."
            )
        }

        var downloadedURLs: [URL] = []

        for weblocURL in weblocURLs {
            guard let targetWebURL = Self.extractURL(fromWebloc: weblocURL) else {
                throw DropActionError.processingFailed("Could not read URL from \(weblocURL.lastPathComponent).")
            }
            let fileURL = try await downloadVideo(
                from: targetWebURL,
                ytDlpURL: ytDlpURL
            )
            downloadedURLs.append(fileURL)
        }

        let totalBytes = downloadedURLs.reduce(Int64(0)) { acc, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            return acc + size
        }
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)

        let message = downloadedURLs.count == 1
            ? "Downloaded \(downloadedURLs[0].lastPathComponent) (\(sizeStr))"
            : "Downloaded \(downloadedURLs.count) items (\(sizeStr))"

        return ActionResult(
            producedURLs: downloadedURLs,
            badgeText: sizeStr,
            statusMessage: message
        )
    }

    private func downloadVideo(from webURL: URL, ytDlpURL: URL) async throws -> URL {
        let jobDir = tempStorage.uniqueURL(for: "ytdlp-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: jobDir, withIntermediateDirectories: true)

        let outputTemplate = jobDir.appendingPathComponent("%(title).80s-%(format_id)s.%(ext)s").path

        let ffmpegDir = Self.resolveFfmpegDirectory()
        var args = [
            "--no-playlist",
            "--restrict-filenames",
            "-o", outputTemplate
        ]
        args.append(contentsOf: preset.formatArguments(hasFfmpeg: ffmpegDir != nil))

        if let ffmpegDir {
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDir])
        }
        args.append(webURL.absoluteString)

        let process = Process()
        process.executableURL = ytDlpURL
        process.arguments = args

        // Ensure Homebrew paths are in PATH for helper tools (e.g. ffprobe/deno/node)
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        process.environment = env

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in
                continuation.resume()
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }

        guard process.terminationStatus == 0 else {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?
                .split(separator: "\n")
                .last
                .map(String.init) ?? "yt-dlp exited with code \(process.terminationStatus)"
            try? fm.removeItem(at: jobDir)
            throw DropActionError.processingFailed("Download failed: \(errText)")
        }

        let files = (try? fm.contentsOfDirectory(at: jobDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        defer { try? fm.removeItem(at: jobDir) }

        guard !files.isEmpty else {
            throw DropActionError.processingFailed("Download completed, but no output file was found.")
        }

        // If yt-dlp downloaded separate video (.mp4) + audio (.m4a) streams without ffmpeg,
        // mux them natively using AVFoundation.
        if files.count >= 2,
           let videoFile = files.first(where: { ["mp4", "mov", "m4v"].contains($0.pathExtension.lowercased()) }),
           let audioFile = files.first(where: { ["m4a", "aac", "mp3"].contains($0.pathExtension.lowercased()) }) {
            let baseTitle = videoFile.deletingPathExtension().lastPathComponent
            let destURL = tempStorage.uniqueURL(for: "\(baseTitle).mp4")
            do {
                try await muxVideoAndAudio(videoURL: videoFile, audioURL: audioFile, outputURL: destURL)
                return destURL
            } catch {
                // If AVFoundation cannot mux VP9/AV1, still return the downloaded MP4 video file.
                let fallbackURL = tempStorage.uniqueURL(for: videoFile.lastPathComponent)
                try fm.moveItem(at: videoFile, to: fallbackURL)
                return fallbackURL
            }
        }

        let single = files[0]
        if preset != .audioM4A, ["m4a", "aac", "mp3", "opus", "ogg"].contains(single.pathExtension.lowercased()) {
            throw DropActionError.processingFailed(
                "No QuickTime-compatible H.264 video stream was available without ffmpeg."
            )
        }
        let finalURL = tempStorage.uniqueURL(for: single.lastPathComponent)
        try fm.moveItem(at: single, to: finalURL)
        return finalURL
    }

    private func muxVideoAndAudio(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        if let srcVideoTrack = videoTracks.first,
           let dstVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let duration = try await videoAsset.load(.duration)
            try dstVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcVideoTrack, at: .zero)
        }

        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        if let srcAudioTrack = audioTracks.first,
           let dstAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let duration = try await audioAsset.load(.duration)
            try dstAudioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: srcAudioTrack, at: .zero)
        }

        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw DropActionError.processingFailed("Could not initialize native MP4 muxer.")
        }
        session.outputURL = outputURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        await session.export()
        if let error = session.error {
            throw DropActionError.processingFailed("Mux failed: \(error.localizedDescription)")
        }
        guard session.status == .completed else {
            throw DropActionError.processingFailed("Mux did not complete.")
        }
    }
}
