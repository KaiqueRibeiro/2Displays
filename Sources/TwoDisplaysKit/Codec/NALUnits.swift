import Foundation

public enum CodecError: Error, Equatable, Sendable, CustomStringConvertible {
    case truncatedNAL
    case emptyNAL
    case invalidParameterSets(String)
    case sessionCreationFailed(OSStatus)
    case hardwareUnavailable(String)
    case encodeFailed(OSStatus)
    case decodeFailed(OSStatus)
    case noOutput
    case malformedFrame(String)
    case conversionFailed(OSStatus)

    public var description: String {
        switch self {
        case .truncatedNAL: "NAL truncado"
        case .emptyNAL: "NAL vazio"
        case .invalidParameterSets(let detail): "parâmetros do codec inválidos: \(detail)"
        case .sessionCreationFailed(let status): "a sessão do VideoToolbox não foi criada (OSStatus \(status))"
        case .hardwareUnavailable(let detail): "sem decodificação por hardware: \(detail). Use --allow-sw só para diagnóstico."
        case .encodeFailed(let status): "a codificação falhou (OSStatus \(status))"
        case .decodeFailed(let status): "a decodificação falhou (OSStatus \(status))"
        case .noOutput: "o VideoToolbox não devolveu nada"
        case .malformedFrame(let detail): "quadro de vídeo inválido: \(detail)"
        case .conversionFailed(let status): "a conversão de pixels falhou (OSStatus \(status))"
        }
    }
}

/// NAL units in the length-prefixed form used by VideoToolbox (4-byte big-endian lengths).
public enum NALUnits {
    public static let lengthSize = 4

    /// Splits length-prefixed NAL units. Throws on a length that runs past the end.
    public static func split(_ data: Data) throws -> [Data] {
        var units: [Data] = []
        var offset = data.startIndex
        while offset < data.endIndex {
            guard data.endIndex - offset >= lengthSize else { throw CodecError.truncatedNAL }
            var length = 0
            for index in offset..<(offset + lengthSize) { length = length << 8 | Int(data[index]) }
            offset += lengthSize
            guard length > 0 else { throw CodecError.emptyNAL }
            guard data.endIndex - offset >= length else { throw CodecError.truncatedNAL }
            units.append(data.subdata(in: offset..<(offset + length)))
            offset += length
        }
        return units
    }

    public static func join(_ units: [Data]) -> Data {
        var data = Data(capacity: units.reduce(0) { $0 + $1.count + lengthSize })
        for unit in units {
            let length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: length) { data.append(contentsOf: $0) }
            data.append(unit)
        }
        return data
    }

    /// The NAL unit type from the header.
    public static func type(of unit: Data, codec: VideoCodec) -> UInt8? {
        guard let first = unit.first else { return nil }
        switch codec {
        case .hevc: return (first >> 1) & 0x3F
        case .h264: return first & 0x1F
        }
    }

    /// Removes the emulation prevention bytes (`00 00 03` → `00 00`), to read the syntax inside a NAL.
    public static func removeEmulationPrevention(_ unit: Data) -> Data {
        var output = Data(capacity: unit.count)
        var zeros = 0
        for byte in unit {
            if zeros >= 2 && byte == 0x03 {
                zeros = 0
                continue
            }
            output.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }
        return output
    }

    public static func isParameterSet(_ unit: Data, codec: VideoCodec) -> Bool {
        guard let type = type(of: unit, codec: codec) else { return false }
        switch codec {
        case .hevc: return (32...34).contains(type)  // VPS, SPS, PPS
        case .h264: return type == 7 || type == 8  // SPS, PPS
        }
    }
}

/// Profile and level read from the SPS: the level the stream really declares, which decides
/// whether the iMac's decoder accepts it.
public struct StreamProfile: Codable, Equatable, Sendable {
    public var profile: String
    public var levelIDC: Int
    /// "5.1", "6.2"...
    public var level: String

    public init(profile: String, levelIDC: Int, level: String) {
        self.profile = profile
        self.levelIDC = levelIDC
        self.level = level
    }

    /// Reads the SPS among the parameter sets.
    public static func read(parameterSets: [Data], codec: VideoCodec) -> StreamProfile? {
        let spsType: UInt8 = codec == .hevc ? 33 : 7
        guard let sps = parameterSets.first(where: { NALUnits.type(of: $0, codec: codec) == spsType }) else { return nil }
        let raw = NALUnits.removeEmulationPrevention(sps)
        switch codec {
        case .hevc:
            // 2-byte NAL header, 1 byte (VPS id, sub-layers, nesting), then profile_tier_level:
            // 1 byte (space, tier, profile_idc), 4 bytes of compatibility flags, 6 of constraint
            // flags, then general_level_idc.
            guard raw.count > 14 else { return nil }
            let profileIDC = Int(raw[raw.startIndex + 3] & 0x1F)
            let levelIDC = Int(raw[raw.startIndex + 14])
            let profile = [1: "Main", 2: "Main 10", 3: "Main Still Picture", 4: "Range Extensions"][profileIDC] ?? "perfil \(profileIDC)"
            return StreamProfile(profile: profile, levelIDC: levelIDC, level: format(Double(levelIDC) / 30))
        case .h264:
            // 1-byte NAL header, profile_idc, constraint flags, level_idc.
            guard raw.count > 3 else { return nil }
            let profileIDC = Int(raw[raw.startIndex + 1])
            let levelIDC = Int(raw[raw.startIndex + 3])
            let profile = [66: "Baseline", 77: "Main", 100: "High", 110: "High 10", 122: "High 4:2:2", 244: "High 4:4:4"][profileIDC] ?? "perfil \(profileIDC)"
            return StreamProfile(profile: profile, levelIDC: levelIDC, level: format(Double(levelIDC) / 10))
        }
    }

    private static func format(_ level: Double) -> String {
        String(format: "%.1f", level)
    }
}
