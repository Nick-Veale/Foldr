import AppKit
import FoldrCore

@MainActor
func runTerminalFollowSmokeTest(_ workspace: BrowserWindowController) async throws {
    let pane = workspace.activePane!, fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrFollow-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    let a = try FileSystem.createFolder(named: "First folder", in: root)
    let b = try FileSystem.createFolder(named: "Second folder", in: root)
    let special = root.appendingPathComponent("photo's $(touch INJECTED);\n日本語", isDirectory: true)
    try fm.createDirectory(at: special, withIntermediateDirectories: false)
    defer { pane.terminalPane.shutdown(); try? fm.removeItem(at: root) }
    func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > end {
                if let terminal = pane.terminalPane.terminal { fputs(String(decoding: terminal.getTerminal().getBufferAsData(), as: UTF8.self), stderr) }
                throw SmokeFailure.failed("Timed out: \(message)")
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    func isAt(_ url: URL) -> Bool { pane.terminalPane.shellDirectory?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path }
    func browse(_ url: URL) async throws {
        pane.navigate(url)
        try await until("browse \(url.lastPathComponent)") { !pane.isLoading && pane.currentDirectory.path == url.path }
    }
    try await browse(root)
    if pane.terminalVisible { pane.toggleTerminal() }
    pane.toggleTerminal()
    guard let terminal = pane.terminalPane.terminal else { throw SmokeFailure.failed("Missing terminal") }
    let pid = terminal.process.shellPid
    func output() -> String { String(decoding: terminal.getTerminal().getBufferAsData(), as: UTF8.self) }
    try await until("shell integration starts") { output().contains("foldr-test") }
    try await browse(a)
    try await until("idle terminal follows navigation") { isAt(a) }
    terminal.send(txt: "printf preserved > unsent.txt")
    try await until("partial command is present") { output().contains("unsent.txt") }
    try await browse(b)
    try await until("follow with unfinished input") { isAt(b) }
    try check(!FileSystem.exists(a.appendingPathComponent("unsent.txt")) && !FileSystem.exists(b.appendingPathComponent("unsent.txt")), "Following does not execute partial input")
    terminal.send(txt: "\r")
    try await until("preserved input executes in new folder") { FileSystem.exists(b.appendingPathComponent("unsent.txt")) }
    try check(try String(contentsOf: b.appendingPathComponent("unsent.txt"), encoding: .utf8) == "preserved", "Pending command is kept intact")

    terminal.send(txt: "sleep 1; printf completed > completed.txt\r")
    try await until("busy shell") { pane.terminalPane.hasForegroundJob }
    try await browse(a); try await browse(special)
    try check(isAt(b), "Running command keeps its original folder")
    try await until("busy shell follows latest request on completion") { isAt(special) }
    try check(FileSystem.exists(b.appendingPathComponent("completed.txt")), "Commands after a foreground job finish in their original folder")
    try check(!FileSystem.exists(b.appendingPathComponent("INJECTED")) && !FileSystem.exists(root.appendingPathComponent("INJECTED")), "Folder names remain data")
    terminal.send(txt: "printf '%s' \"$PWD\" > actual-path.txt\r")
    let actual = special.appendingPathComponent("actual-path.txt")
    try await until("quoted/newline/unicode path") { FileSystem.exists(actual) }
    try check(try String(contentsOf: actual, encoding: .utf8) == special.path, "Shell follows literal unusual folder names")

    // read is a shell builtin: checking only the foreground process group would
    // mistake this for an idle prompt and send a cd command into its input.
    terminal.send(txt: "read -r answer; printf '%s' \"$answer\" > read-result.txt\r")
    try await Task.sleep(nanoseconds: 150_000_000)
    try await browse(a)
    try await Task.sleep(nanoseconds: 120_000_000)
    try check(isAt(special) && !FileSystem.exists(special.appendingPathComponent("read-result.txt")), "Builtin read receives no injected input")
    terminal.send(txt: "my answer\r")
    try await until("builtin returns and folder follows") { isAt(a) }
    try check(try String(contentsOf: special.appendingPathComponent("read-result.txt"), encoding: .utf8) == "my answer", "Builtin input is preserved")

    terminal.send(txt: "/bin/cat > captured.txt\r")
    try await until("foreground input program") { pane.terminalPane.hasForegroundJob }
    try await browse(b)
    terminal.send(txt: "only my text\r\u{4}")
    try await until("foreground input finishes") { isAt(b) }
    try check(try String(contentsOf: a.appendingPathComponent("captured.txt"), encoding: .utf8) == "only my text\n", "Foreground program receives only user input")
    pane.toggleTerminal(); try await browse(a)
    try await until("hidden terminal follows") { isAt(a) }
    pane.toggleTerminal()
    try check(terminal.process.shellPid == pid, "Following and hiding retain shell session")
    terminal.send(txt: "cd ..\r")
    try await until("manual shell cd") { isAt(root) }
    pane.refresh()
    try await until("refresh finishes") { !pane.isLoading }
    try check(isAt(root), "A file refresh does not override manual shell navigation")
    pane.terminalPane.useFolder()
    try await until("explicit resync") { isAt(a) }
    // Continue a multiline command in its original directory, then follow.
    terminal.send(txt: "for value in one; do\r")
    try await Task.sleep(nanoseconds: 120_000_000)
    try await browse(b)
    try await Task.sleep(nanoseconds: 100_000_000)
    try check(isAt(a), "Continuation prompt keeps its original command context")
    terminal.send(txt: "printf '%s' \"$value\" > multiline.txt; done\r")
    try await until("multiline command finishes then follows") { isAt(b) }
    try check(try String(contentsOf: a.appendingPathComponent("multiline.txt"), encoding: .utf8) == "one", "Multiline command remains intact")
    pane.toggleTerminal()

    let config = root.appendingPathComponent("Original config", isDirectory: true)
    let redirected = root.appendingPathComponent("Redirected config", isDirectory: true)
    try fm.createDirectory(at: config, withIntermediateDirectories: false)
    try fm.createDirectory(at: redirected, withIntermediateDirectories: false)
    try "export FOLDR_ENV_TEST=env-loaded; ZDOTDIR=\"$FOLDR_TEST_RC_DIR\"\n".write(to: config.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
    try "export FOLDR_RC_TEST=rc-loaded\n".write(to: redirected.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    let sync = try TerminalDirectorySync(directory: root)
    defer { sync.stop() }
    var environment = ProcessInfo.processInfo.environment
    environment["ZDOTDIR"] = config.path; environment["FOLDR_TEST_RC_DIR"] = redirected.path
    sync.configure(&environment, testing: false)
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = ["-i", "-c", "printf '%s|%s|%s' \"$FOLDR_ENV_TEST\" \"$FOLDR_RC_TEST\" \"$ZDOTDIR\""]
    process.environment = environment; process.currentDirectoryURL = root
    process.standardOutput = pipe; process.standardInput = FileHandle.nullDevice
    try process.run(); process.waitUntilExit()
    let configuration = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    try check(process.terminationStatus == 0 && configuration == "env-loaded|rc-loaded|\(redirected.path)", "User zshenv, redirected zshrc and ZDOTDIR are preserved")
    let sessionRoot = sync.root; sync.stop()
    try check(!FileSystem.exists(sessionRoot), "Integration files are removed when the session closes")
    print("TERMINAL FOLLOW CHECK PASSED: idle/hidden follow, preserved unfinished input, deferred running commands, builtin read, foreground cat, multiline input, latest-folder wins, literal quoted/newline/Unicode paths, same shell PID, manual cd/resync, startup configuration and cleanup.")
}
