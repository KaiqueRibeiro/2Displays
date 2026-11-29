import Foundation

/// Exit codes shared by every subcommand.
enum ExitCode {
    static let ok: Int32 = 0
    static let usage: Int32 = 2
    static let checkFailed: Int32 = 3
    static let refused: Int32 = 4
}

@MainActor
enum Probe {
    nonisolated static let version = "0.1.0"

    static let usage = """
    Uso: telaextra-probe <comando> [opções]

    Comandos:
      display                 Cria o monitor virtual e o mantém até Ctrl+C (ou --seconds).
        --check               Confere modos, HiDPI e escala, imprime JSON e encerra.
        --seconds <N>         Tempo com o monitor ligado (padrão do --check: 20).
        --variant <a|b>       a: modo 2048×1152 em pontos; b: o mesmo + 4096×2304 (padrão: a).
        --dry-run             Só imprime o descritor, sem criar nada.
      version                 Mostra a versão.
    """

    static func run(_ arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            Output.error(usage)
            return ExitCode.usage
        }
        let options = Options(Array(arguments.dropFirst()))
        switch command {
        case "display":
            return DisplayCommand.run(options)
        case "version", "--version":
            Output.line("telaextra-probe \(version)")
            return ExitCode.ok
        case "help", "--help", "-h":
            Output.line(usage)
            return ExitCode.ok
        default:
            Output.usageError("Comando desconhecido: \(command)")
            return ExitCode.usage
        }
    }
}

/// Minimal option parsing: `--flag` and `--name value`.
struct Options {
    private let arguments: [String]

    init(_ arguments: [String]) {
        self.arguments = arguments
    }

    func flag(_ name: String) -> Bool {
        arguments.contains(name)
    }

    func value(_ name: String) -> String? {
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// Options that no subcommand declared, for a clear usage error.
    func unknown(allowedFlags: Set<String>, allowedValues: Set<String>) -> [String] {
        var unknown: [String] = []
        var skipNext = false
        for argument in arguments {
            if skipNext { skipNext = false; continue }
            if allowedValues.contains(argument) { skipNext = true; continue }
            if !allowedFlags.contains(argument) { unknown.append(argument) }
        }
        return unknown
    }
}

enum Output {
    static func line(_ text: String) {
        print(text)
    }

    static func error(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    /// A usage error: the specific problem, then the usage text. The caller returns `ExitCode.usage`.
    @MainActor
    static func usageError(_ problem: String) {
        error("\(problem)\n\n\(Probe.usage)")
    }

    static func json<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(value)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            self.error("Falha ao gerar o JSON: \(error)")
        }
    }
}

/// Turns SIGINT, SIGTERM and SIGHUP into a flag checked by the run loop, so the probe always cleans up.
@MainActor
final class StopSignal {
    private(set) var requested = false
    private var sources: [DispatchSourceSignal] = []

    init() {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.requested = true }
            }
            source.resume()
            sources.append(source)
        }
    }

    /// Runs the main run loop until `condition` is true, a stop is requested or `timeout` passes.
    /// Returns whether the condition became true.
    @discardableResult
    func wait(timeout: TimeInterval, until condition: () -> Bool = { false }) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            if requested { return false }
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.05)))
        }
        return condition()
    }
}
