import AppKit
import Foundation
import UniformTypeIdentifiers

enum ShelfItemKind: Equatable {
    case image
    case video
    case text
    case webLink
    case folder
    case archive
    case other

    var isImage: Bool { self == .image }
    var isVideo: Bool { self == .video }
    var isText: Bool { self == .text }
    var isWebLink: Bool { self == .webLink }
}

struct ShelfItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let displayName: String
    let fileSize: Int64
    var badgeText: String?
    let isTemporary: Bool
    let addedAt: Date

    init(
        id: UUID = UUID(),
        url: URL,
        displayName: String? = nil,
        fileSize: Int64? = nil,
        badgeText: String? = nil,
        isTemporary: Bool = false,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.url = url.standardizedFileURL
        self.displayName = displayName ?? url.lastPathComponent
        self.fileSize = fileSize ?? Self.computeSize(for: url)
        self.badgeText = badgeText
        self.isTemporary = isTemporary
        self.addedAt = addedAt
    }

    var kind: ShelfItemKind {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return .folder
        }
        if let type = UTType(filenameExtension: url.pathExtension) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
            if type.conforms(to: .plainText) || type.conforms(to: .rtf) || type.conforms(to: .rtfd) || type.conforms(to: .html) {
                return .text
            }
            if type.conforms(to: .archive) || url.pathExtension.lowercased() == "zip" { return .archive }
        }
        let ext = url.pathExtension.lowercased()
        if ext == "webloc" {
            return .webLink
        }
        if ["png", "jpg", "jpeg", "heic", "webp", "tiff", "gif", "bmp"].contains(ext) {
            return .image
        }
        if ["mp4", "mov", "m4v", "avi", "mkv", "webm"].contains(ext) {
            return .video
        }
        if ["txt", "md", "rtf", "rtfd", "html", "htm", "csv", "json", "log"].contains(ext) {
            return .text
        }
        return .other
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    private static func computeSize(for url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true {
            return 0
        }
        return Int64(values?.fileSize ?? 0)
    }
}

@Observable
@MainActor
final class ShelfManager {
    static let shared = ShelfManager()

    var items: [ShelfItem] = []
    var selectedItemIDs: Set<UUID> = []
    var isPinned: Bool = false
    var isExternalDragTargeted: Bool = false
    var statusMessage: String?

    private let tempStorage: TempStorage
    private var statusClearTask: Task<Void, Never>?

    init(tempStorage: TempStorage = .shared) {
        self.tempStorage = tempStorage
    }

    var selectedItems: [ShelfItem] {
        items.filter { selectedItemIDs.contains($0.id) }
    }

    var primarySelectedItem: ShelfItem? {
        if let firstID = selectedItemIDs.first {
            return items.first(where: { $0.id == firstID })
        }
        return items.first
    }

    /// Exact extension matching for multiple files:
    /// - Returns `true` for 1 item, or 2+ items that all share the exact same lowercase extension (or all folders).
    /// - Returns `false` when 2+ items have different extensions (or mix folders and files).
    var areAllSameKind: Bool {
        guard !items.isEmpty else { return false }
        if items.count == 1 { return true }
        let signatures = Set(items.map { item -> String in
            if item.kind == .folder { return "__folder__" }
            return item.url.pathExtension.lowercased()
        })
        return signatures.count == 1
    }

    var allItemsAreImages: Bool {
        !items.isEmpty && items.allSatisfy { $0.kind.isImage }
    }

    var allItemsAreVideos: Bool {
        !items.isEmpty && items.allSatisfy { $0.kind.isVideo }
    }

    var allItemsAreText: Bool {
        !items.isEmpty && items.allSatisfy { $0.kind.isText }
    }

    var allItemsAreWebLinks: Bool {
        !items.isEmpty && items.allSatisfy { $0.kind.isWebLink }
    }

    func addFiles(_ urls: [URL], badgeText: String? = nil, isTemporary: Bool = false) {
        var addedAny = false
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            if items.contains(where: { $0.url == url }) { continue }
            let item = ShelfItem(url: url, badgeText: badgeText, isTemporary: isTemporary)
            items.append(item)
            addedAny = true
        }
        if addedAny, selectedItemIDs.isEmpty, let first = items.first {
            selectedItemIDs = [first.id]
        }
    }

    func replaceOrAddProcessedFile(url: URL, badgeText: String? = nil) {
        let standardized = url.standardizedFileURL
        if let index = items.firstIndex(where: { $0.url == standardized }) {
            items[index].badgeText = badgeText
        } else {
            let item = ShelfItem(url: standardized, badgeText: badgeText, isTemporary: true)
            items.append(item)
            selectedItemIDs = [item.id]
        }
    }

    func removeItem(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        selectedItemIDs.remove(id)
        if removed.isTemporary {
            tempStorage.removeIfManaged(removed.url)
        }
    }

    func removeItems(ids: Set<UUID>) {
        for id in ids {
            removeItem(id: id)
        }
    }

    func clearAll() {
        items.removeAll()
        selectedItemIDs.removeAll()
        tempStorage.clearAll()
        showStatus("Shelf cleared")
    }

    func selectItem(_ item: ShelfItem, extending: Bool = false) {
        if extending {
            if selectedItemIDs.contains(item.id) {
                selectedItemIDs.remove(item.id)
            } else {
                selectedItemIDs.insert(item.id)
            }
        } else {
            selectedItemIDs = [item.id]
        }
    }

    func showStatus(_ message: String, duration: TimeInterval = 2.6) {
        statusMessage = message
        statusClearTask?.cancel()
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    /// Pastes file URLs, images, rich text, URLs, or plain text from the system clipboard onto the shelf.
    @discardableResult
    func pasteFromClipboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        if ingestPasteboard(pasteboard, sourceLabel: "Pasted") {
            return true
        }
        showStatus("Nothing supported on clipboard")
        return false
    }

    /// Accepts dropped files, images, rich text, web URLs, or text snippets from an AppKit NSDraggingInfo pasteboard.
    @discardableResult
    func acceptDrop(from pasteboard: NSPasteboard) -> Bool {
        ingestPasteboard(pasteboard, sourceLabel: "Added")
    }

    private func ingestPasteboard(_ pasteboard: NSPasteboard, sourceLabel: String) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], !urls.isEmpty {
            addFiles(urls)
            showStatus("\(sourceLabel) \(urls.count) item\(urls.count == 1 ? "" : "s")")
            return true
        }

        if let filenames = pasteboard.propertyList(
            forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ) as? [String], !filenames.isEmpty {
            let urls = filenames.map { URL(fileURLWithPath: $0) }
            addFiles(urls)
            showStatus("\(sourceLabel) \(urls.count) item\(urls.count == 1 ? "" : "s")")
            return true
        }

        if let image = NSImage(pasteboard: pasteboard),
           let tiffData = image.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiffData),
           let pngData = bitmap.representation(using: .png, properties: [:]) {
            let timestamp = Int(Date().timeIntervalSince1970)
            if let url = try? tempStorage.writeTempFile(data: pngData, filename: "Image-\(timestamp).png") {
                addFiles([url], badgeText: "\(sourceLabel) Image", isTemporary: true)
                showStatus("\(sourceLabel) image")
                return true
            }
        }

        if let rawURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let webURL = rawURLs.first(where: { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }) {
            let timestamp = Int(Date().timeIntervalSince1970)
            if let weblocURL = writeWeblocFile(for: webURL.absoluteString, timestamp: timestamp) {
                addFiles([weblocURL], badgeText: "Web Link", isTemporary: true)
                showStatus("\(sourceLabel) web link")
                return true
            }
        }

        if let rtfData = pasteboard.data(forType: .rtf) {
            let timestamp = Int(Date().timeIntervalSince1970)
            if let url = try? tempStorage.writeTempFile(data: rtfData, filename: "Formatted-\(timestamp).rtf") {
                addFiles([url], badgeText: "Rich Text", isTemporary: true)
                showStatus("\(sourceLabel) rich text")
                return true
            }
        }

        if let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            let timestamp = Int(Date().timeIntervalSince1970)
            if let parsedURL = URL(string: text),
               let scheme = parsedURL.scheme?.lowercased(),
               (scheme == "http" || scheme == "https"),
               let weblocURL = writeWeblocFile(for: text, timestamp: timestamp) {
                addFiles([weblocURL], badgeText: "Web Link", isTemporary: true)
                showStatus("\(sourceLabel) web link")
                return true
            } else if let data = text.data(using: .utf8),
                      let url = try? tempStorage.writeTempFile(data: data, filename: "Snippet-\(timestamp).txt") {
                addFiles([url], badgeText: "Text Snippet", isTemporary: true)
                showStatus("\(sourceLabel) text snippet")
                return true
            }
        }

        return false
    }

    private func writeWeblocFile(for urlString: String, timestamp: Int) -> URL? {
        let escaped = urlString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        let webloc = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>URL</key>
            <string>\(escaped)</string>
        </dict>
        </plist>
        """
        guard let data = webloc.data(using: .utf8) else { return nil }
        return try? tempStorage.writeTempFile(data: data, filename: "Link-\(timestamp).webloc")
    }
}
