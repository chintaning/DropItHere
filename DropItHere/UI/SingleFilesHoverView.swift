import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Hover box / popover opened when clicking the stacked squircle once,
/// allowing individual files to be dragged out, previewed, or removed.
struct SingleFilesHoverView: View {
    @Bindable var shelfManager: ShelfManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if shelfManager.canUndo {
                    Button {
                        shelfManager.undoLastRemoval()
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .help("Undo last removal (⌘Z)")
                } else {
                    Text("⌘/⇧ click • Mid-click")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 4)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(shelfManager.items) { item in
                        let isSelected = shelfManager.selectedItemIDs.contains(item.id)
                        let dragTargets: [ShelfItem] = (isSelected && shelfManager.selectedItems.count > 1)
                            ? shelfManager.selectedItems
                            : [item]
                        SingleFileRowView(
                            item: item,
                            dragItems: dragTargets,
                            isSelected: isSelected,
                            onSelect: { modifiers in
                                shelfManager.notifyUserInteraction()
                                if modifiers.contains(.shift) {
                                    shelfManager.selectRange(to: item)
                                } else if modifiers.contains(.command) {
                                    shelfManager.selectItem(item, extending: true)
                                } else {
                                    shelfManager.selectItem(item, extending: false)
                                }
                            },
                            onQuickLook: {
                                shelfManager.notifyUserInteraction()
                                let urls = (isSelected && shelfManager.selectedItems.count > 1)
                                    ? shelfManager.selectedItems.map(\.url)
                                    : [item.url]
                                QuickLookCoordinator.shared.togglePreview(for: urls)
                            },
                            onRemove: {
                                shelfManager.notifyUserInteraction()
                                shelfManager.removeItem(id: item.id)
                            },
                            onMovedOut: { movedIDs in
                                shelfManager.notifyUserInteraction()
                                shelfManager.removeItems(ids: Set(movedIDs), delayTempCleanup: true)
                                if movedIDs.count == 1 {
                                    shelfManager.showStatus("Moved \(item.displayName) out of box")
                                } else {
                                    shelfManager.showStatus("Moved \(movedIDs.count) items out of box")
                                }
                            },
                            onDragModeChanged: { isMove in
                                shelfManager.outgoingDragIsMove = isMove
                            }
                        )
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(10)
        .frame(width: 260)
    }

    private var headerTitle: String {
        let selectedCount = shelfManager.selectedItemIDs.count
        if selectedCount > 1 {
            return "\(selectedCount) of \(shelfManager.items.count) selected"
        }
        return "Staged Files (\(shelfManager.items.count))"
    }
}

private struct SingleFileRowView: View {
    let item: ShelfItem
    let dragItems: [ShelfItem]
    let isSelected: Bool
    let onSelect: (NSEvent.ModifierFlags) -> Void
    let onQuickLook: () -> Void
    let onRemove: () -> Void
    let onMovedOut: ([UUID]) -> Void
    let onDragModeChanged: (Bool?) -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Group {
                    if item.kind == .webLink {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                            Image(systemName: "globe")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.badgeText ?? item.formattedSize)
                        .font(.system(size: 10))
                        .foregroundStyle(item.webLinkURL != nil ? Color.accentColor : (item.badgeText != nil ? .green : .secondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .overlay {
                SingleFileDragOverlay(
                    dragItems: dragItems,
                    onClick: onSelect,
                    onDoubleClick: {
                        if dragItems.count == 1, let webURL = item.webLinkURL {
                            NSWorkspace.shared.open(webURL)
                        } else {
                            onQuickLook()
                        }
                    },
                    onMiddleClick: onRemove,
                    onMovedOut: onMovedOut,
                    onDragModeChanged: onDragModeChanged
                )
            }

            if isHovered {
                if let webURL = item.webLinkURL {
                    Button {
                        NSWorkspace.shared.open(webURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Browser")
                } else {
                    Button(action: onQuickLook) {
                        Image(systemName: "eye")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("Quick Look")
                }

                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : (isHovered ? Color.primary.opacity(0.07) : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .task(id: item.url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: item.url,
                size: CGSize(width: 60, height: 60),
                scale: 2.0,
                representationTypes: .thumbnail
            )
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                thumbnail = rep.nsImage
            } else {
                thumbnail = NSWorkspace.shared.icon(forFile: item.url.path)
            }
        }
    }
}

private struct SingleFileDragOverlay: NSViewRepresentable {
    let dragItems: [ShelfItem]
    let onClick: (NSEvent.ModifierFlags) -> Void
    let onDoubleClick: () -> Void
    let onMiddleClick: () -> Void
    let onMovedOut: ([UUID]) -> Void
    let onDragModeChanged: (Bool?) -> Void

    func makeNSView(context: Context) -> SingleFileDragNSView {
        SingleFileDragNSView(
            dragItems: dragItems,
            onClick: onClick,
            onDoubleClick: onDoubleClick,
            onMiddleClick: onMiddleClick,
            onMovedOut: onMovedOut,
            onDragModeChanged: onDragModeChanged
        )
    }

    func updateNSView(_ nsView: SingleFileDragNSView, context: Context) {
        nsView.dragItems = dragItems
        nsView.onClick = onClick
        nsView.onDoubleClick = onDoubleClick
        nsView.onMiddleClick = onMiddleClick
        nsView.onMovedOut = onMovedOut
        nsView.onDragModeChanged = onDragModeChanged
    }
}

private final class SingleFileDragNSView: NSView, NSDraggingSource {
    var dragItems: [ShelfItem]
    var onClick: (NSEvent.ModifierFlags) -> Void
    var onDoubleClick: () -> Void
    var onMiddleClick: () -> Void
    var onMovedOut: ([UUID]) -> Void
    var onDragModeChanged: (Bool?) -> Void

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false
    private var startedWithOption = false
    private var lastReportedOptionHeld: Bool?
    private var didMiddleMouseDownInside = false
    private var activeSessionItemIDs: [UUID] = []

    init(
        dragItems: [ShelfItem],
        onClick: @escaping (NSEvent.ModifierFlags) -> Void,
        onDoubleClick: @escaping () -> Void,
        onMiddleClick: @escaping () -> Void,
        onMovedOut: @escaping ([UUID]) -> Void,
        onDragModeChanged: @escaping (Bool?) -> Void
    ) {
        self.dragItems = dragItems
        self.onClick = onClick
        self.onDoubleClick = onDoubleClick
        self.onMiddleClick = onMiddleClick
        self.onMovedOut = onMovedOut
        self.onDragModeChanged = onDragModeChanged
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, !dragItems.isEmpty, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }

        didStartDrag = true
        startedWithOption = event.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.option)
        activeSessionItemIDs = dragItems.map(\.id)

        let draggingItems: [NSDraggingItem] = dragItems.enumerated().map { index, shelfItem in
            let item = NSDraggingItem(pasteboardWriter: shelfItem.url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: shelfItem.url.path)
            let offset = CGFloat(index * 4)
            item.setDraggingFrame(
                NSRect(x: start.x - 16 + offset, y: start.y - 16 + offset, width: 32, height: 32),
                contents: icon
            )
            return item
        }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDrag {
            if event.clickCount >= 2 {
                onDoubleClick()
            } else {
                onClick(event.modifierFlags)
            }
        }
        mouseDownLocation = nil
        didStartDrag = false
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        didMiddleMouseDownInside = bounds.contains(point)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let shouldRemove = didMiddleMouseDownInside && bounds.contains(point)
        didMiddleMouseDownInside = false
        if shouldRemove {
            onMiddleClick()
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        let optionHeld = startedWithOption || NSEvent.modifierFlags.contains(.option)
        reportDragModeIfChanged(optionHeld)
        return optionHeld ? [.move, .copy] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let optionHeld = startedWithOption || NSEvent.modifierFlags.contains(.option)
        reportDragModeIfChanged(optionHeld)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        let optionHeld = startedWithOption || NSEvent.modifierFlags.contains(.option)
        reportDragModeIfChanged(nil)
        if operation != [], (operation == .move || optionHeld), !activeSessionItemIDs.isEmpty {
            let ids = activeSessionItemIDs
            Task { @MainActor [weak self] in
                self?.onMovedOut(ids)
            }
        }
        activeSessionItemIDs = []
        startedWithOption = false
    }

    private func reportDragModeIfChanged(_ optionHeld: Bool?) {
        guard lastReportedOptionHeld != optionHeld else { return }
        lastReportedOptionHeld = optionHeld
        onDragModeChanged(optionHeld)
    }
}
