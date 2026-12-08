import AppKit
import FoldrCore

final class RawCleanupController: NSWindowController {
    let commands: RawCleanupCommands
    private let status = Retro.label("Copy a command to use in your terminal.", size: 11, color: .muted)
    var onClose: (() -> Void)?
    init(directory: URL) {
        commands = RawCleanupCommands(directory: directory)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Remove all RAWs"; panel.isReleasedWhenClosed = false
        super.init(window: panel)
        let root = Surface(role: .panel); panel.contentView = root
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        root.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(Retro.label("REMOVE ALL RAWs", size: 16, bold: true))
        let scope = Retro.label("Targets every .RAF file in this folder and its subfolders, including hidden folders and RAWs without a matching photo. Linked subfolders are skipped.", size: 11)
        scope.maximumNumberOfLines = 3; scope.lineBreakMode = .byWordWrapping
        scope.preferredMaxLayoutWidth = 656; scope.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(scope)
        let path = Retro.label(directory.path, size: 11, bold: true)
        path.isSelectable = true; path.maximumNumberOfLines = 2; path.lineBreakMode = .byTruncatingMiddle; path.toolTip = directory.path
        stack.addArrangedSubview(path)
        stack.addArrangedSubview(Retro.label("1. Preview the files", size: 12, bold: true))
        let preview = commandView(commands.preview)
        stack.addArrangedSubview(preview)
        stack.addArrangedSubview(RetroButton("Copy preview command", icon: .copy, target: self, action: #selector(copyPreview)))
        let line = Retro.divider(); stack.addArrangedSubview(line); line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        stack.addArrangedSubview(Retro.label("2. Remove the RAW files", size: 12, bold: true))
        let warning = Retro.label("Running this command permanently deletes the RAF files; it does not use Trash. HIF and JPG files are kept. Foldr only copies the command.", size: 11)
        warning.maximumNumberOfLines = 3; warning.lineBreakMode = .byWordWrapping
        warning.preferredMaxLayoutWidth = 656; warning.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.addArrangedSubview(warning)
        let removal = commandView(commands.removal)
        stack.addArrangedSubview(removal); stack.addArrangedSubview(status)
        let close = RetroButton("Close", target: self, action: #selector(closeSheet)); close.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [close, NSView(), RetroButton("Copy removal command", icon: .copy, target: self, action: #selector(copyRemoval))]); buttons.spacing = 10
        stack.addArrangedSubview(buttons)
        for child in [scope, path, preview, line, warning, removal, status, buttons] { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22), stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 22), stack.widthAnchor.constraint(equalToConstant: 656)])
    }
    required init?(coder: NSCoder) { fatalError() }
    private func commandView(_ text: String) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.borderType = .lineBorder; scroll.backgroundColor = Retro.paper
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 70))
        editor.isEditable = false; editor.isSelectable = true; editor.isRichText = false
        editor.font = Retro.font(12); editor.textColor = Retro.ink; editor.backgroundColor = Retro.paper
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]; editor.textContainer?.widthTracksTextView = true
        editor.string = text; editor.setAccessibilityLabel(text)
        scroll.documentView = editor; scroll.heightAnchor.constraint(equalToConstant: 70).isActive = true
        return scroll
    }
    func present(for parent: NSWindow) {
        guard let window else { return }
        window.appearance = NSAppearance(named: AppearanceSettings.shared.theme.isDark ? .darkAqua : .aqua)
        parent.beginSheet(window)
    }
    @objc func copyPreview() { copy(commands.preview, message: "Preview command copied. It lists files without removing them.") }
    @objc func copyRemoval() { copy(commands.removal, message: "Removal command copied. Nothing has been deleted by Foldr.") }
    private func copy(_ command: String, message: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string)
        status.stringValue = message
    }
    @objc func closeSheet() {
        if let window { window.sheetParent?.endSheet(window); window.orderOut(nil) }
        onClose?()
    }
}
