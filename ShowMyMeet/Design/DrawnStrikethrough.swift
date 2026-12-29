import SwiftUI

/// Crosses a text out from its beginning to its end, line after line.
struct DrawnStrikethrough: TextRenderer {
    /// 0: not crossed out, 1: all of it.
    var progress: Double
    let color: Color

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let widths = Self.widths(
            layout.enumerated().map { index, line in
                // The space a line is broken at is not crossed out.
                let space = index < layout.count - 1 ? line.last?.last?.typographicBounds.width ?? 0 : 0
                return line.typographicBounds.width - space
            }, progress: progress)
        for (line, width) in zip(layout, widths) {
            context.draw(line)
            let bounds = line.typographicBounds
            // The middle of the small letters.
            let stroke = CGRect(x: bounds.origin.x, y: bounds.origin.y - bounds.ascent * 0.3, width: width, height: 1)
            context.fill(Path(stroke), with: .color(color))
        }
    }

    /// How much of every line is crossed out.
    static func widths(_ lines: [CGFloat], progress: Double) -> [CGFloat] {
        var left = lines.reduce(0, +) * min(max(progress, 0), 1)
        return lines.map { line in
            let width = min(left, line)
            left -= width
            return width
        }
    }
}
