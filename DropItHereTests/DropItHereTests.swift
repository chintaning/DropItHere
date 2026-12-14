import AppKit
import XCTest
@testable import DropItHere

final class DropItHereTests: XCTestCase {
    private var testDir: URL!
    private var tempStorage: TempStorage!

    override func setUpWithError() throws {
        testDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropItHereTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        tempStorage = TempStorage(rootDirectory: testDir.appendingPathComponent("Staging", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: testDir)
    }

    func testTempStorageUniqueURLAndCleanup() throws {
        let data = Data("hello".utf8)
        let first = try tempStorage.writeTempFile(data: data, filename: "note.txt")
        let second = try tempStorage.writeTempFile(data: data, filename: "note.txt")

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        tempStorage.clearAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
    }

    @MainActor
    func testShelfManagerAddDeduplicateAndRemove() throws {
        let fileURL = testDir.appendingPathComponent("sample.txt")
        try Data("abc".utf8).write(to: fileURL)

        let manager = ShelfManager(tempStorage: tempStorage)
        manager.addFiles([fileURL, fileURL])
        XCTAssertEqual(manager.items.count, 1)

        let id = try XCTUnwrap(manager.items.first?.id)
        manager.removeItem(id: id)
        XCTAssertTrue(manager.items.isEmpty)
    }

    @MainActor
    func testShelfManagerExactExtensionKindMatching() throws {
        let png1 = try createSampleImage(name: "one.png", text: nil)
        let png2 = try createSampleImage(name: "two.png", text: nil)
        let jpg1 = testDir.appendingPathComponent("three.jpg")
        try Data("jpg".utf8).write(to: jpg1)

        let manager = ShelfManager(tempStorage: tempStorage)
        manager.addFiles([png1])
        XCTAssertTrue(manager.areAllSameKind)
        XCTAssertTrue(manager.allItemsAreImages)

        manager.addFiles([png2])
        XCTAssertTrue(manager.areAllSameKind)
        XCTAssertTrue(manager.allItemsAreImages)

        manager.addFiles([jpg1])
        XCTAssertFalse(manager.areAllSameKind)
    }

    @MainActor
    func testShelfManagerAcceptDropTextAndWebURL() throws {
        let manager = ShelfManager(tempStorage: tempStorage)

        let textPB = NSPasteboard.withUniqueName()
        textPB.clearContents()
        textPB.setString("Hello from DropItHere", forType: .string)
        XCTAssertTrue(manager.acceptDrop(from: textPB))
        XCTAssertEqual(manager.items.first?.url.pathExtension.lowercased(), "txt")

        let urlPB = NSPasteboard.withUniqueName()
        urlPB.clearContents()
        urlPB.setString("https://example.com/watch?v=1&t=10", forType: .string)
        XCTAssertTrue(manager.pasteFromClipboard(urlPB))
        let pastedWebloc = try XCTUnwrap(manager.items.last?.url)
        XCTAssertEqual(pastedWebloc.pathExtension.lowercased(), "webloc")
        XCTAssertEqual(
            LinkDownloadAction.extractURL(fromWebloc: pastedWebloc)?.absoluteString,
            "https://example.com/watch?v=1&t=10"
        )
    }

    func testTextActionStripsRTFFormatting() async throws {
        let attributed = NSAttributedString(
            string: "Bold Formatted Text",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 18)]
        )
        let rtfData = try XCTUnwrap(
            attributed.rtf(from: NSRange(location: 0, length: attributed.length))
        )
        let rtfURL = testDir.appendingPathComponent("formatted.rtf")
        try rtfData.write(to: rtfURL)

        let action = TextAction(mode: .stripFormattingToFile, tempStorage: tempStorage)
        XCTAssertTrue(action.supports(urls: [rtfURL]))
        let result = try await action.execute(urls: [rtfURL])

        let outURL = try XCTUnwrap(result.producedURLs.first)
        XCTAssertEqual(outURL.pathExtension.lowercased(), "txt")
        let plainText = try String(contentsOf: outURL, encoding: .utf8)
        XCTAssertEqual(plainText, "Bold Formatted Text")
    }

    func testImageActionCompressPNGToJPG() async throws {
        let sourceURL = try createSampleImage(name: "sample.png", text: nil)
        let action = ImageAction(format: .jpg, quality: 0.7, tempStorage: tempStorage)

        XCTAssertTrue(action.supports(urls: [sourceURL]))
        let result = try await action.execute(urls: [sourceURL])

        XCTAssertEqual(result.producedURLs.count, 1)
        let outputURL = try XCTUnwrap(result.producedURLs.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        XCTAssertEqual(outputURL.pathExtension.lowercased(), "jpg")
        XCTAssertNotNil(result.badgeText)
    }

    func testImageActionMultiSizePNGExport() async throws {
        let sourceURL = try createSampleImage(name: "icon.png", text: nil)
        let action = ImageAction(format: .png, quality: 1.0, tempStorage: tempStorage)
        let result = try await action.executeMultiSizePNG(urls: [sourceURL], sizes: [64, 128])

        XCTAssertEqual(result.producedURLs.count, 2)
        for url in result.producedURLs {
            XCTAssertEqual(url.pathExtension.lowercased(), "png")
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testZipActionCreatesArchive() async throws {
        let f1 = testDir.appendingPathComponent("a.txt")
        let f2 = testDir.appendingPathComponent("b.txt")
        try Data("file a".utf8).write(to: f1)
        try Data("file b".utf8).write(to: f2)

        let action = ZipAction(tempStorage: tempStorage)
        let result = try await action.execute(urls: [f1, f2])

        XCTAssertEqual(result.producedURLs.count, 1)
        let zipURL = try XCTUnwrap(result.producedURLs.first)
        XCTAssertEqual(zipURL.pathExtension.lowercased(), "zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))
    }

    func testVideoActionSupportsVideosAndRejectsNonVideos() async throws {
        let movURL = testDir.appendingPathComponent("clip.mov")
        let txtURL = testDir.appendingPathComponent("notes.txt")
        try Data().write(to: movURL)
        try Data("hello".utf8).write(to: txtURL)

        let action = VideoAction(format: .mp4, compression: .hevcLossless, tempStorage: tempStorage)
        XCTAssertTrue(action.supports(urls: [movURL]))
        XCTAssertFalse(action.supports(urls: [txtURL]))
        XCTAssertEqual(VideoCompressionPreset.fhd1080p.filenameSuffix, "-1080p")
    }

    func testLinkDownloadActionExtractsWeblocURLAndSupportsWebloc() throws {
        let weblocXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>URL</key>
            <string>https://www.youtube.com/watch?v=dQw4w9WgXcQ</string>
        </dict>
        </plist>
        """
        let weblocURL = testDir.appendingPathComponent("video.webloc")
        try Data(weblocXML.utf8).write(to: weblocURL)

        let extracted = LinkDownloadAction.extractURL(fromWebloc: weblocURL)
        XCTAssertEqual(extracted?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

        let action = LinkDownloadAction(preset: .bestMP4, tempStorage: tempStorage)
        XCTAssertTrue(action.supports(urls: [weblocURL]))
        XCTAssertFalse(action.supports(urls: [testDir.appendingPathComponent("other.txt")]))
        XCTAssertTrue(LinkDownloadPreset.bestMP4.formatArguments(hasFfmpeg: false).joined(separator: " ").contains("vcodec!=none"))
    }

    func testFolderActionCopyAndMove() async throws {
        let destFolder = testDir.appendingPathComponent("Pinned", isDirectory: true)
        let pinned = PinnedFolder(name: "Pinned", path: destFolder.path)
        let sourceFile = testDir.appendingPathComponent("doc.txt")
        try Data("content".utf8).write(to: sourceFile)

        let copyAction = FolderAction(folder: pinned, mode: .copy)
        _ = try await copyAction.execute(urls: [sourceFile])
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destFolder.appendingPathComponent("doc.txt").path))

        let moveAction = FolderAction(folder: pinned, mode: .move)
        _ = try await moveAction.execute(urls: [sourceFile])
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destFolder.appendingPathComponent("doc-1.txt").path))
    }

    private func createSampleImage(name: String, text: String?) throws -> URL {
        let size = NSSize(width: 400, height: 140)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()

        if let text {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 42),
                .foregroundColor: NSColor.black
            ]
            NSString(string: text).draw(at: NSPoint(x: 24, y: 44), withAttributes: attrs)
        } else {
            NSColor.systemBlue.setFill()
            NSRect(x: 40, y: 20, width: 320, height: 100).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = testDir.appendingPathComponent(name)
        try pngData.write(to: url)
        return url
    }
}
