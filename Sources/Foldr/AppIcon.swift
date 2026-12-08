import AppKit

/// A fixed brand palette keeps Foldr recognizable in launchers across app themes.
private enum FoldrBrand {
    static let icons = NSCache<NSNumber, NSImage>()
    static let cream = NSColor(srgbRed: 234 / 255, green: 216 / 255, blue: 173 / 255, alpha: 1)
    static let ink = NSColor(srgbRed: 48 / 255, green: 44 / 255, blue: 40 / 255, alpha: 1)
    static let fold = NSColor(srgbRed: 179 / 255, green: 109 / 255, blue: 64 / 255, alpha: 1)
}

func makeAppIcon(size: CGFloat = 1024) -> NSImage {
    let key = NSNumber(value: Double(size))
    if let cached = FoldrBrand.icons.object(forKey: key) { return cached }
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform(); transform.scale(by: size / 64); transform.concat()
        FoldrBrand.cream.setFill()
        NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 60, height: 60), xRadius: 14, yRadius: 14).fill()
        func polygon(_ points: [(CGFloat, CGFloat)], color: NSColor) {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { path.line(to: NSPoint(x: point.0, y: point.1)) }
            path.close(); color.setFill(); path.fill()
        }
        polygon([(18,13),(39,13),(49,23),(30,23),(30,30),(44,30),(44,40),(30,40),(30,51),(18,51)], color: FoldrBrand.ink)
        polygon([(39,13),(39,23),(49,23)], color: FoldrBrand.fold)
        return true
    }
    image.isTemplate = false
    FoldrBrand.icons.setObject(image, forKey: key)
    return image
}
