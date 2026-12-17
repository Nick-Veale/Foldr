import AppKit
import UniformTypeIdentifiers
import FoldrCore

final class PreviewTextDocument {
    let preview: TextPreview
    let markdown: AttributedString?
    init(_ preview: TextPreview, markdown: Bool) {
        self.preview = preview
        self.markdown = markdown ? try? AttributedString(markdown: preview.text, options: .init(interpretedSyntax: .full)) : nil
    }
}

/// Text parsing has its own bounded workers, independent of image decoding.
final class DocumentPreviewLoader {
    static let shared = DocumentPreviewLoader()
    private let workers = OperationQueue()
    private let cache = NSCache<NSString, PreviewTextDocument>()
    private let read: (URL, Operation) -> TextPreview?
    init(read: ((URL, Operation) -> TextPreview?)? = nil) {
        self.read = read ?? { url, operation in try? TextPreview.read(url, isCancelled: { operation.isCancelled }) }
        workers.maxConcurrentOperationCount = 2; workers.qualityOfService = .userInitiated
        cache.totalCostLimit = 8 * 1024 * 1024; cache.countLimit = 24
    }
    static func isMarkdown(_ entry: FileEntry) -> Bool { ["md", "markdown", "mdown"].contains(entry.url.pathExtension.lowercased()) }
    static func isText(_ entry: FileEntry) -> Bool {
        guard !entry.isDirectory, !entry.isImage else { return false }
        let ext = entry.url.pathExtension.lowercased()
        if ["rtf", "rtfd", "pdf"].contains(ext) { return false }
        if ext.isEmpty || isMarkdown(entry) { return true }
        let extensions: Set<String> = ["txt", "text", "log", "csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "ini", "cfg", "conf", "env", "swift", "rs", "py", "js", "jsx", "ts", "tsx", "css", "html", "htm", "xml", "svg", "sh", "zsh", "bash", "fish", "c", "h", "cpp", "hpp", "m", "mm", "java", "kt", "go", "rb", "php", "sql", "diff", "patch"]
        return extensions.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .plainText) == true || UTType(filenameExtension: ext)?.conforms(to: .sourceCode) == true
    }
    func request(_ entry: FileEntry, completion: @escaping (PreviewTextDocument?) -> Void) -> ThumbnailPipeline.Ticket {
        let key = "\(entry.url.path)|\(entry.size)|\(entry.modified?.timeIntervalSince1970 ?? 0)" as NSString
        if let document = cache.object(forKey: key) { completion(document); return ThumbnailPipeline.Ticket {} }
        let operation = BlockOperation(), read = self.read
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let document = autoreleasepool { () -> PreviewTextDocument? in
                guard let preview = read(entry.url, operation), !operation.isCancelled else { return nil }
                return PreviewTextDocument(preview, markdown: Self.isMarkdown(entry))
            }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, !operation.isCancelled else { return }
                if let document { self.cache.setObject(document, forKey: key, cost: max(1, document.preview.text.utf8.count * 8)) }
                completion(document)
            }
        }
        workers.addOperation(operation)
        return ThumbnailPipeline.Ticket { operation.cancel() }
    }
}

final class DocumentTextView: NSScrollView, Themeable {
    let textView = NSTextView(frame: .zero)
    private var document: PreviewTextDocument?
    override init(frame: NSRect) {
        super.init(frame: frame)
        hasVerticalScroller = true; autohidesScrollers = true; borderType = .noBorder
        textView.isEditable = false; textView.isSelectable = true; textView.isRichText = true
        textView.isVerticallyResizable = true; textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]; textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.minSize = .zero; textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityLabel("Document preview")
        documentView = textView
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ document: PreviewTextDocument?) {
        self.document = document; applyTheme()
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
    func applyTheme() {
        backgroundColor = Retro.paper; textView.backgroundColor = Retro.paper
        textView.selectedTextAttributes = [.backgroundColor: Retro.color(.selection), .foregroundColor: Retro.color(.selectionText)]
        guard let document else { textView.string = ""; return }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: Retro.ink]
        let rendered = document.markdown.map(Self.renderMarkdown) ?? NSAttributedString(string: document.preview.text, attributes: attributes)
        textView.textStorage?.setAttributedString(rendered)
    }
    private static func renderMarkdown(_ markdown: AttributedString) -> NSAttributedString {
        let output = NSMutableAttributedString(string: "")
        var lastBlock: Int?
        for run in markdown.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first?.identity
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 3; paragraph.paragraphSpacing = 8
            var size: CGFloat = 13, bold = false, code = false, prefix = ""
            for component in components {
                switch component.kind {
                case .header(let level): size = CGFloat(max(14, 25 - level * 3)); bold = true
                case .codeBlock: code = true
                case .blockQuote: paragraph.headIndent = 12; paragraph.firstLineHeadIndent = 12
                case .listItem(let ordinal):
                    let ordered = components.contains { $0.kind == .orderedList }
                    prefix = ordered ? "\(ordinal). " : "• "
                    paragraph.headIndent = 16
                default: break
                }
            }
            let inline = run.inlinePresentationIntent ?? []
            code = code || inline.contains(.code); bold = bold || inline.contains(.stronglyEmphasized)
            var font = code ? NSFont.monospacedSystemFont(ofSize: 12, weight: bold ? .bold : .regular) : NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            if inline.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Retro.ink, .paragraphStyle: paragraph]
            if code { attributes[.backgroundColor] = Retro.panel }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            // No web view, scripts, remote images, or automatically followed links.
            if run.link != nil { attributes[.foregroundColor] = Retro.color(.accent); attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if block != lastBlock {
                if output.length > 0 { output.append(NSAttributedString(string: "\n\n", attributes: attributes)) }
                if !prefix.isEmpty { output.append(NSAttributedString(string: prefix, attributes: attributes)) }
                lastBlock = block
            }
            output.append(NSAttributedString(string: String(markdown[run.range].characters), attributes: attributes))
        }
        return output
    }
}
