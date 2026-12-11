import Foundation

enum StorageGroup: String, CaseIterable, Identifiable {
    case songs = "Скачанные песни"
    case backups = "Резервные копии"
    case cache = "Кэш прослушивания"
    var id: Self { self }
}

struct StorageInventory {
    struct Item {
        let url: URL
        let bytes: Int64
    }

    var items: [StorageGroup: [Item]] = [:]

    static func scan(offline: URL, packages: [URL], backups: URL, temporary: URL, cache: URL) throws -> Self {
        let fm = FileManager.default
        func children(_ dir: URL) throws -> [URL] {
            guard fm.fileExists(atPath: dir.path) else { return [] }
            return try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        }
        func regular(_ url: URL) throws -> Bool {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        func size(_ url: URL) throws -> Int64 {
            let v = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey])
            if v.isSymbolicLink == true { return 0 }
            if v.isDirectory == true {
                let contents = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                return try contents.reduce(0) { try $0 + size($1) }
            }
            return Int64(v.fileSize ?? 0)
        }
        let songs = try children(offline).filter {
            try LocalFiles.extensions.contains($0.pathExtension.lowercased()) && regular($0)
        }
        let copies = try (children(backups) + children(temporary)).filter {
            try $0.lastPathComponent.range(of: #"^hkotuner-iphone-[0-9]{4}-[0-9]{2}-[0-9]{2}\.json$"#,
                                            options: .regularExpression) != nil && regular($0)
        }
        let cached = try children(cache).filter { try $0.pathExtension == "m4a" && regular($0) }
        var result = Self()
        let groups: [StorageGroup: [URL]] = [.songs: songs + packages, .backups: copies, .cache: cached]
        for (group, urls) in groups {
            result.items[group] = try Set(urls.map(\.standardizedFileURL)).compactMap { url in
                guard fm.fileExists(atPath: url.path) else { return nil }
                return Item(url: url, bytes: try size(url))
            }
        }
        return result
    }
}
