import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Renders staged files as a stacked pile of thumbnails inside the squircle,
/// supporting single-click (to open the individual-files hover box) and
/// direct drag (to drag all staged files out together).
struct StackedFilesView: View {
    let items: [ShelfItem]
    let onSingleClick: () -> Void

    @State private var thumbnails: [UUID: NSImage] = [:]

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
                .scaleEffect(1.0 - CGFloat(depth) * 0.04)
            }
        }
        .overlay(alignment: .topTrailing) {
            if items.count > 1 {
                Text("\(items.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .offset(x: 8, y: -8)
            }
        }
        .overlay {
            StackDragAndClickOverlay(
                urls: items.map(\.url),
                onSingleClick: onSingleClick
            )
        }
        .task(id: items.map(\.url)) {
            await loadThumbnails()
        }
    }

    private func rotationAngle(forDepth depth: Int) -> Double {
        switch depth {
        case 0: return 0
        case 1: return -6
        default: return 6
        }
    }

    private func offsetX(forDepth depth: Int) -> CGFloat {
        switch depth {
        case 0: return 0
        case 1: return -6
        default: return 7
        }
    }

    private func offsetY(forDepth depth: Int) -> CGFloat {
        switch depth {
        case 0: return 0
        case 1: return 3
        default: return 5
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
            if let image {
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
    let urls: [URL]
    let onSingleClick: () -> Void

    func makeNSView(context: Context) -> StackDragNSView {
        StackDragNSView(urls: urls, onSingleClick: onSingleClick)
    }

    func updateNSView(_ nsView: StackDragNSView, context: Context) {
        nsView.urls = urls
        nsView.onSingleClick = onSingleClick
    }
}

private final class StackDragNSView: NSView, NSDraggingSource {
    var urls: [URL]
    var onSingleClick: () -> Void

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false

    init(urls: [URL], onSingleClick: @escaping () -> Void) {
        self.urls = urls
        self.onSingleClick = onSingleClick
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
        guard !didStartDrag, !urls.isEmpty, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 4 else { return }

        didStartDrag = true
        let draggingItems: [NSDraggingItem] = urls.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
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
        .copy
    }
}
