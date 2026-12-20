import AppKit
import FoldrCore

private final class TransferMeter: NSView, Themeable {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        Retro.paper.setFill(); bounds.fill()
        Retro.color(.accent).setFill()
        NSRect(x: 1, y: 1, width: max(0, (bounds.width - 2) * min(1, max(0, fraction))), height: max(0, bounds.height - 2)).fill()
        Retro.line.withAlphaComponent(0.5).setStroke(); NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
    func applyTheme() { needsDisplay = true }
}

final class TransferProgressView: Surface {
    let title = Retro.label("", size: 11, bold: true)
    let detail = Retro.label("", size: 10, color: .muted)
    private let spinner = NSProgressIndicator()
    private let meter = TransferMeter()
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var isWorking = false
    private var spinning = false

    init() {
        super.init(role: .panel)
        spinner.style = .spinning; spinner.controlSize = .small; spinner.isDisplayedWhenStopped = false
        let heading = NSStackView(views: [spinner, title]); heading.spacing = 8
        let content = NSStackView(views: [heading, detail, meter]); content.orientation = .vertical
        content.alignment = .leading; content.spacing = 5
        title.lineBreakMode = .byTruncatingTail; detail.lineBreakMode = .byTruncatingMiddle
        for label in [title, detail] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        addSubview(content); content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 76),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            content.centerYAnchor.constraint(equalTo: centerYAnchor), heading.widthAnchor.constraint(equalTo: content.widthAnchor),
            detail.widthAnchor.constraint(equalTo: content.widthAnchor), meter.widthAnchor.constraint(equalTo: content.widthAnchor),
            meter.heightAnchor.constraint(equalToConstant: 7), spinner.widthAnchor.constraint(equalToConstant: 14), spinner.heightAnchor.constraint(equalToConstant: 14)
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ update: FileTransferUpdate, moving: Bool, destination: URL) {
        isHidden = false
        let shouldSpin = update.phase != .waitingForDecision && update.phase != .cancelled
        if shouldSpin != spinning {
            if shouldSpin { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
            spinning = shouldSpin
        }
        isWorking = true
        completed = update.completed; total = update.total
        let action = update.phase == .rollingBack ? "Restoring files" : (update.phase == .preparing ? "Preparing transfer" : (moving ? "Moving" : "Copying"))
        let failures = update.failed == 0 ? "" : " · \(update.failed) failed"
        let skipped = update.skipped == 0 ? "" : " · \(update.skipped) skipped"
        title.stringValue = "\(action) · \(completed) of \(total) complete\(skipped)\(failures)"
        detail.stringValue = update.currentItem.map { "\($0.lastPathComponent) → \(destination.path)" } ?? "To \(destination.path)"
        detail.toolTip = detail.stringValue
        meter.fraction = total == 0 ? 0 : Double(completed + update.failed + update.skipped) / Double(total)
        if update.phase == .waitingForDecision { title.stringValue = "Waiting for a decision · \(completed) of \(total) complete" }
        if update.phase == .cancelled { title.stringValue = "Copy cancelled · \(completed) complete\(skipped)" }
        if update.phase == .rollingBack {
            title.stringValue = "Restoring completed moves…"
            if let item = update.currentItem, let target = update.pendingDestination {
                detail.stringValue = "\(item.lastPathComponent) → \(target.deletingLastPathComponent().path)"
            } else { detail.stringValue = "Returning files to their original folders" }
            detail.toolTip = detail.stringValue; meter.fraction = 0
        }
        setAccessibilityLabel(title.stringValue + ". " + detail.stringValue)
    }
    func finish() { isWorking = false; spinning = false; spinner.stopAnimation(nil); isHidden = true }
}
