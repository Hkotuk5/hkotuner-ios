import SwiftUI

/// The brand's cat in its costumes, the same drawings and motions as
/// crates/hk-app/src/cat.rs. `cats.json` is made by release/ios-1226/cats-ios.cjs:
/// layers of one ink each, so the parts move on their own.
enum Cats {
    /// the cat, its tile and the colour of its details there
    static let names: [(id: String, name: String, ground: UInt32, detail: UInt32)] = [
        ("classic", "Классика", 0x101115, 0xf0a640),
        ("sleepy", "Соня", 0x0b1020, 0x8fb2ff),
        ("love", "Влюблён", 0x1a0b10, 0xff6b81),
        ("cap", "Кепка", 0x0c1611, 0x7fd08a),
        ("space", "Космонавт", 0x130f1f, 0xb79cff),
        ("outline", "Контур", 0x000000, 0xffffff),
        ("vinyl", "Пластинка", 0x142123, 0xff8a4c),
        ("pixel", "Пиксель", 0x11160c, 0xb8d94a),
        ("wink", "Дразнится", 0x0b6b53, 0xff8fa0),
        ("king", "Король", 0xa82e5e, 0xffd36b),
        ("shades", "Очки", 0xc2512b, 0xffc79b),
        ("daynight", "День и ночь", 0x101115, 0xf0a640),
        ("print", "Печать", 0x101115, 0xf0a640),
    ]

    struct Layer {
        /// F fur, K what shows through, A detail
        let ink: String
        let part: String
        let shapes: [(path: Path, fill: Bool, stroke: StrokeStyle?)]
    }

    struct Drawing {
        /// left, top and side of the square it is drawn in
        let frame: [Double]
        let layers: [Layer]
    }

    static let drawings: [String: Drawing] = {
        struct File: Decodable {
            struct Shape: Decodable { var d: String; var fill: Bool?; var width: Double?; var round: Bool?; var join: Bool? }
            struct Layer: Decodable { var ink: String; var part: String; var shapes: [Shape] }
            var box: [Double]
            var layers: [Layer]
        }
        guard let url = Bundle.main.url(forResource: "cats", withExtension: "json"), let data = try? Data(contentsOf: url),
              let files = try? JSONDecoder().decode([String: File].self, from: data) else { return [:] }
        return files.mapValues { file in
            Drawing(frame: file.box, layers: file.layers.map { layer in
                // the printed cat is hundreds of dots that never touch: one path draws faster
                if layer.shapes.count > 40 {
                    var whole = Path()
                    for shape in layer.shapes { whole.addPath(path(shape.d)) }
                    return Layer(ink: layer.ink, part: layer.part, shapes: [(whole, true, nil)])
                }
                return Layer(ink: layer.ink, part: layer.part, shapes: layer.shapes.map { shape in
                    let stroke = shape.width.map {
                        StrokeStyle(lineWidth: $0, lineCap: shape.round == true ? .round : .butt, lineJoin: shape.join == true ? .round : .miter, miterLimit: 4)
                    }
                    return (path(shape.d), shape.fill == true, stroke)
                })
            })
        }
    }()

    /// day and night is the plain cat in two halves
    static func drawing(_ cat: String) -> Drawing? { drawings[cat] ?? drawings["classic"] }

    /// absolute M, L, C and Z only
    static func path(_ d: String) -> Path {
        var path = Path()
        var command: Character = "M"
        var numbers: [CGFloat] = []
        var digits = ""
        func number() {
            if let value = Double(digits) { numbers.append(CGFloat(value)) }
            digits = ""
        }
        func finish() {
            number()
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            numbers = []
            switch (command, points.count) {
            case ("M", 1): path.move(to: points[0])
            case ("L", 1): path.addLine(to: points[0])
            case ("C", 3): path.addCurve(to: points[2], control1: points[0], control2: points[1])
            case ("Z", _): path.closeSubpath()
            default: break
            }
        }
        var started = false
        for c in d {
            if c.isLetter {
                if started { finish() }
                started = true
                command = c
            } else if c == " " {
                number()
            } else {
                digits.append(c)
            }
        }
        if started { finish() }
        return path
    }

    // MARK: motion

    struct Pose: Equatable {
        var shift = CGSize.zero
        /// degrees
        var turn = 0.0
        var scale = CGSize(width: 1, height: 1)
        var pivot = CGPoint.zero
        var alpha = 1.0
        static let rest = Pose()
    }

    /// a round's length in seconds
    static func round(_ cat: String) -> Double {
        ["sleepy": 2.8, "love": 1.3, "cap": 1.4, "space": 3.4, "vinyl": 2.6, "pixel": 1.2, "wink": 1.2,
         "shades": 2.2, "daynight": 3, "print": 1.9][cat] ?? 1.7
    }

    static func bump(_ t: Double) -> Double {
        let s = sin(.pi * min(1, max(0, t)))
        return s * s
    }

    static func smooth(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        return t * t * (3 - 2 * t)
    }

    private static let tau = 2 * Double.pi
    private static let chin = CGPoint(x: 256, y: 446)

    /// how the whole cat moves
    static func body(_ cat: String, _ t: Double) -> Pose {
        func nod(_ degrees: Double, _ times: Double) -> Pose { Pose(turn: degrees * sin(times * tau * t), pivot: chin) }
        func squash(_ k: Double, _ wide: Double, _ low: Double) -> Pose {
            Pose(scale: CGSize(width: 1 + wide * k, height: 1 - low * k), pivot: chin)
        }
        switch cat {
        case "classic": return nod(5, 2)
        case "daynight": return nod(3, 1)
        case "love": return nod(4, 1)
        case "wink": return Pose(turn: 6 * bump(t), pivot: chin)
        case "shades": return Pose(shift: CGSize(width: 0, height: 9 * bump((t - 0.82) / 0.18)))
        case "sleepy":
            var pose = squash(bump(t), 0.015, 0.03)
            pose.shift.height = 7 * bump(t)
            return pose
        // the cap and the crown come down on the head
        case "cap": return squash(bump((t - 0.46) / 0.24), 0.02, 0.045)
        case "king": return squash(bump((t - 0.6) / 0.24), 0.015, 0.035)
        // whole pixels at a time
        case "pixel":
            let step = Int(t * 8)
            return Pose(shift: CGSize(width: 0, height: -22.4 * (step == 3 ? 2 : step == 2 || step == 4 ? 1 : 0)))
        default: return .rest
        }
    }

    /// how a part moves on top of that
    static func part(_ name: String, _ t: Double) -> Pose {
        func beat(_ x: Double) -> Pose {
            let k = 1 + 0.22 * bump(t / 0.3) + 0.15 * bump((t - 0.32) / 0.3)
            return Pose(scale: CGSize(width: k, height: k), pivot: CGPoint(x: x, y: 256))
        }
        func snore(_ from: Double) -> Pose {
            let k = min(1, max(0, (t - from) / 0.6))
            return k < 1 ? Pose(shift: CGSize(width: 14 * k, height: -34 * k), alpha: 1 - k) : Pose(alpha: smooth((t - from - 0.6) / 0.2))
        }
        func twinkle(_ from: Double, _ x: Double, _ y: Double) -> Pose {
            let k = 1 - 0.65 * bump((t - from) / 0.5)
            return Pose(scale: CGSize(width: k, height: k), pivot: CGPoint(x: x, y: y))
        }
        func flicker(_ from: Double) -> Pose { Pose(alpha: 1 - 0.85 * (bump((t - from) / 0.12) + bump((t - from - 0.15) / 0.09))) }
        let half = (t * 2).truncatingRemainder(dividingBy: 1)
        switch name {
        case "eyes": return Pose(scale: CGSize(width: 1, height: 1 - 0.92 * bump((t - 0.58) / 0.13)), pivot: CGPoint(x: 257.5, y: 255.5))
        case "z1": return snore(0)
        case "z2": return snore(0.18)
        case "heart1": return beat(169)
        case "heart2": return beat(346)
        case "cap": return Pose(shift: CGSize(width: 0, height: -62 * sin(.pi * min(1, t / 0.5))), turn: -9 * bump(t / 0.5), pivot: CGPoint(x: 256, y: 150))
        case "cat": return Pose(shift: CGSize(width: 18 * sin(tau * t), height: 11 * sin(2 * tau * t)), turn: 9 * sin(tau * t), pivot: CGPoint(x: 256, y: 270))
        case "glint": return Pose(alpha: 1 - 0.7 * bump((t - 0.25) / 0.5))
        case "star1": return twinkle(0.05, 502, 2)
        case "star2": return twinkle(0.45, 2, 22)
        case "neon0": return flicker(0.04)
        case "neon1": return flicker(0.34)
        case "face": return flicker(0.64)
        case "label": return Pose(turn: 360 * t, pivot: CGPoint(x: 256, y: 232))
        case "pad1": return Pose(alpha: (0.25..<0.5).contains(t) ? 0.25 : 1)
        case "pad2": return Pose(alpha: (0.5..<0.75).contains(t) ? 0.25 : 1)
        case "wink": return Pose(scale: CGSize(width: 1 - 0.3 * bump(half), height: 1), pivot: CGPoint(x: 345, y: 257))
        case "tongue": return Pose(turn: 9 * sin(2 * tau * t), scale: CGSize(width: 1, height: 1 + 0.25 * bump(half)), pivot: CGPoint(x: 288, y: 330))
        case "crown":
            let k = min(1, t / 0.62)
            return Pose(shift: CGSize(width: 0, height: -34 * sin(.pi * k)), turn: 8 * sin(tau * k), pivot: CGPoint(x: 256, y: 96))
        // up on the forehead, a look around, and back
        case "glasses":
            let k = smooth(t / 0.2) - smooth((t - 0.66) / 0.18)
            return Pose(shift: CGSize(width: 0, height: -88 * k), turn: -4 * k, pivot: CGPoint(x: 257, y: 240))
        default:
            guard name.hasPrefix("row"), let n = Double(name.dropFirst(3)) else { return .rest }
            return Pose(shift: CGSize(width: 30 * bump(t) * sin(2 * tau * t - n * 0.9), height: 0))
        }
    }
}

/// A cat on its tile. It plays one round when `cue` changes, and round after
/// round while `loops`; without either, or with motion off, it stands still.
struct CatView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    let cat: String
    let size: CGFloat
    var loops = false
    var cue = ""
    @State private var started: Date?

    var body: some View {
        let moving = started != nil && !reduceMotion && phase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moving)) { tick in
            let t = moving ? tick.date.timeIntervalSince(started ?? tick.date) / Cats.round(cat) : 0
            Canvas { context, area in
                paint(&context, area, loops ? max(0, t).truncatingRemainder(dividingBy: 1) : t < 1 ? max(0, t) : 0)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .onChange(of: cue) { _ in started = Date() }
        .onChange(of: loops) { started = $0 ? Date() : nil }
        .onAppear { if loops { started = Date() } }
        .task(id: started) {
            guard started != nil, !loops else { return }
            try? await Task.sleep(nanoseconds: UInt64(Cats.round(cat) * 1_000_000_000))
            if !Task.isCancelled { started = nil }
        }
        .accessibilityHidden(true)
    }

    private func paint(_ context: inout GraphicsContext, _ area: CGSize, _ t: Double) {
        guard let drawing = Cats.drawing(cat), let tile = Cats.names.first(where: { $0.id == cat }) else { return }
        let ground = Theme.color(tile.ground), detail = Theme.color(tile.detail)
        guard cat == "daynight" else {
            draw(context, area, drawing, t, fur: .white, ground: ground, detail: detail)
            return
        }
        // night takes the whole cat, then day does
        let edge = area.width * (0.5 + 0.5 * sin(2 * .pi * t))
        var night = context
        night.clip(to: Path(CGRect(x: 0, y: 0, width: edge, height: area.height)))
        draw(night, area, drawing, t, fur: .white, ground: ground, detail: detail)
        var day = context
        day.clip(to: Path(CGRect(x: edge, y: 0, width: area.width - edge, height: area.height)))
        draw(day, area, drawing, t, fur: ground, ground: detail, detail: detail)
    }

    private func draw(_ context: GraphicsContext, _ area: CGSize, _ drawing: Cats.Drawing, _ t: Double, fur: Color, ground: Color, detail: Color) {
        var whole = context
        whole.fill(Path(CGRect(origin: .zero, size: area)), with: .color(ground))
        whole.scaleBy(x: area.width / drawing.frame[2], y: area.width / drawing.frame[2])
        whole.translateBy(x: -drawing.frame[0], y: -drawing.frame[1])
        place(&whole, t == 0 ? .rest : Cats.body(cat, t))
        for layer in drawing.layers {
            var part = whole
            place(&part, t == 0 ? .rest : Cats.part(layer.part, t))
            let ink = GraphicsContext.Shading.color(layer.ink == "F" ? fur : layer.ink == "K" ? ground : detail)
            for shape in layer.shapes {
                if shape.fill { part.fill(shape.path, with: ink) }
                if let stroke = shape.stroke { part.stroke(shape.path, with: ink, style: stroke) }
            }
        }
    }

    private func place(_ context: inout GraphicsContext, _ pose: Cats.Pose) {
        context.translateBy(x: pose.pivot.x + pose.shift.width, y: pose.pivot.y + pose.shift.height)
        context.rotate(by: .degrees(pose.turn))
        context.scaleBy(x: pose.scale.width, y: pose.scale.height)
        context.translateBy(x: -pose.pivot.x, y: -pose.pivot.y)
        context.opacity *= pose.alpha
    }
}
