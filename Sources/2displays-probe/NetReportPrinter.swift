import Foundation
import TwoDisplaysKit

/// The `net-run` report as a readable table (the JSON has everything, including the histograms).
enum NetReportPrinter {
    static func print(_ report: NetworkProbeReport) {
        Output.line("Sonda de rede \(report.probeVersion) · \(report.startedAt)")
        Output.line("Interface: \(report.path?.label ?? "?")")
        Output.line("Segurança: \(report.tls ?? "TCP sem TLS")")
        Output.line("Emissor: \(describe(report.sender))")
        if let receiver = report.receiver { Output.line("Receptor: \(describe(receiver))") }

        if let ping = report.ping {
            Output.line("")
            Output.line("Ping (\(number(ping.rate)) Hz, \(number(ping.seconds)) s): \(ping.sent) enviados, \(ping.answered) respondidos, \(ping.unanswered) sem resposta")
            if let rtt = ping.roundTrip { Output.line("  ida e volta (ms): \(summary(rtt))") }
            Output.line("  histograma (ms): \(histogram(ping.histogram))")
            let spikes = ping.spikes
            var line = "  picos > \(number(spikes.thresholdMilliseconds)) ms: \(spikes.episodes) episódios (\(spikes.samplesAbove) amostras)"
            if let peak = spikes.peakMilliseconds { line += ", pico \(ms(peak)) ms" }
            if let intervals = spikes.intervals { line += ", intervalo p50 \(ms(intervals.p50)) ms" }
            if let share = spikes.regularShare { line += " (\(Int((share * 100).rounded()))% perto dele)" }
            line += spikes.periodic ? ", periódicos" : ", sem ritmo fixo"
            Output.line(line)
            if let clock = ping.clock { Output.line("  relógio: \(clockText(clock))") }
        }

        if let throughput = report.throughput {
            Output.line("")
            let received = throughput.receiverMegabits.map { "\(ms($0)) Mbps no receptor" } ?? "? no receptor"
            Output.line("Vazão (\(number(throughput.seconds)) s): \(received), \(ms(throughput.senderMegabits)) Mbps aceitos pelo emissor, \(megabytes(throughput.bytesReceived)) MB recebidos")
        }

        for video in report.video {
            Output.line("")
            Output.line("Vídeo \(number(video.targetMegabits)) Mbps (\(number(video.frameRate)) quadros/s de \(video.frameBytes) bytes, \(number(video.seconds)) s): \(video.framesReceived) de \(video.framesSent) quadros")
            if let delay = video.oneWayDelay { Output.line("  atraso de ida (ms): \(summary(delay))") }
            if let late = video.lateFrames { Output.line("  quadros com atraso > \(ms(video.lateThresholdMilliseconds)) ms: \(late)") }
            if let interval = video.arrivalInterval {
                let jitter = video.arrivalJitterP99.map { ", jitter p99 \(ms($0)) ms" } ?? ""
                Output.line("  intervalo de chegada (ms): p50 \(ms(interval.p50)), p99 \(ms(interval.p99)), máx \(ms(interval.max))\(jitter)")
            }
            if let send = video.sendInterval { Output.line("  intervalo de envio (ms): p50 \(ms(send.p50)), p99 \(ms(send.p99))") }
            if let rtt = video.roundTripUnderLoad { Output.line("  ida e volta sob carga (ms): \(summary(rtt))") }
            if let rate = video.receiverMegabits { Output.line("  taxa no receptor: \(ms(rate)) Mbps; máximo na fila do emissor: \(megabytes(video.maxBytesInFlight)) MB") }
            if let clock = video.clockAfter ?? video.clockBefore { Output.line("  relógio: \(clockText(clock))") }
        }
    }

    static func describe(_ hello: Hello) -> String {
        var parts = ["\(hello.osVersion), \(hello.architecture)"]
        if let system = hello.system {
            let awdl = system.awdl0.map { $0.isActive ? "ativo" : "inativo" } ?? "ausente"
            // The process stays resident even with the feature off: it says little about the setting.
            let universal = system.universalControlRunning.map { $0 ? "rodando" : "parado" } ?? "?"
            parts.append("awdl0 \(awdl)")
            parts.append("processo UniversalControl \(universal)")
        }
        return parts.joined(separator: " · ")
    }

    static func summary(_ value: LatencySummary) -> String {
        "mín \(ms(value.min)) · p50 \(ms(value.p50)) · p95 \(ms(value.p95)) · p99 \(ms(value.p99)) · máx \(ms(value.max)) · desvio \(ms(value.standardDeviation))"
    }

    static func histogram(_ histogram: Histogram) -> String {
        var parts: [String] = []
        for (index, count) in histogram.counts.enumerated() {
            let label = index < histogram.upperBounds.count ? "≤\(number(histogram.upperBounds[index]))" : ">\(number(histogram.upperBounds.last ?? 0))"
            parts.append("\(label): \(count)")
        }
        return parts.joined(separator: " · ")
    }

    /// The offset itself is the difference between the two Macs' uptimes: only its error matters here.
    static func clockText(_ clock: ClockSync.Estimate) -> String {
        "sincronizado com erro de até \(ms(clock.uncertaintyMilliseconds)) ms (\(clock.samples) trocas)"
    }

    static func ms(_ value: Double) -> String {
        String(format: value >= 100 ? "%.0f" : "%.1f", value)
    }

    static func megabytes(_ bytes: Int) -> String {
        String(format: "%.1f", Double(bytes) / 1_000_000)
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
