import Foundation

/// Manages temporary staging files and processed outputs for the DropItHere shelf.
/// Cleans up its session directory when the shelf is cleared or the app terminates.
final class TempStorage: @unchecked Sendable {
    static let shared = TempStorage()

    let rootDirectory: URL
    private let fileManager = FileManager.default
    private let queue = DispatchQueue(label: "com.dropithere.tempstorage")

    init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            self.rootDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("DropItHere-Staging", isDirectory: true)
        }
        ensureDirectoryExists()
    }

    func ensureDirectoryExists() {
        queue.sync {
            if !fileManager.fileExists(atPath: rootDirectory.path) {
                try? fileManager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            }
        }
    }

    /// Returns a unique destination URL inside the staging directory for a given filename.
    func uniqueURL(for filename: String) -> URL {
        ensureDirectoryExists()
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = rootDirectory.appendingPathComponent(filename)
        var counter = 1
        while fileManager.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            candidate = rootDirectory.appendingPathComponent(nextName)
            counter += 1
        }
        return candidate
    }

    /// Writes raw data to a unique file in the staging directory and returns its URL.
    func writeTempFile(data: Data, filename: String) throws -> URL {
        let url = uniqueURL(for: filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Copies an existing file into the staging directory (useful for snapshots/duplicates).
    func copyIntoStaging(from sourceURL: URL) throws -> URL {
        let dest = uniqueURL(for: sourceURL.lastPathComponent)
        try fileManager.copyItem(at: sourceURL, to: dest)
        return dest
    }

    /// Moves an existing file from its original location into the staging directory.
    func moveIntoStaging(from sourceURL: URL) throws -> URL {
        let dest = uniqueURL(for: sourceURL.lastPathComponent)
        try fileManager.moveItem(at: sourceURL, to: dest)
        return dest
    }

    /// Deletes a specific file if it lives inside `rootDirectory`.
    func removeIfManaged(_ url: URL) {
        let standardizedRoot = rootDirectory.standardizedFileURL.path
        let standardizedTarget = url.standardizedFileURL.path
        guard standardizedTarget.hasPrefix(standardizedRoot) else { return }
        queue.sync {
            try? fileManager.removeItem(at: url)
        }
    }

    /// Removes all files in the staging directory.
    func clearAll() {
        queue.sync {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: rootDirectory,
                includingPropertiesForKeys: nil
            ) else { return }
            for item in contents {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
