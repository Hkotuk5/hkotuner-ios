import SwiftUI

/// The song on the whole screen: cover (swipe it for the next or previous
/// song), lyrics or the queue in its place, a scrubber and the controls.
struct NowPlayingView: View {
    @Environment(\.dress) private var dress
    enum Pane { case cover, lyrics, queue }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @ObservedObject private var audio = AudioSettings.shared
    @State private var offlineTrack: Track?
    @State private var picking = false
    @State private var pane = Pane.cover
    @State private var showEqualizer = false
    @State private var showArtist = false
    @State private var chooseDevice = false
    @State private var swipe: CGFloat = 0
    @StateObject private var desk = LyricsDesk()
    @ObservedObject private var notes = LyricsNotes.shared
    @State private var ownWords = 0
    @State private var beats = BeatMap()
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL

    init(pane: Pane = .cover) { _pane = State(initialValue: pane) }

    private struct Wanted: Equatable { let id: String?; let shown: Bool; let own: Int }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let track = player.current {
                stage(track)
                Scrubber(
                    position: player.position,
                    length: player.length,
                    note: player.desktop?.name ?? (player.viaWeb
                        ? (player.webAd ? "реклама" : "через YouTube")
                        : (!player.throughEngine && !player.isLoading
                           ? (track.isSoundCloud ? "SoundCloud" : (track.isYouTube || track.isAudioStream ? "поток" : nil))
                           : nil)),
                    onSeek: { player.seek(to: $0) }
                )
                .padding(.top, 14)
                .disabled(player.length <= 0)
                controls.padding(.top, 6)
                bottomBar(track).padding(.top, 18)
            } else {
                EmptyNote(icon: "music.note", title: "Ничего не играет")
                    .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // the blurred cover stays behind and never widens the layout
        .background { backdrop }
        .overlay(alignment: .top) { Toast() }
        .presentationDragIndicator(.hidden)
        .task(id: Wanted(id: player.current?.id, shown: pane == .lyrics, own: ownWords)) {
            guard pane == .lyrics, let track = player.current else { return }
            await desk.load(track, length: player.length)
        }
        .onChange(of: player.length) { desk.fit(length: $0) }
        // a stream or YouTube's own page gives no file to hear ahead: no beats there
        .task(id: player.throughEngine ? player.engine.url : nil) {
            beats = BeatMap()
            guard player.throughEngine, let url = player.engine.url else { return }
            let found = await Task.detached(priority: .utility) { BeatMap.read(url) }.value
            if !Task.isCancelled { beats = found }
        }
        .onChange(of: player.desktop?.id) { id in
            if id != nil && pane == .queue { pane = .cover }
        }
        .sheet(isPresented: $chooseDevice) {
            PlaybackDevicePicker()
                .sheetLook()
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $offlineTrack) { OfflineSourceView(track: $0).sheetLook() }
            .sheet(isPresented: $picking) {
            if let track = player.current { PlaylistPicker(tracks: [track]).sheetLook() }
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { showEqualizer = false } } }
            }
            .sheetLook()
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showArtist) {
            if let track = player.current {
                NavigationStack {
                    ArtistView(artistId: track.artistId, name: LyricsService.mainArtist(track.artist))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showArtist = false } } }
                }
                .sheetLook()
            }
        }
    }

    private var paneTransition: AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8))
    }

    // MARK: the cover, and what stands around it

    /// a song without words shows its cover instead of an empty page
    private var alone: Bool { pane == .lyrics && desk.alone }
    private var large: Bool { pane == .cover || alone }

    /// the screen moves with the music
    private var lively: Bool {
        player.isPlaying && !reduceMotion && phase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// One cover for every pane: it shrinks into the corner over the words or
    /// the queue and grows back from there.
    private func stage(_ track: Track) -> some View {
        GeometryReader { geo in
            let foot: CGFloat = alone ? 124 : 76
            let room = max(0, geo.size.height - foot - 12)
            let side = large ? min(geo.size.width, room) : 56
            ZStack(alignment: .topLeading) {
                if large {
                    VStack(spacing: 4) {
                        titleRow(track)
                        if alone { noWords(track).transition(.opacity) }
                    }
                    .frame(width: geo.size.width, height: foot, alignment: .bottom)
                    .offset(y: geo.size.height - foot)
                    .transition(.opacity)
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            names(track, big: false)
                            likeButton(track)
                        }
                        .frame(height: 56)
                        .padding(.leading, 68)
                        .padding(.vertical, 12)
                        if pane == .queue { QueuePane() } else { words(track) }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .transition(paneTransition)
                }
                cover(track, side: side)
                    .frame(width: side, height: side)
                    .offset(x: large ? (geo.size.width - side) / 2 : 0, y: 12 + (large ? (room - side) / 2 : 0))
            }
            .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86), value: large)
        }
    }

    @ViewBuilder private func words(_ track: Track) -> some View {
        if desk.loading || desk.lyrics == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("Ищу текст…").font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if desk.lines.isEmpty {
                    ScrollView {
                        Text(desk.lyrics?.plain ?? "")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                    }
                } else {
                    LyricLines(lines: desk.lines, sung: desk.sung, shift: notes.shift(track.id), beats: beats)
                        .id(track.id)
                }
                wordsBar(track)
            }
        }
    }

    /// under the words: when they are out of time, or not the right ones
    private func wordsBar(_ track: Track) -> some View {
        let shift = notes.shift(track.id)
        return HStack(spacing: 4) {
            if !desk.lines.isEmpty {
                Button("Раньше") { notes.move(track.id, by: -0.25) }.frame(minHeight: 44)
                Text(shift == 0 ? "Текст не вовремя?" : "Сдвиг \(String(format: "%+.2f", shift)) с")
                    .foregroundStyle(Theme.muted).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 6)
                Button("Позже") { notes.move(track.id, by: 0.25) }.frame(minHeight: 44)
            }
            Spacer(minLength: 0)
            Menu {
                Button { paste(track) } label: { Label("Вставить свой текст", systemImage: "doc.on.clipboard") }
                Button { search(track) } label: { Label("Найти в браузере", systemImage: "safari") }
                if desk.lyrics?.own == true {
                    Button(role: .destructive) { forget(track) } label: { Label("Удалить свой текст", systemImage: "trash") }
                }
            } label: {
                Text(desk.lyrics?.own == true ? "Твой текст" : "Другой текст").frame(minHeight: 44)
            }
        }
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
    }

    private func noWords(_ track: Track) -> some View {
        HStack(spacing: 14) {
            Text(desk.loading ? "Ищу текст…" : "Текст не найден").foregroundStyle(Theme.muted)
            Button("Вставить текст") { paste(track) }.frame(minHeight: 44)
            Button("Найти в браузере") { search(track) }.frame(minHeight: 44)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Theme.ink)
        .lineLimit(1).minimumScaleFactor(0.75)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func paste(_ track: Track) {
        do {
            try notes.setOwn(track.id, UIPasteboard.general.string ?? "")
            ownWords += 1
        } catch { player.message = error.localizedDescription }
    }

    private func forget(_ track: Track) {
        do {
            try notes.setOwn(track.id, nil)
            ownWords += 1
        } catch { player.message = error.localizedDescription }
    }

    private func search(_ track: Track) {
        var page = URLComponents(string: "https://www.google.com/search")!
        page.queryItems = [URLQueryItem(name: "q", value: "\(track.artist) \(track.title) текст песни")]
        if let url = page.url { openURL(url) }
    }

    // MARK: parts

    private var backdrop: some View {
        ZStack {
            Theme.background
            Color.clear
                .overlay {
                    if let url = player.current?.thumbnailURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Color.clear
                            }
                        }
                        .blur(radius: 80)
                        .opacity(0.6)
                    }
                }
                .modifier(Drift(player: player, beats: beats, lively: lively))
                .clipped()
            LinearGradient(
                colors: [Theme.background.opacity(0.15), Theme.background.opacity(0.55), Theme.background.opacity(0.95)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: player.current?.id)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Свернуть")
            Spacer()
            VStack(spacing: 2) {
                Label(player.isWave ? "Моя волна" : "Сейчас играет", systemImage: "waveform")
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                if !player.isWave && player.desktop == nil && player.queue.count > 1 {
                    Text("\(player.index + 1) из \(player.queue.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            Button { chooseDevice = true } label: {
                Image(systemName: player.desktop == nil ? "airplay.audio" : "desktopcomputer")
                    .foregroundStyle(player.desktop == nil ? Theme.ink : Theme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Устройства воспроизведения")
            if let track = player.current {
                moreMenu(track)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .padding(.horizontal, -10)
        .padding(.top, 6)
    }

    private func cover(_ track: Track, side: CGFloat) -> some View {
        let radius = large ? min(side * 0.13, 42) : 10
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !lively || beats.beats.isEmpty)) { _ in
            let at = lively ? player.lyricPosition : -1
            ZStack {
                Artwork(url: track.thumbnailURL, size: nil, radius: radius)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    }
                    .id(track.id)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: track.id)
            .background { Halo(ages: beats.ages(at: at), side: side, radius: radius) }
            .scaleEffect(1 + 0.016 * beats.kick(at: at))
        }
        .scaleEffect(reduceMotion || !large || player.isPlaying || player.isLoading ? 1 : 0.86)
        .shadow(color: .black.opacity(large ? player.isPlaying ? 0.45 : 0.25 : 0), radius: 30, y: 16)
        .offset(x: swipe)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(swipe) / 40))
        .opacity(1 - min(0.5, abs(Double(swipe)) / 400))
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.78), value: player.isPlaying)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { swipe = $0.translation.width }
                .onEnded { value in
                    let dx = value.translation.width
                    if dx < -90 { player.next() } else if dx > 90 { player.previous() }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { swipe = 0 }
                },
            including: large ? .all : .none
        )
        .onTapGesture { if !large { show(.cover) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Обложка")
        .accessibilityHint(large ? "Смахни влево — следующая песня, вправо — предыдущая" : "Вернуться к обложке")
        .accessibilityAction { if !large { show(.cover) } }
    }

    private func show(_ which: Pane) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.86)) { pane = which }
    }

    private func titleRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            names(track, big: true)
            likeButton(track)
        }
    }

    private func names(_ track: Track, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(track.title)
                .font(big ? .title2.weight(.bold) : .headline)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            // a disabled button would fade the name, so a song without a page gets plain text
            if track.isYouTube {
                Button { showArtist = true } label: { artistName(track, big: big) }.buttonStyle(.plain)
            } else {
                artistName(track, big: big)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func artistName(_ track: Track, big: Bool) -> some View {
        Text(track.artist).font(big ? .body : .subheadline).foregroundStyle(Theme.muted).lineLimit(1)
    }

    private func likeButton(_ track: Track) -> some View {
        let liked = library.isLiked(track)
        return Button {
            library.toggleLike(track)
        } label: {
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(liked ? Theme.accent : Theme.ink)
                .contentTransition(.opacity)
                .scaleEffect(liked && !reduceMotion ? 1.14 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.48), value: liked)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(liked ? "Убрать из любимых" : "В любимые")
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? Theme.muted : Theme.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(repeatLabel)
            Spacer(minLength: 0)
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 28))
                    .frame(width: 56, height: 56)
            }
            .accessibilityLabel("Предыдущий")
            Spacer(minLength: 0)
            Button { player.toggle() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: player.isPlaying ? 24 : 32, style: .continuous).fill(Theme.accent.gradient)
                    PlaybackGlyph(playing: player.isPlaying, loading: player.isLoading)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .tint(Theme.onAccent)
                }
                .frame(width: 76, height: 64)
                .shadow(color: Theme.accent.opacity(0.35), radius: 16, y: 6)
            }
            .accessibilityLabel(player.isPlaying ? "Пауза" : "Играть")
            Spacer(minLength: 0)
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 28))
                    .frame(width: 56, height: 56)
            }
            .accessibilityLabel("Следующий")
            Spacer(minLength: 0)
            Button { player.autoContinue.toggle() } label: {
                Image(systemName: "infinity")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(player.autoContinue ? Theme.accent : Theme.muted)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.autoContinue ? "Похожие после очереди: включено" : "Похожие после очереди: выключено")
        }
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .off: return "Повтор выключен"
        case .all: return "Повтор очереди"
        case .one: return "Повтор песни"
        }
    }

    private func bottomBar(_ track: Track) -> some View {
        HStack(spacing: 0) {
            paneButton(.lyrics, "quote.bubble", "Текст")
            Menu {
                if player.sleepAt != nil || player.sleepAfterTrack {
                    Button(role: .destructive) { player.cancelSleep() } label: { Label("Выключить таймер", systemImage: "xmark") }
                }
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button("Через \(minutes) мин") { player.sleep(minutes: minutes) }
                }
                Button("Когда закончится песня") { player.sleepAtTrackEnd() }
            } label: {
                barItem(active: player.sleepAt != nil || player.sleepAfterTrack) { barLabel("Таймер") { sleepLabel } }
            }
            .accessibilityLabel("Таймер сна")
            .disabled(player.desktop != nil)
            Button { showEqualizer = true } label: {
                barItem(active: audio.eqOn) { barLabel("Эквалайзер") { Image(systemName: "slider.vertical.3") } }
            }
            .accessibilityLabel("Эквалайзер")
            paneButton(.queue, "list.bullet", "Очередь")
                .disabled(player.desktop != nil)
        }
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(Theme.ink)
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(4)
        .background(Theme.surface.opacity(0.82), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// icons differ in height: a shared box keeps the names under them on one line
    private func barLabel<Icon: View>(_ name: String, @ViewBuilder _ icon: () -> Icon) -> some View {
        VStack(spacing: 3) {
            icon().frame(height: 22)
            Text(name).font(.caption2)
        }
    }

    private func barItem<Content: View>(active: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(active ? Theme.onAccent : Theme.ink)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(active ? Theme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var sleepLabel: some View {
        if let at = player.sleepAt {
            HStack(spacing: 4) {
                Image(systemName: "moon.zzz.fill")
                Text(at, style: .timer).font(.caption.monospacedDigit())
            }
        } else {
            Image(systemName: player.sleepAfterTrack ? "moon.zzz.fill" : "moon.zzz")
        }
    }

    private func paneButton(_ which: Pane, _ icon: String, _ label: String) -> some View {
        Button {
            show(pane == which ? .cover : which)
        } label: {
            barItem(active: pane == which) { barLabel(label) { Image(systemName: icon) } }
        }
        .accessibilityLabel(label)
    }

    private func moreMenu(_ track: Track) -> some View {
        Menu {
            Button { picking = true } label: { Label("В плейлист…", systemImage: "text.badge.plus") }
            DownloadAction(track: track) { offlineTrack = track }
            if track.isYouTube {
                Button { showArtist = true } label: { Label("Исполнитель", systemImage: "person") }
                Button { player.playSingle(track) } label: { Label("Похожие треки", systemImage: "dot.radiowaves.left.and.right") }
                if let link = URL(string: track.url) {
                    ShareLink(item: link) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                }
                Button(role: .destructive) {
                    library.toggleDislike(track)
                    player.next()
                } label: { Label("Не нравится", systemImage: "hand.thumbsdown") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Ещё")
    }
}

/// The blurred cover wanders with the song and gives a little with the beat; it
/// goes by the song's clock, so on pause it stands where it was.
private struct Drift: ViewModifier {
    let player: Player
    let beats: BeatMap
    let lively: Bool

    func body(content: Content) -> some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !lively)) { _ in
                let at = player.lyricPosition
                content
                    .scaleEffect(1.12 + 0.01 * beats.kick(at: at))
                    .offset(x: geo.size.width * 0.045 * sin(at * 0.31), y: geo.size.height * 0.045 * cos(at * 0.23))
            }
        }
    }
}

/// A thick progress line: drag anywhere on it to move through the song.
struct Scrubber: View {
    @Environment(\.dress) private var dress
    let position: Double
    let length: Double
    var note: String? = nil
    let onSeek: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        let value = dragged ?? position
        let fraction = length > 0 ? min(1, max(0, value / length)) : 0
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.18))
                    Capsule().fill(dragged == nil ? Theme.ink.opacity(0.85) : Theme.accent)
                        .frame(width: geo.size.width * fraction)
                }
                .frame(height: dragged == nil ? 6 : 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            guard length > 0, geo.size.width > 0 else { return }
                            dragged = min(1, max(0, drag.location.x / geo.size.width)) * length
                        }
                        .onEnded { _ in
                            if let target = dragged { onSeek(target) }
                            dragged = nil
                        }
                )
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: dragged == nil)
            }
            .frame(height: 22)
            HStack {
                Text(Track.clock(value))
                Spacer()
                if let note { Text(note).font(.caption2.weight(.semibold)) }
                Spacer()
                Text("-" + Track.clock(max(0, length - value)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Позиция в песне")
        .accessibilityValue("\(Track.clock(value)) из \(Track.clock(length))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(min(length, position + 15))
            case .decrement: onSeek(max(0, position - 15))
            @unknown default: break
            }
        }
    }
}

/// what plays next: hold and drag to reorder, swipe to remove
struct QueuePane: View {
    @Environment(\.dress) private var dress
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @State private var naming = false
    @State private var name = ""
    @State private var snapshot: [Track] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(player.isWave ? "Моя волна" : "Дальше").font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Button {
                    snapshot = ListeningTools.unique([player.current].compactMap { $0 } + player.upcoming)
                    name = ""
                    naming = true
                } label: {
                    Image(systemName: "text.badge.plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Сохранить очередь в плейлист")
                if !player.upcoming.isEmpty {
                    Button("Очистить") { player.clearUpcoming() }.font(.subheadline)
                }
            }
            if !player.upcoming.isEmpty {
                Text([songsText(player.upcoming.count), ListeningTools.duration(player.upcoming)]
                    .compactMap { $0 }.joined(separator: "  ·  "))
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            List {
                ForEach(Array(player.upcoming.enumerated()), id: \.offset) { offset, track in
                    HStack(spacing: 14) {
                        TrackRow(track: track)
                        Image(systemName: "line.3.horizontal").foregroundStyle(Theme.muted).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .onTapGesture { player.jump(to: player.index + 1 + offset) }
                    .accessibilityAction(named: "Выше") {
                        if offset > 0 { player.moveUpcoming(from: [offset], to: offset - 1) }
                    }
                    .accessibilityAction(named: "Ниже") {
                        if offset + 1 < player.upcoming.count { player.moveUpcoming(from: [offset], to: offset + 2) }
                    }
                }
                .onDelete { player.removeUpcoming(at: $0) }
                .onMove { player.moveUpcoming(from: $0, to: $1) }
                if player.upcoming.isEmpty {
                    Text(player.autoContinue ? "Дальше будут похожие песни" : "Очередь закончилась")
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .alert("Новый плейлист", isPresented: $naming) {
            TextField("Название", text: $name)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = library.createPlaylist(title, tracks: snapshot)
                player.message = "Плейлист «\(title)» сохранён"
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || snapshot.isEmpty)
        } message: {
            Text("Текущая песня и очередь без повторов · \(songsText(snapshot.count))")
        }
    }
}
