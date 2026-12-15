import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Renders staged files as a stacked pile of thumbnails inside the squircle,
/// supporting single-click (to open the individual-files hover box) and
/// direct drag (to drag all staged files out together).
struct StackedFilesView: View {
    let items: [ShelfItem]
    let onSingleClick: () -> Void
    let onMovedOut: ([UUID]) -> Void
    var onDragModeChanged: ((Bool?) -> Void)? = nil

    @State private var thumbnails: [UUID: NSImage] = [:]
    @State private var isHovered = false

    private var visibleStackItems: [ShelfItem] {
        // Show up to 3 most recent cards, with the newest item on top
        Array(items.suffix(3))
    }

    var body: some View {
        ZStack {
            ForEach(Array(visibleStackItems.enumerated()), id: \.element.id) { index, item in
                let depth = visibleStackItems.count - 1 - index
                StackCardThumbnail(
                    item: item,
                    image: thumbnails[item.id]
                )
                .rotationEffect(.degrees(rotationAngle(forDepth: depth)))
                .offset(x: offsetX(forDepth: depth), y: offsetY(forDepth: depth))
                .scaleEffect(scaleFactor(forDepth: depth))
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.78), value: isHovered)
        .overlay(alignment: .topTrailing) {
            if items.count > 1 {
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.white.opacity(0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    )
                    .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                    .offset(x: 8, y: -8)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            StackDragAndClickOverlay(
                items: items,
                onSingleClick: onSingleClick,
                onMovedOut: onMovedOut,
                onDragModeChanged: { isMove in
                    if isMove != nil {
                        isHovered = false
                    }
                    onDragModeChanged?(isMove)
                }
            )
        }
        .onHover { hovering in
            isHovered = hovering
        }
        .task(id: items.map(\.url)) {
            await loadThumbnails()
        }
    }

    private func scaleFactor(forDepth depth: Int) -> CGFloat {
        if depth == 0 {
            return isHovered ? 1.035 : 1.0
        }
        return 1.0 - CGFloat(depth) * 0.04
    }

    private func rotationAngle(forDepth depth: Int) -> Double {
        switch depth {
        case 0: return 0
        case 1: return isHovered ? -8.5 : -6
        default: return isHovered ? 8.5 : 6
        }
    }

    private func offsetX(forDepth depth: Int) -> CGFloat {
        switch depth {
        case 0: return 0
        case 1: return isHovered ? -9 : -6
        default: return isHovered ? 10 : 7
        }
    }

    private func offsetY(forDepth depth: Int) -> CGFloat {
        switch depth {
        case 0: return isHovered ? -1.5 : 0
        case 1: return isHovered ? 2.5 : 3
        default: return isHovered ? 4.5 : 5
        }
    }

    private func loadThumbnails() async {
        let activeIDs = Set(items.map(\.id))
        thumbnails = thumbnails.filter { activeIDs.contains($0.key) }

        for item in visibleStackItems {
            if thumbnails[item.id] != nil { continue }
            let request = QLThumbnailGenerator.Request(
                fileAt: item.url,
                size: CGSize(width: 160, height: 160),
                scale: 2.0,
                representationTypes: .thumbnail
            )
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                thumbnails[item.id] = rep.nsImage
            } else {
                thumbnails[item.id] = NSWorkspace.shared.icon(forFile: item.url.path)
            }
        }
    }
}

private struct StackCardThumbnail: View {
    let item: ShelfItem
    let image: NSImage?

    var body: some View {
        Group {
            if item.kind == .webLink {
                VStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    if let domain = item.webLinkDomain {
                        Text(domain)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, 8)
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(12)
            }
        }
        .frame(width: 86, height: 86)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
        )
        .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
    }
}

/// AppKit overlay that distinguishes a single click (opens single-file hover box)
/// from a drag gesture (starts an NSDraggingSession with all stacked URLs).
private struct StackDragAndClickOverlay: NSViewRepresentable {
    let items: [ShelfItem]
    let onSingleClick: () -> Void
    let onMovedOut: ([UUID]) -> Void
    let onDragModeChanged: ((Bool?) -> Void)?

    func makeNSView(context: Context) -> StackDragNSView {
        StackDragNSView(
            items: items,
            onSingleClick: onSingleClick,
            onMovedOut: onMovedOut,
            onDragModeChanged: onDragModeChanged
        )
    }

    func updateNSView(_ nsView: StackDragNSView, context: Context) {
        nsView.items = items
        nsView.onSingleClick = onSingleClick
        nsView.onMovedOut = onMovedOut
        nsView.onDragModeChanged = onDragModeChanged
    }
}

private final class StackDragNSView: NSView, NSDraggingSource {
    var items: [ShelfItem]
    var onSingleClick: () -> Void
    var onMovedOut: ([UUID]) -> Void
    var onDragModeChanged: ((Bool?) -> Void)?

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false
    private var activeSessionItemIDs: [UUID] = []
    private var startedWithOption = false
    private var lastReportedOptionHeld: Bool?

    init(
        items: [ShelfItem],
        onSingleClick: @escaping () -> Void,
        onMovedOut: @escaping ([UUID]) -> Void,
        onDragModeChanged: ((Bool?) -> Void)?
    ) {
        self.items = items
        self.onSingleClick = onSingleClick
        self.onMovedOut = onMovedOut
        self.onDragModeChanged = onDragModeChanged
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, !items.isEmpty, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 4 else { return }

        didStartDrag = true
        startedWithOption = event.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.option)
        activeSessionItemIDs = items.map(\.id)

        let draggingItems: [NSDraggingItem] = items.enumerated().map { index, shelfItem in
            let item = NSDraggingItem(pasteboardWriter: shelfItem.url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: shelfItem.url.path)
            let offset = CGFloat(index * 4)
            item.setDraggingFrame(
                NSRect(x: start.x - 20 + offset, y: start.y - 20 + offset, width: 40, height: 40),
                contents: icon
            )
            return item
        }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDrag {
            onSingleClick()
        }
        mouseDownLocation = nil
        didStartDrag = false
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
        onDragModeChanged?(optionHeld)
    }
}
