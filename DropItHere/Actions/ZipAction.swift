import Foundation

struct ZipAction: DropAction {
    private let tempStorage: TempStorage

    var title: String { "Smart Zip" }
    var iconName: String { "doc.zipper" }

    init(tempStorage: TempStorage = .shared) {
        self.tempStorage = tempStorage
    }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        guard !urls.isEmpty else {
            throw DropActionError.unsupportedInput("Drop one or more files to zip.")
        }

        let archiveBaseName: String
        if urls.count == 1 {
            archiveBaseName = urls[0].deletingPathExtension().lastPathComponent
        } else {
            archiveBaseName = "Archive-\(Int(Date().timeIntervalSince1970))"
        }

        let destZipURL = tempStorage.uniqueURL(for: "\(archiveBaseName).zip")
        let stagingFolder = tempStorage.uniqueURL(for: "zip-stage-\(UUID().uuidString)")
        let fm = FileManager.default

        try fm.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingFolder) }

        for url in urls {
            let target = uniqueChildURL(in: stagingFolder, name: url.lastPathComponent)
            try fm.copyItem(at: url, to: target)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", stagingFolder.path, destZipURL.path]

        let errorPipe = Pipe()
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? "Unknown ditto error"
            throw DropActionError.processingFailed("Zip failed: \(errText)")
        }

        let size = (try? destZipURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)

        return ActionResult(
            producedURLs: [destZipURL],
            badgeText: "ZIP · \(sizeStr)",
            statusMessage: "Created \(destZipURL.lastPathComponent) (\(sizeStr))"
        )
    }

    private func uniqueChildURL(in directory: URL, name: String) -> URL {
        let fm = FileManager.default
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = directory.appendingPathComponent(name)
        var counter = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            candidate = directory.appendingPathComponent(next)
            counter += 1
        }
        return candidate
    }
}
