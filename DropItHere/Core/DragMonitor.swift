import AppKit
import Foundation

/// Monitors global mouse drags and top-edge / notch cursor proximity to summon the shelf
/// when the user drags files near the top of the screen.
@MainActor
final class DragMonitor {
    private var globalDragMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var lastDragPasteboardCount: Int
    private var isActiveDragSession = false
    private var hasTriggeredForCurrentDrag = false

    var onTopEdgeDragDetected: ((NSScreen) -> Void)?
    var onDragEnded: (() -> Void)?

    init() {
        self.lastDragPasteboardCount = NSPasteboard(name: .drag).changeCount
    }

    func start() {
        stop()

        globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalMouseDragged()
            }
        }

        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleGlobalMouseUp()
            }
        }
    }

    func stop() {
        if let globalDragMonitor {
            NSEvent.removeMonitor(globalDragMonitor)
            self.globalDragMonitor = nil
        }
        if let globalMouseUpMonitor {
            NSEvent.removeMonitor(globalMouseUpMonitor)
            self.globalMouseUpMonitor = nil
        }
    }

    private func handleGlobalMouseDragged() {
        guard AppSettings.shared.enableTopEdgeDrag else { return }

        let dragPasteboard = NSPasteboard(name: .drag)
        if dragPasteboard.changeCount != lastDragPasteboardCount {
            lastDragPasteboardCount = dragPasteboard.changeCount
            isActiveDragSession = pasteboardHasSupportedContent(dragPasteboard)
            hasTriggeredForCurrentDrag = false
        }

        guard isActiveDragSession, !hasTriggeredForCurrentDrag else { return }

        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
                ?? NSScreen.main else { return }

        // Top 56pt of the screen (menu bar / notch zone + just below it)
        let topTriggerThreshold = screen.frame.maxY - 56
        if mouseLocation.y >= topTriggerThreshold {
            hasTriggeredForCurrentDrag = true
            onTopEdgeDragDetected?(screen)
        }
    }

    private func handleGlobalMouseUp() {
        if isActiveDragSession {
            isActiveDragSession = false
            hasTriggeredForCurrentDrag = false
            onDragEnded?()
        }
    }

    private func pasteboardHasSupportedContent(_ pasteboard: NSPasteboard) -> Bool {
        let supportedTypes: [NSPasteboard.PasteboardType] = [
            .fileURL,
            .URL,
            .png,
            .tiff,
            .string,
            .rtf,
            .rtfd,
            .html,
            NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ]
        return pasteboard.availableType(from: supportedTypes) != nil
    }
}
