import AppKit
import SwiftUI

@MainActor
final class StatusItemDropOverlay: NSView {
    var onFilesDropped: (([URL]) -> Void)?
    var onDragEntered: (() -> Void)?
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([
            .fileURL,
            .URL,
            .png,
            .tiff,
            .string,
            .rtf,
            .rtfd,
            .html,
            NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return [] }
        onDragEntered?()
        return NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return [] }
        return NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if sender.draggingSource != nil { return false }
        let pasteboard = sender.draggingPasteboard
        let moveFiles = NSEvent.modifierFlags.contains(.option)
        if ShelfManager.shared.acceptDrop(from: pasteboard, moveFiles: moveFiles) {
            onFilesDropped?([])
            return true
        }
        return false
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var shelfPanelController: ShelfPanelController?
    private var settingsWindow: NSWindow?
    private let dragMonitor = DragMonitor()
    private let hotKeyManager = HotKeyManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let panelController = ShelfPanelController(
            shelfManager: .shared,
            settings: .shared,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            }
        )
        self.shelfPanelController = panelController

        setupStatusItem()
        setupHotKey()
        setupDragMonitor()

        if let snapshot = UpdateManager.consumePendingShelfSnapshot() {
            let restored = ShelfManager.shared.restoreFromUpdateSnapshot(snapshot)
            if restored > 0 || snapshot.isPinned {
                panelController.show(anchorRect: statusItemScreenRect(), focusPanel: false)
            }
        }
        UpdateManager.shared.performScheduledCheckIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        dragMonitor.stop()
        hotKeyManager.unregister()
        if !UpdateManager.shared.isPreparingUpdateRelaunch {
            TempStorage.shared.clearAll()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = makeMenuBarIconImage()
            button.imageScaling = .scaleProportionallyDown
            button.imagePosition = .imageOnly

            let dropOverlay = StatusItemDropOverlay(frame: button.bounds)
            dropOverlay.translatesAutoresizingMaskIntoConstraints = false
            dropOverlay.onDragEntered = { [weak self] in
                self?.shelfPanelController?.show(anchorRect: self?.statusItemScreenRect(), focusPanel: false)
            }
            dropOverlay.onFilesDropped = { [weak self] _ in
                self?.shelfPanelController?.show(anchorRect: self?.statusItemScreenRect(), focusPanel: true)
            }
            dropOverlay.onLeftClick = { [weak self] in
                self?.shelfPanelController?.toggle(anchorRect: self?.statusItemScreenRect(), focusPanel: true)
            }
            dropOverlay.onRightClick = { [weak self] in
                self?.showStatusMenu()
            }
            button.addSubview(dropOverlay)
            NSLayoutConstraint.activate([
                dropOverlay.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                dropOverlay.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                dropOverlay.topAnchor.constraint(equalTo: button.topAnchor),
                dropOverlay.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
        }
        self.statusItem = item
    }

    private func makeMenuBarIconImage() -> NSImage? {
        if let menuBarIcon = NSImage(named: "MenuBarIcon") {
            menuBarIcon.isTemplate = true
            menuBarIcon.size = NSSize(width: 18, height: 18)
            return menuBarIcon
        }
        return NSImage(systemSymbolName: "tray.and.arrow.down.fill", accessibilityDescription: "DropItHere")
    }

    private func statusItemScreenRect() -> NSRect? {
        guard let button = statusItem?.button,
              let window = button.window else { return nil }
        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        return window.convertToScreen(buttonRectInWindow)
    }

    private func showStatusMenu() {
        let menu = NSMenu()

        let toggleTitle = (shelfPanelController?.isVisible == true) ? "Hide Shelf" : "Show Shelf"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleShelfAction), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let pasteItem = NSMenuItem(title: "Paste from Clipboard", action: #selector(pasteToShelfAction), keyEquivalent: "v")
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let updateTitle: String
        if let available = UpdateManager.shared.status.availableUpdate {
            updateTitle = "Update Available (v\(available.version.displayString))…"
        } else {
            updateTitle = "Check for Updates…"
        }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit DropItHere", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func toggleShelfAction() {
        shelfPanelController?.toggle(anchorRect: statusItemScreenRect(), focusPanel: true)
    }

    @objc private func pasteToShelfAction() {
        shelfPanelController?.show(anchorRect: statusItemScreenRect(), focusPanel: true)
        ShelfManager.shared.pasteFromClipboard()
    }

    @objc private func checkForUpdatesAction() {
        openSettings()
        if UpdateManager.shared.status.availableUpdate == nil && !UpdateManager.shared.status.isBusy {
            Task {
                await UpdateManager.shared.checkForUpdates(userInitiated: true)
            }
        }
    }

    @objc private func openSettingsAction() {
        openSettings()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    private func setupHotKey() {
        hotKeyManager.onHotKeyPressed = { [weak self] in
            self?.shelfPanelController?.toggle(anchorRect: self?.statusItemScreenRect(), focusPanel: true)
        }
        hotKeyManager.register(preset: AppSettings.shared.hotkeyPreset)
        AppSettings.shared.onHotkeyChanged = { [weak self] preset in
            self?.hotKeyManager.register(preset: preset)
        }
    }

    private func setupDragMonitor() {
        dragMonitor.onTopEdgeDragDetected = { [weak self] screen in
            self?.shelfPanelController?.show(
                on: screen,
                anchorRect: self?.statusItemScreenRect(),
                focusPanel: false
            )
        }
        dragMonitor.onDragEnded = { [weak self] in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                self?.shelfPanelController?.hideIfUnpinnedAndEmpty()
            }
        }
        dragMonitor.start()
    }

    func openSettings() {
        if let settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }

        let hostingController = NSHostingController(
            rootView: SettingsView(settings: .shared, updateManager: .shared)
        )
        let window = NSWindow(contentViewController: hostingController)
        window.title = "DropItHere Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
