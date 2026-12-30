import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import CryptoKit

extension Notification.Name {
    static let potetoFocusInput = Notification.Name("poteto.focusInput")
    static let potetoSelectAllInput = Notification.Name("poteto.selectAllInput")
    static let potetoVoiceCaretToEnd = Notification.Name("poteto.voiceCaretToEnd")
}

/// Single source of truth for both the menu bar menu and the potato IP context menu.
enum PotetoMenuSpec {
    static let togglePanel = "Show/Hide Panel"
    static let togglePanelWithHint = "Show/Hide Panel (⌥Space)"
    static let pin = "Always on Top"
    static let autoHide = "Auto-hide Input"
    static let settings = "Settings"
    static let reset = "Reset and Clear"
    static let quit = "Quit"

    static let sharedTitles: [String] = [pin, autoHide, settings]
    static let statusTitles: [String] = [togglePanelWithHint] + sharedTitles + ["", quit]
    static let mascotTitles: [String] = sharedTitles + ["", reset, quit]
}

// MARK: - Carbon global hotkey (defaults to Option+Space, no Accessibility permission required)
final class HotKeyManager {
    private var ref: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    var onTrigger: (() -> Void)?

    func register(keyCode: UInt32 = UInt32(kVK_Space), modifiers: UInt32 = UInt32(optionKey)) {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let ud = userData else { return noErr }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(ud).takeUnretainedValue()
            manager.onTrigger?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)

        let hkID = EventHotKeyID(signature: OSType(0x504F5430), id: 1) // 'POT0'
        RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref = ref { UnregisterEventHotKey(ref); self.ref = nil }
        if let h = handlerRef { RemoveEventHandler(h); self.handlerRef = nil }
    }

    deinit { unregister() }
}

// MARK: - Screen-edge collision geometry (independently regression-tested)
enum MascotAlign: String, Sendable { case leading, center, trailing }

struct PanelGeometry: Sendable {
    let panelWidth: CGFloat = 380
    let panelHeight: CGFloat = 900
    let topPad: CGFloat = 100
    let bottomPad: CGFloat = 24
    let mascotSize = CGSize(width: 60, height: 48)
    let mascotGap: CGFloat = 12
    let cardWidth: CGFloat = 356
    let cardLeft: CGFloat = 12
    let margin: CGFloat = 12
    let popoverHeight: CGFloat = 340

    struct Solution: Sendable {
        let contentOrigin: CGPoint     // Bottom-left of the content area in screen coordinates
        let cardAbove: Bool
        let mascotAlign: MascotAlign
        let popoverBelow: Bool
        let popoverShiftY: CGFloat
        let popoverHeight: CGFloat     // Adapted to remaining screen space so it stays fully on screen
    }

    func mascotCenterLocalX(_ align: MascotAlign) -> CGFloat {
        switch align {
        case .leading:  return cardLeft + 12 + mascotSize.width / 2
        case .center:   return cardLeft + (cardWidth - mascotSize.width) / 2 + mascotSize.width / 2
        case .trailing: return cardLeft + cardWidth - 12 - mascotSize.width / 2
        }
    }

    /// Actual screen rect of the card (used to detect clicks outside).
    func cardScreenRect(origin: CGPoint, cardAbove: Bool, cardHeight: CGFloat) -> CGRect {
        let topLocal = cardAbove
            ? panelHeight - bottomPad - mascotSize.height - mascotGap - cardHeight
            : topPad + mascotSize.height + mascotGap
        return CGRect(x: origin.x + cardLeft,
                      y: origin.y + panelHeight - (topLocal + cardHeight),
                      width: cardWidth, height: cardHeight)
    }

    /// Actual screen rect of the potato IP.
    func mascotScreenRect(origin: CGPoint, cardAbove: Bool, align: MascotAlign) -> CGRect {
        let center = mascotScreenCenter(origin: origin, cardAbove: cardAbove, align: align)
        return CGRect(x: center.x - mascotSize.width / 2,
                      y: center.y - mascotSize.height / 2,
                      width: mascotSize.width, height: mascotSize.height)
    }

    /// Solve the window origin and layout from the target IP position so IP, card and reference
    /// popover stay inside both the visible screen and the panel.
    func solve(mascotTarget: NSPoint, visible: CGRect, cardHeight: CGFloat,
               popoverContentHeight: CGFloat = 340) -> Solution {
        let h = max(80, cardHeight)
        let desiredPopoverHeight = max(60, popoverContentHeight)
        var align: MascotAlign = .center
        if mascotTarget.x < visible.minX + cardLeft + cardWidth / 2 + margin { align = .leading }
        else if mascotTarget.x > visible.maxX - (cardLeft + cardWidth / 2) - margin { align = .trailing }
        let mx = mascotCenterLocalX(align)
        var ox = mascotTarget.x - mx
        let minOX = visible.minX + margin - cardLeft
        let maxOX = visible.maxX - margin - (cardLeft + cardWidth)
        ox = min(max(ox, minOX), maxOX)

        // Default: potato on top, card below; flip card above if it would cross the bottom edge.
        let belowContentTop = mascotTarget.y + topPad + mascotSize.height / 2
        let belowCardTopLocal = topPad + mascotSize.height + mascotGap
        let belowCardBottom = belowContentTop - (belowCardTopLocal + h)
        let belowCardTop = belowContentTop - belowCardTopLocal
        let cardAbove = belowCardBottom < visible.minY + margin || belowCardTop > visible.maxY - margin

        let contentTop: CGFloat
        let cardTopLocal: CGFloat
        let buttonTopLocal: CGFloat
        if !cardAbove {
            contentTop = belowContentTop
            cardTopLocal = belowCardTopLocal
            buttonTopLocal = cardTopLocal + h - 48
        } else {
            let mascotBottom = panelHeight - bottomPad
            contentTop = mascotTarget.y + (mascotBottom - mascotSize.height / 2)
            cardTopLocal = mascotBottom - mascotSize.height - mascotGap - h
            buttonTopLocal = mascotBottom - mascotSize.height - mascotGap - 48
        }
        let oy = contentTop - panelHeight
        // Popover hugs the reference button's top edge (4px); height adapts to space above,
        // falling back below the button only when there is not enough room above.
        let gap: CGFloat = 4
        let windowTop = min(visible.maxY - margin, contentTop)
        let windowBottom = max(visible.minY + margin, contentTop - panelHeight)
        let aboveAnchorLocal = buttonTopLocal - gap
        let belowAnchorLocal = buttonTopLocal + 48 + gap
        let aboveAvail = windowTop - (contentTop - aboveAnchorLocal)
        let belowAvail = (contentTop - belowAnchorLocal) - windowBottom
        let popoverBelow: Bool
        let resolvedHeight: CGFloat
        let popoverTopLocal: CGFloat
        if aboveAvail >= 150 {
            popoverBelow = false
            resolvedHeight = min(desiredPopoverHeight, aboveAvail)
            popoverTopLocal = aboveAnchorLocal - resolvedHeight
        } else if belowAvail >= 150 {
            popoverBelow = true
            resolvedHeight = min(desiredPopoverHeight, belowAvail)
            popoverTopLocal = belowAnchorLocal
        } else if aboveAvail >= belowAvail {
            popoverBelow = false
            resolvedHeight = min(desiredPopoverHeight, max(0, aboveAvail))
            popoverTopLocal = aboveAnchorLocal - resolvedHeight
        } else {
            popoverBelow = true
            resolvedHeight = min(desiredPopoverHeight, max(0, belowAvail))
            popoverTopLocal = belowAnchorLocal
        }
        let popoverShiftY = (popoverTopLocal - buttonTopLocal) + resolvedHeight
        return Solution(contentOrigin: CGPoint(x: ox, y: oy),
                        cardAbove: cardAbove, mascotAlign: align,
                        popoverBelow: popoverBelow, popoverShiftY: popoverShiftY,
                        popoverHeight: resolvedHeight)
    }

    /// Clamps the IP center inside the visible area so it can sit near any corner and remain clickable.
    func clampedTarget(_ center: NSPoint, visible: CGRect) -> NSPoint {
        guard visible.width > 0 else { return center }
        let safe = visible.insetBy(dx: mascotSize.width / 2 + 8,
                                   dy: mascotSize.height / 2 + 8)
        return NSPoint(x: min(max(center.x, safe.minX), safe.maxX),
                       y: min(max(center.y, safe.minY), safe.maxY))
    }

    func mascotScreenCenter(origin: CGPoint, cardAbove: Bool, align: MascotAlign) -> NSPoint {
        let localY = cardAbove ? panelHeight - bottomPad - mascotSize.height / 2
                               : topPad + mascotSize.height / 2
        return NSPoint(x: origin.x + mascotCenterLocalX(align),
                       y: origin.y + panelHeight - localY)
    }

    /// Approximate screen rect of the reference popover (excluded from outside-click detection).
    func referenceButtonScreenRect(origin: CGPoint, cardAbove: Bool, cardHeight: CGFloat,
                                   popoverBelow: Bool, popoverShiftY: CGFloat,
                                   height: CGFloat, buttonWidth: CGFloat) -> CGRect {
        let buttonTopLocal = cardAbove
            ? panelHeight - bottomPad - mascotSize.height - mascotGap - 48
            : topPad + mascotSize.height + mascotGap + cardHeight - 48
        return CGRect(x: origin.x + cardLeft + 16,
                      y: origin.y + panelHeight - (buttonTopLocal + 28),
                      width: buttonWidth, height: 28)
    }

    func popoverScreenRect(origin: CGPoint, cardAbove: Bool, cardHeight: CGFloat,
                           popoverBelow: Bool, popoverShiftY: CGFloat,
                           height: CGFloat) -> CGRect {
        let buttonTopLocal = cardAbove
            ? panelHeight - bottomPad - mascotSize.height - mascotGap - 48
            : topPad + mascotSize.height + mascotGap + cardHeight - 48
        let popTopLocal = buttonTopLocal + (popoverBelow
            ? popoverShiftY - height
            : -height + popoverShiftY)
        return CGRect(x: origin.x + cardLeft + 8,
                      y: origin.y + panelHeight - (popTopLocal + height),
                      width: 340, height: height)
    }
}

// MARK: - Edge-collision state (SwiftUI observable)
@MainActor
final class PanelLayout: ObservableObject {
    let geo = PanelGeometry()
    var panelWidth: CGFloat { geo.panelWidth }
    var panelHeight: CGFloat { geo.panelHeight }
    var topPad: CGFloat { geo.topPad }
    var bottomPad: CGFloat { geo.bottomPad }
    var mascotSize: CGSize { geo.mascotSize }
    var mascotGap: CGFloat { geo.mascotGap }
    var cardWidth: CGFloat { geo.cardWidth }
    var cardLeft: CGFloat { geo.cardLeft }

    @Published var cardHeight: CGFloat = 96
    @Published var cardAbove = false
    @Published var mascotAlign: MascotAlign = .center
    @Published var popoverBelow = false
    @Published var popoverShiftY: CGFloat = 0
    @Published var popoverHeight: CGFloat = 340
    @Published var popoverContentHeight: CGFloat = 340
    weak var controller: FloatingPanelController?

    func requestDrag(dx: CGFloat, dy: CGFloat) {
        controller?.dragBy(dx: dx, dy: dy)
    }

    func requestResync() {
        controller?.syncLayout()
    }

    /// Reactivate the floating panel and return keyboard focus to the input after expanding.
    func focusPanel() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .potetoFocusInput, object: nil)
    }

    func apply(_ s: PanelGeometry.Solution) {
        cardAbove = s.cardAbove
        mascotAlign = s.mascotAlign
        popoverBelow = s.popoverBelow
        popoverShiftY = s.popoverShiftY
        popoverHeight = s.popoverHeight
    }
}

// MARK: - Copying selected text in the result area

/// The result area uses SwiftUI `.textSelection(.enabled)`. In an accessory app without a
/// standard Edit menu, the selected text view may not become first responder, so Cmd+C
/// never reaches it. Walk the panel view hierarchy and copy the selected plain text directly.
enum PanelSelectionCopy {
    @MainActor
    @discardableResult
    static func copySelectedText(in root: NSView?) -> String? {
        guard let root else { return nil }
        var best: NSTextView?
        var bestLength = 0
        root.forEachDescendant { view in
            guard let tv = view as? NSTextView, tv.isSelectable else { return }
            let sel = tv.selectedRange()
            guard sel.length > 0, sel.location + sel.length <= (tv.string as NSString).length else { return }
            if tv.window?.firstResponder === tv || sel.length > bestLength {
                best = tv
                bestLength = sel.length
            }
        }
        guard let tv = best else { return nil }
        let selected = (tv.string as NSString).substring(with: tv.selectedRange())
        guard !selected.isEmpty else { return nil }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected, forType: .string)
        return selected
    }
}

private extension NSView {
    func forEachDescendant(_ body: (NSView) -> Void) {
        body(self)
        for sub in subviews { sub.forEachDescendant(body) }
    }
}

// MARK: - AppKit non-activating floating panel
@MainActor
final class FloatingPanelController {
    let panel: NSPanel
    let layout: PanelLayout
    private let state: AppState
    private var pinCancellable: AnyCancellable?
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?
    private var copyKeyMonitor: Any?

    init(state: AppState) {
        self.state = state
        self.layout = PanelLayout()
        let rect = NSRect(x: 0, y: 0, width: layout.panelWidth, height: layout.panelHeight)
        panel = NSPanel(
            contentRect: rect,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // Transparent window: no colored backing, only the potato and card are visible.
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        let hosting = NSHostingView(rootView: FloatingPanelView(state: state, layout: layout))
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        layout.controller = self
        panel.center()
        let visible = currentVisibleFrame()
        placeMascot(at: NSPoint(x: visible.midX, y: visible.midY), visible: visible)
        panel.orderOut(nil)

        setAlwaysOnTop(state.isAlwaysOnTop)
        pinCancellable = state.$isAlwaysOnTop
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.setAlwaysOnTop($0) }
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.syncLayout() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                let visible = self.currentVisibleFrame()
                let center = self.layout.geo.mascotScreenCenter(
                    origin: self.panel.frame.origin,
                    cardAbove: self.layout.cardAbove,
                    align: self.layout.mascotAlign
                )
                self.placeMascot(at: center, visible: visible)
            }
        }
        // Clicking anywhere outside collapses the input card (the potato IP stays visible).
        let globalClick: (NSEvent) -> Void = { [weak self] _ in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            Task { @MainActor in self.handleOutsideClick(at: point) }
        }
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: globalClick)
        // Panel-local clicks are judged synchronously to avoid async races with state changes.
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if let self, event.window === self.panel {
                let point = self.panel.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
                MainActor.assumeIsolated { self.handleOutsideClick(at: point) }
            }
            return event
        }
        // Cmd+C on selected result text: copy from the actual selected text view.
        copyKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, let ch = event.charactersIgnoringModifiers?.lowercased(), ch == "c" {
                if MainActor.assumeIsolated({ PanelSelectionCopy.copySelectedText(in: self.panel.contentView) != nil }) {
                    return nil
                }
            }
            return event
        }
    }

    deinit {
        if let m = outsideClickGlobalMonitor { NSEvent.removeMonitor(m) }
        if let m = outsideClickLocalMonitor { NSEvent.removeMonitor(m) }
        if let m = copyKeyMonitor { NSEvent.removeMonitor(m) }
        if let m = moveObserver { NotificationCenter.default.removeObserver(m) }
        if let m = screenObserver { NotificationCenter.default.removeObserver(m) }
    }

    /// Any click outside the card, potato IP and reference popover immediately collapses the input card.
    @MainActor func handleOutsideClick(at point: NSPoint) {
        guard state.hideOnOutsideClick, !state.shouldIgnoreOutsideClick() else { return }
        guard panel.isVisible, !state.isClosed, !state.showSettings else { return }
        guard isOutsideClickPoint(point) else { return }
        if !state.isCollapsed {
            withAnimation(.easeInOut(duration: 0.18)) { state.isCollapsed = true }
        }
        state.isRefOpen = false
    }

    /// Pure geometry: whether a click falls outside the card, potato IP and reference popover.
    @MainActor func isOutsideClickPoint(_ point: NSPoint) -> Bool {
        guard panel.isVisible else { return false }
        let origin = panel.frame.origin
        let geo = layout.geo
        let card = geo.cardScreenRect(origin: origin, cardAbove: layout.cardAbove,
                                      cardHeight: layout.cardHeight)
        let mascot = geo.mascotScreenRect(origin: origin, cardAbove: layout.cardAbove,
                                          align: layout.mascotAlign)
        if card.contains(point) || mascot.contains(point) { return false }
        if state.isRefOpen {
            let pop = geo.popoverScreenRect(origin: origin, cardAbove: layout.cardAbove,
                                            cardHeight: layout.cardHeight,
                                            popoverBelow: layout.popoverBelow,
                                            popoverShiftY: layout.popoverShiftY,
                                            height: layout.popoverHeight)
            if pop.contains(point) { return false }
        }
        return true
    }

    func currentVisibleFrame() -> CGRect {
        let point = NSEvent.mouseLocation
        let byMouse = NSScreen.screens.first { $0.visibleFrame.contains(point) }
        let byPanel = panel.screen
        return (byMouse ?? byPanel ?? NSScreen.main)?.visibleFrame ?? .zero
    }

    var currentMascotCenter: NSPoint {
        layout.geo.mascotScreenCenter(origin: panel.frame.origin,
                                      cardAbove: layout.cardAbove,
                                      align: layout.mascotAlign)
    }

    /// Solve the whole window layout for a target IP position (card flip, horizontal align, popover avoidance).
    @MainActor private func placeMascot(at center: NSPoint, visible: CGRect) {
        let target = layout.geo.clampedTarget(center, visible: visible)
        let s = layout.geo.solve(mascotTarget: target, visible: visible, cardHeight: layout.cardHeight)
        panel.setFrameOrigin(NSPoint(x: s.contentOrigin.x, y: s.contentOrigin.y))
        layout.apply(s)
    }

    @MainActor func syncLayout() {
        let visible = currentVisibleFrame()
        let s = layout.geo.solve(mascotTarget: currentMascotCenter,
                                 visible: visible, cardHeight: layout.cardHeight,
                                 popoverContentHeight: layout.popoverContentHeight)
        layout.apply(s)
    }

    /// Move the window while dragging the IP, clamping the IP center inside the visible area.
    @MainActor func dragBy(dx: CGFloat, dy: CGFloat) {
        let cur = currentMascotCenter
        moveMascot(to: NSPoint(x: cur.x + dx, y: cur.y + dy))
    }

    @MainActor func moveMascot(to center: NSPoint) {
        placeMascot(at: center, visible: currentVisibleFrame())
    }

    @MainActor func setAlwaysOnTop(_ on: Bool) {
        panel.level = on ? .floating : .normal
        panel.collectionBehavior = on
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.canJoinAllSpaces]
    }

    @MainActor func toggle(triggerAt: Date? = nil, suppressOutsideClickFor seconds: TimeInterval = 0) {
        if panel.isVisible {
            state.stopVoiceIfRecording()
            panel.orderOut(nil)
        } else {
            let start = triggerAt ?? Date()
            if seconds > 0 {
                // Suppress the outside click immediately following first-launch auto-show.
                state.suppressOutsideClickUntil = Date().addingTimeInterval(seconds)
            }
            state.restore()
            placeMascot(at: currentMascotCenter, visible: currentVisibleFrame())
            // Activate the app and make the panel key so keyboard input goes straight to the input box.
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            // Ensure the panel really appears even when activation is ignored for an accessory app.
            panel.orderFrontRegardless()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .potetoFocusInput, object: nil)
            }
            PerfBridge.emit("wake", elapsedMs: Date().timeIntervalSince(start) * 1000, detail: "hotkey_to_panel")
        }
    }
}

// MARK: - App entry point
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var hotKey = HotKeyManager()
    private var panelController: FloatingPanelController?
    private var settingsWindow: SettingsWindowController?
    private var state: AppState?
    private var corpus: CorpusStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--selftest") { return }
        NSApp.setActivationPolicy(.accessory)
        Self.setupMainMenu()

        let resDir = bundleResourceDir()
        guard let corpus = CorpusStore(
                  resourceURL: resDir.appendingPathComponent("corpus.sqlite"),
                  manifestURL: resDir.appendingPathComponent("manifest.json")
              ),
              let engine = try? LocalRuleEngine.load(url: resDir.appendingPathComponent("rules.json"), corpus: corpus) else {
            let alert = NSAlert()
            alert.messageText = "Could not load the bundled methodology library"
            alert.informativeText = "Make sure corpus.sqlite, manifest.json and rules.json are shipped with the app and have not been modified."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        self.corpus = corpus
        let appState = AppState(corpus: corpus, engine: engine)
        self.state = appState
        let controller = FloatingPanelController(state: appState)
        self.panelController = controller
        self.settingsWindow = SettingsWindowController(state: appState)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem?.button {
            btn.image = MenuBarPotatoIcon.image(size: 20)
            btn.title = ""
            btn.toolTip = "Poteto Prompt Translator - Option+Space"
        }
        statusItem?.menu = Self.makeStatusMenu(target: self)

        hotKey.onTrigger = { [weak self] in
            let t = Date()
            Task { @MainActor in self?.panelController?.toggle(triggerAt: t) }
        }
        hotKey.register()
        // Cold launch shows the panel once at the bottom right (fresh install or restart), so it is
        // never hidden after an install/relaunch; ⌥Space or clicking the IP still toggles it in-session.
        // --selftest returns above, --preview* controls display itself.
        let isPreview = CommandLine.arguments.contains { $0.hasPrefix("--preview") }
        if !isPreview {
            _ = Self.shouldAutoShowPanelOnFirstLaunch(isPreview: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let controller = self?.panelController, !controller.panel.isVisible else { return }
                let vis = controller.currentVisibleFrame()
                let g = controller.layout.geo
                controller.moveMascot(to: NSPoint(x: vis.maxX - g.mascotSize.width / 2 - 12,
                                                  y: vis.minY + g.mascotSize.height / 2 + 12))
                controller.toggle(suppressOutsideClickFor: 2.0)
            }
        }
        if CommandLine.arguments.contains("--preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.panelController?.toggle()
                if let idx = CommandLine.arguments.firstIndex(of: "--preview-input"),
                   idx + 1 < CommandLine.arguments.count, let st = self?.state {
                    st.input = CommandLine.arguments[idx + 1]
                    st.translate()
                    if CommandLine.arguments.contains("--preview-ref") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { st.isRefOpen = true }
                    }
                } else if CommandLine.arguments.contains("--preview-sample"), let st = self?.state {
                    st.input = "Make this page look more high-end"
                    st.translate()
                    if CommandLine.arguments.contains("--preview-ref") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { st.isRefOpen = true }
                    }
                }
                if CommandLine.arguments.contains("--preview-collapsed"), let st = self?.state {
                    st.isCollapsed = true
                }
                if CommandLine.arguments.contains("--preview-pin"), let st = self?.state {
                    st.isAlwaysOnTop = true
                }
                if let idx = CommandLine.arguments.firstIndex(of: "--preview-text"),
                   idx + 1 < CommandLine.arguments.count, let st = self?.state {
                    st.input = CommandLine.arguments[idx + 1]
                }
                if CommandLine.arguments.contains("--preview-clear"), let st = self?.state {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { st.clearInput() }
                }
                if CommandLine.arguments.contains("--preview-settings"), let st = self?.state {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { st.showSettings = true }
                }
                if let idx = CommandLine.arguments.firstIndex(of: "--preview-corner"),
                   idx + 1 < CommandLine.arguments.count {
                    let corner = CommandLine.arguments[idx + 1]
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        guard let ctrl = self?.panelController else { return }
                        let vis = NSScreen.main?.visibleFrame ?? .zero
                        let g = ctrl.layout.geo
                        let target: NSPoint
                        switch corner {
                        case "top-right":
                            target = NSPoint(x: vis.maxX - g.mascotSize.width / 2 - 8,
                                             y: vis.maxY - g.mascotSize.height / 2 - 8)
                        case "bottom-left":
                            target = NSPoint(x: vis.minX + g.mascotSize.width / 2 + 8,
                                             y: vis.minY + g.mascotSize.height / 2 + 8)
                        default: return
                        }
                        ctrl.moveMascot(to: target)
                    }
                }
                if CommandLine.arguments.contains("--preview-copy-check") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                        guard let panel = self?.panelController?.panel else { return }
                        var nativeResult: SelectablePromptTextView?
                        panel.contentView?.forEachDescendant { view in
                            guard nativeResult == nil, let tv = view as? SelectablePromptTextView,
                                  tv.string.count > 40 else { return }
                            nativeResult = tv
                        }
                        if let tv = nativeResult { tv.selectedRange = NSRange(location: 0, length: 6) }
                        let copied = nativeResult?.copySelectedPlainText()
                        let paste = NSPasteboard.general.string(forType: .string)
                        let menuCopy = NSApp.mainMenu?.items.first?.submenu?
                            .items.first(where: { $0.keyEquivalent == "c" })?.action == #selector(NSTextView.copy(_:))
                        let line = "[COPY_CHECK] nativeResultView=\(nativeResult != nil) copied=\(copied ?? "nil") pasteboard=\(paste ?? "nil") mainMenuCopy=\(menuCopy)\n"
                        try? line.write(toFile: "/tmp/poteto-en-copy-check.txt", atomically: true, encoding: .utf8)
                    }
                }
                if CommandLine.arguments.contains("--preview-focus-log") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                        guard let p = self?.panelController?.panel else { return }
                        let line = "[FOCUS] isActive=\(NSApp.isActive) isKey=\(p.isKeyWindow) level=\(p.level.rawValue) firstResponder=\(String(describing: p.firstResponder))\n"
                        try? line.write(toFile: "/tmp/poteto-focus-result.txt", atomically: true, encoding: .utf8)
                    }
                }
            }
        }
    }

    /// Legacy fixed first-launch key, kept for compatibility; actual gating uses a build fingerprint.
    /// Standard Edit menu so Cmd+C/Cmd+A dispatch through the responder chain in an accessory app.
    static func setupMainMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSTextView.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSTextView.selectAll(_:)), keyEquivalent: "a"))
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    static let firstLaunchDefaultsKey = "poteto.didShowPanelOnFirstLaunch.v3"

    /// Build fingerprint bound to the executable contents so every newly installed build shows once.
    static func currentBuildID(bundle: Bundle = .main) -> String {
        let exe = bundle.executableURL
            ?? bundle.bundleURL.appendingPathComponent("Contents/MacOS/PotetoTranslatorEN")
        guard let data = try? Data(contentsOf: exe) else {
            return "fallback-\(bundle.infoDictionary?["CFBundleVersion"] as? String ?? "0")"
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func firstLaunchKey(for buildID: String) -> String {
        "poteto.didShowPanelOnFirstLaunch.build.\(buildID)"
    }

    static func shouldAutoShowPanelOnFirstLaunch(
        defaults: UserDefaults = .standard,
        isPreview: Bool = false,
        buildID: String? = nil
    ) -> Bool {
        guard !isPreview else { return false }
        let id = buildID ?? currentBuildID()
        let key = firstLaunchKey(for: id)
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        defaults.set(true, forKey: firstLaunchDefaultsKey)
        defaults.set(true, forKey: "poteto.didShowPanelOnFirstLaunch.v2")
        defaults.set(true, forKey: "poteto.didShowPanelOnFirstLaunch")
        return true
    }

    static func makeStatusMenu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = target
        let toggleItem = NSMenuItem(title: PotetoMenuSpec.togglePanelWithHint, action: #selector(togglePanel), keyEquivalent: "")
        toggleItem.identifier = NSUserInterfaceItemIdentifier("togglePanel")
        toggleItem.target = target
        menu.addItem(toggleItem)
        let pinItem = NSMenuItem(title: PotetoMenuSpec.pin, action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        pinItem.identifier = NSUserInterfaceItemIdentifier("pin")
        pinItem.target = target
        menu.addItem(pinItem)
        let hideItem = NSMenuItem(title: PotetoMenuSpec.autoHide, action: #selector(toggleHideOnOutsideClick), keyEquivalent: "")
        hideItem.identifier = NSUserInterfaceItemIdentifier("hideOnOutsideClick")
        hideItem.target = target
        menu.addItem(hideItem)
        let settingsItem = NSMenuItem(title: PotetoMenuSpec.settings, action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.identifier = NSUserInterfaceItemIdentifier("settings")
        settingsItem.target = target
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: PotetoMenuSpec.quit, action: #selector(quit), keyEquivalent: "q")
        return menu
    }

    @objc private func togglePanel() { panelController?.toggle() }
    @objc private func toggleAlwaysOnTop() { state?.isAlwaysOnTop.toggle() }
    @objc private func toggleHideOnOutsideClick() { state?.hideOnOutsideClick.toggle() }
    @objc private func openSettings() {
        state?.showSettings = true
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension AppDelegate: NSMenuDelegate {
    private func refreshMenuStates(_ menu: NSMenu) {
        menu.items.first(where: { $0.identifier?.rawValue == "pin" })?.state =
            (state?.isAlwaysOnTop ?? false) ? .on : .off
        menu.items.first(where: { $0.identifier?.rawValue == "hideOnOutsideClick" })?.state =
            (state?.hideOnOutsideClick ?? true) ? .on : .off
    }
    func menuWillOpen(_ menu: NSMenu) { refreshMenuStates(menu) }
    func menuDidClose(_ menu: NSMenu) { refreshMenuStates(menu) }
}

private func bundleResourceDir() -> URL {
    if let url = Bundle.main.resourceURL,
       FileManager.default.fileExists(atPath: url.appendingPathComponent("corpus.sqlite").path) {
        return url
    }
    let exe = URL(fileURLWithPath: CommandLine.arguments.first ?? ".")
    var dir = exe.deletingLastPathComponent()
    if dir.lastPathComponent == "MacOS" {
        dir = dir.deletingLastPathComponent().deletingLastPathComponent()
        return dir.appendingPathComponent("Resources")
    }
    return dir.appendingPathComponent("Resources")
}

@main
struct PotetoApp {
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            let res = bundleResourceDir()
            PerfBridge.emit("index", elapsedMs: 0, detail: "selftest_start")
            guard let corpus = CorpusStore(
                resourceURL: res.appendingPathComponent("corpus.sqlite"),
                manifestURL: res.appendingPathComponent("manifest.json")
            ) else { exit(1) }
            let t0 = Date()
            do {
                let engine = try LocalRuleEngine.load(url: res.appendingPathComponent("rules.json"), corpus: corpus)
                PerfBridge.emit("index", elapsedMs: Date().timeIntervalSince(t0) * 1000, detail: "rules_loaded")
                DispatchQueue.main.async {
                    exit(Selftest.run(corpus: corpus, engine: engine) ? 0 : 1)
                }
            } catch {
                fputs("[Poteto] could not load rules.json: \(error)\n", stderr); exit(1)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
