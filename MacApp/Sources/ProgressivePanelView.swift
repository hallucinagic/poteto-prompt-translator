import SwiftUI
import AppKit

// Native mouse hot zone for the potato IP:
// Left-click toggles the input box; dragging moves the window only and never toggles the input; right-click shows the native menu.
final class MascotClickView: NSView, NSMenuDelegate {
    var onLeftClick: (() -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onRightClick: (() -> Void)?
    var onMenuAction: ((String) -> Void)?
    var onMenuClose: (() -> Void)?
    private var popupMenu: NSMenu?
    var isPinned = false
    var hideOnOutsideClick = true

    // Handle dragging here so window-background dragging never conflicts with the click toggle
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Injectable pointer reader: real mouse location in production, simulated coordinates in selftest
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private var downScreenPoint: NSPoint?
    private var lastScreenPoint: NSPoint?
    private var didDrag = false
    private let dragThreshold: CGFloat = 4

    override func mouseDown(with event: NSEvent) {
        let p = pointerLocation()
        downScreenPoint = p
        lastScreenPoint = p
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downScreenPoint, let last = lastScreenPoint else { return }
        let cur = pointerLocation()
        if !didDrag, hypot(cur.x - down.x, cur.y - down.y) > dragThreshold {
            didDrag = true
        }
        lastScreenPoint = cur
        if didDrag {
            onDrag?(cur.x - last.x, cur.y - last.y)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let down = downScreenPoint else { return }
        let cur = pointerLocation()
        let moved = didDrag || hypot(cur.x - down.x, cur.y - down.y) > dragThreshold
        downScreenPoint = nil
        lastScreenPoint = nil
        didDrag = false
        if !moved { onLeftClick?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
        let m = makeContextMenu()
        popupMenu = m
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// Matches the menu bar menu, plus "Reset and Clear"; Settings and Quit show ⌘, / ⌘Q:
    /// Always on Top / Auto-hide Input / Settings / separator / Reset and Clear / Quit
    func makeContextMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        let pin = NSMenuItem(title: PotetoMenuSpec.pin, action: #selector(menuAction(_:)), keyEquivalent: "")
        pin.identifier = NSUserInterfaceItemIdentifier("pin")
        pin.target = self
        m.addItem(pin)
        let hide = NSMenuItem(title: PotetoMenuSpec.autoHide, action: #selector(menuAction(_:)), keyEquivalent: "")
        hide.identifier = NSUserInterfaceItemIdentifier("hideOnOutsideClick")
        hide.target = self
        m.addItem(hide)
        let settings = NSMenuItem(title: PotetoMenuSpec.settings, action: #selector(menuAction(_:)), keyEquivalent: ",")
        settings.identifier = NSUserInterfaceItemIdentifier("settings")
        settings.target = self
        m.addItem(settings)
        m.addItem(NSMenuItem.separator())
        let reset = NSMenuItem(title: PotetoMenuSpec.reset, action: #selector(menuAction(_:)), keyEquivalent: "")
        reset.identifier = NSUserInterfaceItemIdentifier("reset")
        reset.target = self
        m.addItem(reset)
        let quit = NSMenuItem(title: PotetoMenuSpec.quit, action: #selector(menuAction(_:)), keyEquivalent: "q")
        quit.identifier = NSUserInterfaceItemIdentifier("quit")
        quit.target = self
        m.addItem(quit)
        refreshMenuStates(m)
        return m
    }

    private func refreshMenuStates(_ menu: NSMenu) {
        menu.items.first(where: { $0.identifier?.rawValue == "pin" })?.state = isPinned ? .on : .off
        menu.items.first(where: { $0.identifier?.rawValue == "hideOnOutsideClick" })?.state =
            hideOnOutsideClick ? .on : .off
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        onMenuAction?(sender.identifier?.rawValue ?? "")
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenuStates(menu) }

    func menuDidClose(_ menu: NSMenu) {
        refreshMenuStates(menu)
        onMenuClose?()
        self.popupMenu = nil
    }
}

private struct MascotClickArea: NSViewRepresentable {
    let isPinned: Bool
    let hideOnOutsideClick: Bool
    let onLeftClick: () -> Void
    let onDrag: (CGFloat, CGFloat) -> Void
    let onRightClick: () -> Void
    let onMenuAction: (String) -> Void
    let onMenuClose: () -> Void

    func makeNSView(context: Context) -> MascotClickView {
        let v = MascotClickView()
        updateNSView(v, context: context)
        return v
    }
    func updateNSView(_ v: MascotClickView, context: Context) {
        v.isPinned = isPinned
        v.hideOnOutsideClick = hideOnOutsideClick
        v.onLeftClick = onLeftClick
        v.onDrag = onDrag
        v.onRightClick = onRightClick
        v.onMenuAction = onMenuAction
        v.onMenuClose = onMenuClose
    }
}

// macOS 13 compatible Escape monitor (onKeyPress requires macOS 14+)
private final class EscapeMonitor: ObservableObject {
    @Published var count = 0
    private var monitor: Any?
    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.count += 1 }
            return event
        }
    }
    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}

/// Reliable mouse tracking on a non-activating panel using an AppKit NSTrackingArea,
/// instead of SwiftUI .onHover (which may not fire while the NSPanel is inactive).
final class RefHoverTrackView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var onClick: (() -> Void)?
    private var tracking: NSTrackingArea?
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

struct RefHoverArea: NSViewRepresentable {
    let onEnter: () -> Void
    let onExit: () -> Void
    let onClick: (() -> Void)?
    let content: AnyView

    func makeNSView(context: Context) -> RefHoverTrackView {
        let v = RefHoverTrackView()
        let host = NSHostingView(rootView: content)
        host.autoresizingMask = [.width, .height]
        host.frame = v.bounds
        v.addSubview(host)
        return v
    }
    func updateNSView(_ v: RefHoverTrackView, context: Context) {
        v.onEnter = onEnter
        v.onExit = onExit
        v.onClick = onClick
        if let host = v.subviews.first as? NSHostingView<AnyView> {
            host.rootView = content
            host.frame = v.bounds
        }
    }
}

/// Geometry-driven reference popover hover state machine:
/// - Uses real screen rects + NSEvent.mouseLocation, avoiding flaky entered/exited events on inactive panels;
/// - Hovering the reference button for openDelay opens it (anti-misclick yet responsive); clicking toggles immediately;
/// - Stays open while the pointer is in the popover or the 6pt narrow bridge between button and popover;
/// - Closes immediately once the pointer leaves the button, popover and bridge, with no lingering grace period;
/// - After click-to-close, suppresses auto-reopen until the pointer leaves the button.
final class RefHoverController: ObservableObject {
    @Published private(set) var isOpen = false
    var openDelay: TimeInterval = 0.13
    var closeDelay: TimeInterval = 0.12
    /// Real on-screen rects of the button and popover, injected by ProgressivePanelView
    var rectProvider: (() -> (button: CGRect, popover: CGRect))?
    /// Whether the pointer is only in the narrow bridge between button and popover (not inside either)
    var pointerInBridge: (() -> Bool)?
    /// Pointer coordinate source, defaults to NSEvent.mouseLocation; selftest can inject coordinates
    var pointerLocation: (() -> NSPoint)?
    private var buttonHover = false
    private var popoverHover = false
    private var suppressOpenUntilLeaveButton = false
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var monitors: [Any] = []
    private var pollTimer: Timer?
    private weak var state: AppState?

    func bind(_ state: AppState) { self.state = state }

    /// Starts on onAppear: global + local mouseMoved monitors plus a 60ms poll for a pointer already on the button at first show
    func startPointerTracking() {
        stopPointerTracking()
        let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            DispatchQueue.main.async { self?.syncPointer() }
        }
        let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            DispatchQueue.main.async { self?.syncPointer() }
            return event
        }
        monitors = [g, l].compactMap { $0 }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
            self?.syncPointer()
        }
        DispatchQueue.main.async { [weak self] in self?.syncPointer() }
    }

    func stopPointerTracking() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Geometry-driven core: resolves the pointer against the button/popover/bridge rects and syncs state
    func syncPointer() {
        guard let rects = rectProvider?() else { return }
        let p = pointerLocation?() ?? NSEvent.mouseLocation
        let inButton = rects.button.contains(p)
        let inPopover = rects.popover.contains(p)
        let bridge = rects.button.union(rects.popover).insetBy(dx: -6, dy: -6)
        let inBridge = !inButton && !inPopover && bridge.contains(p)

        if inButton {
            if suppressOpenUntilLeaveButton {
                buttonHover = true
                return
            }
            if !buttonHover { setButtonHover(true) }
        } else {
            suppressOpenUntilLeaveButton = false
            if buttonHover { setButtonHover(false) }
        }
        if inPopover {
            if !popoverHover { setPopoverHover(true) }
        } else if popoverHover {
            setPopoverHover(false)
        }
        if !inButton && !inPopover && !inBridge {
            openWork?.cancel()
            closeWork?.cancel()
            buttonHover = false
            popoverHover = false
            setIsOpen(false)
        } else if inBridge {
            closeWork?.cancel()
        }
    }

    func setButtonHover(_ on: Bool) {
        buttonHover = on
        openWork?.cancel()
        if on {
            closeWork?.cancel()
            guard !suppressOpenUntilLeaveButton else { return }
            let work = DispatchWorkItem { [weak self] in self?.evaluateOpen() }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + openDelay, execute: work)
        } else {
            scheduleGracefulClose()
        }
    }

    func setPopoverHover(_ on: Bool) {
        popoverHover = on
        if on {
            closeWork?.cancel()
        } else {
            scheduleImmediateClose()
        }
    }

    /// Click the reference entry: open or close immediately, without the anti-misclick delay
    func clickButton() {
        openWork?.cancel()
        closeWork?.cancel()
        if isOpen {
            // Pointer still on button after click-to-close: keep buttonHover=true and suppress auto-reopen until it leaves
            suppressOpenUntilLeaveButton = true
            buttonHover = true
            popoverHover = false
            setIsOpen(false)
        } else {
            suppressOpenUntilLeaveButton = false
            buttonHover = true
            setIsOpen(true)
        }
    }

    func forceClose() {
        openWork?.cancel()
        closeWork?.cancel()
        suppressOpenUntilLeaveButton = false
        buttonHover = false
        popoverHover = false
        setIsOpen(false)
    }

    /// Pure predicate used by the timer and selftest
    func evaluateOpen() {
        if buttonHover { setIsOpen(true) }
    }

    /// Pure predicate used by the timer and selftest: close only after leaving button, popover and narrow bridge
    func evaluateClose() {
        if !buttonHover && !popoverHover && !(pointerInBridge?() ?? false) {
            setIsOpen(false)
        }
    }

    private func scheduleGracefulClose() {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluateClose() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + closeDelay, execute: work)
    }

    private func scheduleImmediateClose() {
        closeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluateClose() }
        closeWork = work
        DispatchQueue.main.async(execute: work)
    }

    private func setIsOpen(_ value: Bool) {
        guard isOpen != value else { return }
        isOpen = value
        if let state {
            Task { @MainActor in state.isRefOpen = value }
        }
    }
}

// MARK: - Progressive floating panel (high-contrast warm card, edge avoidance, anti-misclick hover)

struct ProgressivePanelView: View {
    /// Voice button 34pt + 12pt spacing = text left edge; the Clear button aligns to this value
    static let voiceButtonWidth: CGFloat = 34
    static let inputRowSpacing: CGFloat = 12
    static let clearButtonLeading: CGFloat = voiceButtonWidth + inputRowSpacing
    /// Long-text scroll cap: adapts to real content height with no fixed blank space for short text
    static let originalPromptMaxHeight: CGFloat = 140
    static let optimizedPromptMaxHeight: CGFloat = 420
    static let placeholderText = "Enter a prompt, press Return to optimize"
    static func adaptiveHeight(_ natural: CGFloat, max maxHeight: CGFloat) -> CGFloat {
        min(max(natural, 1), maxHeight)
    }

    @ObservedObject var state: AppState
    @ObservedObject var layout: PanelLayout
    let openURL: OpenURLAction
    @StateObject private var refHover = RefHoverController()
    @StateObject private var escapeMonitor = EscapeMonitor()

    // Deep warm-brown card with near-white primary text for contrast on any wallpaper
    private let inkPrimary = Color(red: 1.000, green: 0.976, blue: 0.945)
    private let inkSecondary = Color(red: 0.925, green: 0.855, blue: 0.824)
    private let inkMuted = Color(red: 0.820, green: 0.725, blue: 0.700)
    private let accent = Color(red: 0.984, green: 0.835, blue: 0.545)
    private let accentInk = Color(red: 0.275, green: 0.161, blue: 0.169)

    private func halo<T: View>(_ view: T) -> some View { view }
    private func iconHalo<T: View>(_ view: T) -> some View { view }

    var body: some View {
        ZStack(alignment: layout.cardAbove ? .bottom : .top) {
            Color.clear.ignoresSafeArea()

            if state.isClosed {
                Button {
                    state.restore()
                } label: {
                    Text("Click to reopen   ·   ⌥Space")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color(red: 0.227, green: 0.294, blue: 0.341))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Capsule().fill(Color.white.opacity(0.86)))
                        .overlay(Capsule().stroke(Color(red: 0.204, green: 0.306, blue: 0.361).opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: layout.mascotGap) {
                    if layout.cardAbove {
                        if !state.isCollapsed {
                            glassCard.transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        mascotView
                    } else {
                        mascotView
                        if !state.isCollapsed {
                            glassCard.transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .frame(width: layout.panelWidth)
                .padding(.top, layout.cardAbove ? 0 : layout.topPad)
                .padding(.bottom, layout.cardAbove ? layout.bottomPad : 0)
                .animation(.easeInOut(duration: 0.28), value: state.isCollapsed)
            }
        }
        .frame(width: layout.panelWidth, height: layout.panelHeight,
               alignment: layout.cardAbove ? .bottom : .top)
        .onReceive(escapeMonitor.$count) { _ in
            if state.isRefOpen || state.isMenuOpen { resetRefHover() }
        }
        .onAppear {
            refHover.bind(state)
            refHover.rectProvider = { [weak layout, weak state] in
                guard let layout, let panel = layout.controller?.panel else { return (.zero, .zero) }
                let origin = panel.frame.origin
                let count = state?.result?.citations.count ?? 0
                let refWidth = max(96, 92 + CGFloat(max(0, String(count).count - 1)) * 8)
                let button = layout.geo.referenceButtonScreenRect(
                    origin: origin, cardAbove: layout.cardAbove, cardHeight: layout.cardHeight,
                    popoverBelow: layout.popoverBelow, popoverShiftY: layout.popoverShiftY,
                    height: layout.popoverHeight, buttonWidth: refWidth)
                let popover = layout.geo.popoverScreenRect(
                    origin: origin, cardAbove: layout.cardAbove, cardHeight: layout.cardHeight,
                    popoverBelow: layout.popoverBelow, popoverShiftY: layout.popoverShiftY,
                    height: layout.popoverHeight)
                return (button, popover)
            }
            refHover.pointerInBridge = { [weak refHover] in
                guard let rects = refHover?.rectProvider?() else { return false }
                let p = refHover?.pointerLocation?() ?? NSEvent.mouseLocation
                let bridge = rects.button.union(rects.popover).insetBy(dx: -6, dy: -6)
                return bridge.contains(p) && !rects.button.contains(p) && !rects.popover.contains(p)
            }
            refHover.startPointerTracking()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .potetoFocusInput, object: nil)
            }
        }
        .onDisappear { refHover.stopPointerTracking() }
        .onChange(of: state.result?.id) { _ in resetRefHover() }
    }

    // Potato IP: 60x48; drag and click-toggle fully separated; always visible and draggable with references open
    private var mascotView: some View {
        HStack(spacing: 0) {
            if layout.mascotAlign != .leading { Spacer(minLength: 0) }
            MosaicPotatoView(expression: state.expression)
                .overlay(
                    MascotClickArea(
                        isPinned: state.isAlwaysOnTop,
                        hideOnOutsideClick: state.hideOnOutsideClick,
                        onLeftClick: {
                            withAnimation(.easeInOut(duration: 0.25)) { state.isCollapsed.toggle() }
                            if !state.isCollapsed { layout.focusPanel() }
                        },
                        onDrag: { dx, dy in layout.requestDrag(dx: dx, dy: dy) },
                        onRightClick: { state.isMenuOpen = true },
                        onMenuAction: { action in
                            switch action {
                            case "pin": state.isAlwaysOnTop.toggle()
                            case "hideOnOutsideClick": state.hideOnOutsideClick.toggle()
                            case "reset": state.resetAll(); resetRefHover()
                            case "settings": state.showSettings = true
                            case "quit": NSApp.terminate(nil)
                            default: break
                            }
                        },
                        onMenuClose: { state.isMenuOpen = false }
                    )
                        .frame(width: layout.mascotSize.width, height: layout.mascotSize.height)
                )
            if layout.mascotAlign != .trailing { Spacer(minLength: 0) }
        }
        .padding(.horizontal, layout.cardLeft + 12)
        .frame(width: layout.panelWidth)
    }

    // MARK: Solid warm-brown card (opaque, no dark translucent backing or heavy shadow)

    private var glassCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let result = state.result {
                // Result state: "Ask another..." at the top; original prompt is shown in its own field
                Button { state.backToInput() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(inkSecondary)
                        Text("Ask another…")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(inkSecondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Return to input to edit or write a new prompt")

                Rectangle().fill(Color.white.opacity(0.16))
                    .frame(height: 1).padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Original Prompt")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(inkMuted)
                    AdaptivePromptScrollView(maxHeight: Self.originalPromptMaxHeight) {
                        Text(result.input)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .foregroundColor(inkSecondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)

                Rectangle().fill(Color.white.opacity(0.14))
                    .frame(height: 1).padding(.bottom, 12)

                Text("Optimized Prompt")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(inkMuted)
                    .padding(.bottom, 6)

                AdaptivePromptScrollView(maxHeight: Self.optimizedPromptMaxHeight) {
                    OptimizedPromptView(text: result.output,
                                        inkPrimary: inkPrimary,
                                        inkSecondary: inkSecondary)
                }

                if let warning = result.warning {
                    halo(Text(warning).font(.system(size: 12))
                        .foregroundColor(Color(red: 1.0, green: 0.72, blue: 0.68)))
                        .padding(.top, 8)
                }
                if !state.notice.isEmpty {
                    halo(Text(state.notice).font(.system(size: 12)).foregroundColor(accent))
                        .padding(.top, 6)
                }

                HStack(spacing: 12) {
                    referenceZone(citations: result.citations)
                    Spacer()
                    if state.isBusy {
                        ProgressView().controlSize(.small).tint(accent)
                    }
                    Button {
                        state.copyResult()
                    } label: {
                        iconHalo(
                            HStack(spacing: 6) {
                                Image(systemName: state.copyDone ? "checkmark" : "doc.on.doc")
                                Text(state.copyDone ? "Copied" : "Copy")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(state.copyDone ? accent : inkPrimary)
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10)
                                .stroke(state.copyDone ? accent.opacity(0.7) : inkSecondary.opacity(0.55), lineWidth: 1))
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 20)
            } else {
                HStack(alignment: .top, spacing: Self.inputRowSpacing) {
                    Button { state.toggleVoice() } label: {
                        iconHalo(
                            Image(systemName: state.voice.isRecording ? "mic.fill" : "waveform")
                                .font(.system(size: 16, weight: .medium))
                                .frame(width: Self.voiceButtonWidth, height: Self.voiceButtonWidth)
                                .foregroundColor(state.voice.isRecording
                                    ? Color(red: 1.0, green: 0.62, blue: 0.58) : inkPrimary)
                                .contentShape(Rectangle())
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 5)
                    .help(state.voice.isRecording ? "Stop voice input (keeps what is already typed)" : "Voice input (adds to the same input box)")
                    .accessibilityLabel(state.voice.isRecording ? "Stop voice input" : "Voice input")

                    MultilineInputView(
                        text: $state.input,
                        onSubmit: { state.translate() },
                        inkColor: NSColor(red: 1.000, green: 0.980, blue: 0.950, alpha: 1),
                        placeholder: Self.placeholderText,
                        selectAllToken: state.selectAllToken
                    )
                    .onChange(of: state.input) { _ in state.noteTyping() }
                    .frame(maxWidth: .infinity)

                    Button { state.translate() } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34)
                            .foregroundColor(accentInk)
                            .background(Circle().fill(state.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                      ? accent.opacity(0.45) : accent)
                                .overlay(Circle().stroke(inkSecondary.opacity(0.45), lineWidth: 1)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 5)
                    .disabled(state.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Enhance and rewrite (Return)")
                    .accessibilityLabel("Send")
                }
                .frame(minHeight: 44)

                if !state.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack {
                        Button { state.clearInput() } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "xmark.circle")
                                    .font(.system(size: 11))
                                Text("Clear")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundColor(inkMuted)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Clear the input box")
                        .accessibilityLabel("Clear")
                        Spacer()
                    }
                    .padding(.top, 2)
                    .padding(.leading, Self.clearButtonLeading)
                }

                if !state.warnMessage.isEmpty {
                    halo(Text(state.warnMessage)
                        .font(.system(size: 12.5))
                        .foregroundColor(accent)
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center))
                        .padding(.top, 8)
                }
                if !state.notice.isEmpty {
                    halo(Text(state.notice)
                        .font(.system(size: 12.5))
                        .foregroundColor(accent)
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center))
                        .padding(.top, 8)
                }
                if state.showOnboarding {
                    halo(Text("Press ⌥Space to open · every entry links to a first-hand source · right-click the potato for Settings")
                        .font(.system(size: 11.5))
                        .foregroundColor(inkMuted)
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center))
                        .padding(.top, 8)
                }
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(width: layout.cardWidth)
        // Visible deep warm-brown card: no ultraThinMaterial, desktop subtly shows through;
        // near-white primary text with a very light dark shadow keeps contrast on any wallpaper
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Color(red: 0.270, green: 0.162, blue: 0.176),
                                              Color(red: 0.216, green: 0.132, blue: 0.157)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.70))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color(red: 1.0, green: 0.906, blue: 0.839).opacity(0.34), lineWidth: 1)
        )
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateCardHeight(geo.size.height) }
                    .onChange(of: geo.size.height) { updateCardHeight($0) }
            }
        )
    }

    private func updateCardHeight(_ h: CGFloat) {
        guard abs(layout.cardHeight - h) > 1 else { return }
        DispatchQueue.main.async {
            layout.cardHeight = h
            layout.requestResync()
        }
    }

    // MARK: Reference entry + geometry-driven hover (130ms open delay, instant dismiss, no top border or triangle)

    private func referenceZone(citations: [Citation]) -> some View {
        let offsetY = layout.popoverShiftY - layout.popoverHeight
        let refWidth: CGFloat = max(96, 92 + CGFloat(max(0, String(citations.count).count - 1)) * 8)
        let label = AnyView(
            iconHalo(
                HStack(spacing: 5) {
                    Text("Refs · \(citations.count)")
                        .font(.system(size: 12.5, weight: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(state.isRefOpen ? 180 : 0))
                }
                .foregroundColor(state.isRefOpen ? inkPrimary : inkSecondary)
                .padding(.horizontal, 9).padding(.vertical, 6)
            )
            .frame(width: refWidth, height: 28)
        )
        return RefHoverArea(
            onEnter: { refHover.setButtonHover(true) },
            onExit: {
                // Never close while the pointer is entering the popover or the narrow bridge
                if refHover.pointerInBridge?() ?? false { return }
                refHover.setButtonHover(false)
            },
            onClick: { refHover.clickButton() },
            content: label
        )
        .frame(width: refWidth, height: 28)
        .accessibilityLabel("References, \(citations.count) methodology entries")
        // Overlay origin is the reference button's top-left: 340pt wide, 8pt margin on each side of the card (x=-8),
        // no top border or triangle; y=offsetY sits flush above the button with a 20pt top inset
        .overlay(alignment: .topLeading) {
            if !citations.isEmpty {
                RefHoverArea(
                    onEnter: { refHover.setPopoverHover(true) },
                    onExit: { refHover.setPopoverHover(false) },
                    onClick: nil,
                    content: AnyView(
                        ReferencePopover(citations: citations, openURL: openURL,
                                         inkPrimary: inkPrimary, inkSecondary: inkSecondary, accent: accent,
                                         height: layout.popoverHeight,
                                         onNaturalHeight: { h in
                                             DispatchQueue.main.async {
                                                 guard abs(layout.popoverContentHeight - h) > 1 else { return }
                                                 layout.popoverContentHeight = h
                                                 layout.requestResync()
                                             }
                                         })
                    )
                )
                .frame(width: 340, height: layout.popoverHeight)
                .offset(x: -8, y: offsetY)
                .opacity(state.isRefOpen ? 1 : 0)
                .allowsHitTesting(state.isRefOpen)
            }
        }
    }

    private func resetRefHover() {
        refHover.forceClose()
        state.isMenuOpen = false
    }
}

// MARK: - Optimized prompt typography

private struct OptimizedPromptView: View {
    let text: String
    let inkPrimary: Color
    let inkSecondary: Color

    var body: some View {
        Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
            .font(.system(size: 15.5, weight: .regular))
            .lineSpacing(5)
            .foregroundColor(inkPrimary)
            .shadow(color: Color.black.opacity(0.32), radius: 1, x: 0, y: 0.5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Content-height adaptive scroll (measures real text height, no blank space for short text)

private struct PromptNaturalHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct AdaptivePromptScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content
    @State private var naturalHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .background(
                    GeometryReader { g in
                        Color.clear.preference(key: PromptNaturalHeightKey.self, value: g.size.height)
                    }
                )
        }
        .frame(height: ProgressivePanelView.adaptiveHeight(naturalHeight, max: maxHeight))
        .onPreferenceChange(PromptNaturalHeightKey.self) { naturalHeight = $0 }
    }
}

// MARK: - Reference popover content (opaque card, no desktop bleed-through or ghosting)

private struct PopoverNaturalHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ReferencePopover: View {
    let citations: [Citation]
    let openURL: OpenURLAction
    let inkPrimary: Color
    let inkSecondary: Color
    let accent: Color
    let height: CGFloat
    let onNaturalHeight: (CGFloat) -> Void

    var body: some View {
        // Content and opaque background share one layout frame: no outer stroke, no triangle, 20pt top inset
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(citations.enumerated()), id: \.element.id) { idx, c in
                        // Dividers appear only between entries, never before the first or across its link line
                        if idx > 0 {
                            Rectangle().fill(Color.white.opacity(0.14))
                                .frame(height: 1)
                                .padding(.horizontal, 22)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(c.title)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(inkPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let url = URL(string: c.sourceUrl) {
                                Button {
                                    openURL(url)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(c.displayBadge.isEmpty ? c.title : c.displayBadge)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Image(systemName: "arrow.up.right.square")
                                            .font(.system(size: 11))
                                    }
                                    .foregroundColor(accent)
                                }
                                .buttonStyle(.plain)
                            }
                            Text("“\(c.englishQuote)”")
                                .font(.system(size: 13.5).italic())
                                .foregroundColor(Color(red: 0.957, green: 0.910, blue: 0.882))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(c.editorNote)
                                .font(.system(size: 13))
                                .lineSpacing(3)
                                .foregroundColor(inkSecondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(EdgeInsets(top: 20, leading: 22, bottom: 20, trailing: 22))
                .background(
                    GeometryReader { g in
                        Color.clear.preference(key: PopoverNaturalHeightKey.self, value: g.size.height)
                    }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 340, height: height)
        .onPreferenceChange(PopoverNaturalHeightKey.self) { h in
            if h > 0 { onNaturalHeight(h) }
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Color(red: 0.270, green: 0.162, blue: 0.176),
                                              Color(red: 0.216, green: 0.132, blue: 0.157)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(1.0))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
