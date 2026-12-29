import SwiftUI

/// Real water on a grid of dots, the desktop's water.rs. A beat drops into it
/// the moment it is heard, rings run, meet the edges and pass through each
/// other. On a pause the dots gather into the cat, who blinks now and then.
final class Pool {
    static let step: CGFloat = 10.5
    /// cells of water to a dot, each way
    private static let fine = 2
    private static let tick = 1.0 / 120
    private static let gather = 1.1
    static let blink = 0.26

    struct Look {
        var accent: Color
        var bright: Color
        /// the middle and the height of the cat, in parts of the picture; nil without one
        var cat: (x: CGFloat, y: CGFloat, height: CGFloat)?
        /// the dots under words are fainter down to here, and fade out from there on
        var quietTop: CGFloat = 0
        var fadeFrom: CGFloat = 1
    }

    private(set) var wide = 0
    private(set) var high = 0
    private(set) var now: [Float] = []
    private var before: [Float] = []
    private var speed: [Float] = []
    private var song = 0
    private var drawn: Double?
    private var left = 0.0
    private var time = 0.0
    private var clock = 0.0
    private var nextDrop = 0.0
    /// 0…1: how much of the cat is there
    private(set) var cat = 0.0
    var blinkAt = -1.0

    func fit(song: Int, wide: Int, high: Int) {
        guard (self.song, self.wide, self.high) != (song, wide, high) || now.isEmpty else { return }
        let cells = (wide + 2) * (high + 2)
        if (self.wide, self.high) != (wide, high) || now.isEmpty {
            now = Array(repeating: 0, count: cells)
            before = now
        }
        (self.song, self.wide, self.high) = (song, wide, high)
        // each song has its own shoals, where the rings bend
        let shoals = (0..<4).map { _ in (Float.random(in: 0..<Float(max(1, wide))), Float.random(in: 0..<Float(max(1, high))), Float.random(in: 8..<20)) }
        speed = Array(repeating: 0, count: cells)
        for y in 0..<high {
            for x in 0..<wide {
                let depth = shoals.reduce(Float(0)) { sum, shoal in
                    let dx = Float(x) - shoal.0, dy = Float(y) - shoal.1
                    return sum + exp(-(dx * dx + dy * dy) / (shoal.2 * shoal.2))
                }
                speed[at(x, y)] = 0.3 * (1 - 0.7 * min(1, depth))
            }
        }
    }

    /// cells have a border of one all round
    private func at(_ x: Int, _ y: Int) -> Int { (y + 1) * (wide + 2) + x + 1 }

    func drop(x: Float, y: Float, radius: Float, power: Float) {
        let reach = radius * 2.7
        func span(_ c: Float, _ n: Int) -> Range<Int> {
            let from = min(n, max(0, Int(c - reach)))
            return from..<max(from, min(n, Int(max(0, c + reach + 1))))
        }
        for row in span(y, high) {
            for col in span(x, wide) {
                let dx = Float(col) - x, dy = Float(row) - y
                let d = (dx * dx + dy * dy) / (radius * radius)
                now[at(col, row)] -= power * (1 - d) * exp(-d)
            }
        }
    }

    /// a finger on the picture, in points
    func touch(_ point: CGPoint) {
        let cell = Self.step / CGFloat(Self.fine)
        drop(x: Float(point.x / cell), y: Float(point.y / cell), radius: 3, power: 0.45)
    }

    private func flow() {
        let line = wide + 2, wide = wide, high = high
        now.withUnsafeMutableBufferPointer { a in
            before.withUnsafeMutableBufferPointer { b in
                speed.withUnsafeBufferPointer { speed in
                    // the edges give the rings back
                    for y in 1...high {
                        a[y * line] = a[y * line + 1]
                        a[y * line + wide + 1] = a[y * line + wide]
                    }
                    for x in 0..<line {
                        a[x] = a[line + x]
                        a[(high + 1) * line + x] = a[high * line + x]
                    }
                    for y in 1...high {
                        for i in (y * line + 1)...(y * line + wide) {
                            let near = a[i - 1] + a[i + 1] + a[i - line] + a[i + line]
                            let across = a[i - line - 1] + a[i - line + 1] + a[i + line - 1] + a[i + line + 1]
                            let bend = (4 * near + across - 20 * a[i]) / 6
                            b[i] = (2 * a[i] - b[i] + speed[i] * bend - 0.012 * (a[i] - b[i])) * 0.9965
                        }
                    }
                }
            }
        }
        swap(&now, &before)
    }

    /// lets what has sounded fall in and the time since the last picture pass
    func run(at date: Double, playing: Bool, clock: Double, beats: BeatMap, guest: Bool) {
        let passed = min(0.05, max(0, date - (drawn ?? date)))
        drawn = date
        guard wide > 8, high > 8 else { return }
        if playing {
            let heard = beats.beats(after: self.clock, upTo: clock)
            // after a jump in the song only what sounds now falls in
            for beat in heard.suffix(2) {
                drop(x: .random(in: 4..<Float(wide - 4)), y: .random(in: 4..<Float(high - 4)), radius: 4.2, power: 2.3 * Float(beat.power))
            }
            // a stream cannot be heard ahead: rain keeps the water alive there, and in quiet places
            if !heard.isEmpty { nextDrop = date + 1.2 }
            if date >= nextDrop {
                drop(x: .random(in: 0..<Float(wide)), y: .random(in: 0..<Float(high)), radius: 3.4, power: .random(in: 0.7..<1.5))
                nextDrop = date + .random(in: 0.35..<0.8)
            }
        }
        self.clock = clock
        cat = guest ? min(1, cat + passed / Self.gather) : max(0, cat - passed / Self.gather)
        time += passed
        left += passed
        while left >= Self.tick {
            left -= Self.tick
            flow()
        }
    }

    /// without motion the cat is simply there
    func still(guest: Bool) {
        drawn = nil
        cat = guest ? 1 : 0
    }

    private static func smooth(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        return t * t * (3 - 2 * t)
    }

    func paint(_ context: GraphicsContext, _ size: CGSize, _ look: Look, at date: Double) {
        let step = Self.step
        let cols = wide / Self.fine, rows = high / Self.fine
        guard cols > 1, rows > 1, now.count == (wide + 2) * (high + 2) else { return }
        let guest = look.cat == nil ? 0 : Self.smooth(cat)
        let spots = guest > 0 ? CatDots.spots : []
        let age = date - blinkAt
        let shut = (0..<Self.blink).contains(age) ? sin(.pi * age / Self.blink) : 0
        let left = (size.width - CGFloat(cols) * step + step) / 2, top = (size.height - CGFloat(rows) * step + step) / 2
        let line = wide + 2
        // dots of one shade are filled together
        let shades = 14
        var plain = [Path](repeating: Path(), count: shades + 1), lit = plain
        for row in 0..<rows {
            for col in 0..<cols {
                let i = at(col * Self.fine, row * Self.fine)
                let level = Double(now[i] + now[i + 1] + now[i + line] + now[i + line + 1]) / 4
                let slopeX = col > 0 && col < cols - 1 ? Double(now[i + 1] - now[i - 1]) : 0
                let slopeY = row > 0 && row < rows - 1 ? Double(now[i + line] - now[i - line]) : 0
                let swell = 0.13 * sin(Double(col) * 0.17 + time * 0.6) * sin(Double(row) * 0.31 - time * 0.43)
                let e = min(1, max(-1, (level + swell) * 2.1))
                let up = max(0, e), down = max(0, -e)
                var x = left + CGFloat(col) * step - CGFloat(min(4, max(-4, slopeX * 5)))
                var y = top + CGFloat(row) * step - CGFloat(min(4, max(-4, slopeY * 5)))
                var side = 5 + e * 3.4
                var alpha = 0.2 + up * 0.8 + down * 0.28
                var light = up * up
                // some of the dots leave for the cat, scattered over the picture
                let n = (row * cols + col) * 1009 % (rows * cols)
                let there = n < spots.count ? Self.smooth(guest * 1.5 - Double(n % 50) / 100) : 0
                if there > 0, let cat = look.cat {
                    let spot = spots[n * 7919 % spots.count], tall = cat.height * size.height
                    x += (cat.x * size.width + spot.x * tall - x) * there
                    y += (cat.y * size.height + spot.y * tall - y) * there
                    side += (Double(tall) * CatDots.side - side) * there
                    let seen = spot.eye.map { min(1, max(0, ($0 - (1 - 0.8 * shut)) / 0.2 + 0.5)) } ?? 1
                    alpha += (seen - alpha) * there
                    light += (0.9 - light) * there
                } else {
                    alpha *= 1 - 0.5 * guest
                }
                let v = y / size.height
                if there < 1 {
                    var veil = 1.0
                    if v < look.quietTop { veil = 0.12 + 0.88 * Self.smooth(Double(v / look.quietTop)) }
                    if v > look.fadeFrom { veil *= max(0, 1 - Double((v - look.fadeFrom) / (1 - look.fadeFrom))) }
                    alpha *= veil + (1 - veil) * there
                }
                let shade = Int((min(1, alpha) * Double(shades)).rounded())
                guard shade > 0 else { continue }
                let dot = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
                if light > 0.45 { lit[shade].addEllipse(in: dot) } else { plain[shade].addEllipse(in: dot) }
            }
        }
        for shade in 1...shades {
            let alpha = Double(shade) / Double(shades)
            context.fill(plain[shade], with: .color(look.accent.opacity(alpha)))
            context.fill(lit[shade], with: .color(look.bright.opacity(alpha)))
        }
    }
}

/// the plain cat as dots, in its heights from its middle
enum CatDots {
    struct Spot {
        var x: CGFloat
        var y: CGFloat
        /// in an eye: how far its row is from the eye's middle, 0…1
        let eye: Double?
    }

    /// a dot's width in heights of the cat
    static let side = 0.019

    static let spots: [Spot] = {
        guard let drawing = Cats.drawing("classic") else { return [] }
        let layers = drawing.layers.map { layer -> (fur: Bool, eyes: Bool, path: Path) in
            var whole = Path()
            for shape in layer.shapes {
                if shape.fill { whole.addPath(shape.path) }
                if let stroke = shape.stroke { whole.addPath(shape.path.strokedPath(stroke)) }
            }
            return (layer.ink == "F", layer.part == "eyes", whole)
        }
        let eyes = layers.first(where: \.eyes)?.path.boundingRect ?? .zero
        let cell = drawing.frame[2] / 50
        var spots: [Spot] = []
        for row in 0..<50 {
            for col in 0..<50 {
                let point = CGPoint(x: drawing.frame[0] + (Double(col) + 0.5) * cell, y: drawing.frame[1] + (Double(row) + 0.5) * cell)
                guard let top = layers.last(where: { layer in
                    // a point level with a corner of the drawing is taken for an inner one: its neighbours must agree
                    [-0.23, 0, 0.19].allSatisfy { layer.path.contains(CGPoint(x: point.x, y: point.y + $0 * cell)) }
                }) else { continue }
                if top.eyes {
                    spots.append(Spot(x: point.x, y: point.y, eye: min(1, abs(point.y - eyes.midY) / max(1, eyes.height / 2))))
                } else if top.fur {
                    spots.append(Spot(x: point.x, y: point.y, eye: nil))
                }
            }
        }
        // the drawing has a margin: the cat itself goes in the middle
        let xs = spots.map(\.x), ys = spots.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max(), bottom > top else { return [] }
        return spots.map { Spot(x: ($0.x - (left + right) / 2) / (bottom - top), y: ($0.y - (top + bottom) / 2) / (bottom - top), eye: $0.eye) }
    }()
}

/// The water under any song that plays; still, with the cat, on a pause.
struct WaterView: View {
    var cat: (x: CGFloat, y: CGFloat, height: CGFloat)?
    var quietTop: CGFloat = 0
    var fadeFrom: CGFloat = 1
    /// a finger that draws on the water, and the point left there
    var finger: CGPoint?
    @State private var pool = Pool()
    @State private var beats = BeatMap()
    @State private var visible = false
    /// the picture moves after a pause until the cat is there, and while it blinks
    @State private var settling = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    private struct Mood: Equatable { let playing, awake: Bool }

    var body: some View {
        let player = Player.shared
        let playing = player.isPlaying, awake = visible && phase == .active && !reduceMotion
        let guest = cat != nil && !playing && !player.isLoading
        let look = Pool.Look(accent: Theme.accent, bright: Theme.accent(towards: scheme == .dark ? 0xffffff : 0, by: 0.5), cat: cat, quietTop: quietTop, fadeFrom: fadeFrom)
        let song = player.current?.id.hashValue ?? 0
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !awake || !(playing || player.isLoading || settling || finger != nil))) { tick in
            let clock = player.clock, date = tick.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                pool.fit(song: song, wide: Int(size.width / Pool.step) * 2, high: Int(size.height / Pool.step) * 2)
                if awake {
                    pool.run(at: date, playing: playing || player.isLoading, clock: clock, beats: beats, guest: guest)
                } else {
                    pool.still(guest: guest)
                }
                pool.paint(context, size, look, at: date)
            }
        }
        .onChange(of: finger) { if let finger { pool.touch(finger) } }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: Mood(playing: playing, awake: awake)) {
            guard awake, !playing else { return }
            settling = true
            defer { settling = false }
            // the last rings calm down while the cat comes together
            try? await Task.sleep(for: .seconds(2.6))
            while !Task.isCancelled {
                settling = false
                try? await Task.sleep(for: .seconds(.random(in: 2.4..<6)))
                if Task.isCancelled { return }
                pool.blinkAt = Date().timeIntervalSinceReferenceDate
                settling = true
                try? await Task.sleep(for: .seconds(Pool.blink + 0.1))
            }
        }
        .task(id: player.file) {
            beats = BeatMap()
            guard let file = player.file else { return }
            let found = await BeatReader.shared.map(of: file)
            if !Task.isCancelled { beats = found }
        }
        .accessibilityHidden(true)
    }
}
