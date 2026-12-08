import Foundation

/// One file descriptor for the visible folder; coalesces bursts into one refresh.
final class DirectoryWatcher {
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2; queue.qualityOfService = .utility
        return queue
    }()
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var opening: Operation?
    private var generation = 0
    private let openDirectory: (URL) -> Int32
    init(openDirectory: @escaping (URL) -> Int32 = { open($0.path, O_EVTONLY | O_CLOEXEC) }) {
        self.openDirectory = openDirectory
    }
    func watch(_ url: URL, changed: @escaping () -> Void) {
        stop()
        let revision = generation, opener = openDirectory
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            // Even O_EVTONLY can wait for an SMB server. Neither open nor close
            // may run on the interface thread.
            let descriptor = opener(url)
            guard descriptor >= 0 else { return }
            if operation.isCancelled { close(descriptor); return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .global(qos: .utility))
            source.setCancelHandler { close(descriptor) }
            source.setEventHandler { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.generation == revision else { return }
                    self.pending?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        guard self?.generation == revision else { return }
                        changed()
                    }
                    self.pending = work
                    DispatchQueue.main.asyncAfter(deadline: .now()+0.18, execute: work)
                }
            }
            DispatchQueue.main.async { [weak self] in
                source.resume()
                guard let self, self.generation == revision, !operation.isCancelled else { source.cancel(); return }
                self.opening = nil; self.source = source
            }
        }
        opening = operation; Self.workers.addOperation(operation)
    }
    func stop() {
        generation += 1; opening?.cancel(); opening = nil
        pending?.cancel(); pending = nil; source?.cancel(); source = nil
    }
    deinit { stop() }
}
