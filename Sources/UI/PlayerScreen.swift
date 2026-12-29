import AVKit
import SwiftUI

/// The song on the whole screen: its cover, its words or what plays next.
struct PlayerScreen: View {
    private enum Pane { case cover, words, queue }

    @State private var player = Player.shared
    @State private var router = Router.shared
    @State private var pane: Pane
    @State private var desk = LyricsDesk()
    @State private var beats = BeatMap()
    /// grows when the listener changes the words by hand
    @State private var ownWords = 0
    @State private var swipe: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    init(words: Bool = false, queue: Bool = false) { _pane = State(initialValue: words ? .words : queue ? .queue : .cover) }

    private struct Wanted: Equatable {
        let id: String?
        let shown: Bool
        let own: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let track = player.current {
                stage(track)
                Scrubber().padding(.top, 10)
                transport.padding(.top, 4)
                bottomBar.padding(.top, 14)
            } else {
                EmptyNote(icon: "music.note", title: "Ничего не играет").frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Haze(url: player.current?.thumbnailURL, moving: lively) }
        .overlay(alignment: .top) { Toast() }
        .sheet(item: $router.sheet) { $0.page.dressed() }
        .task(id: Wanted(id: player.current?.id, shown: pane == .words, own: ownWords)) {
            guard pane == .words, let track = player.current else { return }
            await desk.load(track, length: player.length)
        }
        .onChange(of: player.length) { desk.fit(length: player.length) }
        // a stream or YouTube's page gives no file to hear ahead: no beats there
        .task(id: player.file) {
            beats = BeatMap()
            guard let file = player.file else { return }
            let found = await Task.detached(priority: .utility) { BeatMap.read(file) }.value
            if !Task.isCancelled { beats = found }
        }
    }

    // MARK: top

    private var topBar: some View {
        HStack {
            IconButton(icon: "chevron.down", name: "Свернуть") { router.playerOpen = false }
            Spacer()
            if player.isWave { Text("Моя волна").font(.subheadline.weight(.semibold)) }
            Spacer()
            if let track = player.current {
                Menu { menu(track) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Ещё")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, -12)
        .padding(.top, 6)
    }

    @ViewBuilder private func menu(_ track: Track) -> some View {
        SongMoreMenu(track: track)
        Divider()
        Button { router.sheet = .equalizer } label: { Label("Эквалайзер", systemImage: "slider.vertical.3") }
        Menu {
            if player.sleepAt != nil || player.sleepAfterTrack {
                Button(role: .destructive) { player.cancelSleep() } label: { Label("Выключить таймер", systemImage: "xmark") }
            }
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                Button("Через \(minutes) мин") { player.sleep(minutes: minutes) }
            }
            Button("Когда закончится песня") { player.sleepAtTrackEnd() }
        } label: {
            if let at = player.sleepAt {
                Label("Таймер сна: до \(at.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz.fill")
            } else {
                Label(player.sleepAfterTrack ? "Таймер сна: до конца песни" : "Таймер сна", systemImage: "moon.zzz")
            }
        }
    }

    // MARK: the cover, and what stands around it

    /// a song without words shows its cover instead of an empty page
    private var alone: Bool { pane == .words && desk.alone }
    private var large: Bool { pane == .cover || alone }

    private var lively: Bool {
        player.isPlaying && !reduceMotion && phase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// One cover for every pane: it shrinks into the corner over the words or
    /// the queue and grows back from there.
    private func stage(_ track: Track) -> some View {
        GeometryReader { geo in
            let foot: CGFloat = alone ? 118 : 70
            let room = max(0, geo.size.height - foot - 12)
            let side = large ? min(geo.size.width, room) : 56
            ZStack(alignment: .topLeading) {
                if large {
                    VStack(spacing: 4) {
                        titleRow(track, big: true)
                        if alone { noWords(track) }
                    }
                    .frame(width: geo.size.width, height: foot, alignment: .bottom)
                    .offset(y: geo.size.height - foot)
                    .transition(.opacity)
                } else {
                    VStack(spacing: 0) {
                        titleRow(track, big: false).frame(height: 56).padding(.leading, 68).padding(.vertical, 12)
                        if pane == .queue { QueuePane() } else { words(track) }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .transition(.opacity)
                }
                cover(track, side: side)
                    .frame(width: side, height: side)
                    .offset(x: large ? (geo.size.width - side) / 2 : 0, y: 12 + (large ? (room - side) / 2 : 0))
            }
        }
    }

    private func cover(_ track: Track, side: CGFloat) -> some View {
        let radius: CGFloat = large ? 22 : 10
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !lively || beats.beats.isEmpty)) { _ in
            let at = lively ? player.clock : -1
            Cover(url: track.thumbnailURL, size: nil, radius: radius)
                .id(track.id)
                .transition(.opacity)
                .background { Halo(ages: beats.ages(at: at), side: side, radius: radius) }
                .scaleEffect(1 + 0.016 * beats.kick(at: at))
        }
        .animation(.easeInOut(duration: 0.25), value: track.id)
        .shadow(color: .black.opacity(large ? 0.35 : 0), radius: 26, y: 14)
        .scaleEffect(reduceMotion || !large || player.isPlaying || player.isLoading ? 1 : 0.88)
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
        .offset(x: swipe)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(swipe) / 40))
        .contentShape(Rectangle())
        .onTapGesture { if !large { show(.cover) } }
        .gesture(DragGesture(minimumDistance: 16)
            .onChanged { drag in
                if abs(drag.translation.width) > abs(drag.translation.height) { swipe = drag.translation.width }
            }
            .onEnded { _ in
                if swipe < -90 { Haptic.firm(); player.next() } else if swipe > 90 { Haptic.firm(); player.previous() }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { swipe = 0 }
            }, including: large ? .all : .subviews)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Обложка")
        .accessibilityAction { show(.cover) }
    }

    private func show(_ next: Pane) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.45, dampingFraction: 0.86)) {
            pane = pane == next ? .cover : next
        }
    }

    private func titleRow(_ track: Track, big: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                if track.isYouTube { router.open(.artist(id: track.artistId, name: LyricsService.mainArtist(track.artist))) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(big ? .title2.weight(.bold) : .headline).foregroundStyle(Theme.ink)
                    Text(track.artist).font(big ? .title3 : .subheadline).foregroundStyle(Theme.muted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(Press())
            .accessibilityHint(track.isYouTube ? "Открыть исполнителя" : "")
            LikeButton(track: track)
        }
    }

    // MARK: words

    @ViewBuilder private func words(_ track: Track) -> some View {
        if desk.loading || desk.lyrics == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Ищу текст")
        } else {
            VStack(spacing: 0) {
                if desk.lines.isEmpty {
                    ScrollView {
                        Text(desk.lyrics?.plain ?? "").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                    }
                } else {
                    LyricLines(lines: desk.lines, sung: desk.sung, shift: LyricsNotes.shared.shift(track.id), beats: beats).id(track.id)
                }
                wordsBar(track)
            }
        }
    }

    /// under the words: when they are out of time, or not the right ones
    private func wordsBar(_ track: Track) -> some View {
        let notes = LyricsNotes.shared
        let shift = notes.shift(track.id)
        return HStack(spacing: 0) {
            if !desk.lines.isEmpty {
                IconButton(icon: "gobackward", name: "Текст раньше", size: 15) { notes.move(track.id, by: -0.25) }
                Text(shift == 0 ? "вовремя" : "\(String(format: "%+.2f", shift)) с").monospacedDigit().foregroundStyle(Theme.muted)
                IconButton(icon: "goforward", name: "Текст позже", size: 15) { notes.move(track.id, by: 0.25) }
            }
            Spacer(minLength: 0)
            Menu {
                Button { paste(track) } label: { Label("Вставить свой текст", systemImage: "doc.on.clipboard") }
                Link(destination: Self.search(track)) { Label("Найти в браузере", systemImage: "safari") }
                if desk.lyrics?.own == true {
                    Button(role: .destructive) { keep(track, nil) } label: { Label("Удалить свой текст", systemImage: "trash") }
                }
            } label: { Text("Другой текст").frame(minHeight: 44).contentShape(Rectangle()) }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Theme.ink)
    }

    private func noWords(_ track: Track) -> some View {
        HStack(spacing: 16) {
            Text(desk.loading ? "Ищу текст…" : "Текста нет").foregroundStyle(Theme.muted)
            Button("Вставить свой") { paste(track) }.frame(minHeight: 44)
            Link("Найти", destination: Self.search(track)).frame(minHeight: 44)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func paste(_ track: Track) { keep(track, UIPasteboard.general.string ?? "") }

    private func keep(_ track: Track, _ text: String?) {
        do {
            try LyricsNotes.shared.setOwn(track.id, text)
            ownWords += 1
        } catch { player.message = error.localizedDescription }
    }

    private static func search(_ track: Track) -> URL {
        var page = URLComponents(string: "https://www.google.com/search")!
        page.queryItems = [URLQueryItem(name: "q", value: "\(track.artist) \(track.title) текст песни")]
        return page.url!
    }

    // MARK: controls

    private var transport: some View {
        HStack {
            Spacer()
            IconButton(icon: "backward.fill", name: "Предыдущая", size: 30) { player.previous() }
            Spacer()
            Button { Haptic.firm(); player.toggle() } label: {
                PlayGlyph(playing: player.isPlaying, loading: player.isLoading)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .tint(Theme.onAccent)
                    .frame(width: 78, height: 78)
                    .background(Theme.accent, in: Circle())
            }
            .buttonStyle(Press())
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Играть")
            Spacer()
            IconButton(icon: "forward.fill", name: "Следующая", size: 30) { player.next() }
            Spacer()
        }
        .foregroundStyle(Theme.ink)
    }

    private var bottomBar: some View {
        HStack {
            paneButton(.words, "quote.bubble", "Текст")
            Spacer()
            AirPlay().frame(width: 44, height: 44).accessibilityLabel("Куда играть")
            Spacer()
            paneButton(.queue, "list.bullet", "Очередь")
        }
        .padding(.horizontal, 28)
    }

    private func paneButton(_ which: Pane, _ icon: String, _ name: String) -> some View {
        let on = pane == which
        return Button { Haptic.select(); show(which) } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                .frame(width: 52, height: 44)
                .background(on ? Theme.accent : .clear, in: Capsule())
        }
        .buttonStyle(Press())
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct LikeButton: View {
    let track: Track

    var body: some View {
        let liked = LibraryStore.shared.isLiked(track)
        Button { Haptic.firm(); LibraryStore.shared.toggleLike(track) } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(liked ? Theme.accent : Theme.ink)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: liked)
                .frame(width: 48, height: 48)
        }
        .buttonStyle(Press())
        .accessibilityLabel(liked ? "Убрать из любимых" : "В любимые")
    }
}

/// The song's colours behind the player, slowly wandering while it plays.
private struct Haze: View {
    let url: URL?
    let moving: Bool
    @State private var image: UIImage?
    @State private var away = false

    var body: some View {
        ZStack {
            Theme.background
            if let image {
                GeometryReader { geo in
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.25)
                        .offset(x: away ? 30 : -30, y: away ? -36 : 36)
                }
                .opacity(0.55)
                .id(image)
                .transition(.opacity)
            }
            LinearGradient(colors: [Theme.background.opacity(0.1), Theme.background.opacity(0.9)], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .ignoresSafeArea()
        .task(id: url) {
            guard let url else { image = nil; return }
            let found = await Covers.haze(url)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.6)) { image = found } }
        }
        .onChange(of: moving, initial: true) {
            withAnimation(moving ? .easeInOut(duration: 16).repeatForever(autoreverses: true) : .easeOut(duration: 1.5)) { away = moving }
        }
    }
}

/// drag anywhere on the line to move through the song
private struct Scrubber: View {
    @State private var player = Player.shared
    @State private var held: Double?
    @State private var from: Double = 0

    var body: some View {
        let length = player.length
        let value = held ?? min(player.position, length > 0 ? length : player.position)
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.ink.opacity(0.18))
                    Rectangle().fill(held == nil ? Theme.ink.opacity(0.85) : Theme.accent)
                        .frame(width: geo.size.width * (length > 0 ? min(1, value / length) : 0))
                }
                .frame(height: held == nil ? 7 : 14)
                .clipShape(Capsule())
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                // it moves from where it stands, so a touch does not throw the song away
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard length > 0, geo.size.width > 0 else { return }
                        if held == nil { Haptic.select(); held = player.position; from = player.position }
                        held = min(length, max(0, from + drag.translation.width / geo.size.width * length))
                    }
                    .onEnded { drag in
                        if abs(drag.translation.width) < 4, geo.size.width > 0, length > 0 {
                            player.seek(to: min(1, max(0, drag.location.x / geo.size.width)) * length)
                        } else if let held { player.seek(to: held) }
                        held = nil
                    })
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: held == nil)
            }
            .frame(height: 26)
            HStack {
                Text(Track.clock(value))
                Spacer()
                if let note { Text(note) }
                Spacer()
                Text("-" + Track.clock(max(0, length - value)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.muted)
        }
        .disabled(length <= 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Место в песне")
        .accessibilityValue("\(Track.clock(value)) из \(Track.clock(length))")
        .accessibilityAdjustableAction { direction in
            player.seek(to: min(length, max(0, player.position + (direction == .increment ? 15 : -15))))
        }
    }

    private var note: String? {
        if player.ad { return "реклама" }
        return player.kind == .page ? "через YouTube" : nil
    }
}

/// what plays next: hold and drag to move, swipe to remove
private struct QueuePane: View {
    @State private var player = Player.shared
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        let next = player.upcoming
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Дальше").font(.headline).foregroundStyle(Theme.ink)
                    if !next.isEmpty { Text([songsText(next.count), ListeningTools.duration(next)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer()
                mode(player.repeatMode == .one ? "repeat.1" : "repeat", player.repeatMode != .off, repeatName) { player.cycleRepeat() }
                mode("infinity", player.autoContinue, player.autoContinue ? "Похожие после очереди: да" : "Похожие после очереди: нет") {
                    player.autoContinue.toggle()
                }
                Menu {
                    Button { name = ""; naming = true } label: { Label("Сохранить как плейлист", systemImage: "text.badge.plus") }
                    Button(role: .destructive) { player.clearUpcoming() } label: { Label("Очистить", systemImage: "trash") }.disabled(next.isEmpty)
                } label: { Image(systemName: "ellipsis").frame(width: 40, height: 40).contentShape(Rectangle()) }
                .accessibilityLabel("Очередь: ещё")
            }
            .foregroundStyle(Theme.ink)
            List {
                ForEach(Array(next.enumerated()), id: \.element.id) { offset, track in
                    SongRow(track: track, menu: false) { player.jump(to: player.index + 1 + offset) }
                        .listRowInsets(EdgeInsets(top: 7, leading: 0, bottom: 7, trailing: 0))
                }
                .onDelete { player.removeUpcoming(at: $0) }
                .onMove { player.moveUpcoming(from: $0, to: $1) }
                if next.isEmpty {
                    Text(player.autoContinue ? "Дальше будут похожие песни" : "Это последняя песня").foregroundStyle(Theme.muted).plainRow()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .alert("Новый плейлист", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                let songs = ListeningTools.unique([player.current].compactMap { $0 } + player.upcoming)
                LibraryStore.shared.createPlaylist(name, tracks: songs)
                player.message = "Сохранено: \(songsText(songs.count))"
            }
        }
    }

    private func mode(_ icon: String, _ on: Bool, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.select(); action() } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(on ? Theme.accent : Theme.muted).frame(width: 40, height: 40)
        }
        .buttonStyle(Press())
        .accessibilityLabel(name)
    }

    private var repeatName: String {
        switch player.repeatMode {
        case .off: return "Повтор выключен"
        case .all: return "Повтор очереди"
        case .one: return "Повтор песни"
        }
    }
}

/// iOS's own list of speakers and headphones
private struct AirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = UIColor(Theme.ink)
        view.activeTintColor = UIColor(Theme.accent)
    }
}
