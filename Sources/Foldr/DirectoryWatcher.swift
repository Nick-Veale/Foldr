import Foundation

/// One file descriptor for the visible folder; coalesces bursts into one refresh.
final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    func watch(_ url: URL, changed: @escaping () -> Void) {
        stop()
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .attrib], queue: .main)
        source.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let work = DispatchWorkItem(block: changed)
            self?.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now()+0.18, execute: work)
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }
    func stop() { pending?.cancel(); pending = nil; source?.cancel(); source = nil }
    deinit { stop() }
}
