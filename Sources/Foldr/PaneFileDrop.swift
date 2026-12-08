import AppKit
import FoldrCore

/// Private, session-scoped tokens: a drop can only resolve files supplied by
/// another pane in this window. The system clipboard is never touched.
struct PaneFileDrag {
    static let pasteboardType = NSPasteboard.PasteboardType("app.foldr.pane-file")
    let source: BrowserPaneController
    let directory: URL
    let entries: [FileEntry]
}

final class PaneDropSurface: Surface {
    weak var pane: BrowserPaneController?
    private let highlight = PaneDropHighlight()
    private var sequence: Int?
    private var drag: PaneFileDrag?
    var isDropHighlighted: Bool { !highlight.isHidden }

    override init(role: ThemeRole = .panel) {
        super.init(role: role)
        registerForDraggedTypes([PaneFileDrag.pasteboardType])
        highlight.isHidden = true
        highlight.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    private func payload(_ sender: NSDraggingInfo) -> PaneFileDrag? {
        if sequence != sender.draggingSequenceNumber {
            sequence = sender.draggingSequenceNumber
            drag = pane?.workspace?.allPanes.first(where: {
                let source = sender.draggingSource as? NSView
                return source === $0.table || source === $0.grid.collection
            })?.resolveFileDrag(sender.draggingPasteboard)
        }
        return drag
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSourceOperationMask.contains(.move), let drag = payload(sender), let pane, pane.canReceiveFileDrag(drag) else {
            highlight.isHidden = true; return []
        }
        let folder = pane.currentDirectory.path == "/" ? "/" : pane.currentDirectory.lastPathComponent
        let message = "Move \(drag.entries.count == 1 ? "1 item" : "\(drag.entries.count) items") to \(folder)"
        if highlight.message != message || highlight.isHidden { highlight.message = message; highlight.needsDisplay = true }
        if highlight.superview == nil { addSubview(highlight, positioned: .above, relativeTo: nil) }
        highlight.frame = bounds; highlight.isHidden = false
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrag() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggingUpdated(sender) == .move }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrag() }
        guard sender.draggingSourceOperationMask.contains(.move), let drag = payload(sender) else { return false }
        return pane?.receiveFileDrag(drag) ?? false
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { clearDrag() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearDrag() }
    func clearDrag() { highlight.isHidden = true; drag = nil; sequence = nil }
}

private final class PaneDropHighlight: NSView {
    var message = ""
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        Retro.color(.accent).setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 3, dy: 3)); border.lineWidth = 3; border.stroke()
        let banner = NSRect(x: 5, y: bounds.height - 36, width: max(0, bounds.width - 10), height: 31)
        Retro.color(.selection).setFill(); banner.fill()
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingMiddle
        (message as NSString).draw(in: banner.insetBy(dx: 10, dy: 8), withAttributes: [.font: Retro.font(11, bold: true), .foregroundColor: Retro.color(.selectionText), .paragraphStyle: paragraph])
    }
}
