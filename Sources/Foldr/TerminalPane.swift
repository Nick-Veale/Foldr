import AppKit
import SwiftTerm
import Darwin

final class TerminalPane: Surface, LocalProcessTerminalViewDelegate {
    private(set) var terminal: LocalProcessTerminalView?
    private let caption = Retro.label("TERMINAL", size: 10, bold: true, color: .muted)
    private var browserDirectory: URL?
    private var directorySync: TerminalDirectorySync?
    private(set) var shellDirectory: URL?
    private var testingSession = false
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
    func setBrowserDirectory(_ url: URL) {
        let changed = browserDirectory?.path != url.path
        browserDirectory = url
        folderButton.toolTip = directorySync == nil ? "Insert cd for \(url.path); press Return to run it" : "Terminal follows this pane’s folder automatically; click to resync"
        if changed { followBrowserDirectory() }
    }
    private func followBrowserDirectory() {
        guard let directorySync, let directory = browserDirectory, terminal?.process.running == true else { return }
        do {
            try directorySync.follow(directory)
            caption.stringValue = "TERMINAL · following when ready"
            caption.toolTip = "Waiting for the shell prompt to follow \(directory.path)"
        } catch { caption.stringValue = "Couldn't follow folder"; caption.toolTip = error.localizedDescription }
    }
    func startIfNeeded(in directory: URL, testing: Bool = false) {
        setBrowserDirectory(directory)
        guard terminal?.process.running != true else { return }
        terminal?.removeFromSuperview(); directorySync?.stop(); directorySync = nil
        testingSession = testing
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: max(bounds.width, 400), height: max(bounds.height - 48, 100)))
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular); view.processDelegate = self
        terminal = view; addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10), view.topAnchor.constraint(equalTo: topAnchor, constant: 43), view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)])
        applyTheme(); layoutSubtreeIfNeeded()
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"; environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Foldr"; environment["TERM_PROGRAM_VERSION"] = "0.5.11"
        environment["PWD"] = directory.path
        let configured = environment["SHELL"] ?? "/bin/zsh"
        let shell = testing ? "/bin/zsh" : (FileManager.default.isExecutableFile(atPath: configured) ? configured : "/bin/zsh")
        if testing { environment["PS1"] = "foldr-test% "; environment["RPS1"] = "" }
        if URL(fileURLWithPath: shell).lastPathComponent == "zsh" {
            do {
                let sync = try TerminalDirectorySync(directory: directory)
                sync.onDirectoryChange = { [weak self] url, latest in
                    guard let self else { return }
                    self.shellDirectory = url
                    if latest {
                        self.caption.stringValue = "TERMINAL · \(url.lastPathComponent)"
                        self.caption.toolTip = "Shell folder: \(url.path)"
                    }
                }
                sync.configure(&environment, testing: testing); directorySync = sync
            } catch { fputs("Terminal folder sync unavailable: \(error)\n", stderr) }
        }
        folderButton.title = directorySync == nil ? "cd here" : "Sync folder"
        setBrowserDirectory(directory)
        startingDirectory = directory; shellDirectory = directory; caption.stringValue = "TERMINAL · \(directory.lastPathComponent)"; caption.toolTip = "Opened in \(directory.path)"
        view.startProcess(executable: shell, args: testing && directorySync == nil ? ["-f", "-i"] : ["-i"], environment: environment.map { "\($0.key)=\($0.value)" }, currentDirectory: directory.path)
    }
    var hasForegroundJob: Bool {
        guard let process = terminal?.process, process.running, process.childfd >= 0 else { return false }
        let foreground = tcgetpgrp(process.childfd)
        return foreground > 0 && foreground != process.shellPid
    }
    @objc func useFolder() {
        guard let directory = browserDirectory, let terminal else { return }
        if !terminal.process.running { startIfNeeded(in: directory, testing: testingSession); focus(); return }
        if directorySync != nil { followBrowserDirectory(); focus(); return }
        guard !hasForegroundJob else { NSSound.beep(); caption.stringValue = "Finish the running command first"; return }
        // Quote the entire path and leave execution to Return. Never inject commands
        // automatically when browsing elsewhere or while a foreground job runs.
        let quoted = "'" + directory.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        terminal.send(txt: "\u{15}cd -- \(quoted)")
        focus()
    }
    func focus() { if let terminal { window?.makeFirstResponder(terminal) } }
    func shutdown() {
        directorySync?.stop(); directorySync = nil
        guard let view = terminal else { return }
        if let process = view.process, process.running {
            // HUP is the normal terminal-close signal; interactive shells may ignore TERM.
            if process.shellPid > 0 { kill(process.shellPid, SIGHUP) }
            view.terminate()
        }
        view.processDelegate = nil; view.removeFromSuperview(); terminal = nil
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
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        directorySync?.stop(); directorySync = nil
        folderButton.title = "Restart"; caption.stringValue = "SESSION ENDED · restart in current folder"
    }
}
