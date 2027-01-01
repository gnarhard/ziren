import SwiftUI

/// One moment of a routine's finish: the jar on its wheel, the brush, and
/// the olive branches that grow beside it at the end.
struct VaseCanvas: View {
    /// The figures that go round the jar, from VaseShow.around.
    var figures: [FriezeFigure]
    /// Seconds since it began.
    var t: Double

    var body: some View {
        Canvas { ctx, size in
            VasePainter(figures: figures, show: VaseShow(figures: figures.count, t: t), size: size).draw(in: &ctx)
        }
        .accessibilityHidden(true)
    }
}

private struct VasePainter {
    let figures: [FriezeFigure]
    let show: VaseShow
    let shape: VaseShape
    /// The size of everything: the finished jar's height in points.
    let h: Double
    let cx: Double
    /// Where the wheel's top and the ground are.
    let wheel: Double
    let ground: Double
    let width: Double
    /// The shape's radius and edge at even heights, so that a frame works each out once.
    private let radii: [Double]
    private let edges: [Double]
    /// The frieze laid flat: x is the offset round the jar, y how far up the band.
    private let flat: FriezeLayout
    /// The emblems this routine has. Every figure is as wide, so one of each does.
    private let emblems: [FriezeEmblem: VaseEmblem]
    /// Points to one radian round the belly, and to the height of the band.
    private let across: Double
    private let tall: Double

    private static let clay = Theme.gold
    private static let glaze = Theme.ink

    /// Where the glaze leaves the clay showing, as heights on the jar.
    private static let rays = 0.09...0.225
    private static let key = 0.262...0.312
    private static let band = 0.34...0.645
    private static let tongues = 0.675...0.77
    /// The ground the figures stand on, how much of the jar's height is theirs,
    /// and where the jar is widest.
    private static let figureGround = band.lowerBound + 0.018
    private static let figureRoom = band.upperBound - 0.02 - figureGround
    private static let belly = 0.54
    private static let neck = 0.825...0.93

    init(figures: [FriezeFigure], show: VaseShow, size: CGSize) {
        self.figures = figures
        self.show = show
        let shape = VaseShape(thrown: show.thrown)
        self.shape = shape
        radii = (0...200).map { shape.radius(Double($0) / 200) }
        edges = (0...200).map { shape.edge(Double($0) / 200) }
        width = size.width
        cx = size.width / 2
        ground = size.height - FriezeStyle.band - FriezeStyle.bandGap
        h = max(40, min((size.width - 32) / 1.04, ground / 1.22))
        wheel = ground - 0.13 * h
        let lo = figures.map(\.bottom).min() ?? 0, hi = figures.map(\.top).max() ?? 0
        let plinth = 0.2
        var flat = FriezeLayout(figures: figures, minX: 0, width: 2 * .pi, ground: 0, unit: (1 - plinth) / max(hi - lo, 1), plinth: plinth, lo: lo)
        // The whole band, even when no figure has notes.
        flat.ceiling = -1
        self.flat = flat
        // An emblem keeps its proportions where the jar is widest.
        let across = shape.radius(Self.belly) * h, tall = Self.figureRoom * h
        self.across = across
        self.tall = tall
        emblems = Dictionary(uniqueKeysWithValues: Set(figures.compactMap(\.emblem)).compactMap { e in
            VaseEmblem(e, on: flat, across: across, up: tall, incision: 1.2).map { (e, $0) }
        })
    }

    func draw(in ctx: inout GraphicsContext) {
        drawBranch(side: -1, in: &ctx)
        drawBranch(side: 1, in: &ctx)
        drawGround(in: &ctx)
        drawWheel(in: &ctx)
        drawHandles(front: false, in: &ctx)
        drawBody(in: &ctx)
        drawHandles(front: true, in: &ctx)
        drawBrush(in: &ctx)
    }

    // MARK: Places on the jar

    /// Up the jar from the wheel, in points, with its hop and squash.
    private func y(_ u: Double) -> Double {
        wheel - u * shape.height * h * (1 - 0.09 * show.squash) - 0.05 * h * show.hop
    }

    private func look(_ table: [Double], _ u: Double) -> Double {
        let x = min(max(u, 0), 1) * Double(table.count - 1), i = min(Int(x), table.count - 2)
        return table[i] + (table[i + 1] - table[i]) * (x - Double(i))
    }

    private func r(_ u: Double) -> Double { look(radii, u) * h * (1 + 0.05 * show.squash) }

    /// The point seen at `view` radians right of the middle. Anything round
    /// the back is pulled to the jar's edge, where it has no width.
    private func point(_ u: Double, _ view: Double) -> CGPoint {
        let edge = look(edges, u), a = min(max(view, -edge), edge), r = r(u)
        return CGPoint(x: cx + r * sin(a), y: y(u) + r * cos(a) * VaseShape.tilt)
    }

    /// Points along one height, from one view angle to another.
    private func arc(_ u: Double, _ a: Double, _ b: Double) -> [CGPoint] {
        let n = max(2, Int(abs(b - a) * 10))
        return (0...n).map { point(u, a + (b - a) * Double($0) / Double(n)) }
    }

    /// The jar's surface between two heights and two view angles.
    private func patch(_ us: ClosedRange<Double>, _ a: Double, _ b: Double) -> Path {
        let n = max(2, Int((us.upperBound - us.lowerBound) * 90))
        let ups = (0...n).map { us.lowerBound + (us.upperBound - us.lowerBound) * Double($0) / Double(n) }
        return Path {
            $0.addLines(arc(us.lowerBound, a, b) + ups.map { point($0, b) } + arc(us.upperBound, b, a) + ups.reversed().map { point($0, a) })
            $0.closeSubpath()
        }
    }

    /// A band that has had `painted` radians of a coat, as it shows from here.
    private func coated(_ us: ClosedRange<Double>, painted: Double) -> Path {
        guard painted > 0 else { return Path() }
        if painted >= 2 * .pi { return patch(us, -.pi, .pi) }
        // From the first place painted to the brush, and the same a turn on.
        let start = VaseShow.brush - painted
        var p = patch(us, start, VaseShow.brush)
        if start + 2 * .pi < 2 { p.addPath(patch(us, start + 2 * .pi, .pi)) }
        return p
    }

    /// Draws something that stands from offset `a` to `b`, if it shows and has
    /// been started. `place` turns its offsets into view angles, stopping at the brush.
    private func item(_ a: Double, _ b: Double, painted: Double, _ body: (_ place: (Double) -> Double) -> Void) {
        guard a < painted else { return }
        let mid = (a + b) / 2, view = remainder(show.view(mid), 2 * .pi)
        guard abs(view) - (b - a) / 2 < 1.9 else { return }
        body { view + min($0, painted) - mid }
    }

    private func line(_ width: Double) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }

    // MARK: The jar

    private var outline: Path {
        let ups = (0...200).map { Double($0) / 200 }
        // Round the back of the mouth, which shows from above.
        let mouth = (0...24).map { i -> CGPoint in
            let a = .pi / 2 + .pi * Double(i) / 24
            return CGPoint(x: cx + r(1) * sin(a), y: y(1) + r(1) * cos(a) * VaseShape.tilt)
        }
        return Path {
            $0.addLines(arc(0, -.pi / 2, .pi / 2) + ups.map { point($0, .pi) } + mouth + ups.reversed().map { point($0, -.pi) })
            $0.closeSubpath()
        }
    }

    private func drawBody(in ctx: inout GraphicsContext) {
        let outline = outline
        ctx.fill(outline, with: .color(Self.clay))
        drawGrooves(in: &ctx)

        let glazed = show.painted(.glaze)
        if glazed > 0 {
            let bands = [Self.rays, Self.key, Self.band, Self.tongues, Self.neck]
            var from = 0.0
            for b in bands { ctx.fill(coated(from...b.lowerBound, painted: glazed), with: .color(Self.glaze)); from = b.upperBound }
            ctx.fill(coated(from...1, painted: glazed), with: .color(Self.glaze))
            drawRays(glazed, in: &ctx)
            drawKey(glazed, in: &ctx)
            drawTongues(glazed, in: &ctx)
        }
        drawFigures(show.painted(.figures), Theme.ink, in: &ctx)
        drawFigures(show.painted(.red), Theme.finishedRidge, in: &ctx)
        drawWord(show.painted(.figures), in: &ctx)

        // The mouth, dark inside.
        let m = r(1) * 0.82
        let mouth = Path(ellipseIn: CGRect(x: cx - m, y: y(1) - m * VaseShape.tilt, width: 2 * m, height: 2 * m * VaseShape.tilt))
        // It opens as the clay rises.
        if show.thrown > 0.1 { ctx.fill(mouth, with: .color(Theme.ink)) }
        if glazed > 0 { ctx.stroke(mouth, with: .color(Theme.border), lineWidth: 1) }
        ctx.stroke(outline, with: .color(Theme.ink), style: line(2))
        // Incised, so the black foot stands apart from the black wheel.
        if glazed > 0 { ctx.stroke(coated(0...0.0001, painted: glazed), with: .color(Self.clay), style: line(1.2)) }
    }

    /// The potter's finger marks, which show the bare clay turning.
    private func drawGrooves(in ctx: inout GraphicsContext) {
        let fade = 1 - VaseShow.ease((show.t - VaseShow.paintFrom) / 0.3)
        guard fade > 0 else { return }
        for (i, u) in [0.16, 0.32, 0.47, 0.62, 0.78].enumerated() {
            let a = Double(i) * 2.4, long = 1.9
            item(a, a + long, painted: .infinity) { place in
                ctx.stroke(Path { $0.addLines(arc(u, place(a), place(a + long))) }, with: .color(Theme.border.opacity(fade)), style: line(1.6))
            }
        }
    }

    private func drawRays(_ painted: Double, in ctx: inout GraphicsContext) {
        let n = 16, w = 2 * .pi / Double(n)
        for i in 0..<n {
            let a = Double(i) * w
            item(a, a + w, painted: painted) { place in
                let tip = place(a + w / 2), foot = Self.rays.lowerBound - 0.004
                ctx.fill(Path {
                    $0.addLines([point(foot, place(a + w * 0.08)), point(0.215, tip), point(foot, place(a + w * 0.92))])
                    $0.closeSubpath()
                }, with: .color(Self.glaze))
            }
        }
    }

    /// The app's Greek key, round the jar.
    private func drawKey(_ painted: Double, in ctx: inout GraphicsContext) {
        let n = 24, w = 2 * .pi / Double(n)
        let keys: [(Double, Double)] = [(0, 6.5), (9, 6.5), (9, 0.5), (3, 0.5), (3, 4), (6, 4), (6, 3)]
        let height = Self.key.upperBound - Self.key.lowerBound
        for i in 0..<n {
            let a = Double(i) * w
            item(a, a + w, painted: painted) { place in
                let hook = keys.map { x, y in point(Self.key.upperBound - height * (0.12 + 0.76 * y / 7), place(a + w * x / 12)) }
                let base = [hook[1], point(Self.key.upperBound - height * (0.12 + 0.76 * 6.5 / 7), place(a + w))]
                ctx.stroke(Path { $0.addLines(hook); $0.addLines(base) }, with: .color(Self.glaze), style: line(max(1, h * 0.0042)))
            }
        }
    }

    private func drawTongues(_ painted: Double, in ctx: inout GraphicsContext) {
        let n = 30, w = 2 * .pi / Double(n)
        for i in 0..<n {
            let a = Double(i) * w
            item(a, a + w, painted: painted) { place in
                let lo = Self.tongues.lowerBound + 0.014, hi = Self.tongues.upperBound + 0.004
                ctx.fill(Path {
                    $0.move(to: point(hi, place(a + w * 0.16)))
                    $0.addLine(to: point(lo + 0.02, place(a + w * 0.12)))
                    $0.addQuadCurve(to: point(lo + 0.02, place(a + w * 0.88)), control: point(lo - 0.014, place(a + w / 2)))
                    $0.addLine(to: point(hi, place(a + w * 0.84)))
                    $0.closeSubpath()
                }, with: .color(Self.glaze))
            }
        }
    }

    /// How high on the jar a point of the flat frieze stands.
    private func up(_ y: Double) -> Double { Self.figureGround - y * Self.figureRoom }

    /// A shape of an emblem whose figure starts at offset `a`, bent round the
    /// jar. What the brush hasn't reached is pulled back to it, and has no width.
    private func bent(_ shape: VaseEmblem.Shape, from a: Double, _ place: (Double) -> Double) -> Path {
        var p = Path()
        for loop in shape {
            p.addLines(loop.map { point(up($0.y), place(a + $0.x)) })
            p.closeSubpath()
        }
        return p
    }

    private func drawFigures(_ painted: Double, _ color: Color, in ctx: inout GraphicsContext) {
        guard painted > 0 else { return }
        let w = show.figureAngle
        for k in figures.indices {
            let a = Double(k) * w
            item(a, a + w, painted: painted) { place in
                let emblem = figures[k].emblem.flatMap { emblems[$0] }
                // An emblem stands on the low base alone.
                let edge = emblem == nil ? flat.line(k, samples: 24)
                    : (0...24).map { CGPoint(x: a + w * Double($0) / 24, y: flat.ground - flat.plinth) }
                let top = edge.filter { $0.x <= painted }
                guard let last = top.last else { return }
                let shape = Path {
                    $0.addLines(top.map { point(up($0.y), place($0.x)) } + arc(up(0), place(last.x), place(a)))
                    $0.closeSubpath()
                }
                ctx.fill(shape, with: .color(color))
                ctx.stroke(shape, with: .color(Self.clay), style: line(1.2))
                for o in flat.openings(k, across: across, up: tall) { ctx.fill(bent([o], from: 0, place), with: .color(Self.clay)) }
                guard let emblem else { return }
                for s in emblem.solid { ctx.fill(bent(s, from: a, place), with: .color(color)) }
                for s in emblem.clay { ctx.fill(bent(s, from: a, place), with: .color(Self.clay)) }
            }
        }
        ctx.stroke(coated(up(0)...(up(0) + 0.0001), painted: painted), with: .color(Theme.ink), style: line(1.6))
    }

    /// ΕΥΓΕ, "well done", in front when the jar stops.
    private func drawWord(_ painted: Double, in ctx: inout GraphicsContext) {
        let e: [[(Double, Double)]] = [[(1, 1), (0, 1), (0, 0), (1, 0)], [(0, 0.5), (0.8, 0.5)]]
        let word: [[[(Double, Double)]]] = [e, [[(0, 1), (0.5, 0.48), (1, 1)], [(0.5, 0.48), (0.5, 0)]], [[(0, 0), (0, 1), (1, 1)]], e]
        let letter = 0.27, gap = 0.17, total = 4 * letter + 3 * gap
        let bottom = Self.neck.lowerBound + 0.022, tall = 0.058
        for (i, strokes) in word.enumerated() {
            let a = show.front - total / 2 + Double(i) * (letter + gap)
            item(a, a + letter, painted: painted) { place in
                for s in strokes {
                    ctx.stroke(Path { $0.addLines(s.map { point(bottom + tall * $0.1, place(a + letter * $0.0)) }) },
                               with: .color(Theme.ink), style: line(max(1.4, h * 0.0085)))
                }
            }
        }
    }

    /// Two handles from the neck to the shoulder, either side when it stops.
    private func drawHandles(front: Bool, in ctx: inout GraphicsContext) {
        guard show.handles > 0 else { return }
        for offset in [show.front - 1.5 * .pi, show.front - 0.5 * .pi] {
            let view = remainder(show.view(offset), 2 * .pi)
            // At the very side, as when it stops, both go behind the neck.
            guard (cos(view) > 0.02) == front else { continue }
            func at(_ out: Double, _ u: Double) -> CGPoint { CGPoint(x: cx + out * h * sin(view), y: y(u) + out * h * cos(view) * VaseShape.tilt) }
            let path = Path {
                $0.move(to: at(0.125, 0.905))
                $0.addCurve(to: at(0.245, 0.755), control1: at(0.27, 0.985), control2: at(0.335, 0.87))
            }.trimmedPath(from: 0, to: show.handles)
            // A strap: broad seen from the front, narrow from the side.
            let w = h * (0.026 + 0.022 * abs(cos(view)))
            if offset < show.painted(.glaze) {
                if front { ctx.stroke(path, with: .color(Theme.border), style: line(w + 2)) }
                ctx.stroke(path, with: .color(Self.glaze), style: line(w))
            } else {
                ctx.stroke(path, with: .color(Theme.ink), style: line(w + 3))
                ctx.stroke(path, with: .color(Self.clay), style: line(w - 1))
            }
        }
    }

    // MARK: Round the jar

    private func drawGround(in ctx: inout GraphicsContext) {
        ctx.stroke(Path { $0.move(to: CGPoint(x: 16, y: ground)); $0.addLine(to: CGPoint(x: width - 16, y: ground)) }, with: .color(Theme.ink), style: line(1.8))
        ctx.stroke(FriezeCanvas.greekKey(from: 16, to: width - 16, y: ground + FriezeStyle.bandGap, hooksDown: true), with: .color(Theme.ink), lineWidth: 1)
    }

    private func drawWheel(in ctx: inout GraphicsContext) {
        let r = 0.27 * h, ry = r * VaseShape.tilt, thick = 0.036 * h
        // The post it turns on.
        ctx.fill(Path {
            $0.addLines([CGPoint(x: cx - 0.045 * h, y: wheel), CGPoint(x: cx + 0.045 * h, y: wheel), CGPoint(x: cx + 0.09 * h, y: ground), CGPoint(x: cx - 0.09 * h, y: ground)])
            $0.closeSubpath()
        }, with: .color(Theme.ink))
        for dy in stride(from: thick, through: 0, by: -1) {
            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: wheel - ry + dy, width: 2 * r, height: 2 * ry)), with: .color(Theme.ink))
        }
        let top = CGRect(x: cx - r, y: wheel - ry, width: 2 * r, height: 2 * ry).insetBy(dx: 4, dy: 4 * VaseShape.tilt + 1)
        ctx.stroke(Path(ellipseIn: top), with: .color(Theme.border), lineWidth: 1)
        // Marks on the rim, so you can see it turn.
        for i in 0..<14 {
            let a = remainder(Double(i) * 2 * .pi / 14 - show.turned, 2 * .pi)
            guard abs(a) < 1.5 else { continue }
            let x = cx + r * sin(a), y = wheel + ry * cos(a)
            ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: y + thick * 0.3)); $0.addLine(to: CGPoint(x: x, y: y + thick * 0.75)) },
                       with: .color(Self.clay.opacity(0.35 + 0.65 * cos(a))), style: line(2))
        }
    }

    /// The brush, held from the right. It sweeps up and down for the glaze,
    /// then follows the line of the notes and the tops of the emblems.
    private func drawBrush(in ctx: inout GraphicsContext) {
        let near = show.brushIn
        guard near > 0 else { return }
        let u: Double
        switch show.painting {
        case .figures, .red:
            let x = show.turned.truncatingRemainder(dividingBy: 2 * .pi)
            let k = min(Int(x / show.figureAngle), figures.count - 1)
            let part = x / show.figureAngle - Double(k)
            // Along the notes, or over the top of an emblem.
            u = up(figures[k].emblem.flatMap { emblems[$0] }?.brush(at: part * show.figureAngle)
                ?? flat.point(k, beat: part * figures[k].contour.beats).y)
        case .glaze: u = 0.5 + 0.38 * sin(show.turned * 2.5)
        case nil: u = 0.5
        }
        var tip = point(u, VaseShow.brush)
        tip.x += (1 - near) * 0.6 * h
        tip.y -= (1 - near) * 0.3 * h
        let way = -0.5, c = cos(way), s = sin(way)
        func at(_ along: Double, _ across: Double) -> CGPoint { CGPoint(x: tip.x + (along * c - across * s) * h, y: tip.y + (along * s + across * c) * h) }
        let hair = Path {
            $0.move(to: at(0, 0))
            $0.addQuadCurve(to: at(0.075, 0.013), control: at(0.045, 0.024))
            $0.addLine(to: at(0.075, -0.013))
            $0.addQuadCurve(to: at(0, 0), control: at(0.045, -0.024))
        }
        let handle = Path {
            $0.move(to: at(0.1, 0.011))
            $0.addQuadCurve(to: at(0.5, 0.004), control: at(0.22, 0.02))
            $0.addLine(to: at(0.5, -0.004))
            $0.addQuadCurve(to: at(0.1, -0.011), control: at(0.22, -0.02))
            $0.closeSubpath()
        }
        let collar = Path { $0.addLines([at(0.072, 0.013), at(0.102, 0.011), at(0.102, -0.011), at(0.072, -0.013)]); $0.closeSubpath() }
        // A clay edge keeps it apart from the black jar.
        for p in [hair, handle, collar] { ctx.stroke(p, with: .color(Self.clay), style: line(3)) }
        ctx.fill(handle, with: .color(Theme.ink))
        ctx.fill(collar, with: .color(Theme.border))
        ctx.fill(hair, with: .color(show.painting == .red || show.t > show.paintedBy ? Theme.finishedRidge : Theme.ink))
    }

    /// An olive branch, the winner's, growing up one side.
    private func drawBranch(side: Double, in ctx: inout GraphicsContext) {
        let grown = show.branches
        guard grown > 0 else { return }
        let p0 = (0.31, 0.0), p1 = (0.56, 0.36), p2 = (0.43, 1.02)
        func at(_ s: Double) -> CGPoint {
            let q = 1 - s
            return CGPoint(x: cx + side * h * (q * q * p0.0 + 2 * q * s * p1.0 + s * s * p2.0),
                           y: ground - h * (q * q * p0.1 + 2 * q * s * p1.1 + s * s * p2.1))
        }
        let tip = VaseShow.ease(grown)
        ctx.stroke(Path { $0.addLines((0...30).map { at(tip * Double($0) / 30) }) }, with: .color(Theme.ink), style: line(max(1.6, h * 0.006)))
        for i in 1...11 {
            let s = Double(i) / 11.5
            let open = VaseShow.ease((tip - s) / 0.12)
            guard open > 0 else { continue }
            let p = at(s), q = at(s + 0.01), along = atan2(q.y - p.y, q.x - p.x)
            for lean in [-1.0, 1.0] {
                let a = along + lean * 0.72, long = h * 0.075 * open, wide = h * 0.017 * open
                func leaf(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: p.x + x * cos(a) - y * sin(a), y: p.y + x * sin(a) + y * cos(a)) }
                ctx.fill(Path {
                    $0.move(to: p)
                    $0.addQuadCurve(to: leaf(long, 0), control: leaf(long * 0.45, wide * 1.7))
                    $0.addQuadCurve(to: p, control: leaf(long * 0.45, -wide * 1.7))
                }, with: .color(Theme.ink))
                ctx.stroke(Path { $0.move(to: leaf(long * 0.2, 0)); $0.addLine(to: leaf(long * 0.8, 0)) }, with: .color(Theme.background), lineWidth: 0.8)
            }
        }
    }
}
