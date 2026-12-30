import AppKit
import SwiftUI

/// Native selectable text view for the result area. It explicitly handles Cmd+C/Cmd+A
/// so selection copying works in an accessory app without a standard Edit menu,
/// where SwiftUI `.textSelection(.enabled)` relies on a private SelectionTextField.
final class SelectablePromptTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            switch ch {
            case "c":
                copySelectedPlainText()
                return true
            case "a":
                selectAll(nil)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Copy only the plain-text selection so rich formatting never leaks into the pasteboard.
    func copySelectedPlainText() -> String? {
        let sel = selectedRange()
        guard sel.length > 0, sel.location + sel.length <= (string as NSString).length else { return nil }
        let text = (string as NSString).substring(with: sel)
        guard !text.isEmpty else { return nil }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return text
    }
}

/// Self-sizing scroll container without scrollers; the outer SwiftUI ScrollView handles scrolling.
final class SelectablePromptScrollView: NSScrollView {
    var naturalHeight: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(1, ceil(naturalHeight)))
    }
}

struct SelectablePromptView: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let fontWeight: NSFont.Weight
    let lineSpacing: CGFloat
    let inkColor: NSColor
    var shadow: NSShadow? = nil

    func makeNSView(context: Context) -> SelectablePromptScrollView {
        let scroll = SelectablePromptScrollView(frame: .zero)
        scroll.drawsBackground = false
        scroll.backgroundColor = .clear
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none

        let tv = SelectablePromptTextView(frame: .zero)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.alignment = .left
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.focusRingType = .none
        tv.textContainerInset = .zero
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: SelectablePromptScrollView, context: Context) {
        guard let tv = scroll.documentView as? SelectablePromptTextView else { return }
        let font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.alignment = .left
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: inkColor,
            .paragraphStyle: paragraph
        ]
        if let shadow { attrs[.shadow] = shadow }
        let attributed = NSAttributedString(string: text, attributes: attrs)
        if tv.attributedString() != attributed {
            tv.textStorage?.setAttributedString(attributed)
        }
        let width = max(1, scroll.contentView.bounds.width)
        if abs(tv.frame.width - width) > 0.5 {
            tv.frame = NSRect(x: 0, y: 0, width: width, height: max(1, tv.frame.height))
        }
        tv.layoutManager?.ensureLayout(for: tv.textContainer!)
        let height = ceil(tv.layoutManager?.usedRect(for: tv.textContainer!).height ?? 0) + 4
        scroll.naturalHeight = height
        scroll.invalidateIntrinsicContentSize()
    }
}
