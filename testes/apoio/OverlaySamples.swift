import Foundation
import TwoDisplaysKit

/// Fictitious numbers for the overlay's tests (#11): made up, never from a real session.
public enum OverlaySamples {
    /// One second of the sender, with round fictitious values.
    public static func snapshot(
        second: Double = 1, captured: Int = 60, dropped: Int = 0, megabits: Double = 12.5, encode: Double? = 14,
        arrival: Double? = 31, displayedP50: Double? = 62, displayedP95: Double? = 70, keyFrames: Int? = 0
    ) -> SessionSnapshot {
        SessionSnapshot(
            seconds: second, framesCaptured: captured, framesSent: captured - dropped, framesDropped: dropped, megabits: megabits,
            captureToEncodedP50: encode, captureToArrivalP95: arrival, captureToDisplayedP50: displayedP50, captureToDisplayedP95: displayedP95,
            framesReported: captured - dropped, framesDisplayed: captured - dropped, queuedBytes: 0, clockUncertainty: 1, keyFrames: keyFrames
        )
    }

    public static func senderStats(megabits: Double = 12.5, interface: String? = "Wi-Fi (en0)") -> SenderStats {
        SenderStats(snapshot: snapshot(megabits: megabits), interface: interface)
    }

    /// Five fictitious seconds: a Wi-Fi spike in the third (drops, a key frame and a slow p95).
    public static var fiveSeconds: [SenderStats] {
        [
            SenderStats(snapshot: snapshot(second: 1, keyFrames: 1), interface: "Wi-Fi (en0)"),
            SenderStats(snapshot: snapshot(second: 2), interface: "Wi-Fi (en0)"),
            SenderStats(snapshot: snapshot(second: 3, dropped: 4, megabits: 18.2, encode: 16, arrival: 210, displayedP50: 90, displayedP95: 240, keyFrames: 1), interface: "Wi-Fi (en0)"),
            SenderStats(snapshot: snapshot(second: 4), interface: "Wi-Fi (en0)"),
            SenderStats(snapshot: snapshot(second: 5, megabits: 11.8), interface: "Wi-Fi (en0)"),
        ]
    }

    /// The overlay with the five seconds and the iMac's own fictitious numbers.
    public static var stats: OverlayStats {
        OverlayStats(sender: fiveSeconds, receivedFPS: 60, decodedFPS: 60, displayedFPS: 58, decodeMilliseconds: 4.2, decodeMaxMilliseconds: 9.6)
    }
}
