import Foundation

/// The messages of the network probe (Phase 0). Phase 1 adds video on the reserved types.
public enum Message: Equatable, Sendable {
    case hello(Hello)
    case ping(Ping)
    case pong(Pong)
    case stats(ReceiverReport)
    case probeData(ProbeData)
    case videoFrame(VideoFrame)
    case keyframeRequest(KeyframeRequest)
    case frameAck(FrameAck)
    case pairing(PairingMessage)
    case senderStats(SenderStats)
    case overlay(OverlayCommand)
    case tileUpdate(TileUpdate)
    case verify(VerifyRequest)
    case verifyResult(VerifyResult)

    public var type: MessageType {
        switch self {
        case .hello: .hello
        case .ping: .ping
        case .pong: .pong
        case .stats: .stats
        case .probeData: .probeData
        case .videoFrame: .videoFrame
        case .keyframeRequest: .keyframeRequest
        case .frameAck: .frameAck
        case .pairing: .pairing
        case .senderStats: .senderStats
        case .overlay: .overlay
        case .tileUpdate: .tileUpdate
        case .verify: .verify
        case .verifyResult: .verifyResult
        }
    }

    public func frame() throws -> Frame {
        let payload: Data
        switch self {
        case .hello(let hello): payload = try Self.jsonEncoder.encode(hello)
        case .ping(let ping): payload = ping.encoded()
        case .pong(let pong): payload = pong.encoded()
        case .stats(let report): payload = try Self.jsonEncoder.encode(report)
        case .probeData(let data): payload = data.encoded()
        case .videoFrame(let frame): payload = frame.encoded()
        case .keyframeRequest(let request): payload = request.encoded()
        case .frameAck(let ack): payload = ack.encoded()
        case .pairing(let message): payload = try Self.jsonEncoder.encode(message)
        case .senderStats(let stats): payload = try Self.jsonEncoder.encode(stats)
        case .overlay(let command): payload = try Self.jsonEncoder.encode(command)
        case .tileUpdate(let update): payload = update.encoded()
        case .verify(let request): payload = request.encoded()
        case .verifyResult(let result): payload = result.encoded()
        }
        guard payload.count <= type.maximumPayload else {
            throw ProtocolError.tooLarge(type: type.rawValue, length: UInt32(clamping: payload.count), limit: type.maximumPayload)
        }
        return Frame(type: type, payload: payload)
    }

    public func encoded() throws -> Data {
        try frame().encoded()
    }

    public init(frame: Frame) throws {
        switch frame.type {
        case .hello: self = .hello(try Self.decodeJSON(Hello.self, frame))
        case .ping: self = .ping(try Ping(payload: frame.payload))
        case .pong: self = .pong(try Pong(payload: frame.payload))
        case .stats: self = .stats(try Self.decodeJSON(ReceiverReport.self, frame))
        case .probeData: self = .probeData(try ProbeData(payload: frame.payload))
        case .videoFrame: self = .videoFrame(try VideoFrame(payload: frame.payload))
        case .keyframeRequest: self = .keyframeRequest(try KeyframeRequest(payload: frame.payload))
        case .frameAck: self = .frameAck(try FrameAck(payload: frame.payload))
        case .pairing:
            let message = try Self.decodeJSON(PairingMessage.self, frame)
            try message.validate()
            self = .pairing(message)
        case .senderStats:
            let stats = try Self.decodeJSON(SenderStats.self, frame)
            try stats.validate()
            self = .senderStats(stats)
        case .overlay:
            self = .overlay(try Self.decodeJSON(OverlayCommand.self, frame))
        case .tileUpdate: self = .tileUpdate(try TileUpdate(payload: frame.payload))
        case .verify: self = .verify(try VerifyRequest(payload: frame.payload))
        case .verifyResult: self = .verifyResult(try VerifyResult(payload: frame.payload))
        }
    }

    private static let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static func decodeJSON<T: Decodable>(_ type: T.Type, _ frame: Frame) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: frame.payload)
        } catch {
            throw ProtocolError.malformedPayload(frame.type, "JSON inválido")
        }
    }
}

/// First message of each side: who it is and the state of the system, read only.
public struct Hello: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case sender
        case listener
    }

    public var role: Role
    public var probeVersion: String
    public var osVersion: String
    public var architecture: String
    public var system: SystemState?
    /// The apps' video session (#9): the sender proposes, the receiver answers with what it
    /// accepted, or nil when it refuses. The probes leave it out.
    public var video: VideoOffer?
    /// Why the receiver refused the session (in Portuguese, for the sender's window).
    public var refusal: String?

    public init(role: Role, probeVersion: String, osVersion: String, architecture: String, system: SystemState?, video: VideoOffer? = nil, refusal: String? = nil) {
        self.role = role
        self.probeVersion = probeVersion
        self.osVersion = osVersion
        self.architecture = architecture
        self.system = system
        self.video = video
        self.refusal = refusal
    }
}

/// Times are `MonotonicClock` nanoseconds of the machine that wrote them.
public struct Ping: Equatable, Sendable {
    public static let size = 12

    public var sequence: UInt32
    public var sentAt: UInt64

    public init(sequence: UInt32, sentAt: UInt64) {
        self.sequence = sequence
        self.sentAt = sentAt
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.size)
        writer.write(sequence)
        writer.write(sentAt)
        return writer.data
    }

    init(payload: Data) throws {
        guard payload.count == Self.size else {
            throw ProtocolError.malformedPayload(.ping, "\(payload.count) bytes, esperado \(Self.size)")
        }
        var reader = ByteReader(payload)
        sequence = try reader.readUInt32()
        sentAt = try reader.readUInt64()
    }
}

/// The reply to a ping: its time of sending (sender clock) and the times on the listener clock.
public struct Pong: Equatable, Sendable {
    public static let size = 28

    public var sequence: UInt32
    public var pingSentAt: UInt64
    public var receivedAt: UInt64
    public var sentAt: UInt64

    public init(sequence: UInt32, pingSentAt: UInt64, receivedAt: UInt64, sentAt: UInt64) {
        self.sequence = sequence
        self.pingSentAt = pingSentAt
        self.receivedAt = receivedAt
        self.sentAt = sentAt
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.size)
        writer.write(sequence)
        writer.write(pingSentAt)
        writer.write(receivedAt)
        writer.write(sentAt)
        return writer.data
    }

    init(payload: Data) throws {
        guard payload.count == Self.size else {
            throw ProtocolError.malformedPayload(.pong, "\(payload.count) bytes, esperado \(Self.size)")
        }
        var reader = ByteReader(payload)
        sequence = try reader.readUInt32()
        pingSentAt = try reader.readUInt64()
        receivedAt = try reader.readUInt64()
        sentAt = try reader.readUInt64()
    }
}

/// Which measurement a probe message belongs to.
public enum ProbePhase: UInt8, Codable, Sendable, CaseIterable {
    case throughput = 1
    case video = 2
    /// Real encoded video, decoded on arrival (issue #3).
    case liveVideo = 3
    /// The apps' video session (#9): the receiver reports every second.
    case session = 4
}

/// Filler traffic: a small header and zero padding up to the size being simulated.
/// The padding is not kept after decoding, only its length.
public struct ProbeData: Equatable, Sendable {
    public static let headerSize = 14

    public var phase: ProbePhase
    public var sequence: UInt32
    public var sentAt: UInt64
    public var isLast: Bool
    public var paddingCount: Int

    public init(phase: ProbePhase, sequence: UInt32, sentAt: UInt64, isLast: Bool, paddingCount: Int) {
        self.phase = phase
        self.sequence = sequence
        self.sentAt = sentAt
        self.isLast = isLast
        self.paddingCount = max(0, paddingCount)
    }

    /// A message of `totalPayload` bytes in all (header included).
    public init(phase: ProbePhase, sequence: UInt32, sentAt: UInt64, isLast: Bool, totalPayload: Int) {
        self.init(phase: phase, sequence: sequence, sentAt: sentAt, isLast: isLast, paddingCount: totalPayload - Self.headerSize)
    }

    public var payloadSize: Int { Self.headerSize + paddingCount }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: payloadSize)
        writer.write(phase.rawValue)
        writer.write(sequence)
        writer.write(sentAt)
        writer.write(UInt8(isLast ? 1 : 0))
        writer.writeZeros(paddingCount)
        return writer.data
    }

    init(payload: Data) throws {
        var reader = ByteReader(payload)
        guard payload.count >= Self.headerSize else {
            throw ProtocolError.malformedPayload(.probeData, "\(payload.count) bytes, mínimo \(Self.headerSize)")
        }
        let rawPhase = try reader.readUInt8()
        guard let phase = ProbePhase(rawValue: rawPhase) else {
            throw ProtocolError.malformedPayload(.probeData, "fase desconhecida \(rawPhase)")
        }
        self.phase = phase
        sequence = try reader.readUInt32()
        sentAt = try reader.readUInt64()
        let flags = try reader.readUInt8()
        guard flags <= 1 else { throw ProtocolError.malformedPayload(.probeData, "flags \(flags)") }
        isLast = flags == 1
        paddingCount = reader.remaining
    }
}

/// What the listener received in one phase, sent back when the phase's last message arrives.
public struct ReceiverReport: Codable, Equatable, Sendable {
    /// One received message: its sequence, its sending time (sender clock) and its arrival (listener clock).
    public struct Arrival: Codable, Equatable, Sendable {
        public var sequence: UInt32
        public var sentAt: UInt64
        public var arrivedAt: UInt64
        /// Live video: when the frame came out of the decoder (listener clock).
        public var decodedAt: UInt64?
        public var tile: UInt8?
        /// The apps' session: when the frame reached the iMac's screen (listener clock). nil: a
        /// newer frame replaced it before the next vsync.
        public var displayedAt: UInt64?

        public init(sequence: UInt32, sentAt: UInt64, arrivedAt: UInt64, decodedAt: UInt64? = nil, tile: UInt8? = nil, displayedAt: UInt64? = nil) {
            self.sequence = sequence
            self.sentAt = sentAt
            self.arrivedAt = arrivedAt
            self.decodedAt = decodedAt
            self.tile = tile
            self.displayedAt = displayedAt
        }
    }

    /// Live video: how the listener's decoder did.
    public struct DecoderSummary: Codable, Equatable, Sendable {
        public var usingHardware: Bool?
        public var decodeMilliseconds: LatencySummary?
        public var framesDecoded: Int
        public var errors: [String]
        public var keyframeRequests: Int

        public init(usingHardware: Bool?, decodeMilliseconds: LatencySummary?, framesDecoded: Int, errors: [String], keyframeRequests: Int) {
            self.usingHardware = usingHardware
            self.decodeMilliseconds = decodeMilliseconds
            self.framesDecoded = framesDecoded
            self.errors = errors
            self.keyframeRequests = keyframeRequests
        }
    }

    public var phase: ProbePhase
    public var messages: Int
    public var bytes: Int
    public var firstArrivalAt: UInt64?
    public var firstMessageBytes: Int
    public var lastArrivalAt: UInt64?
    /// Kept for the video phases only (one per frame); empty for throughput.
    public var arrivals: [Arrival]
    public var decoder: DecoderSummary?

    public init(phase: ProbePhase, messages: Int = 0, bytes: Int = 0, firstArrivalAt: UInt64? = nil, firstMessageBytes: Int = 0, lastArrivalAt: UInt64? = nil, arrivals: [Arrival] = [], decoder: DecoderSummary? = nil) {
        self.phase = phase
        self.messages = messages
        self.bytes = bytes
        self.firstArrivalAt = firstArrivalAt
        self.firstMessageBytes = firstMessageBytes
        self.lastArrivalAt = lastArrivalAt
        self.arrivals = arrivals
        self.decoder = decoder
    }
}
