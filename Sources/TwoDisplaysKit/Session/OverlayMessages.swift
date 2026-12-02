import Foundation

/// The sender's numbers of each second, sent to the receiver for its overlay (#11): the same
/// snapshot the sender's window shows, and the interface in use.
public struct SenderStats: Codable, Equatable, Sendable {
    public static let maxInterfaceLength = 40
    /// More frames than this in a second is not a real count.
    static let maxCount = 100_000

    public var snapshot: SessionSnapshot
    /// "Wi-Fi (en0)", "cabo (en5)": the kind of link and the interface name, nothing personal.
    public var interface: String?

    public init(snapshot: SessionSnapshot, interface: String?) {
        self.snapshot = snapshot
        self.interface = interface.map { String($0.prefix(Self.maxInterfaceLength)) }
    }

    /// The delays (ms) may be a little negative: ScreenCaptureKit's display time of a frame can be
    /// a few ms after the moment it is handed over, so a fast step (the lossless pieces through the
    /// cable, #19) measures below zero. Beyond this, a delay is not a measurement.
    static let delayRange = -1_000_000.0..<1_000_000_000.0

    /// Finite numbers of a plausible size (counts, time, bitrate and queue never negative);
    /// anything else is refused before use.
    public func validate() throws {
        func require(_ condition: Bool, _ detail: String) throws {
            guard condition else { throw ProtocolError.malformedPayload(.senderStats, detail) }
        }
        let s = snapshot
        let counts = [s.framesCaptured, s.framesSent, s.framesDropped, s.framesReported, s.framesDisplayed, s.keyFrames ?? 0]
        try require(counts.allSatisfy { (0...Self.maxCount).contains($0) }, "contagem fora do esperado")
        try require(s.queuedBytes >= 0, "fila negativa")
        let amounts = [s.seconds, s.megabits] + [s.clockUncertainty].compactMap { $0 }
        try require(amounts.allSatisfy { $0.isFinite && $0 >= 0 && $0 < 1e9 }, "número inválido")
        let delays = [s.captureToEncodedP50, s.captureToArrivalP95, s.captureToDisplayedP50, s.captureToDisplayedP95].compactMap { $0 }
        try require(delays.allSatisfy { $0.isFinite && Self.delayRange.contains($0) }, "atraso inválido")
        try require((interface?.count ?? 0) <= Self.maxInterfaceLength, "interface longa demais")
        // The sender never sends the screen's changes to the iMac (#18); if they come, they are checked.
        try require(s.damage?.validate() ?? true, "mudanças da tela fora do esperado")
    }

    /// The overlay's numbers for one second, or nil when the receiver would refuse them: the
    /// overlay is not worth a session (#19, two lossless sessions dropped over a negative delay).
    public static func shareable(_ snapshot: SessionSnapshot, interface: String?) -> SenderStats? {
        var shared = snapshot
        // Only the session summary keeps the screen's changes (#18).
        shared.damage = nil
        let stats = SenderStats(snapshot: shared, interface: interface)
        return (try? stats.validate()) != nil ? stats : nil
    }
}

/// The sender asks the receiver to show or hide the overlay (the checkbox in its window).
public struct OverlayCommand: Codable, Equatable, Sendable {
    public var show: Bool

    public init(show: Bool) {
        self.show = show
    }
}
