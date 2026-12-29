import Foundation

struct WaveTuning {
    static func legacy(_ mode: String?) -> Double {
        switch mode {
        case "familiar": return 35
        case "discover": return 85
        default: return 60
        }
    }

    static func query(_ genre: String, defaults: UserDefaults = .standard) -> String {
        var words = genre.isEmpty ? [] : [genre]
        let mood = defaults.object(forKey: "wave.mood") as? Double ?? 50
        let energy = defaults.object(forKey: "wave.energy") as? Double ?? 50
        if mood <= 35 { words.append("melancholic") }
        if mood >= 65 { words.append("happy") }
        if energy <= 35 { words.append("chill") }
        if energy >= 65 { words.append("energetic") }
        return words.joined(separator: " ")
    }

    /// what the wave is set to, in a few words
    static func words(genre: String, mood: Double, energy: Double) -> String {
        var words = genre.isEmpty ? [] : [genre.lowercased()]
        if mood <= 35 { words.append("грустное") }
        if mood >= 65 { words.append("весёлое") }
        if energy <= 35 { words.append("спокойное") }
        if energy >= 65 { words.append("с драйвом") }
        let text = words.joined(separator: ", ")
        return text.isEmpty ? "Под твой вкус" : text.prefix(1).uppercased() + text.dropFirst()
    }

    static func familiarCount(_ limit: Int, defaults: UserDefaults = .standard) -> Int {
        let value = defaults.object(forKey: "wave.discovery") as? Double ?? -1
        let percent = value < 0 ? legacy(defaults.string(forKey: "wave.mode")) : min(100, value)
        return Int((Double(limit) * (100 - percent) / 100).rounded())
    }
}
