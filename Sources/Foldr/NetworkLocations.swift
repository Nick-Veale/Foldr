import AppKit
import NetFS
import FoldrCore

struct MountedLocation: Equatable {
    let url: URL
    let name: String
    let server: String?
    var isNetwork: Bool { server != nil }
}

/// Fetch mount metadata off the main thread; never traverse a share to build the sidebar.
enum MountedVolumes {
    static func read() -> [MountedLocation] {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeURLForRemountingKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return volumes.compactMap { url in
            guard url.path != "/", let info = try? url.resourceValues(forKeys: keys), info.volumeIsBrowsable != false else { return nil }
            let network = info.volumeIsLocal == false
            // System helper volumes do not belong in the file browser's sidebar.
            guard network || url.path.hasPrefix("/Volumes/") else { return nil }
            let host = info.volumeURLForRemounting?.host?.removingPercentEncoding
            return MountedLocation(url: url, name: info.volumeName ?? url.lastPathComponent, server: network ? (host ?? "Network share") : nil)
        }.sorted { a, b in
            if a.isNetwork != b.isNetwork { return a.isNetwork }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

@MainActor
final class ServerConnection {
    private var request: AsyncRequestID?
    private var completion: ((Result<[URL], Error>) -> Void)?
    var isConnecting: Bool { request != nil }
    func connect(_ url: URL, completion: @escaping (Result<[URL], Error>) -> Void) {
        cancel()
        self.completion = completion
        let options = NSMutableDictionary()
        options[kNAUIOptionKey] = kNAUIOptionAllowUI
        let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, options, nil, &request, .main) { [weak self] status, _, points in
            guard let self else { return }
            self.request = nil
            let done = self.completion; self.completion = nil
            if status == 0 {
                let paths = (points as? [String]) ?? []
                if paths.isEmpty { done?(.failure(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSLocalizedDescriptionKey: "The server connected but didn't return a shared folder."]))) }
                else { done?(.success(paths.map { URL(fileURLWithPath: $0, isDirectory: true) })) }
            } else {
                done?(.failure(Self.error(status)))
            }
        }
        if status != 0 {
            request = nil; self.completion = nil
            completion(.failure(Self.error(status)))
        }
    }
    func cancel() {
        if let request { _ = NetFSMountURLCancel(request) }
        request = nil; completion = nil
    }
    static func error(_ status: Int32) -> NSError {
        if status == -128 { return NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError) }
        return NSError(domain: status > 0 ? NSPOSIXErrorDomain : NSOSStatusErrorDomain, code: Int(status))
    }
}

final class DiscoveredServer: NSObject {
    let service: NetService
    init(_ service: NetService) { self.service = service }
    var title: String { service.name }
}

/// Bonjour runs only while the connection sheet is open, not in the background forever.
final class ServerDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    var onUpdate: (([DiscoveredServer]) -> Void)?
    var onResolved: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    private var browsers: [NetServiceBrowser] = []
    private var servers: [DiscoveredServer] = []
    func start() {
        stop()
        for type in ["_smb._tcp.", "_afpovertcp._tcp."] {
            let browser = NetServiceBrowser(); browser.delegate = self
            browsers.append(browser); browser.searchForServices(ofType: type, inDomain: "local.")
        }
    }
    func stop() {
        browsers.forEach { $0.stop(); $0.delegate = nil }; browsers.removeAll()
        servers.forEach { $0.service.stop(); $0.service.delegate = nil }; servers.removeAll()
    }
    deinit { stop() }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        servers.append(DiscoveredServer(service)); publish()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        servers.removeAll { $0.service == service }; publish()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        onError?("Discovery is unavailable. You can still enter a server address above.")
    }
    private func publish() { onUpdate?(servers.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) }
    func resolve(_ server: DiscoveredServer) {
        server.service.delegate = self; server.service.resolve(withTimeout: 6)
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let host = sender.hostName else { return }
        var parts = URLComponents(); parts.scheme = sender.type == "_smb._tcp." ? "smb" : "afp"
        parts.host = host.hasSuffix(".") ? String(host.dropLast()) : host
        if sender.port > 0 { parts.port = sender.port }
        if let url = parts.url { onResolved?(url) }
    }
    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        onError?("Couldn't resolve \(sender.name). Enter its IP address or hostname above.")
    }
}

@MainActor
final class ConnectServerController: NSWindowController {
    let address = RetroTextField()
    private let nearby = NSPopUpButton()
    private let status = Retro.label("Choose a nearby server, or enter its address.", size: 11, color: .muted)
    private let discovery = ServerDiscovery()
    private let connection = ServerConnection()
    private var servers: [DiscoveredServer] = []
    private lazy var connectButton = RetroButton("Connect", target: self, action: #selector(connect))
    private var activeAddress: URL?
    var onConnected: ((URL) -> Void)?
    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 280), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Connect to Server"; panel.isReleasedWhenClosed = false
        super.init(window: panel)
        let root = Surface(role: .panel); panel.contentView = root
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        root.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(Retro.label("CONNECT TO SERVER", size: 14, bold: true))
        address.placeholderString = "smb://server.local/share"; address.font = Retro.font(12)
        address.target = self; address.action = #selector(connect); address.setAccessibilityLabel("Server address")
        address.stringValue = UserDefaults.standard.string(forKey: "lastServerAddress") ?? ""
        stack.addArrangedSubview(address); address.heightAnchor.constraint(equalToConstant: 28).isActive = true
        nearby.addItem(withTitle: "Looking for nearby servers…"); nearby.font = Retro.font(11)
        nearby.target = self; nearby.action = #selector(selectServer); nearby.setAccessibilityLabel("Nearby file servers")
        stack.addArrangedSubview(nearby)
        status.maximumNumberOfLines = 3; status.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(status)
        let buttons = NSStackView(views: [NSView(), RetroButton("Cancel", target: self, action: #selector(cancel)), connectButton]); buttons.spacing = 8
        stack.addArrangedSubview(buttons)
        for v in [address, nearby, status, buttons] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24), stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 24)])
        connectButton.keyEquivalent = "\r"
        discovery.onUpdate = { [weak self] servers in
            guard let self else { return }; self.servers = servers
            nearby.removeAllItems(); nearby.addItem(withTitle: servers.isEmpty ? "No nearby servers found" : "Choose a nearby server…")
            nearby.addItems(withTitles: servers.map(\.title))
        }
        discovery.onResolved = { [weak self] url in self?.address.stringValue = url.absoluteString; self?.status.stringValue = "Ready to connect. macOS will ask for credentials if needed." }
        discovery.onError = { [weak self] in self?.status.stringValue = $0 }
    }
    required init?(coder: NSCoder) { fatalError() }
    func present(for parent: NSWindow, address initial: String? = nil) {
        guard let window else { return }
        if let initial { address.stringValue = initial }
        window.appearance = NSAppearance(named: AppearanceSettings.shared.theme.isDark ? .darkAqua : .aqua)
        applyThemeRecursively(window.contentView!)
        address.textColor = Retro.ink; address.backgroundColor = Retro.paper
        parent.beginSheet(window); window.makeFirstResponder(address); address.selectText(nil)
        discovery.start()
    }
    @objc private func selectServer() {
        let index = nearby.indexOfSelectedItem - 1
        guard servers.indices.contains(index) else { return }
        status.stringValue = "Resolving \(servers[index].title)…"; discovery.resolve(servers[index])
    }
    @objc func connect() {
        guard !connection.isConnecting else { return }
        do {
            let url = try ServerAddress.parse(address.stringValue); activeAddress = url
            status.stringValue = "Connecting to \(url.host ?? "server")…"; connectButton.isEnabled = false
            address.isEnabled = false; nearby.isEnabled = false
            connection.connect(url) { [weak self] result in
                guard let self else { return }
                connectButton.isEnabled = true; address.isEnabled = true; nearby.isEnabled = true
                switch result {
                case .success(let mounts):
                    UserDefaults.standard.set(ServerAddress.withoutCredentials(url).absoluteString, forKey: "lastServerAddress")
                    closeSheet(); if let first = mounts.first { onConnected?(first) }
                case .failure(let error):
                    if (error as NSError).code == NSUserCancelledError { status.stringValue = "Connection cancelled." }
                    else { status.stringValue = "Couldn't connect. \(error.localizedDescription) Check the address and that the server is available." }
                }
            }
        } catch { status.stringValue = error.localizedDescription }
    }
    @objc func cancel() { connection.cancel(); closeSheet() }
    private func closeSheet() { discovery.stop(); if let window { window.sheetParent?.endSheet(window); window.orderOut(nil) } }
}
