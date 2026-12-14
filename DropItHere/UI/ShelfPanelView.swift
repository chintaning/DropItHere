import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ShelfPanelView: View {
    @Bindable var shelfManager: ShelfManager
    @Bindable var settings: AppSettings
    let onOpenSettings: () -> Void
    let onHidePanel: () -> Void

    @State private var isSquircleHovered = false
    @State private var isProcessingAction = false
    @State private var showSingleFilesPopover = false

    private var isShelfDropTargeted: Bool {
        shelfManager.isExternalDragTargeted
    }

    private var allURLs: [URL] {
        shelfManager.items.map(\.url)
    }

    var body: some View {
        VStack(spacing: 10) {
            squircleCard

            if !shelfManager.items.isEmpty {
                actionsDropdownButton
            }

            if let status = shelfManager.statusMessage {
                statusPill(status)
            }
        }
        .padding(14)
        .frame(width: 228)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var squircleCard: some View {
        ZStack {
            FrostedGlassBackground(cornerRadius: 44, material: .hudWindow)
                .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
                .shadow(color: .black.opacity(0.32), radius: 18, y: 10)

            // Frosted specular sheen
            RoundedRectangle(cornerRadius: 44, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.22),
                            Color.white.opacity(0.04),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Crisp frosted rim border
            RoundedRectangle(cornerRadius: 44, style: .continuous)
                .strokeBorder(
                    isShelfDropTargeted
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(
                            LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        ),
                    lineWidth: isShelfDropTargeted ? 2.5 : 1.15
                )

            VStack(spacing: 6) {
                topHoverControls
                    .opacity(isSquircleHovered || shelfManager.isPinned ? 1 : 0)
                    .animation(.easeInOut(duration: 0.16), value: isSquircleHovered)

                Spacer(minLength: 0)

                if shelfManager.items.isEmpty {
                    emptyDropPrompt
                } else {
                    StackedFilesView(items: shelfManager.items) {
                        showSingleFilesPopover.toggle()
                    }
                    .popover(isPresented: $showSingleFilesPopover, arrowEdge: .trailing) {
                        SingleFilesHoverView(shelfManager: shelfManager)
                    }

                    stackCaption
                }

                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .frame(width: 196, height: 196)
        .scaleEffect(isShelfDropTargeted ? 1.025 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isShelfDropTargeted)
        .onHover { hovering in
            isSquircleHovered = hovering
        }
    }

    private var topHoverControls: some View {
        HStack(spacing: 8) {
            Button {
                shelfManager.isPinned.toggle()
            } label: {
                Image(systemName: shelfManager.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .foregroundStyle(shelfManager.isPinned ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(shelfManager.isPinned ? "Unpin" : "Pin open")

            Button {
                shelfManager.pasteFromClipboard()
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Paste (⌘V)")

            Spacer()

            if !shelfManager.items.isEmpty {
                Button {
                    showSingleFilesPopover = false
                    shelfManager.clearAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear all")
            }

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button(action: onHidePanel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Hide (Esc)")
        }
        .padding(.horizontal, 4)
    }

    private var emptyDropPrompt: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    isShelfDropTargeted ? Color.accentColor : Color.primary.opacity(0.16),
                    style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                )
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(isShelfDropTargeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
                )

            VStack(spacing: 6) {
                Image(systemName: isShelfDropTargeted ? "arrow.down.circle.fill" : "tray.and.arrow.down")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(isShelfDropTargeted ? Color.accentColor : Color.secondary)
                Text("Drop files here")
                    .font(.caption.weight(.semibold))
                Text("or press ⌘V")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .frame(width: 136, height: 120)
        .padding(.bottom, 6)
    }

    private var stackCaption: some View {
        VStack(spacing: 1) {
            if shelfManager.items.count == 1, let item = shelfManager.items.first {
                Text(item.displayName)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.badgeText ?? item.formattedSize)
                    .font(.system(size: 9))
                    .foregroundStyle(item.badgeText != nil ? .green : .secondary)
                    .lineLimit(1)
            } else {
                Text("\(shelfManager.items.count) files stacked")
                    .font(.caption2.weight(.medium))
                Text("Click for single • Drag for all")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: 156)
    }

    private var actionsDropdownButton: some View {
        ActionsMenuTriggerButton(
            title: shelfManager.areAllSameKind ? "Actions" : "Universal Actions",
            isProcessing: isProcessingAction,
            buildMenu: { buildActionsNSMenu() }
        )
        .frame(width: 196, height: 34)
        .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
    }

    private func buildActionsNSMenu() -> NSMenu {
        let menu = NSMenu()

        if shelfManager.areAllSameKind && shelfManager.allItemsAreImages {
            let header = NSMenuItem(title: "Image Actions", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            menu.addItem(makeActionMenuItem(
                title: "Compress (\(settings.imageFormat.rawValue))",
                systemImage: "photo.badge.arrow.down"
            ) {
                runAction(ImageAction(format: settings.imageFormat, quality: settings.imageQuality))
            })

            let convertItem = NSMenuItem(title: "Convert To…", action: nil, keyEquivalent: "")
            convertItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
            let convertSubmenu = NSMenu()
            for format in ImageOutputFormat.allCases {
                convertSubmenu.addItem(makeActionMenuItem(title: "Convert to \(format.rawValue)", systemImage: nil) {
                    runAction(ImageAction(format: format, quality: settings.imageQuality))
                })
            }
            convertItem.submenu = convertSubmenu
            menu.addItem(convertItem)

            let resizeItem = NSMenuItem(title: "Resize & Multiple Sizes…", action: nil, keyEquivalent: "")
            resizeItem.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
            let resizeSubmenu = NSMenu()

            for scale in [0.75, 0.5, 0.25] {
                let pct = Int(scale * 100)
                resizeSubmenu.addItem(makeActionMenuItem(title: "\(pct)% Scale (\(settings.imageFormat.rawValue))", systemImage: nil) {
                    runAction(ImageAction(format: settings.imageFormat, quality: settings.imageQuality, scaleFactor: scale))
                })
            }
            resizeSubmenu.addItem(.separator())

            for maxPx in [1920, 1280, 1024, 512, 256] {
                resizeSubmenu.addItem(makeActionMenuItem(title: "Max \(maxPx)px (PNG)", systemImage: nil) {
                    runAction(ImageAction(format: .png, quality: 1.0, maxPixelDimension: maxPx))
                })
            }
            resizeSubmenu.addItem(.separator())

            resizeSubmenu.addItem(makeActionMenuItem(
                title: "Export Multi-Size PNGs (128/256/512/1024)",
                systemImage: "square.stack.3d.up"
            ) {
                runMultiSizePNGExport()
            })

            resizeItem.submenu = resizeSubmenu
            menu.addItem(resizeItem)

            menu.addItem(.separator())
        }

        if shelfManager.areAllSameKind && shelfManager.allItemsAreVideos {
            let header = NSMenuItem(title: "Video Actions", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            menu.addItem(makeActionMenuItem(
                title: "Compress (Visually Lossless HEVC)",
                systemImage: "sparkles.tv"
            ) {
                runAction(VideoAction(format: .mp4, compression: .hevcLossless))
            })

            menu.addItem(makeActionMenuItem(
                title: "Compress (Compact Medium MP4)",
                systemImage: "film.stack"
            ) {
                runAction(VideoAction(format: .mp4, compression: .compact))
            })

            let resItem = NSMenuItem(title: "Convert Resolution…", action: nil, keyEquivalent: "")
            resItem.image = NSImage(systemSymbolName: "rectangle.resize", accessibilityDescription: nil)
            let resSubmenu = NSMenu()
            let resPresets: [VideoCompressionPreset] = [.uhd4K, .fhd1080p, .hd720p, .sd540p]
            for preset in resPresets {
                resSubmenu.addItem(makeActionMenuItem(title: "\(preset.rawValue) (MP4)", systemImage: nil) {
                    runAction(VideoAction(format: .mp4, compression: preset))
                })
            }
            resItem.submenu = resSubmenu
            menu.addItem(resItem)

            let convertVideoItem = NSMenuItem(title: "Convert Format…", action: nil, keyEquivalent: "")
            convertVideoItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
            let videoSubmenu = NSMenu()
            for format in [VideoOutputFormat.mp4, .mov, .m4v] {
                videoSubmenu.addItem(makeActionMenuItem(title: "Convert to \(format.rawValue)", systemImage: nil) {
                    runAction(VideoAction(format: format, compression: .passthrough))
                })
            }
            convertVideoItem.submenu = videoSubmenu
            menu.addItem(convertVideoItem)

            menu.addItem(makeActionMenuItem(
                title: "Extract Audio (M4A)",
                systemImage: "waveform"
            ) {
                runAction(VideoAction(format: .m4a, compression: .passthrough))
            })

            menu.addItem(.separator())
        }

        if shelfManager.areAllSameKind && shelfManager.allItemsAreText {
            let header = NSMenuItem(title: "Text Actions", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            menu.addItem(makeActionMenuItem(
                title: "Strip Formatting (Plain .txt)",
                systemImage: "doc.plaintext"
            ) {
                runAction(TextAction(mode: .stripFormattingToFile))
            })

            menu.addItem(makeActionMenuItem(
                title: "Copy Plain Text",
                systemImage: "doc.on.clipboard"
            ) {
                runAction(TextAction(mode: .copyPlainTextToClipboard))
            })

            menu.addItem(.separator())
        }

        if shelfManager.areAllSameKind && shelfManager.allItemsAreWebLinks {
            let header = NSMenuItem(title: "Link Video Actions", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for preset in LinkDownloadPreset.allCases {
                menu.addItem(makeActionMenuItem(
                    title: "Download \(preset.rawValue)",
                    systemImage: preset == .audioM4A ? "waveform" : "arrow.down.circle.fill"
                ) {
                    runAction(LinkDownloadAction(preset: preset, customYtDlpPath: settings.ytDlpPath))
                })
            }

            menu.addItem(makeActionMenuItem(
                title: "Open in Browser",
                systemImage: "safari"
            ) {
                for url in allURLs {
                    if let target = LinkDownloadAction.extractURL(fromWebloc: url) {
                        NSWorkspace.shared.open(target)
                    }
                }
            })

            menu.addItem(.separator())
        }

        let universalHeader = NSMenuItem(title: "Universal Actions", action: nil, keyEquivalent: "")
        universalHeader.isEnabled = false
        menu.addItem(universalHeader)

        menu.addItem(makeActionMenuItem(
            title: "Smart Zip",
            systemImage: "doc.zipper"
        ) {
            runAction(ZipAction())
        })

        if !settings.pinnedFolders.isEmpty {
            let foldersItem = NSMenuItem(title: "Pinned Folders", action: nil, keyEquivalent: "")
            foldersItem.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
            let foldersSubmenu = NSMenu()
            for folder in settings.pinnedFolders {
                foldersSubmenu.addItem(makeActionMenuItem(
                    title: "\(settings.folderTransferMode.rawValue) to \(folder.name)",
                    systemImage: folder.iconName
                ) {
                    let action = FolderAction(folder: folder, mode: settings.folderTransferMode)
                    runAction(action, removeOnMove: settings.folderTransferMode == .move)
                })
            }
            foldersItem.submenu = foldersSubmenu
            menu.addItem(foldersItem)
        }

        return menu
    }

    private func makeActionMenuItem(
        title: String,
        systemImage: String?,
        handler: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, handler: handler)
        if let systemImage {
            item.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil)
        }
        return item
    }

    private func statusPill(_ message: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption2)
            Text(message)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            FrostedGlassBackground(cornerRadius: 14, material: .hudWindow)
                .clipShape(Capsule(style: .continuous))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.20), radius: 6, y: 3)
    }

    private func runMultiSizePNGExport() {
        let urls = allURLs
        guard !urls.isEmpty else { return }
        isProcessingAction = true
        Task {
            defer { isProcessingAction = false }
            do {
                let action = ImageAction(format: .png, quality: 1.0)
                let result = try await action.executeMultiSizePNG(urls: urls)
                for produced in result.producedURLs {
                    shelfManager.replaceOrAddProcessedFile(url: produced, badgeText: result.badgeText)
                }
                shelfManager.showStatus(result.statusMessage)
            } catch {
                shelfManager.showStatus(error.localizedDescription)
            }
        }
    }

    private func runAction(_ action: any DropAction, removeOnMove: Bool = false) {
        let urls = allURLs
        guard !urls.isEmpty else { return }
        isProcessingAction = true
        Task {
            defer { isProcessingAction = false }
            do {
                let result = try await action.execute(urls: urls)
                if removeOnMove {
                    let movedSet = Set(urls.map(\.standardizedFileURL))
                    let idsToRemove = Set(shelfManager.items.filter { movedSet.contains($0.url) }.map(\.id))
                    shelfManager.removeItems(ids: idsToRemove)
                }
                for produced in result.producedURLs {
                    shelfManager.replaceOrAddProcessedFile(url: produced, badgeText: result.badgeText)
                }
                shelfManager.showStatus(result.statusMessage)
            } catch {
                shelfManager.showStatus(error.localizedDescription)
            }
        }
    }
}

@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invokeHandler), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invokeHandler() {
        handler()
    }
}

private struct ActionsMenuTriggerButton: NSViewRepresentable {
    let title: String
    let isProcessing: Bool
    let buildMenu: () -> NSMenu

    func makeNSView(context: Context) -> ActionsMenuNSView {
        ActionsMenuNSView(title: title, isProcessing: isProcessing, buildMenu: buildMenu)
    }

    func updateNSView(_ nsView: ActionsMenuNSView, context: Context) {
        nsView.update(title: title, isProcessing: isProcessing, buildMenu: buildMenu)
    }
}

private final class ActionsMenuNSView: NSView {
    private var buildMenu: () -> NSMenu
    private var isProcessing: Bool = false
    private let effectView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var trackingArea: NSTrackingArea?

    init(title: String, isProcessing: Bool, buildMenu: @escaping () -> NSMenu) {
        self.buildMenu = buildMenu
        self.isProcessing = isProcessing
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 17
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        iconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        iconView.contentTintColor = .controlAccentColor
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        chevronView.contentTintColor = .secondaryLabelColor
        chevronView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, titleLabel, chevronView])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        ])

        update(title: title, isProcessing: isProcessing, buildMenu: buildMenu)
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
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseUp(with event: NSEvent) {
        guard !isProcessing, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        let menu = buildMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: self)
    }

    func update(title: String, isProcessing: Bool, buildMenu: @escaping () -> NSMenu) {
        self.buildMenu = buildMenu
        self.isProcessing = isProcessing
        titleLabel.stringValue = isProcessing ? "Processing…" : title
        alphaValue = isProcessing ? 0.65 : 1.0
    }
}

private struct FrostedGlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
    }
}
