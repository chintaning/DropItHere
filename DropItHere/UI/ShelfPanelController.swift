import AppKit
import SwiftUI

final class ShelfPanel: NSPanel {
    var onPasteCommand: (() -> Bool)?
    var onUndoCommand: (() -> Bool)?
    var onSelectAllCommand: (() -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Allow edge-parked drawer states to tuck partially off screen edges and above the menu bar.
        frameRect
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !(firstResponder is NSTextView),
           event.modifierFlags.contains(.command),
           let key = event.charactersIgnoringModifiers?.lowercased() {
            if key == "v", let onPasteCommand, onPasteCommand() {
                return true
            }
            if key == "z", !event.modifierFlags.contains(.shift),
               let onUndoCommand, onUndoCommand() {
                return true
            }
            if key == "a", let onSelectAllCommand, onSelectAllCommand() {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class ShelfPanelController: NSObject, NSWindowDelegate {
    enum ParkedEdge: Equatable {
        case left
        case right
    }

    struct EdgeDockGeometry: Equatable {
        let edge: ParkedEdge
        let openOrigin: NSPoint
        let tuckedOrigin: NSPoint
    }

    private struct SlideAnimationState {
        let generation: Int
        let moveGeneration: Int?
        let startOrigin: NSPoint
        let targetOrigin: NSPoint
        let startAlpha: CGFloat
        let targetAlpha: CGFloat
        let startTime: CFTimeInterval
        let duration: TimeInterval
        let curve: SlideCurve
        let completion: (@MainActor () -> Void)?
    }

    private enum SlideCurve {
        case easeOutQuart
        case easeOutQuint
        case easeInCubic

        func evaluate(_ progress: Double) -> CGFloat {
            let t = min(max(progress, 0.0), 1.0)
            switch self {
            case .easeOutQuart:
                let inv = 1.0 - t
                return CGFloat(1.0 - inv * inv * inv * inv)
            case .easeOutQuint:
                let inv = 1.0 - t
                return CGFloat(1.0 - inv * inv * inv * inv * inv)
            case .easeInCubic:
                return CGFloat(t * t * t)
            }
        }
    }

    @MainActor
    private final class DisplayLinkProxy: NSObject {
        weak var owner: ShelfPanelController?

        init(owner: ShelfPanelController) {
            self.owner = owner
        }

        @objc func step(_ displayLink: CADisplayLink) {
            owner?.handleSlideDisplayLinkTick()
        }
    }

    private let panel: ShelfPanel
    private let shelfManager: ShelfManager
    private let settings: AppSettings
    private nonisolated(unsafe) var keyMonitor: Any?
    private nonisolated(unsafe) var globalClickMonitor: Any?
    private nonisolated(unsafe) var localClickMonitor: Any?
    private nonisolated(unsafe) var slideDisplayLink: CADisplayLink?
    private var slideState: SlideAnimationState?
    private var slideGeneration = 0
    private var inactivityTask: Task<Void, Never>?
    private var userMoveSettlementTask: Task<Void, Never>?
    private var hoverExitDebounceTask: Task<Void, Never>?
    private var parkedHoverWatchTask: Task<Void, Never>?
    private let inactivityTimeout: TimeInterval = 8.0
    private let emptyInactivityTimeout: TimeInterval = 4.5
    private(set) var isVisible = false
    private(set) var parkedEdge: ParkedEdge?
    private var parkedOpenOrigin: NSPoint?
    private(set) var isTuckedInEdge = false
    private var suppressHoverUntilReentry = false
    private var isMouseOverTray = false
    private var isProgrammaticMove = false
    private var programmaticMoveGeneration = 0

    var isParkedAtEdge: Bool {
        parkedEdge != nil
    }

    init(
        shelfManager: ShelfManager = .shared,
        settings: AppSettings = .shared,
        onOpenSettings: @escaping () -> Void
    ) {
        self.shelfManager = shelfManager
        self.settings = settings

        let panelSize = NSSize(width: 264, height: 348)
        let panel = ShelfPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        self.panel = panel
        super.init()
        panel.delegate = self

        panel.onPasteCommand = { [weak self, weak shelfManager] in
            self?.resetInactivityTimer()
            return shelfManager?.pasteFromClipboard() ?? false
        }
        panel.onUndoCommand = { [weak self, weak shelfManager] in
            self?.resetInactivityTimer()
            return shelfManager?.undoLastRemoval() ?? false
        }
        panel.onSelectAllCommand = { [weak self, weak shelfManager] in
            guard let shelfManager, !shelfManager.items.isEmpty else { return false }
            self?.resetInactivityTimer()
            shelfManager.selectAll()
            return true
        }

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
        hostingView.wantsLayer = true
        hostingView.layer?.masksToBounds = false

        let dropContainer = PanelDropContainerView(frame: NSRect(origin: .zero, size: panelSize))
        dropContainer.autoresizingMask = [.width, .height]
        dropContainer.wantsLayer = true
        dropContainer.layer?.masksToBounds = false
        dropContainer.onDragTargetedChanged = { [weak self, weak shelfManager] targeted, optionHeld in
            shelfManager?.isExternalDragTargeted = targeted
            shelfManager?.isExternalDragOptionHeld = targeted && optionHeld
            if targeted {
                if self?.settings.enableHaptics == true {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                self?.resetInactivityTimer()
            }
            self?.updateParkedAppearanceAndTimers()
        }
        dropContainer.onDragOptionChanged = { [weak shelfManager] optionHeld in
            guard let shelfManager else { return }
            if !shelfManager.isExternalDragTargeted {
                shelfManager.isExternalDragTargeted = true
            }
            if shelfManager.isExternalDragOptionHeld != optionHeld {
                shelfManager.isExternalDragOptionHeld = optionHeld
            }
        }
        dropContainer.onPerformDrop = { [weak self, weak shelfManager] pasteboard, moveFiles in
            guard let shelfManager else { return false }
            let accepted = shelfManager.acceptDrop(from: pasteboard, moveFiles: moveFiles)
            if accepted {
                if self?.settings.enableHaptics == true {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                }
                self?.resetInactivityTimer()
            }
            self?.updateParkedAppearanceAndTimers()
            return accepted
        }
        dropContainer.onHoverChanged = { [weak self] hovering in
            guard let self else { return }
            if hovering {
                self.hoverExitDebounceTask?.cancel()
                self.hoverExitDebounceTask = nil
                if self.suppressHoverUntilReentry {
                    guard !self.isProgrammaticMove else { return }
                    self.suppressHoverUntilReentry = false
                }
                self.isMouseOverTray = true
                self.updateParkedAppearanceAndTimers()
            } else {
                self.hoverExitDebounceTask?.cancel()
                self.hoverExitDebounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard let self, !Task.isCancelled else { return }
                    let activeOrigin = self.isTuckedInEdge
                        ? self.panel.frame.origin
                        : (self.parkedOpenOrigin ?? self.panel.frame.origin)
                    let activeFrame = NSRect(origin: activeOrigin, size: self.panel.frame.size)
                    let stillInside = NSMouseInRect(
                        NSEvent.mouseLocation,
                        activeFrame.insetBy(dx: 20, dy: 12),
                        false
                    )
                    if !stillInside {
                        self.suppressHoverUntilReentry = false
                        self.isMouseOverTray = false
                        self.updateParkedAppearanceAndTimers()
                    }
                }
            }
        }
        dropContainer.onUserActivity = { [weak self] in
            self?.resetInactivityTimer()
        }
        shelfManager.onUserInteraction = { [weak self] in
            self?.resetInactivityTimer()
            self?.updateParkedAppearanceAndTimers()
        }
        shelfManager.onItemsChanged = { [weak self] in
            self?.updateParkedAppearanceAndTimers()
        }
        dropContainer.addSubview(hostingView)

        panel.contentView = dropContainer
        installKeyMonitor()
    }

    func toggle(on screen: NSScreen? = nil, anchorRect: NSRect? = nil, focusPanel: Bool = true) {
        if isVisible {
            hide()
        } else {
            show(on: screen, anchorRect: anchorRect, focusPanel: focusPanel)
        }
    }

    func show(on targetScreen: NSScreen? = nil, anchorRect: NSRect? = nil, focusPanel: Bool = false) {
        // If already parked at an edge while holding files, keep its parked position during drag hover
        if isVisible, isParkedAtEdge, !shelfManager.items.isEmpty, !focusPanel {
            updateParkedAppearanceAndTimers()
            return
        }

        let screen = anchorRect.flatMap { rect in NSScreen.screens.first(where: { $0.frame.intersects(rect) }) }
            ?? targetScreen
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
        let targetY = visibleTop - panelSize.height - 10
        let startY = targetY + 14

        if focusPanel {
            NSApp.activate(ignoringOtherApps: true)
        }

        parkedEdge = nil
        parkedOpenOrigin = nil
        isTuckedInEdge = false
        suppressHoverUntilReentry = false
        hoverExitDebounceTask?.cancel()
        hoverExitDebounceTask = nil
        let moveGen = beginProgrammaticMove()

        let moveTarget = NSPoint(x: x, y: targetY)

        if !isVisible {
            stopSlideAnimation()
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: startY), size: panelSize), display: true)
            panel.alphaValue = 0.01
            if focusPanel {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
            isVisible = true

            endProgrammaticMove(moveGen)
            animateSlide(
                to: moveTarget,
                alpha: 1.0,
                duration: 0.22,
                curve: .easeOutQuart,
                trackAsProgrammatic: true
            ) { [weak self] in
                self?.updateParkedAppearanceAndTimers()
            }
        } else {
            stopSlideAnimation()
            panel.setFrame(NSRect(origin: moveTarget, size: panelSize), display: true)
            panel.alphaValue = 1.0
            endProgrammaticMove(moveGen)
            if focusPanel {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
        isMouseOverTray = NSMouseInRect(NSEvent.mouseLocation, panel.frame.insetBy(dx: 20, dy: 12), false)
        installOutsideClickMonitors()
        resetInactivityTimer()
        updateParkedAppearanceAndTimers()
    }

    func resetInactivityTimer() {
        inactivityTask?.cancel()
        guard isVisible else { return }
        if isParkedAtEdge, !shelfManager.items.isEmpty {
            inactivityTask = nil
            return
        }
        let delay = shelfManager.items.isEmpty ? emptyInactivityTimeout : inactivityTimeout
        inactivityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.attemptInactivityHide()
        }
    }

    private func attemptInactivityHide() {
        guard isVisible, !shelfManager.isPinned else { return }
        if isParkedAtEdge, !shelfManager.items.isEmpty {
            return
        }

        // Don't hide while the cursor is over the panel, an action menu/popover is open,
        // an external drag is active, or an action is processing.
        let mouseOverPanel = NSMouseInRect(NSEvent.mouseLocation, panel.frame.insetBy(dx: -8, dy: -8), false)
        let hasActivePopoverOrMenu = !(panel.childWindows?.isEmpty ?? true)
            || shelfManager.isActionMenuOpen
        if mouseOverPanel
            || hasActivePopoverOrMenu
            || shelfManager.isExternalDragTargeted
            || shelfManager.isProcessingAction {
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
        parkedEdge = nil
        parkedOpenOrigin = nil
        isTuckedInEdge = false
        suppressHoverUntilReentry = false
        isMouseOverTray = false
        hoverExitDebounceTask?.cancel()
        hoverExitDebounceTask = nil
        stopParkedHoverWatch()
        userMoveSettlementTask?.cancel()
        userMoveSettlementTask = nil
        shelfManager.isActionMenuOpen = false
        shelfManager.clearDragIndicators()
        inactivityTask?.cancel()
        inactivityTask = nil
        removeOutsideClickMonitors()
        let currentOrigin = panel.frame.origin
        let endY = currentOrigin.y + 24

        animateSlide(
            to: NSPoint(x: currentOrigin.x, y: endY),
            alpha: 0.0,
            duration: 0.16,
            curve: .easeInCubic,
            trackAsProgrammatic: true
        ) { [weak self] in
            guard let self, !self.isVisible else { return }
            self.panel.orderOut(nil)
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard isVisible, !isProgrammaticMove else { return }
        scheduleUserMoveSettlement()
    }

    private func beginProgrammaticMove() -> Int {
        programmaticMoveGeneration += 1
        isProgrammaticMove = true
        return programmaticMoveGeneration
    }

    private func endProgrammaticMove(_ generation: Int) {
        if programmaticMoveGeneration == generation {
            isProgrammaticMove = false
        }
    }

    private func scheduleUserMoveSettlement() {
        stopSlideAnimation()
        if panel.alphaValue < 0.99 {
            panel.alphaValue = 1.0
        }
        parkedEdge = nil
        parkedOpenOrigin = nil
        isTuckedInEdge = false
        suppressHoverUntilReentry = false
        hoverExitDebounceTask?.cancel()
        hoverExitDebounceTask = nil
        stopParkedHoverWatch()
        userMoveSettlementTask?.cancel()
        userMoveSettlementTask = Task { [weak self] in
            var polls = 0
            while (NSEvent.pressedMouseButtons & 1) != 0 && polls < 600 {
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled { return }
                polls += 1
            }
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            self?.userMoveSettlementTask = nil
            self?.finishUserDragMove()
        }
    }

    private func finishUserDragMove() {
        guard isVisible else { return }
        let frame = panel.frame
        let center = NSPoint(x: frame.midX, y: frame.midY)
        let screen = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) }) ?? NSScreen.main

        if let screen,
           let dock = Self.edgeDockGeometry(
               for: frame,
               visibleFrame: screen.visibleFrame,
               hasItems: !shelfManager.items.isEmpty
           ) {
            parkedEdge = dock.edge
            parkedOpenOrigin = dock.openOrigin
            if !shelfManager.items.isEmpty {
                // Immediately tuck into the edge (20% peek, semi-transparent) on unclick.
                suppressHoverUntilReentry = true
                isMouseOverTray = false
                updateParkedAppearanceAndTimers()
                return
            }

            suppressHoverUntilReentry = false
            isTuckedInEdge = false
            animateSlide(
                to: dock.openOrigin,
                alpha: 1.0,
                duration: 0.24,
                curve: .easeOutQuart,
                trackAsProgrammatic: true
            ) { [weak self] in
                self?.refreshHoverAndAppearanceAfterMove()
            }
        } else {
            parkedEdge = nil
            parkedOpenOrigin = nil
            isTuckedInEdge = false
            suppressHoverUntilReentry = false
            refreshHoverAndAppearanceAfterMove()
        }
    }

    private func refreshHoverAndAppearanceAfterMove() {
        isMouseOverTray = NSMouseInRect(NSEvent.mouseLocation, panel.frame.insetBy(dx: 20, dy: 12), false)
        updateParkedAppearanceAndTimers()
        resetInactivityTimer()
    }

    private func updateParkedAppearanceAndTimers() {
        guard isVisible, userMoveSettlementTask == nil else { return }

        let hasItems = !shelfManager.items.isEmpty
        let hasActiveChild = !(panel.childWindows?.isEmpty ?? true)
        let hoverRect = panel.frame.insetBy(dx: 20, dy: 12)
        let mouseInsideFrame = NSMouseInRect(NSEvent.mouseLocation, hoverRect, false)
        if !isProgrammaticMove {
            if suppressHoverUntilReentry && !mouseInsideFrame {
                suppressHoverUntilReentry = false
            }
            isMouseOverTray = !suppressHoverUntilReentry && mouseInsideFrame
        }
        let hoverActive = !suppressHoverUntilReentry && (isMouseOverTray || mouseInsideFrame)
        let isInteracting = hoverActive
            || shelfManager.isExternalDragTargeted
            || shelfManager.outgoingDragIsMove != nil
            || shelfManager.isActionMenuOpen
            || shelfManager.isProcessingAction
            || hasActiveChild

        if let edge = parkedEdge {
            let openOrigin = parkedOpenOrigin ?? panel.frame.origin
            let openFrame = NSRect(origin: openOrigin, size: panel.frame.size)
            let center = NSPoint(x: openFrame.midX, y: openFrame.midY)
            let screen = NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) }) ?? NSScreen.main
            let refreshedDock = screen.map {
                Self.edgeDockGeometry(
                    forEdge: edge,
                    panelFrame: openFrame,
                    visibleFrame: $0.visibleFrame,
                    hasItems: hasItems
                )
            }
            if let refreshedDock {
                parkedOpenOrigin = refreshedDock.openOrigin
            }

            let targetOpenOrigin = refreshedDock?.openOrigin ?? openOrigin
            let targetTuckedOrigin = refreshedDock?.tuckedOrigin ?? openOrigin

            let shouldTuck = hasItems && !isInteracting
            let targetOrigin = shouldTuck ? targetTuckedOrigin : targetOpenOrigin
            let targetAlpha: CGFloat = shouldTuck ? 0.38 : 1.0

            let currentTargetOrigin = slideState?.targetOrigin ?? panel.frame.origin
            let currentTargetAlpha = slideState?.targetAlpha ?? panel.alphaValue
            let targetAlreadyActive = slideState != nil
                && abs(currentTargetOrigin.x - targetOrigin.x) <= 0.5
                && abs(currentTargetOrigin.y - targetOrigin.y) <= 0.5
                && abs(currentTargetAlpha - targetAlpha) <= 0.01

            let needsMove = abs(panel.frame.origin.x - targetOrigin.x) > 0.5
                || abs(panel.frame.origin.y - targetOrigin.y) > 0.5
            let needsFade = abs(panel.alphaValue - targetAlpha) > 0.01

            isTuckedInEdge = shouldTuck

            if !targetAlreadyActive && (needsMove || needsFade) {
                animateSlide(
                    to: needsMove ? targetOrigin : panel.frame.origin,
                    alpha: targetAlpha,
                    duration: shouldTuck ? 0.38 : 0.30,
                    curve: .easeOutQuint,
                    trackAsProgrammatic: needsMove
                )
            }

            if hasItems {
                inactivityTask?.cancel()
                inactivityTask = nil
                startParkedHoverWatchIfNeeded()
            } else {
                stopParkedHoverWatch()
                if inactivityTask == nil {
                    resetInactivityTimer()
                }
            }
            return
        }

        stopParkedHoverWatch()
        let activeTargetAlpha = slideState?.targetAlpha ?? panel.alphaValue
        if abs(activeTargetAlpha - 1.0) > 0.01 {
            animateSlide(
                to: panel.frame.origin,
                alpha: 1.0,
                duration: 0.18,
                curve: .easeOutQuart,
                trackAsProgrammatic: false
            )
        }
        if inactivityTask == nil {
            resetInactivityTimer()
        }
    }

    private func animateSlide(
        to targetOrigin: NSPoint,
        alpha targetAlpha: CGFloat,
        duration: TimeInterval,
        curve: SlideCurve,
        trackAsProgrammatic: Bool,
        completion: (@MainActor () -> Void)? = nil
    ) {
        stopSlideAnimation()
        slideGeneration += 1
        let generation = slideGeneration
        let moveGen = trackAsProgrammatic ? beginProgrammaticMove() : nil

        let startOrigin = panel.frame.origin
        let startAlpha = panel.alphaValue
        let state = SlideAnimationState(
            generation: generation,
            moveGeneration: moveGen,
            startOrigin: startOrigin,
            targetOrigin: targetOrigin,
            startAlpha: startAlpha,
            targetAlpha: targetAlpha,
            startTime: CACurrentMediaTime(),
            duration: max(duration, 0.01),
            curve: curve,
            completion: completion
        )
        slideState = state

        let proxy = DisplayLinkProxy(owner: self)
        let displayLink = panel.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.step(_:)))
        displayLink.add(to: .main, forMode: .common)
        slideDisplayLink = displayLink
    }

    private func stopSlideAnimation() {
        slideDisplayLink?.invalidate()
        slideDisplayLink = nil
        if let activeMoveGen = slideState?.moveGeneration {
            endProgrammaticMove(activeMoveGen)
        }
        slideState = nil
    }

    private func handleSlideDisplayLinkTick() {
        guard let state = slideState, state.generation == slideGeneration else {
            stopSlideAnimation()
            return
        }

        let elapsed = CACurrentMediaTime() - state.startTime
        let progress = min(max(elapsed / state.duration, 0.0), 1.0)
        let eased = state.curve.evaluate(progress)

        let nextX = state.startOrigin.x + (state.targetOrigin.x - state.startOrigin.x) * eased
        let nextY = state.startOrigin.y + (state.targetOrigin.y - state.startOrigin.y) * eased
        let nextAlpha = state.startAlpha + (state.targetAlpha - state.startAlpha) * eased

        if abs(panel.alphaValue - nextAlpha) > 0.001 {
            panel.alphaValue = nextAlpha
        }
        let nextOrigin = NSPoint(x: nextX, y: nextY)
        if abs(panel.frame.origin.x - nextOrigin.x) > 0.05 || abs(panel.frame.origin.y - nextOrigin.y) > 0.05 {
            panel.setFrame(NSRect(origin: nextOrigin, size: panel.frame.size), display: false)
        }

        if progress >= 1.0 {
            panel.alphaValue = state.targetAlpha
            panel.setFrame(NSRect(origin: state.targetOrigin, size: panel.frame.size), display: false)
            let completion = state.completion
            stopSlideAnimation()
            completion?()
        }
    }

    private func startParkedHoverWatchIfNeeded() {
        guard parkedHoverWatchTask == nil, isVisible, parkedEdge != nil, !shelfManager.items.isEmpty else {
            return
        }
        parkedHoverWatchTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { break }
                guard self.isVisible, self.parkedEdge != nil, !self.shelfManager.items.isEmpty else {
                    break
                }
                if self.isProgrammaticMove || self.userMoveSettlementTask != nil {
                    continue
                }
                let mouseInside = NSMouseInRect(
                    NSEvent.mouseLocation,
                    self.panel.frame.insetBy(dx: 20, dy: 12),
                    false
                )
                if self.suppressHoverUntilReentry {
                    if !mouseInside {
                        self.suppressHoverUntilReentry = false
                    }
                    continue
                }
                if mouseInside != self.isMouseOverTray || (self.isTuckedInEdge == mouseInside) {
                    self.isMouseOverTray = mouseInside
                    self.updateParkedAppearanceAndTimers()
                }
            }
            self?.parkedHoverWatchTask = nil
        }
    }

    private func stopParkedHoverWatch() {
        parkedHoverWatchTask?.cancel()
        parkedHoverWatchTask = nil
    }

    static func edgeDockGeometry(
        for panelFrame: NSRect,
        visibleFrame: NSRect,
        hasItems: Bool,
        edgeThreshold: CGFloat = 48
    ) -> EdgeDockGeometry? {
        let horizontalInset: CGFloat = 34

        let visibleMinX = panelFrame.minX + horizontalInset
        let visibleMaxX = panelFrame.maxX - horizontalInset

        let leftDist = visibleMinX - visibleFrame.minX
        let rightDist = visibleFrame.maxX - visibleMaxX

        let nearLeft = leftDist <= edgeThreshold
        let nearRight = rightDist <= edgeThreshold

        let chosenEdge: ParkedEdge
        if nearLeft && (!nearRight || leftDist <= rightDist) {
            chosenEdge = .left
        } else if nearRight {
            chosenEdge = .right
        } else {
            return nil
        }

        return edgeDockGeometry(
            forEdge: chosenEdge,
            panelFrame: panelFrame,
            visibleFrame: visibleFrame,
            hasItems: hasItems
        )
    }

    static func edgeDockGeometry(
        forEdge chosenEdge: ParkedEdge,
        panelFrame: NSRect,
        visibleFrame: NSRect,
        hasItems: Bool
    ) -> EdgeDockGeometry {
        let horizontalInset: CGFloat = 34
        let topInset: CGFloat = 26
        let squircleWidth: CGFloat = 196
        let squircleHeight: CGFloat = 196
        let visibleContentHeight: CGFloat = hasItems ? (squircleHeight + 10 + 34) : squircleHeight
        let bottomOffsetFromPanelMinY = (panelFrame.height - topInset) - visibleContentHeight

        let edgeMargin: CGFloat = 6
        let horizontalPeek: CGFloat = (squircleWidth * 0.20).rounded()

        let minClampedX = visibleFrame.minX + edgeMargin - horizontalInset
        let maxClampedX = visibleFrame.maxX - edgeMargin - (panelFrame.width - horizontalInset)

        let minClampedY = visibleFrame.minY + edgeMargin - bottomOffsetFromPanelMinY
        let maxClampedY = visibleFrame.maxY - edgeMargin - (panelFrame.height - topInset)
        let clampedY = min(max(panelFrame.minY, minClampedY), maxClampedY)

        switch chosenEdge {
        case .left:
            let openX = minClampedX
            let tuckedX = visibleFrame.minX + horizontalPeek - (panelFrame.width - horizontalInset)
            return EdgeDockGeometry(
                edge: .left,
                openOrigin: NSPoint(x: openX, y: clampedY),
                tuckedOrigin: NSPoint(x: tuckedX, y: clampedY)
            )
        case .right:
            let openX = maxClampedX
            let tuckedX = visibleFrame.maxX - horizontalPeek - horizontalInset
            return EdgeDockGeometry(
                edge: .right,
                openOrigin: NSPoint(x: openX, y: clampedY),
                tuckedOrigin: NSPoint(x: tuckedX, y: clampedY)
            )
        }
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

            // Cmd + Z -> Undo last removal
            if event.charactersIgnoringModifiers?.lowercased() == "z",
               event.modifierFlags.contains(.command),
               !event.modifierFlags.contains(.shift) {
                self.resetInactivityTimer()
                if self.shelfManager.undoLastRemoval() {
                    return nil
                }
            }

            // Cmd + A -> Select all staged items
            if event.charactersIgnoringModifiers?.lowercased() == "a",
               event.modifierFlags.contains(.command),
               !self.shelfManager.items.isEmpty {
                self.resetInactivityTimer()
                self.shelfManager.selectAll()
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
        guard isVisible, !shelfManager.isPinned, !shelfManager.isActionMenuOpen else { return }
        if isParkedAtEdge, !shelfManager.items.isEmpty { return }

        if let eventWindow {
            if eventWindow === panel { return }
            if panel.childWindows?.contains(eventWindow) == true { return }
            if eventWindow.className.contains("Menu") { return }
            // Don't double-toggle when clicking the status bar button itself (its overlay handles toggle)
            if eventWindow.className.contains("NSStatusBar") { return }
        }

        if NSMouseInRect(locationInScreen, panel.frame.insetBy(dx: 28, dy: 20), false) { return }
        if panel.childWindows?.contains(where: { NSMouseInRect(locationInScreen, $0.frame, false) }) == true {
            return
        }

        hide()
    }

    deinit {
        slideDisplayLink?.invalidate()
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
    var onDragTargetedChanged: ((Bool, Bool) -> Void)?
    var onDragOptionChanged: ((Bool) -> Void)?
    var onPerformDrop: ((NSPasteboard, Bool) -> Bool)?
    var onHoverChanged: ((Bool) -> Void)?
    var onUserActivity: (() -> Void)?
    private var trackingArea: NSTrackingArea?
    private var windowDragStartEvent: NSEvent?

    override var mouseDownCanMoveWindow: Bool { true }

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
        let trackingRect = bounds.insetBy(dx: 20, dy: 12)
        let area = NSTrackingArea(
            rect: trackingRect.isEmpty ? bounds : trackingRect,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.trackingArea = area
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        onUserActivity?()
        windowDragStartEvent = event
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let startEvent = windowDragStartEvent {
            let dx = event.locationInWindow.x - startEvent.locationInWindow.x
            let dy = event.locationInWindow.y - startEvent.locationInWindow.y
            if hypot(dx, dy) >= 3 {
                windowDragStartEvent = nil
                onUserActivity?()
                window?.performDrag(with: startEvent)
                return
            }
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        windowDragStartEvent = nil
        onUserActivity?()
        super.mouseUp(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        onUserActivity?()
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        onUserActivity?()
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return [] }
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        onDragTargetedChanged?(true, optionHeld)
        return optionHeld ? .move : .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return [] }
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        onDragOptionChanged?(optionHeld)
        return optionHeld ? .move : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDragTargetedChanged?(false, false)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        onDragTargetedChanged?(false, false)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDragTargetedChanged?(false, false)
        if sender.draggingSource != nil { return false }
        let moveFiles = NSEvent.modifierFlags.contains(.option)
        return onPerformDrop?(sender.draggingPasteboard, moveFiles) ?? false
    }
}
