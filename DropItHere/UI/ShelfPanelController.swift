import AppKit
import SwiftUI

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ShelfPanelController {
    private let panel: ShelfPanel
    private let shelfManager: ShelfManager
    private let settings: AppSettings
    private nonisolated(unsafe) var keyMonitor: Any?
    private nonisolated(unsafe) var globalClickMonitor: Any?
    private nonisolated(unsafe) var localClickMonitor: Any?
    private var inactivityTask: Task<Void, Never>?
    private let inactivityTimeout: TimeInterval = 8.0
    private(set) var isVisible = false

    init(
        shelfManager: ShelfManager = .shared,
        settings: AppSettings = .shared,
        onOpenSettings: @escaping () -> Void
    ) {
        self.shelfManager = shelfManager
        self.settings = settings

        let panelSize = NSSize(width: 228, height: 312)
        let panel = ShelfPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false

        self.panel = panel

        let rootView = ShelfPanelView(
            shelfManager: shelfManager,
            settings: settings,
            onOpenSettings: onOpenSettings,
            onHidePanel: { [weak self] in
                self?.hide()
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: panelSize)
        hostingView.autoresizingMask = [.width, .height]

        let dropContainer = PanelDropContainerView(frame: NSRect(origin: .zero, size: panelSize))
        dropContainer.autoresizingMask = [.width, .height]
        dropContainer.onDragTargetedChanged = { [weak self, weak shelfManager] targeted in
            shelfManager?.isExternalDragTargeted = targeted
            if targeted {
                self?.resetInactivityTimer()
            }
        }
        dropContainer.onPerformDrop = { [weak self, weak shelfManager] pasteboard in
            guard let shelfManager else { return false }
            let accepted = shelfManager.acceptDrop(from: pasteboard)
            if accepted {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                self?.resetInactivityTimer()
            }
            return accepted
        }
        dropContainer.onUserActivity = { [weak self] in
            self?.resetInactivityTimer()
        }
        dropContainer.addSubview(hostingView)

        panel.contentView = dropContainer
        installKeyMonitor()
    }

    func toggle(on screen: NSScreen? = nil, anchorRect: NSRect? = nil) {
        if isVisible {
            hide()
        } else {
            show(on: screen, anchorRect: anchorRect)
        }
    }

    func show(on targetScreen: NSScreen? = nil, anchorRect: NSRect? = nil) {
        let screen = targetScreen
            ?? anchorRect.flatMap { rect in NSScreen.screens.first(where: { $0.frame.intersects(rect) }) }
            ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main

        guard let screen else { return }

        let panelSize = panel.frame.size
        let rawX: CGFloat
        if let anchorRect {
            rawX = anchorRect.midX - panelSize.width / 2
        } else {
            rawX = screen.frame.midX - panelSize.width / 2
        }

        let minX = screen.visibleFrame.minX + 8
        let maxX = screen.visibleFrame.maxX - panelSize.width - 8
        let x = min(max(rawX, minX), maxX)

        let visibleTop = screen.visibleFrame.maxY
        let targetY = visibleTop - panelSize.height - 6
        let startY = targetY + 14

        if !isVisible {
            panel.setFrameOrigin(NSPoint(x: x, y: startY))
            panel.alphaValue = 0.01
            panel.orderFrontRegardless()
            isVisible = true

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrameOrigin(NSPoint(x: x, y: targetY))
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.setFrameOrigin(NSPoint(x: x, y: targetY))
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        }
        installOutsideClickMonitors()
        resetInactivityTimer()
    }

    func resetInactivityTimer() {
        inactivityTask?.cancel()
        guard isVisible else { return }
        inactivityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.inactivityTimeout ?? 8.0))
            guard !Task.isCancelled else { return }
            self?.attemptInactivityHide()
        }
    }

    private func attemptInactivityHide() {
        guard isVisible, !shelfManager.isPinned else { return }

        // Don't hide while the cursor is over the panel or an active menu/popover is open
        let mouseOverPanel = NSMouseInRect(NSEvent.mouseLocation, panel.frame.insetBy(dx: -12, dy: -12), false)
        let hasActivePopoverOrMenu = !(panel.childWindows?.isEmpty ?? true)
        if mouseOverPanel || hasActivePopoverOrMenu || shelfManager.isExternalDragTargeted {
            resetInactivityTimer()
            return
        }

        hide()
    }

    func hideIfUnpinnedAndEmpty() {
        guard isVisible, !shelfManager.isPinned else { return }
        if settings.autoHideWhenEmpty && shelfManager.items.isEmpty {
            hide()
        }
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        inactivityTask?.cancel()
        inactivityTask = nil
        removeOutsideClickMonitors()
        let currentOrigin = panel.frame.origin
        let endY = currentOrigin.y + 24

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrameOrigin(NSPoint(x: currentOrigin.x, y: endY))
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.panel.orderOut(nil)
            }
        })
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }

            // Spacebar (keyCode 49) -> Quick Look
            if event.keyCode == 49, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                let urls = self.shelfManager.selectedItems.isEmpty
                    ? (self.shelfManager.primarySelectedItem.map { [$0.url] } ?? [])
                    : self.shelfManager.selectedItems.map(\.url)
                if !urls.isEmpty {
                    self.resetInactivityTimer()
                    QuickLookCoordinator.shared.togglePreview(for: urls)
                    return nil
                }
            }

            // Cmd + V -> Paste from clipboard
            if event.charactersIgnoringModifiers?.lowercased() == "v",
               event.modifierFlags.contains(.command) {
                self.resetInactivityTimer()
                self.shelfManager.pasteFromClipboard()
                return nil
            }

            // Escape (keyCode 53) -> Hide panel
            if event.keyCode == 53 {
                self.hide()
                return nil
            }

            // Delete / Backspace (keyCode 51) -> Remove selected items
            if event.keyCode == 51, !self.shelfManager.selectedItemIDs.isEmpty {
                self.resetInactivityTimer()
                self.shelfManager.removeItems(ids: self.shelfManager.selectedItemIDs)
                return nil
            }

            return event
        }
    }

    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleOutsideClick(locationInScreen: NSEvent.mouseLocation, eventWindow: nil)
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            if let self {
                let screenPoint = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                self.handleOutsideClick(locationInScreen: screenPoint, eventWindow: event.window)
            }
            return event
        }
    }

    private func removeOutsideClickMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    private func handleOutsideClick(locationInScreen: NSPoint, eventWindow: NSWindow?) {
        guard isVisible, !shelfManager.isPinned else { return }

        if let eventWindow {
            if eventWindow === panel { return }
            if panel.childWindows?.contains(eventWindow) == true { return }
            // Don't double-toggle when clicking the status bar button itself (its overlay handles toggle)
            if eventWindow.className.contains("NSStatusBar") { return }
        }

        if NSMouseInRect(locationInScreen, panel.frame, false) { return }
        if panel.childWindows?.contains(where: { NSMouseInRect(locationInScreen, $0.frame, false) }) == true {
            return
        }

        hide()
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
        }
    }
}

@MainActor
private final class PanelDropContainerView: NSView {
    var onDragTargetedChanged: ((Bool) -> Void)?
    var onPerformDrop: ((NSPasteboard) -> Bool)?
    var onUserActivity: (() -> Void)?
    private var trackingArea: NSTrackingArea?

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onUserActivity?()
    }

    override func mouseMoved(with event: NSEvent) {
        onUserActivity?()
    }

    override func mouseExited(with event: NSEvent) {
        onUserActivity?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        onDragTargetedChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragTargetedChanged?(false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragTargetedChanged?(false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDragTargetedChanged?(false)
        return onPerformDrop?(sender.draggingPasteboard) ?? false
    }
}
