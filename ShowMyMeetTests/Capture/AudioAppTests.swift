import Foundation
import Testing

@testable import ShowMyMeet

struct AudioAppTests {
    private func process(_ id: UInt32, _ path: String, microphone: Bool = false, sound: Bool = false) -> AudioProcess {
        AudioProcess(
            objectID: id, pid: Int32(id), executablePath: path, usesMicrophone: microphone, playsSound: sound)
    }

    private func grouped(_ processes: [AudioProcess]) -> [AudioApp] {
        AudioApp.grouped(processes, excluding: 99) { path in
            SourceApp(bundleID: path, name: URL(filePath: path).deletingPathExtension().lastPathComponent)
        }
    }

    @Test func helpersBelongToTheOutermostApp() {
        let apps = grouped([
            process(
                2, "/Applications/zoom.us.app/Contents/Frameworks/ZoomMeeting.app/Contents/MacOS/ZoomMeeting",
                sound: true),
            process(1, "/Applications/zoom.us.app/Contents/MacOS/zoom.us", microphone: true),
        ])
        #expect(apps.map(\.id) == ["/Applications/zoom.us.app"])
        #expect(apps.first?.processes == [1, 2])
        #expect(apps.first?.usesMicrophone == true)
        #expect(apps.first?.playsSound == true)
    }

    @Test func leavesOutItselfDaemonsAndQuietSystemAgents() {
        let agent = "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"
        #expect(
            grouped([
                process(99, "/Applications/Show My Meet.app/Contents/MacOS/ShowMyMeet", sound: true),
                process(3, "/usr/libexec/avconferenced", sound: true), process(4, agent),
            ]).isEmpty)
        #expect(grouped([process(4, agent, sound: true)]).count == 1)
    }

    @Test func appsAreSortedByName() {
        let apps = grouped([
            process(1, "/Applications/zoom.us.app/Contents/MacOS/zoom.us"),
            process(2, "/Applications/Telegram.app/Contents/MacOS/Telegram"),
        ])
        #expect(apps.map(\.source.name) == ["Telegram", "zoom.us"])
    }
}
