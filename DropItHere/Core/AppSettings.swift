import Foundation
import SwiftUI

enum ImageOutputFormat: String, CaseIterable, Codable, Identifiable {
    case webp = "WebP"
    case jpg = "JPG"
    case png = "PNG"
    case heic = "HEIC"
    case tiff = "TIFF"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .webp: return "webp"
        case .jpg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }
}

enum HotkeyPreset: String, CaseIterable, Codable, Identifiable {
    case disabled = "disabled"
    case optionSpace = "optionSpace"
    case optionD = "optionD"
    case controlSpace = "controlSpace"
    case optionShiftSpace = "optionShiftSpace"
    case commandShiftD = "commandShiftD"
    case commandControlD = "commandControlD"
    case controlOptionD = "controlOptionD"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .disabled: return "Off (Disabled)"
        case .optionSpace: return "⌥ + Space"
        case .optionD: return "⌥ + D"
        case .controlSpace: return "⌃ + Space"
        case .optionShiftSpace: return "⌥ + ⇧ + Space"
        case .commandShiftD: return "⌘ + ⇧ + D"
        case .commandControlD: return "⌘ + ⌃ + D"
        case .controlOptionD: return "⌃ + ⌥ + D"
        }
    }
}

enum FolderTransferMode: String, CaseIterable, Codable, Identifiable {
    case copy = "Copy"
    case move = "Move"

    var id: String { rawValue }
}

struct PinnedFolder: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var path: String
    var iconName: String

    init(id: UUID = UUID(), name: String, path: String, iconName: String = "folder.fill") {
        self.id = id
        self.name = name
        self.path = path
        self.iconName = iconName
    }

    var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }
}

@Observable
@MainActor
final class AppSettings {
    static let shared = AppSettings()

    private enum Keys {
        static let hotkeyPreset = "DropItHere.hotkeyPreset"
        static let imageFormat = "DropItHere.imageFormat"
        static let imageQuality = "DropItHere.imageQuality"
        static let autoHideWhenEmpty = "DropItHere.autoHideWhenEmpty"
        static let enableTopEdgeDrag = "DropItHere.enableTopEdgeDrag"
        static let enableHaptics = "DropItHere.enableHaptics"
        static let folderTransferMode = "DropItHere.folderTransferMode"
        static let pinnedFolders = "DropItHere.pinnedFolders"
        static let launchAtLogin = "DropItHere.launchAtLogin"
        static let ytDlpPath = "DropItHere.ytDlpPath"
        static let automaticallyCheckForUpdates = "DropItHere.automaticallyCheckForUpdates"
        static let lastUpdateCheckDate = "DropItHere.lastUpdateCheckDate"
    }

    private let defaults: UserDefaults

    var hotkeyPreset: HotkeyPreset {
        didSet {
            defaults.set(hotkeyPreset.rawValue, forKey: Keys.hotkeyPreset)
            onHotkeyChanged?(hotkeyPreset)
        }
    }

    var imageFormat: ImageOutputFormat {
        didSet { defaults.set(imageFormat.rawValue, forKey: Keys.imageFormat) }
    }

    var imageQuality: Double {
        didSet { defaults.set(imageQuality, forKey: Keys.imageQuality) }
    }

    var autoHideWhenEmpty: Bool {
        didSet { defaults.set(autoHideWhenEmpty, forKey: Keys.autoHideWhenEmpty) }
    }

    var enableTopEdgeDrag: Bool {
        didSet { defaults.set(enableTopEdgeDrag, forKey: Keys.enableTopEdgeDrag) }
    }

    var enableHaptics: Bool {
        didSet { defaults.set(enableHaptics, forKey: Keys.enableHaptics) }
    }

    var folderTransferMode: FolderTransferMode {
        didSet { defaults.set(folderTransferMode.rawValue, forKey: Keys.folderTransferMode) }
    }

    var pinnedFolders: [PinnedFolder] {
        didSet { savePinnedFolders() }
    }

    var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Keys.launchAtLogin) }
    }

    var ytDlpPath: String {
        didSet { defaults.set(ytDlpPath, forKey: Keys.ytDlpPath) }
    }

    var automaticallyCheckForUpdates: Bool {
        didSet { defaults.set(automaticallyCheckForUpdates, forKey: Keys.automaticallyCheckForUpdates) }
    }

    var lastUpdateCheckDate: Date? {
        didSet {
            if let lastUpdateCheckDate {
                defaults.set(lastUpdateCheckDate.timeIntervalSince1970, forKey: Keys.lastUpdateCheckDate)
            } else {
                defaults.removeObject(forKey: Keys.lastUpdateCheckDate)
            }
        }
    }

    var onHotkeyChanged: ((HotkeyPreset) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let rawHotkey = defaults.string(forKey: Keys.hotkeyPreset) ?? HotkeyPreset.optionSpace.rawValue
        self.hotkeyPreset = HotkeyPreset(rawValue: rawHotkey) ?? .optionSpace

        let rawFormat = defaults.string(forKey: Keys.imageFormat) ?? ImageOutputFormat.webp.rawValue
        self.imageFormat = ImageOutputFormat(rawValue: rawFormat) ?? .webp

        let savedQuality = defaults.object(forKey: Keys.imageQuality) as? Double
        self.imageQuality = savedQuality ?? 0.8

        let savedAutoHide = defaults.object(forKey: Keys.autoHideWhenEmpty) as? Bool
        self.autoHideWhenEmpty = savedAutoHide ?? true

        let savedTopEdge = defaults.object(forKey: Keys.enableTopEdgeDrag) as? Bool
        self.enableTopEdgeDrag = savedTopEdge ?? true

        let savedHaptics = defaults.object(forKey: Keys.enableHaptics) as? Bool
        self.enableHaptics = savedHaptics ?? true

        let rawTransfer = defaults.string(forKey: Keys.folderTransferMode) ?? FolderTransferMode.copy.rawValue
        self.folderTransferMode = FolderTransferMode(rawValue: rawTransfer) ?? .copy

        self.launchAtLogin = defaults.bool(forKey: Keys.launchAtLogin)
        self.ytDlpPath = defaults.string(forKey: Keys.ytDlpPath) ?? ""

        let savedAutoUpdate = defaults.object(forKey: Keys.automaticallyCheckForUpdates) as? Bool
        self.automaticallyCheckForUpdates = savedAutoUpdate ?? true

        if let timestamp = defaults.object(forKey: Keys.lastUpdateCheckDate) as? Double {
            self.lastUpdateCheckDate = Date(timeIntervalSince1970: timestamp)
        } else {
            self.lastUpdateCheckDate = nil
        }

        if let data = defaults.data(forKey: Keys.pinnedFolders),
           let decoded = try? JSONDecoder().decode([PinnedFolder].self, from: data) {
            self.pinnedFolders = decoded
        } else {
            self.pinnedFolders = Self.defaultPinnedFolders()
        }
    }

    private func savePinnedFolders() {
        if let data = try? JSONEncoder().encode(pinnedFolders) {
            defaults.set(data, forKey: Keys.pinnedFolders)
        }
    }

    static func defaultPinnedFolders() -> [PinnedFolder] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            PinnedFolder(
                name: "Desktop",
                path: home.appendingPathComponent("Desktop").path,
                iconName: "menubar.dock.rectangle"
            ),
            PinnedFolder(
                name: "Downloads",
                path: home.appendingPathComponent("Downloads").path,
                iconName: "arrow.down.circle.fill"
            )
        ]
    }

    func addPinnedFolder(url: URL) {
        let path = url.standardizedFileURL.path
        guard !pinnedFolders.contains(where: { $0.path == path }) else { return }
        pinnedFolders.append(
            PinnedFolder(name: url.lastPathComponent, path: path, iconName: "folder.fill")
        )
    }

    func removePinnedFolder(id: UUID) {
        pinnedFolders.removeAll { $0.id == id }
    }
}
