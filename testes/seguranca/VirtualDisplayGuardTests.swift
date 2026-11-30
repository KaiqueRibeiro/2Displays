import Testing
import TwoDisplaysKit
@testable import TwoDisplaysSenderCore

/// Inside the tests, the real virtual display and the display configuration are refused.
@Suite("Virtual display guard")
@MainActor
struct VirtualDisplayGuardTests {
    @Test("start() refuses to create a real virtual display")
    func startRefused() {
        let controller = VirtualDisplayController()
        #expect(throws: TestEnvironmentError.realResourceInTests("o monitor virtual")) {
            try controller.start()
        }
        #expect(!controller.isRunning)
        #expect(controller.displayID == nil)
    }

    @Test("Changing a display mode is refused")
    func setModeRefused() {
        #expect(throws: TestEnvironmentError.self) {
            try DisplayInspector.setMode(
                points: PixelSize(width: 2048, height: 1152),
                pixels: PixelSize(width: 4096, height: 2304),
                on: 1
            )
        }
    }

    @Test("stop() without a display does nothing")
    func stopIdle() {
        let controller = VirtualDisplayController()
        controller.stop()
        #expect(!controller.isRunning)
    }
}
