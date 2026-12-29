import Foundation
import Network

enum AudioQuality: Int, CaseIterable {
    case economy = 64
    case balanced = 128
    case best = 0

    var title: String {
        switch self {
        case .economy: return "Экономия · 64 кбит/с"
        case .balanced: return "Баланс · 128 кбит/с"
        case .best: return "Лучшее доступное"
        }
    }

    static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "uk.hkot.hkotuner.network"))
        return monitor
    }()

    static var current: Self {
        let path = monitor.currentPath
        let mobile = !path.usesInterfaceType(.wifi) && !path.usesInterfaceType(.wiredEthernet)
        let key = mobile ? "audio.quality.mobile" : "audio.quality.wifi"
        return (UserDefaults.standard.object(forKey: key) as? Int).flatMap(Self.init(rawValue:))
            ?? (mobile ? .economy : .best)
    }
}
