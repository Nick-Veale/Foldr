import AppKit
import FoldrCore

/// Private, session-scoped tokens authorize moves inside this window. Each drag
/// item also publishes a standard file URL for other apps, with copy semantics.
/// The system clipboard is never touched.
struct PaneFileDrag {
    static let pasteboardType = NSPasteboard.PasteboardType("app.foldr.pane-file")
    let source: BrowserPaneController
    let directory: URL
    let entries: [FileEntry]
}

struct PaneFileDropTarget {
    let directory: URL
    /// Folder row/tile rectangle in the drop surface, clipped to the viewport.
    let outline: NSRect?
}

final class PaneDropSurface: Surface {
    weak var pane: BrowserPaneController?
    private let highlight = PaneDropHighlight()
    private var sequence: Int?
    private var drag: PaneFileDrag?
    private var folderHoverTimer: Timer?
    private var hoverFolder: URL?
    private var hoverOrigin: URL?
    private var hoverAnchor: NSPoint?
    private var movementRequiredFrom: NSPoint?
    private(set) var lastDraggingLocation: NSPoint?
    static let folderHoverDelay: TimeInterval = 0.85
    private static let movementTolerance: CGFloat = 5
    var isFolderHoverPending: Bool { folderHoverTimer != nil }
    var isDropHighlighted: Bool { !highlight.isHidden }
    var highlightedFolderRect: NSRect? { isDropHighlighted ? highlight.folderRect : nil }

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
            drag = pane?.workspace?.fileDrag(for: sender)
        }
        return drag
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        lastDraggingLocation = sender.draggingLocation
        guard sender.draggingSourceOperationMask.contains(.move), let drag = payload(sender), let pane else {
            cancelFolderHover(); highlight.isHidden = true; return []
        }
        pane.workspace?.dragNavigation.hover(pane, drag: drag)
        let target = pane.fileDropTarget(at: sender.draggingLocation)
        let canDrop = pane.canReceiveFileDrag(drag, into: target.directory)
        let canOpen = target.outline != nil && pane.workspace?.dragNavigation.drag?.source === drag.source &&
            pane.canReceiveFileDrag(drag, into: target.directory, forNavigation: true)
        updateFolderHover(target: target, point: sender.draggingLocation, canOpen: canOpen)
        guard canDrop || canOpen else { highlight.isHidden = true; return [] }
        let folder = target.directory.path == "/" ? "/" : target.directory.lastPathComponent
        let message = isFolderHoverPending ? "Hold to open \(folder)" : "Move \(drag.entries.count == 1 ? "1 item" : "\(drag.entries.count) items") to \(folder)"
        if highlight.message != message || highlight.folderRect != target.outline || highlight.isHidden {
            highlight.message = message; highlight.folderRect = target.outline; highlight.needsDisplay = true
        }
        if highlight.superview == nil { addSubview(highlight, positioned: .above, relativeTo: nil) }
        highlight.frame = bounds; highlight.isHidden = false
        return .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrag() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        cancelFolderHover()
        guard sender.draggingSourceOperationMask.contains(.move), let drag = payload(sender), let pane else { return false }
        return pane.canReceiveFileDrag(drag, into: pane.fileDropTarget(at: sender.draggingLocation).directory)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDrag() }
        guard sender.draggingSourceOperationMask.contains(.move), let drag = payload(sender), let pane else { return false }
        return pane.receiveFileDrag(drag, into: pane.fileDropTarget(at: sender.draggingLocation).directory)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { clearDrag() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clearDrag() }
    func clearDrag() {
        cancelFolderHover(); movementRequiredFrom = nil; lastDraggingLocation = nil
        highlight.isHidden = true; drag = nil; sequence = nil
    }
    func cancelFolderHover() {
        folderHoverTimer?.invalidate(); folderHoverTimer = nil
        hoverFolder = nil; hoverOrigin = nil; hoverAnchor = nil
    }
    func requireMovement(after point: NSPoint?) { movementRequiredFrom = point }
    private func moved(from a: NSPoint, to b: NSPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) > Self.movementTolerance }
    private func updateFolderHover(target: PaneFileDropTarget, point: NSPoint, canOpen: Bool) {
        guard canOpen, let pane else { cancelFolderHover(); return }
        // A newly revealed folder under a stationary cursor must not cause a
        // cascade. Moving onto the next target starts a fresh dwell.
        if let anchor = movementRequiredFrom {
            guard moved(from: anchor, to: point) else { cancelFolderHover(); return }
            movementRequiredFrom = nil
        }
        if hoverFolder == target.directory, hoverOrigin == pane.currentDirectory,
           let anchor = hoverAnchor, !moved(from: anchor, to: point) { return }
        cancelFolderHover()
        hoverFolder = target.directory; hoverOrigin = pane.currentDirectory; hoverAnchor = point
        let timer = Timer(timeInterval: Self.folderHoverDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.openHoveredFolder() }
        }
        folderHoverTimer = timer
        RunLoop.main.add(timer, forMode: .common); RunLoop.main.add(timer, forMode: .eventTracking)
    }
    private func openHoveredFolder() {
        guard let folder = hoverFolder, let origin = hoverOrigin, let point = lastDraggingLocation,
              let pane, let drag, pane.currentDirectory == origin,
              pane.workspace?.dragNavigation.drag?.source === drag.source,
              pane.fileDropTarget(at: point).outline != nil, pane.fileDropTarget(at: point).directory == folder else { cancelFolderHover(); return }
        cancelFolderHover()
        pane.workspace?.dragNavigation.openFolder(folder, in: pane, at: point)
    }
}

private final class PaneDropHighlight: NSView {
    var message = ""
    var folderRect: NSRect?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let target = (folderRect ?? bounds).insetBy(dx: 3, dy: 3)
        if folderRect != nil { Retro.color(.accent).withAlphaComponent(0.12).setFill(); target.fill() }
        Retro.color(.accent).setStroke()
        let border = NSBezierPath(rect: target); border.lineWidth = 3; border.stroke()
        let banner = NSRect(x: 5, y: bounds.height - 36, width: max(0, bounds.width - 10), height: 31)
        Retro.color(.selection).setFill(); banner.fill()
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingMiddle
        (message as NSString).draw(in: banner.insetBy(dx: 10, dy: 8), withAttributes: [.font: Retro.font(11, bold: true), .foregroundColor: Retro.color(.selectionText), .paragraphStyle: paragraph])
    }
}
