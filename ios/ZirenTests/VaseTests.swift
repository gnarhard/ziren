import SwiftUI
import Testing
@testable import Ziren

@Suite struct VaseTests {
    private func figure(_ top: Float) -> FriezeFigure { FriezeFigure(contour: Contour(peaks: [0, top])) }
    private let times = stride(from: 0.0, through: VaseShow.end, by: 0.05)

    @Test func aShortRoutineGoesRoundMoreThanOnce() {
        #expect(VaseShow.around((0..<5).map { _ in figure(1) }).count == 10)
        #expect(VaseShow.around((0..<6).map { _ in figure(1) }).count == 6)
        // In the order it was sung.
        let two = [figure(0.2), figure(1)]
        #expect(VaseShow.around(two) == two + two + two)
        // A long one is thinned, first and last kept.
        let long = (0..<40).map { figure(Float($0) / 40) }
        let round = VaseShow.around(long)
        #expect(round.count == VaseShow.many)
        #expect(round.first == long.first && round.last == long.last)
        // Nothing to draw still makes a jar.
        #expect(VaseShow.around([]).count == VaseShow.few)
    }

    @Test(arguments: [6, 7, 10, 12]) func theWheelTurnsOneWayAndStops(figures: Int) {
        let turns = times.map { VaseShow(figures: figures, t: $0).turned }
        #expect(zip(turns, turns.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 })
        #expect(VaseShow(figures: figures, t: VaseShow.stop).turned == VaseShow(figures: figures, t: 60).turned)
        // Even where it starts to slow.
        let a = VaseShow(figures: figures, t: VaseShow.slowFrom - 0.001).turned, b = VaseShow(figures: figures, t: VaseShow.slowFrom + 0.001).turned
        #expect(b - a < 0.02)
    }

    @Test(arguments: [6, 7, 10, 12]) func endsPaintedWithTheLastExerciseInFront(figures: Int) {
        let end = VaseShow(figures: figures, t: VaseShow.end)
        for coat in [VaseShow.Coat.glaze, .figures, .red] { #expect(end.painted(coat) >= 2 * .pi) }
        #expect(end.painting == nil)
        #expect(abs(remainder(end.view(end.front), 2 * .pi)) < 1e-9)
        #expect(end.hop == 0 && abs(end.squash) < 0.05 && end.branches == 1 && end.handles == 1)
        #expect(abs(end.thrown - 1) < 1e-6)
    }

    @Test func coatsGoOnInOrder() {
        #expect(VaseShow(figures: 6, t: VaseShow.paintFrom).painted(.glaze) == 0)
        #expect(VaseShow(figures: 6, t: 0).painting == nil)
        var seen: [VaseShow.Coat] = []
        for t in times {
            let show = VaseShow(figures: 6, t: t)
            if let c = show.painting, c != seen.last { seen.append(c) }
            // Nothing goes red before it has been painted.
            #expect(show.painted(.red) <= show.painted(.figures) && show.painted(.figures) <= show.painted(.glaze))
        }
        #expect(seen == [.glaze, .figures, .red])
        // The brush leaves when the last figure is red.
        let last = VaseShow(figures: 6, t: 0).paintedBy
        #expect(VaseShow(figures: 6, t: last - 0.02).painting == .red)
        #expect(VaseShow(figures: 6, t: last + 0.02).painting == nil)
    }

    @Test func aLumpBecomesAJar() {
        let lump = VaseShape(thrown: 0), jar = VaseShape(thrown: 1)
        #expect(lump.height < jar.height / 2)
        #expect(lump.radius(1) < 0.1)
        // A belly between a narrow foot and a narrow neck, and a lip.
        #expect(jar.radius(0.54) > 0.35)
        #expect(jar.radius(0.075) < 0.12 && jar.radius(0.88) < 0.15)
        #expect(jar.radius(1) > jar.radius(0.9))
        // Looking down, more of the shoulder shows than of the underside.
        #expect(jar.edge(0.75) > .pi / 2 && jar.edge(0.2) < .pi / 2)
    }

    /// A frieze round the jar with room for `figures`, and points to a radian and to the band.
    private func band(_ figures: Int) -> (flat: FriezeLayout, across: Double, up: Double) {
        var flat = FriezeLayout(figures: (0..<figures).map { _ in figure(0) }, minX: 0, width: 2 * .pi, ground: 0, unit: 0.8, plinth: 0.2, lo: 0)
        flat.ceiling = -1
        return (flat, 130, 95)
    }

    @MainActor @Test(arguments: [6, 12], [FriezeEmblem.video, .audio, .text]) func anEmblemFitsItsPlaceOnTheJar(figures: Int, emblem: FriezeEmblem) throws {
        let (flat, across, up) = band(figures)
        let e = try #require(VaseEmblem(emblem, on: flat, across: across, up: up, incision: 1.2))
        let points = e.solid.joined().joined()
        // Between its neighbours, over the base and under the top of the band.
        #expect(points.allSatisfy { $0.x >= -1e-6 && $0.x <= flat.figureWidth + 1e-6 })
        #expect(points.allSatisfy { $0.y >= -1 && $0.y <= -0.2 + 1 / up })
        // As wide for its height as it is drawn, though across is an angle.
        let place = try #require(EmblemArt.of(emblem).place(in: flat, slot: 0, across: across, up: up))
        #expect(abs(place.a * across - place.d * up) < 1e-9)
        // Close enough together to bend: no side is longer than two points or so.
        for loop in e.solid.joined() {
            #expect(zip(loop, loop.dropFirst()).allSatisfy { hypot(($1.x - $0.x) * across, ($1.y - $0.y) * up) < 3 })
        }
    }

    @MainActor @Test func theBrushGoesOverTheTopOfAnEmblem() throws {
        let (flat, across, up) = band(6)
        func heights(_ emblem: FriezeEmblem) throws -> [Double] {
            let e = try #require(VaseEmblem(emblem, on: flat, across: across, up: up, incision: 1.2))
            return (0...100).map { -e.brush(at: flat.figureWidth * Double($0) / 100) }
        }
        for emblem in [FriezeEmblem.video, .audio, .text] {
            let h = try heights(emblem)
            // On the base at both ends, never under it or off the band.
            #expect(abs(h[0] - 0.2) < 0.01 && abs(h[100] - 0.2) < 0.01)
            #expect(h.allSatisfy { $0 > 0.19 && $0 < 1 })
            #expect(h.max()! > 0.75)
        }
        // The stone is highest in the middle, the bird at its head, on the right.
        let stone = try heights(.text), bird = try heights(.audio)
        #expect(abs(stone.firstIndex(of: stone.max()!)! - 50) <= 2)
        #expect(bird.firstIndex(of: bird.max()!)! > 52)
    }

    @MainActor @Test func aPathBecomesPointsCloseTogether() {
        let square = Path(CGRect(x: 0, y: 0, width: 10, height: 10)).points(every: 1)
        #expect(square.count == 1 && square[0].count == 41)
        let round = Path(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10)).points(every: 1)
        #expect(round[0].allSatisfy { abs(hypot($0.x, $0.y) - 5) < 0.01 })
    }
}
