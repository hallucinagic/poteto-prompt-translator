import SwiftUI
import AppKit

/// Native text view with a self-drawn placeholder: hides the placeholder while an IME has
/// marked text so pre-edit characters never overlap the placeholder.
final class PotetoTextView: NSTextView {
    var placeholder: String = ""
    var placeholderColor: NSColor = NSColor(red: 0.835, green: 0.755, blue: 0.724, alpha: 1)
    var placeholderFont: NSFont = .systemFont(ofSize: 15, weight: .regular)

    /// Explicitly handle ⌘C / ⌘X / ⌘V / ⌘A so shortcuts stay reliable inside the floating panel.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            switch ch {
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "v": paste(nil); return true
            case "a": selectAll(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, markedRange().length == 0, !placeholder.isEmpty else { return }
        let inset = textContainerInset
        let attrs: [NSAttributedString.Key: Any] = [
            .font: placeholderFont,
            .foregroundColor: placeholderColor
        ]
        let y = inset.height + 2
        (placeholder as NSString).draw(at: NSPoint(x: inset.width, y: y), withAttributes: attrs)
    }
}

/// Shared native multiline input: keyboard and voice transcription write into the same NSTextView,
/// left-aligned, top-anchored, auto-growing (scrollable when very long). Enter submits, Shift+Enter adds a line.
struct MultilineInputView: NSViewRepresentable {
    @Binding var text: String
    let onSubmit: () -> Void
    let inkColor: NSColor
    var placeholder: String = ""
    /// Monotonic token from AppState: reliably selects all even on rapid repeated clicks or view rebuilds.
    var selectAllToken: Int = 0

    private static let minHeight: CGFloat = 40
    private static let maxHeight: CGFloat = 220

    /// Caret position after continuous voice updates (voice only; manual keyboard editing keeps its caret).
    static func caretAtEndRange(for text: String) -> NSRange {
        NSRange(location: text.utf16.count, length: 0)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(frame: .zero)
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScroller?.controlSize = .small
        scroll.verticalScrollElasticity = .none
        scroll.autoresizingMask = [.width]

        let tv = PotetoTextView(frame: .zero)
        tv.autoresizingMask = [.width]
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.textColor = inkColor
        tv.font = .systemFont(ofSize: 16, weight: .semibold)
        tv.alignment = .left
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 2, height: 8)
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.focusRingType = .none
        tv.delegate = context.coordinator
        scroll.documentView = tv

        context.coordinator.scrollView = scroll
        context.coordinator.textView = tv
        context.coordinator.onSubmit = onSubmit
        context.coordinator.inkColor = inkColor
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: .potetoFocusInput, object: nil, queue: .main
        ) { [weak tv] _ in
            guard let tv, let win = tv.window else { return }
            win.makeFirstResponder(tv)
        }
        context.coordinator.selectAllObserver = NotificationCenter.default.addObserver(
            forName: .potetoSelectAllInput, object: nil, queue: .main
        ) { [weak coord = context.coordinator] _ in
            coord?.performSelectAll()
        }
        context.coordinator.voiceCaretObserver = NotificationCenter.default.addObserver(
            forName: .potetoVoiceCaretToEnd, object: nil, queue: .main
        ) { [weak tv, weak coord = context.coordinator] _ in
            // Wait until SwiftUI writes the latest text back before moving the caret to the end.
            DispatchQueue.main.async {
                guard let tv, let coord else { return }
                tv.selectedRange = MultilineInputView.caretAtEndRange(for: tv.string)
                coord.scrollToBottom()
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coord = context.coordinator
        coord.onSubmit = onSubmit
        coord.inkColor = inkColor
        coord.textView?.textColor = inkColor
        coord.textView?.placeholder = placeholder
        coord.textView?.placeholderColor = NSColor(red: 0.835, green: 0.755, blue: 0.724, alpha: 1)

        if let tv = coord.textView, tv.string != text {
            coord.isUpdating = true
            let len = (text as NSString).length
            let old = tv.selectedRange()
            tv.string = text
            let loc = min(old.location, len)
            tv.selectedRange = NSRange(location: loc, length: min(old.length, len - loc))
            coord.isUpdating = false
            // Scroll to the end after external appends (voice recognition) so the latest text stays visible.
            coord.scrollToBottom()
        }
        coord.updateHeight()
        // Recheck height after layout settles for one-shot long text injection.
        DispatchQueue.main.async { [weak coord] in coord?.updateHeight() }
        if selectAllToken != coord.lastSelectAllToken {
            coord.lastSelectAllToken = selectAllToken
            coord.performSelectAll()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var textBinding: Binding<String>
        weak var textView: PotetoTextView?
        weak var scrollView: NSScrollView?
        var onSubmit: (() -> Void)?
        var inkColor: NSColor = .white
        var observer: NSObjectProtocol?
        var selectAllObserver: NSObjectProtocol?
        var voiceCaretObserver: NSObjectProtocol?
        var lastSelectAllToken = 0
        var isUpdating = false
        private var heightConstraint: NSLayoutConstraint?

        init(_ parent: MultilineInputView) { textBinding = parent.$text }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let selectAllObserver { NotificationCenter.default.removeObserver(selectAllObserver) }
            if let voiceCaretObserver { NotificationCenter.default.removeObserver(voiceCaretObserver) }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let tv = notification.object as? NSTextView else { return }
            if textBinding.wrappedValue != tv.string {
                textBinding.wrappedValue = tv.string
            }
            updateHeight()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    return false // Shift+Enter inserts a manual line break
                }
                onSubmit?()
                return true
            }
            return false
        }

        func updateHeight() {
            guard let tv = textView, let container = tv.textContainer, let scroll = scrollView else { return }
            tv.layoutManager?.ensureLayout(for: container)
            let used = tv.layoutManager?.usedRect(for: container).height ?? 0
            let content = ceil(used) + 16
            let h = min(Self.maxHeight, max(Self.minHeight, content))
            if heightConstraint == nil {
                let c = scroll.heightAnchor.constraint(equalToConstant: h)
                c.isActive = true
                heightConstraint = c
            } else if abs((heightConstraint?.constant ?? 0) - h) > 0.5 {
                heightConstraint?.constant = h
            }
            let width = max(1, scroll.contentView.bounds.width)
            if abs(tv.frame.height - content) > 0.5 || abs(tv.frame.width - width) > 0.5 {
                tv.frame = NSRect(x: 0, y: 0, width: width, height: max(h, content))
            }
            scroll.needsLayout = true
        }

        func performSelectAll() {
            guard let tv = textView else { return }
            if let win = tv.window { win.makeFirstResponder(tv) }
            tv.selectAll(nil)
            // Second pass after view rebuild / text write-back so rapid clicks stay reliable.
            DispatchQueue.main.async { [weak tv] in
                guard let tv, let win = tv.window else { return }
                win.makeFirstResponder(tv)
                tv.selectAll(nil)
            }
        }

        func scrollToBottom() {
            guard let scroll = scrollView, let tv = textView else { return }
            DispatchQueue.main.async {
                let y = max(0, tv.bounds.height - scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        private static let minHeight: CGFloat = 40
        private static let maxHeight: CGFloat = 220
    }
}
