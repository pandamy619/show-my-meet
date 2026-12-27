import AppKit

/// The menu bar icon: the panda, then what is going on.
///
/// Drawn as one picture because a menu bar label turns separate parts into one colour. The panda and the time take the
/// colour of the menu bar when they are drawn, the dots keep theirs.
enum StatusImage {
    struct State: Equatable {
        var recordings = 0
        /// The longest recording.
        var time: String?
        var hasQuestion = false
    }

    private static let height: CGFloat = 18
    private static let dot: CGFloat = 7

    static func image(_ state: State) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let time = state.recordings > 0 ? state.time : nil
        let timeWidth = time.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 5 } ?? 0
        let dots = CGFloat(state.recordings) * (dot + 4)
        let width = height + (dots > 0 ? dots + 1 : 0) + timeWidth + (state.hasQuestion ? 19 : 0)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            draw(state, time: time, font: font)
            return true
        }
        // Without it AppKit keeps the first drawing when the menu bar turns from light to dark.
        image.cacheMode = .never
        image.isTemplate = state.recordings == 0 && !state.hasQuestion
        return image
    }

    private static func draw(_ state: State, time: String?, font: NSFont) {
        let square = NSRect(x: 0, y: 0, width: height, height: height)
        NSImage(resource: .menuBarPanda).draw(in: square)
        NSColor.labelColor.set()
        square.fill(using: .sourceAtop)
        var left = height + 5
        for _ in 0..<state.recordings {
            NSColor(resource: .Theme.alert).setFill()
            NSBezierPath(ovalIn: NSRect(x: left, y: (height - dot) / 2, width: dot, height: dot)).fill()
            left += dot + 4
        }
        if let time {
            let text = time as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: left, y: (height - size.height) / 2), withAttributes: attributes)
            left += ceil(size.width) + 5
        }
        if state.hasQuestion {
            let circle = NSRect(x: left, y: 2, width: 14, height: 14)
            NSColor(resource: .Theme.alert).setFill()
            NSBezierPath(ovalIn: circle).fill()
            let mark = "?" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor(resource: .Theme.onAlert),
            ]
            let size = mark.size(withAttributes: attributes)
            mark.draw(
                at: NSPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2),
                withAttributes: attributes)
        }
    }
}
