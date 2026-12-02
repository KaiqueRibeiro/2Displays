import AppKit
import CoreGraphics
import Foundation
import TwoDisplaysKit
import TwoDisplaysSenderCore

/// `2displays-probe display`: proof of concept of the virtual display (issue #1).
@MainActor
enum DisplayCommand {
    struct DryRunReport: Codable {
        var configuration: VirtualDisplayConfiguration
        var targetPoints: PixelSize
        var targetPixels: PixelSize
    }

    struct CheckReport: Codable {
        var probeVersion = Probe.version
        var macOS = ProcessInfo.processInfo.operatingSystemVersionString
        var configuration: VirtualDisplayConfiguration
        var targetPoints: PixelSize
        var targetPixels: PixelSize
        var displayID: UInt32
        var appeared = false
        var secondsToAppear: Double?
        var modes: [DisplayModeInfo] = []
        var initialMode: DisplayModeInfo?
        var hiDPIModeOffered = false
        var modeChangeError: String?
        var currentMode: DisplayModeInfo?
        var hiDPIActive = false
        var appKitBackingScaleFactor: Double?
        var colorSpace: String?
        var boundsInPoints: [Double]?
        var removedAfterStop = false

        var passed: Bool { appeared && hiDPIActive && removedAfterStop }
    }

    static let flags: Set<String> = ["--check", "--dry-run"]
    static let values: Set<String> = ["--seconds", "--variant"]

    static func run(_ options: Options) -> Int32 {
        let unknown = options.unknown(allowedFlags: flags, allowedValues: values)
        guard unknown.isEmpty else {
            Output.usageError("Opção desconhecida: \(unknown.joined(separator: " "))")
            return ExitCode.usage
        }
        if let option = options.missingValue(values) {
            Output.usageError("\(option) precisa de um valor")
            return ExitCode.usage
        }
        // By default, the app's display (#20).
        let variantName = options.value("--variant") ?? VirtualDisplayConfiguration.app.variant.rawValue
        guard let variant = VirtualDisplayConfiguration.Variant(rawValue: variantName) else {
            Output.usageError("Variante inválida: \(variantName) (use a, b ou c)")
            return ExitCode.usage
        }
        let check = options.flag("--check")
        var seconds: Double?
        if let text = options.value("--seconds") {
            guard let value = Double(text), value > 0, value <= 3600 else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 3600")
                return ExitCode.usage
            }
            seconds = value
        } else if check {
            seconds = 20
        }

        let configuration = VirtualDisplayConfiguration.standard(variant: variant)
        if options.flag("--dry-run") {
            Output.json(DryRunReport(
                configuration: configuration,
                targetPoints: configuration.targetPoints,
                targetPixels: configuration.targetPixels
            ))
            return ExitCode.ok
        }

        let controller = VirtualDisplayController(configuration: configuration)
        let id: CGDirectDisplayID
        do {
            id = try controller.start()
        } catch {
            Output.error("Não foi possível criar o monitor virtual: \(error)")
            return ExitCode.refused
        }

        // Connects to the WindowServer so NSScreen reports the new display; no Dock icon.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let stop = StopSignal()
        var report = CheckReport(
            configuration: configuration,
            targetPoints: configuration.targetPoints,
            targetPixels: configuration.targetPixels,
            displayID: id
        )

        let started = Date()
        report.appeared = stop.wait(timeout: 5) {
            DisplayInspector.isOnline(id) && DisplayInspector.currentMode(of: id) != nil
        }
        report.secondsToAppear = report.appeared ? Date().timeIntervalSince(started) : nil

        if report.appeared {
            inspect(id, configuration: configuration, report: &report, stop: stop)
        }

        if !check {
            describe(report)
            Output.line(seconds.map { "Monitor ligado por \(Int($0)) s. Ctrl+C encerra antes." } ?? "Monitor ligado. Ctrl+C encerra.")
        }
        stop.wait(timeout: seconds ?? .greatestFiniteMagnitude)

        controller.stop()
        report.removedAfterStop = StopSignal().wait(timeout: 5) { !DisplayInspector.isOnline(id) }

        if check {
            Output.json(report)
            if !report.passed { Output.error(summary(report)) }
            return report.passed ? ExitCode.ok : ExitCode.checkFailed
        }
        Output.line(report.removedAfterStop ? "Monitor removido." : "ATENÇÃO: o monitor ainda aparece depois de encerrado.")
        return report.removedAfterStop ? ExitCode.ok : ExitCode.checkFailed
    }

    /// Reads the modes and, if needed, switches our own display to the HiDPI target mode.
    private static func inspect(_ id: CGDirectDisplayID, configuration: VirtualDisplayConfiguration, report: inout CheckReport, stop: StopSignal) {
        let points = configuration.targetPoints
        let pixels = configuration.targetPixels
        report.modes = DisplayInspector.modes(of: id)
        report.initialMode = DisplayInspector.currentMode(of: id)
        report.hiDPIModeOffered = DisplayModeSelection.bestMode(in: report.modes, points: points, pixels: pixels) != nil

        let isTarget: (DisplayModeInfo?) -> Bool = { $0?.points == points && $0?.pixels == pixels }
        if !isTarget(report.initialMode), report.hiDPIModeOffered {
            do {
                try DisplayInspector.setMode(points: points, pixels: pixels, on: id)
            } catch {
                report.modeChangeError = String(describing: error)
            }
        }

        // Gives AppKit time to pick up the new screen and mode.
        stop.wait(timeout: 2) {
            isTarget(DisplayInspector.currentMode(of: id)) && DisplayInspector.screen(for: id) != nil
        }
        report.currentMode = DisplayInspector.currentMode(of: id)
        report.hiDPIActive = isTarget(report.currentMode)
        report.appKitBackingScaleFactor = DisplayInspector.screen(for: id).map { Double($0.backingScaleFactor) }
        report.colorSpace = DisplayInspector.colorSpaceName(of: id)
        let bounds = DisplayInspector.bounds(of: id)
        report.boundsInPoints = [bounds.origin.x, bounds.origin.y, bounds.width, bounds.height]
    }

    private static func describe(_ report: CheckReport) {
        Output.line("Monitor virtual \(report.displayID) (variante \(report.configuration.variant.rawValue))")
        Output.line("  Apareceu: \(report.appeared ? "sim" : "não")")
        Output.line("  Modo atual: \(report.currentMode.map(String.init(describing:)) ?? "?")")
        Output.line("  HiDPI \(report.targetPoints) ativo: \(report.hiDPIActive ? "sim" : "não")")
        Output.line("  Escala no AppKit: \(report.appKitBackingScaleFactor.map { String($0) } ?? "?")")
        Output.line("  Espaço de cor: \(report.colorSpace ?? "?")")
        if let error = report.modeChangeError { Output.line("  Erro ao trocar o modo: \(error)") }
    }

    private static func summary(_ report: CheckReport) -> String {
        var problems: [String] = []
        if !report.appeared { problems.append("o monitor não apareceu em 5 s") }
        if report.appeared && !report.hiDPIModeOffered { problems.append("o modo \(report.targetPoints) HiDPI não foi oferecido (tente --variant b)") }
        if report.appeared && !report.hiDPIActive { problems.append("o modo atual não é \(report.targetPoints) pt / \(report.targetPixels) px") }
        if !report.removedAfterStop { problems.append("o monitor não sumiu depois de encerrado") }
        return "FALHOU: " + problems.joined(separator: "; ")
    }
}
