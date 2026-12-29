import Foundation
import Network
import SwiftUI

/// «Без сети»: only what is on the phone is shown as playable and played.
/// It turns on by itself when the network is gone, or by the listener's hand.
@MainActor
@Observable
final class Offline {
    static let shared = Offline()
    nonisolated static let key = "offline"

    var chosen = UserDefaults.standard.bool(forKey: Offline.key) {
        didSet { UserDefaults.standard.set(chosen, forKey: Self.key) }
    }
    private(set) var noNetwork = false
    var on: Bool { chosen || noNetwork }
    @ObservationIgnored private var losing: Task<Void, Never>?

    private init() {
        AudioQuality.monitor.pathUpdateHandler = { path in
            let gone = path.status == .unsatisfied
            Task { @MainActor in Offline.shared.changed(gone: gone) }
        }
    }

    /// Wi-Fi giving way to the mobile network is a moment without either
    private func changed(gone: Bool) {
        losing?.cancel()
        guard gone else { noNetwork = false; return }
        losing = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { noNetwork = true }
        }
    }

    func canPlay(_ track: Track) -> Bool { !on || SongLoader.isOnPhone(track) }

    /// everything that plays without a network, downloaded songs first
    func songs(in library: Library) -> [Track] {
        ListeningTools.unique(Downloads.shared.tracks(in: library) + library.local + library.history + library.liked
            + library.playlists.flatMap(\.tracks)).filter(SongLoader.isOnPhone)
    }

    /// the listener asked for no network: nothing goes out
    nonisolated static func check() throws {
        if UserDefaults.standard.bool(forKey: key) { throw HKError("включён режим «Без сети»") }
    }
}
