import AppKit

enum Retro {
    private static let iconCache = NSCache<NSString, NSImage>()
    static let chromeLineOpacity: CGFloat = 0.25
    static func color(_ role: ThemeRole) -> NSColor { AppearanceSettings.shared.theme.palette.color(role) }
    static var ink: NSColor { color(.ink) }
    static var paper: NSColor { color(.paper) }
    static var panel: NSColor { color(.panel) }
    static var muted: NSColor { color(.muted) }
    static var line: NSColor { color(.line) }
    static func font(_ size: CGFloat = 12, bold: Bool = false) -> NSFont {
        AppearanceSettings.shared.theme.hasMillenniumChrome
            ? .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            : .monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }
    static func label(_ text: String, size: CGFloat = 12, bold: Bool = false, color: ThemeRole = .ink) -> NSTextField {
        let label = ThemeLabel(labelWithString: text)
        label.usesBoldFont = bold
        label.font = font(size, bold: bold); label.role = color; label.applyTheme()
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }
    static func divider() -> NSView { Surface(role: .line) }
    static func icon(_ kind: PixelIcon, size: CGFloat = 24, selected: Bool = false) -> NSImage {
        let key = "\(AppearanceSettings.shared.theme.rawValue)-\(kind)-\(size)-\(selected)" as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let palette = AppearanceSettings.shared.theme.palette
        let ink = palette.color(selected ? .selectionText : .ink)
        let paper = palette.color(selected ? .selection : .paper), panel = palette.color(selected ? .selection : .panel)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            let transform = NSAffineTransform(); transform.scale(by: size / 32); transform.concat()
            ink.setStroke(); paper.setFill()
            func polygon(_ points: [(CGFloat, CGFloat)], fill: NSColor = paper) {
                let path = NSBezierPath(); path.lineWidth = 1.7
                path.move(to: NSPoint(x: points[0].0, y: points[0].1))
                for p in points.dropFirst() { path.line(to: NSPoint(x: p.0, y: p.1)) }
                path.close(); fill.setFill(); path.fill(); ink.setStroke(); path.stroke()
            }
            func line(_ points: [(CGFloat, CGFloat)]) {
                let path = NSBezierPath(); path.lineWidth = 1.7
                path.move(to: NSPoint(x: points[0].0, y: points[0].1))
                for p in points.dropFirst() { path.line(to: NSPoint(x: p.0, y: p.1)) }; path.stroke()
            }
            switch kind {
            case .music:
                polygon([(12,19),(12,26),(27,29),(27,22)], fill: panel)
                line([(12,19),(12,7)]); line([(27,22),(27,10)])
                ink.setFill()
                NSBezierPath(ovalIn: NSRect(x: 4, y: 3, width: 8, height: 7)).fill()
                NSBezierPath(ovalIn: NSRect(x: 19, y: 6, width: 8, height: 7)).fill()
            case .video:
                polygon([(3,5),(3,27),(29,27),(29,5)], fill: panel)
                for y in [CGFloat(8), 15, 22] {
                    ink.setFill(); NSRect(x: 5, y: y, width: 3, height: 3).fill(); NSRect(x: 24, y: y, width: 3, height: 3).fill()
                }
                polygon([(12,10),(12,22),(21,16)], fill: paper)
            case .briefcase:
                polygon([(11,24),(11,29),(21,29),(21,24)], fill: panel)
                polygon([(3,5),(3,24),(29,24),(29,5)], fill: paper)
                line([(3,16),(29,16)])
                polygon([(13,13),(13,19),(19,19),(19,13)], fill: panel)
            case .archive:
                polygon([(5,4),(5,23),(27,23),(27,4)], fill: panel)
                polygon([(3,23),(3,28),(29,28),(29,23)], fill: paper)
                polygon([(11,14),(11,19),(21,19),(21,14)], fill: paper)
            case .star:
                polygon([(16,29),(20,20),(30,19),(22,12),(25,3),(16,8),(7,3),(10,12),(2,19),(12,20)], fill: panel)
            case .photos:
                polygon([(3,7),(3,24),(10,24),(12,28),(21,28),(23,24),(29,24),(29,7)], fill: panel)
                let lens = NSBezierPath(ovalIn: NSRect(x: 10, y: 10, width: 13, height: 13)); lens.lineWidth = 1.7
                paper.setFill(); lens.fill(); ink.setStroke(); lens.stroke()
                line([(5,21),(8,21)])
            case .list:
                for y in [CGFloat(5), 14, 23] {
                    ink.setFill(); NSRect(x: 4, y: y, width: 5, height: 5).fill()
                    line([(13, y + 2.5), (28, y + 2.5)])
                }
            case .tiles:
                ink.setFill()
                for x in [CGFloat(5), 19] {
                    for y in [CGFloat(5), 19] { NSRect(x: x, y: y, width: 9, height: 9).fill() }
                }
            case .terminal:
                polygon([(3,5),(3,27),(29,27),(29,5)], fill: panel)
                line([(8,20),(13,16),(8,12)]); line([(16,11),(23,11)])
            case .palette:
                polygon([(4,5),(4,27),(28,27),(28,5)], fill: panel)
                for (x,y,role) in [(CGFloat(8),CGFloat(18),ThemeRole.accent),(19,18,.ink),(8,8,.paper),(19,8,.muted)] {
                    palette.color(role).setFill(); NSRect(x: x, y: y, width: 5, height: 5).fill()
                }
            case .network:
                polygon([(10,19),(10,28),(22,28),(22,19)], fill: panel)
                line([(16,19),(16,12)]); line([(5,12),(27,12)])
                for x in [CGFloat(2), CGFloat(13), CGFloat(24)] { polygon([(x,3),(x,10),(x+6,10),(x+6,3)]) }
            case .folder, .newFolder:
                polygon([(3,7),(3,26),(12,26),(15,23),(28,23),(28,7)], fill: selected ? panel : palette.color(.folderBack))
                polygon([(3,7),(3,21),(29,21),(29,7)], fill: selected ? paper : palette.color(.folderFront))
                if kind == .newFolder { line([(12,14),(22,14)]); line([(17,9),(17,19)]) }
            case .file, .image:
                polygon([(7,3),(7,29),(20,29),(26,23),(26,3)])
                line([(20,29),(20,22),(26,22)])
                if kind == .image {
                    polygon([(10,8),(10,18),(23,18),(23,8)], fill: panel)
                    line([(10,9),(15,14),(18,11),(21,14),(23,12)])
                } else { for y in [17,13,9] { line([(11,CGFloat(y)),(22,CGFloat(y))]) } }
            case .disk:
                polygon([(4,5),(4,25),(28,25),(28,5)], fill: panel)
                polygon([(7,16),(7,22),(25,22),(25,16)])
                line([(8,10),(19,10)]); line([(23,10),(25,10)])
            case .home:
                polygon([(6,4),(6,19),(16,28),(26,19),(26,4)])
                line([(2,17),(16,30),(30,17)])
                polygon([(13,4),(13,15),(20,15),(20,4)], fill: panel)
            case .download:
                line([(16,28),(16,11)]); line([(9,18),(16,11),(23,18)])
                line([(5,11),(5,5),(27,5),(27,11)])
            case .desktop:
                polygon([(3,10),(3,28),(29,28),(29,10)], fill: panel)
                polygon([(6,13),(6,25),(26,25),(26,13)])
                line([(16,10),(16,4)]); line([(10,4),(22,4)])
            case .copy:
                polygon([(4,10),(4,29),(20,29),(20,10)], fill: panel)
                polygon([(11,3),(11,22),(27,22),(27,3)])
            case .paste:
                polygon([(6,3),(6,26),(26,26),(26,3)], fill: panel)
                polygon([(10,6),(10,22),(23,22),(23,6)])
                polygon([(12,24),(12,29),(21,29),(21,24)])
            case .rename:
                polygon([(7,5),(10,13),(24,27),(29,22),(15,8)])
                line([(3,3),(27,3)]); line([(10,13),(15,8)])
            case .trash:
                polygon([(8,4),(6,24),(26,24),(24,4)], fill: panel)
                line([(3,26),(29,26)]); line([(12,29),(20,29)])
                line([(12,8),(11,21)]); line([(20,8),(21,21)])
            case .back: line([(21,6),(10,16),(21,26)]); line([(10,16),(28,16)])
            case .forward: line([(11,6),(22,16),(11,26)]); line([(4,16),(22,16)])
            case .up: line([(6,19),(16,29),(26,19)]); line([(16,4),(16,29)])
            case .refresh: line([(25,21),(20,27),(10,27),(4,21),(4,11),(11,5),(21,5),(27,11)]); line([(25,29),(25,21),(17,21)])
            case .eye:
                let outline = NSBezierPath(); outline.lineWidth = 2.6; outline.lineJoinStyle = .round
                outline.move(to: NSPoint(x: 3, y: 16))
                outline.curve(to: NSPoint(x: 16, y: 7), controlPoint1: NSPoint(x: 6.5, y: 10), controlPoint2: NSPoint(x: 11, y: 7))
                outline.curve(to: NSPoint(x: 29, y: 16), controlPoint1: NSPoint(x: 21, y: 7), controlPoint2: NSPoint(x: 25.5, y: 10))
                outline.curve(to: NSPoint(x: 16, y: 25), controlPoint1: NSPoint(x: 25.5, y: 22), controlPoint2: NSPoint(x: 21, y: 25))
                outline.curve(to: NSPoint(x: 3, y: 16), controlPoint1: NSPoint(x: 11, y: 25), controlPoint2: NSPoint(x: 6.5, y: 22))
                outline.close(); ink.setStroke(); outline.stroke()
                ink.setFill(); NSBezierPath(ovalIn: NSRect(x: 11, y: 11, width: 10, height: 10)).fill()
            }
            NSGraphicsContext.restoreGraphicsState(); return true
        }
        image.isTemplate = false
        iconCache.setObject(image, forKey: key)
        return image
    }
    static func iconKind(for entry: FoldrCore.FileEntry) -> PixelIcon {
        entry.isDirectory ? .folder : (entry.isImage ? .image : .file)
    }
}

import FoldrCore
enum PixelIcon { case folder, newFolder, file, image, disk, home, download, desktop, copy, paste, rename, trash, back, forward, up, refresh, eye, palette, network, terminal, list, tiles, photos, music, video, briefcase, archive, star }

class Surface: NSView, Themeable {
    var role: ThemeRole
    init(role: ThemeRole = .panel) { self.role = role; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        Retro.color(role).setFill(); bounds.fill()
        if role == .panel { ThemeChrome.drawPanel(in: bounds, theme: AppearanceSettings.shared.theme) }
    }
    func applyTheme() { needsDisplay = true }
}

final class TitleStripe: Surface {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let theme = AppearanceSettings.shared.theme
        if theme.hasMillenniumChrome { ThemeChrome.drawTitle(in: bounds, theme: theme); return }
        Retro.color(.titleText).withAlphaComponent(Retro.chromeLineOpacity).setStroke()
        if theme == .windows95 { return }
        let lines = NSBezierPath(); lines.lineWidth = 1
        for y in stride(from: floor(bounds.midY) - 7.5, through: floor(bounds.midY) + 7.5, by: 3) {
            lines.move(to: NSPoint(x: 88, y: y)); lines.line(to: NSPoint(x: bounds.width / 2 - 62, y: y))
            lines.move(to: NSPoint(x: bounds.width / 2 + 62, y: y)); lines.line(to: NSPoint(x: bounds.width - 16, y: y))
        }; lines.stroke()
        Retro.ink.withAlphaComponent(Retro.chromeLineOpacity).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

class RetroButton: NSButton {
    var glyph: PixelIcon?
    override var state: NSControl.StateValue { didSet { needsDisplay = true } }
    init(_ title: String, icon: PixelIcon? = nil, target: AnyObject?, action: Selector) {
        self.glyph = icon
        super.init(frame: .zero)
        self.title = title; self.target = target; self.action = action
        isBordered = false; font = Retro.font(11); focusRingType = .none
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { NSSize(width: title.isEmpty ? 34 : max(64, CGFloat(title.count) * 7 + (glyph == nil ? 20 : 39)), height: 30) }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let pressed = isHighlighted || state == .on
        let theme = AppearanceSettings.shared.theme
        if theme.hasMillenniumChrome {
            ThemeChrome.drawButton(in: r, theme: theme, pressed: pressed, enabled: isEnabled)
        } else {
            (pressed ? Retro.color(.selection) : Retro.panel).setFill(); r.fill()
            (isEnabled ? Retro.ink : Retro.line).setStroke(); NSBezierPath(rect: r).stroke()
            (pressed ? Retro.ink : Retro.color(.highlight)).setFill()
            NSRect(x: 1, y: bounds.height - 2, width: bounds.width - 2, height: 1).fill()
            NSRect(x: 1, y: 1, width: 1, height: bounds.height - 2).fill()
        }
        let color = pressed ? Retro.color(.selectionText) : (isEnabled ? Retro.ink : Retro.muted)
        if let glyph {
            let icon = Retro.icon(glyph, size: 20, selected: pressed)
            icon.draw(in: NSRect(x: title.isEmpty ? (bounds.width - 20) / 2 : 8, y: (bounds.height - 20) / 2, width: 20, height: 20), from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.3, respectFlipped: true, hints: nil)
        }
        let attr: [NSAttributedString.Key: Any] = [.font: Retro.font(font?.pointSize ?? 11), .foregroundColor: color]
        let size = (title as NSString).size(withAttributes: attr)
        (title as NSString).draw(at: NSPoint(x: glyph == nil ? (bounds.width-size.width)/2 : 34, y: (bounds.height-size.height)/2), withAttributes: attr)
        if window?.firstResponder === self { color.setStroke(); let p = NSBezierPath(rect: r.insetBy(dx: 3, dy: 3)); p.setLineDash([1,2], count: 2, phase: 0); p.stroke() }
    }
}

final class FileRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) { Retro.color(.selection).setFill(); bounds.fill() }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }
}

final class FileCell: NSTableCellView {
    let label = Retro.label("")
    let iconView = NSImageView()
    init(hasIcon: Bool = false) {
        super.init(frame: .zero)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label); textField = label
        var constraints = [label.centerYAnchor.constraint(equalTo: centerYAnchor), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)]
        if hasIcon {
            addSubview(iconView); imageView = iconView; iconView.translatesAutoresizingMaskIntoConstraints = false
            constraints += [iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10), iconView.centerYAnchor.constraint(equalTo: centerYAnchor), iconView.widthAnchor.constraint(equalToConstant: 23), iconView.heightAnchor.constraint(equalToConstant: 23), label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10)]
        } else { constraints += [label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)] }
        NSLayoutConstraint.activate(constraints)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var backgroundStyle: NSView.BackgroundStyle { didSet {
        (label as? ThemeLabel)?.role = backgroundStyle == .emphasized ? .selectionText : .ink
        (label as? ThemeLabel)?.applyTheme()
    } }
}

final class FileTable: NSTableView {
    var onOpen: (() -> Void)?
    var onRename: (() -> Void)?
    var onPreview: (() -> Void)?
    var onParent: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if event.keyCode == 36 { onRename?(); return }
            if event.keyCode == 49 { onPreview?(); return }
        }
        if event.modifierFlags.contains(.command), event.keyCode == 125 { onOpen?(); return }
        if event.modifierFlags.contains(.command), event.keyCode == 126 { onParent?(); return }
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 && !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        return super.menu(for: event)
    }
}

final class RetroHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        Retro.panel.setFill(); cellFrame.fill()
        Retro.line.setFill(); NSRect(x: cellFrame.maxX-1, y: cellFrame.minY, width: 1, height: cellFrame.height).fill()
        NSRect(x: cellFrame.minX, y: cellFrame.maxY-1, width: cellFrame.width, height: 1).fill()
        (stringValue as NSString).draw(at: NSPoint(x: cellFrame.minX+12, y: cellFrame.minY+7), withAttributes: [.font: Retro.font(10, bold: true), .foregroundColor: Retro.ink])
    }
}

extension NSView {
    func pinEdges(to parent: NSView, inset: CGFloat = 0) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset), trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset), topAnchor.constraint(equalTo: parent.topAnchor, constant: inset), bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset)])
    }
}
