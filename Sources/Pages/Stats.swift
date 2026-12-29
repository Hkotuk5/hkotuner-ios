import Charts
import SwiftUI

struct StatsPage: View {
    @State private var resetting = false

    var body: some View {
        let stats = StatsStore.shared
        List {
            if stats.isEmpty {
                EmptyNote(icon: "chart.bar", title: "Пока нечего считать", text: "Послушай пару песен, и здесь появятся минуты и любимое.")
            } else {
                numbers(stats).plainRow()
                week(stats).plainRow()
                songs("Этот год", stats.topTracks(year: Calendar.current.component(.year, from: Date()), limit: 5))
                artists(stats.topArtists(6))
                songs("Чаще всего", stats.topTracks(10).map { ($0.track, $0.plays) })
            }
        }
        .listStyle(.plain)
        .page("Статистика")
        .toolbar { if !stats.isEmpty { Button("Сбросить") { resetting = true } } }
        .confirmationDialog("Сбросить статистику этого iPhone?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Сбросить", role: .destructive) { stats.reset() }
        }
    }

    private func numbers(_ stats: StatsStore) -> some View {
        let total = stats.total
        return Grid(horizontalSpacing: 20, verticalSpacing: 18) {
            GridRow { number("Сегодня", listenedText(stats.seconds(lastDays: 1))); number("За неделю", listenedText(stats.seconds(lastDays: 7))) }
            GridRow { number("За месяц", listenedText(stats.seconds(lastDays: 30))); number("Дней подряд", "\(stats.streak())") }
            GridRow { number("Всего", listenedText(total.seconds)); number("Прослушиваний", "\(total.plays)") }
        }
        .padding(.vertical, 8)
    }

    private func number(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func week(_ stats: StatsStore) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Неделя")
            Chart(stats.week(), id: \.day) { item in
                BarMark(x: .value("День", item.day, unit: .day), y: .value("Минуты", item.seconds / 60), width: .ratio(0.6))
                    .foregroundStyle(Theme.accent.opacity(Calendar.current.isDateInToday(item.day) ? 1 : 0.45))
                    .cornerRadius(5)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true).foregroundStyle(Theme.muted) } }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(Theme.ink.opacity(0.12)); AxisValueLabel().foregroundStyle(Theme.muted) } }
            .frame(height: 160)
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private func songs(_ title: String, _ top: [(track: Track, plays: Int)]) -> some View {
        if !top.isEmpty {
            SectionTitle(title: title).padding(.top, 14).plainRow()
            ForEach(Array(top.enumerated()), id: \.offset) { i, item in
                SongRow(track: item.track, detail: "×\(item.plays)") { Player.shared.play(top.map(\.track), at: i) }
            }
        }
    }

    @ViewBuilder private func artists(_ top: [(name: String, seconds: Double)]) -> some View {
        if !top.isEmpty {
            SectionTitle(title: "Исполнители").padding(.top, 14).plainRow()
            ForEach(top, id: \.name) { artist in
                Button { Haptic.tap(); Router.shared.open(.artist(id: nil, name: artist.name)) } label: {
                    HStack {
                        Text(artist.name).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer()
                        Text(listenedText(artist.seconds)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(RowPress()).plainRow()
            }
        }
    }
}
