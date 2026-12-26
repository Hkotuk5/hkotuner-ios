import SwiftUI
import UIKit
import ImageIO

@main
struct HkotunerApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var appDelegate
    @StateObject private var player = Player.shared
    @StateObject private var library = LibraryStore.shared
    @StateObject private var account = YTAccount.shared
    @StateObject private var sync = DeviceSync.shared
    @AppStorage("accent") private var accent = "amber"
    @AppStorage("accent.custom") private var customAccent = "#f0a640"
    @AppStorage("accent.fromCover") private var accentFromCover = false
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("look") private var look = ""
    @AppStorage("cat") private var cat = ""
    @State private var artworkAccent: (url: URL, hex: UInt32)?
    @Environment(\.scenePhase) private var phase

    private struct SyncActivity: Equatable {
        let phase: ScenePhase
        let username: String?
    }

    init() { _ = AudioQuality.monitor }

    var body: some Scene {
        WindowGroup {
            let _ = Theme.show(accentHex)
            RootView()
                .environmentObject(player)
                .environmentObject(library)
                .environmentObject(account)
                .preferredColorScheme(scheme)
                .tint(activeAccent)
                .accentColor(activeAccent)
                .environment(\.dress, "\(look) \(cat) \(appearance) \(accentHex)")
                .task(id: accentFromCover ? player.current?.thumbnailURL : nil) {
                    guard accentFromCover, let url = player.current?.thumbnailURL,
                          let hex = await Theme.accentFromArtwork(url), !Task.isCancelled else { return }
                    artworkAccent = (url, hex)
                }
                .task {
                    library.autoBackupIfDue()
                    await ClientConfigStore.shared.refresh()
                    await Updates.shared.checkIfDue()
                }
                .task(id: SyncActivity(phase: phase, username: sync.onlineUsername)) {
                    guard phase == .active else { return }
                    sync.schedule()
                    if sync.onlineUsername != nil {
                        await sync.followOnlineEvents()
                        return
                    }
                    while !Task.isCancelled {
                        await sync.sync()
                        do { try await Task.sleep(nanoseconds: 25_000_000_000) }
                        catch { return }
                    }
                }
                .onReceive(library.sharedChanges) { _ in sync.onlineChanged() }
                .onReceive(StatsStore.shared.listeningChanges) { _ in sync.onlineChanged() }
                .onChange(of: phase) { now in
                    if now == .background {
                        player.saveSession()
                        StatsStore.shared.save()
                    } else if now == .active {
                        player.refreshWebPlaybackState()
                    }
                }
        }
        .backgroundTask(.appRefresh(DeviceSync.refreshID)) {
            await DeviceSync.shared.schedule()
            await DeviceSync.shared.sync()
        }
    }

    private var scheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    private var activeAccent: Color { Theme.color(accentHex) }

    private var accentHex: UInt32 {
        if accentFromCover, let value = artworkAccent, value.url == player.current?.thumbnailURL {
            return value.hex
        }
        return Theme.hex(Theme.color(accent, custom: customAccent)).flatMap { UInt32($0.dropFirst(), radix: 16) } ?? 0xf0a640
    }
}

enum Theme {
    /// the chosen accent, from the environment (`.tint` / `.accentColor` at the root)
    static var accent: Color { Color.accentColor }

    /// the accent being shown, set at the root before the views are drawn
    private(set) static var accentHex: UInt32 = 0xf0a640
    static func show(_ accent: UInt32) { accentHex = accent }
    /// text and signs on the accent: black, or white where the accent is too dark for it
    static var onAccent: Color { light(accentHex) > 0.179 ? .black : .white }

    static var background: Color { worn(0) ?? plainBackground }
    static var surface: Color { worn(1) ?? plainSurface }
    static var ink: Color { worn(2) ?? plainInk }
    static var muted: Color { worn(3) ?? plainMuted }

    /// a colour of the ready-made theme, if it has its own
    private static func worn(_ part: Int) -> Color? { (ReadyLook.current()?.own?[part]).map { color($0) } }

    private static let plainBackground = dynamic(dark: (0.047, 0.043, 0.039), light: (0.976, 0.965, 0.949))
    private static let plainSurface = dynamic(dark: (0.106, 0.100, 0.092), light: (0.925, 0.910, 0.890))
    private static let plainInk = dynamic(dark: (0.953, 0.945, 0.933), light: (0.098, 0.090, 0.082))
    private static let plainMuted = dynamic(dark: (0.953, 0.945, 0.933), light: (0.098, 0.090, 0.082), alpha: 0.55)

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
