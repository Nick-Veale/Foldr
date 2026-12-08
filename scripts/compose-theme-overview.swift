import AppKit
import ImageIO
import UniformTypeIdentifiers

// These are real window captures; this script only lays them out and labels them.
let themes: [(id: String, title: String)] = [
    ("cream", "Cream"),
    ("vintageMacintosh", "Vintage Macintosh"),
    ("windows95", "Windows 95"),
    ("windowsXP", "Windows XP (Luna)"),
    ("macOSAqua", "Mac OS X (Aqua)"),
    ("macOSBrushedMetal", "Mac OS X (Brushed Metal)"),
    ("gruvboxLight", "Gruvbox Light"),
    ("gruvboxDark", "Gruvbox Dark"),
    ("everforest", "Everforest"),
    ("ayuMirage", "Ayu Mirage"),
    ("catppuccinMocha", "Catppuccin Mocha"),
    ("catppuccinLatte", "Catppuccin Latte")
]
if CommandLine.arguments.dropFirst() == ["--list"] {
    for theme in themes { print(theme.id) }
    exit(0)
}
guard CommandLine.arguments.count == 3 else {
    fputs("Usage: compose-theme-overview <capture-directory> <output.png>\n", stderr)
    exit(1)
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let captures: [CGImage] = themes.map { theme in
    let file = directory.appendingPathComponent(theme.id + ".png")
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width >= 1000 else {
        fputs("Missing or undersized window capture: \(file.path)\n", stderr); exit(1)
    }
    return image
}
guard captures.allSatisfy({ $0.width == captures[0].width && $0.height == captures[0].height }) else {
    fputs("All window captures must have the same dimensions.\n", stderr); exit(1)
}

let columns = 3, rows = (themes.count + columns - 1) / columns
let margin: CGFloat = 60, gap: CGFloat = 36, cardWidth: CGFloat = 1000
let labelHeight: CGFloat = 92, headerHeight: CGFloat = 208, footerHeight: CGFloat = 82
let imageHeight = cardWidth * CGFloat(captures[0].height) / CGFloat(captures[0].width)
let cardHeight = labelHeight + imageHeight
let width = 2 * margin + CGFloat(columns) * cardWidth + CGFloat(columns - 1) * gap
let height = headerHeight + CGFloat(rows) * cardHeight + CGFloat(rows - 1) * gap + footerHeight

guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(ceil(height)),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
    let context = NSGraphicsContext(bitmapImageRep: bitmap) else { fatalError("Could not allocate overview") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
let transform = NSAffineTransform(); transform.translateX(by: 0, yBy: height); transform.scaleX(by: 1, yBy: -1); transform.concat()

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let ink = color(0x302C28), muted = color(0x72685D)
color(0xF0EBE2).setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill()
func label(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
    // Text uses an explicitly flipped graphics context, matching the layout.
    NSGraphicsContext.saveGraphicsState()
    let flipped = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    NSGraphicsContext.current = flipped
    (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    NSGraphicsContext.restoreGraphicsState()
}
label("FOLDR / APPEARANCE", at: NSPoint(x: margin, y: 34), font: .monospacedSystemFont(ofSize: 24, weight: .semibold), color: muted)
label("Twelve themes, one Foldr", at: NSPoint(x: margin - 2, y: 70), font: .systemFont(ofSize: 68, weight: .bold), color: ink)
label("The same workspace in every palette. CRT intensity: 18%.", at: NSPoint(x: margin, y: 154), font: .systemFont(ofSize: 28, weight: .regular), color: muted)

for (index, theme) in themes.enumerated() {
    let x = margin + CGFloat(index % columns) * (cardWidth + gap)
    let y = headerHeight + CGFloat(index / columns) * (cardHeight + gap)
    let card = NSRect(x: x, y: y, width: cardWidth, height: cardHeight)
    color(0xFAF7F1).setFill(); NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
    label(String(format: "%02d", index + 1), at: NSPoint(x: x + 26, y: y + 29),
        font: .monospacedSystemFont(ofSize: 26, weight: .medium), color: muted)
    label(theme.title, at: NSPoint(x: x + 86, y: y + 23), font: .systemFont(ofSize: 40, weight: .semibold), color: ink)
    let imageRect = NSRect(x: x, y: y + labelHeight, width: cardWidth, height: imageHeight)
    // Quartz images use a bottom-left origin; flip locally within the top-down
    // page so the captured windows keep their original orientation.
    context.cgContext.saveGState()
    context.cgContext.translateBy(x: imageRect.minX, y: imageRect.maxY)
    context.cgContext.scaleBy(x: 1, y: -1)
    context.cgContext.interpolationQuality = .high
    context.cgContext.draw(captures[index], in: CGRect(origin: .zero, size: imageRect.size))
    context.cgContext.restoreGState()
}
label("Actual Foldr windows · Original demo artwork and sample files only", at: NSPoint(x: margin, y: height - 49),
    font: .systemFont(ofSize: 25, weight: .regular), color: muted)
NSGraphicsContext.restoreGraphicsState()
guard let data = bitmap.representation(using: .png, properties: [:]) else { fatalError("Could not encode overview") }
let fullOutput = output.deletingLastPathComponent()
    .appendingPathComponent(output.deletingPathExtension().lastPathComponent + "-full.png")
try data.write(to: fullOutput, options: .atomic)
// Keep the inline README image light; link to the full-size sheet for detail.
let source = CGImageSourceCreateWithData(data as CFData, nil)!
let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceCreateThumbnailWithTransform: true]
guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let previewData = NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:]) else {
    fatalError("Could not encode README preview")
}
try previewData.write(to: output, options: .atomic)
print("Composed \(themes.count) themes at \(bitmap.pixelsWide) × \(bitmap.pixelsHigh): \(fullOutput.path)")
print("README preview: \(output.path)")
