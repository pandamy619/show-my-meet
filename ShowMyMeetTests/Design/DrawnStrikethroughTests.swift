import Testing

@testable import ShowMyMeet

struct DrawnStrikethroughTests {
    @Test func linesAreCrossedOutOneAfterAnother() {
        #expect(DrawnStrikethrough.widths([100, 60], progress: 0) == [0, 0])
        #expect(DrawnStrikethrough.widths([100, 60], progress: 0.5) == [80, 0])
        #expect(DrawnStrikethrough.widths([100, 60], progress: 0.75) == [100, 20])
        #expect(DrawnStrikethrough.widths([100, 60], progress: 1) == [100, 60])
        #expect(DrawnStrikethrough.widths([], progress: 1).isEmpty)
    }
}
