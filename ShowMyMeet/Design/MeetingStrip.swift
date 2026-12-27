import SwiftUI

/// The strip of a meeting: the owner grows up from the middle, the others down.
struct MeetingStrip: View {
    let levels: MeetingLevels
    private static let step: CGFloat = 4
    private static let bar: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let count = Int(size.width / Self.step)
            draw(
                MeetingLevels.bars(levels.microphone, count: count), color: Color(.Theme.me), up: true, in: context,
                size: size)
            draw(
                MeetingLevels.bars(levels.app, count: count), color: Color(.Theme.others), up: false, in: context,
                size: size)
        }
        .frame(height: 54)
        .accessibilityElement()
        .accessibilityLabel(Text("Loudness of the meeting"))
    }

    private func draw(_ bars: [Float], color: Color, up: Bool, in context: GraphicsContext, size: CGSize) {
        let middle = size.height / 2
        let tallest = middle - 2
        var path = Path()
        for (index, level) in bars.enumerated() {
            let height = max(1.5, CGFloat(level) * tallest)
            let top = up ? middle - 1.5 - height : middle + 1.5
            path.addRect(CGRect(x: CGFloat(index) * Self.step, y: top, width: Self.bar, height: height))
        }
        context.fill(path, with: .color(color))
    }
}

struct StripLegend: View {
    let app: String

    var body: some View {
        HStack(spacing: 16) {
            item(Text("You, microphone"), Color(.Theme.me))
            item(Text("Others, \(app)"), Color(.Theme.others))
        }
        .font(.callout)
        .foregroundStyle(Color(.Theme.textSecondary))
    }

    private func item(_ text: Text, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            text
        }
    }
}
