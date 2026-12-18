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

    @MainActor
    func testShelfManagerAcceptDropMoveFilesMovesIntoStaging() throws {
        let manager = ShelfManager(tempStorage: tempStorage)
        let originalURL = testDir.appendingPathComponent("move-me.txt")
        try Data("hello move".utf8).write(to: originalURL)

        let filePB = NSPasteboard.withUniqueName()
        filePB.clearContents()
        filePB.writeObjects([originalURL as NSURL])

        XCTAssertTrue(manager.acceptDrop(from: filePB, moveFiles: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalURL.path))
        let stagedURL = try XCTUnwrap(manager.items.first?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedURL.path))
        XCTAssertEqual(manager.items.first?.isTemporary, true)
    }

    func testHotkeyPresetsIncludeDisabledAndOptions() {
        XCTAssertTrue(HotkeyPreset.allCases.contains(.disabled))
        XCTAssertGreaterThanOrEqual(HotkeyPreset.allCases.count, 6)
        let manager = HotKeyManager()
        manager.register(preset: .disabled)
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

    @MainActor
    func testDragTransferIndicatorStateTransitions() {
        let manager = ShelfManager(tempStorage: tempStorage)
        XCTAssertNil(manager.activeDragIndicator)

        manager.isExternalDragTargeted = true
        manager.isExternalDragOptionHeld = false
        XCTAssertEqual(manager.activeDragIndicator, .incomingCopy)

        manager.isExternalDragOptionHeld = true
        XCTAssertEqual(manager.activeDragIndicator, .incomingMove)

        manager.isExternalDragTargeted = false
        manager.isExternalDragOptionHeld = false
        manager.outgoingDragIsMove = false
        XCTAssertEqual(manager.activeDragIndicator, .outgoingCopy)

        manager.outgoingDragIsMove = true
        XCTAssertEqual(manager.activeDragIndicator, .outgoingMove)

        manager.clearDragIndicators()
        XCTAssertNil(manager.activeDragIndicator)
    }

    @MainActor
    func testActionMenuStateNotifiesUserInteraction() {
        let manager = ShelfManager(tempStorage: tempStorage)
        var interactionCount = 0
        manager.onUserInteraction = {
            interactionCount += 1
        }

        XCTAssertFalse(manager.isActionMenuOpen)
        manager.setActionMenuOpen(true)
        XCTAssertTrue(manager.isActionMenuOpen)
        XCTAssertEqual(interactionCount, 1)

        manager.setActionMenuOpen(false)
        XCTAssertFalse(manager.isActionMenuOpen)
        XCTAssertEqual(interactionCount, 2)
    }

    @MainActor
    func testShelfItemLinkDomainAndBadgeExtraction() throws {
        let manager = ShelfManager(tempStorage: tempStorage)
        let urlPB = NSPasteboard.withUniqueName()
        urlPB.clearContents()
        urlPB.setString("https://www.youtube.com/watch?v=dQw4w9WgXcQ", forType: .string)

        XCTAssertTrue(manager.pasteFromClipboard(urlPB))
        let item = try XCTUnwrap(manager.items.first)
        XCTAssertEqual(item.displayName, "youtube.com")
        XCTAssertEqual(item.webLinkDomain, "youtube.com")
        XCTAssertEqual(item.badgeText, "/watch")
        XCTAssertEqual(item.webLinkURL?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    @MainActor
    func testAppSettingsHapticsPersistence() {
        let suiteName = "DropItHereTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Expected isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.enableHaptics)

        settings.enableHaptics = false
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.enableHaptics)
    }

    func testYtDlpProgressLineParsing() {
        let midLine = "[download]  42.3% of   15.23MiB at    2.10MiB/s ETA 00:04"
        XCTAssertEqual(LinkDownloadAction.parseProgressPercentage(fromYtDlpLine: midLine) ?? -1, 0.423, accuracy: 0.001)

        let doneLine = "[download] 100% of   15.23MiB in 00:07 at 2.15MiB/s"
        XCTAssertEqual(LinkDownloadAction.parseProgressPercentage(fromYtDlpLine: doneLine) ?? -1, 1.0, accuracy: 0.001)

        let infoLine = "[download] Destination: video.mp4"
        XCTAssertNil(LinkDownloadAction.parseProgressPercentage(fromYtDlpLine: infoLine))
    }

    @MainActor
    func testShelfManagerActionProgressLifecycle() {
        let manager = ShelfManager(tempStorage: tempStorage)
        manager.beginActionProgress(label: "Starting…")
        XCTAssertTrue(manager.isProcessingAction)
        XCTAssertNil(manager.actionProgress)
        XCTAssertEqual(manager.actionProgressLabel, "Starting…")

        manager.updateActionProgress(1.4, label: "Downloading 100%")
        XCTAssertEqual(manager.actionProgress ?? -1, 1.0, accuracy: 0.001)
        XCTAssertEqual(manager.actionProgressLabel, "Downloading 100%")

        manager.endActionProgress()
        XCTAssertFalse(manager.isProcessingAction)
        XCTAssertNil(manager.actionProgress)
        XCTAssertNil(manager.actionProgressLabel)
    }

    @MainActor
    func testShelfManagerMultiSelectRangeAndSelectAll() throws {
        let f1 = testDir.appendingPathComponent("a.txt")
        let f2 = testDir.appendingPathComponent("b.txt")
        let f3 = testDir.appendingPathComponent("c.txt")
        try Data("a".utf8).write(to: f1)
        try Data("b".utf8).write(to: f2)
        try Data("c".utf8).write(to: f3)

        let manager = ShelfManager(tempStorage: tempStorage)
        manager.addFiles([f1, f2, f3])
        XCTAssertEqual(manager.items.count, 3)

        manager.selectItem(manager.items[0], extending: false)
        manager.selectRange(to: manager.items[2])
        XCTAssertEqual(manager.selectedItems.count, 3)

        manager.selectItem(manager.items[1], extending: true)
        XCTAssertEqual(manager.selectedItems.map(\.displayName), ["a.txt", "c.txt"])

        manager.selectAll()
        XCTAssertEqual(manager.selectedItemIDs.count, 3)
    }

    @MainActor
    func testShelfManagerQuickUndoRestoresRemovedAndClearedTempFiles() throws {
        let manager = ShelfManager(tempStorage: tempStorage)
        let textPB = NSPasteboard.withUniqueName()
        textPB.clearContents()
        textPB.setString("Keep me safe", forType: .string)
        XCTAssertTrue(manager.pasteFromClipboard(textPB))

        let note = try XCTUnwrap(manager.items.first)
        manager.removeItem(id: note.id)
        XCTAssertTrue(manager.items.isEmpty)
        XCTAssertTrue(manager.canUndo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.url.path))

        XCTAssertTrue(manager.undoLastRemoval())
        XCTAssertEqual(manager.items.count, 1)
        XCTAssertEqual(manager.items.first?.id, note.id)
        XCTAssertFalse(manager.canUndo)

        manager.clearAll()
        XCTAssertTrue(manager.items.isEmpty)
        XCTAssertTrue(manager.canUndo)

        XCTAssertTrue(manager.undoLastRemoval())
        XCTAssertEqual(manager.items.count, 1)
    }

    @MainActor
    func testEdgeDockGeometryAndPeekMath() {
        let visibleFrame = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let panelSize = NSSize(width: 264, height: 348)

        // Normal opening directly below menu bar (36pt gap at top) must NOT auto-park
        let defaultFrame = NSRect(
            x: 1100,
            y: visibleFrame.maxY - panelSize.height - 10,
            width: panelSize.width,
            height: panelSize.height
        )
        XCTAssertNil(
            ShelfPanelController.edgeDockGeometry(
                for: defaultFrame,
                visibleFrame: visibleFrame,
                hasItems: true
            )
        )

        // Dragging against the menu bar (top) or bottom edge must NOT auto-park
        let bumpedTopFrame = NSRect(
            x: 600,
            y: visibleFrame.maxY - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        XCTAssertNil(
            ShelfPanelController.edgeDockGeometry(
                for: bumpedTopFrame,
                visibleFrame: visibleFrame,
                hasItems: true
            )
        )

        let nearBottomFrame = NSRect(x: 600, y: -120, width: panelSize.width, height: panelSize.height)
        XCTAssertNil(
            ShelfPanelController.edgeDockGeometry(
                for: nearBottomFrame,
                visibleFrame: visibleFrame,
                hasItems: false
            )
        )

        // Mid-screen position must NOT park
        let centerFrame = NSRect(x: 600, y: 300, width: panelSize.width, height: panelSize.height)
        XCTAssertNil(
            ShelfPanelController.edgeDockGeometry(
                for: centerFrame,
                visibleFrame: visibleFrame,
                hasItems: true
            )
        )

        // Left edge dock: visible right edge peeks ~20% (39pt) inside visibleFrame.minX
        let nearLeftFrame = NSRect(x: -20, y: 300, width: panelSize.width, height: panelSize.height)
        let leftDock = ShelfPanelController.edgeDockGeometry(
            for: nearLeftFrame,
            visibleFrame: visibleFrame,
            hasItems: true
        )
        XCTAssertEqual(leftDock?.edge, .left)
        XCTAssertEqual(leftDock?.openOrigin.x, -28)
        let leftTuckedVisibleMaxX = (leftDock?.tuckedOrigin.x ?? 0) + panelSize.width - 34
        XCTAssertEqual(leftTuckedVisibleMaxX, 39, accuracy: 1.0)

        // Right edge dock: visible left edge peeks ~20% (39pt) inside visibleFrame.maxX
        let nearRightFrame = NSRect(x: 1440 - 220, y: 300, width: panelSize.width, height: panelSize.height)
        let rightDock = ShelfPanelController.edgeDockGeometry(
            for: nearRightFrame,
            visibleFrame: visibleFrame,
            hasItems: true
        )
        XCTAssertEqual(rightDock?.edge, .right)
        XCTAssertEqual(rightDock?.openOrigin.x, 1440 - 6 - (panelSize.width - 34))
        let rightTuckedVisibleMinX = (rightDock?.tuckedOrigin.x ?? 0) + 34
        XCTAssertEqual(1440 - rightTuckedVisibleMinX, 39, accuracy: 1.0)
    }

    @MainActor
    func testShelfPanelAllowsOffscreenOriginForEdgePeek() async {
        let panel = ShelfPanel(
            contentRect: NSRect(x: 200, y: 200, width: 264, height: 348),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }

        let tuckedLeft = NSPoint(x: -190, y: 300)
        panel.setFrame(NSRect(origin: tuckedLeft, size: panel.frame.size), display: false)
        XCTAssertEqual(panel.frame.origin.x, -190, accuracy: 1.0)

        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.08
            panel.animator().setFrame(
                NSRect(origin: tuckedLeft, size: panel.frame.size),
                display: true
            )
        }
        XCTAssertEqual(panel.frame.origin.x, -190, accuracy: 2.0)

        if let visibleMaxX = NSScreen.main?.visibleFrame.maxX {
            let tuckedRight = NSPoint(x: visibleMaxX - 73, y: 300)
            panel.setFrame(NSRect(origin: tuckedRight, size: panel.frame.size), display: false)
            XCTAssertEqual(panel.frame.origin.x, tuckedRight.x, accuracy: 1.0)

            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                panel.animator().setFrame(
                    NSRect(origin: tuckedRight, size: panel.frame.size),
                    display: true
                )
            }
            XCTAssertEqual(panel.frame.origin.x, tuckedRight.x, accuracy: 2.0)
        }
    }

    func testAppVersionParsingAndComparison() {
        let v12 = AppVersion(parsing: "v1.2")
        let v120 = AppVersion(parsing: "1.2.0")
        let v13 = AppVersion(parsing: "DropItHere-v1.3")
        let v110 = AppVersion(parsing: "v1.10")

        XCTAssertEqual(v12, v120)
        XCTAssertNotNil(v13)
        XCTAssertNotNil(v110)
        XCTAssertTrue(v12! < v13!)
        XCTAssertTrue(v13! < v110!)
        XCTAssertNil(AppVersion(parsing: "latest"))
    }

    @MainActor
    func testParseLatestGitHubReleaseAssetSelectionAndVersionComparison() throws {
        let releaseJSON = """
        {
          "tag_name": "v1.3",
          "name": "DropItHere v1.3",
          "body": "Added in-app auto-updater.",
          "html_url": "https://github.com/chintaning/DropItHere/releases/tag/v1.3",
          "prerelease": false,
          "draft": false,
          "assets": [
            {
              "name": "DropItHere-1.3.dmg",
              "browser_download_url": "https://github.com/chintaning/DropItHere/releases/download/v1.3/DropItHere-1.3.dmg",
              "size": 3100000
            },
            {
              "name": "Source-Notes.txt",
              "browser_download_url": "https://github.com/chintaning/DropItHere/releases/download/v1.3/Source-Notes.txt",
              "size": 500
            }
          ]
        }
        """
        let data = try XCTUnwrap(releaseJSON.data(using: .utf8))

        let update = try UpdateManager.parseLatestRelease(from: data, currentVersionString: "1.2")
        XCTAssertEqual(update?.version.displayString, "1.3")
        XCTAssertEqual(update?.assetName, "DropItHere-1.3.dmg")
        XCTAssertEqual(update?.releaseNotes, "Added in-app auto-updater.")

        let sameOrOlder = try UpdateManager.parseLatestRelease(from: data, currentVersionString: "1.3")
        XCTAssertNil(sameOrOlder)

        // Draft releases must not trigger an update.
        let draftData = try XCTUnwrap(releaseJSON.replacingOccurrences(of: "\"draft\": false", with: "\"draft\": true").data(using: .utf8))
        XCTAssertNil(try UpdateManager.parseLatestRelease(from: draftData, currentVersionString: "1.2"))
    }

    @MainActor
    func testResolveUpdateInstallLocationsAndSnapshotPersistence() throws {
        let appsDir = testDir.appendingPathComponent("Applications", isDirectory: true)
        let installedApp = appsDir.appendingPathComponent("DropItHere.app", isDirectory: true)
        let directLocations = UpdateManager.resolveInstallLocations(
            currentBundleURL: installedApp,
            applicationsDirectory: appsDir
        )
        XCTAssertEqual(directLocations.targetAppURL, installedApp.standardizedFileURL)
        XCTAssertNil(directLocations.extraOldAppToRemoveURL)

        let translocatedApp = testDir
            .appendingPathComponent("AppTranslocation/ABC/d/DropItHere.app", isDirectory: true)
        let relocatedLocations = UpdateManager.resolveInstallLocations(
            currentBundleURL: translocatedApp,
            applicationsDirectory: appsDir
        )
        XCTAssertEqual(relocatedLocations.targetAppURL, installedApp.standardizedFileURL)
        XCTAssertEqual(relocatedLocations.extraOldAppToRemoveURL, translocatedApp.standardizedFileURL)

        let storageDir = testDir.appendingPathComponent("Staging", isDirectory: true)
        let tempStorage = TempStorage(rootDirectory: storageDir)
        let stagedFile = try tempStorage.writeTempFile(data: Data("kept".utf8), filename: "note.txt")

        let sourceManager = ShelfManager(tempStorage: tempStorage)
        sourceManager.addFiles([stagedFile], badgeText: "Text Snippet", isTemporary: true)
        sourceManager.isPinned = true

        let snapshot = sourceManager.snapshotForUpdate(targetVersion: "1.3")
        let snapshotDir = testDir.appendingPathComponent("AppSupport", isDirectory: true)
        try UpdateManager.savePendingShelfSnapshot(snapshot, in: snapshotDir)

        let loaded = UpdateManager.consumePendingShelfSnapshot(from: snapshotDir)
        XCTAssertEqual(loaded, snapshot)
        XCTAssertNil(UpdateManager.consumePendingShelfSnapshot(from: snapshotDir))

        let restoredManager = ShelfManager(tempStorage: tempStorage)
        let count = restoredManager.restoreFromUpdateSnapshot(try XCTUnwrap(loaded))
        XCTAssertEqual(count, 1)
        XCTAssertTrue(restoredManager.isPinned)
        XCTAssertEqual(restoredManager.items.first?.url, stagedFile.standardizedFileURL)
    }

    @MainActor
    func testInstallerShellScriptReplacesAndRemovesOldAppPreservingData() throws {
        let stagingRoot = testDir.appendingPathComponent("UpdateStaging", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)

        let appsDir = testDir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)

        let targetApp = appsDir.appendingPathComponent("DropItHere.app", isDirectory: true)
        let stagedApp = stagingRoot.appendingPathComponent("DropItHere.app", isDirectory: true)
        let extraOldApp = testDir.appendingPathComponent("Downloads/DropItHere.app", isDirectory: true)
        let backupApp = stagingRoot.appendingPathComponent("DropItHere-Old.app", isDirectory: true)
        let userDataFile = testDir.appendingPathComponent("UserData/prefs.json")

        for (bundleURL, versionTag) in [
            (targetApp, "1.2"),
            (stagedApp, "1.3"),
            (extraOldApp, "1.1")
        ] {
            let contents = bundleURL.appendingPathComponent("Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try versionTag.write(
                to: contents.appendingPathComponent("Info.plist"),
                atomically: true,
                encoding: .utf8
            )
            try "legacy-marker-\(versionTag)".write(
                to: contents.appendingPathComponent("Marker-\(versionTag).txt"),
                atomically: true,
                encoding: .utf8
            )
        }
        try FileManager.default.createDirectory(at: userDataFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "preserved-data".write(to: userDataFile, atomically: true, encoding: .utf8)

        let scriptURL = stagingRoot.appendingPathComponent("apply_update.sh")
        try UpdateManager.generateInstallerShellScript().write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path,
            "",
            stagedApp.path,
            targetApp.path,
            extraOldApp.path,
            stagingRoot.path,
            backupApp.path
        ]
        var env = ProcessInfo.processInfo.environment
        env["OPEN_APP_CMD"] = "noop"
        process.environment = env

        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let updatedVersion = try String(
            contentsOf: targetApp.appendingPathComponent("Contents/Info.plist"),
            encoding: .utf8
        )
        XCTAssertEqual(updatedVersion, "1.3")
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetApp.appendingPathComponent("Contents/Marker-1.2.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extraOldApp.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupApp.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagingRoot.path))
        XCTAssertEqual(try String(contentsOf: userDataFile, encoding: .utf8), "preserved-data")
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
