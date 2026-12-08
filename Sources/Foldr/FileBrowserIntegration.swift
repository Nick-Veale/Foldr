import AppKit
import UniformTypeIdentifiers
import Carbon

struct ExternalFolderRequest {
    let directory: URL
    var selection: [URL]

    // Call off the main thread: even asking whether a URL is a directory can
    // wait on a sleeping network server. Never launch files passed to Foldr.
    static func resolve(_ urls: [URL], reveal: Bool) throws -> [ExternalFolderRequest] {
        var requests: [ExternalFolderRequest] = []
        for url in urls where url.isFileURL {
            let url = url.standardizedFileURL
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let opensFolder = !reveal && values.isDirectory == true && values.isPackage != true
            let directory = opensFolder || url.path == "/" ? url : url.deletingLastPathComponent()
            let selection = opensFolder || url.path == "/" ? [] : [url]
            if let index = requests.firstIndex(where: { $0.directory == directory }) {
                for selected in selection where !requests[index].selection.contains(selected) {
                    requests[index].selection.append(selected)
                }
            } else {
                requests.append(ExternalFolderRequest(directory: directory, selection: selection))
            }
        }
        return requests
    }
}

private struct FileEventReference: Sendable {
    let type: DescType
    let data: Data
    static func read(_ descriptor: NSAppleEventDescriptor) -> [FileEventReference] {
        if descriptor.descriptorType == typeAEList {
            guard descriptor.numberOfItems > 0 else { return [] }
            return (1...descriptor.numberOfItems).flatMap { index in
                descriptor.atIndex(index).map { read($0) } ?? []
            }
        }
        return [FileEventReference(type: descriptor.descriptorType, data: descriptor.data)]
    }
    func fileURL() -> URL? {
        guard let descriptor = NSAppleEventDescriptor(descriptorType: type, data: data),
              let file = descriptor.coerce(toDescriptorType: typeFileURL),
              let text = String(data: file.data, encoding: .utf8),
              let url = URL(string: text), url.isFileURL else { return nil }
        return url
    }
}

@MainActor
final class FileBrowserIntegration: NSObject {
    private weak var workspace: BrowserWindowController?
    private var pending: [ExternalFolderRequest] = []
    private var pendingErrors: [Error] = []
    private var sheetObserver: NSObjectProtocol?
    private(set) var receivedRequest = false
    private var useInitialPane = false

    deinit { if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver) } }

    func install() {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(reveal(_:withReplyEvent:)),
            forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    func attach(to workspace: BrowserWindowController) {
        self.workspace = workspace
        useInitialPane = receivedRequest
        sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification,
            object: workspace.window, queue: .main) { [weak self] _ in
                // AppKit removes the sheet after delivering the notification.
                DispatchQueue.main.async { self?.drain() }
            }
        drain()
    }

    func open(_ urls: [URL]) {
        receivedRequest = true
        resolve { try ExternalFolderRequest.resolve(urls, reveal: false) }
    }

    @objc func reveal(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let descriptor = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            if reply.descriptorType != typeNull {
                reply.setParam(NSAppleEventDescriptor(int32: Int32(errAEParamMissed)), forKeyword: AEKeyword(keyErrorNumber))
            }
            return
        }
        // Alias coercion can touch a network drive too, so keep it off AppKit's
        // event thread along with metadata lookup.
        receivedRequest = true
        let references = FileEventReference.read(descriptor)
        resolve {
            let urls = references.compactMap { $0.fileURL() }
            guard !urls.isEmpty else { throw CocoaError(.fileReadUnsupportedScheme) }
            return try ExternalFolderRequest.resolve(urls, reveal: true)
        }
    }

    private func resolve(_ work: @escaping @Sendable () throws -> [ExternalFolderRequest]) {
        Task {
            do { pending += try await Task.detached(priority: .userInitiated, operation: work).value }
            catch { pendingErrors.append(error) }
            drain()
        }
    }

    private func drain() {
        guard let workspace, workspace.window?.attachedSheet == nil else { return }
        let requests = pending; pending.removeAll()
        for request in requests {
            workspace.openExternally(request, useInitialPane: useInitialPane)
            useInitialPane = false
        }
        if !pendingErrors.isEmpty { workspace.activePane.showError(pendingErrors.removeFirst()) }
    }
}

@MainActor
enum DefaultFileBrowser {
    static let finderID = "com.apple.finder"
    private static let preference = "NSFileViewer" as CFString

    static var viewerID: String {
        CFPreferencesCopyValue(preference, kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String ?? finderID
    }

    private static let launchServicesDomain = "com.apple.LaunchServices/com.apple.launchservices.secure" as CFString
    private static let handlersKey = "LSHandlers" as CFString

    static func replacingFolderHandler(in handlers: [[String: Any]], with identifier: String) -> [[String: Any]] {
        // Replace only the folder association, including stale duplicate entries.
        // Every unrelated document and URL association remains intact.
        handlers.filter { $0["LSHandlerContentType"] as? String != UTType.folder.identifier }
            + [["LSHandlerContentType": UTType.folder.identifier, "LSHandlerRoleAll": identifier]]
    }

    static func set(applicationURL: URL) async throws {
        guard let identifier = Bundle(url: applicationURL)?.bundleIdentifier else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let oldHandlers = CFPreferencesCopyValue(handlersKey, launchServicesDomain,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard oldHandlers == nil || oldHandlers is [[String: Any]] else { throw CocoaError(.propertyListReadCorrupt) }
        let previousViewer = CFPreferencesCopyValue(preference, kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let handlers = replacingFolderHandler(in: oldHandlers as? [[String: Any]] ?? [], with: identifier)
        // macOS rejects public.folder with paramErr in both NSWorkspace's setter
        // and LSSetDefaultRoleHandlerForContentType. Use the folder preference
        // documented by other file browsers, without appending duplicates or
        // rewriting any unrelated preferences. Launch Services may cache it
        // until the next login; callers must explain that to the user.
        CFPreferencesSetValue(handlersKey, handlers as CFArray, launchServicesDomain,
            kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSetValue(preference, identifier == finderID ? nil : identifier as CFString,
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let savedHandlers = CFPreferencesSynchronize(launchServicesDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let savedViewer = CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard savedHandlers && savedViewer else {
            CFPreferencesSetValue(handlersKey, oldHandlers, launchServicesDomain,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSetValue(preference, previousViewer, kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(launchServicesDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    static func show(in workspace: BrowserWindowController) {
        guard let window = workspace.window, window.attachedSheet == nil else { return }
        let current = NSWorkspace.shared.urlForApplication(withBundleIdentifier: viewerID)?.deletingPathExtension().lastPathComponent ?? "Finder"
        let alert = NSAlert()
        alert.messageText = "Default file browser"
        alert.informativeText = "Selected file browser: \(current).\n\nUse Foldr for folder-opening requests and supported Show in Finder actions. The desktop, system Open and Save dialogs, and apps that explicitly request Finder will still use macOS’s own interface."
        alert.addButton(withTitle: "Use Foldr")
        alert.addButton(withTitle: "Use Finder")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response != .alertThirdButtonReturn else { return }
            let useFoldr = response == .alertFirstButtonReturn
            let target = useFoldr ? Bundle.main.bundleURL : NSWorkspace.shared.urlForApplication(withBundleIdentifier: finderID)
            guard let target, target.pathExtension == "app" else {
                workspace.activePane.showMessage("Install Foldr first", "Open the copy of Foldr in Applications to change the default file browser.")
                return
            }
            Task { @MainActor in
                do {
                    try await set(applicationURL: target)
                    workspace.activePane.showMessage(useFoldr ? "Foldr is selected" : "Finder is selected",
                        "Quit and reopen other apps, including Raycast, to pick up Show in Finder changes. Log out and back in when convenient to finish applying the folder-browser setting.")
                } catch { workspace.activePane.showError(error) }
            }
        }
    }
}
