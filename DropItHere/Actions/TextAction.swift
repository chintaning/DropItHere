import AppKit
import Foundation
import UniformTypeIdentifiers

enum TextActionMode: Sendable {
    case stripFormattingToFile
    case copyPlainTextToClipboard
}

struct TextAction: DropAction {
    let mode: TextActionMode
    private let tempStorage: TempStorage

    var title: String {
        switch mode {
        case .stripFormattingToFile: return "Strip Formatting (Plain .txt)"
        case .copyPlainTextToClipboard: return "Copy Plain Text"
        }
    }

    var iconName: String {
        switch mode {
        case .stripFormattingToFile: return "doc.plaintext"
        case .copyPlainTextToClipboard: return "doc.on.clipboard"
        }
    }

    init(mode: TextActionMode = .stripFormattingToFile, tempStorage: TempStorage = .shared) {
        self.mode = mode
        self.tempStorage = tempStorage
    }

    static func isTextURL(_ url: URL) -> Bool {
        if let type = UTType(filenameExtension: url.pathExtension),
           type.conforms(to: .plainText) || type.conforms(to: .rtf) || type.conforms(to: .rtfd) || type.conforms(to: .html) {
            return true
        }
        let ext = url.pathExtension.lowercased()
        return ["txt", "md", "rtf", "rtfd", "html", "htm", "csv", "json", "log"].contains(ext)
    }

    func supports(urls: [URL]) -> Bool {
        !urls.isEmpty && urls.contains(where: Self.isTextURL)
    }

    func execute(urls: [URL]) async throws -> ActionResult {
        let textURLs = urls.filter(Self.isTextURL)
        guard !textURLs.isEmpty else {
            throw DropActionError.unsupportedInput("No supported text or rich-text files found.")
        }

        switch mode {
        case .stripFormattingToFile:
            var produced: [URL] = []
            var allPlainTexts: [String] = []
            for url in textURLs {
                let plain = try extractPlainText(from: url)
                allPlainTexts.append(plain)
                let baseName = url.deletingPathExtension().lastPathComponent
                let outURL = try tempStorage.writeTempFile(
                    data: Data(plain.utf8),
                    filename: "\(baseName)-plain.txt"
                )
                produced.append(outURL)
            }

            let combined = allPlainTexts.joined(separator: "\n\n")
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(combined, forType: .string)
            }

            return ActionResult(
                producedURLs: produced,
                badgeText: "Plain Text",
                statusMessage: "Stripped formatting → .txt & copied to clipboard"
            )

        case .copyPlainTextToClipboard:
            var blocks: [String] = []
            for url in textURLs {
                let plain = try extractPlainText(from: url)
                if !plain.isEmpty {
                    blocks.append(plain)
                }
            }
            let combined = blocks.joined(separator: "\n\n")
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(combined, forType: .string)
            }
            let wordCount = combined.split(whereSeparator: \.isWhitespace).count
            return ActionResult(
                producedURLs: [],
                badgeText: nil,
                statusMessage: "Copied \(wordCount) plain word\(wordCount == 1 ? "" : "s") to clipboard"
            )
        }
    }

    func extractPlainText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        if ["rtf", "rtfd", "html", "htm"].contains(ext),
           let attributed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return normalizePlainText(attributed.string)
        }

        let rawData = try Data(contentsOf: url)
        if let utf8 = String(data: rawData, encoding: .utf8) {
            return normalizePlainText(utf8)
        }
        if let utf16 = String(data: rawData, encoding: .utf16) {
            return normalizePlainText(utf16)
        }
        throw DropActionError.processingFailed("Could not decode text from \(url.lastPathComponent).")
    }

    private func normalizePlainText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
