import Foundation
import TwoDisplaysKit

/// `net-listen` and `net-run`: proof of concept of the network (issue #2).
@MainActor
enum NetCommands {
    nonisolated static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "?"
        #endif
    }

    nonisolated static func hello(_ role: Hello.Role) -> Hello {
        Hello(
            role: role,
            probeVersion: Probe.version,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: architecture,
            system: SystemState.read()
        )
    }

    // MARK: - net-listen

    static let listenFlags: Set<String> = ["--no-bonjour", "--once", "--tls"]
    static let listenValues: Set<String> = ["--port", "--seconds"]

    static func listen(_ options: Options) -> Int32 {
        let unknown = options.unknown(allowedFlags: listenFlags, allowedValues: listenValues)
        guard unknown.isEmpty else {
            Output.usageError("Opção desconhecida: \(unknown.joined(separator: " "))")
            return ExitCode.usage
        }
        if let option = options.missingValue(listenValues) {
            Output.usageError("\(option) precisa de um valor")
            return ExitCode.usage
        }
        guard let port = parsePort(options.value("--port")) else {
            Output.usageError("--port precisa de um número de 0 a 65535")
            return ExitCode.usage
        }
        var seconds: Double?
        if let text = options.value("--seconds") {
            guard let value = parseSeconds(text, allowZero: false) else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 3600")
                return ExitCode.usage
            }
            seconds = value
        }
        let advertise = !options.flag("--no-bonjour")
        let once = options.flag("--once")
        let tls = options.flag("--tls")

        let listener: MessageListener
        do {
            var listenOptions = MessageListener.Options(port: port, advertise: advertise, serviceName: "2Displays sonda")
            if tls { listenOptions.security = MeasurementKey.security }
            listener = try MessageListener(options: listenOptions)
        } catch let error as TestEnvironmentError {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        } catch {
            Output.error("Não foi possível escutar: \(error)")
            return ExitCode.checkFailed
        }

        let stop = StopSignal()
        let sessions = NetSessions()
        let started = AsyncBridge.run(stop: stop) { () -> Result<UInt16, Error> in
            do {
                return .success(try await listener.start { connection in
                    let responder = ProbeResponder(connection: connection) { NetCommands.hello(.listener) }
                    sessions.begin(responder, remote: connection.remoteDescription)
                    responder.run { summary in sessions.end(responder, summary) }
                })
            } catch {
                return .failure(error)
            }
        }
        guard case .success(let boundPort) = started else {
            if case .failure(let error) = started { Output.error("Não foi possível escutar: \(error)") }
            listener.cancel()
            return ExitCode.checkFailed
        }

        Output.line("Escutando na porta \(boundPort)" + (advertise ? " (Bonjour \(TransportPolicy.serviceType), role=\(TransportPolicy.probeRole))" : ", sem Bonjour") + (tls ? ", com TLS (chave pública de medição)." : "."))
        Output.line(once ? "Encerra depois da primeira sessão. Ctrl+C encerra antes." : "Ctrl+C encerra.")
        stop.wait(timeout: seconds ?? .greatestFiniteMagnitude) { once && sessions.endedCount > 0 }

        listener.cancel()
        sessions.cancelAll()
        // Gives the open sessions a moment to report their end.
        StopSignal().wait(timeout: 1) { sessions.activeCount == 0 }
        Output.line("Encerrado: \(sessions.endedCount) sessão(ões).")
        return ExitCode.ok
    }

    // MARK: - net-run

    static let runFlags: Set<String> = ["--json", "--tls"]
    static let runValues: Set<String> = ["--host", "--port", "--ping-seconds", "--throughput-seconds", "--video-seconds", "--video-mbps", "--via"]

    /// `--via cabo`: only through a cable (#25); `--via qualquer` (the default): whatever the system picks.
    static func parseRoute(_ options: Options) -> NetworkRoute? {
        switch options.value("--via") {
        case nil, "qualquer": .any
        case "cabo": .cable
        default: nil
        }
    }

    static func run(_ options: Options) -> Int32 {
        let unknown = options.unknown(allowedFlags: runFlags, allowedValues: runValues)
        guard unknown.isEmpty else {
            Output.usageError("Opção desconhecida: \(unknown.joined(separator: " "))")
            return ExitCode.usage
        }
        if let option = options.missingValue(runValues) {
            Output.usageError("\(option) precisa de um valor")
            return ExitCode.usage
        }
        var configuration = NetworkProbeConfiguration.standard
        for (name, keyPath) in [
            ("--ping-seconds", \NetworkProbeConfiguration.pingSeconds),
            ("--throughput-seconds", \.throughputSeconds),
            ("--video-seconds", \.videoSeconds),
        ] as [(String, WritableKeyPath<NetworkProbeConfiguration, Double>)] {
            guard let text = options.value(name) else { continue }
            guard let value = parseSeconds(text, allowZero: true) else {
                Output.usageError("\(name) precisa de um número de 0 a 3600")
                return ExitCode.usage
            }
            configuration[keyPath: keyPath] = value
        }
        if let text = options.value("--video-mbps") {
            let values = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !values.isEmpty, values.allSatisfy({ ($0 ?? 0) > 0 && ($0 ?? 0) <= 1000 }) else {
                Output.usageError("--video-mbps precisa de números de 1 a 1000 separados por vírgula (ex.: 25,50)")
                return ExitCode.usage
            }
            configuration.videoMegabits = values.compactMap { $0 }
        }
        guard let port = parsePort(options.value("--port")) , port != 0 else {
            Output.usageError("--port precisa de um número de 1 a 65535")
            return ExitCode.usage
        }
        let host = options.value("--host")
        guard let route = parseRoute(options) else {
            Output.usageError("--via precisa ser cabo ou qualquer")
            return ExitCode.usage
        }

        // Refusals come before any network activity.
        do {
            if let host {
                try TransportPolicy.checkHost(host)
            } else {
                try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
            }
        } catch {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        }

        let stop = StopSignal()
        let json = options.flag("--json")
        let security: TransportSecurity = options.flag("--tls") ? MeasurementKey.security : .plain
        let probe = NetworkProbe(configuration: configuration)
        let sender = hello(.sender)
        let outcome = AsyncBridge.run(stop: stop) { () -> Result<NetworkProbeReport, Error> in
            do {
                let connection: MessageConnection
                if let host {
                    Output.error("Conectando a \(host):\(port)…")
                    connection = try MessageConnection.connect(host: host, port: port, security: security, route: route)
                } else {
                    let cables = CablePresence.active()
                    Output.error("Cabos ativos neste Mac: \(cables.isEmpty ? "nenhum" : cables.joined(separator: ", "))")
                    Output.error("Procurando \(TransportPolicy.serviceType) no Bonjour…")
                    let found = try await ServiceBrowser.find(route: route)
                    let interface = route == .cable ? found.cableInterface : nil
                    Output.error("Encontrado: \(found.name) (\(route.label)\(interface.map { ", \($0.name)" } ?? ""))")
                    connection = try MessageConnection.connect(to: found.endpoint, security: security, route: route, interface: interface)
                }
                return .success(await probe.run(connection: connection, sender: sender) { Output.error($0) })
            } catch {
                return .failure(error)
            }
        }

        switch outcome {
        case .success(let report):
            if json {
                Output.json(report)
            } else {
                NetReportPrinter.print(report)
            }
            if let error = report.error {
                Output.error("FALHOU na fase \(report.failedPhase ?? "?"): \(error)")
            }
            return report.passed ? ExitCode.ok : ExitCode.checkFailed
        case .failure(let error):
            Output.error("FALHOU: \(error)")
            return ExitCode.checkFailed
        case nil:
            Output.error("Interrompido.")
            return ExitCode.checkFailed
        }
    }

    // MARK: - Parsing

    static func parsePort(_ text: String?) -> UInt16? {
        guard let text else { return TransportPolicy.defaultProbePort }
        return UInt16(text)
    }

    static func parseSeconds(_ text: String, allowZero: Bool) -> Double? {
        guard let value = Double(text), value.isFinite, value <= 3600 else { return nil }
        return (allowZero ? value >= 0 : value > 0) ? value : nil
    }
}

/// Sessions of `net-listen`, printed as they begin and end. Called from the connection queues.
/// Only connections that sent a hello count as sessions (for `--once`).
final class NetSessions: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [ObjectIdentifier: ProbeResponder] = [:]
    private var ended = 0

    var endedCount: Int { lock.withLock { ended } }
    var activeCount: Int { lock.withLock { active.count } }

    func begin(_ responder: ProbeResponder, remote: String) {
        lock.withLock { active[ObjectIdentifier(responder)] = responder }
        Output.line("Conexão de \(remote).")
    }

    func end(_ responder: ProbeResponder, _ summary: ProbeResponder.Summary) {
        lock.withLock {
            active[ObjectIdentifier(responder)] = nil
            if summary.greeted { ended += 1 }
        }
        guard summary.greeted else {
            Output.line("Conexão fechada antes da apresentação (sobra da corrida de endereços do Bonjour).")
            return
        }
        let megabytes = String(format: "%.1f", Double(summary.probeBytes) / 1_000_000)
        let how = summary.error.map { " (\($0))" } ?? ""
        Output.line("Sessão encerrada por \(summary.path?.label ?? "?"): \(summary.pings) pings, \(megabytes) MB recebidos\(how).")
    }

    func cancelAll() {
        lock.withLock { Array(active.values) }.forEach { $0.cancel() }
    }
}
