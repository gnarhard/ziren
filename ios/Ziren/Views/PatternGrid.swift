import SwiftUI

/// The pattern editor's grid: beats across and half steps up, with the
/// pattern's ridge drawn on it, so a note's pitch and length can be read off
/// the lines. The root is always on it, with a line to spare above and below
/// what is sung.
nonisolated struct PatternGrid: Equatable, Sendable {
    /// The box the lines are drawn in, inside the panel.
    var plot: CGRect
    /// The lowest and highest line, in half steps from the root.
    var low: Int
    var high: Int
    /// The beats across. An empty pattern gets four, so there is still a grid.
    var beats: Double
    /// Room left of the lines for the note names.
    var gutter: CGFloat

    /// The space kept clear at the top and on the right.
    static let pad: CGFloat = 12
    /// The fewest half steps shown, so a pattern on one note isn't one bare line.
    static let leastSpan = 7

    init(_ contour: Contour, in size: CGSize, gutter: CGFloat = 34, footer: CGFloat = 18) {
        low = Int(min(contour.lo, 0).rounded(.down)) - 1
        high = max(Int(max(contour.hi, 0).rounded(.up)) + 1, low + Self.leastSpan)
        beats = contour.beats > 0 ? contour.beats : 4
        self.gutter = gutter
        plot = CGRect(x: gutter, y: Self.pad, width: max(1, size.width - gutter - Self.pad),
                      height: max(1, size.height - Self.pad - footer))
    }

    /// The height of one half step.
    var row: CGFloat { plot.height / CGFloat(high - low) }

    func x(_ beat: Double) -> CGFloat { plot.minX + CGFloat(beat / beats) * plot.width }

    /// Where a pitch sits, in half steps from the root.
    func y(_ pitch: Double) -> CGFloat { plot.maxY - CGFloat((pitch - Double(low)) / Double(high - low)) * plot.height }

    /// The beat under a point, for a tap.
    func beat(at x: CGFloat) -> Double { Double((x - plot.minX) / plot.width) * beats }

    /// A ridge canvas lies over the panel from here to its right edge, and
    /// with `ridgeStyle` its line falls on the grid.
    var ridgeInset: CGFloat { gutter - Self.pad }
}

extension PatternGrid {
    /// The style that draws `contour` on the grid: its lowest pitch on that
    /// pitch's line, its highest on that one's, its beats across the plot.
    func ridgeStyle(_ contour: Contour, height: CGFloat) -> RidgeStyle {
        let h = Double(max(1, height))
        return RidgeStyle(pad: Double(Self.pad), amp: contour.range / Double(high - low) * Double(plot.height) / h, shift: 0,
                          line: 2, currentLine: 3, base: Double(y(contour.lo)) / h)
    }
}

/// The grid's lines and labels, incised in the glaze. Half steps are thin
/// lines, the root's and each octave's stronger. Beats are thin lines, and
/// each note starts on a dashed one. Note names run down the left: the root
/// in bright clay, the notes the pattern uses in white.
struct PatternGridLines: View {
    var grid: PatternGrid
    /// The root as a MIDI note.
    var root: Int
    /// The pitches the pattern uses, in half steps from the root.
    var used: Set<Int>
    /// The beat each note starts on.
    var starts: [Double]
    /// The selected note's beats, shaded.
    var selected: ClosedRange<Double>?

    var body: some View {
        let font = Theme.mono(10, relativeTo: .caption2)
        return Canvas { ctx, _ in
            let p = grid.plot
            if let selected {
                let x0 = grid.x(max(0, selected.lowerBound)), x1 = grid.x(min(grid.beats, selected.upperBound))
                ctx.fill(Path(CGRect(x: x0, y: p.minY, width: max(0, x1 - x0), height: p.height)), with: .color(Theme.well))
            }

            // Beats, and half beats where there is room for them.
            func upright(_ beat: Double, _ color: Color, dash: [CGFloat] = []) {
                let x = grid.x(beat).rounded() + 0.5
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: p.minY)); $0.addLine(to: CGPoint(x: x, y: p.maxY)) },
                           with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dash))
            }
            let beatWidth = p.width / CGFloat(grid.beats)
            if beatWidth >= 20 {
                for b in 0..<Int(grid.beats.rounded(.up)) where Double(b) + 0.5 < grid.beats {
                    upright(Double(b) + 0.5, Theme.divider.opacity(0.5))
                }
            }
            for b in 0...Int(grid.beats.rounded(.down)) { upright(Double(b), Theme.divider) }
            upright(grid.beats, Theme.divider)

            // Half steps.
            for pitch in grid.low...grid.high {
                let y = grid.y(Double(pitch)).rounded() + 0.5
                let color = pitch == 0 ? Theme.border : pitch % 12 == 0 ? Theme.border.opacity(0.6) : Theme.divider
                ctx.stroke(Path { $0.move(to: CGPoint(x: p.minX, y: y)); $0.addLine(to: CGPoint(x: p.maxX, y: y)) },
                           with: .color(color), lineWidth: 1)
            }

            // Where each note starts, over the beat lines.
            for s in starts where s > 0 && s < grid.beats { upright(s, Theme.border.opacity(0.8), dash: [3, 3]) }

            // Note names: the root, then the pattern's notes, then the rest
            // when the lines are far enough apart to take them.
            var taken: [CGFloat] = []
            func name(_ pitch: Int, _ color: Color) {
                let y = grid.y(Double(pitch))
                guard !taken.contains(where: { abs($0 - y) < 11 }) else { return }
                taken.append(y)
                ctx.draw(Text(Music.noteName(root + pitch)).font(font).foregroundStyle(color),
                         at: CGPoint(x: p.minX - 6, y: y), anchor: .trailing)
            }
            name(0, Theme.gold)
            for pitch in used.sorted() where (grid.low...grid.high).contains(pitch) { name(pitch, Theme.text) }
            if grid.row >= 15 {
                for pitch in grid.low...grid.high { name(pitch, Theme.secondary.opacity(0.7)) }
            }

            // Each beat's number under the line it starts on, thinned out
            // when beats are narrow.
            let every = max(1, Int((16 / beatWidth).rounded(.up)))
            for b in stride(from: 0, to: Int(grid.beats.rounded(.up)), by: every) {
                ctx.draw(Text("\(b + 1)").font(font).foregroundStyle(Theme.secondary),
                         at: CGPoint(x: grid.x(Double(b)), y: p.maxY + 3), anchor: .top)
            }
        }
        .accessibilityHidden(true)
    }
}
