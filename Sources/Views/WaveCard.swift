import SwiftUI
import UIKit

private struct WaveFilm {
    static let shared = WaveFilm()
    private var frames: [(end: Int, bytes: Range<Int>)] = []
    private var data = Data()

    private init() {
        guard let url = Bundle.main.url(forResource: "wave", withExtension: "hkfilm"),
              let file = try? Data(contentsOf: url, options: .mappedIfSafe),
              file.starts(with: Data("HKMASK1\n".utf8)), file.count >= 16 else { return }
        data = file
        func integer(_ offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | (Int(file[offset + $1]) << ($1 * 8)) }
        }
        var offset = 16
        var time = 0
        while offset + 8 <= file.count {
            let delay = integer(offset)
            let size = integer(offset + 4)
            offset += 8
            guard delay > 0, size > 0, size <= file.count - offset else { break }
            time += delay
            frames.append((time, offset..<offset + size))
            offset += size
        }
    }

    func image(at seconds: Double) -> UIImage? {
        guard let duration = frames.last?.end else { return nil }
        let time = Int(seconds * 1000) % duration
        guard let frame = frames.first(where: { $0.end > time }) else { return nil }
        return UIImage(data: data.subdata(in: frame.bytes))
    }
}

private struct WaveBackdrop: View {
    @AppStorage("wave.animate") private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let paused = !animate || reduceMotion || scenePhase != .active
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { tick in
                if let frame = WaveFilm.shared.image(at: paused ? 0 : tick.date.timeIntervalSinceReferenceDate) {
                    Image(uiImage: frame).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                }
            }
        }
        .background(Color.black)
        .accessibilityHidden(true)
    }
}

struct WaveCard: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            WaveBackdrop()
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .bottom) {
                Button { player.startWave() } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Моя волна").font(.largeTitle.bold())
                        Label(player.isWave && player.isLoading ? "Подбираю…" : "Слушать", systemImage: "play.fill")
                            .font(.subheadline.bold())
                    }
                }
                Spacer()
                NavigationLink { WaveOptionsView() } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).background(.white.opacity(0.17), in: Circle())
                }
                .accessibilityLabel("Настроить мою волну")
            }
            .padding(18).foregroundStyle(.white).buttonStyle(.plain)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}

struct WaveOptionsView: View {
    @AppStorage("wave.animate") private var animate = true
    @AppStorage("wave.genre") private var genre = ""
    @AppStorage("wave.mode") private var mode = "balanced"

    var body: some View {
        Form {
            WaveBackdrop().frame(height: 150).listRowInsets(EdgeInsets())
            Section("Подбор музыки") {
                Picker("Жанр", selection: $genre) {
                    Text("Любой").tag("")
                    ForEach(["Поп", "Рок", "Хип-хоп", "Электроника", "Джаз"], id: \.self) { Text($0).tag($0) }
                }
                Picker("Что включать", selection: $mode) {
                    Text("Больше знакомого").tag("familiar")
                    Text("Баланс").tag("balanced")
                    Text("Больше открытий").tag("discover")
                }
            }
            Text("Новый подбор начнётся, когда снова нажмёшь «Слушать» на главной.").font(.footnote)
            Section("Оформление") { Toggle("Анимация волны", isOn: $animate) }
        }
        .navigationTitle("Моя волна")
    }
}
