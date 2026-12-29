import MediaPlayer
import UIKit

/// The lock screen, Control Center and the buttons on headphones.
@MainActor
final class LockScreen {
    private var artwork: MPMediaItemArtwork?
    private var artworkFor: String?

    init() { Self.connect() }

    func show(_ track: Track?, position: Double, length: Double, playing: Bool) {
        guard let track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        if artworkFor != track.id { loadArtwork(track) }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: length,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(_ track: Track) {
        artwork = nil
        artworkFor = track.id
        guard let url = track.thumbnailURL else { return }
        Task {
            guard let image = await Covers.load(Covers.large(url), pixels: 800), artworkFor == track.id else { return }
            let made = Self.wrap(image)
            artwork = made
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = made
        }
    }

    /// iOS asks for the picture and calls the buttons off the main thread, so
    /// both are made outside the main actor
    nonisolated private static func wrap(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    nonisolated private static func connect() {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { _ in
                Task { @MainActor in action(Player.shared) }
                return .success
            }
        }
        on(center.playCommand) { if !$0.isPlaying && !$0.isLoading { $0.toggle() } }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        on(center.nextTrackCommand) { $0.next() }
        on(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor in Player.shared.seek(to: target) }
            return .success
        }
    }
}
