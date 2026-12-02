import Foundation
import TwoDisplaysKit

/// Exit codes shared by every subcommand.
enum ExitCode {
    static let ok: Int32 = 0
    static let usage: Int32 = 2
    static let checkFailed: Int32 = 3
    static let refused: Int32 = 4
}

@MainActor
enum Probe {
    nonisolated static let version = TwoDisplays.version

    static let usage = """
    Uso: 2displays-probe <comando> [opções]

    Comandos:
      display                 Cria o monitor virtual e o mantém até Ctrl+C (ou --seconds).
        --check               Confere modos, HiDPI e escala, imprime JSON e encerra.
        --seconds <N>         Tempo com o monitor ligado (padrão do --check: 20).
        --variant <a|b|c>     a: modo 2048×1152 em pontos; b: o mesmo + 4096×2304;
                              c: "parece 2560×1440" (5120×2880) + 2048×1152, o do app (padrão: c).
        --dry-run             Só imprime o descritor, sem criar nada.
      net-listen              Escuta a sonda de rede (no iMac) e se anuncia no Bonjour.
        --port <N>            Porta TCP (padrão: 47811; 0 escolhe uma livre).
        --no-bonjour          Não se anuncia: o net-run precisa de --host.
        --once                Encerra depois da primeira sessão.
        --seconds <N>         Tempo máximo escutando.
        --tls                 TLS com a chave pública de medição (o net-run também precisa de --tls).
      net-run                 Mede a rede até o net-listen (no MacBook): ping, vazão e vídeo simulado.
        --host <nome ou IP>   Sem ele, procura o net-listen no Bonjour.
        --port <N>            Porta TCP (padrão: 47811).
        --ping-seconds <N>    Ping a 60 Hz (padrão: 60; 0 pula).
        --throughput-seconds <N>  Vazão saturada (padrão: 10; 0 pula).
        --video-seconds <N>   Cada carga de vídeo simulado (padrão: 20; 0 pula).
        --video-mbps <lista>  Bitrates do vídeo simulado (padrão: 25,50).
        --tls                 TLS 1.2 com a chave pública de medição: mede o custo do TLS, não protege nada.
        --via <cabo|qualquer> cabo: só pelo cabo (Wi-Fi proibido); qualquer: o que o sistema escolher (padrão).
        --json                Relatório em JSON.
      encode                  Codifica quadros sintéticos (no MacBook) e grava os streams.
                              Sem --codec, --mode, --size e --tiles: a matriz inteira da issue #3.
        --codec <hevc|h264>   Codec (padrão: hevc).
        --mode <normal|low-latency>  O codificador comum ou o de baixa latência (padrão: normal).
        --size <LxA>          Tamanho do quadro inteiro (padrão: 4096x2304).
        --tiles <N>           Faixas verticais, uma sessão cada (padrão: 1).
        --mbps <lista>        Bitrate total (padrão: 25,50).
        --input <bgra|420v>   Os pixels dados ao codificador (padrão: bgra; 420v é o da captura).
        --seconds <N>         Duração; a primeira metade rola (padrão: 10).
        --output <pasta>      Onde gravar (padrão: ~/Library/Caches/2Displays/probe/streams).
        --json                Resultado em JSON.
      decode <arquivos>       Decodifica streams a 60 fps (no iMac) e mede o hardware e os tempos.
        --dir <pasta>         Todos os streams da pasta (as faixas juntas).
        --allow-sw            Aceita decodificação por software (só para diagnóstico).
        --no-pace             O mais rápido possível, sem o ritmo de 60 fps.
        --json                Resultado em JSON.
      decode --listen         Recebe o vídeo ao vivo do stream e decodifica (no iMac).
        --port <N>            Porta TCP (padrão: 47812; 0 escolhe uma livre).
        --no-bonjour --once --seconds <N>  Como no net-listen.
      stream                  Codifica e envia ao vivo até o decode --listen (no MacBook).
        --host <nome ou IP>   Sem ele, procura o decode --listen no Bonjour.
        --port <N>            Porta TCP (padrão: 47812).
        --codec --mode --size --tiles --mbps  Como no encode (um bitrate só).
        --seconds <N>         Duração (padrão: 20).
        --json                Relatório em JSON.
      render                  Desenha quadros NV12 com o Metal do receptor, fora da tela, e confere.
        --size <LxA>          Quadros sintéticos desse tamanho (padrão: 4096x2304).
        --frames <N>          Quantos quadros sintéticos (padrão: 120).
        --file <stream.tlxv>  Em vez deles: decodifica o stream por hardware e desenha cada quadro.
        --json                Resultado em JSON.
      session-listen          A sessão de vídeo dos apps (no iMac), desenhando fora da tela a 60 Hz.
        --port <N>            Porta TCP (padrão: 47814; 0 escolhe uma livre).
        --no-bonjour --once --seconds <N>  Como no net-listen.
      session-send            A sessão de vídeo dos apps (no MacBook) com quadros sintéticos 4096×2304 em 420v.
        --host <nome ou IP>   Sem ele, procura o session-listen no Bonjour.
        --port <N>            Porta TCP (padrão: 47814).
        --seconds <N>         Duração (padrão: 20).
        --mbps <N>            Bitrate (padrão: 25).
        --size <LxA>          Tamanho do quadro, até 4096x2304 (padrão: 4096x2304).
        --lossless            O modo sem perdas (#19): quadros BGRA e a conferência pixel a pixel no fim.
        --via <cabo|qualquer> Como no net-run.
        --json                O resumo da sessão em JSON.
      session-report [arquivo]  Analisa o resumo de uma sessão do app: o total e cada segundo.
                              Sem arquivo: o mais recente de ~/Library/Caches/2Displays/sessoes.
        --json                A análise em JSON.
      lossless-bench          Mede o modo sem perdas neste Mac: compressão dos pedaços, volta, GPU (#18).
        --size <LxA>          Quadros sintéticos desse tamanho (padrão: 4096x2304).
        --cell <lista>        Tamanhos de pedaço em px (padrão: 64,128,256).
        --codec <lista>       lz4 e/ou lzfse (padrão: lz4,lzfse).
        --repeat <N>          Repetições de cada medida (padrão: 5).
        --threads <N>         Threads comprimindo e descomprimindo (padrão: todos os núcleos).
        --json                Resultado em JSON.
      overlay-preview         Desenha o overlay do iMac fora da tela, com números fictícios, e grava um PNG.
        --out <arquivo.png>   Onde gravar (fora da pasta do projeto).
        --empty               O overlay antes do primeiro segundo de números.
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
        case "net-listen":
            return NetCommands.listen(options)
        case "net-run":
            return NetCommands.run(options)
        case "encode":
            return CodecCommands.encode(options)
        case "decode":
            return CodecCommands.decode(options)
        case "stream":
            return CodecCommands.stream(options)
        case "render":
            return RenderCommand.run(options)
        case "session-listen":
            return SessionCommands.listen(options)
        case "session-send":
            return SessionCommands.send(options)
        case "session-report":
            return SessionReportCommand.run(options)
        case "overlay-preview":
            return OverlayPreviewCommand.run(options)
        case "lossless-bench":
            return LosslessBenchCommand.run(options)
        case "version", "--version":
            Output.line("2displays-probe \(version)")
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

    /// The first option among `valueOptions` written without its value (last, or followed by another option).
    func missingValue(_ valueOptions: Set<String>) -> String? {
        for (index, argument) in arguments.enumerated() where valueOptions.contains(argument) {
            let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
            if next == nil || next!.hasPrefix("--") { return argument }
        }
        return nil
    }

    /// Arguments that are neither options nor option values (file names, for example).
    func positionals(allowedValues: Set<String>) -> [String] {
        var positionals: [String] = []
        var skipNext = false
        for argument in arguments {
            if skipNext { skipNext = false; continue }
            if allowedValues.contains(argument) { skipNext = true; continue }
            if !argument.hasPrefix("-") { positionals.append(argument) }
        }
        return positionals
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
