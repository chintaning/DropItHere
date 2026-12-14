import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Hover box / popover opened when clicking the stacked squircle once,
/// allowing individual files to be dragged out, previewed, or removed.
struct SingleFilesHoverView: View {
    @Bindable var shelfManager: ShelfManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Staged Files (\(shelfManager.items.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Drag any file out")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(shelfManager.items) { item in
                        SingleFileRowView(
                            item: item,
                            isSelected: shelfManager.selectedItemIDs.contains(item.id),
                            onSelect: {
                                shelfManager.selectItem(item)
                            },
                            onQuickLook: {
                                QuickLookCoordinator.shared.togglePreview(for: [item.url])
                            },
                            onRemove: {
                                shelfManager.removeItem(id: item.id)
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
}

private struct SingleFileRowView: View {
    let item: ShelfItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onQuickLook: () -> Void
    let onRemove: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let thumbnail {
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
                    .foregroundStyle(item.badgeText != nil ? .green : .secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isHovered {
                Button(action: onQuickLook) {
                    Image(systemName: "eye")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("Quick Look")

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
        .onTapGesture(count: 2) { onQuickLook() }
        .onTapGesture { onSelect() }
        .onDrag {
            NSItemProvider(object: item.url as NSURL)
        }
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
