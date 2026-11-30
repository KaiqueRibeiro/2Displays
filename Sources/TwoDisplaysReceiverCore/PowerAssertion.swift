import Foundation
import IOKit.pwr_mgt
import TwoDisplaysKit

/// Keeps the iMac's screen awake while a session is on, like a video player does. Released when
/// the object goes away (end of session, app quit). Inside the tests it refuses to start.
public final class PowerAssertion {
    public enum AssertionError: Error, CustomStringConvertible {
        case failed(Int32)

        public var description: String {
            switch self {
            case .failed(let status): "o macOS recusou manter a tela acesa (IOReturn \(status))"
            }
        }
    }

    private var id = IOPMAssertionID(0)

    public init(reason: String) throws {
        try TestEnvironment.refuseInTests("o controle de energia do Mac")
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        guard status == kIOReturnSuccess else { throw AssertionError.failed(status) }
    }

    deinit {
        IOPMAssertionRelease(id)
    }
}
