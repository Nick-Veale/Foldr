import AppKit
import SwiftTerm
import Darwin

final class TerminalPane: Surface, LocalProcessTerminalViewDelegate {
    private(set) var terminal: LocalProcessTerminalView?
    private let caption = Retro.label("TERMINAL", size: 10, bold: true, color: .muted)
    private var browserDirectory: URL?
    private(set) var startingDirectory: URL?
    var onClose: (() -> Void)?
    private lazy var folderButton = RetroButton("cd here", target: self, action: #selector(useFolder))
    override init(role: ThemeRole = .paper) {
        super.init(role: role)
        let close = RetroButton("×", target: self, action: #selector(hideDrawer))
        close.toolTip = "Hide terminal; keep the session running"
        folderButton.toolTip = "Insert a command to change to the folder you're browsing; press Return to run it"
        caption.lineBreakMode = .byTruncatingMiddle
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [caption, NSView(), folderButton, close]); header.spacing = 7
        addSubview(header); header.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), header.topAnchor.constraint(equalTo: topAnchor, constant: 7), header.heightAnchor.constraint(equalToConstant: 28)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        Retro.line.setFill(); NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
    func setBrowserDirectory(_ url: URL) { browserDirectory = url; folderButton.toolTip = "Insert cd for \(url.path); press Return to run it" }
    func startIfNeeded(in directory: URL, testing: Bool = false) {
        setBrowserDirectory(directory)
        guard terminal?.process.running != true else { return }
        terminal?.removeFromSuperview()
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: max(bounds.width, 400), height: max(bounds.height - 48, 100)))
        view.font = Retro.font(12); view.processDelegate = self
        terminal = view; addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), view.topAnchor.constraint(equalTo: topAnchor, constant: 43), view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)])
        applyTheme(); layoutSubtreeIfNeeded()
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"; environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Foldr"; environment["TERM_PROGRAM_VERSION"] = "0.4.3"
        environment["PWD"] = directory.path
        let configured = environment["SHELL"] ?? "/bin/zsh"
        let shell = testing ? "/bin/zsh" : (FileManager.default.isExecutableFile(atPath: configured) ? configured : "/bin/zsh")
        if testing { environment["PS1"] = "foldr-test% "; environment["RPS1"] = "" }
        startingDirectory = directory; caption.stringValue = "TERMINAL · \(directory.lastPathComponent)"; caption.toolTip = "Opened in \(directory.path)"
        view.startProcess(executable: shell, args: testing ? ["-f", "-i"] : ["-i"], environment: environment.map { "\($0.key)=\($0.value)" }, currentDirectory: directory.path)
    }
    var hasForegroundJob: Bool {
        guard let process = terminal?.process, process.running, process.childfd >= 0 else { return false }
        let foreground = tcgetpgrp(process.childfd)
        return foreground > 0 && foreground != process.shellPid
    }
    @objc func useFolder() {
        guard let directory = browserDirectory, let terminal else { return }
        if !terminal.process.running { startIfNeeded(in: directory); focus(); return }
        guard !hasForegroundJob else { NSSound.beep(); caption.stringValue = "Finish the running command first"; return }
        // Quote the entire path and leave execution to Return. Never inject commands
        // automatically when browsing elsewhere or while a foreground job runs.
        let quoted = "'" + directory.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        terminal.send(txt: "\u{15}cd -- \(quoted)")
        focus()
    }
    func focus() { if let terminal { window?.makeFirstResponder(terminal) } }
    func shutdown() {
        guard let process = terminal?.process, process.running else { return }
        // An interactive shell may ignore SIGTERM; HUP is the normal terminal-close signal.
        if process.shellPid > 0 { kill(process.shellPid, SIGHUP) }
        terminal?.terminate()
    }
    @objc private func hideDrawer() { onClose?() }
    override func applyTheme() {
        super.applyTheme()
        terminal?.nativeBackgroundColor = Retro.paper; terminal?.nativeForegroundColor = Retro.ink; terminal?.caretColor = Retro.ink
    }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) { caption.stringValue = "TERMINAL · \(title)" }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        if let directory, let url = URL(string: directory) { caption.stringValue = "TERMINAL · \(url.lastPathComponent)"; caption.toolTip = url.path }
    }
    func processTerminated(source: TerminalView, exitCode: Int32?) { caption.stringValue = "SESSION ENDED · cd here to restart" }
}
