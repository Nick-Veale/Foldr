import AppKit

enum ThemeRole { case ink, paper, panel, muted, line, accent, selection, selectionText, highlight, titleBackground, titleText }

enum AppTheme: String, CaseIterable {
    case cream, vintageMacintosh, windows95, gruvboxLight, gruvboxDark, everforest, ayuMirage, catppuccinMocha, catppuccinLatte
    var title: String {
        switch self {
        case .cream: return "Cream"
        case .vintageMacintosh: return "Vintage Macintosh"
        case .windows95: return "Windows 95"
        case .gruvboxLight: return "Gruvbox Light"
        case .gruvboxDark: return "Gruvbox Dark"
        case .everforest: return "Everforest"
        case .ayuMirage: return "Ayu Mirage"
        case .catppuccinMocha: return "Catppuccin Mocha"
        case .catppuccinLatte: return "Catppuccin Latte"
        }
    }
    var isDark: Bool { [.gruvboxDark, .everforest, .ayuMirage, .catppuccinMocha].contains(self) }
    var palette: ThemePalette {
        switch self {
        case .cream: return .init(paper: 0xF1E3C4, panel: 0xDFCEAA, ink: 0x41372B, muted: 0x77664D, line: 0xB09B75, accent: 0x815137, selection: 0x6D513B, selectionText: 0xFFF0D0, highlight: 0xFFF1D4)
        case .vintageMacintosh: return .init(paper: 0xF4F1E8, panel: 0xD9D7CF, ink: 0x20201D, muted: 0x62625B, line: 0x92928A, accent: 0x20201D, selection: 0x20201D, selectionText: 0xF4F1E8, highlight: 0xFFFFF7)
        case .windows95: return .init(paper: 0xFFFFFF, panel: 0xC0C0C0, ink: 0x000000, muted: 0x555555, line: 0x808080, accent: 0x000080, selection: 0x000080, selectionText: 0xFFFFFF, highlight: 0xFFFFFF, titleBackground: 0x000080, titleText: 0xFFFFFF)
        case .gruvboxLight: return .init(paper: 0xFBF1C7, panel: 0xEBDBB2, ink: 0x3C3836, muted: 0x7C6F64, line: 0xBDAE93, accent: 0xAF3A03, selection: 0x665C54, selectionText: 0xFBF1C7, highlight: 0xFFF5D6)
        case .gruvboxDark: return .init(paper: 0x282828, panel: 0x3C3836, ink: 0xEBDBB2, muted: 0xBDAE93, line: 0x665C54, accent: 0xFABD2F, selection: 0xD79921, selectionText: 0x282828, highlight: 0x504945)
        case .everforest: return .init(paper: 0x2D353B, panel: 0x343F44, ink: 0xD3C6AA, muted: 0x9DA9A0, line: 0x56635F, accent: 0xA7C080, selection: 0xA7C080, selectionText: 0x232A2E, highlight: 0x475258)
        case .ayuMirage: return .init(paper: 0x242936, panel: 0x1F2430, ink: 0xCCCAC2, muted: 0x8A9199, line: 0x484E5D, accent: 0xFFCC66, selection: 0xFFCC66, selectionText: 0x242936, highlight: 0x3A4252)
        case .catppuccinMocha: return .init(paper: 0x1E1E2E, panel: 0x181825, ink: 0xCDD6F4, muted: 0xA6ADC8, line: 0x585B70, accent: 0xCBA6F7, selection: 0xCBA6F7, selectionText: 0x1E1E2E, highlight: 0x45475A)
        case .catppuccinLatte: return .init(paper: 0xEFF1F5, panel: 0xE6E9EF, ink: 0x4C4F69, muted: 0x6C6F85, line: 0xACB0BE, accent: 0x8839EF, selection: 0x8839EF, selectionText: 0xEFF1F5, highlight: 0xFFFFFF)
        }
    }
}

struct ThemePalette {
    let paper: UInt32, panel: UInt32, ink: UInt32, muted: UInt32, line: UInt32, accent: UInt32, selection: UInt32, selectionText: UInt32, highlight: UInt32
    var titleBackground: UInt32? = nil
    var titleText: UInt32? = nil
    func color(_ role: ThemeRole) -> NSColor {
        let hex: UInt32
        switch role {
        case .ink: hex = ink
        case .paper: hex = paper
        case .panel: hex = panel
        case .muted: hex = muted
        case .line: hex = line
        case .accent: hex = accent
        case .selection: hex = selection
        case .selectionText: hex = selectionText
        case .highlight: hex = highlight
        case .titleBackground: hex = titleBackground ?? panel
        case .titleText: hex = titleText ?? ink
        }
        return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

final class AppearanceSettings {
    static let changed = Notification.Name("FoldrAppearanceChanged")
    static let shared = AppearanceSettings()
    private let defaults: UserDefaults
    private(set) var theme: AppTheme
    private(set) var crtIntensity: Double
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AppTheme(rawValue: defaults.string(forKey: "appearance.theme") ?? "") ?? .cream
        crtIntensity = min(1, max(0, defaults.object(forKey: "appearance.crt") as? Double ?? 0.35))
    }
    func setTheme(_ theme: AppTheme, persist: Bool = true) {
        guard self.theme != theme else { return }
        self.theme = theme
        if persist { defaults.set(theme.rawValue, forKey: "appearance.theme") }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
    func setCRT(_ intensity: Double, persist: Bool = true) {
        let intensity = intensity.isFinite ? min(1, max(0, intensity)) : 0
        guard crtIntensity != intensity else { return }
        crtIntensity = intensity
        if persist { defaults.set(intensity, forKey: "appearance.crt") }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}

protocol Themeable { func applyTheme() }

final class ThemeLabel: NSTextField, Themeable {
    var role = ThemeRole.ink
    func applyTheme() { textColor = Retro.color(role); needsDisplay = true }
}

func applyThemeRecursively(_ view: NSView) {
    (view as? Themeable)?.applyTheme()
    if let scroll = view as? NSScrollView {
        scroll.backgroundColor = Retro.paper; scroll.contentView.backgroundColor = Retro.paper
    }
    view.needsDisplay = true
    for child in view.subviews { applyThemeRecursively(child) }
}

/// A cached, transparent compositor layer. No timer, animation, or input interception.
final class CRTOverlay: NSView {
    var intensity: Double = 0 { didSet { isHidden = intensity == 0; needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        guard intensity > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2
        NSColor.black.withAlphaComponent(0.23 * intensity).setFill()
        for y in stride(from: CGFloat(0), to: bounds.height, by: 3) {
            NSRect(x: 0, y: y, width: bounds.width, height: 1 / scale).fill()
        }
        // A faint phosphor grille and edge shading complete the glass-screen effect.
        NSColor.black.withAlphaComponent(0.045 * intensity).setFill()
        for x in stride(from: CGFloat(0), to: bounds.width, by: 3) {
            NSRect(x: x, y: 0, width: 1 / scale, height: bounds.height).fill()
        }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = hypot(bounds.width, bounds.height) / 2
        // Keep the vignette softer than the scanlines at every slider setting.
        NSGradient(starting: .clear, ending: NSColor.black.withAlphaComponent(0.20 * intensity))?.draw(fromCenter: center, radius: min(bounds.width, bounds.height) * 0.24, toCenter: center, radius: radius, options: [.drawsAfterEndingLocation])
    }
}

final class AppearanceViewController: NSViewController {
    let picker = NSPopUpButton()
    let slider = NSSlider(value: 35, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let amount = Retro.label("", size: 11)
    override func loadView() {
        view = Surface(role: .panel); view.frame = NSRect(x: 0, y: 0, width: 330, height: 220)
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        view.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(Retro.label("MAKE YOURSELF AT HOME", size: 10, bold: true, color: .muted))
        picker.addItems(withTitles: AppTheme.allCases.map(\.title)); picker.font = Retro.font(12)
        picker.target = self; picker.action = #selector(themeChanged)
        picker.setAccessibilityLabel("Color theme")
        stack.addArrangedSubview(picker)
        let heading = NSStackView(views: [Retro.label("CRT intensity", bold: true), NSView(), amount])
        stack.addArrangedSubview(heading)
        slider.target = self; slider.action = #selector(crtChanged); slider.isContinuous = true
        slider.setAccessibilityLabel("CRT effect intensity, zero disables the effect")
        stack.addArrangedSubview(slider)
        let hint = Retro.label("Off ←                  → Full nostalgia", size: 10, color: .muted)
        stack.addArrangedSubview(hint)
        let note = Retro.label("Themes and CRT strength are remembered.", size: 10, color: .muted)
        stack.addArrangedSubview(note)
        for v in [picker, heading, slider, hint, note] { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20), stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20)])
        sync()
    }
    func sync() {
        let settings = AppearanceSettings.shared
        picker.selectItem(at: AppTheme.allCases.firstIndex(of: settings.theme) ?? 0)
        slider.doubleValue = settings.crtIntensity * 100
        amount.stringValue = slider.integerValue == 0 ? "Off" : "\(slider.integerValue)%"
        view.appearance = NSAppearance(named: settings.theme.isDark ? .darkAqua : .aqua)
        applyThemeRecursively(view)
    }
    @objc func themeChanged() {
        guard AppTheme.allCases.indices.contains(picker.indexOfSelectedItem) else { return }
        AppearanceSettings.shared.setTheme(AppTheme.allCases[picker.indexOfSelectedItem]); sync()
    }
    @objc func crtChanged() { AppearanceSettings.shared.setCRT(slider.doubleValue / 100); amount.stringValue = slider.integerValue == 0 ? "Off" : "\(slider.integerValue)%" }
}
