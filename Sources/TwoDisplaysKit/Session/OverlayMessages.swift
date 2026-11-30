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

    /// Finite, non-negative numbers of a plausible size; anything else is refused before use.
    public func validate() throws {
        func require(_ condition: Bool, _ detail: String) throws {
            guard condition else { throw ProtocolError.malformedPayload(.senderStats, detail) }
        }
        let s = snapshot
        let counts = [s.framesCaptured, s.framesSent, s.framesDropped, s.framesReported, s.framesDisplayed, s.keyFrames ?? 0]
        try require(counts.allSatisfy { (0...Self.maxCount).contains($0) }, "contagem fora do esperado")
        try require(s.queuedBytes >= 0, "fila negativa")
        let values = [s.seconds, s.megabits] + [s.captureToEncodedP50, s.captureToArrivalP95, s.captureToDisplayedP50, s.captureToDisplayedP95, s.clockUncertainty].compactMap { $0 }
        try require(values.allSatisfy { $0.isFinite && $0 >= 0 && $0 < 1e9 }, "número inválido")
        try require((interface?.count ?? 0) <= Self.maxInterfaceLength, "interface longa demais")
        // The sender never sends the screen's changes to the iMac (#18); if they come, they are checked.
        try require(s.damage?.validate() ?? true, "mudanças da tela fora do esperado")
    }
}

/// The sender asks the receiver to show or hide the overlay (the checkbox in its window).
public struct OverlayCommand: Codable, Equatable, Sendable {
    public var show: Bool

    public init(show: Bool) {
        self.show = show
    }
}
