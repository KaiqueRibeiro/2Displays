import Foundation
import TwoDisplaysKit

/// `session-report`: reads a session summary saved by the sender app (by default the most recent
/// one) and prints the whole session, then its seconds: the most common delay, how it spreads and
/// the seconds that stuttered. The numbers for the `NOTES.md`, without anyone watching the window.
@MainActor
enum SessionReportCommand {
    struct Result: Codable {
        var file: String
        var report: SessionReport
    }

    static let flags: Set<String> = ["--json"]
    static let values: Set<String> = []

    static func run(_ options: Options) -> Int32 {
        guard let parsed = CodecCommands.parseCommon(options, flags: flags, values: values) else { return ExitCode.usage }
        let files = options.positionals(allowedValues: values)
        guard files.count <= 1 else {
            Output.usageError("session-report lê um resumo por vez")
            return ExitCode.usage
        }
        let file: URL
        if let path = files.first {
            file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        } else {
            do {
                try TestEnvironment.refuseInTests("os resumos das sessões reais (\(SessionLog.folderLabel))")
            } catch {
                Output.error("Recusado: \(error)")
                return ExitCode.refused
            }
            guard let latest = SessionLog.latest() else {
                Output.error("Nenhum resumo de sessão em \(SessionLog.folderLabel).")
                return ExitCode.checkFailed
            }
            file = latest
        }

        let summary: SessionSummary
        do {
            summary = try SessionLog.load(file)
        } catch {
            Output.error("Não foi possível ler \(file.lastPathComponent) como resumo de sessão: \(error)")
            return ExitCode.checkFailed
        }
        let report = SessionReport(summary)
        if parsed.json {
            Output.json(Result(file: file.lastPathComponent, report: report))
        } else {
            Output.line("Resumo: \(file.lastPathComponent) · versão \(summary.version) · início \(summary.startedAt) · fim: \(summary.endReason ?? "?")")
            SessionCommands.printSummary(summary)
            Output.line("")
            printSeconds(report)
        }
        return ExitCode.ok
    }

    static func printSeconds(_ report: SessionReport) {
        guard report.intervals > 0 else {
            Output.line("Sem os números de cada segundo: o resumo é de antes do registro por segundo.")
            return
        }
        Output.line("Por segundo: \(report.intervals) intervalos; em \(report.activeSeconds) a tela mudou (com a tela parada, nada é capturado).")
        let distributions: [(String, SessionReport.Distribution?, Bool)] = [
            ("Captura → tela, p50 do segundo (ms)", report.captureToDisplayedP50, false),
            ("Captura → tela, p95 do segundo (ms)", report.captureToDisplayedP95, false),
            ("Captura → chegada ao iMac, p95 do segundo (ms)", report.captureToArrivalP95, false),
            ("Descartados no segundo", report.framesDropped, true),
        ]
        for (name, distribution, integer) in distributions {
            guard let distribution else { continue }
            let common = distribution.mostCommon
            Output.line("\(name): mais frequente \(common.label(integer: integer)) (\(common.seconds) s, \(percent(common.seconds, of: distribution.seconds))) · mediana \(String(format: "%.0f", distribution.median))")
            Output.line("  " + distribution.ranges.map { "\($0.label(integer: integer)): \($0.seconds)" }.joined(separator: " · "))
        }
        if let share = report.displayedShare {
            Output.line(String(format: "Na tela: %.0f%% dos quadros que chegaram ao iMac (os outros foram trocados por um mais novo antes do vsync).", share * 100))
        }
        var stutter = String(format: "Travadas (descarte, ou p95 acima de %.0f ms): %d s", SessionReport.slowSecondMilliseconds, report.stutterSeconds)
        stutter += " (\(percent(report.stutterSeconds, of: report.activeSeconds)) dos segundos com a tela mudando), em \(report.stutters) trecho(s)"
        if let longest = report.longestStutter {
            stutter += "; o mais longo: \(longest.seconds) s a partir de \(clock(longest.start)), com \(longest.framesDropped) descartados"
        }
        Output.line(stutter + ".")
        if !report.worstSeconds.isEmpty {
            let worst = report.worstSeconds.map { second in
                "\(clock(second.start)) \(String(format: "%.0f", second.worstP95 ?? 0)) ms" + (second.framesDropped > 0 ? " (\(second.framesDropped) descartados)" : "")
            }
            Output.line("Piores segundos (p95): " + worst.joined(separator: " · "))
        }
        if !report.displayModes.isEmpty { printDisplayModes(report.displayModes) }
        if let damage = report.damage { printDamage(damage) }
    }

    /// The virtual display's modes during the session (#20).
    static func printDisplayModes(_ modes: [SessionReport.DisplayMode]) {
        let text = modes.map { mode in
            let capture = mode.outputScale.map { String(format: "captura reduzida a %.2f", $0).replacingOccurrences(of: ".", with: ",") } ?? "captura 1:1"
            return "parece \(mode.points.width) × \(mode.points.height), \(capture) (\(mode.seconds) s)"
        }
        Output.line("Monitor virtual: " + text.joined(separator: " · "))
    }

    /// The screen's changes and the check of ScreenCaptureKit's rects (#18).
    static func printDamage(_ damage: SessionReport.Damage) {
        let total = damage.total
        Output.line("")
        Output.line("Mudanças na tela (retângulos do ScreenCaptureKit, células de \(damage.cell) px): \(total.frames) quadros, \(total.rects) retângulos, \(total.emptyFrames) quadros sem retângulo" + (total.scaleFactor.map { String(format: "; escala informada %.1f", $0) } ?? "") + ".")
        if total.audited > 0 {
            Output.line("Auditoria: \(total.audited) pares de quadros comparados byte a byte, \(total.changedCells) células mudaram.")
            Output.line("  fora dos retângulos (eles esqueceram): \(total.missedAsPixels) lendo como pixels · \(total.missedAsPoints) lendo como pontos")
            Output.line("  dentro dos retângulos sem mudar: \(total.extraAsPixels) como pixels · \(total.extraAsPoints) como pontos")
            Output.line("  pares sem retângulo com bytes diferentes: \(total.changedWithoutRects)")
            if let unit = damage.unit { Output.line("  Os retângulos estão em \(unit).") }
            if let shrunk = damage.shrunk, shrunk.audited > 0 {
                Output.line("  Com a captura reduzida (\(shrunk.audited) pares): esqueceram \(shrunk.missedAsPixels) como pixels da captura · \(shrunk.missedAsDisplayPixels ?? 0) como pixels do monitor · \(shrunk.missedAsPoints) como pontos")
                Output.line("  Com a captura reduzida, os retângulos estão em \(damage.shrunkUnit ?? "?").")
            }
        } else {
            Output.line("Auditoria: nenhum par comparado ainda.")
        }
        if let raw = damage.rawMegabytesPerSecond {
            let common = raw.mostCommon
            Output.line("Sem perdas, bytes BGRA antes de comprimir, por segundo com a tela mudando (MB/s): mais frequente \(common.label()) (\(common.seconds) s, \(percent(common.seconds, of: raw.seconds))) · mediana \(String(format: "%.1f", raw.median)) · máx \(String(format: "%.0f", damage.rawMegabytesPerSecondMax ?? 0))")
            Output.line("  " + raw.ranges.map { "\($0.label()): \($0.seconds)" }.joined(separator: " · "))
        }
    }

    /// mm:ss since the start of the session.
    static func clock(_ seconds: Double) -> String {
        let whole = Int(seconds)
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }

    static func percent(_ part: Int, of whole: Int) -> String {
        whole > 0 ? String(format: "%.0f%%", Double(part) / Double(whole) * 100) : "–"
    }
}
