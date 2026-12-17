import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ShelfPanelView: View {
    @Bindable var shelfManager: ShelfManager
    @Bindable var settings: AppSettings
    let onOpenSettings: () -> Void
    let onHidePanel: () -> Void

    @State private var isSquircleHovered = false
    @State private var showSingleFilesPopover = false

    private var isShelfDropTargeted: Bool {
        shelfManager.isExternalDragTargeted
    }

    private var rimTintColor: Color? {
        guard shelfManager.areAllSameKind else { return nil }
        if shelfManager.allItemsAreImages { return .cyan }
        if shelfManager.allItemsAreVideos { return .purple }
        if shelfManager.allItemsAreText { return .orange }
        if shelfManager.allItemsAreWebLinks { return .blue }
        return nil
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
        .padding(.horizontal, 34)
        .padding(.top, 26)
        .padding(.bottom, 22)
        .frame(width: 264)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var squircleCard: some View {
        ZStack {
            FrostedGlassBackground(cornerRadius: 44, material: .popover)
                .shadow(color: .black.opacity(0.24), radius: 14, y: 6)

            // Drop-target highlight and optional subtle single-kind tint
            if isShelfDropTargeted {
                RoundedRectangle(cornerRadius: 44, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .allowsHitTesting(false)
            } else if let rimTintColor {
                RoundedRectangle(cornerRadius: 44, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [rimTintColor.opacity(0.24), rimTintColor.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
                    .animation(.easeInOut(duration: 0.2), value: rimTintColor)
                    .allowsHitTesting(false)
            }

            // Inner ambient glow inside the tray during background processing
            SquircleInnerGlow(
                isActive: shelfManager.isProcessingAction,
                tint: rimTintColor ?? .accentColor
            )
            .animation(.easeInOut(duration: 0.25), value: shelfManager.isProcessingAction)

            VStack(spacing: 6) {
                topHoverControls
                    .opacity(isSquircleHovered || shelfManager.isPinned || showSingleFilesPopover ? 1.0 : 0.80)
                    .animation(.easeInOut(duration: 0.16), value: isSquircleHovered)

                Spacer(minLength: 0)

                if shelfManager.items.isEmpty {
                    emptyDropPrompt
                } else {
                    StackedFilesView(
                        items: shelfManager.items,
                        onSingleClick: {
                            showSingleFilesPopover.toggle()
                        },
                        onMovedOut: { ids in
                            shelfManager.removeItems(ids: Set(ids), delayTempCleanup: true)
                            shelfManager.showStatus("Moved \(ids.count) item\(ids.count == 1 ? "" : "s") out of box")
                        },
                        onDragModeChanged: { isMove in
                            shelfManager.outgoingDragIsMove = isMove
                        }
                    )
                    .popover(isPresented: $showSingleFilesPopover, arrowEdge: .trailing) {
                        SingleFilesHoverView(shelfManager: shelfManager)
                    }

                    stackCaption
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
        .overlay(alignment: .bottom) {
            if let indicator = shelfManager.activeDragIndicator {
                dragTransferBadge(indicator)
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.14), value: shelfManager.activeDragIndicator)
        .frame(width: 196, height: 196)
        .scaleEffect(isShelfDropTargeted ? 1.025 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isShelfDropTargeted)
        .onHover { hovering in
            isSquircleHovered = hovering
        }
        .onChange(of: showSingleFilesPopover) { _, _ in
            shelfManager.notifyUserInteraction()
        }
    }

    private var topHoverControls: some View {
        HStack(spacing: 8) {
            Button {
                shelfManager.isPinned.toggle()
            } label: {
                Image(systemName: shelfManager.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 10.5))
                    .foregroundStyle(shelfManager.isPinned ? Color.accentColor : Color.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(shelfManager.isPinned ? "Unpin" : "Pin open")

            Button {
                shelfManager.pasteFromClipboard()
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Paste (⌘V)")

            Spacer(minLength: 4)

            if !shelfManager.items.isEmpty {
                Button {
                    showSingleFilesPopover = false
                    shelfManager.clearAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear all")
            }

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button(action: onHidePanel) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide (Esc)")
        }
        .padding(.horizontal, 4)
    }

    private func dragTransferBadge(_ indicator: DragTransferIndicator) -> some View {
        HStack(spacing: 4) {
            Image(systemName: indicator.symbolName)
                .font(.system(size: 9, weight: .semibold))
            Text(indicator.label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(indicator.isMove ? Color.orange : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    (indicator.isMove ? Color.orange : Color.white).opacity(0.30),
                    lineWidth: 0.85
                )
        )
        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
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
        .frame(width: 136, height: 114)
        .padding(.bottom, 4)
    }

    private var stackCaption: some View {
        VStack(spacing: 1) {
            if shelfManager.items.count == 1, let item = shelfManager.items.first {
                if let webURL = item.webLinkURL {
                    Button {
                        shelfManager.notifyUserInteraction()
                        NSWorkspace.shared.open(webURL)
                    } label: {
                        VStack(spacing: 1) {
                            HStack(spacing: 3) {
                                Text(item.displayName)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.badgeText ?? item.webLinkDomain ?? "Open link")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open \(webURL.absoluteString)")
                } else {
                    Text(item.displayName)
                        .font(.caption2.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.badgeText ?? item.formattedSize)
                        .font(.system(size: 9))
                        .foregroundStyle(item.badgeText != nil ? .green : .secondary)
                        .lineLimit(1)
                }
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

    private var processingTitleText: String {
        if let label = shelfManager.actionProgressLabel, !label.isEmpty {
            return label
        }
        if let progress = shelfManager.actionProgress {
            return "Processing \(Int((progress * 100).rounded()))%"
        }
        return "Processing…"
    }

    private var actionsDropdownButton: some View {
        ActionsMenuTriggerButton(
            title: shelfManager.areAllSameKind ? "Actions" : "Universal Actions",
            isProcessing: shelfManager.isProcessingAction,
            processingTitle: processingTitleText,
            buildMenu: { buildActionsNSMenu() },
            onMenuOpenChanged: { isOpen in
                shelfManager.setActionMenuOpen(isOpen)
            }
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
            FrostedGlassBackground(cornerRadius: 12, material: .popover)
        )
        .shadow(color: .black.opacity(0.20), radius: 6, y: 3)
    }

    private func runMultiSizePNGExport() {
        let urls = allURLs
        guard !urls.isEmpty else { return }
        shelfManager.beginActionProgress(label: "Exporting 0%")
        Task {
            defer {
                shelfManager.endActionProgress()
            }
            do {
                let action = ImageAction(format: .png, quality: 1.0)
                let result = try await action.executeMultiSizePNG(urls: urls) { progress, label in
                    Task { @MainActor in
                        shelfManager.updateActionProgress(progress, label: label)
                    }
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

    private func runAction(_ action: any DropAction, removeOnMove: Bool = false) {
        let urls = allURLs
        guard !urls.isEmpty else { return }
        shelfManager.beginActionProgress()
        Task {
            defer {
                shelfManager.endActionProgress()
            }
            do {
                let result = try await action.execute(urls: urls) { progress, label in
                    Task { @MainActor in
                        shelfManager.updateActionProgress(progress, label: label)
                    }
                }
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
    let processingTitle: String
    let buildMenu: () -> NSMenu
    let onMenuOpenChanged: (Bool) -> Void

    func makeNSView(context: Context) -> ActionsMenuNSView {
        ActionsMenuNSView(
            title: title,
            isProcessing: isProcessing,
            processingTitle: processingTitle,
            buildMenu: buildMenu,
            onMenuOpenChanged: onMenuOpenChanged
        )
    }

    func updateNSView(_ nsView: ActionsMenuNSView, context: Context) {
        nsView.update(
            title: title,
            isProcessing: isProcessing,
            processingTitle: processingTitle,
            buildMenu: buildMenu,
            onMenuOpenChanged: onMenuOpenChanged
        )
    }
}

private final class ActionsMenuNSView: NSView {
    private var buildMenu: () -> NSMenu
    private var onMenuOpenChanged: (Bool) -> Void
    private var isProcessing: Bool = false
    private let glassView: NSView?
    private let fallbackEffectView: NSVisualEffectView?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var trackingArea: NSTrackingArea?

    init(
        title: String,
        isProcessing: Bool,
        processingTitle: String,
        buildMenu: @escaping () -> NSMenu,
        onMenuOpenChanged: @escaping (Bool) -> Void
    ) {
        self.buildMenu = buildMenu
        self.onMenuOpenChanged = onMenuOpenChanged
        self.isProcessing = isProcessing

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 17
            glass.tintColor = FrostedGlassBackground.adaptiveFrostTint(hovered: false)
            glass.translatesAutoresizingMaskIntoConstraints = false
            self.glassView = glass
            self.fallbackEffectView = nil
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.translatesAutoresizingMaskIntoConstraints = false
            self.glassView = nil
            self.fallbackEffectView = effect
        }

        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 17
        layer?.cornerCurve = .continuous

        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            layer?.masksToBounds = false
            addSubview(glass)

            let container = NSView()
            container.autoresizingMask = [.width, .height]
            glass.contentView = container

            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        } else if let effectView = fallbackEffectView {
            layer?.masksToBounds = true
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            addSubview(effectView)

            NSLayoutConstraint.activate([
                effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
                effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
                effectView.topAnchor.constraint(equalTo: topAnchor),
                effectView.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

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

        let contentHost: NSView
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView, let container = glass.contentView {
            contentHost = container
        } else {
            contentHost = self
        }
        contentHost.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentHost.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: contentHost.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentHost.trailingAnchor, constant: -12)
        ])

        update(
            title: title,
            isProcessing: isProcessing,
            processingTitle: processingTitle,
            buildMenu: buildMenu,
            onMenuOpenChanged: onMenuOpenChanged
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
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
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.tintColor = FrostedGlassBackground.adaptiveFrostTint(hovered: true)
        } else {
            layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.tintColor = FrostedGlassBackground.adaptiveFrostTint(hovered: false)
        } else {
            layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        // Claim click so window background drag does not intercept button taps.
    }

    override func mouseUp(with event: NSEvent) {
        guard !isProcessing, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onMenuOpenChanged(true)
        defer { onMenuOpenChanged(false) }
        let menu = buildMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: self)
    }

    func update(
        title: String,
        isProcessing: Bool,
        processingTitle: String,
        buildMenu: @escaping () -> NSMenu,
        onMenuOpenChanged: @escaping (Bool) -> Void
    ) {
        self.buildMenu = buildMenu
        self.onMenuOpenChanged = onMenuOpenChanged
        self.isProcessing = isProcessing
        titleLabel.stringValue = isProcessing ? processingTitle : title
        chevronView.isHidden = isProcessing
        alphaValue = isProcessing ? 0.80 : 1.0
    }
}

private struct SquircleInnerGlow: View {
    let isActive: Bool
    let tint: Color

    var body: some View {
        if isActive {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let angle = t.truncatingRemainder(dividingBy: 2.2) / 2.2 * 360.0
                let breath = 0.5 + 0.5 * sin(t * 2.8)

                ZStack {
                    tint.opacity(0.05 + 0.045 * breath)

                    AngularGradient(
                        gradient: Gradient(colors: [
                            tint.opacity(0.10),
                            tint.opacity(0.56),
                            tint.opacity(0.22),
                            tint.opacity(0.10)
                        ]),
                        center: .center
                    )
                    .frame(width: 290, height: 290)
                    .rotationEffect(.degrees(angle))
                    .frame(width: 196, height: 196)
                    .mask(
                        RoundedRectangle(cornerRadius: 44, style: .continuous)
                            .stroke(lineWidth: 16)
                            .blur(radius: 10)
                    )
                }
            }
            .frame(width: 196, height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 44, style: .continuous))
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }
}

private struct FrostedGlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat
    let material: NSVisualEffectView.Material

    static func adaptiveFrostTint(hovered: Bool = false) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isDark {
                return NSColor(calibratedWhite: hovered ? 0.19 : 0.14, alpha: hovered ? 0.60 : 0.56)
            } else {
                return NSColor(calibratedWhite: hovered ? 0.99 : 0.95, alpha: hovered ? 0.68 : 0.62)
            }
        }
    }

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NonHitTestingGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            glass.tintColor = Self.adaptiveFrostTint()
            return glass
        }

        let view = NonHitTestingVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if #available(macOS 26.0, *), let glass = nsView as? NSGlassEffectView {
            if glass.cornerRadius != cornerRadius {
                glass.cornerRadius = cornerRadius
            }
            if glass.style != .regular {
                glass.style = .regular
            }
        } else if let effectView = nsView as? NSVisualEffectView {
            if effectView.material != material {
                effectView.material = material
            }
            if effectView.layer?.cornerRadius != cornerRadius {
                effectView.layer?.cornerRadius = cornerRadius
            }
        }
    }
}

@available(macOS 26.0, *)
private final class NonHitTestingGlassEffectView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class NonHitTestingVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
