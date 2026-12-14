import Foundation

struct FolderAction: DropAction {
    let folder: PinnedFolder
    let mode: FolderTransferMode

    var title: String { folder.name }
    var iconName: String { folder.iconName }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        guard !urls.isEmpty else {
            throw DropActionError.unsupportedInput("No files to transfer.")
        }

        let fm = FileManager.default
        let destDir = folder.url
        if !fm.fileExists(atPath: destDir.path) {
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        }

        var transferred = 0
        for source in urls {
            let dest = uniqueDestination(in: destDir, filename: source.lastPathComponent)
            switch mode {
            case .copy:
                try fm.copyItem(at: source, to: dest)
            case .move:
                try fm.moveItem(at: source, to: dest)
            }
            transferred += 1
        }

        let verb = mode == .move ? "Moved" : "Copied"
        return ActionResult(
            producedURLs: [],
            badgeText: nil,
            statusMessage: "\(verb) \(transferred) item\(transferred == 1 ? "" : "s") to \(folder.name)"
        )
    }

    private func uniqueDestination(in directory: URL, filename: String) -> URL {
        let fm = FileManager.default
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = directory.appendingPathComponent(filename)
        var counter = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            candidate = directory.appendingPathComponent(next)
            counter += 1
        }
        return candidate
    }
}
