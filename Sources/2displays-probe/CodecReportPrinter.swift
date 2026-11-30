import Foundation
import TwoDisplaysKit

/// The codec reports as readable lines (the JSON has everything).
enum CodecReportPrinter {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static func print(_ result: EncodeResult) {
        Output.line(result.label)
        if let error = result.error {
            Output.line("  FALHOU: \(error)")
            return
        }
        let encoders = Set(result.encoders.compactMap(\.encoderID)).sorted().joined(separator: ", ")
        let hardware = result.encoders.compactMap(\.usingHardware).first.map { $0 ? "sim" : "não" } ?? "não informa"
        Output.line("  codificador: \(encoders.isEmpty ? "?" : encoders) (hardware: \(hardware))")
        Output.line("  perfil e nível (do SPS): \(profiles(result.profiles))")
        if let time = result.encodeMilliseconds { Output.line("  codificação (ms): \(NetReportPrinter.summary(time))") }
        let rate = result.sustainedFrameRate.map { String(format: "%.1f", $0) } ?? "?"
        Output.line("  \(rate) fps sustentados, \(result.lateFrames) de \(result.frames) quadros entregues com atraso, até \(result.maxInFlight) no codificador ao mesmo tempo")
        Output.line("  \(result.keyFrames) keyframe(s), sem reordenação: \(result.noReordering ? "sim" : "não")")
        Output.line("  bitrate: \(megabits(result.megabits)) no total, \(megabits(result.scrollingMegabits)) rolando, \(megabits(result.stillMegabits)) parado")
        let refused = result.encoders.flatMap(\.refusedProperties.keys)
        if !refused.isEmpty { Output.line("  propriedades recusadas: \(Set(refused).sorted().joined(separator: ", "))") }
    }

    static func print(_ result: DecodeResult) {
        Output.line(result.files.joined(separator: " + "))
        let hardware = result.usingHardware.map { $0 ? "sim" : "NÃO" } ?? "?"
        Output.line("  hardware: \(hardware) · \(profiles(result.profiles)) · \(result.framesDecoded) de \(result.frames) quadros")
        if let time = result.decodeMilliseconds { Output.line("  decodificação (ms): \(NetReportPrinter.summary(time))") }
        Output.line("  prazos de 60 fps perdidos: \(result.missedDeadlines)")
        for error in result.errors.prefix(5) { Output.line("  erro: \(error)") }
    }

    static func print(_ report: LiveStreamReport) {
        Output.line("Vídeo ao vivo \(report.probeVersion) · \(report.startedAt)")
        Output.line("Interface: \(report.path?.label ?? "?")")
        Output.line("\(report.configuration.encoder.label)\(report.configuration.tiles > 1 ? " em \(report.configuration.tiles) faixas" : ""), \(NetReportPrinter.number(report.configuration.seconds)) s")
        Output.line("  perfil e nível (do SPS): \(profiles(report.profiles))")
        Output.line("  enviados: \(report.framesSent) quadros, \(megabits(report.megabitsSent)), keyframes em \(report.keyFrameSequences.map(String.init).joined(separator: ", ")), \(report.keyframeRequestsReceived) pedido(s) de keyframe")
        if let time = report.encodeMilliseconds { Output.line("  codificação (ms): \(NetReportPrinter.summary(time))") }
        if let decoder = report.decoder {
            let hardware = decoder.usingHardware.map { $0 ? "sim" : "NÃO" } ?? "?"
            Output.line("  receptor: \(decoder.framesDecoded) quadros decodificados, hardware \(hardware), \(decoder.errors.count) erros")
            if let time = decoder.decodeMilliseconds { Output.line("  decodificação no receptor (ms): \(NetReportPrinter.summary(time))") }
        }
        if let arrival = report.captureToArrival { Output.line("  captura → chegada (ms): \(NetReportPrinter.summary(arrival))") }
        if let decoded = report.captureToDecoded { Output.line("  captura → decodificado (ms): \(NetReportPrinter.summary(decoded))") }
        if let late = report.framesOverTwoPeriods { Output.line("  quadros decodificados com mais de 33 ms: \(late)") }
        if let clock = report.clockAfter ?? report.clockBefore { Output.line("  relógio: \(NetReportPrinter.clockText(clock))") }
    }

    static func profiles(_ profiles: [StreamProfile]) -> String {
        guard !profiles.isEmpty else { return "?" }
        return Set(profiles.map { "\($0.profile) nível \($0.level)" }).sorted().joined(separator: ", ")
    }

    static func megabits(_ value: Double?) -> String {
        value.map { String(format: "%.1f Mbps", $0) } ?? "?"
    }
}
