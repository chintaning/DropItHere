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

enum DragTransferIndicator: Equatable {
    case incomingCopy
    case incomingMove
    case outgoingCopy
    case outgoingMove

    var label: String {
        switch self {
        case .incomingCopy: return "Copy"
        case .incomingMove: return "⌥ Move"
        case .outgoingCopy: return "Copy Out"
        case .outgoingMove: return "⌥ Move Out"
        }
    }

    var symbolName: String {
        switch self {
        case .incomingCopy: return "plus.circle.fill"
        case .incomingMove: return "arrow.down.circle.fill"
        case .outgoingCopy, .outgoingMove: return "arrow.up.right.circle.fill"
        }
    }

    var isMove: Bool {
        self == .incomingMove || self == .outgoingMove
    }
}

struct ShelfItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let displayName: String
    let fileSize: Int64
    var badgeText: String?
    let isTemporary: Bool
    let addedAt: Date
    let webLinkURL: URL?

    init(
        id: UUID = UUID(),
        url: URL,
        displayName: String? = nil,
        fileSize: Int64? = nil,
        badgeText: String? = nil,
        isTemporary: Bool = false,
        addedAt: Date = Date()
    ) {
        let standardized = url.standardizedFileURL
        self.id = id
        self.url = standardized
        let extractedWebURL = standardized.pathExtension.lowercased() == "webloc"
            ? LinkDownloadAction.extractURL(fromWebloc: standardized)
            : nil
        self.webLinkURL = extractedWebURL
        if let displayName {
            self.displayName = displayName
        } else if let extractedWebURL {
            let stem = standardized.deletingPathExtension().lastPathComponent
            if stem.hasPrefix("Link-") {
                self.displayName = Self.cleanDomain(for: extractedWebURL) ?? standardized.lastPathComponent
            } else {
                self.displayName = stem
            }
        } else {
            self.displayName = standardized.lastPathComponent
        }
        self.fileSize = fileSize ?? Self.computeSize(for: standardized)
        self.badgeText = badgeText ?? extractedWebURL.map { Self.linkBadgeText(for: $0) }
        self.isTemporary = isTemporary
        self.addedAt = addedAt
    }

    var webLinkDomain: String? {
        webLinkURL.flatMap { Self.cleanDomain(for: $0) }
    }

    static func cleanDomain(for webURL: URL) -> String? {
        guard let host = webURL.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return nil
        }
        if host.lowercased().hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }

    static func linkBadgeText(for webURL: URL) -> String {
        let path = webURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty {
            let clippedPath = path.count > 22 ? String(path.prefix(21)) + "…" : path
            return "/\(clippedPath)"
        }
        return cleanDomain(for: webURL) ?? "Web Link"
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

    var items: [ShelfItem] = [] {
        didSet {
            onItemsChanged?()
        }
    }
    var selectedItemIDs: Set<UUID> = []
    var isPinned: Bool = false
    var isExternalDragTargeted: Bool = false
    var isExternalDragOptionHeld: Bool = false
    var outgoingDragIsMove: Bool? {
        didSet {
            if oldValue != outgoingDragIsMove {
                onUserInteraction?()
            }
        }
    }
    var isActionMenuOpen: Bool = false
    var isProcessingAction: Bool = false
    var actionProgress: Double?
    var actionProgressLabel: String?
    var statusMessage: String?

    @ObservationIgnored
    var onUserInteraction: (() -> Void)?

    @ObservationIgnored
    var onItemsChanged: (() -> Void)?

    func setActionMenuOpen(_ isOpen: Bool) {
        isActionMenuOpen = isOpen
        onUserInteraction?()
    }

    func notifyUserInteraction() {
        onUserInteraction?()
    }

    func beginActionProgress(label: String? = nil) {
        isProcessingAction = true
        actionProgress = nil
        actionProgressLabel = label
        onUserInteraction?()
    }

    func updateActionProgress(_ progress: Double, label: String? = nil) {
        actionProgress = min(max(progress, 0.0), 1.0)
        if let label {
            actionProgressLabel = label
        }
        onUserInteraction?()
    }

    func endActionProgress() {
        isProcessingAction = false
        actionProgress = nil
        actionProgressLabel = nil
        onUserInteraction?()
    }

    var activeDragIndicator: DragTransferIndicator? {
        if isExternalDragTargeted {
            return isExternalDragOptionHeld ? .incomingMove : .incomingCopy
        }
        if let outgoingDragIsMove {
            return outgoingDragIsMove ? .outgoingMove : .outgoingCopy
        }
        return nil
    }

    func clearDragIndicators() {
        isExternalDragTargeted = false
        isExternalDragOptionHeld = false
        outgoingDragIsMove = nil
    }

    private struct UndoSnapshot {
        let items: [ShelfItem]
        let selectedItemIDs: Set<UUID>
    }

    private let tempStorage: TempStorage
    private var statusClearTask: Task<Void, Never>?
    private var undoStack: [UndoSnapshot] = []
    private let maxUndoSnapshots = 10
    private var selectionAnchorID: UUID?

    var canUndo: Bool {
        !undoStack.isEmpty
    }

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

    func removeItem(id: UUID, delayTempCleanup: Bool = false) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        if !delayTempCleanup {
            pushUndoSnapshot()
        }
        let removed = items.remove(at: index)
        selectedItemIDs.remove(id)
        if selectionAnchorID == id {
            selectionAnchorID = selectedItemIDs.first
        }
        if delayTempCleanup {
            if removed.isTemporary {
                let url = removed.url
                let storage = tempStorage
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    storage.removeIfManaged(url)
                }
            }
        } else {
            showStatus("Removed \(removed.displayName) • ⌘Z to undo")
        }
    }

    func removeItems(ids: Set<UUID>, delayTempCleanup: Bool = false) {
        guard !ids.isEmpty else { return }
        let removedItems = items.filter { ids.contains($0.id) }
        guard !removedItems.isEmpty else { return }

        if delayTempCleanup {
            for item in removedItems {
                removeItem(id: item.id, delayTempCleanup: true)
            }
            return
        }

        pushUndoSnapshot()
        items.removeAll { ids.contains($0.id) }
        selectedItemIDs.subtract(ids)
        if let anchor = selectionAnchorID, ids.contains(anchor) {
            selectionAnchorID = selectedItemIDs.first
        }
        if removedItems.count == 1 {
            showStatus("Removed \(removedItems[0].displayName) • ⌘Z to undo")
        } else {
            showStatus("Removed \(removedItems.count) items • ⌘Z to undo")
        }
    }

    func clearAll() {
        guard !items.isEmpty else {
            tempStorage.clearAll()
            showStatus("Shelf cleared")
            return
        }
        pushUndoSnapshot()
        items.removeAll()
        selectedItemIDs.removeAll()
        selectionAnchorID = nil
        showStatus("Shelf cleared • ⌘Z to undo")
    }

    @discardableResult
    func undoLastRemoval() -> Bool {
        while let snapshot = undoStack.popLast() {
            let existingItems = snapshot.items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
            guard !existingItems.isEmpty else { continue }
            items = existingItems
            let validIDs = Set(existingItems.map(\.id))
            let restoredSelection = snapshot.selectedItemIDs.intersection(validIDs)
            if !restoredSelection.isEmpty {
                selectedItemIDs = restoredSelection
            } else if let first = existingItems.first {
                selectedItemIDs = [first.id]
            } else {
                selectedItemIDs = []
            }
            selectionAnchorID = selectedItemIDs.first
            notifyUserInteraction()
            showStatus("Restored \(existingItems.count) item\(existingItems.count == 1 ? "" : "s")")
            return true
        }
        showStatus("Nothing to undo")
        return false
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
        selectionAnchorID = item.id
    }

    func selectRange(to targetItem: ShelfItem) {
        guard let targetIndex = items.firstIndex(where: { $0.id == targetItem.id }) else { return }
        let anchorIndex = selectionAnchorID.flatMap { anchorID in
            items.firstIndex(where: { $0.id == anchorID })
        } ?? selectedItemIDs.first.flatMap { selectedID in
            items.firstIndex(where: { $0.id == selectedID })
        } ?? targetIndex

        let lower = min(anchorIndex, targetIndex)
        let upper = max(anchorIndex, targetIndex)
        for index in lower...upper {
            selectedItemIDs.insert(items[index].id)
        }
        if selectionAnchorID == nil {
            selectionAnchorID = targetItem.id
        }
    }

    func selectAll() {
        selectedItemIDs = Set(items.map(\.id))
        selectionAnchorID = items.first?.id
    }

    private func pushUndoSnapshot() {
        undoStack.append(UndoSnapshot(items: items, selectedItemIDs: selectedItemIDs))
        if undoStack.count > maxUndoSnapshots {
            let evicted = undoStack.removeFirst()
            cleanupOrphanedTempFiles(from: evicted.items)
        }
    }

    private func cleanupOrphanedTempFiles(from candidates: [ShelfItem]) {
        var stillReferenced = Set(items.map(\.url))
        for snapshot in undoStack {
            for item in snapshot.items {
                stillReferenced.insert(item.url)
            }
        }
        for candidate in candidates where candidate.isTemporary && !stillReferenced.contains(candidate.url) {
            tempStorage.removeIfManaged(candidate.url)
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
    /// When `moveFiles` is `true` (e.g. Option/Alt key held), file URLs are moved from their source path into staging.
    @discardableResult
    func acceptDrop(from pasteboard: NSPasteboard, moveFiles: Bool = false) -> Bool {
        ingestPasteboard(pasteboard, sourceLabel: moveFiles ? "Moved" : "Added", moveFiles: moveFiles)
    }

    private func ingestPasteboard(_ pasteboard: NSPasteboard, sourceLabel: String, moveFiles: Bool = false) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL], !urls.isEmpty {
            stageDroppedURLs(urls, moveFiles: moveFiles, sourceLabel: sourceLabel)
            return true
        }

        if let filenames = pasteboard.propertyList(
            forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ) as? [String], !filenames.isEmpty {
            let urls = filenames.map { URL(fileURLWithPath: $0) }
            stageDroppedURLs(urls, moveFiles: moveFiles, sourceLabel: sourceLabel)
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
                addFiles([weblocURL], badgeText: ShelfItem.linkBadgeText(for: webURL), isTemporary: true)
                showStatus("\(sourceLabel) \(ShelfItem.cleanDomain(for: webURL) ?? "web link")")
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
                addFiles([weblocURL], badgeText: ShelfItem.linkBadgeText(for: parsedURL), isTemporary: true)
                showStatus("\(sourceLabel) \(ShelfItem.cleanDomain(for: parsedURL) ?? "web link")")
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

    private func stageDroppedURLs(_ urls: [URL], moveFiles: Bool, sourceLabel: String) {
        if !moveFiles {
            addFiles(urls)
            showStatus("\(sourceLabel) \(urls.count) item\(urls.count == 1 ? "" : "s")")
            return
        }

        var movedURLs: [URL] = []
        for url in urls {
            let standardized = url.standardizedFileURL
            if standardized.path.hasPrefix(tempStorage.rootDirectory.standardizedFileURL.path) {
                movedURLs.append(standardized)
            } else if let dest = try? tempStorage.moveIntoStaging(from: standardized) {
                movedURLs.append(dest)
            } else {
                // Fallback to staging reference if move fails (e.g. read-only volume)
                addFiles([standardized])
            }
        }
        if !movedURLs.isEmpty {
            addFiles(movedURLs, badgeText: "Moved", isTemporary: true)
            showStatus("Moved \(movedURLs.count) item\(movedURLs.count == 1 ? "" : "s") into box")
        }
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

    /// Captures all currently staged shelf items so they survive an in-app update relaunch.
    func snapshotForUpdate(targetVersion: String) -> ShelfUpdateSnapshot {
        ShelfUpdateSnapshot(
            items: items.map {
                PersistedShelfItem(
                    path: $0.url.path,
                    displayName: $0.displayName,
                    badgeText: $0.badgeText,
                    isTemporary: $0.isTemporary,
                    addedAt: $0.addedAt
                )
            },
            isPinned: isPinned,
            updatedToVersion: targetVersion
        )
    }

    /// Restores shelf items that were staged before an in-app update relaunch.
    @discardableResult
    func restoreFromUpdateSnapshot(_ snapshot: ShelfUpdateSnapshot) -> Int {
        let existing = snapshot.items.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty || snapshot.isPinned else {
            showStatus("Updated to v\(snapshot.updatedToVersion)")
            return 0
        }

        var restoredItems: [ShelfItem] = []
        var seenPaths = Set(items.map(\.url.path))
        for entry in existing {
            let url = URL(fileURLWithPath: entry.path).standardizedFileURL
            guard seenPaths.insert(url.path).inserted else { continue }
            restoredItems.append(
                ShelfItem(
                    url: url,
                    displayName: entry.displayName,
                    badgeText: entry.badgeText,
                    isTemporary: entry.isTemporary,
                    addedAt: entry.addedAt
                )
            )
        }

        if !restoredItems.isEmpty {
            items.append(contentsOf: restoredItems)
        }
        if snapshot.isPinned {
            isPinned = true
        }
        showStatus("Updated to v\(snapshot.updatedToVersion)")
        return restoredItems.count
    }
}

struct PersistedShelfItem: Codable, Equatable, Sendable {
    let path: String
    let displayName: String
    let badgeText: String?
    let isTemporary: Bool
    let addedAt: Date
}

struct ShelfUpdateSnapshot: Codable, Equatable, Sendable {
    let items: [PersistedShelfItem]
    let isPinned: Bool
    let updatedToVersion: String
}
