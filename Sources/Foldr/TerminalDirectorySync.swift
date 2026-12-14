import Foundation
import Darwin

/// A private, event-driven channel to zsh's line editor. Folder paths are data,
/// never shell commands. While a program runs, the latest request waits on disk.
final class TerminalDirectorySync {
    let root: URL
    private var eventFD: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var readWork: DispatchWorkItem?
    private var revision = 0
    var onDirectoryChange: ((URL, Bool) -> Void)?

    init(directory: URL) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Foldr-Shell-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try Self.zshenv.write(to: root.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
            try Self.zshrc.write(to: root.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
            let events = root.appendingPathComponent("events").path
            guard mkfifo(events, 0o600) == 0 else { throw POSIXError(.EIO) }
            eventFD = open(events, O_RDWR | O_NONBLOCK | O_CLOEXEC)
            guard eventFD >= 0 else { throw POSIXError(.EIO) }
            let status = root.appendingPathComponent("status")
            try Data().write(to: status)
            let statusFD = open(status.path, O_EVTONLY | O_CLOEXEC)
            guard statusFD >= 0 else { throw POSIXError(.EIO) }
            let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: statusFD, eventMask: .write, queue: .main)
            watcher.setCancelHandler { close(statusFD) }
            watcher.setEventHandler { [weak self] in
                guard let self else { return }
                self.readWork?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.readStatus() }
                self.readWork = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.01, execute: work)
            }
            source = watcher; watcher.resume()
            try follow(directory)
        } catch { stop(); throw error }
    }
    func configure(_ environment: inout [String: String], testing: Bool) {
        environment["FOLDR_USER_ZDOTDIR"] = environment["ZDOTDIR"] ?? environment["HOME"] ?? NSHomeDirectory()
        environment["ZDOTDIR"] = root.path
        environment["FOLDR_SHELL_TESTING"] = testing ? "1" : "0"
    }
    func follow(_ directory: URL) throws {
        guard eventFD >= 0 else { return }
        revision += 1
        var request = Data("\(revision)\n\(directory.path)".utf8); request.append(0)
        try request.write(to: root.appendingPathComponent("target"), options: .atomic)
        var wakeup: UInt8 = 1
        // A full FIFO already has a wakeup queued; the shell reads the latest file.
        _ = Darwin.write(eventFD, &wakeup, 1)
    }
    private func readStatus() {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("status")),
              data.last == 0, let newline = data.firstIndex(of: 10),
              let version = Int(String(decoding: data[..<newline], as: UTF8.self)),
              let path = String(data: data[(newline + 1)..<(data.count - 1)], encoding: .utf8), !path.isEmpty else { return }
        onDirectoryChange?(URL(fileURLWithPath: path, isDirectory: true), version == revision)
    }
    func stop() {
        readWork?.cancel(); readWork = nil
        source?.cancel(); source = nil
        if eventFD >= 0 { close(eventFD); eventFD = -1 }
        try? FileManager.default.removeItem(at: root)
    }
    deinit { stop() }

    private static let zshenv = #"""
    typeset -g _foldr_root="$ZDOTDIR"
    if [[ "$FOLDR_SHELL_TESTING" != 1 ]]; then
        ZDOTDIR="$FOLDR_USER_ZDOTDIR"
        [[ -r "$ZDOTDIR/.zshenv" ]] && source "$ZDOTDIR/.zshenv"
        typeset -g _foldr_user_zdotdir="${ZDOTDIR:-$HOME}"
        typeset -g _foldr_user_rcs="$options[rcs]"
    else
        typeset -g _foldr_user_zdotdir="$FOLDR_USER_ZDOTDIR"
        typeset -g _foldr_user_rcs=off
        setopt no_global_rcs
    fi
    ZDOTDIR="$_foldr_root"
    setopt rcs
    """#

    private static let zshrc = #"""
    ZDOTDIR="$_foldr_user_zdotdir"
    if [[ "$_foldr_user_rcs" == on && -r "$ZDOTDIR/.zshrc" ]]; then
        source "$ZDOTDIR/.zshrc"
    fi
    if [[ "$FOLDR_SHELL_TESTING" == 1 ]]; then PS1='foldr-test% '; RPS1=''; bindkey -e; fi
    unset FOLDR_USER_ZDOTDIR FOLDR_SHELL_TESTING
    zmodload zsh/system
    autoload -Uz add-zsh-hook
    typeset -g _foldr_last_revision=0
    sysopen -r -o nonblock,cloexec -u _foldr_fd -- "$_foldr_root/events"

    _foldr_drain() {
        emulate -L zsh
        local notice result
        while true; do
            sysread -i "$_foldr_fd" -s 4096 notice 2>/dev/null
            result=$?
            (( result == 0 )) || break
        done
        # If the app exits unexpectedly, stop watching the closed pipe.
        if (( result == 5 )); then zle -F "$_foldr_fd" 2>/dev/null; fi
    }
    _foldr_follow() {
        emulate -L zsh
        local revision target
        [[ -r "$_foldr_root/target" ]] || return
        _foldr_drain
        {
            IFS= read -r revision || return
            IFS= read -r -d '' target || return
        } < "$_foldr_root/target"
        if [[ "$revision" != "$_foldr_last_revision" ]]; then
            typeset -g _foldr_last_revision="$revision"
            # Make room for output without submitting or changing the edit buffer.
            if zle; then zle -I; fi
            # Report the synced path without spawning a process or listing files.
            # The builtin also avoids prompt redraw issues with external commands.
            builtin cd -- "$target" && builtin pwd -L
        fi
        printf '%s\n%s\0' "$_foldr_last_revision" "$PWD" > "$_foldr_root/status"
    }
    _foldr_ready() {
        emulate -L zsh
        # A continuation prompt or vared must finish before changing its context.
        _foldr_drain
        zle _foldr_can_follow || return
        _foldr_follow
    }
    # CONTEXT is only available inside a widget. Keep output in the ordinary
    # descriptor handler so ZLE restores the prompt below it, with input intact.
    _foldr_can_follow() { [[ "$CONTEXT" == start ]] }
    add-zsh-hook precmd _foldr_follow
    zle -N _foldr_can_follow
    zle -F "$_foldr_fd" _foldr_ready
    """#
}
