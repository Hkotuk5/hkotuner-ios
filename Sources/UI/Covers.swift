import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI

/// Pictures from the internet: decoded small off the main thread, kept in
/// memory and on the disk, so a list scrolls without blinking.
enum Covers {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 80 << 20
        return cache
    }()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 200 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private static func key(_ url: URL, _ pixels: Int) -> NSString { "\(pixels) \(url.absoluteString)" as NSString }

    static func ready(_ url: URL, pixels: Int) -> UIImage? { memory.object(forKey: key(url, pixels)) }

    static func load(_ url: URL, pixels: Int) async -> UIImage? {
        if let image = ready(url, pixels: pixels) { return image }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url,
                cachePolicy: UserDefaults.standard.bool(forKey: Offline.key) ? .returnCacheDataDontLoad : .returnCacheDataElseLoad)),
              (response as? HTTPURLResponse).map({ $0.statusCode == 200 }) ?? true,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as [CFString: Any] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: small)
        memory.setObject(image, forKey: key(url, pixels), cost: small.bytesPerRow * small.height)
        return image
    }

    /// the same picture big enough for the whole screen
    static func large(_ url: URL) -> URL {
        let text = url.absoluteString
            .replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w1000-h1000", options: .regularExpression)
            .replacingOccurrences(of: "-large.jpg", with: "-t500x500.jpg")
        return URL(string: text) ?? url
    }

    /// the picture melted into colours; made once, so the screen does not blur it on every frame
    static func haze(_ url: URL) async -> UIImage? {
        let name = key(url, -1)
        if let image = memory.object(forKey: name) { return image }
        guard let small = await load(url, pixels: 180)?.cgImage else { return nil }
        let picture = CIImage(cgImage: small)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = picture.clampedToExtent()
        blur.radius = 26
        guard let out = blur.outputImage?.cropped(to: picture.extent),
              let made = CIContext().createCGImage(out, from: picture.extent) else { return nil }
        let image = UIImage(cgImage: made)
        memory.setObject(image, forKey: name, cost: made.bytesPerRow * made.height)
        return image
    }
}

/// a cover, or a quiet note while there is none; `size: nil` fills the width as a square
struct Cover: View {
    let url: URL?
    var size: CGFloat? = 48
    var radius: CGFloat = 8
    @State private var loaded: Loaded?

    private struct Loaded {
        let url: URL
        let image: UIImage
    }

    /// few sizes, so the same cover is not kept five times
    private var pixels: Int {
        guard let size, size <= 160 else { return 1000 }
        return size <= 60 ? 180 : 480
    }

    private var image: UIImage? {
        guard let url else { return nil }
        if let loaded, loaded.url == url { return loaded.image }
        return Covers.ready(url, pixels: pixels) ?? Covers.ready(url, pixels: 480) ?? Covers.ready(url, pixels: 180)
    }

    var body: some View {
        Theme.surface
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: (size ?? 180) * 0.34, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
            }
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .task(id: url) {
                guard let url else { return }
                var found: UIImage?
                if pixels == 1000 { found = await Covers.load(Covers.large(url), pixels: pixels) }
                if found == nil { found = await Covers.load(url, pixels: pixels) }
                if let found, !Task.isCancelled { loaded = Loaded(url: url, image: found) }
            }
            .accessibilityHidden(true)
    }
}

/// a playlist's own picture, else four of its covers, else its first one
struct PlaylistCover: View {
    let playlist: Playlist
    var size: CGFloat = 56
    var radius: CGFloat = 10
    @State private var own: UIImage?

    var body: some View {
        Group {
            if let own {
                Image(uiImage: own).resizable().scaledToFill()
            } else {
                let covers = firstCovers
                if covers.count == 4 {
                    LazyVGrid(columns: [GridItem(.fixed(size / 2), spacing: 0), GridItem(.fixed(size / 2), spacing: 0)], spacing: 0) {
                        ForEach(covers, id: \.self) { Cover(url: $0, size: size / 2, radius: 0) }
                    }
                } else {
                    Cover(url: covers.first, size: size, radius: 0)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: "\(playlist.id) \(LibraryStore.shared.coverVersion)") {
            guard let file = LibraryStore.shared.coverURL(playlist.id) else { own = nil; return }
            own = await Task.detached { UIImage(contentsOfFile: file.path)?.preparingForDisplay() }.value
        }
        .accessibilityHidden(true)
    }

    private var firstCovers: [URL] {
        var found: [URL] = []
        for track in playlist.tracks {
            if let url = track.thumbnailURL, !found.contains(url) { found.append(url) }
            if found.count == 4 { break }
        }
        return found
    }
}
