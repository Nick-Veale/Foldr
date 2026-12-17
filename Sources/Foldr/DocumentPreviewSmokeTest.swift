import AppKit
import Quartz
import ImageIO
import FoldrCore

@MainActor
func runDocumentPreviewSmokeTest(_ browser: BrowserPaneController) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrDocuments-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { browser.inspector.show([]); try? FileManager.default.removeItem(at: root) }
    let plain = root.appendingPathComponent("notes.txt"), markdown = root.appendingPathComponent("README.md")
    let pdf = root.appendingPathComponent("two-pages.pdf"), binary = root.appendingPathComponent("binary.txt")
    let large = root.appendingPathComponent("large.log"), photo = root.appendingPathComponent("photo.png")
    try Data("Hello café 日本語\nSecond line\n".utf8).write(to: plain)
    try Data("# Field notes\n\nA **bold** thought and *emphasis*.\n\n- First item\n- Second item\n\n```swift\nlet count = 42\n```\n\n[Example](https://example.invalid)".utf8).write(to: markdown)
    try Data([0, 1, 2, 3]).write(to: binary)
    try Data(repeating: 65, count: TextPreview.byteLimit * 2).write(to: large)
    let imageContext = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    imageContext.setFillColor(NSColor.systemTeal.cgColor); imageContext.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
    let imageWriter = CGImageDestinationCreateWithURL(photo as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(imageWriter, imageContext.makeImage()!, nil)
    try check(CGImageDestinationFinalize(imageWriter), "Write image regression fixture")
    var mediaBox = CGRect(x: 0, y: 0, width: 400, height: 520)
    let pdfContext = CGContext(pdf as CFURL, mediaBox: &mediaBox, nil)!
    for color in [NSColor.systemTeal, NSColor.systemOrange] {
        pdfContext.beginPDFPage(nil); pdfContext.setFillColor(NSColor.white.cgColor); pdfContext.fill(mediaBox)
        pdfContext.setFillColor(color.cgColor); pdfContext.fill(CGRect(x: 30, y: 200, width: 340, height: 240)); pdfContext.endPDFPage()
    }
    pdfContext.closePDF()
    try await until("initial browser listing") { !browser.isLoading }
    let originalDirectory = browser.currentDirectory, originalMode = browser.viewMode
    browser.setViewMode(.list, persist: false); browser.navigate(root)
    try await until("document folder listing") { !browser.isLoading && browser.currentDirectory.path == root.path }
    let inspector = browser.inspector
    browser.inspectorSplit.setInspectorHidden(false)
    func show(_ file: URL) throws {
        guard let row = browser.entries.firstIndex(where: { $0.url == file }) else { throw SmokeFailure.failed("Missing document fixture") }
        browser.table.selectRowIndexes([row], byExtendingSelection: false)
    }
    try show(plain)
    try await until("plain text preview") { inspector.hasTextPreview }
    try check(inspector.documentText.textView.string == "Hello café 日本語\nSecond line\n", "Text preview decodes and displays Unicode")
    try check(!inspector.documentText.textView.isEditable && inspector.documentText.textView.isSelectable, "Preview text is selectable and read-only")
    try show(markdown)
    try await until("Markdown preview") { inspector.hasTextPreview && inspector.previewDetail == "Markdown preview" }
    let rendered = inspector.documentText.textView.string
    try check(rendered.contains("Field notes") && rendered.contains("• First item") && rendered.contains("let count = 42"), "Markdown headings, lists, and code render")
    try check(!rendered.contains("# Field") && !rendered.contains("**bold**"), "Markdown syntax is formatted")
    let storage = inspector.documentText.textView.textStorage!
    let titleFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    try check((titleFont?.pointSize ?? 0) > 16, "Heading uses a larger font")
    let originalWidth = browser.inspectorSplit.preferredInspectorWidth
    browser.inspectorSplit.setInspectorWidth(600, persist: false); browser.window?.contentView?.layoutSubtreeIfNeeded()
    try check(inspector.documentText.bounds.width > 400, "Document preview expands with the inspector")
    browser.inspectorSplit.setInspectorWidth(originalWidth, persist: false)
    inspector.applyTheme()
    try check(inspector.documentText.textView.string == rendered, "Theme changes preserve document content")
    try show(pdf)
    try await until("PDF Quick Look preview") { inspector.quickLook?.previewItem?.previewItemURL == pdf }
    try check(!inspector.hasTextPreview && !inspector.hasImagePreview && inspector.quickLook?.autostarts == false, "PDF switches to embedded Quick Look without autoplay")
    browser.inspectorSplit.setInspectorHidden(true)
    try check(inspector.quickLook == nil, "Hiding inspector releases the Quick Look service view")
    browser.inspectorSplit.setInspectorHidden(false)
    try await until("PDF restored after hiding") { inspector.quickLook?.previewItem?.previewItemURL == pdf }
    try show(photo)
    try await until("image after PDF") { inspector.hasImagePreview }
    try check(inspector.quickLook == nil && !inspector.hasTextPreview, "Image selection restores the existing image pipeline")
    try show(plain)
    try await until("text after PDF") { inspector.hasTextPreview }
    try check(inspector.quickLook == nil, "Text selection releases the previous document preview")
    try show(binary)
    try await until("binary fallback") { inspector.previewDetail.contains("unavailable") }
    try check(!inspector.hasTextPreview, "Binary content is not displayed as text")
    try show(large)
    try await until("bounded large text") { inspector.hasTextPreview }
    try check(inspector.documentText.textView.string.count == TextPreview.characterLimit && inspector.previewDetail.contains("beginning"), "Large text is capped and clearly labeled")
    inspector.show([try FileEntry(url: plain), try FileEntry(url: markdown)])
    try check(!inspector.hasTextPreview && inspector.quickLook == nil, "Multiselection clears all document previews")
    browser.inspectorSplit.setInspectorHidden(true)
    try show(plain)
    try await Task.sleep(nanoseconds: 200_000_000)
    try check(!inspector.hasTextPreview && inspector.quickLook == nil, "Hidden inspector does not start document work")
    browser.inspectorSplit.setInspectorHidden(false)
    try await until("text restored") { inspector.hasTextPreview }

    // A slow old read must not block the UI or overwrite a newer selection.
    let loader = DocumentPreviewLoader { url, operation in
        if url == plain { Thread.sleep(forTimeInterval: 0.5) }
        return try? TextPreview.read(url)
    }
    let probe = PreviewPane(documents: loader)
    probe.frame = NSRect(x: 0, y: 0, width: 500, height: 600)
    probe.show([try FileEntry(url: plain)])
    try await Task.sleep(nanoseconds: 150_000_000)
    probe.show([try FileEntry(url: markdown)])
    try await until("new preview overtakes slow read") { probe.hasTextPreview }
    try check(probe.previewedURL == markdown, "New selection wins while old reader is busy")
    try await Task.sleep(nanoseconds: 550_000_000)
    try check(probe.documentText.textView.string.contains("Field notes"), "Cancelled result cannot replace newer preview")
    probe.closePreview()
    browser.setViewMode(originalMode, persist: false); browser.navigate(originalDirectory)
    try await until("restore browser after document checks") { !browser.isLoading }
    print("DOCUMENT PREVIEW UI PASSED: text, formatted Markdown, PDF Quick Look, resizing, themes, hide/show, binary fallback, bounded reads, multiselection, and cancellation")
}
