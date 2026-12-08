import AppKit
import ImageIO
import UniformTypeIdentifiers

// Original, deterministic demo artwork. No images or metadata are read from disk.
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let fm = FileManager.default
let studio = root.appendingPathComponent("Studio", isDirectory: true)
let studies = studio.appendingPathComponent("Field Studies", isDirectory: true)
for directory in ["Desktop", "Documents", "Downloads", "Pictures", "Studio/Exports", "Studio/Archive", "Studio/Field Studies"] {
    try fm.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
}
let date = ISO8601DateFormatter().date(from: "2026-01-12T10:30:00Z")!
func color(_ value: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
}
func artwork(_ index: Int) -> CGImage {
    let palettes: [[UInt32]] = [
        [0xE7DCC1, 0xD89768, 0xB2C1AC, 0x6F8D88, 0x334E53],
        [0xCFD9D0, 0xEDC886, 0x8DA598, 0x577B79, 0x294E57],
        [0xEBD8B7, 0xC26D48, 0xD4AB77, 0xA97958, 0x715345],
        [0xD3DCD2, 0xEAC79C, 0x9BB5A5, 0x668C7D, 0x345B50],
        [0xDDD6E4, 0xE4AD98, 0xADA8BA, 0x797C9D, 0x4C5675],
        [0xD9DFD2, 0xDAAF74, 0xB3B89B, 0x8D9A77, 0x566C58],
        [0xCBD4DD, 0xE6C8A3, 0x91AAB7, 0x617F96, 0x3A566C],
        [0xE4D2BD, 0xD6875F, 0xCCAC8A, 0xA17D65, 0x654C43]
    ]
    let p = palettes[index % palettes.count]
    let context = CGContext(data: nil, width: 1440, height: 960, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    func shape(_ points: [CGPoint], _ fill: UInt32) {
        context.setFillColor(color(fill)); context.beginPath(); context.addLines(between: points); context.closePath(); context.fillPath()
    }
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    context.setFillColor(color(p[0])); context.fill(CGRect(x: 0, y: 0, width: 1440, height: 960))
    context.setFillColor(color(p[1])); context.fillEllipse(in: CGRect(x: 960 - CGFloat(index % 3) * 260, y: 660, width: 160, height: 160))
    shape([pt(0, 0), pt(0, 440), pt(220, 580), pt(420, 480), pt(740, 740), pt(1050, 460), pt(1250, 570), pt(1440, 420), pt(1440, 0)], p[2])
    if index % 3 == 0 {
        shape([pt(610, 635), pt(740, 740), pt(870, 626), pt(770, 650), pt(735, 620), pt(690, 660)], 0xF6F1E2)
    }
    shape([pt(0, 0), pt(0, 340), pt(180, 370), pt(380, 310), pt(660, 450), pt(940, 350), pt(1170, 440), pt(1440, 360), pt(1440, 0)], p[3])
    context.setFillColor(color(p[2])); context.fill(CGRect(x: 0, y: 0, width: 1440, height: 250))
    context.setStrokeColor(color(p[0])); context.setLineWidth(3)
    for row in 0..<9 {
        let y = CGFloat(32 + row * 24), x = CGFloat((row * 167 + index * 87) % 850)
        context.move(to: pt(x, y)); context.addLine(to: pt(x + 180 + CGFloat(row % 3) * 60, y)); context.strokePath()
    }
    shape([pt(0, 0), pt(0, 290), pt(150, 240), pt(300, 210), pt(460, 80), pt(720, 0)], p[4])
    shape([pt(1100, 0), pt(1210, 180), pt(1330, 270), pt(1440, 290), pt(1440, 0)], p[4])
    if index % 2 == 1 {
        for n in 0..<6 {
            let x = CGFloat(40 + n * 43), base = CGFloat(245 - n * 5), height = CGFloat(110 + (n % 3) * 26)
            shape([pt(x, base), pt(x + 35, base + height), pt(x + 70, base)], p[4])
        }
    }
    return context.makeImage()!
}
func encode(_ image: CGImage, to url: URL, type: UTType) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { fatalError("Image encoder unavailable") }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write demo image") }
}
let names = ["Alpine Morning", "Coastal Light", "Desert Evening", "Forest Lake", "Lavender Peaks", "Quiet Valley", "Silver Shore", "Warm Horizons"]
for (index, name) in names.enumerated() {
    let image = artwork(index)
    let ext = index.isMultiple(of: 2) ? "HIF" : "JPG"
    try encode(image, to: studies.appendingPathComponent(name + "." + ext), type: ext == "HIF" ? .heic : .jpeg)
    let jpeg = NSMutableData()
    let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write preview") }
    // Minimal RAF fixture with a valid embedded JPEG; not a camera RAW exposure.
    var header = Data(repeating: 0, count: 128)
    header.replaceSubrange(0..<16, with: "FUJIFILMCCD-RAW ".utf8)
    for (offset, value) in [(84, 128), (88, jpeg.length)] {
        for byte in 0..<4 { header[offset + byte] = UInt8(truncatingIfNeeded: value >> (8 * (3 - byte))) }
    }
    try (header + (jpeg as Data)).write(to: studies.appendingPathComponent(name + ".RAF"))
}
try encode(artwork(1), to: studio.appendingPathComponent("Coastal Study.jpg"), type: .jpeg)
for (index, name) in ["01 - Coast.jpg", "02 - Forest.jpg", "03 - Mountains.jpg"].enumerated() {
    try encode(artwork(index + 1), to: studio.appendingPathComponent("Exports/" + name), type: .jpeg)
}
try Data("Three original illustrations, ready to share.\n".utf8).write(to: studio.appendingPathComponent("Exports/Export Notes.txt"))
let documents = [
    "Project Notes.md": "# Field Studies\n\nEight landscapes in a quieter palette.\nOriginal illustrations generated for the Foldr demo.\n",
    "Palette.txt": "Parchment  E7DCC1\nTerracotta D89768\nSage       B2C1AC\nSlate      334E53\n",
    "Shot List.csv": "Scene,Format,Status\nAlpine Morning,HIF,Ready\nCoastal Light,JPG,Ready\nForest Lake,JPG,Ready\n",
    "Read Me.txt": "This workspace contains generated demo artwork only.\nNo personal photos or external assets are used.\n",
    "Session Plan.md": "# Session plan\n\n- Review the collection\n- Pick a cover\n- Export the final selection\n"
]
for (name, text) in documents { try Data(text.utf8).write(to: studio.appendingPathComponent(name)) }
if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
    for case let url as URL in enumerator { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
}
print("Created original demo illustrations and documents at \(root.path)")
