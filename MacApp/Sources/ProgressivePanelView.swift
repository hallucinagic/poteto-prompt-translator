import SwiftUI
import AppKit

// Native mouse hit area for the potato IP:
// Left click toggles the input card; dragging only moves the window and never opens/closes the card;
// right click opens a native context menu.
final class MascotClickView: NSView, NSMenuDelegate {
    var onLeftClick: (() -> Void)?
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onRightClick: (() -> Void)?
    var onMenuAction: ((String) -> Void)?
    var onMenuClose: (() -> Void)?
    private var popupMenu: NSMenu?
    var menuItemTitles: (collapsed: String, close: String, pin: String) = ("Collapse Input", "Close", "Always on Top")
    var isPinned = false

    // Handle dragging in this view so window background dragging never conflicts with click detection.
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Injectable pointer reader: real mouse position in production, deterministic coordinates in selftest.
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

    func makeContextMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        let t = menuItemTitles
        let pin = NSMenuItem(title: t.pin, action: #selector(menuAction(_:)), keyEquivalent: "")
        pin.identifier = NSUserInterfaceItemIdentifier("pin")
        pin.state = isPinned ? .on : .off
        pin.target = self
        m.addItem(pin)
        let toggle = NSMenuItem(title: t.collapsed, action: #selector(menuAction(_:)), keyEquivalent: "")
        toggle.identifier = NSUserInterfaceItemIdentifier("toggle")
        toggle.target = self
        m.addItem(toggle)
        m.addItem(NSMenuItem.separator())
        for (title, id) in [(t.close, "close"), ("Reset Layout", "reset"), ("Settings", "settings")] {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(id)
            item.target = self
            m.addItem(item)
        }
        return m
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        onMenuAction?(sender.identifier?.rawValue ?? "")
    }

    func menuDidClose(_ menu: NSMenu) {
        onMenuClose?()
        self.popupMenu = nil
    }
}

private struct MascotClickArea: NSViewRepresentable {
    let menuItemTitles: (String, String, String)
    let isPinned: Bool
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
        v.menuItemTitles = menuItemTitles
        v.isPinned = isPinned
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

/// Reliable mouse tracking on a non-activating NSPanel using AppKit NSTrackingArea,
/// since SwiftUI .onHover may not fire while the panel is inactive.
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

/// Reference popover hover state machine:
/// - Hovering the reference button requires openDelay before expanding (anti-misclick); clicking opens immediately.
/// - Leaving the button gets a short closeDelay grace period so the button-to-popover handoff never closes it early.
/// - Pointer inside the popover or the 4pt bridge keeps it open; leaving closes it within ~0.2s.
final class RefHoverController: ObservableObject {
    @Published private(set) var isOpen = false
    var openDelay: TimeInterval = 0.28
    var closeDelay: TimeInterval = 0.20
    /// Whether the pointer is inside the popover screen rect or the 4pt bridge between button and popover.
    var pointerInBridge: (() -> Bool)?
    private var buttonHover = false
    private var popoverHover = false
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private weak var state: AppState?

    func bind(_ state: AppState) { self.state = state }

    func setButtonHover(_ on: Bool) {
        buttonHover = on
        openWork?.cancel()
        if on {
            closeWork?.cancel()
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

    /// Clicking the reference entry toggles immediately without the anti-misclick delay.
    func clickButton() {
        openWork?.cancel()
        closeWork?.cancel()
        if isOpen {
            buttonHover = false
            popoverHover = false
            setIsOpen(false)
        } else {
            buttonHover = true
            setIsOpen(true)
        }
    }

    func forceClose() {
        openWork?.cancel()
        closeWork?.cancel()
        buttonHover = false
        popoverHover = false
        setIsOpen(false)
    }

    /// Pure predicate for timers and selftest.
    func evaluateOpen() {
        if buttonHover { setIsOpen(true) }
    }

    /// Pure predicate for timers and selftest: close only when outside both button and popover and bridge.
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

// MARK: - Progressive floating panel (warm translucent high-contrast card, edge avoidance, hover protection)

struct ProgressivePanelView: View {
    @ObservedObject var state: AppState
    @ObservedObject var layout: PanelLayout
    let openURL: OpenURLAction
    @StateObject private var refHover = RefHoverController()
    @StateObject private var escapeMonitor = EscapeMonitor()

    // Deep warm-brown translucent card with near-white primary text for contrast on any wallpaper.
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
            refHover.pointerInBridge = { [weak layout] in
                guard let layout, let panel = layout.controller?.panel else { return false }
                let pop = layout.geo.popoverScreenRect(
                    origin: panel.frame.origin, cardAbove: layout.cardAbove,
                    cardHeight: layout.cardHeight, popoverBelow: layout.popoverBelow,
                    popoverShiftY: layout.popoverShiftY, height: layout.popoverHeight)
                return pop.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .potetoFocusInput, object: nil)
            }
        }
        .onChange(of: state.result?.id) { _ in resetRefHover() }
    }

    // Potato IP: 60x48; click and drag are fully separated; stays visible and draggable with the popover open.
    private var mascotView: some View {
        HStack(spacing: 0) {
            if layout.mascotAlign != .leading { Spacer(minLength: 0) }
            MosaicPotatoView(expression: state.expression)
                .overlay(
                    MascotClickArea(
                        menuItemTitles: (state.isCollapsed ? "Expand Input" : "Collapse Input", "Close",
                                         state.isAlwaysOnTop ? "Turn Off Always on Top" : "Always on Top"),
                        isPinned: state.isAlwaysOnTop,
                        onLeftClick: {
                            withAnimation(.easeInOut(duration: 0.25)) { state.isCollapsed.toggle() }
                            if !state.isCollapsed { layout.focusPanel() }
                        },
                        onDrag: { dx, dy in layout.requestDrag(dx: dx, dy: dy) },
                        onRightClick: { state.isMenuOpen = true },
                        onMenuAction: { action in
                            switch action {
                            case "pin": state.isAlwaysOnTop.toggle()
                            case "toggle":
                                withAnimation(.easeInOut(duration: 0.25)) { state.isCollapsed.toggle() }
                                if !state.isCollapsed { layout.focusPanel() }
                            case "close": state.isClosed = true
                            case "reset": state.resetAll(); resetRefHover()
                            case "settings": state.showSettings = true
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

    // MARK: Solid warm-brown card (opaque backdrop, no dark translucent sheet or heavy shadow)

    private var glassCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let result = state.result {
                // Result state: top entry returns to input; the original prompt is shown below.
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
                .help("Return to input to write another prompt")

                Rectangle().fill(Color.white.opacity(0.16))
                    .frame(height: 1).padding(.vertical, 12)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Original Prompt")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(inkMuted)
                    if result.input.count > 220 {
                        ScrollView {
                            Text(result.input)
                                .font(.system(size: 14))
                                .lineSpacing(3)
                                .foregroundColor(inkSecondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxHeight: 140)
                    } else {
                        Text(result.input)
                            .font(.system(size: 14))
                            .lineSpacing(3)
                            .foregroundColor(inkSecondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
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

                if result.output.count > 240 {
                    ScrollView {
                        OptimizedPromptView(text: result.output,
                                            inkPrimary: inkPrimary,
                                            inkSecondary: inkSecondary)
                    }
                    .frame(maxHeight: 420)
                } else {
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
                HStack(alignment: .top, spacing: 12) {
                    Button { state.toggleVoice() } label: {
                        iconHalo(
                            Image(systemName: state.voice.isRecording ? "mic.fill" : "waveform")
                                .font(.system(size: 16, weight: .medium))
                                .frame(width: 34, height: 34)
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
                        placeholder: "Write in plain English, then press Return to optimize"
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
                    .help("Send (Return)")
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
        // Visible warm-brown translucent card: desktop content shows through subtly;
        // near-white primary text with a light shadow keeps contrast on any wallpaper.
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

    // MARK: Reference trigger + anti-misclick hover

    private func referenceZone(citations: [Citation]) -> some View {
        let below = layout.popoverBelow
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
                .background(RoundedRectangle(cornerRadius: 8)
                    .stroke(state.isRefOpen ? inkSecondary.opacity(0.6) : Color.clear, lineWidth: 1))
            )
            .frame(width: refWidth, height: 28)
        )
        return RefHoverArea(
            onEnter: { refHover.setButtonHover(true) },
            onExit: {
                // Never close while the pointer is entering the popover or the 4pt bridge.
                if refHover.pointerInBridge?() ?? false { return }
                refHover.setButtonHover(false)
            },
            onClick: { refHover.clickButton() },
            content: label
        )
        .frame(width: refWidth, height: 28)
        .accessibilityLabel("References, \(citations.count) methodology entries")
        // Overlay is anchored at the reference button's top-left: width 340, 8pt margin on each side
        // relative to the 356 card (x = -8), triangle pointing at the button center; default y hugs the button top.
        .overlay(alignment: .topLeading) {
            if !citations.isEmpty {
                RefHoverArea(
                    onEnter: { refHover.setPopoverHover(true) },
                    onExit: { refHover.setPopoverHover(false) },
                    onClick: nil,
                    content: AnyView(
                        ReferencePopover(citations: citations, openURL: openURL,
                                         inkPrimary: inkPrimary, inkSecondary: inkSecondary, accent: accent,
                                         triangleBelow: !below, height: layout.popoverHeight,
                                         triangleOffsetX: 1 + refWidth / 2,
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

// MARK: - Reference popover content (opaque card to avoid desktop bleed-through)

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
    let triangleBelow: Bool
    let height: CGFloat
    let triangleOffsetX: CGFloat
    let onNaturalHeight: (CGFloat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(citations) { c in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(c.title)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(inkPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let url = URL(string: c.sourceUrl) {
                                Button {
                                    openURL(url)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("\(c.displayBadge) ↗")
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
                        if c.id != citations.last?.id {
                            Rectangle().fill(Color.white.opacity(0.18))
                                .frame(height: 1).padding(.top, 4)
                        }
                    }
                }
                .padding(EdgeInsets(top: 20, leading: 22, bottom: 20, trailing: 22))
                .background(
                    GeometryReader { g in
                        Color.clear.preference(key: PopoverNaturalHeightKey.self, value: g.size.height)
                    }
                )
            }
            .frame(width: 340, height: height)
        }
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
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color(red: 1.0, green: 0.906, blue: 0.839).opacity(0.34), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: triangleBelow ? .bottomLeading : .topLeading) {
            Path { p in
                if triangleBelow {
                    p.move(to: CGPoint(x: 0, y: 6))
                    p.addLine(to: CGPoint(x: 14, y: 6))
                    p.addLine(to: CGPoint(x: 7, y: 0))
                } else {
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: 14, y: 0))
                    p.addLine(to: CGPoint(x: 7, y: 6))
                }
                p.closeSubpath()
            }
            .fill(Color(red: 0.270, green: 0.162, blue: 0.176).opacity(1.0))
            .frame(width: 14, height: 6)
            .offset(x: triangleOffsetX, y: 0)
        }
    }
}
