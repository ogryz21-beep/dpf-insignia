import SwiftUI

/// Przekrój filtra DPF: okrągły wkład z kwadratowymi kanalikami.
/// Kanaliki zapełniają się sadzą zgodnie z ruchem wskazówek zegara, a podczas wypalania żarzą się.
struct FilterGauge: View {
    /// 0...1, nil = jeszcze bez odczytu.
    let fill: Double?
    let burning: Bool
    let dimmed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Cell {
        let x: Double
        let y: Double
        let plugged: Bool
        let seed: Double
    }

    private static let perSide = 25

    /// Kanaliki uporządkowane według kąta, od godziny dwunastej.
    private static let cells: [Cell] = {
        var list: [(angle: Double, cell: Cell)] = []
        let half = Double(perSide - 1) / 2
        for row in 0..<perSide {
            for column in 0..<perSide {
                let x = (Double(column) - half) / half
                let y = (Double(row) - half) / half
                let radius = (x * x + y * y).squareRoot()
                guard radius > 0.60, radius < 1.03 else { continue }
                var angle = atan2(x, -y)
                if angle < 0 { angle += 2 * Double.pi }
                let noise = sin(Double(row * 31 + column * 17) * 12.9898) * 43758.5453
                list.append((angle, Cell(x: x, y: y, plugged: (row + column) % 2 == 0, seed: noise - noise.rounded(.down))))
            }
        }
        return list.sorted { $0.angle < $1.angle }.map { $0.cell }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !burning || reduceMotion)) { timeline in
            Canvas { context, size in
                draw(&context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        let side = min(size.width, size.height)
        let pitch = side / Double(Self.perSide)
        let reach = (side - pitch) / 2
        let edge = pitch * 0.80
        let full = Int((Double(Self.cells.count) * min(1, max(0, fill ?? 0))).rounded())

        for (index, cell) in Self.cells.enumerated() {
            let rect = CGRect(x: size.width / 2 + cell.x * reach - edge / 2,
                              y: size.height / 2 + cell.y * reach - edge / 2,
                              width: edge, height: edge)
            context.fill(Path(roundedRect: rect, cornerRadius: edge * 0.18),
                         with: .color(color(cell, filled: index < full, time: time)))
        }
    }

    private func color(_ cell: Cell, filled: Bool, time: Double) -> Color {
        guard filled else { return Color.white.opacity(cell.plugged ? 0.085 : 0.05) }
        if burning {
            let pulse = reduceMotion ? 0.6 : 0.5 + 0.5 * sin(time * (1.4 + cell.seed * 2.2) + cell.seed * 40)
            return Color(red: 1, green: 0.30 + 0.42 * pulse, blue: 0.08 + 0.16 * pulse)
        }
        return (fill ?? 0) >= 0.9
            ? Theme.amber.opacity(cell.plugged ? 1 : 0.72)
            : Theme.ceramic.opacity(cell.plugged ? 0.86 : 0.56)
    }
}
