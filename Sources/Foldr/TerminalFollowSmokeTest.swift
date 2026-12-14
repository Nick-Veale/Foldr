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
    let empty = try FileSystem.createFolder(named: "Empty folder", in: root)
    try Data("not part of the terminal output".utf8).write(to: root.appendingPathComponent("not-listed.txt"))
    defer { pane.terminalPane.shutdown(); try? fm.removeItem(at: root) }
    func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > end {
                if let terminal = pane.terminalPane.terminal { fputs(String(decoding: terminal.getTerminal().getBufferAsData(), as: UTF8.self).replacingOccurrences(of: "\0", with: ""), stderr) }
                fputs("\nShell directory: \(pane.terminalPane.shellDirectory?.path ?? "unknown"); browser: \(pane.currentDirectory.path)\n", stderr)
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
    func output() -> String {
        let screen = terminal.getTerminal()
        // Rejoin soft-wrapped rows so long paths count as a single pwd result.
        return screen.getText(start: .init(col: 0, row: 0), end: .init(col: screen.cols, row: Int.max))
    }
    func reports(_ url: URL) -> Int {
        let text = output().replacingOccurrences(of: "\0", with: "").components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        return ("\n" + text + "\n").components(separatedBy: "\n" + url.path + "\n").count - 1
    }
    try await until("shell integration starts with its path") { output().contains("foldr-test") && reports(root) == 1 }
    try check(!output().contains("not-listed.txt"), "Automatic sync prints the path without listing files")
    try await browse(a)
    try await until("idle terminal follows navigation and prints its path") { isAt(a) && reports(a) == 1 }
    terminal.send(txt: "printf preserved > unsent.txt")
    try await until("partial command is present") { output().contains("unsent.txt") }
    try await browse(b)
    try await until("follow and print path with unfinished input") { isAt(b) && reports(b) == 1 }
    try check(!FileSystem.exists(a.appendingPathComponent("unsent.txt")) && !FileSystem.exists(b.appendingPathComponent("unsent.txt")), "Following does not execute partial input")
    terminal.send(txt: "\r")
    try await until("preserved input executes in new folder") { FileSystem.exists(b.appendingPathComponent("unsent.txt")) }
    try check(try String(contentsOf: b.appendingPathComponent("unsent.txt"), encoding: .utf8) == "preserved", "Pending command is kept intact")
    try await Task.sleep(nanoseconds: 120_000_000)
    try check(reports(b) == 1, "An ordinary command returning to the prompt does not repeat pwd")

    let firstBeforeBusy = reports(a)
    terminal.send(txt: "sleep 1; printf completed > completed.txt\r")
    try await until("busy shell") { pane.terminalPane.hasForegroundJob }
    try await browse(a); try await browse(special)
    try check(isAt(b), "Running command keeps its original folder")
    try await until("busy shell follows and prints latest path on completion") { isAt(special) && reports(special) == 1 }
    try check(reports(a) == firstBeforeBusy, "Busy navigation prints only the final destination")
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
    let firstBeforeHidden = reports(a)
    pane.toggleTerminal(); try await browse(a)
    try await until("hidden terminal follows and prints its path") { isAt(a) && reports(a) == firstBeforeHidden + 1 }
    pane.toggleTerminal()
    try check(terminal.process.shellPid == pid, "Following and hiding retain shell session")
    let rootBeforeManual = reports(root), firstBeforeRefresh = reports(a)
    terminal.send(txt: "cd ..\r")
    try await until("manual shell cd") { isAt(root) }
    pane.refresh()
    try await until("refresh finishes") { !pane.isLoading }
    try check(isAt(root), "A file refresh does not override manual shell navigation")
    try check(reports(root) == rootBeforeManual && reports(a) == firstBeforeRefresh, "Manual cd and file refresh do not trigger automatic path reports")
    pane.terminalPane.useFolder()
    try await until("explicit resync prints the path") { isAt(a) && reports(a) == firstBeforeRefresh + 1 }
    // Continue a multiline command in its original directory, then follow.
    terminal.send(txt: "for value in one; do\r")
    try await Task.sleep(nanoseconds: 120_000_000)
    try await browse(b)
    try await Task.sleep(nanoseconds: 100_000_000)
    try check(isAt(a), "Continuation prompt keeps its original command context")
    let secondBeforeMultiline = reports(b)
    terminal.send(txt: "printf '%s' \"$value\" > multiline.txt; done\r")
    try await until("multiline command finishes then follows and prints its path") { isAt(b) && reports(b) == secondBeforeMultiline + 1 }
    try check(try String(contentsOf: a.appendingPathComponent("multiline.txt"), encoding: .utf8) == "one", "Multiline command remains intact")
    let secondBeforeFailure = reports(b)
    pane.terminalPane.setBrowserDirectory(root.appendingPathComponent("Missing folder", isDirectory: true))
    try await until("failed sync reports its error") { output().contains("no such file or directory") }
    try check(isAt(b) && reports(b) == secondBeforeFailure, "A failed cd does not misleadingly print the old folder")
    try await browse(empty)
    try await until("empty folder sync") { isAt(empty) && reports(empty) == 1 }
    terminal.send(txt: "printf ready > after-empty.txt\r")
    try await until("prompt remains usable after reporting an empty folder") { FileSystem.exists(empty.appendingPathComponent("after-empty.txt")) }
    let longValue = String(repeating: "wrapped-input-", count: 30)
    terminal.send(txt: "printf '%s' '\(longValue)' > wrapped.txt")
    try await until("wrapped input is present") { output().contains("wrapped.txt") }
    let secondBeforeWrap = reports(b)
    try await browse(b)
    try await until("path stays visible below wrapped input") { isAt(b) && reports(b) == secondBeforeWrap + 1 }
    try check(!FileSystem.exists(b.appendingPathComponent("wrapped.txt")), "Wrapped input is not executed by navigation")
    terminal.send(txt: "\r")
    try await until("wrapped input can be submitted") { FileSystem.exists(b.appendingPathComponent("wrapped.txt")) }
    try check(try String(contentsOf: b.appendingPathComponent("wrapped.txt"), encoding: .utf8) == longValue, "Wrapped input is preserved in full")
    terminal.send(txt: "printf ABCD > cursor.txt\u{1}" + String(repeating: "\u{6}", count: 7))
    try await until("input with cursor in the middle") { output().contains("cursor.txt") }
    try await browse(a)
    try await until("follow while editing the middle of a command") { isAt(a) }
    terminal.send(txt: "X\r")
    try await until("cursor position retained") { FileSystem.exists(a.appendingPathComponent("cursor.txt")) }
    try check(try String(contentsOf: a.appendingPathComponent("cursor.txt"), encoding: .utf8) == "XABCD", "Path reporting preserves the edit cursor as well as the command")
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
    print("TERMINAL FOLLOW CHECK PASSED: initial/idle/hidden pwd output, no file listings or repeated pwd on ordinary prompts or refresh, latest-folder-only deferred path output, failed/empty folder handling, preserved unfinished/wrapped input and edit cursor, builtin read, foreground cat, multiline input, literal quoted/newline/Unicode paths, same shell PID, manual cd/resync, startup configuration and cleanup.")
}
