import SwiftUI

/// The ready-made themes, the same as crates/hk-app/src/themes.rs. A theme sets
/// the mode and the accent like the person would, and gives the pages their own
/// colours; the accent can be changed on top of it.
struct ReadyLook: Identifiable, Equatable {
    let id: String
    let name: String
    let cat: String
    /// "dark", "light" or "system"
    let mode: String
    let accent: UInt32
    /// page, surface, text, second text; nil where the app's own colours are the theme
    let own: [UInt32]?

    var accentHex: String { String(format: "#%06x", accent) }

    static let all: [ReadyLook] = [
        .init(id: "amber", name: "Янтарь", cat: "classic", mode: "dark", accent: 0xf0a640, own: nil),
        .init(id: "midnight", name: "Полночь", cat: "sleepy", mode: "dark", accent: 0x8fb2ff, own: [0x0b1020, 0x121a30, 0xedf2ff, 0x9ba8cb]),
        .init(id: "cherry", name: "Вишня", cat: "love", mode: "dark", accent: 0xff6b81, own: [0x1a0b10, 0x260f17, 0xfff0f2, 0xcfa0aa]),
        .init(id: "forest", name: "Лес", cat: "cap", mode: "dark", accent: 0x7fd08a, own: [0x0c1611, 0x13211a, 0xedf6f0, 0x9db7a7]),
        .init(id: "cosmos", name: "Космос", cat: "space", mode: "dark", accent: 0xb79cff, own: [0x130f1f, 0x1d172e, 0xf3efff, 0xaba1c9]),
        .init(id: "ink", name: "Чернила", cat: "outline", mode: "dark", accent: 0xffffff, own: [0x000000, 0x0e0e0e, 0xffffff, 0xa3a3a3]),
        .init(id: "vinyl", name: "Винил", cat: "vinyl", mode: "dark", accent: 0xff8a4c, own: [0x142123, 0x1c2d2f, 0xf8efdc, 0xa9b8b3]),
        .init(id: "arcade", name: "Аркада", cat: "pixel", mode: "dark", accent: 0xb8d94a, own: [0x11160c, 0x1a2212, 0xf1f6df, 0xa8b48c]),
        .init(id: "mint", name: "Мята", cat: "wink", mode: "light", accent: 0x0b7359, own: [0xe9f4ef, 0xffffff, 0x10231c, 0x4f6a60]),
        .init(id: "sakura", name: "Сакура", cat: "king", mode: "light", accent: 0xb8326a, own: [0xfaecf1, 0xffffff, 0x2b111c, 0x80596a]),
        .init(id: "sand", name: "Песок", cat: "shades", mode: "light", accent: 0xb8481f, own: [0xf7ede2, 0xffffff, 0x2a1810, 0x7a6151]),
        .init(id: "daynight", name: "День и ночь", cat: "daynight", mode: "system", accent: 0xf0a640, own: nil),
    ]

    static func current(_ defaults: UserDefaults = .standard) -> ReadyLook? {
        let id = defaults.string(forKey: "look") ?? ""
        if id.isEmpty {
            // the app as it comes is the amber theme
            let plain = (defaults.string(forKey: "appearance") ?? "dark") == "dark" && (defaults.string(forKey: "accent") ?? "amber") == "amber"
            return plain ? all[0] : nil
        }
        return all.first { $0.id == id }
    }

    func wear(_ defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: "look")
        defaults.set(mode, forKey: "appearance")
        if own == nil {
            defaults.set("amber", forKey: "accent")
        } else {
            defaults.set(accentHex, forKey: "accent.custom")
            defaults.set("custom", forKey: "accent")
        }
    }

    /// the picked cat, or the theme's
    static func cat(_ defaults: UserDefaults = .standard) -> String {
        let picked = defaults.string(forKey: "cat") ?? ""
        return Cats.names.contains { $0.id == picked } ? picked : current(defaults)?.cat ?? "classic"
    }

    /// the theme's own cat goes on changing with the theme
    static func pick(cat: String, _ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: "cat")
        if Self.cat(defaults) != cat { defaults.set(cat, forKey: "cat") }
    }
}

private struct DressKey: EnvironmentKey { static let defaultValue = "" }

extension EnvironmentValues {
    /// What the colours of `Theme` depend on. They are read outside SwiftUI's
    /// sight, so a view that uses them names this value to be drawn again.
    var dress: String {
        get { self[DressKey.self] }
        set { self[DressKey.self] = newValue }
    }
}
