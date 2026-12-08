import AppKit

/// Static AppKit drawing: no animation, filters, image decoding, or new layers.
enum ThemeChrome {
    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static let xpTitle = NSGradient(colors: [color(0x0649B7), color(0x0864E7), color(0x4294FF)])!
    private static let metal = NSGradient(colors: [color(0xBDBDBD), color(0xD7D7D7), color(0xE7E7E7)])!
    private static let xpButton = NSGradient(starting: color(0xDDD9C7), ending: color(0xFFFEF8))!
    private static let aquaButton = NSGradient(colors: [color(0xCCD6E1), color(0xF4F7FB), .white])!
    private static let metalButton = NSGradient(starting: color(0xBEBEBE), ending: color(0xF8F8F8))!
    private static let pressedButton = NSGradient(colors: [color(0x22589B), color(0x377BD2), color(0x78B5F4)])!
    private static let brushedTexture: NSColor = {
        let image = NSImage(size: NSSize(width: 128, height: 32), flipped: false) { _ in
            // Deterministic short horizontal strokes, tiled and cached once.
            for row in 0..<32 {
                for column in 0..<8 {
                    let light = (row * 13 + column * 7) % 5 < 2
                    (light ? NSColor.white : .black).withAlphaComponent(light ? 0.07 : 0.035).setFill()
                    NSRect(x: CGFloat(column * 16), y: CGFloat(row), width: CGFloat(7 + (row + column) % 9), height: 0.5).fill()
                }
            }
            return true
        }
        return NSColor(patternImage: image)
    }()
    static func drawPanel(in bounds: NSRect, theme: AppTheme) {
        if theme == .macOSBrushedMetal {
            metal.draw(in: bounds, angle: 90)
            brushedTexture.setFill(); bounds.fill(using: .sourceOver)
        } else if theme == .macOSAqua {
            NSColor.white.withAlphaComponent(0.6).setFill()
            for y in stride(from: bounds.minY, to: bounds.maxY, by: 4) {
                NSRect(x: bounds.minX, y: y, width: bounds.width, height: 1).fill(using: .sourceOver)
            }
        }
    }
    static func drawTitle(in bounds: NSRect, theme: AppTheme) {
        if theme == .windowsXP { xpTitle.draw(in: bounds, angle: 90) }
        else { drawPanel(in: bounds, theme: theme) }
        Retro.line.withAlphaComponent(0.5).setFill()
        NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 1).fill()
    }
    static func drawButton(in bounds: NSRect, theme: AppTheme, pressed: Bool, enabled: Bool) {
        let radius: CGFloat = theme == .macOSAqua ? 7 : (theme == .macOSBrushedMetal ? 5 : 3)
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        let gradient = pressed ? pressedButton : (theme == .windowsXP ? xpButton : (theme == .macOSAqua ? aquaButton : metalButton))
        gradient.draw(in: path, angle: 90)
        (pressed ? Retro.color(.accent) : Retro.line).withAlphaComponent(enabled ? 1 : 0.55).setStroke()
        path.lineWidth = 1; path.stroke()
        if !pressed {
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSRect(x: bounds.minX + 3, y: bounds.maxY - 1.5, width: bounds.width - 6, height: 0.5).fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
