import ImageIO
import SwiftUI
import UIKit

/// The chosen look. Everything on the screen reads its colours through `Theme`,
/// and SwiftUI redraws what used them when they change.
@Observable
final class Wardrobe {
    static let shared = Wardrobe()

    private(set) var look: ReadyLook?
    private(set) var cat = "classic"
    private(set) var mode = "dark"
    private(set) var accentHex: UInt32 = 0xf0a640
    /// the accent of the playing cover, while the listener wants it
    var coverAccent: UInt32?
    var fromCover = UserDefaults.standard.bool(forKey: "accent.fromCover") {
        didSet { UserDefaults.standard.set(fromCover, forKey: "accent.fromCover") }
    }

    init() { reload() }

    var shownAccent: UInt32 { fromCover ? coverAccent ?? accentHex : accentHex }

    func wear(_ look: ReadyLook) {
        look.wear()
        reload()
    }

    func pick(cat: String) {
        ReadyLook.pick(cat: cat)
        reload()
    }

    func reload() {
        let defaults = UserDefaults.standard
        look = ReadyLook.current()
        cat = ReadyLook.cat()
        mode = defaults.string(forKey: "appearance") ?? "dark"
        let colour = Theme.color(defaults.string(forKey: "accent") ?? "amber", custom: defaults.string(forKey: "accent.custom") ?? "#f0a640")
        accentHex = Theme.hex(colour).flatMap { UInt32($0.dropFirst(), radix: 16) } ?? 0xf0a640
    }

    var scheme: ColorScheme? {
        switch mode {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }
}

enum Theme {
    static var accent: Color { color(Wardrobe.shared.shownAccent) }
    static func accent(towards other: UInt32, by part: Double) -> Color {
        let own = Wardrobe.shared.shownAccent
        let parts = [16, 8, 0].map { shift -> Double in
            let a = Double((own >> UInt32(shift)) & 255), b = Double((other >> UInt32(shift)) & 255)
            return (a + (b - a) * part) / 255
        }
        return Color(red: parts[0], green: parts[1], blue: parts[2])
    }
    /// text and signs on the accent: black, or white where the accent is too dark for it
    static var onAccent: Color { light(Wardrobe.shared.shownAccent) > 0.179 ? .black : .white }
    static var background: Color { worn(0) ?? plainBackground }
    static var surface: Color { worn(1) ?? plainSurface }
    static var ink: Color { worn(2) ?? plainInk }
    static var muted: Color { worn(3) ?? plainMuted }

    private static func worn(_ part: Int) -> Color? { (Wardrobe.shared.look?.own?[part]).map { color($0) } }

    private static let plainBackground = dynamic(dark: (0.047, 0.043, 0.039), light: (0.976, 0.965, 0.949))
    private static let plainSurface = dynamic(dark: (0.106, 0.100, 0.092), light: (0.925, 0.910, 0.890))
    private static let plainInk = dynamic(dark: (0.953, 0.945, 0.933), light: (0.098, 0.090, 0.082))
    private static let plainMuted = dynamic(dark: (0.953, 0.945, 0.933), light: (0.098, 0.090, 0.082), alpha: 0.6)

    /// relative luminance, 0…1
    static func light(_ rgb: UInt32) -> Double {
        let parts = [16, 8, 0].map { shift -> Double in
            let v = Double((rgb >> UInt32(shift)) & 255) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }

    static let accents: [(id: String, name: String, color: Color)] = [
        ("amber", "Янтарь", color(0xf0a640)),
        ("red", "Красный", color(0xef4f5a)),
        ("pink", "Розовый", color(0xee6aa7)),
        ("violet", "Фиолетовый", color(0x9d7bf5)),
        ("blue", "Синий", color(0x4f8ef7)),
        ("teal", "Бирюзовый", color(0x2fbfa8)),
        ("green", "Зелёный", color(0x6cc35a)),
    ]

    static func accentID(_ id: String) -> String {
        ["coral": "red", "rose": "pink", "sky": "blue", "mint": "teal"][id] ?? id
    }

    static func color(_ id: String, custom: String) -> Color {
        if id == "custom", let rgb = UInt32(custom.dropFirst(), radix: 16) { return color(rgb) }
        return accents.first(where: { $0.id == accentID(id) })?.color ?? accents[0].color
    }

    static func hex(_ color: Color) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        let rgb = [red, green, blue].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", rgb[0], rgb[1], rgb[2])
    }

    static func color(_ rgb: UInt32) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255,
              green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    static func accentFromArtwork(_ url: URL) async -> UInt32? {
        let bytes: Data
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            bytes = data
        } else {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
            else { return nil }
            bytes = data
        }
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 24
              ] as CFDictionary)
        else { return nil }
        let width = thumbnail.width
        let height = thumbnail.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let sampled = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(thumbnail, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard sampled else { return nil }
        var buckets: [Int: (weight: Double, rgb: [Double])] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] >= 240 {
            let rgb = pixels[index..<(index + 3)].map { Double($0) / 255 }
            let high = rgb.max() ?? 0, low = rgb.min() ?? 0
            let chroma = high - low
            guard chroma > 0.19 else { continue }
            let key = rgb.reduce(0) { $0 * 4 + Int(min(3, $1 * 4)) }
            let previous = buckets[key] ?? (0, [0, 0, 0])
            let weighted = zip(previous.rgb, rgb).map { $0.0 + $0.1 * chroma }
            buckets[key] = (previous.weight + chroma, weighted)
        }
        guard let best = buckets.values.max(by: { $0.weight < $1.weight }),
              best.weight > Double(width * height) * 0.025 else { return nil }
        return best.rgb.reduce(0) { result, channel in
            (result << 8) | UInt32(((channel / best.weight * 0.74 + 0.13) * 255).rounded())
        }
    }

    private static func dynamic(dark: (Double, Double, Double), light: (Double, Double, Double), alpha: Double = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: alpha)
        })
    }
}
