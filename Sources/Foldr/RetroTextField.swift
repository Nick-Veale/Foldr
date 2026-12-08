import AppKit

/// Uses the same padded, vertically centered rectangle for drawing and editing.
final class CenteredTextCell: NSTextFieldCell {
    private func textRect(_ bounds: NSRect) -> NSRect {
        let inset = bounds.insetBy(dx: 8, dy: 0)
        let height = min(bounds.height, ceil((font?.ascender ?? 10) - (font?.descender ?? -3) + (font?.leading ?? 0)) + 2)
        return NSRect(x: inset.minX, y: floor(bounds.midY - height / 2), width: max(0, inset.width), height: height)
    }
    override func drawingRect(forBounds rect: NSRect) -> NSRect { textRect(rect) }
    override func select(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: textRect(rect), in: controlView, editor: editor, delegate: delegate, start: selStart, length: selLength)
    }
    override func edit(withFrame rect: NSRect, in controlView: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: textRect(rect), in: controlView, editor: editor, delegate: delegate, event: event)
    }
}

final class RetroTextField: NSTextField, Themeable {
    override init(frame: NSRect) {
        super.init(frame: frame)
        cell = CenteredTextCell(textCell: "")
        isEditable = true; isSelectable = true; isBezeled = false; drawsBackground = true
        font = Retro.font(12); focusRingType = .none
        cell?.usesSingleLineMode = true; cell?.wraps = false; cell?.isScrollable = true
        wantsLayer = true; layer?.borderWidth = 1
        applyTheme()
    }
    convenience init(value: String = "") { self.init(frame: .zero); stringValue = value }
    required init?(coder: NSCoder) { fatalError() }
    func applyTheme() {
        textColor = Retro.ink; backgroundColor = Retro.paper; layer?.borderColor = Retro.line.cgColor
        if let placeholderString { placeholderAttributedString = NSAttributedString(string: placeholderString, attributes: [.foregroundColor: Retro.muted, .font: font ?? Retro.font()]) }
        if let editor = currentEditor() as? NSTextView { editor.textColor = Retro.ink; editor.insertionPointColor = Retro.ink; editor.backgroundColor = Retro.paper }
    }
}
