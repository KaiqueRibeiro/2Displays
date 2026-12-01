import Foundation

/// How a session sends the screen.
public enum SessionMode: String, Codable, Sendable, CaseIterable {
    /// HEVC, the Phase 1 path.
    case video
    /// Changed pieces in BGRA, compressed without loss (#19).
    case lossless
}

/// The video of one session: the sender proposes it in its hello, and the receiver answers with
/// the same offer when it accepts. From then on, a frame outside it closes the connection.
public struct VideoOffer: Codable, Equatable, Sendable {
    public static let losslessCells = 16...512

    public var codec: VideoCodec
    public var width: Int
    public var height: Int
    public var tiles: Int
    public var frameRate: Double
    /// nil: video (and every app before 0.9.0, which does not know the field).
    public var mode: SessionMode?
    /// The lossless mode's grid: pieces are whole cells of this many pixels (#19).
    public var cell: Int?

    public init(codec: VideoCodec, width: Int, height: Int, tiles: Int = 1, frameRate: Double = 60, mode: SessionMode? = nil, cell: Int? = nil) {
        self.codec = codec
        self.width = width
        self.height = height
        self.tiles = tiles
        self.frameRate = frameRate
        self.mode = mode
        self.cell = cell
    }

    public init(_ configuration: EncoderConfiguration) {
        self.init(codec: configuration.codec, width: configuration.width, height: configuration.height, tiles: 1, frameRate: configuration.frameRate)
    }

    public var size: PixelSize { PixelSize(width: width, height: height) }

    public var sessionMode: SessionMode { mode ?? .video }

    /// The lossless mode's grid (nil in video sessions).
    public var grid: TileGrid? {
        guard sessionMode == .lossless, let cell, Self.losslessCells.contains(cell), width > 0, height > 0 else { return nil }
        return TileGrid(width: width, height: height, cell: cell)
    }

    /// Why a receiver whose screen holds at most `maximum` refuses this offer; nil when it accepts.
    public func refusal(maximum: PixelSize) -> String? {
        if tiles != 1 {
            return "\(tiles) faixas: esta versão do receptor só recebe uma"
        }
        if sessionMode == .lossless, !(cell.map(Self.losslessCells.contains) ?? false) {
            return "sem perdas com células inválidas (\(cell.map(String.init) ?? "nenhuma"))"
        }
        if sessionMode == .video, cell != nil {
            return "vídeo com células de sem perdas"
        }
        if width <= 0 || height <= 0 || width % 2 != 0 || height % 2 != 0 {
            return "tamanho inválido (\(width)×\(height))"
        }
        if width > maximum.width || height > maximum.height {
            return "\(width)×\(height) passa do máximo do receptor (\(maximum))"
        }
        if !(frameRate > 0 && frameRate <= 60) {
            return "taxa de quadros inválida (\(frameRate))"
        }
        return nil
    }

    /// Throws when `frame` is not part of this offer: another codec, other tiles, or a rectangle
    /// outside the agreed picture. Checked before anything is decoded.
    public func check(_ frame: VideoFrame) throws {
        guard sessionMode == .video else {
            throw SessionError.outsideOffer("quadro de vídeo numa sessão sem perdas")
        }
        guard frame.codec == codec else {
            throw SessionError.outsideOffer("codec \(frame.codec.label), combinado \(codec.label)")
        }
        guard Int(frame.tileCount) == tiles else {
            throw SessionError.outsideOffer("\(frame.tileCount) faixas, combinada(s) \(tiles)")
        }
        let rect = frame.rect
        guard rect.x >= 0, rect.y >= 0, rect.x + rect.width <= width, rect.y + rect.height <= height else {
            throw SessionError.outsideOffer("quadro \(rect.width)×\(rect.height) em (\(rect.x), \(rect.y)), maior que o combinado \(width)×\(height)")
        }
        if tiles == 1, rect != TileRect(x: 0, y: 0, width: width, height: height) {
            throw SessionError.outsideOffer("quadro \(rect.width)×\(rect.height), combinado \(width)×\(height)")
        }
    }

    /// Throws when `update` is not part of this offer, before anything is decompressed: a video
    /// session, a piece outside the picture or off the grid, or more area than the whole picture.
    public func check(_ update: TileUpdate) throws {
        guard let grid else {
            throw SessionError.outsideOffer("pedaços sem perdas numa sessão de vídeo")
        }
        var area = 0
        for tile in update.tiles {
            let rect = tile.rect
            guard rect.x + rect.width <= width, rect.y + rect.height <= height else {
                throw SessionError.outsideOffer("pedaço \(rect.width)×\(rect.height) em (\(rect.x), \(rect.y)), fora de \(width)×\(height)")
            }
            let alignedEnd = { (start: Int, length: Int, limit: Int) in (start + length) % grid.cell == 0 || start + length == limit }
            guard rect.x % grid.cell == 0, rect.y % grid.cell == 0, alignedEnd(rect.x, rect.width, width), alignedEnd(rect.y, rect.height, height) else {
                throw SessionError.outsideOffer("pedaço fora da grade de \(grid.cell) px: \(rect.width)×\(rect.height) em (\(rect.x), \(rect.y))")
            }
            area += rect.width * rect.height
        }
        guard area <= width * height else {
            throw SessionError.outsideOffer("pedaços somando \(area) pixels, mais que a tela (\(width * height))")
        }
    }

    /// The offer the receiver echoes, ignoring what an older receiver does not know: tells an app
    /// of another version from a refusal.
    public func matchesIgnoringLossless(_ other: VideoOffer?) -> Bool {
        guard var other else { return false }
        other.mode = mode
        other.cell = cell
        return other == self
    }

    /// Throws when the picture declared by the parameter sets of a key frame is larger than the
    /// agreed one (the decoder would allocate for it).
    public func check(parameterSets: [Data]) throws {
        let declared = try VideoDecoder.dimensions(codec: codec, parameterSets: parameterSets)
        guard declared.width <= width, declared.height <= height else {
            throw SessionError.outsideOffer("os parâmetros do codec declaram \(declared), maior que o combinado \(width)×\(height)")
        }
    }
}

extension Hello {
    /// The hello of the apps: the version, the macOS and the architecture. No system state (the
    /// apps do not run `ifconfig` or `pgrep`).
    public static func app(_ role: Role) -> Hello {
        Hello(role: role, probeVersion: TwoDisplays.version, osVersion: ProcessInfo.processInfo.operatingSystemVersionString, architecture: currentArchitecture, system: nil)
    }

    public static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "?"
        #endif
    }
}

public enum SessionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A frame or parameter set outside what was agreed in the hellos.
    case outsideOffer(String)
    /// Video before the hello, a second hello, or a hello without an offer.
    case unexpected(String)
    /// The receiver said no (busy, or an offer it cannot show).
    case refused(String)
    case timeout(String)

    public var description: String {
        switch self {
        case .outsideOffer(let detail): "fora do combinado: \(detail)"
        case .unexpected(let detail): "mensagem fora de ordem: \(detail)"
        case .refused(let detail): "o receptor recusou: \(detail)"
        case .timeout(let detail): "sem resposta: \(detail)"
        }
    }
}
