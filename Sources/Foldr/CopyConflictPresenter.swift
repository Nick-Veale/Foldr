import AppKit
import FoldrCore

final class CopyConflictReply: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var answer: CopyConflictDecision?
    func resolve(_ decision: CopyConflictDecision) {
        lock.lock()
        guard answer == nil else { lock.unlock(); return }
        answer = decision; lock.unlock(); ready.signal()
    }
    func wait() -> CopyConflictDecision {
        ready.wait()
        lock.lock(); defer { lock.unlock() }
        return answer!
    }
}

/// Only the filesystem worker waits for the sheet. Neither the main actor nor
/// Swift's cooperative executor is blocked while the user chooses an action.
final class CopyConflictResolver: Sendable {
    let present: @MainActor @Sendable (CopyConflict, CopyConflictReply) -> Void
    init(present: @escaping @MainActor @Sendable (CopyConflict, CopyConflictReply) -> Void) { self.present = present }
    func resolve(_ conflict: CopyConflict) -> CopyConflictDecision {
        let reply = CopyConflictReply()
        DispatchQueue.main.async { self.present(conflict, reply) }
        return reply.wait()
    }
}

enum FileOperationWorker {
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result(catching: work)) }
        }
    }
}

@MainActor
final class CopyConflictPresenter {
    private weak var window: NSWindow?
    private var pending: [(CopyConflict, CopyConflictReply)] = []
    private var activeReply: CopyConflictReply?
    private var observers: [NSObjectProtocol] = []
    private var closed = false
    private(set) var activeAlert: NSAlert?
    private(set) var presentationCount = 0

    init(window: NSWindow) {
        self.window = window
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.presentNext() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelAll(closing: true) }
        })
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    func enqueue(_ conflict: CopyConflict, reply: CopyConflictReply) {
        guard !closed else { reply.resolve(CopyConflictDecision(.cancel)); return }
        pending.append((conflict, reply)); presentNext()
    }
    private func presentNext() {
        guard activeAlert == nil, !pending.isEmpty else { return }
        guard let window else { cancelAll(); return }
        guard window.attachedSheet == nil else { return }
        let (conflict, reply) = pending.removeFirst()
        let alert = NSAlert()
        alert.messageText = "“\(conflict.destination.lastPathComponent)” already exists"
        var explanation = "Replace the existing item, skip this item, or cancel the remaining copies. Files already copied will be kept."
        if conflict.isSameItem {
            explanation = "The source and destination are the same item. Replace will leave it unchanged. Skip continues with the next item; Cancel stops the remaining copies."
        } else if conflict.existing?.isDirectory == true && conflict.existing?.isSymbolicLink == false {
            explanation += "\n\nReplacing this folder replaces its entire contents; folders are not merged."
        }
        alert.informativeText = explanation + "\n\nCopying from:\n\(conflict.source.url.path)\n\nExisting item:\n\(conflict.destination.path)"
        alert.addButton(withTitle: "Replace"); alert.addButton(withTitle: "Skip"); alert.addButton(withTitle: "Cancel")
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        alert.buttons[2].keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Apply to all remaining conflicts in this copy"
        alert.suppressionButton?.state = .off
        activeAlert = alert; activeReply = reply; presentationCount += 1
        alert.beginSheetModal(for: window) { [weak self, weak alert] response in
            let action: CopyConflictAction = response == .alertFirstButtonReturn ? .replace : (response == .alertSecondButtonReturn ? .skip : .cancel)
            let applyToAll = action != .cancel && alert?.suppressionButton?.state == .on
            if self?.activeAlert === alert { self?.activeAlert = nil; self?.activeReply = nil }
            reply.resolve(CopyConflictDecision(action, applyToAll: applyToAll))
            DispatchQueue.main.async { self?.presentNext() }
        }
    }
    func cancelAll(closing: Bool = false) {
        if closing { closed = true }
        let alert = activeAlert
        activeReply?.resolve(CopyConflictDecision(.cancel))
        activeAlert = nil; activeReply = nil
        let waiting = pending; pending.removeAll()
        waiting.forEach { $0.1.resolve(CopyConflictDecision(.cancel)) }
        if let alert, window?.attachedSheet === alert.window { window?.endSheet(alert.window, returnCode: .abort) }
    }
}
