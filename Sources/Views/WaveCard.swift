import SwiftUI
import UIKit

private struct WaveBackdrop: View {
    @Environment(\.dress) private var dress
    @AppStorage("wave.animate") private var animate = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    var playing: Bool

    var body: some View {
        let moving = playing && visible && animate && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) { tick in
            let time = moving ? tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) : 0
            Canvas { context, size in
                let cols = Int(size.width / 13)
                let rows = Int(size.height / 13)
                let phase = time * Double.pi / 3
                for col in 0..<cols {
                    let x = (size.width - CGFloat(cols * 13)) / 2 + CGFloat(col * 13) + 2
                    let a = Double(col) / Double(max(1, cols)) * 5 + phase
                    let crest = 0.46 + 0.21 * sin(a)
                    let rear = 0.5 + 0.24 * cos(a + phase)
                    for row in 0..<rows {
                        let y = (size.height - CGFloat(rows * 13)) / 2 + CGFloat(row * 13) + 2
                        let v = (Double(row) + 0.5) / Double(max(1, rows))
                        let power = max(0, 1 - abs(v - crest) * 5) + max(0, 1 - abs(v - rear) * 7) * 0.55
                        let alpha = playing ? min(1, 0.15 + power * 0.75) : 0.22
                        let dot = Path(ellipseIn: CGRect(x: x, y: y, width: 9, height: 9))
                        context.fill(dot, with: .color(Theme.accent.opacity(alpha)))
                    }
                }
            }
        }
        .background(Color(white: 0.09))
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .accessibilityHidden(true)
    }
}

struct WaveCard: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            WaveBackdrop(playing: player.isWave && player.isPlaying)
            VStack {
                HStack {
                    Spacer()
                    NavigationLink { WaveOptionsView() } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).background(.black.opacity(0.68), in: Circle())
                    }
                    .accessibilityLabel("Настроить мою волну")
                }
                Spacer()
            }
            .padding(16).foregroundStyle(.white).buttonStyle(.plain)
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            Button {
                if player.isWave && player.current != nil { player.toggle() }
                else { player.startWave() }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Моя волна").font(.system(.largeTitle, design: .rounded).bold()).lineLimit(1).minimumScaleFactor(0.65)
                        Text(waveCaption).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    PlaybackGlyph(playing: player.isWave && player.isPlaying, loading: player.isWave && player.isLoading)
                        .font(.title2.bold()).foregroundStyle(Theme.onAccent).tint(Theme.onAccent)
                        .frame(width: 58, height: 58).background(Theme.accent, in: Circle())
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint(player.isWave && player.isPlaying ? "Приостановить" : "Слушать")
            .padding(18).foregroundStyle(.white).buttonStyle(.plain)
        }
        .frame(height: 208)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var waveCaption: String {
        if player.isWave && player.isLoading { return "Подбираю песни…" }
        if player.isWave, let current = player.current { return current.title }
        return "Персональное радио"
    }
}

struct WaveOptionsView: View {
    @Environment(\.dress) private var dress
    @AppStorage("wave.animate") private var animate = true
    @AppStorage("wave.genre") private var genre = ""
    @AppStorage("wave.mode") private var mode = "balanced"
    @AppStorage("wave.mood") private var mood = 50.0
    @AppStorage("wave.energy") private var energy = 50.0
    @AppStorage("wave.discovery") private var discovery = -1.0

    private func control(_ title: String, _ left: String, _ right: String, _ value: Binding<Double>) -> some View {
        VStack(spacing: 4) {
            HStack { Text(title); Spacer(); Text("\(Int(value.wrappedValue))%").monospacedDigit() }
            Slider(value: value, in: 0...100, step: 5).accessibilityLabel(Text(title))
            HStack { Text(left); Spacer(); Text(right) }.font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }

    var body: some View {
        Form {
            Group {
            WaveBackdrop(playing: true).frame(height: 150).listRowInsets(EdgeInsets())
            Section("Подбор музыки") {
                Picker("Жанр", selection: $genre) {
                    Text("Любой").tag("")
                    ForEach(["Поп", "Рок", "Хип-хоп", "Электроника", "Джаз"], id: \.self) { Text($0).tag($0) }
                }
                control("Настроение", "Грустно", "Весело", $mood)
                control("Энергия", "Спокойно", "Драйв", $energy)
                control("Открытия", "Знакомое", "Новое", Binding(
                    get: { discovery >= 0 ? discovery : WaveTuning.legacy(mode) },
                    set: { discovery = $0 }))
                Button("Сбросить подбор") { mood = 50; energy = 50; discovery = 50; genre = "" }
            }
            Text("Новый подбор начнётся, когда снова нажмёшь «Слушать» на главной.").font(.footnote)
            Section("Оформление") { Toggle("Анимация волны", isOn: $animate) }
            }
            .themedRows()
        }
        .screenBackground()
        .navigationTitle("Моя волна")
    }
}
